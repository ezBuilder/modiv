import XCTest
@testable import ModivCore

final class EvidencePresentationTests: XCTestCase {
    func testMissingAndIncompleteScorecardsRemainUnknown() throws {
        let source = try JSONEncoder().encode(FlagshipCatalog.clipboardManifest)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: source) as? [String: Any])
        object.removeValue(forKey: "scorecard")
        let missing = try JSONSerialization.data(withJSONObject: object)
        let manifest = try JSONDecoder().decode(ModivManifest.self, from: missing)
        XCTAssertEqual(manifest.scorecard, .unknown())

        object["scorecard"] = ["memoryBudgetMB": 12, "grade": "A+", "offlineOnly": true]
        let incomplete = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(ModivManifest.self, from: incomplete)
        XCTAssertEqual(decoded.scorecard, .unknown(memoryBudgetMB: 12))
    }

    func testBundledCatalogHasNoUnmeasuredVerificationClaims() {
        XCTAssertEqual(FlagshipCatalog.all.count, 26)
        for module in FlagshipCatalog.all {
            XCTAssertEqual(module.scorecard.grade, "unknown", module.id)
            XCTAssertFalse(module.scorecard.offlineOnly, module.id)
            XCTAssertFalse(module.scorecard.zeroResidueVerified, module.id)
            XCTAssertFalse(module.scorecard.reproducibleBuild, module.id)
        }
    }

    func testPurgeReceiptStringsExistForAllLanguages() {
        for language in ResolvedLanguage.allCases {
            for key in ["monitor.purge_remaining", "monitor.purge_incomplete", "monitor.verified_zero"] {
                XCTAssertNotEqual(L10n.t(key, lang: language), key, "\(language.rawValue) \(key)")
            }
        }
    }
    func testSigningFailureDoesNotPassPackageAudit() throws {
        enum SigningFailure: Error { case unavailable }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = try MarketplaceClient(vaultRootURL: root, signer: { _ in throw SigningFailure.unavailable })
        let package = NoCodeModuleCompiler.compile(spec: NoCodeModuleSpec())
        let result = client.auditPackage(package)
        XCTAssertFalse(result.passed)
        XCTAssertEqual(result.error, "Package signing failed")
        XCTAssertEqual(result.scorecard, .unknown())
    }

    func testSuccessfulAuditDoesNotAdoptSelfAssessment() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = try MarketplaceClient(vaultRootURL: root)
        let package = NoCodeModuleCompiler.compile(spec: NoCodeModuleSpec())
        let result = client.auditPackage(package)
        XCTAssertTrue(result.passed, result.error ?? "")
        XCTAssertEqual(result.scorecard.grade, "unknown")
        XCTAssertFalse(result.scorecard.zeroResidueVerified)
        XCTAssertFalse(result.scorecard.reproducibleBuild)
        XCTAssertFalse(result.scorecard.offlineOnly)
    }

}
