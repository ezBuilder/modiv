import Foundation
import XCTest
@testable import ModivCore
@testable import ModivBrokers

private enum HostRecoveryFixtureError: Error { case credentialCleanup }

private final class HostRecoveryFixtureKeychain: KeychainStoring, @unchecked Sendable {
    private let storage = InMemoryKeychainVault()
    var failDeletion = false

    func setSecret(_ value: Data, pluginID: String, key: String) throws {
        try storage.setSecret(value, pluginID: pluginID, key: key)
    }
    func getSecret(pluginID: String, key: String) throws -> Data? {
        try storage.getSecret(pluginID: pluginID, key: key)
    }
    func deleteAllSecrets(for pluginID: String) throws -> Int {
        if failDeletion { throw HostRecoveryFixtureError.credentialCleanup }
        return try storage.deleteAllSecrets(for: pluginID)
    }
    func secretCount(for pluginID: String) throws -> Int {
        try storage.secretCount(for: pluginID)
    }
}

final class HostRecoveryTests: XCTestCase {
    private let pluginID = "review.counter"
    private let recoverySecret = "synthetic-recovery-secret"

    /// A checkout-local destination is outside both the vault and system temp,
    /// while remaining disposable and never touching the user's Trash.
    private func fixtureRoot() throws -> URL {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let root = repository.appendingPathComponent(".build/host-recovery-tests/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func package(_ version: String = "1.0.0") -> ModivPackage {
        let source = """
        function initialState() { return {count: 0}; }
        function handleAction(state, actionId, payload) {
            return {state: {count: state.count + 1}, effects: []};
        }
        function render(state, surface) {
            return {version: 1, surface: surface, root: {id: 'root', type: 'stack', axis: 'vertical',
                children: [{id: 'status', type: 'text', content: 'revision-\(version)-' + state.count}]}};
        }
        """
        let manifest = ModivManifest(
            id: pluginID, name: "Counter", subtitle: "Synthetic fixture", version: version,
            author: "Fixture", runtimeKind: .script, iconSymbol: "circle", phase: .p0,
            capabilities: [], networkPolicy: .offline, surfaces: [.commandBar],
            scorecard: .unknown(), replacesApps: []
        )
        return ModivPackage(manifest: manifest, scriptSource: source,
                            sha256Hex: MarketplaceClient.sha256Hex(of: Data(source.utf8)))
    }

    private func stateCount(_ vault: VaultStorage) throws -> Int {
        let data = try vault.readVaultData(pluginID: pluginID, bucket: "data", relativePath: "state.json")
        let value = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Int])
        return try XCTUnwrap(value["count"])
    }

    @MainActor
    func testBackupIncludesLatestTickState() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let backups = root.appendingPathComponent("exports", isDirectory: true)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let host = try PluginHost(vaultRootURL: root.appendingPathComponent("source"))
        _ = try host.installPackage(package(), recordDownload: false)
        _ = try host.dispatchAction(pluginID: pluginID, actionID: "tick")

        let report = try host.purgePlugin(pluginID: pluginID, backupBeforeDelete: true,
                                          backupDestinationDir: backups, backupRecoverySecret: recoverySecret)
        let archive = try XCTUnwrap(report.backupArchivePath)
        let restored = try VaultStorage(rootURL: root.appendingPathComponent("restored"))
        let engine = PurgeEngine(vault: restored, keychain: InMemoryKeychainVault())
        XCTAssertEqual(try engine.restoreBackup(at: URL(fileURLWithPath: archive), recoverySecret: recoverySecret), pluginID)
        XCTAssertEqual(try stateCount(restored), 1, "Backup must include the most recent in-memory tick")
    }

    @MainActor
    func testBackupAbortsIfPendingStateCannotBeWritten() throws {
        guard geteuid() != 0 else { throw XCTSkip("POSIX permission failure requires a non-root account") }
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let backups = root.appendingPathComponent("exports", isDirectory: true)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let keys = HostRecoveryFixtureKeychain()
        let host = try PluginHost(vaultRootURL: root.appendingPathComponent("source"), keychain: keys)
        _ = try host.installPackage(package(), recordDownload: false)
        try keys.setSecret(Data([1]), pluginID: pluginID, key: "credential")
        _ = try host.dispatchAction(pluginID: pluginID, actionID: "set_pending")
        let dataDir = try host.vault.ensurePluginVault(pluginID: pluginID).data
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dataDir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dataDir.path) }
        XCTAssertThrowsError(try Data([0]).write(to: dataDir.appendingPathComponent("permission-probe"), options: .atomic),
                             "The injected filesystem failure must actually prevent writes")

        XCTAssertThrowsError(try host.purgePlugin(pluginID: pluginID, backupBeforeDelete: true,
                                                  backupDestinationDir: backups, backupRecoverySecret: recoverySecret))
        XCTAssertEqual(host.installedPlugins[pluginID]?.state, .active)
        XCTAssertFalse(try host.vault.allModuleDirectories(for: pluginID).isEmpty)
        XCTAssertEqual(try keys.getSecret(pluginID: pluginID, key: "credential"), Data([1]))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: backups.path).isEmpty)
    }

    @MainActor
    func testFailedBackupRestoresActiveScriptRuntime() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let backups = root.appendingPathComponent("exports", isDirectory: true)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let host = try PluginHost(vaultRootURL: root.appendingPathComponent("source"))
        _ = try host.installPackage(package(), recordDownload: false)
        _ = try host.dispatchAction(pluginID: pluginID, actionID: "increment")
        let dataDir = try host.vault.ensurePluginVault(pluginID: pluginID).data
        try FileManager.default.createSymbolicLink(at: dataDir.appendingPathComponent("fixture-link"),
                                                   withDestinationURL: dataDir.appendingPathComponent("state.json"))

        XCTAssertThrowsError(try host.purgePlugin(pluginID: pluginID, backupBeforeDelete: true,
                                                  backupDestinationDir: backups, backupRecoverySecret: recoverySecret))
        XCTAssertEqual(host.installedPlugins[pluginID]?.state, .active)
        XCTAssertFalse(try host.vault.allModuleDirectories(for: pluginID).isEmpty)
        XCTAssertNoThrow(try host.dispatchAction(pluginID: pluginID, actionID: "increment"))
        XCTAssertEqual(try stateCount(host.vault), 2)
    }

    @MainActor
    func testFailedArchivePreservesLiveWasmStateAndBindings() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let host = try PluginHost(vaultRootURL: root.appendingPathComponent("source"))
        let id = OfficialCatalog.clipboardID
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let wasm = packageRoot.appendingPathComponent("rust/target/wasm32-unknown-unknown/release/modiv_clipboard.wasm")
        _ = try host.installBundledPlugin(pluginID: id, wasmURL: wasm)
        _ = try host.deliverClipboardEvent(text: "synthetic-alpha", sourceApp: "fixture")
        let data = try host.vault.ensurePluginVault(pluginID: id).data
        try FileManager.default.createSymbolicLink(at: data.appendingPathComponent("fixture-link"),
                                                   withDestinationURL: data.appendingPathComponent("state.json"))
        XCTAssertThrowsError(try host.purgePlugin(pluginID: id, backupBeforeDelete: true,
                                                  backupDestinationDir: root, backupRecoverySecret: recoverySecret)) {
            XCTAssertTrue($0.localizedDescription.contains("symbolic"))
        }
        XCTAssertEqual(host.multiplexer.routeHotkey("cmd+shift+v")?.pluginID, id)
        let result = try host.deliverClipboardEvent(text: "synthetic-beta", sourceApp: "fixture")
        let tree = String(decoding: try JSONEncoder().encode(result.tree), as: UTF8.self)
        XCTAssertTrue(tree.contains("synthetic-alpha"))
        XCTAssertTrue(tree.contains("synthetic-beta"))
    }

    @MainActor
    func testClipboardHotkeyIsRestoredAfterPauseAndResume() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let host = try PluginHost(vaultRootURL: root.appendingPathComponent("source"))
        let id = FlagshipCatalog.clipboardID
        _ = try host.installFlagship(manifest: FlagshipCatalog.clipboardManifest, recordDownload: false)
        XCTAssertEqual(host.multiplexer.routeHotkey("cmd+shift+v")?.pluginID, id)
        host.toggleRestrictedMode(pluginID: id)
        XCTAssertNil(host.multiplexer.routeHotkey("cmd+shift+v"))
        host.toggleRestrictedMode(pluginID: id)
        XCTAssertEqual(host.installedPlugins[id]?.state, .active)
        XCTAssertEqual(host.multiplexer.routeHotkey("cmd+shift+v")?.pluginID, id)
    }

    @MainActor
    func testCredentialCleanupMustFinishBeforeReinstallAndNewCredentialsSurviveRestart() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let vaultRoot = root.appendingPathComponent("source")
        let keys = HostRecoveryFixtureKeychain()
        let host = try PluginHost(vaultRootURL: vaultRoot, keychain: keys)
        _ = try host.installPackage(package(), recordDownload: false)
        try keys.setSecret(Data([1]), pluginID: pluginID, key: "credential")
        keys.failDeletion = true

        XCTAssertThrowsError(try host.purgePlugin(pluginID: pluginID)) { error in
            guard case PurgeFailure.cleanupPending = error else {
                return XCTFail("Expected committed removal with credential cleanup pending, got \(error)")
            }
        }
        XCTAssertNotEqual(host.installedPlugins[pluginID]?.state, .active)
        XCTAssertThrowsError(try host.dispatchAction(pluginID: pluginID, actionID: "increment"))
        XCTAssertThrowsError(try host.installPackage(package("2.0.0"), recordDownload: false))

        keys.failDeletion = false
        try host.purgeEngine.recoverPendingRemovals()
        _ = try host.installPackage(package("2.0.0"), recordDownload: false)
        try keys.setSecret(Data([2]), pluginID: pluginID, key: "credential")
        let restarted = try PluginHost(vaultRootURL: vaultRoot, keychain: keys, autoRestore: true)
        XCTAssertEqual(restarted.installedPlugins[pluginID]?.manifest.version, "2.0.0")
        XCTAssertEqual(try keys.getSecret(pluginID: pluginID, key: "credential"), Data([2]))
    }

    @MainActor
    func testFailedImmediateWritePreservesEarlierPendingActionAndRetryRunsOnce() throws {
        guard geteuid() != 0 else { throw XCTSkip("POSIX permissions require a non-root account") }
        let fm = FileManager.default
        let root = try fixtureRoot()
        defer { try? fm.removeItem(at: root) }
        let host = try PluginHost(vaultRootURL: root)
        _ = try host.installPackage(package(), recordDownload: false)
        _ = try host.dispatchAction(pluginID: pluginID, actionID: "tick")
        let priorTree = try XCTUnwrap(host.activeTrees[pluginID])
        let data = try host.vault.ensurePluginVault(pluginID: pluginID).data
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: data.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: data.path) }
        XCTAssertThrowsError(try host.dispatchAction(pluginID: pluginID, actionID: "increment"))
        XCTAssertEqual(host.activeTrees[pluginID], priorTree)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: data.path)
        host.flushPendingStateWrites()
        XCTAssertEqual(try stateCount(host.vault), 1, "Only the accepted tick should be pending")
        _ = try host.dispatchAction(pluginID: pluginID, actionID: "increment")
        XCTAssertEqual(try stateCount(host.vault), 2, "Retry should apply the increment once")
    }

    @MainActor
    func testLegacyCleanupCollisionKeepsOtherModulesUsableAndReplacementProtected() throws {
        let fm = FileManager.default
        let root = try fixtureRoot()
        defer { try? fm.removeItem(at: root) }
        let keys = HostRecoveryFixtureKeychain()
        let host = try PluginHost(vaultRootURL: root, keychain: keys)
        _ = try host.installPackage(package("2.0.0"), recordDownload: false)
        let other = try XCTUnwrap(FlagshipCatalog.all.first { $0.id != FlagshipCatalog.clipboardID })
        _ = try host.installFlagship(manifest: other, recordDownload: false)
        try keys.setSecret(Data([2]), pluginID: pluginID, key: "credential")

        // An older build allowed a reinstall with its previous cleanup still pending.
        let tx = root.appendingPathComponent("PurgeTransactions/fixture")
        try fm.createDirectory(at: tx, withIntermediateDirectories: true)
        let journal: [String: Any] = ["pluginID": pluginID, "committed": true,
                                      "kv": [String: String](), "moduleNames": [String]()]
        try JSONSerialization.data(withJSONObject: journal).write(to: tx.appendingPathComponent("journal.json"))

        let restarted = try PluginHost(vaultRootURL: root, keychain: keys, autoRestore: true)
        XCTAssertEqual(restarted.removalConflicts, [pluginID])
        let daemon = try XCTUnwrap(ProcessLease(root.appendingPathComponent("core_daemon.lock")))
        try withExtendedLifetime(daemon) {
            let whileLocked = try PluginHost(vaultRootURL: root, keychain: keys)
            XCTAssertEqual(whileLocked.removalConflicts, [pluginID])
            XCTAssertThrowsError(try whileLocked.purgeEngine.recoverPendingRemovals())
        }
        XCTAssertEqual(restarted.installedPlugins[other.id]?.state, .active)
        XCTAssertNil(restarted.installedPlugins[pluginID])
        XCTAssertThrowsError(try restarted.installPackage(package("3.0.0"), recordDownload: false))
        XCTAssertTrue(fm.fileExists(atPath: tx.appendingPathComponent("journal.json").path))
        XCTAssertEqual(try keys.getSecret(pluginID: pluginID, key: "credential"), Data([2]))
    }
}
