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
}
