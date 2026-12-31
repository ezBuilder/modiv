import SwiftUI
import ModivCore
import ModivBrokers

/// Environment Profiles, Topology Auto-Switch (default OFF), and Honest Profile Apply Report card.
struct DisplayProfilesSectionView: View {
    let lang: ResolvedLanguage
    let profiles: [DisplayEnvironmentProfile]
    let currentTopologyKey: String
    @Binding var newProfileName: String
    @Binding var autoSwitchEnabled: Bool
    let lastReport: DisplayProfileApplyReport?

    let onSaveProfile: () -> Void
    let onToggleAutoSwitch: (Bool) -> Void
    let onBindToggle: (DisplayEnvironmentProfile) -> Void
    let onApplyProfile: (DisplayEnvironmentProfile) -> Void
    let onDeleteProfile: (DisplayEnvironmentProfile) -> Void
    let onDismissReport: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FlagshipSectionCard(
                title: L10n.t("display.prof.title", lang: lang),
                icon: "square.stack.3d.up.fill",
                tint: FlagshipPalette.secondary
            ) {
                HStack(spacing: 8) {
                    Field(
                        hint: L10n.t("display.prof.name_hint", lang: lang),
                        value: $newProfileName,
                        icon: "tag"
                    )
                    Primary(
                        title: L10n.t("display.prof.save", lang: lang),
                        icon: "plus",
                        action: onSaveProfile
                    )
                }

                FlagshipToggleRow(
                    icon: "bolt.horizontal.circle",
                    tint: FlagshipPalette.secondary,
                    title: L10n.t("display.prof.auto_title", lang: lang),
                    subtitle: L10n.t("display.prof.auto_sub", lang: lang),
                    isOn: $autoSwitchEnabled
                ) { next in
                    onToggleAutoSwitch(next)
                }

                if profiles.isEmpty {
                    Text(L10n.t("display.prof.empty", lang: lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                        .padding(.vertical, 4)
                } else {
                    VStack(spacing: 8) {
                        ForEach(profiles) { profile in
                            profileRow(profile)
                        }
                    }
                }
            }

            if let report = lastReport {
                DisplayProfileApplyReportCard(
                    lang: lang,
                    report: report,
                    onDismiss: onDismissReport
                )
            }
        }
    }

    private func profileRow(_ profile: DisplayEnvironmentProfile) -> some View {
        let isBound = profile.boundTopologyKey != nil
        let isBoundToCurrent = isBound && profile.boundTopologyKey == currentTopologyKey

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(profile.name)
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    if isBoundToCurrent {
                        StatusPill(
                            label: L10n.t("display.prof.bound_current", lang: lang),
                            icon: "link",
                            tone: .ok
                        )
                    } else if isBound {
                        StatusPill(
                            label: L10n.t("display.prof.bound_other", lang: lang),
                            icon: "link",
                            tone: .accent
                        )
                    }
                }
                Text(L10n.tf(
                    "display.prof.meta",
                    lang: lang,
                    profile.items.count,
                    profile.updatedAt.formatted(date: .abbreviated, time: .shortened)
                ))
                .font(M.Fonts.caption.monospacedDigit())
                .foregroundStyle(M.sub)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            Action(
                isBound ? "minus.circle" : "link.badge.plus",
                isBound ? L10n.t("display.prof.unbind", lang: lang) : L10n.t("display.prof.bind", lang: lang),
                kind: isBoundToCurrent ? .selected : .soft
            ) {
                onBindToggle(profile)
            }

            Action(
                "checkmark.circle",
                L10n.t("display.prof.apply", lang: lang),
                kind: .selected
            ) {
                onApplyProfile(profile)
            }

            Tool(
                "trash",
                L10n.t("display.prof.delete", lang: lang),
                side: 28
            ) {
                onDeleteProfile(profile)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(M.over, in: M.shape(12))
        .overlay(
            M.shape(12)
                .stroke(isBoundToCurrent ? M.ok.opacity(0.45) : M.sub.opacity(0.14), lineWidth: 1)
        )
    }
}

/// Honest per-monitor, per-attribute apply result card (applied / partial / unsupported / failed / disconnected / protected).
struct DisplayProfileApplyReportCard: View {
    let lang: ResolvedLanguage
    let report: DisplayProfileApplyReport
    let onDismiss: () -> Void

    var body: some View {
        FlagshipSectionCard(
            title: L10n.t("display.report.title", lang: lang),
            icon: "checklist.checked",
            tint: outcomeColor(report.overallStatus),
            headerTrailing: {
                HStack(spacing: 6) {
                    Text(report.timestamp.formatted(date: .omitted, time: .shortened))
                        .font(M.Fonts.mono(10.5))
                        .foregroundStyle(M.sub)
                    Tool(
                        "xmark",
                        L10n.t("display.report.dismiss", lang: lang),
                        side: 24,
                        action: onDismiss
                    )
                }
            }
        ) {
            HStack(spacing: 8) {
                Text(report.profileName)
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)

                StatusPill(
                    label: report.trigger == .autoTopology
                        ? L10n.t("display.report.trigger_auto", lang: lang)
                        : L10n.t("display.report.trigger_manual", lang: lang),
                    icon: report.trigger == .autoTopology ? "bolt.fill" : "hand.tap.fill",
                    tone: .accent
                )

                StatusPill(
                    label: outcomeLabel(report.overallStatus),
                    icon: outcomeIcon(report.overallStatus),
                    tone: outcomeTone(report.overallStatus)
                )

                Spacer(minLength: 0)
            }

            VStack(spacing: 6) {
                ForEach(report.results) { item in
                    resultRow(item)
                }
            }
        }
    }

    private func resultRow(_ item: DisplayProfileDisplayResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: outcomeIcon(item.status))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(outcomeColor(item.status))

                Text(item.displayName)
                    .font(M.Fonts.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)

                Spacer(minLength: 6)

                StatusPill(
                    label: outcomeLabel(item.status),
                    tone: outcomeTone(item.status)
                )
            }

            if item.status != .disconnected && item.status != .protectedByUser {
                HStack(spacing: 6) {
                    attributeBadge(
                        name: L10n.t("display.report.attr.brightness", lang: lang),
                        status: item.brightnessStatus
                    )
                    attributeBadge(
                        name: L10n.t("display.report.attr.contrast", lang: lang),
                        status: item.contrastStatus
                    )
                    attributeBadge(
                        name: L10n.t("display.report.attr.input", lang: lang),
                        status: item.inputStatus
                    )
                    attributeBadge(
                        name: L10n.t("display.report.attr.mode", lang: lang),
                        status: item.modeStatus
                    )
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(M.over, in: M.shape(10))
        .overlay(
            M.shape(10)
                .stroke(outcomeColor(item.status).opacity(0.28), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func attributeBadge(name: String, status: DisplayAttributeApplyStatus) -> some View {
        if status != .notApplicable {
            HStack(spacing: 4) {
                Image(systemName: attributeIcon(status))
                    .font(.system(size: 9, weight: .bold))
                Text(name)
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(attributeColor(status))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(attributeColor(status).opacity(0.12), in: Capsule())
        }
    }

    private func outcomeLabel(_ status: DisplayApplyOutcomeStatus) -> String {
        switch status {
        case .applied: return L10n.t("display.report.status.applied", lang: lang)
        case .partial: return L10n.t("display.report.status.partial", lang: lang)
        case .unsupported: return L10n.t("display.report.status.unsupported", lang: lang)
        case .failed: return L10n.t("display.report.status.failed", lang: lang)
        case .disconnected: return L10n.t("display.report.status.disconnected", lang: lang)
        case .protectedByUser: return L10n.t("display.report.status.protected", lang: lang)
        }
    }

    private func outcomeIcon(_ status: DisplayApplyOutcomeStatus) -> String {
        switch status {
        case .applied: return "checkmark.circle.fill"
        case .partial: return "exclamationmark.circle.fill"
        case .unsupported: return "slash.circle"
        case .failed: return "xmark.octagon.fill"
        case .disconnected: return "display.trianglebadge.exclamationmark"
        case .protectedByUser: return "hand.raised.fill"
        }
    }

    private func outcomeTone(_ status: DisplayApplyOutcomeStatus) -> StatusPill.Tone {
        switch status {
        case .applied: return .ok
        case .partial: return .warn
        case .unsupported, .disconnected: return .neutral
        case .failed: return .danger
        case .protectedByUser: return .accent
        }
    }

    private func outcomeColor(_ status: DisplayApplyOutcomeStatus) -> Color {
        switch status {
        case .applied: return M.ok
        case .partial: return FlagshipPalette.amber
        case .unsupported, .disconnected: return M.sub
        case .failed: return FlagshipPalette.rose
        case .protectedByUser: return M.accent
        }
    }

    private func attributeIcon(_ status: DisplayAttributeApplyStatus) -> String {
        switch status {
        case .applied, .unchanged: return "checkmark"
        case .unsupported: return "minus"
        case .failed: return "xmark"
        case .skippedUserProtected: return "hand.raised"
        case .notApplicable: return "circle"
        }
    }

    private func attributeColor(_ status: DisplayAttributeApplyStatus) -> Color {
        switch status {
        case .applied, .unchanged: return M.ok
        case .unsupported: return M.sub
        case .failed: return FlagshipPalette.rose
        case .skippedUserProtected: return M.accent
        case .notApplicable: return M.sub
        }
    }
}
