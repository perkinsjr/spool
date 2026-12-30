import Foundation

/// Snapshot the file named in the confirmation. A missing file, directory, link,
/// or a replacement at the same path can still be forgotten, but never trashed.
struct LocalVideoFile: Equatable {
    private let path: URL
    private let volume: UInt64
    private let inode: UInt64
    private let size: Int64
    private let modified: Date

    init?(_ movie: LocalMovie) {
        let url = movie.path
        guard url.isFileURL, !url.path.utf8.contains(0), url.lastPathComponent.isVideo,
              let info = try? FileManager.default.attributesOfItem(atPath: url.path),
              info[.type] as? FileAttributeType == .typeRegular,
              let volume = info[.systemNumber] as? NSNumber, let inode = info[.systemFileNumber] as? NSNumber,
              let size = info[.size] as? NSNumber, let modified = info[.modificationDate] as? Date,
              movie.bytes == 0 || movie.bytes == size.int64Value else { return nil }
        self.path = url
        self.volume = volume.uint64Value
        self.inode = inode.uint64Value
        self.size = size.int64Value
        self.modified = modified
    }

    func verifiedPath(for movie: LocalMovie) throws -> URL {
        guard Self(movie) == self else {
            throw SpoolError("The file changed or is unavailable. Check it in Finder before trying again.")
        }
        return path
    }
}

extension LocalMovie {
    var isReadable: Bool { path.isFileURL && FileManager.default.isReadableFile(atPath: path.path) }

    func matches(_ term: String) -> Bool {
        term.isEmpty || title.localizedCaseInsensitiveContains(term) ||
            path.lastPathComponent.localizedCaseInsensitiveContains(term) ||
            playbackTitle.localizedCaseInsensitiveContains(term)
    }

    var playbackTitle: String {
        guard let (show, episode) = LocalLibrary.identify(self) else { return title }
        return "\(show)  ·  \(episode.label)"
    }
}

struct LocalEpisode: Identifiable {
    let movie: LocalMovie
    let episode: Episode
    var id: UUID { movie.id }
    var label: String {
        episode.name.trimmed.isEmpty ? "Episode \(episode.number)" : "E\(episode.number)  ·  \(episode.name)"
    }
}

struct LocalSeason: Identifiable {
    let number: Int
    let episodes: [LocalEpisode]
    var id: Int { number }
    var name: String { number == 0 ? "Specials" : "Season \(number)" }
    var playLabel: String { number == 0 ? "Play specials" : "Play Season \(number)" }

    var count: Int { Set(episodes.map(\.episode.number)).count }
    var watched: Int { Set(episodes.filter(\.movie.finished).map(\.episode.number)).count }

    func isQueued(in ids: Set<UUID>) -> Bool {
        Set(episodes.filter { ids.contains($0.id) }.map(\.episode.number)).count == count
    }

    /// Keep every copy in the grid. For playback, prefer one readable file per episode.
    func playlist(from first: LocalEpisode? = nil) -> [LocalMovie] {
        var chosen = [LocalEpisode]()
        for item in episodes.drop(while: { first != nil && $0.id != first?.id }) {
            if let previous = chosen.last, previous.episode.number == item.episode.number {
                if !previous.movie.isReadable && item.movie.isReadable { chosen[chosen.count - 1] = item }
            } else {
                chosen.append(item)
            }
        }
        return chosen.map(\.movie)
    }
}

struct LocalShow: Identifiable {
    let id: String
    let name: String
    let title: Title?
    let seasons: [LocalSeason]
    var movies: [LocalMovie] { seasons.flatMap { $0.episodes.map(\.movie) } }
    var count: Int { seasons.reduce(0) { $0 + $1.count } }

    var seasonSummary: String {
        guard seasons.count > 1 else { return seasons.first?.name ?? "" }
        let specials = seasons.last?.number == 0
        let count = seasons.count - (specials ? 1 : 0)
        let label = count == 1 ? seasons[0].name : "\(count) seasons"
        return specials ? "\(label) + Specials" : label
    }

    func preferredSeason(for filter: LocalLibrary.Filter) -> Int? {
        let matching = seasons.filter { $0.episodes.contains { filter.includes($0.movie) } }
        let inProgress = matching.flatMap(\.episodes).filter { filter.includes($0.movie) && $0.movie.canResume }
            .max { ($0.movie.lastPlayed ?? .distantPast) < ($1.movie.lastPlayed ?? .distantPast) }
        return inProgress?.episode.season ?? matching.first?.number ?? seasons.first?.number
    }
}

/// A projection of existing library entries. No files or saved selections are changed.
struct LocalLibrary {
    enum Filter: String, CaseIterable {
        case all = "All", inProgress = "In progress", watched = "Watched"
        func includes(_ movie: LocalMovie) -> Bool {
            switch self {
            case .all: true
            case .inProgress: movie.canResume
            case .watched: movie.finished
            }
        }
    }

    enum Entry: Identifiable {
        case video(LocalMovie)
        case show(LocalShow)

        var id: String {
            switch self {
            case .video(let movie): movie.id.uuidString
            case .show(let show): show.id
            }
        }
        var name: String {
            switch self {
            case .video(let movie): movie.title
            case .show(let show): show.name
            }
        }
        var movies: [LocalMovie] {
            switch self {
            case .video(let movie): [movie]
            case .show(let show): show.movies
            }
        }
        var title: Title? {
            switch self {
            case .video(let movie): movie.selection.title
            case .show(let show): show.title
            }
        }
    }

    let entries: [Entry]

    init(_ movies: [LocalMovie]) {
        // Merge imports with a catalog show only when the name identifies a single series.
        var names = [String: Set<String>]()
        var titles = [String: Title]()
        for movie in movies {
            guard let title = movie.selection.title, title.kind == .series, titles[title.key] == nil else { continue }
            titles[title.key] = title
            names[Self.cleanName(title.name).lowercased(), default: []].insert(title.key)
        }
        var groups = [String: [LocalEpisode]]()
        var labels = [String: String]()
        var order = [String]()
        var standalone = [String: LocalMovie]()
        for movie in movies {
            guard let (name, episode) = Self.identify(movie) else {
                let key = movie.id.uuidString
                standalone[key] = movie
                order.append(key)
                continue
            }
            let key: String
            if let title = movie.selection.title {
                key = title.key
            } else {
                let normalized = Self.cleanName(name).lowercased()
                let matches = names[normalized]
                key = (matches?.count == 1 ? matches?.first : nil) ?? "local:\(normalized)"
            }
            if groups[key] == nil {
                order.append(key)
                labels[key] = titles[key]?.name ?? name
            }
            groups[key, default: []].append(LocalEpisode(movie: movie, episode: episode))
        }

        entries = order.compactMap { key in
            if let movie = standalone[key] { return .video(movie) }
            guard let episodes = groups[key], let name = labels[key] else { return nil }
            let bySeason = Dictionary(grouping: episodes, by: \.episode.season)
            let seasons = bySeason.map { number, videos in
                LocalSeason(number: number, episodes: videos.sorted { $0.episode.number < $1.episode.number })
            }.sorted { ($0.number == 0 ? Int.max : $0.number) < ($1.number == 0 ? Int.max : $1.number) }
            return .show(LocalShow(id: key, name: name, title: titles[key], seasons: seasons))
        }
    }

    func show(_ id: String?) -> LocalShow? {
        guard let id, case .show(let show) = entries.first(where: { $0.id == id }) else { return nil }
        return show
    }

    func visible(filter: Filter, sort: MediaSort) -> [Entry] {
        let matches = filter == .all ? entries : entries.filter { $0.movies.contains(where: filter.includes) }
        switch sort {
        case .played:
            func last(_ entry: Entry) -> Date { entry.movies.compactMap(\.lastPlayed).max() ?? .distantPast }
            return matches.sorted { last($0) > last($1) }
        case .size:
            func size(_ entry: Entry) -> Double { entry.movies.reduce(0) { $0 + Double($1.bytes) } }
            return matches.sorted { size($0) > size($1) }
        default: return sort.ordered(matches, name: \.name, title: \.title)
        }
    }

    private static func cleanName(_ text: String) -> String {
        text.replacingOccurrences(of: #"[._\s]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .init(charactersIn: " -–—·["))
    }

    static func identify(_ movie: LocalMovie) -> (String, Episode)? {
        let title = movie.selection.title
        if let title {
            guard title.kind == .series else { return nil }
            if let episode = movie.selection.episode { return (title.name, episode) }
        }
        let stem = movie.path.deletingPathExtension().lastPathComponent
        let localName = stem.replacingOccurrences(
            of: #"(?i)\bseason[ ._-]*(\d{1,3})[ ._-]+ep(?:isode)?[ ._-]*(\d{1,4})\b"#,
            with: "S$1E$2", options: .regularExpression
        )
        let tag = Episode.match(in: localName)
        let folder = movie.path.deletingLastPathComponent()
        let parent = folder.lastPathComponent
        let seasonFolder = parent.range(of: #"(?i)^(?:season[ ._-]*|s)[0-9]{1,3}$"#, options: .regularExpression) != nil

        var episode = movie.selection.episode ?? tag?.episode
        if episode == nil, seasonFolder,
           let season = Int(parent.filter(\.isNumber)),
           let start = stem.range(of: #"(?i)^(?:e(?:p(?:isode)?)?[ ._-]*)?[0-9]{1,3}(?=$|[ ._-])"#, options: .regularExpression),
           let number = Int(stem[start].filter(\.isNumber)) {
            episode = Episode(season: season, number: number, name: "")
        }
        guard let episode else { return nil }
        if let title { return (title.name, episode) }
        // Don't mistake common dimensions like 640x480 for a local episode.
        if episode.season >= 100 && episode.number >= 100 { return nil }
        var name = cleanName(tag?.prefix ?? "")
        if name.isEmpty {
            let showFolder = seasonFolder ? folder.deletingLastPathComponent() : folder
            name = cleanName(showFolder.lastPathComponent)
            guard !["/", "spool", "movies", "videos", "downloads", "desktop", "tv shows"].contains(name.lowercased()),
                  showFolder.standardizedFileURL != FileManager.default.homeDirectoryForCurrentUser else { return nil }
        }
        return name.isEmpty ? nil : (name, episode)
    }
}
