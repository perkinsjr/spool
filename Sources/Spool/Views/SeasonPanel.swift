import SwiftUI

struct SeasonPanel: View {
    @Environment(AppModel.self) private var model
    let season: Season
    @State private var quality = ""
    @State private var cachedOnly = true
    @State private var automatic = true
    @State private var sources: SeasonSources?
    @State private var message = "Finding episodes…"
    @State private var issue: String?
    @State private var attempt = 0
    @State private var added = 0
    @State private var stopping = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PanelHeading(title: "Download season", locked: model.isAdding)
            HStack(spacing: 15) {
                Artwork(url: season.title.poster).frame(width: 44, height: 66)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.rule))
                VStack(alignment: .leading, spacing: 6) {
                    Text(season.title.name).font(.system(size: 18, weight: .bold)).tracking(-0.4).lineLimit(2)
                    Text("\(season.name)  ·  \(episodeCount(season.episodes.count))").foregroundStyle(Color.soft)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background { Backdrop(title: season.title, detailPage: true) }
            .clipShape(RoundedRectangle(cornerRadius: SpoolLayout.tileRadius))
            .overlay(RoundedRectangle(cornerRadius: SpoolLayout.tileRadius).strokeBorder(Color.rule))
            if model.profile == nil {
                if model.restoring { ProgressView().controlSize(.small) }
                else { SignInView() }
            } else {
                VStack(alignment: .leading, spacing: 16) { options }
                    .task(id: attempt) { await scan() }
            }
        }
        .padding(24).frame(width: 560)
        .background(Color.rail)
        .interactiveDismissDisabled(model.isAdding)
        .onAppear { automatic = model.state.saveAutomatically }
    }

    @ViewBuilder private var options: some View {
        let plan = quality.isEmpty ? nil : sources?.plan(quality: quality, cachedOnly: cachedOnly)
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose video quality").font(.system(size: 14, weight: .semibold))
            HStack(spacing: 9) {
                ForEach(SeasonSources.qualities, id: \.self) { value in
                    let selected = quality == value
                    Button { quality = value } label: {
                        VStack(spacing: 4) {
                            Text(value).font(.system(size: 15, weight: .bold))
                            if let sources {
                                let count = sources.available(value, cachedOnly: cachedOnly)
                                Text("\(count) \(cachedOnly ? "cached" : "available")")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(selected ? Color.ink : (count > 0 ? Color.positive : Color.muted))
                            }
                        }.frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ActionStyle(selected ? .primary : .secondary, height: 56))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Cached only").font(.system(size: 14, weight: .semibold))
                    Text(cachedOnly ? "Skip episodes that aren’t cached on TorBox at this quality." :
                        "Prefer cached files. TorBox may take longer to fetch the rest.")
                        .font(.system(size: 12.5)).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle("Cached only", isOn: $cachedOnly).toggleStyle(.switch).labelsHidden()
            }
        }.disabled(model.isAdding)

        if let issue {
            InlineError(message: issue) { attempt += 1 }
        } else if sources == nil {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(message).foregroundStyle(Color.soft).monospacedDigit()
            }.frame(height: 44)
        } else if let plan {
            review(plan)
        } else {
            if let sources, season.episodes.allSatisfy({ sources.existing.contains($0.id) }) {
                Label("All episodes are saved or in Downloads", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.positive).frame(height: 32)
            } else {
                Text("Choose a quality to review the episodes.").foregroundStyle(Color.soft).frame(height: 32)
            }
        }

        Toggle("Save to this Mac when ready", isOn: $automatic)
            .toggleStyle(.checkbox).disabled(model.isAdding)
        HStack(spacing: 12) {
            if model.isAdding {
                ProgressView().controlSize(.small)
                Text(stopping ? "Finishing the current request…" : "Added \(added) of \(plan?.count ?? 0) episodes…")
                    .monospacedDigit().foregroundStyle(Color.soft)
                Spacer()
                Button("Stop") { stopping = true }.buttonStyle(ActionStyle(.secondary)).disabled(stopping)
            } else {
                Button("Cancel") { model.panel = nil }.buttonStyle(ActionStyle(.plain))
                Spacer()
                let count = plan?.count ?? 0
                Button {
                    if let plan { submit(plan) }
                } label: {
                    Label((automatic ? "Download " : "Add ") + (count > 0 ? episodeCount(count) : "episodes"),
                          systemImage: automatic ? "arrow.down.to.line" : "shippingbox")
                }.buttonStyle(ActionStyle(.primary)).disabled(count == 0 || issue != nil)
            }
        }
    }

    private func review(_ plan: SeasonPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                let existing = plan.rows.filter { $0.status == .existing }.count
                let remaining = plan.rows.count - existing
                let uncached = plan.rows.filter { $0.status == .uncached }.count
                Text(remaining == 0 ? "All episodes are saved or in Downloads" :
                     "\(plan.count) of \(remaining) available at \(quality)" + (uncached > 0 ? "  ·  \(uncached) uncached" : ""))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                GlyphButton(symbol: "arrow.clockwise", help: "Check again", size: 24, tint: .soft) {
                    attempt += 1
                }.disabled(model.isAdding)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(plan.rows) { row in
                        HStack(spacing: 9) {
                            Text(row.episode.code).monospacedDigit().foregroundStyle(Color.muted)
                            Text(row.episode.name).lineLimit(1)
                            Spacer(minLength: 4)
                            let tint: Color = row.status == .cached ? .positive : row.status == .existing ? .soft : .orange
                            Text(row.status.rawValue).font(.system(size: 11.5, weight: .semibold)).fixedSize()
                                .foregroundStyle(tint).padding(.horizontal, 8).frame(height: 21)
                                .background(tint.opacity(0.1), in: Capsule())
                        }
                        .font(.system(size: 12.5, weight: .medium)).frame(height: 32)
                        .help(row.release?.name ?? row.status.rawValue)
                    }
                }.padding(.horizontal, 12).padding(.vertical, 6)
            }.frame(height: min(128, CGFloat(plan.rows.count) * 32 + 12))
                .background(Color.ink, in: RoundedRectangle(cornerRadius: 9))
        }
    }

    private func episodeCount(_ count: Int) -> String { count == 1 ? "1 episode" : "\(count) episodes" }

    private func scan() async {
        issue = nil
        sources = nil
        do {
            sources = try await model.scanSeason(season) { message = $0 }
        } catch {
            if !Task.isCancelled { issue = HTTP.friendly(error) }
        }
    }

    private func submit(_ plan: SeasonPlan) {
        stopping = false
        added = 0
        Task {
            do {
                let count = try await model.submitSeason(plan, automatic: automatic, progress: { added = $0 },
                                                         shouldStop: { stopping })
                model.panel = nil
                model.showingTransfers = false
                model.navigate(.downloads)
                model.toast(count == 0 ? "These episodes are already in Downloads." : "Added \(episodeCount(count)) to TorBox.")
            } catch {
                sources = nil
                issue = HTTP.friendly(error)
            }
        }
    }
}
