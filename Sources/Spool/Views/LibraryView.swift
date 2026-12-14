import AVFoundation
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var filter = "All"
    @State private var sort = "Recently added"
    @State private var removing: LocalMovie?
    private var movies: [LocalMovie] {
        var movies = model.state.movies
        if filter == "In progress" { movies = movies.filter(\.canResume) }
        if filter == "Watched" { movies = movies.filter(\.finished) }
        switch sort {
        case "Title": movies.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case "Last played": movies.sort { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
        case "File size": movies.sort { $0.bytes > $1.bytes }
        default: break
        }
        return movies
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                PageHeading(title: "On My Mac") {
                    Button { model.showFolder() } label: { Label("Open folder", systemImage: "folder") }
                        .buttonStyle(ActionStyle(.plain, compact: true))
                    Button { model.chooseMedia(videoOnly: true) } label: { Label("Add videos", systemImage: "plus") }
                        .buttonStyle(ActionStyle(.secondary, compact: true))
                }
                if model.state.movies.isEmpty {
                    EmptyPanel(icon: "play.rectangle.on.rectangle", title: "Your local library",
                               description: "Saved videos appear here. Drop a video into Spool or add files from your Mac to watch offline.",
                               button: "Choose videos") { model.chooseMedia(videoOnly: true) }
                } else {
                    HStack(spacing: 8) {
                        ForEach(["All", "In progress", "Watched"], id: \.self) { option in
                            ChoicePill(title: option, selected: filter == option) { filter = option }
                        }
                        Spacer()
                        ValueMenu(value: sort) {
                            ForEach(["Recently added", "Last played", "Title", "File size"], id: \.self) { option in
                                Button(option) { sort = option }
                            }
                        }
                    }
                    if movies.isEmpty {
                        EmptyPanel(icon: "play.rectangle", title: "No videos here yet", description: "Change the filter to see your full library.", button: "Show all") { filter = "All" }
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 234, maximum: 385), spacing: 19, alignment: .top)], spacing: 25) {
                            ForEach(movies) { movie in
                                MovieTile(movie: movie) { removing = movie }
                            }
                        }
                    }
                }
            }.padding(.horizontal, 32).padding(.bottom, 35)
        }
        .alert("Remove from your library?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { if let removing { model.removeMovie(removing) } }
        } message: { Text("Spool will forget this video and its playback position. The file stays on your Mac.") }
    }
}

private struct MovieTile: View {
    @Environment(AppModel.self) private var model
    @State private var hovered = false
    @State private var still: CGImage?
    var movie: LocalMovie
    let remove: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { model.play(movie) } label: {
                Rectangle().fill(Color.plate)
                    .aspectRatio(16/9, contentMode: .fit)
                    .overlay {
                        if let still {
                            GeometryReader { geo in
                                Image(decorative: still, scale: 1).resizable().scaledToFill()
                                    .frame(width: geo.size.width, height: geo.size.height)
                            }.clipped()
                        } else {
                            Artwork(url: movie.selection.title?.background, symbol: "film")
                        }
                    }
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
            }.buttonStyle(.plain).onHover { hovered = $0 }.accessibilityLabel((movie.canResume ? "Resume " : "Play ") + movie.title)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(movie.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle).help(movie.path.lastPathComponent)
                    Text("\(movie.path.pathExtension.uppercased())  ·  \(Format.bytes(movie.bytes))")
                        .font(.system(size: 12)).foregroundStyle(Color.muted)
                }
                Spacer()
                Menu { actions } label: { Image(systemName: "ellipsis").frame(width: 26, height: 21) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Video options")
            }
        }
        .contextMenu { actions }
        .task(id: movie.path) {
            guard still == nil else { return }
            let asset = AVURLAsset(url: movie.path)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 730, height: 410)
            let time = CMTime(seconds: movie.canResume ? movie.position : 4, preferredTimescale: 600)
            if let result = try? await generator.image(at: time), !Task.isCancelled { still = result.image }
        }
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
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([movie.path]) }
        if let title = movie.selection.title { Button("Show title details") { model.open(title) } }
        Divider()
        Button("Remove from library…", role: .destructive, action: remove)
    }
}
