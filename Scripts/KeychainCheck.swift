import Foundation
import Security

/// Exercise the real Keychain APIs under the app's signature. All queries use
/// random service IDs. Never construct the production TorBox or lock item here.
@main enum KeychainCheck {
    static func check(_ success: Bool, _ message: String) throws {
        if !success { throw SpoolError(message) }
    }

    @MainActor static func main() async throws {
        guard let group = KeychainItem.accessGroup, CommandLine.arguments.count == 2 else {
            throw SpoolError("Run this check using the signed development test script.")
        }
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let name = "app.spool.mac.test.\(UUID())"
        let current = KeychainItem(service: name + ".protected", group: group)
        let legacy = KeychainItem(service: name + ".legacy", group: nil)
        let preference = KeychainItem(service: name + ".lock", group: group, account: "Test lock")
        let login = LoginKeychain(current: current, legacy: legacy)
        defer { try? current.clear(); try? legacy.clear(); try? preference.clear() }

        let first = UUID().uuidString, next = UUID().uuidString
        let fields: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: legacy.service,
            kSecAttrAccount as String: legacy.account, kSecUseDataProtectionKeychain as String: false,
            kSecValueData as String: Data(first.utf8)
        ]
        try check(SecItemAdd(fields as CFDictionary, nil) == errSecSuccess, "Couldn’t create the test item.")
        try check(try login.read() == first && legacy.read() == nil && current.read() == first, "Migration failed.")
        try login.save(next)
        try check(try login.read() == next, "Updating the protected item failed.")

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: current.service,
            kSecAttrAccount as String: current.account, kSecAttrAccessGroup as String: group,
            kSecUseDataProtectionKeychain as String: true, kSecAttrSynchronizable as String: false,
            kSecReturnAttributes as String: true
        ]
        var result: CFTypeRef?
        try check(SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, "Incorrect group or sync settings.")
        let attributes = result as? [String: Any]
        try check(attributes?[kSecAttrAccessible as String] as? String == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String,
                  "Incorrect item accessibility.")

        let setup = AppLock(directory: root, protectedPreference: preference, verify: { _ in true })
        await setup.setEnabled(true)
        try FileManager.default.removeItem(at: root.appendingPathComponent("AppLock"))
        let locked = AppLock(directory: root, protectedPreference: preference, verify: { _ in false })
        try check(locked.locked, "Missing lock preference.")
        try check(await !locked.unlock(), "Unexpected unlock.")
        await setup.setEnabled(false)
        try login.clear()
        try check(try login.read() == nil && preference.read() == nil, "Test item cleanup failed.")
        print("PASS  Keychain migration, update, access group, device-only storage, sync exclusion, launch lock and removal")
    }
}
