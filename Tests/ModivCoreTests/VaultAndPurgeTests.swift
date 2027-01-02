import XCTest
import ModivBrokers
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

    private func backupFolder() throws -> URL {
        // The real picker must reject the system temporary folder and the app's own vault.
        let folder = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("modiv-backups-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func unpack(_ archive: URL) throws -> (URL, RestoreInfo) {
        let restored = tempRoot.appendingPathComponent("restored")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-x", "-k", archive.path, restored.path]
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0)
        let entries = try FileManager.default.contentsOfDirectory(at: restored, includingPropertiesForKeys: nil)
        let root = try XCTUnwrap(entries.first { $0.lastPathComponent.hasPrefix("modiv-backup-") })
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let info = try decoder.decode(RestoreInfo.self, from: Data(contentsOf: root.appendingPathComponent("Restore-Info.json")))
        return (root, info)
    }

    func testSixStepAtomicZeroBytePurgeAndBackupZip() throws {
        let vault = try VaultStorage(rootURL: tempRoot)
        let keychain = InMemoryKeychainVault()
        let mux = Multiplexer()
        let engine = PurgeEngine(vault: vault, keychain: keychain)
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

        let dirs = try vault.ensurePluginVault(pluginID: pluginID)
        let clipboard = ClipboardProBroker(vaultDataURL: dirs.data, vaultCacheURL: dirs.cache)
        XCTAssertNotNil(clipboard.ingestText("unsaved clipboard fixture"))

        let beforeUsage = try vault.usage(for: pluginID)
        XCTAssertGreaterThan(beforeUsage.totalBytes, 0)
        XCTAssertEqual(beforeUsage.kvRowCount, 1)
        XCTAssertEqual(try keychain.secretCount(for: pluginID), 1)
        XCTAssertEqual(mux.activeBindingCount(for: pluginID), 1)

        var workerTerminated = false
        let backupDest = try backupFolder()
        let report = try engine.purge(
            pluginID: pluginID,
            backupBeforeDelete: true,
            backupDestinationDir: backupDest,
            terminateWorker: {
                clipboard.teardown()
                workerTerminated = true
            },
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

        let archive = URL(fileURLWithPath: try XCTUnwrap(report.backupArchivePath))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: backupDest.path), [archive.lastPathComponent])
        let (root, info) = try unpack(archive)
        XCTAssertEqual(info.pluginID, pluginID)
        XCTAssertEqual(info.kvRecords, ["pure_paste": "true"])
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("vault/data/clips.json")), Data("clip-data".utf8))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("vault/cache/thumb.bin")), Data("cache-data".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), ["Restore-Info.json", "vault"])
        let reopened = ClipboardProBroker(
            vaultDataURL: root.appendingPathComponent("vault/data"),
            vaultCacheURL: root.appendingPathComponent("vault/cache")
        )
        XCTAssertEqual(reopened.search().entries.first?.text, "unsaved clipboard fixture")
        reopened.teardown()
    }

    func testFailedBackupPreservesModuleState() throws {
        let vault = try VaultStorage(rootURL: tempRoot)
        let keychain = InMemoryKeychainVault()
        let mux = Multiplexer()
        let engine = PurgeEngine(vault: vault, keychain: keychain)
        let pluginID = "modiv.clipboard"
        let module = try vault.moduleDirectory(pluginID: pluginID, sha256: "abcdef1234567890")
        try FileManager.default.createDirectory(at: module, withIntermediateDirectories: true)
        let moduleFile = module.appendingPathComponent("plugin.wasm")
        let moduleData = Data("module fixture".utf8)
        try moduleData.write(to: moduleFile)
        let vaultData = Data("vault fixture".utf8)
        let vaultFile = try vault.writeVaultData(vaultData, pluginID: pluginID, bucket: "data", relativePath: "clips.json")
        try vault.setKV(pluginID: pluginID, key: "pure_paste", value: "true")
        let credential = Data("fixture credential".utf8)
        try keychain.setSecret(credential, pluginID: pluginID, key: "api_key")
        mux.registerHotkey(HotkeyBinding(pluginID: pluginID, shortcut: "cmd+shift+v", actionID: "open"))
        let invalidDestination = tempRoot.appendingPathComponent("not-a-directory")
        try Data("fixture".utf8).write(to: invalidDestination)
        var workerTerminated = false

        let folder = try backupFolder()
        let link = folder.appendingPathComponent("vault-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: vaultFile.deletingLastPathComponent())
        let trash = folder.appendingPathComponent(".Trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: false)
        for destination in [nil, invalidDestination, module, link, trash, FileManager.default.temporaryDirectory] {
            XCTAssertThrowsError(try engine.purge(
                pluginID: pluginID, backupBeforeDelete: true, backupDestinationDir: destination,
                terminateWorker: { workerTerminated = true },
                unbindMultiplexer: { mux.unbindAll(for: pluginID) }
            ))
        }
        XCTAssertEqual(try Data(contentsOf: moduleFile), moduleData)
        XCTAssertEqual(try Data(contentsOf: vaultFile), vaultData)
        XCTAssertEqual(try vault.getKV(pluginID: pluginID, key: "pure_paste"), "true")
        XCTAssertEqual(try keychain.getSecret(pluginID: pluginID, key: "api_key"), credential)
        XCTAssertEqual(mux.activeBindingCount(for: pluginID), 1)
        XCTAssertFalse(workerTerminated)
    }

    func testBackupRejectsReadableZipWithChangedContents() throws {
        let id = "modiv.clipboard"
        let vault = try VaultStorage(rootURL: tempRoot)
        let keychain = InMemoryKeychainVault()
        let original = Data("original".utf8)
        let live = try vault.writeVaultData(original, pluginID: id, relativePath: "clips.json")
        try vault.setKV(pluginID: id, key: "state", value: "active")
        try keychain.setSecret(Data("secret".utf8), pluginID: id, key: "token")
        let destination = try backupFolder()
        let engine = PurgeEngine(vault: vault, keychain: keychain) { source, archive in
            // A valid ZIP with the same filenames and sizes must still fail verification.
            try Data("modified".utf8).write(to: source.appendingPathComponent("vault/data/clips.json"))
            try PurgeEngine.zip(source, to: archive)
        }

        XCTAssertThrowsError(try engine.purge(
            pluginID: id, backupBeforeDelete: true, backupDestinationDir: destination,
            terminateWorker: { XCTFail("Unexpected teardown") }, unbindMultiplexer: { XCTFail("Unexpected unbind") }
        )) { error in
            XCTAssertTrue(L10nErrorTables.message(error, lang: .en).contains("Backup verification failed"))
        }
        XCTAssertEqual(try Data(contentsOf: live), original)
        XCTAssertEqual(try vault.getKV(pluginID: id, key: "state"), "active")
        XCTAssertEqual(try keychain.secretCount(for: id), 1)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
    }

    @MainActor func testBackupIncludesFinalDaemonWriteAndOriginalState() throws {
        let host = try PluginHost(vaultRootURL: tempRoot)
        let id = FlagshipCatalog.timeTrackID
        _ = try host.installFromMarketplace(pluginID: id)
        let daemon = try PluginHost(vaultRootURL: tempRoot, autoRestore: true)
        let storage = daemon.vault
        daemon.onFlagshipLifecycle = { plugin, event in
            if event == .suspend {
                try? storage.setKV(pluginID: plugin, key: "timetrack_state_json", value: "latest")
            }
        }
        let report = try host.purgePlugin(pluginID: id, backupBeforeDelete: true, backupDestinationDir: backupFolder()) { _ in
            daemon.reloadInstalledStatesFromVault()
            XCTAssertEqual(daemon.installedPlugins[id]?.state, .restricted)
        }
        let archive = URL(fileURLWithPath: try XCTUnwrap(report.backupArchivePath))
        let (_, info) = try unpack(archive)
        XCTAssertEqual(info.kvRecords["timetrack_state_json"], "latest")
        XCTAssertEqual(info.kvRecords["state"], "active")
        XCTAssertTrue(report.isZeroResidueVerified)
    }

    @MainActor func testBackupTimeoutRestoresOnlyPreviouslyActiveModules() throws {
        let host = try PluginHost(vaultRootURL: tempRoot)
        let id = FlagshipCatalog.clipboardID
        _ = try host.installFlagship(manifest: FlagshipCatalog.clipboardManifest)
        let folder = try backupFolder()
        var events: [FlagshipLifecycleEvent] = []
        host.onFlagshipLifecycle = { _, event in events.append(event) }
        for state in [PluginState.active, .restricted] {
            if state == .restricted { host.toggleRestrictedMode(pluginID: id) }
            events.removeAll()
            XCTAssertThrowsError(try host.purgePlugin(pluginID: id, backupBeforeDelete: true, backupDestinationDir: folder) { _ in
                throw POSIXError(.ETIMEDOUT)
            })
            XCTAssertEqual(events, state == .active ? [.suspend, .activate] : [])
            XCTAssertEqual(host.installedPlugins[id]?.state, state)
            XCTAssertEqual(try host.vault.getKV(pluginID: id, key: "state"), state.rawValue)
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        }
    }

    func testMissingVaultCannotSilentlySkipBackup() throws {
        let vault = try VaultStorage(rootURL: tempRoot)
        let engine = PurgeEngine(vault: vault, keychain: InMemoryKeychainVault())
        try vault.setKV(pluginID: "modiv.clipboard", key: "state", value: "restricted")
        let destination = try backupFolder()
        XCTAssertThrowsError(try engine.purge(
            pluginID: "modiv.clipboard", backupBeforeDelete: true, backupDestinationDir: destination,
            terminateWorker: { XCTFail("Unexpected teardown") }, unbindMultiplexer: { XCTFail("Unexpected unbind") }
        ))
        XCTAssertEqual(try vault.getKV(pluginID: "modiv.clipboard", key: "state"), "restricted")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
    }

    func testSelfUninstallerSnippet() {
        let uninstaller = SelfUninstaller()
        XCTAssertEqual(uninstaller.tccResetSnippet, "tccutil reset All app.ezbuilder.modiv")
        let report = uninstaller.prepareCleanUninstall(vaultRootURL: tempRoot, dryRun: true)
        XCTAssertTrue(report.loginItemUnregistered)
        XCTAssertTrue(report.cfprefsdDomainCleared)
        XCTAssertEqual(report.tccResetCommand, "tccutil reset All app.ezbuilder.modiv")
    }
}
