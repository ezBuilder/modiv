import XCTest
@testable import ModivCore

final class ScriptBrokerAuthorizationTests: XCTestCase {
    private func manifest(_ capabilities: [Capability]) -> ModivManifest {
        ModivManifest(
            id: "modiv.custom.authorization-test", name: "Test", subtitle: "", version: "1.0.0",
            author: "Tests", category: "Test", runtimeKind: .script, iconSymbol: "square", phase: .p0,
            bundledInstallable: true, capabilities: capabilities, networkPolicy: .offline,
            surfaces: [.commandBar],
            scorecard: SafetyScorecard(grade: "unknown", offlineOnly: false, zeroResidueVerified: false,
                                       reproducibleBuild: false, memoryBudgetMB: 8, summary: ""),
            replacesApps: []
        )
    }

    func testDeniedScriptDoesNotReachNativeDispatcher() throws {
        var calls = [String]()
        let sandbox = ScriptSandbox(brokerDispatch: { command, _ in
            calls.append(command)
            return ["ok": true]
        })
        let denied = "function initialState() { return modivBroker('devports.kill_own', {pid: 1}); }"
        let deniedResult = try sandbox.initialState(script: denied, manifest: manifest([.processPortInspect]))
        XCTAssertTrue(deniedResult.contains("broker_capability_denied"))
        XCTAssertTrue(calls.isEmpty)
        let allowed = "function initialState() { return modivBroker('devports.list', {}); }"
        _ = try sandbox.initialState(script: allowed, manifest: manifest([.processPortInspect]))
        XCTAssertEqual(calls, ["devports.list"])
    }

    func testClipboardReadDoesNotAuthorizeWriting() {
        let effect = ScriptEffect(kind: "copy_clipboard", text: "synthetic")
        XCTAssertThrowsError(try ScriptSandbox.validateEffect(effect, manifest: manifest([.clipboardRead])))
        XCTAssertNoThrow(try ScriptSandbox.validateEffect(effect, manifest: manifest([.clipboardReadWrite])))
    }

    func testOperationsRequireTheirOwnCapabilities() {
        XCTAssertTrue(ScriptSandbox.isBrokerCommandAllowed("devports.list", manifest: manifest([.processPortInspect])))
        XCTAssertFalse(ScriptSandbox.isBrokerCommandAllowed("devports.kill_own", manifest: manifest([.processPortInspect])))
        XCTAssertTrue(ScriptSandbox.isBrokerCommandAllowed("devports.kill_own", manifest: manifest([.processSignalOwn])))
        XCTAssertFalse(ScriptSandbox.isBrokerCommandAllowed("capture.ocr_clipboard", manifest: manifest([.screenCapture])))
        XCTAssertFalse(ScriptSandbox.isBrokerCommandAllowed("capture.ocr_clipboard", manifest: manifest([.visionOCR])))
        XCTAssertTrue(ScriptSandbox.isBrokerCommandAllowed("capture.ocr_clipboard", manifest: manifest([.visionOCR, .clipboardReadWrite])))
        XCTAssertFalse(ScriptSandbox.isBrokerCommandAllowed("cleaner.trash_paths", manifest: manifest([.fsLibraryAudit])))
        XCTAssertFalse(ScriptSandbox.isBrokerCommandAllowed("audio.unknown", manifest: manifest([.audioDevice])))
    }
}
