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

@MainActor
final class MenuBarPopoverKeyboardBridge: ObservableObject {
    var onMoveUp: (() -> Void)?
    var onMoveDown: (() -> Void)?
    var onSubmit: (() -> Void)?
    var onClearSearchIfNeeded: (() -> Bool)?

    func moveUp() { onMoveUp?() }
    func moveDown() { onMoveDown?() }
    func submit() { onSubmit?() }
    func clearSearchIfNeeded() -> Bool { onClearSearchIfNeeded?() ?? false }
}

@MainActor final class MenuBarPopoverController: NSObject, NSWindowDelegate {
    private var panel: ModivFloatingPanel?
    private var keyMonitor: Any?
    private var keyboardBridge: MenuBarPopoverKeyboardBridge?

    var isShown: Bool { panel?.isVisible == true }
    var windowNumber: Int? { panel?.windowNumber }
    var currentFrame: CGRect? { panel?.frame }

    func toggle(
        at button: NSView,
        host: PluginHost,
        appState: ModivAppState,
        onCopyPlain: @escaping (String) -> Void,
        onOpenHub: @escaping () -> Void,
        onOpenPalette: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping @MainActor () -> Void = { NSApp.terminate(nil) }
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
                onOpenSettings: onOpenSettings,
                onQuit: onQuit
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
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping @MainActor () -> Void = { NSApp.terminate(nil) }
    ) {
        guard let screen = button.window?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let width: CGFloat = 376
        let maxHeight: CGFloat = min(720, max(440, area.height - 32))
        let midX = button.window?.convertToScreen(button.convert(button.bounds, to: nil)).midX ?? area.midX
        let x = max(area.minX + 10, min(area.maxX - width - 10, (midX - width / 2).rounded()))

        let bridge = MenuBarPopoverKeyboardBridge()
        keyboardBridge = bridge

        let root = MenuBarPopoverView(
            host: host,
            appState: appState,
            onCopyPlain: onCopyPlain,
            onOpenHub: { [weak self] in self?.close(); onOpenHub() },
            onOpenPalette: { [weak self] in self?.close(); onOpenPalette() },
            onOpenSettings: { [weak self] in self?.close(); onOpenSettings() },
            onClose: { [weak self] in self?.close() },
            onQuit: onQuit,
            keyboardBridge: bridge
        )
        .frame(width: width)

        let probe = NSHostingView(rootView: root)
        probe.appearance = appState.nsAppearance
        probe.layoutSubtreeIfNeeded()
        let fittedHeight = ceil(probe.fittingSize.height)
        let height: CGFloat = min(maxHeight, max(360, fittedHeight > 0 ? fittedHeight : 580))

        let hosting = NSHostingView(rootView: root.frame(maxHeight: .infinity, alignment: .top))
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.appearance = appState.nsAppearance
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
            p.onEscape = { [weak self] in
                guard let self else { return }
                if self.keyboardBridge?.clearSearchIfNeeded() == true {
                    return
                }
                self.close()
            }
            p.onResignKey = { [weak self] in self?.close() }
            p.delegate = self
            panel = p
        }
        p.appearance = appState.nsAppearance

        hosting.frame = CGRect(origin: .zero, size: rect.size)
        p.contentView = hosting

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !reduceMotion {
            p.alphaValue = 0
        }
        p.present(frame: rect, level: .popUpMenu, policy: .menuBarPopover)
        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                p.animator().alphaValue = 1
            }
        }
        installKeyMonitor()
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible, panel.isKeyWindow else {
                return event
            }
            if let textView = panel.firstResponder as? NSTextView, textView.hasMarkedText() {
                return event
            }
            switch event.keyCode {
            case 125: // Down arrow
                self.keyboardBridge?.moveDown()
                return nil
            case 126: // Up arrow
                self.keyboardBridge?.moveUp()
                return nil
            case 36, 76: // Return / Enter
                self.keyboardBridge?.submit()
                return nil
            case 53: // Escape
                if self.keyboardBridge?.clearSearchIfNeeded() == true {
                    return nil
                }
                self.close()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let old = notification.object as? ModivFloatingPanel, panel === old else { return }
        close()
    }

    func close() {
        removeKeyMonitor()
        keyboardBridge = nil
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
    var badge: MenuBarPopoverModuleBadge = .none
}

/// Reusable borderless list row shared across Quick Actions and Modules.
private struct MenuBarPopoverListRow<Trailing: View>: View {
    let symbol: String
    let title: String
    var isActive: Bool = false
    var isSelected: Bool = false
    let accessibilityID: String
    let action: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var rowBackground: Color {
        if isSelected { return M.selectedRow }
        if isHovered { return M.hoverRow }
        return .clear
    }

    private var iconColor: Color {
        if isSelected { return M.selectedInk }
        if isActive { return M.accent }
        return isHovered ? M.ink : M.sub
    }

    private var titleColor: Color {
        isSelected ? M.selectedInk : M.ink
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Glyph(symbol, 13)
                    .foregroundStyle(iconColor)
                    .frame(width: 18, height: 18)

                Text(title)
                    .font(M.Fonts.label)
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 8)

                trailing()
            }
            .padding(.horizontal, 8)
            .frame(height: 31)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(rowBackground, in: M.shape(8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityID)
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
        }
    }
}

/// Compact borderless switch indicator used inside toggleable Quick Action rows.
private struct MenuBarPopoverMiniToggle: View {
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule()
                .fill(isOn ? M.primaryFill : M.over)
                .frame(width: 26, height: 15)
            Circle()
                .fill(Color.white)
                .frame(width: 11, height: 11)
                .shadow(color: Color.black.opacity(0.16), radius: 1.5, y: 0.5)
                .padding(2)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.8), value: isOn)
        .accessibilityHidden(true)
    }
}

/// Compact borderless icon button used in the popover header.
private struct MenuBarPopoverHeaderButton: View {
    let symbol: String
    let label: String
    let accessibilityID: String
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Glyph(symbol, 12.5)
                .foregroundStyle(isHovered ? M.ink : M.sub)
                .frame(width: 26, height: 26)
                .background(isHovered ? M.hoverRow : Color.clear, in: M.shape(7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(accessibilityID)
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
        }
    }
}

/// Compact single-line vital indicator with mini progress bar under the header.
private struct MenuBarPopoverVitalButton: View {
    let label: String
    let value: String
    let fillRatio: Double
    let barColor: Color
    let accessibilityID: String
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(label)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.muted)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text(value)
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                GeometryReader { geo in
                    let clamped = max(0.04, min(1.0, fillRatio))
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(M.over)
                        Capsule()
                            .fill(barColor)
                            .frame(width: max(3, geo.size.width * clamped))
                    }
                }
                .frame(height: 2.5)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isHovered ? M.hoverRow : Color.clear, in: M.shape(7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityID)
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
        }
    }
}

/// Primary Spatial Dock segment button (Ring / Pane / Deck).
private struct MenuBarPopoverSpatialSegment: View {
    let title: String
    let shortcut: String
    let symbol: String
    let isSelected: Bool
    let accessibilityID: String
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fillColor: Color {
        if isSelected { return M.selectedRow }
        if isHovered { return M.card }
        return scheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.86)
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    Glyph(symbol, 12.5)
                        .foregroundStyle(isSelected ? M.selectedInk : M.ink)
                    Text(title)
                        .font(M.Fonts.label)
                        .fontWeight(.semibold)
                        .foregroundStyle(isSelected ? M.selectedInk : M.ink)
                        .lineLimit(1)
                }
                Text(shortcut)
                    .font(M.Fonts.mono(9.5))
                    .foregroundStyle(isSelected ? M.selectedInk.opacity(0.82) : M.muted)
                    .lineLimit(1)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .background(fillColor, in: M.shape(8.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityID)
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
        }
    }
}

/// Quiet borderless text button used in the footer.
private struct MenuBarPopoverQuietButton: View {
    let title: String
    var tint: Color = M.muted
    var hoverTint: Color = M.ink
    let accessibilityID: String
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(M.Fonts.caption)
                .foregroundStyle(isHovered ? hoverTint : tint)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(isHovered ? M.hoverRow : Color.clear, in: M.shape(6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityID)
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
        }
    }
}

/// Shared borderless Status Bar Command Center layout used by both the live popover
/// and headless `--menubar-verify` 1px visual verification.
struct MenuBarHubPopoverShell<ModuleSurface: View>: View {
    private enum NavigableItem: Identifiable, Equatable {
        case spatialRing
        case spatialPane
        case spatialDeck
        case quick(QuickInstantAction)
        case module(String)

        var id: String {
            switch self {
            case .spatialRing: return "spatial.ring"
            case .spatialPane: return "spatial.pane"
            case .spatialDeck: return "spatial.deck"
            case .quick(let action): return "quick.\(action.rawValue)"
            case .module(let id): return "module.\(id)"
            }
        }
    }

    private struct QuickActionDescriptor: Identifiable {
        let action: QuickInstantAction
        let id: String
        let title: String
        let keywords: String
        let symbol: String
        let toggleState: Bool?
        let statusLabel: String?
        let shortcutHint: String?
    }

    private struct SpatialDescriptor: Identifiable {
        let item: NavigableItem
        let id: String
        let title: String
        let keywords: String
        let shortcut: String
        let symbol: String
        let destination: QuickSurfaceDestination
    }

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
    var keyboardBridge: MenuBarPopoverKeyboardBridge? = nil
    @ViewBuilder let moduleSurface: () -> ModuleSurface

    @State private var searchQuery: String = ""
    @State private var selectedIndex: Int? = nil
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isSearching: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var allSpatialEntries: [SpatialDescriptor] {
        [
            SpatialDescriptor(
                item: .spatialRing,
                id: "popover.spatial.ring",
                title: L10n.t("menubar.hub.ring", lang: lang),
                keywords: "ring action ring 링 액션 링",
                shortcut: "⌃⌥R",
                symbol: "circle.hexagongrid",
                destination: .actionRing(urls: nil)
            ),
            SpatialDescriptor(
                item: .spatialPane,
                id: "popover.spatial.pane",
                title: L10n.t("menubar.hub.pane", lang: lang),
                keywords: "pane hub 패인 허브",
                shortcut: "⌃⌥P",
                symbol: "square.grid.2x2",
                destination: .hubPane(focusedSuit: nil)
            ),
            SpatialDescriptor(
                item: .spatialDeck,
                id: "popover.spatial.deck",
                title: L10n.t("menubar.hub.deck", lang: lang),
                keywords: "deck cards 덱 카드",
                shortcut: "⌃⌥L",
                symbol: "rectangle.stack",
                destination: .hubDeck(frontSuit: nil, spread: false)
            )
        ]
    }

    private var visibleSpatialEntries: [SpatialDescriptor] {
        guard isSearching else { return allSpatialEntries }
        return allSpatialEntries.filter { entry in
            MenuBarPopoverLogic.matches(
                MenuBarPopoverSearchEntry(id: entry.id, title: entry.title, keywords: entry.keywords),
                query: searchQuery
            )
        }
    }

    private var allQuickActions: [QuickActionDescriptor] {
        let onText = L10n.t("menubar.hub.status.active", lang: lang)
        let offText = L10n.t("menubar.hub.status.off", lang: lang)
        let appearanceText = toggles.darkModeOn
            ? L10n.t("menubar.hub.appearance.dark", lang: lang)
            : L10n.t("menubar.hub.appearance.light", lang: lang)

        return [
            QuickActionDescriptor(
                action: .captureArea,
                id: "popover.quick.capture",
                title: L10n.t("menubar.hub.quick.capture", lang: lang),
                keywords: "capture screenshot area 영역 캡처 스크린샷",
                symbol: "viewfinder",
                toggleState: nil,
                statusLabel: nil,
                shortcutHint: nil
            ),
            QuickActionDescriptor(
                action: .quickOCR,
                id: "popover.quick.ocr",
                title: L10n.t("menubar.hub.quick.ocr", lang: lang),
                keywords: "ocr text scan 화면 텍스트 추출",
                symbol: "text.viewfinder",
                toggleState: nil,
                statusLabel: nil,
                shortcutHint: nil
            ),
            QuickActionDescriptor(
                action: .togglePurePaste,
                id: "popover.quick.pure_paste",
                title: L10n.t("menubar.hub.quick.pure_paste", lang: lang),
                keywords: "pure paste plain text 순수 붙여넣기 서식 제거",
                symbol: "doc.plaintext",
                toggleState: toggles.purePasteOn,
                statusLabel: toggles.purePasteOn ? onText : offText,
                shortcutHint: nil
            ),
            QuickActionDescriptor(
                action: .toggleKeepAwake,
                id: "popover.quick.keep_awake",
                title: L10n.t("menubar.hub.quick.keep_awake", lang: lang),
                keywords: "keep awake sleep display 화면 켜짐 유지 잠자기 방지",
                symbol: "sun.max",
                toggleState: toggles.keepAwakeOn,
                statusLabel: toggles.keepAwakeOn ? onText : offText,
                shortcutHint: nil
            ),
            QuickActionDescriptor(
                action: .toggleDarkMode,
                id: "popover.quick.dark_mode",
                title: L10n.t("menubar.hub.quick.dark_mode", lang: lang),
                keywords: "dark light mode appearance theme 화면 모드 다크 라이트",
                symbol: "circle.lefthalf.filled",
                toggleState: toggles.darkModeOn,
                statusLabel: appearanceText,
                shortcutHint: nil
            ),
            QuickActionDescriptor(
                action: .openPalette,
                id: "popover.quick.palette",
                title: L10n.t("menubar.hub.palette", lang: lang),
                keywords: "command palette search 명령 팔레트 검색",
                symbol: "command",
                toggleState: nil,
                statusLabel: nil,
                shortcutHint: "⌘K"
            )
        ]
    }

    private var visibleQuickActions: [QuickActionDescriptor] {
        guard isSearching else { return allQuickActions }
        return allQuickActions.filter { item in
            MenuBarPopoverLogic.matches(
                MenuBarPopoverSearchEntry(id: item.id, title: item.title, keywords: item.keywords),
                query: searchQuery
            )
        }
    }

    private var visibleModules: [MenuBarPopoverQuickModuleItem] {
        if isSearching {
            return Array(
                modules.filter { mod in
                    MenuBarPopoverLogic.matches(
                        MenuBarPopoverSearchEntry(id: mod.id, title: mod.name),
                        query: searchQuery
                    )
                }
                .prefix(8)
            )
        }
        return Array(modules.prefix(4))
    }

    private var navigableItems: [NavigableItem] {
        var list: [NavigableItem] = []
        list.append(contentsOf: visibleSpatialEntries.map(\.item))
        list.append(contentsOf: visibleQuickActions.map { .quick($0.action) })
        list.append(contentsOf: visibleModules.map { .module($0.id) })
        return list
    }

    private var selectedItem: NavigableItem? {
        guard let idx = selectedIndex, navigableItems.indices.contains(idx) else { return nil }
        return navigableItems[idx]
    }

    private func activateItem(_ item: NavigableItem) {
        switch item {
        case .spatialRing:
            onOpenDestination(.actionRing(urls: nil))
        case .spatialPane:
            onOpenDestination(.hubPane(focusedSuit: nil))
        case .spatialDeck:
            onOpenDestination(.hubDeck(frontSuit: nil, spread: false))
        case .quick(let action):
            onRunInstantAction(action)
        case .module(let id):
            onSelectModule(id)
        }
    }

    private func moveSelection(delta: Int) {
        let count = navigableItems.count
        let next = MenuBarPopoverLogic.moveSelection(current: selectedIndex, delta: delta, count: count)
        if reduceMotion {
            selectedIndex = next
        } else {
            withAnimation(.easeOut(duration: 0.1)) {
                selectedIndex = next
            }
        }
    }

    private func submitSelection() {
        if let selectedItem {
            activateItem(selectedItem)
        } else if let first = navigableItems.first {
            activateItem(first)
        }
    }

    private func bindKeyboardBridge() {
        guard let keyboardBridge else { return }
        keyboardBridge.onMoveDown = { moveSelection(delta: 1) }
        keyboardBridge.onMoveUp = { moveSelection(delta: -1) }
        keyboardBridge.onSubmit = { submitSelection() }
        keyboardBridge.onClearSearchIfNeeded = {
            if !searchQuery.isEmpty {
                searchQuery = ""
                selectedIndex = nil
                return true
            }
            return false
        }
    }

    private var popoverBodyStack: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !visibleSpatialEntries.isEmpty {
                spatialDockSection
            }

            if !visibleQuickActions.isEmpty {
                quickActionsSection
            }

            if !visibleModules.isEmpty || !isSearching {
                modulesListSection
            }

            if isSearching && navigableItems.isEmpty {
                Text(L10n.t("menubar.hub.search.empty", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.muted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 20)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let ver = availableUpdateVersion, let onInstallUpdate {
                updateBannerSection(version: ver, action: onInstallUpdate)
            }
            headerSection
            compactVitalsStrip
            searchInputSection

            popoverBodyStack

            footerSection
        }
        .crystal(.floating, 16)
        .onAppear {
            bindKeyboardBridge()
            searchFocused = true
        }
        .onChange(of: searchQuery) { _, newValue in
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                selectedIndex = nil
            } else {
                selectedIndex = navigableItems.isEmpty ? nil : 0
            }
        }
        .onKeyPress(.upArrow) {
            moveSelection(delta: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveSelection(delta: 1)
            return .handled
        }
        .onKeyPress(.return) {
            submitSelection()
            return .handled
        }
    }

    // MARK: - Top Update Banner (N393)

    private func updateBannerSection(version: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Glyph("arrow.down.circle.fill", 13)
                    .foregroundStyle(M.accent)
                Text(L10n.tf("shell.menubar.install_update_fmt", lang: lang, version))
                    .font(M.Fonts.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Glyph("chevron.right", 10)
                    .foregroundStyle(M.accent)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(M.accent.opacity(0.12), in: M.shape(9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("popover.update.banner")
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 7) {
            ModivMark(size: 16)
            Text("Modiv")
                .font(M.Fonts.title)
                .foregroundStyle(M.ink)

            Spacer(minLength: 4)

            MenuBarPopoverHeaderButton(
                symbol: "magnifyingglass",
                label: L10n.t("menubar.hub.palette", lang: lang),
                accessibilityID: "popover.header.palette"
            ) {
                onOpenDestination(.commandPalette(initialQuery: searchQuery))
            }
            MenuBarPopoverHeaderButton(
                symbol: "macwindow",
                label: L10n.t("menubar.hub.open_hub", lang: lang),
                accessibilityID: "popover.header.hub"
            ) {
                onOpenHub()
            }
            MenuBarPopoverHeaderButton(
                symbol: "gearshape",
                label: L10n.t("shell.menubar.settings", lang: lang),
                accessibilityID: "popover.header.settings"
            ) {
                onOpenSettings()
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, availableUpdateVersion != nil ? 8 : 11)
        .padding(.bottom, 4)
    }

    // MARK: - Compact Live Vitals Strip (Single Line + Mini Bars)

    private var compactVitalsStrip: some View {
        HStack(spacing: 6) {
            MenuBarPopoverVitalButton(
                label: L10n.t("menubar.hub.vitals.cpu", lang: lang),
                value: String(format: "%.0f%%", vitals.cpuPercent),
                fillRatio: vitals.cpuPercent / 100.0,
                barColor: vitalBarColor(ratio: vitals.cpuPercent / 100.0),
                accessibilityID: "popover.vital.cpu"
            ) {
                onOpenDestination(.hubPane(focusedSuit: .cpu))
            }

            MenuBarPopoverVitalButton(
                label: L10n.t("menubar.hub.vitals.mem", lang: lang),
                value: String(format: "%.1fG", vitals.memoryUsedGB),
                fillRatio: vitals.memoryUsedRatio,
                barColor: vitalBarColor(ratio: vitals.memoryUsedRatio),
                accessibilityID: "popover.vital.memory"
            ) {
                onOpenDestination(.hubPane(focusedSuit: .memory))
            }

            MenuBarPopoverVitalButton(
                label: L10n.t("menubar.hub.vitals.disk", lang: lang),
                value: String(format: "%.0fG", vitals.diskFreeGB),
                fillRatio: vitals.diskUsedRatio,
                barColor: vitalBarColor(ratio: vitals.diskUsedRatio),
                accessibilityID: "popover.vital.storage"
            ) {
                onOpenDestination(.hubPane(focusedSuit: .storage))
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }

    private func vitalBarColor(ratio: Double) -> Color {
        if ratio >= 0.90 { return M.danger }
        if ratio >= 0.78 { return M.warn }
        return M.accent
    }

    // MARK: - Search / Command Input

    private var searchInputSection: some View {
        HStack(spacing: 7) {
            Glyph("magnifyingglass", 12)
                .foregroundStyle(M.muted)

            TextField(
                L10n.t("menubar.hub.search.placeholder", lang: lang),
                text: $searchQuery
            )
            .textFieldStyle(.plain)
            .font(M.Fonts.label)
            .foregroundStyle(M.ink)
            .focused($searchFocused)
            .onSubmit {
                submitSelection()
            }
            .accessibilityIdentifier("popover.search.field")

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                    selectedIndex = nil
                } label: {
                    Glyph("xmark.circle.fill", 12)
                        .foregroundStyle(M.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t("shell.field.clear", lang: lang))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 31)
        .background(M.over, in: M.shape(9))
        .padding(.horizontal, 12)
        .padding(.bottom, 2)
    }

    // MARK: - Primary Spatial Dock (Ring / Pane / Deck)

    private var spatialDockSection: some View {
        HStack(spacing: 3) {
            ForEach(visibleSpatialEntries) { entry in
                MenuBarPopoverSpatialSegment(
                    title: entry.title,
                    shortcut: entry.shortcut,
                    symbol: entry.symbol,
                    isSelected: selectedItem == entry.item,
                    accessibilityID: entry.id
                ) {
                    onOpenDestination(entry.destination)
                }
            }
        }
        .padding(3)
        .background(M.over, in: M.shape(11))
    }

    // MARK: - Windowless Quick Actions (Borderless List Rows)

    private var quickActionsSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionTitle(L10n.t("menubar.hub.quick", lang: lang))
                .padding(.horizontal, 6)
                .padding(.bottom, 2)

            ForEach(visibleQuickActions) { item in
                let selected = selectedItem == .quick(item.action)
                MenuBarPopoverListRow(
                    symbol: item.symbol,
                    title: item.title,
                    isActive: item.toggleState == true,
                    isSelected: selected,
                    accessibilityID: item.id,
                    action: { onRunInstantAction(item.action) }
                ) {
                    if let isOn = item.toggleState, let statusLabel = item.statusLabel {
                        HStack(spacing: 7) {
                            Text(statusLabel)
                                .font(M.Fonts.caption)
                                .foregroundStyle(selected ? M.selectedInk : (isOn ? M.accent : M.muted))
                                .lineLimit(1)
                            MenuBarPopoverMiniToggle(isOn: isOn)
                        }
                    } else if let shortcutHint = item.shortcutHint {
                        Text(shortcutHint)
                            .font(M.Fonts.mono(10))
                            .foregroundStyle(selected ? M.selectedInk.opacity(0.85) : M.muted)
                    }
                }
            }
        }
    }

    // MARK: - Modules Vertical List (Non-Clipping, Pinned/Recent First)

    private var modulesListSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                sectionTitle(L10n.t("menubar.hub.modules", lang: lang))
                Spacer()
                MenuBarPopoverQuietButton(
                    title: L10n.t("menubar.hub.open_hub", lang: lang),
                    tint: M.accent,
                    hoverTint: M.accent,
                    accessibilityID: "popover.modules.open_hub",
                    action: onOpenHub
                )
            }
            .padding(.leading, 6)
            .padding(.trailing, 1)

            ForEach(visibleModules) { mod in
                let selected = selectedItem == .module(mod.id)
                MenuBarPopoverListRow(
                    symbol: mod.iconSymbol,
                    title: mod.name,
                    isActive: mod.id == selectedModuleID && !isSearching,
                    isSelected: selected,
                    accessibilityID: "popover.module.\(mod.id)",
                    action: { onSelectModule(mod.id) }
                ) {
                    HStack(spacing: 5) {
                        if let badgeText = badgeLabel(for: mod.badge) {
                            Text(badgeText)
                                .font(M.Fonts.caption)
                                .foregroundStyle(selected ? M.selectedInk.opacity(0.85) : M.muted)
                                .lineLimit(1)
                        }
                        Glyph("chevron.right", 10)
                            .foregroundStyle(selected ? M.selectedInk.opacity(0.85) : M.muted.opacity(0.7))
                    }
                }
            }
        }
    }

    private func badgeLabel(for badge: MenuBarPopoverModuleBadge) -> String? {
        switch badge {
        case .none: return nil
        case .pinned: return L10n.t("menubar.hub.badge.pinned", lang: lang)
        case .recent: return L10n.t("menubar.hub.badge.recent", lang: lang)
        }
    }

    // MARK: - Quiet Minimal Footer

    private var footerSection: some View {
        HStack(spacing: 8) {
            Text("↑↓ · ⏎ · Esc")
                .font(M.Fonts.mono(10))
                .foregroundStyle(M.muted.opacity(0.85))
                .lineLimit(1)

            Spacer(minLength: 8)

            MenuBarPopoverQuietButton(
                title: L10n.t("shell.menubar.quit", lang: lang),
                tint: M.muted,
                hoverTint: M.ink,
                accessibilityID: "popover.footer.quit",
                action: onQuit
            )
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 9)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(M.Fonts.caption)
            .foregroundStyle(M.muted)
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
    var onQuit: () -> Void = { NSApp.terminate(nil) }
    var keyboardBridge: MenuBarPopoverKeyboardBridge? = nil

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
        let activePlugins = host.installedPlugins.values
            .filter { $0.state == .active }
            .sorted { $0.manifest.name < $1.manifest.name }
        let byID = Dictionary(uniqueKeysWithValues: activePlugins.map { ($0.id, $0) })
        let prioritized = MenuBarPopoverLogic.prioritizeModuleIDs(
            allIDs: activePlugins.map(\.id),
            pinnedIDs: host.pinnedMenuBarPluginIDs,
            recentID: appState.activePluginID,
            favoriteIDs: host.favoritePluginIDs
        )
        return prioritized.compactMap { entry in
            guard let rec = byID[entry.id] else { return nil }
            let meta = L10n.localizedModuleMeta(id: rec.id, lang: appState.lang, fallback: rec.manifest)
            return MenuBarPopoverQuickModuleItem(
                id: rec.id,
                name: meta.name,
                iconSymbol: rec.manifest.iconSymbol,
                badge: entry.badge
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
                onClose()
                QuickSurfaceRouter.shared.open(.mainHub(pluginID: id))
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
                    QuickSurfaceRouter.shared.runInstantAction(.togglePurePaste)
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
            onQuit: onQuit,
            availableUpdateVersion: appState.availableUpdateRelease?.version,
            onInstallUpdate: appState.availableUpdateRelease.map { rel in
                {
                    onClose()
                    appState.downloadAndOpenUpdate(rel)
                }
            },
            keyboardBridge: keyboardBridge
        ) {
            EmptyView()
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
            purePasteOn: NativeBrokerHub.shared.clipboard.purePasteDefault,
            keepAwakeOn: PowerBroker.shared.isKeepAwakeActive(),
            darkModeOn: NativeBrokerHub.shared.system.isDarkModeEnabled()
        )
    }
}
