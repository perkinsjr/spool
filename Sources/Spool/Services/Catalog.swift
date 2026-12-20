import Foundation

/// The catalog and the stream provider only receive search terms and public title IDs.
/// Neither has access to a TorBox credential.
struct Catalog: Sendable {
    let session: URLSession
    init(session: URLSession = HTTP.publicSession) { self.session = session }

    static let openFilms = [
        Title(id: "tt1254207", kind: .movie, name: "Big Buck Bunny", year: "2008", genres: ["Animation"], runtime: "10 min"),
        Title(id: "tt1727587", kind: .movie, name: "Sintel", year: "2010", genres: ["Animation"], runtime: "15 min"),
        Title(id: "tt2285752", kind: .movie, name: "Tears of Steel", year: "2012", genres: ["Sci-Fi"], runtime: "12 min")
    ]

    func browse(_ kind: MediaKind, search: String = "", genre: String = "", skip: Int = 0) async throws -> [Title] {
        if kind == .archive { return try await archiveSearch(search, skip: skip) }
        return try await page(CatalogFeed(kind: kind, genre: genre), search: search, skip: skip).titles
    }

    func page(_ feed: CatalogFeed, search: String = "", skip: Int = 0) async throws -> CatalogPage {
        let kind = feed.kind
        let query = search.trimmed
        var parts: [String] = []
        if !query.isEmpty { parts.append("search=\(query.asComponent)") }
        if let year = feed.year { parts.append("genre=\(year)") }
        else if !feed.genre.isEmpty { parts.append("genre=\(feed.genre.asComponent)") }
        if skip > 0 { parts.append("skip=\(skip)") }
        let args = parts.isEmpty ? "" : "/" + parts.joined(separator: "&")
        let endpoint = feed.year == nil ? "top" : "year"
        let url = "https://v3-cinemeta.strem.io/catalog/\(kind.rawValue)/\(endpoint)\(args).json"
        let root = try await json(url)
        guard let items = root["metas"] as? [[String: Any]] else { throw SpoolError("No catalog data was available.") }
        var ids = Set<String>()
        var titles = [Title]()
        var episodes = [AiredEpisode]()
        for item in items {
            guard var title = Self.title(item, kind: kind) else { continue }
            let videos = item["videos"] as? [[String: Any]] ?? []
            if kind == .series, title.released == nil,
               let premiere = videos.first(where: { Self.episode($0)?.id == "1:1" }) {
                title.released = Title.releaseDay(Self.string(premiere["released"] ?? premiere["firstAired"]))
            }
            guard feed.matches(title), ids.insert(title.id).inserted else { continue }
            titles.append(title)
            if kind == .series, query.isEmpty, feed.genre.isEmpty {
                for video in videos {
                    guard let episode = Self.episode(video),
                          let date = AiredEpisode.timestamp(Self.string(video["released"] ?? video["firstAired"])) else { continue }
                    episodes.append(AiredEpisode(show: title, episode: episode, aired: date))
                }
            }
        }
        if !query.isEmpty, skip == 0, kind == .movie {
            for film in Self.openFilms where film.name.localizedCaseInsensitiveContains(query) && !titles.contains(where: { $0.id == film.id }) {
                titles.insert(film, at: 0)
            }
        }
        return CatalogPage(titles: titles, episodes: episodes, count: items.count,
                           hasMore: (root["hasMore"] as? Bool) ?? (items.count >= 25))
    }

    private static func episode(_ video: [String: Any]) -> Episode? {
        guard let season = video["season"] as? Int, (0...999).contains(season),
              let number = (video["episode"] ?? video["number"]) as? Int, (0...9999).contains(number) else { return nil }
        return Episode(season: season, number: number, name: (video["name"] ?? video["title"]) as? String ?? "")
    }

    func details(_ title: Title) async throws -> TitleDetails {
        if title.kind == .archive { return TitleDetails(title: title) }
        let root = try await json("https://v3-cinemeta.strem.io/meta/\(title.kind.rawValue)/\(title.id.asComponent).json")
        guard let meta = root["meta"] as? [String: Any], let detail = Self.title(meta, kind: title.kind), detail.id == title.id else {
            throw SpoolError("Couldn’t find details for this title.")
        }
        let videos = meta["videos"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        let episodes = videos.compactMap(Self.episode).filter { seen.insert($0.id).inserted }
            .sorted { ($0.season, $0.number) < ($1.season, $1.number) }
        return TitleDetails(title: detail, episodes: episodes, cast: meta["cast"] as? [String] ?? [], directors: meta["director"] as? [String] ?? [])
    }

    static func title(_ raw: [String: Any], kind: MediaKind) -> Title? {
        guard let id = raw["id"] as? String, id.range(of: "^tt[0-9]+$", options: .regularExpression) != nil,
              let name = raw["name"] as? String, !name.isEmpty else { return nil }
        return Title(id: id, kind: kind, name: name, year: string(raw["releaseInfo"] ?? raw["year"]),
                     rating: string(raw["imdbRating"]), genres: (raw["genres"] ?? raw["genre"]) as? [String] ?? [],
                     runtime: string(raw["runtime"]), overview: string(raw["description"]),
                     released: Title.releaseDay(string(raw["released"])))
    }

    static func openSources(for title: Title) -> [Release] {
        guard title.kind == .movie, let open = openFilms.first(where: { $0.id == title.id }) else { return [] }
        let slug = open.name.lowercased().replacingOccurrences(of: " ", with: "-")
        var releases = [Release(input: .torrent(URL(string: "https://webtorrent.io/torrents/\(slug).torrent")!),
                                name: "\(open.name) · Blender Open Movie", provider: "WebTorrent")]
        if open.id == "tt1254207" {
            releases.insert(Release(input: .direct(URL(string: "https://media.w3.org/2010/05/bunny/movie.mp4")!),
                                    name: "Big Buck Bunny.mp4", filename: "Big Buck Bunny.mp4",
                                    size: Format.bytes(249224577), provider: "W3C"), at: 0)
        }
        return releases
    }

    func releases(_ title: Title, episode: Episode?) async throws -> [Release] {
        if title.kind == .archive { return try await archiveReleases(title) }
        guard title.kind == .movie || episode != nil else { return [] }
        let suffix = episode.map { ":\($0.id)" } ?? ""
        let root = try await json("https://torrentio.strem.fun/stream/\(title.kind.rawValue)/\(title.id.asComponent)\(suffix).json")
        guard let streams = root["streams"] as? [[String: Any]] else { throw SpoolError("The source index didn’t respond as expected.") }
        var seen = Set<SourceInput>()
        return streams.compactMap(Self.parseRelease).filter { seen.insert($0.id).inserted }
    }

    static func parseRelease(_ item: [String: Any]) -> Release? {
        guard let hash = item["infoHash"] as? String, SourceInput.validHash(hash) else { return nil }
        let text = string(item["title"])
        let filename = (item["behaviorHints"] as? [String: Any])?["filename"] as? String
        let title = text.split(separator: "\n").first.map(String.init) ?? filename ?? "Torrent"
        let size = text.firstCapture(#"💾\s*([0-9.,]+\s*[kmgt]i?b)"#) ?? ""
        let seeders = text.firstCapture(#"👤\s*([0-9]+)"#).flatMap(Int.init)
        let provider = text.firstCapture(#"⚙️?\s*([^\n]+)"#)?.trimmed ?? "Torrentio"
        let quality = [string(item["name"]), filename?.leaf ?? "", title].lazy
            .map(Release.quality(in:)).first { !$0.isEmpty } ?? ""
        return Release(input: .magnet("magnet:?xt=urn:btih:\(hash.lowercased())"), name: title,
                       filename: filename?.leaf, quality: quality,
                       size: size, seeders: seeders, provider: provider)
    }

    private func archiveSearch(_ term: String, skip: Int) async throws -> [Title] {
        let words = term.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
        var q = "mediatype:movies AND (collection:feature_films OR collection:classic_tv OR collection:animationandcartoons OR collection:opensource_movies) AND NOT access-restricted-item:true"
        if !words.isEmpty { q += " AND title:(\"\(words)\")" }
        let url = "https://archive.org/advancedsearch.php?q=\(q.asComponent)&fl%5B%5D=identifier,title,year,date&sort%5B%5D=downloads%20desc&rows=30&page=\(1 + skip / 30)&output=json"
        let root = try await json(url)
        guard let result = root["response"] as? [String: Any], let items = result["docs"] as? [[String: Any]] else {
            throw SpoolError("Internet Archive couldn’t return the results.")
        }
        return items.compactMap { row in
            guard let id = row["identifier"] as? String, Self.safeIdentifier(id),
                  let title = row["title"] as? String else { return nil }
            return Title(id: id, kind: .archive, name: title, year: Self.string(row["year"]),
                         released: Title.releaseDay(Self.string(row["date"])))
        }
    }

    private func archiveReleases(_ title: Title) async throws -> [Release] {
        guard Self.safeIdentifier(title.id) else { throw SpoolError("Invalid Internet Archive item.") }
        let root = try await json("https://archive.org/metadata/\(title.id)")
        guard let files = root["files"] as? [[String: Any]] else { return [] }
        let server = Self.string(root["server"] ?? root["d1"])
        let dir = Self.string(root["dir"])
        let validServer = server.range(of: #"^[A-Za-z0-9.-]+\.archive\.org$"#, options: .regularExpression) != nil
        let base = validServer && dir.hasSuffix("/items/\(title.id)") && dir.hasPrefix("/") && !dir.contains("..")
            ? "https://\(server)\(dir)" : "https://archive.org/download/\(title.id)"
        return files.compactMap { file -> Release? in
            guard let name = file["name"] as? String, name.isVideo || name.fileExtension == "torrent",
                  !["true","1"].contains(Self.string(file["private"]).lowercased()),
                  !name.split(separator: "/").contains("..") else { return nil }
            let path = name.components(separatedBy: "/").map(\.asComponent).joined(separator: "/")
            guard let url = URL(string: "\(base)/\(path)") else { return nil }
            let isTorrent = name.fileExtension == "torrent"
            let bytes = Int64(Self.string(file["size"])) ?? 0
            let height = Self.string(file["height"])
            let quality = height.isEmpty ? Release.quality(in: name) : height + "p"
            return Release(input: isTorrent ? .torrent(url) : .direct(url), name: name.leaf,
                           filename: isTorrent ? nil : name.leaf, quality: quality,
                           size: isTorrent ? "" : Format.bytes(bytes), provider: "Internet Archive")
        }.sorted { $0.rank > $1.rank }
    }

    private func json(_ location: String) async throws -> [String: Any] {
        guard let url = URL(string: location) else { throw SpoolError("The search couldn’t be encoded.") }
        let (data, response) = try await session.data(from: url)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SpoolError("\(url.host ?? "This service") is unavailable. Try again later.")
        }
        guard let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SpoolError("\(url.host ?? "This service") returned an unexpected response.")
        }
        return result
    }

    private static func string(_ value: Any?) -> String {
        (value as? String) ?? (value as? NSNumber)?.stringValue ?? ""
    }
    private static func safeIdentifier(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.-]*$"#, options: .regularExpression) != nil
    }
}
