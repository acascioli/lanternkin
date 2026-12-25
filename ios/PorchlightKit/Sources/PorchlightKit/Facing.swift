/// Where the top of the phone points, as drawn on a map with the north above.
public struct Facing: Equatable, Sendable {
    /// Degrees clockwise from the north. It can pass 360 or go below zero, so that
    /// a drawing that follows it always turns the short way.
    public let angle: Double
    /// Half the opening of the cone, in degrees: wider when the compass is less sure.
    public let halfWidth: Double

    /// Nil when the direction is not known well enough to be shown.
    public init?(north: Double, accuracy: Double, after previous: Facing?) {
        guard (0...360).contains(north), (0...90).contains(accuracy) else { return nil }
        if let previous {
            angle = previous.angle + (north - previous.angle).remainder(dividingBy: 360)
        } else {
            angle = north
        }
        halfWidth = min(60, max(25, accuracy))
    }
}
