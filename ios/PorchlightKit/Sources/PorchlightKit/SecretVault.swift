import Foundation
import Security
import Synchronization

public enum VaultError: Error, Equatable {
    /// The phone was restarted and nobody has unlocked it yet.
    case locked
    case failed(Int32)
}

/// Keeps one small secret, which never leaves this phone.
public protocol SecretVault: Sendable {
    func read() throws(VaultError) -> Data?
    func write(_ data: Data) throws(VaultError)
    func delete() throws(VaultError)
}

/// The iPhone Keychain. The access group is the first of the app's
/// entitlements, which the location extension will share.
public struct KeychainVault: SecretVault {
    private let service: String

    public init(service: String) { self.service = service }

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "account"]
    }

    public func read() throws(VaultError) -> Data? {
        var found: CFTypeRef?
        let request = query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        let status = SecItemCopyMatching(request as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return found as? Data
    }

    public func write(_ data: Data) throws(VaultError) {
        let values: [CFString: Any] = [
            kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        guard status == errSecItemNotFound else { return try check(status) }
        try check(SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil))
    }

    public func delete() throws(VaultError) {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func check(_ status: OSStatus) throws(VaultError) {
        switch status {
        case errSecSuccess: return
        case errSecInteractionNotAllowed: throw .locked
        default: throw .failed(status)
        }
    }
}

/// For tests and previews.
public final class MemoryVault: SecretVault {
    private struct State {
        var data: Data?
        var isLocked = false
        var refusesWrites = false
    }

    private let state = Mutex(State())

    public init() {}

    public var isLocked: Bool {
        get { state.withLock { $0.isLocked } }
        set { state.withLock { $0.isLocked = newValue } }
    }

    public var refusesWrites: Bool {
        get { state.withLock { $0.refusesWrites } }
        set { state.withLock { $0.refusesWrites = newValue } }
    }

    public func read() throws(VaultError) -> Data? {
        let now = state.withLock { $0 }
        if now.isLocked { throw .locked }
        return now.data
    }

    public func write(_ data: Data) throws(VaultError) { try set(data) }

    /// Works even while locked: nothing says that the real one would refuse.
    public func delete() throws(VaultError) { state.withLock { $0.data = nil } }

    private func set(_ data: Data) throws(VaultError) {
        let problem: VaultError? = state.withLock {
            if $0.isLocked { return .locked }
            if $0.refusesWrites { return .failed(-1) }
            $0.data = data
            return nil
        }
        if let problem { throw problem }
    }
}
