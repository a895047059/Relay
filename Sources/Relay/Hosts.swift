import Foundation
import Darwin

struct Host: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var group: String
    var address = ""
    var user = ""
    var port = ""
    var custom = false
    var login: LoginMethod?
    var identity: String?
    var secretID: String?
    var overrides: Bool?
    var unlockID: String?
    var reuseLoginForUnlock: Bool?
    var unlockReference:String? { reuseLoginForUnlock == true ? (usesKeychain ? secretID:nil):unlockID }

    var endpoint: String {
        (user.isEmpty ? "" : user + "@") + (address.isEmpty ? id : address) + (port.isEmpty || port == "22" ? "" : ":" + port)
    }
    var arguments: [String] {
        var args=loginOptions
        if method != .automatic {args += ["-o","ControlMaster=no","-o","ControlPath=none"]}
        guard custom || overrides==true else {return args + ["--",id]}
        if !port.isEmpty || custom {args += ["-p",port.isEmpty ? "22":port]}
        if !user.isEmpty {args += ["-l",user]}
        if !custom && !address.isEmpty {args += ["-o","HostName="+address]}
        return args + ["--",custom ? address:id]
    }
    var valid: Bool {
        (Host.safe(address) || (!custom && address.isEmpty)) && (user.isEmpty || Host.safe(user)) && (port.isEmpty || (1...65535).contains(Int(port) ?? 0))
    }
    static func safe(_ value:String) -> Bool {
        !value.isEmpty && value != "." && value != ".." && !value.hasPrefix("-") && value.utf8.count <= 255 &&
        value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.union(CharacterSet(charactersIn:".-_:")).contains($0) }
    }
    func matches(_ search:String) -> Bool {
        search.isEmpty || [id,name,address,user,group,port].contains { $0.localizedCaseInsensitiveContains(search) }
    }
}

struct HostReader {
    var folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
    private var seen = Set<String>()
    private var names = Set<String>()
    mutating func load() -> [Host] {
        seen.removeAll(); names.removeAll()
        return read(folder.appendingPathComponent("config"),group:"SSH",depth:0)
    }
    init(folder:URL? = nil) { if let folder { self.folder = folder } }
    private func includes(_ token:String) -> [String] {
        let path = (token as NSString).expandingTildeInPath
        let full = path.hasPrefix("/") ? path : folder.appendingPathComponent(path).path
        var result = glob_t()
        defer { globfree(&result) }
        guard Darwin.glob(full,0,nil,&result) == 0 else { return [] }
        return (0..<Int(result.gl_matchc)).compactMap { i in result.gl_pathv[i].map { String(cString:$0) } }
    }
    static func tokenize(_ line:String) -> [String] {
        var tokens=[String](), current="", quote:Character?=nil
        var hasToken=false
        for ch in line {
            if let q=quote {
                if ch == q { quote=nil }
                else { current.append(ch) }
                continue
            }
            if ch == "#" { break }
            if ch == "\"" || ch == "'" {
                quote=ch; hasToken=true
                continue
            }
            if ch.isWhitespace || (tokens.isEmpty && ch == "=") {
                if hasToken { tokens.append(current); current=""; hasToken=false }
                continue
            }
            if tokens.count == 1 && !hasToken && ch == "=" { continue }
            current.append(ch); hasToken=true
        }
        if hasToken { tokens.append(current) }
        return tokens
    }
    private mutating func read(_ url:URL,group:String,depth:Int) -> [Host] {
        guard depth < 16,seen.insert(url.resolvingSymlinksInPath().path).inserted,
              let data = try? String(contentsOf:url,encoding:.utf8) else { return [] }
        var items = [Host](), active = [Int](), section = group, desc = ""
        for line in data.components(separatedBy:.newlines) {
            let value = line.trimmingCharacters(in:.whitespaces)
            if value.hasPrefix("# @group ") {
                section = String(value.dropFirst(9))
                if section.contains("（") { section = String(section.split(separator:"（").last ?? "").replacingOccurrences(of:"）",with:"") }
                desc = ""; active = []; continue
            }
            if value.hasPrefix("# @desc ") { desc = String(value.dropFirst(8)); continue }
            let parts = Self.tokenize(value)
            guard parts.count > 1, !parts[1].isEmpty else { continue }
            let arg = parts[1]
            switch parts[0].lowercased() {
            case "include":
                active = []; desc = ""
                for token in parts.dropFirst() where !token.isEmpty {
                    for path in includes(token) {
                        let child = URL(fileURLWithPath:path)
                        items += read(child,group:child.deletingPathExtension().lastPathComponent,depth:depth+1)
                    }
                }
            case "host":
                active = []
                for alias in parts.dropFirst() where Host.safe(alias) && names.insert(alias.lowercased()).inserted {
                    active.append(items.count)
                    items.append(Host(id:alias,name:desc.isEmpty ? alias : desc,group:section))
                }
                desc = ""
            case "match": active = []; desc = ""
            case "hostname": for i in active where items[i].address.isEmpty { items[i].address = arg }
            case "identityfile": for i in active where items[i].identity == nil { items[i].identity=(arg as NSString).expandingTildeInPath }
            case "user": for i in active where items[i].user.isEmpty { items[i].user = arg }
            case "port": for i in active where items[i].port.isEmpty { items[i].port = arg }
            default: break
            }
        }
        return items
    }
}

enum Kind:String, Codable { case zmx = "ZMX", tmux = "tmux", plain = "SSH" }
struct RemoteSession:Identifiable,Hashable {
    let kind: Kind
    let name:String
    var program = ""
    var connected = false
    var legacySymbols = true
    var instance = ""
    // Presentation only. SSH commands and session identity always use name and instance.
    var taskTitle:String?
    var displayName:String { taskTitle ?? name }
    var detail:String {
        [displayName == name ? "" : name,program,kind.rawValue].filter{!$0.isEmpty}.joined(separator:" · ")
    }
    private static let agentNames:[String] = [
        "openai codex","claude code","gemini cli","antigravity",
        "codex","claude","gemini","agy"
    ]
    private static let agentPrograms:Set<String> = [
        "codex","agy","antigravity","claude","claude-code","gemini"
    ]
    private static let shellNames:Set<String> = [
        "zsh","-zsh","bash","-bash","sh","-sh","fish","-fish",
        "tcsh","csh","ksh","nu","pwsh","powershell","cmd","cmd.exe",
        "ssh","zmx","tmux","screen","login","sudo","su"
    ]
    private static let leadingDecorators:Set<UnicodeScalar> = Set("✦✧◇◆✳✴●◉○⏳▸▶✨\u{FE0E}\u{FE0F}".unicodeScalars)
    private static let trailingDanglingSeparators:Set<UnicodeScalar> = Set("-—–|·:".unicodeScalars)
    private static let suffixSeparators = [" | "," — "," – "," - "," · "]
    private static let prefixSeparators = [": "," : "," — "," – "," - "," · "]
    private static let randomWords = [
        "amber","aspen","birch","cedar","cloud","coral","crest","drift",
        "ember","fern","flint","frost","glade","grove","haven","hazel",
        "ivory","jade","larch","maple","mist","moss","north","olive",
        "opal","pebble","pine","quartz","river","sage","slate","stone"
    ]

    private static func stripLeadingDecorators(_ text:String)->String {
        var scalars=text.unicodeScalars[...]
        while let first=scalars.first {
            let isBraille=first.value >= 0x2800 && first.value <= 0x28FF
            if isBraille || leadingDecorators.contains(first) || first == " " || first == "\t" {
                scalars=scalars.dropFirst()
            } else {
                break
            }
        }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in:.whitespaces)
    }

    private static func stripTrailingDanglingSeparators(_ text:String)->String {
        var scalars=text.unicodeScalars[...]
        while let last=scalars.last,trailingDanglingSeparators.contains(last) || last == " " || last == "\t" {
            scalars=scalars.dropLast()
        }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in:.whitespaces)
    }

    private static func isUserAtHostPrompt(_ value:String)->Bool {
        value.range(of:#"^[^\s@]+@[^\s/:]+(?::.*)?\z"#,options:.regularExpression) != nil
    }

    private static func isShellNoise(_ value:String)->Bool {
        let lower=value.lowercased()
        if value.isEmpty || value == "~" || value == "." || value == ".." {return true}
        if value.hasPrefix("~/") || value.hasPrefix("/")
            || value.hasPrefix("~ ") || value.hasPrefix("~—") || value.hasPrefix("~-") {
            return true
        }
        if value.count >= 3 {
            let chars=Array(value)
            if chars[0].isASCII && chars[0].isLetter && chars[1] == ":" && (chars[2] == "\\" || chars[2] == "/") {
                return true
            }
        }
        if isUserAtHostPrompt(value) {return true}
        if shellNames.contains(lower) {return true}
        for sep in suffixSeparators {
            for sh in shellNames where lower.hasSuffix(sep+sh) {
                return true
            }
        }
        if !value.contains(where:\.isWhitespace) {
            for suffix in [".local",".lan",".home",".internal",".arpa"] {
                if lower.hasSuffix(suffix) {return true}
            }
        }
        return false
    }

    private static func extractTitle(_ title:String,program:String,allowGenericLive:Bool)->String? {
        let banned=CharacterSet.controlCharacters.union(.newlines)
        let scalars=title.unicodeScalars.prefix(512).filter{!banned.contains($0) && $0.value != 0xFEFF && $0.value != 0x061C}
        var value=stripLeadingDecorators(String(String.UnicodeScalarView(scalars)).trimmingCharacters(in:.whitespaces))
        var matchedAgent=false

        let lowerSuffix=value.lowercased()
        outerSuffix: for sep in suffixSeparators {
            for agent in agentNames {
                let tail=sep+agent
                if lowerSuffix.hasSuffix(tail) {
                    value=stripLeadingDecorators(String(value.dropLast(tail.count)).trimmingCharacters(in:.whitespaces))
                    matchedAgent=true
                    break outerSuffix
                }
            }
        }
        if !matchedAgent {
            let lowerPrefix=value.lowercased()
            outerPrefix: for sep in prefixSeparators {
                for agent in agentNames {
                    let head=agent+sep
                    if lowerPrefix.hasPrefix(head) {
                        value=stripLeadingDecorators(String(value.dropFirst(head.count)).trimmingCharacters(in:.whitespaces))
                        matchedAgent=true
                        break outerPrefix
                    }
                }
            }
        }

        if !matchedAgent && !allowGenericLive {
            guard agentPrograms.contains(program.lowercased()) else {return nil}
        }
        let cleanedForAgentCheck=stripTrailingDanglingSeparators(value).lowercased()
        guard !isShellNoise(value),!agentNames.contains(value.lowercased()),!agentNames.contains(cleanedForAgentCheck) else {
            return nil
        }
        return String(value.unicodeScalars.prefix(160))
    }

    static func taskName(_ title:String,program:String="")->String? {
        extractTitle(title,program:program,allowGenericLive:false)
    }

    static func liveTitle(_ title:String,program:String="")->String? {
        extractTitle(title,program:program,allowGenericLive:true)
    }

    static func randomName(excluding:Set<String> = [])->String {
        for _ in 0..<64 {
            let word=randomWords[Int.random(in:0..<randomWords.count)]
            let number=Int.random(in:10...99)
            let candidate="\(word)-\(number)"
            if !excluding.contains(candidate) && validName(candidate,for:.tmux) {
                return candidate
            }
        }
        while true {
            let suffix=String(UUID().uuidString.prefix(8)).lowercased()
            let candidate="s-\(suffix)"
            if !excluding.contains(candidate) {
                return candidate
            }
        }
    }
    var id:String { kind.rawValue + ":" + name }
    static func validName(_ name:String) -> Bool {
        name.utf8.count <= 64 && Host.safe(name) && !name.contains(":") && !name.hasPrefix(".")
    }
    static func validName(_ name:String, for kind:Kind) -> Bool {
        validName(name) && (kind != .tmux || !name.contains("."))
    }
}
struct Inventory:Equatable {
    var platform = ""
    var zmx = false
    var tmux = false
    var entries = [RemoteSession]()
    var home = ""
    init(_ raw:String = "") {
        for rawLine in raw.components(separatedBy:"\n") {
            var line = rawLine
            while line.last == "\r" { line.removeLast() }
            let f = line.components(separatedBy:"\t")
            guard f.count >= 2 else { continue }
            switch f[0] {
            case "R_PLATFORM": platform = f[1].replacingOccurrences(of:"Darwin",with:"macos").replacingOccurrences(of:"Linux",with:"linux").replacingOccurrences(of:"arm64",with:"aarch64")
            case "R_HOME": home = f[1]
            case "R_HAS_Z": zmx = f[1] == "1"
            case "R_HAS_T": tmux = f[1] == "1"
            case "R_Z","R_T":
                guard RemoteSession.validName(f[1]) else { continue }
                entries.append(RemoteSession(kind:f[0]=="R_Z" ? .zmx : .tmux,name:f[1],program:f.count>2 ? f[2]:"",connected:f.count>3 && f[3] != "0",legacySymbols:f.count<5 || f[4] != "2",instance:f.count>5 ? f[5]:"",
                    taskTitle:f.count>6 && f[0]=="R_T" ? RemoteSession.taskName(f[6],program:f[2]):nil))
            default: break
            }
        }
    }
}

extension Inventory {
    // Keep existing cards in place when the server enumerates sockets in a different order.
    func preservingOrder(of previous:Inventory?)->Inventory {
        guard let previous else {return self}
        var result=self
        let current=Dictionary(entries.map{($0.id,$0)},uniquingKeysWith:{_,last in last})
        let prior=Set(previous.entries.map(\.id))
        result.entries=previous.entries.compactMap{current[$0.id]} + entries.filter{!prior.contains($0.id)}
        return result
    }
}
