import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - Photorealistic 1536px Anti-Aliased MX Master 3S Asset Loader (Zero-Fringe, Cached)

@MainActor
enum MXProductArtwork {
    private static var cachedImage: NSImage?
    private static var didProbe = false

    static func mxMaster3Image() -> NSImage? {
        if didProbe { return cachedImage }
        didProbe = true
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("BundledPlugins/mx_master_3_hero.png"),
            Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/BundledPlugins/mx_master_3_hero.png"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Resources/BundledPlugins/mx_master_3_hero.png")
        ]
        for url in candidates.compactMap({ $0 }) where FileManager.default.fileExists(atPath: url.path) {
            if let img = NSImage(contentsOf: url) {
                cachedImage = img
                return img
            }
        }
        return nil
    }
}

// MARK: - 100% Vector MX Master 3S Silhouette (Fallback)

struct MXVectorSilhouetteGlyph: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            func p(_ nx: CGFloat, _ ny: CGFloat) -> CGPoint {
                CGPoint(x: nx * w, y: ny * h)
            }

            // Ergonomic MX Master 3S body outline
            var bodyPath = Path()
            bodyPath.move(to: p(0.32, 0.08))
            bodyPath.addCurve(to: p(0.76, 0.11), control1: p(0.46, 0.03), control2: p(0.65, 0.04))
            bodyPath.addCurve(to: p(0.84, 0.62), control1: p(0.85, 0.24), control2: p(0.88, 0.44))
            bodyPath.addCurve(to: p(0.42, 0.94), control1: p(0.80, 0.84), control2: p(0.62, 0.96))
            bodyPath.addCurve(to: p(0.14, 0.72), control1: p(0.24, 0.92), control2: p(0.14, 0.84))
            bodyPath.addCurve(to: p(0.22, 0.44), control1: p(0.14, 0.60), control2: p(0.17, 0.50))
            bodyPath.addCurve(to: p(0.32, 0.08), control1: p(0.26, 0.34), control2: p(0.27, 0.18))
            bodyPath.closeSubpath()

            ctx.fill(
                bodyPath,
                with: .linearGradient(
                    Gradient(colors: scheme == .dark
                        ? [Color(red: 0.32, green: 0.34, blue: 0.39), Color(red: 0.17, green: 0.18, blue: 0.22)]
                        : [Color(red: 0.28, green: 0.30, blue: 0.35), Color(red: 0.15, green: 0.16, blue: 0.20)]),
                    startPoint: p(0.3, 0.05),
                    endPoint: p(0.7, 0.95)
                )
            )
            ctx.stroke(
                bodyPath,
                with: .color(Color.white.opacity(scheme == .dark ? 0.18 : 0.24)),
                lineWidth: 1.0
            )

            // Split click seam
            var seam = Path()
            seam.move(to: p(0.54, 0.06))
            seam.addLine(to: p(0.54, 0.39))
            seam.move(to: p(0.27, 0.42))
            seam.addQuadCurve(to: p(0.54, 0.39), control: p(0.40, 0.40))
            seam.addQuadCurve(to: p(0.83, 0.41), control: p(0.68, 0.39))
            ctx.stroke(seam, with: .color(Color.black.opacity(0.45)), lineWidth: 1.0)

            // CNC Stainless MagSpeed Wheel
            let wheelRect = CGRect(x: w * 0.485, y: h * 0.14, width: w * 0.11, height: h * 0.18)
            let wheelPath = Path(roundedRect: wheelRect, cornerRadius: w * 0.04)
            ctx.fill(
                wheelPath,
                with: .linearGradient(
                    Gradient(colors: [Color(white: 0.92), Color(white: 0.58), Color(white: 0.85)]),
                    startPoint: CGPoint(x: wheelRect.minX, y: wheelRect.minY),
                    endPoint: CGPoint(x: wheelRect.maxX, y: wheelRect.maxY)
                )
            )

            // Mode-Shift accent button
            let msRect = CGRect(x: w * 0.50, y: h * 0.35, width: w * 0.08, height: h * 0.08)
            ctx.fill(Path(roundedRect: msRect, cornerRadius: w * 0.025), with: .color(M.accent))

            // Thumb horizontal steel wheel
            let twRect = CGRect(x: w * 0.22, y: h * 0.43, width: w * 0.065, height: h * 0.15)
            ctx.fill(Path(roundedRect: twRect, cornerRadius: w * 0.02), with: .color(Color(white: 0.78)))
        }
    }
}

// MARK: - 10-Language Localization Helpers for MXMouse Models

extension MXWheelPhysicalMode {
    func localizedTitle(lang: ResolvedLanguage) -> String {
        switch self {
        case .ratchet: return L10n.t("mxmouse.wheel_mode.ratchet", lang: lang)
        case .freeSpin: return L10n.t("mxmouse.wheel_mode.freeSpin", lang: lang)
        }
    }
}

extension MXPointerCurveMode {
    func localizedTitle(lang: ResolvedLanguage) -> String {
        L10n.t("mxmouse.curve.\(rawValue)", lang: lang)
    }
}

extension MXScrollEngineMode {
    func localizedTitle(lang: ResolvedLanguage) -> String {
        L10n.t("mxmouse.scroll_mode.\(rawValue)", lang: lang)
    }
}

extension MXThumbWheelRole {
    func localizedTitle(lang: ResolvedLanguage) -> String {
        L10n.t("mxmouse.thumb_role.\(rawValue)", lang: lang)
    }
}

extension MXButtonAction {
    func localizedTitle(lang: ResolvedLanguage) -> String {
        L10n.t("mxmouse.btn.\(rawValue)", lang: lang)
    }
}

extension MXGlobalSettingChangeKey {
    func localizedTitle(lang: ResolvedLanguage) -> String {
        L10n.t("mxmouse.backup.change.\(rawValue)", lang: lang)
    }
}

extension MXProfileBackupError {
    func localizedMessage(lang: ResolvedLanguage) -> String {
        switch self {
        case .invalidJSON:
            return L10n.t("mxmouse.backup.err.invalid_json", lang: lang)
        case let .unsupportedFormat(found):
            return L10n.tf("mxmouse.backup.err.unsupported_format", lang: lang, found)
        case let .invalidSchemaVersion(found):
            return L10n.tf("mxmouse.backup.err.invalid_schema", lang: lang, found)
        case let .newerSchemaVersion(found, maxSupported):
            return L10n.tf("mxmouse.backup.err.newer_schema", lang: lang, found, maxSupported)
        case let .outOfRange(field, detail):
            return L10n.tf("mxmouse.backup.err.out_of_range", lang: lang, field, detail)
        case let .invalidProfile(detail):
            return L10n.tf("mxmouse.backup.err.invalid_profile", lang: lang, detail)
        }
    }
}

// MARK: - Interactive Hotspots & Live Hardware Pulse

enum MXHotspot: String, CaseIterable, Identifiable {
    case middleWheel
    case modeShift
    case thumbWheel
    case forwardButton
    case backButton
    case thumbGesture

    var id: String { rawValue }

    func title(lang: ResolvedLanguage) -> String {
        switch self {
        case .middleWheel: return L10n.t("mxmouse.hotspot.middle_wheel", lang: lang)
        case .modeShift: return L10n.t("mxmouse.hotspot.mode_shift", lang: lang)
        case .thumbWheel: return L10n.t("mxmouse.hotspot.thumb_wheel", lang: lang)
        case .forwardButton: return L10n.t("mxmouse.hotspot.forward_button", lang: lang)
        case .backButton: return L10n.t("mxmouse.hotspot.back_button", lang: lang)
        case .thumbGesture: return L10n.t("mxmouse.hotspot.thumb_gesture", lang: lang)
        }
    }

    func activeActionSummary(settings: MXMouseSettings, profile: MXAppProfile?, lang: ResolvedLanguage) -> String {
        switch self {
        case .middleWheel:
            let act = profile?.middleAction ?? settings.middleAction
            return act == .systemDefault
                ? L10n.t("mxmouse.hotspot.middle_click_default", lang: lang)
                : act.localizedTitle(lang: lang)
        case .modeShift:
            if settings.modeShiftAction == .toggleWheelMode {
                let modeLabel = settings.wheelPhysicalMode.localizedTitle(lang: lang)
                return L10n.tf("mxmouse.hotspot.mode_shift_summary", lang: lang, modeLabel)
            }
            return settings.modeShiftAction.localizedTitle(lang: lang)
        case .thumbWheel:
            let role = profile?.thumbWheelRole ?? settings.thumbWheelRole
            return role.localizedTitle(lang: lang)
        case .forwardButton:
            let act = profile?.forwardAction ?? settings.forwardAction
            return act.localizedTitle(lang: lang)
        case .backButton:
            let act = profile?.backAction ?? settings.backAction
            return act.localizedTitle(lang: lang)
        case .thumbGesture:
            return settings.divertThumbGesture
                ? L10n.t("mxmouse.hotspot.gesture_nav", lang: lang)
                : L10n.t("mxmouse.hotspot.gesture_off", lang: lang)
        }
    }
}

// MARK: - Photorealistic 1536px Studio Stage (Razor-Sharp Anti-Aliased Product View)

struct MXMaster3HeroStageView: View {
    let settings: MXMouseSettings
    let activeProfile: MXAppProfile?
    let selectedHotspot: MXHotspot
    let pulsedHotspotID: String?
    let lang: ResolvedLanguage
    var onSelect: (MXHotspot) -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let mouseSide = min(312.0, min(h - 24, w * 0.48))
            let cx = w * 0.50
            let cy = h * 0.50

            ZStack {
                // 스튜디오 스포트라이트 배경 글로우
                RadialGradient(
                    colors: scheme == .dark
                        ? [M.accent.opacity(0.14), Color.clear]
                        : [M.accent.opacity(0.09), Color.clear],
                    center: .center,
                    startRadius: 20,
                    endRadius: mouseSide * 0.85
                )

                // 1536×1536 디프린지·안티앨리어싱 실사 MX Master 3S 제품 렌더 (외곽 깨짐 0%)
                if let nsImg = MXProductArtwork.mxMaster3Image() {
                    Image(nsImage: nsImg)
                        .resizable()
                        .antialiased(true)
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: mouseSide, height: mouseSide)
                        .shadow(
                            color: Color.black.opacity(scheme == .dark ? 0.58 : 0.22),
                            radius: 24,
                            y: 12
                        )
                        .position(x: cx, y: cy)
                } else {
                    MXVectorSilhouetteGlyph()
                        .frame(width: mouseSide * 0.72, height: mouseSide * 0.86)
                        .position(x: cx, y: cy)
                }

                // 핀과 콜아웃을 잇는 정밀 리더 라인 (Canvas)
                Canvas { ctx, _ in
                    for spot in MXHotspot.allCases {
                        let pin = pinPoint(for: spot, cx: cx, cy: cy, side: mouseSide)
                        let card = calloutAnchor(for: spot, cx: cx, cy: cy, side: mouseSide, width: w)
                        let active = (spot == selectedHotspot) || (pulsedHotspotID == spot.rawValue)
                        var line = Path()
                        line.move(to: pin)
                        line.addLine(to: card)
                        ctx.stroke(
                            line,
                            with: .color(active ? M.accent : M.sub.opacity(scheme == .dark ? 0.36 : 0.28)),
                            style: StrokeStyle(lineWidth: active ? 1.8 : 1.1, lineCap: .round)
                        )
                    }
                }
                .allowsHitTesting(false)

                // 마우스 물리 버튼 위 인터랙티브 핀(○)
                ForEach(MXHotspot.allCases) { spot in
                    let pt = pinPoint(for: spot, cx: cx, cy: cy, side: mouseSide)
                    let selected = spot == selectedHotspot
                    let pulsed = pulsedHotspotID == spot.rawValue
                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                            onSelect(spot)
                        }
                    } label: {
                        ZStack {
                            if selected || pulsed {
                                Circle()
                                    .fill(M.accent.opacity(0.32))
                                    .frame(width: 24, height: 24)
                            }
                            Circle()
                                .fill(selected || pulsed ? M.primaryFill : (scheme == .dark ? M.tint(0x11192A) : Color.white))
                                .frame(width: 13, height: 13)
                                .shadow(color: Color.black.opacity(0.35), radius: 4, y: 1)
                            Circle()
                                .fill(selected || pulsed ? Color.white : M.accent)
                                .frame(width: 5, height: 5)
                        }
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .position(x: pt.x, y: pt.y)
                }

                // 좌우 플로팅 콜아웃 라벨 카드 (버튼명 + 현재 할당 동작)
                ForEach(MXHotspot.allCases) { spot in
                    let pos = calloutCardCenter(for: spot, cx: cx, cy: cy, side: mouseSide, width: w)
                    calloutButton(for: spot, alignTrailing: isLeftSide(spot))
                        .position(x: pos.x, y: pos.y)
                }
            }
        }
        .frame(height: 364)
        .background(
            M.shape(20)
                .fill(
                    LinearGradient(
                        colors: scheme == .dark
                            ? [M.tint(0x131B2E), M.tint(0x0E1422)]
                            : [M.tint(0xEEF3FB), Color.white],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        )
        .clipShape(M.shape(20))
    }

    private func isLeftSide(_ spot: MXHotspot) -> Bool {
        switch spot {
        case .thumbWheel, .forwardButton, .backButton, .thumbGesture: return true
        case .middleWheel, .modeShift: return false
        }
    }

    /// 1536x1536 투명 PNG 내 각 물리 버튼의 1px 정밀 좌표 매핑.
    private func pinPoint(for spot: MXHotspot, cx: CGFloat, cy: CGFloat, side: CGFloat) -> CGPoint {
        let originX = cx - side / 2.0
        let originY = cy - side / 2.0
        let (nx, ny): (CGFloat, CGFloat)
        switch spot {
        case .middleWheel: (nx, ny) = (0.555, 0.250)
        case .modeShift: (nx, ny) = (0.555, 0.405)
        case .thumbWheel: (nx, ny) = (0.352, 0.488)
        case .forwardButton: (nx, ny) = (0.335, 0.545)
        case .backButton: (nx, ny) = (0.358, 0.602)
        case .thumbGesture: (nx, ny) = (0.265, 0.610)
        }
        return CGPoint(x: originX + side * nx, y: originY + side * ny)
    }

    private func calloutCardCenter(for spot: MXHotspot, cx: CGFloat, cy: CGFloat, side: CGFloat, width: CGFloat) -> CGPoint {
        let halfW = min(width * 0.34, side * 0.62 + 44)
        let leftX = max(84, cx - halfW)
        let rightX = min(width - 84, cx + halfW)
        let originY = cy - side / 2.0
        switch spot {
        case .middleWheel:
            return CGPoint(x: rightX, y: originY + side * 0.23)
        case .modeShift:
            return CGPoint(x: rightX, y: originY + side * 0.42)
        case .thumbWheel:
            return CGPoint(x: leftX, y: originY + side * 0.24)
        case .forwardButton:
            return CGPoint(x: leftX, y: originY + side * 0.44)
        case .backButton:
            return CGPoint(x: leftX, y: originY + side * 0.64)
        case .thumbGesture:
            return CGPoint(x: leftX, y: originY + side * 0.84)
        }
    }

    private func calloutAnchor(for spot: MXHotspot, cx: CGFloat, cy: CGFloat, side: CGFloat, width: CGFloat) -> CGPoint {
        let c = calloutCardCenter(for: spot, cx: cx, cy: cy, side: side, width: width)
        return CGPoint(x: isLeftSide(spot) ? c.x + 56 : c.x - 56, y: c.y)
    }

    private func calloutButton(for spot: MXHotspot, alignTrailing: Bool) -> some View {
        let selected = spot == selectedHotspot
        let pulsed = pulsedHotspotID == spot.rawValue
        return Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                onSelect(spot)
            }
        } label: {
            VStack(alignment: alignTrailing ? .trailing : .leading, spacing: 2) {
                Text(spot.title(lang: lang))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(selected || pulsed ? .white : M.ink)
                    .lineLimit(1)
                Text(spot.activeActionSummary(settings: settings, profile: activeProfile, lang: lang))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(selected || pulsed ? Color.white.opacity(0.86) : M.sub)
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .frame(minWidth: 122, alignment: alignTrailing ? .trailing : .leading)
            .background(
                selected || pulsed
                    ? M.primaryFill
                    : (scheme == .dark ? M.tint(0x1A2438).opacity(0.95) : Color.white.opacity(0.96)),
                in: M.shape(11)
            )
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.34 : 0.09),
                radius: selected ? 10 : 6,
                y: 3
            )
            .contentShape(M.shape(11))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Pointer Response Curve Canvas

struct MXPointerCurveGraphView: View {
    let mode: MXPointerCurveMode
    let baseGain: Double
    let customSlope: Double
    let customThreshold: Double
    let lang: ResolvedLanguage

    var body: some View {
        let pts = MXPointerCurveProcessor.previewCurve(
            mode: mode,
            baseGain: baseGain,
            customSlope: customSlope,
            customThreshold: customThreshold,
            samples: 40
        )
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.t("mxmouse.pointer.curve_title", lang: lang))
                    .font(M.Fonts.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                Spacer()
                Text(mode.localizedTitle(lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.accent)
            }

            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                let pad: CGFloat = 10

                let refY = h - pad - ((h - pad * 2) * (1.0 / 3.2))
                var refLine = Path()
                refLine.move(to: CGPoint(x: pad, y: refY))
                refLine.addLine(to: CGPoint(x: w - pad, y: refY))
                ctx.stroke(
                    refLine,
                    with: .color(M.sub.opacity(0.28)),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                )

                var curve = Path()
                for (i, val) in pts.enumerated() {
                    let x = pad + (w - pad * 2) * CGFloat(i) / CGFloat(max(1, pts.count - 1))
                    let normY = min(1.0, max(0.05, val / 3.2))
                    let y = h - pad - (h - pad * 2) * CGFloat(normY)
                    if i == 0 {
                        curve.move(to: CGPoint(x: x, y: y))
                    } else {
                        curve.addLine(to: CGPoint(x: x, y: y))
                    }
                }
                var area = curve
                area.addLine(to: CGPoint(x: w - pad, y: h - pad))
                area.addLine(to: CGPoint(x: pad, y: h - pad))
                area.closeSubpath()

                ctx.fill(
                    area,
                    with: .linearGradient(
                        Gradient(colors: [M.accent.opacity(0.26), M.accent.opacity(0.02)]),
                        startPoint: CGPoint(x: 0, y: pad),
                        endPoint: CGPoint(x: 0, y: h - pad)
                    )
                )
                ctx.stroke(
                    curve,
                    with: .color(M.accent),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                )
            }
            .frame(height: 102)
            .background(M.over.opacity(0.55), in: M.shape(12))
        }
    }
}

// MARK: - Live Scroll Feel Calibration Sandbox

struct MXScrollFeelTestPad: View {
    let lang: ResolvedLanguage
    let wheelMode: MXScrollEngineMode
    let speedMultiplier: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Glyph("scroll", 12.5).foregroundStyle(M.accent)
                Text(L10n.t("mxmouse.scroll.sandbox_title", lang: lang))
                    .font(M.Fonts.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                Spacer()
                Text(verbatim: "\(Int((speedMultiplier * 100).rounded()))%")
                    .font(M.Fonts.metric)
                    .foregroundStyle(M.accent)
            }

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 4) {
                    ForEach(1...24, id: \.self) { row in
                        HStack(spacing: 10) {
                            Text(String(format: "%02d", row))
                                .font(M.Fonts.mono(10.5))
                                .foregroundStyle(M.accent)
                                .frame(width: 22, alignment: .trailing)
                            Text(L10n.tf("mxmouse.scroll.sandbox_line", lang: lang, row, wheelMode.localizedTitle(lang: lang)))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.ink)
                            Spacer()
                            Capsule()
                                .fill(row % 4 == 0 ? M.accent.opacity(0.45) : M.over)
                                .frame(width: row % 4 == 0 ? 44 : 20, height: 4.5)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(row % 2 == 0 ? M.over.opacity(0.55) : Color.clear, in: M.shape(7))
                    }
                }
                .padding(7)
            }
            .frame(height: 108)
            .background(M.over.opacity(0.45), in: M.shape(12))
        }
    }
}

// MARK: - 5-Way Thumb Gesture Compass

struct MXThumbGestureCompassView: View {
    @Binding var gestures: MXGestureMap
    let lang: ResolvedLanguage
    var onChange: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            gestureNode(icon: "arrow.up", label: L10n.t("mxmouse.gesture.swipe_up", lang: lang), selection: $gestures.swipeUp)
            HStack(spacing: 8) {
                gestureNode(icon: "arrow.left", label: L10n.t("mxmouse.gesture.swipe_left", lang: lang), selection: $gestures.swipeLeft)
                gestureNode(icon: "hand.tap.fill", label: L10n.t("mxmouse.gesture.single_tap", lang: lang), selection: $gestures.tap, accent: true)
                gestureNode(icon: "arrow.right", label: L10n.t("mxmouse.gesture.swipe_right", lang: lang), selection: $gestures.swipeRight)
            }
            gestureNode(icon: "arrow.down", label: L10n.t("mxmouse.gesture.swipe_down", lang: lang), selection: $gestures.swipeDown)
        }
    }

    private func gestureNode(
        icon: String,
        label: String,
        selection: Binding<MXButtonAction>,
        accent: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Glyph(icon, 10.5).foregroundStyle(accent ? M.accent : M.sub)
                Text(label)
                    .font(M.Fonts.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(accent ? M.accent : M.sub)
            }
            Picker("", selection: Binding(
                get: { selection.wrappedValue },
                set: { newVal in
                    selection.wrappedValue = newVal
                    onChange()
                }
            )) {
                ForEach(MXButtonAction.allCases) { act in
                    Text(act.localizedTitle(lang: lang)).tag(act)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent ? M.accent.opacity(0.11) : M.over, in: M.shape(11))
    }
}
