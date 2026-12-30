import Darwin
import RelayCore
import XCTest
@testable import Relay

final class RelayiOSTests: XCTestCase {
    private var suiteName: String!
    private var testDefaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "com.lyq.relay.tests.\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        testDefaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    // MARK: - 1. RelayCore Theme & Localization Integration

    func testAll12ThemesAnd10LanguagesLoadedFromRelayCore() {
        XCTAssertEqual(RelayThemeSpec.presets.count, 12)
        XCTAssertEqual(RelayThemeSpec.presets.filter { !$0.dark }.count, 6)
        XCTAssertEqual(RelayThemeSpec.presets.filter { $0.dark }.count, 6)

        XCTAssertEqual(RelayLanguageCode.allCases.count, 10)
        XCTAssertEqual(RelayLocalization.shared.text("Servers", language: .english), "Servers")
        XCTAssertEqual(RelayLocalization.shared.text("Servers", language: .simplified), "服务器")
        XCTAssertEqual(RelayLocalization.shared.text("Settings", language: .simplified), "偏好设置")
        XCTAssertEqual(RelayLocalization.shared.text("Remote Sessions", language: .simplified), "远程会话")
        XCTAssertEqual(RelayLocalization.shared.text("Remote Files", language: .simplified), "远端文件")
        XCTAssertGreaterThanOrEqual(RelayLocalization.shared.allKeys.count, 498)
    }

    // MARK: - 2. Native Ed25519 Key Generation + Citadel Parsing Round-Trip

    func testGeneratedEd25519KeyPairParsesInCitadel() throws {
        let pair = SSHKeyManager.generateEd25519KeyPair(label: "UnitTest Key")
        XCTAssertTrue(pair.privateKeyPEM.hasPrefix("-----BEGIN OPENSSH PRIVATE KEY-----"))
        XCTAssertTrue(pair.publicKeyOpenSSH.hasPrefix("ssh-ed25519 "))
        XCTAssertTrue(pair.metadata.fingerprint.hasPrefix("SHA256:"))

        // Verify Citadel's OpenSSH parser accepts our generated Ed25519 private key via RelaySSHEngine!
        let authMethod = try RelaySSHEngine.buildAuthentication(
            .privateKey(username: "lyq", pem: pair.privateKeyPEM, passphrase: nil)
        )
        XCTAssertNotNil(authMethod)
    }

    func testImportInvalidPrivateKeyThrows() {
        XCTAssertThrowsError(try SSHKeyManager.inspectImportedPrivateKey("not a key", label: "bad", hasPassphrase: false))
    }

    // MARK: - 3. Strict TOFU Host Key Verification & Mismatch Interception

    @MainActor
    func testTOFUHostKeyStoreTrustAndMismatch() {
        let store = KnownHostStore(defaults: testDefaults)
        let first = store.verify(host: "10.0.0.5", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:abc123")
        XCTAssertEqual(first, .unknown(host: "10.0.0.5", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:abc123"))

        store.trust(host: "10.0.0.5", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:abc123")
        let trusted = store.verify(host: "10.0.0.5", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:abc123")
        XCTAssertEqual(trusted, .trusted)

        // Different fingerprint MUST be intercepted as mismatch!
        let mismatch = store.verify(host: "10.0.0.5", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:evil999")
        XCTAssertEqual(
            mismatch,
            .mismatch(host: "10.0.0.5", port: 22, keyType: "ssh-ed25519", expected: "SHA256:abc123", actual: "SHA256:evil999")
        )

        // Case-insensitive host matching
        let upperMatch = store.verify(host: "10.0.0.5", port: 2222, keyType: "ssh-ed25519", fingerprint: "SHA256:abc123")
        if case .unknown = upperMatch {
            // Port differs -> treated as distinct endpoint
        } else {
            XCTFail("Expected distinct port to require separate TOFU verification")
        }
    }

    // MARK: - 4. Hardened Static HTML Sandbox CSP Injection

    func testHardenedWebViewInjectsCSPAndBlocksScripts() {
        let html = Data("<!doctype html><html><body><script>alert(1)</script><p>ok</p></body></html>".utf8)
        let hardened = String(decoding: HardenedStaticWebView.hardenedHTML(html), as: UTF8.self)
        XCTAssertTrue(hardened.contains("Content-Security-Policy"))
        XCTAssertTrue(hardened.contains("script-src 'none'"))
        XCTAssertTrue(hardened.contains("connect-src 'none'"))
        XCTAssertTrue(HardenedStaticWebView.contentRuleListJSON.contains("\"action\":{\"type\":\"block\"}"))
    }

    // MARK: - 5. Demo Workspace & File Previews (PNG / SVG / HTML / PDF / Code)

    @MainActor
    func testDemoWorkspaceLifecycleAndPreviews() async throws {
        let appStore = RelayAppStore(defaults: testDefaults, startMonitoring: false)
        XCTAssertFalse(appStore.isDemoWorkspaceActive)
        XCTAssertTrue(appStore.sessions.isEmpty)

        appStore.enterDemoWorkspace()
        XCTAssertTrue(appStore.isDemoWorkspaceActive)
        XCTAssertEqual(appStore.sessions.count, 3)
        let demoHost = try XCTUnwrap(appStore.hosts.first(where: \.isDemo))
        let demoSession = try XCTUnwrap(appStore.sessions.first)

        // Browse demo directory
        let listing = try await RemoteFileService.browse(
            host: demoHost,
            session: demoSession.session,
            cwd: DemoWorkspaceEngine.rootPath,
            path: ".",
            auth: nil,
            hostKeyEvaluator: { _, _, _, _ in false }
        )
        XCTAssertEqual(listing.path, "/srv/demo")
        XCTAssertTrue(listing.entries.contains(where: { $0.name == "metrics.png" }))
        XCTAssertTrue(listing.entries.contains(where: { $0.name == "report.pdf" }))
        XCTAssertTrue(listing.entries.contains(where: { $0.name == "release-notes.html" }))

        // Preview PNG image
        let pngItem = try await RemoteFileService.preview(
            host: demoHost,
            session: demoSession.session,
            cwd: "/srv/demo",
            path: "/srv/demo/metrics.png",
            auth: nil,
            hostKeyEvaluator: { _, _, _, _ in false }
        )
        if case .image(let img) = pngItem.content {
            XCTAssertGreaterThan(img.size.width, 100)
        } else {
            XCTFail("Expected PNG image preview")
        }

        // Preview PDF
        let pdfItem = try await RemoteFileService.preview(
            host: demoHost,
            session: demoSession.session,
            cwd: "/srv/demo",
            path: "/srv/demo/report.pdf",
            auth: nil,
            hostKeyEvaluator: { _, _, _, _ in false }
        )
        if case .pdf(let doc) = pdfItem.content {
            XCTAssertEqual(doc.pageCount, 1)
        } else {
            XCTFail("Expected PDF preview")
        }

        // Preview HTML
        let htmlItem = try await RemoteFileService.preview(
            host: demoHost,
            session: demoSession.session,
            cwd: "/srv/demo",
            path: "/srv/demo/release-notes.html",
            auth: nil,
            hostKeyEvaluator: { _, _, _, _ in false }
        )
        if case .web(let data, let isSVG) = htmlItem.content {
            XCTAssertFalse(isSVG)
            XCTAssertFalse(data.isEmpty)
        } else {
            XCTFail("Expected hardened HTML web preview")
        }

        // Exit demo workspace cleans up cleanly
        appStore.exitDemoWorkspace()
        XCTAssertFalse(appStore.isDemoWorkspaceActive)
        XCTAssertTrue(appStore.sessions.isEmpty)
    }

    // MARK: - 6. Keyboard Accessory Bar Preferences & Escape Sequences

    func testAccessoryBarSequencesAndPersistence() {
        XCTAssertEqual(TerminalAccessoryKey.escape.rawBytes, [0x1B])
        XCTAssertEqual(TerminalAccessoryKey.tab.rawBytes, [0x09])
        XCTAssertEqual(TerminalAccessoryKey.altUp.rawBytes, [0x1B, 0x1B, 0x5B, 0x41])

        var prefs = KeyboardAccessoryPreferences.default
        prefs.enabledKeys = [.escape, .ctrl, .arrowUp, .paste]
        prefs.collapsed = true
        prefs.save(to: testDefaults)

        let loaded = KeyboardAccessoryPreferences.load(from: testDefaults)
        XCTAssertEqual(loaded, prefs)
    }

    // MARK: - 7. Host Validation & Edge Cases

    func testHostProfileValidationRejectsUnsafeInput() {
        let valid = IOSHostProfile(name: "Prod", address: "192.168.1.50", port: 22, user: "lyq")
        XCTAssertTrue(valid.isValid)

        let badPort = IOSHostProfile(name: "BadPort", address: "example.com", port: 70000, user: "lyq")
        XCTAssertFalse(badPort.isValid)

        let flagInjection = IOSHostProfile(name: "BadHost", address: "-oProxyCommand=evil", port: 22, user: "lyq")
        XCTAssertFalse(flagInjection.isValid)
    }

    // MARK: - 8. Interactive Demo Terminal Commands

    @MainActor
    func testDemoTerminalInteractiveCommands() {
        var output = ""
        let shell = DemoTerminalSession(sessionName: "api-deploy", kindLabel: "ZMX") { chunk in
            output += chunk
        }
        shell.start()
        XCTAssertTrue(output.contains("/srv/demo/metrics.png"))
        XCTAssertTrue(output.contains("/srv/demo/report.pdf"))

        output = ""
        shell.receiveInput(Data("pwd\r".utf8))
        XCTAssertTrue(output.contains("/srv/demo"))

        output = ""
        shell.receiveInput(Data("status\r".utf8))
        XCTAssertTrue(output.contains("relay-api v1.8.7"))

        output = ""
        shell.receiveInput(Data("cat server.swift\r".utf8))
        XCTAssertTrue(output.contains("struct DeploymentHealth"))
    }

    // MARK: - 9. RelayCore Protocol Parity in iOS Target

    func testRelayCoreProtocolParityInApp() {
        let session = RelaySession(kind: .zmx, name: "api-deploy", instance: "4210-1766400100")
        let connectCmd = RelaySSHCommands.connectCommand(for: session, allowRecreate: true, language: .english)
        XCTAssertTrue(connectCmd.contains("zmx attach 'api-deploy'"))

        let nonce = RelayRecoveryRules.makeMismatchNonce()
        let resumeCmd = RelaySSHCommands.resumeCommand(for: session, mismatchNonce: nonce, language: .english)
        XCTAssertTrue(resumeCmd.contains(nonce))
        XCTAssertTrue(RelayRecoveryRules.matchesMismatchNonce(nonce, expected: nonce))

        XCTAssertEqual(TerminalFilePath.parse("/srv/demo/server.swift:42:10"), "/srv/demo/server.swift")
        XCTAssertNil(TerminalFilePath.parse("https://example.com/file.txt"))
        XCTAssertFalse(RelayFileProtocol.safeName("bad\u{202E}name.txt"))
    }

    // MARK: - 10. Regression Tests for Verifier Findings (#61)

    func testImportedEd25519KeyFingerprintMatchesGeneratedFingerprint() throws {
        let generated = SSHKeyManager.generateEd25519KeyPair(label: "Gen")
        let (importedMeta, _) = try SSHKeyManager.inspectImportedPrivateKey(
            generated.privateKeyPEM,
            label: "Imported",
            hasPassphrase: false
        )
        XCTAssertEqual(importedMeta.fingerprint, generated.metadata.fingerprint)
        XCTAssertEqual(importedMeta.keyType, "ssh-ed25519")
    }

    func testUploadCommandUsesExactBase64ByteLengthWithoutWaitingForEOF() {
        let payload = Data("Hello Relay binary \u{0000}\u{0001}\u{00FF} payload".utf8)
        let b64 = Data(payload.base64EncodedString().utf8)
        let cmd = RemoteFileService.buildUploadCommand(
            remoteName: "upload-abc.bin",
            marker: "R_UPLOAD_abc\t",
            rawByteCount: payload.count,
            base64ByteCount: b64.count
        )
        XCTAssertTrue(cmd.contains("sys.stdin.buffer.read(min(65536,need-got))"))
        XCTAssertFalse(cmd.contains("sys.stdin.read()"))
        XCTAssertTrue(cmd.contains("\"$file\" \(b64.count)"))
        XCTAssertTrue(cmd.contains("-eq \(payload.count)"))
    }

    @MainActor
    func testTOFUConcurrentChallengesCoalesceAndQueueWithoutLeak() async {
        let store = RelayAppStore(defaults: testDefaults, startMonitoring: false)

        // Two concurrent requests for the SAME host should coalesce into 1 prompt, plus a 2nd distinct host queued behind it.
        async let firstA = store.evaluateHostKey(host: "10.0.0.10", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:fpA")
        async let firstB = store.evaluateHostKey(host: "10.0.0.10", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:fpA")
        async let secondHost = store.evaluateHostKey(host: "10.0.0.11", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:fpB")

        // Yield to let all 3 tasks reach enqueueHostKeyChallenge on MainActor.
        await Task.yield()
        await Task.yield()

        XCTAssertEqual(store.pendingHostKeyChallenge?.host, "10.0.0.10")
        store.resolveHostKeyChallenge(accept: true)

        // Next queued challenge for 10.0.0.11 should immediately appear.
        XCTAssertEqual(store.pendingHostKeyChallenge?.host, "10.0.0.11")
        store.resolveHostKeyChallenge(accept: false)

        let (resA, resB, resSecond) = await (firstA, firstB, secondHost)
        XCTAssertTrue(resA)
        XCTAssertTrue(resB)
        XCTAssertFalse(resSecond)
        XCTAssertNil(store.pendingHostKeyChallenge)
    }

    @MainActor
    func testStalePTYCloseCallbackIgnoredAfterGenerationAdvance() {
        let store = RelayAppStore(defaults: testDefaults, startMonitoring: false)
        let host = IOSHostProfile(name: "Prod", address: "10.0.0.99", port: 22, user: "root")
        store.saveHost(host)
        let session = RelaySession(kind: .zmx, name: "work", instance: "100-200")
        let instance = MobileSessionInstance(host: host, session: session)
        instance.connectionGeneration = 2
        instance.state = .connected
        store.sessions = [instance]

        // Stale generation 1 callback MUST NOT mutate generation 2 connected state.
        store.handlePTYClosed(instance: instance, generation: 1, exitCode: 255, resuming: false)
        XCTAssertEqual(instance.state, .connected)

        // Current generation 2 callback SHOULD transition state.
        store.handlePTYClosed(instance: instance, generation: 2, exitCode: 0, resuming: false)
        XCTAssertEqual(instance.state, .ended)
    }

    // MARK: - 11. Strong KeepAlive, Steady Probing, Enter-to-Reconnect & Foreground Recovery

    private final class AtomicCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = 0

        var value: Int {
            lock.withLock { storage }
        }

        @discardableResult
        func increment() -> Int {
            lock.withLock {
                storage += 1
                return storage
            }
        }
    }

    func testKeepAliveIntervalAndSteadyBackoffSchedule() {
        XCTAssertEqual(RelaySSHEngine.keepAliveIntervalSeconds, 10)
        XCTAssertEqual(SSHPTYSession.keepAliveIntervalSeconds, 10)
        XCTAssertEqual(RelayAppStore.steadyKeepAliveIntervalSeconds, 60)
        XCTAssertEqual(RelayAppStore.foregroundRecoveryDebounceSeconds, 5)

        // Fast backoff [2, 5, 15, 30, 60] followed by endless 60s steady probes
        XCTAssertEqual(RelayAppStore.nextRetryDelaySeconds(attempts: 0), 2)
        XCTAssertEqual(RelayAppStore.nextRetryDelaySeconds(attempts: 1), 5)
        XCTAssertEqual(RelayAppStore.nextRetryDelaySeconds(attempts: 2), 15)
        XCTAssertEqual(RelayAppStore.nextRetryDelaySeconds(attempts: 3), 30)
        XCTAssertEqual(RelayAppStore.nextRetryDelaySeconds(attempts: 4), 60)
        XCTAssertEqual(RelayAppStore.nextRetryDelaySeconds(attempts: 5), 60)
        XCTAssertEqual(RelayAppStore.nextRetryDelaySeconds(attempts: 99), 60)
    }

    func testAbnormalDisconnectMarkersAndNoInstanceRecoveryDetection() {
        // Persistent session without instance ID still recovers on unexpected drop (exit 255 / nil)
        XCTAssertTrue(
            RelayAppStore.isUnexpectedDisconnect(
                kind: .zmx,
                needsNegotiation: false,
                hasInstanceID: false,
                exitCode: nil,
                tail: ""
            )
        )
        XCTAssertTrue(
            RelayAppStore.isUnexpectedDisconnect(
                kind: .tmux,
                needsNegotiation: false,
                hasInstanceID: false,
                exitCode: 255,
                tail: ""
            )
        )
        // Abnormal disconnect signatures in terminal tail recover on non-zero exit codes (matching RelayCore)
        for sample in [
            "Connection to 10.0.0.1 closed by remote host.",
            "client_loop: send disconnect: Broken pipe",
            "Read from socket failed: Connection reset by peer",
            "ssh: connect to host 10.0.0.1 port 22: Operation timed out",
            "ssh: connect to host 10.0.0.1 port 22: Connection refused",
            "ssh: connect to host 10.0.0.1 port 22: No route to host",
            "ssh: connect to host 10.0.0.1 port 22: Network is unreachable",
            "kex_exchange_identification: Connection closed by remote host"
        ] {
            XCTAssertTrue(
                RelayAppStore.isUnexpectedDisconnect(
                    kind: .zmx,
                    needsNegotiation: false,
                    hasInstanceID: false,
                    exitCode: 1,
                    tail: sample
                ),
                "Expected abnormal disconnect detection for: \(sample)"
            )
        }
        // Signals 129 (SIGHUP) & 130 (SIGINT) also recover for persistent sessions
        XCTAssertTrue(
            RelayAppStore.isUnexpectedDisconnect(
                kind: .tmux,
                needsNegotiation: false,
                hasInstanceID: false,
                exitCode: 129,
                tail: ""
            )
        )
        // Clean exit 0 does NOT auto-reconnect (even if old buffer had text)
        XCTAssertFalse(
            RelayAppStore.isUnexpectedDisconnect(
                kind: .zmx,
                needsNegotiation: false,
                hasInstanceID: true,
                exitCode: 0,
                tail: "Connection to 10.0.0.1 closed by remote host."
            )
        )
        // Auth failure does NOT auto-reconnect
        XCTAssertFalse(
            RelayAppStore.isUnexpectedDisconnect(
                kind: .zmx,
                needsNegotiation: false,
                hasInstanceID: true,
                exitCode: 255,
                tail: "Permission denied (publickey)."
            )
        )
        // Plain SSH does not auto-probe
        XCTAssertFalse(
            RelayAppStore.isUnexpectedDisconnect(
                kind: .plain,
                needsNegotiation: false,
                hasInstanceID: false,
                exitCode: 255,
                tail: "Broken pipe"
            )
        )
    }

    @MainActor
    func testSteadyProbingContinuesAfterFastBackoffExhaustedUntilServerRecovers() async throws {
        let store = RelayAppStore(
            defaults: testDefaults,
            startMonitoring: false,
            retryDelays: [0, 0],
            steadyProbeIntervalSeconds: 0
        )
        let host = IOSHostProfile(name: "Prod", address: "10.0.0.50", port: 22, user: "root")
        store.saveHost(host)

        let session = RelaySession(kind: .zmx, name: "work", instance: "")
        let instance = MobileSessionInstance(host: host, session: session)
        instance.connectionGeneration = 1
        instance.state = .connected
        store.sessions = [instance]

        let probeCount = AtomicCounter()
        var attachedResuming: Bool?

        store.probeInventoryOverride = { _ in
            let attempt = probeCount.increment()
            // Fail first 3 attempts (exceeding the 2-element fast backoff -> proves steady probing continues!)
            if attempt <= 3 {
                throw RelaySSHError.commandTimedOut(5)
            }
            return RelayInventory(
                platform: "linux-x86_64",
                zmx: true,
                tmux: true,
                entries: [RelaySession(kind: .zmx, name: "work", instance: "900-1766500000")]
            )
        }
        store.startPTYOverride = { inst, _, _, resuming in
            attachedResuming = resuming
            inst.state = .connected
        }

        // Simulate unexpected drop without instance ID + Broken pipe tail
        instance.scrollbackBuffer = Data("client_loop: send disconnect: Broken pipe\n".utf8)
        store.handlePTYClosed(instance: instance, generation: 1, exitCode: nil, resuming: false)

        for _ in 0..<40 {
            if instance.state == .connected { break }
            try await Task.sleep(for: .milliseconds(25))
        }

        XCTAssertEqual(probeCount.value, 4, "Should continue probing past fast backoff exhaustion until server recovers")
        XCTAssertEqual(instance.state, .connected)
        XCTAssertEqual(instance.session.instance, "900-1766500000")
        XCTAssertEqual(attachedResuming, true)
    }

    @MainActor
    func testReconnectOnEnterInterruptsLongBackoffAndRespectsAuthBlock() async throws {
        let store = RelayAppStore(
            defaults: testDefaults,
            startMonitoring: false,
            retryDelays: [60],
            steadyProbeIntervalSeconds: 60
        )
        let host = IOSHostProfile(name: "Edge", address: "10.0.0.60", port: 22, user: "deploy")
        store.saveHost(host)

        let session = RelaySession(kind: .tmux, name: "api", instance: "123-456-$0")
        let instance = MobileSessionInstance(host: host, session: session)
        instance.connectionGeneration = 1
        instance.state = .connected
        store.sessions = [instance]

        let probeCount = AtomicCounter()
        store.probeInventoryOverride = { _ in
            probeCount.increment()
            return RelayInventory(
                platform: "linux-x86_64",
                zmx: true,
                tmux: true,
                entries: [RelaySession(kind: .tmux, name: "api", instance: "123-456-$0")]
            )
        }
        store.startPTYOverride = { inst, _, _, _ in
            inst.state = .connected
        }

        // Drop session -> starts 60s sleep
        store.handlePTYClosed(instance: instance, generation: 1, exitCode: 255, resuming: false)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(probeCount.value, 0, "Should still be sleeping on 60s backoff")

        // User taps into the session -> MUST immediately interrupt sleep, reset attempts, and attach!
        let triggered = store.reconnectOnEnter(instance.id)
        XCTAssertTrue(triggered)

        for _ in 0..<30 {
            if instance.state == .connected { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(probeCount.value, 1)
        XCTAssertEqual(instance.state, .connected)

        // Auth-blocked session MUST NOT auto-reconnect on enter
        let authSession = MobileSessionInstance(
            host: host,
            session: RelaySession(kind: .zmx, name: "locked", instance: "222-333")
        )
        authSession.state = .disconnected(reason: "Permission denied (publickey).")
        authSession.authBlocked = true
        store.sessions.append(authSession)
        XCTAssertFalse(store.reconnectOnEnter(authSession.id))
        XCTAssertEqual(probeCount.value, 1)
    }

    @MainActor
    func testForegroundRecoveryDetectsZombieAndDebouncesSameHost() async throws {
        let store = RelayAppStore(
            defaults: testDefaults,
            startMonitoring: false,
            retryDelays: [60],
            steadyProbeIntervalSeconds: 60,
            foregroundDebounceSeconds: 5
        )
        let host = IOSHostProfile(name: "Core", address: "10.0.0.70", port: 22, user: "root")
        store.saveHost(host)

        let session = RelaySession(kind: .zmx, name: "agent", instance: "777-888")
        let zombie = MobileSessionInstance(host: host, session: session)
        zombie.state = .connected
        zombie.livenessOverride = { false } // Nominally connected, underlying socket dead!
        store.sessions = [zombie]

        let probeCount = AtomicCounter()
        store.probeInventoryOverride = { _ in
            probeCount.increment()
            throw RelaySSHError.commandTimedOut(5)
        }

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        store.handleScenePhaseChange(.background, now: t0)
        store.handleScenePhaseChange(.active, now: t0.addingTimeInterval(1))

        for _ in 0..<20 {
            if probeCount.value == 1 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(probeCount.value, 1, "Zombie session should trigger immediate foreground probe")

        // Second foreground transition 2 seconds later MUST be debounced (within 5s window)
        store.handleScenePhaseChange(.background, now: t0.addingTimeInterval(2))
        store.handleScenePhaseChange(.active, now: t0.addingTimeInterval(3))
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(probeCount.value, 1, "Same-host foreground recovery must be debounced within 5s")

        // Third foreground transition 7 seconds later (outside 5s debounce) MUST trigger a fresh immediate probe
        store.handleScenePhaseChange(.background, now: t0.addingTimeInterval(6))
        store.handleScenePhaseChange(.active, now: t0.addingTimeInterval(7))
        for _ in 0..<20 {
            if probeCount.value == 2 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(probeCount.value, 2, "Foreground recovery after 5s debounce window should fire")
    }

    // MARK: - 12. Strict-Reviewer Regression Tests (#87)

    func testLoopbackSSHConnectDoesNotCrashWithNIOEventLoopAssertion() async throws {
        // Bind an ephemeral loopback TCP server that immediately sends an SSH banner and closes.
        let serverFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(serverFD, 0)
        defer { Darwin.close(serverFD) }

        var yes: Int32 = 1
        Darwin.setsockopt(serverFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(serverFD, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(bindResult, 0)
        XCTAssertEqual(Darwin.listen(serverFD, 1), 0)

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.getsockname(serverFD, sockPtr, &boundLen)
            }
        }
        let port = Int(UInt16(bigEndian: boundAddr.sin_port))
        XCTAssertGreaterThan(port, 0)

        let acceptTask = Task.detached {
            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(serverFD, sockPtr, &clientLen)
                }
            }
            if clientFD >= 0 {
                let banner = "SSH-2.0-RelayLoopbackTest\r\n"
                _ = banner.withCString { cstr in
                    Darwin.send(clientFD, cstr, strlen(cstr), 0)
                }
                Darwin.close(clientFD)
            }
        }
        defer { acceptTask.cancel() }

        let host = IOSHostProfile(name: "Loopback", address: "127.0.0.1", port: port, user: "tester", authMethod: .password)
        do {
            let client = try await RelaySSHEngine.connect(
                host: host,
                auth: .password(username: "tester", password: "secret"),
                hostKeyEvaluator: { _, _, _, _ in false }
            )
            try? await client.close()
            XCTFail("Expected handshake to fail when loopback test peer closes immediately")
        } catch {
            // Reached error path cleanly through Citadel's EventLoop channelInitializer with zero assertInEventLoop crash!
            XCTAssertNotNil(error)
        }
    }

    func testEmptyProbeInventoryThrowsTemporaryError() {
        XCTAssertThrowsError(try RelaySSHEngine.parseProbeInventory("")) { error in
            guard let sshError = error as? RelaySSHError,
                  case .emptyInventory = sshError else {
                XCTFail("Expected RelaySSHError.emptyInventory, got \(error)")
                return
            }
            XCTAssertTrue(sshError.isTemporary)
            XCTAssertFalse(RelayAppStore.isAuthOrHostKeyFailure(errorText: sshError.localizedDescription, error: sshError))
        }
    }

    @MainActor
    func testConcurrentDisconnectOnSameHostDuringInFlightProbeDoesNotLoseWakeup() async throws {
        let store = RelayAppStore(
            defaults: testDefaults,
            startMonitoring: false,
            retryDelays: [0],
            steadyProbeIntervalSeconds: 0
        )
        let host = IOSHostProfile(name: "SharedHost", address: "10.0.0.80", port: 22, user: "root")
        store.saveHost(host)

        let s1 = MobileSessionInstance(host: host, session: RelaySession(kind: .zmx, name: "s1", instance: "100-1"))
        let s2 = MobileSessionInstance(host: host, session: RelaySession(kind: .zmx, name: "s2", instance: "100-2"))
        s1.connectionGeneration = 1
        s2.connectionGeneration = 1
        s1.state = .connected
        s2.state = .connected
        store.sessions = [s1, s2]

        let probeEntered = AsyncStream<Void>.makeStream()
        let allowProbeFinish = AsyncStream<Void>.makeStream()

        store.probeInventoryOverride = { _ in
            probeEntered.continuation.yield(())
            for await _ in allowProbeFinish.stream { break }
            return RelayInventory(
                platform: "linux-x86_64",
                zmx: true,
                tmux: true,
                entries: [
                    RelaySession(kind: .zmx, name: "s1", instance: "100-1"),
                    RelaySession(kind: .zmx, name: "s2", instance: "100-2")
                ]
            )
        }
        store.startPTYOverride = { inst, _, _, _ in
            inst.state = .connected
        }

        // S1 disconnects -> starts in-flight probe
        store.handlePTYClosed(instance: s1, generation: 1, exitCode: 255, resuming: false)
        for await _ in probeEntered.stream { break }

        // While S1's probe is still in flight, S2 disconnects on the same host!
        store.handlePTYClosed(instance: s2, generation: 1, exitCode: 255, resuming: false)

        // Release probe -> BOTH S1 and S2 must recover!
        allowProbeFinish.continuation.yield(())
        allowProbeFinish.continuation.finish()

        for _ in 0..<40 {
            if s1.state == .connected && s2.state == .connected { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(s1.state, .connected)
        XCTAssertEqual(s2.state, .connected, "Concurrent disconnect S2 during S1 probe must not lose wakeup")
    }

    @MainActor
    func testForegroundLiveProbeDoesNotKillConnectingOrEndedSessionsAndClearsStaleOffline() async throws {
        let store = RelayAppStore(
            defaults: testDefaults,
            startMonitoring: false,
            retryDelays: [60],
            steadyProbeIntervalSeconds: 60,
            foregroundDebounceSeconds: 5
        )
        let host = IOSHostProfile(name: "MixedHost", address: "10.0.0.81", port: 22, user: "root")
        store.saveHost(host)

        let live = MobileSessionInstance(host: host, session: RelaySession(kind: .zmx, name: "live", instance: "10-1"))
        live.state = .connected
        live.livenessOverride = { true }

        let connecting = MobileSessionInstance(host: host, session: RelaySession(kind: .zmx, name: "booting", instance: "10-2"))
        connecting.state = .connecting
        connecting.livenessOverride = { false }

        let ended = MobileSessionInstance(host: host, session: RelaySession(kind: .zmx, name: "done", instance: "10-3"))
        ended.state = .ended
        ended.livenessOverride = { false }

        store.sessions = [live, connecting, ended]
        store.isNetworkSatisfied = false // Stale offline flag from NWPathMonitor

        let probeCount = AtomicCounter()
        store.probeInventoryOverride = { _ in
            probeCount.increment()
            return RelayInventory(
                platform: "linux-x86_64",
                zmx: true,
                entries: [RelaySession(kind: .zmx, name: "live", instance: "10-1")]
            )
        }

        store.triggerForegroundRecovery(bypassDebounce: true)
        for _ in 0..<25 {
            if probeCount.value == 1 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(40))

        XCTAssertTrue(store.isNetworkSatisfied, "Foreground recovery should clear stale offline state")
        XCTAssertEqual(probeCount.value, 1)
        XCTAssertEqual(live.state, .connected)
        XCTAssertEqual(connecting.state, .connecting, "Live-probe recheck MUST NOT kill .connecting sessions")
        XCTAssertEqual(ended.state, .ended, "Live-probe recheck MUST NOT kill .ended sessions")
    }

    @MainActor
    func testMissingRemoteSessionTransitionsToNeedsNegotiationWithoutRecreatingAndReconnectOnEnterRejectsEnded() async throws {
        let store = RelayAppStore(
            defaults: testDefaults,
            startMonitoring: false,
            retryDelays: [0],
            steadyProbeIntervalSeconds: 60
        )
        let host = IOSHostProfile(name: "StrictHost", address: "10.0.0.82", port: 22, user: "root")
        store.saveHost(host)

        // Session with empty instance whose remote job vanished
        let missing = MobileSessionInstance(host: host, session: RelaySession(kind: .zmx, name: "vanished", instance: ""))
        missing.connectionGeneration = 1
        missing.state = .connected
        store.sessions = [missing]

        let startCount = AtomicCounter()
        store.probeInventoryOverride = { _ in
            RelayInventory(platform: "linux-x86_64", zmx: true, tmux: true, entries: [])
        }
        store.startPTYOverride = { _, _, _, _ in
            startCount.increment()
        }

        store.handlePTYClosed(instance: missing, generation: 1, exitCode: 255, resuming: false)
        for _ in 0..<30 {
            if missing.needsNegotiation { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(missing.needsNegotiation, "matched == nil must transition to needsNegotiation")
        XCTAssertFalse(missing.retryPending)
        XCTAssertEqual(startCount.value, 0, "matched == nil must NEVER auto-recreate remote session")

        // Cleanly exited `.ended` session MUST NOT auto-reconnect on enter
        let endedSession = MobileSessionInstance(host: host, session: RelaySession(kind: .tmux, name: "exited", instance: "55-66-$0"))
        endedSession.state = .ended
        store.sessions.append(endedSession)
        XCTAssertFalse(store.reconnectOnEnter(endedSession.id), "reconnectOnEnter must reject cleanly .ended sessions")
        XCTAssertEqual(endedSession.state, .ended)
    }

    @MainActor
    func testNeedsNegotiationExcludedFromForegroundRecoveryAndReconnectOnEnter() async throws {
        let store = RelayAppStore(
            defaults: testDefaults,
            startMonitoring: false,
            retryDelays: [0],
            steadyProbeIntervalSeconds: 0,
            foregroundDebounceSeconds: 0
        )
        let host = IOSHostProfile(name: "NegotiateHost", address: "10.0.0.83", port: 22, user: "root")
        store.saveHost(host)

        let negotiated = MobileSessionInstance(
            host: host,
            session: RelaySession(kind: .zmx, name: "gone", instance: "300-400")
        )
        negotiated.state = .disconnected(reason: "The original session ended or was replaced. Check the server.")
        negotiated.needsNegotiation = true
        negotiated.retryPending = true // Even if previously flagged, must be cleared and excluded
        store.sessions = [negotiated]

        let probeCount = AtomicCounter()
        store.probeInventoryOverride = { _ in
            probeCount.increment()
            throw RelaySSHError.commandTimedOut(5)
        }

        // Foreground recovery MUST NOT re-enter probe loop for needsNegotiation session
        store.triggerForegroundRecovery(bypassDebounce: true)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(probeCount.value, 0, "Foreground recovery must skip needsNegotiation sessions")
        XCTAssertFalse(negotiated.retryPending)

        // reconnectOnEnter MUST NOT re-enter probe loop for needsNegotiation session
        XCTAssertFalse(store.reconnectOnEnter(negotiated.id), "reconnectOnEnter must reject needsNegotiation sessions")
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(probeCount.value, 0)
    }

    @MainActor
    func testOpenSessionClearsAuthBlockedAndReconnectsWithUpdatedHostAndSession() {
        let store = RelayAppStore(defaults: testDefaults, startMonitoring: false)
        var host = IOSHostProfile(name: "AuthHost", address: "10.0.0.84", port: 22, user: "olduser")
        store.saveHost(host)

        let oldSession = RelaySession(kind: .zmx, name: "work", instance: "111-222")
        let blocked = MobileSessionInstance(host: host, session: oldSession)
        blocked.state = .disconnected(reason: "Permission denied (publickey).")
        blocked.scrollbackBuffer = Data("Permission denied (publickey).\n".utf8)
        blocked.authBlocked = true
        store.sessions = [blocked]

        // User fixes credentials/username on host and clicks session from Servers list
        host.user = "newuser"
        store.saveHost(host)

        let freshSession = RelaySession(kind: .zmx, name: "work", instance: "111-333")
        var startedHostUser: String?
        var startedInstance: String?
        store.startPTYOverride = { inst, targetHost, _, _ in
            startedHostUser = targetHost.user
            startedInstance = inst.session.instance
            inst.state = .connected
        }

        store.openSession(host: host, session: freshSession)

        XCTAssertFalse(blocked.authBlocked, "openSession must clear authBlocked before reconnecting")
        XCTAssertEqual(blocked.hostDestination, host.destinationKey)
        XCTAssertEqual(startedHostUser, "newuser")
        XCTAssertEqual(startedInstance, "111-333")
        XCTAssertEqual(blocked.state, .connected)
        XCTAssertEqual(store.activeSessionID, blocked.id)
    }

    // MARK: - 13. Shift+Enter Newline & Thinking-Context Path Filtering

    @MainActor
    func testHardwareKeyboardShiftEnterSendsEscCarriageReturnNewline() {
        XCTAssertEqual(RelayHostTerminalView.shiftEnterBytes, [0x1B, 0x0D])
        XCTAssertTrue(
            RelayHostTerminalView.shouldSendShiftEnterNewline(
                keyCode: .keyboardReturnOrEnter,
                modifierFlags: [.shift]
            )
        )
        XCTAssertTrue(
            RelayHostTerminalView.shouldSendShiftEnterNewline(
                keyCode: .keypadEnter,
                modifierFlags: [.shift]
            )
        )
        XCTAssertFalse(
            RelayHostTerminalView.shouldSendShiftEnterNewline(
                keyCode: .keyboardReturnOrEnter,
                modifierFlags: []
            )
        )
        XCTAssertFalse(
            RelayHostTerminalView.shouldSendShiftEnterNewline(
                keyCode: .keyboardReturnOrEnter,
                modifierFlags: [.shift, .command]
            )
        )
        XCTAssertFalse(
            RelayHostTerminalView.shouldSendShiftEnterNewline(
                keyCode: .keyboardReturnOrEnter,
                modifierFlags: [.shift, .control]
            )
        )
        // Must pass through during active IME composition (markedTextRange != nil)
        XCTAssertFalse(
            RelayHostTerminalView.shouldSendShiftEnterNewline(
                keyCode: .keyboardReturnOrEnter,
                modifierFlags: [.shift],
                hasMarkedText: true
            )
        )
    }

    @MainActor
    func testScrollbackViewportRowResolutionMapsVisibleRowAndLookbackAccurately() throws {
        // Simulate 100-line scrollback buffer where lines 0..79 are scrolled off-screen
        // and lines 80..99 are visible in a 20-row viewport (scrollPosition == 1.0).
        var lines = (0..<95).map { "log line \($0)" }
        lines.append("▸ Thought for 6s")                  // line 95
        lines.append("  Checking Sources/Relay/A.swift")  // line 96
        lines.append("")                                  // line 97
        lines.append("Modified Sources/Relay/B.swift")    // line 98
        lines.append("$ echo done")                       // line 99
        let bufferText = lines.joined(separator: "\n") + "\n"

        // Tapping visible row 16 (buffer row 80 + 16 = 96) must see the thinking line & its header
        let thinkingCtx = try XCTUnwrap(
            RelayHostTerminalView.resolveBufferRowContext(
                bufferText: bufferText,
                visibleRows: 20,
                viewportRow: 16,
                scrollPosition: 1.0
            )
        )
        XCTAssertEqual(thinkingCtx.rowText, "  Checking Sources/Relay/A.swift")
        XCTAssertEqual(thinkingCtx.previousRows.last, "▸ Thought for 6s")
        XCTAssertEqual(thinkingCtx.previousRows.count, 24)
        XCTAssertNil(
            TerminalFilePath.resolve(
                link: nil,
                explicit: false,
                row: thinkingCtx.rowText,
                offset: 14,
                previousRows: thinkingCtx.previousRows
            )
        )

        // Tapping visible row 18 (buffer row 98) must resolve the normal answer path
        let normalCtx = try XCTUnwrap(
            RelayHostTerminalView.resolveBufferRowContext(
                bufferText: bufferText,
                visibleRows: 20,
                viewportRow: 18,
                scrollPosition: 1.0
            )
        )
        XCTAssertEqual(normalCtx.rowText, "Modified Sources/Relay/B.swift")
        XCTAssertEqual(
            TerminalFilePath.resolve(
                link: nil,
                explicit: false,
                row: normalCtx.rowText,
                offset: 14,
                previousRows: normalCtx.previousRows
            ),
            "Sources/Relay/B.swift"
        )

        // When scrolled to the very top (scrollPosition == 0.0), visible row 0 is line 0
        let topCtx = try XCTUnwrap(
            RelayHostTerminalView.resolveBufferRowContext(
                bufferText: bufferText,
                visibleRows: 20,
                viewportRow: 0,
                scrollPosition: 0.0
            )
        )
        XCTAssertEqual(topCtx.rowText, "log line 0")
        XCTAssertTrue(topCtx.previousRows.isEmpty)
    }

    func testThinkingContextSuppressesFilePathResolutionInApp() {
        XCTAssertTrue(
            TerminalFilePath.isThinkingContext(row: "• Thought for 12s about Sources/Relay/Console.swift")
        )
        XCTAssertNil(
            TerminalFilePath.resolve(
                link: nil,
                explicit: false,
                row: "  └ Read Sources/Relay/Console.swift",
                offset: 12
            )
        )
        XCTAssertNil(
            TerminalFilePath.resolve(
                link: nil,
                explicit: false,
                row: "  Inspecting Sources/Relay/TerminalKeys.swift",
                offset: 16,
                previousRows: ["▸ Thought for 8s", "  First checking input routing."]
            )
        )
        XCTAssertEqual(
            TerminalFilePath.resolve(
                link: nil,
                explicit: false,
                row: "Modified Sources/Relay/Console.swift",
                offset: 14,
                previousRows: ["• Thought for 5s", "  Checking Sources/Relay/Hosts.swift", ""]
            ),
            "Sources/Relay/Console.swift"
        )
    }
}
