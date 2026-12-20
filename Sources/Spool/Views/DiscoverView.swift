import SwiftUI

struct DiscoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(BrowseState.self) private var browse
    var columns: Int
    var width: CGFloat
    private var resume: [LocalMovie] {
        model.state.movies.filter(\.canResume).sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                Spotlight(features: browse.spotlight, width: width)
                    .padding(.horizontal, -SpoolLayout.inset).padding(.bottom, -12)
                let videos = resume
                if !videos.isEmpty {
                    let capacity = width < 770 ? 2 : (width > 1390 ? 4 : 3)
                    let count = max(capacity - 1, min(capacity, videos.count), 2)
                    let cardWidth = (width - CGFloat(count - 1) * SpoolLayout.posterGap) / CGFloat(count)
                    VStack(alignment: .leading, spacing: 14) {
                        SectionHeading(title: "Continue watching") { model.navigate(.library) }
                        HStack(spacing: SpoolLayout.posterGap) {
                            ForEach(videos.prefix(count)) { movie in
                                ResumeCard(movie: movie)
                                    .frame(width: cardWidth, height: min(208, max(132, cardWidth * 0.5)))
                            }
                        }
                    }
                }
                shelf("New movie releases", .movie, .releases)
                shelf("Recently aired episodes", .series, .aired)
                shelf("New TV shows", .series, .releases)
                shelf("Popular movies", .movie, .all)
                shelf("Popular TV shows", .series, .all)
                VStack(alignment: .leading, spacing: 14) {
                    SectionHeading(title: "Blender open movies")
                    PosterGrid(titles: Catalog.openFilms, columns: columns)
                }
            }.padding(.horizontal, SpoolLayout.inset).padding(.bottom, 44).tracksToolbar()
        }
    }

    private func shelf(_ label: String, _ kind: MediaKind, _ tab: BrowseTab) -> some View {
        let feeds = browse.feeds(kind, tab: tab)
        return VStack(alignment: .leading, spacing: 14) {
            SectionHeading(title: label) {
                browse.open(kind, tab: tab)
                model.navigate(kind == .movie ? .movies : .shows)
            }
            CatalogGrid(feeds: feeds, tab: tab, columns: columns, preview: true)
        }
    }
}

struct TitleFacts: View {
    var title: Title
    var pieces: [String] {
        [title.year, title.length, title.genres.prefix(2).joined(separator: ", ")].filter { !$0.isEmpty }
    }
    var body: some View {
        HStack(spacing: 10) {
            if !title.rating.isEmpty && title.rating != "0" {
                HStack(spacing: 4) {
                    Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(Color(red: 1, green: 0.74, blue: 0.22))
                    Text(title.rating).bold()
                }
            }
            ForEach(Array(pieces.enumerated()), id: \.offset) { i, text in
                if i > 0 || (!title.rating.isEmpty && title.rating != "0") {
                    Circle().fill(.white.opacity(0.44)).frame(width: 3, height: 3)
                }
                Text(text)
            }
        }.font(.system(size: 13.5, weight: .medium)).foregroundStyle(.white.opacity(0.86)).lineLimit(1).minimumScaleFactor(0.85)
    }
}

struct WatchButton: View {
    @Environment(AppModel.self) private var model
    var title: Title
    var compact = false
    var prominent = false
    var body: some View {
        let saved = model.watching(title)
        let label = saved ? "Remove from Watchlist" : "Add to Watchlist"
        Button { model.toggleWatchlist(title) } label: {
            HStack(spacing: 7) {
                Image(systemName: saved ? "bookmark.fill" : "bookmark").foregroundStyle(saved ? Color.orangeRed : .white)
                if !compact { Text(saved ? "In Watchlist" : "Watchlist") }
            }
        }.buttonStyle(ActionStyle(.glass, prominent: prominent)).help(label).accessibilityLabel(label)
    }
}

struct WatchlistView: View {
    @Environment(AppModel.self) private var model
    var columns: Int
    @State private var filter: MediaKind?
    @State private var query = ""
    var body: some View {
        let saved = model.state.watchlist
        let titles = saved.filter {
            (filter == nil || filter == $0.kind) && (query.trimmed.isEmpty || $0.name.localizedCaseInsensitiveContains(query.trimmed))
        }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                PageHeading(title: "Watchlist") {
                    if !saved.isEmpty {
                        SortMenu(section: .watchlist)
                    }
                }
                if saved.isEmpty {
                    EmptyPanel(icon: "bookmark", title: "Save something for later", description: "Use the bookmark on a movie or TV show to keep it here.", button: "Browse titles") { model.navigate(.discover) }
                } else {
                    HStack(spacing: 6) {
                        ChoicePill(title: "All titles", selected: filter == nil) { filter = nil }
                        ForEach(MediaKind.allCases, id: \.self) { kind in
                            if kind != .archive || saved.contains(where: { $0.kind == .archive }) {
                                ChoicePill(title: kind.name, selected: filter == kind) { filter = kind }
                            }
                        }
                        Spacer(minLength: 0)
                        FilterField(text: $query, prompt: "Filter watchlist").frame(maxWidth: 195)
                    }
                    if titles.isEmpty {
                        EmptyPanel(icon: "magnifyingglass", title: "No matches", description: "Try another title or clear your filters.", button: "Show all") {
                            filter = nil
                            query = ""
                        }
                    } else {
                        PosterGrid(titles: titles, columns: columns, order: model.sortOrder(for: .watchlist))
                    }
                }
            }.padding(.horizontal, SpoolLayout.inset).padding(.bottom, 44)
        }
        .onChange(of: saved) { _, titles in
            if filter == .archive && !titles.contains(where: { $0.kind == .archive }) { filter = nil }
            if titles.isEmpty { filter = nil; query = "" }
        }
    }
}
