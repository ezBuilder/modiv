import XCTest
@testable import ModivCore

final class PausedScriptRestoreTests: XCTestCase {
    @MainActor
    func testPausedScriptIsRegisteredWithoutExecutingIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = try VaultStorage(rootURL: root)
        let id = "test.paused-script"
        let manifest = ModivManifest(id: id, name: "Paused", subtitle: "Fixture", version: "1.0.0",
                                     runtimeKind: .script, iconSymbol: "star", phase: .p0,
                                     capabilities: [], surfaces: [.commandBar],
                                     scorecard: SafetyScorecard(grade: "", offlineOnly: false,
                                         zeroResidueVerified: false, reproducibleBuild: false,
                                         memoryBudgetMB: 0, summary: ""), replacesApps: [])
        let source = "function initialState() { throw new Error('must not execute'); } function render() { throw new Error('must not execute'); }"
        let sha = MarketplaceClient.sha256Hex(of: Data(source.utf8))
        let dir = try vault.moduleDirectory(pluginID: id, sha256: sha)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(manifest).write(to: dir.appendingPathComponent("modiv.manifest.json"))
        try Data(source.utf8).write(to: dir.appendingPathComponent("plugin.js"))
        try vault.setKV(pluginID: id, key: "state", value: PluginState.restricted.rawValue)
        let host = try PluginHost(vaultRootURL: root, keychain: InMemoryKeychainVault())
        host.restoreOrBootstrap()
        XCTAssertEqual(host.installedPlugins[id]?.state, .restricted)
        XCTAssertNil(host.activeTrees[id])
        host.toggleRestrictedMode(pluginID: id)
        XCTAssertEqual(host.installedPlugins[id]?.state, .restricted)
        XCTAssertNotNil(host.lastError)
    }
}
