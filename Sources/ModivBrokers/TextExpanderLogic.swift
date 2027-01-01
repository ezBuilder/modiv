import AppKit
import Foundation

// MARK: - CJK IME & Input Source Safety Guard

/// 현재 활성 키보드 입력 소스 메타데이터 (TISCopyCurrentKeyboardInputSource 결과의 순수 값 표현).
public struct ExpanderInputSourceInfo: Sendable, Equatable {
    public let sourceID: String
    public let sourceType: String
    public let languages: [String]
    public let isASCIICapable: Bool

    public init(
        sourceID: String,
        sourceType: String = "",
        languages: [String] = [],
        isASCIICapable: Bool = true
    ) {
        self.sourceID = sourceID
        self.sourceType = sourceType
        self.languages = languages
        self.isASCIICapable = isASCIICapable
    }

    private static let imeIDTokens: [String] = [
        "inputmethod",
        "korean",
        "hangul",
        "japanese",
        "kotoeri",
        "pinyin",
        "zhuyin",
        "wubi",
        "cangjie",
        "scim",
        "tcim",
        "gureum",
        "rime",
        "sogou",
        "atok",
        "mozc",
        "googlejapanese",
        "squirrel",
        "fcitx",
        "ibus"
    ]

    /// CJK 또는 조합형 IME 입력기인지 판별한다.
    public var isCJKOrIME: Bool {
        let lowerID = sourceID.lowercased()
        let lowerType = sourceType.lowercased()

        if lowerType.contains("inputmode") || lowerType.contains("inputmethod") {
            return true
        }
        if Self.imeIDTokens.contains(where: { lowerID.contains($0) }) {
            return true
        }
        if !isASCIICapable {
            return true
        }
        let hasCJKLang = languages.contains { lang in
            let l = lang.lowercased()
            return l.hasPrefix("ko") || l.hasPrefix("ja") || l.hasPrefix("zh")
        }
        // CJK 언어가 지정된 비-표준 레이아웃도 보수적으로 IME로 취급한다.
        if hasCJKLang && !lowerID.contains("keylayout.abc") && !lowerID.contains("keylayout.us") {
            return true
        }
        return false
    }
}

/// 포커스된 텍스트 필드의 IME 조합 상태.
public enum ExpanderCompositionState: String, Sendable, Equatable {
    /// 확실히 조합 중이 아님 (ASCII 레이아웃 또는 AXMarkedTextRange.length == 0 확인).
    case notComposing
    /// 현재 조합 중 (AXMarkedTextRange.length > 0 또는 dead key).
    case composing
    /// 조합 상태를 확실히 판별할 수 없음 (AX 미지원 앱/Electron 등).
    case unknown
}

/// CJK IME 조합 안전성 판정기.
/// 조합 상태를 확실히 알 수 없으면 확장하지 않는 보수적 전략을 따른다.
public enum ExpanderIMEGuard {
    public enum Decision: Sendable, Equatable {
        case allow
        case blockAndReset
    }

    public static func evaluate(
        inputSource: ExpanderInputSourceInfo,
        compositionState: ExpanderCompositionState,
        respectCJKIME: Bool = true
    ) -> Decision {
        if compositionState == .composing {
            return .blockAndReset
        }
        guard respectCJKIME else {
            return .allow
        }
        if inputSource.isCJKOrIME {
            // CJK IME 활성 상태에서는 조합 중이 아님이 확실히 확인된 경우(.notComposing)에만 허용한다.
            return compositionState == .notComposing ? .allow : .blockAndReset
        }
        // 일반 ASCII 키보드 레이아웃에서는 .composing만 아니면 안전하다.
        return .allow
    }
}

// MARK: - Visual Character Metrics (Grapheme Clusters)

/// 화면에 표시되는 글자 수(Extended Grapheme Cluster) 기준으로 삭제·커서 이동 횟수를 계산한다.
/// 한글 완성형/NFD 분해 자모, 라틴 결합 문자(accent 등), CRLF를 화면 글자 수와 일치시킨다.
public enum ExpanderCharacterMetrics {
    public static func visualCharacterCount(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        return text.precomposedStringWithCanonicalMapping.count
    }

    public static func triggerDeletionCount(for trigger: String) -> Int {
        visualCharacterCount(trigger)
    }

    public static func cursorBackstepCount(for suffix: Substring) -> Int {
        visualCharacterCount(String(suffix))
    }

    /// 확장 1회로 절약된 화면 글자 수를 계산한다 (음수 방지: 확장 결과가 트리거보다 짧으면 0).
    public static func savedCharacterCount(expandedText: String, triggerDeletionCount: Int) -> Int {
        max(0, visualCharacterCount(expandedText) - max(0, triggerDeletionCount))
    }

    /// CGEvent UTF-16 코드 유닛에서 안전하게 텍스트를 복원한다.
    /// 길이가 0이면 데드키/조합 시작 키이므로 nil을 반환한다.
    public static func decodeUTF16(_ units: [UniChar], length: Int) -> String? {
        guard length > 0, length <= units.count else { return nil }
        let slice = Array(units.prefix(length))
        let str = String(utf16CodeUnits: slice, count: slice.count)
        return str.isEmpty ? nil : str
    }
}

// MARK: - Security & App Exclusion Guard

public enum ExpanderBlockReason: Sendable, Equatable {
    case disabled
    case secureEventInput
    case secureTextField
    case excludedApp(String)
}

public enum ExpanderSecurityGuard {
    public static let defaultExcludedBundleIDs: [String] = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.apple.Passwords",
        "com.apple.keychainaccess",
        "org.keepassxc.keepassxc",
        "com.apple.Terminal"
    ]

    public static func normalizeBundleID(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func isBundleExcluded(_ bundleID: String, excludedList: [String]) -> Bool {
        let normalized = normalizeBundleID(bundleID)
        guard !normalized.isEmpty else { return false }
        return excludedList.contains { normalizeBundleID($0) == normalized }
    }

    public static func addExcludedBundle(_ bundleID: String, to list: [String]) -> [String] {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return list }
        if isBundleExcluded(trimmed, excludedList: list) {
            return list
        }
        return list + [trimmed]
    }

    public static func removeExcludedBundle(_ bundleID: String, from list: [String]) -> [String] {
        let target = normalizeBundleID(bundleID)
        return list.filter { normalizeBundleID($0) != target }
    }

    /// 비밀번호 입력(Secure Event Input / AXSecureTextField) 및 제외 앱 차단 게이트.
    public static func checkBlockReason(
        enabled: Bool,
        isSecureEventInput: Bool,
        focusedAXSubrole: String?,
        frontmostBundleID: String,
        excludedBundleIDs: [String]
    ) -> ExpanderBlockReason? {
        if !enabled {
            return .disabled
        }
        if isSecureEventInput {
            return .secureEventInput
        }
        if let subrole = focusedAXSubrole?.lowercased(), subrole == "axsecuretextfield" {
            return .secureTextField
        }
        if isBundleExcluded(frontmostBundleID, excludedList: excludedBundleIDs) {
            return .excludedApp(frontmostBundleID)
        }
        return nil
    }
}

// MARK: - Lossless Pasteboard Snapshot & Transient Marker Controller

public struct PasteboardItemSnapshot: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public let typeRawValue: String
        public let data: Data

        public init(typeRawValue: String, data: Data) {
            self.typeRawValue = typeRawValue
            self.data = data
        }
    }

    public let entries: [Entry]

    public init(entries: [Entry]) {
        self.entries = entries
    }
}

public struct PasteboardSnapshot: Sendable, Equatable {
    public let items: [PasteboardItemSnapshot]

    public init(items: [PasteboardItemSnapshot]) {
        self.items = items
    }

    public var isEmpty: Bool {
        items.isEmpty
    }
}

public protocol ExpanderPasteboardBackend: AnyObject {
    var changeCount: Int { get }
    func captureSnapshot() -> PasteboardSnapshot
    func writeTransientExpansion(text: String) -> Int
    func restoreSnapshot(_ snapshot: PasteboardSnapshot, markTransient: Bool)
    func currentPlainString() -> String?
}

/// 시스템 NSPasteboard.general 구현체.
public final class SystemExpanderPasteboardBackend: ExpanderPasteboardBackend {
    public static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    public static let autoGeneratedType = NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")

    private let pasteboard: NSPasteboard

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    public var changeCount: Int {
        pasteboard.changeCount
    }

    public func currentPlainString() -> String? {
        pasteboard.string(forType: .string)
    }

    public func captureSnapshot() -> PasteboardSnapshot {
        guard let pbItems = pasteboard.pasteboardItems, !pbItems.isEmpty else {
            return PasteboardSnapshot(items: [])
        }
        var snapshots: [PasteboardItemSnapshot] = []
        for item in pbItems {
            var entries: [PasteboardItemSnapshot.Entry] = []
            for type in item.types {
                // 임시 마커는 원본 복원 데이터에서 중복 적재하지 않는다.
                if type == Self.transientType || type == Self.autoGeneratedType {
                    continue
                }
                if let data = item.data(forType: type) {
                    entries.append(.init(typeRawValue: type.rawValue, data: data))
                }
            }
            if !entries.isEmpty {
                snapshots.append(PasteboardItemSnapshot(entries: entries))
            }
        }
        return PasteboardSnapshot(items: snapshots)
    }

    public func writeTransientExpansion(text: String) -> Int {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        if let data = text.data(using: .utf8) {
            item.setData(data, forType: .string)
        } else {
            item.setString(text, forType: .string)
        }
        item.setData(Data(), forType: Self.transientType)
        item.setData(Data(), forType: Self.autoGeneratedType)
        pasteboard.writeObjects([item])
        return pasteboard.changeCount
    }

    public func restoreSnapshot(_ snapshot: PasteboardSnapshot, markTransient: Bool) {
        pasteboard.clearContents()
        guard !snapshot.items.isEmpty else { return }
        var restoredObjects: [NSPasteboardItem] = []
        for snapItem in snapshot.items {
            let pbItem = NSPasteboardItem()
            for entry in snapItem.entries {
                pbItem.setData(entry.data, forType: NSPasteboard.PasteboardType(entry.typeRawValue))
            }
            if markTransient {
                pbItem.setData(Data(), forType: Self.transientType)
            }
            restoredObjects.append(pbItem)
        }
        pasteboard.writeObjects(restoredObjects)
    }
}

/// 단위 테스트용 인메모리 클립보드 백엔드 (시스템 클립보드를 건드리지 않는다).
public final class InMemoryPasteboardBackend: ExpanderPasteboardBackend {
    public private(set) var changeCount: Int = 0
    public private(set) var currentItems: [PasteboardItemSnapshot] = []

    public init(initialItems: [PasteboardItemSnapshot] = []) {
        self.currentItems = initialItems
    }

    public func simulateUserCopy(items: [PasteboardItemSnapshot]) {
        currentItems = items
        changeCount += 1
    }

    public func currentPlainString() -> String? {
        for item in currentItems {
            if let entry = item.entries.first(where: { $0.typeRawValue == NSPasteboard.PasteboardType.string.rawValue }) {
                return String(data: entry.data, encoding: .utf8)
            }
        }
        return nil
    }

    public func captureSnapshot() -> PasteboardSnapshot {
        let filtered = currentItems.compactMap { item -> PasteboardItemSnapshot? in
            let entries = item.entries.filter {
                $0.typeRawValue != SystemExpanderPasteboardBackend.transientType.rawValue &&
                $0.typeRawValue != SystemExpanderPasteboardBackend.autoGeneratedType.rawValue
            }
            return entries.isEmpty ? nil : PasteboardItemSnapshot(entries: entries)
        }
        return PasteboardSnapshot(items: filtered)
    }

    public func writeTransientExpansion(text: String) -> Int {
        let item = PasteboardItemSnapshot(entries: [
            .init(typeRawValue: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8)),
            .init(typeRawValue: SystemExpanderPasteboardBackend.transientType.rawValue, data: Data()),
            .init(typeRawValue: SystemExpanderPasteboardBackend.autoGeneratedType.rawValue, data: Data())
        ])
        currentItems = [item]
        changeCount += 1
        return changeCount
    }

    public func restoreSnapshot(_ snapshot: PasteboardSnapshot, markTransient: Bool) {
        if snapshot.items.isEmpty {
            currentItems = []
            changeCount += 1
            return
        }
        currentItems = snapshot.items.map { item in
            var entries = item.entries
            if markTransient {
                entries.append(.init(typeRawValue: SystemExpanderPasteboardBackend.transientType.rawValue, data: Data()))
            }
            return PasteboardItemSnapshot(entries: entries)
        }
        changeCount += 1
    }
}

/// 붙여넣기 확장 1회의 클립보드 백업 → 임시 쓰기 → 안전한 복원 생명주기.
public final class ExpanderPasteboardTransaction {
    private let backend: ExpanderPasteboardBackend
    private let snapshot: PasteboardSnapshot
    private let writtenChangeCount: Int
    private var didRestore = false

    public init(backend: ExpanderPasteboardBackend, expansionText: String) {
        self.backend = backend
        self.snapshot = backend.captureSnapshot()
        self.writtenChangeCount = backend.writeTransientExpansion(text: expansionText)
    }

    /// 확장 후 사용자가 클립보드를 새로 바꾸지 않은 경우에만 원본을 온전히 복원한다.
    @discardableResult
    public func restoreIfUnchanged() -> Bool {
        guard !didRestore else { return false }
        didRestore = true
        guard backend.changeCount == writtenChangeCount else {
            return false
        }
        backend.restoreSnapshot(snapshot, markTransient: true)
        return true
    }
}

// MARK: - Fill-in Snippet Parser & Renderer

public struct ExpanderFillInField: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case singleLine
        case multiLine
        case choice([String])
        case date(format: String)
    }

    public let id: String
    public let label: String
    public let defaultValue: String
    public let kind: Kind

    public init(label: String, defaultValue: String = "", kind: Kind = .singleLine) {
        self.id = label
        self.label = label
        self.defaultValue = defaultValue
        self.kind = kind
    }
}

/// Fill-in 스니펫 문법 파서 및 렌더러.
/// 지원 문법:
/// - `{{fill:이름}}`
/// - `{{fill:이름|기본값}}`
/// - `{{fill:메모|기본값|multiline}}` 또는 `{{fill:메모|multiline}}`
/// - `{{choice:역할|개발자,디자이너,기획자}}` 또는 `{{fill:역할|choice:개발자,디자이너}}`
/// - `{{date:날짜}}`, `{{date:날짜|yyyy/MM/dd}}`, 또는 `{{fill:날짜|date}}` / `{{fill:날짜|date:yyyy/MM/dd}}`
public enum ExpanderFillInParser {
    public static let defaultDateFormat = "yyyy-MM-dd"

    private struct TokenMatch {
        let range: Range<String.Index>
        let field: ExpanderFillInField
    }

    private static let tokenRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: #"\{\{(fill|choice|date):([^{}]+)\}\}"#, options: [])
    }()

    public static func formatDate(
        _ date: Date,
        format: String = defaultDateFormat,
        locale: Locale = Locale(identifier: "ko_KR")
    ) -> String {
        let trimmed = format.trimmingCharacters(in: .whitespacesAndNewlines)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = trimmed.isEmpty ? defaultDateFormat : trimmed
        return formatter.string(from: date)
    }

    public static func parseDate(
        _ string: String,
        format: String = defaultDateFormat,
        locale: Locale = Locale(identifier: "ko_KR")
    ) -> Date? {
        let trimmedFormat = format.trimmingCharacters(in: .whitespacesAndNewlines)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = trimmedFormat.isEmpty ? defaultDateFormat : trimmedFormat
        return formatter.date(from: string.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public static func hasFillInFields(_ body: String) -> Bool {
        !parseTokens(in: body).isEmpty
    }

    public static func parseFields(in body: String, now: Date = Date()) -> [ExpanderFillInField] {
        let tokens = parseTokens(in: body, now: now)
        var seen: Set<String> = []
        var ordered: [ExpanderFillInField] = []
        for token in tokens {
            if seen.insert(token.field.label).inserted {
                ordered.append(token.field)
            }
        }
        return ordered
    }

    public static func defaultValues(for fields: [ExpanderFillInField], now: Date = Date()) -> [String: String] {
        var result: [String: String] = [:]
        for field in fields {
            if case .date(let format) = field.kind, field.defaultValue.isEmpty {
                result[field.label] = formatDate(now, format: format)
            } else {
                result[field.label] = field.defaultValue
            }
        }
        return result
    }

    public static func render(body: String, values: [String: String], now: Date = Date()) -> String {
        let tokens = parseTokens(in: body, now: now)
        guard !tokens.isEmpty else { return body }
        var output = body
        // 뒤에서부터 치환해 인덱스 안정성을 유지한다.
        for token in tokens.reversed() {
            let replacement = values[token.field.label] ?? token.field.defaultValue
            output.replaceSubrange(token.range, with: replacement)
        }
        return output
    }

    private static func parseTokens(in body: String, now: Date = Date()) -> [TokenMatch] {
        guard let regex = tokenRegex else { return [] }
        let nsRange = NSRange(body.startIndex..<body.endIndex, in: body)
        let matches = regex.matches(in: body, options: [], range: nsRange)
        var results: [TokenMatch] = []

        for m in matches {
            guard m.numberOfRanges >= 3,
                  let fullRange = Range(m.range(at: 0), in: body),
                  let kindRange = Range(m.range(at: 1), in: body),
                  let specRange = Range(m.range(at: 2), in: body) else { continue }

            let tagKind = String(body[kindRange]).lowercased()
            let spec = String(body[specRange])
            let parts = spec.components(separatedBy: "|")
            let label = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !label.isEmpty else { continue }

            if tagKind == "choice" {
                let rawOptions = parts.dropFirst().joined(separator: "|")
                let options = rawOptions
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                let defaultVal = options.first ?? ""
                let field = ExpanderFillInField(label: label, defaultValue: defaultVal, kind: .choice(options))
                results.append(TokenMatch(range: fullRange, field: field))
                continue
            }

            if tagKind == "date" {
                let rawFormat = parts.dropFirst().joined(separator: "|").trimmingCharacters(in: .whitespacesAndNewlines)
                let fmt = rawFormat.isEmpty ? defaultDateFormat : rawFormat
                let defaultVal = formatDate(now, format: fmt)
                let field = ExpanderFillInField(label: label, defaultValue: defaultVal, kind: .date(format: fmt))
                results.append(TokenMatch(range: fullRange, field: field))
                continue
            }

            // tagKind == "fill"
            if parts.count >= 2 {
                let second = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                if second.lowercased() == "multiline" {
                    let field = ExpanderFillInField(label: label, defaultValue: "", kind: .multiLine)
                    results.append(TokenMatch(range: fullRange, field: field))
                } else if second.lowercased().hasPrefix("choice:") {
                    let rawOptions = String(second.dropFirst("choice:".count))
                    let options = rawOptions
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    let field = ExpanderFillInField(label: label, defaultValue: options.first ?? "", kind: .choice(options))
                    results.append(TokenMatch(range: fullRange, field: field))
                } else if second.lowercased() == "date" {
                    let defaultVal = formatDate(now, format: defaultDateFormat)
                    let field = ExpanderFillInField(label: label, defaultValue: defaultVal, kind: .date(format: defaultDateFormat))
                    results.append(TokenMatch(range: fullRange, field: field))
                } else if second.lowercased().hasPrefix("date:") {
                    let rawFormat = String(second.dropFirst("date:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    let fmt = rawFormat.isEmpty ? defaultDateFormat : rawFormat
                    let defaultVal = formatDate(now, format: fmt)
                    let field = ExpanderFillInField(label: label, defaultValue: defaultVal, kind: .date(format: fmt))
                    results.append(TokenMatch(range: fullRange, field: field))
                } else if parts.count >= 3 && parts[2].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "multiline" {
                    let field = ExpanderFillInField(label: label, defaultValue: second, kind: .multiLine)
                    results.append(TokenMatch(range: fullRange, field: field))
                } else {
                    let field = ExpanderFillInField(label: label, defaultValue: second, kind: .singleLine)
                    results.append(TokenMatch(range: fullRange, field: field))
                }
            } else {
                let field = ExpanderFillInField(label: label, defaultValue: "", kind: .singleLine)
                results.append(TokenMatch(range: fullRange, field: field))
            }
        }
        return results
    }
}

// MARK: - Nested Snippet Resolver

/// 중첩 스니펫(`{{snippet:약어}}`) 문법 파서 및 순환 참조·깊이 제한 안전 리졸버.
public enum ExpanderNestedSnippetResolver {
    public static let defaultMaxDepth = 5

    private static let referenceRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: #"\{\{snippet:([^{}]*)\}\}"#, options: [])
    }()

    /// 본문에서 `{{snippet:약어}}` 참조가 포함되어 있는지 판별한다.
    public static func hasNestedReferences(_ body: String) -> Bool {
        guard let regex = referenceRegex else { return false }
        let nsRange = NSRange(body.startIndex..<body.endIndex, in: body)
        return regex.firstMatch(in: body, options: [], range: nsRange) != nil
    }

    /// 본문 안의 `{{snippet:약어}}` 참조를 재귀적으로 치환한다.
    /// - 순환 참조(A -> A, A -> B -> A 등)가 감지되면 해당 참조 원본을 유지한다.
    /// - 깊이 제한(`maxDepth`)에 도달하면 더 이상 치환하지 않고 참조 원본을 유지한다.
    /// - 일치하는 활성 스니펫이 없거나 약어가 비어 있으면 참조 원본을 유지한다.
    /// - 동일 스니펫을 여러 번 또는 다이아몬드 형태(A -> B/C -> D)로 참조하는 것은 순환이 아니므로 정상 확장한다.
    public static func resolve(
        body: String,
        rootSnippetID: UUID? = nil,
        snippets: [TextSnippet],
        maxDepth: Int = defaultMaxDepth
    ) -> String {
        guard !snippets.isEmpty, maxDepth > 0, hasNestedReferences(body) else {
            return body
        }
        var activeStack: Set<UUID> = []
        if let rootSnippetID {
            activeStack.insert(rootSnippetID)
        }
        return resolveRecursive(
            body: body,
            snippets: snippets,
            activeStack: &activeStack,
            depth: 0,
            maxDepth: maxDepth
        )
    }

    private static func resolveRecursive(
        body: String,
        snippets: [TextSnippet],
        activeStack: inout Set<UUID>,
        depth: Int,
        maxDepth: Int
    ) -> String {
        guard depth < maxDepth, let regex = referenceRegex else {
            return body
        }
        let nsRange = NSRange(body.startIndex..<body.endIndex, in: body)
        let matches = regex.matches(in: body, options: [], range: nsRange)
        guard !matches.isEmpty else {
            return body
        }

        var parts: [String] = []
        var cursor = body.startIndex
        for m in matches {
            guard m.numberOfRanges >= 2,
                  let fullRange = Range(m.range(at: 0), in: body),
                  let triggerRange = Range(m.range(at: 1), in: body) else {
                continue
            }
            parts.append(String(body[cursor..<fullRange.lowerBound]))
            let rawTrigger = String(body[triggerRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawTrigger.isEmpty,
               let target = findSnippet(trigger: rawTrigger, in: snippets),
               !activeStack.contains(target.id) {
                activeStack.insert(target.id)
                let expandedTarget = resolveRecursive(
                    body: target.body,
                    snippets: snippets,
                    activeStack: &activeStack,
                    depth: depth + 1,
                    maxDepth: maxDepth
                )
                activeStack.remove(target.id)
                parts.append(expandedTarget)
            } else {
                // 없는 약어·빈 약어·순환 참조는 원본을 안전하게 유지한다.
                parts.append(String(body[fullRange]))
            }
            cursor = fullRange.upperBound
        }
        parts.append(String(body[cursor...]))
        return parts.joined()
    }

    private static func findSnippet(trigger: String, in snippets: [TextSnippet]) -> TextSnippet? {
        let normalizedQuery = trigger.precomposedStringWithCanonicalMapping
        for snippet in snippets where snippet.enabled && !snippet.trigger.isEmpty {
            let normalizedTrigger = snippet.trigger.precomposedStringWithCanonicalMapping
            if snippet.caseSensitive {
                if normalizedTrigger == normalizedQuery {
                    return snippet
                }
            } else {
                if normalizedTrigger.lowercased() == normalizedQuery.lowercased() {
                    return snippet
                }
            }
        }
        return nil
    }
}

// MARK: - Abbreviation Conflict Detector

public struct ExpanderAbbreviationConflict: Identifiable, Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        /// 두 활성 스니펫이 동일한 약어를 가짐.
        case duplicate
        /// 한 약어가 다른 약어의 앞부분(접두사)이어서 긴 약어에 도달하기 전에 짧은 약어가 먼저 발동함.
        case prefix
    }

    public let id: String
    public let kind: Kind
    public let primarySnippetID: UUID
    public let secondarySnippetID: UUID
    public let primaryTrigger: String
    public let secondaryTrigger: String
    public let primaryTitle: String
    public let secondaryTitle: String

    public init(
        kind: Kind,
        primarySnippetID: UUID,
        secondarySnippetID: UUID,
        primaryTrigger: String,
        secondaryTrigger: String,
        primaryTitle: String,
        secondaryTitle: String
    ) {
        self.id = "\(kind.rawValue):\(primarySnippetID.uuidString):\(secondarySnippetID.uuidString)"
        self.kind = kind
        self.primarySnippetID = primarySnippetID
        self.secondarySnippetID = secondarySnippetID
        self.primaryTrigger = primaryTrigger
        self.secondaryTrigger = secondaryTrigger
        self.primaryTitle = primaryTitle
        self.secondaryTitle = secondaryTitle
    }
}

public enum ExpanderConflictDetector {
    /// 활성 스니펫 목록에서 동일 약어 및 접두사(앞부분 겹침) 충돌을 모두 검출한다.
    public static func detectConflicts(in snippets: [TextSnippet]) -> [ExpanderAbbreviationConflict] {
        let active = snippets.filter { $0.enabled && !$0.trigger.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var conflicts: [ExpanderAbbreviationConflict] = []

        for i in 0..<active.count {
            for j in (i + 1)..<active.count {
                let a = active[i]
                let b = active[j]
                let ignoreCase = !a.caseSensitive || !b.caseSensitive
                let normA = ignoreCase ? a.trigger.lowercased() : a.trigger
                let normB = ignoreCase ? b.trigger.lowercased() : b.trigger

                if normA == normB {
                    conflicts.append(
                        ExpanderAbbreviationConflict(
                            kind: .duplicate,
                            primarySnippetID: a.id,
                            secondarySnippetID: b.id,
                            primaryTrigger: a.trigger,
                            secondaryTrigger: b.trigger,
                            primaryTitle: a.title,
                            secondaryTitle: b.title
                        )
                    )
                } else if normB.hasPrefix(normA) {
                    conflicts.append(
                        ExpanderAbbreviationConflict(
                            kind: .prefix,
                            primarySnippetID: a.id,
                            secondarySnippetID: b.id,
                            primaryTrigger: a.trigger,
                            secondaryTrigger: b.trigger,
                            primaryTitle: a.title,
                            secondaryTitle: b.title
                        )
                    )
                } else if normA.hasPrefix(normB) {
                    conflicts.append(
                        ExpanderAbbreviationConflict(
                            kind: .prefix,
                            primarySnippetID: b.id,
                            secondarySnippetID: a.id,
                            primaryTrigger: b.trigger,
                            secondaryTrigger: a.trigger,
                            primaryTitle: b.title,
                            secondaryTitle: a.title
                        )
                    )
                }
            }
        }
        return conflicts
    }

    public static func conflicts(
        for snippetID: UUID,
        in allConflicts: [ExpanderAbbreviationConflict]
    ) -> [ExpanderAbbreviationConflict] {
        allConflicts.filter { $0.primarySnippetID == snippetID || $0.secondarySnippetID == snippetID }
    }
}
