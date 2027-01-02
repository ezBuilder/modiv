import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// Adaptive single NSStatusItem with CoreText-measured width (0px overlap with adjacent menu bar items)
/// and monochrome template ModivMark geometry shared with the window titlebar.
@MainActor final class ModivStatusItem {
    let item: NSStatusItem
    private var badgeText: String = ""
    private var availableUpdateVersion: String?

    init(target: AnyObject, action: Selector) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "ModivStatusPill"
        item.behavior = []
        item.isVisible = true
        if let button = item.button {
            let lang = AppLanguage.system.resolved()
            let label = L10n.t("shell.menubar.host_label", lang: lang)
            button.image = ModivMarkRenderer.menuBarTemplateImage(size: 18, hasUpdateDot: false, accessibilityDescription: label)
            button.image?.isTemplate = true
            button.imagePosition = .imageOnly
            button.setAccessibilityIdentifier("modiv.menuBar")
            button.action = action
            button.target = target
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = L10n.t("shell.menubar.host_tooltip", lang: lang)
        }
        item.length = 28
    }

    func setUpdateAvailable(_ version: String?, lang: ResolvedLanguage) {
        let normalized = version?.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = (normalized?.isEmpty == false) ? normalized : nil
        guard next != availableUpdateVersion, let button = item.button else { return }
        availableUpdateVersion = next
        let hasDot = (next != nil)
        let label = L10n.t("shell.menubar.host_label", lang: lang)
        button.image = ModivMarkRenderer.menuBarTemplateImage(
            size: 18,
            hasUpdateDot: hasDot,
            accessibilityDescription: label
        )
        button.image?.isTemplate = true
        if let next {
            button.toolTip = L10n.tf("shell.menubar.update_tooltip_fmt", lang: lang, next)
        } else {
            button.toolTip = L10n.t("shell.menubar.host_tooltip", lang: lang)
        }
        refreshLength()
        button.needsLayout = true
        button.needsDisplay = true
    }

    func update(badge: String?) {
        let next = (badge ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard next != badgeText, let button = item.button else { return }
        badgeText = next
        if next.isEmpty {
            button.attributedTitle = NSAttributedString(string: "")
            button.title = ""
            button.imagePosition = .imageOnly
        } else {
            let clipped = String(next.prefix(24))
            let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            let attr = NSAttributedString(
                string: " " + clipped,
                attributes: [
                    .font: font,
                    .foregroundColor: NSColor.labelColor
                ]
            )
            button.imagePosition = .imageLeading
            button.attributedTitle = attr
        }
        refreshLength()
        button.needsLayout = true
        button.needsDisplay = true
    }

    private func refreshLength() {
        let extraDotWidth: CGFloat = (availableUpdateVersion != nil) ? 5 : 0
        if badgeText.isEmpty {
            item.length = 28 + extraDotWidth
        } else if let attr = item.button?.attributedTitle {
            let textWidth = ceil(attr.size().width)
            item.length = max(44, textWidth + 36 + extraDotWidth)
        }
    }

    func remove() {
        NSStatusBar.system.removeStatusItem(item)
    }
}

@MainActor final class MenuBarPopoverController: NSObject, NSWindowDelegate {
    private var panel: ModivFloatingPanel?
    var isShown: Bool { panel?.isVisible == true }

    func toggle(
        at button: NSView,
        host: PluginHost,
        appState: ModivAppState,
        onCopyPlain: @escaping (String) -> Void,
        onOpenHub: @escaping () -> Void,
        onOpenPalette: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        if isShown {
            close()
        } else {
            show(
                at: button,
                host: host,
                appState: appState,
                onCopyPlain: onCopyPlain,
                onOpenHub: onOpenHub,
                onOpenPalette: onOpenPalette,
                onOpenSettings: onOpenSettings
            )
        }
    }

    func show(
        at button: NSView,
        host: PluginHost,
        appState: ModivAppState,
        onCopyPlain: @escaping (String) -> Void,
        onOpenHub: @escaping () -> Void,
        onOpenPalette: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        guard let screen = button.window?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let width: CGFloat = 396
        let maxHeight: CGFloat = min(640, max(440, area.height - 32))
        let midX = button.window?.convertToScreen(button.convert(button.bounds, to: nil)).midX ?? area.midX
        let x = max(area.minX + 10, min(area.maxX - width - 10, (midX - width / 2).rounded()))

        let root = MenuBarPopoverView(
            host: host,
            appState: appState,
            onCopyPlain: onCopyPlain,
            onOpenHub: { [weak self] in self?.close(); onOpenHub() },
            onOpenPalette: { [weak self] in self?.close(); onOpenPalette() },
            onOpenSettings: { [weak self] in self?.close(); onOpenSettings() },
            onClose: { [weak self] in self?.close() }
        )
        .frame(width: width)

        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.layoutSubtreeIfNeeded()
        let fittedHeight = ceil(hosting.fittingSize.height)
        let height: CGFloat = min(maxHeight, max(360, fittedHeight > 0 ? fittedHeight : 480))
        let rect = FloatingPanelGeometry.clampFrame(
            CGRect(x: x, y: area.maxY - height - 6, width: width, height: height),
            to: area,
            margin: 6,
            scale: screen.backingScaleFactor
        )

        let p: ModivFloatingPanel
        if let existing = panel {
            p = existing
        } else {
            p = ModivFloatingPanel(
                contentRect: rect,
                level: .popUpMenu,
                policy: .menuBarPopover,
                title: "Modiv"
            )
            p.animationBehavior = .none
            p.hasShadow = true
            p.onEscape = { [weak self] in self?.close() }
            p.onResignKey = { [weak self] in self?.close() }
            p.delegate = self
            panel = p
        }
        p.appearance = appState.nsAppearance

        hosting.frame = CGRect(origin: .zero, size: rect.size)
        p.contentView = hosting
        p.present(frame: rect, level: .popUpMenu, policy: .menuBarPopover)
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let old = notification.object as? ModivFloatingPanel, panel === old else { return }
        close()
    }

    func close() {
        guard let p = panel else { return }
        panel = nil
        p.delegate = nil
        p.orderOut(nil)
        p.contentView = nil
    }
}

// MARK: - Shared Status Bar Popover Design Components (Live + Headless Verify)

struct MenuBarPopoverToggleStates: Equatable {
    var purePasteOn: Bool
    var keepAwakeOn: Bool
    var darkModeOn: Bool
}

struct MenuBarPopoverQuickModuleItem: Identifiable, Equatable {
    let id: String
    let name: String
    let iconSymbol: String
}

/// Shared borderless Status Bar Command Center layout used by both the live popover
/// and headless `--menubar-verify` 1px visual verification.
struct MenuBarHubPopoverShell<ModuleSurface: View>: View {
    let lang: ResolvedLanguage
    let vitals: MenuBarHubVitalsSnapshot
    let toggles: MenuBarPopoverToggleStates
    let modules: [MenuBarPopoverQuickModuleItem]
    let selectedModuleID: String?
    let onSelectModule: (String) -> Void
    let onOpenDestination: (QuickSurfaceDestination) -> Void
    let onRunInstantAction: (QuickInstantAction) -> Void
    let onOpenHub: () -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void
    var availableUpdateVersion: String? = nil
    var onInstallUpdate: (() -> Void)? = nil
    @ViewBuilder let moduleSurface: () -> ModuleSurface

    private var popoverContentStack: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let ver = availableUpdateVersion, let onInstallUpdate {
                Button(action: onInstallUpdate) {
                    HStack(spacing: 8) {
                        Glyph("arrow.down.circle.fill", 14)
                            .foregroundStyle(M.accent)
                        Text(L10n.tf("shell.menubar.install_update_fmt", lang: lang, ver))
                            .font(M.Fonts.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Glyph("chevron.right", 11)
                            .foregroundStyle(M.accent)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(M.accent.opacity(0.12), in: M.shape(12))
                }
                .buttonStyle(.plain)
            }
            spatialLauncherSection
            liveVitalsSection
            windowlessQuickActionsSection
            moduleSurfaceSection
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerSection
            ViewThatFits(in: .vertical) {
                popoverContentStack
                ScrollView(.vertical, showsIndicators: false) {
                    popoverContentStack
                }
            }
            footerSection
        }
        .crystal(.floating, 18)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 8) {
            ModivMark(size: 17)
            VStack(alignment: .leading, spacing: 1) {
                Text("Modiv")
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Text(L10n.t("menubar.hub.spatial", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.muted)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            headerIconButton("magnifyingglass", label: L10n.t("menubar.hub.palette", lang: lang)) {
                onOpenDestination(.commandPalette(initialQuery: ""))
            }
            headerIconButton("macwindow", label: L10n.t("menubar.hub.open_hub", lang: lang)) {
                onOpenHub()
            }
            headerIconButton("gearshape", label: L10n.t("shell.menubar.settings", lang: lang)) {
                onOpenSettings()
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 13)
        .padding(.bottom, 9)
    }

    private func headerIconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Glyph(symbol, 12)
                .foregroundStyle(M.sub)
                .frame(width: 28, height: 28)
                .background(M.over, in: Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: - Spatial Launcher (Ring / Pane / Deck)

    private var spatialLauncherSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            sectionTitle(L10n.t("menubar.hub.spatial", lang: lang))
            HStack(spacing: 8) {
                spatialCard(
                    title: L10n.t("menubar.hub.ring", lang: lang),
                    shortcut: "⌃⌥R",
                    symbol: "circle.hexagongrid",
                    tint: M.accent
                ) {
                    onOpenDestination(.actionRing(urls: nil))
                }
                spatialCard(
                    title: L10n.t("menubar.hub.pane", lang: lang),
                    shortcut: "⌃⌥P",
                    symbol: "square.grid.2x2",
                    tint: M.ok
                ) {
                    onOpenDestination(.hubPane(focusedSuit: nil))
                }
                spatialCard(
                    title: L10n.t("menubar.hub.deck", lang: lang),
                    shortcut: "⌃⌥L",
                    symbol: "rectangle.stack",
                    tint: M.warn
                ) {
                    onOpenDestination(.hubDeck(frontSuit: nil, spread: false))
                }
            }
        }
    }

    private func spatialCard(
        title: String,
        shortcut: String,
        symbol: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Glyph(symbol, 13)
                        .foregroundStyle(tint)
                        .frame(width: 26, height: 26)
                        .background(tint.opacity(0.14), in: M.shape(8))
                    Spacer(minLength: 2)
                    Text(shortcut)
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.muted)
                }
                Text(title)
                    .font(M.Fonts.small)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(M.card, in: M.shape(13))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Live Vitals Strip (On-Demand)

    private var liveVitalsSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            sectionTitle(L10n.t("menubar.hub.vitals", lang: lang))
            HStack(spacing: 8) {
                vitalMetricButton(
                    suit: .cpu,
                    label: L10n.t("menubar.hub.vitals.cpu", lang: lang),
                    value: String(format: "%.0f%%", vitals.cpuPercent),
                    symbol: "cpu"
                )
                vitalMetricButton(
                    suit: .memory,
                    label: L10n.t("menubar.hub.vitals.mem", lang: lang),
                    value: String(format: "%.1f GB", vitals.memoryUsedGB),
                    symbol: "memorychip"
                )
                vitalMetricButton(
                    suit: .storage,
                    label: L10n.t("menubar.hub.vitals.disk", lang: lang),
                    value: String(format: "%.0f GB", vitals.diskFreeGB),
                    symbol: "internaldrive"
                )
            }
        }
    }

    private func vitalMetricButton(
        suit: MenuBarHubSuit,
        label: String,
        value: String,
        symbol: String
    ) -> some View {
        let tone = MenuBarHubSuitPresentation.tone(for: suit, vitals: vitals)
        let tint = MenuBarHubSuitPresentation.accentColor(for: tone)
        return Button {
            onOpenDestination(.hubPane(focusedSuit: suit))
        } label: {
            HStack(spacing: 7) {
                Glyph(symbol, 11)
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(label)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.muted)
                    Text(value)
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(M.cell, in: M.shape(11))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Windowless Quick Actions Grid

    private var windowlessQuickActionsSection: some View {
        let columns = [
            GridItem(.flexible(), spacing: 7),
            GridItem(.flexible(), spacing: 7),
            GridItem(.flexible(), spacing: 7)
        ]

        return VStack(alignment: .leading, spacing: 7) {
            sectionTitle(L10n.t("menubar.hub.quick", lang: lang))
            LazyVGrid(columns: columns, spacing: 7) {
                quickActionTile(
                    title: L10n.t("menubar.hub.quick.capture", lang: lang),
                    symbol: "viewfinder",
                    isActive: false
                ) { onRunInstantAction(.captureArea) }

                quickActionTile(
                    title: L10n.t("menubar.hub.quick.ocr", lang: lang),
                    symbol: "text.viewfinder",
                    isActive: false
                ) { onRunInstantAction(.quickOCR) }

                quickActionTile(
                    title: L10n.t("menubar.hub.quick.pure_paste", lang: lang),
                    symbol: "doc.plaintext",
                    isActive: toggles.purePasteOn
                ) { onRunInstantAction(.togglePurePaste) }

                quickActionTile(
                    title: L10n.t("menubar.hub.quick.keep_awake", lang: lang),
                    symbol: "cup.and.saucer.fill",
                    isActive: toggles.keepAwakeOn
                ) { onRunInstantAction(.toggleKeepAwake) }

                quickActionTile(
                    title: L10n.t("menubar.hub.quick.dark_mode", lang: lang),
                    symbol: "circle.lefthalf.filled",
                    isActive: toggles.darkModeOn
                ) { onRunInstantAction(.toggleDarkMode) }

                quickActionTile(
                    title: L10n.t("menubar.hub.palette", lang: lang),
                    symbol: "command",
                    isActive: false
                ) { onRunInstantAction(.openPalette) }
            }
        }
    }

    private func quickActionTile(
        title: String,
        symbol: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 0) {
                    Glyph(symbol, 13)
                        .foregroundStyle(isActive ? M.accent : M.ink)
                    Spacer(minLength: 0)
                    if isActive {
                        Circle()
                            .fill(M.accent)
                            .frame(width: 6, height: 6)
                    }
                }
                Text(title)
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isActive ? M.accent.opacity(0.11) : M.cell, in: M.shape(11))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Module Quick Surface

    private var moduleSurfaceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionTitle(L10n.t("menubar.hub.modules", lang: lang))
                Spacer()
                Button(action: onOpenHub) {
                    Text(L10n.t("menubar.hub.open_hub", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.accent)
                }
                .buttonStyle(.plain)
            }

            if !modules.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(modules) { mod in
                            let selected = mod.id == selectedModuleID
                            Button {
                                onSelectModule(mod.id)
                            } label: {
                                HStack(spacing: 5) {
                                    Glyph(mod.iconSymbol, 11)
                                    Text(mod.name)
                                        .font(M.Fonts.caption)
                                        .lineLimit(1)
                                }
                                .foregroundStyle(selected ? M.selectedInk : M.sub)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .background(selected ? M.selectedRow : M.over, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            moduleSurface()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(M.card, in: M.shape(13))
        }
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(M.ok)
                .frame(width: 6, height: 6)
            Text(L10n.t("menubar.hub.status.ready", lang: lang) + " · ⌃⌥R / ⌃⌥P / ⌃⌥L")
                .font(M.Fonts.caption)
                .foregroundStyle(M.muted)
                .lineLimit(1)
            Spacer()
            Button(action: onQuit) {
                Text(L10n.t("shell.menubar.quit", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(M.over, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(M.Fonts.caption)
            .foregroundStyle(M.muted)
            .textCase(.uppercase)
    }
}

// MARK: - Live MenuBar Popover View

struct MenuBarPopoverView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    var onCopyPlain: (String) -> Void = { _ in }
    var onOpenHub: () -> Void = {}
    var onOpenPalette: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onClose: () -> Void = {}

    @State private var selectedPluginID: String?
    @State private var vitals: MenuBarHubVitalsSnapshot = MenuBarHubVitalsSnapshot.captureOnDemand(
        rightSafeWidth: 260,
        includeNetworkThroughput: false
    )
    @State private var toggles = MenuBarPopoverToggleStates(
        purePasteOn: NativeBrokerHub.shared.clipboard.purePasteDefault,
        keepAwakeOn: PowerBroker.shared.isKeepAwakeActive(),
        darkModeOn: NativeBrokerHub.shared.system.isDarkModeEnabled()
    )

    private var quickModules: [MenuBarPopoverQuickModuleItem] {
        let installed = host.installedPlugins.values
            .filter { $0.state == .active }
            .sorted { $0.manifest.name < $1.manifest.name }
        return installed.map { rec in
            let meta = L10n.localizedModuleMeta(id: rec.id, lang: appState.lang, fallback: rec.manifest)
            return MenuBarPopoverQuickModuleItem(
                id: rec.id,
                name: meta.name,
                iconSymbol: rec.manifest.iconSymbol
            )
        }
    }

    private var effectivePluginID: String? {
        if let id = selectedPluginID, quickModules.contains(where: { $0.id == id }) {
            return id
        }
        let active = appState.activePluginID
        if !active.isEmpty, quickModules.contains(where: { $0.id == active }) {
            return active
        }
        return quickModules.first?.id
    }

    var body: some View {
        MenuBarHubPopoverShell(
            lang: appState.lang,
            vitals: vitals,
            toggles: toggles,
            modules: quickModules,
            selectedModuleID: effectivePluginID,
            onSelectModule: { id in
                selectedPluginID = id
            },
            onOpenDestination: { destination in
                onClose()
                switch destination {
                case .commandPalette:
                    onOpenPalette()
                default:
                    QuickSurfaceRouter.shared.open(destination)
                }
            },
            onRunInstantAction: { action in
                switch action {
                case .captureArea, .quickOCR, .openRing, .openPane, .openDeck:
                    onClose()
                    QuickSurfaceRouter.shared.runInstantAction(action)
                case .openPalette:
                    onClose()
                    onOpenPalette()
                case .togglePurePaste:
                    host.togglePurePaste()
                    refreshToggles()
                case .toggleKeepAwake:
                    QuickSurfaceRouter.shared.runInstantAction(.toggleKeepAwake)
                    refreshToggles()
                case .toggleHideDesktop:
                    QuickSurfaceRouter.shared.runInstantAction(.toggleHideDesktop)
                case .toggleDarkMode:
                    QuickSurfaceRouter.shared.runInstantAction(.toggleDarkMode)
                    let dark = NativeBrokerHub.shared.system.isDarkModeEnabled()
                    appState.appearanceMode = dark ? .dark : .light
                    refreshToggles()
                }
            },
            onOpenHub: onOpenHub,
            onOpenSettings: onOpenSettings,
            onQuit: { NSApp.terminate(nil) },
            availableUpdateVersion: appState.availableUpdateRelease?.version,
            onInstallUpdate: appState.availableUpdateRelease.map { rel in
                {
                    onClose()
                    appState.downloadAndOpenUpdate(rel)
                }
            }
        ) {
            if let pluginID = effectivePluginID {
                FlagshipStudioRouter.shared.popoverView(
                    for: pluginID,
                    host: host,
                    appState: appState
                )
            } else {
                Text(L10n.t("menubar.hub.status.ready", lang: appState.lang))
                    .font(M.Fonts.small)
                    .foregroundStyle(M.muted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
            }
        }
        .onAppear {
            // 0-Polling: capture once when the popover opens
            vitals = MenuBarHubVitalsSnapshot.captureOnDemand(rightSafeWidth: 260, includeNetworkThroughput: false)
            refreshToggles()
        }
        .environment(\.appLanguage, appState.lang)
    }

    private func refreshToggles() {
        toggles = MenuBarPopoverToggleStates(
            purePasteOn: host.purePasteEnabled,
            keepAwakeOn: PowerBroker.shared.isKeepAwakeActive(),
            darkModeOn: NativeBrokerHub.shared.system.isDarkModeEnabled()
        )
    }
}
