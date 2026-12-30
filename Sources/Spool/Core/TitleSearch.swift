import Foundation

/// Keep the provider's order for ties and for every explicit sort option.
struct SearchMatches: Sendable {
    let titles: [Title]
    let relevant: [Title]
    let hasExactMatch: Bool

    init(_ titles: [Title], matching query: String) {
        self.titles = titles
        let term = query.trimmed
        var exact = [Title]()
        var other = [Title]()
        for title in titles {
            if title.name.trimmed.caseInsensitiveCompare(term) == .orderedSame {
                exact.append(title)
            } else {
                other.append(title)
            }
        }
        hasExactMatch = !exact.isEmpty
        relevant = exact + other
    }
}

extension Catalog {
    /// One deadline per source, including time waiting for a connection or a
    /// slow response body. A cancelled search must never start a second request.
    func search(_ kind: MediaKind, query: String, timeout: Duration = .seconds(6)) async throws -> SearchMatches {
        guard SourceInput.isTitleSearch(query) else { throw SpoolError("Use Add link for a download address or torrent.") }
        let text = String(query.trimmed.prefix(180))
        func attempt() async throws -> SearchMatches {
            try Task.checkCancellation()
            return try await withThrowingTaskGroup(of: SearchMatches.self) { group in
                defer { group.cancelAll() }
                group.addTask {
                    let titles = try await browse(kind, search: text)
                    return SearchMatches(titles, matching: text)
                }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw URLError(.timedOut)
                }
                guard let result = try await group.next() else { throw CancellationError() }
                return result
            }
        }

        do { return try await attempt() }
        catch let error as URLError where [.timedOut, .networkConnectionLost, .cannotConnectToHost].contains(error.code) {
            try await Task.sleep(for: .milliseconds(250))
            return try await attempt()
        }
    }
}
