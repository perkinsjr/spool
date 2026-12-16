import Foundation

extension AppModel {
    /// A successful check clears a stale link failure, leaving the copy paused until resumed.
    func checkLink(_ transfer: Transfer) async throws {
        guard let origin = transfer.origin, let key, profile?.id == origin.user,
              transfer.phase == .paused || transfer.phase == .failed else { throw CancellationError() }
        let session = generation
        do {
            let url = try await service.link(origin, key: key)
            guard session == generation else { throw CancellationError() }
            try await fileDownload.checkTorBoxFile(url, expectedSize: transfer.expectedSize)
        } catch let error as BoxError {
            if session == generation { expireSession(error) }
            throw error
        }
        guard session == generation, let index = state.transfers.firstIndex(where: { $0.id == transfer.id }),
              state.transfers[index].phase == transfer.phase else { throw CancellationError() }
        state.transfers[index].phase = .paused
        state.transfers[index].problem = nil
        save()
    }

    func scheduleTransfers() {
        for transfer in transfers where transfer.phase == .queued && running[transfer.id] == nil {
            guard running.count < 2 else { break }
            guard let index = state.transfers.firstIndex(where: { $0.id == transfer.id }) else { continue }
            state.transfers[index].phase = .downloading
            state.transfers[index].problem = nil
            running[transfer.id] = Task { [weak self] in await self?.runTransfer(transfer) }
        }
        if !running.isEmpty { save() }
    }

    private func runTransfer(_ transfer: Transfer) async {
        let id = transfer.id
        let session = generation
        let completed = await copyToDisk(transfer, session: session)
        running[id] = nil
        if !state.transfers.contains(where: { $0.id == id }) {
            progress[id] = nil
            try? FileManager.default.removeItem(at: transfer.temporary)
        }
        let persisted = save()
        scheduleTransfers()
        if completed, persisted, transfer.origin != nil {
            await cleanUpTorBox(after: transfer, session: session)
        }
    }

    private func copyToDisk(_ transfer: Transfer, session: UUID) async -> Bool {
        let id = transfer.id
        do {
            let url: URL
            if let origin = transfer.origin, origin.user == profile?.id, let key {
                // Request a fresh CDN URL for every attempt, including resumptions.
                url = try await service.link(origin, key: key)
            } else if let source = transfer.publicSource, source.isPublicMedia { url = source }
            else { throw SpoolError("Connect the TorBox account that owns this file to resume.") }
            try Task.checkCancellation()
            let path = try await fileDownload.fetch(url, transfer: transfer) { [weak self] value in
                Task { @MainActor in
                    guard let self, self.running[id] != nil else { return }
                    self.progress[id] = value
                }
            }
            let job = state.transfers.first { $0.id == id }
            state.transfers.removeAll { $0.id == id }
            if path.lastPathComponent.isVideo {
                let bytes = (try? path.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? transfer.expectedSize
                let movie = LocalMovie(path: path, origin: transfer.origin, selection: transfer.selection, bytes: bytes)
                state.movies.removeAll { $0.path == movie.path || (movie.origin != nil && $0.origin == movie.origin) }
                state.movies.insert(movie, at: 0)
                toast("Saved \(movie.title) to On My Mac")
            } else { toast("Saved \(path.lastPathComponent) to your download folder") }
            return !Task.isCancelled && job?.phase == .downloading && job?.keepOnTorBox != true
        } catch {
            guard let index = state.transfers.firstIndex(where: { $0.id == id }) else { return false }
            if let error = error as? BoxError, error.status == 401, session == generation, !Task.isCancelled {
                expireSession(error)
                return false
            }
            if !Task.isCancelled {
                state.transfers[index].phase = .failed
                state.transfers[index].problem = HTTP.friendly(error)
            }
            return false
        }
    }

    func pause(_ id: UUID) {
        guard let index = state.transfers.firstIndex(where: { $0.id == id }) else { return }
        state.transfers[index].phase = .paused
        running[id]?.cancel()
        save()
    }

    func resume(_ id: UUID) {
        guard let index = state.transfers.firstIndex(where: { $0.id == id }) else { return }
        state.transfers[index].phase = .queued
        state.transfers[index].problem = nil
        save()
        scheduleTransfers()
    }

    func cancel(_ transfer: Transfer) {
        if let origin = transfer.origin {
            for index in state.transfers.indices where state.transfers[index].origin?.user == origin.user &&
                state.transfers[index].origin?.item == origin.item {
                state.transfers[index].keepOnTorBox = true
            }
        }
        state.transfers.removeAll { $0.id == transfer.id }
        if let task = running[transfer.id] { task.cancel() }
        else { try? FileManager.default.removeItem(at: transfer.temporary) }
        progress[transfer.id] = nil
        save()
        scheduleTransfers()
    }
}
