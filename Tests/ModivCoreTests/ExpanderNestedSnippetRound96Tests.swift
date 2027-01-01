import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class ExpanderNestedSnippetRound96Tests: XCTestCase {

    func testSingleAndMultiLevelNestedResolution() {
        let addr = TextSnippet(trigger: ";addr", title: "Address", body: "Seoul, KR")
        let sig = TextSnippet(trigger: ";sig", title: "Signature", body: "Best,\nModiv ({{snippet:;addr}})")
        let mail = TextSnippet(trigger: ";mail", title: "Mail", body: "Hello!\n\n{{snippet:;sig}}")
        let library = [addr, sig, mail]

        XCTAssertTrue(ExpanderNestedSnippetResolver.hasNestedReferences(mail.body))
        XCTAssertFalse(ExpanderNestedSnippetResolver.hasNestedReferences(addr.body))

        let resolved = ExpanderNestedSnippetResolver.resolve(
            body: mail.body,
            rootSnippetID: mail.id,
            snippets: library
        )
        XCTAssertEqual(resolved, "Hello!\n\nBest,\nModiv (Seoul, KR)")
    }

    func testDynamicMacrosAndFillInInsideNestedSnippet() {
        let greeting = TextSnippet(trigger: ";hi", title: "Hi", body: "Hello, {{fill:Name|Team}} ({{date}})")
        let parent = TextSnippet(trigger: ";msg", title: "Msg", body: "{{snippet:;hi}} / clip={{clipboard}} / id={{uuid}}{{cursor}}!")
        let library = [greeting, parent]

        var components = DateComponents()
        components.year = 2027
        components.month = 1
        components.day = 2
        let fixedDate = Calendar(identifier: .gregorian).date(from: components)!

        let expanded = TextExpanderMatcher.expand(
            snippet: parent,
            clipboardText: "Modiv",
            now: fixedDate,
            uuidString: "abc-123",
            fillInValues: ["Name": "Alice"],
            snippets: library
        )
        XCTAssertEqual(expanded.text, "Hello, Alice (2027-01-02) / clip=Modiv / id=abc-123!")
        XCTAssertEqual(expanded.cursorBacksteps, 1)
    }

    func testRepeatedAndDiamondReferencesExpandWithoutFalseCycle() {
        let leaf = TextSnippet(trigger: ";d", title: "D", body: "LEAF")
        let left = TextSnippet(trigger: ";b", title: "B", body: "[B:{{snippet:;d}}]")
        let right = TextSnippet(trigger: ";c", title: "C", body: "[C:{{snippet:;d}}]")
        let root = TextSnippet(trigger: ";a", title: "A", body: "{{snippet:;b}} {{snippet:;c}} {{snippet:;d}}")
        let library = [root, left, right, leaf]

        let resolved = ExpanderNestedSnippetResolver.resolve(
            body: root.body,
            rootSnippetID: root.id,
            snippets: library
        )
        XCTAssertEqual(resolved, "[B:LEAF] [C:LEAF] LEAF")
    }

    func testDirectAndIndirectCyclesAreBlockedSafely() {
        let selfRef = TextSnippet(trigger: ";self", title: "Self", body: "start {{snippet:;self}} end")
        XCTAssertEqual(
            ExpanderNestedSnippetResolver.resolve(
                body: selfRef.body,
                rootSnippetID: selfRef.id,
                snippets: [selfRef]
            ),
            "start {{snippet:;self}} end"
        )

        let a = TextSnippet(trigger: ";a", title: "A", body: "A({{snippet:;b}})")
        let b = TextSnippet(trigger: ";b", title: "B", body: "B({{snippet:;c}})")
        let c = TextSnippet(trigger: ";c", title: "C", body: "C({{snippet:;a}})")
        let library = [a, b, c]

        XCTAssertEqual(
            ExpanderNestedSnippetResolver.resolve(
                body: a.body,
                rootSnippetID: a.id,
                snippets: library
            ),
            "A(B(C({{snippet:;a}})))"
        )
    }

    func testDepthCapStopsExpansionAndPreservesRemainingReference() {
        let s6 = TextSnippet(trigger: ";s6", title: "S6", body: "END")
        let s5 = TextSnippet(trigger: ";s5", title: "S5", body: "5({{snippet:;s6}})")
        let s4 = TextSnippet(trigger: ";s4", title: "S4", body: "4({{snippet:;s5}})")
        let s3 = TextSnippet(trigger: ";s3", title: "S3", body: "3({{snippet:;s4}})")
        let s2 = TextSnippet(trigger: ";s2", title: "S2", body: "2({{snippet:;s3}})")
        let s1 = TextSnippet(trigger: ";s1", title: "S1", body: "1({{snippet:;s2}})")
        let library = [s1, s2, s3, s4, s5, s6]

        XCTAssertEqual(
            ExpanderNestedSnippetResolver.resolve(
                body: s1.body,
                rootSnippetID: s1.id,
                snippets: library,
                maxDepth: 2
            ),
            "1(2(3({{snippet:;s4}})))"
        )

        // Default depth cap is 5: depth 0(s1)->1(s2)->2(s3)->3(s4)->4(s5)->5(s6, returned verbatim)
        XCTAssertEqual(
            ExpanderNestedSnippetResolver.resolve(
                body: s1.body,
                rootSnippetID: s1.id,
                snippets: library
            ),
            "1(2(3(4(5(END)))))"
        )

        let s7 = TextSnippet(trigger: ";s7", title: "S7", body: "TOO_DEEP")
        let s6Deep = TextSnippet(id: s6.id, trigger: ";s6", title: "S6", body: "6({{snippet:;s7}})")
        let deepLibrary = [s1, s2, s3, s4, s5, s6Deep, s7]
        XCTAssertEqual(
            ExpanderNestedSnippetResolver.resolve(
                body: s1.body,
                rootSnippetID: s1.id,
                snippets: deepLibrary
            ),
            "1(2(3(4(5(6({{snippet:;s7}}))))))"
        )
    }

    func testMissingEmptyDisabledAndCaseSensitivityHandling() {
        let enabledLower = TextSnippet(trigger: ";ok", title: "OK", body: "RESOLVED", caseSensitive: false)
        let exactUpper = TextSnippet(trigger: ";EXACT", title: "Exact", body: "MATCHED", caseSensitive: true)
        let disabled = TextSnippet(trigger: ";off", title: "Off", body: "NOPE", enabled: false)
        let library = [enabledLower, exactUpper, disabled]

        let body = "{{snippet:;missing}}|{{snippet:   }}|{{snippet:;off}}|{{snippet:;OK}}|{{snippet:;exact}}|{{snippet:;EXACT}}"
        let resolved = ExpanderNestedSnippetResolver.resolve(body: body, snippets: library)
        XCTAssertEqual(
            resolved,
            "{{snippet:;missing}}|{{snippet:   }}|{{snippet:;off}}|RESOLVED|{{snippet:;exact}}|MATCHED"
        )
    }

    func testNestedSnippetLocalizationKeysPresentForAllTenLanguages() {
        let langs: [ResolvedLanguage] = [.ko, .en, .ja, .zhHans, .zhHant, .es, .de, .fr, .ptBR, .it]
        let keys = ["expander.editor.insert_snippet", "expander.editor.snippet_ref"]
        for lang in langs {
            let table = L10nExpanderTables.table(for: lang)
            for key in keys {
                let value = table[key] ?? ""
                XCTAssertFalse(value.isEmpty, "Missing \(key) for \(lang)")
            }
        }
    }
}
