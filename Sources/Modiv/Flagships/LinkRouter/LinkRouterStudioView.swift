import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - LinkRouterFlagshipModule (#21 OpenIn + Choosy + Velja Replacement)

@MainActor
public struct LinkRouterFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.linkRouterID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(LinkRouterStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(LinkRouterPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let count = LinkRouterBroker.shared.currentRules().filter(\.enabled).count
        let lang = AppLanguage.system.resolved()
        return L10n.tf("linkrouter.menubar.summary", lang: lang, count)
    }

    public func estimatedMemoryBytes() -> UInt64 {
        LinkRouterBroker.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        let vault = host.vault
        let pid = Self.pluginID
        LinkRouterBroker.shared.onBackupCorruptRules = { raw in
            (try? vault.setKV(pluginID: pid, key: ResilientPersistenceGuard.backupKVKey(for: "linkrouter_rules_json"), value: raw)) != nil
        }
        LinkRouterBroker.shared.onPersistRules = { json in
            try? vault.setKV(pluginID: pid, key: "linkrouter_rules_json", value: json)
        }
        LinkRouterBroker.shared.onPresentPicker = { request, pendingCount in
            Task { @MainActor in
                let lang = AppLanguage.system.resolved()
                LinkRouterPickerPanelController.shared.present(
                    request: request,
                    pendingCount: pendingCount,
                    lang: lang,
                    onPick: { option, alwaysForHost in
                        LinkRouterBroker.shared.completeActivePicker(option: option, alwaysForHost: alwaysForHost)
                    },
                    onCancel: {
                        LinkRouterBroker.shared.cancelActivePicker()
                    }
                )
            }
        }
        LinkRouterBroker.shared.onBackupCorruptRewriteRules = { raw in
            (try? vault.setKV(pluginID: pid, key: ResilientPersistenceGuard.backupKVKey(for: "linkrouter_rewrite_rules_json"), value: raw)) != nil
        }
        LinkRouterBroker.shared.onPersistRewriteRules = { json in
            try? vault.setKV(pluginID: pid, key: "linkrouter_rewrite_rules_json", value: json)
        }
        LinkRouterBroker.shared.onPersistRewriteEnabled = { enabled in
            try? vault.setKV(pluginID: pid, key: "linkrouter_rewrite_enabled", value: enabled ? "1" : "0")
        }
        if let json = try? vault.getKV(pluginID: pid, key: "linkrouter_rules_json"), !json.isEmpty {
            LinkRouterBroker.shared.importRulesJSON(json)
        }
        if let rewriteEnabledRaw = try? vault.getKV(pluginID: pid, key: "linkrouter_rewrite_enabled") {
            LinkRouterBroker.shared.setRewriteEnabled(rewriteEnabledRaw == "1")
        }
        if let rewriteJSON = try? vault.getKV(pluginID: pid, key: "linkrouter_rewrite_rules_json"), !rewriteJSON.isEmpty {
            LinkRouterBroker.shared.importRewriteRulesJSON(rewriteJSON)
        }
    }

    public func suspend() {
        LinkRouterPickerPanelController.shared.dismissSilently()
        LinkRouterBroker.shared.onPresentPicker = nil
    }

    public func teardown() {
        LinkRouterPickerPanelController.shared.dismissSilently()
        LinkRouterBroker.shared.teardown()
    }
}

struct LinkRouterStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var browsers: [InstalledBrowser] = LinkRouterBroker.shared.discoverInstalledBrowsers()
    @State private var profilesByBrowser: [String: [BrowserProfile]] = [:]
    @State private var rules: [LinkRouteRule] = LinkRouterBroker.shared.currentRules()
    @State private var history: [LinkRouteResult] = LinkRouterBroker.shared.recentHistory(limit: 15)
    @State private var testURL: String = "https://github.com/apple/swift?utm_source=newsletter&fbclid=xyz123"
    @State private var lastResult: LinkRouteResult?
    @State private var newRuleName: String = ""
    @State private var newPattern: String = ""
    @State private var newPathPrefix: String = ""
    @State private var newMatchKind: LinkMatchKind = .domainSuffix
    @State private var newAction: LinkRouteAction = .openBrowser
    @State private var newRequiredModifiers: Set<LinkRouteModifier> = []
    @State private var newTargetBundleID: String = "com.apple.Safari"
    @State private var newProfileDirectory: String = ""
    @State private var rewriteEnabled: Bool = LinkRouterBroker.shared.isRewriteEnabled()
    @State private var rewriteRules: [LinkRewriteRule] = LinkRouterBroker.shared.currentRewriteRules()
    @State private var newRewriteName: String = ""
    @State private var newRewritePattern: String = ""
    @State private var newRewriteReplacement: String = ""
    @State private var rewriteErrorMessage: String?

    private var lang: ResolvedLanguage { appState.lang }

    private var profileReadyBrowserCount: Int {
        browsers.filter { LinkRouterBroker.shared.supportsProfiles(bundleID: $0.bundleID) }.count
    }

    private var totalDetectedProfiles: Int {
        profilesByBrowser.values.reduce(0) { $0 + $1.count }
    }

    private var selectedBrowserProfiles: [BrowserProfile] {
        profilesByBrowser[newTargetBundleID] ?? []
    }

    private var selectedBrowserName: String {
        browsers.first(where: { $0.bundleID == newTargetBundleID })?.name ?? newTargetBundleID
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                kpiHeader
                routeTesterCard
                routingRulesCard
                rewriteRulesCard
                historyCard
            }
            .padding(.bottom, 16)
        }
        .onAppear {
            refreshState()
        }
    }

    // MARK: - KPI Header

    private var kpiHeader: some View {
        HStack(spacing: 12) {
            FlagshipKPITile(
                icon: "globe",
                tint: M.accent,
                title: L10n.t("linkrouter.kpi.browsers", lang: lang),
                value: "\(browsers.count)",
                subtitle: browsers.prefix(3).map(\.name).joined(separator: " · ")
            )
            FlagshipKPITile(
                icon: "arrow.triangle.branch",
                tint: M.ok,
                title: L10n.t("linkrouter.kpi.rules", lang: lang),
                value: "\(rules.filter(\.enabled).count)",
                subtitle: L10n.t("linkrouter.kpi.rules_sub", lang: lang)
            )
            FlagshipKPITile(
                icon: "person.2",
                tint: FlagshipPalette.indigo,
                title: L10n.t("linkrouter.kpi.profiles", lang: lang),
                value: "\(profileReadyBrowserCount)",
                subtitle: L10n.tf("linkrouter.kpi.profiles_sub", lang: lang, totalDetectedProfiles)
            )
        }
    }

    // MARK: - Live URL Cleaner & Route Tester

    private var routeTesterCard: some View {
        FlagshipSectionCard(
            title: L10n.t("linkrouter.tester.title", lang: lang),
            icon: "sparkles",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField(L10n.t("linkrouter.tester.url_placeholder", lang: lang), text: $testURL)
                        .textFieldStyle(.roundedBorder)
                    Action("wand.and.stars", L10n.t("linkrouter.tester.test", lang: lang), kind: .primary) {
                        lastResult = LinkRouterBroker.shared.resolveRoute(
                            urlString: testURL,
                            installedBrowsers: browsers,
                            modifiers: LinkRouterBroker.shared.activeModifiersProvider()
                        )
                        history = LinkRouterBroker.shared.recentHistory(limit: 15)
                    }
                    Action("arrow.up.right.square", L10n.t("linkrouter.tester.open", lang: lang), kind: .soft) {
                        lastResult = LinkRouterBroker.shared.openRoutedURL(testURL)
                        history = LinkRouterBroker.shared.recentHistory(limit: 15)
                    }
                }
                if let res = lastResult {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            StatusPill(
                                label: res.matchedRuleName.isEmpty
                                    ? L10n.t("linkrouter.tester.default_browser", lang: lang)
                                    : res.matchedRuleName,
                                tone: .accent
                            )
                            if res.action == .askEveryTime {
                                StatusPill(label: L10n.t("linkrouter.tester.ask_every_time", lang: lang), tone: .warn)
                            } else if !res.targetBundleID.isEmpty {
                                StatusPill(label: browserDisplayName(for: res.targetBundleID), tone: .neutral)
                            }
                            if let profileDir = res.profileDirectory, !profileDir.isEmpty {
                                StatusPill(
                                    label: L10n.tf("linkrouter.profile.badge", lang: lang, profileDisplayName(bundleID: res.targetBundleID, directory: profileDir)),
                                    tone: .accent
                                )
                            }
                            if !res.appliedRewriteRules.isEmpty {
                                StatusPill(label: L10n.tf("linkrouter.rewrite.applied_badge", lang: lang, res.appliedRewriteRules.count), tone: .accent)
                            }
                            if res.preservedForAuthOrSignature {
                                StatusPill(label: L10n.t("linkrouter.tester.auth_preserved", lang: lang), tone: .ok)
                            } else if !res.strippedParams.isEmpty {
                                StatusPill(label: L10n.tf("linkrouter.tester.stripped_count", lang: lang, res.strippedParams.count), tone: .ok)
                            }
                        }

                        if let notice = rewriteSkipNotice(for: res.rewriteSkipReason) {
                            Text(notice)
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.warn)
                        }

                        if res.fallbackReason != .none {
                            Text(fallbackNotice(for: res))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.warn)
                        }

                        Text(res.cleanedURL)
                            .font(M.Fonts.mono(11))
                            .foregroundStyle(M.ink)
                            .textSelection(.enabled)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(M.over, in: M.shape(10))
                }
            }
        }
    }

    // MARK: - Domain Routing Rules Builder & List

    private var ruleNameField: some View {
        TextField(L10n.t("linkrouter.rules.name_placeholder", lang: lang), text: $newRuleName)
            .textFieldStyle(.roundedBorder)
            .frame(width: 130)
    }

    private var rulePatternField: some View {
        TextField(L10n.t("linkrouter.rules.pattern_placeholder", lang: lang), text: $newPattern)
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 240, idealWidth: 250, maxWidth: .infinity)
    }

    private var rulePathField: some View {
        TextField(L10n.t("linkrouter.rules.path_placeholder", lang: lang), text: $newPathPrefix)
            .textFieldStyle(.roundedBorder)
    }

    private var routingRulesCard: some View {
        FlagshipSectionCard(
            title: L10n.t("linkrouter.rules.title", lang: lang),
            icon: "list.bullet.rectangle",
            tint: FlagshipPalette.indigo
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.t("linkrouter.rules.order_hint", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)

                // Row 1: Name, Domain/Pattern, Optional Path Prefix
                // 안내 글이 잘리지 않게, 한 줄에 다 들어가지 않으면 경로 칸을 아래 줄로 내린다.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        ruleNameField
                        rulePatternField
                        rulePathField.frame(width: 290)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            ruleNameField
                            rulePatternField
                        }
                        rulePathField
                    }
                }

                // Row 2: Match kind, Action, Target browser, Add
                HStack(alignment: .top, spacing: 8) {
                    FlowChipLayout(spacing: 8, rowSpacing: 8) {
                        Picker("", selection: $newMatchKind) {
                            ForEach(LinkMatchKind.allCases) { k in
                                Text(L10n.t("linkrouter.match.\(k.rawValue)", lang: lang)).tag(k)
                            }
                        }
                        .labelsHidden()

                        Picker("", selection: $newAction) {
                            ForEach(LinkRouteAction.allCases) { action in
                                Text(L10n.t("linkrouter.action.\(action.rawValue)", lang: lang)).tag(action)
                            }
                        }
                        .labelsHidden()

                        if newAction == .openBrowser {
                            Picker("", selection: $newTargetBundleID) {
                                ForEach(browsers) { b in Text(b.name).tag(b.bundleID) }
                            }
                            .labelsHidden()
                            .onChange(of: newTargetBundleID) { _, _ in
                                newProfileDirectory = ""
                            }
                        }
                    }

                    Action("plus", L10n.t("linkrouter.rules.add", lang: lang), kind: .primary) {
                        addNewRule()
                    }
                    .fixedSize()
                }

                // Row 2.5: Optional modifier key condition (Command / Option / Shift)
                HStack(spacing: 8) {
                    Glyph("command", 12).foregroundStyle(M.sub)
                    Text(L10n.t("linkrouter.rules.modifiers_label", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    ForEach(LinkRouteModifier.allCases) { mod in
                        let selected = newRequiredModifiers.contains(mod)
                        Button {
                            if selected {
                                newRequiredModifiers.remove(mod)
                            } else {
                                newRequiredModifiers.insert(mod)
                            }
                        } label: {
                            StatusPill(
                                label: "\(mod.symbol) \(L10n.t("linkrouter.modifier.\(mod.rawValue)", lang: lang))",
                                tone: selected ? .accent : .neutral
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }

                // Row 3: Profile selector or unsupported notice
                if newAction == .openBrowser && !newTargetBundleID.isEmpty {
                    if LinkRouterBroker.shared.supportsProfiles(bundleID: newTargetBundleID) {
                        HStack(spacing: 8) {
                            Glyph("person.crop.circle", 13).foregroundStyle(M.sub)
                            Picker("", selection: $newProfileDirectory) {
                                Text(L10n.t("linkrouter.profile.default_none", lang: lang)).tag("")
                                ForEach(selectedBrowserProfiles) { prof in
                                    Text("\(prof.displayName) (\(prof.directoryName))").tag(prof.directoryName)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 260)
                            Spacer()
                        }
                    } else {
                        HStack(spacing: 6) {
                            Glyph("info.circle", 12).foregroundStyle(M.sub)
                            Text(L10n.tf("linkrouter.profile.unsupported", lang: lang, selectedBrowserName))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                                .lineLimit(2)
                        }
                    }
                }

                if rules.isEmpty {
                    Text(L10n.t("linkrouter.rules.empty", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                } else {
                    ForEach(Array(rules.enumerated()), id: \.element.id) { idx, rule in
                        ruleRow(idx: idx, rule: rule)
                    }
                }
            }
        }
    }

    private func ruleRow(idx: Int, rule: LinkRouteRule) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(rule.name)
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    if rule.action == .askEveryTime {
                        StatusPill(label: L10n.t("linkrouter.action.askEveryTime", lang: lang), tone: .warn)
                    } else if let prof = rule.profileDirectory, !prof.isEmpty {
                        StatusPill(
                            label: L10n.tf("linkrouter.profile.badge", lang: lang, profileDisplayName(bundleID: rule.targetBundleID, directory: prof)),
                            tone: .accent
                        )
                    }
                    if !rule.requiredModifiers.isEmpty {
                        let badge = LinkRouteModifier.allCases.filter { rule.requiredModifiers.contains($0) }.map(\.symbol).joined()
                        StatusPill(label: badge, tone: .accent)
                    }
                    if let path = rule.pathPrefix, !path.isEmpty {
                        StatusPill(label: path, tone: .neutral)
                    }
                }
                Text(ruleSummaryLine(rule))
                    .font(M.Fonts.mono(10.5))
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Tool("chevron.up", L10n.t("linkrouter.rules.move_up", lang: lang), side: 22) {
                guard idx > 0 else { return }
                LinkRouterBroker.shared.moveRule(from: idx, to: idx - 1)
                rules = LinkRouterBroker.shared.currentRules()
            }
            .disabled(idx == 0)
            Tool("chevron.down", L10n.t("linkrouter.rules.move_down", lang: lang), side: 22) {
                guard idx + 1 < rules.count else { return }
                LinkRouterBroker.shared.moveRule(from: idx, to: idx + 1)
                rules = LinkRouterBroker.shared.currentRules()
            }
            .disabled(idx + 1 >= rules.count)
            Button {
                rules[idx].enabled.toggle()
                LinkRouterBroker.shared.setRules(rules)
            } label: {
                ModivSwitch(isOn: rule.enabled)
            }
            .buttonStyle(.plain)
            Tool("trash", L10n.t("linkrouter.rules.delete", lang: lang), side: 24) {
                rules.removeAll { $0.id == rule.id }
                LinkRouterBroker.shared.setRules(rules)
            }
        }
        .padding(10)
        .background(M.over, in: M.shape(10))
    }

    // MARK: - Regex URL Rewrite Rules

    private var rewriteRulesCard: some View {
        FlagshipSectionCard(
            title: L10n.t("linkrouter.rewrite.title", lang: lang),
            icon: "arrow.left.arrow.right",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(L10n.t("linkrouter.rewrite.enable", lang: lang))
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                    Spacer()
                    Button {
                        rewriteEnabled.toggle()
                        LinkRouterBroker.shared.setRewriteEnabled(rewriteEnabled)
                    } label: {
                        ModivSwitch(isOn: rewriteEnabled)
                    }
                    .buttonStyle(.plain)
                }

                Text(L10n.t("linkrouter.rewrite.hint", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)

                HStack(spacing: 8) {
                    TextField(L10n.t("linkrouter.rewrite.name_placeholder", lang: lang), text: $newRewriteName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 130)
                    TextField(L10n.t("linkrouter.rewrite.pattern_placeholder", lang: lang), text: $newRewritePattern)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 200, maxWidth: .infinity)
                }

                HStack(spacing: 8) {
                    TextField(L10n.t("linkrouter.rewrite.replacement_placeholder", lang: lang), text: $newRewriteReplacement)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 200, maxWidth: .infinity)
                    Action("plus", L10n.t("linkrouter.rewrite.add", lang: lang), kind: .primary) {
                        addNewRewriteRule()
                    }
                    .fixedSize()
                }

                if let errText = rewriteErrorMessage {
                    Text(errText)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.warn)
                }

                if rewriteRules.isEmpty {
                    Text(L10n.t("linkrouter.rewrite.empty", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                } else {
                    ForEach(Array(rewriteRules.enumerated()), id: \.element.id) { idx, rule in
                        rewriteRuleRow(idx: idx, rule: rule)
                    }
                }
            }
        }
    }

    private func rewriteRuleRow(idx: Int, rule: LinkRewriteRule) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(rule.name)
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                Text("\(rule.pattern)  ->  \(rule.replacement)")
                    .font(M.Fonts.mono(10.5))
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Tool("chevron.up", L10n.t("linkrouter.rewrite.move_up", lang: lang), side: 22) {
                guard idx > 0 else { return }
                LinkRouterBroker.shared.moveRewriteRule(from: idx, to: idx - 1)
                rewriteRules = LinkRouterBroker.shared.currentRewriteRules()
            }
            .disabled(idx == 0)
            Tool("chevron.down", L10n.t("linkrouter.rewrite.move_down", lang: lang), side: 22) {
                guard idx + 1 < rewriteRules.count else { return }
                LinkRouterBroker.shared.moveRewriteRule(from: idx, to: idx + 1)
                rewriteRules = LinkRouterBroker.shared.currentRewriteRules()
            }
            .disabled(idx + 1 >= rewriteRules.count)
            Button {
                rewriteRules[idx].enabled.toggle()
                _ = LinkRouterBroker.shared.setRewriteRules(rewriteRules)
            } label: {
                ModivSwitch(isOn: rule.enabled)
            }
            .buttonStyle(.plain)
            Tool("trash", L10n.t("linkrouter.rewrite.delete", lang: lang), side: 24) {
                rewriteRules.removeAll { $0.id == rule.id }
                _ = LinkRouterBroker.shared.setRewriteRules(rewriteRules)
            }
        }
        .padding(10)
        .background(M.over, in: M.shape(10))
    }

    // MARK: - Recent History

    private var historyCard: some View {
        FlagshipSectionCard(
            title: L10n.t("linkrouter.history.title", lang: lang),
            icon: "clock.arrow.circlepath",
            tint: M.ok
        ) {
            if history.isEmpty {
                Text(L10n.t("linkrouter.history.empty", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
            } else {
                VStack(spacing: 6) {
                    ForEach(history.prefix(10)) { item in
                        HStack(spacing: 8) {
                            StatusPill(
                                label: item.matchedRuleName.isEmpty
                                    ? L10n.t("linkrouter.tester.default_browser", lang: lang)
                                    : item.matchedRuleName,
                                tone: .accent
                            )
                            Text(item.cleanedURL)
                                .font(M.Fonts.mono(10.5))
                                .foregroundStyle(M.ink)
                                .lineLimit(1)
                            Spacer()
                            if !item.strippedParams.isEmpty {
                                StatusPill(label: "-\(item.strippedParams.count)", tone: .ok)
                            }
                            Tool("doc.on.clipboard", L10n.t("linkrouter.history.copy", lang: lang), side: 24) {
                                ClipboardProBroker.shared.copyPlainString(item.cleanedURL)
                                appState.showToast(L10n.t("linkrouter.toast.copied", lang: lang))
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

    private func refreshState() {
        browsers = LinkRouterBroker.shared.discoverInstalledBrowsers()
        profilesByBrowser = LinkRouterBroker.shared.discoverAllProfiles(for: browsers)
        if !browsers.contains(where: { $0.bundleID == newTargetBundleID }),
           let first = browsers.first {
            newTargetBundleID = first.bundleID
            newProfileDirectory = ""
        }
        rules = LinkRouterBroker.shared.currentRules()
        rewriteEnabled = LinkRouterBroker.shared.isRewriteEnabled()
        rewriteRules = LinkRouterBroker.shared.currentRewriteRules()
        history = LinkRouterBroker.shared.recentHistory(limit: 15)
    }

    private func addNewRule() {
        let pat = newPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pat.isEmpty else { return }
        let trimmedPath = newPathPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let profileDir: String? = (newAction == .openBrowser && !newProfileDirectory.isEmpty) ? newProfileDirectory : nil
        let rule = LinkRouteRule(
            name: newRuleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? pat : newRuleName,
            pattern: pat,
            pathPrefix: trimmedPath.isEmpty ? nil : trimmedPath,
            matchKind: newMatchKind,
            targetBundleID: newTargetBundleID,
            profileDirectory: profileDir,
            action: newAction,
            requiredModifiers: newRequiredModifiers
        )
        rules.insert(rule, at: 0)
        LinkRouterBroker.shared.setRules(rules)
        newRuleName = ""
        newPattern = ""
        newPathPrefix = ""
        newRequiredModifiers = []
        newProfileDirectory = ""
        appState.showToast(L10n.t("linkrouter.toast.rule_added", lang: lang))
    }

    private func browserDisplayName(for bundleID: String) -> String {
        browsers.first(where: { $0.bundleID == bundleID })?.name ?? bundleID
    }

    private func profileDisplayName(bundleID: String, directory: String) -> String {
        profilesByBrowser[bundleID]?.first(where: { $0.directoryName == directory })?.displayName ?? directory
    }

    private func ruleSummaryLine(_ rule: LinkRouteRule) -> String {
        let dest = rule.action == .askEveryTime
            ? L10n.t("linkrouter.action.askEveryTime", lang: lang)
            : browserDisplayName(for: rule.targetBundleID)
        return "\(rule.pattern)  ->  \(dest)"
    }

    private func addNewRewriteRule() {
        let pat = newRewritePattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let rep = newRewriteReplacement
        if let err = LinkRouterRewriteLogic.validateRule(pattern: pat, replacement: rep) {
            rewriteErrorMessage = rewriteValidationMessage(for: err)
            return
        }
        let ruleName = newRewriteName.trimmingCharacters(in: .whitespacesAndNewlines)
        let rule = LinkRewriteRule(
            name: ruleName.isEmpty ? pat : ruleName,
            pattern: pat,
            replacement: rep,
            enabled: true
        )
        if let err = LinkRouterBroker.shared.addRewriteRule(rule) {
            rewriteErrorMessage = rewriteValidationMessage(for: err)
            return
        }
        rewriteRules = LinkRouterBroker.shared.currentRewriteRules()
        newRewriteName = ""
        newRewritePattern = ""
        newRewriteReplacement = ""
        rewriteErrorMessage = nil
        appState.showToast(L10n.t("linkrouter.rewrite.toast_added", lang: lang))
    }

    private func rewriteValidationMessage(for error: LinkRewriteValidationError) -> String {
        switch error {
        case .emptyPattern:
            return L10n.t("linkrouter.rewrite.error_empty", lang: lang)
        case .patternTooLong:
            return L10n.tf("linkrouter.rewrite.error_pattern_length", lang: lang, LinkRouterRewriteLogic.maxPatternLength)
        case .replacementTooLong:
            return L10n.tf("linkrouter.rewrite.error_replacement_length", lang: lang, LinkRouterRewriteLogic.maxReplacementLength)
        case .invalidRegex:
            return L10n.t("linkrouter.rewrite.error_invalid_regex", lang: lang)
        }
    }

    private func rewriteSkipNotice(for reason: LinkRewriteSkipReason) -> String? {
        switch reason {
        case .blockedOutputScheme:
            return L10n.t("linkrouter.rewrite.blocked_scheme", lang: lang)
        case .inputTooLong:
            return L10n.t("linkrouter.rewrite.input_too_long", lang: lang)
        case .outputTooLong:
            return L10n.t("linkrouter.rewrite.output_too_long", lang: lang)
        case .none, .disabled, .unsupportedInputScheme, .protectedAuthOrSignature:
            return nil
        }
    }

    private func fallbackNotice(for res: LinkRouteResult) -> String {
        let targetName = browserDisplayName(for: res.targetBundleID)
        switch res.fallbackReason {
        case .none:
            return ""
        case .missingBrowser:
            return L10n.tf("linkrouter.fallback.missing", lang: lang, targetName)
        case .selfLoopPrevented:
            return L10n.tf("linkrouter.fallback.self_loop", lang: lang, targetName)
        case .noAvailableBrowser:
            return L10n.t("linkrouter.fallback.none_available", lang: lang)
        }
    }
}

struct LinkRouterPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Glyph("arrow.triangle.branch", 15).foregroundStyle(M.accent)
                Text(L10n.t("linkrouter.title", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Spacer()
            }
            Action("wand.and.stars", L10n.t("linkrouter.compact.clean_open", lang: lang), kind: .primary, expand: true) {
                let raw = NSPasteboard.general.string(forType: .string) ?? ""
                if raw.hasPrefix("http") {
                    let res = LinkRouterBroker.shared.openRoutedURL(raw)
                    appState.showToast(L10n.tf("linkrouter.toast.opened_cleaned", lang: lang, res.strippedParams.count))
                } else {
                    appState.showToast(L10n.t("linkrouter.toast.no_clipboard_url", lang: lang))
                }
            }
        }
        .padding(14)
    }
}
