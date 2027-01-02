import CoreGraphics
import Foundation

// MARK: - 5-State Notch Box State Machine

/// Five-state lifecycle for the unified Modiv Notch Box.
public enum NotchBoxPhase: String, Codable, Sendable, CaseIterable {
    case idlePill
    case hoverPeek
    case dragReceive
    case compactHUD
    case expanded
}

/// Active tab inside the expanded Notch Box.
public enum NotchBoxTab: String, Codable, Sendable, CaseIterable {
    case shelf
    case media
    case iceBar
}

/// Timing, hysteresis, and animation specification from the N385 design spec.
public struct NotchBoxTimingConfig: Codable, Sendable, Equatable {
    /// Hover dwell delay before entering HoverPeek (recommended 180-220ms).
    public var hoverEnterDelay: TimeInterval
    /// Drag entry delay before entering DragReceive (0-60ms immediate response).
    public var dragEnterDelay: TimeInterval
    /// Exit hysteresis from HoverPeek back to IdlePill (150ms).
    public var peekExitHysteresis: TimeInterval
    /// Exit hysteresis from Expanded back to IdlePill when unpinned (350ms).
    public var expandedExitHysteresis: TimeInterval
    /// Auto-dismiss duration for CompactHUD (1.8s).
    public var hudAutoDismissDelay: TimeInterval
    /// Guard band below the notch bottom edge to avoid accidental menu/tab-bar triggers (y <= notchBottom + 2pt).
    public var hoverBottomGuardPt: CGFloat
    /// Spring animation response (0.38s).
    public var springResponse: Double
    /// Spring damping fraction (0.80).
    public var springDamping: Double
    /// Fade fallback duration when macOS Reduce Motion is enabled (120ms).
    public var reduceMotionFadeDuration: Double

    public static let `default` = NotchBoxTimingConfig(
        hoverEnterDelay: 0.20,
        dragEnterDelay: 0.03,
        peekExitHysteresis: 0.15,
        expandedExitHysteresis: 0.35,
        hudAutoDismissDelay: 1.80,
        hoverBottomGuardPt: 2.0,
        springResponse: 0.38,
        springDamping: 0.80,
        reduceMotionFadeDuration: 0.12
    )

    public init(
        hoverEnterDelay: TimeInterval = 0.20,
        dragEnterDelay: TimeInterval = 0.03,
        peekExitHysteresis: TimeInterval = 0.15,
        expandedExitHysteresis: TimeInterval = 0.35,
        hudAutoDismissDelay: TimeInterval = 1.80,
        hoverBottomGuardPt: CGFloat = 2.0,
        springResponse: Double = 0.38,
        springDamping: Double = 0.80,
        reduceMotionFadeDuration: Double = 0.12
    ) {
        self.hoverEnterDelay = max(0.06, min(0.40, hoverEnterDelay))
        self.dragEnterDelay = max(0.0, min(0.06, dragEnterDelay))
        self.peekExitHysteresis = max(0.05, min(0.50, peekExitHysteresis))
        self.expandedExitHysteresis = max(0.10, min(1.0, expandedExitHysteresis))
        self.hudAutoDismissDelay = max(0.5, min(5.0, hudAutoDismissDelay))
        self.hoverBottomGuardPt = max(0.0, min(8.0, hoverBottomGuardPt))
        self.springResponse = springResponse
        self.springDamping = springDamping
        self.reduceMotionFadeDuration = reduceMotionFadeDuration
    }
}

/// Timer directive emitted by the state machine so UI/controller layers stay deterministic.
public enum NotchBoxTimerDirective: Sendable, Equatable {
    case none
    case cancelAll
    case scheduleHoverDwell(delay: TimeInterval)
    case scheduleDragDwell(delay: TimeInterval)
    case scheduleExitHysteresis(delay: TimeInterval)
    case scheduleHUDAutoDismiss(delay: TimeInterval)
}

/// Result of a 3-step Escape key press.
public enum NotchBoxEscapeStep: Sendable, Equatable {
    case none
    case clearSearch
    case clearFocusOrDeck
    case collapseToIdle
}

/// Inputs accepted by `NotchBoxStateMachine`.
public enum NotchBoxInput: Sendable, Equatable {
    /// Pointer entered the top notch/island band. `depthFromTop` is distance in pt from screen.maxY downward.
    case pointerEnteredTopBand(depthFromTop: CGFloat, notchHeight: CGFloat, isDragging: Bool, timestamp: TimeInterval)
    /// Pointer left the notch/panel hit zone.
    case pointerLeftHitZone(isDragging: Bool, hasActiveMenuPopup: Bool, timestamp: TimeInterval)
    /// Scheduled hover dwell timer fired.
    case hoverDwellElapsed(timestamp: TimeInterval)
    /// Scheduled drag entry dwell timer fired.
    case dragDwellElapsed(timestamp: TimeInterval)
    /// Scheduled exit hysteresis timer fired.
    case exitHysteresisElapsed(timestamp: TimeInterval)
    /// User clicked the pill/peek or swiped down.
    case openExpanded(tab: NotchBoxTab?)
    /// User dropped items onto DragReceive.
    case dropCompleted
    /// Drag was cancelled before dropping.
    case dragCancelled
    /// System HUD notification received (volume, brightness, DDC, keep awake, focus timer, etc.).
    case hudTriggered(NotchHUDNotification, timestamp: TimeInterval)
    /// Scheduled HUD auto-dismiss timer fired.
    case hudAutoDismissElapsed(timestamp: TimeInterval)
    /// User clicked outside or swiped up to collapse.
    case dismissRequested
    /// User pressed Escape (3-step contract).
    case escapePressed(searchHasText: Bool, hasFocusOrDeckExpanded: Bool)
    /// Switch active tab while expanded.
    case switchTab(NotchBoxTab)
    /// Toggle pin lock on expanded panel.
    case setPinned(Bool)
    /// Fullscreen state changed on the active screen.
    case fullscreenChanged(isFullscreen: Bool, allowInFullscreen: Bool)
}

/// Output snapshot returned after applying an input.
public struct NotchBoxTransitionResult: Sendable, Equatable {
    public let phase: NotchBoxPhase
    public let previousPhase: NotchBoxPhase
    public let activeTab: NotchBoxTab
    public let activeHUD: NotchHUDNotification?
    public let isPinned: Bool
    public let ignoresMouseEvents: Bool
    public let timerDirective: NotchBoxTimerDirective
    public let escapeStep: NotchBoxEscapeStep
    public let didChangePhase: Bool
    public let rejectedByBottomGuard: Bool

    public init(
        phase: NotchBoxPhase,
        previousPhase: NotchBoxPhase,
        activeTab: NotchBoxTab,
        activeHUD: NotchHUDNotification?,
        isPinned: Bool,
        ignoresMouseEvents: Bool,
        timerDirective: NotchBoxTimerDirective,
        escapeStep: NotchBoxEscapeStep = .none,
        rejectedByBottomGuard: Bool = false
    ) {
        self.phase = phase
        self.previousPhase = previousPhase
        self.activeTab = activeTab
        self.activeHUD = activeHUD
        self.isPinned = isPinned
        self.ignoresMouseEvents = ignoresMouseEvents
        self.timerDirective = timerDirective
        self.escapeStep = escapeStep
        self.didChangePhase = (phase != previousPhase)
        self.rejectedByBottomGuard = rejectedByBottomGuard
    }
}

/// Pure, thread-agnostic 5-state machine for the unified Modiv Notch Box.
public struct NotchBoxStateMachine: Sendable, Equatable {
    public private(set) var phase: NotchBoxPhase = .idlePill
    public private(set) var activeTab: NotchBoxTab = .shelf
    public private(set) var activeHUD: NotchHUDNotification? = nil
    public private(set) var isPinned: Bool = false
    public private(set) var isFullscreenHidden: Bool = false
    public var timing: NotchBoxTimingConfig

    private var pendingHoverEnteredAt: TimeInterval? = nil
    private var pendingDragEnteredAt: TimeInterval? = nil
    private var pendingExitStartedAt: TimeInterval? = nil
    private var hudTriggeredAt: TimeInterval? = nil

    public init(
        phase: NotchBoxPhase = .idlePill,
        activeTab: NotchBoxTab = .shelf,
        timing: NotchBoxTimingConfig = .default
    ) {
        self.phase = phase
        self.activeTab = activeTab
        self.timing = timing
    }

    /// True when the overlay should pass clicks through (`CompactHUD` contract).
    public var ignoresMouseEvents: Bool {
        phase == .compactHUD
    }

    /// Animation specification respecting macOS Reduce Motion.
    public func animationSpec(reduceMotion: Bool) -> (useSpring: Bool, response: Double, damping: Double, fadeDuration: Double) {
        if reduceMotion {
            return (false, 0, 1, timing.reduceMotionFadeDuration)
        }
        return (true, timing.springResponse, timing.springDamping, timing.reduceMotionFadeDuration)
    }

    @discardableResult
    public mutating func handle(_ input: NotchBoxInput) -> NotchBoxTransitionResult {
        let prev = phase

        switch input {
        case .pointerEnteredTopBand(let depthFromTop, let notchHeight, let isDragging, let ts):
            pendingExitStartedAt = nil
            // Bottom-edge guard: ignore accidental hover below (notchBottom + 2pt) when not dragging.
            let effectiveNotchHeight = max(24, notchHeight)
            let maxAllowedDepth = effectiveNotchHeight + timing.hoverBottomGuardPt
            if !isDragging && depthFromTop > maxAllowedDepth {
                return makeResult(previous: prev, timer: .none, rejectedByBottomGuard: true)
            }

            if isDragging {
                pendingHoverEnteredAt = nil
                if phase == .dragReceive || phase == .expanded {
                    return makeResult(previous: prev, timer: .cancelAll)
                }
                if timing.dragEnterDelay <= 0.001 {
                    phase = .dragReceive
                    activeTab = .shelf
                    activeHUD = nil
                    return makeResult(previous: prev, timer: .cancelAll)
                }
                pendingDragEnteredAt = ts
                return makeResult(previous: prev, timer: .scheduleDragDwell(delay: timing.dragEnterDelay))
            } else {
                if phase == .idlePill || phase == .compactHUD {
                    pendingHoverEnteredAt = ts
                    return makeResult(previous: prev, timer: .scheduleHoverDwell(delay: timing.hoverEnterDelay))
                }
                return makeResult(previous: prev, timer: .cancelAll)
            }

        case .hoverDwellElapsed(let ts):
            guard let enteredAt = pendingHoverEnteredAt else {
                return makeResult(previous: prev, timer: .none)
            }
            guard ts - enteredAt >= timing.hoverEnterDelay - 0.001 else {
                let remaining = max(0.005, timing.hoverEnterDelay - (ts - enteredAt))
                return makeResult(previous: prev, timer: .scheduleHoverDwell(delay: remaining))
            }
            pendingHoverEnteredAt = nil
            if phase == .idlePill || phase == .compactHUD {
                phase = .hoverPeek
                activeHUD = nil
            }
            return makeResult(previous: prev, timer: .none)

        case .dragDwellElapsed(let ts):
            guard let enteredAt = pendingDragEnteredAt else {
                return makeResult(previous: prev, timer: .none)
            }
            guard ts - enteredAt >= timing.dragEnterDelay - 0.001 else {
                let remaining = max(0.005, timing.dragEnterDelay - (ts - enteredAt))
                return makeResult(previous: prev, timer: .scheduleDragDwell(delay: remaining))
            }
            pendingDragEnteredAt = nil
            phase = .dragReceive
            activeTab = .shelf
            activeHUD = nil
            return makeResult(previous: prev, timer: .none)

        case .pointerLeftHitZone(let isDragging, let hasActiveMenuPopup, let ts):
            pendingHoverEnteredAt = nil
            pendingDragEnteredAt = nil

            if hasActiveMenuPopup {
                return makeResult(previous: prev, timer: .cancelAll)
            }
            switch phase {
            case .idlePill, .compactHUD:
                return makeResult(previous: prev, timer: .none)
            case .hoverPeek:
                if isDragging {
                    return makeResult(previous: prev, timer: .none)
                }
                pendingExitStartedAt = ts
                return makeResult(previous: prev, timer: .scheduleExitHysteresis(delay: timing.peekExitHysteresis))
            case .dragReceive:
                phase = .idlePill
                return makeResult(previous: prev, timer: .cancelAll)
            case .expanded:
                if isPinned || isDragging {
                    return makeResult(previous: prev, timer: .none)
                }
                pendingExitStartedAt = ts
                return makeResult(previous: prev, timer: .scheduleExitHysteresis(delay: timing.expandedExitHysteresis))
            }

        case .exitHysteresisElapsed(let ts):
            guard let startedAt = pendingExitStartedAt else {
                return makeResult(previous: prev, timer: .none)
            }
            let requiredDelay: TimeInterval = (phase == .expanded) ? timing.expandedExitHysteresis : timing.peekExitHysteresis
            guard ts - startedAt >= requiredDelay - 0.001 else {
                let remaining = max(0.005, requiredDelay - (ts - startedAt))
                return makeResult(previous: prev, timer: .scheduleExitHysteresis(delay: remaining))
            }
            pendingExitStartedAt = nil
            if phase == .hoverPeek || (phase == .expanded && !isPinned) {
                phase = .idlePill
                activeHUD = nil
            }
            return makeResult(previous: prev, timer: .cancelAll)

        case .openExpanded(let tab):
            pendingHoverEnteredAt = nil
            pendingDragEnteredAt = nil
            pendingExitStartedAt = nil
            if let tab { activeTab = tab }
            activeHUD = nil
            phase = .expanded
            return makeResult(previous: prev, timer: .cancelAll)

        case .dropCompleted:
            pendingDragEnteredAt = nil
            pendingExitStartedAt = nil
            activeTab = .shelf
            activeHUD = nil
            phase = .expanded
            return makeResult(previous: prev, timer: .cancelAll)

        case .dragCancelled:
            pendingDragEnteredAt = nil
            if phase == .dragReceive {
                phase = .idlePill
            }
            return makeResult(previous: prev, timer: .cancelAll)

        case .hudTriggered(let note, let ts):
            // Do not hijack an actively expanded interactive panel; keep HUD for IdlePill/HoverPeek/CompactHUD.
            if phase == .expanded || phase == .dragReceive {
                return makeResult(previous: prev, timer: .none)
            }
            pendingHoverEnteredAt = nil
            pendingExitStartedAt = nil
            activeHUD = note
            hudTriggeredAt = ts
            phase = .compactHUD
            return makeResult(previous: prev, timer: .scheduleHUDAutoDismiss(delay: timing.hudAutoDismissDelay))

        case .hudAutoDismissElapsed(let ts):
            guard phase == .compactHUD else {
                return makeResult(previous: prev, timer: .none)
            }
            if let triggered = hudTriggeredAt, ts - triggered < timing.hudAutoDismissDelay - 0.001 {
                let remaining = max(0.005, timing.hudAutoDismissDelay - (ts - triggered))
                return makeResult(previous: prev, timer: .scheduleHUDAutoDismiss(delay: remaining))
            }
            hudTriggeredAt = nil
            activeHUD = nil
            phase = .idlePill
            return makeResult(previous: prev, timer: .cancelAll)

        case .dismissRequested:
            pendingHoverEnteredAt = nil
            pendingDragEnteredAt = nil
            pendingExitStartedAt = nil
            hudTriggeredAt = nil
            activeHUD = nil
            phase = .idlePill
            return makeResult(previous: prev, timer: .cancelAll)

        case .escapePressed(let searchHasText, let hasFocusOrDeckExpanded):
            if phase == .compactHUD || phase == .hoverPeek || phase == .dragReceive {
                hudTriggeredAt = nil
                activeHUD = nil
                phase = .idlePill
                return makeResult(previous: prev, timer: .cancelAll, escapeStep: .collapseToIdle)
            }
            if phase == .expanded {
                if searchHasText {
                    return makeResult(previous: prev, timer: .none, escapeStep: .clearSearch)
                }
                if hasFocusOrDeckExpanded {
                    return makeResult(previous: prev, timer: .none, escapeStep: .clearFocusOrDeck)
                }
                phase = .idlePill
                return makeResult(previous: prev, timer: .cancelAll, escapeStep: .collapseToIdle)
            }
            return makeResult(previous: prev, timer: .none, escapeStep: .none)

        case .switchTab(let tab):
            activeTab = tab
            return makeResult(previous: prev, timer: .none)

        case .setPinned(let pinned):
            isPinned = pinned
            if pinned { pendingExitStartedAt = nil }
            return makeResult(previous: prev, timer: pinned ? .cancelAll : .none)

        case .fullscreenChanged(let isFullscreen, let allowInFullscreen):
            isFullscreenHidden = isFullscreen && !allowInFullscreen
            if isFullscreenHidden && (phase == .hoverPeek || (phase == .expanded && !isPinned)) {
                phase = .idlePill
                return makeResult(previous: prev, timer: .cancelAll)
            }
            return makeResult(previous: prev, timer: .none)
        }
    }

    private func makeResult(
        previous: NotchBoxPhase,
        timer: NotchBoxTimerDirective,
        escapeStep: NotchBoxEscapeStep = .none,
        rejectedByBottomGuard: Bool = false
    ) -> NotchBoxTransitionResult {
        NotchBoxTransitionResult(
            phase: phase,
            previousPhase: previous,
            activeTab: activeTab,
            activeHUD: activeHUD,
            isPinned: isPinned,
            ignoresMouseEvents: ignoresMouseEvents,
            timerDirective: timer,
            escapeStep: escapeStep,
            rejectedByBottomGuard: rejectedByBottomGuard
        )
    }
}
