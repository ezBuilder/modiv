import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

@MainActor private enum HomeLiveCache {
    static var snapshot = HomeLiveSnapshot()
}

/// 자율 배치(드래그 앤 드롭) · AppKit 네이티브 코너 드래그/원클릭 리사이즈 · 2D 빈칸 자동 조절(Auto-Fit) 벤토 대시보드.
/// 일반 모드에서는 상단 카드가 좌측 사이드바 상단(y = 52)과 0px 정확히 일치한다.
struct HomeView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    var availableWidth: CGFloat = 1000
    var onOpenPalette: () -> Void = {}

    @StateObject private var store: HomeBentoStore
    @State private var live: HomeLiveSnapshot = HomeLiveCache.snapshot
    @State private var dropTargetID: String?
    @State private var resizingID: String?
    @State private var resizePreviewSize: BentoWidgetSize?
    @State private var hoveredGripID: String?
    private let skipLiveTask: Bool

    init(
        host: PluginHost,
        appState: ModivAppState,
        availableWidth: CGFloat = 1000,
        initialStore: HomeBentoStore? = nil,
        initialLive: HomeLiveSnapshot? = nil,
        onOpenPalette: @escaping () -> Void = {}
    ) {
        self.host = host
        self.appState = appState
        self.availableWidth = availableWidth
        self._store = StateObject(wrappedValue: initialStore ?? HomeBentoStore())
        if let initialLive {
            self._live = State(initialValue: initialLive)
            self.skipLiveTask = true
        } else {
            self._live = State(initialValue: HomeLiveCache.snapshot)
            self.skipLiveTask = false
        }
        self.onOpenPalette = onOpenPalette
    }

    var body: some View {
        let hPad: CGFloat = availableWidth < 660 ? 14 : 22
        let contentWidth = min(1120, max(300, availableWidth - hPad * 2))
        let columns = BentoPlacementEngine.columnCount(forWidth: contentWidth)
        let spans = store.effectiveSpans(forWidth: contentWidth)
        let cellW = (contentWidth - CGFloat(max(0, columns - 1)) * 12) / CGFloat(columns)

        VStack(alignment: .leading, spacing: 0) {
            // 편집 모드일 때 상단 고정(Sticky) 툴바: 스크롤해도 '편집 완료' 버튼이 항상 최상단에 유지됨
            if store.isEditing {
                editToolbar
                    .padding(.horizontal, hPad)
                    .padding(.top, 0)
                    .padding(.bottom, 10)
                    .frame(maxWidth: 1120, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            ScrollView(.vertical, showsIndicators: false) {
                BentoGridLayout(
                    spacing: BentoGridLayout.defaultSpacing,
                    rowUnitHeight: BentoGridLayout.defaultRowUnitHeight,
                    compactStripHeight: BentoGridLayout.defaultCompactStripHeight,
                    autoFit: store.autoFit
                ) {
                    ForEach(store.items) { item in
                        let effective = spans[item.id] ?? (min(columns, item.size.colSpan), item.size.rowSpan)
                        let tileHeight = BentoGridLayout.exactTileHeight(for: item, spanRows: effective.rows)
                        bentoTileContainer(
                            item: item,
                            spanCols: effective.cols,
                            spanRows: effective.rows,
                            tileHeight: tileHeight,
                            columns: columns,
                            cellWidth: cellW
                        )
                        .bentoItem(item)
                    }
                }
                .animation(.spring(response: 0.28, dampingFraction: 0.84), value: store.items)
                .animation(.spring(response: 0.28, dampingFraction: 0.84), value: store.autoFit)
                .padding(.horizontal, hPad)
                .padding(.top, 0)
                .padding(.bottom, 22)
                .frame(maxWidth: 1120, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .onExitCommand {
            if store.isEditing {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    store.isEditing = false
                    resizingID = nil
                    resizePreviewSize = nil
                }
            }
        }
        .onAppear {
            store.bind(vault: host.vault)
        }
        .task {
            guard !skipLiveTask else { return }
            await sampleLiveAsync(includeSecondary: true)
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { break }
                tick += 1
                await sampleLiveAsync(includeSecondary: tick % 3 == 0)
            }
        }
    }

    // MARK: - Interactive Draggable & Resizable Tile Wrapper (Strict Layer Isolation)

    @ViewBuilder
    private func bentoTileContainer(
        item: DashboardWidgetItem,
        spanCols: Int,
        spanRows: Int,
        tileHeight: CGFloat,
        columns: Int,
        cellWidth: CGFloat
    ) -> some View {
        let isDropTarget = dropTargetID == item.id
        let isResizing = resizingID == item.id
        let isGripHovered = hoveredGripID == item.id
        let isEditableCard = store.isEditing && item.kind != .studioDock

        ZStack(alignment: .topLeading) {
            // LAYER 1: 카드 본문
            // - 모든 카드는 exact tileHeight로 0.0px 정밀 고정되어 인접 카드와 1px 어긋남 없이 정렬됨
            if isEditableCard {
                widgetBody(item: item, spanCols: spanCols, spanRows: spanRows, tileHeight: tileHeight)
                    .allowsHitTesting(false)
                    .scaleEffect(spanRows >= 2 ? 0.92 : 0.86, anchor: .bottom)
                    .frame(maxWidth: .infinity, minHeight: tileHeight, maxHeight: tileHeight)
                    .background(M.card, in: M.shape(18))
                    .clipShape(M.shape(18))
                    .overlay(
                        M.shape(18)
                            .fill(isDropTarget ? M.accent.opacity(0.14) : Color.clear)
                            .allowsHitTesting(false)
                    )
                    .overlay(
                        M.shape(18)
                            .stroke(
                                isDropTarget ? M.accent : M.accent.opacity(0.45),
                                style: StrokeStyle(
                                    lineWidth: isDropTarget ? 2.2 : 1.35,
                                    dash: isDropTarget ? [] : [5, 4]
                                )
                            )
                            .allowsHitTesting(false)
                    )
                    .shadow(color: Color.black.opacity(0.12), radius: 10, y: 4)
                    .contentShape(M.shape(18))
                    .draggable(item.id) {
                        dragPreviewPill(for: item)
                    }
            } else {
                widgetBody(item: item, spanCols: spanCols, spanRows: spanRows, tileHeight: tileHeight)
                    .allowsHitTesting(true)
                    .trackBentoTileFrame(item.id, in: store)
            }

            // LAYER 2: 편집 모드 전용 상단 컨트롤 바 (.draggable 외부 형제 -> 원클릭 즉시 반응, 카드 본문 텍스트와 겹침 없음)
            if isEditableCard {
                editCardHeaderBar(item: item, spanCols: spanCols, isResizing: isResizing)
            }

            // LAYER 3: 우하단 네이티브 AppKit 드래그 리사이즈 그립 (.draggable·ScrollView 외부 -> 100% 이벤트 선점)
            if isEditableCard && item.kind.allowedSizes.count > 1 {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        ZStack(alignment: .bottomTrailing) {
                            Glyph("arrow.up.left.and.arrow.down.right", 10.5)
                                .foregroundStyle((isResizing || isGripHovered) ? .white : M.accent)
                                .frame(width: 24, height: 24)
                                .background(
                                    (isResizing || isGripHovered) ? M.primaryFill : M.card.opacity(0.96),
                                    in: M.shape(8)
                                )
                                .shadow(color: Color.black.opacity(0.16), radius: 4, y: 1)
                                .padding(6)
                                .allowsHitTesting(false)

                            BentoResizeGripOverlay(
                                itemID: item.id,
                                onDragChanged: { dx, dy in
                                    resizingID = item.id
                                    let target = BentoPlacementEngine.snappedSize(
                                        from: item.size,
                                        dx: dx,
                                        dy: dy,
                                        cellWidth: cellWidth,
                                        cellHeight: BentoGridLayout.defaultRowUnitHeight,
                                        columns: columns,
                                        allowed: item.kind.allowedSizes
                                    )
                                    if resizePreviewSize != target {
                                        resizePreviewSize = target
                                    }
                                },
                                onDragEnded: { dx, dy in
                                    let target = BentoPlacementEngine.snappedSize(
                                        from: item.size,
                                        dx: dx,
                                        dy: dy,
                                        cellWidth: cellWidth,
                                        cellHeight: BentoGridLayout.defaultRowUnitHeight,
                                        columns: columns,
                                        allowed: item.kind.allowedSizes
                                    )
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                        store.setSize(id: item.id, size: target)
                                    }
                                    resizingID = nil
                                    resizePreviewSize = nil
                                },
                                onTapCycle: {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                        store.cycleSize(id: item.id)
                                    }
                                },
                                onHoverChanged: { over in
                                    hoveredGripID = over ? item.id : (hoveredGripID == item.id ? nil : hoveredGripID)
                                }
                            )
                            .frame(width: 38, height: 38)
                        }
                        .frame(width: 38, height: 38)
                        .help(appState.t("shell.home.resize_grip_help"))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: tileHeight, maxHeight: tileHeight, alignment: .topLeading)
        // LAYER 4: 드래그 리사이즈 중 실시간 목표 크기 고스트 미리보기 (.overlay로 레이아웃 점프 완전 방지)
        .overlay(alignment: .topLeading) {
            if isResizing, let preview = resizePreviewSize {
                let pCols = min(columns, preview.colSpan)
                let pRows = preview.rowSpan
                let targetW = CGFloat(pCols) * cellWidth + CGFloat(max(0, pCols - 1)) * BentoGridLayout.defaultSpacing
                let targetH = CGFloat(pRows) * BentoGridLayout.defaultRowUnitHeight + CGFloat(max(0, pRows - 1)) * BentoGridLayout.defaultSpacing

                ZStack {
                    M.shape(18)
                        .fill(M.accent.opacity(0.22))
                        .shadow(color: M.accent.opacity(0.24), radius: 14, y: 4)

                    HStack(spacing: 6) {
                        Glyph("arrow.up.left.and.arrow.down.right", 11)
                        Text(preview.shortTag)
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(M.primaryFill, in: Capsule())
                    .shadow(color: Color.black.opacity(0.20), radius: 6, y: 2)
                }
                .frame(width: targetW, height: targetH)
                .animation(.spring(response: 0.20, dampingFraction: 0.85), value: preview)
                .allowsHitTesting(false)
            }
        }
        .zIndex(isResizing ? 500 : (isDropTarget ? 50 : 1))
        .scaleEffect(isDropTarget ? 0.985 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isDropTarget)
        .dropDestination(for: String.self) { dropped, _ in
            dropTargetID = nil
            guard store.isEditing,
                  item.kind != .studioDock,
                  let sourceID = dropped.first,
                  sourceID != item.id else { return false }
            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                store.move(fromID: sourceID, toID: item.id)
            }
            return true
        } isTargeted: { targeted in
            guard store.isEditing && item.kind != .studioDock else {
                dropTargetID = nil
                return
            }
            dropTargetID = targeted ? item.id : (dropTargetID == item.id ? nil : dropTargetID)
        }
        .contextMenu {
            if item.kind != .studioDock {
                Menu(appState.t("shell.home.resize")) {
                    ForEach(item.kind.allowedSizes, id: \.self) { sz in
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                store.setSize(id: item.id, size: sz)
                            }
                        } label: {
                            if item.size == sz {
                                Label(sz.shortTag, systemImage: "checkmark")
                            } else {
                                Text(sz.shortTag)
                            }
                        }
                    }
                }
                Button(appState.t("shell.home.move_earlier")) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        store.moveByOffset(id: item.id, delta: -1)
                    }
                }
                Button(appState.t("shell.home.move_later")) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        store.moveByOffset(id: item.id, delta: 1)
                    }
                }
                Divider()
            }
            Button(store.isEditing ? appState.t("home.edit_done") : appState.t("shell.home.customize_dashboard")) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                    store.isEditing.toggle()
                }
            }
            if item.kind != .studioDock && store.items.count > 1 {
                Button(appState.t("shell.home.hide_widget"), role: .destructive) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        store.removeWidget(id: item.id)
                    }
                }
            }
        }
    }

    private func widgetBody(item: DashboardWidgetItem, spanCols: Int, spanRows: Int, tileHeight: CGFloat) -> some View {
        HomeBentoWidgetContent(
            item: item,
            spanCols: spanCols,
            spanRows: spanRows,
            tileHeight: tileHeight,
            live: live,
            host: host,
            appState: appState,
            store: store,
            onOpenStudio: { openStudio($0) },
            onToggleKeepAwake: { toggleKeepAwake() },
            onToggleHideDesktop: { toggleHideDesktop() },
            onAudioChange: { vol, muted in applyAudioChange(volume: vol, muted: muted) },
            onSnapWindow: { snapPreset($0) },
            onOpenPalette: onOpenPalette
        )
    }

    /// 편집 모드 전용 카드 상단 컨트롤 스트립 (카드 내용과 겹치지 않는 프로스트 바, .draggable 외부)
    private func editCardHeaderBar(item: DashboardWidgetItem, spanCols: Int, isResizing: Bool) -> some View {
        let activeSize = isResizing ? (resizePreviewSize ?? item.size) : item.size

        return HStack(spacing: 5) {
            // 좌측: 드래그 이동 안내 핸들 (hitTesting 비활성으로 드래그 이벤트가 하위 .draggable로 자연 통과)
            HStack(spacing: 5) {
                Glyph("line.3.horizontal", 10)
                    .foregroundStyle(M.accent)
                Text(item.kind.title(lang: appState.lang))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(height: 23)
            .background(M.over, in: Capsule())
            .allowsHitTesting(false)

            Spacer(minLength: 4)

            // 우측: 원클릭 크기 직접 선택 칩(넓은 카드) 또는 순환 칩(1열 카드) — AppKit 직접 클릭 처리
            if spanCols >= 2 && item.kind.allowedSizes.count <= 4 {
                HStack(spacing: 2) {
                    ForEach(item.kind.allowedSizes, id: \.self) { sz in
                        let selected = activeSize == sz
                        BentoDirectButton(id: "bento.size.\(item.id).\(sz.rawValue)") {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                                store.setSize(id: item.id, size: sz)
                            }
                        } label: { hovered, _ in
                            Text(sz.shortTag)
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(selected ? .white : (hovered ? M.ink : M.sub))
                                .padding(.horizontal, 6.5)
                                .frame(height: 20)
                                .background(selected ? M.primaryFill : (hovered ? M.over : Color.clear), in: Capsule())
                        }
                    }
                }
                .padding(2)
                .background(M.over, in: Capsule())
            } else {
                BentoDirectButton(id: "bento.sizeCycle.\(item.id)") {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                        store.cycleSize(id: item.id)
                    }
                } label: { hovered, _ in
                    Text(activeSize.shortTag)
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(M.primaryFill, in: Capsule())
                        .brightness(hovered ? 0.06 : 0)
                        .shadow(color: Color.black.opacity(0.10), radius: 3, y: 1)
                }
                .help(appState.t("shell.home.cycle_size_help"))
            }

            if store.items.count > 1 {
                BentoDirectButton(id: "bento.remove.\(item.id)") {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                        store.removeWidget(id: item.id)
                    }
                } label: { hovered, _ in
                    Glyph("xmark", 9)
                        .foregroundStyle(hovered ? .white : M.danger)
                        .frame(width: 22, height: 22)
                        .background(hovered ? M.danger : M.over, in: Circle())
                }
                .help(appState.t("shell.home.remove_widget_help"))
            }
        }
        .padding(.horizontal, 9)
        .padding(.top, 8)
    }

    private func dragPreviewPill(for item: DashboardWidgetItem) -> some View {
        HStack(spacing: 7) {
            Glyph(item.kind.iconSymbol, 12).foregroundStyle(.white)
            Text(item.kind.title(lang: appState.lang))
                .font(M.Fonts.label)
                .fontWeight(.semibold)
                .foregroundStyle(.white)
            Text(item.size.shortTag)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(M.primaryFill, in: Capsule())
    }

    // MARK: - Sticky Top Edit Toolbar (Always Visible While Customizing)

    private var editToolbar: some View {
        HStack(spacing: 8) {
            Glyph("slider.horizontal.3", 13).foregroundStyle(M.accent)
            Text(appState.t("home.edit_hint"))
                .font(M.Fonts.label)
                .foregroundStyle(M.ink)
                .lineLimit(1)

            Spacer(minLength: 4)

            Menu {
                ForEach(DashboardWidgetKind.allCases) { kind in
                    if kind != .studioDock {
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                store.toggleWidget(kind)
                            }
                        } label: {
                            if store.contains(kind) {
                                Label(kind.title(lang: appState.lang), systemImage: "checkmark")
                            } else {
                                Label(kind.title(lang: appState.lang), systemImage: kind.iconSymbol)
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Glyph("plus", 11.5)
                    Text(appState.t("home.widgets"))
                        .font(M.Fonts.label)
                        .fontWeight(.semibold)
                }
                .foregroundStyle(M.accent)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(M.accent.opacity(0.13), in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Menu {
                ForEach(BentoLayoutPreset.allCases) { preset in
                    Button(preset.title(lang: appState.lang)) {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                            store.applyPreset(preset)
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Glyph("rectangle.3.group", 11.5)
                    Text(appState.t("home.presets"))
                        .font(M.Fonts.label)
                        .fontWeight(.medium)
                }
                .foregroundStyle(M.ink)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(M.over, in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                    store.setAutoFit(!store.autoFit)
                }
            } label: {
                HStack(spacing: 4) {
                    Glyph("rectangle.arrowtriangle.2.outward", 11)
                    Text(appState.t("home.autofit"))
                        .font(M.Fonts.label)
                        .fontWeight(.medium)
                }
                .foregroundStyle(store.autoFit ? .white : M.sub)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(store.autoFit ? M.primaryFill : M.over, in: Capsule())
            }
            .buttonStyle(.plain)

            Tool("arrow.counterclockwise", appState.t("home.reset_layout"), side: 28) {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                    store.resetDefault()
                }
            }

            BentoDirectButton(id: "bento.toolbar.done") {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    store.isEditing = false
                    resizingID = nil
                    resizePreviewSize = nil
                }
            } label: { hovered, pressed in
                HStack(spacing: 6) {
                    Glyph("checkmark", 12.5)
                    Text(appState.t("home.edit_done"))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .font(M.Fonts.label)
                        .fontWeight(.semibold)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(M.shape(10).fill(M.primaryFill))
                .brightness(pressed ? -0.07 : hovered ? 0.05 : 0)
            }
            .trackBentoButtonFrame("bento.toolbar.done", in: store)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .elevatedCard(14)
    }

    // MARK: - Actions & Background Sampling

    private func openStudio(_ pluginID: String) {
        if host.installedPlugins[pluginID] == nil {
            _ = try? host.installFromMarketplace(pluginID: pluginID)
        }
        appState.activePluginID = pluginID
        appState.selectedTab = .modules
    }

    private func toggleKeepAwake() {
        let res = NativeBrokerHub.shared.system.toggle(key: "keep_awake", value: !live.keepAwake)
        live.keepAwake = (res["value"] as? Bool) ?? !live.keepAwake
        HomeLiveCache.snapshot.keepAwake = live.keepAwake
        PowerViewModel.shared.refreshSnapshotAsync()
    }

    private func toggleHideDesktop() {
        let res = NativeBrokerHub.shared.system.toggle(key: "hide_desktop", value: !live.desktopHidden)
        live.desktopHidden = (res["value"] as? Bool) ?? !live.desktopHidden
        HomeLiveCache.snapshot.desktopHidden = live.desktopHidden
        if (res["ok"] as? Bool) == false {
            appState.showToast(appState.t("shell.home.err_desktop_perm"))
        }
    }

    private func applyAudioChange(volume: Double, muted: Bool?) {
        let audio = NativeBrokerHub.shared.audio
        if let muted {
            if audio.isOutputMuted() != muted {
                let result = NativeBrokerHub.shared.perform(moduleID: FlagshipCatalog.audioID, command: "audio.toggle_mute")
                if result["ok"] as? Bool != true { appState.showToast(appState.t("privacy.operation_denied")) }
            }
            live.audioMuted = audio.isOutputMuted()
        } else {
            let result = NativeBrokerHub.shared.perform(moduleID: FlagshipCatalog.audioID, command: "audio.set_volume", arguments: ["volume": String(volume)])
            if result["ok"] as? Bool == true { live.audioVolume = volume }
            else { appState.showToast(appState.t("privacy.operation_denied")) }
            live.audioMuted = audio.isOutputMuted()
        }
        HomeLiveCache.snapshot.audioVolume = live.audioVolume
        HomeLiveCache.snapshot.audioMuted = live.audioMuted
    }

    private func snapPreset(_ preset: String) {
        let res = NativeBrokerHub.shared.window.execute(command: "window.snap", arguments: ["preset": preset])
        if (res["ok"] as? Bool) == true {
            appState.showToast(appState.t("shell.home.toast_snapped"))
        } else {
            appState.showToast(appState.t("shell.home.err_accessibility"))
        }
    }

    private func sampleLiveAsync(includeSecondary: Bool) async {
        let needAudio = store.contains(.audioMini)
        let needMeeting = store.contains(.meetingFocus)
        let needWindow = store.contains(.windowSnap)
        let needPorts = includeSecondary && store.contains(.livePorts)

        let next = await Task.detached(priority: .utility) { () -> HomeLiveSnapshot in
            let hub = NativeBrokerHub.shared
            var snap = HomeLiveSnapshot()
            let tel = hub.telemetry.lightSnapshot()
            let pwr = hub.power.snapshot()
            snap.chipName = tel.chipName
            snap.cpuPercent = tel.cpuPercent
            snap.cpuHistory = tel.cpuHistory
            snap.memUsedGB = tel.memoryUsedGB
            snap.memTotalGB = tel.memoryTotalGB
            snap.memPressure = tel.memoryPressurePercent
            snap.memActiveGB = tel.memActiveGB
            snap.memWiredGB = tel.memWiredGB
            snap.memCompressedGB = tel.memCompressedGB
            snap.diskFreeGB = tel.diskFreeGB
            snap.diskTotalGB = tel.diskTotalGB
            snap.hasBattery = pwr.hasBattery
            snap.batteryPercent = pwr.percentage
            snap.batteryCharging = pwr.isCharging
            snap.powerPluggedIn = pwr.isPluggedIn
            snap.wattageW = pwr.wattageW
            snap.keepAwake = hub.power.isKeepAwakeActive()
            snap.desktopHidden = hub.system.isDesktopHidden()
            snap.recentClips = hub.clipboard.search(query: "", limit: 5).entries

            if needPorts {
                let allPorts = hub.devOps.cachedListeningPorts(maxAgeSeconds: 12.0)
                snap.totalPortCount = allPorts.count
                let sorted = allPorts.sorted { a, b in
                    if a.ownedByCurrentUser != b.ownedByCurrentUser { return a.ownedByCurrentUser }
                    return a.port < b.port
                }
                snap.topPorts = Array(sorted.prefix(5))
            }
            if needAudio {
                snap.audioVolume = Double(hub.audio.outputVolume())
                snap.audioMuted = hub.audio.isOutputMuted()
                snap.audioOutputName = hub.audio.listDevices().first(where: \.isDefaultOutput)?.name ?? "Speaker"
            }
            if needWindow {
                snap.openWindowCount = hub.window.listWindows().count
            }
            if needMeeting && hub.calendar.isCalendarAuthorized() {
                if let first = hub.calendar.fetchUpcomingEvents(hoursAhead: 24).first {
                    snap.nextMeetingTitle = first.title
                    snap.nextMeetingMinutes = first.minutesUntilStart()
                }
            }
            return snap
        }.value

        guard !Task.isCancelled else { return }
        var merged = next
        if !needPorts {
            merged.topPorts = live.topPorts
            merged.totalPortCount = live.totalPortCount
        }
        HomeLiveCache.snapshot = merged
        live = merged
    }
}
