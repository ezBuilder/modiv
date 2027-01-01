import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class CleanerLocalizationRound27Tests: XCTestCase {
    private static func formatPlaceholders(in value: String) -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: #"%%|%(?:\d+\$)?[+\-#0 ]*\d*(?:\.\d+)?[@dfsu]"#
        ) else {
            return []
        }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.matches(in: value, range: range).compactMap { match in
            guard let swiftRange = Range(match.range, in: value) else { return nil }
            let token = String(value[swiftRange])
            return token == "%%" ? nil : token
        }.sorted()
    }

    func testCleanerTablesHaveFullKeyParityAndPrefixAcrossAll10Languages() {
        let baseKeys = Set(L10nCleanerTables.enTable.keys)
        XCTAssertGreaterThan(baseKeys.count, 100)

        for key in baseKeys {
            XCTAssertTrue(key.hasPrefix("cleaner."), "Key must use cleaner. prefix: \(key)")
        }

        for lang in ResolvedLanguage.allCases {
            let table = L10nCleanerTables.table(for: lang)
            let langKeys = Set(table.keys)
            let missing = baseKeys.subtracting(langKeys).sorted()
            let extra = langKeys.subtracting(baseKeys).sorted()
            XCTAssertTrue(missing.isEmpty, "Language \(lang.rawValue) missing keys: \(missing)")
            XCTAssertTrue(extra.isEmpty, "Language \(lang.rawValue) extra keys: \(extra)")

            for key in baseKeys {
                let value = L10n.t(key, lang: lang)
                XCTAssertFalse(
                    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "Empty value for \(lang.rawValue).\(key)"
                )
                XCTAssertNotEqual(value, key, "Unresolved key for \(lang.rawValue).\(key)")
            }
        }
    }

    func testCleanerPlaceholdersMatchAcrossAll10Languages() {
        let baseTable = L10nCleanerTables.enTable
        for (key, enValue) in baseTable {
            let expected = Self.formatPlaceholders(in: enValue)
            for lang in ResolvedLanguage.allCases {
                let value = L10nCleanerTables.table(for: lang)[key] ?? ""
                let actual = Self.formatPlaceholders(in: value)
                XCTAssertEqual(
                    actual,
                    expected,
                    "Placeholder mismatch for \(lang.rawValue).\(key): expected \(expected), got \(actual)"
                )
            }
        }
    }

    func testArtifactCategoryStoredValuesPreservedAndLocalizedOnDisplay() throws {
        let legacyRawCategories = [
            AppArtifactEntry.categoryAppBundle,
            AppArtifactEntry.categorySystemLaunchAgents,
            AppArtifactEntry.categorySystemLaunchDaemons,
            AppArtifactEntry.categorySystemApplicationSupport,
            AppArtifactEntry.categorySystemPreferences,
            AppArtifactEntry.categorySystemDaemonSupport,
            AppArtifactEntry.categorySystemSettings,
            AppArtifactEntry.categoryCompanionUtility,
            AppArtifactEntry.categoryCompanionDriver
        ]

        for raw in legacyRawCategories {
            let payload: [String: Any] = [
                "category": raw,
                "path": "/tmp/modiv-test-artifact",
                "sizeBytes": 1024
            ]
            let data = try JSONSerialization.data(withJSONObject: payload)
            let decoded = try JSONDecoder().decode(AppArtifactEntry.self, from: data)
            XCTAssertEqual(decoded.category, raw, "Stored category must stay unchanged for legacy JSON")
            let key = try XCTUnwrap(decoded.categoryLocalizationKey, "Missing localization key for category \(raw)")
            XCTAssertTrue(key.hasPrefix("cleaner.category."))

            for lang in ResolvedLanguage.allCases {
                let localized = decoded.localizedCategory { L10n.t($0, lang: lang) }
                XCTAssertFalse(localized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                XCTAssertNotEqual(localized, key)
            }
        }

        // Standard macOS Library directory names pass through unchanged.
        let standardEntry = AppArtifactEntry(category: "Caches", path: "/tmp/caches", sizeBytes: 512)
        XCTAssertNil(standardEntry.categoryLocalizationKey)
        XCTAssertEqual(standardEntry.localizedCategory { L10n.t($0, lang: .de) }, "Caches")
    }

    func testDeveloperCacheKindsHaveLocalizationKeysInAll10Languages() {
        for kind in DeveloperCacheKind.allCases {
            let titleKey = kind.titleLocalizationKey
            let warnKey = kind.ssdRebuildWarningLocalizationKey
            XCTAssertTrue(titleKey.hasPrefix("cleaner.devcache."))
            XCTAssertTrue(warnKey.hasPrefix("cleaner.devcache."))

            for lang in ResolvedLanguage.allCases {
                let title = L10n.t(titleKey, lang: lang)
                let warn = L10n.t(warnKey, lang: lang)
                XCTAssertFalse(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                XCTAssertFalse(warn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                XCTAssertNotEqual(title, titleKey)
                XCTAssertNotEqual(warn, warnKey)
            }
        }
    }
}
