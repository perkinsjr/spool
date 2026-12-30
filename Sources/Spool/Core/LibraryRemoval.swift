import Foundation

/// Freeze the actual rows the user saw. Playlists omit duplicate copies, and
/// regrouping by name later could pick up a different show or a new download.
struct LibraryRemoval {
    let question: String
    let detail: String
    let movies: [LocalMovie]
    private let files: [UUID: LocalVideoFile]

    init(_ movie: LocalMovie) {
        question = "Remove from library?"
        detail = movie.path.path
        movies = [movie]
        files = LocalVideoFile(movie).map { [movie.id: $0] } ?? [:]
    }

    init(show: LocalShow, season: LocalSeason? = nil) {
        question = season.map { "Remove \($0.name)?" } ?? "Remove entire show?"
        movies = season?.episodes.map(\.movie) ?? show.movies
        let scope = season?.name ?? show.seasonSummary
        let episodes = season?.count ?? show.count
        let videos = movies.count == 1 ? "1 video" : "\(movies.count) videos"
        let copies = movies.count > episodes ? " (including extra copies)" : ""
        let year = show.title?.year.trimmed ?? ""
        let name = year.isEmpty ? show.name : "\(show.name) (\(year))"
        detail = "\(name)\n\(scope)  ·  \(videos)\(copies)"
        var snapshots = [UUID: LocalVideoFile]()
        for movie in movies { snapshots[movie.id] = LocalVideoFile(movie) }
        files = snapshots
    }

    var canTrash: Bool { !files.isEmpty }
    var verifiedCount: Int { files.count }
    var explanation: String {
        let choice: String
        if !canTrash {
            choice = movies.count == 1
                ? "Spool can’t verify this file, so you can only remove its library entry."
                : "Spool can’t verify these files, so only library removal is available."
        } else if files.count < movies.count {
            choice = "Spool verified \(files.count) of \(movies.count) files. “Move to Trash” moves only those files. “Remove Only” keeps them all. Both choices clear all \(movies.count) entries."
        } else {
            choice = "Choose “Remove Only” to keep the \(movies.count == 1 ? "file" : "files") on your Mac."
        }
        return "\(choice)\n\nRemoval clears playback progress and queue entries. TorBox is unaffected."
    }

    func apply(to state: inout LibraryState, playing: UUID?, trash: Bool, moveToTrash: (URL) throws -> Void) throws {
        let ids = Set(movies.map(\.id))
        let current = state.movies.filter { ids.contains($0.id) }
        let paths = Dictionary(current.map { ($0.id, $0.path) }, uniquingKeysWith: { first, _ in first })
        guard !ids.isEmpty, ids.count == movies.count, current.count == movies.count,
              movies.allSatisfy({ paths[$0.id] == $0.path }) else {
            throw SpoolError("The library changed. Review the selection and try again.")
        }
        if let playing, ids.contains(playing) { throw SpoolError("Close the player before removing this video.") }

        var removed = Set<UUID>()
        defer {
            state.movies.removeAll { removed.contains($0.id) }
            state.playQueue?.removeAll { removed.contains($0) }
        }
        if trash {
            guard canTrash else { throw SpoolError("Spool couldn’t verify the files. Use Remove Only to keep them on your Mac.") }
            // Detect stale confirmations before moving anything, then recheck
            // each file immediately before touching it. Never remove folders.
            for movie in current { _ = try files[movie.id]?.verifiedPath(for: movie) }
            for movie in movies {
                guard let file = files[movie.id] else { continue }
                let path = try file.verifiedPath(for: movie)
                do { try moveToTrash(path) }
                catch { throw SpoolError("Couldn’t move “\(path.lastPathComponent)” to Trash. Check access in Finder.") }
                removed.insert(movie.id)
            }
        }
        // Forget unavailable entries only once every requested move succeeded.
        removed = ids
    }
}
