import CoreGraphics
import Foundation

// MARK: - Window Visibility & Pure Switcher Logic (No AppKit / CGImage Dependency)

/// Distinguishes why a window is currently visible or off-screen.
/// On macOS, `kCGWindowIsOnscreen == false` can mean minimized, hidden app, OR another Space.
public enum WindowVisibilityState: String, Codable, Sendable, Equatable {
    case onScreen
    case hidden
    case otherSpace
    case minimized

    /// Ordering priority in AltTab-style switching (lower = earlier).
    public var sortRank: Int {
        switch self {
        case .onScreen: return 0
        case .hidden: return 1
        case .otherSpace: return 2
        case .minimized: return 3
        }
    }
}

/// Pure metadata representation of a window entry used for deterministic sorting,
/// filtering, and selection math across macOS and unit tests.
public struct WindowCandidate: Identifiable, Sendable, Equatable {
    public let id: Int
    public let pid: Int32
    public let bundleID: String
    public let appName: String
    public let title: String
    public let visibility: WindowVisibilityState
    public let zOrderIndex: Int

    public init(
        id: Int,
        pid: Int32,
        bundleID: String,
        appName: String,
        title: String,
        visibility: WindowVisibilityState,
        zOrderIndex: Int = 0
    ) {
        self.id = id
        self.pid = pid
        self.bundleID = bundleID
        self.appName = appName
        self.title = title
        self.visibility = visibility
        self.zOrderIndex = zOrderIndex
    }
}

/// Pure Swift logic for AltTab-style window list ordering, visibility classification,
/// fuzzy ranking, and wrap-around selection management.
public enum WindowSwitcherLogic {
    /// Determines whether a raw CoreGraphics window entry represents a user-switchable window.
    /// Filters invisible ghost windows (`alpha <= 0.01`), non-layer-0 overlays, tiny helper windows,
    /// system UI owners, and non-regular apps.
    public static func shouldIncludeCGWindow(
        layer: Int,
        width: Double,
        height: Double,
        alpha: Double,
        ownerName: String,
        isRegularApp: Bool
    ) -> Bool {
        guard layer == 0 else { return false }
        guard isRegularApp else { return false }
        guard width >= 100, height >= 80 else { return false }
        guard alpha > 0.01 else { return false }
        guard !ownerName.isEmpty, ownerName != "Window Server", ownerName != "Dock" else { return false }
        return true
    }

    /// Classifies window visibility without blindly treating every off-screen window as minimized.
    /// - Parameters:
    ///   - isOnScreen: `kCGWindowIsOnscreen` value.
    ///   - isAppHidden: `NSRunningApplication.isHidden` value.
    ///   - isAXMinimized: Optional `kAXMinimizedAttribute` result when AX lookup is available.
    public static func classifyVisibility(
        isOnScreen: Bool,
        isAppHidden: Bool,
        isAXMinimized: Bool? = nil
    ) -> WindowVisibilityState {
        if isAXMinimized == true {
            return .minimized
        }
        if isAppHidden {
            return .hidden
        }
        if isOnScreen {
            return .onScreen
        }
        // Without AX confirmation that the window is minimized, an off-screen window
        // belonging to a non-hidden app is most likely on another Space (or minimized if AX is unavailable).
        return isAXMinimized == false ? .otherSpace : .minimized
    }

    /// Apps keep untitled helper windows alive off-screen; they are not something a user can switch to.
    /// Titles are blank for every window without Screen Recording permission, so nothing is dropped then.
    public static func isPlausibleOffscreenWindow(isOnScreen: Bool, title: String, titlesReadable: Bool) -> Bool {
        isOnScreen || !titlesReadable || !title.isEmpty
    }

    /// Matches a CoreGraphics window to AX windows by frame (there is no public window-ID bridge).
    public static func matchesAnyFrame(_ frame: CGRect, in frames: [CGRect], tolerance: CGFloat = 2) -> Bool {
        frames.contains {
            abs($0.minX - frame.minX) <= tolerance && abs($0.minY - frame.minY) <= tolerance
                && abs($0.width - frame.width) <= tolerance && abs($0.height - frame.height) <= tolerance
        }
    }

    /// Orders windows in AltTab fashion:
    /// 1. On-screen windows in z-order (front to back). Windows are not grouped by app, so index 1 is
    ///    always the previously used window and a quick Option+Tab returns to it.
    /// 2. Hidden app windows,
    /// 3. Windows on other Spaces,
    /// 4. Minimized windows last.
    public static func sortWindows(_ windows: [WindowCandidate]) -> [WindowCandidate] {
        windows.enumerated().sorted { lhs, rhs in
            let a = lhs.element
            let b = rhs.element

            let aRank = a.visibility.sortRank
            let bRank = b.visibility.sortRank
            if aRank != bRank {
                return aRank < bRank
            }

            if a.zOrderIndex != b.zOrderIndex {
                return a.zOrderIndex < b.zOrderIndex
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// Computes initial selected index when opening the switcher.
    /// - Forward open (`Option+Tab`): selects the second window (`1`) if available so release switches immediately.
    /// - Backward open (`Option+Shift+Tab`): selects the last window (`count - 1`).
    public static func initialSelectedIndex(count: Int, backward: Bool) -> Int {
        guard count > 0 else { return 0 }
        if count == 1 { return 0 }
        return backward ? (count - 1) : 1
    }

    /// Wraps selection index forward or backward safely for any `current` and `count`.
    public static func cycleIndex(current: Int, count: Int, backward: Bool) -> Int {
        guard count > 0 else { return 0 }
        let normalized = ((current % count) + count) % count
        if backward {
            return (normalized - 1 + count) % count
        } else {
            return (normalized + 1) % count
        }
    }

    /// Reconciles the selected index when the window list refreshes (async thumbnails, search edit,
    /// minimize, or close). Preserves the previously selected window ID if it is still present;
    /// otherwise clamps `previousIndex` into the valid bounds of `newIDs`.
    public static func reconcileSelectedIndex(
        previousSelectedID: Int?,
        previousIndex: Int,
        newIDs: [Int]
    ) -> Int {
        guard !newIDs.isEmpty else { return 0 }
        if let prevID = previousSelectedID, let matchedIdx = newIDs.firstIndex(of: prevID) {
            return matchedIdx
        }
        return max(0, min(previousIndex, newIDs.count - 1))
    }

    /// Scores a single window against a trimmed lowercased query (`nil` = no match).
    public static func fuzzyScore(appName: String, title: String, query: String) -> Int? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return 0 }
        let app = appName.lowercased()
        let tit = title.lowercased()
        if app == q { return 120 }
        if app.hasPrefix(q) { return 100 }
        if tit.hasPrefix(q) { return 90 }
        if app.contains(q) { return 75 }
        if tit.contains(q) { return 65 }
        if isSubsequence(q, in: "\(app) \(tit)") { return 40 }
        return nil
    }

    /// Filters and deterministically ranks candidates by match score, then visibility rank, then original index.
    public static func filterAndRank(
        _ candidates: [WindowCandidate],
        query: String,
        includeMinimized: Bool = true,
        includeHidden: Bool = true
    ) -> [WindowCandidate] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = candidates.enumerated().compactMap { offset, candidate -> (candidate: WindowCandidate, score: Int, offset: Int)? in
            if !includeMinimized && candidate.visibility == .minimized { return nil }
            if !includeHidden && candidate.visibility == .hidden { return nil }
            guard let score = fuzzyScore(appName: candidate.appName, title: candidate.title, query: q) else {
                return nil
            }
            return (candidate, score, offset)
        }
        return filtered.sorted { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            let lRank = lhs.candidate.visibility.sortRank
            let rRank = rhs.candidate.visibility.sortRank
            if lRank != rRank {
                return lRank < rRank
            }
            return lhs.offset < rhs.offset
        }.map(\.candidate)
    }

    public static func isSubsequence(_ needle: String, in haystack: String) -> Bool {
        guard !needle.isEmpty else { return true }
        var nIdx = needle.startIndex
        for ch in haystack {
            if ch == needle[nIdx] {
                nIdx = needle.index(after: nIdx)
                if nIdx == needle.endIndex { return true }
            }
        }
        return false
    }
}
