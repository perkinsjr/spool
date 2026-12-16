import Foundation

extension AppModel {
    var pending: [PendingSave] { state.pending.filter { $0.user == profile?.id } }
    var transfers: [Transfer] { state.transfers.filter { $0.origin == nil || $0.origin?.user == profile?.id } }
    var activeCount: Int {
        transfers.filter { $0.phase == .queued || $0.phase == .downloading }.count +
        pending.filter(\.automatic).count
    }
    var needsPolling: Bool {
        pending.contains(where: \.automatic) || (page == .downloads && cloud.contains { !$0.ready && !$0.stopped })
    }

    func cachedHashes(for releases: [Release]) async throws -> Set<String> {
        guard let key else { return [] }
        let hashes = releases.compactMap(\.input.hash)
        guard !hashes.isEmpty else { return [] }
        let current = generation
        do { return try await service.cached(hashes, key: key) }
        catch let error as BoxError {
            if current == generation { expireSession(error) }
            throw error
        }
    }

    func submit(_ submission: Submission, automatic: Bool) async throws {
        guard let key, let user = profile?.id else { throw SpoolError("Connect TorBox before adding a download.") }
        guard !isAdding else { return }
        isAdding = true
        defer { isAdding = false }
        let id = generation
        let cloudID: CloudID
        do { cloudID = try await service.add(submission.release.input, key: key, cachedOnly: false) }
        catch let error as BoxError {
            if id == generation { expireSession(error) }
            throw error
        }
        guard id == generation else { return }
        try track([submission], item: cloudID, user: user, automatic: automatic)
        panel = nil
        showingTransfers = false
        navigate(.downloads)
        toast(automatic ? "Added to TorBox. Spool will save the video when it’s ready." : "Added to TorBox")
    }

    func track(_ submissions: [Submission], item: CloudID, user: Int64, automatic: Bool) throws {
        guard !deleting.contains(item) else { throw SpoolError("This TorBox item is being removed. Try adding it again in a moment.") }
        guard let first = submissions.first else { return }
        let entries = submissions.map {
            PendingSave(user: user, item: item, selection: $0.selection, automatic: automatic,
                        name: $0.selection.displayName ?? $0.release.name)
        }
        let selections = Set(entries.map(\.selection))
        state.pending.removeAll { $0.user == user && $0.item == item && selections.contains($0.selection) }
        state.pending.insert(contentsOf: entries, at: 0)
        if !cloud.contains(where: { $0.id == item }) {
            cloud.insert(CloudItem(id: item, name: first.release.name, torrentHash: first.release.input.hash), at: 0)
        }
        save()
    }

    func refreshCloud() async {
        guard let key, !refreshing, profile != nil else { return }
        let current = generation
        let revision = cloudRevision
        refreshing = true
        defer { if generation == current { refreshing = false } }
        let service = service
        let count = pageSize
        var more = false
        var problems: [String] = []
        var fetched = [CloudID: CloudItem]()
        await withTaskGroup(of: (CloudKind, [CloudItem]?, Error?).self) { group in
            for kind in CloudKind.allCases {
                group.addTask {
                    do {
                        var items = [CloudItem]()
                        while items.count < count {
                            let batch = try await service.page(kind, offset: items.count, limit: min(100, count - items.count), key: key)
                            items.append(contentsOf: batch)
                            if batch.count < 100 { break }
                        }
                        return (kind, items, nil)
                    } catch { return (kind, nil, error) }
                }
            }
            for await (kind, items, problem) in group {
                guard current == generation else { continue }
                if let problem {
                    if let error = problem as? BoxError, error.status == 401 {
                        expireSession(error)
                        group.cancelAll()
                        return
                    }
                    problems.append("\(kind.label) · \(HTTP.friendly(problem))")
                }
                let values = items ?? cloud.filter { $0.id.kind == kind }
                for item in values { fetched[item.id] = item }
                if values.count >= count { more = true }
            }
        }
        guard current == generation, !Task.isCancelled else { return }
        // A newly submitted download may not be visible on the paged list yet.
        var checked = Set<CloudID>()
        for track in pending where fetched[track.item] == nil && checked.insert(track.item).inserted {
            do { fetched[track.item] = try await service.item(track.item, key: key) }
            catch {
                guard current == generation else { return }
                if let error = error as? BoxError, error.status == 401 {
                    expireSession(error)
                    return
                }
                if let error = error as? BoxError, error.status == 404 {
                    let fresh = (track.submitted ?? .distantPast).timeIntervalSinceNow > -60
                    fetched[track.item] = CloudItem(id: track.item, name: track.name, state: fresh ? "Preparing" : "Not found on TorBox")
                } else {
                    problems.append(HTTP.friendly(error))
                    fetched[track.item] = cloud.first { $0.id == track.item }
                }
            }
            guard current == generation, !Task.isCancelled else { return }
        }
        // Discard a list started before a successful deletion.
        guard revision == cloudRevision else { return }
        let tracked = Set(pending.map(\.item))
        cloud = fetched.values.sorted {
            let lhs = tracked.contains($0.id), rhs = tracked.contains($1.id)
            if lhs != rhs { return lhs }
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.number > $1.id.number
        }
        cloudProblem = problems.first
        hasMore = more
        var updated = false
        let selections = Dictionary(grouping: pending, by: \.item).mapValues { $0.map(\.selection) }
        for track in pending where track.automatic {
            guard !deleting.contains(track.item), let item = fetched[track.item] else { continue }
            if item.stopped, let index = state.pending.firstIndex(where: { $0.id == track.id }) {
                state.pending[index].automatic = false
                updated = true
                toast("Couldn’t save \(track.name). Check Downloads → TorBox.")
                continue
            }
            guard item.ready else { continue }
            if let file = item.automaticFile(for: track.selection, among: selections[track.item] ?? []) {
                enqueue(item: item, file: file, selection: track.selection)
                state.pending.removeAll { $0.id == track.id }
                updated = true
            } else if let index = state.pending.firstIndex(where: { $0.id == track.id }) {
                state.pending[index].automatic = false
                updated = true
                toast(item.files.contains(where: \.canSave) ? "Select the files to save from \(track.name)." : "No supported files found in \(track.name).")
            }
        }
        if updated { save(); scheduleTransfers() }
    }

    func stopTracking(_ id: CloudID) {
        state.pending.removeAll { $0.item == id && $0.user == profile?.id }
        save()
        toast("Stopped tracking. The download remains on TorBox.")
    }

    func saveFiles(_ files: [CloudFile], from item: CloudItem) {
        guard item.ready, !files.isEmpty, !deleting.contains(item.id),
              cloud.contains(where: { $0.id == item.id && $0.ready && $0.files == item.files }) else { return }
        let choices = pending.filter { $0.item == item.id }
        let available = Set(item.files)
        let multiple = files.filter(\.isPlayable).count > 1
        for file in files where file.canSave && available.contains(file) {
            var choice = choices.first(where: { $0.selection.episode?.matches(file: file.name) == true })?.selection
                ?? choices.first?.selection ?? Selection()
            if choice.title?.kind == .series, let found = Episode.parse(file.name) {
                if choice.episode?.id != found.id { choice.episode = found }
            } else if multiple { choice = Selection() }
            enqueue(item: item, file: file, selection: choice)
        }
        state.pending.removeAll { $0.item == item.id && $0.user == profile?.id }
        save()
        scheduleTransfers()
        panel = nil
        showingTransfers = true
        activityFilter = ""
    }

    func fileID(_ item: CloudItem, _ file: CloudFile) -> RemoteFileID? {
        guard let user = profile?.id else { return nil }
        return RemoteFileID(user: user, item: item.id, file: file.id)
    }

    func downloaded(_ item: CloudItem, _ file: CloudFile) -> LocalMovie? {
        guard let id = fileID(item, file) else { return nil }
        return state.movies.first { $0.origin == id && FileManager.default.fileExists(atPath: $0.path.path) }
    }

    func queued(_ item: CloudItem, _ file: CloudFile) -> Bool {
        guard let id = fileID(item, file) else { return false }
        return state.transfers.contains { $0.origin == id }
    }

    private func enqueue(item: CloudItem, file: CloudFile, selection: Selection) {
        guard let origin = fileID(item, file), file.canSave, !queued(item, file), downloaded(item, file) == nil else { return }
        state.transfers.append(Transfer(origin: origin, filename: file.leaf, expectedSize: file.size,
                                        folder: state.folder, selection: selection))
    }

    func savePublic(_ submission: Submission) {
        guard case let .direct(url) = submission.release.input, url.isPublicMedia else { return }
        guard !state.transfers.contains(where: { $0.publicSource == url }) else {
            panel = nil
            showingTransfers = true
            navigate(.downloads)
            toast("This video is already in Downloads.")
            return
        }
        let filename = submission.release.filename ?? url.lastPathComponent
        state.transfers.append(Transfer(publicSource: url, filename: filename.cleanFilename, expectedSize: 0,
                                        folder: state.folder, selection: submission.selection))
        save()
        scheduleTransfers()
        panel = nil
        showingTransfers = true
        navigate(.downloads)
    }
}
