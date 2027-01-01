import ModivBrokers
import ModivCore
import SwiftUI

/// On-demand macOS `/usr/bin/networkQuality -c` card embedded in Stats -> Network & Disk.
struct StatsNetworkQualityCard: View {
    @ObservedObject var viewModel: StatsViewModel
    let lang: ResolvedLanguage

    var body: some View {
        FlagshipSectionCard(
            title: L10n.t("stats.netquality.title", lang: lang),
            icon: "speedometer",
            tint: FlagshipPalette.primary,
            headerTrailing: {
                actionButton
            }
        ) {
            Text(L10n.t("stats.netquality.subtitle", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.muted)

            if viewModel.networkQualityRunning {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(L10n.t("stats.netquality.running", lang: lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                    Spacer()
                }
                .padding(10)
                .background(M.over, in: M.shape(10))
            }

            if let error = viewModel.networkQualityError {
                errorBanner(error)
            }

            if let latest = viewModel.networkQualityHistory.first {
                latestMetricsView(latest)
            } else if !viewModel.networkQualityRunning && viewModel.networkQualityError == nil {
                Text(L10n.t("stats.netquality.empty", lang: lang))
                    .font(M.Fonts.label)
                    .foregroundStyle(M.quiet)
                    .padding(.vertical, 6)
            }

            if !viewModel.networkQualityHistory.isEmpty {
                historySection
            }
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        if viewModel.networkQualityRunning {
            Button {
                viewModel.cancelNetworkQualityTest()
            } label: {
                HStack(spacing: 6) {
                    Glyph("xmark", 11)
                    Text(L10n.t("stats.netquality.cancel", lang: lang))
                        .font(M.Fonts.label)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .buttonStyle(TapStyle(kind: .destructive, radius: 8))
        } else {
            Button {
                viewModel.runNetworkQualityTest()
            } label: {
                HStack(spacing: 6) {
                    Glyph("play.fill", 11)
                    Text(L10n.t("stats.netquality.run", lang: lang))
                        .font(M.Fonts.label)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .buttonStyle(TapStyle(kind: .primary, radius: 8))
        }
    }

    private func errorBanner(_ error: NetworkQualityError) -> some View {
        let isCancelled = (error == .cancelled)
        let tone: Color = isCancelled ? M.muted : M.warn
        let message: String
        switch error {
        case .cancelled:
            message = L10n.t("stats.netquality.cancelled", lang: lang)
        case .timeout(let seconds):
            message = L10n.tf("stats.netquality.timeout_fmt", lang: lang, seconds)
        case .unavailable:
            message = L10n.t("stats.netquality.unavailable", lang: lang)
        case .nonZeroExit(let code, let detail):
            let suffix = detail.isEmpty ? "exit \(code)" : "\(detail) (\(code))"
            message = L10n.tf("stats.netquality.failed_fmt", lang: lang, suffix)
        case .invalidJSON:
            message = L10n.tf("stats.netquality.failed_fmt", lang: lang, "invalid JSON")
        case .missingThroughput:
            message = L10n.tf("stats.netquality.failed_fmt", lang: lang, "missing throughput")
        case .launchFailed(let detail):
            message = L10n.tf("stats.netquality.failed_fmt", lang: lang, detail)
        }

        return HStack(spacing: 8) {
            Glyph(isCancelled ? "info.circle" : "exclamationmark.triangle.fill", 12)
                .foregroundStyle(tone)
            Text(message)
                .font(M.Fonts.label)
                .foregroundStyle(isCancelled ? M.sub : M.ink)
            Spacer()
        }
        .padding(10)
        .background(tone.opacity(0.12), in: M.shape(10))
    }

    private func latestMetricsView(_ result: NetworkQualityResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                FlagshipMetricRow(
                    label: L10n.t("stats.netquality.download", lang: lang),
                    value: String(format: "%.1f Mbps", result.downloadMbps),
                    icon: "arrow.down.circle.fill",
                    tint: FlagshipPalette.secondary
                )
                FlagshipMetricRow(
                    label: L10n.t("stats.netquality.upload", lang: lang),
                    value: String(format: "%.1f Mbps", result.uploadMbps),
                    icon: "arrow.up.circle.fill",
                    tint: FlagshipPalette.indigo
                )
            }

            HStack(spacing: 10) {
                FlagshipMetricRow(
                    label: L10n.t("stats.netquality.responsiveness", lang: lang),
                    value: result.responsivenessRPM.map { String(format: "%.0f RPM", $0) } ?? "--",
                    icon: "bolt.horizontal.circle.fill",
                    tint: FlagshipPalette.primary
                )
                if let rtt = result.baseRTTMs {
                    FlagshipMetricRow(
                        label: L10n.t("stats.netquality.base_rtt", lang: lang),
                        value: String(format: "%.1f ms", rtt),
                        icon: "timer",
                        tint: M.muted
                    )
                } else if let iface = result.interfaceName {
                    FlagshipMetricRow(
                        label: L10n.t("stats.netquality.interface", lang: lang),
                        value: iface,
                        icon: "wifi",
                        tint: M.muted
                    )
                }
            }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.t("stats.netquality.history_title", lang: lang))
                    .font(M.Fonts.small)
                    .foregroundStyle(M.muted)
                Spacer()
                Button {
                    viewModel.clearNetworkQualityHistory()
                } label: {
                    Text(L10n.t("stats.netquality.clear_all", lang: lang))
                        .font(M.Fonts.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                }
                .buttonStyle(TapStyle(kind: .plain, radius: 6))
            }
            .padding(.top, 4)

            ForEach(viewModel.networkQualityHistory.prefix(5)) { entry in
                HStack(spacing: 10) {
                    Text(Self.timestampFormatter.string(from: entry.measuredAt))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.quiet)
                        .frame(width: 96, alignment: .leading)

                    Text(String(format: "D %.1f", entry.downloadMbps))
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.ok)
                    Text(String(format: "U %.1f Mbps", entry.uploadMbps))
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.ink)

                    if let rpm = entry.responsivenessRPM {
                        Text(String(format: "%.0f RPM", rpm))
                            .font(M.Fonts.metric)
                            .foregroundStyle(M.sub)
                    }

                    Spacer()

                    Button {
                        viewModel.deleteNetworkQualityResult(id: entry.id)
                    } label: {
                        Glyph("trash", 11)
                            .padding(5)
                    }
                    .buttonStyle(TapStyle(kind: .plain, radius: 6))
                    .accessibilityLabel(L10n.t("stats.netquality.delete_item", lang: lang))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(M.over, in: M.shape(8))
            }
        }
    }

    private static let timestampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        return df
    }()
}
