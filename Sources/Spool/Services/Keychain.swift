import Foundation
import Security

protocol CredentialStore: Sendable {
    func read() throws -> String?
    func save(_ value: String) throws
    func clear() throws
}

struct LoginKeychain: CredentialStore {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "app.spool.mac.torbox",
         kSecAttrAccount as String: "TorBox"]
    }

    func read() throws -> String? {
        var options = query
        options[kSecReturnData as String] = true
        options[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(options as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data, let key = String(data: data, encoding: .utf8) else {
            throw SpoolError("Keychain couldn’t read the TorBox login. Unlock your login keychain and retry.")
        }
        return key
    }

    func save(_ value: String) throws {
        var fields = query
        let data = Data(value.utf8)
        fields[kSecValueData as String] = data
        fields[kSecAttrLabel as String] = "Spool – TorBox"
        fields[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        var status = SecItemAdd(fields as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw SpoolError("Couldn’t save this login to Keychain. Unlock your login keychain and try again.") }
    }

    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SpoolError("Keychain couldn’t remove this login. Unlock your keychain to disconnect.")
        }
    }
}
