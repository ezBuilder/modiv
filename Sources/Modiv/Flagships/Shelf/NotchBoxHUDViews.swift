import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - Compact System HUD (Volume / Brightness / DDC / AirPods / Keep Awake / Focus Timer)

struct NotchCompactHUDView: View {
    let notification: NotchHUDNotification
    let anchorStyle: NotchBoxAnchorStyle
    let lang: ResolvedLanguage

    init(
        notification: NotchHUDNotification,
        anchorStyle: NotchBoxAnchorStyle = .notchAttached,
        lang: ResolvedLanguage
    ) {
        self.notification = notification
        self.anchorStyle = anchorStyle
        self.lang = lang
    }

    private var iconSymbol: String {
        switch notification.kind {
        case .volume: return "speaker.wave.2.fill"
        case .brightness: return "sun.max.fill"
        case .ddcBrightness: return "display"
        case .airpods: return "airpodspro"
        case .keepAwake: return "bolt.shield.fill"
        case .focusTimer: return "timer"
        case .lanShare: return "wifi"
        case .shelfDrop: return "tray.and.arrow.down.fill"
        }
    }

    private var tint: Color {
        switch notification.kind {
        case .volume: return M.accent
        case .brightness: return FlagshipPalette.amber
        case .ddcBrightness: return FlagshipPalette.cyan
        case .airpods: return M.ok
        case .keepAwake: return FlagshipPalette.amber
        case .focusTimer: return FlagshipPalette.indigo
        case .lanShare: return FlagshipPalette.cyan
        case .shelfDrop: return FlagshipPalette.indigo
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Glyph(iconSymbol, 13.5)
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(tint.opacity(0.18), in: Circle())

            VStack(alignment: .leading, spacing: 1) {
                Text(notification.title)
                    .font(M.Fonts.small)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !notification.subtitle.isEmpty {
                    Text(notification.subtitle)
                        .font(M.Fonts.caption)
                        .foregroundStyle(Color.white.opacity(0.66))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if let level = notification.level {
                let clamped = max(0, min(1, level))
                let pct = Int((clamped * 100).rounded())
                HStack(spacing: 6) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.16))
                            Capsule()
                                .fill(tint)
                                .frame(width: max(4, geo.size.width * clamped))
                        }
                    }
                    .frame(width: 68, height: 5)
                    Text("\(pct)%")
                        .font(M.Fonts.mono(10.5))
                        .foregroundStyle(.white)
                        .frame(minWidth: 30, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(hudBackground)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var hudBackground: some View {
        if anchorStyle == .notchAttached {
            UnevenRoundedRectangle(
                topLeadingRadius: 8,
                bottomLeadingRadius: 20,
                bottomTrailingRadius: 20,
                topTrailingRadius: 8,
                style: .continuous
            )
            .fill(M.tint(0x0B101B).opacity(0.96))
        } else {
            Capsule()
                .fill(M.tint(0x0B101B).opacity(0.96))
                .shadow(color: Color.black.opacity(0.32), radius: 14, y: 6)
        }
    }
}

// MARK: - Idle Pill & HoverPeek / DragReceive Compact View

struct NotchPeekPillView: View {
    let phase: NotchBoxPhase
    let anchorStyle: NotchBoxAnchorStyle
    let itemCount: Int
    let media: NotchMediaSnapshot
    let quickPeek: NotchBoxQuickPeekSnapshot
    let lang: ResolvedLanguage
    let onTapOpen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }

    var body: some View {
        Button(action: onTapOpen) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    ModivMark(size: 14)
                    if phase == .dragReceive {
                        Text(t("notch.box.drag_ready"))
                            .font(M.Fonts.small)
                            .foregroundStyle(M.ok)
                            .lineLimit(1)
                    } else if media.hasTrack && media.isPlaying {
                        Text(media.title)
                            .font(M.Fonts.small)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    } else {
                        Text(phase == .hoverPeek ? t("notch.box.hover_hint") : t("notch.box.idle_label"))
                            .font(M.Fonts.small)
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                if phase == .hoverPeek {
                    HStack(spacing: 6) {
                        quickMetricChip(icon: "cpu", value: "\(quickPeek.cpuPercent)%")
                        if let bat = quickPeek.batteryPercent {
                            quickMetricChip(
                                icon: quickPeek.isCharging ? "bolt.fill" : "battery.75percent",
                                value: "\(bat)%"
                            )
                        }
                        if itemCount > 0 {
                            HStack(spacing: 3) {
                                Glyph("tray.fill", 9.5)
                                Text("\(itemCount)")
                                    .font(M.Fonts.mono(10))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(M.accent)
                            .padding(.horizontal, 6)
                            .frame(height: 18)
                            .background(M.accent.opacity(0.18), in: Capsule())
                            .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .layoutPriority(1)
                } else if phase == .dragReceive {
                    Glyph("arrow.down.circle.fill", 15)
                        .foregroundStyle(M.ok)
                } else if itemCount > 0 {
                    Text("\(itemCount)")
                        .font(M.Fonts.mono(10))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(Color.white.opacity(0.12), in: Capsule())
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(pillBackground)
        }
        .buttonStyle(.plain)
        .preferredColorScheme(.dark)
        .animation(
            reduceMotion
                ? .easeInOut(duration: NotchBoxTimingConfig.default.reduceMotionFadeDuration)
                : .spring(
                    response: NotchBoxTimingConfig.default.springResponse,
                    dampingFraction: NotchBoxTimingConfig.default.springDamping
                ),
            value: phase
        )
    }

    private func quickMetricChip(icon: String, value: String) -> some View {
        HStack(spacing: 3) {
            Glyph(icon, 8.5)
                .foregroundStyle(Color.white.opacity(0.58))
            Text(value)
                .font(M.Fonts.mono(10))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .frame(height: 18)
        .background(Color.white.opacity(0.08), in: Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private var pillBackground: some View {
        let fillColor = (phase == .dragReceive)
            ? M.tint(0x0E1A1F).opacity(0.97)
            : M.tint(0x0B101B).opacity(0.96)
        if anchorStyle == .notchAttached {
            UnevenRoundedRectangle(
                topLeadingRadius: 6,
                bottomLeadingRadius: 18,
                bottomTrailingRadius: 18,
                topTrailingRadius: 6,
                style: .continuous
            )
            .fill(fillColor)
        } else {
            Capsule()
                .fill(fillColor)
                .shadow(color: Color.black.opacity(0.32), radius: 12, y: 5)
        }
    }
}

// MARK: - Expanded Shelf Quick Tools Strip (Recent Clipboard + Quick Peek + Keep Awake)

struct NotchQuickToolsStrip: View {
    let quickPeek: NotchBoxQuickPeekSnapshot
    let recentClipboard: [NotchQuickClipboardItem]
    let lang: ResolvedLanguage
    let onToggleKeepAwake: () -> Void
    let onCopyClipboardItem: (NotchQuickClipboardItem) -> Void

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }

    var body: some View {
        HStack(spacing: 6) {
            // Quick Peek on-demand metrics (compact icon + value, zero truncation across all 10 languages)
            HStack(spacing: 4) {
                metricBadge("cpu", "\(quickPeek.cpuPercent)%", tooltip: t("notch.box.quick_peek_cpu"))
                metricBadge("memorychip", "\(quickPeek.memoryPercent)%", tooltip: t("notch.box.quick_peek_mem"))
                if let bat = quickPeek.batteryPercent {
                    metricBadge(
                        quickPeek.isCharging ? "bolt.fill" : "battery.75percent",
                        "\(bat)%",
                        tooltip: t("notch.box.quick_peek_bat")
                    )
                }
            }
            .fixedSize(horizontal: true, vertical: false)

            // Keep Awake one-click toggle
            Button(action: onToggleKeepAwake) {
                HStack(spacing: 4) {
                    Glyph(quickPeek.keepAwakeActive ? "bolt.shield.fill" : "bolt.shield", 10)
                    Text(t("notch.box.hud.keep_awake"))
                        .font(M.Fonts.caption)
                        .lineLimit(1)
                }
                .foregroundStyle(quickPeek.keepAwakeActive ? FlagshipPalette.amber : Color.white.opacity(0.72))
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(
                    quickPeek.keepAwakeActive ? FlagshipPalette.amber.opacity(0.18) : Color.white.opacity(0.08),
                    in: Capsule()
                )
                .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            // Recent clipboard quick copy items (up to 2 compact chips)
            ForEach(recentClipboard.prefix(2)) { clip in
                Button {
                    onCopyClipboardItem(clip)
                } label: {
                    HStack(spacing: 4) {
                        Glyph(clip.iconSymbol, 9.5)
                            .foregroundStyle(FlagshipPalette.secondary)
                        Text(clip.preview)
                            .font(M.Fonts.caption)
                            .foregroundStyle(.white.opacity(0.86))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: 66, alignment: .leading)
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .background(Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(clip.title)
            }
        }
    }

    private func metricBadge(_ icon: String, _ value: String, tooltip: String) -> some View {
        HStack(spacing: 3) {
            Glyph(icon, 8.5)
                .foregroundStyle(Color.white.opacity(0.54))
            Text(value)
                .font(M.Fonts.mono(9.5))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .frame(height: 20)
        .background(Color.white.opacity(0.07), in: Capsule())
        .fixedSize(horizontal: true, vertical: false)
        .help(tooltip)
    }
}
