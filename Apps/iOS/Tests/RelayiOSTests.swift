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
}
