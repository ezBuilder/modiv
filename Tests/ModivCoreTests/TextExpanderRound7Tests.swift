import AppKit
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class TextExpanderRound7Tests: XCTestCase {

    // MARK: - 1. CJK IME Safety & Visual Character Count

    func testCJKIMEInputSourceDetectionAndConservativeGuard() {
        let ascii = ExpanderInputSourceInfo(
            sourceID: "com.apple.keylayout.ABC",
            sourceType: "TISTypeKeyboardLayout",
            languages: ["en"],
            isASCIICapable: true
        )
        let korean = ExpanderInputSourceInfo(
            sourceID: "com.apple.inputmethod.Korean.2SetKorean",
            sourceType: "TISTypeKeyboardInputMode",
            languages: ["ko"],
            isASCIICapable: false
        )
        let japanese = ExpanderInputSourceInfo(
            sourceID: "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese",
            sourceType: "TISTypeKeyboardInputMode",
            languages: ["ja"],
            isASCIICapable: false
        )
        let chinese = ExpanderInputSourceInfo(
            sourceID: "com.apple.inputmethod.SCIM.ITABC",
            sourceType: "TISTypeKeyboardInputMode",
            languages: ["zh-Hans"],
            isASCIICapable: false
        )

        XCTAssertFalse(ascii.isCJKOrIME)
        XCTAssertTrue(korean.isCJKOrIME)
        XCTAssertTrue(japanese.isCJKOrIME)
        XCTAssertTrue(chinese.isCJKOrIME)

        // 조합 중이면 입력 소스와 무관하게 무조건 차단
        XCTAssertEqual(ExpanderIMEGuard.evaluate(inputSource: ascii, compositionState: .composing), .blockAndReset)
        XCTAssertEqual(ExpanderIMEGuard.evaluate(inputSource: korean, compositionState: .composing), .blockAndReset)
        XCTAssertEqual(ExpanderIMEGuard.evaluate(inputSource: japanese, compositionState: .composing), .blockAndReset)
        XCTAssertEqual(ExpanderIMEGuard.evaluate(inputSource: chinese, compositionState: .composing), .blockAndReset)

        // CJK IME에서 조합 상태를 확실히 알 수 없으면(.unknown) 보수적으로 확장 차단
        XCTAssertEqual(ExpanderIMEGuard.evaluate(inputSource: korean, compositionState: .unknown), .blockAndReset)
        XCTAssertEqual(ExpanderIMEGuard.evaluate(inputSource: japanese, compositionState: .unknown), .blockAndReset)
        XCTAssertEqual(ExpanderIMEGuard.evaluate(inputSource: chinese, compositionState: .unknown), .blockAndReset)

        // CJK IME라도 확실히 비조합(.notComposing)이 확인된 경우에만 허용
        XCTAssertEqual(ExpanderIMEGuard.evaluate(inputSource: korean, compositionState: .notComposing), .allow)

        // 일반 ASCII 키보드 레이아웃에서는 조합 중이 아니면 허용
        XCTAssertEqual(ExpanderIMEGuard.evaluate(inputSource: ascii, compositionState: .notComposing), .allow)
        XCTAssertEqual(ExpanderIMEGuard.evaluate(inputSource: ascii, compositionState: .unknown), .allow)
    }

    func testVisualCharacterCountForHangulAndCombiningCharacters() {
        XCTAssertEqual(ExpanderCharacterMetrics.triggerDeletionCount(for: ";today"), 6)
        // 한글 완성형(NFC)
        XCTAssertEqual(ExpanderCharacterMetrics.triggerDeletionCount(for: ";한글"), 3)
        // 한글 분해형(NFD 자모: ㅎ+ㅏ+ㄴ + ㄱ+ㅡ+ㄹ)도 화면상 3글자(";한글")
        let nfdHangul = ";\u{1112}\u{1161}\u{11AB}\u{1100}\u{1173}\u{11AF}"
        XCTAssertEqual(ExpanderCharacterMetrics.triggerDeletionCount(for: nfdHangul), 3)
        // 결합 문자 (e + combining acute accent) → 화면상 4글자("café")
        let combiningCafe = "cafe\u{0301}"
        XCTAssertEqual(ExpanderCharacterMetrics.triggerDeletionCount(for: combiningCafe), 4)
        // 다중 결합 기호도 1글자
        let stackedCombining = "a\u{0301}\u{0328}"
        XCTAssertEqual(ExpanderCharacterMetrics.visualCharacterCount(stackedCombining), 1)
        // CRLF는 1 grapheme cluster
        XCTAssertEqual(ExpanderCharacterMetrics.visualCharacterCount("a\r\nb"), 3)

        // {{cursor}} 뒤 한글+결합문자 백스텝 수 검증
        let snippet = TextSnippet(trigger: ";c", title: "Cursor", body: "앞{{cursor}}한글e\u{0301}")
        let out = TextExpanderMatcher.expand(snippet: snippet)
        XCTAssertEqual(out.text, "앞한글e\u{0301}")
        XCTAssertEqual(out.cursorBacksteps, 3)

        // 데드키(length 0)는 nil 반환
        XCTAssertNil(ExpanderCharacterMetrics.decodeUTF16([0, 0], length: 0))
        XCTAssertEqual(ExpanderCharacterMetrics.decodeUTF16([0x003B], length: 1), ";")
    }

    // MARK: - 2. Secure Input & App Exclusion Guard

    func testSecureInputAndExcludedAppsBlockExpansion() {
        let excluded = ["com.1password.1password", "com.apple.Terminal"]

        // Secure Event Input 활성 시 즉시 차단
        XCTAssertEqual(
            ExpanderSecurityGuard.checkBlockReason(
                enabled: true,
                isSecureEventInput: true,
                focusedAXSubrole: nil,
                frontmostBundleID: "com.apple.Notes",
                excludedBundleIDs: excluded
            ),
            .secureEventInput
        )

        // AXSecureTextField 포커스 시 즉시 차단
        XCTAssertEqual(
            ExpanderSecurityGuard.checkBlockReason(
                enabled: true,
                isSecureEventInput: false,
                focusedAXSubrole: "AXSecureTextField",
                frontmostBundleID: "com.google.Chrome",
                excludedBundleIDs: excluded
            ),
            .secureTextField
        )

        // 제외 앱(대소문자 무시) 차단
        XCTAssertEqual(
            ExpanderSecurityGuard.checkBlockReason(
                enabled: true,
                isSecureEventInput: false,
                focusedAXSubrole: "AXTextArea",
                frontmostBundleID: "COM.APPLE.TERMINAL",
                excludedBundleIDs: excluded
            ),
            .excludedApp("COM.APPLE.TERMINAL")
        )

        // 일반 앱 허용
        XCTAssertNil(
            ExpanderSecurityGuard.checkBlockReason(
                enabled: true,
                isSecureEventInput: false,
                focusedAXSubrole: "AXTextArea",
                frontmostBundleID: "com.apple.Notes",
                excludedBundleIDs: excluded
            )
        )

        // 추가/중복 방지/제거
        let added = ExpanderSecurityGuard.addExcludedBundle("com.apple.Terminal", to: excluded)
        XCTAssertEqual(added.count, 2)
        let addedNew = ExpanderSecurityGuard.addExcludedBundle("com.googlecode.iterm2", to: excluded)
        XCTAssertEqual(addedNew.count, 3)
        let removed = ExpanderSecurityGuard.removeExcludedBundle("COM.GOOGLECODE.ITERM2", from: addedNew)
        XCTAssertEqual(removed.count, 2)
    }

    // MARK: - 3. Lossless Pasteboard Restore & TransientType Marker

    func testPasteboardTransactionMarksTransientAndRestoresRichClipboardLosslessly() {
        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let rtfBytes = Data("{\\rtf1 Hello}".utf8)
        let originalItem1 = PasteboardItemSnapshot(entries: [
            .init(typeRawValue: NSPasteboard.PasteboardType.png.rawValue, data: pngBytes),
            .init(typeRawValue: NSPasteboard.PasteboardType.rtf.rawValue, data: rtfBytes)
        ])
        let originalItem2 = PasteboardItemSnapshot(entries: [
            .init(typeRawValue: NSPasteboard.PasteboardType.string.rawValue, data: Data("Second item".utf8))
        ])

        let mockPB = InMemoryPasteboardBackend(initialItems: [originalItem1, originalItem2])
        let tx = ExpanderPasteboardTransaction(backend: mockPB, expansionText: "확장된 문구")

        // 확장 쓰기 직후 TransientType & AutoGeneratedType 마커가 반드시 붙어야 한다
        XCTAssertEqual(mockPB.currentPlainString(), "확장된 문구")
        let writtenTypes = mockPB.currentItems.first?.entries.map(\.typeRawValue) ?? []
        XCTAssertTrue(writtenTypes.contains("org.nspasteboard.TransientType"))
        XCTAssertTrue(writtenTypes.contains("org.nspasteboard.AutoGeneratedType"))

        // ClipboardProBroker 프라이버시 게이트가 실제로 이 항목을 차단하는지 교차 검증
        let privacyDecision = ClipboardProBroker.evaluatePrivacy(
            pasteboardTypeRawValues: writtenTypes,
            sourceAppBundleID: "com.apple.Notes"
        )
        XCTAssertTrue(privacyDecision.shouldBlock, "TransientType/AutoGeneratedType이 붙은 확장 문구는 클립보드 히스토리에 쌓이면 안 된다")
        XCTAssertTrue(privacyDecision.isTransient)
        XCTAssertTrue(privacyDecision.isAutoGenerated)

        // 복원 후 원본 다중 아이템(PNG + RTF + 두 번째 텍스트)이 온전히 되돌아와야 한다
        XCTAssertTrue(tx.restoreIfUnchanged())
        XCTAssertEqual(mockPB.currentItems.count, 2)
        let restoredFirstEntries = mockPB.currentItems[0].entries
        XCTAssertEqual(
            restoredFirstEntries.first(where: { $0.typeRawValue == NSPasteboard.PasteboardType.png.rawValue })?.data,
            pngBytes
        )
        XCTAssertEqual(
            restoredFirstEntries.first(where: { $0.typeRawValue == NSPasteboard.PasteboardType.rtf.rawValue })?.data,
            rtfBytes
        )
        XCTAssertEqual(
            mockPB.currentItems[1].entries.first(where: { $0.typeRawValue == NSPasteboard.PasteboardType.string.rawValue })?.data,
            Data("Second item".utf8)
        )
    }

    func testPasteboardTransactionDoesNotOverwriteNewUserCopy() {
        let mockPB = InMemoryPasteboardBackend(initialItems: [
            PasteboardItemSnapshot(entries: [
                .init(typeRawValue: NSPasteboard.PasteboardType.string.rawValue, data: Data("Old".utf8))
            ])
        ])
        let tx = ExpanderPasteboardTransaction(backend: mockPB, expansionText: "Expanded")

        // 복원 지연 중 사용자가 직접 새 텍스트를 복사함
        mockPB.simulateUserCopy(items: [
            PasteboardItemSnapshot(entries: [
                .init(typeRawValue: NSPasteboard.PasteboardType.string.rawValue, data: Data("Fresh User Copy".utf8))
            ])
        ])

        XCTAssertFalse(tx.restoreIfUnchanged())
        XCTAssertEqual(mockPB.currentPlainString(), "Fresh User Copy")
    }

    func testPasteboardTransactionRestoresEmptyClipboardWhenOriginallyEmpty() {
        let mockPB = InMemoryPasteboardBackend(initialItems: [])
        let tx = ExpanderPasteboardTransaction(backend: mockPB, expansionText: "Expanded")
        XCTAssertEqual(mockPB.currentPlainString(), "Expanded")
        XCTAssertTrue(tx.restoreIfUnchanged())
        XCTAssertTrue(mockPB.currentItems.isEmpty)
    }

    // MARK: - 4. Fill-in Snippet Parser & Renderer

    func testFillInParserAndRendererWithDuplicateFieldsAndChoices() {
        let body = """
        안녕하세요 {{fill:이름}}님,
        요청: {{fill:내용|기본 메모|multiline}}
        상태: {{choice:상태|진행 중,완료,보류}}
        다시 한 번 감사합니다, {{fill:이름}}님.
        """
        XCTAssertTrue(ExpanderFillInParser.hasFillInFields(body))
        let fields = ExpanderFillInParser.parseFields(in: body)
        XCTAssertEqual(fields.count, 3)
        XCTAssertEqual(fields[0], ExpanderFillInField(label: "이름", defaultValue: "", kind: .singleLine))
        XCTAssertEqual(fields[1], ExpanderFillInField(label: "내용", defaultValue: "기본 메모", kind: .multiLine))
        XCTAssertEqual(fields[2], ExpanderFillInField(label: "상태", defaultValue: "진행 중", kind: .choice(["진행 중", "완료", "보류"])))

        let snippet = TextSnippet(trigger: ";reply", title: "회신", body: body)
        let expanded = TextExpanderMatcher.expand(
            snippet: snippet,
            fillInValues: ["이름": "김모디브", "내용": "배포 승인", "상태": "완료"]
        )
        XCTAssertTrue(expanded.text.contains("안녕하세요 김모디브님,"))
        XCTAssertTrue(expanded.text.contains("다시 한 번 감사합니다, 김모디브님."))
        XCTAssertTrue(expanded.text.contains("요청: 배포 승인"))
        XCTAssertTrue(expanded.text.contains("상태: 완료"))
        XCTAssertFalse(expanded.text.contains("{{fill:"))
        XCTAssertFalse(expanded.text.contains("{{choice:"))
    }

    func testFillInDateTokenParsingFormattingAndLegacyDateMacroCompatibility() {
        // Existing {{date}} macro must NOT be treated as a fill-in dialog field.
        XCTAssertFalse(ExpanderFillInParser.hasFillInFields("Today is {{date}}"))
        XCTAssertTrue(ExpanderFillInParser.parseFields(in: "Today is {{date}}").isEmpty)

        var components = DateComponents()
        components.year = 2027
        components.month = 3
        components.day = 15
        components.hour = 9
        components.minute = 30
        let fixedNow = Calendar(identifier: .gregorian).date(from: components)!

        let body = """
        작성일: {{date}}
        마감일: {{date:마감일}}
        회의일: {{date:회의일|yyyy/MM/dd}}
        제출일: {{fill:제출일|date}}
        결제일: {{fill:결제일|date:MM/dd/yyyy}}
        재확인 마감일: {{date:마감일}}
        """

        XCTAssertTrue(ExpanderFillInParser.hasFillInFields(body))
        let fields = ExpanderFillInParser.parseFields(in: body, now: fixedNow)
        XCTAssertEqual(fields.count, 4)
        XCTAssertEqual(fields[0], ExpanderFillInField(label: "마감일", defaultValue: "2027-03-15", kind: .date(format: "yyyy-MM-dd")))
        XCTAssertEqual(fields[1], ExpanderFillInField(label: "회의일", defaultValue: "2027/03/15", kind: .date(format: "yyyy/MM/dd")))
        XCTAssertEqual(fields[2], ExpanderFillInField(label: "제출일", defaultValue: "2027-03-15", kind: .date(format: "yyyy-MM-dd")))
        XCTAssertEqual(fields[3], ExpanderFillInField(label: "결제일", defaultValue: "03/15/2027", kind: .date(format: "MM/dd/yyyy")))

        // parseDate round-trip & invalid input handling
        let parsed = ExpanderFillInParser.parseDate("2027/03/20", format: "yyyy/MM/dd")
        XCTAssertNotNil(parsed)
        XCTAssertEqual(ExpanderFillInParser.formatDate(parsed!, format: "yyyy/MM/dd"), "2027/03/20")
        XCTAssertNil(ExpanderFillInParser.parseDate("not-a-date", format: "yyyy-MM-dd"))

        let snippet = TextSnippet(trigger: ";schedule", title: "일정", body: body)
        let expanded = TextExpanderMatcher.expand(
            snippet: snippet,
            now: fixedNow,
            fillInValues: ["마감일": "2027-03-22", "회의일": "2027/03/25", "제출일": "2027-03-29", "결제일": "04/01/2027"]
        )
        XCTAssertTrue(expanded.text.contains("작성일: 2027-03-15"))
        XCTAssertTrue(expanded.text.contains("마감일: 2027-03-22"))
        XCTAssertTrue(expanded.text.contains("재확인 마감일: 2027-03-22"))
        XCTAssertTrue(expanded.text.contains("회의일: 2027/03/25"))
        XCTAssertTrue(expanded.text.contains("제출일: 2027-03-29"))
        XCTAssertTrue(expanded.text.contains("결제일: 04/01/2027"))
        XCTAssertFalse(expanded.text.contains("{{date:"))
        XCTAssertFalse(expanded.text.contains("{{fill:"))
    }

    func testFillInDateCancelLeavesStatsUnchanged() {
        let broker = TextExpanderBroker()
        let snippet = TextSnippet(trigger: ";due", title: "마감", body: "마감: {{date:마감일}}")
        broker.updateSnippets([snippet])
        let fields = ExpanderFillInParser.parseFields(in: snippet.body)
        let req = ExpanderFillInRequest(
            snippet: snippet,
            fields: fields,
            clipboardText: "",
            triggerDeletionCount: ExpanderCharacterMetrics.triggerDeletionCount(for: snippet.trigger),
            previousAppPID: nil
        )
        broker.cancelFillIn(request: req)
        XCTAssertEqual(broker.currentSettings().totalExpansions, 0)
        XCTAssertEqual(broker.currentSettings().totalSavedKeystrokes, 0)
        XCTAssertEqual(broker.currentSnippets().first?.usageCount, 0)
    }

    // MARK: - 5. Abbreviation Conflict Detection

    func testAbbreviationConflictDetectionDuplicateAndPrefix() {
        let s1 = TextSnippet(trigger: ";m", title: "짧은 약어", body: "short")
        let s2 = TextSnippet(trigger: ";mail", title: "이메일", body: "long mail")
        let s3 = TextSnippet(trigger: ";MAIL", title: "대문자 이메일", body: "upper mail", caseSensitive: false)
        let s4 = TextSnippet(trigger: ";m", title: "비활성 약어", body: "disabled", enabled: false)
        let s5 = TextSnippet(trigger: ";unique", title: "고유 약어", body: "unique")

        let conflicts = ExpanderConflictDetector.detectConflicts(in: [s1, s2, s3, s4, s5])

        // s4(비활성)와 s5(고유)는 충돌 없음
        XCTAssertTrue(ExpanderConflictDetector.conflicts(for: s4.id, in: conflicts).isEmpty)
        XCTAssertTrue(ExpanderConflictDetector.conflicts(for: s5.id, in: conflicts).isEmpty)

        // s2 & s3: 대소문자 무시 동일 약어 충돌
        XCTAssertTrue(conflicts.contains {
            $0.kind == .duplicate &&
            (($0.primarySnippetID == s2.id && $0.secondarySnippetID == s3.id) ||
             ($0.primarySnippetID == s3.id && $0.secondarySnippetID == s2.id))
        })

        // s1(";m")이 s2(";mail")의 앞부분(prefix) 충돌 — primary는 짧은 쪽 s1
        XCTAssertTrue(conflicts.contains {
            $0.kind == .prefix &&
            $0.primarySnippetID == s1.id &&
            $0.secondarySnippetID == s2.id
        })
    }

    // MARK: - 6. Legacy JSON Backward Compatibility (COMMON.md #9)

    func testLegacyPersistedJSONDecodesWithoutDataLoss() {
        let legacyJSON = """
        {
          "snippets": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "trigger": ";legacy",
              "title": "옛 스니펫",
              "body": "옛 본문 {{date}}",
              "folder": "업무",
              "enabled": true,
              "caseSensitive": false,
              "usageCount": 42
            }
          ],
          "settings": {
            "enabled": true,
            "excludedBundleIDs": ["com.apple.Terminal"],
            "totalSavedKeystrokes": 512,
            "totalExpansions": 17
          }
        }
        """

        let broker = TextExpanderBroker()
        broker.importJSON(legacyJSON)

        let snippets = broker.currentSnippets()
        let settings = broker.currentSettings()

        XCTAssertEqual(snippets.count, 1)
        XCTAssertEqual(snippets[0].trigger, ";legacy")
        XCTAssertEqual(snippets[0].usageCount, 42)
        XCTAssertEqual(settings.enabled, true)
        XCTAssertEqual(settings.excludedBundleIDs, ["com.apple.Terminal"])
        XCTAssertEqual(settings.totalSavedKeystrokes, 512)
        XCTAssertEqual(settings.totalExpansions, 17)
        // 새로 추가된 필드는 기본값으로 안전하게 채워진다
        XCTAssertTrue(settings.respectCJKIME)
        XCTAssertEqual(settings.clipboardRestoreDelayMs, 220)
        XCTAssertEqual(snippets[0].savedCharacters, 0)
    }

    func testLegacyPersistedJSONWithoutSavedCharactersAndNegativeValueClamps() {
        let json = """
        {
          "snippets": [
            {
              "id": "33333333-3333-3333-3333-333333333333",
              "trigger": ";old",
              "title": "옛 스니펫",
              "body": "hello world",
              "usageCount": 9
            },
            {
              "id": "44444444-4444-4444-4444-444444444444",
              "trigger": ";neg",
              "title": "음수 값 방어",
              "body": "abc",
              "usageCount": -3,
              "savedCharacters": -12
            }
          ],
          "settings": {
            "enabled": true,
            "totalSavedKeystrokes": 25,
            "totalExpansions": 9
          }
        }
        """

        let broker = TextExpanderBroker()
        broker.importJSON(json)
        let snippets = broker.currentSnippets()
        XCTAssertEqual(snippets.count, 2)
        XCTAssertEqual(snippets[0].usageCount, 9)
        XCTAssertEqual(snippets[0].savedCharacters, 0)
        XCTAssertEqual(snippets[1].usageCount, 0)
        XCTAssertEqual(snippets[1].savedCharacters, 0)
    }

    func testSavedCharacterCountAndPerSnippetStatsReset() {
        XCTAssertEqual(
            ExpanderCharacterMetrics.savedCharacterCount(expandedText: "2027-01-01", triggerDeletionCount: 6),
            4
        )
        // 확장 결과가 트리거보다 짧으면 음수 대신 0으로 방어한다
        XCTAssertEqual(
            ExpanderCharacterMetrics.savedCharacterCount(expandedText: "hi", triggerDeletionCount: 6),
            0
        )

        let broker = TextExpanderBroker()
        let s1 = TextSnippet(trigger: ";greet", title: "인사", body: "안녕하세요")
        let s2 = TextSnippet(trigger: ";short", title: "축약", body: "ok")
        broker.updateSnippets([s1, s2])

        broker.recordExpansionStats(snippetID: s1.id, triggerDeletionCount: 6, expandedText: "안녕하세요. 반갑습니다.")
        broker.recordExpansionStats(snippetID: s2.id, triggerDeletionCount: 6, expandedText: "ok")

        let after = broker.currentSnippets()
        XCTAssertEqual(after[0].usageCount, 1)
        XCTAssertEqual(after[0].savedCharacters, 7)
        XCTAssertEqual(after[1].usageCount, 1)
        XCTAssertEqual(after[1].savedCharacters, 0)
        XCTAssertEqual(broker.currentSettings().totalExpansions, 2)
        XCTAssertEqual(broker.currentSettings().totalSavedKeystrokes, 7)

        // 저장 JSON에는 통계 숫자만 남고 입력/확장 결과 전용 로그 필드는 없다
        let savedJSON = broker.exportJSON()
        XCTAssertTrue(savedJSON.contains("\"savedCharacters\":7"))
        XCTAssertFalse(savedJSON.contains("반갑습니다"))

        broker.resetStats()
        let reset = broker.currentSnippets()
        XCTAssertEqual(reset[0].usageCount, 0)
        XCTAssertEqual(reset[0].savedCharacters, 0)
        XCTAssertEqual(reset[1].usageCount, 0)
        XCTAssertEqual(reset[1].savedCharacters, 0)
        XCTAssertEqual(broker.currentSettings().totalExpansions, 0)
        XCTAssertEqual(broker.currentSettings().totalSavedKeystrokes, 0)
    }

    // MARK: - 7. 10-Language Localization Parity

    func testExpanderLocalization10LanguageParity() {
        let baseKeys = Set(L10nExpanderTables.en.keys)
        XCTAssertGreaterThanOrEqual(baseKeys.count, 40)

        for lang in ResolvedLanguage.allCases {
            let table = L10nExpanderTables.table(for: lang)
            let missing = baseKeys.subtracting(table.keys)
            XCTAssertTrue(missing.isEmpty, "Missing expander l10n keys for \(lang.rawValue): \(missing.sorted())")
            for key in baseKeys {
                let value = L10nExpanderTables.t(key, lang: lang)
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    func testExpanderDateTokenLocalizesAndParsesInEveryLanguage() {
        let hasHangul: (String) -> Bool = { text in
            text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }
        }
        for lang in ResolvedLanguage.allCases {
            let insertLabel = L10nExpanderTables.t("expander.editor.insert_date", lang: lang)
            let token = L10nExpanderTables.t("expander.editor.date_token", lang: lang)
            let fields = ExpanderFillInParser.parseFields(in: token)
            XCTAssertEqual(fields.count, 1, lang.rawValue)
            XCTAssertEqual(fields.first?.kind, .date(format: ExpanderFillInParser.defaultDateFormat), lang.rawValue)
            if lang != .ko {
                XCTAssertFalse(hasHangul(insertLabel + token), lang.rawValue)
            }
        }
    }
}
