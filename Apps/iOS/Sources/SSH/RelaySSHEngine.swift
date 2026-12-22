import Citadel
import Crypto
import Foundation
import NIO
import NIOCore
import NIOSSH
import RelayCore

struct HostKeyChallenge: Identifiable, Sendable {
    let id = UUID()
    let host: String
    let port: Int
    let keyType: String
    let fingerprint: String
    let expectedFingerprint: String? // non-nil means MISMATCH (potential MITM!)

    var isMismatch: Bool { expectedFingerprint != nil }
}

enum RelaySSHError: LocalizedError {
    case missingCredentials(String)
    case invalidPrivateKey(String)
    case hostKeyRejected
    case hostKeyMismatch(expected: String, actual: String)
    case commandFailed(exitCode: Int, stderr: String)
    case commandTimedOut(Int)
    case connectionClosed
    case invalidHost

    var errorDescription: String? {
        switch self {
        case .missingCredentials(let msg): return msg
        case .invalidPrivateKey(let msg): return msg
        case .hostKeyRejected: return "Host key fingerprint was not trusted."
        case .hostKeyMismatch(let expected, let actual):
            return "Host key changed! Expected \(expected), got \(actual). Connection blocked."
        case .commandFailed(let code, let stderr):
            return stderr.isEmpty ? "Remote command failed (exit \(code))." : stderr
        case .commandTimedOut(let seconds):
            return "Remote command timed out after \(seconds)s."
        case .connectionClosed: return "SSH connection closed."
        case .invalidHost: return "Invalid host address or port."
        }
    }
}

enum ResolvedSSHAuth: Sendable {
    case password(username: String, password: String)
    case privateKey(username: String, pem: String, passphrase: String?)
}

/// Active interactive PTY channel backed by Citadel with strictly FIFO-ordered writes.
final class SSHPTYSession: @unchecked Sendable {
    let id = UUID()
    private let client: SSHClient
    private let lock = NSLock()
    private var writer: TTYStdinWriter?
    private var sendContinuation: AsyncStream<Data>.Continuation?
    private var readerTask: Task<Void, Never>?
    private var senderTask: Task<Void, Never>?
    private var keepAliveTask: Task<Void, Never>?
    private var closed = false

    var isConnectionAlive: Bool {
        lock.withLock { !closed } && client.isConnected
    }

    init(client: SSHClient) {
        self.client = client
    }

    func start(
        cols: Int,
        rows: Int,
        initialCommand: String?,
        onData: @escaping @Sendable (Data) -> Void,
        onClose: @escaping @Sendable (Int?) -> Void
    ) {
        let request = SSHChannelRequestEvent.PseudoTerminalRequest(
            wantReply: true,
            term: "xterm-256color",
            terminalCharacterWidth: max(20, cols),
            terminalRowHeight: max(8, rows),
            terminalPixelWidth: 0,
            terminalPixelHeight: 0,
            terminalModes: SSHTerminalModes([:])
        )

        let (sendStream, continuation) = AsyncStream<Data>.makeStream()
        lock.withLock { self.sendContinuation = continuation }

        readerTask = Task { [weak self] in
            guard let self else { return }
            var exitCode: Int?
            do {
                try await self.client.withPTY(request) { inbound, outbound in
                    self.lock.withLock { self.writer = outbound }

                    // Single serial consumer guarantees strict FIFO ordering of keystrokes & pasted bytes.
                    let writerTask = Task {
                        for await chunk in sendStream {
                            guard !Task.isCancelled else { break }
                            var buffer = ByteBufferAllocator().buffer(capacity: chunk.count)
                            buffer.writeBytes(chunk)
                            try? await outbound.write(buffer)
                        }
                    }
                    self.lock.withLock { self.senderTask = writerTask }
                    defer { writerTask.cancel() }

                    if let initialCommand, !initialCommand.isEmpty {
                        // Execute Relay's connect/resume script inside the login shell so PATH/profile apply.
                        let bootstrap = " \(initialCommand)\n"
                        try await outbound.write(ByteBuffer(string: bootstrap))
                    }
                    for try await event in inbound {
                        if Task.isCancelled { break }
                        switch event {
                        case .stdout(let buffer), .stderr(let buffer):
                            if let bytes = buffer.getBytes(at: buffer.readerIndex, length: buffer.readableBytes), !bytes.isEmpty {
                                onData(Data(bytes))
                            }
                        }
                    }
                }
                exitCode = 0
            } catch let failed as SSHClient.CommandFailed {
                exitCode = failed.exitCode
            } catch {
                exitCode = nil
            }
            let wasExplicitlyClosed = self.lock.withLock { () -> Bool in
                let alreadyClosed = self.closed
                self.writer = nil
                self.closed = true
                self.sendContinuation?.finish()
                self.sendContinuation = nil
                return alreadyClosed
            }
            self.senderTask?.cancel()
            self.keepAliveTask?.cancel()
            try? await self.client.close()
            if !wasExplicitlyClosed {
                onClose(exitCode)
            }
        }

        // Periodic SSH connection health ping so stale mobile NAT connections are detected quickly.
        keepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard let self else { break }
                if !self.client.isConnected {
                    self.close()
                    break
                }
            }
        }
    }

    func send(_ data: Data) {
        guard !data.isEmpty else { return }
        let cont = lock.withLock { closed ? nil : sendContinuation }
        cont?.yield(data)
    }

    func resize(cols: Int, rows: Int) {
        let currentWriter = lock.withLock { writer }
        guard let currentWriter else { return }
        let safeCols = max(20, cols)
        let safeRows = max(8, rows)
        Task {
            try? await currentWriter.changeSize(cols: safeCols, rows: safeRows, pixelWidth: 0, pixelHeight: 0)
        }
    }

    func close() {
        let shouldClose = lock.withLock { () -> Bool in
            if closed { return false }
            closed = true
            writer = nil
            sendContinuation?.finish()
            sendContinuation = nil
            return true
        }
        guard shouldClose else { return }
        readerTask?.cancel()
        senderTask?.cancel()
        keepAliveTask?.cancel()
        Task {
            try? await client.close()
        }
    }
}

/// Custom NIOSSH server authentication delegate implementing strict TOFU verification.
final class TOFUHostKeyDelegate: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let host: String
    let port: Int
    let evaluator: @Sendable (String, Int, String, String) async -> Bool

    init(
        host: String,
        port: Int,
        evaluator: @escaping @Sendable (String, Int, String, String) async -> Bool
    ) {
        self.host = host
        self.port = port
        self.evaluator = evaluator
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let openSSHLine = String(openSSHPublicKey: hostKey)
        let parts = openSSHLine.split(separator: " ", maxSplits: 2)
        let keyType = parts.first.map(String.init) ?? "unknown"
        let keyBlob: Data
        if parts.count > 1, let decoded = Data(base64Encoded: String(parts[1])) {
            keyBlob = decoded
        } else {
            keyBlob = Data(openSSHLine.utf8)
        }
        let fingerprint = SSHKeyManager.sha256Fingerprint(of: keyBlob)
        let host = self.host
        let port = self.port
        let evaluator = self.evaluator

        Task {
            let trusted = await evaluator(host, port, keyType, fingerprint)
            if trusted {
                validationCompletePromise.succeed(())
            } else {
                validationCompletePromise.fail(RelaySSHError.hostKeyRejected)
            }
        }
    }
}

/// Pure Swift in-process SSH engine backed by Citadel (swift-nio-ssh).
enum RelaySSHEngine {
    static func buildAuthentication(_ auth: ResolvedSSHAuth) throws -> SSHAuthenticationMethod {
        switch auth {
        case .password(let username, let password):
            return .passwordBased(username: username, password: password)

        case .privateKey(let username, let pem, let passphrase):
            let trimmed = pem.trimmingCharacters(in: .whitespacesAndNewlines)
            let decryptionKey = passphrase.flatMap { $0.isEmpty ? nil : Data($0.utf8) }

            // 1. OpenSSH private key format (Ed25519 / RSA / ECDSA)
            if trimmed.contains("BEGIN OPENSSH PRIVATE KEY") {
                if let ed25519 = try? Curve25519.Signing.PrivateKey(sshEd25519: trimmed, decryptionKey: decryptionKey) {
                    return .ed25519(username: username, privateKey: ed25519)
                }
                if let rsa = try? Insecure.RSA.PrivateKey(sshRsa: trimmed, decryptionKey: decryptionKey) {
                    return .rsa(username: username, privateKey: rsa)
                }
            }

            // 2. PEM ECDSA keys (P-256, P-384, P-521) via CryptoKit PEMRepresentation
            if let p256 = try? P256.Signing.PrivateKey(pemRepresentation: trimmed) {
                return .p256(username: username, privateKey: p256)
            }
            if let p384 = try? P384.Signing.PrivateKey(pemRepresentation: trimmed) {
                return .p384(username: username, privateKey: p384)
            }
            if let p521 = try? P521.Signing.PrivateKey(pemRepresentation: trimmed) {
                return .p521(username: username, privateKey: p521)
            }

            throw RelaySSHError.invalidPrivateKey(
                "Could not parse private key. Ensure it is an OpenSSH Ed25519/RSA key or PEM ECDSA key, and check any passphrase."
            )
        }
    }

    static func connect(
        host: IOSHostProfile,
        auth: ResolvedSSHAuth,
        hostKeyEvaluator: @escaping @Sendable (String, Int, String, String) async -> Bool
    ) async throws -> SSHClient {
        guard host.isValid else { throw RelaySSHError.invalidHost }
        let method = try buildAuthentication(auth)
        let delegate = TOFUHostKeyDelegate(host: host.address, port: host.port, evaluator: hostKeyEvaluator)
        var settings = SSHClientSettings(
            host: host.address,
            port: host.port,
            authenticationMethod: { method },
            hostKeyValidator: .custom(delegate)
        )
        settings.algorithms = .all
        settings.connectTimeout = .seconds(12)
        return try await SSHClient.connect(to: settings)
    }

    /// Runs a non-interactive exec command with optional binary stdin payload (8-bit safe) and strict timeout.
    static func execute(
        host: IOSHostProfile,
        auth: ResolvedSSHAuth,
        command: String,
        stdin: Data? = nil,
        maxOutputBytes: Int = 34 * 1024 * 1024,
        timeoutSeconds: Int = 60,
        hostKeyEvaluator: @escaping @Sendable (String, Int, String, String) async -> Bool
    ) async throws -> Data {
        let client = try await connect(host: host, auth: auth, hostKeyEvaluator: hostKeyEvaluator)
        let timeoutTask = Task {
            try? await Task.sleep(for: .seconds(max(1, timeoutSeconds)))
            guard !Task.isCancelled else { return }
            try? await client.close()
        }
        defer {
            timeoutTask.cancel()
            Task { try? await client.close() }
        }

        do {
            if let stdin {
                var collected = Data()
                try await client.withExec(command) { inbound, outbound in
                    // Stream exact-length stdin payload in 64KB chunks; remote reader exits once all bytes arrive.
                    let chunkSize = 65_536
                    var offset = 0
                    while offset < stdin.count {
                        try Task.checkCancellation()
                        let end = min(offset + chunkSize, stdin.count)
                        var buf = ByteBufferAllocator().buffer(capacity: end - offset)
                        buf.writeBytes(stdin[offset..<end])
                        try await outbound.write(buf)
                        offset = end
                    }
                    for try await event in inbound {
                        try Task.checkCancellation()
                        if case .stdout(let buffer) = event,
                           let bytes = buffer.getBytes(at: buffer.readerIndex, length: buffer.readableBytes) {
                            if collected.count + bytes.count > maxOutputBytes {
                                throw CitadelError.commandOutputTooLarge
                            }
                            collected.append(contentsOf: bytes)
                        }
                    }
                }
                return collected
            } else {
                let buffer = try await client.executeCommand(command, maxResponseSize: maxOutputBytes, mergeStreams: false)
                if let bytes = buffer.getBytes(at: buffer.readerIndex, length: buffer.readableBytes) {
                    return Data(bytes)
                }
                return Data()
            }
        } catch {
            if !timeoutTask.isCancelled && !client.isConnected {
                throw RelaySSHError.commandTimedOut(timeoutSeconds)
            }
            throw error
        }
    }

    static func probeInventory(
        host: IOSHostProfile,
        auth: ResolvedSSHAuth,
        hostKeyEvaluator: @escaping @Sendable (String, Int, String, String) async -> Bool
    ) async throws -> RelayInventory {
        let data = try await execute(
            host: host,
            auth: auth,
            command: RelaySSHCommands.probeCommand,
            maxOutputBytes: RelaySSHCommands.maxOutputBytes,
            hostKeyEvaluator: hostKeyEvaluator
        )
        let raw = String(decoding: data, as: UTF8.self)
        return RelayInventory(raw)
    }

    static func openPTY(
        host: IOSHostProfile,
        auth: ResolvedSSHAuth,
        cols: Int,
        rows: Int,
        initialCommand: String?,
        hostKeyEvaluator: @escaping @Sendable (String, Int, String, String) async -> Bool,
        onData: @escaping @Sendable (Data) -> Void,
        onClose: @escaping @Sendable (Int?) -> Void
    ) async throws -> SSHPTYSession {
        let client = try await connect(host: host, auth: auth, hostKeyEvaluator: hostKeyEvaluator)
        let pty = SSHPTYSession(client: client)
        pty.start(cols: cols, rows: rows, initialCommand: initialCommand, onData: onData, onClose: onClose)
        return pty
    }
}
