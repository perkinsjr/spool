import AVFoundation
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var filter = LocalLibrary.Filter.all
    @State private var selectedSeason: Int?
    @State private var removing: LibraryRemoval?
    private let columns = [GridItem(.adaptive(minimum: 260, maximum: 400), spacing: 18, alignment: .top)]

    var body: some View {
        let library = LocalLibrary(model.state.movies)
        let show = library.show(model.libraryShowID)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if let show {
                    showPage(show)
                } else {
                    overview(library)
                }
            }.padding(.horizontal, SpoolLayout.inset).padding(.bottom, 40).tracksToolbar()
        }
        .id(show?.id)
        .onChange(of: show?.id) { _, id in
            if id == nil { model.libraryShowID = nil }
        }
        .alert(removing?.question ?? "", isPresented: Binding(get: { removing != nil },
            set: { if !$0 { removing = nil } }), presenting: removing) { target in
            Button("Remove Only", role: .destructive) { model.removeFromLibrary(target) }
            if target.canTrash {
                Button("Move to Trash", role: .destructive) { model.removeFromLibrary(target, trash: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { target in
            Text("\(target.detail)\n\n\(target.explanation)")
        }
    }

    @ViewBuilder private func overview(_ library: LocalLibrary) -> some View {
        @Bindable var model = model
        PageHeading(title: "On My Mac") {
            Button { model.showFolder() } label: { Label("Open folder", systemImage: "folder") }
                .buttonStyle(ActionStyle(.plain, compact: true))
            Button { model.chooseMedia(videoOnly: true) } label: { Label("Add videos", systemImage: "plus") }
                .buttonStyle(ActionStyle(.primary, compact: true))
        }
        if library.entries.isEmpty {
            EmptyPanel(icon: "play.rectangle.on.rectangle", title: "Your local library",
                       description: "Saved videos appear here. Drop a video into Spool or add files from your Mac to watch offline.",
                       button: "Choose videos") { model.chooseMedia(videoOnly: true) }
        } else {
            queueBar
            HStack(spacing: 8) {
                ForEach(LocalLibrary.Filter.allCases, id: \.self) { option in
                    ChoicePill(title: option.rawValue, selected: filter == option) { filter = option }
                }
                Spacer(minLength: 0)
                FilterField(text: $model.libraryFilter, prompt: "Find a video").frame(maxWidth: 185)
                SortMenu(section: .library)
            }
            let sort = model.sortOrder(for: .library)
            let term = model.libraryFilter.trimmed
            let entries = library.visible(filter: filter, sort: sort).filter { entry in
                term.isEmpty || entry.name.localizedCaseInsensitiveContains(term) || entry.movies.contains { $0.matches(term) }
            }
            if entries.isEmpty {
                EmptyPanel(icon: "play.rectangle", title: "No videos here yet", description: "Change the filter to see your full library.", button: "Show all") { filter = .all; model.libraryFilter = "" }
            } else {
                LazyVGrid(columns: columns, spacing: 25) {
                    ForEach(entries) { entry in
                        switch entry {
                        case .video(let movie):
                            MovieTile(movie: movie, detail: sort.detail(entry.title)) { removing = LibraryRemoval(movie) }
                        case .show(let show):
                            ShowTile(show: show, detail: sort.detail(entry.title), remove: { removing = $0 }) {
                                selectedSeason = show.preferredSeason(for: filter)
                                model.libraryShowID = show.id
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func showPage(_ show: LocalShow) -> some View {
        if let season = show.seasons.first(where: { $0.number == selectedSeason }) ?? show.seasons.first {
            let queued = season.isQueued(in: Set(model.state.playQueue ?? []))
            VStack(alignment: .leading, spacing: 13) {
                Label("ON MY MAC", systemImage: "desktopcomputer")
                    .font(.system(size: 11, weight: .bold)).tracking(1.4).foregroundStyle(Color.orangeRed)
                Text(show.name).font(.system(size: 42, weight: .bold)).tracking(-1.3)
                    .lineLimit(2).minimumScaleFactor(0.75).frame(maxWidth: 550, alignment: .leading)
                HStack(spacing: 12) {
                    if show.seasons.count > 1 {
                        ValueMenu(value: season.name) {
                            ForEach(show.seasons) { option in
                                Button(option.name) { selectedSeason = option.number }
                            }
                        }
                    } else {
                        Text(season.name).font(.system(size: 15, weight: .semibold))
                    }
                    Text("\(season.watched) of \(season.count) watched")
                        .font(.system(size: 13)).foregroundStyle(Color.soft).lineLimit(1)
                    WatchProgress(value: Double(season.watched) / Double(max(season.count, 1))).frame(width: 110)
                }
                HStack(spacing: 10) {
                    Button { model.playSeason(season) } label: {
                        Label(season.playLabel, systemImage: "play.fill")
                    }.buttonStyle(ActionStyle(.primary))
                        .help("Replace the queue and play from the first saved episode")
                    Button { model.queueSeason(season) } label: {
                        Label(queued ? "Queued" : "Queue season", systemImage: queued ? "checkmark" : "text.badge.plus")
                    }.buttonStyle(ActionStyle(.glass)).disabled(queued)
                    if let title = show.title {
                        Button("Show details") { model.open(title) }.buttonStyle(ActionStyle(.plain, compact: true))
                    }
                    ValueMenu(value: "Remove", symbol: "trash") {
                        Button("Remove \(season.name)…") { removing = LibraryRemoval(show: show, season: season) }
                        Divider()
                        Button("Remove entire show…") { removing = LibraryRemoval(show: show) }
                    }.help("Remove a season or the entire show from your library")
                }.padding(.top, 8)
            }
            .onChange(of: season.number, initial: true) { _, number in selectedSeason = number }
            .padding(.top, SpoolLayout.toolbarHeight + 16).padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                Backdrop(title: show.title, detailPage: true, local: season.episodes.first?.movie)
                    .padding(.horizontal, -SpoolLayout.inset)
            }
            queueBar
            LazyVStack(spacing: 0) {
                ForEach(season.episodes) { item in
                    EpisodeRow(item: item, playFromHere: { model.playSeason(season, from: item) }) {
                        removing = LibraryRemoval(item.movie)
                    }
                    if item.id != season.episodes.last?.id { Divider().padding(.leading, 108) }
                }
            }
        }
    }

    @ViewBuilder private var queueBar: some View {
        let videos = model.queuedMovies
        if let first = videos.first {
            HStack(spacing: 14) {
                Menu {
                    Section("Play from") {
                        ForEach(videos) { item in
                            Button(item.playbackTitle) { model.playQueue(from: item.id) }
                        }
                    }
                } label: {
                    Label("Queue (\(videos.count))", systemImage: "list.number")
                        .font(.system(size: 13, weight: .semibold))
                }.menuStyle(.borderlessButton).fixedSize()
                Text(first.playbackTitle).font(.system(size: 13)).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.soft)
                Spacer(minLength: 0)
                Button { model.playQueue() } label: {
                    Label(first.canResume ? "Resume queue" : "Play queue", systemImage: "play.fill")
                }.buttonStyle(ActionStyle(.secondary, compact: true))
                GlyphButton(symbol: "xmark", help: "Clear queue", size: 27, tint: .soft) { model.clearQueue() }
            }.plate(padding: 12)
        }
    }
}

private struct ShowTile: View {
    @Environment(AppModel.self) private var model
    @State private var hovered = false
    let show: LocalShow
    let detail: String?
    let remove: (LibraryRemoval) -> Void
    let open: () -> Void

    var body: some View {
        let count = show.count
        let resume = show.seasons.flatMap(\.episodes).filter(\.movie.canResume)
            .max { ($0.movie.lastPlayed ?? .distantPast) < ($1.movie.lastPlayed ?? .distantPast) }
        let subtitle = [detail, show.seasonSummary, "\(count) episode\(count == 1 ? "" : "s")"].compactMap { $0 }.joined(separator: "  ·  ")
        Button(action: open) {
            VStack(alignment: .leading, spacing: 10) {
                Rectangle().fill(Color.plate)
                    .aspectRatio(16/9, contentMode: .fit)
                    .overlay {
                        if show.title == nil, let first = show.seasons.first?.episodes.first {
                            LocalThumbnail(movie: first.movie, showName: show.name)
                        } else {
                            Artwork(url: show.title?.background, symbol: "tv", fallbackName: show.name)
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        Label("TV Show", systemImage: "tv").font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(.black.opacity(0.74), in: RoundedRectangle(cornerRadius: 6)).padding(10)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if let resume {
                            status("\(resume.episode.code) in progress")
                        } else if show.seasons.allSatisfy({ $0.watched == $0.count }) {
                            status("Watched")
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(hovered ? Color.soft : Color.rule))
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(show.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(Color.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(hovered ? Color.orangeRed : Color.muted)
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .accessibilityLabel("\(show.name), \(subtitle)")
            .contextMenu {
                Button("Browse seasons", action: open)
                ForEach(show.seasons) { season in
                    Menu(season.name) {
                        Button(season.playLabel) { model.playSeason(season) }
                        Button("Queue season") { model.queueSeason(season) }
                        Divider()
                        Button("Remove \(season.name)…") { remove(LibraryRemoval(show: show, season: season)) }
                    }
                }
                Divider()
                Button("Remove entire show…") { remove(LibraryRemoval(show: show)) }
            }
    }

    private func status(_ title: String) -> some View {
        Text(title).font(.caption.weight(.medium)).padding(.horizontal, 8).padding(.vertical, 4)
            .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6)).padding(9)
    }
}

private struct MovieTile: View {
    @Environment(AppModel.self) private var model
    @State private var hovered = false
    var movie: LocalMovie
    var detail: String? = nil
    let remove: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { model.play(movie) } label: {
                Rectangle().fill(Color.plate)
                    .aspectRatio(16/9, contentMode: .fit)
                    .overlay { LocalThumbnail(movie: movie) }
                    .overlay {
                        Color.black.opacity(hovered ? 0.32 : 0.15)
                        Image(systemName: "play.fill").font(.system(size: 20)).padding(.leading, 3)
                            .frame(width: 49, height: 49)
                            .background(hovered ? Color.orangeRed : .black.opacity(0.62), in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.17)))
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if movie.finished || movie.canResume {
                            Text(movie.finished ? "Watched" : movie.remainingLabel)
                                .font(.caption.weight(.medium)).padding(.horizontal, 8).padding(.vertical, 4)
                                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6)).padding(.trailing, 11).padding(.bottom, movie.canResume ? 23 : 10)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if movie.canResume {
                            WatchProgress(value: movie.progress).padding(.horizontal, 12).padding(.bottom, 10)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.rule))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hovered = $0 }.accessibilityLabel((movie.canResume ? "Resume " : "Play ") + movie.title)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(movie.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle).help(movie.path.lastPathComponent)
                    Text([detail, movie.path.pathExtension.uppercased(), Format.bytes(movie.bytes)].compactMap { $0 }.joined(separator: "  ·  "))
                        .font(.system(size: 12)).foregroundStyle(Color.muted)
                }
                Spacer()
                MovieOptions(movie: movie, remove: remove)
            }
        }
        .contextMenu { MovieActions(movie: movie, remove: remove) }
    }
}

private struct EpisodeRow: View {
    @Environment(AppModel.self) private var model
    @State private var hovered = false
    let item: LocalEpisode
    let playFromHere: () -> Void
    let remove: () -> Void
    private var movie: LocalMovie { item.movie }
    var body: some View {
        let name = item.episode.name.trimmed.isEmpty ? "Episode \(item.episode.number)" : item.episode.name
        let status = movie.canResume ? movie.remainingLabel : (movie.finished ? "Watched" : "")
        let available = movie.isReadable
        HStack(spacing: 16) {
            ZStack {
                (movie.canResume ? Color.orangeRed : Color.white).opacity(movie.canResume ? 0.12 : 0.05)
                LocalStill(movie: movie, maximumWidth: 200, dimming: 0.42)
                Text(String(format: "%02d", item.episode.number))
                    .font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(movie.canResume ? Color.orangeRed : .white.opacity(0.85))
                    .shadow(color: .black.opacity(0.65), radius: 3, y: 1)
            }
            .frame(width: 78, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 6) {
                Text(name).font(.system(size: 15, weight: .semibold)).lineLimit(1).help(movie.path.lastPathComponent)
                HStack(spacing: 8) {
                    if !available {
                        Text("File missing").foregroundStyle(.red)
                    } else if movie.finished {
                        Label(status, systemImage: "checkmark.circle.fill").foregroundStyle(Color.positive)
                    } else if movie.canResume {
                        Text(status).foregroundStyle(Color.orangeRed)
                    }
                    Text("\(movie.path.pathExtension.uppercased())  ·  \(Format.bytes(movie.bytes))").foregroundStyle(Color.muted)
                }.font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if movie.canResume {
                WatchProgress(value: movie.progress).frame(maxWidth: 160)
                    .accessibilityHidden(true)
            }
            Button { model.play(movie) } label: {
                Label(movie.canResume ? "Resume" : "Play", systemImage: "play.fill")
            }
            .buttonStyle(ActionStyle(movie.canResume ? .primary : .secondary, compact: true))
            .disabled(!available).fixedSize().accessibilityLabel("\(movie.canResume ? "Resume" : "Play") \(name)")
            MovieOptions(movie: movie, playFromHere: playFromHere, remove: remove)
        }
        .padding(.vertical, 14).padding(.horizontal, 15)
        .background((movie.canResume ? Color.orangeRed : .white).opacity(hovered ? 0.08 : (movie.canResume ? 0.055 : 0)),
                    in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .contextMenu { MovieActions(movie: movie, playFromHere: playFromHere, remove: remove) }
    }
}

private struct MovieOptions: View {
    let movie: LocalMovie
    var playFromHere: (() -> Void)?
    let remove: () -> Void
    var body: some View {
        Menu { MovieActions(movie: movie, playFromHere: playFromHere, remove: remove) } label: {
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color.soft).frame(width: 28, height: 26).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize().help("Video options").accessibilityLabel("Video options for \(movie.title)")
    }
}

private struct MovieActions: View {
    @Environment(AppModel.self) private var model
    let movie: LocalMovie
    var playFromHere: (() -> Void)?
    let remove: () -> Void
    var body: some View {
        Button(movie.canResume ? "Resume" : "Play") { model.play(movie) }
        if movie.canResume {
            Button("Play from beginning") {
                var fresh = movie
                fresh.position = 0
                model.play(fresh)
            }
        }
        if let playFromHere { Button("Play from here", action: playFromHere) }
        Button("Add to queue") { model.addToQueue(movie) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([movie.path]) }
        if let title = movie.selection.title { Button("Show title details") { model.open(title, episode: movie.selection.episode) } }
        Divider()
        Button("Remove from library…", role: .destructive, action: remove)
    }
}

/// Reading a single still never starts a player. A missing decoder (for example,
/// for some MKV files) leaves the artwork or episode number underneath intact.
struct LocalStill: View {
    let movie: LocalMovie
    var maximumWidth: CGFloat = 730
    var dimming = 0.0
    @State private var still: CGImage?

    var body: some View {
        GeometryReader { geo in
            if let still {
                Image(decorative: still, scale: 1).resizable().scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .overlay(Color.black.opacity(dimming))
            }
        }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
        .task(id: movie.path) {
            still = nil
            guard movie.isReadable else { return }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie.path))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maximumWidth, height: maximumWidth * 9 / 16)
            let time = CMTime(seconds: movie.canResume ? movie.position : 4, preferredTimescale: 600)
            if let result = try? await generator.image(at: time), !Task.isCancelled { still = result.image }
        }
    }
}

struct LocalThumbnail: View {
    let movie: LocalMovie
    var showName: String?

    var body: some View {
        let name = showName ?? LocalLibrary.identify(movie)?.0 ?? movie.title
        ZStack {
            LocalArtwork(name: name)
            if let url = movie.selection.title?.background {
                Artwork(url: url, showFallback: false)
            }
            LocalStill(movie: movie)
        }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Imported files need a recognizable cover even when there is no catalog ID.
struct LocalArtwork: View {
    let name: String
    var body: some View {
        let hue = Double(name.utf8.reduce(0) { ($0 * 31 + Int($1)) % 360 }) / 360
        let shade = Color(hue: hue, saturation: 0.49, brightness: 0.44)
        LinearGradient(colors: [.plate, shade], startPoint: .bottomLeading, endPoint: .topTrailing)
            .overlay(alignment: .trailing) {
                GeometryReader { geo in
                    BrandMark().frame(width: geo.size.height * 1.1, height: geo.size.height * 1.1)
                        .rotationEffect(.degrees(-14)).opacity(0.19)
                        .position(x: geo.size.width * 0.82, y: geo.size.height * 0.40)
                }
            }.clipped()
    }
}
