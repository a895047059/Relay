import XCTest
@testable import Relay

final class RelayTests:XCTestCase {
    func testConfig() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:dir)}
        try FileManager.default.createDirectory(at:dir.appendingPathComponent("parts"),withIntermediateDirectories:true)
        try "Include parts/*.conf\nHost *\nHost second\nHost one".write(to:dir.appendingPathComponent("config"),atomically:true,encoding:.utf8)
        try "# @group Home（个人）\n# @desc 工作机\nHost one two *.lan\n User demo\n HostName localhost\n Port 2222\nInclude config\n".write(to:dir.appendingPathComponent("parts/one.conf"),atomically:true,encoding:.utf8)
        var reader=HostReader(folder:dir)
        let a=reader.load()
        XCTAssertEqual(a.map(\.id),["one","two","second"])
        XCTAssertEqual(a.first?.name,"工作机");XCTAssertEqual(a.first?.group,"个人")
        XCTAssertEqual(a.first?.endpoint,"demo@localhost:2222")
        XCTAssertEqual(a.first?.arguments,["--","one"])
    }
    func testInput() {
        for n in ["","-X","a/b","a;ls","$(id)","a b","a\nb","..","!","foo:bar",String(repeating:"t",count:65)] { XCTAssertFalse(RemoteSession.validName(n),n) }
        for n in ["dev-1","中文","app_v2","work.3"] { XCTAssertTrue(RemoteSession.validName(n),n) }
        for n in ["-oProxyCommand=cat","host name","a@b","a\nb"] {XCTAssertFalse(Host.safe(n))}
        XCTAssertTrue(Host.safe("::1"))
        XCTAssertEqual(SSH.quote("one'two"),"'one'\\''two'")
    }
    func testDiscovery() {
        let inv=Inventory("banner\nR_PLATFORM\tDarwin-arm64\nR_HAS_Z\t1\nR_HAS_T\t1\nR_Z\t开发\nR_T\twork-3\tcodex\t2\nR_Z\t;bad\n")
        XCTAssertEqual(inv.platform,"macos-aarch64")
        XCTAssertTrue(inv.tmux && inv.zmx)
        XCTAssertEqual(inv.entries.map(\.name),["开发","work-3"])
        XCTAssertEqual(inv.entries.last?.connected,true)
    }
    func testCommands() {
        let h=Host(id:"test",name:"T",group:"SSH",address:"example.net",user:"dev",port:"2022",custom:true)
        XCTAssertTrue(h.valid)
        XCTAssertEqual(h.arguments,["-p","2022","-l","dev","--","example.net"])
        XCTAssertNil(SSH.command(.init(kind:.plain,name:"SSH"),create:false))
        let z=RemoteSession(kind:.zmx,name:"dev")
        XCTAssertTrue(SSH.command(z,create:false)!.contains("|| {"))
        XCTAssertTrue(SSH.command(z,create:true,codex:true)!.hasSuffix("attach 'dev' codex"))
        let cmd=SSH.command(.init(kind:.tmux,name:"work-3"),create:false)!
        XCTAssertTrue(cmd.contains("attach-session -t ='work-3'"))
        XCTAssertFalse(cmd.contains("source-file"))
    }
}
