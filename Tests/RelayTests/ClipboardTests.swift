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

    func testJoinNamesRespectsLanguageSeparator() {
        let names=["a.png","b.png","c.png"]
        XCTAssertEqual(TerminalClipboard.joinNames(names,language:.simplified),"a.png、b.png、c.png")
        XCTAssertEqual(TerminalClipboard.joinNames(names,language:.traditional),"a.png、b.png、c.png")
        XCTAssertEqual(TerminalClipboard.joinNames(names,language:.japanese),"a.png、b.png、c.png")
        XCTAssertEqual(TerminalClipboard.joinNames(names,language:.english),"a.png, b.png, c.png")
        XCTAssertEqual(TerminalClipboard.joinNames(names,language:.german),"a.png, b.png, c.png")
        XCTAssertEqual(TerminalClipboard.joinNames(names,language:.korean),"a.png, b.png, c.png")
    }

    @MainActor func testControlEscapeIgnoredDuringIMEComposition() throws {
        let c=Console(host:Host(id:"ime",name:"ime",group:"test"),
                      item:RemoteSession(kind:.plain,name:"SSH"),create:false)
        defer {c.stop()}
        let win=NSWindow(contentRect:NSRect(x:0,y:0,width:600,height:400),styleMask:[.titled],backing:.buffered,defer:false)
        let surround=TerminalSurround(frame:NSRect(x:0,y:0,width:600,height:400))
        surround.console=c
        c.surround=surround
        surround.addSubview(c.terminal)
        win.contentView=surround
        XCTAssertTrue(win.makeFirstResponder(c.terminal))

        var backed=false
        surround.back={ backed=true }

        let esc=try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.control,timestamp:0,
                                               windowNumber:win.windowNumber,context:nil,characters:"\u{1b}",
                                               charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53))

        // While IME marked text is active, Ctrl+Esc must pass through to IME and not leave the terminal.
        c.terminal.setMarkedText("nihao",selectedRange:NSRange(location:5,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
        XCTAssertTrue(c.terminal.hasMarkedText())
        XCTAssertNotNil(surround.route(esc))
        XCTAssertFalse(backed)

        // Once composition finishes, Ctrl+Esc triggers back navigation.
        c.terminal.unmarkText()
        XCTAssertFalse(c.terminal.hasMarkedText())
        XCTAssertNil(surround.route(esc))
        XCTAssertTrue(backed)
    }
}
