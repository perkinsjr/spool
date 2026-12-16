import Foundation

/// The URL returned by requestdl is a credential in its own right. Only send it
/// to a published TorBox host, including after a redirect. Keep its signature intact.
enum TorBoxFileLink {
    // https://support.torbox.app/en/articles/13181686-accessing-torbox-with-nextdns
    private static let domains = ["torbox.app", "tb-cdn.cx", "tb-cdn.io", "tb-cdn.pw",
                                  "tb-cdn.sh", "tb-cdn.st", "tb-cdn.to", "tb-cdn.earth"]

    static func accepts(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, url.fragment == nil,
              let host = url.host(percentEncoded: true)?.lowercased(), host.utf8.count <= 253,
              host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }),
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                  !$0.isEmpty && $0.count <= 63 && $0.first != "-" && $0.last != "-"
              }) else { return false }
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func resolve(_ response: String) throws -> URL {
        let value = response.trimmed
        guard !value.contains("\\"), value.rangeOfCharacter(from: .controlCharacters) == nil,
              var parts = URLComponents(string: value), let scheme = parts.scheme?.lowercased(),
              ["https", "http"].contains(scheme), parts.host != nil else {
            throw SpoolError("TorBox returned an invalid download address. Retry to get a fresh link.")
        }
        // Some servers supply a plain HTTP address. Only try its TLS equivalent,
        // with no request to the unencrypted endpoint and no downgrade fallback.
        if scheme == "http", parts.port == 80 { parts.port = nil }
        parts.scheme = "https"
        guard let url = parts.url, accepts(url) else {
            throw SpoolError("The download address isn’t a recognized TorBox HTTPS server. Check your TorBox CDN setting and retry.")
        }
        return url
    }
}

struct Account: Decodable, Equatable, Sendable {
    let id: Int64
    let email: String?
}

struct DeviceGrant: Decodable, Sendable {
    let deviceCode: String
    let code: String
    let interval: Int
    let expiresIn: Int
    let verificationUrlComplete: String?
    let verificationUrl: String?

    var url: URL? {
        guard let value = verificationUrlComplete ?? verificationUrl,
              let url = URL(string: value), url.isWebLink, url.scheme == "https", url.host == "torbox.app" else { return nil }
        return url
    }
}

struct BoxError: LocalizedError, Equatable, Sendable {
    let code: String
    let status: Int
    var delay: Int = 0

    var errorDescription: String? {
        switch code {
        case "DEVICE_CODE_USED", "DEVICE_CODE_EXPIRED": return "This sign-in code is no longer valid. Start a new sign-in."
        case "DEVICE_CODE_DENIED": return "TorBox sign-in was declined."
        case "UNSUPPORTED_SITE", "INVALID_URL": return "TorBox can’t fetch this link. Use a direct file link or a torrent."
        case "DAILY_BANDWIDTH_LIMIT_EXCEEDED": return "Your daily TorBox bandwidth allowance is used up. Retry after it resets."
        case "MONTHLY_LIMIT", "DOWNLOAD_LIMIT_REACHED": return "Your TorBox download limit has been reached. Check your TorBox plan."
        case "ITEM_NOT_ALLOWED", "URL_NOT_ALLOWED": return "TorBox doesn’t allow this source."
        case "PLAN_RESTRICTED_FEATURE": return "This action isn’t included in your TorBox plan."
        case "TEMPORARILY_DISABLED": return "TorBox has temporarily disabled this service."
        case "DOWNLOAD_TOO_LARGE": return "This download exceeds your TorBox plan’s file size limit."
        case "ACTIVE_LIMIT": return "Your TorBox download slots are full. Wait for a transfer to finish."
        case "DOWNLOAD_NOT_CACHED", "DOWNLOAD_NOT_FINISHED": return "This file isn’t ready on TorBox yet."
        case "INVALID_MAGNET", "INVALID_TORRENT", "BOZO_TORRENT": return "TorBox couldn’t read this torrent. Try another source."
        case "DOWNLOAD_ALREADY_EXISTS", "ALREADY_EXISTS", "DUPLICATE_DOWNLOAD":
            return "This item is already in your TorBox account. Open Downloads to select its files."
        case "COOLDOWN_LIMIT", "COOLDOWN_ACTIVE": return "Your TorBox account is on cooldown. Try again later."
        default:
            switch status {
            case 401: return "Your TorBox key is invalid or expired. Reconnect your account."
            case 403: return "TorBox denied this request. Check your account and plan."
            case 404: return "TorBox couldn’t find this item. It may have expired."
            case 429: return "TorBox is rate limiting requests. Retry in \(max(delay, 1)) seconds."
            case 500...599: return "TorBox is temporarily unavailable. Try again later."
            default: return "TorBox couldn’t complete the request (HTTP \(status))."
            }
        }
    }
}

protocol CloudService: Sendable {
    func startDevice() async throws -> DeviceGrant
    func redeemDevice(_ grant: DeviceGrant) async throws -> String?
    func account(_ key: String) async throws -> Account
    func add(_ source: SourceInput, key: String, cachedOnly: Bool) async throws -> CloudID
    func page(_ kind: CloudKind, offset: Int, limit: Int, key: String) async throws -> [CloudItem]
    func item(_ id: CloudID, key: String) async throws -> CloudItem
    func delete(_ id: CloudID, key: String) async throws
    func cached(_ hashes: [String], key: String) async throws -> Set<String>
    func link(_ file: RemoteFileID, key: String) async throws -> URL
}

actor TorBox: CloudService {
    private let session: URLSession
    private let publicSession: URLSession
    private var retryDate = Date.distantPast

    init(session: URLSession? = nil, publicSession: URLSession = HTTP.publicSession) {
        self.session = session ?? URLSession(configuration: HTTP.configuration(timeout: 75),
                                             delegate: SafeRedirect(allowHTTPS: false), delegateQueue: nil)
        self.publicSession = publicSession
    }

    private struct Header: Decodable { let success: Bool; let error: String? }
    private struct Envelope<Value: Decodable>: Decodable { let data: Value }
    private struct DeviceToken: Decodable { let accessToken: String }
    private struct Created: Decodable { let torrentId: Int64?; let webdownloadId: Int64?; let webId: Int64? }
    private struct CacheEntry: Decodable { let hash: String }

    private func response(_ path: String, key: String?, query: [(String, String)] = [],
                          body: Data?, type: String?) async throws -> Data {
        let delay = retryDate.timeIntervalSinceNow
        if delay > 0 { throw BoxError(code: "RATE_LIMIT_EXCEEDED", status: 429, delay: Int(ceil(delay))) }
        let args = query.map { "\($0.0)=\($0.1.asComponent)" }.joined(separator: "&")
        guard let url = URL(string: "https://api.torbox.app/v1/api/" + path + (args.isEmpty ? "" : "?" + args)) else {
            throw SpoolError("Couldn’t build the TorBox request.")
        }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue(type, forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let header = try? decoder.decode(Header.self, from: data)
        guard (200...299).contains(status), header?.success == true else {
            let seconds = min(86_400, max(1, Int(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60))
            if status == 429 { retryDate = Date(timeIntervalSinceNow: Double(seconds)) }
            // Never forward URLs, authorization details or arbitrary server responses to the UI or logs.
            let code = header?.error.flatMap { $0.range(of: "^[A-Z0-9_]{1,64}$", options: .regularExpression) != nil ? $0 : nil }
            throw BoxError(code: code ?? "HTTP_\(status)", status: status, delay: status == 429 ? seconds : 0)
        }
        return data
    }

    private func request<Value: Decodable>(_ path: String, key: String? = nil, query: [(String, String)] = [],
                                            body: Data? = nil, type: String? = nil) async throws -> Value {
        let data = try await response(path, key: key, query: query, body: body, type: type)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Envelope<Value>.self, from: data).data
    }

    func delete(_ id: CloudID, key: String) async throws {
        guard id.number > 0 else { throw SpoolError("Refresh TorBox before deleting this item.") }
        // Control uses webdl_id, while requestdl uses web_id. Never send a bulk operation.
        let torrent = id.kind == .torrent
        let body = try JSONSerialization.data(withJSONObject: [
            "operation": "delete", torrent ? "torrent_id" : "webdl_id": id.number
        ] as [String: Any])
        // A successful control response can have null or missing data.
        _ = try await response(torrent ? "torrents/controltorrent" : "webdl/controlwebdownload",
                               key: key, body: body, type: "application/json")
    }

    func startDevice() async throws -> DeviceGrant {
        try await request("user/auth/device/start", query: [("app", "Spool")])
    }

    func redeemDevice(_ grant: DeviceGrant) async throws -> String? {
        let data = try JSONEncoder().encode(["device_code": grant.deviceCode])
        do {
            let result: DeviceToken = try await request("user/auth/device/token", body: data, type: "application/json")
            return result.accessToken
        } catch let error as BoxError where error.code == "DEVICE_CODE_NOT_USED" {
            return nil
        }
    }

    func account(_ key: String) async throws -> Account {
        let account: Account = try await request("user/me", key: key, query: [("settings","false"),("download_stats","false"),("referral","false")])
        guard let email = account.email, email.containsPrivateLinkOrKey(key) else { return account }
        return Account(id: account.id, email: nil)
    }

    func add(_ source: SourceInput, key: String, cachedOnly: Bool = false) async throws -> CloudID {
        if case .direct(let url) = source {
            guard !cachedOnly else { throw SpoolError("Choose a cached torrent.") }
            guard url.isWebLink else { throw SpoolError("This web link is invalid.") }
            let body = Data("link=\(url.absoluteString.asComponent)".utf8)
            let response: Created = try await request("webdl/createwebdownload", key: key, body: body,
                                                      type: "application/x-www-form-urlencoded")
            guard let id = response.webdownloadId ?? response.webId else {
                throw SpoolError("TorBox accepted the link without an ID. Refresh Downloads to check it.")
            }
            return CloudID(kind: .web, number: id)
        }

        let boundary = "Spool-\(UUID().uuidString)"
        var body = Data()
        func addPart(_ header: String, _ data: Data) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(header)\r\n\r\n".utf8))
            body.append(data)
            body.append(Data("\r\n".utf8))
        }
        switch source {
        case .magnet(let value):
            guard case .magnet = try SourceInput.parse(value) else { throw SpoolError("Invalid magnet.") }
            addPart("magnet\"", Data(value.utf8))
        case .torrent(let url):
            let maxSize = 16 * 1024 * 1024
            let data: Data
            if url.isFileURL {
                let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard url.pathExtension.lowercased() == "torrent", info.isRegularFile == true,
                      (info.fileSize ?? Int.max) <= maxSize else {
                    throw SpoolError("Choose a .torrent file smaller than 16 MB.")
                }
                data = try Data(contentsOf: url)
            } else {
                data = try await HTTP.resource(url, session: publicSession, maxSize: maxSize)
            }
            guard data.first == 100, data.last == 101, data.range(of: Data("4:info".utf8)) != nil else {
                throw SpoolError("This isn’t a valid .torrent file. Check that the link points to a torrent.")
            }
            addPart("file\"; filename=\"media.torrent\"\r\nContent-Type: application/x-bittorrent", data)
        case .direct: throw SpoolError("Invalid torrent.")
        }
        addPart("allow_zip\"", Data("false".utf8))
        // checkcached can be stale. Enforce the user's choice on the create request too.
        if cachedOnly { addPart("add_only_if_cached\"", Data("true".utf8)) }
        body.append(Data("--\(boundary)--\r\n".utf8))
        let created: Created = try await request("torrents/createtorrent", key: key, body: body,
                                                 type: "multipart/form-data; boundary=\(boundary)")
        guard let id = created.torrentId else {
            throw SpoolError("TorBox accepted the torrent without an ID. Refresh Downloads to check it.")
        }
        return CloudID(kind: .torrent, number: id)
    }

    func page(_ kind: CloudKind, offset: Int, limit: Int, key: String) async throws -> [CloudItem] {
        let records: [CloudItem.Record] = try await request("\(kind.rawValue)/mylist", key: key,
            query: [("bypass_cache","true"),("files","true"),("offset",String(offset)),("limit",String(limit))])
        return records.map { $0.item(kind, key: key) }
    }

    func item(_ id: CloudID, key: String) async throws -> CloudItem {
        let record: CloudItem.Record = try await request("\(id.kind.rawValue)/myitem", key: key,
            query: [("id",String(id.number)),("bypass_cache","true"),("files","true")])
        guard record.id == id.number else { throw SpoolError("TorBox returned a different item. Try refreshing.") }
        return record.item(id.kind, key: key)
    }

    func cached(_ hashes: [String], key: String) async throws -> Set<String> {
        let valid = hashes.filter(SourceInput.validHash)
        var result = Set<String>()
        for start in stride(from: 0, to: valid.count, by: 80) {
            let group = valid[start..<min(start + 80, valid.count)]
            let entries: [CacheEntry] = try await request("torrents/checkcached", key: key,
               query: [("hash", group.joined(separator: ",")),("format","list"),("list_files","false")])
            result.formUnion(entries.map { $0.hash.lowercased() })
        }
        return result
    }

    func link(_ file: RemoteFileID, key: String) async throws -> URL {
        let kind = file.item.kind
        let value: String = try await request("\(kind.rawValue)/requestdl",
            query: [("token",key),(kind.idParameter,String(file.item.number)),("file_id",String(file.file)),("redirect","false")])
        return try TorBoxFileLink.resolve(value)
    }
}
