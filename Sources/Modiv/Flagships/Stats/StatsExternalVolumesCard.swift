import ModivBrokers
import ModivCore
import SwiftUI

/// Mounted external/removable volumes and disk images card embedded in Stats -> Network & Disk.
struct StatsExternalVolumesCard: View {
    @ObservedObject var viewModel: StatsViewModel
    let lang: ResolvedLanguage

    var body: some View {
        FlagshipSectionCard(
            title: L10n.t("stats.volumes.title", lang: lang),
            icon: "externaldrive.fill",
            tint: FlagshipPalette.primary,
            headerTrailing: {
                headerActions
            }
        ) {
            Text(L10n.t("stats.volumes.subtitle", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.muted)

            if let summary = viewModel.externalVolumesSummaryBanner {
                summaryBanner(summary)
            }

            if viewModel.externalVolumes.isEmpty {
                HStack(spacing: 8) {
                    Glyph("externaldrive.badge.minus", 13)
                        .foregroundStyle(M.quiet)
                    Text(L10n.t("stats.volumes.empty", lang: lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.quiet)
                    Spacer()
                }
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 8) {
                    ForEach(viewModel.externalVolumes) { volume in
                        volumeRow(volume)
                    }
                }
            }
        }
        .onAppear {
            viewModel.refreshExternalVolumes()
        }
    }

    private var headerActions: some View {
        HStack(spacing: 8) {
            Button {
                viewModel.refreshExternalVolumes()
            } label: {
                HStack(spacing: 5) {
                    Glyph("arrow.clockwise", 11)
                    Text(L10n.t("stats.volumes.refresh", lang: lang))
                        .font(M.Fonts.label)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .buttonStyle(TapStyle(kind: .plain, radius: 8))
            .disabled(viewModel.externalVolumesEjectingAll)

            if !viewModel.externalVolumes.isEmpty {
                Button {
                    viewModel.ejectAllExternalVolumes()
                } label: {
                    HStack(spacing: 5) {
                        if viewModel.externalVolumesEjectingAll {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Glyph("eject.fill", 11)
                        }
                        Text(L10n.t("stats.volumes.eject_all", lang: lang))
                            .font(M.Fonts.label)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
                .buttonStyle(TapStyle(kind: .primary, radius: 8))
                .disabled(viewModel.externalVolumesEjectingAll || !viewModel.ejectingVolumePaths.isEmpty)
            }
        }
    }

    private func volumeRow(_ volume: ExternalVolumeInfo) -> some View {
        let isEjecting = viewModel.ejectingVolumePaths.contains(volume.path)
        let failure = viewModel.volumeEjectFailures[volume.path]

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Glyph(iconName(for: volume.kind), 14)
                    .foregroundStyle(FlagshipPalette.primary)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(volume.name)
                            .font(M.Fonts.title)
                            .foregroundStyle(M.ink)
                            .lineLimit(1)

                        Text(kindLabel(volume.kind))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(M.over, in: M.shape(6))
                    }

                    Text(capacityText(for: volume))
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.muted)
                }

                Spacer()

                Button {
                    viewModel.ejectExternalVolume(volume)
                } label: {
                    HStack(spacing: 5) {
                        if isEjecting {
                            ProgressView()
                                .controlSize(.mini)
                            Text(L10n.t("stats.volumes.ejecting", lang: lang))
                                .font(M.Fonts.label)
                        } else {
                            Glyph("eject.fill", 11)
                            Text(L10n.t("stats.volumes.eject", lang: lang))
                                .font(M.Fonts.label)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                }
                .buttonStyle(TapStyle(kind: .soft, radius: 8))
                .disabled(isEjecting || viewModel.externalVolumesEjectingAll)
            }

            if let failure {
                HStack(spacing: 6) {
                    Glyph("exclamationmark.triangle.fill", 11)
                        .foregroundStyle(M.warn)
                    Text(failureMessage(for: failure))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.ink)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(M.warn.opacity(0.12), in: M.shape(8))
            }
        }
        .padding(10)
        .background(M.over, in: M.shape(10))
    }

    private func summaryBanner(_ summary: ExternalVolumeBannerMessage) -> some View {
        let tone: Color = summary.isWarning ? M.warn : M.ok
        let text: String
        switch summary.kind {
        case .ejectedOne(let name):
            text = L10n.tf("stats.volumes.ejected_one_fmt", lang: lang, name)
        case .batchResult(let succeeded, let failed):
            if failed == 0 {
                text = L10n.tf("stats.volumes.ejected_all_fmt", lang: lang, succeeded)
            } else {
                text = L10n.tf("stats.volumes.ejected_partial_fmt", lang: lang, succeeded, failed)
            }
        }

        return HStack(spacing: 8) {
            Glyph(summary.isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill", 12)
                .foregroundStyle(tone)
            Text(text)
                .font(M.Fonts.label)
                .foregroundStyle(M.ink)
            Spacer()
            Button {
                viewModel.dismissExternalVolumesBanner()
            } label: {
                Glyph("xmark", 10)
                    .padding(4)
            }
            .buttonStyle(TapStyle(kind: .plain, radius: 6))
        }
        .padding(10)
        .background(tone.opacity(0.12), in: M.shape(10))
    }

    private func iconName(for kind: ExternalVolumeKind) -> String {
        switch kind {
        case .removable: return "externaldrive.connected.to.line.below.fill"
        case .diskImage: return "opticaldiscdrive.fill"
        case .external: return "externaldrive.fill"
        }
    }

    private func kindLabel(_ kind: ExternalVolumeKind) -> String {
        switch kind {
        case .removable: return L10n.t("stats.volumes.kind.removable", lang: lang)
        case .diskImage: return L10n.t("stats.volumes.kind.disk_image", lang: lang)
        case .external: return L10n.t("stats.volumes.kind.external", lang: lang)
        }
    }

    private func capacityText(for volume: ExternalVolumeInfo) -> String {
        guard let available = volume.formattedAvailable else {
            return L10n.t("stats.volumes.free_unknown", lang: lang)
        }
        return L10n.tf("stats.volumes.free_fmt", lang: lang, available)
    }

    private func failureMessage(for result: ExternalVolumeEjectResult) -> String {
        let reasonText: String
        switch result.failureReason ?? .failed {
        case .inUse:
            reasonText = L10n.t("stats.volumes.err.in_use", lang: lang)
        case .permissionDenied:
            reasonText = L10n.t("stats.volumes.err.permission", lang: lang)
        case .notFound:
            reasonText = L10n.t("stats.volumes.err.not_found", lang: lang)
        case .protectedVolume:
            reasonText = L10n.t("stats.volumes.err.protected", lang: lang)
        case .failed:
            reasonText = result.detail ?? L10n.t("stats.volumes.err.failed", lang: lang)
        }
        return L10n.tf("stats.volumes.eject_failed_fmt", lang: lang, result.name, reasonText)
    }
}
