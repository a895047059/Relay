import Foundation
import WebKit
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
        XCTAssertEqual(RemotePreview.detect(Data("  <!DOCTYPE html>\n<title>Hello</title>".utf8),path:"report.txt"),.text)
        XCTAssertEqual(RemotePreview.detect(Data("<?xml version='1.0'?><svg/>".utf8),path:"test.xml"),.text)
        XCTAssertEqual(RemotePreview.detect(Data("%PDF-1.7\n".utf8),path:"notes.md"),.text)
        XCTAssertEqual(RemotePreview.detect(Data("  <!DOCTYPE html>\n<title>Hello</title>".utf8),path:"report"),.html)
        XCTAssertEqual(RemotePreview.detect(Data("<?xml version='1.0'?><svg/>".utf8),path:"icon"),.svg)
        XCTAssertEqual(RemotePreview.detect(Data("%PDF-1.7\n".utf8),path:"doc"),.pdf)
    }

    @MainActor func testStaticDocumentHardening() async throws {
        let policy=StaticDocument.Policy()
        let view=StaticDocument.makeWebView(coordinator:policy)
        XCTAssertFalse(view.allowsLinkPreview)
        XCTAssertTrue(view.navigationDelegate === policy)
        XCTAssertTrue(view.uiDelegate === policy)
        XCTAssertFalse(view.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        XCTAssertFalse(view.configuration.preferences.javaScriptCanOpenWindowsAutomatically)

        let html=Data("<!doctype html>\n<html lang=\"en\"><link rel=\"dns-prefetch\" href=\"//leak.example\"><script>alert(1)</script></html>".utf8)
        let hardened=String(decoding:StaticDocument.hardenedHTML(html),as:UTF8.self)
        let cspRange=try XCTUnwrap(hardened.range(of:"Content-Security-Policy"))
        let prefetchRange=try XCTUnwrap(hardened.range(of:"dns-prefetch"))
        XCTAssertLessThan(cspRange.lowerBound,prefetchRange.lowerBound)
        XCTAssertTrue(hardened.contains("default-src 'none'"))
        XCTAssertTrue(hardened.contains("script-src 'none'"))

        let fragment=String(decoding:StaticDocument.hardenedHTML(Data("\u{feff}<link rel=\"dns-prefetch\" href=\"//x\">".utf8)),as:UTF8.self)
        XCTAssertLessThan(try XCTUnwrap(fragment.range(of:"Content-Security-Policy")).lowerBound,
                          try XCTUnwrap(fragment.range(of:"dns-prefetch")).lowerBound)

        let rulesData=Data(StaticDocument.contentRuleListJSON.utf8)
        let parsed=try JSONSerialization.jsonObject(with:rulesData) as? [[String:Any]]
        XCTAssertEqual(parsed?.count,12)
        XCTAssertFalse(StaticDocument.contentRuleListJSON.lowercased().contains("svg"))
        let storeDir=try folder()
        let store=try XCTUnwrap(WKContentRuleListStore(url:storeDir))
        let list=try await store.compileContentRuleList(forIdentifier:StaticDocument.contentRuleListID,encodedContentRuleList:StaticDocument.contentRuleListJSON)
        XCTAssertNotNil(list)
    }

    func testPixelBombRejectedAndSmallPNGAccepted() throws {
        let dir=try folder()
        // Minimal valid PNG header claiming 10000x10000 pixels (100M > 64M cap)
        func pngChunk(_ type:String,_ data:[UInt8]) -> [UInt8] {
            var bytes=[UInt8]()
            var len=UInt32(data.count).bigEndian
            withUnsafeBytes(of:&len) {bytes.append(contentsOf:$0)}
            let typeBytes=Array(type.utf8)
            bytes.append(contentsOf:typeBytes)
            bytes.append(contentsOf:data)
            var crc:UInt32 = 0xffffffff
            for b in typeBytes+data {
                crc ^= UInt32(b)
                for _ in 0..<8 {crc = (crc & 1) != 0 ? (0xedb88320 ^ (crc >> 1)) : (crc >> 1)}
            }
            var finalCrc=(~crc).bigEndian
            withUnsafeBytes(of:&finalCrc) {bytes.append(contentsOf:$0)}
            return bytes
        }
        var ihdr=[UInt8]()
        var w=UInt32(10000).bigEndian, h=UInt32(10000).bigEndian
        withUnsafeBytes(of:&w) {ihdr.append(contentsOf:$0)}
        withUnsafeBytes(of:&h) {ihdr.append(contentsOf:$0)}
        ihdr.append(contentsOf:[8,2,0,0,0])
        var bomb:[UInt8]=[0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a]
        bomb.append(contentsOf:pngChunk("IHDR",ihdr))
        bomb.append(contentsOf:pngChunk("IEND",[]))
        let bombURL=dir.appendingPathComponent("bomb.png")
        try Data(bomb).write(to:bombURL)
        let bombRef=try PreviewReference(bombURL)
        XCTAssertThrowsError(try RemotePreview.read(bombRef,path:bombURL.path))

        // Valid 1x1 PNG should still decode
        let smallPNG=try XCTUnwrap(Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        let smallURL=dir.appendingPathComponent("ok.png")
        try smallPNG.write(to:smallURL)
        let smallRef=try PreviewReference(smallURL)
        let preview=try RemotePreview.read(smallRef,path:smallURL.path)
        if case .image(let img)=preview.body {
            XCTAssertEqual(img.width,1); XCTAssertEqual(img.height,1)
        } else { XCTFail("Expected decoded image") }
    }

    func testZeroBudgetEvictsZeroByteFile() throws {
        let dir=try folder()
        var lease:PreviewLease?=try PreviewCache.create(path:"empty.txt",root:dir)
        let url=try XCTUnwrap(lease?.url)
        PreviewCache.clean(root:dir,budget:0)
        XCTAssertTrue(fm.fileExists(atPath:url.path))
        lease=nil
        PreviewCache.clean(root:dir,budget:0)
        XCTAssertFalse(fm.fileExists(atPath:url.path))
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
