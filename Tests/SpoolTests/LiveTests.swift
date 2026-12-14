import CryptoKit
import Foundation
import Testing
@testable import Spool

/// Network checks never read Keychain, approve a login, or submit a TorBox download.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPOOL_LIVE"] == "1"))
struct LiveTests {
    /// Uses TorBox's public test media, never a user's cloud files or Keychain.
    /// This opt-in check transfers about 150 MiB, including the second half again.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SPOOL_CDN"] == "1"))
    func torBoxPublicCDNTransfer() async throws {
        struct TestMedia: Decodable {
            struct Server: Decodable { let url: String; let closest: Bool? }
            let data: [Server]
        }
        let endpoint = URL(string: "https://api.torbox.app/v1/api/speedtest?test_length=short")!
        let list = try await HTTP.resource(endpoint)
        let servers = try JSONDecoder().decode(TestMedia.self, from: list).data
        let accepted = servers.compactMap { try? TorBoxFileLink.resolve($0.url) }
        #expect(accepted.count == servers.count)
        let server = try #require(servers.first(where: { $0.closest == true }) ?? servers.first)
        let url = try TorBoxFileLink.resolve(server.url)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Spool-CDN-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let receiver = FileDownload()
        let size: Int64 = 100 * 1024 * 1024
        try await receiver.checkTorBoxFile(url, expectedSize: size)
        let origin = RemoteFileID(user: 0, item: CloudID(kind: .torrent, number: 0), file: 0)
        let transfer = Transfer(origin: origin, filename: "PublicCDNTest.mp4", expectedSize: size,
                                folder: folder, selection: Selection())
        let first = try await receiver.fetch(url, transfer: transfer) { _ in }
        let data = try Data(contentsOf: first)
        #expect(data.count == size)
        try data.prefix(data.count / 2).write(to: transfer.temporary)
        let second = try await receiver.fetch(url, transfer: transfer) { _ in }
        let resumed = try Data(contentsOf: second)
        #expect(SHA256.hash(data: data) == SHA256.hash(data: resumed))
        print("TorBox public CDN: \(accepted.count) servers, \(data.count) bytes checked, half-file resume verified.")
    }

    @Test func deviceSignInStartsAndWaits() async throws {
        let api = TorBox()
        let grant = try await api.startDevice()
        #expect(grant.url?.host == "torbox.app")
        #expect(grant.expiresIn > 0)
        #expect(grant.code.count == 6)
        try await Task.sleep(for: .seconds(max(2, min(20, grant.interval))))
        let unapproved = try await api.redeemDevice(grant)
        #expect(unapproved == nil)
    }

    @Test func freshFileAndResumedFileMatch() async throws {
        let receiver = FileDownload()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Spool-DownloadTest-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = URL(string: "https://media.w3.org/2010/05/bunny/trailer.mp4")!
        let task = Transfer(publicSource: url, filename: "trailer.mp4", expectedSize: 0, folder: folder, selection: Selection())
        let first = try await receiver.fetch(url, transfer: task) { _ in }
        let data = try Data(contentsOf: first)
        #expect(data.count == 11_053_871)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(hash == "b2ded9ae5a20fa36ca8cec49ef923bffb5e1a51d9e8c1f8336273d2fa9d35ff0")
        try data.prefix(5_121_500).write(to: task.temporary)
        let other = try await receiver.fetch(url, transfer: task) { _ in }
        #expect(try Data(contentsOf: other) == data)
        #expect(other != first)
    }
}
