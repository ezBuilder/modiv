import ModivBrokers
import ModivCore
import SwiftUI

/// 공식 네이티브 플래그십 스튜디오 12종이 구현하는 3-서피스 표준 프로토콜.
@MainActor
public protocol FlagshipStudioModule {
    static var pluginID: String { get }

    /// 메인 허브 전용 풀 스튜디오 뷰 (1280x800 ~ 640x480 반응형)
    func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView

    /// 메뉴바 팝오버 전용 컴팩트 제어 뷰 (376x590 최적화)
    func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView

    /// 상태바 필에 고정 시 표시할 경량 요약 문자열 (<= 24자, 메인 스레드 블로킹 금지)
    func liveMenuBarSummary() -> String

    /// 현재 스튜디오/브로커가 점유 중인 인메모리 캐시 바이트 실측치
    func estimatedMemoryBytes() -> UInt64

    /// 활성화 / 제한 모드 일시정지 / 0-Byte 삭제 시 리소스 완전 해제
    func activate(host: PluginHost)
    func suspend()
    func teardown()
}

/// 12종 네이티브 플래그십 스튜디오 중앙 레지스트리 및 라우터.
@MainActor
public final class FlagshipStudioRouter {
    public static let shared = FlagshipStudioRouter()

    /// 상주 코어 엔진(`Modiv --core-daemon`)이 백그라운드 훅(EventTap/HID/IOPMAssertion)을 담당 중인지 여부.
    /// true일 때 UI 프로세스는 중복 훅을 띄우지 않고 코어 데몬에 설정 변경만 즉시 IPC 동기화한다.
    public var isCoreDelegatedToDaemon: Bool = false

    private var modules: [String: any FlagshipStudioModule] = [:]
    private var lastKnownActiveIDs: Set<String> = []

    public init(registerBuiltIns: Bool = true) {
        if registerBuiltIns {
            registerAllBuiltInFlagships()
        }
    }

    /// 공식 네이티브 플래그십 스튜디오 12종 전체 등록.
    public func registerAllBuiltInFlagships() {
        let builtIns: [any FlagshipStudioModule] = [
            ClipboardFlagshipModule(),
            StatsFlagshipModule(),
            CleanerFlagshipModule(),
            CaptureFlagshipModule(),
            ShelfFlagshipModule(),
            DisplayFlagshipModule(),
            AudioFlagshipModule(),
            PowerFlagshipModule(),
            WindowFlagshipModule(),
            MeetingFlagshipModule(),
            InputFlagshipModule(),
            DevOpsFlagshipModule(),
            MXMouseFlagshipModule(),
            AutoFolderFlagshipModule(),
            TextExpanderFlagshipModule(),
            SmartCalcFlagshipModule(),
            PresenterFlagshipModule(),
            WellnessFlagshipModule(),
            TimeTrackFlagshipModule(),
            NetGuardFlagshipModule(),
            LinkRouterFlagshipModule(),
            PDFStudioFlagshipModule(),
            MediaArchiveFlagshipModule(),
            PopActionsFlagshipModule(),
            VoiceNoteFlagshipModule(),
            DialogJumpFlagshipModule()
        ]
        for mod in builtIns {
            register(mod)
        }
    }

    /// 스튜디오 모듈을 중앙 라우터에 등록한다.
    public func register(_ module: any FlagshipStudioModule) {
        let id = type(of: module).pluginID
        modules[id] = module
    }

    public func unregister(pluginID: String) {
        if let mod = modules.removeValue(forKey: pluginID) {
            mod.teardown()
        }
    }

    public func module(for pluginID: String) -> (any FlagshipStudioModule)? {
        modules[pluginID]
    }

    public var registeredIDs: [String] {
        modules.keys.sorted()
    }

    /// `PluginHost`의 플래그십 라이프사이클·메뉴바 요약·실측 메모리·클립보드 이벤트 콜백을 완전 바인딩한다.
    public func wireHost(_ host: PluginHost) {
        if modules.count < FlagshipCatalog.all.count {
            registerAllBuiltInFlagships()
        }
        host.onFlagshipLifecycle = { [weak self, weak host] pluginID, event in
            guard let self, let host else { return }
            self.handleLifecycle(pluginID: pluginID, event: event, host: host)
        }
        host.onFlagshipMenuBarSummary = { [weak self] pluginID in
            self?.liveMenuBarSummary(for: pluginID)
        }
        host.onFlagshipMemoryBytes = { [weak self] pluginID in
            self?.estimatedMemoryBytes(for: pluginID)
        }
        host.onFlagshipClipboardEvent = { [weak host] text, _, sourceApp, pasteboardTypes in
            let id = FlagshipCatalog.clipboardID
            guard let host, host.installedPlugins[id]?.state == .active,
                  (try? host.vault.getKV(pluginID: id, key: "history_consent")) == "true" else { return }
            _ = ClipboardProBroker.shared.ingestText(
                text,
                sourceAppName: sourceApp,
                pasteboardTypes: pasteboardTypes
            )
        }
    }

    public func handleLifecycle(pluginID: String, event: FlagshipLifecycleEvent, host: PluginHost) {
        guard let mod = modules[pluginID] else { return }
        switch event {
        case .activate:
            lastKnownActiveIDs.insert(pluginID)
            if isCoreDelegatedToDaemon {
                CoreDaemonController.shared.scheduleSyncNotification(pluginID: "_all")
                return
            }
            mod.activate(host: host)
        case .suspend:
            lastKnownActiveIDs.remove(pluginID)
            mod.suspend()
            if pluginID == FlagshipCatalog.clipboardID {
                ClipboardStudioStore.shared.maintainPausedVault(host: host)
            }
            if isCoreDelegatedToDaemon {
                CoreDaemonController.shared.scheduleSyncNotification(pluginID: "_all")
            }
        case .teardown:
            lastKnownActiveIDs.remove(pluginID)
            mod.teardown()
            if isCoreDelegatedToDaemon {
                CoreDaemonController.shared.scheduleSyncNotification(pluginID: "_all")
            }
        }
    }

    /// 코어 데몬이 리더를 인수했을 때 UI 프로세스의 중복 EventTap·HID·타이머를 즉시 정지한다.
    public func suspendAllForDaemonDelegation() {
        for (_, mod) in modules {
            mod.suspend()
        }
    }

    /// 코어 데몬 종료 시 UI 프로세스가 모든 활성 모듈을 0ms 끊김 없이 즉시 재활성화한다.
    public func reactivateAllFromDelegation(host: PluginHost) {
        for plugin in host.installedPlugins.values where plugin.state == .active {
            if let mod = modules[plugin.id] {
                lastKnownActiveIDs.insert(plugin.id)
                mod.activate(host: host)
            }
        }
    }

    public func liveMenuBarSummary(for pluginID: String) -> String? {
        guard let mod = modules[pluginID] else { return nil }
        let raw = mod.liveMenuBarSummary().trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? nil : String(raw.prefix(24))
    }

    public func estimatedMemoryBytes(for pluginID: String) -> UInt64? {
        modules[pluginID]?.estimatedMemoryBytes()
    }

    public func hubView(
        for pluginID: String,
        host: PluginHost,
        appState: ModivAppState,
        availableWidth: CGFloat
    ) -> AnyView {
        if let mod = modules[pluginID] {
            return mod.makeHubStudioView(host: host, appState: appState, availableWidth: availableWidth)
        }
        return AnyView(
            FlagshipFallbackStudioView(
                pluginID: pluginID,
                host: host,
                appState: appState,
                availableWidth: availableWidth
            )
        )
    }

    public func popoverView(
        for pluginID: String,
        host: PluginHost,
        appState: ModivAppState
    ) -> AnyView {
        if let mod = modules[pluginID] {
            return mod.makePopoverCompactView(host: host, appState: appState)
        }
        return AnyView(
            FlagshipFallbackPopoverView(
                pluginID: pluginID,
                host: host,
                appState: appState
            )
        )
    }

    public func teardownAll() {
        for mod in modules.values {
            mod.teardown()
        }
    }
}

/// 미등록 플래그십 ID를 위한 안전 폴백 스튜디오 뷰.
private struct FlagshipFallbackStudioView: View {
    let pluginID: String
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    var body: some View {
        let manifest = host.installedPlugins[pluginID]?.manifest ?? FlagshipCatalog.manifest(for: pluginID)
        let meta = L10n.localizedModuleMeta(id: pluginID, lang: appState.lang, fallback: manifest)
        let tint = M.categoryTint(manifest?.category ?? "")

        FlagshipEmptyState(
            icon: manifest?.iconSymbol ?? "square.grid.2x2",
            title: meta.name,
            subtitle: L10n.tf("store.router.module_not_registered", lang: appState.lang, pluginID)
        )
        .tint(tint)
    }
}

private struct FlagshipFallbackPopoverView: View {
    let pluginID: String
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState

    var body: some View {
        let manifest = host.installedPlugins[pluginID]?.manifest ?? FlagshipCatalog.manifest(for: pluginID)
        let meta = L10n.localizedModuleMeta(id: pluginID, lang: appState.lang, fallback: manifest)
        VStack(spacing: 8) {
            Glyph(manifest?.iconSymbol ?? "square.grid.2x2", 22).foregroundStyle(M.accent)
            Text(meta.name).font(M.Fonts.title)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(M.cell, in: M.shape(16))
    }
}
