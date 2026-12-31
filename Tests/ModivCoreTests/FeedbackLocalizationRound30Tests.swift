import ModivBrokers
@testable import ModivCore
import XCTest

final class FeedbackLocalizationRound30Tests: XCTestCase {
    private let languages: [ResolvedLanguage] = [.ko, .en, .ja, .zhHans, .zhHant, .es, .de, .fr, .ptBR, .it]

    func testEveryLanguageHasTheSameKeysAndPlaceholders() {
        let base = L10nFeedbackTables.table(for: .en)
        XCTAssertFalse(base.isEmpty)
        for lang in languages {
            let table = L10nFeedbackTables.table(for: lang)
            XCTAssertEqual(Set(table.keys), Set(base.keys), "\(lang)")
            for (key, value) in table {
                XCTAssertEqual(
                    value.components(separatedBy: "%@").count,
                    base[key]?.components(separatedBy: "%@").count,
                    "\(lang) \(key)"
                )
                XCTAssertEqual(L10n.t(key, lang: lang), value, "\(lang) \(key)")
                if lang != .ko {
                    XCTAssertNil(value.range(of: "[가-힣]", options: .regularExpression), "\(lang) \(key)")
                }
            }
        }
    }

    func testTemplatesFollowTheLanguageAndKeepTheirLayout() {
        XCTAssertEqual(
            ModivFeedbackRouter.defaultTemplate(kind: .bugReport, lang: .en),
            "[Expected Behavior]\n- \n\n[Actual Behavior]\n- \n\n[Steps to Reproduce]\n1. \n2. \n3. "
        )
        for lang in languages {
            for kind in [ModivFeedbackKind.newModuleRequest, .featureRequest, .bugReport] {
                let text = ModivFeedbackRouter.defaultTemplate(kind: kind, lang: lang)
                XCTAssertEqual(text.components(separatedBy: "\n\n").count, 3)
                XCTAssertFalse(text.contains("feedback."), "\(lang) \(kind)")
            }
        }
    }

    func testBrokerMessageFillsPlacesInOrder() {
        let mode = BrokerMessage.key("mxmouse.wheel_mode.ratchet")
        let synced = BrokerMessage.key("mxmouse.diag.wheel_synced", [mode]).text(lang: .en)
        XCTAssertEqual(synced, "Wheel mode synced from the mouse: Ratchet")
        let failed = BrokerMessage.prefixed("Query -> ", .key("mxmouse.diag.send_error", [.verbatim("-1")]))
        XCTAssertEqual(failed.text(lang: .en), "Query -> HID++ send error (-1)")
        for lang in languages {
            for preset in VirtualDisplayPreset.allCases {
                XCTAssertTrue(preset.label.text(lang: lang).contains("\(preset.width)×\(preset.height)"))
            }
        }
    }
}
