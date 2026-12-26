import Foundation
@testable import PorchlightKit
import SealedMessage
import Testing

private let start = Date(timeIntervalSince1970: 1_800_000_000)

private extension Demo {
    func person(_ name: String, at now: Date) throws -> Member {
        try #require(people(now: now).first { $0.person.card.name == name })
    }
}

@Test func theDemonstrationShowsWhoIsThereAndWhoIsSilent() throws {
    let demo = Demo(start: start)
    #expect(demo.people(now: start).map(\.person.card.name) == ["Emma", "Leo", "Nora"])
    #expect(try demo.person("Emma", at: start).presence.isLive)
    #expect(try demo.person("Leo", at: start).presence == .live(seen: start - 240))
    // Hours old: it must not look like the place where she is now.
    #expect(try demo.person("Nora", at: start).presence == .silent(seen: start - 3 * 3_600))
}

@Test func inTheDemonstrationSomebodyWalksAndIsAlwaysOnTheMap() throws {
    let demo = Demo(start: start)
    var places = Set<Int32>()
    // Six hours: back and forth many times.
    for second in stride(from: 0, to: 6 * 3_600, by: 97) {
        let now = start + TimeInterval(second)
        let emma = try demo.person("Emma", at: now)
        let position = try #require(emma.person.last?.position)
        #expect(emma.presence.isLive && position.isMoving)
        #expect((418_850_000...419_120_000).contains(position.latE7) && (124_620_000...124_960_000).contains(position.lonE7))
        places.insert(position.latE7)
    }
    #expect(places.count > 50)
}

@Test func theWalkHasNoJumps() throws {
    let demo = Demo(start: start)
    var before: Position?
    for second in stride(from: 0, to: 2 * 3_600, by: 10) {
        let now = try #require(try demo.person("Emma", at: start + TimeInterval(second)).person.last?.position)
        // 20 m in 10 seconds is already running.
        if let before { #expect(abs(now.latE7 - before.latE7) < 1_800) }
        before = now
    }
}

@Test func whoeverIsAskedInTheDemonstrationAnswersAfterAMoment() throws {
    var demo = Demo(start: start)
    let leo = try demo.person("Leo", at: start).person
    let now = start + 60
    var asking = Asking()
    asking.begin()
    asking.took(demo.ask(leo.id, now: now), isAlert: false, last: leo.last, serverNow: Int64(now.timeIntervalSince1970), now: now)
    #expect(asking.step(now: now) == .waiting(since: now))
    #expect(try !asking.isAnswered(by: demo.person("Leo", at: now + 1).person.last))

    let after = try demo.person("Leo", at: now + 5)
    #expect(asking.isAnswered(by: after.person.last))
    #expect(after.presence == .live(seen: now + Demo.answersAfter))
}

@Test func theSilentPhoneOfTheDemonstrationDoesNotAnswer() throws {
    var demo = Demo(start: start)
    let nora = try demo.person("Nora", at: start).person
    var asking = Asking()
    asking.begin()
    asking.took(demo.ask(nora.id, now: start), isAlert: false, last: nora.last, serverNow: Int64(start.timeIntervalSince1970), now: start)
    let later = try demo.person("Nora", at: start + 180)
    #expect(!asking.isAnswered(by: later.person.last))
    #expect(asking.step(now: start + 180) == .unanswered(since: start))
    #expect(later.presence == .silent(seen: start - 3 * 3_600))
}

@Test func whoeverIsRemovedLeavesTheDemonstration() throws {
    var demo = Demo(start: start)
    demo.leave(try demo.person("Leo", at: start).person.id)
    #expect(demo.people(now: start + 60).map(\.person.card.name) == ["Emma", "Nora"])
}
