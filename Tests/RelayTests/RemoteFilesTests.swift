import AppKit
import XCTest
@testable import Relay

final class RemoteFilesTests:XCTestCase {
    func testPathHit() {
        let line="• 本地安装包：~/Downloads/示例文稿_0.6.6_aarch64.dmg，已完成"
        let index=(line as NSString).range(of:"示例").location
        XCTAssertEqual(TerminalFilePath.resolve((nil,false,line,index)),"~/Downloads/示例文稿_0.6.6_aarch64.dmg")
        XCTAssertNil(TerminalFilePath.resolve((nil,false,line,1)))
        XCTAssertEqual(TerminalFilePath.resolve((nil,false,"'~/a b/文件.html'",5)),"~/a b/文件.html")
        XCTAssertEqual(TerminalFilePath.parse("file:///tmp/a%20b.png"),"/tmp/a b.png")
        XCTAssertEqual(TerminalFilePath.parse("file://localhost/tmp/a.png"),"/tmp/a.png")
        XCTAssertEqual(TerminalFilePath.parse("src/Test.swift:122-128"),"src/Test.swift")
        XCTAssertEqual(TerminalFilePath.parse("Sources/Relay/Hosts.swift:42:10:"),"Sources/Relay/Hosts.swift")
        XCTAssertEqual(TerminalFilePath.parse("Sources/Relay/Hosts.swift:42:"),"Sources/Relay/Hosts.swift")
        XCTAssertEqual(TerminalFilePath.parse("报告.html"),"报告.html")
        for bad in ["https://a/file.zip","//host/a.txt","file:///tmp/a%00b","file:///tmp/a%0ab","file://evil.example/etc/passwd","/","ftp://host/n.jpg","/tmp/x\n/hello","2026/12/17"] {
            XCTAssertNil(TerminalFilePath.parse(bad))
        }
        XCTAssertNil(TerminalFilePath.resolve(("https://example.com",true,"/tmp/f.png",3)))
    }

    func testThinkingContextFilterPrecisionAndNoFalsePositives() {
        // 1. Style layer: dim / italic / muted gray always excluded.
        let normalRow = "Sources/Relay/Console.swift"
        XCTAssertTrue(TerminalFilePath.isThinkingContext(row: normalRow, previousRows: [], isDimOrItalic: true))
        XCTAssertNil(TerminalFilePath.resolve((nil, false, normalRow, 5, [], true)))

        // 2. Single-row thinking & tool-trace headers / tree branches.
        let thinkingRows = [
            "• Thought for 12s about Sources/Relay/Console.swift",
            "▸ Thought for 3s",
            "▾ Thought for 1m 4s",
            "⠋ Thinking about Sources/Relay/TerminalKeys.swift",
            "◦ Thinking…",
            "• 已思考 5 秒",
            "思考中：检查 Sources/Relay/TerminalPaste.swift",
            "• Explored Sources/Relay/Console.swift",
            "• Read Sources/Relay/Console.swift",
            "• Searched for copy in Sources/Relay/TerminalPaste.swift",
            "• Edited Sources/Relay/TerminalKeys.swift",
            "• Ran swift test",
            "• Used Read",
            "◦ Used Grep",
            "⏺ Read(Sources/Relay/Console.swift)",
            "  └ Read Sources/Relay/Console.swift",
            "  ├ Search Sources/Relay/TerminalKeys.swift",
            "  ⎿  Read 120 lines from Sources/Relay/Console.swift"
        ]
        for row in thinkingRows {
            XCTAssertTrue(TerminalFilePath.isThinkingContext(row: row), "Expected thinking row: \(row)")
        }

        // Vertical-bar continuation ("│ ...") is excluded ONLY inside an active thinking/tool block.
        XCTAssertTrue(TerminalFilePath.isThinkingContext(
            row: "  │ Sources/Relay/TerminalPaste.swift",
            previousRows: ["• Explored", "  └ Read Sources/Relay/Console.swift"]))
        XCTAssertTrue(TerminalFilePath.isThinkingContext(
            row: "│ Checking Sources/Relay/TerminalPaste.swift",
            previousRows: ["• Thought for 5s", "│ First thought line"]))

        // 3. Indented continuation inside an open thinking/exploration block.
        XCTAssertTrue(TerminalFilePath.isThinkingContext(
            row: "  Inspecting Sources/Relay/TerminalKeys.swift",
            previousRows: ["▸ Thought for 8s", "  First checking input routing."]))
        XCTAssertTrue(TerminalFilePath.isThinkingContext(
            row: "    Sources/Relay/TerminalPaste.swift",
            previousRows: ["• Explored", "  └ Read Sources/Relay/Console.swift"]))
        XCTAssertTrue(TerminalFilePath.isThinkingContext(
            row: "  Second paragraph: Sources/Relay/Hosts.swift",
            previousRows: ["▾ Thought for 12s", "  First paragraph.", ""]))

        // 4. Anti-false-positive checks: normal answer prose, bullets, compiler errors, git/ls/tree output.
        let allowedRows = [
            "Modified Sources/Relay/Console.swift",
            "Edited Sources/Relay/Console.swift to fix copy",
            "Read Sources/Relay/Console.swift for details",
            "• 本地安装包：~/Downloads/示例文稿_0.6.6_aarch64.dmg，已完成",
            "- Sources/Relay/Console.swift",
            "Sources/Relay/Hosts.swift:42:10: error: cannot find 'foo'",
            "M Sources/Relay/TerminalKeys.swift",
            "-rw-r--r-- 1 user staff 1234 Sources/Relay/Console.swift",
            "├── Sources/Relay/Console.swift",
            "└── Sources/Relay/TerminalPaste.swift",
            "│   ├── Sources/Relay/Console.swift",
            "│   └── Sources/Relay/TerminalKeys.swift",
            "│ Sources/Relay/Console.swift │ modified │",
            "│ Sources/Relay/Console.swift │",
            "│ Sources/Relay/StandaloneQuote.swift"
        ]
        for row in allowedRows {
            XCTAssertFalse(TerminalFilePath.isThinkingContext(row: row), "Must NOT filter normal row: \(row)")
        }

        // Box-drawing table rows & `tree` subdirectory rows must stay clickable even after a thinking block.
        XCTAssertFalse(TerminalFilePath.isThinkingContext(
            row: "│ Sources/Relay/Console.swift │ ok │",
            previousRows: ["• Thought for 5s", "  Checking files", ""]))
        XCTAssertFalse(TerminalFilePath.isThinkingContext(
            row: "│   ├── Sources/Relay/Console.swift",
            previousRows: ["• Thought for 5s", "  Checking files", "", "."]))

        // Normal unindented answer right after a thinking block stays clickable.
        XCTAssertFalse(TerminalFilePath.isThinkingContext(
            row: "Modified Sources/Relay/Console.swift",
            previousRows: ["• Thought for 5s", "  Checking Sources/Relay/Hosts.swift", ""]))

        // Indented list under a normal answer heading after a thinking block stays clickable.
        XCTAssertFalse(TerminalFilePath.isThinkingContext(
            row: "  - Sources/Relay/Console.swift",
            previousRows: ["• Thought for 5s", "  Checking Sources/Relay/Hosts.swift", "", "Changed files:"]))

        // git status indented output stays clickable.
        XCTAssertFalse(TerminalFilePath.isThinkingContext(
            row: "\tmodified:   Sources/Relay/Hosts.swift",
            previousRows: ["$ git status", "Changes not staged for commit:"]))
    }

    @MainActor func testRelayTerminalSuppressesHoverAndClickInThinkingLayer() throws {
        let c = Console(host: Host(id: "think", name: "think", group: "test"),
                        item: RemoteSession(kind: .plain, name: "SSH"), create: false)
        defer { c.stop() }
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 420),
                           styleMask: [.titled], backing: .buffered, defer: false)
        let surround = TerminalSurround(frame: NSRect(x: 0, y: 0, width: 720, height: 420))
        surround.console = c
        c.surround = surround
        c.terminal.frame = surround.bounds
        surround.addSubview(c.terminal)
        win.contentView = surround
        // Move lastAction into the past so pointerCursor does not skip due to typing debounce,
        // and isolate from real host mouse button presses during test execution.
        c.restoreLastAction(Date().addingTimeInterval(-10))
        c.terminal.pressedMouseButtonsProvider = { 0 }

        c.terminal.feed(text:
            "\u{1b}[2mSources/Relay/DimFile.swift\u{1b}[0m\r\n" +
            "\u{1b}[3mSources/Relay/ItalicFile.swift\u{1b}[0m\r\n" +
            "\u{1b}[90mSources/Relay/GrayFile.swift\u{1b}[0m\r\n" +
            "▸ Thought for 4s\r\n" +
            "  Checking Sources/Relay/ThoughtBody.swift\r\n" +
            "  └ Read Sources/Relay/TreeFile.swift\r\n" +
            "\r\n" +
            "Modified Sources/Relay/NormalAnswer.swift\r\n" +
            "\u{1b}[2m\u{1b}]8;;file:///tmp/dim-link.swift\u{1b}\\Sources/Relay/DimOsc8.swift\u{1b}]8;;\u{1b}\\\u{1b}[0m")

        let dims = c.terminal.terminalDimensions
        let optimal = c.terminal.getOptimalFrameSize()
        let cellW = optimal.width / CGFloat(max(1, dims.cols))
        let cellH = optimal.height / CGFloat(max(1, dims.rows))
        func point(col: Int, row: Int) -> NSPoint {
            NSPoint(x: (CGFloat(col) + 0.5) * cellW,
                    y: c.terminal.bounds.height - (CGFloat(row) + 0.5) * cellH)
        }

        // Rows 0, 1, 2 (dim, italic, gray), row 4 (thought body), row 5 (tree line), row 8 (dim OSC 8):
        // none of them should resolve or show pointing hand.
        for (row, col) in [(0, 5), (1, 5), (2, 5), (4, 15), (5, 12), (8, 5)] {
            let pt = point(col: col, row: row)
            let hit = try XCTUnwrap(c.terminal.relayFileHit(at: pt))
            XCTAssertNil(TerminalFilePath.resolve(hit), "Row \(row) should be filtered as thinking layer")
            XCTAssertNotEqual(c.terminal.pointerCursor(at: pt, modifiers: []), NSCursor.pointingHand,
                              "Row \(row) must not show pointing hand")
        }

        // Clicking dim OSC 8 link (row 8) must NOT open FileWindow.
        let dimOscPt = c.terminal.convert(point(col: 5, row: 8), to: nil)
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: dimOscPt, modifierFlags: [],
                                                    timestamp: 1, windowNumber: win.windowNumber, context: nil,
                                                    eventNumber: 1, clickCount: 1, pressure: 1))
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: dimOscPt, modifierFlags: [],
                                                  timestamp: 2, windowNumber: win.windowNumber, context: nil,
                                                  eventNumber: 2, clickCount: 1, pressure: 0))
        c.terminal.mouseDown(with: down)
        c.terminal.mouseUp(with: up)
        XCTAssertNil(c.files)

        // Row 7 ("Modified Sources/Relay/NormalAnswer.swift") MUST resolve and show pointing hand!
        let normalPt = point(col: 14, row: 7)
        let normalHit = try XCTUnwrap(c.terminal.relayFileHit(at: normalPt))
        XCTAssertFalse(normalHit.isDimOrItalic)
        XCTAssertEqual(TerminalFilePath.resolve(normalHit), "Sources/Relay/NormalAnswer.swift")
        XCTAssertEqual(c.terminal.pointerCursor(at: normalPt, modifiers: []), NSCursor.pointingHand)
    }
    func testLocalDestinationIsExclusive() throws {
        let fm=FileManager.default,dir=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false)
        defer {try? fm.removeItem(at:dir)}
        for invalid in ["","..",".","../test","a/hello","bad\u{202e}gnp.exe","bad\u{2066}a","bad\u{2067}gpj.command","bad\u{2068}a","bad\u{2069}a","a\u{200e}b","a\u{200f}b","a\u{061c}b","a:b","\0",String(repeating:"a",count:241)] {
            XCTAssertFalse(RemoteFileTransfer.safeName(invalid),"Should reject \(invalid.debugDescription)")
        }
        XCTAssertTrue(RemoteFileTransfer.safeName(String(repeating:"a",count:240)))
        XCTAssertEqual(RemoteFileTransfer.resolvedDownloadName(headerName:"project",queryPath:".",isZip:true),"project.zip")
        XCTAssertEqual(RemoteFileTransfer.resolvedDownloadName(headerName:nil,queryPath:"/tmp/file.txt",isZip:false),"file.txt")
        let first=dir.appendingPathComponent("报告.zip")
        try fm.createSymbolicLink(at:first,withDestinationURL:dir.appendingPathComponent("absent"))
        for i in 2...5 {
            let tmp=dir.appendingPathComponent("new")
            try Data([UInt8(i)]).write(to:tmp)
            let saved=try RemoteFileTransfer.finish(tmp,in:dir,name:"报告.zip")
            XCTAssertEqual(saved.lastPathComponent,"报告 (\(i)).zip")
            XCTAssertEqual(try Data(contentsOf:saved),Data([UInt8(i)]))
        }
        XCTAssertFalse(fm.fileExists(atPath:first.path))
    }
    func testFileCommandIsDataOnly() throws {
        let name="evil';touch XXX; echo '"
        let q=FileQuery(RemoteSession(kind:.tmux,name:name),path:name,filter:name)
        XCTAssertFalse(try q.command().contains(name))
        XCTAssertThrowsError(try FileQuery(.init(kind:.plain,name:"ssh"),path:String(repeating:"a",count:9000)).command())
    }

    private func runReader(_ query:FileQuery) throws -> (status:Int32,header:[String:Any],body:Data) {
        let encoded=try JSONEncoder().encode(query).base64EncodedString()
        let p=Process(), out=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        p.arguments=["-I","-c",FileQuery.reader,encoded]
        p.standardOutput=out
        p.standardError=FileHandle.nullDevice
        try p.run()
        let data=out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let nl=try XCTUnwrap(data.firstIndex(of:10))
        let header=try XCTUnwrap(try JSONSerialization.jsonObject(with:data[..<nl]) as? [String:Any])
        return (p.terminationStatus,header,Data(data[(nl+1)...]))
    }

    func testReaderBoundariesAndSecurity() throws {
        let fm=FileManager.default
        let root=fm.temporaryDirectory.appendingPathComponent("relay-reader-"+UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:root)}
        let plain=RemoteSession(kind:.plain,name:"SSH")

        // 1. Plain text starting with "bm" must not be misdetected as BMP
        let bmText=root.appendingPathComponent("bm25_report")
        try Data("bm25 score = 0.92\n".utf8).write(to:bmText)
        let r1=try runReader(FileQuery(plain,cwd:root.path,path:bmText.path,action:"preview"))
        XCTAssertEqual(r1.status,0)
        XCTAssertEqual(r1.header["file"] as? String,bmText.path)
        XCTAssertTrue(r1.body.isEmpty)

        // Real BMP header (no extension) should be detected as previewable
        let realBmp=root.appendingPathComponent("realbmp")
        var bmpBytes=[UInt8](repeating:0,count:54)
        bmpBytes[0]=0x42; bmpBytes[1]=0x4d // "BM"
        bmpBytes[14]=40 // BITMAPINFOHEADER
        try Data(bmpBytes).write(to:realBmp)
        let r1b=try runReader(FileQuery(plain,cwd:root.path,path:realBmp.path,action:"preview"))
        XCTAssertEqual(r1b.status,0)
        XCTAssertEqual(r1b.header["size"] as? Int,54)
        XCTAssertNotNil(r1b.header["version"] as? String)

        // 2. >32MB previewable file returns error="large"; >32MB non-previewable returns file=path
        let bigPng=root.appendingPathComponent("huge.png")
        try Data().write(to:bigPng)
        let hPng=try FileHandle(forWritingTo:bigPng)
        try hPng.truncate(atOffset:33*1024*1024)
        try hPng.close()
        let r2=try runReader(FileQuery(plain,cwd:root.path,path:bigPng.path,action:"preview"))
        XCTAssertEqual(r2.status,0)
        XCTAssertEqual(r2.header["error"] as? String,"large")

        let bigDmg=root.appendingPathComponent("huge.dmg")
        try Data().write(to:bigDmg)
        let hDmg=try FileHandle(forWritingTo:bigDmg)
        try hDmg.truncate(atOffset:33*1024*1024)
        try hDmg.close()
        let r2b=try runReader(FileQuery(plain,cwd:root.path,path:bigDmg.path,action:"preview"))
        XCTAssertEqual(r2b.status,0)
        XCTAssertEqual(r2b.header["file"] as? String,bigDmg.path)

        // 3. Symlink followed by ".." must be rejected (not collapsed by normpath)
        let secret=root.appendingPathComponent("secret.txt")
        try Data("top".utf8).write(to:secret)
        let realSub=root.appendingPathComponent("sub")
        try fm.createDirectory(at:realSub,withIntermediateDirectories:false)
        let sym=root.appendingPathComponent("link")
        try fm.createSymbolicLink(at:sym,withDestinationURL:realSub)
        let r3=try runReader(FileQuery(plain,cwd:root.path,path:root.path+"/link/../secret.txt",action:"inspect"))
        XCTAssertEqual(r3.header["error"] as? String,"unsupported")
        let r3ok=try runReader(FileQuery(plain,cwd:root.path,path:root.path+"/sub/../secret.txt",action:"inspect"))
        XCTAssertEqual(r3ok.header["file"] as? String,secret.path)

        // 4. Relative "." folder download returns canonical directory name and handles "\" filenames safely
        let proj=root.appendingPathComponent("myproj")
        try fm.createDirectory(at:proj,withIntermediateDirectories:false)
        try Data("one".utf8).write(to:proj.appendingPathComponent("a\\b.txt"))
        try Data("two".utf8).write(to:proj.appendingPathComponent("a_b.txt"))
        try fm.createSymbolicLink(at:proj.appendingPathComponent("skip-link"),withDestinationURL:secret)
        let r4=try runReader(FileQuery(plain,cwd:proj.path,path:".",action:"download"))
        XCTAssertEqual(r4.status,0)
        XCTAssertEqual(r4.header["zip"] as? Bool,true)
        XCTAssertEqual(r4.header["name"] as? String,"myproj")
        let zipFile=root.appendingPathComponent("out.zip")
        try r4.body.write(to:zipFile)
        let listProc=Process(), listPipe=Pipe()
        listProc.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        listProc.arguments=["-c","import zipfile,sys,json; z=zipfile.ZipFile(sys.argv[1]); print(json.dumps(sorted(z.namelist())))",zipFile.path]
        listProc.standardOutput=listPipe
        try listProc.run()
        let listData=listPipe.fileHandleForReading.readDataToEndOfFile()
        listProc.waitUntilExit()
        XCTAssertEqual(listProc.terminationStatus,0)
        let names=try XCTUnwrap(try JSONSerialization.jsonObject(with:listData) as? [String])
        XCTAssertFalse(names.contains { $0.contains("\\") })
        XCTAssertFalse(names.contains { $0.contains("skip-link") })
        let filesInZip=names.filter { !$0.hasSuffix("/") }
        XCTAssertEqual(filesInZip.count,2)

        // 5. ZIP depth > 64 and > 1GiB sparse file must be rejected
        var deep=root.appendingPathComponent("deep")
        for i in 0..<66 { deep=deep.appendingPathComponent("d\(i)") }
        try fm.createDirectory(at:deep,withIntermediateDirectories:true)
        let r5=try runReader(FileQuery(plain,cwd:root.path,path:root.appendingPathComponent("deep").path,action:"download"))
        XCTAssertNotEqual(r5.status,0)

        let hugeDir=root.appendingPathComponent("hugedir")
        try fm.createDirectory(at:hugeDir,withIntermediateDirectories:false)
        let sparse=hugeDir.appendingPathComponent("big.bin")
        try Data().write(to:sparse)
        let hs=try FileHandle(forWritingTo:sparse)
        try hs.truncate(atOffset:1024*1024*1024 + 4096)
        try hs.close()
        let r5b=try runReader(FileQuery(plain,cwd:root.path,path:hugeDir.path,action:"download"))
        XCTAssertNotEqual(r5b.status,0)
    }
}
