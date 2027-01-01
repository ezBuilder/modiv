import ModivBrokers
import ModivCore
import SwiftUI

/// 12종 플래그십 스튜디오 공용 무녹색 고대비 6색 시리즈 팔레트.
enum FlagshipPalette {
    static let primary: Color = M.accent
    static let secondary: Color = M.ok
    static let indigo: Color = M.categoryTint("개발자")
    static let rose: Color = M.categoryTint("디자인")
    static let amber: Color = M.categoryTint("오디오")
    static let cyan: Color = M.categoryTint("창 관리")

    static let all: [Color] = [primary, secondary, indigo, rose, amber, cyan]

    static func series(_ index: Int) -> Color {
        let count = all.count
        let safe = ((index % count) + count) % count
        return all[safe]
    }
}

/// 보더리스 플래그십 스튜디오 상단 헤더.
struct FlagshipStudioHeader<Trailing: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    var badgeText: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    init(
        icon: String,
        tint: Color = M.accent,
        title: String,
        subtitle: String,
        badgeText: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
        self.badgeText = badgeText
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 12) {
            Glyph(icon, 18)
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(tint.opacity(0.14), in: M.shape(11))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 18, weight: .bold))
                        .tracking(-0.3)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    if let badgeText, !badgeText.isEmpty {
                        StatusPill(label: badgeText, tone: .accent)
                    }
                }
                Text(subtitle)
                    .font(M.Fonts.label)
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            trailing()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .elevatedCard(18)
    }
}

/// 보더리스 스튜디오 섹션 카드 래퍼.
struct FlagshipSectionCard<HeaderTrailing: View, Content: View>: View {
    let title: String?
    var icon: String? = nil
    var tint: Color = M.accent
    var padding: CGFloat = 16
    var radius: CGFloat = 16
    @ViewBuilder var headerTrailing: () -> HeaderTrailing
    @ViewBuilder var content: () -> Content

    init(
        title: String? = nil,
        icon: String? = nil,
        tint: Color = M.accent,
        padding: CGFloat = 16,
        radius: CGFloat = 16,
        @ViewBuilder headerTrailing: @escaping () -> HeaderTrailing = { EmptyView() },
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.icon = icon
        self.tint = tint
        self.padding = padding
        self.radius = radius
        self.headerTrailing = headerTrailing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title, !title.isEmpty {
                // 오른쪽 컨트롤이 온전히 들어가지 않으면 글자를 줄이지 않고 아래 줄로 내린다.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 7) {
                        headerTitle(title)
                            .frame(idealWidth: 160, maxWidth: .infinity, alignment: .leading)
                        headerTrailing()
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        headerTitle(title)
                        headerTrailing()
                    }
                }
            }
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .elevatedCard(radius)
    }

    private func headerTitle(_ title: String) -> some View {
        HStack(spacing: 7) {
            if let icon, !icon.isEmpty {
                Glyph(icon, 13.5).foregroundStyle(tint)
            }
            Text(title)
                .font(M.Fonts.title)
                .foregroundStyle(M.ink)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 고정폭 숫자(`.monospacedDigit()`) 기반 보더리스 KPI 타일.
struct FlagshipKPITile: View {
    let icon: String
    let tint: Color
    let title: String
    let value: String
    var subtitle: String = ""
    var progress: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Glyph(icon, 12.5)
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(tint.opacity(0.14), in: M.shape(7))
                Text(title)
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
                Spacer(minLength: 2)
            }

            Text(value)
                .font(M.Fonts.hero.monospacedDigit())
                .foregroundStyle(M.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let progress {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(M.over)
                        Capsule()
                            .fill(tint)
                            .frame(width: max(6, geo.size.width * min(1, max(0.03, progress / 100.0))))
                    }
                }
                .frame(height: 5)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 96, maxHeight: .infinity, alignment: .topLeading)
        .elevatedCard(15)
    }
}

/// TCC 권한 미승인 시 폴백 동작 설명 + macOS 시스템 설정 딥링크 배너.
struct FlagshipPermissionBanner: View {
    let kind: TCCPermissionKind
    let lang: ResolvedLanguage
    var onRefresh: (() -> Void)? = nil

    private var permissionTitle: String {
        let key = "shell.perm.\(kind.rawValue).title"
        let resolved = L10n.t(key, lang: lang)
        return resolved == key ? (lang == .ko ? kind.titleKo : kind.titleEn) : resolved
    }

    private var permissionDetail: String {
        let key = "shell.perm.\(kind.rawValue).detail"
        let resolved = L10n.t(key, lang: lang)
        return resolved == key ? (lang == .ko ? kind.detailKo : kind.detailEn) : resolved
    }

    var body: some View {
        HStack(spacing: 12) {
            Glyph(kind.iconSymbol, 16)
                .foregroundStyle(M.warn)
                .frame(width: 34, height: 34)
                .background(M.warn.opacity(0.14), in: M.shape(10))

            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tf("store.perm.banner_title", lang: lang, permissionTitle))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(permissionDetail)
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            if let onRefresh {
                Tool("arrow.clockwise", L10n.t("common.refresh", lang: lang), side: 28, action: onRefresh)
            }

            Action("gearshape", L10n.t("common.open_settings", lang: lang), kind: .selected) {
                PermissionCenter.shared.openSystemSettings(for: kind)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(M.warn.opacity(0.09), in: M.shape(15))
    }
}

/// 보더리스 빈 상태 카드.
struct FlagshipEmptyState: View {
    let icon: String
    let title: String
    let subtitle: String
    var actionTitle: String? = nil
    var actionIcon: String = "plus"
    var onAction: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Glyph(icon, 28)
                .foregroundStyle(M.quiet)
            Text(title)
                .font(M.Fonts.title)
                .foregroundStyle(M.ink)
            Text(subtitle)
                .font(M.Fonts.label)
                .foregroundStyle(M.sub)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            if let actionTitle, let onAction {
                Primary(title: actionTitle, icon: actionIcon, action: onAction)
                    .padding(.top, 4)
            }
        }
        .padding(.vertical, 32)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .elevatedCard(16)
    }
}

/// 고정폭 메트릭 키-값 행.
struct FlagshipMetricRow: View {
    let label: String
    let value: String
    var icon: String? = nil
    var tint: Color = M.accent
    var monospaced: Bool = true
    var lang: ResolvedLanguage = .en
    var onCopy: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            if let icon, !icon.isEmpty {
                Glyph(icon, 13)
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(tint.opacity(0.14), in: M.shape(7))
            }
            Text(label)
                .font(M.Fonts.label)
                .foregroundStyle(M.sub)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 6)
            Text(value)
                .font(monospaced ? M.Fonts.metric : M.Fonts.label)
                .foregroundStyle(M.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            if let onCopy {
                Tool("doc.on.doc", L10n.t("common.copy", lang: lang), side: 24, action: onCopy)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(M.over, in: M.shape(11))
    }
}

/// 보더리스 토글 행 (`ModivSwitch` 기반).
struct FlagshipToggleRow: View {
    let icon: String
    var tint: Color = M.accent
    let title: String
    var subtitle: String = ""
    @Binding var isOn: Bool
    var onToggle: ((Bool) -> Void)? = nil

    var body: some View {
        Button {
            isOn.toggle()
            onToggle?(isOn)
        } label: {
            HStack(spacing: 11) {
                Glyph(icon, 14)
                    .foregroundStyle(isOn ? tint : M.sub)
                    .frame(width: 30, height: 30)
                    .background((isOn ? tint : M.sub).opacity(0.14), in: M.shape(9))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(M.Fonts.body)
                        .fontWeight(.medium)
                        .foregroundStyle(M.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 8)
                ModivSwitch(isOn: isOn)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .background(M.over, in: M.shape(12))
        }
        .buttonStyle(.plain)
        .help(subtitle.isEmpty ? title : "\(title) · \(subtitle)")
    }
}

/// 고정폭 수치 표시 보더리스 슬라이더 행.
struct FlagshipSliderRow: View {
    let icon: String
    var tint: Color = M.accent
    let title: String
    let valueLabel: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...100
    var step: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Glyph(icon, 13)
                    .foregroundStyle(tint)
                Text(title)
                    .font(M.Fonts.label)
                    .fontWeight(.medium)
                    .foregroundStyle(M.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Text(valueLabel)
                    .font(M.Fonts.metric)
                    .foregroundStyle(tint)
            }
            if let step, step > 0 {
                let stepCount = (range.upperBound - range.lowerBound) / step
                if stepCount <= 25 {
                    Slider(value: $value, in: range, step: step)
                        .tint(tint)
                } else {
                    Slider(
                        value: Binding(
                            get: { value },
                            set: { raw in
                                let quantized = (round((raw - range.lowerBound) / step) * step) + range.lowerBound
                                value = min(range.upperBound, max(range.lowerBound, quantized))
                            }
                        ),
                        in: range
                    )
                    .tint(tint)
                }
            } else {
                Slider(value: $value, in: range)
                    .tint(tint)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(M.over, in: M.shape(12))
    }
}

/// 실행 중인 앱을 고르는 메뉴의 라벨.
struct FlagshipAppPickerLabel: View {
    let title: String

    var body: some View {
        HStack(spacing: 4) {
            Glyph("macwindow", 11)
            Text(title)
                .font(M.Fonts.caption)
                .fontWeight(.semibold)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(M.over, in: M.shape(8))
    }
}

/// 왼쪽·오른쪽 묶음이 한 줄에 온전히 들어가지 않으면 두 줄로 나누는 도구 줄.
struct FlagshipFitRow<Leading: View, Trailing: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: spacing) {
                HStack(spacing: spacing) { leading() }
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                trailing()
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: spacing) { leading() }
                HStack(spacing: spacing) { trailing() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 스튜디오 내부 세그먼트 탭 바 래퍼.
struct FlagshipTabBar<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let label: (Item) -> String

    var body: some View {
        ModivSegmentedControl(items: items, selection: $selection, label: label)
    }
}

/// 대체 상용 + 오픈소스 앱 배지 스트립.
struct FlagshipReplacesStrip: View {
    let replacesApps: [String]
    let replacesOSS: [String]
    let annualSavingsUSD: Int?
    let lang: ResolvedLanguage

    var body: some View {
        FlowChipLayout(spacing: 6, rowSpacing: 6) {
            ForEach(replacesApps, id: \.self) { app in
                StatusPill(label: app, tone: .accent)
            }
            ForEach(replacesOSS, id: \.self) { oss in
                StatusPill(label: oss, tone: .neutral)
            }
            if let usd = annualSavingsUSD, usd > 0 {
                StatusPill(
                    label: L10n.tf("store.saves_yr", lang: lang, usd),
                    icon: "sparkles",
                    tone: .ok
                )
            }
        }
    }
}
