import Foundation

public struct FlagshipPack: Identifiable, Sendable, Equatable {
    public let id: String
    public let titleKo: String
    public let titleEn: String
    public let subtitleKo: String
    public let subtitleEn: String
    public let iconSymbol: String
    public let categoryHint: String
    public let moduleIDs: [String]

    public init(
        id: String,
        titleKo: String,
        titleEn: String,
        subtitleKo: String,
        subtitleEn: String,
        iconSymbol: String,
        categoryHint: String,
        moduleIDs: [String]
    ) {
        self.id = id
        self.titleKo = titleKo
        self.titleEn = titleEn
        self.subtitleKo = subtitleKo
        self.subtitleEn = subtitleEn
        self.iconSymbol = iconSymbol
        self.categoryHint = categoryHint
        self.moduleIDs = moduleIDs
    }
}

/// 공식 네이티브 플래그십 스튜디오 12종 정본 카탈로그.
/// 모든 항목은 `RuntimeKind.nativeFlagship`, 0-Byte 볼트 격리, 가짜 다운로드 0건 계약을 따른다.
public enum FlagshipCatalog {
    public static let clipboardID = "modiv.clipboard"
    public static let statsID = "modiv.stats"
    public static let cleanerID = "modiv.cleaner"
    public static let captureID = "modiv.capture"
    public static let shelfID = "modiv.shelf"
    public static let displayID = "modiv.display"
    public static let audioID = "modiv.audio"
    public static let powerID = "modiv.power"
    public static let windowID = "modiv.window"
    public static let meetingID = "modiv.meeting"
    public static let inputID = "modiv.input"
    public static let devportsID = "modiv.devports"
    public static let mxMouseID = "modiv.mxmouse"
    // Wave 1-4 Global Flagships (#14 ~ #26)
    public static let autoFolderID = "modiv.autofolder"
    public static let expanderID = "modiv.expander"
    public static let soulverID = "modiv.soulver"
    public static let presenterID = "modiv.presenter"
    public static let wellnessID = "modiv.wellness"
    public static let timeTrackID = "modiv.timetrack"
    public static let netGuardID = "modiv.netguard"
    public static let linkRouterID = "modiv.linkrouter"
    public static let pdfStudioID = "modiv.pdfstudio"
    public static let mediaConvID = "modiv.mediaconv"
    public static let popActionsID = "modiv.popactions"
    public static let voiceNoteID = "modiv.voicenote"
    public static let dialogJumpID = "modiv.dialogjump"

    /// 신규 설치(v4) 시 유휴 RAM 25 MB SLA를 지키며 즉각 가치를 제공하는 기본 3종.
    public static let defaultBootstrapIDs: [String] = [
        statsID,
        windowID
    ]

    /// 3대 플래그십 추천 팩 (HomeView 원클릭 설치용).
    public static let recommendedPacks: [FlagshipPack] = [
        FlagshipPack(
            id: "mac_core",
            titleKo: "Mac 필수 코어 4종",
            titleEn: "Mac Core 4",
            subtitleKo: "클립보드 프로 · 시스템 모니터 · 윈도우 스위처 · 노치 선반",
            subtitleEn: "Clipboard Pro, Stats Pro, Window Studio & Notch Shelf",
            iconSymbol: "star.fill",
            categoryHint: "생산성",
            moduleIDs: [clipboardID, statsID, windowID, shelfID]
        ),
        FlagshipPack(
            id: "hardware_media",
            titleKo: "하드웨어·미디어 프로 5종",
            titleEn: "Hardware & Media 5",
            subtitleKo: "MX 마우스 프로 · 디스플레이 DDC · 오디오 믹서 · 배터리 가드 · 캡처·OCR",
            subtitleEn: "MX Mouse Pro, Display DDC, Audio Mixer, Battery Guard & Capture OCR",
            iconSymbol: "slider.horizontal.3",
            categoryHint: "하드웨어",
            moduleIDs: [mxMouseID, displayID, audioID, powerID, captureID]
        ),
        FlagshipPack(
            id: "work_dev",
            titleKo: "업무·개발 파워 4종",
            titleEn: "Work & Dev Power 4",
            subtitleKo: "Mac 클리너·디스크 맵 · 캘린더·미팅 · 한영·마우스 · 로컬 포트·Docker",
            subtitleEn: "Cleaner Disk Map, Calendar Focus, Input Precision & DevOps Hub",
            iconSymbol: "chevron.left.forwardslash.chevron.right",
            categoryHint: "개발자",
            moduleIDs: [cleanerID, meetingID, inputID, devportsID]
        ),
        FlagshipPack(
            id: "automation_pro",
            titleKo: "생산성·자동화 프로 6종",
            titleEn: "Automation & Workflow 6",
            subtitleKo: "오토 폴더 · 텍스트 확장 · 자연어 계산 · 링크 라우터 · 팝업 액션 · 대화상자 점프",
            subtitleEn: "Auto Folder, Expander, Smart Calc, Link Router, Pop Actions & Dialog Jump",
            iconSymbol: "wand.and.stars",
            categoryHint: "생산성",
            moduleIDs: [autoFolderID, expanderID, soulverID, linkRouterID, popActionsID, dialogJumpID]
        ),
        FlagshipPack(
            id: "creator_security",
            titleKo: "발표·음성·미디어·보안 7종",
            titleEn: "Creator, Voice & Security 7",
            subtitleKo: "집중 디밍 · 미러·타건음 · 타임 트래커 · 보안 가드 · PDF · 아카이브 · 음성 자막",
            subtitleEn: "Presenter, Wellness, Time Tracker, NetGuard, PDF, Media & VoiceNote",
            iconSymbol: "shield.lefthalf.filled",
            categoryHint: "보안",
            moduleIDs: [presenterID, wellnessID, timeTrackID, netGuardID, pdfStudioID, mediaConvID, voiceNoteID]
        )
    ]

    /// 철거된 구 토이 48종 + 이전 폐기 5종 = 총 53종 자동 0-Byte 마이그레이션 대상 ID.
    public static let retired48IDs: Set<String> = [
        // Official 통폐합·제거 4종
        "modiv.menubar", "modiv.toggles", "modiv.transfer", "modiv.aiquota",
        // Starter 토이 4종
        "modiv.devforge", "modiv.pomodoro", "modiv.colorlab", "modiv.quicknotes",
        // Catalog Developer 10종
        "modiv.jwt", "modiv.regex", "modiv.cron", "modiv.httpstatus", "modiv.hashlab",
        "modiv.sqlformat", "modiv.diffcheck", "modiv.chmod", "modiv.ipsubnet", "modiv.envmask",
        // Catalog Productivity 10종
        "modiv.wordcount", "modiv.caseconv", "modiv.snippets", "modiv.worldclock", "modiv.countdown",
        "modiv.stopwatch", "modiv.quickcalc", "modiv.unitconv", "modiv.markdown", "modiv.lineclean",
        // Catalog Design/Media 10종
        "modiv.sfsymbols", "modiv.pxrem", "modiv.aspect", "modiv.palette", "modiv.gradient",
        "modiv.shadowlab", "modiv.svgclean", "modiv.lorem", "modiv.screensize", "modiv.fontscale",
        // Catalog Security/System 10종
        "modiv.passgen", "modiv.totp", "modiv.yamljson", "modiv.slugify", "modiv.timecalc",
        "modiv.bandwidth", "modiv.macshortcuts", "modiv.gitcheat", "modiv.dockerpad", "modiv.devurls",
        // 구 레거시 5종
        "modiv.sysinfo", "modiv.contrast", "modiv.urlencode", "modiv.uuidbatch", "modiv.timestamp"
    ]

    /// 구 모듈에서 신 플래그십으로 기능 이관되는 자동 마이그레이션 매핑.
    public static let migrationMap: [String: String] = [
        "modiv.menubar": shelfID,
        "modiv.transfer": shelfID,
        "modiv.pomodoro": meetingID,
        "modiv.sysinfo": statsID
    ]

    public static let clipboardManifest = ModivManifest(
        id: clipboardID,
        name: "클립보드 프로",
        subtitle: "멀티 UTI 핀보드, FTS5 즉시 검색, 이미지 Vision OCR 및 Pure Paste",
        version: "3.0.0",
        author: "Modiv Official",
        category: "생산성",
        tags: ["clipboard", "paste", "maccy", "ocr", "pure-paste", "클립보드"],
        downloads: 0,
        runtimeKind: .nativeFlagship,
        iconSymbol: "doc.on.clipboard",
        phase: .p0,
        bundledInstallable: true,
        capabilities: [.clipboardReadWrite, .hotkeyGlobal, .visionOCR],
        networkPolicy: .offline,
        resourceLimits: .standard,
        surfaces: [.menubarPill, .commandBar, .hubCard],
        preferences: [
            PreferenceField(key: "pure_paste", label: "서식 제거 순수 붙여넣기", type: .boolean, defaultValue: "true"),
            PreferenceField(key: "strip_utm", label: "URL 추적 파라미터 자동 제거", type: .boolean, defaultValue: "true"),
            PreferenceField(key: "retention_days", label: "보관 기간(일)", type: .select, defaultValue: "30", options: ["7", "30", "90", "365"])
        ],
        scorecard: SafetyScorecard.unknown(memoryBudgetMB: 16),
        replacesApps: ["Paste", "Pure Paste"],
        annualSavingsUSD: 30,
        replacesOSS: ["Maccy"]
    )

    public static let all: [ModivManifest] = [
        clipboardManifest,
        ModivManifest(
            id: statsID,
            name: "시스템 모니터 프로",
            subtitle: "Apple Silicon P/E 코어, 전력(W)·온도·팬, 네트워크·SSD 및 마이크·웹캠 프라이버시",
            version: "3.0.0",
            author: "Modiv Official",
            category: "시스템",
            tags: ["stats", "cpu", "ram", "temperature", "power", "privacy", "모니터"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "gauge.with.dots.needle.33percent",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.telemetryRead, .processSignalOwn, .audioDevice],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 16),
            replacesApps: ["iStat Menus 7", "TG Pro"],
            annualSavingsUSD: 22,
            replacesOSS: ["Stats", "macmon", "OverSight"]
        ),
        ModivManifest(
            id: cleanerID,
            name: "Mac 클리너·디스크 맵",
            subtitle: "60fps 방사형 Sunburst 디스크 맵, 휴지통 Sentinel, 개발자 캐시 및 앱 업데이트",
            version: "3.0.0",
            author: "Modiv Official",
            category: "시스템",
            tags: ["cleaner", "disk", "sunburst", "uninstall", "cache", "클리너"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "trash.slash",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.fsLibraryAudit],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.hubCard, .hud],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 16),
            replacesApps: ["CleanMyMac", "DaisyDisk"],
            annualSavingsUSD: 50,
            replacesOSS: ["Mole", "Pearcleaner", "Latest", "DevCleaner"]
        ),
        ModivManifest(
            id: captureID,
            name: "캡처·Vision OCR·최적화",
            subtitle: "ScreenCaptureKit 캡처·주석·핀 고정, 온디바이스 OCR·스포이드, 자동 미디어 압축",
            version: "3.0.0",
            author: "Modiv Official",
            category: "미디어",
            tags: ["screenshot", "ocr", "annotate", "compress", "color", "캡처"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "viewfinder",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.screenCapture, .visionOCR, .mediaTranscode, .screenColorPick, .clipboardReadWrite],
            networkPolicy: .offline,
            resourceLimits: .media,
            surfaces: [.commandBar, .hud, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 64),
            replacesApps: ["CleanShot X", "TextSniper", "Clop"],
            annualSavingsUSD: 61,
            replacesOSS: ["Shottr", "ImageOptim", "Gifski"]
        ),
        ModivManifest(
            id: shelfID,
            name: "파일 선반·노치 허브",
            subtitle: "드래그 흔들기 선반, 노치 Dynamic Island 미디어·HUD, LAN 공유 및 메뉴바 정리",
            version: "3.0.0",
            author: "Modiv Official",
            category: "생산성",
            tags: ["shelf", "notch", "dropover", "menubar", "lan", "선반", "노치"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "tray.and.arrow.down",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.pointerGesture, .notchSurface, .mediaNowPlaying, .menubarManage, .netLANDiscovery],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.notchShelf, .menubarPill, .hud, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 16),
            replacesApps: ["Dropover", "Yoink", "Alcove", "Bartender"],
            annualSavingsUSD: 48,
            replacesOSS: ["BoringNotch", "Ice", "Hidden Bar"]
        ),
        ModivManifest(
            id: displayID,
            name: "디스플레이 DDC 프로",
            subtitle: "외장 모니터 DDC/CI 밝기·명암·입력 전환, 미디어 키 라우팅, HiDPI 및 가상 화면",
            version: "3.0.0",
            author: "Modiv Official",
            category: "하드웨어",
            tags: ["display", "ddc", "brightness", "hidpi", "monitor", "모니터"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "display.2",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.displayDDC, .displayVirtual, .inputEventTap],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .hud, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 16),
            replacesApps: ["BetterDisplay Pro"],
            annualSavingsUSD: 22,
            replacesOSS: ["MonitorControl", "BetterDisplay"]
        ),
        ModivManifest(
            id: audioID,
            name: "오디오 믹서·에어팟 가드",
            subtitle: "CoreAudio ProcessTap 앱별 볼륨·VU 미터, 10밴드 EQ 및 블루투스 마이크 고정",
            version: "3.0.0",
            author: "Modiv Official",
            category: "오디오",
            tags: ["audio", "mixer", "eq", "airpods", "bluetooth", "오디오"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "slider.vertical.3",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.audioProcessTap, .audioDevice, .bluetoothConnect],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .hud, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 16),
            replacesApps: ["SoundSource", "ToothFairy"],
            annualSavingsUSD: 56,
            replacesOSS: ["CoreAudio ProcessTap"]
        ),
        ModivManifest(
            id: powerID,
            name: "배터리 가드·전력 프로",
            subtitle: "실시간 Power Flow(W), 충전 상한·세일링 보호, 조건부 스마트 잠자기 방지",
            version: "3.0.0",
            author: "Modiv Official",
            category: "하드웨어",
            tags: ["battery", "power", "aldente", "awake", "thermal", "배터리"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "battery.75percent",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.powerAssertion, .powerSMC, .telemetryRead],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 16),
            replacesApps: ["AlDente Pro", "Lungo"],
            annualSavingsUSD: 19,
            replacesOSS: ["AlDente", "battery", "Amphetamine"]
        ),
        ModivManifest(
            id: windowID,
            name: "윈도우·라이브 스위처",
            subtitle: "AltTab 라이브 창 썸네일, Loop 래디얼 메뉴, 20종 스냅·간격 및 워크스페이스 복원",
            version: "3.0.0",
            author: "Modiv Official",
            category: "창 관리",
            tags: ["window", "snap", "alttab", "loop", "workspace", "창관리"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "macwindow.on.rectangle",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.windowAccessibility, .hotkeyGlobal, .screenOverlay, .inputEventTap],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.commandBar, .hud, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 16),
            replacesApps: ["Rectangle Pro"],
            annualSavingsUSD: 10,
            replacesOSS: ["Rectangle", "AeroSpace", "AltTab", "Loop"]
        ),
        ModivManifest(
            id: meetingID,
            name: "캘린더·미팅·집중 스튜디오",
            subtitle: "50종 화상회의 원클릭 참가, 1분 전 알림, 타임존 슬라이더, 포모도로·DSP 사운드스케이프",
            version: "3.0.0",
            author: "Modiv Official",
            category: "협업",
            tags: ["calendar", "meeting", "pomodoro", "focus", "soundscape", "캘린더"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "calendar.badge.clock",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.calendarRead, .schedulerCron, .audioDevice],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .hud, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 16),
            replacesApps: ["Dato", "Session Pro", "Endel"],
            annualSavingsUSD: 108,
            replacesOSS: ["MeetingBar", "Itsycal"]
        ),
        ModivManifest(
            id: inputID,
            name: "한영 입력·마우스 정밀 제어",
            subtitle: "앱·URL별 한영 자동 전환, 커서 옆 0.8초 배지, 외장 마우스 휠 반전·관성 스크롤",
            version: "3.0.0",
            author: "Modiv Official",
            category: "입력",
            tags: ["input", "ime", "mouse", "scroll", "korean", "한영", "마우스"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "computermouse",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.inputEventTap, .inputIMESwitch, .pointerGesture, .screenOverlay],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .hud, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 16),
            replacesApps: ["BetterMouse"],
            annualSavingsUSD: 8,
            replacesOSS: ["Mos", "Mac Mouse Fix", "LinearMouse", "Input Source Pro"]
        ),
        ModivManifest(
            id: devportsID,
            name: "로컬 포트·Docker·Git 허브",
            subtitle: "libproc 네이티브 포트·Git 컨텍스트, Docker/OrbStack UDS, Homebrew 서비스 및 소켓 감시",
            version: "3.0.0",
            author: "Modiv Official",
            category: "개발자",
            tags: ["ports", "docker", "orbstack", "homebrew", "git", "개발"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "network",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.processPortInspect, .processSignalOwn, .cliStatusProbe],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .commandBar, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 16),
            replacesApps: ["PortKiller"],
            annualSavingsUSD: 15,
            replacesOSS: ["Sloth", "LuLu", "OrbStack", "Homebrew Services"]
        ),
        ModivManifest(
            id: mxMouseID,
            name: "MX 마우스 프로 · Logi 대체",
            subtitle: "MX Master 3/3S HID++ 2.0 하드웨어 DPI, MagSpeed SmartShift, 5방향 엄지 제스처 및 앱별 프로필",
            version: "3.0.0",
            author: "Modiv Official",
            category: "하드웨어",
            tags: ["mx", "master", "logi", "logitech", "hid++", "dpi", "smartshift", "mouse", "마우스", "로지텍"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "computermouse.fill",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.inputEventTap, .pointerGesture, .hotkeyGlobal, .telemetryRead],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 8),
            replacesApps: ["Logi Options+", "SteerMouse", "BetterMouse"],
            annualSavingsUSD: 30,
            replacesOSS: ["LinearMouse", "Mac Mouse Fix", "Mos", "logiops"]
        ),
        ModivManifest(
            id: autoFolderID,
            name: "오토 폴더 · 일괄 리네임",
            subtitle: "FSEvents 규칙 기반 폴더 자동 정리, 정규식·날짜·시퀀스 대량 리네임 및 원클릭 롤백",
            version: "3.0.0",
            author: "Modiv Official",
            category: "생산성",
            tags: ["hazel", "folder", "rename", "automation", "폴더", "리네임"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "folder.badge.gearshape",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.fsLibraryAudit],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 16),
            replacesApps: ["Hazel", "A Better Finder Rename"],
            annualSavingsUSD: 70,
            replacesOSS: ["Transnomino"]
        ),
        ModivManifest(
            id: expanderID,
            name: "텍스트 확장 · 스니펫 프로",
            subtitle: "키워드 트리거 즉시 확장, 동적 날짜·클립보드·커서 매크로 및 Espanso YAML 호환",
            version: "3.0.0",
            author: "Modiv Official",
            category: "생산성",
            tags: ["textexpander", "espanso", "snippet", "macro", "스니펫", "확장"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "text.cursor",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.inputEventTap, .clipboardReadWrite],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .commandBar, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 12),
            replacesApps: ["TextExpander", "Typinator"],
            annualSavingsUSD: 40,
            replacesOSS: ["Espanso"]
        ),
        ModivManifest(
            id: soulverID,
            name: "자연어 스마트 계산 노트",
            subtitle: "변수·줄 참조·퍼센트 할인·평수/단위·오프라인 환율·날짜를 노트처럼 실시간 계산",
            version: "3.0.0",
            author: "Modiv Official",
            category: "생산성",
            tags: ["soulver", "numi", "calculator", "currency", "unit", "계산기", "환율"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "function",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.clipboardReadWrite],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .commandBar, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 12),
            replacesApps: ["Soulver 3", "Calca"],
            annualSavingsUSD: 35,
            replacesOSS: ["Numi"]
        ),
        ModivManifest(
            id: presenterID,
            name: "집중 디밍 · 발표 · 키캐스터",
            subtitle: "HazeOver 배경 집중 디밍, KeyCastr 단축키 HUD 오버레이 및 Presentify 화면 판서",
            version: "3.0.0",
            author: "Modiv Official",
            category: "미디어",
            tags: ["hazeover", "presentify", "keycastr", "presentation", "발표", "디밍"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "sparkles.tv",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.screenOverlay, .inputEventTap],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .hud, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 16),
            replacesApps: ["HazeOver", "Presentify", "Keystroke Pro"],
            annualSavingsUSD: 45,
            replacesOSS: ["KeyCastr"]
        ),
        ModivManifest(
            id: wellnessID,
            name: "웹캠 미러 · 눈 휴식 · 타건음",
            subtitle: "즉석 웹캠 거울, 20-20-20 눈 휴식 가드 및 0 MB 온디바이스 기계식 타건음 DSP",
            version: "3.0.0",
            author: "Modiv Official",
            category: "협업",
            tags: ["handmirror", "lookaway", "klack", "webcam", "keyboard", "미러", "타건음"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "camera.viewfinder",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.cameraEphemeralPreview, .audioDevice, .inputEventTap],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .hud, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 16),
            replacesApps: ["Hand Mirror", "LookAway", "Klack"],
            annualSavingsUSD: 26,
            replacesOSS: ["Time Out"]
        ),
        ModivManifest(
            id: timeTrackID,
            name: "자동 타임 트래커 · 집중 분석",
            subtitle: "전면 앱 자동 시간 추적, 유휴 절단, 집중 점수 분석 및 CSV 리포트",
            version: "3.0.0",
            author: "Modiv Official",
            category: "생산성",
            tags: ["timing", "activitywatch", "timetrack", "focus", "시간추적", "집중"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "chart.pie.fill",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.telemetryRead, .schedulerCron],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 12),
            replacesApps: ["Timing", "Rize"],
            annualSavingsUSD: 108,
            replacesOSS: ["ActivityWatch"]
        ),
        ModivManifest(
            id: netGuardID,
            name: "네트워크 · 보안 감사 가드",
            subtitle: "프로세스별 외부 소켓 감시, LaunchAgent 코드 서명 감사 및 CoreWLAN Wi-Fi SNR 진단",
            version: "3.0.0",
            author: "Modiv Official",
            category: "보안",
            tags: ["littlesnitch", "lulu", "knockknock", "wifi", "security", "보안", "네트워크"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "shield.lefthalf.filled",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.processPortInspect, .fsLibraryAudit, .telemetryRead],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 16),
            replacesApps: ["Little Snitch", "WiFi Explorer", "TripMode"],
            annualSavingsUSD: 96,
            replacesOSS: ["LuLu", "KnockKnock", "BlockBlock"]
        ),
        ModivManifest(
            id: linkRouterID,
            name: "스마트 링크 · 브라우저 라우터",
            subtitle: "도메인·정규식별 브라우저 자동 분기 및 30종 이상 URL 추적 파라미터 자동 세탁",
            version: "3.0.0",
            author: "Modiv Official",
            category: "생산성",
            tags: ["velja", "openin", "choosy", "browser", "link", "링크", "브라우저"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "arrow.triangle.branch",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.urlHandler, .clipboardReadWrite],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 12),
            replacesApps: ["OpenIn", "Choosy"],
            annualSavingsUSD: 22,
            replacesOSS: ["Velja", "Finicky"]
        ),
        ModivManifest(
            id: pdfStudioID,
            name: "PDF 프로 · 병합·압축·변환",
            subtitle: "PDFKit 온디바이스 병합·페이지 추출·회전·72~200 DPI 초경량 압축·AES 암호화",
            version: "3.0.0",
            author: "Modiv Official",
            category: "미디어",
            tags: ["pdf", "pdfsqueezer", "pdfexpert", "pdfgear", "compress", "merge", "문서"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "doc.richtext.fill",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.mediaTranscode],
            networkPolicy: .offline,
            resourceLimits: .media,
            surfaces: [.menubarPill, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 64),
            replacesApps: ["PDF Squeezer", "PDF Expert"],
            annualSavingsUSD: 90,
            replacesOSS: ["PDFgear"]
        ),
        ModivManifest(
            id: mediaConvID,
            name: "미디어 변환 · 클린 아카이브",
            subtitle: "이미지 포맷 변환·EXIF 제거, .DS_Store 제외 클린 ZIP·Zip-Slip 차단 및 Mac 슈퍼차지",
            version: "3.0.0",
            author: "Modiv Official",
            category: "미디어",
            tags: ["permute", "keka", "betterzip", "supercharge", "archive", "zip", "변환", "압축"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "arrow.2.squarepath",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.mediaTranscode, .fsLibraryAudit],
            networkPolicy: .offline,
            resourceLimits: .media,
            surfaces: [.menubarPill, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 32),
            replacesApps: ["Permute", "BetterZip", "Supercharge"],
            annualSavingsUSD: 56,
            replacesOSS: ["Keka", "OnyX"]
        ),
        ModivManifest(
            id: popActionsID,
            name: "선택 텍스트 팝업 액션",
            subtitle: "드래그 선택 시 커서 위 플로팅 액션 바(복사·웹 검색·즉시 계산·URL 세탁·TTS)",
            version: "3.0.0",
            author: "Modiv Official",
            category: "생산성",
            tags: ["popclip", "easydict", "selection", "popup", "tts", "팝업", "선택"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "cursorarrow.click.2",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.windowAccessibility, .inputEventTap, .clipboardReadWrite],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .hud, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 14),
            replacesApps: ["PopClip"],
            annualSavingsUSD: 24,
            replacesOSS: ["Easydict"]
        ),
        ModivManifest(
            id: voiceNoteID,
            name: "온디바이스 음성 · 자막",
            subtitle: "온디바이스 Apple Speech 받아쓰기, 오디오/비디오 파일 전사 및 SRT·VTT·Markdown 내보내기",
            version: "3.0.0",
            author: "Modiv Official",
            category: "미디어",
            tags: ["macwhisper", "superwhisper", "whisper", "dictation", "srt", "vtt", "음성", "자막"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "waveform.and.mic",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.audioDevice, .mediaTranscode],
            networkPolicy: .offline,
            resourceLimits: .media,
            surfaces: [.menubarPill, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 32),
            replacesApps: ["MacWhisper", "Superwhisper"],
            annualSavingsUSD: 96,
            replacesOSS: ["Whisper.cpp"]
        ),
        ModivManifest(
            id: dialogJumpID,
            name: "대화상자 빠른 폴더 점프",
            subtitle: "열기·저장 대화상자 자동 감지, 즐겨찾기 ⌘1~⌘9 점프 및 열린 Finder 창 즉시 이동",
            version: "3.0.0",
            author: "Modiv Official",
            category: "생산성",
            tags: ["defaultfolderx", "dialog", "finder", "folder", "jump", "폴더", "대화상자"],
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: "folder.badge.questionmark",
            phase: .p0,
            bundledInstallable: true,
            capabilities: [.windowAccessibility, .fsLibraryAudit],
            networkPolicy: .offline,
            resourceLimits: .standard,
            surfaces: [.menubarPill, .hud, .hubCard],
            scorecard: SafetyScorecard.unknown(memoryBudgetMB: 14),
            replacesApps: ["Default Folder X"],
            annualSavingsUSD: 40,
            replacesOSS: ["Finder Favorites"]
        )
    ]

    public static let ids: [String] = all.map(\.id)

    public static var totalAnnualSavingsUSD: Int {
        all.reduce(0) { $0 + ($1.annualSavingsUSD ?? 0) }
    }

    public static func manifest(for id: String) -> ModivManifest? {
        all.first { $0.id == id }
    }

    public static func isFlagship(_ id: String) -> Bool {
        manifest(for: id) != nil
    }
}

/// 기존 코드 및 테스트와 100% 호환되는 공식 카탈로그 별칭 API.
public enum OfficialCatalog {
    public static let clipboardID = FlagshipCatalog.clipboardID
    public static let clipboardManifest = FlagshipCatalog.clipboardManifest
    public static let all: [ModivManifest] = FlagshipCatalog.all

    public static func manifest(for id: String) -> ModivManifest? {
        FlagshipCatalog.manifest(for: id)
    }
}
