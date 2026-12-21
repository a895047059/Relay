import XCTest
@testable import Relay

final class TransferTests:XCTestCase {
    func testManifestAndLinks() throws {
        let fm=FileManager.default
        let dir=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir.appendingPathComponent("空"),withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:dir)}
        let file=dir.appendingPathComponent("稿件 ' 2.txt")
        try Data("test".utf8).write(to:file)
        let entries=try DirectoryUpload.Batch.build([dir]){true}
        XCTAssertEqual(entries.total,4)
        XCTAssertEqual(entries.items.count,3)
        XCTAssertEqual(entries.items.first?.size,-1)
        XCTAssertEqual(entries.items.first?.path,dir.lastPathComponent)
        XCTAssertTrue(entries.items.contains{$0.path==dir.lastPathComponent+"/空" && $0.size == -1})
        XCTAssertThrowsError(try DirectoryUpload.Batch.build([file,file]){true})
        XCTAssertThrowsError(try DirectoryUpload.Batch.build([file]){false})
        XCTAssertThrowsError(try DirectoryUpload.Batch.build([fm.homeDirectoryForCurrentUser]){true})
        try fm.createSymbolicLink(at:dir.appendingPathComponent("循环"),withDestinationURL:dir)
        XCTAssertThrowsError(try DirectoryUpload.Batch.build([dir]){true})
    }
    @MainActor func testConfirmRequiresExplicitAction() async throws {
        let name="dev.lyq.relay.tests."+UUID().uuidString
        let store=UserDefaults(suiteName:name)!
        defer {store.removePersistentDomain(forName:name)}
        let m=FileBrowser(host:Host(id:"test",name:"test",group:"test"),session:.init(kind:.plain,name:"SSH"),store:store)
        let choice=URL(fileURLWithPath:"/tmp/fixtures",isDirectory:true)
        m.ask("/tmp/a")
        XCTAssertNil(m.local.preferred)
        XCTAssertEqual(m.pending?.filename,"a")
        m.pending?.directory=choice
        m.reject()
        XCTAssertNil(m.local.preferred)
        m.local.remember(choice)
        let next=LocalFiles(store:store)
        XCTAssertEqual(next.preferred?.path,choice.path)
        m.ask("/tmp/备份",folder:true)
        XCTAssertEqual(m.pending?.filename,"备份.zip")
        XCTAssertEqual(m.pending?.directory.path,choice.path)
        XCTAssertFalse(m.busy)
        m.reject()
        var rejected=0
        m.ask("/tmp/a",directory:LocalFiles.downloads){error in if error != nil {rejected+=1}}
        XCTAssertTrue(m.pending?.explicitDestination==true)
        m.clearWindow()
        XCTAssertEqual(rejected,1)
        XCTAssertEqual(m.local.preferred?.path,choice.path)
        XCTAssertNil(m.pending)
        XCTAssertFalse(m.busy)
    }

    @MainActor func testLocalFilesFailureClearsStaleRows() async throws {
        let fm=FileManager.default
        let dir=fm.temporaryDirectory.appendingPathComponent("relay-local-"+UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:dir)}
        try Data("hi".utf8).write(to:dir.appendingPathComponent("sample.txt"))
        let suite="dev.lyq.relay.tests."+UUID().uuidString
        let store=UserDefaults(suiteName:suite)!
        defer {store.removePersistentDomain(forName:suite)}
        let local=LocalFiles(store:store)
        local.load(dir)
        for _ in 0..<40 where local.loading || local.rows.isEmpty {
            try await Task.sleep(nanoseconds:20_000_000)
        }
        XCTAssertEqual(local.rows.count,1)
        XCTAssertTrue(local.error.isEmpty)

        let missing=dir.appendingPathComponent("does-not-exist")
        local.load(missing)
        for _ in 0..<40 where local.loading {
            try await Task.sleep(nanoseconds:20_000_000)
        }
        XCTAssertTrue(local.rows.isEmpty)
        XCTAssertFalse(local.error.isEmpty)
        XCTAssertFalse(local.more)
        XCTAssertEqual(local.page,0)
    }

    func testDirectoryUploadBatchRejectsOversizedFile() throws {
        let fm=FileManager.default
        let dir=fm.temporaryDirectory.appendingPathComponent("relay-big-"+UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:dir)}
        let sparse=dir.appendingPathComponent("huge.bin")
        try Data().write(to:sparse)
        let fh=try FileHandle(forWritingTo:sparse)
        try fh.truncate(atOffset:UInt64(DirectoryUpload.Batch.maxBytes)+1)
        try fh.close()
        XCTAssertThrowsError(try DirectoryUpload.Batch.build([sparse]){true})
    }

    func testDirectoryUploadReceiverDotDirRenameFallbackAndRollback() throws {
        let fm=FileManager.default
        let dest=fm.temporaryDirectory.appendingPathComponent("relay-recv-"+UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at:dest,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:dest)}
        try fm.createDirectory(at:dest.appendingPathComponent("v1.2"),withIntermediateDirectories:false)
        try Data("orig".utf8).write(to:dest.appendingPathComponent("note.txt"))

        func runReceiver(script:String,stream:Data) throws -> (Int32,Data) {
            let p=Process(), inp=Pipe(), out=Pipe()
            p.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
            p.arguments=["-I","-c",script,Data(dest.path.utf8).base64EncodedString()]
            p.standardInput=inp; p.standardOutput=out; p.standardError=FileHandle.nullDevice
            try p.run()
            try inp.fileHandleForWriting.write(contentsOf:stream)
            try inp.fileHandleForWriting.close()
            let data=out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (p.terminationStatus,data)
        }

        // 1. Directory with dot "v1.2" collides -> "v1.2 (2)"; file "note.txt" collides -> "note (2).txt"
        var stream=Data()
        stream.append(Data("{\"path\":\"v1.2\",\"size\":-1}\n".utf8))
        stream.append(Data("{\"path\":\"v1.2/a.txt\",\"size\":2}\nhi".utf8))
        stream.append(Data("{\"path\":\"note.txt\",\"size\":3}\nnew".utf8))
        stream.append(Data("null\n".utf8))
        let (rc1,out1)=try runReceiver(script:DirectoryUpload.receiver,stream:stream)
        XCTAssertEqual(rc1,0)
        let names1=try JSONDecoder().decode([String].self,from:out1)
        XCTAssertEqual(names1,["v1.2 (2)","note (2).txt"])
        XCTAssertTrue(fm.fileExists(atPath:dest.appendingPathComponent("v1.2 (2)/a.txt").path))
        XCTAssertEqual(try Data(contentsOf:dest.appendingPathComponent("note (2).txt")),Data("new".utf8))

        // 2. Forced fallback path (simulating missing renameat2 / ENOSYS)
        let fallbackScript=DirectoryUpload.receiver.replacingOccurrences(
            of:"def exclusive(src,name,is_dir):",
            with:"_renamex=None\n_renameat2=None\ndef exclusive(src,name,is_dir):"
        )
        let (rc2,out2)=try runReceiver(script:fallbackScript,stream:stream)
        XCTAssertEqual(rc2,0)
        let names2=try JSONDecoder().decode([String].self,from:out2)
        XCTAssertEqual(names2,["v1.2 (3)","note (3).txt"])
        XCTAssertEqual(try Data(contentsOf:dest.appendingPathComponent("note (3).txt")),Data("new".utf8))

        // 3. Partial commit rollback when second item fails
        let failSecond=DirectoryUpload.receiver.replacingOccurrences(
            of:"for index in range(1,10001):",
            with:"if name=='fail.txt': raise OSError(errno.EACCES,'denied')\n            for index in range(1,10001):"
        )
        var rollbackStream=Data()
        rollbackStream.append(Data("{\"path\":\"first.txt\",\"size\":2}\nok".utf8))
        rollbackStream.append(Data("{\"path\":\"fail.txt\",\"size\":2}\nno".utf8))
        rollbackStream.append(Data("null\n".utf8))
        let (rc3,_)=try runReceiver(script:failSecond,stream:rollbackStream)
        XCTAssertNotEqual(rc3,0)
        XCTAssertFalse(fm.fileExists(atPath:dest.appendingPathComponent("first.txt").path))
    }
}
