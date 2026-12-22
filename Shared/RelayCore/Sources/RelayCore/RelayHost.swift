import Foundation
#if canImport(Darwin)
import Darwin
#endif

public enum RelayHostAuth: String, Codable, CaseIterable, Hashable, Sendable {
    case automatic = "自动"
    case password = "密码"
    case key = "密钥"

    public var localizedKey: String {
        switch self {
        case .automatic: return "Automatic"
        case .password: return "Password"
        case .key: return "Private Key"
        }
    }

    public func localizedName(language: RelayLanguageCode = .english) -> String {
        language.text(localizedKey)
    }
}

public struct RelayHost: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var group: String
    public var address: String
    public var user: String
    public var port: String
    public var custom: Bool
    public var login: RelayHostAuth?
    public var identity: String?
    public var secretID: String?
    public var overrides: Bool?
    public var unlockID: String?
    public var reuseLoginForUnlock: Bool?

    public init(
        id: String,
        name: String,
        group: String,
        address: String = "",
        user: String = "",
        port: String = "",
        custom: Bool = false,
        login: RelayHostAuth? = nil,
        identity: String? = nil,
        secretID: String? = nil,
        overrides: Bool? = nil,
        unlockID: String? = nil,
        reuseLoginForUnlock: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.group = group
        self.address = address
        self.user = user
        self.port = port
        self.custom = custom
        self.login = login
        self.identity = identity
        self.secretID = secretID
        self.overrides = overrides
        self.unlockID = unlockID
        self.reuseLoginForUnlock = reuseLoginForUnlock
    }

    public var method: RelayHostAuth { login ?? .automatic }
    public var usesKeychain: Bool { method == .password && secretID != nil }
    public var unlockReference: String? {
        reuseLoginForUnlock == true ? (usesKeychain ? secretID : nil) : unlockID
    }

    public var endpoint: String {
        (user.isEmpty ? "" : user + "@")
            + (address.isEmpty ? id : address)
            + (port.isEmpty || port == "22" ? "" : ":" + port)
    }

    public var effectiveHost: String {
        address.isEmpty ? id : address
    }

    public var effectivePort: Int {
        Int(port) ?? 22
    }

    public var loginOptions: [String] {
        switch method {
        case .automatic:
            return []
        case .key:
            var args = [
                "-o", "PreferredAuthentications=publickey",
                "-o", "IdentitiesOnly=yes",
                "-o", "UseKeychain=yes"
            ]
            if let identity, !identity.isEmpty {
                args += ["-i", identity]
            }
            return args
        case .password:
            return [
                "-o", "PreferredAuthentications=password",
                "-o", "PasswordAuthentication=yes",
                "-o", "PubkeyAuthentication=no",
                "-o", "NumberOfPasswordPrompts=1"
            ]
        }
    }

    public var batchOptions: [String] {
        [
            "-T",
            "-o", usesKeychain ? "BatchMode=no" : "BatchMode=yes",
            "-o", "StrictHostKeyChecking=yes",
            "-o", "ClearAllForwardings=yes",
            "-o", "ControlMaster=no",
            "-o", "ControlPath=none"
        ]
    }

    public var arguments: [String] {
        var args = loginOptions
        if method != .automatic {
            args += ["-o", "ControlMaster=no", "-o", "ControlPath=none"]
        }
        guard custom || overrides == true else {
            return args + ["--", id]
        }
        if !port.isEmpty || custom {
            args += ["-p", port.isEmpty ? "22" : port]
        }
        if !user.isEmpty {
            args += ["-l", user]
        }
        if !custom && !address.isEmpty {
            args += ["-o", "HostName=" + address]
        }
        return args + ["--", custom ? address : id]
    }

    public var valid: Bool {
        (Self.safe(address) || (!custom && address.isEmpty))
            && (user.isEmpty || Self.safe(user))
            && (port.isEmpty || (1...65535).contains(Int(port) ?? 0))
    }

    public static func safe(_ value: String) -> Bool {
        !value.isEmpty
            && value != "."
            && value != ".."
            && !value.hasPrefix("-")
            && value.utf8.count <= 255
            && value.unicodeScalars.allSatisfy {
                CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_:")).contains($0)
            }
    }

    public func sameDestination(as other: RelayHost) -> Bool {
        id == other.id && address == other.address && user == other.user && port == other.port
    }

    public func destinationFingerprint() -> Data {
        let fields = [id, address, user, port, custom ? "custom" : "imported"]
        return RelaySHA256.hash(Data(fields.joined(separator: "\0").utf8))
    }

    public func matches(_ search: String) -> Bool {
        search.isEmpty || [id, name, address, user, group, port].contains {
            $0.localizedCaseInsensitiveContains(search)
        }
    }
}

public struct RelayHostReader: Sendable {
    public var folder: URL
    private var seen = Set<String>()
    private var names = Set<String>()

    public init(folder: URL? = nil) {
        if let folder {
            self.folder = folder
        } else {
            #if os(macOS)
            self.folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
            #else
            self.folder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".ssh")
            #endif
        }
    }

    public mutating func load() -> [RelayHost] {
        seen.removeAll()
        names.removeAll()
        return read(folder.appendingPathComponent("config"), group: "SSH", depth: 0)
    }

    /// Parses SSH config content directly from text (for iOS / imported snippets without filesystem Includes).
    public static func parse(_ content: String, group: String = "SSH") -> [RelayHost] {
        var reader = RelayHostReader()
        return reader.parseContent(content, group: group, depth: 0, allowIncludes: false)
    }

    public static func tokenize(_ line: String) -> [String] {
        var tokens = [String]()
        var current = ""
        var quote: Character? = nil
        var hasToken = false
        for ch in line {
            if let q = quote {
                if ch == q {
                    quote = nil
                } else {
                    current.append(ch)
                }
                continue
            }
            if ch == "#" { break }
            if ch == "\"" || ch == "'" {
                quote = ch
                hasToken = true
                continue
            }
            if ch.isWhitespace || (tokens.isEmpty && ch == "=") {
                if hasToken {
                    tokens.append(current)
                    current = ""
                    hasToken = false
                }
                continue
            }
            if tokens.count == 1 && !hasToken && ch == "=" {
                continue
            }
            current.append(ch)
            hasToken = true
        }
        if hasToken {
            tokens.append(current)
        }
        return tokens
    }

    private func includes(_ token: String) -> [String] {
        #if canImport(Darwin)
        let path = (token as NSString).expandingTildeInPath
        let full = path.hasPrefix("/") ? path : folder.appendingPathComponent(path).path
        var result = glob_t()
        defer { globfree(&result) }
        guard Darwin.glob(full, 0, nil, &result) == 0 else { return [] }
        return (0..<Int(result.gl_matchc)).compactMap { i in
            result.gl_pathv[i].map { String(cString: $0) }
        }
        #else
        return []
        #endif
    }

    private mutating func read(_ url: URL, group: String, depth: Int) -> [RelayHost] {
        guard depth < 16,
              seen.insert(url.resolvingSymlinksInPath().path).inserted,
              let data = try? String(contentsOf: url, encoding: .utf8) else {
            return []
        }
        return parseContent(data, group: group, depth: depth, allowIncludes: true)
    }

    private mutating func parseContent(
        _ data: String,
        group: String,
        depth: Int,
        allowIncludes: Bool
    ) -> [RelayHost] {
        var items = [RelayHost]()
        var active = [Int]()
        var section = group
        var desc = ""
        for line in data.components(separatedBy: .newlines) {
            let value = line.trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("# @group ") {
                section = String(value.dropFirst(9))
                if section.contains("（") {
                    section = String(section.split(separator: "（").last ?? "")
                        .replacingOccurrences(of: "）", with: "")
                }
                desc = ""
                active = []
                continue
            }
            if value.hasPrefix("# @desc ") {
                desc = String(value.dropFirst(8))
                continue
            }
            let parts = Self.tokenize(value)
            guard parts.count > 1, !parts[1].isEmpty else { continue }
            let arg = parts[1]
            switch parts[0].lowercased() {
            case "include":
                active = []
                desc = ""
                guard allowIncludes else { continue }
                for token in parts.dropFirst() where !token.isEmpty {
                    for path in includes(token) {
                        let child = URL(fileURLWithPath: path)
                        items += read(
                            child,
                            group: child.deletingPathExtension().lastPathComponent,
                            depth: depth + 1
                        )
                    }
                }
            case "host":
                active = []
                for alias in parts.dropFirst() where RelayHost.safe(alias) && names.insert(alias.lowercased()).inserted {
                    active.append(items.count)
                    items.append(RelayHost(id: alias, name: desc.isEmpty ? alias : desc, group: section))
                }
                desc = ""
            case "match":
                active = []
                desc = ""
            case "hostname":
                for i in active where items[i].address.isEmpty {
                    items[i].address = arg
                }
            case "identityfile":
                for i in active where items[i].identity == nil {
                    items[i].identity = (arg as NSString).expandingTildeInPath
                }
            case "user":
                for i in active where items[i].user.isEmpty {
                    items[i].user = arg
                }
            case "port":
                for i in active where items[i].port.isEmpty {
                    items[i].port = arg
                }
            default:
                break
            }
        }
        return items
    }
}

/// Pure-Foundation SHA-256 for cross-platform destination fingerprints.
enum RelaySHA256 {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ]

    static func hash(_ data: Data) -> Data {
        var h: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
            0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
        ]
        var bytes = [UInt8](data)
        let bitLen = UInt64(bytes.count) * 8
        bytes.append(0x80)
        while bytes.count % 64 != 56 { bytes.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8((bitLen >> shift) & 0xff))
        }
        var w = [UInt32](repeating: 0, count: 64)
        for chunkStart in stride(from: 0, to: bytes.count, by: 64) {
            for i in 0..<16 {
                let o = chunkStart + i * 4
                w[i] = (UInt32(bytes[o]) << 24)
                    | (UInt32(bytes[o + 1]) << 16)
                    | (UInt32(bytes[o + 2]) << 8)
                    | UInt32(bytes[o + 3])
            }
            for i in 16..<64 {
                let s0 = ror(w[i - 15], 7) ^ ror(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = ror(w[i - 2], 17) ^ ror(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = h[0], b = h[1], c = h[2], d = h[3]
            var e = h[4], f = h[5], g = h[6], hh = h[7]
            for i in 0..<64 {
                let s1 = ror(e, 6) ^ ror(e, 11) ^ ror(e, 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = hh &+ s1 &+ ch &+ k[i] &+ w[i]
                let s0 = ror(a, 2) ^ ror(a, 13) ^ ror(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ maj
                hh = g; g = f; f = e; e = d &+ temp1
                d = c; c = b; b = a; a = temp1 &+ temp2
            }
            h[0] &+= a; h[1] &+= b; h[2] &+= c; h[3] &+= d
            h[4] &+= e; h[5] &+= f; h[6] &+= g; h[7] &+= hh
        }
        var digest = Data(capacity: 32)
        for word in h {
            digest.append(UInt8((word >> 24) & 0xff))
            digest.append(UInt8((word >> 16) & 0xff))
            digest.append(UInt8((word >> 8) & 0xff))
            digest.append(UInt8(word & 0xff))
        }
        return digest
    }

    private static func ror(_ x: UInt32, _ n: UInt32) -> UInt32 {
        (x >> n) | (x << (32 - n))
    }
}
