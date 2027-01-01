import Foundation
import XCTest
@testable import ModivCore

final class ShellLocalizationRound26Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-shell-l10n-26-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    private func placeholders(in value: String) -> [String] {
        let pattern = #"%(?:\d+\$)?(?:\.\d+)?[d@f]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.matches(in: value, range: range).compactMap { match in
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

    func testAllTenLanguagesShareExactKeySetAndPrefix() {
        let enTable = L10nShellTables.table(for: .en)
        let enKeys = Set(enTable.keys)
        XCTAssertFalse(enKeys.isEmpty)
        XCTAssertTrue(enKeys.allSatisfy { $0.hasPrefix("shell.") })

        for lang in ResolvedLanguage.allCases {
            let table = L10nShellTables.table(for: lang)
            let keys = Set(table.keys)
            XCTAssertEqual(
                keys,
                enKeys,
                "Key mismatch for language \(lang.rawValue): missing=\(enKeys.subtracting(keys).sorted()), extra=\(keys.subtracting(enKeys).sorted())"
            )
            for (key, value) in table {
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(key) in \(lang.rawValue)")
                XCTAssertFalse(containsEmoji(value), "Emoji disallowed in \(key) for \(lang.rawValue)")
                XCTAssertEqual(L10n.t(key, lang: lang), value, "L10n.t did not resolve \(key) from L10nShellTables for \(lang.rawValue)")
            }
        }
    }

    func testPlaceholderParityAcrossAllTenLanguages() {
        let enTable = L10nShellTables.table(for: .en)
        for (key, enValue) in enTable {
            let expected = placeholders(in: enValue)
            for lang in ResolvedLanguage.allCases {
                let localized = L10nShellTables.table(for: lang)[key] ?? ""
                XCTAssertEqual(
                    placeholders(in: localized),
                    expected,
                    "Placeholder mismatch for \(key) in \(lang.rawValue)"
                )
            }
        }
    }

    @MainActor
    func testCommandPaletteMatchesTranslatedAndKoEnQueries() throws {
        let host = try PluginHost(vaultRootURL: tempRoot, keychain: InMemoryKeychainVault(), autoRestore: false)
        let expectedIDs: [(id: String, titleKey: String)] = [
            ("host.toggle_dark_mode", "shell.cmd.dark_mode"),
            ("host.toggle_keep_awake", "shell.cmd.keep_awake"),
            ("host.toggle_hide_desktop", "shell.cmd.hide_desktop"),
            ("host.audit_vault", "shell.cmd.audit_vault")
        ]

        let targetLangs: [AppLanguage] = [.de, .fr, .ja]
        for appLang in targetLangs {
            host.setLanguage(appLang)
            let resolved = appLang.resolved()
            for entry in expectedIDs {
                let translatedQuery = L10n.t(entry.titleKey, lang: resolved)
                let koQuery = L10n.t(entry.titleKey, lang: .ko)
                let enQuery = L10n.t(entry.titleKey, lang: .en)

                XCTAssertTrue(
                    host.commandPaletteItems(query: translatedQuery).contains(where: { $0.id == entry.id }),
                    "Missing \(entry.id) when searching translated query in \(resolved.rawValue)"
                )
                XCTAssertTrue(
                    host.commandPaletteItems(query: koQuery).contains(where: { $0.id == entry.id }),
                    "Missing \(entry.id) when searching Korean query while in \(resolved.rawValue)"
                )
                XCTAssertTrue(
                    host.commandPaletteItems(query: enQuery).contains(where: { $0.id == entry.id }),
                    "Missing \(entry.id) when searching English query while in \(resolved.rawValue)"
                )
            }
        }
    }
}
