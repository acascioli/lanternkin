import Foundation
import SealedMessage
import Synchronization

/// The last position accepted from somebody.
public struct Received: Codable, Equatable, Sendable {
    public var position: Position
    /// Unix seconds, by the clock of the server.
    public var receivedAt: Int64

    public init(position: Position, receivedAt: Int64) {
        self.position = position
        self.receivedAt = receivedAt
    }
}

public struct Person: Identifiable, Equatable, Sendable {
    public let card: PersonCard
    /// Since when we both agree, or since I confirmed.
    public internal(set) var since: Date
    /// Stays when the position is forgotten, so that an old one cannot come back.
    public var lastCounter: Int64 = -1
    public var last: Received?
    /// From their last message. It stays when the position is withdrawn.
    public var figureNumber: UInt8?
    /// What the server last said. Nil when we do not both agree.
    public internal(set) var status: Snapshot.Status?
    /// They have agreed at least once.
    public internal(set) var hasAgreed = false

    public var id: DeviceID { card.contact.id }
    /// Nil also when it is newer than this app.
    public var figure: Figure? { figureNumber.flatMap(Figure.init) }

    public init(card: PersonCard, since: Date) {
        self.card = card
        self.since = since
    }
}

extension Person: Codable {
    private enum CodingKeys: CodingKey { case id, key, name, platform, since, lastCounter, last, figure, status, hasAgreed }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = DeviceID(hex: try values.decode(String.self, forKey: .id)),
              let contact = Contact(id: id, publicKey: try values.decode(Data.self, forKey: .key)),
              let card = PersonCard(
                contact: contact, name: try values.decode(String.self, forKey: .name),
                platform: try values.decode(Platform.self, forKey: .platform)
              )
        else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "person")) }
        self.init(card: card, since: try values.decode(Date.self, forKey: .since))
        lastCounter = try values.decode(Int64.self, forKey: .lastCounter)
        last = try values.decodeIfPresent(Received.self, forKey: .last)
        figureNumber = try values.decodeIfPresent(UInt8.self, forKey: .figure)
        status = try values.decodeIfPresent(Snapshot.Status.self, forKey: .status)
        hasAgreed = try values.decode(Bool.self, forKey: .hasAgreed)
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id.hex, forKey: .id)
        try values.encode(card.contact.publicKey, forKey: .key)
        try values.encode(card.name, forKey: .name)
        try values.encode(card.platform, forKey: .platform)
        try values.encode(since, forKey: .since)
        try values.encode(lastCounter, forKey: .lastCounter)
        try values.encodeIfPresent(last, forKey: .last)
        try values.encodeIfPresent(figureNumber, forKey: .figure)
        try values.encodeIfPresent(status, forKey: .status)
        try values.encode(hasAgreed, forKey: .hasAgreed)
    }
}

/// The people this phone shares with, and the last position of each.
/// `AccountStore` opens it: the file is worth nothing without the key it belongs to.
public final class PeopleStore: Sendable {
    enum Contents: Equatable { case missing, locked, damaged, ready(owner: DeviceID) }

    private struct File: Codable {
        let owner: String
        var people: [Person] = []
        /// Removed here, and still to be removed from the server.
        var revoked: [String] = []
        /// Those of them who never saw me. Missing in the files of earlier versions.
        var neverSawMe: [String]?
    }

    private struct NotOpen: Error {}

    private let url: URL
    private let file = Mutex<File?>(nil)

    public init(folder: URL) {
        url = folder.appending(path: "people.json")
    }

    /// Sorted by name.
    public var all: [Person] {
        (file.withLock { $0?.people } ?? []).sorted {
            $0.card.name.localizedStandardCompare($1.card.name) == .orderedAscending
        }
    }

    public subscript(id: DeviceID) -> Person? {
        file.withLock { $0?.people.first { $0.id == id } }
    }

    /// Adds somebody, or replaces them.
    public func put(_ person: Person) throws {
        try update { file in
            file.people.removeAll { $0.id == person.id }
            file.people.append(person)
        }
    }

    /// Removes somebody at once, and remembers to tell the server.
    func revoke(_ id: DeviceID) throws {
        try update { file in
            guard let person = file.people.first(where: { $0.id == id }) else { return }
            file.people.removeAll { $0.id == id }
            file.revoked.append(id.hex)
            // Without an agreement of both, the server gave them nothing.
            if person.status == nil { file.neverSawMe = (file.neverSawMe ?? []) + [id.hex] }
        }
    }

    /// People removed whom the server does not know about yet.
    public var revoked: [DeviceID] { file.withLock { $0?.revoked ?? [] }.compactMap(DeviceID.init(hex:)) }

    /// How many of them may still see my last position.
    public var revokedWatchers: Int {
        file.withLock { file in
            guard let file else { return 0 }
            return file.revoked.count { file.neverSawMe?.contains($0) != true }
        }
    }

    /// The server knows: nothing is left of them.
    func forget(_ id: DeviceID) throws {
        try update {
            $0.revoked.removeAll { $0 == id.hex }
            $0.neverSawMe?.removeAll { $0 == id.hex }
        }
    }

    /// Does nothing when the person is no longer there.
    public func change(_ id: DeviceID, _ change: (inout Person) -> Void) throws {
        try update { file in
            if let index = file.people.firstIndex(where: { $0.id == id }) { change(&file.people[index]) }
        }
    }

    func open() -> Contents {
        file.withLock { file in
            guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
            guard let data = try? Data(contentsOf: url) else { return .locked }
            guard let found = try? JSONDecoder().decode(File.self, from: data), let owner = DeviceID(hex: found.owner) else {
                return .damaged
            }
            file = found
            return .ready(owner: owner)
        }
    }

    func start(owner: DeviceID) throws {
        let empty = File(owner: owner.hex)
        try save(empty)
        file.withLock { $0 = empty }
    }

    func erase() throws {
        file.withLock { $0 = nil }
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    private func update(_ change: (inout File) -> Void) throws {
        try file.withLock { file in
            guard var next = file else { throw NotOpen() }
            change(&next)
            try save(next)
            file = next
        }
    }

    private func save(_ file: File) throws {
        try JSONEncoder().encode(file).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
