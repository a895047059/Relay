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
    private func saved(_ store:UserDefaults) throws -> UpdateSessions {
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
}
