import Foundation

// MARK: - Paste Outcome & Flow Planning (Pure Swift)

public enum ClipboardPasteOutcome: String, Sendable, Equatable {
    case pastedViaCGEvent
    case copiedFallbackNoAccessibility
    case copiedSelfWindowBlocked
    case copiedTargetNotActivated
    case failed
}

public struct ClipboardPasteTargetApp: Sendable, Equatable {
    public let pid: Int32
    public let bundleID: String?
    public let localizedName: String?

    public init(pid: Int32, bundleID: String? = nil, localizedName: String? = nil) {
        self.pid = pid
        self.bundleID = bundleID
        self.localizedName = localizedName
    }
}

public enum ClipboardPasteFlowPlanner {
    public static let defaultActivationTimeoutSeconds: TimeInterval = 0.5
    public static let defaultActivationPollIntervalSeconds: TimeInterval = 0.015

    public static func isSelfApp(
        targetPID: Int32,
        ownPID: Int32,
        targetBundleID: String? = nil,
        ownBundleID: String? = nil
    ) -> Bool {
        if targetPID == ownPID {
            return true
        }
        if let targetBundleID, !targetBundleID.isEmpty,
           let ownBundleID, !ownBundleID.isEmpty,
           targetBundleID.caseInsensitiveCompare(ownBundleID) == .orderedSame {
            return true
        }
        return false
    }

    public static func resolveTargetApp(
        currentFrontmost: ClipboardPasteTargetApp?,
        lastExternal: ClipboardPasteTargetApp?,
        ownPID: Int32,
        ownBundleID: String? = nil
    ) -> ClipboardPasteTargetApp? {
        if let current = currentFrontmost,
           !isSelfApp(
               targetPID: current.pid,
               ownPID: ownPID,
               targetBundleID: current.bundleID,
               ownBundleID: ownBundleID
           ) {
            return current
        }
        if let prev = lastExternal,
           !isSelfApp(
               targetPID: prev.pid,
               ownPID: ownPID,
               targetBundleID: prev.bundleID,
               ownBundleID: ownBundleID
           ) {
            return prev
        }
        return nil
    }

    /// Suspends instead of blocking: NSWorkspace only refreshes the frontmost app while the main run loop runs.
    @MainActor
    public static func waitForTargetActivation(
        targetPID: Int32,
        ownPID: Int32,
        timeoutSeconds: TimeInterval = defaultActivationTimeoutSeconds,
        pollIntervalSeconds: TimeInterval = defaultActivationPollIntervalSeconds,
        currentFrontmostPID: () -> Int32?,
        requestActivate: () -> Bool,
        now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        sleepFn: (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    ) async -> Bool {
        guard targetPID != ownPID else { return false }
        if currentFrontmostPID() == targetPID {
            return true
        }
        guard requestActivate() else {
            return false
        }
        let deadline = now() + max(0, timeoutSeconds)
        let poll = max(0.001, pollIntervalSeconds)
        while true {
            if currentFrontmostPID() == targetPID {
                return true
            }
            let remaining = deadline - now()
            if remaining <= 0 {
                return false
            }
            await sleepFn(min(poll, remaining))
        }
    }

    public static func decideOutcome(
        copySucceeded: Bool,
        simulateKeystroke: Bool,
        accessibilityGranted: Bool,
        targetPID: Int32?,
        ownPID: Int32,
        targetBecameFrontmost: Bool
    ) -> ClipboardPasteOutcome {
        guard copySucceeded else { return .failed }
        guard simulateKeystroke, accessibilityGranted else {
            return .copiedFallbackNoAccessibility
        }
        guard let targetPID, targetPID != ownPID else {
            return .copiedSelfWindowBlocked
        }
        guard targetBecameFrontmost else {
            return .copiedTargetNotActivated
        }
        return .pastedViaCGEvent
    }
}

// MARK: - Self-Write Change Count Tracker (Pure Swift)

public struct ClipboardSelfWriteTracker: Sendable, Equatable {
    public private(set) var lastChangeCount: Int
    public private(set) var lastOwnWriteChangeCount: Int?
    public private(set) var inFlightWriteDepth: Int

    public init(initialChangeCount: Int = -1) {
        self.lastChangeCount = initialChangeCount
        self.lastOwnWriteChangeCount = nil
        self.inFlightWriteDepth = 0
    }

    public mutating func beginOwnWrite() {
        inFlightWriteDepth += 1
    }

    public mutating func endOwnWrite(newChangeCount: Int) {
        if inFlightWriteDepth > 0 {
            inFlightWriteDepth -= 1
        }
        lastChangeCount = newChangeCount
        lastOwnWriteChangeCount = newChangeCount
    }

    public mutating func recordObservedChange(changeCount: Int) {
        lastChangeCount = changeCount
    }

    public func shouldIgnoreChange(currentChangeCount: Int) -> Bool {
        if inFlightWriteDepth > 0 {
            return true
        }
        if currentChangeCount == lastChangeCount {
            return true
        }
        if let ownCount = lastOwnWriteChangeCount, ownCount == currentChangeCount {
            return true
        }
        return false
    }
}

// MARK: - Keyboard Navigation & Shortcut Resolution (Pure Swift)

public struct ClipboardKeyModifiers: OptionSet, Sendable, Equatable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let command = ClipboardKeyModifiers(rawValue: 1 << 0)
    public static let option = ClipboardKeyModifiers(rawValue: 1 << 1)
    public static let control = ClipboardKeyModifiers(rawValue: 1 << 2)
    public static let shift = ClipboardKeyModifiers(rawValue: 1 << 3)
}

public struct ClipboardKeyInput: Sendable, Equatable {
    public enum Key: Sendable, Equatable {
        case upArrow
        case downArrow
        case returnKey
        case delete
        case character(String)
        case other
    }

    public let key: Key
    public let modifiers: ClipboardKeyModifiers

    public init(key: Key, modifiers: ClipboardKeyModifiers = []) {
        self.key = key
        self.modifiers = modifiers
    }
}

public enum ClipboardKeyboardAction: Sendable, Equatable {
    case moveUp
    case moveDown
    case pasteSelected
    case togglePinSelected
    case deleteSelected
    case passthrough
}

public enum ClipboardKeyboardNavigator {
    /// Resolves a key press into a clipboard action without stealing search input or IME composition.
    public static func resolveAction(
        input: ClipboardKeyInput,
        isSearchFieldFocused: Bool,
        isIMEComposing: Bool
    ) -> ClipboardKeyboardAction {
        if isIMEComposing || isSearchFieldFocused {
            return .passthrough
        }

        if input.modifiers.isEmpty {
            switch input.key {
            case .upArrow:
                return .moveUp
            case .downArrow:
                return .moveDown
            case .returnKey:
                return .pasteSelected
            default:
                return .passthrough
            }
        }

        if input.modifiers == [.option] {
            switch input.key {
            case .character(let ch) where ch.lowercased() == "p":
                return .togglePinSelected
            case .delete:
                return .deleteSelected
            default:
                return .passthrough
            }
        }

        return .passthrough
    }

    /// Computes the next selected entry ID when moving by `delta` steps (clamped to list bounds).
    public static func nextSelectedID(
        currentID: String?,
        entryIDs: [String],
        delta: Int
    ) -> String? {
        guard !entryIDs.isEmpty else { return nil }
        guard let currentID, let idx = entryIDs.firstIndex(of: currentID) else {
            return delta >= 0 ? entryIDs.first : entryIDs.last
        }
        let nextIndex = max(0, min(entryIDs.count - 1, idx + delta))
        return entryIDs[nextIndex]
    }

    /// Computes the fallback selected ID immediately after removing `deletedID`.
    public static func nextSelectedIDAfterDelete(
        deletedID: String,
        entryIDs: [String]
    ) -> String? {
        guard let idx = entryIDs.firstIndex(of: deletedID) else {
            return entryIDs.first
        }
        var remaining = entryIDs
        remaining.remove(at: idx)
        guard !remaining.isEmpty else { return nil }
        return remaining[min(idx, remaining.count - 1)]
    }
}

// MARK: - Rich Format Size Cap Helper (Pure Swift)

public enum ClipboardRichDataPolicy {
    /// Maximum stored bytes per rich pasteboard format (RTF or HTML).
    public static let maxBytesPerFormat: Int = 2 * 1024 * 1024 // 2 MB

    public static func sanitized(_ data: Data?, maxBytes: Int = maxBytesPerFormat) -> Data? {
        guard let data, !data.isEmpty, data.count <= maxBytes else {
            return nil
        }
        return data
    }
}
