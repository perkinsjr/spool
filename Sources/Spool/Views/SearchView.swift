import SwiftUI

struct BrowseView: View {
    @Environment(AppModel.self) private var model
    @Environment(BrowseState.self) private var browse
    let kind: MediaKind
    let columns: Int
    @State private var genre = ""
    @State private var titles: [Title] = []
    @State private var issue: String?
    @State private var busy = false
    @State private var more = true
    @State private var offset = 0
    @State private var retry = 0

    private let genres = ["Action", "Adventure", "Animation", "Comedy", "Crime", "Documentary", "Drama", "Family", "Fantasy", "History", "Horror", "Mystery", "Romance", "Sci-Fi", "Thriller", "War", "Western"]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 23) {
                PageHeading(title: kind.name) {
                    ValueMenu(value: genre.isEmpty ? "All genres" : genre) {
                        Button("All genres") { genre = "" }
                        Divider()
                        ForEach(genres, id: \.self) { item in Button(item) { genre = item } }
                    }
                }
                if !titles.isEmpty { PosterGrid(titles: titles, columns: columns) }
                if let issue {
                    InlineError(message: issue) { retry += 1 }
                } else if busy {
                    if titles.isEmpty { Placeholders(columns: columns) }
                    else { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
                } else if titles.isEmpty {
                    EmptyPanel(icon: "film", title: "No titles found", description: "Try a different genre.")
                } else if more {
                    Button("Load more") { offset = titles.count }.buttonStyle(ActionStyle()).frame(maxWidth: .infinity)
                }
            }.padding(.horizontal, 32).padding(.bottom, 36)
        }
        .id(genre)
        .onChange(of: genre) { _, _ in offset = 0 }
        .task(id: "\(genre)-\(offset)-\(retry)") {
            busy = true
            issue = nil
            let current = genre
            let start = offset
            let home = kind == .movie ? browse.movies : browse.shows
            if start == 0 { titles = [] }
            do {
                let batch: [Title]
                if current.isEmpty && start == 0 && !home.isEmpty { batch = home }
                else { batch = try await model.catalog.browse(kind, genre: current, skip: start) }
                try Task.checkCancellation()
                let existing = Set(titles.map(\.key))
                let unique = batch.filter { !existing.contains($0.key) }
                titles.append(contentsOf: unique)
                more = !unique.isEmpty && batch.count >= 25
            } catch {
                guard !Task.isCancelled else { return }
                issue = HTTP.friendly(error)
            }
            busy = false
        }
    }
}

struct SearchView: View {
    @Environment(AppModel.self) private var model
    var columns: Int
    @State private var filter: MediaKind?
    @State private var results: [MediaKind: [Title]] = [:]
    @State private var failures: [MediaKind: String] = [:]
    @State private var loading = Set<MediaKind>()
    @State private var retry = 0
    private var term: String { model.query.trimmed }
    private var source: SourceInput? { try? SourceInput.parse(term) }
    private var visible: [MediaKind] { filter.map { [$0] } ?? MediaKind.allCases }
    private var local: [LocalMovie] {
        model.state.movies.filter { $0.title.localizedCaseInsensitiveContains(term) || $0.path.lastPathComponent.localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if let source {
                    EmptyPanel(icon: "link", title: "Add this \(source.typeName.lowercased())",
                               description: "Review the source and your save options before sending it to TorBox.",
                               button: "Review download") {
                        model.panel = .add(Submission(release: Release(input: source, name: source.typeName), selection: Selection()))
                    }
                } else if !SourceInput.isTitleSearch(term, key: model.key) {
                    EmptyPanel(icon: "link", title: "Check the link",
                               description: "Use a valid magnet or web link without embedded login details. To open a local file, press ⌘O.",
                               button: "Add link") { model.panel = .add(nil) }
                } else {
                    PageHeading(title: "Search results") { EmptyView() }
                    HStack(spacing: 8) {
                        ChoicePill(title: "All", selected: filter == nil) { filter = nil }
                        ForEach(MediaKind.allCases, id: \.self) { kind in
                            ChoicePill(title: kind.name, selected: filter == kind) { filter = kind }
                        }
                    }
                    if filter == nil && !local.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionHeading(title: "On My Mac")
                            ForEach(local.prefix(3)) { movie in
                                Button { model.play(movie) } label: {
                                    Label(movie.title, systemImage: "play.circle.fill").font(.headline).lineLimit(1)
                                }.buttonStyle(ActionStyle(.plain))
                            }
                        }
                    }
                    ForEach(visible, id: \.self) { kind in
                        resultGroup(kind)
                    }
                    if visible.allSatisfy({ !loading.contains($0) && (results[$0] ?? []).isEmpty && failures[$0] == nil }) && (filter != nil || local.isEmpty) {
                        EmptyPanel(icon: "magnifyingglass", title: "No matches", description: "Try a shorter title, a different spelling, or paste a magnet or direct link.", button: "Add link") {
                            model.panel = .add(nil)
                        }
                    }
                }
            }.padding(.horizontal, 32).padding(.bottom, 38)
        }
        .id(term)
        .task(id: "\(retry)-\(term)") { await search() }
    }

    @ViewBuilder func resultGroup(_ kind: MediaKind) -> some View {
        let found = results[kind] ?? []
        if !found.isEmpty || loading.contains(kind) || failures[kind] != nil {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeading(title: kind.name, action: filter == nil && found.count > columns ? { filter = kind } : nil)
                if let problem = failures[kind] {
                    InlineError(message: problem) { retry += 1 }
                } else if loading.contains(kind) {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 56)
                } else {
                    PosterGrid(titles: found, columns: columns, firstRowOnly: filter == nil)
                }
            }
        }
    }

    private func search() async {
        results = [:]
        failures = [:]
        let text = String(term.prefix(180))
        guard source == nil, SourceInput.isTitleSearch(term, key: model.key) else { loading = []; return }
        loading = Set(MediaKind.allCases)
        do { try await Task.sleep(for: .milliseconds(360)) } catch { return }
        let catalog = model.catalog
        await withTaskGroup(of: (MediaKind, [Title], String?).self) { group in
            for kind in MediaKind.allCases {
                group.addTask {
                    do { return (kind, try await catalog.browse(kind, search: text), nil) }
                    catch { return (kind, [], HTTP.friendly(error)) }
                }
            }
            for await (kind, items, error) in group {
                guard !Task.isCancelled else { return }
                loading.remove(kind)
                results[kind] = items
                failures[kind] = error
            }
        }
    }
}
