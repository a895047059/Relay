import Foundation
import PDFKit
import ImageIO
import UniformTypeIdentifiers

struct RemotePreview {
    enum Kind:String {case html,image,svg,pdf,text,quick}
    enum Body {
        case web(Data,svg:Bool),image(CGImage),text(String),pdf(PDFDocument),document
    }
    let id=UUID()
    let body:Body
    var reference:PreviewReference
    var lease:PreviewLease?
    var isHTML:Bool {if case .web(_,false)=body {return true};return false}
    var description:String {
        if case .web=body {return tr("Static preview · Scripts and external resources blocked")}
        return tr("Preview · ")+ByteCountFormatter.string(fromByteCount:reference.size,countStyle:.file)
    }
    static func html(_ path:String)->Bool {kind(path) == .html}
    static func image(_ path:String)->Bool {let k=kind(path);return k == .image || k == .svg}
    static func kind(_ path:String)->Kind? {
        let ext=(path as NSString).pathExtension.lowercased()
        switch ext {
        case "htm","html","xhtml","shtml":return .html
        case "svg":return .svg
        case "png","apng","jpg","jpeg","gif","webp","tif","tiff","heif","heic","avif","bmp","ico","icns","jfif","jpe","jp2","psd":return .image
        case "pdf":return .pdf
        case "doc","docx","xls","xlsx","ppt","pptx","rtf","pages","numbers","key","mp3","m4a","wav","aac","aiff","mov","m4v","mp4":return .quick
        case "txt","md","markdown","json","jsonl","csv","tsv","log","yaml","yml","xml","ini","toml","conf","sql","swift","js","jsx","ts","tsx","css","rs","go","py","sh","java","c","cpp","h","rb","php":return .text
        default:return nil
        }
    }
    static let maxImagePixels = 64_000_000
    static func detect(_ prefix:Data,path:String)->Kind? {
        if kind(path) == .text {return .text}
        let start=String(decoding:prefix.prefix(4096),as:UTF8.self).lowercased()
            .trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{feff}")))
        if start.hasPrefix("%pdf-") {return .pdf}
        if start.hasPrefix("<svg") || (start.hasPrefix("<?xml") && start.contains("<svg")) {return .svg}
        if ["<!doctype html","<html","<head","<body","<meta ","<title>"].contains(where:start.hasPrefix) ||
            (start.hasPrefix("<!--") && start.contains("<html")) {return .html}
        if let src=CGImageSourceCreateWithData(prefix as CFData,nil),let type=CGImageSourceGetType(src),
           UTType(type as String)?.conforms(to:.image)==true {return .image}
        return kind(path)
    }
    static func read(_ ref:PreviewReference,path:String,lease:PreviewLease?=nil) throws -> RemotePreview {
        guard ref.size<=32*1024*1024 else {throw RemoteFailure(tr("File exceeds 32 MB. Save to view."))}
        let file=try FileHandle(forReadingFrom:ref.url)
        defer {try? file.close()}
        let prefix=try file.read(upToCount:4096) ?? Data()
        let kind=detect(prefix,path:path)
        let failure=RemoteFailure(tr("Cannot preview this file."))
        let body:Body
        func data() throws -> Data {
            try file.seek(toOffset:0)
            let value=try file.read(upToCount:Int(ref.size)+1) ?? Data()
            guard value.count==ref.size else {throw failure}
            return value
        }
        switch kind {
        case .html,.svg:body = .web(try data(),svg:kind == .svg)
        case .image:
            let options=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,
                         kCGImageSourceShouldCacheImmediately:true,kCGImageSourceThumbnailMaxPixelSize:3072] as CFDictionary
            guard let src=CGImageSourceCreateWithURL(ref.url as CFURL,nil),
                  let properties=CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
                  let width=properties[kCGImagePropertyPixelWidth] as? Int,
                  let height=properties[kCGImagePropertyPixelHeight] as? Int,
                  width>0,height>0,width<=maxImagePixels/height,
                  let image=CGImageSourceCreateThumbnailAtIndex(src,0,options) else {throw failure}
            body = .image(image)
        case .text:
            guard ref.size<=2*1024*1024 else {throw RemoteFailure(tr("Text too large. Save to view."))}
            let value=try data()
            guard !value.contains(0),let text=String(data:value,encoding:.utf8) else {throw failure}
            body = .text(text)
        case .pdf:
            guard let pdf=PDFDocument(data:try data()),!pdf.isLocked,pdf.pageCount>0 else {throw failure}
            body = .pdf(pdf)
        case .quick:body = .document
        case nil:throw failure
        }
        return RemotePreview(body:body,reference:ref,lease:lease)
    }
}
