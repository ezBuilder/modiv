import AppKit
import ModivCore
import SwiftUI

struct MarketplaceView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    var availableWidth: CGFloat = 1040

    enum StoreTab: CaseIterable, Hashable {
        case flagships
        case packs
        case installed
    }

    @State private var searchQuery = ""
    @State private var selectedCategory = "__ALL__"
    @State private var activeTab: StoreTab = .flagships
    @State private var detailEntry: MarketplaceEntry?

    private var allLabel: String { appState.t("common.all") }

    private var flagshipEntries: [MarketplaceEntry] {
        host.marketplaceEntries.filter { $0.isOfficial && $0.manifest.runtimeKind == .nativeFlagship }
    }

    private var tabBaseEntries: [MarketplaceEntry] {
        switch activeTab {
        case .flagships, .packs:
            return flagshipEntries
        case .installed:
            return flagshipEntries.filter { host.installedPlugins[$0.id] != nil }
        }
    }

    private var categories: [String] {
        var set = Set<String>()
        for entry in tabBaseEntries {
            let meta = L10n.localizedModuleMeta(id: entry.id, lang: appState.lang, fallback: entry.manifest)
            if !meta.category.isEmpty { set.insert(meta.category) }
        }
        return ["__ALL__"] + set.sorted()
    }

    private var filteredEntries: [MarketplaceEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return tabBaseEntries.filter { entry in
            let meta = L10n.localizedModuleMeta(id: entry.id, lang: appState.lang, fallback: entry.manifest)
            let catOK = selectedCategory == "__ALL__" || meta.category == selectedCategory
            guard catOK else { return false }
            guard !q.isEmpty else { return true }
            let tagline = StoreCardCopy.tagline(for: entry.id, lang: appState.lang, fallback: meta.subtitle).lowercased()
            return meta.name.lowercased().contains(q)
                || meta.subtitle.lowercased().contains(q)
                || tagline.contains(q)
                || entry.manifest.id.lowercased().contains(q)
                || entry.manifest.replacesApps.contains { $0.lowercased().contains(q) }
                || (entry.manifest.replacesOSS ?? []).contains { $0.lowercased().contains(q) }
                || entry.manifest.tags.contains { $0.lowercased().contains(q) }
        }
    }

    /// 스포트라이트 대표 플래그십(검색·필터 미적용 시 상단에 비주얼 히어로로 노출).
    private var spotlightEntry: MarketplaceEntry? {
        guard activeTab == .flagships,
              selectedCategory == "__ALL__",
              searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              innerWidth >= 680 else {
            return nil
        }
        return flagshipEntries.first(where: { $0.id == FlagshipCatalog.mxMouseID }) ?? flagshipEntries.first
    }

    private var hPad: CGFloat { availableWidth < 660 ? 14 : 24 }
    private var innerWidth: CGFloat { max(260, availableWidth - hPad * 2) }

    private var gridColumns: [GridItem] {
        if innerWidth < 560 {
            return [GridItem(.flexible(minimum: 0), spacing: 14)]
        }
        if innerWidth < 880 {
            return Array(repeating: GridItem(.flexible(minimum: 0), spacing: 14), count: 2)
        }
        return Array(repeating: GridItem(.flexible(minimum: 0), spacing: 16), count: 3)
    }

    var body: some View {
        let compactHeader = innerWidth < 740
        let currentCategories = categories
        let currentFiltered = filteredEntries
        let hero = spotlightEntry

        VStack(alignment: .leading, spacing: 12) {
            // 슬림 단일 헤더 바 (타이틀 + 탭 + 인라인 검색 + 핵심 액션)
            HStack(spacing: 10) {
                storeTabSegment

                if !compactHeader {
                    inlineSearchField
                        .frame(maxWidth: 260)
                }

                Spacer(minLength: 4)

                Tool("arrow.triangle.2.circlepath",
                     host.availableUpdates.isEmpty
                         ? appState.t("store.check_updates")
                         : "\(appState.t("community.update_check")) (\(host.availableUpdates.count))",
                     selected: !host.availableUpdates.isEmpty || appState.hasAvailableAppUpdate,
                     side: 30) {
                    if host.availableUpdates.isEmpty {
                        runUpdateCheck()
                    } else {
                        Task { @MainActor in
                            let n = await host.updateAllPluginsAsync()
                            appState.showToast(L10n.tf("store.update.updated_count", lang: appState.lang, n))
                        }
                    }
                }

                Action("plus.app.fill", appState.t("store.request_module"), kind: .primary) {
                    appState.openFeedback(kind: .newModuleRequest)
                }
            }

            PinnedAnnouncementBanner(appState: appState)

            if compactHeader && activeTab != .packs {
                inlineSearchField
            }

            if activeTab != .packs && currentCategories.count > 2 {
                categoryStrip(items: currentCategories)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    if activeTab == .packs {
                        StoreRecommendedPacksView(host: host, appState: appState, isCompact: innerWidth < 740)
                    } else {
                        if let hero {
                            let heroMeta = L10n.localizedModuleMeta(id: hero.id, lang: appState.lang, fallback: hero.manifest)
                            StoreSpotlightHero(
                                entry: hero,
                                meta: heroMeta,
                                installed: host.installedPlugins[hero.id] != nil,
                                lang: appState.lang,
                                onOpen: {
                                    appState.activePluginID = hero.id
                                    appState.selectedTab = .modules
                                },
                                onInstall: { installEntry(hero, name: heroMeta.name) },
                                onInspect: { detailEntry = hero }
                            )
                        }

                        if currentFiltered.isEmpty {
                            emptyStateView
                        } else {
                            LazyVGrid(columns: gridColumns, spacing: 16) {
                                ForEach(currentFiltered) { entry in
                                    let installed = host.installedPlugins[entry.id] != nil
                                    let meta = L10n.localizedModuleMeta(id: entry.id, lang: appState.lang, fallback: entry.manifest)
                                    VisualStoreCard(
                                        entry: entry,
                                        meta: meta,
                                        installed: installed,
                                        lang: appState.lang,
                                        onOpen: {
                                            appState.activePluginID = entry.id
                                            appState.selectedTab = .modules
                                        },
                                        onInstall: { installEntry(entry, name: meta.name) },
                                        onRemove: { removeEntry(entry, name: meta.name) },
                                        onInspect: { detailEntry = entry }
                                    )
                                    .equatable()
                                }
                            }
                            .padding(.vertical, 2)
                            .padding(.horizontal, 2)
                        }
                    }

                    // 3개 이상 모듈 사용 시 실제 절감액 기반 비침습 GitHub Star 응원 배너 (1회 닫힘 영구 기억)
                    StoreStarSupportBanner(host: host, appState: appState)

                    // 하단 공식 스토어 신규 모듈 신청 · 피드백 유도 카드
                    HStack(spacing: 12) {
                        Glyph("sparkles.rectangle.stack.fill", 18)
                            .foregroundStyle(M.accent)
                            .frame(width: 36, height: 36)
                            .background(M.accent.opacity(0.14), in: M.shape(10))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(appState.t("store.request_cta_title"))
                                .font(M.Fonts.title)
                                .foregroundStyle(M.ink)
                            Text(appState.t("store.request_cta_sub"))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                        }
                        Spacer(minLength: 6)
                        Action("plus.app.fill", appState.t("store.request_module"), kind: .soft) {
                            appState.openFeedback(kind: .newModuleRequest)
                        }
                        Action("ant.fill", appState.t("community.report_bug"), kind: .soft) {
                            appState.openFeedback(kind: .bugReport)
                        }
                    }
                    .padding(14)
                    .elevatedCard(16)
                }
                .padding(.bottom, 18)
            }
            .clipped()
        }
        .padding(.horizontal, hPad)
        .padding(.top, 0)
        .padding(.bottom, 10)
        .frame(maxWidth: 1120, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: activeTab) { _, _ in
            selectedCategory = "__ALL__"
        }
        .sheet(item: $detailEntry) { entry in
            ModuleDetailSheet(entry: entry, host: host, appState: appState) {
                detailEntry = nil
            }
        }
    }

    // MARK: - Subviews

    private var inlineSearchField: some View {
        HStack(spacing: 7) {
            Glyph("magnifyingglass", 12).foregroundStyle(M.quiet)
            TextField(appState.t("marketplace.search_placeholder"), text: $searchQuery)
                .textFieldStyle(.plain)
                .font(M.Fonts.label)
                .foregroundStyle(M.ink)
            if !searchQuery.isEmpty {
                Button { searchQuery = "" } label: {
                    Glyph("xmark.circle.fill", 12).foregroundStyle(M.quiet)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 30)
        .background(M.card, in: Capsule())
    }

    private var storeTabSegment: some View {
        ModivSegmentedControl(items: StoreTab.allCases, selection: $activeTab) { tab in
            switch tab {
            case .flagships:
                return "\(appState.t("marketplace.tab_flagships")) \(flagshipEntries.count)"
            case .packs:
                return appState.t("marketplace.tab_packs")
            case .installed:
                return "\(appState.t("marketplace.tab_installed")) \(flagshipEntries.filter { host.installedPlugins[$0.id] != nil }.count)"
            }
        }
    }

    private func categoryStrip(items: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(items, id: \.self) { category in
                    let selected = selectedCategory == category
                    Button {
                        selectedCategory = category
                    } label: {
                        HStack(spacing: 5) {
                            if category != "__ALL__" {
                                Glyph(categoryIcon(category), 11)
                            }
                            Text(category == "__ALL__" ? allLabel : category)
                                .font(M.Fonts.small)
                                .fontWeight(selected ? .semibold : .medium)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 27)
                        .foregroundStyle(selected ? M.selectedInk : M.sub)
                        .background(selected ? M.selectedRow : M.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var emptyStateView: some View {
        FlagshipEmptyState(
            icon: "magnifyingglass",
            title: appState.t("marketplace.empty"),
            subtitle: appState.t("marketplace.empty_hint"),
            actionTitle: appState.t("store.request_module"),
            actionIcon: "plus.app.fill"
        ) {
            appState.openFeedback(kind: .newModuleRequest)
        }
    }

    private func categoryIcon(_ category: String) -> String {
        let lower = category.lowercased()
        if lower.contains("개발") || lower.contains("dev") { return "chevron.left.forwardslash.chevron.right" }
        if lower.contains("미디어") || lower.contains("media") || lower.contains("디자인") { return "viewfinder" }
        if lower.contains("생산") || lower.contains("prod") { return "bolt" }
        if lower.contains("시스템") || lower.contains("sys") { return "cpu" }
        if lower.contains("오디오") || lower.contains("audio") { return "speaker.wave.2" }
        if lower.contains("창") || lower.contains("win") { return "macwindow.on.rectangle" }
        if lower.contains("하드웨어") || lower.contains("hard") { return "display" }
        if lower.contains("입력") || lower.contains("input") { return "keyboard" }
        if lower.contains("협업") || lower.contains("collab") { return "calendar" }
        return "wrench.and.screwdriver"
    }

    private func runUpdateCheck() {
        Task { @MainActor in
            await appState.checkForAppUpdate(userInitiated: true)
            let count = await host.checkForUpdates(includeRemote: true)
            if count > 0 {
                if host.autoUpdateEnabled {
                    let applied = await host.updateAllPluginsAsync()
                    appState.showToast(L10n.tf("store.update.auto_updated_count", lang: appState.lang, applied))
                } else {
                    appState.showToast(L10n.tf("store.update.available_count", lang: appState.lang, count))
                }
            }
        }
    }

    private func installEntry(_ entry: MarketplaceEntry, name: String) {
        do {
            _ = try host.installFromMarketplace(pluginID: entry.id)
            appState.activePluginID = entry.id
            appState.showToast(
                "\(name) \(appState.t("common.installed"))",
                actionLabel: appState.t("common.open_now")
            ) {
                appState.activePluginID = entry.id
                appState.selectedTab = .modules
            }
        } catch {
            appState.showToast(L10nErrorTables.message(error, lang: appState.lang))
        }
    }

    private func removeEntry(_ entry: MarketplaceEntry, name: String) {
        do {
            let report = try host.purgePlugin(pluginID: entry.id, backupBeforeDelete: false)
            appState.showRemovalReceipt(report, name: name)
        } catch {
            appState.showToast(L10nErrorTables.message(error, lang: appState.lang), isError: true)
        }
    }
}

// MARK: - Visual-First App Store Card (Bespoke Stage + 1-Line Plain Copy + 1 Clean CTA)

private struct VisualStoreCard: View, Equatable {
    let entry: MarketplaceEntry
    let meta: LocalizedModuleMeta
    let installed: Bool
    let lang: ResolvedLanguage
    let onOpen: () -> Void
    let onInstall: () -> Void
    let onRemove: () -> Void
    let onInspect: () -> Void

    @Environment(\.colorScheme) private var scheme

    static func == (lhs: VisualStoreCard, rhs: VisualStoreCard) -> Bool {
        lhs.entry.id == rhs.entry.id
            && lhs.entry.manifest.version == rhs.entry.manifest.version
            && lhs.installed == rhs.installed
            && lhs.lang == rhs.lang
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 상단 124px: 모듈별 전용 미니 UI 비주얼 스테이지
            ZStack(alignment: .topLeading) {
                StoreCardVisualStage(manifest: entry.manifest, lang: lang, height: 124)

                // 대체 앱 1개만 은은한 글래스 태그로 표기 (배지 도배 제거)
                if let rep = StoreCardCopy.replacesShort(for: entry.manifest, lang: lang) {
                    Text(rep)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(M.ink.opacity(0.84))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(M.card.opacity(scheme == .dark ? 0.78 : 0.86), in: Capsule())
                        .padding(9)
                }
            }

            // 하단 푸터: 타이틀 1줄 + 쉬운 한국어 설명 1줄 + App Store 스타일 단일 CTA 버튼
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(meta.name)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(M.ink)
                        .lineLimit(1)

                    Text(StoreCardCopy.tagline(for: entry.id, lang: lang, fallback: meta.subtitle))
                        .font(.system(size: 11.5))
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if installed {
                    Button(action: onOpen) {
                        Text(L10n.t("common.open", lang: lang))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(M.ink)
                            .padding(.horizontal, 14)
                            .frame(height: 28)
                            .background(M.raised, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(action: onInstall) {
                        Text(L10n.t("common.install", lang: lang))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(M.accent)
                            .padding(.horizontal, 14)
                            .frame(height: 28)
                            .background(M.accent.opacity(0.14), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .clipShape(M.shape(18))
        .background(
            M.shape(18)
                .fill(M.card)
                .shadow(
                    color: Color.black.opacity(scheme == .dark ? 0.18 : 0.055),
                    radius: 8,
                    y: 2.5
                )
        )
        .contentShape(M.shape(18))
        .onTapGesture(perform: onInspect)
        .contextMenu {
            if installed {
                Button(L10n.t("common.open", lang: lang), action: onOpen)
                Button(L10n.t("common.remove", lang: lang), role: .destructive, action: onRemove)
            } else {
                Button(L10n.t("common.install", lang: lang), action: onInstall)
            }
            Button(L10n.t("store.card.quick_look", lang: lang), action: onInspect)
        }
    }
}

// MARK: - Rich Visual Detail Quick-Look Sheet

private struct ModuleDetailSheet: View {
    let entry: MarketplaceEntry
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let onDismiss: () -> Void
    @State private var removalError: String?

    private var installed: Bool { host.installedPlugins[entry.id] != nil }

    var body: some View {
        let meta = L10n.localizedModuleMeta(id: entry.id, lang: appState.lang, fallback: entry.manifest)

        VStack(alignment: .leading, spacing: 16) {
            ZStack(alignment: .topTrailing) {
                StoreCardVisualStage(manifest: entry.manifest, lang: appState.lang, height: 152)
                    .clipShape(M.shape(16))

                Tool("xmark", appState.t("common.close"), side: 28) { onDismiss() }
                    .padding(10)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(meta.name)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(M.ink)
                    Text(StoreCardCopy.tagline(for: entry.id, lang: appState.lang, fallback: meta.subtitle))
                        .font(.system(size: 13.5))
                        .foregroundStyle(M.sub)
                }
                Spacer()
                StatusPill(
                    label: "v\(entry.manifest.version) · \(entry.manifest.scorecard.grade)",
                    tone: .accent
                )
            }

            if !entry.manifest.replacesApps.isEmpty || !(entry.manifest.replacesOSS ?? []).isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(appState.t("store.detail_replaces"))
                        .font(M.Fonts.small)
                        .foregroundStyle(M.sub)
                    FlagshipReplacesStrip(
                        replacesApps: entry.manifest.replacesApps,
                        replacesOSS: entry.manifest.replacesOSS ?? [],
                        annualSavingsUSD: entry.manifest.annualSavingsUSD,
                        lang: appState.lang
                    )
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(appState.t("store.detail_safety"))
                    .font(M.Fonts.small)
                    .foregroundStyle(M.sub)

                safetyRow(
                    icon: "wifi.slash",
                    text: entry.manifest.scorecard.offlineOnly
                        ? appState.t("store.safety_offline")
                        : appState.t("store.safety_https")
                )
                safetyRow(
                    icon: "trash.slash",
                    text: appState.t("store.safety_zero_byte")
                )
                safetyRow(
                    icon: "memorychip",
                    text: L10n.tf("store.safety_budget", lang: appState.lang, entry.manifest.scorecard.memoryBudgetMB)
                )
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(M.over, in: M.shape(14))

            if let removalError {
                Text(removalError).font(M.Fonts.label).foregroundStyle(M.danger)
            }

            HStack(spacing: 10) {
                if installed {
                    Primary(title: appState.t("common.open"), icon: "arrow.up.right") {
                        appState.activePluginID = entry.id
                        appState.selectedTab = .modules
                        onDismiss()
                    }
                    Action("trash", appState.t("hub.purge_zero_byte"), kind: .destructive) {
                        do {
                            let report = try host.purgePlugin(pluginID: entry.id, backupBeforeDelete: false)
                            appState.showRemovalReceipt(report, name: meta.name)
                            onDismiss()
                        } catch {
                            removalError = L10nErrorTables.message(error, lang: appState.lang)
                        }
                    }
                } else {
                    Primary(title: appState.t("common.install"), icon: "arrow.down.circle") {
                        do {
                            _ = try host.installFromMarketplace(pluginID: entry.id)
                            appState.activePluginID = entry.id
                            appState.selectedTab = .modules
                        } catch {
                            appState.showToast(L10nErrorTables.message(error, lang: appState.lang))
                        }
                        onDismiss()
                    }
                }
                Spacer()
                Action("ant.fill", appState.t("community.report_bug"), kind: .soft) {
                    appState.openFeedback(
                        kind: .bugReport,
                        moduleID: entry.id,
                        moduleName: meta.name,
                        moduleVersion: entry.manifest.version
                    )
                }
                Action("lightbulb.fill", appState.t("community.feature_request"), kind: .soft) {
                    appState.openFeedback(
                        kind: .featureRequest,
                        moduleID: entry.id,
                        moduleName: meta.name,
                        moduleVersion: entry.manifest.version
                    )
                }
            }
        }
        .padding(22)
        .frame(width: 540)
        .background(M.canvas)
    }

    private func safetyRow(icon: String, text: String) -> some View {
        HStack(spacing: 8) {
            Glyph(icon, 13).foregroundStyle(M.ok).frame(width: 18)
            Text(text).font(M.Fonts.label).foregroundStyle(M.ink)
        }
    }
}
