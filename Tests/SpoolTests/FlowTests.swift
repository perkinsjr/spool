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
    private(set) var deletions = [CloudID]()
    private var deletionError: BoxError?
    private var lookupDelay: Duration = .zero
    func configureDeletion(error: BoxError? = nil, lookupDelay: Duration = .zero) {
        deletionError = error
        self.lookupDelay = lookupDelay
    }
    func delete(_ id: CloudID, key: String) throws {
        deletions.append(id)
        if let deletionError { throw deletionError }
        items.removeAll { $0.id == id }
    }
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
    func item(_ id: CloudID, key: String) async throws -> CloudItem {
        if lookupDelay > .zero { try await Task.sleep(for: lookupDelay) }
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
    func prepareCleanup(_ files: [CloudFile]? = nil) async throws -> CloudItem {
        await cloud.finish(.torrent, files: files ?? self.files)
        try await model.connect("account-1", remember: false)
        try await waitFor { !model.cloud.isEmpty && !model.refreshing }
        model.autoDeleteFromTorBox = true
        return try #require(model.cloud.first)
    }
}

@MainActor @Suite struct FlowTests {
    @Test func sortOrdersPersistIndependentlyAndLeaveWatchlistIntact() throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        #expect(model.sortOrder(for: .library) == .recent)
        #expect(model.sortOrder(for: .search) == .relevance)
        model.state.watchlist = Title.spotlight
        model.setSortOrder(.title, for: .watchlist)
        model.setSortOrder(.newest, for: .movies)
        model.setSortOrder(.size, for: .movies)
        model.setSortOrder(.reverseTitle, for: .library)
        let reopened = AppModel(credentials: MemoryKey(), store: model.store)
        #expect(reopened.sortOrder(for: .movies) == .newest)
        #expect(reopened.sortOrder(for: .shows) == .popular)
        #expect(reopened.sortOrder(for: .watchlist) == .title)
        #expect(reopened.sortOrder(for: .library) == .reverseTitle)
        #expect(reopened.state.watchlist == Title.spotlight)
    }

    @Test func trashRemovesOnlyTheConfirmedEpisodeAndItsQueueEntry() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        let item = try await test.prepareCleanup(test.files)
        model.autoDeleteFromTorBox = false
        model.saveFiles(item.files, from: item)
        try await test.waitFor { model.running.isEmpty && model.state.movies.count == 2 }
        let first = model.state.movies[0], second = model.state.movies[1]
        let subtitle = first.path.deletingPathExtension().appendingPathExtension("srt")
        try Data("subtitle".utf8).write(to: subtitle)
        model.addToQueue(first)
        model.addToQueue(second)
        model.remember(first.id, position: 14, duration: 50, finished: false)
        let target = LibraryRemoval(first)
        #expect(target.canTrash)
        let bin = test.folder.appendingPathComponent("in-trash")
        model.removeFromLibrary(target, trash: true) { try FileManager.default.moveItem(at: $0, to: bin) }
        let saved = try model.store.load()
        #expect(saved.movies == [second] && saved.playQueue == [second.id])
        #expect(!first.isReadable && second.isReadable)
        #expect(try Data(contentsOf: subtitle) == Data("subtitle".utf8))
        #expect(try Data(contentsOf: bin) == Data("fixture".utf8))
        #expect(await test.cloud.deletions.isEmpty)
        #expect(model.cloud == [item])
        model.removeFromLibrary(LibraryRemoval(second))
        #expect(second.isReadable && model.queuedMovies.isEmpty)
        #expect(try model.store.load().movies.isEmpty)
    }

    @Test func failedOrStaleTrashPreservesFileProgressAndQueue() throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        let path = test.folder.appendingPathComponent("video.mp4")
        try Data("original".utf8).write(to: path)
        model.importMovies([path])
        let movie = try #require(model.state.movies.first)
        model.remember(movie.id, position: 25, duration: 200, finished: false)
        model.addToQueue(movie)
        let target = LibraryRemoval(movie)
        #expect(target.canTrash)
        model.removeFromLibrary(target, trash: true) { _ in throw CocoaError(.fileWriteNoPermission) }
        #expect(model.alert?.contains("Trash") == true)
        #expect(model.queuedMovies.first?.position == 25 && movie.isReadable)
        try Data("replaced".utf8).write(to: path, options: .atomic)
        model.removeFromLibrary(target, trash: true) { _ in Issue.record("A replacement reached Trash") }
        #expect(model.alert?.contains("changed") == true)
        #expect(try Data(contentsOf: path) == Data("replaced".utf8))
        let saved = try model.store.load()
        #expect(saved.playQueue == [movie.id] && saved.movies.first?.position == 25)
        try FileManager.default.removeItem(at: path)
        #expect(LocalVideoFile(movie) == nil)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        #expect(LocalVideoFile(movie) == nil)
        try FileManager.default.removeItem(at: path)
        try FileManager.default.createSymbolicLink(at: path, withDestinationURL: model.store.file)
        #expect(LocalVideoFile(movie) == nil)
        model.removeFromLibrary(LibraryRemoval(movie))
        #expect(try model.store.load().movies.isEmpty)
        #expect(FileManager.default.fileExists(atPath: path.path))
    }

    @Test func failedLibrarySavePreventsTrash() throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        let path = test.folder.appendingPathComponent("video.mp4")
        try Data("original".utf8).write(to: path)
        model.importMovies([path])
        let movie = try #require(model.state.movies.first)
        let target = LibraryRemoval(movie)
        #expect(target.canTrash)
        try FileManager.default.removeItem(at: model.store.file)
        try FileManager.default.createDirectory(at: model.store.file, withIntermediateDirectories: false)
        model.removeFromLibrary(target, trash: true) { _ in Issue.record("Unwritable library allowed trash") }
        model.removeFromLibrary(LibraryRemoval(movie))
        #expect(model.state.movies == [movie] && movie.isReadable)
        #expect(model.alert?.contains("Couldn’t save") == true)
    }

    @Test func cleanupOptInAndConfirmationsBelongToTheAccount() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        let item = try await test.prepareCleanup()
        let oldSession = model.generation
        #expect(try model.store.load().autoDeleteUsers == [101])
        model.disconnect()
        try await model.connect("account-2", remember: false)
        try await test.waitFor { !model.cloud.isEmpty }
        #expect(!model.autoDeleteFromTorBox)
        await model.deleteFromTorBox(item, session: oldSession)
        #expect(await test.cloud.deletions.isEmpty)
        model.disconnect()
        try await model.connect("account-1", remember: false)
        #expect(model.autoDeleteFromTorBox)
        model.autoDeleteFromTorBox = false
        #expect(try model.store.load().autoDeleteUsers?.isEmpty == true)
    }

    @Test func manualDeleteRemovesOnlyConfirmedItemAndTracking() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        let item = try await test.prepareCleanup()
        model.autoDeleteFromTorBox = false
        await test.cloud.finish(.web, files: [test.files[0]])
        try await test.refresh()
        model.saveFiles([test.files[0]], from: item)
        try await test.waitFor { model.running.isEmpty }
        let path = try #require(model.state.movies.first?.path)
        for user: Int64 in [101, 202] {
            model.state.pending.append(PendingSave(user: user, item: item.id, selection: Selection(), automatic: false, name: "Pack"))
        }
        await test.cloud.configureDeletion(error: BoxError(code: "FAILED", status: 503))
        await model.deleteFromTorBox(item, session: model.generation)
        #expect(model.alert?.contains("Couldn’t delete") == true)
        #expect(model.cloud.count == 2 && model.pending.count == 1)
        await test.cloud.configureDeletion()
        await model.deleteFromTorBox(item, session: model.generation)
        #expect(model.cloud.map(\.id.kind) == [.web])
        #expect(try model.store.load().pending.map(\.user) == [202])
        #expect(model.state.movies.count == 1)
        #expect(try Data(contentsOf: path) == Data("fixture".utf8))
    }

    @Test func cleanupWaitsForTheWholePackAndSelectedSubtitles() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        let subtitle = CloudFile(id: 2, name: "Test.srt", size: 7)
        let item = try await test.prepareCleanup(test.files + [subtitle, CloudFile(id: 3, name: "Sample.mkv", size: 7)])
        model.saveFiles([test.files[0]], from: item)
        try await test.waitFor { model.running.isEmpty && model.deleting.isEmpty }
        #expect(await test.cloud.deletions.isEmpty)
        model.saveFiles([test.files[1], subtitle], from: item)
        let job = try #require(model.transfers.first { $0.filename == subtitle.name })
        model.pause(job.id)
        try await test.waitFor { model.running.isEmpty }
        #expect(model.state.movies.count == 2)
        await model.deleteFromTorBox(item, session: model.generation)
        #expect(model.alert?.contains("Finish or cancel") == true)
        #expect(await test.cloud.deletions.isEmpty)
        model.resume(job.id)
        try await test.waitFor { model.cloud.isEmpty }
        #expect(await test.cloud.deletions == [item.id])
        #expect(FileManager.default.fileExists(atPath: test.folder.appendingPathComponent(subtitle.name).path))
        #expect(model.state.movies.allSatisfy { $0.isReadable })
    }

    @Test func cancelledSiblingKeepsRemotePack() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        let item = try await test.prepareCleanup([test.files[0], CloudFile(id: 2, name: "Film.srt", size: 7)])
        model.saveFiles(item.files, from: item)
        model.cancel(try #require(model.transfers.last))
        try await test.waitFor { model.running.isEmpty && model.deleting.isEmpty }
        #expect(model.state.movies.count == 1)
        #expect(await test.cloud.deletions.isEmpty)
    }

    @Test func earlierEpisodeMustStillBeComplete() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        let item = try await test.prepareCleanup()
        model.saveFiles([test.files[0]], from: item)
        try await test.waitFor { model.running.isEmpty && model.deleting.isEmpty }
        try Data("short".utf8).write(to: #require(model.state.movies.first?.path))
        model.saveFiles([test.files[1]], from: item)
        try await test.waitFor { model.running.isEmpty && model.deleting.isEmpty }
        #expect(await test.cloud.deletions.isEmpty)
    }

    @Test func incompleteTorBoxFileListCannotTriggerDeletion() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        let item = try await test.prepareCleanup()
        await test.cloud.finish(.torrent, files: [test.files[0]])
        model.saveFiles([test.files[0]], from: item)
        try await test.waitFor { model.running.isEmpty && model.deleting.isEmpty }
        #expect(model.state.movies.count == 1)
        #expect(await test.cloud.deletions.isEmpty)
    }

    @Test func failureAndRetryKeepLocalAndRemoteErrorsSeparate() async throws {
        let test = try TestLibrary(fail: true)
        defer { test.clean() }
        let model = test.model
        let item = try await test.prepareCleanup([test.files[0]])
        model.saveFiles(item.files, from: item)
        try await test.waitFor { model.transfers.first?.phase == .failed }
        #expect(await test.cloud.deletions.isEmpty)
        await test.cloud.configureDeletion(error: BoxError(code: "DENIED", status: 403))
        model.resume(try #require(model.transfers.first?.id))
        try await test.waitFor { model.running.isEmpty && model.deleting.isEmpty }
        #expect(await test.cloud.deletions == [item.id])
        #expect(model.transfers.isEmpty && model.state.movies.first?.isReadable == true)
        #expect(model.cloud == [item] && model.notice?.contains("Saved locally") == true)
    }

    @Test func canOptOutWhileCheckingRemoteFiles() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        let item = try await test.prepareCleanup([test.files[0]])
        await test.cloud.configureDeletion(lookupDelay: .milliseconds(100))
        model.saveFiles(item.files, from: item)
        try await test.waitFor { model.deleting.contains(item.id) }
        model.autoDeleteFromTorBox = false
        try await test.waitFor { model.deleting.isEmpty }
        #expect(await test.cloud.deletions.isEmpty)
    }

    @Test func libraryWriteFailureKeepsRemoteCopy() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        let item = try await test.prepareCleanup([test.files[0]])
        model.saveFiles(item.files, from: item)
        try FileManager.default.removeItem(at: model.store.file)
        try FileManager.default.createDirectory(at: model.store.file, withIntermediateDirectories: false)
        try await test.waitFor { model.running.isEmpty && model.deleting.isEmpty }
        #expect(model.alert?.contains("Couldn’t save") == true)
        #expect(await test.cloud.deletions.isEmpty)
    }

    @Test func terminalItemsStopAutomaticDownloads() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        try await model.connect("fixture-credential", remember: true)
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
        try await model.connect("fixture-account-1", remember: true)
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
        try await model.connect("fixture-account-2", remember: true)
        #expect(model.transfers.isEmpty)
        model.disconnect()
        try await model.connect("fixture-account-1", remember: true)
        try await test.waitFor { model.state.movies.count == 1 }
        #expect(model.state.movies.first?.origin?.user == 101)
    }

    @Test func targetedEpisodeAutomaticSaveAndRelaunch() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        try await model.connect("fixture-credential", remember: true)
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
        next.removeFromLibrary(LibraryRemoval(movie))
        #expect(FileManager.default.fileExists(atPath: movie.path.path))
    }

    @Test func ambiguousPackRequiresSelectionAndCapsConcurrency() async throws {
        let test = try TestLibrary(delay: .milliseconds(85))
        defer { test.clean() }
        let model = test.model
        try await model.connect("fixture-credential", remember: true)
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
        try await model.connect("fixture-credential", remember: true)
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
        try await model.connect("fixture-account-1", remember: true)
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
        try await model.connect("fixture-account-2", remember: true)
        #expect(model.transfers.isEmpty)
        #expect(model.activeCount == 0)
        model.disconnect()
        try await model.connect("fixture-account-1", remember: true)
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

/// No test uses the user's Keychain or asks for interactive authentication.
private struct FailingStore: CredentialStore {
    enum Failure { case read, save, clear, verification }
    let failure: Failure
    let memory = MemoryKey()
    func read() throws -> String? {
        if failure == .read { throw SpoolError("Locked") }
        return failure == .verification ? nil : memory.read()
    }
    func save(_ value: String) throws {
        if failure == .save { throw SpoolError("Couldn’t save") }
        memory.save(value)
    }
    func clear() throws {
        if failure == .clear { throw SpoolError("Couldn’t delete") }
        memory.clear()
    }
}

@MainActor @Suite struct SecurityTests {
    @Test func migrationVerifiesBeforeDeletingAndNeverDowngrades() throws {
        let legacy = MemoryKey()
        legacy.save("previous-login")
        for problem in [FailingStore.Failure.read, .save, .verification] {
            let target = FailingStore(failure: problem)
            let broken = LoginKeychain(current: target, legacy: legacy)
            #expect(throws: SpoolError.self) { try broken.read() }
            #expect(legacy.read() == "previous-login")
            #expect(target.memory.read() == nil)
        }
        let current = MemoryKey()
        let blocked = LoginKeychain(current: current, legacy: FailingStore(failure: .clear))
        current.save("existing-protected-login")
        #expect(throws: SpoolError.self) { try blocked.save("replacement") }
        #expect(current.read() == "existing-protected-login")
        current.clear()
        let both = LoginKeychain(current: current, legacy: legacy)
        #expect(try both.read() == "previous-login")
        #expect(current.read() == "previous-login")
        #expect(legacy.read() == nil)
        legacy.save("stale-login")
        current.save("newer-login")
        #expect(try both.read() == "newer-login")
        #expect(legacy.read() == nil)
        try both.clear()
        #expect(try both.read() == nil)
        let unsigned = LoginKeychain(current: nil, legacy: legacy)
        #expect(!unsigned.canSave)
        #expect(throws: SpoolError.self) { try unsigned.save("must-not-fall-back") }
        #expect(legacy.read() == nil)
    }

    @Test func sessionOnlySurvivesNeitherExpiryNorRelaunch() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        try await model.connect("fixture-session", remember: false)
        #expect(model.profile?.id == 101)
        #expect(model.key != nil)
        #expect(test.memory.read() == nil)
        #expect(!model.state.hasLogin)
        model.setRememberLogin(true)
        #expect(test.memory.read() == "fixture-session")
        #expect(try model.store.load().hasLogin)
        model.setRememberLogin(false)
        #expect(test.memory.read() == nil)
        #expect(model.profile != nil)
        #expect(!(try model.store.load()).hasLogin)
        model.expireSession(BoxError(code: "BAD_TOKEN", status: 401))
        #expect(!model.state.hasLogin && model.key == nil)
        let reopened = AppModel(service: test.cloud, credentials: test.memory, store: model.store)
        await reopened.start()
        #expect(reopened.profile == nil && reopened.key == nil)
        #expect(try !String(contentsOf: model.store.file, encoding: .utf8).contains("fixture-session"))
    }

    @Test func failedDeletionDoesNotClaimToForget() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let credentials = FailingStore(failure: .clear)
        let model = AppModel(service: test.cloud, credentials: credentials, store: test.model.store)
        defer { model.polling?.cancel() }
        try await model.connect("fixture-saved", remember: true)
        model.setRememberLogin(false)
        #expect(model.state.hasLogin && model.alert != nil)
        #expect(credentials.memory.read() == "fixture-saved")
        model.disconnect()
        #expect(model.profile != nil && model.state.hasLogin)
        await #expect(throws: SpoolError.self) {
            try await model.connect("fixture-replacement", remember: false)
        }
        #expect(model.key == "fixture-saved")
        #expect(try model.store.load().hasLogin)
    }

    @Test func cancelAndUnavailableKeepLibraryAndLoginLocked() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let model = test.model
        try await model.connect("fixture-saved", remember: true)
        model.toggleWatchlist(Title.spotlight[0])
        model.polling?.cancel()
        let first = AppLock(directory: test.folder, verify: { _ in false })
        await first.setEnabled(true)
        #expect(!first.enabled && first.problem != nil)
        let setup = AppLock(directory: test.folder, verify: { _ in true })
        await setup.setEnabled(true)
        #expect(setup.enabled && !setup.locked)

        var attempts = 0
        let gate = AppLock(directory: test.folder) { _ in
            attempts += 1
            if attempts == 1 { throw SpoolError("Unavailable") }
            return attempts == 3 || attempts == 5
        }
        let reopened = AppModel(service: test.cloud, credentials: test.memory, store: model.store, appLock: gate)
        let original = try Data(contentsOf: model.store.file)
        for _ in 0..<2 {
            await reopened.start()
            await reopened.restore()
            reopened.openFiles([test.folder.appendingPathComponent("ignored.torrent")])
            reopened.disconnect()
            reopened.save()
            #expect(gate.locked && gate.problem != nil)
            #expect(reopened.key == nil && reopened.profile == nil)
            #expect(reopened.state.watchlist.isEmpty && reopened.panel == nil)
            #expect(test.memory.read() == "fixture-saved")
            #expect(try Data(contentsOf: model.store.file) == original)
        }
        await reopened.start()
        #expect(!gate.locked && gate.enabled)
        #expect(reopened.profile != nil && reopened.state.watchlist.count == 1)
        await gate.setEnabled(false)
        #expect(gate.enabled && gate.problem != nil)
        await gate.setEnabled(false)
        #expect(!gate.enabled && !AppLock(directory: test.folder).locked)
        reopened.disconnect()
    }

    @Test func protectedLaunchPreferenceSurvivesMissingFile() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        let preference = MemoryKey()
        let setup = AppLock(directory: test.folder, protectedPreference: preference, verify: { _ in true })
        await setup.setEnabled(true)
        #expect(preference.read() == "1")
        try FileManager.default.removeItem(at: test.folder.appendingPathComponent("AppLock"))
        let next = AppLock(directory: test.folder, protectedPreference: preference, verify: { _ in true })
        #expect(next.locked)
        #expect(await next.unlock())
        await next.setEnabled(false)
        #expect(preference.read() == nil && !next.enabled)
        let unavailable = AppLock(directory: test.folder, protectedPreference: FailingStore(failure: .read))
        #expect(unavailable.locked)
    }

    @Test func unprovisionedBuildCannotOverwriteProtectedLogin() async throws {
        let test = try TestLibrary()
        defer { test.clean() }
        try await test.model.connect("fixture-protected", remember: true)
        test.model.polling?.cancel()
        let legacy = MemoryKey()
        legacy.save("stale")
        let unprovisioned = AppModel(service: test.cloud, credentials: LoginKeychain(current: nil, legacy: legacy),
                                    store: test.model.store)
        await unprovisioned.start()
        #expect(unprovisioned.profile == nil && unprovisioned.connectionIssue != nil)
        unprovisioned.disconnect()
        #expect(unprovisioned.alert != nil && unprovisioned.state.hasLogin)
        #expect(legacy.read() == "stale")
    }
}
