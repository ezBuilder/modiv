import CoreFoundation
import Darwin
import Foundation
import IOKit
import IOKit.hid
import SQLite3

// MARK: - HID++ 2.0 Protocol Constants & Feature IDs

public enum HIDPPFeatureID: UInt16, CaseIterable, Sendable {
    case root = 0x0000
    case featureSet = 0x0001
    case deviceName = 0x0005
    case batteryStatus = 0x1000
    case unifiedBattery = 0x1004
    case changeHost = 0x1814
    case hostsInfo = 0x1815
    case reprogControlsV4 = 0x1B04
    case smartShiftLegacy = 0x2110
    case smartShiftEnhanced = 0x2111
    case hiResWheel = 0x2121
    case thumbWheel = 0x2150
    case adjustableDPI = 0x2201

    public var displayName: String {
        switch self {
        case .root: return "IRoot"
        case .featureSet: return "IFeatureSet"
        case .deviceName: return "DeviceName"
        case .batteryStatus: return "BatteryStatus"
        case .unifiedBattery: return "UnifiedBattery"
        case .changeHost: return "ChangeHost"
        case .hostsInfo: return "HostsInfo"
        case .reprogControlsV4: return "ReprogControlsV4"
        case .smartShiftLegacy: return "SmartShift"
        case .smartShiftEnhanced: return "SmartShiftEnhanced"
        case .hiResWheel: return "HiResWheel"
        case .thumbWheel: return "ThumbWheel"
        case .adjustableDPI: return "AdjustableDPI"
        }
    }
}

/// MX Master 시리즈 물리 버튼 Control ID (HID++ 2.0 `0x1B04` CID).
public enum MXControlID: UInt16, CaseIterable, Codable, Sendable, Identifiable {
    case middleClick = 0x0052
    case backButton = 0x0053
    case forwardButton = 0x0056
    case wheelTiltLeft = 0x005B
    case wheelTiltRight = 0x005D
    case thumbGesture = 0x00C3
    case modeShiftTop = 0x00C4

    public var id: UInt16 { rawValue }

    public var titleKo: String {
        switch self {
        case .middleClick: return "휠 버튼 (가운데)"
        case .backButton: return "뒤로 버튼"
        case .forwardButton: return "앞으로 버튼"
        case .wheelTiltLeft: return "휠 왼쪽 틸트"
        case .wheelTiltRight: return "휠 오른쪽 틸트"
        case .thumbGesture: return "엄지손가락 버튼"
        case .modeShiftTop: return "맨 위 버튼 (모드 전환)"
        }
    }

    public var titleEn: String {
        switch self {
        case .middleClick: return "Middle Wheel Button"
        case .backButton: return "Back Button"
        case .forwardButton: return "Forward Button"
        case .wheelTiltLeft: return "Wheel Tilt Left"
        case .wheelTiltRight: return "Wheel Tilt Right"
        case .thumbGesture: return "Thumb Gesture Button"
        case .modeShiftTop: return "Top Mode-Shift Button"
        }
    }
}

public struct MXHardwareSmartShiftState: Sendable, Equatable {
    public let wheelMode: MXWheelPhysicalMode
    public let smartShiftEnabled: Bool
    public let sensitivity: Int
    public let torque: Int

    public init(wheelMode: MXWheelPhysicalMode, smartShiftEnabled: Bool, sensitivity: Int, torque: Int = 55) {
        self.wheelMode = wheelMode
        self.smartShiftEnabled = smartShiftEnabled
        self.sensitivity = max(1, min(100, sensitivity))
        self.torque = max(1, min(100, torque))
    }
}

/// 현재 맥의 Logi Options+ `settings.db`에서 읽어낸 비비밀 마우스 설정 스냅샷 (1:1 완전 일치 복제용).
public struct LogiOptionsMouseSnapshot: Sendable, Equatable {
    public let sourcePath: String
    public let dpi: Int
    public let pointerSpeedNormalized: Double
    public let macOSPointerScaling: Double
    public let macOSNaturalScroll: Bool
    public let wheelDirectionStandard: Bool
    public let smoothScrollEnabled: Bool
    public let scrollSpeedNormalized: Double
    public let smartShiftEnabled: Bool
    public let wheelPhysicalMode: MXWheelPhysicalMode
    public let smartShiftSensitivity: Int
    public let thumbWheelDirectionStandard: Bool
    public let thumbWheelSpeedNormalized: Double
    public let thumbWheelSmooth: Bool
    public let gesturePresetName: String
    public let modeShiftAssignedToWheelMode: Bool
    public let middleCardID: String
    public let backCardID: String
    public let forwardCardID: String
    public let thumbWheelCardID: String

    public init(
        sourcePath: String,
        dpi: Int,
        pointerSpeedNormalized: Double,
        macOSPointerScaling: Double,
        macOSNaturalScroll: Bool,
        wheelDirectionStandard: Bool,
        smoothScrollEnabled: Bool,
        scrollSpeedNormalized: Double,
        smartShiftEnabled: Bool,
        wheelPhysicalMode: MXWheelPhysicalMode,
        smartShiftSensitivity: Int,
        thumbWheelDirectionStandard: Bool,
        thumbWheelSpeedNormalized: Double,
        thumbWheelSmooth: Bool,
        gesturePresetName: String,
        modeShiftAssignedToWheelMode: Bool,
        middleCardID: String,
        backCardID: String,
        forwardCardID: String,
        thumbWheelCardID: String
    ) {
        self.sourcePath = sourcePath
        self.dpi = dpi
        self.pointerSpeedNormalized = pointerSpeedNormalized
        self.macOSPointerScaling = macOSPointerScaling
        self.macOSNaturalScroll = macOSNaturalScroll
        self.wheelDirectionStandard = wheelDirectionStandard
        self.smoothScrollEnabled = smoothScrollEnabled
        self.scrollSpeedNormalized = scrollSpeedNormalized
        self.smartShiftEnabled = smartShiftEnabled
        self.wheelPhysicalMode = wheelPhysicalMode
        self.smartShiftSensitivity = smartShiftSensitivity
        self.thumbWheelDirectionStandard = thumbWheelDirectionStandard
        self.thumbWheelSpeedNormalized = thumbWheelSpeedNormalized
        self.thumbWheelSmooth = thumbWheelSmooth
        self.gesturePresetName = gesturePresetName
        self.modeShiftAssignedToWheelMode = modeShiftAssignedToWheelMode
        self.middleCardID = middleCardID
        self.backCardID = backCardID
        self.forwardCardID = forwardCardID
        self.thumbWheelCardID = thumbWheelCardID
    }
}

public enum MXWheelPhysicalMode: UInt8, Codable, CaseIterable, Sendable, Identifiable {
    case freeSpin = 1
    case ratchet = 2

    public var id: UInt8 { rawValue }

    public var titleKo: String {
        self == .ratchet ? "래칫 (단계별 촉각)" : "프리 스핀 (초고속)"
    }

    public var titleEn: String {
        self == .ratchet ? "Ratchet (Tactile)" : "Free-Spin (Hyper)"
    }
}

public enum MXBatteryChargeState: String, Codable, Sendable {
    case discharging
    case charging
    case full
    case slowCharging
    case unknown

    public var titleKo: String {
        switch self {
        case .discharging: return "사용 중"
        case .charging: return "충전 중"
        case .full: return "완충됨"
        case .slowCharging: return "저속 충전"
        case .unknown: return "확인 중"
        }
    }

    public var titleEn: String {
        switch self {
        case .discharging: return "On Battery"
        case .charging: return "Charging"
        case .full: return "Fully Charged"
        case .slowCharging: return "Slow Charging"
        case .unknown: return "Checking"
        }
    }
}

public struct MXBatterySnapshot: Codable, Sendable, Equatable {
    public let percentage: Int
    public let state: MXBatteryChargeState
    public let externalPower: Bool

    public init(percentage: Int, state: MXBatteryChargeState, externalPower: Bool = false) {
        self.percentage = max(0, min(100, percentage))
        self.state = state
        self.externalPower = externalPower
    }
}

public struct MXConnectedDevice: Identifiable, Codable, Sendable, Equatable {
    public var id: String { String(format: "%04X:%04X:%@", vendorID, productID, transport) }
    public let vendorID: Int
    public let productID: Int
    public let productName: String
    public let transport: String
    public let usagePage: Int
    public let usage: Int
    public let maxReportSize: Int
    public let supportsHIDPP: Bool
    public let minDPI: Int
    public let maxDPI: Int
    public let dpiStep: Int
    public let supportsMagSpeed: Bool
    public let supportsThumbWheel: Bool
    public let supportsGestureButton: Bool
    public let easySwitchHosts: Int

    public var isBLE: Bool {
        transport.localizedCaseInsensitiveContains("Bluetooth")
    }

    public var transportLabel: String {
        if isBLE { return "Bluetooth LE (0xFF43)" }
        if productID == 0xC548 { return "Logi Bolt (0xFF00)" }
        if productID == 0xC52B { return "Unifying (0xFF00)" }
        return "\(transport) (0x\(String(format: "%04X", usagePage)))"
    }

    public init(
        vendorID: Int,
        productID: Int,
        productName: String,
        transport: String,
        usagePage: Int,
        usage: Int,
        maxReportSize: Int,
        supportsHIDPP: Bool,
        minDPI: Int = 200,
        maxDPI: Int = 4000,
        dpiStep: Int = 50,
        supportsMagSpeed: Bool = true,
        supportsThumbWheel: Bool = true,
        supportsGestureButton: Bool = true,
        easySwitchHosts: Int = 3
    ) {
        self.vendorID = vendorID
        self.productID = productID
        self.productName = productName
        self.transport = transport
        self.usagePage = usagePage
        self.usage = usage
        self.maxReportSize = maxReportSize
        self.supportsHIDPP = supportsHIDPP
        self.minDPI = minDPI
        self.maxDPI = maxDPI
        self.dpiStep = dpiStep
        self.supportsMagSpeed = supportsMagSpeed
        self.supportsThumbWheel = supportsThumbWheel
        self.supportsGestureButton = supportsGestureButton
        self.easySwitchHosts = easySwitchHosts
    }
}

public struct LogiProcessSnapshot: Identifiable, Sendable, Equatable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let name: String
    public let rssMB: Double

    public init(pid: Int32, name: String, rssMB: Double) {
        self.pid = pid
        self.name = name
        self.rssMB = rssMB
    }
}

public struct LogiConflictReport: Sendable, Equatable {
    public let processes: [LogiProcessSnapshot]
    public var isLogiOptionsRunning: Bool { !processes.isEmpty }
    public var totalMemoryMB: Double { processes.reduce(0) { $0 + $1.rssMB } }

    public init(processes: [LogiProcessSnapshot]) {
        self.processes = processes
    }
}

public struct HIDPPDiagnosticEntry: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let direction: String
    public let summary: BrokerMessage
    public let hex: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), direction: String, summary: BrokerMessage, hex: String) {
        self.id = id
        self.timestamp = timestamp
        self.direction = direction
        self.summary = summary
        self.hex = hex
    }
}

// MARK: - Pure HID++ 2.0 Packet Codec (100% Hardware-Independent & Unit Testable)

public enum HIDPP20Codec {
    public static let shortReportID: UInt8 = 0x10
    public static let longReportID: UInt8 = 0x11
    public static let shortReportLength = 7
    public static let longReportLength = 20
    public static let defaultSoftwareID: UInt8 = 0x0A
    public static let directDeviceIndex: UInt8 = 0xFF
    public static let logitechVendorID: Int = 0x046D

    /// 20바이트 HID++ 2.0 Long Report 생성 (BLE 0xFF43 및 Bolt/Unifying 0xFF00 공통 호환).
    public static func buildLongReport(
        deviceIndex: UInt8 = directDeviceIndex,
        featureIndex: UInt8,
        functionID: UInt8,
        softwareID: UInt8 = defaultSoftwareID,
        params: [UInt8] = []
    ) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: longReportLength)
        bytes[0] = longReportID
        bytes[1] = deviceIndex
        bytes[2] = featureIndex
        bytes[3] = ((functionID & 0x0F) << 4) | (softwareID & 0x0F)
        let copyCount = min(params.count, longReportLength - 4)
        for i in 0..<copyCount {
            bytes[4 + i] = params[i]
        }
        return bytes
    }

    /// Feature `0x0000` (IRoot) `getFeature(featureID)` — 동적 Feature Index 조회.
    public static func encodeRootGetFeature(
        deviceIndex: UInt8 = directDeviceIndex,
        featureID: HIDPPFeatureID
    ) -> [UInt8] {
        let hi = UInt8((featureID.rawValue >> 8) & 0xFF)
        let lo = UInt8(featureID.rawValue & 0xFF)
        return buildLongReport(deviceIndex: deviceIndex, featureIndex: 0x00, functionID: 0x0, params: [hi, lo, 0x00])
    }

    /// Feature `0x2201` (AdjustableDPI) Function 2: `getSensorDpi(sensorIdx)`.
    public static func encodeGetSensorDPI(
        deviceIndex: UInt8 = directDeviceIndex,
        featureIndex: UInt8,
        sensorIndex: UInt8 = 0
    ) -> [UInt8] {
        buildLongReport(deviceIndex: deviceIndex, featureIndex: featureIndex, functionID: 2, params: [sensorIndex])
    }

    /// Feature `0x2201` (AdjustableDPI) Function 3: `setSensorDpi(sensorIdx, dpiBE16)`.
    public static func encodeSetSensorDPI(
        deviceIndex: UInt8 = directDeviceIndex,
        featureIndex: UInt8,
        dpi: Int,
        sensorIndex: UInt8 = 0
    ) -> [UInt8] {
        let clamped = max(200, min(8000, (dpi / 50) * 50))
        let hi = UInt8((clamped >> 8) & 0xFF)
        let lo = UInt8(clamped & 0xFF)
        return buildLongReport(deviceIndex: deviceIndex, featureIndex: featureIndex, functionID: 3, params: [sensorIndex, hi, lo])
    }

    /// Feature `0x2111` (SmartShiftEnhanced) Function 0: `getRatchetControlMode()`.
    public static func encodeGetSmartShift(
        deviceIndex: UInt8 = directDeviceIndex,
        featureIndex: UInt8
    ) -> [UInt8] {
        buildLongReport(deviceIndex: deviceIndex, featureIndex: featureIndex, functionID: 0)
    }

    /// Logitech `mouse_xmanager::_apply_pointer_speed` 공식 지수-거듭제곱 DPI 변환 (`-1.0..+1.0`, 0.0 = defaultDPI 1000).
    /// - `value >= 0`: `pow(defaultDPI, 1 - v) * pow(maxDPI, v)` -> `+0.3` = `1500 DPI` (Logi UI `65%`), `+0.5` = `2000 DPI` (`75%`)
    /// - `value < 0`: `pow(defaultDPI, 1 - |v|) * pow(minDPI, |v|)` -> `-1.0` = `200 DPI` (`0%`)
    public static func logiPointerSpeedToDPI(
        normalizedValue: Double,
        minDPI: Int = 200,
        defaultDPI: Int = 1000,
        maxDPI: Int = 4000,
        step: Int = 50
    ) -> Int {
        let v = max(-1.0, min(1.0, normalizedValue))
        let absV = abs(v)
        let bound = Double(v < 0 ? minDPI : maxDPI)
        let raw = pow(Double(defaultDPI), 1.0 - absV) * pow(bound, absV)
        let rounded = Int(raw.rounded())
        let s = max(1, step)
        let snapped = minDPI + Int((Double(rounded - minDPI) / Double(s)).rounded()) * s
        return max(minDPI, min(maxDPI, snapped))
    }

    /// 하드웨어 DPI -> Logi Options+ UI 포인터 속도 퍼센트(`0..100%`) 역변환 (`1500 DPI -> 65%`, `1000 DPI -> 50%`, `2000 DPI -> 75%`).
    public static func dpiToLogiPointerPercent(
        dpi: Int,
        minDPI: Int = 200,
        defaultDPI: Int = 1000,
        maxDPI: Int = 4000
    ) -> Int {
        let clamped = Double(max(minDPI, min(maxDPI, dpi)))
        let def = Double(max(minDPI + 1, min(maxDPI - 1, defaultDPI)))
        let norm: Double
        if clamped >= def {
            norm = log(clamped / def) / log(Double(maxDPI) / def)
        } else {
            norm = -log(clamped / def) / log(Double(minDPI) / def)
        }
        return max(0, min(100, Int((((norm + 1.0) * 0.5) * 100.0).rounded())))
    }

    /// Logitech `devio_feature_smartshift` / `devio_feature_xsmartshift` 공식 감도 변환 (`0..100%` -> `autoDisengage 4..50`, `50 + sens * -46 / 100`).
    public static func logiSmartShiftAutoDisengage(
        wheelMode: MXWheelPhysicalMode,
        smartShiftEnabled: Bool,
        sensitivity: Int
    ) -> UInt8 {
        // Logitech 원본 규칙: 래칫(2) 모드에서 SmartShift가 켜진 경우에만 4..50, 프리 스핀(1)이거나 꺼짐이면 0xFF
        guard smartShiftEnabled && wheelMode == .ratchet else { return 0xFF }
        let s = Double(max(0, min(100, sensitivity)))
        let speed = Int((50.0 + (s * -46.0) / 100.0).rounded())
        return UInt8(max(4, min(50, speed)))
    }

    /// Feature `0x2110` (SmartShift, MX Master 3 실기기 `0xB023` 사용) Function 1.
    public static func encodeSetSmartShiftLegacy(
        deviceIndex: UInt8 = directDeviceIndex,
        featureIndex: UInt8,
        wheelMode: MXWheelPhysicalMode,
        smartShiftEnabled: Bool,
        sensitivity: Int
    ) -> [UInt8] {
        let autoDisengage = logiSmartShiftAutoDisengage(
            wheelMode: wheelMode,
            smartShiftEnabled: smartShiftEnabled,
            sensitivity: sensitivity
        )
        return buildLongReport(
            deviceIndex: deviceIndex,
            featureIndex: featureIndex,
            functionID: 1,
            params: [wheelMode.rawValue, autoDisengage, autoDisengage]
        )
    }

    /// Feature `0x2111` / `0x2110` 응답·이벤트 디코딩 (Logitech `get_sensitivity` 원본 수식 1:1 정합).
    public static func decodeSmartShiftState(report: [UInt8], isLegacy2110: Bool = false) -> MXHardwareSmartShiftState? {
        guard report.count >= 7 else { return nil }
        let rawMode = report[4]
        let wheelMode: MXWheelPhysicalMode
        if rawMode == 1 {
            wheelMode = .freeSpin
        } else if rawMode == 2 {
            wheelMode = .ratchet
        } else {
            return nil
        }
        let autoDisengage = report[5]
        let enabled = (wheelMode == .ratchet && autoDisengage > 0 && autoDisengage < 0xFF)
        let sensitivity: Int
        if !enabled {
            sensitivity = 50
        } else {
            let clamped = max(4, min(50, Int(autoDisengage)))
            sensitivity = max(0, min(100, Int((Double(clamped - 50) * 100.0 / -46.0).rounded())))
        }
        let torque = (!isLegacy2110 && report[6] > 0 && report[6] <= 100) ? Int(report[6]) : 55
        return MXHardwareSmartShiftState(
            wheelMode: wheelMode,
            smartShiftEnabled: enabled,
            sensitivity: sensitivity,
            torque: torque
        )
    }

    /// Feature `0x2111` (SmartShiftEnhanced) Function 1: `setRatchetControlMode(wheelMode, autoDisengage, torque)`.
    /// - `wheelMode`: 1 = FreeSpin, 2 = Ratchet
    /// - `autoDisengage`: 4..50 (SmartShift 감도, 낮을수록 쉽게 프리 스핀 해제), 0xFF = 자동 해제 끔
    /// - `torque`: 1..100 (래칫 토크 강도)
    public static func encodeSetSmartShiftEnhanced(
        deviceIndex: UInt8 = directDeviceIndex,
        featureIndex: UInt8,
        wheelMode: MXWheelPhysicalMode,
        smartShiftEnabled: Bool,
        sensitivity: Int,
        torque: Int = 50
    ) -> [UInt8] {
        let autoDisengage = logiSmartShiftAutoDisengage(
            wheelMode: wheelMode,
            smartShiftEnabled: smartShiftEnabled,
            sensitivity: sensitivity
        )
        let clampedTorque = UInt8(max(1, min(100, torque)))
        return buildLongReport(
            deviceIndex: deviceIndex,
            featureIndex: featureIndex,
            functionID: 1,
            params: [wheelMode.rawValue, autoDisengage, clampedTorque]
        )
    }

    /// Feature `0x2121` (HiResWheel) Function 2: `setWheelMode(flags)`.
    /// - Bit 0 (0x01): target/divert to HID++ software notifications
    /// - Bit 1 (0x02): HiRes 8x multiplier mode (Logi Options+ 부드러운 휠 핵심)
    /// - Bit 2 (0x04): Hardware wheel direction invert
    public static func encodeSetHiResWheelMode(
        deviceIndex: UInt8 = directDeviceIndex,
        featureIndex: UInt8,
        hiRes: Bool,
        invert: Bool,
        divert: Bool = false
    ) -> [UInt8] {
        var flags: UInt8 = 0
        if divert { flags |= 0x01 }
        if hiRes { flags |= 0x02 }
        if invert { flags |= 0x04 }
        return buildLongReport(deviceIndex: deviceIndex, featureIndex: featureIndex, functionID: 2, params: [flags])
    }

    /// Feature `0x2150` (ThumbWheel) Function 2: `setThumbwheelReporting(divert, invert)`.
    public static func encodeSetThumbWheelReporting(
        deviceIndex: UInt8 = directDeviceIndex,
        featureIndex: UInt8,
        divert: Bool,
        invert: Bool
    ) -> [UInt8] {
        buildLongReport(
            deviceIndex: deviceIndex,
            featureIndex: featureIndex,
            functionID: 2,
            params: [divert ? 0x01 : 0x00, invert ? 0x01 : 0x00]
        )
    }

    /// Feature `0x1B04` (ReprogControlsV4) Function 3: `setCidReporting(cid, flags, remap)`.
    /// - `flags`: Bit 0 (divert), Bit 1 (dvalid), Bit 4 (rawXY), Bit 5 (rvalid) -> `0x03` / `0x33`
    public static func encodeSetCIDReporting(
        deviceIndex: UInt8 = directDeviceIndex,
        featureIndex: UInt8,
        cid: MXControlID,
        divert: Bool,
        rawXY: Bool
    ) -> [UInt8] {
        let cidHi = UInt8((cid.rawValue >> 8) & 0xFF)
        let cidLo = UInt8(cid.rawValue & 0xFF)
        var flags: UInt8 = 0x02 // dvalid always set so firmware applies divert bit
        if divert { flags |= 0x01 }
        if rawXY { flags |= 0x30 } // rawXY + rvalid
        else { flags |= 0x20 }     // rvalid with rawXY=0 to cleanly disable
        return buildLongReport(
            deviceIndex: deviceIndex,
            featureIndex: featureIndex,
            functionID: 3,
            params: [cidHi, cidLo, flags, 0x00, 0x00]
        )
    }

    /// Feature `0x1004` (UnifiedBattery) Function 1: `getStatus()`.
    public static func encodeGetUnifiedBattery(
        deviceIndex: UInt8 = directDeviceIndex,
        featureIndex: UInt8
    ) -> [UInt8] {
        buildLongReport(deviceIndex: deviceIndex, featureIndex: featureIndex, functionID: 1)
    }

    /// Feature `0x1000` (BatteryStatus, MX Master 3 실기기 `0xB023` 사용) Function 0: `getBatteryLevelStatus()`.
    public static func encodeGetLegacyBattery(
        deviceIndex: UInt8 = directDeviceIndex,
        featureIndex: UInt8
    ) -> [UInt8] {
        buildLongReport(deviceIndex: deviceIndex, featureIndex: featureIndex, functionID: 0)
    }

    /// Feature `0x1000` 응답 디코딩 (`[4]=level%, [5]=nextLevel%, [6]=status`).
    public static func decodeLegacyBattery(report: [UInt8]) -> MXBatterySnapshot? {
        guard report.count >= 7 else { return nil }
        let pct = Int(report[4])
        guard pct >= 0 && pct <= 100 else { return nil }
        let rawStatus = report[6]
        let state: MXBatteryChargeState
        switch rawStatus {
        case 0: state = .discharging
        case 1, 2: state = .charging
        case 3: state = .full
        case 4: state = .slowCharging
        default: state = .unknown
        }
        return MXBatterySnapshot(
            percentage: pct,
            state: state,
            externalPower: state == .charging || state == .full || state == .slowCharging
        )
    }

    /// Feature `0x1814` (ChangeHost) Function 1: `setCurrentHost(hostIndex: 0..2)`.
    public static func encodeChangeHost(
        deviceIndex: UInt8 = directDeviceIndex,
        featureIndex: UInt8,
        hostIndex: Int
    ) -> [UInt8] {
        let clamped = UInt8(max(0, min(2, hostIndex)))
        return buildLongReport(deviceIndex: deviceIndex, featureIndex: featureIndex, functionID: 1, params: [clamped])
    }

    /// 모듈 종료·삭제 시 HID++ 채널 종료 직전에 보낼 버튼 undivert · 휠 복원(및 선택적 DPI/SmartShift 공장값 복구) 패킷 시퀀스를 생성한다.
    public static func buildHardwareReleasePackets(
        deviceIndex: UInt8 = directDeviceIndex,
        featureIndexes: [HIDPPFeatureID: UInt8],
        resetDPI: Bool = false
    ) -> [[UInt8]] {
        var packets: [[UInt8]] = []
        if let reprogIdx = featureIndexes[.reprogControlsV4] {
            let managedCIDs: [MXControlID] = [.thumbGesture, .modeShiftTop, .wheelTiltLeft, .wheelTiltRight]
            for cid in managedCIDs {
                packets.append(
                    encodeSetCIDReporting(
                        deviceIndex: deviceIndex,
                        featureIndex: reprogIdx,
                        cid: cid,
                        divert: false,
                        rawXY: false
                    )
                )
            }
        }
        if let thumbIdx = featureIndexes[.thumbWheel] {
            packets.append(
                encodeSetThumbWheelReporting(
                    deviceIndex: deviceIndex,
                    featureIndex: thumbIdx,
                    divert: false,
                    invert: false
                )
            )
        }
        if let hiResIdx = featureIndexes[.hiResWheel] {
            packets.append(
                encodeSetHiResWheelMode(
                    deviceIndex: deviceIndex,
                    featureIndex: hiResIdx,
                    hiRes: false,
                    invert: false,
                    divert: false
                )
            )
        }
        if resetDPI {
            if let enhIdx = featureIndexes[.smartShiftEnhanced] {
                packets.append(
                    encodeSetSmartShiftEnhanced(
                        deviceIndex: deviceIndex,
                        featureIndex: enhIdx,
                        wheelMode: .ratchet,
                        smartShiftEnabled: true,
                        sensitivity: 30,
                        torque: 50
                    )
                )
            } else if let legIdx = featureIndexes[.smartShiftLegacy] {
                packets.append(
                    encodeSetSmartShiftLegacy(
                        deviceIndex: deviceIndex,
                        featureIndex: legIdx,
                        wheelMode: .ratchet,
                        smartShiftEnabled: true,
                        sensitivity: 30
                    )
                )
            }
            if let dpiIdx = featureIndexes[.adjustableDPI] {
                packets.append(encodeSetSensorDPI(deviceIndex: deviceIndex, featureIndex: dpiIdx, dpi: 1000))
            }
        }
        return packets
    }

    // MARK: - Response & Notification Decoders

    public static func decodeFeatureIndex(report: [UInt8]) -> UInt8? {
        guard report.count >= 5, report[2] == 0x00 else { return nil }
        let idx = report[4]
        return idx == 0 ? nil : idx
    }

    public static func decodeSensorDPI(report: [UInt8]) -> Int? {
        guard report.count >= 7 else { return nil }
        let dpi = (Int(report[5]) << 8) | Int(report[6])
        return (dpi >= 100 && dpi <= 25600) ? dpi : nil
    }

    public static func decodeUnifiedBattery(report: [UInt8]) -> MXBatterySnapshot? {
        guard report.count >= 7 else { return nil }
        let pct = Int(report[4])
        guard pct >= 0 && pct <= 100 else { return nil }
        let rawStatus = report[6]
        let state: MXBatteryChargeState
        switch rawStatus {
        case 0: state = .discharging
        case 1: state = .charging
        case 2, 3: state = .full
        case 4: state = .slowCharging
        default: state = .unknown
        }
        let external = (state == .charging || state == .full || state == .slowCharging)
        return MXBatterySnapshot(percentage: pct, state: state, externalPower: external)
    }

    /// `0x1B04` Event 0 (divertedButtonsEvent): 최대 4개의 동시 눌림 16-bit CID 배열 파싱.
    public static func decodeDivertedButtons(report: [UInt8]) -> [UInt16] {
        guard report.count >= 12 else { return [] }
        var cids: [UInt16] = []
        for slot in 0..<4 {
            let offset = 4 + slot * 2
            let cid = (UInt16(report[offset]) << 8) | UInt16(report[offset + 1])
            if cid != 0 {
                cids.append(cid)
            }
        }
        return cids
    }

    /// `0x1B04` Event 1 (divertedRawMouseXYEvent): 부호 있는 16-bit Big-Endian `(dx, dy)` 변위.
    public static func decodeRawXY(report: [UInt8]) -> (dx: Int, dy: Int)? {
        guard report.count >= 8 else { return nil }
        let dx = Int(Int16(bitPattern: (UInt16(report[4]) << 8) | UInt16(report[5])))
        let dy = Int(Int16(bitPattern: (UInt16(report[6]) << 8) | UInt16(report[7])))
        return (dx, dy)
    }

    /// `0x2150` Event 0 (thumbwheelEvent): 부호 있는 16-bit 회전량, 타임스탬프, 상태 플래그.
    public static func decodeThumbWheelEvent(report: [UInt8]) -> (rotation: Int, singleTap: Bool, touch: Bool)? {
        guard report.count >= 10 else { return nil }
        let rotation = Int(Int16(bitPattern: (UInt16(report[4]) << 8) | UInt16(report[5])))
        let flags = report[9]
        let singleTap = (flags & 0x01) != 0
        let touch = (flags & 0x04) != 0
        return (rotation, singleTap, touch)
    }

    public static func hexString(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}

// MARK: - Known Logitech Hardware Specifications

public enum LogitechDeviceSpecs {
    public struct Spec: Sendable {
        public let modelName: String
        public let minDPI: Int
        public let maxDPI: Int
        public let dpiStep: Int
        public let hasMagSpeed: Bool
        public let hasThumbWheel: Bool
        public let hasGestureButton: Bool
        public let easySwitchHosts: Int
    }

    public static func spec(forProductID pid: Int, fallbackName: String) -> Spec {
        switch pid {
        case 0xB023, 0x4082, 0xB028:
            return Spec(
                modelName: fallbackName.isEmpty ? "MX Master 3" : fallbackName,
                minDPI: 200, maxDPI: 4000, dpiStep: 50,
                hasMagSpeed: true, hasThumbWheel: true, hasGestureButton: true, easySwitchHosts: 3
            )
        case 0xB034:
            return Spec(
                modelName: fallbackName.isEmpty ? "MX Master 3S" : fallbackName,
                minDPI: 200, maxDPI: 8000, dpiStep: 50,
                hasMagSpeed: true, hasThumbWheel: true, hasGestureButton: true, easySwitchHosts: 3
            )
        case 0xB019, 0x4069:
            return Spec(
                modelName: fallbackName.isEmpty ? "MX Master 2S" : fallbackName,
                minDPI: 200, maxDPI: 4000, dpiStep: 50,
                hasMagSpeed: true, hasThumbWheel: true, hasGestureButton: true, easySwitchHosts: 3
            )
        case 0xB025, 0xB037:
            return Spec(
                modelName: fallbackName.isEmpty ? "MX Anywhere 3" : fallbackName,
                minDPI: 200, maxDPI: pid == 0xB037 ? 8000 : 4000, dpiStep: 50,
                hasMagSpeed: true, hasThumbWheel: false, hasGestureButton: true, easySwitchHosts: 3
            )
        case 0xB020, 0xB033:
            return Spec(
                modelName: fallbackName.isEmpty ? "MX Vertical / Lift" : fallbackName,
                minDPI: 400, maxDPI: 4000, dpiStep: 50,
                hasMagSpeed: false, hasThumbWheel: false, hasGestureButton: false, easySwitchHosts: 3
            )
        default:
            let lower = fallbackName.lowercased()
            let isMX3S = lower.contains("3s")
            let isMX = lower.contains("mx master") || lower.contains("mx anywhere")
            return Spec(
                modelName: fallbackName.isEmpty ? "Logitech HID++ Mouse" : fallbackName,
                minDPI: 200,
                maxDPI: isMX3S ? 8000 : 4000,
                dpiStep: 50,
                hasMagSpeed: isMX,
                hasThumbWheel: lower.contains("master"),
                hasGestureButton: isMX,
                easySwitchHosts: isMX ? 3 : 1
            )
        }
    }
}

// MARK: - Live IOKit HID++ 2.0 Driver Broker

/// Logitech MX Master 3 / 3S / 2S / Bolt / Unifying 네이티브 HID++ 2.0 드라이버.
/// - BLE(`UsagePage 0xFF43`)와 Bolt/Unifying(`UsagePage 0xFF00`)을 모두 자동 탐지한다.
/// - 유휴 상태에서는 백그라운드 폴링 0%, 연결/활성화 시에만 초경량 HID RunLoop를 가동한다.
public final class LogitechHIDPPBroker: @unchecked Sendable {
    public static let shared = LogitechHIDPPBroker()

    private let lock = NSLock()
    private var hidManager: IOHIDManager?
    private var activeDevice: IOHIDDevice?
    private var hidThread: Thread?
    private var hidRunLoop: CFRunLoop?
    private var inputBuffer = [UInt8](repeating: 0, count: 64)

    private var featureIndexes: [HIDPPFeatureID: UInt8] = [:]
    private var deviceIndex: UInt8 = HIDPP20Codec.directDeviceIndex
    private var lastBattery: MXBatterySnapshot?
    private var lastHardwareDPI: Int?
    private var lastWriteError: BrokerMessage?
    private var diagnostics: [HIDPPDiagnosticEntry] = []
    private var pendingResponse: (featureIdx: UInt8, funcID: UInt8, sem: DispatchSemaphore, result: [UInt8]?)?
    private var lastLocalSmartShiftWriteTime: TimeInterval = 0
    private let ioQueue = DispatchQueue(label: "app.ezbuilder.modiv.hidpp.io", qos: .userInteractive)

    public var onDivertedButtons: (@Sendable ([UInt16]) -> Void)?
    public var onRawXYDisplacement: (@Sendable (Int, Int) -> Void)?
    public var onThumbWheelRotate: (@Sendable (Int, Bool) -> Void)?
    public var onBatteryUpdated: (@Sendable (MXBatterySnapshot) -> Void)?
    public var onSmartShiftSynced: (@Sendable (MXHardwareSmartShiftState) -> Void)?

    public init() {}

    deinit {
        stopHIDChannel()
    }

    // MARK: - Read-Only Hardware Discovery (No Seize, Zero Interference)

    /// 현재 맥에 연결된 Logitech 마우스 및 HID++ 2.0 인터페이스를 IOKit으로 즉시 탐지한다.
    public func discoverLogitechDevices() -> [MXConnectedDevice] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [kIOHIDVendorIDKey as String: HIDPP20Codec.logitechVendorID]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        guard IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            return []
        }
        defer { IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)) }

        guard let devSet = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else {
            return []
        }

        var bestByPID: [Int: MXConnectedDevice] = [:]
        for dev in devSet {
            let vid = (IOHIDDeviceGetProperty(dev, kIOHIDVendorIDKey as CFString) as? Int) ?? 0
            let pid = (IOHIDDeviceGetProperty(dev, kIOHIDProductIDKey as CFString) as? Int) ?? 0
            guard vid == HIDPP20Codec.logitechVendorID, pid != 0 else { continue }

            let product = (IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String) ?? ""
            let transport = (IOHIDDeviceGetProperty(dev, kIOHIDTransportKey as CFString) as? String) ?? "USB"
            let primaryPage = (IOHIDDeviceGetProperty(dev, kIOHIDPrimaryUsagePageKey as CFString) as? Int) ?? 0
            let primaryUsage = (IOHIDDeviceGetProperty(dev, kIOHIDPrimaryUsageKey as CFString) as? Int) ?? 0
            let maxOut = (IOHIDDeviceGetProperty(dev, kIOHIDMaxOutputReportSizeKey as CFString) as? Int) ?? 0

            // BLE HID++ 2.0는 DeviceUsagePairs에 UsagePage 0xFF43(65347)이 포함됨
            var hidppPage = primaryPage
            var hidppUsage = primaryUsage
            var hasHIDPP = (primaryPage == 0xFF00 || primaryPage == 0xFF43)
            if let pairs = IOHIDDeviceGetProperty(dev, kIOHIDDeviceUsagePairsKey as CFString) as? [[String: Any]] {
                for pair in pairs {
                    let p = (pair[kIOHIDDeviceUsagePageKey as String] as? Int) ?? 0
                    let u = (pair[kIOHIDDeviceUsageKey as String] as? Int) ?? 0
                    if p == 0xFF43 || p == 0xFF00 {
                        hasHIDPP = true
                        hidppPage = p
                        hidppUsage = u
                        break
                    }
                }
            }

            let spec = LogitechDeviceSpecs.spec(forProductID: pid, fallbackName: product)
            let entry = MXConnectedDevice(
                vendorID: vid,
                productID: pid,
                productName: spec.modelName,
                transport: transport,
                usagePage: hidppPage,
                usage: hidppUsage,
                maxReportSize: maxOut,
                supportsHIDPP: hasHIDPP,
                minDPI: spec.minDPI,
                maxDPI: spec.maxDPI,
                dpiStep: spec.dpiStep,
                supportsMagSpeed: spec.hasMagSpeed,
                supportsThumbWheel: spec.hasThumbWheel,
                supportsGestureButton: spec.hasGestureButton,
                easySwitchHosts: spec.easySwitchHosts
            )

            // 동일 PID 중 HID++ 채널 지원 노드 우선 유지
            if let existing = bestByPID[pid] {
                if !existing.supportsHIDPP && entry.supportsHIDPP {
                    bestByPID[pid] = entry
                }
            } else {
                bestByPID[pid] = entry
            }
        }

        return bestByPID.values.sorted { lhs, rhs in
            if lhs.supportsHIDPP != rhs.supportsHIDPP { return lhs.supportsHIDPP }
            return lhs.productName < rhs.productName
        }
    }

    /// 현재 실행 중인 Logi Options+ 백그라운드 프로세스 및 실측 메모리(RSS MB)를 libproc으로 직접 조회.
    public func detectLogiOptionsProcesses() -> LogiConflictReport {
        let estimated = proc_listallpids(nil, 0)
        guard estimated > 0 else { return LogiConflictReport(processes: []) }
        var pids = [pid_t](repeating: 0, count: Int(estimated) + 128)
        // 주의: macOS proc_listallpids()는 바이트 크기가 아니라 PID 개수(count)를 반환한다!
        let foundCount = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard foundCount > 0 else { return LogiConflictReport(processes: []) }

        let actual = min(Int(foundCount), pids.count)
        var matched: [LogiProcessSnapshot] = []
        var nameBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))

        for i in 0..<actual {
            let pid = pids[i]
            guard pid > 0 else { continue }
            let pathLen = proc_pidpath(pid, &nameBuf, UInt32(nameBuf.count))
            guard pathLen > 0 else { continue }
            let fullPath = String(cString: nameBuf)
            let lower = fullPath.lowercased()
            guard lower.contains("logioptions") || lower.contains("logipluginservice") || lower.contains("logirightsight") else {
                continue
            }
            var info = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.size)
            let res = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size)
            let rssMB = res == size ? Double(info.pti_resident_size) / (1024.0 * 1024.0) : 0
            let procName = URL(fileURLWithPath: fullPath).lastPathComponent
            matched.append(LogiProcessSnapshot(pid: pid, name: procName, rssMB: rssMB))
        }

        return LogiConflictReport(processes: matched.sorted { $0.rssMB > $1.rssMB })
    }

    // MARK: - Live HID++ 2.0 Channel Lifecycle

    public var isChannelOpen: Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeDevice != nil
    }

    public var batterySnapshot: MXBatterySnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return lastBattery
    }

    public var hardwareDPI: Int? {
        lock.lock()
        defer { lock.unlock() }
        return lastHardwareDPI
    }

    public var lastErrorMessage: BrokerMessage? {
        lock.lock()
        defer { lock.unlock() }
        return lastWriteError
    }

    public func resolvedFeatureMap() -> [HIDPPFeatureID: UInt8] {
        lock.lock()
        defer { lock.unlock() }
        return featureIndexes
    }

    public func recentDiagnostics(limit: Int = 24) -> [HIDPPDiagnosticEntry] {
        lock.lock()
        defer { lock.unlock() }
        return Array(diagnostics.suffix(limit))
    }

    @discardableResult
    public func startHIDChannel() -> Bool {
        lock.lock()
        if activeDevice != nil {
            lock.unlock()
            return true
        }
        lock.unlock()

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [kIOHIDVendorIDKey as String: HIDPP20Codec.logitechVendorID]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let openStatus = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard openStatus == kIOReturnSuccess else {
            recordDiagnostic(direction: "ERR", summary: .key("mxmouse.diag.manager_failed", [.verbatim("\(openStatus)")]), hex: "")
            return false
        }

        guard let devSet = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else {
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            return false
        }

        var chosen: IOHIDDevice?
        var chosenDeviceIndex: UInt8 = HIDPP20Codec.directDeviceIndex

        for dev in devSet {
            let primaryPage = (IOHIDDeviceGetProperty(dev, kIOHIDPrimaryUsagePageKey as CFString) as? Int) ?? 0
            let maxOut = (IOHIDDeviceGetProperty(dev, kIOHIDMaxOutputReportSizeKey as CFString) as? Int) ?? 0
            var hasBLEVendor = (primaryPage == 0xFF43)
            var hasUSBVendor = (primaryPage == 0xFF00)
            if let pairs = IOHIDDeviceGetProperty(dev, kIOHIDDeviceUsagePairsKey as CFString) as? [[String: Any]] {
                for pair in pairs {
                    let p = (pair[kIOHIDDeviceUsagePageKey as String] as? Int) ?? 0
                    if p == 0xFF43 { hasBLEVendor = true }
                    if p == 0xFF00 { hasUSBVendor = true }
                }
            }
            if hasBLEVendor && maxOut >= 20 {
                chosen = dev
                chosenDeviceIndex = HIDPP20Codec.directDeviceIndex
                break
            }
            if hasUSBVendor && maxOut >= 7 {
                chosen = dev
                chosenDeviceIndex = 0x01 // Bolt/Unifying slot 1 fallback
            }
        }

        guard let targetDev = chosen else {
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            recordDiagnostic(direction: "INFO", summary: .key("mxmouse.diag.no_device"), hex: "")
            return false
        }

        let devOpen = IOHIDDeviceOpen(targetDev, IOOptionBits(kIOHIDOptionsTypeNone))
        if devOpen != kIOReturnSuccess {
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            lock.lock()
            lastWriteError = devOpen == kIOReturnNotPermitted
                ? .key("mxmouse.diag.open_permission")
                : .key("mxmouse.diag.open_error", [.verbatim("\(devOpen)")])
            lock.unlock()
            recordDiagnostic(direction: "ERR", summary: .key("mxmouse.diag.open_denied", [.verbatim("\(devOpen)")]), hex: "")
            return false
        }

        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            guard let self else {
                ready.signal()
                return
            }
            guard let rl = CFRunLoopGetCurrent() else {
                ready.signal()
                return
            }
            self.lock.lock()
            self.hidRunLoop = rl
            self.lock.unlock()

            let context = Unmanaged.passUnretained(self).toOpaque()
            self.inputBuffer.withUnsafeMutableBufferPointer { buf in
                guard let base = buf.baseAddress else { return }
                IOHIDDeviceRegisterInputReportCallback(
                    targetDev,
                    base,
                    buf.count,
                    LogitechHIDPPBroker.inputReportCallback,
                    context
                )
            }
            IOHIDDeviceScheduleWithRunLoop(targetDev, rl, CFRunLoopMode.defaultMode.rawValue)
            ready.signal()
            CFRunLoopRun()
            IOHIDDeviceUnscheduleFromRunLoop(targetDev, rl, CFRunLoopMode.defaultMode.rawValue)
        }
        thread.name = "app.ezbuilder.modiv.hidpp"
        thread.qualityOfService = QualityOfService.userInteractive

        lock.lock()
        hidManager = manager
        activeDevice = targetDev
        deviceIndex = chosenDeviceIndex
        hidThread = thread
        lastWriteError = nil
        lock.unlock()

        thread.start()
        _ = ready.wait(timeout: .now() + 0.3)

        recordDiagnostic(direction: "OPEN", summary: .key("mxmouse.diag.connected", [.verbatim(String(format: "%02X", chosenDeviceIndex))]), hex: "")
        probeStandardFeatures()
        return true
    }

    public func stopHIDChannel() {
        lock.lock()
        let dev = activeDevice
        let mgr = hidManager
        let rl = hidRunLoop
        activeDevice = nil
        hidManager = nil
        hidRunLoop = nil
        hidThread = nil
        pendingResponse?.sem.signal()
        pendingResponse = nil
        lock.unlock()

        if let rl {
            CFRunLoopStop(rl)
        }
        if let dev {
            IOHIDDeviceClose(dev, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        if let mgr {
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        }
    }

    public func teardown(resetHardwareToFactory: Bool = false) {
        _ = releaseHardwareDiversionsBeforeClose(resetDPI: resetHardwareToFactory)
        stopHIDChannel()
        lock.lock()
        featureIndexes.removeAll()
        diagnostics.removeAll()
        lastBattery = nil
        lastHardwareDPI = nil
        lastWriteError = nil
        lock.unlock()
    }

    /// 채널 종료·모듈 삭제 직전에 divert 해둔 버튼/엄지 휠을 하드웨어 기본 동작으로 복원한다.
    /// `resetDPI == true`일 때는 SmartShift 기본값 및 1000 DPI까지 함께 원복한다.
    @discardableResult
    public func releaseHardwareDiversionsBeforeClose(resetDPI: Bool = false) -> Int {
        guard isChannelOpen else { return 0 }
        lock.lock()
        let indexes = featureIndexes
        lock.unlock()
        guard !indexes.isEmpty else { return 0 }
        let packets = HIDPP20Codec.buildHardwareReleasePackets(
            deviceIndex: currentDeviceIndex(),
            featureIndexes: indexes,
            resetDPI: resetDPI
        )
        var sent = 0
        for pkt in packets {
            if sendReport(pkt, summary: "Teardown HID++ release/undivert") {
                sent += 1
            }
        }
        return sent
    }

    // MARK: - Feature Discovery & Hardware Register Writes

    public func probeStandardFeatures() {
        let targets: [HIDPPFeatureID] = [
            .adjustableDPI,
            .smartShiftEnhanced,
            .smartShiftLegacy,
            .hiResWheel,
            .thumbWheel,
            .reprogControlsV4,
            .unifiedBattery,
            .batteryStatus,
            .changeHost
        ]
        for fid in targets {
            let pkt = HIDPP20Codec.encodeRootGetFeature(deviceIndex: currentDeviceIndex(), featureID: fid)
            if let resp = sendAndReceive(pkt, expectFeatureIdx: 0x00, expectFuncID: 0x0, timeoutSec: 0.18),
               let idx = HIDPP20Codec.decodeFeatureIndex(report: resp) {
                lock.lock()
                featureIndexes[fid] = idx
                lock.unlock()
                recordDiagnostic(
                    direction: "FEAT",
                    summary: .verbatim("\(fid.displayName) (0x\(String(format: "%04X", fid.rawValue))) -> idx 0x\(String(format: "%02X", idx))"),
                    hex: HIDPP20Codec.hexString(Array(resp.prefix(8)))
                )
            }
        }
        _ = refreshBattery()
        _ = readHardwareDPI()
        _ = readHardwareSmartShift()
    }

    /// 현재 마우스 펌웨어에 설정된 래칫/프리 스핀 및 SmartShift 감도를 직접 읽어온다(`0x2111` / `0x2110` func 0).
    @discardableResult
    public func readHardwareSmartShift() -> MXHardwareSmartShiftState? {
        let enhIdx = featureIndex(for: .smartShiftEnhanced)
        let legIdx = featureIndex(for: .smartShiftLegacy)
        guard let idx = enhIdx ?? legIdx else { return nil }
        let isLegacy = (enhIdx == nil)
        let pkt = HIDPP20Codec.encodeGetSmartShift(deviceIndex: currentDeviceIndex(), featureIndex: idx)
        guard let resp = sendAndReceive(pkt, expectFeatureIdx: idx, expectFuncID: 0, timeoutSec: 0.2),
              let state = HIDPP20Codec.decodeSmartShiftState(report: resp, isLegacy2110: isLegacy) else {
            return nil
        }
        lock.lock()
        let cb = onSmartShiftSynced
        lock.unlock()
        cb?(state)
        return state
    }

    /// HID RunLoop를 절대 블로킹하지 않고 백그라운드 고우선 큐에서 휠 모드를 즉시 재조회한다(< 50ms).
    public func refreshSmartShiftAsync(afterMilliseconds delayMs: Int = 40) {
        ioQueue.asyncAfter(deadline: .now() + .milliseconds(max(0, delayMs))) { [weak self] in
            _ = self?.readHardwareSmartShift()
        }
    }

    /// 단일 20바이트 SmartShift 패킷만 비동기 전송(물리 모드 전환 버튼 누름 시 < 5ms 무지연 응답).
    public func setSmartShiftAsync(wheelMode: MXWheelPhysicalMode, enabled: Bool, sensitivity: Int, torque: Int = 55) {
        ioQueue.async { [weak self] in
            _ = self?.setSmartShift(wheelMode: wheelMode, enabled: enabled, sensitivity: sensitivity, torque: torque)
        }
    }

    /// 현재 맥의 macOS 마우스 가속/스크롤 설정 및 Logi Options+ `settings.db`에서 마우스 설정(비비밀 항목 전용)을 1:1 읽어온다.
    public func readLogiOptionsPlusSettings(customDBPath: String? = nil) -> LogiOptionsMouseSnapshot? {
        let macScaling = (CFPreferencesCopyAppValue("com.apple.mouse.scaling" as CFString, kCFPreferencesAnyApplication) as? NSNumber)?.doubleValue ?? 1.5
        let macNatural = (CFPreferencesCopyAppValue("com.apple.swipescrolldirection" as CFString, kCFPreferencesAnyApplication) as? NSNumber)?.boolValue ?? false

        let realHome = NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory()
        let candidates: [String] = [
            customDBPath,
            "\(realHome)/Library/Application Support/LogiOptionsPlus/settings.db",
            "\(NSHomeDirectory())/Library/Application Support/LogiOptionsPlus/settings.db",
            "/Library/Application Support/Logitech.localized/LogiOptionsPlus/settings.db"
        ].compactMap { $0 }

        guard let dbPath = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            return nil
        }

        var db: OpaquePointer?
        let uri = "file:\(dbPath)?mode=ro"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
              let handle = db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(handle) }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "SELECT file FROM data LIMIT 1;", -1, &stmt, nil) == SQLITE_OK,
              let query = stmt else {
            return nil
        }
        defer { sqlite3_finalize(query) }

        guard sqlite3_step(query) == SQLITE_ROW,
              let rawPtr = sqlite3_column_blob(query, 0) else {
            return nil
        }
        let byteLen = Int(sqlite3_column_bytes(query, 0))
        let jsonData = Data(bytes: rawPtr, count: byteLen)
        guard let root = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any] else {
            return nil
        }

        return Self.parseLogiOptionsJSON(
            root,
            sourcePath: dbPath,
            macOSPointerScaling: macScaling,
            macOSNaturalScroll: macNatural,
            maxDPI: discoverLogitechDevices().first?.maxDPI ?? 4000
        )
    }

    /// 순수 JSON 파서 (단위 테스트 100% 검증 가능).
    public static func parseLogiOptionsJSON(
        _ root: [String: Any],
        sourcePath: String,
        macOSPointerScaling: Double,
        macOSNaturalScroll: Bool,
        maxDPI: Int = 4000
    ) -> LogiOptionsMouseSnapshot? {
        var pointerValue: Double = 0.3
        var wheelDirStandard = true
        var smoothScroll = true
        var scrollSpeed: Double = 0.4
        var smartShiftEnabled = true
        var wheelMode: MXWheelPhysicalMode = .ratchet
        var smartShiftSens = 65
        var thumbDirStandard = true
        var thumbSpeed: Double = 0.3
        var thumbSmooth = true
        var gesturePreset = "window_navigation"
        var modeShiftIsWheel = true
        var middleCard = "card_global_presets_middle_button"
        var backCard = "card_global_presets_osx_back"
        var forwardCard = "card_global_presets_osx_forward"
        var thumbCard = "card_global_presets_osx_horizontal_scroll"
        var foundMX = false

        for (key, value) in root where key.hasPrefix("profile-") {
            guard let profile = value as? [String: Any],
                  let assignments = profile["assignments"] as? [[String: Any]] else { continue }
            for item in assignments {
                guard let slotId = item["slotId"] as? String else { continue }
                let lowerSlot = slotId.lowercased()
                guard lowerSlot.contains("mx-master") || lowerSlot.contains("mx_master") || lowerSlot.contains("6b023") || lowerSlot.contains("6b034") else {
                    continue
                }
                foundMX = true
                let card = item["card"] as? [String: Any]
                let cardId = (item["cardId"] as? String) ?? ""

                if lowerSlot.hasSuffix("_mouse_settings"),
                   let ms = card?["mouseSettings"] as? [String: Any],
                   let ps = ms["pointerSpeed"] as? [String: Any],
                   let active = ps["active"] as? [String: Any],
                   let val = active["value"] as? Double {
                    // Logitech settings.db 저장 범위: -1.0 .. +1.0 (0.0 = 50% 기본 1000 DPI, +0.3 = 65% = 1500 DPI)
                    pointerValue = max(-1.0, min(1.0, val))
                } else if lowerSlot.hasSuffix("_mouse_scroll_wheel_settings"),
                          let sw = card?["mouseScrollWheelSettings"] as? [String: Any] {
                    if let dir = sw["dir"] as? String {
                        wheelDirStandard = (dir.uppercased() == "STANDARD")
                    }
                    if let sm = sw["isSmooth"] as? Bool { smoothScroll = sm }
                    if let sp = sw["speed"] as? Double {
                        // Logitech gesture_handler::_set_speed 범위: -1.0 .. +1.0 -> UI 퍼센트 0.0..1.0 ((sp + 1) / 2)
                        let clamped = max(-1.0, min(1.0, sp))
                        scrollSpeed = max(0.05, min(1.0, (clamped + 1.0) * 0.5))
                    }
                    if let ss = sw["smartshift"] as? [String: Any] {
                        if let en = ss["isEnabled"] as? Bool { smartShiftEnabled = en }
                        if let m = ss["mode"] as? String {
                            wheelMode = (m.uppercased() == "FREESPIN") ? .freeSpin : .ratchet
                        }
                        if let sens = ss["sensitivity"] as? Int {
                            smartShiftSens = max(0, min(100, sens))
                        }
                    }
                } else if lowerSlot.hasSuffix("_mouse_thumb_wheel_settings"),
                          let tw = card?["mouseThumbWheelSettings"] as? [String: Any] {
                    if let dir = tw["dir"] as? String {
                        thumbDirStandard = (dir.uppercased() == "STANDARD")
                    }
                    if let sp = tw["speed"] as? Double {
                        let clamped = max(-1.0, min(1.0, sp))
                        thumbSpeed = max(0.05, min(1.0, (clamped + 1.0) * 0.5))
                    }
                    if let sm = tw["isSmooth"] as? Bool { thumbSmooth = sm }
                } else if lowerSlot.hasSuffix("_c195") {
                    if let sel = card?["selectedNestedCard"] as? String {
                        gesturePreset = sel
                    }
                } else if lowerSlot.hasSuffix("_c196") {
                    modeShiftIsWheel = cardId.contains("mode_shift")
                } else if lowerSlot.hasSuffix("_c82") {
                    middleCard = cardId
                } else if lowerSlot.hasSuffix("_c83") {
                    backCard = cardId
                } else if lowerSlot.hasSuffix("_c86") {
                    forwardCard = cardId
                } else if lowerSlot.hasSuffix("_thumb_wheel_adapter") {
                    thumbCard = cardId
                }
            }
        }

        guard foundMX else { return nil }
        // Logitech 공식 지수-거듭제곱 변환: value +0.3 -> 1500 DPI (UI 65%), 0.0 -> 1000 DPI (UI 50%)
        let computedDPI = HIDPP20Codec.logiPointerSpeedToDPI(
            normalizedValue: pointerValue,
            minDPI: 200,
            defaultDPI: 1000,
            maxDPI: maxDPI,
            step: 50
        )
        let pointerUIPercent = max(0.0, min(1.0, (pointerValue + 1.0) * 0.5))
        // Logitech UI 규칙: FREESPIN(1) 모드에서는 SmartShift가 끄기(false) 상태로 표시·동작
        let effectiveSmartShift = (wheelMode == .ratchet) && smartShiftEnabled

        return LogiOptionsMouseSnapshot(
            sourcePath: sourcePath,
            dpi: computedDPI,
            pointerSpeedNormalized: pointerUIPercent,
            macOSPointerScaling: macOSPointerScaling,
            macOSNaturalScroll: macOSNaturalScroll,
            wheelDirectionStandard: wheelDirStandard,
            smoothScrollEnabled: smoothScroll,
            scrollSpeedNormalized: scrollSpeed,
            smartShiftEnabled: effectiveSmartShift,
            wheelPhysicalMode: wheelMode,
            smartShiftSensitivity: smartShiftSens,
            thumbWheelDirectionStandard: thumbDirStandard,
            thumbWheelSpeedNormalized: thumbSpeed,
            thumbWheelSmooth: thumbSmooth,
            gesturePresetName: gesturePreset,
            modeShiftAssignedToWheelMode: modeShiftIsWheel,
            middleCardID: middleCard,
            backCardID: backCard,
            forwardCardID: forwardCard,
            thumbWheelCardID: thumbCard
        )
    }

    @discardableResult
    public func refreshBattery() -> MXBatterySnapshot? {
        var snap: MXBatterySnapshot?
        if let idx = featureIndex(for: .unifiedBattery) {
            let pkt = HIDPP20Codec.encodeGetUnifiedBattery(deviceIndex: currentDeviceIndex(), featureIndex: idx)
            if let resp = sendAndReceive(pkt, expectFeatureIdx: idx, expectFuncID: 1, timeoutSec: 0.2) {
                snap = HIDPP20Codec.decodeUnifiedBattery(report: resp)
            }
        } else if let idx = featureIndex(for: .batteryStatus) {
            let pkt = HIDPP20Codec.encodeGetLegacyBattery(deviceIndex: currentDeviceIndex(), featureIndex: idx)
            if let resp = sendAndReceive(pkt, expectFeatureIdx: idx, expectFuncID: 0, timeoutSec: 0.2) {
                snap = HIDPP20Codec.decodeLegacyBattery(report: resp)
            }
        }
        guard let resolved = snap else { return nil }
        lock.lock()
        lastBattery = resolved
        let cb = onBatteryUpdated
        lock.unlock()
        cb?(resolved)
        return resolved
    }

    @discardableResult
    public func readHardwareDPI() -> Int? {
        guard let idx = featureIndex(for: .adjustableDPI) else { return nil }
        let pkt = HIDPP20Codec.encodeGetSensorDPI(deviceIndex: currentDeviceIndex(), featureIndex: idx)
        guard let resp = sendAndReceive(pkt, expectFeatureIdx: idx, expectFuncID: 2, timeoutSec: 0.2),
              let dpi = HIDPP20Codec.decodeSensorDPI(report: resp) else {
            return nil
        }
        lock.lock()
        lastHardwareDPI = dpi
        lock.unlock()
        return dpi
    }

    @discardableResult
    public func setHardwareDPI(_ dpi: Int) -> Bool {
        guard let idx = featureIndex(for: .adjustableDPI) else { return false }
        let pkt = HIDPP20Codec.encodeSetSensorDPI(deviceIndex: currentDeviceIndex(), featureIndex: idx, dpi: dpi)
        let ok = sendReport(pkt, summary: "Set Hardware DPI = \(dpi)")
        if ok {
            lock.lock()
            lastHardwareDPI = max(200, min(8000, (dpi / 50) * 50))
            lock.unlock()
        }
        return ok
    }

    @discardableResult
    public func setSmartShift(wheelMode: MXWheelPhysicalMode, enabled: Bool, sensitivity: Int, torque: Int = 50) -> Bool {
        // SmartShift 자동 프리 스핀은 물리적으로 래칫 모드에서만 동작한다(프리 스핀 상태에서 켜면 자동 래칫 전환).
        let effectiveMode: MXWheelPhysicalMode = enabled ? .ratchet : wheelMode
        lock.lock()
        lastLocalSmartShiftWriteTime = ProcessInfo.processInfo.systemUptime
        lock.unlock()
        if let enhIdx = featureIndex(for: .smartShiftEnhanced) {
            let pkt = HIDPP20Codec.encodeSetSmartShiftEnhanced(
                deviceIndex: currentDeviceIndex(),
                featureIndex: enhIdx,
                wheelMode: effectiveMode,
                smartShiftEnabled: enabled,
                sensitivity: sensitivity,
                torque: torque
            )
            return sendReport(pkt, summary: "SmartShift+ \(effectiveMode.rawValue) auto=\(enabled) sens=\(sensitivity)")
        }
        if let legIdx = featureIndex(for: .smartShiftLegacy) {
            let pkt = HIDPP20Codec.encodeSetSmartShiftLegacy(
                deviceIndex: currentDeviceIndex(),
                featureIndex: legIdx,
                wheelMode: effectiveMode,
                smartShiftEnabled: enabled,
                sensitivity: sensitivity
            )
            return sendReport(pkt, summary: "SmartShift \(effectiveMode.rawValue) auto=\(enabled) sens=\(sensitivity)")
        }
        return false
    }

    @discardableResult
    public func setHiResWheel(enabled: Bool, invert: Bool, divert: Bool = false) -> Bool {
        guard let idx = featureIndex(for: .hiResWheel) else { return false }
        let pkt = HIDPP20Codec.encodeSetHiResWheelMode(
            deviceIndex: currentDeviceIndex(),
            featureIndex: idx,
            hiRes: enabled,
            invert: invert,
            divert: divert
        )
        return sendReport(pkt, summary: "HiResWheel hires=\(enabled) inv=\(invert)")
    }

    @discardableResult
    public func setThumbWheel(divert: Bool, invert: Bool) -> Bool {
        guard let idx = featureIndex(for: .thumbWheel) else { return false }
        let pkt = HIDPP20Codec.encodeSetThumbWheelReporting(
            deviceIndex: currentDeviceIndex(),
            featureIndex: idx,
            divert: divert,
            invert: invert
        )
        return sendReport(pkt, summary: "ThumbWheel divert=\(divert) inv=\(invert)")
    }

    @discardableResult
    public func setButtonDiversion(cid: MXControlID, divert: Bool, rawXY: Bool = false) -> Bool {
        guard let idx = featureIndex(for: .reprogControlsV4) else { return false }
        let pkt = HIDPP20Codec.encodeSetCIDReporting(
            deviceIndex: currentDeviceIndex(),
            featureIndex: idx,
            cid: cid,
            divert: divert,
            rawXY: rawXY
        )
        return sendReport(pkt, summary: "CID 0x\(String(format: "%04X", cid.rawValue)) divert=\(divert) rawXY=\(rawXY)")
    }

    @discardableResult
    public func switchEasySwitchHost(slot: Int) -> Bool {
        guard let idx = featureIndex(for: .changeHost) else { return false }
        let pkt = HIDPP20Codec.encodeChangeHost(deviceIndex: currentDeviceIndex(), featureIndex: idx, hostIndex: slot - 1)
        return sendReport(pkt, summary: "Easy-Switch Host -> \(slot)")
    }

    // MARK: - Low-Level IOHIDDevice Report Transport

    private func currentDeviceIndex() -> UInt8 {
        lock.lock()
        defer { lock.unlock() }
        return deviceIndex
    }

    private func featureIndex(for id: HIDPPFeatureID) -> UInt8? {
        lock.lock()
        defer { lock.unlock() }
        return featureIndexes[id]
    }

    @discardableResult
    private func sendReport(_ bytes: [UInt8], summary: String) -> Bool {
        lock.lock()
        guard let dev = activeDevice else {
            lock.unlock()
            return false
        }
        lock.unlock()

        let reportID = CFIndex(bytes[0])
        let status = bytes.withUnsafeBufferPointer { buf -> IOReturn in
            guard let ptr = buf.baseAddress else { return kIOReturnBadArgument }
            return IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, reportID, ptr, bytes.count)
        }
        if status == kIOReturnSuccess {
            lock.lock()
            lastWriteError = nil
            lock.unlock()
            recordDiagnostic(direction: "TX", summary: .verbatim(summary), hex: HIDPP20Codec.hexString(Array(bytes.prefix(10))))
            return true
        }
        let failure: BrokerMessage = status == kIOReturnNotPermitted
            ? .key("mxmouse.diag.send_permission")
            : .key("mxmouse.diag.send_error", [.verbatim("\(status)")])
        lock.lock()
        lastWriteError = failure
        lock.unlock()
        recordDiagnostic(direction: "ERR", summary: .prefixed("\(summary) -> ", failure), hex: HIDPP20Codec.hexString(Array(bytes.prefix(8))))
        return false
    }

    private func sendAndReceive(
        _ bytes: [UInt8],
        expectFeatureIdx: UInt8,
        expectFuncID: UInt8,
        timeoutSec: TimeInterval
    ) -> [UInt8]? {
        let sem = DispatchSemaphore(value: 0)
        lock.lock()
        pendingResponse = (expectFeatureIdx, expectFuncID, sem, nil)
        lock.unlock()

        guard sendReport(bytes, summary: "Query fIdx=0x\(String(format: "%02X", expectFeatureIdx)) fn=\(expectFuncID)") else {
            lock.lock()
            pendingResponse = nil
            lock.unlock()
            return nil
        }

        _ = sem.wait(timeout: .now() + timeoutSec)
        lock.lock()
        let out = pendingResponse?.result
        pendingResponse = nil
        lock.unlock()
        return out
    }

    private func recordDiagnostic(direction: String, summary: BrokerMessage, hex: String) {
        lock.lock()
        diagnostics.append(HIDPPDiagnosticEntry(direction: direction, summary: summary, hex: hex))
        if diagnostics.count > 60 {
            diagnostics.removeFirst(diagnostics.count - 60)
        }
        lock.unlock()
    }

    public func estimatedMemoryBytes() -> UInt64 {
        lock.lock()
        let diagBytes = UInt64(diagnostics.count * 160)
        let activeOverhead: UInt64 = activeDevice != nil ? 48 * 1024 : 8 * 1024
        lock.unlock()
        return activeOverhead + diagBytes
    }

    // MARK: - Incoming HID++ 2.0 Input Report Callback

    private static let inputReportCallback: IOHIDReportCallback = { context, _, _, _, _, report, reportLength in
        guard let context, reportLength >= 7 else { return }
        let broker = Unmanaged<LogitechHIDPPBroker>.fromOpaque(context).takeUnretainedValue()
        let bytes = Array(UnsafeBufferPointer(start: report, count: reportLength))
        broker.handleIncomingReport(bytes)
    }

    private func handleIncomingReport(_ bytes: [UInt8]) {
        guard bytes.count >= 7,
              bytes[0] == HIDPP20Codec.shortReportID || bytes[0] == HIDPP20Codec.longReportID else {
            return
        }
        let fIdx = bytes[2]
        let funcOrEvent = (bytes[3] >> 4) & 0x0F
        let swID = bytes[3] & 0x0F

        // 1) 동기 쿼리 응답 매칭
        lock.lock()
        if let pending = pendingResponse,
           pending.featureIdx == fIdx,
           pending.funcID == funcOrEvent,
           swID == HIDPP20Codec.defaultSoftwareID {
            pendingResponse?.result = bytes
            pending.sem.signal()
            lock.unlock()
            return
        }
        let reprogIdx = featureIndexes[.reprogControlsV4]
        let thumbIdx = featureIndexes[.thumbWheel]
        let battIdx = featureIndexes[.unifiedBattery]
        let battLegacyIdx = featureIndexes[.batteryStatus]
        let ssEnhIdx = featureIndexes[.smartShiftEnhanced]
        let ssLegIdx = featureIndexes[.smartShiftLegacy]
        let btnCB = onDivertedButtons
        let xyCB = onRawXYDisplacement
        let thumbCB = onThumbWheelRotate
        let battCB = onBatteryUpdated
        let ssCB = onSmartShiftSynced
        let recentLocalSSWrite = (ProcessInfo.processInfo.systemUptime - lastLocalSmartShiftWriteTime) < 0.45
        lock.unlock()

        // 2) 비동기 하드웨어 이벤트 처리 (swID == 0)
        if let reprogIdx, fIdx == reprogIdx {
            if funcOrEvent == 0 {
                let cids = HIDPP20Codec.decodeDivertedButtons(report: bytes)
                btnCB?(cids)
            } else if funcOrEvent == 1, let delta = HIDPP20Codec.decodeRawXY(report: bytes) {
                xyCB?(delta.dx, delta.dy)
            }
            return
        }
        if (ssEnhIdx != nil && fIdx == ssEnhIdx) || (ssLegIdx != nil && fIdx == ssLegIdx) {
            // Modiv가 직접 보낸 setSmartShift 직후(450ms 이내) 돌아오는 자체 ACK로 UI 슬라이더/토글이 역덮어쓰기되는 루프 차단
            if recentLocalSSWrite {
                return
            }
            let isLegacy = (ssEnhIdx == nil || fIdx == ssLegIdx)
            if let st = HIDPP20Codec.decodeSmartShiftState(report: bytes, isLegacy2110: isLegacy) {
                recordDiagnostic(
                    direction: "SYNC",
                    summary: .key("mxmouse.diag.wheel_synced", [.key(st.wheelMode == .ratchet ? "mxmouse.wheel_mode.ratchet" : "mxmouse.wheel_mode.freeSpin")]),
                    hex: HIDPP20Codec.hexString(Array(bytes.prefix(8)))
                )
                ssCB?(st)
            } else if funcOrEvent == 1 {
                // 타 앱(Logi Options+ 등)이 0x2110/0x2111 setSmartShift를 전송해 빈 ACK(00 00 00)가 돌아온 즉시 5ms 내 실측 재조회
                refreshSmartShiftAsync(afterMilliseconds: 5)
            }
            return
        }
        if let thumbIdx, fIdx == thumbIdx, funcOrEvent == 0,
           let ev = HIDPP20Codec.decodeThumbWheelEvent(report: bytes) {
            thumbCB?(ev.rotation, ev.singleTap)
            return
        }
        if let battIdx, fIdx == battIdx, funcOrEvent == 0,
           let snap = HIDPP20Codec.decodeUnifiedBattery(report: bytes) {
            lock.lock()
            lastBattery = snap
            lock.unlock()
            battCB?(snap)
            return
        }
        if let battLegacyIdx, fIdx == battLegacyIdx, funcOrEvent == 0,
           let snap = HIDPP20Codec.decodeLegacyBattery(report: bytes) {
            lock.lock()
            lastBattery = snap
            lock.unlock()
            battCB?(snap)
        }
    }
}
