import AppKit
import ModivBrokers
import ModivCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Stage Coordinate & Dynamic Height Preference Keys

struct NotchHitTargetPreferenceKey: PreferenceKey {
    nonisolated(unsafe) static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct NotchExpandedHeightPreferenceKey: PreferenceKey {
    nonisolated(unsafe) static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

extension View {
    func reportNotchHitTarget(_ id: String) -> some View {
        background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: NotchHitTargetPreferenceKey.self,
                    value: [id: geo.frame(in: .named("notchStage"))]
                )
            }
        )
    }
}

// MARK: - NotchUnifiedStageView (Single-Canvas Spring-Animated Notch Surface)

/// Single persistent SwiftUI stage hosted inside `NotchSurfacePanel`.
///
/// The panel frame is fixed at `metrics.canvasFrame` with `maxY == screen.frame.maxY`
/// (menu-bar flush, zero clipping). Inside that fixed canvas, this view animates smoothly
/// between `idlePill`, `hoverPeek`, `dragReceive`, `compactHUD`, and `expanded` using
/// `ModivNotchSurfaceShape` (concave top flares + convex bottom corners).
struct NotchUnifiedStageView: View {
    @ObservedObject var controller: NotchOverlayController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDropTargeted = false
    @State private var measuredExpandedHeights: [NotchOverlayMode: CGFloat] = [:]

    private var metrics: NotchSurfaceMetrics {
        controller.surfaceMetrics ?? NotchBoxGeometry.computeSurfaceMetrics(
            screen: NotchBoxScreenInfo(
                id: "fallback",
                frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 870),
                safeAreaTop: 0,
                notchWidth: 0,
                notchRect: nil,
                menuBarHeight: 30,
                backingScaleFactor: 2.0
            ),
            expandedContentSize: CGSize(width: 540, height: 420)
        )
    }

    private var isVisibleSurface: Bool {
        if controller.boxPhase == .idlePill {
            return NotchShelfBroker.shared.currentSettings().notchAlwaysShowIdlePill
                || !controller.liveActivities.isEmpty
                || controller.media.isPlaying
                || !controller.items.isEmpty
        }
        return true
    }

    private var hasIdleActivity: Bool {
        !controller.liveActivities.isEmpty || controller.media.isPlaying || !controller.items.isEmpty
    }

    private var activeBodySize: CGSize {
        switch controller.boxPhase {
        case .idlePill:
            return hasIdleActivity ? metrics.idleWingBody.size : metrics.idleBody.size
        case .hoverPeek:
            return metrics.peekBody.size
        case .dragReceive:
            let w = max(metrics.peekBody.width + 44, 356)
            let h = max(metrics.peekBody.height + 24, 68)
            return CGSize(width: w, height: h)
        case .compactHUD:
            let w = max(metrics.peekBody.width + 24, 336)
            let h = max(metrics.peekBody.height + 8, 52)
            return CGSize(width: w, height: h)
        case .expanded:
            let contentSize = expandedContentSize(for: controller.activeMode)
            let w = max(metrics.idleBody.width + 120, contentSize.width)
            let h = metrics.notchInsetHeight + contentSize.height
            return CGSize(width: w, height: h)
        }
    }

    private var activeBottomRadius: CGFloat {
        switch controller.boxPhase {
        case .idlePill:
            return min(11, max(8, metrics.idleBody.height * 0.34))
        case .hoverPeek, .compactHUD:
            return 16
        case .dragReceive:
            return 18
        case .expanded:
            return 22
        }
    }

    private var activeFlareRadius: CGFloat {
        switch controller.boxPhase {
        case .idlePill:
            return 8
        case .hoverPeek, .compactHUD:
            return 11
        case .dragReceive:
            return 12
        case .expanded:
            return 16
        }
    }

    private var phaseAnimation: Animation {
        if reduceMotion {
            return .easeInOut(duration: 0.12)
        }
        return .spring(response: 0.36, dampingFraction: 0.80)
    }

    private func expandedContentSize(for mode: NotchOverlayMode) -> CGSize {
        let measured = measuredExpandedHeights[mode] ?? 0
        switch mode {
        case .shelf:
            let clipExtra: CGFloat = controller.recentClipboard.isEmpty ? 0 : 28
            let activityExtra: CGFloat = controller.liveActivities.isEmpty ? 0 : 54
            let fallback: CGFloat = (controller.items.isEmpty ? 206 : 196) + clipExtra + activityExtra
            let h = measured > 120 ? min(460, max(160, measured)) : fallback
            return CGSize(width: 492, height: h)
        case .media:
            let fallback: CGFloat = controller.media.duration > 0 ? 208 : 178
            let h = measured > 120 ? min(320, max(150, measured)) : fallback
            return CGSize(width: 440, height: h)
        case .quick:
            let activityExtra: CGFloat = controller.liveActivities.isEmpty ? 0 : 66
            let fallback: CGFloat = 212 + activityExtra
            let h = measured > 120 ? min(460, max(160, measured)) : fallback
            return CGSize(width: 484, height: h)
        case .iceBar:
            return CGSize(width: 528, height: 424)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            if isVisibleSurface {
                notchBody
                    .frame(
                        width: activeBodySize.width + activeFlareRadius * 2,
                        height: activeBodySize.height,
                        alignment: .top
                    )
                    .background(surfaceBackdrop)
                    .clipShape(
                        ModivNotchSurfaceShape(
                            bottomRadius: activeBottomRadius,
                            flareRadius: activeFlareRadius
                        )
                    )
                    .shadow(
                        color: Color.black.opacity(controller.boxPhase == .expanded ? 0.44 : 0.24),
                        radius: controller.boxPhase == .expanded ? 22 : 8,
                        y: controller.boxPhase == .expanded ? 10 : 3
                    )
                    .contentShape(
                        ModivNotchSurfaceShape(
                            bottomRadius: activeBottomRadius,
                            flareRadius: activeFlareRadius
                        )
                    )
                    .reportNotchHitTarget("notch.surface")
                    .onDrop(of: [.fileURL, .url, .plainText, .image], isTargeted: $isDropTargeted) { providers in
                        let accepted = controller.handleDroppedProviders(providers)
                        if accepted && controller.boxPhase != .expanded {
                            controller.showExpanded(lang: controller.currentLang, mode: .shelf)
                        }
                        return accepted
                    }
                    .animation(phaseAnimation, value: controller.boxPhase)
                    .animation(phaseAnimation, value: controller.activeMode)
                    .animation(phaseAnimation, value: activeBodySize.height)
                    .offset(x: metrics.notchRect.midX - metrics.canvasFrame.midX)
            }
        }
        .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: .top
        )
        .coordinateSpace(name: "notchStage")
        .onPreferenceChange(NotchHitTargetPreferenceKey.self) { targets in
            controller.diagnosticHitTargets = targets
        }
        .onPreferenceChange(NotchExpandedHeightPreferenceKey.self) { height in
            guard height > 100, controller.boxPhase == .expanded, controller.activeMode != .iceBar else { return }
            let rounded = height.rounded(.up)
            if abs((measuredExpandedHeights[controller.activeMode] ?? 0) - rounded) > 1.0 {
                measuredExpandedHeights[controller.activeMode] = rounded
            }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var surfaceBackdrop: some View {
        let shape = ModivNotchSurfaceShape(
            bottomRadius: activeBottomRadius,
            flareRadius: activeFlareRadius
        )
        if controller.boxPhase == .expanded && controller.activeMode == .iceBar {
            shape.fill(Color.black)
        } else {
            ZStack {
                shape.fill(Color.black)
                if isDropTargeted || controller.boxPhase == .dragReceive {
                    shape.fill(M.accent.opacity(0.16))
                }
            }
        }
    }

    @ViewBuilder
    private var notchBody: some View {
        VStack(spacing: 0) {
            if metrics.notchInsetHeight > 0 && controller.boxPhase == .expanded {
                hardwareNotchFlankBar
                    .frame(height: metrics.notchInsetHeight)
                    .padding(.horizontal, activeFlareRadius + 14)
            }

            Group {
                switch controller.boxPhase {
                case .idlePill:
                    idleSurfaceContent
                        .padding(.horizontal, activeFlareRadius)
                        .transition(.identity)
                case .hoverPeek, .dragReceive:
                    NotchPeekPillView(
                        phase: controller.boxPhase,
                        anchorStyle: controller.anchorStyle,
                        itemCount: controller.items.count,
                        media: controller.media,
                        artworkImage: controller.artworkImage,
                        liveActivities: controller.liveActivities,
                        quickPeek: controller.quickPeek,
                        lang: controller.currentLang,
                        embeddedInUnifiedSurface: true,
                        onTapOpen: {
                            controller.showExpanded(lang: controller.currentLang, mode: controller.activeMode)
                        },
                        onDropProviders: { providers in
                            let ok = controller.handleDroppedProviders(providers)
                            if ok {
                                controller.showExpanded(lang: controller.currentLang, mode: .shelf)
                            }
                            return ok
                        }
                    )
                    .padding(.horizontal, activeFlareRadius)
                    .transition(.identity)
                case .compactHUD:
                    if let hud = controller.hudNotification {
                        NotchCompactHUDView(
                            notification: hud,
                            anchorStyle: .notchAttached,
                            lang: controller.currentLang
                        )
                        .padding(.horizontal, activeFlareRadius)
                        .transition(.identity)
                    } else {
                        idleSurfaceContent
                            .padding(.horizontal, activeFlareRadius)
                            .transition(.identity)
                    }
                case .expanded:
                    NotchFloatingPanelView(
                        controller: controller,
                        lang: controller.currentLang,
                        embeddedInUnifiedSurface: true
                    )
                    .padding(.horizontal, activeFlareRadius)
                    .transition(.identity)
                }
            }
            .animation(nil, value: controller.boxPhase)
            .transaction { tx in
                tx.animation = nil
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Hardware-notch flanking bar rendered beside the physical camera cutout when expanded.
    private var hardwareNotchFlankBar: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                ModivMark(size: 13)
                Text("Modiv")
                    .font(M.Fonts.caption)
                    .foregroundStyle(Color.white.opacity(0.78))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Color.clear
                .frame(width: max(0, metrics.notchRect.width))

            HStack(spacing: 6) {
                if let topActivity = controller.liveActivities.first, let pct = topActivity.progressPercent {
                    Text("\(pct)%")
                        .font(M.Fonts.mono(10))
                        .foregroundStyle(M.ok)
                } else if !controller.items.isEmpty {
                    Text("\(controller.items.count)")
                        .font(M.Fonts.mono(10))
                        .foregroundStyle(M.accent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// Collapsed idle notch: hardware wings flanking the cutout, or top-flush virtual notch on external displays.
    @ViewBuilder
    private var idleSurfaceContent: some View {
        Button {
            controller.showExpanded(lang: controller.currentLang, mode: controller.activeMode)
        } label: {
            if metrics.isHardwareNotch {
                if hasIdleActivity {
                    HStack(spacing: 0) {
                        // Left wing
                        HStack(spacing: 4) {
                            if let art = controller.artworkImage, controller.media.isPlaying {
                                Image(nsImage: art)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: 14, height: 14)
                                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                            } else if controller.media.isPlaying {
                                Glyph("waveform", 10)
                                    .foregroundStyle(M.ok)
                            } else {
                                ModivMark(size: 11)
                            }
                        }
                        .frame(width: max(22, metrics.wingWidth), alignment: .center)

                        // Physical camera cutout spacer
                        Color.clear
                            .frame(width: max(0, metrics.notchRect.width))

                        // Right wing
                        HStack(spacing: 4) {
                            if let act = controller.liveActivities.first, let pct = act.progressPercent {
                                Text("\(pct)%")
                                    .font(M.Fonts.mono(9.5))
                                    .foregroundStyle(M.ok)
                            } else if !controller.items.isEmpty {
                                Text("\(controller.items.count)")
                                    .font(M.Fonts.mono(9.5))
                                    .foregroundStyle(Color.white.opacity(0.85))
                            } else {
                                Circle()
                                    .fill(Color.white.opacity(0.32))
                                    .frame(width: 5, height: 5)
                            }
                        }
                        .frame(width: max(22, metrics.wingWidth), alignment: .center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                // External monitor top-flush virtual notch (matches menu bar height, zero clipping)
                HStack(spacing: 7) {
                    if let art = controller.artworkImage, controller.media.isPlaying {
                        Image(nsImage: art)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 15, height: 15)
                            .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                    } else if let act = controller.liveActivities.first {
                        Glyph(act.kind.iconSymbol, 10.5)
                            .foregroundStyle(M.accent)
                    } else if controller.media.isPlaying {
                        Glyph("waveform", 10.5)
                            .foregroundStyle(M.ok)
                    } else {
                        ModivMark(size: 12)
                    }

                    if let act = controller.liveActivities.first {
                        Text(act.title)
                            .font(M.Fonts.caption)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let pct = act.progressPercent {
                            Text("\(pct)%")
                                .font(M.Fonts.mono(9.5))
                                .foregroundStyle(M.ok)
                        }
                    } else if controller.media.isPlaying && controller.media.hasTrack {
                        Text(controller.media.title)
                            .font(M.Fonts.caption)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Glyph("waveform", 9.5)
                            .foregroundStyle(M.ok)
                    } else {
                        Text("Modiv")
                            .font(M.Fonts.caption)
                            .foregroundStyle(Color.white.opacity(0.78))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if !controller.items.isEmpty {
                            Text("\(controller.items.count)")
                                .font(M.Fonts.mono(9.5))
                                .foregroundStyle(M.accent)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.t("notch.box.open_accessibility", lang: controller.currentLang))
    }
}
