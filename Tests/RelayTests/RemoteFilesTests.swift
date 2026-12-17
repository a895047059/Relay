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
        XCTAssertEqual(TerminalFilePath.parse("src/Test.swift:122-128"),"src/Test.swift")
        XCTAssertEqual(TerminalFilePath.parse("报告.html"),"报告.html")
        for bad in ["https://a/file.zip","//host/a.txt","file:///tmp/a%00b","/","ftp://host/n.jpg","/tmp/x\n/hello","2026/12/17"] {
            XCTAssertNil(TerminalFilePath.parse(bad))
        }
        XCTAssertNil(TerminalFilePath.resolve(("https://example.com",true,"/tmp/f.png",3)))
    }
    func testLocalDestinationIsExclusive() throws {
        let fm=FileManager.default,dir=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false)
        defer {try? fm.removeItem(at:dir)}
        for invalid in ["","..",".","../test","a/hello","bad\u{202e}gnp.exe","a:b","\0"] {
            XCTAssertFalse(RemoteFileTransfer.safeName(invalid))
        }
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
}
