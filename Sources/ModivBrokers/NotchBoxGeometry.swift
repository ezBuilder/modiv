import CoreGraphics
import Foundation
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Non-Notch Fallback & Multi-Display Placement

/// Presentation style for displays without a hardware notch (external monitors, older Macs).
public enum NotchFallbackStyle: String, Codable, Sendable, CaseIterable {
    /// Floating capsule pill centered below the menu bar.
    case floatingIsland
    /// Left or right screen-edge dock powered by `ShelfEdgeDockLayout`.
    case edgeDock
}

/// Which displays are allowed to host the Notch Box.
public enum NotchDisplayScope: String, Codable, Sendable, CaseIterable {
    /// Follow the display that currently contains the mouse pointer.
    case pointerScreen
    /// Restrict to built-in displays that have a physical notch (`safeAreaTop > 0`).
    case builtInNotchOnly
    /// Allow anchoring across all connected displays.
    case allDisplays
}

/// Resolved visual attachment style for a placement calculation.
public enum NotchBoxAnchorStyle: String, Codable, Sendable, Equatable {
    case notchAttached
    case floatingIsland
    case edgeDock
}

/// Pure, unit-testable snapshot of a display's geometry and notch status.
public struct NotchBoxScreenInfo: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let frame: CGRect
    public let visibleFrame: CGRect
    /// Matches `NSScreen.safeAreaInsets.top` (> 0 indicates a physical hardware notch).
    public let safeAreaTop: CGFloat
    public let notchWidth: CGFloat
    public let menuBarHeight: CGFloat
    public let isBuiltIn: Bool
    public let isFullscreenActive: Bool

    public var hasNotch: Bool { safeAreaTop > 0 }

    public init(
        id: String,
        frame: CGRect,
        visibleFrame: CGRect? = nil,
        safeAreaTop: CGFloat = 0,
        notchWidth: CGFloat = 0,
        menuBarHeight: CGFloat = 24,
        isBuiltIn: Bool = false,
        isFullscreenActive: Bool = false
    ) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame ?? frame
        self.safeAreaTop = max(0, safeAreaTop)
        self.notchWidth = max(0, notchWidth)
        self.menuBarHeight = max(20, menuBarHeight)
        self.isBuiltIn = isBuiltIn
        self.isFullscreenActive = isFullscreenActive
    }

    public var asShelfScreenBounds: ShelfScreenBounds {
        ShelfScreenBounds(id: id, frame: frame, visibleFrame: visibleFrame, hasNotch: hasNotch)
    }
}

/// Deterministic placement output for the Notch Box overlay panel.
public struct NotchBoxPlacement: Sendable, Equatable {
    public let frame: CGRect
    public let screenID: String?
    public let anchorStyle: NotchBoxAnchorStyle
    public let didFallbackScreen: Bool
    public let shouldHideForFullscreen: Bool
    public let orphanedScreenIDs: [String]

    public init(
        frame: CGRect,
        screenID: String?,
        anchorStyle: NotchBoxAnchorStyle,
        didFallbackScreen: Bool,
        shouldHideForFullscreen: Bool,
        orphanedScreenIDs: [String]
    ) {
        self.frame = frame
        self.screenID = screenID
        self.anchorStyle = anchorStyle
        self.didFallbackScreen = didFallbackScreen
        self.shouldHideForFullscreen = shouldHideForFullscreen
        self.orphanedScreenIDs = orphanedScreenIDs
    }
}

/// Pure geometry engine for Notch-attached, Floating Island Pill, and Edge Dock placement.
public enum NotchBoxGeometry {
    public static let floatingIslandTopGap: CGFloat = 8

    /// Returns display IDs that previously hosted a panel but are no longer connected.
    public static func reconcileOrphanedScreens(
        activeScreenIDs: Set<String>,
        currentScreens: [NotchBoxScreenInfo]
    ) -> [String] {
        let currentSet = Set(currentScreens.map(\.id))
        return activeScreenIDs.subtracting(currentSet).sorted()
    }

    /// Computes target screen, anchor style, fullscreen visibility, and frame.
    public static func computePlacement(
        screens: [NotchBoxScreenInfo],
        pointerLocation: CGPoint?,
        phase: NotchBoxPhase,
        panelSize: CGSize,
        scope: NotchDisplayScope = .pointerScreen,
        fallbackStyle: NotchFallbackStyle = .floatingIsland,
        edgeDockPreferences: ShelfEdgeDockPreferences = ShelfEdgeDockPreferences(),
        allowInFullscreen: Bool = false,
        preferredScreenID: String? = nil,
        activeScreenIDs: Set<String> = []
    ) -> NotchBoxPlacement {
        let orphans = reconcileOrphanedScreens(activeScreenIDs: activeScreenIDs, currentScreens: screens)
        let safeW = max(120, panelSize.width.isFinite ? panelSize.width : 468)
        let safeH = max(32, panelSize.height.isFinite ? panelSize.height : 248)

        guard !screens.isEmpty else {
            return NotchBoxPlacement(
                frame: CGRect(x: 0, y: 0, width: safeW, height: safeH),
                screenID: nil,
                anchorStyle: .floatingIsland,
                didFallbackScreen: preferredScreenID != nil,
                shouldHideForFullscreen: false,
                orphanedScreenIDs: orphans
            )
        }

        let selection = selectScreen(
            screens: screens,
            pointerLocation: pointerLocation,
            scope: scope,
            preferredScreenID: preferredScreenID
        )
        let target = selection.screen

        // Auto-hide in fullscreen unless explicitly allowed, or transient HUD/drag is active.
        let isTransientOverride = (phase == .compactHUD || phase == .dragReceive)
        let shouldHide = target.isFullscreenActive && !allowInFullscreen && !isTransientOverride

        // Determine attachment style based on `safeAreaTop > 0` and user fallback preference.
        let useEdgeDock = (edgeDockPreferences.enabled || (!target.hasNotch && fallbackStyle == .edgeDock))
            && (phase == .expanded || phase == .dragReceive)

        if useEdgeDock {
            var prefs = edgeDockPreferences
            prefs.enabled = true
            prefs.preferredScreenID = target.id
            let edgeResult = ShelfEdgeDockLayout.computeFrame(
                screens: screens.map(\.asShelfScreenBounds),
                panelSize: CGSize(width: safeW, height: safeH),
                preferences: prefs,
                fallbackScreenID: target.id
            )
            return NotchBoxPlacement(
                frame: edgeResult.frame,
                screenID: edgeResult.screenID,
                anchorStyle: .edgeDock,
                didFallbackScreen: selection.didFallback || edgeResult.didFallbackScreen,
                shouldHideForFullscreen: shouldHide,
                orphanedScreenIDs: orphans
            )
        }

        let anchorStyle: NotchBoxAnchorStyle = target.hasNotch ? .notchAttached : .floatingIsland
        let fittedW = min(safeW, max(120, target.visibleFrame.width - 16))
        let fittedH = min(safeH, max(32, target.visibleFrame.height - 16))
        let originX = (target.frame.midX - fittedW / 2.0).rounded()

        let originY: CGFloat
        if target.hasNotch {
            // Hug the physical notch flush to the top edge of the display.
            originY = (target.frame.maxY - fittedH).rounded()
        } else {
            // Floating Island Pill below the menu bar on non-notch displays.
            let topAnchor = min(target.visibleFrame.maxY, target.frame.maxY - target.menuBarHeight)
            originY = (topAnchor - fittedH - floatingIslandTopGap).rounded()
        }

        let clampedX = min(max(originX, target.frame.minX + 8), max(target.frame.minX + 8, target.frame.maxX - fittedW - 8))
        let clampedY = max(target.frame.minY + 8, originY)
        let frame = CGRect(x: clampedX.rounded(), y: clampedY.rounded(), width: fittedW.rounded(), height: fittedH.rounded())

        return NotchBoxPlacement(
            frame: frame,
            screenID: target.id,
            anchorStyle: anchorStyle,
            didFallbackScreen: selection.didFallback,
            shouldHideForFullscreen: shouldHide,
            orphanedScreenIDs: orphans
        )
    }

    private static func selectScreen(
        screens: [NotchBoxScreenInfo],
        pointerLocation: CGPoint?,
        scope: NotchDisplayScope,
        preferredScreenID: String?
    ) -> (screen: NotchBoxScreenInfo, didFallback: Bool) {
        switch scope {
        case .builtInNotchOnly:
            if let notchScreen = screens.first(where: { $0.hasNotch && $0.isBuiltIn }) ?? screens.first(where: { $0.hasNotch }) {
                return (notchScreen, false)
            }
            return (screens[0], true)

        case .pointerScreen:
            if let pt = pointerLocation, let hit = screens.first(where: { $0.frame.contains(pt) }) {
                return (hit, false)
            }
            if let preferredID = preferredScreenID, let matched = screens.first(where: { $0.id == preferredID }) {
                return (matched, false)
            }
            return (screens[0], preferredScreenID != nil)

        case .allDisplays:
            if let preferredID = preferredScreenID {
                if let matched = screens.first(where: { $0.id == preferredID }) {
                    return (matched, false)
                }
                if let pt = pointerLocation, let hit = screens.first(where: { $0.frame.contains(pt) }) {
                    return (hit, true)
                }
                return (screens[0], true)
            }
            if let pt = pointerLocation, let hit = screens.first(where: { $0.frame.contains(pt) }) {
                return (hit, false)
            }
            return (screens[0], false)
        }
    }

    #if canImport(AppKit)
    /// Snapshots all live `NSScreen` instances into pure `NotchBoxScreenInfo` structs.
    public static func liveScreens() -> [NotchBoxScreenInfo] {
        NSScreen.screens.map { screen in
            let safeTop: CGFloat
            let notchW: CGFloat
            if #available(macOS 12.0, *) {
                safeTop = screen.safeAreaInsets.top
                if safeTop > 0,
                   let left = screen.auxiliaryTopLeftArea,
                   let right = screen.auxiliaryTopRightArea {
                    notchW = max(0, screen.frame.width - left.width - right.width)
                } else {
                    notchW = 0
                }
            } else {
                safeTop = 0
                notchW = 0
            }
            let menuBarH = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
            let isBuiltIn: Bool
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                isBuiltIn = CGDisplayIsBuiltin(num.uint32Value) != 0
            } else {
                isBuiltIn = safeTop > 0
            }
            // Heuristic: avoid false-positive when user enables "Automatically hide and show the menu bar".
            // Treat as fullscreen only when BOTH top menu bar and bottom dock margins are absent (entire frame occupied)
            // and auto-hide menu bar preference is not active.
            let autoHideMenuBar = (UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["_HIHideMenuBar"] as? Bool) == true
            let isFullscreen = !autoHideMenuBar
                && (screen.visibleFrame.maxY >= screen.frame.maxY - 1)
                && (screen.visibleFrame.minY <= screen.frame.minY + 1)
                && (safeTop == 0)
            return NotchBoxScreenInfo(
                id: ShelfEdgeDockLayout.screenID(for: screen),
                frame: screen.frame,
                visibleFrame: screen.visibleFrame,
                safeAreaTop: safeTop,
                notchWidth: notchW,
                menuBarHeight: menuBarH,
                isBuiltIn: isBuiltIn,
                isFullscreenActive: isFullscreen
            )
        }
    }
    #endif
}
