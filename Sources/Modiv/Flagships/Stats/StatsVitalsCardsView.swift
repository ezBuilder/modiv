// Modiv Vitals Question-Action Diagnosis Cards UI.
// Card question-action structure references Cloche (MIT License), re-architected
// with Modiv's borderless Liquid Glass design system, 0-Polling lifecycle,
// external volume safe eject, bidirectional network quality, and read-only privacy summary.

import AppKit
import ModivBrokers
import ModivCore
import Network
import SwiftUI

struct StatsVitalsCardsView: View {
    @ObservedObject var viewModel: StatsViewModel
    var lang: ResolvedLanguage? = nil
    var compact: Bool = false
    var isNarrow: Bool = false
    var onActionFeedback: ((String) -> Void)? = nil

    @Environment(\.appLanguage) private var envLang

    private var resolvedLang: ResolvedLanguage { lang ?? envLang }
    private var isKorean: Bool { resolvedLang == .ko }

    var body: some View {
        let cards = orderedDiagnoses
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            if compact {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(cards) { card in
                        vitalsCardView(card)
                    }
                }
            } else {
                let columns = Array(
                    repeating: GridItem(.flexible(minimum: 0), spacing: 12, alignment: .top),
                    count: isNarrow ? 1 : 2
                )
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(cards) { card in
                        vitalsCardView(card)
                            .frame(maxHeight: .infinity, alignment: .top)
                    }
                }
            }

            privacyAccessReadOnlyCard
        }
    }

    private var orderedDiagnoses: [StatsVitalsCardDiagnosis] {
        let order: [StatsVitalsCardKind] = [.storage, .memory, .cpu, .network]
        return order.compactMap { kind in
            viewModel.vitalsDiagnosis(for: kind)
        }
    }

    // MARK: - Single Vitals Card (3-Tier Question-Action Layout)

    @ViewBuilder
    private func vitalsCardView(_ card: StatsVitalsCardDiagnosis) -> some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            // (a) Status: Is it okay? (StatusPill + plain-language verdict + tabular metric)
            cardHeader(card)

            // (b) Who is using it / Current breakdown
            cardBody(card)

            if !compact {
                Spacer(minLength: 0)
            }

            // (c) What can I do? (Immediate actions)
            cardActions(card)
        }
        .padding(compact ? 11 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(VitalsCardSurfaceModifier(compact: compact))
    }

    private func cardHeader(_ card: StatsVitalsCardDiagnosis) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Glyph(iconName(for: card.kind), compact ? 12 : 13.5)
                    .foregroundStyle(accentColor(for: card.kind))

                Text(cardTitle(for: card.kind))
                    .font(compact ? M.Fonts.label : M.Fonts.title)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)

                StatusPill(
                    label: localizedHeadline(for: card),
                    tone: pillTone(for: card.verdict)
                )

                Spacer(minLength: 4)

                Text(primaryMetricText(for: card.kind))
                    .font(M.Fonts.metric)
                    .foregroundStyle(metricColor(for: card.verdict))
                    .lineLimit(1)
            }

            Text(cardDetailText(for: card))
                .font(M.Fonts.caption.monospacedDigit())
                .foregroundStyle(M.sub)
                .lineLimit(compact ? 2 : 2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func cardBody(_ card: StatsVitalsCardDiagnosis) -> some View {
        switch card.kind {
        case .storage:
            storageCardBody(card)
        case .memory:
            topAppsSection(card.topApps, kind: .memory)
        case .cpu:
            topAppsSection(card.topApps, kind: .cpu)
        case .network:
            networkCardBody
        }
    }

    @ViewBuilder
    private func cardActions(_ card: StatsVitalsCardDiagnosis) -> some View {
        switch card.kind {
        case .storage:
            storageCardActions
        case .memory, .cpu:
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                vitalsActionButton(
                    icon: "waveform.path.ecg.rectangle",
                    title: isKorean ? "활성 상태 보기" : "Activity Monitor",
                    kind: .plain
                ) {
                    _ = viewModel.openActivityMonitor()
                }
            }
        case .network:
            networkCardActions
        }
    }

    // MARK: - Storage Card Content & Actions

    private func storageCardBody(_ card: StatsVitalsCardDiagnosis) -> some View {
        let snap = viewModel.snapshot
        let total = max(0.1, snap.diskTotalGB)
        let usedFraction = min(1.0, max(0.0, (total - snap.diskFreeGB) / total))
        let freeRatio = snap.diskTotalGB > 0 ? (snap.diskFreeGB / snap.diskTotalGB) : 1.0
        let isLowDisk = snap.diskTotalGB > 0 && (freeRatio < 0.10 || snap.diskFreeGB < 15.0)
        let barColor: Color = card.verdict == .critical ? M.danger : (card.verdict == .caution ? M.warn : FlagshipPalette.primary)
        let visibleVolumes = compact ? Array(viewModel.externalVolumes.prefix(2)) : viewModel.externalVolumes

        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(M.over)
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(6, geo.size.width * usedFraction))
                }
            }
            .frame(height: compact ? 6 : 8)

            if isLowDisk {
                HStack(spacing: 5) {
                    Glyph("exclamationmark.triangle.fill", 11)
                        .foregroundStyle(M.danger)
                    Text(isKorean ? "여유 공간 10% 미만 — 불필요한 파일 정리 권장" : "Under 10% free — free up disk space soon")
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.danger)
                        .lineLimit(1)
                }
            }

            if let banner = viewModel.externalVolumesSummaryBanner {
                HStack(spacing: 6) {
                    Glyph(banner.isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill", 11)
                        .foregroundStyle(banner.isWarning ? M.warn : M.ok)
                    Text(externalBannerText(banner))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Tool("xmark", isKorean ? "닫기" : "Dismiss", side: 18) {
                        viewModel.dismissExternalVolumesBanner()
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background((banner.isWarning ? M.warn : M.ok).opacity(0.12), in: M.shape(8))
            }

            if !visibleVolumes.isEmpty {
                VStack(spacing: 5) {
                    ForEach(visibleVolumes) { volume in
                        externalVolumeCompactRow(volume)
                    }
                }
            } else if !compact {
                HStack(spacing: 6) {
                    Glyph("externaldrive.badge.minus", 11.5)
                        .foregroundStyle(M.quiet)
                    Text(isKorean ? "연결된 외장 볼륨 없음" : "No external volumes mounted")
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.quiet)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(M.over, in: M.shape(9))
            }
        }
    }

    private func externalVolumeCompactRow(_ volume: ExternalVolumeInfo) -> some View {
        let isEjecting = viewModel.ejectingVolumePaths.contains(volume.path)
        let hasFailure = viewModel.volumeEjectFailures[volume.path] != nil

        return HStack(spacing: 8) {
            Glyph(volume.kind == .diskImage ? "opticaldiscdrive.fill" : "externaldrive.fill", 12)
                .foregroundStyle(hasFailure ? M.warn : FlagshipPalette.primary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(volume.name)
                    .font(M.Fonts.label)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                if let avail = volume.formattedAvailable {
                    Text(isKorean ? "\(avail) 여유" : "\(avail) free")
                        .font(M.Fonts.caption.monospacedDigit())
                        .foregroundStyle(M.muted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Button {
                viewModel.ejectExternalVolume(volume)
            } label: {
                HStack(spacing: 4) {
                    if isEjecting {
                        ProgressView().controlSize(.mini)
                    } else {
                        Glyph("eject.fill", 10)
                    }
                    Text(isKorean ? "추출" : "Eject")
                        .font(M.Fonts.caption)
                        .fontWeight(.medium)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .buttonStyle(TapStyle(kind: .soft, radius: 7))
            .disabled(isEjecting || viewModel.externalVolumesEjectingAll)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(M.over, in: M.shape(9))
    }

    private var storageCardActions: some View {
        HStack(spacing: 6) {
            if viewModel.externalVolumes.count > 1 {
                vitalsActionButton(
                    icon: "eject.fill",
                    title: isKorean
                        ? "모두 추출 (\(viewModel.externalVolumes.count))"
                        : "Eject All (\(viewModel.externalVolumes.count))",
                    kind: .soft,
                    disabled: viewModel.externalVolumesEjectingAll || !viewModel.ejectingVolumePaths.isEmpty
                ) {
                    viewModel.ejectAllExternalVolumes()
                }
            }

            Spacer(minLength: 0)

            vitalsActionButton(
                icon: "gearshape",
                title: isKorean ? "저장 공간 설정" : "Storage Settings",
                kind: .plain
            ) {
                _ = viewModel.openSystemStorageSettings()
            }
        }
    }

    // MARK: - Memory & CPU Top 3 Responsible Apps

    private func topAppsSection(_ apps: [StatsAppAttribution], kind: StatsVitalsCardKind) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if apps.isEmpty {
                HStack(spacing: 6) {
                    Glyph("checkmark.circle", 11.5)
                        .foregroundStyle(M.quiet)
                    Text(isKorean ? "주요 앱 집계 대기 중" : "Waiting for app attribution")
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.quiet)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(M.over, in: M.shape(9))
            } else {
                ForEach(apps.prefix(3)) { app in
                    VitalsAppRow(
                        app: app,
                        metricText: kind == .memory ? formatAppMemory(app.memoryBytes) : formatAppCPU(app.cpuPercent),
                        compact: compact,
                        isKorean: isKorean,
                        onShow: {
                            let ok = viewModel.showApp(app)
                            if ok {
                                onActionFeedback?(isKorean ? "\(app.name) 창으로 이동했습니다" : "Switched to \(app.name)")
                            }
                        },
                        onQuit: {
                            let result = viewModel.quitApp(app)
                            switch result {
                            case .succeeded:
                                onActionFeedback?(isKorean ? "\(app.name) 종료 요청됨" : "Quit requested for \(app.name)")
                            case .blockedProtectedApp:
                                onActionFeedback?(isKorean ? "시스템 보호 앱은 종료할 수 없습니다" : "Protected system app cannot be quit")
                            case .appNotFound:
                                onActionFeedback?(isKorean ? "실행 중인 앱을 찾지 못했습니다" : "Running app not found")
                            case .failed(let detail):
                                onActionFeedback?(isKorean ? "종료 실패: \(detail)" : "Quit failed: \(detail)")
                            }
                        },
                        onOpenActivityMonitor: {
                            _ = viewModel.openActivityMonitor()
                        }
                    )
                }
            }
        }
    }

    // MARK: - Network Card Content & Actions

    private var networkCardBody: some View {
        let latest = viewModel.networkQualityHistory.first
        let snap = viewModel.snapshot.network

        return VStack(alignment: .leading, spacing: 6) {
            if viewModel.networkQualityRunning {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.mini)
                    Text(isKorean ? "양방향 네트워크 속도 측정 중..." : "Measuring bidirectional speed...")
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(M.over, in: M.shape(9))
            } else if let latest {
                let interp = StatsVitalsDiagnoser.interpretDownloadSpeed(mbps: latest.downloadMbps)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Glyph("arrow.down.circle.fill", 11)
                                .foregroundStyle(FlagshipPalette.secondary)
                            Text(String(format: "%.1f Mbps", latest.downloadMbps))
                                .font(M.Fonts.metric)
                                .foregroundStyle(M.ink)
                        }
                        HStack(spacing: 4) {
                            Glyph("arrow.up.circle.fill", 11)
                                .foregroundStyle(FlagshipPalette.indigo)
                            Text(String(format: "%.1f Mbps", latest.uploadMbps))
                                .font(M.Fonts.metric)
                                .foregroundStyle(M.ink)
                        }
                        if let rpm = latest.responsivenessRPM {
                            Spacer(minLength: 2)
                            Text(String(format: "%.0f RPM", rpm))
                                .font(M.Fonts.caption.monospacedDigit())
                                .foregroundStyle(M.sub)
                        }
                    }

                    Text(localizedSpeedInterpretation(interp))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(M.over, in: M.shape(9))
            } else {
                HStack(spacing: 8) {
                    Glyph("speedometer", 11.5)
                        .foregroundStyle(M.quiet)
                    Text(
                        String(
                            format: isKorean ? "실시간 D %.1f · U %.1f MB/s" : "Live D %.1f · U %.1f MB/s",
                            snap.downloadMBps,
                            snap.uploadMBps
                        )
                    )
                    .font(M.Fonts.caption.monospacedDigit())
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(M.over, in: M.shape(9))
            }
        }
    }

    private var networkCardActions: some View {
        HStack(spacing: 6) {
            if viewModel.networkQualityRunning {
                vitalsActionButton(
                    icon: "xmark",
                    title: isKorean ? "측정 취소" : "Cancel",
                    kind: .destructive
                ) {
                    viewModel.cancelNetworkQualityTest()
                }
            } else {
                vitalsActionButton(
                    icon: "speedometer",
                    title: isKorean ? "속도 측정" : "Speed Test",
                    kind: .primary
                ) {
                    viewModel.runNetworkQualityTest()
                }
            }

            vitalsActionButton(
                icon: "antenna.radiowaves.left.and.right",
                title: viewModel.networkReachabilityChecking
                    ? (isKorean ? "확인 중" : "Checking")
                    : (isKorean ? "도달성 확인" : "Check Link"),
                kind: .soft,
                disabled: viewModel.networkReachabilityChecking
            ) {
                viewModel.checkNetworkReachability()
            }

            Spacer(minLength: 0)

            if !compact {
                vitalsActionButton(
                    icon: "waveform.path.ecg.rectangle",
                    title: isKorean ? "활성 상태 보기" : "Activity Monitor",
                    kind: .plain
                ) {
                    _ = viewModel.openActivityMonitor()
                }
            }
        }
    }

    // MARK: - Read-Only Privacy & Access Card

    private var privacyAccessReadOnlyCard: some View {
        let summary = viewModel.privacyAccessSummary

        return VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            HStack(spacing: 6) {
                Glyph("lock.shield.fill", compact ? 12 : 13.5)
                    .foregroundStyle(summary.isAnyHardwareActive ? M.danger : FlagshipPalette.secondary)

                Text(isKorean ? "프라이버시 · 접근 현황" : "Privacy & Access")
                    .font(compact ? M.Fonts.label : M.Fonts.title)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)

                StatusPill(
                    label: isKorean ? "읽기 전용" : "Read-only",
                    tone: .neutral
                )

                Spacer(minLength: 4)
            }

            FlowChipLayout(spacing: 6, rowSpacing: 6) {
                StatusPill(
                    label: summary.cameraActive
                        ? (isKorean ? "카메라 사용 중" : "Camera Live")
                        : (isKorean ? "카메라 대기" : "Camera Idle"),
                    icon: "video.fill",
                    tone: summary.cameraActive ? .danger : .ok
                )
                StatusPill(
                    label: summary.microphoneActive
                        ? (isKorean ? "마이크 사용 중" : "Mic Live")
                        : (isKorean ? "마이크 대기" : "Mic Idle"),
                    icon: "mic.fill",
                    tone: summary.microphoneActive ? .warn : .ok
                )
                StatusPill(
                    label: summary.currentProcessAccessibilityTrusted
                        ? (isKorean ? "손쉬운 사용 허용" : "Accessibility OK")
                        : (isKorean ? "손쉬운 사용 미허용" : "Accessibility Off"),
                    icon: "hand.raised.fill",
                    tone: summary.currentProcessAccessibilityTrusted ? .accent : .neutral
                )
                StatusPill(
                    label: summary.currentProcessInputMonitoringTrusted
                        ? (isKorean ? "입력 감시 허용" : "Input Mon. OK")
                        : (isKorean ? "입력 감시 미허용" : "Input Mon. Off"),
                    icon: "keyboard",
                    tone: summary.currentProcessInputMonitoringTrusted ? .accent : .neutral
                )
            }

            if !summary.observedApps.isEmpty {
                VStack(spacing: 5) {
                    ForEach(summary.observedApps.prefix(compact ? 3 : 6)) { entry in
                        HStack(spacing: 8) {
                            AppIconView(
                                bundleIdentifier: entry.bundleIdentifier,
                                bundlePath: entry.bundlePath,
                                size: compact ? 16 : 18
                            )

                            Text(entry.name)
                                .font(M.Fonts.label)
                                .foregroundStyle(M.ink)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            HStack(spacing: 4) {
                                ForEach(entry.capabilities, id: \.self) { cap in
                                    StatusPill(
                                        label: capabilityLabel(cap),
                                        tone: capabilityTone(cap)
                                    )
                                }
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(M.over, in: M.shape(9))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if let pid = entry.pid {
                                _ = viewModel.showApp(pid: pid)
                            }
                        }
                    }
                }
            } else {
                Text(
                    isKorean
                        ? "실시간 카메라·마이크 활성 앱 및 접근성 권한 상태를 읽기 전용으로 표시합니다."
                        : "Displays live camera/mic activity and accessibility permission status in read-only mode."
                )
                .font(M.Fonts.caption)
                .foregroundStyle(M.quiet)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(compact ? 11 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(VitalsCardSurfaceModifier(compact: compact))
    }

    // MARK: - Helpers

    private func vitalsActionButton(
        icon: String,
        title: String,
        kind: TapStyle.Kind,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Glyph(icon, 10.5)
                Text(title)
                    .font(M.Fonts.caption)
                    .fontWeight(kind == .primary ? .semibold : .medium)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
        }
        .buttonStyle(TapStyle(kind: kind, radius: 8))
        .disabled(disabled)
    }

    private func iconName(for kind: StatsVitalsCardKind) -> String {
        switch kind {
        case .storage: return "internaldrive.fill"
        case .memory: return "memorychip.fill"
        case .cpu: return "cpu.fill"
        case .network: return "network"
        }
    }

    private func accentColor(for kind: StatsVitalsCardKind) -> Color {
        switch kind {
        case .storage: return FlagshipPalette.primary
        case .memory: return FlagshipPalette.secondary
        case .cpu: return FlagshipPalette.amber
        case .network: return FlagshipPalette.indigo
        }
    }

    private func cardTitle(for kind: StatsVitalsCardKind) -> String {
        switch kind {
        case .storage: return isKorean ? "저장 공간" : "Storage"
        case .memory: return isKorean ? "메모리" : "Memory"
        case .cpu: return "CPU"
        case .network: return isKorean ? "네트워크" : "Network"
        }
    }

    private func pillTone(for verdict: StatsVitalsVerdict) -> StatusPill.Tone {
        switch verdict {
        case .good: return .ok
        case .caution: return .warn
        case .critical: return .danger
        case .unknown: return .neutral
        }
    }

    private func metricColor(for verdict: StatsVitalsVerdict) -> Color {
        switch verdict {
        case .good: return M.ink
        case .caution: return M.warn
        case .critical: return M.danger
        case .unknown: return M.sub
        }
    }

    private func primaryMetricText(for kind: StatsVitalsCardKind) -> String {
        let snap = viewModel.snapshot
        switch kind {
        case .storage:
            guard snap.diskTotalGB > 0 else { return "--" }
            return String(format: "%.0f GB", snap.diskFreeGB)
        case .memory:
            guard snap.memoryTotalGB > 0 else { return "--" }
            return String(format: "%.1f / %.0f GB", snap.memoryUsedGB, snap.memoryTotalGB)
        case .cpu:
            return String(format: "%.0f%%", snap.cpuPercent)
        case .network:
            if let latest = viewModel.networkQualityHistory.first {
                return String(format: "%.0f Mbps", latest.downloadMbps)
            }
            return String(format: "%.1f MB/s", snap.network.downloadMBps + snap.network.uploadMBps)
        }
    }

    private func localizedHeadline(for card: StatsVitalsCardDiagnosis) -> String {
        if isKorean {
            return card.headline
        }
        switch card.headlineKey {
        case "stats.vitals.storage.good": return "Plenty of Space"
        case "stats.vitals.storage.caution": return "Getting Full"
        case "stats.vitals.storage.critical": return "Low Storage"
        case "stats.vitals.storage.unknown": return "Unavailable"
        case "stats.vitals.memory.good": return "Healthy"
        case "stats.vitals.memory.caution": return "Under Pressure"
        case "stats.vitals.memory.critical": return "Memory Critical"
        case "stats.vitals.memory.unknown": return "Unavailable"
        case "stats.vitals.cpu.good": return "Calm"
        case "stats.vitals.cpu.caution": return "Busy"
        case "stats.vitals.cpu.critical": return "Overloaded"
        case "stats.vitals.cpu.unknown": return "Unavailable"
        case "stats.vitals.network.online": return "Online"
        case "stats.vitals.network.no_internet": return "No Internet"
        case "stats.vitals.network.offline": return "Offline"
        case "stats.vitals.network.checking": return "Checking"
        default: return card.headline
        }
    }

    private func cardDetailText(for card: StatsVitalsCardDiagnosis) -> String {
        if isKorean {
            return card.detail
        }
        let snap = viewModel.snapshot
        switch card.kind {
        case .storage:
            guard snap.diskTotalGB > 0 else { return "Startup disk capacity unavailable" }
            let pct = Int(((snap.diskFreeGB / snap.diskTotalGB) * 100.0).rounded())
            let ext = viewModel.externalVolumes.isEmpty ? "" : " · \(viewModel.externalVolumes.count) external"
            return String(format: "%.1f / %.0f GB free (%d%%)%@", snap.diskFreeGB, snap.diskTotalGB, pct, ext)
        case .memory:
            guard snap.memoryTotalGB > 0 else { return "Checking memory usage" }
            return String(format: "%.1f / %.0f GB used · Swap %.1f GB", snap.memoryUsedGB, snap.memoryTotalGB, snap.swapUsedGB)
        case .cpu:
            let usage = "\(Int(snap.cpuPercent.rounded()))% active"
            switch snap.thermalState {
            case "fair": return "\(usage) · Warm"
            case "serious": return "\(usage) · Thermal throttling risk"
            case "critical": return "\(usage) · High temperature"
            default: return usage
            }
        case .network:
            let reach = StatsVitalsDiagnoser.resolveReachability(
                pathStatus: viewModel.networkPathStatus,
                captiveOutcome: viewModel.networkCaptiveOutcome
            )
            var parts: [String] = []
            switch reach {
            case .online:
                if case .reachable(let ms) = viewModel.networkCaptiveOutcome {
                    parts.append("Reachable (\(ms) ms)")
                } else {
                    parts.append("Connected")
                }
            case .noInternet:
                parts.append("Interface up, no internet")
            case .offline:
                parts.append("No active network")
            case .checking:
                parts.append("Checking path status")
            }
            if let latest = viewModel.networkQualityHistory.first {
                let interp = StatsVitalsDiagnoser.interpretDownloadSpeed(mbps: latest.downloadMbps)
                parts.append(localizedSpeedInterpretation(interp))
            }
            if !snap.network.primaryInterface.isEmpty {
                parts.append(snap.network.primaryInterface)
            }
            return parts.joined(separator: " · ")
        }
    }

    private func localizedSpeedInterpretation(_ interp: StatsSpeedInterpretation) -> String {
        if isKorean {
            return interp.summary
        }
        switch interp.tier {
        case .slow: return "Slow — basic messaging only"
        case .basic: return "Basic — web & video calls"
        case .comfortable: return "Comfortable — smooth streaming & work"
        case .abundant: return "Fast — 4K & large transfers ready"
        }
    }

    private func externalBannerText(_ banner: ExternalVolumeBannerMessage) -> String {
        switch banner.kind {
        case .ejectedOne(let name):
            return isKorean ? "\(name) 안전하게 추출됨" : "Safely ejected \(name)"
        case .batchResult(let succeeded, let failed):
            if failed == 0 {
                return isKorean ? "외장 볼륨 \(succeeded)개 모두 추출됨" : "Ejected \(succeeded) volumes"
            }
            return isKorean ? "\(succeeded)개 추출됨 · \(failed)개 실패" : "Ejected \(succeeded) · \(failed) failed"
        }
    }

    private func formatAppMemory(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 0.1 {
            return String(format: "%.1f GB", gb)
        }
        let mb = Double(bytes) / 1_048_576.0
        return String(format: "%.0f MB", mb)
    }

    private func formatAppCPU(_ percent: Double) -> String {
        if percent >= 10 {
            return String(format: "%.0f%%", percent)
        }
        return String(format: "%.1f%%", percent)
    }

    private func capabilityLabel(_ cap: StatsPrivacyCapability) -> String {
        switch cap {
        case .camera: return isKorean ? "카메라" : "Camera"
        case .microphone: return isKorean ? "마이크" : "Mic"
        case .accessibility: return isKorean ? "손쉬운 사용" : "Accessibility"
        case .inputMonitoring: return isKorean ? "입력 감시" : "Input"
        }
    }

    private func capabilityTone(_ cap: StatsPrivacyCapability) -> StatusPill.Tone {
        switch cap {
        case .camera: return .danger
        case .microphone: return .warn
        case .accessibility, .inputMonitoring: return .accent
        }
    }
}

// MARK: - Supporting Subviews

private struct VitalsCardSurfaceModifier: ViewModifier {
    let compact: Bool

    func body(content: Content) -> some View {
        if compact {
            content.background(M.cell, in: M.shape(14))
        } else {
            content.elevatedCard(16)
        }
    }
}

private struct VitalsAppRow: View {
    let app: StatsAppAttribution
    let metricText: String
    let compact: Bool
    let isKorean: Bool
    let onShow: () -> Void
    let onQuit: () -> Void
    let onOpenActivityMonitor: () -> Void

    @State private var hovered = false

    private var canQuit: Bool {
        StatsAppQuickAction.canQuit(app)
    }

    var body: some View {
        HStack(spacing: 7) {
            AppIconView(
                bundleIdentifier: app.bundleIdentifier,
                bundlePath: app.bundlePath,
                size: compact ? 16 : 18
            )

            HStack(spacing: 4) {
                Text(app.name)
                    .font(M.Fonts.label)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                if app.processCount > 1 {
                    Text("×\(app.processCount)")
                        .font(M.Fonts.caption.monospacedDigit())
                        .foregroundStyle(M.quiet)
                }
            }

            Spacer(minLength: 4)

            Text(metricText)
                .font(M.Fonts.metric)
                .foregroundStyle(M.sub)
                .lineLimit(1)

            HStack(spacing: 4) {
                Button(action: onShow) {
                    Text(isKorean ? "보기" : "Show")
                        .font(M.Fonts.caption)
                        .fontWeight(.medium)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                }
                .buttonStyle(TapStyle(kind: .soft, radius: 6))

                Button(action: onQuit) {
                    Text(isKorean ? "종료" : "Quit")
                        .font(M.Fonts.caption)
                        .fontWeight(.medium)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                }
                .buttonStyle(TapStyle(kind: canQuit ? .destructive : .plain, radius: 6))
                .disabled(!canQuit)
                .help(
                    canQuit
                        ? (isKorean ? "앱을 안전하게 종료" : "Gracefully quit app")
                        : (isKorean ? "시스템 보호 앱은 종료할 수 없습니다" : "Protected system app")
                )
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, compact ? 5 : 6)
        .background(hovered ? M.raised : M.over, in: M.shape(9))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture(perform: onShow)
        .contextMenu {
            Button(isKorean ? "보기 (창 활성화)" : "Show App", action: onShow)
            Button(isKorean ? "종료" : "Quit App", role: .destructive, action: onQuit)
                .disabled(!canQuit)
            Divider()
            Button(isKorean ? "활성 상태 보기 열기" : "Open Activity Monitor", action: onOpenActivityMonitor)
        }
    }
}

private struct AppIconView: View {
    let bundleIdentifier: String?
    let bundlePath: String?
    let size: CGFloat

    var body: some View {
        if let image = resolvedImage {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(M.shape(size * 0.24))
        } else {
            Glyph("app.fill", size * 0.72)
                .foregroundStyle(M.sub)
                .frame(width: size, height: size)
        }
    }

    @MainActor
    private var resolvedImage: NSImage? {
        if let bid = bundleIdentifier, !bid.isEmpty,
           let cached = AppArtwork.shared.image(bid) {
            return cached
        }
        if let path = bundlePath, !path.isEmpty {
            return NSWorkspace.shared.icon(forFile: path)
        }
        return nil
    }
}
