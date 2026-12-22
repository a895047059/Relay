import CryptoKit
import Foundation

struct StoredSSHKey: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var label: String
    var keyType: String
    var fingerprint: String
    var publicKey: String?
    var createdAt: Date
    var hasPassphrase: Bool

    var keychainAccount: String { "ssh-key.\(id)" }
    var passphraseAccount: String { "ssh-key-pass.\(id)" }
}

enum SSHKeyError: LocalizedError {
    case invalidPrivateKey
    case unsupportedFormat

    var errorDescription: String? {
        switch self {
        case .invalidPrivateKey:
            return "The provided text does not look like a valid SSH private key."
        case .unsupportedFormat:
            return "Unsupported SSH key format. Use OpenSSH Ed25519, ECDSA, or RSA PEM keys."
        }
    }
}

/// Generates native Ed25519 OpenSSH key pairs and validates imported OpenSSH/PEM private keys.
enum SSHKeyManager {
    struct GeneratedKeyPair: Sendable {
        let metadata: StoredSSHKey
        let privateKeyPEM: String
        let publicKeyOpenSSH: String
    }

    /// Generates a new Ed25519 key pair encoded in standard OpenSSH private key PEM and `authorized_keys` public key format.
    static func generateEd25519KeyPair(label: String, comment: String = "relay-ios") -> GeneratedKeyPair {
        let privateKey = Curve25519.Signing.PrivateKey()
        let rawPrivate = privateKey.rawRepresentation // 32 bytes seed
        let rawPublic = privateKey.publicKey.rawRepresentation // 32 bytes pub

        let publicBlob = buildEd25519PublicKeyBlob(rawPublic: rawPublic)
        let publicKeyOpenSSH = "ssh-ed25519 \(publicBlob.base64EncodedString()) \(comment)"
        let fingerprint = sha256Fingerprint(of: publicBlob)
        let privatePEM = buildOpenSSHEd25519PrivateKeyPEM(
            rawSeed: rawPrivate,
            rawPublic: rawPublic,
            publicBlob: publicBlob,
            comment: comment
        )

        let metadata = StoredSSHKey(
            id: UUID().uuidString.lowercased(),
            label: label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Relay Ed25519" : label.trimmingCharacters(in: .whitespacesAndNewlines),
            keyType: "ssh-ed25519",
            fingerprint: fingerprint,
            publicKey: publicKeyOpenSSH,
            createdAt: Date(),
            hasPassphrase: false
        )
        return GeneratedKeyPair(metadata: metadata, privateKeyPEM: privatePEM, publicKeyOpenSSH: publicKeyOpenSSH)
    }

    /// Validates an imported PEM/OpenSSH private key string and infers key type and fingerprint.
    static func inspectImportedPrivateKey(_ rawText: String, label: String, hasPassphrase: Bool) throws -> (StoredSSHKey, String) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("BEGIN ") && trimmed.contains("PRIVATE KEY") && trimmed.contains("END ") else {
            throw SSHKeyError.invalidPrivateKey
        }
        let keyType: String
        if trimmed.contains("BEGIN OPENSSH PRIVATE KEY") {
            keyType = detectOpenSSHKeyType(trimmed) ?? "openssh"
        } else if trimmed.contains("BEGIN EC PRIVATE KEY") {
            keyType = "ecdsa"
        } else if trimmed.contains("BEGIN RSA PRIVATE KEY") {
            keyType = "ssh-rsa"
        } else if trimmed.contains("BEGIN PRIVATE KEY") {
            keyType = "pkcs8"
        } else {
            throw SSHKeyError.unsupportedFormat
        }

        let extractedPublicBlob = extractOpenSSHPublicKeyBlob(from: trimmed)
        let fingerprint: String
        if let extractedPublicBlob {
            fingerprint = sha256Fingerprint(of: extractedPublicBlob)
        } else {
            let digest = SHA256.hash(data: Data(trimmed.utf8))
            fingerprint = "SHA256:" + Data(digest).base64EncodedString().replacingOccurrences(of: "=", with: "")
        }
        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let metadata = StoredSSHKey(
            id: UUID().uuidString.lowercased(),
            label: cleanLabel.isEmpty ? "Imported Key (\(keyType))" : cleanLabel,
            keyType: keyType,
            fingerprint: fingerprint,
            publicKey: extractOpenSSHPublicKeyLine(from: trimmed),
            createdAt: Date(),
            hasPassphrase: hasPassphrase
        )
        return (metadata, trimmed + "\n")
    }

    static func sha256Fingerprint(of publicKeyBlob: Data) -> String {
        let digest = SHA256.hash(data: publicKeyBlob)
        return "SHA256:" + Data(digest).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }

    // MARK: - OpenSSH Binary Encoding Helpers

    private static func sshString(_ bytes: Data) -> Data {
        var out = Data()
        var len = UInt32(bytes.count).bigEndian
        out.append(Data(bytes: &len, count: 4))
        out.append(bytes)
        return out
    }

    private static func sshString(_ text: String) -> Data {
        sshString(Data(text.utf8))
    }

    private static func sshUInt32(_ value: UInt32) -> Data {
        var be = value.bigEndian
        return Data(bytes: &be, count: 4)
    }

    private static func buildEd25519PublicKeyBlob(rawPublic: Data) -> Data {
        var blob = Data()
        blob.append(sshString("ssh-ed25519"))
        blob.append(sshString(rawPublic))
        return blob
    }

    private static func buildOpenSSHEd25519PrivateKeyPEM(
        rawSeed: Data,
        rawPublic: Data,
        publicBlob: Data,
        comment: String
    ) -> String {
        var privateSection = Data()
        let checkInt = UInt32.random(in: 0...UInt32.max)
        privateSection.append(sshUInt32(checkInt))
        privateSection.append(sshUInt32(checkInt))
        privateSection.append(sshString("ssh-ed25519"))
        privateSection.append(sshString(rawPublic))
        var combinedKey = Data()
        combinedKey.append(rawSeed)
        combinedKey.append(rawPublic)
        privateSection.append(sshString(combinedKey))
        privateSection.append(sshString(comment))

        // Standard OpenSSH 8-byte block padding: 1, 2, 3, ...
        let blockSize = 8
        var pad: UInt8 = 1
        while privateSection.count % blockSize != 0 {
            privateSection.append(pad)
            pad &+= 1
        }

        var container = Data("openssh-key-v1\0".utf8)
        container.append(sshString("none")) // ciphername
        container.append(sshString("none")) // kdfname
        container.append(sshString(Data())) // kdfoptions
        container.append(sshUInt32(1))      // number of keys
        container.append(sshString(publicBlob))
        container.append(sshString(privateSection))

        let base64 = container.base64EncodedString()
        var lines: [String] = ["-----BEGIN OPENSSH PRIVATE KEY-----"]
        var index = base64.startIndex
        while index < base64.endIndex {
            let next = base64.index(index, offsetBy: 70, limitedBy: base64.endIndex) ?? base64.endIndex
            lines.append(String(base64[index..<next]))
            index = next
        }
        lines.append("-----END OPENSSH PRIVATE KEY-----")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func detectOpenSSHKeyType(_ pem: String) -> String? {
        guard let decoded = decodePEMBody(pem) else { return nil }
        if decoded.range(of: Data("ssh-ed25519".utf8)) != nil { return "ssh-ed25519" }
        if decoded.range(of: Data("ecdsa-sha2-nistp256".utf8)) != nil { return "ecdsa-sha2-nistp256" }
        if decoded.range(of: Data("ecdsa-sha2-nistp384".utf8)) != nil { return "ecdsa-sha2-nistp384" }
        if decoded.range(of: Data("ecdsa-sha2-nistp521".utf8)) != nil { return "ecdsa-sha2-nistp521" }
        if decoded.range(of: Data("ssh-rsa".utf8)) != nil { return "ssh-rsa" }
        return nil
    }

    private static func extractOpenSSHPublicKeyBlob(from pem: String) -> Data? {
        guard let data = decodePEMBody(pem) else { return nil }
        let magic = Data("openssh-key-v1\0".utf8)
        guard data.starts(with: magic) else { return nil }
        var cursor = magic.count

        func readString() -> Data? {
            guard cursor + 4 <= data.count else { return nil }
            let length = data[cursor..<(cursor + 4)].reduce(0) { ($0 << 8) | Int($1) }
            cursor += 4
            guard length >= 0, cursor + length <= data.count else { return nil }
            let slice = data[cursor..<(cursor + length)]
            cursor += length
            return Data(slice)
        }

        guard readString() != nil, readString() != nil, readString() != nil else { return nil }
        guard cursor + 4 <= data.count else { return nil }
        let keyCount = data[cursor..<(cursor + 4)].reduce(0) { ($0 << 8) | Int($1) }
        cursor += 4
        guard keyCount >= 1 else { return nil }
        return readString()
    }

    private static func extractOpenSSHPublicKeyLine(from pem: String) -> String? {
        guard let pubBlob = extractOpenSSHPublicKeyBlob(from: pem), pubBlob.count >= 4 else { return nil }
        let typeLen = pubBlob[0..<4].reduce(0) { ($0 << 8) | Int($1) }
        guard typeLen > 0, 4 + typeLen <= pubBlob.count,
              let keyType = String(data: pubBlob[4..<(4 + typeLen)], encoding: .utf8) else {
            return nil
        }
        return "\(keyType) \(pubBlob.base64EncodedString())"
    }

    private static func decodePEMBody(_ pem: String) -> Data? {
        let body = pem
            .components(separatedBy: .newlines)
            .filter { !$0.hasPrefix("-----") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined()
        return Data(base64Encoded: body)
    }
}
