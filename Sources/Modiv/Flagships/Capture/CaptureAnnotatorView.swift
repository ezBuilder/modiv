import AppKit
import CoreGraphics
import ModivBrokers
import ModivCore
import SwiftUI
import UniformTypeIdentifiers

extension CaptureAnnotationTool {
    var icon: String {
        switch self {
        case .arrow: return "arrow.up.right"
        case .stepNumber: return "1.circle.fill"
        case .highlighter: return "highlighter"
        case .textCallout: return "text.bubble"
        case .mosaic: return "square.grid.3x3.fill"
        case .blur: return "aqi.medium"
        case .pixelRuler: return "ruler"
        }
    }

    func label(lang: ResolvedLanguage) -> String {
        switch self {
        case .arrow: return L10nCaptureTables.t("capture.ann.tool.arrow", lang: lang)
        case .stepNumber: return L10nCaptureTables.t("capture.ann.tool.step", lang: lang)
        case .highlighter: return L10nCaptureTables.t("capture.ann.tool.highlighter", lang: lang)
        case .textCallout: return L10nCaptureTables.t("capture.ann.tool.text", lang: lang)
        case .mosaic: return L10nCaptureTables.t("capture.ann.tool.mosaic", lang: lang)
        case .blur: return L10nCaptureTables.t("capture.ann.tool.blur", lang: lang)
        case .pixelRuler: return L10nCaptureTables.t("capture.ann.tool.ruler", lang: lang)
        }
    }
}

enum PresentationGradientPreset: String, CaseIterable, Identifiable {
    case none
    case cobaltOcean
    case twilightIndigo
    case sunsetRose
    case warmAmber
    case slateMinimal

    var id: String { rawValue }

    var colors: (Color, Color) {
        switch self {
        case .none: return (Color.clear, Color.clear)
        case .cobaltOcean: return (M.tint(0x0066EE), M.tint(0x0284C7))
        case .twilightIndigo: return (M.tint(0x4F46E5), M.tint(0x1E1B4B))
        case .sunsetRose: return (M.tint(0xE11D48), M.tint(0xF59E0B))
        case .warmAmber: return (M.tint(0xD97706), M.tint(0x9A3412))
        case .slateMinimal: return (M.tint(0x334155), M.tint(0x0F172A))
        }
    }

    var cgColors: (CGColor, CGColor) {
        switch self {
        case .none:
            return (CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0), CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0))
        case .cobaltOcean:
            return (CGColor(srgbRed: 0.0, green: 0.40, blue: 0.93, alpha: 1), CGColor(srgbRed: 0.01, green: 0.52, blue: 0.78, alpha: 1))
        case .twilightIndigo:
            return (CGColor(srgbRed: 0.31, green: 0.27, blue: 0.90, alpha: 1), CGColor(srgbRed: 0.12, green: 0.11, blue: 0.29, alpha: 1))
        case .sunsetRose:
            return (CGColor(srgbRed: 0.88, green: 0.11, blue: 0.28, alpha: 1), CGColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1))
        case .warmAmber:
            return (CGColor(srgbRed: 0.85, green: 0.47, blue: 0.02, alpha: 1), CGColor(srgbRed: 0.60, green: 0.20, blue: 0.07, alpha: 1))
        case .slateMinimal:
            return (CGColor(srgbRed: 0.20, green: 0.25, blue: 0.33, alpha: 1), CGColor(srgbRed: 0.06, green: 0.09, blue: 0.16, alpha: 1))
        }
    }

    func label(lang: ResolvedLanguage) -> String {
        switch self {
        case .none: return L10nCaptureTables.t("capture.ann.grad.none", lang: lang)
        case .cobaltOcean: return L10nCaptureTables.t("capture.ann.grad.cobalt", lang: lang)
        case .twilightIndigo: return L10nCaptureTables.t("capture.ann.grad.indigo", lang: lang)
        case .sunsetRose: return L10nCaptureTables.t("capture.ann.grad.sunset", lang: lang)
        case .warmAmber: return L10nCaptureTables.t("capture.ann.grad.amber", lang: lang)
        case .slateMinimal: return L10nCaptureTables.t("capture.ann.grad.slate", lang: lang)
        }
    }
}

/// Built-in annotation canvas with CleanShot X style undo/redo & keyboard editing:
/// arrows, numbered steps, highlighter, text callout, CoreImage mosaic/blur,
/// pixel distance ruler, gradient presentation frame, and keyboard manipulation.
struct CaptureAnnotatorView: View {
    let sourceImage: CGImage?
    let sourceToken: UUID?
    let lang: ResolvedLanguage
    var onExportPNG: (Data, CGImage) -> Void
    var onExportFailed: () -> Void
    var onPinToScreen: (CGImage) -> Void
    var onOpenProjectImage: ((CGImage) -> Void)? = nil
    var onProjectStatus: ((String) -> Void)? = nil

    @State private var selectedTool: CaptureAnnotationTool = .arrow
    @State private var selectedColorHex: Int = 0xE11D48
    @State private var strokeWidth: Double = 3.5
    @State private var calloutText: String = ""
    @State private var gradientPreset: PresentationGradientPreset = .cobaltOcean
    @State private var paddingAmount: Double = 28
    @State private var cornerRadiusAmount: Double = 14

    @State private var engine = CaptureAnnotationEngine()
    @State private var draftElement: CaptureAnnotationItem?
    @State private var movingElementID: UUID?
    /// Set only by clicking an element: a just-drawn shape stays selected, but drawing over it must not drag it.
    @State private var clickedElementID: UUID?
    @State private var moveStartNorm: CGPoint?
    @State private var rulerMeasurement: PixelEdgeMeasurement?
    @State private var redactedPreview: CGImage?
    @State private var keyMonitor: Any?
    @State private var keyContext = CaptureAnnotatorKeyContext()
    @State private var pendingProjectRestore: CaptureAnnotationProject?

    private let paletteHexes: [Int] = [
        0xE11D48, // Rose
        0x0066EE, // Cobalt
        0xD97706, // Amber
        0x5856D6, // Indigo
        0x0284C7, // Cyan
        0x0F172A, // Ink
        0xFFFFFF  // White
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            toolBarSection

            if let baseImage = sourceImage {
                canvasStage(image: redactedPreview ?? baseImage, rawImage: baseImage)
                presentationBar(rawImage: baseImage)
            } else {
                FlagshipEmptyState(
                    icon: "pencil.and.outline",
                    title: L10nCaptureTables.t("capture.ann.empty_title", lang: lang),
                    subtitle: L10nCaptureTables.t("capture.ann.empty_sub", lang: lang)
                )
                HStack {
                    Spacer()
                    Action("folder", L10nCaptureTables.t("capture.ann.project_open", lang: lang), kind: .soft) {
                        openProject()
                    }
                    Spacer()
                }
            }
        }
        .background(CaptureAnnotatorHostReader(context: keyContext, image: sourceImage))
        .onChange(of: sourceToken) { _, _ in
            keyContext.image = sourceImage
            if let pending = pendingProjectRestore {
                pendingProjectRestore = nil
                applyRestoredProject(pending, image: sourceImage)
            } else {
                resetCanvasState()
            }
        }
        .onAppear {
            keyContext.image = sourceImage
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
    }

    private func resetCanvasState() {
        engine.reset()
        draftElement = nil
        movingElementID = nil
        clickedElementID = nil
        moveStartNorm = nil
        rulerMeasurement = nil
        redactedPreview = nil
    }

    private var toolBarSection: some View {
        FlagshipSectionCard(padding: 12, radius: 14) {
            VStack(alignment: .leading, spacing: 10) {
                FlowChipLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(CaptureAnnotationTool.allCases) { tool in
                        let active = selectedTool == tool
                        Action(tool.icon, "\(tool.shortcutDigit). \(tool.label(lang: lang))", kind: active ? .primary : .soft) {
                            selectedTool = tool
                        }
                    }
                }

                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        ForEach(paletteHexes, id: \.self) { hex in
                            Button {
                                selectedColorHex = hex
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(M.tint(hex))
                                        .frame(width: 20, height: 20)
                                    if selectedColorHex == hex {
                                        Circle()
                                            .fill(hex == 0xFFFFFF ? M.ink : Color.white)
                                            .frame(width: 6, height: 6)
                                    }
                                }
                                .frame(width: 26, height: 26)
                                .background(selectedColorHex == hex ? M.raised : M.over, in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if selectedTool == .textCallout {
                        Field(hint: L10nCaptureTables.t("capture.ann.callout_hint", lang: lang), value: $calloutText, icon: "text.bubble")
                            .frame(maxWidth: 220)
                    } else {
                        HStack(spacing: 6) {
                            Text(L10nCaptureTables.t("capture.ann.width", lang: lang))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                            Slider(value: $strokeWidth, in: 2...10, step: 0.5)
                                .tint(M.accent)
                                .frame(width: 96)
                            Text(String(format: "%.1f", strokeWidth))
                                .font(M.Fonts.metric)
                                .foregroundStyle(M.ink)
                        }
                    }

                    Spacer(minLength: 4)

                    Tool("arrow.uturn.backward", L10nCaptureTables.t("capture.ann.undo", lang: lang), side: 28) {
                        performUndo()
                    }
                    .disabled(!engine.canUndo)

                    Tool("arrow.uturn.forward", L10nCaptureTables.t("capture.ann.redo", lang: lang), side: 28) {
                        performRedo()
                    }
                    .disabled(!engine.canRedo)

                    Tool("trash", L10nCaptureTables.t("capture.ann.clear", lang: lang), side: 28) {
                        engine.clearAll()
                        rulerMeasurement = nil
                        redactedPreview = nil
                    }
                    .disabled(engine.elements.isEmpty && rulerMeasurement == nil)
                }

                if engine.selectedElement != nil {
                    FlowChipLayout(spacing: 6, rowSpacing: 6) {
                        StatusPill(label: L10nCaptureTables.t("capture.ann.selected", lang: lang), icon: "selection.pin.in.out", tone: .accent)
                        Action("plus.square.on.square", L10nCaptureTables.t("capture.ann.duplicate", lang: lang), kind: .soft) {
                            duplicateSelected()
                        }
                        Action("square.3.layers.3d.top.filled", L10nCaptureTables.t("capture.ann.front", lang: lang), kind: .soft) {
                            if engine.bringSelectedToFront() { refreshRedactionIfNeeded() }
                        }
                        Action("square.3.layers.3d.bottom.filled", L10nCaptureTables.t("capture.ann.back", lang: lang), kind: .soft) {
                            if engine.sendSelectedToBack() { refreshRedactionIfNeeded() }
                        }
                        Action("trash", L10nCaptureTables.t("capture.ann.delete", lang: lang), kind: .soft) {
                            deleteSelected()
                        }
                    }
                }
            }
        }
    }

    private func canvasStage(image: CGImage, rawImage: CGImage) -> some View {
        let aspect = CGFloat(max(1, image.width)) / CGFloat(max(1, image.height))
        let padPreview: CGFloat = gradientPreset == .none ? 0 : CGFloat(paddingAmount) * 0.65

        return VStack(alignment: .leading, spacing: 8) {
            ZStack {
                if gradientPreset != .none {
                    LinearGradient(
                        colors: [gradientPreset.colors.0, gradientPreset.colors.1],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .clipShape(M.shape(16))
                } else {
                    M.shape(16).fill(M.over)
                }

                GeometryReader { geo in
                    let innerW = max(60, geo.size.width - padPreview * 2)
                    let innerH = max(60, geo.size.height - padPreview * 2)
                    let fitted = fitSize(aspect: aspect, in: CGSize(width: innerW, height: innerH))

                    ZStack {
                        Image(decorative: image, scale: 1.0)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: fitted.width, height: fitted.height)
                            .clipShape(M.shape(gradientPreset == .none ? 8 : CGFloat(cornerRadiusAmount) * 0.7))
                            .shadow(
                                color: Color.black.opacity(gradientPreset == .none ? 0.08 : 0.30),
                                radius: gradientPreset == .none ? 4 : 14,
                                y: gradientPreset == .none ? 2 : 6
                            )

                        annotationOverlayCanvas(size: fitted, rawImage: rawImage)
                            .frame(width: fitted.width, height: fitted.height)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        handleDragChanged(value, in: fitted, rawImage: rawImage)
                                    }
                                    .onEnded { value in
                                        handleDragEnded(value, in: fitted, rawImage: rawImage)
                                    }
                            )
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 360)

            HStack(spacing: 12) {
                StatusPill(
                    label: "\(rawImage.width)×\(rawImage.height) px",
                    icon: "photo",
                    tone: .neutral
                )
                StatusPill(
                    label: L10nCaptureTables.tf("capture.ann.marks_fmt", lang: lang, engine.elements.count),
                    icon: "pencil.tip",
                    tone: .accent
                )
                if let ruler = rulerMeasurement {
                    StatusPill(
                        label: "W \(ruler.horizontalSpan)px · H \(ruler.verticalSpan)px (L:\(ruler.leftDistance) R:\(ruler.rightDistance) T:\(ruler.topDistance) B:\(ruler.bottomDistance))",
                        icon: "ruler",
                        tone: .ok
                    )
                }
                Spacer()
                Text(L10nCaptureTables.t("capture.ann.shortcuts", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.quiet)
                    .lineLimit(1)
            }
        }
        .padding(14)
        .elevatedCard(16)
    }

    private func annotationOverlayCanvas(size: CGSize, rawImage: CGImage) -> some View {
        Canvas { ctx, canvasSize in
            let all = engine.elements + (draftElement.map { [$0] } ?? [])
            for item in all {
                let isSelected = (item.id == engine.selectedID && draftElement == nil)
                drawAnnotation(item, in: &ctx, size: canvasSize, isSelected: isSelected)
            }

            if let ruler = rulerMeasurement {
                let scaleX = canvasSize.width / CGFloat(max(1, rawImage.width))
                let scaleY = canvasSize.height / CGFloat(max(1, rawImage.height))
                let cx = ruler.origin.x * scaleX
                let cy = ruler.origin.y * scaleY
                let x0 = max(0, (ruler.origin.x - CGFloat(ruler.leftDistance)) * scaleX)
                let x1 = min(canvasSize.width, (ruler.origin.x + CGFloat(ruler.rightDistance)) * scaleX)
                let y0 = max(0, (ruler.origin.y - CGFloat(ruler.topDistance)) * scaleY)
                let y1 = min(canvasSize.height, (ruler.origin.y + CGFloat(ruler.bottomDistance)) * scaleY)

                var hPath = Path()
                hPath.move(to: CGPoint(x: x0, y: cy))
                hPath.addLine(to: CGPoint(x: x1, y: cy))
                var vPath = Path()
                vPath.move(to: CGPoint(x: cx, y: y0))
                vPath.addLine(to: CGPoint(x: cx, y: y1))

                let rulerColor = FlagshipPalette.rose
                ctx.stroke(hPath, with: .color(rulerColor), style: StrokeStyle(lineWidth: 1.6, dash: [4, 3]))
                ctx.stroke(vPath, with: .color(rulerColor), style: StrokeStyle(lineWidth: 1.6, dash: [4, 3]))
                ctx.fill(Path(ellipseIn: CGRect(x: cx - 3.5, y: cy - 3.5, width: 7, height: 7)), with: .color(rulerColor))
            }
        }
    }

    private func drawAnnotation(
        _ item: CaptureAnnotationItem,
        in ctx: inout GraphicsContext,
        size: CGSize,
        isSelected: Bool
    ) {
        let p0 = CGPoint(x: item.start.x * size.width, y: item.start.y * size.height)
        let p1 = CGPoint(x: item.end.x * size.width, y: item.end.y * size.height)
        let color = M.tint(item.colorHex)
        let fallbackNote = L10nCaptureTables.t("capture.ann.callout_default", lang: lang)

        switch item.tool {
        case .arrow:
            var line = Path()
            line.move(to: p0)
            line.addLine(to: p1)
            ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: item.strokeWidth, lineCap: .round))

            let angle = atan2(p1.y - p0.y, p1.x - p0.x)
            let headLen: CGFloat = max(12, item.strokeWidth * 3.6)
            let a1 = CGPoint(x: p1.x - headLen * cos(angle - .pi / 6), y: p1.y - headLen * sin(angle - .pi / 6))
            let a2 = CGPoint(x: p1.x - headLen * cos(angle + .pi / 6), y: p1.y - headLen * sin(angle + .pi / 6))
            var head = Path()
            head.move(to: p1)
            head.addLine(to: a1)
            head.move(to: p1)
            head.addLine(to: a2)
            ctx.stroke(head, with: .color(color), style: StrokeStyle(lineWidth: item.strokeWidth, lineCap: .round, lineJoin: .round))

            if isSelected {
                drawSelectionRing(at: p0, in: &ctx)
                drawSelectionRing(at: p1, in: &ctx)
            }

        case .stepNumber:
            let radius: CGFloat = 13
            let rect = CGRect(x: p0.x - radius, y: p0.y - radius, width: radius * 2, height: radius * 2)
            ctx.fill(Path(ellipseIn: rect), with: .color(color))
            let text = Text("\(item.stepNumber)")
                .font(.system(size: 12, weight: .bold).monospacedDigit())
                .foregroundStyle(item.colorHex == 0xFFFFFF ? M.ink : Color.white)
            ctx.draw(text, at: p0, anchor: .center)
            if isSelected {
                let halo = rect.insetBy(dx: -4, dy: -4)
                ctx.stroke(Path(ellipseIn: halo), with: .color(M.accent), style: StrokeStyle(lineWidth: 1.6, dash: [4, 2]))
            }

        case .highlighter:
            let rect = CGRect(
                x: min(p0.x, p1.x),
                y: min(p0.y, p1.y),
                width: max(8, abs(p1.x - p0.x)),
                height: max(14, abs(p1.y - p0.y))
            )
            ctx.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(color.opacity(0.32)))
            if isSelected {
                ctx.stroke(Path(roundedRect: rect.insetBy(dx: -3, dy: -3), cornerRadius: 6), with: .color(M.accent), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }

        case .textCallout:
            let metrics = CaptureDisplayGeometry.calloutMetrics(text: item.text, scaleFactor: 1.0, fallbackLabel: fallbackNote)
            let bgRect = CGRect(x: p0.x - 4, y: p0.y - metrics.height / 2, width: metrics.width, height: metrics.height)
            ctx.fill(Path(roundedRect: bgRect, cornerRadius: metrics.cornerRadius), with: .color(color))
            let txt = Text(metrics.label)
                .font(.system(size: metrics.fontSize, weight: .semibold))
                .foregroundStyle(item.colorHex == 0xFFFFFF ? M.ink : Color.white)
            ctx.draw(txt, at: CGPoint(x: bgRect.midX, y: bgRect.midY), anchor: .center)
            if isSelected {
                ctx.stroke(Path(roundedRect: bgRect.insetBy(dx: -3, dy: -3), cornerRadius: metrics.cornerRadius + 2), with: .color(M.accent), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }

        case .mosaic, .blur:
            let r = CGRect(
                x: min(p0.x, p1.x),
                y: min(p0.y, p1.y),
                width: abs(p1.x - p0.x),
                height: abs(p1.y - p0.y)
            )
            if draftElement?.id == item.id {
                ctx.fill(Path(roundedRect: r, cornerRadius: 4), with: .color(M.accent.opacity(0.24)))
            } else if isSelected {
                ctx.stroke(Path(roundedRect: r.insetBy(dx: -2, dy: -2), cornerRadius: 5), with: .color(M.accent), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }

        case .pixelRuler:
            break
        }
    }

    private func drawSelectionRing(at point: CGPoint, in ctx: inout GraphicsContext) {
        let r: CGFloat = 5.5
        let circle = Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2))
        ctx.fill(circle, with: .color(Color.white))
        ctx.stroke(circle, with: .color(M.accent), style: StrokeStyle(lineWidth: 1.8))
    }

    private func presentationBar(rawImage: CGImage) -> some View {
        FlagshipSectionCard(
            title: L10nCaptureTables.t("capture.ann.frame_title", lang: lang),
            icon: "sparkles.rectangle.stack",
            tint: FlagshipPalette.rose,
            padding: 14,
            radius: 15
        ) {
            VStack(alignment: .leading, spacing: 10) {
                FlowChipLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(PresentationGradientPreset.allCases) { preset in
                        let active = gradientPreset == preset
                        Button {
                            gradientPreset = preset
                        } label: {
                            HStack(spacing: 6) {
                                if preset != .none {
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(LinearGradient(colors: [preset.colors.0, preset.colors.1], startPoint: .leading, endPoint: .trailing))
                                        .frame(width: 14, height: 14)
                                }
                                Text(preset.label(lang: lang))
                                    .font(M.Fonts.label)
                                    .foregroundStyle(active ? .white : M.ink)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(active ? M.primaryFill : M.over, in: M.shape(9))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if gradientPreset != .none {
                    HStack(spacing: 12) {
                        FlagshipSliderRow(
                            icon: "arrow.up.left.and.arrow.down.right",
                            tint: FlagshipPalette.rose,
                            title: L10nCaptureTables.t("capture.ann.padding", lang: lang),
                            valueLabel: "\(Int(paddingAmount)) px",
                            value: $paddingAmount,
                            range: 12...96,
                            step: 4
                        )
                        FlagshipSliderRow(
                            icon: "rectangle.roundedtop",
                            tint: FlagshipPalette.primary,
                            title: L10nCaptureTables.t("capture.ann.radius", lang: lang),
                            valueLabel: "\(Int(cornerRadiusAmount)) px",
                            value: $cornerRadiusAmount,
                            range: 0...32,
                            step: 2
                        )
                    }
                }

                HStack(spacing: 8) {
                    Primary(title: L10nCaptureTables.t("capture.ann.export_btn", lang: lang), icon: "square.and.arrow.up") {
                        if let rendered = renderFinalImage(rawImage: rawImage),
                           let png = VisionCaptureBroker.shared.encodePNG(rendered) {
                            VisionCaptureBroker.shared.copyPNGToClipboard(png)
                            onExportPNG(png, rendered)
                        } else {
                            onExportFailed()
                        }
                    }

                    Action("pin.fill", L10nCaptureTables.t("capture.ann.pin_btn", lang: lang), kind: .selected) {
                        if let rendered = renderFinalImage(rawImage: rawImage) {
                            onPinToScreen(rendered)
                        } else {
                            onExportFailed()
                        }
                    }

                    Action("doc.badge.plus", L10nCaptureTables.t("capture.ann.project_save", lang: lang), kind: .soft) {
                        saveProject(rawImage: rawImage)
                    }

                    Action("folder", L10nCaptureTables.t("capture.ann.project_open", lang: lang), kind: .soft) {
                        openProject()
                    }

                    Spacer()
                }
            }
        }
    }

    // MARK: - Interactions & Keyboard Monitor

    private func handleDragChanged(_ value: DragGesture.Value, in fitted: CGSize, rawImage: CGImage) {
        let startNorm = CGPoint(
            x: min(1, max(0, value.startLocation.x / max(1, fitted.width))),
            y: min(1, max(0, value.startLocation.y / max(1, fitted.height)))
        )
        let curNorm = CGPoint(
            x: min(1, max(0, value.location.x / max(1, fitted.width))),
            y: min(1, max(0, value.location.y / max(1, fitted.height)))
        )

        if selectedTool == .pixelRuler {
            let pt = CGPoint(
                x: curNorm.x * CGFloat(rawImage.width),
                y: curNorm.y * CGFloat(rawImage.height)
            )
            rulerMeasurement = VisionCaptureBroker.shared.measurePixelEdges(in: rawImage, at: pt)
            return
        }

        // If a drag starts on an existing element (and we are not already drawing a new element),
        // move that element with a single undo step for the entire drag gesture.
        if let activeID = movingElementID, let origin = moveStartNorm {
            let dx = curNorm.x - origin.x
            let dy = curNorm.y - origin.y
            if engine.updateMoveElement(id: activeID, dxNormalized: dx, dyNormalized: dy) {
                if engine.selectedElement?.tool.isRedaction == true {
                    rebuildRedactedPreview(rawImage: rawImage)
                }
            }
            return
        }

        if draftElement == nil,
           let hitID = engine.hitTest(point: startNorm),
           hitID == clickedElementID, hitID == engine.selectedID,
           engine.beginMoveElement(id: hitID) {
            movingElementID = hitID
            moveStartNorm = startNorm
            _ = engine.updateMoveElement(
                id: hitID,
                dxNormalized: curNorm.x - startNorm.x,
                dyNormalized: curNorm.y - startNorm.y
            )
            return
        }

        draftElement = CaptureAnnotationItem(
            tool: selectedTool,
            start: startNorm,
            end: curNorm,
            colorHex: selectedColorHex,
            strokeWidth: CGFloat(strokeWidth),
            stepNumber: engine.nextStepNumber,
            text: calloutText
        )
    }

    private func handleDragEnded(_ value: DragGesture.Value, in fitted: CGSize, rawImage: CGImage) {
        if selectedTool == .pixelRuler {
            handleDragChanged(value, in: fitted, rawImage: rawImage)
            return
        }
        if movingElementID != nil {
            let committed = engine.endMoveElement()
            movingElementID = nil
            moveStartNorm = nil
            if committed && engine.selectedElement?.tool.isRedaction == true {
                rebuildRedactedPreview(rawImage: rawImage)
            }
            return
        }
        guard let finished = draftElement else { return }
        draftElement = nil

        let dragDist = hypot(finished.end.x - finished.start.x, finished.end.y - finished.start.y)
        let isTap = dragDist < 0.008
        if isTap && selectedTool != .stepNumber && selectedTool != .textCallout {
            if let hit = engine.hitTest(point: finished.start) {
                engine.select(id: hit)
                clickedElementID = hit
                return
            }
            engine.select(id: nil)
            clickedElementID = nil
            return
        }

        engine.add(finished)
        if finished.tool.isRedaction {
            rebuildRedactedPreview(rawImage: rawImage)
        }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Only the window hosting this canvas: pinned panels and popovers keep their own Esc/Delete/arrows.
            guard let window = keyContext.view?.window, event.window === window else { return event }
            // Do not hijack typing inside TextField/NSTextView.
            if window.firstResponder is NSTextView {
                return event
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers ?? ""
            guard let cmd = CaptureKeyCommand.parse(
                characters: chars,
                keyCode: event.keyCode,
                command: flags.contains(.command),
                shift: flags.contains(.shift),
                option: flags.contains(.option)
            ) else {
                return event
            }
            return handleKeyCommand(cmd) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func handleKeyCommand(_ cmd: CaptureKeyCommand) -> Bool {
        switch cmd {
        case .undo:
            guard engine.canUndo else { return false }
            performUndo()
            return true
        case .redo:
            guard engine.canRedo else { return false }
            performRedo()
            return true
        case .deleteSelected:
            return deleteSelected()
        case .duplicateSelected:
            return duplicateSelected()
        case .bringToFront:
            guard engine.bringSelectedToFront() else { return false }
            refreshRedactionIfNeeded()
            return true
        case .sendToBack:
            guard engine.sendSelectedToBack() else { return false }
            refreshRedactionIfNeeded()
            return true
        case .increaseStroke:
            if let next = engine.adjustSelectedStroke(delta: CaptureAnnotationEngine.strokeWidthStep) {
                strokeWidth = Double(next)
            } else {
                strokeWidth = min(10.0, strokeWidth + 0.5)
            }
            return true
        case .decreaseStroke:
            if let next = engine.adjustSelectedStroke(delta: -CaptureAnnotationEngine.strokeWidthStep) {
                strokeWidth = Double(next)
            } else {
                strokeWidth = max(2.0, strokeWidth - 0.5)
            }
            return true
        case .nudge(let dx, let dy):
            guard let raw = keyContext.image else { return false }
            let moved = engine.nudgeSelected(dxPixels: dx, dyPixels: dy, imageWidth: raw.width, imageHeight: raw.height)
            if moved { refreshRedactionIfNeeded() }
            return moved
        case .deselect:
            guard engine.selectedID != nil else { return false }
            engine.select(id: nil)
            return true
        case .selectTool(let tool):
            selectedTool = tool
            return true
        }
    }

    private func performUndo() {
        if engine.undo() {
            refreshRedactionIfNeeded()
        }
    }

    private func performRedo() {
        if engine.redo() {
            refreshRedactionIfNeeded()
        }
    }

    @discardableResult
    private func deleteSelected() -> Bool {
        guard engine.deleteSelected() else { return false }
        refreshRedactionIfNeeded()
        return true
    }

    @discardableResult
    private func duplicateSelected() -> Bool {
        guard let copy = engine.duplicateSelected() else { return false }
        if copy.tool.isRedaction {
            refreshRedactionIfNeeded()
        }
        return true
    }

    private func refreshRedactionIfNeeded() {
        // The key monitor closure outlives view updates, so read the live image instead of the captured one.
        if let raw = keyContext.image {
            rebuildRedactedPreview(rawImage: raw)
        }
    }

    private func rebuildRedactedPreview(rawImage: CGImage) {
        let rects = engine.redactionRects(imageWidth: rawImage.width, imageHeight: rawImage.height)
        if rects.pixelate.isEmpty && rects.blur.isEmpty {
            redactedPreview = nil
        } else {
            redactedPreview = VisionCaptureBroker.shared.renderRedactedImage(
                cgImage: rawImage,
                pixelateRects: rects.pixelate,
                blurRects: rects.blur
            )
        }
    }

    // MARK: - Editable Project Save / Reopen

    private func saveProject(rawImage: CGImage) {
        guard let png = VisionCaptureBroker.shared.encodePNG(rawImage) else {
            onProjectStatus?(L10nCaptureTables.t("capture.ann.project_err_image", lang: lang))
            return
        }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "capture-project.\(CaptureAnnotationProject.fileExtension)"
        if let projectType = UTType(filenameExtension: CaptureAnnotationProject.fileExtension) {
            panel.allowedContentTypes = [projectType]
        } else {
            panel.allowedContentTypes = [.json]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let project = CaptureAnnotationProject(
            imageData: png,
            elements: engine.elements,
            framePreset: gradientPreset.rawValue,
            paddingAmount: paddingAmount,
            cornerRadiusAmount: cornerRadiusAmount
        )
        do {
            try CaptureAnnotationProjectStore.save(project, to: url)
            onProjectStatus?(L10nCaptureTables.t("capture.ann.project_saved", lang: lang))
        } catch let error as CaptureAnnotationProjectError {
            onProjectStatus?(projectErrorMessage(error))
        } catch {
            onProjectStatus?(L10nCaptureTables.t("capture.ann.project_err_write", lang: lang))
        }
    }

    private func openProject() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let projectType = UTType(filenameExtension: CaptureAnnotationProject.fileExtension) {
            panel.allowedContentTypes = [projectType, .json]
        } else {
            panel.allowedContentTypes = [.json]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let project = try CaptureAnnotationProjectStore.load(from: url)
            guard let decoded = project.decodedImage() else {
                onProjectStatus?(L10nCaptureTables.t("capture.ann.project_err_image", lang: lang))
                return
            }
            if let onOpenProjectImage {
                pendingProjectRestore = project
                onOpenProjectImage(decoded)
            } else {
                applyRestoredProject(project, image: decoded)
            }
            onProjectStatus?(L10nCaptureTables.t("capture.ann.project_opened", lang: lang))
        } catch let error as CaptureAnnotationProjectError {
            onProjectStatus?(projectErrorMessage(error))
        } catch {
            onProjectStatus?(L10nCaptureTables.t("capture.ann.project_err_read", lang: lang))
        }
    }

    private func applyRestoredProject(_ project: CaptureAnnotationProject, image: CGImage?) {
        draftElement = nil
        movingElementID = nil
        clickedElementID = nil
        moveStartNorm = nil
        rulerMeasurement = nil
        engine.load(elements: project.elements)
        if let rawPreset = project.framePreset, let preset = PresentationGradientPreset(rawValue: rawPreset) {
            gradientPreset = preset
        }
        if let pad = project.paddingAmount {
            paddingAmount = min(96, max(12, pad))
        }
        if let radius = project.cornerRadiusAmount {
            cornerRadiusAmount = min(32, max(0, radius))
        }
        if let img = image {
            rebuildRedactedPreview(rawImage: img)
        } else {
            redactedPreview = nil
        }
    }

    private func projectErrorMessage(_ error: CaptureAnnotationProjectError) -> String {
        switch error {
        case .fileTooLarge, .imageTooLarge, .tooManyAnnotations:
            return L10nCaptureTables.t("capture.ann.project_err_size", lang: lang)
        case .unsupportedVersion:
            return L10nCaptureTables.t("capture.ann.project_err_version", lang: lang)
        case .invalidImageData:
            return L10nCaptureTables.t("capture.ann.project_err_image", lang: lang)
        case .cannotOverwriteImageFile:
            return L10nCaptureTables.t("capture.ann.project_err_overwrite", lang: lang)
        case .writeFailed:
            return L10nCaptureTables.t("capture.ann.project_err_write", lang: lang)
        case .readFailed:
            return L10nCaptureTables.t("capture.ann.project_err_read", lang: lang)
        case .corruptedData, .invalidAnnotationData:
            return L10nCaptureTables.t("capture.ann.project_err_corrupt", lang: lang)
        }
    }

    // MARK: - Final PNG Composite (Vector + Step Digits + Callout Text + Presentation Frame)

    private func renderFinalImage(rawImage: CGImage) -> CGImage? {
        // Never fall back to the uncovered original when a mosaic/blur exists but could not be rendered.
        let redactions = engine.redactionRects(imageWidth: rawImage.width, imageHeight: rawImage.height)
        let needsRedaction = !redactions.pixelate.isEmpty || !redactions.blur.isEmpty
        if needsRedaction && redactedPreview == nil { return nil }
        let base = redactedPreview ?? rawImage
        let w = base.width
        let h = base.height
        let rgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: rgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return base }

        ctx.draw(base, in: CGRect(x: 0, y: 0, width: w, height: h))

        let fw = CGFloat(w)
        let fh = CGFloat(h)
        let scaleFactor = max(1.0, fw / 640.0)
        let fallbackNote = L10nCaptureTables.t("capture.ann.callout_default", lang: lang)

        // Draw using AppKit NSGraphicsContext flipped to top-left origin so both shapes AND text render crisply.
        NSGraphicsContext.saveGraphicsState()
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.current = nsCtx
        ctx.translateBy(x: 0, y: fh)
        ctx.scaleBy(x: 1, y: -1)

        for item in engine.elements {
            let p0 = CGPoint(x: item.start.x * fw, y: item.start.y * fh)
            let p1 = CGPoint(x: item.end.x * fw, y: item.end.y * fh)
            let cgCol = cgColor(from: item.colorHex)
            let textColor: NSColor = item.colorHex == 0xFFFFFF
                ? NSColor(srgbRed: 0.06, green: 0.09, blue: 0.16, alpha: 1.0)
                : .white

            switch item.tool {
            case .arrow:
                ctx.setStrokeColor(cgCol)
                ctx.setLineWidth(item.strokeWidth * scaleFactor)
                ctx.setLineCap(.round)
                ctx.move(to: p0)
                ctx.addLine(to: p1)
                ctx.strokePath()
                let angle = atan2(p1.y - p0.y, p1.x - p0.x)
                let headLen = max(14, item.strokeWidth * 3.8) * scaleFactor
                ctx.move(to: p1)
                ctx.addLine(to: CGPoint(x: p1.x - headLen * cos(angle - .pi / 6), y: p1.y - headLen * sin(angle - .pi / 6)))
                ctx.move(to: p1)
                ctx.addLine(to: CGPoint(x: p1.x - headLen * cos(angle + .pi / 6), y: p1.y - headLen * sin(angle + .pi / 6)))
                ctx.strokePath()

            case .stepNumber:
                let r: CGFloat = 14 * scaleFactor
                ctx.setFillColor(cgCol)
                ctx.fillEllipse(in: CGRect(x: p0.x - r, y: p0.y - r, width: r * 2, height: r * 2))
                drawCenteredText(
                    "\(item.stepNumber)",
                    in: CGRect(x: p0.x - r, y: p0.y - r, width: r * 2, height: r * 2),
                    font: NSFont.monospacedDigitSystemFont(ofSize: 13 * scaleFactor, weight: .bold),
                    color: textColor
                )

            case .highlighter:
                let rect = CGRect(
                    x: min(p0.x, p1.x),
                    y: min(p0.y, p1.y),
                    width: max(8, abs(p1.x - p0.x)),
                    height: max(16 * scaleFactor, abs(p1.y - p0.y))
                )
                ctx.setFillColor(cgCol.copy(alpha: 0.34) ?? cgCol)
                ctx.fill(rect)

            case .textCallout:
                let metrics = CaptureDisplayGeometry.calloutMetrics(
                    text: item.text,
                    scaleFactor: scaleFactor,
                    fallbackLabel: fallbackNote
                )
                let rect = CGRect(
                    x: p0.x - 4 * scaleFactor,
                    y: p0.y - metrics.height / 2,
                    width: metrics.width,
                    height: metrics.height
                )
                ctx.setFillColor(cgCol)
                let path = CGPath(roundedRect: rect, cornerWidth: metrics.cornerRadius, cornerHeight: metrics.cornerRadius, transform: nil)
                ctx.addPath(path)
                ctx.fillPath()
                drawCenteredText(
                    metrics.label,
                    in: rect,
                    font: NSFont.systemFont(ofSize: metrics.fontSize, weight: .semibold),
                    color: textColor
                )

            case .mosaic, .blur, .pixelRuler:
                break
            }
        }

        NSGraphicsContext.restoreGraphicsState()

        guard let annotated = ctx.makeImage() else { return base }
        guard gradientPreset != .none else { return annotated }
        let g = gradientPreset.cgColors
        return VisionCaptureBroker.shared.renderPresentationComposite(
            cgImage: annotated,
            padding: CGFloat(paddingAmount) * scaleFactor,
            cornerRadius: CGFloat(cornerRadiusAmount) * scaleFactor,
            startColor: g.0,
            endColor: g.1
        ) ?? annotated
    }

    private func drawCenteredText(_ string: String, in rect: CGRect, font: NSFont, color: NSColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
        let nsString = string as NSString
        let textSize = nsString.size(withAttributes: attrs)
        let drawRect = CGRect(
            x: rect.minX + 4,
            y: rect.midY - textSize.height / 2,
            width: max(1, rect.width - 8),
            height: textSize.height
        )
        nsString.draw(in: drawRect, withAttributes: attrs)
    }

    private func cgColor(from hex: Int) -> CGColor {
        CGColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: 1.0
        )
    }

    private func fitSize(aspect: CGFloat, in container: CGSize) -> CGSize {
        let safeAspect = max(0.1, aspect)
        if container.width / max(1, container.height) > safeAspect {
            let h = container.height
            return CGSize(width: h * safeAspect, height: h)
        } else {
            let w = container.width
            return CGSize(width: w, height: w / safeAspect)
        }
    }
}

// MARK: - Key Monitor Context (host window scope + live image)

private final class CaptureAnnotatorKeyContext {
    weak var view: NSView?
    var image: CGImage?
}

private struct CaptureAnnotatorHostReader: NSViewRepresentable {
    let context: CaptureAnnotatorKeyContext
    let image: CGImage?

    func makeNSView(context _: Context) -> NSView {
        let view = NSView()
        context.view = view
        context.image = image
        return view
    }

    func updateNSView(_ nsView: NSView, context _: Context) {
        context.view = nsView
        context.image = image
    }
}
