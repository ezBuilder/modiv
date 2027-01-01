import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class ShelfLocalizationRound27Tests: XCTestCase {
    private static let placeholderRegex = try! NSRegularExpression(pattern: #"%[0-9]+\$[d@f]|%[d@f]"#)

    private func extractPlaceholders(from value: String) -> [String] {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return Self.placeholderRegex.matches(in: value, range: range).compactMap { match in
            Range(match.range, in: value).map { String(value[$0]) }
        }.sorted()
    }

    private func containsEmoji(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x1F300...0x1FAFF).contains(v) || (0x2600...0x27BF).contains(v) {
                return true
            }
        }
        return false
    }

    func testShelfKeysParityPrefixAndNonEmptyAcrossAllTenLanguages() {
        let baseTable = L10nShelfTables.table(for: .en)
        let baseKeys = Set(baseTable.keys)
        XCTAssertGreaterThanOrEqual(baseKeys.count, 100)

        for key in baseKeys {
            XCTAssertTrue(key.hasPrefix("shelf."), "Shelf key must use shelf. prefix: \(key)")
        }

        for lang in ResolvedLanguage.allCases {
            let table = L10nShelfTables.table(for: lang)
            let langKeys = Set(table.keys)
            XCTAssertEqual(langKeys, baseKeys, "Key mismatch in \(lang.rawValue)")

            for key in baseKeys {
                let value = L10n.t(key, lang: lang)
                XCTAssertFalse(
                    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "Empty value for \(lang.rawValue).\(key)"
                )
                XCTAssertFalse(containsEmoji(value), "Emoji prohibited in \(lang.rawValue).\(key)")
            }
        }
    }

    func testShelfPlaceholdersMatchAcrossAllTenLanguages() {
        let baseTable = L10nShelfTables.table(for: .en)
        let baseKeys = baseTable.keys.sorted()

        for key in baseKeys {
            let expected = extractPlaceholders(from: baseTable[key] ?? "")
            for lang in ResolvedLanguage.allCases {
                let value = L10nShelfTables.table(for: lang)[key] ?? ""
                let actual = extractPlaceholders(from: value)
                XCTAssertEqual(
                    actual,
                    expected,
                    "Placeholder mismatch for \(lang.rawValue).\(key): expected \(expected), got \(actual)"
                )
            }
        }
    }

    func testShelfPersistedEnumRawValuesAndLegacyJSONPreserved() throws {
        XCTAssertEqual(ShelfDragTransferMode.copy.rawValue, "copy")
        XCTAssertEqual(ShelfDragTransferMode.move.rawValue, "move")
        XCTAssertEqual(ShelfItemAvailability.available.rawValue, "available")
        XCTAssertEqual(ShelfItemAvailability.missing.rawValue, "missing")
        XCTAssertEqual(ShelfImageFormat.png.rawValue, "png")
        XCTAssertEqual(ShelfImageFormat.jpeg.rawValue, "jpeg")
        XCTAssertEqual(ShelfImageFormat.tiff.rawValue, "tiff")
        XCTAssertEqual(ShelfImageFormat.heic.rawValue, "heic")
        XCTAssertEqual(MenuBarItemSection.visible.rawValue, "visible")
        XCTAssertEqual(MenuBarItemSection.hidden.rawValue, "hidden")
        XCTAssertEqual(MenuBarItemSection.alwaysHidden.rawValue, "alwaysHidden")

        let legacySettingsJSON = """
        {
          "shakeToOpen": false,
          "notchHoverEnabled": true,
          "autoClearAfterDrop": false,
          "shakeSensitivity": 1.4
        }
        """
        let decoded = try JSONDecoder().decode(ShelfSettings.self, from: Data(legacySettingsJSON.utf8))
        XCTAssertFalse(decoded.shakeToOpen)
        XCTAssertTrue(decoded.notchHoverEnabled)
        XCTAssertFalse(decoded.autoClearAfterDrop)
        XCTAssertEqual(decoded.shakeSensitivity, 1.4, accuracy: 0.001)
        XCTAssertEqual(decoded.dragTransferMode, .copy)
        XCTAssertTrue(decoded.ignoredAppBundleIDs.isEmpty)
    }
}
