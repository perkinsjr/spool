import Foundation

extension AppModel {
    var autoDeleteFromTorBox: Bool {
        get { profile.map { state.autoDeleteUsers?.contains($0.id) == true } ?? false }
        set {
            guard let user = profile?.id else { return }
            var users = state.autoDeleteUsers ?? []
            if newValue { users.insert(user) } else { users.remove(user) }
            state.autoDeleteUsers = users
            if !save(), newValue { state.autoDeleteUsers?.remove(user) }
        }
    }

    func hasTransfers(for id: CloudID) -> Bool {
        transfers.contains { $0.origin?.item == id }
    }

    /// The confirmation belongs to the account and item visible when the dialog opened.
    func deleteFromTorBox(_ item: CloudItem, session: UUID) async {
        guard session == generation, cloud.contains(where: {
            $0.id == item.id && $0.name == item.name && $0.createdAt == item.createdAt
        }) else { return }
        guard !hasTransfers(for: item.id) else {
            alert = "Finish or cancel this item’s transfers in Downloads → To Mac before deleting it from TorBox."
            return
        }
        await removeFromTorBox(item.id, after: nil)
    }

    func cleanUpTorBox(after transfer: Transfer, session: UUID) async {
        guard session == generation, !Task.isCancelled, autoDeleteFromTorBox,
              let origin = transfer.origin, origin.user == profile?.id,
              !hasTransfers(for: origin.item), !pending.contains(where: { $0.item == origin.item }) else { return }
        await removeFromTorBox(origin.item, after: transfer)
    }

    private func allVideosSaved(_ item: CloudItem, completing transfer: Transfer) -> Bool {
        guard item.ready, item.files.contains(where: {
            $0.id == transfer.origin?.file && $0.leaf == transfer.filename && $0.size == transfer.expectedSize
        }) else { return false }
        let playable = item.files.filter(\.isPlayable)
        let ids = Set(playable.map(\.id))
        // An incomplete lookup must never turn a partial season into a complete one.
        guard !playable.isEmpty, ids.count == playable.count else { return false }
        if let known = cloud.first(where: { $0.id == item.id }),
           known.files.contains(where: { $0.isPlayable && !ids.contains($0.id) }) { return false }
        let main = playable.filter { !$0.isExtra }
        let videos = main.isEmpty ? playable : main
        // TorBox deletes a whole pack. Check each episode on disk, including earlier saves.
        return videos.allSatisfy { file in
            guard let movie = downloaded(item, file), movie.isReadable, movie.bytes > 0,
                  file.size <= 0 || movie.bytes == file.size,
                  let info = try? movie.path.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true, let bytes = info.fileSize else { return false }
            return Int64(bytes) == movie.bytes
        }
    }

    private func removeFromTorBox(_ id: CloudID, after transfer: Transfer?) async {
        guard let key, let user = profile?.id, deleting.insert(id).inserted else { return }
        let session = generation
        defer { if session == generation { deleting.remove(id) } }
        do {
            if let transfer {
                // Re-fetch the full file list even when the item is outside the current page.
                let item = try await service.item(id, key: key)
                guard session == generation, autoDeleteFromTorBox, item.id == id,
                      !pending.contains(where: { $0.item == id }), !hasTransfers(for: id),
                      allVideosSaved(item, completing: transfer) else { return }
            }
            try Task.checkCancellation()
            try await service.delete(id, key: key)
            guard session == generation else { return }
            cloudRevision += 1
            cloud.removeAll { $0.id == id }
            state.pending.removeAll { $0.user == user && $0.item == id }
            if case .files(let openID) = panel, openID == id { panel = nil }
            save()
            toast(transfer == nil ? "Deleted from TorBox. Local files are unchanged." : "Saved to this Mac and deleted from TorBox.")
        } catch {
            guard session == generation, !Task.isCancelled else { return }
            if let box = error as? BoxError { expireSession(box) }
            let reason = HTTP.friendly(error)
            if transfer != nil {
                toast("Saved locally. Couldn’t delete from TorBox. \(reason)")
            } else { alert = "Couldn’t delete from TorBox. \(reason)" }
        }
    }
}
