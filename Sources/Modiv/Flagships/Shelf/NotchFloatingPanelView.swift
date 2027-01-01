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

    private var hudDismissTask: Task<Void, Never>?
    private var screenObserver: NSObjectProtocol?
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
        let panelSize = CGSize(width: 468, height: 248)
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

        OverlayPanelManager.shared.show(
            slot: .notchHub,
            frame: frame,
            appearance: NSAppearance(named: .darkAqua),
            activates: false,
            ignoresMouseEvents: false,
            onEscape: { [weak self] in self?.hide() }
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
        hudDismissTask?.cancel()
        hudNotification = nil
        isOpen = false
        OverlayPanelManager.shared.hide(slot: .notchHub)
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

    var body: some View {
        VStack(spacing: 10) {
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
        .onDrop(of: [.fileURL, .url, .plainText, .image], isTargeted: $isDropTargeted) { providers in
            controller.handleDroppedProviders(providers)
        }
        .preferredColorScheme(.dark)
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
                    .foregroundStyle(Color.white.opacity(0.75))
                    .frame(width: 24, height: 24)
                    .background(Color.white.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(t("common.close"))
        }
    }

    private func notchModeChip(_ mode: NotchOverlayMode, icon: String, label: String) -> some View {
        let selected = controller.activeMode == mode
        return Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                controller.activeMode = mode
                controller.syncFromBrokers()
            }
        } label: {
            HStack(spacing: 5) {
                Glyph(icon, 10.5)
                Text(label)
                    .font(M.Fonts.small.monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? .white : Color.white.opacity(0.65))
            .padding(.horizontal, 10)
            .frame(height: 25)
            .background(selected ? M.primaryFill : Color.white.opacity(0.08), in: Capsule())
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
        let hiddenItems = controller.menuBarAnalysis.items.filter { $0.isHiddenBehindNotch || $0.section != .visible }
        let displayItems = hiddenItems.isEmpty ? Array(controller.menuBarAnalysis.items.prefix(8)) : hiddenItems

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(t("shelf.notch.ice_title"))
                    .font(M.Fonts.label)
                    .foregroundStyle(.white)
                Spacer()
                Text(L10n.tf("shelf.notch.right_safe", lang: lang, Int(controller.menuBarAnalysis.geometry.rightSafeWidth)))
                    .font(M.Fonts.mono(10.5))
                    .foregroundStyle(M.ok)
            }

            if displayItems.isEmpty {
                Text(t("shelf.notch.ice_empty"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(Color.white.opacity(0.62))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(displayItems) { entry in
                            let labelText = entry.ownerName.isEmpty
                                ? t(entry.isSystemHost ? "shelf.ice.owner_system" : "shelf.ice.owner_unknown")
                                : entry.ownerName
                            Button {
                                MenuBarManagerBroker.shared.expandOverflow()
                                controller.syncFromBrokers()
                                controller.statusNote = t("shelf.notch.ice_expanded_note")
                            } label: {
                                HStack(spacing: 6) {
                                    if entry.isOwnerKnown && !entry.isSystemHost && !entry.bundleID.isEmpty {
                                        AppGlyph(bundle: entry.bundleID, size: 16)
                                    } else {
                                        Glyph(entry.isSystemHost ? "slider.horizontal.3" : "menubar.rectangle", 13)
                                            .foregroundStyle(Color.white.opacity(0.75))
                                            .frame(width: 16, height: 16)
                                    }
                                    Text(labelText)
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Color.white.opacity(0.10), in: M.shape(10))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L10n.tf("shelf.notch.ice_item_a11y", lang: lang, labelText))
                            .help(t("shelf.notch.ice_expanded_note"))
                        }
                    }
                }
            }

            HStack {
                let collapsed = controller.menuBarAnalysis.config.isCollapsed
                let orderReversed = controller.menuBarAnalysis.dividerOrder == .reversed
                    || controller.menuBarAnalysis.lastCollapseRefusedOrder == .reversed
                notchActionButton(collapsed ? "chevron.right.circle" : "chevron.left.circle", collapsed ? t("shelf.notch.expand_hidden") : t("shelf.notch.collapse_overflow")) {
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
                    notchActionButton("arrow.left.and.right", t("shelf.ice.force_expand")) {
                        MenuBarManagerBroker.shared.forceExpand()
                        controller.syncFromBrokers()
                    }
                }
                Spacer()
                notchActionButton("arrow.clockwise", t("shelf.notch.rescan")) {
                    controller.syncFromBrokers()
                }
            }
        }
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
