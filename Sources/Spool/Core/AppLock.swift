import Foundation
import LocalAuthentication
import Observation

/// The launch preference is independent of Library.json so library recovery
/// never silently turns off the lock. It contains no credentials or media data.
@Observable @MainActor final class AppLock {
    typealias Verify = @MainActor (String) async throws -> Bool
    private let marker: URL
    private let verify: Verify
    private let protectedPreference: (any CredentialStore)?
    private(set) var enabled = true
    private(set) var locked = true
    private(set) var verifying = false
    private(set) var problem: String?

    init(directory: URL, protectedPreference: (any CredentialStore)? = nil, verify: @escaping Verify = AppLock.authenticate) {
        marker = directory.appendingPathComponent("AppLock")
        self.verify = verify
        self.protectedPreference = protectedPreference
        let required = requiresUnlock()
        enabled = required
        locked = required
    }

    // A provisioned build also keeps this preference in its own Keychain
    // group. Clearing application files alone cannot disable the lock.
    private func requiresUnlock() -> Bool {
        var required = true
        do { _ = try FileManager.default.attributesOfItem(atPath: marker.path) }
        catch CocoaError.fileReadNoSuchFile { required = false }
        catch { /* Treat an inaccessible preference as locked. */ }
        if required { return true }
        do { return try protectedPreference?.read() != nil }
        catch { return true }
    }

    func unlock() async -> Bool {
        guard locked else { return true }
        guard await confirm("unlock Spool") else { return false }
        locked = false
        return true
    }

    func setEnabled(_ value: Bool) async {
        guard !locked, enabled != value,
              await confirm(value ? "require authentication when you open Spool" : "turn off the Spool app lock") else { return }
        do {
            if value {
                try FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                      attributes: [.posixPermissions: 0o700])
                try protectedPreference?.save("1")
                try Data("1".utf8).write(to: marker, options: .atomic)
            } else {
                try protectedPreference?.clear()
                do { try FileManager.default.removeItem(at: marker) }
                catch CocoaError.fileNoSuchFile { /* Already absent. */ }
            }
            enabled = value
        } catch {
            enabled = requiresUnlock()
            problem = "Couldn’t save all lock settings. Check access to Keychain and your application data folder."
        }
    }

    private func confirm(_ reason: String) async -> Bool {
        guard !verifying else { return false }
        verifying = true
        problem = nil
        defer { verifying = false }
        do {
            if try await verify(reason), !Task.isCancelled { return true }
            problem = "Authentication was cancelled. Try again when you’re ready."
        } catch {
            problem = "Couldn’t verify your identity. Check Touch ID or your Mac password and try again."
        }
        return false
    }

    private static func authenticate(_ reason: String) async throws -> Bool {
        let context = LAContext()
        defer { context.invalidate() }
        let policy = LAPolicy.deviceOwnerAuthentication
        guard context.canEvaluatePolicy(policy, error: nil) else { throw SpoolError("Mac authentication is unavailable.") }
        do { return try await context.evaluatePolicy(policy, localizedReason: reason) }
        catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) { return false }
    }
}
