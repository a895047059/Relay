import Foundation
import XCTest
@testable import Relay

final class PreviewTests:XCTestCase {
    private let fm=FileManager.default
    private func folder() throws -> URL {
        let dir=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false)
        addTeardownBlock {try? FileManager.default.removeItem(at:dir)}
        return dir
    }
    func testFormats() {
        XCTAssertEqual(RemotePreview.kind("说明.HTML"),.html)
        XCTAssertEqual(RemotePreview.kind("照片.HEIC"),.image)
        XCTAssertEqual(RemotePreview.kind("清单.PDF"),.pdf)
        XCTAssertEqual(RemotePreview.kind("a.xlsx"),.quick)
        XCTAssertNil(RemotePreview.kind("a.dmg"))
        XCTAssertEqual(RemotePreview.detect(Data("  <!DOCTYPE html>\n<title>Hello</title>".utf8),path:"report.txt"),.html)
        XCTAssertEqual(RemotePreview.detect(Data("<?xml version='1.0'?><svg/>".utf8),path:"test.xml"),.svg)
    }
    func testAgeLimitAndPinning() throws {
        let dir=try folder(),keep=dir.appendingPathComponent("other.txt")
        try Data([8]).write(to:keep)
        var lease:PreviewLease?=try PreviewCache.create(path:"preview.png",root:dir)
        let url=try XCTUnwrap(lease?.url)
        try lease?.handle.write(contentsOf:Data([1,2,3]))
        let later=Date().addingTimeInterval(PreviewCache.lifetime+60)
        PreviewCache.clean(root:dir,now:later)
        XCTAssertTrue(fm.fileExists(atPath:url.path))
        lease=nil
        PreviewCache.clean(root:dir)
        XCTAssertTrue(fm.fileExists(atPath:url.path))
        PreviewCache.clean(root:dir,now:later)
        XCTAssertFalse(fm.fileExists(atPath:url.path))
        XCTAssertTrue(fm.fileExists(atPath:keep.path))
    }
    func testCacheLimitAndLocalReplacement() throws {
        let dir=try folder()
        func cached() throws -> URL {
            let f=try PreviewCache.create(path:"a.txt",root:dir)
            try f.handle.write(contentsOf:Data([1,2,3]))
            return f.url
        }
        let first=try cached(),second=try cached()
        try fm.setAttributes([.modificationDate:Date().addingTimeInterval(-60)],ofItemAtPath:first.path)
        let ref=try PreviewReference(second,temporary:true)
        PreviewCache.clean(root:dir,budget:3)
        XCTAssertFalse(fm.fileExists(atPath:first.path))
        XCTAssertTrue(ref.valid())
        try Data([4,5,6]).write(to:second,options:.atomic)
        XCTAssertFalse(ref.valid())
        XCTAssertNil(ref.acquire())
    }
    func testMoveAndRetargetWithoutNetwork() async throws {
        let dir=try folder(),out=try folder(),original=try PreviewCache.create(path:"note.txt",root:dir)
        try original.handle.write(contentsOf:Data("ok".utf8))
        let ref=try PreviewReference(original.url,temporary:true,version:"v1")
        let collision=out.appendingPathComponent("note.txt")
        try Data("keep".utf8).write(to:collision)
        let request=FileQuery(.init(kind:.plain,name:"SSH"),path:"note.txt",action:"download")
        let result=try await RemoteFileTransfer().run(request,host:Host(id:"invalid",name:"test",group:"SSH"),
            destination:out,original:(ref,original),progress:{_,_ in})
        guard case .moved(let url,"v1")=result else {return XCTFail("expected local promotion")}
        XCTAssertEqual(url.lastPathComponent,"note (2).txt")
        XCTAssertFalse(fm.fileExists(atPath:original.url.path))
        XCTAssertEqual(try Data(contentsOf:collision),Data("keep".utf8))
        PreviewCache.clean(root:dir,budget:0)
        XCTAssertEqual(try Data(contentsOf:url),Data("ok".utf8))
    }
}
