import SwiftUI

/// The parent supplies the size, so a late image can never resize the scroll view.
struct Backdrop: View {
    let title: Title?
    var detailPage = false
    var local: LocalMovie?
    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 912
            ZStack(alignment: .trailing) {
                Color.ink
                RadialGradient(colors: [Color.orangeRed.opacity(0.22), .clear],
                               center: UnitPoint(x: 0.73, y: 0.44), startRadius: 0, endRadius: geo.size.width * 0.49)
                BrandMark().frame(width: geo.size.height * 0.71, height: geo.size.height * 0.71)
                    .opacity(0.16).rotationEffect(.degrees(-9)).padding(.trailing, geo.size.width * 0.12)
                Group {
                    if let title {
                        Artwork(url: title.background, showFallback: false)
                    } else if let local {
                        LocalThumbnail(movie: local)
                    }
                }.frame(width: geo.size.width * (detailPage ? 0.73 : 0.85))
                LinearGradient(stops: [
                    .init(color: .ink, location: detailPage ? 0.27 : 0.15),
                    .init(color: .ink.opacity(0.85), location: detailPage ? 0.47 : 0.34),
                    .init(color: .ink.opacity(narrow ? 0.67 : 0.40), location: detailPage ? 0.65 : 0.56),
                    .init(color: .ink.opacity(narrow && detailPage ? 0.55 : 0), location: 0.87)
                ], startPoint: .leading, endPoint: .trailing)
                LinearGradient(stops: [
                    .init(color: .ink.opacity(0.88), location: 0),
                    .init(color: .ink.opacity(0.58), location: 0.10),
                    .init(color: .clear, location: 0.28),
                    .init(color: .clear, location: 0.54),
                    .init(color: .ink.opacity(0.33), location: 0.76),
                    .init(color: .ink.opacity(0.92), location: 0.94),
                    .init(color: .ink, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct Spotlight: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let features: [Title]
    let width: CGFloat
    @State private var selection = 0
    private var index: Int { selection % features.count }
    private var title: Title { features[index] }
    private var compact: Bool { width < 770 }
    private var size: CGFloat { min(68, max(38, width * 0.057)) }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: compact ? 10 : 14) {
                HStack(spacing: 11) {
                    HStack(spacing: 3) {
                        ForEach(0..<3, id: \.self) { index in
                            RoundedRectangle(cornerRadius: 1.5)
                                .frame(width: 4, height: 13).opacity(1 - Double(index) * 0.25)
                        }
                    }.transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.36, d: 1, tx: 2, ty: 0))
                    Text("SPOTLIGHT").font(.system(size: 11, weight: .bold)).tracking(2)
                }.foregroundStyle(Color.orangeRed).padding(.leading, 2)
                Text(title.name).font(.system(size: size, weight: .bold))
                    .tracking(-size * 0.035).lineLimit(2).minimumScaleFactor(0.72)
                    .fixedSize(horizontal: false, vertical: true).help(title.name)
                TitleFacts(title: title)
                if !title.overview.isEmpty {
                    Text(title.overview).font(.system(size: compact ? 14 : 15)).foregroundStyle(.white.opacity(0.85))
                        .lineSpacing(4).lineLimit(compact ? 2 : 3).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: min(465, width * 0.6), alignment: .leading)
                        .help(title.overview)
                }
                HStack(spacing: 11) {
                    Button { model.open(title) } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "arrow.down.to.line").fontWeight(.bold)
                            Text("Find downloads")
                        }
                    }.buttonStyle(ActionStyle(.primary, prominent: true))
                    WatchButton(title: title, compact: compact, prominent: true)
                }.padding(.top, compact ? 7 : 10)
            }
            .contentTransition(.opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: title.key)
            .frame(width: min(680, width * 0.67), alignment: .leading)
            .padding(.top, SpoolLayout.toolbarHeight + 18)
            .padding(.bottom, compact ? 22 : 32)
            if features.count > 1 {
                HStack(spacing: 9) {
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        ForEach(features.indices, id: \.self) { i in
                            Button { selection = i } label: {
                                Capsule().fill(i == index ? Color.orangeRed : .white.opacity(0.48))
                                    .frame(width: compact ? 13 : 21, height: 3)
                                    .padding(.horizontal, 3).frame(height: 34).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(features[i].name).accessibilityLabel(features[i].name)
                                .accessibilityAddTraits(i == index ? .isSelected : [])
                        }
                    }.padding(.trailing, 8)
                    arrow("chevron.left", label: "Previous title", step: -1)
                    arrow("chevron.right", label: "Next title", step: 1)
                }.padding(.bottom, compact ? 26 : 36)
            }
        }
        .padding(.horizontal, SpoolLayout.inset)
        .frame(maxWidth: .infinity, minHeight: compact ? 358 : min(520, max(417, width * 0.44)), alignment: .bottomLeading)
        .background {
            ZStack {
                Backdrop(title: title).id(title.key).transition(.opacity)
            }.animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: title.key)
        }
    }

    private func arrow(_ name: String, label: String, step: Int) -> some View {
        GlyphButton(symbol: name, help: label, size: 38) {
            selection = (index + step + features.count) % features.count
        }
        .background(Color.ink.opacity(0.6), in: Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.28)))
    }
}

struct WatchProgress: View {
    var value: Double
    var body: some View {
        GeometryReader { bounds in
            Capsule().fill(.white.opacity(0.28))
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.orangeRed).frame(width: bounds.size.width * min(1, max(0, value)))
                }
        }
        .frame(height: 4).accessibilityHidden(true)
    }
}

extension LocalMovie {
    var remainingLabel: String {
        guard duration > 0, duration.isFinite, position.isFinite else { return "\(Format.time(position)) watched" }
        let minutes = Int(ceil(min(31_536_000, max(1, duration - position)) / 60))
        if minutes < 60 { return "\(minutes) min left" }
        return "\(minutes / 60)h" + (minutes % 60 == 0 ? "" : " \(minutes % 60)m") + " left"
    }
}

struct ResumeCard: View {
    @Environment(AppModel.self) private var model
    @State private var hovered = false
    let movie: LocalMovie

    var body: some View {
        let episode = LocalLibrary.identify(movie)
        let name = episode?.0 ?? movie.title
        let caption = [episode?.1.code, movie.remainingLabel].compactMap { $0 }.joined(separator: "  ·  ")
        let shape = RoundedRectangle(cornerRadius: SpoolLayout.tileRadius, style: .continuous)
        Button { model.play(movie) } label: {
            ZStack(alignment: .bottomLeading) {
                LocalThumbnail(movie: movie)
                LinearGradient(stops: [.init(color: .clear, location: 0.24),
                                       .init(color: .black.opacity(0.65), location: 0.76),
                                       .init(color: .ink.opacity(0.96), location: 1)], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 11) {
                        Image(systemName: "play.fill").font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.ink).padding(.leading, 2).frame(width: 34, height: 34)
                            .background(hovered ? Color.orangeRed : .white, in: Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text(name).font(.system(size: 16, weight: .semibold))
                            Text(caption).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.89))
                        }.lineLimit(1)
                    }
                    WatchProgress(value: movie.progress)
                }.padding(.horizontal, 16).padding(.bottom, 14)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(hovered ? 0.55 : 0.13)))
            .contentShape(shape)
        }
        .buttonStyle(.plain).onHover { hovered = $0 }.help(movie.playbackTitle)
        .accessibilityLabel("Continue \(name), \(caption)")
    }
}
