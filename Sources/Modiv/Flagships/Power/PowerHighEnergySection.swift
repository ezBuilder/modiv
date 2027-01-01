import ModivBrokers
import ModivCore
import SwiftUI

/// Borderless high-energy apps list section embedded in `PowerStudioView`.
/// Displays relative activity score estimates (NOT measured hardware wattage)
/// and requests graceful quit (`NSRunningApplication.terminate()`) only after explicit confirmation.
struct PowerHighEnergySection: View {
    @ObservedObject var viewModel: PowerViewModel
    @ObservedObject var appState: ModivAppState

    @State private var pendingQuitApp: HighEnergyAppSample?

    private var lang: ResolvedLanguage { appState.lang }
    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }
    private func tf(_ key: String, _ args: CVarArg...) -> String {
        String(format: L10n.t(key, lang: lang), arguments: args)
    }

    var body: some View {
        FlagshipSectionCard(
            title: t("power.energy.title"),
            icon: "flame.fill",
            tint: FlagshipPalette.amber,
            headerTrailing: {
                StatusPill(
                    label: t("power.energy.estimate_badge"),
                    icon: "chart.bar.fill",
                    tone: .neutral
                )
            }
        ) {
            Text(t("power.energy.subtitle"))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
                .fixedSize(horizontal: false, vertical: true)

            if viewModel.highEnergyApps.isEmpty {
                Text(t("power.energy.empty"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.quiet)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 6) {
                    ForEach(viewModel.highEnergyApps) { app in
                        HStack(spacing: 10) {
                            Glyph("app.fill", 14)
                                .foregroundStyle(app.activityScore >= 20 ? M.danger : FlagshipPalette.amber)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name)
                                    .font(M.Fonts.body)
                                    .fontWeight(.medium)
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)

                                Text(tf("power.energy.metrics_fmt", app.cpuPercent, app.threads, app.memoryMB))
                                    .font(M.Fonts.caption.monospacedDigit())
                                    .foregroundStyle(M.quiet)
                            }

                            Spacer(minLength: 6)

                            Text(String(format: "%.1f", app.activityScore))
                                .font(M.Fonts.metric.monospacedDigit())
                                .foregroundStyle(app.activityScore >= 20 ? M.danger : FlagshipPalette.amber)
                                .help(t("power.energy.score_label"))

                            Action("xmark.circle", t("power.energy.quit_button"), kind: .soft) {
                                pendingQuitApp = app
                            }
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(M.over, in: M.shape(11))
                    }
                }
            }
        }
        .confirmationDialog(
            pendingQuitApp.map { tf("power.energy.confirm_title", $0.name) } ?? "",
            isPresented: Binding(
                get: { pendingQuitApp != nil },
                set: { if !$0 { pendingQuitApp = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let app = pendingQuitApp {
                Button(t("power.energy.confirm_action"), role: .destructive) {
                    let result = viewModel.requestGracefulQuit(for: app)
                    pendingQuitApp = nil
                    switch result {
                    case .requested:
                        appState.showToast(tf("power.energy.quit_requested_toast", app.name))
                    case .alreadyTerminated:
                        appState.showToast(tf("power.energy.quit_already_gone_toast", app.name))
                    case .blockedSelf, .blockedProtected:
                        appState.showToast(t("power.energy.quit_blocked_toast"))
                    case .failed:
                        appState.showToast(tf("power.energy.quit_failed_toast", app.name))
                    }
                }
            }
            Button(t("power.energy.cancel_action"), role: .cancel) {
                pendingQuitApp = nil
            }
        } message: {
            if let app = pendingQuitApp {
                Text(tf("power.energy.confirm_message", app.name))
            }
        }
    }
}
