import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

// MARK: - Two-Button Chording Models (SteerMouse-style, Zero Blocking)

public enum MXChordButton: String, Codable, CaseIterable, Sendable, Identifiable {
    case left
    case right
    case middle
    case back
    case forward

    public var id: String { rawValue }

    /// CoreGraphics button number (`mouseEventButtonNumber`).
    public var cgButtonNumber: Int64 {
        switch self {
        case .left: return 0
        case .right: return 1
        case .middle: return 2
        case .back: return 3
        case .forward: return 4
        }
    }

    public static func from(cgButtonNumber: Int64) -> MXChordButton? {
        switch cgButtonNumber {
        case 0: return .left
        case 1: return .right
        case 2: return .middle
        case 3: return .back
        case 4: return .forward
        default: return nil
        }
    }

    public var cgEventDownType: CGEventType {
        switch self {
        case .left: return .leftMouseDown
        case .right: return .rightMouseDown
        case .middle, .back, .forward: return .otherMouseDown
        }
    }

    public var cgEventUpType: CGEventType {
        switch self {
        case .left: return .leftMouseUp
        case .right: return .rightMouseUp
        case .middle, .back, .forward: return .otherMouseUp
        }
    }

    public var cgMouseButton: CGMouseButton {
        switch self {
        case .left: return .left
        case .right: return .right
        case .middle, .back, .forward: return .center
        }
    }

    public var localizationKey: String {
        switch self {
        case .left: return "mxmouse.chord.btn.left"
        case .right: return "mxmouse.chord.btn.right"
        case .middle: return "mxmouse.chord.btn.middle"
        case .back: return "mxmouse.chord.btn.back"
        case .forward: return "mxmouse.chord.btn.forward"
        }
    }
}

public struct MXChordBinding: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var primary: MXChordButton
    public var secondary: MXChordButton
    public var action: MXButtonAction
    public var enabled: Bool

    public init(
        id: String,
        primary: MXChordButton,
        secondary: MXChordButton,
        action: MXButtonAction,
        enabled: Bool = true
    ) {
        self.id = id
        self.primary = primary
        self.secondary = secondary
        self.action = action
        self.enabled = enabled
    }

    /// Order-independent match for two distinct buttons.
    public func matches(_ a: MXChordButton, _ b: MXChordButton) -> Bool {
        guard enabled, a != b else { return false }
        return (primary == a && secondary == b) || (primary == b && secondary == a)
    }

    /// Returns true if this button participates in this enabled binding.
    public func involves(_ button: MXChordButton) -> Bool {
        enabled && (primary == button || secondary == button)
    }

    public static let builtInDefaults: [MXChordBinding] = [
        MXChordBinding(
            id: "back_forward_mission",
            primary: .back,
            secondary: .forward,
            action: .missionControl,
            enabled: true
        ),
        MXChordBinding(
            id: "left_right_middle_close",
            primary: .left,
            secondary: .right,
            action: .appExpose,
            enabled: false
        ),
        MXChordBinding(
            id: "middle_back_prev_tab",
            primary: .middle,
            secondary: .back,
            action: .tabPrevious,
            enabled: true
        ),
        MXChordBinding(
            id: "middle_forward_next_tab",
            primary: .middle,
            secondary: .forward,
            action: .tabNext,
            enabled: true
        )
    ]
}

// MARK: - Pure Non-Blocking Chording State Machine

public enum MXChordDecision: Sendable, Equatable {
    /// Pass the event straight through to the OS without modification.
    case passThrough
    /// Hold the first button down while waiting (up to `windowSeconds`) for a second button.
    case deferFirstButton(button: MXChordButton, token: UInt64, deadline: TimeInterval)
    /// Swallow the current event (part of an active chord or its release).
    case consume
    /// Trigger the matched chord action and swallow both button down events.
    case fireChord(bindingID: String, action: MXButtonAction, first: MXChordButton, second: MXChordButton)
    /// First button was released before a chord formed; replay a normal click (down + up).
    case replayNormalClick(button: MXChordButton, downLocation: CGPoint)
    /// Time window expired with first button still held; replay the deferred button down.
    case flushDeferredDown(button: MXChordButton, downLocation: CGPoint)
    /// Second button does not form any chord with the first; replay first down and let second pass.
    case flushDeferredDownAndPassSecond(first: MXChordButton, firstDownLocation: CGPoint)
}

public struct MXChordStateMachine: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case idle
        case pendingFirst(button: MXChordButton, downAt: TimeInterval, downLocation: CGPoint, token: UInt64)
        case passthroughHeld(button: MXChordButton)
        case chordActive(first: MXChordButton, second: MXChordButton, firstReleased: Bool, secondReleased: Bool)
    }

    public private(set) var phase: Phase = .idle
    private var nextToken: UInt64 = 1

    public init() {}

    public mutating func reset() {
        phase = .idle
    }

    /// Processes a mouse button down event using caller-supplied monotonic timestamp (`systemUptime`).
    /// Guaranteed O(bindings.count), zero sleep, zero I/O, safe inside `CGEventTap`.
    public mutating func handleButtonDown(
        _ button: MXChordButton,
        location: CGPoint = .zero,
        at now: TimeInterval,
        enabled: Bool,
        windowMs: Int,
        bindings: [MXChordBinding]
    ) -> MXChordDecision {
        guard enabled else {
            if phase != .idle { phase = .idle }
            return .passThrough
        }
        let windowSeconds = Self.clampedWindowSeconds(windowMs)

        switch phase {
        case .idle:
            // Only defer buttons that participate in at least one enabled binding.
            guard bindings.contains(where: { $0.involves(button) }) else {
                return .passThrough
            }
            let token = nextToken
            nextToken &+= 1
            phase = .pendingFirst(button: button, downAt: now, downLocation: location, token: token)
            return .deferFirstButton(button: button, token: token, deadline: now + windowSeconds)

        case let .pendingFirst(first, downAt, downLocation, _):
            // Ignore duplicate down of the same button.
            if button == first {
                return .consume
            }
            let elapsed = now - downAt
            if elapsed >= 0 && elapsed <= windowSeconds,
               let binding = bindings.first(where: { $0.matches(first, button) }) {
                phase = .chordActive(first: first, second: button, firstReleased: false, secondReleased: false)
                return .fireChord(
                    bindingID: binding.id,
                    action: binding.action,
                    first: first,
                    second: button
                )
            }
            // No matching chord or window elapsed: replay first button down and pass second through.
            phase = .passthroughHeld(button: first)
            return .flushDeferredDownAndPassSecond(first: first, firstDownLocation: downLocation)

        case let .passthroughHeld(held):
            if button == held {
                return .passThrough
            }
            return .passThrough

        case let .chordActive(first, second, _, _):
            if button == first || button == second {
                return .consume
            }
            return .passThrough
        }
    }

    /// Processes a mouse button up event.
    public mutating func handleButtonUp(
        _ button: MXChordButton,
        enabled: Bool
    ) -> MXChordDecision {
        guard enabled else {
            if phase != .idle { phase = .idle }
            return .passThrough
        }

        switch phase {
        case .idle:
            return .passThrough

        case let .pendingFirst(first, _, downLocation, _):
            guard button == first else {
                return .passThrough
            }
            phase = .idle
            return .replayNormalClick(button: first, downLocation: downLocation)

        case let .passthroughHeld(held):
            if button == held {
                phase = .idle
            }
            return .passThrough

        case let .chordActive(first, second, firstReleased, secondReleased):
            if button == first {
                let updatedFirst = true
                if updatedFirst && secondReleased {
                    phase = .idle
                } else {
                    phase = .chordActive(
                        first: first,
                        second: second,
                        firstReleased: updatedFirst,
                        secondReleased: secondReleased
                    )
                }
                return .consume
            }
            if button == second {
                let updatedSecond = true
                if firstReleased && updatedSecond {
                    phase = .idle
                } else {
                    phase = .chordActive(
                        first: first,
                        second: second,
                        firstReleased: firstReleased,
                        secondReleased: updatedSecond
                    )
                }
                return .consume
            }
            return .passThrough
        }
    }

    /// Non-blocking timer callback check: if the pending first button exceeded `windowMs`,
    /// emit `.flushDeferredDown` so the OS receives the normal button down without losing input.
    public mutating func checkTimeout(
        token: UInt64,
        at now: TimeInterval,
        windowMs: Int
    ) -> MXChordDecision? {
        guard case let .pendingFirst(first, downAt, downLocation, activeToken) = phase,
              activeToken == token else {
            return nil
        }
        let windowSeconds = Self.clampedWindowSeconds(windowMs)
        guard (now - downAt) >= windowSeconds else { return nil }
        phase = .passthroughHeld(button: first)
        return .flushDeferredDown(button: first, downLocation: downLocation)
    }

    public static func clampedWindowMs(_ windowMs: Int) -> Int {
        max(50, min(500, windowMs))
    }

    public static func clampedWindowSeconds(_ windowMs: Int) -> TimeInterval {
        TimeInterval(clampedWindowMs(windowMs)) / 1000.0
    }
}

// MARK: - Cursor Snapping Policy (Default OFF, Strictly NO Auto-Click)

public struct MXCursorSnapCandidate: Sendable, Equatable {
    public let pid: pid_t
    public let windowTitle: String
    public let isDialogOrSheet: Bool
    /// Quartz global screen coordinates (top-left origin, matches AXPosition & CGWarpMouseCursorPosition).
    public let buttonFrameQuartz: CGRect
    public let screenBoundsQuartz: CGRect?

    public init(
        pid: pid_t,
        windowTitle: String = "",
        isDialogOrSheet: Bool,
        buttonFrameQuartz: CGRect,
        screenBoundsQuartz: CGRect? = nil
    ) {
        self.pid = pid
        self.windowTitle = windowTitle
        self.isDialogOrSheet = isDialogOrSheet
        self.buttonFrameQuartz = buttonFrameQuartz
        self.screenBoundsQuartz = screenBoundsQuartz
    }
}

public enum MXCursorSnapDecision: Sendable, Equatable {
    case snap(targetQuartz: CGPoint, signature: String)
    case skip(reason: SkipReason)

    public enum SkipReason: String, Sendable, Equatable {
        case disabled
        case notDialogOrSheet
        case invalidFrame
        case outOfBounds
        case alreadyInsideButton
        case cooldownActive
    }
}

public struct MXCursorSnapPolicy: Sendable, Equatable {
    public private(set) var lastSignature: String?
    public private(set) var lastSnapTime: TimeInterval = 0

    public init() {}

    public mutating func reset() {
        lastSignature = nil
        lastSnapTime = 0
    }

    /// Evaluates whether the cursor should move to the default button's center.
    /// NEVER triggers any click action.
    public mutating func evaluate(
        candidate: MXCursorSnapCandidate,
        currentCursorQuartz: CGPoint,
        enabled: Bool,
        cooldownMs: Int,
        ignoreInsideTolerancePx: Double = 8.0,
        at now: TimeInterval
    ) -> MXCursorSnapDecision {
        guard enabled else {
            return .skip(reason: .disabled)
        }
        guard candidate.isDialogOrSheet else {
            return .skip(reason: .notDialogOrSheet)
        }

        let frame = candidate.buttonFrameQuartz
        guard frame.origin.x.isFinite,
              frame.origin.y.isFinite,
              frame.size.width.isFinite,
              frame.size.height.isFinite,
              frame.size.width >= 8,
              frame.size.height >= 8 else {
            return .skip(reason: .invalidFrame)
        }

        let target = CGPoint(x: frame.midX, y: frame.midY)
        guard target.x.isFinite, target.y.isFinite else {
            return .skip(reason: .invalidFrame)
        }

        if let bounds = candidate.screenBoundsQuartz,
           bounds.width > 0, bounds.height > 0,
           !bounds.contains(target) {
            return .skip(reason: .outOfBounds)
        }

        let tol = max(0, ignoreInsideTolerancePx)
        let padded = frame.insetBy(dx: -tol, dy: -tol)
        if padded.contains(currentCursorQuartz) {
            return .skip(reason: .alreadyInsideButton)
        }

        let signature = "\(candidate.pid)|\(Int(frame.minX.rounded()))|\(Int(frame.minY.rounded()))|\(Int(frame.width.rounded()))|\(Int(frame.height.rounded()))|\(candidate.windowTitle)"
        let cooldownSec = TimeInterval(max(100, min(3000, cooldownMs))) / 1000.0
        if lastSignature == signature && (now - lastSnapTime) < cooldownSec {
            return .skip(reason: .cooldownActive)
        }

        lastSignature = signature
        lastSnapTime = now
        return .snap(targetQuartz: target, signature: signature)
    }
}

// MARK: - Persisted Settings for Chording & Cursor Snapping

public struct MXMouseChordingSettings: Codable, Sendable, Equatable {
    public var chordingEnabled: Bool
    public var chordWindowMs: Int
    public var chordBindings: [MXChordBinding]
    /// Default is strictly OFF (false). Cursor snapping NEVER auto-clicks.
    public var cursorSnappingEnabled: Bool
    public var cursorSnapCooldownMs: Int
    public var cursorSnapIgnoreInsideTolerancePx: Double

    public init(
        chordingEnabled: Bool = false,
        chordWindowMs: Int = 150,
        chordBindings: [MXChordBinding] = MXChordBinding.builtInDefaults,
        cursorSnappingEnabled: Bool = false,
        cursorSnapCooldownMs: Int = 400,
        cursorSnapIgnoreInsideTolerancePx: Double = 8.0
    ) {
        self.chordingEnabled = chordingEnabled
        self.chordWindowMs = MXChordStateMachine.clampedWindowMs(chordWindowMs)
        self.chordBindings = chordBindings
        self.cursorSnappingEnabled = cursorSnappingEnabled
        self.cursorSnapCooldownMs = max(100, min(3000, cursorSnapCooldownMs))
        self.cursorSnapIgnoreInsideTolerancePx = max(0, min(48, cursorSnapIgnoreInsideTolerancePx))
    }

    private enum CodingKeys: String, CodingKey {
        case chordingEnabled
        case chordWindowMs
        case chordBindings
        case cursorSnappingEnabled
        case cursorSnapCooldownMs
        case cursorSnapIgnoreInsideTolerancePx
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MXMouseChordingSettings()
        self.chordingEnabled = try c.decodeIfPresent(Bool.self, forKey: .chordingEnabled) ?? d.chordingEnabled
        let rawWindow = try c.decodeIfPresent(Int.self, forKey: .chordWindowMs) ?? d.chordWindowMs
        self.chordWindowMs = MXChordStateMachine.clampedWindowMs(rawWindow)
        self.chordBindings = try c.decodeIfPresent([MXChordBinding].self, forKey: .chordBindings) ?? d.chordBindings
        self.cursorSnappingEnabled = try c.decodeIfPresent(Bool.self, forKey: .cursorSnappingEnabled) ?? d.cursorSnappingEnabled
        let rawCooldown = try c.decodeIfPresent(Int.self, forKey: .cursorSnapCooldownMs) ?? d.cursorSnapCooldownMs
        self.cursorSnapCooldownMs = max(100, min(3000, rawCooldown))
        let rawTol = try c.decodeIfPresent(Double.self, forKey: .cursorSnapIgnoreInsideTolerancePx) ?? d.cursorSnapIgnoreInsideTolerancePx
        self.cursorSnapIgnoreInsideTolerancePx = max(0, min(48, rawTol))
    }
}

// MARK: - Live Non-Blocking Chording Controller (Shared GlobalEventTapHub)

public final class MXChordingController: @unchecked Sendable {
    public static let shared = MXChordingController()
    public static let ownerID = "modiv.mxmouse.chording"
    private static let syntheticTag: Int64 = 0x4D58_4348 // "MXCH"
    private static let defaultsKey = "modiv.mxmouse.chording_snap_settings.v1"

    private let lock = NSLock()
    private var settings = MXMouseChordingSettings()
    private var stateMachine = MXChordStateMachine()
    private var eventTapToken: GlobalEventTapHub.SubscriptionToken?
    private let workQueue = DispatchQueue(label: "app.ezbuilder.modiv.mxmouse.chording", qos: .userInteractive)

    public var onChordActionFired: (@Sendable (MXButtonAction, String) -> Void)?

    public init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode(MXMouseChordingSettings.self, from: data) {
            self.settings = decoded
        }
    }

    public func currentSettings() -> MXMouseChordingSettings {
        lock.lock()
        defer { lock.unlock() }
        return settings
    }

    public func updateSettings(_ mutate: (inout MXMouseChordingSettings) -> Void) {
        lock.lock()
        mutate(&settings)
        settings.chordWindowMs = MXChordStateMachine.clampedWindowMs(settings.chordWindowMs)
        settings.cursorSnapCooldownMs = max(100, min(3000, settings.cursorSnapCooldownMs))
        let updated = settings
        if !updated.chordingEnabled {
            stateMachine.reset()
        }
        lock.unlock()

        if let data = try? JSONEncoder().encode(updated) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
        reconcileEventTap(enabled: updated.chordingEnabled)
        MXCursorSnapper.shared.applySettings(updated)
    }

    public func start() {
        let cfg = currentSettings()
        reconcileEventTap(enabled: cfg.chordingEnabled)
        MXCursorSnapper.shared.applySettings(cfg)
    }

    public func stop() {
        lock.lock()
        stateMachine.reset()
        let token = eventTapToken
        eventTapToken = nil
        lock.unlock()
        if let token {
            GlobalEventTapHub.shared.unregister(token: token)
        }
        MXCursorSnapper.shared.stop()
    }

    private func reconcileEventTap(enabled: Bool) {
        lock.lock()
        let existing = eventTapToken
        if !enabled {
            eventTapToken = nil
            stateMachine.reset()
            lock.unlock()
            if let existing {
                GlobalEventTapHub.shared.unregister(token: existing)
            }
            return
        }
        if existing != nil {
            lock.unlock()
            return
        }
        lock.unlock()

        let mask = GlobalEventTapHub.mask(for: [
            .leftMouseDown, .leftMouseUp,
            .rightMouseDown, .rightMouseUp,
            .otherMouseDown, .otherMouseUp
        ])
        let token = GlobalEventTapHub.shared.register(
            owner: Self.ownerID,
            eventsOfInterest: mask,
            priority: 100
        ) { [weak self] type, event in
            guard let self else { return Unmanaged.passUnretained(event) }
            return self.handleCGEvent(type: type, event: event)
        }
        lock.lock()
        if settings.chordingEnabled && eventTapToken == nil {
            eventTapToken = token
            lock.unlock()
        } else {
            lock.unlock()
            GlobalEventTapHub.shared.unregister(token: token)
        }
    }

    /// Non-blocking CGEventTap callback: zero sleep, zero synchronous I/O.
    private func handleCGEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticTag {
            return Unmanaged.passUnretained(event)
        }
        let buttonNumber = event.getIntegerValueField(.mouseEventButtonNumber)
        let mappedButton: MXChordButton?
        let isDown: Bool
        switch type {
        case .leftMouseDown:
            mappedButton = .left
            isDown = true
        case .leftMouseUp:
            mappedButton = .left
            isDown = false
        case .rightMouseDown:
            mappedButton = .right
            isDown = true
        case .rightMouseUp:
            mappedButton = .right
            isDown = false
        case .otherMouseDown:
            mappedButton = MXChordButton.from(cgButtonNumber: buttonNumber)
            isDown = true
        case .otherMouseUp:
            mappedButton = MXChordButton.from(cgButtonNumber: buttonNumber)
            isDown = false
        default:
            return Unmanaged.passUnretained(event)
        }
        guard let button = mappedButton else {
            return Unmanaged.passUnretained(event)
        }

        let now = ProcessInfo.processInfo.systemUptime
        let location = event.location

        lock.lock()
        let cfg = settings
        let chordCallback = onChordActionFired
        let decision: MXChordDecision
        if isDown {
            decision = stateMachine.handleButtonDown(
                button,
                location: location,
                at: now,
                enabled: cfg.chordingEnabled,
                windowMs: cfg.chordWindowMs,
                bindings: cfg.chordBindings
            )
        } else {
            decision = stateMachine.handleButtonUp(button, enabled: cfg.chordingEnabled)
        }
        lock.unlock()

        switch decision {
        case .passThrough:
            return Unmanaged.passUnretained(event)

        case let .deferFirstButton(_, token, _):
            let delayMs = MXChordStateMachine.clampedWindowMs(cfg.chordWindowMs)
            workQueue.asyncAfter(deadline: .now() + .milliseconds(delayMs)) { [weak self] in
                self?.handleTimeout(token: token)
            }
            return nil

        case .consume:
            return nil

        case let .fireChord(bindingID, action, _, _):
            workQueue.async {
                MXPointerScrollEngine.shared.executeAction(action)
                chordCallback?(action, bindingID)
            }
            return nil

        case let .replayNormalClick(btn, downLocation):
            workQueue.async {
                Self.postSyntheticMouseEvent(button: btn, isDown: true, location: downLocation)
                Self.postSyntheticMouseEvent(button: btn, isDown: false, location: downLocation)
            }
            return nil

        case let .flushDeferredDown(btn, downLocation):
            workQueue.async {
                Self.postSyntheticMouseEvent(button: btn, isDown: true, location: downLocation)
            }
            return nil

        case let .flushDeferredDownAndPassSecond(first, firstDownLocation):
            workQueue.async {
                Self.postSyntheticMouseEvent(button: first, isDown: true, location: firstDownLocation)
            }
            return Unmanaged.passUnretained(event)
        }
    }

    private func handleTimeout(token: UInt64) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let windowMs = settings.chordWindowMs
        let decision = stateMachine.checkTimeout(token: token, at: now, windowMs: windowMs)
        lock.unlock()

        if case let .flushDeferredDown(button, location) = decision {
            Self.postSyntheticMouseEvent(button: button, isDown: true, location: location)
        }
    }

    private static func postSyntheticMouseEvent(button: MXChordButton, isDown: Bool, location: CGPoint) {
        let type = isDown ? button.cgEventDownType : button.cgEventUpType
        guard let ev = CGEvent(
            mouseEventSource: nil,
            mouseType: type,
            mouseCursorPosition: location,
            mouseButton: button.cgMouseButton
        ) else { return }
        ev.setIntegerValueField(.mouseEventButtonNumber, value: button.cgButtonNumber)
        ev.setIntegerValueField(.eventSourceUserData, value: Self.syntheticTag)
        ev.post(tap: .cghidEventTap)
    }
}

// MARK: - Live Non-Blocking Cursor Snapper (Default OFF, Strictly NO Auto-Click)

public final class MXCursorSnapper: @unchecked Sendable {
    public static let shared = MXCursorSnapper()
    private static let axMessagingTimeout: Float = 0.15

    private let lock = NSLock()
    private var enabled: Bool = false
    private var cooldownMs: Int = 400
    private var ignoreInsideTolerancePx: Double = 8.0
    private var policy = MXCursorSnapPolicy()
    private var workspaceObserver: NSObjectProtocol?
    private let snapQueue = DispatchQueue(label: "app.ezbuilder.modiv.mxmouse.cursorsnap", qos: .utility)

    public init() {}

    public func applySettings(_ settings: MXMouseChordingSettings) {
        lock.lock()
        let wasEnabled = enabled
        enabled = settings.cursorSnappingEnabled
        cooldownMs = settings.cursorSnapCooldownMs
        ignoreInsideTolerancePx = settings.cursorSnapIgnoreInsideTolerancePx
        if !enabled {
            policy.reset()
        }
        lock.unlock()

        if enabled && !wasEnabled {
            startObserver()
        } else if !enabled && wasEnabled {
            stop()
        }
    }

    public func stop() {
        lock.lock()
        enabled = false
        policy.reset()
        let obs = workspaceObserver
        workspaceObserver = nil
        lock.unlock()
        if let obs {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    private func startObserver() {
        lock.lock()
        if workspaceObserver != nil {
            lock.unlock()
            return
        }
        let obs = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            self?.scheduleSnapCheck(forPID: app.processIdentifier)
        }
        workspaceObserver = obs
        lock.unlock()
    }

    /// Schedules an asynchronous Accessibility API lookup off both the main thread and CGEventTap.
    /// Moves the cursor to the dialog's default button center ONLY; never posts any click event.
    public func scheduleSnapCheck(forPID pid: pid_t) {
        guard pid > 0 else { return }
        lock.lock()
        let isEnabled = enabled
        lock.unlock()
        guard isEnabled else { return }

        snapQueue.async { [weak self] in
            self?.performSnapCheck(forPID: pid)
        }
    }

    private func performSnapCheck(forPID pid: pid_t) {
        guard AXIsProcessTrusted() else { return }

        lock.lock()
        let isEnabled = enabled
        let cd = cooldownMs
        let tol = ignoreInsideTolerancePx
        lock.unlock()
        guard isEnabled else { return }

        guard let candidate = Self.findDefaultButtonCandidate(forPID: pid) else { return }
        let cursor = CGEvent(source: nil)?.location ?? .zero
        let now = ProcessInfo.processInfo.systemUptime

        lock.lock()
        let decision = policy.evaluate(
            candidate: candidate,
            currentCursorQuartz: cursor,
            enabled: enabled,
            cooldownMs: cd,
            ignoreInsideTolerancePx: tol,
            at: now
        )
        lock.unlock()

        if case let .snap(targetQuartz, _) = decision {
            // Move cursor ONLY — strictly NO auto-click.
            CGWarpMouseCursorPosition(targetQuartz)
        }
    }

    private static func safeCastAXElement(_ ref: CFTypeRef?) -> AXUIElement? {
        guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(ref, to: AXUIElement.self)
    }

    private static func findDefaultButtonCandidate(forPID pid: pid_t) -> MXCursorSnapCandidate? {
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, axMessagingTimeout)

        var winObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &winObj) == .success,
              let winEl = safeCastAXElement(winObj) else {
            return nil
        }
        AXUIElementSetMessagingTimeout(winEl, axMessagingTimeout)

        // Prefer active sheet on the focused window if one is open.
        var targetContainer: AXUIElement = winEl
        var isSheet = false
        var sheetsObj: CFTypeRef?
        if AXUIElementCopyAttributeValue(winEl, "AXSheets" as CFString, &sheetsObj) == .success,
           let arr = sheetsObj as? [AnyObject] {
            for item in arr {
                if let firstSheet = safeCastAXElement(item) {
                    AXUIElementSetMessagingTimeout(firstSheet, axMessagingTimeout)
                    targetContainer = firstSheet
                    isSheet = true
                    break
                }
            }
        }

        var subroleObj: CFTypeRef?
        let subrole: String
        if AXUIElementCopyAttributeValue(targetContainer, kAXSubroleAttribute as CFString, &subroleObj) == .success,
           let s = subroleObj as? String {
            subrole = s
        } else {
            subrole = ""
        }
        let isDialog = isSheet || subrole == (kAXDialogSubrole as String) || subrole == (kAXSystemDialogSubrole as String)
        guard isDialog else { return nil }

        var defaultBtnObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(targetContainer, kAXDefaultButtonAttribute as CFString, &defaultBtnObj) == .success,
              let defaultBtn = safeCastAXElement(defaultBtnObj) else {
            return nil
        }
        AXUIElementSetMessagingTimeout(defaultBtn, axMessagingTimeout)

        guard let frame = readQuartzFrame(of: defaultBtn) else { return nil }

        var titleObj: CFTypeRef?
        let title: String
        if AXUIElementCopyAttributeValue(targetContainer, kAXTitleAttribute as CFString, &titleObj) == .success,
           let t = titleObj as? String {
            title = t
        } else {
            title = ""
        }

        return MXCursorSnapCandidate(
            pid: pid,
            windowTitle: title,
            isDialogOrSheet: true,
            buttonFrameQuartz: frame,
            screenBoundsQuartz: combinedScreenBoundsQuartz()
        )
    }

    private static func readQuartzFrame(of element: AXUIElement) -> CGRect? {
        var posObj: CFTypeRef?
        var sizeObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posObj) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeObj) == .success,
              let posVal = posObj, CFGetTypeID(posVal) == AXValueGetTypeID(),
              let sizeVal = sizeObj, CFGetTypeID(sizeVal) == AXValueGetTypeID() else {
            return nil
        }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(posVal, to: AXValue.self), .cgPoint, &pt),
              AXValueGetValue(unsafeBitCast(sizeVal, to: AXValue.self), .cgSize, &sz) else {
            return nil
        }
        return CGRect(origin: pt, size: sz)
    }

    private static func combinedScreenBoundsQuartz() -> CGRect? {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return nil
        }
        var displays = Array<CGDirectDisplayID>(repeating: 0, count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displays, &displayCount) == .success else {
            return nil
        }
        var unionRect = CGRect.null
        for id in displays.prefix(Int(displayCount)) {
            unionRect = unionRect.union(CGDisplayBounds(id))
        }
        return unionRect.isNull ? nil : unionRect
    }
}
