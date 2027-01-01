import CryptoKit
import XCTest
@testable import ModivCore

final class StoreSafetyEvidenceTests: XCTestCase {
    private let build = String(repeating: "a", count: 64)
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testIndependentEvidenceIsBoundToBuildPlatformScopeAndTime() throws {
        let key = Curve25519.Signing.PrivateKey()
        let module = FlagshipCatalog.clipboardManifest
        let payload = StoreSafetyEvidencePayload(moduleID: module.id, moduleVersion: module.version,
            buildSHA256: build, platform: "macOS 14 arm64", scope: StoreSafetyPresentation.networkScope,
            issuedAt: 1_799_999_000, expiresAt: 1_800_001_000, noNetworkRequestsObserved: true)
        let evidence = StoreSafetyEvidence(payload: payload, signature: try key.signature(for: payload.signingData()))
        let trusted = [key.publicKey.rawRepresentation]
        func display(_ hash: String, _ platform: String, _ supplied: StoreSafetyEvidence?, _ keys: [Data], _ date: Date) -> Bool {
            StoreSafetyPresentation(manifest: module, buildSHA256: hash, platform: platform,
                                    evidence: supplied, trustedPublicKeys: keys, now: date).showNetworkObservation
        }
        XCTAssertTrue(display(build, "macOS 14 arm64", evidence, trusted, now))
        XCTAssertFalse(display(build, "macOS 14 arm64", nil, trusted, now))
        XCTAssertFalse(display(build, "macOS 14 arm64", evidence, [], now))
        XCTAssertFalse(display(build, "macOS 14 arm64", evidence, [Curve25519.Signing.PrivateKey().publicKey.rawRepresentation], now))
        XCTAssertFalse(display(String(repeating: "b", count: 64), "macOS 14 arm64", evidence, trusted, now))
        XCTAssertFalse(display(build, "macOS 15 arm64", evidence, trusted, now))
        XCTAssertFalse(display(build, "macOS 14 arm64", evidence, trusted, Date(timeIntervalSince1970: 1_800_001_000)))
        let badSignature = StoreSafetyEvidence(payload: payload, signature: Data(repeating: 0, count: 64))
        XCTAssertFalse(display(build, "macOS 14 arm64", badSignature, trusted, now))
        let wrongScope = StoreSafetyEvidencePayload(moduleID: module.id, moduleVersion: module.version,
            buildSHA256: build, platform: "macOS 14 arm64", scope: "other", issuedAt: 1_799_999_000,
            expiresAt: 1_800_001_000, noNetworkRequestsObserved: true)
        let wrong = StoreSafetyEvidence(payload: wrongScope, signature: try key.signature(for: wrongScope.signingData()))
        XCTAssertFalse(display(build, "macOS 14 arm64", wrong, trusted, now))
        let differentModule = StoreSafetyPresentation(manifest: FlagshipCatalog.all[1], buildSHA256: build,
            platform: "macOS 14 arm64", evidence: evidence, trustedPublicKeys: trusted, now: now)
        XCTAssertFalse(differentModule.showNetworkObservation)
    }

    func testPackageSelfAssessmentCannotProduceBadge() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(FlagshipCatalog.clipboardManifest)) as? [String: Any])
        json["scorecard"] = ["grade": "A+", "offlineOnly": true, "zeroResidueVerified": true,
                             "reproducibleBuild": true, "memoryBudgetMB": 16, "summary": "verified"]
        let claimed = try JSONDecoder().decode(ModivManifest.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(claimed.scorecard.offlineOnly)
        let presentation = StoreSafetyPresentation(manifest: claimed, buildSHA256: build, platform: "macOS",
            evidence: nil, trustedPublicKeys: [], now: now)
        XCTAssertFalse(presentation.showNetworkObservation)
    }

    func testNetworkCapableModuleCannotDisplayOfflineObservation() throws {
        let key = Curve25519.Signing.PrivateKey()
        let original = FlagshipCatalog.clipboardManifest
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        json["capabilities"] = [Capability.netHTTPS.rawValue]
        let networkModule = try JSONDecoder().decode(ModivManifest.self, from: JSONSerialization.data(withJSONObject: json))
        let payload = StoreSafetyEvidencePayload(moduleID: networkModule.id, moduleVersion: networkModule.version,
            buildSHA256: build, platform: "macOS", scope: StoreSafetyPresentation.networkScope,
            issuedAt: 1_799_999_000, expiresAt: 1_800_001_000, noNetworkRequestsObserved: true)
        let evidence = StoreSafetyEvidence(payload: payload, signature: try key.signature(for: payload.signingData()))
        XCTAssertFalse(StoreSafetyPresentation(manifest: networkModule, buildSHA256: build, platform: "macOS",
            evidence: evidence, trustedPublicKeys: [key.publicKey.rawRepresentation], now: now).showNetworkObservation)
    }

    func testEveryBundledModuleHasNoBadgeWithoutIndependentEvidence() {
        for module in FlagshipCatalog.all {
            let presentation = StoreSafetyPresentation(manifest: module, buildSHA256: build, platform: "macOS",
                evidence: nil, trustedPublicKeys: [], now: now)
            XCTAssertFalse(presentation.showNetworkObservation, module.id)
        }
    }

    func testNativeAssessmentDoesNotClaimUnmeasuredChecksPassed() {
        let package = ModivPackage(manifest: FlagshipCatalog.clipboardManifest, sha256Hex: "")
        let report = ModuleSecurityGate.evaluate(package, allowOfficialIDs: true)
        for id in ["code_safety", "secret_hygiene", "network_policy", "capability_boundary", "sandbox_sla", "crypto_sign"] {
            XCTAssertEqual(report.checks.first(where: { $0.id == id })?.status, .warning, id)
        }
        XCTAssertNotEqual(report.grade, "A+")
        XCTAssertNotEqual(report.grade, "A")
    }

    func testEvidenceLabelHasLocalTranslationForEachSupportedLanguage() {
        for key in ["store.evidence_network_observation", "store.safety_offline", "store.safety_https",
                    "store.safety_zero_byte", "store.safety_budget", "monitor.subtitle", "monitor.purge_receipt",
                    "settings.self_uninstall", "settings.self_uninstall_desc", "star.hero_sub"] {
            let english = L10n.t(key, lang: .en)
            XCTAssertNotEqual(english, key)
            for language in ResolvedLanguage.allCases where language != .en {
                let localized = L10n.t(key, lang: language)
                XCTAssertNotEqual(localized, key, "\(language.rawValue) \(key)")
                XCTAssertNotEqual(localized, english, "\(language.rawValue) \(key)")
            }
        }
    }
}
