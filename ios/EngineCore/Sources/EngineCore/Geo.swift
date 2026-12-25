import Foundation

private let earthRadiusM = 6_371_008.8

/// Haversine distance in metres.
public func distanceM(_ a: Fix, _ b: Fix) -> Double {
    let radians = Double.pi / 180
    let latA = a.lat * radians
    let latB = b.lat * radians
    let halfLat = sin((latB - latA) / 2)
    let halfLon = sin((b.lon - a.lon) * radians / 2)
    let h = halfLat * halfLat + cos(latA) * cos(latB) * halfLon * halfLon
    return 2 * earthRadiusM * asin(min(1, sqrt(h)))
}
