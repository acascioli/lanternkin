import Foundation
import Testing

@testable import SealedMessage

struct VectorFile: Decodable {
    struct Party: Decodable { let id, `public`, secret: String }
    struct Fields: Decodable {
        let moving: Bool
        let battery, counter, fixedAt, sentAt, latE7, lonE7, accuracyM, figure: String
    }
    struct Vector: Decodable, CustomTestStringConvertible, Sendable {
        let name, sender, reader, lastCounter, box: String
        let fields: Fields?
        let error: String?
        var testDescription: String { name }
    }
    let parties: [String: Party]
    let valid, invalid: [Vector]

    static let shared: VectorFile = {
        let url = URL(filePath: #filePath).appending(path: "../../../../../protocol/vectors.json").standardized
        return try! JSONDecoder().decode(VectorFile.self, from: Data(contentsOf: url))
    }()

    func contact(_ name: String) -> Contact {
        let party = parties[name]!
        return Contact(id: DeviceID(bytes(party.id))!, publicKey: bytes(party.public))!
    }

    func identity(_ name: String) -> Identity {
        Identity(id: contact(name).id, publicKey: contact(name).publicKey, secretKey: bytes(parties[name]!.secret))!
    }
}

func bytes(_ hex: String) -> Data {
    var data = Data()
    var rest = Substring(hex)
    while !rest.isEmpty {
        data.append(UInt8(rest.prefix(2), radix: 16)!)
        rest = rest.dropFirst(2)
    }
    return data
}

private let vectors = VectorFile.shared

@Test func vectorFileIsComplete() {
    #expect(vectors.valid.count == 8)
    #expect(vectors.invalid.count == 22)
}

@Test(arguments: [0, 31, 33])
func keysOfTheWrongSizeAreRefused(_ size: Int) {
    let alice = Identity.create(), wrong = Data(count: size)
    #expect(Contact(id: alice.id, publicKey: wrong) == nil)
    #expect(Identity(id: alice.id, publicKey: wrong, secretKey: alice.secretKey) == nil)
    #expect(Identity(id: alice.id, publicKey: alice.publicKey, secretKey: wrong) == nil)
}

@Test func anUnusableKeyIsReportedLikeAnyOtherFailure() throws {
    let alice = Identity.create()
    let nobody = try #require(Contact(id: Identity.create().id, publicKey: Data(count: 32)))
    #expect(throws: MessageError.damaged) { try PositionMessage.seal(sample, from: alice, to: nobody) }
    let box = try PositionMessage.seal(sample, from: alice, to: alice.contact)
    #expect(throws: MessageError.damaged) { try PositionMessage.open(box, from: nobody, to: alice, after: -1) }
}

@Test(arguments: vectors.valid)
func opensValidVector(_ vector: VectorFile.Vector) throws {
    let position = try PositionMessage.open(
        bytes(vector.box), from: vectors.contact(vector.sender), to: vectors.identity(vector.reader),
        after: Int64(vector.lastCounter)!
    )
    let fields = try #require(vector.fields)
    #expect(position.isMoving == fields.moving)
    #expect(position.battery == (fields.battery == "255" ? nil : UInt8(fields.battery)))
    #expect(position.counter == Int64(fields.counter))
    #expect(position.fixedAt == Int64(fields.fixedAt))
    #expect(position.sentAt == Int64(fields.sentAt))
    #expect(position.latE7 == Int32(fields.latE7))
    #expect(position.lonE7 == Int32(fields.lonE7))
    #expect(position.accuracyM == UInt32(fields.accuracyM))
    #expect(position.figure == (fields.figure == "0" ? nil : UInt8(fields.figure)))
}

@Test(arguments: vectors.invalid)
func rejectsInvalidVector(_ vector: VectorFile.Vector) throws {
    let expected = try #require(MessageError(rawValue: vector.error!))
    #expect(throws: expected) {
        try PositionMessage.open(
            bytes(vector.box), from: vectors.contact(vector.sender), to: vectors.identity(vector.reader),
            after: Int64(vector.lastCounter)!
        )
    }
}

private let sample = Position(
    isMoving: true, battery: 42, counter: 7, fixedAt: 1_800_000_000, sentAt: 1_800_000_001,
    latE7: 1_234_567, lonE7: -7_654_321, accuracyM: 12, figure: 5
)

@Test func sealedMessageOpensOnTheOtherSide() throws {
    let alice = Identity.create(), bob = Identity.create()
    let box = try PositionMessage.seal(sample, from: alice, to: bob.contact)
    #expect(box.count == 136)
    #expect(try PositionMessage.open(box, from: alice.contact, to: bob, after: 6) == sample)
}

@Test func everySealUsesANewNonce() throws {
    let alice = Identity.create(), bob = Identity.create()
    let first = try PositionMessage.seal(sample, from: alice, to: bob.contact)
    let second = try PositionMessage.seal(sample, from: alice, to: bob.contact)
    #expect(first.prefix(24) != second.prefix(24))
}

@Test func sealRefusesValuesThatNobodyWouldAccept() {
    let alice = Identity.create(), bob = Identity.create()
    var position = sample
    position.battery = 101
    #expect(throws: MessageError.invalid) { try PositionMessage.seal(position, from: alice, to: bob.contact) }
}

@Test func opensASliceOfALargerBuffer() throws {
    let alice = Identity.create(), bob = Identity.create()
    let box = try PositionMessage.seal(sample, from: alice, to: bob.contact)
    let slice = (Data([1, 2, 3]) + box).dropFirst(3)
    #expect(try PositionMessage.open(slice, from: alice.contact, to: bob, after: 6) == sample)
}

@Test func newIdentitiesDiffer() {
    let a = Identity.create(), b = Identity.create()
    #expect(a.id != b.id)
    #expect(a.publicKey != b.publicKey)
}

@Test func deviceIDIsSixteenBytesInLowercaseHex() throws {
    #expect(DeviceID(Data(repeating: 1, count: 15)) == nil)
    let id = try #require(DeviceID(Data(repeating: 0xAB, count: 16)))
    #expect(id.hex == String(repeating: "ab", count: 16))
    #expect(DeviceID(hex: id.hex) == id)
    #expect(DeviceID(hex: "zz") == nil)
    #expect(DeviceID(hex: String(repeating: "+1", count: 16)) == nil)
}

@Test func oneChangedBitIsEnoughToRefuse() {
    let vector = VectorFile.shared.valid[0]
    let box = bytes(vector.box)
    for bit in 0..<box.count * 8 {
        var spoiled = box
        spoiled[bit / 8] ^= 1 << (bit % 8)
        #expect(throws: MessageError.damaged) {
            try PositionMessage.open(
                spoiled, from: VectorFile.shared.contact(vector.sender), to: VectorFile.shared.identity(vector.reader), after: -1
            )
        }
    }
}
