import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - PopActionsFlagshipModule (#24 PopClip Replacement)

@MainActor
public struct PopActionsFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.popActionsID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(PopActionsStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(PopActionsPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let lang = AppLanguage.system.resolved()
        switch PopActionsBroker.shared.runtimeStatus() {
        case .active:
            return L10n.t("popactions.menubar.on", lang: lang)
        case .missingAccessibility, .tapFailed:
            return L10n.t("popactions.menubar.attention", lang: lang)
        case .disabled:
            return L10n.t("popactions.menubar.off", lang: lang)
        }
    }

    public func estimatedMemoryBytes() -> UInt64 {
        PopActionsBroker.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        let vault = host.vault
        let pid = Self.pluginID
        PopActionsBroker.shared.localizeString = { key in
            L10n.t(key, lang: AppLanguage.system.resolved())
        }
        PopActionsBroker.shared.onPersistSettings = { json in
            try? vault.setKV(pluginID: pid, key: "popactions_settings_json", value: json)
        }
        if let json = try? vault.getKV(pluginID: pid, key: "popactions_settings_json"), !json.isEmpty {
            PopActionsBroker.shared.importSettingsJSON(json)
        }
        PopActionsBroker.shared.start()
    }

    public func suspend() { PopActionsBroker.shared.stop() }
    public func teardown() { PopActionsBroker.shared.teardown() }
}

// MARK: - PopActionsStudioView

struct PopActionsStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var settings: PopActionsSettings = PopActionsBroker.shared.currentSettings()
    @State private var runtimeStatus: PopActionsRuntimeStatus = PopActionsBroker.shared.runtimeStatus()
    @State private var sampleText: String = "https://modiv.ezbuilder.app/store?utm_source=demo&fbclid=abc123"
    @State private var lastResult: PopActionExecutionResult?
    @State private var newBundleID: String = ""
    @State private var runningApps: [PopRunningAppInfo] = []
    @State private var newExcludedDomain: String = ""
    @State private var domainValidationError: String = ""

    @State private var newCustomName: String = ""
    @State private var newCustomTemplate: String = ""
    @State private var customValidationError: String = ""

    @State private var newGroupName: String = ""
    @State private var groupValidationError: String = ""
    @State private var editingGroupID: UUID?
    @State private var editingGroupName: String = ""

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        let barEntries = PopTextTransformEngine.availableBarEntries(
            for: sampleText,
            enabledActions: settings.enabledActions,
            customActions: settings.customActions,
            actionGroups: settings.actionGroups
        )

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                kpiRow
                runtimeAlertBanner
                toggleSection
                sandboxSection(barEntries: barEntries)
                actionOrderSection
                actionGroupsSection
                customActionsSection
                perAppAndExcludedSection
                excludedDomainsSection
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

    // MARK: - KPI & Runtime Status

    private var kpiRow: some View {
        HStack(spacing: 12) {
            FlagshipKPITile(
                icon: "cursorarrow.click.2",
                tint: M.accent,
                title: L10n.t("popactions.kpi.active_title", lang: lang),
                value: L10n.tf("popactions.kpi.actions_count_fmt", lang: lang, settings.enabledActions.count + settings.customActions.filter(\.enabled).count),
                subtitle: runtimeStatusLabel(runtimeStatus)
            )
            FlagshipKPITile(
                icon: "lock.shield.fill",
                tint: M.ok,
                title: L10n.t("popactions.kpi.protected_title", lang: lang),
                value: L10n.tf("popactions.kpi.apps_count_fmt", lang: lang, settings.excludedBundleIDs.count),
                subtitle: L10n.t("popactions.kpi.secure_blocked", lang: lang)
            )
        }
    }

    @ViewBuilder
    private var runtimeAlertBanner: some View {
        if runtimeStatus == .missingAccessibility || runtimeStatus == .tapFailed {
            HStack(spacing: 10) {
                Glyph("exclamationmark.triangle.fill", 15)
                    .foregroundStyle(M.warn)
                Text(
                    runtimeStatus == .missingAccessibility
                        ? L10n.t("popactions.status.banner_missing_ax", lang: lang)
                        : L10n.t("popactions.status.banner_tap_failed", lang: lang)
                )
                .font(M.Fonts.caption)
                .foregroundStyle(M.ink)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Action("gearshape", L10n.t("popactions.status.open_ax_settings", lang: lang), kind: .soft) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            .padding(12)
            .background(M.over, in: M.shape(12))
        }
    }

    // MARK: - Main Toggles

    private var toggleSection: some View {
        VStack(spacing: 10) {
            FlagshipToggleRow(
                icon: "sparkles.rectangle.stack",
                title: L10n.t("popactions.toggle.enable_title", lang: lang),
                subtitle: L10n.t("popactions.toggle.enable_subtitle", lang: lang),
                isOn: Binding(
                    get: { settings.enabled },
                    set: { v in update { $0.enabled = v } }
                )
            )
            FlagshipToggleRow(
                icon: "text.cursor",
                title: L10n.t("popactions.toggle.inplace_title", lang: lang),
                subtitle: L10n.t("popactions.toggle.inplace_subtitle", lang: lang),
                isOn: Binding(
                    get: { settings.replaceInPlaceWhenEditable },
                    set: { v in update { $0.replaceInPlaceWhenEditable = v } }
                )
            )
        }
    }

    // MARK: - Sandbox

    private func sandboxSection(barEntries: [PopBarEntry]) -> some View {
        FlagshipSectionCard(
            title: L10n.t("popactions.sandbox.title", lang: lang),
            icon: "text.badge.checkmark",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    samplePresetChip(L10n.t("popactions.sandbox.preset_url", lang: lang), "https://modiv.ezbuilder.app/store?utm_source=demo&fbclid=abc123")
                    samplePresetChip(L10n.t("popactions.sandbox.preset_math", lang: lang), "199 USD to KRW")
                    samplePresetChip(L10n.t("popactions.sandbox.preset_text", lang: lang), "modiv zero residue native macos studio")
                    Spacer()
                }

                TextField(L10n.t("popactions.sandbox.placeholder", lang: lang), text: $sampleText)
                    .textFieldStyle(.roundedBorder)

                FlowChipLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(barEntries) { entry in
                        switch entry {
                        case .action(let item):
                            Button {
                                runBarItem(item)
                            } label: {
                                HStack(spacing: 5) {
                                    Glyph(item.iconSymbol, 11)
                                    Text(itemTitle(item))
                                        .font(M.Fonts.label)
                                        .fontWeight(.semibold)
                                        .lineLimit(1)
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 11)
                                .frame(height: 30)
                                .background(M.primaryFill, in: M.shape(9))
                            }
                            .buttonStyle(.plain)
                        case .group(let group, let groupItems):
                            Menu {
                                ForEach(groupItems) { item in
                                    Button {
                                        runBarItem(item)
                                    } label: {
                                        Label(itemTitle(item), systemImage: item.iconSymbol)
                                    }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Glyph(group.iconSymbol, 11)
                                    Text(group.name)
                                        .font(M.Fonts.label)
                                        .fontWeight(.semibold)
                                        .lineLimit(1)
                                    Glyph("chevron.down", 9)
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 11)
                                .frame(height: 30)
                                .background(M.primaryFill, in: M.shape(9))
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                    }
                }

                if let res = lastResult {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            StatusPill(label: res.summary, tone: .ok)
                            if res.replacedInPlace {
                                StatusPill(label: L10n.t("popactions.sandbox.replaced_pill", lang: lang), tone: .accent)
                            } else if res.copiedToClipboard {
                                StatusPill(label: L10n.t("popactions.sandbox.copied_pill", lang: lang), tone: .accent)
                            }
                        }
                        if !res.outputText.isEmpty {
                            Text(res.outputText)
                                .font(M.Fonts.mono(11.5))
                                .foregroundStyle(M.ink)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(M.over, in: M.shape(10))
                }
            }
        }
    }

    // MARK: - Action Ordering & Visibility

    private var actionOrderSection: some View {
        let disabledActions = PopActionKind.allCases.filter { !settings.enabledActions.contains($0) }
        return FlagshipSectionCard(
            title: L10n.t("popactions.config.title", lang: lang),
            icon: "list.bullet.indent",
            tint: FlagshipPalette.indigo
        ) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(settings.enabledActions.enumerated()), id: \.element.id) { index, act in
                    HStack(spacing: 8) {
                        Text("\(index + 1)")
                            .font(M.Fonts.mono(11))
                            .foregroundStyle(M.sub)
                            .frame(width: 20, alignment: .trailing)
                        Glyph(act.iconSymbol, 12).foregroundStyle(M.accent)
                        Text(L10n.t(act.localizationKey, lang: lang))
                            .font(M.Fonts.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(M.ink)
                        Spacer()
                        Tool("chevron.up", L10n.t("popactions.config.move_up", lang: lang), side: 24) {
                            update { $0.moveAction(act, by: -1) }
                        }
                        .disabled(index == 0)
                        Tool("chevron.down", L10n.t("popactions.config.move_down", lang: lang), side: 24) {
                            update { $0.moveAction(act, by: 1) }
                        }
                        .disabled(index == settings.enabledActions.count - 1)
                        Tool("checkmark.circle.fill", L10n.t(act.localizationKey, lang: lang), side: 24) {
                            update { $0.enabledActions.removeAll { $0 == act } }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(M.over, in: M.shape(8))
                }

                if !disabledActions.isEmpty {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(disabledActions) { act in
                            Button {
                                update { st in
                                    if !st.enabledActions.contains(act) {
                                        st.enabledActions.append(act)
                                    }
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Glyph(act.iconSymbol, 12).foregroundStyle(M.sub)
                                    Text(L10n.t(act.localizationKey, lang: lang))
                                        .font(M.Fonts.label)
                                        .foregroundStyle(M.sub)
                                    Spacer()
                                    Glyph("plus.circle", 12).foregroundStyle(M.accent)
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 32)
                                .background(M.over, in: M.shape(8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    // MARK: - Action Groups (Single-Level Folders)

    private var actionGroupsSection: some View {
        FlagshipSectionCard(
            title: L10n.t("popactions.groups.title", lang: lang),
            icon: "folder.badge.gearshape",
            tint: FlagshipPalette.indigo
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.t("popactions.groups.subtitle", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    TextField(L10n.t("popactions.groups.name_placeholder", lang: lang), text: $newGroupName)
                        .textFieldStyle(.plain)
                        .font(M.Fonts.label)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(M.over, in: M.shape(8))
                        .onSubmit { createActionGroup() }
                    Action("folder.badge.plus", L10n.t("popactions.groups.create", lang: lang), kind: .soft) {
                        createActionGroup()
                    }
                    .fixedSize()
                }

                if !groupValidationError.isEmpty {
                    Text(groupValidationError)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.danger)
                }

                if settings.actionGroups.isEmpty {
                    Text(L10n.t("popactions.groups.empty", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .padding(.vertical, 4)
                } else {
                    ForEach(settings.actionGroups) { group in
                        actionGroupCard(group)
                    }
                }
            }
        }
    }

    private func actionGroupCard(_ group: PopActionGroup) -> some View {
        let memberCount = group.actions.count + group.customActionIDs.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Glyph(group.iconSymbol, 13).foregroundStyle(M.accent)
                if editingGroupID == group.id {
                    TextField(L10n.t("popactions.groups.rename_placeholder", lang: lang), text: $editingGroupName)
                        .textFieldStyle(.plain)
                        .font(M.Fonts.label)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(M.card, in: M.shape(6))
                        .onSubmit { saveGroupRename(groupID: group.id) }
                    Action("checkmark", L10n.t("popactions.groups.save", lang: lang), kind: .soft) {
                        saveGroupRename(groupID: group.id)
                    }
                    .fixedSize()
                    Action("xmark", L10n.t("popactions.groups.cancel", lang: lang), kind: .soft) {
                        editingGroupID = nil
                        editingGroupName = ""
                        groupValidationError = ""
                    }
                    .fixedSize()
                } else {
                    Text(group.name)
                        .font(M.Fonts.label)
                        .fontWeight(.semibold)
                        .foregroundStyle(M.ink)
                    StatusPill(
                        label: L10n.tf("popactions.groups.member_count_fmt", lang: lang, memberCount),
                        tone: memberCount > 0 ? .accent : .neutral
                    )
                    Spacer()
                    Tool("pencil", L10n.t("popactions.groups.rename", lang: lang), side: 24) {
                        editingGroupID = group.id
                        editingGroupName = group.name
                        groupValidationError = ""
                    }
                    Tool("trash", L10n.t("popactions.groups.delete", lang: lang), side: 24) {
                        if editingGroupID == group.id {
                            editingGroupID = nil
                            editingGroupName = ""
                        }
                        update { $0.removeActionGroup(id: group.id) }
                    }
                }
            }

            if memberCount == 0 {
                Text(L10n.t("popactions.groups.no_members", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
            }

            Text(L10n.t("popactions.groups.built_in_label", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)

            FlowChipLayout(spacing: 5, rowSpacing: 5) {
                ForEach(PopActionKind.allCases) { act in
                    let inGroup = group.actions.contains(act)
                    Button {
                        update { st in
                            if inGroup {
                                st.removeAction(act, fromGroup: group.id)
                            } else {
                                st.addAction(act, toGroup: group.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Glyph(act.iconSymbol, 10)
                            Text(L10n.t(act.localizationKey, lang: lang))
                                .font(M.Fonts.caption)
                                .fontWeight(.semibold)
                        }
                        .foregroundStyle(inGroup ? Color.white : M.sub)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(inGroup ? M.primaryFill : M.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            if !settings.customActions.isEmpty {
                Text(L10n.t("popactions.groups.custom_label", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)

                FlowChipLayout(spacing: 5, rowSpacing: 5) {
                    ForEach(settings.customActions) { custom in
                        let inGroup = group.customActionIDs.contains(custom.id)
                        Button {
                            update { st in
                                if inGroup {
                                    st.removeCustomAction(custom.id, fromGroup: group.id)
                                } else {
                                    st.addCustomAction(custom.id, toGroup: group.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Glyph(custom.iconSymbol, 10)
                                Text(custom.name)
                                    .font(M.Fonts.caption)
                                    .fontWeight(.semibold)
                            }
                            .foregroundStyle(inGroup ? Color.white : M.sub)
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background(inGroup ? M.primaryFill : M.card, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(10)
        .background(M.over, in: M.shape(10))
    }

    private var customNameField: some View {
        TextField(L10n.t("popactions.custom.name_placeholder", lang: lang), text: $newCustomName)
            .textFieldStyle(.roundedBorder)
    }

    private var customTemplateField: some View {
        TextField(L10n.t("popactions.custom.url_placeholder", lang: lang), text: $newCustomTemplate)
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 260, idealWidth: 270, maxWidth: .infinity)
    }

    private var addCustomButton: some View {
        Action("plus", L10n.t("popactions.custom.add", lang: lang), kind: .soft) {
            addCustomAction()
        }
        .fixedSize()
    }

    // MARK: - Custom URL Actions

    private var customActionsSection: some View {
        FlagshipSectionCard(
            title: L10n.t("popactions.custom.title", lang: lang),
            icon: "link.badge.plus",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Glyph("info.circle", 12).foregroundStyle(M.sub)
                    Text(L10n.t("popactions.custom.privacy_notice", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // 안내 글이 잘리지 않게, 한 줄에 다 들어가지 않으면 이름 칸을 윗줄로 올린다.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        customNameField.frame(width: 240)
                        customTemplateField
                        addCustomButton
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        customNameField
                        HStack(spacing: 8) {
                            customTemplateField
                            addCustomButton
                        }
                    }
                }

                if !customValidationError.isEmpty {
                    Text(customValidationError)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.danger)
                }

                ForEach(settings.customActions) { custom in
                    HStack(spacing: 8) {
                        Glyph(custom.iconSymbol, 12).foregroundStyle(M.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(custom.name)
                                .font(M.Fonts.label)
                                .fontWeight(.semibold)
                                .foregroundStyle(M.ink)
                            Text(custom.urlTemplate)
                                .font(M.Fonts.mono(10.5))
                                .foregroundStyle(M.sub)
                                .lineLimit(1)
                        }
                        Spacer()
                        Tool("trash", L10n.t("popactions.custom.remove", lang: lang), side: 24) {
                            update { st in
                                st.customActions.removeAll { $0.id == custom.id }
                                for idx in st.actionGroups.indices {
                                    st.actionGroups[idx].customActionIDs.removeAll { $0 == custom.id }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(M.over, in: M.shape(8))
                }
            }
        }
    }

    // MARK: - Per-App Rules & Excluded Apps

    private var bundleIDField: some View {
        TextField(L10n.t("popactions.apps.bundle_placeholder", lang: lang), text: $newBundleID)
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 160, idealWidth: 200)
    }

    private var runningAppPicker: some View {
        Menu {
            ForEach(runningApps) { app in
                Button("\(app.name) (\(app.bundleID))") {
                    newBundleID = app.bundleID
                }
            }
        } label: {
            FlagshipAppPickerLabel(title: L10n.t("popactions.apps.running_picker", lang: lang))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    @ViewBuilder private var appRuleActions: some View {
        Action("nosign", L10n.t("popactions.apps.exclude_add", lang: lang), kind: .soft) {
            let b = newBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !b.isEmpty else { return }
            update { st in
                if !st.excludedBundleIDs.contains(where: { $0.caseInsensitiveCompare(b) == .orderedSame }) {
                    st.excludedBundleIDs.append(b)
                }
            }
            newBundleID = ""
        }

        Action("slider.horizontal.3", L10n.t("popactions.apps.override_add", lang: lang), kind: .soft) {
            let b = newBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !b.isEmpty else { return }
            let display = runningApps.first(where: { $0.bundleID.caseInsensitiveCompare(b) == .orderedSame })?.name
            update { st in
                if !st.appOverrides.contains(where: { $0.bundleID.caseInsensitiveCompare(b) == .orderedSame }) {
                    st.appOverrides.append(PopAppOverride(bundleID: b, displayName: display, disabled: false, customActions: st.enabledActions))
                }
            }
            newBundleID = ""
        }
    }

    private var perAppAndExcludedSection: some View {
        FlagshipSectionCard(
            title: L10n.t("popactions.apps.title", lang: lang),
            icon: "nosign",
            tint: FlagshipPalette.amber
        ) {
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        bundleIDField
                        runningAppPicker
                        appRuleActions
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            bundleIDField
                            runningAppPicker
                        }
                        HStack(spacing: 8) { appRuleActions }
                    }
                }

                ForEach(settings.excludedBundleIDs, id: \.self) { bid in
                    HStack {
                        Text(bid).font(M.Fonts.mono(11)).foregroundStyle(M.ink)
                        Spacer()
                        Tool("trash", L10n.t("popactions.apps.remove_excluded", lang: lang), side: 24) {
                            update { $0.excludedBundleIDs.removeAll { $0 == bid } }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(M.over, in: M.shape(8))
                }

                ForEach(settings.appOverrides) { rule in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(rule.displayName ?? rule.bundleID)
                                    .font(M.Fonts.label)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(M.ink)
                                Text(rule.bundleID)
                                    .font(M.Fonts.mono(10.5))
                                    .foregroundStyle(M.sub)
                            }
                            Spacer()
                            Toggle(
                                L10n.t("popactions.apps.override_disabled", lang: lang),
                                isOn: Binding(
                                    get: { rule.disabled },
                                    set: { val in
                                        update { st in
                                            if let idx = st.appOverrides.firstIndex(where: { $0.id == rule.id }) {
                                                st.appOverrides[idx].disabled = val
                                            }
                                        }
                                    }
                                )
                            )
                            .toggleStyle(.switch)
                            .controlSize(.small)

                            Tool("trash", L10n.t("popactions.apps.override_remove", lang: lang), side: 24) {
                                update { $0.appOverrides.removeAll { $0.id == rule.id } }
                            }
                        }

                        if !rule.disabled {
                            let selectedForApp = rule.customActions ?? settings.enabledActions
                            FlowChipLayout(spacing: 5, rowSpacing: 5) {
                                ForEach(PopActionKind.allCases) { act in
                                    let on = selectedForApp.contains(act)
                                    Button {
                                        update { st in
                                            guard let idx = st.appOverrides.firstIndex(where: { $0.id == rule.id }) else { return }
                                            var list = st.appOverrides[idx].customActions ?? st.enabledActions
                                            if list.contains(act) {
                                                list.removeAll { $0 == act }
                                            } else {
                                                list.append(act)
                                            }
                                            st.appOverrides[idx].customActions = list
                                        }
                                    } label: {
                                        Text(L10n.t(act.localizationKey, lang: lang))
                                            .font(M.Fonts.caption)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(on ? Color.white : M.sub)
                                            .padding(.horizontal, 8)
                                            .frame(height: 24)
                                            .background(on ? M.primaryFill : M.card, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(10)
                    .background(M.over, in: M.shape(10))
                }
            }
        }
    }

    // MARK: - Excluded Browser Domains

    private var excludedDomainsSection: some View {
        FlagshipSectionCard(
            title: L10n.t("popactions.domains.title", lang: lang),
            icon: "globe.badge.chevron.backward",
            tint: FlagshipPalette.amber
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Glyph("lock.shield", 12).foregroundStyle(M.sub)
                    Text(L10n.t("popactions.domains.privacy_notice", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    TextField(L10n.t("popactions.domains.placeholder", lang: lang), text: $newExcludedDomain)
                        .textFieldStyle(.plain)
                        .font(M.Fonts.mono(11.5))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(M.over, in: M.shape(8))
                        .onSubmit { addExcludedDomain() }
                    Action("plus", L10n.t("popactions.domains.add", lang: lang), kind: .soft) {
                        addExcludedDomain()
                    }
                    .fixedSize()
                }

                if !domainValidationError.isEmpty {
                    Text(domainValidationError)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.danger)
                }

                if settings.excludedDomains.isEmpty {
                    Text(L10n.t("popactions.domains.empty", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .padding(.vertical, 4)
                } else {
                    ForEach(settings.excludedDomains, id: \.self) { domain in
                        HStack {
                            Text(domain).font(M.Fonts.mono(11)).foregroundStyle(M.ink)
                            Spacer()
                            Tool("trash", L10n.t("popactions.domains.remove", lang: lang), side: 24) {
                                update { $0.excludedDomains.removeAll { $0 == domain } }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(M.over, in: M.shape(8))
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func addExcludedDomain() {
        guard let normalized = PopDomainMatcher.normalizePattern(newExcludedDomain) else {
            domainValidationError = L10n.t("popactions.domains.err_invalid", lang: lang)
            return
        }
        domainValidationError = ""
        update { st in
            if !st.excludedDomains.contains(normalized) {
                st.excludedDomains.append(normalized)
            }
        }
        newExcludedDomain = ""
    }

    private func addCustomAction() {
        let name = newCustomName.trimmingCharacters(in: .whitespacesAndNewlines)
        let template = newCustomTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        switch PopCustomActionValidator.validate(name: name, urlTemplate: template) {
        case .success:
            customValidationError = ""
            update { st in
                st.customActions.append(PopCustomAction(name: name, urlTemplate: template))
            }
            newCustomName = ""
            newCustomTemplate = ""
        case .failure(let err):
            switch err {
            case .emptyName:
                customValidationError = L10n.t("popactions.custom.err_empty_name", lang: lang)
            case .emptyTemplate:
                customValidationError = L10n.t("popactions.custom.err_empty_template", lang: lang)
            case .missingPlaceholder:
                customValidationError = L10n.t("popactions.custom.err_missing_placeholder", lang: lang)
            case .unsupportedScheme:
                customValidationError = L10n.t("popactions.custom.err_unsupported_scheme", lang: lang)
            case .invalidURL:
                customValidationError = L10n.t("popactions.custom.err_invalid_url", lang: lang)
            }
        }
    }

    private func runBarItem(_ item: PopBarActionItem) {
        switch item {
        case .builtIn(let act):
            lastResult = PopActionsBroker.shared.executeAction(act, on: sampleText, performSideEffects: true)
        case .custom(let custom):
            lastResult = PopActionsBroker.shared.executeCustomAction(custom, on: sampleText, performSideEffects: true)
        }
        if let res = lastResult {
            appState.showToast(res.summary)
        }
    }

    private func createActionGroup() {
        let trimmed = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            groupValidationError = L10n.t("popactions.groups.err_empty_name", lang: lang)
            return
        }
        groupValidationError = ""
        update { st in
            _ = st.addActionGroup(name: trimmed)
        }
        newGroupName = ""
    }

    private func saveGroupRename(groupID: UUID) {
        let trimmed = editingGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            groupValidationError = L10n.t("popactions.groups.err_empty_name", lang: lang)
            return
        }
        groupValidationError = ""
        update { st in
            _ = st.renameActionGroup(id: groupID, to: trimmed)
        }
        editingGroupID = nil
        editingGroupName = ""
    }

    private func itemTitle(_ item: PopBarActionItem) -> String {
        switch item {
        case .builtIn(let kind):
            return L10n.t(kind.localizationKey, lang: lang)
        case .custom(let custom):
            return custom.name
        }
    }

    private func runtimeStatusLabel(_ status: PopActionsRuntimeStatus) -> String {
        switch status {
        case .active: return L10n.t("popactions.status.active", lang: lang)
        case .disabled: return L10n.t("popactions.status.disabled", lang: lang)
        case .missingAccessibility: return L10n.t("popactions.status.missing_accessibility", lang: lang)
        case .tapFailed: return L10n.t("popactions.status.tap_failed", lang: lang)
        }
    }

    private func samplePresetChip(_ title: String, _ text: String) -> some View {
        Button {
            sampleText = text
            lastResult = nil
        } label: {
            Text(title)
                .font(M.Fonts.caption)
                .fontWeight(.semibold)
                .foregroundStyle(M.ink)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(M.over, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func syncLocalizer() {
        let currentLang = appState.lang
        PopActionsBroker.shared.localizeString = { key in
            L10n.t(key, lang: currentLang)
        }
    }

    private func refreshState() {
        settings = PopActionsBroker.shared.currentSettings()
        runtimeStatus = PopActionsBroker.shared.runtimeStatus()
        runningApps = PopActionsBroker.shared.runningApplications()
    }

    private func update(_ mutate: (inout PopActionsSettings) -> Void) {
        PopActionsBroker.shared.updateSettings(mutate)
        refreshState()
    }
}

struct PopActionsPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @State private var settings = PopActionsBroker.shared.currentSettings()
    @State private var runtimeStatus = PopActionsBroker.shared.runtimeStatus()

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Glyph("cursorarrow.click.2", 15).foregroundStyle(M.accent)
                Text(L10n.t("popactions.compact.title", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Spacer()
                StatusPill(label: statusLabel, tone: statusTone)
            }
            FlagshipToggleRow(
                icon: "sparkles.rectangle.stack",
                title: L10n.t("popactions.compact.toggle_title", lang: lang),
                subtitle: L10n.tf("popactions.compact.active_count_fmt", lang: lang, settings.enabledActions.count),
                isOn: Binding(
                    get: { settings.enabled },
                    set: { v in
                        PopActionsBroker.shared.updateSettings { $0.enabled = v }
                        settings = PopActionsBroker.shared.currentSettings()
                        runtimeStatus = PopActionsBroker.shared.runtimeStatus()
                    }
                )
            )
        }
        .padding(14)
        .onAppear {
            settings = PopActionsBroker.shared.currentSettings()
            runtimeStatus = PopActionsBroker.shared.runtimeStatus()
        }
    }

    private var statusLabel: String {
        switch runtimeStatus {
        case .active: return L10n.t("popactions.status.active", lang: lang)
        case .disabled: return L10n.t("popactions.status.disabled", lang: lang)
        case .missingAccessibility: return L10n.t("popactions.status.missing_accessibility", lang: lang)
        case .tapFailed: return L10n.t("popactions.status.tap_failed", lang: lang)
        }
    }

    private var statusTone: StatusPill.Tone {
        switch runtimeStatus {
        case .active: return .ok
        case .disabled: return .neutral
        case .missingAccessibility, .tapFailed: return .warn
        }
    }
}
