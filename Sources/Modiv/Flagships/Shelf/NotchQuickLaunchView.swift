import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// Catalog descriptor for a customizable Notch Quick-Launch favorite action.
struct NotchFavoriteActionDescriptor: Identifiable, Sendable {
    let id: String
    let iconSymbol: String
    let titleEN: String
    let titleKO: String
    let instantAction: QuickInstantAction
    let accentHex: Int

    func title(lang: ResolvedLanguage) -> String {
        lang == .ko ? titleKO : titleEN
    }

    static let catalog: [NotchFavoriteActionDescriptor] = [
        NotchFavoriteActionDescriptor(
            id: "capture_area",
            iconSymbol: "camera.viewfinder",
            titleEN: "Capture",
            titleKO: "영역 캡처",
            instantAction: .captureArea,
            accentHex: 0x38BDF8
        ),
        NotchFavoriteActionDescriptor(
            id: "quick_ocr",
            iconSymbol: "text.viewfinder",
            titleEN: "Quick OCR",
            titleKO: "빠른 OCR",
            instantAction: .quickOCR,
            accentHex: 0x818CF8
        ),
        NotchFavoriteActionDescriptor(
            id: "keep_awake",
            iconSymbol: "bolt.shield.fill",
            titleEN: "Keep Awake",
            titleKO: "절전 방지",
            instantAction: .toggleKeepAwake,
            accentHex: 0xF59E0B
        ),
        NotchFavoriteActionDescriptor(
            id: "pure_paste",
            iconSymbol: "doc.on.clipboard",
            titleEN: "Pure Paste",
            titleKO: "서식 제거",
            instantAction: .togglePurePaste,
            accentHex: 0x22D3EE
        ),
        NotchFavoriteActionDescriptor(
            id: "dark_mode",
            iconSymbol: "circle.lefthalf.filled",
            titleEN: "Appearance",
            titleKO: "화면 모드",
            instantAction: .toggleDarkMode,
            accentHex: 0xA78BFA
        ),
        NotchFavoriteActionDescriptor(
            id: "hide_desktop",
            iconSymbol: "desktopcomputer",
            titleEN: "Desktop",
            titleKO: "바탕화면 숨김",
            instantAction: .toggleHideDesktop,
            accentHex: 0x60A5FA
        ),
        NotchFavoriteActionDescriptor(
            id: "command_palette",
            iconSymbol: "command",
            titleEN: "Palette",
            titleKO: "명령 팔레트",
            instantAction: .openPalette,
            accentHex: 0x34D399
        ),
    ]

    static func descriptor(for id: String) -> NotchFavoriteActionDescriptor? {
        catalog.first(where: { $0.id == id })
    }
}

/// Quick-Launch surface switcher (Action Ring / Deck / Pane), Favorites, and Live Activities.
struct NotchQuickLaunchView: View {
    let favoriteIDs: [String]
    let liveActivities: [NotchLiveActivity]
    let keepAwakeActive: Bool
    let lang: ResolvedLanguage
    let onLaunchSurface: (QuickSurfaceDestination) -> Void
    let onRunFavorite: (NotchFavoriteActionDescriptor) -> Void
    let onToggleFavoriteID: (String) -> Void
    let onDismissActivity: (String) -> Void

    @State private var isEditingFavorites = false

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }

    private var activeFavorites: [NotchFavoriteActionDescriptor] {
        let resolved = favoriteIDs.compactMap { NotchFavoriteActionDescriptor.descriptor(for: $0) }
        return resolved.isEmpty ? Array(NotchFavoriteActionDescriptor.catalog.prefix(4)) : resolved
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 1. Unified Surface Launchers (Ring / Deck / Pane)
            HStack(spacing: 8) {
                surfaceCard(
                    title: t("notch.box.quick.ring"),
                    subtitle: "⌃⌥R",
                    icon: "circle.dotted.circle",
                    tint: M.accent,
                    hitTargetID: "quick.ring"
                ) {
                    onLaunchSurface(.actionRing(urls: nil))
                }

                surfaceCard(
                    title: t("notch.box.quick.deck"),
                    subtitle: "⌃⌥L",
                    icon: "rectangle.stack.fill",
                    tint: FlagshipPalette.indigo,
                    hitTargetID: "quick.deck"
                ) {
                    onLaunchSurface(.hubDeck(frontSuit: nil, spread: false))
                }

                surfaceCard(
                    title: t("notch.box.quick.pane"),
                    subtitle: "⌃⌥P",
                    icon: "square.grid.2x2.fill",
                    tint: FlagshipPalette.cyan,
                    hitTargetID: "quick.pane"
                ) {
                    onLaunchSurface(.hubPane(focusedSuit: nil))
                }
            }

            // 2. Favorites Action Grid
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(t("notch.box.quick.favorites"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(Color.white.opacity(0.62))
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            isEditingFavorites.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Glyph(isEditingFavorites ? "checkmark" : "slider.horizontal.3", 9.5)
                            Text(isEditingFavorites ? t("notch.box.activity.completed") : (lang == .ko ? "편집" : "Edit"))
                                .font(M.Fonts.caption)
                                .lineLimit(1)
                        }
                        .foregroundStyle(isEditingFavorites ? M.ok : Color.white.opacity(0.70))
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                let displayItems = isEditingFavorites ? NotchFavoriteActionDescriptor.catalog : activeFavorites
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 98, maximum: 140), spacing: 6)],
                    spacing: 6
                ) {
                    ForEach(displayItems) { item in
                        favoriteChip(item)
                    }
                }
            }

            // 3. Live Progress Activities (Download / Conversion / Update / Transfer)
            if !liveActivities.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(lang == .ko ? "진행 중인 작업" : "Live Activity")
                        .font(M.Fonts.caption)
                        .foregroundStyle(Color.white.opacity(0.62))
                    NotchLiveActivityStrip(
                        activities: liveActivities,
                        lang: lang,
                        onDismiss: onDismissActivity
                    )
                }
            }
        }
    }

    private func surfaceCard(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        hitTargetID: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Glyph(icon, 15)
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(M.Fonts.small)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(M.Fonts.mono(9.5))
                        .foregroundStyle(Color.white.opacity(0.54))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(Color.white.opacity(0.08), in: M.shape(12))
        }
        .buttonStyle(.plain)
        .reportNotchHitTarget(hitTargetID)
    }

    private func favoriteChip(_ item: NotchFavoriteActionDescriptor) -> some View {
        let isPinned = favoriteIDs.contains(item.id)
        let isKeepAwakeOn = (item.id == "keep_awake" && keepAwakeActive)
        let itemTint = M.tint(item.accentHex)

        return Button {
            if isEditingFavorites {
                onToggleFavoriteID(item.id)
            } else {
                onRunFavorite(item)
            }
        } label: {
            HStack(spacing: 6) {
                Glyph(item.iconSymbol, 11.5)
                    .foregroundStyle(isKeepAwakeOn ? FlagshipPalette.amber : itemTint)
                Text(item.title(lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(.white.opacity(isEditingFavorites && !isPinned ? 0.45 : 0.92))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if isEditingFavorites {
                    Glyph(isPinned ? "checkmark.circle.fill" : "plus.circle", 11)
                        .foregroundStyle(isPinned ? M.ok : Color.white.opacity(0.45))
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .frame(maxWidth: .infinity)
            .background(
                (isKeepAwakeOn
                    ? FlagshipPalette.amber.opacity(0.20)
                    : (isEditingFavorites && isPinned ? itemTint.opacity(0.18) : Color.white.opacity(0.07))),
                in: M.shape(9)
            )
        }
        .buttonStyle(.plain)
        .reportNotchHitTarget("quick.fav.\(item.id)")
    }
}
