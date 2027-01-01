import Foundation
import XCTest
@testable import ModivCore

final class RuntimeReloadRegressionTests: XCTestCase {
    private func manifest(_ id: String, _ version: String, _ runtime: RuntimeKind) -> ModivManifest {
        ModivManifest(id: id, name: "Fixture", subtitle: "Runtime reload", version: version, author: "Test",
                      runtimeKind: runtime, iconSymbol: "circle", phase: .p0,
                      capabilities: runtime == .wasm ? [.clipboardReadWrite, .hotkeyGlobal] : [],
                      networkPolicy: .offline, surfaces: [.commandBar], scorecard: .unknown(), replacesApps: [])
    }

    private func script(_ id: String, _ version: String) -> ModivPackage {
        let source = """
        function initialState() { return { count: 0 }; }
        function handleAction(state, actionId, payload) { return { state: state, effects: [] }; }
        function render(state, surface) {
          return { version: 1, surface: surface,
            root: { id: 'root', type: 'stack', axis: 'vertical', children: [
              { id: 'label', type: 'text', content: 'version-\(version)' }
            ] } };
        }
        """
        return ModivPackage(manifest: manifest(id, version, .script), scriptSource: source,
                            sha256Hex: MarketplaceClient.sha256Hex(of: Data(source.utf8)))
    }

    @MainActor
    func testScriptReloadsPausedUpdatesAndResumes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = try PluginHost(vaultRootURL: root, keychain: InMemoryKeychainVault())
        _ = try writer.installPackage(script("test.counter", "1.0.0"), recordDownload: false)
        let reader = try PluginHost(vaultRootURL: root, keychain: InMemoryKeychainVault())
        reader.reloadInstalledStatesFromVault()
        XCTAssertEqual(reader.installedPlugins["test.counter"]?.state, .active)
        XCTAssertNotNil(reader.activeTrees["test.counter"])
        writer.toggleRestrictedMode(pluginID: "test.counter")
        reader.reloadInstalledStatesFromVault()
        XCTAssertEqual(reader.installedPlugins["test.counter"]?.state, .restricted)
        XCTAssertNil(reader.activeTrees["test.counter"])
        _ = try writer.installPackage(script("test.counter", "2.0.0"), recordDownload: false)
        reader.reloadInstalledStatesFromVault()
        XCTAssertEqual(reader.installedPlugins["test.counter"]?.manifest.version, "2.0.0")
        XCTAssertEqual(reader.installedPlugins["test.counter"]?.state, .restricted)
        XCTAssertNil(reader.activeTrees["test.counter"])
        writer.toggleRestrictedMode(pluginID: "test.counter")
        reader.reloadInstalledStatesFromVault()
        XCTAssertEqual(reader.installedPlugins["test.counter"]?.state, .active)
        XCTAssertNotNil(reader.activeTrees["test.counter"])
    }

    @MainActor
    func testWasmReloadsPausedAndActiveWithoutChangingState() throws {
        let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = packageRoot.appendingPathComponent("Resources/BundledPlugins/modiv.clipboard/modiv_clipboard.wasm")
        let wasm = try Data(contentsOf: url)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func package(_ version: String) -> ModivPackage {
            ModivPackage(manifest: manifest("test.wasm", version, .wasm), wasmBase64: wasm.base64EncodedString(),
                         sha256Hex: MarketplaceClient.sha256Hex(of: wasm))
        }
        let writer = try PluginHost(vaultRootURL: root, keychain: InMemoryKeychainVault())
        _ = try writer.installPackage(package("1.0.0"), recordDownload: false)
        let reader = try PluginHost(vaultRootURL: root, keychain: InMemoryKeychainVault())
        reader.reloadInstalledStatesFromVault()
        XCTAssertEqual(reader.installedPlugins["test.wasm"]?.state, .active)
        XCTAssertNotNil(reader.activeTrees["test.wasm"])
        writer.toggleRestrictedMode(pluginID: "test.wasm")
        reader.reloadInstalledStatesFromVault()
        XCTAssertEqual(reader.installedPlugins["test.wasm"]?.state, .restricted)
        XCTAssertNil(reader.activeTrees["test.wasm"])
        _ = try writer.installPackage(package("2.0.0"), recordDownload: false)
        reader.reloadInstalledStatesFromVault()
        XCTAssertEqual(reader.installedPlugins["test.wasm"]?.manifest.version, "2.0.0")
        XCTAssertEqual(reader.installedPlugins["test.wasm"]?.state, .restricted)
        XCTAssertNil(reader.activeTrees["test.wasm"])
        writer.toggleRestrictedMode(pluginID: "test.wasm")
        reader.reloadInstalledStatesFromVault()
        XCTAssertEqual(reader.installedPlugins["test.wasm"]?.state, .active)
        XCTAssertNotNil(reader.activeTrees["test.wasm"])
    }
}
