import AppKit
import Foundation
import Observation

enum Page: String, CaseIterable, Identifiable {
    case discover = "Discover", movies = "Movies", shows = "TV Shows", watchlist = "Watchlist"
    case downloads = "Downloads", library = "On My Mac", settings = "Settings"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .discover: "safari"
        case .movies: "film"
        case .shows: "tv"
        case .watchlist: "bookmark"
        case .downloads: "arrow.down.circle"
        case .library: "play.rectangle.on.rectangle"
        case .settings: "gearshape"
        }
    }
}

struct Submission {
    var release: Release
    var selection: Selection
}

enum Panel: Identifiable {
    case connect
    case add(Submission?)
    case season(Season)
    case files(CloudID)
    var id: String {
        switch self {
        case .connect: "connect"
        case .add: "add"
        case .season: "season"
        case .files: "files"
        }
    }
}

@Observable @MainActor final class AppModel {
    let catalog: Catalog
    let browse = BrowseState()
    let service: any CloudService
    private let credentials: any CredentialStore
    let fileDownload: any FileDownloading
    let store: LibraryStore
    let appLock: AppLock
    var state = LibraryState()
    var canRememberLogin: Bool { credentials.canSave }
    private var needsSignedBuild: Bool { state.hasLogin && state.protectedLogin == true && !canRememberLogin }
    private let signedBuildRequired = SpoolError("Use the signed copy of Spool to open or remove this protected login.")
    private var canWrite = true

    var page: Page = .discover
    var detail: Title?
    private(set) var detailEpisode: Episode?
    var query = ""
    var searchFocus = false
    var panel: Panel?
    var alert: String?
    var notice: String?
    var libraryShowID: String?
    var libraryFilter = ""
    let playbackSettings = PlaybackSettings()
    var playingQueue = false
    var playing: LocalMovie? {
        didSet { if playing == nil { playingQueue = false } }
    }
    var activityFilter = ""
    var showingTransfers = true
    var profile: Account?
    var restoring = false
    var connectionIssue: String?
    @ObservationIgnored private(set) var key: String?
    @ObservationIgnored var generation = UUID()
    var isAdding = false
    var refreshing = false
    var cloud: [CloudItem] = []
    var deleting: Set<CloudID> = []
    @ObservationIgnored var cloudRevision = 0
    var cloudProblem: String?
    var hasMore = false
    var progress: [UUID: TransferProgress] = [:]
    @ObservationIgnored var pageSize = 100
    @ObservationIgnored var running: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var polling: Task<Void, Never>?
    @ObservationIgnored private var messageTimer: Task<Void, Never>?
    @ObservationIgnored private var started = false

    init(catalog: Catalog = Catalog(), service: any CloudService = TorBox(),
         credentials: any CredentialStore = LoginKeychain(), fileDownload: any FileDownloading = FileDownload(),
         store: LibraryStore = LibraryStore(), appLock: AppLock? = nil) {
        self.catalog = catalog
        self.service = service
        self.credentials = credentials
        self.fileDownload = fileDownload
        self.store = store
        self.appLock = appLock ?? AppLock(directory: store.directory,
            protectedPreference: credentials is LoginKeychain ? KeychainItem.lockPreference : nil)
        if !self.appLock.locked { loadLibrary() }
    }

    private func loadLibrary() {
        do {
            self.state = try store.load()
        } catch {
            self.state = LibraryState()
            if let backup = try? store.recover() {
                self.alert = "Couldn’t open the library. A copy was kept at \(backup.path). Your videos are untouched."
            } else {
                self.canWrite = false
                self.alert = "Spool couldn’t read the library. Check access to \(store.directory.path) and reopen the app. Changes won’t be saved."
            }
        }
    }

    @discardableResult func save() -> Bool {
        guard !appLock.locked, canWrite else { return false }
        do { try store.write(state); return true }
        catch {
            alert = "Couldn’t save changes to your library. Check available space and access to \(store.directory.path)."
            return false
        }
    }

    func start() async {
        guard !started else { return }
        if appLock.locked {
            guard await appLock.unlock() else { return }
            loadLibrary()
        }
        started = true
        scheduleTransfers()
        if state.hasLogin { await restore() }
    }

    func restore() async {
        guard !appLock.locked, state.hasLogin, !restoring, profile == nil else { return }
        restoring = true
        defer { restoring = false }
        let id = generation
        do {
            guard !needsSignedBuild else { throw signedBuildRequired }
            let store = credentials
            let token = try await Task.detached(operation: { try store.read() }).value
            guard id == generation, !Task.isCancelled else { return }
            guard let saved = token else {
                state.hasLogin = false
                state.protectedLogin = nil
                save()
                return
            }
            if canRememberLogin, state.protectedLogin != true {
                state.protectedLogin = true
                save()
            }
            let profile = try await service.account(saved)
            guard id == generation, !Task.isCancelled else { return }
            activate(profile, key: saved)
        } catch {
            if id == generation { connectionIssue = HTTP.friendly(error) }
        }
    }

    func connect(_ token: String, remember: Bool) async throws {
        guard !appLock.locked, !restoring else { throw SpoolError("Finish unlocking or reconnecting Spool first.") }
        guard !needsSignedBuild else { throw signedBuildRequired }
        let id = generation
        let value = token.trimmed
        guard !value.isEmpty, !value.contains(where: \.isWhitespace), value.utf8.count < 2048 else {
            throw SpoolError("Paste your TorBox API key.")
        }
        let user = try await service.account(value)
        try Task.checkCancellation()
        guard generation == id else { throw CancellationError() }
        try storeLogin(value, remember: remember)
        activate(user, key: value)
    }

    private func storeLogin(_ value: String, remember: Bool) throws {
        if remember {
            try credentials.save(value)
        } else if state.hasLogin {
            try credentials.clear()
        }
        state.hasLogin = remember
        state.protectedLogin = remember ? true : nil
    }

    func setRememberLogin(_ remember: Bool) {
        guard let key, state.hasLogin != remember else { return }
        do {
            try storeLogin(key, remember: remember)
            save()
        } catch { alert = HTTP.friendly(error) }
    }

    private func activate(_ user: Account, key token: String) {
        generation = UUID()
        deleting.removeAll()
        refreshing = false
        if profile?.id != user.id { cloud.removeAll() }
        profile = user
        key = token
        connectionIssue = nil
        save()
        scheduleTransfers()
        polling?.cancel()
        polling = Task { [weak self] in
            await self?.refreshCloud()
            while !Task.isCancelled {
                let seconds = self?.needsPolling == true ? 7 : 30
                do { try await Task.sleep(for: .seconds(seconds)) } catch { break }
                guard let self else { return }
                if self.page == .downloads || self.needsPolling { await self.refreshCloud() }
            }
        }
    }

    func disconnect() {
        guard !appLock.locked, !restoring else { return }
        do {
            guard !needsSignedBuild else { throw signedBuildRequired }
            if state.hasLogin { try credentials.clear() }
        }
        catch { alert = HTTP.friendly(error); return }
        endSession(reconnect: false)
        toast("Disconnected from TorBox")
    }

    func expireSession(_ error: BoxError) {
        guard profile != nil, error.status == 401 else { return }
        endSession(reconnect: true)
        connectionIssue = HTTP.friendly(error)
        if case .files = panel { panel = nil }
        toast("Your TorBox login expired. Reconnect to resume downloads.")
    }

    private func endSession(reconnect: Bool) {
        polling?.cancel()
        polling = nil
        generation = UUID()
        for index in state.transfers.indices {
            let transfer = state.transfers[index]
            guard let origin = transfer.origin, origin.user == profile?.id,
                  transfer.phase == .downloading || transfer.phase == .queued else { continue }
            state.transfers[index].phase = reconnect ? .queued : .paused
            running[transfer.id]?.cancel()
        }
        profile = nil
        key = nil
        if !reconnect {
            state.hasLogin = false
            state.protectedLogin = nil
        }
        cloud.removeAll()
        deleting.removeAll()
        pageSize = 100
        refreshing = false
        connectionIssue = nil
        cloudProblem = nil
        hasMore = false
        save()
    }

    func toast(_ message: String) {
        messageTimer?.cancel()
        notice = message
        messageTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.notice = nil
        }
    }

    func navigate(_ target: Page) {
        searchFocus = false
        detail = nil
        query = ""
        activityFilter = ""
        libraryShowID = nil
        libraryFilter = ""
        page = target
        if target == .downloads { Task { await refreshCloud() } }
    }

    func open(_ title: Title, episode: Episode? = nil) {
        searchFocus = false
        detailEpisode = episode
        detail = title
    }

    func toggleWatchlist(_ title: Title) {
        if watching(title) {
            state.watchlist.removeAll { $0.key == title.key }
            toast("Removed from Watchlist")
        } else {
            state.watchlist.insert(title, at: 0)
            toast("Added to Watchlist")
        }
        save()
    }
    func watching(_ title: Title) -> Bool { state.watchlist.contains { $0.key == title.key } }

    func importMovies(_ urls: [URL], playFirst: Bool = false) {
        var first: LocalMovie?
        var count = 0
        for url in urls where url.isFileURL && url.lastPathComponent.isVideo {
            guard let info = try? url.resourceValues(forKeys: [.fileSizeKey,.isRegularFileKey]), info.isRegularFile == true else { continue }
            let path = url.standardizedFileURL
            let movie: LocalMovie
            if let existing = state.movies.first(where: { $0.path == path }) {
                movie = existing
            } else {
                movie = LocalMovie(path: path, bytes: Int64(info.fileSize ?? 0))
                state.movies.insert(movie, at: 0)
                count += 1
            }
            if first == nil { first = movie }
        }
        guard let first else { alert = "Choose a supported local video file, such as MKV, MP4, MOV, or WebM."; return }
        save()
        navigate(.library)
        if playFirst { play(first) }
        else { toast(count == 0 ? "Already in your library" : "\(count) video\(count == 1 ? "" : "s") added") }
    }

    func openFiles(_ urls: [URL]) {
        guard !appLock.locked else { return }
        if let file = urls.first(where: { $0.isFileURL && $0.pathExtension.lowercased() == "torrent" }) {
            panel = .add(Submission(release: Release(input: .torrent(file), name: file.lastPathComponent), selection: Selection()))
        } else { importMovies(urls, playFirst: urls.count == 1) }
    }

    func play(_ movie: LocalMovie) {
        guard movie.isReadable else {
            alert = "Spool can’t find \(movie.path.lastPathComponent). Reconnect its drive or add the file again."
            return
        }
        searchFocus = false
        playingQueue = false
        playing = movie
    }

    func remember(_ id: UUID, position: Double, duration: Double, finished: Bool) {
        guard let index = state.movies.firstIndex(where: { $0.id == id }), duration.isFinite, duration > 0, position.isFinite else { return }
        state.movies[index].lastPlayed = .now
        state.movies[index].position = finished ? 0 : max(0, min(duration, position))
        state.movies[index].duration = duration
        state.movies[index].finished = finished
        save()
    }

    func removeFromLibrary(_ target: LibraryRemoval, trash: Bool = false,
                           moveToTrash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        guard !appLock.locked, !trash || save() else { return }
        let previous = state
        var problem: String?
        do {
            try target.apply(to: &state, playing: playing?.id, trash: trash, moveToTrash: moveToTrash)
        } catch {
            problem = error.localizedDescription
        }
        let count = previous.movies.count - state.movies.count
        guard count > 0 else { alert = problem; return }
        guard save() else {
            if !trash { state = previous }
            else { alert = "Files were moved to Trash, but Spool couldn’t save the library change. Check disk space and folder permissions." }
            return
        }
        if let problem {
            alert = "\(problem)\n\nMoved \(count) of \(target.movies.count) videos to Trash. The rest are still in your library."
        } else if trash {
            let moved = target.verifiedCount == 1 ? "1 file" : "\(target.verifiedCount) files"
            toast(target.verifiedCount == count ? "\(moved) moved to Trash" : "\(count) entries removed, \(moved) moved to Trash")
        } else {
            toast(count == 1 ? "Removed from library" : "\(count) videos removed from library")
        }
    }
}
