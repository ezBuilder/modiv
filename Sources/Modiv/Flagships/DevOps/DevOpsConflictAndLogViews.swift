import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - Port Conflict Cause Card

struct DevOpsPortConflictCard: View {
    let conflicts: [PortConflictGroup]
    let lang: ResolvedLanguage
    let onTerminate: (ListeningPortEntry) -> Void

    var body: some View {
        FlagshipSectionCard(
            title: L10n.t("devops.conflict.card_title", lang: lang),
            icon: "exclamationmark.triangle.fill",
            tint: FlagshipPalette.rose,
            headerTrailing: {
                StatusPill(
                    label: L10n.tf("devops.conflict.count_badge", lang: lang, conflicts.count),
                    icon: "exclamationmark.triangle",
                    tone: .danger
                )
            }
        ) {
            VStack(spacing: 10) {
                ForEach(conflicts) { group in
                    conflictRow(group)
                }
            }
        }
    }

    private func conflictRow(_ group: PortConflictGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(verbatim: ":\(group.port)")
                    .font(.system(size: 13, weight: .bold, design: .monospaced).monospacedDigit())
                    .foregroundStyle(M.danger)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(M.danger.opacity(0.14), in: M.shape(7))

                Text(verbatim: group.protocolType)
                    .font(M.Fonts.mono(10))
                    .foregroundStyle(M.sub)

                StatusPill(
                    label: conflictReasonLabel(group),
                    icon: group.isDualStackShadowing ? "network" : "exclamationmark.circle",
                    tone: .warn
                )
                Spacer(minLength: 4)
            }

            if !group.entries.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.t("devops.conflict.processes_label", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.quiet)

                    ForEach(group.entries) { entry in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(verbatim: entry.processName)
                                        .font(M.Fonts.label)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(M.ink)
                                    Text(verbatim: "PID \(entry.pid)")
                                        .font(M.Fonts.mono(10))
                                        .foregroundStyle(M.sub)
                                    Text(verbatim: entry.address)
                                        .font(M.Fonts.mono(10))
                                        .foregroundStyle(M.quiet)
                                    if entry.addresses.count > 1 {
                                        StatusPill(
                                            label: L10n.t("devops.ports.dual_stack", lang: lang),
                                            tone: .accent
                                        )
                                    }
                                }
                                if entry.parentPID > 0 && !entry.parentProcessName.isEmpty {
                                    Text(L10n.tf("devops.ports.parent_process", lang: lang, entry.parentProcessName, Int(entry.parentPID)))
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.sub)
                                }
                            }
                            Spacer(minLength: 4)
                            if entry.ownedByCurrentUser {
                                Action("stop.fill", L10n.t("devops.action.stop", lang: lang), kind: .destructive) {
                                    onTerminate(entry)
                                }
                            } else {
                                StatusPill(label: L10n.t("devops.ports.system_badge", lang: lang), icon: "lock.fill", tone: .neutral)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(M.card, in: M.shape(8))
                    }
                }
            }

            if !group.linkedContainers.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.t("devops.conflict.containers_label", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.quiet)

                    FlowChipLayout(spacing: 6, rowSpacing: 5) {
                        ForEach(group.linkedContainers) { link in
                            HStack(spacing: 5) {
                                Glyph("shippingbox.fill", 10)
                                    .foregroundStyle(FlagshipPalette.cyan)
                                Text(verbatim: link.composeProject.map { "\($0)/\(link.containerName)" } ?? link.containerName)
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.ink)
                                Text(verbatim: "\(link.publicPort)->\(link.privatePort)")
                                    .font(M.Fonts.mono(10))
                                    .foregroundStyle(M.sub)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(M.card, in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(M.over, in: M.shape(11))
    }

    private func conflictReasonLabel(_ group: PortConflictGroup) -> String {
        if group.isDualStackShadowing {
            return L10n.t("devops.conflict.dual_stack_shadow", lang: lang)
        }
        if !group.linkedContainers.filter(\.isRunning).isEmpty && !group.entries.isEmpty {
            return L10n.t("devops.conflict.host_container", lang: lang)
        }
        return L10n.t("devops.conflict.multi_process", lang: lang)
    }
}

// MARK: - Live Container Logs Panel

struct DevOpsLiveLogPanel: View {
    @ObservedObject var store: DevOpsStudioStore
    @ObservedObject var appState: ModivAppState
    let container: DockerContainerInfo

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        let filteredLines = store.logBuffer.filtered(query: store.logSearchQuery, stream: store.logStreamFilter)

        FlagshipSectionCard(
            title: L10n.tf("devops.logs.title", lang: lang, container.name),
            icon: "terminal.fill",
            tint: FlagshipPalette.primary,
            headerTrailing: {
                HStack(spacing: 6) {
                    StatusPill(label: stateLabel, tone: stateTone)
                    StatusPill(label: L10n.t("devops.logs.local_socket_only", lang: lang), tone: .neutral)

                    Tool(
                        store.isLogPaused ? "play.fill" : "pause.fill",
                        store.isLogPaused ? L10n.t("devops.logs.resume", lang: lang) : L10n.t("devops.logs.pause", lang: lang),
                        selected: store.isLogPaused,
                        side: 24
                    ) {
                        store.toggleLogPause()
                    }
                    Tool("arrow.clockwise", L10n.t("devops.action.refresh", lang: lang), side: 24) {
                        store.startLiveLogs(for: container)
                    }
                    Tool("trash", L10n.t("devops.logs.clear", lang: lang), side: 24) {
                        store.clearLogs()
                    }
                    Tool("doc.on.doc", L10n.t("devops.logs.copy", lang: lang), side: 24) {
                        let text = filteredLines.map(\.text).joined(separator: "\n")
                        ClipboardProBroker.shared.copyPlainString(text)
                        appState.showToast(L10n.t("devops.logs.copied", lang: lang))
                    }
                    Tool("xmark", L10n.t("devops.action.close", lang: lang), side: 24) {
                        store.closeLogs()
                    }
                }
            }
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Field(
                        hint: L10n.t("devops.logs.search_placeholder", lang: lang),
                        value: $store.logSearchQuery,
                        icon: "magnifyingglass"
                    )
                    .frame(maxWidth: 260)

                    HStack(spacing: 4) {
                        streamFilterChip(label: L10n.t("devops.logs.all_streams", lang: lang), stream: nil)
                        streamFilterChip(label: "stdout", stream: .stdout)
                        streamFilterChip(label: "stderr", stream: .stderr)
                    }

                    Spacer(minLength: 4)

                    Text(L10n.tf(
                        "devops.logs.buffer_status",
                        lang: lang,
                        store.logBuffer.lines.count,
                        store.logBuffer.maxLines,
                        M.formatBytes(Int64(store.logBuffer.currentBytes))
                    ))
                    .font(M.Fonts.mono(10))
                    .foregroundStyle(M.quiet)
                }

                if store.logStreamState == .connecting && store.logBuffer.lines.isEmpty {
                    Text(L10n.t("devops.logs.loading", lang: lang))
                        .font(M.Fonts.mono(11))
                        .foregroundStyle(M.sub)
                        .padding(.vertical, 12)
                } else if store.logBuffer.lines.isEmpty {
                    Text(L10n.t("devops.logs.empty", lang: lang))
                        .font(M.Fonts.mono(11))
                        .foregroundStyle(M.quiet)
                        .padding(.vertical, 12)
                } else if filteredLines.isEmpty {
                    Text(L10n.t("devops.logs.no_matches", lang: lang))
                        .font(M.Fonts.mono(11))
                        .foregroundStyle(M.quiet)
                        .padding(.vertical, 12)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(filteredLines) { line in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(verbatim: line.stream == .stderr ? "ERR" : "OUT")
                                        .font(M.Fonts.mono(9))
                                        .foregroundStyle(line.stream == .stderr ? M.danger : M.sub)
                                        .frame(width: 26, alignment: .leading)
                                    Text(verbatim: line.text)
                                        .font(M.Fonts.mono(10.5))
                                        .foregroundStyle(line.stream == .stderr ? M.danger : M.ink)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        .padding(10)
                    }
                    .frame(height: 230)
                    .background(M.over, in: M.shape(11))
                }

                if store.logBuffer.droppedLineCount > 0 {
                    Text(L10n.tf("devops.logs.dropped_notice", lang: lang, store.logBuffer.droppedLineCount))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.quiet)
                }
            }
        }
        .onDisappear {
            store.stopLogStream()
        }
    }

    private func streamFilterChip(label: String, stream: DockerLogStreamKind?) -> some View {
        let selected = (store.logStreamFilter == stream)
        return Button {
            store.logStreamFilter = stream
        } label: {
            Text(label)
                .font(M.Fonts.caption)
                .foregroundStyle(selected ? M.selectedInk : M.sub)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(selected ? M.selectedRow : M.over, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var stateLabel: String {
        if store.isLogPaused {
            return L10n.t("devops.logs.paused", lang: lang)
        }
        switch store.logStreamState {
        case .idle, .ended:
            return L10n.t("devops.logs.ended", lang: lang)
        case .connecting:
            return L10n.t("devops.logs.connecting", lang: lang)
        case .streaming:
            return L10n.t("devops.logs.live", lang: lang)
        case .paused:
            return L10n.t("devops.logs.paused", lang: lang)
        case .failed:
            return L10n.t("devops.logs.failed", lang: lang)
        }
    }

    private var stateTone: StatusPill.Tone {
        if store.isLogPaused { return .warn }
        switch store.logStreamState {
        case .streaming: return .ok
        case .connecting: return .accent
        case .failed: return .danger
        case .idle, .ended, .paused: return .neutral
        }
    }
}
