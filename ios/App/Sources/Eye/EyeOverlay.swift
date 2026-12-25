import PorchlightKit
import SwiftUI

/// Where the eye looks, and how strong its light is.
struct Gaze: Equatable {
    var x, y, light: CGFloat

    mutating func approach(_ goal: Gaze, _ part: CGFloat) {
        x += (goal.x - x) * part
        y += (goal.y - y) * part
        light += (goal.light - light) * part
    }
}

/// The eye above the map, for the Eye theme. It is not a place on the map:
/// it is the button that shows everybody.
struct EyeOverlay: View {
    @Environment(ThemeStore.self) private var themes
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSaving = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var memory = Memory()
    let pins: [Pin]
    let selected: Pin.Who?
    let eyes: MapEyes
    let center: CGPoint
    /// False while another screen covers the map.
    let isOnScreen: Bool
    let showEveryone: () -> Void

    /// Between two frames. It is not shown, so changing it draws nothing again.
    private final class Memory {
        var gaze: Gaze?
        var last: Date?
    }

    var body: some View {
        ZStack {
            Group {
                if themes.eyeMoves, isOnScreen, !reduceMotion, !isSaving {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                        picture(follow(context.date), Self.seconds(context.date))
                    }
                } else {
                    // Still, but it looks at whoever is chosen, as soon as the map stops.
                    let _ = eyes.moves
                    picture(goal(.now, turns: false), 2)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            Button(action: showEveryone) { Ellipse().fill(.clear).contentShape(.ellipse) }
                .buttonStyle(.plain)
                .frame(width: 156, height: 74)
                .position(center)
                .accessibilityLabel(say("Mostra tutti sulla mappa", "Show everybody on the map"))
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
            isSaving = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    private func picture(_ gaze: Gaze, _ time: Double) -> some View {
        ZStack {
            Air(center: center, gaze: gaze, time: time)
            EyeView(unit: 78, look: CGSize(width: gaze.x - center.x, height: gaze.y - center.y), time: time).position(center)
        }
    }

    /// Small numbers: the shader works with 32 bits.
    private static func seconds(_ date: Date) -> Double { date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6_000) }

    private func follow(_ now: Date) -> Gaze {
        let goal = goal(now, turns: true)
        var gaze = memory.gaze ?? goal
        let passed = min(0.2, now.timeIntervalSince(memory.last ?? now))
        gaze.approach(goal, 1 - exp(-passed * 5.8))
        memory.gaze = gaze
        memory.last = now
        return gaze
    }

    private func goal(_ now: Date, turns: Bool) -> Gaze {
        if let pin = pins.first(where: { $0.who == selected }), let point = eyes.point(pin) {
            return Gaze(x: point.x, y: point.y, light: pin.isLit ? 1 : 0.35)
        }
        let lit = pins.filter { $0.isLit && $0.who != .me }
        guard !lit.isEmpty else { return Gaze(x: center.x, y: center.y + 200, light: 0) }
        // With nobody chosen it looks around, at people with a signal.
        let pin = lit[turns ? Int(now.timeIntervalSinceReferenceDate / 5) % lit.count : 0]
        guard let point = eyes.point(pin) else { return Gaze(x: center.x, y: center.y + 200, light: 0) }
        return Gaze(x: point.x, y: point.y, light: 0.62)
    }
}

/// The map during a pause: whoever puts on the ring disappears, and the sleepy
/// eye looks only at the ring. Nothing moves.
struct RingOverlay: View {
    /// The middle of the eye, the same as when it is open.
    let eye: CGPoint
    /// Where the panel begins.
    let floor: CGFloat

    var body: some View {
        // The ring fills about half of the height of its picture.
        let top = eye.y + 42
        let side = max(150, min(270, (floor - top) * 1.6))
        let ring = CGPoint(x: eye.x, y: max((eye.y + floor) / 2, top + side * 0.27))
        ZStack {
            Air(center: eye, gaze: Gaze(x: ring.x, y: ring.y, light: 0.8), time: 2).opacity(0.55)
            EyeView(unit: 78, look: CGSize(width: 0, height: 100), time: 2, open: 0.42).position(eye)
            RingView().frame(width: side, height: side).position(ring)
        }
        .accessibilityHidden(true)
    }
}

/// Glow, beam and sparks.
private struct Air: View {
    let center: CGPoint
    let gaze: Gaze
    let time: Double

    var body: some View {
        Canvas { context, _ in
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - 150, y: center.y - 150, width: 300, height: 300)),
                with: .radialGradient(
                    Gradient(colors: [.hex(0xFF6014).opacity(0.34), .hex(0xFF6014).opacity(0)]), center: center, startRadius: 20, endRadius: 150
                )
            )
            beam(context)
            for index in 0..<11 {
                let speed = 0.5 + Double(index * 7 % 10) / 14
                let start = Double(index * 37 % 130 - 65)
                let rise = (Double(index) / 11 + time * 0.11 * speed).truncatingRemainder(dividingBy: 1)
                let radius = 1.3 * speed + 0.3
                let x = center.x + start + sin(time * speed + start) * 7
                let y = center.y - 9 - rise * 74
                context.fill(
                    Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                    with: .color(Color(red: 1, green: (150 + 60 * (1 - rise)) / 255, blue: 80 / 255).opacity(0.8 * sin(rise * .pi)))
                )
            }
        }
    }

    /// Many thin layers, one inside the other: soft edges without a blur.
    private func beam(_ context: GraphicsContext) {
        let (dx, dy) = (gaze.x - center.x, gaze.y - center.y)
        let far = hypot(dx, dy)
        guard gaze.light > 0.01, far > 1 else { return }
        let (nx, ny) = (-dy / far, dx / far)
        let light = GraphicsContext.Shading.linearGradient(
            Gradient(stops: [
                .init(color: .hex(0xFFAA50).opacity(0), location: 0), .init(color: .hex(0xFF963C).opacity(0.05 * gaze.light), location: 0.3),
                .init(color: .hex(0xFF963C).opacity(0.034 * gaze.light), location: 1),
            ]),
            startPoint: center, endPoint: CGPoint(x: gaze.x, y: gaze.y)
        )
        let angle = Angle(radians: atan2(ny, nx))
        for layer in 1...16 {
            let (near, width) = (CGFloat(layer) * 0.5, CGFloat(layer) * 2.8)
            var path = Path()
            path.move(to: CGPoint(x: center.x + nx * near, y: center.y + ny * near))
            path.addArc(center: CGPoint(x: gaze.x, y: gaze.y), radius: width, startAngle: angle, endAngle: angle + .degrees(180), clockwise: true)
            path.addLine(to: CGPoint(x: center.x - nx * near, y: center.y - ny * near))
            path.closeSubpath()
            context.fill(path, with: light)
        }
    }
}
