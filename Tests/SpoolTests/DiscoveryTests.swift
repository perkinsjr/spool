import Foundation
import Testing
@testable import Spool

@Test func discoveryUsesLocalCalendarDaysAndCrossesNewYear() throws {
    let clock = try #require(AiredEpisode.timestamp("2027-01-01T03:24:00Z"))
    let east = DiscoveryCalendar(now: clock, timeZone: .gmt)
    let west = DiscoveryCalendar(now: clock, timeZone: try #require(TimeZone(identifier: "America/New_York")))
    #expect(east.year == 2027 && west.year == 2026)
    #expect(east.releases(.movie).compactMap(\.year) == [2027, 2026])
    #expect(west.releases(.movie).compactMap(\.year) == [2026])
    #expect(CatalogFeed.years(for: .series, through: east.year).last == 1960)
    #expect(CatalogFeed.years(for: .movie, through: east.year).last == 1920)
    let dates: [Date?] = [nil,east.earliestRelease.addingTimeInterval(-86400),east.earliestRelease,
                          west.today,east.today,east.today.addingTimeInterval(86400)]
    let films = dates.enumerated().map { Title(id: "tt\($0.offset)", kind: .movie, name: "Film", released: $0.element) }
    #expect(east.newTitles(films).map(\.id) == ["tt4","tt3","tt2"])
    #expect(east.newTitles(films + films).count == 3)
    #expect(west.newTitles(films).first?.id == "tt3")
    let series = Title(id: "tt99", kind: .series, name: "Series", year: "2002–2010", genres: ["Comedy", "Drama"])
    #expect(CatalogFeed(kind: .series, year: 2002, genre: "drama").matches(series))
    #expect(!CatalogFeed(kind: .series, year: 2010).matches(series))
    #expect(!CatalogFeed(kind: .series, year: 2002, genre: "Horror").matches(series))
}

@Test func airedEpisodesRespectActualTimeAndShowSelection() throws {
    let show = Title(id: "tt1", kind: .series, name: "A")
    let other = Title(id: "tt2", kind: .series, name: "B")
    let now = try #require(AiredEpisode.timestamp("2026-12-18T11:00:00.000Z"))
    #expect(AiredEpisode.timestamp("2026-12-18T06:00:00-05:00") == now)
    #expect(AiredEpisode.timestamp("unknown") == nil)
    let dateOnly = try #require(AiredEpisode.timestamp("2026-12-17"))
    #expect(Calendar(identifier: .gregorian).component(.day, from: dateOnly) == 17)
    func airing(_ s: Title, _ season: Int, _ number: Int, _ age: Double) -> AiredEpisode {
        AiredEpisode(show: s, episode: Episode(season: season, number: number, name: ""), aired: now.addingTimeInterval(-age))
    }
    let rows = [airing(show, 1, 1, 30*86400 + 1),airing(show, 2, 9, 5),airing(show, 2, 8, 5),
                airing(show, 3, 1, -1),airing(show, 2, 8, 5),airing(other, 2, 6, 30*86400),
                airing(show, 0, 1, 0),airing(other, 1, 0, 0)]
    let entries = DiscoveryCalendar.recentlyAired(rows, now: now, onePerShow: false)
    #expect(entries.map(\.episode.code) == ["S02E08","S02E09","S02E06"])
    #expect(DiscoveryCalendar.recentlyAired(rows, now: now, onePerShow: true).map(\.show.id) == ["tt1","tt2"])
    #expect(DiscoveryCalendar.recentlyAired(rows, now: now, onePerShow: true).first?.episode.code == "S02E09")
    #expect(DiscoveryCalendar.recentlyAired(rows, now: now.addingTimeInterval(1), onePerShow: true).first?.episode.code == "S03E01")
}

@Test func spotlightInterleavesAvailablePopularTitlesAndFallsBackOffline() {
    let movie = Title(id: "tt1", kind: .movie, name: "Film", overview: "Summary")
    let show = Title(id: "tt2", kind: .series, name: "TV show", overview: "Summary")
    let empty = Title(id: "tt3", kind: .movie, name: "No description")
    let second = Title(id: "tt4", kind: .movie, name: "Another", overview: "Summary")
    #expect(DiscoveryCalendar.spotlight(movies: [empty,movie,second], shows: [show]) == [movie,show,second])
    #expect(DiscoveryCalendar.spotlight(movies: [], shows: [show]) == [show])
    #expect(DiscoveryCalendar.spotlight(movies: [], shows: []) == Title.spotlight)
    #expect(DiscoveryCalendar.spotlight(movies: [empty], shows: []) == [empty])
    let repeated = CatalogPage(titles: [movie], count: 1, hasMore: true)
    var page = repeated
    page.append(repeated)
    #expect(page.titles == [movie] && !page.hasMore)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["SPOOL_CATALOG_LIVE"] == "1"))
@MainActor func liveDiscovery() async throws {
    let browse = BrowseState()
    let catalog = Catalog()
    await browse.refresh(catalog)
    let status = browse.status(for: .discover)
    #expect(!status.busy && !status.failed && status.date != nil)
    #expect(browse.spotlight != Title.spotlight)
    for kind in [MediaKind.movie, .series] {
        let titles = browse.titles(browse.feeds(kind, tab: .releases), tab: .releases)
        print("New \(kind.name): \(titles.count), latest \(titles.first?.releaseLabel ?? "unknown")")
        #expect(!titles.isEmpty)
        let filter = CatalogFeed(kind: kind, year: 2024, genre: "Drama")
        let listing = CatalogListing(filter)
        await listing.load(catalog, now: .now)
        let original = listing.page
        #expect(!original.titles.isEmpty && original.titles.allSatisfy(filter.matches))
        await listing.load(catalog, now: .now, more: true)
        #expect(listing.page.count > original.count && Set(listing.page.titles.map(\.key)).count == listing.page.titles.count)
        print("2024 drama \(kind.name): \(listing.page.titles.count) of \(listing.page.count) rows")
    }
    let aired = browse.episodes(onePerShow: false)
    let latest = try #require(aired.first)
    print("Recently aired: \(aired.count) episodes across \(browse.episodes(onePerShow: true).count) shows")
    let details = try await catalog.details(latest.show)
    #expect(details.episodes.contains { $0.id == latest.episode.id })
}
