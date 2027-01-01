import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class ReceiptLocalizationRound32Tests: XCTestCase {
    private let others = ResolvedLanguage.allCases.filter { $0 != .ko }

    private func hasHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }
    }

    func testEveryPurgeReceiptLineIsReadInTheAppLanguage() throws {
        let source = try String(contentsOf: sourceURL("Sources/ModivCore/PurgeEngine.swift"), encoding: .utf8)
        XCTAssertEqual(source.components(separatedBy: "PurgeStepReceipt(").count - 1, 6)

        // Same wording the engine writes, with real values in the places it fills.
        let lines = source.components(separatedBy: "\n").filter { $0.contains("title: \"") || $0.contains("detail: ") || $0.contains("? \"") || $0.contains(": \"잔여") }
        let texts = lines.flatMap(literals).filter(hasHangul).map(fillInterpolations)
        XCTAssertEqual(texts.count, 14)
        for text in texts {
            for lang in others {
                let shown = L10nErrorTables.localize(text, lang: lang)
                XCTAssertFalse(hasHangul(shown), "\(lang.rawValue): \(shown)")
                XCTAssertFalse(shown.contains("%@"), shown)
                XCTAssertEqual(numbers(in: shown), numbers(in: text), "\(lang.rawValue): \(shown)")
            }
            XCTAssertEqual(L10nErrorTables.localize(text, lang: .ko), text)
        }
    }

    func testRemovalSummaryUsesAllMeasuredCounts() {
        func receipt(_ module: UInt64, _ vault: UInt64, _ settings: Int, _ credentials: Int) -> PurgeAuditReport {
            PurgeAuditReport(
                pluginID: "fixture.module", steps: [], remainingModuleBytes: module, remainingVaultBytes: vault,
                remainingKVRows: settings, remainingKeychainSecrets: credentials, backupArchivePath: nil
            )
        }
        for lang in ResolvedLanguage.allCases {
            let clean = L10n.t("monitor.verified_zero", lang: lang)
            XCTAssertEqual(receipt(0, 0, 0, 0).removalSummary(lang: lang), clean)
            for report in [receipt(3, 4, 0, 0), receipt(0, 0, 1, 0), receipt(0, 0, 0, 2)] {
                XCTAssertNotEqual(report.removalSummary(lang: lang), clean)
            }
            let summary = receipt(10, 11, 32, 43).removalSummary(lang: lang)
            XCTAssertEqual(numbers(in: summary), ["21", "32", "43"], summary)
        }
    }

    func testBuiltInFolderRulesAreTranslatedAndUserRulesAreNot() {
        for lang in others {
            for rule in AutoFolderRule.builtInPresets() {
                let title = L10nAutoFolderTables.ruleTitle(for: rule.name, lang: lang)
                XCTAssertFalse(hasHangul(title), "\(lang.rawValue): \(title)")
            }
            XCTAssertEqual(L10nAutoFolderTables.ruleTitle(for: "내 규칙", lang: lang), "내 규칙")
        }
        for rule in AutoFolderRule.builtInPresets() {
            XCTAssertEqual(L10nAutoFolderTables.ruleTitle(for: rule.name, lang: .ko), rule.name)
        }
    }

    private func sourceURL(_ path: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(path)
    }

    private func literals(_ line: String) -> [String] {
        line.components(separatedBy: "\"").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
    }

    private func fillInterpolations(_ text: String) -> String {
        var result = text
        var value = 71
        while let hit = result.range(of: #"\\\([^)]*\)"#, options: .regularExpression) {
            result.replaceSubrange(hit, with: String(value))
            value += 1
        }
        return result
    }

    private func numbers(in text: String) -> [String] {
        text.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { $0.count == 2 }
    }
}
