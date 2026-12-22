import Foundation
import LocalAuthentication
import Security

enum KeychainVaultError: LocalizedError {
    case unexpectedStatus(OSStatus)
    case encodingFailed
    case authenticationFailed(String)

    var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return message
            }
            return "Keychain error (\(status))"
        case .encodingFailed:
            return "Could not encode secret value."
        case .authenticationFailed(let reason):
            return reason
        }
    }
}

/// Stores SSH passwords, private keys, and passphrases strictly in the device-local iOS Keychain
/// (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, never synced to iCloud).
struct KeychainVault: Sendable {
    static let defaultService = "com.lyq.relay.credentials"
    let service: String

    init(service: String = KeychainVault.defaultService) {
        self.service = service
    }

    func saveSecret(_ value: String, account: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw KeychainVaultError.encodingFailed
        }
        try saveData(data, account: account)
    }

    func saveData(_ data: Data, account: String) throws {
        // Delete existing item first so accessibility attributes are always fresh.
        try? deleteSecret(account: account)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainVaultError.unexpectedStatus(status)
        }
    }

    func loadSecret(account: String, requireBiometrics: Bool = false, prompt: String? = nil) async throws -> String? {
        guard let data = try await loadData(account: account, requireBiometrics: requireBiometrics, prompt: prompt) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    func loadData(account: String, requireBiometrics: Bool = false, prompt: String? = nil) async throws -> Data? {
        if requireBiometrics {
            try await authenticateWithBiometrics(reason: prompt ?? "Authenticate to unlock saved SSH credentials.")
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainVaultError.unexpectedStatus(status)
        }
        return item as? Data
    }

    func hasSecret(account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: false,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    func deleteSecret(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainVaultError.unexpectedStatus(status)
        }
    }

    func authenticateWithBiometrics(reason: String) async throws {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // Simulator or device without passcode set: allow fallback rather than deadlocking the user.
            return
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, authError in
                if success {
                    continuation.resume()
                } else {
                    let message = authError?.localizedDescription ?? "Biometric authentication failed."
                    continuation.resume(throwing: KeychainVaultError.authenticationFailed(message))
                }
            }
        }
    }
}
