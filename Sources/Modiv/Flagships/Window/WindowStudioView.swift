import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - WindowFlagshipModule (FlagshipStudioModule Contract)

@MainActor
public struct WindowFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.windowID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(WindowStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(WindowPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let count = WindowBroker.shared.listWindows().count
        let gap = Int(WindowBroker.shared.windowGapPx.rounded())
        return "Win \(count) · \(gap)px"
    }

    public func estimatedMemoryBytes() -> UInt64 {
        WindowBroker.shared.estimatedMemoryBytes() + WindowSwitcherEngine.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        let vault = host.vault
        let pid = Self.pluginID

        if let gapStr = try? vault.getKV(pluginID: pid, key: "window_gap_px"), let gap = Double(gapStr) {
            WindowBroker.shared.windowGapPx = gap
        }
        if let wsJSON = try? vault.getKV(pluginID: pid, key: "workspaces_json") {
            let dropped = WindowBroker.shared.loadWorkspacesJSON(wsJSON)
            if dropped > 0 {
                try? vault.setKV(pluginID: pid, key: ResilientPersistenceGuard.backupKVKey(for: "workspaces_json"), value: wsJSON)
            }
        }
        if let rulesJSON = try? vault.getKV(pluginID: pid, key: "app_rules_json") {
            let dropped = WindowBroker.shared.loadAppRulesJSON(rulesJSON)
            if dropped > 0 {
                try? vault.setKV(pluginID: pid, key: ResilientPersistenceGuard.backupKVKey(for: "app_rules_json"), value: rulesJSON)
            }
        }
        if let swJSON = try? vault.getKV(pluginID: pid, key: "switcher_settings_json") {
            WindowSwitcherEngine.shared.importSettingsJSON(swJSON)
        }
        if let todoJSON = try? vault.getKV(pluginID: pid, key: "todo_mode_config_json") {
            WindowBroker.shared.loadTodoConfigJSON(todoJSON)
        }

        WindowBroker.shared.onPersistGap = { gap in
            try? vault.setKV(pluginID: pid, key: "window_gap_px", value: String(format: "%.0f", gap))
        }
        WindowBroker.shared.onPersistWorkspaces = { json in
            try? vault.setKV(pluginID: pid, key: "workspaces_json", value: json)
        }
        WindowBroker.shared.onPersistAppRules = { json in
            try? vault.setKV(pluginID: pid, key: "app_rules_json", value: json)
        }
        WindowBroker.shared.onPersistStashed = { json in
            try? vault.setKV(pluginID: pid, key: "stashed_windows_json", value: json)
        }
        WindowBroker.shared.onPersistTodoConfig = { json in
            try? vault.setKV(pluginID: pid, key: "todo_mode_config_json", value: json)
        }
        WindowBroker.shared.recoverStashedWindowsOnce {
            try? vault.getKV(pluginID: pid, key: "stashed_windows_json")
        }
        WindowSwitcherEngine.shared.onPersistSettings = { json in
            try? vault.setKV(pluginID: pid, key: "switcher_settings_json", value: json)
        }

        WindowSwitcherEngine.shared.onAltTabRequested = { backward in
            Task { @MainActor in
                WindowOverlayController.shared.showAltTabSwitcher(
                    lang: host.language.resolved(),
                    backward: backward,
                    fromOptionTab: true
                )
            }
        }
        WindowSwitcherEngine.shared.onAltTabOptionReleased = {
            Task { @MainActor in
                WindowOverlayController.shared.handleOptionReleased()
            }
        }
        WindowSwitcherEngine.shared.onLoopSessionUpdated = { origin, cursor, res in
            Task { @MainActor in
                WindowOverlayController.shared.updateLoopRadial(origin: origin, cursor: cursor, resolution: res, lang: host.language.resolved())
            }
        }
        WindowSwitcherEngine.shared.onLoopSessionCommitted = { preset in
            Task { @MainActor in
                WindowOverlayController.shared.commitLoopPreset(preset)
            }
        }
        WindowSwitcherEngine.shared.onDragSnapPreviewChanged = { displayIndex, preset in
            Task { @MainActor in
                WindowOverlayController.shared.updateDragSnapPreview(
                    displayIndex: displayIndex,
                    preset: preset,
                    lang: host.language.resolved()
                )
            }
        }
        WindowSwitcherEngine.shared.onDragSnapCommitted = { pid, preset, displayIndex in
            Task { @MainActor in
                WindowOverlayController.shared.commitDragSnap(pid: pid, preset: preset, displayIndex: displayIndex)
            }
        }
        WindowSwitcherEngine.shared.onGlobalShortcutExecuted = { preset in
            Task { @MainActor in
                WindowOverlayController.shared.showSnapGhostPreview(
                    preset: preset,
                    lang: host.language.resolved(),
                    duration: 0.38
                )
            }
        }
        WindowSwitcherEngine.shared.onWindowThrowPreviewChanged = { origin, cursor, displayIndex, res in
            Task { @MainActor in
                WindowOverlayController.shared.updateWindowThrowPreview(
                    origin: origin,
                    cursor: cursor,
                    displayIndex: displayIndex,
                    resolution: res,
                    lang: host.language.resolved()
                )
            }
        }
        WindowSwitcherEngine.shared.onWindowThrowCommitted = { preset, displayIndex in
            Task { @MainActor in
                WindowOverlayController.shared.commitWindowThrow(preset: preset, displayIndex: displayIndex)
            }
        }
        WindowSwitcherEngine.shared.onWindowThrowCancelled = {
            Task { @MainActor in
                WindowOverlayController.shared.dismiss()
            }
        }
        WindowSwitcherEngine.shared.onTodoModeToggled = { _ in
            Task { @MainActor in
                // State is updated directly by WindowBroker; listeners can refresh via WindowBroker callbacks.
            }
        }

        WindowBroker.shared.startAppRuleObserver()
        let sw = WindowSwitcherEngine.shared.currentSettings()
        if sw.needsAnyEventTap {
            WindowSwitcherEngine.shared.startEventTap()
        }
    }

    public func suspend() {
        WindowSwitcherEngine.shared.stopEventTap()
        WindowBroker.shared.stopAppRuleObserver()
        WindowOverlayController.shared.dismiss()
        DemandDrivenScheduler.shared.unregister(owner: Self.pluginID)
    }

    public func teardown() {
        WindowSwitcherEngine.shared.teardown()
        WindowBroker.shared.teardown()
        WindowOverlayController.shared.dismiss()
    }
}

// MARK: - Studio Tabs

private enum WindowStudioTab: String, CaseIterable, Identifiable {
    case layouts
    case liveSwitcher
    case workspaces
    case appRules

    var id: String { rawValue }
}

// MARK: - WindowStudioView (Hub Full Studio)

struct WindowStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var selectedTab: WindowStudioTab = .layouts
    @State private var selectedCategory: WindowLayoutCategory = .halves
    @State private var gapPx: Double = WindowBroker.shared.windowGapPx
    @State private var windows: [LiveWindowCard] = []
    @State private var selectedTargetPID: Int32? = nil
    @State private var windowFilter: String = ""
    @State private var stashed: [StashedWindowRecord] = WindowBroker.shared.stashedWindowsSnapshot()
    @State private var workspaces: [WorkspaceSnapshot] = WindowBroker.shared.workspacesSnapshot()
    @State private var newWorkspaceName: String = ""
    @State private var appRules: [AppWindowRule] = WindowBroker.shared.appRulesSnapshot()
    @State private var selectedAppBundle: String = ""
    @State private var selectedRulePreset: String = "left_two_thirds"
    @State private var selectedRuleDisplay: Int = 0
    @State private var switcherSettings: WindowSwitcherSettings = WindowSwitcherEngine.shared.currentSettings()
    @State private var todoConfig: TodoModeConfig = WindowBroker.shared.todoConfigSnapshot()
    @State private var todoActive: Bool = WindowBroker.shared.isTodoModeActive()
    @State private var axTrusted: Bool = PermissionCenter.shared.isGranted(.accessibility)
    @State private var padResolution: LoopRadialResolution = LoopRadialResolution(preset: "maximize", angleDegrees: 0, distance: 0, isCenterZone: true)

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
                if !axTrusted {
                    FlagshipPermissionBanner(kind: .accessibility, lang: appState.lang) {
                        axTrusted = PermissionCenter.shared.isGranted(.accessibility)
                        GlobalEventTapHub.shared.restartTapIfNeeded()
                    }
                }

                topBar
                kpiStrip

                switch selectedTab {
                case .layouts:
                    layoutsTab
                case .liveSwitcher:
                    liveSwitcherTab
                case .workspaces:
                    workspacesTab
                case .appRules:
                    appRulesTab
                }
            }
            .padding(.bottom, 16)
        }
        .onAppear {
            refreshAll()
            DemandDrivenScheduler.shared.setActiveForegroundOwner(FlagshipCatalog.windowID)
        }
        .onDisappear {
            if DemandDrivenScheduler.shared.currentForegroundOwner() == FlagshipCatalog.windowID {
                DemandDrivenScheduler.shared.setActiveForegroundOwner(nil)
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            FlagshipTabBar(items: WindowStudioTab.allCases, selection: $selectedTab) { tab in
                switch tab {
                case .layouts: return L10n.t("window.tab.layouts", lang: appState.lang)
                case .liveSwitcher: return L10n.t("window.tab.live_switcher", lang: appState.lang)
                case .workspaces: return L10n.t("window.tab.workspaces", lang: appState.lang)
                case .appRules: return L10n.t("window.tab.app_rules", lang: appState.lang)
                }
            }
            Spacer(minLength: 6)
            Action("rectangle.stack.fill", L10n.t("window.open_alttab", lang: appState.lang), kind: .primary) {
                WindowOverlayController.shared.showAltTabSwitcher(lang: appState.lang)
            }
        }
    }

    private var kpiStrip: some View {
        let cols = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: isCompact ? 1 : 3)
        return LazyVGrid(columns: cols, spacing: 10) {
            FlagshipKPITile(
                icon: "macwindow",
                tint: FlagshipPalette.cyan,
                title: L10n.t("window.kpi.open_screens", lang: appState.lang),
                value: "\(windows.count) / \(NSScreen.screens.count)",
                subtitle: L10n.tf("window.kpi.stashed", lang: appState.lang, stashed.count)
            )
            FlagshipKPITile(
                icon: "square.grid.3x2.fill",
                tint: FlagshipPalette.primary,
                title: L10n.t("window.kpi.gap", lang: appState.lang),
                value: "\(Int(gapPx.rounded())) px",
                subtitle: L10n.t("window.kpi.gap_sub", lang: appState.lang)
            )
            FlagshipKPITile(
                icon: "square.stack.3d.up.fill",
                tint: FlagshipPalette.indigo,
                title: L10n.t("window.kpi.ws_rules", lang: appState.lang),
                value: "\(workspaces.count) · \(appRules.count)",
                subtitle: switcherSettings.dragToEdgeEnabled
                    ? L10n.t("window.kpi.auto_active", lang: appState.lang)
                    : L10n.t("window.kpi.manual_mode", lang: appState.lang)
            )
        }
    }

    // MARK: - Tab 1: 22-Layout Visual Grid + Stash + Monitor + Loop Radial Lab

    private var layoutsTab: some View {
        let filteredPresets = WindowBroker.layoutCatalog.filter { $0.category == selectedCategory }
        let gridCols = [GridItem(.adaptive(minimum: isCompact ? 120 : 138), spacing: 10)]

        return VStack(alignment: .leading, spacing: 14) {
            // 앱에 안 들어가도 백그라운드에서 바로 동작하는 Rectangle급 자동 스냅 제어 바
            FlagshipSectionCard(
                title: L10n.t("window.auto.title", lang: appState.lang),
                icon: "rectangle.split.2x2.fill",
                tint: FlagshipPalette.primary
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    FlagshipToggleRow(
                        icon: "hand.draw.fill",
                        tint: FlagshipPalette.cyan,
                        title: L10n.t("window.auto.drag_title", lang: appState.lang),
                        subtitle: L10n.t("window.auto.drag_sub", lang: appState.lang),
                        isOn: Binding(
                            get: { switcherSettings.dragToEdgeEnabled },
                            set: { v in
                                WindowSwitcherEngine.shared.updateSettings { $0.dragToEdgeEnabled = v }
                                switcherSettings = WindowSwitcherEngine.shared.currentSettings()
                            }
                        )
                    )
                    if switcherSettings.dragToEdgeEnabled {
                        FlagshipSliderRow(
                            icon: "timer",
                            tint: FlagshipPalette.cyan,
                            title: L10n.t("window.auto.dwell_title", lang: appState.lang),
                            valueLabel: switcherSettings.dragSnapDelayMs == 0
                                ? L10n.t("window.auto.dwell_instant", lang: appState.lang)
                                : "\(switcherSettings.dragSnapDelayMs) ms",
                            value: Binding(
                                get: { Double(switcherSettings.dragSnapDelayMs) },
                                set: { v in
                                    let ms = Int((v / 20.0).rounded() * 20.0)
                                    WindowSwitcherEngine.shared.updateSettings { $0.dragSnapDelayMs = ms }
                                    switcherSettings = WindowSwitcherEngine.shared.currentSettings()
                                }
                            ),
                            range: 0...600,
                            step: 20
                        )
                        FlagshipToggleRow(
                            icon: "arrow.up.to.line",
                            tint: FlagshipPalette.amber,
                            title: L10n.t("window.auto.top_max_title", lang: appState.lang),
                            subtitle: L10n.t("window.auto.top_max_sub", lang: appState.lang),
                            isOn: Binding(
                                get: { switcherSettings.topEdgeMaximizeEnabled },
                                set: { v in
                                    WindowSwitcherEngine.shared.updateSettings { $0.topEdgeMaximizeEnabled = v }
                                    switcherSettings = WindowSwitcherEngine.shared.currentSettings()
                                }
                            )
                        )
                    }
                    FlagshipToggleRow(
                        icon: "keyboard.fill",
                        tint: FlagshipPalette.indigo,
                        title: L10n.t("window.auto.shortcuts_title", lang: appState.lang),
                        subtitle: L10n.t("window.auto.shortcuts_sub", lang: appState.lang),
                        isOn: Binding(
                            get: { switcherSettings.globalShortcutsEnabled },
                            set: { v in
                                WindowSwitcherEngine.shared.updateSettings { $0.globalShortcutsEnabled = v }
                                switcherSettings = WindowSwitcherEngine.shared.currentSettings()
                            }
                        )
                    )
                    FlagshipToggleRow(
                        icon: "arrow.uturn.backward.circle.fill",
                        tint: M.accent,
                        title: L10n.t("window.auto.unsnap_title", lang: appState.lang),
                        subtitle: L10n.t("window.auto.unsnap_sub", lang: appState.lang),
                        isOn: Binding(
                            get: { switcherSettings.unsnapOnDrag },
                            set: { v in
                                WindowSwitcherEngine.shared.updateSettings { $0.unsnapOnDrag = v }
                                switcherSettings = WindowSwitcherEngine.shared.currentSettings()
                            }
                        )
                    )
                }
            }

            // Todo Mode (Pinned Sidebar + Remaining Area Snap, Default OFF)
            todoModeCard

            // Target window + Monitor Move + Edge Stash strip
            FlagshipSectionCard(
                title: L10n.t("window.target.title", lang: appState.lang),
                icon: "arrow.left.and.right.square",
                tint: FlagshipPalette.cyan
            ) {
                Tool("arrow.clockwise", L10n.t("window.target.refresh", lang: appState.lang), side: 26) {
                    refreshAll()
                }
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    if !windows.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(windows.prefix(10)) { win in
                                    let active = selectedTargetPID == win.pid
                                    Button {
                                        selectedTargetPID = win.pid
                                    } label: {
                                        HStack(spacing: 6) {
                                            AppGlyph(bundle: win.bundleID, size: 15)
                                            Text(win.appName)
                                                .font(M.Fonts.small)
                                                .lineLimit(1)
                                        }
                                        .foregroundStyle(active ? M.selectedInk : M.ink)
                                        .padding(.horizontal, 10)
                                        .frame(height: 28)
                                        .background(active ? M.selectedRow : M.over, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    FlowChipLayout(spacing: 8, rowSpacing: 8) {
                        Action("display.and.arrow.down", L10n.t("window.target.prev_display", lang: appState.lang), kind: .soft) {
                            applyMonitorMove(.previous)
                        }
                        Action("display.and.arrow.down", L10n.t("window.target.next_display", lang: appState.lang), kind: .soft) {
                            applyMonitorMove(.next)
                        }
                        Action("sidebar.left", L10n.t("window.target.stash_left", lang: appState.lang), kind: .soft) {
                            applyStash(.left)
                        }
                        Action("sidebar.right", L10n.t("window.target.stash_right", lang: appState.lang), kind: .soft) {
                            applyStash(.right)
                        }
                        if !stashed.isEmpty {
                            Action("arrow.uturn.backward", L10n.tf("window.target.unstash_all", lang: appState.lang, stashed.count), kind: .selected) {
                                WindowBroker.shared.unstashAll()
                                refreshAll()
                            }
                        }
                    }

                    if !stashed.isEmpty {
                        VStack(spacing: 6) {
                            ForEach(stashed) { rec in
                                HStack(spacing: 8) {
                                    Glyph(rec.edge == .left ? "sidebar.left" : "sidebar.right", 12)
                                        .foregroundStyle(FlagshipPalette.cyan)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(rec.appName)
                                            .font(M.Fonts.small)
                                            .foregroundStyle(M.ink)
                                            .lineLimit(1)
                                        Text(L10n.t(rec.edge == .left ? "window.stash.edge_left" : "window.stash.edge_right", lang: appState.lang))
                                            .font(M.Fonts.caption)
                                            .foregroundStyle(M.sub)
                                    }
                                    Spacer(minLength: 4)
                                    if let reason = rec.lastFailureReason {
                                        StatusPill(label: stashFailureLabel(reason), tone: .accent)
                                    }
                                    Action("arrow.uturn.backward", L10n.t("window.stash.restore_one", lang: appState.lang), kind: .soft) {
                                        let ok = WindowBroker.shared.unstashWindow(id: rec.id)
                                        refreshAll()
                                        if !ok && WindowBroker.shared.stashedWindowsSnapshot().contains(where: { $0.id == rec.id }) {
                                            appState.showToast(L10n.t("window.stash.restore_failed_toast", lang: appState.lang))
                                        }
                                    }
                                    Tool("xmark", L10n.t("window.stash.dismiss", lang: appState.lang), side: 24) {
                                        WindowBroker.shared.dismissStashedWindow(id: rec.id)
                                        refreshAll()
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(M.over, in: M.shape(10))
                            }
                        }
                    }

                    FlagshipSliderRow(
                        icon: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                        tint: FlagshipPalette.primary,
                        title: L10n.t("window.target.gap_label", lang: appState.lang),
                        valueLabel: "\(Int(gapPx.rounded())) px",
                        value: Binding(
                            get: { gapPx },
                            set: { v in
                                gapPx = v
                                WindowBroker.shared.windowGapPx = v
                            }
                        ),
                        range: 0...32,
                        step: 2
                    )
                }
            }

            // 22-Preset Interactive Visual Layout Grid
            FlagshipSectionCard(
                title: L10n.t("window.grid.title", lang: appState.lang),
                icon: "square.grid.2x2.fill",
                tint: FlagshipPalette.primary
            ) {
                ModivSegmentedControl(items: WindowLayoutCategory.allCases, selection: $selectedCategory) { cat in
                    categoryTitle(cat)
                }
            } content: {
                LazyVGrid(columns: gridCols, spacing: 10) {
                    ForEach(filteredPresets) { spec in
                        layoutTile(spec)
                    }
                }
            }

            // Interactive Loop Radial Angle Lab
            FlagshipSectionCard(
                title: L10n.t("window.loop.title", lang: appState.lang),
                icon: "circle.dashed",
                tint: FlagshipPalette.indigo
            ) {
                StatusPill(
                    label: "\(padResolution.preset) · \(Int(padResolution.angleDegrees.rounded()))°",
                    tone: .accent
                )
            } content: {
                HStack(spacing: 18) {
                    LoopRadialWheelCanvas(resolution: padResolution, lang: appState.lang)
                        .frame(width: 172, height: 172)
                        .contentShape(Circle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { val in
                                    let center = CGPoint(x: 86, y: 86)
                                    padResolution = WindowSwitcherEngine.resolveRadialPreset(
                                        origin: center,
                                        cursor: val.location,
                                        deadZone: 24,
                                        extendedThirds: switcherSettings.extendedThirdsRing,
                                        outerThirdsRadius: 72,
                                        yDownCoordinate: true
                                    )
                                }
                                .onEnded { _ in
                                    WindowOverlayController.shared.showSnapGhostPreview(
                                        preset: padResolution.preset,
                                        lang: appState.lang
                                    )
                                }
                        )

                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.t("window.loop.desc", lang: appState.lang))
                            .font(M.Fonts.label)
                            .foregroundStyle(M.sub)

                        FlagshipMetricRow(
                            label: L10n.t("window.loop.preset", lang: appState.lang),
                            value: padResolution.preset,
                            icon: "rectangle.split.2x2",
                            tint: FlagshipPalette.indigo
                        )
                        FlagshipMetricRow(
                            label: L10n.t("window.loop.angle", lang: appState.lang),
                            value: "\(Int(padResolution.angleDegrees.rounded()))° · \(Int(padResolution.distance.rounded()))pt",
                            icon: "angle",
                            tint: FlagshipPalette.cyan
                        )

                        Action("sparkles", L10n.t("window.loop.preview", lang: appState.lang), kind: .selected) {
                            WindowOverlayController.shared.showSnapGhostPreview(
                                preset: padResolution.preset,
                                lang: appState.lang
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func layoutTile(_ spec: WindowLayoutPresetSpec) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Functional miniature screen diagram showing exact snap proportions
            GeometryReader { geo in
                let pad: CGFloat = 4
                let innerW = max(10, geo.size.width - pad * 2)
                let innerH = max(10, geo.size.height - pad * 2)
                let r = spec.normalizedRect
                ZStack(alignment: .topLeading) {
                    M.shape(8).fill(M.over)
                    M.shape(5)
                        .fill(FlagshipPalette.primary.opacity(0.84))
                        .frame(
                            width: max(8, innerW * r.width - 2),
                            height: max(8, innerH * r.height - 2)
                        )
                        .offset(
                            x: pad + innerW * r.minX + 1,
                            y: pad + innerH * r.minY + 1
                        )
                }
            }
            .frame(height: 56)

            HStack(spacing: 4) {
                Text(L10nWindowTables.presetTitle(for: spec.id, lang: appState.lang, fallback: spec.titleEn))
                    .font(M.Fonts.small)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(spec.shortcutHint)
                    .font(M.Fonts.mono(9.5))
                    .foregroundStyle(M.sub)
            }
        }
        .padding(10)
        .background(M.over.opacity(0.65), in: M.shape(13))
        .onTapGesture {
            applySnap(spec.id)
        }
        .contextMenu {
            Button(L10n.t("window.grid.preview_ghost", lang: appState.lang)) {
                WindowOverlayController.shared.showSnapGhostPreview(preset: spec.id, lang: appState.lang)
            }
        }
    }

    // MARK: - Tab 2: Live Open Windows & AltTab Settings

    private var liveSwitcherTab: some View {
        let filtered = WindowSwitcherEngine.fuzzyFilter(windows, query: windowFilter)

        return VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: L10n.t("window.switcher.title", lang: appState.lang),
                icon: "command",
                tint: FlagshipPalette.primary
            ) {
                VStack(spacing: 8) {
                    FlagshipToggleRow(
                        icon: "rectangle.stack",
                        tint: FlagshipPalette.primary,
                        title: L10n.t("window.switcher.alttab_title", lang: appState.lang),
                        subtitle: L10n.t("window.switcher.alttab_sub", lang: appState.lang),
                        isOn: Binding(
                            get: { switcherSettings.altTabEnabled },
                            set: { v in updateSwitcherSettings { $0.altTabEnabled = v } }
                        )
                    )
                    FlagshipToggleRow(
                        icon: "circle.dashed",
                        tint: FlagshipPalette.indigo,
                        title: L10n.t("window.switcher.loop_title", lang: appState.lang),
                        subtitle: L10n.t("window.switcher.loop_sub", lang: appState.lang),
                        isOn: Binding(
                            get: { switcherSettings.loopRadialEnabled },
                            set: { v in updateSwitcherSettings { $0.loopRadialEnabled = v } }
                        )
                    )
                    FlagshipToggleRow(
                        icon: "photo.on.rectangle",
                        tint: FlagshipPalette.cyan,
                        title: L10n.t("window.switcher.thumbs_title", lang: appState.lang),
                        subtitle: L10n.t("window.switcher.thumbs_sub", lang: appState.lang),
                        isOn: Binding(
                            get: { switcherSettings.liveThumbnailsEnabled },
                            set: { v in updateSwitcherSettings { $0.liveThumbnailsEnabled = v } }
                        )
                    )
                    FlagshipToggleRow(
                        icon: "arrow.up.and.down.and.arrow.left.and.right",
                        tint: FlagshipPalette.primary,
                        title: L10n.t("window.switcher.throw_title", lang: appState.lang),
                        subtitle: L10n.t("window.switcher.throw_sub", lang: appState.lang),
                        isOn: Binding(
                            get: { switcherSettings.windowThrowEnabled },
                            set: { v in updateSwitcherSettings { $0.windowThrowEnabled = v } }
                        )
                    )
                    if switcherSettings.windowThrowEnabled {
                        let conflicts = WindowThrowConflictChecker.conflicts(
                            for: switcherSettings.windowThrowTrigger,
                            settings: switcherSettings
                        )
                        HStack(spacing: 10) {
                            ModivSegmentedControl(
                                items: WindowThrowTrigger.allCases,
                                selection: Binding(
                                    get: { switcherSettings.windowThrowTrigger },
                                    set: { v in updateSwitcherSettings { $0.windowThrowTrigger = v } }
                                )
                            ) { trigger in
                                trigger.displaySymbols
                            }
                            ModivSegmentedControl(
                                items: WindowThrowDirectionCount.allCases,
                                selection: Binding(
                                    get: { switcherSettings.windowThrowDirections },
                                    set: { v in updateSwitcherSettings { $0.windowThrowDirections = v } }
                                )
                            ) { count in
                                L10n.t(count == .sixteen ? "window.switcher.throw_dir_16" : "window.switcher.throw_dir_8", lang: appState.lang)
                            }
                        }
                        if !conflicts.isEmpty {
                            StatusPill(
                                label: L10n.tf("window.switcher.throw_conflict_fmt", lang: appState.lang, conflicts.map(\.label).joined(separator: ", ")),
                                icon: "exclamationmark.triangle",
                                tone: .warn
                            )
                        }
                    }
                }
            }

            FlagshipSectionCard(
                title: L10n.tf("window.switcher.list_title", lang: appState.lang, filtered.count),
                icon: "macwindow.on.rectangle",
                tint: FlagshipPalette.cyan
            ) {
                Tool("arrow.clockwise", L10n.t("common.refresh", lang: appState.lang), side: 26) {
                    refreshAll()
                }
            } content: {
                VStack(spacing: 10) {
                    Field(hint: L10n.t("window.switcher.filter_hint", lang: appState.lang), value: $windowFilter)

                    if filtered.isEmpty {
                        FlagshipEmptyState(
                            icon: "macwindow",
                            title: L10n.t("window.switcher.empty_title", lang: appState.lang),
                            subtitle: L10n.t("window.switcher.empty_sub", lang: appState.lang)
                        )
                    } else {
                        VStack(spacing: 6) {
                            ForEach(filtered) { win in
                                HStack(spacing: 10) {
                                    AppGlyph(bundle: win.bundleID, size: 22)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(win.appName)
                                            .font(M.Fonts.body)
                                            .fontWeight(.medium)
                                            .foregroundStyle(M.ink)
                                            .lineLimit(1)
                                        Text(win.title)
                                            .font(M.Fonts.caption)
                                            .foregroundStyle(M.sub)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    Text(verbatim: "\(Int(win.frame.width))×\(Int(win.frame.height))")
                                        .font(M.Fonts.mono(10.5))
                                        .foregroundStyle(M.sub)
                                    Action("arrow.up.forward.app", L10n.t("window.switcher.focus", lang: appState.lang), kind: .selected) {
                                        _ = WindowBroker.shared.raiseWindow(pid: win.pid, windowTitle: win.title, targetFrame: win.frame)
                                    }
                                    Tool("rectangle.lefthalf.filled", L10n.t("window.switcher.left_half", lang: appState.lang), side: 26) {
                                        _ = WindowBroker.shared.snapWindow(pid: win.pid, preset: "left")
                                    }
                                    Tool("rectangle.righthalf.filled", L10n.t("window.switcher.right_half", lang: appState.lang), side: 26) {
                                        _ = WindowBroker.shared.snapWindow(pid: win.pid, preset: "right")
                                    }
                                    Tool("minus", L10n.t("window.switcher.minimize", lang: appState.lang), side: 26) {
                                        _ = WindowBroker.shared.minimizeWindow(pid: win.pid, windowTitle: win.title, targetFrame: win.frame)
                                        refreshAll()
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

    // MARK: - Tab 3: Multi-Monitor Workspace Snapshots

    private var workspacesTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: L10n.t("window.ws.title", lang: appState.lang),
                icon: "square.stack.3d.up.fill",
                tint: FlagshipPalette.primary
            ) {
                HStack(spacing: 8) {
                    Field(
                        hint: L10n.t("window.ws.name_hint", lang: appState.lang),
                        value: $newWorkspaceName,
                        icon: "tag"
                    )
                    Primary(title: L10n.t("window.ws.save_current", lang: appState.lang), icon: "camera.viewfinder") {
                        let name = newWorkspaceName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let snap = WindowBroker.shared.captureCurrentWorkspace(
                            name: name.isEmpty ? L10n.tf("window.ws.default_name", lang: appState.lang, workspaces.count + 1) : name
                        )
                        newWorkspaceName = ""
                        workspaces = WindowBroker.shared.workspacesSnapshot()
                        appState.showToast(L10n.tf("window.ws.saved_toast", lang: appState.lang, snap.name, snap.slots.count))
                    }
                }
            }

            if WindowBroker.shared.isWorkspacesDataCorrupt() {
                Text(L10n.t("window.ws.corrupt_notice", lang: appState.lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(FlagshipPalette.amber)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(M.over, in: M.shape(10))
            }

            if workspaces.isEmpty {
                FlagshipEmptyState(
                    icon: "macwindow.on.rectangle",
                    title: L10n.t("window.ws.empty_title", lang: appState.lang),
                    subtitle: L10n.t("window.ws.empty_sub", lang: appState.lang)
                )
            } else {
                VStack(spacing: 10) {
                    ForEach(workspaces) { snap in
                        FlagshipSectionCard(title: snap.name, icon: snap.iconSymbol, tint: FlagshipPalette.cyan) {
                            HStack(spacing: 6) {
                                StatusPill(label: L10n.tf("window.ws.badge", lang: appState.lang, snap.slots.count, snap.displayCount), tone: .neutral)
                                Action("arrow.counterclockwise", L10n.t("window.ws.restore", lang: appState.lang), kind: .primary) {
                                    let res = WindowBroker.shared.restoreWorkspace(snap)
                                    if !res.trusted {
                                        appState.showToast(L10n.t("window.ws.perm_required", lang: appState.lang))
                                    } else if res.skippedCount > 0 {
                                        appState.showToast(
                                            L10n.tf("window.ws.restored_with_skip_toast", lang: appState.lang, res.restoredCount, res.skippedCount, workspaceSkipSummary(res.skippedDetails))
                                        )
                                    } else {
                                        appState.showToast(L10n.tf("window.ws.restored_toast", lang: appState.lang, res.restoredCount))
                                    }
                                }
                                Tool("trash", L10n.t("common.delete", lang: appState.lang), side: 26) {
                                    WindowBroker.shared.deleteWorkspace(id: snap.id)
                                    workspaces = WindowBroker.shared.workspacesSnapshot()
                                }
                            }
                        } content: {
                            FlowChipLayout(spacing: 6, rowSpacing: 6) {
                                ForEach(snap.slots.prefix(8)) { slot in
                                    HStack(spacing: 5) {
                                        AppGlyph(bundle: slot.bundleID, size: 14)
                                        Text(slot.appName).font(M.Fonts.caption)
                                        Text("\(Int(slot.normalizedW * 100))%").font(M.Fonts.mono(9.5)).foregroundStyle(M.sub)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(M.over, in: Capsule())
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 4: Per-App Auto-Placement Rules

    private var appRulesTab: some View {
        let apps = runningRegularApps
        return VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: L10n.t("window.rules.title", lang: appState.lang),
                icon: "wand.and.stars",
                tint: FlagshipPalette.indigo
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Picker(L10n.t("window.rules.app", lang: appState.lang), selection: $selectedAppBundle) {
                            Text(L10n.t("window.rules.select_app", lang: appState.lang)).tag("")
                            ForEach(apps, id: \.bundleID) { app in
                                Text(app.name).tag(app.bundleID)
                            }
                        }
                        .labelsHidden()

                        Picker(L10n.t("window.rules.preset", lang: appState.lang), selection: $selectedRulePreset) {
                            ForEach(WindowBroker.layoutCatalog) { spec in
                                Text(L10nWindowTables.presetTitle(for: spec.id, lang: appState.lang, fallback: spec.titleEn)).tag(spec.id)
                            }
                        }
                        .labelsHidden()

                        Primary(title: L10n.t("window.rules.add", lang: appState.lang), icon: "plus") {
                            guard !selectedAppBundle.isEmpty else { return }
                            let name = apps.first { $0.bundleID == selectedAppBundle }?.name ?? selectedAppBundle
                            WindowBroker.shared.upsertAppRule(AppWindowRule(
                                bundleID: selectedAppBundle,
                                appName: name,
                                preset: selectedRulePreset,
                                displayIndex: selectedRuleDisplay,
                                enabled: true
                            ))
                            appRules = WindowBroker.shared.appRulesSnapshot()
                        }
                    }
                }
            }

            if WindowBroker.shared.isAppRulesDataCorrupt() {
                Text(L10n.t("window.rules.corrupt_notice", lang: appState.lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(FlagshipPalette.amber)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(M.over, in: M.shape(10))
            }

            if appRules.isEmpty {
                FlagshipEmptyState(
                    icon: "macwindow.badge.plus",
                    title: L10n.t("window.rules.empty_title", lang: appState.lang),
                    subtitle: L10n.t("window.rules.empty_sub", lang: appState.lang)
                )
            } else {
                VStack(spacing: 8) {
                    ForEach(appRules) { rule in
                        let spec = WindowBroker.presetSpec(for: rule.preset)
                        HStack(spacing: 10) {
                            AppGlyph(bundle: rule.bundleID, size: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(rule.appName).font(M.Fonts.body).fontWeight(.medium)
                                Text(L10nWindowTables.presetTitle(for: rule.preset, lang: appState.lang, fallback: spec?.titleEn ?? rule.preset))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.accent)
                            }
                            Spacer()
                            Button {
                                var updated = rule
                                updated.enabled.toggle()
                                WindowBroker.shared.upsertAppRule(updated)
                                appRules = WindowBroker.shared.appRulesSnapshot()
                            } label: {
                                ModivSwitch(isOn: rule.enabled)
                            }
                            .buttonStyle(.plain)

                            Tool("trash", L10n.t("common.delete", lang: appState.lang), side: 26) {
                                WindowBroker.shared.deleteAppRule(id: rule.id)
                                appRules = WindowBroker.shared.appRulesSnapshot()
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .elevatedCard(13)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func categoryTitle(_ cat: WindowLayoutCategory) -> String {
        L10nWindowTables.categoryTitle(for: cat.rawValue, lang: appState.lang)
    }

    private func stashFailureLabel(_ reason: StashFailureReason) -> String {
        switch reason {
        case .accessibilityRequired: return L10n.t("window.stash.fail_ax", lang: appState.lang)
        case .windowUnavailable: return L10n.t("window.stash.fail_unavailable", lang: appState.lang)
        case .moveRejected: return L10n.t("window.stash.fail_rejected", lang: appState.lang)
        case .windowClosed: return L10n.t("window.stash.fail_closed", lang: appState.lang)
        }
    }

    private func workspaceSkipSummary(_ details: [WorkspaceRestoreSkip]) -> String {
        let reasons: [WorkspaceRestoreSkipReason] = [.appNotRunning, .windowNotFound, .moveRejected, .noDisplay]
        let parts = reasons.compactMap { reason -> String? in
            let count = details.filter { $0.reason == reason }.count
            guard count > 0 else { return nil }
            let label: String
            switch reason {
            case .appNotRunning: label = L10n.t("window.ws.skip_app_off", lang: appState.lang)
            case .windowNotFound: label = L10n.t("window.ws.skip_no_window", lang: appState.lang)
            case .moveRejected: label = L10n.t("window.ws.skip_move_rejected", lang: appState.lang)
            case .noDisplay: label = L10n.t("window.ws.skip_no_display", lang: appState.lang)
            }
            return "\(label) \(count)"
        }
        return parts.joined(separator: ", ")
    }

    private func resolveTargetPID() -> Int32? {
        if let pid = selectedTargetPID { return pid }
        if let first = windows.first { return first.pid }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    private func applySnap(_ preset: String) {
        WindowOverlayController.shared.showSnapGhostPreview(preset: preset, lang: appState.lang, duration: 0.45)
        guard let pid = resolveTargetPID() else { return }
        let ok = WindowBroker.shared.snapWindow(pid: pid, preset: preset)
        if !ok && !PermissionCenter.shared.isGranted(.accessibility) {
            appState.showToast(L10n.t("window.toast.ax_needed", lang: appState.lang))
        }
    }

    private func applyMonitorMove(_ dir: MonitorDirection) {
        guard let pid = resolveTargetPID() else { return }
        let ok = WindowBroker.shared.moveWindowToMonitor(pid: pid, direction: dir)
        if !ok {
            appState.showToast(L10n.t("window.toast.multi_display", lang: appState.lang))
        }
    }

    private func applyStash(_ edge: WindowStashEdge) {
        guard let pid = resolveTargetPID() else { return }
        if WindowBroker.shared.stashWindow(pid: pid, edge: edge) != nil {
            refreshAll()
            appState.showToast(L10n.t("window.toast.stashed", lang: appState.lang))
        }
    }

    private func updateSwitcherSettings(_ mutate: (inout WindowSwitcherSettings) -> Void) {
        WindowSwitcherEngine.shared.updateSettings(mutate)
        switcherSettings = WindowSwitcherEngine.shared.currentSettings()
    }

    private var todoModeCard: some View {
        let apps = runningRegularApps
        let screens = NSScreen.screens
        let displayUUIDs = screens.map { WindowBroker.persistentDisplayUUID(for: $0) }
        return FlagshipSectionCard(
            title: L10n.t("window.todo.title", lang: appState.lang),
            icon: "sidebar.right",
            tint: FlagshipPalette.indigo
        ) {
            StatusPill(
                label: L10n.t(todoActive ? "window.todo.status_on" : "window.todo.status_off", lang: appState.lang),
                tone: todoActive ? .good : .neutral
            )
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                FlagshipToggleRow(
                    icon: "pin.fill",
                    tint: FlagshipPalette.indigo,
                    title: L10n.t("window.todo.title", lang: appState.lang),
                    subtitle: L10n.t("window.todo.subtitle", lang: appState.lang),
                    isOn: Binding(
                        get: { todoActive },
                        set: { _ in
                            handleTodoToggle()
                        }
                    )
                )

                HStack(spacing: 8) {
                    Text(L10n.t("window.todo.app", lang: appState.lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    Picker(L10n.t("window.todo.app", lang: appState.lang), selection: Binding(
                        get: { todoConfig.targetBundleID },
                        set: { bid in
                            let name = apps.first { $0.bundleID == bid }?.name ?? bid
                            WindowBroker.shared.updateTodoConfig {
                                $0.targetBundleID = bid
                                $0.targetAppName = name
                            }
                            todoConfig = WindowBroker.shared.todoConfigSnapshot()
                        }
                    )) {
                        Text(L10n.t("window.todo.select_app", lang: appState.lang)).tag("")
                        if !todoConfig.targetBundleID.isEmpty,
                           !apps.contains(where: { $0.bundleID == todoConfig.targetBundleID }) {
                            Text(todoConfig.targetAppName.isEmpty ? todoConfig.targetBundleID : todoConfig.targetAppName)
                                .tag(todoConfig.targetBundleID)
                        }
                        ForEach(apps, id: \.bundleID) { app in
                            Text(app.name).tag(app.bundleID)
                        }
                    }
                    .labelsHidden()
                    Spacer(minLength: 4)
                    ModivSegmentedControl(
                        items: TodoModeEdge.allCases,
                        selection: Binding(
                            get: { todoConfig.edge },
                            set: { edge in
                                WindowBroker.shared.updateTodoConfig { $0.edge = edge }
                                todoConfig = WindowBroker.shared.todoConfigSnapshot()
                            }
                        )
                    ) { edge in
                        L10n.t(edge == .left ? "window.todo.edge_left" : "window.todo.edge_right", lang: appState.lang)
                    }
                }

                HStack(spacing: 10) {
                    Text(L10n.tf("window.todo.width_fmt", lang: appState.lang, Int(todoConfig.widthPx.rounded())))
                        .font(M.Fonts.mono(11))
                        .foregroundStyle(M.ink)
                        .frame(width: 96, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { todoConfig.widthPx },
                            set: { val in
                                WindowBroker.shared.updateTodoConfig { $0.widthPx = val }
                                todoConfig = WindowBroker.shared.todoConfigSnapshot()
                            }
                        ),
                        in: WindowTodoModeLogic.minWidthPx...WindowTodoModeLogic.maxWidthPx,
                        step: 10
                    )
                }

                if screens.count > 1 {
                    HStack(spacing: 8) {
                        Text(L10n.t("window.todo.display", lang: appState.lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                        Picker(L10n.t("window.todo.display", lang: appState.lang), selection: Binding(
                            get: {
                                WindowTodoModeLogic.resolveDisplayIndex(
                                    preferredUUID: todoConfig.displayUUID,
                                    fallbackIndex: todoConfig.displayIndex,
                                    availableUUIDs: displayUUIDs,
                                    availableCount: screens.count
                                ) ?? 0
                            },
                            set: { idx in
                                let uuid = displayUUIDs.indices.contains(idx) ? displayUUIDs[idx] : nil
                                WindowBroker.shared.updateTodoConfig {
                                    $0.displayIndex = idx
                                    $0.displayUUID = uuid
                                }
                                todoConfig = WindowBroker.shared.todoConfigSnapshot()
                            }
                        )) {
                            ForEach(Array(screens.indices), id: \.self) { idx in
                                Text(L10n.tf("window.todo.display_fmt", lang: appState.lang, idx + 1)).tag(idx)
                            }
                        }
                        .labelsHidden()
                        Spacer(minLength: 4)
                    }
                }
            }
        }
    }

    private func handleTodoToggle() {
        let outcome = WindowBroker.shared.toggleTodoMode()
        todoConfig = WindowBroker.shared.todoConfigSnapshot()
        todoActive = WindowBroker.shared.isTodoModeActive()
        switch outcome {
        case .enabled:
            appState.showToast(L10n.t("window.todo.toast_enabled", lang: appState.lang))
        case .disabled(let restored):
            appState.showToast(L10n.t(restored ? "window.todo.toast_disabled" : "window.todo.toast_disabled_no_restore", lang: appState.lang))
        case .missingConfig, .appNotRunning:
            appState.showToast(L10n.t("window.todo.toast_no_app", lang: appState.lang))
        case .accessibilityRequired:
            appState.showToast(L10n.t("window.toast.ax_needed", lang: appState.lang))
        }
    }

    private func refreshAll() {
        axTrusted = PermissionCenter.shared.isGranted(.accessibility)
        windows = WindowSwitcherEngine.shared.enumerateCGWindows()
        if selectedTargetPID == nil { selectedTargetPID = windows.first?.pid }
        stashed = WindowBroker.shared.stashedWindowsSnapshot()
        workspaces = WindowBroker.shared.workspacesSnapshot()
        appRules = WindowBroker.shared.appRulesSnapshot()
        switcherSettings = WindowSwitcherEngine.shared.currentSettings()
        todoConfig = WindowBroker.shared.todoConfigSnapshot()
        todoActive = WindowBroker.shared.isTodoModeActive()
        gapPx = WindowBroker.shared.windowGapPx
    }
}

// MARK: - WindowPopoverCompactView (376x590)

struct WindowPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @State private var windows: [LiveWindowCard] = WindowSwitcherEngine.shared.enumerateCGWindows()
    @State private var workspaces: [WorkspaceSnapshot] = WindowBroker.shared.workspacesSnapshot()


    private let quickPresets: [String] = ["left", "right", "top_left", "top_right", "left_two_thirds", "right_third", "center", "maximize"]

    var body: some View {
        let cols = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: 4)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Action("rectangle.stack.fill", L10n.t("window.alttab_switcher", lang: appState.lang), kind: .primary, expand: true) {
                    WindowOverlayController.shared.showAltTabSwitcher(lang: appState.lang)
                }
                Action("display", L10n.t("window.next_disp", lang: appState.lang), kind: .soft) {
                    if let pid = windows.first?.pid {
                        _ = WindowBroker.shared.moveWindowToMonitor(pid: pid, direction: .next)
                    }
                }
            }

            LazyVGrid(columns: cols, spacing: 6) {
                ForEach(quickPresets, id: \.self) { id in
                    if let spec = WindowBroker.presetSpec(for: id) {
                        Button {
                            if let pid = windows.first?.pid {
                                _ = WindowBroker.shared.snapWindow(pid: pid, preset: id)
                            }
                        } label: {
                            VStack(spacing: 4) {
                                GeometryReader { geo in
                                    let r = spec.normalizedRect
                                    ZStack(alignment: .topLeading) {
                                        M.shape(5).fill(M.over)
                                        M.shape(3)
                                            .fill(FlagshipPalette.primary)
                                            .frame(width: max(6, geo.size.width * r.width - 4), height: max(6, geo.size.height * r.height - 4))
                                            .offset(x: geo.size.width * r.minX + 2, y: geo.size.height * r.minY + 2)
                                    }
                                }
                                .frame(height: 28)
                                Text(L10nWindowTables.presetTitle(for: spec.id, lang: appState.lang, fallback: spec.titleEn))
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)
                            }
                            .padding(6)
                            .background(M.over.opacity(0.6), in: M.shape(9))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !workspaces.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.t("window.ws.quick_title", lang: appState.lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    ForEach(workspaces.prefix(3)) { snap in
                        Button {
                            _ = WindowBroker.shared.restoreWorkspace(snap)
                        } label: {
                            HStack(spacing: 8) {
                                Glyph(snap.iconSymbol, 12).foregroundStyle(FlagshipPalette.cyan)
                                Text(snap.name).font(M.Fonts.label).lineLimit(1)
                                Spacer()
                                Text("\(snap.slots.count)").font(M.Fonts.mono(10)).foregroundStyle(M.sub)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(M.over, in: M.shape(9))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 5) {
                    ForEach(windows.prefix(5)) { win in
                        Button {
                            _ = WindowBroker.shared.raiseWindow(pid: win.pid, windowTitle: win.title, targetFrame: win.frame)
                        } label: {
                            HStack(spacing: 8) {
                                AppGlyph(bundle: win.bundleID, size: 16)
                                Text(win.appName).font(M.Fonts.small).lineLimit(1)
                                Text(win.title).font(M.Fonts.caption).foregroundStyle(M.sub).lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(M.over, in: M.shape(8))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(M.cell, in: M.shape(16))
        .onAppear {
            windows = WindowSwitcherEngine.shared.enumerateCGWindows()
            workspaces = WindowBroker.shared.workspacesSnapshot()
        }
    }
}
