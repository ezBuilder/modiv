import CoreGraphics
import Foundation

// MARK: - Pure Menu Bar Logic (Testable without AppKit UI)

/// Position of a menu bar status item relative to Modiv's collapsible barrier item.
public enum MenuBarBarrierPosition: String, Codable, Sendable, Equatable {
    case leftOfBarrier
    case rightOfBarrier
    case unknown
}

/// Ordering safety state between the collapsible barrier item and the toggle button.
public enum MenuBarDividerOrder: String, Sendable, Equatable {
    /// Toggle is strictly to the right of barrier (`toggleMinX > barrierMinX + tolerance`).
    case ordered
    /// Toggle was dragged to the left of (or overlaps) barrier. Collapsing could push toggle offscreen.
    case reversed
    case missingBarrier
    case missingToggle
    case unknown
}

/// Result of resolving who owns a Layer-25 menu bar window.
public enum MenuBarOwnerResolution: Equatable, Sendable {
    case app(name: String, bundleID: String)
    case systemHost(hostName: String, itemTitle: String?)
    case unknown(fallbackLabel: String)
}

/// Action decision for centralized auto-collapse scheduling.
public enum MenuBarAutoCollapseAction: Equatable, Sendable {
    case cancel
    case schedule(delaySeconds: Int)
}

/// Screen-scoped geometry in both AppKit and CoreGraphics (top-left origin) coordinates.
public struct MenuBarScreenBounds: Sendable, Equatable {
    public let screenMinX: CGFloat
    public let screenMaxX: CGFloat
    public let screenWidth: CGFloat
    public let menuBarHeight: CGFloat
    /// Top edge Y coordinate in CoreGraphics global display coordinates (origin at primary top-left).
    public let cgTopY: CGFloat
    public let hasNotch: Bool
    /// Notch horizontal span relative to `screenMinX`.
    public let notchLocalMinX: CGFloat
    public let notchLocalMaxX: CGFloat
    public let leftSafeWidth: CGFloat
    public let rightSafeWidth: CGFloat

    public init(
        appKitFrame: CGRect,
        primaryScreenHeight: CGFloat,
        menuBarHeight: CGFloat,
        hasNotch: Bool,
        notchFrame: CGRect,
        leftSafeWidth: CGFloat,
        rightSafeWidth: CGFloat
    ) {
        self.screenMinX = appKitFrame.minX
        self.screenMaxX = appKitFrame.maxX
        self.screenWidth = appKitFrame.width
        self.menuBarHeight = menuBarHeight
        self.cgTopY = primaryScreenHeight - appKitFrame.maxY
        self.hasNotch = hasNotch
        self.notchLocalMinX = notchFrame.minX - appKitFrame.minX
        self.notchLocalMaxX = notchFrame.maxX - appKitFrame.minX
        self.leftSafeWidth = leftSafeWidth
        self.rightSafeWidth = rightSafeWidth
    }
}

public enum MenuBarLogic {
    /// Minimum auto-collapse delay enforced when scheduling (seconds).
    public static let minAutoCollapseSeconds: Int = 3
    /// Deferral interval used when cursor is in the menu bar or a menu appears open (seconds).
    public static let deferCheckSeconds: Int = 2
    /// Wait before reading the positions of newly created status items.
    public static let statusItemSettleMilliseconds: Int = 400
    /// Default dwell duration before opt-in hover-to-expand triggers (milliseconds).
    public static let hoverDwellMilliseconds: Int = 300

    private static let knownSystemBundleIDs: Set<String> = [
        "com.apple.controlcenter",
        "com.apple.systemuiserver",
        "com.apple.windowserver"
    ]

    private static let knownSystemOwnerNames: Set<String> = [
        "control center",
        "controlcenter",
        "systemuiserver",
        "window server",
        "windowserver"
    ]

    // MARK: - Barrier vs Toggle Ordering

    public static func evaluateDividerOrder(
        barrierMinX: CGFloat?,
        toggleMinX: CGFloat?,
        tolerance: CGFloat = 1.0
    ) -> MenuBarDividerOrder {
        guard let barrierMinX else { return .missingBarrier }
        guard let toggleMinX else { return .missingToggle }
        guard barrierMinX.isFinite, toggleMinX.isFinite else { return .unknown }
        if toggleMinX > barrierMinX + tolerance {
            return .ordered
        }
        return .reversed
    }

    /// Collapsing is only safe when the toggle is confirmed to the right of the barrier.
    /// If the user reordered them (`.reversed`), collapsing must be refused.
    public static func canSafelyCollapse(order: MenuBarDividerOrder) -> Bool {
        switch order {
        case .ordered:
            return true
        case .reversed, .missingBarrier, .missingToggle, .unknown:
            return false
        }
    }

    // MARK: - Multi-Monitor Filtering & Screen-Relative Coordinates

    public static func cgTopY(forAppKitFrame frame: CGRect, primaryScreenHeight: CGFloat) -> CGFloat {
        primaryScreenHeight - frame.maxY
    }

    /// Returns true when a Layer-25 CoreGraphics window belongs to the specified screen's menu bar band.
    public static func belongsToScreen(
        windowBounds: CGRect,
        screen: MenuBarScreenBounds,
        yTolerance: CGFloat = 12
    ) -> Bool {
        guard windowBounds.width > 0, windowBounds.height > 0 else { return false }
        let midX = windowBounds.midX
        guard midX >= screen.screenMinX && midX <= screen.screenMaxX else { return false }
        let topLimit = screen.cgTopY - yTolerance
        let bottomLimit = screen.cgTopY + screen.menuBarHeight + yTolerance
        return windowBounds.minY >= topLimit && windowBounds.maxY <= bottomLimit
    }

    public static func localX(globalX: CGFloat, screenMinX: CGFloat) -> CGFloat {
        globalX - screenMinX
    }

    public static func isHiddenBehindNotch(
        localMinX: CGFloat,
        width: CGFloat,
        screen: MenuBarScreenBounds
    ) -> Bool {
        guard screen.hasNotch else { return false }
        return localMinX < screen.notchLocalMaxX && (localMinX + width) > screen.notchLocalMinX
    }

    public static func barrierPosition(
        itemLocalMinX: CGFloat,
        barrierLocalMinX: CGFloat?
    ) -> MenuBarBarrierPosition {
        guard let barrierLocalMinX, barrierLocalMinX.isFinite, itemLocalMinX.isFinite else {
            return .unknown
        }
        return itemLocalMinX < barrierLocalMinX ? .leftOfBarrier : .rightOfBarrier
    }

    /// Computes occupied width from the selected screen's right edge using screen-relative coordinates.
    public static func computeOccupiedRightWidth(
        items: [(localX: CGFloat, width: CGFloat)],
        screen: MenuBarScreenBounds
    ) -> CGFloat {
        let rightSide = items.filter { $0.localX >= screen.notchLocalMinX || !screen.hasNotch }
        if let leftmostRight = rightSide.map(\.localX).min() {
            return max(0, screen.screenWidth - leftmostRight)
        }
        return items.reduce(0) { $0 + max(0, $1.width) }
    }

    // MARK: - Owner Attribution

    public static func resolveOwner(
        runningAppName: String?,
        runningAppBundleID: String?,
        windowOwnerName: String,
        windowTitle: String
    ) -> MenuBarOwnerResolution {
        let trimmedOwner = windowOwnerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBundle = (runningAppBundleID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAppName = (runningAppName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let lowerBundle = trimmedBundle.lowercased()
        let lowerOwner = trimmedOwner.lowercased()

        if knownSystemBundleIDs.contains(lowerBundle) || knownSystemOwnerNames.contains(lowerOwner) {
            let host = trimmedAppName.isEmpty ? (trimmedOwner.isEmpty ? "System" : trimmedOwner) : trimmedAppName
            return .systemHost(hostName: host, itemTitle: trimmedTitle.isEmpty ? nil : trimmedTitle)
        }

        if !trimmedBundle.isEmpty && trimmedBundle.contains(".") {
            let name = trimmedAppName.isEmpty ? (trimmedOwner.isEmpty ? trimmedBundle : trimmedOwner) : trimmedAppName
            return .app(name: name, bundleID: trimmedBundle)
        }

        let fallback = trimmedAppName.isEmpty ? trimmedOwner : trimmedAppName
        return .unknown(fallbackLabel: fallback)
    }

    // MARK: - Auto-Collapse Scheduling & Deferral

    public static func autoCollapseAction(
        isSuspended: Bool,
        separatorEnabled: Bool,
        isCollapsed: Bool,
        autoCollapseSeconds: Int
    ) -> MenuBarAutoCollapseAction {
        guard !isSuspended, separatorEnabled, !isCollapsed, autoCollapseSeconds > 0 else {
            return .cancel
        }
        return .schedule(delaySeconds: max(minAutoCollapseSeconds, autoCollapseSeconds))
    }

    public static func shouldDeferAutoCollapse(
        cursorInMenuBar: Bool,
        isMenuOpen: Bool
    ) -> Bool {
        cursorInMenuBar || isMenuOpen
    }

    /// Returns true if an AppKit screen-space mouse location falls inside the given screen's menu bar.
    public static func isCursorInMenuBar(
        mouseLocation: CGPoint,
        screenFrame: CGRect,
        menuBarHeight: CGFloat,
        extraTolerance: CGFloat = 4
    ) -> Bool {
        guard mouseLocation.x >= screenFrame.minX && mouseLocation.x <= screenFrame.maxX else {
            return false
        }
        let barBottom = screenFrame.maxY - max(22, menuBarHeight) - extraTolerance
        let barTop = screenFrame.maxY + extraTolerance
        return mouseLocation.y >= barBottom && mouseLocation.y <= barTop
    }

    /// Returns true if opt-in hover-to-expand should arm a dwell timer for the current state.
    public static func shouldTriggerHoverExpand(
        isSuspended: Bool,
        hoverToExpandEnabled: Bool,
        separatorEnabled: Bool,
        isCollapsed: Bool,
        cursorInMenuBar: Bool
    ) -> Bool {
        !isSuspended && hoverToExpandEnabled && separatorEnabled && isCollapsed && cursorInMenuBar
    }
}
