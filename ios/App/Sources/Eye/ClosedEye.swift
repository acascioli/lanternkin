import SwiftUI

/// The eye during a pause: closed, with the last embers under the lid. It has
/// the outline of the open one (`lid` in Eye.msl) and it does not move.
struct ClosedEye: View {
    /// Half width, on a canvas of 200 points.
    private static let unit = 80.0
    private static let middle = CGPoint(x: 100, y: 100)

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 200, y: size.height / 200)
            glow(context)
            smoke(context)
            lashes(context)
            lid(context)
            embers(context)
        }
        .accessibilityHidden(true)
    }

    private static func outline(_ u: Double) -> Double { 0.45 * pow(max(0, 1 - u * u), 0.85) }
    /// Where the lids meet: low, as when somebody sleeps. In the middle it would look like a mouth.
    private static func seam(_ u: Double) -> Double { 0.75 * outline(u) }

    /// A curve from one corner of the eye towards the other.
    private static func curve(from: Double = -1, to: Double = 1, _ height: (Double) -> Double) -> [CGPoint] {
        (0...80).map { step in
            let u = from + (to - from) * Double(step) / 80
            return CGPoint(x: middle.x + u * unit, y: middle.y + height(u) * unit)
        }
    }

    private static func line(_ points: [CGPoint]) -> Path { Path { $0.addLines(points) } }

    private func glow(_ context: GraphicsContext) {
        context.fill(Path(ellipseIn: CGRect(x: 0, y: 0, width: 200, height: 200)), with: .radialGradient(
            Gradient(colors: [.hex(0xFF6014).opacity(0.22), .clear]), center: CGPoint(x: 100, y: 118), startRadius: 10, endRadius: 80
        ))
    }

    /// What is left of the flames.
    private func smoke(_ context: GraphicsContext) {
        var context = context
        context.addFilter(.blur(radius: 2.2))
        for (x, height, width, strength) in [(-26.0, 40.0, 5.0, 0.2), (4, 58, 7, 0.26), (31, 34, 4.5, 0.18)] {
            let foot = CGPoint(x: Self.middle.x + x, y: Self.middle.y - Self.outline(x / Self.unit) * Self.unit)
            let wisp = (0...40).map { step in
                let rise = Double(step) / 40
                return CGPoint(x: foot.x + sin(rise * 5.4 + x) * 7 * rise, y: foot.y - rise * height)
            }
            context.stroke(Self.line(wisp), with: .linearGradient(
                Gradient(colors: [.hex(0xD8C4B6).opacity(strength), .clear]), startPoint: foot, endPoint: CGPoint(x: foot.x, y: foot.y - height)
            ), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
    }

    /// Points of fire under the lid, spread like a fan.
    private func lashes(_ context: GraphicsContext) {
        for index in -4...4 {
            let u = Double(index) * 0.19
            let root = CGPoint(x: Self.middle.x + u * Self.unit, y: Self.middle.y + Self.seam(u) * Self.unit)
            let length = 17 + 5 * abs(u)
            let tip = CGPoint(x: root.x + u * 24, y: root.y + length)
            let bend = CGPoint(x: root.x + u * 4, y: root.y + length * 0.6)
            var lash = Path()
            lash.move(to: CGPoint(x: root.x - 2.4, y: root.y - 1))
            lash.addQuadCurve(to: tip, control: CGPoint(x: bend.x - 1.4, y: bend.y))
            lash.addQuadCurve(to: CGPoint(x: root.x + 2.4, y: root.y - 1), control: CGPoint(x: bend.x + 1.4, y: bend.y))
            lash.closeSubpath()
            context.fill(lash, with: .linearGradient(
                Gradient(colors: [.hex(0xFF8A2E), .hex(0xA03A0A).opacity(0.7)]), startPoint: root, endPoint: tip
            ))
        }
    }

    /// One dark lid over the round eye behind it.
    private func lid(_ context: GraphicsContext) {
        let top = Self.curve { -Self.outline($0) }
        context.fill(Self.line(top + Self.curve(Self.seam).reversed()), with: .radialGradient(
            Gradient(stops: [.init(color: .hex(0x7A4A37), location: 0), .init(color: .hex(0x4A2E26), location: 0.45), .init(color: .hex(0x1E1414), location: 1)]),
            center: CGPoint(x: 100, y: Self.middle.y - 0.05 * Self.unit), startRadius: 0, endRadius: 0.95 * Self.unit
        ))
        context.stroke(Self.line(top), with: Self.fading(.hex(0xE0702A), 0.7), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        let fold = Self.curve(from: -0.86, to: 0.86) { -0.68 * Self.outline($0) }
        context.stroke(Self.line(fold), with: Self.fading(.hex(0x140D0D), 0.75), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
    }

    private func embers(_ context: GraphicsContext) {
        let seam = Self.line(Self.curve(from: -0.98, to: 0.98, Self.seam))
        var soft = context
        soft.addFilter(.blur(radius: 5))
        soft.stroke(seam, with: Self.fading(.hex(0xFF6A14), 0.8), style: StrokeStyle(lineWidth: 7, lineCap: .round))
        context.stroke(seam, with: Self.fading(.hex(0xFF7A1E), 1), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        context.stroke(seam, with: Self.fading(.hex(0xFFD9A0), 0.95, reach: 0.3), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
    }

    /// Strong in the middle, nothing at the corners.
    private static func fading(_ color: Color, _ strength: Double, reach: Double = 0.5) -> GraphicsContext.Shading {
        .linearGradient(
            Gradient(stops: [
                .init(color: color.opacity(0), location: 0.5 - reach), .init(color: color.opacity(strength), location: 0.5),
                .init(color: color.opacity(0), location: 0.5 + reach),
            ]),
            startPoint: CGPoint(x: middle.x - unit, y: middle.y), endPoint: CGPoint(x: middle.x + unit, y: middle.y)
        )
    }
}
