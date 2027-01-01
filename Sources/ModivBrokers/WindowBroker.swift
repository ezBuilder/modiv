import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

// MARK: - Window Models

public struct WindowEntry: Sendable, Codable, Identifiable, Equatable {
    public var id: Int { windowID }
    public let windowID: Int
    public let pid: Int32
    public let appName: String
    public let title: String
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(
        windowID: Int,
        pid: Int32,
        appName: String,
        title: String,
        x: Double,
        y: Double,
        width: Double,
        height: Double
    ) {
        self.windowID = windowID
        self.pid = pid
        self.appName = appName
        self.title = title
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public func toDictionary() -> [String: Any] {
        [
            "window_id": windowID,
            "pid": Int(pid),
            "app_name": appName,
            "title": title,
            "x": Int(x.rounded()),
            "y": Int(y.rounded()),
            "width": Int(width.rounded()),
            "height": Int(height.rounded())
        ]
    }
}

public enum WindowLayoutCategory: String, CaseIterable, Sendable, Identifiable {
    case halves
    case quarters
    case thirds
    case sixths
    case focus

    public var id: String { rawValue }
}

/// 20+ 상용 레이아웃 프리셋 메타데이터(시각 미니 프리뷰 정규화 사각형 포함).
public struct WindowLayoutPresetSpec: Identifiable, Sendable, Equatable {
    public let id: String
    public let category: WindowLayoutCategory
    public let titleKo: String
    public let titleEn: String
    public let shortcutHint: String
    public let normalizedRect: CGRect

    public init(
        id: String,
        category: WindowLayoutCategory,
        titleKo: String,
        titleEn: String,
        shortcutHint: String,
        normalizedRect: CGRect
    ) {
        self.id = id
        self.category = category
        self.titleKo = titleKo
        self.titleEn = titleEn
        self.shortcutHint = shortcutHint
        self.normalizedRect = normalizedRect
    }
}

public enum MonitorDirection: String, Sendable {
    case next
    case previous
}

public enum WindowStashEdge: String, Codable, Sendable, CaseIterable {
    case left
    case right
}

public enum TodoModeToggleOutcome: Sendable, Equatable {
    case enabled
    case disabled(restored: Bool)
    case missingConfig
    case appNotRunning
    case accessibilityRequired
}

public struct StashedWindowRecord: Identifiable, Codable, Sendable, Equatable {
    public var id: String { "\(pid):\(windowID)" }
    public let windowID: Int
    public let pid: Int32
    public let appName: String
    public let title: String
    public let edge: WindowStashEdge
    public let originalX: Double
    public let originalY: Double
    public let originalWidth: Double
    public let originalHeight: Double
    public let peekWidth: Double
    public let lastFailureReason: StashFailureReason?

    public var originalRect: CGRect {
        CGRect(x: originalX, y: originalY, width: originalWidth, height: originalHeight)
    }

    public init(
        windowID: Int,
        pid: Int32,
        appName: String,
        title: String,
        edge: WindowStashEdge,
        originalRect: CGRect,
        peekWidth: Double = 28,
        lastFailureReason: StashFailureReason? = nil
    ) {
        self.windowID = windowID
        self.pid = pid
        self.appName = appName
        self.title = title
        self.edge = edge
        self.originalX = originalRect.origin.x
        self.originalY = originalRect.origin.y
        self.originalWidth = originalRect.size.width
        self.originalHeight = originalRect.size.height
        self.peekWidth = peekWidth
        self.lastFailureReason = lastFailureReason
    }
}

public struct WorkspaceWindowSlot: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let bundleID: String
    public let appName: String
    public let titleHint: String
    public let displayIndex: Int
    public let displayUUID: String?
    public let normalizedX: Double
    public let normalizedY: Double
    public let normalizedW: Double
    public let normalizedH: Double

    public init(
        id: UUID = UUID(),
        bundleID: String,
        appName: String,
        titleHint: String = "",
        displayIndex: Int = 0,
        displayUUID: String? = nil,
        normalizedX: Double,
        normalizedY: Double,
        normalizedW: Double,
        normalizedH: Double
    ) {
        self.id = id
        self.bundleID = bundleID
        self.appName = appName
        self.titleHint = titleHint
        self.displayIndex = displayIndex
        self.displayUUID = displayUUID
        self.normalizedX = normalizedX
        self.normalizedY = normalizedY
        self.normalizedW = normalizedW
        self.normalizedH = normalizedH
    }

    private enum CodingKeys: String, CodingKey {
        case id, bundleID, appName, titleHint, displayIndex, displayUUID, normalizedX, normalizedY, normalizedW, normalizedH
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let bid = try c.decode(String.self, forKey: .bundleID).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bid.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .bundleID, in: c, debugDescription: "Empty bundleID")
        }
        let nx = try c.decode(Double.self, forKey: .normalizedX)
        let ny = try c.decode(Double.self, forKey: .normalizedY)
        let nw = try c.decode(Double.self, forKey: .normalizedW)
        let nh = try c.decode(Double.self, forKey: .normalizedH)
        guard nx.isFinite, ny.isFinite, nw.isFinite, nh.isFinite, nw > 0, nh > 0 else {
            throw DecodingError.dataCorruptedError(forKey: .normalizedW, in: c, debugDescription: "Invalid normalized slot frame")
        }
        self.id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        self.bundleID = bid
        self.appName = (try? c.decodeIfPresent(String.self, forKey: .appName)) ?? bid
        self.titleHint = (try? c.decodeIfPresent(String.self, forKey: .titleHint)) ?? ""
        self.displayIndex = max(0, (try? c.decodeIfPresent(Int.self, forKey: .displayIndex)) ?? 0)
        self.displayUUID = try? c.decodeIfPresent(String.self, forKey: .displayUUID)
        self.normalizedX = max(0, min(1, nx))
        self.normalizedY = max(0, min(1, ny))
        self.normalizedW = max(0.05, min(1, nw))
        self.normalizedH = max(0.05, min(1, nh))
    }
}

public struct WorkspaceSnapshot: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let iconSymbol: String
    public let createdAt: Date
    public let displayCount: Int
    public let slots: [WorkspaceWindowSlot]

    public init(
        id: UUID = UUID(),
        name: String,
        iconSymbol: String = "macwindow.on.rectangle",
        createdAt: Date = Date(),
        displayCount: Int = 1,
        slots: [WorkspaceWindowSlot]
    ) {
        self.id = id
        self.name = name
        self.iconSymbol = iconSymbol
        self.createdAt = createdAt
        self.displayCount = displayCount
        self.slots = slots
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, iconSymbol, createdAt, displayCount, slots
    }

    private struct FailableSlot: Decodable {
        let value: WorkspaceWindowSlot?
        init(from decoder: Decoder) throws {
            self.value = try? WorkspaceWindowSlot(from: decoder)
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawName = try c.decode(String.self, forKey: .name).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawName.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .name, in: c, debugDescription: "Empty workspace name")
        }
        self.id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        self.name = rawName
        self.iconSymbol = (try? c.decodeIfPresent(String.self, forKey: .iconSymbol)) ?? "macwindow.on.rectangle"
        self.createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        self.displayCount = max(1, (try? c.decodeIfPresent(Int.self, forKey: .displayCount)) ?? 1)
        let failableSlots = (try? c.decodeIfPresent([FailableSlot].self, forKey: .slots)) ?? []
        self.slots = failableSlots.compactMap(\.value)
    }
}

public struct WorkspaceRestoreResult: Sendable, Equatable {
    public let restoredCount: Int
    public let skippedCount: Int
    public let trusted: Bool
    public let skippedDetails: [WorkspaceRestoreSkip]

    public init(
        restoredCount: Int,
        skippedCount: Int,
        trusted: Bool,
        skippedDetails: [WorkspaceRestoreSkip] = []
    ) {
        self.restoredCount = restoredCount
        self.skippedCount = skippedCount
        self.trusted = trusted
        self.skippedDetails = skippedDetails
    }
}

public struct AppWindowRule: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let bundleID: String
    public let appName: String
    public var preset: String
    public var displayIndex: Int
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        bundleID: String,
        appName: String,
        preset: String,
        displayIndex: Int = 0,
        enabled: Bool = true
    ) {
        self.id = id
        self.bundleID = bundleID
        self.appName = appName
        self.preset = preset
        self.displayIndex = displayIndex
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, bundleID, appName, preset, displayIndex, enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let bid = try c.decode(String.self, forKey: .bundleID).trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPreset = try c.decode(String.self, forKey: .preset).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bid.isEmpty, !rawPreset.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .bundleID, in: c, debugDescription: "Invalid app rule")
        }
        self.id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        self.bundleID = bid
        self.appName = (try? c.decodeIfPresent(String.self, forKey: .appName)) ?? bid
        self.preset = rawPreset
        self.displayIndex = max(0, (try? c.decodeIfPresent(Int.self, forKey: .displayIndex)) ?? 0)
        self.enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
    }
}

// MARK: - WindowBroker

/// 플래그십 #9 윈도우 스튜디오 저수준 AXUIElement 브로커.
/// - 20+종 레이아웃 + 커스텀 Gap + 모니터 이동 + 화면 가장자리 Window Stashing
/// - 멀티모니터 워크스페이스 스냅샷 저장/복원 + 앱별 자동 배치 규칙 (100% 무-SIP)
public final class WindowBroker: @unchecked Sendable {
    public static let shared = WindowBroker()

    private let lock = NSLock()
    private var _windowGapPx: Double = 8.0
    private var stashedStore = StashStateStore()
    private var stashedElementHashes: [String: UInt] = [:]
    private var preSnapStore = PreSnapFrameStore()
    private var snapCycleTracker = SnapCycleTracker()
    private var workspaces: [WorkspaceSnapshot] = []
    private var appRules: [AppWindowRule] = []
    private var workspacesCorrupt: Bool = false
    private var appRulesCorrupt: Bool = false
    private var didRecoverStashes: Bool = false
    private var todoConfig = TodoModeConfig()
    private var todoRuntime = TodoModeRuntimeState.inactive
    private var observerGeneration: UInt64 = 0
    private var launchObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?

    public var onPersistGap: (@Sendable (Double) -> Void)?
    public var onPersistWorkspaces: (@Sendable (String) -> Void)?
    public var onPersistAppRules: (@Sendable (String) -> Void)?
    public var onPersistStashed: (@Sendable (String) -> Void)?
    public var onPersistTodoConfig: (@Sendable (String) -> Void)?
    public var onTodoModeStateChanged: (@Sendable (_ isActive: Bool) -> Void)?
    public var onTodoTargetAppTerminated: (@Sendable (_ appName: String) -> Void)?

    public init() {}

    deinit {
        stopAppRuleObserver()
    }

    // MARK: - 22 Layout Preset Catalog

    public static let layoutCatalog: [WindowLayoutPresetSpec] = [
        // Halves (4)
        WindowLayoutPresetSpec(id: "left", category: .halves, titleKo: "왼쪽 1/2", titleEn: "Left Half", shortcutHint: "⌃⌥←", normalizedRect: CGRect(x: 0, y: 0, width: 0.5, height: 1)),
        WindowLayoutPresetSpec(id: "right", category: .halves, titleKo: "오른쪽 1/2", titleEn: "Right Half", shortcutHint: "⌃⌥→", normalizedRect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)),
        WindowLayoutPresetSpec(id: "top", category: .halves, titleKo: "상단 1/2", titleEn: "Top Half", shortcutHint: "⌃⌥↑", normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 0.5)),
        WindowLayoutPresetSpec(id: "bottom", category: .halves, titleKo: "하단 1/2", titleEn: "Bottom Half", shortcutHint: "⌃⌥↓", normalizedRect: CGRect(x: 0, y: 0.5, width: 1, height: 0.5)),
        // Quarters (4)
        WindowLayoutPresetSpec(id: "top_left", category: .quarters, titleKo: "좌상단 1/4", titleEn: "Top Left", shortcutHint: "⌃⌥U", normalizedRect: CGRect(x: 0, y: 0, width: 0.5, height: 0.5)),
        WindowLayoutPresetSpec(id: "top_right", category: .quarters, titleKo: "우상단 1/4", titleEn: "Top Right", shortcutHint: "⌃⌥I", normalizedRect: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)),
        WindowLayoutPresetSpec(id: "bottom_left", category: .quarters, titleKo: "좌하단 1/4", titleEn: "Bottom Left", shortcutHint: "⌃⌥J", normalizedRect: CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)),
        WindowLayoutPresetSpec(id: "bottom_right", category: .quarters, titleKo: "우하단 1/4", titleEn: "Bottom Right", shortcutHint: "⌃⌥K", normalizedRect: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)),
        // Thirds & Two-Thirds (5)
        WindowLayoutPresetSpec(id: "left_third", category: .thirds, titleKo: "좌측 1/3", titleEn: "First Third", shortcutHint: "⌃⌥D", normalizedRect: CGRect(x: 0, y: 0, width: 1.0/3.0, height: 1)),
        WindowLayoutPresetSpec(id: "center_third", category: .thirds, titleKo: "중앙 1/3", titleEn: "Center Third", shortcutHint: "⌃⌥F", normalizedRect: CGRect(x: 1.0/3.0, y: 0, width: 1.0/3.0, height: 1)),
        WindowLayoutPresetSpec(id: "right_third", category: .thirds, titleKo: "우측 1/3", titleEn: "Last Third", shortcutHint: "⌃⌥G", normalizedRect: CGRect(x: 2.0/3.0, y: 0, width: 1.0/3.0, height: 1)),
        WindowLayoutPresetSpec(id: "left_two_thirds", category: .thirds, titleKo: "좌측 2/3", titleEn: "First Two Thirds", shortcutHint: "⌃⌥E", normalizedRect: CGRect(x: 0, y: 0, width: 2.0/3.0, height: 1)),
        WindowLayoutPresetSpec(id: "right_two_thirds", category: .thirds, titleKo: "우측 2/3", titleEn: "Last Two Thirds", shortcutHint: "⌃⌥T", normalizedRect: CGRect(x: 1.0/3.0, y: 0, width: 2.0/3.0, height: 1)),
        // Sixths (6)
        WindowLayoutPresetSpec(id: "sixth_1", category: .sixths, titleKo: "6분할 좌상", titleEn: "Top Left Sixth", shortcutHint: "⌃⇧1", normalizedRect: CGRect(x: 0, y: 0, width: 1.0/3.0, height: 0.5)),
        WindowLayoutPresetSpec(id: "sixth_2", category: .sixths, titleKo: "6분할 중상", titleEn: "Top Center Sixth", shortcutHint: "⌃⇧2", normalizedRect: CGRect(x: 1.0/3.0, y: 0, width: 1.0/3.0, height: 0.5)),
        WindowLayoutPresetSpec(id: "sixth_3", category: .sixths, titleKo: "6분할 우상", titleEn: "Top Right Sixth", shortcutHint: "⌃⇧3", normalizedRect: CGRect(x: 2.0/3.0, y: 0, width: 1.0/3.0, height: 0.5)),
        WindowLayoutPresetSpec(id: "sixth_4", category: .sixths, titleKo: "6분할 좌하", titleEn: "Bottom Left Sixth", shortcutHint: "⌃⇧4", normalizedRect: CGRect(x: 0, y: 0.5, width: 1.0/3.0, height: 0.5)),
        WindowLayoutPresetSpec(id: "sixth_5", category: .sixths, titleKo: "6분할 중하", titleEn: "Bottom Center Sixth", shortcutHint: "⌃⇧5", normalizedRect: CGRect(x: 1.0/3.0, y: 0.5, width: 1.0/3.0, height: 0.5)),
        WindowLayoutPresetSpec(id: "sixth_6", category: .sixths, titleKo: "6분할 우하", titleEn: "Bottom Right Sixth", shortcutHint: "⌃⇧6", normalizedRect: CGRect(x: 2.0/3.0, y: 0.5, width: 1.0/3.0, height: 0.5)),
        // Focus & Maximize (3)
        WindowLayoutPresetSpec(id: "center", category: .focus, titleKo: "중앙 집중", titleEn: "Center Focus", shortcutHint: "⌃⌥C", normalizedRect: CGRect(x: 0.14, y: 0.11, width: 0.72, height: 0.78)),
        WindowLayoutPresetSpec(id: "almost_maximize", category: .focus, titleKo: "여백 최대화", titleEn: "Almost Maximize", shortcutHint: "⌃⌥A", normalizedRect: CGRect(x: 0.05, y: 0.05, width: 0.90, height: 0.90)),
        WindowLayoutPresetSpec(id: "maximize", category: .focus, titleKo: "최대화", titleEn: "Maximize", shortcutHint: "⌃⌥↩", normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1))
    ]

    public static func presetSpec(for id: String) -> WindowLayoutPresetSpec? {
        layoutCatalog.first { $0.id == id }
    }

    // MARK: - Gap Setting

    public var windowGapPx: Double {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _windowGapPx
        }
        set {
            let clamped = max(0, min(36, newValue))
            lock.lock()
            _windowGapPx = clamped
            let persist = onPersistGap
            lock.unlock()
            persist?(clamped)
        }
    }

    // MARK: - Core AX Queries & Actions (Backward Compatible)

    public func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    public func listWindows() -> [WindowEntry] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let infoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        var entries: [WindowEntry] = []
        for dict in infoList {
            let layer = dict[kCGWindowLayer as String] as? Int ?? 0
            guard layer == 0 else { continue }
            guard let boundsDict = dict[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width >= 80, bounds.height >= 60 else {
                continue
            }
            let pid = dict[kCGWindowOwnerPID as String] as? Int32 ?? 0
            let appName = dict[kCGWindowOwnerName as String] as? String ?? ""
            let title = dict[kCGWindowName as String] as? String ?? ""
            let wid = dict[kCGWindowNumber as String] as? Int ?? 0
            guard !appName.isEmpty else { continue }

            entries.append(WindowEntry(
                windowID: wid,
                pid: pid,
                appName: appName,
                title: title,
                x: bounds.origin.x,
                y: bounds.origin.y,
                width: bounds.size.width,
                height: bounds.size.height
            ))
        }
        return entries
    }

    @discardableResult
    public func focusApp(pid: Int32) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
        return app.activate(options: [])
    }

    @discardableResult
    public func raiseWindow(pid: Int32, windowTitle: String? = nil, targetFrame: CGRect? = nil) -> Bool {
        if let app = NSRunningApplication(processIdentifier: pid), app.isHidden {
            app.unhide()
        }
        let activated = focusApp(pid: pid)
        guard AXIsProcessTrusted() else { return activated }
        guard let win = resolveAXWindow(pid: pid, matchingTitle: windowTitle, targetFrame: targetFrame) else { return activated }
        // 최소화되어 있으면 복원
        var minRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute as CFString, &minRef) == .success,
           let isMin = minRef as? Bool, isMin {
            _ = AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        _ = AXUIElementPerformAction(win, kAXRaiseAction as CFString)
        return true
    }

    @discardableResult
    public func minimizeWindow(pid: Int32, windowTitle: String? = nil, targetFrame: CGRect? = nil) -> Bool {
        guard AXIsProcessTrusted(),
              let win = resolveAXWindow(pid: pid, matchingTitle: windowTitle, targetFrame: targetFrame) else {
            return false
        }
        return AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success
    }

    @discardableResult
    public func closeWindow(pid: Int32, windowTitle: String? = nil, targetFrame: CGRect? = nil) -> Bool {
        guard AXIsProcessTrusted(),
              let win = resolveAXWindow(pid: pid, matchingTitle: windowTitle, targetFrame: targetFrame, strictUnique: true) else {
            return false
        }
        var closeBtnRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(win, kAXCloseButtonAttribute as CFString, &closeBtnRef) == .success,
              let btn = closeBtnRef else {
            return false
        }
        return AXUIElementPerformAction(btn as! AXUIElement, kAXPressAction as CFString) == .success
    }

    /// 22종 레이아웃 프리셋 + 커스텀 Gap 적용 즉시 스냅 (스냅 전 원본 크기 자동 백업 -> 언스냅/복원 지원).
    @discardableResult
    public func snapWindow(
        pid: Int32,
        preset: String,
        gapOverride: CGFloat? = nil,
        displayIndex: Int? = nil
    ) -> Bool {
        guard AXIsProcessTrusted(),
              let windowElement = resolveAXWindow(pid: pid, matchingTitle: nil) else {
            return false
        }
        let screens = NSScreen.screens
        let targetScreen: NSScreen?
        if let displayIndex, displayIndex >= 0, displayIndex < screens.count {
            targetScreen = screens[displayIndex]
        } else {
            targetScreen = screenContainingWindow(windowElement) ?? NSScreen.main ?? screens.first
        }
        guard let screen = targetScreen else { return false }

        let key = windowFrameKey(pid: pid, element: windowElement)
        // 최초 스냅 전 원본 크기를 창별로 보존해 언스냅(드래그 복원 / ⌃⌥⌫) 시 원래 크기로 되돌린다.
        if let cur = readAXFrame(of: windowElement) {
            lock.lock()
            preSnapStore.saveIfAbsent(for: key, frame: cur)
            lock.unlock()
        }

        let resolvedDisplayIdx = screens.firstIndex(of: screen) ?? 0
        let axVisible = effectiveAXVisibleFrame(for: screen, displayIndex: resolvedDisplayIdx, excludingPID: pid)
        let gap = gapOverride ?? CGFloat(windowGapPx)
        let rect = targetRect(for: preset, visibleBounds: axVisible, gap: gap)
        let applied = applyAXFrame(rect, to: windowElement)
        if applied {
            lock.lock()
            snapCycleTracker.reset(windowKey: key)
            lock.unlock()
        }
        return applied
    }

    /// Rectangle-style repeated snap shortcut execution (`1/2 -> 2/3 -> 1/3 -> 1/2`).
    /// Returns the applied preset ID (or `nil` if the snap failed).
    @discardableResult
    public func snapWindowWithCycling(
        pid: Int32,
        basePreset: String,
        gapOverride: CGFloat? = nil,
        displayIndex: Int? = nil,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> String? {
        guard AXIsProcessTrusted(),
              let windowElement = resolveAXWindow(pid: pid, matchingTitle: nil) else {
            return nil
        }
        let screens = NSScreen.screens
        let targetScreen: NSScreen?
        if let displayIndex, displayIndex >= 0, displayIndex < screens.count {
            targetScreen = screens[displayIndex]
        } else {
            targetScreen = screenContainingWindow(windowElement) ?? NSScreen.main ?? screens.first
        }
        guard let screen = targetScreen else { return nil }

        let key = windowFrameKey(pid: pid, element: windowElement)
        let currentFrame = readAXFrame(of: windowElement)

        lock.lock()
        if let cur = currentFrame {
            preSnapStore.saveIfAbsent(for: key, frame: cur)
        }
        let cycle = snapCycleTracker.nextPreset(
            for: basePreset,
            windowKey: key,
            currentFrame: currentFrame,
            now: now
        )
        lock.unlock()

        let resolvedDisplayIdx = screens.firstIndex(of: screen) ?? 0
        let axVisible = effectiveAXVisibleFrame(for: screen, displayIndex: resolvedDisplayIdx, excludingPID: pid)
        let gap = gapOverride ?? CGFloat(windowGapPx)
        let rect = targetRect(for: cycle.preset, visibleBounds: axVisible, gap: gap)
        guard applyAXFrame(rect, to: windowElement) else { return nil }

        let actualFrame = readAXFrame(of: windowElement)
        lock.lock()
        snapCycleTracker.recordApplied(
            windowKey: key,
            basePreset: basePreset,
            stepIndex: cycle.stepIndex,
            requestedFrame: rect,
            actualFrame: actualFrame,
            now: now
        )
        lock.unlock()
        return cycle.preset
    }

    /// 현재 전면/특정 PID 창의 AX 프레임을 읽기 전용으로 조회한다(드래그-투-에지 감지용).
    public func readFocusedWindowFrame(pid: Int32) -> CGRect? {
        guard AXIsProcessTrusted(),
              let win = resolveAXWindow(pid: pid, matchingTitle: nil) else {
            return nil
        }
        return readAXFrame(of: win)
    }

    /// 스냅 이전의 원본 크기로 현재 창을 복원한다 (`⌃⌥⌫` 또는 언스냅).
    @discardableResult
    public func restorePreSnapFrame(pid: Int32) -> Bool {
        guard AXIsProcessTrusted(),
              let win = resolveAXWindow(pid: pid, matchingTitle: nil) else {
            return false
        }
        let key = windowFrameKey(pid: pid, element: win)
        lock.lock()
        let saved = preSnapStore.take(for: key)
        snapCycleTracker.reset(windowKey: key)
        lock.unlock()
        guard let saved else { return false }
        return applyAXFrame(saved, to: win)
    }

    /// 스냅되어 있던 창을 사용자가 다시 타이틀바로 드래그하기 시작할 때 원래 크기로 자연스럽게 언스냅한다.
    @discardableResult
    public func unsnapWindowOnDragIfNeeded(pid: Int32, cursorAX: CGPoint) -> Bool {
        guard AXIsProcessTrusted(),
              let win = resolveAXWindow(pid: pid, matchingTitle: nil),
              let cur = readAXFrame(of: win) else {
            return false
        }
        let key = windowFrameKey(pid: pid, element: win)
        lock.lock()
        guard let saved = preSnapStore.frame(for: key) else {
            lock.unlock()
            return false
        }
        lock.unlock()
        // 이미 원래 크기와 거의 같으면 불필요한 리사이즈 생략
        if abs(cur.width - saved.width) < 12 && abs(cur.height - saved.height) < 12 {
            lock.lock()
            preSnapStore.remove(for: key)
            snapCycleTracker.reset(windowKey: key)
            lock.unlock()
            return false
        }
        lock.lock()
        preSnapStore.remove(for: key)
        snapCycleTracker.reset(windowKey: key)
        lock.unlock()
        let restoredX = (cursorAX.x - saved.width * 0.5).rounded()
        let restoredRect = CGRect(x: restoredX, y: cur.origin.y, width: saved.width, height: saved.height)
        return applyAXFrame(restoredRect, to: win)
    }

    // MARK: - Next / Previous Monitor Move (Ratio-Preserving)

    @discardableResult
    public func moveWindowToMonitor(pid: Int32, direction: MonitorDirection) -> Bool {
        let screens = NSScreen.screens
        guard screens.count > 1, AXIsProcessTrusted(),
              let win = resolveAXWindow(pid: pid, matchingTitle: nil),
              let currentRect = readAXFrame(of: win) else {
            return false
        }
        let displayBounds = Self.displayBounds(from: screens)
        let currentIndex = WindowDisplayPlanner.bestDisplayIndex(forAXRect: currentRect, in: displayBounds) ?? 0
        guard let targetIndex = WindowDisplayPlanner.adjacentDisplayIndex(
            from: currentIndex,
            direction: direction,
            in: displayBounds
        ) else {
            return false
        }
        let srcVisible = WindowCoordinateSpace.axVisibleFrame(for: displayBounds[currentIndex], allDisplays: displayBounds)
        let dstVisible = WindowCoordinateSpace.axVisibleFrame(for: displayBounds[targetIndex], allDisplays: displayBounds)
        let projected = Self.projectRect(currentRect, fromScreen: srcVisible, toScreen: dstVisible)
        return applyAXFrame(projected, to: win)
    }

    /// 모니터 간 창 비율 유지 좌표 투영(순수 테스트 가능).
    public static func projectRect(_ rect: CGRect, fromScreen: CGRect, toScreen: CGRect) -> CGRect {
        WindowDisplayPlanner.projectRect(rect, fromScreen: fromScreen, toScreen: toScreen)
    }

    // MARK: - Window Stashing (Screen Edge Hide / Reveal)

    public func stashedWindowsSnapshot() -> [StashedWindowRecord] {
        lock.lock()
        defer { lock.unlock() }
        return stashedStore.sortedRecords
    }

    @discardableResult
    public func stashWindow(pid: Int32, edge: WindowStashEdge, peekWidth: CGFloat = 28) -> StashedWindowRecord? {
        guard AXIsProcessTrusted(),
              let win = resolveAXWindow(pid: pid, matchingTitle: nil),
              let currentRect = readAXFrame(of: win),
              let screen = screenContainingWindow(win) ?? NSScreen.main ?? NSScreen.screens.first else {
            return nil
        }
        let elemHash = UInt(CFHash(win))
        let wid = resolveWindowID(pid: pid, element: win, frame: currentRect, fallbackHash: elemHash)
        let key = WindowStashLogic.makeStashKey(pid: pid, windowID: wid)

        lock.lock()
        let originalRect = stashedStore.effectiveOriginalRect(pid: pid, windowID: wid, currentRect: currentRect)
        lock.unlock()

        let visible = axVisibleFrame(for: screen)
        let stashedFrame = Self.stashedRect(original: originalRect, visibleBounds: visible, edge: edge, peekWidth: peekWidth)
        guard applyAXFrame(stashedFrame, to: win) else { return nil }

        let appName = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "App"
        let title = readAXTitle(of: win) ?? ""
        lock.lock()
        let record = stashedStore.recordStash(
            windowID: wid,
            pid: pid,
            appName: appName,
            title: title,
            edge: edge,
            currentRect: originalRect,
            peekWidth: Double(peekWidth)
        )
        stashedElementHashes[key] = elemHash
        lock.unlock()
        persistStashed()
        return record
    }

    /// Restores a single stashed window by its per-window key (`pid:windowID`).
    /// Removes the record only on success or if the window is confirmed closed.
    @discardableResult
    public func unstashWindow(id: String) -> Bool {
        lock.lock()
        guard let record = stashedStore.record(forKey: id) else {
            lock.unlock()
            return false
        }
        let elemHash = stashedElementHashes[id]
        lock.unlock()

        guard AXIsProcessTrusted() else {
            lock.lock()
            stashedStore.markFailure(key: id, reason: .accessibilityRequired)
            lock.unlock()
            persistStashed()
            return false
        }

        // Process is gone -> window is closed, clean up stale record.
        guard let app = NSRunningApplication(processIdentifier: record.pid), !app.isTerminated else {
            lock.lock()
            stashedStore.remove(key: id)
            stashedElementHashes.removeValue(forKey: id)
            lock.unlock()
            persistStashed()
            return false
        }

        // AX calls can block on an unresponsive app, so they run without holding the lock.
        let visibleRects = allAXVisibleRects()
        let target = WindowStashLogic.clampedRect(record.originalRect, into: visibleRects)
        let outcome: StashRestoreAttemptResult
        switch findAXWindowForUnstash(record: record, elementHash: elemHash) {
        case .found(let win):
            outcome = applyAXFrame(target, to: win) ? .restored : .rejected
        case .closed:
            outcome = .windowClosed
        case .unavailable:
            outcome = .unavailable
        }
        lock.lock()
        let restored = stashedStore.attemptUnstash(key: id, visibleRects: visibleRects) { _, _ in outcome }
        if stashedStore.record(forKey: id) == nil {
            stashedElementHashes.removeValue(forKey: id)
        }
        lock.unlock()
        if restored {
            _ = focusApp(pid: record.pid)
        }
        persistStashed()
        return restored
    }

    /// Backward-compatible per-PID unstash: restores all stashed windows belonging to `pid`.
    @discardableResult
    public func unstashWindow(pid: Int32) -> Bool {
        lock.lock()
        let keys = stashedStore.keys(forPID: pid)
        lock.unlock()
        guard !keys.isEmpty else { return false }
        var anyRestored = false
        for key in keys {
            if unstashWindow(id: key) {
                anyRestored = true
            }
        }
        return anyRestored
    }

    /// Removes a stashed record manually without attempting to move the window.
    public func dismissStashedWindow(id: String) {
        lock.lock()
        stashedStore.remove(key: id)
        stashedElementHashes.removeValue(forKey: id)
        lock.unlock()
        persistStashed()
    }

    public func unstashAll() {
        lock.lock()
        let allKeys = stashedStore.sortedRecords.map(\.id)
        lock.unlock()
        for key in allKeys {
            _ = unstashWindow(id: key)
        }
    }

    /// Restores windows left stashed by a previous run. Runs once per process: modules are activated
    /// again on every settings sync, and that must not pull back windows stashed in this session.
    public func recoverStashedWindowsOnce(load: () -> String?) {
        lock.lock()
        let first = !didRecoverStashes
        didRecoverStashes = true
        lock.unlock()
        guard first, let json = load() else { return }
        // Stash records only describe live windows, so an unreadable store holds nothing worth keeping.
        let persisted = WindowStashLogic.decodePersistedStashesJSON(json).items
        guard !persisted.isEmpty else { return }
        lock.lock()
        stashedStore.hydrate(from: persisted) { pid in
            NSRunningApplication(processIdentifier: pid)?.localizedName ?? "App"
        }
        lock.unlock()
        for record in persisted {
            _ = unstashWindow(id: record.id)
        }
    }

    private func persistStashed() {
        lock.lock()
        let json = stashedStore.persistedJSON()
        let persist = onPersistStashed
        lock.unlock()
        persist?(json)
    }

    /// 화면 가장자리 스태시 목표 프레임 계산(순수 테스트 가능).
    public static func stashedRect(
        original: CGRect,
        visibleBounds: CGRect,
        edge: WindowStashEdge,
        peekWidth: CGFloat = 28
    ) -> CGRect {
        WindowDisplayPlanner.stashedRect(
            original: original,
            visibleBounds: visibleBounds,
            edge: edge,
            peekWidth: peekWidth
        )
    }

    // MARK: - Multi-Monitor Workspace Snapshots

    public func workspacesSnapshot() -> [WorkspaceSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        return workspaces
    }

    public func isWorkspacesDataCorrupt() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return workspacesCorrupt
    }

    @discardableResult
    public func captureCurrentWorkspace(name: String, iconSymbol: String = "macwindow.on.rectangle") -> WorkspaceSnapshot {
        let screens = NSScreen.screens
        let displayBounds = Self.displayBounds(from: screens)
        let axScreens = displayBounds.map { WindowCoordinateSpace.axVisibleFrame(for: $0, allDisplays: displayBounds) }
        let displayUUIDs = screens.map { Self.persistentDisplayUUID(for: $0) }
        let entries = listWindows()
        let myPID = ProcessInfo.processInfo.processIdentifier

        var slots: [WorkspaceWindowSlot] = []
        for entry in entries where entry.pid != myPID {
            guard let app = NSRunningApplication(processIdentifier: entry.pid),
                  let bundleID = app.bundleIdentifier, !bundleID.isEmpty else {
                continue
            }
            let rect = CGRect(x: entry.x, y: entry.y, width: entry.width, height: entry.height)
            let dIdx = WindowDisplayPlanner.bestDisplayIndex(forAXRect: rect, in: displayBounds) ?? 0
            let dUUID = displayUUIDs.indices.contains(dIdx) ? displayUUIDs[dIdx] : nil
            let vis = axScreens.indices.contains(dIdx)
                ? axScreens[dIdx]
                : CGRect(x: 0, y: 25, width: 1440, height: 875)
            let nx = max(0, min(1, (rect.minX - vis.minX) / max(1, vis.width)))
            let ny = max(0, min(1, (rect.minY - vis.minY) / max(1, vis.height)))
            let nw = max(0.1, min(1, rect.width / max(1, vis.width)))
            let nh = max(0.1, min(1, rect.height / max(1, vis.height)))

            slots.append(WorkspaceWindowSlot(
                bundleID: bundleID,
                appName: entry.appName,
                titleHint: entry.title,
                displayIndex: dIdx,
                displayUUID: dUUID,
                normalizedX: nx,
                normalizedY: ny,
                normalizedW: nw,
                normalizedH: nh
            ))
        }

        let snap = WorkspaceSnapshot(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Workspace" : name,
            iconSymbol: iconSymbol,
            displayCount: max(1, screens.count),
            slots: slots
        )
        saveWorkspace(snap)
        return snap
    }

    public func saveWorkspace(_ snapshot: WorkspaceSnapshot) {
        lock.lock()
        workspaces.removeAll { $0.id == snapshot.id }
        workspaces.insert(snapshot, at: 0)
        let copy = workspaces
        let shouldPersist = !workspacesCorrupt
        let persist = onPersistWorkspaces
        lock.unlock()
        if shouldPersist {
            persist?(Self.encodeWorkspacesJSON(copy))
        }
    }

    public func deleteWorkspace(id: UUID) {
        lock.lock()
        workspaces.removeAll { $0.id == id }
        let copy = workspaces
        let shouldPersist = !workspacesCorrupt
        let persist = onPersistWorkspaces
        lock.unlock()
        if shouldPersist {
            persist?(Self.encodeWorkspacesJSON(copy))
        }
    }

    public func restoreWorkspace(_ snapshot: WorkspaceSnapshot) -> WorkspaceRestoreResult {
        guard AXIsProcessTrusted() else {
            return WorkspaceRestoreResult(restoredCount: 0, skippedCount: snapshot.slots.count, trusted: false)
        }
        let screens = NSScreen.screens
        let displayUUIDs = screens.map { Self.persistentDisplayUUID(for: $0) }
        var restored = 0
        var skippedDetails: [WorkspaceRestoreSkip] = []
        var usedIndicesByPID: [Int32: Set<Int>] = [:]
        var cachedWindowsByPID: [Int32: ([AXUIElement], [AXWindowDescriptor])] = [:]

        for slot in snapshot.slots {
            let app = NSRunningApplication.runningApplications(withBundleIdentifier: slot.bundleID).first
            guard let running = app else {
                skippedDetails.append(WorkspaceRestoreSkip(slotID: slot.id, appName: slot.appName, bundleID: slot.bundleID, reason: .appNotRunning))
                continue
            }
            let pid = running.processIdentifier
            let cached: ([AXUIElement], [AXWindowDescriptor])
            if let existing = cachedWindowsByPID[pid] {
                cached = existing
            } else {
                let loaded = loadAXWindows(pid: pid)
                cached = loaded
                cachedWindowsByPID[pid] = loaded
            }

            let used = usedIndicesByPID[pid] ?? []
            guard let chosenIdx = WindowStashLogic.chooseUnusedWindowIndex(
                descriptors: cached.1,
                matchingTitle: slot.titleHint.isEmpty ? nil : slot.titleHint,
                usedIndices: used
            ), cached.0.indices.contains(chosenIdx) else {
                skippedDetails.append(WorkspaceRestoreSkip(slotID: slot.id, appName: slot.appName, bundleID: slot.bundleID, reason: .windowNotFound))
                continue
            }
            let win = cached.0[chosenIdx]

            guard let screenIdx = WindowStashLogic.targetDisplayIndex(
                preferredUUID: slot.displayUUID,
                fallbackIndex: slot.displayIndex,
                availableDisplayUUIDs: displayUUIDs,
                availableCount: screens.count
            ), screens.indices.contains(screenIdx) else {
                skippedDetails.append(WorkspaceRestoreSkip(slotID: slot.id, appName: slot.appName, bundleID: slot.bundleID, reason: .noDisplay))
                continue
            }

            let vis = axVisibleFrame(for: screens[screenIdx])
            let rawFrame = CGRect(
                x: (vis.minX + vis.width * slot.normalizedX).rounded(),
                y: (vis.minY + vis.height * slot.normalizedY).rounded(),
                width: (vis.width * slot.normalizedW).rounded(),
                height: (vis.height * slot.normalizedH).rounded()
            )
            let frame = WindowStashLogic.clampedRect(rawFrame, into: [vis])
            usedIndicesByPID[pid, default: []].insert(chosenIdx)
            if applyAXFrame(frame, to: win) {
                restored += 1
            } else {
                skippedDetails.append(WorkspaceRestoreSkip(slotID: slot.id, appName: slot.appName, bundleID: slot.bundleID, reason: .moveRejected))
            }
        }
        return WorkspaceRestoreResult(
            restoredCount: restored,
            skippedCount: skippedDetails.count,
            trusted: true,
            skippedDetails: skippedDetails
        )
    }

    public static func encodeWorkspacesJSON(_ list: [WorkspaceSnapshot]) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(list),
              let str = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return str
    }

    public static func decodeWorkspacesJSON(_ json: String) -> [WorkspaceSnapshot] {
        WindowStashLogic.decodeWorkspacesResilient(json).items
    }

    /// Returns how many unreadable entries were skipped.
    @discardableResult
    public func loadWorkspacesJSON(_ json: String) -> Int {
        let outcome = WindowStashLogic.decodeWorkspacesResilient(json)
        lock.lock()
        if outcome.isCorrupt {
            workspacesCorrupt = true
            lock.unlock()
            return 0
        }
        workspacesCorrupt = false
        workspaces = outcome.items
        lock.unlock()
        return outcome.droppedCount
    }

    // MARK: - Per-App Auto-Placement Rules

    public func appRulesSnapshot() -> [AppWindowRule] {
        lock.lock()
        defer { lock.unlock() }
        return appRules
    }

    public func isAppRulesDataCorrupt() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return appRulesCorrupt
    }

    public func upsertAppRule(_ rule: AppWindowRule) {
        lock.lock()
        if let idx = appRules.firstIndex(where: { $0.id == rule.id || $0.bundleID == rule.bundleID }) {
            appRules[idx] = rule
        } else {
            appRules.insert(rule, at: 0)
        }
        let copy = appRules
        let shouldPersist = !appRulesCorrupt
        let persist = onPersistAppRules
        lock.unlock()
        if shouldPersist {
            persist?(Self.encodeAppRulesJSON(copy))
        }
    }

    public func deleteAppRule(id: UUID) {
        lock.lock()
        appRules.removeAll { $0.id == id }
        let copy = appRules
        let shouldPersist = !appRulesCorrupt
        let persist = onPersistAppRules
        lock.unlock()
        if shouldPersist {
            persist?(Self.encodeAppRulesJSON(copy))
        }
    }

    public func startAppRuleObserver() {
        lock.lock()
        guard launchObserver == nil else {
            lock.unlock()
            return
        }
        observerGeneration &+= 1
        let activeGen = observerGeneration
        lock.unlock()

        let token = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleID = app.bundleIdentifier else {
                return
            }
            self.lock.lock()
            guard self.observerGeneration == activeGen, self.launchObserver != nil else {
                self.lock.unlock()
                return
            }
            let matching = self.appRules.first { $0.enabled && $0.bundleID == bundleID }
            self.lock.unlock()
            guard let rule = matching else { return }

            // 앱 초기 창 생성 대기 후 배치 적용 (suspend/teardown 이후 늦은 작업 무시)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let stillActive = self.observerGeneration == activeGen && self.launchObserver != nil
                self.lock.unlock()
                guard stillActive else { return }
                _ = self.snapWindow(pid: app.processIdentifier, preset: rule.preset, displayIndex: rule.displayIndex)
            }
        }

        let termToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            let pid = app.processIdentifier
            let terminatedBID = app.bundleIdentifier
            self.lock.lock()
            self.preSnapStore.removeAll(forPID: pid)
            self.snapCycleTracker.removeAll(forPID: pid)
            let removedKeys = self.stashedStore.keys(forPID: pid)
            self.stashedStore.removeAll(forPID: pid)
            for k in removedKeys { self.stashedElementHashes.removeValue(forKey: k) }
            let shouldReleaseTodo = WindowTodoModeLogic.shouldDeactivateOnAppTermination(
                terminatedPID: pid,
                terminatedBundleID: terminatedBID,
                config: self.todoConfig,
                runtime: self.todoRuntime
            )
            var todoAppName = ""
            var persistTodo: (@Sendable (String) -> Void)?
            var todoJSON: String?
            var stateCB: (@Sendable (Bool) -> Void)?
            var terminatedCB: (@Sendable (String) -> Void)?
            if shouldReleaseTodo {
                todoAppName = self.todoConfig.targetAppName.isEmpty ? (app.localizedName ?? terminatedBID ?? "App") : self.todoConfig.targetAppName
                self.todoRuntime = .inactive
                self.todoConfig.isEnabled = false
                persistTodo = self.onPersistTodoConfig
                todoJSON = WindowTodoModeLogic.encodeConfigJSON(self.todoConfig)
                stateCB = self.onTodoModeStateChanged
                terminatedCB = self.onTodoTargetAppTerminated
            }
            self.lock.unlock()
            if !removedKeys.isEmpty {
                self.persistStashed()
            }
            if shouldReleaseTodo {
                if let todoJSON { persistTodo?(todoJSON) }
                stateCB?(false)
                terminatedCB?(todoAppName)
            }
        }

        lock.lock()
        launchObserver = token
        terminateObserver = termToken
        lock.unlock()
    }

    public func stopAppRuleObserver() {
        lock.lock()
        observerGeneration &+= 1
        let token = launchObserver
        let termToken = terminateObserver
        launchObserver = nil
        terminateObserver = nil
        lock.unlock()
        if let token {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        if let termToken {
            NSWorkspace.shared.notificationCenter.removeObserver(termToken)
        }
    }

    public static func encodeAppRulesJSON(_ rules: [AppWindowRule]) -> String {
        guard let data = try? JSONEncoder().encode(rules),
              let str = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return str
    }

    public static func decodeAppRulesJSON(_ json: String) -> [AppWindowRule] {
        WindowStashLogic.decodeAppRulesResilient(json).items
    }

    /// Returns how many unreadable entries were skipped.
    @discardableResult
    public func loadAppRulesJSON(_ json: String) -> Int {
        let outcome = WindowStashLogic.decodeAppRulesResilient(json)
        lock.lock()
        if outcome.isCorrupt {
            appRulesCorrupt = true
            lock.unlock()
            return 0
        }
        appRulesCorrupt = false
        appRules = outcome.items
        lock.unlock()
        return outcome.droppedCount
    }

    // MARK: - Target Rect Calculator (22 Presets + Custom Gap)

    /// 커스텀 Gap을 정확히 반영한 AX 타겟 프레임 계산(순수 테스트 가능).
    public func targetRect(for preset: String, visibleBounds: CGRect, gap: CGFloat = 0) -> CGRect {
        WindowDisplayPlanner.targetRect(for: preset, visibleBounds: visibleBounds, gap: gap)
    }

    // MARK: - Legacy Bridge Router (Backward Compatible)

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "window.access_status":
            return [
                "trusted": isAccessibilityTrusted(),
                "bundle_path": Bundle.main.bundlePath
            ]
        case "window.list":
            let items = listWindows()
            return [
                "trusted": isAccessibilityTrusted(),
                "windows": items.map { $0.toDictionary() },
                "count": items.count
            ]
        case "window.focus":
            guard let pidStr = arguments["pid"], let pid = Int32(pidStr) else {
                return ["ok": false, "error": "missing_pid"]
            }
            return ["ok": focusApp(pid: pid), "pid": Int(pid)]
        case "window.snap":
            let pid: Int32
            if let pidStr = arguments["pid"], let parsed = Int32(pidStr) {
                pid = parsed
            } else if let front = NSWorkspace.shared.frontmostApplication {
                pid = front.processIdentifier
            } else {
                return ["ok": false, "error": "no_target_window"]
            }
            let preset = arguments["preset"] ?? "maximize"
            let ok = snapWindow(pid: pid, preset: preset)
            return [
                "ok": ok,
                "trusted": isAccessibilityTrusted(),
                "pid": Int(pid),
                "preset": preset
            ]
        case "window.move_monitor":
            let pid = arguments["pid"].flatMap(Int32.init) ?? NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
            let dir: MonitorDirection = (arguments["direction"] == "previous") ? .previous : .next
            return ["ok": moveWindowToMonitor(pid: pid, direction: dir)]
        case "window.stash":
            let pid = arguments["pid"].flatMap(Int32.init) ?? NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
            let edge: WindowStashEdge = (arguments["edge"] == "left") ? .left : .right
            let rec = stashWindow(pid: pid, edge: edge)
            return ["ok": rec != nil, "stashed_count": stashedWindowsSnapshot().count]
        case "window.unstash":
            let pid = arguments["pid"].flatMap(Int32.init) ?? 0
            return ["ok": unstashWindow(pid: pid)]
        default:
            return ["error": "unknown_window_command", "command": command]
        }
    }

    public func estimatedMemoryBytes() -> UInt64 {
        lock.lock()
        let count = workspaces.count + appRules.count + stashedStore.count + preSnapStore.count
        lock.unlock()
        return UInt64(32_768 + count * 512)
    }

    public func teardown() {
        stopAppRuleObserver()
        _ = disableTodoMode(restoreWindow: false)
        unstashAll()
        persistStashed()
        lock.lock()
        stashedStore.removeAll()
        stashedElementHashes.removeAll()
        preSnapStore.removeAll()
        snapCycleTracker.removeAll()
        lock.unlock()
    }

    // MARK: - Todo Mode (Pinned Sidebar + Remaining Area Snap)

    public func todoConfigSnapshot() -> TodoModeConfig { lock.lock(); defer { lock.unlock() }; return todoConfig }
    public func todoRuntimeSnapshot() -> TodoModeRuntimeState { lock.lock(); defer { lock.unlock() }; return todoRuntime }
    public func isTodoModeActive() -> Bool { lock.lock(); defer { lock.unlock() }; return todoConfig.isEnabled && todoRuntime.isActive }

    public func loadTodoConfigJSON(_ json: String) {
        var decoded = WindowTodoModeLogic.decodeConfigJSON(json)
        decoded.isEnabled = false // Always start OFF on launch.
        lock.lock(); todoConfig = decoded; todoRuntime = .inactive; lock.unlock()
    }

    public func updateTodoConfig(_ mutate: (inout TodoModeConfig) -> Void) {
        lock.lock()
        var next = todoConfig
        mutate(&next)
        next.widthPx = WindowTodoModeLogic.clampConfiguredWidth(next.widthPx)
        next.displayIndex = max(0, next.displayIndex)
        todoConfig = next
        let active = todoRuntime.isActive, persist = onPersistTodoConfig, json = WindowTodoModeLogic.encodeConfigJSON(next)
        lock.unlock()
        persist?(json)
        if active { applyTodoPinIfActive() }
    }

    @discardableResult
    public func toggleTodoMode() -> TodoModeToggleOutcome {
        lock.lock(); let config = todoConfig, runtime = todoRuntime; lock.unlock()
        if !runtime.isActive && !AXIsProcessTrusted() { return .accessibilityRequired }

        let bid = config.targetBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetPID = bid.isEmpty ? nil : NSRunningApplication.runningApplications(withBundleIdentifier: bid).first?.processIdentifier
        let targetWin = (!runtime.isActive && targetPID != nil) ? resolveAXWindow(pid: targetPID!, matchingTitle: nil) : nil
        let currentFrame = targetWin.flatMap { readAXFrame(of: $0) }
        let screens = NSScreen.screens, uuids = screens.map { Self.persistentDisplayUUID(for: $0) }
        let dIdx = WindowTodoModeLogic.resolveDisplayIndex(preferredUUID: config.displayUUID, fallbackIndex: config.displayIndex, availableUUIDs: uuids, availableCount: screens.count)
        let dUUID = dIdx.flatMap { uuids.indices.contains($0) ? uuids[$0] : nil }

        switch WindowTodoModeLogic.resolveToggle(config: config, runtime: runtime, targetPID: targetPID, currentFrame: currentFrame, targetDisplayUUID: dUUID, targetDisplayIndex: dIdx) {
        case .missingConfig: return .missingConfig
        case .appNotRunning: return .appNotRunning
        case .activate(let pid, let bundleID, let aUUID, let aIdx, let saved):
            guard AXIsProcessTrusted(), let win = targetWin ?? resolveAXWindow(pid: pid, matchingTitle: nil), screens.indices.contains(aIdx) else { return .appNotRunning }
            let regions = WindowTodoModeLogic.computeRegions(visibleBounds: axVisibleFrame(for: screens[aIdx]), edge: config.edge, width: CGFloat(config.widthPx), gap: CGFloat(windowGapPx))
            guard applyAXFrame(regions.todoRect, to: win) else { return .appNotRunning }
            lock.lock()
            todoConfig.isEnabled = true
            todoRuntime = TodoModeRuntimeState(isActive: true, activePID: pid, activeBundleID: bundleID, activeDisplayUUID: aUUID, activeDisplayIndex: aIdx, savedOriginalFrame: saved ?? currentFrame, windowHash: UInt(CFHash(win)))
            let json = WindowTodoModeLogic.encodeConfigJSON(todoConfig), persist = onPersistTodoConfig, stateCB = onTodoModeStateChanged
            lock.unlock()
            persist?(json); stateCB?(true)
            return .enabled
        case .deactivate(let pid, let frame, let hash):
            let restored = disableTodoMode(restoreWindow: true, overridePID: pid, overrideFrame: frame, overrideHash: hash)
            return .disabled(restored: restored)
        }
    }

    @discardableResult
    public func disableTodoMode(restoreWindow: Bool = true, overridePID: Int32? = nil, overrideFrame: CGRect? = nil, overrideHash: UInt? = nil) -> Bool {
        lock.lock()
        guard todoRuntime.isActive || todoConfig.isEnabled || overridePID != nil else { lock.unlock(); return false }
        let pid = overridePID ?? todoRuntime.activePID
        let frame = overrideFrame ?? todoRuntime.savedOriginalFrame
        let hash = overrideHash ?? todoRuntime.windowHash
        todoConfig.isEnabled = false
        todoRuntime = .inactive
        let json = WindowTodoModeLogic.encodeConfigJSON(todoConfig), persist = onPersistTodoConfig, stateCB = onTodoModeStateChanged
        lock.unlock()
        let restored = (restoreWindow && pid != nil && frame != nil) ? (findTodoWindow(pid: pid!, hash: hash).map { applyAXFrame(frame!, to: $0) } ?? false) : false
        persist?(json); stateCB?(false)
        return restored
    }

    private func findTodoWindow(pid: Int32, hash: UInt?) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        if let hash {
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &ref) == .success,
               let list = ref as? [AXUIElement], let matched = list.first(where: { UInt(CFHash($0)) == hash }) { return matched }
        }
        return resolveAXWindow(pid: pid, matchingTitle: nil)
    }

    private func applyTodoPinIfActive() {
        lock.lock(); let config = todoConfig, runtime = todoRuntime, gap = CGFloat(_windowGapPx); lock.unlock()
        guard config.isEnabled, runtime.isActive, let pid = runtime.activePID, AXIsProcessTrusted() else { return }
        let screens = NSScreen.screens, uuids = screens.map { Self.persistentDisplayUUID(for: $0) }
        guard let dIdx = WindowTodoModeLogic.resolveDisplayIndex(preferredUUID: config.displayUUID, fallbackIndex: config.displayIndex, availableUUIDs: uuids, availableCount: screens.count), screens.indices.contains(dIdx) else { return }
        let regions = WindowTodoModeLogic.computeRegions(visibleBounds: axVisibleFrame(for: screens[dIdx]), edge: config.edge, width: CGFloat(config.widthPx), gap: gap)
        if let win = findTodoWindow(pid: pid, hash: runtime.windowHash) { _ = applyAXFrame(regions.todoRect, to: win) }
        lock.lock()
        if todoRuntime.isActive { todoRuntime.activeDisplayUUID = uuids[dIdx]; todoRuntime.activeDisplayIndex = dIdx }
        lock.unlock()
    }

    public func effectiveAXVisibleFrame(for screen: NSScreen, displayIndex: Int, excludingPID: Int32? = nil) -> CGRect {
        lock.lock(); let config = todoConfig, runtime = todoRuntime, gap = CGFloat(_windowGapPx); lock.unlock()
        return WindowTodoModeLogic.effectiveVisibleFrame(for: axVisibleFrame(for: screen), displayUUID: Self.persistentDisplayUUID(for: screen), displayIndex: displayIndex, config: config, runtime: runtime, gap: gap, targetPID: excludingPID)
    }

    public func effectiveAppKitVisibleFrame(for screen: NSScreen) -> CGRect {
        lock.lock(); let config = todoConfig, runtime = todoRuntime, gap = CGFloat(_windowGapPx); lock.unlock()
        return WindowTodoModeLogic.effectiveVisibleFrame(for: screen.visibleFrame, displayUUID: Self.persistentDisplayUUID(for: screen), displayIndex: NSScreen.screens.firstIndex(of: screen) ?? 0, config: config, runtime: runtime, gap: gap, targetPID: nil)
    }

    // MARK: - AX Helpers

    private enum UnstashLookupResult {
        case found(AXUIElement)
        case closed
        case unavailable
    }

    private func windowFrameKey(pid: Int32, element: AXUIElement) -> WindowFrameKey {
        WindowFrameKey(pid: pid, windowHash: UInt(CFHash(element)))
    }

    private func loadAXWindows(pid: Int32) -> ([AXUIElement], [AXWindowDescriptor]) {
        let appElement = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let list = windowsRef as? [AXUIElement] else {
            return ([], [])
        }
        let descriptors = list.enumerated().map { idx, win in
            AXWindowDescriptor(index: idx, title: readAXTitle(of: win), frame: readAXFrame(of: win))
        }
        return (list, descriptors)
    }

    private func resolveWindowID(pid: Int32, element: AXUIElement, frame: CGRect, fallbackHash: UInt) -> Int {
        let title = readAXTitle(of: element)
        let samePID = listWindows().filter { $0.pid == pid }
        if let exact = samePID.first(where: {
            abs($0.x - frame.origin.x) < 4 &&
            abs($0.y - frame.origin.y) < 4 &&
            abs($0.width - frame.size.width) < 4 &&
            abs($0.height - frame.size.height) < 4 &&
            (title == nil || $0.title == title)
        }) {
            return exact.windowID
        }
        if let byFrame = samePID.first(where: {
            abs($0.x - frame.origin.x) < 6 &&
            abs($0.y - frame.origin.y) < 6 &&
            abs($0.width - frame.size.width) < 6 &&
            abs($0.height - frame.size.height) < 6
        }) {
            return byFrame.windowID
        }
        return Int(truncatingIfNeeded: fallbackHash)
    }

    private func findAXWindowForUnstash(record: StashedWindowRecord, elementHash: UInt?) -> UnstashLookupResult {
        let appElement = AXUIElementCreateApplication(record.pid)
        var windowsRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef)
        guard err == .success, let list = windowsRef as? [AXUIElement] else {
            return Self.windowExists(record.windowID) == false ? .closed : .unavailable
        }

        if let elementHash, let matched = list.first(where: { UInt(CFHash($0)) == elementHash }) {
            return .found(matched)
        }
        if let entry = listWindows().first(where: { $0.pid == record.pid && $0.windowID == record.windowID }) {
            let entryRect = CGRect(x: entry.x, y: entry.y, width: entry.width, height: entry.height)
            let descriptors = list.enumerated().map { idx, win in
                AXWindowDescriptor(index: idx, title: readAXTitle(of: win), frame: readAXFrame(of: win))
            }
            if case .unique(let idx) = WindowAXMatcher.selectWindow(in: descriptors, matchingTitle: entry.title.isEmpty ? nil : entry.title, targetFrame: entryRect) {
                return .found(list[idx])
            }
        }
        // AX lists only windows on the current Space; the window server knows whether it still exists.
        switch Self.windowExists(record.windowID) {
        case true?: return .unavailable
        case false?: return .closed
        case nil: return list.count == 1 ? .found(list[0]) : .unavailable
        }
    }

    /// nil when `windowID` is not a window server ID (the element hash fallback).
    private static func windowExists(_ windowID: Int) -> Bool? {
        guard let id = CGWindowID(exactly: windowID), id != kCGNullWindowID else { return nil }
        let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]]
        return info?.isEmpty == false
    }

    private func allAXVisibleRects() -> [CGRect] {
        let screens = NSScreen.screens
        let bounds = Self.displayBounds(from: screens)
        return bounds.map { WindowCoordinateSpace.axVisibleFrame(for: $0, allDisplays: bounds) }
    }

    public static func persistentDisplayUUID(for screen: NSScreen) -> String? {
        guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        let displayID = CGDirectDisplayID(num.uint32Value)
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else {
            return nil
        }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    private func resolveAXWindow(
        pid: Int32,
        matchingTitle: String?,
        targetFrame: CGRect? = nil,
        strictUnique: Bool = false
    ) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(pid)
        let hasTarget = (matchingTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) || (targetFrame != nil)

        if hasTarget {
            var windowsRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
               let list = windowsRef as? [AXUIElement] {
                let descriptors = list.enumerated().map { idx, win in
                    AXWindowDescriptor(
                        index: idx,
                        title: readAXTitle(of: win),
                        frame: readAXFrame(of: win)
                    )
                }
                if strictUnique {
                    guard let idx = WindowAXMatcher.uniqueIndexForClose(
                        in: descriptors,
                        matchingTitle: matchingTitle,
                        targetFrame: targetFrame
                    ) else {
                        return nil
                    }
                    return list[idx]
                }
                switch WindowAXMatcher.selectWindow(
                    in: descriptors,
                    matchingTitle: matchingTitle,
                    targetFrame: targetFrame
                ) {
                case .unique(let idx):
                    return list[idx]
                case .ambiguous(let indices):
                    if let first = indices.first {
                        return list[first]
                    }
                case .none:
                    break
                }
            }
            if strictUnique {
                return nil
            }
        }
        var focusedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedRef) == .success,
           let ref = focusedRef {
            return (ref as! AXUIElement)
        }
        var windowsRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
           let list = windowsRef as? [AXUIElement] {
            return list.first
        }
        return nil
    }

    /// AX frames of the app's minimized windows, or nil when the app does not answer in time.
    func minimizedWindowFrames(pid: Int32, timeout: Float = 0.2) -> [CGRect]? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ref) == .success,
              let windows = ref as? [AXUIElement] else { return nil }
        return windows.compactMap { window in
            AXUIElementSetMessagingTimeout(window, timeout)
            var minimized: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized) == .success,
                  (minimized as? Bool) == true else { return nil }
            return readAXFrame(of: window)
        }
    }

    private func readAXTitle(of window: AXUIElement) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &ref) == .success else { return nil }
        return ref as? String
    }

    private func readAXFrame(of window: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let pVal = posRef, let sVal = sizeRef else {
            return nil
        }
        var pos = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(pVal as! AXValue, .cgPoint, &pos),
              AXValueGetValue(sVal as! AXValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: pos, size: size)
    }

    @discardableResult
    private func applyAXFrame(_ rect: CGRect, to window: AXUIElement) -> Bool {
        var pos = rect.origin
        var size = rect.size
        guard let posVal = AXValueCreate(.cgPoint, &pos),
              let sizeVal = AXValueCreate(.cgSize, &size) else {
            return false
        }
        let current = readAXFrame(of: window)
        let twoPass = WindowDisplayPlanner.needsTwoPassFrameApply(current: current, target: rect)
        let r1 = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal)
        let r2 = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal)
        if twoPass {
            _ = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal)
        }
        return r1 == .success || r2 == .success
    }

    private func screenContainingWindow(_ window: AXUIElement) -> NSScreen? {
        guard let frame = readAXFrame(of: window) else { return nil }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }
        let bounds = Self.displayBounds(from: screens)
        guard let idx = WindowDisplayPlanner.bestDisplayIndex(forAXRect: frame, in: bounds) else {
            return nil
        }
        return screens[idx]
    }

    /// Builds pure `DisplayBounds` snapshots from live `NSScreen` instances.
    public static func displayBounds(from screens: [NSScreen]) -> [DisplayBounds] {
        screens.enumerated().map { idx, screen in
            let num = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? UInt32(idx)
            let isPrimary = screen.frame.origin == .zero
            return DisplayBounds(
                displayID: num,
                frame: screen.frame,
                visibleFrame: screen.visibleFrame,
                backingScaleFactor: screen.backingScaleFactor,
                isPrimary: isPrimary
            )
        }
    }

    /// AppKit 화면 좌표를 AX 좌상단 원점 좌표계로 변환한다.
    public func axVisibleFrame(for screen: NSScreen) -> CGRect {
        let screens = NSScreen.screens
        let bounds = Self.displayBounds(from: screens)
        let target = Self.displayBounds(from: [screen]).first ?? DisplayBounds(frame: screen.frame, visibleFrame: screen.visibleFrame)
        return WindowCoordinateSpace.axVisibleFrame(for: target, allDisplays: bounds.isEmpty ? [target] : bounds)
    }
}
