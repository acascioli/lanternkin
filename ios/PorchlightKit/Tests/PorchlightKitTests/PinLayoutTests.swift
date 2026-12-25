import CoreGraphics
import Testing
@testable import PorchlightKit

@Suite struct PinLayoutTests {
    @Test func `pins that do not touch stay where they are`() {
        #expect(PinLayout.shifts([CGPoint(x: 0, y: 0), CGPoint(x: 60, y: 0), CGPoint(x: 0, y: 60)], spacing: CGSize(width: 60, height: 60)) == [.zero, .zero, .zero])
        #expect(PinLayout.shifts([], spacing: CGSize(width: 60, height: 60)) == [])
    }

    @Test func `two people at home stand side by side, in a fixed order`() {
        let shifts = PinLayout.shifts([CGPoint(x: 101, y: 200), CGPoint(x: 99, y: 200)], spacing: CGSize(width: 60, height: 60))
        // Around the middle of the group, which is x = 100.
        #expect(shifts == [CGVector(dx: -31, dy: 0), CGVector(dx: 31, dy: 0)])
    }

    @Test func `pins chained by others make one group`() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 400, y: 0)]
        let placed = zip(points, PinLayout.shifts(points, spacing: CGSize(width: 60, height: 60))).map { CGPoint(x: $0.x + $1.dx, y: $0.y + $1.dy) }
        #expect(placed == [CGPoint(x: -10, y: 0), CGPoint(x: 50, y: 0), CGPoint(x: 110, y: 0), CGPoint(x: 400, y: 0)])
    }

    @Test func `more than four go on a second row`() {
        let points = Array(repeating: CGPoint(x: 200, y: 300), count: 5)
        let placed = zip(points, PinLayout.shifts(points, spacing: CGSize(width: 60, height: 60))).map { CGPoint(x: $0.x + $1.dx, y: $0.y + $1.dy) }
        #expect(Set(placed.map(\.y)) == [270, 330])
        for (i, a) in placed.enumerated() {
            for b in placed.dropFirst(i + 1) { #expect(hypot(a.x - b.x, a.y - b.y) >= 60) }
        }
    }

    /// A figure is taller than it is wide: it needs more room above than beside.
    @Test func `figures keep their distance by width and by height`() {
        let spacing = CGSize(width: 60, height: 90)
        #expect(PinLayout.shifts([CGPoint(x: 0, y: 0), CGPoint(x: 60, y: 0), CGPoint(x: 0, y: 90)], spacing: spacing) == [.zero, .zero, .zero])
        #expect(PinLayout.shifts([CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 80)], spacing: spacing) == [CGVector(dx: -30, dy: 40), CGVector(dx: 30, dy: -40)])
        let points = Array(repeating: CGPoint(x: 200, y: 300), count: 5)
        #expect(Set(zip(points, PinLayout.shifts(points, spacing: spacing)).map { $0.y + $1.dy }) == [255, 345])
    }
}
