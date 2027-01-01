import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - Permanent PDF Redaction View (Drag-to-Mask, Borderless, On-Device)

struct PDFRedactionView: View {
    let documentURL: URL
    let pageCount: Int
    let password: String?
    let lang: ResolvedLanguage
    let isBusy: Bool
    let onSaveRedacted: ([PDFRedactionRegion], PDFRedactionOptions) -> Void

    @State private var currentPageIndex: Int = 0
    @State private var previewImage: NSImage?
    @State private var regions: [PDFRedactionRegion] = []
    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    @State private var stripMetadata: Bool = true
    @State private var stripAnnotations: Bool = true

    private var pageRegions: [PDFRedactionRegion] {
        regions.filter { $0.pageIndex == currentPageIndex }
    }

    private var activeDragRect: CGRect? {
        guard let start = dragStart, let current = dragCurrent else { return nil }
        return PDFRedactionGeometry.clampNormalizedRect(
            CGRect(
                x: min(start.x, current.x),
                y: min(start.y, current.y),
                width: abs(current.x - start.x),
                height: abs(current.y - start.y)
            )
        )
    }

    var body: some View {
        FlagshipSectionCard(
            title: L10n.t("pdfstudio.redact.title", lang: lang),
            icon: "eye.slash.fill",
            tint: M.danger
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.t("pdfstudio.redact.warning", lang: lang))
                    .font(M.Fonts.small)
                    .foregroundStyle(M.warn)
                    .fixedSize(horizontal: false, vertical: true)

                FlowChipLayout(spacing: 8, rowSpacing: 8) {
                    HStack(spacing: 6) {
                        Action("chevron.left", L10n.t("pdfstudio.redact.prev_page", lang: lang), kind: .soft) {
                            currentPageIndex = max(0, currentPageIndex - 1)
                        }
                        .disabled(isBusy || currentPageIndex <= 0)

                        Text(L10n.tf("pdfstudio.redact.page_indicator", lang: lang, currentPageIndex + 1, max(1, pageCount)))
                            .font(M.Fonts.small.monospacedDigit())
                            .foregroundStyle(M.ink)
                            .lineLimit(1)

                        Action("chevron.right", L10n.t("pdfstudio.redact.next_page", lang: lang), kind: .soft) {
                            currentPageIndex = min(max(0, pageCount - 1), currentPageIndex + 1)
                        }
                        .disabled(isBusy || currentPageIndex >= max(0, pageCount - 1))
                    }

                    Action("arrow.uturn.backward", L10n.t("pdfstudio.redact.undo", lang: lang), kind: .soft) {
                        if let idx = regions.lastIndex(where: { $0.pageIndex == currentPageIndex }) {
                            regions.remove(at: idx)
                        }
                    }
                    .disabled(isBusy || pageRegions.isEmpty)

                    Action("trash", L10n.t("pdfstudio.redact.clear_page", lang: lang), kind: .soft) {
                        regions.removeAll { $0.pageIndex == currentPageIndex }
                    }
                    .disabled(isBusy || pageRegions.isEmpty)

                    Action("lock.rectangle.on.rectangle.fill", L10n.t("pdfstudio.redact.save", lang: lang), kind: .primary) {
                        let opts = PDFRedactionOptions(
                            rasterDPI: 216,
                            stripMetadata: stripMetadata,
                            stripAnnotations: stripAnnotations
                        )
                        onSaveRedacted(regions, opts)
                    }
                    .disabled(isBusy || regions.isEmpty)
                }

                HStack(spacing: 14) {
                    Toggle(L10n.t("pdfstudio.redact.strip_metadata", lang: lang), isOn: $stripMetadata)
                        .font(M.Fonts.small)
                        .foregroundStyle(M.sub)
                        .toggleStyle(.checkbox)
                    Toggle(L10n.t("pdfstudio.redact.strip_annotations", lang: lang), isOn: $stripAnnotations)
                        .font(M.Fonts.small)
                        .foregroundStyle(M.sub)
                        .toggleStyle(.checkbox)
                }

                previewCanvas
                    .frame(height: 280)
                    .frame(maxWidth: .infinity)
                    .background(M.over, in: M.shape(10))

                Text(L10n.tf("pdfstudio.redact.region_count", lang: lang, regions.count))
                    .font(M.Fonts.small.monospacedDigit())
                    .foregroundStyle(M.sub)
            }
        }
        .onChange(of: documentURL) { _, _ in
            currentPageIndex = 0
            regions = []
        }
        .task(id: "\(documentURL.path)#redact#\(currentPageIndex)") {
            let url = documentURL
            let idx = currentPageIndex
            let pw = password
            let rendered = await Task.detached(priority: .utility) {
                PDFStudioBroker.shared.thumbnail(
                    for: url,
                    pageIndex: idx,
                    maxDimension: 900,
                    password: password
                )
            }.value
            if !Task.isCancelled {
                previewImage = rendered
            }
        }
    }

    private var previewCanvas: some View {
        GeometryReader { geo in
            ZStack {
                if let image = previewImage {
                    let fitted = fittedSize(for: image.size, in: geo.size)
                    ZStack(alignment: .topLeading) {
                        Image(nsImage: image)
                            .resizable()
                            .frame(width: fitted.width, height: fitted.height)

                        ForEach(pageRegions) { region in
                            Rectangle()
                                .fill(Color.black.opacity(0.92))
                                .frame(
                                    width: region.normalizedRect.width * fitted.width,
                                    height: region.normalizedRect.height * fitted.height
                                )
                                .offset(
                                    x: region.normalizedRect.minX * fitted.width,
                                    y: region.normalizedRect.minY * fitted.height
                                )
                        }

                        if let active = activeDragRect {
                            Rectangle()
                                .fill(M.danger.opacity(0.35))
                                .frame(
                                    width: active.width * fitted.width,
                                    height: active.height * fitted.height
                                )
                                .offset(
                                    x: active.minX * fitted.width,
                                    y: active.minY * fitted.height
                                )
                        }
                    }
                    .frame(width: fitted.width, height: fitted.height)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 4)
                            .onChanged { value in
                                guard !isBusy else { return }
                                let start = CGPoint(x: value.startLocation.x / fitted.width, y: value.startLocation.y / fitted.height)
                                let current = CGPoint(x: value.location.x / fitted.width, y: value.location.y / fitted.height)
                                dragStart = start
                                dragCurrent = current
                            }
                            .onEnded { value in
                                defer {
                                    dragStart = nil
                                    dragCurrent = nil
                                }
                                guard !isBusy else { return }
                                let rect = PDFRedactionGeometry.clampNormalizedRect(
                                    CGRect(
                                        x: min(value.startLocation.x, value.location.x) / fitted.width,
                                        y: min(value.startLocation.y, value.location.y) / fitted.height,
                                        width: abs(value.location.x - value.startLocation.x) / fitted.width,
                                        height: abs(value.location.y - value.startLocation.y) / fitted.height
                                    )
                                )
                                if rect.width >= 0.01 && rect.height >= 0.01 {
                                    regions.append(PDFRedactionRegion(pageIndex: currentPageIndex, normalizedRect: rect))
                                }
                            }
                    )
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .padding(10)
    }

    private func fittedSize(for imageSize: CGSize, in containerSize: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0, containerSize.width > 0, containerSize.height > 0 else {
            return .zero
        }
        let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }
}
