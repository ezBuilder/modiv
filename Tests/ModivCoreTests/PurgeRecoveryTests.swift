import Foundation
import XCTest
@testable import ModivCore
import ModivBrokers

private final class RecoverableKeychain: KeychainStoring, @unchecked Sendable {
    let storage = InMemoryKeychainVault()
    var failDelete = true
    func setSecret(_ value: Data, pluginID: String, key: String) throws { try storage.setSecret(value, pluginID: pluginID, key: key) }
    func getSecret(pluginID: String, key: String) throws -> Data? { try storage.getSecret(pluginID: pluginID, key: key) }
    func secretCount(for pluginID: String) throws -> Int { try storage.secretCount(for: pluginID) }
    func deleteAllSecrets(for pluginID: String) throws -> Int {
        if failDelete { throw VaultError.ioError("injected keychain failure") }
        return try storage.deleteAllSecrets(for: pluginID)
    }
}

final class PurgeRecoveryTests: XCTestCase {
    func testCommittedRemovalRetriesCredentialsOnRestart() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = try VaultStorage(rootURL: root)
        let keys = RecoverableKeychain()
        let id = "modiv.fixture"
        try keys.setSecret(Data("value".utf8), pluginID: id, key: "token")
        try vault.setKV(pluginID: id, key: "setting", value: "value")
        _ = try vault.writeVaultData(Data("content".utf8), pluginID: id, bucket: "data", relativePath: "test")
        let engine = PurgeEngine(vault: vault, keychain: keys)
        XCTAssertThrowsError(try engine.purge(pluginID: id, terminateWorker: {}, unbindMultiplexer: {}))
        XCTAssertEqual(try keys.secretCount(for: id), 1)
        XCTAssertNil(try vault.getKV(pluginID: id, key: "setting"))
        keys.failDelete = false
        let restarted = PurgeEngine(vault: vault, keychain: keys)
        try restarted.recoverPendingRemovals()
        try restarted.recoverPendingRemovals()
        XCTAssertEqual(try keys.secretCount(for: id), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try vault.vaultDirectory(for: id).path))
    }
}

extension PurgeRecoveryTests {
    func testPrecommitFailuresPreserveDataAndCredentials() throws {
        let phases: [PurgeEngine.PurgePhase] = [.snapshot, .archive, .verification, .publication, .moduleRemoval, .sqliteCommit]
        for phase in phases {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let vault = try VaultStorage(rootURL: root.appendingPathComponent("installation"))
            let destination = root.appendingPathComponent("exports")
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let keys = RecoverableKeychain()
            keys.failDelete = false
            let id = "modiv.fixture"
            try vault.setKV(pluginID: id, key: "setting", value: "value")
            try keys.setSecret(Data("secret".utf8), pluginID: id, key: "token")
            _ = try vault.writeVaultData(Data("content".utf8), pluginID: id, bucket: "data", relativePath: "file")
            let module = try vault.moduleDirectory(pluginID: id, sha256: "abc")
            try FileManager.default.createDirectory(at: module, withIntermediateDirectories: true)
            try Data("module".utf8).write(to: module.appendingPathComponent("file"))
            let engine = PurgeEngine(vault: vault, keychain: keys, allowTemporaryBackupDestinations: true,
                                     failureHook: { current in
                if current == phase { throw VaultError.ioError("injected failure") }
            })
            XCTAssertThrowsError(try engine.purge(pluginID: id, backupBeforeDelete: true,
                backupDestinationDir: destination, backupRecoverySecret: "fixture secret",
                terminateWorker: {}, unbindMultiplexer: {}), "phase \(phase)")
            XCTAssertEqual(try vault.getKV(pluginID: id, key: "setting"), "value", "phase \(phase)")
            XCTAssertEqual(try keys.getSecret(pluginID: id, key: "token"), Data("secret".utf8), "phase \(phase)")
            XCTAssertEqual(try vault.readVaultData(pluginID: id, bucket: "data", relativePath: "file"), Data("content".utf8), "phase \(phase)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: module.path), "phase \(phase)")
            try PurgeEngine(vault: vault, keychain: keys).recoverPendingRemovals()
        }
    }

    func testRestartRollsBackStagedRemovalFromJournal() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let vault = try VaultStorage(rootURL: root)
        let id = "modiv.fixture"
        try vault.setKV(pluginID: id, key: "setting", value: "value")
        let original = try vault.vaultDirectory(for: id)
        _ = try vault.writeVaultData(Data("content".utf8), pluginID: id, bucket: "data", relativePath: "file")
        let module = try vault.moduleDirectory(pluginID: id, sha256: "abc")
        try fm.createDirectory(at: module, withIntermediateDirectories: true)
        let transaction = root.appendingPathComponent("PurgeTransactions/fixture")
        try fm.createDirectory(at: transaction.appendingPathComponent("modules"), withIntermediateDirectories: true)
        let journal: [String: Any] = ["pluginID": id, "kv": ["setting": "value"],
                                      "moduleNames": [module.lastPathComponent], "committed": false]
        try JSONSerialization.data(withJSONObject: journal).write(to: transaction.appendingPathComponent("journal.json"))
        try fm.moveItem(at: original, to: transaction.appendingPathComponent("vault"))
        try fm.moveItem(at: module, to: transaction.appendingPathComponent("modules").appendingPathComponent(module.lastPathComponent))
        _ = try vault.purgeKV(for: id)
        let restarted = PurgeEngine(vault: vault, keychain: InMemoryKeychainVault())
        do {
            let daemonLease = try XCTUnwrap(ProcessLease(root.appendingPathComponent("core_daemon.lock")))
            XCTAssertThrowsError(try restarted.recoverPendingRemovals())
            XCTAssertTrue(fm.fileExists(atPath: transaction.path))
            withExtendedLifetime(daemonLease) {}
        }
        try restarted.recoverPendingRemovals()
        try restarted.recoverPendingRemovals()
        XCTAssertEqual(try vault.getKV(pluginID: id, key: "setting"), "value")
        XCTAssertEqual(try vault.readVaultData(pluginID: id, bucket: "data", relativePath: "file"), Data("content".utf8))
        XCTAssertTrue(fm.fileExists(atPath: module.path))
        XCTAssertFalse(fm.fileExists(atPath: transaction.path))
    }
    func testDirectRemovalRollbackIsRepeatable() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let vault = try VaultStorage(rootURL: root)
        let keys = InMemoryKeychainVault()
        let id = "modiv.fixture"
        try vault.setKV(pluginID: id, key: "state", value: "paused")
        try keys.setSecret(Data("secret".utf8), pluginID: id, key: "token")
        _ = try vault.writeVaultData(Data("content".utf8), pluginID: id, bucket: "data", relativePath: "file")
        for iteration in 0..<20 {
            let engine = PurgeEngine(vault: vault, keychain: keys, allowTemporaryBackupDestinations: true,
                                     failureHook: { phase in
                if phase == .sqliteCommit { throw VaultError.ioError("injected failure") }
            })
            XCTAssertThrowsError(try engine.purge(pluginID: id, terminateWorker: {}, unbindMultiplexer: {}), "iteration \(iteration)")
            XCTAssertEqual(try vault.getKV(pluginID: id, key: "state"), "paused")
            XCTAssertEqual(try keys.secretCount(for: id), 1)
            XCTAssertEqual(try vault.readVaultData(pluginID: id, bucket: "data", relativePath: "file"), Data("content".utf8))
        }
    }

}
