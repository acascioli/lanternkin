import PorchlightKit
import SwiftUI

/// A person: the figure they chose, or the lamp with their initial.
struct Portrait: View {
    let name: String
    let figure: Figure?
    let isLit: Bool
    var size: CGFloat = 40

    var body: some View {
        if let figure {
            // Larger than a lamp, over the empty space around it: rows keep their height and names stay in line.
            Miniature(figure: figure, isLit: isLit, width: size * 1.3).frame(width: size, height: size * 1.1)
        } else {
            Lamp(name.initial, isLit: isLit, size: size)
        }
    }
}

/// A figure on its base. The base is the lamp: lit when the phone is speaking, dashed when it is not.
struct Miniature: View {
    /// The drawings made by figures/build.mjs, with the middle of the base at (43, 81).
    private static let drawing = CGSize(width: 86, height: 94)
    private static let ground = CGPoint(x: 43, y: 81)

    @Environment(\.theme) private var theme
    let figure: Figure
    let isLit: Bool
    let width: CGFloat

    static func height(width: CGFloat) -> CGFloat { width * drawing.height / drawing.width }
    /// How far the middle of the base is from the top.
    static func ground(width: CGFloat) -> CGFloat { width * ground.y / drawing.width }

    var body: some View {
        Image("Figures/\(figure)")
            .resizable()
            .grayscale(isLit ? 0 : 1)
            // Together they mix the drawing with its light outline: a dark figure would weigh more than a lit one.
            .contrast(isLit ? 1 : 0.6)
            .brightness(isLit ? 0 : 0.18)
            .background { Canvas { context, size in base(context, size.width / Self.drawing.width) } }
            .frame(width: width, height: Self.height(width: width))
            .accessibilityHidden(true)
    }

    private func base(_ context: GraphicsContext, _ scale: CGFloat) {
        var context = context
        context.scaleBy(x: scale, y: scale)
        let top = CGRect(x: Self.ground.x - 28, y: Self.ground.y - 7, width: 56, height: 14)
        var side = Path()
        side.move(to: CGPoint(x: top.minX, y: top.midY))
        side.addLine(to: CGPoint(x: top.minX, y: top.midY + 5))
        side.addCurve(
            to: CGPoint(x: top.maxX, y: top.midY + 5),
            control1: CGPoint(x: top.minX, y: top.midY + 14), control2: CGPoint(x: top.maxX, y: top.midY + 14)
        )
        side.addLine(to: CGPoint(x: top.maxX, y: top.midY))
        side.closeSubpath()
        context.fill(side, with: .color(isLit ? theme.lampSide : theme.off))
        context.fill(Path(ellipseIn: top), with: .color(isLit ? theme.lamp : theme.offBase))
        context.stroke(
            Path(ellipseIn: top), with: .color(isLit ? theme.lampEdge.opacity(0.5) : theme.off),
            style: StrokeStyle(lineWidth: isLit ? 1 : 1.6, dash: isLit ? [] : [4, 3])
        )
    }
}

extension Figure {
    @MainActor var title: String {
        switch self {
        case .archmage: say("Arcimago", "Archmage")
        case .ranger: say("Ranger elfica", "Elven ranger")
        case .dwarf: say("Nano guerriero", "Dwarf warrior")
        case .dragon: say("Drago", "Dragon")
        case .knight: say("Cavaliere spaziale", "Space knight")
        case .mech: "Mech"
        case .astronaut: say("Astronauta", "Astronaut")
        case .xeno: "Xeno"
        case .horror: say("Orrore cosmico", "Cosmic horror")
        case .hacker: "Hacker"
        case .vigilante: "Vigilante"
        case .ronin: "Ronin"
        }
    }
}
