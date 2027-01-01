import ModivBrokers
import ModivCore
import SwiftUI

/// Deep Work Pomodoro ring, weekly focus heatmap, distraction app shield, and 0-MB on-device DSP Soundscape mixer.
struct FocusSoundscapeView: View {
    @ObservedObject var store: MeetingStudioStore
    @ObservedObject var appState: ModivAppState

    @State private var reflectionText: String = ""
    @State private var selectedCategory: String = "Deep Work"
    @State private var wavePhase: Double = 0

    private var lang: ResolvedLanguage { appState.lang }

    private let categories = ["Deep Work", "Coding", "Design", "Writing", "Review"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            pomodoroCard
            soundscapeMixerCard
            weeklyHeatmapCard
        }
    }

    // MARK: - Deep Work Pomodoro Ring

    private var pomodoroCard: some View {
        FlagshipSectionCard(
            title: L10n.t("meeting.focus.card_title", lang: lang),
            icon: "timer",
            tint: FlagshipPalette.primary,
            headerTrailing: {
                StatusPill(
                    label: phaseLabel,
                    icon: store.focusPhase == .focusing ? "bolt.fill" : "clock",
                    tone: store.focusPhase == .focusing ? .accent : (store.focusPhase == .onBreak ? .ok : .neutral)
                )
            }
        ) {
            VStack(spacing: 12) {
                HStack(spacing: 16) {
                    // Functional radial progress Canvas ring
                    ZStack {
                        Canvas { ctx, size in
                            let center = CGPoint(x: size.width / 2, y: size.height / 2)
                            let radius = min(size.width, size.height) / 2 - 8
                            let lineW: CGFloat = 9

                            var track = Path()
                            track.addArc(center: center, radius: radius, startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false)
                            ctx.stroke(track, with: .color(Color.primary.opacity(0.08)), style: StrokeStyle(lineWidth: lineW, lineCap: .round))

                            // Functional tick markers around dial (12 ticks)
                            for t in 0..<12 {
                                let angle = (Double(t) / 12.0) * 2.0 * .pi - .pi / 2.0
                                let innerR = radius - 10
                                let outerR = radius - 6
                                var tick = Path()
                                tick.move(to: CGPoint(x: center.x + cos(angle) * innerR, y: center.y + sin(angle) * innerR))
                                tick.addLine(to: CGPoint(x: center.x + cos(angle) * outerR, y: center.y + sin(angle) * outerR))
                                ctx.stroke(tick, with: .color(Color.primary.opacity(0.14)), lineWidth: 1.5)
                            }

                            let progress = store.pomodoroProgress
                            if progress > 0.005 {
                                let sweep = max(4.0, 360.0 * progress)
                                let ringColor = store.focusPhase == .onBreak ? FlagshipPalette.cyan : FlagshipPalette.primary
                                var arc = Path()
                                arc.addArc(center: center, radius: radius, startAngle: .degrees(-90), endAngle: .degrees(-90 + sweep), clockwise: false)
                                ctx.stroke(
                                    arc,
                                    with: .linearGradient(
                                        Gradient(colors: [ringColor.opacity(0.75), ringColor]),
                                        startPoint: CGPoint(x: 0, y: 0),
                                        endPoint: CGPoint(x: size.width, y: size.height)
                                    ),
                                    style: StrokeStyle(lineWidth: lineW, lineCap: .round)
                                )
                            }
                        }
                        .frame(width: 118, height: 118)

                        VStack(spacing: 2) {
                            Text(store.formattedRemainingTime)
                                .font(.system(size: 22, weight: .bold, design: .monospaced).monospacedDigit())
                                .foregroundStyle(M.ink)
                            Text("\(store.focusDurationMinutes)m")
                                .font(M.Fonts.caption.monospacedDigit())
                                .foregroundStyle(M.sub)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        // Duration Presets
                        HStack(spacing: 6) {
                            ForEach([25, 50, 90], id: \.self) { mins in
                                let active = store.focusDurationMinutes == mins
                                Button {
                                    store.selectFocusPreset(minutes: mins)
                                } label: {
                                    Text("\(mins)m")
                                        .font(M.Fonts.metric)
                                        .fontWeight(active ? .bold : .medium)
                                        .foregroundStyle(active ? M.selectedInk : M.sub)
                                        .padding(.horizontal, 10)
                                        .frame(height: 26)
                                        .background(active ? M.selectedRow : M.over, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        // Primary transport controls
                        HStack(spacing: 8) {
                            if store.focusPhase == .focusing || store.focusPhase == .onBreak {
                                Primary(
                                    title: L10n.t("meeting.focus.pause", lang: lang),
                                    icon: "pause.fill"
                                ) { store.pausePomodoro() }
                            } else {
                                Primary(
                                    title: store.focusPhase == .paused
                                        ? L10n.t("meeting.focus.resume", lang: lang)
                                        : L10n.t("meeting.focus.start", lang: lang),
                                    icon: "play.fill"
                                ) { store.startPomodoro(appState: appState) }
                            }

                            Tool("checkmark", L10n.t("meeting.focus.finish_reflect", lang: lang), side: 32) {
                                store.completeSessionNow()
                            }

                            Tool("arrow.counterclockwise", L10n.t("meeting.focus.reset", lang: lang), side: 32) {
                                store.resetPomodoro()
                            }
                        }

                        // Distraction Shield Apps
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(L10n.t("meeting.focus.distraction_title", lang: lang))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                                Spacer()
                                Button {
                                    let hidden = store.hideEnabledDistractionApps()
                                    appState.showToast(
                                        hidden > 0
                                            ? L10n.tf("meeting.toast.hidden_apps", lang: lang, hidden)
                                            : L10n.t("meeting.toast.no_running_apps", lang: lang)
                                    )
                                } label: {
                                    Text(L10n.t("meeting.focus.hide_now", lang: lang))
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.accent)
                                }
                                .buttonStyle(.plain)
                            }

                            FlowChipLayout(spacing: 5, rowSpacing: 5) {
                                ForEach(store.distractionApps) { app in
                                    Button {
                                        store.toggleDistractionApp(bundleID: app.bundleID)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Glyph(app.enabled ? "eye.slash.fill" : "eye", 10)
                                            Text(app.displayName)
                                                .font(M.Fonts.caption)
                                        }
                                        .foregroundStyle(app.enabled ? M.selectedInk : M.sub)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(app.enabled ? M.selectedRow : M.over, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // 1-Line Reflection Composer (after completing session)
                if store.focusPhase == .awaitingReflection {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.t("meeting.focus.reflection_prompt", lang: lang))
                            .font(M.Fonts.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(M.ok)

                        FlowChipLayout(spacing: 5, rowSpacing: 5) {
                            ForEach(categories, id: \.self) { cat in
                                Button {
                                    selectedCategory = cat
                                } label: {
                                    Text(cat)
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(selectedCategory == cat ? M.selectedInk : M.sub)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(selectedCategory == cat ? M.selectedRow : M.over, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        HStack(spacing: 8) {
                            Field(
                                hint: L10n.t("meeting.focus.reflection_hint", lang: lang),
                                value: $reflectionText,
                                icon: "text.quote"
                            )
                            Primary(title: L10n.t("meeting.focus.save", lang: lang), icon: "checkmark") {
                                store.saveReflection(category: selectedCategory, note: reflectionText)
                                reflectionText = ""
                                appState.showToast(L10n.t("meeting.toast.session_saved", lang: lang))
                            }
                        }
                    }
                    .padding(11)
                    .background(M.ok.opacity(0.08), in: M.shape(12))
                }
            }
        }
    }

    // MARK: - On-Device 0-MB DSP Soundscape Mixer

    private var soundscapeMixerCard: some View {
        FlagshipSectionCard(
            title: L10n.t("meeting.sound.card_title", lang: lang),
            icon: "waveform.circle.fill",
            tint: FlagshipPalette.indigo,
            headerTrailing: {
                HStack(spacing: 6) {
                    StatusPill(label: "0 MB DSP", icon: "cpu", tone: .neutral)
                    Button {
                        store.toggleSoundscape()
                    } label: {
                        HStack(spacing: 5) {
                            Glyph(store.soundscapePlaying ? "stop.fill" : "play.fill", 10.5)
                            Text(store.soundscapePlaying ? L10n.t("meeting.sound.fade_out", lang: lang) : L10n.t("meeting.sound.play", lang: lang))
                                .font(M.Fonts.small)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(store.soundscapePlaying ? FlagshipPalette.rose : M.primaryFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        ) {
            VStack(alignment: .leading, spacing: 10) {
                // Live Functional DSP Waveform Canvas
                TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !store.soundscapePlaying)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    Canvas { ctx, size in
                        let midY = size.height / 2
                        let activeAmp = store.soundscapePlaying ? max(0.15, store.soundscapeConfig.masterVolume) : 0.08

                        let layers: [(gain: Double, freq: Double, speed: Double, color: Color)] = [
                            (store.soundscapeConfig.brownGain, 2.2, 1.1, FlagshipPalette.primary),
                            (store.soundscapeConfig.rainGain, 5.5, 2.4, FlagshipPalette.cyan),
                            (store.soundscapeConfig.binauralGain, store.soundscapeConfig.binauralMode == .gamma40 ? 9.0 : 3.6, 3.0, FlagshipPalette.indigo)
                        ]

                        for layer in layers where layer.gain > 0.02 {
                            var path = Path()
                            let steps = 64
                            for i in 0...steps {
                                let frac = Double(i) / Double(steps)
                                let x = frac * size.width
                                let env = sin(frac * .pi)
                                let y = midY + sin(frac * .pi * 2.0 * layer.freq + t * layer.speed) * (size.height * 0.36) * layer.gain * activeAmp * env
                                if i == 0 {
                                    path.move(to: CGPoint(x: x, y: y))
                                } else {
                                    path.addLine(to: CGPoint(x: x, y: y))
                                }
                            }
                            ctx.stroke(path, with: .color(layer.color.opacity(store.soundscapePlaying ? 0.85 : 0.35)), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
                        }
                    }
                    .frame(height: 46)
                    .background(M.over, in: M.shape(11))
                }

                // Built-in Presets
                FlowChipLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(SoundscapePreset.builtIn) { preset in
                        let isCurrent = store.soundscapeConfig == preset.config
                        Button {
                            store.applySoundscapePreset(preset)
                        } label: {
                            HStack(spacing: 4) {
                                Glyph(preset.iconSymbol, 10.5)
                                Text(MeetingL10n.presetName(preset, lang: lang))
                                    .font(M.Fonts.caption)
                            }
                            .foregroundStyle(isCurrent ? M.selectedInk : M.sub)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(isCurrent ? M.selectedRow : M.over, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Master Volume
                FlagshipSliderRow(
                    icon: "speaker.wave.2.fill",
                    tint: FlagshipPalette.primary,
                    title: L10n.t("meeting.sound.master_volume", lang: lang),
                    valueLabel: "\(Int((store.soundscapeConfig.masterVolume * 100).rounded()))%",
                    value: Binding(
                        get: { store.soundscapeConfig.masterVolume * 100.0 },
                        set: { store.updateMasterVolume($0 / 100.0) }
                    ),
                    range: 0...100
                )

                // 5 Real-time DSP Layers
                VStack(spacing: 6) {
                    ForEach(SoundscapeLayerKind.allCases) { layer in
                        let val = store.soundscapeConfig.gain(for: layer) * 100.0
                        FlagshipSliderRow(
                            icon: layer.iconSymbol,
                            tint: layerTint(layer),
                            title: layer == .binaural
                                ? MeetingL10n.binauralLabel(store.soundscapeConfig.binauralMode, lang: lang)
                                : MeetingL10n.layerTitle(layer, lang: lang),
                            valueLabel: "\(Int(val.rounded()))%",
                            value: Binding(
                                get: { store.soundscapeConfig.gain(for: layer) * 100.0 },
                                set: { store.updateLayerGain($0 / 100.0, for: layer) }
                            ),
                            range: 0...100
                        )
                    }
                }

                // Binaural Beat Frequency Mode Selector
                HStack(spacing: 10) {
                    Text(L10n.t("meeting.sound.binaural_mode", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    Spacer()
                    ModivSegmentedControl(
                        items: BinauralMode.allCases,
                        selection: Binding(
                            get: { store.soundscapeConfig.binauralMode },
                            set: { store.updateBinauralMode($0) }
                        )
                    ) { mode in
                        mode == .gamma40 ? "40Hz Gamma" : "10Hz Alpha"
                    }
                }

                // Auto Fade Rules
                VStack(spacing: 8) {
                    FlagshipToggleRow(
                        icon: "play.circle",
                        tint: FlagshipPalette.primary,
                        title: L10n.t("meeting.sound.auto_play_focus", lang: lang),
                        isOn: Binding(
                            get: { store.autoFadeInOnFocus },
                            set: { store.setAutoFadeInOnFocus($0) }
                        )
                    )
                    FlagshipToggleRow(
                        icon: "video.slash",
                        tint: FlagshipPalette.cyan,
                        title: L10n.t("meeting.sound.auto_mute_call", lang: lang),
                        isOn: Binding(
                            get: { store.autoFadeOutOnJoin },
                            set: { store.setAutoFadeOutOnJoin($0) }
                        )
                    )
                }
            }
        }
    }

    // MARK: - Weekly Focus Heatmap (Non-Green Cobalt/Indigo Scale)

    private var weeklyHeatmapCard: some View {
        let total7d = store.heatmapDays.suffix(7).reduce(0) { $0 + $1.totalMinutes }
        let total28d = store.heatmapDays.reduce(0) { $0 + $1.totalMinutes }
        let cols = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 5), count: 7)

        return FlagshipSectionCard(
            title: L10n.t("meeting.focus.heatmap_title", lang: lang),
            icon: "chart.bar.xaxis",
            tint: FlagshipPalette.secondary,
            headerTrailing: {
                Text(L10n.tf("meeting.focus.heatmap_summary", lang: lang, total7d, total28d))
                    .font(M.Fonts.metric)
                    .foregroundStyle(M.sub)
            }
        ) {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: cols, spacing: 5) {
                    ForEach(store.heatmapDays) { day in
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(heatmapColor(level: day.level))
                            .frame(height: 22)
                            .overlay {
                                if day.totalMinutes > 0 {
                                    Text("\(day.totalMinutes)")
                                        .font(M.Fonts.mono(9.5))
                                        .foregroundStyle(day.level >= 3 ? Color.white : M.ink)
                                }
                            }
                            .help("\(day.id): \(day.totalMinutes)m (\(day.sessionCount))")
                    }
                }

                if !store.recentSessions.isEmpty {
                    VStack(spacing: 5) {
                        ForEach(store.recentSessions.prefix(3)) { rec in
                            HStack(spacing: 8) {
                                StatusPill(label: rec.category, tone: .accent)
                                Text(rec.reflection.isEmpty ? L10n.t("meeting.focus.no_reflection", lang: lang) : rec.reflection)
                                    .font(M.Fonts.label)
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(rec.durationMinutes)m")
                                    .font(M.Fonts.metric)
                                    .foregroundStyle(M.sub)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(M.over, in: M.shape(9))
                        }
                    }
                }
            }
        }
    }

    private var phaseLabel: String {
        switch store.focusPhase {
        case .idle: return L10n.t("meeting.focus.phase.idle", lang: lang)
        case .focusing: return L10n.t("meeting.focus.phase.focusing", lang: lang)
        case .paused: return L10n.t("meeting.focus.phase.paused", lang: lang)
        case .onBreak: return L10n.t("meeting.focus.phase.on_break", lang: lang)
        case .awaitingReflection: return L10n.t("meeting.focus.phase.reflect", lang: lang)
        }
    }

    private func layerTint(_ layer: SoundscapeLayerKind) -> Color {
        switch layer {
        case .brownNoise: return FlagshipPalette.primary
        case .pinkNoise: return FlagshipPalette.rose
        case .whiteNoise: return FlagshipPalette.secondary
        case .rain: return FlagshipPalette.cyan
        case .binaural: return FlagshipPalette.indigo
        }
    }

    private func heatmapColor(level: Int) -> Color {
        switch level {
        case 0: return M.over
        case 1: return FlagshipPalette.primary.opacity(0.24)
        case 2: return FlagshipPalette.primary.opacity(0.48)
        case 3: return FlagshipPalette.indigo.opacity(0.76)
        default: return FlagshipPalette.primary
        }
    }
}
