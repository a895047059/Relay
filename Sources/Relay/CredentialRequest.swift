import Foundation
import Security

// Both endpoints require a specific signer and code identifier. The keychain
// reader is a separate executable so its code hash survives main app updates.
struct CredentialRequest:Codable {
    enum Action:String,Codable {case insert,read,erase}
    let action:Action
    let account:String
    var label:String?
    var secret:Data?
    static let service="dev.lyq.relay.ssh.login"
    static let helperID="dev.lyq.relay.ssh.keychain"
    static let appID="dev.lyq.relay.ssh"
    static func requirement(_ identifier:String)->SecRequirement? {
        let rule="identifier \""+identifier+"\" and certificate root = H\"ee64def5003f036087e5fa2b8dcc8f549b74161c\""
        var requirement:SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString,[],&requirement)==errSecSuccess else {return nil}
        return requirement
    }
    func perform()->Data? {
        let bare=account.hasPrefix("unlock-") ? String(account.dropFirst(7)):account
        guard UUID(uuidString:bare) != nil else {return nil}
        var query:[String:Any]=[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:Self.service,
                                kSecAttrAccount as String:account,kSecAttrSynchronizable as String:false]
        switch action {
        case .insert:
            guard let secret,!secret.isEmpty,let label else {return nil}
            query[kSecValueData as String]=secret
            query[kSecAttrLabel as String]=label
            return SecItemAdd(query as CFDictionary,nil)==errSecSuccess ? Data():nil
        case .erase:
            let status=SecItemDelete(query as CFDictionary)
            return status==errSecSuccess || status==errSecItemNotFound ? Data():nil
        case .read:
            query[kSecReturnData as String]=true
            query[kSecMatchLimit as String]=kSecMatchLimitOne
            var value:CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary,&value)==errSecSuccess else {return nil}
            return value as? Data
        }
    }
}
