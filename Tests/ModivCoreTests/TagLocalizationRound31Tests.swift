import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class TagLocalizationRound31Tests: XCTestCase {
    private func hasHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }
    }

    func testBuiltInProjectTagsAreTranslatedAndSurviveAnUntouchedEdit() {
        for lang in ResolvedLanguage.allCases {
            for tag in L10nTimeTrackTables.builtInProjectTags {
                let title = L10nTimeTrackTables.projectTitle(for: tag, lang: lang)
                if lang != .ko { XCTAssertFalse(hasHangul(title), "\(lang.rawValue): \(title)") }
                XCTAssertEqual(L10nTimeTrackTables.storedProjectTag(from: title, lang: lang), tag)
            }
            XCTAssertEqual(L10nTimeTrackTables.projectTitle(for: "Client X", lang: lang), "Client X")
            XCTAssertEqual(L10nTimeTrackTables.storedProjectTag(from: " Client X ", lang: lang), "Client X")
        }
    }

    func testEveryDefaultRuleTagHasATranslation() {
        for rule in AppCategoryRule.builtInDefaults {
            XCTAssertFalse(hasHangul(L10nTimeTrackTables.projectTitle(for: rule.projectTag, lang: .en)), rule.projectTag)
        }
    }

    func testExpanderSampleTokensParseInEveryLanguage() {
        for lang in ResolvedLanguage.allCases {
            let fill = L10nExpanderTables.table(for: lang)["expander.editor.fill_token"] ?? ""
            let choice = L10nExpanderTables.table(for: lang)["expander.editor.choice_token"] ?? ""
            let fields = ExpanderFillInParser.parseFields(in: fill + choice)
            XCTAssertEqual(fields.count, 2, lang.rawValue)
            XCTAssertEqual(fields.first?.kind, .singleLine)
            XCTAssertFalse(fields.first?.defaultValue.isEmpty ?? true)
            if case .choice(let options)? = fields.last?.kind {
                XCTAssertEqual(options.count, 2)
            } else {
                XCTFail("choice: \(lang.rawValue)")
            }
            if lang != .ko { XCTAssertFalse(hasHangul(fill + choice), lang.rawValue) }
        }
    }
}
