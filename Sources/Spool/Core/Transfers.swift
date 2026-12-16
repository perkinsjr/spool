import Foundation

enum CloudKind: String, Codable, Sendable, CaseIterable {
    case torrent = "torrents", web = "webdl"
    var idParameter: String { self == .torrent ? "torrent_id" : "web_id" }
    var label: String { self == .torrent ? "Torrent" : "Web download" }
}

struct CloudID: Codable, Hashable, Sendable {
    let kind: CloudKind
    let number: Int64
}

struct CloudFile: Identifiable, Hashable, Codable, Sendable {
    let id: Int64
    let name: String
    let size: Int64
    var infected: Bool?
    var leaf: String { name.cleanFilename }
    var isPlayable: Bool { infected != true && leaf.isVideo }
    var canSave: Bool { infected != true && (leaf.isVideo || leaf.isSubtitle) }
    var isExtra: Bool {
        name.range(of: #"(?i)(?:^|[ ./_\-\\])(sample|trailer|extras?|featurettes?)(?:[ ./_\-\\]|$)"#, options: .regularExpression) != nil
    }
}

struct CloudItem: Identifiable, Hashable, Sendable {
    let id: CloudID
    var name: String
    var size: Int64 = 0
    var createdAt: String = ""
    var progress: Double = 0
    var speed: Int64 = 0
    var state: String = "Preparing"
    var available = false
    var files: [CloudFile] = []
    var airlocked = false
    var torrentHash: String?

    var ready: Bool { available && !airlocked && !files.isEmpty }
    var stopped: Bool {
        if airlocked { return true }
        guard !ready else { return false }
        switch state.trimmed.lowercased() {
        case "failed", "error", "errored", "expired", "deleted", "canceled", "cancelled", "not found on torbox": return true
        default: return false
        }
    }
    var status: String {
        if airlocked { return "Restricted by TorBox" }
        if ready { return "Ready" }
        if available && !stopped { return "Processing files" }
        if state == "Not found on TorBox" { return state }
        return state.replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// Avoid downloading the wrong episode or an entire season by accident.
    func automaticFile(for choice: Selection, among selections: [Selection] = []) -> CloudFile? {
        guard ready else { return nil }
        let main = files.filter { $0.isPlayable && !$0.isExtra }
        if let episode = choice.episode {
            let annotated = main.compactMap { file in Episode.parse(file.name).map { (file, $0) } }
            if !annotated.isEmpty {
                let matches = annotated.filter { $0.1.id == episode.id }.map(\.0)
                if matches.count == 1 { return matches.first }
                return Self.uniqueName(in: matches, filename: choice.filename)
            }
            // A single unlabelled file can't safely stand in for several episodes.
            // Use a filename hint only when it belongs to just one of the selections.
            if selections.count > 1 {
                guard let filename = choice.filename,
                      selections.filter({ $0.filename?.leaf.caseInsensitiveCompare(filename.leaf) == .orderedSame }).count == 1
                else { return nil }
                return Self.uniqueName(in: main, filename: filename)
            }
        }
        return Self.uniqueName(in: main, filename: choice.filename) ?? (main.count == 1 ? main.first : nil)
    }

    private static func uniqueName(in files: [CloudFile], filename: String?) -> CloudFile? {
        guard let filename else { return nil }
        let matches = files.filter { $0.name.leaf.caseInsensitiveCompare(filename.leaf) == .orderedSame }
        return matches.count == 1 ? matches.first : nil
    }

    struct Record: Decodable, Sendable {
        let id: Int64
        let hash: String?
        let name: String?
        let size: Int64?
        let createdAt: String?
        let progress: Double?
        let downloadSpeed: Double?
        let downloadState: String?
        let cached: Bool?
        let downloadFinished: Bool?
        let downloadPresent: Bool?
        let airlocked: Bool?
        let files: [CloudFile]?

        func item(_ kind: CloudKind, key: String) -> CloudItem {
            func safe(_ value: String?, fallback: String) -> String {
                guard let value, !value.containsPrivateLinkOrKey(key) else { return fallback }
                return value
            }
            let state = safe(downloadState, fallback: "Preparing")
            let cleanFiles = (files ?? []).map { file in
                guard file.name.containsPrivateLinkOrKey(key) else { return file }
                let path = String(file.name.prefix { $0 != "?" && $0 != "#" })
                let suffix = path.isVideo || path.isSubtitle ? "." + path.fileExtension : ""
                return CloudFile(id: file.id, name: "File \(file.id)\(suffix)", size: file.size, infected: file.infected)
            }
            let complete = cached == true || downloadFinished == true
            return CloudItem(id: CloudID(kind: kind, number: id), name: safe(name, fallback: "\(kind.label) \(id)"),
                             size: size ?? 0, createdAt: safe(createdAt, fallback: ""), progress: min(max(progress ?? 0, 0), 1),
                             speed: Int64(min(max(downloadSpeed ?? 0, 0), 1e15)), state: state,
                             available: downloadPresent ?? complete, files: cleanFiles, airlocked: airlocked ?? false,
                             torrentHash: kind == .torrent ? hash.flatMap { SourceInput.validHash($0) ? $0.lowercased() : nil } : nil)
        }
    }
}

struct RemoteFileID: Codable, Hashable, Sendable {
    let user: Int64
    let item: CloudID
    let file: Int64
}

struct PendingSave: Identifiable, Codable, Sendable {
    var id = UUID()
    let user: Int64
    let item: CloudID
    var selection: Selection
    var automatic: Bool
    var name: String
    var submitted: Date? = .now
}

struct LocalMovie: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var path: URL
    var origin: RemoteFileID?
    var selection = Selection()
    var bytes: Int64 = 0
    var position: Double = 0
    var duration: Double = 0
    var lastPlayed: Date?
    var finished = false
    var title: String {
        selection.displayName ?? path.deletingPathExtension().lastPathComponent
    }
    var progress: Double { duration > 0 ? min(max(position / duration, 0), 1) : 0 }
    var canResume: Bool { position >= 3 && !finished }
}

struct Transfer: Codable, Identifiable, Sendable {
    enum Phase: String, Codable, Sendable { case queued, downloading, paused, failed }
    var id = UUID()
    var origin: RemoteFileID?
    /// A permanent, public Internet Archive or W3C URL only. Signed TorBox URLs are never serialized.
    var publicSource: URL?
    var filename: String
    var expectedSize: Int64
    var folder: URL
    var selection: Selection
    var phase: Phase = .queued
    var problem: String?
    /// A sibling file was cancelled. Keep this batch on TorBox even if it was a subtitle.
    var keepOnTorBox: Bool?
    var temporary: URL { folder.appendingPathComponent(".spool-\(id.uuidString).part") }
}

struct TransferProgress: Sendable {
    var received: Int64
    var total: Int64
    var speed: Double
    var fraction: Double { total <= 0 ? 0 : min(1, Double(received) / Double(total)) }
}
