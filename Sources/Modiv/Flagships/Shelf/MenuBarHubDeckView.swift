// Modiv — MenuBarHubDeckView
//
// Borderless Deck UI (optional Hub style):
// - 6-card stack (Icons, Memory, CPU, Storage, Network, read-only Privacy)
//   with drag/swipe flip, fan-out spread (`isSpread`), and restrained 3D tilt
//   strictly respecting `accessibilityDisplayShouldReduceMotion`.
// - Zero decorative borders, zero emojis, automatic Light/Dark adaptation.

import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

struct MenuBarHubDeckView: View {
    @Binding var state: MenuBarHubState
    let icons: [MenuBarHubIconItem]
    let vitals: MenuBarHubVitalsSnapshot
    let lang: ResolvedLanguage
    @ObservedObject var audio: MenuBarHubAudio
    let onOpenIconMenu: (MenuBarHubIconItem) -> Void
    let onPromoteIcon: (MenuBarHubIconItem) -> Void
    let onRefreshVitals: (_ includeNetwork: Bool) -> Void
    var onDismiss: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragOffset: CGSize = .zero
    @State private var hoveredSuit: MenuBarHubSuit?

    private var isKo: Bool { lang == .ko }
    private var shouldReduceMotion: Bool {
        reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private var deckAnimation: Animation? {
        shouldReduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)
    }

    var body: some View {
        VStack(spacing: 10) {
            if state.isSpread {
                spreadGridView
            } else {
                stackedCardsView
            }
            deckDockBar
        }
        .animation(deckAnimation, value: state.cardOrder)
        .animation(deckAnimation, value: state.isSpread)
    }

    // MARK: - Stacked 6-Card Deck

    private var stackedCardsView: some View {
        let ordered = state.cardOrder
        return ZStack {
            ForEach(Array(ordered.enumerated().reversed()), id: \.element) { stackIndex, suit in
                let isFront = (stackIndex == 0)
                let depth = CGFloat(min(stackIndex, 4))
                let scale = isFront ? 1.0 : max(0.88, 1.0 - depth * 0.032)
                let yOffset = isFront ? 0 : depth * 8.0
                let xOffset = isFront ? dragOffset.width : 0
                let rotZ: Double = shouldReduceMotion
                    ? 0
                    : (isFront ? Double(dragOffset.width / 26.0) : Double(stackIndex % 2 == 0 ? 1 : -1) * Double(depth) * 0.9)
                let tiltY: Double = shouldReduceMotion || !isFront ? 0 : max(-8, min(8, Double(dragOffset.width / 18.0)))
                let tiltX: Double = shouldReduceMotion || !isFront ? 0 : max(-5, min(5, Double(-dragOffset.height / 24.0)))

                deckCardSurface(for: suit, isFront: isFront)
                    .scaleEffect(scale)
                    .offset(x: xOffset, y: yOffset)
                    .rotationEffect(.degrees(rotZ))
                    .rotation3DEffect(.degrees(tiltY), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
                    .rotation3DEffect(.degrees(tiltX), axis: (x: 1, y: 0, z: 0), perspective: 0.45)
                    .opacity(isFront ? 1.0 : max(0.45, 1.0 - Double(depth) * 0.16))
                    .zIndex(Double(ordered.count - stackIndex))
                    .allowsHitTesting(isFront)
                    .gesture(isFront ? swipeGesture : nil)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 248, maxHeight: 262)
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                dragOffset = value.translation
            }
            .onEnded { value in
                let outcome = MenuBarHubDeckGestureEvaluator.evaluate(
                    translation: value.translation,
                    predictedEndTranslation: value.predictedEndTranslation
                )
                switch outcome {
                case .nextCard:
                    audio.play(state.frontSuit.shortcutNumber + 3)
                    state.cycleDeck(reverse: false)
                    if state.frontSuit == .network {
                        onRefreshVitals(true)
                    }
                case .previousCard:
                    audio.play(state.frontSuit.shortcutNumber + 1)
                    state.cycleDeck(reverse: true)
                    if state.frontSuit == .network {
                        onRefreshVitals(true)
                    }
                case .spread:
                    audio.play(10)
                    state.isSpread = true
                case .collapseOrDismiss:
                    audio.play(9)
                    if state.isSpread {
                        state.isSpread = false
                    } else {
                        onDismiss?()
                    }
                case .cancel:
                    break
                }
                if shouldReduceMotion {
                    dragOffset = .zero
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        dragOffset = .zero
                    }
                }
            }
    }

    // MARK: - Fan-Out Spread View

    private var spreadGridView: some View {
        let columns = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8)
        ]

        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(Array(state.cardOrder.enumerated()), id: \.element) { idx, suit in
                let tone = MenuBarHubSuitPresentation.tone(for: suit, vitals: vitals)
                let tint = MenuBarHubSuitPresentation.accentColor(for: tone)
                let metric = MenuBarHubSuitPresentation.primaryMetric(for: suit, vitals: vitals, iconCount: icons.count)
                let isHovered = hoveredSuit == suit
                let fanAngle: Double = shouldReduceMotion ? 0 : Double((idx % 3) - 1) * 2.2

                Button {
                    audio.play(suit.shortcutNumber + 2)
                    state.selectSuit(suit)
                    if suit == .network {
                        onRefreshVitals(true)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            Glyph(suit.symbolName, 12)
                                .foregroundStyle(tint)
                            Spacer()
                            Text("\(suit.shortcutNumber)")
                                .font(M.Fonts.metric)
                                .foregroundStyle(M.muted)
                        }
                        Text(MenuBarHubSuitPresentation.title(for: suit, lang: lang))
                            .font(M.Fonts.small)
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
                        Text(MenuBarHubSuitPresentation.question(for: suit, lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.muted)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text(metric)
                            .font(M.Fonts.metric)
                            .foregroundStyle(M.sub)
                            .lineLimit(1)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, minHeight: 112, maxHeight: 118, alignment: .topLeading)
                    .background(isHovered ? M.raised : M.card, in: M.shape(14))
                    .rotationEffect(.degrees(isHovered ? 0 : fanAngle))
                    .scaleEffect(isHovered ? 1.03 : 1.0)
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredSuit = hovering ? suit : (hoveredSuit == suit ? nil : hoveredSuit)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 248, maxHeight: 262)
    }

    // MARK: - Individual Deck Card Surface

    private func deckCardSurface(for suit: MenuBarHubSuit, isFront: Bool) -> some View {
        let tone = MenuBarHubSuitPresentation.tone(for: suit, vitals: vitals)
        let tint = MenuBarHubSuitPresentation.accentColor(for: tone)
        let metric = MenuBarHubSuitPresentation.primaryMetric(for: suit, vitals: vitals, iconCount: icons.count)
        let verdict = MenuBarHubSuitPresentation.verdictLabel(for: suit, vitals: vitals, lang: lang)

        return VStack(alignment: .leading, spacing: 10) {
            if isFront {
                HStack(spacing: 8) {
                    Glyph(suit.symbolName, 14)
                        .foregroundStyle(tint)
                        .frame(width: 26, height: 26)
                        .background(tint.opacity(0.14), in: M.shape(8))

                    VStack(alignment: .leading, spacing: 1) {
                        Text(MenuBarHubSuitPresentation.title(for: suit, lang: lang))
                            .font(M.Fonts.title)
                            .foregroundStyle(M.ink)
                        Text(MenuBarHubSuitPresentation.question(for: suit, lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.muted)
                            .lineLimit(1)
                    }

                    Spacer()

                    if suit != .icons {
                        Text(metric)
                            .font(M.Fonts.metric)
                            .foregroundStyle(M.ink)
                    }
                    StatusPill(label: verdict, tone: tone)
                }

                if suit == .icons {
                    MenuBarHubIconTrayView(
                        state: $state,
                        allIcons: icons,
                        lang: lang,
                        audio: audio,
                        compact: false,
                        onOpenIconMenu: onOpenIconMenu,
                        onPromoteIcon: onPromoteIcon
                    )
                } else {
                    deckMetricBody(for: suit, tint: tint)
                }

                Spacer(minLength: 0)

                HStack {
                    Text(L10n.t("hub.deck.hint", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.muted)
                        .lineLimit(1)
                    Spacer()
                    HStack(spacing: 4) {
                        Button {
                            audio.play(suit.shortcutNumber + 1)
                            state.cycleDeck(reverse: true)
                        } label: {
                            Glyph("chevron.left", 10)
                                .foregroundStyle(M.sub)
                                .frame(width: 22, height: 22)
                                .background(M.over, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isKo ? "이전 카드" : "Previous card")

                        Button {
                            audio.play(suit.shortcutNumber + 3)
                            state.cycleDeck(reverse: false)
                        } label: {
                            Glyph("chevron.right", 10)
                                .foregroundStyle(M.sub)
                                .frame(width: 22, height: 22)
                                .background(M.over, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isKo ? "다음 카드" : "Next card")
                    }
                }
            } else {
                Color.clear
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 232, maxHeight: 244, alignment: .topLeading)
        .background(
            ZStack {
                M.shape(18).fill(M.canvas)
                M.shape(18).fill(M.card)
            }
        )
        .shadow(color: Color.black.opacity(isFront ? 0.16 : 0.08), radius: isFront ? 14 : 6, y: isFront ? 6 : 2)
    }

    @ViewBuilder
    private func deckMetricBody(for suit: MenuBarHubSuit, tint: Color) -> some View {
        switch suit {
        case .memory:
            VStack(alignment: .leading, spacing: 7) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(M.over)
                        Capsule()
                            .fill(tint)
                            .frame(width: max(4, geo.size.width * vitals.memoryUsedRatio))
                    }
                }
                .frame(height: 6)

                HStack(spacing: 14) {
                    deckStat(isKo ? "압력" : "Pressure", String(format: "%.0f%%", vitals.memoryPressurePercent))
                    deckStat(isKo ? "압축" : "Compressed", String(format: "%.1f GB", vitals.memCompressedGB))
                    Spacer(minLength: 0)
                    deckActionChip(L10n.t("hub.card.action.activity_monitor", lang: lang), symbol: "waveform.path.ecg") {
                        StatsAppQuickAction.openActivityMonitor()
                    }
                }

                if !vitals.memoryCulprits.isEmpty {
                    deckCulpritList(vitals.memoryCulprits, showMemory: true)
                }
            }
            .padding(10)
            .background(M.cell, in: M.shape(12))

        case .cpu:
            VStack(alignment: .leading, spacing: 7) {
                let samples = vitals.cpuHistory.isEmpty ? [vitals.cpuPercent] : Array(vitals.cpuHistory.suffix(20))
                Canvas { ctx, size in
                    let barW = max(2.5, (size.width - CGFloat(max(1, samples.count) - 1) * 2) / CGFloat(max(1, samples.count)))
                    for (idx, val) in samples.enumerated() {
                        let norm = max(0.08, min(1.0, val / 100.0))
                        let h = size.height * norm
                        let rect = CGRect(x: CGFloat(idx) * (barW + 2), y: size.height - h, width: barW, height: h)
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(tint.opacity(0.86)))
                    }
                }
                .frame(height: 26)

                HStack(spacing: 14) {
                    deckStat(isKo ? "사용률" : "Load", String(format: "%.1f%%", vitals.cpuPercent))
                    if !vitals.chipName.isEmpty {
                        deckStat(isKo ? "프로세서" : "Chip", vitals.chipName)
                    }
                    Spacer(minLength: 0)
                    deckActionChip(L10n.t("hub.card.action.activity_monitor", lang: lang), symbol: "waveform.path.ecg") {
                        StatsAppQuickAction.openActivityMonitor()
                    }
                }

                if !vitals.cpuCulprits.isEmpty {
                    deckCulpritList(vitals.cpuCulprits, showMemory: false)
                }
            }
            .padding(10)
            .background(M.cell, in: M.shape(12))

        case .storage:
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(M.over)
                        Capsule()
                            .fill(tint)
                            .frame(width: max(4, geo.size.width * vitals.diskUsedRatio))
                    }
                }
                .frame(height: 6)

                HStack(spacing: 14) {
                    deckStat(isKo ? "남은 공간" : "Free", String(format: "%.1f GB", vitals.diskFreeGB))
                    deckStat(isKo ? "전체 용량" : "Total", String(format: "%.0f GB", vitals.diskTotalGB))
                    Spacer(minLength: 0)
                    deckActionChip(L10n.t("hub.card.action.storage_settings", lang: lang), symbol: "internaldrive") {
                        StatsAppQuickAction.openStorageSettings()
                    }
                }
            }
            .padding(10)
            .background(M.cell, in: M.shape(12))

        case .network:
            HStack(spacing: 14) {
                deckStat(isKo ? "인터페이스" : "Interface", vitals.networkInterface.isEmpty ? "en0" : vitals.networkInterface)
                deckStat(isKo ? "다운로드" : "Down", String(format: "%.2f MB/s", vitals.downloadMBps))
                deckStat(isKo ? "업로드" : "Up", String(format: "%.2f MB/s", vitals.uploadMBps))
                Spacer(minLength: 0)
                deckActionChip(L10n.t("hub.card.action.refresh", lang: lang), symbol: "arrow.clockwise") {
                    onRefreshVitals(true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(M.cell, in: M.shape(12))

        case .privacy:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    StatusPill(
                        label: isKo ? (vitals.cameraActive ? "카메라 활성" : "카메라 대기") : (vitals.cameraActive ? "Camera On" : "Camera Off"),
                        icon: "video.fill",
                        tone: vitals.cameraActive ? .warn : .ok
                    )
                    StatusPill(
                        label: isKo ? (vitals.microphoneActive ? "마이크 활성" : "마이크 대기") : (vitals.microphoneActive ? "Mic On" : "Mic Off"),
                        icon: "mic.fill",
                        tone: vitals.microphoneActive ? .warn : .ok
                    )
                    Spacer(minLength: 0)
                    deckActionChip(L10n.t("hub.card.action.privacy_settings", lang: lang), symbol: "lock.shield") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                HStack(spacing: 14) {
                    deckStat(
                        isKo ? "손쉬운 사용" : "Accessibility",
                        vitals.accessibilityTrusted ? (isKo ? "허용됨" : "Trusted") : (isKo ? "미허용" : "Not Granted")
                    )
                    deckStat(
                        isKo ? "입력 모니터링" : "Input Monitor",
                        vitals.inputMonitoringTrusted ? (isKo ? "허용됨" : "Trusted") : (isKo ? "미허용" : "Not Granted")
                    )
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(M.cell, in: M.shape(12))

        case .icons:
            EmptyView()
        }
    }

    private func deckCulpritList(_ culprits: [StatsAppAttribution], showMemory: Bool) -> some View {
        VStack(spacing: 4) {
            ForEach(culprits.prefix(2)) { app in
                HStack(spacing: 6) {
                    Text(app.name)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(showMemory ? String(format: "%.0f MB", Double(app.memoryBytes) / 1_048_576.0) : String(format: "%.0f%%", app.cpuPercent))
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.sub)
                    Button {
                        _ = StatsAppQuickAction.showApp(app)
                    } label: {
                        Text(L10n.t("hub.card.action.show", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.ink)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(M.over, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    if StatsAppQuickAction.canQuit(app) {
                        Button {
                            _ = StatsAppQuickAction.quitApp(app)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                onRefreshVitals(false)
                            }
                        } label: {
                            Text(L10n.t("hub.card.action.quit", lang: lang))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.danger)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(M.danger.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func deckActionChip(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Glyph(symbol, 10)
                Text(title)
                    .font(M.Fonts.caption)
                    .lineLimit(1)
            }
            .foregroundStyle(M.ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(M.over, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bottom Deck Dock Bar

    private var deckDockBar: some View {
        HStack(spacing: 5) {
            ForEach(MenuBarHubSuit.allCases) { suit in
                let isActive = !state.isSpread && state.frontSuit == suit
                let tone = MenuBarHubSuitPresentation.tone(for: suit, vitals: vitals)
                let tint = MenuBarHubSuitPresentation.accentColor(for: tone)

                Button {
                    audio.play(suit.shortcutNumber + 2)
                    state.selectSuit(suit)
                    if suit == .network {
                        onRefreshVitals(true)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Glyph(suit.symbolName, 11)
                            .foregroundStyle(isActive ? M.selectedInk : tint)
                        if isActive {
                            Text(MenuBarHubSuitPresentation.title(for: suit, lang: lang))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.selectedInk)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, isActive ? 9 : 7)
                    .frame(height: 28)
                    .background(isActive ? M.selectedRow : M.over, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(MenuBarHubSuitPresentation.title(for: suit, lang: lang))
            }

            Spacer(minLength: 4)

            Button {
                audio.play(10)
                state.isSpread.toggle()
            } label: {
                HStack(spacing: 4) {
                    Glyph("rectangle.portrait.on.rectangle.portrait.angled", 11)
                    Text(state.isSpread ? (isKo ? "겹치기" : "Stack") : (isKo ? "펼치기" : "Spread"))
                        .font(M.Fonts.caption)
                        .lineLimit(1)
                }
                .foregroundStyle(state.isSpread ? .white : M.ink)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(state.isSpread ? M.primaryFill : M.over, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.isSpread ? (isKo ? "카드 겹치기" : "Stack cards") : (isKo ? "모든 카드 펼치기" : "Spread all cards"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(M.over, in: M.shape(16))
    }

    private func deckStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(M.Fonts.caption)
                .foregroundStyle(M.muted)
            Text(value)
                .font(M.Fonts.metric)
                .foregroundStyle(M.ink)
                .lineLimit(1)
        }
    }
}
