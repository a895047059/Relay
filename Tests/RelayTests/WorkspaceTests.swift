import XCTest
@testable import Relay

final class WorkspaceTests:XCTestCase {
    func testOldHosts() throws {
        let legacy=Data(#"{"id":"dev","name":"开发","group":"我的服务器","address":"localhost","user":"test","port":"2022","custom":true}"#.utf8)
        let h=try JSONDecoder().decode(Host.self,from:legacy)
        XCTAssertEqual(h.method,.automatic)
        XCTAssertNil(h.secretID)
        XCTAssertEqual(h.arguments,["-p","2022","-l","test","--","localhost"])
    }
    func testHostEdits() throws {
        let h=Host(id:"old",name:"旧",group:"个人",address:"server",user:"demo",port:"22")
        var edit=h
        edit.name="新";edit.port="2223";edit.overrides=true;edit.login = .key;edit.identity="/private/a key"
        XCTAssertTrue(edit.arguments.contains("HostName=server"))
        XCTAssertTrue(edit.arguments.contains("2223"))
        XCTAssertTrue(edit.arguments.contains("/private/a key"))
        XCTAssertEqual(edit.arguments.last,"old")
        XCTAssertTrue(edit.arguments.contains("PreferredAuthentications=publickey"))
        XCTAssertFalse(edit.sameDestination(as:h))
        var original=h
        original.login = .password;original.secretID=UUID().uuidString
        edit.login = .password
        XCTAssertThrowsError(try edit.finalized(from:original,password:"",removePassword:false))
        XCTAssertTrue(original.batchOptions.contains("BatchMode=no"))
    }
    func testPreviewParsing() {
        let view=ScreenPreview("\u{1b}[31m下载 42%\u{1b}[0m\nWorking (1h 03m 32s • esc to interrupt)\n› Ask Codex to do anything\n95% context left")
        XCTAssertEqual(view.lines.first,"下载 42%")
        XCTAssertEqual(view.status,"运行中")
        XCTAssertEqual(view.time,"1h 03m 32s")
        XCTAssertEqual(view.percent,42)
        XCTAssertNil(ScreenPreview("85% context left").percent)
        XCTAssertNil(ScreenPreview("GPU 66% CPU 32%").percent)
        XCTAssertEqual(ScreenPreview("shift+← to answer").status,"待回复")
        XCTAssertEqual(ScreenPreview("下载 100%").percent,100)
        XCTAssertEqual(ScreenPreview("完成 0%").percent,0)
        XCTAssertNil(ScreenPreview("progress 120%").percent)
        XCTAssertEqual(ScreenPreview((0...250).map(String.init).joined(separator:"\n")).lines.count,8)
    }
    func testReadOnlyCommand() {
        let script=PreviewConnection.script([.init(kind:.tmux,name:"work-3"),.init(kind:.zmx,name:"新建"),.init(kind:.zmx,name:"-bad;error")])
        XCTAssertTrue(script.contains("capture-pane -p -t '=work-3:'"))
        XCTAssertTrue(script.contains("history --screen '新建'"))
        for forbidden in ["send-keys","attach","-bad","kill-","resize-","error"] {XCTAssertFalse(script.contains(forbidden))}
    }
    func testThemes() throws {
        let t=try XCTUnwrap(TerminalTheme.parse("background = #010203\nforeground = fefefe\npalette = 2=#123abc\ncommand = ignored\npalette = 300=#feffff",name:"测试"))
        XCTAssertTrue(t.dark)
        XCTAssertEqual(t.palette[2],0x123abc)
        XCTAssertEqual(t.palette.count,16)
        XCTAssertNil(TerminalTheme.parse("command = ignored",name:"bad"))
        for theme in TerminalTheme.presets {
            let a=TerminalTheme.luminance(theme.bg),b=TerminalTheme.luminance(theme.fg)
            XCTAssertGreaterThan((max(a,b)+0.05)/(min(a,b)+0.05),10)
        }
    }
}
