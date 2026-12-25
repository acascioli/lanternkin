import Foundation
import Synchronization
import Testing
@testable import EngineCore

private let hour: TimeInterval = 3_600

/// A folder and a clock that belong to one test.
private final class Sandbox: Sendable {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let time = Mutex(Date(timeIntervalSince1970: 1))

    init() { try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    var now: Date { time.withLock { $0 } }
    func advance(_ seconds: TimeInterval) { time.withLock { $0 += seconds } }
    func journal() -> Journal { Journal(folder: folder) { [self] in now } }
}

private func text(_ journal: Journal) throws -> String {
    try String(contentsOf: journal.export(), encoding: .utf8)
}

@Suite struct JournalTests {
    private let sandbox = Sandbox()

    @Test func journalWritesOneJsonLinePerEntry() throws {
        let journal = sandbox.journal()
        journal.record("send", .moving, batteryPct: 81, charging: false, [(.reason, "DEPARTURE"), (.ok, "true"), (.ms, "412")])
        #expect(try text(journal) == #"{"at":1000,"type":"send","state":"MOVING","battery":81,"charging":false,"#
            + #""detail":{"reason":"DEPARTURE","ok":"true","ms":"412"}}"# + "\n")
    }

    @Test func journalNeverContainsCoordinates() throws {
        let journal = sandbox.journal()
        journal.record("error", .still, batteryPct: 50, charging: false, [(.message, "at 12.345678, -9.876543")])
        journal.record("fix", .still, batteryPct: 50, charging: false, [(.accuracy, "12.5")])
        let written = try text(journal)
        #expect(!written.contains("12.345678"))
        #expect(!written.contains("9.876543"))
        #expect(written.contains(#""accuracy":"12.5""#))
        for key in ["lat", "lon", "latitude", "longitude"] { #expect(DetailKey(rawValue: key) == nil) }
    }

    @Test func journalEscapesText() throws {
        let journal = sandbox.journal()
        journal.record("error", .still, batteryPct: 50, charging: false, [(.message, "a \"b\"\\\n\u{1}")])
        #expect(try text(journal).contains(#"a \"b\"\\\n\u0001"#))
    }

    @Test func journalDropsEntriesOlderThan72Hours() throws {
        let journal = sandbox.journal()
        journal.record("tick", .still, batteryPct: 50, charging: false)
        sandbox.advance(72 * hour)
        journal.record("wake", .still, batteryPct: 50, charging: false)
        sandbox.advance(0.001)
        let lines = try text(journal).split(separator: "\n")
        #expect(lines.count == 1)
        #expect(lines[0].contains("wake"))
    }

    @Test func journalKeepsLinesWhileTheFileIsLocked() throws {
        try FileManager.default.removeItem(at: sandbox.folder)
        let journal = sandbox.journal()
        journal.record("wake", .still, batteryPct: 50, charging: false)
        try FileManager.default.createDirectory(at: sandbox.folder, withIntermediateDirectories: true)
        journal.record("fix", .still, batteryPct: 50, charging: false)
        #expect(try text(journal).split(separator: "\n").count == 2)
    }
}

@Suite struct PauseStoreTests {
    private let sandbox = Sandbox()

    @Test func pauseExpiredWhilePhoneWasOff() {
        let now = Date(timeIntervalSince1970: 2_000)
        #expect(!pauseActive(end: Date(timeIntervalSince1970: 1_000), now: now))
        #expect(!pauseActive(end: nil, now: now))
        #expect(pauseActive(end: Date(timeIntervalSince1970: 2_001), now: now))
        #expect(pauseActive(end: .distantFuture, now: now))
    }

    @Test func pauseOutlivesTheProcess() throws {
        let end = Date.now.addingTimeInterval(hour)
        try PauseStore(folder: sandbox.folder).setEnd(end)
        let reopened = PauseStore(folder: sandbox.folder)
        #expect(reopened.isActive)
        #expect(abs(reopened.end!.timeIntervalSince(end)) < 1)
        try reopened.setEnd(nil)
        #expect(!PauseStore(folder: sandbox.folder).isActive)
    }

    @Test func unreadablePauseCountsAsPaused() throws {
        try Data("not a number".utf8).write(to: sandbox.folder.appending(path: "pause"))
        #expect(PauseStore(folder: sandbox.folder).isActive)
    }
}
