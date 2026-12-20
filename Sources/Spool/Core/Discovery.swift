import Foundation
import Observation

enum BrowseTab: String, CaseIterable {
    case all = "All titles"
    case releases = "New releases"
    case aired = "Recently aired"
}

struct BrowseFilter: Hashable {
    var tab = BrowseTab.all
    var genre = ""
    var year: Int?
    var latestOnly = true
}

struct CatalogFeed: Hashable, Sendable {
    let kind: MediaKind
    var year: Int?
    var genre = ""

    static func years(for kind: MediaKind, through year: Int) -> [Int] {
        Array(stride(from: year, through: kind == .series ? 1960 : 1920, by: -1))
    }

    // Cinemeta uses the genre argument for the year itself. Apply the second
    // filter locally and validate the year, since the feed can include reissues.
    func matches(_ title: Title) -> Bool {
        guard let year else { return true }
        let premiere = title.released.map { DiscoveryCalendar.utc.component(.year, from: $0) }
            ?? Int(title.year.trimmed.prefix(4))
        return premiere == year && (genre.isEmpty || title.genres.contains { $0.caseInsensitiveCompare(genre) == .orderedSame })
    }
}

struct AiredEpisode: Identifiable, Sendable {
    let show: Title
    let episode: Episode
    let aired: Date
    var id: String { "\(show.key):\(episode.id)" }
    var label: String { "\(episode.code) · \(aired.formatted(.dateTime.month(.abbreviated).day()))" }

    static func timestamp(_ value: String) -> Date? {
        // A date without a time is a local calendar day. A timestamp with a
        // zone represents an instant, including future airings later today.
        if value.count == 10 {
            guard let day = Title.releaseDay(value) else { return nil }
            let components = DiscoveryCalendar.utc.dateComponents([.year, .month, .day], from: day)
            return Calendar(identifier: .gregorian).date(from: components)
        }
        return (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(value, strategy: .iso8601))
    }
}

struct CatalogPage: Sendable {
    var titles: [Title] = []
    var episodes: [AiredEpisode] = []
    var count = 0
    var hasMore = false

    mutating func append(_ page: CatalogPage) {
        var ids = Set(titles.map(\.key))
        let added = page.titles.filter { ids.insert($0.key).inserted }
        titles += added
        if !added.isEmpty { episodes += page.episodes }
        count += page.count
        // Some providers repeat the final page. An empty *filtered* page
        // can still lead to a match, whereas a repeated page cannot.
        hasMore = page.hasMore && page.count > 0 && (page.count > page.titles.count || !added.isEmpty)
    }
}

struct DiscoveryCalendar: Equatable {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    let year: Int
    let today: Date
    let earliestRelease: Date

    init(now: Date, timeZone: TimeZone = .current) {
        // Title.releaseDay stores a calendar date at UTC midnight. Compare it
        // with the viewer's local calendar day, regardless of their time zone.
        var local = Calendar(identifier: .gregorian)
        local.timeZone = timeZone
        let components = local.dateComponents([.year, .month, .day], from: now)
        year = components.year!
        today = Self.utc.date(from: components)!
        earliestRelease = today.addingTimeInterval(-89 * 86400)
    }

    func releases(_ kind: MediaKind) -> [CatalogFeed] {
        let start = Self.utc.component(.year, from: earliestRelease)
        return (start...year).reversed().map { CatalogFeed(kind: kind, year: $0) }
    }

    func feeds(_ kind: MediaKind, _ filter: BrowseFilter) -> [CatalogFeed] {
        switch filter.tab {
        case .all: [CatalogFeed(kind: kind, year: filter.year, genre: filter.genre)]
        case .releases: releases(kind) + [CatalogFeed(kind: kind)]
        case .aired: [CatalogFeed(kind: .series)] + releases(.series)
        }
    }

    var home: [CatalogFeed] {
        [CatalogFeed(kind: .movie), CatalogFeed(kind: .series)] + releases(.movie) + releases(.series)
    }

    func newTitles(_ titles: [Title]) -> [Title] {
        var seen = Set<String>()
        return MediaSort.newest.titles(titles.filter { title in
            guard let date = title.released else { return false }
            return (earliestRelease...today).contains(date) && seen.insert(title.key).inserted
        })
    }

    static func recentlyAired(_ entries: [AiredEpisode], now: Date, onePerShow: Bool) -> [AiredEpisode] {
        var seen = Set<String>()
        let window = now.addingTimeInterval(-30 * 86400)...now
        return entries.filter { window.contains($0.aired) && $0.episode.season > 0 && $0.episode.number > 0 }
            .sorted {
                if $0.aired != $1.aired { return $0.aired > $1.aired }
                if $0.show.name != $1.show.name { return $0.show.name.localizedStandardCompare($1.show.name) == .orderedAscending }
                if $0.show.key != $1.show.key { return $0.show.key < $1.show.key }
                if onePerShow { return ($0.episode.season, $0.episode.number) > ($1.episode.season, $1.episode.number) }
                return ($0.episode.season, $0.episode.number) < ($1.episode.season, $1.episode.number)
            }
            .filter { seen.insert(onePerShow ? $0.show.key : $0.id).inserted }
    }

    static func spotlight(movies: [Title], shows: [Title]) -> [Title] {
        // Interleave the leading popular movies and shows. Keep the bundled
        // selection available if both catalogs are offline.
        let lists = [movies, shows].map { titles in
            let described = titles.lazy.filter { !$0.overview.trimmed.isEmpty }.prefix(6)
            return described.isEmpty ? Array(titles.prefix(6)) : Array(described)
        }
        var selected = [Title]()
        for i in 0..<6 {
            for list in lists where list.indices.contains(i) { selected.append(list[i]) }
        }
        return selected.isEmpty ? Title.spotlight : Array(selected.prefix(6))
    }
}

@Observable @MainActor final class CatalogListing {
    let feed: CatalogFeed
    private(set) var page = CatalogPage()
    private(set) var loading = false
    private(set) var lastSuccess: Date?
    private(set) var problem: String?
    private var lastAttempt: Date?
    private var pages = 0
    private var retryMore = false

    init(_ feed: CatalogFeed) { self.feed = feed }

    func needsRefresh(at now: Date) -> Bool {
        guard !loading else { return false }
        guard let lastAttempt else { return true }
        let age = now.timeIntervalSince(lastAttempt)
        return age < 0 || age >= (problem == nil ? 4 * 3600 : 5 * 60)
    }

    func load(_ catalog: Catalog, now: Date, more: Bool = false) async {
        guard !loading, !more || page.hasMore else { return }
        loading = true
        defer { loading = false }
        do {
            // Replace a refresh atomically, including previously loaded pages.
            // A failed request must never clear good results or advance the cursor.
            var result = more ? page : CatalogPage()
            var depth = more ? pages : 0
            let target = more ? pages + 1 : max(1, pages)
            let initial = result.titles.count
            repeat {
                let next = try await catalog.page(feed, skip: result.count)
                try Task.checkCancellation()
                result.append(next)
                depth += 1
                // A year and genre can be sparse. Look ahead a bounded number
                // of pages and keep Load more available even for empty matches.
            } while result.hasMore && (depth < target || (result.titles.count == initial && depth < target + 2))
            page = result
            pages = depth
            if !more { lastSuccess = now; lastAttempt = now }
            problem = nil
        } catch {
            guard !Task.isCancelled else { return }
            problem = HTTP.friendly(error)
            retryMore = more
            if !more { lastAttempt = now }
        }
    }

    func retry(_ catalog: Catalog) async { await load(catalog, now: .now, more: retryMore) }
}

@Observable @MainActor final class BrowseState {
    private(set) var now = Date()
    private(set) var calendar = DiscoveryCalendar(now: .now)
    private(set) var listings = [CatalogFeed: CatalogListing]()
    var movies = BrowseFilter()
    var shows = BrowseFilter()

    func open(_ kind: MediaKind, tab: BrowseTab) {
        if kind == .movie { movies = BrowseFilter(tab: tab) }
        else { shows = BrowseFilter(tab: tab) }
    }

    var spotlight: [Title] {
        DiscoveryCalendar.spotlight(movies: listings[CatalogFeed(kind: .movie)]?.page.titles ?? [],
                                    shows: listings[CatalogFeed(kind: .series)]?.page.titles ?? [])
    }

    func feeds(_ kind: MediaKind, tab: BrowseTab) -> [CatalogFeed] {
        calendar.feeds(kind, BrowseFilter(tab: tab))
    }

    func titles(_ feeds: [CatalogFeed], tab: BrowseTab) -> [Title] {
        let items = feeds.flatMap { listings[$0]?.page.titles ?? [] }
        return tab == .releases ? calendar.newTitles(items) : items
    }

    func episodes(onePerShow: Bool) -> [AiredEpisode] {
        let items = feeds(.series, tab: .aired).flatMap { listings[$0]?.page.episodes ?? [] }
        return DiscoveryCalendar.recentlyAired(items, now: now, onePerShow: onePerShow)
    }

    func refresh(_ catalog: Catalog, force: Bool = false, at date: Date = .now) async {
        now = date
        let day = DiscoveryCalendar(now: date)
        if calendar != day { calendar = day }
        let active = Set(day.home + day.feeds(.movie, movies) + day.feeds(.series, shows))
        // Only retain the Discover feeds and the two current browse selections.
        if listings.keys.contains(where: { !active.contains($0) }) {
            listings = listings.filter { active.contains($0.key) }
        }
        await withTaskGroup(of: Void.self) { group in
            for feed in active {
                let list = listings[feed, default: CatalogListing(feed)]
                if listings[feed] == nil { listings[feed] = list }
                if force || list.needsRefresh(at: date) {
                    group.addTask { await list.load(catalog, now: date) }
                }
            }
        }
    }

    func status(for page: Page) -> (busy: Bool, failed: Bool, date: Date?) {
        let feeds: [CatalogFeed] = switch page {
        case .movies: calendar.feeds(.movie, movies)
        case .shows: calendar.feeds(.series, shows)
        default: calendar.home
        }
        let lists = feeds.compactMap { listings[$0] }
        let dates = lists.compactMap(\.lastSuccess)
        return (lists.count != feeds.count || lists.contains { $0.loading },
                lists.contains { $0.problem != nil },
                dates.count == feeds.count ? dates.min() : nil)
    }

    static func age(since date: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        if minutes < 1 { return "Updated just now" }
        if minutes < 60 { return "Updated \(minutes) min ago" }
        if minutes < 1440 { return "Updated \(minutes / 60) hr ago" }
        return "Updated \(minutes / 1440)d ago"
    }
}
