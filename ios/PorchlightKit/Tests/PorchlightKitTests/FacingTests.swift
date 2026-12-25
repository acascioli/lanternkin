import Testing
@testable import PorchlightKit

@Suite("Where the phone points")
struct FacingTests {
    @Test("nothing is drawn without a north, or when the compass does not know")
    func unknown() {
        #expect(Facing(north: -1, accuracy: 10, after: nil) == nil)
        #expect(Facing(north: 90, accuracy: -1, after: nil) == nil)
        #expect(Facing(north: 90, accuracy: 91, after: nil) == nil)
        #expect(Facing(north: .nan, accuracy: 10, after: nil) == nil)
    }

    @Test("the less the compass knows, the wider the cone", arguments: [(0.0, 25.0), (25, 25), (40, 40), (60, 60), (90, 60)])
    func width(accuracy: Double, half: Double) throws {
        #expect(try #require(Facing(north: 90, accuracy: accuracy, after: nil)).halfWidth == half)
    }

    @Test("it turns the short way around the north")
    func shortWay() throws {
        let west = try #require(Facing(north: 359, accuracy: 10, after: nil))
        #expect(west.angle == 359)
        let east = try #require(Facing(north: 1, accuracy: 10, after: west))
        #expect(east.angle == 361)
        let back = try #require(Facing(north: 358, accuracy: 10, after: east))
        #expect(back.angle == 358)
    }

    @Test("after many turns it still points the right way")
    func manyTurns() throws {
        var facing: Facing?
        for step in 0..<100 { facing = Facing(north: Double(step * 50 % 360), accuracy: 10, after: facing) }
        #expect(try #require(facing).angle == 99 * 50)
    }
}
