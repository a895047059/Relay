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
}
