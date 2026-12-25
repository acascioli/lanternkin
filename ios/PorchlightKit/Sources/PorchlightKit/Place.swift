import Foundation

/// A place that can always be drawn. The numbers come from other phones, and the
/// map stops the whole app when a latitude is beyond the poles.
public struct Place: Equatable, Sendable {
    /// Where the square map of the world ends.
    private static let edge = 85.0
    /// The most that a phone declares when it sends its own.
    private static let widest = 1e6

    public let lat, lon: Double

    public init(lat: Double, lon: Double) {
        self.lat = lat.isFinite ? min(Self.edge, max(-Self.edge, lat)) : 0
        self.lon = lon.isFinite ? min(540, max(-540, lon)) : 0
    }

    /// The corners of a circle of so many metres, starting from the north.
    public func circle(metres: Double, points: Int) -> [Place] {
        let north = (metres.isFinite ? min(Self.widest, max(0, metres)) : 0) / 111_320
        let east = north / max(0.05, cos(lat * .pi / 180))
        return (0..<points).map { step in
            let angle = Double(step) / Double(points) * 2 * .pi
            return Place(lat: lat + north * cos(angle), lon: lon + east * sin(angle))
        }
    }
}
