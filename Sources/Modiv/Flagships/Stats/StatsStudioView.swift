import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// 공식 플래그십 #2: 시스템 모니터·리소스 프로 (`modiv.stats`).
public struct StatsFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.statsID

    public init() {}

    public func makeHubStudioView(
        host: PluginHost,
        appState: ModivAppState,
        availableWidth: CGFloat
    ) -> AnyView {
        AnyView(
            StatsStudioView(
                viewModel: .shared,
                host: host,
                appState: appState,
                availableWidth: availableWidth
            )
        )
    }

    public func makePopoverCompactView(
        host: PluginHost,
        appState: ModivAppState
    ) -> AnyView {
        AnyView(
            StatsPopoverCompactView(
                viewModel: .shared,
                host: host,
                appState: appState
            )
        )
    }

    public func liveMenuBarSummary() -> String {
        StatsViewModel.shared.liveMenuBarSummary()
    }

    public func estimatedMemoryBytes() -> UInt64 {
        StatsViewModel.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        StatsViewModel.shared.activate(host: host)
    }

    public func suspend() {
        StatsViewModel.shared.suspend()
    }

    public func teardown() {
        StatsViewModel.shared.teardown()
    }
}

// MARK: - Main Hub Studio View

struct StatsStudioView: View {
    @ObservedObject var viewModel: StatsViewModel
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    private var compact: Bool { availableWidth < 680 }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if let alertEvent = viewModel.activeAlertBanner {
                    StatsActiveAlertBanner(event: alertEvent, lang: appState.lang) {
                        viewModel.activeAlertBanner = nil
                    }
                }

                if viewModel.privacyAlertEnabled && viewModel.privacy.isAnyActive && !viewModel.privacyBannerDismissed {
                    privacyAlertBanner
                }

                topControlsBar

                switch viewModel.selectedTab {
                case .overview:
                    overviewTab
                case .coresPower:
                    coresAndPowerTab
                case .networkDisk:
                    networkAndDiskTab
                case .processesSpecs:
                    processesAndSpecsTab
                case .alertsMenuBar:
                    StatsAlertsAndMenuBarTab(
                        viewModel: viewModel,
                        lang: appState.lang,
                        compact: compact
                    )
                }
            }
            .padding(.bottom, 16)
        }
        .onAppear { viewModel.onStudioAppear(host: host) }
        .onDisappear { viewModel.onStudioDisappear() }
    }

    // MARK: - Hardware Privacy Alert Banner (OverSight)

    private var privacyAlertBanner: some View {
        let priv = viewModel.privacy
        let activeDevices = (priv.cameras.filter(\.isActive) + priv.microphones.filter(\.isActive))
            .map(\.deviceName)
            .joined(separator: " · ")
        let suspected = priv.suspectedProcesses.isEmpty
            ? L10n.t("stats.privacy.active_media_session", lang: appState.lang)
            : priv.suspectedProcesses.joined(separator: ", ")
        let isCam = priv.cameraActive

        return HStack(spacing: 12) {
            Glyph(isCam ? "video.fill" : "mic.fill", 16)
                .foregroundStyle(isCam ? M.danger : M.warn)
                .frame(width: 36, height: 36)
                .background((isCam ? M.danger : M.warn).opacity(0.16), in: M.shape(10))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(L10n.t("stats.privacy.alert_title", lang: appState.lang))
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                    StatusPill(
                        label: isCam
                            ? L10n.t("stats.privacy.cam_live", lang: appState.lang)
                            : L10n.t("stats.privacy.mic_live", lang: appState.lang),
                        tone: isCam ? .danger : .warn
                    )
                }
                Text("\(activeDevices) — \(suspected)")
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .lineLimit(2)
            }

            Spacer(minLength: 6)

            Tool("xmark", L10n.t("stats.privacy.dismiss", lang: appState.lang), side: 26) {
                viewModel.privacyBannerDismissed = true
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((isCam ? M.danger : M.warn).opacity(0.10), in: M.shape(16))
    }

    // MARK: - Top Tab & Controls Bar

    private var topControlsBar: some View {
        HStack(spacing: 10) {
            FlagshipTabBar(
                items: StatsStudioTab.allCases,
                selection: $viewModel.selectedTab
            ) { tab in
                tab.label(lang: appState.lang)
            }

            Spacer(minLength: 4)

            if !compact {
                StatusPill(
                    label: thermalBadgeText(viewModel.snapshot.thermalState),
                    icon: "thermometer.medium",
                    tone: thermalTone(viewModel.snapshot.thermalState)
                )
            }

            Tool("arrow.clockwise", L10n.t("stats.action.refresh_now", lang: appState.lang), side: 30) {
                viewModel.refreshFullSnapshotAsync()
            }
        }
    }

    // MARK: - Tab 1: Overview

    private var overviewTab: some View {
        let snap = viewModel.snapshot
        let kpiCols = Array(
            repeating: GridItem(.flexible(minimum: 0), spacing: 10),
            count: compact ? 2 : 4
        )
        let twoCols = Array(
            repeating: GridItem(.flexible(minimum: 0), spacing: 12, alignment: .top),
            count: compact ? 1 : 2
        )

        return VStack(alignment: .leading, spacing: 14) {
            StatsVitalsCardsView(
                viewModel: viewModel,
                lang: appState.lang,
                compact: false,
                isNarrow: compact
            ) { feedback in
                appState.showToast(feedback)
            }

            LazyVGrid(columns: kpiCols, spacing: 10) {
                FlagshipKPITile(
                    icon: "cpu",
                    tint: FlagshipPalette.primary,
                    title: L10n.t("stats.kpi.cpu_title", lang: appState.lang),
                    value: String(format: "%.1f%%", snap.cpuPercent),
                    subtitle: snap.pCores > 0
                        ? String(format: "P %.0f%% · E %.0f%%", snap.pClusterPercent, snap.eClusterPercent)
                        : L10n.tf("stats.kpi.cores_fmt", lang: appState.lang, snap.logicalCores),
                    progress: snap.cpuPercent
                )

                FlagshipKPITile(
                    icon: "memorychip",
                    tint: FlagshipPalette.secondary,
                    title: L10n.t("stats.kpi.memory_title", lang: appState.lang),
                    value: String(format: "%.1f / %.0f GB", snap.memoryUsedGB, snap.memoryTotalGB),
                    subtitle: String(format: "Swap %.2f GB · %.0f%%", snap.swapUsedGB, snap.memoryPressurePercent),
                    progress: snap.memoryPressurePercent
                )

                FlagshipKPITile(
                    icon: "bolt.fill",
                    tint: FlagshipPalette.amber,
                    title: L10n.t("stats.kpi.power_thermal_title", lang: appState.lang),
                    value: snap.powerThermal.isIOReportLive
                        ? String(format: "%.1f W", snap.powerThermal.packagePowerW)
                        : thermalBadgeText(snap.thermalState),
                    subtitle: snap.powerThermal.cpuTempC.map { String(format: "CPU %.1f°C · %@", $0, snap.powerThermal.telemetrySource) }
                        ?? "CPU \(L10n.t("stats.sensor.unavailable", lang: appState.lang)) · \(thermalBadgeText(snap.thermalState))"
                )

                FlagshipKPITile(
                    icon: "arrow.up.arrow.down",
                    tint: FlagshipPalette.indigo,
                    title: L10n.t("stats.kpi.net_disk_title", lang: appState.lang),
                    value: String(format: "%.1f MB/s", snap.network.downloadMBps + snap.network.uploadMBps),
                    subtitle: String(format: "SSD R %.1f · W %.1f MB/s", snap.diskIO.readMBps, snap.diskIO.writeMBps)
                )
            }

            StatsHistoryRangeBar(
                selection: $viewModel.selectedHistoryRange,
                pointCount: viewModel.historyPointCount(for: viewModel.selectedHistoryRange),
                lang: appState.lang
            )

            let cpuTrend = viewModel.historySeries(for: .cpu)
            let memTrend = viewModel.historySeries(for: .memory)
            let showPEOverlay = viewModel.selectedHistoryRange == .live && snap.pCores > 0

            LazyVGrid(columns: twoCols, spacing: 12) {
                FlagshipSectionCard(
                    title: L10n.t("stats.chart.cpu_history_title", lang: appState.lang),
                    icon: "waveform.path.ecg",
                    tint: FlagshipPalette.primary,
                    headerTrailing: {
                        HStack(spacing: 8) {
                            legendDot(color: FlagshipPalette.primary, text: L10n.t("stats.legend.total", lang: appState.lang))
                            if showPEOverlay {
                                legendDot(color: FlagshipPalette.indigo, text: "P")
                                legendDot(color: FlagshipPalette.secondary, text: "E")
                            }
                        }
                    }
                ) {
                    StatsMultiSparklineCanvas(
                        series: showPEOverlay
                            ? [
                                SparklineSeries(label: "Total", values: cpuTrend, color: FlagshipPalette.primary, filled: true),
                                SparklineSeries(label: "P-Cluster", values: snap.pCoreHistory, color: FlagshipPalette.indigo, filled: false),
                                SparklineSeries(label: "E-Cluster", values: snap.eCoreHistory, color: FlagshipPalette.secondary, filled: false)
                            ]
                            : [
                                SparklineSeries(label: "CPU", values: cpuTrend, color: FlagshipPalette.primary, filled: true)
                            ],
                        maxScale: 100,
                        unit: "%"
                    )
                    .frame(height: 126)
                }

                FlagshipSectionCard(
                    title: L10n.t("stats.chart.memory_trend_title", lang: appState.lang),
                    icon: "memorychip.fill",
                    tint: FlagshipPalette.secondary,
                    headerTrailing: {
                        Text(String(format: "%.0f%%", snap.memoryPressurePercent))
                            .font(M.Fonts.metric)
                            .foregroundStyle(FlagshipPalette.secondary)
                    }
                ) {
                    memorySplitBar(snap: snap)
                    StatsMultiSparklineCanvas(
                        series: [
                            SparklineSeries(label: "RAM", values: memTrend, color: FlagshipPalette.secondary, filled: true)
                        ],
                        maxScale: 100,
                        unit: "%"
                    )
                    .frame(height: 72)
                }
            }

            privacyMonitorSection
            bluetoothBatterySection
        }
    }

    private var bluetoothBatterySection: some View {
        let devices = viewModel.snapshot.bluetoothBatteries
        return FlagshipSectionCard(
            title: L10n.t("stats.bluetooth.title", lang: appState.lang),
            icon: "battery.75percent",
            tint: FlagshipPalette.indigo
        ) {
            Text(L10n.t("stats.bluetooth.subtitle", lang: appState.lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
                .fixedSize(horizontal: false, vertical: true)

            if devices.isEmpty {
                Text(L10n.t("stats.bluetooth.empty", lang: appState.lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.quiet)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 6) {
                    ForEach(devices) { device in
                        HStack(spacing: 10) {
                            Glyph(device.kind.symbolName, 14)
                                .foregroundStyle(FlagshipPalette.indigo)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.name)
                                    .font(M.Fonts.body)
                                    .fontWeight(.medium)
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)

                                Text(device.transport)
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.quiet)
                            }

                            Spacer(minLength: 6)

                            if let pct = device.batteryPercent {
                                if device.isCharging == true {
                                    StatusPill(
                                        label: L10n.t("stats.bluetooth.charging", lang: appState.lang),
                                        icon: "bolt.fill",
                                        tone: .accent
                                    )
                                }

                                let tone: StatusPill.Tone = pct <= 15 ? .danger : (pct <= 30 ? .warn : .ok)
                                StatusPill(label: "\(pct)%", tone: tone)

                                let barColor: Color = pct <= 15 ? M.danger : (pct <= 30 ? M.warn : FlagshipPalette.primary)
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(M.card)
                                        Capsule()
                                            .fill(barColor)
                                            .frame(width: max(4, geo.size.width * CGFloat(pct) / 100.0))
                                    }
                                }
                                .frame(width: 56, height: 6)
                            } else {
                                StatusPill(
                                    label: L10n.t("stats.bluetooth.unavailable", lang: appState.lang),
                                    tone: .neutral
                                )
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

    private func memorySplitBar(snap: MachTelemetrySnapshot) -> some View {
        let total = max(0.1, snap.memoryTotalGB)
        let tiers: [(String, Double, Color)] = [
            (L10n.t("stats.memory.active", lang: appState.lang), snap.memActiveGB, FlagshipPalette.primary),
            (L10n.t("stats.memory.wired", lang: appState.lang), snap.memWiredGB, FlagshipPalette.amber),
            (L10n.t("stats.memory.compressed", lang: appState.lang), snap.memCompressedGB, FlagshipPalette.indigo),
            (L10n.t("stats.memory.free", lang: appState.lang), snap.memFreeGB, M.over)
        ]

        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(Array(tiers.enumerated()), id: \.offset) { _, tier in
                        let frac = max(0, tier.1 / total)
                        if frac > 0.005 {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(tier.2)
                                .frame(width: max(6, (geo.size.width - 6) * frac))
                        }
                    }
                }
            }
            .frame(height: 11)
            .clipShape(Capsule())
            .background(M.over, in: Capsule())

            FlowChipLayout(spacing: 12, rowSpacing: 4) {
                ForEach(Array(tiers.prefix(3).enumerated()), id: \.offset) { _, tier in
                    HStack(spacing: 5) {
                        Circle().fill(tier.2).frame(width: 7, height: 7)
                        Text(tier.0)
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                        Text(String(format: "%.1fG", tier.1))
                            .font(M.Fonts.small.monospacedDigit())
                            .foregroundStyle(M.ink)
                    }
                }
                Text(String(format: "Swap %.1fG", snap.swapUsedGB))
                    .font(M.Fonts.caption.monospacedDigit())
                    .foregroundStyle(M.sub)
            }
        }
    }

    private var privacyMonitorSection: some View {
        let priv = viewModel.privacy
        return FlagshipSectionCard(
            title: L10n.t("stats.privacy.monitor_title", lang: appState.lang),
            icon: "eye.trianglebadge.exclamationmark",
            tint: priv.isAnyActive ? M.danger : FlagshipPalette.secondary,
            headerTrailing: {
                HStack(spacing: 6) {
                    StatusPill(
                        label: priv.microphoneActive
                            ? L10n.t("stats.privacy.mic_active", lang: appState.lang)
                            : L10n.t("stats.privacy.mic_idle", lang: appState.lang),
                        icon: "mic.fill",
                        tone: priv.microphoneActive ? .warn : .ok
                    )
                    StatusPill(
                        label: priv.cameraActive
                            ? L10n.t("stats.privacy.cam_active", lang: appState.lang)
                            : L10n.t("stats.privacy.cam_idle", lang: appState.lang),
                        icon: "video.fill",
                        tone: priv.cameraActive ? .danger : .ok
                    )
                }
            }
        ) {
            FlagshipToggleRow(
                icon: "shield.lefthalf.filled",
                tint: FlagshipPalette.primary,
                title: L10n.t("stats.privacy.listener_title", lang: appState.lang),
                subtitle: L10n.t("stats.privacy.listener_subtitle", lang: appState.lang),
                isOn: Binding(
                    get: { viewModel.privacyAlertEnabled },
                    set: { viewModel.setPrivacyAlertEnabled($0) }
                )
            )

            if priv.recentEvents.isEmpty {
                HStack(spacing: 8) {
                    Glyph("checkmark.shield.fill", 13).foregroundStyle(M.ok)
                    Text(L10n.tf("stats.privacy.no_events_fmt", lang: appState.lang, priv.microphones.count, priv.cameras.count))
                        .font(M.Fonts.caption.monospacedDigit())
                        .foregroundStyle(M.sub)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(M.over, in: M.shape(10))
            } else {
                VStack(spacing: 6) {
                    ForEach(priv.recentEvents.prefix(5)) { ev in
                        HStack(spacing: 8) {
                            Glyph(ev.kind == .camera ? "video.fill" : "mic.fill", 12)
                                .foregroundStyle(ev.isActive ? M.danger : M.sub)
                            Text(ev.deviceName)
                                .font(M.Fonts.label)
                                .foregroundStyle(M.ink)
                                .lineLimit(1)
                            StatusPill(
                                label: ev.isActive
                                    ? L10n.t("stats.privacy.event_on", lang: appState.lang)
                                    : L10n.t("stats.privacy.event_off", lang: appState.lang),
                                tone: ev.isActive ? .danger : .neutral
                            )
                            Spacer()
                            if !ev.suspectedProcesses.isEmpty {
                                Text(ev.suspectedProcesses.prefix(2).joined(separator: ", "))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                                    .lineLimit(1)
                            }
                            Text(Self.timeFormatter.string(from: ev.timestamp))
                                .font(M.Fonts.metric)
                                .foregroundStyle(M.quiet)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(M.over, in: M.shape(10))
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: Cores & Power

    private var coresAndPowerTab: some View {
        let snap = viewModel.snapshot
        let pth = snap.powerThermal
        let twoCols = Array(
            repeating: GridItem(.flexible(minimum: 0), spacing: 12, alignment: .top),
            count: compact ? 1 : 2
        )

        return VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: L10n.tf("stats.cores.matrix_title_fmt", lang: appState.lang, snap.logicalCores),
                icon: "cpu.fill",
                tint: FlagshipPalette.primary,
                headerTrailing: {
                    HStack(spacing: 8) {
                        if snap.pCores > 0 {
                            StatusPill(label: String(format: "P(%d) %.0f%%", snap.pCores, snap.pClusterPercent), tone: .accent)
                            StatusPill(label: String(format: "E(%d) %.0f%%", snap.eCores, snap.eClusterPercent), tone: .ok)
                        } else {
                            StatusPill(label: String(format: "CPU %.1f%%", snap.cpuPercent), tone: .accent)
                        }
                    }
                }
            ) {
                StatsCoreBarsCanvas(cores: snap.perCoreUsages)
                    .frame(height: 150)

                HStack(spacing: 14) {
                    legendDot(color: FlagshipPalette.primary, text: L10n.t("stats.cores.legend_p", lang: appState.lang))
                    legendDot(color: FlagshipPalette.secondary, text: L10n.t("stats.cores.legend_e", lang: appState.lang))
                    legendDot(color: FlagshipPalette.rose, text: L10n.t("stats.cores.legend_kernel", lang: appState.lang))
                    Spacer()
                    Text(snap.chipName)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                }
            }

            LazyVGrid(columns: twoCols, spacing: 12) {
                FlagshipSectionCard(
                    title: L10n.t("stats.power.breakdown_title", lang: appState.lang),
                    icon: "bolt.circle.fill",
                    tint: FlagshipPalette.amber,
                    headerTrailing: {
                        StatusPill(
                            label: pth.isIOReportLive
                                ? L10n.t("stats.power.ioreport_live", lang: appState.lang)
                                : L10n.t("stats.power.safe_fallback", lang: appState.lang),
                            tone: pth.isIOReportLive ? .ok : .neutral
                        )
                    }
                ) {
                    VStack(spacing: 8) {
                        powerBarRow(label: "CPU", watts: pth.cpuPowerW, maxW: max(15, pth.packagePowerW), color: FlagshipPalette.primary)
                        powerBarRow(label: "GPU", watts: pth.gpuPowerW, maxW: max(15, pth.packagePowerW), color: FlagshipPalette.indigo)
                        powerBarRow(label: "ANE", watts: pth.anePowerW, maxW: max(10, pth.packagePowerW), color: FlagshipPalette.cyan)
                        FlagshipMetricRow(
                            label: L10n.t("stats.power.package_power", lang: appState.lang),
                            value: String(format: "%.2f W", pth.packagePowerW),
                            icon: "bolt.fill",
                            tint: FlagshipPalette.amber
                        )
                    }

                    StatsMultiSparklineCanvas(
                        series: [
                            SparklineSeries(label: "Power", values: snap.powerHistory, color: FlagshipPalette.amber, filled: true)
                        ],
                        maxScale: max(15, (snap.powerHistory.max() ?? 15) * 1.2),
                        unit: "W"
                    )
                    .frame(height: 76)
                }
                .frame(maxHeight: .infinity, alignment: .top)

                FlagshipSectionCard(
                    title: L10n.t("stats.thermal.title", lang: appState.lang),
                    icon: "thermometer.high",
                    tint: FlagshipPalette.rose,
                    headerTrailing: {
                        StatusPill(
                            label: thermalBadgeText(snap.thermalState),
                            tone: thermalTone(snap.thermalState)
                        )
                    }
                ) {
                    if pth.sensors.isEmpty {
                        FlagshipMetricRow(
                            label: L10n.t("stats.thermal.macos_state", lang: appState.lang),
                            value: thermalBadgeText(snap.thermalState),
                            icon: "thermometer.medium",
                            tint: FlagshipPalette.secondary
                        )
                    } else {
                        VStack(spacing: 6) {
                            ForEach(pth.sensors.prefix(6)) { sensor in
                                FlagshipMetricRow(
                                    label: sensor.name,
                                    value: String(format: "%.1f°C", sensor.celsius),
                                    icon: "thermometer.medium",
                                    tint: sensor.celsius >= 78 ? M.danger : (sensor.celsius >= 62 ? M.warn : FlagshipPalette.secondary)
                                )
                            }
                        }
                    }

                    if pth.fans.isEmpty {
                        FlagshipMetricRow(
                            label: L10n.t("stats.thermal.cooling_fans", lang: appState.lang),
                            value: L10n.t("stats.thermal.fanless_idle", lang: appState.lang),
                            icon: "fan.fill",
                            tint: FlagshipPalette.cyan
                        )
                    } else {
                        VStack(spacing: 6) {
                            ForEach(pth.fans) { fan in
                                FlagshipMetricRow(
                                    label: L10n.tf("stats.thermal.fan_fmt", lang: appState.lang, Int(fan.id + 1)),
                                    value: "\(fan.currentRPM) / \(fan.maxRPM) RPM",
                                    icon: "fan.fill",
                                    tint: FlagshipPalette.cyan
                                )
                            }
                        }
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    private func powerBarRow(label: String, watts: Double, maxW: Double, color: Color) -> some View {
        let frac = min(1.0, max(0.02, watts / max(1.0, maxW)))
        return HStack(spacing: 8) {
            Text(label)
                .font(M.Fonts.small)
                .foregroundStyle(M.sub)
                .frame(width: 36, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(M.over)
                    Capsule().fill(color).frame(width: max(6, geo.size.width * frac))
                }
            }
            .frame(height: 8)
            Text(String(format: "%.2f W", watts))
                .font(M.Fonts.metric)
                .foregroundStyle(M.ink)
                .frame(width: 64, alignment: .trailing)
        }
    }

    // MARK: - Tab 3: Network & Disk

    private var networkAndDiskTab: some View {
        let snap = viewModel.snapshot
        let net = snap.network
        let disk = snap.diskIO
        let netPeak = max(1.0, (snap.netDownHistory + snap.netUpHistory).max() ?? 1.0) * 1.2
        let diskPeak = max(5.0, (snap.diskReadHistory + snap.diskWriteHistory).max() ?? 5.0) * 1.2

        return VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: L10n.t("stats.network.throughput_title", lang: appState.lang),
                icon: "network",
                tint: FlagshipPalette.secondary,
                headerTrailing: {
                    HStack(spacing: 10) {
                        legendDot(color: FlagshipPalette.secondary, text: String(format: "Down %.2f MB/s", net.downloadMBps))
                        legendDot(color: FlagshipPalette.indigo, text: String(format: "Up %.2f MB/s", net.uploadMBps))
                    }
                }
            ) {
                StatsMultiSparklineCanvas(
                    series: [
                        SparklineSeries(label: "Down", values: snap.netDownHistory, color: FlagshipPalette.secondary, filled: true),
                        SparklineSeries(label: "Up", values: snap.netUpHistory, color: FlagshipPalette.indigo, filled: false)
                    ],
                    maxScale: netPeak,
                    unit: "MB/s"
                )
                .frame(height: 120)

                HStack(spacing: 10) {
                    FlagshipMetricRow(
                        label: L10n.t("stats.network.total_download", lang: appState.lang),
                        value: formatByteSize(net.totalDownloadBytes),
                        icon: "arrow.down.circle.fill",
                        tint: FlagshipPalette.secondary
                    )
                    FlagshipMetricRow(
                        label: L10n.t("stats.network.total_upload", lang: appState.lang),
                        value: formatByteSize(net.totalUploadBytes),
                        icon: "arrow.up.circle.fill",
                        tint: FlagshipPalette.indigo
                    )
                }

                if !net.interfaces.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(net.interfaces.prefix(5)) { iface in
                            FlagshipMetricRow(
                                label: "\(iface.name) (\(String(format: "D %.2f · U %.2f MB/s", iface.downloadMBps, iface.uploadMBps)))",
                                value: iface.ipAddress,
                                icon: "wifi",
                                tint: FlagshipPalette.primary,
                                lang: appState.lang,
                                onCopy: {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(iface.ipAddress, forType: .string)
                                    appState.showToast(L10n.tf("stats.toast.ip_copied_fmt", lang: appState.lang, iface.ipAddress))
                                }
                            )
                        }
                    }
                }
            }

            StatsNetworkQualityCard(viewModel: viewModel, lang: appState.lang)

            FlagshipSectionCard(
                title: L10n.t("stats.disk.io_title", lang: appState.lang),
                icon: "internaldrive.fill",
                tint: FlagshipPalette.primary,
                headerTrailing: {
                    HStack(spacing: 10) {
                        legendDot(color: FlagshipPalette.primary, text: String(format: "R %.2f MB/s", disk.readMBps))
                        legendDot(color: FlagshipPalette.amber, text: String(format: "W %.2f MB/s", disk.writeMBps))
                    }
                }
            ) {
                StatsMultiSparklineCanvas(
                    series: [
                        SparklineSeries(label: "Read", values: snap.diskReadHistory, color: FlagshipPalette.primary, filled: true),
                        SparklineSeries(label: "Write", values: snap.diskWriteHistory, color: FlagshipPalette.amber, filled: false)
                    ],
                    maxScale: diskPeak,
                    unit: "MB/s"
                )
                .frame(height: 112)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L10n.t("stats.disk.startup_usage", lang: appState.lang))
                            .font(M.Fonts.label)
                            .foregroundStyle(M.sub)
                        Spacer()
                        Text(L10n.tf("stats.disk.free_ratio_fmt", lang: appState.lang, disk.diskFreeGB, disk.diskTotalGB))
                            .font(M.Fonts.metric)
                            .foregroundStyle(M.ink)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(M.over)
                            Capsule()
                                .fill(disk.usedPercent > 88 ? M.danger : FlagshipPalette.primary)
                                .frame(width: max(8, geo.size.width * min(1, disk.usedPercent / 100.0)))
                        }
                    }
                    .frame(height: 10)
                }
                .padding(12)
                .background(M.over, in: M.shape(12))

                HStack(spacing: 10) {
                    FlagshipMetricRow(
                        label: L10n.t("stats.disk.boot_read", lang: appState.lang),
                        value: formatByteSize(disk.totalReadBytes),
                        icon: "arrow.down.doc.fill",
                        tint: FlagshipPalette.primary
                    )
                    FlagshipMetricRow(
                        label: L10n.t("stats.disk.boot_write", lang: appState.lang),
                        value: formatByteSize(disk.totalWriteBytes),
                        icon: "arrow.up.doc.fill",
                        tint: FlagshipPalette.amber
                    )
                }
            }

            StatsExternalVolumesCard(viewModel: viewModel, lang: appState.lang)
        }
    }

    // MARK: - Tab 4: Processes & Specs

    private var processesAndSpecsTab: some View {
        let snap = viewModel.snapshot
        let procs = viewModel.filteredSortedProcesses

        return VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: L10n.t("stats.processes.title", lang: appState.lang),
                icon: "list.bullet.rectangle.portrait",
                tint: FlagshipPalette.primary,
                headerTrailing: {
                    FlagshipTabBar(items: StatsProcessSort.allCases, selection: $viewModel.processSort) { s in
                        s.label(lang: appState.lang)
                    }
                }
            ) {
                Field(
                    hint: L10n.t("stats.processes.search_hint", lang: appState.lang),
                    value: $viewModel.processSearch
                )

                VStack(spacing: 6) {
                    ForEach(procs.prefix(16)) { proc in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(proc.name)
                                    .font(M.Fonts.body)
                                    .fontWeight(.medium)
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)
                                Text(L10n.tf("stats.processes.meta_fmt", lang: appState.lang, Int(proc.pid), proc.threads))
                                    .font(M.Fonts.caption.monospacedDigit())
                                    .foregroundStyle(M.quiet)
                            }

                            Spacer(minLength: 6)

                            Text(String(format: "%.1f%%", proc.cpuPercent))
                                .font(M.Fonts.metric)
                                .foregroundStyle(proc.cpuPercent > 50 ? M.warn : M.sub)
                                .frame(width: 56, alignment: .trailing)

                            Text(String(format: "%.0f MB", proc.memoryMB))
                                .font(M.Fonts.metric)
                                .foregroundStyle(M.ink)
                                .frame(width: 72, alignment: .trailing)

                            if proc.isProtected {
                                StatusPill(label: L10n.t("stats.processes.protected", lang: appState.lang), tone: .neutral)
                                    .frame(minWidth: 76, alignment: .trailing)
                            } else {
                                Action("xmark.circle", L10n.t("stats.processes.end", lang: appState.lang), kind: .destructive) {
                                    let res = viewModel.terminateProcess(proc)
                                    if res.ok {
                                        appState.showToast(L10n.tf("stats.toast.sigterm_sent_fmt", lang: appState.lang, proc.name, Int(proc.pid)))
                                    } else {
                                        appState.showToast(L10n.tf("stats.toast.kill_blocked_fmt", lang: appState.lang, res.detail))
                                    }
                                }
                                .frame(minWidth: 76, alignment: .trailing)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(M.over, in: M.shape(11))
                    }
                }
            }

            FlagshipSectionCard(
                title: L10n.t("stats.specs.title", lang: appState.lang),
                icon: "desktopcomputer",
                tint: FlagshipPalette.secondary
            ) {
                let specRows: [(String, String, String)] = [
                    (L10n.t("stats.specs.chip", lang: appState.lang), snap.chipName, "cpu"),
                    (L10n.t("stats.specs.model", lang: appState.lang), snap.hardwareModel, "laptopcomputer"),
                    (L10n.t("stats.specs.cores", lang: appState.lang), snap.pCores > 0 ? "\(snap.logicalCores) (\(snap.pCores)P + \(snap.eCores)E)" : "\(snap.logicalCores)", "square.grid.3x3"),
                    (L10n.t("stats.specs.ram", lang: appState.lang), String(format: "%.0f GB", snap.memoryTotalGB), "memorychip"),
                    ("macOS", snap.osVersion, "apple.logo"),
                    (L10n.t("stats.specs.uptime", lang: appState.lang), MachTelemetrySnapshot.formatUptime(snap.uptimeSeconds), "clock"),
                    (L10n.t("stats.specs.footprint", lang: appState.lang), String(format: "%.2f MB", Double(snap.hostFootprintBytes) / 1_048_576.0), "gauge.with.dots.needle.33percent"),
                    (L10n.t("stats.specs.primary_ip", lang: appState.lang), snap.primaryIP, "network")
                ]

                let cols = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8), count: compact ? 1 : 2)
                LazyVGrid(columns: cols, spacing: 8) {
                    ForEach(Array(specRows.enumerated()), id: \.offset) { _, row in
                        FlagshipMetricRow(
                            label: row.0,
                            value: row.1,
                            icon: row.2,
                            tint: FlagshipPalette.primary,
                            lang: appState.lang,
                            onCopy: {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(row.1, forType: .string)
                                appState.showToast(L10n.tf("stats.toast.copied_fmt", lang: appState.lang, row.1))
                            }
                        )
                    }
                }

                HStack(spacing: 10) {
                    Text(L10n.t("stats.specs.menubar_metric", lang: appState.lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                        .lineLimit(2)
                    Spacer()
                    FlagshipTabBar(
                        items: StatsMenuBarMetric.allCases,
                        selection: Binding(
                            get: { viewModel.menuBarMetric },
                            set: { viewModel.setMenuBarMetric($0) }
                        )
                    ) { m in
                        m.label(lang: appState.lang)
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    // MARK: - Formatting Helpers

    private func legendDot(color: Color, text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text)
                .font(M.Fonts.caption.monospacedDigit())
                .foregroundStyle(M.sub)
        }
    }

    private func thermalBadgeText(_ raw: String) -> String {
        switch raw {
        case "fair": return L10n.t("stats.thermal.fair", lang: appState.lang)
        case "serious": return L10n.t("stats.thermal.serious", lang: appState.lang)
        case "critical": return L10n.t("stats.thermal.critical", lang: appState.lang)
        default: return L10n.t("stats.thermal.nominal", lang: appState.lang)
        }
    }

    private func thermalTone(_ raw: String) -> StatusPill.Tone {
        switch raw {
        case "fair": return .warn
        case "serious", "critical": return .danger
        default: return .ok
        }
    }

    private func formatByteSize(_ bytes: UInt64) -> String {
        let d = Double(bytes)
        if d >= 1_099_511_627_776 { return String(format: "%.2f TB", d / 1_099_511_627_776) }
        if d >= 1_073_741_824 { return String(format: "%.2f GB", d / 1_073_741_824) }
        if d >= 1_048_576 { return String(format: "%.1f MB", d / 1_048_576) }
        return String(format: "%.0f KB", d / 1024)
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()
}

// MARK: - 60fps Canvas Visualizations

struct SparklineSeries {
    let label: String
    let values: [Double]
    let color: Color
    let filled: Bool
}

struct StatsMultiSparklineCanvas: View {
    let series: [SparklineSeries]
    let maxScale: Double
    let unit: String

    @State private var hoverIndex: Int?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    let padTop: CGFloat = 10
                    let padBottom: CGFloat = 6
                    let plotH = max(12, size.height - padTop - padBottom)
                    let ceiling = max(0.01, maxScale)

                    // Functional reference gridlines
                    for frac in [0.25, 0.5, 0.75] {
                        let y = padTop + plotH * frac
                        var grid = Path()
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                        ctx.stroke(grid, with: .color(Color.primary.opacity(0.055)), lineWidth: 1)
                    }

                    for s in series {
                        guard s.values.count >= 2 else { continue }
                        let stepX = size.width / CGFloat(s.values.count - 1)
                        let pts: [CGPoint] = s.values.enumerated().map { idx, val in
                            let norm = min(1.0, max(0.0, val / ceiling))
                            return CGPoint(x: CGFloat(idx) * stepX, y: padTop + plotH * (1.0 - norm))
                        }

                        var line = Path()
                        line.move(to: pts[0])
                        for i in 1..<pts.count {
                            let prev = pts[i - 1]
                            let cur = pts[i]
                            let midX = (prev.x + cur.x) * 0.5
                            line.addCurve(to: cur, control1: CGPoint(x: midX, y: prev.y), control2: CGPoint(x: midX, y: cur.y))
                        }

                        if s.filled {
                            var area = line
                            area.addLine(to: CGPoint(x: pts.last!.x, y: size.height))
                            area.addLine(to: CGPoint(x: pts[0].x, y: size.height))
                            area.closeSubpath()
                            ctx.fill(
                                area,
                                with: .linearGradient(
                                    Gradient(colors: [s.color.opacity(0.26), s.color.opacity(0.02)]),
                                    startPoint: CGPoint(x: 0, y: padTop),
                                    endPoint: CGPoint(x: 0, y: size.height)
                                )
                            )
                        }

                        ctx.stroke(
                            line,
                            with: .color(s.color),
                            style: StrokeStyle(lineWidth: s.filled ? 2.2 : 1.6, lineCap: .round, lineJoin: .round)
                        )

                        if let last = pts.last {
                            let r = CGRect(x: last.x - 3.5, y: last.y - 3.5, width: 7, height: 7)
                            ctx.fill(Path(ellipseIn: r), with: .color(s.color))
                        }
                    }

                    // Hover crosshair functional line
                    if let hIdx = hoverIndex, let primary = series.first, primary.values.count >= 2 {
                        let clamped = min(primary.values.count - 1, max(0, hIdx))
                        let x = size.width * CGFloat(clamped) / CGFloat(primary.values.count - 1)
                        var guide = Path()
                        guide.move(to: CGPoint(x: x, y: 0))
                        guide.addLine(to: CGPoint(x: x, y: size.height))
                        ctx.stroke(guide, with: .color(Color.primary.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                }
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let loc):
                        guard let count = series.first?.values.count, count >= 2, geo.size.width > 0 else {
                            hoverIndex = nil
                            return
                        }
                        let norm = min(1, max(0, loc.x / geo.size.width))
                        hoverIndex = Int((norm * CGFloat(count - 1)).rounded())
                    case .ended:
                        hoverIndex = nil
                    }
                }

                if let hIdx = hoverIndex {
                    HStack(spacing: 8) {
                        ForEach(Array(series.enumerated()), id: \.offset) { _, s in
                            if hIdx >= 0 && hIdx < s.values.count {
                                HStack(spacing: 4) {
                                    Circle().fill(s.color).frame(width: 6, height: 6)
                                    Text(String(format: "%.1f%@", s.values[hIdx], unit))
                                        .font(M.Fonts.metric)
                                        .foregroundStyle(M.ink)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(M.card.opacity(0.92), in: Capsule())
                    .padding(4)
                }
            }
        }
    }
}

struct StatsCoreBarsCanvas: View {
    let cores: [CoreUsageEntry]

    var body: some View {
        Canvas { ctx, size in
            guard !cores.isEmpty else { return }
            let count = cores.count
            let gap: CGFloat = count > 16 ? 4 : 7
            let labelH: CGFloat = 18
            let chartH = max(20, size.height - labelH - 6)
            let totalGap = gap * CGFloat(max(0, count - 1))
            let barW = max(8, (size.width - totalGap) / CGFloat(count))

            for (idx, core) in cores.enumerated() {
                let x = CGFloat(idx) * (barW + gap)
                let trackRect = CGRect(x: x, y: 2, width: barW, height: chartH)
                ctx.fill(Path(roundedRect: trackRect, cornerRadius: min(5, barW * 0.35)), with: .color(Color.primary.opacity(0.07)))

                let totalFrac = min(1.0, max(0.02, core.totalPercent / 100.0))
                let sysFrac = min(totalFrac, max(0.0, core.systemPercent / 100.0))
                let totalH = chartH * totalFrac
                let sysH = chartH * sysFrac

                let baseColor: Color = core.cluster == .efficiency ? FlagshipPalette.secondary : FlagshipPalette.primary
                let userRect = CGRect(x: x, y: 2 + chartH - totalH, width: barW, height: totalH)
                ctx.fill(Path(roundedRect: userRect, cornerRadius: min(5, barW * 0.35)), with: .color(baseColor))

                if sysH > 2 {
                    let sysRect = CGRect(x: x, y: 2 + chartH - sysH, width: barW, height: sysH)
                    ctx.fill(Path(roundedRect: sysRect, cornerRadius: min(4, barW * 0.35)), with: .color(FlagshipPalette.rose))
                }

                let tag: String
                switch core.cluster {
                case .efficiency: tag = "E\(idx)"
                case .performance: tag = "P\(idx)"
                case .unified: tag = "C\(idx)"
                }
                let text = Text(tag).font(.system(size: count > 16 ? 8.5 : 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.secondary)
                ctx.draw(text, at: CGPoint(x: x + barW * 0.5, y: size.height - 8), anchor: .center)
            }
        }
    }
}

// MARK: - Popover Compact View (376x590)

struct StatsPopoverCompactView: View {
    @ObservedObject var viewModel: StatsViewModel
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState

    var body: some View {
        let snap = viewModel.snapshot
        let priv = viewModel.privacy

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    StatusPill(
                        label: priv.microphoneActive
                            ? L10n.t("stats.popover.mic_live", lang: appState.lang)
                            : L10n.t("stats.privacy.mic_idle", lang: appState.lang),
                        icon: "mic.fill",
                        tone: priv.microphoneActive ? .warn : .ok
                    )
                    StatusPill(
                        label: priv.cameraActive
                            ? L10n.t("stats.popover.cam_live", lang: appState.lang)
                            : L10n.t("stats.privacy.cam_idle", lang: appState.lang),
                        icon: "video.fill",
                        tone: priv.cameraActive ? .danger : .ok
                    )
                    Spacer()
                    Tool("arrow.clockwise", L10n.t("stats.action.refresh", lang: appState.lang), side: 24) {
                        viewModel.refreshFullSnapshotAsync()
                    }
                }

                StatsVitalsCardsView(
                    viewModel: viewModel,
                    lang: appState.lang,
                    compact: true
                ) { feedback in
                    appState.showToast(feedback)
                }

                compactSparkCard(
                    icon: "cpu",
                    title: "CPU",
                    value: String(format: "%.1f%%", snap.cpuPercent),
                    sub: snap.pCores > 0 ? String(format: "P %.0f%% · E %.0f%%", snap.pClusterPercent, snap.eClusterPercent) : snap.chipName,
                    color: FlagshipPalette.primary,
                    values: snap.cpuHistory,
                    maxScale: 100,
                    unit: "%"
                )

                compactSparkCard(
                    icon: "memorychip",
                    title: L10n.t("stats.popover.memory", lang: appState.lang),
                    value: String(format: "%.1f / %.0f GB", snap.memoryUsedGB, snap.memoryTotalGB),
                    sub: String(format: "Swap %.1f GB · %.0f%%", snap.swapUsedGB, snap.memoryPressurePercent),
                    color: FlagshipPalette.secondary,
                    values: snap.memHistory,
                    maxScale: 100,
                    unit: "%"
                )

                compactSparkCard(
                    icon: "arrow.up.arrow.down",
                    title: L10n.t("stats.popover.network", lang: appState.lang),
                    value: String(format: "D %.1f · U %.1f MB/s", snap.network.downloadMBps, snap.network.uploadMBps),
                    sub: String(format: "SSD R %.1f · W %.1f MB/s", snap.diskIO.readMBps, snap.diskIO.writeMBps),
                    color: FlagshipPalette.indigo,
                    values: snap.netDownHistory,
                    maxScale: max(1.0, (snap.netDownHistory.max() ?? 1.0) * 1.2),
                    unit: "MB/s"
                )

                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.t("stats.popover.top_processes", lang: appState.lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    ForEach(snap.topProcesses.prefix(5)) { proc in
                        HStack(spacing: 8) {
                            Text(proc.name)
                                .font(M.Fonts.label)
                                .foregroundStyle(M.ink)
                                .lineLimit(1)
                            Spacer()
                            Text(String(format: "%.0f MB", proc.memoryMB))
                                .font(M.Fonts.metric)
                                .foregroundStyle(M.sub)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(M.over, in: M.shape(8))
                    }
                }
                .padding(10)
                .background(M.cell, in: M.shape(14))
            }
        }
        .onAppear { viewModel.onStudioAppear(host: host) }
        .onDisappear { viewModel.onStudioDisappear() }
    }

    private func compactSparkCard(
        icon: String,
        title: String,
        value: String,
        sub: String,
        color: Color,
        values: [Double],
        maxScale: Double,
        unit: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Glyph(icon, 12).foregroundStyle(color)
                Text(title).font(M.Fonts.label).fontWeight(.semibold).foregroundStyle(M.ink)
                Spacer()
                Text(value).font(M.Fonts.metric).foregroundStyle(color)
            }
            StatsMultiSparklineCanvas(
                series: [SparklineSeries(label: title, values: values, color: color, filled: true)],
                maxScale: maxScale,
                unit: unit
            )
            .frame(height: 44)
            Text(sub)
                .font(M.Fonts.caption.monospacedDigit())
                .foregroundStyle(M.sub)
                .lineLimit(1)
        }
        .padding(11)
        .background(M.cell, in: M.shape(14))
    }
}
