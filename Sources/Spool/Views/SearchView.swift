import SwiftUI

struct BrowseView: View {
    @Environment(AppModel.self) private var model
    @Environment(BrowseState.self) private var browse
    let kind: MediaKind
    let columns: Int
    private var filter: Binding<BrowseFilter> {
        @Bindable var browse = browse
        return kind == .movie ? $browse.movies : $browse.shows
    }

    private let genres = ["Action", "Adventure", "Animation", "Biography", "Comedy", "Crime", "Documentary", "Drama", "Family", "Fantasy", "History", "Horror", "Mystery", "Romance", "Sci-Fi", "Sport", "Thriller", "War", "Western"]

    var body: some View {
        let choice = filter.wrappedValue
        let feeds = browse.calendar.feeds(kind, choice)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                PageHeading(title: kind.name) {
                    if choice.tab == .all {
                        ValueMenu(value: choice.genre.isEmpty ? "All genres" : choice.genre) {
                            Button("All genres") { filter.genre.wrappedValue = "" }
                            Divider()
                            ForEach(genres, id: \.self) { item in
                                Button(item) { filter.genre.wrappedValue = item }
                            }
                        }.help("Genre")
                        ValueMenu(value: choice.year.map(String.init) ?? "All years") {
                            Button("All years") { filter.year.wrappedValue = nil }
                            Divider()
                            ForEach(CatalogFeed.years(for: kind, through: browse.calendar.year), id: \.self) { year in
                                Button(String(year)) { filter.year.wrappedValue = year }
                            }
                        }.help("Release year")
                        SortMenu(section: kind == .movie ? .movies : .shows)
                    } else if choice.tab == .aired {
                        ValueMenu(value: choice.latestOnly ? "Latest per show" : "All episodes") {
                            Picker("Episode view", selection: filter.latestOnly) {
                                Text("Latest per show").tag(true)
                                Text("All episodes").tag(false)
                            }.pickerStyle(.inline)
                        }.help("Episode view")
                    }
                }
                HStack(spacing: 8) {
                    ForEach(BrowseTab.allCases, id: \.self) { tab in
                        if tab != .aired || kind == .series {
                            ChoicePill(title: tab.rawValue, selected: choice.tab == tab) {
                                filter.tab.wrappedValue = tab
                            }
                        }
                    }
                    Spacer()
                    if choice.tab != .all {
                        Text(choice.tab == .aired ? "Last 30 days" : "Last 90 days")
                            .font(.system(size: 13)).foregroundStyle(Color.muted)
                    }
                }
                CatalogGrid(feeds: feeds, tab: choice.tab, columns: columns)
            }.padding(.horizontal, SpoolLayout.inset).padding(.bottom, 36)
        }
        .id(choice)
        .onChange(of: choice, initial: true) { _, _ in
            Task { await browse.refresh(model.catalog) }
        }
    }
}

struct CatalogGrid: View {
    @Environment(AppModel.self) private var model
    @Environment(BrowseState.self) private var browse
    let feeds: [CatalogFeed]
    let tab: BrowseTab
    let columns: Int
    var preview = false
    @State private var episodeLimit = 48

    var body: some View {
        let lists = feeds.compactMap { browse.listings[$0] }
        let loading = lists.count < feeds.count || lists.contains { $0.loading }
        let failed = lists.first { $0.problem != nil }
        let titles = tab == .aired ? [] : browse.titles(feeds, tab: tab)
        let aired = tab == .aired ? browse.episodes(onePerShow: preview || browse.shows.latestOnly) : []
        let empty = titles.isEmpty && aired.isEmpty
        let order: MediaSort = tab == .releases ? .newest :
            preview ? .popular : model.sortOrder(for: feeds.first?.kind == .movie ? .movies : .shows)
        if !aired.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: SpoolLayout.posterGap, alignment: .top), count: columns),
                      alignment: .leading, spacing: 24) {
                ForEach(aired.prefix(preview ? columns : episodeLimit)) { item in
                    PosterCard(title: item.show, airing: item)
                }
            }
        } else if !titles.isEmpty {
            PosterGrid(titles: titles, columns: columns, firstRowOnly: preview, order: order)
        }
        if loading {
            if empty { Placeholders(columns: columns) }
            else if !preview { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
        } else if let failed, let message = failed.problem {
            InlineError(message: message) { Task { await failed.retry(model.catalog) } }
        } else {
            if empty {
                Text(tab == .all ? "No matches in these results. Try another year or genre." :
                     tab == .aired ? "No episodes aired in the last 30 days in these results." :
                     "No dated releases in the last 90 days in these results.")
                    .foregroundStyle(Color.soft)
            }
            if !preview {
                let next = lists.first { $0.page.hasMore && (tab != .releases || $0.feed.year != nil) }
                if aired.count > episodeLimit || next != nil {
                    Button("Load more") {
                        if aired.count <= episodeLimit, let next {
                            Task { await next.load(model.catalog, now: .now, more: true) }
                        }
                        if tab == .aired { episodeLimit += 48 }
                    }.buttonStyle(ActionStyle()).frame(maxWidth: .infinity)
                }
            }
        }
    }
}

struct SearchView: View {
    @Environment(AppModel.self) private var model
    var columns: Int
    @State private var filter: MediaKind?
    private var term: String { model.query.trimmed }
    private var source: SourceInput? { try? SourceInput.parse(term) }
    private var local: [LocalMovie] {
        let matches = model.state.movies.filter { $0.matches(term) }
        let order = model.sortOrder(for: .search)
        if order == .relevance {
            return matches.sorted {
                if $0.canResume != $1.canResume { return $0.canResume }
                if $0.finished != $1.finished { return !$0.finished }
                return ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast)
            }
        }
        return order.ordered(matches, name: \.title, title: \.selection.title)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let source {
                    EmptyPanel(icon: "link", title: "Add this \(source.typeName.lowercased())",
                               description: "Review the source and your save options before sending it to TorBox.",
                               button: "Review download") {
                        model.panel = .add(Submission(release: Release(input: source, name: source.typeName), selection: Selection()))
                    }
                } else if !SourceInput.isTitleSearch(term, key: model.key) {
                    EmptyPanel(icon: "link", title: "Check the link",
                               description: "Use a valid magnet or web link without embedded login details. To open a local file, press ⌘O.",
                               button: "Add link") { model.panel = .add(nil) }
                } else {
                    PageHeading(title: "Search results") { SortMenu(section: .search) }
                    HStack(spacing: 8) {
                        ChoicePill(title: "All", selected: filter == nil) { filter = nil }
                        ForEach(MediaKind.allCases, id: \.self) { kind in
                            ChoicePill(title: kind.name, selected: filter == kind) { filter = kind }
                        }
                    }
                    let local = filter == nil ? self.local : []
                    if !local.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionHeading(title: "On My Mac", count: local.count, action: local.count > 3 ? {
                                let query = term
                                model.navigate(.library)
                                model.libraryFilter = query
                            } : nil)
                            ForEach(local.prefix(3)) { movie in LocalSearchRow(movie: movie) }
                        }
                    }
                    SearchSections(term: term, columns: columns, hasLocalMatches: !local.isEmpty, filter: $filter)
                }
            }.padding(.horizontal, SpoolLayout.inset).padding(.bottom, 38)
        }
        .id(term)
    }
}

// The enclosing scroll view is keyed by the query. Each new term owns a fresh
// set of requests, while filtering and resizing keep the current ones alive.
private struct SearchSections: View {
    @Environment(AppModel.self) private var model
    let term: String
    let columns: Int
    let hasLocalMatches: Bool
    @Binding var filter: MediaKind?
    @State private var results: [MediaKind: Result<SearchMatches, SpoolError>] = [:]
    @State private var retries: [MediaKind: Int] = [:]

    var body: some View {
        let order = model.sortOrder(for: .search)
        let visible = filter.map { [$0] } ?? MediaKind.allCases
        let kinds = order == .relevance ? visible.sorted { exact($0) && !exact($1) } : visible
        VStack(alignment: .leading, spacing: 20) {
            if !hasLocalMatches && kinds.allSatisfy({ matches($0)?.titles.isEmpty == true }) {
                EmptyPanel(icon: "magnifyingglass", title: "No matches", description: "Try a shorter title, a different spelling, or paste a magnet or direct link.", button: "Add link") {
                    model.panel = .add(nil)
                }
            } else {
                ForEach(kinds, id: \.self) { kind in
                    let items = matches(kind)
                    let count = items?.titles.count ?? 0
                    VStack(alignment: .leading, spacing: 14) {
                        SectionHeading(title: kind.name, count: items?.titles.count,
                                       action: filter == nil && count > columns ? { filter = kind } : nil)
                        switch results[kind] {
                        case nil:
                            ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 56)
                        case .failure(let error):
                            InlineError(message: error.message) { retries[kind, default: 0] += 1 }
                        case .success(let found):
                            if found.titles.isEmpty {
                                Text("No matches").foregroundStyle(Color.soft)
                            } else {
                                PosterGrid(titles: order == .relevance ? found.relevant : found.titles,
                                           columns: columns, firstRowOnly: filter == nil, order: order)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: retries[.movie]) { await load(.movie) }
        .task(id: retries[.series]) { await load(.series) }
        .task(id: retries[.archive]) { await load(.archive) }
    }

    private func matches(_ kind: MediaKind) -> SearchMatches? {
        try? results[kind]?.get()
    }

    private func exact(_ kind: MediaKind) -> Bool { matches(kind)?.hasExactMatch == true }

    private func load(_ kind: MediaKind) async {
        guard !Task.isCancelled else { return }
        results[kind] = nil
        do {
            if retries[kind] == nil { try await Task.sleep(for: .milliseconds(360)) }
            let found = try await model.catalog.search(kind, query: term)
            try Task.checkCancellation()
            results[kind] = .success(found)
        } catch {
            guard !Task.isCancelled else { return }
            results[kind] = .failure(SpoolError(HTTP.friendly(error)))
        }
    }
}

private struct LocalSearchRow: View {
    @Environment(AppModel.self) private var model
    let movie: LocalMovie
    var body: some View {
        let episode = LocalLibrary.identify(movie)
        let name = episode?.0 ?? movie.title
        let subtitle = [episode?.1.label, movie.path.pathExtension.uppercased(), Format.bytes(movie.bytes)]
            .compactMap { $0 }.joined(separator: "  ·  ")
        HStack(spacing: 15) {
            LocalThumbnail(movie: movie).frame(width: 88, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 5) {
                Text(name).font(.system(size: 15, weight: .semibold))
                Text(subtitle).font(.system(size: 13)).foregroundStyle(Color.soft)
            }.lineLimit(1).help(movie.playbackTitle)
            Spacer(minLength: 0)
            if movie.canResume {
                VStack(spacing: 6) {
                    Text(movie.remainingLabel).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.soft)
                    WatchProgress(value: movie.progress)
                }.frame(width: 105)
            }
            Button { model.play(movie) } label: {
                Label(movie.canResume ? "Resume" : "Play", systemImage: "play.fill")
            }.buttonStyle(ActionStyle(movie.canResume ? .primary : .secondary, compact: true))
                .fixedSize().accessibilityLabel("\(movie.canResume ? "Resume" : "Play") \(movie.playbackTitle)")
        }.padding(.trailing, 6).plate(padding: 10)
    }
}
