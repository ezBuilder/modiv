import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class SoulverConditionalTests: XCTestCase {

    // MARK: - 1. Basic if/then/else & All Comparison Operators

    func testAllComparisonOperators() {
        let engine = SmartMathEngine()
        let sheet = """
        if 10 == 10 then 1 else 0
        if 10 == 11 then 1 else 0
        if 10 = 10 then 1 else 0
        if 10 != 11 then 1 else 0
        if 10 != 10 then 1 else 0
        if 10 <> 11 then 1 else 0
        if 10 < 20 then 1 else 0
        if 10 < 10 then 1 else 0
        if 10 <= 10 then 1 else 0
        if 20 > 10 then 1 else 0
        if 10 > 10 then 1 else 0
        if 10 >= 10 then 1 else 0
        if 9 >= 10 then 1 else 0
        """
        let ev = engine.evaluateSheet(content: sheet)
        XCTAssertEqual(ev.lines[0].numericValue ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[1].numericValue ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[2].numericValue ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[3].numericValue ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[4].numericValue ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[5].numericValue ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[6].numericValue ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[7].numericValue ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[8].numericValue ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[9].numericValue ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[10].numericValue ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[11].numericValue ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[12].numericValue ?? -1, 0, accuracy: 1e-9)
    }

    func testCaseInsensitiveAndTruthyCondition() {
        let engine = SmartMathEngine()
        let sheet = """
        IF 5 > 3 THEN 100 ELSE 200
        If 1 Then 42 Else 0
        if 0 then 42 else 99
        if -1 then 7 else 8
        """
        let ev = engine.evaluateSheet(content: sheet)
        XCTAssertEqual(ev.lines[0].numericValue ?? -1, 100, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[1].numericValue ?? -1, 42, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[2].numericValue ?? -1, 99, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[3].numericValue ?? -1, 7, accuracy: 1e-9)
    }

    // MARK: - 2. Variables, Line References & Precedence

    func testVariablesLineRefsAndArithmeticPrecedence() {
        let engine = SmartMathEngine()
        let sheet = """
        price = 120000
        threshold = 100000
        discount = if price >= threshold then price * 0.1 else 0
        final_price = line1 - discount
        bonus = if line1 == 120000 then 5000 else 0
        flagged = if @1 != 100000 then @5 * 2 else 0
        korean_ref = if 줄1 > 50000 then 10 else 20
        after_prev = if prev >= 10 then prev + 5 else 0
        """
        let ev = engine.evaluateSheet(content: sheet)
        XCTAssertEqual(ev.lines[2].assignedVariable, "discount")
        XCTAssertEqual(ev.lines[2].numericValue ?? -1, 12000, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[3].numericValue ?? -1, 108000, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[4].assignedVariable, "bonus")
        XCTAssertEqual(ev.lines[4].numericValue ?? -1, 5000, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[5].numericValue ?? -1, 10000, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[6].numericValue ?? -1, 10, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[7].numericValue ?? -1, 15, accuracy: 1e-9)
    }

    func testArithmeticInConditionAndBranches() {
        let engine = SmartMathEngine()
        let sheet = """
        if 2 + 3 == 5 then 10 * 2 else 10 / 2
        if 0.1 + 0.2 == 0.3 then 1 else 0
        if (2 + 3) * 4 >= 20 then 100 else 50
        10 + (if 3 > 1 then 5 else 2)
        if 100 > 50 then 15% off 200 else 200
        """
        let ev = engine.evaluateSheet(content: sheet)
        XCTAssertEqual(ev.lines[0].numericValue ?? -1, 20, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[1].numericValue ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[2].numericValue ?? -1, 100, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[3].numericValue ?? -1, 15, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[4].numericValue ?? -1, 170, accuracy: 1e-9)
    }

    // MARK: - 3. Nested Conditionals & Short-Circuit Evaluation

    func testNestedConditionals() {
        let engine = SmartMathEngine()
        let sheet = """
        score = 85
        grade = if score >= 90 then 4 else if score >= 80 then 3 else if score >= 70 then 2 else 1
        nested_then = if score > 50 then (if score > 80 then 10 else 5) else 0
        nested_no_parens = if score > 50 then if score > 90 then 10 else 5 else 0
        """
        let ev = engine.evaluateSheet(content: sheet)
        XCTAssertEqual(ev.lines[1].numericValue ?? -1, 3, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[2].numericValue ?? -1, 10, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[3].numericValue ?? -1, 5, accuracy: 1e-9)
    }

    func testShortCircuitSkipsUnusedBranch() {
        let engine = SmartMathEngine()
        let sheet = """
        if 1 == 1 then 10 else 1 / 0
        if 1 == 2 then 1 / 0 else 20
        if 1 == 1 then 10 else @missing
        if 1 == 1 then 10 else unknown_var
        """
        let ev = engine.evaluateSheet(content: sheet)
        for idx in 0..<4 {
            XCTAssertNil(ev.lines[idx].error, "line \(idx) should short-circuit without error")
        }
        XCTAssertEqual(ev.lines[0].numericValue ?? -1, 10, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[1].numericValue ?? -1, 20, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[2].numericValue ?? -1, 10, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[3].numericValue ?? -1, 10, accuracy: 1e-9)
    }

    // MARK: - 4. Units, Currency & Error Handling

    func testUnitsAndCurrencyComparisonAndBranches() {
        let engine = SmartMathEngine()
        let sheet = """
        if 2 km > 500 m then 1 else 0
        if 1000 m == 1 km then 1 else 0
        if 10 USD > 10000 KRW then 100 USD to KRW else 50 USD to KRW
        if 10 kg > 5 km then 1 else 0
        if 10 kg > 5 then 1 else 0
        """
        let ev = engine.evaluateSheet(content: sheet)
        XCTAssertEqual(ev.lines[0].numericValue ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[1].numericValue ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(ev.lines[2].unitLabel, "KRW")
        XCTAssertEqual(ev.lines[2].numericValue ?? -1, 140000, accuracy: 1.0)
        XCTAssertEqual(ev.lines[3].error, .incompatibleUnits)
        XCTAssertEqual(ev.lines[4].numericValue ?? -1, 1, accuracy: 1e-9)
    }

    func testSyntaxErrorsAndProsePreservation() {
        let engine = SmartMathEngine()
        let sheet = """
        if 1 > 0 then 10
        if then 10 else 20
        if 1 > 0 then else 20
        if 1 > 0 then 10 else
        if 1 < 2 < 3 then 1 else 0
        if it rains bring umbrella
        """
        let ev = engine.evaluateSheet(content: sheet)
        for idx in 0..<5 {
            XCTAssertEqual(ev.lines[idx].error, .syntaxError, "line \(idx) should be syntaxError")
        }
        XCTAssertEqual(ev.lines[5].kind, .noteText)
        XCTAssertNil(ev.lines[5].error)
    }
}
