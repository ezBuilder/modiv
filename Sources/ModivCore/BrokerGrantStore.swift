import Foundation

/// Persists explicit per-operation choices in the module's vault namespace.
public struct BrokerGrantStore {
    private let vault: VaultStorage
    private let key = "broker.grants.v1"

    public init(vault: VaultStorage) { self.vault = vault }

    public func grants(moduleID: String) -> Set<String> {
        guard let raw = try? vault.getKV(pluginID: moduleID, key: key),
              let data = raw.data(using: .utf8),
              let values = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(values)
    }

    public func save(moduleID: String, operations: Set<String>, available: Set<String>) throws {
        guard operations.isSubset(of: available) else {
            throw VaultError.ioError("Unknown broker operation")
        }
        let data = try JSONEncoder().encode(operations.sorted())
        guard let raw = String(data: data, encoding: .utf8) else { throw VaultError.ioError("Cannot encode broker grants") }
        try vault.setKV(pluginID: moduleID, key: key, value: raw)
    }
}
