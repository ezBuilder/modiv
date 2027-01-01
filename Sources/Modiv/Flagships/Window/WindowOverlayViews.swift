import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - WindowOverlayController (OverlayPanelManager.windowOverlay)

@MainActor
final class WindowOverlayController: ObservableObject {
    static let shared = WindowOverlayController()

    @Published var liveCards: [LiveWindowCard] = []
    @Published var selectedIndex: Int = 0
    @Published var query: String = ""
    @Published var isAltTabVisible: Bool = false
    var commitOnOptionRelease: Bool = false
    var isSearchFieldFocused: Bool = false

    @Published var loopOrigin: CGPoint = .zero
    @Published var loopCursor: CGPoint = .zero
    @Published var loopResolution: LoopRadialResolution = LoopRadialResolution(preset: "maximize", angleDegrees: 0, distance: 0, isCenterZone: true)
    @Published var ghostPreset: String? = nil

    private var ghostHideTask: Task<Void, Never>?

    private init() {}

    var filteredCards: [LiveWindowCard] {
        WindowSwitcherEngine.fuzzyFilter(liveCards, query: query)
    }

    // MARK: - AltTab Live Switcher

    func showAltTabSwitcher(lang: ResolvedLanguage, backward: Bool = false, fromOptionTab: Bool = false) {
        ghostHideTask?.cancel()
        if isAltTabVisible {
            if fromOptionTab {
                commitOnOptionRelease = true
                WindowSwitcherEngine.shared.setAltTabSessionActive(true)
            }
            cycleSelection(backward: backward)
            return
        }

        query = ""
        isAltTabVisible = true
        commitOnOptionRelease = fromOptionTab
        isSearchFieldFocused = false
        WindowSwitcherEngine.shared.setAltTabSessionActive(fromOptionTab)
        liveCards = WindowSwitcherEngine.shared.enumerateCGWindows()
        selectedIndex = WindowSwitcherLogic.initialSelectedIndex(count: liveCards.count, backward: backward)

        let screen = NSScreen.main ?? NSScreen.screens.first
        let sf = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let w = min(840, max(540, sf.width * 0.62))
        let h: CGFloat = 356
        let frame = CGRect(
            x: (sf.midX - w / 2).rounded(),
            y: (sf.midY - h / 2).rounded(),
            width: w,
            height: h
        )

        OverlayPanelManager.shared.show(
            slot: .windowOverlay,
            frame: frame,
            activates: true,
            ignoresMouseEvents: false,
            onEscape: { [weak self] in self?.dismiss() }
        ) {
            AltTabLiveSwitcherView(controller: self, lang: lang)
        }

        Task { @MainActor [weak self] in
            let enriched = await WindowSwitcherEngine.shared.fetchLiveWindows(includeThumbnails: true, maxThumbnails: 10)
            guard let self, self.isAltTabVisible else { return }
            let previousID = self.filteredCards.indices.contains(self.selectedIndex)
                ? self.filteredCards[self.selectedIndex].id
                : nil
            let previousIndex = self.selectedIndex
            self.liveCards = enriched
            self.selectedIndex = WindowSwitcherLogic.reconcileSelectedIndex(
                previousSelectedID: previousID,
                previousIndex: previousIndex,
                newIDs: self.filteredCards.map(\.id)
            )
        }
    }

    func cycleSelection(backward: Bool) {
        let items = filteredCards
        guard !items.isEmpty else { return }
        selectedIndex = WindowSwitcherLogic.cycleIndex(current: selectedIndex, count: items.count, backward: backward)
    }

    func reconcileSelectionAfterQueryChange() {
        selectedIndex = WindowSwitcherLogic.reconcileSelectedIndex(
            previousSelectedID: nil,
            previousIndex: 0,
            newIDs: filteredCards.map(\.id)
        )
    }

    func handleOptionReleased() {
        guard isAltTabVisible else { return }
        let action = WindowSwitcherKeyboardNavigator.resolveAction(
            input: WindowSwitcherKeyInput(key: .optionReleased),
            isSearchFieldFocused: isSearchFieldFocused,
            isIMEComposing: false,
            commitOnOptionRelease: commitOnOptionRelease
        )
        if action == .commit {
            commitSelectedWindow()
        }
    }

    func handleKeyboardAction(_ action: WindowSwitcherKeyboardAction) {
        guard isAltTabVisible else { return }
        switch action {
        case .moveNext:
            cycleSelection(backward: false)
        case .movePrevious:
            cycleSelection(backward: true)
        case .commit:
            commitSelectedWindow()
        case .cancel:
            dismiss()
        case .minimizeSelected:
            let items = filteredCards
            if items.indices.contains(selectedIndex) {
                minimizeCard(items[selectedIndex])
            }
        case .closeSelected:
            let items = filteredCards
            if items.indices.contains(selectedIndex) {
                closeCard(items[selectedIndex])
            }
        case .passthrough:
            break
        }
    }

    func commitSelectedWindow() {
        let items = filteredCards
        guard items.indices.contains(selectedIndex) else {
            dismiss()
            return
        }
        let target = items[selectedIndex]
        dismiss()
        _ = WindowBroker.shared.raiseWindow(pid: target.pid, windowTitle: target.title, targetFrame: target.frame)
    }

    func minimizeCard(_ card: LiveWindowCard) {
        let prevID = filteredCards.indices.contains(selectedIndex) ? filteredCards[selectedIndex].id : nil
        let prevIdx = selectedIndex
        guard WindowBroker.shared.minimizeWindow(pid: card.pid, windowTitle: card.title, targetFrame: card.frame) else {
            return
        }
        liveCards.removeAll { $0.id == card.id }
        selectedIndex = WindowSwitcherLogic.reconcileSelectedIndex(
            previousSelectedID: prevID,
            previousIndex: prevIdx,
            newIDs: filteredCards.map(\.id)
        )
    }

    func closeCard(_ card: LiveWindowCard) {
        let prevID = filteredCards.indices.contains(selectedIndex) ? filteredCards[selectedIndex].id : nil
        let prevIdx = selectedIndex
        guard WindowBroker.shared.closeWindow(pid: card.pid, windowTitle: card.title, targetFrame: card.frame) else {
            return
        }
        liveCards.removeAll { $0.id == card.id }
        selectedIndex = WindowSwitcherLogic.reconcileSelectedIndex(
            previousSelectedID: prevID,
            previousIndex: prevIdx,
            newIDs: filteredCards.map(\.id)
        )
    }

    // MARK: - Loop Cursor Radial Menu + Snap Ghost Preview

    func updateLoopRadial(origin: CGPoint, cursor: CGPoint, resolution: LoopRadialResolution, lang: ResolvedLanguage) {
        isAltTabVisible = false
        ghostHideTask?.cancel()
        loopOrigin = origin
        loopCursor = cursor
        loopResolution = resolution
        ghostPreset = resolution.preset

        let screen = NSScreen.screens.first { $0.frame.contains(origin) } ?? NSScreen.main ?? NSScreen.screens.first
        guard let s = screen else { return }

        OverlayPanelManager.shared.show(
            slot: .windowOverlay,
            frame: s.frame,
            activates: false,
            ignoresMouseEvents: true,
            onEscape: { [weak self] in self?.dismiss() }
        ) {
            LoopAndGhostOverlayView(
                screenFrame: s.frame,
                visibleFrame: WindowBroker.shared.effectiveAppKitVisibleFrame(for: s),
                origin: origin,
                cursor: cursor,
                resolution: resolution,
                showRadialWheel: true,
                gapPx: CGFloat(WindowBroker.shared.windowGapPx),
                lang: lang
            )
        }
    }

    func commitLoopPreset(_ preset: String) {
        dismiss()
        if let front = NSWorkspace.shared.frontmostApplication {
            _ = WindowBroker.shared.snapWindow(pid: front.processIdentifier, preset: preset)
        }
    }

    // MARK: - Window Throw (Up to 16 Directions + Live Ghost Preview + Esc Cancel)

    func updateWindowThrowPreview(
        origin: CGPoint,
        cursor: CGPoint,
        displayIndex: Int?,
        resolution: WindowThrowResolution,
        lang: ResolvedLanguage
    ) {
        isAltTabVisible = false
        ghostHideTask?.cancel()
        let screens = NSScreen.screens
        let targetScreen: NSScreen?
        if let displayIndex, screens.indices.contains(displayIndex) {
            targetScreen = screens[displayIndex]
        } else {
            targetScreen = screens.first { $0.frame.contains(cursor) } ?? screens.first { $0.frame.contains(origin) } ?? NSScreen.main ?? screens.first
        }
        guard let s = targetScreen else { return }
        let loopRes = LoopRadialResolution(
            preset: resolution.preset,
            angleDegrees: resolution.angleDegrees,
            distance: resolution.distance,
            isCenterZone: resolution.isCenterZone
        )
        loopOrigin = origin
        loopCursor = cursor
        loopResolution = loopRes
        ghostPreset = resolution.preset

        OverlayPanelManager.shared.show(
            slot: .windowOverlay,
            frame: s.frame,
            activates: false,
            ignoresMouseEvents: true,
            onEscape: { [weak self] in self?.dismiss() }
        ) {
            LoopAndGhostOverlayView(
                screenFrame: s.frame,
                visibleFrame: WindowBroker.shared.effectiveAppKitVisibleFrame(for: s),
                origin: origin,
                cursor: cursor,
                resolution: loopRes,
                showRadialWheel: true,
                gapPx: CGFloat(WindowBroker.shared.windowGapPx),
                lang: lang
            )
        }
    }

    func commitWindowThrow(preset: String, displayIndex: Int?) {
        dismiss()
        if let front = NSWorkspace.shared.frontmostApplication {
            _ = WindowBroker.shared.snapWindow(pid: front.processIdentifier, preset: preset, displayIndex: displayIndex)
        }
    }

    // MARK: - Rectangle-Style Drag-to-Edge Live Glass Preview & Commit

    func updateDragSnapPreview(displayIndex: Int?, preset: String?, lang: ResolvedLanguage) {
        ghostHideTask?.cancel()
        guard let preset else {
            if !isAltTabVisible {
                dismiss()
            }
            return
        }
        let screens = NSScreen.screens
        let targetScreen: NSScreen?
        if let displayIndex, screens.indices.contains(displayIndex) {
            targetScreen = screens[displayIndex]
        } else {
            targetScreen = NSScreen.main ?? screens.first
        }
        guard let s = targetScreen else { return }

        isAltTabVisible = false
        ghostPreset = preset
        let res = LoopRadialResolution(preset: preset, angleDegrees: 0, distance: 0, isCenterZone: preset == "maximize")

        OverlayPanelManager.shared.show(
            slot: .windowOverlay,
            frame: s.frame,
            activates: false,
            ignoresMouseEvents: true,
            onEscape: { [weak self] in self?.dismiss() }
        ) {
            LoopAndGhostOverlayView(
                screenFrame: s.frame,
                visibleFrame: WindowBroker.shared.effectiveAppKitVisibleFrame(for: s),
                origin: CGPoint(x: s.frame.midX, y: s.frame.midY),
                cursor: CGPoint(x: s.frame.midX, y: s.frame.midY),
                resolution: res,
                showRadialWheel: false,
                gapPx: CGFloat(WindowBroker.shared.windowGapPx),
                lang: lang
            )
        }
    }

    func commitDragSnap(pid: Int32, preset: String, displayIndex: Int?) {
        dismiss()
        _ = WindowBroker.shared.snapWindow(pid: pid, preset: preset, displayIndex: displayIndex)
    }

    func showSnapGhostPreview(preset: String, lang: ResolvedLanguage, duration: TimeInterval = 0.72) {
        isAltTabVisible = false
        ghostPreset = preset
        ghostHideTask?.cancel()

        guard let s = NSScreen.main ?? NSScreen.screens.first else { return }
        let res = LoopRadialResolution(preset: preset, angleDegrees: 0, distance: 0, isCenterZone: preset == "maximize")

        OverlayPanelManager.shared.show(
            slot: .windowOverlay,
            frame: s.frame,
            activates: false,
            ignoresMouseEvents: true,
            onEscape: { [weak self] in self?.dismiss() }
        ) {
            LoopAndGhostOverlayView(
                screenFrame: s.frame,
                visibleFrame: WindowBroker.shared.effectiveAppKitVisibleFrame(for: s),
                origin: CGPoint(x: s.frame.midX, y: s.frame.midY),
                cursor: CGPoint(x: s.frame.midX, y: s.frame.midY),
                resolution: res,
                showRadialWheel: false,
                gapPx: CGFloat(WindowBroker.shared.windowGapPx),
                lang: lang
            )
        }

        ghostHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    func dismiss() {
        ghostHideTask?.cancel()
        isAltTabVisible = false
        commitOnOptionRelease = false
        isSearchFieldFocused = false
        WindowSwitcherEngine.shared.setAltTabSessionActive(false)
        ghostPreset = nil
        liveCards = []
        OverlayPanelManager.shared.hide(slot: .windowOverlay)
    }
}

// MARK: - AltTab Live Switcher Overlay View

struct AltTabLiveSwitcherView: View {
    @ObservedObject var controller: WindowOverlayController
    let lang: ResolvedLanguage

    var body: some View {
        let cards = controller.filteredCards

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Glyph("macwindow.on.rectangle", 15)
                    .foregroundStyle(FlagshipPalette.cyan)
                Text(L10n.t("window.overlay.title", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)

                Spacer()

                Field(
                    hint: L10n.t("window.overlay.search_hint", lang: lang),
                    value: $controller.query
                )
                .environment(\.appLanguage, lang)
                .frame(width: 240)
                .onChange(of: controller.query) { _, newValue in
                    if !newValue.isEmpty {
                        controller.commitOnOptionRelease = false
                        WindowSwitcherEngine.shared.setAltTabSessionActive(false)
                    }
                    controller.reconcileSelectionAfterQueryChange()
                }

                Text("\(cards.count)")
                    .font(M.Fonts.metric)
                    .foregroundStyle(M.sub)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(M.over, in: Capsule())

                Tool("xmark", L10n.t("window.overlay.close_esc", lang: lang), side: 26) {
                    controller.dismiss()
                }
            }

            if cards.isEmpty {
                FlagshipEmptyState(
                    icon: "macwindow",
                    title: L10n.t("window.overlay.empty_title", lang: lang),
                    subtitle: L10n.t("window.overlay.empty_sub", lang: lang)
                )
                .frame(maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(Array(cards.enumerated()), id: \.element.id) { idx, card in
                                let selected = idx == controller.selectedIndex
                                switcherCard(card, selected: selected)
                                    .id(card.id)
                                    .onTapGesture {
                                        controller.selectedIndex = idx
                                        controller.commitSelectedWindow()
                                    }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .onChange(of: controller.selectedIndex) { _, newIndex in
                        guard cards.indices.contains(newIndex) else { return }
                        withAnimation(.easeOut(duration: 0.14)) {
                            proxy.scrollTo(cards[newIndex].id, anchor: .center)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }

            HStack(spacing: 12) {
                KeyCap(label: "⌥Tab")
                Text(L10n.t("window.overlay.cycle", lang: lang)).font(M.Fonts.caption).foregroundStyle(M.sub)
                KeyCap(label: "↩")
                Text(L10n.t("window.overlay.focus", lang: lang)).font(M.Fonts.caption).foregroundStyle(M.sub)
                KeyCap(label: "Esc")
                Text(L10n.t("window.overlay.dismiss", lang: lang)).font(M.Fonts.caption).foregroundStyle(M.sub)
                Spacer()
                if !PermissionCenter.shared.isGranted(.screenRecording) {
                    StatusPill(
                        label: L10n.t("window.overlay.fallback", lang: lang),
                        icon: "app.badge",
                        tone: .neutral
                    )
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .crystal(.floating, 24)
        .modifier(WindowSwitcherKeyboardMonitorModifier(controller: controller))
    }

    private func switcherCard(_ card: LiveWindowCard, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                if let thumb = card.thumbnail {
                    Image(decorative: thumb, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 204, height: 126)
                        .clipShape(M.shape(11))
                } else {
                    ZStack {
                        M.shape(11)
                            .fill(selected ? M.accent.opacity(0.16) : M.over)
                        VStack(spacing: 8) {
                            AppGlyph(bundle: card.bundleID, size: 42)
                            Text(verbatim: "\(Int(card.frame.width))×\(Int(card.frame.height))")
                                .font(M.Fonts.mono(10))
                                .foregroundStyle(M.sub)
                        }
                    }
                    .frame(width: 204, height: 126)
                }

                HStack(spacing: 4) {
                    switch card.visibility {
                    case .minimized:
                        StatusPill(label: L10n.t("window.badge.minimized", lang: lang), tone: .warn)
                    case .hidden:
                        StatusPill(label: L10n.t("window.badge.hidden", lang: lang), tone: .neutral)
                    case .otherSpace:
                        StatusPill(label: L10n.t("window.badge.other_space", lang: lang), tone: .accent)
                    case .onScreen:
                        EmptyView()
                    }
                    Button {
                        controller.minimizeCard(card)
                    } label: {
                        Glyph("minus", 9)
                            .foregroundStyle(M.ink)
                            .frame(width: 20, height: 20)
                            .background(M.card.opacity(0.85), in: Circle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        controller.closeCard(card)
                    } label: {
                        Glyph("xmark", 9)
                            .foregroundStyle(M.danger)
                            .frame(width: 20, height: 20)
                            .background(M.card.opacity(0.85), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(6)
            }

            HStack(spacing: 7) {
                AppGlyph(bundle: card.bundleID, size: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(card.appName)
                        .font(M.Fonts.small)
                        .foregroundStyle(selected ? M.accent : M.ink)
                        .lineLimit(1)
                    Text(card.title)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                }
            }
        }
        .padding(10)
        .frame(width: 224)
        .background(selected ? M.selectedRow : M.card, in: M.shape(15))
        .scaleEffect(selected ? 1.02 : 1.0)
        .animation(.spring(response: 0.2, dampingFraction: 0.85), value: selected)
    }
}

// MARK: - Loop Radial Menu + Snap Ghost Frame Overlay

struct LoopAndGhostOverlayView: View {
    let screenFrame: CGRect
    let visibleFrame: CGRect
    let origin: CGPoint
    let cursor: CGPoint
    let resolution: LoopRadialResolution
    let showRadialWheel: Bool
    let gapPx: CGFloat
    let lang: ResolvedLanguage

    var body: some View {
        let localVisible = CGRect(
            x: visibleFrame.minX - screenFrame.minX,
            y: screenFrame.maxY - visibleFrame.maxY,
            width: visibleFrame.width,
            height: visibleFrame.height
        )
        let target = WindowBroker.shared.targetRect(for: resolution.preset, visibleBounds: localVisible, gap: gapPx)
        let spec = WindowBroker.presetSpec(for: resolution.preset)
        let label = L10nWindowTables.presetTitle(
            for: resolution.preset,
            lang: lang,
            fallback: spec?.titleEn ?? resolution.preset
        )

        ZStack(alignment: .topLeading) {
            // 1. 스냅 고스트 프리뷰 프레임 (기능선 허용)
            Canvas { ctx, _ in
                let ghostPath = Path(roundedRect: target, cornerRadius: 16, style: .continuous)
                ctx.fill(ghostPath, with: .color(M.accent.opacity(0.16)))
                ctx.stroke(
                    ghostPath,
                    with: .color(M.accent.opacity(0.88)),
                    style: StrokeStyle(lineWidth: 2.5)
                )
            }
            .frame(width: screenFrame.width, height: screenFrame.height)

            // 프리셋 배지
            Text(label)
                .font(M.Fonts.title)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(M.primaryFill.opacity(0.92), in: Capsule())
                .position(x: target.midX, y: target.midY)

            // 2. Loop 커서 추종 원형 래디얼 메뉴
            if showRadialWheel {
                let localOrigin = CGPoint(
                    x: origin.x - screenFrame.minX,
                    y: screenFrame.maxY - origin.y
                )
                LoopRadialWheelCanvas(resolution: resolution, lang: lang)
                    .frame(width: 196, height: 196)
                    .position(x: localOrigin.x, y: localOrigin.y)
            }
        }
        .frame(width: screenFrame.width, height: screenFrame.height)
    }
}

/// Loop 8방향 래디얼 휠 (오버레이 및 스튜디오 인터랙티브 테스트 패드 공용).
struct LoopRadialWheelCanvas: View {
    let resolution: LoopRadialResolution
    let lang: ResolvedLanguage

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let outerR = min(size.width, size.height) / 2 - 6
                let innerR: CGFloat = 28

                // 배경 원판
                let bg = Path(ellipseIn: CGRect(x: center.x - outerR, y: center.y - outerR, width: outerR * 2, height: outerR * 2))
                ctx.fill(bg, with: .color(M.tint(0x0F172A).opacity(0.84)))

                // 8개 방향 섹터 (기능성 래디얼 세그먼트)
                for sector in WindowSwitcherEngine.radialSectors {
                    let isSelected = !resolution.isCenterZone && resolution.preset == sector.preset
                    // Canvas Y-down -> 화면 각도는 수학 Y-up의 부호 반전
                    let startDeg = -(sector.centerAngleDeg + 21.0)
                    let endDeg = -(sector.centerAngleDeg - 21.0)

                    var wedge = Path()
                    wedge.addArc(center: center, radius: outerR - 4, startAngle: .degrees(startDeg), endAngle: .degrees(endDeg), clockwise: false)
                    wedge.addArc(center: center, radius: innerR + 4, startAngle: .degrees(endDeg), endAngle: .degrees(startDeg), clockwise: true)
                    wedge.closeSubpath()

                    ctx.fill(wedge, with: .color(isSelected ? M.primaryFill.opacity(0.90) : Color.white.opacity(0.08)))
                    if isSelected {
                        ctx.stroke(wedge, with: .color(M.ok), style: StrokeStyle(lineWidth: 1.5))
                    }
                }

                // 중앙 최대화/센터 코어
                let core = Path(ellipseIn: CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2))
                ctx.fill(core, with: .color(resolution.isCenterZone ? M.primaryFill : Color.white.opacity(0.14)))
                ctx.stroke(core, with: .color(M.ok.opacity(0.65)), style: StrokeStyle(lineWidth: 1.2))
            }

            VStack(spacing: 1) {
                Glyph(resolution.isCenterZone ? "arrow.up.left.and.arrow.down.right" : "location.north.fill", 12)
                    .foregroundStyle(.white)
                Text(resolution.isCenterZone ? L10n.t("window.loop.max", lang: lang) : "\(Int(resolution.angleDegrees.rounded()))°")
                    .font(M.Fonts.mono(9.5))
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
    }
}


// MARK: - AltTab Switcher Local Keyboard Monitor (IME- & Search-Safe)

private struct WindowSwitcherKeyboardMonitorModifier: ViewModifier {
    let controller: WindowOverlayController
    @State private var monitor: Any?
    @State private var host = WindowSwitcherHostViewBox()

    func body(content: Content) -> some View {
        content
            .background(WindowSwitcherHostViewReader(box: host))
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard let window = host.view?.window, event.window === window else { return event }
                    let firstResponder = window.firstResponder
                    let textView = firstResponder as? NSTextView
                    let isSearchFocused = (textView != nil)
                    let isIMEComposing = (textView?.hasMarkedText() == true)
                    controller.isSearchFieldFocused = isSearchFocused

                    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    var modifiers: WindowSwitcherKeyModifiers = []
                    if flags.contains(.option) { modifiers.insert(.option) }
                    if flags.contains(.shift) { modifiers.insert(.shift) }
                    if flags.contains(.command) { modifiers.insert(.command) }
                    if flags.contains(.control) { modifiers.insert(.control) }

                    let key = WindowSwitcherKeyboardNavigator.keyForKeyCode(
                        event.keyCode,
                        charactersIgnoringModifiers: event.charactersIgnoringModifiers
                    )
                    let action = WindowSwitcherKeyboardNavigator.resolveAction(
                        input: WindowSwitcherKeyInput(key: key, modifiers: modifiers),
                        isSearchFieldFocused: isSearchFocused,
                        isIMEComposing: isIMEComposing,
                        commitOnOptionRelease: controller.commitOnOptionRelease
                    )
                    guard action != .passthrough else { return event }
                    controller.handleKeyboardAction(action)
                    return nil
                }
            }
            .onDisappear {
                if let existing = monitor {
                    NSEvent.removeMonitor(existing)
                    monitor = nil
                }
            }
    }
}

private final class WindowSwitcherHostViewBox {
    weak var view: NSView?
}

private struct WindowSwitcherHostViewReader: NSViewRepresentable {
    let box: WindowSwitcherHostViewBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        box.view = nsView
    }
}
