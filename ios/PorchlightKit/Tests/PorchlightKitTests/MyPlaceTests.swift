import Foundation
import PorchlightKit
import Testing

@Suite struct MyPlaceTests {
    @Test func onTheMoveAPositionGetsOldInFiveMinutes() {
        #expect(!isMyPlaceOld(age: 300, wasOld: false, isMoving: true, hasJustStopped: false))
        #expect(isMyPlaceOld(age: 301, wasOld: false, isMoving: true, hasJustStopped: false))
    }

    /// At home the last position stays true for hours.
    @Test func whileStillItDoesNotGetOld() {
        #expect(!isMyPlaceOld(age: 36_000, wasOld: false, isMoving: false, hasJustStopped: false))
    }

    /// In a tunnel the trip ends for lack of signal: the place is still the one before the tunnel.
    @Test func stoppingWithoutASignalDoesNotMakeItTrueAgain() {
        #expect(isMyPlaceOld(age: 301, wasOld: true, isMoving: false, hasJustStopped: true))
        #expect(isMyPlaceOld(age: 290, wasOld: false, isMoving: false, hasJustStopped: true))
        #expect(isMyPlaceOld(age: 900, wasOld: true, isMoving: false, hasJustStopped: false))
    }

    @Test func aNewPositionIsNeverOld() {
        #expect(!isMyPlaceOld(age: 0, wasOld: true, isMoving: true, hasJustStopped: false))
        #expect(!isMyPlaceOld(age: 5, wasOld: false, isMoving: false, hasJustStopped: true))
        // The clock of the phone was moved back.
        #expect(!isMyPlaceOld(age: -3_600, wasOld: true, isMoving: true, hasJustStopped: false))
    }
}
