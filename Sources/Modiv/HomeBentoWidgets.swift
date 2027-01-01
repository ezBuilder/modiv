import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// 대시보드 라이브 데이터 스냅샷 (백그라운드 비동기 수집).
struct HomeLiveSnapshot {
    var chipName: String = "Apple Silicon"
    var cpuPercent: Double = 0
    var cpuHistory: [Double] = [12, 15, 14, 18, 16, 13, 17, 15, 14, 16, 15, 14]
    var memUsedGB: Double = 0
    var memTotalGB: Double = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
    var memPressure: Double = 0
    var memActiveGB: Double = 0
    var memWiredGB: Double = 0
    var memCompressedGB: Double = 0
    var diskFreeGB: Double = 0
    var diskTotalGB: Double = 1
    var batteryPercent: Int = 100
    var batteryCharging: Bool = false
    var powerPluggedIn: Bool = true
    var hasBattery: Bool = false
    var wattageW: Double = 0
    var keepAwake: Bool = false
    var desktopHidden: Bool = false
    var recentClips: [ClipboardEntry] = []
    var topPorts: [ListeningPortEntry] = []
    var totalPortCount: Int = 0
    var audioVolume: Double = 0.5
    var audioMuted: Bool = false
    var audioOutputName: String = "Speaker"
    var nextMeetingTitle: String = ""
    var nextMeetingMinutes: Int? = nil
    var openWindowCount: Int = 0
}

/// 10종 라이브 벤토 위젯 렌더러 — 위젯의 현재 (colSpan × rowSpan) 크기에 따라 내부 레이아웃이 자동으로 적응한다.
struct HomeBentoWidgetContent: View {
    let item: DashboardWidgetItem
    let spanCols: Int
    let spanRows: Int
    let tileHeight: CGFloat
    let live: HomeLiveSnapshot
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @ObservedObject var store: HomeBentoStore
    var onOpenStudio: (String) -> Void
    var onToggleKeepAwake: () -> Void
    var onToggleHideDesktop: () -> Void
    var onAudioChange: (Double, Bool?) -> Void
    var onSnapWindow: (String) -> Void
    var onOpenPalette: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch item.kind {
        case .macPulse:
            macPulseWidget
        case .powerArc:
            powerArcWidget
        case .controlPad:
            controlPadWidget
        case .clipboardPeek:
            clipboardWidget
        case .storageDonut:
            storageDonutWidget
        case .livePorts:
            livePortsWidget
        case .audioMini:
            audioMiniWidget
        case .windowSnap:
            windowSnapWidget
        case .meetingFocus:
            meetingFocusWidget
        case .studioDock:
            studioDockWidget
        }
    }

    // MARK: - 1. Mac Pulse (1x1 듀얼 링 / 2x1 수치+스파크라인 / 2x2 풀 스테이지)

    private var macPulseWidget: some View {
        let stageGradient = LinearGradient(
            colors: scheme == .dark
                ? [M.tint(0x182544), M.tint(0x121B30)]
                : [M.tint(0xEDF4FF), Color.white],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        let totalMem = max(1.0, live.memTotalGB)
        let activeFrac = min(1.0, max(0.02, live.memActiveGB / totalMem))
        let wiredFrac = min(1.0 - activeFrac, max(0.02, live.memWiredGB / totalMem))
        let compFrac = min(1.0 - activeFrac - wiredFrac, max(0.01, live.memCompressedGB / totalMem))
        let isTall = spanRows >= 2
        let isWide = spanCols >= 2

        return Button { onOpenStudio("modiv.stats") } label: {
            Group {
                if !isWide && !isTall {
                    // 1x1 컴팩트 모드: CPU + RAM 듀얼 수치
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            Glyph("cpu", 11.5).foregroundStyle(M.accent)
                            Text("CPU · RAM")
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                            Spacer()
                        }
                        Spacer(minLength: 0)
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(String(format: "%.0f%%", live.cpuPercent))
                                .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(M.ink)
                            Text(String(format: "%.0fG", live.memUsedGB))
                                .font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(M.ok)
                        }
                        sparklineCanvas.frame(height: 24)
                    }
                    .padding(13)
                } else if !isTall {
                    // 2x1 / 4x1 와이드 모드: 수치 + 라이브 스파크라인
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Glyph("cpu", 12).foregroundStyle(M.accent)
                                Text(live.chipName)
                                    .font(M.Fonts.label)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)
                            }
                            HStack(alignment: .firstTextBaseline, spacing: 14) {
                                Text(String(format: "%.1f%%", live.cpuPercent))
                                    .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(M.ink)
                                Text(String(format: "%.1f / %.0fG", live.memUsedGB, totalMem))
                                    .font(M.Fonts.metric)
                                    .foregroundStyle(M.ok)
                            }
                        }
                        sparklineCanvas
                            .frame(maxWidth: .infinity, maxHeight: 56)
                    }
                    .padding(16)
                } else {
                    // 2x2 풀 스테이지 모드
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            Glyph("cpu", 13)
                                .foregroundStyle(M.accent)
                                .frame(width: 26, height: 26)
                                .background(M.accent.opacity(0.16), in: M.shape(8))
                            Text(live.chipName)
                                .font(M.Fonts.title)
                                .foregroundStyle(M.ink)
                                .lineLimit(1)
                            Text(verbatim: "\(Int(totalMem.rounded())) GB")
                                .font(M.Fonts.caption.monospacedDigit())
                                .foregroundStyle(M.sub)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(M.over, in: Capsule())
                            Spacer(minLength: 4)
                            HStack(spacing: 4) {
                                Glyph("checkmark.shield.fill", 10.5).foregroundStyle(M.ok)
                                Text("0 B")
                                    .font(M.Fonts.caption.monospacedDigit())
                                    .foregroundStyle(M.sub)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(M.over, in: Capsule())
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 26) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("CPU").font(M.Fonts.caption).foregroundStyle(M.sub)
                                Text(String(format: "%.1f%%", live.cpuPercent))
                                    .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(M.ink)
                                    .tracking(-0.8)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(appState.t("home.memory")).font(M.Fonts.caption).foregroundStyle(M.sub)
                                HStack(alignment: .firstTextBaseline, spacing: 5) {
                                    Text(String(format: "%.1f GB", live.memUsedGB))
                                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(M.ink)
                                    Text(String(format: "%.0f%%", live.memPressure))
                                        .font(M.Fonts.metric)
                                        .foregroundStyle(live.memPressure > 80 ? M.danger : M.ok)
                                }
                            }
                            Spacer(minLength: 0)
                        }

                        sparklineCanvas
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        VStack(alignment: .leading, spacing: 4) {
                            GeometryReader { geo in
                                HStack(spacing: 2) {
                                    Capsule().fill(M.accent).frame(width: max(8, geo.size.width * activeFrac))
                                    Capsule().fill(FlagshipPalette.amber).frame(width: max(6, geo.size.width * wiredFrac))
                                    Capsule().fill(FlagshipPalette.indigo).frame(width: max(4, geo.size.width * compFrac))
                                    Capsule().fill(M.over).frame(maxWidth: .infinity)
                                }
                            }
                            .frame(height: 6)

                            HStack(spacing: 12) {
                                legendDot(color: M.accent, text: L10n.tf("shell.bento.mem_active_fmt", lang: appState.lang, live.memActiveGB))
                                legendDot(color: FlagshipPalette.amber, text: L10n.tf("shell.bento.mem_wired_fmt", lang: appState.lang, live.memWiredGB))
                                legendDot(color: FlagshipPalette.indigo, text: L10n.tf("shell.bento.mem_comp_fmt", lang: appState.lang, live.memCompressedGB))
                                Spacer()
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .frame(maxWidth: .infinity, minHeight: tileHeight, maxHeight: tileHeight, alignment: .topLeading)
            .clipShape(M.shape(18))
            .background(
                M.shape(18)
                    .fill(stageGradient)
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.16 : 0.055), radius: 10, y: 3)
            )
            .contentShape(M.shape(18))
        }
        .buttonStyle(.plain)
    }

    private var sparklineCanvas: some View {
        Canvas { ctx, size in
            let pts = live.cpuHistory.count >= 2 ? live.cpuHistory : [live.cpuPercent, live.cpuPercent]
            let w = size.width
            let h = size.height
            let peak = max(35.0, (pts.max() ?? 35.0) * 1.15)
            var line = Path()
            for (i, v) in pts.enumerated() {
                let x = w * CGFloat(i) / CGFloat(max(1, pts.count - 1))
                let y = h - (h * CGFloat(min(1.0, max(0.06, v / peak))))
                if i == 0 {
                    line.move(to: CGPoint(x: x, y: y))
                } else {
                    let prevX = w * CGFloat(i - 1) / CGFloat(max(1, pts.count - 1))
                    let prevY = h - (h * CGFloat(min(1.0, max(0.06, pts[i - 1] / peak))))
                    let midX = (prevX + x) * 0.5
                    line.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: midX, y: prevY), control2: CGPoint(x: midX, y: y))
                }
            }
            var area = line
            area.addLine(to: CGPoint(x: w, y: h))
            area.addLine(to: CGPoint(x: 0, y: h))
            area.closeSubpath()
            ctx.fill(
                area,
                with: .linearGradient(
                    Gradient(colors: [M.accent.opacity(0.30), M.accent.opacity(0.02)]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: h)
                )
            )
            ctx.stroke(line, with: .color(M.accent), style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
        }
    }

    // MARK: - 2. Power Arc (1x1 중앙 원형 링 / 2x1 수평 게이지+와트)

    private var powerSource: PowerSourceState {
        .resolve(hasBattery: live.hasBattery, isCharging: live.batteryCharging, isPluggedIn: live.powerPluggedIn)
    }

    private var powerArcWidget: some View {
        let pct = Double(min(100, max(0, live.batteryPercent)))
        let ringColor: Color = live.batteryPercent <= 20 && live.hasBattery ? M.warn : M.ok
        let statusText = live.wattageW > 0.1
            ? String(format: "%.1f W", live.wattageW)
            : appState.t(powerSource.localizationKey)

        return Button { onOpenStudio("modiv.power") } label: {
            Group {
                if spanCols == 1 {
                    VStack(spacing: 6) {
                        radialRing(percent: pct, color: ringColor, side: 54, lineW: 6) {
                            Text(live.hasBattery ? "\(live.batteryPercent)%" : "AC")
                                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(M.ink)
                        }
                        Text(statusText)
                            .font(M.Fonts.caption.monospacedDigit())
                            .foregroundStyle(M.sub)
                            .lineLimit(1)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 14) {
                        radialRing(percent: pct, color: ringColor, side: spanRows >= 2 ? 84 : 60, lineW: spanRows >= 2 ? 8 : 6.5) {
                            Text(live.hasBattery ? "\(live.batteryPercent)%" : "AC")
                                .font(.system(size: spanRows >= 2 ? 17 : 13.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(M.ink)
                        }
                        VStack(alignment: .leading, spacing: spanRows >= 2 ? 6 : 3) {
                            Text(appState.t("home.power"))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                            Text(statusText)
                                .font(.system(size: spanRows >= 2 ? 26 : 20, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(M.ink)
                                .lineLimit(1)
                            Text(live.keepAwake
                                 ? appState.t("home.keep_awake_on")
                                 : appState.t(powerSource.localizationKey))
                                .font(M.Fonts.caption)
                                .foregroundStyle(live.keepAwake ? M.accent : M.sub)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, minHeight: tileHeight, maxHeight: tileHeight)
            .clipShape(M.shape(18))
            .elevatedCard(18)
            .contentShape(M.shape(18))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 3. Control Center Pad (1x1 아이콘 2x2 / 2x1 타일 2x2 / 4x1 가로 4타일)

    private var controlPadWidget: some View {
        let isStrip = spanCols >= 3 && spanRows == 1
        let iconOnly = spanCols == 1 && spanRows == 1
        let cols = isStrip
            ? Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
            : Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)

        return LazyVGrid(columns: cols, spacing: 8) {
            controlTile(icon: "doc.plaintext", title: "Pure Paste", isOn: host.purePasteEnabled, iconOnly: iconOnly) {
                host.togglePurePaste()
            }
            controlTile(
                icon: appState.systemDarkMode ? "moon.fill" : "sun.max.fill",
                title: appState.t("home.dark_mode"),
                isOn: appState.systemDarkMode,
                iconOnly: iconOnly,
                isLoading: appState.isTogglingDarkMode
            ) {
                appState.toggleSystemDarkMode()
            }
            controlTile(icon: "cup.and.saucer.fill", title: appState.t("home.keep_awake"), isOn: live.keepAwake, iconOnly: iconOnly) {
                onToggleKeepAwake()
            }
            controlTile(icon: "eye.slash.fill", title: appState.t("home.desktop"), isOn: live.desktopHidden, iconOnly: iconOnly) {
                onToggleHideDesktop()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: tileHeight, maxHeight: tileHeight)
        .clipShape(M.shape(18))
        .elevatedCard(18)
    }

    private func controlTile(
        icon: String,
        title: String,
        isOn: Bool,
        iconOnly: Bool,
        isLoading: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let isStrip = spanCols >= 3 && spanRows == 1
        let tileH: CGFloat = iconOnly ? 47 : (spanRows >= 2 ? 108 : (isStrip ? 56 : 47))
        return Button(action: action) {
            Group {
                if iconOnly {
                    Group {
                        if isLoading {
                            ProgressView().controlSize(.small)
                        } else {
                            Glyph(icon, 14)
                                .foregroundStyle(isOn ? .white : M.ink)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: tileH, maxHeight: tileH)
                } else {
                    HStack(spacing: 7) {
                        Group {
                            if isLoading {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.72)
                            } else {
                                Glyph(icon, 13)
                                    .foregroundStyle(isOn ? .white : M.ink)
                            }
                        }
                        .frame(width: 26, height: 26)
                        .background(isOn ? Color.white.opacity(0.20) : M.over, in: Circle())
                        Text(isLoading ? appState.t("home.applying") : title)
                            .font(M.Fonts.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(isOn ? .white : M.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9)
                    .frame(maxWidth: .infinity, minHeight: tileH, maxHeight: tileH, alignment: .leading)
                }
            }
            .background(isOn ? M.primaryFill : M.over, in: M.shape(12))
            .opacity(isLoading ? 0.78 : 1.0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .help(title)
    }

    // MARK: - 4. Live Clipboard Peek (1x1 최신 1건 / 2x1 2건 / 2x2 5건)

    private var clipboardWidget: some View {
        let maxRows = spanRows >= 2 ? 5 : (spanCols >= 2 ? 2 : 1)
        return VStack(alignment: .leading, spacing: 8) {
            widgetHeader(icon: "doc.on.clipboard", tint: M.accent, title: appState.t("home.clipboard")) {
                onOpenStudio("modiv.clipboard")
            }

            if live.recentClips.isEmpty {
                Text(appState.t("home.copy_hint"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 5) {
                    ForEach(live.recentClips.prefix(maxRows)) { entry in
                        HStack(spacing: 7) {
                            if let hex = entry.colorInfo?.hex, let swatch = M.hexColor(hex) {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(swatch)
                                    .frame(width: 18, height: 18)
                            } else {
                                Glyph(entry.kind.iconSymbol, 11)
                                    .foregroundStyle(M.accent)
                                    .frame(width: 20, height: 20)
                                    .background(M.accent.opacity(0.12), in: M.shape(6))
                            }
                            Text(entry.previewTitle.isEmpty ? entry.text : entry.previewTitle)
                                .font(M.Fonts.label)
                                .foregroundStyle(M.ink)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Button {
                                ClipboardProBroker.shared.copyToPasteboard(entry, asPlainText: host.purePasteEnabled)
                                appState.showToast(appState.t("common.copied"))
                            } label: {
                                Glyph("doc.on.doc", 10.5)
                                    .foregroundStyle(M.sub)
                                    .frame(width: 22, height: 22)
                                    .background(M.over, in: M.shape(6))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .background(M.over.opacity(0.6), in: M.shape(9))
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: tileHeight, maxHeight: tileHeight, alignment: .topLeading)
        .clipShape(M.shape(18))
        .elevatedCard(18)
    }

    // MARK: - 5. Storage Donut (1x1 도넛 / 2x1 도넛+상세)

    private var storageDonutWidget: some View {
        let total = max(1.0, live.diskTotalGB)
        let used = max(0.0, total - live.diskFreeGB)
        let usedPct = min(100.0, max(0.0, (used / total) * 100.0))
        let tone: Color = usedPct > 88 ? M.danger : (usedPct > 75 ? M.warn : FlagshipPalette.cyan)

        return Button { onOpenStudio("modiv.cleaner") } label: {
            Group {
                if spanCols == 1 {
                    VStack(spacing: 4) {
                        HStack(spacing: 6) {
                            Glyph("internaldrive", 12).foregroundStyle(tone)
                            Text(appState.t("home.storage"))
                                .font(M.Fonts.label)
                                .fontWeight(.semibold)
                                .foregroundStyle(M.ink)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Glyph("arrow.up.right", 10).foregroundStyle(M.quiet)
                        }
                        .frame(height: 18)

                        Spacer(minLength: 0)
                        radialRing(percent: usedPct, color: tone, side: 50, lineW: 6) {
                            Text(String(format: "%.0f%%", usedPct))
                                .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(M.ink)
                        }
                        Spacer(minLength: 0)
                        Text(L10n.tf("home.free_gb", lang: appState.lang, live.diskFreeGB))
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(M.sub)
                            .lineLimit(1)
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 16) {
                        radialRing(percent: usedPct, color: tone, side: spanRows >= 2 ? 88 : 66, lineW: spanRows >= 2 ? 8.5 : 7.5) {
                            Text(String(format: "%.0f%%", usedPct))
                                .font(.system(size: spanRows >= 2 ? 17 : 14, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(M.ink)
                        }
                        VStack(alignment: .leading, spacing: spanRows >= 2 ? 6 : 3) {
                            Text(appState.t("shell.bento.apfs_storage"))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                            Text(L10n.tf("shell.bento.gb_free_fmt", lang: appState.lang, live.diskFreeGB))
                                .font(.system(size: spanRows >= 2 ? 24 : 19, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(M.ink)
                            Text(String(format: "%.0f / %.0f GB", used, total))
                                .font(M.Fonts.caption.monospacedDigit())
                                .foregroundStyle(M.sub)
                        }
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, minHeight: tileHeight, maxHeight: tileHeight)
            .clipShape(M.shape(18))
            .elevatedCard(18)
            .contentShape(M.shape(18))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 6. Live Local Ports (1x1 카운터+2포트 / 2x1 2포트+열기 / 2x2 5포트)

    private var livePortsWidget: some View {
        let maxRows = spanRows >= 2 ? 5 : 2
        return VStack(alignment: .leading, spacing: 8) {
            widgetHeader(
                icon: "network",
                tint: FlagshipPalette.indigo,
                title: appState.t("home.local_ports"),
                badge: live.totalPortCount > 0 ? "\(live.totalPortCount)" : nil
            ) {
                onOpenStudio("modiv.devports")
            }

            if live.topPorts.isEmpty {
                Text(appState.t("home.no_ports"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 5) {
                    ForEach(live.topPorts.prefix(maxRows)) { port in
                        HStack(spacing: 6) {
                            Text(verbatim: ":\(port.port)")
                                .font(M.Fonts.mono(11))
                                .fontWeight(.semibold)
                                .foregroundStyle(M.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(M.accent.opacity(0.13), in: M.shape(6))
                            Text(port.processName)
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.ink)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            if spanCols >= 2 {
                                Button {
                                    if let url = URL(string: "http://127.0.0.1:\(port.port)") {
                                        NSWorkspace.shared.open(url)
                                    }
                                } label: {
                                    Glyph("safari", 11)
                                        .foregroundStyle(M.sub)
                                        .frame(width: 22, height: 22)
                                        .background(M.over, in: M.shape(6))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .background(M.over.opacity(0.6), in: M.shape(9))
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: tileHeight, maxHeight: tileHeight, alignment: .topLeading)
        .clipShape(M.shape(18))
        .elevatedCard(18)
    }

    // MARK: - 7. Audio Mini Widget (선택 추가 가능)

    private var audioMiniWidget: some View {
        VStack(alignment: .leading, spacing: 8) {
            widgetHeader(icon: "speaker.wave.2.fill", tint: FlagshipPalette.amber, title: live.audioOutputName) {
                onOpenStudio("modiv.audio")
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Button {
                    onAudioChange(live.audioVolume, !live.audioMuted)
                } label: {
                    Glyph(live.audioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", 13)
                        .foregroundStyle(live.audioMuted ? M.danger : .white)
                        .frame(width: 32, height: 32)
                        .background(live.audioMuted ? M.danger.opacity(0.16) : M.primaryFill, in: Circle())
                }
                .buttonStyle(.plain)

                if spanCols >= 2 {
                    Slider(
                        value: Binding(
                            get: { live.audioVolume },
                            set: { onAudioChange($0, nil) }
                        ),
                        in: 0...1
                    )
                    .tint(M.accent)
                }

                Text(live.audioMuted ? appState.t("home.mute") : "\(Int((live.audioVolume * 100).rounded()))%")
                    .font(M.Fonts.metric)
                    .foregroundStyle(M.ink)
                    .frame(minWidth: 34, alignment: .trailing)
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: tileHeight, maxHeight: tileHeight, alignment: .topLeading)
        .clipShape(M.shape(18))
        .elevatedCard(18)
    }

    // MARK: - 8. Window Snap Mini Pad (선택 추가 가능)

    private var windowSnapWidget: some View {
        let presets: [(String, String, String)] = [
            ("left", "rectangle.lefthalf.filled", appState.t("shell.bento.snap_left")),
            ("right", "rectangle.righthalf.filled", appState.t("shell.bento.snap_right")),
            ("center", "rectangle.center.inset.filled", appState.t("shell.bento.snap_center")),
            ("maximize", "arrow.up.left.and.arrow.down.right", appState.t("shell.bento.snap_max"))
        ]
        return VStack(alignment: .leading, spacing: 8) {
            widgetHeader(
                icon: "macwindow.on.rectangle",
                tint: FlagshipPalette.cyan,
                title: appState.t("home.window_snap"),
                badge: live.openWindowCount > 0 ? "\(live.openWindowCount)" : nil
            ) {
                onOpenStudio("modiv.window")
            }
            HStack(spacing: 6) {
                ForEach(presets, id: \.0) { preset, icon, label in
                    Button { onSnapWindow(preset) } label: {
                        VStack(spacing: 3) {
                            Glyph(icon, 13).foregroundStyle(M.accent)
                            if spanCols >= 2 {
                                Text(label).font(.system(size: 10, weight: .medium)).foregroundStyle(M.sub).lineLimit(1).minimumScaleFactor(0.75)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: spanRows >= 2 ? 120 : 62, maxHeight: spanRows >= 2 ? 120 : 62)
                        .background(M.over, in: M.shape(10))
                    }
                    .buttonStyle(.plain)
                    .help(label)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: tileHeight, maxHeight: tileHeight, alignment: .topLeading)
        .clipShape(M.shape(18))
        .elevatedCard(18)
    }

    // MARK: - 9. Meeting & Focus Mini Widget (선택 추가 가능)

    private var meetingFocusWidget: some View {
        Button { onOpenStudio("modiv.meeting") } label: {
            VStack(alignment: .leading, spacing: 6) {
                widgetHeader(icon: "timer", tint: FlagshipPalette.indigo, title: appState.t("home.focus")) {
                    onOpenStudio("modiv.meeting")
                }
                Spacer(minLength: 0)
                if !live.nextMeetingTitle.isEmpty {
                    Text(live.nextMeetingTitle)
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    if let mins = live.nextMeetingMinutes {
                        Text(mins <= 0 ? appState.t("shell.bento.meeting_now") : L10n.tf("shell.bento.meeting_in_fmt", lang: appState.lang, mins))
                            .font(M.Fonts.caption.monospacedDigit())
                            .foregroundStyle(M.accent)
                    }
                } else {
                    Text("25:00")
                        .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(M.ink)
                    Text(appState.t("home.deep_work"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: tileHeight, maxHeight: tileHeight, alignment: .topLeading)
            .clipShape(M.shape(18))
            .elevatedCard(18)
            .contentShape(M.shape(18))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 10. Sleek Studio Dock Strip

    private var studioDockWidget: some View {
        let installedCount = FlagshipCatalog.all.filter { host.installedPlugins[$0.id] != nil }.count
        return HStack(spacing: 10) {
            if spanCols >= 3 {
                HStack(spacing: -5) {
                    ForEach(Array(FlagshipCatalog.all.prefix(6)), id: \.id) { m in
                        let tint = M.categoryTint(m.category)
                        Glyph(m.iconSymbol, 11)
                            .foregroundStyle(tint)
                            .frame(width: 26, height: 26)
                            .background(tint.opacity(0.16), in: Circle())
                            .background(M.card, in: Circle())
                    }
                }
            }

            Text(L10n.tf("home.flagships_count", lang: appState.lang, installedCount, FlagshipCatalog.all.count))
                .font(M.Fonts.label)
                .fontWeight(.semibold)
                .foregroundStyle(M.ink)
                .lineLimit(1)

            Spacer(minLength: 4)

            BentoDirectButton(id: "bento.dock.editToggle") {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                    store.isEditing.toggle()
                }
            } label: { hovered, pressed in
                HStack(spacing: 6) {
                    Glyph(store.isEditing ? "checkmark" : "square.grid.2x2", 12.5)
                    Text(store.isEditing ? appState.t("home.edit_done") : appState.t("home.edit_layout"))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .font(M.Fonts.label)
                        .fontWeight(store.isEditing ? .semibold : .medium)
                }
                .foregroundStyle(store.isEditing ? .white : (hovered ? M.ink : M.ink.opacity(0.86)))
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(
                    M.shape(10).fill(
                        store.isEditing
                            ? M.primaryFill
                            : (pressed || hovered ? M.raised : M.over)
                    )
                )
                .brightness(store.isEditing ? (pressed ? -0.07 : hovered ? 0.05 : 0) : 0)
            }
            .trackBentoButtonFrame("bento.dock.editToggle", in: store)

            if spanCols >= 3 {
                Action("bag.fill", appState.t("tab.marketplace"), kind: .soft) {
                    appState.selectedTab = .marketplace
                }
                Action("lifepreserver", appState.t("sidebar.support"), kind: .soft) {
                    appState.showSupportSheet = true
                }
            }

            Button(action: onOpenPalette) {
                HStack(spacing: 4) {
                    Glyph("magnifyingglass", 11).foregroundStyle(M.sub)
                    KeyCap(label: "⌘K")
                }
                .padding(.horizontal, 8)
                .frame(height: 29)
                .background(M.over, in: M.shape(10))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: tileHeight, maxHeight: tileHeight)
        .clipShape(M.shape(16))
        .elevatedCard(16)
    }

    // MARK: - Shared Mini Visual Helpers

    private func widgetHeader(icon: String, tint: Color, title: String, badge: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Glyph(icon, 12).foregroundStyle(tint)
                Text(title)
                    .font(M.Fonts.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                if let badge {
                    Text(verbatim: badge)
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(tint)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(tint.opacity(0.14), in: Capsule())
                }
                Spacer(minLength: 2)
                Glyph("arrow.up.right", 10).foregroundStyle(M.quiet)
            }
            .frame(height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func radialRing<Center: View>(percent: Double, color: Color, side: CGFloat, lineW: CGFloat, @ViewBuilder center: () -> Center) -> some View {
        ZStack {
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let r = min(size.width, size.height) / 2 - lineW * 0.6
                var bg = Path()
                bg.addArc(center: c, radius: r, startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false)
                ctx.stroke(bg, with: .color(M.over), style: StrokeStyle(lineWidth: lineW, lineCap: .round))
                var fg = Path()
                fg.addArc(center: c, radius: r, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * min(1, max(0.02, percent / 100.0))), clockwise: false)
                ctx.stroke(fg, with: .color(color), style: StrokeStyle(lineWidth: lineW, lineCap: .round))
            }
            .frame(width: side, height: side)
            center()
        }
    }

    private func legendDot(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
                .font(M.Fonts.caption.monospacedDigit())
                .foregroundStyle(M.sub)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}
