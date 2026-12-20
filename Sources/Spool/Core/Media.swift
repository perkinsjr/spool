import Foundation

enum MediaKind: String, Codable, CaseIterable, Sendable {
    case movie, series, archive

    var name: String {
        switch self {
        case .movie: "Movies"
        case .series: "TV Shows"
        case .archive: "Internet Archive"
        }
    }
}

struct Title: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let kind: MediaKind
    let name: String
    var year = ""
    var rating = ""
    var genres: [String] = []
    var runtime = ""
    var overview = ""
    var released: Date?

    // Catalog dates are calendar days. Keep midnight UTC on the same day in every time zone.
    static func releaseDay(_ value: String) -> Date? {
        let iso = Date.ISO8601FormatStyle().year().month().day()
        let day = String(value.prefix(10))
        guard let date = try? Date(day, strategy: iso), date.formatted(iso) == day else { return nil }
        return date
    }

    var releaseLabel: String {
        released?.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: .gmt)) ?? year
    }

    var poster: URL? {
        if kind == .archive {
            return URL(string: "https://archive.org/services/img/\(id)")
        }
        return URL(string: "https://images.metahub.space/poster/small/\(id)/img")
    }
    var background: URL? {
        if kind == .archive { return poster }
        return URL(string: "https://images.metahub.space/background/medium/\(id)/img")
    }
    var length: String {
        guard runtime.hasSuffix(" min"), let minutes = Int(runtime.dropLast(4)), minutes >= 60 else { return runtime }
        return "\(minutes / 60)h" + (minutes % 60 > 0 ? " \(minutes % 60)m" : "")
    }
    var key: String { "\(kind.rawValue):\(id)" }

    static let spotlight: [Title] = [
        Title(id: "tt15239678", kind: .movie, name: "Dune: Part Two", year: "2024", rating: "8.4",
              genres: ["Sci-Fi", "Adventure"], runtime: "166 min",
              overview: "Paul Atreides joins Chani and the Fremen in a fight for Arrakis. To stop a future only he can see, he must choose between love and destiny."),
        Title(id: "tt11280740", kind: .series, name: "Severance", year: "2022–", rating: "8.6",
              genres: ["Drama", "Mystery"], runtime: "50 min",
              overview: "Mark’s team at Lumon has no memory of life outside the office. A meeting with a former colleague starts to unravel the divide."),
        Title(id: "tt1856101", kind: .movie, name: "Blade Runner 2049", year: "2017", rating: "8.0",
              genres: ["Sci-Fi", "Drama"], runtime: "164 min",
              overview: "A discovery on a remote farm sends Officer K across a ruined landscape in search of a blade runner who vanished three decades ago."),
        Title(id: "tt0816692", kind: .movie, name: "Interstellar", year: "2014", rating: "8.7",
              genres: ["Sci-Fi", "Adventure"], runtime: "169 min",
              overview: "As crops fail across Earth, a former pilot leaves his family to lead a mission beyond the solar system in search of a new home."),
    ]
}

struct Episode: Identifiable, Hashable, Codable, Sendable {
    let season: Int
    let number: Int
    let name: String
    var id: String { "\(season):\(number)" }
    var code: String { String(format: "S%02dE%02d", season, number) }
    var label: String { name.isEmpty ? code : "\(code)  ·  \(name)" }

    private static let marker = try! NSRegularExpression(
        pattern: #"(?i)(?:^|[^a-z0-9])(?:s([0-9]{1,4})[ ._-]*e|([0-9]{1,4})x)([0-9]{1,4})(?:[^0-9]|$)"#
    )

    /// Keep the prefix for identifying locally imported shows. Prefer the actual file over a folder tag.
    static func match(in text: String) -> (episode: Episode, prefix: String)? {
        guard let match = marker.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let s = Range(match.range(at: 1), in: text) ?? Range(match.range(at: 2), in: text),
              let n = Range(match.range(at: 3), in: text), let season = Int(text[s]), let number = Int(text[n]),
              season < 1000, let range = Range(match.range, in: text) else { return nil }
        return (Episode(season: season, number: number, name: ""), String(text[..<range.lowerBound]))
    }

    static func parse(_ file: String) -> Episode? {
        match(in: file.leaf)?.episode ?? match(in: file)?.episode
    }

    func matches(file: String) -> Bool { Self.parse(file)?.id == id }
}

struct TitleDetails: Sendable {
    var title: Title
    var episodes: [Episode] = []
    var cast: [String] = []
    var directors: [String] = []
    var seasons: [Int] { Set(episodes.map(\.season)).sorted { ($0 == 0 ? Int.max : $0) < ($1 == 0 ? Int.max : $1) } }
}

struct Selection: Hashable, Codable, Sendable {
    var title: Title?
    var episode: Episode?
    var filename: String?
    var displayName: String? {
        guard let title else { return nil }
        return [title.name, episode?.code].compactMap { $0 }.joined(separator: "  ·  ")
    }
}

struct SpoolError: LocalizedError, Equatable, Sendable {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

extension String {
    /// Some providers echo a signed URL as an item's display name.
    func containsPrivateLinkOrKey(_ key: String? = nil) -> Bool {
        let decoded = removingPercentEncoding ?? self
        if let key, !key.isEmpty, contains(key) || decoded.contains(key) { return true }
        return decoded.range(of: #"(?i)https?://|(?:^|[?&\s])(?:token|access_token|api_key|signature|sig)=|^bearer\s+"#,
                             options: .regularExpression) != nil
    }

    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var leaf: String {
        replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? ""
    }
    var fileExtension: String { (leaf as NSString).pathExtension.lowercased() }
    var isVideo: Bool { MediaFiles.videos.contains(fileExtension) }
    var isSubtitle: Bool { MediaFiles.subtitles.contains(fileExtension) }
    var cleanFilename: String {
        let invalid = CharacterSet.controlCharacters.union(.init(charactersIn: "/:\\\u{202a}\u{202b}\u{202c}\u{202d}\u{202e}\u{2066}\u{2067}\u{2068}\u{2069}"))
        var safe = leaf.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: ".")))
        guard !safe.isEmpty else { return "Download" }
        if safe.utf8.count > 220 {
            let ext = (safe as NSString).pathExtension
            safe = (safe as NSString).deletingPathExtension
            while safe.utf8.count > 192 { safe.removeLast() }
            if !ext.isEmpty && ext.utf8.count <= 24 { safe += "." + ext }
        }
        return safe
    }
}

enum MediaFiles {
    static let videos: Set<String> = ["mp4","m4v","mov","mkv","webm","avi","mpg","mpeg","ts","m2ts","mts","ogv","ogm","flv","wmv","vob","3gp","mxf","divx","m2v","rmvb"]
    static let subtitles: Set<String> = ["srt","vtt","ass","ssa","sub","sup","smi","idx"]
}

enum Format {
    static func bytes(_ count: Int64) -> String {
        guard count > 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    static func time(_ interval: Double) -> String {
        let value = interval.isFinite ? Int(max(0, min(interval, 31_536_000))) : 0
        if value >= 3600 {
            return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
        }
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

enum SourceInput: Hashable, Sendable {
    case magnet(String)
    case direct(URL)
    case torrent(URL)

    var typeName: String {
        switch self {
        case .magnet: "Magnet"
        case .direct: "Direct link"
        case .torrent: "Torrent file"
        }
    }

    var hash: String? {
        guard case let .magnet(link) = self else { return nil }
        return URLComponents(string: link)?.queryItems?.compactMap { part -> String? in
            guard part.name.lowercased() == "xt", let value = part.value?.lowercased(), value.hasPrefix("urn:btih:") else { return nil }
            return String(value.dropFirst(9))
        }.first
    }

    static func parse(_ input: String) throws -> Self {
        let value = input.trimmed
        if value.lowercased().hasPrefix("magnet:?") {
            let source = SourceInput.magnet(value)
            guard let hash = source.hash, validHash(hash),
                  !value.contains(where: { $0.isNewline }) else {
                throw SpoolError("This magnet link needs a valid BitTorrent info hash.")
            }
            return source
        }
        if validHash(value) { return .magnet("magnet:?xt=urn:btih:\(value)") }
        guard let url = URL(string: value), url.isWebLink else {
            throw SpoolError("Paste a magnet, a torrent hash, or an HTTP or HTTPS file link.")
        }
        return url.pathExtension.lowercased() == "torrent" ? .torrent(url) : .direct(url)
    }

    /// Keep pasted URLs, local paths, and malformed magnets out of remote title searches.
    static func isTitleSearch(_ input: String, key: String? = nil) -> Bool {
        let text = input.trimmed
        guard UUID(uuidString: text) == nil, !text.containsPrivateLinkOrKey(key) else { return false }
        guard !text.isEmpty, !validHash(text), !text.contains("://"),
              !text.hasPrefix("/"), !text.hasPrefix("~/") else { return false }
        return text.range(of: #"(?i)^(?:https?|file|magnet|ftp|data|smb|urn):"#, options: .regularExpression) == nil
    }

    static func validHash(_ value: String) -> Bool {
        value.range(of: "^(?:[a-fA-F0-9]{40}|[A-Za-z2-7]{32})$", options: .regularExpression) != nil && !value.contains(where: \.isNewline)
    }
}

extension URL {
    var isWebLink: Bool {
        ["http", "https"].contains(scheme?.lowercased()) && host?.isEmpty == false && user == nil && password == nil
    }
}

struct Release: Identifiable, Sendable {
    let input: SourceInput
    let name: String
    var filename: String? = nil
    var quality: String = ""
    var size: String = ""
    var seeders: Int? = nil
    var provider: String = ""
    var id: SourceInput { input }
    var rank: Int {
        switch quality {
        case "4K": 4
        case "1080p": 3
        case "720p": 2
        case "480p": 1
        default: 0
        }
    }

    static func quality(in text: String) -> String {
        let lower = text.lowercased()
        if lower.contains("2160") || lower.contains("4k") { return "4K" }
        for size in ["1080", "720", "480"] where lower.contains(size) { return size + "p" }
        return ""
    }
}
