import Foundation

public enum ReleasePhase: String, Codable, Sendable, CaseIterable {
    case p0 = "P0"
    case p1 = "P1"
    case p2 = "P2"
}

public enum RuntimeKind: String, Codable, Sendable, CaseIterable {
    case nativeFlagship = "native_flagship"
    case wasm           = "wasm"
    case script         = "script"
}

public enum Capability: String, Codable, Sendable, Hashable, CaseIterable {
    case clipboardRead = "cap:clipboard.read"
    case clipboardReadWrite = "cap:clipboard.readwrite"
    case hotkeyGlobal = "cap:hotkey.global"
    case windowAccessibility = "cap:window.accessibility"
    case screenOverlay = "cap:screen.overlay"
    case menubarManage = "cap:menubar.manage"
    case pointerGesture = "cap:pointer.gesture"
    case notchSurface = "cap:notch.surface"
    case mediaNowPlaying = "cap:media.nowplaying"
    case displayDDC = "cap:display.ddc"
    case displayVirtual = "cap:display.virtual"
    case audioProcessTap = "cap:audio.processtap"
    case audioDevice = "cap:audio.device"
    case systemAppearance = "cap:system.appearance"
    case bluetoothConnect = "cap:bluetooth.connect"
    case schedulerCron = "cap:scheduler.cron"
    case powerAssertion = "cap:power.assertion"
    case powerSMC = "cap:power.smc"
    case screenCapture = "cap:screen.capture"
    case visionOCR = "cap:vision.ocr"
    case mediaTranscode = "cap:media.transcode"
    case telemetryRead = "cap:telemetry.read"
    case inputEventTap = "cap:input.eventtap"
    case inputIMESwitch = "cap:input.imeswitch"
    case fsLibraryAudit = "cap:fs.library_audit"
    case cliStatusProbe = "cap:cli.status_probe"
    case keychainScoped = "cap:keychain.scoped"
    case netHTTPS = "cap:net.https"
    case processPortInspect = "cap:process.port_inspect"
    case processSignalOwn = "cap:process.signal_own"
    case calendarRead = "cap:calendar.read"
    case cameraEphemeralPreview = "cap:camera.ephemeral_preview"
    case netLANDiscovery = "cap:net.lan_discovery"
    case urlHandler = "cap:url.handler"
    case screenColorPick = "cap:screen.colorpick"

    public var displayName: String {
        switch self {
        case .clipboardRead: return "클립보드 읽기"
        case .clipboardReadWrite: return "클립보드 읽기/쓰기"
        case .hotkeyGlobal: return "전역 단축키"
        case .windowAccessibility: return "손쉬운 사용(창 제어)"
        case .screenOverlay: return "화면 오버레이"
        case .menubarManage: return "메뉴바 아이콘 관리"
        case .pointerGesture: return "포인터 제스처"
        case .notchSurface: return "노치 선반 서피스"
        case .mediaNowPlaying: return "미디어 재생 정보"
        case .displayDDC: return "외장 모니터 DDC/CI"
        case .displayVirtual: return "가상 HiDPI 디스플레이"
        case .audioProcessTap: return "앱별 시스템 오디오 탭"
        case .audioDevice: return "오디오 출력 장치 제어"
        case .systemAppearance: return "시스템 외관 전환"
        case .bluetoothConnect: return "블루투스 장치 연결"
        case .schedulerCron: return "로컬 스케줄러"
        case .powerAssertion: return "절전 방지 어설션"
        case .powerSMC: return "배터리 SMC 제어"
        case .screenCapture: return "화면 캡처"
        case .visionOCR: return "온디바이스 OCR"
        case .mediaTranscode: return "미디어 압축"
        case .telemetryRead: return "시스템 텔레메트리 읽기"
        case .inputEventTap: return "입력 이벤트 탭"
        case .inputIMESwitch: return "입력 소스 자동 전환"
        case .fsLibraryAudit: return "선택 폴더 라이브러리 감사"
        case .cliStatusProbe: return "로컬 CLI 상태 조회"
        case .keychainScoped: return "격리 키체인 접근"
        case .netHTTPS: return "허용 도메인 HTTPS"
        case .processPortInspect: return "로컬 포트 조회"
        case .processSignalOwn: return "사용자 프로세스 종료"
        case .calendarRead: return "캘린더 일정 읽기"
        case .cameraEphemeralPreview: return "임시 웹캠 프리뷰"
        case .netLANDiscovery: return "로컬 네트워크 탐색"
        case .urlHandler: return "링크 라우팅"
        case .screenColorPick: return "화면 색상 추출"
        }
    }
}

public struct NetworkPolicy: Codable, Sendable, Equatable {
    public let allowOutbound: Bool
    public let allowedDomains: [String]
    public let blockPrivateRanges: Bool
    public let maxResponseBytes: Int

    public init(
        allowOutbound: Bool = false,
        allowedDomains: [String] = [],
        blockPrivateRanges: Bool = true,
        maxResponseBytes: Int = 1_048_576
    ) {
        self.allowOutbound = allowOutbound
        self.allowedDomains = allowedDomains
        self.blockPrivateRanges = blockPrivateRanges
        self.maxResponseBytes = maxResponseBytes
    }

    public static let offline = NetworkPolicy(allowOutbound: false, allowedDomains: [], blockPrivateRanges: true, maxResponseBytes: 0)
}

public struct ResourceLimits: Codable, Sendable, Equatable {
    public let maxMemoryBytes: Int
    public let maxFuelPerCall: UInt64
    public let deadlineMs: Int

    public init(
        maxMemoryBytes: Int = 16 * 1024 * 1024,
        maxFuelPerCall: UInt64 = 5_000_000,
        deadlineMs: Int = 500
    ) {
        self.maxMemoryBytes = maxMemoryBytes
        self.maxFuelPerCall = maxFuelPerCall
        self.deadlineMs = deadlineMs
    }

    public static let standard = ResourceLimits()
    public static let media = ResourceLimits(maxMemoryBytes: 64 * 1024 * 1024, maxFuelPerCall: 20_000_000, deadlineMs: 500)
}

public enum SurfaceKind: String, Codable, Sendable, Hashable, CaseIterable {
    case menubarPill = "menubar_pill"
    case notchShelf = "notch_shelf"
    case commandBar = "command_bar"
    case hubCard = "hub_card"
    case hud = "hud"
}

public enum PreferenceFieldType: String, Codable, Sendable {
    case boolean
    case select
    case text
    case hotkey
    case secret
}

public struct PreferenceField: Codable, Sendable, Equatable, Identifiable {
    public let key: String
    public let label: String
    public let type: PreferenceFieldType
    public let defaultValue: String
    public let options: [String]

    public var id: String { key }

    public init(
        key: String,
        label: String,
        type: PreferenceFieldType,
        defaultValue: String,
        options: [String] = []
    ) {
        self.key = key
        self.label = label
        self.type = type
        self.defaultValue = defaultValue
        self.options = options
    }
}

public struct SafetyScorecard: Codable, Sendable, Equatable {
    public let grade: String
    public let offlineOnly: Bool
    public let zeroResidueVerified: Bool
    public let reproducibleBuild: Bool
    public let memoryBudgetMB: Int
    public let summary: String

    /// A missing assessment carries no measured security properties.
    public static func unknown(memoryBudgetMB: Int = 0) -> SafetyScorecard {
        SafetyScorecard(grade: "unknown", offlineOnly: false, zeroResidueVerified: false,
                        reproducibleBuild: false, memoryBudgetMB: memoryBudgetMB, summary: "")
    }

    private enum CodingKeys: String, CodingKey {
        case grade, offlineOnly, zeroResidueVerified, reproducibleBuild, memoryBudgetMB, summary
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let budget = try c.decodeIfPresent(Int.self, forKey: .memoryBudgetMB) ?? 0
        guard let grade = try c.decodeIfPresent(String.self, forKey: .grade),
              let offline = try c.decodeIfPresent(Bool.self, forKey: .offlineOnly),
              let residue = try c.decodeIfPresent(Bool.self, forKey: .zeroResidueVerified),
              let reproducible = try c.decodeIfPresent(Bool.self, forKey: .reproducibleBuild),
              let summary = try c.decodeIfPresent(String.self, forKey: .summary),
              c.contains(.memoryBudgetMB) else {
            self = .unknown(memoryBudgetMB: budget)
            return
        }
        self.init(grade: grade, offlineOnly: offline, zeroResidueVerified: residue,
                  reproducibleBuild: reproducible, memoryBudgetMB: budget, summary: summary)
    }

    public init(
        grade: String,
        offlineOnly: Bool,
        zeroResidueVerified: Bool,
        reproducibleBuild: Bool,
        memoryBudgetMB: Int,
        summary: String
    ) {
        self.grade = grade
        self.offlineOnly = offlineOnly
        self.zeroResidueVerified = zeroResidueVerified
        self.reproducibleBuild = reproducibleBuild
        self.memoryBudgetMB = memoryBudgetMB
        self.summary = summary
    }
}

public struct ModivManifest: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let subtitle: String
    public let version: String
    public let author: String
    public let category: String
    public let tags: [String]
    public let downloads: Int
    public let runtimeKind: RuntimeKind
    public let signatureHex: String
    public let publicKeyHex: String
    public let iconSymbol: String
    public let phase: ReleasePhase
    public let bundledInstallable: Bool
    public let sha256Pin: String
    public let capabilities: [Capability]
    public let networkPolicy: NetworkPolicy
    public let resourceLimits: ResourceLimits
    public let surfaces: [SurfaceKind]
    public let preferences: [PreferenceField]
    public let scorecard: SafetyScorecard
    public let replacesApps: [String]
    public let annualSavingsUSD: Int?
    public let replacesOSS: [String]?

    enum CodingKeys: String, CodingKey {
        case id, name, subtitle, version, author, category, tags, downloads
        case runtimeKind = "runtime_kind"
        case signatureHex = "signature_hex"
        case publicKeyHex = "public_key_hex"
        case iconSymbol = "icon_symbol"
        case phase
        case bundledInstallable = "bundled_installable"
        case sha256Pin = "sha256_pin"
        case capabilities
        case networkPolicy = "network_policy"
        case resourceLimits = "resource_limits"
        case surfaces, preferences, scorecard
        case replacesApps = "replaces_apps"
        case annualSavingsUSD = "annual_savings_usd"
        case replacesOSS = "replaces_oss"
    }

    public init(
        id: String,
        name: String,
        subtitle: String,
        version: String,
        author: String = "Modiv Official",
        category: String = "생산성",
        tags: [String] = [],
        downloads: Int = 0,
        runtimeKind: RuntimeKind = .wasm,
        signatureHex: String = "",
        publicKeyHex: String = "",
        iconSymbol: String,
        phase: ReleasePhase,
        bundledInstallable: Bool = false,
        sha256Pin: String = "",
        capabilities: [Capability],
        networkPolicy: NetworkPolicy = .offline,
        resourceLimits: ResourceLimits = .standard,
        surfaces: [SurfaceKind],
        preferences: [PreferenceField] = [],
        scorecard: SafetyScorecard,
        replacesApps: [String],
        annualSavingsUSD: Int? = nil,
        replacesOSS: [String]? = nil
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.version = version
        self.author = author
        self.category = category
        self.tags = tags
        self.downloads = downloads
        self.runtimeKind = runtimeKind
        self.signatureHex = signatureHex
        self.publicKeyHex = publicKeyHex
        self.iconSymbol = iconSymbol
        self.phase = phase
        self.bundledInstallable = bundledInstallable
        self.sha256Pin = sha256Pin
        self.capabilities = capabilities
        self.networkPolicy = networkPolicy
        self.resourceLimits = resourceLimits
        self.surfaces = surfaces
        self.preferences = preferences
        self.scorecard = scorecard
        self.replacesApps = replacesApps
        self.annualSavingsUSD = annualSavingsUSD
        self.replacesOSS = replacesOSS
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        subtitle = try c.decode(String.self, forKey: .subtitle)
        version = try c.decode(String.self, forKey: .version)
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? "Modiv Official"
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "생산성"
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        downloads = try c.decodeIfPresent(Int.self, forKey: .downloads) ?? 0
        runtimeKind = try c.decodeIfPresent(RuntimeKind.self, forKey: .runtimeKind) ?? .wasm
        signatureHex = try c.decodeIfPresent(String.self, forKey: .signatureHex) ?? ""
        publicKeyHex = try c.decodeIfPresent(String.self, forKey: .publicKeyHex) ?? ""
        iconSymbol = try c.decode(String.self, forKey: .iconSymbol)
        phase = try c.decodeIfPresent(ReleasePhase.self, forKey: .phase) ?? .p0
        bundledInstallable = try c.decodeIfPresent(Bool.self, forKey: .bundledInstallable) ?? false
        sha256Pin = try c.decodeIfPresent(String.self, forKey: .sha256Pin) ?? ""
        capabilities = try c.decodeIfPresent([Capability].self, forKey: .capabilities) ?? []
        networkPolicy = try c.decodeIfPresent(NetworkPolicy.self, forKey: .networkPolicy) ?? .offline
        resourceLimits = try c.decodeIfPresent(ResourceLimits.self, forKey: .resourceLimits) ?? .standard
        surfaces = try c.decodeIfPresent([SurfaceKind].self, forKey: .surfaces) ?? [.commandBar]
        preferences = try c.decodeIfPresent([PreferenceField].self, forKey: .preferences) ?? []
        scorecard = try c.decodeIfPresent(SafetyScorecard.self, forKey: .scorecard) ?? .unknown()
        replacesApps = try c.decodeIfPresent([String].self, forKey: .replacesApps) ?? []
        annualSavingsUSD = try c.decodeIfPresent(Int.self, forKey: .annualSavingsUSD)
        replacesOSS = try c.decodeIfPresent([String].self, forKey: .replacesOSS)
    }

    public func isValid() -> Bool {
        let idPattern = #"^[a-z0-9]+(\.[a-z0-9_-]+)+$"#
        guard id.range(of: idPattern, options: .regularExpression) != nil else { return false }
        guard !name.isEmpty, !version.isEmpty, !surfaces.isEmpty else { return false }
        guard resourceLimits.maxMemoryBytes > 0 && resourceLimits.maxMemoryBytes <= 64 * 1024 * 1024 else { return false }
        guard resourceLimits.deadlineMs > 0 && resourceLimits.deadlineMs <= 5_000 else { return false }
        if !networkPolicy.allowOutbound && !networkPolicy.allowedDomains.isEmpty { return false }
        return true
    }

    public func toRuntimeManifestJSON() throws -> String {
        let payload: [String: Any] = [
            "id": id,
            "name": name,
            "version": version,
            "sha256_pin": sha256Pin,
            "capabilities": capabilities.map(\.rawValue),
            "resource_limits": [
                "max_memory_bytes": resourceLimits.maxMemoryBytes,
                "max_fuel_per_call": resourceLimits.maxFuelPerCall,
                "deadline_ms": resourceLimits.deadlineMs
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}
