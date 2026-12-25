import Foundation
import SealedMessage

public enum Platform: String, Codable, Sendable { case ios, android }

public enum PairingError: String, Error {
    case notPorchlight, newerVersion, damaged
}

/// 32 random bytes, written as lowercase hex: an invite or an access token.
public struct Secret: Hashable, Sendable {
    public let bytes: Data

    public init?(hex: String) {
        guard let bytes = Data(hex: hex), bytes.count == 32 else { return nil }
        self.bytes = bytes
    }

    private init(bytes: Data) { self.bytes = bytes }

    public static func random() -> Secret {
        var generator = SystemRandomNumberGenerator()
        return Secret(bytes: Data((0..<32).map { _ in UInt8.random(in: 0...255, using: &generator) }))
    }

    public var hex: String { bytes.hex }
}

/// `https://`, a name, perhaps a port, and nothing else.
public struct ServerAddress: Hashable, Sendable {
    public let text: String
    public var url: URL { URL(string: text)! }

    public init?(_ text: String) {
        guard let parts = URLComponents(string: text), let host = parts.host?.lowercased(), !host.isEmpty,
              Self.isAllowed(scheme: parts.scheme, host: host), (1...65_535).contains(parts.port ?? 443) else { return nil }
        let clean = "\(parts.scheme!)://\(host)" + (parts.port.map { ":\($0)" } ?? "")
        guard text.lowercased() == clean else { return nil }
        self.text = clean
    }

    private static func isAllowed(scheme: String?, host: String) -> Bool {
        #if DEBUG
        if scheme == "http", ["localhost", "127.0.0.1"].contains(host) { return true }
        #endif
        return scheme == "https"
    }
}

/// What a person's code says about them.
public struct PersonCard: Hashable, Sendable {
    static let longestName = 40

    public let contact: Contact
    public let name: String
    public let platform: Platform

    /// Returns nil when the name could not have been written by `cleanName`.
    public init?(contact: Contact, name: String, platform: Platform) {
        guard (1...Self.longestName).contains(name.unicodeScalars.count),
              name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        self.contact = contact
        self.name = name
        self.platform = platform
    }

    /// Turns what was typed into a name that every phone accepts.
    public static func cleanName(_ typed: String) -> String? {
        let spaced = String(String.UnicodeScalarView(typed.unicodeScalars.map {
            $0.properties.generalCategory == .control ? " " : $0
        }))
        var name = spaced.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.unicodeScalars.count > longestName { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}

/// The two QR codes of protocol/README.md, section 3.
public enum PairingCode: Equatable, Sendable {
    case first(server: ServerAddress, invite: Secret)
    case person(server: ServerAddress, invite: Secret?, card: PersonCard)

    private static let scheme = "porchlight:"

    public var text: String {
        var fields = [("v", "1")]
        let kind: String
        switch self {
        case .first(let server, let invite):
            kind = "first"
            fields += [("s", server.text), ("i", invite.hex)]
        case .person(let server, let invite, let card):
            kind = "person"
            fields.append(("s", server.text))
            if let invite { fields.append(("i", invite.hex)) }
            fields += [
                ("d", card.contact.id.hex), ("k", card.contact.publicKey.base64URL),
                ("p", card.platform.rawValue), ("n", card.name),
            ]
        }
        return Self.scheme + kind + "?" + fields.map { "\($0)=\(percentEncoded($1))" }.joined(separator: "&")
    }

    public init(text: String) throws(PairingError) {
        guard text.hasPrefix(Self.scheme) else { throw .notPorchlight }
        let parts = text.dropFirst(Self.scheme.count).split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let fields = Self.fields(parts[1]), let version = fields["v"].flatMap({ Int($0) }) else {
            throw .damaged
        }
        guard version <= 1 else { throw .newerVersion }
        guard version == 1, let server = fields["s"].flatMap(ServerAddress.init) else { throw .damaged }

        let invite = fields["i"].map(Secret.init(hex:))
        switch parts[0] {
        case "first":
            guard case .some(.some(let invite)) = invite else { throw .damaged }
            self = .first(server: server, invite: invite)
        case "person":
            // Missing is fine, unreadable is not.
            if case .some(.none) = invite { throw .damaged }
            guard let id = fields["d"].flatMap(DeviceID.init(hex:)), let key = fields["k"].flatMap(Data.init(base64URL:)),
                  let contact = Contact(id: id, publicKey: key), let platform = fields["p"].flatMap(Platform.init),
                  let name = fields["n"], let card = PersonCard(contact: contact, name: name, platform: platform)
            else { throw .damaged }
            self = .person(server: server, invite: invite ?? nil, card: card)
        default:
            throw .damaged
        }
    }

    private static func fields(_ query: Substring) -> [String: String]? {
        var fields: [String: String] = [:]
        for pair in query.split(separator: "&", omittingEmptySubsequences: false) {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let value = String(parts[1]).removingPercentEncoding,
                  fields.updateValue(value, forKey: String(parts[0])) == nil else { return nil }
        }
        return fields
    }
}

private func percentEncoded(_ text: String) -> String {
    var allowed = CharacterSet(charactersIn: "a"..."z")
    allowed.insert(charactersIn: "A"..."Z")
    allowed.insert(charactersIn: "0"..."9")
    allowed.insert(charactersIn: "-._~")
    return text.addingPercentEncoding(withAllowedCharacters: allowed)!
}

extension Data {
    /// Lowercase hex only.
    init?(hex: String) {
        let digits = Array(hex.utf8)
        guard digits.count.isMultiple(of: 2) else { return nil }
        let values = digits.compactMap { digit -> UInt8? in
            switch digit {
            case 48...57: digit - 48
            case 97...102: digit - 87
            default: nil
            }
        }
        guard values.count == digits.count else { return nil }
        self.init(stride(from: 0, to: values.count, by: 2).map { values[$0] << 4 | values[$0 + 1] })
    }

    var hex: String { map { String(format: "%02x", $0) }.joined() }

    /// Without padding, and only in the form that `base64URL` writes.
    init?(base64URL text: String) {
        let standard = text.replacing("-", with: "+").replacing("_", with: "/")
        let padding = String(repeating: "=", count: (4 - standard.utf8.count % 4) % 4)
        guard let data = Data(base64Encoded: standard + padding), data.base64URL == text else { return nil }
        self = data
    }

    var base64URL: String {
        base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
}
