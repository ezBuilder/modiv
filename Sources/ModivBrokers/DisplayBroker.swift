import AppKit
import ColorSync
import CoreGraphics
import Darwin
import Foundation

public struct ColorSyncProfileInfo: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let urlPath: String
    public let isFactoryDefault: Bool

    public var url: URL { URL(fileURLWithPath: urlPath) }

    public init(name: String, urlPath: String, isFactoryDefault: Bool = false) {
        self.id = isFactoryDefault ? "__factory_default__" : urlPath
        self.name = name
        self.urlPath = urlPath
        self.isFactoryDefault = isFactoryDefault
    }
}

public struct DisplayInfo: Sendable, Codable, Equatable {
    public let id: UInt32
    public let name: String
    public let width: Int
    public let height: Int
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let isHiDPI: Bool
    public let isBuiltIn: Bool
    public let isMain: Bool
    public let brightness: Float

    public init(
        id: UInt32,
        name: String,
        width: Int,
        height: Int,
        pixelWidth: Int,
        pixelHeight: Int,
        isHiDPI: Bool,
        isBuiltIn: Bool,
        isMain: Bool,
        brightness: Float
    ) {
        self.id = id
        self.name = name
        self.width = width
        self.height = height
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.isHiDPI = isHiDPI
        self.isBuiltIn = isBuiltIn
        self.isMain = isMain
        self.brightness = brightness
    }

    public func toDictionary() -> [String: Any] {
        [
            "id": Int(id),
            "name": name,
            "width": width,
            "height": height,
            "pixel_width": pixelWidth,
            "pixel_height": pixelHeight,
            "is_hidpi": isHiDPI,
            "is_built_in": isBuiltIn,
            "is_main": isMain,
            "brightness": Int((brightness * 100).rounded())
        ]
    }
}

public struct DisplayModeOption: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let width: Int
    public let height: Int
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let isHiDPI: Bool
    public let refreshRate: Double
    public let isCurrent: Bool

    public var label: String {
        let hz = refreshRate > 0 ? " · \(Int(refreshRate.rounded()))Hz" : ""
        let tag = isHiDPI ? " HiDPI" : ""
        return "\(width)×\(height)\(tag)\(hz)"
    }

    public init(
        width: Int,
        height: Int,
        pixelWidth: Int,
        pixelHeight: Int,
        isHiDPI: Bool,
        refreshRate: Double,
        isCurrent: Bool
    ) {
        let hzInt = Int(refreshRate.rounded())
        self.id = "\(width)x\(height)-\(isHiDPI ? "2x" : "1x")-\(hzInt)"
        self.width = width
        self.height = height
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.isHiDPI = isHiDPI
        self.refreshRate = refreshRate
        self.isCurrent = isCurrent
    }
}

public struct DisplayTopologyNode: Identifiable, Codable, Sendable, Equatable {
    public let id: UInt32
    public let name: String
    public let originX: Double
    public let originY: Double
    public let width: Int
    public let height: Int
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let isHiDPI: Bool
    public let isBuiltIn: Bool
    public let isMain: Bool
    public let refreshRate: Double
    public let brightness: Float
    public let contrast: Int
    public let speakerVolume: Int
    public let supportsDDC: Bool
    public let controlMethod: BrightnessControlMethod
    public let activeInput: DisplayInputSource?
    public let isVirtual: Bool
    public let rotationDegrees: Int
    public let isMirrored: Bool
    public let mirrorMasterID: UInt32?
    public let supportsHDR: Bool
    public let isHDREnabled: Bool
    public let hardwareSynced: Bool
    public let isProtected: Bool
    public let vendorNumber: UInt32
    public let modelNumber: UInt32
    public let serialNumber: UInt32
    public let persistentKey: String

    public var frame: CGRect {
        CGRect(x: originX, y: originY, width: Double(width), height: Double(height))
    }

    public init(
        id: UInt32,
        name: String,
        originX: Double,
        originY: Double,
        width: Int,
        height: Int,
        pixelWidth: Int,
        pixelHeight: Int,
        isHiDPI: Bool,
        isBuiltIn: Bool,
        isMain: Bool,
        refreshRate: Double,
        brightness: Float,
        contrast: Int,
        speakerVolume: Int,
        supportsDDC: Bool,
        controlMethod: BrightnessControlMethod,
        activeInput: DisplayInputSource?,
        isVirtual: Bool = false,
        rotationDegrees: Int = 0,
        isMirrored: Bool = false,
        mirrorMasterID: UInt32? = nil,
        supportsHDR: Bool = false,
        isHDREnabled: Bool = false,
        hardwareSynced: Bool = false,
        isProtected: Bool = false,
        vendorNumber: UInt32 = 0,
        modelNumber: UInt32 = 0,
        serialNumber: UInt32 = 0,
        persistentKey: String? = nil
    ) {
        self.id = id
        self.name = name
        self.originX = originX
        self.originY = originY
        self.width = width
        self.height = height
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.isHiDPI = isHiDPI
        self.isBuiltIn = isBuiltIn
        self.isMain = isMain
        self.refreshRate = refreshRate
        self.brightness = brightness
        self.contrast = contrast
        self.speakerVolume = speakerVolume
        self.supportsDDC = supportsDDC
        self.controlMethod = controlMethod
        self.activeInput = activeInput
        self.isVirtual = isVirtual
        self.rotationDegrees = rotationDegrees
        self.isMirrored = isMirrored
        self.mirrorMasterID = mirrorMasterID
        self.supportsHDR = supportsHDR
        self.isHDREnabled = isHDREnabled
        self.hardwareSynced = hardwareSynced
        self.isProtected = isProtected
        self.vendorNumber = vendorNumber
        self.modelNumber = modelNumber
        self.serialNumber = serialNumber
        if let persistentKey, !persistentKey.isEmpty {
            self.persistentKey = persistentKey
        } else {
            self.persistentKey = DisplayRestoreDecisionEngine.persistentKey(
                vendor: vendorNumber,
                model: modelNumber,
                serial: serialNumber,
                name: name
            )
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, originX, originY, width, height, pixelWidth, pixelHeight
        case isHiDPI, isBuiltIn, isMain, refreshRate, brightness, contrast, speakerVolume
        case supportsDDC, controlMethod, activeInput, isVirtual, rotationDegrees
        case isMirrored, mirrorMasterID, supportsHDR, isHDREnabled, hardwareSynced, isProtected
        case vendorNumber, modelNumber, serialNumber, persistentKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(UInt32.self, forKey: .id)
        let name = try c.decode(String.self, forKey: .name)
        let vendor = try c.decodeIfPresent(UInt32.self, forKey: .vendorNumber) ?? 0
        let model = try c.decodeIfPresent(UInt32.self, forKey: .modelNumber) ?? 0
        let serial = try c.decodeIfPresent(UInt32.self, forKey: .serialNumber) ?? 0
        let pKey = try c.decodeIfPresent(String.self, forKey: .persistentKey)
        self.init(
            id: id,
            name: name,
            originX: try c.decode(Double.self, forKey: .originX),
            originY: try c.decode(Double.self, forKey: .originY),
            width: try c.decode(Int.self, forKey: .width),
            height: try c.decode(Int.self, forKey: .height),
            pixelWidth: try c.decode(Int.self, forKey: .pixelWidth),
            pixelHeight: try c.decode(Int.self, forKey: .pixelHeight),
            isHiDPI: try c.decode(Bool.self, forKey: .isHiDPI),
            isBuiltIn: try c.decode(Bool.self, forKey: .isBuiltIn),
            isMain: try c.decode(Bool.self, forKey: .isMain),
            refreshRate: try c.decode(Double.self, forKey: .refreshRate),
            brightness: try c.decode(Float.self, forKey: .brightness),
            contrast: try c.decode(Int.self, forKey: .contrast),
            speakerVolume: try c.decode(Int.self, forKey: .speakerVolume),
            supportsDDC: try c.decode(Bool.self, forKey: .supportsDDC),
            controlMethod: try c.decode(BrightnessControlMethod.self, forKey: .controlMethod),
            activeInput: try c.decodeIfPresent(DisplayInputSource.self, forKey: .activeInput),
            isVirtual: try c.decodeIfPresent(Bool.self, forKey: .isVirtual) ?? false,
            rotationDegrees: try c.decodeIfPresent(Int.self, forKey: .rotationDegrees) ?? 0,
            isMirrored: try c.decodeIfPresent(Bool.self, forKey: .isMirrored) ?? false,
            mirrorMasterID: try c.decodeIfPresent(UInt32.self, forKey: .mirrorMasterID),
            supportsHDR: try c.decodeIfPresent(Bool.self, forKey: .supportsHDR) ?? false,
            isHDREnabled: try c.decodeIfPresent(Bool.self, forKey: .isHDREnabled) ?? false,
            hardwareSynced: try c.decodeIfPresent(Bool.self, forKey: .hardwareSynced) ?? false,
            isProtected: try c.decodeIfPresent(Bool.self, forKey: .isProtected) ?? false,
            vendorNumber: vendor,
            modelNumber: model,
            serialNumber: serial,
            persistentKey: pKey
        )
    }
}

public struct DisplayProfileItem: Codable, Sendable, Equatable {
    public let displayID: UInt32
    public let displayName: String
    public let width: Int
    public let height: Int
    public let isHiDPI: Bool
    public let refreshRate: Double
    public let originX: Int
    public let originY: Int
    public let brightness: Float
    public let contrast: Int
    public let inputSource: DisplayInputSource?
    public let persistentKey: String?
    public let vendorNumber: UInt32?
    public let modelNumber: UInt32?
    public let serialNumber: UInt32?
    public let instanceIndex: Int?

    public init(
        displayID: UInt32,
        displayName: String,
        width: Int,
        height: Int,
        isHiDPI: Bool,
        refreshRate: Double,
        originX: Int,
        originY: Int,
        brightness: Float,
        contrast: Int,
        inputSource: DisplayInputSource?,
        persistentKey: String? = nil,
        vendorNumber: UInt32? = nil,
        modelNumber: UInt32? = nil,
        serialNumber: UInt32? = nil,
        instanceIndex: Int? = nil
    ) {
        self.displayID = displayID
        self.displayName = displayName
        self.width = width
        self.height = height
        self.isHiDPI = isHiDPI
        self.refreshRate = refreshRate
        self.originX = originX
        self.originY = originY
        self.brightness = brightness
        self.contrast = contrast
        self.inputSource = inputSource
        self.persistentKey = persistentKey
        self.vendorNumber = vendorNumber
        self.modelNumber = modelNumber
        self.serialNumber = serialNumber
        self.instanceIndex = instanceIndex
    }
}

public struct DisplayEnvironmentProfile: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var name: String
    public let topologySignature: String
    public let updatedAt: Date
    public let items: [DisplayProfileItem]
    public var boundTopologyKey: String?
    public var boundDisplayKeys: [String]?

    public init(
        id: UUID = UUID(),
        name: String,
        topologySignature: String,
        updatedAt: Date = Date(),
        items: [DisplayProfileItem],
        boundTopologyKey: String? = nil,
        boundDisplayKeys: [String]? = nil
    ) {
        self.id = id
        self.name = name
        self.topologySignature = topologySignature
        self.updatedAt = updatedAt
        self.items = items
        self.boundTopologyKey = boundTopologyKey
        self.boundDisplayKeys = boundDisplayKeys
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, topologySignature, updatedAt, items, boundTopologyKey, boundDisplayKeys
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.topologySignature = try c.decode(String.self, forKey: .topologySignature)
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date(timeIntervalSince1970: 0)
        self.items = try c.decodeIfPresent([DisplayProfileItem].self, forKey: .items) ?? []
        self.boundTopologyKey = try c.decodeIfPresent(String.self, forKey: .boundTopologyKey)
        self.boundDisplayKeys = try c.decodeIfPresent([String].self, forKey: .boundDisplayKeys)
    }
}

public enum VirtualDisplayPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case share16x9
    case hd1080p
    case qhd1440p

    public var id: String { rawValue }

    public var width: Int {
        switch self {
        case .share16x9: return 1600
        case .hd1080p: return 1920
        case .qhd1440p: return 2560
        }
    }

    public var height: Int {
        switch self {
        case .share16x9: return 900
        case .hd1080p: return 1080
        case .qhd1440p: return 1440
        }
    }

    public var hiDPI: Bool {
        self != .share16x9
    }

    public var label: BrokerMessage {
        switch self {
        case .share16x9: return .key("display.virt.preset_share")
        case .hd1080p: return .verbatim("Full HD HiDPI (1920×1080)")
        case .qhd1440p: return .verbatim("QHD HiDPI (2560×1440)")
        }
    }
}

public struct VirtualDisplayRecord: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let displayID: CGDirectDisplayID
    public let name: String
    public let preset: VirtualDisplayPreset
    public let width: Int
    public let height: Int
    public let hiDPI: Bool
    public let isNativeBacked: Bool

    public init(
        id: UUID = UUID(),
        displayID: CGDirectDisplayID,
        name: String,
        preset: VirtualDisplayPreset,
        width: Int,
        height: Int,
        hiDPI: Bool,
        isNativeBacked: Bool
    ) {
        self.id = id
        self.displayID = displayID
        self.name = name
        self.preset = preset
        self.width = width
        self.height = height
        self.hiDPI = hiDPI
        self.isNativeBacked = isNativeBacked
    }
}

/// CoreGraphics HiDPI·주사율 전환, 멀티모니터 토폴로지·환경 프로필 자동 복원,
/// CGVirtualDisplay 안전 래퍼, GlobalEventTapHub F1/F2 미디어 키 자동 라우팅 브로커.
public final class DisplayBroker: @unchecked Sendable {
    public static let shared = DisplayBroker()

    private let ddc: DisplayDDCAdapter
    private let lock = NSLock()
    private var virtualDisplays: [UUID: (record: VirtualDisplayRecord, handle: AnyObject?)] = [:]
    private var mediaKeyToken: GlobalEventTapHub.SubscriptionToken?
    private var mediaKeyOwner: String = "modiv.display"
    private var syncBrightnessAcrossDisplays: Bool = false
    private var ddcAudioKeyRoutingEnabled: Bool = false
    private var onHUDFeedback: (@Sendable (String, Float) -> Void)?

    private var reconfigRegistered: Bool = false
    private var reconfigurationObservers: [String: @Sendable ([DisplayTopologyNode]) -> Void] = [:]
    private var reconfigWorkItem: DispatchWorkItem?
    private let reconfigQueue = DispatchQueue(label: "app.ezbuilder.modiv.display.reconfig", qos: .utility)
    private var protectedSnapshots: [CGDirectDisplayID: DisplayProfileItem] = [:]

    public init(ddc: DisplayDDCAdapter = .shared) {
        self.ddc = ddc
    }

    deinit {
        disableMediaKeyRouting()
        stopReconfigurationObserver()
        destroyAllVirtualDisplays()
    }

    // MARK: - Display Listing & Topology

    public func listDisplays() -> [DisplayInfo] {
        topologySnapshot().map { node in
            DisplayInfo(
                id: node.id,
                name: node.name,
                width: node.width,
                height: node.height,
                pixelWidth: node.pixelWidth,
                pixelHeight: node.pixelHeight,
                isHiDPI: node.isHiDPI,
                isBuiltIn: node.isBuiltIn,
                isMain: node.isMain,
                brightness: node.brightness
            )
        }
    }

    public func topologySnapshot() -> [DisplayTopologyNode] {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return []
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displays, &displayCount) == .success else {
            return []
        }

        let mainID = CGMainDisplayID()
        let screenNames: [CGDirectDisplayID: String] = {
            var map: [CGDirectDisplayID: String] = [:]
            for screen in NSScreen.screens {
                if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                    map[CGDirectDisplayID(num.uint32Value)] = screen.localizedName
                }
            }
            return map
        }()

        lock.lock()
        let virtualIDs = Set(virtualDisplays.values.map(\.record.displayID))
        let protectedIDs = Set(protectedSnapshots.keys)
        lock.unlock()

        let guards = PrivateAPIGuards.shared

        return displays.map { id in
            let mode = CGDisplayCopyDisplayMode(id)
            let bounds = CGDisplayBounds(id)
            let w = mode?.width ?? Int(CGDisplayPixelsWide(id))
            let h = mode?.height ?? Int(CGDisplayPixelsHigh(id))
            let pw = mode?.pixelWidth ?? w
            let ph = mode?.pixelHeight ?? h
            let isHiDPI = pw > w || ph > h
            let isBuiltIn = CGDisplayIsBuiltin(id) != 0
            let rate = mode?.refreshRate ?? 60.0
            let name = screenNames[id] ?? (isBuiltIn ? "Built-in Display" : "External Display \(id)")
            let rot = Int(CGDisplayRotation(id).rounded())
            let inMirror = CGDisplayIsInMirrorSet(id) != 0
            let rawMaster = CGDisplayMirrorsDisplay(id)
            let masterID: UInt32? = rawMaster != kCGNullDirectDisplay ? rawMaster : nil
            let hdrSupport = guards.supportsHDRMode(displayID: id)
            let hdrOn = hdrSupport && guards.isHDRModeEnabled(displayID: id)
            let synced = isBuiltIn || ddc.hardwareSnapshot(for: id) != nil
            let vendor = CGDisplayVendorNumber(id)
            let model = CGDisplayModelNumber(id)
            let serial = CGDisplaySerialNumber(id)
            let pKey = DisplayRestoreDecisionEngine.persistentKey(
                vendor: vendor,
                model: model,
                serial: serial,
                name: name
            )

            return DisplayTopologyNode(
                id: id,
                name: name,
                originX: bounds.origin.x,
                originY: bounds.origin.y,
                width: w,
                height: h,
                pixelWidth: pw,
                pixelHeight: ph,
                isHiDPI: isHiDPI,
                isBuiltIn: isBuiltIn,
                isMain: id == mainID,
                refreshRate: rate > 0 ? rate : 60.0,
                brightness: ddc.brightness(for: id),
                contrast: ddc.contrast(for: id),
                speakerVolume: ddc.speakerVolume(for: id),
                supportsDDC: ddc.supportsHardwareDDC(for: id),
                controlMethod: ddc.controlMethod(for: id),
                activeInput: ddc.activeInputSource(for: id),
                isVirtual: virtualIDs.contains(id),
                rotationDegrees: rot,
                isMirrored: inMirror,
                mirrorMasterID: masterID,
                supportsHDR: hdrSupport,
                isHDREnabled: hdrOn,
                hardwareSynced: synced,
                isProtected: protectedIDs.contains(id),
                vendorNumber: vendor,
                modelNumber: model,
                serialNumber: serial,
                persistentKey: pKey
            )
        }
    }

    public func topologySignature() -> String {
        let nodes = topologySnapshot().sorted { $0.id < $1.id }
        return nodes.map { "\($0.id):\($0.name)" }.joined(separator: "|")
    }

    // MARK: - Brightness & DDC Controls

    public func brightness(for displayID: CGDirectDisplayID) -> Float {
        ddc.brightness(for: displayID)
    }

    /// 내장 DisplayServices, 외장 Apple Silicon IOAVService DDC/CI, 미지원 시 감마 소프트웨어 폴백.
    @discardableResult
    public func setBrightness(_ level: Float, for displayID: CGDirectDisplayID) -> (ok: Bool, method: String) {
        let res = ddc.setBrightness(level, for: displayID, allowUltraLow: true)
        return (res.ok, res.method.rawValue)
    }

    @discardableResult
    public func setBrightnessDetailed(
        _ level: Float,
        for displayID: CGDirectDisplayID,
        allowUltraLow: Bool = true
    ) -> BrightnessWriteResult {
        ddc.setBrightness(level, for: displayID, allowUltraLow: allowUltraLow)
    }

    @discardableResult
    public func setContrast(_ percent: Int, for displayID: CGDirectDisplayID) -> (ok: Bool, isHardware: Bool) {
        ddc.setContrast(percent, for: displayID)
    }

    @discardableResult
    public func setSpeakerVolume(_ percent: Int, for displayID: CGDirectDisplayID) -> (ok: Bool, isHardware: Bool) {
        ddc.setSpeakerVolume(percent, for: displayID)
    }

    @discardableResult
    public func switchInputSource(_ source: DisplayInputSource, for displayID: CGDirectDisplayID) -> (ok: Bool, isHardware: Bool) {
        ddc.switchInputSource(source, for: displayID)
    }

    // MARK: - Hardware DDC Sync & BetterDisplay-Grade Pro Controls

    public func hardwareSnapshot(for displayID: CGDirectDisplayID) -> DDCHardwareSnapshot? {
        ddc.hardwareSnapshot(for: displayID)
    }

    public func probeHardwareStateAsync(
        for displayID: CGDirectDisplayID,
        includeFineTuning: Bool = true,
        completion: (@Sendable (DDCHardwareSnapshot?) -> Void)? = nil
    ) {
        ddc.probeHardwareStateAsync(for: displayID, includeFineTuning: includeFineTuning, completion: completion)
    }

    public func probeAllExternalDisplaysAsync(
        includeFineTuning: Bool = false,
        completion: (@Sendable ([CGDirectDisplayID: DDCHardwareSnapshot]) -> Void)? = nil
    ) {
        ddc.probeAllExternalDisplaysAsync(includeFineTuning: includeFineTuning, completion: completion)
    }

    public func isAudioMuted(for displayID: CGDirectDisplayID) -> Bool {
        ddc.isAudioMuted(for: displayID)
    }

    @discardableResult
    public func setAudioMute(_ muted: Bool, for displayID: CGDirectDisplayID) -> (ok: Bool, isHardware: Bool) {
        ddc.setAudioMute(muted, for: displayID)
    }

    public func rgbGain(for displayID: CGDirectDisplayID) -> (r: Int, g: Int, b: Int) {
        ddc.rgbGain(for: displayID)
    }

    @discardableResult
    public func setRGBGain(r: Int, g: Int, b: Int, for displayID: CGDirectDisplayID) -> Bool {
        ddc.setRGBGain(r: r, g: g, b: b, for: displayID)
    }

    public func sharpness(for displayID: CGDirectDisplayID) -> (current: Int, maximum: Int) {
        ddc.sharpness(for: displayID)
    }

    @discardableResult
    public func setSharpness(_ value: Int, for displayID: CGDirectDisplayID) -> Bool {
        ddc.setSharpness(value, for: displayID)
    }

    public func colorPreset(for displayID: CGDirectDisplayID) -> UInt16? {
        ddc.colorPreset(for: displayID)
    }

    @discardableResult
    public func setColorPreset(_ preset: DDCColorPreset, for displayID: CGDirectDisplayID) -> Bool {
        ddc.setColorPreset(preset, for: displayID)
    }

    @discardableResult
    public func setMonitorStandby(_ standby: Bool, for displayID: CGDirectDisplayID) -> Bool {
        ddc.setPowerMode(standby: standby, for: displayID)
    }

    @discardableResult
    public func factoryReset(kind: DDCFactoryResetKind, for displayID: CGDirectDisplayID) -> Bool {
        ddc.factoryReset(kind: kind, for: displayID)
    }

    public func readRawVCP(code: UInt8, for displayID: CGDirectDisplayID) -> DDCRawReadResult? {
        ddc.readRawVCP(code: code, for: displayID)
    }

    @discardableResult
    public func writeRawVCP(code: UInt8, value: UInt16, for displayID: CGDirectDisplayID) -> Bool {
        ddc.writeRawVCP(code: code, value: value, for: displayID)
    }

    // MARK: - Main Display, Rotation, Mirroring, HDR, ColorSync ICC & Settings Protection

    /// 지정 디스플레이를 (0, 0) 주 디스플레이로 이동할 때 전체 모니터의 상대 좌표를 보존해 계산한다.
    public static func computeMainDisplayOrigins(
        for nodes: [DisplayTopologyNode],
        newMainID: CGDirectDisplayID
    ) -> [CGDirectDisplayID: CGPoint] {
        guard let target = nodes.first(where: { $0.id == newMainID }) else { return [:] }
        var result: [CGDirectDisplayID: CGPoint] = [:]
        for node in nodes {
            result[node.id] = CGPoint(
                x: (node.originX - target.originX).rounded(),
                y: (node.originY - target.originY).rounded()
            )
        }
        return result
    }

    @discardableResult
    public func setAsMainDisplay(_ displayID: CGDirectDisplayID) -> Bool {
        let nodes = topologySnapshot()
        let origins = Self.computeMainDisplayOrigins(for: nodes, newMainID: displayID)
        guard !origins.isEmpty else { return false }

        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let cfg = config else { return false }
        for (id, pt) in origins {
            if CGConfigureDisplayOrigin(cfg, id, Int32(pt.x), Int32(pt.y)) != .success {
                CGCancelDisplayConfiguration(cfg)
                return false
            }
        }
        return CGCompleteDisplayConfiguration(cfg, .permanently) == .success
    }

    public func currentRotationDegrees(for displayID: CGDirectDisplayID) -> Int {
        Int(CGDisplayRotation(displayID).rounded())
    }

    public var isRotationSupported: Bool {
        PrivateAPIGuards.shared.isDisplayRotationAvailable
    }

    @discardableResult
    public func setRotation(_ degrees: Int, for displayID: CGDirectDisplayID) -> Bool {
        PrivateAPIGuards.shared.setDisplayRotation(displayID: displayID, degrees: degrees)
    }

    @discardableResult
    public func setMirroring(displayID: CGDirectDisplayID, masterID: CGDirectDisplayID?) -> Bool {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let cfg = config else { return false }
        let target = masterID ?? kCGNullDirectDisplay
        guard CGConfigureDisplayMirrorOfDisplay(cfg, displayID, target) == .success else {
            CGCancelDisplayConfiguration(cfg)
            return false
        }
        return CGCompleteDisplayConfiguration(cfg, .permanently) == .success
    }

    public func supportsHDR(for displayID: CGDirectDisplayID) -> Bool {
        PrivateAPIGuards.shared.supportsHDRMode(displayID: displayID)
    }

    public func isHDREnabled(for displayID: CGDirectDisplayID) -> Bool {
        PrivateAPIGuards.shared.isHDRModeEnabled(displayID: displayID)
    }

    @discardableResult
    public func setHDREnabled(_ enabled: Bool, for displayID: CGDirectDisplayID) -> Bool {
        PrivateAPIGuards.shared.setHDRModeEnabled(displayID: displayID, enabled: enabled)
    }

    public func listColorProfiles() -> [ColorSyncProfileInfo] {
        final class Collector {
            var items: [ColorSyncProfileInfo] = []
            var seen = Set<String>()
        }
        let box = Collector()
        ColorSyncIterateInstalledProfiles({ dict, userInfo in
            guard let userInfo,
                  let d = dict as? [String: Any],
                  let url = d["com.apple.ColorSync.ProfileURL"] as? URL,
                  let cls = d["com.apple.ColorSync.ProfileClass"] as? String,
                  let space = d["com.apple.ColorSync.ProfileColorSpace"] as? String,
                  cls == "mntr",
                  space == "RGB " else {
                return true
            }
            let collector = Unmanaged<Collector>.fromOpaque(userInfo).takeUnretainedValue()
            let path = url.path
            guard !collector.seen.contains(path) else { return true }
            collector.seen.insert(path)
            let name = (d["com.apple.ColorSync.ProfileDescription"] as? String)
                ?? url.deletingPathExtension().lastPathComponent
            collector.items.append(ColorSyncProfileInfo(name: name, urlPath: path))
            return true
        }, nil, Unmanaged.passUnretained(box).toOpaque(), nil)

        let preferredOrder = ["Display P3", "sRGB IEC61966-2.1", "Adobe RGB (1998)", "SMPTE RP 431-2-2007 DCI (P3)", "Rec. ITU-R BT.2020-1"]
        return box.items.sorted { lhs, rhs in
            let li = preferredOrder.firstIndex(of: lhs.name) ?? Int.max
            let ri = preferredOrder.firstIndex(of: rhs.name) ?? Int.max
            if li != ri { return li < ri }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public func currentColorProfileURL(for displayID: CGDirectDisplayID) -> URL? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
              let info = ColorSyncDeviceCopyDeviceInfo(
                kColorSyncDisplayDeviceClass.takeUnretainedValue(),
                uuid
              )?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        if let custom = info["CustomProfiles"] as? [String: Any],
           let url = custom["1"] as? URL {
            return url
        }
        if let factory = info["FactoryProfiles"] as? [String: Any],
           let entry = factory["1"] as? [String: Any],
           let url = entry["DeviceProfileURL"] as? URL {
            return url
        }
        return nil
    }

    public func currentColorProfileName(for displayID: CGDirectDisplayID) -> String {
        guard let url = currentColorProfileURL(for: displayID) else { return "Default" }
        if let profile = ColorSyncProfileCreateWithURL(url as CFURL, nil)?.takeRetainedValue(),
           let desc = ColorSyncProfileCopyDescriptionString(profile)?.takeRetainedValue() as String? {
            return desc
        }
        return url.deletingPathExtension().lastPathComponent
    }

    /// `url == nil`이면 공장 기본 ColorSync 프로필로 복원한다.
    @discardableResult
    public func applyColorProfile(url: URL?, for displayID: CGDirectDisplayID) -> Bool {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else {
            return false
        }
        let scope = kColorSyncDeviceDefaultProfileID.takeUnretainedValue() as String
        let profileDict: CFDictionary
        if let url {
            profileDict = [scope: url as CFURL] as CFDictionary
        } else {
            profileDict = [scope: kCFNull as Any] as CFDictionary
        }
        return ColorSyncDeviceSetCustomProfiles(
            kColorSyncDisplayDeviceClass.takeUnretainedValue(),
            uuid,
            profileDict
        )
    }

    public func isProtectionLocked(for displayID: CGDirectDisplayID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return protectedSnapshots[displayID] != nil
    }

    public func setProtectionLock(_ enabled: Bool, for displayID: CGDirectDisplayID) {
        if enabled {
            if let node = topologySnapshot().first(where: { $0.id == displayID }) {
                let snap = DisplayProfileItem(
                    displayID: node.id,
                    displayName: node.name,
                    width: node.width,
                    height: node.height,
                    isHiDPI: node.isHiDPI,
                    refreshRate: node.refreshRate,
                    originX: Int(node.originX.rounded()),
                    originY: Int(node.originY.rounded()),
                    brightness: node.brightness,
                    contrast: node.contrast,
                    inputSource: node.activeInput
                )
                lock.lock()
                protectedSnapshots[displayID] = snap
                lock.unlock()
            }
        } else {
            lock.lock()
            protectedSnapshots.removeValue(forKey: displayID)
            lock.unlock()
        }
    }

    public func reapplyProtectedDisplays() {
        lock.lock()
        let items = Array(protectedSnapshots.values)
        lock.unlock()
        guard !items.isEmpty else { return }
        let profile = DisplayEnvironmentProfile(name: "Protected", topologySignature: topologySignature(), items: items)
        _ = applyProfile(profile)
    }

    // MARK: - HiDPI & Refresh Rate Modes

    public func listModes(for displayID: CGDirectDisplayID) -> [[String: Any]] {
        detailedModes(for: displayID).prefix(16).map { opt in
            [
                "width": opt.width,
                "height": opt.height,
                "pixel_width": opt.pixelWidth,
                "pixel_height": opt.pixelHeight,
                "hidpi": opt.isHiDPI,
                "refresh_rate": Int(opt.refreshRate.rounded()),
                "current": opt.isCurrent
            ]
        }
    }

    public func detailedModes(for displayID: CGDirectDisplayID) -> [DisplayModeOption] {
        let options: CFDictionary = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue!] as CFDictionary
        guard let modes = CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode] else {
            return []
        }
        let current = CGDisplayCopyDisplayMode(displayID)
        var seen = Set<String>()
        var result: [DisplayModeOption] = []

        for mode in modes {
            let isHiDPI = mode.pixelWidth > mode.width || mode.pixelHeight > mode.height
            let rate = mode.refreshRate > 0 ? mode.refreshRate : 60.0
            let key = "\(mode.width)x\(mode.height)-\(isHiDPI ? "2x" : "1x")-\(Int(rate.rounded()))"
            guard !seen.contains(key) else { continue }
            seen.insert(key)

            let isCurrent: Bool = {
                guard let cur = current else { return false }
                let curHiDPI = cur.pixelWidth > cur.width || cur.pixelHeight > cur.height
                let curRate = cur.refreshRate > 0 ? cur.refreshRate : 60.0
                return cur.width == mode.width
                    && cur.height == mode.height
                    && curHiDPI == isHiDPI
                    && Int(curRate.rounded()) == Int(rate.rounded())
            }()

            result.append(
                DisplayModeOption(
                    width: mode.width,
                    height: mode.height,
                    pixelWidth: mode.pixelWidth,
                    pixelHeight: mode.pixelHeight,
                    isHiDPI: isHiDPI,
                    refreshRate: rate,
                    isCurrent: isCurrent
                )
            )
        }

        return result.sorted { lhs, rhs in
            if lhs.width != rhs.width { return lhs.width > rhs.width }
            if lhs.isHiDPI != rhs.isHiDPI { return lhs.isHiDPI && !rhs.isHiDPI }
            return lhs.refreshRate > rhs.refreshRate
        }
    }

    @discardableResult
    public func applyMode(
        width: Int,
        height: Int,
        isHiDPI: Bool,
        refreshRate: Double? = nil,
        for displayID: CGDirectDisplayID
    ) -> Bool {
        let options: CFDictionary = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue!] as CFDictionary
        guard let modes = CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode] else {
            return false
        }
        let target = modes.first { mode in
            let modeHiDPI = mode.pixelWidth > mode.width || mode.pixelHeight > mode.height
            guard mode.width == width && mode.height == height && modeHiDPI == isHiDPI else { return false }
            if let rate = refreshRate {
                let actual = mode.refreshRate > 0 ? mode.refreshRate : 60.0
                return abs(actual - rate) < 1.5
            }
            return true
        }
        guard let chosen = target else { return false }

        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let cfg = config else { return false }
        let setErr = CGConfigureDisplayWithDisplayMode(cfg, displayID, chosen, nil)
        guard setErr == .success else {
            CGCancelDisplayConfiguration(cfg)
            return false
        }
        return CGCompleteDisplayConfiguration(cfg, .permanently) == .success
    }

    @discardableResult
    public func setDisplayOrigin(displayID: CGDirectDisplayID, x: Int32, y: Int32) -> Bool {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let cfg = config else { return false }
        guard CGConfigureDisplayOrigin(cfg, displayID, x, y) == .success else {
            CGCancelDisplayConfiguration(cfg)
            return false
        }
        return CGCompleteDisplayConfiguration(cfg, .permanently) == .success
    }

    // MARK: - Environment Profiles & Reconfiguration Callback

    public func captureCurrentProfile(name: String, bindCurrentTopology: Bool = false) -> DisplayEnvironmentProfile {
        let nodes = topologySnapshot()
        let instanceIndices = DisplayIdentityHelper.assignInstanceIndices(for: nodes)
        let items = nodes.map { node in
            DisplayProfileItem(
                displayID: node.id,
                displayName: node.name,
                width: node.width,
                height: node.height,
                isHiDPI: node.isHiDPI,
                refreshRate: node.refreshRate,
                originX: Int(node.originX.rounded()),
                originY: Int(node.originY.rounded()),
                brightness: node.brightness,
                contrast: node.contrast,
                inputSource: node.activeInput,
                persistentKey: DisplayIdentityHelper.effectivePersistentKey(for: node),
                vendorNumber: node.vendorNumber,
                modelNumber: node.modelNumber,
                serialNumber: node.serialNumber,
                instanceIndex: instanceIndices[node.id]
            )
        }
        return DisplayEnvironmentProfile(
            name: name,
            topologySignature: topologySignature(),
            updatedAt: Date(),
            items: items,
            boundTopologyKey: bindCurrentTopology ? DisplayIdentityHelper.canonicalTopologyKey(for: nodes) : nil,
            boundDisplayKeys: bindCurrentTopology ? DisplayIdentityHelper.canonicalDisplayKeys(for: nodes) : nil
        )
    }

    @discardableResult
    public func applyProfileDetailed(
        _ profile: DisplayEnvironmentProfile,
        trigger: DisplayProfileApplyTrigger = .manual,
        protectedDisplayKeys: Set<String> = []
    ) -> DisplayProfileApplyReport {
        let backend = LiveDisplayProfileApplyBackend(broker: self, ddc: ddc)
        return DisplayProfileApplier.apply(
            profile: profile,
            backend: backend,
            trigger: trigger,
            protectedDisplayKeys: protectedDisplayKeys
        )
    }

    @discardableResult
    public func applyProfile(_ profile: DisplayEnvironmentProfile) -> Int {
        applyProfileDetailed(profile, trigger: .manual).succeededDisplayCount
    }

    public func setReconfigurationObserver(
        id: String,
        onChange: (@Sendable ([DisplayTopologyNode]) -> Void)?
    ) {
        var shouldRegister = false
        var shouldUnregister = false

        lock.lock()
        if let onChange {
            reconfigurationObservers[id] = onChange
            if !reconfigRegistered {
                reconfigRegistered = true
                shouldRegister = true
            }
        } else {
            reconfigurationObservers.removeValue(forKey: id)
            if reconfigurationObservers.isEmpty && reconfigRegistered {
                reconfigRegistered = false
                reconfigWorkItem?.cancel()
                reconfigWorkItem = nil
                shouldUnregister = true
            }
        }
        lock.unlock()

        if shouldRegister {
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            CGDisplayRegisterReconfigurationCallback(Self.reconfigCallback, userInfo)
        } else if shouldUnregister {
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            CGDisplayRemoveReconfigurationCallback(Self.reconfigCallback, userInfo)
        }
    }

    public func startReconfigurationObserver(onChange: @escaping @Sendable ([DisplayTopologyNode]) -> Void) {
        setReconfigurationObserver(id: "default", onChange: onChange)
    }

    public func stopReconfigurationObserver() {
        lock.lock()
        let wasRegistered = reconfigRegistered
        reconfigRegistered = false
        reconfigurationObservers.removeAll()
        reconfigWorkItem?.cancel()
        reconfigWorkItem = nil
        lock.unlock()

        if wasRegistered {
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            CGDisplayRemoveReconfigurationCallback(Self.reconfigCallback, userInfo)
        }
    }

    private static let reconfigCallback: CGDisplayReconfigurationCallBack = { _, flags, userInfo in
        guard let userInfo, !flags.contains(.beginConfigurationFlag) else { return }
        let broker = Unmanaged<DisplayBroker>.fromOpaque(userInfo).takeUnretainedValue()
        broker.scheduleReconfigurationRefresh()
    }

    private func scheduleReconfigurationRefresh() {
        lock.lock()
        reconfigWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.ddc.refreshAVServices()
            self.reapplyProtectedDisplays()
            let nodes = self.topologySnapshot()
            self.lock.lock()
            let callbacks = Array(self.reconfigurationObservers.values)
            self.lock.unlock()
            for cb in callbacks {
                cb(nodes)
            }
        }
        reconfigWorkItem = item
        lock.unlock()
        reconfigQueue.asyncAfter(deadline: .now() + 0.45, execute: item)
    }

    // MARK: - CGVirtualDisplay Safe Runtime Wrapper

    public func isVirtualDisplaySupported() -> Bool {
        NSClassFromString("CGVirtualDisplay") != nil
            && NSClassFromString("CGVirtualDisplayDescriptor") != nil
            && NSClassFromString("CGVirtualDisplaySettings") != nil
            && NSClassFromString("CGVirtualDisplayMode") != nil
    }

    public func activeVirtualDisplays() -> [VirtualDisplayRecord] {
        lock.lock()
        defer { lock.unlock() }
        return virtualDisplays.values.map(\.record)
    }

    /// Private CGVirtualDisplay 런타임 바인딩. 미지원 환경이나 권한 제약 시 크래시 없이 안전 폴백 안내를 반환한다.
    public func createVirtualDisplay(
        preset: VirtualDisplayPreset,
        name: String? = nil
    ) -> (record: VirtualDisplayRecord?, nativeCreated: Bool, message: BrokerMessage) {
        let displayName = name ?? "Modiv Virtual \(preset.width)×\(preset.height)"
        guard isVirtualDisplaySupported(),
              let dispClass = NSClassFromString("CGVirtualDisplay") as? NSObject.Type,
              let descClass = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
              let settingsClass = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type else {
            return (nil, false, .key("display.virt.not_supported"))
        }

        let descriptor = descClass.init()
        let maxW = preset.hiDPI ? preset.width * 2 : preset.width
        let maxH = preset.hiDPI ? preset.height * 2 : preset.height
        descriptor.setValue(displayName, forKey: "name")
        descriptor.setValue(NSNumber(value: maxW), forKey: "maxPixelsWide")
        descriptor.setValue(NSNumber(value: maxH), forKey: "maxPixelsHigh")
        descriptor.setValue(NSValue(size: NSSize(width: 600, height: 340)), forKey: "sizeInMillimeters")
        descriptor.setValue(NSNumber(value: UInt32(0x1234)), forKey: "vendorID")
        descriptor.setValue(NSNumber(value: UInt32(0x5678)), forKey: "productID")
        descriptor.setValue(NSNumber(value: UInt32.random(in: 1000...99999)), forKey: "serialNum")

        let initSel = NSSelectorFromString("initWithDescriptor:")
        guard dispClass.instancesRespond(to: initSel) else {
            return (nil, false, .key("display.virt.not_supported"))
        }

        let allocObj = dispClass.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue()
        guard let vDisplay = allocObj?.perform(initSel, with: descriptor)?.takeUnretainedValue() as? NSObject else {
            return (nil, false, .key("display.virt.create_failed"))
        }

        let settings = settingsClass.init()
        settings.setValue(NSNumber(value: preset.hiDPI ? 1 : 0), forKey: "hiDPI")
        let applySel = NSSelectorFromString("applySettings:")
        if vDisplay.responds(to: applySel) {
            _ = vDisplay.perform(applySel, with: settings)
        }

        let rawID = (vDisplay.value(forKey: "displayID") as? NSNumber)?.uint32Value ?? 0
        guard rawID != 0 else {
            return (nil, false, .key("display.virt.create_failed"))
        }

        let rec = VirtualDisplayRecord(
            displayID: rawID,
            name: displayName,
            preset: preset,
            width: preset.width,
            height: preset.height,
            hiDPI: preset.hiDPI,
            isNativeBacked: true
        )
        lock.lock()
        virtualDisplays[rec.id] = (rec, vDisplay)
        lock.unlock()
        return (rec, true, .key("display.virt.created", [.verbatim("\(rawID)")]))
    }

    @discardableResult
    public func destroyVirtualDisplay(id: UUID) -> Bool {
        lock.lock()
        let removed = virtualDisplays.removeValue(forKey: id)
        lock.unlock()
        return removed != nil
    }

    public func destroyAllVirtualDisplays() {
        lock.lock()
        virtualDisplays.removeAll()
        lock.unlock()
    }

    // MARK: - GlobalEventTapHub Media Key (F1/F2, F10-12) Automatic Routing

    public var isMediaKeyRoutingEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return mediaKeyToken != nil
    }

    public func enableMediaKeyRouting(
        owner: String = "modiv.display",
        syncBrightness: Bool = false,
        routeDDCAudioKeys: Bool = false,
        onHUDFeedback: (@Sendable (String, Float) -> Void)? = nil
    ) {
        disableMediaKeyRouting()
        lock.lock()
        mediaKeyOwner = owner
        syncBrightnessAcrossDisplays = syncBrightness
        ddcAudioKeyRoutingEnabled = routeDDCAudioKeys
        self.onHUDFeedback = onHUDFeedback
        lock.unlock()

        let token = GlobalEventTapHub.shared.register(
            owner: owner,
            eventsOfInterest: GlobalEventTapHub.systemDefinedEventMask,
            priority: 20
        ) { [weak self] _, event in
            guard let self else { return Unmanaged.passUnretained(event) }
            return self.handleSystemDefinedKeyEvent(event)
        }

        lock.lock()
        mediaKeyToken = token
        lock.unlock()
    }

    public func disableMediaKeyRouting() {
        lock.lock()
        let token = mediaKeyToken
        mediaKeyToken = nil
        onHUDFeedback = nil
        lock.unlock()

        if let token {
            GlobalEventTapHub.shared.unregister(token: token)
        }
    }

    public func updateMediaKeyOptions(syncBrightness: Bool, routeDDCAudioKeys: Bool) {
        lock.lock()
        syncBrightnessAcrossDisplays = syncBrightness
        ddcAudioKeyRoutingEnabled = routeDDCAudioKeys
        lock.unlock()
    }

    /// 커서 좌표(CG top-left 좌표계)가 위치한 디스플레이 ID를 판별하는 순수 헬퍼.
    public static func resolveDisplayID(atCGPoint point: CGPoint, in nodes: [DisplayTopologyNode]) -> CGDirectDisplayID? {
        if let hit = nodes.first(where: { $0.frame.contains(point) }) {
            return hit.id
        }
        return nodes.first(where: { $0.isMain })?.id ?? nodes.first?.id
    }

    public static func stepBrightness(current: Float, delta: Float) -> Float {
        min(1.0, max(0.05, ((current + delta) * 100.0).rounded() / 100.0))
    }

    private func handleSystemDefinedKeyEvent(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        guard let nsEvent = NSEvent(cgEvent: cgEvent), nsEvent.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(cgEvent)
        }
        let data1 = nsEvent.data1
        let keyCode = Int32((data1 & 0xFFFF0000) >> 16)
        let keyFlags = (data1 & 0x0000FFFF)
        let keyState = (keyFlags & 0xFF00) >> 8
        let isKeyDown = (keyState == 0x0A)
        guard isKeyDown else { return Unmanaged.passUnretained(cgEvent) }

        // NX_KEYTYPE_BRIGHTNESS_UP = 2, BRIGHTNESS_DOWN = 3, SOUND_UP = 0, SOUND_DOWN = 1, MUTE = 7
        let isBrightnessKey = (keyCode == 2 || keyCode == 3)
        let isAudioKey = (keyCode == 0 || keyCode == 1 || keyCode == 7)
        guard isBrightnessKey || isAudioKey else {
            return Unmanaged.passUnretained(cgEvent)
        }

        let nodes = topologySnapshot()
        guard !nodes.isEmpty else { return Unmanaged.passUnretained(cgEvent) }

        let mainH = Double(CGDisplayPixelsHigh(CGMainDisplayID()))
        let mouseAppKit = NSEvent.mouseLocation
        let mouseCG = CGPoint(x: mouseAppKit.x, y: max(0, mainH - mouseAppKit.y))
        guard let targetID = Self.resolveDisplayID(atCGPoint: mouseCG, in: nodes),
              let targetNode = nodes.first(where: { $0.id == targetID }) else {
            return Unmanaged.passUnretained(cgEvent)
        }

        lock.lock()
        let syncAll = syncBrightnessAcrossDisplays
        let routeAudio = ddcAudioKeyRoutingEnabled
        let hud = onHUDFeedback
        lock.unlock()

        if isBrightnessKey {
            if targetNode.isBuiltIn && !syncAll {
                return Unmanaged.passUnretained(cgEvent)
            }
            let delta: Float = (keyCode == 2) ? 0.0625 : -0.0625
            let nextLevel = Self.stepBrightness(current: targetNode.brightness, delta: delta)
            let nextPct = Int((nextLevel * 100.0).rounded())
            DispatchQueue.global(qos: .userInteractive).async { [weak self] in
                guard let self else { return }
                if syncAll {
                    for node in nodes {
                        _ = self.ddc.setBrightness(nextLevel, for: node.id, allowUltraLow: true)
                        if !node.isBuiltIn {
                            DisplayBrightnessRestoreEngine.shared.recordUserBrightness(
                                nextPct,
                                for: node.id,
                                displayName: node.name,
                                isBuiltIn: false
                            )
                        }
                    }
                    hud?("All Displays", nextLevel)
                } else {
                    _ = self.ddc.setBrightness(nextLevel, for: targetNode.id, allowUltraLow: true)
                    if !targetNode.isBuiltIn {
                        DisplayBrightnessRestoreEngine.shared.recordUserBrightness(
                            nextPct,
                            for: targetNode.id,
                            displayName: targetNode.name,
                            isBuiltIn: false
                        )
                    }
                    hud?(targetNode.name, nextLevel)
                }
            }
            return nil
        }

        if isAudioKey && routeAudio && !targetNode.isBuiltIn && targetNode.supportsDDC {
            let curVol = ddc.speakerVolume(for: targetNode.id)
            let nextVol: Int
            switch keyCode {
            case 0: nextVol = min(100, curVol + 6)
            case 1: nextVol = max(0, curVol - 6)
            default: nextVol = curVol > 0 ? 0 : 50
            }
            DispatchQueue.global(qos: .userInteractive).async { [weak self] in
                guard let self else { return }
                _ = self.ddc.setSpeakerVolume(nextVol, for: targetNode.id)
                hud?("\(targetNode.name) Vol", Float(nextVol) / 100.0)
            }
            return nil
        }

        return Unmanaged.passUnretained(cgEvent)
    }

    public func estimatedMemoryBytes() -> UInt64 {
        lock.lock()
        let vCount = virtualDisplays.count
        lock.unlock()
        return UInt64(64 * 1024 + vCount * 32 * 1024)
    }

    // MARK: - Command Router (Backwards Compatible)

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "display.list":
            let items = listDisplays()
            return [
                "displays": items.map { $0.toDictionary() },
                "count": items.count
            ]
        case "display.set_brightness":
            let id = UInt32(arguments["id"] ?? "") ?? CGMainDisplayID()
            let raw = Float(arguments["brightness"] ?? "80") ?? 80
            let scalar = raw > 1.0 ? raw / 100.0 : raw
            let res = setBrightness(scalar, for: id)
            return [
                "ok": res.ok,
                "method": res.method,
                "id": Int(id),
                "brightness": Int((brightness(for: id) * 100).rounded())
            ]
        case "display.modes":
            let id = UInt32(arguments["id"] ?? "") ?? CGMainDisplayID()
            return [
                "id": Int(id),
                "modes": listModes(for: id)
            ]
        case "display.switch_input":
            let id = UInt32(arguments["id"] ?? "") ?? CGMainDisplayID()
            let raw = UInt16(arguments["source"] ?? "") ?? DisplayInputSource.usbC.rawValue
            let source = DisplayInputSource(rawValue: raw) ?? .usbC
            let res = switchInputSource(source, for: id)
            return ["ok": res.ok, "hardware": res.isHardware, "source": source.shortLabel]
        case "display.set_main":
            let id = UInt32(arguments["id"] ?? "") ?? CGMainDisplayID()
            return ["ok": setAsMainDisplay(id), "id": Int(id)]
        case "display.factory_reset":
            let id = UInt32(arguments["id"] ?? "") ?? CGMainDisplayID()
            let kindRaw = arguments["kind"] ?? "brightnessContrast"
            let kind = DDCFactoryResetKind(rawValue: kindRaw) ?? .brightnessContrast
            return ["ok": factoryReset(kind: kind, for: id), "id": Int(id), "kind": kind.rawValue]
        case "display.raw_vcp_read":
            let id = UInt32(arguments["id"] ?? "") ?? CGMainDisplayID()
            let code = UInt8(arguments["code"] ?? "16") ?? 0x10
            if let res = readRawVCP(code: code, for: id) {
                return ["ok": true, "code": Int(res.code), "current": Int(res.current), "maximum": Int(res.maximum)]
            }
            return ["ok": false, "code": Int(code)]
        default:
            return ["error": "unknown_display_command", "command": command]
        }
    }
}
