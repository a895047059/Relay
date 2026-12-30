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

    static func resolve(_ hit:(link:String?,explicit:Bool,row:String,offset:Int,previousRows:[String],isDimOrItalic:Bool)) -> String? {
        if isThinkingContext(row:hit.row,previousRows:hit.previousRows,isDimOrItalic:hit.isDimOrItalic) {
            return nil
        }
        return resolve((hit.link,hit.explicit,hit.row,hit.offset))
    }

    /// Detects whether a terminal row sits in an LLM thinking / reasoning / tool-trace
    /// layer so file paths inside collapsed or expanded thought summaries do not show
    /// a pointing hand or trigger the file preview window.
    static func isThinkingContext(row:String,previousRows:[String] = [],isDimOrItalic:Bool = false) -> Bool {
        if isDimOrItalic { return true }
        if isDirectToolTreeLine(row) || isThinkingBlockHeader(row) { return true }
        if isThinkingBarLine(row) {
            return hasThinkingAncestor(in: previousRows[...])
        }
        let rowIndent = leadingIndent(row)
        guard rowIndent > 0, !previousRows.isEmpty else { return false }

        var consecutiveBlanks = 0
        for idx in previousRows.indices.reversed() {
            let prev = previousRows[idx]
            if prev.allSatisfy(\.isWhitespace) {
                consecutiveBlanks += 1
                if consecutiveBlanks > 2 { return false }
                continue
            }
            consecutiveBlanks = 0
            let prevIndent = leadingIndent(prev)
            if prevIndent < rowIndent {
                if isThinkingBlockHeader(prev) || isDirectToolTreeLine(prev) {
                    return true
                }
                if isThinkingBarLine(prev) {
                    return hasThinkingAncestor(in: previousRows[..<idx])
                }
                return false
            }
            if isShellPromptLine(prev) {
                return false
            }
        }
        return false
    }

    private static func leadingIndent(_ row:String) -> Int {
        var count = 0
        for scalar in row.unicodeScalars {
            if scalar == " " { count += 1 }
            else if scalar == "\t" { count += 4 }
            else { break }
        }
        return count
    }

    private static func isThinkingMarkerScalar(_ scalar:UnicodeScalar) -> Bool {
        let v = scalar.value
        if (0x2800...0x28FF).contains(v) { return true } // Braille spinners ⠋..⣿
        switch scalar {
        case "•","◦","‣","∙","·","▸","▾","▶","▼","▷","▽","*","✳","✻","✽","✶","✢","●","⏺":
            return true
        default:
            return false
        }
    }

    private static func stripLeadingMarker(_ trimmed:Substring) -> (hadMarker:Bool, body:Substring) {
        guard let first = trimmed.unicodeScalars.first, isThinkingMarkerScalar(first) else {
            return (false, trimmed)
        }
        var rest = trimmed.dropFirst()
        while let ch = rest.first, ch == " " || ch == "\t" {
            rest = rest.dropFirst()
        }
        return (true, rest)
    }

    private static func isDirectToolTreeLine(_ row:String) -> Bool {
        let trimmed = row.drop(while: { $0 == " " || $0 == "\t" })
        for prefix in ["└ ","├ ","⎿ ","╰ "] {
            if trimmed.hasPrefix(prefix) { return true }
        }
        return trimmed == "├" || trimmed == "└" || trimmed == "⎿"
    }

    private static func isThinkingBarLine(_ row:String) -> Bool {
        let trimmed = row.drop(while: { $0 == " " || $0 == "\t" })
        guard trimmed == "│" || trimmed.hasPrefix("│ ") else { return false }
        let rest = trimmed.dropFirst()
        // Exclude box-drawing table rows ("│ col1 │ col2 │" or trailing "│")
        // and `tree` subdirectory rows ("│   ├── foo" / "│   └── bar").
        if rest.contains("│") || rest.contains("├──") || rest.contains("└──") {
            return false
        }
        return true
    }

    private static func hasThinkingAncestor(in previousRows:ArraySlice<String>) -> Bool {
        var consecutiveBlanks = 0
        for prev in previousRows.reversed() {
            if prev.allSatisfy(\.isWhitespace) {
                consecutiveBlanks += 1
                if consecutiveBlanks > 2 { return false }
                continue
            }
            consecutiveBlanks = 0
            if isShellPromptLine(prev) { return false }
            if isThinkingBlockHeader(prev) || isDirectToolTreeLine(prev) {
                return true
            }
            if isThinkingBarLine(prev) || leadingIndent(prev) > 0 {
                continue
            }
            return false
        }
        return false
    }

    private static func isThinkingBlockHeader(_ row:String) -> Bool {
        let trimmed = row.drop(while: { $0 == " " || $0 == "\t" })
        guard !trimmed.isEmpty else { return false }
        let (hadMarker, body) = stripLeadingMarker(trimmed)
        let lower = body.lowercased()

        // Thought / Thinking headers (with or without leading bullet/spinner)
        if lower.hasPrefix("thought for ") || lower == "thought" ||
            lower.hasPrefix("thought (") || lower.hasPrefix("thought:") {
            return true
        }
        if lower.hasPrefix("thinking") {
            let tail = lower.dropFirst("thinking".count)
            if tail.isEmpty || tail.first.map({ " .…(:-—".contains($0) }) == true {
                return true
            }
        }
        if body.hasPrefix("已思考") || body.hasPrefix("思考中") ||
            body.hasPrefix("思考过程") || body.hasPrefix("正在思考") {
            return true
        }

        // Exploration / tool-call summary headers require a leading bullet/spinner marker
        // so normal answer prose like "Modified Foo.swift" or "Read Foo.swift for details" is never excluded.
        guard hadMarker else { return false }
        if lower == "explored" || lower.hasPrefix("explored ") || lower.hasPrefix("explored(") {
            return true
        }
        for verb in ["read ","read(","searched ","searched(","edited ","edited(","edit(",
                     "ran ","ran(","used ","used(","write(","grep(","glob(","bash("] {
            if lower.hasPrefix(verb) { return true }
        }
        return false
    }

    private static func isShellPromptLine(_ row:String) -> Bool {
        let trimmed = row.drop(while: { $0 == " " || $0 == "\t" })
        return trimmed.hasPrefix("$ ") || trimmed.hasPrefix("% ") || trimmed.hasPrefix("❯ ")
    }
}

extension Console {
    func openFiles(_ path:String?=nil) {
        if files == nil {files=FileWindow(host:host,session:item,localOnly:isLocal)}
        let cwd=localShell?.workingDirectory(pid:terminal.process.shellPid,
                                             sessionName:item.kind == .zmx ? item.name:nil,
                                             reportedDirectory:reportedDirectory).path ?? reportedDirectory
        files?.show(path,session:item,cwd:cwd)
    }
}
