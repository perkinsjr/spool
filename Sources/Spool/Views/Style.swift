import SwiftUI

extension Color {
    static let ink = Color(red: 0.043, green: 0.047, blue: 0.063)
    static let rail = Color(red: 0.067, green: 0.071, blue: 0.090)
    static let plate = Color(red: 0.094, green: 0.102, blue: 0.125)
    static let raised = Color(red: 0.141, green: 0.149, blue: 0.18)
    static let orangeRed = Color(red: 1, green: 0.445, blue: 0.25)
    static let soft = Color(red: 0.77, green: 0.78, blue: 0.82)
    static let muted = Color(red: 0.61, green: 0.62, blue: 0.68)
    static let rule = Color.white.opacity(0.10)
    static let positive = Color(red: 0.41, green: 0.87, blue: 0.69)
}

enum SpoolLayout {
    static let inset: CGFloat = 36
    static let toolbarHeight: CGFloat = 82
    static let posterGap: CGFloat = 16
    static let tileRadius: CGFloat = 14
}

struct ToolbarShade: PreferenceKey {
    // Keep a real zero (a detail screen at the top) distinct from siblings without a backdrop.
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() ?? value }
}

extension View {
    /// Blend the fixed toolbar into the page as the backdrop scrolls out of view.
    func tracksToolbar() -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: ToolbarShade.self,
                    value: min(1, max(0, -geometry.frame(in: .scrollView).minY / 64)))
            }
        }
    }
}

struct BrandMark: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 40, y: size.height / 40)
            for (i, part) in BrandPaths.shapes.enumerated() {
                context.fill(Path(part), with: .color(Color(nsColor: BrandPaths.colors[i])))
            }
        }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}

struct ActionStyle: ButtonStyle {
    enum Kind { case primary, secondary, glass, plain, danger }
    let kind: Kind
    var compact: Bool
    var height: CGFloat
    init(_ kind: Kind = .secondary, compact: Bool = false, prominent: Bool = false, height: CGFloat? = nil) {
        self.kind = kind; self.compact = compact
        self.height = height ?? (compact ? 34 : prominent ? 46 : 40)
    }

    func makeBody(configuration: Configuration) -> some View {
        StyledLabel(configuration: configuration, kind: kind, compact: compact, height: height)
    }

    private struct StyledLabel: View {
        @Environment(\.isEnabled) private var enabled
        @State private var hovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var configuration: Configuration
        var kind: Kind
        var compact: Bool
        var height: CGFloat
        var foreground: Color {
            switch kind {
            case .primary: .black.opacity(0.92)
            case .danger: .red
            case .plain: hovered ? .white : .soft
            default: .white
            }
        }
        var background: Color {
            switch kind {
            case .primary: .orangeRed
            case .glass: .ink.opacity(0.58)
            case .secondary: .raised
            case .danger: .red.opacity(0.09)
            case .plain: .clear
            }
        }
        var body: some View {
            configuration.label
                .font(.system(size: compact ? 12.5 : 14, weight: .semibold))
                .foregroundStyle(foreground)
                .lineLimit(1)
                .padding(.horizontal, kind == .plain ? 5 : (compact ? 12 : 17))
                .frame(height: height)
                .background {
                    let shape = RoundedRectangle(cornerRadius: compact ? 9 : 11, style: .continuous)
                    shape.fill(background)
                    if kind == .primary {
                        shape.fill(LinearGradient(colors: [.white.opacity(0.11), .clear], startPoint: .top, endPoint: .bottom))
                        shape.strokeBorder(.white.opacity(0.13))
                    }
                }
                .overlay {
                    if kind == .secondary || kind == .glass {
                        RoundedRectangle(cornerRadius: compact ? 9 : 11, style: .continuous).strokeBorder(Color.white.opacity(kind == .glass ? 0.25 : 0.09))
                    }
                }
                .contentShape(Rectangle())
                .brightness(hovered && enabled ? 0.075 : 0)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.982 : 1)
                .opacity(!enabled ? 0.4 : (configuration.isPressed ? 0.7 : 1))
                .onHover { hovered = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}

struct GlyphButton: View {
    @State private var hovered = false
    let symbol: String
    let help: String
    var size: CGFloat = 32
    var tint: Color = .white
    var solid = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size * 0.43, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(.white.opacity(hovered ? 0.17 : (solid ? 0.09 : 0)), in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help).onHover { hovered = $0 }
    }
}

struct EmptyArtwork: View {
    var symbol: String
    var body: some View {
        ZStack {
            RadialGradient(colors: [Color.orangeRed.opacity(0.14), .clear], center: .center, startRadius: 15, endRadius: 92)
                .frame(width: 184, height: 184)
            ForEach([-1.0, 1.0], id: \.self) { direction in
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.raised.gradient).frame(width: 58, height: 73)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.12)))
                    .rotationEffect(.degrees(15 * direction))
                    .offset(x: 26 * direction, y: 4)
            }
            RoundedRectangle(cornerRadius: 16)
                .fill(LinearGradient(colors: [Color(red: 0.32, green: 0.20, blue: 0.16), .plate],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 66, height: 82)
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.orangeRed.opacity(0.37)))
                .shadow(color: .black.opacity(0.44), radius: 10, y: 8)
                .overlay(Image(systemName: symbol).font(.system(size: 27, weight: .medium)).foregroundStyle(Color.orangeRed))
        }
        .frame(height: 100).accessibilityHidden(true)
    }
}

struct EmptyPanel: View {
    let icon: String
    let title: String
    let description: String
    var button: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 12) {
            EmptyArtwork(symbol: icon).padding(.bottom, 8)
            Text(title).font(.system(size: 23, weight: .bold)).tracking(-0.6)
            Text(description).font(.system(size: 14)).foregroundStyle(Color.soft)
                .multilineTextAlignment(.center).lineSpacing(3).frame(maxWidth: 370).fixedSize(horizontal: false, vertical: true)
            if let button, let action {
                Button(button, action: action).buttonStyle(ActionStyle(.primary)).padding(.top, 10)
            }
        }.padding(.vertical, 48).frame(maxWidth: .infinity)
    }
}

struct InlineError: View {
    let message: String
    var retry: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            Text(message).font(.system(size: 13)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let retry { Button("Retry", action: retry).buttonStyle(ActionStyle(.secondary, compact: true)) }
        }
        .padding(13).background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct FilterField: View {
    @Binding var text: String
    var prompt: String
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium))
                .foregroundStyle(focused ? Color.orangeRed : Color.muted)
            TextField(prompt, text: $text).textFieldStyle(.plain).focused($focused).accessibilityLabel(prompt)
                .onExitCommand { text = ""; focused = false }
            if !text.isEmpty {
                GlyphButton(symbol: "xmark.circle.fill", help: "Clear filter", size: 21, tint: .muted) { text = "" }
            }
        }
        .padding(.horizontal, 12).frame(height: 36)
        .background(Color.plate, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(focused ? Color.orangeRed : Color.rule))
    }
}

struct SectionHeading: View {
    let title: String
    var count: Int? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(title).font(.system(size: 23, weight: .bold)).tracking(-0.7).accessibilityAddTraits(.isHeader)
            if let count { Text("\(count)").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.muted) }
            Spacer()
            if let action {
                Button(action: action) {
                    HStack(spacing: 6) {
                        Text("See all")
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                    }
                }.buttonStyle(ActionStyle(.plain, compact: true))
            }
        }.frame(minHeight: 32)
    }
}

struct PageHeading<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .center) {
            Text(title).font(.system(size: 34, weight: .bold)).tracking(-1.0).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
        }.padding(.vertical, 4)
    }
}

struct ChoicePill: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selected ? Color.ink : Color.soft)
                .padding(.horizontal, 15).frame(height: 35)
                .background(selected ? Color.white : (hovered ? .raised : .clear), in: Capsule())
                .contentShape(Capsule())
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ValueMenu<Content: View>: View {
    var value: String
    var maxWidth: CGFloat? = nil
    var symbol: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        Menu(content: { content }) {
            HStack(spacing: 9) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.soft)
                }
                Text(value).lineLimit(1).truncationMode(.tail)
                if maxWidth != nil { Spacer(minLength: 0) }
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.soft)
            }
            .font(.system(size: 13, weight: .medium))
            .frame(maxWidth: maxWidth)
            .padding(.horizontal, 13).frame(height: 36)
            .background(Color.plate, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.rule))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize(horizontal: maxWidth == nil, vertical: true)
    }
}

struct SortMenu: View {
    @Environment(AppModel.self) private var model
    let section: SortSection

    var body: some View {
        let current = model.sortOrder(for: section)
        let label = section == .movies || section == .shows ? "Sort loaded titles" : "Sort by"
        ValueMenu(value: current.label, symbol: "arrow.up.arrow.down") {
            Picker(label, selection: Binding(get: { current }, set: { model.setSortOrder($0, for: section) })) {
                ForEach(section.options, id: \.self) { order in Text(order.label).tag(order) }
            }.pickerStyle(.inline)
        }.accessibilityLabel("Sort by \(current.label)").help(label)
    }
}

extension View {
    func plate(padding: CGFloat = 18) -> some View {
        self.padding(padding)
            .background(Color.plate, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.rule))
    }

    func eyebrow() -> some View {
        font(.system(size: 10.5, weight: .bold)).tracking(1.2).foregroundStyle(Color.muted).textCase(.uppercase)
    }
}
