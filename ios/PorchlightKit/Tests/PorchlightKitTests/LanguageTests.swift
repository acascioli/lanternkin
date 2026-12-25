import Foundation
import SealedMessage
import Testing
@testable import PorchlightKit

@Suite struct LanguageTests {
    private var rome: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        rome.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
    }

    private func status(_ presence: Presence, moving: Bool = false, phone: String = "en_GB") -> PersonStatus {
        var sent = position(counter: 1, isMoving: moving)
        sent.battery = 62
        sent.accuracyM = 1_401
        return PersonStatus(
            presence, Received(position: sent, receivedAt: 0), .english, now: date(12, 14, 32), calendar: rome, phone: Locale(identifier: phone)
        )
    }

    /// The first of the two that the phone knows. Whoever reads neither gets English.
    @Test(arguments: [
        (["it-IT", "en-GB"], Language.italian), (["en-US", "it-IT"], .english), (["fr-FR", "it-CH"], .italian),
        (["de-DE"], .english), ([], .english), (["ita"], .italian),
    ])
    func automaticFollowsThePhone(phone: [String], expected: Language) {
        #expect(Language.preferred(phone) == expected)
    }

    @Test func englishLive() {
        let moving = status(.live(seen: date(12, 14, 31)), moving: true)
        #expect([moving.title, moving.time, moving.sentence] == ["Moving", "1 min ago", "Moving, 1 minute ago"])
        #expect(moving.facts == [
            .init(label: "Updated", value: "14:31"), .init(label: "May be within", value: "1.5 km"), .init(label: "Battery", value: "62%"),
        ])
        #expect(status(.live(seen: date(12, 14, 32)), moving: true).time == "now")
        let still = status(.live(seen: date(12, 14, 5)))
        #expect([still.title, still.time, still.sentence] == ["Not moving", "14:05", "Not moving, signal from 14:05"])
        #expect(status(.live(seen: date(11, 22, 10))).sentence == "Not moving, signal from yesterday at 22:10")
        #expect(status(.live(seen: date(3, 22, 10))).sentence == "Not moving, signal from 3 January")
        #expect(status(.live(seen: date(3, 22, 10))).facts[0] == .init(label: "Updated", value: "on 3 January"))
    }

    @Test func englishSilentAndPaused() {
        #expect(status(.silent(seen: date(12, 1, 50))).sentence == "No signal since 1:50")
        #expect(status(.silent(seen: date(11, 22, 10))).time == "since 22:10 yesterday")
        #expect(status(.silent(seen: date(11, 22, 10))).facts.map(\.label) == ["Last signal", "At that time within", "Battery at that time"])
        #expect(status(.silent(seen: date(8, 22, 10))).time == "since 8 January")
        #expect(status(.paused(since: date(12, 13), until: date(12, 15, 32))).time == "until 15:32")
        #expect(status(.paused(since: date(12, 13), until: date(13, 8))).sentence == "Paused since 13:00, until tomorrow at 8:00")
        #expect(status(.pauseEnded(at: date(12, 13))).sentence == "Pause ended at 13:00, no location has arrived yet")
    }

    /// Hours and dates are written as the phone writes them. The time never breaks in two lines.
    @Test func americanPhones() {
        #expect(status(.silent(seen: date(11, 22, 10)), phone: "en_US").time == "since 10:10\u{A0}PM yesterday")
        #expect(status(.silent(seen: date(12, 0, 5)), phone: "en_US").time == "since 12:05\u{A0}AM")
        #expect(status(.live(seen: date(12, 12, 5)), phone: "en_US").time == "12:05\u{A0}PM")
        #expect(status(.silent(seen: date(8, 22, 10)), phone: "en_US").time == "since January 8")
        // Some languages say "in the evening" instead of PM.
        #expect(status(.silent(seen: date(11, 22, 10)), phone: "zh_TW").time == "since 10:10\u{A0}PM yesterday")
        // English chosen on an Italian phone.
        #expect(status(.silent(seen: date(11, 22, 10)), phone: "it_IT").time == "since 22:10 yesterday")
        #expect(status(.silent(seen: date(8, 22, 10)), phone: "it_IT").time == "since 8 January")
    }

    /// In Italian the clock always has 24 hours, whatever the phone does.
    @Test func italianOnAnAmericanPhone() {
        let words = Wording(.italian, now: date(12, 14, 32), calendar: rome, phone: Locale(identifier: "en_US"))
        #expect(words.from(date(11, 22, 10)) == "dalle 22:10 di ieri")
        #expect(words.from(date(8, 22, 10)) == "dall'8 gennaio")
    }

    @Test func englishListsAndNumbers() {
        #expect(Wording.list(["Marco", "Elena"], .english) == "Marco and Elena")
        #expect(Wording.list(["Marco", "Anna", "Giulia"], .english) == "Marco, Anna and Giulia")
        #expect([Wording.count(1, .english), Wording.count(3, .english), Wording.count(12, .english)] == ["one", "three", "12"])
    }

    @Test(arguments: [
        Trouble.notRegistered, .storage, .goodbyePending, .noLocation, .onlyWhileUsing, .approximate, .backgroundRefreshOff,
        .serverUnreachable, .mustUpdate, .expiring(days: 0), .expiring(days: 1), .expiring(days: 5),
    ])
    func everyTroubleIsTranslated(trouble: Trouble) {
        #expect(trouble.title(.english) != trouble.title(.italian))
        #expect(trouble.detail(.english) != trouble.detail(.italian))
    }
}
