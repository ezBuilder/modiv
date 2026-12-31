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
        let lan = NotchShelfBroker.shared.currentLANSession()
        if lan.isRunning {
            return "LAN :\(lan.port)"
        }
        let count = NotchShelfBroker.shared.itemsSnapshot().count
        if count > 0 {
            return "Shelf \(count)"
        }
        let collapsed = MenuBarManagerBroker.shared.currentConfig().isCollapsed
        return collapsed ? "Ice Hidden" : "Notch Ready"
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
        if let itemsJSON = try? vault.getKV(pluginID: pid, key: "shelf_items_json") {
            NotchShelfBroker.shared.importItemsJSON(itemsJSON)
        }
        if let mbJSON = try? vault.getKV(pluginID: pid, key: "menubar_config_json") {
            MenuBarManagerBroker.shared.importConfigJSON(mbJSON)
        }

        NotchShelfBroker.shared.onPersistSettings = { json in
            try? vault.setKV(pluginID: pid, key: "shelf_settings_json", value: json)
        }
        NotchShelfBroker.shared.onPersistItems = { json in
            try? vault.setKV(pluginID: pid, key: "shelf_items_json", value: json)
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
    }

    public func suspend() {
        NotchShelfBroker.shared.stopShakeMonitoring()
        NotchShelfBroker.shared.stopLANShare()
        NotchOverlayController.shared.hide()
        DemandDrivenScheduler.shared.unregister(owner: Self.pluginID)
    }

    public func teardown() {
        NotchShelfBroker.shared.teardown()
        MenuBarManagerBroker.shared.teardown()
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
    @State private var items: [NotchShelfItem] = NotchShelfBroker.shared.itemsSnapshot()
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

    private var isKo: Bool { appState.lang == .ko }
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
                    menuBarIceTab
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
                case .shelfNotch: return isKo ? "드롭 선반 · 노치" : "Drop Shelf & Notch"
                case .lanShare: return isKo ? "LAN 원클릭 공유" : "LAN Quick Share"
                case .menuBarIce: return isKo ? "메뉴바 오버플로" : "Menu Bar Ice"
                }
            }

            Spacer(minLength: 6)

            Action(
                overlay.isOpen ? "rectangle.compress.vertical" : "rectangle.expand.vertical",
                overlay.isOpen
                    ? (isKo ? "노치 허브 닫기" : "Close Notch Hub")
                    : (isKo ? "노치 허브 열기" : "Open Notch Hub"),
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
                title: isKo ? "적재 스택 (참조 전용)" : "Shelf Stack (Ref Only)",
                value: isKo ? "\(items.count)개" : "\(items.count) items",
                subtitle: "\(M.formatBytes(Int64(refBytes))) · " + (isKo ? "SSD 복사 0 B" : "0 B SSD copy")
            )
            FlagshipKPITile(
                icon: "macbook",
                tint: FlagshipPalette.cyan,
                title: geo.hasNotch ? (isKo ? "노치 우측 안전 폭" : "Notch Right Safe") : (isKo ? "상단 가상 노치 필" : "Virtual Top Pill"),
                value: "\(Int(geo.rightSafeWidth)) pt",
                subtitle: isKo ? "메뉴바 아이콘 \(menuBarAnalysis.items.count)개 · 점유 \(Int(menuBarAnalysis.rightOccupancyPercent))%" : "\(menuBarAnalysis.items.count) icons · \(Int(menuBarAnalysis.rightOccupancyPercent))% used",
                progress: min(100, menuBarAnalysis.rightOccupancyPercent)
            )
            FlagshipKPITile(
                icon: lanSession.isRunning ? "wifi" : "music.note",
                tint: lanSession.isRunning ? FlagshipPalette.secondary : FlagshipPalette.indigo,
                title: lanSession.isRunning ? (isKo ? "로컬 LAN 서버" : "Local LAN Server") : (isKo ? "노치 미디어 상태" : "Notch Now Playing"),
                value: lanSession.isRunning ? ":\(lanSession.port)" : (media.hasTrack ? (media.isPlaying ? (isKo ? "재생 중" : "Playing") : (isKo ? "일시정지" : "Paused")) : (isKo ? "대기 중" : "Standby")),
                subtitle: lanSession.isRunning ? "\(lanSession.primaryIP) · DL \(lanSession.downloadCount)" : (media.hasTrack ? media.title : "MediaRemote / AppleScript")
            )
        }
    }

    // MARK: - Tab 1: Drop Shelf & Dynamic Island Notch

    private var shelfAndNotchTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Live File/URL/Text Drop Zone
            FlagshipSectionCard(
                title: isKo ? "라이브 파일 드롭존 (Dropover · Yoink)" : "Live File Drop Zone (Dropover · Yoink)",
                icon: "tray.and.arrow.down.fill",
                tint: FlagshipPalette.primary
            ) {
                HStack(spacing: 6) {
                    Action("plus", isKo ? "파일 선택" : "Add Files", kind: .soft) {
                        openFilePicker()
                    }
                    if !items.isEmpty {
                        Action("trash", isKo ? "비우기" : "Clear", kind: .destructive) {
                            NotchShelfBroker.shared.clearItems()
                            refreshAll()
                        }
                    }
                }
            } content: {
                VStack(spacing: 12) {
                    VStack(spacing: 8) {
                        Glyph("arrow.down.to.line.circle.fill", 26)
                            .foregroundStyle(isDropTargeted ? M.ok : M.accent)
                        Text(isKo ? "파일·폴더·웹 링크·텍스트를 이곳으로 드래그하세요" : "Drag files, folders, URLs, or text snippets here")
                            .font(M.Fonts.title)
                            .foregroundStyle(M.ink)
                        Text(isKo ? "원본 경로만 참조해 SSD 중복 쓰기가 0이며, 어느 앱으로든 다시 드래그해 꺼낼 수 있습니다." : "Stores zero-copy references only; drag any item back out into Slack, Mail, or Finder.")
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
                            hint: isKo ? "URL 또는 텍스트 조각 빠른 적재..." : "Quick add URL or text snippet...",
                            value: $quickTextInput,
                            icon: "link.badge.plus"
                        )
                        Action("plus.circle.fill", isKo ? "적재" : "Add", kind: .primary) {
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
                                appState.showToast("\(L10n.t("shelf.safety.prune_missing", lang: appState.lang)) (\(removed))")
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
                            Action("doc.zipper", isKo ? "ZIP 압축 (ditto)" : "Archive ZIP (ditto)", kind: .selected) {
                                runCancellableZIPAction()
                            }
                            Action("airplayaudio", "AirDrop", kind: .soft) {
                                _ = NotchShelfBroker.shared.shareViaAirDrop()
                                appState.showToast(isKo ? "AirDrop 공유 시트를 열었습니다." : "Opened AirDrop share sheet.")
                            }
                            Action("eye.fill", isKo ? "Quick Look" : "Quick Look", kind: .soft) {
                                _ = NotchShelfBroker.shared.openQuickLook()
                            }
                            Action("wifi", isKo ? "LAN 공유 시작" : "Start LAN Share", kind: .soft) {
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
                title: isKo ? "노치 Dynamic Island · 흔들기 감지 · 초슬림 HUD" : "Notch Dynamic Island · Shake Trigger · Slim HUD",
                icon: "sparkles.rectangle.stack",
                tint: FlagshipPalette.indigo
            ) {
                Action("play.rectangle", isKo ? "HUD 미리보기" : "Preview HUD", kind: .soft) {
                    NotchShelfBroker.shared.emitHUD(NotchHUDNotification(
                        kind: .airpods,
                        title: isKo ? "AirPods Pro 연결됨" : "AirPods Pro Connected",
                        subtitle: isKo ? "출력 전용 잠금 · 배터리 92%" : "Output Lock Active · 92%",
                        level: 0.92
                    ))
                }
            } content: {
                VStack(spacing: 10) {
                    FlagshipToggleRow(
                        icon: "hand.wave.fill",
                        tint: FlagshipPalette.primary,
                        title: isKo ? "드래그 흔들기로 선반 열기" : "Shake to Open Shelf",
                        subtitle: isKo ? "파일을 끌다 흔들면 노치 선반 표시" : "Shake cursor while dragging files",
                        isOn: Binding(
                            get: { settings.shakeToOpen },
                            set: { v in updateShelfSettings { $0.shakeToOpen = v } }
                        )
                    )

                    if settings.shakeToOpen {
                        FlagshipSliderRow(
                            icon: "dial.medium",
                            tint: FlagshipPalette.primary,
                            title: isKo ? "흔들기 감지 민감도" : "Shake Sensitivity",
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
                        title: isKo ? "노치 호버 자동 펼침" : "Notch Hover Expansion",
                        subtitle: isKo ? "파일 선반 · 미디어 · 메뉴바 통합" : "Shelf, media, and Ice Bar",
                        isOn: Binding(
                            get: { settings.notchHoverEnabled },
                            set: { v in updateShelfSettings { $0.notchHoverEnabled = v } }
                        )
                    )

                    FlagshipToggleRow(
                        icon: "checkmark.circle",
                        tint: FlagshipPalette.secondary,
                        title: isKo ? "드롭 후 선반에서 자동 비우기" : "Auto-Remove After Drop",
                        subtitle: isKo ? "다른 앱에 놓으면 선반 항목 자동 정리" : "Clears item once dropped elsewhere",
                        isOn: Binding(
                            get: { settings.autoClearAfterDrop },
                            set: { v in updateShelfSettings { $0.autoClearAfterDrop = v } }
                        )
                    )

                    // Slim HUD triggers + Media mini bar
                    HStack(spacing: 8) {
                        Action("speaker.wave.2", isKo ? "볼륨 HUD" : "Volume HUD", kind: .soft) {
                            NotchShelfBroker.shared.emitHUD(NotchHUDNotification(
                                kind: .volume,
                                title: isKo ? "시스템 음량" : "Volume",
                                subtitle: "MacBook Pro Speakers",
                                level: 0.72
                            ))
                        }
                        Action("sun.max", isKo ? "밝기 HUD" : "Brightness HUD", kind: .soft) {
                            NotchShelfBroker.shared.emitHUD(NotchHUDNotification(
                                kind: .brightness,
                                title: isKo ? "화면 밝기" : "Brightness",
                                subtitle: "Built-in Liquid Retina XDR",
                                level: 0.84
                            ))
                        }
                        Spacer()
                        Action("backward.fill", "", kind: .soft) {
                            _ = NotchShelfBroker.shared.sendMediaCommand(.previousTrack)
                            refreshAll()
                        }
                        Action(media.isPlaying ? "pause.fill" : "play.fill", media.hasTrack ? String(media.title.prefix(14)) : (isKo ? "재생/정지" : "Play/Pause"), kind: .selected) {
                            _ = NotchShelfBroker.shared.sendMediaCommand(.togglePlayPause)
                            refreshAll()
                        }
                        Action("forward.fill", "", kind: .soft) {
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
                Tool("eye", "Quick Look", side: 26) {
                    _ = NotchShelfBroker.shared.openQuickLook(itemIDs: [item.id])
                }
                Tool("folder", isKo ? "Finder에서 보기" : "Reveal in Finder", side: 26) {
                    _ = NotchShelfBroker.shared.revealInFinder(id: item.id)
                }
            }
            Tool("xmark", isKo ? "제거" : "Remove", side: 26) {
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
                title: isKo ? "로컬 LAN 일회용 HTTP 파일 공유 (클라우드 전송 0)" : "Local LAN One-Time File Share (Zero Cloud)",
                icon: "wifi",
                tint: FlagshipPalette.secondary
            ) {
                StatusPill(
                    label: lanSession.isRunning ? (isKo ? "공유 활성" : "Live") : (isKo ? "중지됨" : "Stopped"),
                    tone: lanSession.isRunning ? .ok : .neutral
                )
            } content: {
                VStack(alignment: .leading, spacing: 12) {
                    Text(isKo ? "같은 Wi-Fi 네트워크의 iPhone·iPad·Windows PC 브라우저에서 링크 1개로 선반의 파일을 직접 내려받습니다. 무작위 8자리 토큰으로 보호되며 중지 시 즉시 포트를 닫습니다." : "Share shelf files directly over local Wi-Fi to any phone or PC browser with a random 8-character token. Closes immediately when stopped.")
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)

                    HStack(spacing: 8) {
                        Primary(
                            title: lanSession.isRunning
                                ? (isKo ? "LAN 공유 중지" : "Stop LAN Server")
                                : (isKo ? "LAN 공유 서버 시작" : "Start LAN Server"),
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
                            Action("doc.on.doc", isKo ? "주소 복사" : "Copy URL", kind: .selected) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(lanSession.shareURL, forType: .string)
                                appState.showToast(isKo ? "LAN 공유 주소가 복사되었습니다." : "LAN share URL copied.")
                            }
                        }
                    }

                    if lanSession.isRunning {
                        FlagshipMetricRow(
                            label: isKo ? "접속 주소" : "Share URL",
                            value: lanSession.shareURL,
                            icon: "link",
                            tint: FlagshipPalette.secondary,
                            onCopy: {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(lanSession.shareURL, forType: .string)
                                appState.showToast(isKo ? "복사됨" : "Copied")
                            }
                        )
                        FlagshipMetricRow(
                            label: isKo ? "공유 파일 · 다운로드 횟수" : "Shared Files · Downloads",
                            value: "\(lanSession.sharedFileNames.count) files · \(lanSession.downloadCount) downloads",
                            icon: "arrow.down.circle",
                            tint: FlagshipPalette.primary
                        )
                    }

                    if !lanSession.interfaces.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(isKo ? "감지된 로컬 네트워크 인터페이스 (getifaddrs)" : "Detected Local Interfaces (getifaddrs)")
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

    // MARK: - Tab 3: Menu Bar Overflow & Ice Section Editor

    private var menuBarIceTab: some View {
        let geo = menuBarAnalysis.geometry
        let cfg = menuBarAnalysis.config

        return VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: isKo ? "노치 물리 폭 실측 & 우측 상태바 가용 공간" : "Notch Width Geometry & Right Safe Area",
                icon: "menubar.rectangle",
                tint: FlagshipPalette.cyan
            ) {
                Tool("arrow.clockwise", isKo ? "다시 분석" : "Rescan", side: 28) {
                    refreshAll()
                }
            } content: {
                VStack(alignment: .leading, spacing: 12) {
                    // Functional Notch Geometry Visualization Bar
                    Canvas { ctx, size in
                        let totalW = max(1, geo.screenWidth)
                        let leftRatio = geo.leftSafeWidth / totalW
                        let notchRatio = geo.notchWidth / totalW
                        let rightRatio = geo.rightSafeWidth / totalW

                        let leftW = size.width * leftRatio
                        let notchW = size.width * notchRatio
                        let rightW = size.width * rightRatio

                        ctx.fill(Path(roundedRect: CGRect(x: 0, y: 4, width: max(8, leftW - 3), height: size.height - 8), cornerRadius: 6), with: .color(M.over))
                        ctx.fill(Path(roundedRect: CGRect(x: leftW, y: 0, width: max(20, notchW), height: size.height), cornerRadius: 8), with: .color(M.ink.opacity(0.85)))
                        ctx.fill(Path(roundedRect: CGRect(x: leftW + notchW + 3, y: 4, width: max(8, rightW - 3), height: size.height - 8), cornerRadius: 6), with: .color(FlagshipPalette.cyan.opacity(0.24)))

                        // Occupied portion from right edge
                        let occFrac = min(1.0, menuBarAnalysis.rightOccupancyPercent / 100.0)
                        let occW = max(6, (rightW - 3) * occFrac)
                        let occColor = menuBarAnalysis.rightOccupancyPercent > 90 ? M.warn : FlagshipPalette.primary
                        ctx.fill(Path(roundedRect: CGRect(x: size.width - occW, y: 4, width: occW, height: size.height - 8), cornerRadius: 6), with: .color(occColor))
                    }
                    .frame(height: 26)

                    HStack(spacing: 12) {
                        FlagshipMetricRow(label: isKo ? "디스플레이" : "Display", value: geo.displayName, monospaced: false)
                        FlagshipMetricRow(label: isKo ? "노치 폭" : "Notch Width", value: "\(Int(geo.notchWidth)) pt")
                    }

                    FlagshipToggleRow(
                        icon: "line.3.horizontal.decrease.circle",
                        tint: FlagshipPalette.primary,
                        title: isKo ? "메뉴바 아이콘 접기 구분선" : "Collapsible Menu Bar Divider",
                        subtitle: isKo ? "구분선 왼쪽 아이콘 원클릭 숨김" : "Hide icons left of divider",
                        isOn: Binding(
                            get: { cfg.separatorEnabled },
                            set: { enabled in
                                MenuBarManagerBroker.shared.setSeparatorEnabled(enabled)
                                refreshAll()
                            }
                        )
                    )

                    if cfg.separatorEnabled {
                        HStack(spacing: 8) {
                            Action(
                                cfg.isCollapsed ? "chevron.right.circle.fill" : "chevron.left.circle.fill",
                                cfg.isCollapsed
                                    ? (isKo ? "숨긴 아이콘 펼치기" : "Expand Hidden Icons")
                                    : (isKo ? "오버플로 아이콘 접기" : "Collapse Overflow Icons"),
                                kind: .primary
                            ) {
                                MenuBarManagerBroker.shared.toggleOverflowCollapsed()
                                refreshAll()
                            }

                            Action("rectangle.topthird.inset.filled", isKo ? "세컨더리 Ice Bar 열기" : "Open Secondary Ice Bar", kind: .selected) {
                                overlay.showExpanded(lang: appState.lang, mode: .iceBar)
                            }
                        }
                    }
                }
            }

            // Layer 25 Menu Bar Items Section Editor
            FlagshipSectionCard(
                title: isKo ? "레이어 25 메뉴바 아이콘 섹션 에디터" : "Layer-25 Menu Bar Section Editor",
                icon: "square.stack.3d.down.right",
                tint: FlagshipPalette.primary
            ) {
                StatusPill(
                    label: isKo ? "오버플로 \(menuBarAnalysis.overflowCount)건" : "\(menuBarAnalysis.overflowCount) overflow",
                    tone: menuBarAnalysis.overflowCount > 0 ? .warn : .ok
                )
            } content: {
                if menuBarAnalysis.items.isEmpty {
                    FlagshipEmptyState(
                        icon: "menubar.rectangle",
                        title: isKo ? "감지된 메뉴바 항목이 없습니다" : "No Menu Bar Items Found",
                        subtitle: isKo ? "다시 스캔 버튼을 눌러 현재 활성 메뉴바 아이콘을 분석하세요." : "Click Rescan to analyze active Layer-25 menu bar items."
                    )
                } else {
                    VStack(spacing: 6) {
                        ForEach(menuBarAnalysis.items) { entry in
                            HStack(spacing: 10) {
                                AppGlyph(bundle: entry.bundleID, size: 20)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Text(entry.ownerName)
                                            .font(M.Fonts.body)
                                            .fontWeight(.medium)
                                            .foregroundStyle(M.ink)
                                            .lineLimit(1)
                                        if entry.isHiddenBehindNotch {
                                            StatusPill(label: isKo ? "노치 뒤 가려짐" : "Behind Notch", tone: .warn)
                                        }
                                    }
                                    Text(verbatim: "x:\(Int(entry.x)) · \(Int(entry.width))pt")
                                        .font(M.Fonts.mono(10))
                                        .foregroundStyle(M.sub)
                                }
                                Spacer(minLength: 6)
                                ModivSegmentedControl(
                                    items: MenuBarItemSection.allCases,
                                    selection: Binding(
                                        get: { entry.section },
                                        set: { next in
                                            MenuBarManagerBroker.shared.setSection(next, for: entry.bundleID)
                                            refreshAll()
                                        }
                                    )
                                ) { sec in
                                    switch sec {
                                    case .visible: return isKo ? "표시" : "Show"
                                    case .hidden: return isKo ? "숨김" : "Hide"
                                    case .alwaysHidden: return isKo ? "항상" : "Always"
                                    }
                                }
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(M.over, in: M.shape(11))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Actions

    private func refreshAll() {
        items = NotchShelfBroker.shared.itemsSnapshot()
        settings = NotchShelfBroker.shared.currentSettings()
        media = NotchShelfBroker.shared.fetchNowPlaying()
        lanSession = NotchShelfBroker.shared.currentLANSession()
        menuBarAnalysis = MenuBarManagerBroker.shared.analyzeMenuBar()
        overlay.syncFromBrokers()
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
        let label = "\(L10n.t("shelf.actions.resize", lang: appState.lang)) (\(maxDimension)px)"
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
        let label = "\(L10n.t("shelf.actions.convert", lang: appState.lang)) (\(format.displayLabel))"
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
            let msg = "\(label): \(createdURLs.count) file(s)"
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
    @State private var menuBarCollapsed: Bool = MenuBarManagerBroker.shared.currentConfig().isCollapsed
    @State private var media: NotchMediaSnapshot = NotchShelfBroker.shared.fetchNowPlaying()
    @State private var isDropTargeted: Bool = false

    private var isKo: Bool { appState.lang == .ko }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Action("rectangle.expand.vertical", isKo ? "노치 허브" : "Notch Hub", kind: .primary, expand: true) {
                    NotchOverlayController.shared.toggleExpanded(lang: appState.lang, mode: .shelf)
                }
                Action(
                    menuBarCollapsed ? "chevron.right.circle" : "chevron.left.circle",
                    menuBarCollapsed ? (isKo ? "바 펼침" : "Expand Bar") : (isKo ? "바 숨김" : "Hide Bar"),
                    kind: menuBarCollapsed ? .selected : .soft
                ) {
                    MenuBarManagerBroker.shared.setSeparatorEnabled(true)
                    MenuBarManagerBroker.shared.toggleOverflowCollapsed()
                    menuBarCollapsed = MenuBarManagerBroker.shared.currentConfig().isCollapsed
                }
            }

            // Compact Drop Zone
            VStack(spacing: 5) {
                Glyph("tray.and.arrow.down.fill", 18)
                    .foregroundStyle(isDropTargeted ? M.ok : M.accent)
                Text(isKo ? "여기로 파일 드롭 (\(items.count)개 적재)" : "Drop files here (\(items.count) stacked)")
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
                    Action("trash", isKo ? "비움" : "Clear", kind: .destructive) {
                        NotchShelfBroker.shared.clearItems()
                        items = []
                    }
                }
            }

            Spacer(minLength: 2)

            // Mini Media Bar
            HStack(spacing: 8) {
                Glyph("music.note", 13).foregroundStyle(FlagshipPalette.indigo)
                Text(media.hasTrack ? media.title : (isKo ? "미디어 대기 중" : "Media Ready"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                Spacer()
                Tool("backward.fill", "Prev", side: 24) {
                    _ = NotchShelfBroker.shared.sendMediaCommand(.previousTrack)
                    media = NotchShelfBroker.shared.fetchNowPlaying()
                }
                Tool(media.isPlaying ? "pause.fill" : "play.fill", "Play", selected: media.isPlaying, side: 24) {
                    _ = NotchShelfBroker.shared.sendMediaCommand(.togglePlayPause)
                    media = NotchShelfBroker.shared.fetchNowPlaying()
                }
                Tool("forward.fill", "Next", side: 24) {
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
            media = NotchShelfBroker.shared.fetchNowPlaying()
            menuBarCollapsed = MenuBarManagerBroker.shared.currentConfig().isCollapsed
        }
    }
}
