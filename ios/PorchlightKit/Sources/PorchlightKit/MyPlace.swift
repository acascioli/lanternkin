import Foundation

/// Whether my last position, `age` seconds old, may no longer be where I am. `wasOld` is the previous answer:
/// only a new position changes it back.
///
/// Without a signal a trip is taken as over after some minutes. The phone then says that it is still, but
/// not where: a tunnel looks the same as a parked car.
public func isMyPlaceOld(age: TimeInterval, wasOld: Bool, isMoving: Bool, hasJustStopped: Bool) -> Bool {
    if age <= 60 { return false }
    return wasOld || hasJustStopped || isMoving && age > 5 * 60
}
