import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - InputFlagshipModule (FlagshipStudioModule Contract)

@MainActor
public struct InputFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.inputID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(InputStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(InputPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let id = InputSourceBroker.shared.currentInputSourceID()
        let name = InputSourceBroker.shared.currentInputSourceName()
        let badge = InputSourceBroker.badgeSymbol(for: id, localizedName: name)
        let ptr = PointerInertiaEngine.shared.currentSettings()
        if ptr.smoothScrollEnabled {
            return "\(badge.symbol) · 120Hz"
        }
        if ptr.reverseExternalMouseWheel {
            return "\(badge.symbol) · Rev"
        }
        return badge.symbol
    }

    public func estimatedMemoryBytes() -> UInt64 {
        InputSourceBroker.shared.estimatedMemoryBytes() + PointerInertiaEngine.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        let vault = host.vault
        let pid = Self.pluginID

        InputSourceBroker.shared.onBackupCorruptState = { store, raw in
            (try? vault.setKV(pluginID: pid, key: ResilientPersistenceGuard.backupKVKey(for: store), value: raw)) != nil
        }
        if let appJSON = try? vault.getKV(pluginID: pid, key: "app_input_rules_json") {
            InputSourceBroker.shared.loadAppRulesJSON(appJSON)
        }
        if let urlJSON = try? vault.getKV(pluginID: pid, key: "url_input_rules_json") {
            InputSourceBroker.shared.loadURLRulesJSON(urlJSON)
        }
        if let imeSettingsJSON = try? vault.getKV(pluginID: pid, key: "ime_settings_json") {
            InputSourceBroker.shared.loadSettingsJSON(imeSettingsJSON)
        }
        if let ptrJSON = try? vault.getKV(pluginID: pid, key: "pointer_settings_json") {
            PointerInertiaEngine.shared.importSettingsJSON(ptrJSON)
        }

        InputSourceBroker.shared.onPersistAppRules = { json in
            try? vault.setKV(pluginID: pid, key: "app_input_rules_json", value: json)
        }
        InputSourceBroker.shared.onPersistURLRules = { json in
            try? vault.setKV(pluginID: pid, key: "url_input_rules_json", value: json)
        }
        InputSourceBroker.shared.onPersistSettings = { json in
            try? vault.setKV(pluginID: pid, key: "ime_settings_json", value: json)
        }
        PointerInertiaEngine.shared.onPersistSettings = { json in
            try? vault.setKV(pluginID: pid, key: "pointer_settings_json", value: json)
        }

        InputSourceBroker.shared.onInputBadgeEvent = { event in
            Task { @MainActor in
                CaretIndicatorPresenter.shared.present(event)
            }
        }
        PointerInertiaEngine.shared.onCapsLockFastSwitch = {
            let sources = InputSourceBroker.shared.listKeyboardInputSources()
            let current = InputSourceBroker.shared.currentInputSourceID()
            if let next = sources.first(where: { $0.id != current }) {
                _ = InputSourceBroker.shared.selectInputSource(id: next.id)
                InputSourceBroker.shared.emitBadgeForCurrentInput()
            }
        }

        InputSourceBroker.shared.startMonitoring()
        PointerInertiaEngine.shared.start()
    }

    public func suspend() {
        InputSourceBroker.shared.stopMonitoring()
        PointerInertiaEngine.shared.stop()
        CaretIndicatorPresenter.shared.hide()
        DemandDrivenScheduler.shared.unregister(owner: Self.pluginID)
    }

    public func teardown() {
        InputSourceBroker.shared.teardown()
        PointerInertiaEngine.shared.teardown()
        CaretIndicatorPresenter.shared.hide()
    }
}

// MARK: - Studio Tabs

enum InputStudioTab: String, CaseIterable, Identifiable {
    case imeRules
    case scrollPhysics
    case buttonsHID

    var id: String { rawValue }
}

private enum TriStateOverride: Int, CaseIterable, Identifiable {
    case inherit = 0
    case on = 1
    case off = 2

    var id: Int { rawValue }

    init(boolValue: Bool?) {
        switch boolValue {
        case .none: self = .inherit
        case .some(true): self = .on
        case .some(false): self = .off
        }
    }

    var boolValue: Bool? {
        switch self {
        case .inherit: return nil
        case .on: return true
        case .off: return false
        }
    }
}

private extension SideButtonAction {
    var l10nKey: String {
        switch self {
        case .none: return "input.side_action.none"
        case .navigateBack: return "input.side_action.navigate_back"
        case .navigateForward: return "input.side_action.navigate_forward"
        case .missionControl: return "input.side_action.mission_control"
        case .spaceLeft: return "input.side_action.space_left"
        case .spaceRight: return "input.side_action.space_right"
        case .appExpose: return "input.side_action.app_expose"
        case .smartZoom: return "input.side_action.smart_zoom"
        }
    }
}

private extension DragScrollTrigger {
    var l10nKey: String {
        switch self {
        case .middle: return "input.drag.trigger_middle"
        case .button4: return "input.drag.trigger_button4"
        case .button5: return "input.drag.trigger_button5"
        }
    }
}

// MARK: - InputStudioView (Hub Full Studio)

struct InputStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var selectedTab: InputStudioTab
    @State private var sources: [InputSourceEntry] = InputSourceBroker.shared.listKeyboardInputSources()
    @State private var currentSourceID: String = InputSourceBroker.shared.currentInputSourceID()
    @State private var imeSettings: InputAutomationSettings = InputSourceBroker.shared.currentSettings()
    @State private var appRules: [AppInputRule] = InputSourceBroker.shared.appRulesSnapshot()
    @State private var urlRules: [URLInputRule] = InputSourceBroker.shared.urlRulesSnapshot()
    @State private var pointerSettings: PointerSettings = PointerInertiaEngine.shared.currentSettings()
    @State private var hidMice: [HIDMouseDevice] = PointerInertiaEngine.shared.connectedHIDMice()

    // Builders
    @State private var selectedAppBundle: String = ""
    @State private var selectedAppSourceID: String = ""
    @State private var urlPatternInput: String = ""
    @State private var selectedURLSourceID: String = ""
    @State private var excludedAppInput: String = ""

    // Per-App Pointer Profile Builders
    @State private var selectedProfileAppBundle: String = ""
    @State private var customProfileBundleInput: String = ""
    @State private var editingProfileID: UUID? = nil

    // Permission & Interactive Pad
    @State private var axTrusted: Bool = PermissionCenter.shared.isGranted(.accessibility)
    @State private var inputTrusted: Bool = PermissionCenter.shared.isGranted(.inputMonitoring)
    @State private var simulatedImpulseCount: Int = 0

    init(
        host: PluginHost,
        appState: ModivAppState,
        availableWidth: CGFloat,
        initialTab: InputStudioTab = .imeRules,
        initialEditingProfileID: UUID? = nil
    ) {
        self.host = host
        self.appState = appState
        self.availableWidth = availableWidth
        self._selectedTab = State(initialValue: initialTab)
        self._editingProfileID = State(initialValue: initialEditingProfileID)
    }

    private func t(_ key: String) -> String { L10n.t(key, lang: appState.lang) }
    private var isCompact: Bool { availableWidth < 680 }

    private var runningRegularApps: [(bundleID: String, name: String)] {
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
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if !inputTrusted {
                    FlagshipPermissionBanner(kind: .inputMonitoring, lang: appState.lang) {
                        refreshPermissions()
                    }
                } else if !axTrusted {
                    FlagshipPermissionBanner(kind: .accessibility, lang: appState.lang) {
                        refreshPermissions()
                    }
                }

                topBar
                kpiStrip

                switch selectedTab {
                case .imeRules:
                    imeRulesTab
                case .scrollPhysics:
                    scrollPhysicsTab
                case .buttonsHID:
                    buttonsHIDTab
                }
            }
            .padding(.bottom, 16)
        }
        .onAppear {
            refreshAll()
            DemandDrivenScheduler.shared.setActiveForegroundOwner(FlagshipCatalog.inputID)
        }
        .onDisappear {
            if DemandDrivenScheduler.shared.currentForegroundOwner() == FlagshipCatalog.inputID {
                DemandDrivenScheduler.shared.setActiveForegroundOwner(nil)
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            FlagshipTabBar(items: InputStudioTab.allCases, selection: $selectedTab) { tab in
                switch tab {
                case .imeRules: return t("input.tab.ime")
                case .scrollPhysics: return t("input.tab.scroll")
                case .buttonsHID: return t("input.tab.buttons")
                }
            }

            Spacer(minLength: 6)

            Action("character.cursor.ibeam", t("input.action.preview_badge"), kind: .selected) {
                InputSourceBroker.shared.emitBadgeForCurrentInput(appName: "Modiv")
            }
        }
    }

    private var kpiStrip: some View {
        let cols = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: isCompact ? 1 : 3)
        let currentName = sources.first { $0.id == currentSourceID }?.localizedName ?? currentSourceID
        let badge = InputSourceBroker.badgeSymbol(for: currentSourceID, localizedName: currentName)
        let externalCount = hidMice.filter { !$0.isBuiltInTrackpad }.count

        return LazyVGrid(columns: cols, spacing: 10) {
            FlagshipKPITile(
                icon: "globe",
                tint: badge.isKorean ? FlagshipPalette.primary : FlagshipPalette.cyan,
                title: t("input.kpi.active_input"),
                value: "\(badge.symbol) · \(currentName)",
                subtitle: L10n.tf("input.kpi.rules_count", lang: appState.lang, appRules.count, urlRules.count)
            )
            FlagshipKPITile(
                icon: "computermouse.fill",
                tint: FlagshipPalette.indigo,
                title: t("input.kpi.wheel_split"),
                value: pointerSettings.reverseExternalMouseWheel
                    ? t("input.kpi.reverse_on")
                    : t("input.kpi.system_default"),
                subtitle: pointerSettings.smoothScrollEnabled
                    ? t("input.kpi.inertia_intact")
                    : t("input.kpi.discrete_scroll")
            )
            FlagshipKPITile(
                icon: "cable.connector",
                tint: FlagshipPalette.secondary,
                title: t("input.kpi.hid_mice"),
                value: "\(externalCount)",
                subtitle: pointerSettings.disablePointerAcceleration
                    ? t("input.kpi.linear_active")
                    : t("input.kpi.standard_curve")
            )
        }
    }

    // MARK: - Tab 1: App/URL Auto IME Rules & 0.8s Caret Badge

    private var imeRulesTab: some View {
        let apps = runningRegularApps
        let currentName = sources.first { $0.id == currentSourceID }?.localizedName ?? "ABC"
        let badge = InputSourceBroker.badgeSymbol(for: currentSourceID, localizedName: currentName)

        return VStack(alignment: .leading, spacing: 14) {
            // Active Input Switcher + Caret Badge Live Preview
            FlagshipSectionCard(
                title: t("input.ime.card_title"),
                icon: "character.cursor.ibeam",
                tint: FlagshipPalette.primary
            ) {
                HStack(spacing: 8) {
                    CaretIndicatorView(
                        symbol: badge.symbol,
                        subtitle: badge.isKorean ? "한글" : "ABC",
                        isKorean: badge.isKorean
                    )
                    .frame(width: 84, height: 30)
                }
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    FlowChipLayout(spacing: 8, rowSpacing: 8) {
                        ForEach(sources) { src in
                            let selected = src.id == currentSourceID
                            let b = InputSourceBroker.badgeSymbol(for: src.id, localizedName: src.localizedName)
                            Button {
                                _ = InputSourceBroker.shared.selectInputSource(id: src.id)
                                currentSourceID = InputSourceBroker.shared.currentInputSourceID()
                                sources = InputSourceBroker.shared.listKeyboardInputSources()
                                InputSourceBroker.shared.emitBadgeForCurrentInput(appName: "Modiv")
                            } label: {
                                HStack(spacing: 6) {
                                    Text(b.symbol)
                                        .font(M.Fonts.small)
                                        .foregroundStyle(selected ? .white : M.accent)
                                        .frame(width: 20, height: 20)
                                        .background(selected ? M.primaryFill : M.accent.opacity(0.14), in: Circle())
                                    Text(src.localizedName)
                                        .font(M.Fonts.label)
                                        .foregroundStyle(selected ? M.selectedInk : M.ink)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(selected ? M.selectedRow : M.over, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    FlagshipToggleRow(
                        icon: "arrow.triangle.2.circlepath",
                        tint: FlagshipPalette.primary,
                        title: t("input.ime.auto_switch_title"),
                        subtitle: t("input.ime.auto_switch_sub"),
                        isOn: Binding(
                            get: { imeSettings.autoSwitchEnabled },
                            set: { v in updateIMESettings { $0.autoSwitchEnabled = v } }
                        )
                    )

                    FlagshipToggleRow(
                        icon: "bubble.left.fill",
                        tint: FlagshipPalette.cyan,
                        title: t("input.ime.caret_badge_title"),
                        subtitle: t("input.ime.caret_badge_sub"),
                        isOn: Binding(
                            get: { imeSettings.caretBadgeEnabled },
                            set: { v in updateIMESettings { $0.caretBadgeEnabled = v } }
                        )
                    )

                    FlagshipSliderRow(
                        icon: "timer",
                        tint: FlagshipPalette.cyan,
                        title: t("input.ime.badge_duration"),
                        valueLabel: String(format: "%.1f s", imeSettings.badgeDurationSeconds),
                        value: Binding(
                            get: { imeSettings.badgeDurationSeconds },
                            set: { v in updateIMESettings { $0.badgeDurationSeconds = v } }
                        ),
                        range: 0.4...2.0,
                        step: 0.1
                    )
                }
            }

            // App Input Rules Builder
            FlagshipSectionCard(
                title: t("input.ime.app_rules_title"),
                icon: "app.badge.checkmark",
                tint: FlagshipPalette.indigo
            ) {
                Action("wand.and.stars", t("input.ime.dev_presets"), kind: .soft) {
                    applyRecommendedDevRules()
                }
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Picker(t("input.ime.picker_app"), selection: $selectedAppBundle) {
                            Text(t("input.ime.select_app")).tag("")
                            ForEach(apps, id: \.bundleID) { app in
                                Text(app.name).tag(app.bundleID)
                            }
                        }
                        .labelsHidden()

                        Picker(t("input.ime.picker_input"), selection: $selectedAppSourceID) {
                            ForEach(sources) { src in
                                Text(src.localizedName).tag(src.id)
                            }
                        }
                        .labelsHidden()

                        Primary(title: t("input.ime.add"), icon: "plus") {
                            guard !selectedAppBundle.isEmpty, !selectedAppSourceID.isEmpty else { return }
                            let appName = apps.first { $0.bundleID == selectedAppBundle }?.name ?? selectedAppBundle
                            let srcName = sources.first { $0.id == selectedAppSourceID }?.localizedName ?? selectedAppSourceID
                            InputSourceBroker.shared.upsertAppRule(AppInputRule(
                                bundleID: selectedAppBundle,
                                appName: appName,
                                inputSourceID: selectedAppSourceID,
                                inputSourceName: srcName
                            ))
                            appRules = InputSourceBroker.shared.appRulesSnapshot()
                        }
                    }

                    if !appRules.isEmpty {
                        VStack(spacing: 6) {
                            ForEach(appRules) { rule in
                                HStack(spacing: 10) {
                                    AppGlyph(bundle: rule.bundleID, size: 20)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(rule.appName).font(M.Fonts.body).fontWeight(.medium)
                                        Text(rule.inputSourceName).font(M.Fonts.caption).foregroundStyle(M.accent)
                                    }
                                    Spacer()
                                    Button {
                                        var r = rule
                                        r.enabled.toggle()
                                        InputSourceBroker.shared.upsertAppRule(r)
                                        appRules = InputSourceBroker.shared.appRulesSnapshot()
                                    } label: {
                                        ModivSwitch(isOn: rule.enabled)
                                    }
                                    .buttonStyle(.plain)
                                    Tool("trash", t("input.ime.delete"), side: 24) {
                                        InputSourceBroker.shared.deleteAppRule(id: rule.id)
                                        appRules = InputSourceBroker.shared.appRulesSnapshot()
                                    }
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 8)
                                .background(M.over, in: M.shape(11))
                            }
                        }
                    }
                }
            }

            // URL Domain Input Rules Builder
            FlagshipSectionCard(
                title: t("input.ime.url_rules_title"),
                icon: "safari",
                tint: FlagshipPalette.secondary
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Field(hint: "github.com, notion.so...", value: $urlPatternInput, icon: "globe")
                        Picker(t("input.ime.picker_input"), selection: $selectedURLSourceID) {
                            ForEach(sources) { src in
                                Text(src.localizedName).tag(src.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 150)

                        Action("plus", t("input.ime.add"), kind: .primary) {
                            let clean = urlPatternInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !clean.isEmpty, !selectedURLSourceID.isEmpty else { return }
                            let srcName = sources.first { $0.id == selectedURLSourceID }?.localizedName ?? selectedURLSourceID
                            InputSourceBroker.shared.upsertURLRule(URLInputRule(
                                domainPattern: clean,
                                inputSourceID: selectedURLSourceID,
                                inputSourceName: srcName
                            ))
                            urlPatternInput = ""
                            urlRules = InputSourceBroker.shared.urlRulesSnapshot()
                        }
                    }

                    if !urlRules.isEmpty {
                        VStack(spacing: 6) {
                            ForEach(urlRules) { rule in
                                HStack(spacing: 10) {
                                    Glyph("globe", 14).foregroundStyle(FlagshipPalette.secondary)
                                    Text(rule.domainPattern).font(M.Fonts.mono(12)).foregroundStyle(M.ink)
                                    Spacer()
                                    StatusPill(label: rule.inputSourceName, tone: .accent)
                                    Tool("trash", t("input.ime.delete"), side: 24) {
                                        InputSourceBroker.shared.deleteURLRule(id: rule.id)
                                        urlRules = InputSourceBroker.shared.urlRulesSnapshot()
                                    }
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 8)
                                .background(M.over, in: M.shape(11))
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: External Mouse Scroll Inversion + Per-App Profiles + 120Hz Inertia Test Pad

    private var scrollPhysicsTab: some View {
        let curveSamples = InertiaPhysicsState.simulateCurve(
            impulse: 1.0,
            stepPx: pointerSettings.smoothStepPx,
            friction: pointerSettings.smoothFriction,
            speedMultiplier: pointerSettings.smoothSpeedMultiplier,
            frames: 56
        )

        return VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: t("input.scroll.card_title"),
                icon: "arrow.up.arrow.down.circle.fill",
                tint: FlagshipPalette.primary
            ) {
                VStack(spacing: 10) {
                    FlagshipToggleRow(
                        icon: "computermouse.fill",
                        tint: FlagshipPalette.primary,
                        title: t("input.scroll.reverse_title"),
                        subtitle: t("input.scroll.reverse_sub"),
                        isOn: Binding(
                            get: { pointerSettings.reverseExternalMouseWheel },
                            set: { v in updatePointerSettings { $0.reverseExternalMouseWheel = v } }
                        )
                    )

                    FlagshipToggleRow(
                        icon: "arrow.left.arrow.right.circle",
                        tint: FlagshipPalette.secondary,
                        title: t("input.scroll.reverse_h_title"),
                        subtitle: t("input.scroll.reverse_h_sub"),
                        isOn: Binding(
                            get: { pointerSettings.reverseHorizontalWheel },
                            set: { v in updatePointerSettings { $0.reverseHorizontalWheel = v } }
                        )
                    )

                    FlagshipToggleRow(
                        icon: "waveform.path",
                        tint: FlagshipPalette.indigo,
                        title: t("input.scroll.smooth_title"),
                        subtitle: t("input.scroll.smooth_sub"),
                        isOn: Binding(
                            get: { pointerSettings.smoothScrollEnabled },
                            set: { v in updatePointerSettings { $0.smoothScrollEnabled = v } }
                        )
                    )

                    if pointerSettings.smoothScrollEnabled {
                        FlagshipSliderRow(
                            icon: "ruler",
                            tint: FlagshipPalette.primary,
                            title: t("input.scroll.step_distance"),
                            valueLabel: "\(Int(pointerSettings.smoothStepPx.rounded())) px",
                            value: Binding(
                                get: { pointerSettings.smoothStepPx },
                                set: { v in updatePointerSettings { $0.smoothStepPx = v } }
                            ),
                            range: 14...80,
                            step: 2
                        )
                        FlagshipSliderRow(
                            icon: "wind",
                            tint: FlagshipPalette.cyan,
                            title: t("input.scroll.friction"),
                            valueLabel: String(format: "%.2f", pointerSettings.smoothFriction),
                            value: Binding(
                                get: { pointerSettings.smoothFriction },
                                set: { v in updatePointerSettings { $0.smoothFriction = v } }
                            ),
                            range: 0.80...0.96,
                            step: 0.01
                        )
                        FlagshipSliderRow(
                            icon: "speedometer",
                            tint: FlagshipPalette.indigo,
                            title: t("input.scroll.speed_mult"),
                            valueLabel: String(format: "%.2fx", pointerSettings.smoothSpeedMultiplier),
                            value: Binding(
                                get: { pointerSettings.smoothSpeedMultiplier },
                                set: { v in updatePointerSettings { $0.smoothSpeedMultiplier = v } }
                            ),
                            range: 0.5...2.5,
                            step: 0.05
                        )
                    }
                }
            }

            // Drag Scroll (Panning) — Off by default
            FlagshipSectionCard(
                title: t("input.drag.card_title"),
                icon: "hand.draw",
                tint: FlagshipPalette.cyan
            ) {
                VStack(spacing: 10) {
                    FlagshipToggleRow(
                        icon: "arrow.up.and.down.and.arrow.left.and.right",
                        tint: FlagshipPalette.cyan,
                        title: t("input.drag.enable_title"),
                        subtitle: t("input.drag.enable_sub"),
                        isOn: Binding(
                            get: { pointerSettings.dragScrollEnabled },
                            set: { v in updatePointerSettings { $0.dragScrollEnabled = v } }
                        )
                    )

                    if pointerSettings.dragScrollEnabled {
                        HStack(spacing: 10) {
                            Glyph("computermouse", 14)
                                .foregroundStyle(FlagshipPalette.cyan)
                                .frame(width: 28, height: 28)
                                .background(FlagshipPalette.cyan.opacity(0.14), in: M.shape(8))
                            Text(t("input.drag.trigger"))
                                .font(M.Fonts.body)
                                .fontWeight(.medium)
                                .foregroundStyle(M.ink)
                            Spacer()
                            Picker(t("input.drag.trigger"), selection: Binding(
                                get: { pointerSettings.dragScrollTrigger },
                                set: { v in updatePointerSettings { $0.dragScrollTrigger = v } }
                            )) {
                                ForEach(DragScrollTrigger.allCases) { trigger in
                                    Text(t(trigger.l10nKey)).tag(trigger)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 190)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(M.over, in: M.shape(11))

                        FlagshipSliderRow(
                            icon: "speedometer",
                            tint: FlagshipPalette.cyan,
                            title: t("input.drag.speed"),
                            valueLabel: String(format: "%.2fx", pointerSettings.dragScrollSpeed),
                            value: Binding(
                                get: { pointerSettings.dragScrollSpeed },
                                set: { v in updatePointerSettings { $0.dragScrollSpeed = v } }
                            ),
                            range: 0.5...4.0,
                            step: 0.1
                        )

                        FlagshipToggleRow(
                            icon: "arrow.triangle.2.circlepath",
                            tint: FlagshipPalette.secondary,
                            title: t("input.drag.natural_title"),
                            subtitle: t("input.drag.natural_sub"),
                            isOn: Binding(
                                get: { pointerSettings.dragScrollNatural },
                                set: { v in updatePointerSettings { $0.dragScrollNatural = v } }
                            )
                        )
                    }
                }
            }

            // Per-App Pointer & Scroll Profiles
            perAppPointerProfilesCard

            // Live 120Hz Physics Curve + Scrollable Interactive Test Pad
            FlagshipSectionCard(
                title: t("input.scroll.curve_title"),
                icon: "chart.xyaxis.line",
                tint: FlagshipPalette.cyan
            ) {
                StatusPill(
                    label: L10n.tf("input.scroll.ticks", lang: appState.lang, PointerInertiaEngine.shared.statsInterceptedCount()),
                    tone: .accent
                )
            } content: {
                VStack(alignment: .leading, spacing: 12) {
                    // Functional Physics Curve Canvas
                    Canvas { ctx, size in
                        let peak = max(1.0, curveSamples.max() ?? 1.0)
                        let stepX = size.width / CGFloat(max(1, curveSamples.count - 1))
                        var path = Path()
                        for (idx, val) in curveSamples.enumerated() {
                            let x = CGFloat(idx) * stepX
                            let y = size.height - 8 - (size.height - 16) * CGFloat(val / peak)
                            if idx == 0 { path.move(to: CGPoint(x: x, y: y)) }
                            else { path.addLine(to: CGPoint(x: x, y: y)) }
                        }
                        var area = path
                        area.addLine(to: CGPoint(x: size.width, y: size.height))
                        area.addLine(to: CGPoint(x: 0, y: size.height))
                        area.closeSubpath()
                        ctx.fill(area, with: .linearGradient(
                            Gradient(colors: [FlagshipPalette.cyan.opacity(0.28), FlagshipPalette.cyan.opacity(0.02)]),
                            startPoint: .zero,
                            endPoint: CGPoint(x: 0, y: size.height)
                        ))
                        ctx.stroke(path, with: .color(FlagshipPalette.cyan), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    }
                    .frame(height: 82)
                    .background(M.over, in: M.shape(12))

                    // Interactive Scrollable Test Surface
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(spacing: 6) {
                            ForEach(1...18, id: \.self) { idx in
                                HStack {
                                    Text(String(format: "#%02d", idx))
                                        .font(M.Fonts.mono(11))
                                        .foregroundStyle(FlagshipPalette.primary)
                                    Text(t("input.scroll.pad_hint"))
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.sub)
                                    Spacer()
                                    Text("\(idx * 48) px")
                                        .font(M.Fonts.mono(10))
                                        .foregroundStyle(M.quiet)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(M.card, in: M.shape(9))
                            }
                        }
                        .padding(8)
                    }
                    .frame(height: 152)
                    .background(M.over, in: M.shape(12))

                    // Excluded apps (Games / 3D)
                    HStack(spacing: 8) {
                        Field(hint: t("input.scroll.exclude_hint"), value: $excludedAppInput, icon: "nosign")
                        Action("plus", t("input.scroll.exclude_add"), kind: .soft) {
                            let bid = excludedAppInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !bid.isEmpty else { return }
                            updatePointerSettings { cfg in
                                if !cfg.excludedBundleIDs.contains(bid) {
                                    cfg.excludedBundleIDs.append(bid)
                                }
                            }
                            excludedAppInput = ""
                        }
                    }

                    if !pointerSettings.excludedBundleIDs.isEmpty {
                        FlowChipLayout(spacing: 6, rowSpacing: 6) {
                            ForEach(pointerSettings.excludedBundleIDs, id: \.self) { bid in
                                HStack(spacing: 5) {
                                    Text(bid).font(M.Fonts.mono(10.5))
                                    Button {
                                        updatePointerSettings { $0.excludedBundleIDs.removeAll { $0 == bid } }
                                    } label: {
                                        Glyph("xmark", 9).foregroundStyle(M.sub)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(M.over, in: Capsule())
                            }
                        }
                    }
                }
            }
        }
    }

    private var perAppPointerProfilesCard: some View {
        let apps = runningRegularApps
        let excludedSet = Set(pointerSettings.excludedBundleIDs.map(PointerAppProfile.normalizeBundleID))

        return FlagshipSectionCard(
            title: t("input.profiles.card_title"),
            icon: "app.badge",
            tint: FlagshipPalette.indigo
        ) {
            StatusPill(
                label: L10n.tf("input.profiles.count", lang: appState.lang, pointerSettings.appProfiles.count),
                tone: .accent
            )
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Picker(t("input.ime.picker_app"), selection: $selectedProfileAppBundle) {
                        Text(t("input.ime.select_app")).tag("")
                        ForEach(apps, id: \.bundleID) { app in
                            Text(app.name).tag(app.bundleID)
                        }
                    }
                    .labelsHidden()
                    .frame(minWidth: 130, maxWidth: 180)
                    .onChange(of: selectedProfileAppBundle) { _, newValue in
                        if !newValue.isEmpty {
                            customProfileBundleInput = newValue
                        }
                    }

                    Field(hint: t("input.profiles.bundle_hint"), value: $customProfileBundleInput, icon: "app.dashed")

                    Action("plus", t("input.profiles.add"), kind: .primary) {
                        let raw = customProfileBundleInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        let bid = raw.isEmpty ? selectedProfileAppBundle : raw
                        guard !bid.isEmpty else { return }
                        let name = apps.first { $0.bundleID.caseInsensitiveCompare(bid) == .orderedSame }?.name ?? bid
                        let profile = PointerAppProfile(bundleID: bid, appName: name)
                        PointerInertiaEngine.shared.upsertAppProfile(profile)
                        pointerSettings = PointerInertiaEngine.shared.currentSettings()
                        if let added = pointerSettings.appProfiles.first(where: { $0.normalizedBundleID == profile.normalizedBundleID }) {
                            editingProfileID = added.id
                        }
                        customProfileBundleInput = ""
                        selectedProfileAppBundle = ""
                    }
                }

                if pointerSettings.appProfiles.isEmpty {
                    FlagshipEmptyState(
                        icon: "computermouse",
                        title: t("input.profiles.empty_title"),
                        subtitle: t("input.profiles.empty_sub")
                    )
                } else {
                    VStack(spacing: 8) {
                        ForEach(pointerSettings.appProfiles) { profile in
                            let isEditing = editingProfileID == profile.id
                            let isExcludedConflict = excludedSet.contains(profile.normalizedBundleID)

                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 10) {
                                    AppGlyph(bundle: profile.bundleID, size: 20)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(profile.appName.isEmpty ? profile.bundleID : profile.appName)
                                            .font(M.Fonts.body)
                                            .fontWeight(.medium)
                                            .foregroundStyle(M.ink)
                                            .lineLimit(1)
                                        Text(profile.bundleID)
                                            .font(M.Fonts.mono(10.5))
                                            .foregroundStyle(M.sub)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 6)

                                    if isExcludedConflict {
                                        StatusPill(label: t("input.profiles.excluded_priority"), tone: .warn)
                                    } else {
                                        StatusPill(
                                            label: profile.overrideCount > 0
                                                ? L10n.tf("input.profiles.overrides_count", lang: appState.lang, profile.overrideCount)
                                                : t("input.profiles.inheriting_all"),
                                            tone: profile.overrideCount > 0 ? .accent : .neutral
                                        )
                                    }

                                    Action(
                                        isEditing ? "checkmark" : "slider.horizontal.3",
                                        isEditing ? t("input.profiles.done") : t("input.profiles.edit"),
                                        kind: isEditing ? .selected : .soft
                                    ) {
                                        editingProfileID = isEditing ? nil : profile.id
                                    }

                                    Button {
                                        var updated = profile
                                        updated.enabled.toggle()
                                        upsertPointerProfile(updated)
                                    } label: {
                                        ModivSwitch(isOn: profile.enabled)
                                    }
                                    .buttonStyle(.plain)

                                    Tool("trash", t("input.ime.delete"), side: 24) {
                                        if editingProfileID == profile.id {
                                            editingProfileID = nil
                                        }
                                        PointerInertiaEngine.shared.deleteAppProfile(id: profile.id)
                                        pointerSettings = PointerInertiaEngine.shared.currentSettings()
                                    }
                                }

                                if isEditing {
                                    profileOverrideEditor(for: profile)
                                }
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                            .background(M.over, in: M.shape(11))
                        }
                    }
                }
            }
        }
    }

    private func profileOverrideEditor(for profile: PointerAppProfile) -> some View {
        let effectiveSmooth = profile.smoothScrollEnabled ?? pointerSettings.smoothScrollEnabled

        return VStack(alignment: .leading, spacing: 8) {
            triStateOverrideRow(
                title: t("input.profiles.vertical_reverse"),
                value: profile.reverseExternalMouseWheel
            ) { newVal in
                var updated = profile
                updated.reverseExternalMouseWheel = newVal
                upsertPointerProfile(updated)
            }

            triStateOverrideRow(
                title: t("input.profiles.horizontal_reverse"),
                value: profile.reverseHorizontalWheel
            ) { newVal in
                var updated = profile
                updated.reverseHorizontalWheel = newVal
                upsertPointerProfile(updated)
            }

            triStateOverrideRow(
                title: t("input.profiles.smooth_scroll"),
                value: profile.smoothScrollEnabled
            ) { newVal in
                var updated = profile
                updated.smoothScrollEnabled = newVal
                upsertPointerProfile(updated)
            }

            if effectiveSmooth {
                optionalSliderOverrideRow(
                    title: t("input.profiles.custom_step"),
                    value: profile.smoothStepPx,
                    fallback: pointerSettings.smoothStepPx,
                    range: 14...80,
                    step: 2,
                    format: { "\(Int($0.rounded())) px" }
                ) { newVal in
                    var updated = profile
                    updated.smoothStepPx = newVal
                    upsertPointerProfile(updated)
                }

                optionalSliderOverrideRow(
                    title: t("input.profiles.custom_friction"),
                    value: profile.smoothFriction,
                    fallback: pointerSettings.smoothFriction,
                    range: 0.80...0.96,
                    step: 0.01,
                    format: { String(format: "%.2f", $0) }
                ) { newVal in
                    var updated = profile
                    updated.smoothFriction = newVal
                    upsertPointerProfile(updated)
                }

                optionalSliderOverrideRow(
                    title: t("input.profiles.custom_speed"),
                    value: profile.smoothSpeedMultiplier,
                    fallback: pointerSettings.smoothSpeedMultiplier,
                    range: 0.5...2.5,
                    step: 0.05,
                    format: { String(format: "%.2fx", $0) }
                ) { newVal in
                    var updated = profile
                    updated.smoothSpeedMultiplier = newVal
                    upsertPointerProfile(updated)
                }
            }

            optionalSideButtonRow(
                title: t("input.buttons.button4"),
                value: profile.button4Action
            ) { newVal in
                var updated = profile
                updated.button4Action = newVal
                upsertPointerProfile(updated)
            }

            optionalSideButtonRow(
                title: t("input.buttons.button5"),
                value: profile.button5Action
            ) { newVal in
                var updated = profile
                updated.button5Action = newVal
                upsertPointerProfile(updated)
            }

            optionalSideButtonRow(
                title: t("input.buttons.middle"),
                value: profile.middleButtonAction
            ) { newVal in
                var updated = profile
                updated.middleButtonAction = newVal
                upsertPointerProfile(updated)
            }

            triStateOverrideRow(
                title: t("input.profiles.drag_scroll"),
                value: profile.dragScrollEnabled
            ) { newVal in
                var updated = profile
                updated.dragScrollEnabled = newVal
                upsertPointerProfile(updated)
            }

            HStack {
                Spacer()
                Action("arrow.counterclockwise", t("input.profiles.reset"), kind: .soft) {
                    var cleared = profile
                    cleared.reverseExternalMouseWheel = nil
                    cleared.reverseHorizontalWheel = nil
                    cleared.smoothScrollEnabled = nil
                    cleared.smoothStepPx = nil
                    cleared.smoothFriction = nil
                    cleared.smoothSpeedMultiplier = nil
                    cleared.button4Action = nil
                    cleared.button5Action = nil
                    cleared.middleButtonAction = nil
                    cleared.dragScrollEnabled = nil
                    cleared.dragScrollTrigger = nil
                    cleared.dragScrollSpeed = nil
                    cleared.dragScrollNatural = nil
                    cleared.clickThroughActions = nil
                    upsertPointerProfile(cleared)
                }
            }
        }
        .padding(10)
        .background(M.card, in: M.shape(10))
    }

    private func triStateOverrideRow(
        title: String,
        value: Bool?,
        onChange: @escaping (Bool?) -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(M.Fonts.caption)
                .foregroundStyle(M.ink)
            Spacer()
            Picker(title, selection: Binding(
                get: { TriStateOverride(boolValue: value) },
                set: { onChange($0.boolValue) }
            )) {
                Text(t("input.profiles.inherit")).tag(TriStateOverride.inherit)
                Text(t("input.profiles.opt_on")).tag(TriStateOverride.on)
                Text(t("input.profiles.opt_off")).tag(TriStateOverride.off)
            }
            .labelsHidden()
            .frame(width: 170)
        }
    }

    private func optionalSliderOverrideRow(
        title: String,
        value: Double?,
        fallback: Double,
        range: ClosedRange<Double>,
        step: Double,
        format: @escaping (Double) -> String,
        onChange: @escaping (Double?) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(title)
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.ink)
                Spacer()
                Text(value.map(format) ?? t("input.profiles.inherit"))
                    .font(M.Fonts.mono(11))
                    .foregroundStyle(value == nil ? M.sub : M.accent)
                Button {
                    onChange(value == nil ? fallback : nil)
                } label: {
                    ModivSwitch(isOn: value != nil)
                }
                .buttonStyle(.plain)
            }
            if let current = value {
                Slider(
                    value: Binding(
                        get: { current },
                        set: { onChange($0) }
                    ),
                    in: range,
                    step: step
                )
                .tint(FlagshipPalette.indigo)
            }
        }
    }

    private func optionalSideButtonRow(
        title: String,
        value: SideButtonAction?,
        onChange: @escaping (SideButtonAction?) -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(M.Fonts.caption)
                .foregroundStyle(M.ink)
            Spacer()
            Picker(title, selection: Binding(
                get: { value?.rawValue ?? "__inherit__" },
                set: { raw in
                    if raw == "__inherit__" {
                        onChange(nil)
                    } else {
                        onChange(SideButtonAction(rawValue: raw))
                    }
                }
            )) {
                Text(t("input.profiles.inherit")).tag("__inherit__")
                ForEach(SideButtonAction.allCases) { act in
                    Text(t(act.l10nKey)).tag(act.rawValue)
                }
            }
            .labelsHidden()
            .frame(width: 190)
        }
    }

    // MARK: - Tab 3: Side Button Gestures & IOHIDManager External Mouse Profiles

    private var buttonsHIDTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: t("input.buttons.card_title"),
                icon: "computermouse",
                tint: FlagshipPalette.primary
            ) {
                VStack(spacing: 10) {
                    sideButtonPickerRow(
                        icon: "arrow.backward.circle",
                        title: t("input.buttons.button4"),
                        selection: Binding(
                            get: { pointerSettings.button4Action },
                            set: { v in updatePointerSettings { $0.button4Action = v } }
                        )
                    )
                    sideButtonPickerRow(
                        icon: "arrow.forward.circle",
                        title: t("input.buttons.button5"),
                        selection: Binding(
                            get: { pointerSettings.button5Action },
                            set: { v in updatePointerSettings { $0.button5Action = v } }
                        )
                    )
                    sideButtonPickerRow(
                        icon: "circle.grid.2x2",
                        title: t("input.buttons.middle"),
                        selection: Binding(
                            get: { pointerSettings.middleButtonAction },
                            set: { v in updatePointerSettings { $0.middleButtonAction = v } }
                        )
                    )

                    FlagshipToggleRow(
                        icon: "scope",
                        tint: FlagshipPalette.indigo,
                        title: t("input.buttons.accel_title"),
                        subtitle: t("input.buttons.accel_sub"),
                        isOn: Binding(
                            get: { pointerSettings.disablePointerAcceleration },
                            set: { v in updatePointerSettings { $0.disablePointerAcceleration = v } }
                        )
                    )

                    FlagshipToggleRow(
                        icon: "capslock.fill",
                        tint: FlagshipPalette.cyan,
                        title: t("input.buttons.capslock_title"),
                        subtitle: t("input.buttons.capslock_sub"),
                        isOn: Binding(
                            get: { pointerSettings.capsLockFastTrack },
                            set: { v in updatePointerSettings { $0.capsLockFastTrack = v } }
                        )
                    )
                }
            }

            FlagshipSectionCard(
                title: t("input.click_through.card_title"),
                icon: "arrow.uturn.right.circle",
                tint: FlagshipPalette.indigo
            ) {
                StatusPill(
                    label: L10n.tf("input.click_through.enabled_count", lang: appState.lang, pointerSettings.clickThroughActions.count),
                    tone: pointerSettings.clickThroughActions.isEmpty ? .neutral : .accent
                )
            } content: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(t("input.click_through.desc"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)

                    ForEach(SideButtonAction.allCases.filter { $0 != .none }) { act in
                        HStack(spacing: 10) {
                            Text(t(act.l10nKey))
                                .font(M.Fonts.body)
                                .foregroundStyle(M.ink)
                            Spacer()
                            Button {
                                updatePointerSettings { cfg in
                                    if cfg.clickThroughActions.contains(act) {
                                        cfg.clickThroughActions.remove(act)
                                    } else {
                                        cfg.clickThroughActions.insert(act)
                                    }
                                }
                            } label: {
                                ModivSwitch(isOn: pointerSettings.clickThroughActions.contains(act))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(t(act.l10nKey))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(M.over, in: M.shape(10))
                    }
                }
            }

            FlagshipSectionCard(
                title: t("input.hid.card_title"),
                icon: "cable.connector.horizontal",
                tint: FlagshipPalette.secondary
            ) {
                Tool("arrow.clockwise", t("input.hid.rescan"), side: 26) {
                    hidMice = PointerInertiaEngine.shared.connectedHIDMice()
                }
            } content: {
                if hidMice.isEmpty {
                    FlagshipEmptyState(
                        icon: "computermouse",
                        title: t("input.hid.empty_title"),
                        subtitle: t("input.hid.empty_sub")
                    )
                } else {
                    VStack(spacing: 6) {
                        ForEach(hidMice) { dev in
                            HStack(spacing: 10) {
                                Glyph(dev.isBuiltInTrackpad ? "rectangle.and.hand.point.up.left" : "computermouse.fill", 15)
                                    .foregroundStyle(dev.isBuiltInTrackpad ? M.sub : FlagshipPalette.primary)
                                    .frame(width: 30, height: 30)
                                    .background(M.over, in: M.shape(8))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(dev.productName).font(M.Fonts.body).fontWeight(.medium)
                                    Text(dev.manufacturer).font(M.Fonts.caption).foregroundStyle(M.sub)
                                }
                                Spacer()
                                Text(dev.id)
                                    .font(M.Fonts.mono(11))
                                    .foregroundStyle(M.sub)
                                StatusPill(
                                    label: dev.isBuiltInTrackpad
                                        ? t("input.hid.trackpad_kept")
                                        : t("input.hid.external_profile"),
                                    tone: dev.isBuiltInTrackpad ? .neutral : .ok
                                )
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(M.over, in: M.shape(11))
                        }
                    }
                }
            }
        }
    }

    private func sideButtonPickerRow(
        icon: String,
        title: String,
        selection: Binding<SideButtonAction>
    ) -> some View {
        HStack(spacing: 10) {
            Glyph(icon, 14)
                .foregroundStyle(FlagshipPalette.primary)
                .frame(width: 28, height: 28)
                .background(FlagshipPalette.primary.opacity(0.14), in: M.shape(8))
            Text(title)
                .font(M.Fonts.body)
                .fontWeight(.medium)
                .foregroundStyle(M.ink)
            Spacer()
            Picker(title, selection: selection) {
                ForEach(SideButtonAction.allCases) { act in
                    Text(t(act.l10nKey)).tag(act)
                }
            }
            .labelsHidden()
            .frame(width: 190)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(M.over, in: M.shape(11))
    }

    // MARK: - Helpers

    private func refreshAll() {
        refreshPermissions()
        sources = InputSourceBroker.shared.listKeyboardInputSources()
        currentSourceID = InputSourceBroker.shared.currentInputSourceID()
        if selectedAppSourceID.isEmpty { selectedAppSourceID = sources.first?.id ?? "" }
        if selectedURLSourceID.isEmpty { selectedURLSourceID = sources.first?.id ?? "" }
        imeSettings = InputSourceBroker.shared.currentSettings()
        appRules = InputSourceBroker.shared.appRulesSnapshot()
        urlRules = InputSourceBroker.shared.urlRulesSnapshot()
        pointerSettings = PointerInertiaEngine.shared.currentSettings()
        hidMice = PointerInertiaEngine.shared.connectedHIDMice()
    }

    private func refreshPermissions() {
        axTrusted = PermissionCenter.shared.isGranted(.accessibility)
        inputTrusted = PermissionCenter.shared.isGranted(.inputMonitoring)
        GlobalEventTapHub.shared.restartTapIfNeeded()
    }

    private func updateIMESettings(_ mutate: (inout InputAutomationSettings) -> Void) {
        InputSourceBroker.shared.updateSettings(mutate)
        imeSettings = InputSourceBroker.shared.currentSettings()
    }

    private func updatePointerSettings(_ mutate: (inout PointerSettings) -> Void) {
        PointerInertiaEngine.shared.updateSettings(mutate)
        pointerSettings = PointerInertiaEngine.shared.currentSettings()
    }

    private func upsertPointerProfile(_ profile: PointerAppProfile) {
        PointerInertiaEngine.shared.upsertAppProfile(profile)
        pointerSettings = PointerInertiaEngine.shared.currentSettings()
    }

    private func applyRecommendedDevRules() {
        let abc = sources.first { !InputSourceBroker.badgeSymbol(for: $0.id, localizedName: $0.localizedName).isKorean } ?? sources.first
        let kor = sources.first { InputSourceBroker.badgeSymbol(for: $0.id, localizedName: $0.localizedName).isKorean }

        if let abc {
            let devApps: [(String, String)] = [
                ("com.apple.Terminal", "Terminal"),
                ("com.apple.dt.Xcode", "Xcode"),
                ("com.microsoft.VSCode", "VS Code"),
                ("com.todesktop.230313mzl4w4u92", "Cursor")
            ]
            for (bid, name) in devApps {
                InputSourceBroker.shared.upsertAppRule(AppInputRule(
                    bundleID: bid,
                    appName: name,
                    inputSourceID: abc.id,
                    inputSourceName: abc.localizedName
                ))
            }
            InputSourceBroker.shared.upsertURLRule(URLInputRule(
                domainPattern: "github.com",
                inputSourceID: abc.id,
                inputSourceName: abc.localizedName
            ))
        }
        if let kor {
            InputSourceBroker.shared.upsertAppRule(AppInputRule(
                bundleID: "com.kakao.KakaoTalkMac",
                appName: "KakaoTalk",
                inputSourceID: kor.id,
                inputSourceName: kor.localizedName
            ))
            InputSourceBroker.shared.upsertURLRule(URLInputRule(
                domainPattern: "naver.com",
                inputSourceID: kor.id,
                inputSourceName: kor.localizedName
            ))
        }
        appRules = InputSourceBroker.shared.appRulesSnapshot()
        urlRules = InputSourceBroker.shared.urlRulesSnapshot()
        appState.showToast(t("input.ime.dev_presets_toast"))
    }
}

// MARK: - InputPopoverCompactView (376x590)

struct InputPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @State private var sources: [InputSourceEntry] = InputSourceBroker.shared.listKeyboardInputSources()
    @State private var currentID: String = InputSourceBroker.shared.currentInputSourceID()
    @State private var imeSettings: InputAutomationSettings = InputSourceBroker.shared.currentSettings()
    @State private var pointerSettings: PointerSettings = PointerInertiaEngine.shared.currentSettings()

    private func t(_ key: String) -> String { L10n.t(key, lang: appState.lang) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("input.popover.sources_title"))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)

            FlowChipLayout(spacing: 6, rowSpacing: 6) {
                ForEach(sources) { src in
                    let active = src.id == currentID
                    let b = InputSourceBroker.badgeSymbol(for: src.id, localizedName: src.localizedName)
                    Button {
                        _ = InputSourceBroker.shared.selectInputSource(id: src.id)
                        currentID = InputSourceBroker.shared.currentInputSourceID()
                        InputSourceBroker.shared.emitBadgeForCurrentInput(appName: "Modiv")
                    } label: {
                        HStack(spacing: 5) {
                            Text(b.symbol).font(M.Fonts.small)
                            Text(src.localizedName).font(M.Fonts.caption).lineLimit(1)
                        }
                        .foregroundStyle(active ? M.selectedInk : M.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(active ? M.selectedRow : M.over, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            FlagshipToggleRow(
                icon: "bubble.left.fill",
                tint: FlagshipPalette.cyan,
                title: t("input.popover.caret_badge"),
                isOn: Binding(
                    get: { imeSettings.caretBadgeEnabled },
                    set: { v in
                        InputSourceBroker.shared.updateSettings { $0.caretBadgeEnabled = v }
                        imeSettings = InputSourceBroker.shared.currentSettings()
                    }
                )
            )

            FlagshipToggleRow(
                icon: "computermouse.fill",
                tint: FlagshipPalette.primary,
                title: t("input.popover.reverse_wheel"),
                isOn: Binding(
                    get: { pointerSettings.reverseExternalMouseWheel },
                    set: { v in
                        PointerInertiaEngine.shared.updateSettings { $0.reverseExternalMouseWheel = v }
                        pointerSettings = PointerInertiaEngine.shared.currentSettings()
                    }
                )
            )

            FlagshipToggleRow(
                icon: "waveform.path",
                tint: FlagshipPalette.indigo,
                title: t("input.popover.smooth_scroll"),
                isOn: Binding(
                    get: { pointerSettings.smoothScrollEnabled },
                    set: { v in
                        PointerInertiaEngine.shared.updateSettings { $0.smoothScrollEnabled = v }
                        pointerSettings = PointerInertiaEngine.shared.currentSettings()
                    }
                )
            )

            Spacer(minLength: 2)

            Action("character.cursor.ibeam", t("input.popover.test_badge"), kind: .selected, expand: true) {
                InputSourceBroker.shared.emitBadgeForCurrentInput(appName: "Modiv")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(M.cell, in: M.shape(16))
        .onAppear {
            sources = InputSourceBroker.shared.listKeyboardInputSources()
            currentID = InputSourceBroker.shared.currentInputSourceID()
            imeSettings = InputSourceBroker.shared.currentSettings()
            pointerSettings = PointerInertiaEngine.shared.currentSettings()
        }
    }
}
