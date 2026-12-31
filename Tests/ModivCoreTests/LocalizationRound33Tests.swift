import XCTest
@testable import ModivCore

final class LocalizationRound33Tests: XCTestCase {
    func testWiFiSecurityLabelsExistInEveryLanguage() {
        let keys = ["sec_wpa3", "sec_wpa2", "sec_open", "sec_other", "connected"].map { "netguard.wifi.\($0)" }
        for lang in ResolvedLanguage.allCases {
            for key in keys {
                let text = L10nNetGuardTables.table(for: lang)[key] ?? ""
                XCTAssertFalse(text.isEmpty, "\(lang.rawValue): \(key)")
                if lang != .ko {
                    XCTAssertFalse(text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }, "\(lang.rawValue): \(text)")
                }
            }
        }
    }

    func testEuropeanTablesKeepTheirAccents() {
        XCTAssertEqual(L10n.t("presenter.compact.title", lang: .de), "Präsentation")
        XCTAssertEqual(L10n.t("popactions.custom.add", lang: .es), "Añadir")
        XCTAssertEqual(L10n.t("popactions.compact.title", lang: .ptBR), "Ações Pop")
        XCTAssertEqual(L10n.t("presenter.dim.opacity_label", lang: .it), "Intensità")
        XCTAssertEqual(L10n.t("presenter.annotation.redo", lang: .fr), "Rétablir")
    }
}
