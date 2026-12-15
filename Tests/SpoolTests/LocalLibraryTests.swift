import Foundation
import Testing
@testable import Spool

@Suite struct LocalLibraryTests {
    private let series = Title(id: "tt100", kind: .series, name: "Test Pattern")
    private func file(_ path: String, _ title: Title? = nil, season: Int = 18, number: Int? = nil) -> LocalMovie {
        LocalMovie(path: URL(fileURLWithPath: "/Movies/" + path), selection: Selection(title: title, episode: number.map {
            Episode(season: season, number: $0, name: "Part \($0)")
        }))
    }

    @Test func groupedShowsUseCatalogIDsAndNumericOrdering() throws {
        let namesake = Title(id: "tt200", kind: .series, name: series.name)
        let movie = file("Film.S18E03.mp4", Title(id: "tt300", kind: .movie, name: "Film"))
        let videos = [file("renamed.mkv", series, number: 10), movie,
                      file("special.mkv", series, season: 0, number: 3),
                      file("second.mkv", series, number: 2),
                      file("an earlier season.mp4", series, season: 2, number: 7),
                      file("another.mkv", namesake, number: 2),
                      file("Test.Pattern.S18E04.mp4")]
        let library = LocalLibrary(videos)
        #expect(library.entries.count == 4)
        let show = try #require(library.show(series.key))
        #expect(show.seasons.map(\.id) == [2, 18, 0])
        #expect(show.seasons.last?.name == "Specials")
        #expect(show.seasons[1].episodes.map(\.episode.number) == [2, 10])
        #expect(show.seasons[1].episodes.first?.label == "E2  ·  Part 2")
        #expect(show.seasons[1].playLabel == "Play Season 18")
        #expect(library.entries[1].id == movie.id.uuidString)
        #expect(library.show(namesake.key)?.count == 1)
        #expect(library.entries.last?.name == "Test Pattern")
    }

    @Test func importsAndCatalogEpisodesShareUnambiguousShowNames() throws {
        let imported = [file("Test.Pattern.S18E10.720p.mkv"), file("Test_Pattern_18x02.mkv"),
                        file("Test Pattern/Season 18/E03 - A Special Day.mp4"),
                        file("Test Pattern Season 18 Episode 4.mkv"), file("Test Pattern/Season 18/S18E05.mkv"), file("Test Pattern/Season 18/06 - Sixth.mp4")]
        let videos = imported + [file("Test.Pattern.S18E08.mkv", series), file("renamed.mkv", series, number: 1),
                                 file("Movie.640x480.mp4"), file("Movie.1920x1080.mkv"),
                                 file("Unlabelled.mkv"), file("Spool/S18E04.mp4")]
        let library = LocalLibrary(videos)
        let show = try #require(library.show(series.key))
        #expect(library.entries.count == 5)
        #expect(show.seasons.count == 1)
        #expect(show.seasons[0].episodes.map(\.episode.number) == [1, 2, 3, 4, 5, 6, 8, 10])
        #expect(imported[0].playbackTitle == "Test Pattern  ·  S18E10")
        #expect(show.movies.filter { $0.selection.title == nil }.count == imported.count)
        #expect(LocalLibrary(imported).entries.count == 1)
        #expect(show.movies.allSatisfy { videos.contains($0) })
    }

    @Test func filtersShowTheWholeSeasonAndSortingUsesGroupTotals() throws {
        var watched = file("one.mkv", series, number: 1)
        watched.finished = true
        watched.bytes = 200
        var resume = file("two.mkv", series, number: 2)
        resume.position = 14
        resume.bytes = 100
        resume.lastPlayed = .now
        var film = file("Alpha.mkv")
        film.bytes = 250
        let library = LocalLibrary([film, resume, watched, file("three.mkv", series, season: 1, number: 3)])
        #expect(library.visible(filter: .all, sort: .recent).first?.name == "Alpha")
        #expect(library.visible(filter: .all, sort: .title).first?.name == "Alpha")
        #expect(library.visible(filter: .all, sort: .played).first?.id == series.key)
        #expect(library.visible(filter: .all, sort: .size).first?.id == series.key)
        #expect(library.visible(filter: .inProgress, sort: .recent).map(\.id) == [series.key])
        #expect(library.visible(filter: .watched, sort: .recent).first?.movies.count == 3)
        #expect(library.show(series.key)?.preferredSeason(for: .inProgress) == 18)
        #expect(library.show(series.key)?.preferredSeason(for: .watched) == 18)
    }

    @Test func duplicateFilesRemainSelectableButOnlyPlayOnce() throws {
        let videos = [file("first.mkv", series, number: 2), file("copy.mkv", series, number: 2),
                      file("earlier.mkv", series, number: 1), file("last.mkv", series, number: 4)]
        let season = try #require(LocalLibrary(videos).show(series.key)?.seasons.first)
        #expect(season.episodes.count == 4)
        #expect(season.playlist() == [videos[2], videos[0], videos[3]])
        #expect(season.playlist(from: season.episodes[2]) == [videos[1], videos[3]])
    }
}
