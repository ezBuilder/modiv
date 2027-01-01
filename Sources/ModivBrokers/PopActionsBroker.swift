import AppKit
import ApplicationServices
import AVFoundation
import Carbon
import Foundation

// MARK: - AX Selection Snapshot

public struct PopAXSelectionSnapshot: Sendable, Equatable {
    public let frontmostBundleID: String?
    public let selectedText: String
    public let isEditable: Bool

    public init(frontmostBundleID: String?, selectedText: String, isEditable: Bool) {
        self.frontmostBundleID = frontmostBundleID
        self.selectedText = selectedText
        self.isEditable = isEditable
    }
}

/// Value handed from the AX queue to a waiting caller. The caller may give up first, so access is locked.
private final class PopAXResultBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?

    var value: Value? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// Decides whether a replacement still may be written. Exactly one of `beginWrite` / `abandon` wins, so a
/// caller that timed out and copied to the clipboard never sees the text replaced afterwards.
final class PopReplaceGate: @unchecked Sendable {
    private enum State { case pending, writing, abandoned }
    private let lock = NSLock()
    private var state: State = .pending

    func beginWrite() -> Bool {
        lock.withLock {
            guard state == .pending else { return false }
            state = .writing
            return true
        }
    }

    func abandon() -> Bool {
        lock.withLock {
            guard state == .pending else { return false }
            state = .abandoned
            return true
        }
    }
}

// MARK: - PopActionsBroker (#24 PopClip Replacement)

public final class PopActionsBroker: @unchecked Sendable {
    public static let shared = PopActionsBroker()
    private static let ownerID = "modiv.popactions"

    private let lock = NSLock()
    private let axQueue = DispatchQueue(label: "com.modiv.popactions.ax", qos: .userInitiated)
    private var settings = PopActionsSettings()
    private var recentResults: [PopActionExecutionResult] = []
    private var tapToken: GlobalEventTapHub.SubscriptionToken?
    private var mouseDownPoint: CGPoint?
    private var floatingPanel: NSPanel?
    private var activePanelFrame: CGRect?
    private var lastPanelDismissTimestamp: CFAbsoluteTime = 0
    private var autoHideWorkItem: DispatchWorkItem?
    private var globalDismissMonitor: Any?
    private var localDismissMonitor: Any?
    private var appSwitchObserver: NSObjectProtocol?
    private let synthesizer = AVSpeechSynthesizer()

    public var onPersistSettings: (@Sendable (String) -> Void)?
    public var localizeString: (@Sendable (String) -> String)?
    public var onActionFeedback: (@Sendable (PopActionExecutionResult) -> Void)?

    // Injectable side-effect & environment providers for deterministic headless testing
    public var clipboardWriter: @Sendable (String) -> Void = { text in
        ClipboardProBroker.shared.copyPlainString(text)
    }
    public var urlOpener: @Sendable (URL) -> Bool = { url in
        NSWorkspace.shared.open(url)
    }
    public var ttsSpeaker: (@Sendable (String) -> Void)?
    public var accessibilityCheckProvider: @Sendable () -> Bool = {
        AXIsProcessTrusted()
    }
    public var eventTapActiveProvider: @Sendable () -> Bool = {
        GlobalEventTapHub.shared.isTapActive
    }
    public var frontmostBundleIDProvider: @Sendable () -> String? = {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }
    /// Optional injectable browser tab URL provider for headless testing.
    /// The returned URL is used strictly in memory for domain exclusion checks and is never persisted or transmitted.
    public var browserURLProvider: (@Sendable (_ bundleID: String) -> String?)?
    public var axSnapshotProvider: (@Sendable () -> PopAXSelectionSnapshot?)?
    /// Low-level reader that runs on the AX queue. Unlike `axSnapshotProvider`, replacing it keeps the real queueing.
    var axReader: @Sendable (_ frontmostBundleID: String?, _ messagingTimeout: Float) -> PopAXSelectionSnapshot? = {
        PopActionsBroker.performSafeAXRead(frontmostBundleID: $0, messagingTimeout: $1)
    }
    public var axReplaceProvider: (@Sendable (_ expectedBundleID: String?, _ expectedText: String, _ replacement: String) -> PopInPlaceReplaceStatus)?

    public init() {}

    deinit {
        teardown()
    }

    // MARK: - Settings & Status

    public func currentSettings() -> PopActionsSettings {
        lock.lock()
        defer { lock.unlock() }
        return settings
    }

    public func updateSettings(_ mutate: (inout PopActionsSettings) -> Void) {
        lock.lock()
        mutate(&settings)
        let copy = settings
        let cb = onPersistSettings
        lock.unlock()
        if let data = try? JSONEncoder().encode(copy), let json = String(data: data, encoding: .utf8) {
            cb?(json)
        }
        reconcileEventTap(enabled: copy.enabled)
    }

    public func importSettingsJSON(_ json: String) {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(PopActionsSettings.self, from: data) else { return }
        lock.lock()
        settings = decoded
        lock.unlock()
    }

    public func exportSettingsJSON() -> String {
        guard let data = try? JSONEncoder().encode(currentSettings()),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    public func isExcludedApp(bundleID: String) -> Bool {
        currentSettings().effectiveActions(for: bundleID) == nil
    }

    public func isExcludedDomain(url: String?) -> Bool {
        currentSettings().isDomainExcluded(url: url)
    }

    /// Resolves allowed actions for the given app and optional active browser tab URL.
    /// If URL cannot be read or permission is unavailable (`nil`), domain exclusion is skipped and app-level rules apply.
    public func resolveAllowedActions(bundleID: String?, activeURL: String? = nil) -> [PopActionKind]? {
        currentSettings().effectiveActions(for: bundleID, activeURL: activeURL)
    }

    public func runtimeStatus() -> PopActionsRuntimeStatus {
        let cfg = currentSettings()
        guard cfg.enabled else { return .disabled }
        guard accessibilityCheckProvider() else { return .missingAccessibility }
        guard eventTapActiveProvider() else { return .tapFailed }
        return .active
    }

    public func runningApplications() -> [PopRunningAppInfo] {
        var seen: Set<String> = []
        var items: [PopRunningAppInfo] = []
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,
                  let bid = app.bundleIdentifier, !bid.isEmpty else { continue }
            let key = bid.lowercased()
            guard seen.insert(key).inserted else { continue }
            let name = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)
            items.append(PopRunningAppInfo(bundleID: bid, name: (name?.isEmpty == false ? name! : bid)))
        }
        return items.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func recentExecutions(limit: Int = 12) -> [PopActionExecutionResult] {
        lock.lock()
        defer { lock.unlock() }
        return Array(recentResults.suffix(limit).reversed())
    }

    // MARK: - Execution

    private func localized(_ key: String, fallback: String) -> String {
        localizeString?(key) ?? fallback
    }

    public func localizedTitle(for action: PopActionKind) -> String {
        localizeString?(action.localizationKey) ?? action.titleKo
    }

    @discardableResult
    public func executeAction(
        _ action: PopActionKind,
        on text: String,
        performSideEffects: Bool = true,
        selectionContext: PopAXSelectionSnapshot? = nil
    ) -> PopActionExecutionResult {
        let cfg = currentSettings()
        let base = PopTextTransformEngine.apply(action, to: text, localize: localizeString)
        var finalResult = base

        if performSideEffects {
            if let ctx = selectionContext,
               cfg.replaceInPlaceWhenEditable,
               action.supportsInPlaceReplace {
                let replaceStatus = attemptInPlaceReplace(
                    expectedBundleID: ctx.frontmostBundleID,
                    expectedText: ctx.selectedText,
                    replacement: base.outputText
                )
                switch replaceStatus {
                case .replacedInPlace:
                    // Do NOT overwrite user clipboard when in-place replacement succeeded.
                    finalResult = PopActionExecutionResult(
                        action: action,
                        inputPreview: base.inputPreview,
                        outputText: base.outputText,
                        summary: localized("popactions.summary.replaced_in_place", fallback: "선택 텍스트를 제자리 교체함"),
                        copiedToClipboard: false,
                        replacedInPlace: true,
                        replaceStatus: .replacedInPlace
                    )
                case .contextChanged:
                    // Frontmost app or selection changed: abort safely without modifying selection or clipboard.
                    finalResult = PopActionExecutionResult(
                        action: action,
                        inputPreview: base.inputPreview,
                        outputText: base.outputText,
                        summary: localized("popactions.summary.context_changed", fallback: "앞 앱 또는 선택이 변경되어 교체를 취소함"),
                        copiedToClipboard: false,
                        replacedInPlace: false,
                        replaceStatus: .contextChanged
                    )
                case .fallbackCopiedToClipboard, .notApplicable:
                    clipboardWriter(base.outputText)
                    finalResult = PopActionExecutionResult(
                        action: action,
                        inputPreview: base.inputPreview,
                        outputText: base.outputText,
                        summary: localized("popactions.summary.fallback_copied", fallback: "편집 불가 영역 · 클립보드에 복사함"),
                        copiedToClipboard: true,
                        replacedInPlace: false,
                        replaceStatus: .fallbackCopiedToClipboard
                    )
                }
            } else {
                if base.copiedToClipboard {
                    clipboardWriter(base.outputText)
                }
                if action == .webSearch, let url = URL(string: base.outputText) {
                    _ = urlOpener(url)
                }
                if action == .speakTTS {
                    speak(base.outputText)
                }
            }
        }

        recordResult(finalResult)
        if performSideEffects {
            onActionFeedback?(finalResult)
        }
        return finalResult
    }

    @discardableResult
    public func executeCustomAction(
        _ custom: PopCustomAction,
        on text: String,
        performSideEffects: Bool = true
    ) -> PopActionExecutionResult {
        let preview = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
        guard let url = PopCustomActionValidator.buildURL(template: custom.urlTemplate, text: text) else {
            let res = PopActionExecutionResult(
                action: .webSearch,
                customActionName: custom.name,
                inputPreview: preview,
                outputText: "",
                summary: localized("popactions.summary.custom_invalid", fallback: "허용되지 않은 URL 형식입니다"),
                copiedToClipboard: false
            )
            recordResult(res)
            return res
        }

        if performSideEffects {
            _ = urlOpener(url)
        }
        let fmt = localized("popactions.summary.custom_opened_fmt", fallback: "사용자 액션 열기: %@")
        let res = PopActionExecutionResult(
            action: .webSearch,
            customActionName: custom.name,
            inputPreview: preview,
            outputText: url.absoluteString,
            summary: String(format: fmt, custom.name),
            copiedToClipboard: false
        )
        recordResult(res)
        if performSideEffects {
            onActionFeedback?(res)
        }
        return res
    }

    private func recordResult(_ res: PopActionExecutionResult) {
        lock.lock()
        recentResults.append(res)
        if recentResults.count > 40 { recentResults.removeFirst(recentResults.count - 40) }
        lock.unlock()
    }

    // MARK: - TTS

    public func speak(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let customSpeaker = ttsSpeaker {
            customSpeaker(trimmed)
            return
        }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
    }

    public func stopSpeaking() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    // MARK: - Safe Off-Main-Thread AX Reading & In-Place Replacement

    public func readSelectedTextViaAX(timeoutSeconds: TimeInterval = 0.20) -> String? {
        readSelectionSnapshotViaAX(timeoutSeconds: timeoutSeconds)?.selectedText
    }

    public func readSelectionSnapshotViaAX(timeoutSeconds: TimeInterval = 0.20) -> PopAXSelectionSnapshot? {
        if let injected = axSnapshotProvider {
            return injected()
        }
        let frontBundle = frontmostBundleIDProvider()
        dispatchPrecondition(condition: .notOnQueue(axQueue))
        let sem = DispatchSemaphore(value: 0)
        let box = PopAXResultBox<PopAXSelectionSnapshot>()
        let reader = axReader

        axQueue.async {
            box.value = reader(frontBundle, Float(timeoutSeconds))
            sem.signal()
        }

        guard sem.wait(timeout: .now() + timeoutSeconds) == .success else { return nil }
        return box.value
    }

    /// Reads the selection on the AX queue without blocking the caller. `completion` runs on that queue.
    func requestSelectionSnapshot(
        frontmostBundleID: String?,
        messagingTimeout: Float = 0.20,
        completion: @escaping @Sendable (PopAXSelectionSnapshot) -> Void
    ) {
        let injected = axSnapshotProvider
        let reader = axReader
        axQueue.async {
            let snapshot = injected.map { $0() } ?? reader(frontmostBundleID, messagingTimeout)
            if let snapshot { completion(snapshot) }
        }
    }

    private static func copyFocusedAXElement(messagingTimeout: Float) -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, messagingTimeout)
        var focusedObj: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedObj)
        guard err == .success, let focused = focusedObj else { return nil }
        guard CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = unsafeBitCast(focused, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        return element
    }

    /// Reads the focused browser window document URL via AX only when Accessibility permission is granted.
    /// Never persisted, logged, or transmitted. Returns nil on permission denial, timeout, or unsupported browser.
    private static func performSafeBrowserURLRead(messagingTimeout: Float) -> String? {
        guard AXIsProcessTrusted(),
              let app = NSWorkspace.shared.frontmostApplication else {
            return nil
        }
        let appElem = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElem, messagingTimeout)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElem, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let winObj = winRef,
              CFGetTypeID(winObj) == AXUIElementGetTypeID() else {
            return nil
        }
        let winElem = unsafeBitCast(winObj, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(winElem, messagingTimeout)
        var docRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(winElem, kAXDocumentAttribute as CFString, &docRef) == .success,
              let urlStr = docRef as? String, !urlStr.isEmpty else {
            return nil
        }
        return urlStr
    }

    private func resolveActiveBrowserURLIfNeeded(bundleID: String?, cfg: PopActionsSettings) -> String? {
        guard !cfg.excludedDomains.isEmpty,
              let bundleID,
              PopDomainMatcher.isKnownBrowser(bundleID: bundleID) else {
            return nil
        }
        if let injected = browserURLProvider {
            return injected(bundleID)
        }
        guard accessibilityCheckProvider() else { return nil }
        return Self.performSafeBrowserURLRead(messagingTimeout: 0.15)
    }

    private static func isAXElementEditable(_ element: AXUIElement) -> Bool {
        var settable: DarwinBoolean = false
        let err = AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable)
        guard err == .success, settable.boolValue else { return false }

        var roleObj: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleObj) == .success,
           let role = roleObj as? String {
            if role == (kAXStaticTextRole as String) || role == "AXWebArea" {
                return false
            }
        }
        return true
    }

    private static func performSafeAXRead(frontmostBundleID: String?, messagingTimeout: Float) -> PopAXSelectionSnapshot? {
        guard let element = copyFocusedAXElement(messagingTimeout: messagingTimeout) else { return nil }
        var selectedObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selectedObj) == .success,
              let text = selectedObj as? String else { return nil }
        // Preserve leading/trailing whitespace as-is; only ignore whitespace-only selections.
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let editable = isAXElementEditable(element)
        return PopAXSelectionSnapshot(frontmostBundleID: frontmostBundleID, selectedText: text, isEditable: editable)
    }

    private func attemptInPlaceReplace(
        expectedBundleID: String?,
        expectedText: String,
        replacement: String,
        timeoutSeconds: TimeInterval = 0.25
    ) -> PopInPlaceReplaceStatus {
        if let injected = axReplaceProvider {
            return injected(expectedBundleID, expectedText, replacement)
        }

        let currentBundle = frontmostBundleIDProvider()
        if let expectedBundleID, !expectedBundleID.isEmpty {
            guard let currentBundle, currentBundle.caseInsensitiveCompare(expectedBundleID) == .orderedSame else {
                return .contextChanged
            }
        }

        let sem = DispatchSemaphore(value: 0)
        let box = PopAXResultBox<PopInPlaceReplaceStatus>()
        let gate = PopReplaceGate()

        axQueue.async {
            box.value = Self.performAXReplace(
                expectedText: expectedText,
                replacement: replacement,
                messagingTimeout: Float(timeoutSeconds),
                gate: gate
            )
            sem.signal()
        }

        if sem.wait(timeout: .now() + timeoutSeconds) == .timedOut, !gate.abandon() {
            // The write already started; its own messaging timeout bounds this second wait.
            _ = sem.wait(timeout: .now() + timeoutSeconds * 2)
        }
        return box.value ?? .fallbackCopiedToClipboard
    }

    private static func performAXReplace(
        expectedText: String,
        replacement: String,
        messagingTimeout: Float,
        gate: PopReplaceGate
    ) -> PopInPlaceReplaceStatus {
        guard let element = copyFocusedAXElement(messagingTimeout: messagingTimeout) else {
            return .fallbackCopiedToClipboard
        }
        var selectedObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selectedObj) == .success,
              let currentSelected = selectedObj as? String,
              currentSelected == expectedText else {
            return .contextChanged
        }
        guard isAXElementEditable(element), gate.beginWrite() else { return .fallbackCopiedToClipboard }
        let err = AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, replacement as CFTypeRef)
        return err == .success ? .replacedInPlace : .fallbackCopiedToClipboard
    }

    // MARK: - Lifecycle

    public func start() {
        reconcileEventTap(enabled: currentSettings().enabled)
    }

    public func stop() {
        reconcileEventTap(enabled: false)
        stopSpeaking()
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                self.closeFloatingPanelOnMain()
            }
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.closeFloatingPanelOnMain()
            }
        }
    }

    public func teardown() {
        stop()
        lock.lock()
        recentResults.removeAll()
        lock.unlock()
    }

    public func estimatedMemoryBytes() -> UInt64 {
        UInt64(14 * 1024 + recentExecutions().count * 160)
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "popactions.status":
            let st = currentSettings()
            let status = runtimeStatus()
            return [
                "ok": true,
                "enabled": st.enabled,
                "runtime_status": status.rawValue,
                "accessibility_granted": accessibilityCheckProvider(),
                "event_tap_active": eventTapActiveProvider(),
                "actions_count": st.enabledActions.count,
                "custom_actions_count": st.customActions.count,
                "excluded_domains_count": st.excludedDomains.count,
                "action_groups_count": st.actionGroups.count
            ]
        default:
            return ["ok": false, "error": "unknown_popactions_command", "command": command]
        }
    }

    // MARK: - Global Event Tap & Rapid Double-Click Guard

    private func reconcileEventTap(enabled: Bool) {
        lock.lock()
        let existing = tapToken
        lock.unlock()

        if enabled && existing == nil {
            let mask = GlobalEventTapHub.mask(for: [.leftMouseDown, .leftMouseUp])
            let token = GlobalEventTapHub.shared.register(owner: Self.ownerID, eventsOfInterest: mask, priority: 25) { [weak self] type, event in
                self?.handleMouseEvent(type: type, event: event)
                return Unmanaged.passUnretained(event)
            }
            lock.lock()
            tapToken = token
            lock.unlock()
        } else if !enabled, let existing {
            lock.lock()
            tapToken = nil
            lock.unlock()
            GlobalEventTapHub.shared.unregister(token: existing)
        }
    }

    /// Evaluates whether a mouseUp gesture should be suppressed because the click occurred inside
    /// an active floating panel or within the post-dismiss cooldown (prevents rapid double-click respawn).
    public func shouldSuppressPopupTrigger(
        appKitMousePoint: CGPoint,
        now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    ) -> Bool {
        lock.lock()
        let panelFrame = activePanelFrame
        let lastDismiss = lastPanelDismissTimestamp
        lock.unlock()

        if let panelFrame, panelFrame.insetBy(dx: -4, dy: -4).contains(appKitMousePoint) {
            return true
        }
        if now - lastDismiss < 0.25 {
            return true
        }
        return false
    }

    private func handleMouseEvent(type: CGEventType, event: CGEvent) {
        if type == .leftMouseDown {
            lock.lock()
            mouseDownPoint = event.location
            lock.unlock()
            return
        }
        guard type == .leftMouseUp else { return }
        lock.lock()
        let startPt = mouseDownPoint
        mouseDownPoint = nil
        lock.unlock()

        let endPt = event.location
        let clicks = event.getIntegerValueField(.mouseEventClickState)
        let dragDist = startPt.map { hypot(endPt.x - $0.x, endPt.y - $0.y) } ?? 0
        guard dragDist >= 12.0 || clicks >= 2 else { return }
        guard !IsSecureEventInputEnabled() else { return }

        let mouseNow = NSEvent.mouseLocation
        if shouldSuppressPopupTrigger(appKitMousePoint: mouseNow) {
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self else { return }
            let anchorPoint = NSEvent.mouseLocation
            if self.shouldSuppressPopupTrigger(appKitMousePoint: anchorPoint) {
                return
            }
            let frontID = self.frontmostBundleIDProvider()
            let cfg = self.currentSettings()
            guard cfg.effectiveActions(for: frontID) != nil else {
                return
            }

            self.requestSelectionSnapshot(frontmostBundleID: frontID) { [weak self] snapshot in
                guard let self else { return }
                // Domain check runs off the main thread in memory only; URL is never saved or transmitted.
                let activeURL = self.resolveActiveBrowserURLIfNeeded(bundleID: frontID, cfg: cfg)
                guard let allowedActions = cfg.effectiveActions(for: frontID, activeURL: activeURL) else {
                    return
                }
                let entries = PopTextTransformEngine.availableBarEntries(
                    for: snapshot.selectedText,
                    enabledActions: allowedActions,
                    customActions: cfg.customActions,
                    actionGroups: cfg.actionGroups
                )
                guard !entries.isEmpty else { return }
                DispatchQueue.main.async { [weak self] in
                    self?.showFloatingPanelOnMain(
                        snapshot: snapshot,
                        entries: entries,
                        anchor: anchorPoint,
                        autoHideSeconds: cfg.autoHideSeconds
                    )
                }
            }
        }
    }

    // MARK: - Floating Popup Panel (Screen-Clamped, Overflow Menu, Auto-Dismiss)

    @MainActor
    public func buildFloatingBarView(
        items: [PopBarActionItem],
        onSelectBuiltIn: @escaping (PopActionKind) -> Void,
        onSelectCustom: @escaping (PopCustomAction) -> Void
    ) -> (view: NSView, size: CGSize) {
        buildFloatingBarView(
            entries: items.map { .action($0) },
            onSelectBuiltIn: onSelectBuiltIn,
            onSelectCustom: onSelectCustom
        )
    }

    @MainActor
    private func makeActionMenu(
        for items: [PopBarActionItem],
        onSelectBuiltIn: @escaping (PopActionKind) -> Void,
        onSelectCustom: @escaping (PopCustomAction) -> Void
    ) -> NSMenu {
        let menu = NSMenu()
        for item in items {
            switch item {
            case .builtIn(let kind):
                menu.addItem(PopActionCallbackMenuItem(title: localizedTitle(for: kind)) {
                    onSelectBuiltIn(kind)
                })
            case .custom(let custom):
                menu.addItem(PopActionCallbackMenuItem(title: custom.name) {
                    onSelectCustom(custom)
                })
            }
        }
        return menu
    }

    @MainActor
    public func buildFloatingBarView(
        entries: [PopBarEntry],
        onSelectBuiltIn: @escaping (PopActionKind) -> Void,
        onSelectCustom: @escaping (PopCustomAction) -> Void
    ) -> (view: NSView, size: CGSize) {
        let partition = PopActionLayout.partitionEntries(entries: entries, maxVisibleSlots: 6)
        let slotCount = partition.primary.count + (partition.hasOverflow ? 1 : 0)
        let buttonWidth: CGFloat = 84
        let spacing: CGFloat = 4
        let horizontalInset: CGFloat = 8
        let width = max(140, CGFloat(slotCount) * buttonWidth + CGFloat(max(0, slotCount - 1)) * spacing + horizontalInset * 2)
        let height: CGFloat = 38

        let container = NSView(frame: CGRect(origin: .zero, size: CGSize(width: width, height: height)))
        container.appearance = NSAppearance(named: .darkAqua)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(srgbRed: 0.09, green: 0.13, blue: 0.22, alpha: 0.95).cgColor
        container.layer?.cornerRadius = 11

        let stack = NSStackView(frame: container.bounds.insetBy(dx: horizontalInset, dy: 4))
        stack.orientation = .horizontal
        stack.spacing = spacing
        stack.distribution = .fillEqually
        stack.autoresizingMask = [.width, .height]

        for entry in partition.primary {
            let btn: PopActionCallbackButton
            switch entry {
            case .action(let item):
                let title: String
                let handler: () -> Void
                switch item {
                case .builtIn(let kind):
                    title = localizedTitle(for: kind)
                    handler = { onSelectBuiltIn(kind) }
                case .custom(let custom):
                    title = custom.name
                    handler = { onSelectCustom(custom) }
                }
                btn = PopActionCallbackButton(title: title, action: handler)
            case .group(let group, let groupItems):
                weak var groupBtnRef: PopActionCallbackButton?
                let groupBtn = PopActionCallbackButton(title: group.name + " ▾") { [weak self] in
                    guard let self, let anchorButton = groupBtnRef else { return }
                    let menu = self.makeActionMenu(
                        for: groupItems,
                        onSelectBuiltIn: onSelectBuiltIn,
                        onSelectCustom: onSelectCustom
                    )
                    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchorButton.bounds.height + 4), in: anchorButton)
                }
                groupBtnRef = groupBtn
                btn = groupBtn
            }
            btn.bezelStyle = .recessed
            btn.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            btn.contentTintColor = .white
            btn.lineBreakMode = .byTruncatingTail
            stack.addArrangedSubview(btn)
        }

        if partition.hasOverflow {
            let moreTitle = localized("popactions.popup.more", fallback: "더보기") + " ▾"
            let overflowEntries = partition.overflow
            weak var moreBtnRef: PopActionCallbackButton?
            let moreBtn = PopActionCallbackButton(title: moreTitle) { [weak self] in
                guard let self, let anchorButton = moreBtnRef else { return }
                let menu = NSMenu()
                for overflowEntry in overflowEntries {
                    switch overflowEntry {
                    case .action(let overflowItem):
                        switch overflowItem {
                        case .builtIn(let kind):
                            menu.addItem(PopActionCallbackMenuItem(title: self.localizedTitle(for: kind)) {
                                onSelectBuiltIn(kind)
                            })
                        case .custom(let custom):
                            menu.addItem(PopActionCallbackMenuItem(title: custom.name) {
                                onSelectCustom(custom)
                            })
                        }
                    case .group(let group, let groupItems):
                        let parentItem = NSMenuItem(title: group.name, action: nil, keyEquivalent: "")
                        parentItem.submenu = self.makeActionMenu(
                            for: groupItems,
                            onSelectBuiltIn: onSelectBuiltIn,
                            onSelectCustom: onSelectCustom
                        )
                        menu.addItem(parentItem)
                    }
                }
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchorButton.bounds.height + 4), in: anchorButton)
            }
            moreBtn.bezelStyle = .recessed
            moreBtn.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            moreBtn.contentTintColor = .white
            moreBtn.lineBreakMode = .byTruncatingTail
            moreBtnRef = moreBtn
            stack.addArrangedSubview(moreBtn)
        }

        container.addSubview(stack)
        return (container, CGSize(width: width, height: height))
    }

    @MainActor
    private func showFloatingPanelOnMain(
        snapshot: PopAXSelectionSnapshot,
        entries: [PopBarEntry],
        anchor: CGPoint,
        autoHideSeconds: Double
    ) {
        closeFloatingPanelOnMain(recordDismissTimestamp: false)

        let built = buildFloatingBarView(
            entries: entries,
            onSelectBuiltIn: { [weak self] kind in
                guard let self else { return }
                self.closeFloatingPanelOnMain(recordDismissTimestamp: true)
                _ = self.executeAction(kind, on: snapshot.selectedText, performSideEffects: true, selectionContext: snapshot)
            },
            onSelectCustom: { [weak self] custom in
                guard let self else { return }
                self.closeFloatingPanelOnMain(recordDismissTimestamp: true)
                _ = self.executeCustomAction(custom, on: snapshot.selectedText, performSideEffects: true)
            }
        )

        let screenFrames = NSScreen.screens.map(\.visibleFrame)
        let clampedRect = PopPopupGeometry.clampedFrame(
            anchor: anchor,
            panelSize: built.size,
            screenVisibleFrames: screenFrames
        )

        let panel = NSPanel(
            contentRect: clampedRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        panel.contentView = built.view
        panel.orderFrontRegardless()

        floatingPanel = panel
        lock.lock()
        activePanelFrame = clampedRect
        lock.unlock()

        installDismissMonitorsOnMain(panel: panel)

        let work = DispatchWorkItem { [weak self] in
            self?.closeFloatingPanelOnMain(recordDismissTimestamp: false)
        }
        autoHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1.5, autoHideSeconds), execute: work)
    }

    @MainActor
    private func installDismissMonitorsOnMain(panel: NSPanel) {
        removeDismissMonitorsOnMain()

        let dismissMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]
        globalDismissMonitor = NSEvent.addGlobalMonitorForEvents(matching: dismissMask) { [weak self] event in
            DispatchQueue.main.async {
                guard let self, let currentPanel = self.floatingPanel else { return }
                if event.type == .leftMouseDown || event.type == .rightMouseDown {
                    if currentPanel.frame.contains(NSEvent.mouseLocation) {
                        return
                    }
                }
                self.closeFloatingPanelOnMain(recordDismissTimestamp: true)
            }
        }

        localDismissMonitor = NSEvent.addLocalMonitorForEvents(matching: dismissMask) { [weak self] event in
            guard let self, let currentPanel = self.floatingPanel else { return event }
            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                if currentPanel.frame.contains(NSEvent.mouseLocation) {
                    return event
                }
            }
            self.closeFloatingPanelOnMain(recordDismissTimestamp: true)
            return event
        }

        appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.closeFloatingPanelOnMain(recordDismissTimestamp: true)
            }
        }
    }

    @MainActor
    private func removeDismissMonitorsOnMain() {
        if let monitor = globalDismissMonitor {
            NSEvent.removeMonitor(monitor)
            globalDismissMonitor = nil
        }
        if let monitor = localDismissMonitor {
            NSEvent.removeMonitor(monitor)
            localDismissMonitor = nil
        }
        if let observer = appSwitchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            appSwitchObserver = nil
        }
    }

    @MainActor
    private func closeFloatingPanelOnMain(recordDismissTimestamp: Bool = true) {
        autoHideWorkItem?.cancel()
        autoHideWorkItem = nil
        removeDismissMonitorsOnMain()
        let wasVisible = floatingPanel != nil
        floatingPanel?.orderOut(nil)
        floatingPanel = nil
        lock.lock()
        activePanelFrame = nil
        if recordDismissTimestamp && wasVisible {
            lastPanelDismissTimestamp = CFAbsoluteTimeGetCurrent()
        }
        lock.unlock()
    }
}

private final class PopActionCallbackButton: NSButton {
    private let handler: () -> Void

    init(title: String, action: @escaping () -> Void) {
        self.handler = action
        super.init(frame: .zero)
        self.title = title
        self.target = self
        self.action = #selector(didTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func didTap() { handler() }
}

private final class PopActionCallbackMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, action: @escaping () -> Void) {
        self.handler = action
        super.init(title: title, action: #selector(didSelect), keyEquivalent: "")
        self.target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func didSelect() { handler() }
}
