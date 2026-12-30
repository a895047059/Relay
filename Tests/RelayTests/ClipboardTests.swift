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

    @MainActor private func makeHostedConsole() -> (Console, NSWindow, TerminalSurround) {
        let c = Console(host: Host(id: "sel", name: "sel", group: "test"),
                        item: RemoteSession(kind: .plain, name: "SSH"), create: false)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
                           styleMask: [.titled], backing: .buffered, defer: false)
        let surround = TerminalSurround(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
        surround.console = c
        c.surround = surround
        c.terminal.frame = surround.bounds
        surround.addSubview(c.terminal)
        win.contentView = surround
        win.makeFirstResponder(c.terminal)
        return (c, win, surround)
    }

    @MainActor private func pointForCell(in terminal: RelayTerminal, col: Int, row: Int, xFraction: CGFloat = 0.5) -> NSPoint {
        let dims = terminal.terminalDimensions
        let optimal = terminal.getOptimalFrameSize()
        let cellW = optimal.width / CGFloat(max(1, dims.cols))
        let cellH = optimal.height / CGFloat(max(1, dims.rows))
        let x = (CGFloat(col) + xFraction) * cellW
        let y = terminal.bounds.height - (CGFloat(row) + 0.5) * cellH
        return NSPoint(x: x, y: y)
    }

    @MainActor func testSelectionLastColumnWideCharsAndTUIPaddingTrim() throws {
        let (c, _, _) = makeHostedConsole()
        defer { c.stop() }
        let cols = c.terminal.terminalDimensions.cols
        XCTAssertGreaterThan(cols, 20)

        // 1. Full-width row ending at the last column: drag to cols - 1 & selectAll must keep the last char.
        let fullRow = String(repeating: "a", count: cols - 1) + "Z"
        c.terminal.feed(text: fullRow)
        c.terminal.setSelectionRange(start: Position(col: 0, row: 0), end: Position(col: cols - 1, row: 0))
        XCTAssertEqual(c.terminal.getSelection(), fullRow)

        c.terminal.selectAll()
        XCTAssertEqual(c.terminal.getSelection(), fullRow)

        // 2. Wide Chinese characters: starting on the second cell of a wide char still copies it whole.
        c.terminal.feed(text: "\u{1b}[2J\u{1b}[H你好世界AB")
        c.terminal.setSelectionRange(start: Position(col: 1, row: 0), end: Position(col: 9, row: 0))
        XCTAssertEqual(c.terminal.getSelection(), "你好世界A")

        // 3. Multi-line TUI-padded rows trim trailing spaces, while soft-wrapped lines keep spaces and join.
        let padded1 = "hello" + String(repeating: " ", count: max(1, cols - 5))
        let padded2 = "world" + String(repeating: " ", count: max(1, cols - 5))
        c.terminal.feed(text: "\u{1b}[2J\u{1b}[H" + padded1 + "\r\n" + padded2)
        c.terminal.setSelectionRange(start: Position(col: 0, row: 0), end: Position(col: cols - 1, row: 1))
        XCTAssertEqual(c.terminal.getSelection(), "hello\nworld")

        // Soft-wrapped line preserves trailing space at wrap boundary and joins without newline.
        let wrapLead = String(repeating: "x", count: cols - 1) + " "
        c.terminal.feed(text: "\u{1b}[2J\u{1b}[H" + wrapLead + "tail")
        c.terminal.setSelectionRange(start: Position(col: 0, row: 0), end: Position(col: 4, row: 1))
        XCTAssertEqual(c.terminal.getSelection(), wrapLead + "tail")

        // Intentional partial-row trailing space (followed by non-blank text) is preserved.
        c.terminal.feed(text: "\u{1b}[2J\u{1b}[Hfoo  bar")
        c.terminal.setSelectionRange(start: Position(col: 0, row: 0), end: Position(col: 5, row: 0))
        XCTAssertEqual(c.terminal.getSelection(), "foo  ")
    }

    @MainActor func testRealMouseDragShiftBypassAndCopyPaths() throws {
        let (c, win, surround) = makeHostedConsole()
        defer { c.stop() }
        c.terminal.feed(text: "Hello 中文 World")

        // Enable mouse reporting (1000 + 1002 + 1006, like tmux / Claude Code / Codex).
        c.terminal.feed(text: "\u{1b}[?1000h\u{1b}[?1002h\u{1b}[?1006h")
        XCTAssertTrue(c.terminal.allowMouseReporting)

        // Hold Shift to start drag, then lift Shift BEFORE mouseUp — selection must stay local & intact!
        let pStart = c.terminal.convert(pointForCell(in: c.terminal, col: 0, row: 0, xFraction: 0.2), to: nil)
        let pMid = c.terminal.convert(pointForCell(in: c.terminal, col: 8, row: 0, xFraction: 0.8), to: nil)
        let pEnd = c.terminal.convert(pointForCell(in: c.terminal, col: 10, row: 0, xFraction: 0.5), to: nil)

        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: pStart, modifierFlags: .shift,
                                                    timestamp: 1, windowNumber: win.windowNumber, context: nil,
                                                    eventNumber: 1, clickCount: 1, pressure: 1))
        let drag = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: pMid, modifierFlags: [],
                                                    timestamp: 2, windowNumber: win.windowNumber, context: nil,
                                                    eventNumber: 2, clickCount: 1, pressure: 1))
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: pEnd, modifierFlags: [],
                                                  timestamp: 3, windowNumber: win.windowNumber, context: nil,
                                                  eventNumber: 3, clickCount: 1, pressure: 0))

        c.terminal.mouseDown(with: down)
        c.terminal.mouseDragged(with: drag)
        c.terminal.mouseUp(with: up)

        XCTAssertTrue(c.terminal.selectionActive)
        XCTAssertEqual(c.terminal.getSelection(), "Hello 中文")

        // Verify validateUserInterfaceItem and context menu for Copy.
        let copyMenuItem = NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        XCTAssertTrue(c.terminal.validateUserInterfaceItem(copyMenuItem))
        let contextMenu = try XCTUnwrap(c.terminal.menu(for: down))
        XCTAssertTrue(contextMenu.items.contains { $0.action == #selector(NSText.copy(_:)) })

        // Verify Cmd+C via TerminalSurround.route copies even while IME marked text is present.
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        c.terminal.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(c.terminal.copySelection(to: board))
        XCTAssertEqual(board.string(forType: .string), "Hello 中文")

        let cmdC = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                  timestamp: 4, windowNumber: win.windowNumber, context: nil,
                                                  characters: "c", charactersIgnoringModifiers: "c",
                                                  isARepeat: false, keyCode: 8))
        let previousGeneral = NSPasteboard.general.string(forType: .string)
        defer {
            if let previousGeneral {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(previousGeneral, forType: .string)
            }
        }
        XCTAssertNil(surround.route(cmdC))
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "Hello 中文")
        XCTAssertFalse(c.terminal.selectionActive)
        XCTAssertFalse(c.terminal.validateUserInterfaceItem(copyMenuItem))
        c.terminal.unmarkText()

        // Calling copy(_:) with no active selection must NOT overwrite the clipboard.
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("keep-me", forType: .string)
        c.terminal.copy(self)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "keep-me")
    }

    @MainActor func testSingleCellWideCharDragAndReverseMultilineWideDrag() throws {
        let (c, win, _) = makeHostedConsole()
        defer { c.stop() }
        c.terminal.feed(text: "中文测试\r\n下ABC好")

        // 1. Single wide-character drag: mouseDown at col 0 left -> mouseDragged past threshold still inside '中' (cols 0..1) -> mouseUp inside '中'.
        let p0 = c.terminal.convert(pointForCell(in: c.terminal, col: 0, row: 0, xFraction: 0.1), to: nil)
        let p1 = c.terminal.convert(pointForCell(in: c.terminal, col: 1, row: 0, xFraction: 0.8), to: nil)
        let p2 = c.terminal.convert(pointForCell(in: c.terminal, col: 1, row: 0, xFraction: 0.9), to: nil)

        let d1 = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: p0, modifierFlags: [],
                                                  timestamp: 1, windowNumber: win.windowNumber, context: nil,
                                                  eventNumber: 1, clickCount: 1, pressure: 1))
        let g1 = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: p1, modifierFlags: [],
                                                  timestamp: 2, windowNumber: win.windowNumber, context: nil,
                                                  eventNumber: 2, clickCount: 1, pressure: 1))
        let u1 = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: p2, modifierFlags: [],
                                                  timestamp: 3, windowNumber: win.windowNumber, context: nil,
                                                  eventNumber: 3, clickCount: 1, pressure: 0))
        c.terminal.mouseDown(with: d1)
        c.terminal.mouseDragged(with: g1)
        c.terminal.mouseUp(with: u1)
        XCTAssertTrue(c.terminal.selectionActive)
        XCTAssertEqual(c.terminal.getSelection(), "中")

        // 2. Single narrow-character drag within the same cell (col 2 on row 1 = 'A'): mouseDown -> drag > threshold -> mouseUp.
        let n0 = c.terminal.convert(pointForCell(in: c.terminal, col: 2, row: 1, xFraction: 0.05), to: nil)
        let n1 = c.terminal.convert(pointForCell(in: c.terminal, col: 2, row: 1, xFraction: 0.95), to: nil)
        let d2 = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: n0, modifierFlags: [],
                                                  timestamp: 4, windowNumber: win.windowNumber, context: nil,
                                                  eventNumber: 4, clickCount: 1, pressure: 1))
        let g2 = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: n1, modifierFlags: [],
                                                  timestamp: 5, windowNumber: win.windowNumber, context: nil,
                                                  eventNumber: 5, clickCount: 1, pressure: 1))
        let u2 = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: n1, modifierFlags: [],
                                                  timestamp: 6, windowNumber: win.windowNumber, context: nil,
                                                  eventNumber: 6, clickCount: 1, pressure: 0))
        c.terminal.mouseDown(with: d2)
        c.terminal.mouseDragged(with: g2)
        c.terminal.mouseUp(with: u2)
        XCTAssertTrue(c.terminal.selectionActive)
        XCTAssertEqual(c.terminal.getSelection(), "A")

        // 3. Reverse multiline drag starting on row 1 col 5 ('好' lead col 5) up to row 0 col 1 ('中' trailing col 1).
        let rStart = c.terminal.convert(pointForCell(in: c.terminal, col: 5, row: 1, xFraction: 0.2), to: nil)
        let rEnd = c.terminal.convert(pointForCell(in: c.terminal, col: 1, row: 0, xFraction: 0.8), to: nil)
        let d3 = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: rStart, modifierFlags: [],
                                                  timestamp: 7, windowNumber: win.windowNumber, context: nil,
                                                  eventNumber: 7, clickCount: 1, pressure: 1))
        let g3 = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: rEnd, modifierFlags: [],
                                                  timestamp: 8, windowNumber: win.windowNumber, context: nil,
                                                  eventNumber: 8, clickCount: 1, pressure: 1))
        let u3 = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: rEnd, modifierFlags: [],
                                                  timestamp: 9, windowNumber: win.windowNumber, context: nil,
                                                  eventNumber: 9, clickCount: 1, pressure: 0))
        c.terminal.mouseDown(with: d3)
        c.terminal.mouseDragged(with: g3)
        c.terminal.mouseUp(with: u3)
        XCTAssertTrue(c.terminal.selectionActive)
        XCTAssertEqual(c.terminal.getSelection(), "中文测试\n下ABC")
    }
}
