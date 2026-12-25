import Foundation
import SealedMessage
import Testing

@testable import PorchlightKit

private struct VectorFile: Decodable {
    struct Fields: Decodable {
        let kind, server: String
        let invite, id, key, platform, person: String?
    }
    struct Vector: Decodable, CustomTestStringConvertible, Sendable {
        let name, text: String
        let fields: Fields?
        let error: String?
        var testDescription: String { name }
    }
    let valid, invalid: [Vector]

    static let shared: VectorFile = {
        let url = URL(filePath: #filePath).appending(path: "../../../../../protocol/pairing-vectors.json").standardized
        return try! JSONDecoder().decode(VectorFile.self, from: Data(contentsOf: url))
    }()
}

private func code(_ fields: VectorFile.Fields) -> PairingCode {
    let server = ServerAddress(fields.server)!
    let invite = fields.invite.map { Secret(hex: $0)! }
    guard fields.kind == "person" else { return .first(server: server, invite: invite!) }
    let contact = Contact(id: DeviceID(hex: fields.id!)!, publicKey: Data(hex: fields.key!)!)!
    let card = PersonCard(contact: contact, name: fields.person!, platform: Platform(rawValue: fields.platform!)!)
    return .person(server: server, invite: invite, card: card!)
}

@Suite struct PairingCodeTests {
    @Test func vectorFileIsComplete() {
        #expect(VectorFile.shared.valid.count == 7)
        #expect(VectorFile.shared.invalid.count == 30)
    }

    @Test(arguments: VectorFile.shared.valid)
    fileprivate func validCodesAreReadAndWritten(_ vector: VectorFile.Vector) throws {
        let expected = code(vector.fields!)
        #expect(try PairingCode(text: vector.text) == expected)
        #expect(expected.text == vector.text)
    }

    @Test(arguments: VectorFile.shared.invalid)
    fileprivate func invalidCodesSayWhatIsWrong(_ vector: VectorFile.Vector) {
        #expect(throws: PairingError(rawValue: vector.error!)!) { try PairingCode(text: vector.text) }
    }

    @Test func unknownFieldsAreIgnored() throws {
        let text = VectorFile.shared.valid[0].text
        #expect(try PairingCode(text: text + "&z=1") == PairingCode(text: text))
    }

    @Test(arguments: [("  Anna ", "Anna"), ("Anna\nMarco", "Anna Marco"), (" \t ", nil), (String(repeating: "è", count: 60), String(repeating: "è", count: 40))])
    func typedNamesAreCleaned(typed: String, expected: String?) {
        #expect(PersonCard.cleanName(typed) == expected)
    }

    /// A family emoji is seven scalars: cutting it in half would leave a different picture.
    @Test func longNamesAreCutBetweenCharacters() {
        let family = "👨‍👩‍👧‍👦"
        #expect(PersonCard.cleanName(String(repeating: "a", count: 38) + family) == String(repeating: "a", count: 38))
    }

    @Test(arguments: ["http://localhost:8788", "http://127.0.0.1:8788"])
    func testBuildsAcceptThisMac(address: String) {
        #expect(ServerAddress(address)?.text == address)
    }

    @Test func serverAddressesAreComparedWithoutCase() {
        #expect(ServerAddress("https://Example.org") == ServerAddress("https://example.org"))
        #expect(ServerAddress("https://example.org/") == nil)
        #expect(ServerAddress("https://example.org?x") == nil)
        #expect(ServerAddress("https://example.org:0") == nil)
    }

    @Test func secretsAreRandom() {
        #expect(Secret.random() != Secret.random())
        #expect(Secret.random().hex.count == 64)
        #expect(Secret(hex: Secret.random().hex.uppercased().replacing(#/\d/#, with: "A")) == nil)
    }
}
