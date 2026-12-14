import Foundation
import Testing
@testable import Spool

@Test func privateInputStaysOutOfSearch() {
    for value in ["https://user:pass@example.org/film?token=private", "magnet:?xt=broken",
                  "  FILE:///Users/test/Movies/Test.mp4", "ftp://example.org/film.mp4",
                  "  /Volumes/Media/TV", "~/Movies/Test.mp4", String(repeating: "a", count: 40)] {
        #expect(!SourceInput.isTitleSearch(value))
    }
    for title in ["Dune: Part Two", "Big Buck Bunny", "Severance", "Episode 1"] {
        #expect(SourceInput.isTitleSearch(title))
    }
}

@Test func sourceParsing() throws {
    let hash = String(repeating: "c", count: 40)
    #expect(try SourceInput.parse(hash).hash == hash)
    #expect(try SourceInput.parse(" magnet:?xt=urn:btih:\(hash)&dn=Source+Name  ").hash == hash)
    #expect(try SourceInput.parse("https://example.org/t.torrent?foo=1").typeName == "Torrent file")
    #expect(try SourceInput.parse("https://example.org/clip.mp4?key=a+b").typeName == "Direct link")
    for input in ["abc", "magnet:?xt=urn:btih:broken", "file:///etc/hosts", "https://foo:secret@example.com/a", "abc://a"] {
        #expect(throws: SpoolError.self) { try SourceInput.parse(input) }
    }
    let release = try #require(Catalog.parseRelease([
        "infoHash": hash, "title": "Title.S01E01.4K\n👤 52 💾 3.1 GB ⚙️ Archive", "name": "Torrentio\n4k",
        "behaviorHints": ["filename":"season/film.mkv"]]))
    #expect(release.name == "Title.S01E01.4K")
    #expect(release.quality == "4K")
    #expect(release.seeders == 52)
    #expect(release.size == "3.1 GB")
    #expect(release.provider == "Archive")
    #expect(release.filename == "film.mkv")
    #expect(Catalog.parseRelease(["infoHash":hash,"name":"1080p","title":"From a 4K scan"])?.quality == "1080p")
    #expect(Catalog.parseRelease(["infoHash":hash,"behaviorHints":["filename":"Video.2160p.mkv"]])?.quality == "4K")
    #expect(Catalog.parseRelease(["url":"https://bad.invalid","title":"bogus"]) == nil)
}

@Test func seasonPackRequiresDistinctVideoMatches() {
    let first = Selection(episode: Episode(season: 1, number: 1, name: "First"), filename: "First.mkv")
    let second = Selection(episode: Episode(season: 1, number: 2, name: "Second"), filename: "Second.mkv")
    var pack = CloudItem(id: CloudID(kind: .torrent, number: 12), name: "Collection", available: true,
                         files: [CloudFile(id: 4, name: "unlabelled.mkv", size: 10)])
    #expect(pack.automaticFile(for: first, among: [first, second]) == nil)
    pack.files = [CloudFile(id: 7, name: "folder/First.mkv", size: 20)]
    #expect(pack.automaticFile(for: first, among: [first, second])?.id == 7)
    #expect(pack.automaticFile(for: second, among: [first, second]) == nil)
    #expect(pack.automaticFile(for: first, among: [first, Selection(episode: second.episode, filename: "FIRST.MKV")]) == nil)
}

@Test func episodeSelection() {
    let episode = Episode(season: 2, number: 3, name: "Example")
    #expect(episode.matches(file: "Show - 2x03 - main.mkv"))
    #expect(!episode.matches(file: "Show.S02E30.mkv"))
    #expect(!episode.matches(file: "Show.S12E03.mkv"))
    let main = CloudFile(id: 0, name: "Show.S02E03.mkv", size: 100)
    let wrong = CloudFile(id: 4, name: "Show.S02E04.mkv", size: 100)
    let sample = CloudFile(id: 3, name: "Show.S02E03.sample.mp4", size: 5)
    var pack = CloudItem(id: CloudID(kind: .torrent, number: 1), name: "Season 2", available: true, files: [wrong, sample, main])
    #expect(pack.automaticFile(for: Selection()) == nil)
    #expect(pack.automaticFile(for: Selection(episode: episode)) == main)
    #expect(pack.automaticFile(for: Selection(filename: "show.s02e04.mkv")) == wrong)
    pack.files = [wrong]
    #expect(pack.automaticFile(for: Selection(episode: episode)) == nil)
    pack.files = [CloudFile(id: 4, name: "Show_S02_E04.mkv", size: 100)]
    #expect(pack.automaticFile(for: Selection(episode: episode, filename: "Show_S02_E04.mkv")) == nil)
    #expect(Episode.parse("Video.1920x1080.mkv") == nil)
    #expect(episode.matches(file: "Title_S2_E003_1080p.mkv"))
    pack.files = [sample, main]
    #expect(pack.automaticFile(for: Selection()) == main)
    pack.files = [CloudFile(id: 1, name: "show.mkv", size: 30, infected: true)]
    #expect(pack.automaticFile(for: Selection()) == nil)
    pack.files = [main]
    pack.airlocked = true
    #expect(!pack.ready)
}

@Test func fileSafety() {
    #expect("../../../../Videos\\file.mp4".cleanFilename == "file.mp4")
    #expect("/.hidden\u{202e}.mkv".cleanFilename == "hidden_.mkv")
    #expect(!"test.mp4.app".isVideo)
    #expect("folder/Film.MKV".isVideo)
    #expect((String(repeating: "🎥", count: 300) + ".mp4").cleanFilename.utf8.count <= 220)
    #expect(!URL(string:"https://archive.org.attacker.org/example.mkv")!.isPublicMedia)
    #expect(!URL(string:"https://archive.org/signed.mkv?token=secret")!.isPublicMedia)
    #expect(URL(string:"https://dn801203.us.archive.org/0/items/test/test.mp4")!.isPublicMedia)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["SPOOL_LIVE"] == "1"))
func realCatalogAndPublicSources() async throws {
    let catalog = Catalog()
    async let movies = catalog.browse(.movie, search: "Dune")
    async let shows = catalog.browse(.series, search: "Severance")
    async let archive = catalog.browse(.archive, search: "Big Buck Bunny")
    async let torrents = catalog.releases(Catalog.openFilms[0], episode: nil)
    async let popular = catalog.browse(.movie)
    let (films, series, originals, links, top) = try await (movies, shows, archive, torrents, popular)
    #expect(films.contains { $0.id == "tt15239678" })
    #expect(top.count >= 6)
    let show = try #require(series.first { $0.id == "tt11280740" })
    let details = try await catalog.details(show)
    #expect(details.episodes.contains { $0.season == 1 && $0.number == 1 })
    #expect(links.contains { $0.input.hash != nil })
    let item = try #require(originals.first { $0.id == "BigBuckBunny_328" })
    let files = try await catalog.releases(item, episode: nil)
    #expect(files.contains { $0.input.typeName == "Torrent file" })
    #expect(files.contains { if case .direct(let url) = $0.input { return url.isPublicMedia }; return false })
    print("Live catalog: \(films.count) films, \(series.count) shows, \(details.episodes.count) episodes, \(links.count) torrent sources, \(files.count) Archive options.")
}
