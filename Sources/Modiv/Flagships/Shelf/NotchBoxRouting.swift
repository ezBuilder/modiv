import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - N383 Ring / Deck / Pane Integration Contract

/// Unified surface route shared between the Notch Box (`N385`) and Action Ring / Hub (`N383`).
/// All surfaces coordinate through `OverlayPanelManager.shared` to avoid overlapping panels.
public enum NotchBoxSurfaceRoute: Sendable, Equatable {
    case notchShelf
    case notchMedia
    case notchIceBar(preferDeck: Bool?)
    case compactHUD(NotchHUDNotification)
    case externalRing(anchor: CGPoint)
    case dismissAll
}

/// Optional delegate hook that N383's Ring/Deck/Pane coordinator can attach to `NotchOverlayController.shared`
/// so all entry points share one overlay manager without tight file coupling.
@MainActor
public protocol NotchBoxExternalRouteDelegate: AnyObject {
    /// Called right before the Notch Box takes ownership of `OverlayPanelManager.shared` (`.notchHub`).
    /// Return `true` if the delegate handled/intercepted the route externally.
    func notchBoxWillRoute(_ route: NotchBoxSurfaceRoute) -> Bool

    /// Called when the Notch Box is dismissed so paired surfaces (e.g. Ring) can stay in sync.
    func notchBoxDidDismiss()
}

/// Lightweight on-demand Quick Peek telemetry snapshot (captured only on hover/expand, zero idle polling).
public struct NotchBoxQuickPeekSnapshot: Sendable, Equatable {
    public let cpuPercent: Int
    public let memoryPercent: Int
    public let batteryPercent: Int?
    public let isCharging: Bool
    public let keepAwakeActive: Bool

    public init(
        cpuPercent: Int = 0,
        memoryPercent: Int = 0,
        batteryPercent: Int? = nil,
        isCharging: Bool = false,
        keepAwakeActive: Bool = false
    ) {
        self.cpuPercent = max(0, min(100, cpuPercent))
        self.memoryPercent = max(0, min(100, memoryPercent))
        self.batteryPercent = batteryPercent.map { max(0, min(100, $0)) }
        self.isCharging = isCharging
        self.keepAwakeActive = keepAwakeActive
    }

    public static func captureOnDemand() -> NotchBoxQuickPeekSnapshot {
        let mach = MachTelemetryBroker.shared.snapshot()
        let power = PowerBroker.shared.snapshot()
        let keepAwake = PowerBroker.shared.isKeepAwakeActive()
        let cpu = Int(mach.cpuPercent.rounded())
        let mem = mach.memoryTotalGB > 0
            ? Int(((mach.memoryUsedGB / mach.memoryTotalGB) * 100.0).rounded())
            : 0
        let bat = power.hasBattery ? power.percentage : nil
        return NotchBoxQuickPeekSnapshot(
            cpuPercent: cpu,
            memoryPercent: mem,
            batteryPercent: bat,
            isCharging: power.isCharging,
            keepAwakeActive: keepAwake
        )
    }
}

/// Lightweight recent clipboard preview item shown inside the expanded Notch Shelf.
public struct NotchQuickClipboardItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let preview: String
    public let iconSymbol: String

    public init(id: String, title: String, preview: String, iconSymbol: String) {
        self.id = id
        self.title = title
        self.preview = preview
        self.iconSymbol = iconSymbol
    }
}

extension NotchOverlayMode {
    var asBoxTab: NotchBoxTab {
        switch self {
        case .shelf: return .shelf
        case .media: return .media
        case .quick: return .shelf
        case .iceBar: return .iceBar
        }
    }

    static func from(_ tab: NotchBoxTab) -> NotchOverlayMode {
        switch tab {
        case .shelf: return .shelf
        case .media: return .media
        case .iceBar: return .iceBar
        }
    }
}
