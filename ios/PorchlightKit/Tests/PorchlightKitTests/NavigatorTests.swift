import Foundation
import Testing

@testable import PorchlightKit

@Suite struct NavigatorTests {
    private func link(_ navigator: Navigator, _ latE7: Int32, _ lonE7: Int32) -> String? {
        navigator.directions(latE7: latE7, lonE7: lonE7)?.absoluteString
    }

    @Test func everyAppGetsTheLinkItUnderstands() {
        #expect(link(.googleMaps, 418_902_100, 124_922_300) == "comgooglemaps://?daddr=41.8902100,12.4922300")
        #expect(link(.waze, 418_902_100, 124_922_300) == "waze://?ll=41.8902100,12.4922300&navigate=yes")
        #expect(link(.hereWeGo, 418_902_100, 124_922_300) == "https://share.here.com/r/mylocation/41.8902100,12.4922300?m=d")
        // Opened with MapKit, which needs no link.
        #expect(link(.appleMaps, 418_902_100, 124_922_300) == nil)
    }

    /// Never 1e-07, and the sign stays when the whole part is zero.
    @Test func smallAndNegativeNumbersAreWrittenInFull() {
        #expect(link(.googleMaps, 1, -5_000_000) == "comgooglemaps://?daddr=0.0000001,-0.5000000")
        #expect(link(.googleMaps, -900_000_000, -1_800_000_000) == "comgooglemaps://?daddr=-90.0000000,-180.0000000")
    }

    /// The choice is kept on the phone with these names.
    @Test func namesNeverChange() {
        #expect(Navigator.allCases.map(\.rawValue) == ["appleMaps", "googleMaps", "waze", "hereWeGo"])
    }
}
