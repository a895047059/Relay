import Foundation
import Network
import RelayCore
import SwiftUI

enum MainTab: String, CaseIterable, Identifiable, Hashable {
    case sessions
    case servers
    case files
    case settings

    var id: String { rawValue }
}

/// Central @Observable state coordinator for Relay iOS & iPadOS.
@MainActor
@Observable
final class RelayAppStore {
    // MARK: - Storage Keys
    private static let hostsKey = "relay.ios.hosts.v1"
    private static let sshKeysKey = "relay.ios.sshKeys.v1"
    private static let themeKey = "relay.ios.themeID.v1"
    private static let fontSizeKey = "relay.ios.fontSize.v1"
    private static let lineHeightKey = "relay.ios.lineHeight.v1"
    private static let improveContrastKey = "relay.ios.improveContrast.v1"
    private static let languageKey = "relay.interfaceLanguage"
    private static let biometricDefaultKey = "relay.ios.biometricDefault.v1"
    private static let demoEnabledKey = "relay.ios.demoEnabled.v1"

    let defaults: UserDefaults
    let vault: KeychainVault
    let knownHosts: KnownHostStore

    // MARK: - Navigation & Workspace State
    var selectedTab: MainTab = .sessions
    var hosts: [IOSHostProfile] = []
    var sshKeys: [StoredSSHKey] = []
    var inventories: [String: RelayInventory] = [:]
    var probingHostIDs: Set<String> = []
    var hostErrors: [String: String] = [:]

    var sessions: [MobileSessionInstance] = []
    var activeSessionID: String?
    var isDemoWorkspaceActive: Bool = false

    // MARK: - Appearance & Preferences
    var selectedThemeID: String = "night" {
        didSet { defaults.set(selectedThemeID, forKey: Self.themeKey) }
    }
    var fontSize: Double = 14 {
        didSet { defaults.set(fontSize, forKey: Self.fontSizeKey) }
    }
    var lineHeightMultiplier: Double = 1.15 {
        didSet { defaults.set(lineHeightMultiplier, forKey: Self.lineHeightKey) }
    }
    var improveContrast: Bool = true {
        didSet { defaults.set(improveContrast, forKey: Self.improveContrastKey) }
    }
    var language: RelayLanguageCode = .english {
        didSet { defaults.set(language.rawValue, forKey: Self.languageKey) }
    }
    var accessoryPreferences: KeyboardAccessoryPreferences = .default {
        didSet { accessoryPreferences.save(to: defaults) }
    }
    var defaultRequireBiometrics: Bool = false {
        didSet { defaults.set(defaultRequireBiometrics, forKey: Self.biometricDefaultKey) }
    }

    // MARK: - TOFU Challenge Queue & Global Alerts
    private struct PendingHostKeyRequest {
        let key: String
        let challenge: HostKeyChallenge
        var continuations: [CheckedContinuation<Bool, Never>]
    }

    var pendingHostKeyChallenge: HostKeyChallenge?
    @ObservationIgnored private var hostKeyQueue: [PendingHostKeyRequest] = []
    var globalErrorMessage: String?

    // MARK: - Network & Lifecycle Recovery
    nonisolated static let steadyKeepAliveIntervalSeconds: Int = RelayRecoveryRules.steadyRetryDelay
    nonisolated static let foregroundRecoveryDebounceSeconds: TimeInterval = TimeInterval(RelayRecoveryRules.foregroundWakeDebounceSeconds)

    private struct RecoveryTaskEntry {
        let id: UUID
        let task: Task<Void, Never>
        var sleeping: Bool
    }

    var isNetworkSatisfied: Bool = true
    var lastBackgroundedAt: Date?
    @ObservationIgnored private let retryDelays: [Int]
    @ObservationIgnored private let steadyProbeIntervalSeconds: Int
    @ObservationIgnored private let foregroundDebounceSeconds: TimeInterval
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private let monitorQueue = DispatchQueue(label: "com.lyq.relay.network")
    @ObservationIgnored private var recoveryTasks: [String: RecoveryTaskEntry] = [:]
    @ObservationIgnored private var lastForegroundRecoveryAt: [String: Date] = [:]
    @ObservationIgnored var probeInventoryOverride: (@Sendable (IOSHostProfile) async throws -> RelayInventory)?
    @ObservationIgnored var startPTYOverride: ((MobileSessionInstance, IOSHostProfile, Bool, Bool) -> Void)?

    init(
        defaults: UserDefaults = .standard,
        vault: KeychainVault = KeychainVault(),
        startMonitoring: Bool = true,
        retryDelays: [Int] = RelayRecoveryRules.defaultRetryDelays,
        steadyProbeIntervalSeconds: Int = RelayAppStore.steadyKeepAliveIntervalSeconds,
        foregroundDebounceSeconds: TimeInterval = RelayAppStore.foregroundRecoveryDebounceSeconds
    ) {
        self.defaults = defaults
        self.vault = vault
        self.knownHosts = KnownHostStore(defaults: defaults)
        self.retryDelays = retryDelays
        self.steadyProbeIntervalSeconds = steadyProbeIntervalSeconds
        self.foregroundDebounceSeconds = foregroundDebounceSeconds

        loadPreferences()
        loadHosts()
        loadSSHKeys()

        if defaults.bool(forKey: Self.demoEnabledKey) {
            enterDemoWorkspace(switchTab: false)
        }

        if startMonitoring {
            startNetworkMonitor()
        }
    }

    nonisolated static func nextRetryDelaySeconds(
        attempts: Int,
        delays: [Int] = RelayRecoveryRules.defaultRetryDelays,
        steadyInterval: Int = steadyKeepAliveIntervalSeconds
    ) -> Int {
        if delays == RelayRecoveryRules.defaultRetryDelays && steadyInterval == RelayRecoveryRules.steadyRetryDelay {
            return RelayRecoveryRules.retryDelay(forAttempt: attempts)
        }
        let index = max(0, attempts)
        return index < delays.count ? delays[index] : max(0, steadyInterval)
    }

    nonisolated static func hasAbnormalDisconnectMarker(in text: String) -> Bool {
        RelayRecoveryRules.isTransientDisconnectOutput(text)
    }

    nonisolated static func isUnexpectedDisconnect(
        kind: RelaySessionKind,
        needsNegotiation: Bool,
        hasInstanceID: Bool,
        exitCode: Int32?,
        tail: String
    ) -> Bool {
        guard !needsNegotiation else { return false }
        return RelayRecoveryRules.shouldReconnect(
            exitCode: exitCode,
            tail: tail,
            hasInstanceID: hasInstanceID,
            isPersistent: kind != .plain
        )
    }

    nonisolated static func isAuthOrHostKeyFailure(errorText: String, error: Error? = nil) -> Bool {
        if RelayRecoveryRules.isAuthFailureBlocked(tail: errorText) {
            return true
        }
        let lower = errorText.lowercased()
        if lower.contains("host key") || lower.contains("authentication failed") || lower.contains("missing credentials") {
            return true
        }
        if let sshErr = error as? RelaySSHError {
            switch sshErr {
            case .hostKeyRejected, .hostKeyMismatch, .missingCredentials, .invalidPrivateKey:
                return true
            default:
                break
            }
        }
        return false
    }

    // MARK: - Computed Properties

    var currentTheme: RelayThemeSpec {
        RelayThemeSpec.preset(named: selectedThemeID) ?? RelayThemeSpec.night
    }

    var activeSession: MobileSessionInstance? {
        guard let activeSessionID else { return nil }
        return sessions.first { $0.id == activeSessionID }
    }

    var sortedHosts: [IOSHostProfile] {
        hosts.sorted { lhs, rhs in
            if lhs.isDemo != rhs.isDemo { return lhs.isDemo }
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    var connectedSessions: [MobileSessionInstance] {
        sessions.filter { $0.state.isLive || $0.isDemo }
    }

    func tr(_ key: String, _ args: CustomStringConvertible...) -> String {
        RelayLocalization.shared.text(key, language: language, arguments: args)
    }

    // MARK: - Demo Workspace (App Store 2.1 Review Friendly)

    func enterDemoWorkspace(switchTab: Bool = true) {
        isDemoWorkspaceActive = true
        defaults.set(true, forKey: Self.demoEnabledKey)

        let demoHost = IOSHostProfile.demoHost()
        if !hosts.contains(where: { $0.id == demoHost.id }) {
            hosts.insert(demoHost, at: 0)
        }

        let demoEntries = [
            RelaySession(
                kind: .zmx,
                name: "api-deploy",
                program: "deploy-watch",
                connected: true,
                legacySymbols: false,
                instance: "4210-1766400100",
                taskTitle: "API v1.8.7 Rolling Deploy"
            ),
            RelaySession(
                kind: .tmux,
                name: "codex-agent",
                program: "codex",
                connected: true,
                legacySymbols: false,
                instance: "5102-1766400200-$1",
                taskTitle: "Review Release Checklist"
            ),
            RelaySession(
                kind: .tmux,
                name: "logs-tail",
                program: "tail",
                connected: false,
                legacySymbols: false,
                instance: "5102-1766400300-$2"
            )
        ]
        inventories[demoHost.id] = RelayInventory(
            platform: "linux-aarch64",
            zmx: true,
            tmux: true,
            entries: demoEntries,
            home: DemoWorkspaceEngine.rootPath
        )

        // Seed live simulated sessions if not already open
        for (idx, entry) in demoEntries.enumerated() {
            let id = "\(demoHost.id)::\(entry.id)"
            if !sessions.contains(where: { $0.id == id }) {
                let instance = MobileSessionInstance(host: demoHost, session: entry)
                instance.state = .connected
                instance.currentDirectory = DemoWorkspaceEngine.rootPath
                if idx == 0 {
                    instance.activity = .running
                    instance.statusLabel = "Running"
                    instance.previewLines = [
                        "[OK] Health check passed on pod-2 (11ms)",
                        "Traffic shifted 100% -> v1.8.7 · p99=18.4ms"
                    ]
                    instance.lastActivityAt = Date().addingTimeInterval(-12)
                } else if idx == 1 {
                    instance.activity = .unread
                    instance.statusLabel = "Needs reply"
                    instance.previewLines = [
                        "Ready to verify /srv/demo/release-notes.html",
                        "Waiting for approval · enter submit"
                    ]
                    instance.lastActivityAt = Date().addingTimeInterval(-95)
                } else {
                    instance.activity = .idle
                    instance.previewLines = [
                        "2026-12-22 18:41:02 GET /healthz 200 1.4ms"
                    ]
                    instance.lastActivityAt = Date().addingTimeInterval(-420)
                }

                let shell = DemoTerminalSession(sessionName: entry.name, kindLabel: entry.kind.rawValue) { [weak instance, weak self] text in
                    guard let instance else { return }
                    let isViewed = self?.activeSessionID == instance.id
                    instance.appendOutput(Data(text.utf8), isCurrentlyViewed: isViewed)
                }
                instance.demoShell = shell
                shell.start()
                // Preserve realistic seeded card snippets & timestamps after initial shell banner
                if idx == 0 {
                    instance.activity = .running
                    instance.statusLabel = "Running"
                    instance.previewLines = [
                        "[OK] Health check passed on pod-2 (11ms)",
                        "Traffic shifted 100% -> v1.8.7 · p99=18.4ms"
                    ]
                    instance.lastActivityAt = Date().addingTimeInterval(-12)
                    instance.lastOpenedAt = Date().addingTimeInterval(-10)
                } else if idx == 1 {
                    instance.activity = .unread
                    instance.statusLabel = "Needs reply"
                    instance.previewLines = [
                        "Ready to verify /srv/demo/release-notes.html",
                        "Waiting for approval · enter submit"
                    ]
                    instance.lastActivityAt = Date().addingTimeInterval(-95)
                    instance.lastOpenedAt = Date().addingTimeInterval(-60)
                } else {
                    instance.activity = .idle
                    instance.statusLabel = nil
                    instance.previewLines = [
                        "2026-12-22 19:14:02 GET /healthz 200 1.4ms",
                        "2026-12-22 19:14:05 POST /v1/sessions 200 8.2ms"
                    ]
                    instance.lastActivityAt = Date().addingTimeInterval(-420)
                    instance.lastOpenedAt = Date().addingTimeInterval(-300)
                }
                sessions.append(instance)
            }
        }

        if switchTab {
            selectedTab = .sessions
        }
    }

    func exitDemoWorkspace() {
        isDemoWorkspaceActive = false
        defaults.set(false, forKey: Self.demoEnabledKey)
        if activeSession?.isDemo == true {
            activeSessionID = nil
        }
        sessions.removeAll { $0.isDemo }
        hosts.removeAll { $0.isDemo }
        inventories.removeValue(forKey: DemoWorkspaceEngine.demoHostID)
    }

    // MARK: - Host CRUD & Keychain

    func saveHost(_ profile: IOSHostProfile, password: String? = nil) {
        var updated = profile
        if updated.authMethod == .password, let password, !password.isEmpty {
            let secretAccount = updated.passwordSecretID ?? "host-pass.\(updated.id)"
            do {
                try vault.saveSecret(password, account: secretAccount)
                updated.passwordSecretID = secretAccount
            } catch {
                globalErrorMessage = error.localizedDescription
            }
        }
        if let idx = hosts.firstIndex(where: { $0.id == updated.id }) {
            let previousDestination = hosts[idx].destinationKey
            hosts[idx] = updated
            if previousDestination != updated.destinationKey {
                recoveryTasks[updated.id]?.task.cancel()
                recoveryTasks.removeValue(forKey: updated.id)
                for s in sessions where s.hostID == updated.id && s.hostDestination != updated.destinationKey {
                    s.retryPending = false
                    s.reconnectAttempts = 0
                }
            }
        } else {
            hosts.append(updated)
        }
        persistHosts()
    }

    func deleteHost(_ profile: IOSHostProfile) {
        if profile.isDemo {
            exitDemoWorkspace()
            return
        }
        if let secretID = profile.passwordSecretID {
            try? vault.deleteSecret(account: secretID)
        }
        recoveryTasks[profile.id]?.task.cancel()
        recoveryTasks.removeValue(forKey: profile.id)
        lastForegroundRecoveryAt.removeValue(forKey: profile.id)
        for s in sessions where s.hostID == profile.id {
            s.connectionGeneration &+= 1
            s.connectTask?.cancel()
            s.connectTask = nil
            s.ptyChannel?.close()
            s.ptyChannel = nil
        }
        sessions.removeAll { $0.hostID == profile.id }
        if activeSession?.hostID == profile.id {
            activeSessionID = nil
        }
        hosts.removeAll { $0.id == profile.id }
        inventories.removeValue(forKey: profile.id)
        persistHosts()
    }

    func togglePin(for host: IOSHostProfile) {
        guard let idx = hosts.firstIndex(where: { $0.id == host.id }) else { return }
        hosts[idx].isPinned.toggle()
        persistHosts()
    }

    // MARK: - SSH Keys CRUD

    @discardableResult
    func generateEd25519Key(label: String) -> SSHKeyManager.GeneratedKeyPair? {
        let pair = SSHKeyManager.generateEd25519KeyPair(label: label)
        do {
            try vault.saveSecret(pair.privateKeyPEM, account: pair.metadata.keychainAccount)
            sshKeys.insert(pair.metadata, at: 0)
            persistSSHKeys()
            return pair
        } catch {
            globalErrorMessage = error.localizedDescription
            return nil
        }
    }

    func importPrivateKey(pem: String, label: String, passphrase: String?) throws -> StoredSSHKey {
        let hasPass = passphrase.map { !$0.isEmpty } ?? false
        let (meta, normalizedPEM) = try SSHKeyManager.inspectImportedPrivateKey(pem, label: label, hasPassphrase: hasPass)
        try vault.saveSecret(normalizedPEM, account: meta.keychainAccount)
        if let passphrase, !passphrase.isEmpty {
            try vault.saveSecret(passphrase, account: meta.passphraseAccount)
        }
        sshKeys.insert(meta, at: 0)
        persistSSHKeys()
        return meta
    }

    func deleteSSHKey(_ key: StoredSSHKey) {
        try? vault.deleteSecret(account: key.keychainAccount)
        try? vault.deleteSecret(account: key.passphraseAccount)
        sshKeys.removeAll { $0.id == key.id }
        persistSSHKeys()
    }

    // MARK: - Credential Resolution & TOFU Host Key Verification

    func resolveAuth(for host: IOSHostProfile) async throws -> ResolvedSSHAuth {
        let username = host.user.isEmpty ? "root" : host.user
        switch host.authMethod {
        case .password:
            guard let secretID = host.passwordSecretID,
                  let password = try await vault.loadSecret(
                    account: secretID,
                    requireBiometrics: host.requireBiometrics,
                    prompt: "Unlock password for \(host.name)"
                  ) else {
                throw RelaySSHError.missingCredentials("No password saved for \(host.name). Edit server to set one.")
            }
            return .password(username: username, password: password)

        case .privateKey:
            guard let keyID = host.keyID,
                  let keyMeta = sshKeys.first(where: { $0.id == keyID }),
                  let pem = try await vault.loadSecret(
                    account: keyMeta.keychainAccount,
                    requireBiometrics: host.requireBiometrics,
                    prompt: "Unlock SSH key \(keyMeta.label)"
                  ) else {
                throw RelaySSHError.missingCredentials("No private key selected for \(host.name). Assign an SSH key in Servers.")
            }
            let passphrase: String?
            if keyMeta.hasPassphrase {
                passphrase = try await vault.loadSecret(account: keyMeta.passphraseAccount, requireBiometrics: false)
            } else {
                passphrase = nil
            }
            return .privateKey(username: username, pem: pem, passphrase: passphrase)
        }
    }

    nonisolated func makeHostKeyEvaluator() -> @Sendable (String, Int, String, String) async -> Bool {
        return { [weak self] host, port, keyType, fingerprint in
            guard let self else { return false }
            return await self.evaluateHostKey(host: host, port: port, keyType: keyType, fingerprint: fingerprint)
        }
    }

    func evaluateHostKey(host: String, port: Int, keyType: String, fingerprint: String) async -> Bool {
        let verdict = knownHosts.verify(host: host, port: port, keyType: keyType, fingerprint: fingerprint)
        switch verdict {
        case .trusted:
            return true
        case .unknown(let h, let p, let kt, let fp):
            return await enqueueHostKeyChallenge(
                HostKeyChallenge(host: h, port: p, keyType: kt, fingerprint: fp, expectedFingerprint: nil)
            )
        case .mismatch(let h, let p, let kt, let expected, let actual):
            // Hard block mismatch unless user explicitly reviews the warning and chooses to replace fingerprint.
            return await enqueueHostKeyChallenge(
                HostKeyChallenge(host: h, port: p, keyType: kt, fingerprint: actual, expectedFingerprint: expected)
            )
        }
    }

    private func enqueueHostKeyChallenge(_ challenge: HostKeyChallenge) async -> Bool {
        let coalescingKey = "\(challenge.host.lowercased()):\(challenge.port)|\(challenge.keyType)|\(challenge.fingerprint)|\(challenge.expectedFingerprint ?? "")"
        return await withCheckedContinuation { continuation in
            if let existingIdx = hostKeyQueue.firstIndex(where: { $0.key == coalescingKey }) {
                hostKeyQueue[existingIdx].continuations.append(continuation)
            } else {
                hostKeyQueue.append(
                    PendingHostKeyRequest(key: coalescingKey, challenge: challenge, continuations: [continuation])
                )
            }
            if pendingHostKeyChallenge == nil {
                advanceHostKeyQueue()
            }
        }
    }

    func resolveHostKeyChallenge(accept: Bool) {
        guard !hostKeyQueue.isEmpty else {
            pendingHostKeyChallenge = nil
            return
        }
        let current = hostKeyQueue.removeFirst()
        if accept {
            knownHosts.trust(
                host: current.challenge.host,
                port: current.challenge.port,
                keyType: current.challenge.keyType,
                fingerprint: current.challenge.fingerprint
            )
        }
        pendingHostKeyChallenge = nil
        for cont in current.continuations {
            cont.resume(returning: accept)
        }
        advanceHostKeyQueue()
    }

    private func advanceHostKeyQueue() {
        while let next = hostKeyQueue.first {
            let verdict = knownHosts.verify(
                host: next.challenge.host,
                port: next.challenge.port,
                keyType: next.challenge.keyType,
                fingerprint: next.challenge.fingerprint
            )
            if case .trusted = verdict {
                let satisfied = hostKeyQueue.removeFirst()
                for cont in satisfied.continuations {
                    cont.resume(returning: true)
                }
                continue
            }
            pendingHostKeyChallenge = next.challenge
            return
        }
        pendingHostKeyChallenge = nil
    }

    // MARK: - Probing & Session Lifecycle

    func probeHost(_ host: IOSHostProfile) async {
        if host.isDemo {
            enterDemoWorkspace(switchTab: false)
            return
        }
        probingHostIDs.insert(host.id)
        hostErrors.removeValue(forKey: host.id)
        defer { probingHostIDs.remove(host.id) }

        do {
            let previous = inventories[host.id]
            let fresh: RelayInventory
            if let probeOverride = probeInventoryOverride {
                fresh = try await probeOverride(host)
            } else {
                let auth = try await resolveAuth(for: host)
                fresh = try await RelaySSHEngine.probeInventory(
                    host: host,
                    auth: auth,
                    hostKeyEvaluator: makeHostKeyEvaluator()
                )
            }
            inventories[host.id] = fresh.preservingOrder(of: previous)
            if let idx = hosts.firstIndex(where: { $0.id == host.id }) {
                hosts[idx].lastConnectedAt = Date()
                persistHosts()
            }
        } catch {
            hostErrors[host.id] = error.localizedDescription
        }
    }

    func openSession(
        host: IOSHostProfile,
        session: RelaySession,
        create: Bool = false,
        resuming: Bool = false
    ) {
        let id = "\(host.id)::\(session.id)"
        if let existing = sessions.first(where: { $0.id == id }) {
            let shouldForceReconnect: Bool
            if case .ended = existing.state {
                shouldForceReconnect = true
            } else {
                shouldForceReconnect = existing.authBlocked
                    || existing.needsNegotiation
                    || isAuthOrHostKeyBlocked(existing)
            }
            if shouldForceReconnect {
                existing.hostName = host.name
                existing.hostDestination = host.destinationKey
                existing.session = session
                existing.scrollbackBuffer.removeAll(keepingCapacity: false)
                existing.markViewed()
                activeSessionID = existing.id
                reconnect(existing)
            } else {
                openOrActivateSession(existing)
            }
            return
        }

        let instance = MobileSessionInstance(host: host, session: session)
        instance.markViewed()
        sessions.insert(instance, at: 0)
        activeSessionID = instance.id

        if host.isDemo {
            instance.state = .connected
            let shell = DemoTerminalSession(sessionName: session.name, kindLabel: session.kind.rawValue) { [weak instance, weak self] text in
                guard let instance else { return }
                let isViewed = self?.activeSessionID == instance.id
                instance.appendOutput(Data(text.utf8), isCurrentlyViewed: isViewed)
            }
            instance.demoShell = shell
            shell.start()
            return
        }

        startPTY(for: instance, host: host, create: create, resuming: resuming)
    }

    func createQuickSession(on host: IOSHostProfile, name: String, kind: RelaySessionKind) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard kind == .plain || RelaySession.validName(cleanName, for: kind) else {
            globalErrorMessage = tr("Use letters, numbers, dots, hyphens or underscores.")
            return
        }
        let session = RelaySession(kind: kind, name: cleanName.isEmpty ? "shell" : cleanName)
        openSession(host: host, session: session, create: kind != .plain, resuming: false)
    }

    func openOrActivateSession(_ instance: MobileSessionInstance) {
        instance.markViewed()
        activeSessionID = instance.id
        reconnectOnEnter(instance.id)
    }

    @discardableResult
    func reconnectOnEnter(_ sessionID: String) -> Bool {
        guard let instance = sessions.first(where: { $0.id == sessionID }),
              !instance.isDemo,
              let host = hosts.first(where: { $0.id == instance.hostID }),
              host.destinationKey == instance.hostDestination else {
            return false
        }
        if instance.needsNegotiation {
            instance.retryPending = false
            return false
        }
        if isAuthOrHostKeyBlocked(instance) {
            instance.authBlocked = true
            instance.retryPending = false
            return false
        }

        if instance.state.isLive {
            if instance.isTransportAlive {
                return false
            }
            // Zombie ".connected" session detected when entering terminal view -> tear down & reconnect immediately.
            instance.connectionGeneration &+= 1
            instance.ptyChannel?.close()
            instance.ptyChannel = nil
            instance.state = .disconnected(reason: tr("Connection dropped. Reconnecting…"))
        } else if case .connecting = instance.state {
            return false
        }

        let needsRecover: Bool
        switch instance.state {
        case .disconnected, .reconnecting:
            needsRecover = true
        case .ended, .connecting, .connected:
            needsRecover = false
        }
        guard needsRecover else { return false }

        instance.manuallyDisconnected = false
        instance.reconnectAttempts = 0
        // Clear any stale NWPathMonitor offline state when user explicitly enters a session.
        if !isNetworkSatisfied {
            isNetworkSatisfied = true
        }

        if instance.session.kind == .plain {
            reconnect(instance)
            return true
        }

        instance.retryPending = true
        if let existing = recoveryTasks[instance.hostID], existing.sleeping {
            existing.task.cancel()
            recoveryTasks.removeValue(forKey: instance.hostID)
        }
        scheduleAutoReconnect(for: instance.hostID, immediate: true)
        return true
    }

    func reconnect(_ instance: MobileSessionInstance) {
        guard !instance.isDemo else {
            instance.state = .connected
            return
        }
        guard let host = hosts.first(where: { $0.id == instance.hostID }) else { return }
        instance.hostDestination = host.destinationKey
        instance.authBlocked = false
        instance.manuallyDisconnected = false
        instance.retryPending = false
        instance.reconnectAttempts = 0
        instance.needsNegotiation = false
        startPTY(for: instance, host: host, create: false, resuming: instance.session.hasInstanceID)
    }

    func disconnect(_ instance: MobileSessionInstance) {
        instance.connectionGeneration &+= 1
        instance.connectTask?.cancel()
        instance.connectTask = nil
        instance.ptyChannel?.close()
        instance.ptyChannel = nil
        instance.manuallyDisconnected = true
        instance.retryPending = false
        instance.reconnectAttempts = 0
        if !instance.isDemo {
            instance.state = .disconnected(reason: tr("Disconnected"))
        }
        cancelRecoveryIfIdle(for: instance.hostID)
    }

    func closeLocalSession(_ instance: MobileSessionInstance) {
        let hostID = instance.hostID
        instance.connectionGeneration &+= 1
        instance.connectTask?.cancel()
        instance.connectTask = nil
        instance.ptyChannel?.close()
        instance.ptyChannel = nil
        instance.retryPending = false
        if activeSessionID == instance.id {
            activeSessionID = nil
        }
        sessions.removeAll { $0.id == instance.id }
        cancelRecoveryIfIdle(for: hostID)
    }

    func deleteRemoteSession(_ instance: MobileSessionInstance) async {
        if instance.isDemo {
            closeLocalSession(instance)
            if var inv = inventories[DemoWorkspaceEngine.demoHostID] {
                inv.entries.removeAll { $0.id == instance.session.id }
                inventories[DemoWorkspaceEngine.demoHostID] = inv
            }
            return
        }
        guard let host = hosts.first(where: { $0.id == instance.hostID }) else { return }
        do {
            let auth = try await resolveAuth(for: host)
            let cmd = try RelaySSHCommands.killCommand(for: instance.session)
            _ = try await RelaySSHEngine.execute(
                host: host,
                auth: auth,
                command: cmd,
                maxOutputBytes: 65_536,
                hostKeyEvaluator: makeHostKeyEvaluator()
            )
            closeLocalSession(instance)
            await probeHost(host)
        } catch {
            globalErrorMessage = error.localizedDescription
        }
    }

    private func startPTY(for instance: MobileSessionInstance, host: IOSHostProfile, create: Bool, resuming: Bool) {
        // Cancel any in-flight connect attempt and close prior PTY before advancing generation.
        instance.connectionGeneration &+= 1
        let generation = instance.connectionGeneration
        instance.connectTask?.cancel()
        instance.connectTask = nil
        instance.ptyChannel?.close()
        instance.ptyChannel = nil

        instance.state = .connecting
        instance.mismatchSeen = false
        instance.manuallyDisconnected = false

        if let startPTYOverride {
            startPTYOverride(instance, host, create, resuming)
            return
        }

        let command: String?
        if instance.session.kind == .plain {
            command = nil
        } else if create {
            command = RelaySSHCommands.createCommand(for: instance.session, language: language)
        } else if resuming && instance.session.hasInstanceID {
            let nonce = RelayRecoveryRules.makeMismatchNonce()
            instance.mismatchNonce = nonce
            command = RelaySSHCommands.resumeCommand(for: instance.session, mismatchNonce: nonce, language: language)
        } else {
            command = RelaySSHCommands.connectCommand(for: instance.session, allowRecreate: true, language: language)
        }

        instance.connectTask = Task { [weak self, weak instance] in
            guard let self, let instance else { return }
            do {
                let auth = try await self.resolveAuth(for: host)
                guard !Task.isCancelled, instance.connectionGeneration == generation,
                      self.sessions.contains(where: { $0.id == instance.id }) else {
                    return
                }
                let pty = try await RelaySSHEngine.openPTY(
                    host: host,
                    auth: auth,
                    cols: 80,
                    rows: 24,
                    initialCommand: command,
                    hostKeyEvaluator: self.makeHostKeyEvaluator(),
                    onData: { [weak instance, weak self] data in
                        Task { @MainActor in
                            guard let instance, instance.connectionGeneration == generation else { return }
                            let isViewed = self?.activeSessionID == instance.id
                            instance.appendOutput(data, isCurrentlyViewed: isViewed)
                        }
                    },
                    onClose: { [weak instance, weak self] exitCode in
                        Task { @MainActor in
                            guard let self, let instance else { return }
                            self.handlePTYClosed(
                                instance: instance,
                                generation: generation,
                                exitCode: exitCode,
                                resuming: resuming
                            )
                        }
                    }
                )
                guard !Task.isCancelled,
                      instance.connectionGeneration == generation,
                      self.sessions.contains(where: { $0.id == instance.id }) else {
                    pty.close()
                    return
                }
                instance.ptyChannel = pty
                instance.connectTask = nil
                instance.state = .connected
                instance.reconnectAttempts = 0
                instance.retryPending = false
                instance.authBlocked = false
                if let idx = self.hosts.firstIndex(where: { $0.id == host.id }) {
                    self.hosts[idx].lastConnectedAt = Date()
                    self.persistHosts()
                }
            } catch {
                guard !Task.isCancelled, instance.connectionGeneration == generation else { return }
                instance.connectTask = nil
                let errText = error.localizedDescription
                instance.state = .disconnected(reason: errText)
                if Self.isAuthOrHostKeyFailure(errorText: errText, error: error) {
                    instance.authBlocked = true
                    instance.retryPending = false
                    instance.reconnectAttempts = 0
                } else if instance.session.kind != .plain && !instance.manuallyDisconnected {
                    instance.retryPending = true
                    self.scheduleAutoReconnect(for: instance.hostID)
                }
            }
        }
    }

    func handlePTYClosed(instance: MobileSessionInstance, generation: UInt64, exitCode: Int?, resuming: Bool) {
        // Ignore stale callbacks from superseded PTY channels.
        guard instance.connectionGeneration == generation,
              sessions.contains(where: { $0.id == instance.id }) else {
            return
        }
        instance.ptyChannel = nil
        let code32 = exitCode.map(Int32.init)

        // Check OSC mismatch nonce negotiation rule from RelayCore
        if RelayRecoveryRules.shouldNegotiate(
            resuming: resuming,
            mismatchSeen: instance.mismatchSeen,
            autoNegotiated: false,
            exitCode: code32,
            kind: instance.session.kind
        ) {
            instance.needsNegotiation = true
            if let host = hosts.first(where: { $0.id == instance.hostID }) {
                // Negotiate fresh attach via connectCommand
                startPTY(for: instance, host: host, create: false, resuming: false)
                return
            }
        }

        let tail = String(decoding: instance.scrollbackBuffer.suffix(2048), as: UTF8.self)
        if instance.session.kind != .plain && code32 != 0 && RelayRecoveryRules.isAuthFailureBlocked(tail: tail) {
            instance.authBlocked = true
            instance.retryPending = false
            instance.reconnectAttempts = 0
            instance.state = .disconnected(reason: tr("Sign-in failed. Check the username, password or key, or connect directly."))
            return
        }
        if Self.isUnexpectedDisconnect(
            kind: instance.session.kind,
            needsNegotiation: instance.needsNegotiation,
            hasInstanceID: instance.session.hasInstanceID,
            exitCode: code32,
            tail: tail
        ) {
            instance.manuallyDisconnected = false
            instance.retryPending = true
            instance.state = .disconnected(reason: tr("Connection dropped. Reconnecting…"))
            scheduleAutoReconnect(for: instance.hostID)
        } else {
            instance.retryPending = false
            instance.state = .ended
        }
    }

    // MARK: - ScenePhase & Network Recovery

    func handleScenePhaseChange(_ newPhase: ScenePhase, now: Date = Date()) {
        switch newPhase {
        case .background, .inactive:
            if lastBackgroundedAt == nil {
                lastBackgroundedAt = now
            }
        case .active:
            guard lastBackgroundedAt != nil else { return }
            lastBackgroundedAt = nil
            // Trigger debounced (5s per host) foreground recovery for disconnected and zombie sessions.
            triggerForegroundRecovery(now: now, bypassDebounce: false)
        @unknown default:
            break
        }
    }

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasOffline = !self.isNetworkSatisfied
                self.isNetworkSatisfied = satisfied
                if wasOffline && satisfied {
                    self.triggerForegroundRecovery(bypassDebounce: true)
                }
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    func triggerForegroundRecovery(now: Date = Date(), bypassDebounce: Bool = false) {
        // Clear any stale NWPathMonitor offline state when the app actively returns to foreground (matches macOS appBecameActive).
        if !isNetworkSatisfied {
            isNetworkSatisfied = true
        }

        // 1. Detect zombie ".connected" sessions whose underlying TCP/SSH channel died while suspended in background,
        //    and collect all disconnected/waiting persistent sessions for immediate probe recovery.
        var affectedHostIDs = Set<String>()
        var liveProbeHostIDs = Set<String>()
        var plainZombieSessions: [MobileSessionInstance] = []

        for s in sessions where !s.isDemo {
            guard let host = hosts.first(where: { $0.id == s.hostID }),
                  host.destinationKey == s.hostDestination else {
                s.retryPending = false
                s.reconnectAttempts = 0
                continue
            }
            if s.needsNegotiation {
                s.retryPending = false
                continue
            }
            if isAuthOrHostKeyBlocked(s) {
                s.authBlocked = true
                s.retryPending = false
                continue
            }
            if s.manuallyDisconnected {
                continue
            }

            if s.state.isLive {
                if !s.isTransportAlive {
                    s.connectionGeneration &+= 1
                    s.ptyChannel?.close()
                    s.ptyChannel = nil
                    s.reconnectAttempts = 0
                    s.state = .disconnected(reason: tr("Connection dropped. Reconnecting…"))
                    if s.session.kind == .plain {
                        plainZombieSessions.append(s)
                    } else {
                        s.retryPending = true
                        affectedHostIDs.insert(s.hostID)
                    }
                } else {
                    liveProbeHostIDs.insert(s.hostID)
                }
            } else if s.session.kind != .plain {
                let recoverableState: Bool
                switch s.state {
                case .disconnected, .reconnecting:
                    recoverableState = true
                case .connecting, .connected, .ended:
                    recoverableState = s.retryPending
                }
                if recoverableState {
                    s.reconnectAttempts = 0
                    s.retryPending = true
                    affectedHostIDs.insert(s.hostID)
                }
            }
        }

        for hostID in affectedHostIDs {
            if !bypassDebounce,
               let last = lastForegroundRecoveryAt[hostID],
               now.timeIntervalSince(last) < foregroundDebounceSeconds {
                continue
            }
            lastForegroundRecoveryAt[hostID] = now
            if let existing = recoveryTasks[hostID], existing.sleeping {
                existing.task.cancel()
                recoveryTasks.removeValue(forKey: hostID)
            }
            scheduleAutoReconnect(for: hostID, immediate: true)
        }

        for zombie in plainZombieSessions {
            if !bypassDebounce,
               let last = lastForegroundRecoveryAt[zombie.hostID],
               now.timeIntervalSince(last) < foregroundDebounceSeconds {
                continue
            }
            lastForegroundRecoveryAt[zombie.hostID] = now
            reconnect(zombie)
        }

        // 2. Actively probe hosts that still report ".connected" after returning from background to verify liveness.
        for hostID in liveProbeHostIDs where !affectedHostIDs.contains(hostID) {
            if !bypassDebounce,
               let last = lastForegroundRecoveryAt[hostID],
               now.timeIntervalSince(last) < foregroundDebounceSeconds {
                continue
            }
            lastForegroundRecoveryAt[hostID] = now
            guard let host = hosts.first(where: { $0.id == hostID }) else { continue }
            let expectedDestination = host.destinationKey
            Task { [weak self] in
                guard let self else { return }
                await self.probeHost(host)
                guard let currentHost = self.hosts.first(where: { $0.id == hostID }),
                      currentHost.destinationKey == expectedDestination else {
                    return
                }
                // Only inspect sessions that are STILL nominally `.connected` (`state.isLive`) on the same destination,
                // never mutating `.connecting` or `.ended` sessions.
                let deadLiveSessions = self.sessions.filter { s in
                    s.hostID == hostID
                        && !s.isDemo
                        && s.session.kind != .plain
                        && s.state.isLive
                        && s.hostDestination == expectedDestination
                        && !s.isTransportAlive
                        && !s.needsNegotiation
                        && !s.manuallyDisconnected
                        && !self.isAuthOrHostKeyBlocked(s)
                }
                if !deadLiveSessions.isEmpty {
                    for s in deadLiveSessions {
                        s.connectionGeneration &+= 1
                        s.ptyChannel?.close()
                        s.ptyChannel = nil
                        s.reconnectAttempts = 0
                        s.retryPending = true
                        s.state = .disconnected(reason: self.tr("Connection dropped. Reconnecting…"))
                    }
                    self.scheduleAutoReconnect(for: hostID, immediate: true)
                }
            }
        }
    }

    private func isAuthOrHostKeyBlocked(_ instance: MobileSessionInstance) -> Bool {
        if instance.authBlocked { return true }
        if case .disconnected(let reason) = instance.state,
           let reason,
           Self.isAuthOrHostKeyFailure(errorText: reason) {
            return true
        }
        let tail = String(decoding: instance.scrollbackBuffer.suffix(2048), as: UTF8.self)
        return RelayRecoveryRules.isAuthFailureBlocked(tail: tail)
    }

    private func eligibleRecoverySessions(for hostID: String) -> [MobileSessionInstance] {
        guard let host = hosts.first(where: { $0.id == hostID }) else {
            for s in sessions where s.hostID == hostID && s.retryPending {
                s.retryPending = false
                s.reconnectAttempts = 0
            }
            return []
        }
        var eligible: [MobileSessionInstance] = []
        for s in sessions where s.hostID == hostID && !s.isDemo && s.session.kind != .plain && !s.state.isLive && s.retryPending {
            if s.needsNegotiation || s.manuallyDisconnected || isAuthOrHostKeyBlocked(s) || s.hostDestination != host.destinationKey {
                s.retryPending = false
                s.reconnectAttempts = 0
                if s.needsNegotiation {
                s.retryPending = false
                continue
            }
            if isAuthOrHostKeyBlocked(s) {
                    s.authBlocked = true
                }
                continue
            }
            eligible.append(s)
        }
        return eligible
    }

    private func cancelRecoveryIfIdle(for hostID: String) {
        if eligibleRecoverySessions(for: hostID).isEmpty {
            recoveryTasks[hostID]?.task.cancel()
            recoveryTasks.removeValue(forKey: hostID)
        }
    }

    func scheduleAutoReconnect(for hostID: String, immediate: Bool = false) {
        guard isNetworkSatisfied else { return }
        if let existing = recoveryTasks[hostID] {
            if immediate && existing.sleeping {
                existing.task.cancel()
                recoveryTasks.removeValue(forKey: hostID)
            } else {
                return
            }
        }
        let initialBatch = eligibleRecoverySessions(for: hostID)
        guard let minAttempt = initialBatch.map(\.reconnectAttempts).min(),
              hosts.contains(where: { $0.id == hostID }) else {
            return
        }
        let waitSeconds = immediate
            ? 0
            : Self.nextRetryDelaySeconds(
                attempts: minAttempt,
                delays: retryDelays,
                steadyInterval: steadyProbeIntervalSeconds
            )
        let token = UUID()
        let task = Task { [weak self] in
            if waitSeconds > 0 {
                try? await Task.sleep(for: .seconds(waitSeconds))
            }
            guard let self, !Task.isCancelled, self.recoveryTasks[hostID]?.id == token else { return }
            self.recoveryTasks[hostID]?.sleeping = false

            defer {
                if self.recoveryTasks[hostID]?.id == token {
                    self.recoveryTasks.removeValue(forKey: hostID)
                    if !self.eligibleRecoverySessions(for: hostID).isEmpty {
                        self.scheduleAutoReconnect(for: hostID, immediate: false)
                    }
                }
            }

            guard let host = self.hosts.first(where: { $0.id == hostID }) else {
                _ = self.eligibleRecoverySessions(for: hostID)
                return
            }
            let currentBatch = self.eligibleRecoverySessions(for: hostID)
            guard !currentBatch.isEmpty else { return }
            let batchIDs = Set(currentBatch.map(\.id))

            for s in currentBatch {
                s.reconnectAttempts += 1
                s.state = .reconnecting(attempt: s.reconnectAttempts)
            }
            do {
                let fresh: RelayInventory
                if let probeOverride = self.probeInventoryOverride {
                    fresh = try await probeOverride(host)
                } else {
                    let auth = try await self.resolveAuth(for: host)
                    fresh = try await RelaySSHEngine.probeInventory(
                        host: host,
                        auth: auth,
                        hostKeyEvaluator: self.makeHostKeyEvaluator()
                    )
                }
                guard !Task.isCancelled,
                      self.hosts.first(where: { $0.id == hostID })?.destinationKey == host.destinationKey else {
                    return
                }
                self.inventories[host.id] = fresh.preservingOrder(of: self.inventories[host.id])
                // Resume ALL currently eligible sessions for this host (including sessions that dropped while the probe was in flight).
                let allEligible = self.eligibleRecoverySessions(for: hostID)
                for s in allEligible {
                    let matched = (s.session.hasInstanceID
                        ? fresh.entries.first(where: { $0.id == s.session.id && $0.instance == s.session.instance })
                        : nil)
                        ?? fresh.entries.first(where: { $0.id == s.session.id && $0.hasInstanceID })
                        ?? fresh.entries.first(where: { $0.id == s.session.id })
                    if let live = matched {
                        s.session = live
                        s.retryPending = false
                        self.startPTY(for: s, host: host, create: false, resuming: live.hasInstanceID)
                    } else {
                        // Never auto-recreate a missing remote session; hand off to explicit user negotiation.
                        s.needsNegotiation = true
                        s.retryPending = false
                        s.reconnectAttempts = 0
                        s.state = .disconnected(reason: self.tr("The original session ended or was replaced. Check the server."))
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                let errText = error.localizedDescription
                let authBlocked = Self.isAuthOrHostKeyFailure(errorText: errText, error: error)
                for s in self.sessions where batchIDs.contains(s.id) {
                    s.state = .disconnected(reason: errText)
                    if authBlocked {
                        s.authBlocked = true
                        s.retryPending = false
                        s.reconnectAttempts = 0
                    }
                }
            }
        }
        recoveryTasks[hostID] = RecoveryTaskEntry(id: token, task: task, sleeping: waitSeconds > 0)
    }

    // MARK: - Persistence

    private func loadPreferences() {
        if let savedTheme = defaults.string(forKey: Self.themeKey), !savedTheme.isEmpty {
            selectedThemeID = savedTheme
        }
        let savedFont = defaults.double(forKey: Self.fontSizeKey)
        if savedFont >= 9 && savedFont <= 24 {
            fontSize = savedFont
        }
        let savedLine = defaults.double(forKey: Self.lineHeightKey)
        if savedLine >= 1.0 && savedLine <= 1.6 {
            lineHeightMultiplier = savedLine
        }
        if defaults.object(forKey: Self.improveContrastKey) != nil {
            improveContrast = defaults.bool(forKey: Self.improveContrastKey)
        }
        if let rawLang = defaults.string(forKey: Self.languageKey),
           let parsed = RelayLanguageCode(rawValue: rawLang) {
            language = parsed
        }
        accessoryPreferences = KeyboardAccessoryPreferences.load(from: defaults)
        defaultRequireBiometrics = defaults.bool(forKey: Self.biometricDefaultKey)
    }

    private func loadHosts() {
        guard let data = defaults.data(forKey: Self.hostsKey),
              let decoded = try? JSONDecoder().decode([IOSHostProfile].self, from: data) else {
            return
        }
        hosts = decoded.filter { !$0.isDemo }
    }

    private func persistHosts() {
        let nonDemo = hosts.filter { !$0.isDemo }
        if let data = try? JSONEncoder().encode(nonDemo) {
            defaults.set(data, forKey: Self.hostsKey)
        }
    }

    private func loadSSHKeys() {
        guard let data = defaults.data(forKey: Self.sshKeysKey),
              let decoded = try? JSONDecoder().decode([StoredSSHKey].self, from: data) else {
            return
        }
        sshKeys = decoded
    }

    private func persistSSHKeys() {
        if let data = try? JSONEncoder().encode(sshKeys) {
            defaults.set(data, forKey: Self.sshKeysKey)
        }
    }
}
