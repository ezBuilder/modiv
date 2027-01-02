import AppKit
import ModivBrokers
import ModivCore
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

    @Published var isOpen: Bool = false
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

    let hubAudio = MenuBarHubAudio.shared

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
                self?.repositionIfOpen()
            }
        }
    }

    func repositionIfOpen() {
        guard isOpen, hudNotification == nil else { return }
        showExpanded(lang: currentLang, mode: activeMode)
    }

    func syncFromBrokers() {
        shelves = NotchShelfBroker.shared.shelvesSnapshot()
        activeShelfID = NotchShelfBroker.shared.activeShelfID()
        items = NotchShelfBroker.shared.itemsSnapshot()
        media = NotchShelfBroker.shared.fetchNowPlaying()
        lanSession = NotchShelfBroker.shared.currentLANSession()
        menuBarAnalysis = MenuBarManagerBroker.shared.analyzeMenuBar()
        syncHubSnapshot(includeNetwork: false)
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
            return CGSize(width: 472, height: 396)
        case .shelf, .media:
            return CGSize(width: 468, height: 248)
        }
    }

    func toggleExpanded(lang: ResolvedLanguage, mode: NotchOverlayMode? = nil) {
        if isOpen && (mode == nil || mode == activeMode) {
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
        syncFromBrokers()
        isOpen = true

        let geo = MenuBarManagerBroker.shared.measureNotchGeometry()
        let panelSize = panelSize(for: mode)
        let availableScreens = NSScreen.screens.map { ShelfEdgeDockLayout.screenBounds(for: $0) }
        let fallbackScreenID = (NSScreen.main ?? NSScreen.screens.first).map { ShelfEdgeDockLayout.screenID(for: $0) }
        let prefs = NotchShelfBroker.shared.currentSettings().edgeDockPreferences
        let placement = ShelfEdgeDockLayout.computeFrame(
            screens: availableScreens.isEmpty
                ? [ShelfScreenBounds(id: "fallback", frame: CGRect(x: 0, y: 0, width: geo.screenWidth, height: geo.screenHeight), hasNotch: geo.hasNotch)]
                : availableScreens,
            panelSize: panelSize,
            preferences: prefs,
            fallbackScreenID: fallbackScreenID
        )
        isEdgeDocked = placement.isEdgeDocked
        if placement.didFallbackScreen && placement.isEdgeDocked {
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
            activates: false,
            ignoresMouseEvents: false,
            onEscape: { [weak self] in
                guard let self else { return }
                if self.activeMode == .iceBar {
                    self.performHubKeyAction(.escape)
                } else {
                    self.hide()
                }
            }
        ) {
            NotchFloatingPanelView(controller: self, lang: lang)
        }
    }

    func showHUD(_ notification: NotchHUDNotification, lang: ResolvedLanguage) {
        currentLang = lang
        hudNotification = notification
        isOpen = true
        hudDismissTask?.cancel()

        let geo = MenuBarManagerBroker.shared.measureNotchGeometry()
        let panelW: CGFloat = max(310, geo.notchWidth + 132)
        let panelH: CGFloat = max(50, geo.menuBarHeight + 18)
        let screen = NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? CGRect(x: 0, y: 0, width: geo.screenWidth, height: geo.screenHeight)
        let originX = screenFrame.midX - panelW / 2.0
        let originY = screenFrame.maxY - panelH - (geo.hasNotch ? 0 : 8)
        let frame = CGRect(x: originX.rounded(), y: originY.rounded(), width: panelW, height: panelH)

        OverlayPanelManager.shared.show(
            slot: .notchHub,
            frame: frame,
            appearance: NSAppearance(named: .darkAqua),
            activates: false,
            ignoresMouseEvents: true,
            onEscape: { [weak self] in self?.hide() }
        ) {
            NotchCompactHUDView(notification: notification, lang: lang)
        }

        hudDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            if self?.hudNotification?.timestamp == notification.timestamp {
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
        hudDismissTask?.cancel()
        hudNotification = nil
        isOpen = false
        OverlayPanelManager.shared.hide(slot: .notchHub)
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

// MARK: - Ultra-Slim Notch HUD View (Volume / Brightness / AirPods / Drop)

struct NotchCompactHUDView: View {
    let notification: NotchHUDNotification
    let lang: ResolvedLanguage

    private var iconSymbol: String {
        switch notification.kind {
        case .volume: return "speaker.wave.2.fill"
        case .brightness: return "sun.max.fill"
        case .airpods: return "airpodspro"
        case .lanShare: return "wifi"
        case .shelfDrop: return "tray.and.arrow.down.fill"
        }
    }

    private var tint: Color {
        switch notification.kind {
        case .volume: return M.accent
        case .brightness: return FlagshipPalette.amber
        case .airpods: return M.ok
        case .lanShare: return FlagshipPalette.cyan
        case .shelfDrop: return FlagshipPalette.indigo
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Glyph(iconSymbol, 14)
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(tint.opacity(0.18), in: Circle())

            VStack(alignment: .leading, spacing: 1) {
                Text(notification.title)
                    .font(M.Fonts.small)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !notification.subtitle.isEmpty {
                    Text(notification.subtitle)
                        .font(M.Fonts.caption)
                        .foregroundStyle(Color.white.opacity(0.65))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if let level = notification.level {
                let pct = Int((max(0, min(1, level)) * 100).rounded())
                HStack(spacing: 6) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.16))
                            Capsule()
                                .fill(tint)
                                .frame(width: max(4, geo.size.width * max(0, min(1, level))))
                        }
                    }
                    .frame(width: 66, height: 5)
                    Text("\(pct)%")
                        .font(M.Fonts.mono(10.5))
                        .foregroundStyle(.white)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(M.tint(0x0B101B).opacity(0.95), in: Capsule())
        .preferredColorScheme(.dark)
    }
}
