// Modiv — MenuBarHubPaneView
//
// Borderless Bento Pane UI (default Hub style):
// - Top Icons tray with instant multilingual search (English substring/initials + Korean Choseong),
//   AX proxy menu click action, drag reorder, and drag-up/button promote-to-menu-bar.
// - Main Bento sheet for Memory, CPU, Storage, Network, and read-only Privacy.
// - Clicking any tile expands it into focused detail while collapsing the remaining 4 suits
//   into a bottom dock chip strip; Escape or Space returns to the bento overview.

import AppKit
import ModivBrokers
import ModivCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Lightweight On-Demand Vitals Snapshot (0-Polling)

struct MenuBarHubVitalsSnapshot: Equatable {
    var cpuPercent: Double = 0
    var cpuHistory: [Double] = []
    var chipName: String = ""
    var memoryUsedGB: Double = 0
    var memoryTotalGB: Double = 0
    var memoryPressurePercent: Double = 0
    var memCompressedGB: Double = 0
    var diskFreeGB: Double = 0
    var diskTotalGB: Double = 0
    var networkInterface: String = "en0"
    var networkIP: String = ""
    var downloadMBps: Double = 0
    var uploadMBps: Double = 0
    var isNetworkOnline: Bool = true
    var cameraActive: Bool = false
    var microphoneActive: Bool = false
    var accessibilityTrusted: Bool = false
    var inputMonitoringTrusted: Bool = false
    var rightSafeWidth: CGFloat = 0

    var diskFreeRatio: Double {
        guard diskTotalGB > 0 else { return 1 }
        return max(0, min(1, diskFreeGB / diskTotalGB))
    }

    var diskUsedRatio: Double {
        max(0, min(1, 1 - diskFreeRatio))
    }

    var memoryUsedRatio: Double {
        guard memoryTotalGB > 0 else { return 0 }
        return max(0, min(1, memoryUsedGB / memoryTotalGB))
    }

    static func captureOnDemand(
        rightSafeWidth: CGFloat,
        includeNetworkThroughput: Bool = false
    ) -> MenuBarHubVitalsSnapshot {
        let light = MachTelemetryBroker.shared.lightSnapshot()
        let hwPrivacy = HardwarePrivacyMonitor.shared.snapshot()
        let permStatus = StatsPrivacyAccessSummary.readCurrentProcessStatus()

        var snap = MenuBarHubVitalsSnapshot(
            cpuPercent: light.cpuPercent,
            cpuHistory: light.cpuHistory,
            chipName: light.chipName,
            memoryUsedGB: light.memoryUsedGB,
            memoryTotalGB: light.memoryTotalGB,
            memoryPressurePercent: light.memoryPressurePercent,
            memCompressedGB: light.memCompressedGB,
            diskFreeGB: light.diskFreeGB,
            diskTotalGB: light.diskTotalGB,
            cameraActive: hwPrivacy.cameraActive,
            microphoneActive: hwPrivacy.microphoneActive,
            accessibilityTrusted: permStatus.accessibilityTrusted,
            inputMonitoringTrusted: permStatus.inputMonitoringTrusted,
            rightSafeWidth: rightSafeWidth
        )

        if includeNetworkThroughput {
            let full = MachTelemetryBroker.shared.snapshot()
            snap.networkInterface = full.network.primaryInterface
            snap.networkIP = full.network.primaryIP
            snap.downloadMBps = full.network.downloadMBps
            snap.uploadMBps = full.network.uploadMBps
            snap.isNetworkOnline = !full.network.primaryIP.isEmpty && full.network.primaryIP != "127.0.0.1"
        }
        return snap
    }
}

// MARK: - Shared Hub Suit Presentation Helpers

enum MenuBarHubSuitPresentation {
    static func title(for suit: MenuBarHubSuit, lang: ResolvedLanguage) -> String {
        let isKo = (lang == .ko)
        switch suit {
        case .icons: return isKo ? "아이콘" : "Icons"
        case .memory: return isKo ? "메모리" : "Memory"
        case .cpu: return "CPU"
        case .storage: return isKo ? "저장공간" : "Storage"
        case .network: return isKo ? "네트워크" : "Network"
        case .privacy: return isKo ? "프라이버시" : "Privacy"
        }
    }

    static func tone(for suit: MenuBarHubSuit, vitals: MenuBarHubVitalsSnapshot) -> StatusPill.Tone {
        switch suit {
        case .icons:
            return .accent
        case .memory:
            if vitals.memoryPressurePercent >= 85 { return .danger }
            if vitals.memoryPressurePercent >= 65 { return .warn }
            return .ok
        case .cpu:
            if vitals.cpuPercent >= 80 { return .danger }
            if vitals.cpuPercent >= 55 { return .warn }
            return .ok
        case .storage:
            if vitals.diskFreeRatio < 0.10 { return .danger }
            if vitals.diskFreeRatio < 0.20 { return .warn }
            return .ok
        case .network:
            return vitals.isNetworkOnline ? .ok : .warn
        case .privacy:
            return (vitals.cameraActive || vitals.microphoneActive) ? .warn : .ok
        }
    }

    static func primaryMetric(for suit: MenuBarHubSuit, vitals: MenuBarHubVitalsSnapshot, iconCount: Int) -> String {
        switch suit {
        case .icons:
            return "\(iconCount)"
        case .memory:
            return String(format: "%.1f / %.0f GB", vitals.memoryUsedGB, max(1, vitals.memoryTotalGB))
        case .cpu:
            return String(format: "%.0f%%", vitals.cpuPercent)
        case .storage:
            return String(format: "%.0f GB", vitals.diskFreeGB)
        case .network:
            if vitals.downloadMBps > 0.01 || vitals.uploadMBps > 0.01 {
                return String(format: "%.1f MB/s", vitals.downloadMBps)
            }
            return vitals.networkInterface.isEmpty ? "en0" : vitals.networkInterface
        case .privacy:
            if vitals.cameraActive && vitals.microphoneActive { return "CAM+MIC" }
            if vitals.cameraActive { return "CAM" }
            if vitals.microphoneActive { return "MIC" }
            return "IDLE"
        }
    }

    static func verdictLabel(for suit: MenuBarHubSuit, vitals: MenuBarHubVitalsSnapshot, lang: ResolvedLanguage) -> String {
        let isKo = (lang == .ko)
        switch suit {
        case .icons:
            return isKo ? "숨김 트레이" : "Hidden Tray"
        case .memory:
            if vitals.memoryPressurePercent >= 85 { return isKo ? "압력 높음" : "High Pressure" }
            if vitals.memoryPressurePercent >= 65 { return isKo ? "여유 보통" : "Moderate" }
            return isKo ? "여유 양호" : "Healthy"
        case .cpu:
            if vitals.cpuPercent >= 80 { return isKo ? "부하 높음" : "Heavy Load" }
            if vitals.cpuPercent >= 55 { return isKo ? "활성 작업" : "Busy" }
            return isKo ? "쾌적" : "Calm"
        case .storage:
            if vitals.diskFreeRatio < 0.10 { return isKo ? "10% 미만 경고" : "Under 10% Free" }
            if vitals.diskFreeRatio < 0.20 { return isKo ? "정리 권장" : "Getting Full" }
            return isKo ? "여유 충분" : "Plenty Free"
        case .network:
            return vitals.isNetworkOnline
                ? (isKo ? "연결 양호" : "Online")
                : (isKo ? "오프라인" : "Offline")
        case .privacy:
            if vitals.cameraActive || vitals.microphoneActive {
                return isKo ? "장치 사용 중" : "Sensor Active"
            }
            return isKo ? "읽기 전용 정상" : "Read-Only Clear"
        }
    }

    static func accentColor(for tone: StatusPill.Tone) -> Color {
        switch tone {
        case .neutral: return M.sub
        case .ok: return M.ok
        case .accent: return M.accent
        case .warn: return M.warn
        case .danger: return M.danger
        }
    }
}

// MARK: - Shared Icon Tray (Search + AX Menu Open + Drag Reorder + Promote)

struct MenuBarHubIconTrayView: View {
    @Binding var state: MenuBarHubState
    let allIcons: [MenuBarHubIconItem]
    let lang: ResolvedLanguage
    let audio: MenuBarHubAudio
    let compact: Bool
    let onOpenIconMenu: (MenuBarHubIconItem) -> Void
    let onPromoteIcon: (MenuBarHubIconItem) -> Void

    @State private var draggedBundleID: String?
    @State private var hoveredID: String?

    private var filteredIcons: [MenuBarHubIconItem] {
        state.orderedAndFilteredIcons(from: allIcons)
    }

    private var isKo: Bool { lang == .ko }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Glyph("magnifyingglass", 11)
                        .foregroundStyle(M.muted)
                    TextField(
                        isKo ? "앱 검색 (초성 ㅋㄹ / 이니셜 am)" : "Search apps (initials or name)",
                        text: $state.query
                    )
                    .textFieldStyle(.plain)
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.ink)
                    if !state.query.isEmpty {
                        Button {
                            state.query = ""
                            state.selectedIconIndex = 0
                            audio.play(0)
                        } label: {
                            Glyph("xmark.circle.fill", 11)
                                .foregroundStyle(M.muted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isKo ? "검색어 지우기" : "Clear search")
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(M.over, in: M.shape(8))

                StatusPill(
                    label: "\(filteredIcons.count)",
                    icon: "menubar.rectangle",
                    tone: filteredIcons.isEmpty ? .neutral : .accent
                )
            }

            if filteredIcons.isEmpty {
                HStack(spacing: 6) {
                    Glyph("tray", 12)
                        .foregroundStyle(M.muted)
                    Text(
                        state.query.isEmpty
                            ? (isKo ? "숨겨진 메뉴바 아이콘이 없습니다" : "No hidden menu bar icons")
                            : (isKo ? "일치하는 앱이 없습니다" : "No matching apps")
                    )
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.muted)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .frame(height: compact ? 42 : 48)
                .background(M.cell, in: M.shape(10))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(filteredIcons.enumerated()), id: \.element.id) { index, item in
                            iconChip(item: item, index: index)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: compact ? 46 : 52)
            }
        }
        .padding(compact ? 8 : 10)
        .background(M.card, in: M.shape(14))
    }

    private func iconChip(item: MenuBarHubIconItem, index: Int) -> some View {
        let isSelected = index == state.selectedIconIndex && (!state.query.isEmpty || state.focusedSuit == nil)
        let isHovered = hoveredID == item.id

        return HStack(spacing: 6) {
            Button {
                state.selectedIconIndex = index
                audio.play(index + 1)
                onOpenIconMenu(item)
            } label: {
                HStack(spacing: 6) {
                    iconArtwork(for: item)
                    Text(item.name)
                        .font(M.Fonts.caption)
                        .foregroundStyle(isSelected ? M.selectedInk : M.ink)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.name)

            if isHovered || isSelected {
                Button {
                    audio.play(12)
                    onPromoteIcon(item)
                } label: {
                    Glyph("arrow.up.to.line", 9.5)
                        .foregroundStyle(M.accent)
                        .frame(width: 18, height: 18)
                        .background(M.accent.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isKo ? "메뉴바로 복귀" : "Return to menu bar")
                .help(isKo ? "상단 메뉴바로 복귀" : "Promote back to menu bar")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            isSelected ? M.selectedRow : (isHovered ? M.raised : M.cell),
            in: M.shape(10)
        )
        .onHover { hovering in
            hoveredID = hovering ? item.id : (hoveredID == item.id ? nil : hoveredID)
        }
        .onDrag {
            draggedBundleID = item.id
            return NSItemProvider(object: item.id as NSString)
        }
        .onDrop(of: [.plainText], isTargeted: nil) { providers in
            if let dragged = draggedBundleID, dragged != item.id {
                state.reorderIcon(bundleID: dragged, to: index)
                audio.play(index + 4)
                draggedBundleID = nil
                return true
            }
            guard let provider = providers.first else { return false }
            provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let id = object as? String, id != item.id else { return }
                DispatchQueue.main.async {
                    state.reorderIcon(bundleID: id, to: index)
                    audio.play(index + 4)
                }
            }
            return true
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 18)
                .onEnded { value in
                    // Dragging upward promotes the icon back to the menu bar.
                    if value.translation.height < -28 && abs(value.translation.width) < 36 {
                        audio.play(13)
                        onPromoteIcon(item)
                    }
                }
        )
        .contextMenu {
            Button(isKo ? "메뉴 열기" : "Open Menu") {
                onOpenIconMenu(item)
            }
            Button(isKo ? "메뉴바로 복귀" : "Return to Menu Bar") {
                onPromoteIcon(item)
            }
            if index > 0 {
                Button(isKo ? "왼쪽으로 이동" : "Move Left") {
                    state.reorderIcon(bundleID: item.id, to: index - 1)
                }
            }
            if index + 1 < filteredIcons.count {
                Button(isKo ? "오른쪽으로 이동" : "Move Right") {
                    state.reorderIcon(bundleID: item.id, to: index + 1)
                }
            }
        }
    }

    @ViewBuilder
    private func iconArtwork(for item: MenuBarHubIconItem) -> some View {
        if !item.isSystemHost, !item.bundleID.isEmpty, let nsImage = AppArtwork.shared.image(item.bundleID) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
        } else if !item.isSystemHost, !item.bundleID.isEmpty {
            AppGlyph(bundle: item.bundleID, size: 16)
        } else {
            Glyph(item.isSystemHost ? "slider.horizontal.3" : "menubar.rectangle", 12.5)
                .foregroundStyle(M.sub)
                .frame(width: 16, height: 16)
        }
    }
}

// MARK: - Bento Pane View (Default Hub Style)

struct MenuBarHubPaneView: View {
    @Binding var state: MenuBarHubState
    let icons: [MenuBarHubIconItem]
    let vitals: MenuBarHubVitalsSnapshot
    let lang: ResolvedLanguage
    @ObservedObject var audio: MenuBarHubAudio
    let onOpenIconMenu: (MenuBarHubIconItem) -> Void
    let onPromoteIcon: (MenuBarHubIconItem) -> Void
    let onRefreshVitals: (_ includeNetwork: Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isKo: Bool { lang == .ko }
    private var shouldReduceMotion: Bool {
        reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private var transitionAnimation: Animation? {
        shouldReduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)
    }

    var body: some View {
        VStack(spacing: 8) {
            // 1. Top Icons Tray (always accessible in Pane mode)
            MenuBarHubIconTrayView(
                state: $state,
                allIcons: icons,
                lang: lang,
                audio: audio,
                compact: state.focusedSuit != nil,
                onOpenIconMenu: onOpenIconMenu,
                onPromoteIcon: onPromoteIcon
            )

            // 2. Main Bento Grid OR Focused Expanded Sheet + Bottom Dock Chips
            if let focused = state.focusedSuit {
                focusedDetailTile(for: focused)
                bottomDockChips(excluding: focused)
            } else {
                bentoOverviewGrid
            }
        }
        .animation(transitionAnimation, value: state.focusedSuit)
    }

    private var bentoOverviewGrid: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                bentoTile(.memory, tall: true)
                VStack(spacing: 8) {
                    bentoTile(.cpu, tall: false)
                    bentoTile(.storage, tall: false)
                }
            }
            HStack(spacing: 8) {
                bentoTile(.network, tall: false)
                bentoTile(.privacy, tall: false)
            }
        }
    }

    private func bentoTile(_ suit: MenuBarHubSuit, tall: Bool) -> some View {
        let tone = MenuBarHubSuitPresentation.tone(for: suit, vitals: vitals)
        let tint = MenuBarHubSuitPresentation.accentColor(for: tone)
        let metric = MenuBarHubSuitPresentation.primaryMetric(for: suit, vitals: vitals, iconCount: icons.count)
        let verdict = MenuBarHubSuitPresentation.verdictLabel(for: suit, vitals: vitals, lang: lang)

        return Button {
            audio.play(suit.shortcutNumber + 2)
            state.selectSuit(suit)
            if suit == .network {
                onRefreshVitals(true)
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Glyph(suit.symbolName, 12)
                        .foregroundStyle(tint)
                    Text(MenuBarHubSuitPresentation.title(for: suit, lang: lang))
                        .font(M.Fonts.small)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text("\(suit.shortcutNumber)")
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.muted)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(M.over, in: Capsule())
                }

                Spacer(minLength: 0)

                Text(metric)
                    .font(tall ? M.Fonts.mono(15) : M.Fonts.metric)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)

                if tall && suit == .memory {
                    progressBar(ratio: vitals.memoryUsedRatio, tint: tint)
                }

                StatusPill(label: verdict, tone: tone)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: tall ? 132 : 62, maxHeight: tall ? 132 : 66, alignment: .topLeading)
            .background(M.card, in: M.shape(14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(MenuBarHubSuitPresentation.title(for: suit, lang: lang)) \(metric) \(verdict)")
    }

    private func focusedDetailTile(for suit: MenuBarHubSuit) -> some View {
        let tone = MenuBarHubSuitPresentation.tone(for: suit, vitals: vitals)
        let tint = MenuBarHubSuitPresentation.accentColor(for: tone)
        let metric = MenuBarHubSuitPresentation.primaryMetric(for: suit, vitals: vitals, iconCount: icons.count)
        let verdict = MenuBarHubSuitPresentation.verdictLabel(for: suit, vitals: vitals, lang: lang)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Glyph(suit.symbolName, 14)
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(tint.opacity(0.14), in: M.shape(8))

                VStack(alignment: .leading, spacing: 1) {
                    Text(MenuBarHubSuitPresentation.title(for: suit, lang: lang))
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                    Text(metric)
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.sub)
                }

                Spacer()

                StatusPill(label: verdict, tone: tone)

                Button {
                    audio.play(1)
                    state.focusedSuit = nil
                } label: {
                    Glyph("arrow.uturn.backward", 11)
                        .foregroundStyle(M.sub)
                        .frame(width: 24, height: 24)
                        .background(M.over, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isKo ? "전체 보기로 돌아가기" : "Back to overview")
            }

            focusedBody(for: suit, tint: tint)

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                focusedActionButtons(for: suit)
                Spacer()
                Text(isKo ? "Esc 또는 Space로 복귀" : "Esc or Space to return")
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.muted)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 158, maxHeight: 168, alignment: .topLeading)
        .background(M.card, in: M.shape(14))
    }

    @ViewBuilder
    private func focusedBody(for suit: MenuBarHubSuit, tint: Color) -> some View {
        switch suit {
        case .memory:
            VStack(alignment: .leading, spacing: 6) {
                progressBar(ratio: vitals.memoryUsedRatio, tint: tint)
                HStack(spacing: 12) {
                    metricPair(isKo ? "압력" : "Pressure", String(format: "%.0f%%", vitals.memoryPressurePercent))
                    metricPair(isKo ? "압축됨" : "Compressed", String(format: "%.1f GB", vitals.memCompressedGB))
                    metricPair(isKo ? "총 용량" : "Total", String(format: "%.0f GB", vitals.memoryTotalGB))
                }
            }

        case .cpu:
            VStack(alignment: .leading, spacing: 6) {
                sparkline(values: vitals.cpuHistory, tint: tint)
                HStack(spacing: 12) {
                    metricPair(isKo ? "사용률" : "Usage", String(format: "%.1f%%", vitals.cpuPercent))
                    if !vitals.chipName.isEmpty {
                        metricPair(isKo ? "칩" : "Chip", vitals.chipName)
                    }
                }
            }

        case .storage:
            VStack(alignment: .leading, spacing: 6) {
                progressBar(ratio: vitals.diskUsedRatio, tint: tint)
                HStack(spacing: 12) {
                    metricPair(isKo ? "남은 공간" : "Free", String(format: "%.1f GB", vitals.diskFreeGB))
                    metricPair(isKo ? "전체 용량" : "Total", String(format: "%.0f GB", vitals.diskTotalGB))
                    metricPair(isKo ? "여유율" : "Free %", String(format: "%.0f%%", vitals.diskFreeRatio * 100))
                }
            }

        case .network:
            HStack(spacing: 12) {
                metricPair(isKo ? "인터페이스" : "Interface", vitals.networkInterface.isEmpty ? "en0" : vitals.networkInterface)
                metricPair(isKo ? "다운로드" : "Down", String(format: "%.2f MB/s", vitals.downloadMBps))
                metricPair(isKo ? "업로드" : "Up", String(format: "%.2f MB/s", vitals.uploadMBps))
            }

        case .privacy:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    StatusPill(
                        label: isKo ? (vitals.cameraActive ? "카메라 활성" : "카메라 대기") : (vitals.cameraActive ? "Camera On" : "Camera Off"),
                        icon: "video.fill",
                        tone: vitals.cameraActive ? .warn : .ok
                    )
                    StatusPill(
                        label: isKo ? (vitals.microphoneActive ? "마이크 활성" : "마이크 대기") : (vitals.microphoneActive ? "Mic On" : "Mic Off"),
                        icon: "mic.fill",
                        tone: vitals.microphoneActive ? .warn : .ok
                    )
                }
                HStack(spacing: 12) {
                    metricPair(
                        isKo ? "손쉬운 사용" : "Accessibility",
                        vitals.accessibilityTrusted ? (isKo ? "허용됨" : "Trusted") : (isKo ? "미허용" : "Not Granted")
                    )
                    metricPair(
                        isKo ? "입력 모니터링" : "Input Monitor",
                        vitals.inputMonitoringTrusted ? (isKo ? "허용됨" : "Trusted") : (isKo ? "미허용" : "Not Granted")
                    )
                }
            }

        case .icons:
            EmptyView()
        }
    }

    @ViewBuilder
    private func focusedActionButtons(for suit: MenuBarHubSuit) -> some View {
        switch suit {
        case .memory, .cpu:
            hubActionChip(
                icon: "waveform.path.ecg",
                label: isKo ? "활성 상태 보기" : "Activity Monitor"
            ) {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
            }
        case .storage:
            hubActionChip(
                icon: "externaldrive",
                label: isKo ? "저장 공간 설정" : "Storage Settings"
            ) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.settings.Storage") {
                    NSWorkspace.shared.open(url)
                }
            }
        case .network:
            hubActionChip(
                icon: "arrow.clockwise",
                label: isKo ? "측정 갱신" : "Refresh"
            ) {
                onRefreshVitals(true)
            }
        case .privacy:
            hubActionChip(
                icon: "hand.raised",
                label: isKo ? "개인정보 설정" : "Privacy Settings"
            ) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
        case .icons:
            EmptyView()
        }
    }

    private func bottomDockChips(excluding focused: MenuBarHubSuit) -> some View {
        let others = [MenuBarHubSuit.memory, .cpu, .storage, .network, .privacy].filter { $0 != focused }
        return HStack(spacing: 6) {
            ForEach(others) { suit in
                let tone = MenuBarHubSuitPresentation.tone(for: suit, vitals: vitals)
                let tint = MenuBarHubSuitPresentation.accentColor(for: tone)
                Button {
                    audio.play(suit.shortcutNumber + 2)
                    state.selectSuit(suit)
                    if suit == .network {
                        onRefreshVitals(true)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Glyph(suit.symbolName, 10.5)
                            .foregroundStyle(tint)
                        Text(MenuBarHubSuitPresentation.title(for: suit, lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                    .background(M.cell, in: M.shape(10))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func progressBar(ratio: Double, tint: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(M.over)
                Capsule()
                    .fill(tint)
                    .frame(width: max(4, geo.size.width * max(0, min(1, ratio))))
            }
        }
        .frame(height: 5)
    }

    private func sparkline(values: [Double], tint: Color) -> some View {
        let samples = values.isEmpty ? [vitals.cpuPercent] : Array(values.suffix(18))
        return Canvas { ctx, size in
            guard !samples.isEmpty else { return }
            let barW = max(2.5, (size.width - CGFloat(samples.count - 1) * 2) / CGFloat(samples.count))
            for (idx, val) in samples.enumerated() {
                let norm = max(0.08, min(1.0, val / 100.0))
                let h = size.height * norm
                let rect = CGRect(
                    x: CGFloat(idx) * (barW + 2),
                    y: size.height - h,
                    width: barW,
                    height: h
                )
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(tint.opacity(0.85)))
            }
        }
        .frame(height: 28)
    }

    private func metricPair(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(M.Fonts.caption)
                .foregroundStyle(M.muted)
            Text(value)
                .font(M.Fonts.metric)
                .foregroundStyle(M.ink)
                .lineLimit(1)
        }
    }

    private func hubActionChip(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Glyph(icon, 10.5)
                Text(label)
                    .font(M.Fonts.caption)
                    .lineLimit(1)
            }
            .foregroundStyle(M.ink)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(M.over, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
