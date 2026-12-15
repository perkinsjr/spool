import AVFoundation
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var filter = LocalLibrary.Filter.all
    @State private var sort = LocalLibrary.Sort.recent
    @State private var selectedSeason: Int?
    @State private var removing: LocalMovie?
    private let columns = [GridItem(.adaptive(minimum: 234, maximum: 385), spacing: 19, alignment: .top)]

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
            }.padding(.horizontal, 32).padding(.bottom, 35)
        }
        .id(show?.id)
        .onChange(of: show?.id) { _, id in
            if id == nil { model.libraryShowID = nil }
        }
        .alert("Remove from your library?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { if let removing { model.removeMovie(removing) } }
        } message: { Text("Spool will forget this video and its playback position. The file stays on your Mac.") }
    }

    @ViewBuilder private func overview(_ library: LocalLibrary) -> some View {
        PageHeading(title: "On My Mac") {
            Button { model.showFolder() } label: { Label("Open folder", systemImage: "folder") }
                .buttonStyle(ActionStyle(.plain, compact: true))
            Button { model.chooseMedia(videoOnly: true) } label: { Label("Add videos", systemImage: "plus") }
                .buttonStyle(ActionStyle(.secondary, compact: true))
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
                Spacer()
                ValueMenu(value: sort.rawValue) {
                    ForEach(LocalLibrary.Sort.allCases, id: \.self) { option in
                        Button(option.rawValue) { sort = option }
                    }
                }
            }
            let entries = library.visible(filter: filter, sort: sort)
            if entries.isEmpty {
                EmptyPanel(icon: "play.rectangle", title: "No videos here yet", description: "Change the filter to see your full library.", button: "Show all") { filter = .all }
            } else {
                LazyVGrid(columns: columns, spacing: 25) {
                    ForEach(entries) { entry in
                        switch entry {
                        case .video(let movie):
                            MovieTile(movie: movie) { removing = movie }
                        case .show(let show):
                            ShowTile(show: show) {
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
        VStack(alignment: .leading, spacing: 10) {
            Button { model.back() } label: {
                Label("On My Mac", systemImage: "chevron.left")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.soft)
            }.buttonStyle(.plain)
            PageHeading(title: show.name) {
                if let title = show.title {
                    Button("Show details") { model.open(title) }.buttonStyle(ActionStyle(.plain, compact: true))
                }
            }
        }
        queueBar
        if let season = show.seasons.first(where: { $0.number == selectedSeason }) ?? show.seasons.first {
            let queued = season.isQueued(in: Set(model.state.playQueue ?? []))
            HStack(spacing: 12) {
                if show.seasons.count > 1 {
                    ValueMenu(value: season.name) {
                        ForEach(show.seasons) { option in
                            Button(option.name) { selectedSeason = option.number }
                        }
                    }
                } else {
                    Text(season.name).font(.system(size: 19, weight: .bold))
                }
                Text("\(season.watched) of \(season.count) watched")
                    .font(.system(size: 13)).foregroundStyle(Color.muted).lineLimit(1)
                Spacer(minLength: 0)
                Button { model.queueSeason(season) } label: {
                    Label(queued ? "Queued" : "Queue season", systemImage: queued ? "checkmark" : "text.badge.plus")
                }.buttonStyle(ActionStyle(.secondary, compact: true)).disabled(queued)
                Button { model.playSeason(season) } label: {
                    Label(season.playLabel, systemImage: "play.fill")
                }.buttonStyle(ActionStyle(.primary, compact: true))
                    .help("Replace the queue and play from the first saved episode")
            }
            LazyVGrid(columns: columns, spacing: 25) {
                ForEach(season.episodes) { item in
                    MovieTile(movie: item.movie, episodeLabel: item.label, playFromHere: {
                        model.playSeason(season, from: item)
                    }) { removing = item.movie }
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
    let open: () -> Void

    var body: some View {
        let count = show.count
        let resume = show.seasons.flatMap(\.episodes).filter(\.movie.canResume)
            .max { ($0.movie.lastPlayed ?? .distantPast) < ($1.movie.lastPlayed ?? .distantPast) }
        let seasons = show.seasons.count == 1 ? (show.seasons.first?.name ?? "") : "\(show.seasons.count) seasons"
        let subtitle = "\(seasons)  ·  \(count) episode\(count == 1 ? "" : "s")"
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
                    }
                }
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
    var episodeLabel: String? = nil
    var playFromHere: (() -> Void)? = nil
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
                            Text(movie.finished ? "Watched" : "Resume \(Format.time(movie.position))")
                                .font(.caption.weight(.medium)).padding(.horizontal, 8).padding(.vertical, 4)
                                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6)).padding(9)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if movie.canResume {
                            GeometryReader { geo in
                                Rectangle().fill(Color.orangeRed).frame(width: geo.size.width * movie.progress)
                            }.frame(height: 4)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.rule))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hovered = $0 }.accessibilityLabel((movie.canResume ? "Resume " : "Play ") + movie.title)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(episodeLabel ?? movie.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle).help(movie.path.lastPathComponent)
                    Text("\(movie.path.pathExtension.uppercased())  ·  \(Format.bytes(movie.bytes))")
                        .font(.system(size: 12)).foregroundStyle(Color.muted)
                }
                Spacer()
                Menu { actions } label: { Image(systemName: "ellipsis").frame(width: 26, height: 21) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Video options")
            }
        }
        .contextMenu { actions }
    }

    @ViewBuilder private var actions: some View {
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
        if let title = movie.selection.title { Button("Show title details") { model.open(title) } }
        Divider()
        Button("Remove from library…", role: .destructive, action: remove)
    }
}

private struct LocalThumbnail: View {
    let movie: LocalMovie
    var showName: String?
    @State private var still: CGImage?

    var body: some View {
        ZStack {
            if let still {
                GeometryReader { geo in
                    Image(decorative: still, scale: 1).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                }.clipped()
            } else {
                Artwork(url: movie.selection.title?.background, symbol: showName == nil ? "film" : "tv", fallbackName: showName)
            }
        }
        .allowsHitTesting(false)
        .task(id: movie.path) {
            still = nil
            let asset = AVURLAsset(url: movie.path)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 730, height: 410)
            let time = CMTime(seconds: movie.canResume ? movie.position : 4, preferredTimescale: 600)
            if let result = try? await generator.image(at: time), !Task.isCancelled { still = result.image }
        }
    }
}
