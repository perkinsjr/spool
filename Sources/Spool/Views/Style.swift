import SwiftUI

extension Color {
    static let ink = Color(red: 0.049, green: 0.050, blue: 0.059)
    static let rail = Color(red: 0.073, green: 0.074, blue: 0.086)
    static let plate = Color(red: 0.106, green: 0.108, blue: 0.122)
    static let raised = Color(red: 0.146, green: 0.147, blue: 0.165)
    static let orangeRed = Color(red: 1.0, green: 0.402, blue: 0.202)
    static let soft = Color(white: 0.72)
    static let muted = Color(red: 0.566, green: 0.57, blue: 0.612)
    static let rule = Color.white.opacity(0.085)
    static let positive = Color(red: 0.34, green: 0.83, blue: 0.60)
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
    init(_ kind: Kind = .secondary, compact: Bool = false) { self.kind = kind; self.compact = compact }

    func makeBody(configuration: Configuration) -> some View {
        StyledLabel(configuration: configuration, kind: kind, compact: compact)
    }

    private struct StyledLabel: View {
        @Environment(\.isEnabled) private var enabled
        @State private var hovered = false
        var configuration: Configuration
        var kind: Kind
        var compact: Bool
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
            case .glass: .white.opacity(0.14)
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
                .frame(height: compact ? 32 : 40)
                .background(background, in: RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous))
                .overlay {
                    if kind == .secondary || kind == .glass {
                        RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous).strokeBorder(Color.white.opacity(0.09))
                    }
                }
                .contentShape(Rectangle())
                .brightness(hovered && enabled ? 0.065 : 0)
                .opacity(!enabled ? 0.4 : (configuration.isPressed ? 0.7 : 1))
                .onHover { hovered = $0 }
                .animation(.easeOut(duration: 0.12), value: hovered)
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

struct EmptyPanel: View {
    let icon: String
    let title: String
    let description: String
    var button: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 30, weight: .regular)).foregroundStyle(Color.muted)
                .frame(width: 72, height: 72).background(.white.opacity(0.045), in: Circle()).padding(.bottom, 4)
            Text(title).font(.system(size: 21, weight: .semibold))
            Text(description).font(.system(size: 14)).foregroundStyle(Color.soft)
                .multilineTextAlignment(.center).lineSpacing(3).frame(maxWidth: 370).fixedSize(horizontal: false, vertical: true)
            if let button, let action {
                Button(button, action: action).buttonStyle(ActionStyle(.primary)).padding(.top, 10)
            }
        }.padding(.vertical, 45).frame(maxWidth: .infinity)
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

struct SectionHeading: View {
    let title: String
    var count: Int? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(title).font(.system(size: 22, weight: .bold)).tracking(-0.55)
            if let count { Text("\(count)").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.muted) }
            Spacer()
            if let action {
                Button(action: action) {
                    HStack(spacing: 6) {
                        Text("View all")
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
            Text(title).font(.system(size: 32, weight: .bold)).tracking(-0.9).lineLimit(1)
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
                .padding(.horizontal, 14).frame(height: 32)
                .background(selected ? Color.white : (hovered ? .raised : .plate), in: Capsule())
                .contentShape(Capsule())
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ValueMenu<Content: View>: View {
    var value: String
    var maxWidth: CGFloat? = nil
    @ViewBuilder var content: Content
    var body: some View {
        Menu(content: { content }) {
            HStack(spacing: 10) {
                Text(value).lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            }.font(.system(size: 13, weight: .medium)).frame(maxWidth: maxWidth)
                .padding(.horizontal, 13).frame(height: 34)
                .background(Color.raised, in: RoundedRectangle(cornerRadius: 9))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal: maxWidth == nil, vertical: true)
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
