import AppKit
import SwiftTerm
import XCTest
@testable import Relay

final class ClipboardTests:XCTestCase {
    func testInterruptRequiresNoLocalSelection() {
        XCTAssertEqual(TerminalKey.match(8,.control,composing:false,selected:true),.copy)
        XCTAssertNil(TerminalKey.match(8,.control,composing:false,selected:false))
        XCTAssertEqual(TerminalKey.match(8,.command,composing:false),.copy)
        XCTAssertNil(TerminalKey.match(8,.control,composing:true,selected:true))
        XCTAssertNil(TerminalKey.match(9,.control,composing:true))
        XCTAssertEqual(TerminalKey.match(9,[.command,.control],composing:false),.bytes("\u{16}"))
    }

    @MainActor func testLocalSelectionRoundTrip() async throws {
        let c=Console(host:Host(id:"local",name:"local",group:"test"),
                      item:RemoteSession(kind:.plain,name:"SSH"),create:false)
        let board=NSPasteboard.withUniqueName()
        defer {board.releaseGlobally()}
        let line="文字 A_B"
        c.terminal.feed(text:line)
        c.terminal.setSelectionRange(start:Position(col:0,row:0),end:Position(col:8,row:0))
        XCTAssertEqual(c.terminal.getSelection(),line)
        XCTAssertTrue(c.perform(.copy,board:board))
        XCTAssertFalse(c.terminal.selectionActive)
        XCTAssertEqual(board.string(forType:.string),line)
        XCTAssertFalse(c.terminal.copySelection(to:board))
        XCTAssertEqual(board.string(forType:.string),line)
        c.started=true
        defer {c.started=false}
        XCTAssertTrue(c.perform(.media,board:board))
        XCTAssertFalse(c.sending)
        board.clearContents()
        XCTAssertTrue(c.perform(.media,board:board))
    }
}
