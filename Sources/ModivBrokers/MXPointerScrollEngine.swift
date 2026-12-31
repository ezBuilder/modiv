import AppKit
import CoreGraphics
import CoreVideo
import Darwin
import Foundation
import IOKit
import IOKit.hidsystem
import QuartzCore

// MARK: - Pointer Curve, Scroll Mode & Action Models

public enum MXPointerCurveMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case logiExact
    case macosNative
    case linearZeroAccel
    case customCurve

    public var id: String { rawValue }

    public var titleKo: String {
        switch self {
        case .logiExact: return "Logi Options+ 매칭"
        case .macosNative: return "macOS 네이티브"
        case .linearZeroAccel: return "리니어 1:1 (무가속)"
        case .customCurve: return "커스텀 정밀 커브"
        }
    }

    public var titleEn: String {
        switch self {
        case .logiExact: return "Logi Options+ Match"
        case .macosNative: return "macOS Native"
        case .linearZeroAccel: return "Linear 1:1 (Zero Accel)"
        case .customCurve: return "Custom Precision Curve"
        }
    }

    public var summaryKo: String {
        switch self {
        case .logiExact: return "하드웨어 DPI + macOS 포인터 가속 정합(Logi Options+ 체감 재현)"
        case .macosNative: return "하드웨어 DPI + Apple 기본 HIDAccelCurves"
        case .linearZeroAccel: return "가속 완전 제거 + 서브픽셀 1:1 정밀 이동"
        case .customCurve: return "게인·가속 기울기·임계 속도 직접 미세 조정"
        }
    }
}

public enum MXScrollEngineMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case logiSmooth
    case hiresRaw
    case crispLines

    public var id: String { rawValue }

    public var titleKo: String {
        switch self {
        case .hiresRaw: return "네이티브 직결 (꺼짐과 100% 동일 · 0ms)"
        case .logiSmooth: return "소프트웨어 관성 스무딩 (120Hz VSync)"
        case .crispLines: return "정밀 고정 줄 단위"
        }
    }

    public var titleEn: String {
        switch self {
        case .hiresRaw: return "Native Pass-Through (0ms Direct)"
        case .logiSmooth: return "Software Smooth (120Hz VSync)"
        case .crispLines: return "Crisp Fixed Lines"
        }
    }
}

public enum MXThumbWheelRole: String, Codable, CaseIterable, Sendable, Identifiable {
    case horizontalScroll
    case switchTabs
    case zoomInOut
    case volumeControl
    case timelineScrub

    public var id: String { rawValue }

    public var titleKo: String {
        switch self {
        case .horizontalScroll: return "가로 스크롤"
        case .switchTabs: return "브라우저·에디터 탭 전환"
        case .zoomInOut: return "확대 · 축소 (⌘+ / ⌘-)"
        case .volumeControl: return "시스템 음량 조절"
        case .timelineScrub: return "타임라인 좌우 탐색"
        }
    }

    public var titleEn: String {
        switch self {
        case .horizontalScroll: return "Horizontal Scroll"
        case .switchTabs: return "Switch Tabs"
        case .zoomInOut: return "Zoom In / Out"
        case .volumeControl: return "System Volume"
        case .timelineScrub: return "Timeline Scrub"
        }
    }
}

public enum MXButtonAction: String, Codable, CaseIterable, Sendable, Identifiable {
    case systemDefault
    case missionControl
    case appExpose
    case desktopLeft
    case desktopRight
    case showDesktop
    case navigateBack
    case navigateForward
    case tabPrevious
    case tabNext
    case copy
    case paste
    case undo
    case redo
    case zoomIn
    case zoomOut
    case playPause
    case volumeMute
    case spotlight
    case screenshot
    case toggleWheelMode
    case switchEasyHostNext
    case smartActionCleanDesk

    public var id: String { rawValue }

    public var titleKo: String {
        switch self {
        case .systemDefault: return "기본 동작"
        case .missionControl: return "Mission Control"
        case .appExpose: return "앱 Exposé"
        case .desktopLeft: return "왼쪽 데스크탑"
        case .desktopRight: return "오른쪽 데스크탑"
        case .showDesktop: return "바탕화면 보기"
        case .navigateBack: return "뒤로 가기 (⌘[)"
        case .navigateForward: return "앞으로 가기 (⌘])"
        case .tabPrevious: return "이전 탭 (⌃⇧Tab)"
        case .tabNext: return "다음 탭 (⌃Tab)"
        case .copy: return "복사 (⌘C)"
        case .paste: return "붙여넣기 (⌘V)"
        case .undo: return "실행 취소 (⌘Z)"
        case .redo: return "다시 실행 (⇧⌘Z)"
        case .zoomIn: return "확대 (⌘+)"
        case .zoomOut: return "축소 (⌘-)"
        case .playPause: return "재생 / 일시정지"
        case .volumeMute: return "음소거 토글"
        case .spotlight: return "Spotlight 검색"
        case .screenshot: return "화면 캡처 (⇧⌘4)"
        case .toggleWheelMode: return "래칫 ↔ 프리 스핀 전환"
        case .switchEasyHostNext: return "Easy-Switch 다음 호스트"
        case .smartActionCleanDesk: return "Smart Action · 집중 모드"
        }
    }

    public var titleEn: String {
        switch self {
        case .systemDefault: return "System Default"
        case .missionControl: return "Mission Control"
        case .appExpose: return "App Exposé"
        case .desktopLeft: return "Previous Space"
        case .desktopRight: return "Next Space"
        case .showDesktop: return "Show Desktop"
        case .navigateBack: return "Navigate Back"
        case .navigateForward: return "Navigate Forward"
        case .tabPrevious: return "Previous Tab"
        case .tabNext: return "Next Tab"
        case .copy: return "Copy"
        case .paste: return "Paste"
        case .undo: return "Undo"
        case .redo: return "Redo"
        case .zoomIn: return "Zoom In"
        case .zoomOut: return "Zoom Out"
        case .playPause: return "Play / Pause"
        case .volumeMute: return "Toggle Mute"
        case .spotlight: return "Spotlight"
        case .screenshot: return "Screenshot"
        case .toggleWheelMode: return "Toggle Ratchet / Free-Spin"
        case .switchEasyHostNext: return "Next Easy-Switch Host"
        case .smartActionCleanDesk: return "Smart Action: Focus Mode"
        }
    }
}

public struct MXGestureMap: Codable, Sendable, Equatable {
    public var tap: MXButtonAction
    public var swipeUp: MXButtonAction
    public var swipeDown: MXButtonAction
    public var swipeLeft: MXButtonAction
    public var swipeRight: MXButtonAction
    public var thresholdPx: Int

    public init(
        tap: MXButtonAction = .missionControl,
        swipeUp: MXButtonAction = .missionControl,
        swipeDown: MXButtonAction = .appExpose,
        swipeLeft: MXButtonAction = .desktopRight,
        swipeRight: MXButtonAction = .desktopLeft,
        thresholdPx: Int = 48
    ) {
        self.tap = tap
        self.swipeUp = swipeUp
        self.swipeDown = swipeDown
        self.swipeLeft = swipeLeft
        self.swipeRight = swipeRight
        self.thresholdPx = thresholdPx
    }
}

public struct MXAppProfile: Identifiable, Codable, Sendable, Equatable {
    public var id: String { bundleID }
    public var bundleID: String
    public var appName: String
    public var enabled: Bool
    public var scrollMode: MXScrollEngineMode?
    public var scrollSpeedMultiplier: Double?
    public var thumbWheelRole: MXThumbWheelRole?
    public var backAction: MXButtonAction?
    public var forwardAction: MXButtonAction?
    public var middleAction: MXButtonAction?
    public var tiltLeftAction: MXButtonAction?
    public var tiltRightAction: MXButtonAction?
    public var thumbGestures: MXGestureMap?

    public init(
        bundleID: String,
        appName: String,
        enabled: Bool = true,
        scrollMode: MXScrollEngineMode? = nil,
        scrollSpeedMultiplier: Double? = nil,
        thumbWheelRole: MXThumbWheelRole? = nil,
        backAction: MXButtonAction? = nil,
        forwardAction: MXButtonAction? = nil,
        middleAction: MXButtonAction? = nil,
        tiltLeftAction: MXButtonAction? = nil,
        tiltRightAction: MXButtonAction? = nil,
        thumbGestures: MXGestureMap? = nil
    ) {
        self.bundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appName = appName
        self.enabled = enabled
        self.scrollMode = scrollMode
        self.scrollSpeedMultiplier = scrollSpeedMultiplier
        self.thumbWheelRole = thumbWheelRole
        self.backAction = backAction
        self.forwardAction = forwardAction
        self.middleAction = middleAction
        self.tiltLeftAction = tiltLeftAction
        self.tiltRightAction = tiltRightAction
        self.thumbGestures = thumbGestures
    }

    private enum CodingKeys: String, CodingKey {
        case bundleID, appName, enabled
        case scrollMode, scrollSpeedMultiplier
        case thumbWheelRole
        case backAction, forwardAction, middleAction
        case tiltLeftAction, tiltRightAction
        case thumbGestures
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.bundleID = try c.decode(String.self, forKey: .bundleID).trimmingCharacters(in: .whitespacesAndNewlines)
        self.appName = try c.decodeIfPresent(String.self, forKey: .appName) ?? self.bundleID
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.scrollMode = try c.decodeIfPresent(MXScrollEngineMode.self, forKey: .scrollMode)
        self.scrollSpeedMultiplier = try c.decodeIfPresent(Double.self, forKey: .scrollSpeedMultiplier)
        self.thumbWheelRole = try c.decodeIfPresent(MXThumbWheelRole.self, forKey: .thumbWheelRole)
        self.backAction = try c.decodeIfPresent(MXButtonAction.self, forKey: .backAction)
        self.forwardAction = try c.decodeIfPresent(MXButtonAction.self, forKey: .forwardAction)
        self.middleAction = try c.decodeIfPresent(MXButtonAction.self, forKey: .middleAction)
        self.tiltLeftAction = try c.decodeIfPresent(MXButtonAction.self, forKey: .tiltLeftAction)
        self.tiltRightAction = try c.decodeIfPresent(MXButtonAction.self, forKey: .tiltRightAction)
        self.thumbGestures = try c.decodeIfPresent(MXGestureMap.self, forKey: .thumbGestures)
    }

    public static func normalizeBundleID(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public var overrideCount: Int {
        var count = 0
        if scrollMode != nil { count += 1 }
        if scrollSpeedMultiplier != nil { count += 1 }
        if thumbWheelRole != nil { count += 1 }
        if backAction != nil { count += 1 }
        if forwardAction != nil { count += 1 }
        if middleAction != nil { count += 1 }
        if tiltLeftAction != nil { count += 1 }
        if tiltRightAction != nil { count += 1 }
        if thumbGestures != nil { count += 1 }
        return count
    }

    public static let builtInDefaults: [MXAppProfile] = [
        MXAppProfile(
            bundleID: "com.apple.Safari",
            appName: "Safari",
            thumbWheelRole: .switchTabs
        ),
        MXAppProfile(
            bundleID: "com.google.Chrome",
            appName: "Google Chrome",
            thumbWheelRole: .switchTabs
        ),
        MXAppProfile(
            bundleID: "com.apple.dt.Xcode",
            appName: "Xcode",
            scrollMode: .crispLines,
            thumbWheelRole: .horizontalScroll
        ),
        MXAppProfile(
            bundleID: "com.microsoft.VSCode",
            appName: "VS Code",
            scrollMode: .crispLines,
            thumbWheelRole: .switchTabs
        ),
        MXAppProfile(
            bundleID: "com.figma.Desktop",
            appName: "Figma",
            thumbWheelRole: .zoomInOut,
            backAction: .undo,
            forwardAction: .redo
        )
    ]
}

public struct MXMouseSettings: Codable, Sendable, Equatable {
    // Hardware HID++ 2.0
    public var hardwareControlEnabled: Bool
    public var hardwareDPI: Int
    public var wheelPhysicalMode: MXWheelPhysicalMode
    public var smartShiftEnabled: Bool
    public var smartShiftSensitivity: Int
    public var smartShiftTorque: Int
    public var hiResWheelEnabled: Bool

    // Pointer Feel Calibration
    public var pointerCurveMode: MXPointerCurveMode
    public var pointerSpeedGain: Double
    public var macOSPointerScaling: Double
    public var customAccelSlope: Double
    public var customAccelThreshold: Double

    // Scroll Feel Calibration
    public var scrollEngineMode: MXScrollEngineMode
    public var scrollSpeedMultiplier: Double
    public var lowSpeedScrollBoost: Double
    public var scrollSmoothness: Double
    public var invertVerticalWheel: Bool
    public var invertHorizontalWheel: Bool
    public var crispLinesPerNotch: Int
    public var thumbWheelSpeed: Double
    public var thumbWheelRole: MXThumbWheelRole

    // Buttons & 5-Way Thumb Gesture & Wheel Tilt
    public var divertThumbGesture: Bool
    public var middleAction: MXButtonAction
    public var backAction: MXButtonAction
    public var forwardAction: MXButtonAction
    public var modeShiftAction: MXButtonAction
    public var tiltLeftAction: MXButtonAction
    public var tiltRightAction: MXButtonAction
    public var thumbGestures: MXGestureMap

    // App-Specific Profiles
    public var appProfiles: [MXAppProfile]

    public init(
        hardwareControlEnabled: Bool = true,
        hardwareDPI: Int = 1500,
        wheelPhysicalMode: MXWheelPhysicalMode = .freeSpin,
        smartShiftEnabled: Bool = false,
        smartShiftSensitivity: Int = 83,
        smartShiftTorque: Int = 55,
        hiResWheelEnabled: Bool = false,
        pointerCurveMode: MXPointerCurveMode = .logiExact,
        pointerSpeedGain: Double = 1.0,
        macOSPointerScaling: Double = 1.5,
        customAccelSlope: Double = 0.45,
        customAccelThreshold: Double = 4.0,
        scrollEngineMode: MXScrollEngineMode = .hiresRaw,
        scrollSpeedMultiplier: Double = 0.50,
        lowSpeedScrollBoost: Double = 1.6,
        scrollSmoothness: Double = 0.48,
        invertVerticalWheel: Bool = false,
        invertHorizontalWheel: Bool = false,
        crispLinesPerNotch: Int = 3,
        thumbWheelSpeed: Double = 0.65,
        thumbWheelRole: MXThumbWheelRole = .horizontalScroll,
        divertThumbGesture: Bool = true,
        middleAction: MXButtonAction = .systemDefault,
        backAction: MXButtonAction = .navigateBack,
        forwardAction: MXButtonAction = .navigateForward,
        modeShiftAction: MXButtonAction = .toggleWheelMode,
        tiltLeftAction: MXButtonAction = .desktopLeft,
        tiltRightAction: MXButtonAction = .desktopRight,
        thumbGestures: MXGestureMap = MXGestureMap(),
        appProfiles: [MXAppProfile] = MXAppProfile.builtInDefaults
    ) {
        self.hardwareControlEnabled = hardwareControlEnabled
        self.hardwareDPI = hardwareDPI
        self.wheelPhysicalMode = wheelPhysicalMode
        self.smartShiftEnabled = smartShiftEnabled
        self.smartShiftSensitivity = smartShiftSensitivity
        self.smartShiftTorque = smartShiftTorque
        self.hiResWheelEnabled = hiResWheelEnabled
        self.pointerCurveMode = pointerCurveMode
        self.pointerSpeedGain = pointerSpeedGain
        self.macOSPointerScaling = macOSPointerScaling
        self.customAccelSlope = customAccelSlope
        self.customAccelThreshold = customAccelThreshold
        self.scrollEngineMode = scrollEngineMode
        self.scrollSpeedMultiplier = scrollSpeedMultiplier
        self.lowSpeedScrollBoost = lowSpeedScrollBoost
        self.scrollSmoothness = scrollSmoothness
        self.invertVerticalWheel = invertVerticalWheel
        self.invertHorizontalWheel = invertHorizontalWheel
        self.crispLinesPerNotch = crispLinesPerNotch
        self.thumbWheelSpeed = thumbWheelSpeed
        self.thumbWheelRole = thumbWheelRole
        self.divertThumbGesture = divertThumbGesture
        self.middleAction = middleAction
        self.backAction = backAction
        self.forwardAction = forwardAction
        self.modeShiftAction = modeShiftAction
        self.tiltLeftAction = tiltLeftAction
        self.tiltRightAction = tiltRightAction
        self.thumbGestures = thumbGestures
        self.appProfiles = appProfiles
    }

    private enum CodingKeys: String, CodingKey {
        case hardwareControlEnabled, hardwareDPI, wheelPhysicalMode, smartShiftEnabled, smartShiftSensitivity, smartShiftTorque, hiResWheelEnabled
        case pointerCurveMode, pointerSpeedGain, macOSPointerScaling, customAccelSlope, customAccelThreshold
        case scrollEngineMode, scrollSpeedMultiplier, lowSpeedScrollBoost, scrollSmoothness, invertVerticalWheel, invertHorizontalWheel, crispLinesPerNotch, thumbWheelSpeed, thumbWheelRole
        case divertThumbGesture, middleAction, backAction, forwardAction, modeShiftAction, tiltLeftAction, tiltRightAction, thumbGestures, appProfiles
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MXMouseSettings()
        self.hardwareControlEnabled = try c.decodeIfPresent(Bool.self, forKey: .hardwareControlEnabled) ?? d.hardwareControlEnabled
        self.hardwareDPI = try c.decodeIfPresent(Int.self, forKey: .hardwareDPI) ?? d.hardwareDPI
        self.wheelPhysicalMode = try c.decodeIfPresent(MXWheelPhysicalMode.self, forKey: .wheelPhysicalMode) ?? d.wheelPhysicalMode
        self.smartShiftEnabled = try c.decodeIfPresent(Bool.self, forKey: .smartShiftEnabled) ?? d.smartShiftEnabled
        self.smartShiftSensitivity = try c.decodeIfPresent(Int.self, forKey: .smartShiftSensitivity) ?? d.smartShiftSensitivity
        self.smartShiftTorque = try c.decodeIfPresent(Int.self, forKey: .smartShiftTorque) ?? d.smartShiftTorque
        self.hiResWheelEnabled = try c.decodeIfPresent(Bool.self, forKey: .hiResWheelEnabled) ?? d.hiResWheelEnabled
        self.pointerCurveMode = try c.decodeIfPresent(MXPointerCurveMode.self, forKey: .pointerCurveMode) ?? d.pointerCurveMode
        self.pointerSpeedGain = try c.decodeIfPresent(Double.self, forKey: .pointerSpeedGain) ?? d.pointerSpeedGain
        self.macOSPointerScaling = try c.decodeIfPresent(Double.self, forKey: .macOSPointerScaling) ?? d.macOSPointerScaling
        self.customAccelSlope = try c.decodeIfPresent(Double.self, forKey: .customAccelSlope) ?? d.customAccelSlope
        self.customAccelThreshold = try c.decodeIfPresent(Double.self, forKey: .customAccelThreshold) ?? d.customAccelThreshold
        self.scrollEngineMode = try c.decodeIfPresent(MXScrollEngineMode.self, forKey: .scrollEngineMode) ?? d.scrollEngineMode
        self.scrollSpeedMultiplier = try c.decodeIfPresent(Double.self, forKey: .scrollSpeedMultiplier) ?? d.scrollSpeedMultiplier
        self.lowSpeedScrollBoost = try c.decodeIfPresent(Double.self, forKey: .lowSpeedScrollBoost) ?? d.lowSpeedScrollBoost
        self.scrollSmoothness = try c.decodeIfPresent(Double.self, forKey: .scrollSmoothness) ?? d.scrollSmoothness
        self.invertVerticalWheel = try c.decodeIfPresent(Bool.self, forKey: .invertVerticalWheel) ?? d.invertVerticalWheel
        self.invertHorizontalWheel = try c.decodeIfPresent(Bool.self, forKey: .invertHorizontalWheel) ?? d.invertHorizontalWheel
        self.crispLinesPerNotch = try c.decodeIfPresent(Int.self, forKey: .crispLinesPerNotch) ?? d.crispLinesPerNotch
        self.thumbWheelSpeed = try c.decodeIfPresent(Double.self, forKey: .thumbWheelSpeed) ?? d.thumbWheelSpeed
        self.thumbWheelRole = try c.decodeIfPresent(MXThumbWheelRole.self, forKey: .thumbWheelRole) ?? d.thumbWheelRole
        self.divertThumbGesture = try c.decodeIfPresent(Bool.self, forKey: .divertThumbGesture) ?? d.divertThumbGesture
        self.middleAction = try c.decodeIfPresent(MXButtonAction.self, forKey: .middleAction) ?? d.middleAction
        self.backAction = try c.decodeIfPresent(MXButtonAction.self, forKey: .backAction) ?? d.backAction
        self.forwardAction = try c.decodeIfPresent(MXButtonAction.self, forKey: .forwardAction) ?? d.forwardAction
        self.modeShiftAction = try c.decodeIfPresent(MXButtonAction.self, forKey: .modeShiftAction) ?? d.modeShiftAction
        self.tiltLeftAction = try c.decodeIfPresent(MXButtonAction.self, forKey: .tiltLeftAction) ?? d.tiltLeftAction
        self.tiltRightAction = try c.decodeIfPresent(MXButtonAction.self, forKey: .tiltRightAction) ?? d.tiltRightAction
        self.thumbGestures = try c.decodeIfPresent(MXGestureMap.self, forKey: .thumbGestures) ?? d.thumbGestures
        self.appProfiles = try c.decodeIfPresent([MXAppProfile].self, forKey: .appProfiles) ?? d.appProfiles
    }
}

// MARK: - Pure Testable Pointer Curve Math (Zero Drift Sub-Pixel Accumulator)

public struct MXPointerCurveProcessor: Sendable, Equatable {
    public var remainderX: Double = 0
    public var remainderY: Double = 0

    public init() {}

    /// 모드별 정밀 속도-배율 곡선 평가.
    public static func gainMultiplier(
        speedPxPerEvent: Double,
        mode: MXPointerCurveMode,
        baseGain: Double,
        customSlope: Double,
        customThreshold: Double
    ) -> Double {
        let g = max(0.25, min(3.0, baseGain))
        let v = max(0.0, speedPxPerEvent)
        switch mode {
        case .macosNative:
            return 1.0
        case .logiExact:
            // Logi Options+ macOS 체감 매칭: 저속 정밀(0.95x) -> 중속 부드러운 S-curve -> 고속 빠른 이동
            let normalized = min(1.0, v / 22.0)
            let smoothS = normalized * normalized * (3.0 - 2.0 * normalized)
            return g * (0.94 + 0.28 * smoothS)
        case .linearZeroAccel:
            return g
        case .customCurve:
            let slope = max(0.0, min(2.0, customSlope))
            let thresh = max(1.0, min(20.0, customThreshold))
            if v <= thresh { return g }
            let boost = min(2.2, 1.0 + ((v - thresh) / 18.0) * slope)
            return g * boost
        }
    }

    /// 서브픽셀 잔여분을 보존하며 정수 픽셀 변위를 산출한다(저속 정밀 드리프트 0).
    public mutating func transformDelta(
        dx: Double,
        dy: Double,
        mode: MXPointerCurveMode,
        baseGain: Double,
        customSlope: Double = 0.45,
        customThreshold: Double = 4.0
    ) -> (outX: Int64, outY: Int64) {
        if mode == .macosNative {
            return (Int64(dx.rounded()), Int64(dy.rounded()))
        }
        let speed = hypot(dx, dy)
        let mult = Self.gainMultiplier(
            speedPxPerEvent: speed,
            mode: mode,
            baseGain: baseGain,
            customSlope: customSlope,
            customThreshold: customThreshold
        )
        let exactX = dx * mult + remainderX
        let exactY = dy * mult + remainderY
        let intX = Int64(exactX.rounded(.towardZero))
        let intY = Int64(exactY.rounded(.towardZero))
        remainderX = exactX - Double(intX)
        remainderY = exactY - Double(intY)
        return (intX, intY)
    }

    public static func previewCurve(
        mode: MXPointerCurveMode,
        baseGain: Double,
        customSlope: Double,
        customThreshold: Double,
        samples: Int = 36
    ) -> [Double] {
        (0..<samples).map { i in
            let v = Double(i) * (28.0 / Double(max(1, samples - 1)))
            return gainMultiplier(
                speedPxPerEvent: v,
                mode: mode,
                baseGain: baseGain,
                customSlope: customSlope,
                customThreshold: customThreshold
            )
        }
    }
}

// MARK: - Pure Testable MagSpeed 120Hz Smooth Scroll Physics

public struct MXMagSpeedScrollState: Sendable, Equatable {
    public var velocityY: Double = 0
    public var velocityX: Double = 0
    public var accumY: Double = 0
    public var accumX: Double = 0
    public var consecutiveTicks: Int = 0
    public var lastImpulseTime: TimeInterval = 0

    public init() {}

    /// Logi Options+ UI 0~100% (0.05...1.00) 스케일을 실제 이동 배율로 변환한다.
    /// - 50% (0.50) = 1.0x (macOS 원본·꺼짐 상태와 100% 동일 속도)
    /// - 70% (0.70) = 1.60x (Logi Options+ 70% 기본 쾌적 속도)
    /// - 100% (1.00) = 2.50x (고속 스크롤)
    /// - 5% (0.05) = 0.415x (초정밀 저속)
    public static func logiScrollPercentToGain(_ uiPercent: Double) -> Double {
        let clamped = max(0.05, min(2.0, uiPercent))
        if clamped <= 0.50 {
            return 0.35 + (clamped / 0.50) * 0.65
        }
        return 1.0 + (clamped - 0.50) * 3.0
    }

    /// 천천히 1칸씩 굴릴 때(dt >= 90ms)만 이동량을 증폭하고, 빠르게 굴릴 때(dt <= 30ms)는 기존 고속 체감을 100% 유지한다.
    public static func lowSpeedBoostMultiplier(dt: TimeInterval, boost: Double) -> Double {
        let clampedBoost = max(1.0, min(10.0, boost))
        guard clampedBoost > 1.01 else { return 1.0 }
        let t = max(0.0, min(1.0, (dt - 0.030) / 0.060))
        let smooth = t * t * (3.0 - 2.0 * t)
        return 1.0 + (clampedBoost - 1.0) * smooth
    }

    /// 외장 MX 휠 틱을 주입하고 MagSpeed 고속 회전 가속과 역방향 즉각 제동을 계산한다.
    /// 물리 적분 보존(∫ v0·e^(-t/τ) dt = v0·τ)으로 50%에서 원본 대비 정확히 1.0x 이동 거리를 보장한다.
    public mutating func injectWheelTick(
        deltaY: Double,
        deltaX: Double,
        now: TimeInterval,
        speedMultiplier: Double,
        smoothness: Double,
        isHiRes: Bool
    ) {
        let dt = now - lastImpulseTime
        if dt > 0 && dt < 0.085 {
            consecutiveTicks = min(14, consecutiveTicks + 1)
        } else if dt >= 0.16 {
            consecutiveTicks = 0
        }
        lastImpulseTime = now

        // 방향 급반전 시 90% 즉각 제동 -> 묵직한 관성 밀림(syrup feel) 제거
        if (velocityY > 0 && deltaY < 0) || (velocityY < 0 && deltaY > 0) {
            velocityY *= 0.10
            accumY = 0
            consecutiveTicks = 0
        }
        if (velocityX > 0 && deltaX < 0) || (velocityX < 0 && deltaX > 0) {
            velocityX *= 0.10
            accumX = 0
        }

        // 적분 보존: 총 이동 픽셀 = deltaPx * gain * flickBoost -> 초기 속도 = 총 이동 픽셀 / tau
        let clampedSmooth = max(0.05, min(0.95, smoothness))
        let tau = 0.055 + clampedSmooth * 0.11
        let gain = Self.logiScrollPercentToGain(speedMultiplier)
        let flickBoost = 1.0 + min(2.0, Double(consecutiveTicks) * 0.14)
        let pxPerUnit = isHiRes ? 12.0 : 42.0
        let impulse = (pxPerUnit * gain * flickBoost) / tau

        velocityY = max(-14_000, min(14_000, velocityY + deltaY * impulse))
        velocityX = max(-9_000, min(9_000, velocityX + deltaX * impulse))
    }

    /// 디스플레이 주사율(60Hz / 120Hz ProMotion / 144Hz / 240Hz)에 독립적인 지수 감쇠 + 무손실 서브픽셀 누적기.
    public mutating func step(dt: Double, smoothness: Double) -> (emitY: Double, emitX: Double, active: Bool) {
        let clampedDt = max(0.002, min(0.033, dt))
        let clampedSmooth = max(0.05, min(0.95, smoothness))
        let tau = 0.055 + clampedSmooth * 0.11
        let decay = exp(-clampedDt / tau)

        accumY += velocityY * clampedDt
        accumX += velocityX * clampedDt

        let emitY = accumY.rounded(.towardZero)
        let emitX = accumX.rounded(.towardZero)
        accumY -= emitY
        accumX -= emitX

        velocityY *= decay
        velocityX *= decay

        if abs(velocityY) < 10.0 {
            velocityY = 0
            if abs(accumY) < 0.5 { accumY = 0 }
        }
        if abs(velocityX) < 10.0 {
            velocityX = 0
            if abs(accumX) < 0.5 { accumX = 0 }
        }
        return (emitY, emitX, velocityY != 0 || velocityX != 0)
    }
}

// MARK: - Pure Testable 5-Way Thumb Gesture Recognizer (CID 0x00C3 + rawXY)

public enum MXGestureOutcome: Equatable, Sendable {
    case tap
    case swipeUp
    case swipeDown
    case swipeLeft
    case swipeRight
}

public struct MXThumbGestureStateMachine: Sendable, Equatable {
    public var isPressed: Bool = false
    public var sumX: Int = 0
    public var sumY: Int = 0
    public var triggeredSwipe: Bool = false

    public init() {}

    public mutating func handleButtons(_ activeCIDs: [UInt16], thresholdPx: Int) -> MXGestureOutcome? {
        let thumbDown = activeCIDs.contains(MXControlID.thumbGesture.rawValue)
        if thumbDown && !isPressed {
            isPressed = true
            sumX = 0
            sumY = 0
            triggeredSwipe = false
            return nil
        }
        if !thumbDown && isPressed {
            let outcome: MXGestureOutcome?
            if triggeredSwipe {
                outcome = nil
            } else {
                let threshold = max(20, thresholdPx)
                if abs(sumX) >= threshold || abs(sumY) >= threshold {
                    outcome = Self.direction(dx: sumX, dy: sumY)
                } else {
                    outcome = .tap
                }
            }
            isPressed = false
            sumX = 0
            sumY = 0
            triggeredSwipe = false
            return outcome
        }
        return nil
    }

    public mutating func handleRawXY(dx: Int, dy: Int, thresholdPx: Int) -> MXGestureOutcome? {
        guard isPressed, !triggeredSwipe else { return nil }
        sumX += dx
        sumY += dy
        let threshold = max(20, thresholdPx)
        guard abs(sumX) >= threshold || abs(sumY) >= threshold else { return nil }
        triggeredSwipe = true
        return Self.direction(dx: sumX, dy: sumY)
    }

    private static func direction(dx: Int, dy: Int) -> MXGestureOutcome {
        if abs(dx) >= abs(dy) {
            return dx > 0 ? .swipeRight : .swipeLeft
        } else {
            return dy < 0 ? .swipeUp : .swipeDown
        }
    }
}

// MARK: - Live MXPointerScrollEngine (Single Shared GlobalEventTapHub Subscriber)

/// MX Master 3 / Logi Options+ 완전 대체 저수준 포인터·스크롤·제스처·앱 프로필 엔진.
public final class MXPointerScrollEngine: @unchecked Sendable {
    public static let shared = MXPointerScrollEngine()
    public static let ownerID = "modiv.mxmouse"
    private static let syntheticTag: Int64 = 0x4D58_4D53 // "MXMS"

    private let lock = NSLock()
    private var settings = MXMouseSettings()
    private var lookupTable: MXProfileLookupTable
    private var activeEffectiveConfig: MXEffectiveMouseConfig
    private var pointerCurve = MXPointerCurveProcessor()
    private var scrollState = MXMagSpeedScrollState()
    private var gestureMachine = MXThumbGestureStateMachine()
    private var previousDivertedCIDs: Set<UInt16> = []
    private var thumbWheelAccumulator = MXThumbWheelAccumulator()

    private var eventTapToken: GlobalEventTapHub.SubscriptionToken?
    private var currentEventTapMask: CGEventMask = 0
    private var scrollTimer: DispatchSourceTimer?
    private var displayLink: CVDisplayLink?
    private var lastScrollFrameTime: CFTimeInterval = 0
    private var lastWheelEventTime: TimeInterval = 0
    private var cachedFrontmostBundleID: String?
    private var workspaceObserver: NSObjectProtocol?
    private let scrollQueue = DispatchQueue(label: "app.ezbuilder.modiv.mxmouse.scroll", qos: .userInteractive)
    private var currentHostSlot: Int = 1
    private var processedEventsCount: UInt64 = 0
    private var cachedLogiRunning: Bool = false
    private var cachedLogiCheckTime: TimeInterval = 0

    public var onPersistSettings: (@Sendable (String) -> Void)?
    public var onActionFired: (@Sendable (String) -> Void)?
    public var onHardwareStateChanged: (@Sendable (MXMouseSettings, String?) -> Void)?

    public init() {
        let initialTable = MXProfileLookupTable(settings: MXMouseSettings())
        self.lookupTable = initialTable
        self.activeEffectiveConfig = initialTable.globalConfig
    }

    private func rebuildLookupLocked() {
        lookupTable = MXProfileLookupTable(settings: settings)
        activeEffectiveConfig = lookupTable.resolve(forBundleID: cachedFrontmostBundleID)
    }

    /// Logi Options+ 공존 여부 (3초 캐시, 유휴 CPU 0%). 공존 중에는 이중 스크롤/이중 토글을 자동 차단한다.
    public func isCoexistingWithLogiOptions(forceRefresh: Bool = false) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if !forceRefresh && (now - cachedLogiCheckTime) < 3.0 {
            let val = cachedLogiRunning
            lock.unlock()
            return val
        }
        lock.unlock()

        let running = LogitechHIDPPBroker.shared.detectLogiOptionsProcesses().isLogiOptionsRunning
        lock.lock()
        cachedLogiRunning = running
        cachedLogiCheckTime = now
        lock.unlock()
        return running
    }

    deinit {
        stop()
    }

    public var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return eventTapToken != nil
    }

    public var totalProcessedEvents: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return processedEventsCount
    }

    // MARK: - Settings Persistence (Zero-Residue VaultStorage)

    public func currentSettings() -> MXMouseSettings {
        lock.lock()
        defer { lock.unlock() }
        return settings
    }

    public func updateSettings(_ mutate: (inout MXMouseSettings) -> Void, syncHardware: Bool = true, applySystemPointer: Bool = false) {
        lock.lock()
        let prevCurve = settings.pointerCurveMode
        mutate(&settings)
        // SmartShift가 켜지면 물리 모드도 반드시 래칫(.ratchet)으로 정합한다.
        if settings.smartShiftEnabled {
            settings.wheelPhysicalMode = .ratchet
        }
        rebuildLookupLocked()
        let copy = settings
        let persist = onPersistSettings
        let stateCB = onHardwareStateChanged
        lock.unlock()

        if let data = try? JSONEncoder().encode(copy),
           let json = String(data: data, encoding: .utf8) {
            persist?(json)
        }
        // 사용자가 명시적으로 가속 슬라이더를 바꾸거나 무가속(.linearZeroAccel)을 선택할 때만 macOS 커널 가속을 수정.
        // activate/start/import/resume 시에는 커널 포인터 가속을 단 1비트도 건드리지 않는다!
        if applySystemPointer || (copy.pointerCurveMode == .linearZeroAccel && prevCurve != .linearZeroAccel) {
            _ = applySystemPointerScaling(for: copy, forceWrite: applySystemPointer)
        }
        // Logi 공존 상태 변경 여부(Options+ 종료 시 자동 단독 전환)를 포함해 EventTap 마스크를 안전 갱신
        refreshEventTapMaskIfNeeded(for: copy, forceCoexistCheck: true)
        if syncHardware && copy.hardwareControlEnabled {
            _ = syncToHardware(copy)
        }
        stateCB?(copy, nil)
    }

    /// 현재 맥의 Logi Options+ `settings.db`를 Logitech 공식 수식 그대로 1:1 복제한다.
    /// - `pointerSpeed +0.3` -> `1500 DPI` (Logi `65%`), `scrollSpeed +0.4` -> `70%`, `thumbWheel +0.3` -> `65%`, `FREESPIN` -> `SmartShift: 끄기`
    /// - macOS 포인터 가속은 Logi Options+처럼 커널 원형(장치별 가속 커브)을 훼손하지 않으며, 오직 구 v12 오염(0.875) 상태일 때만 복구한다.
    @discardableResult
    public func importExactFromLogiOptionsPlus(customDBPath: String? = nil, forceRestoreHardwareDPI: Bool = false) -> LogiOptionsMouseSnapshot? {
        let hid = LogitechHIDPPBroker.shared
        guard let snap = hid.readLogiOptionsPlusSettings(customDBPath: customDBPath) else {
            return nil
        }

        // 현재 실기기 칩셋의 라이브 DPI를 우선 읽어 그대로 보존(임의 덮어쓰기 원천 차단)
        let liveSiliconDPI = hid.isChannelOpen ? hid.readHardwareDPI() : nil
        let targetDPI = liveSiliconDPI ?? snap.dpi

        updateSettings({ s in
            s.hardwareDPI = targetDPI
            s.macOSPointerScaling = snap.macOSPointerScaling
            s.pointerCurveMode = .logiExact
            s.pointerSpeedGain = 1.0
            s.hiResWheelEnabled = false
            s.invertVerticalWheel = !snap.wheelDirectionStandard
            s.invertHorizontalWheel = !snap.thumbWheelDirectionStandard
            s.scrollEngineMode = .hiresRaw
            s.scrollSpeedMultiplier = max(0.05, min(1.0, snap.scrollSpeedNormalized))
            s.scrollSmoothness = snap.smoothScrollEnabled ? 0.48 : 0.15
            s.thumbWheelSpeed = max(0.05, min(1.0, snap.thumbWheelSpeedNormalized))
            s.smartShiftEnabled = snap.smartShiftEnabled
            s.wheelPhysicalMode = snap.wheelPhysicalMode
            s.smartShiftSensitivity = snap.smartShiftSensitivity
            s.modeShiftAction = snap.modeShiftAssignedToWheelMode ? .toggleWheelMode : .systemDefault
            s.middleAction = Self.mapLogiCardToAction(snap.middleCardID, fallback: .systemDefault)
            s.backAction = Self.mapLogiCardToAction(snap.backCardID, fallback: .navigateBack)
            s.forwardAction = Self.mapLogiCardToAction(snap.forwardCardID, fallback: .navigateForward)
            s.thumbWheelRole = Self.mapLogiCardToThumbRole(snap.thumbWheelCardID)
            if snap.gesturePresetName == "window_navigation" {
                s.thumbGestures = MXGestureMap(
                    tap: .missionControl,
                    swipeUp: .missionControl,
                    swipeDown: .appExpose,
                    swipeLeft: .desktopRight,
                    swipeRight: .desktopLeft,
                    thresholdPx: 48
                )
            } else if snap.gesturePresetName == "media_control" {
                s.thumbGestures = MXGestureMap(
                    tap: .playPause,
                    swipeUp: .zoomIn,
                    swipeDown: .zoomOut,
                    swipeLeft: .tabPrevious,
                    swipeRight: .tabNext,
                    thresholdPx: 48
                )
            }
        }, syncHardware: false, applySystemPointer: false)

        return snap
    }

    /// 현재 커널 IOHIDSystem 마우스 가속값 조회(읽기 전용).
    public static func readLiveKernelMouseAcceleration() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connect: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect) == KERN_SUCCESS else {
            return nil
        }
        defer { IOServiceClose(connect) }
        var val: Double = 0
        guard IOHIDGetAccelerationWithKey(connect, kIOHIDMouseAccelerationType as CFString, &val) == KERN_SUCCESS else {
            return nil
        }
        return val
    }

    /// 구 버전(v12) 기본값 0.875가 macOS 실제 가속(예: 1.5)과 구 Vault 설정을 오염시킨 경우 Logi Options+ 기준으로 완전 자동 치유한다.
    public func repairStaleSystemScalingIfNeeded() {
        let prefScaling = (CFPreferencesCopyAppValue("com.apple.mouse.scaling" as CFString, kCFPreferencesAnyApplication) as? NSNumber)?.doubleValue
        let cur = currentSettings()
        let isLegacyV12Corrupted = abs(cur.macOSPointerScaling - 0.875) < 0.001
            && (prefScaling.map { abs($0 - 0.875) > 0.05 } ?? true)

        guard isLegacyV12Corrupted else { return }

        if importExactFromLogiOptionsPlus(forceRestoreHardwareDPI: true) != nil {
            return
        }
        if let prefScaling, prefScaling > 0 {
            updateSettings({ s in
                s.macOSPointerScaling = prefScaling
            }, syncHardware: false, applySystemPointer: true)
        }
    }

    private static func mapLogiCardToAction(_ cardID: String, fallback: MXButtonAction) -> MXButtonAction {
        let lower = cardID.lowercased()
        if lower.contains("middle_button") { return .systemDefault }
        if lower.contains("osx_back") || lower.hasSuffix("_back") { return .navigateBack }
        if lower.contains("osx_forward") || lower.hasSuffix("_forward") { return .navigateForward }
        if lower.contains("mission_control") { return .missionControl }
        if lower.contains("app_expose") { return .appExpose }
        if lower.contains("copy") { return .copy }
        if lower.contains("paste") { return .paste }
        if lower.contains("undo") { return .undo }
        if lower.contains("redo") { return .redo }
        if lower.contains("mode_shift") { return .toggleWheelMode }
        return fallback
    }

    private static func mapLogiCardToThumbRole(_ cardID: String) -> MXThumbWheelRole {
        let lower = cardID.lowercased()
        if lower.contains("tab") { return .switchTabs }
        if lower.contains("zoom") { return .zoomInOut }
        if lower.contains("volume") { return .volumeControl }
        return .horizontalScroll
    }

    public func exportSettingsJSON() -> String {
        let cfg = currentSettings()
        guard let data = try? JSONEncoder().encode(cfg),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    public func importSettingsJSON(_ json: String) {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(MXMouseSettings.self, from: data) else {
            return
        }
        lock.lock()
        settings = decoded
        rebuildLookupLocked()
        lock.unlock()
    }

    /// 사전 검증된 백업 미리보기를 소프트웨어 설정에만 적용한다(마우스 내장 메모리에는 절대 쓰지 않음).
    public func applyValidatedBackup(_ preview: MXProfileBackupPreview) {
        updateSettings({ s in
            s = preview.archive.settings
        }, syncHardware: false, applySystemPointer: false)
    }

    /// 현재 전면 앱에 해당하는 오버라이드 프로필 조회(순수 함수, 테스트 가능).
    public func effectiveProfile(forBundleID bundleID: String?) -> MXAppProfile? {
        guard let bid = bundleID else { return nil }
        let norm = MXAppProfile.normalizeBundleID(bid)
        guard !norm.isEmpty else { return nil }
        let cfg = currentSettings()
        return cfg.appProfiles.first { $0.enabled && MXAppProfile.normalizeBundleID($0.bundleID) == norm }
    }

    /// 특정 앱(또는 전역)의 최종 합성 설정을 O(1) 조회한다.
    public func effectiveConfig(forBundleID bundleID: String?) -> MXEffectiveMouseConfig {
        lock.lock()
        defer { lock.unlock() }
        return lookupTable.resolve(forBundleID: bundleID)
    }

    /// 현재 캐시된 전면 앱 기준의 사전 계산 설정 스냅샷.
    public func activeEffectiveConfigSnapshot() -> MXEffectiveMouseConfig {
        lock.lock()
        defer { lock.unlock() }
        return activeEffectiveConfig
    }

    /// 전면 앱 전환 시 캐시·유효 설정을 갱신하고 부드러운 스크롤 관성 및 썸휠 누적값을 즉시 초기화해 다음 앱으로 새지 않게 한다.
    public func handleFrontmostAppChanged(bundleID: String?) {
        let normalizedNext = bundleID.map { MXAppProfile.normalizeBundleID($0) }
        var dlToStop: CVDisplayLink?
        var timerToCancel: DispatchSourceTimer?

        lock.lock()
        let normalizedPrev = cachedFrontmostBundleID.map { MXAppProfile.normalizeBundleID($0) }
        cachedFrontmostBundleID = bundleID
        activeEffectiveConfig = lookupTable.resolve(forBundleID: bundleID)
        if normalizedPrev != normalizedNext {
            scrollState = MXMagSpeedScrollState()
            thumbWheelAccumulator.reset()
            gestureMachine = MXThumbGestureStateMachine()
            dlToStop = displayLink
            displayLink = nil
            timerToCancel = scrollTimer
            scrollTimer = nil
        }
        lock.unlock()

        if let dlToStop {
            CVDisplayLinkStop(dlToStop)
        }
        timerToCancel?.cancel()
    }

    /// 단위 테스트 전용: 이벤트 탭 없이 부드러운 스크롤 관성 상태를 주입한다.
    public func injectScrollImpulseForTesting(deltaY: Double, deltaX: Double = 0, now: TimeInterval = 1.0) {
        lock.lock()
        let speed = activeEffectiveConfig.scrollSpeedMultiplier
        let smooth = settings.scrollSmoothness
        scrollState.injectWheelTick(
            deltaY: deltaY,
            deltaX: deltaX,
            now: now,
            speedMultiplier: speed,
            smoothness: smooth,
            isHiRes: false
        )
        lock.unlock()
    }

    /// 단위 테스트 전용: 이벤트 탭/HID 없이 썸휠 누적기 상태를 주입해 스텝 수를 반환한다.
    @discardableResult
    public func injectThumbWheelRotationForTesting(rotation: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return thumbWheelAccumulator.consume(rotation: rotation, thumbWheelSpeed: settings.thumbWheelSpeed)
    }

    public func currentScrollVelocityForTesting() -> (y: Double, x: Double) {
        lock.lock()
        defer { lock.unlock() }
        return (scrollState.velocityY, scrollState.velocityX)
    }

    public func currentThumbResidualForTesting() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return thumbWheelAccumulator.residual
    }

    // MARK: - Start / Stop / Hardware Sync

    private static func eventMask(for cfg: MXMouseSettings, coexistingWithLogi: Bool) -> CGEventMask {
        var events: [CGEventType] = []
        if !coexistingWithLogi {
            events.append(.otherMouseDown)
        }
        // 사용자가 스크롤 속도(!=50%)·모드(120Hz 스무딩/고정 줄)·반전·엄지 휠을 설정한 경우
        // Logi 백그라운드 에이전트 유무와 무관하게 실시간으로 즉시 적용한다!
        // 반대로 네이티브 직결(.hiresRaw) + 50%(1.0x) + 비반전 + 기본 가로 휠일 때는 탭 자체를 등록하지 않는다(0ms 직결).
        let hasAppScrollOverride = cfg.appProfiles.contains {
            $0.enabled && ($0.scrollMode != nil || $0.scrollSpeedMultiplier != nil || $0.thumbWheelRole != nil)
        }
        let scrollGain = MXMagSpeedScrollState.logiScrollPercentToGain(cfg.scrollSpeedMultiplier)
        let needsScrollTap = (cfg.scrollEngineMode != .hiresRaw)
            || cfg.invertVerticalWheel
            || cfg.invertHorizontalWheel
            || abs(scrollGain - 1.0) >= 0.02
            || abs(cfg.lowSpeedScrollBoost - 1.0) >= 0.05
            || cfg.thumbWheelRole != .horizontalScroll
            || hasAppScrollOverride
        if needsScrollTap {
            events.append(.scrollWheel)
        }
        // 단독 구동 시에도 logiExact/macosNative 기본 상태에서는 mouseMoved/Dragged를 아예 가로채지 않는다(0ms 지연 · 커널 가속 100% 보존).
        let needsPointerTransform = !coexistingWithLogi && (
            (cfg.pointerCurveMode == .linearZeroAccel || cfg.pointerCurveMode == .customCurve)
            || (cfg.pointerCurveMode == .logiExact && abs(cfg.pointerSpeedGain - 1.0) >= 0.01)
        )
        if needsPointerTransform {
            events.append(contentsOf: [.mouseMoved, .leftMouseDragged, .rightMouseDragged])
        }
        return events.isEmpty ? 0 : GlobalEventTapHub.mask(for: events)
    }

    private func refreshEventTapMaskIfNeeded(for cfg: MXMouseSettings, forceCoexistCheck: Bool = false) {
        let coexisting = isCoexistingWithLogiOptions(forceRefresh: forceCoexistCheck)
        let mask = Self.eventMask(for: cfg, coexistingWithLogi: coexisting)
        lock.lock()
        // 마스크가 동일하고 이미 등록된 상태라면 EventTap을 불필요하게 재등록하지 않는다(슬라이더 드래그 버벅임 제거).
        if mask == currentEventTapMask && ((mask == 0 && eventTapToken == nil) || (mask != 0 && eventTapToken != nil)) {
            lock.unlock()
            return
        }
        let oldToken = eventTapToken
        if mask == 0 {
            eventTapToken = nil
            currentEventTapMask = 0
            lock.unlock()
            if let oldToken {
                GlobalEventTapHub.shared.unregister(token: oldToken)
            }
            return
        }
        lock.unlock()

        if let oldToken {
            GlobalEventTapHub.shared.unregister(token: oldToken)
        }
        let newToken = GlobalEventTapHub.shared.register(
            owner: Self.ownerID,
            eventsOfInterest: mask,
            priority: 95
        ) { [weak self] type, event in
            guard let self else { return Unmanaged.passUnretained(event) }
            return self.handleCGEvent(type: type, event: event)
        }
        lock.lock()
        eventTapToken = newToken
        currentEventTapMask = mask
        lock.unlock()
    }

    public func start() {
        let cfg = currentSettings()
        let coexisting = isCoexistingWithLogiOptions(forceRefresh: true)
        let mask = Self.eventMask(for: cfg, coexistingWithLogi: coexisting)

        // 전면 앱 Bundle ID를 이벤트 탭 핫패스에서 IPC 없이 나노초 조회하기 위해 알림으로 캐시
        let initialFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        handleFrontmostAppChanged(bundleID: initialFront)
        lock.lock()
        let hasObserver = (workspaceObserver != nil)
        let hasToken = (eventTapToken != nil)
        lock.unlock()

        if !hasObserver {
            let obs = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: nil
            ) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self?.handleFrontmostAppChanged(bundleID: app?.bundleIdentifier)
            }
            lock.lock()
            workspaceObserver = obs
            lock.unlock()
        }

        if mask != 0 && !hasToken {
            let token = GlobalEventTapHub.shared.register(
                owner: Self.ownerID,
                eventsOfInterest: mask,
                priority: 95
            ) { [weak self] type, event in
                guard let self else { return Unmanaged.passUnretained(event) }
                return self.handleCGEvent(type: type, event: event)
            }
            lock.lock()
            eventTapToken = token
            currentEventTapMask = mask
            lock.unlock()
        } else if mask == 0 && hasToken {
            refreshEventTapMaskIfNeeded(for: cfg, forceCoexistCheck: false)
        }

        wireHIDCallbacks()
        if cfg.hardwareControlEnabled {
            // 켜기/재개 시에는 HID 채널만 열고 실기기 현재 DPI를 읽어 그대로 채택한다(DPI·포인터 속도 임의 덮어쓰기 절대 금지!).
            if LogitechHIDPPBroker.shared.startHIDChannel() {
                if let liveDPI = LogitechHIDPPBroker.shared.readHardwareDPI(), liveDPI >= 200 {
                    lock.lock()
                    settings.hardwareDPI = liveDPI
                    lock.unlock()
                }
                // Logi Options+가 없을 때 과거 8x HiRes 플래그가 펌웨어에 남아 스크롤이 8배속 폭주하는 현상을 자동 복구
                if !coexisting {
                    _ = LogitechHIDPPBroker.shared.setHiResWheel(enabled: false, invert: false, divert: false)
                }
            }
        }
    }

    public func stop() {
        lock.lock()
        let token = eventTapToken
        eventTapToken = nil
        currentEventTapMask = 0
        let obs = workspaceObserver
        workspaceObserver = nil
        lock.unlock()
        if let obs {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        if let token {
            GlobalEventTapHub.shared.unregister(token: token)
        }
        stopScrollTimer()
        LogitechHIDPPBroker.shared.stopHIDChannel()
    }

    public func teardown(resetHardwareToFactory: Bool = false) {
        // HID 채널을 닫기 전에 divert된 버튼·엄지 휠을 먼저 하드웨어 기본 상태로 복원한다.
        _ = LogitechHIDPPBroker.shared.releaseHardwareDiversionsBeforeClose(resetDPI: resetHardwareToFactory)
        stop()
        LogitechHIDPPBroker.shared.teardown(resetHardwareToFactory: false)
        lock.lock()
        pointerCurve = MXPointerCurveProcessor()
        scrollState = MXMagSpeedScrollState()
        gestureMachine = MXThumbGestureStateMachine()
        thumbWheelAccumulator.reset()
        previousDivertedCIDs.removeAll()
        processedEventsCount = 0
        lock.unlock()
    }

    /// 현재 MXMouseSettings를 연결된 MX Master 3 펌웨어 레지스터에 즉시 기록한다.
    @discardableResult
    public func syncToHardware(_ cfg: MXMouseSettings? = nil) -> Bool {
        let target = cfg ?? currentSettings()
        let hid = LogitechHIDPPBroker.shared
        if !hid.isChannelOpen {
            _ = hid.startHIDChannel()
        }
        guard hid.isChannelOpen else { return false }

        let dpiOK = hid.setHardwareDPI(target.hardwareDPI)
        let ssOK = hid.setSmartShift(
            wheelMode: target.wheelPhysicalMode,
            enabled: target.smartShiftEnabled,
            sensitivity: target.smartShiftSensitivity,
            torque: target.smartShiftTorque
        )
        // macOS 표준 HID 리포트(divert: false)에서 HiRes(0x02)를 켜면 8배속 폭주가 발생하므로 반드시 표준 1x(false)로 유지한다.
        let hrOK = hid.setHiResWheel(enabled: false, invert: false, divert: false)
        let hasAppThumbOverride = target.appProfiles.contains {
            $0.enabled && ($0.thumbWheelRole ?? target.thumbWheelRole) != .horizontalScroll
        }
        let divertThumb = (target.thumbWheelRole != .horizontalScroll) || hasAppThumbOverride
        _ = hid.setThumbWheel(divert: divertThumb, invert: target.invertHorizontalWheel)
        _ = hid.setButtonDiversion(
            cid: .thumbGesture,
            divert: target.divertThumbGesture,
            rawXY: target.divertThumbGesture
        )
        // 상단 모드 전환 버튼(0x00C4)과 휠 틸트(0x005B/0x005D)도 실시간 동기화용으로 등록
        let hasAppTiltLeft = target.appProfiles.contains { $0.enabled && $0.tiltLeftAction != nil && $0.tiltLeftAction != .systemDefault }
        let hasAppTiltRight = target.appProfiles.contains { $0.enabled && $0.tiltRightAction != nil && $0.tiltRightAction != .systemDefault }
        _ = hid.setButtonDiversion(
            cid: .modeShiftTop,
            divert: target.modeShiftAction != .systemDefault,
            rawXY: false
        )
        _ = hid.setButtonDiversion(
            cid: .wheelTiltLeft,
            divert: target.tiltLeftAction != .systemDefault || hasAppTiltLeft,
            rawXY: false
        )
        _ = hid.setButtonDiversion(
            cid: .wheelTiltRight,
            divert: target.tiltRightAction != .systemDefault || hasAppTiltRight,
            rawXY: false
        )
        return dpiOK || ssOK || hrOK
    }

    /// Logi Options+ 실행 여부 변경 시 EventTap 마스크를 즉시 재정합(Options+ 종료 후 단독 구동 자동 전환).
    public func refreshCoexistenceState() {
        let cfg = currentSettings()
        refreshEventTapMaskIfNeeded(for: cfg, forceCoexistCheck: true)
    }

    /// macOS IOHIDSystem 포인터 스케일링/가속 파라미터를 선택한 커브 모드에 정합시킨다.
    /// 이미 커널 값이 목표값과 일치하면 deprecated `IOHIDSetAccelerationWithKey`를 불필요하게 재호출하지 않아 macOS 장치별 가속 커브를 원형 보존한다.
    @discardableResult
    public func applySystemPointerScaling(for cfg: MXMouseSettings, forceWrite: Bool = false) -> Bool {
        // 단위 테스트용 격리 인스턴스가 호스트 macOS 커널 가속을 오염시키지 않도록 싱글턴만 커널 쓰기 허용
        guard self === MXPointerScrollEngine.shared else { return false }
        let accelValue: Double
        switch cfg.pointerCurveMode {
        case .linearZeroAccel:
            accelValue = -1.0
        case .logiExact, .customCurve, .macosNative:
            accelValue = max(0.0, min(3.0, cfg.macOSPointerScaling))
        }
        if !forceWrite, let live = Self.readLiveKernelMouseAcceleration(), abs(live - accelValue) < 0.005 {
            return true
        }

        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }

        var connect: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect) == KERN_SUCCESS else {
            return false
        }
        defer { IOServiceClose(connect) }

        let status = IOHIDSetAccelerationWithKey(connect, kIOHIDMouseAccelerationType as CFString, accelValue)
        return status == KERN_SUCCESS
    }

    // MARK: - HID++ 2.0 Diverted Hardware Event Callbacks

    private func wireHIDCallbacks() {
        let hid = LogitechHIDPPBroker.shared
        hid.onDivertedButtons = { [weak self] cids in
            self?.handleDivertedButtons(cids)
        }
        hid.onRawXYDisplacement = { [weak self] dx, dy in
            self?.handleRawXY(dx: dx, dy: dy)
        }
        hid.onThumbWheelRotate = { [weak self] rotation, singleTap in
            self?.handleDivertedThumbWheel(rotation: rotation, singleTap: singleTap)
        }
        hid.onSmartShiftSynced = { [weak self] hwState in
            self?.applyHardwareSmartShiftSync(hwState)
        }
    }

    private func applyHardwareSmartShiftSync(_ hwState: MXHardwareSmartShiftState) {
        lock.lock()
        let changed = (settings.wheelPhysicalMode != hwState.wheelMode)
        settings.wheelPhysicalMode = hwState.wheelMode
        settings.smartShiftEnabled = hwState.smartShiftEnabled
        settings.smartShiftSensitivity = hwState.sensitivity
        let copy = settings
        let persist = onPersistSettings
        let stateCB = onHardwareStateChanged
        lock.unlock()

        if changed, let data = try? JSONEncoder().encode(copy), let json = String(data: data, encoding: .utf8) {
            persist?(json)
        }
        stateCB?(copy, "modeShift")
    }

    private func handleDivertedButtons(_ cids: [UInt16]) {
        lock.lock()
        let cfg = settings
        let effective = activeEffectiveConfig
        let prev = previousDivertedCIDs
        previousDivertedCIDs = Set(cids)
        let gestureOutcome = gestureMachine.handleButtons(cids, thresholdPx: effective.thumbGestures.thresholdPx)
        let stateCB = onHardwareStateChanged
        lock.unlock()

        if let outcome = gestureOutcome {
            stateCB?(cfg, "thumbGesture")
            fireGestureOutcome(outcome, map: effective.thumbGestures)
        }

        // 물리 버튼 클릭 즉시 UI 하이라이트 + 무지연 양방향 동기화 (< 5ms)
        let newlyPressed = Set(cids).subtracting(prev)
        let newlyReleased = prev.subtracting(Set(cids))
        if newlyReleased.contains(MXControlID.modeShiftTop.rawValue) && isCoexistingWithLogiOptions() {
            // Logi Options+가 버튼 뗌 시점에 모드 전환을 적용하는 경우에도 즉시 동기화
            LogitechHIDPPBroker.shared.refreshSmartShiftAsync(afterMilliseconds: 25)
            LogitechHIDPPBroker.shared.refreshSmartShiftAsync(afterMilliseconds: 110)
        }
        if newlyPressed.contains(MXControlID.modeShiftTop.rawValue) {
            if isCoexistingWithLogiOptions() {
                // Logi Options+ 공존 중: 이중 토글 방지 + 즉시 UI 펄스 + 30ms 뒤 하드웨어 실측 상태 동기화
                stateCB?(cfg, "modeShift")
                LogitechHIDPPBroker.shared.refreshSmartShiftAsync(afterMilliseconds: 30)
            } else if cfg.modeShiftAction == .toggleWheelMode {
                // Modiv 단독 모드: 메모리 상태 & UI 1ms 선반영 후 단일 20바이트 0x2110 패킷만 비동기 전송!
                lock.lock()
                let nextMode: MXWheelPhysicalMode = (settings.wheelPhysicalMode == .ratchet) ? .freeSpin : .ratchet
                settings.wheelPhysicalMode = nextMode
                let updated = settings
                let persist = onPersistSettings
                lock.unlock()

                stateCB?(updated, "modeShift")
                LogitechHIDPPBroker.shared.setSmartShiftAsync(
                    wheelMode: nextMode,
                    enabled: updated.smartShiftEnabled,
                    sensitivity: updated.smartShiftSensitivity,
                    torque: updated.smartShiftTorque
                )
                if let data = try? JSONEncoder().encode(updated), let json = String(data: data, encoding: .utf8) {
                    persist?(json)
                }
            } else {
                stateCB?(cfg, "modeShift")
                executeAction(cfg.modeShiftAction)
            }
        }
        if newlyPressed.contains(MXControlID.wheelTiltLeft.rawValue) {
            stateCB?(cfg, "middleWheel")
            if !isCoexistingWithLogiOptions() {
                executeAction(effective.tiltLeftAction)
            }
        }
        if newlyPressed.contains(MXControlID.wheelTiltRight.rawValue) {
            stateCB?(cfg, "middleWheel")
            if !isCoexistingWithLogiOptions() {
                executeAction(effective.tiltRightAction)
            }
        }
        if newlyPressed.contains(MXControlID.backButton.rawValue) {
            stateCB?(cfg, "backButton")
        }
        if newlyPressed.contains(MXControlID.forwardButton.rawValue) {
            stateCB?(cfg, "forwardButton")
        }
        if newlyPressed.contains(MXControlID.middleClick.rawValue) {
            stateCB?(cfg, "middleWheel")
        }
    }

    private func handleRawXY(dx: Int, dy: Int) {
        lock.lock()
        let gestures = activeEffectiveConfig.thumbGestures
        let outcome = gestureMachine.handleRawXY(dx: dx, dy: dy, thresholdPx: gestures.thresholdPx)
        lock.unlock()
        if let outcome {
            fireGestureOutcome(outcome, map: gestures)
        }
    }

    private func fireGestureOutcome(_ outcome: MXGestureOutcome, map: MXGestureMap) {
        let action: MXButtonAction
        switch outcome {
        case .tap: action = map.tap
        case .swipeUp: action = map.swipeUp
        case .swipeDown: action = map.swipeDown
        case .swipeLeft: action = map.swipeLeft
        case .swipeRight: action = map.swipeRight
        }
        DispatchQueue.main.async {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        executeAction(action)
    }

    private func handleDivertedThumbWheel(rotation: Int, singleTap: Bool) {
        guard rotation != 0 else { return }

        lock.lock()
        let cfg = settings
        let role = activeEffectiveConfig.thumbWheelRole
        let steps = thumbWheelAccumulator.consume(rotation: rotation, thumbWheelSpeed: cfg.thumbWheelSpeed)
        lock.unlock()

        guard steps != 0 else { return }
        let forward = steps > 0
        switch role {
        case .horizontalScroll, .timelineScrub:
            let px = Double(steps) * (role == .timelineScrub ? 42.0 : 28.0) * cfg.thumbWheelSpeed
            emitSyntheticScroll(deltaY: 0, deltaX: cfg.invertHorizontalWheel ? -px : px)
        case .switchTabs:
            executeAction(forward ? .tabNext : .tabPrevious)
        case .zoomInOut:
            executeAction(forward ? .zoomIn : .zoomOut)
        case .volumeControl:
            let audio = AudioBroker.shared
            let cur = audio.outputVolume()
            _ = audio.setOutputVolume(max(0, min(1, cur + (forward ? 0.05 : -0.05))))
        }
        _ = singleTap
    }

    // MARK: - CoreGraphics Event Tap Handling

    private func handleCGEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticTag {
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .scrollWheel:
            return handleScrollWheel(event)
        case .otherMouseDown:
            return handleOtherMouseButton(event)
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged:
            return handlePointerMove(event)
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func handlePointerMove(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let cfg = currentSettings()
        // macOS 네이티브 / logiExact 기본 gain=1.0일 때는 커널 포인터 그대로 통과(0μs 오버헤드)
        if cfg.pointerCurveMode == .macosNative {
            return Unmanaged.passUnretained(event)
        }
        if cfg.pointerCurveMode == .logiExact && abs(cfg.pointerSpeedGain - 1.0) < 0.01 {
            return Unmanaged.passUnretained(event)
        }
        let dx = event.getDoubleValueField(.mouseEventDeltaX)
        let dy = event.getDoubleValueField(.mouseEventDeltaY)
        guard dx != 0 || dy != 0 else { return Unmanaged.passUnretained(event) }

        lock.lock()
        let out = pointerCurve.transformDelta(
            dx: dx,
            dy: dy,
            mode: cfg.pointerCurveMode,
            baseGain: cfg.pointerSpeedGain,
            customSlope: cfg.customAccelSlope,
            customThreshold: cfg.customAccelThreshold
        )
        processedEventsCount += 1
        lock.unlock()

        event.setIntegerValueField(.mouseEventDeltaX, value: out.outX)
        event.setIntegerValueField(.mouseEventDeltaY, value: out.outY)
        return Unmanaged.passUnretained(event)
    }

    private func handleScrollWheel(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        // 트랙패드 연속 제스처(isContinuous == 1 && scrollPhase != 0)는 절대 건드리지 않고 원형 보존
        let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        let scrollPhase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
        let momentumPhase = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
        if isContinuous && (scrollPhase != 0 || momentumPhase != 0) {
            return Unmanaged.passUnretained(event)
        }

        lock.lock()
        let cfg = settings
        let effective = activeEffectiveConfig
        lock.unlock()
        let mode = effective.scrollMode
        let speedMult = effective.scrollSpeedMultiplier

        let rawLineY = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
        let rawLineX = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2))
        let rawPtY = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        let rawPtX = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)

        let dirY: Double = cfg.invertVerticalWheel ? -1.0 : 1.0
        let dirX: Double = cfg.invertHorizontalWheel ? -1.0 : 1.0

        // 가로 썸 휠이 표준 이벤트로 들어올 때 앱별 역할 처리
        if rawLineY == 0 && (rawLineX != 0 || rawPtX != 0) {
            let role = effective.thumbWheelRole
            if role != .horizontalScroll {
                let forward = (rawLineX != 0 ? rawLineX : rawPtX) > 0
                switch role {
                case .switchTabs:
                    executeAction(forward ? .tabNext : .tabPrevious)
                    return nil
                case .zoomInOut:
                    executeAction(forward ? .zoomIn : .zoomOut)
                    return nil
                case .volumeControl:
                    let audio = AudioBroker.shared
                    _ = audio.setOutputVolume(max(0, min(1, audio.outputVolume() + (forward ? 0.05 : -0.05))))
                    return nil
                case .timelineScrub, .horizontalScroll:
                    break
                }
            }
        }

        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let wheelDt = lastWheelEventTime > 0 ? (now - lastWheelEventTime) : 0.25
        lastWheelEventTime = now
        processedEventsCount += 1
        lock.unlock()

        let baseScrollGain = MXMagSpeedScrollState.logiScrollPercentToGain(speedMult)
        let lowBoost = MXMagSpeedScrollState.lowSpeedBoostMultiplier(dt: wheelDt, boost: cfg.lowSpeedScrollBoost)
        let scrollGain = baseScrollGain * lowBoost
        let thumbGain = MXMagSpeedScrollState.logiScrollPercentToGain(cfg.thumbWheelSpeed)

        switch mode {
        case .logiSmooth:
            let inputY = (rawPtY != 0 ? (rawPtY / 12.0) : rawLineY) * dirY * lowBoost
            let inputX = (rawPtX != 0 ? (rawPtX / 12.0) : rawLineX) * dirX * thumbGain
            lock.lock()
            scrollState.injectWheelTick(
                deltaY: inputY,
                deltaX: inputX,
                now: now,
                speedMultiplier: speedMult,
                smoothness: cfg.scrollSmoothness,
                isHiRes: isContinuous || rawPtY != 0
            )
            lock.unlock()
            ensureScrollTimerRunning()
            return nil

        case .hiresRaw:
            // 기본 50%(1.0x) + 저속 부스트 1.0x + 비반전 수직 휠은 단 1비트도 건드리지 않고 macOS 원형 이벤트 그대로 통과
            if rawLineX == 0 && rawPtX == 0 && !cfg.invertVerticalWheel && abs(scrollGain - 1.0) < 0.02 {
                return Unmanaged.passUnretained(event)
            }
            if !cfg.invertVerticalWheel && !cfg.invertHorizontalWheel && abs(scrollGain - 1.0) < 0.02 && abs(thumbGain - 1.0) < 0.02 {
                return Unmanaged.passUnretained(event)
            }
            let basePtY = rawPtY != 0 ? rawPtY : rawLineY * 16.0
            let basePtX = rawPtX != 0 ? rawPtX : rawLineX * 16.0
            var scaledPtY = basePtY * dirY * scrollGain
            // 저속 1틱 시 macOS 커널의 극소 픽셀 출력을 보정해 천천히 굴려도 시원하게 이동하도록 최소 바닥값 보장
            if lowBoost > 1.05 && (basePtY != 0 || rawLineY != 0) {
                let minFloor = 18.0 * lowBoost * max(0.8, baseScrollGain)
                if abs(scaledPtY) < minFloor {
                    let sign: Double = (scaledPtY != 0 ? scaledPtY : (rawLineY * dirY)) >= 0 ? 1.0 : -1.0
                    scaledPtY = sign * minFloor
                }
            }
            let scaledPtX = basePtX * dirX * thumbGain

            // Electron/Chromium(Claude, Chrome 등)은 DeltaAxis1 & FixedPtDeltaAxis1(줄 단위)을 읽고,
            // AppKit/SwiftUI/WebKit은 PointDeltaAxis1(픽셀 단위)을 읽는다.
            // CoreGraphics는 DeltaAxis1을 나중에 쓰면 PointDelta/FixedPtDelta를 내부 덮어쓰기하므로
            // 반드시 DeltaAxis1 -> FixedPtDeltaAxis1 -> PointDeltaAxis1 순서로 기록해야 전 앱 100% 동일하게 적용된다!
            var lineFloatY = (rawLineY != 0 ? rawLineY : (rawPtY / 16.0)) * dirY * scrollGain
            if lowBoost > 1.05 && lineFloatY != 0 {
                let minLines = lowBoost * max(0.8, baseScrollGain)
                if abs(lineFloatY) < minLines {
                    lineFloatY = (lineFloatY >= 0 ? 1.0 : -1.0) * minLines
                }
            }
            var scaledLineY = Int64(lineFloatY.rounded())
            if lineFloatY != 0 && scaledLineY == 0 {
                scaledLineY = lineFloatY > 0 ? 1 : -1
            }
            let lineFloatX = (rawLineX != 0 ? rawLineX : (rawPtX / 16.0)) * dirX * thumbGain
            var scaledLineX = Int64(lineFloatX.rounded())
            if lineFloatX != 0 && scaledLineX == 0 {
                scaledLineX = lineFloatX > 0 ? 1 : -1
            }

            event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: scaledLineY)
            event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: scaledLineX)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: lineFloatY)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: lineFloatX)
            event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: scaledPtY)
            event.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: scaledPtX)
            return Unmanaged.passUnretained(event)

        case .crispLines:
            // Hi-Res 휠의 미세 틱(rawLineY == 0 && rawPtY != 0)도 버리지 않고 그대로 반영하며, 속도 슬라이더(scrollGain)를 즉시 적용한다.
            let linesPerNotch = max(1.0, Double(cfg.crispLinesPerNotch) * scrollGain)
            let stepY: Double
            if rawLineY != 0 {
                stepY = (rawLineY > 0 ? linesPerNotch : -linesPerNotch) * dirY
            } else if rawPtY != 0 {
                stepY = (rawPtY / 10.0) * scrollGain * dirY
            } else {
                stepY = 0
            }
            let stepX: Double
            if rawLineX != 0 {
                stepX = rawLineX * dirX * thumbGain
            } else if rawPtX != 0 {
                stepX = (rawPtX / 10.0) * dirX * thumbGain
            } else {
                stepX = 0
            }
            let ptY = stepY * 16.0
            let ptX = stepX * 16.0
            var lineOutY = Int64(stepY.rounded())
            if stepY != 0 && lineOutY == 0 { lineOutY = stepY > 0 ? 1 : -1 }
            var lineOutX = Int64(stepX.rounded())
            if stepX != 0 && lineOutX == 0 { lineOutX = stepX > 0 ? 1 : -1 }
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 0)
            event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: lineOutY)
            event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: lineOutX)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: stepY)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: stepX)
            event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: ptY)
            event.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: ptX)
            return Unmanaged.passUnretained(event)
        }
    }

    private func handleOtherMouseButton(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let btn = event.getIntegerValueField(.mouseEventButtonNumber)
        lock.lock()
        let cfg = settings
        let effective = activeEffectiveConfig
        let stateCB = onHardwareStateChanged
        lock.unlock()
        let action: MXButtonAction
        let hotspotTag: String?
        switch btn {
        case 2:
            action = effective.middleAction
            hotspotTag = "middleWheel"
        case 3:
            action = effective.backAction
            hotspotTag = "backButton"
        case 4:
            action = effective.forwardAction
            hotspotTag = "forwardButton"
        case 5:
            action = effective.tiltLeftAction
            hotspotTag = "magSpeedWheel"
        case 6:
            action = effective.tiltRightAction
            hotspotTag = "magSpeedWheel"
        default:
            return Unmanaged.passUnretained(event)
        }
        if let tag = hotspotTag {
            stateCB?(cfg, tag)
        }
        guard action != .systemDefault else { return Unmanaged.passUnretained(event) }

        scrollQueue.async { [weak self] in
            self?.executeAction(action)
        }
        return nil
    }

    // MARK: - VSync-Locked ProMotion 120Hz+ Smooth Scroll Driver (Zero-Idle-CPU)

    private func ensureScrollTimerRunning() {
        lock.lock()
        if displayLink != nil || scrollTimer != nil {
            lock.unlock()
            return
        }
        lastScrollFrameTime = CACurrentMediaTime()

        var link: CVDisplayLink?
        if CVDisplayLinkCreateWithActiveCGDisplays(&link) == kCVReturnSuccess, let dl = link {
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            let cb: CVDisplayLinkOutputCallback = { _, _, _, _, _, ctx in
                guard let ctx else { return kCVReturnSuccess }
                let engine = Unmanaged<MXPointerScrollEngine>.fromOpaque(ctx).takeUnretainedValue()
                engine.tickScrollFrame()
                return kCVReturnSuccess
            }
            if CVDisplayLinkSetOutputCallback(dl, cb, userInfo) == kCVReturnSuccess,
               CVDisplayLinkStart(dl) == kCVReturnSuccess {
                displayLink = dl
                lock.unlock()
                return
            }
        }

        let timer = DispatchSource.makeTimerSource(queue: scrollQueue)
        timer.schedule(deadline: .now(), repeating: .microseconds(8_333), leeway: .microseconds(100))
        timer.setEventHandler { [weak self] in
            self?.tickScrollFrame()
        }
        scrollTimer = timer
        lock.unlock()
        timer.resume()
    }

    private func stopScrollTimer() {
        lock.lock()
        let dl = displayLink
        displayLink = nil
        let t = scrollTimer
        scrollTimer = nil
        scrollState.velocityY = 0
        scrollState.velocityX = 0
        scrollState.accumY = 0
        scrollState.accumX = 0
        lock.unlock()
        if let dl {
            CVDisplayLinkStop(dl)
        }
        t?.cancel()
    }

    private func tickScrollFrame() {
        let now = CACurrentMediaTime()
        lock.lock()
        let dt = lastScrollFrameTime > 0 ? (now - lastScrollFrameTime) : (1.0 / 120.0)
        lastScrollFrameTime = now
        let smoothness = settings.scrollSmoothness
        let res = scrollState.step(dt: dt, smoothness: smoothness)
        lock.unlock()

        if res.emitY != 0 || res.emitX != 0 {
            emitSyntheticScroll(deltaY: res.emitY, deltaX: res.emitX)
        }
        if !res.active {
            stopScrollTimer()
        }
    }

    private func emitSyntheticScroll(deltaY: Double, deltaX: Double) {
        let pxY = Int32(deltaY.rounded())
        let pxX = Int32(deltaX.rounded())
        guard pxY != 0 || pxX != 0 else { return }
        guard let ev = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 2,
            wheel1: pxY,
            wheel2: pxX,
            wheel3: 0
        ) else { return }
        ev.setIntegerValueField(.eventSourceUserData, value: Self.syntheticTag)
        ev.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        ev.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(pxY))
        ev.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(pxX))
        ev.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(pxY) / 10.0)
        ev.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: Double(pxX) / 10.0)
        ev.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: deltaY)
        ev.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: deltaX)
        ev.post(tap: .cghidEventTap)
    }

    // MARK: - Native Action & Smart Action Executor

    public func executeAction(_ action: MXButtonAction) {
        onActionFired?(action.titleKo)
        switch action {
        case .systemDefault:
            return
        case .missionControl:
            postKey(126, flags: .maskControl)
        case .appExpose:
            postKey(125, flags: .maskControl)
        case .desktopLeft:
            postKey(123, flags: .maskControl)
        case .desktopRight:
            postKey(124, flags: .maskControl)
        case .showDesktop:
            postKey(103, flags: []) // F11
        case .navigateBack:
            postKey(33, flags: .maskCommand) // Cmd+[
        case .navigateForward:
            postKey(30, flags: .maskCommand) // Cmd+]
        case .tabPrevious:
            postKey(48, flags: [.maskControl, .maskShift]) // Ctrl+Shift+Tab
        case .tabNext:
            postKey(48, flags: .maskControl) // Ctrl+Tab
        case .copy:
            postKey(8, flags: .maskCommand)
        case .paste:
            postKey(9, flags: .maskCommand)
        case .undo:
            postKey(6, flags: .maskCommand)
        case .redo:
            postKey(6, flags: [.maskCommand, .maskShift])
        case .zoomIn:
            postKey(24, flags: .maskCommand)
        case .zoomOut:
            postKey(27, flags: .maskCommand)
        case .playPause:
            postSystemMediaKey(16) // NX_KEYTYPE_PLAY
        case .volumeMute:
            _ = AudioBroker.shared.toggleMute()
        case .spotlight:
            postKey(49, flags: .maskCommand)
        case .screenshot:
            postKey(21, flags: [.maskCommand, .maskShift])
        case .toggleWheelMode:
            lock.lock()
            let nextMode: MXWheelPhysicalMode = (settings.wheelPhysicalMode == .ratchet) ? .freeSpin : .ratchet
            settings.wheelPhysicalMode = nextMode
            let updated = settings
            let persist = onPersistSettings
            let stateCB = onHardwareStateChanged
            lock.unlock()

            stateCB?(updated, "modeShift")
            LogitechHIDPPBroker.shared.setSmartShiftAsync(
                wheelMode: nextMode,
                enabled: updated.smartShiftEnabled,
                sensitivity: updated.smartShiftSensitivity,
                torque: updated.smartShiftTorque
            )
            if let data = try? JSONEncoder().encode(updated), let json = String(data: data, encoding: .utf8) {
                persist?(json)
            }
        case .switchEasyHostNext:
            lock.lock()
            currentHostSlot = (currentHostSlot % 3) + 1
            let nextSlot = currentHostSlot
            lock.unlock()
            _ = LogitechHIDPPBroker.shared.switchEasySwitchHost(slot: nextSlot)
        case .smartActionCleanDesk:
            // Smart Action: 잠자기 방지 ON + 바탕화면 정리 + 음소거 토글
            _ = SystemToggleBroker(powerBroker: PowerBroker.shared).toggle(key: "keep_awake", value: true)
            _ = SystemToggleBroker(powerBroker: PowerBroker.shared).toggle(key: "hide_desktop", value: true)
        }
    }

    private func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags) {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) else {
            return
        }
        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticTag)
        up.setIntegerValueField(.eventSourceUserData, value: Self.syntheticTag)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private func postSystemMediaKey(_ keyType: Int) {
        let downData1 = (keyType << 16) | (0xA << 8)
        let upData1 = (keyType << 16) | (0xB << 8)
        if let downEv = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: 0xA00),
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: downData1,
            data2: -1
        )?.cgEvent {
            downEv.post(tap: .cghidEventTap)
        }
        if let upEv = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: 0xB00),
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: upData1,
            data2: -1
        )?.cgEvent {
            upEv.post(tap: .cghidEventTap)
        }
    }

    public func estimatedMemoryBytes() -> UInt64 {
        let base: UInt64 = isActive ? 36 * 1024 : 8 * 1024
        return base + LogitechHIDPPBroker.shared.estimatedMemoryBytes()
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "mxmouse.status":
            let cfg = currentSettings()
            let devs = LogitechHIDPPBroker.shared.discoverLogitechDevices()
            let logi = LogitechHIDPPBroker.shared.detectLogiOptionsProcesses()
            return [
                "ok": true,
                "active": isActive,
                "dpi": cfg.hardwareDPI,
                "wheel_mode": cfg.wheelPhysicalMode.rawValue,
                "smart_shift": cfg.smartShiftEnabled,
                "devices_count": devs.count,
                "logi_running": logi.isLogiOptionsRunning,
                "logi_ram_mb": Int(logi.totalMemoryMB.rounded())
            ]
        case "mxmouse.set_dpi":
            let dpi = Int(arguments["dpi"] ?? "1600") ?? 1600
            updateSettings { $0.hardwareDPI = max(200, min(8000, dpi)) }
            return ["ok": true, "dpi": currentSettings().hardwareDPI]
        default:
            return ["ok": false, "error": "unknown_mxmouse_command", "command": command]
        }
    }
}
