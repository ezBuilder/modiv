import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class ExpanderSnippetTitleRound34Tests: XCTestCase {
    func testBuiltInSnippetTitlesAreTranslatedAndSurviveAnUntouchedEdit() {
        for lang in ResolvedLanguage.allCases {
            for snippet in TextSnippet.builtInDefaults {
                let shown = L10nExpanderTables.snippetTitle(for: snippet.title, lang: lang)
                if lang != .ko {
                    XCTAssertNotEqual(shown, snippet.title, "\(lang.rawValue): \(snippet.trigger)")
                    XCTAssertFalse(
                        shown.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) },
                        "\(lang.rawValue): \(shown)"
                    )
                }
                XCTAssertEqual(L10nExpanderTables.storedSnippetTitle(from: shown, lang: lang), snippet.title)
            }
        }
    }

    func testTitlesTheUserTypedStayAsTyped() {
        for lang in ResolvedLanguage.allCases {
            XCTAssertEqual(L10nExpanderTables.snippetTitle(for: "Client X ", lang: lang), "Client X ")
            XCTAssertEqual(L10nExpanderTables.storedSnippetTitle(from: "Client X ", lang: lang), "Client X ")
        }
    }
}
