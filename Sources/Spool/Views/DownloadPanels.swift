import SwiftUI
import UniformTypeIdentifiers

struct AddPanel: View {
    @Environment(AppModel.self) private var model
    @State private var link = ""
    @State private var chosen: Submission?
    @State private var automatic = true
    @State private var connecting = false
    @State private var issue: String?
    @FocusState private var focus: Bool

    init(submission: Submission?) { _chosen = State(initialValue: submission) }

    private var current: Submission? {
        if let chosen { return chosen }
        guard let source = try? SourceInput.parse(link) else { return nil }
        return Submission(release: Release(input: source, name: source.typeName), selection: Selection())
    }
    private var publicDownload: Bool {
        if case .direct(let url) = current?.release.input { return url.isPublicMedia }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            PanelHeading(title: connecting ? "Connect TorBox" : "Add download", locked: model.isAdding)
            if connecting {
                SignInView()
                Button("Back to download") { connecting = false }.buttonStyle(ActionStyle(.plain, compact: true))
            } else {
                if let chosen { sourceSummary(chosen) }
                else { sourceField }
                if let issue { InlineError(message: issue) }
                if model.profile != nil {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Save to this Mac when ready", isOn: $automatic)
                            .toggleStyle(.checkbox).font(.system(size: 14, weight: .medium))
                        Text(automatic ? "Spool will ask you to choose a file if several videos match." : "Pick files later in Downloads → TorBox.")
                            .font(.system(size: 12.5)).foregroundStyle(Color.soft)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if (automatic && model.profile != nil) || publicDownload {
                    HStack(spacing: 9) {
                        Image(systemName: "folder").foregroundStyle(Color.soft)
                        Text((model.state.folder.path as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.middle).foregroundStyle(Color.soft)
                        Spacer()
                        Button("Change…") { model.chooseFolder() }.buttonStyle(ActionStyle(.plain, compact: true))
                    }
                }
                HStack(spacing: 10) {
                    if publicDownload, let current {
                        Button("Save directly to Mac") { model.savePublic(current) }.buttonStyle(ActionStyle(.secondary))
                    }
                    Spacer(minLength: 0)
                    Button {
                        if model.profile == nil {
                            connecting = true
                        } else if let current {
                            submit(current)
                        }
                    } label: {
                        HStack(spacing: 7) {
                            if model.isAdding { ProgressView().controlSize(.small) }
                            else { Image(systemName: "shippingbox") }
                            Text(model.isAdding ? "Adding…" : (model.profile == nil ? "Connect TorBox" : "Add to TorBox"))
                        }
                    }.buttonStyle(ActionStyle(.primary)).disabled(current == nil || model.restoring)
                }
            }
        }
        .padding(27).frame(width: 500)
        .background(Color.rail)
        .disabled(model.isAdding)
        .interactiveDismissDisabled(model.isAdding)
        .onAppear { automatic = model.state.saveAutomatically; focus = chosen == nil }
        .onChange(of: model.profile) { _, user in if user != nil { connecting = false } }
    }

    private var sourceField: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Magnet, torrent URL, or direct link").foregroundStyle(Color.soft)
            TextField("Paste a link or info hash", text: $link)
                .focused($focus).textFieldStyle(.plain).font(.system(size: 14))
                .padding(12).background(Color.ink, in: RoundedRectangle(cornerRadius: 9))
                .onChange(of: link) { _, _ in issue = nil }
            HStack {
                Button { openTorrent() } label: { Label("Choose .torrent file", systemImage: "doc.badge.plus") }
                    .buttonStyle(ActionStyle(.secondary, compact: true))
                Spacer()
                if let current { Text(current.release.input.typeName).foregroundStyle(Color.positive) }
                else if !link.trimmed.isEmpty { Text("Check this link").foregroundStyle(.orange) }
            }
        }
    }

    private func sourceSummary(_ submission: Submission) -> some View {
        HStack(alignment: .center, spacing: 13) {
            if let title = submission.selection.title {
                Artwork(url: title.poster).frame(width: 57, height: 84).clipShape(RoundedRectangle(cornerRadius: 6))
            }
            VStack(alignment: .leading, spacing: 6) {
                if let name = submission.selection.displayName { Text(name).font(.headline).lineLimit(2) }
                Text(submission.release.name).font(.system(size: 13, weight: .medium)).lineLimit(3).truncationMode(.middle)
                Text([submission.release.input.typeName, submission.release.quality, submission.release.size, submission.release.provider]
                    .filter { !$0.isEmpty }.joined(separator: "  ·  "))
                    .font(.system(size: 12)).lineLimit(2).foregroundStyle(Color.soft)
            }
            Spacer(minLength: 0)
            GlyphButton(symbol: "xmark", help: "Choose another source", size: 23, tint: .soft) {
                chosen = nil
                issue = nil
                link = ""
                focus = true
            }
        }.plate(padding: 14)
    }

    private func openTorrent() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [UTType(filenameExtension: "torrent") ?? .data]
        if open.runModal() == .OK, let url = open.url {
            chosen = Submission(release: Release(input: .torrent(url), name: url.lastPathComponent), selection: Selection())
            issue = nil
        }
    }

    private func submit(_ submission: Submission) {
        issue = nil
        Task {
            do { try await model.submit(submission, automatic: automatic) }
            catch { issue = HTTP.friendly(error) }
        }
    }
}

struct FilesPanel: View {
    @Environment(AppModel.self) private var model
    let id: CloudID
    @State private var selected = Set<Int64>()
    @State private var search = ""
    var item: CloudItem? { model.cloud.first { $0.id == id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PanelHeading(title: "Save files to this Mac")
            if let item {
                let files = item.files.filter(\.canSave)
                let available = files.filter { model.downloaded(item, $0) == nil && !model.queued(item, $0) }
                let chosen = available.filter { selected.contains($0.id) }
                let visible = files.filter { search.trimmed.isEmpty || $0.name.localizedCaseInsensitiveContains(search.trimmed) }
                Text(item.name).font(.headline).lineLimit(2).truncationMode(.middle)
                if model.deleting.contains(id) {
                    ProgressView("Checking TorBox…")
                } else if !item.ready {
                    Text("These files are no longer ready on TorBox. Refresh Downloads to check their status.").foregroundStyle(Color.soft)
                } else if files.isEmpty {
                    Text("No supported videos or subtitles are available in this download.").foregroundStyle(Color.soft)
                } else {
                    HStack {
                        TextField("Filter files", text: $search).textFieldStyle(.roundedBorder)
                        Button(search.trimmed.isEmpty ? "All videos" : "Matching videos") {
                            let visibleIDs = Set(visible.map(\.id))
                            selected.formUnion(available.filter { $0.isPlayable && visibleIDs.contains($0.id) }.map(\.id))
                        }
                            .buttonStyle(ActionStyle(.secondary, compact: true))
                        Button("None") { selected = [] }.buttonStyle(ActionStyle(.plain, compact: true))
                    }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 5) {
                            if visible.isEmpty {
                                Text("No matching files").foregroundStyle(Color.soft).padding(.vertical, 14)
                            }
                            ForEach(visible) { file in
                                let saved = model.downloaded(item, file) != nil
                                let busy = model.queued(item, file)
                                Toggle(isOn: Binding(get: { selected.contains(file.id) }, set: { next in
                                    if next { selected.insert(file.id) } else { selected.remove(file.id) }
                                })) {
                                    HStack(spacing: 10) {
                                        Image(systemName: file.isPlayable ? "film" : "captions.bubble").foregroundStyle(Color.soft)
                                        Text(file.leaf).lineLimit(1).truncationMode(.middle).help(file.name)
                                        Spacer()
                                        Text(saved ? "Saved" : busy ? "In queue" : Format.bytes(file.size)).foregroundStyle(Color.soft)
                                    }
                                }.toggleStyle(.checkbox).padding(.vertical, 9).disabled(saved || busy)
                            }
                        }.padding(.horizontal, 10)
                    }.frame(height: min(310, max(100, CGFloat(files.count) * 41)))
                        .background(Color.ink, in: RoundedRectangle(cornerRadius: 10))
                    if model.autoDeleteFromTorBox {
                        Text("Auto-delete is on. Once every main video is saved, TorBox will remove this entire item, including unselected extras and subtitles.")
                            .font(.callout).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Text(chosen.isEmpty ? "Choose files to save" : "\(chosen.count) selected  ·  \(Format.bytes(chosen.reduce(0) { $0 &+ $1.size }))")
                            .foregroundStyle(Color.soft)
                        Spacer()
                        Button("Save to Mac") { model.saveFiles(chosen, from: item) }
                            .buttonStyle(ActionStyle(.primary)).disabled(chosen.isEmpty)
                    }
                }
            } else { Text("Refresh Downloads to check this item on TorBox.").foregroundStyle(Color.soft) }
        }
        .padding(26).frame(width: 610)
        .background(Color.rail)
        .onAppear {
            if let item, let file = item.automaticFile(for: model.pending.first(where: { $0.item == id })?.selection ?? Selection()) {
                selected.insert(file.id)
            }
        }
    }
}
