import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drop = false
    @State private var shade: CGFloat = 0
    private var hasBackdrop: Bool {
        model.query.trimmed.isEmpty && (model.page == .discover || (model.page == .library && model.libraryShowID != nil))
    }

    var body: some View {
        @Bindable var model = model
        ZStack {
            HStack(spacing: 0) {
                Sidebar().frame(width: 212)
                Rectangle().fill(Color.rule).frame(width: 1)
                GeometryReader { geometry in
                    let width = max(1, geometry.size.width - 2 * SpoolLayout.inset)
                    let columns = min(10, max(4, Int((width + SpoolLayout.posterGap) / 165)))
                    ZStack(alignment: .top) {
                        workspace(columns: columns, width: width)
                            .padding(.top, hasBackdrop ? 0 : SpoolLayout.toolbarHeight + 5)
                            .disabled(model.detail != nil)
                            .accessibilityHidden(model.detail != nil)
                        if let title = model.detail {
                            DetailsView(initial: title, requested: model.detailEpisode).id(title.key).background(Color.ink)
                        }
                        ToolbarView()
                            .background(Color.ink.opacity(hasBackdrop || model.detail != nil ? shade : 1))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .onPreferenceChange(ToolbarShade.self) { shade = $0 ?? 0 }
                }
            }
            .background(Color.ink)
            .disabled(model.playing != nil)
            .accessibilityHidden(model.playing != nil)

            if let movie = model.playing {
                PlayerView(movie: movie, settings: model.playbackSettings).id(movie.id).zIndex(5)
            }
            if let notice = model.notice, model.playing == nil {
                VStack {
                    Spacer()
                    HStack(spacing: 9) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.positive)
                        Text(notice).lineLimit(2).font(.system(size: 13, weight: .medium))
                        GlyphButton(symbol: "xmark", help: "Dismiss", size: 21, tint: .soft) { model.notice = nil }
                    }.padding(.horizontal, 15).padding(.vertical, 11)
                        .background(Color.raised, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.14)))
                        .shadow(color: .black.opacity(0.5), radius: 15, y: 5).frame(maxWidth: 600)
                        .padding(.bottom, 26)
                }.transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if drop {
                RoundedRectangle(cornerRadius: 17).fill(Color.orangeRed.opacity(0.09))
                    .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(Color.orangeRed, lineWidth: 3))
                    .padding(9).allowsHitTesting(false)
            }
        }
        .background(WindowSetup())
        .ignoresSafeArea()
        .environment(model.browse)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.notice)
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, model.playing == nil, model.panel == nil else { return false }
            model.openFiles(urls)
            return true
        } isTargeted: { drop = $0 }
        .sheet(item: $model.panel) { panel in
            Group {
                switch panel {
                case .connect: ConnectPanel()
                case .add(let submission): AddPanel(submission: submission)
                case .season(let season): SeasonPanel(season: season)
                case .files(let id): FilesPanel(id: id)
                }
            }.environment(model).preferredColorScheme(.dark).tint(.orangeRed)
        }
        .alert("Spool", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK") { model.alert = nil }
        } message: { Text(model.alert ?? "") }
        .task {
            while !Task.isCancelled {
                await model.browse.refresh(model.catalog)
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.browse.refresh(model.catalog) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didUnhideNotification)) { _ in
            Task { await model.browse.refresh(model.catalog, force: true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didDeminiaturizeNotification)) { _ in
            Task { await model.browse.refresh(model.catalog, force: true) }
        }
    }

    @ViewBuilder private func workspace(columns: Int, width: CGFloat) -> some View {
        if !model.query.trimmed.isEmpty {
            SearchView(columns: columns)
        } else {
            switch model.page {
            case .discover: DiscoverView(columns: columns, width: width)
            case .movies: BrowseView(kind: .movie, columns: columns).id(Page.movies)
            case .shows: BrowseView(kind: .series, columns: columns).id(Page.shows)
            case .watchlist: WatchlistView(columns: columns)
            case .library: LibraryView()
            case .downloads: DownloadsView()
            case .settings: SettingsView()
            }
        }
    }
}

private struct WindowSetup: NSViewRepresentable {
    final class Content: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.isMovableByWindowBackground = true
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.backgroundColor = NSColor(Color.ink)
            window.titlebarSeparatorStyle = .none
        }
    }
    func makeNSView(context: Context) -> Content { Content() }
    func updateNSView(_ nsView: Content, context: Context) {}
}

private struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                BrandMark().frame(width: 32, height: 32)
                Text("Spool").font(.system(size: 27, weight: .bold, design: .rounded)).tracking(-0.8)
            }.padding(.leading, 11).padding(.top, 45).padding(.bottom, 34)

            Text("Browse").eyebrow().padding(.leading, 14).padding(.bottom, 12)
            VStack(spacing: 4) { ForEach([Page.discover, .movies, .shows]) { SidebarButton(page: $0) } }
            Text("Library").eyebrow().padding(.leading, 14).padding(.bottom, 12).padding(.top, 33)
            VStack(spacing: 4) { ForEach([Page.watchlist, .downloads, .library]) { SidebarButton(page: $0) } }
            Spacer(minLength: 16)
            SidebarButton(page: .settings)
            Rectangle().fill(Color.rule).frame(height: 1).padding(.horizontal, 7).padding(.vertical, 14)
            Button {
                if model.profile == nil { model.panel = .connect } else { model.navigate(.settings) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "shippingbox").font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Color.white)
                        .frame(width: 34, height: 34).background(Color.raised, in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("TorBox").font(.system(size: 14, weight: .semibold))
                        if model.profile != nil {
                            HStack(spacing: 5) {
                                Circle().fill(Color.positive).frame(width: 6, height: 6)
                                Text("Connected").font(.system(size: 12)).foregroundStyle(Color.soft)
                            }
                        } else {
                            Text(model.restoring ? "Connecting…" : (model.state.hasLogin ? "Reconnect" : "Connect account"))
                                .font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.9).foregroundStyle(Color.orangeRed)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.muted)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.horizontal, 7).padding(.bottom, 22)
        }
        .padding(.horizontal, 14).background(Color.rail)
    }
}

private struct SidebarButton: View {
    @Environment(AppModel.self) private var model
    @State private var hovered = false
    var page: Page
    var selected: Bool { model.page == page && model.query.trimmed.isEmpty }
    var body: some View {
        Button { model.navigate(page) } label: {
            HStack(spacing: 12) {
                Image(systemName: page.symbol).symbolVariant(selected ? .fill : .none)
                    .font(.system(size: 16, weight: .medium)).frame(width: 20)
                    .foregroundStyle(selected ? Color.orangeRed : (hovered ? .white : .soft))
                Text(page.rawValue).font(.system(size: 14.5, weight: selected ? .semibold : .medium))
                Spacer(minLength: 1)
                if page == .downloads, model.activeCount > 0 {
                    Text("\(model.activeCount)").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.black).padding(.horizontal, 6).frame(minWidth: 18, minHeight: 18).background(Color.orangeRed, in: Capsule())
                }
            }
            .padding(.horizontal, 13).frame(height: 43)
            .foregroundStyle(selected || hovered ? Color.white : Color.soft)
            .background(selected ? Color.orangeRed.opacity(0.115) : Color.white.opacity(hovered ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }.accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ToolbarView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focus: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 14) {
            if model.detail != nil || (model.page == .library && model.libraryShowID != nil && model.query.trimmed.isEmpty) {
                GlyphButton(symbol: "chevron.left", help: "Back", size: 35, solid: true) { model.back() }
            }
            HStack(spacing: 11) {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium)).foregroundStyle(focus ? Color.orangeRed : .muted)
                TextField("", text: $model.query, prompt: Text("Search movies and TV shows").foregroundColor(.soft))
                    .textFieldStyle(.plain).font(.system(size: 14.5)).focused($focus)
                    .accessibilityLabel("Search movies and TV shows")
                    .onSubmit { focus = false }
                    .onChange(of: model.query) { _, _ in model.detail = nil }
                    .onExitCommand { model.query = ""; focus = false }
                if model.query.isEmpty {
                    Text("⌘ K").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.muted).padding(.horizontal, 5).padding(.vertical, 3)
                        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.rule))
                } else {
                    GlyphButton(symbol: "xmark.circle.fill", help: "Clear search", size: 24, tint: .muted) {
                        model.query = ""
                        focus = false
                    }
                }
            }.padding(.leading, 14).padding(.trailing, 10).frame(maxWidth: 410).frame(height: 42)
                .background(Color.plate.opacity(0.78), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(focus ? Color.orangeRed : Color.white.opacity(0.16)))
                .onChange(of: focus) { _, value in model.searchFocus = value }
                .onChange(of: model.searchFocus) { _, value in focus = value }
            Spacer(minLength: 10)
            if model.detail == nil, model.query.trimmed.isEmpty, [.discover, .movies, .shows].contains(model.page) {
                CatalogRefresh()
            }
            Button { model.panel = .add(nil) } label: {
                HStack(spacing: 8) { Image(systemName: "plus").fontWeight(.semibold); Text("Add link") }
            }.buttonStyle(ActionStyle(.glass)).help("Add a magnet, torrent file, or direct link (⌘L)")
        }
        .padding(.horizontal, SpoolLayout.inset).frame(height: SpoolLayout.toolbarHeight)
    }
}

private struct CatalogRefresh: View {
    @Environment(AppModel.self) private var model
    @Environment(BrowseState.self) private var browse

    var body: some View {
        let status = browse.status(for: model.page)
        let age = status.date.map { BrowseState.age(since: $0, now: browse.now) }
        let text = status.busy ? "Refreshing…" : status.failed ? "Refresh failed" : age ?? "Refresh"
        let date = status.date.map { "Last successful check \($0.formatted(date: .abbreviated, time: .standard))" }
        Button { Task { await browse.refresh(model.catalog, force: true) } } label: {
            HStack(spacing: 7) {
                Text(text).font(.system(size: 12, weight: .medium))
                if status.busy { ProgressView().controlSize(.small).frame(width: 17) }
                else { Image(systemName: "arrow.clockwise").font(.system(size: 14, weight: .semibold)) }
            }
            .foregroundStyle(status.failed && !status.busy ? Color.orangeRed : Color.white.opacity(0.88))
            .shadow(color: .black.opacity(0.65), radius: 3, y: 1)
            .frame(height: 36).contentShape(Rectangle())
        }
        .fixedSize().buttonStyle(.plain).disabled(status.busy)
        .accessibilityLabel("Refresh catalog").accessibilityValue(text)
        .help(["Refresh catalog", date].compactMap { $0 }.joined(separator: "\n"))
    }
}
