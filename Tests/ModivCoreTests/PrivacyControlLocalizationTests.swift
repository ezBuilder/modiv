import XCTest
@testable import ModivCore

final class PrivacyControlLocalizationTests: XCTestCase {
    func testEveryConsentAndRemovalLabelIsTranslatedInEveryLanguage() {
        let keys = ["consent_save_failed", "install_unavailable", "auto_feeds", "network_disclosure", "permissions_title",
                    "permissions_desc", "preview", "remove_desc", "vault_bytes", "vault_empty",
                    "vault_unmeasured", "vault_notfound", "unverified", "confirm", "confirm_detail",
                    "retention", "history", "history_help", "history_migration", "excluded", "save_exclusions", "source_hint",
                    "operation_denied", "sparkle_disclosure", "lan_disclosure"]
        for language in ResolvedLanguage.allCases {
            let table = PrivacyControlStrings.table(for: language)
            for key in keys {
                let fullKey = "privacy.\(key)"
                XCTAssertNotNil(table[fullKey], "\(language.rawValue) \(fullKey)")
                XCTAssertFalse((table[fullKey] ?? "").isEmpty, "\(language.rawValue) \(fullKey)")
                XCTAssertEqual(L10n.t(fullKey, lang: language), table[fullKey])
            }
            XCTAssertTrue((table["privacy.vault_bytes"] ?? "").contains("%llu"), language.rawValue)
            XCTAssertTrue(L10n.tf("privacy.vault_bytes", lang: language, UInt64(123)).contains("123"), language.rawValue)
        }
    }
    func testAllKnownOperationNamesHaveLocalTranslations() {
        let actions = ["access_status", "list", "focus", "snap", "move_monitor", "stash", "unstash",
            "snapshot", "clear", "set_brightness", "modes", "switch_input", "set_main", "factory_reset",
            "raw_vcp_read", "set_output", "set_input", "set_volume", "set_input_volume", "toggle_mute",
            "toggle_input_mute", "bt_mic_guard", "state", "toggle", "awake", "charge_limit", "ocr_clipboard",
            "snap_ocr", "compress_clipboard", "color_convert", "footprint", "kill_own", "select",
            "natural_scroll", "scan_apps", "scan_junk", "inspect_app", "reveal", "trash_caches", "connections",
            "status", "eval", "clean"]
        for language in ResolvedLanguage.allCases {
            let table = BrokerOperationStrings.table(for: language)
            for action in actions {
                XCTAssertFalse((table[action] ?? "").isEmpty, "\(language.rawValue) \(action)")
                XCTAssertTrue(BrokerOperationStrings.title(for: "example.\(action)", language: language).contains("example.\(action)"))
            }
        }
    }

}
