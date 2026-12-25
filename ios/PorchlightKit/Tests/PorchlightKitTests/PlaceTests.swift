import Testing
@testable import PorchlightKit

@Suite struct PlaceTests {
    @Test func `a circle has the radius asked for`() {
        let corners = Place(lat: 42, lon: 12).circle(metres: 1_113.2, points: 4)
        #expect(corners.count == 4)
        #expect(abs(corners[0].lat - 42.01) < 1e-9)
        #expect(abs(corners[0].lon - 12) < 1e-9)
        #expect(abs(corners[1].lat - 42) < 1e-9)
        // A degree of longitude is shorter than one of latitude: at 42 degrees, by a quarter.
        #expect(abs(corners[1].lon - 12.013456) < 1e-6)
    }

    /// The map stops the app when a latitude is beyond the poles, and the numbers come from other phones.
    @Test(arguments: [
        (90, 0, 10), (-90, 0, 10), (89.99, 180, 5_000), (42, 12, Double(UInt32.max)), (42, 12, Double(UInt32.max) * 1.2),
        (.nan, 12, 10), (42, .infinity, 10), (42, 12, .nan), (42, 12, .infinity), (42, 12, -5),
    ] as [(Double, Double, Double)])
    func `nonsense never leaves the map`(lat: Double, lon: Double, metres: Double) {
        let place = Place(lat: lat, lon: lon)
        for corner in [place] + place.circle(metres: metres, points: 72) {
            #expect(abs(corner.lat) <= 85)
            #expect(abs(corner.lon) <= 540)
        }
    }
}
