import Foundation

enum HTTP {
    static func configuration(timeout: Double = 25) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = timeout
        config.httpAdditionalHeaders = ["User-Agent": "Spool/1.5.0 (macOS)"]
        return config
    }

    static let publicSession = URLSession(configuration: configuration(), delegate: SafeRedirect(), delegateQueue: nil)

    static func resource(_ url: URL, session: URLSession = publicSession, maxSize: Int = 16_777_216) async throws -> Data {
        guard url.scheme == "https", url.isWebLink else { throw SpoolError("This source requires a secure HTTPS link.") }
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw SpoolError("\(url.host ?? "The server") returned \(code). Try again in a moment.")
        }
        guard response.expectedContentLength <= maxSize else { throw SpoolError("The response is too large.") }
        var data = Data()
        data.reserveCapacity(Int(max(response.expectedContentLength, 0)))
        for try await byte in bytes {
            guard data.count < maxSize else { throw SpoolError("The response is too large.") }
            data.append(byte)
        }
        try Task.checkCancellation()
        return data
    }

    static func friendly(_ error: Error) -> String {
        if let error = error as? SpoolError { return error.message }
        if let error = error as? BoxError { return error.localizedDescription }
        if let e = error as? URLError {
            switch e.code {
            case .timedOut: return "The request timed out. Try again."
            case .notConnectedToInternet, .networkConnectionLost: return "Connection lost. Check your internet connection and retry."
            case .cancelled: return "The request was cancelled."
            case .cannotConnectToHost, .cannotFindHost: return "Couldn’t reach the server. Try again later."
            default: return "Network request failed (\(e.code.rawValue)). Please retry."
            }
        }
        if error is DecodingError { return "The service returned an unexpected response. Try again later." }
        if error is CancellationError { return "The request was cancelled." }
        if (error as NSError).domain == NSCocoaErrorDomain {
            return "Couldn’t access the file. Check the folder, permissions, and available disk space."
        }
        return "Something went wrong. Please try again."
    }
}

/// API calls carrying a credential must never be redirected. Public/CDN requests are separate.
final class SafeRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    let allowHTTPS: Bool
    init(allowHTTPS: Bool = true) { self.allowHTTPS = allowHTTPS }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard allowHTTPS, let url = request.url, url.scheme == "https", url.isWebLink else {
            completionHandler(nil)
            return
        }
        var next = request
        for field in ["Authorization", "Proxy-Authorization", "Referer", "Cookie"] {
            next.setValue(nil, forHTTPHeaderField: field)
        }
        completionHandler(next)
    }
}

extension String {
    var asComponent: String {
        addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(.init(charactersIn: "-._~"))) ?? ""
    }
    func firstCapture(_ pattern: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = expression.firstMatch(in: self, range: NSRange(startIndex..., in: self)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: self) else { return nil }
        return String(self[range])
    }
}
