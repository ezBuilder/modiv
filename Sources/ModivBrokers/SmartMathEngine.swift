import Foundation

// MARK: - Natural Language Smart Calculator Models (Soulver 3 + Numi Replacement)

public struct CalcSheet: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var title: String
    public var content: String
    public var updatedAt: Date

    public init(id: UUID = UUID(), title: String, content: String, updatedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.content = content
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, content, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date(timeIntervalSince1970: 0)
    }

    public static let builtInSamples: [CalcSheet] = [
        CalcSheet(
            title: "월간 생활비 · 예산",
            content: """
            # 월간 고정 지출 계산
            월세 = 850,000
            관리비 = 120,000
            식비 = 450,000
            소계
            예비비 = @5의 15%
            합계
            """
        ),
        CalcSheet(
            title: "SaaS 견적 · 환율",
            content: """
            # 해외 구독 환율 변환
            199 USD to KRW
            35,000원 -> USD
            120,000에서 20% 할인
            prev + 10%
            """
        ),
        CalcSheet(
            title: "단위 · 평수 · 날짜",
            content: """
            # 실생활 단위 변환
            32평 to m2
            84 m2 to 평
            2.5 TB to GB
            100 km to mile
            오늘 + 90일
            """
        )
    ]
}

public struct CalcLineResult: Identifiable, Sendable, Equatable {
    public var id: Int { lineIndex }
    public let lineIndex: Int
    public let rawText: String
    public let numericValue: Double?
    public let formatted: String
    public let unitLabel: String?
    public let assignedVariable: String?
    public let kind: CalcLineKind
    public let error: CalcLineError?

    public init(
        lineIndex: Int,
        rawText: String,
        numericValue: Double?,
        formatted: String,
        unitLabel: String? = nil,
        assignedVariable: String? = nil,
        kind: CalcLineKind = .expression,
        error: CalcLineError? = nil
    ) {
        self.lineIndex = lineIndex
        self.rawText = rawText
        self.numericValue = numericValue
        self.formatted = formatted
        self.unitLabel = unitLabel
        self.assignedVariable = assignedVariable
        self.kind = kind
        self.error = error
    }
}

public struct CalcSheetEvaluation: Sendable, Equatable {
    public let lines: [CalcLineResult]
    public let grandTotal: Double
    public let average: Double
    public let numericCount: Int
    public let grandTotalValue: Double?
    public let averageValue: Double?
    public let grandTotalFormatted: String?
    public let averageFormatted: String?
    public let summaryUnitLabel: String?
    public let summaryError: CalcLineError?

    public init(
        lines: [CalcLineResult],
        grandTotal: Double,
        average: Double,
        numericCount: Int,
        grandTotalValue: Double? = nil,
        averageValue: Double? = nil,
        grandTotalFormatted: String? = nil,
        averageFormatted: String? = nil,
        summaryUnitLabel: String? = nil,
        summaryError: CalcLineError? = nil
    ) {
        self.lines = lines
        self.grandTotal = grandTotal
        self.average = average
        self.numericCount = numericCount
        self.grandTotalValue = grandTotalValue ?? (summaryError == nil ? grandTotal : nil)
        self.averageValue = averageValue ?? (summaryError == nil ? average : nil)
        self.grandTotalFormatted = grandTotalFormatted ?? (summaryError == nil ? SmartMathEngine.formatNumber(grandTotal) : nil)
        self.averageFormatted = averageFormatted ?? (summaryError == nil ? SmartMathEngine.formatNumber(average) : nil)
        self.summaryUnitLabel = summaryUnitLabel
        self.summaryError = summaryError
    }
}

// MARK: - SmartMathEngine (Decimal + Line Refs + Multi-Note + Offline FX + Units + Dates)

public final class SmartMathEngine: @unchecked Sendable {
    public static let shared = SmartMathEngine()

    /// Offline reference FX rates (per 1 USD, fixed reference date, user-editable, zero network).
    public static let defaultRatesReferenceDate = "2026-01-01"
    public static let defaultRatesPerUSD: [String: Double] = [
        "USD": 1.0,
        "KRW": 1400.0,
        "JPY": 152.0,
        "EUR": 0.92,
        "GBP": 0.79,
        "CNY": 7.25
    ]

    private let lock = NSLock()
    private var sheets: [CalcSheet] = CalcSheet.builtInSamples
    private var selectedID: UUID? = CalcSheet.builtInSamples.first?.id
    private var deletedStack: [DeletedCalcSheetRecord] = []
    private var ratesPerUSD: [String: Double] = SmartMathEngine.defaultRatesPerUSD
    private var ratesRefDate: String = SmartMathEngine.defaultRatesReferenceDate
    private var customRatesModified: Bool = false
    public var onPersistSheets: (@Sendable (String) -> Void)?

    public init() {}

    // MARK: - Multi-Note Management

    public func currentSheets() -> [CalcSheet] {
        lock.lock()
        defer { lock.unlock() }
        return sheets
    }

    public func selectedSheetID() -> UUID? {
        lock.lock()
        defer { lock.unlock() }
        if let id = selectedID, sheets.contains(where: { $0.id == id }) {
            return id
        }
        return sheets.first?.id
    }

    public func setSelectedSheetID(_ id: UUID?) {
        lock.lock()
        selectedID = id
        lock.unlock()
        persistLockedSnapshot()
    }

    public func setSheets(_ updated: [CalcSheet]) {
        lock.lock()
        sheets = updated.isEmpty ? [CalcSheet(title: "Note 1", content: "")] : updated
        if let cur = selectedID, !sheets.contains(where: { $0.id == cur }) {
            selectedID = sheets.first?.id
        }
        lock.unlock()
        persistLockedSnapshot()
    }

    @discardableResult
    public func createSheet(title: String, content: String = "") -> CalcSheet {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let sheet = CalcSheet(title: cleanTitle.isEmpty ? "Note" : cleanTitle, content: content)
        lock.lock()
        sheets.append(sheet)
        selectedID = sheet.id
        lock.unlock()
        persistLockedSnapshot()
        return sheet
    }

    @discardableResult
    public func renameSheet(id: UUID, title: String) -> Bool {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        lock.lock()
        guard let idx = sheets.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return false
        }
        sheets[idx].title = clean
        sheets[idx].updatedAt = Date()
        lock.unlock()
        persistLockedSnapshot()
        return true
    }

    @discardableResult
    public func updateSheetContent(id: UUID, newContent: String, adjustLineRefs: Bool = true) -> String {
        lock.lock()
        guard let idx = sheets.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return newContent
        }
        let oldContent = sheets[idx].content
        let finalContent = adjustLineRefs
            ? SmartCalcLineRefRewriter.adjustReferences(oldContent: oldContent, newContent: newContent)
            : newContent
        sheets[idx].content = finalContent
        sheets[idx].updatedAt = Date()
        lock.unlock()
        persistLockedSnapshot()
        return finalContent
    }

    @discardableResult
    public func deleteSheet(id: UUID, fallbackTitle: String = "Note 1") -> DeletedCalcSheetRecord? {
        lock.lock()
        guard let idx = sheets.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return nil
        }
        let removed = sheets.remove(at: idx)
        let record = DeletedCalcSheetRecord(sheet: removed, originalIndex: idx)
        deletedStack.append(record)
        if deletedStack.count > 20 {
            deletedStack.removeFirst(deletedStack.count - 20)
        }
        if sheets.isEmpty {
            let blank = CalcSheet(title: fallbackTitle, content: "")
            sheets = [blank]
            selectedID = blank.id
        } else if selectedID == id {
            let nextIdx = min(idx, sheets.count - 1)
            selectedID = sheets[nextIdx].id
        }
        lock.unlock()
        persistLockedSnapshot()
        return record
    }

    @discardableResult
    public func undoLastDelete() -> CalcSheet? {
        lock.lock()
        guard let record = deletedStack.popLast() else {
            lock.unlock()
            return nil
        }
        // If only a freshly auto-created empty placeholder exists, replace it cleanly
        if sheets.count == 1 && sheets[0].content.isEmpty && record.originalIndex == 0 {
            sheets = [record.sheet]
        } else {
            let insertIdx = max(0, min(record.originalIndex, sheets.count))
            sheets.insert(record.sheet, at: insertIdx)
        }
        selectedID = record.sheet.id
        lock.unlock()
        persistLockedSnapshot()
        return record.sheet
    }

    public func canUndoDelete() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !deletedStack.isEmpty
    }

    public func lastDeletedSheetTitle() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return deletedStack.last?.sheet.title
    }

    public func searchSheets(query: String) -> [CalcSheetSearchResult] {
        CalcNotePersistenceCodec.search(sheets: currentSheets(), query: query)
    }

    // MARK: - Persistence & Legacy Migration

    public func importSheetsJSON(_ json: String, defaultFirstTitle: String = "Imported Note") {
        guard let snap = CalcNotePersistenceCodec.decodeSnapshot(from: json, defaultFirstTitle: defaultFirstTitle) else {
            return
        }
        lock.lock()
        sheets = snap.sheets
        selectedID = snap.selectedSheetID ?? snap.sheets.first?.id
        if let customRates = snap.customRatesPerUSD, !customRates.isEmpty {
            for (k, v) in customRates where v > 0 {
                ratesPerUSD[k.uppercased()] = v
            }
            customRatesModified = true
        }
        if let refDate = snap.ratesReferenceDate, !refDate.isEmpty {
            ratesRefDate = refDate
        }
        lock.unlock()
    }

    public func exportSheetsJSON() -> String {
        let snap = makeSnapshot()
        return CalcNotePersistenceCodec.encodeSnapshot(snap) ?? "[]"
    }

    public func flushPersistence() {
        persistLockedSnapshot()
    }

    private func makeSnapshot() -> CalcNoteStoreSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return CalcNoteStoreSnapshot(
            schemaVersion: CalcNoteStoreSnapshot.currentSchemaVersion,
            sheets: sheets,
            selectedSheetID: selectedID,
            customRatesPerUSD: customRatesModified ? ratesPerUSD : nil,
            ratesReferenceDate: ratesRefDate
        )
    }

    private func persistLockedSnapshot() {
        lock.lock()
        let snap = CalcNoteStoreSnapshot(
            schemaVersion: CalcNoteStoreSnapshot.currentSchemaVersion,
            sheets: sheets,
            selectedSheetID: selectedID,
            customRatesPerUSD: customRatesModified ? ratesPerUSD : nil,
            ratesReferenceDate: ratesRefDate
        )
        let cb = onPersistSheets
        lock.unlock()
        if let json = CalcNotePersistenceCodec.encodeSnapshot(snap) {
            cb?(json)
        }
    }

    // MARK: - Offline FX Rates

    public func currentRates() -> [String: Double] {
        lock.lock()
        defer { lock.unlock() }
        return ratesPerUSD
    }

    public func ratesReferenceDate() -> String {
        lock.lock()
        defer { lock.unlock() }
        return ratesRefDate
    }

    public func hasCustomRates() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return customRatesModified
    }

    public func updateRate(currency: String, perUSD: Double) {
        let code = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty, perUSD > 0, perUSD.isFinite else { return }
        lock.lock()
        ratesPerUSD[code] = perUSD
        customRatesModified = true
        lock.unlock()
        persistLockedSnapshot()
    }

    public func resetRatesToDefault() {
        lock.lock()
        ratesPerUSD = Self.defaultRatesPerUSD
        ratesRefDate = Self.defaultRatesReferenceDate
        customRatesModified = false
        lock.unlock()
        persistLockedSnapshot()
    }

    // MARK: - Evaluation & Markdown Export

    public func evaluateSheet(content: String, now: Date = Date()) -> CalcSheetEvaluation {
        SmartMathSheetEvaluator.evaluate(content: content, rates: currentRates(), now: now)
    }

    public static func evaluateArithmetic(_ expr: String, env: [String: Double] = [:]) -> Double? {
        var lines: [String] = []
        for (k, v) in env.sorted(by: { $0.key < $1.key }) {
            lines.append("\(k) = \(v)")
        }
        lines.append(expr)
        let eval = SmartMathSheetEvaluator.evaluate(
            content: lines.joined(separator: "\n"),
            rates: defaultRatesPerUSD
        )
        return eval.lines.last?.numericValue
    }

    public func exportMarkdown(sheet: CalcSheet) -> String {
        let eval = evaluateSheet(content: sheet.content)
        var out = ["# \(sheet.title)", "", "| Expression / Note | Result |", "|---|---:|"]
        for line in eval.lines where !line.rawText.trimmingCharacters(in: .whitespaces).isEmpty {
            let resultText = line.error != nil ? "ERR:\(line.error!.rawValue)" : line.formatted
            out.append("| \(line.rawText.replacingOccurrences(of: "|", with: "\\|")) | \(resultText) |")
        }
        let totalText: String
        if let err = eval.summaryError {
            totalText = "ERR:\(err.rawValue)"
        } else {
            totalText = eval.grandTotalFormatted ?? Self.formatNumber(eval.grandTotal)
        }
        out.append("| **Total** | **\(totalText)** |")
        return out.joined(separator: "\n")
    }

    public func estimatedMemoryBytes() -> UInt64 {
        UInt64(16 * 1024 + currentSheets().count * 1024)
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "soulver.eval":
            let expr = arguments["expr"] ?? ""
            let ev = evaluateSheet(content: expr)
            return [
                "ok": ev.lines.last?.error == nil,
                "total": ev.grandTotalValue as Any,
                "totalFormatted": ev.grandTotalFormatted ?? "",
                "summaryError": ev.summaryError?.rawValue ?? "",
                "formatted": ev.lines.last?.formatted ?? "",
                "error": ev.lines.last?.error?.rawValue ?? ""
            ]
        default:
            return ["ok": false, "error": "unknown_soulver_command", "command": command]
        }
    }

    public static func formatNumber(_ value: Double) -> String {
        guard value.isFinite else { return "" }
        if abs(value) >= 1e15 || (abs(value) > 0 && abs(value) < 1e-9) {
            return CalcNumber.double(value).formatted(maxFractionDigits: 6)
        }
        let nf = NumberFormatter()
        nf.locale = Locale(identifier: "en_US_POSIX")
        nf.numberStyle = .decimal
        nf.usesGroupingSeparator = true
        nf.maximumFractionDigits = abs(value.rounded() - value) < 1e-6 ? 0 : 2
        nf.minimumFractionDigits = 0
        let normalized = abs(value) < 1e-12 ? 0.0 : value
        return nf.string(from: NSNumber(value: normalized)) ?? String(format: "%.2f", normalized)
    }
}
