import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class StatsLocalizationRound27Tests: XCTestCase {

    private func extractFormatSpecifiers(from text: String) -> [String] {
        // Matches positional and non-positional printf-style specifiers: %@, %d, %1$d, %1$.1f, %2$@ etc.
        let pattern = #"%(\d+\$)?[-+# 0]*(\d+)?(\.\d+)?(ll|l|h)?[@diuoxXfFeEgGcCsSp]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard let r = Range(match.range, in: text) else { return nil }
            return String(text[r])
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

    func testAllTenLanguagesShareExactStatsKeySetAndPrefix() {
        let baseKeys = Set(L10nStatsTables.table(for: .en).keys)
        XCTAssertFalse(baseKeys.isEmpty)

        for key in baseKeys {
            XCTAssertTrue(key.hasPrefix("stats."), "키 접두어 stats. 위반: \(key)")
        }

        for lang in ResolvedLanguage.allCases {
            let table = L10nStatsTables.table(for: lang)
            XCTAssertEqual(
                Set(table.keys),
                baseKeys,
                "언어 \(lang.rawValue)의 키 집합이 en과 일치해야 합니다."
            )
            for (key, value) in table {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                XCTAssertFalse(trimmed.isEmpty, "빈 번역: \(lang.rawValue).\(key)")
                XCTAssertFalse(containsEmoji(value), "이모지 금지 위반: \(lang.rawValue).\(key)")
                XCTAssertEqual(L10n.t(key, lang: lang), value, "L10n.t 반환 불일치: \(lang.rawValue).\(key)")
            }
        }
    }

    func testFormatPlaceholdersMatchAcrossAllTenLanguages() {
        let enTable = L10nStatsTables.table(for: .en)
        let enSpecs = enTable.mapValues { extractFormatSpecifiers(from: $0) }

        for lang in ResolvedLanguage.allCases where lang != .en {
            let table = L10nStatsTables.table(for: lang)
            for (key, expectedSpecs) in enSpecs {
                guard let value = table[key] else {
                    XCTFail("누락된 키: \(lang.rawValue).\(key)")
                    continue
                }
                let actualSpecs = extractFormatSpecifiers(from: value)
                XCTAssertEqual(
                    actualSpecs,
                    expectedSpecs,
                    "자리표시자 불일치: \(lang.rawValue).\(key) expected=\(expectedSpecs) actual=\(actualSpecs)"
                )
            }
        }
    }

    func testFormattedKeysRenderWithoutUnresolvedTokens() {
        for lang in ResolvedLanguage.allCases {
            let samples: [String] = [
                L10n.tf("stats.history.points_caption", lang: lang, 60),
                L10n.tf("stats.kpi.cores_fmt", lang: lang, 10),
                L10n.tf("stats.privacy.no_events_fmt", lang: lang, 2, 1),
                L10n.tf("stats.cores.matrix_title_fmt", lang: lang, 10),
                L10n.tf("stats.thermal.fan_fmt", lang: lang, 1),
                L10n.tf("stats.toast.ip_copied_fmt", lang: lang, "192.168.0.10"),
                L10n.tf("stats.disk.free_ratio_fmt", lang: lang, 120.5, 512.0),
                L10n.tf("stats.processes.meta_fmt", lang: lang, 1234, 8),
                L10n.tf("stats.toast.sigterm_sent_fmt", lang: lang, "sample-proc", 1234),
                L10n.tf("stats.toast.kill_blocked_fmt", lang: lang, "permission denied"),
                L10n.tf("stats.toast.copied_fmt", lang: lang, "M4")
            ]
            for rendered in samples {
                XCTAssertFalse(rendered.isEmpty)
                XCTAssertTrue(extractFormatSpecifiers(from: rendered).isEmpty, "미치환 서식 지정자: \(rendered)")
            }
        }
    }

    func testLegacyStoredValuesRemainLanguageIndependent() throws {
        // 옛 menubar_metrics 문자열 키 보존 검증 (언어와 무관하게 동일하게 해석)
        XCTAssertEqual(StatsMenuBarConfig.decodeCompatible(from: "cpu_mem").enabledItems.map(\.kind), [.cpu, .memory])
        XCTAssertEqual(StatsMenuBarConfig.decodeCompatible(from: "cpu_only").enabledItems.map(\.kind), [.cpu])
        XCTAssertEqual(StatsMenuBarConfig.decodeCompatible(from: "power_temp").enabledItems.map(\.kind), [.power, .temperature])
        XCTAssertEqual(StatsMenuBarConfig.decodeCompatible(from: "net_speed").enabledItems.map(\.kind), [.network])

        // 옛 JSON 및 부분 필드 JSON 호환 보존 검증
        let legacyJSON = #"{"metric":"power_temp"}"#
        XCTAssertEqual(StatsMenuBarConfig.decodeCompatible(from: legacyJSON).enabledItems.map(\.kind), [.power, .temperature])

        let partialAlertJSON = #"{"enabled":true,"rules":[{"metric":"memory","enabled":true,"threshold":82}]}"#
        let decodedAlert = StatsAlertConfig.decodeCompatible(from: partialAlertJSON)
        XCTAssertTrue(decodedAlert.enabled)
        XCTAssertEqual(decodedAlert.rule(for: .memory).threshold, 82)
        XCTAssertTrue(decodedAlert.rule(for: .memory).enabled)
        XCTAssertFalse(decodedAlert.rule(for: .cpu).enabled)

        // 저장소 라운드트립이 번역된 UI 라벨과 무관하게 raw key로 유지되는지 검증
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-stats-l10n-r27-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let vault = try VaultStorage(rootURL: tmpDir)
        try vault.setKV(pluginID: FlagshipCatalog.statsID, key: "menubar_metrics", value: "net_speed")
        let reloaded = try vault.getKV(pluginID: FlagshipCatalog.statsID, key: "menubar_metrics")
        XCTAssertEqual(reloaded, "net_speed")
        XCTAssertEqual(StatsMenuBarConfig.decodeCompatible(from: reloaded ?? "").enabledItems.map(\.kind), [.network])
    }
}
