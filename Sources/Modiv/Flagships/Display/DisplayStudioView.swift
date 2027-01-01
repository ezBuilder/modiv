import CoreGraphics
import ModivBrokers
import ModivCore
import SwiftUI

/// #6 디스플레이 프로 공식 네이티브 플래그십 모듈 계약 구현.
@MainActor
public struct DisplayFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.displayID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(DisplayStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(DisplayPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let mainB = Int((DisplayBroker.shared.brightness(for: CGMainDisplayID()) * 100).rounded())
        let count = DisplayBroker.shared.listDisplays().count
        if count > 1 {
            return "\(count) Disp · \(mainB)%"
        }
        return "Disp \(mainB)%"
    }

    public func estimatedMemoryBytes() -> UInt64 {
        DisplayBroker.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        DisplayDDCAdapter.shared.refreshAVServices()
        // 백그라운드에서 외장 모니터 실제 하드웨어 밝기·명암·음량·입력소스를 즉시 읽어 동기화
        DisplayBroker.shared.probeAllExternalDisplaysAsync(includeFineTuning: false)
        // 전원 재투입·절전 복귀 시 DDC 밝기 자동 복원 엔진 시작/핫리로드 (코어 데몬 24/7 무중단 동작)
        let restoreConfig = Self.loadAutoRestoreConfig(from: host.vault)
        let vaultRef = host.vault
        DisplayBrightnessRestoreEngine.shared.start(
            config: restoreConfig,
            onPersist: { updated in
                Self.saveAutoRestoreConfig(updated, to: vaultRef)
            }
        )
        // 토폴로지 기반 자동 프로필 전환 코디네이터 시작 (뷰 독립, 기본값 OFF)
        let savedProfiles = Self.loadProfiles(from: host.vault)
        let autoProfileConfig = Self.loadAutoProfileConfig(from: host.vault)
        DisplayAutoProfileCoordinator.shared.activate(
            profiles: savedProfiles,
            config: autoProfileConfig
        )
        // 설치 즉시 앱에 안 들어가도 외장 모니터 밝기/볼륨 키 라우팅 자동 활성화 (명시적으로 끈 경우만 제외)
        let keyRouting = (try? host.vault.getKV(pluginID: Self.pluginID, key: "keyboard_routing_enabled")) != "false"
        let syncB = (try? host.vault.getKV(pluginID: Self.pluginID, key: "sync_brightness")) == "true"
        let ddcAudio = (try? host.vault.getKV(pluginID: Self.pluginID, key: "route_ddc_audio_keys")) != "false"
        if keyRouting {
            DisplayBroker.shared.enableMediaKeyRouting(
                owner: Self.pluginID,
                syncBrightness: syncB,
                routeDDCAudioKeys: ddcAudio
            )
        }
    }

    public func suspend() {
        DisplayAutoProfileCoordinator.shared.suspend()
        DisplayBrightnessRestoreEngine.shared.stop()
        DisplayBroker.shared.disableMediaKeyRouting()
        DisplayBroker.shared.stopReconfigurationObserver()
    }

    nonisolated static func loadAutoRestoreConfig(from vault: VaultStorage) -> DisplayAutoRestoreConfig {
        guard let raw = try? vault.getKV(pluginID: FlagshipCatalog.displayID, key: "auto_restore_targets_json"),
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(DisplayAutoRestoreConfig.self, from: data) else {
            return .defaultConfig
        }
        return decoded
    }

    nonisolated static func saveAutoRestoreConfig(_ config: DisplayAutoRestoreConfig, to vault: VaultStorage) {
        guard let data = try? JSONEncoder().encode(config),
              let str = String(data: data, encoding: .utf8) else { return }
        try? vault.setKV(pluginID: FlagshipCatalog.displayID, key: "auto_restore_targets_json", value: str)
    }

    nonisolated static func loadProfiles(from vault: VaultStorage) -> [DisplayEnvironmentProfile] {
        guard let raw = try? vault.getKV(pluginID: FlagshipCatalog.displayID, key: "profiles_json") else {
            return []
        }
        let res = ResilientListDecoder.decodeList(
            DisplayEnvironmentProfile.self,
            from: raw,
            isValid: { !$0.topologySignature.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        )
        if res.hasLoss {
            try? vault.setKV(
                pluginID: FlagshipCatalog.displayID,
                key: ResilientPersistenceGuard.backupKVKey(for: "profiles_json"),
                value: raw
            )
        }
        if res.isCorrupted {
            return []
        }
        return res.items
    }

    nonisolated static func saveProfiles(_ profiles: [DisplayEnvironmentProfile], to vault: VaultStorage) {
        guard let data = try? JSONEncoder().encode(profiles),
              let str = String(data: data, encoding: .utf8) else { return }
        try? vault.setKV(pluginID: FlagshipCatalog.displayID, key: "profiles_json", value: str)
    }

    nonisolated static func loadAutoProfileConfig(from vault: VaultStorage) -> DisplayAutoProfileConfig {
        guard let raw = try? vault.getKV(pluginID: FlagshipCatalog.displayID, key: "auto_profile_config_json"),
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(DisplayAutoProfileConfig.self, from: data) else {
            return DisplayAutoProfileConfig()
        }
        return decoded
    }

    nonisolated static func saveAutoProfileConfig(_ config: DisplayAutoProfileConfig, to vault: VaultStorage) {
        guard let data = try? JSONEncoder().encode(config),
              let str = String(data: data, encoding: .utf8) else { return }
        try? vault.setKV(pluginID: FlagshipCatalog.displayID, key: "auto_profile_config_json", value: str)
    }

    public func teardown() {
        DisplayAutoProfileCoordinator.shared.teardown()
        suspend()
        DisplayBroker.shared.destroyAllVirtualDisplays()
        DisplayDDCAdapter.shared.resetAllSoftwareGamma()
    }
}

private enum DisplayStudioTab: String, CaseIterable, Hashable {
    case controls
    case colorAndPro
    case resolution
    case virtualAndProfiles

    func label(lang: ResolvedLanguage) -> String {
        switch self {
        case .controls: return L10n.t("display.tab.controls", lang: lang)
        case .colorAndPro: return L10n.t("display.tab.color_pro", lang: lang)
        case .resolution: return L10n.t("display.tab.resolution", lang: lang)
        case .virtualAndProfiles: return L10n.t("display.tab.virtual_profiles", lang: lang)
        }
    }
}

struct DisplayStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @ObservedObject private var autoProfileCoordinator = DisplayAutoProfileCoordinator.shared
    let availableWidth: CGFloat

    @State private var tab: DisplayStudioTab = .controls
    @State private var nodes: [DisplayTopologyNode] = []
    @State private var selectedDisplayID: CGDirectDisplayID = CGMainDisplayID()
    @State private var modes: [DisplayModeOption] = []
    @State private var hiDPIOnlyFilter: Bool = false

    @State private var brightnessValue: Double = 90
    @State private var contrastValue: Double = 75
    @State private var speakerVolumeValue: Double = 50
    @State private var isAudioMuted: Bool = false
    @State private var allowUltraLowDimming: Bool = true

    @State private var redGain: Double = 100
    @State private var greenGain: Double = 100
    @State private var blueGain: Double = 100
    @State private var sharpnessValue: Double = 50
    @State private var sharpnessMax: Int = 100
    @State private var activeColorPreset: UInt16?
    @State private var currentSnapshot: DDCHardwareSnapshot?
    @State private var isProbingHardware: Bool = false
    @State private var probeGeneration: Int = 0
    @State private var isSyncingFromHardware: Bool = false

    @State private var colorProfiles: [ColorSyncProfileInfo] = []
    @State private var currentProfileURL: URL?
    @State private var currentProfileName: String = "Default"

    @State private var keyboardRoutingEnabled: Bool = false
    @State private var syncBrightness: Bool = false
    @State private var routeDDCAudioKeys: Bool = false
    @State private var autoProfileConfig: DisplayAutoProfileConfig = DisplayAutoProfileConfig()
    @State private var inputMonitoringGranted: Bool = PermissionCenter.shared.isGranted(.inputMonitoring)

    @State private var profiles: [DisplayEnvironmentProfile] = []
    @State private var newProfileName: String = ""
    @State private var virtualDisplays: [VirtualDisplayRecord] = []
    @State private var virtualDisplaySupported: Bool = DisplayBroker.shared.isVirtualDisplaySupported()
    @State private var autoRestoreConfig: DisplayAutoRestoreConfig = .defaultConfig
    @State private var isRestoringNow: Bool = false
    @State private var restoreNotificationToken: NSObjectProtocol?

    @State private var pendingBrightnessWork: DispatchWorkItem?
    @State private var pendingContrastWork: DispatchWorkItem?
    @State private var pendingVolumeWork: DispatchWorkItem?
    @State private var pendingRGBWork: DispatchWorkItem?
    @State private var pendingSharpnessWork: DispatchWorkItem?

    private var lang: ResolvedLanguage { appState.lang }
    private let pluginID = FlagshipCatalog.displayID

    private var selectedNode: DisplayTopologyNode? {
        nodes.first(where: { $0.id == selectedDisplayID }) ?? nodes.first
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if keyboardRoutingEnabled && !inputMonitoringGranted {
                    FlagshipPermissionBanner(kind: .inputMonitoring, lang: appState.lang) {
                        inputMonitoringGranted = PermissionCenter.shared.isGranted(.inputMonitoring)
                    }
                }

                topologyVisualCard

                HStack(spacing: 10) {
                    FlagshipTabBar(items: DisplayStudioTab.allCases, selection: $tab) { item in
                        item.label(lang: lang)
                    }
                    Spacer(minLength: 6)
                    StatusPill(
                        label: L10n.tf("display.header.active_count", lang: lang, nodes.count),
                        icon: "display.2",
                        tone: .accent
                    )
                    Tool("arrow.clockwise", L10n.t("display.header.refresh_ddc", lang: lang), side: 30) {
                        DisplayDDCAdapter.shared.refreshAVServices()
                        refreshDisplays()
                        probeAllExternalDisplays(includeFineTuning: true)
                    }
                }

                switch tab {
                case .controls:
                    ddcControlsTab
                case .colorAndPro:
                    colorAndProTab
                case .resolution:
                    hiDPIResolutionTab
                case .virtualAndProfiles:
                    virtualAndProfilesTab
                }
            }
            .padding(.bottom, 16)
        }
        .onAppear {
            loadPersistedState()
            colorProfiles = DisplayBroker.shared.listColorProfiles()
            refreshDisplays()
            probeAllExternalDisplays(includeFineTuning: true)
            DisplayBroker.shared.setReconfigurationObserver(id: "display.studio_view") { updated in
                DispatchQueue.main.async {
                    nodes = updated
                    syncSlidersWithSelected()
                    probeAllExternalDisplays(includeFineTuning: false)
                }
            }
            if restoreNotificationToken == nil {
                restoreNotificationToken = DistributedNotificationCenter.default().addObserver(
                    forName: DisplayBrightnessRestoreEngine.restoredDistributedNotification,
                    object: nil,
                    queue: .main
                ) { _ in
                    Task { @MainActor in
                        autoRestoreConfig = DisplayFlagshipModule.loadAutoRestoreConfig(from: host.vault)
                        if let sel = selectedNode, !sel.isBuiltIn {
                            probeSingleDisplay(sel.id, includeFineTuning: false)
                        }
                    }
                }
            }
        }
        .onDisappear {
            DisplayBroker.shared.setReconfigurationObserver(id: "display.studio_view", onChange: nil)
            if let token = restoreNotificationToken {
                DistributedNotificationCenter.default().removeObserver(token)
                restoreNotificationToken = nil
            }
        }
    }

    // MARK: - Multi-Monitor Visual Topology Card

    private var topologyVisualCard: some View {
        FlagshipSectionCard(
            title: L10n.t("display.topology.title", lang: lang),
            icon: "rectangle.3.group",
            tint: FlagshipPalette.cyan,
            padding: 14,
            radius: 16,
            headerTrailing: {
                ZStack(alignment: .trailing) {
                    if isProbingHardware {
                        HStack(spacing: 5) {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.72)
                                .frame(width: 12, height: 12)
                            Text(L10n.t("display.topology.reading_ddc", lang: lang))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(M.accent)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(M.accent.opacity(0.14), in: Capsule())
                    } else if let sel = selectedNode, sel.hardwareSynced && !sel.isBuiltIn {
                        StatusPill(label: L10n.t("display.topology.hw_synced", lang: lang), icon: "checkmark.seal.fill", tone: .ok)
                            .frame(height: 24)
                    } else {
                        Color.clear.frame(width: 1, height: 24)
                    }
                }
                .frame(height: 24, alignment: .trailing)
                .transaction { $0.animation = nil }
            }
        ) {
            if nodes.isEmpty {
                FlagshipEmptyState(
                    icon: "display",
                    title: L10n.t("display.topology.empty_title", lang: lang),
                    subtitle: L10n.t("display.topology.empty_sub", lang: lang)
                )
            } else {
                GeometryReader { geo in
                    let layoutRects = normalizedTopologyRects(for: nodes, in: geo.size)
                    ZStack(alignment: .topLeading) {
                        M.shape(14).fill(M.over)

                        ForEach(nodes) { node in
                            if let rect = layoutRects[node.id] {
                                let isSelected = node.id == selectedNode?.id
                                Button {
                                    selectedDisplayID = node.id
                                    syncSlidersWithSelected()
                                    if !node.isBuiltIn && node.supportsDDC {
                                        probeSingleDisplay(node.id, includeFineTuning: true)
                                    }
                                } label: {
                                    VStack(spacing: 3) {
                                        HStack(spacing: 4) {
                                            if node.isMain {
                                                Glyph("star.fill", 9.5)
                                                    .foregroundStyle(isSelected ? Color.white : FlagshipPalette.amber)
                                            }
                                            Text(node.name)
                                                .font(M.Fonts.small)
                                                .foregroundStyle(isSelected ? Color.white : M.ink)
                                                .lineLimit(1)
                                                .minimumScaleFactor(0.8)
                                            if node.isProtected {
                                                Glyph("lock.shield.fill", 9)
                                                    .foregroundStyle(isSelected ? Color.white.opacity(0.9) : FlagshipPalette.indigo)
                                            }
                                        }
                                        Text(verbatim: "\(node.width)×\(node.height) · \(Int(node.refreshRate.rounded()))Hz")
                                            .font(M.Fonts.mono(9.5))
                                            .foregroundStyle(isSelected ? Color.white.opacity(0.88) : M.sub)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.82)
                                        HStack(spacing: 5) {
                                            Text("\(Int((node.brightness * 100).rounded()))%")
                                                .font(M.Fonts.mono(9.5))
                                                .fontWeight(.semibold)
                                                .foregroundStyle(isSelected ? Color.white : FlagshipPalette.cyan)
                                            if node.isHiDPI {
                                                Text("HiDPI")
                                                    .font(M.Fonts.caption)
                                                    .foregroundStyle(isSelected ? Color.white.opacity(0.9) : M.ok)
                                            }
                                            if node.isHDREnabled {
                                                Text("HDR")
                                                    .font(M.Fonts.caption)
                                                    .foregroundStyle(isSelected ? Color.white : FlagshipPalette.amber)
                                            }
                                            if node.isMirrored {
                                                Text(L10n.t("display.badge.mirror", lang: lang))
                                                    .font(M.Fonts.caption)
                                                    .foregroundStyle(isSelected ? Color.white.opacity(0.9) : FlagshipPalette.indigo)
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .frame(width: rect.width, height: rect.height)
                                    .background(
                                        M.shape(12)
                                            .fill(isSelected ? M.primaryFill : M.card)
                                            .shadow(color: Color.black.opacity(isSelected ? 0.22 : 0.08), radius: isSelected ? 8 : 4, y: 2)
                                    )
                                }
                                .buttonStyle(.plain)
                                .offset(x: rect.minX, y: rect.minY)
                            }
                        }
                    }
                }
                .frame(height: 184)

                if let sel = selectedNode {
                    HStack(spacing: 8) {
                        StatusPill(label: sel.name, icon: sel.isBuiltIn ? "laptopcomputer" : "display", tone: .accent)
                        StatusPill(
                            label: methodBadgeLabel(sel.controlMethod),
                            icon: "bolt.horizontal.fill",
                            tone: sel.controlMethod == .ddcHardware || sel.controlMethod == .displayServices ? .ok : .warn
                        )
                        if sel.isHiDPI {
                            StatusPill(label: "HiDPI \(sel.pixelWidth)×\(sel.pixelHeight)", tone: .neutral)
                        }
                        if sel.rotationDegrees != 0 {
                            StatusPill(label: "\(sel.rotationDegrees)°", icon: "rotate.right", tone: .neutral)
                        }
                        Spacer()
                        Text(verbatim: "ID \(sel.id)")
                            .font(M.Fonts.metric)
                            .foregroundStyle(M.sub)
                    }
                    .frame(height: 26)
                }
            }
        }
    }

    // MARK: - Tab 1: Quick Actions + DDC Brightness / Contrast / Volume / Input Source

    private var ddcControlsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sel = selectedNode {
                FlagshipSectionCard(
                    title: L10n.tf("display.quick.title", lang: lang, sel.name),
                    icon: "bolt.fill",
                    tint: FlagshipPalette.primary
                ) {
                    DisplayQuickActionsBar(
                        node: sel,
                        snapshot: currentSnapshot,
                        isMuted: isAudioMuted,
                        isProbing: isProbingHardware,
                        lang: lang,
                        onSetMain: {
                            let ok = DisplayBroker.shared.setAsMainDisplay(sel.id)
                            refreshDisplays()
                            appState.showToast(
                                ok
                                    ? L10n.tf("display.toast.set_main_ok", lang: lang, sel.name)
                                    : L10n.t("display.toast.set_main_fail", lang: lang)
                            )
                        },
                        onToggleHDR: { enable in
                            let ok = DisplayBroker.shared.setHDREnabled(enable, for: sel.id)
                            refreshDisplays()
                            appState.showToast(
                                ok
                                    ? L10n.tf(enable ? "display.toast.hdr_on" : "display.toast.hdr_off", lang: lang, sel.name)
                                    : L10n.t("display.toast.hdr_fail", lang: lang)
                            )
                        },
                        onToggleMute: { muted in
                            isAudioMuted = muted
                            DispatchQueue.global(qos: .userInitiated).async {
                                _ = DisplayBroker.shared.setAudioMute(muted, for: sel.id)
                            }
                            appState.showToast(
                                L10n.tf(muted ? "display.toast.muted" : "display.toast.unmuted", lang: lang, sel.name)
                            )
                        },
                        onStandby: {
                            DispatchQueue.global(qos: .userInitiated).async {
                                let ok = DisplayBroker.shared.setMonitorStandby(true, for: sel.id)
                                DispatchQueue.main.async {
                                    appState.showToast(
                                        ok
                                            ? L10n.tf("display.toast.standby_ok", lang: lang, sel.name)
                                            : L10n.t("display.toast.standby_fail", lang: lang)
                                    )
                                }
                            }
                        },
                        onToggleProtection: { enable in
                            DisplayBroker.shared.setProtectionLock(enable, for: sel.id)
                            refreshDisplays()
                            appState.showToast(
                                L10n.tf(enable ? "display.toast.protect_on" : "display.toast.protect_off", lang: lang, sel.name)
                            )
                        },
                        onResyncHardware: {
                            probeSingleDisplay(sel.id, includeFineTuning: true)
                        }
                    )
                }

                FlagshipSectionCard(
                    title: L10n.tf("display.ctrl.title", lang: lang, sel.name),
                    icon: "sun.max.fill",
                    tint: FlagshipPalette.amber
                ) {
                    FlagshipSliderRow(
                        icon: "sun.max.fill",
                        tint: FlagshipPalette.amber,
                        title: L10n.t("display.ctrl.brightness", lang: lang),
                        valueLabel: "\(Int(brightnessValue.rounded()))%",
                        value: $brightnessValue,
                        range: (allowUltraLowDimming ? 5 : 0)...100,
                        step: 1
                    )
                    .onChange(of: brightnessValue) { _, next in
                        guard !isSyncingFromHardware else { return }
                        let scalar = Float(next / 100.0)
                        let pct = Int(next.rounded())
                        updateLocalBrightness(for: sel.id, level: scalar)
                        autoProfileCoordinator.recordManualEdit(displayKey: DisplayIdentityHelper.effectivePersistentKey(for: sel))
                        scheduleCoalescedDDCWrite(&pendingBrightnessWork) {
                            _ = DisplayBroker.shared.setBrightnessDetailed(scalar, for: sel.id, allowUltraLow: allowUltraLowDimming)
                            if !sel.isBuiltIn {
                                DisplayBrightnessRestoreEngine.shared.recordUserBrightness(
                                    pct,
                                    for: sel.id,
                                    displayName: sel.name,
                                    isBuiltIn: false
                                )
                                DispatchQueue.main.async {
                                    syncAndPersistAutoRestoreConfig()
                                }
                            }
                            if syncBrightness {
                                for other in nodes where other.id != sel.id {
                                    _ = DisplayBroker.shared.setBrightnessDetailed(scalar, for: other.id, allowUltraLow: allowUltraLowDimming)
                                    if !other.isBuiltIn {
                                        DisplayBrightnessRestoreEngine.shared.recordUserBrightness(
                                            pct,
                                            for: other.id,
                                            displayName: other.name,
                                            isBuiltIn: false
                                        )
                                    }
                                }
                                DispatchQueue.main.async {
                                    syncAndPersistAutoRestoreConfig()
                                }
                            }
                        }
                    }

                    FlagshipToggleRow(
                        icon: "moon.stars.fill",
                        tint: FlagshipPalette.indigo,
                        title: L10n.t("display.ctrl.ultralow_title", lang: lang),
                        subtitle: L10n.t("display.ctrl.ultralow_sub", lang: lang),
                        isOn: $allowUltraLowDimming
                    ) { next in
                        try? host.vault.setKV(pluginID: pluginID, key: "allow_ultra_low", value: next ? "true" : "false")
                        if !next && brightnessValue < 12 {
                            DisplayDDCAdapter.shared.resetSoftwareGamma(for: sel.id)
                        }
                    }

                    if !sel.isBuiltIn {
                        FlagshipSliderRow(
                            icon: "circle.lefthalf.filled",
                            tint: FlagshipPalette.cyan,
                            title: L10n.t("display.ctrl.contrast", lang: lang),
                            valueLabel: "\(Int(contrastValue.rounded()))%",
                            value: $contrastValue,
                            range: 0...100,
                            step: 1
                        )
                        .onChange(of: contrastValue) { _, next in
                            guard !isSyncingFromHardware else { return }
                            let pct = Int(next.rounded())
                            autoProfileCoordinator.recordManualEdit(displayKey: DisplayIdentityHelper.effectivePersistentKey(for: sel))
                            scheduleCoalescedDDCWrite(&pendingContrastWork) {
                                _ = DisplayBroker.shared.setContrast(pct, for: sel.id)
                                DisplayBrightnessRestoreEngine.shared.recordUserPictureSettings(
                                    for: sel.id,
                                    displayName: sel.name,
                                    contrast: pct
                                )
                                DispatchQueue.main.async {
                                    syncAndPersistAutoRestoreConfig()
                                }
                            }
                        }

                        FlagshipSliderRow(
                            icon: "speaker.wave.2.fill",
                            tint: FlagshipPalette.primary,
                            title: L10n.t("display.ctrl.speaker_vol", lang: lang),
                            valueLabel: "\(Int(speakerVolumeValue.rounded()))%",
                            value: $speakerVolumeValue,
                            range: 0...100,
                            step: 1
                        )
                        .onChange(of: speakerVolumeValue) { _, next in
                            guard !isSyncingFromHardware else { return }
                            let pct = Int(next.rounded())
                            scheduleCoalescedDDCWrite(&pendingVolumeWork) {
                                _ = DisplayBroker.shared.setSpeakerVolume(pct, for: sel.id)
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Action("arrow.counterclockwise", L10n.t("display.ctrl.reset_gamma", lang: lang), kind: .soft) {
                            DisplayDDCAdapter.shared.resetSoftwareGamma(for: sel.id)
                            refreshDisplays()
                            appState.showToast(L10n.t("display.toast.reset_gamma", lang: lang))
                        }
                        Spacer()
                        StatusPill(
                            label: sel.supportsDDC
                                ? L10n.t("display.ctrl.ioav_connected", lang: lang)
                                : (sel.isBuiltIn ? L10n.t("display.ctrl.native_ds", lang: lang) : L10n.t("display.ctrl.gamma_fallback", lang: lang)),
                            tone: sel.supportsDDC || sel.isBuiltIn ? .ok : .warn
                        )
                    }
                }

                if !sel.isBuiltIn {
                    let displayKey = DisplayBrightnessRestoreEngine.persistentKey(for: sel.id, name: sel.name)
                    let currentTarget = DisplayRestoreDecisionEngine.matchTarget(
                        forKey: displayKey,
                        name: sel.name,
                        in: autoRestoreConfig.targets
                    )
                    DisplayAutoRestoreCard(
                        selected: sel,
                        config: autoRestoreConfig,
                        target: currentTarget,
                        currentSliderBrightness: Int(brightnessValue.rounded()),
                        isRestoring: isRestoringNow,
                        lang: lang,
                        onToggleDisplayRestore: { enable in
                            updateAutoRestoreConfig { cfg in
                                if enable {
                                    cfg.globalEnabled = true
                                }
                                if var existing = DisplayRestoreDecisionEngine.matchTarget(
                                    forKey: displayKey,
                                    name: sel.name,
                                    in: cfg.targets
                                ) {
                                    existing.enabled = enable
                                    cfg.targets[existing.displayKey] = existing
                                } else if enable {
                                    cfg.targets[displayKey] = DisplayAutoRestoreTarget(
                                        displayKey: displayKey,
                                        displayName: sel.name,
                                        enabled: true,
                                        targetBrightness: Int(brightnessValue.rounded()),
                                        restorePictureSettings: false,
                                        targetContrast: Int(contrastValue.rounded()),
                                        targetColorPreset: activeColorPreset,
                                        targetRedGain: Int(redGain.rounded()),
                                        targetGreenGain: Int(greenGain.rounded()),
                                        targetBlueGain: Int(blueGain.rounded())
                                    )
                                }
                            }
                            appState.showToast(
                                enable
                                    ? L10n.tf("display.toast.restore_on", lang: lang, sel.name, Int(brightnessValue.rounded()))
                                    : L10n.tf("display.toast.restore_off", lang: lang, sel.name)
                            )
                        },
                        onToggleWatchdog: { enable in
                            updateAutoRestoreConfig { cfg in
                                cfg.watchdogEnabled = enable
                            }
                        },
                        onTogglePictureRestore: { enable in
                            updateAutoRestoreConfig { cfg in
                                if var existing = DisplayRestoreDecisionEngine.matchTarget(
                                    forKey: displayKey,
                                    name: sel.name,
                                    in: cfg.targets
                                ) {
                                    existing.restorePictureSettings = enable
                                    if enable {
                                        existing.targetContrast = Int(contrastValue.rounded())
                                        existing.targetColorPreset = activeColorPreset
                                        existing.targetRedGain = Int(redGain.rounded())
                                        existing.targetGreenGain = Int(greenGain.rounded())
                                        existing.targetBlueGain = Int(blueGain.rounded())
                                    }
                                    cfg.targets[existing.displayKey] = existing
                                }
                            }
                        },
                        onSaveCurrentAsTarget: {
                            let pct = Int(brightnessValue.rounded())
                            updateAutoRestoreConfig { cfg in
                                cfg.globalEnabled = true
                                let prev = DisplayRestoreDecisionEngine.matchTarget(
                                    forKey: displayKey,
                                    name: sel.name,
                                    in: cfg.targets
                                )
                                cfg.targets[displayKey] = DisplayAutoRestoreTarget(
                                    displayKey: displayKey,
                                    displayName: sel.name,
                                    enabled: true,
                                    targetBrightness: pct,
                                    restorePictureSettings: prev?.restorePictureSettings ?? false,
                                    targetContrast: Int(contrastValue.rounded()),
                                    targetColorPreset: activeColorPreset,
                                    targetRedGain: Int(redGain.rounded()),
                                    targetGreenGain: Int(greenGain.rounded()),
                                    targetBlueGain: Int(blueGain.rounded()),
                                    lastRestoredAtEpoch: prev?.lastRestoredAtEpoch,
                                    lastObservedBeforeRestore: prev?.lastObservedBeforeRestore,
                                    lastRestoredValue: prev?.lastRestoredValue,
                                    lastRestoreReason: prev?.lastRestoreReason
                                )
                            }
                            appState.showToast(
                                L10n.tf("display.toast.restore_saved", lang: lang, pct, sel.name)
                            )
                        },
                        onRestoreNow: {
                            isRestoringNow = true
                            DisplayBrightnessRestoreEngine.shared.restoreNow(
                                displayID: sel.id,
                                reason: "manual",
                                forceWrite: true
                            ) { outcomes in
                                DispatchQueue.main.async {
                                    isRestoringNow = false
                                    autoRestoreConfig = DisplayFlagshipModule.loadAutoRestoreConfig(from: host.vault)
                                    if let first = outcomes.first {
                                        if first.restored {
                                            let afterVal = first.verifiedAfter ?? first.targetBrightness
                                            appState.showToast(
                                                L10n.tf("display.toast.restore_now_ok", lang: lang, first.displayName, afterVal)
                                            )
                                            probeSingleDisplay(sel.id, includeFineTuning: false)
                                        } else {
                                            appState.showToast(
                                                L10n.tf("display.toast.restore_now_fail", lang: lang, first.displayName)
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    )

                    FlagshipSectionCard(
                        title: L10n.t("display.input.title", lang: lang),
                        icon: "cable.connector",
                        tint: FlagshipPalette.primary
                    ) {
                        FlowChipLayout(spacing: 8, rowSpacing: 8) {
                            ForEach(DisplayInputSource.allCases) { source in
                                let isCurrent = sel.activeInput == source
                                Action(source.iconSymbol, source.shortLabel, kind: isCurrent ? .primary : .soft) {
                                    autoProfileCoordinator.recordManualEdit(displayKey: DisplayIdentityHelper.effectivePersistentKey(for: sel))
                                    DispatchQueue.global(qos: .userInitiated).async {
                                        let res = DisplayBroker.shared.switchInputSource(source, for: sel.id)
                                        DispatchQueue.main.async {
                                            refreshDisplays()
                                            appState.showToast(
                                                res.isHardware
                                                    ? L10n.tf("display.toast.input_ok", lang: lang, sel.name, source.shortLabel)
                                                    : L10n.tf("display.toast.input_sent", lang: lang, source.shortLabel)
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: Color, ICC Profiles, Factory Reset & VCP Pro Console

    @ViewBuilder
    private var colorAndProTab: some View {
        if let sel = selectedNode {
            DisplayColorAndDDCProTab(
                selected: sel,
                snapshot: currentSnapshot,
                lang: lang,
                redGain: $redGain,
                greenGain: $greenGain,
                blueGain: $blueGain,
                sharpnessValue: $sharpnessValue,
                sharpnessMax: $sharpnessMax,
                activeColorPreset: $activeColorPreset,
                colorProfiles: colorProfiles,
                currentProfileURL: currentProfileURL,
                currentProfileName: currentProfileName,
                onRGBChange: {
                    guard !isSyncingFromHardware else { return }
                    let r = Int(redGain.rounded())
                    let g = Int(greenGain.rounded())
                    let b = Int(blueGain.rounded())
                    scheduleCoalescedDDCWrite(&pendingRGBWork) {
                        _ = DisplayBroker.shared.setRGBGain(r: r, g: g, b: b, for: sel.id)
                        DisplayBrightnessRestoreEngine.shared.recordUserPictureSettings(
                            for: sel.id,
                            displayName: sel.name,
                            rgb: (r, g, b)
                        )
                        DispatchQueue.main.async {
                            syncAndPersistAutoRestoreConfig()
                        }
                    }
                },
                onSharpnessChange: { val in
                    guard !isSyncingFromHardware else { return }
                    scheduleCoalescedDDCWrite(&pendingSharpnessWork) {
                        _ = DisplayBroker.shared.setSharpness(val, for: sel.id)
                    }
                },
                onSelectColorPreset: { preset in
                    activeColorPreset = preset.rawValue
                    DispatchQueue.global(qos: .userInitiated).async {
                        let ok = DisplayBroker.shared.setColorPreset(preset, for: sel.id)
                        if ok {
                            DisplayBrightnessRestoreEngine.shared.recordUserPictureSettings(
                                for: sel.id,
                                displayName: sel.name,
                                colorPreset: preset.rawValue
                            )
                        }
                        DispatchQueue.main.async {
                            if ok { syncAndPersistAutoRestoreConfig() }
                            appState.showToast(
                                ok
                                    ? L10n.tf("display.toast.color_temp_ok", lang: lang, preset.label)
                                    : L10n.tf("display.toast.color_temp_fail", lang: lang, preset.label)
                            )
                        }
                    }
                },
                onSelectColorProfile: { url in
                    let ok = DisplayBroker.shared.applyColorProfile(url: url, for: sel.id)
                    currentProfileURL = DisplayBroker.shared.currentColorProfileURL(for: sel.id)
                    currentProfileName = DisplayBroker.shared.currentColorProfileName(for: sel.id)
                    appState.showToast(
                        ok
                            ? L10n.tf("display.toast.icc_ok", lang: lang, currentProfileName)
                            : L10n.t("display.toast.icc_fail", lang: lang)
                    )
                },
                onFactoryReset: { kind in
                    DispatchQueue.global(qos: .userInitiated).async {
                        let ok = DisplayBroker.shared.factoryReset(kind: kind, for: sel.id)
                        if ok {
                            usleep(600_000)
                        }
                        DispatchQueue.main.async {
                            appState.showToast(
                                ok
                                    ? L10n.tf("display.toast.reset_sent", lang: lang, sel.name, factoryResetLabel(kind))
                                    : L10n.t("display.toast.reset_fail", lang: lang)
                            )
                            if ok {
                                probeSingleDisplay(sel.id, includeFineTuning: true)
                            }
                        }
                    }
                },
                onResetGamma: {
                    DisplayDDCAdapter.shared.resetSoftwareGamma(for: sel.id)
                    refreshDisplays()
                    appState.showToast(L10n.t("display.toast.reset_gamma", lang: lang))
                },
                onToast: { msg in
                    appState.showToast(msg)
                }
            )
        }
    }

    // MARK: - Tab 3: Rotation, Mirroring & HiDPI / Refresh Rate Matrix

    private var hiDPIResolutionTab: some View {
        let filteredModes = hiDPIOnlyFilter ? modes.filter(\.isHiDPI) : modes
        let cols = availableWidth < 660
            ? [GridItem(.flexible(minimum: 0), spacing: 8), GridItem(.flexible(minimum: 0), spacing: 8)]
            : Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8), count: 3)

        return VStack(alignment: .leading, spacing: 12) {
            if let sel = selectedNode {
                DisplayRotationAndMirrorSection(
                    selected: sel,
                    allNodes: nodes,
                    lang: lang,
                    onRotate: { deg in
                        let ok = DisplayBroker.shared.setRotation(deg, for: sel.id)
                        refreshDisplays()
                        appState.showToast(
                            ok
                                ? L10n.tf("display.toast.rot_ok", lang: lang, sel.name, deg)
                                : L10n.tf("display.toast.rot_fail", lang: lang, deg)
                        )
                    },
                    onSetMirror: { masterID in
                        let ok = DisplayBroker.shared.setMirroring(displayID: sel.id, masterID: masterID)
                        refreshDisplays()
                        appState.showToast(
                            ok
                                ? (masterID == nil ? L10n.t("display.toast.mirror_ext", lang: lang) : L10n.t("display.toast.mirror_on", lang: lang))
                                : L10n.t("display.toast.mirror_fail", lang: lang)
                        )
                    }
                )
            }

            FlagshipSectionCard(
                title: L10n.t("display.res.title", lang: lang),
                icon: "sparkles.tv",
                tint: FlagshipPalette.cyan,
                headerTrailing: {
                    Button {
                        hiDPIOnlyFilter.toggle()
                    } label: {
                        StatusPill(
                            label: hiDPIOnlyFilter
                                ? L10n.t("display.res.hidpi_only", lang: lang)
                                : L10n.tf("display.res.all_modes", lang: lang, modes.count),
                            tone: hiDPIOnlyFilter ? .accent : .neutral
                        )
                    }
                    .buttonStyle(.plain)
                }
            ) {
                if filteredModes.isEmpty {
                    Text(L10n.t("display.res.empty", lang: lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                } else {
                    LazyVGrid(columns: cols, spacing: 8) {
                        ForEach(filteredModes.prefix(24)) { mode in
                            Button {
                                guard let sel = selectedNode else { return }
                                autoProfileCoordinator.recordManualEdit(displayKey: DisplayIdentityHelper.effectivePersistentKey(for: sel))
                                let ok = DisplayBroker.shared.applyMode(
                                    width: mode.width,
                                    height: mode.height,
                                    isHiDPI: mode.isHiDPI,
                                    refreshRate: mode.refreshRate,
                                    for: sel.id
                                )
                                refreshDisplays()
                                appState.showToast(
                                    ok
                                        ? L10n.tf("display.toast.mode_ok", lang: lang, mode.label)
                                        : L10n.t("display.toast.mode_fail", lang: lang)
                                )
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(verbatim: "\(mode.width)×\(mode.height)")
                                            .font(M.Fonts.title.monospacedDigit())
                                            .foregroundStyle(mode.isCurrent ? .white : M.ink)
                                        Spacer()
                                        if mode.isHiDPI {
                                            Text("HiDPI")
                                                .font(M.Fonts.caption)
                                                .foregroundStyle(mode.isCurrent ? .white : M.ok)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(mode.isCurrent ? Color.white.opacity(0.20) : M.ok.opacity(0.14), in: Capsule())
                                        }
                                    }
                                    HStack {
                                        Text(verbatim: "\(Int(mode.refreshRate.rounded())) Hz")
                                            .font(M.Fonts.metric)
                                            .foregroundStyle(mode.isCurrent ? .white.opacity(0.88) : M.sub)
                                        Spacer()
                                        Text(verbatim: "\(mode.pixelWidth)×\(mode.pixelHeight)")
                                            .font(M.Fonts.mono(10))
                                            .foregroundStyle(mode.isCurrent ? .white.opacity(0.76) : M.quiet)
                                    }
                                }
                                .padding(11)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(mode.isCurrent ? M.primaryFill : M.over, in: M.shape(12))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 4: Virtual Display, Keyboard Routing & Environment Profiles

    private var virtualAndProfilesTab: some View {
        let currentTopologyKey = DisplayIdentityHelper.canonicalTopologyKey(for: nodes)
        return VStack(alignment: .leading, spacing: 12) {
            FlagshipSectionCard(
                title: L10n.t("display.key.title", lang: lang),
                icon: "keyboard",
                tint: FlagshipPalette.primary
            ) {
                FlagshipToggleRow(
                    icon: "sun.max.circle",
                    tint: FlagshipPalette.amber,
                    title: L10n.t("display.key.brightness_title", lang: lang),
                    subtitle: L10n.t("display.key.brightness_sub", lang: lang),
                    isOn: $keyboardRoutingEnabled
                ) { next in
                    try? host.vault.setKV(pluginID: pluginID, key: "keyboard_routing_enabled", value: next ? "true" : "false")
                    if next {
                        DisplayBroker.shared.enableMediaKeyRouting(
                            owner: pluginID,
                            syncBrightness: syncBrightness,
                            routeDDCAudioKeys: routeDDCAudioKeys
                        )
                    } else {
                        DisplayBroker.shared.disableMediaKeyRouting()
                    }
                }

                FlagshipToggleRow(
                    icon: "rectangle.2.swap",
                    tint: FlagshipPalette.cyan,
                    title: L10n.t("display.key.sync_title", lang: lang),
                    subtitle: L10n.t("display.key.sync_sub", lang: lang),
                    isOn: $syncBrightness
                ) { next in
                    try? host.vault.setKV(pluginID: pluginID, key: "sync_brightness", value: next ? "true" : "false")
                    DisplayBroker.shared.updateMediaKeyOptions(syncBrightness: next, routeDDCAudioKeys: routeDDCAudioKeys)
                }

                FlagshipToggleRow(
                    icon: "speaker.wave.2",
                    tint: FlagshipPalette.indigo,
                    title: L10n.t("display.key.vol_title", lang: lang),
                    subtitle: L10n.t("display.key.vol_sub", lang: lang),
                    isOn: $routeDDCAudioKeys
                ) { next in
                    try? host.vault.setKV(pluginID: pluginID, key: "route_ddc_audio_keys", value: next ? "true" : "false")
                    DisplayBroker.shared.updateMediaKeyOptions(syncBrightness: syncBrightness, routeDDCAudioKeys: next)
                }
            }

            FlagshipSectionCard(
                title: L10n.t("display.virt.title", lang: lang),
                icon: "macwindow.badge.plus",
                tint: FlagshipPalette.indigo
            ) {
                FlowChipLayout(spacing: 8, rowSpacing: 8) {
                    ForEach(VirtualDisplayPreset.allCases) { preset in
                        Action("plus.rectangle.on.rectangle", preset.label.text(lang: lang), kind: .soft) {
                            let res = DisplayBroker.shared.createVirtualDisplay(preset: preset)
                            virtualDisplays = DisplayBroker.shared.activeVirtualDisplays()
                            refreshDisplays()
                            appState.showToast(res.message.text(lang: lang))
                        }
                    }
                }

                if !virtualDisplaySupported {
                    StatusPill(
                        label: L10n.t("display.virt.unavailable", lang: lang),
                        icon: "info.circle",
                        tone: .warn
                    )
                }

                if !virtualDisplays.isEmpty {
                    ForEach(virtualDisplays) { v in
                        HStack {
                            Glyph("display", 14).foregroundStyle(FlagshipPalette.indigo)
                            Text(v.name).font(M.Fonts.label).foregroundStyle(M.ink)
                            StatusPill(label: "\(v.width)×\(v.height)", tone: .accent)
                            Spacer()
                            Action("xmark", L10n.t("display.virt.remove", lang: lang), kind: .destructive) {
                                _ = DisplayBroker.shared.destroyVirtualDisplay(id: v.id)
                                virtualDisplays = DisplayBroker.shared.activeVirtualDisplays()
                                refreshDisplays()
                            }
                        }
                        .padding(10)
                        .background(M.over, in: M.shape(11))
                    }
                }
            }

            DisplayProfilesSectionView(
                lang: lang,
                profiles: profiles,
                currentTopologyKey: currentTopologyKey,
                newProfileName: $newProfileName,
                autoSwitchEnabled: Binding(
                    get: { autoProfileConfig.enabled },
                    set: { autoProfileConfig.enabled = $0 }
                ),
                lastReport: autoProfileCoordinator.lastApplyReport,
                onSaveProfile: {
                    let title = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalName = title.isEmpty
                        ? L10n.tf("display.prof.default_name", lang: lang, profiles.count + 1)
                        : title
                    let captured = DisplayBroker.shared.captureCurrentProfile(name: finalName, bindCurrentTopology: false)
                    profiles.insert(captured, at: 0)
                    newProfileName = ""
                    persistProfiles()
                    appState.showToast(L10n.tf("display.toast.prof_saved", lang: lang, finalName))
                },
                onToggleAutoSwitch: { next in
                    autoProfileConfig.enabled = next
                    DisplayFlagshipModule.saveAutoProfileConfig(autoProfileConfig, to: host.vault)
                    autoProfileCoordinator.updateConfig(autoProfileConfig)
                },
                onBindToggle: { profile in
                    guard let idx = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
                    let wasBound = profiles[idx].boundTopologyKey != nil
                    if wasBound {
                        profiles[idx].boundTopologyKey = nil
                        profiles[idx].boundDisplayKeys = nil
                        persistProfiles()
                        appState.showToast(L10n.tf("display.toast.prof_unbound", lang: lang, profile.name))
                    } else {
                        let key = DisplayIdentityHelper.canonicalTopologyKey(for: nodes)
                        let displayKeys = nodes.map { DisplayIdentityHelper.effectivePersistentKey(for: $0) }.sorted()
                        for i in profiles.indices where profiles[i].boundTopologyKey == key {
                            profiles[i].boundTopologyKey = nil
                            profiles[i].boundDisplayKeys = nil
                        }
                        profiles[idx].boundTopologyKey = key
                        profiles[idx].boundDisplayKeys = displayKeys
                        persistProfiles()
                        appState.showToast(L10n.tf("display.toast.prof_bound", lang: lang, profile.name))
                    }
                },
                onApplyProfile: { profile in
                    let report = autoProfileCoordinator.applyProfile(profile, trigger: .manual)
                    refreshDisplays()
                    let issues = report.unsupportedCount + report.failedCount + report.disconnectedCount
                    appState.showToast(
                        L10n.tf(
                            "display.toast.apply_summary",
                            lang: lang,
                            profile.name,
                            report.appliedCount,
                            report.partialCount,
                            issues
                        )
                    )
                },
                onDeleteProfile: { profile in
                    profiles.removeAll { $0.id == profile.id }
                    persistProfiles()
                },
                onDismissReport: {
                    autoProfileCoordinator.dismissApplyReport()
                }
            )
        }
    }

    // MARK: - Hardware Sync & Helpers

    private func probeAllExternalDisplays(includeFineTuning: Bool) {
        probeGeneration += 1
        let gen = probeGeneration
        isProbingHardware = true
        DisplayBroker.shared.probeAllExternalDisplaysAsync(includeFineTuning: includeFineTuning) { _ in
            DispatchQueue.main.async {
                guard gen == probeGeneration else { return }
                isProbingHardware = false
                refreshDisplays()
            }
        }
    }

    private func probeSingleDisplay(_ displayID: CGDirectDisplayID, includeFineTuning: Bool) {
        probeGeneration += 1
        let gen = probeGeneration
        isProbingHardware = true
        DisplayBroker.shared.probeHardwareStateAsync(for: displayID, includeFineTuning: includeFineTuning) { _ in
            DispatchQueue.main.async {
                guard gen == probeGeneration else { return }
                isProbingHardware = false
                refreshDisplays()
            }
        }
    }

    private func scheduleCoalescedDDCWrite(_ workSlot: inout DispatchWorkItem?, delay: TimeInterval = 0.055, action: @escaping @Sendable () -> Void) {
        workSlot?.cancel()
        let item = DispatchWorkItem(block: action)
        workSlot = item
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func refreshDisplays() {
        nodes = DisplayBroker.shared.topologySnapshot()
        if !nodes.contains(where: { $0.id == selectedDisplayID }), let first = nodes.first {
            selectedDisplayID = first.id
        }
        virtualDisplays = DisplayBroker.shared.activeVirtualDisplays()
        syncSlidersWithSelected()
    }

    private func syncSlidersWithSelected() {
        guard let sel = selectedNode else { return }
        isSyncingFromHardware = true
        brightnessValue = Double((sel.brightness * 100.0).rounded())
        contrastValue = Double(sel.contrast)
        speakerVolumeValue = Double(sel.speakerVolume)
        isAudioMuted = DisplayBroker.shared.isAudioMuted(for: sel.id)

        let rgb = DisplayBroker.shared.rgbGain(for: sel.id)
        redGain = Double(rgb.r)
        greenGain = Double(rgb.g)
        blueGain = Double(rgb.b)

        let sharp = DisplayBroker.shared.sharpness(for: sel.id)
        sharpnessMax = sharp.maximum
        sharpnessValue = Double(sharp.current)
        activeColorPreset = DisplayBroker.shared.colorPreset(for: sel.id)
        currentSnapshot = DisplayBroker.shared.hardwareSnapshot(for: sel.id)

        currentProfileURL = DisplayBroker.shared.currentColorProfileURL(for: sel.id)
        currentProfileName = DisplayBroker.shared.currentColorProfileName(for: sel.id)
        modes = DisplayBroker.shared.detailedModes(for: sel.id)

        DispatchQueue.main.async {
            isSyncingFromHardware = false
        }
    }

    private func updateLocalBrightness(for id: CGDirectDisplayID, level: Float) {
        if let idx = nodes.firstIndex(where: { $0.id == id }) {
            let cur = nodes[idx]
            nodes[idx] = DisplayTopologyNode(
                id: cur.id, name: cur.name, originX: cur.originX, originY: cur.originY,
                width: cur.width, height: cur.height, pixelWidth: cur.pixelWidth, pixelHeight: cur.pixelHeight,
                isHiDPI: cur.isHiDPI, isBuiltIn: cur.isBuiltIn, isMain: cur.isMain,
                refreshRate: cur.refreshRate, brightness: level, contrast: cur.contrast,
                speakerVolume: cur.speakerVolume, supportsDDC: cur.supportsDDC,
                controlMethod: DisplayDDCAdapter.shared.controlMethod(for: id),
                activeInput: cur.activeInput, isVirtual: cur.isVirtual,
                rotationDegrees: cur.rotationDegrees, isMirrored: cur.isMirrored,
                mirrorMasterID: cur.mirrorMasterID, supportsHDR: cur.supportsHDR,
                isHDREnabled: cur.isHDREnabled, hardwareSynced: cur.hardwareSynced,
                isProtected: cur.isProtected,
                vendorNumber: cur.vendorNumber, modelNumber: cur.modelNumber,
                serialNumber: cur.serialNumber, persistentKey: cur.persistentKey
            )
        }
    }

    private func methodBadgeLabel(_ method: BrightnessControlMethod) -> String {
        switch method {
        case .displayServices: return "DisplayServices"
        case .ddcHardware: return "DDC/CI HW"
        case .softwareGamma: return L10n.t("display.method.gamma_dim", lang: lang)
        case .softwareUltraLow: return L10n.t("display.method.ultra_low", lang: lang)
        case .unsupported: return L10n.t("display.method.unsupported", lang: lang)
        }
    }

    private func factoryResetLabel(_ kind: DDCFactoryResetKind) -> String {
        switch kind {
        case .full: return L10n.t("display.pro.factory_reset", lang: lang)
        case .brightnessContrast: return L10n.t("display.pro.reset_bc", lang: lang)
        case .color: return L10n.t("display.pro.reset_color", lang: lang)
        }
    }

    private func normalizedTopologyRects(for list: [DisplayTopologyNode], in size: CGSize) -> [UInt32: CGRect] {
        guard !list.isEmpty else { return [:] }
        let minX = list.map(\.frame.minX).min() ?? 0
        let minY = list.map(\.frame.minY).min() ?? 0
        let maxX = list.map(\.frame.maxX).max() ?? 1440
        let maxY = list.map(\.frame.maxY).max() ?? 900
        let totalW = max(1, maxX - minX)
        let totalH = max(1, maxY - minY)

        let pad: CGFloat = 12
        let availW = max(140, size.width - pad * 2)
        let availH = max(84, size.height - pad * 2)
        let scale = min(availW / totalW, availH / totalH)
        let usedW = totalW * scale
        let usedH = totalH * scale
        let offsetX = (size.width - usedW) / 2
        let offsetY = (size.height - usedH) / 2

        let minCardW: CGFloat = 148
        let minCardH: CGFloat = 72
        var map: [UInt32: CGRect] = [:]
        for node in list {
            let r = node.frame
            let rawW = max(minCardW, r.width * scale - 6)
            let rawH = max(minCardH, r.height * scale - 6)
            let centerX = offsetX + (r.midX - minX) * scale
            let centerY = offsetY + (r.midY - minY) * scale
            let x = min(max(pad, centerX - rawW / 2), max(pad, size.width - pad - rawW))
            let y = min(max(pad, centerY - rawH / 2), max(pad, size.height - pad - rawH))
            map[node.id] = CGRect(x: x, y: y, width: rawW, height: rawH)
        }

        // 세로 배치(상·하) 듀얼 모니터에서 최소 카드 높이 확장으로 겹칠 경우 깔끔하게 수직 분리
        let ordered = list.sorted { $0.originY < $1.originY }
        for i in 1..<ordered.count {
            let prevID = ordered[i - 1].id
            let curID = ordered[i].id
            if let prevR = map[prevID], var curR = map[curID], prevR.intersects(curR) {
                let overlapY = prevR.maxY + 8 - curR.minY
                if overlapY > 0 && curR.maxY + overlapY <= size.height - 6 {
                    curR.origin.y += overlapY
                    map[curID] = curR
                } else if overlapY > 0 {
                    var shiftedPrev = prevR
                    shiftedPrev.origin.y = max(6, prevR.origin.y - overlapY / 2)
                    curR.origin.y = shiftedPrev.maxY + 8
                    map[prevID] = shiftedPrev
                    map[curID] = curR
                }
            }
        }
        return map
    }

    private func persistProfiles() {
        DisplayFlagshipModule.saveProfiles(profiles, to: host.vault)
        autoProfileCoordinator.updateProfiles(profiles)
    }

    private func syncAndPersistAutoRestoreConfig() {
        let latest = DisplayBrightnessRestoreEngine.shared.currentConfig()
        autoRestoreConfig = latest
        DisplayFlagshipModule.saveAutoRestoreConfig(latest, to: host.vault)
    }

    private func updateAutoRestoreConfig(_ mutate: (inout DisplayAutoRestoreConfig) -> Void) {
        var next = DisplayFlagshipModule.loadAutoRestoreConfig(from: host.vault)
        mutate(&next)
        autoRestoreConfig = next
        DisplayFlagshipModule.saveAutoRestoreConfig(next, to: host.vault)
        DisplayBrightnessRestoreEngine.shared.updateConfig({ cfg in cfg = next }, persist: false)
    }

    private func loadPersistedState() {
        keyboardRoutingEnabled = (try? host.vault.getKV(pluginID: pluginID, key: "keyboard_routing_enabled")) != "false"
        syncBrightness = (try? host.vault.getKV(pluginID: pluginID, key: "sync_brightness")) == "true"
        routeDDCAudioKeys = (try? host.vault.getKV(pluginID: pluginID, key: "route_ddc_audio_keys")) != "false"
        autoRestoreConfig = DisplayFlagshipModule.loadAutoRestoreConfig(from: host.vault)
        DisplayBrightnessRestoreEngine.shared.updateConfig({ cfg in cfg = autoRestoreConfig }, persist: false)
        autoProfileConfig = DisplayFlagshipModule.loadAutoProfileConfig(from: host.vault)
        autoProfileCoordinator.updateConfig(autoProfileConfig)
        if let ultra = try? host.vault.getKV(pluginID: pluginID, key: "allow_ultra_low") {
            allowUltraLowDimming = ultra != "false"
        }
        profiles = DisplayFlagshipModule.loadProfiles(from: host.vault)
        autoProfileCoordinator.updateProfiles(profiles)
    }
}

/// 메뉴바 팝오버(376x590) 전용 컴팩트 디스플레이 제어 뷰.
struct DisplayPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @State private var nodes: [DisplayTopologyNode] = DisplayBroker.shared.topologySnapshot()
    @State private var routingOn: Bool = DisplayBroker.shared.isMediaKeyRoutingEnabled
    @State private var isProbing: Bool = false

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Glyph("display.2", 16)
                    .foregroundStyle(FlagshipPalette.cyan)
                    .frame(width: 30, height: 30)
                    .background(FlagshipPalette.cyan.opacity(0.14), in: M.shape(8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.t("display.popover.title", lang: lang))
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                    Text(isProbing
                        ? L10n.t("display.popover.syncing", lang: lang)
                        : L10n.tf("display.popover.active_count", lang: lang, nodes.count))
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.sub)
                }
                Spacer()
                Tool("arrow.clockwise", L10n.t("display.popover.refresh_ddc", lang: lang), side: 26) {
                    resyncPopover()
                }
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 9) {
                    ForEach(nodes) { node in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 6) {
                                if node.isMain {
                                    Glyph("star.fill", 10).foregroundStyle(FlagshipPalette.amber)
                                }
                                Text(node.name)
                                    .font(M.Fonts.label)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(Int((node.brightness * 100).rounded()))%")
                                    .font(M.Fonts.metric)
                                    .foregroundStyle(FlagshipPalette.cyan)
                            }
                            Slider(
                                value: Binding(
                                    get: { Double((node.brightness * 100).rounded()) },
                                    set: { val in
                                        let rounded = val.rounded()
                                        let scalar = Float(rounded / 100.0)
                                        let pct = Int(rounded)
                                        let vaultRef = host.vault
                                        DisplayAutoProfileCoordinator.shared.recordManualEdit(
                                            displayKey: DisplayIdentityHelper.effectivePersistentKey(for: node)
                                        )
                                        DispatchQueue.global(qos: .userInteractive).async {
                                            _ = DisplayBroker.shared.setBrightnessDetailed(scalar, for: node.id, allowUltraLow: true)
                                            if !node.isBuiltIn {
                                                DisplayBrightnessRestoreEngine.shared.recordUserBrightness(
                                                    pct,
                                                    for: node.id,
                                                    displayName: node.name,
                                                    isBuiltIn: false
                                                )
                                                let latest = DisplayBrightnessRestoreEngine.shared.currentConfig()
                                                DispatchQueue.main.async {
                                                    DisplayFlagshipModule.saveAutoRestoreConfig(latest, to: vaultRef)
                                                }
                                            }
                                        }
                                        if let idx = nodes.firstIndex(where: { $0.id == node.id }) {
                                            let cur = nodes[idx]
                                            nodes[idx] = DisplayTopologyNode(
                                                id: cur.id, name: cur.name, originX: cur.originX, originY: cur.originY,
                                                width: cur.width, height: cur.height, pixelWidth: cur.pixelWidth, pixelHeight: cur.pixelHeight,
                                                isHiDPI: cur.isHiDPI, isBuiltIn: cur.isBuiltIn, isMain: cur.isMain,
                                                refreshRate: cur.refreshRate, brightness: scalar, contrast: cur.contrast,
                                                speakerVolume: cur.speakerVolume, supportsDDC: cur.supportsDDC,
                                                controlMethod: cur.controlMethod, activeInput: cur.activeInput,
                                                isVirtual: cur.isVirtual, rotationDegrees: cur.rotationDegrees,
                                                isMirrored: cur.isMirrored, mirrorMasterID: cur.mirrorMasterID,
                                                supportsHDR: cur.supportsHDR, isHDREnabled: cur.isHDREnabled,
                                                hardwareSynced: cur.hardwareSynced, isProtected: cur.isProtected,
                                                vendorNumber: cur.vendorNumber, modelNumber: cur.modelNumber,
                                                serialNumber: cur.serialNumber, persistentKey: cur.persistentKey
                                            )
                                        }
                                    }
                                ),
                                in: 5...100
                            )
                            .tint(FlagshipPalette.cyan)

                            if !node.isBuiltIn && node.supportsDDC {
                                HStack(spacing: 6) {
                                    Glyph("speaker.wave.2.fill", 11).foregroundStyle(M.sub)
                                    Slider(
                                        value: Binding(
                                            get: { Double(node.speakerVolume) },
                                            set: { val in
                                                let vol = Int(val.rounded())
                                                DispatchQueue.global(qos: .userInteractive).async {
                                                    _ = DisplayBroker.shared.setSpeakerVolume(vol, for: node.id)
                                                }
                                                if let idx = nodes.firstIndex(where: { $0.id == node.id }) {
                                                    let cur = nodes[idx]
                                                    nodes[idx] = DisplayTopologyNode(
                                                        id: cur.id, name: cur.name, originX: cur.originX, originY: cur.originY,
                                                        width: cur.width, height: cur.height, pixelWidth: cur.pixelWidth, pixelHeight: cur.pixelHeight,
                                                        isHiDPI: cur.isHiDPI, isBuiltIn: cur.isBuiltIn, isMain: cur.isMain,
                                                        refreshRate: cur.refreshRate, brightness: cur.brightness, contrast: cur.contrast,
                                                        speakerVolume: vol, supportsDDC: cur.supportsDDC,
                                                        controlMethod: cur.controlMethod, activeInput: cur.activeInput,
                                                        isVirtual: cur.isVirtual, rotationDegrees: cur.rotationDegrees,
                                                        isMirrored: cur.isMirrored, mirrorMasterID: cur.mirrorMasterID,
                                                        supportsHDR: cur.supportsHDR, isHDREnabled: cur.isHDREnabled,
                                                        hardwareSynced: cur.hardwareSynced, isProtected: cur.isProtected,
                                                        vendorNumber: cur.vendorNumber, modelNumber: cur.modelNumber,
                                                        serialNumber: cur.serialNumber, persistentKey: cur.persistentKey
                                                    )
                                                }
                                            }
                                        ),
                                        in: 0...100
                                    )
                                    .tint(FlagshipPalette.primary)
                                    Text("\(node.speakerVolume)%")
                                        .font(M.Fonts.mono(10))
                                        .foregroundStyle(M.sub)
                                        .frame(width: 34, alignment: .trailing)
                                }

                                HStack(spacing: 5) {
                                    ForEach([DisplayInputSource.usbC, .usbCAlt, .displayPort1, .hdmi1], id: \.self) { src in
                                        Action("", src.shortLabel, kind: node.activeInput == src ? .selected : .soft) {
                                            DisplayAutoProfileCoordinator.shared.recordManualEdit(
                                                displayKey: DisplayIdentityHelper.effectivePersistentKey(for: node)
                                            )
                                            DispatchQueue.global(qos: .userInitiated).async {
                                                _ = DisplayBroker.shared.switchInputSource(src, for: node.id)
                                                DispatchQueue.main.async {
                                                    nodes = DisplayBroker.shared.topologySnapshot()
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(11)
                        .background(M.over, in: M.shape(12))
                    }
                }
            }

            FlagshipToggleRow(
                icon: "keyboard",
                tint: FlagshipPalette.primary,
                title: L10n.t("display.popover.key_routing", lang: lang),
                isOn: $routingOn
            ) { next in
                try? host.vault.setKV(pluginID: FlagshipCatalog.displayID, key: "keyboard_routing_enabled", value: next ? "true" : "false")
                if next {
                    DisplayBroker.shared.enableMediaKeyRouting(owner: FlagshipCatalog.displayID)
                } else {
                    DisplayBroker.shared.disableMediaKeyRouting()
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(M.cell, in: M.shape(16))
        .onAppear {
            nodes = DisplayBroker.shared.topologySnapshot()
            routingOn = DisplayBroker.shared.isMediaKeyRoutingEnabled
            resyncPopover()
        }
    }

    private func resyncPopover() {
        isProbing = true
        DisplayBroker.shared.probeAllExternalDisplaysAsync(includeFineTuning: false) { _ in
            DispatchQueue.main.async {
                isProbing = false
                nodes = DisplayBroker.shared.topologySnapshot()
            }
        }
    }
}
