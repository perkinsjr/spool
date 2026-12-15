import Foundation

struct LibraryState: Codable, Sendable {
    var watchlist: [Title] = []
    var movies: [LocalMovie] = []
    /// Optional so libraries saved before playback queues still decode.
    var playQueue: [UUID]?
    var pending: [PendingSave] = []
    var transfers: [Transfer] = []
    var folder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Spool", isDirectory: true)
    var saveAutomatically = true
    var hasLogin = false
}

struct LibraryStore: Sendable {
    let directory: URL
    var file: URL { directory.appendingPathComponent("Library.json") }
    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Spool", isDirectory: true)
    }

    func load() throws -> LibraryState {
        guard FileManager.default.fileExists(atPath: file.path) else { return LibraryState() }
        var state = try JSONDecoder().decode(LibraryState.self, from: Data(contentsOf: file))
        guard state.folder.isFileURL, state.movies.allSatisfy({ $0.path.isFileURL }),
              state.transfers.allSatisfy({ $0.folder.isFileURL && ($0.origin != nil || $0.publicSource?.isPublicMedia == true) }) else {
            throw SpoolError("The saved library contains invalid paths.")
        }
        var knownMovies = Set(state.movies.map(\.id))
        state.playQueue = state.playQueue?.filter { knownMovies.remove($0) != nil }
        for index in state.transfers.indices where state.transfers[index].phase == .downloading {
            state.transfers[index].phase = .queued
        }
        return state
    }

    func write(_ state: LibraryState) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(state)
        try data.write(to: file, options: .atomic)
    }

    func recover() throws -> URL {
        let backup = directory.appendingPathComponent("Unreadable-\(UUID().uuidString).json")
        try FileManager.default.moveItem(at: file, to: backup)
        return backup
    }
}

extension URL {
    var isPublicMedia: Bool {
        guard let host, isWebLink, scheme == "https", query == nil, fragment == nil, port == nil, lastPathComponent.isVideo else { return false }
        return host == "media.w3.org" || host == "archive.org" || host.hasSuffix(".archive.org")
    }
}
