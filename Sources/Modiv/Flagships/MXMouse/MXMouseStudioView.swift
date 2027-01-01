import AppKit
import ModivBrokers
import ModivCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Live Hardware State Bridge (Real-Time Physical Button / Mode-Shift / Tilt Sync)

@MainActor
final class MXMouseLiveMonitor: ObservableObject {
    static let shared = MXMouseLiveMonitor()

    @Published var settings: MXMouseSettings = MXPointerScrollEngine.shared.currentSettings()
    @Published var battery: MXBatterySnapshot? = LogitechHIDPPBroker.shared.batterySnapshot
    @Published var pulsedHotspotID: String?
    @Published var lastSyncSummary: String = ""

    private var pulseResetTask: Task<Void, Never>?

    func bindEngine() {
        MXPointerScrollEngine.shared.onHardwareStateChanged = { [weak self] updated, hotspotTag in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.settings = updated
                if let tag = hotspotTag {
                    self.triggerPulse(tag)
                }
            }
        }
        LogitechHIDPPBroker.shared.onBatteryUpdated = { [weak self] snap in
            Task { @MainActor [weak self] in
                self?.battery = snap
            }
        }
    }

    func refreshFromEngine() {
        settings = MXPointerScrollEngine.shared.currentSettings()
        battery = LogitechHIDPPBroker.shared.batterySnapshot
    }

    func triggerPulse(_ hotspotID: String) {
        pulsedHotspotID = hotspotID
        pulseResetTask?.cancel()
        pulseResetTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            self?.pulsedHotspotID = nil
        }
    }
}

// MARK: - MXMouseFlagshipModule (FlagshipStudioModule Contract)

@MainActor
public struct MXMouseFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.mxMouseID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(MXMouseStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(MXMousePopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let cfg = MXPointerScrollEngine.shared.currentSettings()
        if let batt = LogitechHIDPPBroker.shared.batterySnapshot {
            return "MX · \(cfg.hardwareDPI) · \(batt.percentage)%"
        }
        return "MX · \(cfg.hardwareDPI) DPI"
    }

    public func estimatedMemoryBytes() -> UInt64 {
        MXPointerScrollEngine.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        let vault = host.vault
        let pid = Self.pluginID
        MXPointerScrollEngine.shared.onPersistSettings = { json in
            try? vault.setKV(pluginID: pid, key: "mx_mouse_settings_json", value: json)
        }
        let savedJSON = try? vault.getKV(pluginID: pid, key: "mx_mouse_settings_json")
        let migratedV5 = (try? vault.getKV(pluginID: pid, key: "mx_scroll_scale_v5")) == "1"
        if let json = savedJSON, !json.isEmpty {
            MXPointerScrollEngine.shared.importSettingsJSON(json)
        }
        MXMouseLiveMonitor.shared.bindEngine()
        MXPointerScrollEngine.shared.start()
        if !migratedV5 || savedJSON == nil || savedJSON?.isEmpty == true {
            // 50%(1.0x) 네이티브 직결 + HiRes 8x 폭주 방지(false) 1회 마이그레이션
            let cur = MXPointerScrollEngine.shared.currentSettings()
            MXPointerScrollEngine.shared.updateSettings({ s in
                s.hiResWheelEnabled = false
                if savedJSON == nil || savedJSON?.isEmpty == true || abs(cur.scrollSpeedMultiplier - 1.0) < 0.01 {
                    s.scrollEngineMode = .hiresRaw
                    s.scrollSpeedMultiplier = 0.50
                    s.pointerSpeedGain = 1.0
                }
            }, syncHardware: false, applySystemPointer: false)
            try? vault.setKV(pluginID: pid, key: "mx_scroll_scale_v5", value: "1")
        }
        MXMouseLiveMonitor.shared.refreshFromEngine()
    }

    public func suspend() {
        MXPointerScrollEngine.shared.stop()
        DemandDrivenScheduler.shared.unregister(owner: Self.pluginID)
    }

    public func teardown() {
        MXPointerScrollEngine.shared.teardown()
    }
}

// MARK: - Logi Options+ Style 4-Section Navigation Rail

enum MXStudioSection: String, CaseIterable, Identifiable {
    case buttons
    case pointerScroll
    case easySwitchApps
    case settingsMigration

    var id: String { rawValue }

    func title(lang: ResolvedLanguage) -> String {
        switch self {
        case .buttons: return L10n.t("mxmouse.section.buttons", lang: lang)
        case .pointerScroll: return L10n.t("mxmouse.section.pointer_scroll", lang: lang)
        case .easySwitchApps: return L10n.t("mxmouse.section.apps_flow", lang: lang)
        case .settingsMigration: return L10n.t("mxmouse.section.settings_sync", lang: lang)
        }
    }

    var icon: String {
        switch self {
        case .buttons: return "slider.horizontal.3"
        case .pointerScroll: return "computermouse"
        case .easySwitchApps: return "app.badge.checkmark"
        case .settingsMigration: return "gearshape.2"
        }
    }
}

// MARK: - MXMouseStudioView (Photorealistic Pro Hardware Studio)

struct MXMouseStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @ObservedObject private var liveMonitor = MXMouseLiveMonitor.shared
    @State private var section: MXStudioSection
    @State private var selectedHotspot: MXHotspot = .modeShift
    @State private var activeAppBundle: String
    @State private var devices: [MXConnectedDevice] = LogitechHIDPPBroker.shared.discoverLogitechDevices()
    @State private var battery: MXBatterySnapshot? = LogitechHIDPPBroker.shared.batterySnapshot
    @State private var logiConflict: LogiConflictReport = LogitechHIDPPBroker.shared.detectLogiOptionsProcesses()
    @State private var diagnostics: [HIDPPDiagnosticEntry] = LogitechHIDPPBroker.shared.recentDiagnostics()
    @State private var hidConnected: Bool = LogitechHIDPPBroker.shared.isChannelOpen
    @State private var hidError: BrokerMessage? = LogitechHIDPPBroker.shared.lastErrorMessage
    @State private var inputTrusted: Bool = PermissionCenter.shared.isGranted(.inputMonitoring)
    @State private var axTrusted: Bool = PermissionCenter.shared.isGranted(.accessibility)
    @State private var selectedNewAppBundle: String = ""
    @State private var pendingBackupPreview: MXProfileBackupPreview?
    @State private var backupErrorMessage: String?

    init(
        host: PluginHost,
        appState: ModivAppState,
        availableWidth: CGFloat,
        initialSection: MXStudioSection = .buttons,
        initialAppBundle: String = "__GLOBAL__",
        initialHotspot: MXHotspot = .modeShift,
        initialBackupPreview: MXProfileBackupPreview? = nil,
        initialBackupError: String? = nil
    ) {
        self.host = host
        self.appState = appState
        self.availableWidth = availableWidth
        _section = State(initialValue: initialSection)
        _activeAppBundle = State(initialValue: initialAppBundle)
        _selectedHotspot = State(initialValue: initialHotspot)
        _pendingBackupPreview = State(initialValue: initialBackupPreview)
        _backupErrorMessage = State(initialValue: initialBackupError)
    }

    private var lang: ResolvedLanguage { appState.lang }
    private var isCompact: Bool { availableWidth < 740 }
    private var primaryDevice: MXConnectedDevice? { devices.first }
    private var maxDPI: Int { primaryDevice?.maxDPI ?? 4000 }
    private var settings: MXMouseSettings { liveMonitor.settings }

    private var activeProfileIndex: Int? {
        guard activeAppBundle != "__GLOBAL__" else { return nil }
        return settings.appProfiles.firstIndex { $0.bundleID == activeAppBundle }
    }

    private var activeProfile: MXAppProfile? {
        guard let idx = activeProfileIndex, settings.appProfiles.indices.contains(idx) else { return nil }
        return settings.appProfiles[idx]
    }

    private var runningApps: [(bundleID: String, name: String)] {
        let myPID = ProcessInfo.processInfo.processIdentifier
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != myPID }
            .compactMap { app -> (String, String)? in
                guard let bid = app.bundleIdentifier, !bid.isEmpty, !seen.contains(bid) else { return nil }
                seen.insert(bid)
                return (bid, app.localizedName ?? bid)
            }
            .sorted { $0.1 < $1.1 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            topActionRibbon

            if !inputTrusted {
                FlagshipPermissionBanner(kind: .inputMonitoring, lang: appState.lang) { refreshAll() }
            } else if !axTrusted {
                FlagshipPermissionBanner(kind: .accessibility, lang: appState.lang) { refreshAll() }
            }

            if isCompact {
                compactSectionStrip
                ScrollView(.vertical, showsIndicators: false) {
                    sectionContent
                        .padding(.bottom, 18)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    leftNavRail
                        .frame(width: 184)
                    ScrollView(.vertical, showsIndicators: false) {
                        sectionContent
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(.bottom, 18)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            MXMouseLiveMonitor.shared.bindEngine()
            refreshAll()
        }
    }

    // MARK: - Top Control Ribbon (App Profile Selector + 1:1 Logi Sync + Hardware Apply)

    private var topActionRibbon: some View {
        FlagshipFitRow(spacing: 7) {
            StatusPill(
                label: hidConnected
                    ? "HID++ 2.0"
                    : (primaryDevice != nil ? L10n.t("mxmouse.status.detected", lang: lang) : "MX Ready"),
                tone: hidConnected ? .ok : .accent
            )

            if let dev = primaryDevice {
                Text(dev.productName)
                    .font(M.Fonts.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
            }

            // 현재 휠 물리 모드 실시간 배지 (마우스 물리 버튼 클릭 시 < 5ms 즉시 반전)
            Button {
                MXPointerScrollEngine.shared.executeAction(.toggleWheelMode)
            } label: {
                HStack(spacing: 4) {
                    Glyph(settings.wheelPhysicalMode == .freeSpin ? "wind" : "lines.measurement.horizontal", 10.5)
                    Text(settings.wheelPhysicalMode.localizedTitle(lang: lang))
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(M.accent)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(M.accent.opacity(0.13), in: Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(L10n.t("mxmouse.status.toggle_wheel_help", lang: lang))

            if logiConflict.isLogiOptionsRunning {
                StatusPill(label: L10n.t("mxmouse.status.logi_coexisting", lang: lang), tone: .warn)
                    .help(L10n.t("mxmouse.status.logi_coexisting_help", lang: lang))
            } else {
                StatusPill(label: L10n.t("mxmouse.status.standalone", lang: lang), tone: .ok)
                    .help(L10n.t("mxmouse.status.standalone_help", lang: lang))
            }

        } trailing: {
            // 앱별 프로필 스위처 (+ 애플리케이션 추가)
            Menu {
                Button {
                    activeAppBundle = "__GLOBAL__"
                } label: {
                    if activeAppBundle == "__GLOBAL__" {
                        Label(L10n.t("mxmouse.profile.all_apps_menu", lang: lang), systemImage: "checkmark")
                    } else {
                        Text(L10n.t("mxmouse.profile.all_apps_menu", lang: lang))
                    }
                }
                Divider()
                ForEach(settings.appProfiles) { prof in
                    Button {
                        activeAppBundle = prof.bundleID
                    } label: {
                        if activeAppBundle == prof.bundleID {
                            Label(prof.appName, systemImage: "checkmark")
                        } else {
                            Text(prof.appName)
                        }
                    }
                }
                Divider()
                Button(L10n.t("mxmouse.profile.add_app_menu", lang: lang)) {
                    section = .easySwitchApps
                }
            } label: {
                HStack(spacing: 5) {
                    Glyph("app.badge", 11.5)
                    Text(activeProfile?.appName ?? L10n.t("mxmouse.profile.all_apps_short", lang: lang))
                        .font(M.Fonts.label)
                        .fontWeight(.medium)
                }
                .foregroundStyle(M.ink)
                .padding(.horizontal, 10)
                .frame(height: 29)
                .background(M.over, in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Action("arrow.triangle.2.circlepath", L10n.t("mxmouse.action.clone_logi", lang: lang), kind: .soft) {
                cloneFromLogiOptionsPlus()
            }

            Action("bolt.horizontal.fill", L10n.t("mxmouse.action.resync", lang: lang), kind: .soft) {
                syncHardwareNow()
            }
            .help(L10n.t("mxmouse.action.resync_help", lang: lang))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 46)
        .elevatedCard(14)
    }

    // MARK: - Left Logi-Style Navigation Rail

    private var leftNavRail: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(MXStudioSection.allCases) { item in
                let active = section == item
                Button {
                    withAnimation(.easeOut(duration: 0.14)) { section = item }
                } label: {
                    HStack(spacing: 9) {
                        Glyph(item.icon, 13.5)
                        Text(item.title(lang: lang))
                            .font(M.Fonts.label)
                            .fontWeight(active ? .semibold : .medium)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(active ? .white : M.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .frame(minHeight: 36)
                    .background(active ? M.primaryFill : Color.clear, in: M.shape(11))
                    .contentShape(M.shape(11))
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 16)

            // 좌하단 하드웨어 배터리 · 연결 · 메모리 요약 카드 (0x1000/0x1004 실측 배터리)
            let liveBattery = liveMonitor.battery ?? battery
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Glyph(liveBattery?.externalPower == true ? "bolt.fill" : "battery.75percent", 12)
                        .foregroundStyle((liveBattery?.percentage ?? 100) <= 20 ? M.warn : M.ok)
                    Text(liveBattery.map { "\($0.percentage)%" } ?? L10n.t("mxmouse.battery.measuring", lang: lang))
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.ink)
                    Spacer()
                    Glyph("wave.3.right", 11)
                        .foregroundStyle(M.accent)
                }
                Text(primaryDevice?.isBLE == true ? "Bluetooth LE" : "HID++ 2.0")
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                Text(verbatim: "\(settings.hardwareDPI) DPI · 0.1 MB")
                    .font(M.Fonts.mono(10.5))
                    .foregroundStyle(M.accent)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(M.over, in: M.shape(13))
        }
        .padding(10)
        .elevatedCard(16)
    }

    private var compactSectionStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(MXStudioSection.allCases) { item in
                    let active = section == item
                    Button { section = item } label: {
                        HStack(spacing: 5) {
                            Glyph(item.icon, 11.5)
                            Text(item.title(lang: lang)).font(M.Fonts.label).fontWeight(.semibold)
                        }
                        .foregroundStyle(active ? .white : M.ink)
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(active ? M.primaryFill : M.over, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Section Router

    @ViewBuilder
    private var sectionContent: some View {
        switch section {
        case .buttons:
            buttonsHeroSection
        case .pointerScroll:
            pointerAndScrollSection
        case .easySwitchApps:
            easySwitchAndAppsSection
        case .settingsMigration:
            settingsAndMigrationSection
        }
    }

    // MARK: - 1. Buttons Hero Stage + Context Customizer Inspector

    private var buttonsHeroSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let profile = activeProfile {
                profileOverrideBanner(profile: profile)
            }

            MXMaster3HeroStageView(
                settings: settings,
                activeProfile: activeProfile,
                selectedHotspot: selectedHotspot,
                pulsedHotspotID: liveMonitor.pulsedHotspotID,
                lang: lang
            ) { spot in
                selectedHotspot = spot
            }

            // 선택한 버튼 전용 즉시 커스터마이저 인스펙터
            selectedHotspotInspector

            MXMouseChordingCardView(lang: lang)
        }
    }

    private func profileOverrideBanner(profile: MXAppProfile) -> some View {
        HStack(spacing: 10) {
            Glyph("app.badge.checkmark", 13.5).foregroundStyle(M.accent)
            Text(L10n.tf("mxmouse.profile.editing_banner", lang: lang, profile.appName))
                .font(M.Fonts.caption)
                .foregroundStyle(M.ink)
                .lineLimit(1)
            Spacer(minLength: 6)
            StatusPill(
                label: profile.overrideCount == 0
                    ? L10n.t("mxmouse.profile.follow_global", lang: lang)
                    : L10n.tf("mxmouse.profile.override_count", lang: lang, profile.overrideCount),
                tone: profile.overrideCount == 0 ? .neutral : .accent
            )
            if profile.overrideCount > 0 {
                Action("arrow.uturn.backward", L10n.t("mxmouse.profile.reset_to_global", lang: lang), kind: .soft) {
                    resetActiveProfileToGlobal()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(M.accent.opacity(0.08), in: M.shape(12))
    }

    private var selectedHotspotInspector: some View {
        FlagshipSectionCard(
            title: "\(selectedHotspot.title(lang: lang)) · " + (activeProfile?.appName ?? L10n.t("mxmouse.hotspot.global_customization", lang: lang)),
            icon: "wand.and.stars",
            tint: M.accent
        ) {
            switch selectedHotspot {
            case .middleWheel:
                VStack(spacing: 10) {
                    if activeProfile != nil {
                        optionalActionPickerRow(
                            icon: "computermouse",
                            title: L10n.t("mxmouse.inspector.middle_wheel_click", lang: lang),
                            globalAction: settings.middleAction,
                            selection: bindingForOptionalMiddleAction
                        )
                        HStack(spacing: 10) {
                            optionalActionPickerRow(
                                icon: "arrow.left.circle",
                                title: L10n.t("mxmouse.inspector.tilt_left", lang: lang),
                                globalAction: settings.tiltLeftAction,
                                selection: bindingForOptionalTiltLeftAction
                            )
                            optionalActionPickerRow(
                                icon: "arrow.right.circle",
                                title: L10n.t("mxmouse.inspector.tilt_right", lang: lang),
                                globalAction: settings.tiltRightAction,
                                selection: bindingForOptionalTiltRightAction
                            )
                        }
                    } else {
                        actionPickerRow(
                            icon: "computermouse",
                            title: L10n.t("mxmouse.inspector.middle_wheel_click", lang: lang),
                            selection: bindingForGlobalMiddleAction
                        )
                        HStack(spacing: 10) {
                            actionPickerRow(
                                icon: "arrow.left.circle",
                                title: L10n.t("mxmouse.inspector.tilt_left", lang: lang),
                                selection: Binding(
                                    get: { settings.tiltLeftAction },
                                    set: { v in commitSettings { $0.tiltLeftAction = v } }
                                )
                            )
                            actionPickerRow(
                                icon: "arrow.right.circle",
                                title: L10n.t("mxmouse.inspector.tilt_right", lang: lang),
                                selection: Binding(
                                    get: { settings.tiltRightAction },
                                    set: { v in commitSettings { $0.tiltRightAction = v } }
                                )
                            )
                        }
                    }
                }

            case .modeShift:
                VStack(alignment: .leading, spacing: 10) {
                    actionPickerRow(
                        icon: "switch.2",
                        title: L10n.t("mxmouse.inspector.top_button_action", lang: lang),
                        selection: Binding(
                            get: { settings.modeShiftAction },
                            set: { v in commitSettings { $0.modeShiftAction = v } }
                        )
                    )
                    HStack(spacing: 8) {
                        ForEach(MXWheelPhysicalMode.allCases) { mode in
                            let selected = settings.wheelPhysicalMode == mode
                            Button {
                                commitSettings { $0.wheelPhysicalMode = mode }
                            } label: {
                                HStack(spacing: 6) {
                                    Glyph(mode == .ratchet ? "lines.measurement.horizontal" : "wind", 12)
                                    Text(mode.localizedTitle(lang: lang))
                                        .font(M.Fonts.label)
                                        .fontWeight(.semibold)
                                }
                                .foregroundStyle(selected ? .white : M.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 34)
                                .background(selected ? M.primaryFill : M.over, in: M.shape(10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

            case .thumbWheel:
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Glyph("arrow.left.and.right.circle", 14).foregroundStyle(M.accent)
                        Text(L10n.t("mxmouse.inspector.thumb_wheel_action", lang: lang))
                            .font(M.Fonts.label)
                            .foregroundStyle(M.ink)
                        Spacer()
                        if activeProfile != nil {
                            Picker("", selection: bindingForOptionalThumbRole) {
                                Text(L10n.tf("mxmouse.profile.follow_global_fmt", lang: lang, settings.thumbWheelRole.localizedTitle(lang: lang)))
                                    .tag(MXThumbWheelRole?.none)
                                Divider()
                                ForEach(MXThumbWheelRole.allCases) { role in
                                    Text(role.localizedTitle(lang: lang)).tag(Optional(role))
                                }
                            }
                            .labelsHidden()
                            .frame(width: 230)
                        } else {
                            Picker("", selection: bindingForGlobalThumbRole) {
                                ForEach(MXThumbWheelRole.allCases) { role in
                                    Text(role.localizedTitle(lang: lang)).tag(role)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 210)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(M.over, in: M.shape(11))

                    sliderRow(
                        title: L10n.t("mxmouse.inspector.thumb_wheel_speed", lang: lang),
                        valueLabel: "\(Int((settings.thumbWheelSpeed * 100).rounded()))%",
                        value: Binding(
                            get: { settings.thumbWheelSpeed },
                            set: { v in commitSettings(syncHW: false) { $0.thumbWheelSpeed = v } }
                        ),
                        range: 0.05...1.00,
                        step: 0.05
                    )
                }

            case .forwardButton:
                if activeProfile != nil {
                    optionalActionPickerRow(
                        icon: "arrow.forward.circle",
                        title: L10n.t("mxmouse.inspector.forward_button", lang: lang),
                        globalAction: settings.forwardAction,
                        selection: bindingForOptionalForwardAction
                    )
                } else {
                    actionPickerRow(
                        icon: "arrow.forward.circle",
                        title: L10n.t("mxmouse.inspector.forward_button", lang: lang),
                        selection: bindingForGlobalForwardAction
                    )
                }

            case .backButton:
                if activeProfile != nil {
                    optionalActionPickerRow(
                        icon: "arrow.backward.circle",
                        title: L10n.t("mxmouse.inspector.back_button", lang: lang),
                        globalAction: settings.backAction,
                        selection: bindingForOptionalBackAction
                    )
                } else {
                    actionPickerRow(
                        icon: "arrow.backward.circle",
                        title: L10n.t("mxmouse.inspector.back_button", lang: lang),
                        selection: bindingForGlobalBackAction
                    )
                }

            case .thumbGesture:
                VStack(alignment: .leading, spacing: 10) {
                    FlagshipToggleRow(
                        icon: "hand.point.up.left.fill",
                        title: L10n.t("mxmouse.inspector.enable_thumb_gesture", lang: lang),
                        subtitle: L10n.t("mxmouse.inspector.enable_thumb_gesture_sub", lang: lang),
                        isOn: Binding(
                            get: { settings.divertThumbGesture },
                            set: { v in commitSettings { $0.divertThumbGesture = v } }
                        )
                    )
                    if let profile = activeProfile {
                        FlagshipToggleRow(
                            icon: "app.badge.checkmark",
                            title: L10n.t("mxmouse.inspector.gesture_override_toggle", lang: lang),
                            subtitle: L10n.t("mxmouse.inspector.gesture_override_sub", lang: lang),
                            isOn: Binding(
                                get: { profile.thumbGestures != nil },
                                set: { enabled in
                                    commitSettings(syncHW: false) { s in
                                        guard let idx = activeProfileIndex, s.appProfiles.indices.contains(idx) else { return }
                                        s.appProfiles[idx].thumbGestures = enabled ? s.thumbGestures : nil
                                    }
                                }
                            )
                        )
                        if profile.thumbGestures != nil {
                            MXThumbGestureCompassView(
                                gestures: Binding(
                                    get: { activeProfile?.thumbGestures ?? settings.thumbGestures },
                                    set: { g in
                                        commitSettings(syncHW: false) { s in
                                            guard let idx = activeProfileIndex, s.appProfiles.indices.contains(idx) else { return }
                                            s.appProfiles[idx].thumbGestures = g
                                        }
                                    }
                                ),
                                lang: lang
                            ) {
                                commitSettings(syncHW: false) { _ in }
                            }
                        }
                    } else {
                        MXThumbGestureCompassView(
                            gestures: Binding(
                                get: { settings.thumbGestures },
                                set: { g in commitSettings(syncHW: false) { $0.thumbGestures = g } }
                            ),
                            lang: lang
                        ) {
                            commitSettings(syncHW: false) { _ in }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 2. Point & Scroll (Exact Logi Options+ 1:1 Calibration)

    private var pointerAndScrollSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let profile = activeProfile {
                appScrollOverrideCard(profile: profile)
            }

            // 포인터 속도 & 하드웨어 DPI
            FlagshipSectionCard(
                title: L10n.t("mxmouse.pointer.card_title", lang: lang),
                icon: "scope",
                tint: M.accent
            ) {
                VStack(alignment: .leading, spacing: 11) {
                    let logiPct = HIDPP20Codec.dpiToLogiPointerPercent(
                        dpi: settings.hardwareDPI,
                        minDPI: 200,
                        defaultDPI: 1000,
                        maxDPI: maxDPI
                    )
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: "\(settings.hardwareDPI)")
                            .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(M.ink)
                        Text("DPI")
                            .font(M.Fonts.title)
                            .foregroundStyle(M.accent)
                        StatusPill(label: "Logi \(logiPct)%", tone: .neutral)
                        Spacer()
                        Text(L10n.tf("mxmouse.pointer.macos_scaling", lang: lang, String(format: "%.2f", settings.macOSPointerScaling)))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                    }

                    Slider(
                        value: Binding(
                            get: { Double(settings.hardwareDPI) },
                            set: { v in
                                let stepped = max(200, min(maxDPI, Int((v / 50.0).rounded()) * 50))
                                commitSettings { $0.hardwareDPI = stepped }
                            }
                        ),
                        in: 200...Double(maxDPI),
                        step: 50
                    )
                    .tint(M.accent)

                    HStack(spacing: 6) {
                        ForEach([1000, 1200, 1500, 1600, 2000, 2400], id: \.self) { preset in
                            let selected = settings.hardwareDPI == preset
                            Button {
                                commitSettings { $0.hardwareDPI = preset }
                            } label: {
                                Text(verbatim: "\(preset)")
                                    .font(M.Fonts.mono(11))
                                    .fontWeight(.semibold)
                                    .foregroundStyle(selected ? .white : M.ink)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 28)
                                    .background(selected ? M.primaryFill : M.over, in: M.shape(8))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 6) {
                        ForEach(MXPointerCurveMode.allCases) { mode in
                            let selected = settings.pointerCurveMode == mode
                            Button {
                                commitSettings(syncHW: false, applySystemPointer: true) { $0.pointerCurveMode = mode }
                            } label: {
                                Text(mode.localizedTitle(lang: lang))
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                    .foregroundStyle(selected ? .white : M.ink)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 30)
                                    .background(selected ? M.primaryFill : M.over, in: M.shape(9))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    sliderRow(
                        title: L10n.t("mxmouse.pointer.macos_tracking_speed", lang: lang),
                        valueLabel: String(format: "%.2f", settings.macOSPointerScaling),
                        value: Binding(
                            get: { settings.macOSPointerScaling },
                            set: { v in commitSettings(syncHW: false, applySystemPointer: true) { $0.macOSPointerScaling = v } }
                        ),
                        range: 0.125...3.0,
                        step: 0.125
                    )

                    MXPointerCurveGraphView(
                        mode: settings.pointerCurveMode,
                        baseGain: settings.pointerSpeedGain,
                        customSlope: settings.customAccelSlope,
                        customThreshold: settings.customAccelThreshold,
                        lang: lang
                    )
                }
            }

            // 스크롤 휠 · SmartShift · 부드러운 스크롤
            FlagshipSectionCard(
                title: L10n.t("mxmouse.scroll.card_title", lang: lang),
                icon: "scroll.fill",
                tint: FlagshipPalette.cyan
            ) {
                VStack(alignment: .leading, spacing: 11) {
                    HStack(spacing: 8) {
                        ForEach(MXScrollEngineMode.allCases) { mode in
                            let selected = settings.scrollEngineMode == mode
                            Button {
                                commitSettings(syncHW: false) { $0.scrollEngineMode = mode }
                            } label: {
                                Text(mode.localizedTitle(lang: lang))
                                    .font(M.Fonts.label)
                                    .fontWeight(.semibold)
                                    .lineLimit(1)
                                    .foregroundStyle(selected ? .white : M.ink)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 32)
                                    .background(selected ? M.primaryFill : M.over, in: M.shape(10))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    let gainPreview = MXMagSpeedScrollState.logiScrollPercentToGain(settings.scrollSpeedMultiplier)
                    sliderRow(
                        title: L10n.t("mxmouse.scroll.speed_title", lang: lang),
                        valueLabel: "\(Int((settings.scrollSpeedMultiplier * 100).rounded()))% (\(String(format: "%.1fx", gainPreview)))",
                        value: Binding(
                            get: { settings.scrollSpeedMultiplier },
                            set: { v in commitSettings(syncHW: false) { $0.scrollSpeedMultiplier = v } }
                        ),
                        range: 0.05...1.00,
                        step: 0.05
                    )

                    sliderRow(
                        title: L10n.t("mxmouse.scroll.low_speed_boost", lang: lang),
                        valueLabel: settings.lowSpeedScrollBoost <= 1.02
                            ? L10n.t("mxmouse.scroll.default_1x", lang: lang)
                            : String(format: "%.1fx", settings.lowSpeedScrollBoost),
                        value: Binding(
                            get: { settings.lowSpeedScrollBoost },
                            set: { v in commitSettings(syncHW: false) { $0.lowSpeedScrollBoost = v } }
                        ),
                        range: 1.0...10.0,
                        step: 0.5
                    )

                    HStack(spacing: 10) {
                        FlagshipToggleRow(
                            icon: "bolt.circle.fill",
                            tint: FlagshipPalette.amber,
                            title: L10n.t("mxmouse.scroll.smartshift_title", lang: lang),
                            subtitle: L10n.tf("mxmouse.scroll.smartshift_sub", lang: lang, settings.smartShiftSensitivity),
                            isOn: Binding(
                                get: { settings.smartShiftEnabled },
                                set: { v in
                                    commitSettings(syncHW: false) { s in
                                        s.smartShiftEnabled = v
                                        if v { s.wheelPhysicalMode = .ratchet }
                                    }
                                    let updated = MXPointerScrollEngine.shared.currentSettings()
                                    LogitechHIDPPBroker.shared.setSmartShiftAsync(
                                        wheelMode: updated.wheelPhysicalMode,
                                        enabled: updated.smartShiftEnabled,
                                        sensitivity: updated.smartShiftSensitivity,
                                        torque: updated.smartShiftTorque
                                    )
                                }
                            )
                        )
                        FlagshipToggleRow(
                            icon: "arrow.up.arrow.down",
                            title: L10n.t("mxmouse.scroll.invert_title", lang: lang),
                            subtitle: settings.invertVerticalWheel
                                ? L10n.t("mxmouse.scroll.inverted", lang: lang)
                                : L10n.t("mxmouse.scroll.standard", lang: lang),
                            isOn: Binding(
                                get: { settings.invertVerticalWheel },
                                set: { v in commitSettings(syncHW: false) { $0.invertVerticalWheel = v } }
                            )
                        )
                    }

                    if settings.smartShiftEnabled {
                        sliderRow(
                            title: L10n.t("mxmouse.scroll.smartshift_sensitivity", lang: lang),
                            valueLabel: "\(settings.smartShiftSensitivity)%",
                            value: Binding(
                                get: { Double(settings.smartShiftSensitivity) },
                                set: { v in
                                    let sens = Int(v.rounded())
                                    commitSettings(syncHW: false) { s in
                                        s.smartShiftEnabled = true
                                        s.wheelPhysicalMode = .ratchet
                                        s.smartShiftSensitivity = sens
                                    }
                                    let updated = MXPointerScrollEngine.shared.currentSettings()
                                    LogitechHIDPPBroker.shared.setSmartShiftAsync(
                                        wheelMode: .ratchet,
                                        enabled: true,
                                        sensitivity: sens,
                                        torque: updated.smartShiftTorque
                                    )
                                }
                            ),
                            range: 10...100,
                            step: 1
                        )
                    }

                    MXScrollFeelTestPad(
                        lang: lang,
                        wheelMode: activeProfile?.scrollMode ?? settings.scrollEngineMode,
                        speedMultiplier: activeProfile?.scrollSpeedMultiplier ?? settings.scrollSpeedMultiplier
                    )
                }
            }

            MXMouseCursorSnapCardView(lang: lang)
        }
    }

    private func appScrollOverrideCard(profile: MXAppProfile) -> some View {
        FlagshipSectionCard(
            title: L10n.tf("mxmouse.scroll.app_override_title", lang: lang, profile.appName),
            icon: "app.badge.checkmark",
            tint: FlagshipPalette.indigo
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Button {
                        commitSettings(syncHW: false) { s in
                            guard let idx = activeProfileIndex, s.appProfiles.indices.contains(idx) else { return }
                            s.appProfiles[idx].scrollMode = nil
                        }
                    } label: {
                        Text(L10n.t("mxmouse.profile.follow_global", lang: lang))
                            .font(M.Fonts.caption)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                            .foregroundStyle(profile.scrollMode == nil ? .white : M.ink)
                            .frame(maxWidth: .infinity)
                            .frame(height: 30)
                            .background(profile.scrollMode == nil ? M.primaryFill : M.over, in: M.shape(9))
                    }
                    .buttonStyle(.plain)

                    ForEach(MXScrollEngineMode.allCases) { mode in
                        let selected = profile.scrollMode == mode
                        Button {
                            commitSettings(syncHW: false) { s in
                                guard let idx = activeProfileIndex, s.appProfiles.indices.contains(idx) else { return }
                                s.appProfiles[idx].scrollMode = mode
                            }
                        } label: {
                            Text(mode.localizedTitle(lang: lang))
                                .font(M.Fonts.caption)
                                .fontWeight(.semibold)
                                .lineLimit(1)
                                .foregroundStyle(selected ? .white : M.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .background(selected ? M.primaryFill : M.over, in: M.shape(9))
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 10) {
                    FlagshipToggleRow(
                        icon: "speedometer",
                        title: L10n.t("mxmouse.scroll.app_speed_title", lang: lang),
                        subtitle: profile.scrollSpeedMultiplier.map { "\(Int(($0 * 100).rounded()))%" }
                            ?? L10n.tf("mxmouse.profile.follow_global_fmt", lang: lang, "\(Int((settings.scrollSpeedMultiplier * 100).rounded()))%"),
                        isOn: Binding(
                            get: { profile.scrollSpeedMultiplier != nil },
                            set: { enabled in
                                commitSettings(syncHW: false) { s in
                                    guard let idx = activeProfileIndex, s.appProfiles.indices.contains(idx) else { return }
                                    s.appProfiles[idx].scrollSpeedMultiplier = enabled ? s.scrollSpeedMultiplier : nil
                                }
                            }
                        )
                    )
                }

                if let appSpeed = profile.scrollSpeedMultiplier {
                    sliderRow(
                        title: L10n.t("mxmouse.scroll.app_speed_title", lang: lang),
                        valueLabel: "\(Int((appSpeed * 100).rounded()))%",
                        value: Binding(
                            get: { activeProfile?.scrollSpeedMultiplier ?? settings.scrollSpeedMultiplier },
                            set: { v in
                                commitSettings(syncHW: false) { s in
                                    guard let idx = activeProfileIndex, s.appProfiles.indices.contains(idx) else { return }
                                    s.appProfiles[idx].scrollSpeedMultiplier = v
                                }
                            }
                        ),
                        range: 0.05...1.00,
                        step: 0.05
                    )
                }
            }
        }
    }

    // MARK: - 3. Easy-Switch & Per-App Profiles

    private var easySwitchAndAppsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: L10n.t("mxmouse.easyswitch.title", lang: lang),
                icon: "desktopcomputer",
                tint: FlagshipPalette.cyan
            ) {
                HStack(spacing: 10) {
                    ForEach([1, 2, 3], id: \.self) { slot in
                        Action("desktopcomputer", L10n.tf("mxmouse.easyswitch.host_button", lang: lang, slot), kind: .soft, expand: true) {
                            let ok = LogitechHIDPPBroker.shared.switchEasySwitchHost(slot: slot)
                            appState.showToast(ok
                                ? L10n.tf("mxmouse.easyswitch.switched_toast", lang: lang, slot)
                                : L10n.t("mxmouse.easyswitch.connect_first_toast", lang: lang))
                        }
                    }
                }
            }

            FlagshipSectionCard(
                title: L10n.t("mxmouse.apps.title", lang: lang),
                icon: "app.badge.checkmark",
                tint: FlagshipPalette.indigo
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Picker("", selection: $selectedNewAppBundle) {
                            Text(L10n.t("mxmouse.apps.select_running", lang: lang)).tag("")
                            ForEach(runningApps, id: \.bundleID) { app in
                                Text(app.name).tag(app.bundleID)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity)

                        Action("plus", L10n.t("mxmouse.apps.add", lang: lang), kind: .primary) {
                            guard !selectedNewAppBundle.isEmpty,
                                  let app = runningApps.first(where: { $0.bundleID == selectedNewAppBundle }),
                                  !settings.appProfiles.contains(where: { MXAppProfile.normalizeBundleID($0.bundleID) == MXAppProfile.normalizeBundleID(app.bundleID) }) else { return }
                            commitSettings(syncHW: false) { s in
                                s.appProfiles.insert(MXAppProfile(bundleID: app.bundleID, appName: app.name), at: 0)
                            }
                            activeAppBundle = app.bundleID
                            selectedNewAppBundle = ""
                        }
                    }

                    ForEach(Array(settings.appProfiles.enumerated()), id: \.element.id) { idx, prof in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(prof.appName).font(M.Fonts.title).foregroundStyle(M.ink)
                                Text(profileSummarySubtitle(prof))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Action("slider.horizontal.3", L10n.t("mxmouse.apps.edit", lang: lang), kind: .soft) {
                                activeAppBundle = prof.bundleID
                                section = .buttons
                            }
                            Button {
                                commitSettings(syncHW: false) { s in
                                    guard s.appProfiles.indices.contains(idx) else { return }
                                    s.appProfiles[idx].enabled.toggle()
                                }
                            } label: {
                                ModivSwitch(isOn: prof.enabled)
                            }
                            .buttonStyle(.plain)
                            Tool("trash", L10n.t("mxmouse.apps.remove", lang: lang), side: 26) {
                                let bid = prof.bundleID
                                if activeAppBundle == bid { activeAppBundle = "__GLOBAL__" }
                                commitSettings(syncHW: false) { s in
                                    s.appProfiles.removeAll { $0.bundleID == bid }
                                }
                            }
                        }
                        .padding(11)
                        .background(M.over, in: M.shape(12))
                    }
                }
            }
        }
    }

    private func profileSummarySubtitle(_ prof: MXAppProfile) -> String {
        if prof.overrideCount == 0 {
            return L10n.t("mxmouse.profile.follows_all_global", lang: lang)
        }
        var parts: [String] = [L10n.tf("mxmouse.profile.override_count", lang: lang, prof.overrideCount)]
        if let role = prof.thumbWheelRole {
            parts.append(role.localizedTitle(lang: lang))
        }
        if let mode = prof.scrollMode {
            parts.append(mode.localizedTitle(lang: lang))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - 4. Settings, Logi 1:1 Sync, JSON Backup & Live RAM Comparison

    private var settingsAndMigrationSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                FlagshipKPITile(
                    icon: "memorychip",
                    tint: logiConflict.isLogiOptionsRunning ? M.danger : M.ok,
                    title: L10n.t("mxmouse.kpi.logi_ram", lang: lang),
                    value: logiConflict.isLogiOptionsRunning ? String(format: "%.0f MB", logiConflict.totalMemoryMB) : "0 MB",
                    subtitle: logiConflict.isLogiOptionsRunning
                        ? L10n.tf("mxmouse.kpi.daemons_count", lang: lang, logiConflict.processes.count)
                        : L10n.t("mxmouse.kpi.clean", lang: lang)
                )
                FlagshipKPITile(
                    icon: "bolt.shield.fill",
                    tint: M.accent,
                    title: L10n.t("mxmouse.kpi.modiv_footprint", lang: lang),
                    value: String(format: "%.0f KB", Double(MXPointerScrollEngine.shared.estimatedMemoryBytes()) / 1024.0),
                    subtitle: L10n.t("mxmouse.kpi.zero_daemons", lang: lang)
                )
            }

            // 프로필 JSON 백업 · 복원 (버전 검증 + 변경 미리보기 + 마우스 내장 메모리 미기록)
            FlagshipSectionCard(
                title: L10n.t("mxmouse.backup.title", lang: lang),
                icon: "externaldrive.badge.timemachine",
                tint: FlagshipPalette.indigo
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.t("mxmouse.backup.desc", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)

                    HStack(spacing: 8) {
                        Action("square.and.arrow.up", L10n.t("mxmouse.backup.export_json", lang: lang), kind: .soft) {
                            exportBackupJSON()
                        }
                        Action("square.and.arrow.down", L10n.t("mxmouse.backup.import_json", lang: lang), kind: .primary) {
                            importBackupJSON()
                        }
                    }

                    if let backupErrorMessage {
                        HStack(spacing: 8) {
                            Glyph("exclamationmark.triangle.fill", 13).foregroundStyle(M.danger)
                            Text(backupErrorMessage)
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.danger)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(M.danger.opacity(0.10), in: M.shape(10))
                    }

                    if let preview = pendingBackupPreview {
                        backupPreviewCard(preview: preview)
                    }
                }
            }

            FlagshipSectionCard(
                title: L10n.t("mxmouse.logi.clone_title", lang: lang),
                icon: "arrow.triangle.2.circlepath.circle.fill",
                tint: M.accent
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.t("mxmouse.logi.clone_desc", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)

                    HStack(spacing: 8) {
                        Primary(title: L10n.t("mxmouse.logi.import_now", lang: lang), icon: "arrow.down.doc.fill") {
                            cloneFromLogiOptionsPlus()
                        }
                        Action("bolt.horizontal.fill", L10n.t("mxmouse.logi.write_hardware", lang: lang), kind: .soft) {
                            syncHardwareNow()
                        }
                    }

                    if !liveMonitor.lastSyncSummary.isEmpty {
                        StatusPill(label: liveMonitor.lastSyncSummary, icon: "checkmark.circle.fill", tone: .ok)
                    }
                }
            }

            FlagshipSectionCard(
                title: L10n.t("mxmouse.hid.diag_title", lang: lang),
                icon: "terminal.fill",
                tint: M.sub
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    if let hidError {
                        Text(hidError.text(lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.warn)
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(M.warn.opacity(0.10), in: M.shape(9))
                    }
                    let fMap = LogitechHIDPPBroker.shared.resolvedFeatureMap()
                    FlagshipMetricRow(
                        label: L10n.t("mxmouse.hid.probed_features", lang: lang),
                        value: fMap.isEmpty
                            ? L10n.t("mxmouse.hid.sync_to_probe", lang: lang)
                            : fMap.keys.map { $0.displayName }.sorted().joined(separator: " · "),
                        monospaced: false
                    )
                    ForEach(diagnostics.suffix(6).reversed()) { entry in
                        HStack(spacing: 8) {
                            Text(entry.direction)
                                .font(M.Fonts.mono(10))
                                .fontWeight(.bold)
                                .foregroundStyle(entry.direction == "ERR" ? M.danger : M.accent)
                                .frame(width: 38, alignment: .leading)
                            Text(entry.summary.text(lang: lang)).font(M.Fonts.caption).foregroundStyle(M.ink).lineLimit(1)
                            Spacer()
                            Text(entry.hex).font(M.Fonts.mono(10)).foregroundStyle(M.sub).lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(M.over.opacity(0.55), in: M.shape(7))
                    }
                }
            }
        }
    }

    private func backupPreviewCard(preview: MXProfileBackupPreview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Glyph("doc.text.magnifyingglass", 13).foregroundStyle(M.accent)
                Text(L10n.t("mxmouse.backup.preview_title", lang: lang))
                    .font(M.Fonts.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                Spacer()
                Text(L10n.tf("mxmouse.backup.preview_schema", lang: lang, preview.archive.schemaVersion, preview.archive.exportedAtISO8601))
                    .font(M.Fonts.mono(10))
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
            }

            if !preview.hasChanges {
                Text(L10n.t("mxmouse.backup.preview_no_changes", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
            } else {
                if !preview.globalChanges.isEmpty {
                    let labels = preview.globalChanges.map { $0.localizedTitle(lang: lang) }.joined(separator: ", ")
                    Text(L10n.tf("mxmouse.backup.preview_global_changes", lang: lang, labels))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(
                    L10n.tf(
                        "mxmouse.backup.preview_profiles_summary",
                        lang: lang,
                        preview.addedProfiles.count,
                        preview.updatedProfiles.count,
                        preview.removedProfiles.count,
                        preview.unchangedProfileCount
                    )
                )
                .font(M.Fonts.caption)
                .foregroundStyle(M.ink)
            }

            Text(L10n.t("mxmouse.backup.preview_no_hardware_note", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.accent)

            HStack(spacing: 8) {
                Primary(title: L10n.t("mxmouse.backup.apply", lang: lang), icon: "checkmark.circle.fill") {
                    applyPendingBackup(preview)
                }
                Action("xmark", L10n.t("mxmouse.backup.cancel", lang: lang), kind: .soft) {
                    pendingBackupPreview = nil
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(M.over, in: M.shape(11))
    }

    // MARK: - Profile-Aware Bindings & Actions

    private var bindingForGlobalMiddleAction: Binding<MXButtonAction> {
        Binding(
            get: { settings.middleAction },
            set: { val in commitSettings(syncHW: false) { $0.middleAction = val } }
        )
    }

    private var bindingForGlobalBackAction: Binding<MXButtonAction> {
        Binding(
            get: { settings.backAction },
            set: { val in commitSettings(syncHW: false) { $0.backAction = val } }
        )
    }

    private var bindingForGlobalForwardAction: Binding<MXButtonAction> {
        Binding(
            get: { settings.forwardAction },
            set: { val in commitSettings(syncHW: false) { $0.forwardAction = val } }
        )
    }

    private var bindingForGlobalThumbRole: Binding<MXThumbWheelRole> {
        Binding(
            get: { settings.thumbWheelRole },
            set: { val in commitSettings { $0.thumbWheelRole = val } }
        )
    }

    private var bindingForOptionalMiddleAction: Binding<MXButtonAction?> {
        Binding(
            get: { activeProfile?.middleAction },
            set: { val in
                commitSettings(syncHW: false) { s in
                    guard let idx = activeProfileIndex, s.appProfiles.indices.contains(idx) else { return }
                    s.appProfiles[idx].middleAction = val
                }
            }
        )
    }

    private var bindingForOptionalTiltLeftAction: Binding<MXButtonAction?> {
        Binding(
            get: { activeProfile?.tiltLeftAction },
            set: { val in
                commitSettings(syncHW: false) { s in
                    guard let idx = activeProfileIndex, s.appProfiles.indices.contains(idx) else { return }
                    s.appProfiles[idx].tiltLeftAction = val
                }
            }
        )
    }

    private var bindingForOptionalTiltRightAction: Binding<MXButtonAction?> {
        Binding(
            get: { activeProfile?.tiltRightAction },
            set: { val in
                commitSettings(syncHW: false) { s in
                    guard let idx = activeProfileIndex, s.appProfiles.indices.contains(idx) else { return }
                    s.appProfiles[idx].tiltRightAction = val
                }
            }
        )
    }

    private var bindingForOptionalBackAction: Binding<MXButtonAction?> {
        Binding(
            get: { activeProfile?.backAction },
            set: { val in
                commitSettings(syncHW: false) { s in
                    guard let idx = activeProfileIndex, s.appProfiles.indices.contains(idx) else { return }
                    s.appProfiles[idx].backAction = val
                }
            }
        )
    }

    private var bindingForOptionalForwardAction: Binding<MXButtonAction?> {
        Binding(
            get: { activeProfile?.forwardAction },
            set: { val in
                commitSettings(syncHW: false) { s in
                    guard let idx = activeProfileIndex, s.appProfiles.indices.contains(idx) else { return }
                    s.appProfiles[idx].forwardAction = val
                }
            }
        )
    }

    private var bindingForOptionalThumbRole: Binding<MXThumbWheelRole?> {
        Binding(
            get: { activeProfile?.thumbWheelRole },
            set: { val in
                commitSettings { s in
                    guard let idx = activeProfileIndex, s.appProfiles.indices.contains(idx) else { return }
                    s.appProfiles[idx].thumbWheelRole = val
                }
            }
        )
    }

    private func resetActiveProfileToGlobal() {
        commitSettings(syncHW: false) { s in
            guard let idx = activeProfileIndex, s.appProfiles.indices.contains(idx) else { return }
            s.appProfiles[idx].scrollMode = nil
            s.appProfiles[idx].scrollSpeedMultiplier = nil
            s.appProfiles[idx].thumbWheelRole = nil
            s.appProfiles[idx].backAction = nil
            s.appProfiles[idx].forwardAction = nil
            s.appProfiles[idx].middleAction = nil
            s.appProfiles[idx].tiltLeftAction = nil
            s.appProfiles[idx].tiltRightAction = nil
            s.appProfiles[idx].thumbGestures = nil
        }
    }

    private func sliderRow(
        title: String,
        valueLabel: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(M.Fonts.label).foregroundStyle(M.ink)
                Spacer()
                Text(valueLabel).font(M.Fonts.metric).foregroundStyle(M.accent)
            }
            Slider(value: value, in: range, step: step).tint(M.accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(M.over, in: M.shape(11))
    }

    private func actionPickerRow(
        icon: String,
        title: String,
        selection: Binding<MXButtonAction>
    ) -> some View {
        HStack(spacing: 8) {
            Glyph(icon, 13.5).foregroundStyle(M.accent)
            Text(title).font(M.Fonts.label).foregroundStyle(M.ink).lineLimit(1)
            Spacer(minLength: 4)
            Picker("", selection: selection) {
                ForEach(MXButtonAction.allCases) { act in
                    Text(act.localizedTitle(lang: lang)).tag(act)
                }
            }
            .labelsHidden()
            .frame(width: 175)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(M.over, in: M.shape(10))
    }

    private func optionalActionPickerRow(
        icon: String,
        title: String,
        globalAction: MXButtonAction,
        selection: Binding<MXButtonAction?>
    ) -> some View {
        HStack(spacing: 8) {
            Glyph(icon, 13.5).foregroundStyle(M.accent)
            Text(title).font(M.Fonts.label).foregroundStyle(M.ink).lineLimit(1)
            Spacer(minLength: 4)
            Picker("", selection: selection) {
                Text(L10n.tf("mxmouse.profile.follow_global_fmt", lang: lang, globalAction.localizedTitle(lang: lang)))
                    .tag(MXButtonAction?.none)
                Divider()
                ForEach(MXButtonAction.allCases) { act in
                    Text(act.localizedTitle(lang: lang)).tag(Optional(act))
                }
            }
            .labelsHidden()
            .frame(width: 210)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(M.over, in: M.shape(10))
    }

    private func exportBackupJSON() {
        backupErrorMessage = nil
        do {
            let data = try MXProfileBackupCodec.encodeBackup(settings: settings)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = "modiv-mxmouse-profiles.json"
            if panel.runModal() == .OK, let url = panel.url {
                try data.write(to: url, options: .atomic)
                appState.showToast(L10n.t("mxmouse.backup.exported_toast", lang: lang))
            }
        } catch {
            backupErrorMessage = L10n.t("mxmouse.backup.export_failed", lang: lang)
        }
    }

    private func importBackupJSON() {
        backupErrorMessage = nil
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url) else {
            backupErrorMessage = L10n.t("mxmouse.backup.read_failed", lang: lang)
            pendingBackupPreview = nil
            return
        }
        switch MXProfileBackupCodec.decodeAndPreview(data: data, against: settings) {
        case let .success(preview):
            pendingBackupPreview = preview
            backupErrorMessage = nil
        case let .failure(err):
            pendingBackupPreview = nil
            backupErrorMessage = err.localizedMessage(lang: lang)
        }
    }

    private func applyPendingBackup(_ preview: MXProfileBackupPreview) {
        MXPointerScrollEngine.shared.applyValidatedBackup(preview)
        pendingBackupPreview = nil
        backupErrorMessage = nil
        if activeAppBundle != "__GLOBAL__",
           !MXPointerScrollEngine.shared.currentSettings().appProfiles.contains(where: { $0.bundleID == activeAppBundle }) {
            activeAppBundle = "__GLOBAL__"
        }
        liveMonitor.refreshFromEngine()
        appState.showToast(L10n.t("mxmouse.backup.applied_toast", lang: lang))
    }

    private func commitSettings(syncHW: Bool = true, applySystemPointer: Bool = false, _ mutate: (inout MXMouseSettings) -> Void) {
        MXPointerScrollEngine.shared.updateSettings(mutate, syncHardware: syncHW, applySystemPointer: applySystemPointer)
        liveMonitor.refreshFromEngine()
        diagnostics = LogitechHIDPPBroker.shared.recentDiagnostics()
        hidError = LogitechHIDPPBroker.shared.lastErrorMessage
    }

    private func cloneFromLogiOptionsPlus() {
        if let snap = MXPointerScrollEngine.shared.importExactFromLogiOptionsPlus(forceRestoreHardwareDPI: true) {
            liveMonitor.refreshFromEngine()
            let logiPct = HIDPP20Codec.dpiToLogiPointerPercent(
                dpi: liveMonitor.settings.hardwareDPI,
                minDPI: 200,
                defaultDPI: 1000,
                maxDPI: maxDPI
            )
            let summary = L10n.tf(
                "mxmouse.logi.clone_summary",
                lang: lang,
                liveMonitor.settings.hardwareDPI,
                logiPct,
                Int((snap.scrollSpeedNormalized * 100).rounded()),
                Int((snap.thumbWheelSpeedNormalized * 100).rounded()),
                snap.wheelPhysicalMode.localizedTitle(lang: lang)
            )
            liveMonitor.lastSyncSummary = summary
            appState.showToast(summary)
        } else {
            appState.showToast(L10n.t("mxmouse.logi.db_not_found", lang: lang))
        }
        refreshAll()
    }

    private func syncHardwareNow() {
        let ok = MXPointerScrollEngine.shared.syncToHardware(settings)
        refreshAll()
        appState.showToast(ok
            ? L10n.tf("mxmouse.hid.sync_done", lang: lang, settings.hardwareDPI)
            : L10n.t("mxmouse.hid.sync_failed", lang: lang))
    }

    private func refreshAll() {
        MXPointerScrollEngine.shared.refreshCoexistenceState()
        devices = LogitechHIDPPBroker.shared.discoverLogitechDevices()
        logiConflict = LogitechHIDPPBroker.shared.detectLogiOptionsProcesses()
        hidConnected = LogitechHIDPPBroker.shared.isChannelOpen
        battery = LogitechHIDPPBroker.shared.batterySnapshot
        hidError = LogitechHIDPPBroker.shared.lastErrorMessage
        diagnostics = LogitechHIDPPBroker.shared.recentDiagnostics()
        inputTrusted = PermissionCenter.shared.isGranted(.inputMonitoring)
        axTrusted = PermissionCenter.shared.isGranted(.accessibility)
        liveMonitor.refreshFromEngine()
    }
}

// MARK: - Menu Bar Popover Compact View (376px)

struct MXMousePopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState

    @ObservedObject private var liveMonitor = MXMouseLiveMonitor.shared
    @State private var battery: MXBatterySnapshot? = LogitechHIDPPBroker.shared.batterySnapshot

    private var lang: ResolvedLanguage { appState.lang }
    private var settings: MXMouseSettings { liveMonitor.settings }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Glyph("computermouse.fill", 15).foregroundStyle(M.accent)
                Text(L10n.t("mxmouse.popover.title", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Spacer()
                if let battery {
                    Text(verbatim: "\(battery.percentage)%")
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.ok)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L10n.t("mxmouse.popover.hardware_dpi", lang: lang)).font(M.Fonts.caption).foregroundStyle(M.sub)
                    Spacer()
                    Text(verbatim: "\(settings.hardwareDPI) DPI").font(M.Fonts.metric).foregroundStyle(M.accent)
                }
                HStack(spacing: 6) {
                    ForEach([1000, 1350, 1600, 2400], id: \.self) { dpi in
                        let active = settings.hardwareDPI == dpi
                        Button {
                            MXPointerScrollEngine.shared.updateSettings { $0.hardwareDPI = dpi }
                            liveMonitor.refreshFromEngine()
                        } label: {
                            Text(verbatim: "\(dpi)")
                                .font(M.Fonts.mono(11))
                                .fontWeight(.semibold)
                                .foregroundStyle(active ? .white : M.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                                .background(active ? M.primaryFill : M.over, in: M.shape(8))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(12)
            .elevatedCard(13)

            HStack(spacing: 8) {
                Action("dial.high", settings.wheelPhysicalMode.localizedTitle(lang: lang), kind: .selected, expand: true) {
                    MXPointerScrollEngine.shared.updateSettings {
                        $0.wheelPhysicalMode = ($0.wheelPhysicalMode == .ratchet) ? .freeSpin : .ratchet
                    }
                    liveMonitor.refreshFromEngine()
                }
                Action(
                    "bolt.circle",
                    settings.smartShiftEnabled
                        ? L10n.t("mxmouse.popover.smartshift_on", lang: lang)
                        : L10n.t("mxmouse.popover.smartshift_off", lang: lang),
                    kind: settings.smartShiftEnabled ? .primary : .soft,
                    expand: true
                ) {
                    MXPointerScrollEngine.shared.updateSettings { $0.smartShiftEnabled.toggle() }
                    liveMonitor.refreshFromEngine()
                }
            }

            HStack(spacing: 6) {
                ForEach([1, 2, 3], id: \.self) { slot in
                    Action("desktopcomputer", L10n.tf("mxmouse.easyswitch.host_button", lang: lang, slot), kind: .soft, expand: true) {
                        _ = LogitechHIDPPBroker.shared.switchEasySwitchHost(slot: slot)
                    }
                }
            }
        }
        .padding(14)
        .onAppear {
            liveMonitor.refreshFromEngine()
            battery = LogitechHIDPPBroker.shared.batterySnapshot
        }
    }
}
