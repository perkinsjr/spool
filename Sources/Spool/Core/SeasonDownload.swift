import Foundation

struct Season: Sendable {
    let title: Title
    let number: Int
    let episodes: [Episode]
    var name: String { number == 0 ? "Specials" : "Season \(number)" }

    init(_ details: TitleDetails, number: Int) {
        self.title = details.title
        self.number = number
        var seen = Set<Int>()
        self.episodes = details.episodes.filter { $0.season == number && seen.insert($0.number).inserted }
            .sorted { $0.number < $1.number }
    }
}

/// A read-only scan. Changing quality or cache preference never adds torrents or repeats the scan.
struct SeasonSources: Sendable {
    static let qualities = ["4K", "1080p", "720p", "480p"]
    let season: Season
    let generation: UUID
    let existing: Set<String>
    let sources: [String: [Release]]
    let cached: Set<String>

    func available(_ quality: String, cachedOnly: Bool) -> Int {
        sources.values.count { releases in
            releases.contains { $0.quality == quality && $0.input.hash.map { !cachedOnly || cached.contains($0) } == true }
        }
    }

    func plan(quality: String, cachedOnly: Bool = true) -> SeasonPlan {
        // Prefer cached files for each episode, then use the same torrent for as many
        // episodes as possible. Keep each episode's own filename hint for pack matching.
        var candidates = [String: [Release]]()
        var coverage = [SourceInput: Int]()
        var statuses = [String: SeasonPlan.Status]()
        for episode in season.episodes {
            let id = episode.id
            if existing.contains(id) { statuses[id] = .existing; continue }
            guard let releases = sources[id] else { statuses[id] = .failed; continue }
            let matches = releases.filter { $0.quality == quality && Self.qualities.contains(quality) && $0.input.hash != nil }
            if matches.isEmpty { statuses[id] = .unavailable; continue }
            let hits = matches.filter { cached.contains($0.input.hash ?? "") }
            if cachedOnly && hits.isEmpty { statuses[id] = .notCached; continue }
            let eligible = hits.isEmpty ? matches : hits
            candidates[id] = eligible
            statuses[id] = hits.isEmpty ? .uncached : .cached
            for release in eligible { coverage[release.input, default: 0] += 1 }
        }
        let rows = season.episodes.map { episode in
            let ranked = candidates[episode.id]?.sorted {
                (coverage[$0.input, default: 0], $0.seeders ?? -1) > (coverage[$1.input, default: 0], $1.seeders ?? -1)
            }
            return SeasonPlan.Row(episode: episode, status: statuses[episode.id] ?? .failed, choices: ranked ?? [])
        }
        return SeasonPlan(title: season.title, generation: generation, cachedOnly: cachedOnly, rows: rows)
    }
}

struct SeasonPlan: Sendable {
    enum Status: String, Sendable {
        case existing = "Saved or in Downloads"
        case failed = "Lookup failed"
        case unavailable = "No match"
        case notCached = "Not cached"
        case cached = "Cached"
        case uncached = "Uncached"
    }
    struct Row: Identifiable, Sendable {
        let episode: Episode
        let status: Status
        let choices: [Release]
        var release: Release? { choices.first }
        var id: String { episode.id }
    }
    let title: Title
    let generation: UUID
    let cachedOnly: Bool
    let rows: [Row]
    var count: Int { rows.filter { $0.release != nil }.count }
    func groups(for ids: Set<String>, excluding rejected: Set<SourceInput> = []) -> [[Submission]] {
        let picks = rows.compactMap { row -> Submission? in
            guard ids.contains(row.id), let release = row.choices.first(where: { !rejected.contains($0.input) }) else { return nil }
            return Submission(release: release, selection: Selection(title: title, episode: row.episode, filename: release.filename))
        }
        let groups = Dictionary(grouping: picks, by: \.release.input)
        var seen = Set<SourceInput>()
        return picks.compactMap { seen.insert($0.release.input).inserted ? groups[$0.release.input] : nil }
    }
}

extension AppModel {
    private func existingEpisodes(_ title: Title) -> Set<String> {
        let saved = state.movies.filter { $0.selection.title?.key == title.key && FileManager.default.fileExists(atPath: $0.path.path) }
        let selections = saved.map(\.selection) + transfers.filter { $0.filename.isVideo }.map(\.selection) + pending.map(\.selection)
        return Set(selections.filter { $0.title?.key == title.key }.compactMap { $0.episode?.id })
    }

    func scanSeason(_ season: Season, progress: (String) -> Void) async throws -> SeasonSources {
        guard profile != nil, key != nil else { throw SpoolError("Connect TorBox to check this season.") }
        guard season.title.kind == .series, !season.episodes.isEmpty else { throw SpoolError("No episodes for this season.") }
        let current = generation
        let existing = existingEpisodes(season.title)
        let needed = season.episodes.filter { !existing.contains($0.id) }
        let catalog = catalog
        var sources = [String: [Release]]()
        var completed = 0
        progress("Finding sources for \(needed.count) episodes…")
        try await withThrowingTaskGroup(of: (String, [Release]?).self) { group in
            var remaining = needed.makeIterator()
            func lookup(_ episode: Episode) {
                group.addTask {
                    try Task.checkCancellation()
                    let releases = try? await catalog.releases(season.title, episode: episode)
                    try Task.checkCancellation()
                    return (episode.id, releases)
                }
            }
            for _ in 0..<min(4, needed.count) {
                if let episode = remaining.next() { lookup(episode) }
            }
            while let (id, values) = try await group.next() {
                guard generation == current else { throw CancellationError() }
                try Task.checkCancellation()
                sources[id] = values
                completed += 1
                progress("Checked \(completed) of \(needed.count) episodes…")
                if let episode = remaining.next() { lookup(episode) }
            }
        }
        try Task.checkCancellation()
        guard current == generation else { throw CancellationError() }
        progress("Checking the TorBox cache…")
        var seen = Set<SourceInput>()
        let unique = sources.values.flatMap { $0 }.filter { !$0.quality.isEmpty && seen.insert($0.input).inserted }
        let hits = try await cachedHashes(for: unique)
        try Task.checkCancellation()
        guard current == generation else { throw CancellationError() }
        return SeasonSources(season: season, generation: current, existing: existing, sources: sources, cached: hits)
    }

    /// One remote add per pack. Persist each successful group before moving on, so a
    /// failure or a stopped batch can be retried without adding those episodes again.
    func submitSeason(_ plan: SeasonPlan, automatic: Bool, progress: (Int) -> Void,
                      shouldStop: () -> Bool = { false }) async throws -> Int {
        guard let key, let user = profile?.id, plan.generation == generation else {
            throw SpoolError("Your TorBox account changed. Check this season again.")
        }
        guard !isAdding else { throw SpoolError("A download is already being added.") }
        isAdding = true
        defer { isAdding = false }
        var added = 0
        var problem: String?
        var remaining = Set(plan.rows.filter { $0.release != nil }.map(\.id))
        remaining.subtract(existingEpisodes(plan.title))
        var rejected = Set<SourceInput>()
        var accepted = [SourceInput: CloudID]()
        var groups = Array(plan.groups(for: remaining).reversed())
        while let batch = groups.popLast() {
            if shouldStop() || Task.isCancelled { break }
            guard let first = batch.first, let hash = first.release.input.hash else { continue }
            guard generation == plan.generation else { throw CancellationError() }
            do {
                let id: CloudID
                if let submitted = accepted[first.release.input] {
                    id = submitted
                } else if let item = cloud.first(where: { $0.id.kind == .torrent && $0.torrentHash == hash && $0.ready }) {
                    id = item.id
                } else {
                    id = try await service.add(first.release.input, key: key, cachedOnly: plan.cachedOnly)
                }
                guard generation == plan.generation else { throw CancellationError() }
                accepted[first.release.input] = id
                try track(batch, item: id, user: user, automatic: automatic)
                added += batch.count
                progress(added)
            } catch {
                guard generation == plan.generation else { throw CancellationError() }
                rejected.insert(first.release.input)
                if let box = error as? BoxError {
                    // A definitive cache miss adds nothing. Re-plan only unfinished
                    // episodes using the remaining cached sources at this quality.
                    if plan.cachedOnly && box.code == "DOWNLOAD_NOT_CACHED" {
                        groups = Array(plan.groups(for: remaining, excluding: rejected).reversed())
                        if groups.reduce(0, { $0 + $1.count }) < remaining.count {
                            problem = "Some episodes are no longer cached at this quality."
                        }
                        continue
                    }
                    expireSession(box)
                    if box.status == 401 || box.status == 429 || box.code == "ACTIVE_LIMIT" {
                        problem = HTTP.friendly(box)
                        break
                    }
                }
                problem = problem ?? HTTP.friendly(error)
            }
            remaining.subtract(batch.compactMap { $0.selection.episode?.id })
        }
        if added > 0 && generation == plan.generation { Task { await refreshCloud() } }
        if let problem { throw SpoolError("Added \(added) of \(plan.count) episodes. \(problem)") }
        return added
    }
}
