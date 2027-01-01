import Foundation

// MARK: - Smart Math Number Scrubber (Pure Detection, Step, Format)

public struct SmartMathNumberMatch: Equatable, Sendable {
    /// UTF-16 range inside the full note text covering the numeric literal only
    /// (optional unary `-`, integer digits with optional `,` separators, and optional `.fraction`).
    /// Trailing unit/currency/percent text is intentionally excluded so it is preserved verbatim.
    public let range: NSRange
    public let rawText: String
    public let value: Double
    public let decimalPlaces: Int
    public let usesGrouping: Bool
    public let unitSuffix: String

    public init(
        range: NSRange,
        rawText: String,
        value: Double,
        decimalPlaces: Int,
        usesGrouping: Bool,
        unitSuffix: String
    ) {
        self.range = range
        self.rawText = rawText
        self.value = value
        self.decimalPlaces = decimalPlaces
        self.usesGrouping = usesGrouping
        self.unitSuffix = unitSuffix
    }

    public var baseStep: Double {
        SmartMathNumberScrubber.stepSize(decimalPlaces: decimalPlaces)
    }
}

public enum SmartMathNumberScrubber {
    public static let defaultPixelsPerStep: Double = 6.0

    /// Returns the base increment step matching the literal's decimal precision.
    public static func stepSize(decimalPlaces: Int) -> Double {
        let clamped = max(0, min(decimalPlaces, 9))
        if clamped == 0 {
            return 1.0
        }
        return pow(10.0, -Double(clamped))
    }

    /// Finds the scrubbable numeric literal overlapping `index` (UTF-16 offset) in `text`.
    /// Skips heading/comment lines (`# ...`), line references (`@1`), and digits embedded in identifiers (`line1`, `m2`).
    public static func findNumber(in text: String, atUTF16Index index: Int) -> SmartMathNumberMatch? {
        guard index >= 0 else { return nil }
        let nsText = text as NSString
        guard index < nsText.length else { return nil }

        let lineNSRange = nsText.lineRange(for: NSRange(location: index, length: 0))
        guard let lineRange = Range(lineNSRange, in: text) else { return nil }
        let line = String(text[lineRange])

        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        if trimmed.hasPrefix("#") {
            return nil
        }

        let candidates = scanLine(line, lineUTF16Offset: lineNSRange.location)
        return candidates.first { candidate in
            candidate.range.location <= index && index < NSMaxRange(candidate.range)
        }
    }

    /// Lists all scrubbable numeric literals on a single line.
    public static func findAllNumbers(in text: String) -> [SmartMathNumberMatch] {
        let nsText = text as NSString
        var results: [SmartMathNumberMatch] = []
        var pos = 0
        while pos < nsText.length {
            let lineNSRange = nsText.lineRange(for: NSRange(location: pos, length: 0))
            if let lineRange = Range(lineNSRange, in: text) {
                let line = String(text[lineRange])
                let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
                if !trimmed.hasPrefix("#") {
                    results.append(contentsOf: scanLine(line, lineUTF16Offset: lineNSRange.location))
                }
            }
            let nextPos = NSMaxRange(lineNSRange)
            if nextPos <= pos { break }
            pos = nextPos
        }
        return results
    }

    /// Pure calculation of the scrubbed value from `baseValue` and horizontal drag delta in points.
    /// Always computes from `baseValue` (never incrementally) so dragging back to 0 returns exactly to the start value.
    public static func computeValue(
        baseValue: Double,
        deltaX: Double,
        decimalPlaces: Int,
        pixelsPerStep: Double = defaultPixelsPerStep,
        stepMultiplier: Double = 1.0
    ) -> Double {
        let px = max(1.0, pixelsPerStep)
        let steps = (deltaX / px).rounded(.towardZero)
        let step = stepSize(decimalPlaces: decimalPlaces) * stepMultiplier
        let raw = baseValue + steps * step
        guard raw.isFinite else { return baseValue }
        let rounded = roundToDecimalPlaces(raw, decimalPlaces: decimalPlaces)
        return normalizeZero(rounded)
    }

    /// Formats `value` preserving decimal places, thousands grouping, and ASCII minus sign.
    public static func formatValue(_ value: Double, decimalPlaces: Int, usesGrouping: Bool) -> String {
        let clampedDecimals = max(0, min(decimalPlaces, 9))
        let rounded = normalizeZero(roundToDecimalPlaces(value, decimalPlaces: clampedDecimals))

        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = usesGrouping
        formatter.groupingSeparator = ","
        formatter.decimalSeparator = "."
        formatter.minimumFractionDigits = clampedDecimals
        formatter.maximumFractionDigits = clampedDecimals
        formatter.minusSign = "-"

        let result = formatter.string(from: NSNumber(value: rounded)) ?? String(format: "%.*f", clampedDecimals, rounded)
        if result == "-0" || result.hasPrefix("-0.") && result.dropFirst(3).allSatisfy({ $0 == "0" }) {
            return String(result.dropFirst())
        }
        return result
    }

    /// Applies a scrub step against `match` inside `text`, returning the updated text, replacement string, and new UTF-16 range.
    public static func applyingScrub(
        in text: String,
        match: SmartMathNumberMatch,
        deltaX: Double,
        pixelsPerStep: Double = defaultPixelsPerStep,
        stepMultiplier: Double = 1.0
    ) -> (text: String, replacement: String, updatedRange: NSRange)? {
        let nsText = text as NSString
        guard NSMaxRange(match.range) <= nsText.length, match.range.location >= 0 else {
            return nil
        }
        let nextValue = computeValue(
            baseValue: match.value,
            deltaX: deltaX,
            decimalPlaces: match.decimalPlaces,
            pixelsPerStep: pixelsPerStep,
            stepMultiplier: stepMultiplier
        )
        let replacement = formatValue(
            nextValue,
            decimalPlaces: match.decimalPlaces,
            usesGrouping: match.usesGrouping
        )
        let updatedText = nsText.replacingCharacters(in: match.range, with: replacement)
        let updatedRange = NSRange(location: match.range.location, length: (replacement as NSString).length)
        return (updatedText, replacement, updatedRange)
    }

    // MARK: - Internal Scanning Helpers

    private static func scanLine(_ line: String, lineUTF16Offset: Int) -> [SmartMathNumberMatch] {
        var matches: [SmartMathNumberMatch] = []
        var i = line.startIndex

        while i < line.endIndex {
            let ch = line[i]
            let isDigit = ch.isASCII && ch.isNumber
            let isLeadingMinus = ch == "-" && hasDigitAhead(in: line, after: i) && isUnaryMinusPreceding(in: line, minusIndex: i)

            if !isDigit && !isLeadingMinus {
                i = line.index(after: i)
                continue
            }

            // Exclude digits attached to identifiers or line references (e.g. @1, line1, m2, 줄1)
            if isDigit && i > line.startIndex {
                let prev = line[line.index(before: i)]
                if prev.isLetter || prev == "_" || prev == "@" {
                    i = line.index(after: i)
                    continue
                }
            }

            let start = i
            var cursor = isLeadingMinus ? line.index(after: i) : i
            var usesGrouping = false

            // Integer part with optional valid thousands separators (,DDD)
            while cursor < line.endIndex {
                let c = line[cursor]
                if c.isASCII && c.isNumber {
                    cursor = line.index(after: cursor)
                } else if c == "," {
                    let afterComma = line.index(after: cursor)
                    let digitCount = line[afterComma...].prefix(while: { $0.isASCII && $0.isNumber }).count
                    let endOfRun = line.index(afterComma, offsetBy: digitCount, limitedBy: line.endIndex) ?? line.endIndex
                    let followedByDigit = endOfRun < line.endIndex && line[endOfRun].isASCII && line[endOfRun].isNumber
                    if digitCount == 3 && !followedByDigit {
                        usesGrouping = true
                        cursor = endOfRun
                    } else {
                        break
                    }
                } else {
                    break
                }
            }

            // Optional decimal fraction
            var decimalPlaces = 0
            if cursor < line.endIndex && line[cursor] == "." {
                let afterDot = line.index(after: cursor)
                let fracCount = line[afterDot...].prefix(while: { $0.isASCII && $0.isNumber }).count
                if fracCount > 0 {
                    decimalPlaces = fracCount
                    cursor = line.index(afterDot, offsetBy: fracCount)
                }
            }

            // Skip scientific notation literals (e.g. 1e5, 2.5E-3) rather than partially scrubbing them
            if cursor < line.endIndex && (line[cursor] == "e" || line[cursor] == "E") {
                let afterE = line.index(after: cursor)
                var expCursor = afterE
                if expCursor < line.endIndex && (line[expCursor] == "+" || line[expCursor] == "-") {
                    expCursor = line.index(after: expCursor)
                }
                if expCursor < line.endIndex && line[expCursor].isASCII && line[expCursor].isNumber {
                    while expCursor < line.endIndex && line[expCursor].isASCII && line[expCursor].isNumber {
                        expCursor = line.index(after: expCursor)
                    }
                    i = expCursor
                    continue
                }
            }

            let rawText = String(line[start..<cursor])
            let clean = rawText.replacingOccurrences(of: ",", with: "")
            guard let value = Double(clean), value.isFinite else {
                i = cursor > start ? cursor : line.index(after: start)
                continue
            }

            let localLoc = line.utf16.distance(from: line.startIndex, to: start)
            let localLen = line.utf16.distance(from: start, to: cursor)
            let unitSuffix = extractUnitSuffix(in: line, from: cursor)

            matches.append(
                SmartMathNumberMatch(
                    range: NSRange(location: lineUTF16Offset + localLoc, length: localLen),
                    rawText: rawText,
                    value: value,
                    decimalPlaces: decimalPlaces,
                    usesGrouping: usesGrouping,
                    unitSuffix: unitSuffix
                )
            )
            i = cursor
        }

        return matches
    }

    private static func hasDigitAhead(in line: String, after minusIndex: String.Index) -> Bool {
        let next = line.index(after: minusIndex)
        guard next < line.endIndex else { return false }
        return line[next].isASCII && line[next].isNumber
    }

    private static func isUnaryMinusPreceding(in line: String, minusIndex: String.Index) -> Bool {
        var idx = minusIndex
        while idx > line.startIndex {
            idx = line.index(before: idx)
            let c = line[idx]
            if c == " " || c == "\t" {
                continue
            }
            return "=([{+-*/×÷^,:<>!".contains(c)
        }
        return true
    }

    private static func extractUnitSuffix(in line: String, from cursor: String.Index) -> String {
        guard cursor < line.endIndex else { return "" }
        if line[cursor] == "%" {
            return "%"
        }

        // Direct attached unit/currency (e.g. 32평, 35,000원, 100km)
        if line[cursor].isLetter {
            var end = cursor
            while end < line.endIndex && (line[end].isLetter || line[end].isNumber) {
                end = line.index(after: end)
            }
            return String(line[cursor..<end])
        }

        // Space-separated unit/currency (e.g. 199 USD, 100 km, 84 m2)
        if line[cursor] == " " || line[cursor] == "\t" {
            let wsStart = cursor
            var p = cursor
            while p < line.endIndex && (line[p] == " " || line[p] == "\t") {
                p = line.index(after: p)
            }
            if p < line.endIndex && line[p].isLetter {
                var end = p
                while end < line.endIndex && (line[end].isLetter || line[end].isNumber) {
                    end = line.index(after: end)
                }
                let word = String(line[p..<end]).lowercased()
                let nonUnitKeywords: Set<String> = ["to", "in", "as", "into", "of", "off", "on", "then", "else", "and", "or"]
                if !nonUnitKeywords.contains(word) {
                    return String(line[wsStart..<end])
                }
            }
        }

        return ""
    }

    private static func roundToDecimalPlaces(_ value: Double, decimalPlaces: Int) -> Double {
        let clamped = max(0, min(decimalPlaces, 9))
        if clamped == 0 {
            return value.rounded()
        }
        let scale = pow(10.0, Double(clamped))
        return (value * scale).rounded() / scale
    }

    private static func normalizeZero(_ value: Double) -> Double {
        value == 0 ? 0.0 : value
    }
}
