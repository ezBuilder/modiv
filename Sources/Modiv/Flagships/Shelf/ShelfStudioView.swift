import AppKit
import ModivBrokers
import ModivCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - ShelfFlagshipModule (FlagshipStudioModule Contract)

@MainActor
public struct ShelfFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.shelfID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(ShelfStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(ShelfPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let lang = AppLanguage.system.resolved()
        let lan = NotchShelfBroker.shared.currentLANSession()
        if lan.isRunning {
            return L10n.tf("shelf.menubar.lan_port", lang: lang, lan.port)
        }
        let count = NotchShelfBroker.shared.itemsSnapshot().count
        if count > 0 {
            return L10n.tf("shelf.menubar.count", lang: lang, count)
        }
        let collapsed = MenuBarManagerBroker.shared.currentConfig().isCollapsed
        return L10n.t(collapsed ? "shelf.menubar.ice_hidden" : "shelf.menubar.notch_ready", lang: lang)
    }

    public func estimatedMemoryBytes() -> UInt64 {
        NotchShelfBroker.shared.estimatedMemoryBytes() + MenuBarManagerBroker.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        let vault = host.vault
        let pid = Self.pluginID

        if let settingsJSON = try? vault.getKV(pluginID: pid, key: "shelf_settings_json") {
            NotchShelfBroker.shared.importSettingsJSON(settingsJSON)
        }
        NotchShelfBroker.shared.onBackupCorruptItems = { raw in
            (try? vault.setKV(pluginID: pid, key: ResilientPersistenceGuard.backupKVKey(for: "shelf_items_json"), value: raw)) != nil
        }
        if let itemsJSON = try? vault.getKV(pluginID: pid, key: "shelf_items_json") {
            NotchShelfBroker.shared.importItemsJSON(itemsJSON)
        }
        NotchShelfBroker.shared.onBackupCorruptShelves = { raw in
            (try? vault.setKV(pluginID: pid, key: ResilientPersistenceGuard.backupKVKey(for: "shelf_collections_json"), value: raw)) != nil
        }
        if let shelvesJSON = try? vault.getKV(pluginID: pid, key: "shelf_collections_json") {
            NotchShelfBroker.shared.importShelvesJSON(shelvesJSON)
        }
        NotchShelfBroker.shared.onBackupCorruptRecentShelves = { raw in
            (try? vault.setKV(pluginID: pid, key: ResilientPersistenceGuard.backupKVKey(for: "shelf_recent_shelves_json"), value: raw)) != nil
        }
        if let recentJSON = try? vault.getKV(pluginID: pid, key: "shelf_recent_shelves_json") {
            NotchShelfBroker.shared.importRecentShelvesJSON(recentJSON)
        }
        let lang = host.language.resolved()
        MenuBarManagerBroker.shared.setLocalizedLabels(
            tooltip: L10n.t("shelf.ice.toggle_tooltip", lang: lang),
            toggleAccessibilityLabel: L10n.t("shelf.ice.toggle_accessibility", lang: lang)
        )
        if let mbJSON = try? vault.getKV(pluginID: pid, key: "menubar_config_json") {
            MenuBarManagerBroker.shared.importConfigJSON(mbJSON)
        }
        MenuBarManagerBroker.shared.activate()

        NotchShelfBroker.shared.onPersistSettings = { json in
            try? vault.setKV(pluginID: pid, key: "shelf_settings_json", value: json)
        }
        NotchShelfBroker.shared.onPersistItems = { json in
            try? vault.setKV(pluginID: pid, key: "shelf_items_json", value: json)
        }
        NotchShelfBroker.shared.onPersistShelves = { json in
            try? vault.setKV(pluginID: pid, key: "shelf_collections_json", value: json)
        }
        NotchShelfBroker.shared.onPersistRecentShelves = { json in
            try? vault.setKV(pluginID: pid, key: "shelf_recent_shelves_json", value: json)
        }
        MenuBarManagerBroker.shared.onPersistConfig = { json in
            try? vault.setKV(pluginID: pid, key: "menubar_config_json", value: json)
        }

        NotchShelfBroker.shared.onShakeDetected = { _ in
            Task { @MainActor in
                NotchOverlayController.shared.showExpanded(lang: host.language.resolved(), mode: .shelf)
            }
        }
        NotchShelfBroker.shared.onHUDNotification = { note in
            Task { @MainActor in
                NotchOverlayController.shared.showHUD(note, lang: host.language.resolved())
            }
        }
        MenuBarManagerBroker.shared.onToggleIceBarRequested = { expanded in
            Task { @MainActor in
                if expanded {
                    NotchOverlayController.shared.showExpanded(lang: host.language.resolved(), mode: .iceBar)
                } else {
                    NotchOverlayController.shared.hide()
                }
            }
        }

        if NotchShelfBroker.shared.currentSettings().shakeToOpen {
            NotchShelfBroker.shared.startShakeMonitoring()
        }
        NotchShelfBroker.shared.startWatchFolderIfEnabled()
        Task { @MainActor in
            NotchOverlayController.shared.activateShortcuts(lang: lang)
        }
    }

    public func suspend() {
        NotchShelfBroker.shared.stopShakeMonitoring()
        NotchShelfBroker.shared.stopWatchFolder()
        NotchShelfBroker.shared.stopLANShare()
        MenuBarManagerBroker.shared.suspend()
        NotchOverlayController.shared.deactivateShortcuts()
        NotchOverlayController.shared.hide()
        DemandDrivenScheduler.shared.unregister(owner: Self.pluginID)
    }

    public func teardown() {
        NotchShelfBroker.shared.teardown()
        MenuBarManagerBroker.shared.teardown()
        NotchOverlayController.shared.deactivateShortcuts()
        NotchOverlayController.shared.hide()
    }
}

// MARK: - Studio Tab Enum

private enum ShelfStudioTab: String, CaseIterable, Identifiable {
    case shelfNotch
    case lanShare
    case menuBarIce

    var id: String { rawValue }
}

// MARK: - ShelfStudioView (Hub Full Studio)

struct ShelfStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var selectedTab: ShelfStudioTab = .shelfNotch
    @State private var shelves: [ShelfGroup] = NotchShelfBroker.shared.shelvesSnapshot()
    @State private var activeShelfID: UUID = NotchShelfBroker.shared.activeShelfID()
    @State private var items: [NotchShelfItem] = NotchShelfBroker.shared.itemsSnapshot()
    @State private var recentShelves: [ShelfHistoryEntry] = NotchShelfBroker.shared.recentShelvesSnapshot()
    @State private var settings: ShelfSettings = NotchShelfBroker.shared.currentSettings()
    @State private var media: NotchMediaSnapshot = NotchShelfBroker.shared.fetchNowPlaying()
    @State private var lanSession: LANShareSession = NotchShelfBroker.shared.currentLANSession()
    @State private var menuBarAnalysis: MenuBarAnalysisSnapshot = MenuBarManagerBroker.shared.analyzeMenuBar()
    @State private var quickTextInput: String = ""
    @State private var isDropTargeted: Bool = false
    @State private var selectedItemID: UUID? = nil
    @State private var instantActionRunning: Bool = false
    @State private var instantActionStatus: String? = nil
    @State private var activeActionToken: ShelfActionCancellationToken? = nil
    @ObservedObject private var overlay = NotchOverlayController.shared

    private func t(_ key: String) -> String { L10n.t(key, lang: appState.lang) }
    private var isCompact: Bool { availableWidth < 680 }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                topControlsRow
                kpiStrip
                switch selectedTab {
                case .shelfNotch:
                    shelfAndNotchTab
                case .lanShare:
                    lanShareTab
                case .menuBarIce:
                    ShelfMenuBarTabView(analysis: menuBarAnalysis, lang: appState.lang, onRefresh: refreshAll)
                }
            }
            .padding(.bottom, 16)
        }
        .onAppear {
            refreshAll()
            DemandDrivenScheduler.shared.setActiveForegroundOwner(FlagshipCatalog.shelfID)
        }
        .onDisappear {
            if DemandDrivenScheduler.shared.currentForegroundOwner() == FlagshipCatalog.shelfID {
                DemandDrivenScheduler.shared.setActiveForegroundOwner(nil)
            }
        }
    }

    // MARK: - Top Tab & Notch Launcher

    private var topControlsRow: some View {
        HStack(spacing: 10) {
            FlagshipTabBar(items: ShelfStudioTab.allCases, selection: $selectedTab) { tab in
                switch tab {
                case .shelfNotch: return t("shelf.tab.shelf_notch")
                case .lanShare: return t("shelf.tab.lan_share")
                case .menuBarIce: return t("shelf.tab.menubar_ice")
                }
            }

            Spacer(minLength: 6)

            Action(
                overlay.isOpen ? "rectangle.compress.vertical" : "rectangle.expand.vertical",
                overlay.isOpen
                    ? t("shelf.hub.close")
                    : t("shelf.hub.open"),
                kind: overlay.isOpen ? .selected : .primary
            ) {
                overlay.toggleExpanded(lang: appState.lang, mode: selectedTab == .menuBarIce ? .iceBar : .shelf)
            }
        }
    }

    private var kpiStrip: some View {
        let cols = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: isCompact ? 1 : 3)
        let refBytes = items.reduce(UInt64(0)) { $0 + $1.sizeBytes }
        let geo = menuBarAnalysis.geometry

        return LazyVGrid(columns: cols, spacing: 10) {
            FlagshipKPITile(
                icon: "tray.full.fill",
                tint: FlagshipPalette.primary,
                title: t("shelf.kpi.stack_title"),
                value: L10n.tf("shelf.kpi.stack_value", lang: appState.lang, items.count),
                subtitle: L10n.tf("shelf.kpi.stack_sub", lang: appState.lang, M.formatBytes(Int64(refBytes)))
            )
            FlagshipKPITile(
                icon: "macbook",
                tint: FlagshipPalette.cyan,
                title: geo.hasNotch ? t("shelf.kpi.notch_right_safe") : t("shelf.kpi.virtual_top_pill"),
                value: "\(Int(geo.rightSafeWidth)) pt",
                subtitle: L10n.tf("shelf.kpi.menubar_sub", lang: appState.lang, menuBarAnalysis.items.count, Int(menuBarAnalysis.rightOccupancyPercent)),
                progress: min(100, menuBarAnalysis.rightOccupancyPercent)
            )
            FlagshipKPITile(
                icon: lanSession.isRunning ? "wifi" : "music.note",
                tint: lanSession.isRunning ? FlagshipPalette.secondary : FlagshipPalette.indigo,
                title: lanSession.isRunning ? t("shelf.kpi.lan_title") : t("shelf.kpi.media_title"),
                value: lanSession.isRunning ? ":\(lanSession.port)" : (media.hasTrack ? t(media.isPlaying ? "shelf.kpi.media_playing" : "shelf.kpi.media_paused") : t("shelf.kpi.media_standby")),
                subtitle: lanSession.isRunning ? L10n.tf("shelf.kpi.lan_sub", lang: appState.lang, lanSession.primaryIP, lanSession.downloadCount) : (media.hasTrack ? media.title : "MediaRemote / AppleScript")
            )
        }
    }

    // MARK: - Tab 1: Drop Shelf & Dynamic Island Notch

    private var shelfAndNotchTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Live File/URL/Text Drop Zone
            FlagshipSectionCard(
                title: t("shelf.drop.title"),
                icon: "tray.and.arrow.down.fill",
                tint: FlagshipPalette.primary
            ) {
                HStack(spacing: 6) {
                    Action("plus", t("shelf.drop.add_files"), kind: .soft) {
                        openFilePicker()
                    }
                    if !items.isEmpty {
                        Action("trash", t("shelf.drop.clear"), kind: .destructive) {
                            NotchShelfBroker.shared.clearItems()
                            refreshAll()
                        }
                    }
                }
            } content: {
                VStack(spacing: 12) {
                    ShelfSelectorBar(
                        shelves: shelves,
                        activeShelfID: activeShelfID,
                        lang: appState.lang,
                        onSelect: { id in
                            if NotchShelfBroker.shared.switchShelf(id: id) {
                                selectedItemID = nil
                                refreshAll()
                            }
                        },
                        onCreate: { name, color in
                            if NotchShelfBroker.shared.createShelf(name: name, color: color) != nil {
                                selectedItemID = nil
                                refreshAll()
                            }
                        },
                        onRename: { id, name in
                            if NotchShelfBroker.shared.renameShelf(id: id, name: name) {
                                refreshAll()
                            }
                        },
                        onColorChange: { id, color in
                            if NotchShelfBroker.shared.setShelfColor(id: id, color: color) {
                                refreshAll()
                            }
                        },
                        onDelete: { id in
                            if NotchShelfBroker.shared.deleteShelf(id: id) {
                                selectedItemID = nil
                                refreshAll()
                            }
                        }
                    )

                    VStack(spacing: 8) {
                        Glyph("arrow.down.to.line.circle.fill", 26)
                            .foregroundStyle(isDropTargeted ? M.ok : M.accent)
                        Text(t("shelf.drop.headline"))
                            .font(M.Fonts.title)
                            .foregroundStyle(M.ink)
                        Text(t("shelf.drop.subheadline"))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.vertical, 22)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                    .background(
                        (isDropTargeted ? M.ok.opacity(0.16) : M.over),
                        in: M.shape(14)
                    )
                    .onDrop(of: [.fileURL, .url, .plainText, .image], isTargeted: $isDropTargeted) { providers in
                        let ok = overlay.handleDroppedProviders(providers)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { refreshAll() }
                        return ok
                    }

                    // Quick URL / Text add row
                    HStack(spacing: 8) {
                        Field(
                            hint: t("shelf.drop.quick_placeholder"),
                            value: $quickTextInput,
                            icon: "link.badge.plus"
                        )
                        Action("plus.circle.fill", t("shelf.drop.quick_add"), kind: .primary) {
                            addQuickInput()
                        }
                    }

                    ShelfTransferModeAndSafetyBar(
                        items: items,
                        mode: settings.dragTransferMode,
                        lang: appState.lang,
                        onModeChange: { nextMode in
                            updateShelfSettings { $0.dragTransferMode = nextMode }
                        },
                        onRefreshStatus: {
                            refreshAll()
                        },
                        onPruneMissing: {
                            let removed = NotchShelfBroker.shared.pruneMissingItems()
                            refreshAll()
                            if removed > 0 {
                                appState.showToast(L10n.tf("shelf.safety.prune_missing_count", lang: appState.lang, removed))
                            }
                        },
                        onDragAllCompleted: {
                            if settings.autoClearAfterDrop {
                                NotchShelfBroker.shared.clearItems()
                                refreshAll()
                            }
                        }
                    )

                    // Stacked Items + Bulk Actions
                    if !items.isEmpty {
                        FlowChipLayout(spacing: 8, rowSpacing: 8) {
                            Action("doc.zipper", t("shelf.bulk.zip_ditto"), kind: .selected) {
                                runCancellableZIPAction()
                            }
                            Action("airplayaudio", "AirDrop", kind: .soft) {
                                _ = NotchShelfBroker.shared.shareViaAirDrop()
                                appState.showToast(t("shelf.bulk.airdrop_opened"))
                            }
                            Action("eye.fill", t("shelf.bulk.quick_look"), kind: .soft) {
                                _ = NotchShelfBroker.shared.openQuickLook()
                            }
                            Action("wifi", t("shelf.bulk.start_lan"), kind: .soft) {
                                startLANAndSwitchTab()
                            }
                        }

                        Text(L10n.t("shelf.keys.hint", lang: appState.lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.quiet)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        VStack(spacing: 6) {
                            ForEach(items) { item in
                                shelfItemRow(item)
                            }
                        }
                        .focusable()
                        .onKeyPress { keyPress in
                            handleShelfKeyPress(keyPress)
                        }
                    }
                }
            }

            ShelfRecentShelvesCard(
                entries: recentShelves,
                keepEnabled: settings.keepRecentShelves,
                lang: appState.lang,
                onToggleKeep: { v in
                    updateShelfSettings { $0.keepRecentShelves = v }
                },
                onRestore: { id in
                    if let restored = NotchShelfBroker.shared.restoreRecentShelf(id: id) {
                        refreshAll()
                        appState.showToast(L10n.tf("shelf.recent.restored_toast", lang: appState.lang, restored.count))
                    }
                },
                onRemove: { id in
                    NotchShelfBroker.shared.removeRecentShelf(id: id)
                    refreshAll()
                },
                onClearAll: {
                    NotchShelfBroker.shared.clearRecentShelves()
                    refreshAll()
                }
            )

            // B3: Instant Drop Actions (Resize / Format Convert / Cancellable ZIP)
            ShelfInstantActionsCard(
                items: items,
                lang: appState.lang,
                isRunning: instantActionRunning,
                statusMessage: instantActionStatus,
                onResize: { maxPx in
                    runInstantResize(maxDimension: maxPx)
                },
                onConvert: { fmt in
                    runInstantConvert(format: fmt)
                },
                onArchiveZIP: {
                    runCancellableZIPAction()
                },
                onCancel: {
                    cancelRunningInstantAction()
                }
            )

            // Dynamic Island Notch & HUD Controls
            FlagshipSectionCard(
                title: t("shelf.notch_card.title"),
                icon: "sparkles.rectangle.stack",
                tint: FlagshipPalette.indigo
            ) {
                Action("play.rectangle", t("shelf.notch_card.preview_hud"), kind: .soft) {
                    NotchShelfBroker.shared.emitHUD(NotchHUDNotification(
                        kind: .airpods,
                        title: t("shelf.hud.airpods_title"),
                        subtitle: t("shelf.hud.airpods_sub"),
                        level: 0.92
                    ))
                }
            } content: {
                VStack(spacing: 10) {
                    FlagshipToggleRow(
                        icon: "hand.wave.fill",
                        tint: FlagshipPalette.primary,
                        title: t("shelf.setting.shake_title"),
                        subtitle: t("shelf.setting.shake_sub"),
                        isOn: Binding(
                            get: { settings.shakeToOpen },
                            set: { v in updateShelfSettings { $0.shakeToOpen = v } }
                        )
                    )

                    if settings.shakeToOpen {
                        FlagshipSliderRow(
                            icon: "dial.medium",
                            tint: FlagshipPalette.primary,
                            title: t("shelf.setting.shake_sensitivity"),
                            valueLabel: String(format: "%.1fx", settings.shakeSensitivity),
                            value: Binding(
                                get: { settings.shakeSensitivity },
                                set: { v in updateShelfSettings { $0.shakeSensitivity = v } }
                            ),
                            range: 0.5...1.8,
                            step: 0.1
                        )
                    }

                    FlagshipToggleRow(
                        icon: "macbook.gen2",
                        tint: FlagshipPalette.indigo,
                        title: t("shelf.setting.hover_title"),
                        subtitle: t("shelf.setting.hover_sub"),
                        isOn: Binding(
                            get: { settings.notchHoverEnabled },
                            set: { v in updateShelfSettings { $0.notchHoverEnabled = v } }
                        )
                    )

                    FlagshipToggleRow(
                        icon: "checkmark.circle",
                        tint: FlagshipPalette.secondary,
                        title: t("shelf.setting.autoclear_title"),
                        subtitle: t("shelf.setting.autoclear_sub"),
                        isOn: Binding(
                            get: { settings.autoClearAfterDrop },
                            set: { v in updateShelfSettings { $0.autoClearAfterDrop = v } }
                        )
                    )

                    FlagshipToggleRow(
                        icon: "folder.badge.gearshape",
                        tint: FlagshipPalette.primary,
                        title: t("shelf.setting.watch_folder_title"),
                        subtitle: t("shelf.setting.watch_folder_sub"),
                        isOn: Binding(
                            get: { settings.watchFolderEnabled },
                            set: { v in
                                if v && (settings.watchFolderPath?.isEmpty ?? true) {
                                    chooseWatchFolder()
                                } else {
                                    updateShelfSettings { $0.watchFolderEnabled = v }
                                }
                            }
                        )
                    )

                    HStack(spacing: 8) {
                        Glyph("folder", 14)
                            .foregroundStyle(settings.watchFolderEnabled ? FlagshipPalette.primary : M.quiet)
                        Text(settings.watchFolderPath.flatMap { $0.isEmpty ? nil : $0 } ?? t("shelf.setting.watch_folder_none"))
                            .font(M.Fonts.caption)
                            .foregroundStyle(settings.watchFolderPath == nil ? M.quiet : M.sub)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if settings.watchFolderPath != nil {
                            Tool("xmark.circle", t("shelf.setting.watch_folder_clear"), side: 26) {
                                updateShelfSettings {
                                    $0.watchFolderEnabled = false
                                    $0.watchFolderPath = nil
                                }
                            }
                        }
                        Action("folder.badge.plus", t("shelf.setting.watch_folder_choose"), kind: .soft) {
                            chooseWatchFolder()
                        }
                    }

                    FlagshipToggleRow(
                        icon: "sidebar.right",
                        tint: FlagshipPalette.indigo,
                        title: t("shelf.edge_dock.toggle_title"),
                        subtitle: t("shelf.edge_dock.toggle_sub"),
                        isOn: Binding(
                            get: { settings.edgeDockEnabled },
                            set: { v in
                                updateShelfSettings { $0.edgeDockEnabled = v }
                                overlay.repositionIfOpen()
                            }
                        )
                    )

                    if settings.edgeDockEnabled {
                        VStack(spacing: 10) {
                            HStack(spacing: 8) {
                                Text(t("shelf.edge_dock.edge_label"))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                                Spacer(minLength: 6)
                                Action(
                                    "sidebar.left",
                                    t("shelf.edge_dock.edge_left"),
                                    kind: settings.edgeDockEdge == .left ? .selected : .soft
                                ) {
                                    updateShelfSettings { $0.edgeDockEdge = .left }
                                    overlay.repositionIfOpen()
                                }
                                Action(
                                    "sidebar.right",
                                    t("shelf.edge_dock.edge_right"),
                                    kind: settings.edgeDockEdge == .right ? .selected : .soft
                                ) {
                                    updateShelfSettings { $0.edgeDockEdge = .right }
                                    overlay.repositionIfOpen()
                                }
                            }

                            HStack(spacing: 8) {
                                Text(t("shelf.edge_dock.display_label"))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                                Spacer(minLength: 6)
                                Menu {
                                    Button(t("shelf.edge_dock.display_auto")) {
                                        updateShelfSettings { $0.edgeDockPreferredScreenID = nil }
                                        overlay.repositionIfOpen()
                                    }
                                    ForEach(NSScreen.screens, id: \.self) { screen in
                                        let id = ShelfEdgeDockLayout.screenID(for: screen)
                                        Button(screen.localizedName) {
                                            updateShelfSettings { $0.edgeDockPreferredScreenID = id }
                                            overlay.repositionIfOpen()
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Glyph("display", 11)
                                        Text(selectedDockDisplayLabel)
                                            .font(M.Fonts.caption)
                                            .lineLimit(1)
                                        Glyph("chevron.up.chevron.down", 9)
                                    }
                                    .foregroundStyle(M.ink)
                                    .padding(.horizontal, 10)
                                    .frame(height: 26)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                                }
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                            }

                            HStack(spacing: 8) {
                                FlagshipSliderRow(
                                    icon: "arrow.up.and.down",
                                    tint: FlagshipPalette.indigo,
                                    title: t("shelf.edge_dock.position_y_label"),
                                    valueLabel: "\(Int((settings.edgeDockVerticalFraction * 100).rounded()))%",
                                    value: Binding(
                                        get: { settings.edgeDockVerticalFraction },
                                        set: { v in
                                            updateShelfSettings { $0.edgeDockVerticalFraction = ShelfEdgeDockLayout.clampVerticalFraction(v) }
                                            overlay.repositionIfOpen()
                                        }
                                    ),
                                    range: 0.0...1.0,
                                    step: 0.05
                                )
                                Tool("arrow.counterclockwise", t("shelf.edge_dock.reset_position"), side: 26) {
                                    updateShelfSettings { $0.edgeDockVerticalFraction = ShelfEdgeDockPreferences.defaultVerticalFraction }
                                    overlay.repositionIfOpen()
                                }
                            }
                        }
                    }

                    // Slim HUD triggers + Media mini bar
                    HStack(spacing: 8) {
                        Action("speaker.wave.2", t("shelf.hud.volume_btn"), kind: .soft) {
                            NotchShelfBroker.shared.emitHUD(NotchHUDNotification(
                                kind: .volume,
                                title: t("shelf.hud.volume_title"),
                                subtitle: "MacBook Pro Speakers",
                                level: 0.72
                            ))
                        }
                        Action("sun.max", t("shelf.hud.brightness_btn"), kind: .soft) {
                            NotchShelfBroker.shared.emitHUD(NotchHUDNotification(
                                kind: .brightness,
                                title: t("shelf.hud.brightness_title"),
                                subtitle: "Built-in Liquid Retina XDR",
                                level: 0.84
                            ))
                        }
                        Spacer()
                        Tool("backward.fill", t("shelf.media.prev"), side: 28) {
                            _ = NotchShelfBroker.shared.sendMediaCommand(.previousTrack)
                            refreshAll()
                        }
                        Action(media.isPlaying ? "pause.fill" : "play.fill", media.hasTrack ? String(media.title.prefix(14)) : t("shelf.media.play_pause"), kind: .selected) {
                            _ = NotchShelfBroker.shared.sendMediaCommand(.togglePlayPause)
                            refreshAll()
                        }
                        Tool("forward.fill", t("shelf.media.next"), side: 28) {
                            _ = NotchShelfBroker.shared.sendMediaCommand(.nextTrack)
                            refreshAll()
                        }
                    }
                }
            }

            // B4: Per-App Ignore List (Shake / Trigger Suppression)
            ShelfAppIgnoreCard(
                ignoredBundleIDs: settings.ignoredAppBundleIDs,
                lang: appState.lang,
                onAdd: { bundleID in
                    NotchShelfBroker.shared.addIgnoredApp(bundleID: bundleID)
                    refreshAll()
                },
                onRemove: { bundleID in
                    NotchShelfBroker.shared.removeIgnoredApp(bundleID: bundleID)
                    refreshAll()
                }
            )
        }
    }

    private func shelfItemRow(_ item: NotchShelfItem) -> some View {
        let isMissing = item.availability == .missing
        let isSelected = selectedItemID == item.id
        return HStack(spacing: 10) {
            Glyph(isMissing ? "exclamationmark.triangle.fill" : item.iconSymbol, 16)
                .foregroundStyle(isMissing ? M.warn : FlagshipPalette.primary)
                .frame(width: 32, height: 32)
                .background((isMissing ? M.warn : FlagshipPalette.primary).opacity(0.12), in: M.shape(9))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(M.Fonts.body)
                        .fontWeight(.medium)
                        .foregroundStyle(isMissing ? M.sub : M.ink)
                        .lineLimit(1)
                    if isMissing {
                        StatusPill(label: L10n.t("shelf.safety.missing_badge", lang: appState.lang), tone: .warn)
                    } else if item.isDirectory {
                        StatusPill(label: L10n.t("shelf.drag.folder_badge", lang: appState.lang), tone: .neutral)
                    }
                }
                Text(item.path ?? item.urlString ?? (item.textContent ?? ""))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            Text(M.formatBytes(Int64(item.sizeBytes)))
                .font(M.Fonts.metric)
                .foregroundStyle(M.sub)

            if item.fileURL != nil && !isMissing {
                Tool("eye", t("shelf.bulk.quick_look"), side: 26) {
                    _ = NotchShelfBroker.shared.openQuickLook(itemIDs: [item.id])
                }
                Tool("folder", t("shelf.item.reveal_finder"), side: 26) {
                    _ = NotchShelfBroker.shared.revealInFinder(id: item.id)
                }
            }
            Tool("xmark", t("common.remove"), side: 26) {
                NotchShelfBroker.shared.removeItem(id: item.id)
                refreshAll()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            isSelected ? FlagshipPalette.primary.opacity(0.14) : (isMissing ? M.warn.opacity(0.08) : M.over),
            in: M.shape(12)
        )
        .contentShape(M.shape(12))
        .onTapGesture {
            selectedItemID = item.id
        }
        .onDrag {
            guard !isMissing else {
                return NSItemProvider()
            }
            defer {
                NotchShelfBroker.shared.handleDragOutCompleted(itemID: item.id)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { refreshAll() }
            }
            if let fileURL = item.fileURL {
                return NSItemProvider(contentsOf: fileURL) ?? NSItemProvider(object: fileURL as NSURL)
            }
            if let urlStr = item.urlString, let url = URL(string: urlStr) {
                return NSItemProvider(object: url as NSURL)
            }
            return NSItemProvider(object: (item.textContent ?? item.title) as NSString)
        }
    }

    // MARK: - Tab 2: Local LAN One-Time File Sharing

    private var lanShareTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: t("shelf.lan.title"),
                icon: "wifi",
                tint: FlagshipPalette.secondary
            ) {
                StatusPill(
                    label: lanSession.isRunning ? t("shelf.lan.live") : t("shelf.lan.stopped"),
                    tone: lanSession.isRunning ? .ok : .neutral
                )
            } content: {
                VStack(alignment: .leading, spacing: 12) {
                    Text(t("shelf.lan.desc"))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)

                    HStack(spacing: 8) {
                        Primary(
                            title: lanSession.isRunning
                                ? t("shelf.lan.stop")
                                : t("shelf.lan.start"),
                            icon: lanSession.isRunning ? "stop.fill" : "antenna.radiowaves.left.and.right"
                        ) {
                            if lanSession.isRunning {
                                NotchShelfBroker.shared.stopLANShare()
                            } else {
                                _ = NotchShelfBroker.shared.startLANShare()
                            }
                            refreshAll()
                        }

                        if lanSession.isRunning && !lanSession.shareURL.isEmpty {
                            Action("doc.on.doc", t("shelf.lan.copy_url"), kind: .selected) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(lanSession.shareURL, forType: .string)
                                appState.showToast(t("shelf.lan.url_copied"))
                            }
                        }
                    }

                    if lanSession.isRunning {
                        FlagshipMetricRow(
                            label: t("shelf.lan.share_url_label"),
                            value: lanSession.shareURL,
                            icon: "link",
                            tint: FlagshipPalette.secondary,
                            lang: appState.lang,
                            onCopy: {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(lanSession.shareURL, forType: .string)
                                appState.showToast(t("common.copied"))
                            }
                        )
                        FlagshipMetricRow(
                            label: t("shelf.lan.stats_label"),
                            value: L10n.tf("shelf.lan.stats_value", lang: appState.lang, lanSession.sharedFileNames.count, lanSession.downloadCount),
                            icon: "arrow.down.circle",
                            tint: FlagshipPalette.primary
                        )
                    }

                    if !lanSession.interfaces.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(t("shelf.lan.interfaces_title"))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                            ForEach(lanSession.interfaces) { iface in
                                FlagshipMetricRow(
                                    label: iface.interfaceName,
                                    value: iface.ipAddress,
                                    icon: "network",
                                    tint: FlagshipPalette.cyan
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Actions

    private func refreshAll() {
        shelves = NotchShelfBroker.shared.shelvesSnapshot()
        activeShelfID = NotchShelfBroker.shared.activeShelfID()
        items = NotchShelfBroker.shared.itemsSnapshot()
        recentShelves = NotchShelfBroker.shared.recentShelvesSnapshot()
        settings = NotchShelfBroker.shared.currentSettings()
        media = NotchShelfBroker.shared.fetchNowPlaying()
        lanSession = NotchShelfBroker.shared.currentLANSession()
        menuBarAnalysis = MenuBarManagerBroker.shared.analyzeMenuBar()
        overlay.syncFromBrokers()
    }

    private var selectedDockDisplayLabel: String {
        guard let preferredID = settings.edgeDockPreferredScreenID,
              let screen = NSScreen.screens.first(where: { ShelfEdgeDockLayout.screenID(for: $0) == preferredID }) else {
            return t("shelf.edge_dock.display_auto")
        }
        return screen.localizedName
    }

    private func updateShelfSettings(_ mutate: (inout ShelfSettings) -> Void) {
        NotchShelfBroker.shared.updateSettings(mutate)
        settings = NotchShelfBroker.shared.currentSettings()
    }

    private func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        if panel.runModal() == .OK {
            _ = NotchShelfBroker.shared.addFileURLs(panel.urls)
            refreshAll()
        }
    }

    private func chooseWatchFolder() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let folderURL = panel.url {
            let path = folderURL.standardizedFileURL.path
            updateShelfSettings {
                $0.watchFolderPath = path
                $0.watchFolderEnabled = true
            }
            appState.showToast(L10n.tf("shelf.setting.watch_folder_toast_fmt", lang: appState.lang, folderURL.lastPathComponent))
        }
    }

    private func addQuickInput() {
        let trimmed = quickTextInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            _ = NotchShelfBroker.shared.addWebURL(trimmed)
        } else {
            _ = NotchShelfBroker.shared.addText(trimmed)
        }
        quickTextInput = ""
        refreshAll()
    }

    private func runZIPAction() {
        runCancellableZIPAction()
    }

    private func runInstantResize(maxDimension: Int) {
        guard !instantActionRunning else { return }
        let token = ShelfActionCancellationToken()
        activeActionToken = token
        instantActionRunning = true
        instantActionStatus = L10n.t("shelf.actions.running", lang: appState.lang)
        let label = L10n.tf("shelf.actions.resize_label", lang: appState.lang, L10n.t("shelf.actions.resize", lang: appState.lang), maxDimension)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = NotchShelfBroker.shared.runResizeImages(maxDimension: maxDimension, token: token)
            DispatchQueue.main.async {
                finishInstantAction(result, label: label)
            }
        }
    }

    private func runInstantConvert(format: ShelfImageFormat) {
        guard !instantActionRunning else { return }
        let token = ShelfActionCancellationToken()
        activeActionToken = token
        instantActionRunning = true
        instantActionStatus = L10n.t("shelf.actions.running", lang: appState.lang)
        let label = L10n.tf("shelf.actions.convert_label", lang: appState.lang, L10n.t("shelf.actions.convert", lang: appState.lang), format.displayLabel)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = NotchShelfBroker.shared.runConvertImages(targetFormat: format, token: token)
            DispatchQueue.main.async {
                finishInstantAction(result, label: label)
            }
        }
    }

    private func runCancellableZIPAction() {
        guard !instantActionRunning else { return }
        let token = ShelfActionCancellationToken()
        activeActionToken = token
        instantActionRunning = true
        instantActionStatus = L10n.t("shelf.actions.running", lang: appState.lang)
        let label = L10n.t("shelf.actions.zip", lang: appState.lang)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = NotchShelfBroker.shared.runArchiveZIP(token: token)
            DispatchQueue.main.async {
                finishInstantAction(result, label: label)
            }
        }
    }

    private func cancelRunningInstantAction() {
        activeActionToken?.cancel()
        instantActionStatus = L10n.t("shelf.actions.cancelled", lang: appState.lang)
    }

    private func finishInstantAction(_ result: ShelfInstantActionResult, label: String) {
        instantActionRunning = false
        activeActionToken = nil
        switch result {
        case .completed(let createdURLs, _):
            if !createdURLs.isEmpty {
                _ = NotchShelfBroker.shared.addFileURLs(createdURLs)
            }
            refreshAll()
            let msg = L10n.tf("shelf.actions.completed", lang: appState.lang, label, createdURLs.count)
            instantActionStatus = msg
            appState.showToast(msg)
        case .cancelled(let createdURLs):
            if !createdURLs.isEmpty {
                _ = NotchShelfBroker.shared.addFileURLs(createdURLs)
            }
            refreshAll()
            let msg = L10n.t("shelf.actions.cancelled", lang: appState.lang)
            instantActionStatus = msg
            appState.showToast(msg)
        case .failed(let err):
            instantActionStatus = err
            appState.showToast(err)
        }
    }

    private func handleShelfKeyPress(_ keyPress: KeyPress) -> KeyPress.Result {
        guard !items.isEmpty else { return .ignored }
        switch keyPress.key {
        case .upArrow:
            selectedItemID = ShelfKeyboardNavigator.nextSelection(current: selectedItemID, items: items, direction: .moveUp)
            return .handled
        case .downArrow:
            selectedItemID = ShelfKeyboardNavigator.nextSelection(current: selectedItemID, items: items, direction: .moveDown)
            return .handled
        case .space:
            if let targetID = ShelfKeyboardNavigator.nextSelection(current: selectedItemID, items: items, direction: .previewSelected),
               let item = items.first(where: { $0.id == targetID }),
               item.availability == .available,
               item.fileURL != nil {
                selectedItemID = targetID
                _ = NotchShelfBroker.shared.openQuickLook(itemIDs: [targetID])
            }
            return .handled
        case .delete, .deleteForward:
            if let targetID = ShelfKeyboardNavigator.nextSelection(current: selectedItemID, items: items, direction: .removeSelected) {
                let nextID = ShelfKeyboardNavigator.selectionAfterRemoving(removedID: targetID, from: items)
                NotchShelfBroker.shared.removeItem(id: targetID)
                selectedItemID = nextID
                refreshAll()
            }
            return .handled
        case .escape:
            selectedItemID = ShelfKeyboardNavigator.nextSelection(current: selectedItemID, items: items, direction: .clearSelection)
            return .handled
        default:
            return .ignored
        }
    }

    private func startLANAndSwitchTab() {
        _ = NotchShelfBroker.shared.startLANShare()
        refreshAll()
        selectedTab = .lanShare
    }
}

// MARK: - ShelfPopoverCompactView (376x590)

struct ShelfPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @State private var items: [NotchShelfItem] = NotchShelfBroker.shared.itemsSnapshot()
    @State private var recentShelves: [ShelfHistoryEntry] = NotchShelfBroker.shared.recentShelvesSnapshot()
    @State private var menuBarCollapsed: Bool = MenuBarManagerBroker.shared.currentConfig().isCollapsed
    @State private var media: NotchMediaSnapshot = NotchShelfBroker.shared.fetchNowPlaying()
    @State private var isDropTargeted: Bool = false

    private func t(_ key: String) -> String { L10n.t(key, lang: appState.lang) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Action("rectangle.expand.vertical", t("shelf.popover.notch_hub"), kind: .primary, expand: true) {
                    NotchOverlayController.shared.toggleExpanded(lang: appState.lang, mode: .shelf)
                }
                Action(
                    menuBarCollapsed ? "chevron.right.circle" : "chevron.left.circle",
                    menuBarCollapsed ? t("shelf.popover.expand_bar") : t("shelf.popover.hide_bar"),
                    kind: menuBarCollapsed ? .selected : .soft
                ) {
                    if menuBarCollapsed {
                        MenuBarManagerBroker.shared.forceExpand()
                    } else {
                        MenuBarManagerBroker.shared.setSeparatorEnabled(true)
                        MenuBarManagerBroker.shared.toggleOverflowCollapsed()
                    }
                    menuBarCollapsed = MenuBarManagerBroker.shared.currentConfig().isCollapsed
                }
            }

            // Compact Drop Zone
            VStack(spacing: 5) {
                Glyph("tray.and.arrow.down.fill", 18)
                    .foregroundStyle(isDropTargeted ? M.ok : M.accent)
                Text(L10n.tf("shelf.popover.drop_here", lang: appState.lang, items.count))
                    .font(M.Fonts.small.monospacedDigit())
                    .foregroundStyle(M.ink)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(isDropTargeted ? M.ok.opacity(0.16) : M.over, in: M.shape(12))
            .onDrop(of: [.fileURL, .url, .plainText, .image], isTargeted: $isDropTargeted) { providers in
                let ok = NotchOverlayController.shared.handleDroppedProviders(providers)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    items = NotchShelfBroker.shared.itemsSnapshot()
                }
                return ok
            }

            if !items.isEmpty {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 5) {
                        ForEach(items.prefix(5)) { item in
                            HStack(spacing: 8) {
                                Glyph(item.iconSymbol, 13).foregroundStyle(M.accent)
                                Text(item.title).font(M.Fonts.label).lineLimit(1)
                                Spacer()
                                Text(M.formatBytes(Int64(item.sizeBytes))).font(M.Fonts.mono(10)).foregroundStyle(M.sub)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(M.over, in: M.shape(9))
                        }
                    }
                }
                .frame(maxHeight: 170)

                HStack(spacing: 6) {
                    Action("doc.zipper", "ZIP", kind: .soft, expand: true) {
                        _ = NotchShelfBroker.shared.compressItemsToZIP()
                        items = NotchShelfBroker.shared.itemsSnapshot()
                    }
                    Action("airplayaudio", "AirDrop", kind: .soft, expand: true) {
                        _ = NotchShelfBroker.shared.shareViaAirDrop()
                    }
                    Action("trash", t("shelf.popover.clear"), kind: .destructive) {
                        NotchShelfBroker.shared.clearItems()
                        items = []
                        recentShelves = NotchShelfBroker.shared.recentShelvesSnapshot()
                    }
                }
            } else if let latest = recentShelves.first {
                Action("clock.arrow.circlepath", t("shelf.recent.reopen_latest"), kind: .soft, expand: true) {
                    if let restored = NotchShelfBroker.shared.restoreRecentShelf(id: latest.id) {
                        items = restored
                        recentShelves = NotchShelfBroker.shared.recentShelvesSnapshot()
                    }
                }
            }

            Spacer(minLength: 2)

            // Mini Media Bar
            HStack(spacing: 8) {
                Glyph("music.note", 13).foregroundStyle(FlagshipPalette.indigo)
                Text(media.hasTrack ? media.title : t("shelf.popover.media_ready"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                Spacer()
                Tool("backward.fill", t("shelf.media.prev"), side: 24) {
                    _ = NotchShelfBroker.shared.sendMediaCommand(.previousTrack)
                    media = NotchShelfBroker.shared.fetchNowPlaying()
                }
                Tool(media.isPlaying ? "pause.fill" : "play.fill", t(media.isPlaying ? "shelf.media.pause" : "shelf.media.play"), selected: media.isPlaying, side: 24) {
                    _ = NotchShelfBroker.shared.sendMediaCommand(.togglePlayPause)
                    media = NotchShelfBroker.shared.fetchNowPlaying()
                }
                Tool("forward.fill", t("shelf.media.next"), side: 24) {
                    _ = NotchShelfBroker.shared.sendMediaCommand(.nextTrack)
                    media = NotchShelfBroker.shared.fetchNowPlaying()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(M.over, in: M.shape(11))
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(M.cell, in: M.shape(16))
        .onAppear {
            items = NotchShelfBroker.shared.itemsSnapshot()
            recentShelves = NotchShelfBroker.shared.recentShelvesSnapshot()
            media = NotchShelfBroker.shared.fetchNowPlaying()
            menuBarCollapsed = MenuBarManagerBroker.shared.currentConfig().isCollapsed
        }
    }
}

// MARK: - Recent Shelves History Card (Borderless)

private struct ShelfRecentShelvesCard: View {
    let entries: [ShelfHistoryEntry]
    let keepEnabled: Bool
    let lang: ResolvedLanguage
    let onToggleKeep: (Bool) -> Void
    let onRestore: (UUID) -> Void
    let onRemove: (UUID) -> Void
    let onClearAll: () -> Void

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }

    private func formattedTime(_ date: Date) -> String {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .short
        return df.string(from: date)
    }

    var body: some View {
        FlagshipSectionCard(
            title: t("shelf.recent.title"),
            icon: "clock.arrow.circlepath",
            tint: FlagshipPalette.cyan
        ) {
            if !entries.isEmpty {
                Action("trash", t("shelf.recent.clear_all"), kind: .destructive) {
                    onClearAll()
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                FlagshipToggleRow(
                    icon: "tray.2",
                    tint: FlagshipPalette.cyan,
                    title: t("shelf.recent.keep_title"),
                    subtitle: t("shelf.recent.keep_sub"),
                    isOn: Binding(get: { keepEnabled }, set: onToggleKeep)
                )

                if entries.isEmpty {
                    Text(t("shelf.recent.empty"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.quiet)
                } else {
                    VStack(spacing: 6) {
                        ForEach(entries) { entry in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(L10n.tf("shelf.recent.entry_count", lang: lang, entry.itemCount))
                                            .font(M.Fonts.body)
                                            .fontWeight(.medium)
                                            .foregroundStyle(M.ink)
                                        StatusPill(
                                            label: t(entry.reason == .cleared ? "shelf.recent.reason_cleared" : "shelf.recent.reason_closed"),
                                            tone: .neutral
                                        )
                                        if let sName = entry.shelfName, !sName.isEmpty {
                                            HStack(spacing: 4) {
                                                Circle()
                                                    .fill(M.tint(Int((entry.shelfColor ?? .blue).hexValue)))
                                                    .frame(width: 6, height: 6)
                                                Text(sName == ShelfGroup.defaultName ? t("shelf.multi.default_name") : sName)
                                                    .font(M.Fonts.caption)
                                                    .foregroundStyle(M.sub)
                                                    .lineLimit(1)
                                            }
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(M.cell, in: Capsule())
                                        }
                                        if entry.missingCount > 0 {
                                            StatusPill(
                                                label: L10n.tf("shelf.recent.missing_count", lang: lang, entry.missingCount),
                                                tone: .warn
                                            )
                                        }
                                    }
                                    Text(entry.items.prefix(3).map(\.title).joined(separator: ", "))
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.sub)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text(formattedTime(entry.savedAt))
                                        .font(M.Fonts.mono(10))
                                        .foregroundStyle(M.quiet)
                                }
                                Spacer(minLength: 6)
                                Action("arrow.uturn.backward", t("shelf.recent.restore"), kind: .soft) {
                                    onRestore(entry.id)
                                }
                                Tool("xmark", t("common.remove"), side: 26) {
                                    onRemove(entry.id)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(M.over, in: M.shape(12))
                        }
                    }
                }
            }
        }
    }
}


// MARK: - Multi-Shelf Selector Bar (Borderless, No Emoji)

private struct ShelfSelectorBar: View {
    let shelves: [ShelfGroup]
    let activeShelfID: UUID
    let lang: ResolvedLanguage
    let onSelect: (UUID) -> Void
    let onCreate: (String, ShelfColorTag) -> Void
    let onRename: (UUID, String) -> Void
    let onColorChange: (UUID, ShelfColorTag) -> Void
    let onDelete: (UUID) -> Void

    @State private var isCreating = false
    @State private var isEditing = false
    @State private var draftName = ""
    @State private var draftColor: ShelfColorTag = .blue

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }
    private var activeShelf: ShelfGroup? { shelves.first { $0.id == activeShelfID } ?? shelves.first }
    private func displayName(_ s: ShelfGroup) -> String { (s.isDefault && s.name == ShelfGroup.defaultName) ? t("shelf.multi.default_name") : s.name }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(shelves) { shelf in
                            let selected = shelf.id == activeShelfID
                            let dot = M.tint(Int(shelf.color.hexValue))
                            Button { isCreating = false; isEditing = false; onSelect(shelf.id) } label: {
                                HStack(spacing: 6) {
                                    Circle().fill(dot).frame(width: 8, height: 8)
                                    Text(displayName(shelf)).font(M.Fonts.small).fontWeight(selected ? .semibold : .regular).foregroundStyle(selected ? M.ink : M.sub).lineLimit(1)
                                    Text("\(shelf.items.count)").font(M.Fonts.mono(10)).foregroundStyle(selected ? dot : M.quiet)
                                }
                                .padding(.horizontal, 10).frame(height: 28).background(selected ? dot.opacity(0.16) : M.over, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Spacer(minLength: 4)
                if let active = activeShelf {
                    Tool("pencil", t("shelf.multi.rename"), side: 26) { isCreating = false; isEditing.toggle(); draftName = displayName(active); draftColor = active.color }
                    if !active.isDefault && shelves.count > 1 {
                        Tool("trash", t("shelf.multi.delete"), side: 26) { isCreating = false; isEditing = false; onDelete(active.id) }
                    }
                }
                Action("plus", t("shelf.multi.new_shelf"), kind: isCreating ? .selected : .soft) {
                    isEditing = false; isCreating.toggle(); draftName = ""
                    draftColor = ShelfColorTag.allCases[shelves.count % ShelfColorTag.allCases.count]
                }
            }
            if isCreating || isEditing {
                HStack(spacing: 8) {
                    Field(hint: t("shelf.multi.name_placeholder"), value: $draftName, icon: "tray")
                    HStack(spacing: 5) {
                        ForEach(ShelfColorTag.allCases, id: \.self) { tag in
                            let sel = draftColor == tag
                            Button {
                                draftColor = tag
                                if isEditing, let active = activeShelf { onColorChange(active.id, tag) }
                            } label: {
                                Circle().fill(M.tint(Int(tag.hexValue))).frame(width: sel ? 18 : 13, height: sel ? 18 : 13)
                                    .padding(2).background(sel ? M.tint(Int(tag.hexValue)).opacity(0.24) : Color.clear, in: Circle())
                            }
                            .buttonStyle(.plain).accessibilityLabel(t(tag.localizationKey))
                        }
                    }
                    Action("checkmark", t(isCreating ? "shelf.multi.add" : "shelf.multi.save"), kind: .primary) {
                        let cleaned = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleaned.isEmpty else { return }
                        if isCreating { onCreate(cleaned, draftColor) }
                        else if let active = activeShelf { onRename(active.id, cleaned); onColorChange(active.id, draftColor) }
                        isCreating = false; isEditing = false; draftName = ""
                    }
                    Tool("xmark", t("shelf.multi.cancel"), side: 26) { isCreating = false; isEditing = false; draftName = "" }
                }
                .padding(.horizontal, 10).padding(.vertical, 8).background(M.over, in: M.shape(11))
            }
        }
    }
}
