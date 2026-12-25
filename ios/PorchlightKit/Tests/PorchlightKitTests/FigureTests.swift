import EngineCore
import Foundation
import SealedMessage
import Testing

@testable import PorchlightKit

@Suite struct FigureTests {
    private let phone = Phone()

    /// They travel between phones of different versions: see protocol/README.md.
    @Test func numbersNeverChange() {
        #expect(Figure.allCases.map(\.rawValue) == Array(1...12))
        #expect(Figure.allCases.map { "\($0)" } == [
            "archmage", "ranger", "dwarf", "dragon", "knight", "mech",
            "astronaut", "xeno", "horror", "hacker", "vigilante", "ronin",
        ])
    }

    @Test func myFigureOutlivesTheProcessAndCanBeTakenAway() throws {
        let store = phone.launch()
        #expect(try store.create(server: testServer, name: "Anna").figure == nil)
        try store.change { $0.figure = .ronin }
        #expect(try ready(phone.launch()).figure == .ronin)
        try store.change { $0.figure = nil }
        #expect(try ready(phone.launch()).figure == nil)
    }

    /// Losing them would mean pairing everybody again, in person.
    @Test func filesWrittenByVersion03AreStillGood() throws {
        let account = try phone.launch().create(server: testServer, name: "Anna")
        let key = Data(repeating: 7, count: 32).base64EncodedString()
        try Data("""
            {"owner":"\(account.identity.id.hex)","revoked":[],"people":[{"id":"\(String(repeating: "ab", count: 16))","key":"\(key)",\
            "name":"Marco","platform":"ios","since":0,"lastCounter":5,"hasAgreed":true,"last":{"receivedAt":100,"position":\
            {"isMoving":false,"battery":70,"counter":5,"fixedAt":90,"sentAt":95,"latE7":1,"lonE7":2,"accuracyM":30}}}]}
            """.utf8).write(to: phone.peopleFile)
        let again = phone.launch()
        #expect(try ready(again).identity.id == account.identity.id)
        let marco = try #require(again.people.all.first)
        #expect(marco.last?.position.counter == 5)
        #expect(marco.figure == nil)
    }

    /// After an update the app can already draw what it was sent before.
    @Test func anUnknownFigureIsKeptButNotShown() throws {
        let store = phone.launch()
        _ = try store.create(server: testServer, name: "Anna")
        var person = Person(card: somebody(), since: .now)
        person.figureNumber = 200
        try store.people.put(person)
        let again = phone.launch()
        _ = try ready(again)
        #expect(again.people.all.first?.figureNumber == 200)
        #expect(again.people.all.first?.figure == nil)
    }
}
