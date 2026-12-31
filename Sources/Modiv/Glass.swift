import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

enum GlassLayer { case sidebar, workspace, tile, floating, command, miniature }

private struct SavingMemoryKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var savingMemory: Bool {
        get { self[SavingMemoryKey.self] }
        set { self[SavingMemoryKey.self] = newValue }
    }
}

/// 공통 부품(입력칸, 토스트, 모듈 화면)이 쓰는 앱 언어. 창의 뿌리 화면이 넣고, 없으면 시스템 언어를 따른다.
private struct AppLanguageKey: EnvironmentKey {
    static var defaultValue: ResolvedLanguage { AppLanguage.system.resolved() }
}

extension EnvironmentValues {
    var appLanguage: ResolvedLanguage {
        get { self[AppLanguageKey.self] }
        set { self[AppLanguageKey.self] = newValue }
    }
}

/// macOS 26/27 네이티브 Liquid Glass 5계층.
/// GlassEffectContainer(OpticalGroup) 없이 개별 패널에만 적용해 본문 덮임 없이 선명히 투과된다.
private struct Crystal: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduce
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme
    @Environment(\.savingMemory) private var saving

    let layer: GlassLayer
    let radius: CGFloat
    let focus: Bool

    private func light(top: Double, bottom: Double) -> LinearGradient {
        let colors = scheme == .dark
            ? [M.tint(0x364359).opacity(top), M.tint(0x11192B).opacity(min(1.0, bottom))]
            : [Color.white.opacity(top), Color.white.opacity(bottom)]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    @ViewBuilder func body(content: Content) -> some View {
        let shape = M.shape(radius)
        if reduce {
            content
                .clipShape(shape)
                .background(Color(nsColor: .windowBackgroundColor), in: shape)
        } else if saving {
            let top: Double = layer == .tile ? 0.36 : layer == .workspace ? 0.78 : 0.94
            let bottom: Double = scheme == .dark ? min(1.0, top + 0.10) : max(0.24, top - 0.14)
            content
                .clipShape(shape)
                .background {
                    shape.fill(light(top: top, bottom: bottom))
                        .background(focus ? M.accent.opacity(0.08) : Color.clear, in: shape)
                }
        } else if #available(macOS 26, *) {
            switch layer {
            case .sidebar:
                content
                    .clipShape(shape)
                    .background {
                        shape.fill(M.sidebarTint)
                            .glassEffect(.regular, in: shape)
                            .shadow(color: Color.black.opacity(scheme == .dark ? 0.28 : 0.06), radius: 12, y: 4)
                    }
            case .tile:
                content
                    .clipShape(shape)
                    .background {
                        shape.fill(scheme == .dark ? M.tint(0x1B2538).opacity(0.60) : Color.white.opacity(0.58))
                            .background(focus ? M.accent.opacity(0.08) : Color.clear, in: shape)
                            .glassEffect(.clear, in: shape)
                    }
            case .workspace:
                content
                    .clipShape(shape)
                    .background {
                        shape.fill(scheme == .dark ? M.tint(0x0D1422).opacity(0.84) : M.tint(0xE6EDF6).opacity(0.76))
                            .glassEffect(.regular, in: shape)
                            .shadow(color: Color.black.opacity(scheme == .dark ? 0.28 : 0.06), radius: 12, y: 4)
                    }
            case .miniature:
                content
                    .clipShape(shape)
                    .background {
                        shape.fill(scheme == .dark ? M.tint(0x1B2538).opacity(0.64) : Color.white.opacity(0.64))
                            .glassEffect(.clear.tint(focus ? M.accent.opacity(0.22) : nil), in: shape)
                            .shadow(color: Color.black.opacity(scheme == .dark ? 0.22 : 0.06), radius: focus ? 10 : 5, y: 3)
                    }
            case .floating:
                content
                    .clipShape(shape)
                    .background {
                        shape.fill(scheme == .dark ? M.tint(0x182234).opacity(0.82) : Color.white.opacity(0.78))
                            .glassEffect(.regular, in: shape)
                            .shadow(color: Color.black.opacity(scheme == .dark ? 0.30 : 0.10), radius: 14, y: 6)
                    }
            case .command:
                content.glassEffect(.regular.interactive(!still), in: shape)
            }
        } else {
            content
                .clipShape(shape)
                .background(layer == .tile ? Material.ultraThinMaterial : .regularMaterial, in: shape)
                .background(focus ? M.wash : Color.clear, in: shape)
        }
    }
}

extension View {
    func crystal(_ layer: GlassLayer = .floating, _ radius: CGFloat = 22, focus: Bool = false) -> some View {
        modifier(Crystal(layer: layer, radius: radius, focus: focus))
    }
}

/// 투명 타이틀바 영역에서 마우스 드래그로 창을 이동할 수 있게 하는 네이티브 브리지.
struct DragSurface: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
    }
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
}

/// 캐시된 단일 CGContext Refraction 배경.
@MainActor enum Wallpaper {
    private static var bitmap: CGImage?
    private static var darkMode = false

    static func discard() { bitmap = nil }

    static func image(dark: Bool) -> CGImage? {
        if darkMode == dark, let bitmap { return bitmap }
        let w = 1200
        let h = 750
        let rgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: rgb,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }

        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: CGFloat(w), y: -CGFloat(h))

        func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
            CGColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: alpha
            )
        }

        func gradient(_ colors: [CGColor], _ a: CGPoint, _ b: CGPoint) {
            guard let g = CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil) else { return }
            ctx.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }

        func facet(_ points: [CGPoint], _ colors: [CGColor], _ from: CGPoint, _ to: CGPoint) {
            ctx.saveGState()
            ctx.beginPath()
            ctx.move(to: points[0])
            ctx.addCurve(to: points[3], control1: points[1], control2: points[2])
            ctx.addLine(to: CGPoint(x: 1.1, y: 1.1))
            ctx.addLine(to: CGPoint(x: -0.1, y: 1.1))
            ctx.closePath()
            ctx.clip()
            gradient(colors, from, to)
            ctx.restoreGState()
        }

        let top = CGPoint(x: 0.5, y: 0)
        let bottom = CGPoint(x: 0.5, y: 1)
        let tl = CGPoint(x: 0, y: 0)
        let br = CGPoint(x: 1, y: 1)

        if dark {
            gradient([color(0x080D17), color(0x0B1220), color(0x070B14)], tl, br)
            gradient([color(0x22365A, 0.22), color(0x142038, 0.0)], top, bottom)
        } else {
            gradient([color(0xDCE7F5), color(0xD3E1F2), color(0xCFDDF0)], tl, br)
            gradient([color(0xFFFFFF, 0.36), color(0xFFFFFF, 0.0)], top, bottom)
        }

        darkMode = dark
        bitmap = ctx.makeImage()
        return bitmap
    }
}

struct Refraction: View {
    @Environment(\.colorScheme) private var style
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.savingMemory) private var saving
    var animate = false
    @State private var drift = false

    var body: some View {
        Group {
            if saving {
                let tones = style == .dark ? [0x1A2840, 0x0E182D, 0x070E22] : [0xE2EFFA, 0xB8D6F3, 0x618BCE]
                LinearGradient(colors: tones.map(M.tint), startPoint: .topLeading, endPoint: .bottomTrailing)
            } else if let bitmap = Wallpaper.image(dark: style == .dark) {
                Image(decorative: bitmap, scale: 1)
                    .resizable()
                    .interpolation(.medium)
                    .scaleEffect(animate && !reduce && drift ? 1.05 : 1, anchor: .bottomTrailing)
            } else {
                M.ground
            }
        }
        .task(id: animate && !reduce && !saving) {
            guard animate && !reduce && !saving else { drift = false; return }
            withAnimation(.easeInOut(duration: 6).repeatCount(2, autoreverses: true)) { drift = true }
        }
        .clipped()
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Modiv 고유 3-모듈 결합 기하학 마크.
struct ModivMark: View {
    var size: CGFloat = 26

    var body: some View {
        let pieces = ModivMarkSpec.layered.pieces
        let topLeft = pieces[0]
        let topRight = pieces[1]
        let bottom = pieces[2]
        ZStack {
            M.shape(size * topLeft.cornerRatio)
                .fill(LinearGradient(colors: [M.tint(0x2F74FF), M.tint(0x1624C9)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size * topLeft.widthRatio, height: size * topLeft.heightRatio)
                .offset(x: size * topLeft.offsetXRatio, y: size * topLeft.offsetYRatio)

            M.shape(size * topRight.cornerRatio)
                .fill(LinearGradient(colors: [M.tint(0x3BE8FF), M.tint(0x2867FF)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size * topRight.widthRatio, height: size * topRight.heightRatio)
                .opacity(0.95)
                .offset(x: size * topRight.offsetXRatio, y: size * topRight.offsetYRatio)

            M.shape(size * bottom.cornerRatio)
                .fill(LinearGradient(colors: [M.tint(0xFFFFFF), M.tint(0x9BE7FF)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size * bottom.widthRatio, height: size * bottom.heightRatio)
                .opacity(0.92)
                .offset(x: size * bottom.offsetXRatio, y: size * bottom.offsetYRatio)
                .shadow(color: M.tint(0x0E2464).opacity(0.18), radius: size * 0.08, y: size * 0.03)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct ModivAppIcon: View {
    var size: CGFloat = 1024

    var body: some View {
        let scale = size / 1024
        ZStack {
            M.shape(187 * scale)
                .fill(LinearGradient(colors: [M.tint(0xFEFFFF), M.tint(0xC9DCFF)], startPoint: .top, endPoint: .bottom))
                .frame(width: 824 * scale, height: 824 * scale)
                .shadow(color: .black.opacity(0.20), radius: 14 * scale, y: 10 * scale)
            ModivMark(size: 560 * scale)
                .shadow(color: M.tint(0x2450A8).opacity(0.22), radius: 22 * scale, y: 14 * scale)
        }
        .frame(width: size, height: size)
    }
}
