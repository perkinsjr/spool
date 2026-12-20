import SwiftUI

struct DetailsView: View {
    @Environment(AppModel.self) private var model
    let initial: Title
    var requested: Episode?
    @State private var details: TitleDetails?
    @State private var episode: Episode?
    @State private var releases: [Release] = []
    @State private var hits = Set<String>()
    @State private var loading = true
    @State private var lookingUp = false
    @State private var problem: String?
    @State private var cacheProblem: String?
    @State private var detailProblem: String?
    @State private var quality = ""
    @State private var order = "Recommended"
    @State private var cachedOnly = false
    @State private var retry = 0
    @State private var detailRetry = 0
    @State private var manualSeason = 1
    @State private var manualNumber = 1

    private var title: Title { details?.title ?? initial }
    private var selection: Selection { Selection(title: title, episode: episode) }
    private var options: [Release] {
        let filtered = releases.filter { release in
            (quality.isEmpty || release.quality == quality) && (!cachedOnly || cached(release))
        }
        return filtered.sorted { a, b in
            if order == "Most seeders" { return (a.seeders ?? -1) > (b.seeders ?? -1) }
            if order == "Highest quality" { return a.rank > b.rank }
            if cached(a) != cached(b) { return cached(a) }
            return false
        }
    }
    private var local: LocalMovie? {
        model.state.movies.first { $0.selection.title?.key == title.key && $0.selection.episode?.id == episode?.id }
    }

    var body: some View {
        let displayed = options
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                header
                if let detailProblem {
                    InlineError(message: detailProblem) { detailRetry += 1 }
                }
                if title.kind == .series { chooseEpisode }
                sourceToolbar
                if let problem {
                    InlineError(message: problem) { retry += 1 }
                }
                if let cacheProblem {
                    InlineError(message: cacheProblem) { retry += 1 }
                }
                if loading {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Finding download sources…").foregroundStyle(Color.soft)
                    }.frame(maxWidth: .infinity, minHeight: 60)
                }
                if !displayed.isEmpty {
                    LazyVStack(spacing: 0) {
                        ForEach(displayed) { release in
                            SourceRow(release: release, isCached: cached(release)) {
                                var selection = selection
                                selection.filename = release.filename
                                model.panel = .add(Submission(release: release, selection: selection))
                            }
                            if release.id != displayed.last?.id {
                                Divider().padding(.leading, 18)
                            }
                        }
                    }.plate(padding: 0)
                } else if !loading && releases.isEmpty && (title.kind != .series || episode != nil) {
                    EmptyPanel(icon: "tray", title: "No downloadable sources found",
                               description: "Try a different episode or add your own magnet, torrent file, or direct link.",
                               button: "Add link") { model.panel = .add(nil) }
                } else if !loading && !releases.isEmpty {
                    EmptyPanel(icon: "slider.horizontal.3", title: "No matching files", description: "Try a different quality or include uncached torrents.", button: "Clear filters") {
                        quality = ""
                        cachedOnly = false
                    }
                }
            }.padding(.horizontal, SpoolLayout.inset).padding(.bottom, 42).tracksToolbar()
        }
        .task(id: detailRetry) { await fetchDetails() }
        .task(id: "\(episode?.id ?? initial.id)-\(retry)") { await fetchReleases() }
        .task(id: "\(model.profile?.id ?? -1)-\(releases.count)-\(episode?.id ?? "")-\(retry)") {
            await fetchCache()
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 25) {
            Artwork(url: title.poster, fallbackName: title.name)
                .frame(width: 148, height: 222).clipShape(RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.rule))
                .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: title.kind == .series ? "tv" : "film")
                    Text(title.kind == .series ? "TV SHOW" : (title.kind == .movie ? "MOVIE" : "INTERNET ARCHIVE"))
                        .tracking(1.5)
                }.font(.system(size: 11, weight: .bold)).foregroundStyle(Color.orangeRed)
                Text(title.name).font(.system(size: 43, weight: .bold)).tracking(-1.3).lineLimit(2).minimumScaleFactor(0.72)
                    .fixedSize(horizontal: false, vertical: true).help(title.name)
                TitleFacts(title: title)
                if !title.overview.isEmpty {
                    Text(title.overview).lineLimit(3).lineSpacing(4).font(.system(size: 14.5))
                        .foregroundStyle(.white.opacity(0.86)).textSelection(.enabled).help(title.overview)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let cast = details?.cast, !cast.isEmpty {
                    Text("With " + cast.prefix(4).joined(separator: ", "))
                        .lineLimit(1).font(.system(size: 13)).foregroundStyle(Color.soft)
                        .help(cast.joined(separator: ", "))
                }
                HStack(spacing: 10) {
                    if let local {
                        Button { model.play(local) } label: {
                            Label([local.canResume ? "Resume" : "Play", episode?.code].compactMap { $0 }.joined(separator: " "), systemImage: "play.fill")
                        }.buttonStyle(ActionStyle(.primary))
                    }
                    WatchButton(title: title)
                    if title.kind == .archive, let url = URL(string: "https://archive.org/details/\(title.id)") {
                        Link("View on Archive ↗", destination: url).foregroundStyle(Color.soft).font(.system(size: 13, weight: .medium))
                    }
                }.padding(.top, 5)
            }.frame(maxWidth: 515, alignment: .leading)
                .shadow(color: .black.opacity(0.3), radius: 4, y: 1)
            Spacer(minLength: 0)
        }
        .padding(.top, SpoolLayout.toolbarHeight + 24).padding(.bottom, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { Backdrop(title: title, detailPage: true).padding(.horizontal, -SpoolLayout.inset) }
    }

    @ViewBuilder private var chooseEpisode: some View {
        if let details, !details.episodes.isEmpty, details.episodes.contains(where: { $0.id == episode?.id }) {
            HStack(spacing: 12) {
                let currentSeason = episode?.season ?? details.seasons.first ?? 1
                let seasonEpisodes = details.episodes.filter { $0.season == currentSeason }
                ValueMenu(value: currentSeason == 0 ? "Specials" : "Season \(currentSeason)", symbol: "square.stack") {
                    ForEach(details.seasons, id: \.self) { season in
                        Button(season == 0 ? "Specials" : "Season \(season)") {
                            episode = details.episodes.first { $0.season == season }
                        }
                    }
                }
                ValueMenu(value: episode?.label ?? "Choose an episode", maxWidth: 335) {
                    ForEach(seasonEpisodes) { item in
                        Button(item.label) { episode = item }
                    }
                }.frame(maxWidth: 350, alignment: .leading)
                Spacer(minLength: 0)
                let currentIndex = seasonEpisodes.firstIndex { $0.id == episode?.id } ?? 0
                GlyphButton(symbol: "chevron.left", help: "Previous episode", solid: true) {
                    if currentIndex > 0 { episode = seasonEpisodes[currentIndex - 1] }
                }.disabled(currentIndex <= 0)
                GlyphButton(symbol: "chevron.right", help: "Next episode", solid: true) {
                    if currentIndex + 1 < seasonEpisodes.count { episode = seasonEpisodes[currentIndex + 1] }
                }.disabled(currentIndex + 1 >= seasonEpisodes.count)
                Button {
                    model.panel = .season(Season(details, number: currentSeason))
                } label: {
                    Label("Download season", systemImage: "arrow.down.to.line")
                }.buttonStyle(ActionStyle(.primary)).fixedSize()
                .help("Choose quality for all \(seasonEpisodes.count) episodes")
            }.padding(.bottom, 19).overlay(alignment: .bottom) { Divider() }
        } else if details != nil || detailProblem != nil {
            HStack(spacing: 18) {
                Stepper("Season \(manualSeason)", value: $manualSeason, in: 0...9999).fixedSize()
                Stepper("Episode \(manualNumber)", value: $manualNumber, in: 1...9999).fixedSize()
                Button("Find episode") { episode = Episode(season: manualSeason, number: manualNumber, name: "") }
                    .buttonStyle(ActionStyle(.secondary, compact: true))
                if let first = details?.episodes.first {
                    Button("Use list") { episode = first }.buttonStyle(ActionStyle(.plain, compact: true))
                }
            }.plate(padding: 13)
        }
    }

    private var sourceToolbar: some View {
        HStack(spacing: 10) {
            SectionHeading(title: "Sources", count: loading ? nil : options.count)
            if model.profile != nil, releases.contains(where: { $0.input.hash != nil }) {
                if lookingUp { ProgressView().controlSize(.small) }
                Toggle("Cached", isOn: $cachedOnly).toggleStyle(.checkbox).disabled(lookingUp)
                    .help("Only show torrents already cached on TorBox")
            }
            ValueMenu(value: quality.isEmpty ? "All qualities" : quality) {
                Button("All qualities") { quality = "" }
                ForEach(["4K","1080p","720p","480p"].filter { option in releases.contains { $0.quality == option } }, id: \.self) { item in
                    Button(item) { quality = item }
                }
            }
            ValueMenu(value: order) {
                ForEach(["Recommended", "Highest quality", "Most seeders"], id: \.self) { item in
                    Button(item) { order = item }
                }
            }
            GlyphButton(symbol: "arrow.clockwise", help: "Refresh sources", tint: .soft) { retry += 1 }
        }
    }

    private func cached(_ release: Release) -> Bool {
        release.input.hash.map { hits.contains($0) } ?? false
    }

    private func fetchDetails() async {
        detailProblem = nil
        if let requested {
            manualSeason = requested.season
            manualNumber = requested.number
            episode = requested
        }
        do {
            let result = try await model.catalog.details(initial)
            try Task.checkCancellation()
            details = result
            if initial.kind == .series {
                if let requested {
                    episode = result.episodes.first { $0.id == requested.id } ?? requested
                } else {
                    episode = result.episodes.first(where: { $0.season > 0 && $0.number > 0 }) ?? result.episodes.first
                }
            }
        } catch {
            if !Task.isCancelled { detailProblem = HTTP.friendly(error) }
        }
    }

    private func fetchReleases() async {
        problem = nil
        loading = false
        guard initial.kind != .series || episode != nil else { return }
        quality = ""
        cachedOnly = false
        loading = true
        releases = Catalog.openSources(for: initial)
        do {
            let found = try await model.catalog.releases(initial, episode: episode)
            try Task.checkCancellation()
            releases += found
        } catch {
            if Task.isCancelled { return }
            problem = HTTP.friendly(error)
        }
        loading = false
    }

    private func fetchCache() async {
        hits = []
        lookingUp = false
        cacheProblem = nil
        guard model.profile != nil, !releases.isEmpty else { cachedOnly = false; return }
        lookingUp = true
        do {
            let cached = try await model.cachedHashes(for: releases)
            try Task.checkCancellation()
            hits = cached
        } catch {
            guard !Task.isCancelled else { return }
            cacheProblem = "Couldn’t check TorBox cache. " + HTTP.friendly(error)
            cachedOnly = false
        }
        lookingUp = false
    }
}

private struct SourceRow: View {
    var release: Release
    var isCached: Bool
    var action: () -> Void
    private var badge: String {
        if !release.quality.isEmpty { return release.quality }
        if case .direct(let url) = release.input { return url.pathExtension.uppercased() }
        return "Torrent"
    }
    var body: some View {
        HStack(spacing: 15) {
            Text(badge).font(.system(size: 12, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(badge == "4K" ? Color.orangeRed : .white).frame(width: 62, height: 34)
                .background((badge == "4K" ? Color.orangeRed : .white).opacity(badge == "4K" ? 0.12 : 0.065), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 7) {
                Text(release.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    .help([release.name, release.filename].compactMap { $0 }.joined(separator: "\n"))
                HStack(spacing: 12) {
                    if isCached { Label("Cached", systemImage: "bolt.fill").foregroundStyle(Color.positive) }
                    if !release.size.isEmpty { Text(release.size) }
                    if let seeders = release.seeders { Label("\(seeders)", systemImage: "person.2.fill").help("\(seeders) seeders") }
                    Text(release.input.typeName)
                    Text(release.provider).lineLimit(1)
                }.font(.system(size: 12)).foregroundStyle(Color.soft)
            }
            Spacer(minLength: 0)
            Button(action: action) { Label("Download", systemImage: "arrow.down.to.line") }
                .buttonStyle(ActionStyle(.secondary, compact: true)).fixedSize()
        }.padding(.horizontal, 17).padding(.vertical, 16)
    }
}
