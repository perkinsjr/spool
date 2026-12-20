import ImageIO
import SwiftUI

private actor ArtworkCache {
    static let shared = ArtworkCache()
    private let memory = NSCache<NSURL, CGImage>()
    private let session: URLSession
    private var loading = [URL: Task<CGImage?, Never>]()

    init() {
        let config = URLSessionConfiguration.default
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "app.spool.mac", isDirectory: true)
            .appendingPathComponent("Artwork", isDirectory: true)
        config.urlCache = URLCache(memoryCapacity: 6_000_000, diskCapacity: 220_000_000, directory: directory)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 18
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        session = URLSession(configuration: config, delegate: SafeRedirect(), delegateQueue: nil)
        memory.totalCostLimit = 100 * 1024 * 1024
    }

    func load(_ url: URL) async -> CGImage? {
        guard url.scheme == "https", url.isWebLink else { return nil }
        if let hit = memory.object(forKey: url as NSURL) { return hit }
        if let existing = loading[url] { return await existing.value }
        let session = session
        let task = Task<CGImage?, Never> {
            guard let (data, response) = try? await session.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let maximum = url.path.contains("background") ? 2200 : 580
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximum, kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary)
        }
        loading[url] = task
        let image = await task.value
        if let image {
            memory.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height)
        }
        loading[url] = nil
        return image
    }
}

struct Artwork: View {
    var url: URL?
    var symbol = "film"
    var showFallback = true
    var fallbackName: String?
    @State private var image: CGImage?
    @State private var failed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if showFallback {
                    Rectangle().fill(LinearGradient(colors: [.raised, .plate], startPoint: .topLeading, endPoint: .bottomTrailing))
                    if failed || url == nil {
                        if let fallbackName {
                            let hue = Double(fallbackName.utf8.reduce(0) { ($0 * 31 + Int($1)) % 360 }) / 360
                            let shade = Color(hue: hue, saturation: 0.44, brightness: 0.44)
                            LinearGradient(colors: [shade, Color.plate], startPoint: .topLeading, endPoint: .bottomTrailing)
                            VStack(spacing: 15) {
                                Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(.white.opacity(0.55))
                                Text(fallbackName).font(.system(size: min(18, geometry.size.width * 0.115), weight: .bold, design: .serif))
                                    .multilineTextAlignment(.center).lineLimit(4).minimumScaleFactor(0.74)
                            }.padding(10)
                        } else {
                            Image(systemName: symbol).font(.system(size: min(28, geometry.size.width * 0.34)))
                                .foregroundStyle(Color.muted.opacity(0.75))
                        }
                    }
                }
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                        .transition(.opacity)
                }
            }.frame(width: geometry.size.width, height: geometry.size.height)
        }
        .clipped().accessibilityHidden(true)
        .task(id: url) {
            image = nil
            failed = false
            guard let url else { return }
            let next = await ArtworkCache.shared.load(url)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { image = next; failed = next == nil }
        }
    }
}

struct PosterCard: View {
    @Environment(AppModel.self) private var model
    @State private var hovered = false
    @FocusState private var focus: Target?
    private enum Target { case title, bookmark }
    private var highlighted: Bool { hovered || focus != nil }
    var title: Title
    var showDate = false
    var airing: AiredEpisode?
    private var label: String {
        guard let airing else { return "\(title.name) \(title.year)" }
        return "\(title.name) · \(airing.episode.label) · \(airing.aired.formatted(date: .abbreviated, time: .omitted))"
    }

    var body: some View {
        Button { model.open(title, episode: airing?.episode) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Rectangle().fill(Color.plate).aspectRatio(2/3, contentMode: .fit)
                    .overlay { Artwork(url: title.poster, symbol: title.kind == .series ? "tv" : "film", fallbackName: title.name) }
                    .overlay {
                        if highlighted {
                            LinearGradient(colors: [.black.opacity(0.45), .clear, .clear], startPoint: .top, endPoint: .bottom)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.white.opacity(highlighted ? 0.53 : 0.09), lineWidth: highlighted ? 1.5 : 1))
                Text(title.name).font(.system(size: 14.5, weight: .semibold)).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
                HStack(spacing: 5) {
                    let date = airing?.label ?? (showDate ? title.releaseLabel : title.year)
                    Text(date.isEmpty ? (title.kind == .archive ? "Archive" : (title.kind == .movie ? "Movie" : "TV Show")) : date)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if airing == nil, !title.rating.isEmpty, title.rating != "0" {
                        Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(Color(red: 1, green: 0.75, blue: 0.28))
                        Text(title.rating)
                    }
                }.font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.muted).padding(.top, 4)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focus, equals: .title)
        .help(label)
        .accessibilityLabel(label)
        .overlay(alignment: .topTrailing) {
            let saved = model.watching(title)
            if highlighted || saved {
                let action = saved ? "Remove from Watchlist" : "Add to Watchlist"
                Button { model.toggleWatchlist(title) } label: {
                    Image(systemName: saved ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(saved ? Color.orangeRed : .white)
                        .frame(width: 32, height: 32).background(.black.opacity(0.72), in: Circle())
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).focused($focus, equals: .bookmark)
                    .help(action).accessibilityLabel("\(action) · \(title.name)").padding(7)
            }
        }
        .onHover { hovered = $0 }
        .contextMenu {
            Button("Show downloads") { model.open(title, episode: airing?.episode) }
            Button(model.watching(title) ? "Remove from Watchlist" : "Add to Watchlist") { model.toggleWatchlist(title) }
        }
    }
}

struct PosterGrid: View {
    let titles: [Title]
    let columns: Int
    var firstRowOnly = false
    var order = MediaSort.popular
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: SpoolLayout.posterGap, alignment: .top), count: columns),
                  alignment: .leading, spacing: 24) {
            ForEach(order.titles(titles).prefix(firstRowOnly ? columns : titles.count), id: \.key) { title in
                PosterCard(title: title, showDate: order.byDate)
            }
        }
    }
}

struct Placeholders: View {
    var columns: Int
    var body: some View {
        HStack(spacing: SpoolLayout.posterGap) {
            ForEach(0..<columns, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 12) {
                    RoundedRectangle(cornerRadius: 11).fill(Color.plate).aspectRatio(2/3, contentMode: .fit)
                    RoundedRectangle(cornerRadius: 5).fill(Color.plate).frame(width: 94, height: 13)
                    RoundedRectangle(cornerRadius: 5).fill(Color.plate).frame(width: 52, height: 10)
                }
            }
        }.accessibilityLabel("Loading titles")
    }
}
