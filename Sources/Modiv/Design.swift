import AppKit
import ModivCore
import SwiftUI

enum M {
    private static func adaptive(light: Int, dark: Int, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            let alpha = isDark ? darkAlpha : lightAlpha
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: alpha
            )
        })
    }

    static let ground = Color(nsColor: .windowBackgroundColor)
    static let canvas = adaptive(light: 0xF2F5FA, dark: 0x0F1522)
    static let sidebarTint = adaptive(light: 0xE6EEF8, dark: 0x151E30, lightAlpha: 0.82, darkAlpha: 0.90)
    static let rail = Color(nsColor: .controlBackgroundColor)
    static let plate = Color(nsColor: .windowBackgroundColor)
    static let card = adaptive(light: 0xFFFFFF, dark: 0x1A2336, lightAlpha: 1.0, darkAlpha: 0.96)
    static let cell = adaptive(light: 0xFFFFFF, dark: 0x172032, lightAlpha: 0.96, darkAlpha: 0.92)
    static let over = adaptive(light: 0x0F172A, dark: 0xFFFFFF, lightAlpha: 0.065, darkAlpha: 0.10)
    static let raised = adaptive(light: 0x0F172A, dark: 0xFFFFFF, lightAlpha: 0.11, darkAlpha: 0.15)

    static let ink = adaptive(light: 0x0B1220, dark: 0xF8FAFC)
    static let sub = adaptive(light: 0x334155, dark: 0xCBD5E1)
    static let muted = adaptive(light: 0x475569, dark: 0x94A3B8)
    static let quiet = adaptive(light: 0x526074, dark: 0x94A3B8)

    static let accent = adaptive(light: 0x0066EE, dark: 0x5EA8FF)
    /// 버튼 배경 전용 프라이머리 채움 (다크모드에서 흰 글자 WCAG AA 5.2:1 이상 고대비·눈부심 제로)
    static let primaryFill = adaptive(light: 0x0066EE, dark: 0x2563EB)
    /// 사이드바·목록 선택 행 고대비 강조 배경 (다크/라이트 모두 한눈에 식별)
    static let selectedRow = adaptive(light: 0x0066EE, dark: 0x2563EB, lightAlpha: 0.17, darkAlpha: 0.48)
    /// 사이드바·목록 마우스 호버 은은한 하이라이트
    static let hoverRow = adaptive(light: 0x0F172A, dark: 0xFFFFFF, lightAlpha: 0.055, darkAlpha: 0.08)
    /// 선택된 행 전경 텍스트·아이콘 (다크: 순백, 라이트: 선명한 코발트)
    static let selectedInk = adaptive(light: 0x0052CC, dark: 0xFFFFFF)
    /// 상태 강조(성공·완료) — 녹색 배제, 라이트/다크 모두 WCAG AA+ 고대비 코발트·스카이 블루
    static let ok = adaptive(light: 0x0369A1, dark: 0x38BDF8)
    static let warn = adaptive(light: 0xB45309, dark: 0xFBBF24)
    static let danger = adaptive(light: 0xDC2626, dark: 0xF87171)
    static let wash = adaptive(light: 0x0066EE, dark: 0x3B9BFF, lightAlpha: 0.14, darkAlpha: 0.20)

    static func tint(_ hex: Int) -> Color {
        Color(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }

    static func hexColor(_ raw: String) -> Color? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.hasPrefix("#") else { return nil }
        let hex = String(cleaned.dropFirst())
        guard hex.count == 6 || hex.count == 3 else { return nil }
        let expanded: String
        if hex.count == 3 {
            expanded = hex.map { "\($0)\($0)" }.joined()
        } else {
            expanded = hex
        }
        guard let value = Int(expanded, radix: 16) else { return nil }
        return tint(value)
    }

    static func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024.0 { return String(format: "%.1f KB", kb) }
        let mb = kb / 1024.0
        return String(format: "%.2f MB", mb)
    }

    private static let tintDev = adaptive(light: 0x5856D6, dark: 0x7A78FF)
    private static let tintDesign = adaptive(light: 0xE11D48, dark: 0xFB7185)
    private static let tintSystem = adaptive(light: 0x3B5BDB, dark: 0x748FFC)
    private static let tintAudio = adaptive(light: 0xD97706, dark: 0xFBBF24)
    private static let tintWindow = adaptive(light: 0x0284C7, dark: 0x38BDF8)

    /// 카테고리별 Apple SF 6색 팔레트 — 정적 캐시로 매 렌더마다 동적 NSColor 재할당 방지.
    static func categoryTint(_ category: String) -> Color {
        let lower = category.lowercased()
        if lower.contains("개발") || lower.contains("dev") || lower.contains("보안") || lower.contains("security") { return tintDev }
        if lower.contains("디자인") || lower.contains("design") { return tintDesign }
        if lower.contains("시스템") || lower.contains("system") || lower.contains("하드웨어") || lower.contains("hardware") {
            return tintSystem
        }
        if lower.contains("오디오") || lower.contains("audio") || lower.contains("전원") || lower.contains("power") {
            return tintAudio
        }
        if lower.contains("창") || lower.contains("window") || lower.contains("입력") || lower.contains("input") || lower.contains("협업") || lower.contains("collab") {
            return tintWindow
        }
        return accent
    }

    enum Fonts {
        static let hero = Font.system(size: 20, weight: .semibold)
        static let heading = Font.system(size: 16, weight: .semibold)
        static let title = Font.system(size: 13.5, weight: .semibold)
        static let body = Font.system(size: 13)
        static let label = Font.system(size: 12, weight: .medium)
        static let small = Font.system(size: 11, weight: .semibold)
        static let caption = Font.system(size: 10.5, weight: .medium)
        static let metric = Font.system(size: 11, weight: .medium, design: .monospaced).monospacedDigit()
        static func mono(_ size: CGFloat) -> Font {
            .system(size: size, weight: .medium, design: .monospaced).monospacedDigit()
        }
    }

    static let gap: CGFloat = 20
    static let seam: CGFloat = 10
    static let inset: CGFloat = 12
    static let pad: CGFloat = 24
    static let toolbar: CGFloat = 58

    static func shape(_ radius: CGFloat = 12) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}

struct Glyph: View {
    let name: String
    var size: CGFloat

    init(_ name: String, _ size: CGFloat = 14) {
        self.name = name
        self.size = size
    }

    @MainActor private static var available = [String: Bool]()

    @MainActor private var installed: Bool {
        if let known = Self.available[name] { return known }
        let found = NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        Self.available[name] = found
        return found
    }

    var body: some View {
        if installed {
            Image(systemName: name)
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: size, weight: .medium))
                .frame(width: size + 3, height: size + 3)
                .accessibilityHidden(true)
        } else {
            Text("...")
                .font(M.Fonts.label)
                .accessibilityHidden(true)
        }
    }
}

struct TapStyle: ButtonStyle {
    enum Kind { case plain, soft, primary, selected, destructive }
    var kind: Kind = .plain
    var radius: CGFloat = 10

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, kind: kind, radius: radius)
    }

    private struct Face: View {
        let configuration: Configuration
        let kind: Kind
        let radius: CGFloat
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled

        private var foreground: Color {
            switch kind {
            case .primary: return .white
            case .selected: return M.accent
            case .destructive: return M.danger
            case .plain, .soft: return hover ? M.ink : M.ink.opacity(0.84)
            }
        }

        private var fill: Color {
            switch kind {
            case .primary:
                return M.primaryFill
            case .destructive:
                return configuration.isPressed ? M.danger.opacity(0.22) : hover ? M.danger.opacity(0.15) : M.danger.opacity(0.09)
            case .selected:
                return configuration.isPressed ? M.accent.opacity(0.22) : M.accent.opacity(0.13)
            case .soft:
                return configuration.isPressed ? M.raised : hover ? M.raised : M.over
            case .plain:
                return configuration.isPressed ? M.raised : hover ? M.over : .clear
            }
        }

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .foregroundStyle(foreground)
                .background(M.shape(radius).fill(fill))
                .brightness(kind == .primary ? (configuration.isPressed ? -0.07 : hover ? 0.05 : 0) : 0)
                .scaleEffect(configuration.isPressed ? 0.975 : 1.0)
                .animation(.spring(response: 0.2, dampingFraction: 0.8), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.14), value: hover)
                .opacity(enabled ? 1 : 0.36)
                .onHover { hover = $0 }
        }
    }
}

/// 팝오버·스크롤뷰·창 경계에서 절대 잘리지 않는 최상위 NSPanel 플로팅 툴팁 매니저.
/// 커서와 화면 경계를 실측해 상단 여유가 부족하면 자동으로 아래쪽에 배치하고 좌우 화면 끝에서도 자동 클램핑한다.
@MainActor
final class FloatingTooltipManager {
    static let shared = FloatingTooltipManager()

    private var panel: NSPanel?
    private var showTask: Task<Void, Never>?
    private var activeOwnerID: UUID?

    private init() {}

    func scheduleShow(ownerID: UUID, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        showTask?.cancel()
        activeOwnerID = ownerID
        showTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled, let self, self.activeOwnerID == ownerID else { return }
            self.present(text: trimmed)
        }
    }

    func hide(ownerID: UUID? = nil) {
        if let ownerID, activeOwnerID != ownerID { return }
        showTask?.cancel()
        showTask = nil
        activeOwnerID = nil
        panel?.orderOut(nil)
    }

    private func present(text: String) {
        let font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let textSize = (text as NSString).size(withAttributes: attrs)
        let tipW = ceil(textSize.width) + 20
        let tipH = ceil(textSize.height) + 10

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        let vf = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        // 기본은 커서 아래쪽(메뉴바·팝오버 상단에서도 절대 안 잘림), 하단 여유가 부족할 때만 커서 위쪽 배치
        let gapBelow: CGFloat = 20
        let gapAbove: CGFloat = 14
        let preferBelowY = mouse.y - gapBelow - tipH
        let preferAboveY = mouse.y + gapAbove
        let y: CGFloat
        if preferBelowY >= vf.minY + 8 {
            y = preferBelowY
        } else {
            y = min(vf.maxY - tipH - 8, preferAboveY)
        }
        let rawX = mouse.x - tipW / 2.0
        let x = max(vf.minX + 8, min(vf.maxX - tipW - 8, rawX))

        let targetFrame = CGRect(x: x.rounded(), y: y.rounded(), width: tipW, height: tipH)

        let p: NSPanel
        if let existing = panel {
            p = existing
        } else {
            let created = NSPanel(
                contentRect: targetFrame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = true
            created.ignoresMouseEvents = true
            created.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 4)
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            panel = created
            p = created
        }

        let content = Text(text)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(M.tint(0x0F172A).opacity(0.95), in: M.shape(8))

        let hosting = NSHostingView(rootView: content)
        hosting.frame = CGRect(origin: .zero, size: targetFrame.size)
        p.contentView = hosting
        p.setFrame(targetFrame, display: true)
        p.orderFrontRegardless()
    }
}

struct Tool: View {
    let name: String
    let title: String
    var selected = false
    var side: CGFloat = 30
    let action: () -> Void

    @State private var tooltipOwnerID = UUID()

    init(_ name: String, _ title: String, selected: Bool = false, side: CGFloat = 30, action: @escaping () -> Void) {
        self.name = name
        self.title = title
        self.selected = selected
        self.side = side
        self.action = action
    }

    var body: some View {
        Button {
            FloatingTooltipManager.shared.hide(ownerID: tooltipOwnerID)
            action()
        } label: {
            Glyph(name, side >= 28 ? 14 : 11.5)
                .frame(width: side, height: side)
        }
        .buttonStyle(TapStyle(kind: selected ? .selected : .plain, radius: side * 0.32))
        .accessibilityLabel(title)
        .onHover { hovering in
            if hovering {
                FloatingTooltipManager.shared.scheduleShow(ownerID: tooltipOwnerID, text: title)
            } else {
                FloatingTooltipManager.shared.hide(ownerID: tooltipOwnerID)
            }
        }
        .onDisappear {
            FloatingTooltipManager.shared.hide(ownerID: tooltipOwnerID)
        }
    }
}

struct Action: View {
    let name: String
    let title: String
    var kind: TapStyle.Kind
    var expand: Bool
    let action: () -> Void

    init(
        _ name: String,
        _ title: String,
        kind: TapStyle.Kind = .plain,
        expand: Bool = false,
        action: @escaping () -> Void
    ) {
        self.name = name
        self.title = title
        self.kind = kind
        self.expand = expand
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if !name.isEmpty { Glyph(name, 12.5) }
                Text(title)
                    .lineLimit(1)
                    .fixedSize(horizontal: !expand, vertical: false)
                    .font(M.Fonts.label)
                    .fontWeight(kind == .primary ? .semibold : .medium)
            }
            .padding(.horizontal, 11)
            .frame(maxWidth: expand ? .infinity : nil)
            .frame(height: 29)
        }
        .buttonStyle(TapStyle(kind: kind, radius: 10))
        .help(title)
    }
}

struct Primary: View {
    let title: String
    let icon: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if !icon.isEmpty { Glyph(icon, 13.5) }
                Text(title)
                    .font(M.Fonts.title)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 14)
            .frame(height: 34)
        }
        .buttonStyle(TapStyle(kind: .primary, radius: 17))
        .shadow(color: M.primaryFill.opacity(0.24), radius: 6, y: 3)
    }
}

/// 좌우 휠이 없는 일반 마우스에서도 클릭만으로 모든 항목에 접근하는 자동 줄바꿈 칩 레이아웃.
struct FlowChipLayout: Layout {
    var spacing: CGFloat = 6
    var rowSpacing: CGFloat = 6
    /// true면 제안된 폭을 채우지 않고 내용 폭만 차지한다.
    var hugs = false

    private struct Row {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for (index, view) in subviews.enumerated() {
            var size = view.sizeThatFits(.unspecified)
            if size.width > maxWidth {
                size = view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            }
            if !row.items.isEmpty && row.width + spacing + size.width > maxWidth {
                rows.append(row)
                row = Row()
            }
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append((index, size))
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? (hugs ? .infinity : 600)
        let rows = rows(maxWidth: maxWidth, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + rowSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: hugs ? (rows.map(\.width).max() ?? 0) : maxWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        // 잰 폭과 놓인 폭의 반올림 차이로 줄이 바뀌지 않게 여유를 둔다.
        for row in rows(maxWidth: bounds.width + 0.5, subviews: subviews) {
            var x = bounds.minX
            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y + (row.height - item.size.height) / 2),
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width + spacing
            }
            y += row.height + rowSpacing
        }
    }
}

/// 일반 마우스 사용자를 위한 좌/우 클릭 이동 버튼(< / >) 내장 가로 캐러셀 레일.
struct MouseFriendlyHorizontalRail<Item: Identifiable, Content: View>: View where Item.ID: Hashable {
    let items: [Item]
    var spacing: CGFloat = 10
    @ViewBuilder let content: (Item) -> Content
    @State private var focusIndex: Int = 0

    var body: some View {
        HStack(spacing: 6) {
            if items.count > 2 {
                Button {
                    focusIndex = max(0, focusIndex - 2)
                } label: {
                    Glyph("chevron.left", 11.5)
                        .foregroundStyle(focusIndex > 0 ? M.ink : M.quiet)
                        .frame(width: 26, height: 26)
                        .background(M.card, in: Circle())
                        .shadow(color: Color.black.opacity(0.06), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
                .disabled(focusIndex <= 0)
            }

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: spacing) {
                        ForEach(items) { item in
                            content(item)
                                .id(item.id)
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 2)
                }
                .onChange(of: focusIndex) { _, idx in
                    guard idx >= 0 && idx < items.count else { return }
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        proxy.scrollTo(items[idx].id, anchor: .leading)
                    }
                }
            }

            if items.count > 2 {
                Button {
                    focusIndex = min(max(0, items.count - 1), focusIndex + 2)
                } label: {
                    Glyph("chevron.right", 11.5)
                        .foregroundStyle(focusIndex < items.count - 1 ? M.ink : M.quiet)
                        .frame(width: 26, height: 26)
                        .background(M.card, in: Circle())
                        .shadow(color: Color.black.opacity(0.06), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
                .disabled(focusIndex >= items.count - 1)
            }
        }
    }
}

struct Field: View {
    let hint: String
    @Binding var value: String
    var icon = "magnifyingglass"
    @Environment(\.appLanguage) private var lang

    var body: some View {
        HStack(spacing: 7) {
            Glyph(icon, 12).foregroundStyle(M.sub)
            TextField(hint, text: $value)
                .textFieldStyle(.plain)
                .font(M.Fonts.body)
                .foregroundStyle(M.ink)
            if !value.isEmpty {
                Tool("xmark", L10n.t("shell.field.clear", lang: lang), side: 20) { value = "" }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(M.over, in: M.shape(17))
    }
}

struct Options<Content: View>: View {
    let label: String
    var icon = "ellipsis"
    @ViewBuilder var content: () -> Content

    var body: some View {
        Menu(content: content) {
            Glyph(icon, 13.5)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(label)
        .help(label)
    }
}

struct StatusPill: View {
    enum Tone { case neutral, ok, accent, warn, danger }
    let label: String
    var icon: String? = nil
    var tone: Tone = .neutral

    private var tint: Color {
        switch tone {
        case .neutral: return M.sub
        case .ok: return M.ok
        case .accent: return M.accent
        case .warn: return M.warn
        case .danger: return M.danger
        }
    }

    private var fill: Color {
        switch tone {
        case .neutral: return M.over
        case .ok: return M.ok.opacity(0.13)
        case .accent: return M.accent.opacity(0.13)
        case .warn: return M.warn.opacity(0.14)
        case .danger: return M.danger.opacity(0.14)
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Glyph(icon, 10.5).foregroundStyle(tint)
            } else if tone != .neutral {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            }
            Text(label)
                .font(M.Fonts.small.monospacedDigit())
                .foregroundStyle(tone == .neutral ? M.sub : tint)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(fill, in: Capsule())
    }
}

struct KeyCap: View {
    let label: String
    var body: some View {
        Text(label)
            .font(M.Fonts.mono(10.5))
            .foregroundStyle(M.sub)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(M.over, in: M.shape(6))
            .fixedSize()
    }
}

extension View {
    /// 보더리스 엘리베이션 카드 — 포커스/비포커스 창 모두에서 캔버스와 또렷이 구분된다.
    func elevatedCard(_ radius: CGFloat = 16) -> some View {
        self.background(
            M.shape(radius)
                .fill(M.card)
                .shadow(color: Color.black.opacity(0.055), radius: 8, y: 2)
        )
    }
}

/// macOS 네이티브 동심원 세그먼트 선택 컨트롤 (padding을 배경 안쪽에 배치해 선택 영역이 깔끔함).
struct ModivSegmentedControl<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let label: (Item) -> String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // 폭이 모자라면 글자를 줄이지 않고 다음 줄로 넘긴다.
        FlowChipLayout(spacing: 2, rowSpacing: 2, hugs: true) {
            ForEach(items, id: \.self) { item in
                let active = selection == item
                Button {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
                        selection = item
                    }
                } label: {
                    Text(label(item))
                        .font(M.Fonts.label)
                        .fontWeight(active ? .semibold : .medium)
                        .foregroundStyle(active ? M.ink : M.sub)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background {
                            if active {
                                M.shape(8)
                                    .fill(scheme == .dark ? Color.white.opacity(0.18) : Color.white)
                                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.24 : 0.08), radius: 3, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(M.over, in: M.shape(11))
    }
}

/// macOS 네이티브 감각의 부드러운 애니메이션 토글 스위치 (보더리스).
struct ModivSwitch: View {
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule()
                .fill(isOn ? M.primaryFill : M.over)
                .frame(width: 38, height: 22)
            Circle()
                .fill(Color.white)
                .frame(width: 18, height: 18)
                .shadow(color: Color.black.opacity(0.18), radius: 2, y: 1)
                .padding(2)
        }
        .animation(reduce ? nil : .spring(response: 0.24, dampingFraction: 0.78), value: isOn)
        .accessibilityHidden(true)
    }
}

/// 하단 중앙 플로팅 유리 토스트 — 선택적 인라인 액션("바로 열기" 등) 지원.
struct FloatingToast: View {
    let message: String
    let isError: Bool
    var actionLabel: String? = nil
    var onAction: (() -> Void)? = nil
    var onDismiss: () -> Void = {}
    @Environment(\.appLanguage) private var lang

    var body: some View {
        HStack(spacing: 10) {
            Glyph(isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill", 14)
                .foregroundStyle(isError ? M.danger : M.ok)
            Text(message)
                .font(M.Fonts.label)
                .foregroundStyle(M.ink)
                .lineLimit(isError || message.contains("\n") ? 3 : 1)
            if let actionLabel, let onAction {
                Button {
                    onAction()
                } label: {
                    Text(actionLabel)
                        .font(M.Fonts.small)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(M.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Tool("xmark", L10n.t("common.close", lang: lang), side: 20) { onDismiss() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .crystal(.floating, 20)
    }
}

@MainActor final class AppArtwork {
    static let shared = AppArtwork()
    private let cache = NSCache<NSString, NSImage>()
    private var missing = Set<String>()

    private init() {
        cache.countLimit = 96
        cache.totalCostLimit = 4 * 1024 * 1024
    }

    func purge() {
        cache.removeAllObjects()
        missing.removeAll()
    }

    func image(_ bundleID: String) -> NSImage? {
        if let cached = cache.object(forKey: bundleID as NSString) { return cached }
        guard !missing.contains(bundleID) else { return nil }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            if missing.count < 96 { missing.insert(bundleID) }
            return nil
        }
        return autoreleasepool {
            let resolution = 96
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: resolution,
                pixelsHigh: resolution,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
            let raw = NSWorkspace.shared.icon(forFile: url.path)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.imageInterpolation = .high
            raw.draw(
                in: NSRect(x: 0, y: 0, width: resolution, height: resolution),
                from: .zero,
                operation: .copy,
                fraction: 1
            )
            NSGraphicsContext.restoreGraphicsState()
            rep.size = CGSize(width: 48, height: 48)
            let image = NSImage(size: rep.size)
            image.addRepresentation(rep)
            cache.setObject(image, forKey: bundleID as NSString, cost: rep.bytesPerRow * rep.pixelsHigh)
            return image
        }
    }
}

struct AppGlyph: View {
    var bundle: String?
    var size: CGFloat = 18

    var body: some View {
        if let bundle, let image = AppArtwork.shared.image(bundle) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Glyph("macwindow", size * 0.85)
                .foregroundStyle(M.sub)
                .frame(width: size, height: size)
        }
    }
}

struct ModivDSShowcase: View {
    @State private var query = "Pure Paste"

    var body: some View {
        ZStack {
            Refraction()
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    ModivMark(size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Modiv Design System")
                            .font(M.Fonts.heading)
                            .tracking(-0.3)
                        Text("Zero-Residue Modular Native Host · Liquid Glass 5-Layer")
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                    }
                    Spacer()
                    StatusPill(label: "0 B 잔여", icon: "checkmark.shield.fill", tone: .ok)
                }

                Field(hint: "모듈·클립보드·명령 검색", value: $query)

                HStack(spacing: 8) {
                    StatusPill(label: "Wasm 격리 활성", icon: "lock.shield.fill", tone: .accent)
                    StatusPill(label: "RAM 18.4 MB", icon: "memorychip", tone: .neutral)
                    StatusPill(label: "Pure Paste", icon: "doc.plaintext", tone: .ok)
                    Spacer()
                }

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Tile 계층")
                            .font(M.Fonts.small)
                            .foregroundStyle(M.sub)
                        Text("modiv.clipboard")
                            .font(M.Fonts.title)
                        Text("오프라인 · 16 MB 상한")
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(M.cell, in: M.shape(14))

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Miniature 계층")
                            .font(M.Fonts.small)
                            .foregroundStyle(M.sub)
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(M.tint(0x2563EB))
                                .frame(width: 14, height: 14)
                            Text("#2563EB")
                                .font(M.Fonts.mono(12))
                        }
                        Text("HEX 색상 자동 감지")
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(M.wash, in: M.shape(14))
                }

                HStack(spacing: 8) {
                    Tool("pin.fill", "고정", selected: true) {}
                    Tool("doc.plaintext", "순수 텍스트") {}
                    Action("trash", "0-Byte 삭제", kind: .destructive) {}
                    Spacer()
                    KeyCap(label: "⌘K")
                    Primary(title: "모듈 설치", icon: "plus") {}
                }
            }
            .padding(22)
            .frame(width: 520)
            .crystal(.workspace, 26)
        }
        .frame(width: 680, height: 400)
    }
}
