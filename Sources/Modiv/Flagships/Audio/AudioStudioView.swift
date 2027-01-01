import CoreAudio
import ModivBrokers
import ModivCore
import SwiftUI

/// #7 오디오 믹서·에어팟 가드 공식 네이티브 플래그십 모듈 계약 구현.
@MainActor
public struct AudioFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.audioID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(AudioStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(AudioPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        if AudioBroker.shared.isInputMuted() {
            return "Mic Off"
        }
        if AudioBroker.shared.isOutputMuted() {
            return "Muted"
        }
        let pct = Int((AudioBroker.shared.outputVolume() * 100).rounded())
        return "Vol \(pct)%"
    }

    public func estimatedMemoryBytes() -> UInt64 {
        AudioProcessTapEngine.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        // 설치 즉시 블루투스 마이크 음질 저하(HFP 8kHz) 자동 방어 활성화 (명시적으로 끈 경우만 제외)
        let btGuard = (try? host.vault.getKV(pluginID: Self.pluginID, key: "bt_mic_guard_enabled")) != "false"
        let prefMic = try? host.vault.getKV(pluginID: Self.pluginID, key: "preferred_mic_uid")
        if let rawRules = try? host.vault.getKV(pluginID: Self.pluginID, key: "device_priority_json") {
            let res = ResilientListDecoder.decodeList(
                DevicePriorityRule.self,
                from: rawRules,
                isValid: { !$0.deviceUID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            )
            if res.hasLoss {
                try? host.vault.setKV(
                    pluginID: Self.pluginID,
                    key: ResilientPersistenceGuard.backupKVKey(for: "device_priority_json"),
                    value: rawRules
                )
            }
            if !res.isCorrupted {
                AudioBroker.shared.setPriorityRules(res.items)
            }
        }
        AudioBroker.shared.setBluetoothMicGuard(enabled: btGuard, preferredMicUID: prefMic)

        if let rawMix = try? host.vault.getKV(pluginID: Self.pluginID, key: "app_mix_rules_json") {
            let res = ResilientListDecoder.decodeList(
                AppMixRule.self,
                from: rawMix,
                isValid: { !$0.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            )
            if res.hasLoss {
                try? host.vault.setKV(
                    pluginID: Self.pluginID,
                    key: ResilientPersistenceGuard.backupKVKey(for: "app_mix_rules_json"),
                    value: rawMix
                )
            }
            if !res.isCorrupted {
                AudioProcessTapEngine.shared.importMixRules(res.items)
            }
        }

        // Legacy eq_preset / eq_gains_json / eq_enabled keys remain fully compatible.
        let rawPreset = try? host.vault.getKV(pluginID: Self.pluginID, key: "eq_preset")
        let rawGains = try? host.vault.getKV(pluginID: Self.pluginID, key: "eq_gains_json")
        let rawEnabled = try? host.vault.getKV(pluginID: Self.pluginID, key: "eq_enabled")
        if rawPreset != nil || rawGains != nil || rawEnabled != nil {
            let eq = AudioEQSnapshot.decodeLegacy(
                presetRaw: rawPreset,
                gainsJSON: rawGains,
                enabledRaw: rawEnabled
            )
            AudioProcessTapEngine.shared.setEQEnabled(eq.enabled)
            if eq.preset == .custom {
                AudioProcessTapEngine.shared.setEQGains(eq.gains, preset: .custom)
            } else {
                AudioProcessTapEngine.shared.applyEQPreset(eq.preset)
            }
        }

        let quickConfigs: [AudioQuickConfig]
        if let rawConfigs = try? host.vault.getKV(pluginID: Self.pluginID, key: "quick_configs_json") {
            quickConfigs = AudioQuickConfig.decodeListCompatible(from: rawConfigs)
        } else {
            quickConfigs = []
        }
        let autoApplyConfig: AudioAutoApplyConfig
        if let rawAuto = try? host.vault.getKV(pluginID: Self.pluginID, key: "auto_apply_config_json") {
            autoApplyConfig = AudioAutoApplyConfig.decodeCompatible(from: rawAuto)
        } else {
            autoApplyConfig = .default
        }
        let pluginID = Self.pluginID
        let persistLiveAudioState: () -> Void = { [weak host] in
            guard let host else { return }
            let rules = AudioProcessTapEngine.shared.exportMixRules()
            if let data = try? JSONEncoder().encode(rules), let str = String(data: data, encoding: .utf8) {
                try? host.vault.setKV(pluginID: pluginID, key: "app_mix_rules_json", value: str)
            }
            let eqState = AudioProcessTapEngine.shared.currentEQState()
            try? host.vault.setKV(pluginID: pluginID, key: "eq_preset", value: eqState.preset.rawValue)
            try? host.vault.setKV(pluginID: pluginID, key: "eq_enabled", value: eqState.enabled ? "true" : "false")
            if let data = try? JSONEncoder().encode(eqState.gains), let str = String(data: data, encoding: .utf8) {
                try? host.vault.setKV(pluginID: pluginID, key: "eq_gains_json", value: str)
            }
        }
        AudioAutoApplyCoordinator.shared.activate(
            quickConfigs: quickConfigs,
            autoApplyConfig: autoApplyConfig,
            onApplied: { _ in persistLiveAudioState() },
            onStateRestored: { persistLiveAudioState() }
        )
    }

    public func suspend() {
        AudioAutoApplyCoordinator.shared.suspend()
        DemandDrivenScheduler.shared.unregister(owner: Self.pluginID)
    }

    public func teardown() {
        AudioAutoApplyCoordinator.shared.teardown()
        suspend()
        AudioMultiOutputManager.shared.teardown()
        AudioProcessTapEngine.shared.stopAllTaps()
        AudioBroker.shared.removeCoreAudioListeners()
    }
}

enum AudioStudioTab: String, CaseIterable, Hashable {
    case mixer
    case configs
    case equalizer
    case priority

    func label(lang: ResolvedLanguage) -> String {
        switch self {
        case .mixer: return L10n.t("audio.tab.mixer", lang: lang)
        case .configs: return L10n.t("audio.tab.configs", lang: lang)
        case .equalizer: return L10n.t("audio.tab.equalizer", lang: lang)
        case .priority: return L10n.t("audio.tab.priority", lang: lang)
        }
    }
}

/// Optional read-only mock fixture so headless visual checks never mutate live Mac audio hardware.
struct AudioStudioPreviewFixture {
    var initialTab: AudioStudioTab = .mixer
    var snapshot: AudioMasterSnapshot
    var appProcesses: [AppAudioProcess] = []
    var quickConfigs: [AudioQuickConfig] = []
    var lastPreApplyState: AudioSystemState?
    var lastApplyReport: AudioQuickConfigApplyReport?
    var autoApplyConfig: AudioAutoApplyConfig = .default
    var eqPreset: EQPreset = .vocalClarity
    var eqGains: [Float] = EQPreset.vocalClarity.defaultGains
    var eqEnabled: Bool = true
    var permissionGranted: Bool = true
}

struct AudioStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @ObservedObject private var coordinator = AudioAutoApplyCoordinator.shared
    let availableWidth: CGFloat
    private let previewFixture: AudioStudioPreviewFixture?

    private static let viewRefreshObserverID = "audio.view.refresh"

    @State private var tab: AudioStudioTab
    @State private var snapshot: AudioMasterSnapshot
    @State private var outputVolume: Double
    @State private var inputVolume: Double
    @State private var inputVolumeLockEnabled: Bool
    @State private var inputVolumeLockTarget: Float
    @State private var inputVolumeSupported: Bool
    @State private var btGuardEnabled: Bool
    @State private var preferredMicUID: String

    @State private var appProcesses: [AppAudioProcess]
    @State private var tapCapability: ProcessTapCapability

    @State private var eqPreset: EQPreset
    @State private var eqGains: [Float]
    @State private var eqEnabled: Bool
    @State private var priorityRules: [DevicePriorityRule] = []
    @State private var hiddenDevicesConfig: AudioHiddenDevicesConfig = .empty
    @State private var vuTimerID: UUID?

    @State private var previewQuickConfigs: [AudioQuickConfig]
    @State private var previewLastPreApplyState: AudioSystemState?
    @State private var previewLastApplyReport: AudioQuickConfigApplyReport?
    @State private var previewAutoApplyConfig: AudioAutoApplyConfig
    @State private var isSyncingUI: Bool = false

    private var lang: ResolvedLanguage { appState.lang }
    private let pluginID = FlagshipCatalog.audioID

    private var visibleOutputs: [AudioDeviceInfo] {
        AudioHiddenDevicesFilter.visibleDevices(from: snapshot.devices, config: hiddenDevicesConfig, isInput: false)
    }

    private var visibleInputs: [AudioDeviceInfo] {
        AudioHiddenDevicesFilter.visibleDevices(from: snapshot.devices, config: hiddenDevicesConfig, isInput: true)
    }

    init(
        host: PluginHost,
        appState: ModivAppState,
        availableWidth: CGFloat,
        previewFixture: AudioStudioPreviewFixture? = nil
    ) {
        self.host = host
        self.appState = appState
        self.availableWidth = availableWidth
        self.previewFixture = previewFixture

        if let fixture = previewFixture {
            _tab = State(initialValue: fixture.initialTab)
            _snapshot = State(initialValue: fixture.snapshot)
            _outputVolume = State(initialValue: Double((fixture.snapshot.outputVolume * 100).rounded()))
            _inputVolume = State(initialValue: Double((fixture.snapshot.inputVolume * 100).rounded()))
            _inputVolumeLockEnabled = State(initialValue: false)
            _inputVolumeLockTarget = State(initialValue: fixture.snapshot.inputVolume)
            _inputVolumeSupported = State(initialValue: true)
            _btGuardEnabled = State(initialValue: fixture.snapshot.btGuard.enabled)
            _preferredMicUID = State(initialValue: fixture.snapshot.btGuard.preferredMicUID ?? "")
            _appProcesses = State(initialValue: fixture.appProcesses)
            _tapCapability = State(initialValue: ProcessTapCapability(
                osSupported: true,
                permissionGranted: fixture.permissionGranted,
                activeTapCount: fixture.appProcesses.filter(\.isTapped).count,
                fallbackReason: nil
            ))
            _eqPreset = State(initialValue: fixture.eqPreset)
            _eqGains = State(initialValue: fixture.eqGains)
            _eqEnabled = State(initialValue: fixture.eqEnabled)
            _previewQuickConfigs = State(initialValue: fixture.quickConfigs)
            _previewLastPreApplyState = State(initialValue: fixture.lastPreApplyState)
            _previewLastApplyReport = State(initialValue: fixture.lastApplyReport)
            _previewAutoApplyConfig = State(initialValue: fixture.autoApplyConfig)
        } else {
            let liveSnap = AudioBroker.shared.masterSnapshot()
            _tab = State(initialValue: .mixer)
            _snapshot = State(initialValue: liveSnap)
            _outputVolume = State(initialValue: Double((liveSnap.outputVolume * 100).rounded()))
            let lockCfg = AudioBroker.shared.inputVolumeLockStatus()
            _inputVolume = State(initialValue: Double((liveSnap.inputVolume * 100).rounded()))
            _inputVolumeLockEnabled = State(initialValue: lockCfg.enabled)
            _inputVolumeLockTarget = State(initialValue: lockCfg.targetVolume)
            _inputVolumeSupported = State(initialValue: AudioBroker.shared.supportsInputVolumeWrite())
            _btGuardEnabled = State(initialValue: liveSnap.btGuard.enabled)
            _preferredMicUID = State(initialValue: liveSnap.btGuard.preferredMicUID ?? "")
            _appProcesses = State(initialValue: [])
            _tapCapability = State(initialValue: AudioProcessTapEngine.shared.capability())
            _eqPreset = State(initialValue: .flat)
            _eqGains = State(initialValue: EQPreset.flat.defaultGains)
            _eqEnabled = State(initialValue: true)
            _previewQuickConfigs = State(initialValue: [])
            _previewLastPreApplyState = State(initialValue: nil)
            _previewLastApplyReport = State(initialValue: nil)
            _previewAutoApplyConfig = State(initialValue: .default)
        }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if !tapCapability.permissionGranted {
                    FlagshipPermissionBanner(kind: .audioCapture, lang: lang) {
                        guard previewFixture == nil else { return }
                        tapCapability = AudioProcessTapEngine.shared.capability()
                    }
                }

                masterControlSection
                AudioMultiOutputSection(
                    snapshot: snapshot,
                    lang: lang,
                    isPreview: previewFixture != nil,
                    onChanged: { refreshMaster() },
                    onToast: { msg in appState.showToast(msg) }
                )
                bluetoothGuardSection

                HStack(spacing: 10) {
                    FlagshipTabBar(items: AudioStudioTab.allCases, selection: $tab) { item in
                        item.label(lang: lang)
                    }
                    Spacer(minLength: 6)
                    if snapshot.btGuard.enabled && availableWidth >= 820 {
                        StatusPill(label: L10n.t("audio.bt_guard_on", lang: lang), icon: "airpodspro", tone: .ok)
                    }
                    Action(
                        snapshot.inputMuted ? "mic.slash.fill" : "mic.fill",
                        snapshot.inputMuted ? L10n.t("audio.unmute_mic", lang: lang) : L10n.t("audio.mute_mic", lang: lang),
                        kind: snapshot.inputMuted ? .destructive : .selected
                    ) {
                        guard previewFixture == nil else { return }
                        coordinator.recordManualChange()
                        _ = AudioBroker.shared.toggleInputMute()
                        refreshMaster()
                    }
                }

                switch tab {
                case .mixer:
                    appMixerTabView
                case .configs:
                    AudioQuickConfigsTabView(
                        lang: lang,
                        availableWidth: availableWidth,
                        devices: snapshot.outputs + snapshot.inputs,
                        quickConfigs: previewFixture != nil ? previewQuickConfigs : coordinator.quickConfigs,
                        lastPreApplyState: previewFixture != nil ? previewLastPreApplyState : coordinator.lastPreApplyState,
                        lastApplyReport: previewFixture != nil ? previewLastApplyReport : coordinator.lastApplyReport,
                        autoApplyConfig: Binding(
                            get: { previewFixture != nil ? previewAutoApplyConfig : coordinator.autoApplyConfig },
                            set: { updated in
                                if previewFixture != nil {
                                    previewAutoApplyConfig = updated
                                } else {
                                    handleAutoApplyConfigChanged(updated)
                                }
                            }
                        ),
                        onSaveConfig: saveCurrentQuickConfig,
                        onApplyConfig: applyQuickConfig,
                        onOverwriteConfig: overwriteQuickConfig,
                        onDeleteConfig: deleteQuickConfig,
                        onRevertLast: revertLastQuickConfig,
                        onDismissReport: {
                            if previewFixture != nil {
                                previewLastApplyReport = nil
                            } else {
                                coordinator.dismissApplyReport()
                            }
                        },
                        onAutoApplyChanged: handleAutoApplyConfigChanged
                    )
                case .equalizer:
                    equalizerTabView
                case .priority:
                    devicePriorityTabView
                }
            }
            .padding(.bottom, 16)
        }
        .onAppear {
            guard previewFixture == nil else { return }
            loadPersistedState()
            refreshAll()
            configureViewListeners()
            startVUPolling()
        }
        .onDisappear {
            guard previewFixture == nil else { return }
            AudioBroker.shared.setDeviceListObserver(id: Self.viewRefreshObserverID, handler: nil)
            stopVUPolling()
        }
        .onChange(of: coordinator.applyCount) { _, _ in
            guard previewFixture == nil else { return }
            syncAfterProgrammaticApply()
        }
    }

    // MARK: - Master Output / Input Control Bar

    @ViewBuilder
    private var masterControlSection: some View {
        if availableWidth < 680 {
            VStack(spacing: 10) {
                masterOutputCard
                masterInputCard
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                masterOutputCard
                masterInputCard
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var masterOutputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Glyph(snapshot.outputMuted ? "speaker.slash.fill" : "speaker.wave.3.fill", 13.5)
                    .foregroundStyle(FlagshipPalette.amber)
                Text(L10n.t("audio.master_output", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Tool(
                    snapshot.outputMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    L10n.t("audio.toggle_mute", lang: lang),
                    selected: snapshot.outputMuted,
                    side: 26
                ) {
                    guard previewFixture == nil else { return }
                    coordinator.recordManualChange()
                    _ = AudioBroker.shared.toggleMute()
                    refreshMaster()
                }
            }

            FlagshipSliderRow(
                icon: "speaker.wave.2",
                tint: FlagshipPalette.amber,
                title: L10n.t("audio.output_volume", lang: lang),
                valueLabel: snapshot.outputMuted ? L10n.t("audio.muted", lang: lang) : "\(Int(outputVolume.rounded()))%",
                value: $outputVolume,
                range: 0...100,
                step: 1
            )
            .onChange(of: outputVolume) { _, next in
                guard previewFixture == nil, !isSyncingUI else { return }
                coordinator.recordManualChange()
                _ = AudioBroker.shared.setOutputVolume(Float(next / 100.0))
            }

            FlowChipLayout(spacing: 6, rowSpacing: 6) {
                ForEach(visibleOutputs) { dev in
                    Action(
                        dev.isBluetooth ? "airpodspro" : (dev.isBuiltIn ? "laptopcomputer" : "hifispeaker"),
                        dev.name,
                        kind: dev.isDefaultOutput ? .primary : .soft
                    ) {
                        guard previewFixture == nil else { return }
                        coordinator.recordManualChange()
                        _ = AudioBroker.shared.setDefaultDevice(dev.id, isInput: false)
                        if btGuardEnabled && dev.isBluetooth {
                            _ = AudioBroker.shared.enforceBluetoothMicGuard()
                        }
                        refreshMaster()
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .elevatedCard(15)
    }

    private var masterInputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Glyph(snapshot.inputMuted ? "mic.slash.fill" : "mic.fill", 13.5)
                    .foregroundStyle(snapshot.inputMuted ? M.danger : FlagshipPalette.secondary)
                Text(L10n.t("audio.master_input", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if snapshot.micActiveElsewhere {
                    StatusPill(label: L10n.t("audio.mic_in_use", lang: lang), icon: "waveform", tone: .warn)
                }
            }

            FlagshipSliderRow(
                icon: "mic",
                tint: snapshot.inputMuted ? M.danger : FlagshipPalette.secondary,
                title: L10n.t("audio.input_gain", lang: lang),
                valueLabel: snapshot.inputMuted ? L10n.t("audio.muted", lang: lang) : "\(Int(inputVolume.rounded()))%",
                value: $inputVolume,
                range: 0...100,
                step: 1
            )
            .onChange(of: inputVolume) { _, next in
                guard previewFixture == nil, !isSyncingUI else { return }
                coordinator.recordManualChange()
                let scalar = Float(next / 100.0)
                if inputVolumeLockEnabled {
                    inputVolumeLockTarget = scalar
                    persistInputVolumeLock()
                    AudioBroker.shared.updateInputVolumeLockTarget(scalar)
                }
                _ = AudioBroker.shared.setInputVolume(scalar)
            }

            FlagshipToggleRow(
                icon: inputVolumeLockEnabled ? "lock.fill" : "lock.open",
                tint: inputVolumeLockEnabled ? FlagshipPalette.primary : M.quiet,
                title: L10n.t("audio.input_lock.toggle_title", lang: lang),
                subtitle: L10n.t(
                    snapshot.inputMuted
                        ? "audio.input_lock.paused_muted"
                        : (inputVolumeSupported ? "audio.input_lock.toggle_subtitle" : "audio.input_lock.unsupported"),
                    lang: lang
                ),
                isOn: $inputVolumeLockEnabled
            ) { next in
                guard previewFixture == nil else { return }
                let target = Float(inputVolume / 100.0)
                inputVolumeLockTarget = target
                persistInputVolumeLock()
                configureInputVolumeLock()
                if next && !snapshot.inputMuted && inputVolumeSupported {
                    appState.showToast(L10n.tf("audio.input_lock.enabled_toast", lang: lang, Int((target * 100).rounded())))
                }
            }

            FlowChipLayout(spacing: 6, rowSpacing: 6) {
                ForEach(visibleInputs) { dev in
                    Action(
                        dev.isBluetooth ? "airpodspro" : (dev.isBuiltIn ? "mic.fill" : "mic.badge.plus"),
                        dev.name,
                        kind: dev.isDefaultInput ? .primary : .soft
                    ) {
                        guard previewFixture == nil else { return }
                        coordinator.recordManualChange()
                        _ = AudioBroker.shared.setDefaultDevice(dev.id, isInput: true)
                        refreshMaster()
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .elevatedCard(15)
    }

    // MARK: - AirPods Output-Only 0ms Mic Guard

    private var bluetoothGuardSection: some View {
        let nonBTInputs = snapshot.inputs.filter { !$0.isBluetooth }
        return FlagshipSectionCard(
            title: L10n.t("audio.bt_guard.title", lang: lang),
            icon: "airpodspro",
            tint: FlagshipPalette.primary,
            padding: 14,
            radius: 15,
            headerTrailing: {
                StatusPill(
                    label: L10n.tf("audio.bt_guard.guards_count", lang: lang, snapshot.btGuard.interventionsCount),
                    icon: "shield.checkered",
                    tone: snapshot.btGuard.enabled ? .ok : .neutral
                )
            }
        ) {
            FlagshipToggleRow(
                icon: "waveform.path.ecg",
                tint: FlagshipPalette.primary,
                title: L10n.t("audio.bt_guard.toggle_title", lang: lang),
                subtitle: L10n.t("audio.bt_guard.toggle_subtitle", lang: lang),
                isOn: $btGuardEnabled
            ) { next in
                guard previewFixture == nil else { return }
                try? host.vault.setKV(pluginID: pluginID, key: "bt_mic_guard_enabled", value: next ? "true" : "false")
                configureViewListeners()
                refreshMaster()
            }

            if !nonBTInputs.isEmpty {
                HStack(spacing: 8) {
                    Text(L10n.t("audio.bt_guard.preferred_mic", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    FlowChipLayout(spacing: 6, rowSpacing: 6) {
                        ForEach(nonBTInputs) { mic in
                            let selected = preferredMicUID == mic.uid || (preferredMicUID.isEmpty && mic.isBuiltIn)
                            Action("mic", mic.name, kind: selected ? .selected : .soft) {
                                guard previewFixture == nil else { return }
                                preferredMicUID = mic.uid
                                try? host.vault.setKV(pluginID: pluginID, key: "preferred_mic_uid", value: mic.uid)
                                configureViewListeners()
                                refreshMaster()
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 1: Per-App VU Mixer

    private var appMixerTabView: some View {
        FlagshipSectionCard(
            title: L10n.t("audio.mixer.title", lang: lang),
            icon: "dial.medium.fill",
            tint: FlagshipPalette.amber,
            headerTrailing: {
                Tool("arrow.clockwise", L10n.t("audio.mixer.refresh_apps", lang: lang), side: 26) {
                    guard previewFixture == nil else { return }
                    refreshProcesses()
                }
            }
        ) {
            if appProcesses.isEmpty {
                FlagshipEmptyState(
                    icon: "music.note.list",
                    title: L10n.t("audio.mixer.empty_title", lang: lang),
                    subtitle: L10n.t("audio.mixer.empty_subtitle", lang: lang)
                )
            } else {
                VStack(spacing: 9) {
                    ForEach(appProcesses) { proc in
                        appMixerRow(proc)
                    }
                }
            }
        }
    }

    private func appMixerRow(_ proc: AppAudioProcess) -> some View {
        let volPct = Int((proc.volume * 100).rounded())
        let isBoost = volPct > 100
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                AppGlyph(bundle: proc.bundleID, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(proc.name)
                            .font(M.Fonts.title)
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
                        if proc.isRunningOutput {
                            StatusPill(label: L10n.t("audio.mixer.playing", lang: lang), tone: .ok)
                        }
                        if proc.isTapped {
                            StatusPill(label: "ProcessTap", tone: .accent)
                        }
                    }
                    Text(verbatim: "PID \(proc.pid) · \(proc.bundleID)")
                        .font(M.Fonts.mono(10))
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text(proc.isMuted ? L10n.t("audio.mixer.mute_short", lang: lang) : "\(volPct)%")
                    .font(M.Fonts.metric)
                    .foregroundStyle(proc.isMuted ? M.danger : (isBoost ? FlagshipPalette.amber : M.ink))
                    .frame(width: 48, alignment: .trailing)

                Tool(
                    proc.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    L10n.t("audio.mixer.mute_app", lang: lang),
                    selected: proc.isMuted,
                    side: 26
                ) {
                    guard previewFixture == nil else { return }
                    coordinator.recordManualChange()
                    AudioProcessTapEngine.shared.setAppMuted(pid: proc.pid, bundleID: proc.bundleID, muted: !proc.isMuted)
                    persistMixRules()
                    refreshProcesses()
                }

                Action(
                    proc.isTapped ? "stop.circle" : "waveform",
                    proc.isTapped ? L10n.t("audio.mixer.stop_tap", lang: lang) : L10n.t("audio.mixer.attach_tap", lang: lang),
                    kind: proc.isTapped ? .destructive : .selected
                ) {
                    guard previewFixture == nil else { return }
                    if proc.isTapped {
                        AudioProcessTapEngine.shared.stopTap(for: proc.pid)
                    } else {
                        let ok = AudioProcessTapEngine.shared.startTap(for: proc.pid, bundleID: proc.bundleID)
                        tapCapability = AudioProcessTapEngine.shared.capability()
                        if !ok, let reason = tapCapability.fallbackReason {
                            appState.showToast(reason)
                        }
                    }
                    refreshProcesses()
                }
            }

            HStack(spacing: 10) {
                Slider(
                    value: Binding(
                        get: { Double((proc.volume * 100).rounded()) },
                        set: { val in
                            guard previewFixture == nil else { return }
                            coordinator.recordManualChange()
                            let snapped = Float(val.rounded() / 100.0)
                            AudioProcessTapEngine.shared.setAppVolume(pid: proc.pid, bundleID: proc.bundleID, volume: snapped)
                            persistMixRules()
                            updateLocalProcessVolume(pid: proc.pid, volume: snapped)
                        }
                    ),
                    in: 0...200
                )
                .tint(isBoost ? FlagshipPalette.amber : FlagshipPalette.primary)

                Menu {
                    Button(L10n.t("audio.mixer.system_default_output", lang: lang)) {
                        guard previewFixture == nil else { return }
                        coordinator.recordManualChange()
                        AudioProcessTapEngine.shared.setAppOutputDevice(pid: proc.pid, bundleID: proc.bundleID, deviceUID: nil)
                        persistMixRules()
                        refreshProcesses()
                    }
                    ForEach(visibleOutputs) { dev in
                        Button(dev.name) {
                            guard previewFixture == nil else { return }
                            coordinator.recordManualChange()
                            AudioProcessTapEngine.shared.setAppOutputDevice(pid: proc.pid, bundleID: proc.bundleID, deviceUID: dev.uid)
                            persistMixRules()
                            refreshProcesses()
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Glyph("arrow.triangle.branch", 11)
                        Text(outputName(for: proc.targetOutputDeviceUID))
                            .font(M.Fonts.caption)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(M.raised, in: M.shape(8))
                    .foregroundStyle(M.ink)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            HStack(spacing: 8) {
                Text(L10n.t("audio.mixer.balance", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
                Text("L")
                    .font(M.Fonts.mono(9.5))
                    .foregroundStyle(M.quiet)
                Slider(
                    value: Binding(
                        get: { Double((proc.balance * 100).rounded()) },
                        set: { val in
                            guard previewFixture == nil else { return }
                            coordinator.recordManualChange()
                            let snapped = AudioProcessTapEngine.clampBalance(Float(val.rounded() / 100.0))
                            AudioProcessTapEngine.shared.setAppBalance(pid: proc.pid, bundleID: proc.bundleID, balance: snapped)
                            persistMixRules()
                            updateLocalProcessBalance(pid: proc.pid, balance: snapped)
                        }
                    ),
                    in: -100...100
                )
                .tint(FlagshipPalette.primary)
                Text("R")
                    .font(M.Fonts.mono(9.5))
                    .foregroundStyle(M.quiet)
                Text(balanceReadout(for: proc.balance))
                    .font(M.Fonts.mono(10))
                    .foregroundStyle(abs(proc.balance) < 0.005 ? M.sub : FlagshipPalette.primary)
                    .frame(width: 44, alignment: .trailing)
                if abs(proc.balance) >= 0.005 {
                    Action("arrow.counterclockwise", L10n.t("audio.mixer.balance_center", lang: lang), kind: .soft) {
                        guard previewFixture == nil else { return }
                        coordinator.recordManualChange()
                        AudioProcessTapEngine.shared.setAppBalance(pid: proc.pid, bundleID: proc.bundleID, balance: 0.0)
                        persistMixRules()
                        updateLocalProcessBalance(pid: proc.pid, balance: 0.0)
                    }
                }
            }

            // Dual L/R Real-Time VU Meter Canvas (Zero-Green High-Contrast Palette)
            VUMeterBarCanvas(left: proc.rmsLeft, right: proc.rmsRight, peakLeft: proc.peakLeft, peakRight: proc.peakRight, muted: proc.isMuted)
                .frame(height: 12)
        }
        .padding(12)
        .background(M.over, in: M.shape(13))
    }

    // MARK: - Tab 3: Interactive 10-Band Parametric EQ Curve

    private var equalizerTabView: some View {
        FlagshipSectionCard(
            title: L10n.t("audio.eq.title", lang: lang),
            icon: "waveform.path",
            tint: FlagshipPalette.indigo,
            headerTrailing: {
                HStack(spacing: 8) {
                    Action("arrow.counterclockwise", L10n.t("audio.eq.reset_flat", lang: lang), kind: .soft) {
                        guard previewFixture == nil else { return }
                        applyEQPreset(.flat)
                    }
                    Button {
                        guard previewFixture == nil else { return }
                        coordinator.recordManualChange()
                        eqEnabled.toggle()
                        AudioProcessTapEngine.shared.setEQEnabled(eqEnabled)
                        try? host.vault.setKV(pluginID: pluginID, key: "eq_enabled", value: eqEnabled ? "true" : "false")
                    } label: {
                        ModivSwitch(isOn: eqEnabled)
                    }
                    .buttonStyle(.plain)
                }
            }
        ) {
            FlowChipLayout(spacing: 6, rowSpacing: 6) {
                ForEach(EQPreset.allCases.filter { $0 != .custom }) { preset in
                    Action("", preset.localizedTitle(lang: lang), kind: eqPreset == preset ? .primary : .soft) {
                        guard previewFixture == nil else { return }
                        applyEQPreset(preset)
                    }
                }
                if eqPreset == .custom {
                    StatusPill(label: EQPreset.custom.localizedTitle(lang: lang), tone: .accent)
                }
            }

            // Interactive Frequency Response Curve Canvas
            eqCurveCanvas
                .frame(height: 138)
                .padding(.vertical, 4)

            // 10-Band Controls Grid
            let bandCols = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: availableWidth < 680 ? 5 : 10)
            LazyVGrid(columns: bandCols, spacing: 8) {
                ForEach(0..<EQPreset.centerFrequencies.count, id: \.self) { idx in
                    let gain = idx < eqGains.count ? eqGains[idx] : 0
                    VStack(spacing: 5) {
                        Text(String(format: "%+.1f", gain))
                            .font(M.Fonts.mono(9.5))
                            .foregroundStyle(abs(gain) < 0.1 ? M.sub : (gain > 0 ? FlagshipPalette.primary : FlagshipPalette.rose))
                        Slider(
                            value: Binding(
                                get: { Double(idx < eqGains.count ? eqGains[idx] : 0) },
                                set: { next in
                                    guard previewFixture == nil else { return }
                                    coordinator.recordManualChange()
                                    let val = Float((next * 2.0).rounded() / 2.0)
                                    if idx < eqGains.count {
                                        eqGains[idx] = val
                                    }
                                    eqPreset = .custom
                                    AudioProcessTapEngine.shared.setEQBand(index: idx, gainDB: val)
                                    persistEQState()
                                }
                            ),
                            in: -12...12
                        )
                        .tint(FlagshipPalette.indigo)
                        Text(EQPreset.frequencyLabels[idx])
                            .font(M.Fonts.mono(10))
                            .foregroundStyle(M.sub)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 6)
                    .background(M.over, in: M.shape(10))
                }
            }
        }
    }

    private var eqCurveCanvas: some View {
        let curve = AudioProcessTapEngine.frequencyResponseCurve(gains: eqGains, sampleCount: 64)
        let activeTint = eqEnabled ? FlagshipPalette.indigo : M.quiet

        return Canvas { ctx, size in
            let padX: CGFloat = 10
            let padY: CGFloat = 12
            let w = max(20, size.width - padX * 2)
            let h = max(20, size.height - padY * 2)
            let midY = padY + h / 2

            // Zero dB and +/-6 dB subtle functional reference guides
            for frac in [0.25, 0.5, 0.75] {
                let y = padY + h * frac
                var ref = Path()
                ref.move(to: CGPoint(x: padX, y: y))
                ref.addLine(to: CGPoint(x: padX + w, y: y))
                ctx.stroke(ref, with: .color(Color.primary.opacity(frac == 0.5 ? 0.14 : 0.06)), lineWidth: 1)
            }

            guard curve.count >= 2 else { return }
            let pts: [CGPoint] = curve.enumerated().map { i, db in
                let x = padX + w * CGFloat(i) / CGFloat(curve.count - 1)
                let norm = CGFloat(db) / 14.0
                let y = midY - norm * (h / 2)
                return CGPoint(x: x, y: min(padY + h, max(padY, y)))
            }

            var line = Path()
            line.move(to: pts[0])
            for i in 1..<pts.count {
                let prev = pts[i - 1]
                let cur = pts[i]
                let midX = (prev.x + cur.x) / 2
                line.addCurve(to: cur, control1: CGPoint(x: midX, y: prev.y), control2: CGPoint(x: midX, y: cur.y))
            }

            var fillPath = line
            fillPath.addLine(to: CGPoint(x: pts.last!.x, y: midY))
            fillPath.addLine(to: CGPoint(x: pts[0].x, y: midY))
            fillPath.closeSubpath()

            ctx.fill(
                fillPath,
                with: .linearGradient(
                    Gradient(colors: [activeTint.opacity(0.32), activeTint.opacity(0.04)]),
                    startPoint: CGPoint(x: 0, y: padY),
                    endPoint: CGPoint(x: 0, y: padY + h)
                )
            )
            ctx.stroke(line, with: .color(activeTint), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))

            // 10 Band control point markers
            let logMin = log10(20.0)
            let logMax = log10(20_000.0)
            for (idx, freq) in EQPreset.centerFrequencies.enumerated() where idx < eqGains.count {
                let t = (log10(Double(freq)) - logMin) / (logMax - logMin)
                let bx = padX + w * CGFloat(t)
                let by = midY - (CGFloat(eqGains[idx]) / 14.0) * (h / 2)
                let dot = CGRect(x: bx - 4, y: by - 4, width: 8, height: 8)
                ctx.fill(Path(ellipseIn: dot), with: .color(activeTint))
            }
        }
        .background(M.over, in: M.shape(13))
    }

    // MARK: - Tab 4: Device Connection Priority Rules

    private var devicePriorityTabView: some View {
        VStack(spacing: 14) {
            FlagshipSectionCard(
            title: L10n.t("audio.priority.title", lang: lang),
            icon: "list.number",
            tint: FlagshipPalette.secondary,
            headerTrailing: {
                HStack(spacing: 6) {
                    Action("plus", L10n.t("audio.priority.sync_connected", lang: lang), kind: .soft) {
                        guard previewFixture == nil else { return }
                        syncRulesFromConnectedDevices()
                    }
                    Action("play.fill", L10n.t("audio.priority.apply_now", lang: lang), kind: .selected) {
                        guard previewFixture == nil else { return }
                        let applied = AudioBroker.shared.applyDevicePriorityRules()
                        refreshMaster()
                        let msg = [applied.outputSwitched, applied.inputSwitched].compactMap { $0 }.joined(separator: " · ")
                        appState.showToast(msg.isEmpty ? L10n.t("audio.priority.already_highest", lang: lang) : msg)
                    }
                }
            }
        ) {
            if priorityRules.isEmpty {
                FlagshipEmptyState(
                    icon: "hifispeaker.2",
                    title: L10n.t("audio.priority.empty_title", lang: lang),
                    subtitle: L10n.t("audio.priority.empty_subtitle", lang: lang),
                    actionTitle: L10n.t("audio.priority.import_connected", lang: lang),
                    actionIcon: "plus"
                ) {
                    guard previewFixture == nil else { return }
                    syncRulesFromConnectedDevices()
                }
            } else {
                VStack(spacing: 7) {
                    ForEach(Array(priorityRules.enumerated()), id: \.element.id) { idx, rule in
                        HStack(spacing: 10) {
                            Text("#\(idx + 1)")
                                .font(M.Fonts.metric)
                                .foregroundStyle(FlagshipPalette.secondary)
                                .frame(width: 26)
                            StatusPill(
                                label: rule.isInput ? L10n.t("audio.priority.in", lang: lang) : L10n.t("audio.priority.out", lang: lang),
                                tone: rule.isInput ? .accent : .neutral
                            )
                            Text(rule.deviceName)
                                .font(M.Fonts.label)
                                .foregroundStyle(rule.enabled ? M.ink : M.quiet)
                                .lineLimit(1)
                            Spacer()
                            Tool("chevron.up", L10n.t("audio.priority.move_up", lang: lang), side: 24) {
                                guard previewFixture == nil else { return }
                                moveRule(at: idx, delta: -1)
                            }
                            .disabled(idx == 0)
                            Tool("chevron.down", L10n.t("audio.priority.move_down", lang: lang), side: 24) {
                                guard previewFixture == nil else { return }
                                moveRule(at: idx, delta: 1)
                            }
                            .disabled(idx == priorityRules.count - 1)
                            Button {
                                guard previewFixture == nil else { return }
                                priorityRules[idx].enabled.toggle()
                                persistPriorityRules()
                            } label: {
                                ModivSwitch(isOn: rule.enabled)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(10)
                        .background(M.over, in: M.shape(11))
                    }
                }
            }
            }

            AudioHiddenDevicesSection(
                devices: snapshot.devices,
                config: $hiddenDevicesConfig,
                lang: lang,
                isPreview: previewFixture != nil,
                onChanged: { persistHiddenDevices() },
                onToast: { msg in appState.showToast(msg) }
            )
        }
    }

    // MARK: - Quick Configs & Auto-Apply Actions

    private func saveCurrentQuickConfig(name: String) {
        guard previewFixture == nil else { return }
        let backend = LiveAudioQuickConfigBackend()
        let captured = AudioQuickConfig.capture(name: name, from: backend.captureState())
        var next = coordinator.quickConfigs
        next.insert(captured, at: 0)
        coordinator.updateQuickConfigs(next)
        persistQuickConfigs(next)
    }

    private func overwriteQuickConfig(_ existing: AudioQuickConfig) {
        guard previewFixture == nil else { return }
        let backend = LiveAudioQuickConfigBackend()
        let captured = AudioQuickConfig.capture(name: existing.name, from: backend.captureState())
        let updated = AudioQuickConfig(
            id: existing.id,
            name: existing.name,
            outputDeviceUID: captured.outputDeviceUID,
            outputDeviceName: captured.outputDeviceName,
            outputVolume: captured.outputVolume,
            outputMuted: captured.outputMuted,
            inputDeviceUID: captured.inputDeviceUID,
            inputDeviceName: captured.inputDeviceName,
            inputVolume: captured.inputVolume,
            inputMuted: captured.inputMuted,
            appMixRules: captured.appMixRules,
            eq: captured.eq,
            createdAt: existing.createdAt,
            updatedAt: Date()
        )
        var next = coordinator.quickConfigs
        if let idx = next.firstIndex(where: { $0.id == existing.id }) {
            next[idx] = updated
            coordinator.updateQuickConfigs(next)
            persistQuickConfigs(next)
        }
    }

    private func deleteQuickConfig(id: UUID) {
        guard previewFixture == nil else { return }
        var nextConfigs = coordinator.quickConfigs
        nextConfigs.removeAll { $0.id == id }
        coordinator.updateQuickConfigs(nextConfigs)
        persistQuickConfigs(nextConfigs)

        var nextAuto = coordinator.autoApplyConfig
        nextAuto.rules.removeAll { $0.configID == id }
        coordinator.updateAutoApplyConfig(nextAuto)
        persistAutoApplyConfig(nextAuto)
    }

    private func applyQuickConfig(_ config: AudioQuickConfig) {
        guard previewFixture == nil else { return }
        _ = coordinator.applyQuickConfig(config)
    }

    private func revertLastQuickConfig() {
        guard previewFixture == nil else { return }
        if coordinator.restorePreviousState() {
            appState.showToast(L10n.t("audio.configs.reverted_toast", lang: lang))
        }
    }

    private func syncAfterProgrammaticApply() {
        isSyncingUI = true
        refreshAll()
        let eqState = AudioProcessTapEngine.shared.currentEQState()
        eqPreset = eqState.preset
        eqGains = eqState.gains
        eqEnabled = eqState.enabled
        persistMixRules()
        persistEQState()
        isSyncingUI = false
    }

    private func handleAutoApplyConfigChanged(_ updated: AudioAutoApplyConfig) {
        guard previewFixture == nil else { return }
        coordinator.updateAutoApplyConfig(updated)
        persistAutoApplyConfig(updated)
    }

    private func configureViewListeners() {
        guard previewFixture == nil else { return }
        AudioBroker.shared.setDeviceListObserver(id: Self.viewRefreshObserverID) {
            Task { @MainActor in
                refreshMaster()
            }
        }
        AudioBroker.shared.setBluetoothMicGuard(
            enabled: btGuardEnabled,
            preferredMicUID: preferredMicUID.isEmpty ? nil : preferredMicUID,
            onIntervention: { restoredName in
                Task { @MainActor in
                    refreshMaster()
                    appState.showToast(L10n.tf("audio.bt_guard.restored_toast", lang: lang, restoredName))
                }
            }
        )
        configureInputVolumeLock()
    }

    private func configureInputVolumeLock() {
        guard previewFixture == nil else { return }
        let config = AudioInputVolumeLockConfig(
            enabled: inputVolumeLockEnabled,
            targetVolume: inputVolumeLockTarget
        )
        AudioBroker.shared.setInputVolumeLock(
            config: config,
            onRestored: { restored in
                Task { @MainActor in
                    refreshMaster()
                    appState.showToast(L10n.tf("audio.input_lock.restored_toast", lang: lang, Int((restored * 100).rounded())))
                }
            }
        )
    }

    // MARK: - Helpers & Vault Persistence

    private func refreshAll() {
        refreshMaster()
        refreshProcesses()
    }

    private func refreshMaster() {
        isSyncingUI = true
        snapshot = AudioBroker.shared.masterSnapshot()
        outputVolume = Double((snapshot.outputVolume * 100).rounded())
        inputVolume = Double((snapshot.inputVolume * 100).rounded())
        let lockCfg = AudioBroker.shared.inputVolumeLockStatus()
        inputVolumeLockEnabled = lockCfg.enabled
        inputVolumeLockTarget = lockCfg.targetVolume
        inputVolumeSupported = AudioBroker.shared.supportsInputVolumeWrite()
        btGuardEnabled = snapshot.btGuard.enabled
        if preferredMicUID.isEmpty, let uid = snapshot.btGuard.preferredMicUID {
            preferredMicUID = uid
        }
        isSyncingUI = false
    }

    private func refreshProcesses() {
        appProcesses = AudioProcessTapEngine.shared.discoverAudioProcesses()
        tapCapability = AudioProcessTapEngine.shared.capability()
    }

    private func updateLocalProcessVolume(pid: pid_t, volume: Float) {
        if let idx = appProcesses.firstIndex(where: { $0.pid == pid }) {
            appProcesses[idx].volume = volume
        }
    }

    private func updateLocalProcessBalance(pid: pid_t, balance: Float) {
        if let idx = appProcesses.firstIndex(where: { $0.pid == pid }) {
            appProcesses[idx].balance = balance
        }
    }

    private func balanceReadout(for balance: Float) -> String {
        let pct = Int((AudioProcessTapEngine.clampBalance(balance) * 100).rounded())
        if pct == 0 {
            return L10n.t("audio.mixer.balance_center", lang: lang)
        }
        return pct < 0
            ? L10n.tf("audio.mixer.balance_left", lang: lang, abs(pct))
            : L10n.tf("audio.mixer.balance_right", lang: lang, pct)
    }

    private func outputName(for uid: String?) -> String {
        guard let uid, !uid.isEmpty else { return L10n.t("audio.mixer.default_short", lang: lang) }
        return snapshot.outputs.first(where: { $0.uid == uid })?.name ?? uid
    }

    private func applyEQPreset(_ preset: EQPreset) {
        coordinator.recordManualChange()
        eqPreset = preset
        eqGains = preset.defaultGains
        AudioProcessTapEngine.shared.applyEQPreset(preset)
        persistEQState()
    }

    private func syncRulesFromConnectedDevices() {
        var next = priorityRules
        var existingKeys = Set(next.map { "\($0.deviceUID)|\($0.isInput)" })
        for dev in snapshot.outputs where existingKeys.insert("\(dev.uid)|false").inserted {
            next.append(DevicePriorityRule(deviceUID: dev.uid, deviceName: dev.name, isInput: false, priority: next.count))
        }
        for dev in snapshot.inputs where existingKeys.insert("\(dev.uid)|true").inserted {
            next.append(DevicePriorityRule(deviceUID: dev.uid, deviceName: dev.name, isInput: true, priority: next.count))
        }
        priorityRules = next
        persistPriorityRules()
    }

    private func moveRule(at idx: Int, delta: Int) {
        let target = idx + delta
        guard target >= 0 && target < priorityRules.count else { return }
        priorityRules.swapAt(idx, target)
        for i in 0..<priorityRules.count {
            priorityRules[i].priority = i
        }
        persistPriorityRules()
    }

    private func startVUPolling() {
        stopVUPolling()
        DemandDrivenScheduler.shared.setActiveForegroundOwner(pluginID)
        vuTimerID = DemandDrivenScheduler.shared.register(
            owner: pluginID,
            tier: .foreground,
            interval: 0.25,
            tolerance: 0.08
        ) {
            DispatchQueue.main.async {
                for idx in appProcesses.indices {
                    let m = AudioProcessTapEngine.shared.meterLevels(for: appProcesses[idx].pid)
                    appProcesses[idx].peakLeft = m.peakLeft
                    appProcesses[idx].peakRight = m.peakRight
                    appProcesses[idx].rmsLeft = m.rmsLeft
                    appProcesses[idx].rmsRight = m.rmsRight
                }
            }
        }
    }

    private func stopVUPolling() {
        if let id = vuTimerID {
            DemandDrivenScheduler.shared.unregister(id: id)
            vuTimerID = nil
        }
    }

    private func persistMixRules() {
        let rules = AudioProcessTapEngine.shared.exportMixRules()
        if let data = try? JSONEncoder().encode(rules), let str = String(data: data, encoding: .utf8) {
            try? host.vault.setKV(pluginID: pluginID, key: "app_mix_rules_json", value: str)
        }
    }

    private func persistEQState() {
        try? host.vault.setKV(pluginID: pluginID, key: "eq_preset", value: eqPreset.rawValue)
        try? host.vault.setKV(pluginID: pluginID, key: "eq_enabled", value: eqEnabled ? "true" : "false")
        if let data = try? JSONEncoder().encode(eqGains), let str = String(data: data, encoding: .utf8) {
            try? host.vault.setKV(pluginID: pluginID, key: "eq_gains_json", value: str)
        }
    }

    private func persistHiddenDevices() {
        guard let encoded = hiddenDevicesConfig.encodedJSONString() else { return }
        try? host.vault.setKV(pluginID: pluginID, key: "hidden_devices_json", value: encoded)
    }

    private func persistPriorityRules() {
        AudioBroker.shared.setPriorityRules(priorityRules)
        if let data = try? JSONEncoder().encode(priorityRules), let str = String(data: data, encoding: .utf8) {
            try? host.vault.setKV(pluginID: pluginID, key: "device_priority_json", value: str)
        }
    }

    private func persistQuickConfigs(_ configs: [AudioQuickConfig]) {
        if let data = try? JSONEncoder().encode(configs), let str = String(data: data, encoding: .utf8) {
            try? host.vault.setKV(pluginID: pluginID, key: "quick_configs_json", value: str)
        }
    }

    private func persistAutoApplyConfig(_ config: AudioAutoApplyConfig) {
        if let data = try? JSONEncoder().encode(config), let str = String(data: data, encoding: .utf8) {
            try? host.vault.setKV(pluginID: pluginID, key: "auto_apply_config_json", value: str)
        }
    }

    private func persistInputVolumeLock() {
        let cfg = AudioInputVolumeLockConfig(
            enabled: inputVolumeLockEnabled,
            targetVolume: inputVolumeLockTarget
        )
        if let data = try? JSONEncoder().encode(cfg), let str = String(data: data, encoding: .utf8) {
            try? host.vault.setKV(pluginID: pluginID, key: "input_volume_lock_json", value: str)
        }
    }

    private func loadPersistedState() {
        let eqState = AudioProcessTapEngine.shared.currentEQState()
        eqPreset = eqState.preset
        eqGains = eqState.gains
        eqEnabled = eqState.enabled

        btGuardEnabled = (try? host.vault.getKV(pluginID: pluginID, key: "bt_mic_guard_enabled")) != "false"
        preferredMicUID = (try? host.vault.getKV(pluginID: pluginID, key: "preferred_mic_uid")) ?? ""
        if let rawLock = try? host.vault.getKV(pluginID: pluginID, key: "input_volume_lock_json") {
            let lockCfg = AudioInputVolumeLockConfig.decodeCompatible(from: rawLock)
            inputVolumeLockEnabled = lockCfg.enabled
            inputVolumeLockTarget = lockCfg.targetVolume
        } else {
            inputVolumeLockEnabled = false
            inputVolumeLockTarget = AudioInputVolumeLockConfig.defaultTargetVolume
        }
        configureInputVolumeLock()
        if let rawHidden = try? host.vault.getKV(pluginID: pluginID, key: "hidden_devices_json") {
            hiddenDevicesConfig = AudioHiddenDevicesConfig.decodeCompatible(from: rawHidden)
        } else {
            hiddenDevicesConfig = .empty
        }
        if let raw = try? host.vault.getKV(pluginID: pluginID, key: "device_priority_json") {
            let res = ResilientListDecoder.decodeList(
                DevicePriorityRule.self,
                from: raw,
                isValid: { !$0.deviceUID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            )
            if res.hasLoss {
                try? host.vault.setKV(
                    pluginID: pluginID,
                    key: ResilientPersistenceGuard.backupKVKey(for: "device_priority_json"),
                    value: raw
                )
            }
            if !res.isCorrupted {
                priorityRules = res.items
                AudioBroker.shared.setPriorityRules(res.items)
            }
        }
        if !coordinator.isActive {
            let loadedConfigs: [AudioQuickConfig]
            if let rawConfigs = try? host.vault.getKV(pluginID: pluginID, key: "quick_configs_json") {
                loadedConfigs = AudioQuickConfig.decodeListCompatible(from: rawConfigs)
            } else {
                loadedConfigs = []
            }
            let loadedAuto: AudioAutoApplyConfig
            if let rawAuto = try? host.vault.getKV(pluginID: pluginID, key: "auto_apply_config_json") {
                loadedAuto = AudioAutoApplyConfig.decodeCompatible(from: rawAuto)
            } else {
                loadedAuto = .default
            }
            coordinator.activate(
                quickConfigs: loadedConfigs,
                autoApplyConfig: loadedAuto
            )
        }
    }
}

/// 무녹색 고대비 실시간 L/R VU 미터 캔버스 (Cyan/Sky -> Amber -> Danger).
private struct VUMeterBarCanvas: View {
    let left: Float
    let right: Float
    let peakLeft: Float
    let peakRight: Float
    let muted: Bool

    var body: some View {
        Canvas { ctx, size in
            let rowH = max(3, (size.height - 2) / 2)
            let channels: [(y: CGFloat, rms: Float, peak: Float)] = [
                (0, muted ? 0 : left, muted ? 0 : peakLeft),
                (rowH + 2, muted ? 0 : right, muted ? 0 : peakRight)
            ]

            let gradient = Gradient(colors: [
                FlagshipPalette.secondary,
                FlagshipPalette.primary,
                FlagshipPalette.amber,
                M.danger
            ])

            for ch in channels {
                let bg = CGRect(x: 0, y: ch.y, width: size.width, height: rowH)
                ctx.fill(Path(roundedRect: bg, cornerRadius: rowH / 2), with: .color(Color.primary.opacity(0.08)))

                let fillW = size.width * CGFloat(min(1, max(0, ch.rms)))
                if fillW > 1 {
                    let fg = CGRect(x: 0, y: ch.y, width: fillW, height: rowH)
                    ctx.fill(
                        Path(roundedRect: fg, cornerRadius: rowH / 2),
                        with: .linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
                    )
                }

                let peakX = size.width * CGFloat(min(1, max(0, ch.peak)))
                if peakX > 2 {
                    let marker = CGRect(x: min(size.width - 2, peakX), y: ch.y, width: 2, height: rowH)
                    ctx.fill(Path(roundedRect: marker, cornerRadius: 1), with: .color(M.ink.opacity(0.75)))
                }
            }
        }
    }
}

/// 메뉴바 팝오버(376x590) 전용 컴팩트 오디오 믹서·에어팟 가드 뷰.
struct AudioPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState

    @State private var snap = AudioBroker.shared.masterSnapshot()
    @State private var volume: Double = Double((AudioBroker.shared.outputVolume() * 100).rounded())
    @State private var btGuard: Bool = AudioBroker.shared.bluetoothGuardStatus().enabled
    @State private var apps: [AppAudioProcess] = AudioProcessTapEngine.shared.discoverAudioProcesses()

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Glyph("slider.vertical.3", 16)
                    .foregroundStyle(FlagshipPalette.amber)
                    .frame(width: 30, height: 30)
                    .background(FlagshipPalette.amber.opacity(0.14), in: M.shape(8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.t("audio.popover.title", lang: lang))
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                    Text(snap.outputs.first(where: \.isDefaultOutput)?.name ?? "-")
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                }
                Spacer()
                Action(
                    snap.inputMuted ? "mic.slash.fill" : "mic.fill",
                    snap.inputMuted ? L10n.t("audio.popover.mic_off", lang: lang) : L10n.t("audio.popover.mic_on", lang: lang),
                    kind: snap.inputMuted ? .destructive : .soft
                ) {
                    AudioAutoApplyCoordinator.shared.recordManualChange()
                    _ = AudioBroker.shared.toggleInputMute()
                    snap = AudioBroker.shared.masterSnapshot()
                }
            }

            FlagshipSliderRow(
                icon: snap.outputMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                tint: FlagshipPalette.amber,
                title: L10n.t("audio.popover.master", lang: lang),
                valueLabel: snap.outputMuted ? L10n.t("audio.mixer.mute_short", lang: lang) : "\(Int(volume.rounded()))%",
                value: $volume,
                range: 0...100,
                step: 1
            )
            .onChange(of: volume) { _, next in
                AudioAutoApplyCoordinator.shared.recordManualChange()
                _ = AudioBroker.shared.setOutputVolume(Float(next / 100.0))
            }

            FlagshipToggleRow(
                icon: "airpodspro",
                tint: FlagshipPalette.primary,
                title: L10n.t("audio.popover.airpods_guard", lang: lang),
                isOn: $btGuard
            ) { next in
                try? host.vault.setKV(pluginID: FlagshipCatalog.audioID, key: "bt_mic_guard_enabled", value: next ? "true" : "false")
                AudioBroker.shared.setBluetoothMicGuard(enabled: next)
                snap = AudioBroker.shared.masterSnapshot()
            }

            if !apps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.t("audio.popover.active_apps", lang: lang))
                        .font(M.Fonts.small)
                        .foregroundStyle(M.sub)
                    ForEach(apps.prefix(4)) { proc in
                        HStack(spacing: 8) {
                            AppGlyph(bundle: proc.bundleID, size: 16)
                            Text(proc.name)
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.ink)
                                .lineLimit(1)
                                .frame(width: 78, alignment: .leading)
                            Slider(
                                value: Binding(
                                    get: { Double((proc.volume * 100).rounded()) },
                                    set: { val in
                                        let snapped = Float((val / 2.0).rounded() * 2.0 / 100.0)
                                        AudioProcessTapEngine.shared.setAppVolume(pid: proc.pid, bundleID: proc.bundleID, volume: snapped)
                                        apps = AudioProcessTapEngine.shared.discoverAudioProcesses()
                                    }
                                ),
                                in: 0...200
                            )
                            .tint(FlagshipPalette.amber)
                            Text("\(Int((proc.volume * 100).rounded()))%")
                                .font(M.Fonts.mono(10))
                                .foregroundStyle(M.sub)
                                .frame(width: 34, alignment: .trailing)
                        }
                    }
                }
                .padding(10)
                .background(M.over, in: M.shape(12))
            }

            Spacer(minLength: 2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(M.cell, in: M.shape(16))
        .onAppear {
            snap = AudioBroker.shared.masterSnapshot()
            volume = Double((snap.outputVolume * 100).rounded())
            btGuard = snap.btGuard.enabled
            apps = AudioProcessTapEngine.shared.discoverAudioProcesses()
        }
    }
}
