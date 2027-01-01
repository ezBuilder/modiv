import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - TextExpanderFlagshipModule (#15 TextExpander + Espanso Replacement)

@MainActor
public struct TextExpanderFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.expanderID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(TextExpanderStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(TextExpanderPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let st = TextExpanderBroker.shared.currentSettings()
        let lang = AppLanguage.system.resolved()
        return st.enabled
            ? L10nExpanderTables.tf("expander.menubar.on_fmt", lang: lang, st.totalSavedKeystrokes)
            : L10nExpanderTables.t("expander.menubar.off", lang: lang)
    }

    public func estimatedMemoryBytes() -> UInt64 {
        TextExpanderBroker.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        let vault = host.vault
        let pid = Self.pluginID
        TextExpanderBroker.shared.onBackupCorruptState = { raw in
            (try? vault.setKV(pluginID: pid, key: ResilientPersistenceGuard.backupKVKey(for: "expander_state_json"), value: raw)) != nil
        }
        TextExpanderBroker.shared.onPersistState = { json in
            try? vault.setKV(pluginID: pid, key: "expander_state_json", value: json)
        }
        TextExpanderBroker.shared.onFillInRequested = { request in
            Task { @MainActor in
                let lang = AppLanguage.system.resolved()
                ExpanderFillInPanelController.shared.present(
                    request: request,
                    lang: lang,
                    onSubmit: { values in
                        TextExpanderBroker.shared.completeFillIn(request: request, values: values)
                    },
                    onCancel: {
                        TextExpanderBroker.shared.cancelFillIn(request: request)
                    }
                )
            }
        }
        if let json = try? vault.getKV(pluginID: pid, key: "expander_state_json"), !json.isEmpty {
            TextExpanderBroker.shared.importJSON(json)
        }
        TextExpanderBroker.shared.start()
    }

    public func suspend() {
        ExpanderFillInPanelController.shared.dismissSilently()
        TextExpanderBroker.shared.stop()
    }

    public func teardown() {
        ExpanderFillInPanelController.shared.dismissSilently()
        TextExpanderBroker.shared.teardown()
    }
}

// MARK: - Studio Tabs

enum ExpanderStudioTab: String, CaseIterable, Identifiable {
    case snippets
    case stats
    case exclusions

    var id: String { rawValue }
}

private struct RunningAppOption: Identifiable, Hashable {
    let id: String
    let name: String
}

// MARK: - TextExpanderStudioView

struct TextExpanderStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var activeTab: ExpanderStudioTab
    @State private var snippets: [TextSnippet] = TextExpanderBroker.shared.currentSnippets()
    @State private var settings: TextExpanderSettings = TextExpanderBroker.shared.currentSettings()

    init(
        host: PluginHost,
        appState: ModivAppState,
        availableWidth: CGFloat,
        initialTab: ExpanderStudioTab = .snippets
    ) {
        self.host = host
        self.appState = appState
        self.availableWidth = availableWidth
        self._activeTab = State(initialValue: initialTab)
    }
    @State private var runtimeStatus: TextExpanderRuntimeStatus = TextExpanderBroker.shared.currentRuntimeStatus()
    @State private var selectedID: UUID?
    @State private var testInput: String = ""
    @State private var testOutput: String = ""
    @State private var selectedRunningBundleID: String = ""
    @State private var manualBundleID: String = ""
    @State private var runningApps: [RunningAppOption] = []

    private var lang: ResolvedLanguage { appState.lang }

    private var allConflicts: [ExpanderAbbreviationConflict] {
        ExpanderConflictDetector.detectConflicts(in: snippets)
    }

    private var selectedIndex: Int? {
        guard let id = selectedID ?? snippets.first?.id else { return nil }
        return snippets.firstIndex(where: { $0.id == id })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            kpiRow
            tabAndStatusRow

            switch activeTab {
            case .snippets:
                snippetsTabContent
            case .stats:
                statsTabContent
            case .exclusions:
                exclusionsTabContent
            }
        }
        .onAppear {
            snippets = TextExpanderBroker.shared.currentSnippets()
            settings = TextExpanderBroker.shared.currentSettings()
            runtimeStatus = TextExpanderBroker.shared.currentRuntimeStatus()
            if selectedID == nil { selectedID = snippets.first?.id }
            refreshRunningApps()
        }
    }

    // MARK: - KPI & Tab Header

    private var kpiRow: some View {
        HStack(spacing: 12) {
            FlagshipKPITile(
                icon: "text.cursor",
                tint: M.accent,
                title: L10nExpanderTables.t("expander.kpi.snippets", lang: lang),
                value: "\(snippets.count)",
                subtitle: L10nExpanderTables.t("expander.kpi.snippets_sub", lang: lang)
            )
            FlagshipKPITile(
                icon: "bolt.fill",
                tint: M.ok,
                title: L10nExpanderTables.t("expander.kpi.saved", lang: lang),
                value: "\(settings.totalSavedKeystrokes)",
                subtitle: L10nExpanderTables.tf("expander.kpi.saved_sub_fmt", lang: lang, settings.totalExpansions)
            )
            FlagshipKPITile(
                icon: allConflicts.isEmpty ? "checkmark.shield.fill" : "exclamationmark.triangle.fill",
                tint: allConflicts.isEmpty ? M.ok : M.warn,
                title: L10nExpanderTables.t("expander.kpi.conflicts", lang: lang),
                value: allConflicts.isEmpty
                    ? L10nExpanderTables.t("expander.kpi.conflicts_ok", lang: lang)
                    : L10nExpanderTables.tf("expander.kpi.conflicts_warn_fmt", lang: lang, allConflicts.count),
                subtitle: L10nExpanderTables.t(
                    runtimeStatus.secureInputActive ? "expander.status.secure_active" : "expander.status.secure_guarded",
                    lang: lang
                )
            )
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var tabAndStatusRow: some View {
        HStack(spacing: 8) {
            ForEach(ExpanderStudioTab.allCases) { tab in
                let isSelected = activeTab == tab
                let title: String = {
                    switch tab {
                    case .snippets:
                        return L10nExpanderTables.t("expander.tab.snippets", lang: lang)
                    case .stats:
                        return L10nExpanderTables.t("expander.tab.stats", lang: lang)
                    case .exclusions:
                        return "\(L10nExpanderTables.t("expander.tab.exclusions", lang: lang)) (\(settings.excludedBundleIDs.count))"
                    }
                }()
                let iconName: String = {
                    switch tab {
                    case .snippets: return "text.quote"
                    case .stats: return "chart.bar"
                    case .exclusions: return "nosign"
                    }
                }()
                Button {
                    activeTab = tab
                    if tab == .stats {
                        snippets = TextExpanderBroker.shared.currentSnippets()
                        settings = TextExpanderBroker.shared.currentSettings()
                    } else if tab == .exclusions {
                        refreshRunningApps()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Glyph(iconName, 12)
                        Text(title)
                            .font(M.Fonts.caption)
                            .fontWeight(.semibold)
                    }
                    .foregroundStyle(isSelected ? .white : M.sub)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(isSelected ? M.primaryFill : M.over, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 8)

            StatusPill(
                label: L10nExpanderTables.t(
                    runtimeStatus.secureInputActive ? "expander.status.secure_active" : "expander.status.secure_guarded",
                    lang: lang
                ),
                icon: "lock.shield",
                tone: runtimeStatus.secureInputActive ? .danger : .ok
            )

            if settings.respectCJKIME {
                StatusPill(
                    label: L10nExpanderTables.t("expander.status.cjk_safe", lang: lang),
                    icon: "globe",
                    tone: .accent
                )
            }
        }
    }

    // MARK: - Snippets Tab

    private var snippetsTabContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !allConflicts.isEmpty {
                HStack(spacing: 8) {
                    Glyph("exclamationmark.triangle.fill", 14).foregroundStyle(M.warn)
                    Text(L10nExpanderTables.tf("expander.conflict.banner_title_fmt", lang: lang, allConflicts.count))
                        .font(M.Fonts.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(M.ink)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(M.warn.opacity(0.14), in: M.shape(10))
            }

            HStack(alignment: .top, spacing: 14) {
                snippetSidebar
                snippetEditorPane
            }
        }
    }

    private var snippetSidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10nExpanderTables.t("expander.list.title", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Spacer()
                Tool("plus", L10nExpanderTables.t("expander.list.new", lang: lang), side: 26) {
                    let item = TextSnippet(
                        trigger: ";new",
                        title: L10nExpanderTables.t("expander.list.new_title", lang: lang),
                        body: L10nExpanderTables.t("expander.list.new_body", lang: lang)
                    )
                    snippets.insert(item, at: 0)
                    selectedID = item.id
                    saveSnippets()
                }
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(snippets) { item in
                        snippetSidebarRow(item)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: min(230, max(190, availableWidth * 0.28)))
        .elevatedCard(14)
    }

    private func snippetSidebarRow(_ item: TextSnippet) -> some View {
        let active = (selectedID ?? snippets.first?.id) == item.id
        let itemConflicts = ExpanderConflictDetector.conflicts(for: item.id, in: allConflicts)
        let hasFillIn = ExpanderFillInParser.hasFillInFields(item.body)

        return Button { selectedID = item.id } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(item.trigger)
                            .font(M.Fonts.mono(12))
                            .fontWeight(.semibold)
                            .foregroundStyle(active ? .white : (item.enabled ? M.accent : M.muted))
                            .lineLimit(1)
                        if hasFillIn {
                            Text(L10nExpanderTables.t("expander.list.fill_badge", lang: lang))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(active ? Color.white.opacity(0.92) : M.ok)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    active ? Color.white.opacity(0.18) : M.ok.opacity(0.14),
                                    in: Capsule()
                                )
                        }
                    }
                    Text(L10nExpanderTables.snippetTitle(for: item.title, lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(active ? Color.white.opacity(0.86) : M.sub)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if !itemConflicts.isEmpty {
                    Glyph("exclamationmark.triangle.fill", 12)
                        .foregroundStyle(active ? .white : M.warn)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .opacity(item.enabled ? 1.0 : 0.62)
            .background(active ? M.primaryFill : M.over, in: M.shape(10))
        }
        .buttonStyle(.plain)
    }

    private var snippetEditorPane: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                FlagshipToggleRow(
                    icon: "keyboard",
                    title: L10nExpanderTables.t("expander.engine.title", lang: lang),
                    subtitle: L10nExpanderTables.t("expander.engine.subtitle", lang: lang),
                    isOn: Binding(
                        get: { settings.enabled },
                        set: { v in
                            settings.enabled = v
                            TextExpanderBroker.shared.updateSettings { $0.enabled = v }
                        }
                    )
                )

                FlagshipToggleRow(
                    icon: "character.book.closed",
                    title: L10nExpanderTables.t("expander.ime.title", lang: lang),
                    subtitle: L10nExpanderTables.t("expander.ime.subtitle", lang: lang),
                    isOn: Binding(
                        get: { settings.respectCJKIME },
                        set: { v in
                            settings.respectCJKIME = v
                            TextExpanderBroker.shared.updateSettings { $0.respectCJKIME = v }
                        }
                    )
                )

                if let idx = selectedIndex {
                    let current = snippets[idx]
                    let currentConflicts = ExpanderConflictDetector.conflicts(for: current.id, in: allConflicts)
                    let currentResolvedBody = ExpanderNestedSnippetResolver.resolve(
                        body: current.body,
                        rootSnippetID: current.id,
                        snippets: snippets
                    )
                    let currentFillFields = ExpanderFillInParser.parseFields(in: currentResolvedBody)

                    FlagshipSectionCard(
                        title: L10nExpanderTables.t("expander.editor.title", lang: lang),
                        icon: "pencil.line",
                        tint: M.accent
                    ) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                TextField(
                                    L10nExpanderTables.t("expander.editor.trigger_hint", lang: lang),
                                    text: Binding(
                                        get: { snippets[idx].trigger },
                                        set: { snippets[idx].trigger = $0; saveSnippets() }
                                    )
                                )
                                .textFieldStyle(.plain)
                                .font(M.Fonts.mono(12.5))
                                .foregroundStyle(M.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(M.over, in: M.shape(8))
                                .frame(width: 148)

                                TextField(
                                    L10nExpanderTables.t("expander.editor.title_hint", lang: lang),
                                    text: Binding(
                                        get: { L10nExpanderTables.snippetTitle(for: snippets[idx].title, lang: lang) },
                                        set: { snippets[idx].title = L10nExpanderTables.storedSnippetTitle(from: $0, lang: lang); saveSnippets() }
                                    )
                                )
                                .textFieldStyle(.plain)
                                .font(M.Fonts.body)
                                .foregroundStyle(M.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(M.over, in: M.shape(8))
                            }

                            HStack(spacing: 16) {
                                Toggle(
                                    L10nExpanderTables.t("expander.editor.enabled", lang: lang),
                                    isOn: Binding(
                                        get: { snippets[idx].enabled },
                                        set: { snippets[idx].enabled = $0; saveSnippets() }
                                    )
                                )
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .font(M.Fonts.caption)

                                Toggle(
                                    L10nExpanderTables.t("expander.editor.case_sensitive", lang: lang),
                                    isOn: Binding(
                                        get: { snippets[idx].caseSensitive },
                                        set: { snippets[idx].caseSensitive = $0; saveSnippets() }
                                    )
                                )
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .font(M.Fonts.caption)

                                Spacer()
                            }

                            if !currentConflicts.isEmpty {
                                VStack(alignment: .leading, spacing: 5) {
                                    ForEach(currentConflicts) { conflict in
                                        HStack(spacing: 6) {
                                            Glyph("exclamationmark.triangle.fill", 12).foregroundStyle(M.warn)
                                            Text(conflictMessage(for: conflict, snippetID: current.id))
                                                .font(M.Fonts.caption)
                                                .foregroundStyle(M.ink)
                                            Spacer()
                                        }
                                    }
                                }
                                .padding(10)
                                .background(M.warn.opacity(0.14), in: M.shape(9))
                            }

                            TextEditor(text: Binding(
                                get: { snippets[idx].body },
                                set: { snippets[idx].body = $0; saveSnippets() }
                            ))
                            .font(M.Fonts.mono(12))
                            .foregroundStyle(M.ink)
                            .scrollContentBackground(.hidden)
                            .frame(height: 108)
                            .padding(8)
                            .background(M.over, in: M.shape(10))

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(["{{date}}", "{{time}}", "{{clipboard}}", "{{cursor}}", "{{uuid}}"], id: \.self) { token in
                                        tokenChip(label: token) {
                                            snippets[idx].body += token
                                            saveSnippets()
                                        }
                                    }
                                    tokenChip(
                                        label: L10nExpanderTables.t("expander.editor.insert_fill", lang: lang),
                                        tint: M.ok
                                    ) {
                                        snippets[idx].body += L10nExpanderTables.t("expander.editor.fill_token", lang: lang)
                                        saveSnippets()
                                    }
                                    tokenChip(
                                        label: L10nExpanderTables.t("expander.editor.insert_choice", lang: lang),
                                        tint: M.ok
                                    ) {
                                        snippets[idx].body += L10nExpanderTables.t("expander.editor.choice_token", lang: lang)
                                        saveSnippets()
                                    }
                                    tokenChip(
                                        label: L10nExpanderTables.t("expander.editor.insert_date", lang: lang),
                                        tint: M.ok
                                    ) {
                                        snippets[idx].body += L10nExpanderTables.t("expander.editor.date_token", lang: lang)
                                        saveSnippets()
                                    }
                                    tokenChip(
                                        label: L10nExpanderTables.t("expander.editor.insert_snippet", lang: lang),
                                        tint: M.accent
                                    ) {
                                        snippets[idx].body += L10nExpanderTables.t("expander.editor.snippet_ref", lang: lang)
                                        saveSnippets()
                                    }
                                }
                            }

                            HStack(spacing: 8) {
                                Action("doc.on.clipboard", L10nExpanderTables.t("expander.editor.copy_yaml", lang: lang), kind: .soft) {
                                    let yaml = TextExpanderMatcher.exportEspansoYAML(snippets)
                                    ClipboardProBroker.shared.copyPlainString(yaml)
                                    appState.showToast(L10nExpanderTables.t("expander.editor.yaml_copied", lang: lang))
                                }

                                if !currentFillFields.isEmpty {
                                    Action("rectangle.and.pencil.and.ellipsis", L10nExpanderTables.t("expander.editor.preview_fill", lang: lang), kind: .selected) {
                                        let req = ExpanderFillInRequest(
                                            snippet: current,
                                            fields: currentFillFields,
                                            clipboardText: L10nExpanderTables.t("expander.sandbox.sample_clip", lang: lang),
                                            triggerDeletionCount: ExpanderCharacterMetrics.triggerDeletionCount(for: current.trigger),
                                            previousAppPID: nil
                                        )
                                        ExpanderFillInPanelController.shared.present(
                                            request: req,
                                            lang: lang,
                                            onSubmit: { values in
                                                let out = TextExpanderMatcher.expand(
                                                    snippet: current,
                                                    clipboardText: req.clipboardText,
                                                    fillInValues: values,
                                                    snippets: snippets
                                                )
                                                testOutput = out.text
                                            },
                                            onCancel: {}
                                        )
                                    }
                                }

                                Spacer()
                                if snippets.count > 1 {
                                    Tool("trash", L10nExpanderTables.t("expander.editor.delete", lang: lang), side: 28) {
                                        snippets.remove(at: idx)
                                        selectedID = snippets.first?.id
                                        saveSnippets()
                                    }
                                }
                            }
                        }
                    }
                }

                FlagshipSectionCard(
                    title: L10nExpanderTables.t("expander.sandbox.title", lang: lang),
                    icon: "play.rectangle",
                    tint: M.ok
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField(L10nExpanderTables.t("expander.sandbox.hint", lang: lang), text: $testInput)
                            .textFieldStyle(.plain)
                            .font(M.Fonts.body)
                            .foregroundStyle(M.ink)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(M.over, in: M.shape(8))
                            .onChange(of: testInput) { _, newVal in
                                var m = TextExpanderMatcher()
                                for ch in newVal {
                                    if let hit = m.appendCharacter(ch, snippets: snippets) {
                                        let resolvedHitBody = ExpanderNestedSnippetResolver.resolve(
                                            body: hit.body,
                                            rootSnippetID: hit.id,
                                            snippets: snippets
                                        )
                                        let fields = ExpanderFillInParser.parseFields(in: resolvedHitBody)
                                        let defaults = ExpanderFillInParser.defaultValues(for: fields)
                                        let out = TextExpanderMatcher.expand(
                                            snippet: hit,
                                            clipboardText: L10nExpanderTables.t("expander.sandbox.sample_clip", lang: lang),
                                            fillInValues: fields.isEmpty ? nil : defaults,
                                            snippets: snippets
                                        )
                                        testOutput = out.text
                                        return
                                    }
                                }
                            }
                        if !testOutput.isEmpty {
                            Text(testOutput)
                                .font(M.Fonts.mono(11.5))
                                .foregroundStyle(M.ink)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(M.over, in: M.shape(9))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Stats Tab

    private var sortedStatsSnippets: [TextSnippet] {
        snippets.sorted { lhs, rhs in
            if lhs.usageCount != rhs.usageCount { return lhs.usageCount > rhs.usageCount }
            if lhs.savedCharacters != rhs.savedCharacters { return lhs.savedCharacters > rhs.savedCharacters }
            return lhs.trigger.localizedCaseInsensitiveCompare(rhs.trigger) == .orderedAscending
        }
    }

    private var statsTabContent: some View {
        let ordered = sortedStatsSnippets
        let hasAnyStats = ordered.contains { $0.usageCount > 0 || $0.savedCharacters > 0 }
        let maxCount = max(1, ordered.map(\.usageCount).max() ?? 1)

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                FlagshipSectionCard(
                    title: L10nExpanderTables.t("expander.stats.title", lang: lang),
                    icon: "chart.bar.xaxis",
                    tint: M.accent
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(L10nExpanderTables.t("expander.stats.subtitle", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)

                        HStack(spacing: 10) {
                            StatusPill(
                                label: L10nExpanderTables.tf("expander.stats.total_expansions_fmt", lang: lang, settings.totalExpansions),
                                icon: "arrow.triangle.2.circlepath",
                                tone: .accent
                            )
                            StatusPill(
                                label: L10nExpanderTables.tf("expander.stats.total_saved_fmt", lang: lang, settings.totalSavedKeystrokes),
                                icon: "bolt.fill",
                                tone: .ok
                            )
                            Spacer()
                            Action("arrow.counterclockwise", L10nExpanderTables.t("expander.stats.reset", lang: lang), kind: .soft) {
                                TextExpanderBroker.shared.resetStats()
                                snippets = TextExpanderBroker.shared.currentSnippets()
                                settings = TextExpanderBroker.shared.currentSettings()
                                appState.showToast(L10nExpanderTables.t("expander.stats.reset_toast", lang: lang))
                            }
                        }

                        if !hasAnyStats {
                            VStack(spacing: 6) {
                                Text(L10nExpanderTables.t("expander.stats.empty_title", lang: lang))
                                    .font(M.Fonts.body)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(M.ink)
                                Text(L10nExpanderTables.t("expander.stats.empty_sub", lang: lang))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                            .background(M.over, in: M.shape(10))
                        } else {
                            VStack(spacing: 6) {
                                ForEach(ordered) { item in
                                    statsRow(item: item, maxCount: maxCount)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func statsRow(item: TextSnippet, maxCount: Int) -> some View {
        let ratio = item.usageCount > 0 ? max(0.06, Double(item.usageCount) / Double(maxCount)) : 0

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(item.trigger)
                    .font(M.Fonts.mono(12))
                    .fontWeight(.semibold)
                    .foregroundStyle(item.usageCount > 0 ? M.accent : M.muted)
                    .lineLimit(1)
                Text(L10nExpanderTables.snippetTitle(for: item.title, lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(L10nExpanderTables.tf("expander.stats.expansions_fmt", lang: lang, item.usageCount))
                    .font(M.Fonts.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                Text(L10nExpanderTables.tf("expander.stats.saved_fmt", lang: lang, item.savedCharacters))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(M.ink.opacity(0.08))
                        .frame(height: 5)
                    if ratio > 0 {
                        Capsule()
                            .fill(M.accent)
                            .frame(width: geo.size.width * ratio, height: 5)
                    }
                }
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(M.over, in: M.shape(9))
    }

    // MARK: - Excluded Apps Tab

    private var exclusionsTabContent: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                FlagshipSectionCard(
                    title: L10nExpanderTables.t("expander.excl.title", lang: lang),
                    icon: "nosign",
                    tint: M.warn
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(L10nExpanderTables.t("expander.excl.subtitle", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)

                        // Add from running apps
                        HStack(spacing: 8) {
                            Picker("", selection: $selectedRunningBundleID) {
                                Text(L10nExpanderTables.t("expander.excl.pick_running", lang: lang)).tag("")
                                ForEach(runningApps) { app in
                                    Text("\(app.name) (\(app.id))").tag(app.id)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(M.over, in: M.shape(8))

                            Action("plus.circle", L10nExpanderTables.t("expander.excl.add_running", lang: lang), kind: .selected) {
                                guard !selectedRunningBundleID.isEmpty else { return }
                                addExcludedBundle(selectedRunningBundleID)
                                selectedRunningBundleID = ""
                            }
                        }

                        // Add manually by Bundle ID
                        HStack(spacing: 8) {
                            TextField(L10nExpanderTables.t("expander.excl.bundle_hint", lang: lang), text: $manualBundleID)
                                .textFieldStyle(.plain)
                                .font(M.Fonts.mono(12))
                                .foregroundStyle(M.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(M.over, in: M.shape(8))
                                .onSubmit {
                                    addExcludedBundle(manualBundleID)
                                    manualBundleID = ""
                                }

                            Action("plus", L10nExpanderTables.t("expander.excl.add_bundle", lang: lang), kind: .soft) {
                                addExcludedBundle(manualBundleID)
                                manualBundleID = ""
                            }

                            Action("arrow.counterclockwise", L10nExpanderTables.t("expander.excl.reset_defaults", lang: lang), kind: .soft) {
                                TextExpanderBroker.shared.resetExcludedAppsToDefaults()
                                settings = TextExpanderBroker.shared.currentSettings()
                                appState.showToast(L10nExpanderTables.t("expander.excl.reset_toast", lang: lang))
                            }
                        }

                        if settings.excludedBundleIDs.isEmpty {
                            VStack(spacing: 6) {
                                Text(L10nExpanderTables.t("expander.excl.empty_title", lang: lang))
                                    .font(M.Fonts.body)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(M.ink)
                                Text(L10nExpanderTables.t("expander.excl.empty_sub", lang: lang))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                            .background(M.over, in: M.shape(10))
                        } else {
                            VStack(spacing: 6) {
                                ForEach(settings.excludedBundleIDs, id: \.self) { bundleID in
                                    excludedAppRow(bundleID: bundleID)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func excludedAppRow(bundleID: String) -> some View {
        let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        let displayName = appURL.map { FileManager.default.displayName(atPath: $0.path) } ?? bundleID

        return HStack(spacing: 10) {
            if let appURL {
                Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                    .resizable()
                    .frame(width: 22, height: 22)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(M.over)
                        .frame(width: 22, height: 22)
                    Glyph("app.dashed", 12).foregroundStyle(M.sub)
                }
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(displayName)
                    .font(M.Fonts.body)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                Text(bundleID)
                    .font(M.Fonts.mono(11))
                    .foregroundStyle(M.muted)
                    .lineLimit(1)
            }

            Spacer()

            Tool("trash", L10nExpanderTables.t("expander.excl.remove", lang: lang), side: 26) {
                TextExpanderBroker.shared.removeExcludedApp(bundleID)
                settings = TextExpanderBroker.shared.currentSettings()
                appState.showToast(L10nExpanderTables.t("expander.excl.removed_toast", lang: lang))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(M.over, in: M.shape(9))
    }

    // MARK: - Helpers

    private func tokenChip(label: String, tint: Color = M.accent, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(M.Fonts.mono(10.5))
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(tint.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func conflictMessage(for conflict: ExpanderAbbreviationConflict, snippetID: UUID) -> String {
        switch conflict.kind {
        case .duplicate:
            let otherTrigger = conflict.primarySnippetID == snippetID ? conflict.secondaryTrigger : conflict.primaryTrigger
            let otherTitle = conflict.primarySnippetID == snippetID ? conflict.secondaryTitle : conflict.primaryTitle
            return L10nExpanderTables.tf("expander.conflict.duplicate_fmt", lang: lang, otherTrigger, otherTitle)
        case .prefix:
            if conflict.primarySnippetID == snippetID {
                return L10nExpanderTables.tf(
                    "expander.conflict.prefix_blocks_fmt",
                    lang: lang,
                    conflict.secondaryTrigger,
                    conflict.secondaryTitle
                )
            } else {
                return L10nExpanderTables.tf(
                    "expander.conflict.prefix_blocked_by_fmt",
                    lang: lang,
                    conflict.primaryTrigger,
                    conflict.primaryTitle
                )
            }
        }
    }

    private func addExcludedBundle(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        TextExpanderBroker.shared.addExcludedApp(trimmed)
        settings = TextExpanderBroker.shared.currentSettings()
        appState.showToast(L10nExpanderTables.t("expander.excl.added_toast", lang: lang))
    }

    private func refreshRunningApps() {
        let myBundle = Bundle.main.bundleIdentifier?.lowercased() ?? ""
        var seen: Set<String> = []
        var list: [RunningAppOption] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bid = app.bundleIdentifier, !bid.isEmpty else { continue }
            let lower = bid.lowercased()
            if lower == myBundle || !seen.insert(lower).inserted { continue }
            list.append(RunningAppOption(id: bid, name: app.localizedName ?? bid))
        }
        runningApps = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func saveSnippets() {
        TextExpanderBroker.shared.updateSnippets(snippets)
    }
}

// MARK: - TextExpanderPopoverCompactView

struct TextExpanderPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @State private var snippets = TextExpanderBroker.shared.currentSnippets()

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        let conflicts = ExpanderConflictDetector.detectConflicts(in: snippets)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Glyph("text.cursor", 15).foregroundStyle(M.accent)
                Text(L10nExpanderTables.t("expander.pop.title", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Spacer()
                if !conflicts.isEmpty {
                    StatusPill(
                        label: L10nExpanderTables.tf("expander.kpi.conflicts_warn_fmt", lang: lang, conflicts.count),
                        icon: "exclamationmark.triangle.fill",
                        tone: .warn
                    )
                }
                StatusPill(label: "\(snippets.count)", tone: .accent)
            }
            ForEach(snippets.prefix(5)) { item in
                Button {
                    let resolvedItemBody = ExpanderNestedSnippetResolver.resolve(
                        body: item.body,
                        rootSnippetID: item.id,
                        snippets: snippets
                    )
                    let fields = ExpanderFillInParser.parseFields(in: resolvedItemBody)
                    let expanded = TextExpanderMatcher.expand(
                        snippet: item,
                        fillInValues: fields.isEmpty ? nil : ExpanderFillInParser.defaultValues(for: fields),
                        snippets: snippets
                    )
                    ClipboardProBroker.shared.copyPlainString(expanded.text)
                    appState.showToast(L10nExpanderTables.tf("expander.pop.copied_fmt", lang: lang, item.trigger))
                } label: {
                    HStack {
                        Text(item.trigger).font(M.Fonts.mono(11.5)).foregroundStyle(M.accent)
                        Text(L10nExpanderTables.snippetTitle(for: item.title, lang: lang)).font(M.Fonts.caption).foregroundStyle(M.ink).lineLimit(1)
                        Spacer()
                        Glyph("doc.on.doc", 11).foregroundStyle(M.sub)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(M.over, in: M.shape(9))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .onAppear { snippets = TextExpanderBroker.shared.currentSnippets() }
    }
}
