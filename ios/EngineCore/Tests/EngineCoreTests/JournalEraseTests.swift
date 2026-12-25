import Foundation
import Testing

@testable import EngineCore

@Test func anErasedDiaryStartsAgain() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let journal = Journal(folder: folder)
    journal.record("before", .still, batteryPct: 50, charging: false)
    journal.erase()
    journal.record("after", .still, batteryPct: 50, charging: false)
    let text = try String(contentsOf: journal.export(), encoding: .utf8)
    #expect(!text.contains("before"))
    #expect(text.contains("after"))
}
