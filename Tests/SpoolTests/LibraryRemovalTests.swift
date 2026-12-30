import Foundation
import Testing
@testable import Spool

@Suite struct LibraryRemovalTests {
    private let series = Title(id: "tt101", kind: .series, name: "Test Pattern")
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    private func video(_ name: String, _ selection: Selection = Selection()) throws -> LocalMovie {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent(name)
        try Data("video".utf8).write(to: path)
        return LocalMovie(path: path, selection: selection, bytes: 5, position: 10, duration: 60)
    }

    @Test func removeOnlyIncludesAllCopiesAndPreservesOtherSeasonsAndNewDownloads() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try video("one.mkv", Selection(title: series, episode: Episode(season: 1, number: 1, name: "Pilot")))
        let copy = try video("Test.Pattern.S01E01.mp4")
        let second = try video("Test.Pattern.S01E02.mkv")
        let other = try video("Test.Pattern.S02E01.mkv")
        let special = try video("Test.Pattern.S00E03.mkv")
        let film = try video("Other.mp4")
        var state = LibraryState(watchlist: [series], movies: [special, first, other, second, film, copy],
                                 playQueue: [second.id, other.id, copy.id, film.id, first.id])
        let show = try #require(LocalLibrary(state.movies).show(series.key))
        let season = try #require(show.seasons.first)
        let target = LibraryRemoval(show: show, season: season)
        #expect(season.count == 2 && target.movies.count == 3)
        #expect(target.detail.contains("Season 1") && target.detail.contains("3 videos (including extra copies)"))
        let later = try video("Test.Pattern.S01E03.mkv")
        state.movies.append(later)
        try target.apply(to: &state, playing: nil, trash: false) { _ in Issue.record("Unexpected file move") }
        let store = LibraryStore(directory: folder)
        try store.write(state)
        let saved = try store.load()
        #expect(saved.movies == [special, other, film, later])
        #expect(saved.playQueue == [other.id, film.id] && saved.watchlist == [series])
        #expect(target.movies.allSatisfy { $0.isReadable })
        #expect(throws: SpoolError.self) {
            try target.apply(to: &state, playing: nil, trash: true) { _ in Issue.record("Stale confirmation") }
        }
    }

    @Test func removeShowKeepsNamesakeAndSubtitlesAndNeverMovesUnverifiedFiles() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let namesake = Title(id: "tt102", kind: .series, name: series.name)
        let episode = Episode(season: 1, number: 1, name: "")
        let first = try video("one.mkv", Selection(title: series, episode: episode))
        let special = try video("special.mkv", Selection(title: series, episode: Episode(season: 0, number: 2, name: "")))
        let missing = try video("missing.mkv", Selection(title: series, episode: Episode(season: 3, number: 2, name: "")))
        let unrelated = try video("other.mkv", Selection(title: namesake, episode: episode))
        let subtitle = first.path.deletingPathExtension().appendingPathExtension("srt")
        try Data("captions".utf8).write(to: subtitle)
        try FileManager.default.removeItem(at: missing.path)
        var state = LibraryState(movies: [unrelated, first, missing, special], playQueue: [special.id, unrelated.id, first.id])
        let show = try #require(LocalLibrary(state.movies).show(series.key))
        let target = LibraryRemoval(show: show)
        #expect(target.detail.contains("2 seasons + Specials") && target.explanation.contains("2 of 3"))
        try Data("other".utf8).write(to: missing.path)
        try target.apply(to: &state, playing: nil, trash: true) { path in
            try FileManager.default.moveItem(at: path, to: path.appendingPathExtension("bin"))
        }
        #expect(state.movies == [unrelated] && state.playQueue == [unrelated.id])
        #expect(!first.isReadable && !special.isReadable && unrelated.isReadable && missing.isReadable)
        #expect(try Data(contentsOf: subtitle) == Data("captions".utf8))
    }

    @Test func changedFileOrPlayingEpisodeBlocksWholeBatchBeforeFirstMove() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try video("Series.S01E01.mp4"), second = try video("Series.S01E02.mp4")
        var state = LibraryState(movies: [first, second], playQueue: [second.id, first.id])
        guard case .show(let show) = LocalLibrary(state.movies).entries.first else { throw SpoolError("Expected show") }
        let target = LibraryRemoval(show: show)
        #expect(throws: SpoolError.self) {
            try target.apply(to: &state, playing: second.id, trash: false) { _ in Issue.record("Unexpected file move") }
        }
        try Data("replacement".utf8).write(to: second.path, options: .atomic)
        #expect(throws: SpoolError.self) {
            try target.apply(to: &state, playing: nil, trash: true) { _ in Issue.record("A file moved before verification") }
        }
        #expect(state.movies == [first, second] && state.playQueue == [second.id, first.id])
        #expect(first.isReadable && second.isReadable)
    }

    @Test func failedMoveStopsAndOnlyClearsCompletedVideos() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let movies = try (1...3).map { try video("Series.S01E0\($0).mp4") }
        var state = LibraryState(movies: movies, playQueue: movies.map(\.id))
        guard case .show(let show) = LocalLibrary(movies).entries.first else { throw SpoolError("Expected show") }
        let target = LibraryRemoval(show: show)
        #expect(throws: SpoolError.self) {
            try target.apply(to: &state, playing: nil, trash: true) { path in
                if path == movies[1].path { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.moveItem(at: path, to: path.appendingPathExtension("bin"))
            }
        }
        let rest = Array(movies.dropFirst())
        #expect(state.movies == rest && state.playQueue == rest.map(\.id))
        #expect(!movies[0].isReadable && rest.allSatisfy { $0.isReadable })
    }
}
