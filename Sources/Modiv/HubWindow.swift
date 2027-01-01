import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// macOS 26 Tahoe 단일 통합 글래스 사이드바 + 풀블리드 네이티브 캔버스 셸.
struct HubView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    var embedTopBar: Bool = false
    var onCopyPlain: (String) -> Void = { _ in }
    var onOpenPalette: () -> Void = {}

    @State private var selectedClipID: String?
    @State private var hoveredSidebarKey: String?
    @State private var toolFilterQuery: String = ""
    @State private var showToolFilter: Bool = false
    @State private var groupByCategory: Bool = false
    @State private var collapsedCategories: Set<String> = []

    private var installedSorted: [InstalledPluginRecord] {
        Array(host.installedPlugins.values).sorted { a, b in
            let fa = host.isFavorite(a.id)
            let fb = host.isFavorite(b.id)
            if fa != fb { return fa }
            let na = L10n.localizedModuleMeta(id: a.id, lang: appState.lang, fallback: a.manifest).name
            let nb = L10n.localizedModuleMeta(id: b.id, lang: appState.lang, fallback: b.manifest).name
            return na < nb
        }
    }

    private var filteredTools: [InstalledPluginRecord] {
        let q = toolFilterQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return installedSorted }
        return installedSorted.filter { rec in
            let meta = L10n.localizedModuleMeta(id: rec.id, lang: appState.lang, fallback: rec.manifest)
            return meta.name.lowercased().contains(q)
                || meta.category.lowercased().contains(q)
                || meta.subtitle.lowercased().contains(q)
                || rec.id.lowercased().contains(q)
        }
    }

    private var toolsGroupedByCategory: [(category: String, items: [InstalledPluginRecord])] {
        var map: [String: [InstalledPluginRecord]] = [:]
        for rec in filteredTools {
            let meta = L10n.localizedModuleMeta(id: rec.id, lang: appState.lang, fallback: rec.manifest)
            map[meta.category, default: []].append(rec)
        }
        return map.keys.sorted().map { ($0, map[$0] ?? []) }
    }

    private var shouldGroupSidebarTools: Bool {
        groupByCategory
    }

    private var activeRecord: InstalledPluginRecord? {
        host.installedPlugins[appState.activePluginID] ?? installedSorted.first
    }

    var body: some View {
        GeometryReader { proxy in
            let w = max(320, proxy.size.width)
            let h = max(320, proxy.size.height)
            let showSideRail = w >= 760 && appState.sidebarVisible
            let sidebarWidth: CGFloat = w >= 1080 ? 236 : 206
            let mainWidth = max(300, showSideRail ? (w - sidebarWidth - 20) : w)

            ZStack(alignment: .top) {
                // 깔끔한 메인 풀블리드 캔버스 (포커스/비포커스 불변의 고대비 베이스)
                M.canvas
                    .frame(width: w, height: h)

                if showSideRail {
                    HStack(spacing: 0) {
                        // 좌측 플로팅 macOS Tahoe Liquid Glass 사이드바
                        sidebarView
                            .frame(width: sidebarWidth)
                            .padding(.top, embedTopBar ? 12 : 52)
                            .padding(.leading, 10)
                            .padding(.bottom, 10)
                            .padding(.trailing, 4)

                        // 우측 풀블리드 메인 캔버스 (애니메이션 없는 1프레임 즉시 전환 + 상단 타이틀바 침범 원천 차단)
                        VStack(spacing: 0) {
                            Color.clear.frame(height: embedTopBar ? 12 : 52)
                            mainCanvas(width: mainWidth)
                                .transaction { $0.animation = nil }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .clipped()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(width: w, height: h)
                } else {
                    // 소형 창 (< 760pt) 또는 사이드바 숨김 시 상단 컴팩트 내비게이션 + 풀블리드 본문
                    VStack(spacing: 0) {
                        Color.clear.frame(height: embedTopBar ? 10 : 52)
                        compactNavBar
                            .padding(.horizontal, 12)
                            .padding(.bottom, 6)
                        mainCanvas(width: w)
                            .transaction { $0.animation = nil }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                    }
                    .frame(width: w, height: h, alignment: .top)
                }

                if appState.showPermissionOnboarding {
                    PermissionOnboardingView(host: host, appState: appState) {
                        appState.showPermissionOnboarding = false
                    }
                    .frame(width: w, height: h)
                    .zIndex(50)
                }

                if let toast = appState.toastMessage {
                    VStack {
                        Spacer()
                        FloatingToast(
                            message: toast,
                            actionLabel: appState.toastActionLabel,
                            onAction: {
                                let act = appState.toastAction
                                appState.dismissToast()
                                act?()
                            },
                            onDismiss: { appState.dismissToast() }
                        )
                        .padding(.horizontal, 18)
                        .padding(.bottom, 22)
                    }
                    .frame(width: w, height: h)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .frame(width: w, height: h)
            .clipped()
            .onAppear {
                appState.updateWindowSize(width: w, height: h)
                syncForegroundScheduler()
                appState.refreshCommunityFeeds(checkUpdates: true)
            }
            .sheet(isPresented: $appState.showAnnouncementsSheet) {
                ModivAnnouncementsSheet(appState: appState) {
                    appState.showAnnouncementsSheet = false
                }
                .environment(\.colorScheme, appState.resolvedColorScheme)
        .environment(\.appLanguage, appState.lang)
            }
            .sheet(isPresented: $appState.showSupportSheet) {
                ModivSupportSheet(appState: appState) {
                    appState.showSupportSheet = false
                }
                .environment(\.colorScheme, appState.resolvedColorScheme)
        .environment(\.appLanguage, appState.lang)
            }
            .onChange(of: proxy.size) { _, newSize in
                appState.updateWindowSize(width: newSize.width, height: newSize.height)
            }
            .onChange(of: appState.selectedTab) { _, _ in
                syncForegroundScheduler()
            }
            .onChange(of: appState.activePluginID) { _, _ in
                syncForegroundScheduler()
            }
        }
        .foregroundStyle(M.ink)
        .environment(\.colorScheme, appState.resolvedColorScheme)
        .environment(\.appLanguage, appState.lang)
        .environment(\.savingMemory, appState.savingMemory)
        .ignoresSafeArea()
    }

    // MARK: - Unified macOS Tahoe Liquid Glass Sidebar

    private var sidebarView: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 빠른 검색 트리거
            Button {
                onOpenPalette()
            } label: {
                HStack(spacing: 7) {
                    Glyph("magnifyingglass", 12).foregroundStyle(M.sub)
                    Text(appState.t("sidebar.search_hint"))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                    Spacer()
                    KeyCap(label: "⌘K")
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(M.over, in: M.shape(10))
            }
            .buttonStyle(.plain)

            // 섹션 1: 탐색
            VStack(alignment: .leading, spacing: 3) {
                Text(appState.t("sidebar.explore"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.quiet)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 2)

                sidebarNavRow(tab: .home, badge: nil)
                sidebarNavRow(tab: .marketplace, badge: "\(host.marketplaceEntries.filter { $0.isOfficial && $0.manifest.runtimeKind == .nativeFlagship }.count)")
                sidebarNavRow(tab: .vault, badge: nil)
            }

            // 섹션 2: 내 도구 (즐겨찾기 + 인라인 필터 + 카테고리 그룹화 — 60개 설치 시에도 1클릭 접근)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text(appState.t("sidebar.my_tools"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.quiet)
                    Text("\(installedSorted.count)")
                        .font(M.Fonts.caption.monospacedDigit())
                        .foregroundStyle(M.quiet)
                    Spacer()
                    if installedSorted.count >= 2 {
                        Tool(
                            "magnifyingglass",
                            showToolFilter ? appState.t("shell.hub.filter_hide") : appState.t("shell.hub.filter_show"),
                            selected: showToolFilter || !toolFilterQuery.isEmpty,
                            side: 22
                        ) {
                            withAnimation(.easeOut(duration: 0.14)) {
                                showToolFilter.toggle()
                                if !showToolFilter { toolFilterQuery = "" }
                            }
                        }

                        Tool(
                            shouldGroupSidebarTools ? "folder.fill" : "list.bullet",
                            shouldGroupSidebarTools ? appState.t("shell.hub.view_list") : appState.t("shell.hub.view_category"),
                            selected: shouldGroupSidebarTools,
                            side: 22
                        ) {
                            withAnimation(.easeOut(duration: 0.14)) {
                                groupByCategory.toggle()
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)

                if showToolFilter {
                    HStack(spacing: 5) {
                        Glyph("line.3.horizontal.decrease", 10).foregroundStyle(M.quiet)
                        TextField(appState.t("sidebar.filter_tools"), text: $toolFilterQuery)
                            .textFieldStyle(.plain)
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.ink)
                        if !toolFilterQuery.isEmpty {
                            Button { toolFilterQuery = "" } label: {
                                Glyph("xmark.circle.fill", 10.5).foregroundStyle(M.quiet)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background(M.over, in: M.shape(8))
                }

                if installedSorted.isEmpty {
                    Button {
                        appState.selectedTab = .marketplace
                    } label: {
                        HStack(spacing: 8) {
                            Glyph("plus.circle.fill", 14).foregroundStyle(M.accent)
                            Text(appState.t("common.add_tool"))
                                .font(M.Fonts.label)
                                .foregroundStyle(M.accent)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(M.accent.opacity(0.10), in: M.shape(10))
                    }
                    .buttonStyle(.plain)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 4) {
                            if shouldGroupSidebarTools && toolFilterQuery.isEmpty {
                                let favs = filteredTools.filter { host.isFavorite($0.id) }
                                if !favs.isEmpty {
                                    Text(appState.t("sidebar.favorites"))
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(M.warn)
                                        .padding(.horizontal, 8)
                                        .padding(.top, 2)
                                    ForEach(favs) { rec in
                                        sidebarModuleRow(rec)
                                    }
                                }
                                ForEach(toolsGroupedByCategory, id: \.category) { group in
                                    let collapsed = collapsedCategories.contains(group.category)
                                    Button {
                                        withAnimation(.easeOut(duration: 0.14)) {
                                            if collapsed { collapsedCategories.remove(group.category) }
                                            else { collapsedCategories.insert(group.category) }
                                        }
                                    } label: {
                                        HStack(spacing: 5) {
                                            Glyph(collapsed ? "chevron.right" : "chevron.down", 8.5)
                                                .foregroundStyle(M.quiet)
                                                .frame(width: 10)
                                            Circle()
                                                .fill(M.categoryTint(group.category))
                                                .frame(width: 6, height: 6)
                                            Text(group.category)
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(M.sub)
                                            Spacer()
                                            Text("\(group.items.count)")
                                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                                .foregroundStyle(M.quiet)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if !collapsed {
                                        ForEach(group.items) { rec in
                                            sidebarModuleRow(rec)
                                        }
                                    }
                                }
                            } else {
                                ForEach(filteredTools) { rec in
                                    sidebarModuleRow(rec)
                                }
                            }
                        }
                    }
                    .clipped()
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)

            // 하단 고정: [설정] | [지원] 반반 분할 + 청정 상태
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    sidebarFooterSplitButton(
                        key: "nav.settings",
                        icon: HubTab.settings.icon,
                        title: HubTab.settings.title(lang: appState.lang),
                        active: appState.selectedTab == .settings,
                        showDot: appState.hasAvailableAppUpdate
                    ) {
                        if appState.selectedTab != .settings {
                            appState.selectedTab = .settings
                        }
                    }

                    sidebarFooterSplitButton(
                        key: "nav.support",
                        icon: "lifepreserver",
                        title: appState.t("sidebar.support"),
                        active: appState.showSupportSheet,
                        showDot: false
                    ) {
                        appState.showSupportSheet = true
                    }
                }

                HStack(spacing: 6) {
                    Glyph("checkmark.shield.fill", 11).foregroundStyle(M.accent)
                    Text(appState.t("common.clean"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(M.over, in: M.shape(8))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .crystal(.sidebar, 18)
    }

    private func sidebarFooterSplitButton(
        key: String,
        icon: String,
        title: String,
        active: Bool,
        showDot: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let hovered = hoveredSidebarKey == key
        return Button(action: action) {
            HStack(spacing: 5) {
                Glyph(icon, 12.5)
                    .foregroundStyle(active ? M.selectedInk : M.sub)
                Text(title)
                    .font(M.Fonts.label)
                    .fontWeight(active ? .bold : .medium)
                    .foregroundStyle(active ? M.selectedInk : M.ink.opacity(0.86))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if showDot {
                    Circle()
                        .fill(active ? M.selectedInk : M.accent)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(active ? M.selectedRow : (hovered ? M.hoverRow : M.over), in: M.shape(9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isOver in
            if isOver { hoveredSidebarKey = key }
            else if hoveredSidebarKey == key { hoveredSidebarKey = nil }
        }
    }

    private func sidebarNavRow(tab: HubTab, badge: String?) -> some View {
        let active = appState.selectedTab == tab
        let rowKey = "nav.\(tab.rawValue)"
        let hovered = hoveredSidebarKey == rowKey
        return Button {
            if appState.selectedTab != tab {
                appState.selectedTab = tab
            }
        } label: {
            HStack(spacing: 8) {
                Capsule()
                    .fill(M.accent)
                    .frame(width: 3.5, height: 18)
                    .opacity(active ? 1 : 0)

                Glyph(tab.icon, 13.5)
                    .foregroundStyle(active ? M.selectedInk : M.sub)
                    .frame(width: 19)

                Text(tab.title(lang: appState.lang))
                    .font(M.Fonts.body)
                    .fontWeight(active ? .bold : .medium)
                    .foregroundStyle(active ? M.selectedInk : M.ink.opacity(0.84))
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let badge {
                    Text(badge)
                        .font(M.Fonts.caption.monospacedDigit())
                        .fontWeight(active ? .semibold : .medium)
                        .foregroundStyle(active ? M.selectedInk : M.sub)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(active ? M.selectedInk.opacity(0.16) : M.over, in: Capsule())
                }
            }
            .padding(.leading, 4)
            .padding(.trailing, 9)
            .frame(height: 34)
            .background(active ? M.selectedRow : (hovered ? M.hoverRow : Color.clear), in: M.shape(10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isOver in
            if isOver { hoveredSidebarKey = rowKey }
            else if hoveredSidebarKey == rowKey { hoveredSidebarKey = nil }
        }
    }

    private func sidebarModuleRow(_ rec: InstalledPluginRecord) -> some View {
        let isSelected = appState.selectedTab == .modules && activeRecord?.id == rec.id
        let rowKey = "mod.\(rec.id)"
        let hovered = hoveredSidebarKey == rowKey
        let meta = L10n.localizedModuleMeta(id: rec.id, lang: appState.lang, fallback: rec.manifest)
        let tint = M.categoryTint(rec.manifest.category)
        let pinned = host.isPinnedToMenuBar(rec.id)
        let fav = host.isFavorite(rec.id)
        let hasUpdate = host.availableUpdates[rec.id] != nil
        return HStack(spacing: 7) {
            Capsule()
                .fill(M.accent)
                .frame(width: 3.5, height: 20)
                .opacity(isSelected ? 1 : 0)

            Glyph(rec.manifest.iconSymbol, 13)
                .foregroundStyle(isSelected ? M.selectedInk : tint)
                .frame(width: 26, height: 26)
                .background(isSelected ? M.selectedInk.opacity(0.18) : tint.opacity(0.14), in: M.shape(7))

            Text(meta.name)
                .font(M.Fonts.label)
                .fontWeight(isSelected ? .bold : .medium)
                .foregroundStyle(isSelected ? M.selectedInk : M.ink.opacity(0.88))
                .lineLimit(1)

            Spacer(minLength: 2)

            if hasUpdate {
                Circle().fill(M.ok).frame(width: 6, height: 6)
            }
            if fav {
                Glyph("star.fill", 9.5).foregroundStyle(M.warn)
            }
            if pinned {
                Glyph("pin.fill", 9.5)
                    .foregroundStyle(isSelected ? M.selectedInk : M.accent)
            }

            Options(label: meta.name, icon: "ellipsis") {
                Button(fav
                       ? appState.t("module.unfavorite")
                       : appState.t("shell.hub.pin_favorite")) {
                    host.toggleFavorite(pluginID: rec.id)
                }
                Button(pinned
                       ? appState.t("shell.menubar.unpin")
                       : appState.t("module.pin_bar")) {
                    host.toggleMenuBarPin(pluginID: rec.id)
                }
                if hasUpdate {
                    Button(appState.t("shell.hub.update_latest")) {
                        Task { @MainActor in
                            if let updated = try? await host.updatePluginAsync(pluginID: rec.id) {
                                appState.showToast(L10n.tf("shell.hub.updated_name_fmt", lang: appState.lang, meta.name, updated.manifest.version))
                            }
                        }
                    }
                }
                Button(rec.state == .active ? appState.t("common.pause") : appState.t("common.resume")) {
                    host.toggleRestrictedMode(pluginID: rec.id)
                }
                Button(appState.t("hub.backup_and_purge")) {
                    purgePlugin(rec.id, backup: true)
                }
                Button(appState.t("hub.purge_zero_byte"), role: .destructive) {
                    purgePlugin(rec.id, backup: false)
                }
            }
            .foregroundStyle(isSelected ? M.selectedInk : M.sub)
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .frame(height: 36)
        .background(isSelected ? M.selectedRow : (hovered ? M.hoverRow : Color.clear), in: M.shape(10))
        .contentShape(Rectangle())
        .onHover { isOver in
            if isOver { hoveredSidebarKey = rowKey }
            else if hoveredSidebarKey == rowKey { hoveredSidebarKey = nil }
        }
        .onTapGesture {
            if appState.activePluginID != rec.id {
                appState.activePluginID = rec.id
            }
            if appState.selectedTab != .modules {
                appState.selectedTab = .modules
            }
        }
    }

    // MARK: - Compact Top Navigation (< 760pt — 가로 휠 없이 일반 마우스 100% 클릭 접근)

    private var compactNavBar: some View {
        HStack(spacing: 6) {
            ForEach([HubTab.home, .marketplace, .vault, .settings]) { tab in
                let active = appState.selectedTab == tab
                Button {
                    appState.selectedTab = tab
                } label: {
                    HStack(spacing: 5) {
                        Glyph(tab.icon, 12)
                        Text(compactTabTitle(tab))
                            .font(M.Fonts.label)
                            .fontWeight(active ? .semibold : .medium)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .foregroundStyle(active ? M.selectedInk : M.sub)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(active ? M.selectedRow : M.card, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 4)

            Tool("lifepreserver", appState.t("support.title"), selected: appState.showSupportSheet, side: 30) {
                appState.showSupportSheet = true
            }

            // 설치된 모든 도구를 카테고리별 네이티브 메뉴로 즉시 선택 (가로 스크롤 제로!)
            Menu {
                let favs = installedSorted.filter { host.isFavorite($0.id) }
                if !favs.isEmpty {
                    Section(appState.t("sidebar.favorites")) {
                        ForEach(favs) { rec in
                            let meta = L10n.localizedModuleMeta(id: rec.id, lang: appState.lang, fallback: rec.manifest)
                            Button {
                                appState.activePluginID = rec.id
                                appState.selectedTab = .modules
                            } label: {
                                Label(meta.name, systemImage: rec.manifest.iconSymbol)
                            }
                        }
                    }
                }
                ForEach(toolsGroupedByCategory, id: \.category) { group in
                    Section(group.category) {
                        ForEach(group.items) { rec in
                            let meta = L10n.localizedModuleMeta(id: rec.id, lang: appState.lang, fallback: rec.manifest)
                            Button {
                                appState.activePluginID = rec.id
                                appState.selectedTab = .modules
                            } label: {
                                Label(meta.name, systemImage: rec.manifest.iconSymbol)
                            }
                        }
                    }
                }
                Divider()
                Button {
                    appState.selectedTab = .marketplace
                } label: {
                    Label(appState.t("sidebar.add_from_store"), systemImage: "plus.circle")
                }
            } label: {
                let activeName: String = {
                    if appState.selectedTab == .modules, let rec = activeRecord {
                        return L10n.localizedModuleMeta(id: rec.id, lang: appState.lang, fallback: rec.manifest).name
                    }
                    return L10n.tf("shell.hub.my_tools_count_fmt", lang: appState.lang, installedSorted.count)
                }()
                HStack(spacing: 5) {
                    Glyph("square.grid.2x2.fill", 11.5)
                    Text(activeName)
                        .font(M.Fonts.label)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                    Glyph("chevron.down", 9.5)
                }
                .foregroundStyle(appState.selectedTab == .modules ? M.selectedInk : M.ink)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(appState.selectedTab == .modules ? M.selectedRow : M.card, in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.vertical, 2)
    }

    private func compactTabTitle(_ tab: HubTab) -> String {
        tab.title(lang: appState.lang)
    }

    // MARK: - Right Main Canvas

    @ViewBuilder private func mainCanvas(width: CGFloat) -> some View {
        switch appState.selectedTab {
        case .home:
            HomeView(host: host, appState: appState, availableWidth: width, onOpenPalette: onOpenPalette)
        case .modules:
            activeModuleWorkspace(availableWidth: width)
        case .marketplace:
            MarketplaceView(host: host, appState: appState, availableWidth: width)
        case .vault:
            VaultAuditView(host: host, appState: appState, availableWidth: width)
        case .settings:
            SettingsView(host: host, appState: appState, availableWidth: width, onCopyPlain: onCopyPlain)
        }
    }

    private func activeModuleWorkspace(availableWidth: CGFloat) -> some View {
        let hPad: CGFloat = availableWidth < 660 ? 14 : 26
        let compact = availableWidth < 660
        return VStack(alignment: .leading, spacing: 16) {
            if let rec = activeRecord {
                let meta = L10n.localizedModuleMeta(id: rec.id, lang: appState.lang, fallback: rec.manifest)
                let tint = M.categoryTint(rec.manifest.category)
                let pinned = host.isPinnedToMenuBar(rec.id)

                HStack(spacing: 12) {
                    Glyph(rec.manifest.iconSymbol, 19)
                        .foregroundStyle(tint)
                        .frame(width: 42, height: 42)
                        .background(tint.opacity(0.14), in: M.shape(12))

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 7) {
                            Text(meta.name)
                                .font(.system(size: 19, weight: .bold))
                                .tracking(-0.3)
                                .lineLimit(1)
                            if rec.manifest.runtimeKind == .nativeFlagship {
                                StatusPill(
                                    label: L10n.t("runtime.native_flagship", lang: appState.lang),
                                    icon: "bolt.fill",
                                    tone: .accent
                                )
                            }
                            Text("v\(rec.manifest.version)")
                                .font(M.Fonts.caption.monospacedDigit())
                                .foregroundStyle(M.quiet)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(M.over, in: Capsule())
                        }
                        Text(meta.subtitle)
                            .font(M.Fonts.label)
                            .foregroundStyle(M.sub)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if let upd = host.availableUpdates[rec.id] {
                        Button {
                            Task { @MainActor in
                                if let updated = try? await host.updatePluginAsync(pluginID: rec.id) {
                                    appState.showToast(L10n.tf("shell.hub.updated_ver_fmt", lang: appState.lang, updated.manifest.version))
                                }
                            }
                        } label: {
                            StatusPill(
                                label: L10n.tf("shell.hub.update_badge_fmt", lang: appState.lang, upd.latestVersion),
                                icon: "arrow.down.circle.fill",
                                tone: .ok
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    Tool(
                        host.isFavorite(rec.id) ? "star.fill" : "star",
                        host.isFavorite(rec.id) ? appState.t("module.unfavorite") : appState.t("module.favorite"),
                        selected: host.isFavorite(rec.id),
                        side: 28
                    ) {
                        host.toggleFavorite(pluginID: rec.id)
                    }

                    Button {
                        host.toggleMenuBarPin(pluginID: rec.id)
                        appState.showToast(
                            host.isPinnedToMenuBar(rec.id)
                                ? "\(meta.name) · \(appState.t("module.pinned_bar"))"
                                : appState.t("module.pin_bar")
                        )
                    } label: {
                        StatusPill(
                            label: pinned ? appState.t("module.pinned_bar") : appState.t("module.pin_bar"),
                            icon: pinned ? "pin.fill" : "pin",
                            tone: pinned ? .accent : .neutral
                        )
                    }
                    .buttonStyle(.plain)

                    if rec.id == OfficialCatalog.clipboardID {
                        Button {
                            host.togglePurePaste()
                        } label: {
                            StatusPill(
                                label: host.purePasteEnabled
                                    ? appState.t("popover.pure_paste_on")
                                    : appState.t("popover.pure_paste_off"),
                                icon: "doc.plaintext",
                                tone: host.purePasteEnabled ? .ok : .neutral
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    Tool(
                        "exclamationmark.bubble",
                        appState.t("module.report_bug"),
                        side: 28
                    ) {
                        let memMB = Double(FlagshipStudioRouter.shared.estimatedMemoryBytes(for: rec.id) ?? 0) / 1_048_576.0
                        appState.openFeedback(
                            kind: .bugReport,
                            moduleID: rec.id,
                            moduleName: meta.name,
                            moduleVersion: rec.manifest.version,
                            memoryMB: memMB
                        )
                    }

                    Options(label: meta.name, icon: "ellipsis") {
                        Button(appState.t("module.report_bug")) {
                            let memMB = Double(FlagshipStudioRouter.shared.estimatedMemoryBytes(for: rec.id) ?? 0) / 1_048_576.0
                            appState.openFeedback(
                                kind: .bugReport,
                                moduleID: rec.id,
                                moduleName: meta.name,
                                moduleVersion: rec.manifest.version,
                                memoryMB: memMB
                            )
                        }
                        Button(appState.t("module.request_feature")) {
                            appState.openFeedback(
                                kind: .featureRequest,
                                moduleID: rec.id,
                                moduleName: meta.name,
                                moduleVersion: rec.manifest.version
                            )
                        }
                        Divider()
                        Button(rec.state == .active ? appState.t("common.pause") : appState.t("common.resume")) {
                            host.toggleRestrictedMode(pluginID: rec.id)
                        }
                        Button(appState.t("hub.backup_and_purge")) {
                            purgePlugin(rec.id, backup: true)
                        }
                        Button(appState.t("hub.purge_zero_byte"), role: .destructive) {
                            purgePlugin(rec.id, backup: false)
                        }
                    }
                }
                .padding(16)
                .elevatedCard(18)

                if rec.state == .restricted {
                    VStack(spacing: 12) {
                        Glyph("pause.circle", 30).foregroundStyle(M.sub)
                        Text(appState.t("common.paused"))
                            .font(M.Fonts.title)
                        Primary(title: appState.t("common.resume"), icon: "play.fill") {
                            host.toggleRestrictedMode(pluginID: rec.id)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .elevatedCard(18)
                } else if rec.manifest.runtimeKind == .nativeFlagship {
                    VStack(alignment: .leading, spacing: 10) {
                        ModulePermissionBanner(manifest: rec.manifest, appState: appState)
                        FlagshipStudioRouter.shared.hubView(
                            for: rec.id,
                            host: host,
                            appState: appState,
                            availableWidth: availableWidth - hPad * 2
                        )
                        .id(rec.id)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if let tree = host.activeTrees[rec.id] {
                    NativeReconcilerView(
                        tree: tree,
                        selectedItemID: $selectedClipID,
                        compact: compact
                    ) { actionID, payload in
                        if actionID == "copy_item", let text = payload["text"]?.stringValue {
                            onCopyPlain(text)
                            appState.showToast(appState.t("common.copied"))
                        }
                        _ = try? host.dispatchAction(
                            pluginID: rec.id,
                            actionID: actionID,
                            payload: payload,
                            surface: .commandBar
                        )
                    }
                    .id(rec.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else {
                    VStack(spacing: 12) {
                        Glyph("pause.circle", 30).foregroundStyle(M.sub)
                        Text(appState.t("common.paused"))
                            .font(M.Fonts.title)
                        Primary(title: appState.t("common.resume"), icon: "play.fill") {
                            host.toggleRestrictedMode(pluginID: rec.id)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .elevatedCard(18)
                }
            } else {
                VStack(spacing: 14) {
                    Glyph("square.grid.2x2", 34).foregroundStyle(M.quiet)
                    Text(appState.t("hub.empty_title"))
                        .font(M.Fonts.heading)
                    Text(appState.t("hub.empty_subtitle"))
                        .font(M.Fonts.body)
                        .foregroundStyle(M.sub)
                    Primary(title: appState.t("home.browse_store"), icon: "bag.fill") {
                        appState.selectedTab = .marketplace
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .elevatedCard(20)
            }
        }
        .padding(.horizontal, hPad)
        .padding(.top, 0)
        .padding(.bottom, 18)
        .frame(maxWidth: 1080, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func syncForegroundScheduler() {
        if appState.selectedTab == .modules, let rec = activeRecord, rec.state == .active {
            DemandDrivenScheduler.shared.setActiveForegroundOwner(rec.id)
        } else {
            DemandDrivenScheduler.shared.setActiveForegroundOwner(nil)
        }
    }

    private func purgePlugin(_ pluginID: String, backup: Bool) {
        var destination: URL?
        var secret: String?
        if backup {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.message = "Choose a lasting folder for the encrypted backup. It includes module files, data and settings. Credentials are excluded."
            guard panel.runModal() == .OK, let selected = panel.url else { return }
            let alert = NSAlert()
            alert.messageText = "Choose a recovery secret"
            alert.informativeText = "Keep this secret safe. It is required to open the backup and is not stored by Modiv. Credentials must be reauthorized after restoration."
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Cancel")
            let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            alert.accessoryView = input
            guard alert.runModal() == .alertFirstButtonReturn, !input.stringValue.isEmpty else { return }
            destination = selected
            secret = input.stringValue
        }
        do {
            let report = try host.purgePlugin(pluginID: pluginID, backupBeforeDelete: backup,
                                              backupDestinationDir: destination, backupRecoverySecret: secret)
            if !report.isZeroResidueVerified {
                appState.showToast(appState.t("monitor.purge_incomplete") + " · " + report.localizedRemainder(lang: appState.lang))
            } else if let path = report.backupArchivePath {
                appState.showToast("Backup saved to \(path)")
            } else {
                appState.showToast("Module removed")
            }
            if host.installedPlugins.isEmpty { appState.selectedTab = .home }
        } catch {
            appState.showToast(L10nErrorTables.message(error, lang: appState.lang))
        }
    }
}
