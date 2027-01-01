import Foundation

// MARK: - Error & Classification Models

public enum CalcLineError: String, Error, Codable, Sendable, Equatable, CaseIterable {
    case divisionByZero
    case circularReference
    case danglingLineReference
    case undefinedIdentifier
    case syntaxError
    case overflow
    case domainError
    case incompatibleUnits

    public var localizationKey: String {
        "soulver.error.\(rawValue)"
    }
}

public enum CalcLineKind: String, Codable, Sendable, Equatable {
    case blankOrComment
    case noteText
    case expression
    case currency
    case unit
    case date
    case subtotal
    case total
    case average
    case error

    public var isSummary: Bool {
        self == .subtotal || self == .total || self == .average
    }
}

// MARK: - Exact Decimal + Large-Number Fallback Value

public enum CalcNumber: Sendable, Equatable {
    case decimal(Decimal)
    case double(Double)

    public static let zero = CalcNumber.decimal(0)
    public static let one = CalcNumber.decimal(1)
    public static let hundred = CalcNumber.decimal(100)

    public static func parse(_ raw: String) -> CalcNumber? {
        let cleaned = raw.replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return nil }
        // Reject malformed decimal points or double signs
        if cleaned == "." || cleaned == "-" || cleaned == "+" { return nil }
        if cleaned.filter({ $0 == "." }).count > 1 { return nil }
        if let d = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")), !d.isNaN {
            // Verify Decimal didn't silently clamp a huge exponent like 1e50
            if let dbl = Double(cleaned), dbl.isFinite {
                if abs(dbl) > 1e27 {
                    return .double(dbl)
                }
            }
            return .decimal(d)
        }
        if let dbl = Double(cleaned), dbl.isFinite {
            return .double(dbl)
        }
        return nil
    }

    public static func fromDouble(_ value: Double) -> CalcNumber? {
        guard value.isFinite else { return nil }
        if abs(value) > 1e15 {
            return .double(value)
        }
        let s = String(value)
        if let d = Decimal(string: s, locale: Locale(identifier: "en_US_POSIX")), !d.isNaN {
            return .decimal(d)
        }
        return .double(value)
    }

    public var doubleValue: Double {
        switch self {
        case .decimal(let d):
            return NSDecimalNumber(decimal: d).doubleValue
        case .double(let v):
            return v
        }
    }

    public var decimalValue: Decimal? {
        switch self {
        case .decimal(let d): return d
        case .double: return nil
        }
    }

    public var isZero: Bool {
        switch self {
        case .decimal(let d): return d.isZero
        case .double(let v): return v == 0
        }
    }

    public var isFinite: Bool {
        switch self {
        case .decimal(let d): return !d.isNaN
        case .double(let v): return v.isFinite
        }
    }

    public func negated() -> CalcNumber {
        switch self {
        case .decimal(let d): return .decimal(-d)
        case .double(let v): return .double(-v)
        }
    }

    public func rounded(scale: Int, mode: NSDecimalNumber.RoundingMode = .plain) -> CalcNumber {
        switch self {
        case .decimal(var d):
            var result = Decimal()
            NSDecimalRound(&result, &d, scale, mode)
            return .decimal(result)
        case .double(let v):
            guard v.isFinite else { return self }
            let factor = pow(10.0, Double(scale))
            if factor.isFinite && abs(v) * factor < 1e15 {
                return .double((v * factor).rounded() / factor)
            }
            return self
        }
    }

    public static func currencyFractionDigits(for code: String) -> Int {
        switch code.uppercased() {
        case "KRW", "JPY", "VND", "TWD", "IDR", "CLP", "HUF":
            return 0
        default:
            return 2
        }
    }

    public func roundedForCurrency(_ code: String) -> CalcNumber {
        rounded(scale: Self.currencyFractionDigits(for: code), mode: .plain)
    }

    public static func add(_ lhs: CalcNumber, _ rhs: CalcNumber) -> Result<CalcNumber, CalcLineError> {
        if case .decimal(var a) = lhs, case .decimal(var b) = rhs {
            var res = Decimal()
            let err = NSDecimalAdd(&res, &a, &b, .plain)
            if err == .noError && !res.isNaN {
                return .success(.decimal(res))
            }
        }
        let v = lhs.doubleValue + rhs.doubleValue
        return v.isFinite ? .success(.double(v)) : .failure(.overflow)
    }

    public static func subtract(_ lhs: CalcNumber, _ rhs: CalcNumber) -> Result<CalcNumber, CalcLineError> {
        if case .decimal(var a) = lhs, case .decimal(var b) = rhs {
            var res = Decimal()
            let err = NSDecimalSubtract(&res, &a, &b, .plain)
            if err == .noError && !res.isNaN {
                return .success(.decimal(res))
            }
        }
        let v = lhs.doubleValue - rhs.doubleValue
        return v.isFinite ? .success(.double(v)) : .failure(.overflow)
    }

    public static func multiply(_ lhs: CalcNumber, _ rhs: CalcNumber) -> Result<CalcNumber, CalcLineError> {
        if case .decimal(var a) = lhs, case .decimal(var b) = rhs {
            var res = Decimal()
            let err = NSDecimalMultiply(&res, &a, &b, .plain)
            if err == .noError && !res.isNaN {
                return .success(.decimal(res))
            }
        }
        let v = lhs.doubleValue * rhs.doubleValue
        return v.isFinite ? .success(.double(v)) : .failure(.overflow)
    }

    public static func divide(_ lhs: CalcNumber, _ rhs: CalcNumber) -> Result<CalcNumber, CalcLineError> {
        if rhs.isZero {
            return .failure(.divisionByZero)
        }
        if case .decimal(var a) = lhs, case .decimal(var b) = rhs {
            var res = Decimal()
            let err = NSDecimalDivide(&res, &a, &b, .plain)
            if err == .noError && !res.isNaN {
                return .success(.decimal(res))
            }
            if err == .divideByZero {
                return .failure(.divisionByZero)
            }
        }
        let r = rhs.doubleValue
        if r == 0 { return .failure(.divisionByZero) }
        let v = lhs.doubleValue / r
        return v.isFinite ? .success(.double(v)) : .failure(.overflow)
    }

    public static func power(_ base: CalcNumber, _ exp: CalcNumber) -> Result<CalcNumber, CalcLineError> {
        // Exact integer power in Decimal when small and safe
        if case .decimal(var b) = base, case .decimal(let e) = exp {
            let eDouble = NSDecimalNumber(decimal: e).doubleValue
            if eDouble.isFinite && eDouble.rounded() == eDouble && eDouble >= 0 && eDouble <= 20 {
                var res = Decimal()
                let err = NSDecimalPower(&res, &b, Int(eDouble), .plain)
                if err == .noError && !res.isNaN {
                    return .success(.decimal(res))
                }
            }
        }
        let bv = base.doubleValue
        let ev = exp.doubleValue
        if bv == 0 && ev < 0 { return .failure(.divisionByZero) }
        if bv < 0 && ev.rounded() != ev { return .failure(.domainError) }
        let res = pow(bv, ev)
        if res.isNaN { return .failure(.domainError) }
        if !res.isFinite { return .failure(.overflow) }
        if abs(res) < 1e15, res.rounded() == res {
            return .success(.decimal(Decimal(res)))
        }
        return .success(.double(res))
    }

    public func formatted(maxFractionDigits: Int = 6, fixedFractionDigits: Int? = nil) -> String {
        let dbl = doubleValue
        guard dbl.isFinite else { return "" }
        if abs(dbl) >= 1e15 || (abs(dbl) > 0 && abs(dbl) < 1e-9) {
            let nf = NumberFormatter()
            nf.locale = Locale(identifier: "en_US_POSIX")
            nf.numberStyle = .scientific
            nf.maximumFractionDigits = 6
            nf.exponentSymbol = "e"
            return nf.string(from: NSNumber(value: dbl)) ?? String(format: "%.6e", dbl)
        }
        let nf = NumberFormatter()
        nf.locale = Locale(identifier: "en_US_POSIX")
        nf.numberStyle = .decimal
        nf.usesGroupingSeparator = true
        if let fixed = fixedFractionDigits {
            nf.minimumFractionDigits = fixed
            nf.maximumFractionDigits = fixed
        } else {
            nf.minimumFractionDigits = 0
            nf.maximumFractionDigits = maxFractionDigits
        }
        switch self {
        case .decimal(let d):
            let normalized = d.isZero ? Decimal(0) : d
            return nf.string(from: NSDecimalNumber(decimal: normalized)) ?? "\(normalized)"
        case .double(let v):
            let normalized = (abs(v) < 1e-12) ? 0.0 : v
            return nf.string(from: NSNumber(value: normalized)) ?? String(format: "%.2f", normalized)
        }
    }
}

// MARK: - Multi-Note Store Models & Undo / Search / Legacy Migration

public struct DeletedCalcSheetRecord: Sendable, Equatable {
    public let sheet: CalcSheet
    public let originalIndex: Int
    public let deletedAt: Date

    public init(sheet: CalcSheet, originalIndex: Int, deletedAt: Date = Date()) {
        self.sheet = sheet
        self.originalIndex = originalIndex
        self.deletedAt = deletedAt
    }
}

public struct CalcSheetSearchResult: Identifiable, Sendable, Equatable {
    public var id: UUID { sheet.id }
    public let sheet: CalcSheet
    public let titleMatched: Bool
    public let matchedLines: [String]

    public init(sheet: CalcSheet, titleMatched: Bool, matchedLines: [String]) {
        self.sheet = sheet
        self.titleMatched = titleMatched
        self.matchedLines = matchedLines
    }
}

public struct CalcNoteStoreSnapshot: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var sheets: [CalcSheet]
    public var selectedSheetID: UUID?
    public var customRatesPerUSD: [String: Double]?
    public var ratesReferenceDate: String?

    public init(
        schemaVersion: Int = CalcNoteStoreSnapshot.currentSchemaVersion,
        sheets: [CalcSheet],
        selectedSheetID: UUID? = nil,
        customRatesPerUSD: [String: Double]? = nil,
        ratesReferenceDate: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.sheets = sheets
        self.selectedSheetID = selectedSheetID
        self.customRatesPerUSD = customRatesPerUSD
        self.ratesReferenceDate = ratesReferenceDate
    }
}

private struct CalcNoteStoreEnvelopeMeta: Decodable {
    var schemaVersion: Int?
    var selectedSheetID: UUID?
    var customRatesPerUSD: [String: Double]?
    var ratesReferenceDate: String?
}

private struct LegacySingleCalcSheetPayload: Codable {
    var id: UUID?
    var title: String?
    var content: String
    var updatedAt: Date?
}

public enum CalcNotePersistenceCodec {
    public static func encodeSnapshot(_ snapshot: CalcNoteStoreSnapshot) -> String? {
        guard let data = try? JSONEncoder().encode(snapshot) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Decodes v2 snapshot, legacy v1 `[CalcSheet]` JSON, legacy single-object JSON,
    /// or legacy plain-text note (migrated into the first note).
    public static func decodeSnapshot(
        from raw: String,
        defaultFirstTitle: String = "Imported Note"
    ) -> CalcNoteStoreSnapshot? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "[]", trimmed != "{}" else { return nil }

        let decoder = JSONDecoder()
        if let data = trimmed.data(using: .utf8) {
            // 1) Current v2 envelope (fast path)
            if let snap = try? decoder.decode(CalcNoteStoreSnapshot.self, from: data), !snap.sheets.isEmpty {
                return snap
            }
            // 1b) Current v2 envelope (resilient sheets extraction)
            if let sheetsRaw = ResilientListDecoder.extractSubJSON(from: trimmed, key: "sheets") {
                let res = ResilientListDecoder.decodeList(CalcSheet.self, from: sheetsRaw, decoder: decoder)
                if !res.isCorrupted && !res.items.isEmpty {
                    let meta = try? decoder.decode(CalcNoteStoreEnvelopeMeta.self, from: data)
                    return CalcNoteStoreSnapshot(
                        schemaVersion: meta?.schemaVersion ?? CalcNoteStoreSnapshot.currentSchemaVersion,
                        sheets: res.items,
                        selectedSheetID: meta?.selectedSheetID ?? res.items.first?.id,
                        customRatesPerUSD: meta?.customRatesPerUSD,
                        ratesReferenceDate: meta?.ratesReferenceDate
                    )
                }
            }
            // 2) Legacy v1 [CalcSheet] array (resilient)
            let legacyRes = ResilientListDecoder.decodeList(CalcSheet.self, from: data, decoder: decoder)
            if !legacyRes.isCorrupted && !legacyRes.items.isEmpty {
                return CalcNoteStoreSnapshot(
                    schemaVersion: CalcNoteStoreSnapshot.currentSchemaVersion,
                    sheets: legacyRes.items,
                    selectedSheetID: legacyRes.items.first?.id
                )
            }
            // 3) Legacy single-object JSON ({ "content": "...", optional title/id/updatedAt })
            if let single = try? decoder.decode(LegacySingleCalcSheetPayload.self, from: data) {
                let sheet = CalcSheet(
                    id: single.id ?? UUID(),
                    title: (single.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                        ? single.title! : defaultFirstTitle,
                    content: single.content,
                    updatedAt: single.updatedAt ?? Date()
                )
                return CalcNoteStoreSnapshot(
                    schemaVersion: CalcNoteStoreSnapshot.currentSchemaVersion,
                    sheets: [sheet],
                    selectedSheetID: sheet.id
                )
            }
        }

        // 4) Legacy raw plain-text note -> migrate directly into the first note
        if !trimmed.hasPrefix("{") && !trimmed.hasPrefix("[") {
            let migrated = CalcSheet(title: defaultFirstTitle, content: raw)
            return CalcNoteStoreSnapshot(
                schemaVersion: CalcNoteStoreSnapshot.currentSchemaVersion,
                sheets: [migrated],
                selectedSheetID: migrated.id
            )
        }
        return nil
    }

    /// True when `raw` holds notes that `decodeSnapshot` could not read, so the original must be kept.
    public static func losesNotes(from raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") || trimmed.hasPrefix("["), trimmed != "{}" else { return false }
        let readable = decodeSnapshot(from: trimmed)?.sheets.count ?? 0
        let root = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))
        let stored = (root as? [Any]) ?? ((root as? [String: Any])?["sheets"] as? [Any])
        guard let stored else { return readable == 0 }
        return stored.count > readable
    }

    public static func search(sheets: [CalcSheet], query: String) -> [CalcSheetSearchResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            return sheets.map { CalcSheetSearchResult(sheet: $0, titleMatched: false, matchedLines: []) }
        }
        let lowerQ = q.lowercased()
        return sheets.compactMap { sheet in
            let titleHit = sheet.title.lowercased().contains(lowerQ)
            let lineHits = sheet.content
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0.lowercased().contains(lowerQ) }
            guard titleHit || !lineHits.isEmpty else { return nil }
            return CalcSheetSearchResult(sheet: sheet, titleMatched: titleHit, matchedLines: lineHits)
        }
    }
}

// MARK: - Stable Line Reference Rewriter

public enum SmartCalcLineRefRewriter {
    /// Matches 1-based line references: `line3`, `LINE3`, `@3`, `줄3` (not embedded in identifiers like `online3`).
    private static let refRegex = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_])(line|@|줄)(\d+)(?![\p{L}\p{N}_])"#,
        options: [.caseInsensitive]
    )

    /// Inserts a new line at 0-based `index` and shifts all line references >= (index + 1) by +1.
    public static func insertLine(in content: String, at index: Int, text: String = "") -> String {
        var lines = content.components(separatedBy: .newlines)
        let clamped = max(0, min(index, lines.count))
        let threshold1Based = clamped + 1
        lines = lines.map { line in
            rewriteLine(line) { n in
                n >= threshold1Based ? .shift(n + 1) : .keep
            }
        }
        lines.insert(text, at: clamped)
        return lines.joined(separator: "\n")
    }

    /// Deletes the line at 0-based `index`, shifts references > (index + 1) by -1,
    /// and marks references pointing directly to the deleted line as `@missing`.
    public static func deleteLine(in content: String, at index: Int) -> String {
        var lines = content.components(separatedBy: .newlines)
        guard lines.indices.contains(index) else { return content }
        let deleted1Based = index + 1
        lines.remove(at: index)
        lines = lines.map { line in
            rewriteLine(line) { n in
                if n == deleted1Based { return .dangling }
                if n > deleted1Based { return .shift(n - 1) }
                return .keep
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Automatically remaps line references when freeform editor text gains or loses lines.
    public static func adjustReferences(oldContent: String, newContent: String) -> String {
        let oldLines = oldContent.components(separatedBy: .newlines)
        var newLines = newContent.components(separatedBy: .newlines)
        guard oldLines.count != newLines.count else { return newContent }

        let oldCount = oldLines.count
        let newCount = newLines.count
        let minCount = min(oldCount, newCount)

        var prefix = 0
        while prefix < minCount && oldLines[prefix] == newLines[prefix] {
            prefix += 1
        }

        var suffix = 0
        while suffix < (minCount - prefix)
                && oldLines[oldCount - 1 - suffix] == newLines[newCount - 1 - suffix] {
            suffix += 1
        }

        let oldEditedEnd = oldCount - suffix       // exclusive 0-based
        let newEditedEnd = newCount - suffix       // exclusive 0-based
        let delta = newCount - oldCount
        let deletedRange1Based = (prefix + 1)...max(prefix + 1, oldEditedEnd)
        let isPureDelete = delta < 0 && newEditedEnd == prefix

        func remap(_ line: String) -> String {
            rewriteLine(line) { n in
                if n <= prefix {
                    return .keep
                }
                if n > oldEditedEnd {
                    return .shift(n + delta)
                }
                if isPureDelete && deletedRange1Based.contains(n) {
                    return .dangling
                }
                if delta > 0 && oldEditedEnd == prefix {
                    return .shift(n + delta)
                }
                return .keep
            }
        }

        // Rewrite untouched prefix and suffix lines
        for i in 0..<prefix {
            newLines[i] = remap(newLines[i])
        }
        for i in newEditedEnd..<newCount {
            newLines[i] = remap(newLines[i])
        }
        return newLines.joined(separator: "\n")
    }

    private enum RefAction {
        case keep
        case shift(Int)
        case dangling
    }

    private static func rewriteLine(_ line: String, transform: (Int) -> RefAction) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("//") {
            return line
        }
        let ns = line as NSString
        let matches = refRegex.matches(in: line, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return line }

        var result = line
        for m in matches.reversed() {
            guard let fullRange = Range(m.range, in: result),
                  let prefixRange = Range(m.range(at: 1), in: result),
                  let numRange = Range(m.range(at: 2), in: result),
                  let n = Int(result[numRange]) else { continue }
            let prefixStr = String(result[prefixRange])
            switch transform(n) {
            case .keep:
                continue
            case .shift(let newN):
                result.replaceSubrange(fullRange, with: "\(prefixStr)\(newN)")
            case .dangling:
                result.replaceSubrange(fullRange, with: "@missing")
            }
        }
        return result
    }
}

// MARK: - Sheet Evaluator (Decimal Arithmetic, Percent, Units, FX, Dates, Refs, Cycles)

public enum SmartMathSheetEvaluator {
    private struct ParsedLine {
        let index: Int
        let raw: String
        let trimmed: String
        let isBlankOrComment: Bool
        let isSectionBreak: Bool
        let assignedVariable: String?
        let exprText: String
    }

    private enum LineOutcome {
        case blankOrComment
        case noteText
        case date(formatted: String, days: CalcNumber?, unit: String?)
        case value(CalcNumber, formatted: String, unit: String?, kind: CalcLineKind)
        case error(CalcLineError)
    }

    private static let reservedKeywords: Set<String> = [
        "prev", "last", "앞줄", "이전",
        "subtotal", "소계",
        "total", "sum", "합계",
        "avg", "average", "평균",
        "pi", "e",
        "if", "then", "else"
    ]

    public static func evaluate(
        content: String,
        rates: [String: Double],
        now: Date = Date()
    ) -> CalcSheetEvaluation {
        let rawLines = content.components(separatedBy: .newlines)
        let parsed: [ParsedLine] = rawLines.enumerated().map { idx, raw in
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("//") {
                let isBreak = trimmed.isEmpty || trimmed.hasPrefix("#")
                return ParsedLine(
                    index: idx,
                    raw: raw,
                    trimmed: trimmed,
                    isBlankOrComment: true,
                    isSectionBreak: isBreak,
                    assignedVariable: nil,
                    exprText: ""
                )
            }
            var assignedVar: String?
            var exprText = trimmed
            if let eqIdx = trimmed.firstIndex(of: "="),
               !trimmed.contains("->"),
               !trimmed.contains("=>") {
                let prevChar = eqIdx > trimmed.startIndex ? trimmed[trimmed.index(before: eqIdx)] : nil
                let nextIdx = trimmed.index(after: eqIdx)
                let nextChar = nextIdx < trimmed.endIndex ? trimmed[nextIdx] : nil
                let isStandaloneEq = (prevChar != "!" && prevChar != "<" && prevChar != ">" && prevChar != "=") && (nextChar != "=")
                let lhs = trimmed[..<eqIdx].trimmingCharacters(in: .whitespaces)
                let rhs = trimmed[nextIdx...].trimmingCharacters(in: .whitespaces)
                if isStandaloneEq, isValidVariableName(lhs), !rhs.isEmpty {
                    assignedVar = lhs
                    exprText = rhs
                }
            }
            return ParsedLine(
                index: idx,
                raw: raw,
                trimmed: trimmed,
                isBlankOrComment: false,
                isSectionBreak: false,
                assignedVariable: assignedVar,
                exprText: exprText
            )
        }

        var cache: [Int: LineOutcome] = [:]
        var visiting: Set<Int> = []

        func resolveLine(_ idx: Int) -> LineOutcome {
            if visiting.contains(idx) {
                return .error(.circularReference)
            }
            if let cached = cache[idx] {
                return cached
            }
            let pl = parsed[idx]
            if pl.isBlankOrComment {
                cache[idx] = .blankOrComment
                return .blankOrComment
            }

            visiting.insert(idx)
            defer { visiting.remove(idx) }

            let outcome = evaluateParsedLine(pl, allLines: parsed, rates: rates, now: now, resolveLine: resolveLine)
            cache[idx] = outcome
            return outcome
        }

        var results: [CalcLineResult] = []
        var nonSummaryItems: [CalcQuantity] = []

        for idx in parsed.indices {
            let pl = parsed[idx]
            let outcome = resolveLine(idx)
            switch outcome {
            case .blankOrComment:
                results.append(CalcLineResult(
                    lineIndex: idx,
                    rawText: pl.raw,
                    numericValue: nil,
                    formatted: "",
                    unitLabel: nil,
                    assignedVariable: pl.assignedVariable,
                    kind: .blankOrComment,
                    error: nil
                ))
            case .noteText:
                results.append(CalcLineResult(
                    lineIndex: idx,
                    rawText: pl.raw,
                    numericValue: nil,
                    formatted: "",
                    unitLabel: nil,
                    assignedVariable: pl.assignedVariable,
                    kind: .noteText,
                    error: nil
                ))
            case .date(let fmt, let days, let unit):
                results.append(CalcLineResult(
                    lineIndex: idx,
                    rawText: pl.raw,
                    numericValue: days?.doubleValue,
                    formatted: fmt,
                    unitLabel: unit,
                    assignedVariable: pl.assignedVariable,
                    kind: .date,
                    error: nil
                ))
            case .value(let num, let fmt, let unit, let kind):
                results.append(CalcLineResult(
                    lineIndex: idx,
                    rawText: pl.raw,
                    numericValue: num.doubleValue,
                    formatted: fmt,
                    unitLabel: unit,
                    assignedVariable: pl.assignedVariable,
                    kind: kind,
                    error: nil
                ))
                if !kind.isSummary {
                    nonSummaryItems.append(CalcQuantity(number: num, unit: unit))
                }
            case .error(let err):
                results.append(CalcLineResult(
                    lineIndex: idx,
                    rawText: pl.raw,
                    numericValue: nil,
                    formatted: "",
                    unitLabel: nil,
                    assignedVariable: pl.assignedVariable,
                    kind: .error,
                    error: err
                ))
            }
        }

        let numericCount = nonSummaryItems.count
        if numericCount == 0 {
            return CalcSheetEvaluation(
                lines: results,
                grandTotal: 0,
                average: 0,
                numericCount: 0,
                grandTotalValue: 0,
                averageValue: 0,
                grandTotalFormatted: "0",
                averageFormatted: "0",
                summaryUnitLabel: nil,
                summaryError: nil
            )
        }

        switch (
            SmartMathUnitAlgebra.aggregate(nonSummaryItems, op: .sum, rates: rates),
            SmartMathUnitAlgebra.aggregate(nonSummaryItems, op: .avg, rates: rates)
        ) {
        case (.success(let sumQty), .success(let avgQty)):
            let sumFmt = SmartMathUnitAlgebra.format(sumQty, rates: rates, maxFractionDigits: 2)
            let avgFmt = SmartMathUnitAlgebra.format(avgQty, rates: rates, maxFractionDigits: 2)
            return CalcSheetEvaluation(
                lines: results,
                grandTotal: sumFmt.number.doubleValue,
                average: avgFmt.number.doubleValue,
                numericCount: numericCount,
                grandTotalValue: sumFmt.number.doubleValue,
                averageValue: avgFmt.number.doubleValue,
                grandTotalFormatted: sumFmt.formatted,
                averageFormatted: avgFmt.formatted,
                summaryUnitLabel: sumFmt.unit,
                summaryError: nil
            )
        case (.failure(let err), _), (_, .failure(let err)):
            return CalcSheetEvaluation(
                lines: results,
                grandTotal: 0,
                average: 0,
                numericCount: numericCount,
                grandTotalValue: nil,
                averageValue: nil,
                grandTotalFormatted: nil,
                averageFormatted: nil,
                summaryUnitLabel: nil,
                summaryError: err
            )
        }
    }

    private static func isValidVariableName(_ s: String) -> Bool {
        guard !s.isEmpty, !s.contains(" "), !reservedKeywords.contains(s.lowercased()) else { return false }
        guard let first = s.first, first.isLetter || first == "_" else { return false }
        return s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    private static func evaluateParsedLine(
        _ pl: ParsedLine,
        allLines: [ParsedLine],
        rates: [String: Double],
        now: Date,
        resolveLine: @escaping (Int) -> LineOutcome
    ) -> LineOutcome {
        let expr = pl.exprText
        let lowerExpr = expr.lowercased()

        // 1) Standalone summary keywords
        if lowerExpr == "subtotal" || expr == "소계" {
            return computeSubtotal(before: pl.index, allLines: allLines, rates: rates, resolveLine: resolveLine)
        }
        if lowerExpr == "total" || lowerExpr == "sum" || expr == "합계" {
            return computeTotal(before: pl.index, allLines: allLines, rates: rates, resolveLine: resolveLine)
        }
        if lowerExpr == "avg" || lowerExpr == "average" || expr == "평균" {
            return computeAverage(before: pl.index, allLines: allLines, rates: rates, resolveLine: resolveLine)
        }

        // 2) Date expressions
        if let dateRes = evaluateDateExpression(expr, now: now) {
            return .date(formatted: dateRes.formatted, days: dateRes.days, unit: dateRes.unit)
        }

        // Helper symbol resolver for this line
        let resolver = makeSymbolResolver(
            currentIndex: pl.index,
            allLines: allLines,
            rates: rates,
            resolveLine: resolveLine
        )

        // 2.5) Conditional expressions ("if <condition> then <value> else <value>")
        if let condOutcome = evaluateConditional(expr, rates: rates, resolver: resolver) {
            return condOutcome
        }

        // 3) Currency conversion (supports expressions on LHS like "(100 + 99) USD to KRW" or "prev USD to KRW")
        if let fxOutcome = evaluateCurrencyConversion(expr, rates: rates, resolver: resolver) {
            return fxOutcome
        }

        // 4) Unit conversion (supports expressions on LHS and detects incompatible units)
        if let unitOutcome = evaluateUnitConversion(expr, resolver: resolver) {
            return unitOutcome
        }

        // 5) Arithmetic + Natural Percent + Variables + Line References + Range Functions
        switch evaluateExpression(expr, resolver: resolver) {
        case .success(let evaluated):
            if evaluated.isPercentResult {
                let formatted = "\(evaluated.quantity.number.formatted(maxFractionDigits: 2))%"
                return .value(evaluated.quantity.number, formatted: formatted, unit: "%", kind: .expression)
            }
            let fmt = SmartMathUnitAlgebra.format(evaluated.quantity, rates: rates)
            return .value(fmt.number, formatted: fmt.formatted, unit: fmt.unit, kind: fmt.kind)
        case .failure(let err):
            if err == .undefinedIdentifier || err == .syntaxError {
                // Distinguish plain memo/prose text from broken math expressions
                if pl.assignedVariable == nil && isLikelyProseNote(expr) {
                    return .noteText
                }
            }
            return .error(err)
        }
    }

    private static func isLikelyProseNote(_ text: String) -> Bool {
        // Explicit broken math indicators -> NOT prose
        if text.contains("@missing") { return false }
        let mathOps = CharacterSet(charactersIn: "+-*/^=()@%")
        if text.rangeOfCharacter(from: mathOps) != nil { return false }
        // Line ref pattern like "line5" or "줄5"
        if let regex = try? NSRegularExpression(pattern: #"^(line|줄)\d+$"#, options: .caseInsensitive),
           regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
            return false
        }
        return true
    }

    // MARK: - Subtotals, Totals & Averages

    private static func computeSubtotal(
        before index: Int,
        allLines: [ParsedLine],
        rates: [String: Double],
        resolveLine: (Int) -> LineOutcome
    ) -> LineOutcome {
        var sectionStart = 0
        for j in stride(from: index - 1, through: 0, by: -1) {
            let line = allLines[j]
            if line.isSectionBreak {
                sectionStart = j + 1
                break
            }
            let lower = line.exprText.lowercased()
            if lower == "subtotal" || line.exprText == "소계" {
                sectionStart = j + 1
                break
            }
        }
        var items: [CalcQuantity] = []
        for j in sectionStart..<index {
            let outcome = resolveLine(j)
            if case .value(let num, _, let unit, let kind) = outcome, !kind.isSummary {
                items.append(CalcQuantity(number: num, unit: unit))
            }
        }
        switch SmartMathUnitAlgebra.aggregate(items, op: .sum, rates: rates) {
        case .failure(let err): return .error(err)
        case .success(let qty):
            let fmt = SmartMathUnitAlgebra.format(qty, rates: rates)
            return .value(fmt.number, formatted: fmt.formatted, unit: fmt.unit, kind: .subtotal)
        }
    }

    private static func computeTotal(
        before index: Int,
        allLines: [ParsedLine],
        rates: [String: Double],
        resolveLine: (Int) -> LineOutcome
    ) -> LineOutcome {
        var items: [CalcQuantity] = []
        for j in 0..<index {
            let outcome = resolveLine(j)
            if case .value(let num, _, let unit, let kind) = outcome, !kind.isSummary {
                items.append(CalcQuantity(number: num, unit: unit))
            }
        }
        switch SmartMathUnitAlgebra.aggregate(items, op: .sum, rates: rates) {
        case .failure(let err): return .error(err)
        case .success(let qty):
            let fmt = SmartMathUnitAlgebra.format(qty, rates: rates)
            return .value(fmt.number, formatted: fmt.formatted, unit: fmt.unit, kind: .total)
        }
    }

    private static func computeAverage(
        before index: Int,
        allLines: [ParsedLine],
        rates: [String: Double],
        resolveLine: (Int) -> LineOutcome
    ) -> LineOutcome {
        var items: [CalcQuantity] = []
        for j in 0..<index {
            let outcome = resolveLine(j)
            if case .value(let num, _, let unit, let kind) = outcome, !kind.isSummary {
                items.append(CalcQuantity(number: num, unit: unit))
            }
        }
        guard !items.isEmpty else {
            return .value(.zero, formatted: "0", unit: nil, kind: .average)
        }
        switch SmartMathUnitAlgebra.aggregate(items, op: .avg, rates: rates) {
        case .failure(let err): return .error(err)
        case .success(let qty):
            let fmt = SmartMathUnitAlgebra.format(qty, rates: rates)
            return .value(fmt.number, formatted: fmt.formatted, unit: fmt.unit, kind: .average)
        }
    }

    // MARK: - Symbol & Line Reference Resolver

    private struct SymbolResolver {
        let rates: [String: Double]
        let resolveIdentifier: (String) -> Result<CalcQuantity, CalcLineError>
        let resolveLineRef: (Int) -> Result<CalcQuantity, CalcLineError>
        let resolveRange: (Int, Int) -> Result<[CalcQuantity], CalcLineError>
    }

    private static func makeSymbolResolver(
        currentIndex: Int,
        allLines: [ParsedLine],
        rates: [String: Double],
        resolveLine: @escaping (Int) -> LineOutcome
    ) -> SymbolResolver {
        func extractQuantity(_ outcome: LineOutcome) -> Result<CalcQuantity, CalcLineError> {
            switch outcome {
            case .value(let n, _, let unit, _):
                return .success(CalcQuantity(number: n, unit: unit))
            case .date(_, let days, let unit):
                if let d = days { return .success(CalcQuantity(number: d, unit: unit)) }
                return .failure(.danglingLineReference)
            case .error(let err):
                return .failure(err)
            case .blankOrComment, .noteText:
                return .failure(.danglingLineReference)
            }
        }

        let resolveLineRef: (Int) -> Result<CalcQuantity, CalcLineError> = { oneBased in
            let target = oneBased - 1
            guard target >= 0 && target < allLines.count else {
                return .failure(.danglingLineReference)
            }
            if target == currentIndex {
                return .failure(.circularReference)
            }
            return extractQuantity(resolveLine(target))
        }

        let resolveRange: (Int, Int) -> Result<[CalcQuantity], CalcLineError> = { start1, end1 in
            let lo = min(start1, end1)
            let hi = max(start1, end1)
            guard lo >= 1 && hi <= allLines.count else {
                return .failure(.danglingLineReference)
            }
            var vals: [CalcQuantity] = []
            for lineNum in lo...hi {
                let target = lineNum - 1
                if target == currentIndex { return .failure(.circularReference) }
                let out = resolveLine(target)
                switch out {
                case .value(let n, _, let unit, _): vals.append(CalcQuantity(number: n, unit: unit))
                case .error(let e): return .failure(e)
                default: continue
                }
            }
            return .success(vals)
        }

        let resolveIdentifier: (String) -> Result<CalcQuantity, CalcLineError> = { name in
            let lower = name.lowercased()
            if lower == "pi" { return .success(CalcQuantity(number: .double(Double.pi))) }
            if lower == "e" { return .success(CalcQuantity(number: .double(M_E))) }

            if lower == "prev" || lower == "last" || name == "앞줄" || name == "이전" {
                for j in stride(from: currentIndex - 1, through: 0, by: -1) {
                    if allLines[j].isBlankOrComment { continue }
                    let out = resolveLine(j)
                    if case .noteText = out { continue }
                    return extractQuantity(out)
                }
                return .failure(.danglingLineReference)
            }

            if lower == "subtotal" || name == "소계" {
                return extractQuantity(computeSubtotal(before: currentIndex, allLines: allLines, rates: rates, resolveLine: resolveLine))
            }
            if lower == "total" || lower == "sum" || name == "합계" {
                return extractQuantity(computeTotal(before: currentIndex, allLines: allLines, rates: rates, resolveLine: resolveLine))
            }
            if lower == "avg" || lower == "average" || name == "평균" {
                return extractQuantity(computeAverage(before: currentIndex, allLines: allLines, rates: rates, resolveLine: resolveLine))
            }

            // Explicit lineN / 줄N
            if lower.hasPrefix("line"), let n = Int(lower.dropFirst(4)), n > 0 {
                return resolveLineRef(n)
            }
            if name.hasPrefix("줄"), let n = Int(name.dropFirst(1)), n > 0 {
                return resolveLineRef(n)
            }

            // 1) Nearest prior variable definition (< currentIndex)
            for j in stride(from: currentIndex - 1, through: 0, by: -1) {
                if let v = allLines[j].assignedVariable, v == name || v.lowercased() == lower {
                    return extractQuantity(resolveLine(j))
                }
            }

            // 2) Self-assignment without prior definition -> circular reference
            if let selfVar = allLines[currentIndex].assignedVariable,
               selfVar == name || selfVar.lowercased() == lower {
                return .failure(.circularReference)
            }

            // 3) Forward variable definition (> currentIndex) with cycle detection
            for j in (currentIndex + 1)..<allLines.count {
                if let v = allLines[j].assignedVariable, v == name || v.lowercased() == lower {
                    return extractQuantity(resolveLine(j))
                }
            }

            return .failure(.undefinedIdentifier)
        }

        return SymbolResolver(
            rates: rates,
            resolveIdentifier: resolveIdentifier,
            resolveLineRef: resolveLineRef,
            resolveRange: resolveRange
        )
    }

    // MARK: - Conditional Expressions (`if <cond> then <thenExpr> else <elseExpr>`)

    private enum ConditionalSplit {
        case notConditional
        case parts(condition: String, thenExpr: String, elseExpr: String)
        case invalid
    }

    private static func evaluateConditional(
        _ rawText: String,
        rates: [String: Double],
        resolver: SymbolResolver
    ) -> LineOutcome? {
        let trimmed = rawText.trimmingCharacters(in: .whitespaces)
        switch splitConditional(trimmed) {
        case .notConditional:
            return nil
        case .invalid:
            return .error(.syntaxError)
        case .parts(let condText, let thenText, let elseText):
            let condResult = evaluateCondition(condText, resolver: resolver)
            switch condResult {
            case .failure(let err):
                return .error(err)
            case .success(let isTrue):
                let chosenRaw = isTrue ? thenText : elseText
                let chosen = stripOuterParens(chosenRaw)
                return evaluateBranchOutcome(chosen, rates: rates, resolver: resolver)
            }
        }
    }

    private static func evaluateBranchOutcome(
        _ expr: String,
        rates: [String: Double],
        resolver: SymbolResolver
    ) -> LineOutcome {
        if let nested = evaluateConditional(expr, rates: rates, resolver: resolver) {
            return nested
        }
        if let fxOutcome = evaluateCurrencyConversion(expr, rates: rates, resolver: resolver) {
            return fxOutcome
        }
        if let unitOutcome = evaluateUnitConversion(expr, resolver: resolver) {
            return unitOutcome
        }
        switch evaluateExpression(expr, resolver: resolver) {
        case .success(let evaluated):
            if evaluated.isPercentResult {
                let formatted = "\(evaluated.quantity.number.formatted(maxFractionDigits: 2))%"
                return .value(evaluated.quantity.number, formatted: formatted, unit: "%", kind: .expression)
            }
            let fmt = SmartMathUnitAlgebra.format(evaluated.quantity, rates: rates)
            return .value(fmt.number, formatted: fmt.formatted, unit: fmt.unit, kind: fmt.kind)
        case .failure(let err):
            return .error(err)
        }
    }

    private static func splitConditional(_ text: String) -> ConditionalSplit {
        let s = text.trimmingCharacters(in: .whitespaces)
        guard s.count >= 2 else { return .notConditional }
        let prefix2 = s.prefix(2).lowercased()
        guard prefix2 == "if" else { return .notConditional }
        let afterIf = s.index(s.startIndex, offsetBy: 2)
        guard afterIf < s.endIndex else { return .notConditional }
        let nextChar = s[afterIf]
        guard nextChar.isWhitespace || nextChar == "(" else { return .notConditional }

        var parenDepth = 0
        var ifDepth = 0
        var thenRange: Range<String.Index>?
        var elseRange: Range<String.Index>?
        var sawKeyword = false

        var i = afterIf
        while i < s.endIndex {
            let c = s[i]
            if c == "(" {
                parenDepth += 1
                i = s.index(after: i)
            } else if c == ")" {
                parenDepth = max(0, parenDepth - 1)
                i = s.index(after: i)
            } else if c.isLetter || c == "_" {
                var end = i
                while end < s.endIndex && (s[end].isLetter || s[end].isNumber || s[end] == "_") {
                    end = s.index(after: end)
                }
                if parenDepth == 0 {
                    let word = s[i..<end].lowercased()
                    if word == "if" {
                        ifDepth += 1
                    } else if word == "then" {
                        sawKeyword = true
                        if thenRange == nil && ifDepth == 0 {
                            thenRange = i..<end
                        }
                    } else if word == "else" {
                        sawKeyword = true
                        if thenRange != nil {
                            if ifDepth == 0 {
                                elseRange = i..<end
                                break
                            } else {
                                ifDepth -= 1
                            }
                        } else {
                            return .invalid
                        }
                    }
                }
                i = end
            } else {
                i = s.index(after: i)
            }
        }

        // Plain prose note starting with "if" (no then/else keywords) -> leave untouched
        if !sawKeyword {
            return .notConditional
        }
        guard let tr = thenRange, let er = elseRange else {
            return .invalid
        }
        let condText = String(s[afterIf..<tr.lowerBound]).trimmingCharacters(in: .whitespaces)
        let thenText = String(s[tr.upperBound..<er.lowerBound]).trimmingCharacters(in: .whitespaces)
        let elseText = String(s[er.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard !condText.isEmpty, !thenText.isEmpty, !elseText.isEmpty else {
            return .invalid
        }
        return .parts(condition: condText, thenExpr: thenText, elseExpr: elseText)
    }

    private static func stripOuterParens(_ s: String) -> String {
        var current = s.trimmingCharacters(in: .whitespaces)
        while current.hasPrefix("(") && current.hasSuffix(")") {
            var depth = 0
            var wrapsAll = true
            let lastIdx = current.index(before: current.endIndex)
            var i = current.startIndex
            while i < current.endIndex {
                let c = current[i]
                if c == "(" { depth += 1 }
                else if c == ")" {
                    depth -= 1
                    if depth == 0 && i < lastIdx {
                        wrapsAll = false
                        break
                    }
                }
                i = current.index(after: i)
            }
            if wrapsAll && depth == 0 {
                current = String(current[current.index(after: current.startIndex)..<lastIdx])
                    .trimmingCharacters(in: .whitespaces)
            } else {
                break
            }
        }
        return current
    }

    private static func evaluateCondition(
        _ rawCondition: String,
        resolver: SymbolResolver
    ) -> Result<Bool, CalcLineError> {
        let stripped = stripOuterParens(rawCondition)
        guard !stripped.isEmpty else { return .failure(.syntaxError) }
        let normalized = normalizeNaturalPercent(stripped)
        let items: [Token]
        switch tokenize(normalized) {
        case .success(let t): items = t
        case .failure(let err): return .failure(err)
        }
        guard !items.isEmpty else { return .failure(.syntaxError) }

        var pos = 0
        switch parseComparison(items: items, pos: &pos, resolver: resolver) {
        case .failure(let err):
            return .failure(err)
        case .success(let boolVal):
            guard pos == items.count else { return .failure(.syntaxError) }
            return .success(boolVal)
        }
    }

    private static func parseComparison(
        items: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<Bool, CalcLineError> {
        let lhs: CalcQuantity
        switch parseAddSub(tokens: items, pos: &pos, resolver: resolver) {
        case .success(let v): lhs = v
        case .failure(let err): return .failure(err)
        }

        if pos < items.count, case .cmpOp(let op) = items[pos] {
            pos += 1
            let rhs: CalcQuantity
            switch parseAddSub(tokens: items, pos: &pos, resolver: resolver) {
            case .success(let v): rhs = v
            case .failure(let err): return .failure(err)
            }
            return compareQuantities(lhs, rhs, op: op, rates: resolver.rates)
        }

        // Numeric truthiness fallback when no comparison operator is given (`if flag then a else b`)
        guard lhs.number.isFinite else { return .failure(.overflow) }
        return .success(!lhs.number.isZero)
    }

    private static func compareQuantities(
        _ lhs: CalcQuantity,
        _ rhs: CalcQuantity,
        op: String,
        rates: [String: Double]
    ) -> Result<Bool, CalcLineError> {
        guard lhs.number.isFinite, rhs.number.isFinite else {
            return .failure(.overflow)
        }

        let lDim = SmartMathUnitAlgebra.classifyUnit(lhs.unit, rates: rates)
        let rDim = SmartMathUnitAlgebra.classifyUnit(rhs.unit, rates: rates)

        let cmp: ComparisonResult
        switch (lDim, rDim) {
        case (.unitless, _), (_, .unitless):
            cmp = compareNumbers(lhs.number, rhs.number)
        default:
            if lDim == rDim {
                cmp = compareNumbers(lhs.number, rhs.number)
            } else {
                guard let targetUnit = lhs.unit else { return .failure(.incompatibleUnits) }
                switch SmartMathUnitAlgebra.convert(rhs, toUnit: targetUnit, targetDim: lDim, rates: rates) {
                case .failure(let err):
                    return .failure(err)
                case .success(let convertedRhs):
                    cmp = compareNumbers(lhs.number, convertedRhs.number)
                }
            }
        }

        let result: Bool
        switch op {
        case "==", "=": result = (cmp == .orderedSame)
        case "!=", "<>": result = (cmp != .orderedSame)
        case "<": result = (cmp == .orderedAscending)
        case "<=": result = (cmp == .orderedAscending || cmp == .orderedSame)
        case ">": result = (cmp == .orderedDescending)
        case ">=": result = (cmp == .orderedDescending || cmp == .orderedSame)
        default: return .failure(.syntaxError)
        }
        return .success(result)
    }

    private static func compareNumbers(_ lhs: CalcNumber, _ rhs: CalcNumber) -> ComparisonResult {
        if case .decimal(let a) = lhs, case .decimal(let b) = rhs {
            if a < b { return .orderedAscending }
            if a > b { return .orderedDescending }
            return .orderedSame
        }
        let a = lhs.doubleValue
        let b = rhs.doubleValue
        if a < b { return .orderedAscending }
        if a > b { return .orderedDescending }
        return .orderedSame
    }

    // MARK: - Currency Conversion

    private static let currencyTokens = #"USD|KRW|JPY|EUR|GBP|CNY|CHF|CAD|AUD|HKD|SGD|TWD|원|달러|엔|유로|파운드|위안"#

    private static func evaluateCurrencyConversion(
        _ text: String,
        rates: [String: Double],
        resolver: SymbolResolver
    ) -> LineOutcome? {
        let pattern = #"^(.+?)\s*(\#(currencyTokens))\s*(?:to|in|->|=>|을|를)\s*(\#(currencyTokens))$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let rVal = Range(m.range(at: 1), in: text),
              let rFrom = Range(m.range(at: 2), in: text),
              let rTo = Range(m.range(at: 3), in: text) else {
            return nil
        }

        let amountExpr = String(text[rVal]).trimmingCharacters(in: .whitespaces)
        let amount: CalcNumber
        switch evaluateExpression(amountExpr, resolver: resolver) {
        case .success(let evaluated): amount = evaluated.quantity.number
        case .failure(let err): return .error(err)
        }

        let fromCode = canonicalCurrency(String(text[rFrom]))
        let toCode = canonicalCurrency(String(text[rTo]))
        guard let fromRateDouble = rates[fromCode],
              let toRateDouble = rates[toCode],
              fromRateDouble > 0, toRateDouble > 0,
              let fromRate = CalcNumber.fromDouble(fromRateDouble),
              let toRate = CalcNumber.fromDouble(toRateDouble) else {
            return .error(.incompatibleUnits)
        }

        switch CalcNumber.divide(amount, fromRate) {
        case .failure(let err): return .error(err)
        case .success(let usd):
            switch CalcNumber.multiply(usd, toRate) {
            case .failure(let err): return .error(err)
            case .success(let converted):
                let rounded = converted.roundedForCurrency(toCode)
                let digits = CalcNumber.currencyFractionDigits(for: toCode)
                let fmt = "\(rounded.formatted(maxFractionDigits: digits, fixedFractionDigits: digits)) \(toCode)"
                return .value(rounded, formatted: fmt, unit: toCode, kind: .currency)
            }
        }
    }

    public static func canonicalCurrency(_ raw: String) -> String {
        SmartMathUnitAlgebra.canonicalCurrency(raw)
    }

    // MARK: - Unit Conversion

    private static var unitGroups: [[String: Decimal]] {
        SmartMathUnitAlgebra.unitGroups
    }

    private static var allKnownUnits: Set<String> {
        SmartMathUnitAlgebra.allKnownUnits
    }

    private static func normalizeTempUnit(_ raw: String) -> String? {
        SmartMathUnitAlgebra.normalizeTempUnit(raw)
    }

    private static func evaluateUnitConversion(
        _ text: String,
        resolver: SymbolResolver
    ) -> LineOutcome? {
        let pattern = #"^(.+?)\s*([a-zA-Z가-힣°℃℉][a-zA-Z가-힣°℃℉/0-9]*)\s+(?:to|in|->|=>)\s+([a-zA-Z가-힣°℃℉][a-zA-Z가-힣°℃℉/0-9]*)$|^(.+?)\s*([a-zA-Z가-힣°℃℉][a-zA-Z가-힣°℃℉/0-9]*)\s*(?:->|=>)\s*([a-zA-Z가-힣°℃℉][a-zA-Z가-힣°℃℉/0-9]*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }

        let rVal: Range<String.Index>
        let rFrom: Range<String.Index>
        let rTo: Range<String.Index>
        if let a = Range(m.range(at: 1), in: text),
           let b = Range(m.range(at: 2), in: text),
           let c = Range(m.range(at: 3), in: text) {
            rVal = a; rFrom = b; rTo = c
        } else if let a = Range(m.range(at: 4), in: text),
                  let b = Range(m.range(at: 5), in: text),
                  let c = Range(m.range(at: 6), in: text) {
            rVal = a; rFrom = b; rTo = c
        } else {
            return nil
        }

        let fromRaw = String(text[rFrom])
        let toRaw = String(text[rTo])
        let from = fromRaw.lowercased()
        let to = toRaw.lowercased()

        // Only treat as unit conversion if at least one side is a known unit
        guard allKnownUnits.contains(from) || allKnownUnits.contains(to) else {
            return nil
        }

        let amountExpr = String(text[rVal]).trimmingCharacters(in: .whitespaces)
        let amount: CalcNumber
        switch evaluateExpression(amountExpr, resolver: resolver) {
        case .success(let evaluated): amount = evaluated.quantity.number
        case .failure(let err): return .error(err)
        }

        // Temperature
        if let tf = normalizeTempUnit(from), let tt = normalizeTempUnit(to) {
            let v = amount.doubleValue
            let celsius: Double
            switch tf {
            case "c": celsius = v
            case "f": celsius = (v - 32.0) * 5.0 / 9.0
            default: celsius = v - 273.15
            }
            let out: Double
            switch tt {
            case "c": out = celsius
            case "f": out = celsius * 9.0 / 5.0 + 32.0
            default: out = celsius + 273.15
            }
            let num = CalcNumber.fromDouble(out) ?? .double(out)
            let label = tt.uppercased()
            return .value(num, formatted: "\(num.formatted(maxFractionDigits: 4)) \(label)", unit: label, kind: .unit)
        }

        for g in unitGroups {
            if let fFactor = g[from], let tFactor = g[to] {
                switch CalcNumber.multiply(amount, .decimal(fFactor)) {
                case .failure(let err): return .error(err)
                case .success(let base):
                    switch CalcNumber.divide(base, .decimal(tFactor)) {
                    case .failure(let err): return .error(err)
                    case .success(let converted):
                        let fmt = "\(converted.formatted(maxFractionDigits: 4)) \(toRaw)"
                        return .value(converted, formatted: fmt, unit: toRaw, kind: .unit)
                    }
                }
            }
        }
        return .error(.incompatibleUnits)
    }

    // MARK: - Date Expressions

    private static func evaluateDateExpression(
        _ text: String,
        now: Date
    ) -> (formatted: String, days: CalcNumber?, unit: String?)? {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let cal = Calendar.current

        let addPat = #"^(오늘|today|\d{4}-\d{2}-\d{2})\s*([+-])\s*(\d+)\s*(일|주|개월|day|days|week|weeks|month|months)$"#
        if let regex = try? NSRegularExpression(pattern: addPat, options: .caseInsensitive),
           let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let rBase = Range(m.range(at: 1), in: text),
           let rOp = Range(m.range(at: 2), in: text),
           let rNum = Range(m.range(at: 3), in: text),
           let rUnit = Range(m.range(at: 4), in: text),
           let n = Int(text[rNum]) {
            let baseStr = String(text[rBase])
            let baseDate: Date
            if baseStr.lowercased() == "today" || baseStr == "오늘" {
                baseDate = now
            } else if let parsed = df.date(from: baseStr) {
                baseDate = parsed
            } else {
                return nil
            }
            let sign = text[rOp] == "-" ? -1 : 1
            let unit = text[rUnit].lowercased()
            let comp: Calendar.Component
            let mult: Int
            if unit.hasPrefix("주") || unit.hasPrefix("week") {
                comp = .day; mult = 7
            } else if unit.hasPrefix("개월") || unit.hasPrefix("month") {
                comp = .month; mult = 1
            } else {
                comp = .day; mult = 1
            }
            if let target = cal.date(byAdding: comp, value: sign * n * mult, to: baseDate) {
                return (df.string(from: target), nil, nil)
            }
        }

        let diffPat = #"^(\d{4}-\d{2}-\d{2})\s*-\s*(\d{4}-\d{2}-\d{2})$"#
        if let regex = try? NSRegularExpression(pattern: diffPat),
           let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let r1 = Range(m.range(at: 1), in: text),
           let r2 = Range(m.range(at: 2), in: text),
           let d1 = df.date(from: String(text[r1])),
           let d2 = df.date(from: String(text[r2])) {
            let days = cal.dateComponents([.day], from: d2, to: d1).day ?? 0
            return ("\(days)일", .decimal(Decimal(days)), "일")
        }
        return nil
    }

    // MARK: - Expression Evaluation (Natural Percent + Recursive-Descent Parser)

    private struct EvaluatedExpr {
        let quantity: CalcQuantity
        let isPercentResult: Bool
    }

    private static func evaluateExpression(
        _ rawExpr: String,
        resolver: SymbolResolver
    ) -> Result<EvaluatedExpr, CalcLineError> {
        let trimmed = rawExpr.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return .failure(.syntaxError) }

        // "50 as % of 200" or "50 is what % of 200" -> 25%
        if let regex = try? NSRegularExpression(pattern: #"^(.+?)\s+(?:as\s+%\s+of|is\s+what\s+%\s+of)\s+(.+)$"#, options: .caseInsensitive),
           let m = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let r1 = Range(m.range(at: 1), in: trimmed),
           let r2 = Range(m.range(at: 2), in: trimmed) {
            let part = evaluateExpression(String(trimmed[r1]), resolver: resolver)
            let whole = evaluateExpression(String(trimmed[r2]), resolver: resolver)
            switch (part, whole) {
            case (.success(let p), .success(let w)):
                switch SmartMathUnitAlgebra.combineMulDiv(p.quantity, w.quantity, isMul: false, rates: resolver.rates) {
                case .failure(let err): return .failure(err)
                case .success(let ratio):
                    switch CalcNumber.multiply(ratio.number, .hundred) {
                    case .failure(let err): return .failure(err)
                    case .success(let pct):
                        return .success(EvaluatedExpr(quantity: CalcQuantity(number: pct, unit: nil), isPercentResult: true))
                    }
                }
            case (.failure(let err), _): return .failure(err)
            case (_, .failure(let err)): return .failure(err)
            }
        }

        let normalized = normalizeNaturalPercent(trimmed)
        let tokens: [Token]
        switch tokenize(normalized) {
        case .success(let t): tokens = t
        case .failure(let err): return .failure(err)
        }
        guard !tokens.isEmpty else { return .failure(.syntaxError) }

        var pos = 0
        switch parseAddSub(tokens: tokens, pos: &pos, resolver: resolver) {
        case .failure(let err): return .failure(err)
        case .success(let val):
            guard pos == tokens.count else { return .failure(.syntaxError) }
            guard val.number.isFinite else { return .failure(.overflow) }
            return .success(EvaluatedExpr(quantity: val, isPercentResult: false))
        }
    }

    private static func normalizeNaturalPercent(_ text: String) -> String {
        let s = text.trimmingCharacters(in: .whitespaces)
        // "80000에서 15% 할인" -> "(80000) * (1 - (15) / 100)"
        if let regex = try? NSRegularExpression(pattern: #"^(.+?)\s*에서\s*([0-9.,]+)\s*%\s*할인$"#),
           let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let r1 = Range(m.range(at: 1), in: s), let r2 = Range(m.range(at: 2), in: s) {
            return "(\(s[r1])) * (1 - (\(s[r2])) / 100)"
        }
        // "80000에서 15% 추가" / "인상" -> "(80000) * (1 + (15) / 100)"
        if let regex = try? NSRegularExpression(pattern: #"^(.+?)\s*에서\s*([0-9.,]+)\s*%\s*(?:추가|인상)$"#),
           let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let r1 = Range(m.range(at: 1), in: s), let r2 = Range(m.range(at: 2), in: s) {
            return "(\(s[r1])) * (1 + (\(s[r2])) / 100)"
        }
        // "50000의 20%" -> "(50000) * ((20) / 100)"
        if let regex = try? NSRegularExpression(pattern: #"^(.+?)\s*의\s*([0-9.,]+)\s*%$"#),
           let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let r1 = Range(m.range(at: 1), in: s), let r2 = Range(m.range(at: 2), in: s) {
            return "(\(s[r1])) * ((\(s[r2])) / 100)"
        }
        // "20% of 500"
        if let regex = try? NSRegularExpression(pattern: #"^([0-9.,]+)\s*%\s+of\s+(.+)$"#, options: .caseInsensitive),
           let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let r1 = Range(m.range(at: 1), in: s), let r2 = Range(m.range(at: 2), in: s) {
            return "(\(s[r2])) * ((\(s[r1])) / 100)"
        }
        // "15% off 200"
        if let regex = try? NSRegularExpression(pattern: #"^([0-9.,]+)\s*%\s+off\s+(.+)$"#, options: .caseInsensitive),
           let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let r1 = Range(m.range(at: 1), in: s), let r2 = Range(m.range(at: 2), in: s) {
            return "(\(s[r2])) * (1 - (\(s[r1])) / 100)"
        }
        // "10% on 200"
        if let regex = try? NSRegularExpression(pattern: #"^([0-9.,]+)\s*%\s+on\s+(.+)$"#, options: .caseInsensitive),
           let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let r1 = Range(m.range(at: 1), in: s), let r2 = Range(m.range(at: 2), in: s) {
            return "(\(s[r2])) * (1 + (\(s[r1])) / 100)"
        }
        return s
    }

    // MARK: - Tokenizer & Recursive-Descent Parser

    private enum Token: Equatable {
        case number(CalcNumber)
        case ident(String)
        case lineRef(Int)
        case danglingRef
        case op(Character)
        case cmpOp(String)
        case percent
        case lparen
        case rparen
        case colon
        case comma
    }

    private static func tokenize(_ s: String) -> Result<[Token], CalcLineError> {
        var tokens: [Token] = []
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c.isWhitespace {
                i = s.index(after: i)
            } else if c.isNumber || c == "." {
                var end = i
                var sawDot = false
                var sawExp = false
                while end < s.endIndex {
                    let ch = s[end]
                    if ch.isNumber {
                        end = s.index(after: end)
                    } else if ch == "," {
                        // Allow thousands separator only when followed by 3 digits and before decimal/exponent
                        if sawDot || sawExp { return .failure(.syntaxError) }
                        let next1 = s.index(after: end)
                        // Inside parentheses a comma not followed by exactly 3 digits separates arguments.
                        let digits = s[next1...].prefix(while: { $0.isNumber }).count
                        let depth = tokens.reduce(0) { $0 + ($1 == .lparen ? 1 : ($1 == .rparen ? -1 : 0)) }
                        if depth > 0 && digits != 3 { break }
                        guard next1 < s.endIndex, s[next1].isNumber else { return .failure(.syntaxError) }
                        end = next1
                    } else if ch == "." && !sawDot && !sawExp {
                        sawDot = true
                        end = s.index(after: end)
                    } else if (ch == "e" || ch == "E") && !sawExp {
                        let nextIdx = s.index(after: end)
                        if nextIdx < s.endIndex && (s[nextIdx].isNumber || s[nextIdx] == "+" || s[nextIdx] == "-") {
                            sawExp = true
                            end = s.index(after: nextIdx)
                        } else {
                            break
                        }
                    } else {
                        break
                    }
                }
                let rawNum = String(s[i..<end])
                if rawNum.contains(",,") || rawNum.hasSuffix(",") {
                    return .failure(.syntaxError)
                }
                guard let num = CalcNumber.parse(rawNum) else {
                    return .failure(.syntaxError)
                }
                tokens.append(.number(num))
                i = end
            } else if c == "@" {
                let next = s.index(after: i)
                if next < s.endIndex && s[next].isNumber {
                    var end = next
                    while end < s.endIndex && s[end].isNumber {
                        end = s.index(after: end)
                    }
                    if let n = Int(s[next..<end]), n > 0 {
                        tokens.append(.lineRef(n))
                        i = end
                    } else {
                        return .failure(.danglingLineReference)
                    }
                } else {
                    var end = next
                    while end < s.endIndex && (s[end].isLetter || s[end] == "_") {
                        end = s.index(after: end)
                    }
                    let tag = String(s[next..<end]).lowercased()
                    if tag == "missing" || tag == "deleted" {
                        tokens.append(.danglingRef)
                        i = end
                    } else {
                        return .failure(.syntaxError)
                    }
                }
            } else if c == "(" {
                tokens.append(.lparen); i = s.index(after: i)
            } else if c == ")" {
                tokens.append(.rparen); i = s.index(after: i)
            } else if c == ":" {
                tokens.append(.colon); i = s.index(after: i)
            } else if c == "," {
                tokens.append(.comma); i = s.index(after: i)
            } else if c == "%" {
                tokens.append(.percent); i = s.index(after: i)
            } else if "+-*/^".contains(c) {
                tokens.append(.op(c)); i = s.index(after: i)
            } else if c == "×" {
                tokens.append(.op("*")); i = s.index(after: i)
            } else if c == "÷" {
                tokens.append(.op("/")); i = s.index(after: i)
            } else if c == "=" || c == "!" || c == "<" || c == ">" {
                let next = s.index(after: i)
                if next < s.endIndex {
                    let two = String([c, s[next]])
                    if two == "==" || two == "!=" || two == "<=" || two == ">=" || two == "<>" {
                        tokens.append(.cmpOp(two))
                        i = s.index(after: next)
                        continue
                    }
                }
                if c == "=" || c == "<" || c == ">" {
                    tokens.append(.cmpOp(String(c)))
                    i = next
                } else {
                    return .failure(.syntaxError)
                }
            } else if c.isLetter || c == "_" {
                var end = i
                while end < s.endIndex && (s[end].isLetter || s[end].isNumber || s[end] == "_") {
                    end = s.index(after: end)
                }
                tokens.append(.ident(String(s[i..<end])))
                i = end
            } else {
                return .failure(.syntaxError)
            }
        }
        return .success(tokens)
    }

    private static func parseAddSub(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        var left: CalcQuantity
        switch parseMulDiv(tokens: tokens, pos: &pos, resolver: resolver) {
        case .success(let v): left = v
        case .failure(let err): return .failure(err)
        }

        while pos < tokens.count {
            if case .op(let c) = tokens[pos], c == "+" || c == "-" {
                pos += 1
                // Check for Soulver percentage addition/subtraction: "A + B%" -> A * (1 + B/100)
                let savedPos = pos
                if let pctVal = tryParseTrailingPercentTerm(tokens: tokens, pos: &pos, resolver: resolver) {
                    switch pctVal {
                    case .failure(let err): return .failure(err)
                    case .success(let p):
                        switch CalcNumber.divide(p.number, .hundred) {
                        case .failure(let err): return .failure(err)
                        case .success(let frac):
                            let factorRes = (c == "+")
                                ? CalcNumber.add(.one, frac)
                                : CalcNumber.subtract(.one, frac)
                            switch factorRes {
                            case .failure(let err): return .failure(err)
                            case .success(let factor):
                                switch CalcNumber.multiply(left.number, factor) {
                                case .failure(let err): return .failure(err)
                                case .success(let next):
                                    left = CalcQuantity(number: next, unit: left.unit)
                                }
                            }
                        }
                    }
                    continue
                }
                pos = savedPos

                let right: CalcQuantity
                switch parseMulDiv(tokens: tokens, pos: &pos, resolver: resolver) {
                case .success(let v): right = v
                case .failure(let err): return .failure(err)
                }
                let combined = SmartMathUnitAlgebra.combineAddSub(left, right, isAdd: c == "+", rates: resolver.rates)
                switch combined {
                case .success(let v): left = v
                case .failure(let err): return .failure(err)
                }
            } else {
                break
            }
        }
        return .success(left)
    }

    /// Parses a term immediately followed by `%` when not followed by `*`, `/`, or `^`
    /// so `100 + 20% + 10%` computes `(100 * 1.2) * 1.1 = 132`.
    private static func tryParseTrailingPercentTerm(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError>? {
        let start = pos
        let baseRes = parsePrimary(tokens: tokens, pos: &pos, resolver: resolver)
        if pos < tokens.count && tokens[pos] == .percent {
            let afterPercent = pos + 1
            if afterPercent < tokens.count, case .op(let nextOp) = tokens[afterPercent],
               nextOp == "*" || nextOp == "/" || nextOp == "^" {
                pos = start
                return nil
            }
            pos = afterPercent
            return baseRes
        }
        pos = start
        return nil
    }

    private static func parseMulDiv(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        var left: CalcQuantity
        switch parseUnary(tokens: tokens, pos: &pos, resolver: resolver) {
        case .success(let v): left = v
        case .failure(let err): return .failure(err)
        }

        while pos < tokens.count {
            if case .op(let c) = tokens[pos], c == "*" || c == "/" {
                pos += 1
                let right: CalcQuantity
                switch parseUnary(tokens: tokens, pos: &pos, resolver: resolver) {
                case .success(let v): right = v
                case .failure(let err): return .failure(err)
                }
                let combined = SmartMathUnitAlgebra.combineMulDiv(left, right, isMul: c == "*", rates: resolver.rates)
                switch combined {
                case .success(let v): left = v
                case .failure(let err): return .failure(err)
                }
            } else {
                break
            }
        }
        return .success(left)
    }

    /// Unary minus/plus binds looser than power (`-2^2 == -4`, `(-2)^2 == 4`),
    /// while exponents accept unary signs (`2^-3 == 0.125`).
    private static func parseUnary(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        guard pos < tokens.count else { return .failure(.syntaxError) }
        if case .op("-") = tokens[pos] {
            pos += 1
            return parseUnary(tokens: tokens, pos: &pos, resolver: resolver)
                .map { CalcQuantity(number: $0.number.negated(), unit: $0.unit) }
        }
        if case .op("+") = tokens[pos] {
            pos += 1
            return parseUnary(tokens: tokens, pos: &pos, resolver: resolver)
        }
        return parsePower(tokens: tokens, pos: &pos, resolver: resolver)
    }

    private static func parsePower(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        var base: CalcQuantity
        switch parsePostfix(tokens: tokens, pos: &pos, resolver: resolver) {
        case .success(let v): base = v
        case .failure(let err): return .failure(err)
        }
        if pos < tokens.count, case .op("^") = tokens[pos] {
            pos += 1
            switch parseUnary(tokens: tokens, pos: &pos, resolver: resolver) {
            case .failure(let err): return .failure(err)
            case .success(let exp):
                return CalcNumber.power(base.number, exp.number).map {
                    CalcQuantity(number: $0, unit: base.unit)
                }
            }
        }
        return .success(base)
    }

    private static func parsePostfix(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        var val: CalcQuantity
        switch parsePrimary(tokens: tokens, pos: &pos, resolver: resolver) {
        case .success(let v): val = v
        case .failure(let err): return .failure(err)
        }
        while pos < tokens.count && tokens[pos] == .percent {
            pos += 1
            switch CalcNumber.divide(val.number, .hundred) {
            case .success(let d): val = CalcQuantity(number: d, unit: val.unit)
            case .failure(let err): return .failure(err)
            }
        }
        return .success(val)
    }

    private static func parsePrimary(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        guard pos < tokens.count else { return .failure(.syntaxError) }
        switch tokens[pos] {
        case .number(let n):
            pos += 1
            if pos < tokens.count, case .ident(let rawUnit) = tokens[pos] {
                let nextIsCall = (pos + 1 < tokens.count && tokens[pos + 1] == .lparen)
                if !nextIsCall,
                   let unit = SmartMathUnitAlgebra.standaloneUnitDisplay(rawUnit, rates: resolver.rates) {
                    pos += 1
                    return .success(CalcQuantity(number: n, unit: unit))
                }
            }
            return .success(CalcQuantity(number: n, unit: nil))
        case .lineRef(let n):
            pos += 1
            return resolver.resolveLineRef(n)
        case .danglingRef:
            pos += 1
            return .failure(.danglingLineReference)
        case .lparen:
            pos += 1
            let inner = parseAddSub(tokens: tokens, pos: &pos, resolver: resolver)
            guard case .success(let val) = inner else { return inner }
            guard pos < tokens.count && tokens[pos] == .rparen else { return .failure(.syntaxError) }
            pos += 1
            return .success(val)
        case .ident(let name):
            if name.lowercased() == "if" {
                pos += 1
                return parseInlineConditional(tokens: tokens, pos: &pos, resolver: resolver)
            }
            pos += 1
            if pos < tokens.count && tokens[pos] == .lparen {
                pos += 1
                return parseFunctionCall(name: name, tokens: tokens, pos: &pos, resolver: resolver)
            }
            return resolver.resolveIdentifier(name)
        default:
            return .failure(.syntaxError)
        }
    }

    private static func parseInlineConditional(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        let condRes = parseComparison(items: tokens, pos: &pos, resolver: resolver)
        guard case .success(let isTrue) = condRes else {
            if case .failure(let err) = condRes { return .failure(err) }
            return .failure(.syntaxError)
        }
        guard pos < tokens.count, case .ident(let thenKw) = tokens[pos], thenKw.lowercased() == "then" else {
            return .failure(.syntaxError)
        }
        pos += 1

        if isTrue {
            let valRes = parseAddSub(tokens: tokens, pos: &pos, resolver: resolver)
            guard case .success(let val) = valRes else { return valRes }
            guard pos < tokens.count, case .ident(let elseKw) = tokens[pos], elseKw.lowercased() == "else" else {
                return .failure(.syntaxError)
            }
            pos += 1
            guard skipInlineBranch(tokens: tokens, pos: &pos) else {
                return .failure(.syntaxError)
            }
            return .success(val)
        } else {
            guard skipInlineBranch(tokens: tokens, pos: &pos, stopAtElse: true) else {
                return .failure(.syntaxError)
            }
            guard pos < tokens.count, case .ident(let elseKw) = tokens[pos], elseKw.lowercased() == "else" else {
                return .failure(.syntaxError)
            }
            pos += 1
            return parseAddSub(tokens: tokens, pos: &pos, resolver: resolver)
        }
    }

    private static func skipInlineBranch(
        tokens: [Token],
        pos: inout Int,
        stopAtElse: Bool = false
    ) -> Bool {
        let start = pos
        var parenDepth = 0
        var ifDepth = 0
        while pos < tokens.count {
            switch tokens[pos] {
            case .lparen:
                parenDepth += 1
                pos += 1
            case .rparen:
                if parenDepth == 0 {
                    return pos > start
                }
                parenDepth -= 1
                pos += 1
            case .comma:
                if parenDepth == 0 {
                    return pos > start
                }
                pos += 1
            case .ident(let w):
                let lw = w.lowercased()
                if parenDepth == 0 {
                    if lw == "if" {
                        ifDepth += 1
                    } else if lw == "else" {
                        if ifDepth == 0 {
                            return stopAtElse && pos > start
                        } else {
                            ifDepth -= 1
                        }
                    }
                }
                pos += 1
            default:
                pos += 1
            }
        }
        return !stopAtElse && pos > start
    }

    private static func parseFunctionCall(
        name: String,
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<CalcQuantity, CalcLineError> {
        let lower = name.lowercased()

        // Range aggregate functions: sum(line1:line3), avg(@1:@4)
        if (lower == "sum" || lower == "avg" || lower == "average" || lower == "min" || lower == "max"),
           let rangeRes = tryParseLineRangeArgs(tokens: tokens, pos: &pos, resolver: resolver) {
            switch rangeRes {
            case .failure(let err): return .failure(err)
            case .success(let values):
                return evaluateAggregate(lower, values: values, rates: resolver.rates)
            }
        }

        // Standard 1-or-more argument list
        var args: [CalcQuantity] = []
        while pos < tokens.count && tokens[pos] != .rparen {
            switch parseAddSub(tokens: tokens, pos: &pos, resolver: resolver) {
            case .failure(let err): return .failure(err)
            case .success(let v): args.append(v)
            }
            if pos < tokens.count && tokens[pos] == .comma {
                pos += 1
            } else {
                break
            }
        }
        guard pos < tokens.count && tokens[pos] == .rparen else {
            return .failure(.syntaxError)
        }
        pos += 1

        if lower == "sum" || lower == "avg" || lower == "average" || lower == "min" || lower == "max" {
            return evaluateAggregate(lower, values: args, rates: resolver.rates)
        }

        if let finResult = evaluateFinancialFunction(lower, args: args, rates: resolver.rates) {
            return finResult
        }

        guard let arg = args.first else { return .failure(.syntaxError) }
        let dv = arg.number.doubleValue

        switch lower {
        case "sqrt":
            guard dv >= 0 else { return .failure(.domainError) }
            let r = sqrt(dv)
            return r.isFinite
                ? .success(CalcQuantity(number: CalcNumber.fromDouble(r) ?? .double(r), unit: nil))
                : .failure(.overflow)
        case "abs":
            if case .decimal(let d) = arg.number {
                return .success(CalcQuantity(number: .decimal(d < 0 ? -d : d), unit: arg.unit))
            }
            return .success(CalcQuantity(number: .double(abs(dv)), unit: arg.unit))
        case "round":
            let scale = args.count >= 2 ? Int(args[1].number.doubleValue.rounded()) : 0
            return .success(CalcQuantity(number: arg.number.rounded(scale: max(0, min(scale, 10)), mode: .plain), unit: arg.unit))
        case "floor":
            return .success(CalcQuantity(number: arg.number.rounded(scale: 0, mode: .down), unit: arg.unit))
        case "ceil":
            return .success(CalcQuantity(number: arg.number.rounded(scale: 0, mode: .up), unit: arg.unit))
        case "sin":
            return .success(CalcQuantity(number: .double(sin(dv)), unit: nil))
        case "cos":
            return .success(CalcQuantity(number: .double(cos(dv)), unit: nil))
        case "tan":
            let r = tan(dv)
            return r.isFinite ? .success(CalcQuantity(number: .double(r), unit: nil)) : .failure(.overflow)
        case "ln":
            guard dv > 0 else { return .failure(.domainError) }
            return .success(CalcQuantity(number: .double(log(dv)), unit: nil))
        case "log":
            guard dv > 0 else { return .failure(.domainError) }
            return .success(CalcQuantity(number: .double(log10(dv)), unit: nil))
        default:
            return .failure(.undefinedIdentifier)
        }
    }

    private static func tryParseLineRangeArgs(
        tokens: [Token],
        pos: inout Int,
        resolver: SymbolResolver
    ) -> Result<[CalcQuantity], CalcLineError>? {
        let saved = pos
        guard let startLine = extractLineRefToken(tokens: tokens, pos: &pos),
              pos < tokens.count && tokens[pos] == .colon else {
            pos = saved
            return nil
        }
        pos += 1
        guard let endLine = extractLineRefToken(tokens: tokens, pos: &pos),
              pos < tokens.count && tokens[pos] == .rparen else {
            pos = saved
            return nil
        }
        pos += 1
        return resolver.resolveRange(startLine, endLine)
    }

    private static func extractLineRefToken(tokens: [Token], pos: inout Int) -> Int? {
        guard pos < tokens.count else { return nil }
        switch tokens[pos] {
        case .lineRef(let n):
            pos += 1
            return n
        case .ident(let s):
            let lower = s.lowercased()
            if lower.hasPrefix("line"), let n = Int(lower.dropFirst(4)), n > 0 {
                pos += 1
                return n
            }
            if s.hasPrefix("줄"), let n = Int(s.dropFirst(1)), n > 0 {
                pos += 1
                return n
            }
            return nil
        default:
            return nil
        }
    }

    private static func evaluateAggregate(
        _ fn: String,
        values: [CalcQuantity],
        rates: [String: Double]
    ) -> Result<CalcQuantity, CalcLineError> {
        let op: CalcAggregateOp
        switch fn {
        case "sum": op = .sum
        case "avg", "average": op = .avg
        case "min": op = .min
        case "max": op = .max
        default: return .failure(.undefinedIdentifier)
        }
        return SmartMathUnitAlgebra.aggregate(values, op: op, rates: rates)
    }

    /// Financial functions aligned with Soulver workflows:
    /// - `compound(principal, rate, periods [, compoundsPerYear])` / `fv(...)`
    /// - `pmt(principal, annualRate, months)` / `loan(...)` / `mortgage(...)`
    /// - `roi(initialCost, finalValue)` -> percentage (`%`)
    private static func evaluateFinancialFunction(
        _ fn: String,
        args: [CalcQuantity],
        rates: [String: Double]
    ) -> Result<CalcQuantity, CalcLineError>? {
        switch fn {
        case "compound", "fv":
            guard args.count == 3 || args.count == 4 else { return .failure(.syntaxError) }
            let principal = args[0].number.doubleValue
            let rate = args[1].number.doubleValue
            let periods = args[2].number.doubleValue
            let freq = args.count == 4 ? args[3].number.doubleValue : 1.0
            guard principal.isFinite, rate.isFinite, periods.isFinite, freq.isFinite else {
                return .failure(.overflow)
            }
            guard principal >= 0, rate >= 0, periods >= 0, freq > 0 else {
                return .failure(.domainError)
            }
            if principal == 0 {
                return .success(CalcQuantity(number: .zero, unit: args[0].unit))
            }
            if rate == 0 || periods == 0 {
                return .success(CalcQuantity(number: args[0].number, unit: args[0].unit))
            }
            let periodicRate = rate / freq
            let totalPeriods = periods * freq
            let base = 1.0 + periodicRate
            guard base.isFinite, totalPeriods.isFinite else { return .failure(.overflow) }
            let factor = pow(base, totalPeriods)
            if factor.isNaN { return .failure(.domainError) }
            guard factor.isFinite else { return .failure(.overflow) }
            let result = principal * factor
            guard result.isFinite else { return .failure(.overflow) }
            return .success(CalcQuantity(number: CalcNumber.fromDouble(result) ?? .double(result), unit: args[0].unit))

        case "pmt", "loan", "mortgage":
            guard args.count == 3 else { return .failure(.syntaxError) }
            let principal = args[0].number.doubleValue
            let annualRate = args[1].number.doubleValue
            let months = args[2].number.doubleValue
            guard principal.isFinite, annualRate.isFinite, months.isFinite else {
                return .failure(.overflow)
            }
            guard principal >= 0, annualRate >= 0, months > 0 else {
                return .failure(.domainError)
            }
            if principal == 0 {
                return .success(CalcQuantity(number: .zero, unit: args[0].unit))
            }
            if annualRate == 0 {
                return CalcNumber.divide(args[0].number, args[2].number)
                    .map { CalcQuantity(number: $0, unit: args[0].unit) }
            }
            let monthlyRate = annualRate / 12.0
            let logFactor = months * log1p(monthlyRate)
            guard logFactor.isFinite, logFactor <= 709.0 else { return .failure(.overflow) }
            let factor = exp(logFactor)
            let denom = expm1(logFactor)
            guard factor.isFinite, denom.isFinite, denom != 0 else { return .failure(.overflow) }
            let payment = principal * (monthlyRate * factor) / denom
            if payment.isNaN { return .failure(.domainError) }
            guard payment.isFinite else { return .failure(.overflow) }
            return .success(CalcQuantity(number: CalcNumber.fromDouble(payment) ?? .double(payment), unit: args[0].unit))

        case "roi":
            guard args.count == 2 else { return .failure(.syntaxError) }
            let cost = args[0].number.doubleValue
            let finalValue = args[1].number.doubleValue
            guard cost.isFinite, finalValue.isFinite else { return .failure(.overflow) }
            if cost == 0 { return .failure(.divisionByZero) }
            if cost < 0 { return .failure(.domainError) }
            switch SmartMathUnitAlgebra.combineAddSub(args[1], args[0], isAdd: false, rates: rates) {
            case .failure(let err): return .failure(err)
            case .success(let gain):
                switch SmartMathUnitAlgebra.combineMulDiv(gain, args[0], isMul: false, rates: rates) {
                case .failure(let err): return .failure(err)
                case .success(let ratio):
                    return CalcNumber.multiply(ratio.number, .hundred)
                        .map { CalcQuantity(number: $0, unit: "%") }
                }
            }

        default:
            return nil
        }
    }
}
