import CoreGraphics
import Foundation

// MARK: - Display Bounds & Coordinate Space (Pure Swift, No AppKit Dependency)

/// AppKit coordinate-space snapshot of a physical display, decoupled from `NSScreen`
/// so multi-monitor math and coordinate conversion can be unit-tested deterministically.
public struct DisplayBounds: Sendable, Codable, Equatable {
    public let displayID: UInt32
    /// Full display frame in AppKit global coordinates (origin at bottom-left of primary display, Y increases upward).
    public let frame: CGRect
    /// Usable display frame excluding menu bar and Dock, in AppKit coordinates.
    public let visibleFrame: CGRect
    public let backingScaleFactor: CGFloat
    public let isPrimary: Bool

    public init(
        displayID: UInt32 = 0,
        frame: CGRect,
        visibleFrame: CGRect? = nil,
        backingScaleFactor: CGFloat = 1.0,
        isPrimary: Bool = false
    ) {
        self.displayID = displayID
        self.frame = frame
        self.visibleFrame = visibleFrame ?? frame
        self.backingScaleFactor = max(1.0, backingScaleFactor)
        self.isPrimary = isPrimary
    }
}

/// Pure conversion utilities between AppKit global coordinates (bottom-left Y-up)
/// and macOS Accessibility / CoreGraphics coordinates (top-left of primary display, Y-down).
public enum WindowCoordinateSpace {
    /// Returns the AppKit `maxY` of the primary display (the menu-bar display anchored at origin `(0, 0)`).
    /// Prefers an explicit `isPrimary` flag, then a display whose `frame.origin == .zero`,
    /// falling back to the first display in the array.
    public static func primaryMaxY(from displays: [DisplayBounds]) -> CGFloat {
        if let flagged = displays.first(where: { $0.isPrimary }) {
            return flagged.frame.maxY
        }
        if let originZero = displays.first(where: { $0.frame.origin == .zero }) {
            return originZero.frame.maxY
        }
        return displays.first?.frame.maxY ?? 0
    }

    /// Converts a rect from AppKit coordinates (Y-up) into AX/CG coordinates (Y-down).
    public static func appKitToAX(rect: CGRect, primaryMaxY: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryMaxY - rect.maxY,
            width: rect.size.width,
            height: rect.size.height
        )
    }

    /// Converts a rect from AX/CG coordinates (Y-down) into AppKit coordinates (Y-up).
    public static func axToAppKit(rect: CGRect, primaryMaxY: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryMaxY - rect.maxY,
            width: rect.size.width,
            height: rect.size.height
        )
    }

    /// Converts a point from AppKit coordinates (Y-up) into AX/CG coordinates (Y-down).
    public static func appKitPointToAX(point: CGPoint, primaryMaxY: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryMaxY - point.y)
    }

    /// Converts a point from AX/CG coordinates (Y-down) into AppKit coordinates (Y-up).
    public static func axPointToAppKit(point: CGPoint, primaryMaxY: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryMaxY - point.y)
    }

    /// Computes a display's full frame in AX/CG coordinates relative to the primary display.
    public static func axFrame(for display: DisplayBounds, allDisplays: [DisplayBounds]) -> CGRect {
        let pMaxY = primaryMaxY(from: allDisplays)
        return appKitToAX(rect: display.frame, primaryMaxY: pMaxY)
    }

    /// Computes a display's usable visibleFrame (minus menu bar/Dock) in AX/CG coordinates.
    public static func axVisibleFrame(for display: DisplayBounds, allDisplays: [DisplayBounds]) -> CGRect {
        let pMaxY = primaryMaxY(from: allDisplays)
        return appKitToAX(rect: display.visibleFrame, primaryMaxY: pMaxY)
    }
}

// MARK: - Window Display Planner (Pure Swift, Multi-Monitor Safe)

/// Pure layout, monitor-selection, projection, and stashing math for Window Studio.
/// Shared by `WindowBroker` and unit tests.
public enum WindowDisplayPlanner {
    /// Returns display indices sorted spatially: left-to-right (AX `minX`),
    /// tie-breaking top-to-bottom (AX `minY`), then `displayID`.
    public static func spatiallyOrderedIndices(for displays: [DisplayBounds]) -> [Int] {
        guard displays.count > 1 else { return Array(displays.indices) }
        let pMaxY = WindowCoordinateSpace.primaryMaxY(from: displays)
        let axFrames = displays.map { WindowCoordinateSpace.appKitToAX(rect: $0.frame, primaryMaxY: pMaxY) }
        return displays.indices.sorted { lhs, rhs in
            let a = axFrames[lhs]
            let b = axFrames[rhs]
            if abs(a.minX - b.minX) > 1.0 {
                return a.minX < b.minX
            }
            if abs(a.minY - b.minY) > 1.0 {
                return a.minY < b.minY
            }
            return displays[lhs].displayID < displays[rhs].displayID
        }
    }

    /// Selects the display index that best owns an AX-coordinate window rectangle.
    /// Picks the display with the **largest intersection area** against the full AX frame
    /// (so windows straddling two monitors or sitting partially under the menu bar/Dock
    /// resolve accurately). If the rect does not intersect any display, picks the nearest
    /// display center.
    public static func bestDisplayIndex(forAXRect rect: CGRect, in displays: [DisplayBounds]) -> Int? {
        guard !displays.isEmpty else { return nil }
        if displays.count == 1 { return 0 }

        let pMaxY = WindowCoordinateSpace.primaryMaxY(from: displays)
        let center = CGPoint(x: rect.midX, y: rect.midY)

        var bestAreaIndex: Int?
        var bestArea: CGFloat = 0
        var bestAreaDistSq: CGFloat = .greatestFiniteMagnitude

        var nearestIndex = 0
        var nearestDistSq: CGFloat = .greatestFiniteMagnitude

        for (idx, display) in displays.enumerated() {
            let axFull = WindowCoordinateSpace.appKitToAX(rect: display.frame, primaryMaxY: pMaxY)
            let dx = center.x - axFull.midX
            let dy = center.y - axFull.midY
            let distSq = dx * dx + dy * dy
            if distSq < nearestDistSq {
                nearestDistSq = distSq
                nearestIndex = idx
            }

            let inter = axFull.intersection(rect)
            if !inter.isNull && !inter.isEmpty {
                let area = inter.width * inter.height
                if area > bestArea + 0.5 || (abs(area - bestArea) <= 0.5 && distSq < bestAreaDistSq) {
                    bestArea = area
                    bestAreaDistSq = distSq
                    bestAreaIndex = idx
                }
            }
        }
        return bestAreaIndex ?? nearestIndex
    }

    /// Returns the next or previous display index in **spatial** order (left-to-right, top-to-bottom).
    public static func adjacentDisplayIndex(
        from currentIndex: Int,
        direction: MonitorDirection,
        in displays: [DisplayBounds]
    ) -> Int? {
        guard displays.count > 1, displays.indices.contains(currentIndex) else { return nil }
        let ordered = spatiallyOrderedIndices(for: displays)
        guard let pos = ordered.firstIndex(of: currentIndex) else { return nil }
        let delta = direction == .next ? 1 : -1
        let nextPos = (pos + delta + ordered.count) % ordered.count
        return ordered[nextPos]
    }

    /// Projects an AX-coordinate window frame from `fromScreen` to `toScreen` while preserving
    /// relative position and size ratio, without artificially inflating small windows.
    /// Guarantees the result fits cleanly inside `toScreen`.
    public static func projectRect(_ rect: CGRect, fromScreen: CGRect, toScreen: CGRect) -> CGRect {
        guard fromScreen.width > 1, fromScreen.height > 1 else {
            let w = max(1, min(rect.width, toScreen.width)).rounded()
            let h = max(1, min(rect.height, toScreen.height)).rounded()
            return CGRect(x: toScreen.minX.rounded(), y: toScreen.minY.rounded(), width: w, height: h)
        }
        let rx = max(0, min(1, (rect.minX - fromScreen.minX) / fromScreen.width))
        let ry = max(0, min(1, (rect.minY - fromScreen.minY) / fromScreen.height))
        let rw = max(0, min(1.0, rect.width / fromScreen.width))
        let rh = max(0, min(1.0, rect.height / fromScreen.height))

        let newW = min(toScreen.width, max(min(80, toScreen.width), (toScreen.width * rw).rounded()))
        let newH = min(toScreen.height, max(min(60, toScreen.height), (toScreen.height * rh).rounded()))
        let rawX = toScreen.minX + (toScreen.width * rx).rounded()
        let rawY = toScreen.minY + (toScreen.height * ry).rounded()
        let newX = min(toScreen.maxX - newW, max(toScreen.minX, rawX))
        let newY = min(toScreen.maxY - newH, max(toScreen.minY, rawY))
        return CGRect(x: newX.rounded(), y: newY.rounded(), width: newW.rounded(), height: newH.rounded())
    }

    /// Computes a snap target frame in AX coordinates with custom gap padding.
    /// Safely clamps widths/heights so narrow viewports with large gaps never produce negative dimensions,
    /// and rounds cleanly while keeping adjacent edges separated by exactly `g`.
    public static func targetRect(for preset: String, visibleBounds: CGRect, gap: CGFloat = 0) -> CGRect {
        let g = max(0, min(36, gap))
        let safeW = max(1, visibleBounds.width)
        let safeH = max(1, visibleBounds.height)

        let effectiveOuterX = min(g, max(0, (safeW - 80) / 2.0))
        let effectiveOuterY = min(g, max(0, (safeH - 60) / 2.0))
        let inner = CGRect(
            x: visibleBounds.minX + effectiveOuterX,
            y: visibleBounds.minY + effectiveOuterY,
            width: max(80, safeW - effectiveOuterX * 2.0),
            height: max(60, safeH - effectiveOuterY * 2.0)
        )

        let halfGap = min(g, max(0, inner.width - 2.0))
        let halfVGap = min(g, max(0, inner.height - 2.0))
        let thirdGap = min(g, max(0, (inner.width - 3.0) / 2.0))
        let thirdVGap = min(g, max(0, (inner.height - 3.0) / 2.0))

        let halfW = max(1, (inner.width - halfGap) / 2.0)
        let halfH = max(1, (inner.height - halfVGap) / 2.0)
        let thirdW = max(1, (inner.width - thirdGap * 2.0) / 3.0)
        let thirdH = max(1, (inner.height - thirdVGap * 2.0) / 3.0)

        switch preset {
        case "left":
            return CGRect(x: inner.minX, y: inner.minY, width: halfW, height: inner.height)
        case "right":
            return CGRect(x: inner.minX + halfW + halfGap, y: inner.minY, width: halfW, height: inner.height)
        case "top":
            return CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: halfH)
        case "bottom":
            return CGRect(x: inner.minX, y: inner.minY + halfH + halfVGap, width: inner.width, height: halfH)
        case "top_left":
            return CGRect(x: inner.minX, y: inner.minY, width: halfW, height: halfH)
        case "top_right":
            return CGRect(x: inner.minX + halfW + halfGap, y: inner.minY, width: halfW, height: halfH)
        case "bottom_left":
            return CGRect(x: inner.minX, y: inner.minY + halfH + halfVGap, width: halfW, height: halfH)
        case "bottom_right":
            return CGRect(x: inner.minX + halfW + halfGap, y: inner.minY + halfH + halfVGap, width: halfW, height: halfH)
        case "left_third":
            return CGRect(x: inner.minX, y: inner.minY, width: thirdW, height: inner.height)
        case "center_third":
            return CGRect(x: inner.minX + thirdW + thirdGap, y: inner.minY, width: thirdW, height: inner.height)
        case "right_third":
            return CGRect(x: inner.minX + (thirdW + thirdGap) * 2.0, y: inner.minY, width: thirdW, height: inner.height)
        case "left_two_thirds":
            return CGRect(x: inner.minX, y: inner.minY, width: thirdW * 2.0 + thirdGap, height: inner.height)
        case "right_two_thirds":
            return CGRect(x: inner.minX + thirdW + thirdGap, y: inner.minY, width: thirdW * 2.0 + thirdGap, height: inner.height)
        case "top_third":
            return CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: thirdH)
        case "bottom_third":
            return CGRect(x: inner.minX, y: inner.minY + (thirdH + thirdVGap) * 2.0, width: inner.width, height: thirdH)
        case "top_two_thirds":
            return CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: thirdH * 2.0 + thirdVGap)
        case "bottom_two_thirds":
            return CGRect(x: inner.minX, y: inner.minY + thirdH + thirdVGap, width: inner.width, height: thirdH * 2.0 + thirdVGap)
        case "sixth_1":
            return CGRect(x: inner.minX, y: inner.minY, width: thirdW, height: halfH)
        case "sixth_2":
            return CGRect(x: inner.minX + thirdW + thirdGap, y: inner.minY, width: thirdW, height: halfH)
        case "sixth_3":
            return CGRect(x: inner.minX + (thirdW + thirdGap) * 2.0, y: inner.minY, width: thirdW, height: halfH)
        case "sixth_4":
            return CGRect(x: inner.minX, y: inner.minY + halfH + halfVGap, width: thirdW, height: halfH)
        case "sixth_5":
            return CGRect(x: inner.minX + thirdW + thirdGap, y: inner.minY + halfH + halfVGap, width: thirdW, height: halfH)
        case "sixth_6":
            return CGRect(x: inner.minX + (thirdW + thirdGap) * 2.0, y: inner.minY + halfH + halfVGap, width: thirdW, height: halfH)
        case "center":
            let cw = inner.width * 0.72
            let ch = inner.height * 0.78
            return CGRect(x: inner.minX + (inner.width - cw) / 2.0, y: inner.minY + (inner.height - ch) / 2.0, width: cw, height: ch)
        case "almost_maximize":
            let cw = inner.width * 0.90
            let ch = inner.height * 0.90
            return CGRect(x: inner.minX + (inner.width - cw) / 2.0, y: inner.minY + (inner.height - ch) / 2.0, width: cw, height: ch)
        default: // maximize
            return inner
        }
    }

    /// Computes a stashed window frame tucked against the left or right screen edge with `peekWidth` visible.
    public static func stashedRect(
        original: CGRect,
        visibleBounds: CGRect,
        edge: WindowStashEdge,
        peekWidth: CGFloat = 28
    ) -> CGRect {
        let clampedPeek = max(12, min(80, peekWidth))
        let targetX: CGFloat
        switch edge {
        case .left:
            targetX = visibleBounds.minX - original.width + clampedPeek
        case .right:
            targetX = visibleBounds.maxX - clampedPeek
        }
        let maxY = visibleBounds.maxY - min(original.height, visibleBounds.height)
        let clampedY = max(visibleBounds.minY, min(maxY, original.minY))
        return CGRect(x: targetX.rounded(), y: clampedY.rounded(), width: original.width, height: original.height)
    }

    /// Returns true when a cross-display or large resize should apply Move -> Resize -> Move
    /// so macOS does not clamp the window's size to its old screen before moving.
    public static func needsTwoPassFrameApply(current: CGRect?, target: CGRect) -> Bool {
        guard let current else { return false }
        let movedFar = hypot(current.origin.x - target.origin.x, current.origin.y - target.origin.y) > 4.0
        let resized = abs(current.width - target.width) > 2.0 || abs(current.height - target.height) > 2.0
        return movedFar && resized
    }
}
