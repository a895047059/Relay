import Foundation

struct KnownHostEntry: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(host.lowercased()):\(port)" }
    let host: String
    let port: Int
    let keyType: String
    let fingerprint: String
    let firstSeenAt: Date
    var lastVerifiedAt: Date
}

enum HostKeyVerificationResult: Sendable, Equatable {
    case trusted
    case unknown(host: String, port: Int, keyType: String, fingerprint: String)
    case mismatch(host: String, port: Int, keyType: String, expected: String, actual: String)
}

/// Strict Trust-On-First-Use (TOFU) host key fingerprint store.
/// First connection prompts the user to verify and trust; subsequent key changes are hard-blocked
/// until the user explicitly removes or resets the stored fingerprint.
@MainActor
@Observable
final class KnownHostStore {
    private static let storageKey = "relay.ios.knownHosts.v1"
    private let defaults: UserDefaults
    private(set) var entries: [KnownHostEntry] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    func verify(host: String, port: Int, keyType: String, fingerprint: String) -> HostKeyVerificationResult {
        let normalizedID = "\(host.lowercased()):\(port)"
        if let index = entries.firstIndex(where: { $0.id == normalizedID }) {
            let existing = entries[index]
            if existing.fingerprint == fingerprint && existing.keyType == keyType {
                entries[index].lastVerifiedAt = Date()
                save()
                return .trusted
            }
            return .mismatch(
                host: host,
                port: port,
                keyType: keyType,
                expected: existing.fingerprint,
                actual: fingerprint
            )
        }
        return .unknown(host: host, port: port, keyType: keyType, fingerprint: fingerprint)
    }

    func trust(host: String, port: Int, keyType: String, fingerprint: String) {
        let normalizedID = "\(host.lowercased()):\(port)"
        let now = Date()
        entries.removeAll { $0.id == normalizedID }
        entries.append(
            KnownHostEntry(
                host: host,
                port: port,
                keyType: keyType,
                fingerprint: fingerprint,
                firstSeenAt: now,
                lastVerifiedAt: now
            )
        )
        entries.sort { $0.id < $1.id }
        save()
    }

    func remove(id: String) {
        entries.removeAll { $0.id == id }
        save()
    }

    func removeAll() {
        entries.removeAll()
        save()
    }

    private func load() {
        guard let data = defaults.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([KnownHostEntry].self, from: data) else {
            return
        }
        entries = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
