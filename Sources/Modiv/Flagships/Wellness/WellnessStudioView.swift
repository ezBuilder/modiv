import AppKit
@preconcurrency import AVFoundation
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - WellnessFlagshipModule (#18 Hand Mirror + LookAway + Klack Replacement)

@MainActor
public struct WellnessFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.wellnessID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(WellnessStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(WellnessPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let lang = AppLanguage.system.resolved()
        if WellnessStudioBroker.shared.currentDeferReason().isDeferred {
            return L10n.t("wellness.menubar.deferred", lang: lang)
        }
        let mins = max(1, WellnessStudioBroker.shared.currentSettings().eyeBreak.remainingWorkSeconds / 60)
        return L10n.tf("wellness.menubar.summary_fmt", lang: lang, mins)
    }

    public func estimatedMemoryBytes() -> UInt64 {
        WellnessStudioBroker.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        let vault = host.vault
        let pid = Self.pluginID
        WellnessStudioBroker.shared.localizeString = { key in
            L10n.t(key, lang: AppLanguage.system.resolved())
        }
        WellnessStudioBroker.shared.onPersistSettings = { json in
            try? vault.setKV(pluginID: pid, key: "wellness_settings_json", value: json)
        }
        if let json = try? vault.getKV(pluginID: pid, key: "wellness_settings_json"), !json.isEmpty {
            WellnessStudioBroker.shared.importSettingsJSON(json)
        }
        WellnessStudioBroker.shared.start()
    }

    public func suspend() {
        WellnessStudioBroker.shared.stop()
    }

    public func teardown() {
        WellnessStudioBroker.shared.teardown()
    }
}

// MARK: - Live AVCaptureVideoPreviewLayer Mirror (Broker Single-Owner Session)

private struct CameraMirrorPreviewView: NSViewRepresentable {
    let isRunning: Bool
    let deviceID: String
    let mirrored: Bool

    final class Coordinator {
        var previewLayer: AVCaptureVideoPreviewLayer?
        var requestedDeviceID: String = ""
        var activeRunning: Bool = false

        func detachAndStop() {
            activeRunning = false
            requestedDeviceID = ""
            previewLayer?.session = nil
            WellnessStudioBroker.shared.stopCameraSession()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer()
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(layer)
        context.coordinator.previewLayer = layer
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let layer = context.coordinator.previewLayer else { return }
        layer.frame = nsView.bounds
        layer.transform = mirrored ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity

        let coord = context.coordinator
        if !isRunning {
            if coord.activeRunning {
                coord.detachAndStop()
            }
            return
        }

        if coord.activeRunning && coord.requestedDeviceID == deviceID {
            return
        }

        coord.activeRunning = true
        coord.requestedDeviceID = deviceID
        let targetDeviceID = deviceID

        WellnessStudioBroker.shared.startCameraSession(deviceID: targetDeviceID) { session in
            DispatchQueue.main.async {
                guard coord.activeRunning, coord.requestedDeviceID == targetDeviceID else {
                    if session != nil {
                        WellnessStudioBroker.shared.stopCameraSession()
                    }
                    return
                }
                coord.previewLayer?.session = session
            }
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detachAndStop()
    }
}

// MARK: - WellnessStudioView

struct WellnessStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var settings: WellnessSettings = WellnessStudioBroker.shared.currentSettings()
    @State private var cameras: [CameraDeviceInfo] = WellnessStudioBroker.shared.availableCameraDevices()
    @State private var deferReason: WellnessDeferReason = WellnessStudioBroker.shared.currentDeferReason()
    @State private var selectedCameraID: String = ""
    @State private var availableShortcuts: [String] = []
    @State private var loadingShortcuts: Bool = false
    @State private var mirrorActive: Bool = false
    @State private var showClearStatsConfirm: Bool = false

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        let compliance = settings.eyeBreak.weeklyComplianceStats()
        let sevenDays = compliance.days
        let totalCompleted = compliance.completed
        let totalSkipped = compliance.skipped
        let totalSnoozed = compliance.snoozed

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    FlagshipKPITile(
                        icon: "eye.fill",
                        tint: deferReason.isDeferred ? FlagshipPalette.amber : M.accent,
                        title: L10n.t("wellness.kpi.eye_title", lang: lang),
                        value: formatMMSS(settings.eyeBreak.remainingWorkSeconds),
                        subtitle: deferReason.isDeferred
                            ? L10n.t(deferReason.localizationKey, lang: lang)
                            : L10n.tf("wellness.kpi.today_done_fmt", lang: lang, settings.eyeBreak.completedBreaksToday)
                    )
                    FlagshipKPITile(
                        icon: "camera.viewfinder",
                        tint: M.ok,
                        title: L10n.t("wellness.kpi.cameras_title", lang: lang),
                        value: "\(cameras.count)",
                        subtitle: cameras.first?.name ?? L10n.t("wellness.kpi.camera_standby", lang: lang)
                    )
                }

                // 1. Hand Mirror
                FlagshipSectionCard(
                    title: L10n.t("wellness.mirror.card_title", lang: lang),
                    icon: "camera.fill",
                    tint: M.ok
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        ZStack {
                            if mirrorActive {
                                CameraMirrorPreviewView(
                                    isRunning: mirrorActive,
                                    deviceID: selectedCameraID,
                                    mirrored: settings.mirrorFlipped
                                )
                                .frame(height: 190)
                                .clipShape(M.shape(14))
                                .padding(settings.ringLightEnabled ? 10 : 0)
                                .background(
                                    settings.ringLightEnabled
                                        ? Color(red: 1.0, green: 0.96, blue: 0.88)
                                        : Color.clear,
                                    in: M.shape(16)
                                )
                            } else {
                                VStack(spacing: 8) {
                                    Glyph("camera.viewfinder", 28).foregroundStyle(M.sub)
                                    Text(L10n.t("wellness.mirror.placeholder", lang: lang))
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.sub)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 120)
                                .background(M.over, in: M.shape(14))
                            }
                        }

                        HStack(spacing: 8) {
                            Action(
                                mirrorActive ? "video.slash.fill" : "video.fill",
                                L10n.t(mirrorActive ? "wellness.mirror.turn_off" : "wellness.mirror.turn_on", lang: lang),
                                kind: mirrorActive ? .soft : .primary
                            ) {
                                mirrorActive.toggle()
                                if !mirrorActive {
                                    WellnessStudioBroker.shared.stopCameraSession()
                                }
                            }
                            if cameras.count > 1 {
                                Picker("", selection: $selectedCameraID) {
                                    ForEach(cameras) { cam in
                                        Text(cam.name).tag(cam.id)
                                    }
                                }
                                .labelsHidden()
                                .frame(maxWidth: 220)
                            }
                            Spacer()
                        }

                        HStack(spacing: 10) {
                            FlagshipToggleRow(
                                icon: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                                title: L10n.t("wellness.mirror.flip_title", lang: lang),
                                subtitle: L10n.t("wellness.mirror.flip_subtitle", lang: lang),
                                isOn: Binding(get: { settings.mirrorFlipped }, set: { v in update { $0.mirrorFlipped = v } })
                            )
                            FlagshipToggleRow(
                                icon: "sun.max.fill",
                                title: L10n.t("wellness.mirror.ringlight_title", lang: lang),
                                subtitle: L10n.t("wellness.mirror.ringlight_subtitle", lang: lang),
                                isOn: Binding(get: { settings.ringLightEnabled }, set: { v in update { $0.ringLightEnabled = v } })
                            )
                        }
                    }
                }

                // 2. 20-20-20 Eye Break Guard
                FlagshipSectionCard(
                    title: L10n.t("wellness.break.card_title", lang: lang),
                    icon: "timer",
                    tint: M.accent
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        FlagshipToggleRow(
                            icon: "eye",
                            title: L10n.t("wellness.break.enable_title", lang: lang),
                            subtitle: L10n.t("wellness.break.enable_subtitle", lang: lang),
                            isOn: Binding(get: { settings.eyeBreak.enabled }, set: { v in update { $0.eyeBreak.enabled = v } })
                        )
                        FlagshipToggleRow(
                            icon: "video.badge.waveform",
                            title: L10n.t("wellness.break.autodefer_title", lang: lang),
                            subtitle: settings.autoDeferDuringMeetingsOrVideo && deferReason.isDeferred
                                ? L10n.t(deferReason.localizationKey, lang: lang)
                                : L10n.t("wellness.break.autodefer_subtitle", lang: lang),
                            isOn: Binding(get: { settings.autoDeferDuringMeetingsOrVideo }, set: { v in update { $0.autoDeferDuringMeetingsOrVideo = v } })
                        )
                        FlagshipToggleRow(
                            icon: "cursorarrow.motionlines",
                            title: L10n.t("wellness.break.cursor_countdown_title", lang: lang),
                            subtitle: L10n.t("wellness.break.cursor_countdown_subtitle", lang: lang),
                            isOn: Binding(get: { settings.cursorCountdownEnabled }, set: { v in update { $0.cursorCountdownEnabled = v } })
                        )

                        // Shortcuts automation (safe Process + arguments, default none)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L10n.t("wellness.shortcuts.title", lang: lang))
                                        .font(M.Fonts.label)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(M.ink)
                                    Text(L10n.t("wellness.shortcuts.subtitle", lang: lang))
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.sub)
                                }
                                Spacer()
                                Action("arrow.clockwise", L10n.t("wellness.shortcuts.refresh", lang: lang), kind: .soft) {
                                    refreshShortcuts()
                                }
                                .disabled(loadingShortcuts)
                            }

                            HStack(spacing: 12) {
                                Text(L10n.t("wellness.shortcuts.on_start", lang: lang))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                                    .frame(width: 96, alignment: .leading)
                                Picker("", selection: Binding(
                                    get: { settings.breakStartShortcutName },
                                    set: { v in update { $0.breakStartShortcutName = v } }
                                )) {
                                    Text(L10n.t("wellness.shortcuts.none", lang: lang)).tag("")
                                    ForEach(shortcutOptions(including: settings.breakStartShortcutName), id: \.self) { name in
                                        Text(name).tag(name)
                                    }
                                }
                                .labelsHidden()
                            }

                            HStack(spacing: 12) {
                                Text(L10n.t("wellness.shortcuts.on_end", lang: lang))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                                    .frame(width: 96, alignment: .leading)
                                Picker("", selection: Binding(
                                    get: { settings.breakEndShortcutName },
                                    set: { v in update { $0.breakEndShortcutName = v } }
                                )) {
                                    Text(L10n.t("wellness.shortcuts.none", lang: lang)).tag("")
                                    ForEach(shortcutOptions(including: settings.breakEndShortcutName), id: \.self) { name in
                                        Text(name).tag(name)
                                    }
                                }
                                .labelsHidden()
                            }
                        }
                        .padding(10)
                        .background(M.over.opacity(0.45), in: M.shape(12))

                        HStack(spacing: 8) {
                            Action("sparkles", L10n.t("wellness.break.open_now", lang: lang), kind: .primary, expand: true) {
                                WellnessStudioBroker.shared.triggerEyeBreakOverlayNow()
                            }
                            Action("clock.arrow.circlepath", L10n.t("wellness.break.snooze_5m", lang: lang), kind: .soft, expand: true) {
                                update { $0.eyeBreak.snooze(minutes: 5) }
                                appState.showToast(L10n.t("wellness.break.toast_snoozed", lang: lang))
                            }
                            Action("checkmark.circle", L10n.t("wellness.break.record_done", lang: lang), kind: .soft, expand: true) {
                                update { $0.eyeBreak.recordCompletedBreak() }
                                appState.showToast(L10n.t("wellness.break.toast_recorded", lang: lang))
                            }
                        }

                        // Last 7 days history (completed / skipped / snoozed)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text(L10n.t("wellness.history.title", lang: lang))
                                    .font(M.Fonts.label)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(M.ink)
                                Text(
                                    compliance.compliancePercent.map {
                                        L10n.tf("wellness.history.compliance_fmt", lang: lang, $0)
                                    } ?? L10n.t("wellness.history.compliance_empty", lang: lang)
                                )
                                .font(M.Fonts.caption.monospacedDigit())
                                .fontWeight(.semibold)
                                .foregroundStyle(compliance.hasData ? M.accent : M.sub)
                                Spacer()
                                Text(L10n.tf("wellness.history.summary_fmt", lang: lang, totalCompleted, totalSkipped, totalSnoozed))
                                    .font(M.Fonts.caption.monospacedDigit())
                                    .foregroundStyle(M.sub)
                            }
                            HStack(spacing: 6) {
                                ForEach(sevenDays) { day in
                                    VStack(spacing: 4) {
                                        Text(shortDateLabel(day.dateKey))
                                            .font(M.Fonts.caption.monospacedDigit())
                                            .foregroundStyle(M.sub)
                                        Text("\(day.completed)")
                                            .font(M.Fonts.metric)
                                            .foregroundStyle(day.completed > 0 ? M.accent : M.sub)
                                        Text("\(day.skipped)/\(day.snoozed)")
                                            .font(M.Fonts.caption.monospacedDigit())
                                            .foregroundStyle(M.sub)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(M.over, in: M.shape(10))
                                }
                            }
                            HStack(spacing: 12) {
                                Text(L10n.t("wellness.history.completed", lang: lang))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.accent)
                                Text("\(L10n.t("wellness.history.skipped", lang: lang)) / \(L10n.t("wellness.history.snoozed", lang: lang))")
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                                Text(L10n.t("wellness.history.local_only", lang: lang))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                                Spacer()
                                Action("trash", L10n.t("wellness.history.clear", lang: lang), kind: .soft) {
                                    showClearStatsConfirm = true
                                }
                                .disabled(!compliance.hasData)
                            }
                        }
                        .padding(10)
                        .background(M.over.opacity(0.45), in: M.shape(12))
                    }
                }

                // 3. Mechanical Key Sound DSP
                FlagshipSectionCard(
                    title: L10n.t("wellness.keysound.card_title", lang: lang),
                    icon: "waveform.path",
                    tint: FlagshipPalette.amber
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        FlagshipToggleRow(
                            icon: "keyboard.fill",
                            title: L10n.t("wellness.keysound.enable_title", lang: lang),
                            subtitle: L10n.t("wellness.keysound.enable_subtitle", lang: lang),
                            isOn: Binding(get: { settings.keySoundEnabled }, set: { v in update { $0.keySoundEnabled = v } })
                        )

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(MechanicalSwitchProfile.allCases) { profile in
                                let active = settings.keySoundProfile == profile
                                Button {
                                    update { $0.keySoundProfile = profile }
                                    WellnessStudioBroker.shared.playPreviewClick(profile: profile)
                                } label: {
                                    HStack {
                                        Text(L10n.t(profile.titleLocalizationKey, lang: lang))
                                            .font(M.Fonts.label)
                                            .fontWeight(.semibold)
                                            .lineLimit(1)
                                        Spacer()
                                        Glyph("speaker.wave.2.fill", 11)
                                    }
                                    .foregroundStyle(active ? .white : M.ink)
                                    .padding(.horizontal, 12)
                                    .frame(height: 36)
                                    .background(active ? M.primaryFill : M.over, in: M.shape(10))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        HStack {
                            Text(L10n.t("wellness.keysound.volume", lang: lang))
                                .font(M.Fonts.label)
                                .foregroundStyle(M.ink)
                            Spacer()
                            Text("\(Int((settings.keySoundVolume * 100).rounded()))%")
                                .font(M.Fonts.metric)
                                .foregroundStyle(M.accent)
                        }
                        Slider(
                            value: Binding(get: { settings.keySoundVolume }, set: { v in update { $0.keySoundVolume = v } }),
                            in: 0.1...1.0,
                            step: 0.05
                        )
                        .tint(M.accent)
                    }
                }
            }
            .padding(.bottom, 16)
        }
        .onAppear {
            syncLocalizer()
            settings = WellnessStudioBroker.shared.currentSettings()
            deferReason = WellnessStudioBroker.shared.currentDeferReason()
            cameras = WellnessStudioBroker.shared.availableCameraDevices()
            if selectedCameraID.isEmpty, let first = cameras.first {
                selectedCameraID = first.id
            }
            WellnessStudioBroker.shared.onEyeBreakStateChanged = { eb, _ in
                DispatchQueue.main.async {
                    settings.eyeBreak = eb
                }
            }
            WellnessStudioBroker.shared.onDeferReasonChanged = { reason in
                DispatchQueue.main.async {
                    deferReason = reason
                }
            }
        }
        .onChange(of: appState.lang) { _, _ in
            syncLocalizer()
        }
        .onDisappear {
            mirrorActive = false
            WellnessStudioBroker.shared.stopCameraSession()
        }
        .alert(L10n.t("wellness.history.clear_confirm_title", lang: lang), isPresented: $showClearStatsConfirm) {
            Button(L10n.t("wellness.history.cancel", lang: lang), role: .cancel) {}
            Button(L10n.t("wellness.history.clear_confirm_action", lang: lang), role: .destructive) {
                WellnessStudioBroker.shared.clearBreakStats()
                settings = WellnessStudioBroker.shared.currentSettings()
                appState.showToast(L10n.t("wellness.history.toast_cleared", lang: lang))
            }
        } message: {
            Text(L10n.t("wellness.history.clear_confirm_body", lang: lang))
        }
    }

    private func syncLocalizer() {
        let currentLang = appState.lang
        WellnessStudioBroker.shared.localizeString = { key in
            L10n.t(key, lang: currentLang)
        }
    }

    private func update(_ mutate: (inout WellnessSettings) -> Void) {
        WellnessStudioBroker.shared.updateSettings(mutate)
        settings = WellnessStudioBroker.shared.currentSettings()
        deferReason = WellnessStudioBroker.shared.currentDeferReason()
    }

    private func refreshShortcuts() {
        loadingShortcuts = true
        WellnessStudioBroker.shared.availableShortcuts { list in
            DispatchQueue.main.async {
                availableShortcuts = list
                loadingShortcuts = false
            }
        }
    }

    private func shortcutOptions(including current: String) -> [String] {
        var items = availableShortcuts
        if !current.isEmpty && !items.contains(current) {
            items.insert(current, at: 0)
        }
        return items
    }

    private func formatMMSS(_ seconds: Int) -> String {
        let m = max(0, seconds) / 60
        let s = max(0, seconds) % 60
        return String(format: "%02d:%02d", m, s)
    }

    private func shortDateLabel(_ dateKey: String) -> String {
        let parts = dateKey.split(separator: "-")
        guard parts.count == 3 else { return dateKey }
        return "\(parts[1])/\(parts[2])"
    }
}

struct WellnessPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @State private var settings = WellnessStudioBroker.shared.currentSettings()

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Glyph("camera.viewfinder", 15).foregroundStyle(M.accent)
                Text(L10n.t("wellness.compact.title", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Spacer()
            }
            FlagshipToggleRow(
                icon: "waveform",
                title: L10n.t("wellness.compact.keysound_title", lang: lang),
                subtitle: L10n.t(settings.keySoundProfile.titleLocalizationKey, lang: lang),
                isOn: Binding(
                    get: { settings.keySoundEnabled },
                    set: { v in
                        WellnessStudioBroker.shared.updateSettings { $0.keySoundEnabled = v }
                        settings = WellnessStudioBroker.shared.currentSettings()
                    }
                )
            )
            HStack(spacing: 8) {
                Action("speaker.wave.2.fill", L10n.t("wellness.compact.test_sound", lang: lang), kind: .soft, expand: true) {
                    WellnessStudioBroker.shared.playPreviewClick()
                }
                Action("eye", L10n.t("wellness.compact.eye_break", lang: lang), kind: .primary, expand: true) {
                    WellnessStudioBroker.shared.triggerEyeBreakOverlayNow()
                }
            }
        }
        .padding(14)
        .onAppear { settings = WellnessStudioBroker.shared.currentSettings() }
    }
}
