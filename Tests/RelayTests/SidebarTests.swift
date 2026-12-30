import XCTest
@testable import Relay

final class SidebarTests:XCTestCase {
    func testRunRequiresAnActualIndicator() {
        XCTAssertTrue(SessionActivity.running(in:"Working (48m 30s • esc to interrupt)\n\n› Ask Codex"))
        XCTAssertTrue(SessionActivity.running(in:"Running (Esc to cancel)"))
        XCTAssertFalse(SessionActivity.running(in:"user@localhost ~ %"))
        XCTAssertFalse(SessionActivity.running(in:"esc to dismiss"))
        XCTAssertFalse(SessionActivity.running(in:"esc to interrupt\n"+String(repeating:"later\n",count:15)))
    }
    @MainActor func testTailNonEmptyReadsUpperScreenInTallTerminal() async {
        let c=Console(host:Host(id:"tall",name:"tall",group:"test"),item:RemoteSession(kind:.plain,name:"SSH"),create:false)
        defer {c.stop()}
        c.terminal.frame=NSRect(x:0,y:0,width:800,height:900)
        c.terminal.layoutSubtreeIfNeeded()
        c.terminal.feed(text:"\u{1b}[2J\u{1b}[1;1HWorking (12s • esc to interrupt)\r\nshift+← to answer question")
        let lines=c.terminal.visibleTailNonEmptyText(limit:24)
        let joined=lines.joined(separator:"\n")
        XCTAssertEqual(lines.count,2)
        XCTAssertTrue(SessionActivity.running(in:joined))
        XCTAssertTrue(joined.contains("to answer") && joined.contains("question"))
    }
    func testOnlyBackgroundFinishesAreUnread() {
        XCTAssertEqual(SessionActivity.idle.finished(viewed:false),.idle)
        XCTAssertEqual(SessionActivity.running.finished(viewed:false),.unread)
        XCTAssertEqual(SessionActivity.running.finished(viewed:true),.idle)
        XCTAssertEqual(SessionActivity.idle.finished(viewed:false,exited:true),.unread)
        XCTAssertEqual(SessionActivity.unread.finished(viewed:false),.unread)
        XCTAssertEqual(SessionActivity.unread.acknowledged,.idle)
        XCTAssertEqual(SessionActivity.running.acknowledged,.running)
    }
    @MainActor func testGroupingRecencyAndUnread() async throws {
        let model=Workspace()
        let a=Host(id:"test-a",name:"主机",group:"测试")
        let b=Host(id:"test-b",name:"主机",group:"测试")
        model.hosts=[a,b];model.selected=a
        let previous=UserDefaults.standard.string(forKey:"lastHost")
        defer { UserDefaults.standard.set(previous,forKey:"lastHost") }
        for i in 0...7 {
            let c=Console(host:i==0 ? b:a,item:RemoteSession(kind:.tmux,name:"work-\(i)"),create:false)
            c.lastOpened=UInt64(i)
            model.consoles.append(c)
        }
        let older=model.consoles[1]
        older.activity = .unread
        let groups=model.openServers()
        XCTAssertEqual(groups.map(\.id),["test-a","test-b"])
        XCTAssertEqual(groups[0].visible(expanded:false).map(\.item.name),["work-7","work-6","work-5","work-4","work-3"])
        XCTAssertEqual(groups[0].visible(expanded:true).count,7)
        XCTAssertTrue(groups[0].hasUnread(after:5))
        XCTAssertEqual(model.openServers(search:"work-1").first?.sessions.first?.id,older.id)
        model.foldedServers.insert(a.id)
        model.activate(older)
        XCTAssertEqual(older.activity,.idle)
        XCTAssertFalse(model.foldedServers.contains(a.id))
        XCTAssertEqual(model.openServers().first?.sessions.first?.id,older.id)
        model.jump(2)
        XCTAssertEqual(model.active?.item.name,"work-7")
        model.activate(model.consoles[0])
        XCTAssertEqual(model.openServers().map(\.id),[a.id,b.id])
        XCTAssertEqual(model.active?.host.id,b.id)
        XCTAssertEqual(model.consoles[0].host.id,b.id)
    }
    @MainActor func testLocalGroupAlwaysPrecedesRemoteGroups() async throws {
        let suite="dev.lyq.relay.test."+UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let model=Workspace(store:store)
        let hosts=["10","2","本机"].map{Host(id:"remote-"+$0,name:$0,group:"test")}
        model.hosts=hosts
        let remote=hosts.map{Console(host:$0,item:RemoteSession(kind:.tmux,name:"remote"),create:false)}
        model.consoles=remote
        let order=hosts.sorted(by:Host.orderedByName).map(\.id)
        XCTAssertEqual(model.openServers().map(\.id),order)
        model.openLocal()
        let first=try XCTUnwrap(model.active)
        model.openLocal()
        let latest=try XCTUnwrap(model.active)
        defer {model.close(first,force:true);model.close(latest,force:true)}
        model.foldedServers.insert(first.host.id)
        for c in remote {
            model.activate(c)
            XCTAssertEqual(model.openServers().map(\.id),[first.host.id]+order)
            XCTAssertEqual(model.openServers().first?.sessions.map(\.id),[latest.id,first.id])
        }
        XCTAssertTrue(model.foldedServers.contains(first.host.id))
        XCTAssertEqual(model.openServers(search:"本机").map(\.id),[first.host.id,hosts[2].id])
        XCTAssertEqual(model.openServers(search:"remote").map(\.id),order)
        model.jump(1)
        XCTAssertTrue(model.active===latest)
        XCTAssertFalse(model.foldedServers.contains(first.host.id))
        model.activate(first)
        XCTAssertEqual(model.openServers().first?.sessions.first?.id,first.id)
    }
    @MainActor func testServerNamesAreStableAcrossActivation() async {
        let model=Workspace()
        let hosts=["Host 10","Host 2","Host 1"].map{Host(id:$0,name:$0,group:"test")}
        let previous=UserDefaults.standard.string(forKey:"lastHost")
        defer {UserDefaults.standard.set(previous,forKey:"lastHost")}
        model.hosts=hosts;model.pinned=[]
        model.consoles=hosts.map{Console(host:$0,item:RemoteSession(kind:.tmux,name:"main"),create:false)}
        let expected=["Host 1","Host 2","Host 10"]
        for c in model.consoles+model.consoles.reversed() {
            model.activate(c)
            XCTAssertEqual(model.openServers().map(\.host.name),expected)
            XCTAssertEqual(model.sections.flatMap(\.1).map(\.name),expected)
        }
    }

    @MainActor func testRecordActionUpdatesIdleClockWithoutBroadcastingConsoleObjectWillChange() async {
        let c=Console(host:Host(id:"idle",name:"Idle",group:"test"),item:RemoteSession(kind:.plain,name:"SSH"),create:false)
        defer { c.stop() }
        c.restoreLastAction(Date().addingTimeInterval(-180))
        let revBefore=c.idleClock.revision

        var consoleBroadcasts=0
        let cancellable=c.objectWillChange.sink { _ in consoleBroadcasts += 1 }
        defer { cancellable.cancel() }

        c.recordAction()
        try? await Task.sleep(for:.milliseconds(50))
        XCTAssertEqual(consoleBroadcasts,0,"Stale recordAction must update idleClock instead of broadcasting Console.objectWillChange")
        XCTAssertGreaterThan(c.idleClock.revision,revBefore)
    }
}
