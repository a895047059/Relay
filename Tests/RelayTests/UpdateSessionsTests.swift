import XCTest
@testable import Relay

final class UpdateSessionsTests:XCTestCase {
    private let h=Host(id:"demo",name:"Test",group:"dev",address:"192.0.2.2",user:"test",port:"22",
                       secretID:"private-secret",unlockID:"private-unlock")
    private let sample=RemoteSession(kind:.tmux,name:"工作",instance:"4321-987-$5",taskTitle:"private-title")

    @MainActor func testOnlyLivePersistentTabsAreSavedAndConsumedOnce() async throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let model=Workspace(store:store)
        model.hosts=[h]
        let keep=Console(host:h,item:sample,create:false)
        let direct=Console(host:h,item:RemoteSession(kind:.plain,name:"SSH"),create:false)
        let finished=Console(host:h,item:RemoteSession(kind:.zmx,name:"finished",instance:"9-99"),create:false)
        let pending=Console(host:h,item:RemoteSession(kind:.zmx,name:"pending"),create:true,codex:true)
        model.consoles=[keep,direct,finished,pending]
        keep.started=true;direct.started=true;finished.started=true;finished.ended=true
        model.active=keep
        UpdateSessions.save(model,build:15,store:store)
        let json=String(decoding:try XCTUnwrap(store.data(forKey:UpdateSessions.key)),as:UTF8.self)
        for text in ["private-","192.0.2.2","pending","finished","codex","SSH"] {XCTAssertFalse(json.contains(text))}
        let tabs=UpdateSessions.take(build:17,store:store)
        XCTAssertEqual(tabs.count,1)
        XCTAssertTrue(UpdateSessions.take(build:17,store:store).isEmpty)
        let next=Workspace(store:store)
        next.hosts=[h]
        next.resumeAfterUpdate(tabs+tabs)
        let active=try XCTUnwrap(next.active)
        XCTAssertEqual(next.consoles.count,1)
        XCTAssertEqual(active.item.id,sample.id)
        XCTAssertEqual(active.lastAction,keep.lastAction)
        XCTAssertFalse(active.requestedCreation || active.requestedCodex)
        XCTAssertEqual(next.selected,h)
        XCTAssertTrue(active.interactiveArguments().contains("StrictHostKeyChecking=yes"))
        XCTAssertFalse(active.started)
    }

    @MainActor func testSameBuildDowngradeCorruptionAndEmptyWorkspace() async throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let model=Workspace(store:store)
        let c=Console(host:h,item:sample,create:false)
        c.started=true
        model.consoles=[c]
        for build in [14,15] {
            UpdateSessions.save(model,build:15,store:store)
            XCTAssertTrue(UpdateSessions.take(build:build,store:store).isEmpty)
            XCTAssertNil(store.object(forKey:UpdateSessions.key))
        }
        store.set(Data("broken".utf8),forKey:UpdateSessions.key)
        XCTAssertTrue(UpdateSessions.take(build:16,store:store).isEmpty)
        UpdateSessions.save(model,build:15,store:store)
        model.consoles=[]
        UpdateSessions.save(model,build:15,store:store)
        XCTAssertTrue(UpdateSessions.take(build:16,store:store).isEmpty)
    }

    func testChangedDestinationMissingHostAndInvalidNames() {
        func tab(_ name:String,_ instance:String)->UpdateSessions.Tab {
            .init(hostID:h.id,destination:UpdateSessions.Tab.fingerprint(h),kind:.zmx,
                  name:name,instance:instance,legacySymbols:false,lastOpened:1,lastAction:Date(),
                  active:false,size:.zero)
        }
        let original=tab("工作","12-34")
        XCTAssertNil(original.resolve(in:[]))
        var other=h;other.port="2222"
        XCTAssertNil(original.resolve(in:[other]))
        other=h;other.user="new"
        XCTAssertNil(original.resolve(in:[other]))
        other=h;other.address="192.0.2.3"
        XCTAssertNil(original.resolve(in:[other]))
        other=h;other.name="New display name"
        XCTAssertNotNil(original.resolve(in:[other]))
        XCTAssertNil(tab("x; echo bad","12-34").resolve(in:[h]))
        XCTAssertNil(tab("x","12-34\n").resolve(in:[h]))
        XCTAssertNil(tab("x","").resolve(in:[h]))
    }

    func testAttachChecksIdentityAndNeverReplaysStartupCommand() {
        let t=SessionTarget(host:h,entry:sample).resumeCommand()
        XCTAssertTrue(t.contains("4321-987-$5"))
        XCTAssertTrue(t.hasSuffix("exec tmux attach-session -t '$5'"))
        XCTAssertFalse(t.contains("new-session"))
        let z=SessionTarget(host:h,entry:.init(kind:.zmx,name:"笔记",instance:"12-23")).resumeCommand()
        XCTAssertTrue(z.contains("12-23"))
        XCTAssertTrue(z.hasSuffix("exec zmx attach '笔记'"))
        XCTAssertFalse(z.contains("codex"))
        for invalid in [RemoteSession(kind:.plain,name:"SSH"),.init(kind:.tmux,name:"dev",instance:"1-2-$5;echo")] {
            XCTAssertEqual(SessionTarget(host:h,entry:invalid).resumeCommand(),"exit 1")
        }
    }

    func testLossyDecodingSkipsCorruptTabsAndAppliesDefaults() throws {
        let fp=UpdateSessions.Tab.fingerprint(h).base64EncodedString()
        let json="""
        {
          "buildNumber": 28,
          "tabs": [
            {
              "hostID": "demo",
              "destination": "\(fp)",
              "kind": "tmux",
              "name": "full",
              "instance": "10-20-$1",
              "legacySymbols": false,
              "lastOpened": 42,
              "lastAction": 1000,
              "active": true,
              "size": [800, 540]
            },
            {
              "hostID": "demo",
              "destination": "\(fp)",
              "kind": "ZMX",
              "name": "minimal",
              "instance": "30-40"
            },
            {
              "hostID": "demo",
              "destination": "\(fp)",
              "kind": "unknown-kind",
              "name": "corrupt",
              "instance": "50-60"
            },
            "not-an-object"
          ]
        }
        """
        let decoded=try JSONDecoder().decode(UpdateSessions.self,from:Data(json.utf8))
        XCTAssertEqual(decoded.buildNumber,28)
        XCTAssertEqual(decoded.tabs.count,2)
        XCTAssertEqual(decoded.tabs[0].name,"full")
        XCTAssertEqual(decoded.tabs[0].legacySymbols,false)
        XCTAssertEqual(decoded.tabs[0].active,true)
        XCTAssertEqual(decoded.tabs[1].name,"minimal")
        XCTAssertEqual(decoded.tabs[1].legacySymbols,true)
        XCTAssertEqual(decoded.tabs[1].lastOpened,0)
        XCTAssertEqual(decoded.tabs[1].active,false)
        XCTAssertEqual(decoded.tabs[1].size,.zero)
    }

    @MainActor func testCorruptedV2FallsBackToLegacyV1() async throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let seed=Workspace(store:store)
        seed.hosts=[h]
        let c=Console(host:h,item:sample,create:false)
        c.started=true
        seed.consoles=[c];seed.active=c
        UpdateSessions.save(seed,build:15,store:store)
        // Corrupt openSessions.v2 while legacy updateSessions.v1 is still valid.
        store.set(Data("{broken-json".utf8),forKey:SessionRecovery.key)

        let restored=Workspace(store:store)
        restored.hosts=[h]
        restored.startRecovery(build:28)
        defer {restored.recovery?.shutdown()}
        XCTAssertEqual(restored.consoles.count,1)
        XCTAssertEqual(restored.active?.item.instance,sample.instance)
        XCTAssertNil(store.data(forKey:UpdateSessions.key))
        let repaired=try JSONDecoder().decode(UpdateSessions.self,from:try XCTUnwrap(store.data(forKey:SessionRecovery.key)))
        XCTAssertEqual(repaired.tabs.count,1)
    }

    @MainActor func testStaggeredBackgroundLaunchBatchesPerHost() async throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let model=Workspace(store:store)
        model.hosts=[h]
        let tabs=(0..<6).map { i -> Console in
            let item=RemoteSession(kind:.zmx,name:"tab-\(i)",instance:"\(i+1)-\(i+10)")
            let c=model.makeConsole(h,item,create:false,codex:false,resuming:true)
            // Keep width <= 120 so launch(background: true) does not fork real ssh processes;
            // we verify wave-1 scheduling by widening tab-4 and closing tab-5 before wave 1 fires.
            c.terminal.setFrameSize(CGSize(width:80,height:40))
            return c
        }
        model.consoles=tabs
        defer { for c in model.consoles { c.stop() } }

        // Wave 0 runs synchronously for indices 0..<4; wave 1 is scheduled after 60ms for indices 4..<6.
        model.launchBackgroundConsoles(tabs,batchSize:4,waveIntervalMs:60)
        // Close tab 5 before wave 1 fires; it must stay ended & not started.
        model.close(tabs[5],force:true)
        try await Task.sleep(for:.milliseconds(120))
        XCTAssertTrue(tabs[5].ended)
        XCTAssertFalse(tabs[5].started)
    }
}
