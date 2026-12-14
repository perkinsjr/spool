import SwiftUI

@Observable @MainActor final class BrowseState {
    var movies: [Title] = []
    var shows: [Title] = []
    var movieProblem: String?
    var showProblem: String?
    var loading = false

    func loadHome(_ catalog: Catalog) async {
        guard !loading else { return }
        loading = true
        movieProblem = nil
        showProblem = nil
        async let movies = catalog.browse(.movie)
        async let shows = catalog.browse(.series)
        do { self.movies = try await movies } catch { movieProblem = HTTP.friendly(error) }
        do { self.shows = try await shows } catch { showProblem = HTTP.friendly(error) }
        loading = false
    }
}

struct DiscoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(BrowseState.self) private var browse
    var columns: Int
    var width: CGFloat
    private var featured: Title { Title.spotlight[model.spotlightIndex] }
    private var resume: [LocalMovie] {
        model.state.movies.filter(\.canResume).sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                Spotlight(title: featured).frame(height: max(310, min(397, width * 0.339)))
                if !resume.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionHeading(title: "Continue watching") { model.navigate(.library) }
                        HStack(spacing: 16) {
                            ForEach(resume.prefix(3)) { movie in
                                Button { model.play(movie) } label: {
                                    HStack(spacing: 12) {
                                        Artwork(url: movie.selection.title?.poster, symbol: "play.fill")
                                            .frame(width: 48, height: 66).clipShape(RoundedRectangle(cornerRadius: 6))
                                        VStack(alignment: .leading, spacing: 7) {
                                            Text(movie.title).font(.headline).lineLimit(1)
                                            Text("\(Format.time(movie.duration - movie.position)) left").foregroundStyle(Color.soft).font(.caption)
                                            ProgressView(value: movie.progress).progressViewStyle(.linear)
                                        }
                                        Image(systemName: "play.circle.fill").font(.title2)
                                    }.plate(padding: 11)
                                }.buttonStyle(.plain).frame(maxWidth: width / 3)
                            }
                        }
                    }
                }
                shelf("Popular movies", titles: browse.movies, error: browse.movieProblem, target: .movies)
                shelf("Popular TV shows", titles: browse.shows, error: browse.showProblem, target: .shows)
                VStack(alignment: .leading, spacing: 14) {
                    SectionHeading(title: "Blender open movies")
                    PosterGrid(titles: Catalog.openFilms, columns: columns)
                }
            }.padding(.horizontal, 32).padding(.bottom, 38)
        }
    }

    private func shelf(_ label: String, titles: [Title], error: String?, target: Page) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading(title: label) { model.navigate(target) }
            if !titles.isEmpty { PosterGrid(titles: titles, columns: columns, firstRowOnly: true) }
            else if let error {
                InlineError(message: error) { Task { await browse.loadHome(model.catalog) } }
            } else { Placeholders(columns: columns) }
        }
    }
}

private struct Spotlight: View {
    @Environment(AppModel.self) private var model
    var title: Title
    private let base = Color(red: 0.095, green: 0.083, blue: 0.087)
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                base
                Artwork(url: title.background, showFallback: false)
                    .frame(width: geo.size.width * 0.705, height: geo.size.height)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0.295), .init(color: .white, location: 0.58)], startPoint: .leading, endPoint: .trailing))
                LinearGradient(stops: [.init(color: base.opacity(0.93), location: 0),
                                       .init(color: base.opacity(0.76), location: 0.25),
                                       .init(color: base.opacity(0.38), location: 0.51),
                                       .init(color: .clear, location: 0.75)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.clear, .black.opacity(0.29)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Capsule().fill(Color.orangeRed).frame(width: 21, height: 2)
                        Text("SPOTLIGHT").font(.system(size: 10.5, weight: .bold)).tracking(1.6).foregroundStyle(Color.orangeRed)
                    }.padding(.bottom, 13)
                    Text(title.name).font(.system(size: min(50, geo.size.width * 0.052), weight: .bold))
                        .tracking(-1.5).lineLimit(1).minimumScaleFactor(0.76).padding(.bottom, 10)
                    TitleFacts(title: title).padding(.bottom, 15)
                    Text(title.overview).font(.system(size: 14.5)).foregroundStyle(.white.opacity(0.78)).lineSpacing(4)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 420, alignment: .leading)
                    HStack(spacing: 10) {
                        Button { model.open(title) } label: {
                            HStack(spacing: 8) { Image(systemName: "arrow.down.to.line").fontWeight(.bold); Text("Find downloads") }
                        }.buttonStyle(ActionStyle(.primary))
                        WatchButton(title: title, compact: true)
                    }.padding(.top, 23)
                }
                .frame(width: min(475, geo.size.width * 0.46), alignment: .leading)
                .padding(.leading, geo.size.width > 780 ? 36 : 26)
                VStack {
                    Spacer()
                    HStack(spacing: 9) {
                        Spacer()
                        HStack(spacing: 6) {
                            ForEach(Title.spotlight.indices, id: \.self) { i in
                                Button { model.spotlightIndex = i } label: {
                                    Capsule().fill(i == model.spotlightIndex ? Color.orangeRed : .white.opacity(0.58))
                                        .frame(width: i == model.spotlightIndex ? 18 : 6, height: 6)
                                        .frame(height: 30).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityLabel(Title.spotlight[i].name)
                            }
                        }.padding(.trailing, 9)
                        carouselButton("chevron.left", label: "Previous title", step: -1)
                        carouselButton("chevron.right", label: "Next title", step: 1)
                    }
                }.padding(23)
            }.frame(width: geo.size.width, height: geo.size.height)
        }
        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(.white.opacity(0.09)))
    }

    func carouselButton(_ symbol: String, label: String, step: Int) -> some View {
        GlyphButton(symbol: symbol, help: label, size: 32) {
            model.spotlightIndex = (model.spotlightIndex + step + Title.spotlight.count) % Title.spotlight.count
        }.background(.black.opacity(0.38), in: Circle()).overlay(Circle().strokeBorder(.white.opacity(0.32)))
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
    var body: some View {
        let saved = model.watching(title)
        let label = saved ? "Remove from Watchlist" : "Add to Watchlist"
        Button { model.toggleWatchlist(title) } label: {
            HStack(spacing: 7) {
                Image(systemName: saved ? "bookmark.fill" : "bookmark").foregroundStyle(saved ? Color.orangeRed : .white)
                if !compact { Text(saved ? "In Watchlist" : "Watchlist") }
            }
        }.buttonStyle(ActionStyle(.glass)).help(label).accessibilityLabel(label)
    }
}

struct WatchlistView: View {
    @Environment(AppModel.self) private var model
    var columns: Int
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                PageHeading(title: "Watchlist") { EmptyView() }
                if model.state.watchlist.isEmpty {
                    EmptyPanel(icon: "bookmark", title: "Save something for later", description: "Use the bookmark on a movie or TV show to keep it here.", button: "Browse titles") { model.navigate(.discover) }
                } else { PosterGrid(titles: model.state.watchlist, columns: columns) }
            }.padding(.horizontal, 32).padding(.bottom, 35)
        }
    }
}
