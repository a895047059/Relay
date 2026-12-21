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
