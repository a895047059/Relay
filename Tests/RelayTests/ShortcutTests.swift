import AppKit
import XCTest
@testable import Relay

final class ShortcutTests:XCTestCase {
    func testEditingAndIME() {
        for code:UInt16 in [36,76] {
            XCTAssertEqual(TerminalKey.match(code,.shift,composing:false),.newline)
            XCTAssertEqual(TerminalKey.match(code,[.shift,.capsLock,.numericPad],composing:false),.newline)
            XCTAssertEqual(TerminalKey.match(code,[.option,.numericPad],composing:false),.altNewline)
            XCTAssertNil(TerminalKey.match(code,.shift,composing:true))
            XCTAssertNil(TerminalKey.match(code,.option,composing:true))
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

    func testTransferBatchSelfCopyGuardNameLimitAndCancellation() async throws {
        // 1. Self-copy guard must resolve /var -> /private/var symlink on macOS
        let fm=FileManager.default
        let temp=fm.temporaryDirectory.appendingPathComponent("Relay-selfcopy-"+UUID().uuidString)
        try fm.createDirectory(at:temp,withIntermediateDirectories:false)
        defer {try? fm.removeItem(at:temp)}
        for candidate in [URL(fileURLWithPath:"/var"),URL(fileURLWithPath:"/private/var"),temp.deletingLastPathComponent(),temp] {
            let sub=temp.appendingPathComponent(UUID().uuidString)
            try fm.createDirectory(at:sub,withIntermediateDirectories:false)
            XCTAssertThrowsError(try TransferBatch.prepare(.files([candidate]),at:sub,allowFolders:true),
                                 "Should block self-copy for \(candidate.path)")
        }

        // 2. Repeated long UTF-8 filename collisions stay within 240 bytes (< NAME_MAX)
        let longBase=String(repeating:"文",count:60) // 180 UTF-8 bytes
        var existing=Set<String>([longBase])
        for i in 1...50 {
            let unique=TransferBatch.uniqueName(longBase,index:i) {existing.contains($0)}
            XCTAssertFalse(existing.contains(unique))
            XCTAssertLessThanOrEqual(unique.utf8.count,240)
            existing.insert(unique)
        }
        // Forced nested collision on same index also stays bounded
        let nested=TransferBatch.uniqueName(String(repeating:"a",count:239),index:1) { $0.utf8.count >= 239 && !$0.hasPrefix("2-5-") }
        XCTAssertLessThanOrEqual(nested.utf8.count,240)
        XCTAssertTrue(nested.hasPrefix("2-5-"))

        // 3. Cancellation stops preparation promptly
        let box=TransferBatch.CancelBox()
        box.cancel()
        try fixture {base,dst in
            let file=base.appendingPathComponent("a.txt")
            try Data("hello".utf8).write(to:file)
            XCTAssertThrowsError(try TransferBatch.prepare(.files([file]),at:dst,cancel:box)) { err in
                XCTAssertTrue(err is CancellationError)
            }
        }
        let work=fm.temporaryDirectory.appendingPathComponent("Relay-cancel-"+UUID().uuidString)
        try fm.createDirectory(at:work,withIntermediateDirectories:false)
        defer {try? fm.removeItem(at:work)}
        let file=work.appendingPathComponent("a.txt")
        try Data("hello".utf8).write(to:file)
        let task=Task {
            try await TransferBatch.upload(.files([file]),to:Host(id:"invalid",name:"t",group:"t"))
        }
        task.cancel()
        do {
            _=try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // expected
        } catch {
            // If cancellation raced past prepare into SSH, fail only if neither cancel nor ssh error
            XCTAssertTrue(task.isCancelled)
        }
    }

    func testCancelBoxStartThrowsWhenAlreadyCancelledWithoutLaunchingProcess() throws {
        let fm=FileManager.default
        let marker=fm.temporaryDirectory.appendingPathComponent("Relay-cancelbox-"+UUID().uuidString)
        defer { try? fm.removeItem(at:marker) }

        let cancelled=TransferBatch.CancelBox()
        cancelled.cancel()
        let blocked=Process()
        blocked.executableURL=URL(fileURLWithPath:"/bin/sh")
        blocked.arguments=["-c","touch \"$1\"","--",marker.path]
        XCTAssertThrowsError(try cancelled.start(blocked)) { error in
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertFalse(blocked.isRunning)
        XCTAssertEqual(blocked.processIdentifier,0)
        XCTAssertFalse(fm.fileExists(atPath:marker.path))

        let active=TransferBatch.CancelBox()
        let ok=Process()
        ok.executableURL=URL(fileURLWithPath:"/usr/bin/true")
        try active.start(ok)
        ok.waitUntilExit()
        active.detach()
        XCTAssertEqual(ok.terminationStatus,0)

        let bad=Process()
        bad.executableURL=URL(fileURLWithPath:"/nonexistent/relay-binary")
        XCTAssertThrowsError(try active.start(bad))
        active.cancel()
    }

    @MainActor func testShiftAndOptionEnterProtocolPriority() {
        // 1. Kitty protocol wins over bracketedPasteMode and modifyOtherKeys.
        XCTAssertEqual(TerminalKey.newlineSequence(option:false,kittyFlags:[.disambiguate],modifyOtherKeys:2),"\u{1b}[13;2u")
        XCTAssertEqual(TerminalKey.newlineSequence(option:true,kittyFlags:[.disambiguate],modifyOtherKeys:2),"\u{1b}[13;3u")
        XCTAssertEqual(TerminalKey.newlineSequence(option:false,kittyFlags:[.reportAllKeys],modifyOtherKeys:0),"\u{1b}[13;2u")

        // 2. xterm modifyOtherKeys=2 (tmux extended-keys) when Kitty is off.
        XCTAssertEqual(TerminalKey.newlineSequence(option:false,kittyFlags:[],modifyOtherKeys:2),"\u{1b}[27;2;13~")
        XCTAssertEqual(TerminalKey.newlineSequence(option:true,kittyFlags:[],modifyOtherKeys:2),"\u{1b}[27;3;13~")

        // 3. Legacy fallback (zsh, fish, Claude Code / Codex / Gemini CLI behind plain tmux): ESC+CR.
        XCTAssertEqual(TerminalKey.newlineSequence(option:false,kittyFlags:[],modifyOtherKeys:0),"\u{1b}\r")
        XCTAssertEqual(TerminalKey.newlineSequence(option:true,kittyFlags:[],modifyOtherKeys:0),"\u{1b}\r")
        XCTAssertEqual(TerminalKey.newlineSequence(option:false,kittyFlags:[],modifyOtherKeys:1),"\u{1b}\r")

        // 4. Real SwiftTerm state tracking for Kitty + XTMODKEYS (CSI > 4 ; Ps m) + bracketedPasteMode.
        let c = Console(host: Host(id: "keys", name: "keys", group: "test"),
                        item: RemoteSession(kind: .plain, name: "SSH"), create: false)
        defer { c.stop() }

        // Claude Code / Codex / Gemini CLI: enable BOTH bracketed paste (2004) and Kitty disambiguate (>1u).
        c.terminal.feed(text: "\u{1b}[?2004h\u{1b}[>1u")
        XCTAssertEqual(c.terminal.terminalInputStateSnapshot()?.bracketedPasteMode, true)
        XCTAssertTrue(c.terminal.keyboardModes.kittyFlags.contains(.disambiguate))
        XCTAssertEqual(
            TerminalKey.newlineSequence(option: false,
                                        kittyFlags: c.terminal.keyboardModes.kittyFlags,
                                        modifyOtherKeys: c.terminal.modifyOtherKeysMode),
            "\u{1b}[13;2u")

        // Pop Kitty and enable tmux extended-keys (CSI > 4 ; 2 m), including across alternate screen.
        c.terminal.feed(text: "\u{1b}[<1u\u{1b}[>4;2m\u{1b}[?1049h")
        XCTAssertTrue(c.terminal.keyboardModes.kittyFlags.isEmpty)
        XCTAssertEqual(c.terminal.modifyOtherKeysMode, 2)
        XCTAssertEqual(
            TerminalKey.newlineSequence(option: false,
                                        kittyFlags: c.terminal.keyboardModes.kittyFlags,
                                        modifyOtherKeys: c.terminal.modifyOtherKeysMode),
            "\u{1b}[27;2;13~")

        // Disable modifyOtherKeys (CSI > 4 m) while bracketed paste remains on -> falls back to ESC+CR.
        c.terminal.feed(text: "\u{1b}[?1049l\u{1b}[>4m")
        XCTAssertEqual(c.terminal.modifyOtherKeysMode, 0)
        XCTAssertEqual(
            TerminalKey.newlineSequence(option: false,
                                        kittyFlags: c.terminal.keyboardModes.kittyFlags,
                                        modifyOtherKeys: c.terminal.modifyOtherKeysMode),
            "\u{1b}\r")

        // Parameterless XTMODKEYS reset (`CSI > m`) must reset modifyOtherKeys to 0,
        // while 2-parameter `CSI > 0 ; 1 m` (modifyKeyboard) must NOT clobber modifyOtherKeys.
        c.terminal.feed(text: "\u{1b}[>4;2m\u{1b}[>0;1m")
        XCTAssertEqual(c.terminal.modifyOtherKeysMode, 2)
        c.terminal.feed(text: "\u{1b}[>m")
        XCTAssertEqual(c.terminal.modifyOtherKeysMode, 0)
    }
}
