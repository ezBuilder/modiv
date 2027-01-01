import CoreGraphics
import Foundation

// MARK: - Presenter, Focus Dimming & KeyCastr Models (HazeOver + Presentify + KeyCastr Replacement)

public enum DimTonePreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case midnight
    case obsidian
    case warm

    public var id: String { rawValue }

    public var localizationKey: String {
        "presenter.dim.tone.\(rawValue)"
    }

    public var titleKo: String {
        switch self {
        case .midnight: return "미드나잇 블루"
        case .obsidian: return "옵시디언 블랙"
        case .warm: return "웜 앰버"
        }
    }
}

public enum DimAppearanceMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case light
    case dark

    public var id: String { rawValue }

    public var localizationKey: String {
        "presenter.dim.appearance.\(rawValue)"
    }

    public static func current(isDarkMode: Bool) -> DimAppearanceMode {
        isDarkMode ? .dark : .light
    }
}

public enum KeycastPosition: String, Codable, CaseIterable, Sendable, Identifiable {
    case bottomCenter
    case bottomRight
    case topRight

    public var id: String { rawValue }

    public var localizationKey: String {
        "presenter.keycast.pos.\(rawValue)"
    }

    public var titleKo: String {
        switch self {
        case .bottomCenter: return "하단 중앙"
        case .bottomRight: return "우측 하단"
        case .topRight: return "우측 상단"
        }
    }
}

public enum AnnotationToolKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case freehand
    case arrow
    case rect

    public var id: String { rawValue }

    public var localizationKey: String {
        "presenter.annotation.tool.\(rawValue)"
    }

    public var titleKo: String {
        switch self {
        case .freehand: return "자유 펜"
        case .arrow: return "화살표"
        case .rect: return "사각형"
        }
    }
}

public struct PresenterSettings: Codable, Sendable, Equatable {
    public var dimEnabled: Bool
    public var dimOpacity: Double
    public var dimTone: DimTonePreset
    public var dimLightOpacity: Double
    public var dimLightTone: DimTonePreset
    public var dimDarkOpacity: Double
    public var dimDarkTone: DimTonePreset
    public var dimFnHoldPauseEnabled: Bool
    public var dimExcludedBundleIDs: [String]
    public var keycasterEnabled: Bool
    public var keycasterPosition: KeycastPosition
    public var keycasterShortcutsOnly: Bool
    public var annotationColorHex: String
    public var annotationWidth: Double
    public var annotationTool: AnnotationToolKind
    public var annotationAutoFadeEnabled: Bool
    public var annotationAutoFadeSeconds: Double
    public var spotlightEnabled: Bool
    public var spotlightRadius: Double

    public init(
        dimEnabled: Bool = false,
        dimOpacity: Double = 0.45,
        dimTone: DimTonePreset = .midnight,
        dimLightOpacity: Double? = nil,
        dimLightTone: DimTonePreset? = nil,
        dimDarkOpacity: Double? = nil,
        dimDarkTone: DimTonePreset? = nil,
        dimFnHoldPauseEnabled: Bool = false,
        dimExcludedBundleIDs: [String] = [],
        keycasterEnabled: Bool = false,
        keycasterPosition: KeycastPosition = .bottomCenter,
        keycasterShortcutsOnly: Bool = true,
        annotationColorHex: String = "#2563EB",
        annotationWidth: Double = 4.0,
        annotationTool: AnnotationToolKind = .freehand,
        annotationAutoFadeEnabled: Bool = false,
        annotationAutoFadeSeconds: Double = 3.0,
        spotlightEnabled: Bool = false,
        spotlightRadius: Double = 110.0
    ) {
        self.dimEnabled = dimEnabled
        self.dimOpacity = dimOpacity
        self.dimTone = dimTone
        self.dimLightOpacity = dimLightOpacity ?? dimOpacity
        self.dimLightTone = dimLightTone ?? dimTone
        self.dimDarkOpacity = dimDarkOpacity ?? dimOpacity
        self.dimDarkTone = dimDarkTone ?? dimTone
        self.dimFnHoldPauseEnabled = dimFnHoldPauseEnabled
        self.dimExcludedBundleIDs = dimExcludedBundleIDs
        self.keycasterEnabled = keycasterEnabled
        self.keycasterPosition = keycasterPosition
        self.keycasterShortcutsOnly = keycasterShortcutsOnly
        self.annotationColorHex = annotationColorHex
        self.annotationWidth = annotationWidth
        self.annotationTool = annotationTool
        self.annotationAutoFadeEnabled = annotationAutoFadeEnabled
        self.annotationAutoFadeSeconds = annotationAutoFadeSeconds
        self.spotlightEnabled = spotlightEnabled
        self.spotlightRadius = spotlightRadius
    }

    public func dimStyle(for mode: DimAppearanceMode) -> (opacity: Double, tone: DimTonePreset) {
        switch mode {
        case .light:
            return (dimLightOpacity, dimLightTone)
        case .dark:
            return (dimDarkOpacity, dimDarkTone)
        }
    }

    public mutating func setDimOpacity(_ opacity: Double, for mode: DimAppearanceMode) {
        let clamped = PresenterLogic.clampedOpacity(opacity)
        switch mode {
        case .light: dimLightOpacity = clamped
        case .dark: dimDarkOpacity = clamped
        }
    }

    public mutating func setDimTone(_ tone: DimTonePreset, for mode: DimAppearanceMode) {
        switch mode {
        case .light: dimLightTone = tone
        case .dark: dimDarkTone = tone
        }
    }

    private enum CodingKeys: String, CodingKey {
        case dimEnabled
        case dimOpacity
        case dimTone
        case dimLightOpacity
        case dimLightTone
        case dimDarkOpacity
        case dimDarkTone
        case dimFnHoldPauseEnabled
        case dimExcludedBundleIDs
        case keycasterEnabled
        case keycasterPosition
        case keycasterShortcutsOnly
        case annotationColorHex
        case annotationWidth
        case annotationTool
        case annotationAutoFadeEnabled
        case annotationAutoFadeSeconds
        case spotlightEnabled
        case spotlightRadius
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.dimEnabled = try c.decodeIfPresent(Bool.self, forKey: .dimEnabled) ?? false
        let legacyOpacity = try c.decodeIfPresent(Double.self, forKey: .dimOpacity) ?? 0.45
        let legacyTone = try c.decodeIfPresent(DimTonePreset.self, forKey: .dimTone) ?? .midnight
        self.dimOpacity = legacyOpacity
        self.dimTone = legacyTone
        self.dimLightOpacity = try c.decodeIfPresent(Double.self, forKey: .dimLightOpacity) ?? legacyOpacity
        self.dimLightTone = try c.decodeIfPresent(DimTonePreset.self, forKey: .dimLightTone) ?? legacyTone
        self.dimDarkOpacity = try c.decodeIfPresent(Double.self, forKey: .dimDarkOpacity) ?? legacyOpacity
        self.dimDarkTone = try c.decodeIfPresent(DimTonePreset.self, forKey: .dimDarkTone) ?? legacyTone
        self.dimFnHoldPauseEnabled = try c.decodeIfPresent(Bool.self, forKey: .dimFnHoldPauseEnabled) ?? false
        self.dimExcludedBundleIDs = try c.decodeIfPresent([String].self, forKey: .dimExcludedBundleIDs) ?? []
        self.keycasterEnabled = try c.decodeIfPresent(Bool.self, forKey: .keycasterEnabled) ?? false
        self.keycasterPosition = try c.decodeIfPresent(KeycastPosition.self, forKey: .keycasterPosition) ?? .bottomCenter
        self.keycasterShortcutsOnly = try c.decodeIfPresent(Bool.self, forKey: .keycasterShortcutsOnly) ?? true
        self.annotationColorHex = try c.decodeIfPresent(String.self, forKey: .annotationColorHex) ?? "#2563EB"
        self.annotationWidth = try c.decodeIfPresent(Double.self, forKey: .annotationWidth) ?? 4.0
        self.annotationTool = try c.decodeIfPresent(AnnotationToolKind.self, forKey: .annotationTool) ?? .freehand
        self.annotationAutoFadeEnabled = try c.decodeIfPresent(Bool.self, forKey: .annotationAutoFadeEnabled) ?? false
        self.annotationAutoFadeSeconds = try c.decodeIfPresent(Double.self, forKey: .annotationAutoFadeSeconds) ?? 3.0
        self.spotlightEnabled = try c.decodeIfPresent(Bool.self, forKey: .spotlightEnabled) ?? false
        self.spotlightRadius = try c.decodeIfPresent(Double.self, forKey: .spotlightRadius) ?? 110.0
    }
}

public struct KeycastEvent: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let displayKeys: String
    public let timestamp: Date

    public init(id: UUID = UUID(), displayKeys: String, timestamp: Date = Date()) {
        self.id = id
        self.displayKeys = displayKeys
        self.timestamp = timestamp
    }
}

public struct AnnotationStroke: Identifiable, Sendable, Equatable {
    public let id: UUID
    public var points: [CGPoint]
    public var colorHex: String
    public var lineWidth: Double
    public var kind: AnnotationToolKind
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        points: [CGPoint],
        colorHex: String = "#2563EB",
        lineWidth: Double = 4.0,
        kind: AnnotationToolKind = .freehand,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.points = points
        self.colorHex = colorHex
        self.lineWidth = lineWidth
        self.kind = kind
        self.createdAt = createdAt
    }
}

public enum KeycasterRuntimeState: String, Sendable, Equatable {
    case disabled
    case active
    case missingPermissions
    case missingAccessibility
    case missingInputMonitoring
    case tapFailed
}

public enum FnHoldPauseState: String, Sendable, Equatable {
    case disabled
    case active
    case missingPermissions
    case missingAccessibility
    case missingInputMonitoring
    case tapFailed
}

public struct PresenterRuntimeStatus: Sendable, Equatable {
    public let keycasterState: KeycasterRuntimeState
    public let accessibilityGranted: Bool
    public let inputMonitoringGranted: Bool
    public let eventTapActive: Bool
    public let dimActive: Bool
    public let dimExcludedActive: Bool
    public let dimAppearanceMode: DimAppearanceMode
    public let dimFnHoldState: FnHoldPauseState
    public let dimPausedByFn: Bool
    public let spotlightActive: Bool
    public let annotationOpen: Bool

    public init(
        keycasterState: KeycasterRuntimeState = .disabled,
        accessibilityGranted: Bool = false,
        inputMonitoringGranted: Bool = false,
        eventTapActive: Bool = false,
        dimActive: Bool = false,
        dimExcludedActive: Bool = false,
        dimAppearanceMode: DimAppearanceMode = .light,
        dimFnHoldState: FnHoldPauseState = .disabled,
        dimPausedByFn: Bool = false,
        spotlightActive: Bool = false,
        annotationOpen: Bool = false
    ) {
        self.keycasterState = keycasterState
        self.accessibilityGranted = accessibilityGranted
        self.inputMonitoringGranted = inputMonitoringGranted
        self.eventTapActive = eventTapActive
        self.dimActive = dimActive
        self.dimExcludedActive = dimExcludedActive
        self.dimAppearanceMode = dimAppearanceMode
        self.dimFnHoldState = dimFnHoldState
        self.dimPausedByFn = dimPausedByFn
        self.spotlightActive = spotlightActive
        self.annotationOpen = annotationOpen
    }
}

public struct PresenterWindowInfo: Sendable, Equatable {
    public let windowNumber: Int
    public let ownerPID: Int32
    public let layer: Int
    public let bounds: CGRect

    public init(windowNumber: Int, ownerPID: Int32, layer: Int, bounds: CGRect = .zero) {
        self.windowNumber = windowNumber
        self.ownerPID = ownerPID
        self.layer = layer
        self.bounds = bounds
    }
}

public struct PresenterScreenInfo: Sendable, Equatable {
    public let displayID: UInt32
    public let frame: CGRect
    public let visibleFrame: CGRect

    public init(displayID: UInt32, frame: CGRect, visibleFrame: CGRect? = nil) {
        self.displayID = displayID
        self.frame = frame
        self.visibleFrame = visibleFrame ?? frame
    }
}

public struct PresenterRunningAppInfo: Identifiable, Sendable, Equatable {
    public let bundleID: String
    public let name: String

    public var id: String { bundleID }

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

public struct PresenterDimPanelPlan: Sendable, Equatable {
    public let toCreate: [PresenterScreenInfo]
    public let toUpdate: [PresenterScreenInfo]
    public let toRemove: [UInt32]

    public init(
        toCreate: [PresenterScreenInfo],
        toUpdate: [PresenterScreenInfo],
        toRemove: [UInt32]
    ) {
        self.toCreate = toCreate
        self.toUpdate = toUpdate
        self.toRemove = toRemove
    }
}

// MARK: - Lifecycle Guard

public struct RunGenerationGuard: Sendable, Equatable {
    public private(set) var isActive: Bool = false
    public private(set) var generation: UInt64 = 0

    public init() {}

    public mutating func start() -> UInt64 {
        isActive = true
        generation &+= 1
        return generation
    }

    public mutating func stop() {
        isActive = false
        generation &+= 1
    }

    public func isCurrent(_ token: UInt64) -> Bool {
        isActive && generation == token
    }
}

// MARK: - Pure Testable Presenter Logic

public enum PresenterLogic {
    public static let annotationColorPresets: [String] = [
        "#2563EB",
        "#EF4444",
        "#F59E0B",
        "#0EA5E9",
        "#8B5CF6",
        "#FFFFFF"
    ]

    public static func normalizedBundleID(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func isAppExcluded(bundleID: String?, excludedBundleIDs: [String]) -> Bool {
        guard let bundleID else { return false }
        let target = normalizedBundleID(bundleID)
        guard !target.isEmpty else { return false }
        return excludedBundleIDs.contains { normalizedBundleID($0) == target }
    }

    public static func shouldShowDim(
        dimEnabled: Bool,
        frontmostBundleID: String?,
        excludedBundleIDs: [String],
        pausedByFnHold: Bool = false
    ) -> Bool {
        guard dimEnabled, !pausedByFnHold else { return false }
        return !isAppExcluded(bundleID: frontmostBundleID, excludedBundleIDs: excludedBundleIDs)
    }

    public static func isFnPressed(flags: CGEventFlags) -> Bool {
        flags.contains(.maskSecondaryFn)
    }

    /// Selects the topmost normal-layer window belonging to `frontmostPID`.
    /// `windows` is expected in front-to-back order as returned by `CGWindowListCopyWindowInfo`.
    public static func targetWindowNumber(
        frontmostPID: Int32?,
        windows: [PresenterWindowInfo],
        excluding ownPanels: Set<Int> = []
    ) -> Int? {
        guard let pid = frontmostPID, pid > 0 else { return nil }
        for win in windows {
            if win.ownerPID == pid && win.layer == 0 && win.windowNumber > 0 && !ownPanels.contains(win.windowNumber) {
                return win.windowNumber
            }
        }
        return nil
    }

    public static func dimPanelPlan(
        screens: [PresenterScreenInfo],
        existingDisplayIDs: Set<UInt32>
    ) -> PresenterDimPanelPlan {
        let activeIDs = Set(screens.map(\.displayID))
        var toCreate: [PresenterScreenInfo] = []
        var toUpdate: [PresenterScreenInfo] = []
        for screen in screens {
            if existingDisplayIDs.contains(screen.displayID) {
                toUpdate.append(screen)
            } else {
                toCreate.append(screen)
            }
        }
        let toRemove = existingDisplayIDs.subtracting(activeIDs).sorted()
        return PresenterDimPanelPlan(toCreate: toCreate, toUpdate: toUpdate, toRemove: toRemove)
    }

    public static func screenIndex(
        containing globalPoint: CGPoint,
        in screens: [PresenterScreenInfo]
    ) -> Int? {
        guard !screens.isEmpty else { return nil }
        if let hit = screens.firstIndex(where: { $0.frame.contains(globalPoint) }) {
            return hit
        }
        // Fallback to nearest screen center when cursor sits on an edge pixel.
        var bestIdx = 0
        var bestDist = CGFloat.greatestFiniteMagnitude
        for (idx, screen) in screens.enumerated() {
            let cx = min(max(globalPoint.x, screen.frame.minX), screen.frame.maxX)
            let cy = min(max(globalPoint.y, screen.frame.minY), screen.frame.maxY)
            let dx = globalPoint.x - cx
            let dy = globalPoint.y - cy
            let d = dx * dx + dy * dy
            if d < bestDist {
                bestDist = d
                bestIdx = idx
            }
        }
        return bestIdx
    }

    public static func localPoint(fromGlobal globalPoint: CGPoint, in screenFrame: CGRect) -> CGPoint {
        CGPoint(x: globalPoint.x - screenFrame.minX, y: globalPoint.y - screenFrame.minY)
    }

    public static func clampedOpacity(_ value: Double) -> Double {
        min(max(value, 0.15), 0.80)
    }

    public static func clampedRadius(_ value: Double) -> Double {
        min(max(value, 60.0), 220.0)
    }

    public static func clampedAutoFadeSeconds(_ value: Double) -> Double {
        min(max(value, 1.0), 15.0)
    }

    public static func clampedAnnotationWidth(_ value: Double) -> Double {
        min(max(value, 1.5), 16.0)
    }

    public static func parseHexColor(_ raw: String) -> (r: Double, g: Double, b: Double)? {
        var hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") { hex.removeFirst() }
        if hex.count == 3 {
            hex = hex.map { "\($0)\($0)" }.joined()
        }
        guard hex.count == 6, let val = UInt64(hex, radix: 16) else { return nil }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        return (r, g, b)
    }

    public static func arrowGeometry(
        from start: CGPoint,
        to end: CGPoint,
        headLength: CGFloat = 18,
        headAngle: CGFloat = .pi / 6
    ) -> (left: CGPoint, right: CGPoint)? {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let dist = hypot(dx, dy)
        guard dist >= 1 else { return nil }
        let angle = atan2(dy, dx)
        let effectiveLen = min(headLength, dist * 0.65)
        let left = CGPoint(
            x: end.x - effectiveLen * cos(angle - headAngle),
            y: end.y - effectiveLen * sin(angle - headAngle)
        )
        let right = CGPoint(
            x: end.x - effectiveLen * cos(angle + headAngle),
            y: end.y - effectiveLen * sin(angle + headAngle)
        )
        return (left, right)
    }

    public static func normalizedRect(from start: CGPoint, to end: CGPoint) -> CGRect {
        let x = min(start.x, end.x)
        let y = min(start.y, end.y)
        let w = abs(end.x - start.x)
        let h = abs(end.y - start.y)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    public static func annotationOpacity(
        createdAt: Date,
        now: Date,
        autoFadeEnabled: Bool,
        fadeSeconds: Double,
        fadeWindow: Double = 0.6
    ) -> Double {
        guard autoFadeEnabled else { return 1.0 }
        let total = clampedAutoFadeSeconds(fadeSeconds)
        let age = now.timeIntervalSince(createdAt)
        if age >= total { return 0.0 }
        let fadeStart = max(0.0, total - fadeWindow)
        if age <= fadeStart { return 1.0 }
        let remaining = max(0.0, total - age)
        let denom = max(0.01, total - fadeStart)
        return min(1.0, remaining / denom)
    }

    public static func keycastHUDSize(
        textWidth: CGFloat,
        textHeight: CGFloat,
        maxScreenWidth: CGFloat
    ) -> CGSize {
        let horizontalPadding: CGFloat = 36
        let verticalPadding: CGFloat = 20
        let minWidth: CGFloat = 120
        let minHeight: CGFloat = 52
        let maxWidth = max(minWidth, maxScreenWidth - 72)
        let width = min(maxWidth, max(minWidth, ceil(textWidth) + horizontalPadding))
        let height = max(minHeight, ceil(textHeight) + verticalPadding)
        return CGSize(width: width, height: height)
    }

    public static func keycastHUDOrigin(
        size: CGSize,
        visibleFrame vis: CGRect,
        position: KeycastPosition
    ) -> CGPoint {
        switch position {
        case .bottomCenter:
            return CGPoint(x: vis.midX - size.width / 2, y: vis.minY + 48)
        case .bottomRight:
            return CGPoint(x: vis.maxX - size.width - 36, y: vis.minY + 48)
        case .topRight:
            return CGPoint(x: vis.maxX - size.width - 36, y: vis.maxY - size.height - 36)
        }
    }

    public static func keycasterState(
        enabled: Bool,
        accessibilityGranted: Bool,
        inputMonitoringGranted: Bool,
        eventTapActive: Bool
    ) -> KeycasterRuntimeState {
        guard enabled else { return .disabled }
        if !accessibilityGranted && !inputMonitoringGranted {
            return .missingPermissions
        }
        if !accessibilityGranted {
            return .missingAccessibility
        }
        if !inputMonitoringGranted {
            return .missingInputMonitoring
        }
        if !eventTapActive {
            return .tapFailed
        }
        return .active
    }

    public static func fnHoldPauseState(
        enabled: Bool,
        accessibilityGranted: Bool,
        inputMonitoringGranted: Bool,
        eventTapActive: Bool
    ) -> FnHoldPauseState {
        guard enabled else { return .disabled }
        if !accessibilityGranted && !inputMonitoringGranted {
            return .missingPermissions
        }
        if !accessibilityGranted {
            return .missingAccessibility
        }
        if !inputMonitoringGranted {
            return .missingInputMonitoring
        }
        if !eventTapActive {
            return .tapFailed
        }
        return .active
    }
}

// MARK: - Pure Testable Keycast Formatter

public enum KeycastFormatter {
    /// Complete ANSI/ISO macOS virtual key code fallback map.
    /// Printable letter/punctuation keys are overridden by current keyboard layout lookup when provided.
    public static let keyCodeMap: [Int64: String] = [
        // Letters
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        31: "O", 32: "U", 34: "I", 35: "P", 37: "L", 38: "J", 40: "K", 45: "N", 46: "M",
        // Number row & punctuation
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 33: "[", 39: "'", 41: ";", 42: "\\", 43: ",", 44: "/", 47: ".", 50: "`", 10: "§",
        // Editing & special
        36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 53: "Esc",
        71: "Clear", 76: "Enter", 114: "Help", 115: "Home", 116: "PgUp",
        117: "FwdDel", 119: "End", 121: "PgDn",
        // Arrows
        123: "Left", 124: "Right", 125: "Down", 126: "Up",
        // Numpad
        65: "Num.", 67: "Num*", 69: "Num+", 75: "Num/", 78: "Num-", 81: "Num=",
        82: "Num0", 83: "Num1", 84: "Num2", 85: "Num3", 86: "Num4",
        87: "Num5", 88: "Num6", 89: "Num7", 91: "Num8", 92: "Num9",
        // Function keys
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20"
    ]

    /// Keys whose label should always come from the fixed map (never layout-translated).
    private static let nonTranslatingKeyCodes: Set<Int64> = [
        36, 48, 49, 51, 53,
        64, 65, 67, 69, 71, 75, 76, 78, 79, 80, 81, 82, 83, 84, 85, 86, 87, 88, 89, 90, 91, 92,
        96, 97, 98, 99, 100, 101, 103, 105, 106, 107, 109, 111, 113, 114, 115, 116, 117, 118, 119,
        120, 121, 122, 123, 124, 125, 126
    ]

    public static func format(
        keyCode: Int64,
        flags: CGEventFlags,
        shortcutsOnly: Bool = true,
        isSecureInput: Bool = false,
        characterLookup: ((Int64, CGEventFlags) -> String?)? = nil
    ) -> String? {
        if isSecureInput { return nil }
        let hasModifier = flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate)
        if shortcutsOnly && !hasModifier {
            return nil
        }

        let keyName: String
        if !nonTranslatingKeyCodes.contains(keyCode),
           let translated = characterLookup?(keyCode, flags)?.trimmingCharacters(in: .controlCharacters),
           !translated.isEmpty {
            keyName = translated.uppercased()
        } else if let mapped = keyCodeMap[keyCode] {
            keyName = mapped
        } else {
            return nil
        }

        var prefix = ""
        if flags.contains(.maskControl) { prefix += "⌃" }
        if flags.contains(.maskAlternate) { prefix += "⌥" }
        if flags.contains(.maskShift) { prefix += "⇧" }
        if flags.contains(.maskCommand) { prefix += "⌘" }
        return prefix + keyName
    }
}

// MARK: - Annotation Canvas State

public struct AnnotationCanvasState: Sendable, Equatable {
    public var strokes: [AnnotationStroke] = []
    public var redoStack: [AnnotationStroke] = []

    public init() {}

    public mutating func addStroke(_ stroke: AnnotationStroke) {
        strokes.append(stroke)
        redoStack.removeAll()
    }

    public mutating func undo() {
        guard let last = strokes.popLast() else { return }
        redoStack.append(last)
    }

    public mutating func redo() {
        guard let item = redoStack.popLast() else { return }
        strokes.append(item)
    }

    public mutating func clear() {
        strokes.removeAll()
        redoStack.removeAll()
    }

    @discardableResult
    public mutating func pruneExpired(
        now: Date,
        autoFadeEnabled: Bool,
        fadeSeconds: Double
    ) -> Bool {
        guard autoFadeEnabled else { return false }
        let limit = PresenterLogic.clampedAutoFadeSeconds(fadeSeconds)
        let before = strokes.count
        strokes.removeAll { now.timeIntervalSince($0.createdAt) >= limit }
        return strokes.count != before
    }
}

// MARK: - Injectable System Boundary

public protocol PresenterSystemProviding: Sendable {
    func isAccessibilityGranted() -> Bool
    func isInputMonitoringGranted() -> Bool
    func isSecureEventInputEnabled() -> Bool
    func isDarkModeEnabled() -> Bool
    func frontmostAppPID() -> Int32?
    func frontmostAppBundleID() -> String?
    func onScreenWindows() -> [PresenterWindowInfo]
    func runningApps() -> [PresenterRunningAppInfo]
}

public extension PresenterSystemProviding {
    func isDarkModeEnabled() -> Bool { false }
}
