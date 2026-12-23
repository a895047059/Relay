import Foundation

public enum RelaySessionKind: String, Codable, CaseIterable, Hashable, Sendable {
    case zmx = "ZMX"
    case tmux = "tmux"
    case plain = "SSH"
}

public struct RelaySession: Identifiable, Hashable, Codable, Sendable {
    public let kind: RelaySessionKind
    public let name: String
    public var program: String
    public var connected: Bool
    public var legacySymbols: Bool
    public var instance: String
    /// Presentation only. SSH commands and session identity always use `name` and `instance`.
    public var taskTitle: String?

    public init(
        kind: RelaySessionKind,
        name: String,
        program: String = "",
        connected: Bool = false,
        legacySymbols: Bool = true,
        instance: String = "",
        taskTitle: String? = nil
    ) {
        self.kind = kind
        self.name = name
        self.program = program
        self.connected = connected
        self.legacySymbols = legacySymbols
        self.instance = instance
        self.taskTitle = taskTitle
    }

    public var id: String { kind.rawValue + ":" + name }
    public var displayName: String { taskTitle ?? name }

    public var detail: String {
        [displayName == name ? "" : name, program, kind.rawValue]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    public var hasInstanceID: Bool {
        guard kind != .plain, instance.utf8.count <= 80 else { return false }
        let pattern = kind == .zmx ? #"^[0-9]+-[0-9]+\z"# : #"^[0-9]+-[0-9]+-\$[0-9]+\z"#
        return instance.range(of: pattern, options: .regularExpression) != nil
    }

    public static func taskName(_ title: String, program: String = "") -> String? {
        let banned = CharacterSet.controlCharacters.union(.newlines)
        let scalars = title.unicodeScalars.prefix(512).filter { !banned.contains($0) }
        var value = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
        let agents = ["codex", "agy", "antigravity", "claude"]
        let lower = value.lowercased()
        if let suffix = agents.map({ " | " + $0 }).first(where: { lower.hasSuffix($0) }) {
            value = String(value.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
        } else if !agents.contains(program.lowercased())
            || value.contains("@")
            || value.hasPrefix("/")
            || value.hasPrefix("~/") {
            return nil
        }
        guard !value.isEmpty,
              !agents.contains(value.lowercased()),
              value.lowercased() != "openai codex" else {
            return nil
        }
        return String(value.prefix(160))
    }

    public static func validName(_ name: String) -> Bool {
        name.utf8.count <= 64
            && RelayHost.safe(name)
            && !name.contains(":")
            && !name.hasPrefix(".")
    }

    public static func validName(_ name: String, for kind: RelaySessionKind) -> Bool {
        validName(name) && (kind != .tmux || !name.contains("."))
    }
}

public struct RelayInventory: Equatable, Codable, Sendable {
    public var platform: String
    public var zmx: Bool
    public var tmux: Bool
    public var entries: [RelaySession]
    public var home: String

    public init(
        platform: String = "",
        zmx: Bool = false,
        tmux: Bool = false,
        entries: [RelaySession] = [],
        home: String = ""
    ) {
        self.platform = platform
        self.zmx = zmx
        self.tmux = tmux
        self.entries = entries
        self.home = home
    }

    public init(_ raw: String) {
        var platform = ""
        var zmx = false
        var tmux = false
        var entries = [RelaySession]()
        var home = ""
        for rawLine in raw.components(separatedBy: "\n") {
            var line = rawLine
            while line.last == "\r" { line.removeLast() }
            let f = line.components(separatedBy: "\t")
            guard f.count >= 2 else { continue }
            switch f[0] {
            case "R_PLATFORM":
                platform = f[1]
                    .replacingOccurrences(of: "Darwin", with: "macos")
                    .replacingOccurrences(of: "Linux", with: "linux")
                    .replacingOccurrences(of: "arm64", with: "aarch64")
            case "R_HOME":
                home = f[1]
            case "R_HAS_Z":
                zmx = f[1] == "1"
            case "R_HAS_T":
                tmux = f[1] == "1"
            case "R_Z", "R_T":
                guard RelaySession.validName(f[1]) else { continue }
                let program = f.count > 2 ? f[2] : ""
                entries.append(
                    RelaySession(
                        kind: f[0] == "R_Z" ? .zmx : .tmux,
                        name: f[1],
                        program: program,
                        connected: f.count > 3 && f[3] != "0",
                        legacySymbols: f.count < 5 || f[4] != "2",
                        instance: f.count > 5 ? f[5] : "",
                        taskTitle: f.count > 6 && f[0] == "R_T"
                            ? RelaySession.taskName(f[6], program: program)
                            : nil
                    )
                )
            default:
                break
            }
        }
        self.platform = platform
        self.zmx = zmx
        self.tmux = tmux
        self.entries = entries
        self.home = home
    }

    public func preservingOrder(of previous: RelayInventory?) -> RelayInventory {
        guard let previous else { return self }
        var result = self
        let current = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let prior = Set(previous.entries.map(\.id))
        result.entries = previous.entries.compactMap { current[$0.id] } + entries.filter { !prior.contains($0.id) }
        return result
    }
}

public enum RelaySessionActivity: String, Equatable, Codable, Sendable {
    case idle
    case running
    case unread

    public static func runningLine(_ line: String) -> Bool {
        let s = line.lowercased()
        return s.contains("esc to interrupt")
            || s.contains("esc to cancel")
            || s.contains("esc to stop")
            || s.contains("ctrl+c to interrupt")
            || s.contains("按 esc 中断")
            || s.contains("按 esc 取消")
    }

    public static func running(in text: String) -> Bool {
        text.split(whereSeparator: \.isNewline)
            .reversed()
            .lazy
            .filter { !$0.allSatisfy(\.isWhitespace) }
            .prefix(15)
            .contains { runningLine(String($0)) }
    }

    public func finished(viewed: Bool, exited: Bool = false) -> Self {
        if viewed { return .idle }
        return exited || self == .running ? .unread : self
    }

    public var acknowledged: Self {
        self == .unread ? .idle : self
    }
}

public enum RelayRecoveryRules: Sendable {
    public static let defaultRetryDelays: [Int] = [2, 5, 15, 30, 60]
    public static let steadyRetryDelay: Int = 60
    public static let foregroundWakeDebounceSeconds: Int = 5

    public static let authFailureMarkers: [String] = [
        "Permission denied",
        "Host key verification",
        "IDENTIFICATION HAS CHANGED",
        "Too many authentication failures"
    ]

    public static let transientDisconnectMarkers: [String] = [
        "closed by remote host",
        "Broken pipe",
        "Connection reset",
        "Connection timed out",
        "Operation timed out",
        "Connection refused",
        "No route to host",
        "Network is unreachable",
        "kex_exchange_identification"
    ]

    public static func retryDelay(forAttempt attempt: Int) -> Int {
        let index = max(0, attempt)
        return index < defaultRetryDelays.count ? defaultRetryDelays[index] : steadyRetryDelay
    }

    public static func isAuthFailureBlocked(tail: String) -> Bool {
        authFailureMarkers.contains(where: tail.contains)
    }

    public static func isTransientDisconnectOutput(_ tail: String) -> Bool {
        let lower = tail.lowercased()
        return transientDisconnectMarkers.contains { lower.contains($0.lowercased()) }
    }

    public static func makeMismatchNonce() -> String {
        "RelayMismatch-" + UUID().uuidString
    }

    public static func matchesMismatchNonce(_ title: String, expected: String?) -> Bool {
        guard let expected, !expected.isEmpty else { return false }
        return title == expected
    }

    public static func shouldNegotiate(
        resuming: Bool,
        mismatchSeen: Bool,
        autoNegotiated: Bool,
        exitCode: Int32?,
        kind: RelaySessionKind
    ) -> Bool {
        resuming && mismatchSeen && !autoNegotiated && exitCode == 1 && kind != .plain
    }

    public static func shouldReconnect(
        exitCode: Int32?,
        tail: String,
        hasInstanceID: Bool,
        isPersistent: Bool
    ) -> Bool {
        guard isPersistent else { return false }
        guard exitCode != 0 else { return false }
        if isAuthFailureBlocked(tail: tail) { return false }
        _ = hasInstanceID
        if exitCode == nil || exitCode == 255 || exitCode == 129 || exitCode == 130 {
            return true
        }
        return isTransientDisconnectOutput(tail)
    }

    public static func isUnexpectedDisconnect(
        needsNegotiation: Bool,
        hasInstanceID: Bool,
        exitCode: Int32?
    ) -> Bool {
        !needsNegotiation && hasInstanceID && (exitCode == 255 || exitCode == nil)
    }
}
