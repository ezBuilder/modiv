import CoreGraphics
import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// Screen edge where the floating Notch & File Shelf panel can dock (Dropover-style).
public enum ShelfScreenEdge: String, Codable, Sendable, CaseIterable {
    case left
    case right
}

/// Pure screen geometry snapshot used so edge-dock placement stays deterministic and unit-testable.
public struct ShelfScreenBounds: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let frame: CGRect
    public let visibleFrame: CGRect
    public let hasNotch: Bool

    public init(
        id: String,
        frame: CGRect,
        visibleFrame: CGRect? = nil,
        hasNotch: Bool = false
    ) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame ?? frame
        self.hasNotch = hasNotch
    }
}

/// Persisted edge-dock preferences extracted from `ShelfSettings`.
public struct ShelfEdgeDockPreferences: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var edge: ShelfScreenEdge
    public var preferredScreenID: String?
    public var verticalFraction: Double

    public static let defaultVerticalFraction: Double = 0.5

    public init(
        enabled: Bool = false,
        edge: ShelfScreenEdge = .right,
        preferredScreenID: String? = nil,
        verticalFraction: Double = ShelfEdgeDockPreferences.defaultVerticalFraction
    ) {
        self.enabled = enabled
        self.edge = edge
        let trimmed = preferredScreenID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.preferredScreenID = (trimmed?.isEmpty == false) ? trimmed : nil
        self.verticalFraction = ShelfEdgeDockLayout.clampVerticalFraction(verticalFraction)
    }
}

/// Computed placement result for the floating shelf panel.
public struct ShelfEdgeDockPlacement: Sendable, Equatable {
    public let frame: CGRect
    public let screenID: String?
    public let isEdgeDocked: Bool
    public let edge: ShelfScreenEdge?
    public let didFallbackScreen: Bool

    public init(
        frame: CGRect,
        screenID: String?,
        isEdgeDocked: Bool,
        edge: ShelfScreenEdge?,
        didFallbackScreen: Bool
    ) {
        self.frame = frame
        self.screenID = screenID
        self.isEdgeDocked = isEdgeDocked
        self.edge = edge
        self.didFallbackScreen = didFallbackScreen
    }
}

/// Pure placement calculator for single-monitor, multi-monitor, display-disconnect, and multi-shelf scenarios.
public enum ShelfEdgeDockLayout {
    public static let defaultEdgeInset: CGFloat = 10
    public static let defaultShelfStackGap: CGFloat = 12

    public static func clampVerticalFraction(_ value: Double) -> Double {
        guard value.isFinite else { return ShelfEdgeDockPreferences.defaultVerticalFraction }
        return max(0.0, min(1.0, value))
    }

    public static func computeFrame(
        screens: [ShelfScreenBounds],
        panelSize: CGSize,
        preferences: ShelfEdgeDockPreferences,
        fallbackScreenID: String? = nil,
        activeShelfIndex: Int = 0,
        activeShelfCount: Int = 1,
        edgeInset: CGFloat = defaultEdgeInset,
        shelfStackGap: CGFloat = defaultShelfStackGap
    ) -> ShelfEdgeDockPlacement {
        let safeWidth = max(1, panelSize.width.isFinite ? panelSize.width : 468)
        let safeHeight = max(1, panelSize.height.isFinite ? panelSize.height : 248)
        let safeInset = max(0, edgeInset.isFinite ? edgeInset : defaultEdgeInset)

        guard !screens.isEmpty else {
            return ShelfEdgeDockPlacement(
                frame: CGRect(x: 0, y: 0, width: safeWidth, height: safeHeight),
                screenID: nil,
                isEdgeDocked: preferences.enabled,
                edge: preferences.enabled ? preferences.edge : nil,
                didFallbackScreen: preferences.preferredScreenID != nil
            )
        }

        let targetScreen: ShelfScreenBounds
        let didFallbackScreen: Bool
        if let preferredID = preferences.preferredScreenID,
           let matched = screens.first(where: { $0.id == preferredID }) {
            targetScreen = matched
            didFallbackScreen = false
        } else if let fallbackID = fallbackScreenID,
                  let fallback = screens.first(where: { $0.id == fallbackID }) {
            targetScreen = fallback
            didFallbackScreen = preferences.preferredScreenID != nil
        } else {
            targetScreen = screens[0]
            didFallbackScreen = preferences.preferredScreenID != nil
        }

        let visible = normalizedVisibleFrame(for: targetScreen)
        let fittedWidth = min(safeWidth, max(1, visible.width - min(safeInset * 2, visible.width * 0.25)))
        let fittedHeight = min(safeHeight, max(1, visible.height - min(safeInset * 2, visible.height * 0.25)))

        if !preferences.enabled {
            let rawX = targetScreen.frame.midX - fittedWidth / 2.0
            let topGap: CGFloat = targetScreen.hasNotch ? 0 : 6
            let rawY = targetScreen.frame.maxY - fittedHeight - topGap
            let clamped = clampFrame(
                CGRect(x: rawX, y: rawY, width: fittedWidth, height: fittedHeight),
                inside: visible
            )
            return ShelfEdgeDockPlacement(
                frame: clamped,
                screenID: targetScreen.id,
                isEdgeDocked: false,
                edge: nil,
                didFallbackScreen: didFallbackScreen
            )
        }

        let rawX: CGFloat
        switch preferences.edge {
        case .left:
            rawX = visible.minX + safeInset
        case .right:
            rawX = visible.maxX - fittedWidth - safeInset
        }

        let minY = visible.minY + safeInset
        let maxY = max(minY, visible.maxY - fittedHeight - safeInset)
        let usableRange = max(0, maxY - minY)
        let fraction = CGFloat(clampVerticalFraction(preferences.verticalFraction))
        var rawY = minY + usableRange * fraction

        // Keep stacked multi-shelf offsets cleanly inside the active display's visible bounds.
        if activeShelfCount > 1 && activeShelfIndex > 0 {
            let safeGap = max(0, shelfStackGap.isFinite ? shelfStackGap : defaultShelfStackGap)
            let clampedIndex = min(activeShelfIndex, activeShelfCount - 1)
            let offset = CGFloat(clampedIndex) * (fittedHeight + safeGap)
            rawY = rawY - offset
        }

        let clamped = clampFrame(
            CGRect(x: rawX, y: rawY, width: fittedWidth, height: fittedHeight),
            inside: visible
        )
        return ShelfEdgeDockPlacement(
            frame: clamped,
            screenID: targetScreen.id,
            isEdgeDocked: true,
            edge: preferences.edge,
            didFallbackScreen: didFallbackScreen
        )
    }

    private static func normalizedVisibleFrame(for screen: ShelfScreenBounds) -> CGRect {
        let base = screen.visibleFrame
        guard base.width > 0, base.height > 0, base.origin.x.isFinite, base.origin.y.isFinite else {
            return screen.frame
        }
        return base
    }

    private static func clampFrame(_ rect: CGRect, inside bounds: CGRect) -> CGRect {
        let width = min(max(1, rect.width), max(1, bounds.width))
        let height = min(max(1, rect.height), max(1, bounds.height))
        let maxOriginX = max(bounds.minX, bounds.maxX - width)
        let maxOriginY = max(bounds.minY, bounds.maxY - height)
        let x = min(max(rect.origin.x, bounds.minX), maxOriginX).rounded()
        let y = min(max(rect.origin.y, bounds.minY), maxOriginY).rounded()
        return CGRect(x: x, y: y, width: width.rounded(), height: height.rounded())
    }

    #if canImport(AppKit)
    public static func screenID(for screen: NSScreen) -> String {
        if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return "display-\(number.uint32Value)"
        }
        let originX = Int(screen.frame.origin.x.rounded())
        let originY = Int(screen.frame.origin.y.rounded())
        let width = Int(screen.frame.width.rounded())
        let height = Int(screen.frame.height.rounded())
        return "\(screen.localizedName)-\(originX)x\(originY)-\(width)x\(height)"
    }

    public static func screenBounds(for screen: NSScreen) -> ShelfScreenBounds {
        let hasNotch: Bool
        if #available(macOS 12.0, *) {
            hasNotch = screen.safeAreaInsets.top > 0
        } else {
            hasNotch = false
        }
        return ShelfScreenBounds(
            id: screenID(for: screen),
            frame: screen.frame,
            visibleFrame: screen.visibleFrame,
            hasNotch: hasNotch
        )
    }
    #endif
}
