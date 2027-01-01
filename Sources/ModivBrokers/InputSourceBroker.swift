import AppKit
import ApplicationServices
import Carbon
import Foundation

// MARK: - Input Source Models

public struct InputSourceEntry: Sendable, Codable, Identifiable, Equatable {
    public let id: String
    public let localizedName: String
    public let isSelected: Bool

    public init(id: String, localizedName: String, isSelected: Bool) {
        self.id = id
        self.localizedName = localizedName
        self.isSelected = isSelected
    }

    public func toDictionary() -> [String: Any] {
        [
            "id": id,
            "name": localizedName,
            "is_selected": isSelected
        ]
    }
}

public struct AppInputRule: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let bundleID: String
    public let appName: String
    public var inputSourceID: String
    public var inputSourceName: String
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        bundleID: String,
        appName: String,
        inputSourceID: String,
        inputSourceName: String,
        enabled: Bool = true
    ) {
        self.id = id
        self.bundleID = bundleID
        self.appName = appName
        self.inputSourceID = inputSourceID
        self.inputSourceName = inputSourceName
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, bundleID, appName, inputSourceID, inputSourceName, enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.bundleID = try c.decode(String.self, forKey: .bundleID)
        self.appName = try c.decodeIfPresent(String.self, forKey: .appName) ?? ""
        self.inputSourceID = try c.decodeIfPresent(String.self, forKey: .inputSourceID) ?? ""
        self.inputSourceName = try c.decodeIfPresent(String.self, forKey: .inputSourceName) ?? ""
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

public struct URLInputRule: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var domainPattern: String
    public var inputSourceID: String
    public var inputSourceName: String
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        domainPattern: String,
        inputSourceID: String,
        inputSourceName: String,
        enabled: Bool = true
    ) {
        self.id = id
        self.domainPattern = domainPattern
        self.inputSourceID = inputSourceID
        self.inputSourceName = inputSourceName
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, domainPattern, inputSourceID, inputSourceName, enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.domainPattern = try c.decode(String.self, forKey: .domainPattern)
        self.inputSourceID = try c.decodeIfPresent(String.self, forKey: .inputSourceID) ?? ""
        self.inputSourceName = try c.decodeIfPresent(String.self, forKey: .inputSourceName) ?? ""
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

public struct InputAutomationSettings: Codable, Sendable, Equatable {
    public var autoSwitchEnabled: Bool
    public var urlRulesEnabled: Bool
    public var caretBadgeEnabled: Bool
    public var badgeDurationSeconds: Double
    public var showOnManualSwitch: Bool

    public init(
        autoSwitchEnabled: Bool = true,
        urlRulesEnabled: Bool = true,
        caretBadgeEnabled: Bool = true,
        badgeDurationSeconds: Double = 0.8,
        showOnManualSwitch: Bool = true
    ) {
        self.autoSwitchEnabled = autoSwitchEnabled
        self.urlRulesEnabled = urlRulesEnabled
        self.caretBadgeEnabled = caretBadgeEnabled
        self.badgeDurationSeconds = badgeDurationSeconds
        self.showOnManualSwitch = showOnManualSwitch
    }

    private enum CodingKeys: String, CodingKey {
        case autoSwitchEnabled, urlRulesEnabled, caretBadgeEnabled, badgeDurationSeconds, showOnManualSwitch
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.autoSwitchEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoSwitchEnabled) ?? true
        self.urlRulesEnabled = try c.decodeIfPresent(Bool.self, forKey: .urlRulesEnabled) ?? true
        self.caretBadgeEnabled = try c.decodeIfPresent(Bool.self, forKey: .caretBadgeEnabled) ?? true
        self.badgeDurationSeconds = try c.decodeIfPresent(Double.self, forKey: .badgeDurationSeconds) ?? 0.8
        self.showOnManualSwitch = try c.decodeIfPresent(Bool.self, forKey: .showOnManualSwitch) ?? true
    }
}

public struct InputBadgeEvent: Sendable, Equatable {
    public let inputSourceID: String
    public let shortSymbol: String
    public let localizedName: String
    public let isKorean: Bool
    public let appName: String
    public let caretScreenRect: CGRect?
    public let cursorLocation: CGPoint
    public let durationSeconds: Double
    public let timestamp: Date

    public init(
        inputSourceID: String,
        shortSymbol: String,
        localizedName: String,
        isKorean: Bool,
        appName: String,
        caretScreenRect: CGRect?,
        cursorLocation: CGPoint,
        durationSeconds: Double = 0.8,
        timestamp: Date = Date()
    ) {
        self.inputSourceID = inputSourceID
        self.shortSymbol = shortSymbol
        self.localizedName = localizedName
        self.isKorean = isKorean
        self.appName = appName
        self.caretScreenRect = caretScreenRect
        self.cursorLocation = cursorLocation
        self.durationSeconds = durationSeconds
        self.timestamp = timestamp
    }
}

// MARK: - InputSourceBroker

/// 플래그십 #11 입력기 브로커.
/// - `NSWorkspace` 앱 전환 감시 + Carbon TIS 앱/URL 도메인별 자동 한영(다국어) 전환 규칙
/// - AX 텍스트 캐럿 좌표 추출 + 0.8초 커서 배지 이벤트 콜백
public final class InputSourceBroker: @unchecked Sendable {
    public static let shared = InputSourceBroker()

    private static let browserBundleIDs: Set<String> = [
        "com.apple.Safari",
        "com.google.Chrome",
        "company.thebrowser.Browser",
        "com.brave.Browser",
        "com.microsoft.edgemac",
        "org.mozilla.firefox"
    ]

    private let lock = NSLock()
    private var appRules: [AppInputRule] = []
    private var urlRules: [URLInputRule] = []
    private var settings = InputAutomationSettings()
    private var appObserver: NSObjectProtocol?
    private var tisObserver: NSObjectProtocol?
    private var lastReportedInputID: String = ""
    private var lastAutoSwitchTimestamp: TimeInterval = 0

    public var onInputBadgeEvent: (@Sendable (InputBadgeEvent) -> Void)?
    public var onCurrentInputChanged: (@Sendable (String, String) -> Void)?
    public var onPersistAppRules: (@Sendable (String) -> Void)?
    public var onPersistURLRules: (@Sendable (String) -> Void)?
    public var onPersistSettings: (@Sendable (String) -> Void)?
    public var onBackupCorruptState: (@Sendable (String, String) -> Bool)?

    private var appRulesGuard = ResilientPersistenceGuard()
    private var urlRulesGuard = ResilientPersistenceGuard()
    private var settingsGuard = ResilientPersistenceGuard()

    public init() {}

    deinit {
        stopMonitoring()
    }

    // MARK: - Carbon TIS Core API (Backward Compatible)

    public func currentInputSourceID() -> String {
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return ""
        }
        return stringProperty(current, key: kTISPropertyInputSourceID) ?? ""
    }

    public func currentInputSourceName() -> String {
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return ""
        }
        return stringProperty(current, key: kTISPropertyLocalizedName) ?? currentInputSourceID()
    }

    public func listKeyboardInputSources() -> [InputSourceEntry] {
        let currentID = currentInputSourceID()
        let filter: [CFString: Any] = [
            kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource!,
            kTISPropertyInputSourceIsSelectCapable: kCFBooleanTrue!
        ]
        guard let listRef = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }

        return listRef.compactMap { src in
            guard let id = stringProperty(src, key: kTISPropertyInputSourceID), !id.isEmpty else {
                return nil
            }
            let name = stringProperty(src, key: kTISPropertyLocalizedName) ?? id
            return InputSourceEntry(id: id, localizedName: name, isSelected: id == currentID)
        }
    }

    @discardableResult
    public func selectInputSource(id: String) -> Bool {
        let filter: [CFString: Any] = [
            kTISPropertyInputSourceID: id
        ]
        guard let listRef = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource],
              let target = listRef.first else {
            return false
        }
        let ok = TISSelectInputSource(target) == noErr
        if ok {
            let name = stringProperty(target, key: kTISPropertyLocalizedName) ?? id
            let cb = onCurrentInputChanged
            DispatchQueue.main.async { cb?(id, name) }
        }
        return ok
    }

    public func isNaturalScrollEnabled() -> Bool {
        let val = CFPreferencesCopyValue(
            "com.apple.swipescrolldirection" as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        if let boolVal = val as? Bool {
            return boolVal
        }
        return true
    }

    @discardableResult
    public func setNaturalScroll(enabled: Bool) -> Bool {
        CFPreferencesSetValue(
            "com.apple.swipescrolldirection" as CFString,
            enabled as CFBoolean,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        return CFPreferencesSynchronize(
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
    }

    // MARK: - Badge Symbol & Pure Rule Engine (Testable)

    public static func badgeSymbol(for inputSourceID: String, localizedName: String) -> (symbol: String, isKorean: Bool) {
        let joined = "\(inputSourceID) \(localizedName)".lowercased()
        if joined.contains("korean") || joined.contains("hangul") || joined.contains("한글") || joined.contains("두벌식") || joined.contains("세벌식") {
            return ("한", true)
        }
        if joined.contains("japanese") || joined.contains("hiragana") || joined.contains("kotoeri") || joined.contains("일본") {
            return ("あ", false)
        }
        if joined.contains("pinyin") || joined.contains("scim") || joined.contains("tcim") || joined.contains("chinese") || joined.contains("중국") {
            return ("拼", false)
        }
        if joined.contains("abc") || joined.contains(".us") || joined.contains("english") || joined.contains("roman") || joined.contains("british") {
            return ("A", false)
        }
        let trimmed = localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = trimmed.isEmpty ? "EN" : String(trimmed.prefix(2)).uppercased()
        return (fallback, false)
    }

    public static func extractHost(from rawURL: String) -> String? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), let host = url.host, !host.isEmpty {
            return host.lowercased()
        }
        if let url = URL(string: "https://\(trimmed)"), let host = url.host, !host.isEmpty {
            return host.lowercased()
        }
        return nil
    }

    public static func domainMatches(host: String, pattern: String) -> Bool {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanPattern = (extractHost(from: pattern) ?? pattern)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !cleanHost.isEmpty, !cleanPattern.isEmpty else { return false }
        return cleanHost == cleanPattern || cleanHost.hasSuffix(".\(cleanPattern)")
    }

    /// 앱 번들 ID + 활성 브라우저 URL 기반 목표 입력기 ID 계산(URL 규칙 최우선).
    public func resolveTargetInputSourceID(bundleID: String, activeURL: String? = nil) -> String? {
        lock.lock()
        let cfg = settings
        let uRules = urlRules
        let aRules = appRules
        lock.unlock()

        guard cfg.autoSwitchEnabled else { return nil }

        if cfg.urlRulesEnabled, let activeURL, let host = Self.extractHost(from: activeURL) {
            if let matchedURL = uRules.first(where: { $0.enabled && Self.domainMatches(host: host, pattern: $0.domainPattern) }) {
                return matchedURL.inputSourceID
            }
        }
        if let matchedApp = aRules.first(where: { $0.enabled && $0.bundleID == bundleID }) {
            return matchedApp.inputSourceID
        }
        return nil
    }

    // MARK: - Rule & Settings CRUD (Vault JSON)

    public func currentSettings() -> InputAutomationSettings {
        lock.lock()
        defer { lock.unlock() }
        return settings
    }

    public func updateSettings(_ mutate: (inout InputAutomationSettings) -> Void) {
        lock.lock()
        mutate(&settings)
        let copy = settings
        let persist = onPersistSettings
        let backup = onBackupCorruptState
        let allowed = settingsGuard.canProceedWithSave { raw in
            guard let backup else { return false }
            return backup("settings", raw)
        }
        lock.unlock()
        guard allowed else { return }
        if let data = try? JSONEncoder().encode(copy), let json = String(data: data, encoding: .utf8) {
            persist?(json)
        }
    }

    public func appRulesSnapshot() -> [AppInputRule] {
        lock.lock()
        defer { lock.unlock() }
        return appRules
    }

    public func urlRulesSnapshot() -> [URLInputRule] {
        lock.lock()
        defer { lock.unlock() }
        return urlRules
    }

    public func upsertAppRule(_ rule: AppInputRule) {
        lock.lock()
        if let idx = appRules.firstIndex(where: { $0.id == rule.id || $0.bundleID == rule.bundleID }) {
            appRules[idx] = rule
        } else {
            appRules.insert(rule, at: 0)
        }
        let copy = appRules
        let persist = onPersistAppRules
        let backup = onBackupCorruptState
        let allowed = appRulesGuard.canProceedWithSave { raw in
            guard let backup else { return false }
            return backup("app_rules", raw)
        }
        lock.unlock()
        guard allowed else { return }
        persist?(Self.encodeJSON(copy))
    }

    public func deleteAppRule(id: UUID) {
        lock.lock()
        appRules.removeAll { $0.id == id }
        let copy = appRules
        let persist = onPersistAppRules
        let backup = onBackupCorruptState
        let allowed = appRulesGuard.canProceedWithSave { raw in
            guard let backup else { return false }
            return backup("app_rules", raw)
        }
        lock.unlock()
        guard allowed else { return }
        persist?(Self.encodeJSON(copy))
    }

    public func upsertURLRule(_ rule: URLInputRule) {
        let normalized = URLInputRule(
            id: rule.id,
            domainPattern: (Self.extractHost(from: rule.domainPattern) ?? rule.domainPattern).lowercased(),
            inputSourceID: rule.inputSourceID,
            inputSourceName: rule.inputSourceName,
            enabled: rule.enabled
        )
        lock.lock()
        if let idx = urlRules.firstIndex(where: { $0.id == normalized.id || $0.domainPattern == normalized.domainPattern }) {
            urlRules[idx] = normalized
        } else {
            urlRules.insert(normalized, at: 0)
        }
        let copy = urlRules
        let persist = onPersistURLRules
        let backup = onBackupCorruptState
        let allowed = urlRulesGuard.canProceedWithSave { raw in
            guard let backup else { return false }
            return backup("url_rules", raw)
        }
        lock.unlock()
        guard allowed else { return }
        persist?(Self.encodeJSON(copy))
    }

    public func deleteURLRule(id: UUID) {
        lock.lock()
        urlRules.removeAll { $0.id == id }
        let copy = urlRules
        let persist = onPersistURLRules
        let backup = onBackupCorruptState
        let allowed = urlRulesGuard.canProceedWithSave { raw in
            guard let backup else { return false }
            return backup("url_rules", raw)
        }
        lock.unlock()
        guard allowed else { return }
        persist?(Self.encodeJSON(copy))
    }

    @discardableResult
    public func loadAppRulesJSON(_ json: String) -> ResilientListResult<AppInputRule> {
        let result = ResilientListDecoder.decodeList(
            AppInputRule.self,
            from: json,
            isValid: { !$0.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        )
        lock.lock()
        appRulesGuard.recordDecode(raw: json, isCorrupted: result.isCorrupted, droppedCount: result.droppedCount)
        if !result.isCorrupted {
            appRules = result.items
        }
        if result.hasLoss, let backup = onBackupCorruptState {
            _ = appRulesGuard.writePendingBackupIfNeeded { raw in backup("app_rules", raw) }
        }
        lock.unlock()
        return result
    }

    @discardableResult
    public func loadURLRulesJSON(_ json: String) -> ResilientListResult<URLInputRule> {
        let result = ResilientListDecoder.decodeList(
            URLInputRule.self,
            from: json,
            isValid: { !$0.domainPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        )
        lock.lock()
        urlRulesGuard.recordDecode(raw: json, isCorrupted: result.isCorrupted, droppedCount: result.droppedCount)
        if !result.isCorrupted {
            urlRules = result.items
        }
        if result.hasLoss, let backup = onBackupCorruptState {
            _ = urlRulesGuard.writePendingBackupIfNeeded { raw in backup("url_rules", raw) }
        }
        lock.unlock()
        return result
    }

    @discardableResult
    public func loadSettingsJSON(_ json: String) -> ResilientObjectResult<InputAutomationSettings> {
        let result = ResilientListDecoder.decodeObject(InputAutomationSettings.self, from: json)
        lock.lock()
        settingsGuard.recordDecode(raw: json, isCorrupted: result.isCorrupted, droppedCount: 0)
        if let decoded = result.value {
            settings = decoded
        }
        if result.isCorrupted, let backup = onBackupCorruptState {
            _ = settingsGuard.writePendingBackupIfNeeded { raw in backup("settings", raw) }
        }
        lock.unlock()
        return result
    }

    public func exportAppRulesJSON() -> String {
        lock.lock()
        let copy = appRules
        lock.unlock()
        return Self.encodeJSON(copy)
    }

    public func exportURLRulesJSON() -> String {
        lock.lock()
        let copy = urlRules
        lock.unlock()
        return Self.encodeJSON(copy)
    }

    public func exportSettingsJSON() -> String {
        lock.lock()
        let copy = settings
        lock.unlock()
        return Self.encodeJSON(copy)
    }

    // MARK: - Live App Switch & TIS Notification Monitoring

    public func startMonitoring() {
        lock.lock()
        let alreadyActive = appObserver != nil
        lastReportedInputID = currentInputSourceID()
        lock.unlock()
        guard !alreadyActive else { return }

        let wsToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            self.handleAppActivated(app)
        }

        let tisName = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        let dToken = DistributedNotificationCenter.default().addObserver(
            forName: tisName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleTISSelectionChanged()
        }

        lock.lock()
        appObserver = wsToken
        tisObserver = dToken
        lock.unlock()
    }

    public func stopMonitoring() {
        lock.lock()
        let ws = appObserver
        let tis = tisObserver
        appObserver = nil
        tisObserver = nil
        lock.unlock()

        if let ws { NSWorkspace.shared.notificationCenter.removeObserver(ws) }
        if let tis { DistributedNotificationCenter.default().removeObserver(tis) }
    }

    /// 커서 배지 수동 미리보기/테스트 트리거.
    public func emitBadgeForCurrentInput(appName: String? = nil) {
        let currentID = currentInputSourceID()
        let name = currentInputSourceName()
        let badge = Self.badgeSymbol(for: currentID, localizedName: name)
        let resolvedApp = appName ?? NSWorkspace.shared.frontmostApplication?.localizedName ?? "Modiv"
        let caret = focusedCaretScreenRect()
        let mouse = NSEvent.mouseLocation
        let cfg = currentSettings()

        let event = InputBadgeEvent(
            inputSourceID: currentID,
            shortSymbol: badge.symbol,
            localizedName: name,
            isKorean: badge.isKorean,
            appName: resolvedApp,
            caretScreenRect: caret,
            cursorLocation: mouse,
            durationSeconds: cfg.badgeDurationSeconds
        )
        lock.lock()
        let cb = onInputBadgeEvent
        lock.unlock()
        DispatchQueue.main.async { cb?(event) }
    }

    private func handleAppActivated(_ app: NSRunningApplication) {
        let bundleID = app.bundleIdentifier ?? ""
        let appName = app.localizedName ?? bundleID
        let activeURL = Self.browserBundleIDs.contains(bundleID) ? probeFocusedBrowserURL(pid: app.processIdentifier) : nil

        if let targetID = resolveTargetInputSourceID(bundleID: bundleID, activeURL: activeURL) {
            let currentID = currentInputSourceID()
            if targetID != currentID {
                lock.lock()
                lastAutoSwitchTimestamp = CFAbsoluteTimeGetCurrent()
                lock.unlock()
                _ = selectInputSource(id: targetID)
            }
            if currentSettings().caretBadgeEnabled {
                emitBadgeForCurrentInput(appName: appName)
            }
            return
        }

        if currentSettings().caretBadgeEnabled {
            emitBadgeForCurrentInput(appName: appName)
        }
    }

    private func handleTISSelectionChanged() {
        let currentID = currentInputSourceID()
        let name = currentInputSourceName()
        lock.lock()
        let prev = lastReportedInputID
        lastReportedInputID = currentID
        let recentAuto = (CFAbsoluteTimeGetCurrent() - lastAutoSwitchTimestamp) < 0.25
        let cfg = settings
        let onChanged = onCurrentInputChanged
        lock.unlock()

        onChanged?(currentID, name)
        guard currentID != prev, !recentAuto else { return }
        if cfg.caretBadgeEnabled && cfg.showOnManualSwitch {
            emitBadgeForCurrentInput()
        }
    }

    // MARK: - AX Caret & Browser URL Extraction

    /// 현재 포커스된 텍스트 입력 캐럿의 AppKit 화면 좌표를 조회한다(미승인·미지원 시 nil 폴백).
    public func focusedCaretScreenRect() -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focused = focusedRef else {
            return nil
        }
        let element = focused as! AXUIElement

        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeVal = rangeRef else {
            return nil
        }

        var boundsRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeVal,
            &boundsRef
        ) == .success, let boundsVal = boundsRef else {
            return nil
        }

        var axRect = CGRect.zero
        guard AXValueGetValue(boundsVal as! AXValue, .cgRect, &axRect),
              axRect.height > 0, axRect.height < 200 else {
            return nil
        }

        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? 900
        let appKitY = primaryMaxY - axRect.maxY
        return CGRect(x: axRect.minX, y: appKitY, width: max(2, axRect.width), height: axRect.height)
    }

    private func probeFocusedBrowserURL(pid: Int32) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let appElem = AXUIElementCreateApplication(pid)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElem, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let win = winRef else {
            return nil
        }
        var docRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(win as! AXUIElement, kAXDocumentAttribute as CFString, &docRef) == .success,
           let urlStr = docRef as? String, !urlStr.isEmpty {
            return urlStr
        }
        return nil
    }

    // MARK: - Legacy Bridge Router (Backward Compatible)

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "input.snapshot":
            let sources = listKeyboardInputSources()
            let currentID = currentInputSourceID()
            let currentName = sources.first { $0.id == currentID }?.localizedName ?? currentID
            let badge = Self.badgeSymbol(for: currentID, localizedName: currentName)
            return [
                "current_id": currentID,
                "current_name": currentName,
                "badge_symbol": badge.symbol,
                "sources": sources.map { $0.toDictionary() },
                "natural_scroll": isNaturalScrollEnabled(),
                "app_rule_count": appRulesSnapshot().count,
                "url_rule_count": urlRulesSnapshot().count
            ]
        case "input.select":
            guard let id = arguments["id"], !id.isEmpty else {
                return ["ok": false, "error": "missing_input_source_id"]
            }
            let ok = selectInputSource(id: id)
            return ["ok": ok, "current_id": currentInputSourceID()]
        case "input.natural_scroll":
            let next: Bool
            if let val = arguments["enabled"]?.lowercased() {
                next = (val == "true" || val == "1" || val == "on")
            } else {
                next = !isNaturalScrollEnabled()
            }
            let ok = setNaturalScroll(enabled: next)
            return ["ok": ok, "natural_scroll": isNaturalScrollEnabled()]
        default:
            return ["error": "unknown_input_command", "command": command]
        }
    }

    public func estimatedMemoryBytes() -> UInt64 {
        lock.lock()
        let count = appRules.count + urlRules.count
        lock.unlock()
        return UInt64(24_576 + count * 384)
    }

    public func teardown() {
        stopMonitoring()
    }

    private func stringProperty(_ source: TISInputSource, key: CFString) -> String? {
        guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    private static func encodeJSON<T: Encodable>(_ value: T) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let str = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return str
    }
}
