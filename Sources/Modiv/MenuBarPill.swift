import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// 어댑티브 단일 NSStatusItem (CoreText 실측 폭으로 인접 메뉴바 아이콘 겹침 0px 보장).
@MainActor final class ModivStatusItem {
    let item: NSStatusItem
    private var badgeText: String = ""

    init(target: AnyObject, action: Selector) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "ModivStatusPill"
        item.behavior = []
        item.isVisible = true
        if let button = item.button {
            let lang = AppLanguage.system.resolved()
            let label = L10n.t("shell.menubar.host_label", lang: lang)
            button.image = ModivMarkRenderer.menuBarTemplateImage(size: 18, accessibilityDescription: label)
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

    func update(badge: String?) {
        let next = (badge ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard next != badgeText, let button = item.button else { return }
        badgeText = next
        if next.isEmpty {
            button.attributedTitle = NSAttributedString(string: "")
            button.title = ""
            button.imagePosition = .imageOnly
            item.length = 28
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
            let textWidth = ceil(attr.size().width)
            // 아이콘(18pt) + 좌우 패딩(18pt) + CoreText 실측 폭 = 절대 타 앱 아이콘과 겹치지 않음
            item.length = max(44, textWidth + 36)
            button.needsLayout = true
            button.needsDisplay = true
        }
    }

    func remove() {
        NSStatusBar.system.removeStatusItem(item)
    }
}

@MainActor final class MenuBarPopoverController: NSObject, NSWindowDelegate {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        var onCancel: () -> Void = {}
        override func cancelOperation(_ sender: Any?) { onCancel() }
    }

    private var panel: Panel?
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
        let width: CGFloat = 376
        let height: CGFloat = min(590, max(440, area.height - 32))
        let midX = button.window?.convertToScreen(button.convert(button.bounds, to: nil)).midX ?? area.midX
        let x = max(area.minX + 10, min(area.maxX - width - 10, (midX - width / 2).rounded()))
        let rect = CGRect(x: x, y: area.maxY - height - 6, width: width, height: height)

        let p: Panel
        if let existing = panel {
            p = existing
            p.setFrame(rect, display: true)
        } else {
            p = Panel(
                contentRect: rect,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.title = "Modiv"
            p.isReleasedWhenClosed = false
            p.isMovable = false
            p.isFloatingPanel = true
            p.collectionBehavior = [.moveToActiveSpace, .ignoresCycle, .transient]
            p.level = .popUpMenu
            p.hidesOnDeactivate = false
            p.animationBehavior = .none
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.onCancel = { [weak self] in self?.close() }
            p.delegate = self
            panel = p
        }
        p.appearance = appState.nsAppearance

        let root = MenuBarPopoverView(
            host: host,
            appState: appState,
            onCopyPlain: onCopyPlain,
            onOpenHub: { [weak self] in self?.close(); onOpenHub() },
            onOpenPalette: { [weak self] in self?.close(); onOpenPalette() },
            onOpenSettings: { [weak self] in self?.close(); onOpenSettings() },
            onClose: { [weak self] in self?.close() }
        )
        .frame(width: width, height: height)

        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        p.contentView = hosting
        p.makeKeyAndOrderFront(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let old = notification.object as? Panel, panel === old else { return }
        close()
    }

    func close() {
        guard let p = panel else { return }
        panel = nil
        p.delegate = nil
        p.orderOut(nil)
        p.contentView = nil
        p.close()
    }
}

struct MenuBarPopoverView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    var onCopyPlain: (String) -> Void = { _ in }
    var onOpenHub: () -> Void = {}
    var onOpenPalette: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onClose: () -> Void = {}

    @State private var selectedItemID: String?

    private var installedList: [InstalledPluginRecord] {
        Array(host.installedPlugins.values).sorted(by: { $0.id < $1.id })
    }

    private var activeRecord: InstalledPluginRecord? {
        host.installedPlugins[appState.activePluginID] ?? installedList.first
    }

    private var activeCount: Int {
        host.installedPlugins.values.filter { $0.state == .active }.count
    }

    var body: some View {
        VStack(spacing: 10) {
            headerBar
            if installedList.count > 1 {
                moduleSwitcherStrip
            }
            if activeRecord?.id == OfficialCatalog.clipboardID {
                quickControlsStrip
            }
            livePluginSurface
            footerStatusBar
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .crystal(.floating, 24)
        .clipShape(M.shape(24))
        .foregroundStyle(M.ink)
        .environment(\.colorScheme, appState.resolvedColorScheme)
        .environment(\.appLanguage, appState.lang)
        .environment(\.savingMemory, appState.savingMemory)
        .onExitCommand { onClose() }
    }

    private var headerBar: some View {
        HStack(spacing: 7) {
            ModivMark(size: 20)
            Text("Modiv")
                .font(.system(size: 15, weight: .semibold))
                .tracking(-0.3)
            StatusPill(
                label: activeCount > 0 ? "\(appState.t("common.active")) \(activeCount)" : "0",
                icon: activeCount > 0 ? "lock.shield.fill" : "shield",
                tone: activeCount > 0 ? .ok : .neutral
            )
            Spacer()
            if let rec = activeRecord {
                let pinned = host.isPinnedToMenuBar(rec.id)
                Tool(
                    pinned ? "pin.fill" : "pin",
                    pinned
                        ? appState.t("shell.menubar.unpin")
                        : appState.t("shell.menubar.pin"),
                    selected: pinned,
                    side: 28
                ) {
                    host.toggleMenuBarPin(pluginID: rec.id)
                }
            }
            Tool("magnifyingglass", appState.t("shell.menubar.open_palette"), side: 28) { onOpenPalette() }
            Tool("macwindow", appState.t("shell.menubar.open_hub"), side: 28) { onOpenHub() }
            Tool("gearshape", appState.t("tab.settings"), side: 28) { onOpenSettings() }
        }
    }

    private var moduleSwitcherStrip: some View {
        let quickTwo = Array(installedList.prefix(2))
        let grouped: [(category: String, items: [InstalledPluginRecord])] = {
            var map: [String: [InstalledPluginRecord]] = [:]
            for rec in installedList {
                let meta = L10n.localizedModuleMeta(id: rec.id, lang: appState.lang, fallback: rec.manifest)
                map[meta.category, default: []].append(rec)
            }
            return map.keys.sorted().map { ($0, map[$0] ?? []) }
        }()
        return HStack(spacing: 6) {
            ForEach(quickTwo) { rec in
                let selected = activeRecord?.id == rec.id
                let meta = L10n.localizedModuleMeta(id: rec.id, lang: appState.lang, fallback: rec.manifest)
                Button {
                    appState.activePluginID = rec.id
                } label: {
                    HStack(spacing: 5) {
                        Glyph(rec.manifest.iconSymbol, 11)
                        Text(meta.name)
                            .font(M.Fonts.small)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .foregroundStyle(selected ? M.accent : M.sub)
                    .background(selected ? M.accent.opacity(0.15) : M.cell, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 2)

            if installedList.count > 2 {
                Menu {
                    ForEach(grouped, id: \.category) { group in
                        Section(group.category) {
                            ForEach(group.items) { rec in
                                let meta = L10n.localizedModuleMeta(id: rec.id, lang: appState.lang, fallback: rec.manifest)
                                Button {
                                    appState.activePluginID = rec.id
                                } label: {
                                    Label(meta.name, systemImage: rec.manifest.iconSymbol)
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(L10n.tf("shell.menubar.all_count_fmt", lang: appState.lang, installedList.count))
                            .font(M.Fonts.small)
                            .fontWeight(.semibold)
                        Glyph("chevron.down", 9)
                    }
                    .foregroundStyle(M.ink)
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(M.cell, in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
    }

    private var quickControlsStrip: some View {
        HStack(spacing: 8) {
            Button {
                host.togglePurePaste()
            } label: {
                HStack(spacing: 6) {
                    Glyph("doc.plaintext", 12)
                        .foregroundStyle(host.purePasteEnabled ? M.ok : M.sub)
                    Text(host.purePasteEnabled ? appState.t("popover.pure_paste_on") : appState.t("popover.pure_paste_off"))
                        .font(M.Fonts.label)
                        .foregroundStyle(host.purePasteEnabled ? M.ok : M.sub)
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(host.purePasteEnabled ? M.ok.opacity(0.12) : M.cell, in: Capsule())
            }
            .buttonStyle(.plain)

            Spacer()

            StatusPill(label: appState.t("common.safe"), icon: "checkmark.shield", tone: .accent)
        }
    }

    @ViewBuilder private var livePluginSurface: some View {
        if let rec = activeRecord {
            if rec.state == .restricted {
                VStack(spacing: 12) {
                    Glyph("pause.circle", 28).foregroundStyle(M.sub)
                    Text(appState.t("common.paused"))
                        .font(M.Fonts.title)
                    Primary(title: appState.t("common.resume"), icon: "play.fill") {
                        host.toggleRestrictedMode(pluginID: rec.id)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(M.cell, in: M.shape(16))
            } else if rec.manifest.runtimeKind == .nativeFlagship {
                FlagshipStudioRouter.shared.popoverView(
                    for: rec.id,
                    host: host,
                    appState: appState
                )
                .id(rec.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if let tree = host.activeTrees[rec.id] {
                NativeReconcilerView(
                    tree: tree,
                    selectedItemID: $selectedItemID,
                    compact: true
                ) { actionID, payload in
                    if actionID == "copy_item", let text = payload["text"]?.stringValue {
                        onCopyPlain(text)
                    }
                    _ = try? host.dispatchAction(
                        pluginID: rec.id,
                        actionID: actionID,
                        payload: payload,
                        surface: .commandBar
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                VStack(spacing: 12) {
                    Glyph("pause.circle", 28).foregroundStyle(M.sub)
                    Text(appState.t("common.paused"))
                        .font(M.Fonts.title)
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(M.cell, in: M.shape(16))
            }
        } else {
            VStack(spacing: 12) {
                Glyph("doc.on.clipboard", 28).foregroundStyle(M.accent)
                Text(appState.t("hub.empty_title"))
                    .font(M.Fonts.title)
                Primary(title: appState.t("common.install"), icon: "arrow.down.circle") {
                    _ = try? host.installFromMarketplace(pluginID: OfficialCatalog.clipboardID)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(M.cell, in: M.shape(16))
        }
    }

    private var footerStatusBar: some View {
        HStack(spacing: 8) {
            let memBytes = Int64(activeRecord?.lastMemoryBytes ?? 0)
            HStack(spacing: 5) {
                Glyph("memorychip", 11).foregroundStyle(M.sub)
                Text(M.formatBytes(memBytes))
                    .font(M.Fonts.metric)
                    .foregroundStyle(M.sub)
            }
            Text("·").foregroundStyle(M.quiet)
            Text(appState.t("common.fast"))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
            Spacer()
            StatusPill(
                label: host.vaultAudit.userPreferencesPluginPlistCount == 0
                    ? appState.t("common.clean")
                    : "plist \(host.vaultAudit.userPreferencesPluginPlistCount)",
                tone: host.vaultAudit.userPreferencesPluginPlistCount == 0 ? .ok : .warn
            )
            KeyCap(label: "⌘K")
        }
        .padding(.top, 2)
    }
}
