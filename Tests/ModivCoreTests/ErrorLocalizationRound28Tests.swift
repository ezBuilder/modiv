import XCTest
@testable import ModivCore

final class ErrorLocalizationRound28Tests: XCTestCase {
    private let others = ResolvedLanguage.allCases.filter { $0 != .ko }

    private var everyError: [any Error] {
        [
            VaultError.symlinkEscapeBlocked("a/b"), VaultError.pathEscapeBlocked("a/b"), VaultError.invalidPluginID("x.y"),
            VaultError.sqliteError("database closed"), VaultError.ioError("disk"),
            WasmBridgeError.runtimeInitFailed, WasmBridgeError.nullResponse,
            WasmBridgeError.runtimeError("trap"), WasmBridgeError.decodingFailed("json"),
            KeychainVaultError.osStatus(-25300),
            JSONPatchError.invalidPath("/a"), JSONPatchError.missingValue("add"),
            JSONPatchError.unsupportedOp("zip"), JSONPatchError.indexOutOfBounds(7),
            SecurityGateError.blocked(["reason"]),
            ScriptSandboxError.securityViolation("reason"), ScriptSandboxError.executionTimeout(500),
            ScriptSandboxError.runtimeException("TypeError"), ScriptSandboxError.invalidReturnFormat("shape"),
            ScriptSandboxError.capabilityDenied("net.https"), ScriptSandboxError.ssrfBlocked("10.0.0.1"),
            ModivSelfUpdateError.invalidArchive("zip"), ModivSelfUpdateError.appNotFoundInArchive,
            ModivSelfUpdateError.codesignVerificationFailed("sig"),
            ModivSelfUpdateError.bundleIDMismatch(expected: "a.b", actual: "c.d"),
            ModivSelfUpdateError.teamIDMismatch(expected: "T1", actual: "T2"),
            ModivSelfUpdateError.downgradeBlocked(current: "2.0", incoming: "1.0"),
            ModivSelfUpdateError.targetNotWritable(URL(fileURLWithPath: "/Applications/Modiv.app")),
            ModivSelfUpdateError.atomicReplacementFailed("copy")
        ]
    }

    private func hasHangul(_ text: String) -> Bool {
        text.range(of: "[가-힣]", options: .regularExpression) != nil
    }

    func testTablesShareKeysAndPlaceholders() {
        let base = L10nErrorTables.table(for: .ko)
        for lang in ResolvedLanguage.allCases {
            let table = L10nErrorTables.table(for: lang)
            XCTAssertEqual(Set(table.keys), Set(base.keys), lang.rawValue)
            for (key, value) in table {
                XCTAssertFalse(value.isEmpty, "\(key) \(lang.rawValue)")
                XCTAssertEqual(
                    value.components(separatedBy: "%@").count,
                    base[key]?.components(separatedBy: "%@").count,
                    "\(key) \(lang.rawValue)"
                )
                XCTAssertEqual(L10n.t(key, lang: lang), value)
            }
        }
    }

    func testEveryErrorCaseReadsInTheAppLanguage() {
        for error in everyError {
            XCTAssertEqual(L10nErrorTables.message(error, lang: .ko), error.localizedDescription)
            for lang in others {
                let text = L10nErrorTables.message(error, lang: lang)
                XCTAssertFalse(hasHangul(text), "\(lang.rawValue): \(text)")
                XCTAssertFalse(text.contains("%@"), "\(lang.rawValue): \(text)")
            }
        }
    }

    func testValuesStayInOrder() throws {
        let error = ModivSelfUpdateError.downgradeBlocked(current: "2.10", incoming: "1.9")
        for lang in others {
            let text = L10nErrorTables.message(error, lang: lang)
            let current = try XCTUnwrap(text.range(of: "2.10"), lang.rawValue)
            let incoming = try XCTUnwrap(text.range(of: "1.9"), lang.rawValue)
            XCTAssertLessThan(current.lowerBound, incoming.lowerBound, lang.rawValue)
        }
    }

    func testUnknownErrorsAreLeftAsTheSystemWroteThem() {
        let error = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "The disk is 100% full / retry"])
        for lang in ResolvedLanguage.allCases {
            XCTAssertEqual(L10nErrorTables.message(error, lang: lang), error.localizedDescription)
        }
    }

    func testRealGateReasonsAreTranslatedWithoutChangingTheVerdict() {
        let scripts = ScriptSandbox.forbiddenPatterns.map(\.label).map { ScriptSandboxError.securityViolation($0) }
        for error in scripts {
            for lang in others {
                let text = L10nErrorTables.message(error, lang: lang)
                XCTAssertFalse(hasHangul(text), "\(lang.rawValue): \(text)")
            }
        }

        let source = "function render(s, sf) { return eval('1'); }\nvar k = 'sk-1234567890abcdefghijklmno';"
        let manifest = ModivManifest(
            id: "modiv.custom.r28", name: "Test", subtitle: "Gate", version: "1.0.0", author: "Tester",
            category: "생산성", runtimeKind: .script, iconSymbol: "bolt", phase: .p0, bundledInstallable: true,
            capabilities: [], networkPolicy: NetworkPolicy(allowOutbound: true, allowedDomains: ["169.254.169.254"]),
            surfaces: [.commandBar],
            scorecard: SafetyScorecard(
                grade: "A+", offlineOnly: false, zeroResidueVerified: true,
                reproducibleBuild: true, memoryBudgetMB: 8, summary: "test"
            ),
            replacesApps: []
        )
        let package = ModivPackage(manifest: manifest, scriptSource: source, sha256Hex: "tampered")
        let report = ModuleSecurityGate.evaluate(package)
        XCTAssertFalse(report.passed)
        XCTAssertGreaterThan(report.blockingReasons.count, 2)
        XCTAssertThrowsError(try ModuleSecurityGate.enforce(package)) { error in
            for lang in others {
                let text = L10nErrorTables.message(error, lang: lang)
                XCTAssertFalse(hasHangul(text), "\(lang.rawValue): \(text)")
                XCTAssertEqual(
                    text.components(separatedBy: " / ").count, report.blockingReasons.count, lang.rawValue
                )
            }
        }
    }
}
