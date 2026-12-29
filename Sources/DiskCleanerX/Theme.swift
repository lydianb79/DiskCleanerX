import SwiftUI

/// DiskCleanerX's design system: brand colours from the app icon, spacing, and shared building blocks.
enum Brand {
    static let cyan = Color(red: 0.16, green: 0.80, blue: 0.94)
    static let indigo = Color(red: 0.33, green: 0.38, blue: 0.95)
    static let violet = Color(red: 0.45, green: 0.25, blue: 0.86)
    static let mint = Color(red: 0.20, green: 0.86, blue: 0.72)

    /// The accent used for buttons, selection and highlights.
    static let accent = indigo

    static var gradient: LinearGradient {
        LinearGradient(colors: [cyan, indigo, violet], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static var ringGradient: AngularGradient {
        AngularGradient(colors: [cyan, indigo, violet, cyan], center: .center)
    }
}

enum Metrics {
    static let page: CGFloat = 28
    static let gap: CGFloat = 18
    static let cardPadding: CGFloat = 20
    static let radius: CGFloat = 16
}

extension Font {
    static let heroTitle = Font.system(size: 30, weight: .bold, design: .rounded)
    static let pageTitle = Font.system(size: 22, weight: .bold, design: .rounded)
    static let statValue = Font.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit()
}

// MARK: Cards

struct CardModifier: ViewModifier {
    var padding: CGFloat = Metrics.cardPadding
    var tint: Color?

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                    .fill(tint.map { AnyShapeStyle($0.opacity(0.09)) } ?? AnyShapeStyle(.background.secondary))
            }
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                    .strokeBorder(tint.map { AnyShapeStyle($0.opacity(0.25)) } ?? AnyShapeStyle(.separator), lineWidth: 0.5)
            }
    }
}

extension View {
    func card(padding: CGFloat = Metrics.cardPadding, tint: Color? = nil) -> some View {
        modifier(CardModifier(padding: padding, tint: tint))
    }
}

// MARK: Icon tiles, badges, headers

/// A white symbol on a coloured rounded square, like the icons in System Settings.
struct IconTile: View {
    let symbol: String
    var color: Color = Brand.accent
    var size: CGFloat = 22
    var useBrandGradient = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.52, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background {
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(useBrandGradient ? AnyShapeStyle(Brand.gradient) : AnyShapeStyle(color.gradient))
            }
            .accessibilityHidden(true)
    }
}

struct SizeBadge: View {
    let text: String
    var highlighted = false

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium).monospacedDigit())
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(highlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            .background(highlighted ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(.quaternary), in: Capsule())
    }
}

/// Title block at the top of every screen.
struct PageHeader<Trailing: View>: View {
    let symbol: String
    var color: Color = Brand.accent
    var useBrandGradient = false
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            IconTile(symbol: symbol, color: color, size: 48, useBrandGradient: useBrandGradient)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.pageTitle)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            trailing()
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(symbol: String, color: Color = Brand.accent, useBrandGradient: Bool = false, title: String, subtitle: String) {
        self.init(symbol: symbol, color: color, useBrandGradient: useBrandGradient, title: title, subtitle: subtitle) {
            EmptyView()
        }
    }
}

/// A short reassurance line under a page header.
struct SafetyNote: View {
    let text: String

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "checkmark.shield.fill").foregroundStyle(.green)
        }
        .font(.callout)
        .card(padding: 12, tint: .green)
    }
}

// MARK: Notices

enum NoticeKind {
    case info, warning, success

    var color: Color {
        switch self {
        case .info: return Brand.accent
        case .warning: return .orange
        case .success: return .green
        }
    }
}

/// One consistent banner style for everything DiskCleanerX needs to tell the user.
struct NoticeCard<Actions: View>: View {
    let kind: NoticeKind
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(kind.color)
                .frame(width: 34, height: 34)
                .background(kind.color.opacity(0.15), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            actions()
        }
        .card(padding: 14, tint: kind.color)
        .accessibilityElement(children: .contain)
    }
}

// MARK: Buttons

/// The main call to action: brand gradient capsule.
struct BrandButtonStyle: ButtonStyle {
    var large = true

    func makeBody(configuration: Configuration) -> some View {
        BrandButtonBody(configuration: configuration, large: large)
    }

    private struct BrandButtonBody: View {
        let configuration: ButtonStyleConfiguration
        let large: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(large ? .headline : .callout.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, large ? 22 : 14)
                .padding(.vertical, large ? 10 : 6)
                .background(Brand.gradient, in: Capsule())
                .shadow(color: Brand.indigo.opacity(isEnabled ? 0.35 : 0), radius: 8, y: 3)
                .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.4)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == BrandButtonStyle {
    static var brand: BrandButtonStyle { BrandButtonStyle() }
    static var brandSmall: BrandButtonStyle { BrandButtonStyle(large: false) }
}

// MARK: Ring

/// A circular progress ring in the brand gradient.
struct ProgressRing: View {
    let progress: Double
    var lineWidth: CGFloat = 10

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(min(progress, 1), 0))
                .stroke(Brand.ringGradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.3), value: progress)
        }
    }
}
