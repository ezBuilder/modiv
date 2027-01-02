import AppKit
import ModivBrokers
import ModivCore
import os
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Notch Hub Mode

enum NotchOverlayMode: String, CaseIterable, Identifiable {
    case shelf
    case media
    case iceBar

    var id: String { rawValue }
}

// MARK: - NotchOverlayController (OverlayPanelManager.notchHub)

@MainActor
final class NotchOverlayController: ObservableObject {
    static let shared = NotchOverlayController()

    @Published var isOpen: Bool = false {
        didSet {
            let value = isOpen
            overlayOpenState.withLock { $0 = value }
        }
    }
    @Published var boxPhase: NotchBoxPhase = .idlePill
    @Published var anchorStyle: NotchBoxAnchorStyle = .notchAttached
    @Published var isPinned: Bool = false
    @Published var activeMode: NotchOverlayMode = .shelf
    @Published var shelves: [ShelfGroup] = NotchShelfBroker.shared.shelvesSnapshot()
    @Published var activeShelfID: UUID = NotchShelfBroker.shared.activeShelfID()
    @Published var items: [NotchShelfItem] = []
    @Published var media: NotchMediaSnapshot = NotchMediaSnapshot()
    @Published var menuBarAnalysis: MenuBarAnalysisSnapshot = MenuBarManagerBroker.shared.analyzeMenuBar()
    @Published var hudNotification: NotchHUDNotification? = nil
    @Published var lanSession: LANShareSession = NotchShelfBroker.shared.currentLANSession()
    @Published var statusNote: String? = nil
    @Published var isEdgeDocked: Bool = false
    @Published var hubState: MenuBarHubState = MenuBarHubState()
    @Published var hubVitals: MenuBarHubVitalsSnapshot = MenuBarHubVitalsSnapshot()
    @Published var hubIcons: [MenuBarHubIconItem] = []
    @Published var quickPeek: NotchBoxQuickPeekSnapshot = NotchBoxQuickPeekSnapshot()
    @Published var recentClipboard: [NotchQuickClipboardItem] = []
    @Published var shortcutsAccessibilityActive: Bool = false

    let hubAudio = MenuBarHubAudio.shared
    weak var externalRouteDelegate: (any NotchBoxExternalRouteDelegate)?

    private var stateMachine = NotchBoxStateMachine()
    private let shortcutRouter = NotchBoxShortcutRouter()
    nonisolated private let overlayOpenState = OSAllocatedUnfairLock(initialState: false)
    private var activeScreenIDs: Set<String> = []
    private var stateTimerTask: Task<Void, Never>?
    private var hudDismissTask: Task<Void, Never>?
    private var screenObserver: NSObjectProtocol?
    private var keyMonitor: Any?
    private var activeProxyMenu: MenuBarAXProxyMenu?
    private var currentLang: ResolvedLanguage = AppLanguage.system.resolved()

    private init() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleScreenParametersChanged()
            }
        }
    }

    /// Starts global shortcut routing (`⌃⌥N/S/M/O/H`, `Esc`) via Carbon HotKeys (no Accessibility required)
    /// plus `GlobalEventTapHub` fallback when Accessibility is granted.
    func activateShortcuts(lang: ResolvedLanguage) {
        currentLang = lang
        let settings = NotchShelfBroker.shared.currentSettings()
        stateMachine.timing = settings.notchTimingConfig
        _ = stateMachine.handle(.setPinned(settings.notchPinned))
        isPinned = settings.notchPinned

        let carbonCount = shortcutRouter.registerCarbonHotKeys { [weak self] action in
            Task { @MainActor in
                self?.handleShortcutAction(action)
            }
        }

        let openState = overlayOpenState
        let tapActive = shortcutRouter.startGlobalListening(
            isOverlayOpen: {
                openState.withLock { $0 }
            },
            onAction: { [weak self] action in
                Task { @MainActor in
                    self?.handleShortcutAction(action)
                }
            }
        )
        shortcutsAccessibilityActive = (carbonCount > 0) || tapActive
    }

    func deactivateShortcuts() {
        shortcutRouter.stopGlobalListening()
        shortcutsAccessibilityActive = false
    }

    /// Unified routing entry point shared with N383 Ring/Deck/Pane surfaces.
    func route(_ route: NotchBoxSurfaceRoute, lang: ResolvedLanguage? = nil) {
        if let lang { currentLang = lang }
        if externalRouteDelegate?.notchBoxWillRoute(route) == true {
            return
        }
        switch route {
        case .notchShelf:
            showExpanded(lang: currentLang, mode: .shelf)
        case .notchMedia:
            showExpanded(lang: currentLang, mode: .media)
        case .notchIceBar(let preferDeck):
            if let preferDeck {
                hubState.setStyle(preferDeck ? .deck : .pane)
            }
            showExpanded(lang: currentLang, mode: .iceBar)
        case .compactHUD(let note):
            showHUD(note, lang: currentLang)
        case .externalRing:
            hide()
        case .dismissAll:
            hide()
        }
    }

    func handleShortcutAction(_ action: NotchBoxShortcutAction) {
        switch action {
        case .toggleNotch:
            toggleExpanded(lang: currentLang)
        case .openShelf:
            toggleExpanded(lang: currentLang, mode: .shelf)
        case .openMedia:
            toggleExpanded(lang: currentLang, mode: .media)
        case .toggleIceBar:
            if isOpen && activeMode == .iceBar && hudNotification == nil {
                let nextStyle: MenuBarHubStyle = (hubState.style == .pane) ? .deck : .pane
                hubState.setStyle(nextStyle)
            } else {
                showExpanded(lang: currentLang, mode: .iceBar)
            }
        case .peekHUD:
            let snap = NotchBoxQuickPeekSnapshot.captureOnDemand()
            quickPeek = snap
            let batPart = snap.batteryPercent.map { "BAT \($0)%" } ?? "AC"
            let note = NotchHUDNotification(
                kind: snap.keepAwakeActive ? .keepAwake : .brightness,
                title: L10n.t("notch.box.hud.quick_status", lang: currentLang),
                subtitle: "CPU \(snap.cpuPercent)%  MEM \(snap.memoryPercent)%  \(batPart)",
                level: snap.batteryPercent.map { Double($0) / 100.0 }
            )
            showHUD(note, lang: currentLang)
        case .escape:
            handleEscapePress()
        }
    }

    func handleEscapePress() {
        if activeMode == .iceBar && boxPhase == .expanded {
            performHubKeyAction(.escape)
            return
        }
        let res = stateMachine.handle(.escapePressed(searchHasText: false, hasFocusOrDeckExpanded: false))
        applyStateMachineResult(res)
        if res.escapeStep == .collapseToIdle {
            hide()
        }
    }

    func togglePin() {
        let next = !isPinned
        isPinned = next
        _ = stateMachine.handle(.setPinned(next))
        NotchShelfBroker.shared.updateSettings { $0.notchPinned = next }
    }

    func toggleKeepAwakeFromNotch() {
        let next = !PowerBroker.shared.isKeepAwakeActive()
        _ = PowerBroker.shared.setKeepAwake(enabled: next)
        quickPeek = NotchBoxQuickPeekSnapshot.captureOnDemand()
        statusNote = L10n.t(next ? "notch.box.hud.keep_awake_on" : "notch.box.hud.keep_awake_off", lang: currentLang)
    }

    func copyQuickClipboardItem(_ item: NotchQuickClipboardItem) {
        if let entry = ClipboardProBroker.shared.entry(byID: item.id) {
            _ = ClipboardProBroker.shared.copyToPasteboard(entry)
        } else {
            _ = ClipboardProBroker.shared.copyPlainString(item.preview)
        }
        statusNote = L10n.t("notch.box.quick_clipboard_copied", lang: currentLang)
    }

    /// Reconciles disconnected displays immediately on `didChangeScreenParametersNotification`
    /// so orphaned panels never remain off-screen.
    func handleScreenParametersChanged() {
        let liveScreens = NotchBoxGeometry.liveScreens()
        let orphans = NotchBoxGeometry.reconcileOrphanedScreens(
            activeScreenIDs: activeScreenIDs,
            currentScreens: liveScreens
        )
        if !orphans.isEmpty {
            activeScreenIDs.subtract(orphans)
            if !isOpen {
                OverlayPanelManager.shared.hide(slot: .notchHub)
            }
        }
        repositionIfOpen()
    }

    func repositionIfOpen() {
        guard isOpen else { return }
        if let note = hudNotification, boxPhase == .compactHUD {
            showHUD(note, lang: currentLang)
        } else if boxPhase == .hoverPeek || boxPhase == .dragReceive {
            showCompactPeek(phase: boxPhase, lang: currentLang)
        } else {
            showExpanded(lang: currentLang, mode: activeMode)
        }
    }

    func syncFromBrokers() {
        shelves = NotchShelfBroker.shared.shelvesSnapshot()
        activeShelfID = NotchShelfBroker.shared.activeShelfID()
        items = NotchShelfBroker.shared.itemsSnapshot()
        media = NotchShelfBroker.shared.fetchNowPlaying()
        lanSession = NotchShelfBroker.shared.currentLANSession()
        menuBarAnalysis = MenuBarManagerBroker.shared.analyzeMenuBar()
        quickPeek = NotchBoxQuickPeekSnapshot.captureOnDemand()
        recentClipboard = captureRecentClipboardItems(limit: 3)
        syncHubSnapshot(includeNetwork: false)
    }

    private func captureRecentClipboardItems(limit: Int) -> [NotchQuickClipboardItem] {
        let res = ClipboardProBroker.shared.search(query: "", limit: limit)
        return res.entries.prefix(limit).map { entry in
            let previewSource = entry.text.isEmpty ? entry.previewTitle : entry.text
            let clean = previewSource
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return NotchQuickClipboardItem(
                id: entry.id,
                title: entry.previewTitle,
                preview: clean.isEmpty ? entry.previewTitle : String(clean.prefix(28)),
                iconSymbol: entry.kind.iconSymbol
            )
        }
    }

    private func applyStateMachineResult(_ result: NotchBoxTransitionResult) {
        boxPhase = result.phase
        isPinned = result.isPinned
        switch result.timerDirective {
        case .none:
            break
        case .cancelAll:
            stateTimerTask?.cancel()
            stateTimerTask = nil
        case .scheduleHoverDwell(let delay):
            scheduleStateTimer(delay: delay) { [weak self] in
                guard let self else { return }
                let next = self.stateMachine.handle(.hoverDwellElapsed(timestamp: CFAbsoluteTimeGetCurrent()))
                self.applyStateMachineResult(next)
                if next.phase == .hoverPeek {
                    self.showCompactPeek(phase: .hoverPeek, lang: self.currentLang)
                }
            }
        case .scheduleDragDwell(let delay):
            scheduleStateTimer(delay: delay) { [weak self] in
                guard let self else { return }
                let next = self.stateMachine.handle(.dragDwellElapsed(timestamp: CFAbsoluteTimeGetCurrent()))
                self.applyStateMachineResult(next)
                if next.phase == .dragReceive {
                    self.showCompactPeek(phase: .dragReceive, lang: self.currentLang)
                }
            }
        case .scheduleExitHysteresis(let delay):
            scheduleStateTimer(delay: delay) { [weak self] in
                guard let self else { return }
                let next = self.stateMachine.handle(.exitHysteresisElapsed(timestamp: CFAbsoluteTimeGetCurrent()))
                self.applyStateMachineResult(next)
                if next.phase == .idlePill {
                    self.hide()
                }
            }
        case .scheduleHUDAutoDismiss:
            break
        }
    }

    private func scheduleStateTimer(delay: TimeInterval, action: @escaping @MainActor () -> Void) {
        stateTimerTask?.cancel()
        stateTimerTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0.005, delay) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            action()
        }
    }

    /// Shows the compact HoverPeek or DragReceive pill anchored to the notch or Floating Island.
    func showCompactPeek(phase: NotchBoxPhase, lang: ResolvedLanguage) {
        currentLang = lang
        boxPhase = phase
        hudNotification = nil
        hudDismissTask?.cancel()
        quickPeek = NotchBoxQuickPeekSnapshot.captureOnDemand()
        media = NotchShelfBroker.shared.fetchNowPlaying()
        items = NotchShelfBroker.shared.itemsSnapshot()
        isOpen = true

        let settings = NotchShelfBroker.shared.currentSettings()
        let screens = NotchBoxGeometry.liveScreens()
        let size = CGSize(width: phase == .dragReceive ? 316 : 292, height: 38)
        let placement = NotchBoxGeometry.computePlacement(
            screens: screens,
            pointerLocation: NSEvent.mouseLocation,
            phase: phase,
            panelSize: size,
            scope: settings.notchDisplayScope,
            fallbackStyle: settings.notchFallbackStyle,
            edgeDockPreferences: settings.edgeDockPreferences,
            allowInFullscreen: !settings.notchAutoHideOnFullscreen,
            preferredScreenID: settings.edgeDockPreferredScreenID,
            activeScreenIDs: activeScreenIDs
        )
        if placement.shouldHideForFullscreen {
            hide()
            return
        }
        anchorStyle = placement.anchorStyle
        if let sid = placement.screenID { activeScreenIDs.insert(sid) }

        OverlayPanelManager.shared.show(
            slot: .notchHub,
            frame: placement.frame,
            appearance: NSAppearance(named: .darkAqua),
            activates: false,
            ignoresMouseEvents: false,
            onEscape: { [weak self] in self?.hide() }
        ) {
            NotchPeekPillView(
                phase: phase,
                anchorStyle: placement.anchorStyle,
                itemCount: self.items.count,
                media: self.media,
                quickPeek: self.quickPeek,
                lang: lang,
                onTapOpen: { [weak self] in
                    guard let self else { return }
                    self.showExpanded(lang: self.currentLang, mode: self.activeMode)
                }
            )
        }
    }

    func syncHubSnapshot(includeNetwork: Bool) {
        let hiddenItems = menuBarAnalysis.items.filter { $0.isHiddenBehindNotch || $0.section != .visible }
        let source = hiddenItems.isEmpty ? Array(menuBarAnalysis.items.prefix(12)) : hiddenItems
        var perBundleCounts: [String: Int] = [:]
        let mapped: [MenuBarHubIconItem] = source.map { entry in
            let key = entry.bundleID.isEmpty ? "pid:\(entry.ownerPID)" : entry.bundleID
            let idx = perBundleCounts[key, default: 0]
            perBundleCounts[key] = idx + 1
            return MenuBarHubIconItem(entry: entry, axIndex: idx)
        }
        hubIcons = mapped
        hubState.syncOrderedBundleIDs(with: mapped)
        if activeMode == .iceBar || includeNetwork {
            hubVitals = MenuBarHubVitalsSnapshot.captureOnDemand(
                rightSafeWidth: menuBarAnalysis.geometry.rightSafeWidth,
                includeNetworkThroughput: includeNetwork
            )
        }
    }

    func switchMode(_ mode: NotchOverlayMode) {
        activeMode = mode
        syncFromBrokers()
        if isOpen && hudNotification == nil {
            showExpanded(lang: currentLang, mode: mode)
        }
    }

    private func panelSize(for mode: NotchOverlayMode) -> CGSize {
        switch mode {
        case .iceBar:
            return CGSize(width: 540, height: 500)
        case .shelf:
            return CGSize(width: 476, height: 276)
        case .media:
            return CGSize(width: 468, height: 248)
        }
    }

    func toggleExpanded(lang: ResolvedLanguage, mode: NotchOverlayMode? = nil) {
        if isOpen && boxPhase == .expanded && (mode == nil || mode == activeMode) {
            hide()
            return
        }
        showExpanded(lang: lang, mode: mode ?? activeMode)
    }

    func showExpanded(lang: ResolvedLanguage, mode: NotchOverlayMode = .shelf) {
        currentLang = lang
        activeMode = mode
        hudNotification = nil
        hudDismissTask?.cancel()
        stateTimerTask?.cancel()
        let transition = stateMachine.handle(.openExpanded(tab: mode.asBoxTab))
        boxPhase = transition.phase
        syncFromBrokers()
        isOpen = true

        let geo = MenuBarManagerBroker.shared.measureNotchGeometry()
        let panelSize = panelSize(for: mode)
        let settings = NotchShelfBroker.shared.currentSettings()
        let liveScreens = NotchBoxGeometry.liveScreens()
        let fallbackScreens = liveScreens.isEmpty
            ? [NotchBoxScreenInfo(
                id: "fallback",
                frame: CGRect(x: 0, y: 0, width: geo.screenWidth, height: geo.screenHeight),
                safeAreaTop: geo.hasNotch ? geo.menuBarHeight : 0,
                notchWidth: geo.notchWidth,
                menuBarHeight: geo.menuBarHeight,
                isBuiltIn: geo.hasNotch
            )]
            : liveScreens
        let placement = NotchBoxGeometry.computePlacement(
            screens: fallbackScreens,
            pointerLocation: NSEvent.mouseLocation,
            phase: .expanded,
            panelSize: panelSize,
            scope: settings.notchDisplayScope,
            fallbackStyle: settings.notchFallbackStyle,
            edgeDockPreferences: settings.edgeDockPreferences,
            allowInFullscreen: !settings.notchAutoHideOnFullscreen,
            preferredScreenID: settings.edgeDockPreferredScreenID,
            activeScreenIDs: activeScreenIDs
        )
        if placement.shouldHideForFullscreen {
            hide()
            return
        }
        anchorStyle = placement.anchorStyle
        isEdgeDocked = (placement.anchorStyle == .edgeDock)
        if let sid = placement.screenID { activeScreenIDs.insert(sid) }
        if placement.didFallbackScreen && isEdgeDocked {
            statusNote = L10n.t("shelf.edge_dock.screen_fallback_note", lang: lang)
        }
        let frame = placement.frame

        if mode == .iceBar {
            installKeyMonitor()
        } else {
            removeKeyMonitor()
            hubAudio.rest()
        }

        OverlayPanelManager.shared.show(
            slot: .notchHub,
            frame: frame,
            appearance: mode == .iceBar ? nil : NSAppearance(named: .darkAqua),
            activates: true,
            ignoresMouseEvents: false,
            policy: .notchExpanded,
            onEscape: { [weak self] in
                guard let self else { return }
                self.handleEscapePress()
            }
        ) {
            NotchFloatingPanelView(controller: self, lang: lang)
        }
    }

    func showHUD(_ notification: NotchHUDNotification, lang: ResolvedLanguage) {
        currentLang = lang
        let transition = stateMachine.handle(.hudTriggered(notification, timestamp: CFAbsoluteTimeGetCurrent()))
        guard transition.phase == .compactHUD else { return }
        boxPhase = .compactHUD
        hudNotification = notification
        isOpen = true
        hudDismissTask?.cancel()

        let geo = MenuBarManagerBroker.shared.measureNotchGeometry()
        let panelW: CGFloat = max(316, geo.notchWidth + 132)
        let panelH: CGFloat = max(50, geo.menuBarHeight + 18)
        let settings = NotchShelfBroker.shared.currentSettings()
        let screens = NotchBoxGeometry.liveScreens()
        let placement = NotchBoxGeometry.computePlacement(
            screens: screens.isEmpty
                ? [NotchBoxScreenInfo(
                    id: "fallback",
                    frame: CGRect(x: 0, y: 0, width: geo.screenWidth, height: geo.screenHeight),
                    safeAreaTop: geo.hasNotch ? geo.menuBarHeight : 0,
                    notchWidth: geo.notchWidth,
                    menuBarHeight: geo.menuBarHeight,
                    isBuiltIn: geo.hasNotch
                )]
                : screens,
            pointerLocation: NSEvent.mouseLocation,
            phase: .compactHUD,
            panelSize: CGSize(width: panelW, height: panelH),
            scope: settings.notchDisplayScope,
            fallbackStyle: settings.notchFallbackStyle,
            edgeDockPreferences: settings.edgeDockPreferences,
            allowInFullscreen: true,
            preferredScreenID: settings.edgeDockPreferredScreenID,
            activeScreenIDs: activeScreenIDs
        )
        anchorStyle = placement.anchorStyle
        if let sid = placement.screenID { activeScreenIDs.insert(sid) }

        var hudPolicy = FloatingPanelPolicy.notchPassive
        hudPolicy.ignoresMouseEvents = transition.ignoresMouseEvents
        OverlayPanelManager.shared.show(
            slot: .notchHub,
            frame: placement.frame,
            appearance: NSAppearance(named: .darkAqua),
            activates: false,
            ignoresMouseEvents: transition.ignoresMouseEvents,
            policy: hudPolicy,
            onEscape: { [weak self] in self?.hide() }
        ) {
            NotchCompactHUDView(notification: notification, anchorStyle: placement.anchorStyle, lang: lang)
        }

        let dismissDelay = stateMachine.timing.hudAutoDismissDelay
        hudDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(dismissDelay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            if self?.hudNotification?.timestamp == notification.timestamp {
                _ = self?.stateMachine.handle(.hudAutoDismissElapsed(timestamp: CFAbsoluteTimeGetCurrent()))
                self?.hide()
            }
        }
    }

    func hide() {
        if isOpen && hudNotification == nil && activeMode == .shelf {
            _ = NotchShelfBroker.shared.recordCurrentShelfSnapshot(reason: .closed)
        }
        removeKeyMonitor()
        hubAudio.rest()
        activeProxyMenu = nil
        stateTimerTask?.cancel()
        stateTimerTask = nil
        hudDismissTask?.cancel()
        hudDismissTask = nil
        hudNotification = nil
        _ = stateMachine.handle(.dismissRequested)
        boxPhase = .idlePill
        isOpen = false
        OverlayPanelManager.shared.hide(slot: .notchHub)
        externalRouteDelegate?.notchBoxDidDismiss()
    }

    // MARK: - Hub Keyboard, AX Proxy Menu & Promotion

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyEvent(event)
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func handleKeyEvent(_ event: NSEvent) -> NSEvent? {
        guard isOpen, activeMode == .iceBar, hudNotification == nil else {
            return event
        }
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty else { return event }

        let isEditingTextField = (NSApp.keyWindow?.firstResponder is NSTextView)
        switch event.keyCode {
        case 53: // Escape
            performHubKeyAction(.escape)
            return nil
        case 48: // Tab / Shift+Tab
            let reverse = event.modifierFlags.contains(.shift)
            performHubKeyAction(.tab(reverse: reverse))
            return nil
        case 36, 76: // Return / Enter
            performHubKeyAction(.submit)
            return nil
        case 49: // Space
            if isEditingTextField { return event }
            performHubKeyAction(.space)
            return nil
        case 51: // Backspace
            if isEditingTextField { return event }
            performHubKeyAction(.backspace)
            return nil
        case 123: // Left arrow
            if isEditingTextField { return event }
            performHubKeyAction(.arrow(.left))
            return nil
        case 124: // Right arrow
            if isEditingTextField { return event }
            performHubKeyAction(.arrow(.right))
            return nil
        case 125: // Down arrow
            performHubKeyAction(.arrow(.down))
            return nil
        case 126: // Up arrow
            performHubKeyAction(.arrow(.up))
            return nil
        default:
            if isEditingTextField { return event }
            guard let chars = event.charactersIgnoringModifiers, !chars.isEmpty else {
                return event
            }
            if chars.count == 1, let digit = Int(chars), (1...6).contains(digit) {
                performHubKeyAction(.number(digit))
                return nil
            }
            if let typed = event.characters, !typed.isEmpty {
                let result = performHubKeyAction(.typeCharacter(typed))
                return result == .handled ? nil : event
            }
            return event
        }
    }

    @discardableResult
    func performHubKeyAction(_ action: MenuBarHubKeyAction) -> MenuBarHubCommandResult {
        let visibleIcons = hubState.orderedAndFilteredIcons(from: hubIcons)
        let result = hubState.handleKeyAction(action, visibleIconCount: visibleIcons.count)
        switch result {
        case .handled:
            hubAudio.play(hubState.frontSuit.shortcutNumber + 1)
            if (hubState.style == .pane && hubState.focusedSuit == .network)
                || (hubState.style == .deck && hubState.frontSuit == .network) {
                syncHubSnapshot(includeNetwork: true)
            }
        case .requestClose:
            hide()
        case .activateSelectedIcon:
            let refreshed = hubState.orderedAndFilteredIcons(from: hubIcons)
            if refreshed.indices.contains(hubState.selectedIconIndex) {
                openHubIconMenu(refreshed[hubState.selectedIconIndex])
            }
        case .ignored:
            break
        }
        return result
    }

    func openHubIconMenu(_ item: MenuBarHubIconItem) {
        let location = NSEvent.mouseLocation
        let target = MenuBarAXExtraTarget(
            bundleID: item.bundleID,
            pid: item.pid,
            index: item.axIndex,
            title: item.name
        )

        if item.pid > 0 && MenuBarAXTrustChecker.isAllApplicationsTrusted() {
            Task.detached(priority: .userInitiated) { [weak self] in
                let snapshot = MenuBarAXMenuService.fetchMenuSnapshot(for: target)
                await MainActor.run {
                    guard let self else { return }
                    if let snapshot, let proxy = MenuBarAXProxyMenu.build(from: snapshot) {
                        self.activeProxyMenu = proxy
                        proxy.menu.popUp(positioning: nil, at: location, in: nil)
                        self.activeProxyMenu = nil
                    } else {
                        self.fallbackOpenHiddenIcon(item)
                    }
                }
            }
        } else {
            fallbackOpenHiddenIcon(item)
        }
    }

    private func fallbackOpenHiddenIcon(_ item: MenuBarHubIconItem) {
        MenuBarManagerBroker.shared.expandOverflow()
        if item.pid > 0 {
            _ = NSRunningApplication(processIdentifier: item.pid)?.activate()
        }
        syncFromBrokers()
        statusNote = L10n.t("shelf.notch.ice_expanded_note", lang: currentLang)
    }

    func promoteHubIconToMenuBar(_ item: MenuBarHubIconItem) {
        hubState.promoteToMenuBar(bundleID: item.id)
        if !item.bundleID.isEmpty {
            MenuBarManagerBroker.shared.setSection(.visible, for: item.bundleID)
        }
        MenuBarManagerBroker.shared.expandOverflow()
        syncFromBrokers()
        statusNote = currentLang == .ko ? "\(item.name) 메뉴바로 복귀" : "\(item.name) returned to menu bar"
    }

    func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let resolvedURL: URL?
                    if let data = item as? Data {
                        resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let url = item as? URL {
                        resolvedURL = url
                    } else if let str = item as? String {
                        resolvedURL = URL(string: str)
                    } else {
                        resolvedURL = nil
                    }
                    guard let fileURL = resolvedURL, fileURL.isFileURL else { return }
                    DispatchQueue.main.async {
                        _ = NotchShelfBroker.shared.addFileURLs([fileURL])
                        NotchOverlayController.shared.syncFromBrokers()
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                    let str: String?
                    if let url = item as? URL { str = url.absoluteString }
                    else if let data = item as? Data { str = String(data: data, encoding: .utf8) }
                    else { str = item as? String }
                    guard let raw = str else { return }
                    DispatchQueue.main.async {
                        _ = NotchShelfBroker.shared.addWebURL(raw)
                        NotchOverlayController.shared.syncFromBrokers()
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                accepted = true
                let suggested = provider.suggestedName ?? "Shelf-Image"
                provider.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { data, _ in
                    if let data, !data.isEmpty {
                        DispatchQueue.main.async {
                            _ = NotchShelfBroker.shared.addImageData(data, suggestedName: suggested, fileExtension: "png")
                            NotchOverlayController.shared.syncFromBrokers()
                        }
                        return
                    }
                    provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { rawData, _ in
                        guard let rawData, !rawData.isEmpty else { return }
                        DispatchQueue.main.async {
                            _ = NotchShelfBroker.shared.addImageData(rawData, suggestedName: suggested, fileExtension: "png")
                            NotchOverlayController.shared.syncFromBrokers()
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                    let str: String?
                    if let s = item as? String { str = s }
                    else if let data = item as? Data { str = String(data: data, encoding: .utf8) }
                    else { str = nil }
                    guard let text = str else { return }
                    DispatchQueue.main.async {
                        _ = NotchShelfBroker.shared.addText(text)
                        NotchOverlayController.shared.syncFromBrokers()
                    }
                }
            }
        }
        return accepted
    }
}

// MARK: - Expanded Dynamic Island Floating View

struct NotchFloatingPanelView: View {
    @ObservedObject var controller: NotchOverlayController
    let lang: ResolvedLanguage
    @State private var isDropTargeted = false

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }

    private var isHubAdaptiveMode: Bool {
        controller.activeMode == .iceBar
    }

    private var isKo: Bool {
        lang == .ko
    }

    var body: some View {
        let content = VStack(spacing: 10) {
            topBar
            Group {
                switch controller.activeMode {
                case .shelf:
                    shelfBody
                case .media:
                    mediaBody
                case .iceBar:
                    iceBarBody
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDrop(of: [.fileURL, .url, .plainText, .image], isTargeted: $isDropTargeted) { providers in
            controller.handleDroppedProviders(providers)
        }

        if isHubAdaptiveMode {
            content
                .crystal(.floating, controller.isEdgeDocked ? 20 : 22)
        } else {
            content
                .background(
                    UnevenRoundedRectangle(
                        topLeadingRadius: controller.isEdgeDocked ? 20 : 10,
                        bottomLeadingRadius: controller.isEdgeDocked ? 20 : 24,
                        bottomTrailingRadius: controller.isEdgeDocked ? 20 : 24,
                        topTrailingRadius: controller.isEdgeDocked ? 20 : 10,
                        style: .continuous
                    )
                    .fill(M.tint(0x0B101B).opacity(0.96))
                    .shadow(color: Color.black.opacity(0.42), radius: 22, y: 10)
                )
                .preferredColorScheme(.dark)
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                notchModeChip(.shelf, icon: "tray.and.arrow.down.fill", label: L10n.tf("shelf.notch.tab_shelf", lang: lang, controller.items.count))
                notchModeChip(.media, icon: "waveform", label: t("shelf.notch.tab_media"))
                notchModeChip(.iceBar, icon: "menubar.rectangle", label: t("shelf.notch.tab_icebar"))
            }

            Spacer(minLength: 4)

            if let note = controller.statusNote {
                Text(note)
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.ok)
                    .lineLimit(1)
            }

            Button {
                controller.togglePin()
            } label: {
                Glyph(controller.isPinned ? "pin.fill" : "pin", 10)
                    .foregroundStyle(controller.isPinned ? M.accent : (isHubAdaptiveMode ? M.sub : Color.white.opacity(0.68)))
                    .frame(width: 24, height: 24)
                    .background(
                        controller.isPinned ? M.accent.opacity(0.18) : (isHubAdaptiveMode ? M.over : Color.white.opacity(0.08)),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(t(controller.isPinned ? "notch.box.unpin" : "notch.box.pin"))

            Button {
                controller.hide()
            } label: {
                Glyph("xmark", 10.5)
                    .foregroundStyle(isHubAdaptiveMode ? M.sub : Color.white.opacity(0.75))
                    .frame(width: 24, height: 24)
                    .background(isHubAdaptiveMode ? M.over : Color.white.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(t("common.close"))
        }
    }

    private func notchModeChip(_ mode: NotchOverlayMode, icon: String, label: String) -> some View {
        let selected = controller.activeMode == mode
        let unselectedFG: Color = isHubAdaptiveMode ? M.sub : Color.white.opacity(0.65)
        let unselectedBG: Color = isHubAdaptiveMode ? M.over : Color.white.opacity(0.08)

        return Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                controller.switchMode(mode)
            }
        } label: {
            HStack(spacing: 5) {
                Glyph(icon, 10.5)
                Text(label)
                    .font(M.Fonts.small.monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? .white : unselectedFG)
            .padding(.horizontal, 10)
            .frame(height: 25)
            .background(selected ? M.primaryFill : unselectedBG, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var shelfBody: some View {
        VStack(spacing: 8) {
            if controller.shelves.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(controller.shelves) { shelf in
                            let selected = shelf.id == controller.activeShelfID
                            let dotColor = M.tint(Int(shelf.color.hexValue))
                            let label = (shelf.isDefault && shelf.name == ShelfGroup.defaultName) ? t("shelf.multi.default_name") : shelf.name
                            Button {
                                _ = NotchShelfBroker.shared.switchShelf(id: shelf.id)
                                controller.syncFromBrokers()
                            } label: {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(dotColor)
                                        .frame(width: 7, height: 7)
                                    Text(label)
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(selected ? .white : Color.white.opacity(0.65))
                                        .lineLimit(1)
                                    Text("\(shelf.items.count)")
                                        .font(M.Fonts.mono(9.5))
                                        .foregroundStyle(selected ? dotColor : Color.white.opacity(0.45))
                                }
                                .padding(.horizontal, 9)
                                .frame(height: 22)
                                .background(selected ? dotColor.opacity(0.22) : Color.white.opacity(0.07), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            if controller.items.isEmpty {
                VStack(spacing: 6) {
                    Glyph("arrow.down.doc.fill", 22)
                        .foregroundStyle(isDropTargeted ? M.ok : M.accent)
                    Text(t("shelf.notch.drop_headline"))
                        .font(M.Fonts.label)
                        .foregroundStyle(.white)
                    Text(t("shelf.notch.drop_sub"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(Color.white.opacity(0.58))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    (isDropTargeted ? M.ok.opacity(0.20) : Color.white.opacity(0.06)),
                    in: M.shape(14)
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(controller.items) { item in
                            notchItemTile(item)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: .infinity)
            }

            HStack(spacing: 6) {
                notchActionButton("doc.zipper", "ZIP") {
                    let res = NotchShelfBroker.shared.compressItemsToZIP()
                    switch res {
                    case .success(let zipURL):
                        _ = NotchShelfBroker.shared.addFileURLs([zipURL])
                        controller.syncFromBrokers()
                        controller.statusNote = zipURL.lastPathComponent
                    case .failure:
                        controller.statusNote = t("shelf.notch.need_files")
                    }
                }
                notchActionButton("airplayaudio", "AirDrop") {
                    _ = NotchShelfBroker.shared.shareViaAirDrop()
                }
                notchActionButton("eye", t("shelf.notch.quick_look")) {
                    _ = NotchShelfBroker.shared.openQuickLook()
                }
                notchActionButton("wifi", controller.lanSession.isRunning ? ":\(controller.lanSession.port)" : "LAN") {
                    if controller.lanSession.isRunning {
                        NotchShelfBroker.shared.stopLANShare()
                    } else {
                        _ = NotchShelfBroker.shared.startLANShare()
                    }
                    controller.syncFromBrokers()
                }
                Spacer(minLength: 4)
                if !controller.items.isEmpty {
                    notchActionButton("trash", t("shelf.drop.clear"), destructive: true) {
                        NotchShelfBroker.shared.clearItems()
                        controller.syncFromBrokers()
                    }
                }
            }

            NotchQuickToolsStrip(
                quickPeek: controller.quickPeek,
                recentClipboard: controller.recentClipboard,
                lang: lang,
                onToggleKeepAwake: { controller.toggleKeepAwakeFromNotch() },
                onCopyClipboardItem: { controller.copyQuickClipboardItem($0) }
            )
        }
    }

    private func notchItemTile(_ item: NotchShelfItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Glyph(item.iconSymbol, 16)
                    .foregroundStyle(FlagshipPalette.secondary)
                Spacer()
                Button {
                    NotchShelfBroker.shared.removeItem(id: item.id)
                    controller.syncFromBrokers()
                } label: {
                    Glyph("xmark", 9)
                        .foregroundStyle(Color.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t("common.remove"))
            }
            Text(item.title)
                .font(M.Fonts.caption)
                .foregroundStyle(.white)
                .lineLimit(2)
            Spacer(minLength: 0)
            Text(M.formatBytes(Int64(item.sizeBytes)))
                .font(M.Fonts.mono(9.5))
                .foregroundStyle(Color.white.opacity(0.6))
        }
        .padding(9)
        .frame(width: 112, height: 96, alignment: .topLeading)
        .background(Color.white.opacity(0.09), in: M.shape(12))
        .onDrag {
            defer { NotchShelfBroker.shared.handleDragOutCompleted(itemID: item.id) }
            if let fileURL = item.fileURL {
                return NSItemProvider(contentsOf: fileURL) ?? NSItemProvider(object: fileURL as NSURL)
            }
            if let urlStr = item.urlString, let url = URL(string: urlStr) {
                return NSItemProvider(object: url as NSURL)
            }
            return NSItemProvider(object: (item.textContent ?? item.title) as NSString)
        }
    }

    private var mediaBody: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    M.shape(12)
                        .fill(LinearGradient(colors: [M.primaryFill.opacity(0.85), FlagshipPalette.indigo.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Glyph(controller.media.isPlaying ? "music.note" : "play.rectangle.fill", 22)
                        .foregroundStyle(.white)
                }
                .frame(width: 56, height: 56)

                VStack(alignment: .leading, spacing: 3) {
                    Text(controller.media.hasTrack ? controller.media.title : t("shelf.notch.media_empty"))
                        .font(M.Fonts.title)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(controller.media.artist.isEmpty ? t("shelf.notch.media_ready_sub") : controller.media.artist)
                        .font(M.Fonts.caption)
                        .foregroundStyle(Color.white.opacity(0.68))
                        .lineLimit(1)
                    if !controller.media.album.isEmpty {
                        Text(controller.media.album)
                            .font(M.Fonts.caption)
                            .foregroundStyle(Color.white.opacity(0.48))
                            .lineLimit(1)
                    }
                }
                Spacer()

                // 기능성 오디오 파형 바 (Canvas)
                Canvas { ctx, size in
                    let bars = [0.35, 0.78, 0.55, 0.92, 0.44]
                    let w: CGFloat = 3.5
                    let gap: CGFloat = 3.0
                    for (i, amp) in bars.enumerated() {
                        let scale = controller.media.isPlaying ? amp : 0.22
                        let h = max(4, size.height * scale)
                        let rect = CGRect(x: CGFloat(i) * (w + gap), y: (size.height - h) / 2, width: w, height: h)
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(M.ok))
                    }
                }
                .frame(width: 32, height: 26)
            }
            .padding(12)
            .background(Color.white.opacity(0.07), in: M.shape(14))

            HStack(spacing: 14) {
                mediaControlButton("backward.fill", label: t("shelf.media.prev")) {
                    _ = NotchShelfBroker.shared.sendMediaCommand(.previousTrack)
                    controller.syncFromBrokers()
                }
                mediaControlButton(controller.media.isPlaying ? "pause.fill" : "play.fill", label: t(controller.media.isPlaying ? "shelf.media.pause" : "shelf.media.play"), primary: true) {
                    _ = NotchShelfBroker.shared.sendMediaCommand(.togglePlayPause)
                    controller.syncFromBrokers()
                }
                mediaControlButton("forward.fill", label: t("shelf.media.next")) {
                    _ = NotchShelfBroker.shared.sendMediaCommand(.nextTrack)
                    controller.syncFromBrokers()
                }
            }
        }
    }

    private func mediaControlButton(_ symbol: String, label: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Glyph(symbol, primary ? 16 : 13.5)
                .foregroundStyle(.white)
                .frame(width: primary ? 46 : 36, height: 34)
                .background(primary ? M.primaryFill : Color.white.opacity(0.10), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var iceBarBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                // Pane (default) / Deck (optional) dual UI switcher
                HStack(spacing: 3) {
                    hubStyleChip(.pane, icon: "square.grid.2x2", label: isKo ? "패널" : "Pane")
                    hubStyleChip(.deck, icon: "rectangle.stack", label: isKo ? "덱" : "Deck")
                }
                .padding(2)
                .background(M.over, in: Capsule())

                Spacer(minLength: 4)

                Text(L10n.tf("shelf.notch.right_safe", lang: lang, Int(controller.menuBarAnalysis.geometry.rightSafeWidth)))
                    .font(M.Fonts.metric)
                    .foregroundStyle(M.ok)
                    .lineLimit(1)

                Button {
                    controller.hubAudio.isEnabled.toggle()
                    if controller.hubAudio.isEnabled {
                        controller.hubAudio.play(5)
                    }
                } label: {
                    Glyph(controller.hubAudio.isEnabled ? "speaker.wave.2.fill" : "speaker.slash", 11)
                        .foregroundStyle(controller.hubAudio.isEnabled ? M.accent : M.muted)
                        .frame(width: 24, height: 24)
                        .background(M.over, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isKo ? "물방울 피드백 소리 전환" : "Toggle hub audio feedback")
                .help(isKo ? "선택적 펜타토닉 사운드 피드백" : "Optional pentatonic audio feedback")
            }

            if controller.hubState.style == .pane {
                MenuBarHubPaneView(
                    state: $controller.hubState,
                    icons: controller.hubIcons,
                    vitals: controller.hubVitals,
                    lang: lang,
                    audio: controller.hubAudio,
                    onOpenIconMenu: { controller.openHubIconMenu($0) },
                    onPromoteIcon: { controller.promoteHubIconToMenuBar($0) },
                    onRefreshVitals: { controller.syncHubSnapshot(includeNetwork: $0) }
                )
            } else {
                MenuBarHubDeckView(
                    state: $controller.hubState,
                    icons: controller.hubIcons,
                    vitals: controller.hubVitals,
                    lang: lang,
                    audio: controller.hubAudio,
                    onOpenIconMenu: { controller.openHubIconMenu($0) },
                    onPromoteIcon: { controller.promoteHubIconToMenuBar($0) },
                    onRefreshVitals: { controller.syncHubSnapshot(includeNetwork: $0) }
                )
            }

            HStack(spacing: 6) {
                let collapsed = controller.menuBarAnalysis.config.isCollapsed
                let orderReversed = controller.menuBarAnalysis.dividerOrder == .reversed
                    || controller.menuBarAnalysis.lastCollapseRefusedOrder == .reversed
                hubFooterButton(
                    collapsed ? "chevron.right.circle" : "chevron.left.circle",
                    collapsed ? t("shelf.notch.expand_hidden") : t("shelf.notch.collapse_overflow")
                ) {
                    if collapsed {
                        MenuBarManagerBroker.shared.forceExpand()
                    } else {
                        MenuBarManagerBroker.shared.setSeparatorEnabled(true)
                        MenuBarManagerBroker.shared.toggleOverflowCollapsed()
                    }
                    controller.syncFromBrokers()
                    if MenuBarManagerBroker.shared.currentDividerOrder() == .reversed {
                        controller.statusNote = t("shelf.ice.order_reversed_warning")
                    }
                }
                if orderReversed {
                    hubFooterButton("arrow.left.and.right", t("shelf.ice.force_expand")) {
                        MenuBarManagerBroker.shared.forceExpand()
                        controller.syncFromBrokers()
                    }
                }
                Spacer()
                hubFooterButton("arrow.clockwise", t("shelf.notch.rescan")) {
                    controller.syncFromBrokers()
                    controller.syncHubSnapshot(includeNetwork: true)
                }
            }
        }
    }

    private func hubStyleChip(_ style: MenuBarHubStyle, icon: String, label: String) -> some View {
        let selected = controller.hubState.style == style
        return Button {
            controller.hubAudio.play(style == .pane ? 2 : 7)
            controller.hubState.setStyle(style)
        } label: {
            HStack(spacing: 4) {
                Glyph(icon, 10)
                Text(label)
                    .font(M.Fonts.caption)
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? .white : M.sub)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(selected ? M.primaryFill : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func hubFooterButton(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Glyph(icon, 10.5)
                Text(title)
                    .font(M.Fonts.caption.monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(M.ink)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(M.over, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func notchActionButton(_ icon: String, _ title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Glyph(icon, 11)
                Text(title)
                    .font(M.Fonts.caption.monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(destructive ? M.danger : .white)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background((destructive ? M.danger.opacity(0.18) : Color.white.opacity(0.11)), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

