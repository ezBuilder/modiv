import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - History Range Selector Bar

struct StatsHistoryRangeBar: View {
    @Binding var selection: StatsHistoryRange
    let pointCount: Int
    let lang: ResolvedLanguage

    var body: some View {
        HStack(spacing: 8) {
            FlagshipTabBar(items: StatsHistoryRange.allCases, selection: $selection) { range in
                switch range {
                case .live: return L10n.t("stats.history.range_live", lang: lang)
                case .oneHour: return L10n.t("stats.history.range_1h", lang: lang)
                case .twentyFourHours: return L10n.t("stats.history.range_24h", lang: lang)
                }
            }

            Spacer(minLength: 4)

            Text(L10n.tf("stats.history.points_caption", lang: lang, pointCount))
                .font(M.Fonts.caption.monospacedDigit())
                .foregroundStyle(M.quiet)
                .lineLimit(1)
        }
    }
}

// MARK: - Active Threshold Alert Banner

struct StatsActiveAlertBanner: View {
    let event: StatsAlertEvent
    let lang: ResolvedLanguage
    let onDismiss: () -> Void

    var body: some View {
        let metricLabel = StatsAlertMetricUI.label(for: event.metric, lang: lang)
        let comparator = event.metric.isLowerBound ? "<=" : ">="
        let detail = String(
            format: "%@ %.1f%@ (%@ %.0f%@, %.0fs)",
            metricLabel,
            event.value,
            event.metric.unitSymbol,
            comparator,
            event.threshold,
            event.metric.unitSymbol,
            event.sustainedSeconds
        )

        HStack(spacing: 12) {
            Glyph("bell.badge.fill", 16)
                .foregroundStyle(M.warn)
                .frame(width: 36, height: 36)
                .background(M.warn.opacity(0.16), in: M.shape(10))

            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("stats.alerts.banner_title", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Text(detail)
                    .font(M.Fonts.caption.monospacedDigit())
                    .foregroundStyle(M.sub)
                    .lineLimit(2)
            }

            Spacer(minLength: 6)

            Tool("xmark", L10n.t("stats.alerts.dismiss", lang: lang), side: 26) {
                onDismiss()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(M.warn.opacity(0.11), in: M.shape(16))
    }
}

// MARK: - Alerts & Menu Bar Tab

struct StatsAlertsAndMenuBarTab: View {
    @ObservedObject var viewModel: StatsViewModel
    let lang: ResolvedLanguage
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            menuBarConfigCard
            thresholdAlertsCard
            lowOverheadNoteBanner
        }
    }

    // MARK: - Menu Bar Layout & Live Preview

    private var menuBarConfigCard: some View {
        let sample = viewModel.snapshot.toTelemetrySample()

        return FlagshipSectionCard(
            title: L10n.t("stats.menubar.title", lang: lang),
            icon: "menubar.rectangle",
            tint: FlagshipPalette.indigo
        ) {
            Text(L10n.t("stats.menubar.subtitle", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
                .fixedSize(horizontal: false, vertical: true)

            // Instant Menu Bar Preview Strip
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(L10n.t("stats.menubar.preview_label", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.quiet)
                    Spacer()
                    Text(viewModel.menuBarPreviewSummary())
                        .font(M.Fonts.caption.monospaced())
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        let enabled = viewModel.menuBarConfig.enabledItems
                        if enabled.isEmpty {
                            Text(StatsMenuBarRenderer.numericText(for: .cpu, sample: sample))
                                .font(M.Fonts.metric)
                                .foregroundStyle(M.ink)
                        } else {
                            ForEach(enabled) { item in
                                menuBarPreviewChip(item: item, sample: sample)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(M.over, in: M.shape(10))
            }

            // Item Selection, Reorder, and Display Style Controls
            VStack(spacing: 6) {
                let items = viewModel.menuBarConfig.items
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                    menuBarConfigRow(
                        item: item,
                        canMoveUp: idx > 0,
                        canMoveDown: idx < items.count - 1
                    )
                }
            }
        }
    }

    private func menuBarPreviewChip(item: StatsMenuBarItemConfig, sample: StatsTelemetrySample) -> some View {
        let hist = viewModel.menuBarHistory(for: item.kind)
        let numeric = StatsMenuBarRenderer.numericText(for: item.kind, sample: sample)
        let tint = menuBarTint(for: item.kind)

        return HStack(spacing: 6) {
            if item.displayStyle == .numeric || item.displayStyle == .both {
                Text(numeric)
                    .font(M.Fonts.metric)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
            }
            if item.displayStyle == .miniGraph || item.displayStyle == .both {
                if item.displayStyle == .miniGraph {
                    Text(item.kind.shortPrefix)
                        .font(M.Fonts.caption.monospaced())
                        .foregroundStyle(M.sub)
                }
                StatsMiniBarPreview(
                    values: hist,
                    maxScale: item.kind.defaultMaxScale,
                    tint: tint
                )
                .frame(width: 34, height: 14)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(M.card, in: M.shape(7))
    }

    private func menuBarConfigRow(
        item: StatsMenuBarItemConfig,
        canMoveUp: Bool,
        canMoveDown: Bool
    ) -> some View {
        let title = menuBarItemTitle(item.kind)

        return HStack(spacing: 8) {
            Toggle(isOn: Binding(
                get: { item.enabled },
                set: { viewModel.toggleMenuBarItem(item.kind, enabled: $0) }
            )) {
                Text(title)
                    .font(M.Fonts.label)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
            }
            .toggleStyle(.checkbox)
            .frame(minWidth: 96, alignment: .leading)

            Spacer(minLength: 4)

            FlagshipTabBar(
                items: StatsMenuBarDisplayStyle.allCases,
                selection: Binding(
                    get: { item.displayStyle },
                    set: { viewModel.setMenuBarItemStyle(item.kind, style: $0) }
                )
            ) { style in
                switch style {
                case .numeric: return L10n.t("stats.menubar.style_numeric", lang: lang)
                case .miniGraph: return L10n.t("stats.menubar.style_graph", lang: lang)
                case .both: return L10n.t("stats.menubar.style_both", lang: lang)
                }
            }
            .opacity(item.enabled ? 1.0 : 0.45)

            HStack(spacing: 4) {
                Tool("chevron.up", L10n.t("stats.menubar.move_up", lang: lang), side: 24) {
                    viewModel.moveMenuBarItem(item.kind, offset: -1)
                }
                .disabled(!canMoveUp)
                .opacity(canMoveUp ? 1.0 : 0.35)

                Tool("chevron.down", L10n.t("stats.menubar.move_down", lang: lang), side: 24) {
                    viewModel.moveMenuBarItem(item.kind, offset: 1)
                }
                .disabled(!canMoveDown)
                .opacity(canMoveDown ? 1.0 : 0.35)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(M.over, in: M.shape(10))
    }

    // MARK: - Threshold Alerts Card

    private var thresholdAlertsCard: some View {
        let cfg = viewModel.alertConfig

        return FlagshipSectionCard(
            title: L10n.t("stats.alerts.title", lang: lang),
            icon: "bell.badge",
            tint: FlagshipPalette.amber,
            headerTrailing: {
                Button {
                    var next = cfg
                    next.enabled.toggle()
                    viewModel.updateAlertConfig(next)
                } label: {
                    ModivSwitch(isOn: cfg.enabled)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t("stats.alerts.title", lang: lang))
            }
        ) {
            Text(L10n.t("stats.alerts.subtitle", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
                .fixedSize(horizontal: false, vertical: true)

            // Global Alert Guards: Wake Grace & Quiet Hours
            let guardCols = Array(
                repeating: GridItem(.flexible(minimum: 0), spacing: 10),
                count: compact ? 1 : 2
            )
            LazyVGrid(columns: guardCols, spacing: 10) {
                HStack(spacing: 8) {
                    Glyph("moon.zzz", 13).foregroundStyle(FlagshipPalette.indigo)
                    Text(L10n.t("stats.alerts.wake_grace", lang: lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    Spacer()
                    Stepper(
                        value: Binding(
                            get: { Int(cfg.wakeGraceSeconds) },
                            set: { val in
                                var next = cfg
                                next.wakeGraceSeconds = TimeInterval(val)
                                viewModel.updateAlertConfig(next)
                            }
                        ),
                        in: 0...120,
                        step: 5
                    ) {
                        Text("\(Int(cfg.wakeGraceSeconds))s")
                            .font(M.Fonts.metric)
                            .foregroundStyle(M.sub)
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(M.over, in: M.shape(10))

                HStack(spacing: 8) {
                    Toggle(isOn: Binding(
                        get: { cfg.quietHours.enabled },
                        set: { enabled in
                            var next = cfg
                            next.quietHours.enabled = enabled
                            viewModel.updateAlertConfig(next)
                        }
                    )) {
                        Text(L10n.t("stats.alerts.quiet_hours", lang: lang))
                            .font(M.Fonts.label)
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
                    }
                    .toggleStyle(.checkbox)

                    Spacer(minLength: 4)

                    quietHourStepper(
                        label: L10n.t("stats.alerts.quiet_from", lang: lang),
                        minutes: cfg.quietHours.startMinutes
                    ) { newMinutes in
                        var next = cfg
                        next.quietHours.startMinutes = newMinutes
                        viewModel.updateAlertConfig(next)
                    }

                    quietHourStepper(
                        label: L10n.t("stats.alerts.quiet_to", lang: lang),
                        minutes: cfg.quietHours.endMinutes
                    ) { newMinutes in
                        var next = cfg
                        next.quietHours.endMinutes = newMinutes
                        viewModel.updateAlertConfig(next)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(M.over, in: M.shape(10))
            }

            // Per-Metric Alert Rules
            VStack(spacing: 8) {
                ForEach(cfg.rules) { rule in
                    alertRuleRow(rule: rule, masterEnabled: cfg.enabled)
                }
            }
        }
    }

    private func quietHourStepper(
        label: String,
        minutes: Int,
        onChange: @escaping (Int) -> Void
    ) -> some View {
        let hour = (minutes / 60) % 24
        return Stepper(
            value: Binding(
                get: { hour },
                set: { onChange(($0 % 24) * 60) }
            ),
            in: 0...23
        ) {
            Text("\(label) \(StatsQuietHours.formatMinutes(minutes))")
                .font(M.Fonts.caption.monospacedDigit())
                .foregroundStyle(M.sub)
                .lineLimit(1)
        }
    }

    private func alertRuleRow(rule: StatsAlertRule, masterEnabled: Bool) -> some View {
        let isTempUnavailable = (rule.metric == .temperature && viewModel.snapshot.powerThermal.cpuTempC == nil)
        let comparator = rule.metric.isLowerBound ? "<=" : ">="
        let releaseComparator = rule.metric.isLowerBound ? ">=" : "<="

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Toggle(isOn: Binding(
                    get: { rule.enabled },
                    set: { enabled in
                        var next = rule
                        next.enabled = enabled
                        viewModel.updateAlertRule(next)
                    }
                )) {
                    Text(StatsAlertMetricUI.label(for: rule.metric, lang: lang))
                        .font(M.Fonts.label)
                        .fontWeight(.medium)
                        .foregroundStyle(M.ink)
                }
                .toggleStyle(.checkbox)

                if isTempUnavailable {
                    StatusPill(
                        label: L10n.t("stats.alerts.unavailable_note", lang: lang),
                        tone: .neutral
                    )
                }

                Spacer(minLength: 4)

                Text("\(L10n.t("stats.alerts.release", lang: lang)) \(releaseComparator) \(Int(rule.releaseThreshold.rounded()))\(rule.metric.unitSymbol)")
                    .font(M.Fonts.caption.monospacedDigit())
                    .foregroundStyle(M.quiet)
                    .lineLimit(1)
            }

            HStack(spacing: 12) {
                Stepper(
                    value: Binding(
                        get: { rule.threshold },
                        set: { val in
                            var next = rule
                            next.threshold = val
                            viewModel.updateAlertRule(next)
                        }
                    ),
                    in: rule.metric.thresholdRange,
                    step: rule.metric == .network ? 5 : 1
                ) {
                    Text("\(L10n.t("stats.alerts.threshold", lang: lang)) \(comparator) \(Int(rule.threshold.rounded()))\(rule.metric.unitSymbol)")
                        .font(M.Fonts.caption.monospacedDigit())
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                }

                Stepper(
                    value: Binding(
                        get: { Int(rule.sustainSeconds) },
                        set: { val in
                            var next = rule
                            next.sustainSeconds = TimeInterval(val)
                            viewModel.updateAlertRule(next)
                        }
                    ),
                    in: 0...300,
                    step: 5
                ) {
                    Text("\(L10n.t("stats.alerts.sustain", lang: lang)) \(Int(rule.sustainSeconds))s")
                        .font(M.Fonts.caption.monospacedDigit())
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                }

                Stepper(
                    value: Binding(
                        get: { Int(rule.cooldownSeconds) },
                        set: { val in
                            var next = rule
                            next.cooldownSeconds = TimeInterval(val)
                            viewModel.updateAlertRule(next)
                        }
                    ),
                    in: 30...3600,
                    step: 30
                ) {
                    Text("\(L10n.t("stats.alerts.cooldown", lang: lang)) \(Int(rule.cooldownSeconds))s")
                        .font(M.Fonts.caption.monospacedDigit())
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                }
            }
            .opacity(masterEnabled && rule.enabled ? 1.0 : 0.45)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(M.over, in: M.shape(10))
    }

    private var lowOverheadNoteBanner: some View {
        HStack(spacing: 8) {
            Glyph("leaf", 13).foregroundStyle(FlagshipPalette.secondary)
            Text(L10n.t("stats.power.sampling_idle_note", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(M.cell, in: M.shape(12))
    }

    private func menuBarItemTitle(_ kind: StatsMenuBarItemKind) -> String {
        switch kind {
        case .cpu: return L10n.t("stats.menubar.item_cpu", lang: lang)
        case .memory: return L10n.t("stats.menubar.item_memory", lang: lang)
        case .diskFree: return L10n.t("stats.menubar.item_disk_free", lang: lang)
        case .network: return L10n.t("stats.menubar.item_network", lang: lang)
        case .power: return L10n.t("stats.menubar.item_power", lang: lang)
        case .temperature: return L10n.t("stats.menubar.item_temperature", lang: lang)
        }
    }

    private func menuBarTint(for kind: StatsMenuBarItemKind) -> Color {
        switch kind {
        case .cpu: return FlagshipPalette.primary
        case .memory: return FlagshipPalette.secondary
        case .diskFree: return FlagshipPalette.indigo
        case .network: return FlagshipPalette.indigo
        case .power: return FlagshipPalette.amber
        case .temperature: return FlagshipPalette.rose
        }
    }
}

// MARK: - Mini Bar Preview Canvas

struct StatsMiniBarPreview: View {
    let values: [Double]
    let maxScale: Double
    let tint: Color

    var body: some View {
        Canvas { ctx, size in
            let barCount = 7
            let slice = Array(values.suffix(barCount))
            let ceiling = max(0.01, max(maxScale, slice.max() ?? 0.01))
            let gap: CGFloat = 1.5
            let barW = max(2, (size.width - gap * CGFloat(barCount - 1)) / CGFloat(barCount))

            for i in 0..<barCount {
                let offset = barCount - slice.count
                let val = i >= offset ? slice[i - offset] : 0
                let norm = min(1.0, max(0.12, (val.isFinite ? val : 0) / ceiling))
                let h = size.height * norm
                let x = CGFloat(i) * (barW + gap)
                let rect = CGRect(x: x, y: size.height - h, width: barW, height: h)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1.2), with: .color(tint))
            }
        }
    }
}

// MARK: - Alert Metric Localization Helper

enum StatsAlertMetricUI {
    static func label(for metric: StatsAlertMetric, lang: ResolvedLanguage) -> String {
        switch metric {
        case .cpu: return L10n.t("stats.alerts.metric_cpu", lang: lang)
        case .memory: return L10n.t("stats.alerts.metric_memory", lang: lang)
        case .diskFree: return L10n.t("stats.alerts.metric_disk_free", lang: lang)
        case .network: return L10n.t("stats.alerts.metric_network", lang: lang)
        case .temperature: return L10n.t("stats.alerts.metric_temperature", lang: lang)
        }
    }
}
