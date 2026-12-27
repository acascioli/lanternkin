import SwiftUI

/// Somebody as a lamp: lit when their phone is speaking, an empty outline when it is not.
struct Lamp: View {
    @Environment(\.theme) private var theme
    let text: String
    let isLit: Bool
    var size: CGFloat = 40
    /// On the map the outline is dashed and filled, to be seen over the streets.
    var isOnMap = false

    init(_ text: String, isLit: Bool, size: CGFloat = 40, isOnMap: Bool = false) {
        self.text = text
        self.isLit = isLit
        self.size = size
        self.isOnMap = isOnMap
    }

    var body: some View {
        Text(text)
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(isLit ? theme.onLamp : theme.soft)
            .frame(width: size, height: size)
            .background(isLit ? theme.lamp : (isOnMap ? theme.sheet : .clear), in: .circle)
            .overlay {
                if isOnMap {
                    Circle().strokeBorder(
                        isLit ? theme.lampEdge : theme.off,
                        style: StrokeStyle(lineWidth: 3, dash: isLit ? [] : [5, 4])
                    )
                } else if !isLit {
                    Circle().strokeBorder(theme.off, lineWidth: 2)
                }
            }
            .accessibilityHidden(true)
    }
}

extension String {
    /// The letter in the lamp. A first emoji stays whole.
    var initial: String { first.map { String($0).uppercased() } ?? "?" }
}

struct BigButton: ButtonStyle {
    enum Kind { case main, quiet, lamp }

    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    var kind = Kind.main
    var isWide = true

    func makeBody(configuration: Configuration) -> some View {
        let (back, front): (Color, Color) = switch kind {
        case .main: (theme.ink, theme.background)
        case .quiet: (theme.fill, theme.ink)
        case .lamp: (theme.lamp, theme.onLamp)
        }
        configuration.label
            .labelStyle(Tight())
            .fontWeight(.semibold)
            .multilineTextAlignment(.center)
            .foregroundStyle(front)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: isWide ? .infinity : nil, minHeight: 52)
            .background(back, in: .rect(cornerRadius: 16))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .contentShape(.rect(cornerRadius: 16))
    }

    private struct Tight: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 9) {
                configuration.icon.imageScale(.medium)
                configuration.title
            }
        }
    }
}

extension ButtonStyle where Self == BigButton {
    static func big(_ kind: BigButton.Kind = .main, wide: Bool = true) -> BigButton { BigButton(kind: kind, isWide: wide) }
}

/// A round button over the map.
struct FloatingButton: View {
    @Environment(\.theme) private var theme
    let label: String
    let icon: String
    var hasDot = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(theme.ink)
                .frame(width: 48, height: 48)
                .background(theme.float, in: .circle)
                .shadow(color: .black.opacity(0.2), radius: 5, y: 2)
                .overlay(alignment: .topTrailing) {
                    if hasDot {
                        Circle().fill(Color.warning).stroke(theme.float, lineWidth: 2).frame(width: 12, height: 12)
                    }
                }
        }
        .accessibilityLabel(label)
    }
}

/// A whole screen: close button, large title, content that scrolls, and buttons at the bottom.
struct Page<Content: View, Footer: View>: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let title: String
    var back: String? = "chevron.left"
    var backLabel = say("Indietro", "Back")
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let back {
                    Button { dismiss() } label: {
                        Image(systemName: back)
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .background(theme.fill, in: .circle)
                    }
                    .foregroundStyle(theme.ink)
                    .accessibilityLabel(backLabel)
                }
                Text(title)
                    .font(theme.title(34))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        // With large text a page can end exactly above the button: this shows that there is more.
        .scrollIndicatorsFlash(onAppear: true)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Without buttons the page goes on down to the edge of the screen.
            if Footer.self != EmptyView.self {
                VStack(spacing: 10) { footer }
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity)
                    .background(theme.background)
            }
        }
        .overlay(alignment: .top) { underStatusBar }
        .background(theme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    /// What scrolls up fades out before the clock, instead of passing behind it.
    private var underStatusBar: some View {
        LinearGradient(colors: [theme.background, theme.background.opacity(0)], startPoint: .top, endPoint: .bottom)
            .frame(height: 12)
            .background(alignment: .top) { Color.clear.frame(height: 0).background(theme.background, ignoresSafeAreaEdges: .top) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// "Batteria  62%". With large text the value goes below its label.
struct FactRow: View {
    @Environment(\.theme) private var theme
    let label: String
    let value: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { labelText; Spacer(minLength: 8); valueText }
            VStack(alignment: .leading, spacing: 2) { labelText; valueText }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 11)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private var labelText: some View { Text(label).foregroundStyle(theme.soft) }
    private var valueText: some View { Text(value).fontWeight(.semibold) }
}

private let panelMargin: CGFloat = 20

/// The panel at the bottom of the map.
struct Panel<Content: View>: View {
    @Environment(\.theme) private var theme
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, panelMargin)
            .padding(.top, 14)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26)
                    .fill(theme.sheet)
                    .shadow(color: .black.opacity(theme.isDark ? 0.45 : 0.16), radius: 14, y: -4)
                    .ignoresSafeArea(edges: .bottom)
            }
    }
}

/// Inside a `Panel`. The content scrolls only when it does not fit in `maxHeight` together with the
/// buttons. With large text these must not end up out of sight.
struct FittingScroll<Content: View, Buttons: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons
    @State private var buttonsHeight: CGFloat = 65

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                content
                // As wide as the panel: what scrolls is cut at the edge, and figures are a little wider than their place.
                ScrollView { content.padding(.horizontal, panelMargin) }
                    .scrollIndicatorsFlash(onAppear: true)
                    .padding(.horizontal, -panelMargin)
            }
            .frame(maxHeight: max(80, maxHeight - buttonsHeight))
            .fixedSize(horizontal: false, vertical: true)
            buttons.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { buttonsHeight = $0 }
        }
    }
}
