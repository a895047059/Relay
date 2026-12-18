import XCTest
@testable import Relay

final class SessionIdleTests:XCTestCase {
    func testElapsedTime() {
        XCTAssertEqual(SessionIdle.label(-1),"刚刚操作")
        XCTAssertEqual(SessionIdle.label(59.9),"刚刚操作")
        XCTAssertEqual(SessionIdle.label(60),"未操作 1 分钟")
        XCTAssertEqual(SessionIdle.label(3599),"未操作 59 分钟")
        XCTAssertEqual(SessionIdle.label(3600),"未操作 1 小时")
        XCTAssertEqual(SessionIdle.label(7380),"未操作 2 小时 3 分")
        XCTAssertEqual(SessionIdle.label(86400),"未操作 1 天")
    }
    func testCompactElapsedTime() {
        XCTAssertEqual(SessionIdle.compact(-1),"刚刚")
        XCTAssertEqual(SessionIdle.compact(0),"刚刚")
        XCTAssertEqual(SessionIdle.compact(59.9),"刚刚")
        XCTAssertEqual(SessionIdle.compact(60),"1分")
        XCTAssertEqual(SessionIdle.compact(3599),"59分")
        XCTAssertEqual(SessionIdle.compact(3600),"1时")
        XCTAssertEqual(SessionIdle.compact(86399),"23时")
        XCTAssertEqual(SessionIdle.compact(86400),"1天")
        XCTAssertEqual(SessionIdle.compact(172800),"2天")
    }
    @MainActor func testRemoteScreenDoesNotResetIdleTime() async {
        let c=Console(host:Host(id:"idle",name:"test",group:"test"),item:RemoteSession(kind:.plain,name:"SSH"),create:false)
        let before=c.lastAction
        c.updateActivity("Working (4m 32s • esc to interrupt)")
        XCTAssertEqual(c.activity,.running)
        XCTAssertEqual(c.lastAction,before)
        c.finishActivity()
        XCTAssertEqual(c.lastAction,before)
        c.acknowledge()
        XCTAssertGreaterThan(c.lastAction,before)
        XCTAssertEqual(c.activity,.idle)
    }
}
