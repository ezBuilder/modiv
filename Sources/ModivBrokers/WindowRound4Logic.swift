import CoreGraphics
import Foundation

// MARK: - 1. Pure AltTab Switcher Keyboard Navigation

public struct WindowSwitcherKeyModifiers: OptionSet, Sendable, Equatable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let option  = WindowSwitcherKeyModifiers(rawValue: 1 << 0)
    public static let shift   = WindowSwitcherKeyModifiers(rawValue: 1 << 1)
    public static let command = WindowSwitcherKeyModifiers(rawValue: 1 << 2)
    public static let control = WindowSwitcherKeyModifiers(rawValue: 1 << 3)
}

public struct WindowSwitcherKeyInput: Sendable, Equatable {
    public enum Key: Sendable, Equatable {
        case tab
        case leftArrow
        case rightArrow
        case upArrow
        case downArrow
        case returnKey
        case escape
        case optionReleased
        case character(String)
        case other
    }

    public let key: Key
    public let modifiers: WindowSwitcherKeyModifiers

    public init(key: Key, modifiers: WindowSwitcherKeyModifiers = []) {
        self.key = key
        self.modifiers = modifiers
    }
}

public enum WindowSwitcherKeyboardAction: Sendable, Equatable {
    case moveNext
    case movePrevious
    case commit
    case cancel
    case minimizeSelected
    case closeSelected
    case passthrough
}

/// Pure Swift resolver that maps keyboard input inside the AltTab switcher overlay
/// into navigation/commit/cancel actions while respecting search-field typing and IME composition.
public enum WindowSwitcherKeyboardNavigator {
    /// Converts a macOS virtual `keyCode` (with optional `charactersIgnoringModifiers` fallback)
    /// into a layout-independent key token so letter shortcuts work on Korean/Japanese layouts too.
    public static func keyForKeyCode(_ keyCode: UInt16, charactersIgnoringModifiers: String?) -> WindowSwitcherKeyInput.Key {
        switch keyCode {
        case 48: return .tab
        case 123: return .leftArrow
        case 124: return .rightArrow
        case 126: return .upArrow
        case 125: return .downArrow
        case 36, 76: return .returnKey
        case 53: return .escape
        // Map letter shortcuts by physical keyCode so non-Latin IME layouts still trigger them.
        case 46: return .character("m")
        case 13: return .character("w")
        default:
            if let chars = charactersIgnoringModifiers, !chars.isEmpty {
                return .character(chars)
            }
            return .other
        }
    }

    public static func resolveAction(
        input: WindowSwitcherKeyInput,
        isSearchFieldFocused: Bool,
        isIMEComposing: Bool,
        commitOnOptionRelease: Bool
    ) -> WindowSwitcherKeyboardAction {
        // Never intercept any key while an IME (e.g. Hangul, Japanese, Chinese) is composing marked text.
        if isIMEComposing {
            return .passthrough
        }

        let mods = input.modifiers
        let hasCmdOrCtrl = mods.contains(.command) || mods.contains(.control)

        switch input.key {
        case .optionReleased:
            // Releasing Option commits only when the session was opened with Option+Tab
            // and the user is not actively typing in the search field.
            return (commitOnOptionRelease && !isSearchFieldFocused) ? .commit : .passthrough

        case .tab:
            guard !hasCmdOrCtrl else { return .passthrough }
            return mods.contains(.shift) ? .movePrevious : .moveNext

        case .escape:
            return .cancel

        case .returnKey:
            guard !hasCmdOrCtrl && !mods.contains(.option) else { return .passthrough }
            return .commit

        case .upArrow:
            guard !hasCmdOrCtrl else { return .passthrough }
            return .movePrevious

        case .downArrow:
            guard !hasCmdOrCtrl else { return .passthrough }
            return .moveNext

        case .leftArrow:
            guard !hasCmdOrCtrl else { return .passthrough }
            // Preserve horizontal caret movement while typing in the search field unless Option is held.
            if isSearchFieldFocused && !mods.contains(.option) {
                return .passthrough
            }
            return .movePrevious

        case .rightArrow:
            guard !hasCmdOrCtrl else { return .passthrough }
            if isSearchFieldFocused && !mods.contains(.option) {
                return .passthrough
            }
            return .moveNext

        case .character(let chars):
            guard !isSearchFieldFocused, !hasCmdOrCtrl else { return .passthrough }
            switch chars.lowercased() {
            case "m": return .minimizeSelected
            case "w": return .closeSelected
            default: return .passthrough
            }

        case .other:
            return .passthrough
        }
    }
}

// MARK: - 2. Pure AX Window Disambiguation (Title + Frame, No Private APIs)

public struct AXWindowDescriptor: Sendable, Equatable {
    public let index: Int
    public let title: String?
    public let frame: CGRect?

    public init(index: Int, title: String?, frame: CGRect?) {
        self.index = index
        self.title = title
        self.frame = frame
    }
}

public enum AXWindowMatchResult: Sendable, Equatable {
    case unique(Int)
    case ambiguous([Int])
    case none
}

/// Disambiguates windows belonging to the same app using both title and frame (origin + size)
/// via public Accessibility attributes only. Never silently picks the first match on ties.
public enum WindowAXMatcher {
    public static func framesMatch(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 2.0) -> Bool {
        abs(a.minX - b.minX) <= tolerance
            && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance
            && abs(a.height - b.height) <= tolerance
    }

    public static func selectWindow(
        in windows: [AXWindowDescriptor],
        matchingTitle: String?,
        targetFrame: CGRect?,
        tolerance: CGFloat = 2.0
    ) -> AXWindowMatchResult {
        guard !windows.isEmpty else { return .none }
        let cleanTitle = matchingTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasTitle = (cleanTitle?.isEmpty == false)

        // 1. Frame-anchored match (most reliable when multiple windows share the same title).
        if let targetFrame {
            let frameMatches = windows.filter { desc in
                guard let f = desc.frame else { return false }
                return framesMatch(f, targetFrame, tolerance: tolerance)
            }
            if !frameMatches.isEmpty {
                if let cleanTitle, hasTitle {
                    let exact = frameMatches.filter { $0.title == cleanTitle }
                    if exact.count == 1 { return .unique(exact[0].index) }
                    if exact.count > 1 { return .ambiguous(exact.map(\.index)) }

                    let partial = frameMatches.filter { ($0.title ?? "").localizedCaseInsensitiveContains(cleanTitle) }
                    if partial.count == 1 { return .unique(partial[0].index) }
                    if partial.count > 1 { return .ambiguous(partial.map(\.index)) }
                }
                if frameMatches.count == 1 {
                    return .unique(frameMatches[0].index)
                }
                return .ambiguous(frameMatches.map(\.index))
            }
        }

        // 2. Title match fallback (only returns .unique when unambiguous).
        if let cleanTitle, hasTitle {
            let exact = windows.filter { $0.title == cleanTitle }
            if exact.count == 1 { return .unique(exact[0].index) }
            if exact.count > 1 { return .ambiguous(exact.map(\.index)) }

            let partial = windows.filter { ($0.title ?? "").localizedCaseInsensitiveContains(cleanTitle) }
            if partial.count == 1 { return .unique(partial[0].index) }
            if partial.count > 1 { return .ambiguous(partial.map(\.index)) }
        }

        return .none
    }

    /// Strict selection for destructive actions (`closeWindow`): refuses ambiguous or missing matches.
    public static func uniqueIndexForClose(
        in windows: [AXWindowDescriptor],
        matchingTitle: String?,
        targetFrame: CGRect?,
        tolerance: CGFloat = 2.0
    ) -> Int? {
        if case .unique(let idx) = selectWindow(
            in: windows,
            matchingTitle: matchingTitle,
            targetFrame: targetFrame,
            tolerance: tolerance
        ) {
            return idx
        }
        return nil
    }
}

// MARK: - 3. Per-Window Identity & Pre-Snap Frame Store

/// Per-window key pairing process ID with a public `CFHash(AXUIElement)` window hash.
/// Uses only public CoreFoundation and Accessibility APIs while keeping multiple windows of the same app isolated.
public struct WindowFrameKey: Hashable, Sendable {
    public let pid: Int32
    public let windowHash: UInt

    public init(pid: Int32, windowHash: UInt) {
        self.pid = pid
        self.windowHash = windowHash
    }
}

/// Tracks original pre-snap frames per window (not just per PID) and supports pruning terminated apps.
public struct PreSnapFrameStore: Sendable {
    private var frames: [WindowFrameKey: CGRect] = [:]

    public init() {}

    public var count: Int { frames.count }
    public var isEmpty: Bool { frames.isEmpty }

    public mutating func saveIfAbsent(for key: WindowFrameKey, frame: CGRect) {
        if frames[key] == nil {
            frames[key] = frame
        }
    }

    public func frame(for key: WindowFrameKey) -> CGRect? {
        frames[key]
    }

    public mutating func take(for key: WindowFrameKey) -> CGRect? {
        frames.removeValue(forKey: key)
    }

    public mutating func remove(for key: WindowFrameKey) {
        frames.removeValue(forKey: key)
    }

    public mutating func removeAll(forPID pid: Int32) {
        frames = frames.filter { $0.key.pid != pid }
    }

    public mutating func pruneTerminated(activePIDs: Set<Int32>) {
        frames = frames.filter { activePIDs.contains($0.key.pid) }
    }

    public mutating func removeAll() {
        frames.removeAll()
    }
}

// MARK: - 4. Pure Snap Repeat Cycling (1/2 -> 2/3 -> 1/3, Rectangle-Compatible)

public enum SnapCycleAxis: Sendable, Equatable {
    case horizontal
    case vertical
}

public struct SnapCycleResolution: Sendable, Equatable {
    public let preset: String
    public let stepIndex: Int
    public let didReset: Bool

    public init(preset: String, stepIndex: Int, didReset: Bool) {
        self.preset = preset
        self.stepIndex = stepIndex
        self.didReset = didReset
    }
}

/// Rectangle-compatible repeated snap state machine (`1/2 -> 2/3 -> 1/3 -> 1/2`).
/// Resets when switching windows, changing shortcut, exceeding the repeat timeout,
/// moving/resizing the window manually, or hitting a window's minimum size constraint.
public struct SnapCycleTracker: Sendable {
    public struct State: Sendable, Equatable {
        public let windowKey: WindowFrameKey
        public let basePreset: String
        public let stepIndex: Int
        public let lastRequestedFrame: CGRect
        public let lastActualFrame: CGRect
        public let lastTimestamp: TimeInterval
    }

    public let timeoutSeconds: TimeInterval
    public let frameTolerance: CGFloat
    public let clampTolerance: CGFloat

    private var states: [WindowFrameKey: State] = [:]

    public init(
        timeoutSeconds: TimeInterval = 3.0,
        frameTolerance: CGFloat = 12.0,
        clampTolerance: CGFloat = 4.0
    ) {
        self.timeoutSeconds = timeoutSeconds
        self.frameTolerance = frameTolerance
        self.clampTolerance = clampTolerance
    }

    /// Cycle sequence matching Rectangle's default Spectacle-style subsequent execution (`1/2 -> 2/3 -> 1/3`).
    public static func sequence(for basePreset: String) -> [String] {
        switch basePreset {
        case "left":
            return ["left", "left_two_thirds", "left_third"]
        case "right":
            return ["right", "right_two_thirds", "right_third"]
        case "top":
            return ["top", "top_two_thirds", "top_third"]
        case "bottom":
            return ["bottom", "bottom_two_thirds", "bottom_third"]
        default:
            return [basePreset]
        }
    }

    public static func axis(for basePreset: String) -> SnapCycleAxis? {
        switch basePreset {
        case "left", "right": return .horizontal
        case "top", "bottom": return .vertical
        default: return nil
        }
    }

    /// Relative screen fraction for each step in `sequence(for:)` (`1/2`, `2/3`, `1/3`).
    public static func stepFraction(at index: Int) -> CGFloat {
        switch index {
        case 0: return 0.5
        case 1: return 2.0 / 3.0
        case 2: return 1.0 / 3.0
        default: return 0.5
        }
    }

    /// Returns true when the OS kept a window strictly larger than requested along `axis`
    /// (typically because the app enforces a minimum window width or height).
    public static func wasClampedLarger(
        requested: CGRect,
        actual: CGRect,
        axis: SnapCycleAxis,
        tolerance: CGFloat = 4.0
    ) -> Bool {
        switch axis {
        case .horizontal:
            return actual.width > requested.width + tolerance
        case .vertical:
            return actual.height > requested.height + tolerance
        }
    }

    /// Computes the next preset to apply for a snap shortcut press without mutating state yet.
    /// Call `recordApplied(...)` after applying the frame so the actual (possibly clamped) bounds are stored.
    public func nextPreset(
        for basePreset: String,
        windowKey: WindowFrameKey,
        currentFrame: CGRect?,
        now: TimeInterval
    ) -> SnapCycleResolution {
        let seq = Self.sequence(for: basePreset)
        guard seq.count > 1 else {
            return SnapCycleResolution(preset: basePreset, stepIndex: 0, didReset: true)
        }

        guard let prev = states[windowKey] else {
            return SnapCycleResolution(preset: seq[0], stepIndex: 0, didReset: true)
        }
        if prev.basePreset != basePreset {
            return SnapCycleResolution(preset: seq[0], stepIndex: 0, didReset: true)
        }
        if now < prev.lastTimestamp || (now - prev.lastTimestamp) > timeoutSeconds {
            return SnapCycleResolution(preset: seq[0], stepIndex: 0, didReset: true)
        }
        if let currentFrame,
           !WindowAXMatcher.framesMatch(currentFrame, prev.lastActualFrame, tolerance: frameTolerance) {
            return SnapCycleResolution(preset: seq[0], stepIndex: 0, didReset: true)
        }

        var nextIndex = (prev.stepIndex + 1) % seq.count

        // If the previous snap hit the window's minimum size and the upcoming step asks for
        // an even smaller fraction along the same axis, wrap cleanly back to 1/2 instead of stalling.
        if let axis = Self.axis(for: basePreset),
           Self.wasClampedLarger(
               requested: prev.lastRequestedFrame,
               actual: prev.lastActualFrame,
               axis: axis,
               tolerance: clampTolerance
           ),
           nextIndex > 0,
           Self.stepFraction(at: nextIndex) < Self.stepFraction(at: prev.stepIndex) {
            nextIndex = 0
        }

        return SnapCycleResolution(preset: seq[nextIndex], stepIndex: nextIndex, didReset: false)
    }

    public mutating func recordApplied(
        windowKey: WindowFrameKey,
        basePreset: String,
        stepIndex: Int,
        requestedFrame: CGRect,
        actualFrame: CGRect?,
        now: TimeInterval
    ) {
        let seq = Self.sequence(for: basePreset)
        guard seq.count > 1 else {
            states.removeValue(forKey: windowKey)
            return
        }
        states[windowKey] = State(
            windowKey: windowKey,
            basePreset: basePreset,
            stepIndex: stepIndex,
            lastRequestedFrame: requestedFrame,
            lastActualFrame: actualFrame ?? requestedFrame,
            lastTimestamp: now
        )
    }

    public func state(for windowKey: WindowFrameKey) -> State? {
        states[windowKey]
    }

    public mutating func reset(windowKey: WindowFrameKey) {
        states.removeValue(forKey: windowKey)
    }

    public mutating func removeAll(forPID pid: Int32) {
        states = states.filter { $0.key.pid != pid }
    }

    public mutating func pruneTerminated(activePIDs: Set<Int32>) {
        states = states.filter { activePIDs.contains($0.key.pid) }
    }

    public mutating func removeAll() {
        states.removeAll()
    }
}
