import Foundation
import SealedMessage

/// Three made-up people in the centre of Rome, to see how the app works without a server and
/// without sharing anything. Everything comes from the time that has passed: there is no network here.
public struct Demo: Sendable {
    public typealias Member = (person: Person, presence: Presence)

    /// The piece of map inside the app. The styles ask for the same files as on a server.
    public static let map = URL(string: "asset://Demo")!
    /// Where whoever tries the app is shown: beside the Trevi fountain, not where they really are.
    public static let myPlace = Place(lat: 41.9009, lon: 12.4833)
    static let answersAfter: TimeInterval = 3

    private struct Character {
        let number: UInt8
        let name: String
        let platform: Platform
        let figure: Figure?
        let battery: UInt8
        let accuracyM: UInt32
        /// How old the last position is at the beginning. Nil: walking, with a new one every few seconds.
        let age: TimeInterval?
        var place = Place(lat: 0, lon: 0)
        var answers = true

        var id: DeviceID { DeviceID(Data(repeating: number, count: 16))! }
    }

    private static let characters = [
        Character(number: 0xE1, name: "Emma", platform: .ios, figure: nil, battery: 76, accuracyM: 12, age: nil),
        Character(
            number: 0x1E, name: "Leo", platform: .ios, figure: .dragon, battery: 48, accuracyM: 25, age: 4 * 60,
            place: Place(lat: 41.8955, lon: 12.4722)
        ),
        // Switched off: the app must show how it tells an old position from a new one.
        Character(
            number: 0xA0, name: "Nora", platform: .android, figure: nil, battery: 9, accuracyM: 40, age: 3 * 3_600,
            place: Place(lat: 41.8885, lon: 12.4650), answers: false
        ),
    ]

    /// Via del Corso, which is straight, from Piazza del Popolo to Piazza Venezia and back.
    private static let walk = (from: Place(lat: 41.9098, lon: 12.4768), to: Place(lat: 41.8970, lon: 12.4817), seconds: 1_140.0)
    /// Already on the way when the demonstration begins.
    private static let head = 400.0
    private static let every = 10.0

    private let start: Date
    private var answered: [DeviceID: Date] = [:]
    private var gone: Set<DeviceID> = []

    public init(start: Date) { self.start = start }

    public func people(now: Date) -> [Member] {
        Self.characters.filter { !gone.contains($0.id) }.map { character in
            let (place, moment) = whereabouts(of: character, now: now)
            let time = Int64(moment.timeIntervalSince1970)
            let contact = Contact(id: character.id, publicKey: Data(repeating: character.number, count: 32))!
            var person = Person(card: PersonCard(contact: contact, name: character.name, platform: character.platform)!, since: start - 40 * 86_400)
            person.last = Received(
                position: Position(
                    isMoving: character.age == nil, battery: character.battery, counter: time, fixedAt: time, sentAt: time,
                    latE7: Int32((place.lat * 1e7).rounded()), lonE7: Int32((place.lon * 1e7).rounded()), accuracyM: character.accuracyM
                ),
                receivedAt: time
            )
            person.figureNumber = character.figure?.rawValue
            person.status = Snapshot.Status(state: .active, since: Int64(person.since.timeIntervalSince1970), until: nil)
            person.hasAgreed = true
            return (person, Presence(person, serverNow: Int64(now.timeIntervalSince1970), now: now))
        }
    }

    /// What a server would say. The answer, if there is one, is in `people` a moment later.
    public mutating func ask(_ id: DeviceID, now: Date) -> AskAnswer {
        if Self.characters.contains(where: { $0.id == id && $0.answers }) { answered[id] = now + Self.answersAfter }
        return AskAnswer(id: id, result: .sent, askedAt: Int64(now.timeIntervalSince1970))
    }

    public mutating func leave(_ id: DeviceID) { gone.insert(id) }

    private func whereabouts(of character: Character, now: Date) -> (Place, Date) {
        guard let age = character.age else {
            let elapsed = (max(0, now.timeIntervalSince(start)) / Self.every).rounded(.down) * Self.every
            let (from, to, seconds) = Self.walk
            let lap = (elapsed + Self.head).truncatingRemainder(dividingBy: 2 * seconds) / seconds
            let part = lap > 1 ? 2 - lap : lap
            return (Place(lat: from.lat + (to.lat - from.lat) * part, lon: from.lon + (to.lon - from.lon) * part), start + elapsed)
        }
        if let answer = answered[character.id], answer <= now { return (character.place, answer) }
        return (character.place, start - age)
    }
}
