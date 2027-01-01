import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class SoulverScrubberTests: XCTestCase {

    // MARK: - 1. Range Detection

    func testDetectIntegerDecimalGroupingAndNegative() {
        let note = """
        price = 850,000
        ratio = 0.25
        delta = -12,345.50
        sub = 100 - 50
        tight = 100-50
        cmp = if score >= -10 then 1 else 0
        """
        let ns = note as NSString

        let m1 = SmartMathNumberScrubber.findNumber(in: note, atUTF16Index: ns.range(of: "850,000").location + 3)
        XCTAssertEqual(m1?.rawText, "850,000")
        XCTAssertEqual(m1?.value ?? 0, 850000, accuracy: 1e-9)
        XCTAssertEqual(m1?.decimalPlaces, 0)
        XCTAssertEqual(m1?.usesGrouping, true)

        let m2 = SmartMathNumberScrubber.findNumber(in: note, atUTF16Index: ns.range(of: "0.25").location + 1)
        XCTAssertEqual(m2?.rawText, "0.25")
        XCTAssertEqual(m2?.value ?? 0, 0.25, accuracy: 1e-9)
        XCTAssertEqual(m2?.decimalPlaces, 2)
        XCTAssertEqual(m2?.usesGrouping, false)

        let m3 = SmartMathNumberScrubber.findNumber(in: note, atUTF16Index: ns.range(of: "-12,345.50").location)
        XCTAssertEqual(m3?.rawText, "-12,345.50")
        XCTAssertEqual(m3?.value ?? 0, -12345.5, accuracy: 1e-9)
        XCTAssertEqual(m3?.decimalPlaces, 2)
        XCTAssertEqual(m3?.usesGrouping, true)

        // Binary subtraction: leading `-` must NOT be captured as part of `50`
        let subLine = "sub = 100 - 50"
        let subHit = SmartMathNumberScrubber.findNumber(in: subLine, atUTF16Index: (subLine as NSString).range(of: "50").location)
        XCTAssertEqual(subHit?.rawText, "50")
        XCTAssertEqual(subHit?.value ?? 0, 50, accuracy: 1e-9)

        let tightLine = "tight = 100-50"
        let tightHit = SmartMathNumberScrubber.findNumber(in: tightLine, atUTF16Index: (tightLine as NSString).range(of: "50").location)
        XCTAssertEqual(tightHit?.rawText, "50")
        XCTAssertEqual(tightHit?.value ?? 0, 50, accuracy: 1e-9)

        // Unary minus after comparison operator
        let cmpLine = "cmp = if score >= -10 then 1 else 0"
        let cmpHit = SmartMathNumberScrubber.findNumber(in: cmpLine, atUTF16Index: (cmpLine as NSString).range(of: "-10").location + 1)
        XCTAssertEqual(cmpHit?.rawText, "-10")
        XCTAssertEqual(cmpHit?.value ?? 0, -10, accuracy: 1e-9)
    }

    func testPreserveUnitNotationOutsideMatchRange() {
        let samples: [(String, String, String)] = [
            ("32평 to m2", "32", "평"),
            ("35,000원 -> USD", "35,000", "원"),
            ("199 USD to KRW", "199", " USD"),
            ("100 km to mile", "100", " km"),
            ("prev + 10%", "10", "%"),
            ("-12.5%", "-12.5", "%")
        ]

        for (line, expectedRaw, expectedUnit) in samples {
            let loc = (line as NSString).range(of: expectedRaw).location
            let match = SmartMathNumberScrubber.findNumber(in: line, atUTF16Index: loc)
            XCTAssertEqual(match?.rawText, expectedRaw, "line: \(line)")
            XCTAssertEqual(match?.unitSuffix, expectedUnit, "line: \(line)")
        }
    }

    func testSkipCommentsLineRefsAndIdentifiers() {
        let lineComment = "# 2026년 예산"
        XCTAssertNil(SmartMathNumberScrubber.findNumber(in: lineComment, atUTF16Index: 3))

        let lineRef = "@1 + @12"
        XCTAssertNil(SmartMathNumberScrubber.findNumber(in: lineRef, atUTF16Index: 1))
        XCTAssertNil(SmartMathNumberScrubber.findNumber(in: lineRef, atUTF16Index: 6))

        let identDigits = "line1 + 줄2 + 84 m2 + var_3"
        let ns = identDigits as NSString
        XCTAssertNil(SmartMathNumberScrubber.findNumber(in: identDigits, atUTF16Index: ns.range(of: "1").location))
        XCTAssertNil(SmartMathNumberScrubber.findNumber(in: identDigits, atUTF16Index: ns.range(of: "2").location))
        XCTAssertEqual(SmartMathNumberScrubber.findNumber(in: identDigits, atUTF16Index: ns.range(of: "84").location)?.rawText, "84")
        XCTAssertNil(SmartMathNumberScrubber.findNumber(in: identDigits, atUTF16Index: ns.range(of: "m2").location + 1))
        XCTAssertNil(SmartMathNumberScrubber.findNumber(in: identDigits, atUTF16Index: ns.range(of: "var_3").location + 4))
    }

    // MARK: - 2. Value Calculation & Formatting

    func testStepSizeAndValueCalculationNoDrift() {
        XCTAssertEqual(SmartMathNumberScrubber.stepSize(decimalPlaces: 0), 1.0, accuracy: 1e-12)
        XCTAssertEqual(SmartMathNumberScrubber.stepSize(decimalPlaces: 1), 0.1, accuracy: 1e-12)
        XCTAssertEqual(SmartMathNumberScrubber.stepSize(decimalPlaces: 2), 0.01, accuracy: 1e-12)

        // Small jitter below 1 step stays at base value
        XCTAssertEqual(SmartMathNumberScrubber.computeValue(baseValue: 100, deltaX: 5.9, decimalPlaces: 0), 100, accuracy: 1e-12)
        XCTAssertEqual(SmartMathNumberScrubber.computeValue(baseValue: 100, deltaX: -5.9, decimalPlaces: 0), 100, accuracy: 1e-12)

        // Positive and negative steps
        XCTAssertEqual(SmartMathNumberScrubber.computeValue(baseValue: 100, deltaX: 18, decimalPlaces: 0), 103, accuracy: 1e-12)
        XCTAssertEqual(SmartMathNumberScrubber.computeValue(baseValue: 100, deltaX: -24, decimalPlaces: 0), 96, accuracy: 1e-12)

        // Decimal precision without IEEE-754 noise (0.1 + 0.2 == 0.3)
        XCTAssertEqual(SmartMathNumberScrubber.computeValue(baseValue: 0.1, deltaX: 12, decimalPlaces: 1), 0.3, accuracy: 1e-12)

        // Returning to deltaX 0 restores exact base value
        XCTAssertEqual(SmartMathNumberScrubber.computeValue(baseValue: -12.34, deltaX: 0, decimalPlaces: 2), -12.34, accuracy: 1e-12)
    }

    func testFormatPreservesDecimalsGroupingAndSign() {
        XCTAssertEqual(SmartMathNumberScrubber.formatValue(1234, decimalPlaces: 0, usesGrouping: true), "1,234")
        XCTAssertEqual(SmartMathNumberScrubber.formatValue(1234, decimalPlaces: 0, usesGrouping: false), "1234")
        XCTAssertEqual(SmartMathNumberScrubber.formatValue(1234.5, decimalPlaces: 2, usesGrouping: true), "1,234.50")
        XCTAssertEqual(SmartMathNumberScrubber.formatValue(-5, decimalPlaces: 2, usesGrouping: false), "-5.00")
        XCTAssertEqual(SmartMathNumberScrubber.formatValue(-0.0, decimalPlaces: 0, usesGrouping: false), "0")
        XCTAssertEqual(SmartMathNumberScrubber.formatValue(-0.00001, decimalPlaces: 2, usesGrouping: false), "0.00")
    }

    // MARK: - 3. Apply Scrub & Engine Recalculation

    func testApplyingScrubUpdatesRangeAndRecalculatesSheet() {
        let sheet = """
        price = 1,000원
        total = price * 2
        """
        let ns = sheet as NSString
        let idx = ns.range(of: "1,000").location + 2
        guard let match = SmartMathNumberScrubber.findNumber(in: sheet, atUTF16Index: idx) else {
            return XCTFail("Expected match for 1,000")
        }

        // Drag left 1 step: 1,000 -> 999 (length shrinks from 5 to 3)
        guard let down = SmartMathNumberScrubber.applyingScrub(in: sheet, match: match, deltaX: -6) else {
            return XCTFail("Expected scrub result")
        }
        XCTAssertEqual(down.replacement, "999")
        XCTAssertTrue(down.text.contains("price = 999원"))
        XCTAssertEqual(down.updatedRange.length, 3)

        // Drag right 2 steps: 1,000 -> 1,002 (keeps grouping comma & unit)
        guard let up = SmartMathNumberScrubber.applyingScrub(in: sheet, match: match, deltaX: 12) else {
            return XCTFail("Expected scrub result")
        }
        XCTAssertEqual(up.replacement, "1,002")
        XCTAssertTrue(up.text.contains("price = 1,002원"))

        let engine = SmartMathEngine()
        let before = engine.evaluateSheet(content: sheet)
        let after = engine.evaluateSheet(content: up.text)
        XCTAssertEqual(before.lines[1].numericValue ?? -1, 2000, accuracy: 1e-9)
        XCTAssertEqual(after.lines[1].numericValue ?? -1, 2004, accuracy: 1e-9)
    }

    func testLocalizationKeysPresentInAll10Languages() {
        let keys = ["soulver.scrubber.hint", "soulver.scrubber.undo_action"]
        for lang in ResolvedLanguage.allCases {
            let table = L10nSoulverTables.table(for: lang)
            for key in keys {
                let value = table[key]
                XCTAssertNotNil(value, "Missing \(key) for \(lang)")
                XCTAssertFalse(value?.isEmpty ?? true, "Empty \(key) for \(lang)")
            }
        }
    }
}
