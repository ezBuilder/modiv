import ModivBrokers
import ModivCore
import SwiftUI

extension EQPreset {
    func localizedTitle(lang: ResolvedLanguage) -> String {
        switch self {
        case .flat: return L10n.t("audio.eq.preset.flat", lang: lang)
        case .vocalClarity: return L10n.t("audio.eq.preset.vocal_clarity", lang: lang)
        case .bassBoost: return L10n.t("audio.eq.preset.bass_boost", lang: lang)
        case .lateNight: return L10n.t("audio.eq.preset.late_night", lang: lang)
        case .airPodsPro: return L10n.t("audio.eq.preset.airpods_pro", lang: lang)
        case .studioReference: return L10n.t("audio.eq.preset.studio_reference", lang: lang)
        case .custom: return L10n.t("audio.eq.preset.custom", lang: lang)
        }
    }
}

/// Flagship #7 Quick Configs & Auto-Apply on Device Connect tab.
struct AudioQuickConfigsTabView: View {
    let lang: ResolvedLanguage
    let availableWidth: CGFloat
    let devices: [AudioDeviceInfo]
    let quickConfigs: [AudioQuickConfig]
    let lastPreApplyState: AudioSystemState?
    let lastApplyReport: AudioQuickConfigApplyReport?
    @Binding var autoApplyConfig: AudioAutoApplyConfig

    let onSaveConfig: (String) -> Void
    let onApplyConfig: (AudioQuickConfig) -> Void
    let onOverwriteConfig: (AudioQuickConfig) -> Void
    let onDeleteConfig: (UUID) -> Void
    let onRevertLast: () -> Void
    let onDismissReport: () -> Void
    let onAutoApplyChanged: (AudioAutoApplyConfig) -> Void

    @State private var newConfigName: String = ""
    @State private var selectedTriggerDeviceUID: String = ""
    @State private var selectedRuleConfigID: UUID?

    private var uniqueDevices: [AudioDeviceInfo] {
        var seen = Set<String>()
        return devices.filter { seen.insert($0.uid).inserted }
    }

    private var volumeCapPercentBinding: Binding<Double> {
        Binding(
            get: { Double((autoApplyConfig.clampedVolumeCap * 100).rounded()) },
            set: { next in
                var updated = autoApplyConfig
                updated.maxOutputVolumeCap = Float(min(100, max(20, next)) / 100.0)
                autoApplyConfig = updated
                onAutoApplyChanged(updated)
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            quickConfigsCard
            autoApplyCard
        }
        .onAppear {
            syncPickerDefaults()
        }
        .onChange(of: quickConfigs.count) { _, _ in
            syncPickerDefaults()
        }
        .onChange(of: devices.count) { _, _ in
            syncPickerDefaults()
        }
    }

    // MARK: - Quick Configs Section

    private var quickConfigsCard: some View {
        FlagshipSectionCard(
            title: L10n.t("audio.configs.title", lang: lang),
            icon: "square.stack.3d.up.fill",
            tint: FlagshipPalette.primary,
            headerTrailing: {
                if lastPreApplyState != nil {
                    Action(
                        "arrow.uturn.backward",
                        L10n.t("audio.configs.revert", lang: lang),
                        kind: .soft
                    ) {
                        onRevertLast()
                    }
                }
            }
        ) {
            Text(L10n.t("audio.configs.subtitle", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                TextField(L10n.t("audio.configs.name_placeholder", lang: lang), text: $newConfigName)
                    .textFieldStyle(.plain)
                    .font(M.Fonts.label)
                    .foregroundStyle(M.ink)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(M.over, in: M.shape(9))
                    .onSubmit {
                        commitNewConfig()
                    }

                Action(
                    "plus.circle.fill",
                    L10n.t("audio.configs.save_current", lang: lang),
                    kind: .primary
                ) {
                    commitNewConfig()
                }
                .disabled(newConfigName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let report = lastApplyReport {
                applyReportBanner(report)
            }

            if quickConfigs.isEmpty {
                FlagshipEmptyState(
                    icon: "slider.horizontal.below.square.and.square.filled",
                    title: L10n.t("audio.configs.empty_title", lang: lang),
                    subtitle: L10n.t("audio.configs.empty_subtitle", lang: lang)
                )
            } else {
                VStack(spacing: 8) {
                    ForEach(quickConfigs) { config in
                        quickConfigRow(config)
                    }
                }
            }
        }
    }

    private func applyReportBanner(_ report: AudioQuickConfigApplyReport) -> some View {
        let accent: Color
        let icon: String
        let title: String
        switch report.status {
        case .applied:
            accent = FlagshipPalette.primary
            icon = "checkmark.circle.fill"
            title = L10n.tf("audio.configs.applied_title", lang: lang, report.configName)
        case .appliedWithSkips:
            accent = FlagshipPalette.amber
            icon = "exclamationmark.triangle.fill"
            title = L10n.tf("audio.configs.applied_with_skips_title", lang: lang, report.configName, report.skippedItems.count)
        case .rolledBack:
            accent = M.danger
            icon = "arrow.uturn.backward.circle.fill"
            title = L10n.tf("audio.configs.rolled_back_title", lang: lang, report.failedStep ?? "-")
        }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Glyph(icon, 13)
                    .foregroundStyle(accent)
                Text(title)
                    .font(M.Fonts.label)
                    .foregroundStyle(M.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Tool("xmark", L10n.t("audio.configs.dismiss", lang: lang), side: 22) {
                    onDismissReport()
                }
            }

            if let cappedFrom = report.volumeCappedFrom, let applied = report.appliedOutputVolume {
                let fromPct = Int((cappedFrom * 100).rounded())
                let toPct = Int((applied * 100).rounded())
                Text(L10n.tf("audio.configs.volume_capped", lang: lang, fromPct, toPct))
                    .font(M.Fonts.caption)
                    .foregroundStyle(FlagshipPalette.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !report.skippedItems.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(report.skippedItems) { item in
                        Text("• \(skippedLabel(for: item))")
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(10)
        .background(accent.opacity(0.10), in: M.shape(11))
    }

    private func skippedLabel(for item: AudioQuickConfigSkippedItem) -> String {
        switch item.reason {
        case .missingOutputDevice:
            return L10n.tf("audio.configs.skip_missing_output", lang: lang, item.label)
        case .missingInputDevice:
            return L10n.tf("audio.configs.skip_missing_input", lang: lang, item.label)
        case .missingAppRoutingDevice:
            return L10n.tf("audio.configs.skip_missing_app_route", lang: lang, item.label)
        }
    }

    private func quickConfigRow(_ config: AudioQuickConfig) -> some View {
        let outSummary: String = {
            let name = config.outputDeviceName ?? config.outputDeviceUID ?? L10n.t("audio.mixer.default_short", lang: lang)
            if let vol = config.outputVolume {
                return "\(name) \(Int((vol * 100).rounded()))%"
            }
            return name
        }()
        let inSummary = config.inputDeviceName ?? config.inputDeviceUID

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(config.name)
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    FlowChipLayout(spacing: 6, rowSpacing: 4) {
                        StatusPill(label: outSummary, icon: "speaker.wave.2", tone: .neutral)
                        if let inSummary, !inSummary.isEmpty {
                            StatusPill(label: inSummary, icon: "mic", tone: .neutral)
                        }
                        if !config.appMixRules.isEmpty {
                            StatusPill(
                                label: L10n.tf("audio.configs.app_rules_count", lang: lang, config.appMixRules.count),
                                icon: "dial.medium",
                                tone: .accent
                            )
                        }
                        StatusPill(
                            label: config.eq.preset.localizedTitle(lang: lang),
                            icon: "waveform.path",
                            tone: config.eq.enabled ? .accent : .neutral
                        )
                    }
                }
                Spacer(minLength: 6)
                Action("play.fill", L10n.t("audio.configs.apply", lang: lang), kind: .primary) {
                    onApplyConfig(config)
                }
                Action("arrow.triangle.2.circlepath", L10n.t("audio.configs.overwrite", lang: lang), kind: .soft) {
                    onOverwriteConfig(config)
                }
                Tool("trash", L10n.t("audio.configs.delete", lang: lang), side: 26) {
                    onDeleteConfig(config.id)
                }
            }
        }
        .padding(11)
        .background(M.over, in: M.shape(12))
    }

    // MARK: - Auto-Apply on Device Connect Section

    private var autoApplyCard: some View {
        FlagshipSectionCard(
            title: L10n.t("audio.auto_apply.title", lang: lang),
            icon: "bolt.horizontal.circle.fill",
            tint: FlagshipPalette.secondary,
            headerTrailing: {
                StatusPill(
                    label: L10n.t(autoApplyConfig.enabled ? "audio.auto_apply.status_on" : "audio.auto_apply.status_off", lang: lang),
                    icon: "bolt.horizontal.circle",
                    tone: autoApplyConfig.enabled ? .ok : .neutral
                )
            }
        ) {
            FlagshipToggleRow(
                icon: "cable.connector.horizontal",
                tint: FlagshipPalette.secondary,
                title: L10n.t("audio.auto_apply.toggle_title", lang: lang),
                subtitle: L10n.t("audio.auto_apply.toggle_subtitle", lang: lang),
                isOn: Binding(
                    get: { autoApplyConfig.enabled },
                    set: { next in
                        var updated = autoApplyConfig
                        updated.enabled = next
                        autoApplyConfig = updated
                        onAutoApplyChanged(updated)
                    }
                )
            )

            FlagshipSliderRow(
                icon: "speaker.badge.exclamationmark",
                tint: FlagshipPalette.amber,
                title: L10n.t("audio.auto_apply.volume_cap", lang: lang),
                valueLabel: "\(Int((autoApplyConfig.clampedVolumeCap * 100).rounded()))%",
                value: volumeCapPercentBinding,
                range: 20...100,
                step: 5
            )

            if availableWidth < 680 {
                VStack(alignment: .leading, spacing: 8) {
                    debounceSelector
                    graceSelector
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    debounceSelector
                    Spacer(minLength: 8)
                    graceSelector
                }
            }

            if !quickConfigs.isEmpty && !uniqueDevices.isEmpty {
                ruleBuilderRow
            }

            if autoApplyConfig.rules.isEmpty {
                Text(L10n.t("audio.auto_apply.empty_rules", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            } else {
                VStack(spacing: 7) {
                    ForEach(Array(autoApplyConfig.rules.enumerated()), id: \.element.id) { idx, rule in
                        autoApplyRuleRow(rule: rule, index: idx)
                    }
                }
            }
        }
    }

    private var debounceSelector: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.t("audio.auto_apply.debounce", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
            HStack(spacing: 5) {
                ForEach([1.0, 2.0, 3.0, 5.0], id: \.self) { sec in
                    let selected = abs(autoApplyConfig.debounceSeconds - sec) < 0.05
                    Action("", "\(Int(sec))s", kind: selected ? .selected : .soft) {
                        var updated = autoApplyConfig
                        updated.debounceSeconds = sec
                        autoApplyConfig = updated
                        onAutoApplyChanged(updated)
                    }
                }
            }
        }
    }

    private var graceSelector: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.t("audio.auto_apply.manual_grace", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
            HStack(spacing: 5) {
                ForEach([15.0, 30.0, 60.0, 120.0], id: \.self) { sec in
                    let selected = abs(autoApplyConfig.manualOverrideGraceSeconds - sec) < 0.05
                    Action("", "\(Int(sec))s", kind: selected ? .selected : .soft) {
                        var updated = autoApplyConfig
                        updated.manualOverrideGraceSeconds = sec
                        autoApplyConfig = updated
                        onAutoApplyChanged(updated)
                    }
                }
            }
        }
    }

    private var ruleBuilderRow: some View {
        let selectedDevice = uniqueDevices.first(where: { $0.uid == selectedTriggerDeviceUID }) ?? uniqueDevices.first
        let selectedConfig = quickConfigs.first(where: { $0.id == selectedRuleConfigID }) ?? quickConfigs.first

        return HStack(spacing: 8) {
            Menu {
                ForEach(uniqueDevices) { dev in
                    Button(dev.name) {
                        selectedTriggerDeviceUID = dev.uid
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Glyph("hifispeaker", 11)
                    Text(selectedDevice?.name ?? L10n.t("audio.auto_apply.select_device", lang: lang))
                        .font(M.Fonts.caption)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(M.over, in: M.shape(8))
                .foregroundStyle(M.ink)
            }
            .menuStyle(.borderlessButton)

            Glyph("arrow.right", 11)
                .foregroundStyle(M.sub)

            Menu {
                ForEach(quickConfigs) { cfg in
                    Button(cfg.name) {
                        selectedRuleConfigID = cfg.id
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Glyph("square.stack.3d.up", 11)
                    Text(selectedConfig?.name ?? L10n.t("audio.auto_apply.select_config", lang: lang))
                        .font(M.Fonts.caption)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(M.over, in: M.shape(8))
                .foregroundStyle(M.ink)
            }
            .menuStyle(.borderlessButton)

            Spacer(minLength: 4)

            Action("plus", L10n.t("audio.auto_apply.add_rule", lang: lang), kind: .selected) {
                guard let dev = selectedDevice, let cfg = selectedConfig else { return }
                var updated = autoApplyConfig
                updated.rules.removeAll { $0.triggerDeviceUID == dev.uid }
                updated.rules.append(
                    AudioAutoApplyRule(
                        triggerDeviceUID: dev.uid,
                        triggerDeviceName: dev.name,
                        configID: cfg.id,
                        enabled: true
                    )
                )
                autoApplyConfig = updated
                onAutoApplyChanged(updated)
            }
        }
        .padding(.top, 2)
    }

    private func autoApplyRuleRow(rule: AudioAutoApplyRule, index: Int) -> some View {
        let targetName = quickConfigs.first(where: { $0.id == rule.configID })?.name ?? "-"
        return HStack(spacing: 9) {
            Glyph("cable.connector", 12)
                .foregroundStyle(rule.enabled ? FlagshipPalette.secondary : M.quiet)
            Text(rule.triggerDeviceName)
                .font(M.Fonts.label)
                .foregroundStyle(rule.enabled ? M.ink : M.quiet)
                .lineLimit(1)
            Glyph("arrow.right", 10)
                .foregroundStyle(M.sub)
            StatusPill(label: targetName, icon: "square.stack.3d.up", tone: rule.enabled ? .accent : .neutral)
            Spacer(minLength: 4)
            Button {
                var updated = autoApplyConfig
                if index < updated.rules.count {
                    updated.rules[index].enabled.toggle()
                    autoApplyConfig = updated
                    onAutoApplyChanged(updated)
                }
            } label: {
                ModivSwitch(isOn: rule.enabled)
            }
            .buttonStyle(.plain)
            Tool("trash", L10n.t("audio.configs.delete", lang: lang), side: 24) {
                var updated = autoApplyConfig
                updated.rules.removeAll { $0.id == rule.id }
                autoApplyConfig = updated
                onAutoApplyChanged(updated)
            }
        }
        .padding(10)
        .background(M.over, in: M.shape(11))
    }

    // MARK: - Helpers

    private func commitNewConfig() {
        let trimmed = newConfigName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSaveConfig(trimmed)
        newConfigName = ""
    }

    private func syncPickerDefaults() {
        if selectedTriggerDeviceUID.isEmpty || !uniqueDevices.contains(where: { $0.uid == selectedTriggerDeviceUID }) {
            selectedTriggerDeviceUID = uniqueDevices.first?.uid ?? ""
        }
        if selectedRuleConfigID == nil || !quickConfigs.contains(where: { $0.id == selectedRuleConfigID }) {
            selectedRuleConfigID = quickConfigs.first?.id
        }
    }
}
