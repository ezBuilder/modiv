import XCTest
@testable import ModivCore

final class VaultAndPurgeTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-vault-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testOpaqueVaultIsolationAndSymlinkEscapeBlocked() throws {
        let vault = try VaultStorage(rootURL: tempRoot)
        let pluginID = "modiv.clipboard"

        // Normal write/read inside opaque vault
        let payload = Data("vault-secret-payload".utf8)
        let fileURL = try vault.writeVaultData(payload, pluginID: pluginID, bucket: "data", relativePath: "history.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        let readBack = try vault.readVaultData(pluginID: pluginID, bucket: "data", relativePath: "history.json")
        XCTAssertEqual(readBack, payload)

        // Path traversal blocked
        XCTAssertThrowsError(try vault.safeVaultFileURL(pluginID: pluginID, bucket: "data", relativePath: "../../outside.txt")) { err in
            guard case VaultError.pathEscapeBlocked = err else {
                XCTFail("Expected pathEscapeBlocked, got \(err)")
                return
            }
        }

        // Symlink escape blocked
        let outsideFile = tempRoot.appendingPathComponent("host-outside.txt")
        try Data("host-only".utf8).write(to: outsideFile)
        let dirs = try vault.ensurePluginVault(pluginID: pluginID)
        let evilLink = dirs.data.appendingPathComponent("escape-link")
        try FileManager.default.createSymbolicLink(at: evilLink, withDestinationURL: outsideFile)

        XCTAssertThrowsError(try vault.safeVaultFileURL(pluginID: pluginID, bucket: "data", relativePath: "escape-link")) { err in
            guard case VaultError.symlinkEscapeBlocked = err else {
                XCTFail("Expected symlinkEscapeBlocked, got \(err)")
                return
            }
        }
    }

    func testSQLiteVirtualKVAndIncrementalVacuum() throws {
        let vault = try VaultStorage(rootURL: tempRoot)
        let pluginID = "modiv.clipboard"

        try vault.setKV(pluginID: pluginID, key: "pure_paste", value: "true")
        try vault.setKV(pluginID: pluginID, key: "max_items", value: "200")
        XCTAssertEqual(try vault.getKV(pluginID: pluginID, key: "pure_paste"), "true")
        XCTAssertEqual(try vault.kvCount(for: pluginID), 2)

        let deleted = try vault.purgeKV(for: pluginID)
        XCTAssertEqual(deleted, 2)
        XCTAssertEqual(try vault.kvCount(for: pluginID), 0)
        XCTAssertNil(try vault.getKV(pluginID: pluginID, key: "pure_paste"))
    }

    func testEncryptedBackupBeforeRemoval() throws {
        let vault = try VaultStorage(rootURL: tempRoot.appendingPathComponent("installation"))
        let keychain = InMemoryKeychainVault()
        let mux = Multiplexer()
        let engine = PurgeEngine(vault: vault, keychain: keychain, allowTemporaryBackupDestinations: true)
        let pluginID = "modiv.clipboard"

        // Populate module, vault data/cache, KV, keychain, multiplexer
        let modDir = try vault.moduleDirectory(pluginID: pluginID, sha256: "abcdef1234567890")
        try FileManager.default.createDirectory(at: modDir, withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: 4096).write(to: modDir.appendingPathComponent("plugin.wasm"))
        _ = try vault.writeVaultData(Data("clip-data".utf8), pluginID: pluginID, bucket: "data", relativePath: "clips.json")
        _ = try vault.writeVaultData(Data("cache-data".utf8), pluginID: pluginID, bucket: "cache", relativePath: "thumb.bin")
        try vault.setKV(pluginID: pluginID, key: "pure_paste", value: "true")
        try keychain.setSecret(Data("token-123".utf8), pluginID: pluginID, key: "api_key")
        mux.registerHotkey(HotkeyBinding(pluginID: pluginID, shortcut: "cmd+shift+v", actionID: "open"))

        let beforeUsage = try vault.usage(for: pluginID)
        XCTAssertGreaterThan(beforeUsage.totalBytes, 0)
        XCTAssertEqual(beforeUsage.kvRowCount, 1)
        XCTAssertEqual(try keychain.secretCount(for: pluginID), 1)
        XCTAssertEqual(mux.activeBindingCount(for: pluginID), 1)

        var workerTerminated = false
        let backupDest = tempRoot.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: backupDest, withIntermediateDirectories: true)
        let report = try engine.purge(
            pluginID: pluginID,
            backupBeforeDelete: true,
            backupDestinationDir: backupDest,
            backupRecoverySecret: "fixture recovery secret",
            terminateWorker: { workerTerminated = true },
            unbindMultiplexer: { mux.unbindAll(for: pluginID) }
        )

        XCTAssertTrue(workerTerminated)
        XCTAssertEqual(report.steps.count, 6)
        XCTAssertTrue(report.steps.allSatisfy(\.succeeded))
        XCTAssertTrue(report.isZeroResidueVerified)
        XCTAssertEqual(report.totalRemainingBytes, 0)
        XCTAssertEqual(report.remainingKVRows, 0)
        XCTAssertEqual(report.remainingKeychainSecrets, 0)
        XCTAssertEqual(mux.activeBindingCount(for: pluginID), 0)

        let path = try XCTUnwrap(report.backupArchivePath)
        let protected = try Data(contentsOf: URL(fileURLWithPath: path))
        XCTAssertNil(protected.range(of: Data("clip-data".utf8)))
        XCTAssertNil(protected.range(of: Data("token-123".utf8)))
        XCTAssertThrowsError(try PortableBackup.open(protected, secret: "wrong secret"))
        let zip = try PortableBackup.open(protected, secret: "fixture recovery secret")
        let zipURL = tempRoot.appendingPathComponent("verified.zip")
        try zip.write(to: zipURL)
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-l", zipURL.path]
        proc.standardOutput = pipe
        try proc.run()
        proc.waitUntilExit()
        let listing = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertTrue(listing.contains("Restore-Info.json"))
        XCTAssertTrue(listing.contains("clips.json"))
        let restoredVault = try VaultStorage(rootURL: tempRoot.appendingPathComponent("fresh-install"))
        let restoreEngine = PurgeEngine(vault: restoredVault, keychain: InMemoryKeychainVault())
        XCTAssertThrowsError(try restoreEngine.restoreBackup(at: URL(fileURLWithPath: path), recoverySecret: "wrong"))
        XCTAssertEqual(try restoreEngine.restoreBackup(at: URL(fileURLWithPath: path), recoverySecret: "fixture recovery secret"), pluginID)
        XCTAssertEqual(try restoredVault.getKV(pluginID: pluginID, key: "pure_paste"), "true")
        XCTAssertEqual(try restoredVault.readVaultData(pluginID: pluginID, bucket: "data", relativePath: "clips.json"), Data("clip-data".utf8))
        XCTAssertEqual(try restoredVault.allModuleDirectories(for: pluginID).count, 1)
        XCTAssertThrowsError(try restoreEngine.restoreBackup(at: URL(fileURLWithPath: path), recoverySecret: "fixture recovery secret"))
    }

    func testMissingBackupDestinationDoesNotModifyModule() throws {
        let vault = try VaultStorage(rootURL: tempRoot)
        let keychain = InMemoryKeychainVault()
        let engine = PurgeEngine(vault: vault, keychain: keychain)
        let pluginID = "modiv.clipboard"
        try vault.setKV(pluginID: pluginID, key: "setting", value: "value")
        try keychain.setSecret(Data("credential".utf8), pluginID: pluginID, key: "token")
        var terminated = false
        XCTAssertThrowsError(try engine.purge(pluginID: pluginID, backupBeforeDelete: true,
            terminateWorker: { terminated = true }, unbindMultiplexer: {}))
        XCTAssertFalse(terminated)
        XCTAssertEqual(try vault.getKV(pluginID: pluginID, key: "setting"), "value")
        XCTAssertEqual(try keychain.secretCount(for: pluginID), 1)
    }

    func testFailedPurgeStepCannotBeVerified() {
        let report = PurgeAuditReport(pluginID: "fixture", steps: [
            PurgeStepReceipt(step: 1, title: "Remove", succeeded: false, detail: "denied")
        ], remainingModuleBytes: 0, remainingVaultBytes: 0, remainingKVRows: 0,
           remainingKeychainSecrets: 0, backupArchivePath: nil)
        XCTAssertFalse(report.isZeroResidueVerified)
    }

    func testSelfUninstallerPreviewAndConfirmedFixtureRemoval() throws {
        let uninstaller = SelfUninstaller(bundleID: "fixture.modiv")
        let vault = tempRoot.appendingPathComponent("vault", isDirectory: true)
        let neighbour = tempRoot.appendingPathComponent("neighbour", isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: neighbour, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: vault.appendingPathComponent("data"))
        let preview = uninstaller.preview(vaultRootURL: vault)
        XCTAssertEqual(preview.vaultBytes, 7)
        XCTAssertEqual(preview.tccResetCommand, "tccutil reset All fixture.modiv")
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.path))

        var steps: [String] = []
        XCTAssertThrowsError(try uninstaller.removeConfirmed(
            confirmed: false, vaultRootURL: vault, approvedVaultRootURL: vault,
            quiesce: { steps.append("quiesce") }, unregisterServices: {},
            removeCredentials: {}, clearPreferences: {}))
        XCTAssertTrue(steps.isEmpty)
        XCTAssertThrowsError(try uninstaller.removeConfirmed(
            confirmed: true, vaultRootURL: vault, approvedVaultRootURL: vault,
            quiesce: { throw SelfUninstaller.RemovalError.incomplete("blocked") },
            unregisterServices: {}, removeCredentials: {}, clearPreferences: {}))
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.path))
        try uninstaller.removeConfirmed(
            confirmed: true, vaultRootURL: vault, approvedVaultRootURL: vault,
            quiesce: { steps.append("quiesce") },
            unregisterServices: { steps.append("unregister") },
            removeCredentials: { steps.append("credentials") },
            clearPreferences: { steps.append("preferences") })
        XCTAssertEqual(steps, ["quiesce", "unregister", "preferences", "credentials"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: neighbour.path))
    }
}
