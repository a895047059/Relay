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
    var isNetworkSatisfied: Bool = true
    var lastBackgroundedAt: Date?
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private let monitorQueue = DispatchQueue(label: "com.lyq.relay.network")
    @ObservationIgnored private var recoveryTasks: [String: Task<Void, Never>] = [:]

    init(
        defaults: UserDefaults = .standard,
        vault: KeychainVault = KeychainVault(),
        startMonitoring: Bool = true
    ) {
        self.defaults = defaults
        self.vault = vault
        self.knownHosts = KnownHostStore(defaults: defaults)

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
            hosts[idx] = updated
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
        recoveryTasks[profile.id]?.cancel()
        recoveryTasks.removeValue(forKey: profile.id)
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
            let auth = try await resolveAuth(for: host)
            let previous = inventories[host.id]
            let fresh = try await RelaySSHEngine.probeInventory(
                host: host,
                auth: auth,
                hostKeyEvaluator: makeHostKeyEvaluator()
            )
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
            existing.markViewed()
            activeSessionID = existing.id
            if case .disconnected = existing.state {
                reconnect(existing)
            } else if case .ended = existing.state {
                reconnect(existing)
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

    func reconnect(_ instance: MobileSessionInstance) {
        guard !instance.isDemo else {
            instance.state = .connected
            return
        }
        guard let host = hosts.first(where: { $0.id == instance.hostID }) else { return }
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
        if !instance.isDemo {
            instance.state = .disconnected(reason: tr("Disconnected"))
        }
    }

    func closeLocalSession(_ instance: MobileSessionInstance) {
        instance.connectionGeneration &+= 1
        instance.connectTask?.cancel()
        instance.connectTask = nil
        instance.ptyChannel?.close()
        instance.ptyChannel = nil
        if activeSessionID == instance.id {
            activeSessionID = nil
        }
        sessions.removeAll { $0.id == instance.id }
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
                if let idx = self.hosts.firstIndex(where: { $0.id == host.id }) {
                    self.hosts[idx].lastConnectedAt = Date()
                    self.persistHosts()
                }
            } catch {
                guard !Task.isCancelled, instance.connectionGeneration == generation else { return }
                instance.connectTask = nil
                instance.state = .disconnected(reason: error.localizedDescription)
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

        if RelayRecoveryRules.isUnexpectedDisconnect(
            needsNegotiation: instance.needsNegotiation,
            hasInstanceID: instance.session.hasInstanceID,
            exitCode: code32
        ) {
            let tail = String(decoding: instance.scrollbackBuffer.suffix(2048), as: UTF8.self)
            if RelayRecoveryRules.isAuthFailureBlocked(tail: tail) {
                instance.state = .disconnected(reason: tr("Sign-in failed. Check the username, password or key, or connect directly."))
                return
            }
            instance.state = .disconnected(reason: tr("Connection dropped. Reconnecting…"))
            scheduleAutoReconnect(for: instance.hostID)
        } else {
            instance.state = .ended
        }
    }

    // MARK: - ScenePhase & Network Recovery

    func handleScenePhaseChange(_ newPhase: ScenePhase) {
        switch newPhase {
        case .background:
            lastBackgroundedAt = Date()
        case .active:
            guard let backgroundedAt = lastBackgroundedAt else { return }
            let elapsed = Date().timeIntervalSince(backgroundedAt)
            lastBackgroundedAt = nil
            // If app was suspended > 3 seconds, check live/disconnected non-demo sessions and recover seamlessly.
            if elapsed > 3 {
                triggerForegroundRecovery()
            }
        default:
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
                    self.triggerForegroundRecovery()
                }
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    func triggerForegroundRecovery() {
        guard isNetworkSatisfied else { return }

        // 1. Detect zombie ".connected" sessions whose underlying TCP/SSH channel died while suspended in background.
        var affectedHostIDs = Set<String>()
        var liveProbeHostIDs = Set<String>()
        for s in sessions where !s.isDemo {
            if s.state.isLive {
                if s.ptyChannel?.isConnectionAlive != true {
                    s.connectionGeneration &+= 1
                    s.ptyChannel?.close()
                    s.ptyChannel = nil
                    s.reconnectAttempts = 0
                    s.state = .disconnected(reason: tr("Connection dropped. Reconnecting…"))
                    affectedHostIDs.insert(s.hostID)
                } else {
                    liveProbeHostIDs.insert(s.hostID)
                }
            } else {
                s.reconnectAttempts = 0
                affectedHostIDs.insert(s.hostID)
            }
        }

        for hostID in affectedHostIDs {
            scheduleAutoReconnect(for: hostID, immediate: true)
        }

        // 2. Actively probe hosts that still report ".connected" after returning from background to verify liveness.
        for hostID in liveProbeHostIDs where !affectedHostIDs.contains(hostID) {
            guard let host = hosts.first(where: { $0.id == hostID }) else { continue }
            Task { [weak self] in
                guard let self else { return }
                await self.probeHost(host)
                // If probe revealed dead TCP sockets on any still-marked-connected session, trigger reconnect.
                let needsRecovery = self.sessions.contains {
                    $0.hostID == hostID && !$0.isDemo && ($0.ptyChannel?.isConnectionAlive != true)
                }
                if needsRecovery {
                    self.scheduleAutoReconnect(for: hostID, immediate: true)
                }
            }
        }
    }

    private func scheduleAutoReconnect(for hostID: String, immediate: Bool = false) {
        guard isNetworkSatisfied else { return }
        recoveryTasks[hostID]?.cancel()
        recoveryTasks[hostID] = Task { [weak self] in
            guard let self else { return }
            let delays = RelayRecoveryRules.defaultRetryDelays
            let hostSessions = self.sessions.filter { $0.hostID == hostID && !$0.isDemo && !$0.state.isLive }
            guard let minAttempt = hostSessions.map(\.reconnectAttempts).min(),
                  minAttempt < delays.count,
                  let host = self.hosts.first(where: { $0.id == hostID }) else {
                return
            }
            let waitSeconds = immediate ? 0 : delays[minAttempt]
            if waitSeconds > 0 {
                try? await Task.sleep(for: .seconds(waitSeconds))
                guard !Task.isCancelled else { return }
            }
            let currentBatch = self.sessions.filter { $0.hostID == hostID && !$0.isDemo && !$0.state.isLive }
            guard !currentBatch.isEmpty else { return }
            for s in currentBatch {
                s.reconnectAttempts += 1
                s.state = .reconnecting(attempt: s.reconnectAttempts)
            }
            do {
                let auth = try await self.resolveAuth(for: host)
                let fresh = try await RelaySSHEngine.probeInventory(
                    host: host,
                    auth: auth,
                    hostKeyEvaluator: self.makeHostKeyEvaluator()
                )
                guard !Task.isCancelled else { return }
                self.inventories[host.id] = fresh.preservingOrder(of: self.inventories[host.id])
                for s in currentBatch where self.sessions.contains(where: { $0.id == s.id }) {
                    if let live = fresh.entries.first(where: { $0.id == s.session.id }) {
                        s.session = live
                        self.startPTY(for: s, host: host, create: false, resuming: live.hasInstanceID)
                    } else {
                        self.startPTY(for: s, host: host, create: false, resuming: false)
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                for s in currentBatch {
                    s.state = .disconnected(reason: error.localizedDescription)
                }
                // Continue stepping through defaultRetryDelays [2, 5, 15, 30, 60] unless auth failed or attempts exhausted.
                let errText = error.localizedDescription
                let authBlocked = RelayRecoveryRules.isAuthFailureBlocked(tail: errText)
                    || (error is RelaySSHError && "\(error)".contains("hostKey"))
                let remaining = currentBatch.map(\.reconnectAttempts).min() ?? delays.count
                if !authBlocked && remaining < delays.count {
                    self.scheduleAutoReconnect(for: hostID, immediate: false)
                }
            }
        }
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
