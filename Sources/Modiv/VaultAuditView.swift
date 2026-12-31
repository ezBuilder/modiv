import ModivCore
import SwiftUI

/// CleanMyMac 스타일 성능·리소스 모니터 및 0-Byte 삭제 영수증 화면.
struct VaultAuditView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    var availableWidth: CGFloat = 1040

    private var summary: HostTelemetrySummary { host.telemetrySummary }
    private var maxModuleMemory: Double { Double(max(summary.modules.map(\.memoryBytes).max() ?? 1, 1)) }

    var body: some View {
        let hPad: CGFloat = availableWidth < 660 ? 14 : 26
        let twoCol = availableWidth >= 820

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appState.t("monitor.title"))
                            .font(.system(size: 20, weight: .bold))
                            .tracking(-0.3)
                        Text(appState.t("monitor.subtitle"))
                            .font(M.Fonts.label)
                            .foregroundStyle(M.sub)
                    }
                    Spacer()
                    Action("bolt.fill", appState.t("monitor.optimize_ram"), kind: .soft) {
                        let beforeMB = host.telemetrySummary.hostFootprintMB
                        AppArtwork.shared.purge()
                        Wallpaper.discard()
                        host.reclaimIdleMemory()
                        let afterMB = host.telemetrySummary.hostFootprintMB
                        let delta = max(0, beforeMB - afterMB)
                        appState.showToast(
                            L10n.tf("store.vault.memory_optimized", lang: appState.lang, afterMB, delta)
                        )
                    }
                    Action("arrow.clockwise", appState.t("common.refresh"), kind: .soft) {
                        host.refreshVaultAudit()
                    }
                }

                // 상단 3개 균일 높이 KPI 카드
                let kpiCols = availableWidth < 560
                    ? [GridItem(.flexible(minimum: 0), spacing: 12)]
                    : Array(repeating: GridItem(.flexible(minimum: 0), spacing: 12), count: 3)
                LazyVGrid(columns: kpiCols, spacing: 12) {
                    statCard(
                        icon: "memorychip",
                        tint: M.accent,
                        title: appState.t("monitor.host_memory"),
                        value: String(format: "%.1f MB", summary.hostFootprintMB),
                        subtitle: appState.t("monitor.host_memory_sub")
                    )
                    statCard(
                        icon: "internaldrive",
                        tint: M.categoryTint("개발자"),
                        title: appState.t("monitor.vault_size"),
                        value: M.formatBytes(Int64(summary.totalVaultBytes)),
                        subtitle: host.vaultAudit.rootPath
                    )
                    statCard(
                        icon: "checkmark.shield.fill",
                        tint: host.vaultAudit.userPreferencesPluginPlistCount == 0 ? M.ok : M.danger,
                        title: appState.t("monitor.plist_count"),
                        value: host.vaultAudit.userPreferencesPluginPlistCount == 0
                            ? appState.t("monitor.plist_zero")
                            : "\(host.vaultAudit.userPreferencesPluginPlistCount)",
                        subtitle: appState.t("monitor.plist_clean_sub")
                    )
                }

                if twoCol {
                    HStack(alignment: .top, spacing: 16) {
                        perModuleSection.frame(maxWidth: .infinity)
                        purgeReceiptSection.frame(maxWidth: .infinity)
                    }
                } else {
                    VStack(spacing: 16) {
                        perModuleSection
                        purgeReceiptSection
                    }
                }
            }
            .padding(.horizontal, hPad)
            .padding(.top, 0)
            .padding(.bottom, 20)
            .frame(maxWidth: 1080, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { break }
                host.refreshVaultAudit()
            }
        }
    }

    private var perModuleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(appState.t("monitor.per_module"))
                    .font(M.Fonts.heading)
                Spacer()
                StatusPill(label: "\(summary.modules.count)", tone: .accent)
            }

            if summary.modules.isEmpty {
                VStack(spacing: 8) {
                    Glyph("shippingbox", 24).foregroundStyle(M.quiet)
                    Text(appState.t("monitor.no_installed"))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .elevatedCard(16)
            } else {
                VStack(spacing: 8) {
                    ForEach(summary.modules) { mod in
                        moduleGaugeRow(mod)
                    }
                }
            }
        }
    }

    private var purgeReceiptSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(appState.t("monitor.purge_receipt"))
                    .font(M.Fonts.heading)
                Spacer()
                if let report = host.vaultAudit.lastPurgeReport {
                    StatusPill(
                        label: report.isZeroResidueVerified
                            ? appState.t("monitor.verified_zero")
                            : appState.t("store.vault.residue_found"),
                        icon: report.isZeroResidueVerified ? "checkmark.shield.fill" : "exclamationmark.triangle",
                        tone: report.isZeroResidueVerified ? .ok : .danger
                    )
                }
            }

            if let report = host.vaultAudit.lastPurgeReport {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(report.steps) { step in
                        HStack(alignment: .top, spacing: 10) {
                            Glyph(step.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill", 14)
                                .foregroundStyle(step.succeeded ? M.ok : M.danger)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.tf("store.vault.purge_step", lang: appState.lang, step.step, L10nErrorTables.localize(step.title, lang: appState.lang)))
                                    .font(M.Fonts.title)
                                Text(L10nErrorTables.localize(step.detail, lang: appState.lang))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                            }
                            Spacer()
                        }
                        .padding(12)
                        .elevatedCard(14)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    Glyph("checkmark.shield", 28).foregroundStyle(M.ok)
                    Text(appState.t("monitor.no_purge_yet"))
                        .font(M.Fonts.title)
                    Text(appState.t("store.vault.no_purge_hint"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity)
                .elevatedCard(16)
            }
        }
    }

    private func moduleGaugeRow(_ mod: ModuleMetricSnapshot) -> some View {
        let ratio = min(1.0, max(0.06, Double(mod.memoryBytes) / maxModuleMemory))
        let displayName = L10n.localizedModuleMeta(id: mod.id, lang: appState.lang).name
        let pillTone: StatusPill.Tone = {
            switch mod.runtimeKind {
            case .nativeFlagship: return .accent
            case .wasm: return .ok
            case .script: return .neutral
            }
        }()
        let barColor: Color = (mod.runtimeKind == .nativeFlagship) ? M.accent : M.ok
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(displayName)
                    .font(M.Fonts.title)
                    .lineLimit(1)
                StatusPill(label: mod.runtimeKind.displayLabel(lang: appState.lang), tone: pillTone)
                Spacer(minLength: 4)
                Text("\(M.formatBytes(Int64(mod.memoryBytes))) · \(String(format: "%.1f ms", mod.latencyMs))")
                    .font(M.Fonts.metric)
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(M.over)
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(8, geo.size.width * ratio))
                }
            }
            .frame(height: 6)
        }
        .padding(13)
        .elevatedCard(14)
    }

    private func statCard(icon: String, tint: Color, title: String, value: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Glyph(icon, 13)
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(tint.opacity(0.14), in: M.shape(8))
                Text(title)
                    .font(M.Fonts.label)
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
            }
            Text(value)
                .font(M.Fonts.hero.monospacedDigit())
                .foregroundStyle(M.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(subtitle)
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 102, alignment: .topLeading)
        .elevatedCard(16)
    }
}
