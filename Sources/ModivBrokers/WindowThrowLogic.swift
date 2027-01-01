import CoreGraphics
import Foundation

// MARK: - Window Throw Models (Pure Swift, No AppKit Dependency)

public enum WindowThrowDirectionCount: Int, Codable, Sendable, CaseIterable, Identifiable {
    case eight = 8
    case sixteen = 16

    public var id: Int { rawValue }

    public var sectorWidthDeg: Double {
        360.0 / Double(rawValue)
    }
}

public enum WindowThrowTrigger: String, Codable, Sendable, CaseIterable, Identifiable {
    case controlOptionShift
    case commandControl
    case optionShift

    public var id: String { rawValue }

    public var displaySymbols: String {
        switch self {
        case .controlOptionShift: return "⌃⌥⇧"
        case .commandControl: return "⌃⌘"
        case .optionShift: return "⌥⇧"
        }
    }

    public var localizationKey: String {
        switch self {
        case .controlOptionShift: return "window.switcher.throw_trigger_ctrl_opt_shift"
        case .commandControl: return "window.switcher.throw_trigger_cmd_ctrl"
        case .optionShift: return "window.switcher.throw_trigger_opt_shift"
        }
    }

    public func matches(flags: CGEventFlags) -> Bool {
        let ctrl = flags.contains(.maskControl)
        let opt = flags.contains(.maskAlternate)
        let shift = flags.contains(.maskShift)
        let cmd = flags.contains(.maskCommand)
        switch self {
        case .controlOptionShift:
            return ctrl && opt && shift && !cmd
        case .commandControl:
            return cmd && ctrl && !opt && !shift
        case .optionShift:
            return opt && shift && !ctrl && !cmd
        }
    }
}

public struct WindowThrowSector: Identifiable, Sendable, Equatable {
    public let index: Int
    public let preset: String
    public let centerAngleDeg: Double
    public var id: String { "\(index):\(preset)" }

    public init(index: Int, preset: String, centerAngleDeg: Double) {
        self.index = index
        self.preset = preset
        self.centerAngleDeg = centerAngleDeg
    }
}

public struct WindowThrowResolution: Sendable, Equatable {
    public let preset: String
    public let sectorIndex: Int?
    public let angleDegrees: Double
    public let distance: CGFloat
    public let isCenterZone: Bool
    public let directionCount: WindowThrowDirectionCount

    public init(
        preset: String,
        sectorIndex: Int?,
        angleDegrees: Double,
        distance: CGFloat,
        isCenterZone: Bool,
        directionCount: WindowThrowDirectionCount
    ) {
        self.preset = preset
        self.sectorIndex = sectorIndex
        self.angleDegrees = angleDegrees
        self.distance = distance
        self.isCenterZone = isCenterZone
        self.directionCount = directionCount
    }
}

// MARK: - Angle Resolver (Up to 16 Directions, Dead Zone, Hysteresis)

public enum WindowThrowAngleResolver {
    public static let eightSectors: [WindowThrowSector] = [
        WindowThrowSector(index: 0, preset: "right", centerAngleDeg: 0.0),
        WindowThrowSector(index: 1, preset: "top_right", centerAngleDeg: 45.0),
        WindowThrowSector(index: 2, preset: "top", centerAngleDeg: 90.0),
        WindowThrowSector(index: 3, preset: "top_left", centerAngleDeg: 135.0),
        WindowThrowSector(index: 4, preset: "left", centerAngleDeg: 180.0),
        WindowThrowSector(index: 5, preset: "bottom_left", centerAngleDeg: 225.0),
        WindowThrowSector(index: 6, preset: "bottom", centerAngleDeg: 270.0),
        WindowThrowSector(index: 7, preset: "bottom_right", centerAngleDeg: 315.0)
    ]

    public static let sixteenSectors: [WindowThrowSector] = [
        WindowThrowSector(index: 0, preset: "right", centerAngleDeg: 0.0),
        WindowThrowSector(index: 1, preset: "right_two_thirds", centerAngleDeg: 22.5),
        WindowThrowSector(index: 2, preset: "top_right", centerAngleDeg: 45.0),
        WindowThrowSector(index: 3, preset: "top_two_thirds", centerAngleDeg: 67.5),
        WindowThrowSector(index: 4, preset: "top", centerAngleDeg: 90.0),
        WindowThrowSector(index: 5, preset: "top_third", centerAngleDeg: 112.5),
        WindowThrowSector(index: 6, preset: "top_left", centerAngleDeg: 135.0),
        WindowThrowSector(index: 7, preset: "left_two_thirds", centerAngleDeg: 157.5),
        WindowThrowSector(index: 8, preset: "left", centerAngleDeg: 180.0),
        WindowThrowSector(index: 9, preset: "left_third", centerAngleDeg: 202.5),
        WindowThrowSector(index: 10, preset: "bottom_left", centerAngleDeg: 225.0),
        WindowThrowSector(index: 11, preset: "bottom_third", centerAngleDeg: 247.5),
        WindowThrowSector(index: 12, preset: "bottom", centerAngleDeg: 270.0),
        WindowThrowSector(index: 13, preset: "bottom_two_thirds", centerAngleDeg: 292.5),
        WindowThrowSector(index: 14, preset: "bottom_right", centerAngleDeg: 315.0),
        WindowThrowSector(index: 15, preset: "right_third", centerAngleDeg: 337.5)
    ]

    public static func sectors(for count: WindowThrowDirectionCount) -> [WindowThrowSector] {
        count == .sixteen ? sixteenSectors : eightSectors
    }

    public static func angularDistanceDeg(_ a: Double, _ b: Double) -> Double {
        let diff = abs(a - b).truncatingRemainder(dividingBy: 360.0)
        return min(diff, 360.0 - diff)
    }

    public static func resolve(
        origin: CGPoint,
        cursor: CGPoint,
        directionCount: WindowThrowDirectionCount = .sixteen,
        deadZone: CGFloat = 28,
        hysteresisDeg: Double = 4.0,
        previousSectorIndex: Int? = nil,
        yDownCoordinate: Bool = false
    ) -> WindowThrowResolution {
        let dx = Double(cursor.x - origin.x)
        let rawDy = Double(cursor.y - origin.y)
        let dy = yDownCoordinate ? -rawDy : rawDy
        let dist = CGFloat(hypot(dx, dy))

        if dist < max(0, deadZone) {
            return WindowThrowResolution(
                preset: "maximize",
                sectorIndex: nil,
                angleDegrees: 0,
                distance: dist,
                isCenterZone: true,
                directionCount: directionCount
            )
        }

        var deg = atan2(dy, dx) * 180.0 / .pi
        if deg < 0 { deg += 360.0 }

        let table = sectors(for: directionCount)
        let halfWidth = directionCount.sectorWidthDeg / 2.0
        let clampedHysteresis = max(0.0, min(halfWidth * 0.45, hysteresisDeg))

        if let prevIdx = previousSectorIndex, table.indices.contains(prevIdx) {
            let prev = table[prevIdx]
            if angularDistanceDeg(deg, prev.centerAngleDeg) <= halfWidth + clampedHysteresis {
                return WindowThrowResolution(
                    preset: prev.preset,
                    sectorIndex: prev.index,
                    angleDegrees: deg,
                    distance: dist,
                    isCenterZone: false,
                    directionCount: directionCount
                )
            }
        }

        let width = directionCount.sectorWidthDeg
        let rawIndex = Int(((deg + halfWidth).truncatingRemainder(dividingBy: 360.0)) / width)
        let idx = max(0, min(table.count - 1, rawIndex))
        let sector = table[idx]
        return WindowThrowResolution(
            preset: sector.preset,
            sectorIndex: sector.index,
            angleDegrees: deg,
            distance: dist,
            isCenterZone: false,
            directionCount: directionCount
        )
    }
}

// MARK: - State Machine (idle -> armed/preview -> commit/cancel)

public enum WindowThrowState: Sendable, Equatable {
    case idle
    case armed(origin: CGPoint, displayIndex: Int?)
    case preview(origin: CGPoint, cursor: CGPoint, displayIndex: Int?, resolution: WindowThrowResolution)
}

public enum WindowThrowEvent: Sendable, Equatable {
    case triggerDown(cursor: CGPoint, displayIndex: Int?)
    case pointerMoved(cursor: CGPoint, displayIndex: Int?)
    case escapePressed
    case triggerReleased
    case appDeactivated
}

public enum WindowThrowEffect: Sendable, Equatable {
    case none
    case showPreview(origin: CGPoint, cursor: CGPoint, displayIndex: Int?, resolution: WindowThrowResolution)
    case commit(preset: String, displayIndex: Int?)
    case cancel
}

public struct WindowThrowStateMachine: Sendable {
    public private(set) var state: WindowThrowState = .idle
    public private(set) var isSuppressedUntilRelease: Bool = false

    public var directionCount: WindowThrowDirectionCount
    public var deadZone: CGFloat
    public var hysteresisDeg: Double

    public init(
        directionCount: WindowThrowDirectionCount = .sixteen,
        deadZone: CGFloat = 28,
        hysteresisDeg: Double = 4.0
    ) {
        self.directionCount = directionCount
        self.deadZone = deadZone
        self.hysteresisDeg = hysteresisDeg
    }

    public mutating func handle(_ event: WindowThrowEvent) -> WindowThrowEffect {
        switch event {
        case .triggerDown(let cursor, let displayIndex):
            guard !isSuppressedUntilRelease, case .idle = state else { return .none }
            state = .armed(origin: cursor, displayIndex: displayIndex)
            let res = WindowThrowAngleResolver.resolve(
                origin: cursor,
                cursor: cursor,
                directionCount: directionCount,
                deadZone: deadZone,
                hysteresisDeg: hysteresisDeg
            )
            return .showPreview(origin: cursor, cursor: cursor, displayIndex: displayIndex, resolution: res)

        case .pointerMoved(let cursor, let displayIndex):
            switch state {
            case .idle:
                return .none
            case .armed(let origin, let originDisplay):
                let resolvedDisplay = displayIndex ?? originDisplay
                let res = WindowThrowAngleResolver.resolve(
                    origin: origin,
                    cursor: cursor,
                    directionCount: directionCount,
                    deadZone: deadZone,
                    hysteresisDeg: hysteresisDeg
                )
                state = .preview(origin: origin, cursor: cursor, displayIndex: resolvedDisplay, resolution: res)
                return .showPreview(origin: origin, cursor: cursor, displayIndex: resolvedDisplay, resolution: res)
            case .preview(let origin, _, let prevDisplay, let prevRes):
                let resolvedDisplay = displayIndex ?? prevDisplay
                let res = WindowThrowAngleResolver.resolve(
                    origin: origin,
                    cursor: cursor,
                    directionCount: directionCount,
                    deadZone: deadZone,
                    hysteresisDeg: hysteresisDeg,
                    previousSectorIndex: prevRes.sectorIndex
                )
                state = .preview(origin: origin, cursor: cursor, displayIndex: resolvedDisplay, resolution: res)
                return .showPreview(origin: origin, cursor: cursor, displayIndex: resolvedDisplay, resolution: res)
            }

        case .escapePressed:
            switch state {
            case .idle:
                return .none
            case .armed, .preview:
                state = .idle
                isSuppressedUntilRelease = true
                return .cancel
            }

        case .triggerReleased:
            defer {
                state = .idle
                isSuppressedUntilRelease = false
            }
            guard !isSuppressedUntilRelease else { return .none }
            switch state {
            case .idle:
                return .none
            case .armed(_, let displayIndex):
                return .commit(preset: "maximize", displayIndex: displayIndex)
            case .preview(_, _, let displayIndex, let res):
                return .commit(preset: res.preset, displayIndex: displayIndex)
            }

        case .appDeactivated:
            switch state {
            case .idle:
                isSuppressedUntilRelease = false
                return .none
            case .armed, .preview:
                state = .idle
                isSuppressedUntilRelease = false
                return .cancel
            }
        }
    }
}

// MARK: - Existing Shortcut Conflict Checker

public enum WindowThrowShortcutConflict: String, Sendable, Equatable, Identifiable {
    case globalSnapShortcut
    case moveMonitorShortcut
    case altTabSwitcher
    case loopRadialTrigger

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .globalSnapShortcut: return "⌃⌥ Snap"
        case .moveMonitorShortcut: return "⌃⌥⌘ Monitor Move"
        case .altTabSwitcher: return "⌥Tab Switcher"
        case .loopRadialTrigger: return "Loop Radial"
        }
    }
}

public enum WindowThrowConflictChecker {
    public static func conflicts(
        for trigger: WindowThrowTrigger,
        settings: WindowSwitcherSettings
    ) -> [WindowThrowShortcutConflict] {
        var found: [WindowThrowShortcutConflict] = []

        if settings.altTabEnabled && trigger == .optionShift {
            found.append(.altTabSwitcher)
        }

        if settings.loopRadialEnabled {
            switch (trigger, settings.loopTriggerKey) {
            case (.controlOptionShift, .option),
                 (.controlOptionShift, .control):
                found.append(.loopRadialTrigger)
            default:
                break
            }
        }

        if settings.globalShortcutsEnabled && trigger == .controlOptionShift {
            // Note: resolveGlobalSnapShortcut requires !hasShift, so no hard conflict unless modifier overlaps.
            _ = WindowThrowShortcutConflict.globalSnapShortcut
        }

        return found
    }
}
