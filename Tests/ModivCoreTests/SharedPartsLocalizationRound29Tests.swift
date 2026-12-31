import XCTest
@testable import ModivCore

/// 공통 부품과 메뉴바 우클릭 메뉴는 앱 언어를 따라야 한다.
final class SharedPartsLocalizationRound29Tests: XCTestCase {
    private var sources: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Modiv")
    }

    private func hasHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }
    }

    /// 화면에 글자를 넣는 호출에 한국어를 직접 적으면 다른 언어 사용자에게도 한국어가 보인다.
    func testSharedPartsDoNotHardcodeKoreanLabels() throws {
        let label = try NSRegularExpression(
            pattern: #"(?:withTitle: |Text\(|Tool\("[^"]*", |StatusPill\(label: |accessibilityLabel\(|\?\? )"([^"]*)""#
        )
        for name in ["App.swift", "NativeReconciler.swift", "Design.swift"] {
            var text = try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8)
            // 디자인 견본 화면은 진단 이미지로만 쓰인다.
            if name == "Design.swift", let sample = text.range(of: "0 B 잔여") {
                let head = text[..<sample.lowerBound]
                let start = try XCTUnwrap(head.range(of: "\nstruct ", options: .backwards))
                text = String(text[..<start.lowerBound])
            }
            let range = NSRange(text.startIndex..., in: text)
            for match in label.matches(in: text, range: range) {
                let value = String(text[try XCTUnwrap(Range(match.range(at: 1), in: text))])
                XCTAssertFalse(hasHangul(value), "\(name): \(value)")
            }
        }
    }

    func testUpdateNoticeKeepsNewThenOldVersionInEveryLanguage() throws {
        for lang in ResolvedLanguage.allCases {
            let text = L10n.tf("shell.hub.app_updated_fmt", lang: lang, "2.0.0", "1.9.0")
            let new = try XCTUnwrap(text.range(of: "2.0.0"), lang.rawValue)
            let old = try XCTUnwrap(text.range(of: "1.9.0"), lang.rawValue)
            XCTAssertLessThan(new.lowerBound, old.lowerBound, lang.rawValue)
        }
    }
}
