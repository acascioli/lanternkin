import Foundation
import Sodium

/// Random name of a phone: 16 bytes, written as lowercase hex.
public struct DeviceID: Hashable, Sendable {
    static let size = 16

    public let bytes: Data

    public init?(_ bytes: Data) {
        guard bytes.count == Self.size else { return nil }
        self.bytes = Data(bytes)
    }

    public init?(hex: String) {
        guard hex.utf8.count == 2 * Self.size, hex.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let bytes = Sodium().utils.hex2bin(hex) else { return nil }
        self.init(Data(bytes))
    }

    public var hex: String { bytes.map { String(format: "%02x", $0) }.joined() }
}

private let keySize = 32

/// Another phone, as read from its QR code.
public struct Contact: Hashable, Sendable {
    public let id: DeviceID
    public let publicKey: Data

    /// Returns nil when the key is not 32 bytes long.
    public init?(id: DeviceID, publicKey: Data) {
        guard publicKey.count == keySize else { return nil }
        self.id = id
        self.publicKey = publicKey
    }
}

/// This phone. The secret key must never leave it.
public struct Identity: Sendable {
    public let contact: Contact
    public let secretKey: Data

    /// Returns nil when a key is not 32 bytes long.
    public init?(id: DeviceID, publicKey: Data, secretKey: Data) {
        guard let contact = Contact(id: id, publicKey: publicKey), secretKey.count == keySize else { return nil }
        self.contact = contact
        self.secretKey = secretKey
    }

    public static func create() -> Identity {
        let sodium = Sodium()
        guard let keys = sodium.box.keyPair(), let id = sodium.randomBytes.buf(length: DeviceID.size) else {
            fatalError("The system cannot produce random numbers")
        }
        return Identity(id: DeviceID(Data(id))!, publicKey: Data(keys.publicKey), secretKey: Data(keys.secretKey))!
    }

    public var id: DeviceID { contact.id }
    public var publicKey: Data { contact.publicKey }
}

public struct Position: Codable, Equatable, Sendable {
    public var isMoving: Bool
    /// 0-100, or nil when unknown.
    public var battery: UInt8?
    public var counter: Int64
    /// Unix seconds.
    public var fixedAt, sentAt: Int64
    /// Ten-millionths of a degree.
    public var latE7, lonE7: Int32
    public var accuracyM: UInt32
    /// The number of the figure that stands for the sender, or nil for none. It can be one that this
    /// version does not know. Optional also because positions stored by version 0.3 do not have it.
    public var figure: UInt8?

    public init(
        isMoving: Bool, battery: UInt8?, counter: Int64, fixedAt: Int64, sentAt: Int64,
        latE7: Int32, lonE7: Int32, accuracyM: UInt32, figure: UInt8? = nil
    ) {
        self.isMoving = isMoving
        self.battery = battery
        self.counter = counter
        self.fixedAt = fixedAt
        self.sentAt = sentAt
        self.latE7 = latE7
        self.lonE7 = lonE7
        self.accuracyM = accuracyM
        self.figure = figure
    }

    var isValid: Bool {
        (battery ?? 0) <= 100 && counter >= 0
            && (-900_000_000...900_000_000).contains(latE7) && (-1_800_000_000...1_800_000_000).contains(lonE7)
    }
}

public enum MessageError: String, Error {
    /// Wrong length, altered, sealed with another key, or a key that cannot be used.
    case damaged
    /// Written by a newer app.
    case unsupported
    /// Authentic, but names a different sender or recipient.
    case misdirected
    case invalid
    /// Not newer than the last one accepted.
    case replayed
}
