import Foundation

extension AppModel {
    /// Resolve IDs afresh so the queue always uses current file paths and saved progress.
    var queuedMovies: [LocalMovie] {
        guard let ids = state.playQueue, !ids.isEmpty else { return [] }
        let library = Dictionary(state.movies.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { library[$0] }
    }

    func addToQueue(_ movie: LocalMovie) {
        var ids = state.playQueue ?? []
        guard !ids.contains(movie.id) else { toast("Already in the queue"); return }
        ids.append(movie.id)
        state.playQueue = ids
        save()
        toast("Added to queue")
    }

    func queueSeason(_ season: LocalSeason) {
        let copies = Set(season.episodes.map(\.id))
        var ids = state.playQueue ?? []
        // If individual episodes were already queued, complete that block in episode order.
        let index = ids.firstIndex(where: copies.contains) ?? ids.endIndex
        ids.removeAll(where: copies.contains)
        ids.insert(contentsOf: season.playlist().map(\.id), at: index)
        guard ids != state.playQueue else { toast("Already in the queue"); return }
        state.playQueue = ids
        save()
        toast("\(season.name) added to queue")
    }

    func clearQueue() {
        state.playQueue = nil
        playingQueue = false
        save()
    }

    func playSeason(_ season: LocalSeason, from episode: LocalEpisode? = nil) {
        startQueue(season.playlist(from: episode), resumeFirst: episode != nil)
    }

    func playQueue(from id: UUID? = nil) {
        let videos = queuedMovies.drop(while: { id != nil && $0.id != id })
        startQueue(Array(videos), resumeFirst: true)
    }

    /// Advancing is explicit. Pause, close, single-file playback and stale player events
    /// must leave other queued episodes alone.
    func advanceQueue(after id: UUID, to nextID: UUID? = nil) {
        guard playingQueue, playing?.id == id, state.playQueue?.first == id else { return }
        var remaining = Array(queuedMovies.dropFirst())
        if let nextID {
            guard let index = remaining.firstIndex(where: { $0.id == nextID }) else { return }
            remaining.removeFirst(index)
        }
        if remaining.isEmpty {
            clearQueue()
        } else {
            startQueue(remaining, resumeFirst: false)
        }
    }

    private func startQueue(_ movies: [LocalMovie], resumeFirst: Bool) {
        let playable = movies.drop { !$0.isReadable }
        guard var next = playable.first else {
            if playingQueue { clearQueue() }
            alert = "Spool can’t find these videos. Reconnect the drive or add the files again."
            return
        }
        if !resumeFirst || next.id != movies.first?.id { next.position = 0 }
        state.playQueue = playable.map(\.id)
        searchFocus = false
        playingQueue = true
        playing = next
        save()
    }
}
