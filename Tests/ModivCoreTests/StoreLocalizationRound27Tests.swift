import Foundation
import XCTest
@testable import ModivCore

final class StoreLocalizationRound27Tests: XCTestCase {
    private static let placeholderPattern = #"%(?:\d+\$)?[+\-#0 ]*\d*(?:\.\d+)?(?:[@diufFeEgGxXosc])"#

    private func placeholders(in value: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: Self.placeholderPattern) else {
            return []
        }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.matches(in: value, range: range).compactMap { match in
            Range(match.range, in: value).map { String(value[$0]) }
        }.sorted()
    }

    func testAllTenLanguagesShareIdenticalKeySetAndStorePrefix() {
        let baseKeys = Set(L10nStoreTables.table(for: .en).keys)
        XCTAssertFalse(baseKeys.isEmpty)
        XCTAssertTrue(baseKeys.allSatisfy { $0.hasPrefix("store.") })

        for lang in ResolvedLanguage.allCases {
            let table = L10nStoreTables.table(for: lang)
            XCTAssertEqual(Set(table.keys), baseKeys, "Key mismatch for \(lang.rawValue)")
            for (key, value) in table {
                XCTAssertFalse(
                    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "Empty translation for \(key) in \(lang.rawValue)"
                )
            }
        }
    }

    func testPlaceholdersMatchAcrossAllTenLanguages() {
        let enTable = L10nStoreTables.table(for: .en)
        for lang in ResolvedLanguage.allCases {
            let table = L10nStoreTables.table(for: lang)
            for (key, enValue) in enTable {
                let localized = table[key] ?? ""
                XCTAssertEqual(
                    placeholders(in: localized),
                    placeholders(in: enValue),
                    "Placeholder mismatch for \(key) in \(lang.rawValue)"
                )
            }
        }
    }

    func testL10nLookupResolvesStoreTableAndDoesNotCollideWithExistingKeys() {
        let newKeys = Set(L10nStoreTables.enTable.keys)
        let baseKeys = Set(L10n.enTable.keys)
        XCTAssertTrue(newKeys.isDisjoint(with: baseKeys))

        for lang in ResolvedLanguage.allCases {
            for key in newKeys {
                let resolved = L10n.t(key, lang: lang)
                XCTAssertNotEqual(resolved, key, "Unresolved key \(key) for \(lang.rawValue)")
            }
            XCTAssertTrue(L10n.table(for: lang).keys.contains("store.router.module_not_registered"))
        }
    }

    func testPersistedIdentifiersAndLegacyAnnouncementJSONPreserved() throws {
        // 1. Saved category & blueprint raw values remain stable regardless of display language.
        XCTAssertEqual(
            NoCodeModuleCompiler.categoryChoices,
            ["생산성", "개발자", "유틸리티", "디자인", "협업"]
        )
        for kind in NoCodeBlueprintKind.allCases {
            let rawID = kind.id
            XCTAssertEqual(rawID, kind.rawValue)
            for lang in ResolvedLanguage.allCases {
                XCTAssertFalse(kind.title(lang: lang).isEmpty)
            }
            XCTAssertEqual(kind.title(isKo: true), kind.title(lang: .ko))
            XCTAssertEqual(kind.title(isKo: false), kind.title(lang: .en))
        }

        // 2. Bilingual announcement JSON format decodes cleanly; non-ko languages fall back to English.
        let legacyJSON = """
        {
          "id": "legacy-notice-1",
          "publishedAt": "2026-12-27",
          "severity": "info",
          "pinned": false,
          "titleKo": "공지 제목",
          "titleEn": "Notice Title",
          "bodyKo": "공지 본문",
          "bodyEn": "Notice Body",
          "actionLabelKo": "자세히",
          "actionLabelEn": "Details"
        }
        """
        let decoded = try JSONDecoder().decode(ModivAnnouncement.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.id, "legacy-notice-1")
        XCTAssertEqual(decoded.title(lang: .ko), decoded.titleKo)
        XCTAssertEqual(decoded.body(lang: .ko), decoded.bodyKo)
        XCTAssertEqual(decoded.actionLabel(lang: .ko), decoded.actionLabelKo)
        for lang in ResolvedLanguage.allCases where lang != .ko {
            XCTAssertEqual(decoded.title(lang: lang), decoded.titleEn)
            XCTAssertEqual(decoded.body(lang: lang), decoded.bodyEn)
            XCTAssertEqual(decoded.actionLabel(lang: lang), decoded.actionLabelEn)
        }
    }
}
