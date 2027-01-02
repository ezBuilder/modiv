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
        case .download: return "arrow.down.circle.fill"
        case .conversion: return "arrow.triangle.2.circlepath"
        case .update: return "arrow.down.app.fill"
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
        case .download: return M.accent
        case .conversion: return FlagshipPalette.indigo
        case .update: return M.ok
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
    let artworkImage: NSImage?
    let liveActivities: [NotchLiveActivity]
    let quickPeek: NotchBoxQuickPeekSnapshot
    let lang: ResolvedLanguage
    let onTapOpen: () -> Void
    let onDropProviders: (([NSItemProvider]) -> Bool)?
    let embeddedInUnifiedSurface: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDropTargeted = false

    init(
        phase: NotchBoxPhase,
        anchorStyle: NotchBoxAnchorStyle,
        itemCount: Int,
        media: NotchMediaSnapshot,
        artworkImage: NSImage? = nil,
        liveActivities: [NotchLiveActivity] = [],
        quickPeek: NotchBoxQuickPeekSnapshot,
        lang: ResolvedLanguage,
        embeddedInUnifiedSurface: Bool = false,
        onTapOpen: @escaping () -> Void,
        onDropProviders: (([NSItemProvider]) -> Bool)? = nil
    ) {
        self.phase = phase
        self.anchorStyle = anchorStyle
        self.itemCount = itemCount
        self.media = media
        self.artworkImage = artworkImage
        self.liveActivities = liveActivities
        self.quickPeek = quickPeek
        self.lang = lang
        self.embeddedInUnifiedSurface = embeddedInUnifiedSurface
        self.onTapOpen = onTapOpen
        self.onDropProviders = onDropProviders
    }

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }

    private var primaryActivity: NotchLiveActivity? {
        liveActivities.first(where: { !$0.isCompleted }) ?? liveActivities.first
    }

    var body: some View {
        Button(action: onTapOpen) {
            HStack(spacing: 8) {
                leadingCluster

                Spacer(minLength: 4)

                trailingCluster
            }
            .padding(.horizontal, phase == .idlePill ? 12 : 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(pillBackground)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onDrop(of: [.fileURL, .url, .plainText, .image], isTargeted: $isDropTargeted) { providers in
            onDropProviders?(providers) ?? false
        }
        .preferredColorScheme(.dark)
        .animation(
            embeddedInUnifiedSurface
                ? nil
                : (reduceMotion
                    ? .easeInOut(duration: NotchBoxTimingConfig.default.reduceMotionFadeDuration)
                    : .spring(
                        response: NotchBoxTimingConfig.default.springResponse,
                        dampingFraction: NotchBoxTimingConfig.default.springDamping
                    )),
            value: phase
        )
    }

    @ViewBuilder
    private var leadingCluster: some View {
        HStack(spacing: 6) {
            if phase == .dragReceive || isDropTargeted {
                Glyph("tray.and.arrow.down.fill", 12.5)
                    .foregroundStyle(M.ok)
                Text(t("notch.box.drag_ready"))
                    .font(M.Fonts.small)
                    .foregroundStyle(M.ok)
                    .lineLimit(1)
            } else if let activity = primaryActivity {
                Glyph(activity.kind.iconSymbol, 11.5)
                    .foregroundStyle(activityTint(activity.kind))
                Text(activity.title)
                    .font(M.Fonts.small)
                    .foregroundStyle(.white)
                    .lineLimit(1)
            } else if media.hasTrack && media.isPlaying {
                if let art = artworkImage {
                    Image(nsImage: art)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 16, height: 16)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                } else {
                    ModivMark(size: 13)
                }
                Text(media.title)
                    .font(M.Fonts.small)
                    .foregroundStyle(.white)
                    .lineLimit(1)
            } else {
                ModivMark(size: phase == .idlePill ? 12.5 : 14)
                Text(phase == .hoverPeek ? t("notch.box.hover_hint") : t("notch.box.idle_label"))
                    .font(M.Fonts.small)
                    .foregroundStyle(.white.opacity(phase == .idlePill ? 0.84 : 0.94))
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var trailingCluster: some View {
        if phase == .dragReceive || isDropTargeted {
            Glyph("arrow.down.circle.fill", 15)
                .foregroundStyle(M.ok)
        } else if let activity = primaryActivity {
            HStack(spacing: 5) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.16))
                        Capsule()
                            .fill(activityTint(activity.kind))
                            .frame(width: max(4, geo.size.width * (activity.progress ?? 0)))
                    }
                }
                .frame(width: phase == .idlePill ? 36 : 52, height: 4)
                if let pct = activity.progressPercent {
                    Text("\(pct)%")
                        .font(M.Fonts.mono(9.5))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        } else if phase == .hoverPeek {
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
        } else if media.hasTrack && media.isPlaying {
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { idx in
                    Capsule()
                        .fill(M.ok)
                        .frame(width: 2.5, height: idx == 1 ? 11 : 7)
                }
            }
        } else if itemCount > 0 {
            Text("\(itemCount)")
                .font(M.Fonts.mono(9.5))
                .foregroundStyle(.white.opacity(0.88))
                .padding(.horizontal, 6)
                .frame(height: 17)
                .background(Color.white.opacity(0.14), in: Capsule())
        }
    }

    private func activityTint(_ kind: NotchLiveActivityKind) -> Color {
        switch kind {
        case .download: return M.accent
        case .conversion: return FlagshipPalette.indigo
        case .update: return M.ok
        case .transfer: return FlagshipPalette.cyan
        case .notification: return FlagshipPalette.amber
        }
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
        if embeddedInUnifiedSurface {
            Color.clear
        } else {
            let fillColor = (phase == .dragReceive || isDropTargeted)
                ? M.tint(0x0E1A1F).opacity(0.98)
                : M.tint(0x0B101B).opacity(0.96)
            if anchorStyle == .notchAttached || phase == .idlePill {
                // Flush top-center hardware notch or external monitor virtual notch silhouette
                UnevenRoundedRectangle(
                    topLeadingRadius: phase == .idlePill ? 0 : 6,
                    bottomLeadingRadius: phase == .idlePill ? 14 : 18,
                    bottomTrailingRadius: phase == .idlePill ? 14 : 18,
                    topTrailingRadius: phase == .idlePill ? 0 : 6,
                    style: .continuous
                )
                .fill(fillColor)
                .shadow(color: Color.black.opacity(phase == .idlePill ? 0.24 : 0.34), radius: phase == .idlePill ? 8 : 12, y: 4)
            } else {
                Capsule()
                    .fill(fillColor)
                    .shadow(color: Color.black.opacity(0.32), radius: 12, y: 5)
            }
        }
    }
}

// MARK: - Live Activity Progress Strip (Downloads / Conversions / Updates)

struct NotchLiveActivityStrip: View {
    let activities: [NotchLiveActivity]
    let lang: ResolvedLanguage
    let onDismiss: (String) -> Void

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }

    var body: some View {
        VStack(spacing: 6) {
            ForEach(activities.prefix(3)) { activity in
                HStack(spacing: 8) {
                    Glyph(activity.kind.iconSymbol, 12)
                        .foregroundStyle(tint(for: activity.kind))
                        .frame(width: 22, height: 22)
                        .background(tint(for: activity.kind).opacity(0.18), in: Circle())

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(activity.title)
                                .font(M.Fonts.caption)
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if !activity.subtitle.isEmpty {
                                Text(activity.subtitle)
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(Color.white.opacity(0.56))
                                    .lineLimit(1)
                            }
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.14))
                                Capsule()
                                    .fill(activity.isCompleted ? M.ok : tint(for: activity.kind))
                                    .frame(width: max(4, geo.size.width * (activity.progress ?? (activity.isCompleted ? 1.0 : 0.0))))
                            }
                        }
                        .frame(height: 4)
                    }

                    Text(activity.isCompleted ? t("notch.box.activity.completed") : "\(activity.progressPercent ?? 0)%")
                        .font(M.Fonts.mono(10))
                        .foregroundStyle(activity.isCompleted ? M.ok : .white.opacity(0.9))
                        .frame(minWidth: 34, alignment: .trailing)

                    Button {
                        onDismiss(activity.id)
                    } label: {
                        Glyph("xmark", 8.5)
                            .foregroundStyle(Color.white.opacity(0.56))
                            .frame(width: 18, height: 18)
                            .background(Color.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t("common.remove"))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.07), in: M.shape(11))
            }
        }
    }

    private func tint(for kind: NotchLiveActivityKind) -> Color {
        switch kind {
        case .download: return M.accent
        case .conversion: return FlagshipPalette.indigo
        case .update: return M.ok
        case .transfer: return FlagshipPalette.cyan
        case .notification: return FlagshipPalette.amber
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
        VStack(alignment: .leading, spacing: 6) {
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

                Spacer(minLength: 4)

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
            }

            // Recent clipboard quick copy items on dedicated row with zero truncation
            if !recentClipboard.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(recentClipboard.prefix(3)) { clip in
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
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(Color.white.opacity(0.08), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(clip.title)
                        }
                    }
                }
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
