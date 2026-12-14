import Foundation
import Testing
@testable import Spool

final class MemoryKey: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    func save(_ new: String) { lock.withLock { value = new } }
    func clear() { lock.withLock { value = nil } }
    func read() -> String? { lock.withLock { value } }
}

private actor FixtureCloud: CloudService {
    private var items = [CloudItem]()
    private(set) var links = [RemoteFileID]()
    private var unauthorized = false
    func rejectCredentials(_ reject: Bool) { unauthorized = reject }
    func startDevice() throws -> DeviceGrant { throw SpoolError("No browser sign-in in this test.") }
    func redeemDevice(_ grant: DeviceGrant) -> String? { nil }
    func account(_ key: String) -> Account { Account(id: key.hasSuffix("2") ? 202 : 101, email: nil) }
    func add(_ source: SourceInput, key: String, cachedOnly: Bool) -> CloudID {
        let id = CloudID(kind: { if case .direct = source { return .web }; return .torrent }(), number: 50)
        if !items.contains(where: { $0.id == id }) {
            items.append(CloudItem(id: id, name: "Pending", progress: 0.4, state: "downloading"))
        }
        return id
    }
    func page(_ kind: CloudKind, offset: Int, limit: Int, key: String) throws -> [CloudItem] {
        if unauthorized { throw BoxError(code: "BAD_TOKEN", status: 401) }
        return Array(items.filter { $0.id.kind == kind }.dropFirst(offset).prefix(limit))
    }
    func setItems(_ items: [CloudItem]) { self.items = items }
    func item(_ id: CloudID, key: String) throws -> CloudItem {
        guard let item = items.first(where: { $0.id == id }) else { throw BoxError(code: "ITEM_NOT_FOUND", status: 404) }
        return item
    }
    func cached(_ hashes: [String], key: String) -> Set<String> { Set(hashes.prefix(1)) }
    func link(_ file: RemoteFileID, key: String) -> URL {
        links.append(file)
        return URL(string: "https://cdn.example/files/\(file.file)?signature=short-lived-\(links.count)")!
    }
    func finish(_ kind: CloudKind, files: [CloudFile]) {
        let id = CloudID(kind: kind, number: 50)
        items.removeAll { $0.id == id }
        items.append(CloudItem(id: id, name: "Ready", progress: 1, state: "uploading", available: true, files: files))
    }
}

private actor TestReceiver: FileDownloading {
    func checkTorBoxFile(_ url: URL, expectedSize: Int64) async throws {}
    var delay: Duration
    var fail: Bool
    var active = 0
    var maximum = 0
    init(delay: Duration = .milliseconds(10), fail: Bool = false) { self.delay = delay; self.fail = fail }
    func fetch(_ url: URL, transfer: Transfer, progress: @escaping @Sendable (TransferProgress) -> Void) async throws -> URL {
        active += 1
        maximum = max(maximum, active)
        defer { active -= 1 }
        try await Task.sleep(for: delay)
        if fail { fail = false; throw URLError(.networkConnectionLost) }
        let dest = transfer.folder.appendingPathComponent(transfer.filename)
        try Data("fixture".utf8).write(to: dest)
        return dest
    }
}

@MainActor private struct TestLibrary {
    let folder: URL
    let cloud = FixtureCloud()
    let memory = MemoryKey()
    let receiver: TestReceiver
    let model: AppModel
    let episode = Episode(season: 1, number: 2, name: "Second")
    let files = [CloudFile(id: 0, name: "Test.S01E01.mkv", size: 7),
                 CloudFile(id: 1, name: "Test.S01E02.mkv", size: 7)]
    var magnet: Release { Release(input: .magnet("magnet:?xt=urn:btih:" + String(repeating: "d", count: 40)), name: "Film") }

    init(delay: Duration = .milliseconds(10), fail: Bool = false) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Spool-Flow-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        receiver = TestReceiver(delay: delay, fail: fail)
        model = AppModel(service: cloud, credentials: memory, fileDownload: receiver, store: LibraryStore(directory: folder))
        model.state.folder = folder
    }
    func clean() {
        model.disconnect()
        try? FileManager.default.removeItem(at: folder)
    }
    func waitFor(_ condition: () -> Bool) async throws {
        let start = Date()
        while !condition() {
            guard -start.timeIntervalSinceNow < 4 else { throw SpoolError("Timed out waiting for queue") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
    func refresh() async throws {
        try await waitFor { !model.refreshing }
        await model.refreshCloud()
        try await waitFor { !model.refreshing }
    }
}

@MainActor @Suite struct FlowTests {
    @Test func terminalItemsStopAutomaticDownloads() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        try await model.connect("fixture-credential")
        try await model.submit(Submission(release: test.magnet, selection: Selection()), automatic: true)
        try await test.refresh()
        #expect(model.needsPolling)
        let id = try #require(model.pending.first?.item)
        await test.cloud.setItems([])
        try await test.refresh()
        #expect(model.pending.first?.automatic == true)
        #expect(model.cloud.first?.stopped == false)
        model.state.pending[0].submitted = Date(timeIntervalSinceNow: -100)
        try await test.refresh()
        #expect(model.cloud.first?.stopped == true)
        #expect(!model.needsPolling)
        #expect(model.activeCount == 0)
        #expect(model.pending.first?.automatic == false)
        for item in [CloudItem(id: id, name: "Expired", state: "expired"),
                     CloudItem(id: id, name: "Failed", state: "error"),
                     CloudItem(id: id, name: "Unavailable", available: true, files: test.files, airlocked: true)] {
            model.state.pending[0].automatic = true
            await test.cloud.setItems([item])
            try await test.refresh()
            #expect(!model.needsPolling)
            #expect(!item.ready)
            #expect(model.activeCount == 0)
            #expect(model.transfers.isEmpty)
        }
        #expect(await test.cloud.links.isEmpty)
    }

    @Test func expiredKeyRequiresSameAccountToResume() async throws {
        let test = try TestLibrary(delay: .milliseconds(250))
        defer { test.clean() }
        let model = test.model
        try await model.connect("fixture-account-1")
        await test.cloud.finish(.web, files: [test.files[0]])
        try await test.refresh()
        let item = try #require(model.cloud.first)
        model.saveFiles(item.files, from: item)
        try await test.waitFor { model.running.count == 1 }
        await test.cloud.rejectCredentials(true)
        try await test.refresh()
        try await test.waitFor { model.running.isEmpty }
        #expect(model.profile == nil)
        #expect(model.connectionIssue?.contains("Reconnect") == true)
        #expect(model.cloud.isEmpty)
        #expect(model.state.transfers.first?.phase == .queued)
        #expect(model.transfers.isEmpty)
        await test.cloud.rejectCredentials(false)
        try await model.connect("fixture-account-2")
        #expect(model.transfers.isEmpty)
        model.disconnect()
        try await model.connect("fixture-account-1")
        try await test.waitFor { model.state.movies.count == 1 }
        #expect(model.state.movies.first?.origin?.user == 101)
    }

    @Test func targetedEpisodeAutomaticSaveAndRelaunch() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        try await model.connect("fixture-credential")
        let choice = Selection(title: Title.spotlight[1], episode: test.episode)
        try await model.submit(Submission(release: test.magnet, selection: choice), automatic: true)
        try await test.refresh()
        #expect(model.pending.count == 1)
        #expect(model.state.movies.isEmpty)
        await test.cloud.finish(.torrent, files: test.files)
        try await test.refresh()
        try await test.waitFor { model.state.movies.count == 1 }
        let movie = try #require(model.state.movies.first)
        #expect(movie.origin?.file == 1)
        #expect(movie.title.contains("S01E02"))
        #expect(movie.path.lastPathComponent == "Test.S01E02.mkv")
        #expect(model.pending.isEmpty)
        #expect(model.transfers.isEmpty)
        model.remember(movie.id, position: 88, duration: 2400, finished: false)
        model.toggleWatchlist(Title.spotlight[1])
        let serialized = try String(contentsOf: model.store.file, encoding: .utf8)
        for secret in ["fixture-credential","short-lived","cdn.example","magnet:?"] { #expect(!serialized.contains(secret)) }
        let next = AppModel(service: test.cloud, credentials: test.memory, fileDownload: test.receiver, store: model.store)
        await next.start()
        #expect(next.profile?.id == 101)
        #expect(next.state.movies.first?.position == 88)
        #expect(next.watching(Title.spotlight[1]))
        next.disconnect()
        #expect(test.memory.read() == nil)
        #expect(next.profile == nil)
        #expect(FileManager.default.fileExists(atPath: movie.path.path))
        next.removeMovie(movie)
        #expect(FileManager.default.fileExists(atPath: movie.path.path))
    }

    @Test func ambiguousPackRequiresSelectionAndCapsConcurrency() async throws {
        let test = try TestLibrary(delay: .milliseconds(85))
        defer { test.clean() }
        let model = test.model
        try await model.connect("fixture-credential")
        try await model.submit(Submission(release: test.magnet, selection: Selection()), automatic: true)
        var files = test.files + [CloudFile(id: 2, name: "Test.S01E03.mkv", size: 7)]
        files += [CloudFile(id: 3, name: "blocked.mp4", size: 7, infected: true), CloudFile(id: 4, name: "script.app", size: 7)]
        await test.cloud.finish(.torrent, files: files)
        try await test.refresh()
        #expect(model.transfers.isEmpty)
        #expect(model.pending.first?.automatic == false)
        let item = try #require(model.cloud.first)
        model.saveFiles(files, from: item)
        model.saveFiles(files, from: item)
        #expect(model.transfers.count == 3)
        try await test.waitFor { model.state.movies.count == 3 }
        #expect(await test.receiver.maximum == 2)
        #expect(await test.cloud.links.count == 3)
        #expect(model.pending.isEmpty)
    }

    @Test func webRetryRenewsLink() async throws {
        let test = try TestLibrary(fail: true)
        defer { test.clean() }
        let model = test.model
        try await model.connect("fixture-credential")
        let source = Release(input: .direct(URL(string: "https://source.example/film.mp4?ref=private-query")!), name: "Web film")
        try await model.submit(Submission(release: source, selection: Selection()), automatic: true)
        await test.cloud.finish(.web, files: [CloudFile(id: 5, name: "Film.mp4", size: 7)])
        try await test.refresh()
        try await test.waitFor { model.transfers.first?.phase == .failed }
        let entry = try #require(model.transfers.first)
        #expect(entry.origin?.item.kind == .web)
        let serialized = try String(contentsOf: model.store.file, encoding: .utf8)
        #expect(!serialized.contains("private-query"))
        model.resume(entry.id)
        try await test.waitFor { model.state.movies.count == 1 }
        #expect(await test.cloud.links.count == 2)
    }

    @Test func disconnectAndAccountIsolation() async throws {
        let test = try TestLibrary(delay: .seconds(8))
        defer { test.clean() }
        let model = test.model
        try await model.connect("fixture-account-1")
        await test.cloud.finish(.web, files: [test.files[0]])
        try await test.refresh()
        let item = try #require(model.cloud.first)
        model.saveFiles(item.files, from: item)
        try await test.waitFor { model.running.count == 1 }
        let job = try #require(model.transfers.first)
        model.disconnect()
        try await test.waitFor { model.running.isEmpty }
        #expect(model.transfers.isEmpty)
        #expect(model.state.transfers.first?.phase == .paused)
        try await model.connect("fixture-account-2")
        #expect(model.transfers.isEmpty)
        #expect(model.activeCount == 0)
        model.disconnect()
        try await model.connect("fixture-account-1")
        #expect(model.transfers.first?.id == job.id)
        model.resume(job.id)
        model.pause(job.id)
        model.resume(job.id)
        model.cancel(job)
        try await test.waitFor { model.running.isEmpty }
        #expect(model.state.transfers.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: job.temporary.path))
    }

    @Test func interruptedTransferBecomesQueued() throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let origin = RemoteFileID(user: 41, item: CloudID(kind: .web, number: 1), file: 0)
        var task = Transfer(origin: origin, filename: "a.mkv", expectedSize: 100, folder: test.folder, selection: Selection())
        task.phase = .downloading
        test.model.state.transfers = [task]
        test.model.save()
        let saved = try test.model.store.load()
        #expect(saved.transfers.first?.phase == .queued)
        #expect(saved.transfers.first?.temporary == task.temporary)
    }
}
