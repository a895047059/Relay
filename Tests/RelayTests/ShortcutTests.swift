import AppKit
import XCTest
@testable import Relay

final class ShortcutTests:XCTestCase {
    func testEditingAndIME() {
        for code:UInt16 in [36,76] {
            XCTAssertEqual(TerminalKey.match(code,.shift,composing:false),.newline)
            XCTAssertEqual(TerminalKey.match(code,[.option,.numericPad],composing:false),.newline)
            XCTAssertNil(TerminalKey.match(code,.shift,composing:true))
            XCTAssertNil(TerminalKey.match(code,[],composing:false))
        }
        XCTAssertEqual(TerminalKey.match(123,[.option,.function],composing:false),.bytes("\u{1b}b"))
        XCTAssertEqual(TerminalKey.match(124,.command,composing:false),.bytes("\u{5}"))
        XCTAssertEqual(TerminalKey.match(51,.option,composing:false),.bytes("\u{17}"))
        XCTAssertNil(TerminalKey.match(53,.control,composing:false))
        XCTAssertNil(TerminalKey.match(53,[],composing:false))
        XCTAssertNil(TerminalKey.match(8,.control,composing:false))
        XCTAssertNil(TerminalKey.match(48,.shift,composing:false))
    }

    func testPasteShortcuts() {
        XCTAssertEqual(TerminalKey.match(9,.command,composing:false),.paste)
        XCTAssertEqual(TerminalKey.match(9,.control,composing:false),.media)
        XCTAssertEqual(TerminalKey.match(9,[.command,.shift],composing:false),.textOnly)
        XCTAssertEqual(TerminalKey.match(9,[.command,.option],composing:false),.path)
        XCTAssertNil(TerminalKey.match(9,.command,composing:true))
        XCTAssertNil(TerminalKey.match(9,[.option,.control],composing:false))
        XCTAssertNil(TerminalClipboard.localFiles("cat /etc/hosts"))
        XCTAssertNil(TerminalClipboard.localFiles("/tmp/a\nother"))
        XCTAssertNil(TerminalClipboard.localFiles("https://example.com/a"))
        XCTAssertEqual(TerminalClipboard.localFiles("'/tmp/文 稿'\n~/file")?.map(\.lastPathComponent),["文 稿","file"])
    }

    @MainActor func testClipboardPriority() async throws {
        let b=NSPasteboard.withUniqueName()
        defer {b.releaseGlobally()}
        b.clearContents()
        b.setString("/tmp/abc",forType:.string)
        XCTAssertNil(TerminalClipboard.read(b,preferImage:false))
        XCTAssertNil(TerminalClipboard.read(b,preferImage:true))
        b.setData(Data([1]),forType:.png)
        XCTAssertNil(TerminalClipboard.read(b,preferImage:false))
        guard case .image(_,true)?=TerminalClipboard.read(b,preferImage:true) else {return XCTFail("Expected image")}
        b.clearContents()
        b.setData(Data([1]),forType:.tiff)
        guard case .image(_,false)?=TerminalClipboard.read(b,preferImage:false) else {return XCTFail("Expected TIFF")}
        b.clearContents()
        let urls=["/tmp/测试 1","/tmp/测试 2"].map {URL(fileURLWithPath:$0)}
        XCTAssertTrue(b.writeObjects(urls as [NSURL]))
        guard case let .files(items)?=TerminalClipboard.read(b,preferImage:false) else {return XCTFail("Expected files")}
        XCTAssertEqual(items.map(\.path),urls.map(\.path))
    }

    private func fixture(_ run:(URL,URL)throws->Void) throws {
        let fm=FileManager.default
        let work=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dst=work.appendingPathComponent("stage")
        try fm.createDirectory(at:dst,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:work)}
        try run(work,dst)
    }
    func testBatchAndUntrustedResponse() throws {
        try fixture {base,dst in
            let urls=["中文 abc.txt","中文_abc.txt","$(id) ;\nwhoami"].map {base.appendingPathComponent($0)}
            for file in urls {try Data("内容".utf8).write(to:file)}
            let batch=try TransferBatch.prepare(.files(urls),at:dst)
            XCTAssertEqual(batch.names,["中文_abc.txt","2-中文_abc.txt","id____whoami"])
            XCTAssertFalse(batch.command.contains("$(id)"))
            let valid=batch.marker+"/tmp/"+batch.marker
            XCTAssertEqual(try batch.paths("banner\n"+valid+"\n").count,3)
            for prefix in ["/tmp/a b/","/tmp/../","/tmp/$(cmd)/","../"] {
                XCTAssertThrowsError(try batch.paths(batch.marker+prefix+batch.marker))
            }
            XCTAssertThrowsError(try batch.paths(valid+"\nmore"))
        }
    }
    func testLimitsAndFolderConsent() throws {
        try fixture {base,dst in
            let file=base.appendingPathComponent("sparse")
            try Data().write(to:file)
            let handle=try FileHandle(forWritingTo:file)
            try handle.truncate(atOffset:UInt64(TransferBatch.limit+1))
            try handle.close()
            XCTAssertThrowsError(try TransferBatch.prepare(.files([file]),at:dst))
        }
        try fixture {base,dst in
            let dir=base.appendingPathComponent("folder")
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
            XCTAssertThrowsError(try TransferBatch.prepare(.files([dir]),at:dst))
        }
        try fixture {base,dst in
            let dir=base.appendingPathComponent("folder")
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
            try FileManager.default.createSymbolicLink(at:dir.appendingPathComponent("link"),withDestinationURL:base)
            XCTAssertThrowsError(try TransferBatch.prepare(.files([dir]),at:dst,allowFolders:true))
        }
        try fixture {_,dst in
            XCTAssertThrowsError(try TransferBatch.prepare(.files(Array(repeating:dst,count:51)),at:dst))
            XCTAssertThrowsError(try TransferBatch.pngData(Data([1,2]),alreadyPNG:true))
        }
    }
}
