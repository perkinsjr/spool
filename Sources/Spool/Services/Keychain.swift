import Foundation
import Security

protocol CredentialStore: Sendable {
    var canSave: Bool { get }
    func read() throws -> String?
    func save(_ value: String) throws
    func clear() throws
}

extension CredentialStore {
    var canSave: Bool { true }
}

/// A signed build always uses its own Data Protection Keychain group. An
/// unprovisioned build can read or remove a pre-upgrade login, never add one.
struct LoginKeychain: CredentialStore {
    let current: (any CredentialStore)?
    let legacy: any CredentialStore
    var canSave: Bool { current != nil }

    init(current: (any CredentialStore)?, legacy: any CredentialStore) {
        self.current = current
        self.legacy = legacy
    }

    init() {
        let bundle = Bundle.main.bundleIdentifier ?? "app.spool.mac"
        current = KeychainItem.accessGroup.map { KeychainItem(service: bundle + ".torbox.protected", group: $0) }
        legacy = KeychainItem(service: bundle + ".torbox", group: nil)
    }

    func read() throws -> String? {
        guard let current else { return try legacy.read() }
        if let saved = try current.read() {
            // Retry cleanup after an interrupted migration. Never use an older
            // key in place of a protected item that failed to open.
            try legacy.clear()
            return saved
        }
        guard let saved = try legacy.read() else { return nil }
        try save(saved)
        return saved
    }

    func save(_ value: String) throws {
        guard let current else {
            throw SpoolError("This build can’t save new logins. Connect for this session only.")
        }
        let previous = try current.read()
        try current.save(value)
        do {
            guard try current.read() == value else {
                throw SpoolError("Keychain couldn’t verify the new login. Your previous login was kept.")
            }
            try legacy.clear()
        } catch {
            // A failed opt-in must not strand a newly saved key when the app
            // still thinks this is a session-only login.
            do {
                if let previous { try current.save(previous) }
                else { try current.clear() }
            } catch {
                throw SpoolError("Keychain couldn’t undo a login change. A saved copy may remain. Unlock your Mac and try disconnecting again.")
            }
            throw error
        }
    }

    func clear() throws {
        // Remove the older copy first so a failed disconnect cannot restore it.
        try legacy.clear()
        try current?.clear()
    }
}

struct KeychainItem: CredentialStore {
    let service: String
    let group: String?
    var account = "TorBox"

    static var lockPreference: KeychainItem? {
        guard let group = accessGroup, let bundle = Bundle.main.bundleIdentifier else { return nil }
        return KeychainItem(service: bundle + ".launch-lock", group: group, account: "App lock")
    }
    var canSave: Bool { group != nil }

    static var accessGroup: String? {
        guard let task = SecTaskCreateFromSelf(nil), let bundle = Bundle.main.bundleIdentifier,
              let identifier = SecTaskCopyValueForEntitlement(task, "com.apple.application-identifier" as CFString, nil) as? String,
              identifier.hasSuffix("." + bundle),
              let groups = SecTaskCopyValueForEntitlement(task, "keychain-access-groups" as CFString, nil) as? [String],
              groups.contains(identifier) else { return nil }
        return identifier
    }

    private var query: [String: Any] {
        var fields: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: group != nil
        ]
        if let group {
            fields[kSecAttrAccessGroup as String] = group
            fields[kSecAttrSynchronizable as String] = false
        }
        return fields
    }

    func read() throws -> String? {
        var options = query
        options[kSecReturnData as String] = true
        options[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(options as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            throw SpoolError("Keychain couldn’t open the TorBox login. Unlock your Mac and try again.")
        }
        return key
    }

    func save(_ value: String) throws {
        guard canSave else { throw SpoolError("Data Protection Keychain is unavailable in this build.") }
        let updates: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecAttrLabel as String: "Spool – " + account
        ]
        let fields = query.merging(updates) { _, new in new }
        var status = SecItemAdd(fields as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query as CFDictionary, updates as CFDictionary)
        }
        guard status == errSecSuccess else {
            throw SpoolError("Couldn’t protect this login in Keychain. Unlock your Mac or connect for this session only.")
        }
    }

    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SpoolError("Keychain couldn’t remove this login. Unlock your keychain and try again.")
        }
    }
}
