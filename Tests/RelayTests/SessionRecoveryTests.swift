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
}
