import Foundation

struct LibraryState: Codable, Sendable {
    var watchlist: [Title] = []
    var sortOrders: [String: String]?
    var movies: [LocalMovie] = []
    /// Optional so libraries saved before playback queues still decode.
    var playQueue: [UUID]?
    var pending: [PendingSave] = []
    var transfers: [Transfer] = []
    var folder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Spool", isDirectory: true)
    var saveAutomatically = true
    /// Missing in older libraries. Each TorBox account must opt in independently.
    var autoDeleteUsers: Set<Int64>?
    var hasLogin = false
    /// Older versions stored logins in the file-based login Keychain.
    var protectedLogin: Bool?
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
        try validate(state)
        var knownMovies = Set(state.movies.map(\.id))
        state.playQueue = state.playQueue?.filter { knownMovies.remove($0) != nil }
        for index in state.transfers.indices where state.transfers[index].phase == .downloading {
            state.transfers[index].phase = .queued
        }
        return state
    }

    private func validate(_ state: LibraryState) throws {
        guard state.folder.isFileURL, state.movies.allSatisfy({ $0.path.isFileURL }),
              state.transfers.allSatisfy({ transfer in
                  guard transfer.folder.isFileURL else { return false }
                  // TorBox jobs persist IDs only. A public URL must be the only source.
                  return transfer.origin == nil ? transfer.publicSource?.isPublicMedia == true : transfer.publicSource == nil
              }) else { throw SpoolError("The saved library contains invalid paths or download addresses.") }
    }

    func write(_ state: LibraryState) throws {
        try validate(state)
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
