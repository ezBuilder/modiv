import Foundation
import XCTest
@testable import ModivCore

final class PausedNativeRestoreTests: XCTestCase {
    @MainActor
    private func checkRestore(savedState: String?, expectActive: Bool) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("modiv-paused-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let id = FlagshipCatalog.clipboardID
        let seed = try VaultStorage(rootURL: root)
        for manifest in FlagshipCatalog.all {
            let directory = try seed.moduleDirectory(pluginID: manifest.id, sha256: String(repeating: "a", count: 64))
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(manifest).write(to: directory.appendingPathComponent("modiv.manifest.json"))
            if let savedState { try seed.setKV(pluginID: manifest.id, key: "state", value: savedState) }
        }

        let host = try PluginHost(vaultRootURL: root)
        var activated: [String] = []
        host.onFlagshipLifecycle = { pluginID, event in
            if event == .activate { activated.append(pluginID) }
        }
        host.vault.onDidWriteKV = { pluginID, key in
            if key == "state" { XCTFail("Restore overwrote the saved state of \(pluginID)") }
        }

        for _ in 0..<2 {
            host.restoreOrBootstrap()
            XCTAssertEqual(activated.sorted(), expectActive ? FlagshipCatalog.ids.sorted() : [])
            for module in FlagshipCatalog.ids {
                XCTAssertEqual(host.installedPlugins[module]?.state, expectActive ? .active : .restricted, module)
            }
            XCTAssertEqual(host.multiplexer.activeBindingCount(for: id), expectActive ? 1 : 0)
        }
    }

    @MainActor func testPausedBuiltInsNeverActivateOnColdOrRepeatedRestore() throws {
        try checkRestore(savedState: PluginState.restricted.rawValue, expectActive: false)
    }

    @MainActor func testActiveBuiltInsActivateOnce() throws {
        try checkRestore(savedState: PluginState.active.rawValue, expectActive: true)
    }

    @MainActor func testMissingAndMalformedStatesStayRestricted() throws {
        try checkRestore(savedState: nil, expectActive: false)
        try checkRestore(savedState: "corrupt", expectActive: false)
    }

    @MainActor func testDaemonReconcilesTargetedAndFullReloadsAgainstTheVault() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let ui = try PluginHost(vaultRootURL: root)
        let daemon = try PluginHost(vaultRootURL: root)
        let id = FlagshipCatalog.clipboardID
        var events: [FlagshipLifecycleEvent] = []
        daemon.onFlagshipLifecycle = { pluginID, event in
            if pluginID == id { events.append(event) }
        }

        _ = try ui.installFlagship(manifest: FlagshipCatalog.clipboardManifest)
        ui.toggleRestrictedMode(pluginID: id)
        daemon.reloadInstalledStatesFromVault()
        XCTAssertEqual(daemon.installedPlugins[id]?.state, .restricted)
        XCTAssertTrue(events.isEmpty)
        XCTAssertNil(daemon.multiplexer.routeHotkey("cmd+shift+v"))

        ui.toggleRestrictedMode(pluginID: id)
        daemon.reloadInstalledStatesFromVault()
        daemon.reloadInstalledStatesFromVault()
        XCTAssertEqual(events, [.activate])
        XCTAssertEqual(daemon.multiplexer.routeHotkey("cmd+shift+v")?.pluginID, id)

        // An active studio still receives preference changes through its activation callback.
        try ui.vault.setKV(pluginID: id, key: "pure_paste", value: "false")
        daemon.reloadInstalledStatesFromVault(refreshing: id)
        XCTAssertEqual(events, [.activate, .activate])
        events.removeAll()

        ui.toggleRestrictedMode(pluginID: id)
        daemon.reloadInstalledStatesFromVault(refreshing: id)
        daemon.reloadInstalledStatesFromVault(refreshing: id)
        daemon.reloadInstalledStatesFromVault()
        XCTAssertEqual(events, [.suspend])
        XCTAssertEqual(daemon.installedPlugins[id]?.state, .restricted)
        XCTAssertNil(daemon.multiplexer.routeHotkey("cmd+shift+v"))

        ui.toggleRestrictedMode(pluginID: id)
        daemon.reloadInstalledStatesFromVault(refreshing: id)
        XCTAssertEqual(events, [.suspend, .activate])
        XCTAssertEqual(daemon.multiplexer.activeBindingCount(for: id), 1)

        ui.toggleRestrictedMode(pluginID: id)
        daemon.reloadInstalledStatesFromVault()
        XCTAssertEqual(events, [.suspend, .activate, .suspend])
        XCTAssertNil(daemon.multiplexer.routeHotkey("cmd+shift+v"))
    }
}
