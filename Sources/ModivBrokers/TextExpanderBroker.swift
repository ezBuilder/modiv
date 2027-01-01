import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Foundation

// MARK: - Text Expander & Dynamic Snippet Models (TextExpander + Espanso Replacement)

public struct TextSnippet: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var trigger: String
    public var title: String
    public var body: String
    public var folder: String
    public var enabled: Bool
    public var caseSensitive: Bool
    public var usageCount: Int
    public var savedCharacters: Int

    public init(
        id: UUID = UUID(),
        trigger: String,
        title: String,
        body: String,
        folder: String = "일반",
        enabled: Bool = true,
        caseSensitive: Bool = false,
        usageCount: Int = 0,
        savedCharacters: Int = 0
    ) {
        self.id = id
        self.trigger = trigger
        self.title = title
        self.body = body
        self.folder = folder
        self.enabled = enabled
        self.caseSensitive = caseSensitive
        self.usageCount = usageCount
        self.savedCharacters = max(0, savedCharacters)
    }

    private enum CodingKeys: String, CodingKey {
        case id, trigger, title, body, folder, enabled, caseSensitive, usageCount, savedCharacters
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.trigger = try c.decodeIfPresent(String.self, forKey: .trigger) ?? ""
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        self.folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? "일반"
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.caseSensitive = try c.decodeIfPresent(Bool.self, forKey: .caseSensitive) ?? false
        self.usageCount = max(0, try c.decodeIfPresent(Int.self, forKey: .usageCount) ?? 0)
        self.savedCharacters = max(0, try c.decodeIfPresent(Int.self, forKey: .savedCharacters) ?? 0)
    }

    public static let builtInDefaults: [TextSnippet] = [
        TextSnippet(trigger: ";today", title: "오늘 날짜 (YYYY-MM-DD)", body: "{{date}}", folder: "날짜·시간"),
        TextSnippet(trigger: ";now", title: "현재 날짜와 시각", body: "{{datetime}} ({{weekday_ko}})", folder: "날짜·시간"),
        TextSnippet(trigger: ";mail", title: "업무 이메일 인사말", body: "안녕하세요.\n\n{{cursor}}\n\n감사합니다.", folder: "업무"),
        TextSnippet(
            trigger: ";reply",
            title: "맞춤 회신 템플릿 (입력칸)",
            body: "안녕하세요, {{fill:수신자}}님.\n\n{{fill:요청 사항|검토 완료했습니다|multiline}}\n\n진행 상태: {{choice:상태|진행 중,완료,보류}}\n감사합니다.",
            folder: "업무"
        ),
        TextSnippet(trigger: ";meet", title: "회의 안건 템플릿", body: "## 회의 안건 ({{date}})\n- 참석자: \n- 핵심 논의: {{cursor}}\n- 다음 액션: ", folder: "업무"),
        TextSnippet(trigger: ";uuid", title: "UUID 생성", body: "{{uuid}}", folder: "개발"),
        TextSnippet(trigger: ";clip", title: "클립보드 인용 블록", body: "> {{clipboard}}", folder: "개발")
    ]
}

public struct ExpandedSnippetOutput: Sendable, Equatable {
    public let text: String
    public let cursorBacksteps: Int

    public init(text: String, cursorBacksteps: Int = 0) {
        self.text = text
        self.cursorBacksteps = cursorBacksteps
    }
}

public struct TextExpanderSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var excludedBundleIDs: [String]
    public var totalSavedKeystrokes: Int
    public var totalExpansions: Int
    public var respectCJKIME: Bool
    public var clipboardRestoreDelayMs: Int

    public init(
        enabled: Bool = true,
        excludedBundleIDs: [String] = ExpanderSecurityGuard.defaultExcludedBundleIDs,
        totalSavedKeystrokes: Int = 0,
        totalExpansions: Int = 0,
        respectCJKIME: Bool = true,
        clipboardRestoreDelayMs: Int = 220
    ) {
        self.enabled = enabled
        self.excludedBundleIDs = excludedBundleIDs
        self.totalSavedKeystrokes = totalSavedKeystrokes
        self.totalExpansions = totalExpansions
        self.respectCJKIME = respectCJKIME
        self.clipboardRestoreDelayMs = clipboardRestoreDelayMs
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case excludedBundleIDs
        case totalSavedKeystrokes
        case totalExpansions
        case respectCJKIME
        case clipboardRestoreDelayMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.excludedBundleIDs = try c.decodeIfPresent([String].self, forKey: .excludedBundleIDs)
            ?? ExpanderSecurityGuard.defaultExcludedBundleIDs
        self.totalSavedKeystrokes = try c.decodeIfPresent(Int.self, forKey: .totalSavedKeystrokes) ?? 0
        self.totalExpansions = try c.decodeIfPresent(Int.self, forKey: .totalExpansions) ?? 0
        self.respectCJKIME = try c.decodeIfPresent(Bool.self, forKey: .respectCJKIME) ?? true
        self.clipboardRestoreDelayMs = try c.decodeIfPresent(Int.self, forKey: .clipboardRestoreDelayMs) ?? 220
    }
}

public struct TextExpanderRuntimeStatus: Sendable, Equatable {
    public var secureInputActive: Bool
    public var cjkIMEActive: Bool
    public var compositionBlocked: Bool
    public var frontmostExcluded: Bool

    public init(
        secureInputActive: Bool = false,
        cjkIMEActive: Bool = false,
        compositionBlocked: Bool = false,
        frontmostExcluded: Bool = false
    ) {
        self.secureInputActive = secureInputActive
        self.cjkIMEActive = cjkIMEActive
        self.compositionBlocked = compositionBlocked
        self.frontmostExcluded = frontmostExcluded
    }
}

public struct ExpanderFillInRequest: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let snippet: TextSnippet
    public let fields: [ExpanderFillInField]
    public let clipboardText: String
    public let triggerDeletionCount: Int
    public let previousAppPID: pid_t?

    public init(
        id: UUID = UUID(),
        snippet: TextSnippet,
        fields: [ExpanderFillInField],
        clipboardText: String,
        triggerDeletionCount: Int,
        previousAppPID: pid_t?
    ) {
        self.id = id
        self.snippet = snippet
        self.fields = fields
        self.clipboardText = clipboardText
        self.triggerDeletionCount = triggerDeletionCount
        self.previousAppPID = previousAppPID
    }
}

// MARK: - Pure Testable Trigger Matcher & Dynamic Macro Evaluator

public struct TextExpanderMatcher: Sendable {
    public var buffer: String = ""
    public let maxBufferLength: Int = 48

    public init() {}

    public mutating func reset() {
        buffer.removeAll(keepingCapacity: true)
    }

    public mutating func handleBackspace() {
        if !buffer.isEmpty {
            buffer.removeLast()
        }
    }

    /// 입력 문자 1개를 버퍼에 누적하고, 일치하는 활성 스니펫이 있으면 반환한다.
    public mutating func appendCharacter(_ char: Character, snippets: [TextSnippet]) -> TextSnippet? {
        if char == "\n" || char == "\r" || char == "\t" {
            buffer.removeAll(keepingCapacity: true)
            return nil
        }
        buffer.append(char)
        if buffer.count > maxBufferLength {
            buffer.removeFirst(buffer.count - maxBufferLength)
        }
        let normalizedBuffer = buffer.precomposedStringWithCanonicalMapping
        for snippet in snippets where snippet.enabled && !snippet.trigger.isEmpty {
            let trig = snippet.trigger.precomposedStringWithCanonicalMapping
            let matched: Bool
            if snippet.caseSensitive {
                matched = normalizedBuffer.hasSuffix(trig)
            } else {
                matched = normalizedBuffer.lowercased().hasSuffix(trig.lowercased())
            }
            if matched {
                buffer.removeAll(keepingCapacity: true)
                return snippet
            }
        }
        return nil
    }

    /// 동적 매크로 변수(`{{date}}`, `{{time}}`, `{{datetime}}`, `{{weekday_ko}}`, `{{clipboard}}`, `{{uuid}}`, `{{cursor}}`, `{{fill:...}}`, `{{choice:...}}`, `{{date:...}}`, `{{snippet:약어}}`) 치환.
    public static func expand(
        snippet: TextSnippet,
        clipboardText: String = "",
        now: Date = Date(),
        uuidString: String = UUID().uuidString.lowercased(),
        fillInValues: [String: String]? = nil,
        snippets: [TextSnippet] = [],
        maxNestingDepth: Int = ExpanderNestedSnippetResolver.defaultMaxDepth
    ) -> ExpandedSnippetOutput {
        let dateFmt = DateFormatter()
        dateFmt.locale = Locale(identifier: "ko_KR")
        dateFmt.dateFormat = "yyyy-MM-dd"
        let timeFmt = DateFormatter()
        timeFmt.locale = Locale(identifier: "ko_KR")
        timeFmt.dateFormat = "HH:mm"
        let dtFmt = DateFormatter()
        dtFmt.locale = Locale(identifier: "ko_KR")
        dtFmt.dateFormat = "yyyy-MM-dd HH:mm"
        let wdFmt = DateFormatter()
        wdFmt.locale = Locale(identifier: "ko_KR")
        wdFmt.dateFormat = "EEEE"

        var body = ExpanderNestedSnippetResolver.resolve(
            body: snippet.body,
            rootSnippetID: snippet.id,
            snippets: snippets,
            maxDepth: maxNestingDepth
        )
        if let fillInValues {
            body = ExpanderFillInParser.render(body: body, values: fillInValues, now: now)
        }

        var out = body
            .replacingOccurrences(of: "{{date}}", with: dateFmt.string(from: now))
            .replacingOccurrences(of: "{{time}}", with: timeFmt.string(from: now))
            .replacingOccurrences(of: "{{datetime}}", with: dtFmt.string(from: now))
            .replacingOccurrences(of: "{{weekday_ko}}", with: wdFmt.string(from: now))
            .replacingOccurrences(of: "{{clipboard}}", with: clipboardText)
            .replacingOccurrences(of: "{{uuid}}", with: uuidString)

        var backsteps = 0
        if let cursorRange = out.range(of: "{{cursor}}") {
            let suffix = out[cursorRange.upperBound...]
            backsteps = ExpanderCharacterMetrics.cursorBackstepCount(for: suffix)
            out.removeSubrange(cursorRange)
        }
        return ExpandedSnippetOutput(text: out, cursorBacksteps: backsteps)
    }

    /// Espanso 스타일 YAML (`- trigger: "..."` / `replace: "..."`) 경량 파서.
    public static func parseEspansoYAML(_ yaml: String) -> [TextSnippet] {
        var result: [TextSnippet] = []
        var curTrigger: String?
        var curReplace: String?
        for rawLine in yaml.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("- trigger:") || line.hasPrefix("trigger:") {
                if let t = curTrigger, let r = curReplace, !t.isEmpty {
                    result.append(TextSnippet(trigger: t, title: t, body: r, folder: "Espanso"))
                }
                curTrigger = stripQuotes(line.components(separatedBy: ":").dropFirst().joined(separator: ":"))
                curReplace = nil
            } else if line.hasPrefix("replace:") {
                curReplace = stripQuotes(line.components(separatedBy: ":").dropFirst().joined(separator: ":"))
                    .replacingOccurrences(of: "\\n", with: "\n")
            }
        }
        if let t = curTrigger, let r = curReplace, !t.isEmpty {
            result.append(TextSnippet(trigger: t, title: t, body: r, folder: "Espanso"))
        }
        return result
    }

    public static func exportEspansoYAML(_ snippets: [TextSnippet]) -> String {
        var lines = ["matches:"]
        for s in snippets {
            let escapedBody = s.body.replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
            let escapedTrig = s.trigger.replacingOccurrences(of: "\"", with: "\\\"")
            lines.append("  - trigger: \"\(escapedTrig)\"")
            lines.append("    replace: \"\(escapedBody)\"")
        }
        return lines.joined(separator: "\n")
    }

    private static func stripQuotes(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespaces)
        if (t.hasPrefix("\"") && t.hasSuffix("\"")) || (t.hasPrefix("'") && t.hasSuffix("'")) {
            return String(t.dropFirst().dropLast())
        }
        return t
    }
}

// MARK: - TextExpanderBroker

public final class TextExpanderBroker: @unchecked Sendable {
    public static let shared = TextExpanderBroker()
    private static let ownerID = "modiv.expander"
    private static let syntheticTag: Int64 = 0x4D445645 // "MDVE"

    /// Navigation & delimiter keycodes that invalidate the typing buffer.
    private static let bufferResetKeyCodes: Set<Int64> = [
        36,  // Return
        48,  // Tab
        53,  // Escape
        76,  // Keypad Enter
        115, // Home
        116, // PageUp
        117, // Forward Delete
        119, // End
        121, // PageDown
        123, // Left Arrow
        124, // Right Arrow
        125, // Down Arrow
        126  // Up Arrow
    ]

    private let lock = NSLock()
    private var snippets: [TextSnippet] = TextSnippet.builtInDefaults
    private var settings = TextExpanderSettings()
    private var matcher = TextExpanderMatcher()
    private var runtimeStatus = TextExpanderRuntimeStatus()
    private var tapToken: GlobalEventTapHub.SubscriptionToken?
    private var pendingFillInActive: Bool = false

    public var onPersistState: (@Sendable (String) -> Void)?
    public var onBackupCorruptState: (@Sendable (String) -> Bool)?
    private var statePersistenceGuard = ResilientPersistenceGuard()
    public var onSnippetExpanded: (@Sendable (TextSnippet, ExpandedSnippetOutput) -> Void)?
    public var onFillInRequested: (@Sendable (ExpanderFillInRequest) -> Void)?
    public var onRuntimeStatusChanged: (@Sendable (TextExpanderRuntimeStatus) -> Void)?

    public init() {}

    deinit {
        stop()
    }

    private struct PersistedPayload: Codable {
        var snippets: [TextSnippet]
        var settings: TextExpanderSettings
    }

    public func currentSnippets() -> [TextSnippet] {
        lock.lock()
        defer { lock.unlock() }
        return snippets
    }

    public func currentSettings() -> TextExpanderSettings {
        lock.lock()
        defer { lock.unlock() }
        return settings
    }

    public func currentRuntimeStatus() -> TextExpanderRuntimeStatus {
        let secureNow = IsSecureEventInputEnabled()
        lock.lock()
        var status = runtimeStatus
        status.secureInputActive = status.secureInputActive || secureNow
        lock.unlock()
        return status
    }

    public func currentConflicts() -> [ExpanderAbbreviationConflict] {
        ExpanderConflictDetector.detectConflicts(in: currentSnippets())
    }

    public func updateSnippets(_ updated: [TextSnippet]) {
        lock.lock()
        snippets = updated
        lock.unlock()
        persistNow()
    }

    public func updateSettings(_ mutate: (inout TextExpanderSettings) -> Void) {
        lock.lock()
        mutate(&settings)
        let enabled = settings.enabled
        lock.unlock()
        persistNow()
        if enabled { start() } else { stop() }
    }

    public func addExcludedApp(_ bundleID: String) {
        updateSettings { st in
            st.excludedBundleIDs = ExpanderSecurityGuard.addExcludedBundle(bundleID, to: st.excludedBundleIDs)
        }
    }

    public func removeExcludedApp(_ bundleID: String) {
        updateSettings { st in
            st.excludedBundleIDs = ExpanderSecurityGuard.removeExcludedBundle(bundleID, from: st.excludedBundleIDs)
        }
    }

    public func resetExcludedAppsToDefaults() {
        updateSettings { st in
            st.excludedBundleIDs = ExpanderSecurityGuard.defaultExcludedBundleIDs
        }
    }

    public func exportJSON() -> String {
        lock.lock()
        let payload = PersistedPayload(snippets: snippets, settings: settings)
        lock.unlock()
        guard let data = try? JSONEncoder().encode(payload), let str = String(data: data, encoding: .utf8) else { return "{}" }
        return str
    }

    @discardableResult
    public func importJSON(_ json: String) -> ResilientListResult<TextSnippet> {
        // Fast path: full valid PersistedPayload.
        if let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(PersistedPayload.self, from: data) {
            lock.lock()
            statePersistenceGuard.recordDecode(raw: json, isCorrupted: false, droppedCount: 0)
            snippets = decoded.snippets
            settings = decoded.settings
            lock.unlock()
            return ResilientListResult(items: decoded.snippets, droppedCount: 0, isCorrupted: false)
        }

        // Resilient path: extract `snippets` and `settings` separately so a broken snippet
        // never wipes the remaining snippets or settings.
        let snippetsRaw = ResilientListDecoder.extractSubJSON(from: json, key: "snippets")
        let settingsRaw = ResilientListDecoder.extractSubJSON(from: json, key: "settings")
        guard snippetsRaw != nil || settingsRaw != nil else {
            let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
            let isCorrupted = !trimmed.isEmpty
            lock.lock()
            statePersistenceGuard.recordDecode(raw: json, isCorrupted: isCorrupted, droppedCount: 0)
            if isCorrupted, let backup = onBackupCorruptState {
                _ = statePersistenceGuard.writePendingBackupIfNeeded(backup)
            }
            lock.unlock()
            return ResilientListResult(items: [], droppedCount: 0, isCorrupted: isCorrupted)
        }

        let snippetsResult = snippetsRaw.map {
            ResilientListDecoder.decodeList(TextSnippet.self, from: $0)
        } ?? ResilientListResult(items: [], droppedCount: 0, isCorrupted: false)
        let settingsResult = settingsRaw.map {
            ResilientListDecoder.decodeObject(TextExpanderSettings.self, from: $0)
        } ?? ResilientObjectResult(value: nil, isCorrupted: false)

        let totalCorrupted = (snippetsRaw != nil && snippetsResult.isCorrupted) || (settingsRaw != nil && settingsResult.isCorrupted)
        lock.lock()
        statePersistenceGuard.recordDecode(
            raw: json,
            isCorrupted: totalCorrupted,
            droppedCount: snippetsResult.droppedCount
        )
        if !snippetsResult.isCorrupted && snippetsRaw != nil {
            snippets = snippetsResult.items
        }
        if let decodedSettings = settingsResult.value {
            settings = decodedSettings
        }
        if (totalCorrupted || snippetsResult.droppedCount > 0), let backup = onBackupCorruptState {
            _ = statePersistenceGuard.writePendingBackupIfNeeded(backup)
        }
        lock.unlock()
        return ResilientListResult(
            items: snippetsResult.items,
            droppedCount: snippetsResult.droppedCount,
            isCorrupted: totalCorrupted
        )
    }

    private func persistNow() {
        lock.lock()
        let backup = onBackupCorruptState
        let allowed = statePersistenceGuard.canProceedWithSave { raw in
            guard let backup else { return false }
            return backup(raw)
        }
        let cb = onPersistState
        lock.unlock()
        guard allowed else { return }
        let json = exportJSON()
        cb?(json)
    }

    private func publishRuntimeStatus(_ next: TextExpanderRuntimeStatus) {
        lock.lock()
        let changed = (runtimeStatus != next)
        runtimeStatus = next
        let cb = onRuntimeStatusChanged
        lock.unlock()
        if changed {
            cb?(next)
        }
    }

    public func start() {
        lock.lock()
        guard tapToken == nil, settings.enabled else {
            lock.unlock()
            return
        }
        lock.unlock()

        let mask = GlobalEventTapHub.mask(for: [.keyDown])
        let token = GlobalEventTapHub.shared.register(owner: Self.ownerID, eventsOfInterest: mask, priority: 60) { [weak self] _, event in
            self?.handleKeyDown(event)
            return Unmanaged.passUnretained(event)
        }
        lock.lock()
        tapToken = token
        lock.unlock()
    }

    public func stop() {
        lock.lock()
        let token = tapToken
        tapToken = nil
        pendingFillInActive = false
        matcher.reset()
        lock.unlock()
        if let token {
            GlobalEventTapHub.shared.unregister(token: token)
        }
    }

    public func teardown() {
        stop()
    }

    public func estimatedMemoryBytes() -> UInt64 {
        lock.lock()
        let count = snippets.count
        lock.unlock()
        return UInt64(16 * 1024 + count * 224)
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "expander.status":
            let st = currentSettings()
            let rt = currentRuntimeStatus()
            return [
                "ok": true,
                "enabled": st.enabled,
                "snippets": currentSnippets().count,
                "saved_keystrokes": st.totalSavedKeystrokes,
                "secure_input_active": rt.secureInputActive,
                "excluded_apps": st.excludedBundleIDs.count,
                "conflicts": currentConflicts().count
            ]
        default:
            return ["ok": false, "error": "unknown_expander_command", "command": command]
        }
    }

    // MARK: - Fill-in Completion & Cancellation

    /// 스니펫 확장 통계만 누적한다 (입력한 글과 확장 결과 본문은 저장하거나 로그에 남기지 않는다).
    public func recordExpansionStats(snippetID: UUID, triggerDeletionCount: Int, expandedText: String) {
        let saved = ExpanderCharacterMetrics.savedCharacterCount(
            expandedText: expandedText,
            triggerDeletionCount: triggerDeletionCount
        )
        lock.lock()
        if let idx = snippets.firstIndex(where: { $0.id == snippetID }) {
            snippets[idx].usageCount += 1
            snippets[idx].savedCharacters += saved
        }
        settings.totalExpansions += 1
        settings.totalSavedKeystrokes += saved
        lock.unlock()
        persistNow()
    }

    /// 이 맥에 저장된 스니펫별 확장 횟수·절약 글자 수 및 전체 누적 통계를 모두 초기화한다.
    public func resetStats() {
        lock.lock()
        for idx in snippets.indices {
            snippets[idx].usageCount = 0
            snippets[idx].savedCharacters = 0
        }
        settings.totalExpansions = 0
        settings.totalSavedKeystrokes = 0
        lock.unlock()
        persistNow()
    }

    /// Fill-in 창에서 사용자가 확인을 눌렀을 때 원래 앱으로 포커스를 되돌리고 확장 텍스트를 삽입한다.
    public func completeFillIn(request: ExpanderFillInRequest, values: [String: String]) {
        lock.lock()
        pendingFillInActive = false
        matcher.reset()
        let allSnippets = snippets
        let expanded = TextExpanderMatcher.expand(
            snippet: request.snippet,
            clipboardText: request.clipboardText,
            fillInValues: values,
            snippets: allSnippets
        )
        let saved = ExpanderCharacterMetrics.savedCharacterCount(
            expandedText: expanded.text,
            triggerDeletionCount: request.triggerDeletionCount
        )
        if let idx = snippets.firstIndex(where: { $0.id == request.snippet.id }) {
            snippets[idx].usageCount += 1
            snippets[idx].savedCharacters += saved
        }
        settings.totalExpansions += 1
        settings.totalSavedKeystrokes += saved
        let restoreDelayMs = settings.clipboardRestoreDelayMs
        let cb = onSnippetExpanded
        lock.unlock()

        DispatchQueue.main.async {
            if let pid = request.previousAppPID,
               let targetApp = NSRunningApplication(processIdentifier: pid) {
                targetApp.activate(options: [])
            }
            // 원래 앱이 키 포커스를 되찾을 짧은 시간 후 트리거 삭제 및 붙여넣기를 수행한다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                cb?(request.snippet, expanded)
                self.injectExpansion(
                    triggerDeletionCount: request.triggerDeletionCount,
                    output: expanded,
                    restoreDelayMs: restoreDelayMs
                )
                self.persistNow()
            }
        }
    }

    /// Fill-in 창에서 사용자가 Esc 또는 취소를 눌렀을 때 원래 앱으로 돌아가며, 입력해 둔 글자는 건드리지 않는다.
    public func cancelFillIn(request: ExpanderFillInRequest) {
        lock.lock()
        pendingFillInActive = false
        matcher.reset()
        lock.unlock()

        DispatchQueue.main.async {
            if let pid = request.previousAppPID,
               let targetApp = NSRunningApplication(processIdentifier: pid) {
                targetApp.activate(options: [])
            }
        }
    }

    // MARK: - Key Event Processing

    private func handleKeyDown(_ event: CGEvent) {
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticTag { return }

        lock.lock()
        let isFillInOpen = pendingFillInActive
        let currentSettings = settings
        lock.unlock()
        if isFillInOpen { return }

        let secureEventInput = IsSecureEventInputEnabled()
        if secureEventInput {
            resetBufferAndUpdateStatus(
                TextExpanderRuntimeStatus(secureInputActive: true, cjkIMEActive: false, compositionBlocked: false, frontmostExcluded: false)
            )
            return
        }

        let frontApp = NSWorkspace.shared.frontmostApplication
        let frontBundle = frontApp?.bundleIdentifier ?? ""
        let focusedElement = copyFocusedAXElement()
        let focusedSubrole = copyAXStringAttribute(focusedElement, attribute: kAXSubroleAttribute as CFString)

        if let blockReason = ExpanderSecurityGuard.checkBlockReason(
            enabled: currentSettings.enabled,
            isSecureEventInput: false,
            focusedAXSubrole: focusedSubrole,
            frontmostBundleID: frontBundle,
            excludedBundleIDs: currentSettings.excludedBundleIDs
        ) {
            switch blockReason {
            case .disabled:
                return
            case .secureEventInput, .secureTextField:
                resetBufferAndUpdateStatus(
                    TextExpanderRuntimeStatus(secureInputActive: true, cjkIMEActive: false, compositionBlocked: false, frontmostExcluded: false)
                )
                return
            case .excludedApp:
                resetBufferAndUpdateStatus(
                    TextExpanderRuntimeStatus(secureInputActive: false, cjkIMEActive: false, compositionBlocked: false, frontmostExcluded: true)
                )
                return
            }
        }

        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate) {
            lock.lock()
            matcher.reset()
            lock.unlock()
            return
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        if Self.bufferResetKeyCodes.contains(keyCode) {
            lock.lock()
            matcher.reset()
            lock.unlock()
            return
        }

        // CJK IME 입력 소스 및 조합 상태(markedText) 검사
        let inputSource = Self.currentInputSourceInfo()
        let compositionState = Self.compositionState(for: focusedElement, inputSource: inputSource)
        let imeDecision = ExpanderIMEGuard.evaluate(
            inputSource: inputSource,
            compositionState: compositionState,
            respectCJKIME: currentSettings.respectCJKIME
        )

        if imeDecision == .blockAndReset {
            resetBufferAndUpdateStatus(
                TextExpanderRuntimeStatus(
                    secureInputActive: false,
                    cjkIMEActive: inputSource.isCJKOrIME,
                    compositionBlocked: true,
                    frontmostExcluded: false
                )
            )
            return
        }

        publishRuntimeStatus(
            TextExpanderRuntimeStatus(
                secureInputActive: false,
                cjkIMEActive: inputSource.isCJKOrIME,
                compositionBlocked: false,
                frontmostExcluded: false
            )
        )

        if keyCode == 51 { // Backspace
            lock.lock()
            matcher.handleBackspace()
            lock.unlock()
            return
        }

        var len = 0
        var chars = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &len, unicodeString: &chars)
        guard let decoded = ExpanderCharacterMetrics.decodeUTF16(chars, length: len) else {
            // 데드키 또는 조합 시작 키: 버퍼를 비워 오작동을 방지한다.
            lock.lock()
            matcher.reset()
            lock.unlock()
            return
        }

        var matched: TextSnippet?
        lock.lock()
        for ch in decoded {
            if let hit = matcher.appendCharacter(ch, snippets: snippets) {
                matched = hit
                break
            }
        }
        guard let matched else {
            lock.unlock()
            return
        }

        let resolvedBody = ExpanderNestedSnippetResolver.resolve(
            body: matched.body,
            rootSnippetID: matched.id,
            snippets: snippets
        )
        let fillInFields = ExpanderFillInParser.parseFields(in: resolvedBody)
        let deletionCount = ExpanderCharacterMetrics.triggerDeletionCount(for: matched.trigger)
        let restoreDelayMs = settings.clipboardRestoreDelayMs

        if !fillInFields.isEmpty {
            pendingFillInActive = true
            let fillInCallback = onFillInRequested
            lock.unlock()

            let previousPID = frontApp?.processIdentifier
            DispatchQueue.main.async {
                let clip = NSPasteboard.general.string(forType: .string) ?? ""
                let req = ExpanderFillInRequest(
                    snippet: matched,
                    fields: fillInFields,
                    clipboardText: clip,
                    triggerDeletionCount: deletionCount,
                    previousAppPID: previousPID
                )
                if let fillInCallback {
                    fillInCallback(req)
                } else {
                    // Fill-in UI가 연결되지 않은 경우 기본값으로 안전하게 완료한다.
                    self.completeFillIn(request: req, values: ExpanderFillInParser.defaultValues(for: fillInFields))
                }
            }
            return
        }

        if let idx = snippets.firstIndex(where: { $0.id == matched.id }) {
            snippets[idx].usageCount += 1
        }
        settings.totalExpansions += 1
        let cb = onSnippetExpanded
        lock.unlock()

        DispatchQueue.main.async {
            let clip = NSPasteboard.general.string(forType: .string) ?? ""
            let allSnippets = self.currentSnippets()
            let expanded = TextExpanderMatcher.expand(
                snippet: matched,
                clipboardText: clip,
                snippets: allSnippets
            )
            let saved = ExpanderCharacterMetrics.savedCharacterCount(
                expandedText: expanded.text,
                triggerDeletionCount: deletionCount
            )
            self.lock.lock()
            if let idx = self.snippets.firstIndex(where: { $0.id == matched.id }) {
                self.snippets[idx].savedCharacters += saved
            }
            self.settings.totalSavedKeystrokes += saved
            self.lock.unlock()

            cb?(matched, expanded)
            self.injectExpansion(
                triggerDeletionCount: deletionCount,
                output: expanded,
                restoreDelayMs: restoreDelayMs
            )
            self.persistNow()
        }
    }

    private func resetBufferAndUpdateStatus(_ status: TextExpanderRuntimeStatus) {
        lock.lock()
        matcher.reset()
        lock.unlock()
        publishRuntimeStatus(status)
    }

    // MARK: - Lossless Pasteboard Injection

    private func injectExpansion(triggerDeletionCount: Int, output: ExpandedSnippetOutput, restoreDelayMs: Int) {
        let backend = SystemExpanderPasteboardBackend(pasteboard: .general)
        let transaction = ExpanderPasteboardTransaction(backend: backend, expansionText: output.text)

        for _ in 0..<max(0, triggerDeletionCount) {
            postKey(51, flags: []) // Backspace
        }
        postKey(9, flags: .maskCommand) // Cmd+V
        for _ in 0..<max(0, output.cursorBacksteps) {
            postKey(123, flags: []) // Left Arrow
        }

        let delaySeconds = max(0.16, Double(restoreDelayMs) / 1000.0)
        DispatchQueue.main.asyncAfter(deadline: .now() + delaySeconds) {
            transaction.restoreIfUnchanged()
        }
    }

    private func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags) {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticTag)
        up.setIntegerValueField(.eventSourceUserData, value: Self.syntheticTag)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    // MARK: - macOS TIS & AX Inspection Helpers

    private static func currentInputSourceInfo() -> ExpanderInputSourceInfo {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return ExpanderInputSourceInfo(sourceID: "unknown", sourceType: "", languages: [], isASCIICapable: false)
        }
        let sourceID = tisStringProperty(source, key: kTISPropertyInputSourceID) ?? ""
        let sourceType = tisStringProperty(source, key: kTISPropertyInputSourceType) ?? ""
        let languages = tisLanguagesProperty(source)
        let asciiCapable = tisBoolProperty(source, key: kTISPropertyInputSourceIsASCIICapable) ?? false
        return ExpanderInputSourceInfo(
            sourceID: sourceID,
            sourceType: sourceType,
            languages: languages,
            isASCIICapable: asciiCapable
        )
    }

    private static func tisStringProperty(_ source: TISInputSource, key: CFString) -> String? {
        guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    private static func tisBoolProperty(_ source: TISInputSource, key: CFString) -> Bool? {
        guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(raw).takeUnretainedValue())
    }

    private static func tisLanguagesProperty(_ source: TISInputSource) -> [String] {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { return [] }
        let cfArray = Unmanaged<CFArray>.fromOpaque(raw).takeUnretainedValue()
        return (cfArray as? [String]) ?? []
    }

    private func copyFocusedAXElement() -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &value)
        guard err == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    private func copyAXStringAttribute(_ element: AXUIElement?, attribute: CFString) -> String? {
        guard let element else { return nil }
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard err == .success, let str = value as? String else { return nil }
        return str
    }

    private static func compositionState(
        for focusedElement: AXUIElement?,
        inputSource: ExpanderInputSourceInfo
    ) -> ExpanderCompositionState {
        guard let focusedElement else {
            return inputSource.isCJKOrIME ? .unknown : .notComposing
        }
        var markedRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(focusedElement, "AXMarkedTextRange" as CFString, &markedRef)
        if err == .success, let markedRef, CFGetTypeID(markedRef) == AXValueGetTypeID() {
            let axVal = markedRef as! AXValue
            var range = CFRange(location: 0, length: 0)
            if AXValueGetValue(axVal, .cfRange, &range) {
                return range.length > 0 ? .composing : .notComposing
            }
        }
        // AXMarkedTextRange를 조회할 수 없는 앱(Electron, 커스텀 에디터 등):
        // CJK IME 활성 상태라면 조합 상태를 확실히 알 수 없으므로 .unknown 반환 → 보수적 차단.
        return inputSource.isCJKOrIME ? .unknown : .notComposing
    }
}
