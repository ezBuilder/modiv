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
    /// Exact physical notch bounds in global AppKit coordinates (`x = auxLeft.maxX`,
    /// `y = frame.maxY - safeAreaTop`, `width = auxRight.minX - auxLeft.maxX`, `height = safeAreaTop`).
    public let notchRect: CGRect?
    public let menuBarHeight: CGFloat
    public let backingScaleFactor: CGFloat
    public let isBuiltIn: Bool
    public let isFullscreenActive: Bool

    public var hasNotch: Bool { safeAreaTop > 0 }

    public init(
        id: String,
        frame: CGRect,
        visibleFrame: CGRect? = nil,
        safeAreaTop: CGFloat = 0,
        notchWidth: CGFloat = 0,
        notchRect: CGRect? = nil,
        menuBarHeight: CGFloat = 24,
        backingScaleFactor: CGFloat = 2.0,
        isBuiltIn: Bool = false,
        isFullscreenActive: Bool = false
    ) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame ?? frame
        self.safeAreaTop = max(0, safeAreaTop)
        let resolvedNotchWidth = max(0, notchWidth)
        self.notchWidth = resolvedNotchWidth
        if let notchRect {
            self.notchRect = notchRect
        } else if safeAreaTop > 0, resolvedNotchWidth > 0 {
            self.notchRect = CGRect(
                x: (frame.midX - resolvedNotchWidth / 2.0).rounded(),
                y: frame.maxY - safeAreaTop,
                width: resolvedNotchWidth,
                height: safeAreaTop
            )
        } else {
            self.notchRect = nil
        }
        self.menuBarHeight = max(20, menuBarHeight)
        self.backingScaleFactor = max(1.0, backingScaleFactor)
        self.isBuiltIn = isBuiltIn
        self.isFullscreenActive = isFullscreenActive
    }

    public var asShelfScreenBounds: ShelfScreenBounds {
        ShelfScreenBounds(id: id, frame: frame, visibleFrame: visibleFrame, hasNotch: hasNotch)
    }
}

/// Complete top-flush surface geometry for a single-canvas Notch Box panel (both hardware notch
/// and external-monitor virtual notch).
public struct NotchSurfaceMetrics: Sendable, Equatable {
    public let screenID: String
    public let screenFrame: CGRect
    public let isHardwareNotch: Bool
    /// Exact physical cutout rect (or centered virtual notch rect on non-notch displays),
    /// always flush with `screenFrame.maxY`.
    public let notchRect: CGRect
    /// Height reserved at the top for the physical camera cutout (0 on virtual notch displays).
    public let notchInsetHeight: CGFloat
    public let wingWidth: CGFloat
    /// Bare idle housing rect flush to `screenFrame.maxY`.
    public let idleBody: CGRect
    /// Idle housing + two slim status/media wings flush to `screenFrame.maxY`.
    public let idleWingBody: CGRect
    /// Hover-peek / drag-receive widened pill flush to `screenFrame.maxY`.
    public let peekBody: CGRect
    /// Expanded card rect flush to `screenFrame.maxY` (grows downward below the notch).
    public let expandedBody: CGRect
    /// Single fixed NSPanel canvas frame with horizontal flare + bottom shadow headroom.
    public let canvasFrame: CGRect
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
        } else if phase == .idlePill {
            // Top-center virtual notch on external/non-notch displays: flush to the top center
            // in the empty middle span of the menu bar.
            originY = (target.frame.maxY - fittedH).rounded()
        } else {
            // Floating Island Pill below the menu bar on non-notch displays when peeking or expanded.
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

    /// Computes single-canvas top-flush Notch Box metrics for both hardware-notch MacBooks
    /// and non-notch external monitors (virtual notch centered in the menu bar).
    public static func computeSurfaceMetrics(
        screen: NotchBoxScreenInfo,
        expandedContentSize: CGSize,
        statusAreaMinX: CGFloat? = nil,
        simulateHardwareNotch: Bool = false
    ) -> NotchSurfaceMetrics {
        let menuBarH = max(24, screen.menuBarHeight)
        let hardwareNotch = screen.notchRect
        let isHardware = hardwareNotch != nil || simulateHardwareNotch

        // Synthetic virtual notch for non-notch external displays: centered in the menu bar,
        // scaled proportionally to screen width, and shifted left only if needed to avoid status items.
        let syntheticWidth = min(196, max(124, (screen.frame.width * 0.10).rounded()))
        let defaultWing: CGFloat = 52
        let statusClearance: CGFloat = 12
        var syntheticX = (screen.frame.midX - syntheticWidth / 2.0).rounded()
        if hardwareNotch == nil,
           let statusMinX = statusAreaMinX,
           statusMinX > screen.frame.minX,
           statusMinX < screen.frame.maxX {
            let rightLimit = statusMinX - statusClearance
            let maxIdleRight = syntheticX + syntheticWidth + defaultWing
            if maxIdleRight > rightLimit {
                syntheticX = max(screen.frame.minX + 8 + defaultWing, (rightLimit - syntheticWidth - defaultWing).rounded())
            }
        }
        let syntheticNotch = CGRect(
            x: syntheticX,
            y: screen.frame.maxY - menuBarH,
            width: syntheticWidth,
            height: menuBarH
        )
        let notchRect = hardwareNotch ?? syntheticNotch
        let notchInsetH: CGFloat = isHardware ? notchRect.height : 0

        let wingWidth: CGFloat
        if isHardware {
            wingWidth = 62
        } else {
            let maxStripW = max(notchRect.width + 52, screen.frame.width * 0.18)
            let desiredW = min(notchRect.width + defaultWing * 2, maxStripW)
            wingWidth = max(26, ((desiredW - notchRect.width) / 2.0).rounded())
        }

        let idleBody = CGRect(
            x: notchRect.minX,
            y: screen.frame.maxY - notchRect.height,
            width: notchRect.width,
            height: notchRect.height
        )
        let idleWingBody = CGRect(
            x: notchRect.minX - wingWidth,
            y: screen.frame.maxY - notchRect.height,
            width: notchRect.width + wingWidth * 2,
            height: notchRect.height
        )

        let peekW = min(screen.frame.width - 24, max(idleWingBody.width + 24, 336))
        let peekH = max(notchRect.height + 6, 40)
        let peekX = min(
            max(screen.frame.minX + 12, (notchRect.midX - peekW / 2.0).rounded()),
            max(screen.frame.minX + 12, screen.frame.maxX - 12 - peekW)
        )
        let peekBody = CGRect(
            x: peekX,
            y: screen.frame.maxY - peekH,
            width: peekW,
            height: peekH
        )

        let expW = min(screen.frame.width - 24, max(expandedContentSize.width, notchRect.width + 120))
        let expH = min(screen.frame.height - 48, expandedContentSize.height + notchInsetH)
        let expX = min(
            max(screen.frame.minX + 12, (notchRect.midX - expW / 2.0).rounded()),
            max(screen.frame.minX + 12, screen.frame.maxX - 12 - expW)
        )
        let expandedBody = CGRect(
            x: expX,
            y: screen.frame.maxY - expH,
            width: expW,
            height: expH
        )

        // Single fixed canvas: enough horizontal room for concave top flares + drop shadow,
        // top edge pinned EXACTLY to `screen.frame.maxY` (zero menu-bar clipping).
        let flareAndShadowPadX: CGFloat = 36
        let shadowPadBottom: CGFloat = 36
        let unionBodies = expandedBody.union(peekBody).union(idleWingBody)
        let canvasMinX = max(screen.frame.minX, (unionBodies.minX - flareAndShadowPadX).rounded())
        let canvasMaxX = min(screen.frame.maxX, (unionBodies.maxX + flareAndShadowPadX).rounded())
        let canvasMinY = max(screen.frame.minY, (unionBodies.minY - shadowPadBottom).rounded())
        let canvasFrame = CGRect(
            x: canvasMinX,
            y: canvasMinY,
            width: max(unionBodies.width, canvasMaxX - canvasMinX),
            height: screen.frame.maxY - canvasMinY
        )

        return NotchSurfaceMetrics(
            screenID: screen.id,
            screenFrame: screen.frame,
            isHardwareNotch: isHardware,
            notchRect: notchRect,
            notchInsetHeight: notchInsetH,
            wingWidth: wingWidth,
            idleBody: idleBody,
            idleWingBody: idleWingBody,
            peekBody: peekBody,
            expandedBody: expandedBody,
            canvasFrame: canvasFrame
        )
    }

    /// Computes the horizontal and vertical trigger hit-zone for the hardware notch
    /// (or top-center virtual notch on external monitors).
    public static func topHitZone(
        for screen: NotchBoxScreenInfo,
        isDragging: Bool = false
    ) -> CGRect {
        let metrics = computeSurfaceMetrics(
            screen: screen,
            expandedContentSize: CGSize(width: 484, height: 286)
        )
        let baseRect = metrics.idleWingBody
        let padX: CGFloat = isDragging ? 48 : 12
        let padBottom: CGFloat = isDragging ? 28 : 4
        let width = baseRect.width + padX * 2
        let height = baseRect.height + padBottom
        let originX = (baseRect.midX - width / 2.0).rounded()
        let originY = (screen.frame.maxY - height).rounded()
        return CGRect(x: originX, y: originY, width: width.rounded(), height: height.rounded())
    }

    /// Evaluates whether a global screen point is inside the notch/virtual-notch hover or drag band.
    public static func hitTestTopBand(
        point: CGPoint,
        screen: NotchBoxScreenInfo,
        guardPt: CGFloat = 2.0,
        isDragging: Bool = false
    ) -> (isInside: Bool, depthFromTop: CGFloat, notchHeight: CGFloat) {
        let zone = topHitZone(for: screen, isDragging: isDragging)
        let notchH = screen.hasNotch ? max(32, screen.safeAreaTop) : max(26, screen.menuBarHeight)
        let depthFromTop = max(0, screen.frame.maxY - point.y)
        let horizontalOK = point.x >= zone.minX && point.x <= zone.maxX
        let maxDepth = isDragging ? (zone.height + 12) : (notchH + guardPt)
        let verticalOK = point.y <= screen.frame.maxY && depthFromTop <= maxDepth
        return (horizontalOK && verticalOK, depthFromTop, notchH)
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
            let exactNotchRect: CGRect?
            if #available(macOS 12.0, *) {
                safeTop = screen.safeAreaInsets.top
                if safeTop > 0,
                   let left = screen.auxiliaryTopLeftArea,
                   let right = screen.auxiliaryTopRightArea {
                    let measuredW = max(0, right.minX - left.maxX)
                    notchW = measuredW
                    exactNotchRect = CGRect(
                        x: left.maxX,
                        y: screen.frame.maxY - safeTop,
                        width: measuredW,
                        height: safeTop
                    )
                } else {
                    notchW = 0
                    exactNotchRect = nil
                }
            } else {
                safeTop = 0
                notchW = 0
                exactNotchRect = nil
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
                notchRect: exactNotchRect,
                menuBarHeight: menuBarH,
                backingScaleFactor: screen.backingScaleFactor,
                isBuiltIn: isBuiltIn,
                isFullscreenActive: isFullscreen
            )
        }
    }
    #endif
}
