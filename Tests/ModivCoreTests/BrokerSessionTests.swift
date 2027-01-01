import XCTest
@testable import ModivCore
@testable import ModivBrokers

final class BrokerSessionTests: XCTestCase {
    func testEveryNativeModuleHasAnAllowlistedOperationAndRejectsAnUnapprovedOne() throws {
        XCTAssertEqual(FlagshipCatalog.all.count, 26)
        let sessions = BrokerSessions()
        for manifest in FlagshipCatalog.all {
            let operations = ScriptSandbox.allowedBrokerCommands(for: manifest)
            let allowed = try XCTUnwrap(operations.sorted().first, manifest.id)
            let token = try XCTUnwrap(sessions.register(moduleID: manifest.id, runtime: manifest.runtimeKind.rawValue, allowedCommands: [allowed]))
            var invocations = 0
            let permitted = sessions.perform(moduleID: manifest.id, sessionID: token, command: allowed, arguments: [:]) {
                invocations += 1
                return ["ok": true]
            }
            XCTAssertEqual(permitted["ok"] as? Bool, true, manifest.id)
            let denied = sessions.perform(moduleID: manifest.id, sessionID: token, command: "unapproved.operation", arguments: [:]) {
                invocations += 1
                return ["ok": true]
            }
            XCTAssertEqual(denied["ok"] as? Bool, false, manifest.id)
            XCTAssertEqual(invocations, 1, manifest.id)
            sessions.revoke(moduleID: manifest.id)
        }
    }

    func testRevocationReissueIdentityAndArgumentBounds() throws {
        var revocations = [UUID]()
        let sessions = BrokerSessions(onRevoke: { revocations.append($0) })
        let first = try XCTUnwrap(sessions.register(moduleID: "modiv.fixture", runtime: "script", allowedCommands: ["audio.snapshot"]))
        var invocations = 0
        func run(_ id: String, _ token: UUID, _ args: [String: String] = [:]) -> Bool {
            sessions.perform(moduleID: id, sessionID: token, command: "audio.snapshot", arguments: args) {
                invocations += 1
                return ["ok": true]
            }["ok"] as? Bool ?? false
        }
        XCTAssertFalse(run("modiv.other", first))
        XCTAssertFalse(run("modiv.fixture", first, ["x": String(repeating: "a", count: 16_385)]))
        XCTAssertTrue(run("modiv.fixture", first))
        let duplicate = try XCTUnwrap(sessions.register(moduleID: "modiv.fixture", runtime: "script", allowedCommands: ["audio.snapshot"]))
        XCTAssertEqual(duplicate, first)
        let second = try XCTUnwrap(sessions.register(moduleID: "modiv.fixture", runtime: "script", allowedCommands: ["audio.snapshot", "audio.set_volume"]))
        XCTAssertFalse(run("modiv.fixture", first))
        XCTAssertTrue(run("modiv.fixture", second))
        sessions.revoke(moduleID: "modiv.fixture")
        XCTAssertFalse(run("modiv.fixture", second))
        XCTAssertEqual(invocations, 2)
        XCTAssertEqual(revocations, [first, second])
    }

    func testScriptHostEffectRequiresGrantAndStopsAfterRevocation() throws {
        let hub = NativeBrokerHub()
        let id = "modiv.fixture.script"
        _ = try XCTUnwrap(hub.registerSession(moduleID: id, runtime: "script", allowedCommands: []))
        var calls = 0
        XCTAssertFalse(hub.performHostEffect(moduleID: id, command: "effect.copy_clipboard") { calls += 1 })
        _ = try XCTUnwrap(hub.registerSession(moduleID: id, runtime: "script", allowedCommands: ["effect.copy_clipboard"]))
        XCTAssertTrue(hub.performHostEffect(moduleID: id, command: "effect.copy_clipboard") { calls += 1 })
        hub.revokeSession(moduleID: id)
        XCTAssertFalse(hub.performHostEffect(moduleID: id, command: "effect.copy_clipboard") { calls += 1 })
        XCTAssertEqual(calls, 1)
    }

    func testExplicitGrantsPersistAndMalformedRecordsDeny() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("modiv-broker-grants-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let module = "modiv.fixture"
        do {
            let vault = try VaultStorage(rootURL: root)
            let store = BrokerGrantStore(vault: vault)
            XCTAssertTrue(store.grants(moduleID: module).isEmpty)
            try store.save(moduleID: module, operations: ["audio.snapshot"], available: ["audio.snapshot"])
            XCTAssertThrowsError(try store.save(moduleID: module, operations: ["audio.set_input"], available: ["audio.snapshot"]))
        }
        do {
            let vault = try VaultStorage(rootURL: root)
            let store = BrokerGrantStore(vault: vault)
            XCTAssertEqual(store.grants(moduleID: module), ["audio.snapshot"])
            try vault.setKV(pluginID: module, key: "broker.grants.v1", value: "invalid")
            XCTAssertTrue(store.grants(moduleID: module).isEmpty)
        }
    }

    func testScriptAndWasmCannotUseNativeOnlyOperations() throws {
        let sessions = BrokerSessions()
        for runtime in ["script", "wasm"] {
            let module = "modiv.fixture.\(runtime)"
            let token = try XCTUnwrap(sessions.register(moduleID: module, runtime: runtime, allowedCommands: []))
            var invoked = false
            for operation in ["audio.snapshot", "cleaner.trash_caches", "netguard.connections"] {
                let result = sessions.perform(moduleID: module, sessionID: token, command: operation, arguments: [:]) {
                    invoked = true
                    return ["ok": true]
                }
                XCTAssertEqual(result["ok"] as? Bool, false)
            }
            XCTAssertFalse(invoked)
        }
    }
}
