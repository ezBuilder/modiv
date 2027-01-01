import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Foundation
import IOKit.hid

// MARK: - Live System Provider

private struct LivePresenterSystemProvider: PresenterSystemProviding {
    func isAccessibilityGranted() -> Bool {
        AXIsProcessTrusted()
    }

    func isInputMonitoringGranted() -> Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    func isSecureEventInputEnabled() -> Bool {
        IsSecureEventInputEnabled()
    }

    func isDarkModeEnabled() -> Bool {
        NativeBrokerHub.shared.system.isDarkModeEnabled()
    }

    func frontmostAppPID() -> Int32? {
        NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    func frontmostAppBundleID() -> String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    func onScreenWindows() -> [PresenterWindowInfo] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var result: [PresenterWindowInfo] = []
        result.reserveCapacity(rawList.count)
        for dict in rawList {
            // Never read or store kCGWindowName (window titles).
            guard let num = dict[kCGWindowNumber as String] as? Int,
                  let pid = dict[kCGWindowOwnerPID as String] as? Int32,
                  let layer = dict[kCGWindowLayer as String] as? Int else {
                continue
            }
            var rect = CGRect.zero
            if let boundsDict = dict[kCGWindowBounds as String] as? NSDictionary {
                var parsed = CGRect.zero
                if CGRectMakeWithDictionaryRepresentation(boundsDict, &parsed) {
                    rect = parsed
                }
            }
            result.append(PresenterWindowInfo(windowNumber: num, ownerPID: pid, layer: layer, bounds: rect))
        }
        return result
    }

    func runningApps() -> [PresenterRunningAppInfo] {
        var seen = Set<String>()
        var apps: [PresenterRunningAppInfo] = []
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,
                  let bid = app.bundleIdentifier,
                  !bid.isEmpty else { continue }
            let key = PresenterLogic.normalizedBundleID(bid)
            guard seen.insert(key).inserted else { continue }
            apps.append(PresenterRunningAppInfo(bundleID: bid, name: app.localizedName ?? bid))
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

// MARK: - Live Screen Overlays (Keycast HUD, Full-Screen Annotation, Cursor Spotlight)

private final class ScreenAnnotationPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

private final class ScreenAnnotationDrawingView: NSView {
    var canvasState = AnnotationCanvasState()
    var currentPoints: [CGPoint] = []
    var activeTool: AnnotationToolKind = .freehand
    var activeColorHex: String = "#2563EB"
    var lineWidth: CGFloat = 4.0
    var autoFadeEnabled: Bool = false
    var autoFadeSeconds: Double = 3.0
    var onClose: (() -> Void)?

    private let hintLabel: NSTextField
    private var fadeTimer: Timer?

    init(frame frameRect: NSRect, hintText: String) {
        self.hintLabel = NSTextField(labelWithString: hintText)
        super.init(frame: frameRect)
        wantsLayer = true
        hintLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        hintLabel.textColor = .white
        hintLabel.alignment = .center
        hintLabel.wantsLayer = true
        hintLabel.layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.12, blue: 0.22, alpha: 0.85).cgColor
        hintLabel.layer?.cornerRadius = 10
        hintLabel.lineBreakMode = .byTruncatingTail
        addSubview(hintLabel)
        layoutHintLabel()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        fadeTimer?.invalidate()
    }

    func updateHintText(_ text: String) {
        hintLabel.stringValue = text
        layoutHintLabel()
    }

    func updateAppearance(
        tool: AnnotationToolKind,
        colorHex: String,
        lineWidth: CGFloat,
        autoFadeEnabled: Bool,
        autoFadeSeconds: Double
    ) {
        self.activeTool = tool
        self.activeColorHex = colorHex
        self.lineWidth = lineWidth
        self.autoFadeEnabled = autoFadeEnabled
        self.autoFadeSeconds = autoFadeSeconds
        syncFadeTimer()
        needsDisplay = true
    }

    func stopTimers() {
        fadeTimer?.invalidate()
        fadeTimer = nil
    }

    func undo() {
        canvasState.undo()
        needsDisplay = true
    }

    func redo() {
        canvasState.redo()
        needsDisplay = true
    }

    func clearAll() {
        canvasState.clear()
        currentPoints.removeAll()
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutHintLabel()
    }

    private func layoutHintLabel() {
        let maxW = max(240, bounds.width - 48)
        let measured = hintLabel.attributedStringValue.boundingRect(
            with: CGSize(width: maxW - 28, height: 40),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let w = min(maxW, max(280, ceil(measured.width) + 28))
        let h: CGFloat = 30
        hintLabel.frame = NSRect(x: (bounds.width - w) / 2, y: bounds.height - 54, width: w, height: h)
    }

    private func syncFadeTimer() {
        if autoFadeEnabled && !canvasState.strokes.isEmpty {
            if fadeTimer == nil {
                fadeTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    let now = Date()
                    _ = self.canvasState.pruneExpired(
                        now: now,
                        autoFadeEnabled: self.autoFadeEnabled,
                        fadeSeconds: self.autoFadeSeconds
                    )
                    self.needsDisplay = true
                    if self.canvasState.strokes.isEmpty {
                        self.fadeTimer?.invalidate()
                        self.fadeTimer = nil
                    }
                }
            }
        } else {
            fadeTimer?.invalidate()
            fadeTimer = nil
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        currentPoints = [pt]
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if activeTool == .freehand {
            currentPoints.append(pt)
        } else if let first = currentPoints.first {
            currentPoints = [first, pt]
        } else {
            currentPoints = [pt]
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if currentPoints.count >= 2 {
            let stroke = AnnotationStroke(
                points: currentPoints,
                colorHex: activeColorHex,
                lineWidth: Double(lineWidth),
                kind: activeTool,
                createdAt: Date()
            )
            canvasState.addStroke(stroke)
            syncFadeTimer()
        }
        currentPoints.removeAll()
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // ESC
            onClose?()
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased()
        if flags.contains(.command) && key == "z" {
            if flags.contains(.shift) {
                redo()
            } else {
                undo()
            }
            return
        }
        if flags.contains(.command) && (key == "k" || event.keyCode == 51) {
            clearAll()
            return
        }
        super.keyDown(with: event)
    }

    private func nsColor(from hex: String, alpha: CGFloat) -> NSColor {
        if let rgb = PresenterLogic.parseHexColor(hex) {
            return NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: alpha)
        }
        return NSColor(srgbRed: 0.15, green: 0.45, blue: 0.98, alpha: alpha)
    }

    private func drawStroke(
        ctx: CGContext,
        points: [CGPoint],
        kind: AnnotationToolKind,
        colorHex: String,
        width: CGFloat,
        alpha: CGFloat
    ) {
        guard points.count >= 2, alpha > 0.01 else { return }
        ctx.setLineWidth(width)
        ctx.setStrokeColor(nsColor(from: colorHex, alpha: alpha).cgColor)
        switch kind {
        case .freehand:
            ctx.beginPath()
            ctx.move(to: points[0])
            for pt in points.dropFirst() { ctx.addLine(to: pt) }
            ctx.strokePath()
        case .arrow:
            guard let start = points.first, let end = points.last else { return }
            ctx.beginPath()
            ctx.move(to: start)
            ctx.addLine(to: end)
            if let head = PresenterLogic.arrowGeometry(from: start, to: end, headLength: max(14, width * 3.8)) {
                ctx.move(to: end)
                ctx.addLine(to: head.left)
                ctx.move(to: end)
                ctx.addLine(to: head.right)
            }
            ctx.strokePath()
        case .rect:
            guard let start = points.first, let end = points.last else { return }
            let rect = PresenterLogic.normalizedRect(from: start, to: end)
            ctx.stroke(rect)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let now = Date()
        for s in canvasState.strokes where s.points.count >= 2 {
            let fade = PresenterLogic.annotationOpacity(
                createdAt: s.createdAt,
                now: now,
                autoFadeEnabled: autoFadeEnabled,
                fadeSeconds: autoFadeSeconds
            )
            drawStroke(
                ctx: ctx,
                points: s.points,
                kind: s.kind,
                colorHex: s.colorHex,
                width: CGFloat(s.lineWidth),
                alpha: CGFloat(0.95 * fade)
            )
        }
        if currentPoints.count >= 2 {
            drawStroke(
                ctx: ctx,
                points: currentPoints,
                kind: activeTool,
                colorHex: activeColorHex,
                width: lineWidth,
                alpha: 0.95
            )
        }
    }
}

private final class CursorSpotlightView: NSView {
    var cursorPoint: CGPoint = .zero {
        didSet { needsDisplay = true }
    }
    var radius: CGFloat = 110 {
        didSet {
            needsDisplay = true
            setNeedsDisplay(bounds)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        let path = CGMutablePath()
        path.addRect(bounds)
        let circleRect = CGRect(
            x: cursorPoint.x - radius,
            y: cursorPoint.y - radius,
            width: radius * 2,
            height: radius * 2
        )
        path.addEllipse(in: circleRect)
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.52).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }
}

// MARK: - AXObserver C Callback

private func presenterAXWindowCallback(
    _ observer: AXObserver,
    _ element: AXUIElement,
    _ notification: CFString,
    _ refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let broker = Unmanaged<PresenterOverlayBroker>.fromOpaque(refcon).takeUnretainedValue()
    broker.handleObservedWindowChange()
}

// MARK: - PresenterOverlayBroker

public final class PresenterOverlayBroker: @unchecked Sendable {
    public static let shared = PresenterOverlayBroker()
    private static let ownerID = "modiv.presenter"
    private static let spotlightOwnerID = "modiv.presenter.spotlight"
    private static let dimFnOwnerID = "modiv.presenter.dimfn"

    private let system: PresenterSystemProviding
    private let lock = NSLock()
    private var settings = PresenterSettings()
    private var recentKeycasts: [KeycastEvent] = []
    private var runGuard = RunGenerationGuard()
    private var tapToken: GlobalEventTapHub.SubscriptionToken?
    private var spotlightToken: GlobalEventTapHub.SubscriptionToken?
    private var dimFnToken: GlobalEventTapHub.SubscriptionToken?
    private var isFnHoldPaused: Bool = false
    private var cachedKeyboardLayoutData: Data?

    // Main-thread UI state
    private var dimPanelsByDisplayID: [UInt32: NSPanel] = [:]
    private var keycastPanel: NSPanel?
    private var keycastHideWorkItem: DispatchWorkItem?
    private var annotationPanel: ScreenAnnotationPanel?
    private var annotationView: ScreenAnnotationDrawingView?
    private var spotlightPanel: NSPanel?
    private var spotlightView: CursorSpotlightView?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var axObserver: AXObserver?
    private var axObservedPID: Int32 = 0

    public var onPersistSettings: (@Sendable (String) -> Void)?
    public var onKeycastFired: (@Sendable (KeycastEvent) -> Void)?
    public var localizeString: (@Sendable (String) -> String)?

    public convenience init() {
        self.init(system: LivePresenterSystemProvider())
    }

    public init(system: PresenterSystemProviding) {
        self.system = system
    }

    deinit {
        lock.lock()
        runGuard.stop()
        let token = tapToken
        tapToken = nil
        let spToken = spotlightToken
        spotlightToken = nil
        let fnToken = dimFnToken
        dimFnToken = nil
        isFnHoldPaused = false
        lock.unlock()

        if let token {
            GlobalEventTapHub.shared.unregister(token: token)
        }
        if let spToken {
            GlobalEventTapHub.shared.unregister(token: spToken)
        }
        if let fnToken {
            GlobalEventTapHub.shared.unregister(token: fnToken)
        }
        final class CleanupPayload: @unchecked Sendable {
            let wsObs: [NSObjectProtocol]
            let appObs: [NSObjectProtocol]
            let distObs: [NSObjectProtocol]
            let ax: AXObserver?
            let panels: [NSPanel]
            let hideItem: DispatchWorkItem?
            init(wsObs: [NSObjectProtocol], appObs: [NSObjectProtocol], distObs: [NSObjectProtocol], ax: AXObserver?, panels: [NSPanel], hideItem: DispatchWorkItem?) {
                self.wsObs = wsObs
                self.appObs = appObs
                self.distObs = distObs
                self.ax = ax
                self.panels = panels
                self.hideItem = hideItem
            }
            @MainActor func run() {
                hideItem?.cancel()
                let wsCenter = NSWorkspace.shared.notificationCenter
                for obs in wsObs { wsCenter.removeObserver(obs) }
                let appCenter = NotificationCenter.default
                for obs in appObs { appCenter.removeObserver(obs) }
                let distCenter = DistributedNotificationCenter.default()
                for obs in distObs { distCenter.removeObserver(obs) }
                if let ax {
                    CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(ax), .defaultMode)
                }
                for panel in panels {
                    panel.orderOut(nil)
                    panel.contentView = nil
                    panel.close()
                }
            }
        }
        let payload = CleanupPayload(
            wsObs: workspaceObservers,
            appObs: appObservers,
            distObs: distributedObservers,
            ax: axObserver,
            panels: Array(dimPanelsByDisplayID.values) + [keycastPanel, annotationPanel, spotlightPanel].compactMap { $0 },
            hideItem: keycastHideWorkItem
        )
        if Thread.isMainThread {
            MainActor.assumeIsolated { payload.run() }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { payload.run() }
            }
        }
    }

    public func currentSettings() -> PresenterSettings {
        lock.lock()
        defer { lock.unlock() }
        return settings
    }

    public func recentEvents(limit: Int = 8) -> [KeycastEvent] {
        lock.lock()
        defer { lock.unlock() }
        return Array(recentKeycasts.suffix(limit))
    }

    public func runningApps() -> [PresenterRunningAppInfo] {
        system.runningApps()
    }

    public func runtimeStatus() -> PresenterRuntimeStatus {
        lock.lock()
        let cfg = settings
        let hasKeyTap = tapToken != nil
        let hasFnTap = dimFnToken != nil
        let fnPaused = isFnHoldPaused
        let isActive = runGuard.isActive
        lock.unlock()

        let axOK = system.isAccessibilityGranted()
        let inputOK = system.isInputMonitoringGranted()
        let tapActive = hasKeyTap && GlobalEventTapHub.shared.isTapActive
        let keyState = PresenterLogic.keycasterState(
            enabled: cfg.keycasterEnabled && isActive,
            accessibilityGranted: axOK,
            inputMonitoringGranted: inputOK,
            eventTapActive: tapActive
        )
        let fnTapActive = hasFnTap && GlobalEventTapHub.shared.isTapActive
        let fnState = PresenterLogic.fnHoldPauseState(
            enabled: isActive && cfg.dimEnabled && cfg.dimFnHoldPauseEnabled,
            accessibilityGranted: axOK,
            inputMonitoringGranted: inputOK,
            eventTapActive: fnTapActive
        )
        let frontBundle = system.frontmostAppBundleID()
        let excludedActive = cfg.dimEnabled && PresenterLogic.isAppExcluded(
            bundleID: frontBundle,
            excludedBundleIDs: cfg.dimExcludedBundleIDs
        )
        let appearanceMode = DimAppearanceMode.current(isDarkMode: system.isDarkModeEnabled())
        return PresenterRuntimeStatus(
            keycasterState: keyState,
            accessibilityGranted: axOK,
            inputMonitoringGranted: inputOK,
            eventTapActive: tapActive,
            dimActive: isActive && cfg.dimEnabled && !excludedActive && !fnPaused,
            dimExcludedActive: excludedActive,
            dimAppearanceMode: appearanceMode,
            dimFnHoldState: fnState,
            dimPausedByFn: isActive && cfg.dimEnabled && cfg.dimFnHoldPauseEnabled && fnPaused,
            spotlightActive: isActive && cfg.spotlightEnabled,
            annotationOpen: isAnnotationOverlayOpen()
        )
    }

    public func updateSettings(_ mutate: (inout PresenterSettings) -> Void) {
        lock.lock()
        mutate(&settings)
        settings.dimOpacity = PresenterLogic.clampedOpacity(settings.dimOpacity)
        settings.dimLightOpacity = PresenterLogic.clampedOpacity(settings.dimLightOpacity)
        settings.dimDarkOpacity = PresenterLogic.clampedOpacity(settings.dimDarkOpacity)
        settings.spotlightRadius = PresenterLogic.clampedRadius(settings.spotlightRadius)
        settings.annotationWidth = PresenterLogic.clampedAnnotationWidth(settings.annotationWidth)
        settings.annotationAutoFadeSeconds = PresenterLogic.clampedAutoFadeSeconds(settings.annotationAutoFadeSeconds)
        let copy = settings
        let cb = onPersistSettings
        let isActive = runGuard.isActive
        let token = runGuard.generation
        lock.unlock()

        if let data = try? JSONEncoder().encode(copy), let json = String(data: data, encoding: .utf8) {
            cb?(json)
        }
        if isActive {
            reconcileRuntime(for: copy, runToken: token)
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.annotationView?.updateAppearance(
                    tool: copy.annotationTool,
                    colorHex: copy.annotationColorHex,
                    lineWidth: CGFloat(copy.annotationWidth),
                    autoFadeEnabled: copy.annotationAutoFadeEnabled,
                    autoFadeSeconds: copy.annotationAutoFadeSeconds
                )
            }
        }
    }

    public func importSettingsJSON(_ json: String) {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(PresenterSettings.self, from: data) else { return }
        lock.lock()
        settings = decoded
        lock.unlock()
    }

    public func exportSettingsJSON() -> String {
        let copy = currentSettings()
        guard let data = try? JSONEncoder().encode(copy), let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    public func triggerSampleKeycast(_ keys: String = "⌘⇧4") {
        let ev = KeycastEvent(displayKeys: keys)
        lock.lock()
        recentKeycasts.append(ev)
        if recentKeycasts.count > 20 { recentKeycasts.removeFirst(recentKeycasts.count - 20) }
        let pos = settings.keycasterPosition
        let cb = onKeycastFired
        lock.unlock()
        cb?(ev)
        DispatchQueue.main.async { [weak self] in
            self?.showKeycastHUDOnMain(text: keys, position: pos)
        }
    }

    public func isAnnotationOverlayOpen() -> Bool {
        if Thread.isMainThread {
            return annotationPanel?.isVisible == true
        }
        return false
    }

    public func toggleAnnotationOverlay() {
        let cfg = currentSettings()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.annotationPanel?.isVisible == true {
                self.closeAnnotationOverlayOnMain()
            } else {
                self.showAnnotationOverlayOnMain(settings: cfg)
            }
        }
    }

    public func closeAnnotationOverlay() {
        DispatchQueue.main.async { [weak self] in
            self?.closeAnnotationOverlayOnMain()
        }
    }

    public func isRunning() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return runGuard.isActive
    }

    public func start() {
        lock.lock()
        let runToken = runGuard.start()
        let cfg = settings
        lock.unlock()

        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRunTokenCurrent(runToken) else { return }
            self.installObserversOnMain(runToken: runToken)
            self.refreshKeyboardLayoutCacheOnMain()
            self.attachAXObserverToFrontmostOnMain(runToken: runToken)
        }
        reconcileRuntime(for: cfg, runToken: runToken)
    }

    public func stop() {
        lock.lock()
        runGuard.stop()
        let token = tapToken
        tapToken = nil
        let spToken = spotlightToken
        spotlightToken = nil
        let fnToken = dimFnToken
        dimFnToken = nil
        isFnHoldPaused = false
        lock.unlock()

        if let token {
            GlobalEventTapHub.shared.unregister(token: token)
        }
        if let spToken {
            GlobalEventTapHub.shared.unregister(token: spToken)
        }
        if let fnToken {
            GlobalEventTapHub.shared.unregister(token: fnToken)
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                removeObserversOnMain()
                detachAXObserverOnMain()
                closeAllPanelsOnMain()
            }
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.removeObserversOnMain()
                self.detachAXObserverOnMain()
                self.closeAllPanelsOnMain()
            }
        }
    }

    public func teardown() {
        stop()
        lock.lock()
        recentKeycasts.removeAll()
        cachedKeyboardLayoutData = nil
        lock.unlock()
    }

    public func estimatedMemoryBytes() -> UInt64 {
        UInt64(14 * 1024 + recentEvents().count * 128)
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "presenter.status":
            let st = currentSettings()
            let rt = runtimeStatus()
            return [
                "ok": true,
                "dim": st.dimEnabled,
                "dim_active": rt.dimActive,
                "dim_appearance": rt.dimAppearanceMode.rawValue,
                "dim_paused_by_fn": rt.dimPausedByFn,
                "dim_fn_state": rt.dimFnHoldState.rawValue,
                "keycaster": st.keycasterEnabled,
                "keycaster_state": rt.keycasterState.rawValue,
                "spotlight": st.spotlightEnabled
            ]
        default:
            return ["ok": false, "error": "unknown_presenter_command", "command": command]
        }
    }

    fileprivate func handleObservedWindowChange() {
        lock.lock()
        let isActive = runGuard.isActive
        let runToken = runGuard.generation
        let cfg = settings
        lock.unlock()
        guard isActive, cfg.dimEnabled else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRunTokenCurrent(runToken) else { return }
            let latest = self.currentSettings()
            guard latest.dimEnabled else { return }
            self.applyCurrentDimPanelsOnMain(settings: latest)
        }
    }

    private func isRunTokenCurrent(_ token: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return runGuard.isCurrent(token)
    }

    private func localized(_ key: String, fallback: String) -> String {
        if let hit = localizeString?(key), !hit.isEmpty, hit != key {
            return hit
        }
        return fallback
    }

    private func reconcileRuntime(for cfg: PresenterSettings, runToken: UInt64) {
        guard isRunTokenCurrent(runToken) else { return }

        lock.lock()
        let existingToken = tapToken
        let existingSpToken = spotlightToken
        let existingFnToken = dimFnToken
        lock.unlock()

        if cfg.keycasterEnabled && existingToken == nil {
            let mask = GlobalEventTapHub.mask(for: [.keyDown])
            let token = GlobalEventTapHub.shared.register(owner: Self.ownerID, eventsOfInterest: mask, priority: 40) { [weak self] _, event in
                self?.handleKeyDown(event)
                return Unmanaged.passUnretained(event)
            }
            lock.lock()
            if runGuard.isCurrent(runToken) {
                tapToken = token
            } else {
                lock.unlock()
                GlobalEventTapHub.shared.unregister(token: token)
                return
            }
            lock.unlock()
        } else if !cfg.keycasterEnabled, let token = existingToken {
            lock.lock()
            tapToken = nil
            lock.unlock()
            GlobalEventTapHub.shared.unregister(token: token)
        }

        if cfg.spotlightEnabled && existingSpToken == nil {
            let mask = GlobalEventTapHub.mask(for: [.mouseMoved, .leftMouseDragged])
            let token = GlobalEventTapHub.shared.register(owner: Self.spotlightOwnerID, eventsOfInterest: mask, priority: 20) { [weak self] _, event in
                guard let self, self.isRunTokenCurrent(runToken) else {
                    return Unmanaged.passUnretained(event)
                }
                let loc = NSEvent.mouseLocation
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isRunTokenCurrent(runToken) else { return }
                    self.updateSpotlightLocationOnMain(loc)
                }
                return Unmanaged.passUnretained(event)
            }
            lock.lock()
            if runGuard.isCurrent(runToken) {
                spotlightToken = token
            } else {
                lock.unlock()
                GlobalEventTapHub.shared.unregister(token: token)
                return
            }
            lock.unlock()
        } else if !cfg.spotlightEnabled, let spToken = existingSpToken {
            lock.lock()
            spotlightToken = nil
            lock.unlock()
            GlobalEventTapHub.shared.unregister(token: spToken)
        }

        let wantsFnTap = cfg.dimEnabled && cfg.dimFnHoldPauseEnabled
        if wantsFnTap && existingFnToken == nil {
            let mask = GlobalEventTapHub.mask(for: [.flagsChanged])
            let token = GlobalEventTapHub.shared.register(owner: Self.dimFnOwnerID, eventsOfInterest: mask, priority: 35) { [weak self] type, event in
                guard let self, type == .flagsChanged else {
                    return Unmanaged.passUnretained(event)
                }
                self.handleDimFnFlagsChanged(event, runToken: runToken)
                return Unmanaged.passUnretained(event)
            }
            lock.lock()
            if runGuard.isCurrent(runToken) {
                dimFnToken = token
            } else {
                lock.unlock()
                GlobalEventTapHub.shared.unregister(token: token)
                return
            }
            lock.unlock()
        } else if !wantsFnTap, let fnToken = existingFnToken {
            lock.lock()
            dimFnToken = nil
            isFnHoldPaused = false
            lock.unlock()
            GlobalEventTapHub.shared.unregister(token: fnToken)
        }

        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRunTokenCurrent(runToken) else { return }
            if cfg.dimEnabled {
                self.applyCurrentDimPanelsOnMain(settings: cfg)
            } else {
                self.closeDimPanelsOnMain()
            }
            if cfg.spotlightEnabled {
                self.showOrUpdateSpotlightPanelOnMain(radius: CGFloat(cfg.spotlightRadius))
            } else {
                self.closeSpotlightPanelOnMain()
            }
            self.annotationView?.updateAppearance(
                tool: cfg.annotationTool,
                colorHex: cfg.annotationColorHex,
                lineWidth: CGFloat(cfg.annotationWidth),
                autoFadeEnabled: cfg.annotationAutoFadeEnabled,
                autoFadeSeconds: cfg.annotationAutoFadeSeconds
            )
        }
    }

    private func handleDimFnFlagsChanged(_ event: CGEvent, runToken: UInt64) {
        let pressed = PresenterLogic.isFnPressed(flags: event.flags)
        lock.lock()
        let isActive = runGuard.isCurrent(runToken)
        let enabled = settings.dimEnabled && settings.dimFnHoldPauseEnabled
        let changed = isActive && enabled && (isFnHoldPaused != pressed)
        if changed {
            isFnHoldPaused = pressed
        }
        let cfg = settings
        lock.unlock()

        guard changed else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRunTokenCurrent(runToken) else { return }
            self.applyCurrentDimPanelsOnMain(settings: cfg)
        }
    }

    @MainActor
    private func applyCurrentDimPanelsOnMain(settings cfg: PresenterSettings) {
        lock.lock()
        let paused = cfg.dimFnHoldPauseEnabled && isFnHoldPaused
        lock.unlock()
        let mode = DimAppearanceMode.current(isDarkMode: system.isDarkModeEnabled())
        let style = cfg.dimStyle(for: mode)
        updateDimPanelsOnMain(
            opacity: style.opacity,
            tone: style.tone,
            excludedBundleIDs: cfg.dimExcludedBundleIDs,
            pausedByFn: paused
        )
    }

    private func handleKeyDown(_ event: CGEvent) {
        lock.lock()
        let isActive = runGuard.isActive
        let runToken = runGuard.generation
        let cfg = settings
        let layoutData = cachedKeyboardLayoutData
        lock.unlock()
        guard isActive, cfg.keycasterEnabled else { return }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        guard let formatted = KeycastFormatter.format(
            keyCode: keyCode,
            flags: event.flags,
            shortcutsOnly: cfg.keycasterShortcutsOnly,
            isSecureInput: system.isSecureEventInputEnabled(),
            characterLookup: { code, _ in
                Self.translateKeyCode(code, layoutData: layoutData)
            }
        ) else { return }

        // Keep only recent display strings in memory; never log or persist typed keys.
        let ev = KeycastEvent(displayKeys: formatted)
        lock.lock()
        recentKeycasts.append(ev)
        if recentKeycasts.count > 20 { recentKeycasts.removeFirst(recentKeycasts.count - 20) }
        let cb = onKeycastFired
        lock.unlock()
        cb?(ev)

        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRunTokenCurrent(runToken) else { return }
            self.showKeycastHUDOnMain(text: formatted, position: cfg.keycasterPosition)
        }
    }

    // MARK: - Keyboard Layout Translation (Cached Data)

    @MainActor
    private func refreshKeyboardLayoutCacheOnMain() {
        guard let sourceRef = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let rawPtr = TISGetInputSourceProperty(sourceRef, kTISPropertyUnicodeKeyLayoutData) else {
            lock.lock()
            cachedKeyboardLayoutData = nil
            lock.unlock()
            return
        }
        let cfData = Unmanaged<CFData>.fromOpaque(rawPtr).takeUnretainedValue()
        let data = cfData as Data
        lock.lock()
        cachedKeyboardLayoutData = data
        lock.unlock()
    }

    private static func translateKeyCode(_ keyCode: Int64, layoutData: Data?) -> String? {
        guard let layoutData, !layoutData.isEmpty, keyCode >= 0, keyCode <= Int64(UInt16.max) else {
            return nil
        }
        var deadKeyState: UInt32 = 0
        let maxChars = 4
        var chars = [UniChar](repeating: 0, count: maxChars)
        var actualLength: Int = 0
        let status = layoutData.withUnsafeBytes { rawBuffer -> OSStatus in
            guard let basePtr = rawBuffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return OSStatus(-1)
            }
            return UCKeyTranslate(
                basePtr,
                UInt16(keyCode),
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &deadKeyState,
                maxChars,
                &actualLength,
                &chars
            )
        }
        guard status == noErr, actualLength > 0 else { return nil }
        let s = String(utf16CodeUnits: chars, count: actualLength)
        guard !s.isEmpty else { return nil }
        return s
    }

    // MARK: - Observers & AXObserver

    @MainActor
    private func installObserversOnMain(runToken: UInt64) {
        removeObserversOnMain()
        let wsCenter = NSWorkspace.shared.notificationCenter
        let appCenter = NotificationCenter.default
        let distCenter = DistributedNotificationCenter.default()

        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.isRunTokenCurrent(runToken) else { return }
                MainActor.assumeIsolated {
                    self.attachAXObserverToFrontmostOnMain(runToken: runToken)
                    let cfg = self.currentSettings()
                    if cfg.dimEnabled {
                        self.applyCurrentDimPanelsOnMain(settings: cfg)
                    }
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.isRunTokenCurrent(runToken) else { return }
                MainActor.assumeIsolated {
                    let cfg = self.currentSettings()
                    if cfg.dimEnabled {
                        self.applyCurrentDimPanelsOnMain(settings: cfg)
                    }
                }
            }
        )
        appObservers.append(
            appCenter.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.isRunTokenCurrent(runToken) else { return }
                MainActor.assumeIsolated {
                    let cfg = self.currentSettings()
                    if cfg.dimEnabled {
                        self.applyCurrentDimPanelsOnMain(settings: cfg)
                    }
                    if cfg.spotlightEnabled {
                        self.showOrUpdateSpotlightPanelOnMain(radius: CGFloat(cfg.spotlightRadius))
                    }
                }
            }
        )
        appObservers.append(
            appCenter.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.isRunTokenCurrent(runToken) else { return }
                MainActor.assumeIsolated {
                    let cfg = self.currentSettings()
                    if cfg.dimEnabled {
                        self.applyCurrentDimPanelsOnMain(settings: cfg)
                    }
                }
            }
        )
        distributedObservers.append(
            distCenter.addObserver(
                forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self, self.isRunTokenCurrent(runToken) else { return }
                MainActor.assumeIsolated {
                    self.refreshKeyboardLayoutCacheOnMain()
                }
            }
        )
        distributedObservers.append(
            distCenter.addObserver(
                forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self, self.isRunTokenCurrent(runToken) else { return }
                MainActor.assumeIsolated {
                    let cfg = self.currentSettings()
                    if cfg.dimEnabled {
                        self.applyCurrentDimPanelsOnMain(settings: cfg)
                    }
                }
            }
        )
    }

    @MainActor
    private func removeObserversOnMain() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers { wsCenter.removeObserver(obs) }
        workspaceObservers.removeAll()

        let appCenter = NotificationCenter.default
        for obs in appObservers { appCenter.removeObserver(obs) }
        appObservers.removeAll()

        let distCenter = DistributedNotificationCenter.default()
        for obs in distributedObservers { distCenter.removeObserver(obs) }
        distributedObservers.removeAll()
    }

    @MainActor
    private func attachAXObserverToFrontmostOnMain(runToken: UInt64) {
        guard isRunTokenCurrent(runToken), system.isAccessibilityGranted(),
              let pid = system.frontmostAppPID(), pid > 0 else {
            detachAXObserverOnMain()
            return
        }
        if axObservedPID == pid && axObserver != nil { return }
        detachAXObserverOnMain()

        var observer: AXObserver?
        let err = AXObserverCreate(pid, presenterAXWindowCallback, &observer)
        guard err == .success, let observer else { return }

        let appElem = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        _ = AXObserverAddNotification(observer, appElem, kAXFocusedWindowChangedNotification as CFString, refcon)
        _ = AXObserverAddNotification(observer, appElem, kAXMainWindowChangedNotification as CFString, refcon)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        axObserver = observer
        axObservedPID = pid
    }

    @MainActor
    private func detachAXObserverOnMain() {
        if let observer = axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
            axObserver = nil
        }
        axObservedPID = 0
    }

    // MARK: - Screen Helpers

    @MainActor
    private static func currentScreenInfos() -> [(screen: NSScreen, info: PresenterScreenInfo)] {
        NSScreen.screens.enumerated().map { idx, screen in
            let num = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            let displayID = num ?? UInt32(idx + 1)
            return (screen, PresenterScreenInfo(displayID: displayID, frame: screen.frame, visibleFrame: screen.visibleFrame))
        }
    }

    @MainActor
    private static func screenContaining(point: CGPoint) -> NSScreen? {
        let items = currentScreenInfos()
        guard let idx = PresenterLogic.screenIndex(containing: point, in: items.map(\.info)) else {
            return NSScreen.main ?? NSScreen.screens.first
        }
        return items[idx].screen
    }

    // MARK: - Keycast HUD

    @MainActor
    private func showKeycastHUDOnMain(text: String, position: KeycastPosition) {
        guard let screen = Self.screenContaining(point: NSEvent.mouseLocation) ?? NSScreen.main ?? NSScreen.screens.first else {
            return
        }
        let vis = screen.visibleFrame
        let font = NSFont.monospacedSystemFont(ofSize: 22, weight: .bold)
        let maxTextWidth = max(120, vis.width - 108)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let measured = (text as NSString).boundingRect(
            with: CGSize(width: maxTextWidth, height: 240),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        let size = PresenterLogic.keycastHUDSize(
            textWidth: measured.width,
            textHeight: measured.height,
            maxScreenWidth: vis.width
        )
        let origin = PresenterLogic.keycastHUDOrigin(size: size, visibleFrame: vis, position: position)

        let panel = keycastPanel ?? NSPanel(
            contentRect: CGRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]

        let box = NSView(frame: CGRect(origin: .zero, size: size))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.12, blue: 0.20, alpha: 0.90).cgColor
        box.layer?.cornerRadius = 14

        let label = NSTextField(wrappingLabelWithString: text)
        label.font = font
        label.textColor = .white
        label.alignment = .center
        label.usesSingleLineMode = false
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        let labelH = max(28, ceil(measured.height) + 4)
        label.frame = CGRect(
            x: 12,
            y: (size.height - labelH) / 2,
            width: size.width - 24,
            height: labelH
        )
        box.addSubview(label)
        panel.contentView = box
        panel.orderFrontRegardless()
        keycastPanel = panel

        keycastHideWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.keycastPanel?.orderOut(nil)
            self?.keycastPanel?.contentView = nil
        }
        keycastHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    // MARK: - Full-Screen Annotation

    @MainActor
    private func showAnnotationOverlayOnMain(settings cfg: PresenterSettings) {
        closeAnnotationOverlayOnMain()
        let cursor = NSEvent.mouseLocation
        guard let screen = Self.screenContaining(point: cursor) ?? NSScreen.main ?? NSScreen.screens.first else {
            return
        }
        let panel = ScreenAnnotationPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.onEscape = { [weak self] in self?.closeAnnotationOverlayOnMain() }

        let hint = localized(
            "presenter.annotation.overlay_hint",
            fallback: "Annotation active · Drag to draw · ⌘Z Undo · ⌘⇧Z Redo · ⌘K Clear · ESC Exit"
        )
        let view = ScreenAnnotationDrawingView(
            frame: CGRect(origin: .zero, size: screen.frame.size),
            hintText: hint
        )
        view.updateAppearance(
            tool: cfg.annotationTool,
            colorHex: cfg.annotationColorHex,
            lineWidth: CGFloat(cfg.annotationWidth),
            autoFadeEnabled: cfg.annotationAutoFadeEnabled,
            autoFadeSeconds: cfg.annotationAutoFadeSeconds
        )
        view.onClose = { [weak self] in self?.closeAnnotationOverlayOnMain() }
        panel.contentView = view
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
        annotationPanel = panel
        annotationView = view
    }

    @MainActor
    private func closeAnnotationOverlayOnMain() {
        annotationView?.stopTimers()
        annotationView = nil
        annotationPanel?.orderOut(nil)
        annotationPanel?.contentView = nil
        annotationPanel?.close()
        annotationPanel = nil
    }

    // MARK: - Cursor Spotlight

    @MainActor
    private func showOrUpdateSpotlightPanelOnMain(radius: CGFloat) {
        let cursor = NSEvent.mouseLocation
        guard let screen = Self.screenContaining(point: cursor) ?? NSScreen.main ?? NSScreen.screens.first else {
            return
        }
        let local = PresenterLogic.localPoint(fromGlobal: cursor, in: screen.frame)
        if let panel = spotlightPanel, let view = spotlightView {
            if panel.frame != screen.frame {
                panel.setFrame(screen.frame, display: false)
                view.frame = CGRect(origin: .zero, size: screen.frame.size)
            }
            view.radius = radius
            view.cursorPoint = local
            view.needsDisplay = true
        } else {
            let panel = NSPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .floating
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.ignoresMouseEvents = true
            panel.hasShadow = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            let view = CursorSpotlightView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.radius = radius
            view.cursorPoint = local
            panel.contentView = view
            panel.orderFrontRegardless()
            spotlightPanel = panel
            spotlightView = view
        }
    }

    @MainActor
    private func updateSpotlightLocationOnMain(_ screenPoint: CGPoint) {
        guard let panel = spotlightPanel, let view = spotlightView else { return }
        if let targetScreen = Self.screenContaining(point: screenPoint), panel.frame != targetScreen.frame {
            panel.setFrame(targetScreen.frame, display: false)
            view.frame = CGRect(origin: .zero, size: targetScreen.frame.size)
        }
        view.cursorPoint = PresenterLogic.localPoint(fromGlobal: screenPoint, in: panel.frame)
    }

    @MainActor
    private func closeSpotlightPanelOnMain() {
        spotlightPanel?.orderOut(nil)
        spotlightPanel?.contentView = nil
        spotlightPanel?.close()
        spotlightPanel = nil
        spotlightView = nil
    }

    // MARK: - Background Dimming (In-place Reuse & Below Active Window)

    @MainActor
    private func updateDimPanelsOnMain(
        opacity: Double,
        tone: DimTonePreset,
        excludedBundleIDs: [String],
        pausedByFn: Bool = false
    ) {
        let frontBundle = system.frontmostAppBundleID()
        guard PresenterLogic.shouldShowDim(
            dimEnabled: true,
            frontmostBundleID: frontBundle,
            excludedBundleIDs: excludedBundleIDs,
            pausedByFnHold: pausedByFn
        ) else {
            for panel in dimPanelsByDisplayID.values {
                panel.orderOut(nil)
            }
            return
        }

        let clampedAlpha = PresenterLogic.clampedOpacity(opacity)
        let color: NSColor
        switch tone {
        case .midnight: color = NSColor(srgbRed: 0.04, green: 0.07, blue: 0.14, alpha: clampedAlpha)
        case .obsidian: color = NSColor(srgbRed: 0.02, green: 0.02, blue: 0.03, alpha: clampedAlpha)
        case .warm: color = NSColor(srgbRed: 0.12, green: 0.09, blue: 0.05, alpha: clampedAlpha)
        }

        let screenItems = Self.currentScreenInfos()
        let plan = PresenterLogic.dimPanelPlan(
            screens: screenItems.map(\.info),
            existingDisplayIDs: Set(dimPanelsByDisplayID.keys)
        )
        let screenMap = Dictionary(uniqueKeysWithValues: screenItems.map { ($0.info.displayID, $0.screen) })

        for displayID in plan.toRemove {
            if let old = dimPanelsByDisplayID.removeValue(forKey: displayID) {
                old.orderOut(nil)
                old.close()
            }
        }
        for info in plan.toCreate {
            guard let screen = screenMap[info.displayID] else { continue }
            let panel = NSPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = color
            panel.ignoresMouseEvents = true
            panel.hasShadow = false
            panel.level = .normal
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            dimPanelsByDisplayID[info.displayID] = panel
        }
        for info in plan.toUpdate {
            guard let screen = screenMap[info.displayID],
                  let panel = dimPanelsByDisplayID[info.displayID] else { continue }
            if panel.frame != screen.frame {
                panel.setFrame(screen.frame, display: false)
            }
            panel.backgroundColor = color
        }

        // The dim panels are layer-0 windows of Modiv itself; they must never be picked as the active window.
        let targetWin = PresenterLogic.targetWindowNumber(
            frontmostPID: system.frontmostAppPID(),
            windows: system.onScreenWindows(),
            excluding: Set(dimPanelsByDisplayID.values.map(\.windowNumber))
        )
        for panel in dimPanelsByDisplayID.values {
            if let targetWin {
                panel.order(.below, relativeTo: targetWin)
            } else {
                panel.orderBack(nil)
            }
        }
    }

    @MainActor
    private func closeDimPanelsOnMain() {
        for panel in dimPanelsByDisplayID.values {
            panel.orderOut(nil)
            panel.close()
        }
        dimPanelsByDisplayID.removeAll()
    }

    @MainActor
    private func closeAllPanelsOnMain() {
        keycastHideWorkItem?.cancel()
        keycastHideWorkItem = nil
        keycastPanel?.orderOut(nil)
        keycastPanel?.contentView = nil
        keycastPanel?.close()
        keycastPanel = nil
        closeAnnotationOverlayOnMain()
        closeSpotlightPanelOnMain()
        closeDimPanelsOnMain()
    }
}
