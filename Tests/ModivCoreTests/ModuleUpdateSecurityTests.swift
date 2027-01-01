import XCTest
@testable import ModivCore

final class ModuleUpdateSecurityTests: XCTestCase {
    private func manifest(
        id: String = "test.module", version: String = "1.0.0", author: String = "Author",
        key: String = "", runtime: RuntimeKind = .script,
        capabilities: [Capability] = [], network: NetworkPolicy = .offline
    ) -> ModivManifest {
        ModivManifest(id: id, name: "Test", subtitle: "Test", version: version, author: author,
                      runtimeKind: runtime, publicKeyHex: key, iconSymbol: "circle", phase: .p0,
                      capabilities: capabilities, networkPolicy: network, surfaces: [.commandBar],
                      scorecard: .unknown(), replacesApps: [])
    }

    func testUpdatesRejectDowngradeChangedIdentityAndAdditionalGrants() throws {
        let installed = manifest()
        XCTAssertNoThrow(try PluginHost.validateModuleUpdate(existing: installed, candidate: manifest()))
        XCTAssertNoThrow(try PluginHost.validateModuleUpdate(existing: installed, candidate: manifest(version: "1.1.0")))
        for candidate in [
            manifest(version: "0.9.0"), manifest(id: "test.other"), manifest(author: "Other"),
            manifest(key: "different"), manifest(runtime: .wasm), manifest(capabilities: [.clipboardRead]),
            manifest(network: NetworkPolicy(allowOutbound: true, allowedDomains: ["example.com"]))
        ] {
            XCTAssertThrowsError(try PluginHost.validateModuleUpdate(existing: installed, candidate: candidate))
        }
    }
}
