import Foundation
import Testing

@testable import PorchlightKit

@Suite struct TroubleTests {
    private let good = Permissions(location: .always, isPrecise: true, backgroundRefresh: true)

    private func all(
        _ permissions: Permissions? = nil, sending: Sharing.Problem? = nil, reading: PairingProblem? = nil,
        unreadable: Bool = false, daysLeft: Int? = nil
    ) -> [Trouble] {
        Trouble.all(permissions: permissions ?? good, sending: sending, reading: reading, unreadable: unreadable, daysLeft: daysLeft)
    }

    @Test func goodbyeThatTheServerHasNotHeardIsShown() {
        let permissions = Permissions(location: .always, isPrecise: true, backgroundRefresh: true)
        #expect(Trouble.all(permissions: permissions, sending: nil, reading: nil, goodbyesPending: true) == [.goodbyePending])
    }

    @Test func nothingToFix() {
        #expect(all().isEmpty)
        #expect(all(daysLeft: 21).isEmpty)
    }

    @Test func eachTroubleIsFound() {
        var permissions = good
        permissions.isPrecise = false
        #expect(all(permissions) == [.approximate])
        permissions = good
        permissions.backgroundRefresh = false
        #expect(all(permissions) == [.backgroundRefreshOff])
        permissions = good
        permissions.location = .whileUsing
        #expect(all(permissions) == [.onlyWhileUsing])
        // The server deletes the position of a phone without the permission, and answers nothing about the others.
        #expect(Trouble.onlyWhileUsing.detail(.italian).hasPrefix("Così non vedi gli altri e loro non vedono te"))
        // Without any permission, precision means nothing.
        #expect(all(.init(location: .never, isPrecise: false, backgroundRefresh: true)) == [.noLocation])
        #expect(all(sending: .notRegistered, reading: .notRegistered) == [.notRegistered])
        #expect(all(sending: .storage) == [.storage])
        #expect(all(sending: .server(.broken), reading: .server(.unreachable)) == [.serverUnreachable])
        #expect(all(reading: .server(.unreachable)) == [.serverUnreachable])
        #expect(all(unreadable: true) == [.mustUpdate])
        #expect(all(daysLeft: 20) == [.expiring(days: 20)])
        #expect(all(daysLeft: -3) == [.expiring(days: 0)])
    }

    @Test func buildNumberSaysWhenItExpires() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let now = calendar.date(from: DateComponents(year: 2027, month: 1, day: 3, hour: 9))!
        #expect(daysLeft(build: "20261224", now: now, calendar: calendar) == 80)
        #expect(daysLeft(build: "20261224.2", now: now, calendar: calendar) == 80)
        #expect(daysLeft(build: "1", now: now, calendar: calendar) == nil)
    }

    @Test func gpsTimeStartsAgainEveryDay() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let evening = calendar.date(from: DateComponents(year: 2027, month: 1, day: 3, hour: 23))!
        DayMeter(folder: folder, calendar: calendar).add(60, now: evening)
        DayMeter(folder: folder, calendar: calendar).add(30, now: evening + 60)
        let meter = DayMeter(folder: folder, calendar: calendar)
        #expect(meter.today(now: evening + 60) == 90)
        #expect(meter.today(now: evening + 2 * 3_600) == 0)
        meter.add(10, now: evening + 2 * 3_600)
        #expect(meter.today(now: evening + 2 * 3_600) == 10)
    }

    @Test func namesAreListedInItalian() {
        #expect(Wording.list([], .italian) == "")
        #expect(Wording.list(["Marco"], .italian) == "Marco")
        #expect(Wording.list(["Marco", "Anna", "Giulia"], .italian) == "Marco, Anna e Giulia")
        #expect(Wording.list(["Marco", "Elena"], .italian) == "Marco ed Elena")
        #expect([Wording.count(1, .italian), Wording.count(1, .italian, feminine: false), Wording.count(3, .italian), Wording.count(12, .italian)] == ["una", "uno", "tre", "12"])
    }
}
