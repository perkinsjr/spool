import AppKit
import Libmpv
import Testing
@testable import Spool

@MainActor @Suite struct PlaybackTests {
    @Test func embeddedPlayerStartsWithNoLuaClients() throws {
        let mpv = try #require(mpv_create())
        defer { mpv_terminate_destroy(mpv) }
        try #require(PlaybackEngine.disableScripts(mpv))
        // Exercise the linked mpv build without opening a video or audio device.
        try #require(mpv_set_option_string(mpv, "vo", "null") >= 0)
        try #require(mpv_set_option_string(mpv, "ao", "null") >= 0)
        try #require(mpv_initialize(mpv) >= 0)
        for name in ["config", "load-scripts", "osc", "ytdl", "load-stats-overlay", "load-console",
                     "load-auto-profiles", "load-select", "load-positioning", "load-commands", "load-context-menu"] {
            let raw = try #require(mpv_get_property_string(mpv, "options/\(name)"))
            defer { mpv_free(raw) }
            #expect(String(cString: raw) == "no", "Unexpected mpv setting for \(name)")
        }
    }

    /// Plain placeholder files exercise the model without launching a decoder or opening a window.
    private func withLibrary(_ check: (AppModel, LocalSeason, LocalSeason) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SpoolPlayback-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = LibraryStore(directory: folder)
        let model = AppModel(credentials: MemoryKey(), store: store)
        let title = Title(id: "tt1234", kind: .series, name: "Test Pattern")
        for (season, number) in [(18,10), (19,1), (18,2), (18,1)] {
            let episode = Episode(season: season, number: number, name: "")
            let url = folder.appendingPathComponent("\(episode.code).mkv")
            try Data().write(to: url)
            model.state.movies.append(LocalMovie(path: url, selection: Selection(title: title, episode: episode)))
        }
        let show = try #require(LocalLibrary(model.state.movies).show(title.key))
        model.navigate(.library)
        model.libraryShowID = title.key
        try check(model, show.seasons[0], show.seasons[1])
    }

    @Test func queueSurvivesRestartWithoutAutoplayAndSupportsMultipleSeasons() throws {
        try withLibrary { model, season, other in
            let first = season.playlist()
            let all = first + other.playlist()
            model.queueSeason(season)
            model.queueSeason(season)
            model.queueSeason(other)
            #expect(model.playing == nil)
            #expect(model.queuedMovies == all)
            model.playQueue()
            #expect(model.playing?.id == first[0].id)
            model.remember(first[0].id, position: 127, duration: 900, finished: false)
            model.back()
            #expect(model.playing == nil && !model.playingQueue)
            #expect(model.libraryShowID != nil)
            model.advanceQueue(after: first[0].id)
            #expect(model.queuedMovies.map(\.id) == all.map(\.id))
            let reopened = AppModel(credentials: MemoryKey(), store: model.store)
            #expect(reopened.playing == nil)
            reopened.playQueue()
            #expect(reopened.playing?.position == 127)
            #expect(reopened.playingQueue)
            reopened.back()
            reopened.removeFromLibrary(LibraryRemoval(first[1]))
            #expect(reopened.queuedMovies.map(\.id) == [first[0].id, first[2].id, all[3].id])
            #expect(FileManager.default.fileExists(atPath: first[1].path.path))
            reopened.clearQueue()
            let saved = try model.store.load()
            #expect(saved.playQueue == nil)
        }
    }

    @Test func seasonPlayAdvancesExactlyOnceAndStopsAtTheSeasonBoundary() throws {
        try withLibrary { model, season, other in
            let playlist = season.playlist()
            model.queueSeason(other)
            model.playSeason(season)
            #expect(model.queuedMovies == playlist)
            for (index, movie) in playlist.enumerated() {
                #expect(model.playing?.id == movie.id)
                #expect(model.queuedMovies.count == playlist.count - index)
                model.remember(movie.id, position: 899, duration: 900, finished: true)
                model.advanceQueue(after: movie.id)
                model.advanceQueue(after: movie.id)
            }
            #expect(!model.playingQueue)
            #expect(model.queuedMovies.isEmpty)
            #expect(model.playing?.id == playlist.last?.id)
            let saved = try model.store.load()
            #expect(saved.movies.filter(\.finished).count == 3)
            #expect(!saved.movies.contains { $0.selection.episode?.season == 19 && $0.finished })
            model.back()
            model.back()
            #expect(model.libraryShowID == nil)
        }
    }

    @Test func singlePlayDoesNotConsumeTheQueueAndJumpSkipsUnwatched() throws {
        try withLibrary { model, season, _ in
            let movies = season.playlist()
            model.queueSeason(season)
            model.play(movies[0])
            model.advanceQueue(after: movies[0].id)
            #expect(model.queuedMovies == movies)
            model.back()
            model.playQueue()
            model.advanceQueue(after: movies[0].id, to: movies[2].id)
            #expect(model.queuedMovies == [movies[2]])
            #expect(model.playing?.id == movies[2].id)
            #expect(model.state.movies.allSatisfy { !$0.finished })
            model.back()
            model.playSeason(season, from: season.episodes[1])
            #expect(model.queuedMovies.map(\.id) == [movies[1].id, movies[2].id])
            model.clearQueue()
            model.advanceQueue(after: movies[1].id)
            #expect(model.playing?.id == movies[1].id)
        }
    }

    @Test func disconnectedFilesAreSkippedWithoutFalseWatchHistory() throws {
        try withLibrary { model, season, _ in
            let movies = season.playlist()
            model.playSeason(season)
            try FileManager.default.removeItem(at: movies[1].path)
            model.advanceQueue(after: movies[0].id)
            #expect(model.playing?.id == movies[2].id)
            #expect(model.state.movies.allSatisfy { !$0.finished })
            model.back()
            try FileManager.default.removeItem(at: movies[0].path)
            try FileManager.default.removeItem(at: movies[2].path)
            model.playSeason(season)
            #expect(model.playing == nil && model.alert != nil)
        }
    }

    @Test func partialSeasonsAndDuplicateFilesQueueOnceInOrder() throws {
        try withLibrary { model, season, other in
            let movies = season.playlist()
            var copy = movies[1]
            copy.id = UUID()
            copy.path = copy.path.deletingLastPathComponent().appendingPathComponent("missing.mkv")
            model.state.movies.insert(copy, at: 0)
            let show = try #require(LocalLibrary(model.state.movies).show(model.libraryShowID))
            let updated = try #require(show.seasons.first)
            model.addToQueue(movies[2])
            model.addToQueue(movies[2])
            model.queueSeason(other)
            #expect(!updated.isQueued(in: Set(model.state.playQueue ?? [])))
            model.queueSeason(updated)
            #expect(updated.isQueued(in: Set(model.state.playQueue ?? [])))
            #expect(model.queuedMovies == movies + other.playlist())
            #expect(model.playing == nil)
        }
    }

    @Test func preQueueLibrariesDecodeAndUnavailableIDsAreDiscarded() throws {
        try withLibrary { model, season, _ in
            try model.store.write(model.state)
            let legacy = try model.store.load()
            #expect(legacy.playQueue == nil)
            #expect(legacy.movies == model.state.movies)
            let id = try #require(season.episodes.first?.id)
            model.state.playQueue = [UUID(), id, id, UUID()]
            try model.store.write(model.state)
            let restored = try model.store.load()
            #expect(restored.playQueue == [id])
        }
    }

    @Test func settingsCarryBetweenPlayers() {
        let settings = PlaybackSettings()
        let first = PlaybackEngine(settings: settings)
        first.adjustVolume(23)
        first.changeSpeed(1.5)
        first.toggleMute()
        let next = PlaybackEngine(settings: settings)
        #expect(next.volume == 23 && next.speed == 1.5 && next.muted)
    }

    @Test func videoFillsAndCentersWithoutChangingTheDrawableDuringResize() {
        let output = VideoOutput()
        let viewports = [(990, 660), (1440, 702), (970, 995), (2560, 1440), (965, 640)]
        for pixels in [CGSize(width: 3840, height: 2160), CGSize(width: 1080, height: 1920), CGSize(width: 1920, height: 1440)] {
            output.prepare(for: pixels)
            for (width, height) in viewports {
                let bounds = CGRect(x: 0, y: 0, width: width, height: height)
                for scale: CGFloat in [1, 2] {
                    output.resize(in: bounds, scale: scale)
                    let frame = output.layer.frame
                    #expect(output.layer.drawableSize == pixels)
                    #expect(abs(frame.midX - bounds.midX) < 0.001 && abs(frame.midY - bounds.midY) < 0.001)
                    #expect(frame.width <= bounds.width + 0.001 && frame.height <= bounds.height + 0.001)
                    #expect(abs(frame.width - bounds.width) < 0.001 || abs(frame.height - bounds.height) < 0.001)
                    #expect(abs(frame.width / frame.height - pixels.width / pixels.height) < 0.001)
                }
            }
            output.resize(in: .zero, scale: 2)
            output.layer.drawableSize = CGSize(width: 1, height: 1)
            #expect(output.layer.drawableSize == pixels)
        }
    }

    @Test func aspectFitUsesTheVisiblePictureInsideAnAnamorphicCanvas() {
        let output = VideoOutput()
        output.prepare(for: CGSize(width: 480, height: 360))
        output.resize(in: CGRect(x: 0, y: 0, width: 1440, height: 702), scale: 2)
        output.setPictureSize(CGSize(width: 1920, height: 1080))
        let frame = output.layer.frame
        #expect(abs(frame.width - 1248) < 0.001)
        #expect(abs(frame.minX - 96) < 0.001)
        #expect(abs(frame.midY - 351) < 0.001)
        #expect(output.layer.drawableSize == CGSize(width: 1920, height: 1440))
    }
}
