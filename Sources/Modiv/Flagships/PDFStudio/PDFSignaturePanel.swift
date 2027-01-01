import AppKit
import ModivBrokers
import ModivCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Signature Creation (Draw / Type / Image), On-Device Only

struct PDFSignaturePanel: View {
    let lang: ResolvedLanguage
    let isBusy: Bool
    @Binding var signature: Data?
    var store = PDFSignatureStore()

    private enum Mode: Hashable, CaseIterable {
        case draw
        case type
        case image
    }

    @State private var mode: Mode = .draw
    @State private var strokes: [[CGPoint]] = []
    @State private var isDrawing = false
    @State private var typedName = ""
    @State private var statusKey: String?
    @State private var statusTone: StatusPill.Tone = .ok
    @State private var hasSaved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(L10n.t("pdfstudio.sign.title", lang: lang))
                    .font(M.Fonts.label)
                    .foregroundStyle(M.ink)
                ModivSegmentedControl(items: Mode.allCases, selection: $mode, label: modeLabel)
            }

            switch mode {
            case .draw:
                drawingPad
                FlowChipLayout(spacing: 8, rowSpacing: 8) {
                    Action("eraser", L10n.t("pdfstudio.sign.clear", lang: lang), kind: .soft) {
                        strokes = []
                    }
                    .disabled(strokes.isEmpty)
                    Action("signature", L10n.t("pdfstudio.sign.use", lang: lang), kind: .soft) {
                        use(PDFSignatureRenderer.png(strokes: strokes))
                    }
                    .disabled(isBusy || strokes.isEmpty)
                }
            case .type:
                HStack(spacing: 8) {
                    Field(hint: L10n.t("pdfstudio.sign.type_placeholder", lang: lang), value: $typedName, icon: "character.cursor.ibeam")
                    Action("signature", L10n.t("pdfstudio.sign.use", lang: lang), kind: .soft) {
                        use(PDFSignatureRenderer.png(typedName: typedName))
                    }
                    .disabled(isBusy || typedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            case .image:
                Action("photo", L10n.t("pdfstudio.sign.choose_image", lang: lang), kind: .soft) {
                    chooseImage()
                }
                .disabled(isBusy)
            }

            if let signature, let image = NSImage(data: signature) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 44)
                    .padding(6)
                    .background(Color.white, in: M.shape(9))
                    .accessibilityLabel(L10n.t("pdfstudio.sign.title", lang: lang))
            }

            FlowChipLayout(spacing: 8, rowSpacing: 8) {
                if let signature {
                    Action("square.and.arrow.down", L10n.t("pdfstudio.sign.save", lang: lang), kind: .soft) {
                        if store.save(signature) {
                            hasSaved = true
                            report("pdfstudio.sign.saved", tone: .ok)
                        } else {
                            report("pdfstudio.sign.invalid_image", tone: .danger)
                        }
                    }
                }
                if hasSaved {
                    Action("trash", L10n.t("pdfstudio.sign.delete_saved", lang: lang), kind: .soft) {
                        store.delete()
                        hasSaved = false
                        statusKey = nil
                    }
                }
            }

            if let statusKey {
                StatusPill(label: L10n.t(statusKey, lang: lang), tone: statusTone)
            }
        }
        .onAppear {
            let saved = store.load()
            hasSaved = saved != nil
            if signature == nil { signature = saved }
        }
    }

    private var drawingPad: some View {
        Canvas { context, _ in
            for stroke in strokes {
                var path = Path()
                path.addLines(stroke)
                context.stroke(path, with: .color(.black), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(height: 110)
        .frame(maxWidth: 420)
        .background(Color.white, in: M.shape(10))
        .clipShape(M.shape(10))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard !isBusy else { return }
                    if isDrawing, !strokes.isEmpty {
                        strokes[strokes.count - 1].append(value.location)
                    } else {
                        isDrawing = true
                        strokes.append([value.location])
                    }
                }
                .onEnded { _ in isDrawing = false }
        )
        .accessibilityLabel(L10n.t("pdfstudio.sign.draw_area", lang: lang))
    }

    private func modeLabel(_ mode: Mode) -> String {
        switch mode {
        case .draw: return L10n.t("pdfstudio.sign.mode_draw", lang: lang)
        case .type: return L10n.t("pdfstudio.sign.mode_type", lang: lang)
        case .image: return L10n.t("pdfstudio.sign.mode_image", lang: lang)
        }
    }

    private func use(_ png: Data?) {
        if let png {
            signature = png
            statusKey = nil
        } else {
            report("pdfstudio.sign.invalid_image", tone: .danger)
        }
    }

    private func report(_ key: String, tone: StatusPill.Tone) {
        statusKey = key
        statusTone = tone
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            use(PDFSignatureRenderer.png(importing: url))
        }
    }
}
