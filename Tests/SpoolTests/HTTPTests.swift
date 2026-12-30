import Foundation
import Testing
@testable import Spool

private struct Reply: Sendable {
    var code = 200
    var headers = ["Content-Type":"application/json"]
    var data: Data

    init(_ text: String, code: Int = 200, headers: [String:String]? = nil) {
        self.data = Data(text.utf8)
        self.code = code
        if let headers { self.headers = headers }
        self.headers["Content-Length"] = "\(data.count)"
    }
}

/// Only used in the serialized suite below. No request in these tests reaches the network.
private final class MockProtocol: URLProtocol, @unchecked Sendable {
    /// A nil reply leaves the connection open until the client cancels it.
    typealias Handler = @Sendable (URLRequest, String) throws -> Reply?
    nonisolated(unsafe) static var handle: Handler?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            var data = request.httpBody ?? Data()
            if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count <= 0 { break }
                    data.append(contentsOf: buffer.prefix(count))
                }
            }
            let handler = try #require(Self.handle)
            guard let reply = try handler(request, String(decoding: data, as: UTF8.self)) else { return }
            let response = HTTPURLResponse(url: request.url!, statusCode: reply.code, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply.data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}

    static func config() -> URLSessionConfiguration {
        let c = HTTP.configuration()
        c.protocolClasses = [MockProtocol.self]
        return c
    }
}

private let testKey = "not-a-real-token+&"
private let testHash = String(repeating: "b", count: 40)
private let cloudJSON = #"{"id":7,"name":"Film","size":6,"created_at":"2026","progress":1,"download_state":"uploading","download_speed":0,"download_present":true,"download_finished":true,"files":[{"id":0,"name":"Film/Film.mkv","size":6}]}"#

private func ok(_ data: String) -> Reply {
    Reply(#"{"success":true,"error":null,"data":\#(data)}"#)
}

private func api() -> TorBox {
    let session = URLSession(configuration: MockProtocol.config())
    return TorBox(session: session, publicSession: session)
}

private func tempFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SpoolTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

@Suite(.serialized) struct HTTPTests {
    /// Exercise the app model, real TorBox client, transfer delegate and library together.
    /// Only the HTTP responses and credential store are substituted.
    @Test(arguments: [false, true]) @MainActor func connectedTransferToDisk(cleanup: Bool) async throws {
        let folder = try tempFolder()
        let credential = MemoryKey()
        let model = AppModel(service: api(), credentials: credential,
                             fileDownload: FileDownload(configuration: { MockProtocol.config() }),
                             store: LibraryStore(directory: folder))
        model.state.folder = folder
        defer {
            model.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
        MockProtocol.handle = { request, body in
            let url = try #require(request.url)
            if url.host == "store-001.enam.tb-cdn.io" {
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                #expect(url.scheme == "https")
                #expect(url.query == "signature=expiring&token=\(testKey.asComponent)")
                return Reply("abcdef", headers: ["Content-Type": "video/x-matroska"])
            }
            #expect(url.host == "api.torbox.app")
            switch url.lastPathComponent {
            case "me": return ok(#"{"id":23}"#)
            case "createtorrent": return ok(#"{"torrent_id":7}"#)
            case "createwebdownload": return ok(#"{"webdownload_id":7}"#)
            case "mylist": return ok("[\(cloudJSON)]")
            case "myitem": return ok(cloudJSON)
            case "requestdl": return ok(#""https://store-001.enam.tb-cdn.io/file?signature=expiring&token=\#(testKey.asComponent)""#)
            case "controltorrent", "controlwebdownload":
                #expect(cleanup)
                let torrent = url.lastPathComponent == "controltorrent"
                #expect(url.path == (torrent ? "/v1/api/torrents/controltorrent" : "/v1/api/webdl/controlwebdownload"))
                #expect(url.query == nil && request.httpMethod == "POST")
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(testKey)")
                #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
                let json = try #require(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
                #expect(json.count == 2 && json["operation"] as? String == "delete")
                #expect(json[torrent ? "torrent_id" : "webdl_id"] as? Int == 7)
                let saved = try LibraryStore(directory: folder).load()
                let movie = try #require(saved.movies.first { $0.origin?.item.kind == (torrent ? .torrent : .web) })
                #expect(try Data(contentsOf: movie.path) == Data("abcdef".utf8))
                return torrent ? ok("null") : Reply(#"{"success":true}"#)
            default: throw SpoolError("Unexpected call")
            }
        }
        try await model.connect(testKey, remember: true)
        #expect(!model.autoDeleteFromTorBox)
        model.autoDeleteFromTorBox = cleanup
        #expect(credential.read() == testKey)
        let sources: [SourceInput] = [.magnet("magnet:?xt=urn:btih:\(testHash)"),
                                      .direct(URL(string: "https://source.example/redirect?token=private")!)]
        for (index, input) in sources.enumerated() {
            let release = Release(input: input, name: "Example film")
            try await model.submit(Submission(release: release, selection: Selection()), automatic: true)
            let deadline = Date(timeIntervalSinceNow: 3)
            while (model.state.movies.count <= index || !model.deleting.isEmpty) && Date() < deadline {
                try await Task.sleep(for: .milliseconds(20))
                if !model.refreshing && !model.pending.isEmpty { await model.refreshCloud() }
            }
            #expect(model.state.movies.count == index + 1)
            let id = try #require(model.state.movies.first?.origin?.item)
            #expect(model.cloud.contains { $0.id == id } == !cleanup)
        }
        let library = try model.store.load()
        #expect(library.pending.isEmpty && library.transfers.isEmpty)
        #expect(Set(library.movies.compactMap(\.origin?.item.kind)) == Set(CloudKind.allCases))
        #expect(Set(library.movies.map(\.path.lastPathComponent)) == ["Film.mkv", "Film (2).mkv"])
        for movie in library.movies { #expect(try Data(contentsOf: movie.path) == Data("abcdef".utf8)) }
        let serialized = try String(contentsOf: model.store.file, encoding: .utf8)
        for secret in [testKey, testKey.asComponent, "tb-cdn", "signature=expiring", "token=private", testHash] {
            #expect(!serialized.contains(secret))
        }
    }

    @Test func deletionRequiresPositiveIDAndTorBoxSuccess() async throws {
        let client = api()
        MockProtocol.handle = { _, _ in
            Issue.record("Invalid item IDs must never reach the control endpoint")
            return ok("null")
        }
        await #expect(throws: SpoolError.self) { try await client.delete(CloudID(kind: .torrent, number: 0), key: testKey) }
        MockProtocol.handle = { _, _ in Reply(#"{"success":false,"error":"FAILED","detail":"\#(testKey)"}"#) }
        await #expect(throws: BoxError.self) { try await client.delete(CloudID(kind: .web, number: 7), key: testKey) }
    }

    @Test func rateLimitingRespectsRetryAfter() async throws {
        let service = api()
        MockProtocol.handle = { _, _ in
            Reply(#"{"success":false,"error":"RATE_LIMIT_EXCEEDED"}"#, code: 429, headers: ["Retry-After":"30"])
        }
        await #expect(throws: BoxError.self) { try await service.account(testKey) }
        MockProtocol.handle = { _, _ in
            Issue.record("Another request was sent during the rate limit")
            return ok(#"{"id":23}"#)
        }
        do {
            _ = try await service.account(testKey)
            Issue.record("The rate limit was ignored")
        } catch let error as BoxError {
            #expect(error.status == 429 && (1...30).contains(error.delay))
        }
    }

    @Test func torBoxContract() async throws {
        MockProtocol.handle = { request, body in
            let url = try #require(request.url)
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(url.host == "api.torbox.app")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(testKey)")
            #expect(!url.absoluteString.contains(testKey.asComponent))
            switch url.path {
            case "/v1/api/user/me": return ok(#"{"id":23,"email":"viewer@example.org"}"#)
            case "/v1/api/torrents/createtorrent":
                #expect(request.httpMethod == "POST")
                #expect(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
                #expect(body.contains("name=\"magnet\"\r\n\r\nmagnet:?xt=urn:btih:\(testHash)\r\n"))
                #expect(body.contains("name=\"allow_zip\"\r\n\r\nfalse\r\n"))
                return ok(#"{"torrent_id":7}"#)
            case "/v1/api/webdl/createwebdownload":
                #expect(request.httpMethod == "POST")
                #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
                #expect(body == "link=https%3A%2F%2Fexample.org%2Ffilm.mp4%3Fa%3D1%2B2%26b%3D3")
                return ok(#"{"webdownload_id":8}"#)
            case "/v1/api/torrents/checkcached":
                #expect(query.contains(URLQueryItem(name: "format", value: "list")))
                return ok("[{\"hash\":\"\(testHash)\"}]")
            case "/v1/api/torrents/myitem":
                #expect(query.contains(URLQueryItem(name: "id", value: "7")))
                return ok(cloudJSON)
            case "/v1/api/webdl/mylist":
                #expect(query.contains(URLQueryItem(name: "bypass_cache", value: "true")))
                return ok("[\(cloudJSON)]")
            default: throw SpoolError("Unexpected path")
            }
        }
        let service = api()
        let user = try await service.account(testKey)
        #expect(user.id == 23)
        let torrent = try await service.add(.magnet("magnet:?xt=urn:btih:\(testHash)"), key: testKey)
        #expect(torrent == CloudID(kind: .torrent, number: 7))
        let web = try await service.add(.direct(URL(string:"https://example.org/film.mp4?a=1+2&b=3")!), key: testKey)
        #expect(web == CloudID(kind: .web, number: 8))
        let hits = try await service.cached([testHash], key: testKey)
        #expect(hits == [testHash])
        let result = try await service.item(torrent, key: testKey)
        #expect(result.ready)
        #expect(result.files.first?.leaf == "Film.mkv")
        let page = try await service.page(.web, offset: 0, limit: 100, key: testKey)
        #expect(page.first?.id == CloudID(kind: .web, number: 7))
    }

    @Test func deviceAuthorization() async throws {
        MockProtocol.handle = { request, body in
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            if request.url?.lastPathComponent == "start" {
                #expect(request.url?.query == "app=Spool")
                return ok(#"{"device_code":"one-time","code":"123456","expires_in":600,"interval":5,"verification_url_complete":"https://torbox.app/oauth/device?code=123456"}"#)
            }
            #expect(body.contains(#""device_code":"one-time""#))
            return Reply(#"{"success":false,"error":"DEVICE_CODE_NOT_USED","data":null}"#, code: 400)
        }
        let service = api()
        let grant = try await service.startDevice()
        #expect(grant.url?.host == "torbox.app")
        #expect(try await service.redeemDevice(grant) == nil)
        MockProtocol.handle = { _,_ in ok(#"{"access_token":"mock-key","token_type":"Bearer"}"#) }
        #expect(try await service.redeemDevice(grant) == "mock-key")
    }

    @Test func torrentFile() async throws {
        MockProtocol.handle = { request, body in
            if request.url?.host == "source.example" {
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                return Reply("d4:infod4:name1:aee")
            }
            #expect(body.contains("name=\"file\"; filename=\"media.torrent\"\r\nContent-Type: application/x-bittorrent\r\n\r\nd4:infod4:name1:aee\r\n"))
            return ok(#"{"torrent_id":9}"#)
        }
        let service = api()
        let created = try await service.add(.torrent(URL(string: "https://source.example/t.torrent")!), key: testKey)
        #expect(created.number == 9)
    }

    @Test func downloadLink() async throws {
        MockProtocol.handle = { request, _ in
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            let url = try #require(request.url)
            let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            #expect(query.contains(URLQueryItem(name: "token", value: testKey)))
            #expect(query.contains(URLQueryItem(name: "file_id", value: "0")))
            let parameter = url.path.contains("webdl") ? "web_id" : "torrent_id"
            #expect(query.contains(URLQueryItem(name: parameter, value: "3")))
            return ok(#""https://nexus.erth.tb-cdn.earth/temporary""#)
        }
        for kind in CloudKind.allCases {
            let id = RemoteFileID(user: 1, item: CloudID(kind: kind, number: 3), file: 0)
            #expect(try await api().link(id, key: testKey).host == "nexus.erth.tb-cdn.earth")
        }
    }

    @Test func signedLinksOnTorBoxOnly() async throws {
        let file = RemoteFileID(user: 1, item: CloudID(kind: .torrent, number: 3), file: 0)
        let key = "test-only-example"
        let tail = "/dl/\(key)/example%2Ffile?token=\(key)&s=%2B%3D%26+%2F&v=1&v=2"
        for suffix in ["torbox.app", "tb-cdn.cx", "tb-cdn.io", "tb-cdn.pw", "tb-cdn.sh", "tb-cdn.st", "tb-cdn.to", "tb-cdn.earth"] {
            let signed = "https://store-001.enam.\(suffix)\(tail)"
            MockProtocol.handle = { _,_ in ok("\"\(signed)\"") }
            #expect(try await api().link(file, key: key).absoluteString == signed)
        }
        let secure = try TorBoxFileLink.resolve("  http://download.torbox.app:80\(tail)\r\n")
        #expect(secure.absoluteString == "https://download.torbox.app\(tail)")
        for target in ["https://not-torbox.app", "https://other.invalid", "https://tb-cdn.to.bad.invalid",
                       "https://store.tb-cdn.io@outside.invalid", "https://user:pass@store.tb-cdn.cx",
                       "https://127.0.0.1", "https://store.tb-cdn.st:8443", "file:///tmp", "ftp://store.tb-cdn.io",
                       "https://store..tb-cdn.earth", "https://outside.invalid%2F.store.torbox.app"] {
            MockProtocol.handle = { _,_ in ok("\"\(target)\(tail)\"") }
            do {
                _ = try await api().link(file, key: key)
                Issue.record("Unexpected download destination accepted")
            } catch let error as SpoolError {
                #expect(!error.message.contains(key))
                #expect(!error.message.contains(target))
            }
        }
    }

    @Test func fileRedirectsProtectTorBoxLinks() throws {
        var request = URLRequest(url: URL(string: "https://store-02.wnam.tb-cdn.sh/transfer")!)
        for header in ["Authorization", "Cookie", "Referer", "Proxy-Authorization"] {
            request.setValue("fixture", forHTTPHeaderField: header)
        }
        request.setValue("bytes=250-", forHTTPHeaderField: "Range")
        let next = try #require(FileDownload.redirected(request, torBox: true))
        #expect(next.value(forHTTPHeaderField: "Range") == "bytes=250-")
        for header in ["Authorization", "Cookie", "Referer", "Proxy-Authorization"] {
            #expect(next.value(forHTTPHeaderField: header) == nil)
        }
        for value in ["https://cdn.example.com/file?signature=keep-private", "http://store.tb-cdn.io/file",
                      "https://evil.invalid/?url=torbox.app", "https://user@store.tb-cdn.cx/file"] {
            request.url = URL(string: value)
            #expect(FileDownload.redirected(request, torBox: true) == nil)
        }
        request.url = URL(string: "https://ia.example.org/file.mp4")
        #expect(FileDownload.redirected(request, torBox: false)?.url == request.url)
    }

    @Test @MainActor func failedLinkCanBeVerifiedWithoutSavingOrRestarting() async throws {
        let folder = try tempFolder()
        let receiver = FileDownload(configuration: { MockProtocol.config() })
        let model = AppModel(service: api(), credentials: MemoryKey(), fileDownload: receiver, store: LibraryStore(directory: folder))
        defer {
            model.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
        let origin = RemoteFileID(user: 23, item: CloudID(kind: .torrent, number: 7), file: 0)
        let transfer = Transfer(origin: origin, filename: "Film.mkv", expectedSize: 21_270_484_415, folder: folder,
                                selection: Selection(), phase: .failed, problem: "Previous link failure")
        model.state.transfers = [transfer]
        try Data("partial".utf8).write(to: transfer.temporary)
        MockProtocol.handle = { request, _ in
            switch request.url?.lastPathComponent {
            case "me": return ok(#"{"id":23}"#)
            case "mylist": return ok("[]")
            case "requestdl": return ok(#""https://store.enam.tb-cdn.io/clip?token=\#(testKey.asComponent)""#)
            case "clip":
                #expect(request.value(forHTTPHeaderField: "Range") == "bytes=0-0")
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                return Reply("a", code: 206, headers:["Content-Range": "bytes 0-0/21270484415", "Content-Type": "video/x-matroska"])
            default: throw SpoolError("Unexpected call")
            }
        }
        try await model.connect(testKey, remember: true)
        try await model.checkLink(transfer)
        #expect(model.state.transfers.first?.phase == .paused)
        #expect(model.state.transfers.first?.problem == nil)
        #expect(model.running.isEmpty)
        #expect(try Data(contentsOf: transfer.temporary) == Data("partial".utf8))
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(transfer.filename).path))
        let url = URL(string: "https://store.enam.tb-cdn.io/clip")!
        await #expect(throws: SpoolError.self) { try await receiver.checkTorBoxFile(url, expectedSize: 8) }
    }

    @Test func errorsDoNotLeakTokens() async throws {
        MockProtocol.handle = { _,_ in Reply(#"{"success":false,"error":"BAD_TOKEN","detail":"\#(testKey)"}"#, code: 401) }
        do {
            _ = try await api().account(testKey)
            Issue.record("Invalid key accepted")
        } catch {
            #expect(!HTTP.friendly(error).contains(testKey))
            #expect((error as? BoxError)?.status == 401)
        }
    }

    @Test func echoedCredentialsAndSignedLinksStayPrivate() async throws {
        let privateURL = "https://edge.tb-cdn.io/\(testKey.asComponent)/Movie.mkv?sig=private"
        MockProtocol.handle = { request, _ in
            if request.url?.lastPathComponent == "me" { return ok(#"{"id":20,"email":"\#(testKey)"}"#) }
            let entry = #"{"id":7,"name":"\#(privateURL)","download_state":"\#(testKey)","created_at":"token=private","files":[{"id":3,"name":"\#(privateURL)","size":12},{"id":4,"name":"\#(testKey.asComponent).mp4","size":8}]}"#
            return request.url?.lastPathComponent == "myitem" ? ok(entry) : ok("[\(entry)]")
        }
        let service = api()
        #expect(try await service.account(testKey).email == nil)
        let batch = try await service.page(.web, offset: 0, limit: 1, key: testKey)
        let web = try #require(batch.first)
        #expect(web.name == "Web download 7" && web.state == "Preparing" && web.createdAt.isEmpty)
        #expect(web.files.map(\.leaf) == ["File 3.mkv", "File 4.mp4"])
        #expect(try await service.item(web.id, key: testKey) == web)
        #expect(!HTTP.friendly(BoxError(code: "SECRET_1234", status: 400)).contains("SECRET_1234"))
        for input in [testKey, testKey.asComponent, privateURL.asComponent, "token=private", "Bearer abc", UUID().uuidString] {
            #expect(!SourceInput.isTitleSearch(input, key: testKey))
        }
    }

    @Test func privateURLsCannotBeWrittenToLibrary() throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LibraryStore(directory: folder)
        let origin = RemoteFileID(user: 1, item: CloudID(kind: .web, number: 1), file: 4)
        let link = URL(string: "https://edge.tb-cdn.io/signed.mkv?token=private")!
        var state = LibraryState()
        state.transfers.append(Transfer(origin: origin, publicSource: link, filename: "Film.mkv",
                                        expectedSize: 18, folder: folder, selection: Selection()))
        #expect(throws: SpoolError.self) { try store.write(state) }
        state.transfers[0].origin = nil
        #expect(throws: SpoolError.self) { try store.write(state) }
        #expect(!FileManager.default.fileExists(atPath: store.file.path))
    }

    @Test func resumptionAndFilenameCollision() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let transfer = Transfer(filename: "../Film.mkv", expectedSize: 6, folder: folder, selection: Selection())
        let other = folder.appendingPathComponent("Film.mkv")
        try Data("old".utf8).write(to: other)
        try Data("abc".utf8).write(to: transfer.temporary)
        MockProtocol.handle = { request, _ in
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.value(forHTTPHeaderField: "Range") == "bytes=3-")
            return Reply("def", code: 206, headers:["Content-Range":"bytes 3-5/6", "Content-Type":"video/x-matroska"])
        }
        let receiver = FileDownload(configuration: { MockProtocol.config() })
        let saved = try await receiver.fetch(URL(string:"https://cdn.example/temporary")!, transfer: transfer) { _ in }
        #expect(saved.lastPathComponent == "Film (2).mkv")
        #expect(try Data(contentsOf: saved) == Data("abcdef".utf8))
        #expect(try Data(contentsOf: other) == Data("old".utf8))
        #expect(!FileManager.default.fileExists(atPath: transfer.temporary.path))
    }

    @Test func badFileResponses() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let transfer = Transfer(filename:"Film.mkv", expectedSize: 6, folder: folder, selection: Selection())
        let receiver = FileDownload(configuration: { MockProtocol.config() })
        for reply in [Reply("failed",code:403), Reply("a",headers:["Content-Type":"video/mp4"]),
                      Reply("def",code:206,headers:["Content-Range":"bytes 3-5/6"]),
                      Reply("<html>",headers:["Content-Type":"text/html"])] {
            MockProtocol.handle = { _,_ in reply }
            await #expect(throws: SpoolError.self) {
                try await receiver.fetch(URL(string:"https://cdn.example/file")!, transfer: transfer) { _ in }
            }
            #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("Film.mkv").path))
        }
    }
}

private final class RecordedCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var requests = [String]()
    func add(_ request: String) { lock.withLock { requests.append(request) } }
    var all: [String] { lock.withLock { requests } }
}

extension HTTPTests {
    @MainActor @Test func seasonPackToDiskAndUncachedOptIn() async throws {
        let folder = try tempFolder()
        let model = AppModel(catalog: Catalog(session: URLSession(configuration: MockProtocol.config())),
                             service: api(), credentials: MemoryKey(),
                             fileDownload: FileDownload(configuration: { MockProtocol.config() }),
                             store: LibraryStore(directory: folder))
        model.state.folder = folder
        defer {
            model.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
        let title = Title(id: "tt123", kind: .series, name: "Fixture")
        let episodes = (1...6).map { Episode(season: 2, number: $0, name: "Episode \($0)") }
        let season = Season(TitleDetails(title: title, episodes: episodes.reversed() + [
            episodes[0], Episode(season: 0, number: 1, name: "Special"), Episode(season: 1, number: 1, name: "Other")
        ]), number: 2)
        #expect(season.episodes == episodes)
        let calls = RecordedCalls()
        let other = String(repeating: "c", count: 40)
        let low = String(repeating: "d", count: 40)
        let cold = String(repeating: "e", count: 40)
        let pack = #"""
        {"id":77,"name":"Season 2","hash":"\#(testHash)","download_present":true,"files":[
          {"id":3,"name":"Fixture.S01E01.mkv","size":6},
          {"id":4,"name":"Fixture.S02E01.sample.mp4","size":6},
          {"id":5,"name":"Fixture.S02E01.mkv","size":6},
          {"id":6,"name":"Fixture.S02E02.mkv","size":6},
          {"id":7,"name":"Fixture.S02E03.mkv","size":6}]}
        """#
        MockProtocol.handle = { request, body in
            let url = try #require(request.url)
            if url.host == "torrentio.strem.fun" {
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                let path = url.deletingPathExtension().lastPathComponent
                calls.add(path)
                let number = try #require(path.split(separator: ":").last.flatMap { Int($0) })
                func stream(_ hash: String, _ quality: String, _ seeds: Int = 1) -> String {
                    #"{"name":"\#(quality)","title":"Fixture\n👤 \#(seeds)","infoHash":"\#(hash)","behaviorHints":{"filename":"Fixture.S02E0\#(number).mkv"}}"#
                }
                let entries: [String]
                switch number {
                case 1: entries = [stream(other,"1080p",99),stream(testHash,"1080p")]
                case 2: entries = [stream(cold,"1080p",90),stream(testHash,"1080p")]
                case 3: entries = [stream(cold,"1080p"),stream(low,"720p")]
                case 4: return Reply("{}",code: 503)
                default: entries = []
                }
                return Reply(#"{"streams":[\#(entries.joined(separator: ","))]}"#)
            }
            if url.host == "edge.tb-cdn.io" {
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                calls.add("file-" + url.lastPathComponent)
                return Reply("abcdef", headers: ["Content-Type": "video/x-matroska"])
            }
            #expect(url.host == "api.torbox.app")
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            switch url.lastPathComponent {
            case "me": return ok(#"{"id":23}"#)
            case "mylist":
                return ok(url.path.contains("torrents") && calls.all.contains("cached") ? "[\(pack)]" : "[]")
            case "myitem": return ok(query.contains(URLQueryItem(name: "id",value: "77")) ? pack : #"{"id":78,"name":"Third"}"#)
            case "checkcached":
                let hashes = query.first { $0.name == "hash" }?.value?.components(separatedBy: ",") ?? []
                #expect(Set(hashes).count == hashes.count)
                #expect(hashes.contains(testHash) && hashes.contains(cold))
                return ok(#"[{"hash":"\#(testHash.uppercased())"},{"hash":"\#(other)"},{"hash":"\#(low)"}]"#)
            case "createtorrent":
                #expect(!body.contains("as_queued"))
                if body.contains(testHash) {
                    #expect(body.contains("name=\"add_only_if_cached\"\r\n\r\ntrue\r\n"))
                    calls.add("cached")
                    return ok(#"{"torrent_id":77}"#)
                }
                #expect(body.contains(cold) && !body.contains("add_only_if_cached"))
                calls.add("uncached")
                return ok(#"{"torrent_id":78}"#)
            case "requestdl":
                let id = try #require(query.first { $0.name == "file_id" }?.value)
                return ok(#""https://edge.tb-cdn.io/files/\#(id)""#)
            default: throw SpoolError("Unexpected season call")
            }
        }
        try await model.connect(testKey, remember: true)
        let origin = RemoteFileID(user: 23, item: CloudID(kind: .torrent, number: 99), file: 3)
        model.state.transfers.append(Transfer(origin: origin, filename: "Fifth.mkv", expectedSize: 6, folder: folder,
                                               selection: Selection(title: title, episode: episodes[4]), phase: .paused))
        let scan = try await model.scanSeason(season) { _ in }
        #expect(Set(calls.all) == Set([1,2,3,4,6].map { "tt123:2:\($0)" }))
        let plan = scan.plan(quality: "1080p")
        #expect(plan.cachedOnly)
        #expect(plan.rows.map(\.status) == [.cached, .cached, .notCached, .failed, .existing, .unavailable])
        let ids = Set(episodes.map(\.id))
        #expect(plan.count == 2 && plan.groups(for: ids).count == 1)
        #expect(plan.groups(for: ids)[0].map(\.selection.filename) == ["Fixture.S02E01.mkv","Fixture.S02E02.mkv"])
        #expect(scan.plan(quality: "720p").count == 1)
        #expect(scan.plan(quality: "4K").count == 0)
        let mixed = scan.plan(quality: "1080p", cachedOnly: false)
        #expect(mixed.rows.map(\.status) == [.cached,.cached,.uncached,.failed,.existing,.unavailable])
        #expect(mixed.count == 3 && mixed.groups(for: ids).count == 2)
        #expect(try await model.submitSeason(plan, automatic: true, progress: { _ in }) == 2)
        let deadline = Date(timeIntervalSinceNow: 4)
        while model.state.movies.count < 2 && Date() < deadline {
            try await Task.sleep(for: .milliseconds(15))
            if !model.refreshing { await model.refreshCloud() }
        }
        #expect(Set(calls.all.filter { $0.hasPrefix("file-") }) == ["file-5","file-6"])
        #expect(Set(model.state.movies.compactMap { $0.selection.episode?.number }) == [1,2])
        #expect(model.pending.isEmpty)
        #expect(try await model.submitSeason(plan, automatic: true, progress: { _ in }) == 0)
        #expect(try await model.submitSeason(mixed, automatic: false, progress: { _ in }) == 1)
        #expect(calls.all.filter { $0 == "cached" }.count == 1)
        #expect(calls.all.filter { $0 == "uncached" }.count == 1)
        let stored = try model.store.load()
        #expect(stored.pending.count == 1 && stored.pending[0].selection.episode == episodes[2])
        #expect(stored.pending.first?.automatic == false)
        let json = try String(contentsOf: model.store.file, encoding: .utf8)
        #expect(!json.contains(testKey) && !json.contains(testHash) && !json.contains(cold))
        model.disconnect()
        try await model.connect(testKey, remember: true)
        await #expect(throws: SpoolError.self) { try await model.submitSeason(plan, automatic: true, progress: { _ in }) }
    }
}

extension HTTPTests {
    @MainActor @Test func expiredSeasonPackRetriesOnlyCachedAlternatives() async throws {
        let folder = try tempFolder()
        let model = AppModel(service: api(), credentials: MemoryKey(), store: LibraryStore(directory: folder))
        defer { model.disconnect(); try? FileManager.default.removeItem(at: folder) }
        let calls = RecordedCalls()
        let alternate = String(repeating: "a", count: 40)
        let cold = String(repeating: "c", count: 40)
        let unrelated = String(repeating: "d", count: 40)
        MockProtocol.handle = { request, body in
            let url = try #require(request.url)
            switch url.lastPathComponent {
            case "me": return ok(#"{"id":23}"#)
            case "mylist": return ok(url.path.contains("torrents") ? #"[{"id":91},{"id":92}]"# : "[]")
            case "createtorrent":
                #expect(body.contains("name=\"add_only_if_cached\"\r\n\r\ntrue\r\n"))
                #expect(!body.contains("as_queued") && !body.contains(cold))
                if body.contains(testHash) {
                    calls.add("expired")
                    return Reply(#"{"success":false,"error":"DOWNLOAD_NOT_CACHED"}"#, code: 404)
                }
                if body.contains(alternate) { calls.add("alternate"); return ok(#"{"torrent_id":91}"#) }
                if body.contains(unrelated) { calls.add("separate"); return ok(#"{"torrent_id":92}"#) }
                throw SpoolError("Unrecognized source")
            default: throw SpoolError("Unexpected call")
            }
        }
        try await model.connect(testKey, remember: true)
        let episodes = (1...3).map { Episode(season: 0, number: $0, name: "") }
        let season = Season(TitleDetails(title: Title.spotlight[1], episodes: episodes), number: 0)
        #expect(season.name == "Specials")
        func source(_ hash: String) throws -> Release {
            Release(input: try SourceInput.parse(hash), name: "Fixture", quality: "1080p")
        }
        let sources = try SeasonSources(season: season, generation: model.generation, existing: [], sources: [
            "0:1": [source(testHash), source(alternate)],
            "0:2": [source(testHash), source(cold)],
            "0:3": [source(unrelated)]
        ], cached: [testHash, alternate, unrelated])
        let plan = sources.plan(quality: "1080p")
        #expect(sources.available("1080p", cachedOnly: true) == 3)
        #expect(try await model.submitSeason(plan, automatic: false, progress: { _ in }, shouldStop: { true }) == 0)
        #expect(calls.all.isEmpty)
        var progress = [Int]()
        do {
            _ = try await model.submitSeason(plan, automatic: false, progress: { progress.append($0) })
            Issue.record("An episode lost its cached source")
        } catch let error as SpoolError {
            #expect(error.message.contains("Added 2 of 3"))
        }
        #expect(calls.all == ["expired", "alternate", "separate"])
        #expect(progress == [1,2])
        #expect(Set(try model.store.load().pending.compactMap { $0.selection.episode?.id }) == ["0:1","0:3"])
        await #expect(throws: SpoolError.self) { try await model.submitSeason(plan, automatic: false, progress: { _ in }) }
        #expect(calls.all == ["expired", "alternate", "separate", "expired"])
    }
}

extension HTTPTests {
    @Test @MainActor func discoveryLoadsRealFeedsAndRefreshesAtFourHours() async throws {
        let state = BrowseState()
        let catalog = Catalog(session: URLSession(configuration: MockProtocol.config()))
        let launch = try #require(AiredEpisode.timestamp("2026-12-18T12:00:00Z"))
        MockProtocol.handle = { request, _ in
            let url = try #require(request.url)
            #expect(url.host == "v3-cinemeta.strem.io")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            switch url.path {
            case "/catalog/movie/top.json":
                return Reply(#"{"metas":[{"id":"tt101","name":"Trending","description":"A film"}]}"#)
            case "/catalog/series/top.json", "/catalog/series/year/genre=2026.json":
                return Reply(#"{"metas":[{"id":"tt102","name":"Trending show","description":"A series","videos":[{"name":"Pilot","season":1,"number":1,"released":"2026-12-01T09:00:00Z"},{"season":2,"episode":7,"firstAired":"2026-12-18T10:30:00.000Z"},{"season":2,"episode":8,"released":"2026-12-18T15:00:00Z"}]}]}"#)
            case "/catalog/movie/year/genre=2026.json":
                return Reply(#"{"metas":[{"id":"tt103","name":"This week","released":"2026-12-16"},{"id":"tt104","name":"Future","released":"2026-12-19"},{"id":"tt105","name":"Rerelease","released":"1993-12-02"}],"hasMore":false}"#)
            default: throw SpoolError("Unexpected feed \(url.path)")
            }
        }
        await state.refresh(catalog, at: launch)
        #expect(state.status(for: .discover).date == launch)
        #expect(state.listings.count == 4)
        #expect(state.spotlight.map(\.id) == ["tt101","tt102"])
        #expect(state.titles(state.feeds(.movie, tab: .releases), tab: .releases).map(\.id) == ["tt103"])
        #expect(state.titles(state.feeds(.series, tab: .releases), tab: .releases).map(\.id) == ["tt102"])
        #expect(state.episodes(onePerShow: false).map(\.episode.code) == ["S02E07","S01E01"])
        MockProtocol.handle = { _, _ in Reply("unavailable", code: 503) }
        await state.refresh(catalog, at: launch.addingTimeInterval(14399))
        #expect(!state.status(for: .discover).failed)
        #expect(state.episodes(onePerShow: true).first?.episode.code == "S02E08")
        await state.refresh(catalog, at: launch.addingTimeInterval(14400))
        #expect(state.status(for: .discover).failed)
        #expect(state.status(for: .discover).date == launch)
        #expect(state.spotlight.map(\.id) == ["tt101","tt102"])
        MockProtocol.handle = { _, _ in Reply(#"{"metas":[{"id":"tt200","name":"New","description":"New title","releaseInfo":"2026"}]}"#) }
        let retry = launch.addingTimeInterval(14402)
        await state.refresh(catalog, at: retry)
        #expect(state.status(for: .discover).failed)
        await state.refresh(catalog, force: true, at: retry)
        #expect(!state.status(for: .discover).failed && state.status(for: .discover).date == retry)
        #expect(state.spotlight.first?.id == "tt200")
        #expect(BrowseState.age(since: retry, now: retry.addingTimeInterval(720)) == "Updated 12 min ago")
    }

    @Test @MainActor func sparseYearPaginationAndRefreshAreAtomic() async throws {
        let feed = CatalogFeed(kind: .movie, year: 2024, genre: "Drama")
        let list = CatalogListing(feed)
        let catalog = Catalog(session: URLSession(configuration: MockProtocol.config()))
        let launch = Date()
        MockProtocol.handle = { request, _ in
            switch request.url?.path {
            case "/catalog/movie/year/genre=2024.json":
                return Reply(#"{"metas":[{"id":"tt1","name":"Comedy","releaseInfo":"2024","genres":["Comedy"]},{"id":"tt2","name":"Older","releaseInfo":"2023","genres":["Drama"]}],"hasMore":true}"#)
            case "/catalog/movie/year/genre=2024&skip=2.json":
                return Reply(#"{"metas":[{"id":"tt3","name":"A","year":2024,"genre":["Drama"]},{"id":"tt3","name":"A","year":2024,"genre":["Drama"]}],"hasMore":true}"#)
            case "/catalog/movie/year/genre=2024&skip=4.json":
                return Reply(#"{"metas":[{"id":"tt3","name":"A","year":2024,"genre":["Drama"]},{"id":"tt4","name":"B","year":2024,"genre":["Drama"]}],"hasMore":false}"#)
            default: throw SpoolError("Bad cursor")
            }
        }
        await list.load(catalog, now: launch)
        #expect(list.page.titles.map(\.name) == ["A"] && list.page.count == 4 && list.page.hasMore)
        await list.load(catalog, now: launch, more: true)
        #expect(list.page.titles.map(\.name) == ["A","B"] && list.page.count == 6 && !list.page.hasMore)
        await list.load(catalog, now: launch)
        #expect(list.page.titles.map(\.name) == ["A","B"] && list.page.count == 6)
        MockProtocol.handle = { request, _ in
            if request.url?.path.contains("skip=") == true { return Reply("error", code: 500) }
            return Reply(#"{"metas":[{"id":"tt8","name":"Changed","year":2024,"genre":["Drama"]}],"hasMore":true}"#)
        }
        await list.load(catalog, now: launch.addingTimeInterval(60))
        #expect(list.problem != nil && list.lastSuccess == launch)
        #expect(list.page.titles.map(\.name) == ["A","B"] && list.page.count == 6)
    }
}

extension HTTPTests {
    @Test func titleSearchRecoversOnlyTheStalledSource() async throws {
        let catalog = Catalog(session: URLSession(configuration: MockProtocol.config()))
        let calls = RecordedCalls()
        let query = "Delicious in Dungeon"
        MockProtocol.handle = { request, _ in
            let url = try #require(request.url)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            if url.host == "archive.org" {
                calls.add("archive")
                #expect(url.query?.removingPercentEncoding?.contains(#"title:("Delicious in Dungeon")"#) == true)
                return Reply(#"{"response":{"docs":[{"identifier":"review","title":"Show review"}]}}"#)
            }
            #expect(url.host == "v3-cinemeta.strem.io")
            #expect(url.absoluteString.hasSuffix("/top/search=Delicious%20in%20Dungeon.json"))
            if url.path.contains("/movie/") {
                calls.add("movie")
                return Reply(#"{"metas":[{"id":"tt1","name":"A Week in the Dungeon"}]}"#)
            }
            calls.add("series")
            if calls.all.filter({ $0 == "series" }).count == 1 { return nil }
            return Reply(#"{"metas":[{"id":"tt2","name":"Dungeon"},{"id":"tt21621494","name":"Delicious in Dungeon"},{"id":"tt3","name":"Dungeon II"}]}"#)
        }
        async let movies = catalog.search(.movie, query: query)
        async let shows = catalog.search(.series, query: query, timeout: .milliseconds(100))
        async let archive = catalog.search(.archive, query: query)
        let (films, series, items) = try await (movies, shows, archive)
        #expect(calls.all.sorted() == ["archive", "movie", "series", "series"])
        #expect(!films.hasExactMatch && series.hasExactMatch && !items.hasExactMatch)
        #expect(series.relevant.map(\.id) == ["tt21621494", "tt2", "tt3"])
        #expect(series.titles.map(\.id) == ["tt2", "tt21621494", "tt3"])
        #expect(items.titles.first?.id == "review")
    }

    @Test func titleSearchStopsAfterOneRetryAndSkipsCancelledQueries() async throws {
        let catalog = Catalog(session: URLSession(configuration: MockProtocol.config()))
        let calls = RecordedCalls()
        MockProtocol.handle = { request, _ in
            calls.add(request.url!.host!)
            return nil
        }
        do {
            _ = try await catalog.search(.archive, query: "Never replies", timeout: .milliseconds(100))
            Issue.record("Expected a timeout")
        } catch let error as URLError {
            #expect(error.code == .timedOut)
        }
        #expect(calls.all == ["archive.org", "archive.org"])
        let pending = Task { try await catalog.search(.series, query: "Old title") }
        for _ in 0..<100 where calls.all.count == 2 { try await Task.sleep(for: .milliseconds(10)) }
        pending.cancel()
        if case .success = await pending.result { Issue.record("Cancelled query published results") }
        #expect(calls.all == ["archive.org", "archive.org", "v3-cinemeta.strem.io"])
        await #expect(throws: SpoolError.self) { try await catalog.search(.movie, query: "https://example.org/?token=private") }
        #expect(calls.all.count == 3)
    }
}
