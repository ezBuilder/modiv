import XCTest
@testable import ModivCore

final class ClipboardRestoreRegressionTests: XCTestCase {
    @MainActor
    func testPausedNativeRestoreNeverActivatesAndReloadIsIdempotent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try PluginHost(vaultRootURL: root, keychain: InMemoryKeychainVault())
        _ = try first.installFlagship(manifest: FlagshipCatalog.clipboardManifest, recordDownload: false)
        first.toggleRestrictedMode(pluginID: FlagshipCatalog.clipboardID)

        let restored = try PluginHost(vaultRootURL: root, keychain: InMemoryKeychainVault())
        var events: [FlagshipLifecycleEvent] = []
        restored.onFlagshipLifecycle = { id, event in
            if id == FlagshipCatalog.clipboardID { events.append(event) }
        }
        restored.restoreOrBootstrap()
        restored.reloadInstalledStatesFromVault()
        restored.reloadInstalledStatesFromVault()
        XCTAssertEqual(restored.installedPlugins[FlagshipCatalog.clipboardID]?.state, .restricted)
        XCTAssertFalse(events.contains(.activate))

        try restored.vault.setKV(pluginID: FlagshipCatalog.clipboardID, key: "state", value: PluginState.active.rawValue)
        restored.reloadInstalledStatesFromVault()
        restored.reloadInstalledStatesFromVault()
        XCTAssertEqual(events.filter { $0 == .activate }.count, 1)
        try restored.vault.setKV(pluginID: FlagshipCatalog.clipboardID, key: "state", value: "invalid")
        restored.reloadInstalledStatesFromVault()
        XCTAssertEqual(restored.installedPlugins[FlagshipCatalog.clipboardID]?.state, .restricted)
        XCTAssertEqual(events.last, .suspend)
    }

    func testClipboardIsNotInstalledDuringFreshBootstrap() {
        XCTAssertFalse(FlagshipCatalog.defaultBootstrapIDs.contains(FlagshipCatalog.clipboardID))
    }
}
