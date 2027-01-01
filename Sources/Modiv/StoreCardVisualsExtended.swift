import ModivCore
import SwiftUI

// MARK: - Bespoke Mini-App Visual Preview Stages for Global Flagships #14 ~ #23

struct ExtendedStoreStageArtwork: View {
    let pluginID: String
    let lang: ResolvedLanguage
    @Environment(\.colorScheme) private var scheme

    private var cardSurface: Color {
        scheme == .dark ? M.tint(0x1D283E).opacity(0.92) : Color.white.opacity(0.95)
    }

    var body: some View {
        switch pluginID {
        case FlagshipCatalog.autoFolderID:
            VStack(spacing: 6) {
                pillRow("Downloads/*.png", "Images/", icon: "folder.badge.gearshape")
                pillRow("IMG_001.png", "2026_001.png", icon: "character.cursor.ibeam")
            }
        case FlagshipCatalog.expanderID:
            HStack(spacing: 8) {
                chip(";today", solid: true)
                Glyph("arrow.right", 11).foregroundStyle(M.accent)
                chip("2026-12-27", solid: false)
            }
        case FlagshipCatalog.soulverID:
            VStack(spacing: 5) {
                pillRow("199 USD to KRW", "278,600", icon: "function")
                pillRow("32평 to m2", "105.79 m2", icon: "equal.circle")
            }
        case FlagshipCatalog.presenterID:
            HStack(spacing: 8) {
                chip("⌘⇧4", solid: true)
                chip("DIM 45%", solid: false)
                chip("PEN", solid: false)
            }
        case FlagshipCatalog.wellnessID:
            HStack(spacing: 10) {
                chip("20:00", solid: true)
                chip("Topre DSP", solid: false)
            }
        case FlagshipCatalog.timeTrackID:
            VStack(spacing: 6) {
                pillRow(L10n.t("store.visual.focus_score", lang: lang), L10n.tf("store.visual.score_points", lang: lang, 88), icon: "chart.pie.fill")
                HStack(spacing: 4) {
                    ForEach([0.7, 0.9, 0.5, 0.85, 0.65, 0.95], id: \.self) { h in
                        Capsule().fill(M.accent.opacity(0.82)).frame(width: 12, height: CGFloat(h * 22))
                    }
                }
            }
        case FlagshipCatalog.netGuardID:
            VStack(spacing: 6) {
                pillRow("WPA3 · 5GHz", "SNR 40dB", icon: "shield.lefthalf.filled")
                pillRow("LaunchAgents", L10n.t("netguard.tab.persistence", lang: lang), icon: "magnifyingglass")
            }
        case FlagshipCatalog.linkRouterID:
            HStack(spacing: 6) {
                chip("github.com", solid: false)
                Glyph("arrow.triangle.branch", 11).foregroundStyle(M.accent)
                chip("Chrome", solid: true)
            }
        case FlagshipCatalog.pdfStudioID:
            HStack(spacing: 8) {
                chip("PDF -72%", solid: true)
                chip("MERGE · AES", solid: false)
            }
        case FlagshipCatalog.mediaConvID:
            HStack(spacing: 8) {
                chip("PNG -> JPG", solid: false)
                chip("Clean ZIP", solid: true)
            }
        case FlagshipCatalog.popActionsID:
            HStack(spacing: 6) {
                chip(L10n.t("common.copy", lang: lang), solid: true)
                chip(L10n.t("store.visual.calc", lang: lang), solid: false)
                chip("TTS", solid: false)
            }
        case FlagshipCatalog.voiceNoteID:
            VStack(spacing: 6) {
                pillRow("00:01 -> 00:04", "SRT · VTT", icon: "waveform.and.mic")
                pillRow("Apple Speech", L10n.t("store.visual.on_device", lang: lang), icon: "captions.bubble.fill")
            }
        case FlagshipCatalog.dialogJumpID:
            VStack(spacing: 6) {
                pillRow("⌘1 Downloads", "Jump", icon: "folder.badge.questionmark")
                pillRow("⌘2 Desktop", "Finder", icon: "star.fill")
            }
        default:
            Glyph("sparkles", 24).foregroundStyle(M.accent)
        }
    }

    private func pillRow(_ left: String, _ right: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Glyph(icon, 11).foregroundStyle(M.accent)
            Text(left).font(M.Fonts.mono(10.5)).foregroundStyle(M.ink).lineLimit(1)
            Spacer()
            Text(right).font(M.Fonts.mono(10.5)).fontWeight(.semibold).foregroundStyle(M.accent).lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(cardSurface, in: M.shape(9))
    }

    private func chip(_ text: String, solid: Bool) -> some View {
        Text(text)
            .font(M.Fonts.mono(11))
            .fontWeight(.semibold)
            .foregroundStyle(solid ? .white : M.ink)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(solid ? M.primaryFill : cardSurface, in: M.shape(9))
    }
}
