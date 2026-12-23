import Foundation
import RelayCore
import SwiftUI
import UIKit

struct IOSHostProfile: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var address: String
    var port: Int
    var user: String
    var group: String
    var isPinned: Bool
    var authMethod: AuthMethod
    var keyID: String?
    var passwordSecretID: String?
    var requireBiometrics: Bool
    var isDemo: Bool
    var lastConnectedAt: Date?

    enum AuthMethod: String, Codable, CaseIterable, Sendable {
        case password
        case privateKey
    }

    init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        address: String,
        port: Int = 22,
        user: String = "root",
        group: String = "Servers",
        isPinned: Bool = false,
        authMethod: AuthMethod = .privateKey,
        keyID: String? = nil,
        passwordSecretID: String? = nil,
        requireBiometrics: Bool = false,
        isDemo: Bool = false,
        lastConnectedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.port = port
        self.user = user
        self.group = group
        self.isPinned = isPinned
        self.authMethod = authMethod
        self.keyID = keyID
        self.passwordSecretID = passwordSecretID
        self.requireBiometrics = requireBiometrics
        self.isDemo = isDemo
        self.lastConnectedAt = lastConnectedAt
    }

    var endpoint: String {
        let userPrefix = user.isEmpty ? "" : "\(user)@"
        let portSuffix = port == 22 ? "" : ":\(port)"
        return "\(userPrefix)\(address)\(portSuffix)"
    }

    var destinationKey: String {
        "\(address.lowercased()):\(port)|\(user)"
    }

    var isValid: Bool {
        RelayHost.safe(address) && (user.isEmpty || RelayHost.safe(user)) && (1...65535).contains(port)
    }

    func toRelayHost() -> RelayHost {
        RelayHost(
            id: id,
            name: name.isEmpty ? address : name,
            group: group.isEmpty ? "Servers" : group,
            address: address,
            user: user,
            port: String(port),
            custom: true,
            login: authMethod == .password ? .password : .key,
            secretID: passwordSecretID
        )
    }

    static func demoHost() -> IOSHostProfile {
        IOSHostProfile(
            id: DemoWorkspaceEngine.demoHostID,
            name: "Demo Production Server",
            address: "demo-prod.relay.local",
            port: 22,
            user: "demo",
            group: "Demo Sandbox",
            isPinned: true,
            authMethod: .privateKey,
            requireBiometrics: false,
            isDemo: true,
            lastConnectedAt: Date()
        )
    }
}

enum SessionConnectionState: Equatable, Sendable {
    case connecting
    case connected
    case reconnecting(attempt: Int)
    case disconnected(reason: String?)
    case ended

    var isLive: Bool {
        if case .connected = self { return true }
        return false
    }

    var badgeColor: Color {
        switch self {
        case .connected: return .green
        case .connecting, .reconnecting: return .orange
        case .disconnected: return .red
        case .ended: return .secondary
        }
    }
}

/// Represents an open or tracked mobile terminal session instance.
@MainActor
@Observable
final class MobileSessionInstance: Identifiable {
    let id: String
    let hostID: String
    var hostName: String
    var hostDestination: String
    var isDemo: Bool
    var session: RelaySession
    var state: SessionConnectionState = .connecting
    var activity: RelaySessionActivity = .idle
    var statusLabel: String?
    var previewLines: [String] = []
    var currentDirectory: String = ""
    var lastActivityAt: Date = Date()
    var lastOpenedAt: Date = Date()
    var reconnectAttempts: Int = 0
    var needsNegotiation: Bool = false
    var retryPending: Bool = false
    var authBlocked: Bool = false
    var manuallyDisconnected: Bool = false

    /// Unread indicator shown as a warm yellow dot on the Sessions card list.
    var hasUnread: Bool {
        activity == .unread
    }

    /// Buffered terminal output chunks so switching tabs/views keeps history intact.
    @ObservationIgnored var scrollbackBuffer = Data()
    @ObservationIgnored var onOutputChunk: ((Data) -> Void)?
    @ObservationIgnored var ptyChannel: SSHPTYSession?
    @ObservationIgnored var connectTask: Task<Void, Never>?
    @ObservationIgnored var connectionGeneration: UInt64 = 0
    @ObservationIgnored var demoShell: DemoTerminalSession?
    @ObservationIgnored var mismatchNonce: String?
    @ObservationIgnored var mismatchSeen: Bool = false
    @ObservationIgnored var livenessOverride: (() -> Bool)?

    var isTransportAlive: Bool {
        if isDemo { return true }
        if let livenessOverride { return livenessOverride() }
        return ptyChannel?.isConnectionAlive == true
    }

    init(host: IOSHostProfile, session: RelaySession) {
        self.id = "\(host.id)::\(session.id)"
        self.hostID = host.id
        self.hostName = host.name
        self.hostDestination = host.destinationKey
        self.isDemo = host.isDemo
        self.session = session
        self.currentDirectory = host.isDemo ? DemoWorkspaceEngine.rootPath : ""
    }

    func appendOutput(_ data: Data, isCurrentlyViewed: Bool) {
        // Keep up to 256 KB of recent VT100 stream for re-attaching UI views smoothly.
        scrollbackBuffer.append(data)
        if scrollbackBuffer.count > 262_144 {
            scrollbackBuffer.removeFirst(scrollbackBuffer.count - 262_144)
        }
        lastActivityAt = Date()

        let text = String(decoding: data, as: UTF8.self)
        if RelaySessionActivity.running(in: text) {
            activity = .running
            statusLabel = "Running"
        } else if !isCurrentlyViewed {
            activity = .unread
        }
        updatePreviewSnippet(from: text)
        onOutputChunk?(data)
    }

    func markViewed() {
        lastOpenedAt = Date()
        activity = activity.acknowledged
    }

    private func updatePreviewSnippet(from chunk: String) {
        let stripped = chunk.replacingOccurrences(
            of: "\u{1B}(?:\\[[0-?]*[ -/]*[@-~]|\\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\\\))",
            with: "",
            options: .regularExpression
        )
        let fresh = stripped
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !fresh.isEmpty {
            previewLines = Array((previewLines + fresh).suffix(3))
        }
    }
}

// MARK: - RelayThemeSpec UIKit / SwiftUI Extensions

extension RelayThemeSpec {
    var bgUIColor: UIColor { Self.uiColor(hex: background) }
    var fgUIColor: UIColor { Self.uiColor(hex: foreground) }
    var cursorUIColor: UIColor { Self.uiColor(hex: cursor) }
    var selectionUIColor: UIColor { Self.uiColor(hex: selection) }
    var selectedTextUIColor: UIColor { Self.uiColor(hex: selectedText) }

    var bgColor: Color { Color(uiColor: bgUIColor) }
    var fgColor: Color { Color(uiColor: fgUIColor) }
    var surfaceColor: Color { Color(uiColor: Self.uiColor(hex: chrome.surface)) }
    var cardColor: Color { Color(uiColor: Self.uiColor(hex: chrome.card)) }
    var accentColor: Color { Color(uiColor: Self.uiColor(hex: chrome.accent)) }
    var jadeColor: Color { Color(uiColor: Self.uiColor(hex: chrome.jade)) }

    static func uiColor(hex: String) -> UIColor {
        let rgb = hexToRGB(hex) ?? 0x19202e
        return UIColor(
            red: CGFloat((rgb >> 16) & 255) / 255.0,
            green: CGFloat((rgb >> 8) & 255) / 255.0,
            blue: CGFloat(rgb & 255) / 255.0,
            alpha: 1.0
        )
    }

    static func rgbComponents(hex: String) -> (r: UInt16, g: UInt16, b: UInt16) {
        let rgb = hexToRGB(hex) ?? 0
        return (UInt16((rgb >> 16) & 255), UInt16((rgb >> 8) & 255), UInt16(rgb & 255))
    }
}
