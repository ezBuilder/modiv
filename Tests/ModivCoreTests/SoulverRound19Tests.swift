import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class SoulverRound19Tests: XCTestCase {

    // MARK: - 1. Calculation Accuracy (Precedence, Parens, Negatives, Percent, Commas, Decimal, Rounding, Units, Errors)

    func testPrecedenceParenthesesAndNegatives() {
        let engine = SmartMathEngine()
        let sheet = """
        2 + 3 * 4
        (2 + 3) * 4
        2 ^ 3 ^ 2
        -2 ^ 2
        (-2) ^ 2
        2 ^ -3
        -((3 + 4) * -2)
        --5 + -3
        """
        let ev = engine.evaluateSheet(content: sheet)
        XCTAssertEqual(ev.lines[0].numericValue ?? -1, 14, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[1].numericValue ?? -1, 20, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[2].numericValue ?? -1, 512, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[3].numericValue ?? 0, -4, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[4].numericValue ?? 0, 4, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[5].numericValue ?? 0, 0.125, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[6].numericValue ?? 0, 14, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[7].numericValue ?? 0, 2, accuracy: 1e-9)
    }

    func testDecimalPrecisionAndMonetaryRounding() {
        let engine = SmartMathEngine()
        let sheet = """
        0.1 + 0.2
        0.1 + 0.2 - 0.3
        1.005 * 100
        1,234,567 + 2,345.67
        10,000원 -> USD
        199 USD to KRW
        """
        let ev = engine.evaluateSheet(content: sheet)
        XCTAssertEqual(ev.lines[0].formatted, "0.3")
        XCTAssertEqual(ev.lines[1].formatted, "0")
        XCTAssertEqual(ev.lines[2].formatted, "100.5")
        XCTAssertEqual(ev.lines[3].formatted, "1,236,912.67")
        // 10,000 / 1400 = 7.142857... -> rounded to 2 decimals: 7.14 USD
        XCTAssertEqual(ev.lines[4].formatted, "7.14 USD")
        XCTAssertEqual(ev.lines[4].numericValue ?? 0, 7.14, accuracy: 1e-6)
        // 199 * 1400 = 278,600 KRW (0 decimals)
        XCTAssertEqual(ev.lines[5].formatted, "278,600 KRW")
    }

    func testPercentagesAllForms() {
        let engine = SmartMathEngine()
        let sheet = """
        100 + 10%
        100 - 15%
        100 + 20% + 10%
        20% of 500
        15% off 200
        10% on 200
        50 as % of 200
        80,000에서 15% 할인
        80,000에서 15% 추가
        50,000의 20%
        """
        let ev = engine.evaluateSheet(content: sheet)
        XCTAssertEqual(ev.lines[0].numericValue ?? 0, 110, accuracy: 1e-6)
        XCTAssertEqual(ev.lines[1].numericValue ?? 0, 85, accuracy: 1e-6)
        XCTAssertEqual(ev.lines[2].numericValue ?? 0, 132, accuracy: 1e-6)
        XCTAssertEqual(ev.lines[3].numericValue ?? 0, 100, accuracy: 1e-6)
        XCTAssertEqual(ev.lines[4].numericValue ?? 0, 170, accuracy: 1e-6)
        XCTAssertEqual(ev.lines[5].numericValue ?? 0, 220, accuracy: 1e-6)
        XCTAssertEqual(ev.lines[6].formatted, "25%")
        XCTAssertEqual(ev.lines[7].numericValue ?? 0, 68_000, accuracy: 1e-6)
        XCTAssertEqual(ev.lines[8].numericValue ?? 0, 92_000, accuracy: 1e-6)
        XCTAssertEqual(ev.lines[9].numericValue ?? 0, 10_000, accuracy: 1e-6)
    }

    func testUnitsLargeNumbersAndErrors() {
        let engine = SmartMathEngine()
        let sheet = """
        (10 + 22)평 to m2
        -40 C to F
        10 kg to km
        10 / 0
        1 + * 2
        (1 + 2
        sqrt(-4)
        10 ^ 30 * 2
        10 ^ 400
        오늘 장보기 메모
        1,,2 + 3
        """
        let ev = engine.evaluateSheet(content: sheet)
        XCTAssertEqual(ev.lines[0].numericValue ?? 0, 105.7851, accuracy: 0.01)
        XCTAssertEqual(ev.lines[1].numericValue ?? 0, -40, accuracy: 1e-6)
        XCTAssertEqual(ev.lines[2].error, .incompatibleUnits)
        XCTAssertNil(ev.lines[2].numericValue)
        XCTAssertEqual(ev.lines[3].error, .divisionByZero)
        XCTAssertNil(ev.lines[3].numericValue)
        XCTAssertEqual(ev.lines[4].error, .syntaxError)
        XCTAssertEqual(ev.lines[5].error, .syntaxError)
        XCTAssertEqual(ev.lines[6].error, .domainError)
        XCTAssertNotNil(ev.lines[7].numericValue)
        XCTAssertFalse(ev.lines[7].formatted.isEmpty)
        XCTAssertEqual(ev.lines[8].error, .overflow)
        // Plain prose note: no error, no bogus number
        XCTAssertEqual(ev.lines[9].kind, .noteText)
        XCTAssertNil(ev.lines[9].numericValue)
        XCTAssertNil(ev.lines[9].error)
        // Malformed comma number -> syntax error
        XCTAssertEqual(ev.lines[10].error, .syntaxError)
    }

    // MARK: - 2. Line References, Variables, Subtotals, Totals, Averages & Cycle Detection

    func testLineReferencesSubtotalsTotalsAndAverages() {
        let engine = SmartMathEngine()
        let sheet = """
        # 섹션 A
        100
        200
        소계

        # 섹션 B
        300
        @2 + 50
        prev + 50
        subtotal
        합계
        평균
        sum(line2:line3)
        """
        let ev = engine.evaluateSheet(content: sheet)
        // Line 1: # 섹션 A
        // Line 2 (idx 1): 100
        // Line 3 (idx 2): 200
        // Line 4 (idx 3): 소계 = 300
        XCTAssertEqual(ev.lines[3].numericValue ?? 0, 300, accuracy: 1e-6)
        XCTAssertEqual(ev.lines[3].kind, .subtotal)
        // Line 7 (idx 6): 300
        // Line 8 (idx 7): @2 + 50 = 100 + 50 = 150
        XCTAssertEqual(ev.lines[7].numericValue ?? 0, 150, accuracy: 1e-6)
        // Line 9 (idx 8): prev + 50 = 200
        XCTAssertEqual(ev.lines[8].numericValue ?? 0, 200, accuracy: 1e-6)
        // Line 10 (idx 9): subtotal of section B = 300 + 150 + 200 = 650
        XCTAssertEqual(ev.lines[9].numericValue ?? 0, 650, accuracy: 1e-6)
        // Line 11 (idx 10): 합계 (excluding summary lines!) = 100 + 200 + 300 + 150 + 200 = 950
        XCTAssertEqual(ev.lines[10].numericValue ?? 0, 950, accuracy: 1e-6)
        XCTAssertEqual(ev.lines[10].kind, .total)
        // Line 12 (idx 11): 평균 = 950 / 5 = 190
        XCTAssertEqual(ev.lines[11].numericValue ?? 0, 190, accuracy: 1e-6)
        XCTAssertEqual(ev.lines[11].kind, .average)
        // Line 13 (idx 12): sum(line2:line3) = 100 + 200 = 300
        XCTAssertEqual(ev.lines[12].numericValue ?? 0, 300, accuracy: 1e-6)
    }

    func testStableLineReferenceRewritingOnInsertAndDelete() {
        let initial = """
        100
        200
        @1 + line2 + 줄2
        online2 = 5
        # @1 comment untouched
        """

        // Insert a new line at index 0 (before line 1)
        let afterInsert = SmartCalcLineRefRewriter.insertLine(in: initial, at: 0, text: "# Header")
        let insertedLines = afterInsert.components(separatedBy: .newlines)
        XCTAssertEqual(insertedLines[0], "# Header")
        XCTAssertEqual(insertedLines[3], "@2 + line3 + 줄3")
        // Identifier containing "line2" as substring must NOT be corrupted
        XCTAssertEqual(insertedLines[4], "online2 = 5")
        // Comment line must NOT be rewritten
        XCTAssertEqual(insertedLines[5], "# @1 comment untouched")

        // Evaluate after insert: still produces 100 + 200 + 200 = 500!
        let engine = SmartMathEngine()
        let evAfterInsert = engine.evaluateSheet(content: afterInsert)
        XCTAssertEqual(evAfterInsert.lines[3].numericValue ?? 0, 500, accuracy: 1e-6)

        // Delete line at index 0 ("# Header") -> shifts back cleanly
        let afterDeleteHeader = SmartCalcLineRefRewriter.deleteLine(in: afterInsert, at: 0)
        XCTAssertEqual(afterDeleteHeader.components(separatedBy: .newlines)[2], "@1 + line2 + 줄2")

        // Delete referenced line at index 1 ("200") -> does NOT silently point to next line!
        let afterDeleteReferenced = SmartCalcLineRefRewriter.deleteLine(in: initial, at: 1)
        XCTAssertEqual(afterDeleteReferenced.components(separatedBy: .newlines)[1], "@1 + @missing + @missing")
        let evBroken = engine.evaluateSheet(content: afterDeleteReferenced)
        XCTAssertEqual(evBroken.lines[1].error, .danglingLineReference)
        XCTAssertNil(evBroken.lines[1].numericValue)

        // Freeform editor diff rewriter (inserting a line in the middle)
        let freeformOld = "10\n20\n@2 * 3"
        let freeformNew = "10\n# note\n20\n@2 * 3"
        let adjusted = SmartCalcLineRefRewriter.adjustReferences(oldContent: freeformOld, newContent: freeformNew)
        XCTAssertEqual(adjusted, "10\n# note\n20\n@3 * 3")
    }

    func testCircularReferenceDetectionDoesNotHang() {
        let engine = SmartMathEngine()
        let sheet = """
        @1 + 1
        a = b + 10
        b = a + 10
        @5 + 1
        @4 + 1
        x = 10
        x = x + 5
        """
        let ev = engine.evaluateSheet(content: sheet)
        XCTAssertEqual(ev.lines[0].error, .circularReference)
        XCTAssertEqual(ev.lines[1].error, .circularReference)
        XCTAssertEqual(ev.lines[2].error, .circularReference)
        XCTAssertEqual(ev.lines[3].error, .circularReference)
        XCTAssertEqual(ev.lines[4].error, .circularReference)
        // Imperative reassignment of previously defined variable still works cleanly
        XCTAssertEqual(ev.lines[5].numericValue ?? 0, 10, accuracy: 1e-6)
        XCTAssertEqual(ev.lines[6].numericValue ?? 0, 15, accuracy: 1e-6)
        XCTAssertNil(ev.lines[6].error)
    }

    // MARK: - 3. Multi-Note CRUD, Undo Delete, Search, Offline FX, Legacy Migration & Headless Vault

    func testMultiNoteCreateRenameDeleteUndoAndSearch() {
        let engine = SmartMathEngine()
        var persistedSnapshots: [String] = []
        engine.onPersistSheets = { json in
            persistedSnapshots.append(json)
        }

        let created = engine.createSheet(title: "Q4 Travel", content: "hotel = 250000\nflight = 420000\nhotel + flight")
        XCTAssertEqual(engine.selectedSheetID(), created.id)
        XCTAssertTrue(engine.renameSheet(id: created.id, title: "Q4 Business Trip"))
        XCTAssertEqual(engine.currentSheets().first(where: { $0.id == created.id })?.title, "Q4 Business Trip")

        // Search by title and content
        let titleHits = engine.searchSheets(query: "business")
        XCTAssertEqual(titleHits.count, 1)
        XCTAssertTrue(titleHits[0].titleMatched)

        let contentHits = engine.searchSheets(query: "flight")
        XCTAssertEqual(contentHits.count, 1)
        XCTAssertFalse(contentHits[0].matchedLines.isEmpty)

        // Delete + Undo restores exact note at original index
        let countBeforeDelete = engine.currentSheets().count
        let deleted = engine.deleteSheet(id: created.id)
        XCTAssertNotNil(deleted)
        XCTAssertEqual(engine.currentSheets().count, countBeforeDelete - 1)
        XCTAssertTrue(engine.canUndoDelete())

        let restored = engine.undoLastDelete()
        XCTAssertEqual(restored?.id, created.id)
        XCTAssertEqual(restored?.title, "Q4 Business Trip")
        XCTAssertEqual(engine.currentSheets().count, countBeforeDelete)
        XCTAssertFalse(engine.canUndoDelete())
        XCTAssertFalse(persistedSnapshots.isEmpty)
    }

    func testLegacyFormatMigrationAndOfflineFXPersistence() throws {
        // 1) Legacy v1 [CalcSheet] JSON array
        let legacyArrayJSON = """
        [
          {
            "id": "11111111-1111-1111-1111-111111111111",
            "title": "Old Budget",
            "content": "100 + 200",
            "updatedAt": 0
          }
        ]
        """
        let engineV1 = SmartMathEngine()
        engineV1.importSheetsJSON(legacyArrayJSON)
        XCTAssertEqual(engineV1.currentSheets().count, 1)
        XCTAssertEqual(engineV1.currentSheets()[0].title, "Old Budget")
        XCTAssertEqual(engineV1.currentSheets()[0].content, "100 + 200")

        // 2) Legacy single-object JSON
        let legacySingleJSON = #"{"content": "500 * 2"}"#
        let engineSingle = SmartMathEngine()
        engineSingle.importSheetsJSON(legacySingleJSON, defaultFirstTitle: "Migrated First")
        XCTAssertEqual(engineSingle.currentSheets().count, 1)
        XCTAssertEqual(engineSingle.currentSheets()[0].title, "Migrated First")
        XCTAssertEqual(engineSingle.currentSheets()[0].content, "500 * 2")

        // 3) Legacy plain-text note -> migrated directly into first note
        let legacyPlainText = "월세 = 850000\n관리비 = 120000\n월세 + 관리비"
        let enginePlain = SmartMathEngine()
        enginePlain.importSheetsJSON(legacyPlainText, defaultFirstTitle: "Legacy Note")
        XCTAssertEqual(enginePlain.currentSheets().count, 1)
        XCTAssertEqual(enginePlain.currentSheets()[0].title, "Legacy Note")
        XCTAssertEqual(enginePlain.currentSheets()[0].content, legacyPlainText)
        let ev = enginePlain.evaluateSheet(content: enginePlain.currentSheets()[0].content)
        XCTAssertEqual(ev.lines[2].numericValue ?? 0, 970_000, accuracy: 1e-6)

        // 4) Offline FX custom rate + v2 snapshot round-trip + Headless Vault persistence
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-soulver-r19-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let vault = try VaultStorage(rootURL: tmpDir)
        let engineHeadless = SmartMathEngine()
        engineHeadless.onPersistSheets = { json in
            try? vault.setKV(pluginID: FlagshipCatalog.soulverID, key: "soulver_sheets_json", value: json)
        }
        engineHeadless.updateRate(currency: "KRW", perUSD: 1500.0)
        XCTAssertTrue(engineHeadless.hasCustomRates())
        let fxEval = engineHeadless.evaluateSheet(content: "10 USD to KRW")
        XCTAssertEqual(fxEval.lines[0].numericValue ?? 0, 15_000, accuracy: 1e-6)

        let savedJSON = try XCTUnwrap(vault.getKV(pluginID: FlagshipCatalog.soulverID, key: "soulver_sheets_json"))
        let reloaded = SmartMathEngine()
        reloaded.importSheetsJSON(savedJSON)
        XCTAssertTrue(reloaded.hasCustomRates())
        XCTAssertEqual(reloaded.currentRates()["KRW"] ?? 0, 1500.0, accuracy: 1e-6)

        reloaded.resetRatesToDefault()
        XCTAssertFalse(reloaded.hasCustomRates())
        XCTAssertEqual(reloaded.ratesReferenceDate(), SmartMathEngine.defaultRatesReferenceDate)
    }

    // MARK: - 4. 10-Language Localization Parity

    func testSoulverTenLanguageLocalizationParity() {
        let baseKeys = Set(L10nSoulverTables.enTable.keys)
        XCTAssertFalse(baseKeys.isEmpty)
        for key in baseKeys {
            XCTAssertTrue(key.hasPrefix("soulver."), "Key must start with soulver.: \(key)")
        }

        for lang in ResolvedLanguage.allCases {
            let table = L10nSoulverTables.table(for: lang)
            XCTAssertEqual(Set(table.keys), baseKeys, "Missing or extra keys for \(lang.rawValue)")
            for (k, v) in table {
                XCTAssertFalse(v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(lang.rawValue).\(k)")
            }
            // Verify wired through L10n.t
            XCTAssertEqual(L10n.t("soulver.title", lang: lang), table["soulver.title"])
            for err in CalcLineError.allCases {
                XCTAssertNotEqual(L10n.t(err.localizationKey, lang: lang), err.localizationKey)
            }
        }
    }

    // MARK: - 5. Unified Unit-Aware Aggregation (Same, Compatible, Incompatible & Unitless)

    func testUnitAwareAggregationSameAndCompatibleUnits() {
        let engine = SmartMathEngine()

        // 1) Same-unit aggregation (KRW)
        let sameUnitSheet = """
        100 KRW
        200 KRW
        subtotal
        total
        avg
        sum(line1:line2)
        avg(line1:line2)
        min(line1:line2)
        max(line1:line2)
        """
        let sameEv = engine.evaluateSheet(content: sameUnitSheet)
        XCTAssertNil(sameEv.summaryError)
        XCTAssertEqual(sameEv.lines[2].formatted, "300 KRW")
        XCTAssertEqual(sameEv.lines[2].unitLabel, "KRW")
        XCTAssertEqual(sameEv.lines[3].formatted, "300 KRW")
        XCTAssertEqual(sameEv.lines[4].formatted, "150 KRW")
        XCTAssertEqual(sameEv.lines[5].formatted, "300 KRW")
        XCTAssertEqual(sameEv.lines[6].formatted, "150 KRW")
        XCTAssertEqual(sameEv.lines[7].formatted, "100 KRW")
        XCTAssertEqual(sameEv.lines[8].formatted, "200 KRW")
        XCTAssertEqual(sameEv.grandTotalFormatted, "1,050 KRW")
        XCTAssertEqual(sameEv.summaryUnitLabel, "KRW")

        // 2) Compatible length units: km + m -> converts to km and attaches unit
        let lengthSheet = """
        1 km
        500 m
        1 km + 500 m
        subtotal
        total
        avg
        sum(line1:line2)
        avg(line1:line2)
        min(line1:line2)
        max(line1:line2)
        """
        let lenEv = engine.evaluateSheet(content: lengthSheet)
        XCTAssertNil(lenEv.summaryError)
        XCTAssertEqual(lenEv.lines[2].formatted, "1.5 km")
        XCTAssertEqual(lenEv.lines[2].numericValue ?? 0, 1.5, accuracy: 1e-6)
        XCTAssertEqual(lenEv.lines[3].formatted, "3 km") // 1 + 0.5 + 1.5
        XCTAssertEqual(lenEv.lines[6].formatted, "1.5 km")
        XCTAssertEqual(lenEv.lines[7].formatted, "0.75 km")
        XCTAssertEqual(lenEv.lines[8].formatted, "0.5 km")
        XCTAssertEqual(lenEv.lines[9].formatted, "1 km")
        XCTAssertEqual(lenEv.summaryUnitLabel, "km")

        // 3) Compatible currencies: USD + KRW (default 1400 KRW/USD -> 14,000 KRW = 10 USD)
        let fxSheet = """
        10 USD
        14,000 KRW
        10 USD + 14,000 KRW
        sum(line1:line2)
        avg(line1:line2)
        min(line1:line2)
        max(line1:line2)
        """
        let fxEv = engine.evaluateSheet(content: fxSheet)
        XCTAssertNil(fxEv.summaryError)
        XCTAssertEqual(fxEv.lines[2].formatted, "20.00 USD")
        XCTAssertEqual(fxEv.lines[3].formatted, "20.00 USD")
        XCTAssertEqual(fxEv.lines[4].formatted, "10.00 USD")
        XCTAssertEqual(fxEv.lines[5].formatted, "10.00 USD")
        XCTAssertEqual(fxEv.lines[6].formatted, "10.00 USD")
        XCTAssertEqual(fxEv.summaryUnitLabel, "USD")

        // 4) Compatible data units: 1 TB + 512 GB = 1.5 TB
        let dataSheet = """
        1 TB
        512 GB
        subtotal
        """
        let dataEv = engine.evaluateSheet(content: dataSheet)
        XCTAssertNil(dataEv.summaryError)
        XCTAssertEqual(dataEv.lines[2].formatted, "1.5 TB")
        XCTAssertEqual(dataEv.grandTotalFormatted, "1.5 TB")
    }

    func testIncompatibleUnitsRejectAggregationAndStudioSample() {
        let engine = SmartMathEngine()

        // Repro of the studio sheet that previously summed unitless + KRW + m2 into 2,860,706.085124
        let studioSample = """
        # 고정 지출 (Fixed)
        월세 = 850,000
        관리비 = 180,000
        식비 = 420,000
        소계
        # 할인 · 환율 · 단위
        120,000에서 15% 할인
        0.1 + 0.2
        199 USD to KRW
        32평 to m2
        @2 + @3
        합계
        평균
        sum(line7:line10)
        avg(line7:line10)
        min(line7:line10)
        max(line7:line10)
        """
        let ev = engine.evaluateSheet(content: studioSample)
        // First section subtotal (unitless only) still succeeds: 850,000 + 180,000 + 420,000 = 1,450,000
        XCTAssertEqual(ev.lines[4].numericValue ?? 0, 1_450_000, accuracy: 1e-6)
        XCTAssertNil(ev.lines[4].error)
        // Total / avg / range functions across KRW + m2 must fail with .incompatibleUnits (no number)
        XCTAssertEqual(ev.lines[11].error, .incompatibleUnits)
        XCTAssertNil(ev.lines[11].numericValue)
        XCTAssertEqual(ev.lines[12].error, .incompatibleUnits)
        XCTAssertNil(ev.lines[12].numericValue)
        XCTAssertEqual(ev.lines[13].error, .incompatibleUnits)
        XCTAssertNil(ev.lines[13].numericValue)
        XCTAssertEqual(ev.lines[14].error, .incompatibleUnits)
        XCTAssertNil(ev.lines[14].numericValue)
        XCTAssertEqual(ev.lines[15].error, .incompatibleUnits)
        XCTAssertNil(ev.lines[15].numericValue)
        XCTAssertEqual(ev.lines[16].error, .incompatibleUnits)
        XCTAssertNil(ev.lines[16].numericValue)

        // Sheet-level grandTotal & average must also report .incompatibleUnits (no bogus number)
        XCTAssertEqual(ev.summaryError, .incompatibleUnits)
        XCTAssertNil(ev.grandTotalValue)
        XCTAssertNil(ev.averageValue)
        XCTAssertNil(ev.grandTotalFormatted)
        XCTAssertNil(ev.averageFormatted)

        // Markdown export must not emit a bogus numeric grand total
        let md = engine.exportMarkdown(sheet: CalcSheet(title: "Budget", content: studioSample))
        XCTAssertFalse(md.contains("2,860,706"))
        XCTAssertTrue(md.contains("incompatible"))

        // Direct binary +/- with incompatible units must also fail
        let directEv = engine.evaluateSheet(content: "100 KRW + 32평\n1 km + 5 kg\n10 m2 - 3 s")
        XCTAssertEqual(directEv.lines[0].error, .incompatibleUnits)
        XCTAssertEqual(directEv.lines[1].error, .incompatibleUnits)
        XCTAssertEqual(directEv.lines[2].error, .incompatibleUnits)
    }

    func testUnitlessPlusUnitMatchesAcrossOperatorAndAggregations() {
        let engine = SmartMathEngine()
        // Same rule as `+`: unitless + unit adopts the unit
        let sheet = """
        380,000
        45000 JPY to KRW
        @1 + @2
        합계
        sum(line1:line2)
        """
        let ev = engine.evaluateSheet(content: sheet)
        XCTAssertNil(ev.summaryError)
        let addVal = try? XCTUnwrap(ev.lines[2].numericValue)
        let expectedKRW = 380_000.0 + (45_000.0 / 152.0 * 1400.0).rounded()
        XCTAssertEqual(addVal ?? 0, expectedKRW, accuracy: 1.0)
        XCTAssertEqual(ev.lines[2].unitLabel, "KRW")
        XCTAssertEqual(ev.lines[4].formatted, ev.lines[2].formatted)
        XCTAssertEqual(ev.lines[4].unitLabel, "KRW")
        XCTAssertEqual(ev.summaryUnitLabel, "KRW")
        XCTAssertTrue((ev.grandTotalFormatted ?? "").hasSuffix(" KRW"))
    }

    // MARK: - 6. Financial Functions (Compound, Loan Payment, ROI & Edge Cases)

    func testFinancialFunctionsAndEdgeCases() {
        let engine = SmartMathEngine()
        let sheet = """
        compound(1000, 5%, 10)
        compound(1000, 5%, 10, 12)
        fv(1000 USD, 0%, 10)
        compound(1000, 10%, 0)
        pmt(100000000 KRW, 5%, 360)
        pmt(12000, 0%, 12)
        loan(1000, 5%, 0)
        mortgage(1000, -5%, 12)
        roi(1000, 1250)
        roi(1000 USD, 1400000 KRW)
        roi(1000, 0)
        roi(0, 100)
        roi(-100, 100)
        roi(1000 USD, 50 kg)
        compound(-100, 5%, 10)
        compound(1000, 100%, 2000)
        pmt(100000, 100%, 20000)
        compound(1000, 5%)
        """
        let ev = engine.evaluateSheet(content: sheet)
        // 1) Compound annual & monthly
        XCTAssertEqual(ev.lines[0].numericValue ?? 0, 1628.894626777442, accuracy: 1e-4)
        XCTAssertEqual(ev.lines[1].numericValue ?? 0, 1647.00949769028, accuracy: 1e-4)
        // 2) 0% rate & 0 periods preserve principal & unit
        XCTAssertEqual(ev.lines[2].formatted, "1,000.00 USD")
        XCTAssertEqual(ev.lines[3].numericValue ?? 0, 1000, accuracy: 1e-9)
        // 3) Loan monthly payment (5% annual, 360 months) & 0% rate exact division
        XCTAssertEqual(ev.lines[4].numericValue ?? 0, 536_821.623, accuracy: 1.0)
        XCTAssertEqual(ev.lines[4].unitLabel, "KRW")
        XCTAssertEqual(ev.lines[5].numericValue ?? 0, 1000, accuracy: 1e-9)
        // 4) Loan 0 period & negative rate -> domainError
        XCTAssertEqual(ev.lines[6].error, .domainError)
        XCTAssertEqual(ev.lines[7].error, .domainError)
        // 5) ROI (plain, cross-currency FX, 100% loss, edge errors)
        XCTAssertEqual(ev.lines[8].formatted, "25%")
        XCTAssertEqual(ev.lines[9].formatted, "0%")
        XCTAssertEqual(ev.lines[10].formatted, "-100%")
        XCTAssertEqual(ev.lines[11].error, .divisionByZero)
        XCTAssertEqual(ev.lines[12].error, .domainError)
        XCTAssertEqual(ev.lines[13].error, .incompatibleUnits)
        // 6) Negative principal, overflow & arity errors
        XCTAssertEqual(ev.lines[14].error, .domainError)
        XCTAssertEqual(ev.lines[15].error, .overflow)
        XCTAssertEqual(ev.lines[16].error, .overflow)
        XCTAssertEqual(ev.lines[17].error, .syntaxError)
    }
}
