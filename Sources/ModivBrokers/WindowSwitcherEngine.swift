import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

// MARK: - Switcher & Loop Models

public struct LiveWindowCard: Identifiable, @unchecked Sendable {
    public let id: Int
    public let pid: Int32
    public let bundleID: String
    public let appName: String
    public let title: String
    public let frame: CGRect
    public let isMinimized: Bool
    public let isHidden: Bool
    public let isOnScreen: Bool
    public let visibility: WindowVisibilityState
    public let thumbnail: CGImage?

    public init(
        id: Int,
        pid: Int32,
        bundleID: String,
        appName: String,
        title: String,
        frame: CGRect,
        isMinimized: Bool,
        isHidden: Bool = false,
        isOnScreen: Bool,
        visibility: WindowVisibilityState? = nil,
        thumbnail: CGImage? = nil
    ) {
        self.id = id
        self.pid = pid
        self.bundleID = bundleID
        self.appName = appName
        self.title = title
        self.frame = frame
        self.isMinimized = isMinimized
        self.isHidden = isHidden
        self.isOnScreen = isOnScreen
        if let visibility {
            self.visibility = visibility
        } else if isMinimized {
            self.visibility = .minimized
        } else if isHidden {
            self.visibility = .hidden
        } else if isOnScreen {
            self.visibility = .onScreen
        } else {
            self.visibility = .otherSpace
        }
        self.thumbnail = thumbnail
    }

    public func toCandidate(zOrderIndex: Int = 0) -> WindowCandidate {
        WindowCandidate(
            id: id,
            pid: pid,
            bundleID: bundleID,
            appName: appName,
            title: title,
            visibility: visibility,
            zOrderIndex: zOrderIndex
        )
    }
}

public enum LoopTriggerKey: String, Codable, Sendable, CaseIterable, Identifiable {
    case option
    case control
    case commandShift

    public var id: String { rawValue }

    public var labelKo: String {
        switch self {
        case .option: return "Option 홀드"
        case .control: return "Control 홀드"
        case .commandShift: return "Cmd+Shift 홀드"
        }
    }

    public var labelEn: String {
        switch self {
        case .option: return "Hold Option"
        case .control: return "Hold Control"
        case .commandShift: return "Hold Cmd+Shift"
        }
    }
}

public enum GlobalWindowShortcutAction: Equatable, Sendable {
    case snap(String)
    case restore
    case moveMonitor(MonitorDirection)
    case toggleTodoMode
}

public struct WindowSwitcherSettings: Codable, Sendable, Equatable {
    public var dragToEdgeEnabled: Bool
    /// 가장자리/모서리 진입 후 스냅 프리뷰가 뜨기까지의 머무름 딜레이(ms). 기본 240ms (0~600ms).
    public var dragSnapDelayMs: Int
    /// 상단 가장자리로 끌었을 때 최대화 스냅 허용 여부 (끄면 상단 이동 시 현재 크기 유지).
    public var topEdgeMaximizeEnabled: Bool
    public var globalShortcutsEnabled: Bool
    public var unsnapOnDrag: Bool
    public var altTabEnabled: Bool
    public var loopRadialEnabled: Bool
    public var loopTriggerKey: LoopTriggerKey
    public var showGhostPreview: Bool
    public var liveThumbnailsEnabled: Bool
    public var extendedThirdsRing: Bool
    public var windowThrowEnabled: Bool
    public var windowThrowTrigger: WindowThrowTrigger
    public var windowThrowDirections: WindowThrowDirectionCount

    public var needsAnyEventTap: Bool {
        dragToEdgeEnabled || globalShortcutsEnabled || altTabEnabled || loopRadialEnabled || windowThrowEnabled
    }

    public init(
        dragToEdgeEnabled: Bool = true,
        dragSnapDelayMs: Int = 240,
        topEdgeMaximizeEnabled: Bool = true,
        globalShortcutsEnabled: Bool = true,
        unsnapOnDrag: Bool = true,
        altTabEnabled: Bool = true,
        loopRadialEnabled: Bool = true,
        loopTriggerKey: LoopTriggerKey = .option,
        showGhostPreview: Bool = true,
        liveThumbnailsEnabled: Bool = true,
        extendedThirdsRing: Bool = false,
        windowThrowEnabled: Bool = false,
        windowThrowTrigger: WindowThrowTrigger = .controlOptionShift,
        windowThrowDirections: WindowThrowDirectionCount = .sixteen
    ) {
        self.dragToEdgeEnabled = dragToEdgeEnabled
        self.dragSnapDelayMs = max(0, min(600, dragSnapDelayMs))
        self.topEdgeMaximizeEnabled = topEdgeMaximizeEnabled
        self.globalShortcutsEnabled = globalShortcutsEnabled
        self.unsnapOnDrag = unsnapOnDrag
        self.altTabEnabled = altTabEnabled
        self.loopRadialEnabled = loopRadialEnabled
        self.loopTriggerKey = loopTriggerKey
        self.showGhostPreview = showGhostPreview
        self.liveThumbnailsEnabled = liveThumbnailsEnabled
        self.extendedThirdsRing = extendedThirdsRing
        self.windowThrowEnabled = windowThrowEnabled
        self.windowThrowTrigger = windowThrowTrigger
        self.windowThrowDirections = windowThrowDirections
    }

    private enum CodingKeys: String, CodingKey {
        case dragToEdgeEnabled, dragSnapDelayMs, topEdgeMaximizeEnabled, globalShortcutsEnabled, unsnapOnDrag
        case altTabEnabled, loopRadialEnabled, loopTriggerKey, showGhostPreview, liveThumbnailsEnabled, extendedThirdsRing
        case windowThrowEnabled, windowThrowTrigger, windowThrowDirections
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = WindowSwitcherSettings()
        self.dragToEdgeEnabled = try c.decodeIfPresent(Bool.self, forKey: .dragToEdgeEnabled) ?? d.dragToEdgeEnabled
        let rawDelay = try c.decodeIfPresent(Int.self, forKey: .dragSnapDelayMs) ?? d.dragSnapDelayMs
        self.dragSnapDelayMs = max(0, min(600, rawDelay))
        self.topEdgeMaximizeEnabled = try c.decodeIfPresent(Bool.self, forKey: .topEdgeMaximizeEnabled) ?? d.topEdgeMaximizeEnabled
        self.globalShortcutsEnabled = try c.decodeIfPresent(Bool.self, forKey: .globalShortcutsEnabled) ?? d.globalShortcutsEnabled
        self.unsnapOnDrag = try c.decodeIfPresent(Bool.self, forKey: .unsnapOnDrag) ?? d.unsnapOnDrag
        self.altTabEnabled = try c.decodeIfPresent(Bool.self, forKey: .altTabEnabled) ?? d.altTabEnabled
        self.loopRadialEnabled = try c.decodeIfPresent(Bool.self, forKey: .loopRadialEnabled) ?? d.loopRadialEnabled
        self.loopTriggerKey = try c.decodeIfPresent(LoopTriggerKey.self, forKey: .loopTriggerKey) ?? d.loopTriggerKey
        self.showGhostPreview = try c.decodeIfPresent(Bool.self, forKey: .showGhostPreview) ?? d.showGhostPreview
        self.liveThumbnailsEnabled = try c.decodeIfPresent(Bool.self, forKey: .liveThumbnailsEnabled) ?? d.liveThumbnailsEnabled
        self.extendedThirdsRing = try c.decodeIfPresent(Bool.self, forKey: .extendedThirdsRing) ?? d.extendedThirdsRing
        self.windowThrowEnabled = try c.decodeIfPresent(Bool.self, forKey: .windowThrowEnabled) ?? d.windowThrowEnabled
        self.windowThrowTrigger = try c.decodeIfPresent(WindowThrowTrigger.self, forKey: .windowThrowTrigger) ?? d.windowThrowTrigger
        self.windowThrowDirections = try c.decodeIfPresent(WindowThrowDirectionCount.self, forKey: .windowThrowDirections) ?? d.windowThrowDirections
    }
}

/// 가장자리 드래그 머무름(Dwell) 딜레이 순수 상태기 (실시간 EventTap + 단위 테스트 공용).
public struct DragEdgeDwellTracker: Sendable, Equatable {
    public private(set) var pendingPreset: String?
    public private(set) var pendingDisplayIndex: Int?
    public private(set) var enteredAt: TimeInterval?
    public private(set) var armedPreset: String?
    public private(set) var armedDisplayIndex: Int?

    public init() {}

    public mutating func reset() {
        pendingPreset = nil
        pendingDisplayIndex = nil
        enteredAt = nil
        armedPreset = nil
        armedDisplayIndex = nil
    }

    /// 현재 존 후보와 시각을 반영해 실제 스냅 프리뷰로 확정(armed)할 프리셋을 갱신한다.
    /// - Returns: 확정된 프리뷰(`armedPreset`, `armedDisplayIndex`)가 이전 대비 변경되었는지 여부.
    @discardableResult
    public mutating func update(
        candidatePreset: String?,
        candidateDisplayIndex: Int?,
        now: TimeInterval,
        delaySeconds: TimeInterval
    ) -> Bool {
        let prevPreset = armedPreset
        let prevDisplay = armedDisplayIndex

        guard let preset = candidatePreset else {
            reset()
            return prevPreset != nil || prevDisplay != nil
        }

        if delaySeconds <= 0 {
            pendingPreset = preset
            pendingDisplayIndex = candidateDisplayIndex
            enteredAt = now
            armedPreset = preset
            armedDisplayIndex = candidateDisplayIndex
            return (armedPreset != prevPreset) || (armedDisplayIndex != prevDisplay)
        }

        // 이미 다른 존으로 이동했거나 처음 진입한 경우 타이머 새로 시작
        if pendingPreset != preset || pendingDisplayIndex != candidateDisplayIndex {
            pendingPreset = preset
            pendingDisplayIndex = candidateDisplayIndex
            enteredAt = now
            // 다른 존으로 넘어가면 기존 무장 상태 해제 후 새 존의 딜레이를 다시 기다린다
            armedPreset = nil
            armedDisplayIndex = nil
            return (armedPreset != prevPreset) || (armedDisplayIndex != prevDisplay)
        }

        if let start = enteredAt, (now - start) >= delaySeconds {
            armedPreset = preset
            armedDisplayIndex = candidateDisplayIndex
        }
        return (armedPreset != prevPreset) || (armedDisplayIndex != prevDisplay)
    }
}

public struct LoopRadialResolution: Sendable, Equatable {
    public let preset: String
    public let angleDegrees: Double
    public let distance: CGFloat
    public let isCenterZone: Bool

    public init(preset: String, angleDegrees: Double, distance: CGFloat, isCenterZone: Bool) {
        self.preset = preset
        self.angleDegrees = angleDegrees
        self.distance = distance
        self.isCenterZone = isCenterZone
    }
}

public struct LoopRadialSector: Identifiable, Sendable, Equatable {
    public let id: String
    public let preset: String
    public let labelKo: String
    public let labelEn: String
    public let centerAngleDeg: Double
    public let iconSymbol: String

    public init(
        preset: String,
        labelKo: String,
        labelEn: String,
        centerAngleDeg: Double,
        iconSymbol: String
    ) {
        self.id = preset
        self.preset = preset
        self.labelKo = labelKo
        self.labelEn = labelEn
        self.centerAngleDeg = centerAngleDeg
        self.iconSymbol = iconSymbol
    }
}

// MARK: - WindowSwitcherEngine

/// 플래그십 #9 AltTab 라이브 창 스위처 데이터 엔진 + Loop 커서 래디얼 각도->스냅 계산기 + GlobalEventTapHub 연동.
public final class WindowSwitcherEngine: @unchecked Sendable {
    public static let shared = WindowSwitcherEngine()
    public static let ownerID = "modiv.window"

    public static let radialSectors: [LoopRadialSector] = [
        LoopRadialSector(preset: "right", labelKo: "오른쪽 1/2", labelEn: "Right", centerAngleDeg: 0, iconSymbol: "rectangle.righthalf.filled"),
        LoopRadialSector(preset: "top_right", labelKo: "우상단", labelEn: "Top Right", centerAngleDeg: 45, iconSymbol: "rectangle.inset.topright.filled"),
        LoopRadialSector(preset: "top", labelKo: "상단 1/2", labelEn: "Top", centerAngleDeg: 90, iconSymbol: "rectangle.tophalf.filled"),
        LoopRadialSector(preset: "top_left", labelKo: "좌상단", labelEn: "Top Left", centerAngleDeg: 135, iconSymbol: "rectangle.inset.topleft.filled"),
        LoopRadialSector(preset: "left", labelKo: "왼쪽 1/2", labelEn: "Left", centerAngleDeg: 180, iconSymbol: "rectangle.lefthalf.filled"),
        LoopRadialSector(preset: "bottom_left", labelKo: "좌하단", labelEn: "Bottom Left", centerAngleDeg: 225, iconSymbol: "rectangle.inset.bottomleft.filled"),
        LoopRadialSector(preset: "bottom", labelKo: "하단 1/2", labelEn: "Bottom", centerAngleDeg: 270, iconSymbol: "rectangle.bottomhalf.filled"),
        LoopRadialSector(preset: "bottom_right", labelKo: "우하단", labelEn: "Bottom Right", centerAngleDeg: 315, iconSymbol: "rectangle.inset.bottomright.filled")
    ]

    private let lock = NSLock()
    private var settings = WindowSwitcherSettings()
    private var eventTapToken: GlobalEventTapHub.SubscriptionToken?
    private var altTabSessionActive: Bool = false
    private var loopActive: Bool = false
    private var loopOrigin: CGPoint = .zero
    private var lastLoopPreset: String = "maximize"
    private var cachedThumbnailBytes: UInt64 = 0
    private var throwMachine = WindowThrowStateMachine()

    // Drag-to-Edge Snap state (Rectangle-surpassing with dwell delay)
    private var dragCandidatePID: Int32 = 0
    private var dragStartFrame: CGRect?
    private var isDraggingWindow: Bool = false
    private var didUnsnapDuringDrag: Bool = false
    private var lastDragProbeTime: TimeInterval = 0
    private var dragDwell = DragEdgeDwellTracker()
    private var pendingDwellWork: DispatchWorkItem?
    private var dragSnapCancelledByEsc: Bool = false

    public var onAltTabRequested: (@Sendable (_ backward: Bool) -> Void)?
    public var onAltTabOptionReleased: (@Sendable () -> Void)?
    public var onLoopSessionUpdated: (@Sendable (_ origin: CGPoint, _ cursor: CGPoint, _ resolution: LoopRadialResolution) -> Void)?
    public var onLoopSessionCommitted: (@Sendable (_ preset: String) -> Void)?
    public var onDragSnapPreviewChanged: (@Sendable (_ displayIndex: Int?, _ preset: String?) -> Void)?
    public var onDragSnapCommitted: (@Sendable (_ pid: Int32, _ preset: String, _ displayIndex: Int?) -> Void)?
    public var onGlobalShortcutExecuted: (@Sendable (_ preset: String) -> Void)?
    public var onTodoModeToggled: (@Sendable (_ outcome: TodoModeToggleOutcome) -> Void)?
    public var onWindowThrowPreviewChanged: (@Sendable (_ origin: CGPoint, _ cursor: CGPoint, _ displayIndex: Int?, _ resolution: WindowThrowResolution) -> Void)?
    public var onWindowThrowCommitted: (@Sendable (_ preset: String, _ displayIndex: Int?) -> Void)?
    public var onWindowThrowCancelled: (@Sendable () -> Void)?
    public var onPersistSettings: (@Sendable (String) -> Void)?

    public init() {}

    deinit {
        stopEventTap()
    }

    // MARK: - Settings

    public func currentSettings() -> WindowSwitcherSettings {
        lock.lock()
        defer { lock.unlock() }
        return settings
    }

    public func updateSettings(_ mutate: (inout WindowSwitcherSettings) -> Void) {
        lock.lock()
        mutate(&settings)
        throwMachine.directionCount = settings.windowThrowDirections
        let copy = settings
        let persist = onPersistSettings
        lock.unlock()

        if copy.needsAnyEventTap {
            startEventTap()
        } else {
            stopEventTap()
        }
        if let data = try? JSONEncoder().encode(copy), let json = String(data: data, encoding: .utf8) {
            persist?(json)
        }
    }

    public func exportSettingsJSON() -> String {
        lock.lock()
        let copy = settings
        lock.unlock()
        guard let data = try? JSONEncoder().encode(copy),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    public func importSettingsJSON(_ json: String) {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(WindowSwitcherSettings.self, from: data) else {
            return
        }
        lock.lock()
        settings = decoded
        lock.unlock()
    }

    // MARK: - Loop Radial Angle -> Snap Preset Calculator (Pure & Testable)

    /// 커서 원점(`origin`) 대비 현재 위치(`cursor`)의 각도·거리를 스냅 프리셋으로 매핑한다.
    /// - 좌표계: 수학/AppKit Y-up 기준 (0도=동/우, 90도=북/상, 180도=서/좌, 270도=남/하).
    /// - `yDownCoordinate = true`로 전달하면 CGEvent/SwiftUI 좌상단 원점 Y-down 좌표를 자동 반전한다.
    public static func resolveRadialPreset(
        origin: CGPoint,
        cursor: CGPoint,
        deadZone: CGFloat = 28,
        extendedThirds: Bool = false,
        outerThirdsRadius: CGFloat = 104,
        yDownCoordinate: Bool = false
    ) -> LoopRadialResolution {
        let dx = Double(cursor.x - origin.x)
        let rawDy = Double(cursor.y - origin.y)
        let dy = yDownCoordinate ? -rawDy : rawDy
        let dist = CGFloat(hypot(dx, dy))

        if dist < deadZone {
            return LoopRadialResolution(preset: "maximize", angleDegrees: 0, distance: dist, isCenterZone: true)
        }

        var deg = atan2(dy, dx) * 180.0 / .pi
        if deg < 0 { deg += 360.0 }

        // 확장 3분할 외곽 링 옵션 (우/좌/상 외곽 드래그 시 1/3·2/3 배치)
        if extendedThirds && dist >= outerThirdsRadius {
            if deg >= 337.5 || deg < 22.5 {
                return LoopRadialResolution(preset: "right_third", angleDegrees: deg, distance: dist, isCenterZone: false)
            }
            if deg >= 157.5 && deg < 202.5 {
                return LoopRadialResolution(preset: "left_third", angleDegrees: deg, distance: dist, isCenterZone: false)
            }
            if deg >= 67.5 && deg < 112.5 {
                return LoopRadialResolution(preset: "center_third", angleDegrees: deg, distance: dist, isCenterZone: false)
            }
            if deg >= 247.5 && deg < 292.5 {
                return LoopRadialResolution(preset: "center", angleDegrees: deg, distance: dist, isCenterZone: false)
            }
        }

        // 8방향 45도 균등 섹터
        let sectorIndex = Int(((deg + 22.5).truncatingRemainder(dividingBy: 360.0)) / 45.0)
        let preset: String
        switch sectorIndex {
        case 0: preset = "right"
        case 1: preset = "top_right"
        case 2: preset = "top"
        case 3: preset = "top_left"
        case 4: preset = "left"
        case 5: preset = "bottom_left"
        case 6: preset = "bottom"
        case 7: preset = "bottom_right"
        default: preset = "maximize"
        }
        return LoopRadialResolution(preset: preset, angleDegrees: deg, distance: dist, isCenterZone: false)
    }

    // MARK: - Pure Rectangle-Style Drag-to-Edge & Global Shortcut Resolvers (Testable)

    /// AppKit Y-up 좌표계에서 커서가 모니터 가장자리/코너 스냅 존에 진입했는지 판정한다.
    /// 상단 가장자리(`topEdgeMargin`)는 5pt로 좁게 잡아, 창 제목 표시줄을 메뉴바 바로 아래로 옮길 때 오발동 최대화를 방지한다.
    public static func resolveDragEdgePreset(
        cursor: CGPoint,
        screenFrame: CGRect,
        visibleFrame: CGRect,
        edgeMargin: CGFloat = 10,
        topEdgeMargin: CGFloat = 5,
        cornerMargin: CGFloat = 44,
        allowTopMaximize: Bool = true
    ) -> String? {
        guard screenFrame.insetBy(dx: -4, dy: -4).contains(cursor) else { return nil }
        let nearLeft = cursor.x <= visibleFrame.minX + edgeMargin
        let nearRight = cursor.x >= visibleFrame.maxX - edgeMargin
        let nearTop = cursor.y >= visibleFrame.maxY - topEdgeMargin
        let nearBottom = cursor.y <= visibleFrame.minY + edgeMargin

        let inTopCorner = cursor.y >= visibleFrame.maxY - cornerMargin
        let inBottomCorner = cursor.y <= visibleFrame.minY + cornerMargin
        let inLeftCorner = cursor.x <= visibleFrame.minX + cornerMargin
        let inRightCorner = cursor.x >= visibleFrame.maxX - cornerMargin

        if (nearLeft && inTopCorner) || (nearTop && inLeftCorner) { return "top_left" }
        if (nearRight && inTopCorner) || (nearTop && inRightCorner) { return "top_right" }
        if (nearLeft && inBottomCorner) || (nearBottom && inLeftCorner) { return "bottom_left" }
        if (nearRight && inBottomCorner) || (nearBottom && inRightCorner) { return "bottom_right" }
        if nearLeft { return "left" }
        if nearRight { return "right" }
        if nearTop { return allowTopMaximize ? "maximize" : nil }
        if nearBottom { return "bottom" }
        return nil
    }

    /// Rectangle 표준 전역 단축키 (`⌃⌥ + 화살표/↩/C/⌫/U/I/J/K/D/F/G/E/T`, `⌃⌥⌘ + ←/→`) 해석기.
    public static func resolveGlobalSnapShortcut(
        keyCode: Int64,
        flags: CGEventFlags
    ) -> GlobalWindowShortcutAction? {
        let hasCtrl = flags.contains(.maskControl)
        let hasOpt = flags.contains(.maskAlternate)
        let hasCmd = flags.contains(.maskCommand)
        let hasShift = flags.contains(.maskShift)

        guard hasCtrl && hasOpt && !hasShift else { return nil }

        // ⌃⌥⌘ + ← / → : 모니터 간 이동
        if hasCmd {
            switch keyCode {
            case 123: return .moveMonitor(.previous)
            case 124: return .moveMonitor(.next)
            default: return nil
            }
        }

        // ⌃⌥ + 키 : Rectangle 표준 스냅 레이아웃
        switch keyCode {
        case 123: return .snap("left")             // ←
        case 124: return .snap("right")            // →
        case 126: return .snap("top")              // ↑
        case 125: return .snap("bottom")           // ↓
        case 36:  return .snap("maximize")         // ↩
        case 8:   return .snap("center")           // C
        case 51:  return .restore                  // ⌫ (Undo / 원래 크기 복원)
        case 32:  return .snap("top_left")         // U
        case 34:  return .snap("top_right")        // I
        case 38:  return .snap("bottom_left")      // J
        case 40:  return .snap("bottom_right")     // K
        case 2:   return .snap("left_third")       // D
        case 3:   return .snap("center_third")     // F
        case 5:   return .snap("right_third")      // G
        case 14:  return .snap("left_two_thirds")  // E
        case 17:  return .snap("right_two_thirds") // T
        case 11:  return .toggleTodoMode           // B (Todo 모드 토글)
        default:  return nil
        }
    }

    // MARK: - AltTab Live Windows + ScreenCaptureKit / AppIcon Fallback

    public func fetchLiveWindows(
        includeThumbnails: Bool = true,
        maxThumbnails: Int = 10
    ) async -> [LiveWindowCard] {
        let baseCards = refineOffscreenVisibility(enumerateCGWindows())
        let wantsThumb = includeThumbnails && currentSettings().liveThumbnailsEnabled
        guard wantsThumb && PermissionCenter.shared.isGranted(.screenRecording) else {
            lock.withLock { cachedThumbnailBytes = 0 }
            return baseCards
        }

        let thumbs = await captureWindowThumbnails(
            windowIDs: Array(baseCards.prefix(maxThumbnails).map { CGWindowID($0.id) })
        )

        var totalBytes: UInt64 = 0
        let enriched = baseCards.map { card -> LiveWindowCard in
            if let img = thumbs[CGWindowID(card.id)] {
                totalBytes += UInt64(img.bytesPerRow * img.height)
                return LiveWindowCard(
                    id: card.id,
                    pid: card.pid,
                    bundleID: card.bundleID,
                    appName: card.appName,
                    title: card.title,
                    frame: card.frame,
                    isMinimized: card.isMinimized,
                    isHidden: card.isHidden,
                    isOnScreen: card.isOnScreen,
                    visibility: card.visibility,
                    thumbnail: img
                )
            }
            return card
        }

        lock.withLock { cachedThumbnailBytes = totalBytes }
        return enriched
    }

    public func enumerateCGWindows() -> [LiveWindowCard] {
        let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let myPID = ProcessInfo.processInfo.processIdentifier
        var cards: [LiveWindowCard] = []
        var seen = Set<Int>()
        // Titles of other apps' windows are only readable with Screen Recording permission.
        let titlesReadable = CGPreflightScreenCaptureAccess()

        for dict in list {
            let layer = dict[kCGWindowLayer as String] as? Int ?? 0
            let wid = dict[kCGWindowNumber as String] as? Int ?? 0
            guard wid > 0, !seen.contains(wid) else { continue }
            let pid = dict[kCGWindowOwnerPID as String] as? Int32 ?? 0
            guard pid != myPID else { continue }
            guard let boundsDict = dict[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }
            let alpha = (dict[kCGWindowAlpha as String] as? Double) ?? 1.0
            let appName = (dict[kCGWindowOwnerName as String] as? String) ?? ""
            let app = NSRunningApplication(processIdentifier: pid)
            let isRegular = app?.activationPolicy == .regular
            guard WindowSwitcherLogic.shouldIncludeCGWindow(
                layer: layer,
                width: Double(bounds.width),
                height: Double(bounds.height),
                alpha: alpha,
                ownerName: appName,
                isRegularApp: isRegular
            ) else {
                continue
            }
            let title = (dict[kCGWindowName as String] as? String) ?? ""
            let isOnScreen = (dict[kCGWindowIsOnscreen as String] as? Bool) ?? false
            let isAppHidden = app?.isHidden ?? false
            guard WindowSwitcherLogic.isPlausibleOffscreenWindow(
                isOnScreen: isOnScreen,
                title: title,
                titlesReadable: titlesReadable
            ) else { continue }
            let visibility = WindowSwitcherLogic.classifyVisibility(
                isOnScreen: isOnScreen,
                isAppHidden: isAppHidden,
                isAXMinimized: nil
            )
            let bundleID = app?.bundleIdentifier ?? ""

            seen.insert(wid)
            cards.append(LiveWindowCard(
                id: wid,
                pid: pid,
                bundleID: bundleID,
                appName: appName,
                title: title.isEmpty ? appName : title,
                frame: bounds,
                isMinimized: visibility == .minimized,
                isHidden: visibility == .hidden,
                isOnScreen: isOnScreen,
                visibility: visibility,
                thumbnail: nil
            ))
        }
        return Self.sorted(cards)
    }

    private static func sorted(_ cards: [LiveWindowCard]) -> [LiveWindowCard] {
        let sortedIDs = WindowSwitcherLogic.sortWindows(
            cards.enumerated().map { $0.element.toCandidate(zOrderIndex: $0.offset) }
        ).map(\.id)
        let byID = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0) })
        return sortedIDs.compactMap { byID[$0] }
    }

    /// Height of the menu-bar display, which is the AX/AppKit Y-flip constant.
    /// CoreGraphics is used because the event tap runs on its own thread, where NSScreen is unsafe.
    private static func primaryDisplayHeight() -> CGFloat {
        CGDisplayBounds(CGMainDisplayID()).height
    }

    /// Asks Accessibility which off-screen windows are really minimized; the rest are on another Space.
    /// Every app is a blocking IPC call, so this runs only on the async refresh, never while opening the switcher.
    private func refineOffscreenVisibility(_ cards: [LiveWindowCard]) -> [LiveWindowCard] {
        guard AXIsProcessTrusted() else { return cards }
        let pids = Set(cards.filter { $0.visibility == .minimized }.map(\.pid))
        guard !pids.isEmpty else { return cards }
        var minimizedFrames: [Int32: [CGRect]] = [:]
        for pid in pids {
            // nil = the app did not answer, so its windows keep the previous classification.
            minimizedFrames[pid] = WindowBroker.shared.minimizedWindowFrames(pid: pid)
        }
        let refined = cards.map { card -> LiveWindowCard in
            guard card.visibility == .minimized, let frames = minimizedFrames[card.pid] else { return card }
            let visibility = WindowSwitcherLogic.classifyVisibility(
                isOnScreen: false,
                isAppHidden: false,
                isAXMinimized: WindowSwitcherLogic.matchesAnyFrame(card.frame, in: frames)
            )
            return LiveWindowCard(
                id: card.id,
                pid: card.pid,
                bundleID: card.bundleID,
                appName: card.appName,
                title: card.title,
                frame: card.frame,
                isMinimized: visibility == .minimized,
                isHidden: false,
                isOnScreen: false,
                visibility: visibility,
                thumbnail: card.thumbnail
            )
        }
        return Self.sorted(refined)
    }

    /// AltTab 퍼지 필터(앱명 + 창 제목 부분 일치 및 서브시퀀스 매칭, 순수 Swift 로직 위임).
    public static func fuzzyFilter(_ cards: [LiveWindowCard], query: String) -> [LiveWindowCard] {
        let candidates = cards.enumerated().map { $0.element.toCandidate(zOrderIndex: $0.offset) }
        let rankedIDs = WindowSwitcherLogic.filterAndRank(candidates, query: query).map(\.id)
        let byID = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0) })
        return rankedIDs.compactMap { byID[$0] }
    }

    private func captureWindowThumbnails(windowIDs: [CGWindowID]) async -> [CGWindowID: CGImage] {
        guard !windowIDs.isEmpty else { return [:] }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else {
            return [:]
        }
        let targetSet = Set(windowIDs)
        let matched = content.windows.filter { targetSet.contains($0.windowID) && $0.isOnScreen }
        var result: [CGWindowID: CGImage] = [:]

        for scWin in matched.prefix(8) {
            let filter = SCContentFilter(desktopIndependentWindow: scWin)
            let cfg = SCStreamConfiguration()
            let aspect = max(0.3, min(3.0, scWin.frame.width / max(1, scWin.frame.height)))
            cfg.width = 320
            cfg.height = max(120, Int((320.0 / aspect).rounded()))
            cfg.scalesToFit = true
            cfg.showsCursor = false
            if let img = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) {
                result[scWin.windowID] = img
            }
        }
        return result
    }

    // MARK: - GlobalEventTapHub Integration (Drag-to-Edge, Global Shortcuts, Option+Tab & Loop)

    public func setAltTabSessionActive(_ active: Bool) {
        lock.lock()
        altTabSessionActive = active
        lock.unlock()
    }

    public func startEventTap() {
        lock.lock()
        guard eventTapToken == nil else {
            lock.unlock()
            return
        }
        lock.unlock()

        let mask = GlobalEventTapHub.mask(for: [
            .keyDown,
            .flagsChanged,
            .mouseMoved,
            .leftMouseDown,
            .leftMouseDragged,
            .leftMouseUp
        ])
        let token = GlobalEventTapHub.shared.register(
            owner: Self.ownerID,
            eventsOfInterest: mask,
            priority: 65
        ) { [weak self] type, event in
            guard let self else { return Unmanaged.passUnretained(event) }
            return self.handleTapEvent(type: type, event: event)
        }

        lock.lock()
        eventTapToken = token
        lock.unlock()
    }

    public func stopEventTap() {
        lock.lock()
        let token = eventTapToken
        eventTapToken = nil
        altTabSessionActive = false
        loopActive = false
        _ = throwMachine.handle(.appDeactivated)
        dragCandidatePID = 0
        dragStartFrame = nil
        isDraggingWindow = false
        didUnsnapDuringDrag = false
        dragDwell.reset()
        pendingDwellWork?.cancel()
        pendingDwellWork = nil
        dragSnapCancelledByEsc = false
        lock.unlock()
        if let token {
            GlobalEventTapHub.shared.unregister(token: token)
        }
    }

    private func handleTapEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        lock.lock()
        let cfg = settings
        let isLoop = loopActive
        let origin = loopOrigin
        let isAltTabActive = altTabSessionActive
        lock.unlock()

        // 0. Rectangle 표준 전역 스냅 단축키 (⌃⌥←/→/↑/↓/↩/C/⌫/U/I/J/K/D/F/G/E/T, ⌃⌥⌘←/→)
        // 같은 1/2 단축키를 반복해서 누르면 1/2 -> 2/3 -> 1/3 순으로 순환한다.
        if type == .keyDown && cfg.globalShortcutsEnabled {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if let action = Self.resolveGlobalSnapShortcut(keyCode: keyCode, flags: event.flags) {
                let showGhost = cfg.showGhostPreview
                let cb = onGlobalShortcutExecuted
                let todoCB = onTodoModeToggled
                DispatchQueue.main.async {
                    if case .toggleTodoMode = action {
                        let outcome = WindowBroker.shared.toggleTodoMode()
                        todoCB?(outcome)
                        return
                    }
                    guard let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
                    switch action {
                    case .snap(let preset):
                        if let applied = WindowBroker.shared.snapWindowWithCycling(pid: frontPID, basePreset: preset),
                           showGhost {
                            cb?(applied)
                        }
                    case .restore:
                        _ = WindowBroker.shared.restorePreSnapFrame(pid: frontPID)
                    case .moveMonitor(let dir):
                        _ = WindowBroker.shared.moveWindowToMonitor(pid: frontPID, direction: dir)
                    case .toggleTodoMode:
                        break
                    }
                }
                return nil
            }
        }

        // 1. AltTab: Option+Tab (keyCode 48) 및 Option 키 해제 확정
        if type == .keyDown && cfg.altTabEnabled {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags
            if keyCode == 48 && flags.contains(.maskAlternate) && !flags.contains(.maskCommand) {
                let backward = flags.contains(.maskShift)
                lock.lock()
                altTabSessionActive = true
                lock.unlock()
                let cb = onAltTabRequested
                DispatchQueue.main.async { cb?(backward) }
                return nil
            }
        }
        if type == .flagsChanged && isAltTabActive && !event.flags.contains(.maskAlternate) {
            lock.lock()
            altTabSessionActive = false
            let cb = onAltTabOptionReleased
            lock.unlock()
            DispatchQueue.main.async { cb?() }
        }

        // 2. Drag-to-Edge Window Snap (가장자리 머무름 딜레이 후 글래스 프리뷰 + Esc 취소 지원)
        if cfg.dragToEdgeEnabled {
            switch type {
            case .leftMouseDown:
                handleDragMouseDown()
            case .leftMouseDragged:
                handleDragMouseDragged(
                    event: event,
                    unsnapEnabled: cfg.unsnapOnDrag,
                    delaySeconds: TimeInterval(cfg.dragSnapDelayMs) / 1000.0,
                    allowTopMaximize: cfg.topEdgeMaximizeEnabled
                )
            case .leftMouseUp:
                handleDragMouseUp()
            case .keyDown:
                // 드래그 중 Esc(53)를 누르면 무장된 스냅 프리뷰를 즉시 취소하여 현재 크기를 유지한다.
                if event.getIntegerValueField(.keyboardEventKeycode) == 53 {
                    cancelActiveDragSnapByEsc()
                }
            default:
                break
            }
        }

        // 2.5. Window Throw (up to 16 directions, hysteresis, live preview, Esc cancel)
        if cfg.windowThrowEnabled {
            if type == .keyDown && event.getIntegerValueField(.keyboardEventKeycode) == 53 {
                lock.lock()
                let effect = throwMachine.handle(.escapePressed)
                let cancelCB = onWindowThrowCancelled
                lock.unlock()
                if case .cancel = effect {
                    DispatchQueue.main.async { cancelCB?() }
                    return nil
                }
            }
            if type == .flagsChanged {
                let matched = cfg.windowThrowTrigger.matches(flags: event.flags)
                let pMaxY = Self.primaryDisplayHeight()
                let cursor = WindowCoordinateSpace.axPointToAppKit(point: event.location, primaryMaxY: pMaxY)
                lock.lock()
                throwMachine.directionCount = cfg.windowThrowDirections
                let effect = throwMachine.handle(matched ? .triggerDown(cursor: cursor, displayIndex: nil) : .triggerReleased)
                let previewCB = onWindowThrowPreviewChanged
                let commitCB = onWindowThrowCommitted
                lock.unlock()
                switch effect {
                case .showPreview(let o, let c, let d, let res):
                    DispatchQueue.main.async { previewCB?(o, c, d, res) }
                case .commit(let preset, let d):
                    DispatchQueue.main.async { commitCB?(preset, d) }
                case .cancel, .none:
                    break
                }
                if matched { return Unmanaged.passUnretained(event) }
            }
            if type == .mouseMoved {
                let pMaxY = Self.primaryDisplayHeight()
                let cursor = WindowCoordinateSpace.axPointToAppKit(point: event.location, primaryMaxY: pMaxY)
                lock.lock()
                let effect = throwMachine.handle(.pointerMoved(cursor: cursor, displayIndex: nil))
                let previewCB = onWindowThrowPreviewChanged
                lock.unlock()
                if case .showPreview(let o, let c, let d, let res) = effect {
                    DispatchQueue.main.async { previewCB?(o, c, d, res) }
                }
            }
        }

        // 3. Loop Radial Trigger (Control+Shift or configured modifier + key)
        if type == .flagsChanged && cfg.loopRadialEnabled {
            let flags = event.flags
            let triggered: Bool
            switch cfg.loopTriggerKey {
            case .option:
                triggered = flags.contains(.maskAlternate) && flags.contains(.maskControl)
            case .control:
                triggered = flags.contains(.maskControl) && flags.contains(.maskShift)
            case .commandShift:
                triggered = flags.contains(.maskCommand) && flags.contains(.maskShift) && flags.contains(.maskAlternate)
            }

            if triggered && !isLoop {
                let pMaxY = Self.primaryDisplayHeight()
                let cursor = WindowCoordinateSpace.axPointToAppKit(point: event.location, primaryMaxY: pMaxY)
                lock.lock()
                loopActive = true
                loopOrigin = cursor
                lastLoopPreset = "maximize"
                lock.unlock()
                let res = Self.resolveRadialPreset(origin: cursor, cursor: cursor, extendedThirds: cfg.extendedThirdsRing)
                let cb = onLoopSessionUpdated
                DispatchQueue.main.async { cb?(cursor, cursor, res) }
            } else if !triggered && isLoop {
                lock.lock()
                loopActive = false
                let chosen = lastLoopPreset
                lock.unlock()
                let cb = onLoopSessionCommitted
                DispatchQueue.main.async { cb?(chosen) }
            }
        }

        if type == .mouseMoved && isLoop {
            let pMaxY = Self.primaryDisplayHeight()
            let cursor = WindowCoordinateSpace.axPointToAppKit(point: event.location, primaryMaxY: pMaxY)
            let res = Self.resolveRadialPreset(origin: origin, cursor: cursor, extendedThirds: cfg.extendedThirdsRing)
            lock.lock()
            lastLoopPreset = res.preset
            lock.unlock()
            let cb = onLoopSessionUpdated
            DispatchQueue.main.async { cb?(origin, cursor, res) }
        }

        return Unmanaged.passUnretained(event)
    }

    // MARK: - Drag-to-Edge Window Snap Helpers (Zero-Interference Pass-Through)

    private func handleDragMouseDown() {
        lock.lock()
        dragCandidatePID = 0
        dragStartFrame = nil
        isDraggingWindow = false
        didUnsnapDuringDrag = false
        dragDwell.reset()
        pendingDwellWork?.cancel()
        pendingDwellWork = nil
        dragSnapCancelledByEsc = false
        lastDragProbeTime = 0
        lock.unlock()

        DispatchQueue.main.async { [weak self] in
            guard let self, let front = NSWorkspace.shared.frontmostApplication else { return }
            let pid = front.processIdentifier
            guard let frame = WindowBroker.shared.readFocusedWindowFrame(pid: pid) else { return }
            self.lock.lock()
            self.dragCandidatePID = pid
            self.dragStartFrame = frame
            self.lock.unlock()
        }
    }

    private func cancelActiveDragSnapByEsc() {
        lock.lock()
        let wasDragging = isDraggingWindow
        let hadArmed = dragDwell.armedPreset != nil
        guard wasDragging || hadArmed else {
            lock.unlock()
            return
        }
        dragSnapCancelledByEsc = true
        dragDwell.reset()
        pendingDwellWork?.cancel()
        pendingDwellWork = nil
        let cb = onDragSnapPreviewChanged
        lock.unlock()
        if hadArmed {
            DispatchQueue.main.async { cb?(nil, nil) }
        }
    }

    private func handleDragMouseDragged(
        event: CGEvent,
        unsnapEnabled: Bool,
        delaySeconds: TimeInterval,
        allowTopMaximize: Bool
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if dragSnapCancelledByEsc {
            lock.unlock()
            return
        }
        guard now - lastDragProbeTime >= 0.022 else {
            lock.unlock()
            return
        }
        lastDragProbeTime = now
        let candPID = dragCandidatePID
        let startFrame = dragStartFrame
        let alreadyDragging = isDraggingWindow
        let alreadyUnsnapped = didUnsnapDuringDrag
        lock.unlock()

        let cgLoc = event.location
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let pid: Int32
            let baseFrame: CGRect
            if candPID > 0, let sf = startFrame {
                pid = candPID
                baseFrame = sf
            } else if let front = NSWorkspace.shared.frontmostApplication,
                      let f = WindowBroker.shared.readFocusedWindowFrame(pid: front.processIdentifier) {
                pid = front.processIdentifier
                baseFrame = f
                self.lock.lock()
                self.dragCandidatePID = pid
                self.dragStartFrame = f
                self.lock.unlock()
                return
            } else {
                return
            }

            var dragging = alreadyDragging
            if !dragging {
                guard let cur = WindowBroker.shared.readFocusedWindowFrame(pid: pid) else { return }
                let moved = hypot(cur.origin.x - baseFrame.origin.x, cur.origin.y - baseFrame.origin.y)
                let sameSize = abs(cur.width - baseFrame.width) < 3 && abs(cur.height - baseFrame.height) < 3
                guard moved >= 8 && sameSize else { return }
                dragging = true
                self.lock.lock()
                self.isDraggingWindow = true
                self.lock.unlock()
            }

            if dragging && unsnapEnabled && !alreadyUnsnapped {
                self.lock.lock()
                self.didUnsnapDuringDrag = true
                self.lock.unlock()
                _ = WindowBroker.shared.unsnapWindowOnDragIfNeeded(pid: pid, cursorAX: cgLoc)
            }

            // 현재 커서가 위치한 모니터의 가장자리/코너 스냅 존 실시간 판정 (AX -> AppKit 좌표 변환)
            let screens = NSScreen.screens
            let pMaxY = WindowCoordinateSpace.primaryMaxY(from: WindowBroker.displayBounds(from: screens))
            let cursorAppKit = WindowCoordinateSpace.axPointToAppKit(point: cgLoc, primaryMaxY: pMaxY)
            var matchedPreset: String?
            var matchedDisplayIdx: Int?
            for (idx, screen) in screens.enumerated() {
                if let preset = Self.resolveDragEdgePreset(
                    cursor: cursorAppKit,
                    screenFrame: screen.frame,
                    visibleFrame: screen.visibleFrame,
                    allowTopMaximize: allowTopMaximize
                ) {
                    matchedPreset = preset
                    matchedDisplayIdx = idx
                    break
                }
            }

            let evalNow = ProcessInfo.processInfo.systemUptime
            self.lock.lock()
            guard self.isDraggingWindow && !self.dragSnapCancelledByEsc else {
                self.lock.unlock()
                return
            }
            let prevPendingPreset = self.dragDwell.pendingPreset
            let prevPendingDisplay = self.dragDwell.pendingDisplayIndex
            let changed = self.dragDwell.update(
                candidatePreset: matchedPreset,
                candidateDisplayIndex: matchedDisplayIdx,
                now: evalNow,
                delaySeconds: delaySeconds
            )
            let armedPreset = self.dragDwell.armedPreset
            let armedDisplay = self.dragDwell.armedDisplayIndex
            let pendingChanged = (self.dragDwell.pendingPreset != prevPendingPreset)
                || (self.dragDwell.pendingDisplayIndex != prevPendingDisplay)

            // 커서가 멈춰 있어도 머무름 시간이 지나면 자동으로 프리뷰를 무장하도록 1회성 타이머 예약
            if matchedPreset == nil {
                self.pendingDwellWork?.cancel()
                self.pendingDwellWork = nil
            } else if armedPreset == nil && (pendingChanged || self.pendingDwellWork == nil) && delaySeconds > 0 {
                self.pendingDwellWork?.cancel()
                let expectedPreset = matchedPreset
                let expectedDisplay = matchedDisplayIdx
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    let fireNow = ProcessInfo.processInfo.systemUptime
                    self.lock.lock()
                    guard self.isDraggingWindow,
                          !self.dragSnapCancelledByEsc,
                          self.dragDwell.pendingPreset == expectedPreset,
                          self.dragDwell.pendingDisplayIndex == expectedDisplay else {
                        self.lock.unlock()
                        return
                    }
                    let didArm = self.dragDwell.update(
                        candidatePreset: expectedPreset,
                        candidateDisplayIndex: expectedDisplay,
                        now: fireNow,
                        delaySeconds: delaySeconds
                    )
                    let nextPreset = self.dragDwell.armedPreset
                    let nextDisplay = self.dragDwell.armedDisplayIndex
                    let cb = self.onDragSnapPreviewChanged
                    self.pendingDwellWork = nil
                    self.lock.unlock()
                    if didArm {
                        cb?(nextDisplay, nextPreset)
                    }
                }
                self.pendingDwellWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delaySeconds + 0.008, execute: work)
            }
            let cb = self.onDragSnapPreviewChanged
            self.lock.unlock()

            if changed {
                cb?(armedDisplay, armedPreset)
            }
        }
    }

    private func handleDragMouseUp() {
        lock.lock()
        let pid = dragCandidatePID
        let preset = dragDwell.armedPreset
        let displayIdx = dragDwell.armedDisplayIndex
        let wasDragging = isDraggingWindow
        dragCandidatePID = 0
        dragStartFrame = nil
        isDraggingWindow = false
        didUnsnapDuringDrag = false
        dragDwell.reset()
        pendingDwellWork?.cancel()
        pendingDwellWork = nil
        dragSnapCancelledByEsc = false
        let previewCB = onDragSnapPreviewChanged
        let commitCB = onDragSnapCommitted
        lock.unlock()

        if wasDragging || preset != nil {
            DispatchQueue.main.async {
                previewCB?(nil, nil)
                if let preset, pid > 0 {
                    commitCB?(pid, preset, displayIdx)
                }
            }
        }
    }

    public func estimatedMemoryBytes() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return 32_768 + cachedThumbnailBytes
    }

    public func teardown() {
        stopEventTap()
        GlobalEventTapHub.shared.unregister(owner: Self.ownerID)
        DemandDrivenScheduler.shared.unregister(owner: Self.ownerID)
        lock.lock()
        cachedThumbnailBytes = 0
        lock.unlock()
    }
}
