import Foundation
import Security

public enum SecretName: String { case claude, helper }

/// Where Kite keeps its keys.
public protocol SecretStore {
    func read(_ n: SecretName) throws -> Data?
    func save(_ d: Data, as n: SecretName) throws
    func delete(_ n: SecretName) throws
}

public struct SecretError: LocalizedError {
    public let status: OSStatus
    public var errorDescription: String? { "The Keychain couldn't be used (code \(status))." }
}

/// The phone's Keychain. Keys can be read only while it is unlocked, and never leave it in a backup.
public struct KeychainStore: SecretStore {
    private let service: String
    public init(service: String = "Kite") { self.service = service }

    private func query(_ n: SecretName) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: n.rawValue]
    }
    public func read(_ n: SecretName) throws -> Data? {
        var q = query(n), out: CFTypeRef?
        q[kSecReturnData] = true; q[kSecMatchLimit] = kSecMatchLimitOne
        let s = SecItemCopyMatching(q as CFDictionary, &out)
        if s == errSecItemNotFound { return nil }
        guard s == errSecSuccess else { throw SecretError(status: s) }
        return out as? Data
    }
    public func save(_ d: Data, as n: SecretName) throws {
        let values: [CFString: Any] = [kSecValueData: d, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var s = SecItemUpdate(query(n) as CFDictionary, values as CFDictionary)
        if s == errSecItemNotFound {
            s = SecItemAdd(query(n).merging(values) { $1 } as CFDictionary, nil)
        }
        guard s == errSecSuccess else { throw SecretError(status: s) }
    }
    public func delete(_ n: SecretName) throws {
        let s = SecItemDelete(query(n) as CFDictionary)
        guard s == errSecSuccess || s == errSecItemNotFound else { throw SecretError(status: s) }
    }
}

/// Forgets everything when it goes away. For tests.
public final class MemoryStore: SecretStore, @unchecked Sendable {
    private var items: [SecretName: Data] = [:]
    private let lock = NSLock()
    public init() {}
    public func read(_ n: SecretName) throws -> Data? { lock.lock(); defer { lock.unlock() }; return items[n] }
    public func save(_ d: Data, as n: SecretName) throws { lock.lock(); defer { lock.unlock() }; items[n] = d }
    public func delete(_ n: SecretName) throws { lock.lock(); defer { lock.unlock() }; items[n] = nil }
}
