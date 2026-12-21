import Foundation
import Security
import Darwin

final class AskPassBroker: @unchecked Sendable {
    enum Action: String, Codable { case confirm, password }
    private struct Request: Codable {
        let action: Action
        let token: String
        let secretID: String
    }
    private struct Grant {
        let secretID: String
        let interactive: Bool
        let expiresAt: TimeInterval
        var remaining: Int
    }

    static let shared = AskPassBroker()
    static let confirmReadTimeout: TimeInterval = 3
    static let passwordReadTimeout: TimeInterval = 60
    static let sendTimeout: TimeInterval = 3
    private static let maxGrants = 256
    private static let maxRequestBytes = 4096
    private static let maxResponseBytes = 65536
    private static let tokenByteCount = 32
    private static let cleanupOnce: Void = {
        atexit { AskPassBroker.shared.stop() }
    }()

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "dev.lyq.relay.askpass.broker", qos: .userInitiated)
    private let workerQueue = DispatchQueue(label: "dev.lyq.relay.askpass.worker", qos: .userInitiated, attributes: .concurrent)
    private let baseDirectory: URL?
    private let peerValidator: (Int32) -> Bool
    private let secretProvider: (String) -> Data?
    private let clock: () -> TimeInterval

    private var grants = [String: Grant]()
    private var directoryURL: URL?
    private var socketPath: String?
    private var listenFD: Int32 = -1
    private var source: DispatchSourceRead?

    init(directory: URL? = nil,
         peerValidator: ((Int32) -> Bool)? = nil,
         secretProvider: @escaping (String) -> Data? = { LoginStore.password($0) },
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.baseDirectory = directory
        self.peerValidator = peerValidator ?? Self.defaultPeerValidator
        self.secretProvider = secretProvider
        self.clock = clock
    }

    deinit { stop() }

    static func defaultReadTimeout(for action: Action) -> TimeInterval {
        switch action {
        case .confirm: return confirmReadTimeout
        case .password: return passwordReadTimeout
        }
    }

    private static func makeTimeval(_ seconds: TimeInterval) -> timeval {
        let clamped = max(0.05, seconds)
        let whole = Int(clamped)
        let micros = __darwin_suseconds_t(((clamped - Double(whole)) * 1_000_000).rounded())
        if micros >= 1_000_000 {
            return timeval(tv_sec: whole + 1, tv_usec: 0)
        }
        return timeval(tv_sec: whole, tv_usec: whole == 0 && micros == 0 ? 1000 : micros)
    }

    private static func randomHex(bytes count: Int) -> String? {
        var data = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &data) == errSecSuccess else { return nil }
        return data.map { String(format: "%02x", $0) }.joined()
    }

    private static func makePrivateDirectory(under base: URL?) -> URL? {
        let candidates: [URL]
        if let base {
            candidates = [base]
        } else {
            candidates = [FileManager.default.temporaryDirectory, URL(fileURLWithPath: "/tmp", isDirectory: true)]
        }
        for root in candidates {
            for _ in 0..<8 {
                guard let suffix = randomHex(bytes: 6) else { return nil }
                let dir = root.appendingPathComponent("ra-" + suffix, isDirectory: true)
                let sock = dir.appendingPathComponent("s", isDirectory: false)
                guard sock.path.utf8.count < 100 else { break }
                if mkdir(dir.path, 0o700) == 0 {
                    _ = chmod(dir.path, 0o700)
                    var st = stat()
                    if lstat(dir.path, &st) == 0,
                       (st.st_mode & S_IFMT) == S_IFDIR,
                       st.st_uid == geteuid(),
                       (st.st_mode & 0o777) == 0o700 {
                        return dir
                    }
                    _ = rmdir(dir.path)
                    return nil
                }
                if errno != EEXIST { break }
            }
        }
        return nil
    }

    private static func makeSockAddr(_ path: String) -> (sockaddr_un, socklen_t)? {
        let utf8 = Array(path.utf8)
        var addr = sockaddr_un()
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard !utf8.isEmpty, utf8.count < maxLen else { return nil }
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in utf8.enumerated() { buf[i] = b }
            buf[utf8.count] = 0
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.offset(of: \.sun_path)! + utf8.count + 1)
        addr.sun_len = UInt8(len)
        return (addr, len)
    }

    private func startLocked() -> String? {
        if let socketPath, listenFD >= 0 { return socketPath }
        guard let dir = Self.makePrivateDirectory(under: baseDirectory) else { return nil }
        let path = dir.appendingPathComponent("s", isDirectory: false).path
        guard let (addr, len) = Self.makeSockAddr(path) else {
            _ = rmdir(dir.path)
            return nil
        }
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            _ = rmdir(dir.path)
            return nil
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 { _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK) }

        var bindAddr = addr
        let bound = withUnsafePointer(to: &bindAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, len) }
        }
        guard bound == 0, chmod(path, 0o600) == 0, Darwin.listen(fd, 16) == 0 else {
            close(fd)
            _ = unlink(path)
            _ = rmdir(dir.path)
            return nil
        }

        let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        reader.setEventHandler { [weak self] in self?.acceptPending() }
        reader.setCancelHandler {
            close(fd)
        }
        self.directoryURL = dir
        self.socketPath = path
        self.listenFD = fd
        self.source = reader
        if self === Self.shared { _ = Self.cleanupOnce }
        reader.resume()
        return path
    }

    func stop() {
        let state: (source: DispatchSourceRead?, socketPath: String?, dirPath: String?) = lock.withLock {
            let captured = (source, socketPath, directoryURL?.path)
            source = nil
            listenFD = -1
            socketPath = nil
            directoryURL = nil
            grants.removeAll()
            return captured
        }
        if let socketPath = state.socketPath { _ = unlink(socketPath) }
        if let dirPath = state.dirPath { _ = rmdir(dirPath) }
        state.source?.cancel()
    }

    func issue(secretID: String, interactive: Bool, ttl: TimeInterval? = nil, maxUses: Int = 1) -> (socketPath: String, token: String)? {
        guard UUID(uuidString: secretID) != nil, maxUses > 0,
              let token = Self.randomHex(bytes: Self.tokenByteCount) else { return nil }
        return lock.withLock {
            guard let path = startLocked() else { return nil }
            let now = clock()
            grants = grants.filter { $0.value.expiresAt > now && $0.value.remaining > 0 }
            while grants.count >= Self.maxGrants {
                if let oldest = grants.min(by: { $0.value.expiresAt < $1.value.expiresAt })?.key {
                    grants.removeValue(forKey: oldest)
                } else { break }
            }
            let lifetime = ttl ?? (interactive ? 180 : 90)
            grants[token] = Grant(secretID: secretID, interactive: interactive, expiresAt: now + lifetime, remaining: maxUses)
            return (path, token)
        }
    }

    private func acceptPending() {
        while true {
            let fd: Int32 = lock.withLock { listenFD }
            guard fd >= 0 else { return }
            let client = Darwin.accept(fd, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                return
            }
            _ = fcntl(client, F_SETFD, FD_CLOEXEC)
            _ = fcntl(client, F_SETNOSIGPIPE, 1)
            let flags = fcntl(client, F_GETFL)
            if flags >= 0 { _ = fcntl(client, F_SETFL, flags & ~O_NONBLOCK) }
            var tv = timeval(tv_sec: 2, tv_usec: 0)
            _ = setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            _ = setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            workerQueue.async { [weak self] in
                guard let self else { close(client); return }
                self.handle(client)
            }
        }
    }

    private func handle(_ client: Int32) {
        defer { close(client) }
        guard peerValidator(client) else { return }
        guard let raw = Self.readLine(from: client, limit: Self.maxRequestBytes),
              let req = try? JSONDecoder().decode(Request.self, from: raw),
              req.token.count == Self.tokenByteCount * 2,
              UUID(uuidString: req.secretID) != nil else { return }

        let authorizedSecretID: String? = lock.withLock {
            let now = clock()
            guard var grant = grants[req.token] else { return nil }
            guard grant.expiresAt > now, grant.remaining > 0, grant.secretID == req.secretID else {
                grants.removeValue(forKey: req.token)
                return nil
            }
            switch req.action {
            case .confirm:
                guard grant.interactive else { return nil }
                return grant.secretID
            case .password:
                grant.remaining -= 1
                if grant.remaining <= 0 { grants.removeValue(forKey: req.token) }
                else { grants[req.token] = grant }
                return grant.secretID
            }
        }
        guard let secretID = authorizedSecretID else { return }

        switch req.action {
        case .confirm:
            _ = Self.writeAll(Data("OK\n".utf8), to: client)
        case .password:
            guard let secret = secretProvider(secretID), !secret.isEmpty else { return }
            var packet = Data([0x01])
            packet.append(secret)
            _ = Self.writeAll(packet, to: client)
        }
    }

    private static func defaultPeerValidator(_ clientFD: Int32) -> Bool {
        var euid: uid_t = 0, egid: gid_t = 0
        guard getpeereid(clientFD, &euid, &egid) == 0, euid == geteuid() else { return false }
        var peerPID: pid_t = 0
        var len = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(clientFD, SOL_LOCAL, LOCAL_PEERPID, &peerPID, &len) == 0,
              len == socklen_t(MemoryLayout<pid_t>.size), peerPID > 1 else { return false }
        return LoginStore.verifyAskPassPeer(peerPID, expectedRootPID: getpid())
    }

    private static func readLine(from fd: Int32, limit: Int) -> Data? {
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 512)
        while data.count <= limit {
            let n = Darwin.read(fd, &buf, min(buf.count, limit - data.count + 1))
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 { break }
            data.append(contentsOf: buf[..<n])
            if let nl = data.firstIndex(of: 10) {
                return Data(data[..<nl])
            }
        }
        return nil
    }

    private static func writeAll(_ data: Data, to fd: Int32) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return true }
            var sent = 0
            while sent < raw.count {
                let n = Darwin.write(fd, base.advanced(by: sent), raw.count - sent)
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if n == 0 { return false }
                sent += n
            }
            return true
        }
    }

    static func request(action: Action,
                        socketPath: String,
                        token: String,
                        secretID: String,
                        readTimeout: TimeInterval? = nil) -> Data? {
        guard !socketPath.isEmpty, token.count == tokenByteCount * 2, UUID(uuidString: secretID) != nil else { return nil }
        var st = stat()
        guard lstat(socketPath, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFSOCK,
              st.st_uid == geteuid(),
              let (addr, len) = makeSockAddr(socketPath),
              var payload = try? JSONEncoder().encode(Request(action: action, token: token, secretID: secretID)) else { return nil }
        payload.append(10)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        var rcvTV = makeTimeval(readTimeout ?? defaultReadTimeout(for: action))
        var sndTV = makeTimeval(sendTimeout)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &rcvTV, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &sndTV, socklen_t(MemoryLayout<timeval>.size))

        var connectAddr = addr
        let connected = withUnsafePointer(to: &connectAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, len) }
        }
        guard connected == 0, writeAll(payload, to: fd) else { return nil }
        _ = Darwin.shutdown(fd, SHUT_WR)

        var response = Data()
        var buf = [UInt8](repeating: 0, count: 1024)
        while response.count <= maxResponseBytes {
            let n = Darwin.read(fd, &buf, buf.count)
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 { break }
            response.append(contentsOf: buf[..<n])
        }
        guard response.count <= maxResponseBytes else { return nil }
        switch action {
        case .confirm:
            return response == Data("OK\n".utf8) ? Data() : nil
        case .password:
            guard response.first == 0x01, response.count > 1 else { return nil }
            return Data(response.dropFirst())
        }
    }
}
