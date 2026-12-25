import Foundation
import Sodium

/// Position messages as described in protocol/README.md.
public enum PositionMessage {
    public static let size = 136

    private static let plainSize = 96
    private static let version: UInt8 = 1
    private static let positionKind: UInt8 = 1
    private static let unknownBattery: UInt8 = 255
    private static let noFigure: UInt8 = 0

    public static func seal(_ position: Position, from sender: Identity, to recipient: Contact) throws(MessageError) -> Data {
        guard position.isValid else { throw .invalid }
        var plain = Data([version, positionKind, position.isMoving ? 1 : 0, position.battery ?? unknownBattery])
        plain.append(sender.id.bytes)
        plain.append(recipient.id.bytes)
        plain.append(bigEndian: position.counter)
        plain.append(bigEndian: position.fixedAt)
        plain.append(bigEndian: position.sentAt)
        plain.append(bigEndian: position.latE7)
        plain.append(bigEndian: position.lonE7)
        plain.append(bigEndian: position.accuracyM)
        plain.append(position.figure ?? noFigure)
        plain.append(Data(count: plainSize - plain.count))

        let sealed: Bytes? = Sodium().box.seal(
            message: Bytes(plain), recipientPublicKey: Bytes(recipient.publicKey), senderSecretKey: Bytes(sender.secretKey)
        )
        guard let sealed else { throw .damaged }
        return Data(sealed)
    }

    /// `lastCounter` is the counter of the last message accepted from this sender, or -1.
    public static func open(
        _ box: Data, from sender: Contact, to recipient: Identity, after lastCounter: Int64
    ) throws(MessageError) -> Position {
        guard box.count == size, let plain = Sodium().box.open(
            nonceAndAuthenticatedCipherText: Bytes(box),
            senderPublicKey: Bytes(sender.publicKey), recipientSecretKey: Bytes(recipient.secretKey)
        ) else { throw .damaged }
        guard plain[0] == version, plain[1] == positionKind else { throw .unsupported }
        guard Data(plain[4..<20]) == sender.id.bytes, Data(plain[20..<36]) == recipient.id.bytes else { throw .misdirected }

        let battery = plain[3]
        let position = Position(
            isMoving: plain[2] == 1, battery: battery == unknownBattery ? nil : battery,
            counter: plain.integer(at: 36), fixedAt: plain.integer(at: 44), sentAt: plain.integer(at: 52),
            latE7: plain.integer(at: 60), lonE7: plain.integer(at: 64), accuracyM: plain.integer(at: 68),
            figure: plain[72] == noFigure ? nil : plain[72]
        )
        guard plain[2] <= 1, position.isValid else { throw .invalid }
        guard position.counter > lastCounter else { throw .replayed }
        return position
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(bigEndian value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}

private extension Array where Element == UInt8 {
    func integer<T: FixedWidthInteger>(at offset: Int) -> T {
        self[offset..<offset + MemoryLayout<T>.size].reduce(T.zero) { $0 << 8 | T(truncatingIfNeeded: $1) }
    }
}
