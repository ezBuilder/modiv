import XCTest
@testable import ModivCore
@testable import ModivBrokers

final class ConsentAndSpeechPolicyTests: XCTestCase {
    func testSpeechRequiresEveryLocalPrecondition() {
        XCTAssertTrue(VoiceRecognitionPolicy.allowsRecognition(isAuthorized: true, isAvailable: true, supportsOnDevice: true))
        XCTAssertFalse(VoiceRecognitionPolicy.allowsRecognition(isAuthorized: false, isAvailable: true, supportsOnDevice: true))
        XCTAssertFalse(VoiceRecognitionPolicy.allowsRecognition(isAuthorized: true, isAvailable: false, supportsOnDevice: true))
        XCTAssertFalse(VoiceRecognitionPolicy.allowsRecognition(isAuthorized: true, isAvailable: true, supportsOnDevice: false))
    }

    @MainActor
    func testAutomaticModuleUpdatesRequireNewExplicitConsentAndPersistRevocation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let initial = try PluginHost(vaultRootURL: root, keychain: InMemoryKeychainVault(), autoRestore: false)
        XCTAssertFalse(initial.autoUpdateEnabled)
        // An old default-true preference is not evidence of consent.
        try initial.vault.setKV(pluginID: "modiv.host", key: "host.auto_update", value: "true")
        let upgraded = try PluginHost(vaultRootURL: root, keychain: InMemoryKeychainVault(), autoRestore: false)
        XCTAssertFalse(upgraded.autoUpdateEnabled)
        upgraded.setAutoUpdateEnabled(true)
        let enabled = try PluginHost(vaultRootURL: root, keychain: InMemoryKeychainVault(), autoRestore: false)
        XCTAssertTrue(enabled.autoUpdateEnabled)
        enabled.setAutoUpdateEnabled(false)
        let revoked = try PluginHost(vaultRootURL: root, keychain: InMemoryKeychainVault(), autoRestore: false)
        XCTAssertFalse(revoked.autoUpdateEnabled)
    }
}
