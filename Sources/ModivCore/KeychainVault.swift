import ModivBrokers
import Foundation
import Security

public protocol KeychainStoring: Sendable {
    func setSecret(_ value: Data, pluginID: String, key: String) throws
    func getSecret(pluginID: String, key: String) throws -> Data?
    func deleteAllSecrets(for pluginID: String) throws -> Int
    func secretCount(for pluginID: String) throws -> Int
}

public enum KeychainVaultError: Error, LocalizedError, Sendable {
    case osStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .osStatus(let status): return "키체인 작업 실패 (OSStatus \(status))"
        }
    }
}

/// OS Keychain backed store isolated per plugin under `modiv.plugin.<pluginID>`.
public final class OSKeychainVault: KeychainStoring, @unchecked Sendable {
    public init() {}

    private func serviceName(for pluginID: String) -> String {
        ModivIdentity.pluginServicePrefix() + "\(pluginID)"
    }

    public func setSecret(_ value: Data, pluginID: String, key: String) throws {
        let service = serviceName(for: pluginID)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let updated = SecItemUpdate(query as CFDictionary, [kSecValueData as String: value] as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw KeychainVaultError.osStatus(updated) }
        var addQuery = query
        addQuery[kSecValueData as String] = value
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainVaultError.osStatus(status)
        }
    }

    public func getSecret(pluginID: String, key: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName(for: pluginID),
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw KeychainVaultError.osStatus(status)
        }
        return result as? Data
    }

    public func deleteAllSecrets(for pluginID: String) throws -> Int {
        let existing = try secretCount(for: pluginID)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName(for: pluginID)
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecItemNotFound { return 0 }
        guard status == errSecSuccess else {
            throw KeychainVaultError.osStatus(status)
        }
        return existing
    }

    public func secretCount(for pluginID: String) throws -> Int {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName(for: pluginID),
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return 0 }
        guard status == errSecSuccess else {
            throw KeychainVaultError.osStatus(status)
        }
        if let arr = result as? [[String: Any]] {
            return arr.count
        }
        return result != nil ? 1 : 0
    }
}

/// Thread-safe in-memory keychain store for deterministic unit tests and headless CI.
public final class InMemoryKeychainVault: KeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: [String: Data]] = [:]

    public init() {}

    public func setSecret(_ value: Data, pluginID: String, key: String) throws {
        lock.lock()
        defer { lock.unlock() }
        var bucket = storage[pluginID] ?? [:]
        bucket[key] = value
        storage[pluginID] = bucket
    }

    public func getSecret(pluginID: String, key: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return storage[pluginID]?[key]
    }

    public func deleteAllSecrets(for pluginID: String) throws -> Int {
        lock.lock()
        defer { lock.unlock() }
        let count = storage[pluginID]?.count ?? 0
        storage.removeValue(forKey: pluginID)
        return count
    }

    public func secretCount(for pluginID: String) throws -> Int {
        lock.lock()
        defer { lock.unlock() }
        return storage[pluginID]?.count ?? 0
    }
}
