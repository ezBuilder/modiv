import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - AutoFolderFlagshipModule (#14 Hazel + A Better Finder Rename Replacement)

@MainActor
public struct AutoFolderFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.autoFolderID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(AutoFolderStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(AutoFolderPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let active = AutoFolderBroker.shared.currentRules().filter(\.enabled).count
        return L10n.tf("autofolder.menubar.summary", lang: AppLanguage.system.resolved(), active)
    }

    public func estimatedMemoryBytes() -> UInt64 {
        AutoFolderBroker.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        let vault = host.vault
        let pid = Self.pluginID
        AutoFolderBroker.shared.onBackupCorruptRules = { raw in
            (try? vault.setKV(pluginID: pid, key: ResilientPersistenceGuard.backupKVKey(for: "autofolder_rules_json"), value: raw)) != nil
        }
        AutoFolderBroker.shared.onPersistRules = { json in
            try? vault.setKV(pluginID: pid, key: "autofolder_rules_json", value: json)
        }
        if let json = try? vault.getKV(pluginID: pid, key: "autofolder_rules_json"), !json.isEmpty {
            AutoFolderBroker.shared.importRulesJSON(json)
        }
        AutoFolderBroker.shared.startWatchingEnabledRules()
    }

    public func suspend() {
        AutoFolderBroker.shared.stopAllWatchers()
    }

    public func teardown() {
        AutoFolderBroker.shared.teardown()
    }
}

// MARK: - Tabs & Filters

private enum AutoFolderTab: String, CaseIterable, Identifiable {
    case rules
    case batchRename
    case history

    var id: String { rawValue }
    func title(lang: ResolvedLanguage) -> String {
        switch self {
        case .rules: return L10n.t("autofolder.tab.rules", lang: lang)
        case .batchRename: return L10n.t("autofolder.tab.batch_rename", lang: lang)
        case .history: return L10n.t("autofolder.tab.history", lang: lang)
        }
    }
}

private enum AutoFolderHistoryFilter: String, CaseIterable, Identifiable {
    case all
    case executed
    case skipped
    case undone

    var id: String { rawValue }
    func title(lang: ResolvedLanguage) -> String {
        switch self {
        case .all: return L10n.t("autofolder.history.filter.all", lang: lang)
        case .executed: return L10n.t("autofolder.history.filter.executed", lang: lang)
        case .skipped: return L10n.t("autofolder.history.filter.skipped", lang: lang)
        case .undone: return L10n.t("autofolder.history.filter.undone", lang: lang)
        }
    }
}

// MARK: - Localization Helpers

private func localizedActionTitle(_ kind: AutoFolderActionKind, lang: ResolvedLanguage) -> String {
    L10n.t("autofolder.action.\(kind.rawValue)", lang: lang)
}

private func localizedMatchModeTitle(_ mode: AutoFolderMatchMode, lang: ResolvedLanguage) -> String {
    L10n.t("autofolder.cond.mode.\(mode.rawValue)", lang: lang)
}

private func localizedFieldTitle(_ field: AutoFolderConditionField, lang: ResolvedLanguage) -> String {
    L10n.t("autofolder.cond.field.\(field.rawValue)", lang: lang)
}

private func localizedSkipReason(_ reason: AutoFolderSkipReason, lang: ResolvedLanguage) -> String {
    L10n.t("autofolder.skip.\(reason.rawValue)", lang: lang)
}

private func localizedCaseMode(_ mode: BatchRenameCaseMode, lang: ResolvedLanguage) -> String {
    L10n.t("autofolder.rename.case.\(mode.rawValue)", lang: lang)
}

// MARK: - AutoFolderStudioView

struct AutoFolderStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var tab: AutoFolderTab = .rules
    @State private var rules: [AutoFolderRule] = AutoFolderBroker.shared.currentRules()
    @State private var currentPlan: AutoFolderPlan?
    @State private var selectedRuleID: UUID?
    @State private var undoLog: [AutoFolderUndoEntry] = AutoFolderBroker.shared.recentUndoLog()
    @State private var executionLog: [AutoFolderExecutionRecord] = AutoFolderBroker.shared.recentExecutionLog()
    @State private var historyFilter: AutoFolderHistoryFilter = .all

    @State private var renameURLs: [URL] = []
    @State private var renameSpec = BatchRenameSpec(includeDatePrefix: true, sequenceStart: 1, sequencePadding: 3)

    // Rule builder state
    @State private var showRuleBuilder: Bool = false
    @State private var newRuleName: String = ""
    @State private var newWatchPath: String = (NSHomeDirectory() as NSString).appendingPathComponent("Downloads")
    @State private var newDestPath: String = (NSHomeDirectory() as NSString).appendingPathComponent("Downloads/Sorted")
    @State private var newTagName: String = "Sorted"
    @State private var newRenameTemplate: String = "{date}_{name}"
    @State private var newActionKind: AutoFolderActionKind = .moveToFolder
    @State private var draftGroup: AutoFolderConditionGroup = AutoFolderConditionGroup(
        matchMode: .all,
        conditions: [AutoFolderCondition(field: .fileExtension, value: "pdf, png, jpg")],
        subgroups: []
    )

    private var lang: ResolvedLanguage { appState.lang }

    private var pendingUndoCount: Int {
        undoLog.filter { !$0.isUndone }.count
    }

    private var skippedLogCount: Int {
        executionLog.filter {
            if case .skipped = $0.outcome { return true }
            return false
        }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                FlagshipKPITile(
                    icon: "folder.badge.gearshape",
                    tint: M.accent,
                    title: L10n.t("autofolder.kpi.active_rules", lang: lang),
                    value: "\(rules.filter(\.enabled).count) / \(rules.count)",
                    subtitle: L10n.t("autofolder.kpi.active_rules_sub", lang: lang)
                )
                FlagshipKPITile(
                    icon: "arrow.uturn.backward.circle",
                    tint: M.ok,
                    title: L10n.t("autofolder.kpi.undoable", lang: lang),
                    value: "\(pendingUndoCount)",
                    subtitle: L10n.t("autofolder.kpi.undoable_sub", lang: lang)
                )
                FlagshipKPITile(
                    icon: "shield.lefthalf.filled",
                    tint: M.warn,
                    title: L10n.t("autofolder.kpi.skipped", lang: lang),
                    value: "\(skippedLogCount)",
                    subtitle: L10n.t("autofolder.kpi.skipped_sub", lang: lang)
                )
            }
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                ForEach(AutoFolderTab.allCases) { item in
                    let active = tab == item
                    Button { tab = item } label: {
                        Text(item.title(lang: lang))
                            .font(M.Fonts.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(active ? .white : M.ink)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(active ? M.primaryFill : M.over, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                if pendingUndoCount > 0 {
                    Action("arrow.uturn.backward", L10n.t("autofolder.rules.undo_last", lang: lang), kind: .soft) {
                        let restored = AutoFolderBroker.shared.undoLast(count: 10)
                        refreshLogs()
                        appState.showToast(L10n.tf("autofolder.rules.restored_toast", lang: lang, restored))
                    }
                }
            }

            ScrollView(.vertical, showsIndicators: false) {
                switch tab {
                case .rules:
                    rulesSection
                case .batchRename:
                    batchRenameSection
                case .history:
                    historySection
                }
            }
        }
        .onAppear {
            rules = AutoFolderBroker.shared.currentRules()
            refreshLogs()
        }
    }

    private func refreshLogs() {
        undoLog = AutoFolderBroker.shared.recentUndoLog()
        executionLog = AutoFolderBroker.shared.recentExecutionLog()
    }

    // MARK: - Rules Section

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            FlagshipSectionCard(
                title: L10n.t("autofolder.rules.title", lang: lang),
                icon: "wand.and.stars",
                tint: M.accent
            ) {
                VStack(spacing: 8) {
                    HStack {
                        Spacer()
                        Action(
                            showRuleBuilder ? "chevron.up" : "plus.circle.fill",
                            L10n.t("autofolder.rules.new_rule", lang: lang),
                            kind: .soft
                        ) {
                            showRuleBuilder.toggle()
                        }
                    }

                    if showRuleBuilder {
                        ruleBuilderCard
                    }

                    ForEach(Array(rules.enumerated()), id: \.element.id) { idx, rule in
                        ruleRowCard(index: idx, rule: rule)
                    }
                }
            }

            if let plan = currentPlan {
                previewSection(plan: plan)
            }
        }
    }

    private var ruleBuilderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField(L10n.t("autofolder.rules.rule_name", lang: lang), text: $newRuleName)
                    .textFieldStyle(.roundedBorder)
                TextField(L10n.t("autofolder.rules.watch_path", lang: lang), text: $newWatchPath)
                    .textFieldStyle(.roundedBorder)
                Action("folder", L10n.t("autofolder.rules.pick", lang: lang), kind: .soft) {
                    let p = NSOpenPanel()
                    p.canChooseFiles = false
                    p.canChooseDirectories = true
                    if p.runModal() == .OK, let u = p.url { newWatchPath = u.path }
                }
            }

            // Action selector
            HStack(spacing: 6) {
                ForEach(AutoFolderActionKind.allCases) { kind in
                    let active = newActionKind == kind
                    Button { newActionKind = kind } label: {
                        Text(localizedActionTitle(kind, lang: lang))
                            .font(M.Fonts.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(active ? .white : M.ink)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .frame(height: 26)
                            .background(active ? M.primaryFill : M.cell, in: M.shape(7))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Action target input
            HStack(spacing: 8) {
                switch newActionKind {
                case .moveToFolder:
                    TextField(L10n.t("autofolder.rules.dest_path", lang: lang), text: $newDestPath)
                        .textFieldStyle(.roundedBorder)
                    Action("folder", L10n.t("autofolder.rules.pick", lang: lang), kind: .soft) {
                        let p = NSOpenPanel()
                        p.canChooseFiles = false
                        p.canChooseDirectories = true
                        if p.runModal() == .OK, let u = p.url { newDestPath = u.path }
                    }
                case .addTag:
                    TextField(L10n.t("autofolder.rules.tag_name", lang: lang), text: $newTagName)
                        .textFieldStyle(.roundedBorder)
                case .renamePattern:
                    TextField(L10n.t("autofolder.rules.rename_template", lang: lang), text: $newRenameTemplate)
                        .textFieldStyle(.roundedBorder)
                case .moveToTrash:
                    Spacer()
                }
            }

            // Condition group builder (All / Any / None + 1-level subgroup)
            conditionGroupEditor(group: $draftGroup, allowSubgroup: true)

            HStack {
                Spacer()
                Action("plus", L10n.t("autofolder.rules.add_rule", lang: lang), kind: .primary) {
                    let title = newRuleName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalTitle = title.isEmpty
                        ? L10n.tf("autofolder.rules.custom_default", lang: lang, rules.count + 1)
                        : title
                    let rule = AutoFolderRule(
                        name: finalTitle,
                        watchPath: newWatchPath,
                        actionKind: newActionKind,
                        destinationPath: newDestPath,
                        tagName: newTagName,
                        renameTemplate: newRenameTemplate,
                        conditionGroup: draftGroup.normalizedOneLevel()
                    )
                    rules.append(rule)
                    AutoFolderBroker.shared.setRules(rules)
                    AutoFolderBroker.shared.startWatchingEnabledRules()
                    newRuleName = ""
                    draftGroup = AutoFolderConditionGroup(
                        matchMode: .all,
                        conditions: [AutoFolderCondition(field: .fileExtension, value: "pdf, png, jpg")],
                        subgroups: []
                    )
                    showRuleBuilder = false
                    appState.showToast(L10n.t("autofolder.rules.added_toast", lang: lang))
                }
            }
        }
        .padding(12)
        .background(M.over, in: M.shape(11))
    }

    private func conditionGroupEditor(
        group: Binding<AutoFolderConditionGroup>,
        allowSubgroup: Bool
    ) -> AnyView {
        AnyView(
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(
                    allowSubgroup
                        ? L10n.t("autofolder.cond.title", lang: lang)
                        : L10n.t("autofolder.cond.subgroup", lang: lang)
                )
                .font(M.Fonts.caption)
                .fontWeight(.semibold)
                .foregroundStyle(M.sub)

                ForEach(AutoFolderMatchMode.allCases) { mode in
                    let active = group.wrappedValue.matchMode == mode
                    Button {
                        group.wrappedValue.matchMode = mode
                    } label: {
                        Text(localizedMatchModeTitle(mode, lang: lang))
                            .font(M.Fonts.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(active ? .white : M.ink)
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .background(active ? M.primaryFill : M.cell, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Action("plus", L10n.t("autofolder.cond.add", lang: lang), kind: .soft) {
                    group.wrappedValue.conditions.append(
                        AutoFolderCondition(field: .nameContains, value: "")
                    )
                }

                if allowSubgroup {
                    Action("square.stack", L10n.t("autofolder.cond.add_group", lang: lang), kind: .soft) {
                        group.wrappedValue.subgroups.append(
                            AutoFolderConditionGroup(
                                matchMode: .any,
                                conditions: [AutoFolderCondition(field: .fileExtension, value: "")],
                                subgroups: []
                            )
                        )
                    }
                }
            }

            ForEach(group.wrappedValue.conditions.indices, id: \.self) { idx in
                HStack(spacing: 6) {
                    Picker("", selection: group.conditions[idx].field) {
                        ForEach(AutoFolderConditionField.allCases) { field in
                            Text(localizedFieldTitle(field, lang: lang)).tag(field)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 156)

                    Button {
                        group.wrappedValue.conditions[idx].negated.toggle()
                    } label: {
                        let negated = group.wrappedValue.conditions[idx].negated
                        Text(L10n.t("autofolder.cond.negate", lang: lang))
                            .font(M.Fonts.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(negated ? .white : M.sub)
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background(negated ? M.warn : M.cell, in: M.shape(6))
                    }
                    .buttonStyle(.plain)

                    TextField(
                        L10n.t("autofolder.cond.value_placeholder", lang: lang),
                        text: group.conditions[idx].value
                    )
                    .textFieldStyle(.roundedBorder)

                    Tool("minus.circle", L10n.t("autofolder.rules.delete", lang: lang), side: 22) {
                        group.wrappedValue.conditions.remove(at: idx)
                    }
                }
            }

            if allowSubgroup {
                ForEach(group.wrappedValue.subgroups.indices, id: \.self) { subIdx in
                    HStack(alignment: .top, spacing: 6) {
                        conditionGroupEditor(group: group.subgroups[subIdx], allowSubgroup: false)
                        Tool("xmark.circle", L10n.t("autofolder.rules.delete", lang: lang), side: 22) {
                            group.wrappedValue.subgroups.remove(at: subIdx)
                        }
                    }
                    .padding(8)
                    .background(M.cell.opacity(0.6), in: M.shape(8))
                }
            }
        }
        .padding(8)
        .background(M.cell.opacity(0.45), in: M.shape(9))
        )
    }

    private func ruleRowCard(index: Int, rule: AutoFolderRule) -> some View {
        let group = rule.effectiveConditionGroup
        let condCount = group.conditions.count + group.subgroups.reduce(0) { $0 + $1.conditions.count }
        let modeLabel = localizedMatchModeTitle(group.matchMode, lang: lang)

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                FlowChipLayout(spacing: 6, rowSpacing: 3, hugs: true) {
                    Text(L10nAutoFolderTables.ruleTitle(for: rule.name, lang: lang))
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    if condCount > 0 {
                        StatusPill(label: "\(modeLabel) · \(condCount)", tone: .accent)
                    }
                }
                Text("\(rule.watchPath)  |  \(localizedActionTitle(rule.actionKind, lang: lang))")
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .lineLimit(2)
            }
            Spacer()
            Action("eye", L10n.t("autofolder.rules.preview", lang: lang), kind: .soft) {
                selectedRuleID = rule.id
                Task {
                    let plan = await AutoFolderBroker.shared.planAsync(rule: rule)
                    currentPlan = plan
                    appState.showToast(
                        L10n.tf("autofolder.rules.preview_toast", lang: lang, plan.matchedItems.count, plan.skippedItems.count)
                    )
                }
            }
            Action("play.fill", L10n.t("autofolder.rules.run", lang: lang), kind: .primary) {
                Task {
                    let report = await AutoFolderBroker.shared.executeWithReportAsync(rule: rule)
                    refreshLogs()
                    currentPlan = await AutoFolderBroker.shared.planAsync(rule: rule)
                    let skippedCount = report.records.filter {
                        if case .skipped = $0.outcome { return true }
                        return false
                    }.count
                    appState.showToast(
                        L10n.tf("autofolder.rules.run_toast", lang: lang, report.executedEntries.count, skippedCount)
                    )
                }
            }
            Button {
                rules[index].enabled.toggle()
                AutoFolderBroker.shared.setRules(rules)
                AutoFolderBroker.shared.startWatchingEnabledRules()
            } label: {
                ModivSwitch(isOn: rule.enabled)
            }
            .buttonStyle(.plain)
            Tool("trash", L10n.t("autofolder.rules.delete", lang: lang), side: 24) {
                rules.removeAll { $0.id == rule.id }
                AutoFolderBroker.shared.setRules(rules)
            }
        }
        .padding(11)
        .background(M.over, in: M.shape(11))
    }

    private func previewSection(plan: AutoFolderPlan) -> some View {
        FlagshipSectionCard(
            title: L10n.tf(
                "autofolder.preview.title",
                lang: lang,
                plan.matchedItems.count,
                plan.skippedItems.count
            ),
            icon: "doc.text.magnifyingglass",
            tint: M.ok
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if plan.matchedItems.isEmpty && plan.skippedItems.isEmpty {
                    Text(L10n.t("autofolder.preview.empty", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                }

                if !plan.matchedItems.isEmpty {
                    Text(L10n.tf("autofolder.preview.matched_section", lang: lang, plan.matchedItems.count))
                        .font(M.Fonts.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(M.ok)

                    ForEach(plan.matchedItems.prefix(12)) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(URL(fileURLWithPath: item.sourcePath).lastPathComponent)
                                    .font(M.Fonts.label)
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)
                                Glyph("arrow.right", 10).foregroundStyle(M.accent)
                                Text(item.resolvedDestinationPath ?? item.targetDescription)
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.accent)
                                    .lineLimit(1)
                                Spacer()
                            }
                            if !item.matchedReasons.isEmpty {
                                Text(
                                    L10n.tf(
                                        "autofolder.preview.reason_prefix",
                                        lang: lang,
                                        item.matchedReasons.joined(separator: " & ")
                                    )
                                )
                                .font(M.Fonts.mono(10))
                                .foregroundStyle(M.sub)
                                .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(M.over.opacity(0.6), in: M.shape(8))
                    }
                }

                if !plan.skippedItems.isEmpty {
                    Text(L10n.tf("autofolder.preview.skipped_section", lang: lang, plan.skippedItems.count))
                        .font(M.Fonts.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(M.sub)

                    ForEach(plan.skippedItems.prefix(10)) { skipped in
                        HStack(spacing: 8) {
                            Text(URL(fileURLWithPath: skipped.sourcePath).lastPathComponent)
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                                .lineLimit(1)
                            Spacer()
                            StatusPill(
                                label: localizedSkipReason(skipped.reason, lang: lang),
                                tone: skipped.reason == .protectedPath || skipped.reason == .fileInUse || skipped.reason == .contentUnreadable ? .warn : .neutral
                            )
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(M.over.opacity(0.4), in: M.shape(8))
                    }
                }
            }
        }
    }

    // MARK: - Batch Rename Section

    private var batchRenameSection: some View {
        let previewRows = AutoFolderBroker.previewBatchRename(urls: renameURLs, spec: renameSpec)
        return VStack(alignment: .leading, spacing: 12) {
            FlagshipSectionCard(
                title: L10n.t("autofolder.rename.title", lang: lang),
                icon: "character.cursor.ibeam",
                tint: FlagshipPalette.indigo
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Action("folder.badge.plus", L10n.t("autofolder.rename.choose_files", lang: lang), kind: .soft) {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = true
                            panel.canChooseDirectories = false
                            panel.allowsMultipleSelection = true
                            if panel.runModal() == .OK {
                                renameURLs = panel.urls
                            }
                        }
                        Text(L10n.tf("autofolder.rename.selected_count", lang: lang, renameURLs.count))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                        Spacer()
                        Action("checkmark.circle.fill", L10n.t("autofolder.rename.apply", lang: lang), kind: .primary) {
                            let res = AutoFolderBroker.shared.applyBatchRename(urls: renameURLs, spec: renameSpec)
                            refreshLogs()
                            renameURLs.removeAll()
                            appState.showToast(L10n.tf("autofolder.rename.done_toast", lang: lang, res.count))
                        }
                    }

                    HStack(spacing: 8) {
                        TextField(L10n.t("autofolder.rename.find", lang: lang), text: $renameSpec.findPattern)
                            .textFieldStyle(.roundedBorder)
                        TextField(L10n.t("autofolder.rename.replace", lang: lang), text: $renameSpec.replaceWith)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack(spacing: 8) {
                        TextField(L10n.t("autofolder.rename.prefix", lang: lang), text: $renameSpec.prefix)
                            .textFieldStyle(.roundedBorder)
                        TextField(L10n.t("autofolder.rename.suffix", lang: lang), text: $renameSpec.suffix)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack(spacing: 6) {
                        Text(L10n.t("autofolder.rename.case_label", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                        ForEach(BatchRenameCaseMode.allCases) { mode in
                            let active = renameSpec.caseMode == mode
                            Button { renameSpec.caseMode = mode } label: {
                                Text(localizedCaseMode(mode, lang: lang))
                                    .font(M.Fonts.caption)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(active ? .white : M.ink)
                                    .padding(.horizontal, 10)
                                    .frame(height: 24)
                                    .background(active ? M.primaryFill : M.over, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }

                    HStack(spacing: 12) {
                        FlagshipToggleRow(
                            icon: "calendar",
                            title: L10n.t("autofolder.rename.date_prefix", lang: lang),
                            subtitle: L10n.t("autofolder.rename.date_prefix_sub", lang: lang),
                            isOn: $renameSpec.includeDatePrefix
                        )
                        FlagshipToggleRow(
                            icon: "textformat.abc",
                            title: L10n.t("autofolder.rename.regex_mode", lang: lang),
                            subtitle: L10n.t("autofolder.rename.regex_mode_sub", lang: lang),
                            isOn: $renameSpec.useRegex
                        )
                    }

                    Text(L10n.t("autofolder.rename.safety_note", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)

                    if !previewRows.isEmpty {
                        VStack(spacing: 5) {
                            ForEach(previewRows.prefix(10)) { row in
                                HStack {
                                    Text(row.originalName).font(M.Fonts.caption).foregroundStyle(M.sub).lineLimit(1)
                                    Glyph("arrow.right", 10).foregroundStyle(M.accent)
                                    Text(row.proposedName).font(M.Fonts.label).foregroundStyle(M.ink).lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(M.over, in: M.shape(8))
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - History & Per-Item Undo Section

    private var filteredExecutionLog: [AutoFolderExecutionRecord] {
        switch historyFilter {
        case .all:
            return executionLog
        case .executed:
            return executionLog.filter { $0.outcome == .executed && $0.undoneAt == nil }
        case .skipped:
            return executionLog.filter {
                if case .skipped = $0.outcome { return true }
                return false
            }
        case .undone:
            return executionLog.filter { $0.undoneAt != nil }
        }
    }

    private var historySection: some View {
        FlagshipSectionCard(
            title: L10n.t("autofolder.history.title", lang: lang),
            icon: "clock.arrow.circlepath",
            tint: M.ok
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(AutoFolderHistoryFilter.allCases) { f in
                        let active = historyFilter == f
                        Button { historyFilter = f } label: {
                            Text(f.title(lang: lang))
                                .font(M.Fonts.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(active ? .white : M.ink)
                                .padding(.horizontal, 10)
                                .frame(height: 24)
                                .background(active ? M.primaryFill : M.over, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }

                if filteredExecutionLog.isEmpty {
                    Text(L10n.t("autofolder.history.empty", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                } else {
                    VStack(spacing: 6) {
                        ForEach(filteredExecutionLog.prefix(30)) { record in
                            historyRow(record)
                        }
                    }
                }
            }
        }
    }

    private func historyRow(_ record: AutoFolderExecutionRecord) -> some View {
        let srcName = URL(fileURLWithPath: record.sourcePath).lastPathComponent
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(L10nAutoFolderTables.ruleTitle(for: record.ruleName, lang: lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    outcomePill(record)
                }
                HStack(spacing: 4) {
                    Text(srcName)
                        .font(M.Fonts.mono(10.5))
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                    if let dest = record.destinationPath, !dest.isEmpty {
                        Glyph("arrow.right", 9).foregroundStyle(M.sub)
                        Text(URL(fileURLWithPath: dest).lastPathComponent)
                            .font(M.Fonts.mono(10.5))
                            .foregroundStyle(M.accent)
                            .lineLimit(1)
                    }
                }
            }
            Spacer()
            if record.outcome == .executed, record.undoneAt == nil, let undoID = record.undoEntryID {
                Action("arrow.uturn.backward", L10n.t("autofolder.history.undo_item", lang: lang), kind: .soft) {
                    let result = AutoFolderBroker.shared.undoEntry(id: undoID)
                    refreshLogs()
                    switch result {
                    case .restored:
                        appState.showToast(L10n.t("autofolder.history.undo_restored_toast", lang: lang))
                    case .restoredWithNewName(let newPath):
                        let name = URL(fileURLWithPath: newPath).lastPathComponent
                        appState.showToast(L10n.tf("autofolder.history.undo_renamed_toast", lang: lang, name))
                    default:
                        appState.showToast(L10n.t("autofolder.history.undo_failed_toast", lang: lang))
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(M.over, in: M.shape(8))
    }

    @ViewBuilder
    private func outcomePill(_ record: AutoFolderExecutionRecord) -> some View {
        if record.undoneAt != nil {
            StatusPill(label: L10n.t("autofolder.history.undone_badge", lang: lang), tone: .neutral)
        } else {
            switch record.outcome {
            case .executed:
                StatusPill(label: L10n.t("autofolder.history.executed_badge", lang: lang), tone: .ok)
            case .skipped(let reason):
                StatusPill(
                    label: localizedSkipReason(reason, lang: lang),
                    tone: reason == .protectedPath || reason == .fileInUse || reason == .contentUnreadable ? .warn : .neutral
                )
            case .failed:
                StatusPill(label: L10n.t("autofolder.history.failed_badge", lang: lang), tone: .warn)
            }
        }
    }
}

// MARK: - Popover Compact View

struct AutoFolderPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @State private var rules = AutoFolderBroker.shared.currentRules()

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Glyph("folder.badge.gearshape", 15).foregroundStyle(M.accent)
                Text(L10n.t("autofolder.popover.title", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Spacer()
                StatusPill(
                    label: L10n.tf("autofolder.popover.active_pill", lang: lang, rules.filter(\.enabled).count),
                    tone: .ok
                )
            }
            Action("play.fill", L10n.t("autofolder.popover.run_all", lang: lang), kind: .primary, expand: true) {
                let activeRules = rules.filter(\.enabled)
                Task {
                    var total = 0
                    for r in activeRules {
                        total += await AutoFolderBroker.shared.executeWithReportAsync(rule: r).executedEntries.count
                    }
                    appState.showToast(L10n.tf("autofolder.popover.run_all_toast", lang: lang, total))
                }
            }
            Action("arrow.uturn.backward", L10n.t("autofolder.popover.undo_batch", lang: lang), kind: .soft, expand: true) {
                let n = AutoFolderBroker.shared.undoLast(count: 10)
                appState.showToast(L10n.tf("autofolder.rules.restored_toast", lang: lang, n))
            }
        }
        .padding(14)
        .onAppear { rules = AutoFolderBroker.shared.currentRules() }
    }
}
