import Foundation
import XCTest
@testable import ModivCore

private struct UnavailableCountKeychain: KeychainStoring {
    enum Failure: Error { case unavailable }
    func setSecret(_ value: Data, pluginID: String, key: String) throws {}
    func getSecret(pluginID: String, key: String) throws -> Data? { nil }
    func deleteAllSecrets(for pluginID: String) throws -> Int { 0 }
    func secretCount(for pluginID: String) throws -> Int { throw Failure.unavailable }
}

final class PurgeMeasurementTests: XCTestCase {
    private func fullSteps() -> [PurgeStepReceipt] {
        (1...6).map { PurgeStepReceipt(step: $0, title: "fixture", succeeded: true, detail: "") }
    }

    func testHiddenAndEmptyFilesAndDirectoriesCountAsRemainingItems() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = try VaultStorage(rootURL: root)
        let plugin = "test.measurement"
        let dirs = try vault.ensurePluginVault(pluginID: plugin)
        try Data().write(to: dirs.data.appendingPathComponent(".empty"))
        try FileManager.default.createDirectory(at: dirs.cache.appendingPathComponent(".hidden-dir"), withIntermediateDirectories: false)
        let usage = try vault.usage(for: plugin)
        XCTAssertTrue(usage.measurementComplete)
        XCTAssertEqual(usage.totalBytes, 0)
        XCTAssertEqual(usage.remainingItemCount, 5) // vault root, data, cache, file and directory
        let receipt = PurgeAuditReport(pluginID: plugin, steps: fullSteps(), remainingModuleBytes: 0,
            remainingVaultBytes: 0, remainingKVRows: 0, remainingKeychainSecrets: 0, backupArchivePath: nil,
            remainingItemCount: usage.remainingItemCount, measurementComplete: usage.measurementComplete)
        XCTAssertFalse(receipt.isZeroResidueVerified)
    }

    func testMissingEnumerationAndLegacyReceiptsRemainUnverified() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = try VaultStorage(rootURL: root)
        try FileManager.default.removeItem(at: vault.modulesRootURL)
        let usage = try vault.usage(for: "test.measurement")
        XCTAssertFalse(usage.measurementComplete)
        XCTAssertNil(usage.remainingItemCount)
        let legacy = PurgeAuditReport(pluginID: "test.measurement", steps: fullSteps(), remainingModuleBytes: 0,
            remainingVaultBytes: 0, remainingKVRows: 0, remainingKeychainSecrets: 0, backupArchivePath: nil)
        XCTAssertFalse(legacy.isZeroResidueVerified)
        for language in ResolvedLanguage.allCases {
            XCTAssertEqual(legacy.localizedRemainder(lang: language), L10n.t("monitor.purge_unknown", lang: language))
            XCTAssertNotEqual(legacy.localizedRemainder(lang: language), "monitor.purge_unknown")
        }
        let empty = PurgeAuditReport(pluginID: "test.measurement", steps: [], remainingModuleBytes: 0,
            remainingVaultBytes: 0, remainingKVRows: 0, remainingKeychainSecrets: 0, backupArchivePath: nil,
            remainingItemCount: 0, measurementComplete: true)
        XCTAssertFalse(empty.isZeroResidueVerified)
    }

    func testUnavailableCredentialMeasurementReturnsIncompleteReceipt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = try VaultStorage(rootURL: root)
        _ = try vault.ensurePluginVault(pluginID: "test.measurement")
        let engine = PurgeEngine(vault: vault, keychain: UnavailableCountKeychain())
        let receipt = try engine.purge(pluginID: "test.measurement", backupBeforeDelete: false,
                                       terminateWorker: {}, unbindMultiplexer: {})
        XCTAssertEqual(receipt.measurementComplete, false)
        XCTAssertFalse(receipt.isZeroResidueVerified)
        XCTAssertFalse(try XCTUnwrap(receipt.steps.last).succeeded)
        let description = receipt.localizedRemainder(lang: .en)
        XCTAssertTrue(description.contains(L10n.t("monitor.purge_unknown", lang: .en)))
        XCTAssertTrue(description.contains(L10n.tf("monitor.purge_items", lang: .en, 0)))
        XCTAssertTrue(description.contains(L10n.tf("monitor.purge_known_bytes", lang: .en, UInt64(0))))
        XCTAssertFalse(description.contains(L10n.tf("monitor.purge_known_credentials", lang: .en, 0)))
    }
    func testIncompleteReceiptStillShowsKnownResidualCountsInEveryLanguage() {
        let receipt = PurgeAuditReport(pluginID: "test.measurement", steps: fullSteps(), remainingModuleBytes: 0,
            remainingVaultBytes: 0, remainingKVRows: 3, remainingKeychainSecrets: 5, backupArchivePath: nil,
            remainingItemCount: nil, measurementComplete: false)
        for language in ResolvedLanguage.allCases {
            let text = receipt.localizedRemainder(lang: language)
            XCTAssertTrue(text.contains(L10n.t("monitor.purge_unknown", lang: language)))
            XCTAssertTrue(text.contains(L10n.tf("monitor.purge_known_settings", lang: language, 3)))
            XCTAssertTrue(text.contains(L10n.tf("monitor.purge_known_credentials", lang: language, 5)))
        }
    }

}
