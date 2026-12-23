import XCTest
@testable import Relay

final class SessionRecoveryTests:XCTestCase {
    private let host=Host(id:"test",name:"Work",group:"Remote",address:"192.0.2.7",secretID:"private-key")
    private let sample=RemoteSession(kind:.tmux,name:"main",instance:"44-55-$0",taskTitle:"private-title")

    @MainActor private func exercise(_ body:(Workspace,UserDefaults)throws->Void) throws {
        let name=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:name))
        defer {store.removePersistentDomain(forName:name)}
        let model=Workspace(store:store)
        model.hosts=[host];model.selected=host
        defer {model.recovery?.shutdown()}
        try body(model,store)
    }
    @MainActor private func saved(_ store:UserDefaults) throws -> UpdateSessions {
        let data=try XCTUnwrap(store.data(forKey:SessionRecovery.key))
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("private-"))
        return try JSONDecoder().decode(UpdateSessions.self,from:data)
    }

    @MainActor func testCrashBeforeLaunchAndRepeatedStartup() async throws {
        try exercise { model,store in
            model.startRecovery(build:16)
            model.open(host,sample)
            XCTAssertTrue(try XCTUnwrap(saved(store).tabs.first).active)
            for version in [16,16,17] {
                let copy=Workspace(store:store)
                copy.hosts=[host]
                copy.startRecovery(build:version)
                copy.startRecovery(build:version)
                XCTAssertEqual(copy.consoles.count,1)
                XCTAssertEqual(copy.active?.item.instance,sample.instance)
                XCTAssertEqual(copy.active?.resuming,true)
                XCTAssertEqual(copy.active?.started,false)
                copy.recovery?.shutdown()
            }
        }
    }
    @MainActor func testMigrationAndUnavailableHost() async throws {
        try exercise { model,store in
            let c=model.makeConsole(host,sample,create:false,codex:false)
            c.started=true;model.consoles=[c];model.active=c
            UpdateSessions.save(model,build:15,store:store)
            let missing=Workspace(store:store)
            missing.hosts=[]
            missing.startRecovery(build:16)
            XCTAssertTrue(missing.consoles.isEmpty)
            missing.recovery?.shutdown()
            XCTAssertNil(store.data(forKey:UpdateSessions.key))
            XCTAssertEqual(try saved(store).tabs.count,1)
            let restored=Workspace(store:store)
            restored.hosts=[host];restored.startRecovery(build:16)
            XCTAssertEqual(restored.active?.item.instance,sample.instance)
            restored.recovery?.shutdown()
        }
    }
    @MainActor func testInterruptedSessionAndExplicitCloseAreDistinct() async throws {
        try exercise { model,store in
            model.startRecovery(build:16)
            model.open(host,sample)
            let c=try XCTUnwrap(model.active)
            c.processTerminated(source:c.terminal,exitCode:255)
            XCTAssertTrue(c.retryPending)
            XCTAssertEqual(try saved(store).tabs.count,1)
            model.active=nil
            model.close(c)
            XCTAssertTrue(try saved(store).tabs.isEmpty)
            c.processTerminated(source:c.terminal,exitCode:nil)
            XCTAssertTrue(try saved(store).tabs.isEmpty)
        }
    }
    @MainActor func testCleanExitDirectAndUnidentifiedAreNotReplayed() async throws {
        try exercise { model,store in
            model.startRecovery(build:16)
            model.open(host,sample)
            let c=try XCTUnwrap(model.active)
            c.processTerminated(source:c.terminal,exitCode:0)
            XCTAssertFalse(c.retryPending)
            model.open(host,.init(kind:.plain,name:"SSH"))
            model.open(host,.init(kind:.zmx,name:"pending"),create:true,codex:true)
            XCTAssertTrue(try saved(store).tabs.isEmpty)
        }
    }
    @MainActor func testHostChangeBlocksAutomaticAndManualResume() async throws {
        try exercise { model,store in
            model.startRecovery(build:16)
            model.open(host,sample)
            var other=host;other.user="different"
            model.hosts=[other]
            let original=try XCTUnwrap(model.active)
            model.reconnect(original)
            XCTAssertTrue(original===model.active)
            XCTAssertNotNil(model.sessionError)
            let copy=Workspace(store:store)
            copy.hosts=[other];copy.startRecovery(build:16)
            XCTAssertTrue(copy.consoles.isEmpty)
            copy.recovery?.shutdown()
        }
    }
    @MainActor func testSwitchAndClosePreserveOrderAndCurrentSelection() async throws {
        try exercise { model,store in
            model.startRecovery(build:16)
            model.open(host,sample)
            let first=try XCTUnwrap(model.active)
            model.open(host,.init(kind:.zmx,name:"second",instance:"12-34"))
            model.activate(first)
            let tabs=try saved(store).tabs
            XCTAssertEqual(tabs.map(\.active),[true,false])
            XCTAssertGreaterThan(tabs[0].lastOpened,tabs[1].lastOpened)
            model.close(first)
            let remaining=try saved(store).tabs
            XCTAssertEqual(remaining.map(\.name),["second"])
            XCTAssertEqual(remaining.map(\.active),[true])
        }
    }
    @MainActor func testDowngradeDoesNotOverwriteNewerSnapshot() async throws {
        try exercise { model,store in
            let snapshot=try JSONEncoder().encode(UpdateSessions(buildNumber:17,tabs:[]))
            store.set(snapshot,forKey:SessionRecovery.key)
            model.startRecovery(build:16)
            model.open(host,sample)
            model.recovery?.shutdown()
            XCTAssertEqual(store.data(forKey:SessionRecovery.key),snapshot)
        }
    }
    @MainActor func testRapidTypingDefersActionSaveAndPersistsOnShutdown() async throws {
        try exercise { model,store in
            model.startRecovery(build:16)
            model.open(host,sample)
            let c=try XCTUnwrap(model.active)
            let baseline=Date().addingTimeInterval(-120)
            c.restoreLastAction(baseline)
            model.recovery?.save()
            let before=try XCTUnwrap(store.data(forKey:SessionRecovery.key))
            for _ in 0..<100 { c.recordAction() }
            XCTAssertEqual(store.data(forKey:SessionRecovery.key),before)
            XCTAssertGreaterThan(c.lastAction,baseline)
            model.recovery?.shutdown()
            let after=try XCTUnwrap(saved(store).tabs.first)
            XCTAssertGreaterThan(after.lastAction,baseline.addingTimeInterval(60))
        }
    }

    func testConnectCommandNegotiatesZmxAndTmuxWithoutReplayingCodex() {
        let zmx=SessionTarget(host:host,entry:.init(kind:.zmx,name:"冷门文稿维护",instance:"111-222")).connectCommand(allowRecreate:true)
        XCTAssertTrue(zmx.contains("command -v zmx >/dev/null 2>&1 || exit 127"))
        XCTAssertTrue(zmx.contains("zmx list"))
        XCTAssertTrue(zmx.contains("ended="))
        XCTAssertTrue(zmx.contains("zmx kill '冷门文稿维护' --force"))
        XCTAssertTrue(zmx.contains("exec zmx attach '冷门文稿维护'"))
        XCTAssertFalse(zmx.contains("111-222"))
        XCTAssertFalse(zmx.contains("codex"))

        // allowRecreate: false must NEVER execute destructive zmx kill --force.
        let strictZmx=SessionTarget(host:host,entry:.init(kind:.zmx,name:"冷门文稿维护",instance:"111-222")).connectCommand(allowRecreate:false)
        XCTAssertFalse(strictZmx.contains("zmx kill"))
        XCTAssertTrue(strictZmx.contains("exit 1"))

        let tmux=SessionTarget(host:host,entry:sample).connectCommand(allowRecreate:true)
        XCTAssertTrue(tmux.contains("unsetopt EQUALS"))
        XCTAssertTrue(tmux.contains("command -v tmux >/dev/null 2>&1 || exit 127"))
        XCTAssertTrue(tmux.contains("tmux has-session -t ='main'"))
        XCTAssertTrue(tmux.contains("exec tmux attach-session -t ='main'"))
        XCTAssertTrue(tmux.contains("exec tmux new-session -s 'main'"))
        XCTAssertFalse(tmux.contains("44-55-$0"))
        XCTAssertFalse(tmux.contains("codex"))

        let strictTmux=SessionTarget(host:host,entry:sample).connectCommand(allowRecreate:false)
        XCTAssertFalse(strictTmux.contains("new-session"))
        XCTAssertTrue(strictTmux.contains("exit 1"))

        XCTAssertEqual(SessionTarget(host:host,entry:.init(kind:.plain,name:"SSH")).connectCommand(),"exit 1")
        XCTAssertEqual(SessionTarget(host:host,entry:.init(kind:.zmx,name:"bad;id")).connectCommand(),"exit 1")
    }

    @MainActor func testManualOpenAndReconnectNegotiateStaleInstanceInsteadOfDeadLooping() async throws {
        try exercise { model, _ in
            model.startRecovery(build:27)
            let staleZmx=RemoteSession(kind:.zmx,name:"冷门文稿维护",instance:"99999-1700000000")
            model.open(host,staleZmx)
            let opened=try XCTUnwrap(model.active)
            XCTAssertFalse(opened.resuming)
            XCTAssertTrue(opened.command?.contains("zmx attach '冷门文稿维护'") == true)
            XCTAssertFalse(opened.command?.contains("99999-1700000000") == true)

            opened.processTerminated(source:opened.terminal,exitCode:1)
            XCTAssertTrue(opened.ended)
            let priorAction=Date().addingTimeInterval(-300)
            opened.restoreLastAction(priorAction)
            model.reconnect(opened)
            let reconnected=try XCTUnwrap(model.active)
            XCTAssertFalse(reconnected === opened)
            XCTAssertEqual(reconnected.item.instance,"")
            XCTAssertGreaterThanOrEqual(reconnected.lastAction,priorAction)
            XCTAssertTrue(reconnected.command?.contains("zmx attach '冷门文稿维护'") == true)
            XCTAssertFalse(reconnected.command?.contains("99999-1700000000") == true)
        }
    }

    @MainActor func testAutoResumeMismatchUsesPerLaunchNonceAndSymmetricLoopGuard() async throws {
        try exercise { model, _ in
            model.startRecovery(build:27)
            let zmxItem=RemoteSession(kind:.zmx,name:"冷门文稿维护",instance:"100-200")
            let bgItem=RemoteSession(kind:.tmux,name:"work-2",instance:"300-400-$1")
            let activeTab=model.makeConsole(host,zmxItem,create:false,codex:false,resuming:true)
            let bgTab=model.makeConsole(host,bgItem,create:false,codex:false,resuming:true)
            let activeNonce=try XCTUnwrap(activeTab.mismatchNonce)
            let bgNonce=try XCTUnwrap(bgTab.mismatchNonce)
            XCTAssertNotEqual(activeNonce,bgNonce)
            XCTAssertTrue(activeTab.command?.contains(activeNonce) == true)
            model.consoles=[activeTab,bgTab]
            model.active=activeTab

            // Background tab: mismatch nonce received even after connected==true (e.g. MacUnlock / SSH banner).
            bgTab.connected=true
            bgTab.setTerminalTitle(source:bgTab.terminal,title:bgNonce)
            XCTAssertEqual(bgTab.title,"") // Nonce OSC must never leak into visible title.
            bgTab.processTerminated(source:bgTab.terminal,exitCode:1)
            XCTAssertTrue(bgTab.ended)
            XCTAssertTrue(bgTab.needsNegotiation)
            XCTAssertTrue(model.consoles[1] === bgTab)

            // Active tab: mismatch nonce received even after connected==true auto-negotiates once immediately.
            activeTab.connected=true
            activeTab.setTerminalTitle(source:activeTab.terminal,title:activeNonce)
            XCTAssertEqual(activeTab.title,"")
            activeTab.processTerminated(source:activeTab.terminal,exitCode:1)
            let negotiatedActive=try XCTUnwrap(model.active)
            XCTAssertFalse(negotiatedActive === activeTab)
            XCTAssertTrue(negotiatedActive.autoNegotiated)
            XCTAssertFalse(negotiatedActive.resuming)
            XCTAssertTrue(negotiatedActive.command?.contains("zmx attach '冷门文稿维护'") == true)

            // Symmetric loop guard: while autoNegotiated==true, neither foreground callback nor activate loops.
            negotiatedActive.needsNegotiation=true
            negotiatedActive.processTerminated(source:negotiatedActive.terminal,exitCode:1)
            negotiatedActive.onNeedsNegotiation?()
            XCTAssertTrue(model.active === negotiatedActive)
            XCTAssertTrue(negotiatedActive.ended)

            // After stable connection resets autoNegotiated=false, later mismatch can negotiate again on activate.
            negotiatedActive.autoNegotiated=false
            model.activate(negotiatedActive)
            let rearmed=try XCTUnwrap(model.active)
            XCTAssertFalse(rearmed === negotiatedActive)
            XCTAssertTrue(rearmed.autoNegotiated)

            // Activating the deferred background tab negotiates it automatically in-place.
            model.activate(bgTab)
            let negotiatedBg=try XCTUnwrap(model.active)
            XCTAssertFalse(negotiatedBg === bgTab)
            XCTAssertTrue(negotiatedBg.autoNegotiated)
            XCTAssertTrue(model.consoles[1] === negotiatedBg)
            XCTAssertTrue(negotiatedBg.command?.contains("tmux has-session -t ='work-2'") == true)

            // Exit code 1 WITHOUT matching nonce (auth failure, ProxyCommand error, spoofed nonce, or fast shell exit) must NOT negotiate.
            let nonMismatchTab=model.makeConsole(host,zmxItem,create:false,codex:false,resuming:true)
            model.consoles.append(nonMismatchTab)
            model.active=nonMismatchTab
            nonMismatchTab.setTerminalTitle(source:nonMismatchTab.terminal,title:"RelayMismatch-wrong-nonce")
            nonMismatchTab.processTerminated(source:nonMismatchTab.terminal,exitCode:1)
            XCTAssertFalse(nonMismatchTab.needsNegotiation)
            XCTAssertTrue(model.active === nonMismatchTab)
        }
    }

    @MainActor func testAuthFailureGuardUsesNonEmptyTailOnTallTerminal() async throws {
        try exercise { model, _ in
            model.startRecovery(build:28)
            for message in [
                "Permission denied (publickey).\r\n",
                "Host key verification failed.\r\n",
                "WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!\r\n",
            ] {
                model.open(host,sample)
                let c=try XCTUnwrap(model.active)
                // Default terminal height is 540pt (~30+ rows); error is on row 0 while bottom 10 rows are blank.
                c.terminal.feed(text:message)
                c.processTerminated(source:c.terminal,exitCode:255)
                XCTAssertTrue(c.disconnected)
                XCTAssertFalse(c.retryPending,"Auth/host-key failure must not schedule retry: \(message)")
                XCTAssertEqual(c.reconnectAttempts,0)
                model.close(c,force:true)
            }
        }
    }

    @MainActor func testBackgroundNeedsNegotiationTabPersistedAcrossShutdown() async throws {
        try exercise { model,store in
            model.startRecovery(build:28)
            let bgItem=RemoteSession(kind:.tmux,name:"bg-work",instance:"100-200-$1")
            let fgTab=model.makeConsole(host,sample,create:false,codex:false,resuming:true)
            let bgTab=model.makeConsole(host,bgItem,create:false,codex:false,resuming:true)
            let bgNonce=try XCTUnwrap(bgTab.mismatchNonce)
            model.consoles=[fgTab,bgTab]
            model.active=fgTab

            bgTab.setTerminalTitle(source:bgTab.terminal,title:bgNonce)
            bgTab.processTerminated(source:bgTab.terminal,exitCode:1)
            XCTAssertTrue(bgTab.ended)
            XCTAssertTrue(bgTab.needsNegotiation)
            XCTAssertFalse(bgTab.disconnected)

            model.recovery?.shutdown()
            let persisted=try saved(store).tabs.map(\.name)
            XCTAssertEqual(Set(persisted),Set(["main","bg-work"]))
        }
    }

    @MainActor func testDowngradeKeepsMonitoringActiveWithoutOverwriting() async throws {
        try exercise { model,store in
            let snapshot=try JSONEncoder().encode(UpdateSessions(buildNumber:29,tabs:[]))
            store.set(snapshot,forKey:SessionRecovery.key)
            model.startRecovery(build:28)
            XCTAssertEqual(model.recovery?.isMonitoring,true)
            model.open(host,sample)
            model.recovery?.shutdown()
            XCTAssertEqual(store.data(forKey:SessionRecovery.key),snapshot)
        }
    }

    @MainActor func testNetworkReturnedInterruptsBackoffSleepAndCoalescesByHostID() async throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let model=Workspace(store:store)
        var renamed=host;renamed.name="Renamed Work";renamed.unlockID=nil
        model.hosts=[renamed];model.selected=renamed

        let second=RemoteSession(kind:.zmx,name:"second",instance:"77-88")
        let probeExpectation=expectation(description:"single coalesced probe")
        let probeCounter=ProbeCounter()
        let recovery=SessionRecovery(model,build:28,delays:[60]) { inspected in
            let count=probeCounter.increment()
            if count==1 { probeExpectation.fulfill() }
            return Inventory("R_PLATFORM\tLinux-x86_64\nR_T\tmain\tzsh\t1\t2\t44-55-$0\nR_Z\tsecond\t\t1\t2\t77-88\n")
        }
        model.recovery=recovery
        recovery.start()
        defer {
            recovery.shutdown()
            for c in model.consoles { c.stop() }
        }

        // Two consoles on the same host.id whose Host structs differ in display name/metadata.
        let c1=model.makeConsole(host,sample,create:false,codex:false)
        let c2=model.makeConsole(renamed,second,create:false,codex:false)
        // Shrink c2 below minimum threshold to verify resume size guard preserves default frame.
        c2.terminal.setFrameSize(CGSize(width:40,height:20))
        model.consoles=[c1,c2]
        model.active=c1

        c1.processTerminated(source:c1.terminal,exitCode:255)
        c2.processTerminated(source:c2.terminal,exitCode:255)
        XCTAssertTrue(c1.retryPending)
        XCTAssertTrue(c2.retryPending)

        // Interrupt the 60s backoff sleep immediately via networkReturned().
        recovery.networkReturned()
        await fulfillment(of:[probeExpectation],timeout:2.0)
        try await Task.sleep(for:.milliseconds(150))

        XCTAssertEqual(probeCounter.value,1,"Tabs on the same host.id must coalesce into a single probe")
        XCTAssertFalse(model.consoles[0] === c1)
        XCTAssertFalse(model.consoles[1] === c2)
        XCTAssertTrue(model.active === model.consoles[0])
        XCTAssertGreaterThan(model.consoles[1].terminal.frame.size.width,120)
    }

    @MainActor func testHostChangeClearsRetryPendingAndActivateContinuesOnBlockedNegotiate() async throws {
        try exercise { model,store in
            model.startRecovery(build:28)
            var editable=host;editable.custom=true
            model.hosts=[editable];model.selected=editable
            model.open(editable,sample)
            let c=try XCTUnwrap(model.active)
            c.processTerminated(source:c.terminal,exitCode:255)
            XCTAssertTrue(c.retryPending)

            // Changing destination must clear stale retryPending.
            var moved=editable;moved.port="2222"
            model.saveHost(moved)
            XCTAssertFalse(c.retryPending)

            // Background tab with needsNegotiation whose host changed must still activate and save.
            let bg=model.makeConsole(editable,RemoteSession(kind:.zmx,name:"bg",instance:"1-2"),create:false,codex:false,resuming:true)
            bg.ended=true;bg.needsNegotiation=true
            model.consoles.append(bg)
            model.activate(bg)
            XCTAssertTrue(model.active === bg)
            XCTAssertNotNil(store.data(forKey:SessionRecovery.key))
        }
    }

    @MainActor func testUnavailableTabsClearedWhenHostReturnsAndBackfillAdoptsInstance() async throws {
        try exercise { model,store in
            let tab=UpdateSessions.Tab(
                hostID:host.id,destination:UpdateSessions.Tab.fingerprint(host),
                kind:.tmux,name:"main",instance:"44-55-$0",legacySymbols:false,
                lastOpened:1,lastAction:Date(),active:true,size:CGSize(width:800,height:540)
            )
            store.set(try JSONEncoder().encode(UpdateSessions(buildNumber:28,tabs:[tab])),forKey:SessionRecovery.key)

            let copy=Workspace(store:store)
            copy.hosts=[]
            copy.startRecovery(build:28)
            defer { copy.recovery?.shutdown() }
            XCTAssertTrue(copy.consoles.isEmpty)
            XCTAssertEqual(try saved(store).tabs.count,1)

            // Host returns and user opens the session with empty instance (e.g. fresh create/negotiate).
            copy.hosts=[host];copy.selected=host
            let fresh=RemoteSession(kind:.tmux,name:"main",instance:"")
            copy.open(host,fresh)
            let active=try XCTUnwrap(copy.active)
            active.autoNegotiated=true
            XCTAssertTrue(active.item.instance.isEmpty)

            // Inventory refresh backfills instance without duplicating unavailable entries.
            let inv=Inventory("R_PLATFORM\tLinux-x86_64\nR_T\tmain\tzsh\t1\t2\t99-100-$3\n")
            copy.backfillSessionIdentities(from:inv,for:host)
            XCTAssertEqual(active.item.instance,"99-100-$3")
            XCTAssertFalse(active.autoNegotiated)
            let persisted=try saved(store).tabs
            XCTAssertEqual(persisted.count,1)
            XCTAssertEqual(persisted.first?.instance,"99-100-$3")
        }
    }

    @MainActor func testSteadyLowFrequencyProbingRecoversAfterFastBackoffExhausted() async throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let model=Workspace(store:store)
        model.hosts=[host];model.selected=host

        let recovered=expectation(description:"recovers on 7th probe in steady low-frequency phase")
        let counter=ProbeCounter()
        let recovery=SessionRecovery(model,build:30,delays:[0,0,0,0,0],steadyDelay:0) { _ in
            let attempt=counter.increment()
            if attempt < 7 {
                throw RemoteFailure("Transient network drop",temporary:true)
            }
            recovered.fulfill()
            return Inventory("R_PLATFORM\tLinux-x86_64\nR_T\tmain\tzsh\t1\t2\t44-55-$0\n")
        }
        model.recovery=recovery
        recovery.start()
        defer {
            recovery.shutdown()
            for c in model.consoles { c.stop() }
        }

        let c=model.makeConsole(host,sample,create:false,codex:false)
        model.consoles=[c];model.active=c
        c.processTerminated(source:c.terminal,exitCode:255)
        XCTAssertTrue(c.retryPending)

        await fulfillment(of:[recovered],timeout:3.0)
        try await Task.sleep(for:.milliseconds(150))

        XCTAssertEqual(counter.value,7)
        XCTAssertFalse(model.consoles[0] === c,"Must seamlessly attach after steady-phase recovery")
        XCTAssertTrue(model.active === model.consoles[0])
        XCTAssertEqual(model.active?.item.instance,"44-55-$0")
    }

    @MainActor func testRemoteClosedOutputAndMissingInstanceAndExit129AutoRecover() async throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let model=Workspace(store:store)
        model.hosts=[host];model.selected=host

        let cases:[(name:String,kind:Kind,instance:String,exitCode:Int32?,output:String,inventoryLine:String,expectedInstance:String)] = [
            ("main",.tmux,"",255,"Connection to 8.137.52.224 closed by remote host.\r\n","R_T\tmain\tzsh\t1\t2\t44-55-$0","44-55-$0"),
            ("work",.zmx,"",129,"Connection to 8.137.52.224 closed by remote host.\r\n","R_Z\twork\t\t1\t2\t111-222","111-222"),
            ("nat",.tmux,"",1,"Connection to 8.137.52.224 closed by remote host.\r\n","R_T\tnat\tzsh\t1\t2\t77-88-$3","77-88-$3")
        ]

        for testCase in cases {
            let resumed=expectation(description:"auto recover \(testCase.name) exit=\(String(describing: testCase.exitCode))")
            let recovery=SessionRecovery(model,build:30,delays:[0],steadyDelay:60) { _ in
                resumed.fulfill()
                return Inventory("R_PLATFORM\tLinux-x86_64\n\(testCase.inventoryLine)\n")
            }
            model.recovery=recovery
            recovery.start()

            let session=RemoteSession(kind:testCase.kind,name:testCase.name,instance:testCase.instance)
            let c=model.makeConsole(host,session,create:false,codex:false)
            model.consoles=[c];model.active=c
            c.terminal.feed(text:testCase.output)
            c.processTerminated(source:c.terminal,exitCode:testCase.exitCode)
            XCTAssertTrue(c.disconnected,"\(testCase.name) must be marked disconnected")
            XCTAssertTrue(c.retryPending,"\(testCase.name) must schedule auto-reconnect")
            XCTAssertEqual(c.connectionLabel,tr("Connection lost. Waiting to reconnect…"))

            await fulfillment(of:[resumed],timeout:2.0)
            try await Task.sleep(for:.milliseconds(120))

            XCTAssertFalse(model.consoles[0] === c,"\(testCase.name) must be replaced by resumed console")
            XCTAssertEqual(model.consoles[0].item.instance,testCase.expectedInstance)
            XCTAssertTrue(model.consoles[0].resuming)

            recovery.shutdown()
            for item in model.consoles { item.stop() }
            model.consoles=[];model.active=nil;model.recovery=nil
        }
    }

    @MainActor func testActivateDisconnectedTabInterruptsSleepAndRespectsAuthBlocked() async throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let model=Workspace(store:store)
        model.hosts=[host];model.selected=host

        let woke=expectation(description:"activate immediately wakes sleeping probe")
        let counter=ProbeCounter()
        let recovery=SessionRecovery(model,build:30,delays:[60],steadyDelay:60) { _ in
            if counter.increment() == 1 { woke.fulfill() }
            return Inventory("R_PLATFORM\tLinux-x86_64\nR_T\tmain\tzsh\t1\t2\t44-55-$0\n")
        }
        model.recovery=recovery
        recovery.start()
        defer {
            recovery.shutdown()
            for c in model.consoles { c.stop() }
        }

        let bg=model.makeConsole(host,sample,create:false,codex:false)
        let authFail=model.makeConsole(host,RemoteSession(kind:.zmx,name:"locked",instance:"10-20"),create:false,codex:false)
        model.consoles=[bg,authFail]
        model.active=nil

        // Auth-blocked tab must NOT trigger probes even when activated.
        authFail.terminal.feed(text:"Permission denied (publickey).\r\n")
        authFail.processTerminated(source:authFail.terminal,exitCode:255)
        XCTAssertTrue(authFail.authBlocked)
        XCTAssertFalse(authFail.retryPending)
        model.activate(authFail)
        try await Task.sleep(for:.milliseconds(120))
        XCTAssertEqual(counter.value,0,"authBlocked tab must never trigger probe on activate")

        // Disconnected tab sleeping in 60s backoff (even if NWPathMonitor lagged offline) wakes immediately on activate.
        bg.processTerminated(source:bg.terminal,exitCode:255)
        XCTAssertTrue(bg.retryPending)
        recovery.updateNetworkPath(satisfied:false)
        XCTAssertTrue(recovery.suspended)

        model.activate(bg)
        await fulfillment(of:[woke],timeout:2.0)
        try await Task.sleep(for:.milliseconds(150))

        XCTAssertEqual(counter.value,1)
        XCTAssertFalse(recovery.suspended)
        XCTAssertFalse(model.consoles[0] === bg)
        XCTAssertTrue(model.active === model.consoles[0])
        XCTAssertTrue(model.consoles[1] === authFail)
    }

    @MainActor func testAppBecameActiveInterruptsSleepAndDebouncesWithin5Seconds() async throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let model=Workspace(store:store)
        model.hosts=[host];model.selected=host

        let firstProbe=expectation(description:"first appBecameActive wakes immediately")
        let counter=ProbeCounter()
        let recovery=SessionRecovery(model,build:30,delays:[60],steadyDelay:60) { _ in
            if counter.increment() == 1 { firstProbe.fulfill() }
            throw RemoteFailure("Still offline",temporary:true)
        }
        model.recovery=recovery
        recovery.start()
        defer {
            recovery.shutdown()
            for c in model.consoles { c.stop() }
        }

        let c=model.makeConsole(host,sample,create:false,codex:false)
        model.consoles=[c];model.active=c
        c.processTerminated(source:c.terminal,exitCode:255)
        XCTAssertTrue(c.retryPending)

        // First foreground activation immediately interrupts the 60s sleep.
        recovery.appBecameActive()
        await fulfillment(of:[firstProbe],timeout:2.0)
        try await Task.sleep(for:.milliseconds(120))
        XCTAssertEqual(counter.value,1)

        // Subsequent activations within the 5s debounce window must NOT re-trigger probes.
        recovery.appBecameActive()
        recovery.appBecameActive()
        try await Task.sleep(for:.milliseconds(200))
        XCTAssertEqual(counter.value,1,"appBecameActive must debounce within 5 seconds per host")
    }

    @MainActor func testEmptyInspectOutputIsTemporaryAndDoesNotAbortAutoReconnect() async throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let model=Workspace(store:store)
        model.hosts=[host];model.selected=host

        let recovered=expectation(description:"recovers after empty inspect output")
        let counter=ProbeCounter()
        let recovery=SessionRecovery(model,build:30,delays:[0,0],steadyDelay:0) { _ in
            if counter.increment() == 1 {
                return try SSH.parseInspectOutput("")
            }
            recovered.fulfill()
            return Inventory("R_PLATFORM\tLinux-x86_64\nR_T\tmain\tzsh\t1\t2\t44-55-$0\n")
        }
        model.recovery=recovery
        recovery.start()
        defer {
            recovery.shutdown()
            for c in model.consoles { c.stop() }
        }

        let c=model.makeConsole(host,sample,create:false,codex:false)
        model.consoles=[c];model.active=c
        c.processTerminated(source:c.terminal,exitCode:255)

        await fulfillment(of:[recovered],timeout:2.0)
        try await Task.sleep(for:.milliseconds(150))

        XCTAssertEqual(counter.value,2)
        XCTAssertFalse(model.consoles[0] === c)
        XCTAssertTrue(model.active === model.consoles[0])
    }

    @MainActor func testNormalExitCodeZeroNeverAutoReconnectsEvenWithDisconnectBanner() async throws {
        try exercise { model, _ in
            model.startRecovery(build:30)
            model.open(host,sample)
            let c=try XCTUnwrap(model.active)
            c.terminal.feed(text:"Connection to 8.137.52.224 closed by remote host.\r\n")
            c.processTerminated(source:c.terminal,exitCode:0)
            XCTAssertTrue(c.ended)
            XCTAssertFalse(c.disconnected)
            XCTAssertFalse(c.retryPending)
        }
    }
}

private final class ProbeCounter: @unchecked Sendable {
    private let lock=NSLock()
    private var count=0
    var value:Int { lock.withLock { count } }
    func increment()->Int { lock.withLock { count+=1; return count } }
}
