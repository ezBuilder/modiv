import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - PresenterFlagshipModule (#17 HazeOver + Presentify + KeyCastr Replacement)

@MainActor
public struct PresenterFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.presenterID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(PresenterStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(PresenterPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let lang = AppLanguage.system.resolved()
        let st = PresenterOverlayBroker.shared.currentSettings()
        let rt = PresenterOverlayBroker.shared.runtimeStatus()
        switch rt.keycasterState {
        case .missingPermissions, .missingAccessibility, .missingInputMonitoring, .tapFailed:
            return L10n.t("presenter.menubar.attention", lang: lang)
        case .active, .disabled:
            break
        }
        if st.dimEnabled && st.keycasterEnabled {
            return L10n.t("presenter.menubar.both", lang: lang)
        }
        if st.dimEnabled {
            return L10n.t("presenter.menubar.dim", lang: lang)
        }
        if st.keycasterEnabled {
            return L10n.t("presenter.menubar.keycast", lang: lang)
        }
        return L10n.t("presenter.menubar.idle", lang: lang)
    }

    public func estimatedMemoryBytes() -> UInt64 {
        PresenterOverlayBroker.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        let vault = host.vault
        let pid = Self.pluginID
        PresenterOverlayBroker.shared.localizeString = { key in
            L10n.t(key, lang: AppLanguage.system.resolved())
        }
        PresenterOverlayBroker.shared.onPersistSettings = { json in
            try? vault.setKV(pluginID: pid, key: "presenter_settings_json", value: json)
        }
        if let json = try? vault.getKV(pluginID: pid, key: "presenter_settings_json"), !json.isEmpty {
            PresenterOverlayBroker.shared.importSettingsJSON(json)
        }
        PresenterOverlayBroker.shared.start()
    }

    public func suspend() {
        PresenterOverlayBroker.shared.stop()
    }

    public func teardown() {
        PresenterOverlayBroker.shared.teardown()
    }
}

// MARK: - PresenterStudioView

struct PresenterStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var settings: PresenterSettings = PresenterOverlayBroker.shared.currentSettings()
    @State private var runtimeStatus: PresenterRuntimeStatus = PresenterOverlayBroker.shared.runtimeStatus()
    @State private var recentKeys: [KeycastEvent] = PresenterOverlayBroker.shared.recentEvents()
    @State private var canvasState = AnnotationCanvasState()
    @State private var activeStrokePoints: [CGPoint] = []
    @State private var newExcludedBundleID: String = ""
    @State private var runningApps: [PresenterRunningAppInfo] = []
    @State private var editingDimMode: DimAppearanceMode = PresenterOverlayBroker.shared.runtimeStatus().dimAppearanceMode

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                kpiRow
                permissionAlertBanner
                dimmingSection
                keycasterAndSpotlightSection
                annotationSection
            }
            .padding(.bottom, 16)
        }
        .onAppear {
            syncLocalizer()
            refreshState()
        }
        .onChange(of: appState.lang) { _, _ in
            syncLocalizer()
        }
    }

    // MARK: - KPI Row & Permission Banner

    private var kpiRow: some View {
        let activeMode = runtimeStatus.dimAppearanceMode
        let activeStyle = settings.dimStyle(for: activeMode)
        let dimSubtitle: String = {
            if runtimeStatus.dimPausedByFn { return L10n.t("presenter.kpi.dim.paused_fn", lang: lang) }
            if runtimeStatus.dimExcludedActive { return L10n.t("presenter.kpi.dim.excluded", lang: lang) }
            return L10n.t(activeStyle.tone.localizationKey, lang: lang)
        }()
        return HStack(spacing: 12) {
            FlagshipKPITile(
                icon: "moon.stars.fill",
                tint: FlagshipPalette.indigo,
                title: L10n.t("presenter.kpi.dim.title", lang: lang),
                value: settings.dimEnabled
                    ? "\(Int((activeStyle.opacity * 100).rounded()))%"
                    : L10n.t("presenter.kpi.dim.off", lang: lang),
                subtitle: dimSubtitle
            )
            FlagshipKPITile(
                icon: "keyboard.badge.eye",
                tint: M.accent,
                title: L10n.t("presenter.kpi.keycast.title", lang: lang),
                value: keycasterKPIValue,
                subtitle: L10n.t(settings.keycasterPosition.localizationKey, lang: lang)
            )
        }
    }

    private var keycasterKPIValue: String {
        switch runtimeStatus.keycasterState {
        case .active:
            return L10n.t("presenter.kpi.keycast.active", lang: lang)
        case .disabled:
            return L10n.t("presenter.kpi.keycast.idle", lang: lang)
        case .missingPermissions, .missingAccessibility, .missingInputMonitoring:
            return L10n.t("presenter.kpi.keycast.permission", lang: lang)
        case .tapFailed:
            return L10n.t("presenter.kpi.keycast.tap_failed", lang: lang)
        }
    }

    @ViewBuilder
    private var permissionAlertBanner: some View {
        switch runtimeStatus.keycasterState {
        case .missingPermissions, .missingAccessibility, .missingInputMonitoring, .tapFailed:
            HStack(spacing: 10) {
                Glyph("exclamationmark.triangle.fill", 15)
                    .foregroundStyle(M.warn)
                Text(permissionBannerMessage)
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if runtimeStatus.keycasterState == .missingPermissions || runtimeStatus.keycasterState == .missingAccessibility || runtimeStatus.keycasterState == .tapFailed {
                    Action("gearshape", L10n.t("presenter.status.open_ax_settings", lang: lang), kind: .soft) {
                        openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                    }
                }
                if runtimeStatus.keycasterState == .missingPermissions || runtimeStatus.keycasterState == .missingInputMonitoring {
                    Action("keyboard", L10n.t("presenter.status.open_input_settings", lang: lang), kind: .soft) {
                        openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
                    }
                }
            }
            .padding(12)
            .background(M.over, in: M.shape(12))
        case .active, .disabled:
            EmptyView()
        }
    }

    private var permissionBannerMessage: String {
        switch runtimeStatus.keycasterState {
        case .missingPermissions:
            return L10n.t("presenter.status.banner_missing_both", lang: lang)
        case .missingAccessibility:
            return L10n.t("presenter.status.banner_missing_ax", lang: lang)
        case .missingInputMonitoring:
            return L10n.t("presenter.status.banner_missing_input", lang: lang)
        case .tapFailed:
            return L10n.t("presenter.status.banner_tap_failed", lang: lang)
        case .active, .disabled:
            return ""
        }
    }

    // MARK: - 1. Background Focus Dimming

    private var dimmingSection: some View {
        let editedStyle = settings.dimStyle(for: editingDimMode)
        return FlagshipSectionCard(
            title: L10n.t("presenter.dim.section_title", lang: lang),
            icon: "circle.lefthalf.filled",
            tint: FlagshipPalette.indigo
        ) {
            VStack(alignment: .leading, spacing: 10) {
                FlagshipToggleRow(
                    icon: "sparkles.tv",
                    title: L10n.t("presenter.dim.toggle_title", lang: lang),
                    subtitle: L10n.t("presenter.dim.toggle_subtitle", lang: lang),
                    isOn: Binding(
                        get: { settings.dimEnabled },
                        set: { v in update { $0.dimEnabled = v } }
                    )
                )

                // Light / Dark appearance profile selector
                HStack(spacing: 8) {
                    ForEach(DimAppearanceMode.allCases) { mode in
                        let selected = editingDimMode == mode
                        let isCurrent = runtimeStatus.dimAppearanceMode == mode
                        Button { editingDimMode = mode } label: {
                            HStack(spacing: 5) {
                                Glyph(mode == .dark ? "moon.fill" : "sun.max.fill", 11)
                                Text(L10n.t(mode.localizationKey, lang: lang))
                                if isCurrent {
                                    Text("· \(L10n.t("presenter.dim.appearance.current_badge", lang: lang))")
                                        .font(M.Fonts.caption)
                                        .opacity(selected ? 0.9 : 0.7)
                                }
                            }
                            .font(M.Fonts.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(selected ? .white : M.ink)
                            .frame(maxWidth: .infinity)
                            .frame(height: 28)
                            .background(selected ? M.primaryFill : M.over, in: M.shape(9))
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack {
                    Text(L10n.t("presenter.dim.opacity_label", lang: lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.ink)
                    Spacer()
                    Text("\(Int((editedStyle.opacity * 100).rounded()))%")
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.accent)
                }
                Slider(value: Binding(
                    get: { editedStyle.opacity },
                    set: { v in update { $0.setDimOpacity(v, for: editingDimMode) } }
                ), in: 0.15...0.80, step: 0.05)
                .tint(M.accent)

                HStack(spacing: 8) {
                    ForEach(DimTonePreset.allCases) { tone in
                        let active = editedStyle.tone == tone
                        Button { update { $0.setDimTone(tone, for: editingDimMode) } } label: {
                            Text(L10n.t(tone.localizationKey, lang: lang))
                                .font(M.Fonts.label)
                                .fontWeight(.semibold)
                                .foregroundStyle(active ? .white : M.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .background(active ? M.primaryFill : M.over, in: M.shape(9))
                        }
                        .buttonStyle(.plain)
                    }
                }

                FlagshipToggleRow(
                    icon: "fn",
                    title: L10n.t("presenter.dim.fn_pause.toggle_title", lang: lang),
                    subtitle: L10n.t("presenter.dim.fn_pause.toggle_subtitle", lang: lang),
                    isOn: Binding(
                        get: { settings.dimFnHoldPauseEnabled },
                        set: { v in update { $0.dimFnHoldPauseEnabled = v } }
                    )
                )
                fnHoldPermissionNotice

                // Per-app dimming exclusion list
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.t("presenter.dim.exclude_title", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)

                    HStack(spacing: 8) {
                        TextField(L10n.t("presenter.dim.exclude_placeholder", lang: lang), text: $newExcludedBundleID)
                            .textFieldStyle(.roundedBorder)

                        Menu {
                            ForEach(runningApps) { app in
                                Button("\(app.name) (\(app.bundleID))") {
                                    addExcludedApp(app.bundleID)
                                }
                            }
                        } label: {
                            FlagshipAppPickerLabel(title: L10n.t("presenter.dim.exclude_picker", lang: lang))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()

                        Action("plus", L10n.t("presenter.dim.exclude_add", lang: lang), kind: .soft) {
                            addExcludedApp(newExcludedBundleID)
                        }
                    }

                    if settings.dimExcludedBundleIDs.isEmpty {
                        Text(L10n.t("presenter.dim.exclude_empty", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                    } else {
                        ForEach(settings.dimExcludedBundleIDs, id: \.self) { bid in
                            HStack(spacing: 8) {
                                Glyph("nosign", 11).foregroundStyle(M.sub)
                                Text(bid)
                                    .font(M.Fonts.mono(11))
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)
                                Spacer()
                                Tool("xmark.circle.fill", L10n.t("presenter.dim.exclude_remove", lang: lang), side: 22) {
                                    update { st in
                                        st.dimExcludedBundleIDs.removeAll { PresenterLogic.normalizedBundleID($0) == PresenterLogic.normalizedBundleID(bid) }
                                    }
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(M.over, in: M.shape(8))
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private var fnHoldPermissionNotice: some View {
        if settings.dimFnHoldPauseEnabled {
            switch runtimeStatus.dimFnHoldState {
            case .missingPermissions, .missingAccessibility, .missingInputMonitoring, .tapFailed:
                let message: String = {
                    switch runtimeStatus.dimFnHoldState {
                    case .missingPermissions:
                        return L10n.t("presenter.dim.fn_pause.missing_both", lang: lang)
                    case .missingAccessibility:
                        return L10n.t("presenter.dim.fn_pause.missing_ax", lang: lang)
                    case .missingInputMonitoring:
                        return L10n.t("presenter.dim.fn_pause.missing_input", lang: lang)
                    case .tapFailed:
                        return L10n.t("presenter.dim.fn_pause.tap_failed", lang: lang)
                    case .active, .disabled:
                        return ""
                    }
                }()
                HStack(spacing: 8) {
                    Glyph("info.circle.fill", 13)
                        .foregroundStyle(M.warn)
                    Text(message)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    if runtimeStatus.dimFnHoldState == .missingPermissions || runtimeStatus.dimFnHoldState == .missingAccessibility || runtimeStatus.dimFnHoldState == .tapFailed {
                        Action("gearshape", L10n.t("presenter.status.open_ax_settings", lang: lang), kind: .soft) {
                            openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                        }
                    }
                    if runtimeStatus.dimFnHoldState == .missingPermissions || runtimeStatus.dimFnHoldState == .missingInputMonitoring {
                        Action("keyboard", L10n.t("presenter.status.open_input_settings", lang: lang), kind: .soft) {
                            openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
                        }
                    }
                }
                .padding(10)
                .background(M.over, in: M.shape(10))
            case .active, .disabled:
                EmptyView()
            }
        }
    }

    // MARK: - 2. KeyCastr HUD & Cursor Spotlight

    private var keycasterAndSpotlightSection: some View {
        FlagshipSectionCard(
            title: L10n.t("presenter.keycast.section_title", lang: lang),
            icon: "command.square.fill",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 10) {
                FlagshipToggleRow(
                    icon: "keyboard",
                    title: L10n.t("presenter.keycast.toggle_title", lang: lang),
                    subtitle: L10n.t("presenter.keycast.toggle_subtitle", lang: lang),
                    isOn: Binding(
                        get: { settings.keycasterEnabled },
                        set: { v in update { $0.keycasterEnabled = v } }
                    )
                )

                FlagshipToggleRow(
                    icon: "command",
                    title: L10n.t("presenter.keycast.shortcuts_only_title", lang: lang),
                    subtitle: L10n.t("presenter.keycast.shortcuts_only_subtitle", lang: lang),
                    isOn: Binding(
                        get: { settings.keycasterShortcutsOnly },
                        set: { v in update { $0.keycasterShortcutsOnly = v } }
                    )
                )

                HStack(spacing: 6) {
                    ForEach(KeycastPosition.allCases) { pos in
                        let active = settings.keycasterPosition == pos
                        Button { update { $0.keycasterPosition = pos } } label: {
                            Text(L10n.t(pos.localizationKey, lang: lang))
                                .font(M.Fonts.label)
                                .fontWeight(.semibold)
                                .foregroundStyle(active ? .white : M.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                                .background(active ? M.primaryFill : M.over, in: M.shape(8))
                        }
                        .buttonStyle(.plain)
                    }
                    Action("sparkles", L10n.t("presenter.keycast.test_button", lang: lang), kind: .soft) {
                        PresenterOverlayBroker.shared.triggerSampleKeycast("⌘⇧4")
                    }
                }

                HStack(spacing: 6) {
                    Glyph("lock.shield", 11).foregroundStyle(M.sub)
                    Text(L10n.t("presenter.keycast.privacy_note", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                }

                FlagshipToggleRow(
                    icon: "scope",
                    title: L10n.t("presenter.spotlight.toggle_title", lang: lang),
                    subtitle: L10n.t("presenter.spotlight.toggle_subtitle", lang: lang),
                    isOn: Binding(
                        get: { settings.spotlightEnabled },
                        set: { v in update { $0.spotlightEnabled = v } }
                    )
                )
                if settings.spotlightEnabled {
                    HStack {
                        Text(L10n.t("presenter.spotlight.radius_label", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                        Slider(value: Binding(
                            get: { settings.spotlightRadius },
                            set: { v in update { $0.spotlightRadius = v } }
                        ), in: 60...220, step: 10)
                        .tint(M.accent)
                        Text("\(Int(settings.spotlightRadius))pt")
                            .font(M.Fonts.mono(11))
                            .foregroundStyle(M.accent)
                    }
                }
            }
        }
    }

    // MARK: - 3. Live Screen Annotation

    private var annotationSection: some View {
        FlagshipSectionCard(
            title: L10n.t("presenter.annotation.section_title", lang: lang),
            icon: "pencil.tip.crop.circle",
            tint: FlagshipPalette.cyan
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Action("pencil.and.outline", L10n.t("presenter.annotation.start_button", lang: lang), kind: .primary) {
                        PresenterOverlayBroker.shared.toggleAnnotationOverlay()
                        appState.showToast(L10n.t("presenter.annotation.started_toast", lang: lang))
                    }
                    Spacer()
                    ForEach(ModivBrokers.AnnotationToolKind.allCases) { tool in
                        let active = settings.annotationTool == tool
                        Button { update { $0.annotationTool = tool } } label: {
                            Text(L10n.t(tool.localizationKey, lang: lang))
                                .font(M.Fonts.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(active ? .white : M.ink)
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .background(active ? M.primaryFill : M.over, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Color & line width controls
                HStack(spacing: 10) {
                    Text(L10n.t("presenter.annotation.color_label", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    ForEach(PresenterLogic.annotationColorPresets, id: \.self) { hex in
                        let active = settings.annotationColorHex.caseInsensitiveCompare(hex) == .orderedSame
                        let swatchColor = M.hexColor(hex) ?? M.accent
                        Button { update { $0.annotationColorHex = hex } } label: {
                            ZStack {
                                Circle()
                                    .fill(swatchColor)
                                    .frame(width: 20, height: 20)
                                if active {
                                    Circle()
                                        .stroke(M.ink, lineWidth: 2)
                                        .frame(width: 26, height: 26)
                                }
                            }
                            .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    Text(L10n.t("presenter.annotation.width_label", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    Slider(value: Binding(
                        get: { settings.annotationWidth },
                        set: { v in update { $0.annotationWidth = v } }
                    ), in: 2...12, step: 1)
                    .frame(width: 96)
                    .tint(M.accent)
                    Text("\(Int(settings.annotationWidth))pt")
                        .font(M.Fonts.mono(11))
                        .foregroundStyle(M.accent)
                        .frame(width: 34, alignment: .trailing)
                }

                // Optional auto-fade toggle
                FlagshipToggleRow(
                    icon: "timer",
                    title: L10n.t("presenter.annotation.autofade_title", lang: lang),
                    subtitle: L10n.t("presenter.annotation.autofade_subtitle", lang: lang),
                    isOn: Binding(
                        get: { settings.annotationAutoFadeEnabled },
                        set: { v in update { $0.annotationAutoFadeEnabled = v } }
                    )
                )
                if settings.annotationAutoFadeEnabled {
                    HStack {
                        Text(L10n.t("presenter.annotation.autofade_seconds", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                        Slider(value: Binding(
                            get: { settings.annotationAutoFadeSeconds },
                            set: { v in update { $0.annotationAutoFadeSeconds = v } }
                        ), in: 1...10, step: 0.5)
                        .tint(M.accent)
                        Text(String(format: "%.1fs", settings.annotationAutoFadeSeconds))
                            .font(M.Fonts.mono(11))
                            .foregroundStyle(M.accent)
                            .frame(width: 40, alignment: .trailing)
                    }
                }

                HStack {
                    Text(L10n.t("presenter.annotation.pad_title", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    Spacer()
                    Action("arrow.uturn.backward", L10n.t("presenter.annotation.undo", lang: lang), kind: .soft) { canvasState.undo() }
                    Action("arrow.uturn.forward", L10n.t("presenter.annotation.redo", lang: lang), kind: .soft) { canvasState.redo() }
                    Action("trash", L10n.t("presenter.annotation.clear", lang: lang), kind: .soft) { canvasState.clear() }
                }

                Canvas { ctx, _ in
                    for s in canvasState.strokes where s.points.count >= 2 {
                        let strokeColor = M.hexColor(s.colorHex) ?? M.accent
                        drawCanvasStroke(ctx: &ctx, points: s.points, kind: s.kind, color: strokeColor, lineWidth: s.lineWidth)
                    }
                    if activeStrokePoints.count >= 2 {
                        let strokeColor = M.hexColor(settings.annotationColorHex) ?? M.primaryFill
                        drawCanvasStroke(ctx: &ctx, points: activeStrokePoints, kind: settings.annotationTool, color: strokeColor, lineWidth: settings.annotationWidth)
                    }
                }
                .frame(height: 112)
                .background(M.over, in: M.shape(12))
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            if settings.annotationTool == .freehand {
                                activeStrokePoints.append(val.location)
                            } else if let first = activeStrokePoints.first {
                                activeStrokePoints = [first, val.location]
                            } else {
                                activeStrokePoints = [val.location]
                            }
                        }
                        .onEnded { _ in
                            if activeStrokePoints.count >= 2 {
                                canvasState.addStroke(AnnotationStroke(
                                    points: activeStrokePoints,
                                    colorHex: settings.annotationColorHex,
                                    lineWidth: settings.annotationWidth,
                                    kind: settings.annotationTool
                                ))
                            }
                            activeStrokePoints.removeAll()
                        }
                )
            }
        }
    }

    private func drawCanvasStroke(
        ctx: inout GraphicsContext,
        points: [CGPoint],
        kind: AnnotationToolKind,
        color: Color,
        lineWidth: Double
    ) {
        let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
        var p = Path()
        switch kind {
        case .freehand:
            p.addLines(points)
        case .arrow:
            guard let start = points.first, let end = points.last else { return }
            p.move(to: start)
            p.addLine(to: end)
            if let head = PresenterLogic.arrowGeometry(from: start, to: end, headLength: max(12, CGFloat(lineWidth) * 3.4)) {
                p.move(to: end)
                p.addLine(to: head.left)
                p.move(to: end)
                p.addLine(to: head.right)
            }
        case .rect:
            guard let start = points.first, let end = points.last else { return }
            p.addRect(PresenterLogic.normalizedRect(from: start, to: end))
        }
        ctx.stroke(p, with: .color(color), style: style)
    }

    // MARK: - Helpers

    private func addExcludedApp(_ raw: String) {
        let cleaned = PresenterLogic.normalizedBundleID(raw)
        guard !cleaned.isEmpty else { return }
        if !settings.dimExcludedBundleIDs.contains(where: { PresenterLogic.normalizedBundleID($0) == cleaned }) {
            update { $0.dimExcludedBundleIDs.append(cleaned) }
        }
        newExcludedBundleID = ""
    }

    private func openSystemSettings(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    private func syncLocalizer() {
        let resolved = appState.lang
        PresenterOverlayBroker.shared.localizeString = { key in
            L10n.t(key, lang: resolved)
        }
    }

    private func refreshState() {
        settings = PresenterOverlayBroker.shared.currentSettings()
        runtimeStatus = PresenterOverlayBroker.shared.runtimeStatus()
        editingDimMode = runtimeStatus.dimAppearanceMode
        runningApps = PresenterOverlayBroker.shared.runningApps()
        PresenterOverlayBroker.shared.onKeycastFired = { ev in
            DispatchQueue.main.async {
                recentKeys.append(ev)
                if recentKeys.count > 8 { recentKeys.removeFirst() }
            }
        }
    }

    private func update(_ mutate: (inout PresenterSettings) -> Void) {
        PresenterOverlayBroker.shared.updateSettings(mutate)
        settings = PresenterOverlayBroker.shared.currentSettings()
        runtimeStatus = PresenterOverlayBroker.shared.runtimeStatus()
    }
}

struct PresenterPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @State private var settings = PresenterOverlayBroker.shared.currentSettings()

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        let mode = PresenterOverlayBroker.shared.runtimeStatus().dimAppearanceMode
        let activeOpacity = settings.dimStyle(for: mode).opacity
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Glyph("sparkles.tv", 15).foregroundStyle(M.accent)
                Text(L10n.t("presenter.compact.title", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Spacer()
            }
            FlagshipToggleRow(
                icon: "moon.stars.fill",
                title: L10n.t("presenter.compact.dim_title", lang: lang),
                subtitle: "\(Int((activeOpacity * 100).rounded()))%",
                isOn: Binding(
                    get: { settings.dimEnabled },
                    set: { v in
                        PresenterOverlayBroker.shared.updateSettings { $0.dimEnabled = v }
                        settings = PresenterOverlayBroker.shared.currentSettings()
                    }
                )
            )
            FlagshipToggleRow(
                icon: "keyboard",
                title: L10n.t("presenter.compact.keycast_title", lang: lang),
                subtitle: L10n.t("presenter.compact.keycast_subtitle", lang: lang),
                isOn: Binding(
                    get: { settings.keycasterEnabled },
                    set: { v in
                        PresenterOverlayBroker.shared.updateSettings { $0.keycasterEnabled = v }
                        settings = PresenterOverlayBroker.shared.currentSettings()
                    }
                )
            )
            Action("pencil.and.outline", L10n.t("presenter.compact.draw_button", lang: lang), kind: .primary, expand: true) {
                PresenterOverlayBroker.shared.toggleAnnotationOverlay()
            }
        }
        .padding(14)
        .onAppear { settings = PresenterOverlayBroker.shared.currentSettings() }
    }
}
