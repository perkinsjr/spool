import SwiftUI

struct DownloadsView: View {
    @Environment(AppModel.self) private var model
    @State private var removing: Transfer?

    private var filteredCloud: [CloudItem] {
        let text = model.activityFilter.trimmed
        guard !text.isEmpty else { return model.cloud }
        return model.cloud.filter {
            $0.name.localizedCaseInsensitiveContains(text) || $0.files.contains(where: { $0.name.localizedCaseInsensitiveContains(text) })
        }
    }
    private var filteredTransfers: [Transfer] {
        let text = model.activityFilter.trimmed
        return model.transfers.filter { text.isEmpty || $0.filename.localizedCaseInsensitiveContains(text) || $0.selection.displayName?.localizedCaseInsensitiveContains(text) == true }
    }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                PageHeading(title: "Downloads") {
                    Button { model.showFolder() } label: { Label("Open folder", systemImage: "folder") }
                        .buttonStyle(ActionStyle(.secondary, compact: true))
                }
                HStack(spacing: 9) {
                    ChoicePill(title: "To Mac" + (model.transfers.isEmpty ? "" : "  \(model.transfers.count)"),
                               selected: model.showingTransfers) { model.showingTransfers = true; model.activityFilter = "" }
                    ChoicePill(title: "TorBox" + (model.cloud.isEmpty ? "" : "  \(model.cloud.count)"),
                               selected: !model.showingTransfers) { model.showingTransfers = false; model.activityFilter = "" }
                    Spacer(minLength: 5)
                    if (model.showingTransfers && !model.transfers.isEmpty) || (!model.showingTransfers && model.profile != nil) {
                        FilterField(text: $model.activityFilter, prompt: "Filter downloads").frame(width: 195)
                    }
                    if !model.showingTransfers && model.profile != nil {
                        if model.refreshing { ProgressView().controlSize(.small).frame(width: 32, height: 32) }
                        else {
                            GlyphButton(symbol: "arrow.clockwise", help: "Refresh TorBox", tint: .soft, solid: true) {
                                Task { await model.refreshCloud() }
                            }
                        }
                    }
                }
                if model.showingTransfers { transfers }
                else { cloud }
            }.padding(.horizontal, SpoolLayout.inset).padding(.bottom, 40)
        }
        .alert("Cancel this transfer?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Keep downloading", role: .cancel) {}
            Button("Cancel transfer", role: .destructive) { if let removing { model.cancel(removing) } }
        } message: { Text("The partial copy on your Mac will be removed. Files on TorBox are unaffected.") }
    }

    @ViewBuilder private var transfers: some View {
        if model.transfers.isEmpty && model.state.movies.isEmpty && model.pending.isEmpty {
            EmptyPanel(icon: "arrow.down.circle", title: "No downloads yet", description: "Find a movie, paste a link, or select files from your TorBox account.", button: "Browse titles") { model.navigate(.discover) }
        } else {
            if !model.pending.isEmpty {
                Button {
                    model.showingTransfers = false
                    model.activityFilter = ""
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "shippingbox").foregroundStyle(Color.orangeRed)
                        Text("\(model.pending.count) \(model.pending.count == 1 ? "item" : "items") on TorBox").font(.headline)
                        Spacer()
                        Text("View files").foregroundStyle(Color.soft)
                        Image(systemName: "chevron.right").font(.caption)
                    }.plate(padding: 14)
                }.buttonStyle(.plain)
            }
            ForEach(filteredTransfers) { transfer in
                TransferRow(transfer: transfer) { removing = transfer }
            }
            let saved = model.state.movies.filter {
                model.activityFilter.isEmpty || $0.title.localizedCaseInsensitiveContains(model.activityFilter)
            }
            if !saved.isEmpty {
                SectionHeading(title: "On My Mac") { model.navigate(.library) }
                ForEach(saved.prefix(8)) { movie in
                    HStack(spacing: 13) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.positive).font(.title3)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(movie.title).lineLimit(1).truncationMode(.middle).font(.headline)
                            Text("\(movie.path.pathExtension.uppercased())  ·  \(Format.bytes(movie.bytes))").foregroundStyle(Color.muted)
                        }
                        Spacer()
                        GlyphButton(symbol: "folder", help: "Reveal in Finder", tint: .soft) {
                            NSWorkspace.shared.activateFileViewerSelecting([movie.path])
                        }
                        Button { model.play(movie) } label: { Label(movie.canResume ? "Resume" : "Play", systemImage: "play.fill") }
                            .buttonStyle(ActionStyle(.secondary, compact: true))
                    }.plate(padding: 15)
                }
            } else if filteredTransfers.isEmpty && !model.activityFilter.isEmpty { noMatch }
        }
    }

    @ViewBuilder private var cloud: some View {
        if model.profile == nil {
            if model.restoring { ProgressView().frame(maxWidth: .infinity, minHeight: 100) }
            else {
                EmptyPanel(icon: "shippingbox", title: "Connect your TorBox account",
                           description: "See torrents and web downloads already in your account and save the files you want to watch.", button: "Connect TorBox") { model.panel = .connect }
            }
        } else {
            if let problem = model.cloudProblem {
                InlineError(message: problem) { Task { await model.refreshCloud() } }
            }
            if model.cloud.isEmpty && !model.refreshing && model.cloudProblem == nil {
                EmptyPanel(icon: "shippingbox", title: "No files on TorBox", description: "Your torrents and web downloads will appear here.", button: "Add link") { model.panel = .add(nil) }
            } else if filteredCloud.isEmpty && !model.activityFilter.isEmpty { noMatch }
            LazyVStack(spacing: 12) {
                ForEach(filteredCloud) { item in CloudRow(item: item) }
            }
            if model.hasMore {
                Button("Load older downloads") {
                    model.pageSize += 100
                    Task { await model.refreshCloud() }
                }.buttonStyle(ActionStyle()).frame(maxWidth: .infinity).disabled(model.refreshing)
            }
        }
    }

    private var noMatch: some View {
        EmptyPanel(icon: "magnifyingglass", title: "No matching files", description: "Try another filename.", button: "Clear filter") { model.activityFilter = "" }
    }
}

private struct TransferArtwork: View {
    let title: Title?
    var icon: String
    var tint: Color
    var body: some View {
        if let title {
            Artwork(url: title.poster).frame(width: 50, height: 74)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule))
        } else {
            Image(systemName: icon).font(.system(size: 22, weight: .medium)).foregroundStyle(tint)
                .frame(width: 50, height: 50)
                .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

private struct CloudRow: View {
    @Environment(AppModel.self) private var model
    @State private var confirmation: (item: CloudItem, session: UUID)?
    let item: CloudItem
    private var tracked: PendingSave? { model.pending.first { $0.item == item.id } }
    private var videos: [CloudFile] { item.files.filter(\.isPlayable) }
    private var single: CloudFile? { videos.count == 1 ? videos.first : nil }
    private var color: Color { item.ready ? .positive : (item.stopped ? .red : .orangeRed) }
    private var status: String { item.ready && !item.files.contains(where: \.canSave) ? "No supported media" : item.status }
    private var metadata: String {
        var parts = [item.id.kind.label]
        if item.size > 0 { parts.append(Format.bytes(item.size)) }
        if item.ready && !videos.isEmpty { parts.append("\(videos.count) video\(videos.count == 1 ? "" : "s")") }
        if !item.ready && !item.stopped {
            if item.speed > 0 { parts.append("\(Format.bytes(item.speed))/s") }
            if tracked?.automatic == true { parts.append("Auto-save on") }
        }
        return parts.joined(separator: "  ·  ")
    }

    var body: some View {
        HStack(spacing: 16) {
            TransferArtwork(title: tracked?.selection.title,
                            icon: item.id.kind == .torrent ? "shippingbox" : "link", tint: color)
            VStack(alignment: .leading, spacing: 9) {
                Text(item.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle).help(item.name)
                HStack(spacing: 10) {
                    HStack(spacing: 5) {
                        Image(systemName: item.ready ? "checkmark.circle.fill" : (item.stopped ? "exclamationmark.circle" : "arrow.down.circle"))
                        Text(status)
                    }.font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
                        .padding(.vertical, 4).padding(.horizontal, 8)
                        .background(color.opacity(0.1), in: Capsule()).lineLimit(1)
                    Text(metadata).font(.system(size: 12.5)).foregroundStyle(Color.soft).lineLimit(1)
                        .truncationMode(.middle).help(metadata).layoutPriority(-1)
                }
                if !item.ready && !item.stopped {
                    HStack(spacing: 13) {
                        DownloadBar(value: item.progress)
                        Text(item.progress, format: .percent.precision(.fractionLength(0)))
                            .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if model.deleting.contains(item.id) {
                ProgressView().controlSize(.small).frame(width: 32, height: 32)
            } else if item.ready {
                if let single, let local = model.downloaded(item, single) {
                    Button { model.play(local) } label: { Label("Play", systemImage: "play.fill") }.buttonStyle(ActionStyle(.secondary, compact: true))
                } else if let single, model.queued(item, single) {
                    Button("View transfer") { model.showingTransfers = true; model.activityFilter = "" }.buttonStyle(ActionStyle(.secondary, compact: true))
                }
                if let single, item.files.count == 1 {
                    if model.downloaded(item, single) == nil && !model.queued(item, single) {
                        Button { model.saveFiles([single], from: item) } label: {
                            Label("Save to Mac", systemImage: "arrow.down.to.line")
                        }.buttonStyle(ActionStyle(.primary, compact: true)).fixedSize()
                    }
                } else if item.files.contains(where: \.canSave) {
                    Button { model.panel = .files(item.id) } label: {
                        Label("Choose files", systemImage: "folder")
                    }.buttonStyle(ActionStyle(.secondary, compact: true)).fixedSize()
                }
            }
            if tracked != nil && !model.deleting.contains(item.id) {
                Menu {
                    Button("Stop tracking on this Mac") { model.stopTracking(item.id) }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 22, height: 28)
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Tracking options")
            }
            if !model.deleting.contains(item.id) {
                GlyphButton(symbol: "trash", help: "Delete from TorBox", tint: .soft) {
                    if model.hasTransfers(for: item.id) {
                        model.alert = "Finish or cancel this item’s transfers in Downloads → To Mac before deleting it from TorBox."
                    } else { confirmation = (item, model.generation) }
                }
            }
        }.plate()
        .alert("Delete from TorBox?", isPresented: Binding(get: { confirmation != nil },
            set: { if !$0 { confirmation = nil } }), presenting: confirmation) { target in
            Button("Keep", role: .cancel) {}
            Button("Delete from TorBox", role: .destructive) {
                Task { await model.deleteFromTorBox(target.item, session: target.session) }
            }
        } message: { target in
            Text("This permanently removes “\(target.item.name)” and all its files from TorBox. Any pending save will stop. Files on your Mac stay in place.")
        }
    }
}

private struct DownloadBar: View {
    let value: Double
    var color: Color = .orangeRed

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(Color.white.opacity(0.12))
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: geometry.size.width * max(0, min(value, 1)))
                }
        }
        .frame(height: 5)
        .accessibilityElement()
        .accessibilityLabel("Download progress")
        .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
    }
}

private struct TransferRow: View {
    @Environment(AppModel.self) private var model
    @State private var checking = false
    @State private var linkVerified = false
    @State private var linkProblem: String?
    let transfer: Transfer
    var cancel: () -> Void
    private var value: TransferProgress { model.progress[transfer.id] ?? TransferProgress(received: 0, total: transfer.expectedSize, speed: 0) }
    var body: some View {
        HStack(spacing: 16) {
            TransferArtwork(title: transfer.selection.title, icon: "arrow.down.to.line",
                            tint: transfer.phase == .downloading ? .orangeRed : .muted)
            VStack(alignment: .leading, spacing: 8) {
                Text(transfer.selection.displayName ?? transfer.filename).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    .help(transfer.filename)
                DownloadBar(value: value.fraction, color: transfer.phase == .downloading ? .orangeRed : .muted)
                HStack(spacing: 10) {
                    if checking {
                        Text("Checking with TorBox…")
                    } else if let issue = linkProblem {
                        Text(issue).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    } else if linkVerified && transfer.phase == .paused {
                        Label("Link verified", systemImage: "checkmark.circle.fill").foregroundStyle(Color.positive)
                        if transfer.expectedSize > 0 { Text(Format.bytes(transfer.expectedSize)) }
                        Text("Ready to resume")
                    } else if let problem = transfer.problem {
                        Text(problem).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(transfer.phase.rawValue.capitalized).fontWeight(.semibold)
                            .foregroundStyle(transfer.phase == .downloading ? Color.orangeRed : .soft)
                        if value.received > 0 { Text(Format.bytes(value.received) + (value.total > 0 ? " of \(Format.bytes(value.total))" : "")) }
                        if value.speed > 0 && transfer.phase == .downloading {
                            Text("\(Format.bytes(Int64(value.speed)))/s")
                            if value.total > value.received {
                                Text("\(Format.time(Double(value.total - value.received) / value.speed)) left")
                            }
                        }
                        Spacer()
                        if value.total > 0 { Text(value.fraction, format: .percent.precision(.fractionLength(0))) }
                    }
                }.foregroundStyle(Color.soft).font(.system(size: 12.5)).monospacedDigit()
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                if transfer.phase == .paused || transfer.phase == .failed {
                    if transfer.origin != nil {
                        Button("Check link") {
                            checking = true
                            linkVerified = false
                            linkProblem = nil
                            Task {
                                defer { checking = false }
                                do {
                                    try await model.checkLink(transfer)
                                    linkVerified = true
                                } catch is CancellationError {
                                } catch { linkProblem = HTTP.friendly(error) }
                            }
                        }
                        .buttonStyle(ActionStyle(.secondary, compact: true))
                        .help("Check the TorBox link and file size without saving the file")
                        .disabled(checking)
                    }
                    GlyphButton(symbol: transfer.phase == .failed ? "arrow.clockwise" : "play.fill", help: transfer.phase == .failed ? "Retry" : "Resume", solid: true) {
                        linkVerified = false
                        linkProblem = nil
                        model.resume(transfer.id)
                    }.disabled(checking)
                } else {
                    GlyphButton(symbol: "pause.fill", help: "Pause", solid: true) { model.pause(transfer.id) }
                }
                GlyphButton(symbol: "xmark", help: "Cancel transfer", tint: .soft, action: cancel)
            }
        }.plate()
    }
}
