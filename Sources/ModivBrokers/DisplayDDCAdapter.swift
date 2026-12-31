import AppKit
import CoreGraphics
import Darwin
import Foundation
import IOKit

/// DDC/CI VCP(Virtual Control Panel) VESA MCCS 표준 제어 코드.
public enum DDCVCPCode: UInt8, Codable, Sendable, CaseIterable {
    case factoryReset = 0x04
    case resetBrightnessContrast = 0x05
    case resetColor = 0x08
    case brightness = 0x10
    case contrast = 0x12
    case colorPreset = 0x14
    case redGain = 0x16
    case greenGain = 0x18
    case blueGain = 0x1A
    case inputSource = 0x60
    case audioSpeakerVolume = 0x62
    case sharpness = 0x87
    case audioMute = 0x8D
    case powerMode = 0xD6

    public var labelKo: String {
        switch self {
        case .factoryReset: return "공장 초기화"
        case .resetBrightnessContrast: return "밝기·명암 초기화"
        case .resetColor: return "색상 초기화"
        case .brightness: return "밝기"
        case .contrast: return "명암"
        case .colorPreset: return "색온도 프리셋"
        case .redGain: return "Red 게인"
        case .greenGain: return "Green 게인"
        case .blueGain: return "Blue 게인"
        case .inputSource: return "입력 소스"
        case .audioSpeakerVolume: return "내장 스피커 음량"
        case .sharpness: return "선명도"
        case .audioMute: return "오디오 음소거"
        case .powerMode: return "전원/대기 모드"
        }
    }

    public var labelEn: String {
        switch self {
        case .factoryReset: return "Factory Reset"
        case .resetBrightnessContrast: return "Reset Brightness & Contrast"
        case .resetColor: return "Reset Color"
        case .brightness: return "Brightness"
        case .contrast: return "Contrast"
        case .colorPreset: return "Color Preset"
        case .redGain: return "Red Gain"
        case .greenGain: return "Green Gain"
        case .blueGain: return "Blue Gain"
        case .inputSource: return "Input Source"
        case .audioSpeakerVolume: return "Speaker Volume"
        case .sharpness: return "Sharpness"
        case .audioMute: return "Audio Mute"
        case .powerMode: return "Power Mode"
        }
    }
}

/// 모니터 VCP 공장/부분 초기화 유형.
public enum DDCFactoryResetKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case brightnessContrast
    case color
    case full

    public var id: String { rawValue }

    public var vcpCode: DDCVCPCode {
        switch self {
        case .brightnessContrast: return .resetBrightnessContrast
        case .color: return .resetColor
        case .full: return .factoryReset
        }
    }

    public var labelKo: String {
        switch self {
        case .brightnessContrast: return "밝기·명암 초기화"
        case .color: return "색상 초기화"
        case .full: return "모니터 공장 초기화"
        }
    }

    public var labelEn: String {
        switch self {
        case .brightnessContrast: return "Reset Brightness & Contrast"
        case .color: return "Reset Color Defaults"
        case .full: return "Monitor Factory Reset"
        }
    }
}

/// VCP 0x14 표준 색온도 프리셋 값.
public enum DDCColorPreset: UInt16, Codable, Sendable, CaseIterable, Identifiable {
    case sRGB = 0x01
    case k5000 = 0x04
    case k6500 = 0x05
    case k7500 = 0x06
    case k9300 = 0x08
    case user1 = 0x0B

    public var id: UInt16 { rawValue }

    public var label: String {
        switch self {
        case .sRGB: return "sRGB"
        case .k5000: return "5000K"
        case .k6500: return "6500K"
        case .k7500: return "7500K"
        case .k9300: return "9300K"
        case .user1: return "User 1"
        }
    }
}

/// 외장 모니터 입력 소스 VCP 0x60 표준 값.
public enum DisplayInputSource: UInt16, Codable, Sendable, CaseIterable, Identifiable {
    case usbC = 0x1B
    case usbCAlt = 0x19
    case displayPort1 = 0x0F
    case displayPort2 = 0x10
    case hdmi1 = 0x11
    case hdmi2 = 0x12

    public var id: UInt16 { rawValue }

    /// Dell/LG 등 일부 모니터가 `0x1919`처럼 상위 바이트에 상태 비트를 동반 반환할 때 하위 바이트로 정규화한다.
    public static func fromVCPValue(_ raw: UInt16) -> DisplayInputSource? {
        if let exact = DisplayInputSource(rawValue: raw) {
            return exact
        }
        return DisplayInputSource(rawValue: raw & 0xFF)
    }

    public var shortLabel: String {
        switch self {
        case .usbC: return "USB-C"
        case .usbCAlt: return "USB-C / TB"
        case .displayPort1: return "DP 1"
        case .displayPort2: return "DP 2"
        case .hdmi1: return "HDMI 1"
        case .hdmi2: return "HDMI 2"
        }
    }

    public var iconSymbol: String {
        switch self {
        case .usbC, .usbCAlt: return "cable.connector"
        case .displayPort1, .displayPort2: return "display"
        case .hdmi1, .hdmi2: return "tv"
        }
    }
}

public enum BrightnessControlMethod: String, Codable, Sendable, Equatable {
    case displayServices
    case ddcHardware
    case softwareGamma
    case softwareUltraLow
    case unsupported
}

public struct DDCReadResult: Sendable, Equatable {
    public let vcp: DDCVCPCode
    public let current: UInt16
    public let maximum: UInt16
    public let isHardware: Bool

    public var percentage: Int {
        guard maximum > 0 else { return 0 }
        return min(100, max(0, Int((Double(current) / Double(maximum) * 100.0).rounded())))
    }

    public init(vcp: DDCVCPCode, current: UInt16, maximum: UInt16, isHardware: Bool) {
        self.vcp = vcp
        self.current = current
        self.maximum = maximum
        self.isHardware = isHardware
    }
}

public struct DDCRawReadResult: Sendable, Equatable {
    public let code: UInt8
    public let current: UInt16
    public let maximum: UInt16
    public let isHardware: Bool

    public var percentage: Int {
        guard maximum > 0 else { return 0 }
        return min(100, max(0, Int((Double(current) / Double(maximum) * 100.0).rounded())))
    }

    public init(code: UInt8, current: UInt16, maximum: UInt16, isHardware: Bool) {
        self.code = code
        self.current = current
        self.maximum = maximum
        self.isHardware = isHardware
    }
}

/// 특정 모니터에서 실측 조회한 전체 VCP 하드웨어 스냅샷.
public struct DDCHardwareSnapshot: Sendable, Equatable {
    public let displayID: CGDirectDisplayID
    public let syncedAt: Date
    public let brightnessCurrent: UInt16?
    public let brightnessMax: UInt16
    public let contrastCurrent: UInt16?
    public let contrastMax: UInt16
    public let volumeCurrent: UInt16?
    public let volumeMax: UInt16
    public let audioMuteSupported: Bool
    public let isAudioMuted: Bool
    public let activeInput: DisplayInputSource?
    public let activeInputRaw: UInt16?
    public let colorPresetRaw: UInt16?
    public let redGain: Int?
    public let greenGain: Int?
    public let blueGain: Int?
    public let rgbGainMax: UInt16
    public let sharpnessCurrent: UInt16?
    public let sharpnessMax: UInt16

    public var brightnessPercent: Int? {
        guard let cur = brightnessCurrent, brightnessMax > 0 else { return nil }
        return min(100, max(0, Int((Double(cur) / Double(brightnessMax) * 100.0).rounded())))
    }

    public var contrastPercent: Int? {
        guard let cur = contrastCurrent, contrastMax > 0 else { return nil }
        return min(100, max(0, Int((Double(cur) / Double(contrastMax) * 100.0).rounded())))
    }

    public var volumePercent: Int? {
        guard let cur = volumeCurrent, volumeMax > 0 else { return nil }
        return min(100, max(0, Int((Double(cur) / Double(volumeMax) * 100.0).rounded())))
    }

    public var supportsRGBGain: Bool {
        redGain != nil || greenGain != nil || blueGain != nil
    }

    public var supportsSharpness: Bool {
        sharpnessCurrent != nil && sharpnessMax > 0
    }

    public init(
        displayID: CGDirectDisplayID,
        syncedAt: Date = Date(),
        brightnessCurrent: UInt16? = nil,
        brightnessMax: UInt16 = 100,
        contrastCurrent: UInt16? = nil,
        contrastMax: UInt16 = 100,
        volumeCurrent: UInt16? = nil,
        volumeMax: UInt16 = 100,
        audioMuteSupported: Bool = false,
        isAudioMuted: Bool = false,
        activeInput: DisplayInputSource? = nil,
        activeInputRaw: UInt16? = nil,
        colorPresetRaw: UInt16? = nil,
        redGain: Int? = nil,
        greenGain: Int? = nil,
        blueGain: Int? = nil,
        rgbGainMax: UInt16 = 100,
        sharpnessCurrent: UInt16? = nil,
        sharpnessMax: UInt16 = 100
    ) {
        self.displayID = displayID
        self.syncedAt = syncedAt
        self.brightnessCurrent = brightnessCurrent
        self.brightnessMax = brightnessMax
        self.contrastCurrent = contrastCurrent
        self.contrastMax = contrastMax
        self.volumeCurrent = volumeCurrent
        self.volumeMax = volumeMax
        self.audioMuteSupported = audioMuteSupported
        self.isAudioMuted = isAudioMuted
        self.activeInput = activeInput
        self.activeInputRaw = activeInputRaw
        self.colorPresetRaw = colorPresetRaw
        self.redGain = redGain
        self.greenGain = greenGain
        self.blueGain = blueGain
        self.rgbGainMax = rgbGainMax
        self.sharpnessCurrent = sharpnessCurrent
        self.sharpnessMax = sharpnessMax
    }
}

public struct BrightnessWriteResult: Sendable, Equatable {
    public let ok: Bool
    public let method: BrightnessControlMethod
    public let appliedLevel: Float
    public let ultraLowActive: Bool

    public init(ok: Bool, method: BrightnessControlMethod, appliedLevel: Float, ultraLowActive: Bool) {
        self.ok = ok
        self.method = method
        self.appliedLevel = appliedLevel
        self.ultraLowActive = ultraLowActive
    }
}

/// PrivateAPIGuards(IOAVService) 기반 Apple Silicon DDC/CI(VESA MCCS 전 VCP) 어댑터
/// 및 CGSetDisplayTransferByFormula 소프트웨어 초저휘도 디밍 안전 폴백.
public final class DisplayDDCAdapter: @unchecked Sendable {
    public static let shared = DisplayDDCAdapter()

    public static let ddcChipAddress: UInt32 = 0x37
    public static let ddcDataAddress: UInt32 = 0x51

    private let guards: PrivateAPIGuards
    private let lock = NSLock()
    private let ddcQueue = DispatchQueue(label: "app.ezbuilder.modiv.ddc", qos: .userInitiated)
    private var avServicesByDisplay: [CGDirectDisplayID: AnyObject] = [:]
    private var busKeysByDisplay: [CGDirectDisplayID: String] = [:]
    private var softwareBrightness: [CGDirectDisplayID: Float] = [:]
    private var cachedContrast: [CGDirectDisplayID: Int] = [:]
    private var cachedVolume: [CGDirectDisplayID: Int] = [:]
    private var cachedInput: [CGDirectDisplayID: DisplayInputSource] = [:]
    private var cachedMute: [CGDirectDisplayID: Bool] = [:]
    private var cachedRGB: [CGDirectDisplayID: (r: Int, g: Int, b: Int)] = [:]
    private var cachedSharpness: [CGDirectDisplayID: Int] = [:]
    private var cachedColorPreset: [CGDirectDisplayID: UInt16] = [:]
    private var hardwareSnapshots: [CGDirectDisplayID: DDCHardwareSnapshot] = [:]
    private var ultraLowDisplays: Set<CGDirectDisplayID> = []
    private var unresponsiveDisplays: Set<CGDirectDisplayID> = []

    public init(guards: PrivateAPIGuards = .shared) {
        self.guards = guards
    }

    // MARK: - DDC/CI I2C Packet Codec (Pure & Deterministic)

    /// DDC/CI 임의 VCP Set 명령 패킷 생성 (`[0x84, 0x03, code, hi, lo, checksum]`).
    public static func buildRawWritePacket(vcpCode: UInt8, value: UInt16) -> Data {
        let hi = UInt8((value >> 8) & 0xFF)
        let lo = UInt8(value & 0xFF)
        let body: [UInt8] = [0x84, 0x03, vcpCode, hi, lo]
        let checksum = computeChecksum(seed: 0x6E ^ 0x51, bytes: body)
        return Data(body + [checksum])
    }

    /// DDC/CI VCP Set 명령 패킷 생성.
    public static func buildWritePacket(vcp: DDCVCPCode, value: UInt16) -> Data {
        buildRawWritePacket(vcpCode: vcp.rawValue, value: value)
    }

    /// DDC/CI 임의 VCP Get 요청 패킷 생성 (`[0x82, 0x01, code, checksum]`).
    public static func buildRawReadRequestPacket(vcpCode: UInt8) -> Data {
        let body: [UInt8] = [0x82, 0x01, vcpCode]
        let checksum = computeChecksum(seed: 0x6E ^ 0x51, bytes: body)
        return Data(body + [checksum])
    }

    /// DDC/CI VCP Get 요청 패킷 생성.
    public static func buildReadRequestPacket(vcp: DDCVCPCode) -> Data {
        buildRawReadRequestPacket(vcpCode: vcp.rawValue)
    }

    /// DDC/CI VCP Get 응답(11바이트) 파싱 및 결과코드(0x00=지원)/XOR 체크섬 검증.
    public static func parseRawReadReply(_ data: Data, expectedCode: UInt8) -> DDCRawReadResult? {
        guard data.count >= 11 else { return nil }
        let bytes = [UInt8](data.prefix(11))
        // Byte 0: 0x6E (source), Byte 1: 0x88 (len=8), Byte 2: 0x02 (VCP reply), Byte 3: 0x00 (no error), Byte 4: VCP code
        guard bytes[2] == 0x02, bytes[3] == 0x00, bytes[4] == expectedCode else {
            return nil
        }
        let expectedChecksum = computeChecksum(seed: 0x50, bytes: Array(bytes[0..<10]))
        guard bytes[10] == expectedChecksum else { return nil }

        let maxVal = (UInt16(bytes[6]) << 8) | UInt16(bytes[7])
        let curVal = (UInt16(bytes[8]) << 8) | UInt16(bytes[9])
        return DDCRawReadResult(
            code: expectedCode,
            current: curVal,
            maximum: maxVal == 0 ? 100 : maxVal,
            isHardware: true
        )
    }

    public static func parseReadReply(_ data: Data, expectedVCP: DDCVCPCode) -> DDCReadResult? {
        guard let raw = parseRawReadReply(data, expectedCode: expectedVCP.rawValue) else { return nil }
        return DDCReadResult(vcp: expectedVCP, current: raw.current, maximum: raw.maximum, isHardware: true)
    }

    public static func computeChecksum(seed: UInt8, bytes: [UInt8]) -> UInt8 {
        bytes.reduce(seed) { $0 ^ $1 }
    }

    /// IORegistry 경로 문자열에서 Apple Silicon 디스플레이 버스 식별자(`dispext0`, `dispext2`, `disp0` 등)를 추출한다.
    public static func extractDisplayBusKey(fromRegistryPath path: String) -> String? {
        let lower = path.lowercased()
        let patterns = [
            "dispext(\\d+)",
            "dcpext(\\d+)",
            "disp(\\d+)(?=@|:|/)",
            "dcp(\\d+)(?=@|:|/)"
        ]
        for (idx, pattern) in patterns.enumerated() {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
               match.numberOfRanges > 1,
               let range = Range(match.range(at: 1), in: lower) {
                let num = String(lower[range])
                return idx < 2 ? "ext\(num)" : "int\(num)"
            }
        }
        return nil
    }

    // MARK: - Apple Silicon Exact Bus-Matched IOAVService Binding

    private struct FramebufferDescriptor {
        let busKey: String
        let productName: String?
        let vendorID: UInt32?
        let productID: UInt32?
        let serialNumber: UInt32?
    }

    private struct AVProxyCandidate {
        let busKey: String?
        let location: String?
        let productName: String?
        let vendorID: UInt32?
        let productID: UInt32?
        let serialNumber: UInt32?
        let avService: AnyObject
    }

    private static func registryPath(for entry: io_registry_entry_t) -> String {
        var pathBuf = [CChar](repeating: 0, count: 1024)
        guard IORegistryEntryGetPath(entry, kIOServicePlane, &pathBuf) == KERN_SUCCESS else { return "" }
        return String(cString: pathBuf)
    }

    private static func extractProductAttributes(from entry: io_registry_entry_t) -> (name: String?, vendor: UInt32?, product: UInt32?, serial: UInt32?) {
        if let attrs = IORegistryEntryCreateCFProperty(entry, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
           let prod = attrs["ProductAttributes"] as? [String: Any] {
            return (
                prod["ProductName"] as? String,
                (prod["LegacyManufacturerID"] as? NSNumber)?.uint32Value,
                (prod["ProductID"] as? NSNumber)?.uint32Value,
                (prod["SerialNumber"] as? NSNumber)?.uint32Value
            )
        }
        return (nil, nil, nil, nil)
    }

    private func discoverFramebufferDescriptors() -> [FramebufferDescriptor] {
        var result: [FramebufferDescriptor] = []
        for className in ["IOMobileFramebufferShim", "AppleCLCD2"] {
            var it: io_iterator_t = 0
            guard let matching = IOServiceMatching(className),
                  IOServiceGetMatchingServices(kIOMainPortDefault, matching, &it) == KERN_SUCCESS else {
                continue
            }
            defer { IOObjectRelease(it) }
            var service = IOIteratorNext(it)
            while service != 0 {
                let path = Self.registryPath(for: service)
                let attrs = Self.extractProductAttributes(from: service)
                if let busKey = Self.extractDisplayBusKey(fromRegistryPath: path),
                   attrs.name != nil || attrs.vendor != nil || attrs.product != nil {
                    result.append(
                        FramebufferDescriptor(
                            busKey: busKey,
                            productName: attrs.name,
                            vendorID: attrs.vendor,
                            productID: attrs.product,
                            serialNumber: attrs.serial
                        )
                    )
                }
                IOObjectRelease(service)
                service = IOIteratorNext(it)
            }
        }
        return result
    }

    public func refreshAVServices() {
        guard guards.isIOAVServiceAvailable else {
            lock.lock()
            avServicesByDisplay.removeAll()
            busKeysByDisplay.removeAll()
            lock.unlock()
            return
        }

        var externalIDs: [CGDirectDisplayID] = []
        var count: UInt32 = 0
        if CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 {
            var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
            if CGGetActiveDisplayList(count, &ids, &count) == .success {
                externalIDs = ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }
            }
        }

        guard !externalIDs.isEmpty else {
            lock.lock()
            avServicesByDisplay.removeAll()
            busKeysByDisplay.removeAll()
            lock.unlock()
            return
        }

        let screenNames: [CGDirectDisplayID: String] = {
            var map: [CGDirectDisplayID: String] = [:]
            for screen in NSScreen.screens {
                if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                    map[CGDirectDisplayID(num.uint32Value)] = screen.localizedName
                }
            }
            return map
        }()

        let fbByBusKey: [String: FramebufferDescriptor] = Dictionary(
            discoverFramebufferDescriptors().map { ($0.busKey, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var candidates: [AVProxyCandidate] = []
        var iterator: io_iterator_t = 0
        if let matching = IOServiceMatching("DCPAVServiceProxy"),
           IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS {
            defer { IOObjectRelease(iterator) }
            var service = IOIteratorNext(iterator)
            while service != 0 {
                let location = IORegistryEntryCreateCFProperty(service, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
                // 내장 패널 전용 프록시는 외장 모니터 매핑에서 제외
                let isEmbedded = location?.caseInsensitiveCompare("Embedded") == .orderedSame
                if !isEmbedded, let av = guards.createAVService(for: service) {
                    let path = Self.registryPath(for: service)
                    let busKey = Self.extractDisplayBusKey(fromRegistryPath: path)
                    let fb = busKey.flatMap { fbByBusKey[$0] }
                    candidates.append(
                        AVProxyCandidate(
                            busKey: busKey,
                            location: location,
                            productName: fb?.productName,
                            vendorID: fb?.vendorID,
                            productID: fb?.productID,
                            serialNumber: fb?.serialNumber,
                            avService: av
                        )
                    )
                }
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
        }

        if candidates.isEmpty, let def = guards.createDefaultAVService() {
            candidates.append(
                AVProxyCandidate(
                    busKey: nil,
                    location: "Default",
                    productName: nil,
                    vendorID: nil,
                    productID: nil,
                    serialNumber: nil,
                    avService: def
                )
            )
        }

        var mapped: [CGDirectDisplayID: AnyObject] = [:]
        var mappedBus: [CGDirectDisplayID: String] = [:]
        var usedCandidateIndices = Set<Int>()

        // Pass 1: Vendor + ProductID + Serial 정확 일치 (동일 모델 듀얼 모니터 완벽 구분)
        for dispID in externalIDs {
            let v = CGDisplayVendorNumber(dispID)
            let m = CGDisplayModelNumber(dispID)
            let sn = CGDisplaySerialNumber(dispID)
            if let idx = candidates.indices.first(where: { i in
                !usedCandidateIndices.contains(i)
                    && candidates[i].vendorID == v
                    && candidates[i].productID == m
                    && (sn == 0 || candidates[i].serialNumber == sn)
            }) {
                mapped[dispID] = candidates[idx].avService
                if let bk = candidates[idx].busKey { mappedBus[dispID] = bk }
                usedCandidateIndices.insert(idx)
            }
        }

        // Pass 2: Vendor + ProductID 또는 ProductName 일치
        for dispID in externalIDs where mapped[dispID] == nil {
            let v = CGDisplayVendorNumber(dispID)
            let m = CGDisplayModelNumber(dispID)
            let screenName = screenNames[dispID]
            if let idx = candidates.indices.first(where: { i in
                guard !usedCandidateIndices.contains(i) else { return false }
                if candidates[i].vendorID == v && candidates[i].productID == m { return true }
                if let pName = candidates[i].productName, let sName = screenName,
                   pName.caseInsensitiveCompare(sName) == .orderedSame {
                    return true
                }
                return false
            }) {
                mapped[dispID] = candidates[idx].avService
                if let bk = candidates[idx].busKey { mappedBus[dispID] = bk }
                usedCandidateIndices.insert(idx)
            }
        }

        // Pass 3: IORegistry 속성이 누락된 어댑터/독 잔여 매핑 폴백
        for dispID in externalIDs where mapped[dispID] == nil {
            if let idx = candidates.indices.first(where: { !usedCandidateIndices.contains($0) }) {
                mapped[dispID] = candidates[idx].avService
                if let bk = candidates[idx].busKey { mappedBus[dispID] = bk }
                usedCandidateIndices.insert(idx)
            }
        }

        lock.lock()
        avServicesByDisplay = mapped
        busKeysByDisplay = mappedBus
        lock.unlock()
    }

    public func matchedBusKey(for displayID: CGDirectDisplayID) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return busKeysByDisplay[displayID]
    }

    public func supportsHardwareDDC(for displayID: CGDirectDisplayID) -> Bool {
        guard CGDisplayIsBuiltin(displayID) == 0 else { return false }
        return avService(for: displayID) != nil
    }

    private func avService(for displayID: CGDirectDisplayID) -> AnyObject? {
        lock.lock()
        let existing = avServicesByDisplay[displayID]
        lock.unlock()
        if let existing { return existing }
        guard guards.isIOAVServiceAvailable, CGDisplayIsBuiltin(displayID) == 0 else { return nil }
        refreshAVServices()
        lock.lock()
        defer { lock.unlock() }
        return avServicesByDisplay[displayID]
    }

    // MARK: - Low-Level VCP Read / Write (VESA MCCS 40ms Timing + Retry)

    public func readRawVCP(code: UInt8, for displayID: CGDirectDisplayID, maxAttempts: Int = 3) -> DDCRawReadResult? {
        guard let service = avService(for: displayID) else { return nil }
        let req = Self.buildRawReadRequestPacket(vcpCode: code)
        let attempts = max(1, min(5, maxAttempts))
        return ddcQueue.sync {
            var bus = makeBusSession(service)
            let result = Self.query(&bus, code: code, packet: req, attempts: attempts)
            noteBusState(bus, for: displayID)
            return result
        }
    }

    /// 마지막 통신에서 모니터의 DDC 버스가 응답하지 않았는지 여부.
    public func isBusUnresponsive(for displayID: CGDirectDisplayID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return unresponsiveDisplays.contains(displayID)
    }

    private func noteBusState(_ bus: DDCBusSession, for displayID: CGDirectDisplayID) {
        lock.lock()
        defer { lock.unlock() }
        if bus.isUnresponsive {
            unresponsiveDisplays.insert(displayID)
        } else {
            unresponsiveDisplays.remove(displayID)
        }
    }

    private func makeBusSession(_ service: AnyObject) -> DDCBusSession {
        let guards = self.guards
        return DDCBusSession(
            write: {
                guards.writeDDC(
                    service: service,
                    chipAddress: Self.ddcChipAddress,
                    dataAddress: Self.ddcDataAddress,
                    payload: $0
                )
            },
            read: {
                guards.readDDC(
                    service: service,
                    chipAddress: Self.ddcChipAddress,
                    dataAddress: Self.ddcDataAddress,
                    length: $0
                )
            }
        )
    }

    private static func query(
        _ bus: inout DDCBusSession,
        code: UInt8,
        packet: Data,
        attempts: Int
    ) -> DDCRawReadResult? {
        bus.query(
            packet,
            attempts: attempts,
            // 모니터가 명시적으로 '지원 안 함'(result == 0x01)으로 응답한 경우
            isUnsupported: { $0.count >= 5 && $0[2] == 0x02 && $0[3] == 0x01 && $0[4] == code },
            parse: { parseRawReadReply($0, expectedCode: code) }
        )
    }

    public func readVCP(_ vcp: DDCVCPCode, for displayID: CGDirectDisplayID) -> DDCReadResult? {
        guard let raw = readRawVCP(code: vcp.rawValue, for: displayID) else { return nil }
        return DDCReadResult(vcp: vcp, current: raw.current, maximum: raw.maximum, isHardware: true)
    }

    @discardableResult
    public func writeRawVCP(code: UInt8, value: UInt16, for displayID: CGDirectDisplayID) -> Bool {
        guard let service = avService(for: displayID) else { return false }
        let packet = Self.buildRawWritePacket(vcpCode: code, value: value)
        return ddcQueue.sync {
            var bus = makeBusSession(service)
            let ok = bus.send(packet, attempts: 3)
            noteBusState(bus, for: displayID)
            return ok
        }
    }

    @discardableResult
    public func writeVCP(_ vcp: DDCVCPCode, value: UInt16, for displayID: CGDirectDisplayID) -> Bool {
        writeRawVCP(code: vcp.rawValue, value: value, for: displayID)
    }

    // MARK: - Real Hardware DDC Probe (Synchronizes True Monitor State)

    public func hardwareSnapshot(for displayID: CGDirectDisplayID) -> DDCHardwareSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return hardwareSnapshots[displayID]
    }

    /// 지정 외장 모니터의 실제 하드웨어 VCP 값을 모두 읽어 캐시와 동기화한다.
    @discardableResult
    public func probeHardwareState(for displayID: CGDirectDisplayID, includeFineTuning: Bool = true) -> DDCHardwareSnapshot? {
        guard CGDisplayIsBuiltin(displayID) == 0, let service = avService(for: displayID) else {
            return nil
        }

        let snapshot: DDCHardwareSnapshot? = ddcQueue.sync {
            var bus = makeBusSession(service)
            defer { noteBusState(bus, for: displayID) }

            func query(_ vcp: DDCVCPCode, retries: Int = 2) -> DDCRawReadResult? {
                let pkt = Self.buildReadRequestPacket(vcp: vcp)
                let res = Self.query(&bus, code: vcp.rawValue, packet: pkt, attempts: retries)
                // 일부 USB-C 포터블 모니터 I2C 컨트롤러의 연속 명령 응답 충돌 방지 간격
                if !bus.isUnresponsive { usleep(15_000) }
                return res
            }

            let bri = query(.brightness, retries: 3)
            let con = query(.contrast, retries: 2)
            let vol = query(.audioSpeakerVolume, retries: 2)
            let mute = query(.audioMute, retries: 1)
            let inp = query(.inputSource, retries: 2)

            var preset: DDCRawReadResult?
            var rGain: DDCRawReadResult?
            var gGain: DDCRawReadResult?
            var bGain: DDCRawReadResult?
            var sharp: DDCRawReadResult?

            if includeFineTuning {
                preset = query(.colorPreset, retries: 1)
                rGain = query(.redGain, retries: 1)
                gGain = query(.greenGain, retries: 1)
                bGain = query(.blueGain, retries: 1)
                sharp = query(.sharpness, retries: 1)
            }

            // 응답이 끊긴 채 모은 빈 값으로 이전에 읽은 실제 상태를 덮지 않는다.
            guard !bus.isUnresponsive else { return nil }

            let rgbMax = rGain?.maximum ?? gGain?.maximum ?? bGain?.maximum ?? 100
            let toPct: (DDCRawReadResult?) -> Int? = { res in
                guard let res, res.maximum > 0 else { return nil }
                return min(100, max(0, Int((Double(res.current) / Double(res.maximum) * 100.0).rounded())))
            }

            return DDCHardwareSnapshot(
                displayID: displayID,
                syncedAt: Date(),
                brightnessCurrent: bri?.current,
                brightnessMax: bri?.maximum ?? 100,
                contrastCurrent: con?.current,
                contrastMax: con?.maximum ?? 100,
                volumeCurrent: vol?.current,
                volumeMax: vol?.maximum ?? 100,
                audioMuteSupported: mute != nil,
                isAudioMuted: (mute?.current ?? 2) == 1,
                activeInput: inp.flatMap { DisplayInputSource.fromVCPValue($0.current) },
                activeInputRaw: inp?.current,
                colorPresetRaw: preset?.current,
                redGain: toPct(rGain),
                greenGain: toPct(gGain),
                blueGain: toPct(bGain),
                rgbGainMax: rgbMax,
                sharpnessCurrent: sharp?.current,
                sharpnessMax: sharp?.maximum ?? 100
            )
        }

        guard let snapshot else { return nil }
        applySnapshotToCache(snapshot)
        return snapshot
    }

    public func probeHardwareStateAsync(
        for displayID: CGDirectDisplayID,
        includeFineTuning: Bool = true,
        completion: (@Sendable (DDCHardwareSnapshot?) -> Void)? = nil
    ) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let snap = self?.probeHardwareState(for: displayID, includeFineTuning: includeFineTuning)
            completion?(snap)
        }
    }

    public func probeAllExternalDisplaysAsync(
        includeFineTuning: Bool = false,
        completion: (@Sendable ([CGDirectDisplayID: DDCHardwareSnapshot]) -> Void)? = nil
    ) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else {
                completion?([:])
                return
            }
            self.refreshAVServices()
            var count: UInt32 = 0
            var results: [CGDirectDisplayID: DDCHardwareSnapshot] = [:]
            if CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 {
                var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
                if CGGetActiveDisplayList(count, &ids, &count) == .success {
                    for id in ids.prefix(Int(count)) where CGDisplayIsBuiltin(id) == 0 {
                        if let snap = self.probeHardwareState(for: id, includeFineTuning: includeFineTuning) {
                            results[id] = snap
                        }
                    }
                }
            }
            completion?(results)
        }
    }

    private func applySnapshotToCache(_ snap: DDCHardwareSnapshot) {
        lock.lock()
        defer { lock.unlock() }
        hardwareSnapshots[snap.displayID] = snap
        if let pct = snap.brightnessPercent, !ultraLowDisplays.contains(snap.displayID) {
            softwareBrightness[snap.displayID] = Float(pct) / 100.0
        }
        if let con = snap.contrastPercent {
            cachedContrast[snap.displayID] = con
        }
        if let vol = snap.volumePercent {
            cachedVolume[snap.displayID] = vol
        }
        if snap.audioMuteSupported {
            cachedMute[snap.displayID] = snap.isAudioMuted
        }
        if let src = snap.activeInput {
            cachedInput[snap.displayID] = src
        }
        if let r = snap.redGain, let g = snap.greenGain, let b = snap.blueGain {
            cachedRGB[snap.displayID] = (r, g, b)
        }
        if let sharp = snap.sharpnessCurrent {
            cachedSharpness[snap.displayID] = Int(sharp)
        }
        if let preset = snap.colorPresetRaw {
            cachedColorPreset[snap.displayID] = preset
        }
    }

    // MARK: - High-Level Controls + Ultra-Low Software Dimming Fallback

    public func brightness(for displayID: CGDirectDisplayID) -> Float {
        lock.lock()
        let isUltraLow = ultraLowDisplays.contains(displayID)
        let sw = softwareBrightness[displayID]
        let snapPct = hardwareSnapshots[displayID]?.brightnessPercent
        lock.unlock()

        if isUltraLow, let sw {
            return sw
        }
        if CGDisplayIsBuiltin(displayID) != 0, let hw = guards.getDisplayBrightness(displayID: displayID) {
            return hw
        }
        if let sw {
            return sw
        }
        if let snapPct {
            return Float(snapPct) / 100.0
        }
        return 1.0
    }

    private func isActiveDisplay(_ displayID: CGDirectDisplayID) -> Bool {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return false }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return false }
        return ids.prefix(Int(count)).contains(displayID)
    }

    @discardableResult
    public func setBrightness(
        _ level: Float,
        for displayID: CGDirectDisplayID,
        allowUltraLow: Bool = true
    ) -> BrightnessWriteResult {
        let floorVal: Float = allowUltraLow ? 0.05 : 0.0
        let clamped = min(1.0, max(floorVal, level))
        guard isActiveDisplay(displayID) else {
            return BrightnessWriteResult(ok: false, method: .unsupported, appliedLevel: clamped, ultraLowActive: false)
        }
        let isBuiltIn = CGDisplayIsBuiltin(displayID) != 0

        if isBuiltIn {
            if allowUltraLow && clamped < 0.12 {
                _ = guards.setDisplayBrightness(displayID: displayID, value: 0.05)
                let gammaScale = max(0.18, clamped / 0.12)
                if applySoftwareGamma(gammaScale, for: displayID) {
                    lock.lock()
                    softwareBrightness[displayID] = clamped
                    ultraLowDisplays.insert(displayID)
                    lock.unlock()
                    return BrightnessWriteResult(ok: true, method: .softwareUltraLow, appliedLevel: clamped, ultraLowActive: true)
                }
            }
            if resetSoftwareGammaIfNeeded(for: displayID) {
                lock.lock()
                ultraLowDisplays.remove(displayID)
                lock.unlock()
            }
            if guards.setDisplayBrightness(displayID: displayID, value: clamped) {
                lock.lock()
                softwareBrightness[displayID] = clamped
                lock.unlock()
                return BrightnessWriteResult(ok: true, method: .displayServices, appliedLevel: clamped, ultraLowActive: false)
            }
        } else {
            lock.lock()
            let hwMax = Double(hardwareSnapshots[displayID]?.brightnessMax ?? 100)
            lock.unlock()
            let rawVal = UInt16((Double(clamped) * hwMax).rounded())

            if allowUltraLow && clamped < 0.12 {
                _ = writeVCP(.brightness, value: 0, for: displayID)
                let gammaScale = max(0.18, clamped / 0.12)
                if applySoftwareGamma(gammaScale, for: displayID) {
                    lock.lock()
                    softwareBrightness[displayID] = clamped
                    ultraLowDisplays.insert(displayID)
                    lock.unlock()
                    return BrightnessWriteResult(ok: true, method: .softwareUltraLow, appliedLevel: clamped, ultraLowActive: true)
                }
            } else {
                _ = resetSoftwareGammaIfNeeded(for: displayID)
                if writeVCP(.brightness, value: rawVal, for: displayID) {
                    lock.lock()
                    softwareBrightness[displayID] = clamped
                    ultraLowDisplays.remove(displayID)
                    lock.unlock()
                    return BrightnessWriteResult(ok: true, method: .ddcHardware, appliedLevel: clamped, ultraLowActive: false)
                }
            }
        }

        if applySoftwareGamma(clamped, for: displayID) {
            lock.lock()
            softwareBrightness[displayID] = clamped
            if clamped < 0.12 {
                ultraLowDisplays.insert(displayID)
            } else {
                ultraLowDisplays.remove(displayID)
            }
            lock.unlock()
            return BrightnessWriteResult(
                ok: true,
                method: clamped < 0.12 ? .softwareUltraLow : .softwareGamma,
                appliedLevel: clamped,
                ultraLowActive: clamped < 0.12
            )
        }

        return BrightnessWriteResult(ok: false, method: .unsupported, appliedLevel: clamped, ultraLowActive: false)
    }

    public func contrast(for displayID: CGDirectDisplayID) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return cachedContrast[displayID] ?? hardwareSnapshots[displayID]?.contrastPercent ?? 75
    }

    @discardableResult
    public func setContrast(_ percent: Int, for displayID: CGDirectDisplayID) -> (ok: Bool, isHardware: Bool) {
        let clamped = min(100, max(0, percent))
        lock.lock()
        cachedContrast[displayID] = clamped
        let hwMax = Double(hardwareSnapshots[displayID]?.contrastMax ?? 100)
        lock.unlock()
        let rawVal = UInt16((Double(clamped) / 100.0 * hwMax).rounded())
        if writeVCP(.contrast, value: rawVal, for: displayID) {
            return (true, true)
        }
        return (false, false)
    }

    public func speakerVolume(for displayID: CGDirectDisplayID) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return cachedVolume[displayID] ?? hardwareSnapshots[displayID]?.volumePercent ?? 50
    }

    @discardableResult
    public func setSpeakerVolume(_ percent: Int, for displayID: CGDirectDisplayID) -> (ok: Bool, isHardware: Bool) {
        let clamped = min(100, max(0, percent))
        lock.lock()
        cachedVolume[displayID] = clamped
        let hwMax = Double(hardwareSnapshots[displayID]?.volumeMax ?? 100)
        lock.unlock()
        let rawVal = UInt16((Double(clamped) / 100.0 * hwMax).rounded())
        if writeVCP(.audioSpeakerVolume, value: rawVal, for: displayID) {
            return (true, true)
        }
        return (false, false)
    }

    public func isAudioMuted(for displayID: CGDirectDisplayID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cachedMute[displayID] ?? hardwareSnapshots[displayID]?.isAudioMuted ?? false
    }

    @discardableResult
    public func setAudioMute(_ muted: Bool, for displayID: CGDirectDisplayID) -> (ok: Bool, isHardware: Bool) {
        lock.lock()
        cachedMute[displayID] = muted
        lock.unlock()
        // VESA MCCS VCP 0x8D: 0x01 = Mute, 0x02 = Unmute
        let ok = writeVCP(.audioMute, value: muted ? 0x01 : 0x02, for: displayID)
        return (ok, ok)
    }

    public func activeInputSource(for displayID: CGDirectDisplayID) -> DisplayInputSource? {
        lock.lock()
        defer { lock.unlock() }
        return cachedInput[displayID] ?? hardwareSnapshots[displayID]?.activeInput
    }

    @discardableResult
    public func switchInputSource(_ source: DisplayInputSource, for displayID: CGDirectDisplayID) -> (ok: Bool, isHardware: Bool) {
        lock.lock()
        cachedInput[displayID] = source
        lock.unlock()
        if writeVCP(.inputSource, value: source.rawValue, for: displayID) {
            return (true, true)
        }
        return (false, false)
    }

    // MARK: - DDC Pro Controls (RGB Gain, Sharpness, Color Preset, Standby, Factory Reset)

    public func rgbGain(for displayID: CGDirectDisplayID) -> (r: Int, g: Int, b: Int) {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cachedRGB[displayID] { return cached }
        if let snap = hardwareSnapshots[displayID] {
            return (snap.redGain ?? 100, snap.greenGain ?? 100, snap.blueGain ?? 100)
        }
        return (100, 100, 100)
    }

    @discardableResult
    public func setRGBGain(r: Int, g: Int, b: Int, for displayID: CGDirectDisplayID) -> Bool {
        let cr = min(100, max(0, r))
        let cg = min(100, max(0, g))
        let cb = min(100, max(0, b))
        lock.lock()
        let prev = cachedRGB[displayID]
        let hwMax = Double(hardwareSnapshots[displayID]?.rgbGainMax ?? 100)
        cachedRGB[displayID] = (cr, cg, cb)
        lock.unlock()

        var anyOK = false
        if prev?.r != cr {
            anyOK = writeVCP(.redGain, value: UInt16((Double(cr) / 100.0 * hwMax).rounded()), for: displayID) || anyOK
        }
        if prev?.g != cg {
            anyOK = writeVCP(.greenGain, value: UInt16((Double(cg) / 100.0 * hwMax).rounded()), for: displayID) || anyOK
        }
        if prev?.b != cb {
            anyOK = writeVCP(.blueGain, value: UInt16((Double(cb) / 100.0 * hwMax).rounded()), for: displayID) || anyOK
        }
        if prev == nil {
            let okR = writeVCP(.redGain, value: UInt16((Double(cr) / 100.0 * hwMax).rounded()), for: displayID)
            let okG = writeVCP(.greenGain, value: UInt16((Double(cg) / 100.0 * hwMax).rounded()), for: displayID)
            let okB = writeVCP(.blueGain, value: UInt16((Double(cb) / 100.0 * hwMax).rounded()), for: displayID)
            return okR || okG || okB
        }
        return anyOK
    }

    public func sharpness(for displayID: CGDirectDisplayID) -> (current: Int, maximum: Int) {
        lock.lock()
        defer { lock.unlock() }
        let maxV = Int(hardwareSnapshots[displayID]?.sharpnessMax ?? 100)
        let curV = cachedSharpness[displayID] ?? Int(hardwareSnapshots[displayID]?.sharpnessCurrent ?? 50)
        return (curV, max(1, maxV))
    }

    @discardableResult
    public func setSharpness(_ rawValue: Int, for displayID: CGDirectDisplayID) -> Bool {
        lock.lock()
        let maxV = Int(hardwareSnapshots[displayID]?.sharpnessMax ?? 100)
        let clamped = min(max(1, maxV), max(0, rawValue))
        cachedSharpness[displayID] = clamped
        lock.unlock()
        return writeVCP(.sharpness, value: UInt16(clamped), for: displayID)
    }

    public func colorPreset(for displayID: CGDirectDisplayID) -> UInt16? {
        lock.lock()
        defer { lock.unlock() }
        return cachedColorPreset[displayID] ?? hardwareSnapshots[displayID]?.colorPresetRaw
    }

    @discardableResult
    public func setColorPreset(_ preset: DDCColorPreset, for displayID: CGDirectDisplayID) -> Bool {
        lock.lock()
        cachedColorPreset[displayID] = preset.rawValue
        lock.unlock()
        return writeVCP(.colorPreset, value: preset.rawValue, for: displayID)
    }

    /// VESA MCCS VCP 0xD6 전원 모드 전환 (`0x01` 켜짐, `0x04` 대기/Standby, `0x05` 끄기).
    @discardableResult
    public func setPowerMode(standby: Bool, for displayID: CGDirectDisplayID) -> Bool {
        writeVCP(.powerMode, value: standby ? 0x04 : 0x01, for: displayID)
    }

    /// 모니터 공장 초기화(0x04) / 밝기·명암 초기화(0x05) / 색상 초기화(0x08).
    @discardableResult
    public func factoryReset(kind: DDCFactoryResetKind, for displayID: CGDirectDisplayID) -> Bool {
        let ok = writeVCP(kind.vcpCode, value: 0x01, for: displayID)
        if ok && (kind == .full || kind == .brightnessContrast) {
            _ = resetSoftwareGamma(for: displayID)
        }
        return ok
    }

    public func controlMethod(for displayID: CGDirectDisplayID) -> BrightnessControlMethod {
        guard isActiveDisplay(displayID) else {
            return .unsupported
        }
        lock.lock()
        let ultra = ultraLowDisplays.contains(displayID)
        lock.unlock()
        if ultra { return .softwareUltraLow }
        if CGDisplayIsBuiltin(displayID) != 0 {
            return guards.isDisplayServicesAvailable ? .displayServices : .softwareGamma
        }
        return supportsHardwareDDC(for: displayID) ? .ddcHardware : .softwareGamma
    }

    @discardableResult
    public func applySoftwareGamma(_ scale: Float, for displayID: CGDirectDisplayID) -> Bool {
        guard isActiveDisplay(displayID) else {
            return false
        }
        let clamped = min(1.0, max(0.05, scale))
        let err = CGSetDisplayTransferByFormula(
            displayID,
            0, clamped, 1.0,
            0, clamped, 1.0,
            0, clamped, 1.0
        )
        return err == .success
    }

    @discardableResult
    public func resetSoftwareGamma(for displayID: CGDirectDisplayID) -> Bool {
        let err = CGSetDisplayTransferByFormula(
            displayID,
            0, 1.0, 1.0,
            0, 1.0, 1.0,
            0, 1.0, 1.0
        )
        lock.lock()
        ultraLowDisplays.remove(displayID)
        lock.unlock()
        return err == .success
    }

    public func resetAllSoftwareGamma() {
        CGDisplayRestoreColorSyncSettings()
        lock.lock()
        ultraLowDisplays.removeAll()
        softwareBrightness.removeAll()
        lock.unlock()
    }

    private func resetSoftwareGammaIfNeeded(for displayID: CGDirectDisplayID) -> Bool {
        lock.lock()
        let needs = ultraLowDisplays.contains(displayID)
        lock.unlock()
        guard needs else { return false }
        return resetSoftwareGamma(for: displayID)
    }
}
