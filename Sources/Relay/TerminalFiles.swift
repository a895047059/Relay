import AppKit
import SwiftTerm

enum TerminalFilePath {
    static let tokens=try! NSRegularExpression(pattern:#"(?:"([^"]+)"|'([^']+)'|`([^`]+)`|[^\s\[\]<>(){}「」【】（）。，、；：“”"'`]+)"#)
    static let extensions:Set<String>=["dmg","zip","tar","gz","tgz","7z","rar","pdf","doc","docx","xlsx","xls","csv","ppt","pptx","txt","md","json","mp4","mov","mp3","svg"]
    static func parse(_ raw:String, explicit:Bool=false)->String? {
        var path=raw
        if path.lowercased().hasPrefix("file://") {
            guard !path.contains("%00"),let url=URL(string:path),url.isFileURL,
                  url.host==nil || url.host?.isEmpty==true || url.host?.lowercased()=="localhost" else {return nil}
            path=url.path
        } else {
            if path.contains("://") || path.hasPrefix("//") {return nil}
            if !explicit {
                while let end=path.last, "，。；、.,;！？」）】".contains(end) {path.removeLast()}
                path=path.replacingOccurrences(of:#":[0-9]+(?:[:-][0-9]+)?:?$"#,with:"",options:.regularExpression)
            }
        }
        guard !path.isEmpty,path != "/",path.utf8.count<=8192,
              !path.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains),
              !path.contains(":"),!path.hasPrefix("-") else {return nil}
        let ext=(path as NSString).pathExtension.lowercased()
        if path.hasPrefix("~/") || path.hasPrefix("/") || path.hasPrefix("./") || path.hasPrefix("../") ||
            (path.contains("/") && !ext.isEmpty) || extensions.contains(ext) ||
            RemotePreview.kind(path) != nil {return path}
        return nil
    }
    static func resolve(_ hit:(link:String?,explicit:Bool,row:String,offset:Int)) -> String? {
        if let link=hit.link,hit.explicit || link.contains("://") {return parse(link,explicit:hit.explicit)}
        let row=hit.row as NSString
        for match in tokens.matches(in:hit.row,range:NSRange(location:0,length:row.length)) where NSLocationInRange(hit.offset,match.range) {
            for i in 1..<match.numberOfRanges where match.range(at:i).location != NSNotFound {
                if let p=parse(row.substring(with:match.range(at:i))) {return p}
            }
            if let p=parse(row.substring(with:match.range)) {return p}
        }
        return hit.link.flatMap{parse($0)}
    }
}

extension Console {
    func openFiles(_ path:String?=nil) {
        if files == nil {files=FileWindow(host:host,session:item,localOnly:isLocal)}
        let cwd=localShell?.directory(pid:terminal.process.shellPid).path ?? reportedDirectory
        files?.show(path,session:item,cwd:cwd)
    }
}
