import Foundation

/// 앱이 네이티브로 지원하는 10개 글로벌 표시 언어.
public enum ResolvedLanguage: String, Codable, Sendable, CaseIterable, Identifiable {
    case ko
    case en
    case ja
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case es
    case de
    case fr
    case ptBR = "pt-BR"
    case it

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .ko: return "한"
        case .en: return "EN"
        case .ja: return "日"
        case .zhHans: return "简"
        case .zhHant: return "繁"
        case .es: return "ES"
        case .de: return "DE"
        case .fr: return "FR"
        case .ptBR: return "PT"
        case .it: return "IT"
        }
    }

    public var nativeName: String {
        switch self {
        case .ko: return "한국어"
        case .en: return "English"
        case .ja: return "日本語"
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .es: return "Español"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .ptBR: return "Português (Brasil)"
        case .it: return "Italiano"
        }
    }

    public var bcp47: String { rawValue }
}

public enum AppLanguage: String, Codable, Sendable, CaseIterable, Identifiable {
    case system
    case ko
    case en
    case ja
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case es
    case de
    case fr
    case ptBR = "pt-BR"
    case it

    public var id: String { rawValue }

    public static var selectableExplicit: [AppLanguage] {
        [.ko, .en, .ja, .zhHans, .zhHant, .es, .de, .fr, .ptBR, .it]
    }

    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        switch self {
        case .ko: return .ko
        case .en: return .en
        case .ja: return .ja
        case .zhHans: return .zhHans
        case .zhHant: return .zhHant
        case .es: return .es
        case .de: return .de
        case .fr: return .fr
        case .ptBR: return .ptBR
        case .it: return .it
        case .system:
            for raw in preferredLanguages {
                let lower = raw.lowercased()
                if lower.hasPrefix("ko") { return .ko }
                if lower.hasPrefix("ja") { return .ja }
                if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") || lower.hasPrefix("zh-hk") || lower.hasPrefix("zh-mo") {
                    return .zhHant
                }
                if lower.hasPrefix("zh") { return .zhHans }
                if lower.hasPrefix("es") { return .es }
                if lower.hasPrefix("de") { return .de }
                if lower.hasPrefix("fr") { return .fr }
                if lower.hasPrefix("pt") { return .ptBR }
                if lower.hasPrefix("it") { return .it }
                if lower.hasPrefix("en") { return .en }
            }
            return .en
        }
    }

    public func menuTitle(in current: ResolvedLanguage) -> String {
        switch self {
        case .system:
            return L10n.t("settings.lang_system_auto", lang: current)
        case .ko: return ResolvedLanguage.ko.nativeName
        case .en: return ResolvedLanguage.en.nativeName
        case .ja: return ResolvedLanguage.ja.nativeName
        case .zhHans: return ResolvedLanguage.zhHans.nativeName
        case .zhHant: return ResolvedLanguage.zhHant.nativeName
        case .es: return ResolvedLanguage.es.nativeName
        case .de: return ResolvedLanguage.de.nativeName
        case .fr: return ResolvedLanguage.fr.nativeName
        case .ptBR: return ResolvedLanguage.ptBR.nativeName
        case .it: return ResolvedLanguage.it.nativeName
        }
    }
}

public struct LocalizedModuleMeta: Sendable, Equatable {
    public let name: String
    public let subtitle: String
    public let category: String

    public init(name: String, subtitle: String, category: String) {
        self.name = name
        self.subtitle = subtitle
        self.category = category
    }
}

public enum L10n {
    public static let koTable: [String: String] = [
        // Tabs & Navigation
        "tab.home": "홈",
        "tab.modules": "내 도구",
        "tab.marketplace": "스토어",
        "tab.ai_studio": "AI 스튜디오",
        "tab.monitor": "성능 · 정리",
        "tab.settings": "설정",
        "sidebar.explore": "탐색",
        "sidebar.my_tools": "내 도구",
        "sidebar.search_hint": "빠른 검색...",
        "sidebar.favorites": "즐겨찾기",
        "sidebar.toggle": "사이드바 전환",
        "sidebar.filter_tools": "도구 필터...",
        "sidebar.add_from_store": "스토어에서 도구 추가...",

        // Home Bento & Controls
        "home.greeting": "26종 네이티브 플래그십으로 Mac을 한곳에서",
        "home.subtitle": "필요한 도구를 설치하고 관리하세요",
        "home.health_ok": "도구 현황",
        "home.starter_packs": "추천 번들 팩",
        "home.my_tools": "설치된 도구 바로 열기",
        "home.quick_controls": "내장 시스템 빠른 제어",
        "home.browse_store": "공식 스토어 둘러보기",
        "home.make_with_ai": "AI로 도구 만들기",
        "home.edit_layout": "레이아웃 편집",
        "home.edit_done": "편집 완료",
        "home.edit_hint": "카드 드래그로 이동 · 칩 클릭 또는 우하단 드래그로 크기 조절",
        "home.widgets": "위젯",
        "home.presets": "프리셋",
        "home.autofit": "자동 맞춤",
        "home.reset_layout": "기본 배치로 초기화",
        "home.dark_mode": "다크 모드",
        "home.keep_awake": "잠자기 방지",
        "home.desktop": "바탕화면",
        "home.applying": "적용 중...",
        "home.flagships_count": "플래그십 %d/%d",
        "home.memory": "메모리",
        "home.power": "전력 · 배터리",
        "home.charging": "충전 중",
        "home.on_battery": "배터리 사용",
        "home.ac_direct": "AC 직결",
        "home.keep_awake_on": "잠자기 방지 켜짐",
        "home.storage": "저장 공간",
        "home.free_gb": "여유 %.0f GB",
        "home.clipboard": "클립보드",
        "home.copy_hint": "⌘C 복사 시 표시",
        "home.local_ports": "로컬 포트",
        "home.no_ports": "활성 포트 없음",
        "home.window_snap": "윈도우 스냅",
        "home.focus": "미팅 · 집중",
        "home.deep_work": "딥워크 · 사운드스케이프",
        "home.mute": "음소거",
        "home.updates_feedback": "공지 · 피드백",

        // Common
        "common.install": "설치",
        "common.open": "열기",
        "common.open_now": "바로 열기",
        "common.remove": "제거",
        "common.delete": "삭제",
        "common.cancel": "취소",
        "common.save": "저장",
        "common.copy": "복사",
        "common.copied": "복사됨",
        "common.refresh": "새로고침",
        "common.search": "검색",
        "common.all": "전체",
        "common.active": "활성",
        "common.paused": "꺼짐",
        "common.pause": "잠시 끄기",
        "common.resume": "다시 켜기",
        "common.close": "닫기",
        "common.zero_byte": "0-Byte",
        "common.clean": "준비됨",
        "common.installed": "설치됨",
        "common.installs_count": "설치 %d회",
        "common.add_tool": "새 도구 추가",
        "common.fast": "빠름",
        "common.safe": "안전",
        "common.open_settings": "시스템 설정 열기",
        "common.details": "자세히",
        "common.dismiss": "닫기",
        "common.check_now": "확인",

        // Runtime & Module Header
        "runtime.native_flagship": "네이티브 스튜디오",
        "runtime.wasm": "WASI 샌드박스",
        "runtime.script": "커스텀 스크립트",
        "module.pin_bar": "상태바 표시",
        "module.pinned_bar": "상태바 고정됨",
        "module.report_bug": "이 모듈 버그 신고",
        "module.request_feature": "이 모듈 기능 추가 요청",
        "module.favorite": "즐겨찾기",
        "module.unfavorite": "즐겨찾기 해제",

        // Hub
        "hub.installed_modules": "설치된 도구",
        "hub.empty_title": "설치된 도구가 없습니다",
        "hub.empty_subtitle": "공식 스토어에서 26종 네이티브 플래그십을 원클릭으로 설치하세요",
        "hub.quick_install": "빠른 설치",
        "hub.select_module": "좌측에서 도구를 선택하세요",
        "hub.memory": "메모리",
        "hub.latency": "지연",
        "hub.vault": "저장소",
        "hub.purge_zero_byte": "모듈 삭제",
        "hub.backup_and_purge": "백업 후 삭제",

        // Marketplace & Curated Packs
        "marketplace.title": "스토어",
        "marketplace.search_placeholder": "기능·대체 앱 검색...",
        "marketplace.upload_pkg": "패키지 업로드",
        "marketplace.create_with_ai": "AI로 만들기",
        "marketplace.sync_remote": "원격 동기화",
        "marketplace.official": "플래그십",
        "marketplace.community": "커스텀",
        "marketplace.tab_flagships": "공식 모듈",
        "marketplace.tab_packs": "추천 팩",
        "marketplace.tab_installed": "설치됨",
        "marketplace.tab_custom": "커스텀",
        "marketplace.empty": "검색 결과가 없습니다",
        "marketplace.empty_hint": "다른 검색어를 선택하거나 공식 스토어에 새 모듈을 신청해 보세요",
        "store.detail_replaces": "대체하는 상용 · 오픈소스 앱",
        "store.detail_safety": "보안 및 안전성 검증", "store.evidence_network_observation": "검사 범위에서 네트워크 요청이 관찰되지 않음",
        "store.safety_offline": "네트워크 동작 미검증",
        "store.safety_https": "네트워크 동작 미검증",
        "store.safety_zero_byte": "제거 후 결과 확인",
        "store.safety_budget": "선언된 메모리 제한 %d MB",
        "store.pack_install": "팩 일괄 설치",
        "store.pack_installed": "모두 설치됨",
        "store.saves_yr": "연 $%d 절감",
        "store.request_module": "신규 모듈 신청",
        "store.request_cta_title": "찾는 Mac 유틸리티가 스토어에 없나요?",
        "store.request_cta_sub": "신규 모듈을 신청하면 검토·개발 후 공식 스토어에 무료로 추가합니다.",
        "store.check_updates": "앱·모듈 업데이트 확인",
        "pack.essentials.title": "Mac 필수 스타터 팩",
        "pack.essentials.sub": "클립보드·창 스냅·배터리·클리너·디스플레이 5종을 한 번에 설치",
        "pack.developer.title": "개발자 프로 팩",
        "pack.developer.sub": "시스템 모니터·포트 스튜디오·클립보드·텍스트 확장·링크 라우터·창 관리",
        "pack.desksetup.title": "하드웨어 · 데스크셋업 팩",
        "pack.desksetup.sub": "MX 마우스 프로·디스플레이 DDC·오디오 믹서·입력기·배터리 가드",
        "pack.creator.title": "크리에이터 · 집중 팩",
        "pack.creator.sub": "캡처·색상 추출·미디어 최적화·PDF 스튜디오·미팅 집중·노치 선반",

        // Community, Announcements & Auto-Update
        "community.center_title": "공지사항 · 업데이트 · 피드백 센터",
        "community.announcements": "공지사항",
        "community.mark_all_read": "모두 읽음",
        "community.feedback_section": "피드백 · 신규 모듈 신청 · 오픈소스",
        "community.report_bug": "버그 신고",
        "community.feature_request": "기능 추가 요청",
        "community.sponsors": "후원하기 (Sponsors)",
        "community.email_support": "이메일 문의",
        "community.app_update_title": "앱 자동 업데이트 (GitHub Releases)",
        "community.update_check": "업데이트 확인",
        "community.update_checking": "GitHub Releases 최신 버전을 확인하는 중...",
        "community.update_latest": "최신 버전(v%@)을 사용 중입니다.",
        "community.update_available": "새 버전 Modiv v%@ 출시됨",
        "community.update_download": "v%@ 다운로드",
        "community.update_open_installer": "설치 파일 열기",
        "community.update_downloading": "업데이트 패키지 다운로드 및 SHA-256 검증 중...",
        "community.sev_release": "출시",
        "community.sev_warning": "주의",
        "community.sev_event": "안내",
        "community.sev_info": "공지",

        // AI Studio (legacy test keys)
        "ai.title": "AI 스튜디오",
        "ai.engine": "AI 엔진",
        "ai.prompt_placeholder": "원하는 도구를 한 문장으로 말해보세요...",
        "ai.generate": "도구 만들기",
        "ai.generating": "만드는 중...",
        "ai.refine_placeholder": "어떻게 고칠지 말해보세요...",
        "ai.refine": "수정 반영",
        "ai.preview_stage": "미리보기",
        "ai.install_now": "내 Mac에 설치",
        "ai.publish_market": "스토어에 올리기",
        "ai.export_pkg": "파일로 내보내기",
        "ai.scorecard": "안전성 검사",
        "ai.view_code": "코드 보기",
        "ai.security_checks": "자동 보안 검증",

        // Monitor & Vault
        "monitor.title": "성능 · 정리",
        "monitor.subtitle": "도구별 메모리 및 저장소 사용량",
        "monitor.optimize_ram": "메모리 즉시 최적화",
        "monitor.host_memory": "Modiv 메모리 사용량",
        "monitor.host_memory_sub": "호스트 실측 메모리",
        "monitor.vault_size": "통합 보관함 용량",
        "monitor.plist_count": "시스템 잔여 설정 파일",
        "monitor.plist_zero": "0건 (완전 청정)",
        "monitor.plist_clean_sub": "~/Library/Preferences 오염 없음",
        "monitor.per_module": "도구별 실시간 리소스",
        "monitor.no_installed": "설치된 도구 없음 (0 B)",
        "monitor.removal_conflict": "%@ 정리를 일시 중지하고 자격 증명을 보존했습니다. 다시 설치하기 전에 이전 제거 기록을 확인하세요.",
        "monitor.purge_receipt": "최근 모듈 제거 기록",
        "monitor.no_purge_yet": "아직 삭제 기록이 없습니다",
        "monitor.purge_items": "남은 항목 %d개", "monitor.purge_unknown": "측정할 수 없음", "monitor.purge_known_settings": "남은 설정 %d개", "monitor.purge_known_bytes": "남은 파일 크기 %llu 바이트", "monitor.purge_known_credentials": "남은 자격 증명 %d개",
        "monitor.verified_zero": "확인된 범위에서 잔여 없음", "monitor.purge_remaining": "남은 파일 크기 %llu 바이트 · 설정 %d개 · 자격 증명 %d개", "monitor.purge_incomplete": "제거 불완전",

        // Settings & Onboarding
        "settings.title": "설정",
        "settings.appearance_lang": "화면 테마 및 언어",
        "settings.appearance": "화면 테마",
        "settings.theme_system": "시스템",
        "settings.theme_light": "라이트",
        "settings.theme_dark": "다크",
        "settings.language": "표시 언어",
        "settings.language_sub": "10개 언어 즉시 전환",
        "settings.lang_system": "시스템",
        "settings.lang_system_auto": "시스템 자동",
        "settings.lang_ko": "한국어",
        "settings.lang_en": "English",
        "settings.memory_saver": "초절전 메모리 모드",
        "settings.memory_saver_sub": "글래스 단순화 · 상주 RAM 최소화",
        "settings.shortcuts_menubar": "단축키 · 메뉴바",
        "settings.updates_startup": "업데이트 · 자동 실행",
        "settings.auto_check_app": "앱 시작 시 최신 버전 자동 확인",
        "settings.auto_update_modules": "모듈 SemVer 자동 업데이트",
        "settings.launch_at_login": "Mac 시작 시 자동 실행",
        "settings.core_daemon": "상주 코어 엔진 분리 (UI 꺼도 무중단)",
        "settings.permissions": "macOS 시스템 권한",
        "settings.setup_tutorial": "권한 설정 튜토리얼",
        "settings.community_card_title": "공지사항 · 피드백 · 오픈소스",
        "settings.community_card_desc": "모든 기능은 무료 오픈소스입니다. 버그 신고나 신규 모듈 신청은 GitHub에서 검토 후 공식 스토어에 반영합니다.",
        "settings.self_uninstall": "Modiv 제거",
        "settings.self_uninstall_desc": "제거 범위를 미리 보고 남은 항목을 확인하세요.",
        "settings.copy_tcc": "권한 초기화 명령 복사",
        "settings.dry_run_purge": "제거 점검",
        "onboarding.title": "Modiv 초기 시스템 권한 설정",
        "onboarding.subtitle": "처음 한 번만 허용해 두면 26종 모든 도구를 팝업 없이 바로 사용할 수 있습니다",

        // Popover & Palette
        "popover.open_hub": "허브 열기",
        "popover.pure_paste_on": "서식 제거 켜짐",
        "popover.pure_paste_off": "서식 제거 꺼짐",
        "palette.placeholder": "플래그십, 시스템 제어, 클립보드 검색...",
        "palette.empty": "일치하는 항목이 없습니다",

        // GitHub Star Support
        "star.nudge_title": "설치한 %1$d개 모듈로 연간 약 $%2$d 유료 앱을 무료로 대체 중",
        "star.nudge_sub": "Modiv는 100% 무료·광고 없는 GPL-3.0 오픈소스입니다. GitHub Star 한 번이 개발을 계속하게 만듭니다.",
        "star.cta_button": "GitHub Star 누르기",
        "star.already_starred": "이미 눌렀어요",
        "star.thanks_toast": "GitHub 페이지가 열렸습니다 · 우측 상단 Star 버튼으로 응원해 주세요",
        "star.hero_title": "무료 오픈소스 Modiv 응원하기",
        "star.hero_sub": "Modiv가 유용하다면 GitHub에서 별표를 눌러 주세요.",
        "star.starred_badge": "Star 응원 감사해요",

        // Support & Announcements Split
        "sidebar.support": "지원",
        "support.title": "지원 · 피드백",
        "support.new_module_sub": "공식 스토어에 원하는 Mac 도구 제안",
        "support.bug_sub": "시스템 정보 자동 입력 후 즉시 접수",
        "support.feature_sub": "기존 모듈 개선 · 단축키 · 옵션 제안",
        "support.email_sub": "보안 제보 및 개발자 직접 문의",
        "announcements.empty": "등록된 공지사항이 없습니다",

        // Bulletin Board & Changelog Reader
        "board.search_placeholder": "제목 · 버전 · 내용 검색...",
        "board.prev_page": "이전",
        "board.next_page": "다음",
        "board.page_summary": "%1$d-%2$d / 총 %3$d건",
        "board.prev_post": "이전 글",
        "board.next_post": "다음 글",
        "board.pinned": "고정",
        "board.select_prompt": "목록에서 게시글을 선택하세요",
        "board.no_results": "검색 조건에 맞는 게시글이 없습니다",
        "board.copy_body": "본문 복사",
        "board.changelog": "체인지로그"
    ]

    public static let enTable: [String: String] = [
        // Tabs & Navigation
        "tab.home": "Home",
        "tab.modules": "My Tools",
        "tab.marketplace": "Store",
        "tab.ai_studio": "AI Studio",
        "tab.monitor": "Performance",
        "tab.settings": "Settings",
        "sidebar.explore": "Explore",
        "sidebar.my_tools": "My Tools",
        "sidebar.search_hint": "Quick Search...",
        "sidebar.favorites": "Favorites",
        "sidebar.toggle": "Toggle Sidebar",
        "sidebar.filter_tools": "Filter tools...",
        "sidebar.add_from_store": "Add tools from Store...",

        // Home Bento & Controls
        "home.greeting": "26 Native Flagship Studios, cleanly in one place",
        "home.subtitle": "Install and manage the tools you need",
        "home.health_ok": "Tools overview",
        "home.starter_packs": "Curated Starter Packs",
        "home.my_tools": "Quick Launch",
        "home.quick_controls": "Built-in Quick Controls",
        "home.browse_store": "Explore Official Store",
        "home.make_with_ai": "Build with AI",
        "home.edit_layout": "Customize",
        "home.edit_done": "Done",
        "home.edit_hint": "Drag to move · Click size chip or drag corner to resize",
        "home.widgets": "Widgets",
        "home.presets": "Presets",
        "home.autofit": "Auto-Fit",
        "home.reset_layout": "Reset Layout",
        "home.dark_mode": "Dark Mode",
        "home.keep_awake": "Keep Awake",
        "home.desktop": "Desktop",
        "home.applying": "Applying...",
        "home.flagships_count": "Flagships %d/%d",
        "home.memory": "Memory",
        "home.power": "Power",
        "home.charging": "Charging",
        "home.on_battery": "On Battery",
        "home.ac_direct": "AC Direct",
        "home.keep_awake_on": "Keep Awake Active",
        "home.storage": "Storage",
        "home.free_gb": "%.0f GB Free",
        "home.clipboard": "Clipboard",
        "home.copy_hint": "Copy with ⌘C",
        "home.local_ports": "Ports",
        "home.no_ports": "No active ports",
        "home.window_snap": "Snap",
        "home.focus": "Focus",
        "home.deep_work": "Deep Work · Soundscape",
        "home.mute": "Mute",
        "home.updates_feedback": "Updates",

        // Common
        "common.install": "Install",
        "common.open": "Open",
        "common.open_now": "Open Now",
        "common.remove": "Remove",
        "common.delete": "Delete",
        "common.cancel": "Cancel",
        "common.save": "Save",
        "common.copy": "Copy",
        "common.copied": "Copied",
        "common.refresh": "Refresh",
        "common.search": "Search",
        "common.all": "All",
        "common.active": "Active",
        "common.paused": "Paused",
        "common.pause": "Pause",
        "common.resume": "Resume",
        "common.close": "Close",
        "common.zero_byte": "0-Byte",
        "common.clean": "Ready",
        "common.installed": "Installed",
        "common.installs_count": "%d installs",
        "common.add_tool": "Add Tool",
        "common.fast": "Fast",
        "common.safe": "Safe",
        "common.open_settings": "Open System Settings",
        "common.details": "Details",
        "common.dismiss": "Dismiss",
        "common.check_now": "Check",

        // Runtime & Module Header
        "runtime.native_flagship": "Native Studio",
        "runtime.wasm": "WASI Sandbox",
        "runtime.script": "Custom Script",
        "module.pin_bar": "Pin to Bar",
        "module.pinned_bar": "In Menu Bar",
        "module.report_bug": "Report Bug",
        "module.request_feature": "Request Feature",
        "module.favorite": "Favorite",
        "module.unfavorite": "Unfavorite",

        // Hub
        "hub.installed_modules": "Installed Tools",
        "hub.empty_title": "No tools installed yet",
        "hub.empty_subtitle": "Install any of the 26 official native flagship studios in one click",
        "hub.quick_install": "Quick Install",
        "hub.select_module": "Select a tool from the sidebar",
        "hub.memory": "Memory",
        "hub.latency": "Latency",
        "hub.vault": "Storage",
        "hub.purge_zero_byte": "Remove module",
        "hub.backup_and_purge": "Backup & Remove",

        // Marketplace & Curated Packs
        "marketplace.title": "Store",
        "marketplace.search_placeholder": "Search tools or replaced apps...",
        "marketplace.upload_pkg": "Import Package",
        "marketplace.create_with_ai": "Build with AI",
        "marketplace.sync_remote": "Sync Remote",
        "marketplace.official": "Flagship",
        "marketplace.community": "Custom",
        "marketplace.tab_flagships": "Official",
        "marketplace.tab_packs": "Packs",
        "marketplace.tab_installed": "Installed",
        "marketplace.tab_custom": "Custom",
        "marketplace.empty": "No matching tools",
        "marketplace.empty_hint": "Try another keyword or request a new module for the official store",
        "store.detail_replaces": "Replaces Commercial & OSS Apps",
        "store.detail_safety": "Privacy & Safety Check", "store.evidence_network_observation": "No network requests observed in the tested scope",
        "store.safety_offline": "Network behavior unverified",
        "store.safety_https": "Network behavior unverified",
        "store.safety_zero_byte": "Removal outcome checked after removal",
        "store.safety_budget": "Declared memory limit %d MB",
        "store.pack_install": "Install Pack",
        "store.pack_installed": "All Installed",
        "store.saves_yr": "Saves $%d/yr",
        "store.request_module": "Request Module",
        "store.request_cta_title": "Missing a macOS utility you love?",
        "store.request_cta_sub": "Request a new module — reviewed, built natively, and shipped free in the official store.",
        "store.check_updates": "Check App & Module Updates",
        "pack.essentials.title": "Mac Essentials Starter Pack",
        "pack.essentials.sub": "Clipboard, Window Snap, Battery, Cleaner & Display DDC in 1 click",
        "pack.developer.title": "Developer Pro Pack",
        "pack.developer.sub": "System Monitor, DevOps Ports, Clipboard, Expander, Link Router & Window",
        "pack.desksetup.title": "Hardware & Desk Setup Pack",
        "pack.desksetup.sub": "MX Mouse Pro, Display DDC Pro, Audio Mixer, Input Pro & Battery Guard",
        "pack.creator.title": "Creator & Focus Pack",
        "pack.creator.sub": "Capture & Color, Media Optimizer, PDF Studio, Meeting Focus & Shelf",

        // Community, Announcements & Auto-Update
        "community.center_title": "Announcements, Updates & Feedback",
        "community.announcements": "Announcements",
        "community.mark_all_read": "Mark All Read",
        "community.feedback_section": "Feedback, Module Requests & Open Source",
        "community.report_bug": "Report Bug",
        "community.feature_request": "Request Feature",
        "community.sponsors": "Sponsor",
        "community.email_support": "Email Support",
        "community.app_update_title": "App Auto-Update (GitHub Releases)",
        "community.update_check": "Check Now",
        "community.update_checking": "Checking GitHub Releases...",
        "community.update_latest": "Up to date (v%@).",
        "community.update_available": "New Modiv v%@ is available",
        "community.update_download": "Download v%@",
        "community.update_open_installer": "Open Installer",
        "community.update_downloading": "Downloading & verifying SHA-256...",
        "community.sev_release": "Release",
        "community.sev_warning": "Notice",
        "community.sev_event": "Update",
        "community.sev_info": "Info",

        // AI Studio (legacy test keys)
        "ai.title": "AI Studio",
        "ai.engine": "AI Engine",
        "ai.prompt_placeholder": "Describe the tool you want in one sentence...",
        "ai.generate": "Create Tool",
        "ai.generating": "Creating...",
        "ai.refine_placeholder": "Describe what to adjust...",
        "ai.refine": "Apply",
        "ai.preview_stage": "Preview",
        "ai.install_now": "Install on Mac",
        "ai.publish_market": "Publish to Store",
        "ai.export_pkg": "Export Package",
        "ai.scorecard": "Safety Check",
        "ai.view_code": "Source",
        "ai.security_checks": "Automatic Security Audit",

        // Monitor & Vault
        "monitor.title": "Performance",
        "monitor.subtitle": "Per-tool memory and storage usage",
        "monitor.optimize_ram": "Optimize RAM",
        "monitor.host_memory": "Modiv Memory Footprint",
        "monitor.host_memory_sub": "Live host footprint",
        "monitor.vault_size": "Vault Storage Used",
        "monitor.plist_count": "System Leftover Plists",
        "monitor.plist_zero": "0 files (Clean)",
        "monitor.plist_clean_sub": "Zero ~/Library/Preferences clutter",
        "monitor.per_module": "Per-Tool Resources",
        "monitor.no_installed": "No installed tools (0 B)",
        "monitor.removal_conflict": "Cleanup paused for %@. Credentials were preserved. Review the earlier removal before reinstalling.",
        "monitor.purge_receipt": "Last module removal receipt",
        "monitor.no_purge_yet": "No removal receipts yet",
        "monitor.purge_items": "%d remaining items", "monitor.purge_unknown": "Measurement unavailable", "monitor.purge_known_settings": "Remaining settings %d", "monitor.purge_known_bytes": "Remaining file bytes %llu", "monitor.purge_known_credentials": "Remaining credentials %d",
        "monitor.verified_zero": "No residue found in checked scope", "monitor.purge_remaining": "Remaining file bytes %llu · settings %d · credentials %d", "monitor.purge_incomplete": "Removal incomplete",

        // Settings & Onboarding
        "settings.title": "Settings",
        "settings.appearance_lang": "Appearance & Language",
        "settings.appearance": "Appearance",
        "settings.theme_system": "System",
        "settings.theme_light": "Light",
        "settings.theme_dark": "Dark",
        "settings.language": "Language",
        "settings.language_sub": "Instant 10-language switch",
        "settings.lang_system": "System",
        "settings.lang_system_auto": "Auto (System)",
        "settings.lang_ko": "한국어",
        "settings.lang_en": "English",
        "settings.memory_saver": "Memory Saver",
        "settings.memory_saver_sub": "Simplify glass for ultra-low RAM",
        "settings.shortcuts_menubar": "Shortcuts & Menu Bar",
        "settings.updates_startup": "Updates & Startup",
        "settings.auto_check_app": "Auto-Check App Updates",
        "settings.auto_update_modules": "Auto-Update Modules",
        "settings.launch_at_login": "Launch at Login",
        "settings.core_daemon": "Core Engine Daemon (Always On)",
        "settings.permissions": "macOS System Permissions",
        "settings.setup_tutorial": "Setup Tutorial",
        "settings.community_card_title": "Announcements & Community",
        "settings.community_card_desc": "100% free & open source. Submit bugs or request new modules on GitHub for review and store release.",
        "settings.self_uninstall": "Remove Modiv",
        "settings.self_uninstall_desc": "Preview the removal scope and check for remaining items.",
        "settings.copy_tcc": "Copy Reset Command",
        "settings.dry_run_purge": "Dry-Run Purge",
        "onboarding.title": "Modiv Permission Setup",
        "onboarding.subtitle": "Grant permissions once to unlock all 26 flagship studios seamlessly",

        // Popover & Palette
        "popover.open_hub": "Open Hub",
        "popover.pure_paste_on": "Plain Paste On",
        "popover.pure_paste_off": "Plain Paste Off",
        "palette.placeholder": "Search flagships, quick actions, clipboard...",
        "palette.empty": "No matching results",

        // GitHub Star Support
        "star.nudge_title": "Replacing ~$%2$d/yr of paid apps with %1$d free modules",
        "star.nudge_sub": "Modiv is 100% free, ad-free GPL-3.0 open source. A quick GitHub Star helps more Mac users discover it.",
        "star.cta_button": "Star on GitHub",
        "star.already_starred": "Already Starred",
        "star.thanks_toast": "Opened GitHub · Click Star at the top right to support Modiv",
        "star.hero_title": "Support Free Open-Source Modiv",
        "star.hero_sub": "If Modiv helps you, consider starring it on GitHub.",
        "star.starred_badge": "Thanks for Starring",

        // Support & Announcements Split
        "sidebar.support": "Support",
        "support.title": "Support & Feedback",
        "support.new_module_sub": "Propose a new Mac tool for the store",
        "support.bug_sub": "Auto-fills macOS & version details",
        "support.feature_sub": "Suggest module improvements or shortcuts",
        "support.email_sub": "Security disclosures & direct contact",
        "announcements.empty": "No announcements yet",

        // Bulletin Board & Changelog Reader
        "board.search_placeholder": "Search title, version, or notes...",
        "board.prev_page": "Prev",
        "board.next_page": "Next",
        "board.page_summary": "%1$d-%2$d of %3$d",
        "board.prev_post": "Previous",
        "board.next_post": "Next",
        "board.pinned": "Pinned",
        "board.select_prompt": "Select a post to read",
        "board.no_results": "No matching announcements",
        "board.copy_body": "Copy Text",
        "board.changelog": "Changelog"
    ]

    public static func table(for lang: ResolvedLanguage) -> [String: String] {
        baseTable(for: lang)
            .merging(L10nMXMouseTables.table(for: lang)) { _, mxMouseValue in mxMouseValue }
            .merging(L10nLinkRouterTables.table(for: lang)) { _, linkRouterValue in linkRouterValue }
            .merging(L10nClipboardTables.table(for: lang)) { _, clipboardValue in clipboardValue }
            .merging(L10nWindowTables.table(for: lang)) { _, windowValue in windowValue }
            .merging(L10nCaptureTables.table(for: lang)) { _, captureValue in captureValue }
            .merging(L10nAutoFolderTables.table(for: lang)) { _, autoFolderValue in autoFolderValue }
            .merging(L10nExpanderTables.table(for: lang)) { _, expanderValue in expanderValue }
            .merging(L10nCleanerTables.table(for: lang)) { _, cleanerValue in cleanerValue }
            .merging(L10nShelfTables.table(for: lang)) { _, shelfValue in shelfValue }
            .merging(L10nStatsTables.table(for: lang)) { _, statsValue in statsValue }
            .merging(L10nAudioTables.table(for: lang)) { _, audioValue in audioValue }
            .merging(L10nPowerTables.table(for: lang)) { _, powerValue in powerValue }
            .merging(L10nDisplayTables.table(for: lang)) { _, displayValue in displayValue }
            .merging(L10nMeetingTables.table(for: lang)) { _, meetingValue in meetingValue }
            .merging(L10nDevOpsTables.table(for: lang)) { _, devOpsValue in devOpsValue }
            .merging(L10nInputTables.table(for: lang)) { _, inputValue in inputValue }
            .merging(L10nSoulverTables.table(for: lang)) { _, soulverValue in soulverValue }
            .merging(L10nPDFStudioTables.table(for: lang)) { _, pdfStudioValue in pdfStudioValue }
            .merging(L10nPopActionsTables.table(for: lang)) { _, popActionsValue in popActionsValue }
            .merging(L10nMediaConvTables.table(for: lang)) { _, mediaConvValue in mediaConvValue }
            .merging(L10nTimeTrackTables.table(for: lang)) { _, timeTrackValue in timeTrackValue }
            .merging(L10nPresenterTables.table(for: lang)) { _, presenterValue in presenterValue }
            .merging(L10nNetGuardTables.table(for: lang)) { _, netGuardValue in netGuardValue }
            .merging(L10nVoiceNoteTables.table(for: lang)) { _, voiceNoteValue in voiceNoteValue }
            .merging(L10nWellnessTables.table(for: lang)) { _, wellnessValue in wellnessValue }
            .merging(L10nDialogJumpTables.table(for: lang)) { _, dialogJumpValue in dialogJumpValue }
            .merging(L10nShellTables.table(for: lang)) { _, shellValue in shellValue }
            .merging(L10nStoreTables.table(for: lang)) { _, storeValue in storeValue }
            .merging(L10nErrorTables.table(for: lang)) { _, errorValue in errorValue }
            .merging(L10nFeedbackTables.table(for: lang)) { _, feedbackValue in feedbackValue }
    }

    private static func baseTable(for lang: ResolvedLanguage) -> [String: String] {
        switch lang {
        case .ko: return koTable
        case .en: return enTable
        case .ja: return L10nExtraTables.jaTable
        case .zhHans: return L10nExtraTables.zhHansTable
        case .zhHant: return L10nExtraTables.zhHantTable
        case .es: return L10nExtraTables.esTable
        case .de: return L10nExtraTables.deTable
        case .fr: return L10nExtraTables.frTable
        case .ptBR: return L10nExtraTables.ptBRTable
        case .it: return L10nExtraTables.itTable
        }
    }

    public static func t(_ key: String, lang: ResolvedLanguage) -> String {
        // Runs for every label on every render, so look tables up directly instead of merging them.
        if let hit = PrivacyControlStrings.table(for: lang)[key] { return hit }
        if let hit = L10nMeetingTables.table(for: lang)[key] { return hit }
        if let hit = L10nDevOpsTables.table(for: lang)[key] { return hit }
        if let hit = L10nInputTables.table(for: lang)[key] { return hit }
        if let hit = L10nDisplayTables.table(for: lang)[key] { return hit }
        if let hit = L10nPowerTables.table(for: lang)[key] { return hit }
        if let hit = L10nAudioTables.table(for: lang)[key] { return hit }
        if let hit = L10nMXMouseTables.table(for: lang)[key] { return hit }
        if let hit = L10nLinkRouterTables.table(for: lang)[key] { return hit }
        if let hit = L10nClipboardTables.table(for: lang)[key] { return hit }
        if let hit = L10nWindowTables.table(for: lang)[key] { return hit }
        if let hit = L10nCaptureTables.table(for: lang)[key] { return hit }
        if let hit = L10nAutoFolderTables.table(for: lang)[key] { return hit }
        if let hit = L10nExpanderTables.table(for: lang)[key] { return hit }
        if let hit = L10nCleanerTables.table(for: lang)[key] { return hit }
        if let hit = L10nShelfTables.table(for: lang)[key] { return hit }
        if let hit = L10nStatsTables.table(for: lang)[key] { return hit }
        if let hit = L10nSoulverTables.table(for: lang)[key] { return hit }
        if let hit = L10nPDFStudioTables.table(for: lang)[key] { return hit }
        if let hit = L10nPopActionsTables.table(for: lang)[key] { return hit }
        if let hit = L10nMediaConvTables.table(for: lang)[key] { return hit }
        if let hit = L10nTimeTrackTables.table(for: lang)[key] { return hit }
        if let hit = L10nPresenterTables.table(for: lang)[key] { return hit }
        if let hit = L10nNetGuardTables.table(for: lang)[key] { return hit }
        if let hit = L10nVoiceNoteTables.table(for: lang)[key] { return hit }
        if let hit = L10nWellnessTables.table(for: lang)[key] { return hit }
        if let hit = L10nDialogJumpTables.table(for: lang)[key] { return hit }
        if let hit = L10nShellTables.table(for: lang)[key] { return hit }
        if let hit = L10nStoreTables.table(for: lang)[key] { return hit }
        if let hit = L10nErrorTables.table(for: lang)[key] { return hit }
        if let hit = L10nFeedbackTables.table(for: lang)[key] { return hit }
        if let hit = baseTable(for: lang)[key] { return hit }
        return enTable[key] ?? koTable[key] ?? key
    }

    public static func tf(_ key: String, lang: ResolvedLanguage, _ args: CVarArg...) -> String {
        let format = t(key, lang: lang)
        return String(format: format, arguments: args)
    }

    public static func replacesBadge(app: String, lang: ResolvedLanguage) -> String {
        switch lang {
        case .ko: return "\(app) 대체"
        case .en: return "vs \(app)"
        case .ja: return "\(app) 代替"
        case .zhHans: return "替代 \(app)"
        case .zhHant: return "替代 \(app)"
        case .es: return "vs \(app)"
        case .de: return "vs \(app)"
        case .fr: return "vs \(app)"
        case .ptBR: return "vs \(app)"
        case .it: return "vs \(app)"
        }
    }

    public static func localizedModuleTagline(id: String, lang: ResolvedLanguage, fallback: String) -> String {
        if let localized = L10nModuleCatalogExtra.tagline(for: id, lang: lang) {
            return localized
        }
        return fallback
    }

    public static func localizedModuleMeta(id: String, lang: ResolvedLanguage, fallback: ModivManifest? = nil) -> LocalizedModuleMeta {
        if lang != .ko && lang != .en,
           let extra = L10nModuleCatalogExtra.meta(for: id, lang: lang) {
            return extra
        }

        let table: [String: (ko: LocalizedModuleMeta, en: LocalizedModuleMeta)] = [
            FlagshipCatalog.clipboardID: (
                LocalizedModuleMeta(name: "클립보드 프로", subtitle: "멀티 UTI 핀보드 · FTS5 즉시 검색 · Vision OCR · Pure Paste", category: "생산성"),
                LocalizedModuleMeta(name: "Clipboard Pro", subtitle: "Multi-UTI pinboards, FTS5 search, Vision OCR & Pure Paste", category: "Productivity")
            ),
            FlagshipCatalog.statsID: (
                LocalizedModuleMeta(name: "시스템 모니터 프로", subtitle: "P/E 코어 · 전력(W)·온도 · 네트워크·SSD · 마이크/웹캠 프라이버시", category: "시스템"),
                LocalizedModuleMeta(name: "Stats Pro", subtitle: "P/E cores, power & thermals, net/SSD & mic/camera privacy", category: "System")
            ),
            FlagshipCatalog.cleanerID: (
                LocalizedModuleMeta(name: "Mac 클리너·디스크 맵", subtitle: "Sunburst 디스크 맵 · 휴지통 Sentinel · 개발자 캐시 · 앱 업데이트", category: "시스템"),
                LocalizedModuleMeta(name: "Deep Cleaner", subtitle: "Sunburst disk map, Trash Sentinel, dev caches & app updates", category: "System")
            ),
            FlagshipCatalog.captureID: (
                LocalizedModuleMeta(name: "캡처·Vision OCR", subtitle: "화면 캡처·주석·핀 고정 · 0.3초 OCR·스포이드 · 자동 미디어 압축", category: "미디어"),
                LocalizedModuleMeta(name: "Capture & OCR", subtitle: "ScreenCaptureKit annotations, Vision OCR & media optimizer", category: "Media")
            ),
            FlagshipCatalog.shelfID: (
                LocalizedModuleMeta(name: "파일 선반·노치 허브", subtitle: "드래그 흔들기 선반 · 노치 미디어 HUD · LAN 공유 · 메뉴바 정리", category: "생산성"),
                LocalizedModuleMeta(name: "Notch & Shelf", subtitle: "Shake drop shelf, Dynamic Island HUD, LAN share & menu bar", category: "Productivity")
            ),
            FlagshipCatalog.displayID: (
                LocalizedModuleMeta(name: "디스플레이 DDC", subtitle: "외장 모니터 밝기·명암·입력 전환 · RGB·HDR·공장 초기화 · HiDPI", category: "하드웨어"),
                LocalizedModuleMeta(name: "Display DDC Pro", subtitle: "External DDC/CI sync, RGB/HDR/ICC, factory reset & HiDPI", category: "Hardware")
            ),
            FlagshipCatalog.audioID: (
                LocalizedModuleMeta(name: "오디오 믹서 프로", subtitle: "앱별 ProcessTap 볼륨·VU 미터 · 10밴드 EQ · 에어팟 마이크 고정", category: "오디오"),
                LocalizedModuleMeta(name: "Audio Mixer Pro", subtitle: "Per-app ProcessTap mixer, 10-band EQ & AirPods mic lock", category: "Audio")
            ),
            FlagshipCatalog.powerID: (
                LocalizedModuleMeta(name: "배터리·전력 프로", subtitle: "실시간 Power Flow(W) · 충전 상한·세일링 · 조건부 잠자기 방지", category: "하드웨어"),
                LocalizedModuleMeta(name: "Battery Guard", subtitle: "Live Power Flow, charge limit sailing & smart Keep Awake", category: "Hardware")
            ),
            FlagshipCatalog.windowID: (
                LocalizedModuleMeta(name: "윈도우·스위처", subtitle: "가장자리 드래그 스냅 · 17종 단축키 · AltTab 썸네일 · 워크스페이스", category: "창 관리"),
                LocalizedModuleMeta(name: "Window Studio", subtitle: "Drag-to-edge snap, 17 shortcuts, AltTab switcher & layouts", category: "Windows")
            ),
            FlagshipCatalog.meetingID: (
                LocalizedModuleMeta(name: "캘린더·미팅·집중", subtitle: "50종 화상회의 참가 · 1분 전 알림 · 타임존 · 포모도로·사운드스케이프", category: "협업"),
                LocalizedModuleMeta(name: "Calendar & Focus", subtitle: "50+ meeting links, 1-min alerts, Pomodoro & DSP soundscapes", category: "Collaboration")
            ),
            FlagshipCatalog.inputID: (
                LocalizedModuleMeta(name: "한영·마우스 정밀", subtitle: "앱·URL별 한영 자동 전환 · 커서 배지 · 외장 휠 반전·관성 스크롤", category: "입력"),
                LocalizedModuleMeta(name: "Input Precision", subtitle: "Per-app/URL IME switch, caret badge & mouse scroll inertia", category: "Input")
            ),
            FlagshipCatalog.devportsID: (
                LocalizedModuleMeta(name: "로컬 포트·Docker", subtitle: "libproc 포트·Git 컨텍스트 · Docker/OrbStack · Homebrew · 소켓", category: "개발자"),
                LocalizedModuleMeta(name: "DevOps Hub", subtitle: "libproc ports, Git context, Docker/OrbStack & Brew services", category: "Developer")
            ),
            FlagshipCatalog.mxMouseID: (
                LocalizedModuleMeta(name: "MX 마우스 프로", subtitle: "MX Master 3/3S HID++ 2.0 하드웨어 DPI · MagSpeed · 엄지 제스처 · Logi 대체", category: "하드웨어"),
                LocalizedModuleMeta(name: "MX Mouse Pro", subtitle: "MX Master 3/3S HID++ 2.0 DPI, MagSpeed, thumb gestures & Logi replacement", category: "Hardware")
            ),
            FlagshipCatalog.autoFolderID: (
                LocalizedModuleMeta(name: "오토 폴더 · 리네임", subtitle: "FSEvents 폴더 자동 정리 · 정규식 일괄 리네임 · 원클릭 롤백", category: "생산성"),
                LocalizedModuleMeta(name: "Auto Folder", subtitle: "FSEvents folder automation, regex batch rename & 1-click undo", category: "Productivity")
            ),
            FlagshipCatalog.expanderID: (
                LocalizedModuleMeta(name: "텍스트 확장 · 스니펫", subtitle: "키워드 트리거 즉시 확장 · 동적 변수 매크로 · Espanso 호환", category: "생산성"),
                LocalizedModuleMeta(name: "Text Expander", subtitle: "Instant keyword expansion, dynamic macros & Espanso YAML", category: "Productivity")
            ),
            FlagshipCatalog.soulverID: (
                LocalizedModuleMeta(name: "자연어 계산 노트", subtitle: "변수 · 퍼센트 할인 · 평수/단위 · 오프라인 환율 · 날짜 계산", category: "생산성"),
                LocalizedModuleMeta(name: "Smart Calc Note", subtitle: "Natural-language math, variables, units, FX & date notepad", category: "Productivity")
            ),
            FlagshipCatalog.presenterID: (
                LocalizedModuleMeta(name: "집중 디밍 · 발표", subtitle: "HazeOver 배경 디밍 · KeyCastr 단축키 HUD · 화면 판서", category: "미디어"),
                LocalizedModuleMeta(name: "Presenter Studio", subtitle: "Background focus dimming, shortcut KeyCastr & screen drawing", category: "Media")
            ),
            FlagshipCatalog.wellnessID: (
                LocalizedModuleMeta(name: "미러 · 눈 휴식 · 타건음", subtitle: "즉석 웹캠 거울 · 20-20-20 눈 휴식 · 0MB 기계식 타건음 DSP", category: "협업"),
                LocalizedModuleMeta(name: "Wellness Studio", subtitle: "Instant webcam mirror, 20-20-20 eye breaks & mechanical DSP", category: "Collaboration")
            ),
            FlagshipCatalog.timeTrackID: (
                LocalizedModuleMeta(name: "자동 타임 트래커", subtitle: "100% 로컬 자동 시간 추적 · 유휴 절단 · 집중 점수 · CSV", category: "생산성"),
                LocalizedModuleMeta(name: "Time Tracker", subtitle: "Private auto activity tracking, focus score & CSV reports", category: "Productivity")
            ),
            FlagshipCatalog.netGuardID: (
                LocalizedModuleMeta(name: "네트워크 · 보안 가드", subtitle: "외부 소켓 감시 · LaunchAgent 서명 감사 · Wi-Fi SNR 진단", category: "보안"),
                LocalizedModuleMeta(name: "NetGuard Pro", subtitle: "Outbound socket monitor, startup code-sign audit & Wi-Fi SNR", category: "Security")
            ),
            FlagshipCatalog.linkRouterID: (
                LocalizedModuleMeta(name: "스마트 링크 라우터", subtitle: "도메인별 브라우저 분기 · 30종 이상 URL 트래커 세탁", category: "생산성"),
                LocalizedModuleMeta(name: "Link Router", subtitle: "Route URLs by domain & strip 30+ tracking parameters", category: "Productivity")
            ),
            FlagshipCatalog.pdfStudioID: (
                LocalizedModuleMeta(name: "PDF 프로 스튜디오", subtitle: "PDFKit 온디바이스 병합 · 분할 · 72~200 DPI 압축 · AES 암호화", category: "미디어"),
                LocalizedModuleMeta(name: "PDF Studio", subtitle: "On-device PDF merge, split, squeeze compression & AES lock", category: "Media")
            ),
            FlagshipCatalog.mediaConvID: (
                LocalizedModuleMeta(name: "미디어 · 아카이브 · 트윅", subtitle: "이미지·MP4 변환 · EXIF 제거 · 클린 ZIP · Mac 슈퍼차지 트윅", category: "미디어"),
                LocalizedModuleMeta(name: "Media & Archive", subtitle: "Fast media conversion, clean ZIP archives & Mac tweaks", category: "Media")
            ),
            FlagshipCatalog.popActionsID: (
                LocalizedModuleMeta(name: "선택 텍스트 팝업 액션", subtitle: "드래그 선택 팝업 바 · 즉시 계산 · URL 세탁 · TTS", category: "생산성"),
                LocalizedModuleMeta(name: "Pop Actions", subtitle: "Floating selection bar, Smart Calc, URL clean & TTS", category: "Productivity")
            ),
            FlagshipCatalog.voiceNoteID: (
                LocalizedModuleMeta(name: "온디바이스 음성 · 자막", subtitle: "오프라인 음성 받아쓰기 · 파일 전사 · SRT/VTT 내보내기", category: "미디어"),
                LocalizedModuleMeta(name: "VoiceNote & Subtitles", subtitle: "On-device dictation, audio transcription & SRT/VTT export", category: "Media")
            ),
            FlagshipCatalog.dialogJumpID: (
                LocalizedModuleMeta(name: "대화상자 빠른 폴더 점프", subtitle: "열기·저장 대화상자 감지 · ⌘1~⌘9 즐겨찾기 · Finder 점프", category: "생산성"),
                LocalizedModuleMeta(name: "Dialog Quick Jump", subtitle: "Open/Save dialog favorites, ⌘1-9 shortcuts & Finder jump", category: "Productivity")
            )
        ]

        if let pair = table[id] {
            return lang == .ko ? pair.ko : pair.en
        }
        return LocalizedModuleMeta(
            name: fallback?.name ?? id,
            subtitle: fallback?.subtitle ?? "",
            category: fallback?.category ?? t("marketplace.community", lang: lang)
        )
    }
}

extension PurgeAuditReport {
    public func localizedRemainder(lang: ResolvedLanguage) -> String {
        guard measurementComplete == true, let remainingItemCount else {
            var parts = [L10n.t("monitor.purge_unknown", lang: lang)]
            // A recorded item count is present only after storage and settings
            // measurement succeeded. Credentials can still be unavailable.
            if let items = remainingItemCount {
                parts.append(L10n.tf("monitor.purge_items", lang: lang, items))
                parts.append(L10n.tf("monitor.purge_known_bytes", lang: lang, totalRemainingBytes))
            }
            // In older or incomplete receipts, zero can mean unavailable. A
            // positive count is still actionable evidence of remaining data.
            if remainingKVRows > 0 || remainingItemCount != nil {
                parts.append(L10n.tf("monitor.purge_known_settings", lang: lang, remainingKVRows))
            }
            if remainingKeychainSecrets > 0 {
                parts.append(L10n.tf("monitor.purge_known_credentials", lang: lang, remainingKeychainSecrets))
            }
            return parts.joined(separator: " · ")
        }
        return L10n.tf("monitor.purge_items", lang: lang, remainingItemCount) + " · " +
            L10n.tf("monitor.purge_remaining", lang: lang, totalRemainingBytes, remainingKVRows, remainingKeychainSecrets)
    }
}
