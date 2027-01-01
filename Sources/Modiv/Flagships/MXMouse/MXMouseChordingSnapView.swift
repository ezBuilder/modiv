import ModivBrokers
import ModivCore
import SwiftUI

struct MXMouseChordingCardView: View {
    let lang: ResolvedLanguage
    @State private var chordingSettings: MXMouseChordingSettings = MXChordingController.shared.currentSettings()

    var body: some View {
        FlagshipSectionCard(
            title: L10n.t("mxmouse.chord.card_title", lang: lang),
            icon: "rectangle.on.rectangle.angled",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: Binding(
                    get: { chordingSettings.chordingEnabled },
                    set: { enabled in
                        MXChordingController.shared.updateSettings { $0.chordingEnabled = enabled }
                        chordingSettings = MXChordingController.shared.currentSettings()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("mxmouse.chord.enable_title", lang: lang))
                            .font(M.Fonts.body.weight(.semibold))
                            .foregroundStyle(M.ink)
                        Text(L10n.t("mxmouse.chord.enable_subtitle", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                    }
                }
                .toggleStyle(.switch)

                if chordingSettings.chordingEnabled {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(L10n.t("mxmouse.chord.window_ms", lang: lang))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                            Spacer()
                            Text(verbatim: "\(chordingSettings.chordWindowMs) ms")
                                .font(M.Fonts.mono(11))
                                .foregroundStyle(M.ink)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(chordingSettings.chordWindowMs) },
                                set: { v in
                                    let clamped = MXChordStateMachine.clampedWindowMs(Int(v.rounded()))
                                    MXChordingController.shared.updateSettings { $0.chordWindowMs = clamped }
                                    chordingSettings = MXChordingController.shared.currentSettings()
                                }
                            ),
                            in: 50...500,
                            step: 10
                        )
                        .tint(M.accent)
                    }

                    Text(L10n.t("mxmouse.chord.pairs_title", lang: lang))
                        .font(M.Fonts.caption.weight(.semibold))
                        .foregroundStyle(M.sub)

                    VStack(spacing: 8) {
                        ForEach(chordingSettings.chordBindings) { binding in
                            HStack(spacing: 10) {
                                Toggle(isOn: Binding(
                                    get: { binding.enabled },
                                    set: { isOn in
                                        let targetID = binding.id
                                        MXChordingController.shared.updateSettings { cfg in
                                            if let idx = cfg.chordBindings.firstIndex(where: { $0.id == targetID }) {
                                                cfg.chordBindings[idx].enabled = isOn
                                            }
                                        }
                                        chordingSettings = MXChordingController.shared.currentSettings()
                                    }
                                )) {
                                    EmptyView()
                                }
                                .labelsHidden()
                                .toggleStyle(.switch)

                                Text(verbatim: "\(L10n.t(binding.primary.localizationKey, lang: lang)) + \(L10n.t(binding.secondary.localizationKey, lang: lang))")
                                    .font(M.Fonts.caption.weight(.semibold))
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)

                                Spacer(minLength: 8)

                                Picker(selection: Binding(
                                    get: { binding.action },
                                    set: { newAction in
                                        let targetID = binding.id
                                        MXChordingController.shared.updateSettings { cfg in
                                            if let idx = cfg.chordBindings.firstIndex(where: { $0.id == targetID }) {
                                                cfg.chordBindings[idx].action = newAction
                                            }
                                        }
                                        chordingSettings = MXChordingController.shared.currentSettings()
                                    }
                                )) {
                                    ForEach(MXButtonAction.allCases) { act in
                                        Text(act.localizedTitle(lang: lang)).tag(act)
                                    }
                                } label: {
                                    EmptyView()
                                }
                                .labelsHidden()
                                .frame(maxWidth: 180)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
        .onAppear {
            chordingSettings = MXChordingController.shared.currentSettings()
        }
    }
}

struct MXMouseCursorSnapCardView: View {
    let lang: ResolvedLanguage
    @State private var chordingSettings: MXMouseChordingSettings = MXChordingController.shared.currentSettings()

    var body: some View {
        FlagshipSectionCard(
            title: L10n.t("mxmouse.snap.card_title", lang: lang),
            icon: "scope",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: Binding(
                    get: { chordingSettings.cursorSnappingEnabled },
                    set: { enabled in
                        MXChordingController.shared.updateSettings { $0.cursorSnappingEnabled = enabled }
                        chordingSettings = MXChordingController.shared.currentSettings()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("mxmouse.snap.enable_title", lang: lang))
                            .font(M.Fonts.body.weight(.semibold))
                            .foregroundStyle(M.ink)
                        Text(L10n.t("mxmouse.snap.enable_subtitle", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                    }
                }
                .toggleStyle(.switch)

                if chordingSettings.cursorSnappingEnabled {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(L10n.t("mxmouse.snap.cooldown_ms", lang: lang))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                            Spacer()
                            Text(verbatim: "\(chordingSettings.cursorSnapCooldownMs) ms")
                                .font(M.Fonts.mono(11))
                                .foregroundStyle(M.ink)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(chordingSettings.cursorSnapCooldownMs) },
                                set: { v in
                                    let clamped = max(100, min(3000, Int(v.rounded())))
                                    MXChordingController.shared.updateSettings { $0.cursorSnapCooldownMs = clamped }
                                    chordingSettings = MXChordingController.shared.currentSettings()
                                }
                            ),
                            in: 100...3000,
                            step: 50
                        )
                        .tint(M.accent)
                    }
                }

                HStack(alignment: .top, spacing: 8) {
                    Glyph("hand.raised.slash", 12)
                        .foregroundStyle(M.sub)
                    Text(L10n.t("mxmouse.snap.no_autoclick_note", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                }
            }
        }
        .onAppear {
            chordingSettings = MXChordingController.shared.currentSettings()
        }
    }
}
