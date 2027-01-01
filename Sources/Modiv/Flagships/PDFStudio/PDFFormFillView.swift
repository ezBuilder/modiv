import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - PDF Form Fill + Signature Stamp (Borderless, On-Device)

struct PDFFormFillView: View {
    let documentURL: URL
    let pageCount: Int
    let password: String?
    let lang: ResolvedLanguage
    let isBusy: Bool
    let onSave: ([String: PDFFormValue], [PDFStampPlacement]) -> Void

    @State private var currentPageIndex = 0
    @State private var fields: [PDFFormField] = []
    @State private var values: [String: PDFFormValue] = [:]
    @State private var stamps: [PDFStampPlacement] = []
    @State private var selectedStampID: UUID?
    @State private var dragOrigin: CGRect?
    @State private var signature: Data?
    @State private var stampWidth: CGFloat = 0.3
    @State private var previewImage: NSImage?

    private struct PreviewKey: Equatable {
        let page: Int
        let values: [String: PDFFormValue]
    }

    private var pageFields: [PDFFormField] {
        fields.filter { $0.pageIndex == currentPageIndex }
    }

    var body: some View {
        FlagshipSectionCard(
            title: L10n.t("pdfstudio.form.title", lang: lang),
            icon: "signature",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.t("pdfstudio.form.note", lang: lang))
                    .font(M.Fonts.small)
                    .foregroundStyle(M.sub)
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

                    Action("square.and.arrow.down.on.square", L10n.t("pdfstudio.form.save", lang: lang), kind: .primary) {
                        onSave(values, stamps)
                    }
                    .disabled(isBusy || (values.isEmpty && stamps.isEmpty))
                }

                previewCanvas
                    .frame(height: 420)
                    .frame(maxWidth: .infinity)
                    .background(M.over, in: M.shape(10))

                stampControls
                fieldList
                PDFSignaturePanel(lang: lang, isBusy: isBusy, signature: $signature)
            }
        }
        .task(id: documentURL) {
            let url = documentURL
            let pw = password
            let loaded = await Task.detached(priority: .utility) {
                (try? PDFStudioBroker.shared.formFields(url: url, password: pw).get()) ?? []
            }.value
            if !Task.isCancelled {
                fields = loaded
            }
        }
        .task(id: PreviewKey(page: currentPageIndex, values: values)) {
            let url = documentURL
            let page = currentPageIndex
            let pending = values
            let pw = password
            // Coalesce keystrokes before re-rendering the page.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let rendered = await Task.detached(priority: .utility) {
                PDFStudioBroker.shared.formPreview(url: url, pageIndex: page, values: pending, password: pw)
            }.value
            if !Task.isCancelled {
                previewImage = rendered
            }
        }
    }

    // MARK: - Page Preview + Stamp Placement

    private var previewCanvas: some View {
        GeometryReader { geo in
            ZStack {
                if let image = previewImage, image.size.width > 0, image.size.height > 0 {
                    let scale = min(geo.size.width / image.size.width, geo.size.height / image.size.height)
                    let fitted = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                    ZStack(alignment: .topLeading) {
                        Image(nsImage: image)
                            .resizable()
                            .frame(width: fitted.width, height: fitted.height)
                            .contentShape(Rectangle())
                            .onTapGesture { location in
                                placeStamp(
                                    at: CGPoint(x: location.x / fitted.width, y: location.y / fitted.height),
                                    pageSize: fitted
                                )
                            }

                        ForEach(stamps.filter { $0.pageIndex == currentPageIndex }) { stamp in
                            stampView(stamp, fitted: fitted)
                        }
                    }
                    .frame(width: fitted.width, height: fitted.height)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .padding(10)
    }

    @ViewBuilder
    private func stampView(_ stamp: PDFStampPlacement, fitted: CGSize) -> some View {
        if let image = NSImage(data: stamp.imagePNG) {
            let rect = stamp.normalizedRect
            Image(nsImage: image)
                .resizable()
                .frame(width: rect.width * fitted.width, height: rect.height * fitted.height)
                .background(M.accent.opacity(selectedStampID == stamp.id ? 0.18 : 0))
                .contentShape(Rectangle())
                .onTapGesture { selectedStampID = stamp.id }
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .global)
                        .onChanged { value in
                            guard !isBusy, let index = stamps.firstIndex(where: { $0.id == stamp.id }) else { return }
                            selectedStampID = stamp.id
                            let origin = dragOrigin ?? stamps[index].normalizedRect
                            dragOrigin = origin
                            var moved = origin
                            moved.origin.x = max(0, min(1 - origin.width, origin.minX + value.translation.width / fitted.width))
                            moved.origin.y = max(0, min(1 - origin.height, origin.minY + value.translation.height / fitted.height))
                            stamps[index].normalizedRect = moved
                        }
                        .onEnded { _ in dragOrigin = nil }
                )
                .offset(x: rect.minX * fitted.width, y: rect.minY * fitted.height)
                .accessibilityLabel(L10n.t("pdfstudio.sign.title", lang: lang))
        }
    }

    private var stampControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.t("pdfstudio.sign.place_hint", lang: lang))
                .font(M.Fonts.small)
                .foregroundStyle(M.sub)
            HStack(spacing: 8) {
                Text(L10n.t("pdfstudio.sign.width", lang: lang))
                    .font(M.Fonts.small)
                    .foregroundStyle(M.sub)
                Slider(value: $stampWidth, in: 0.08...0.8)
                    .frame(maxWidth: 200)
                    .accessibilityLabel(L10n.t("pdfstudio.sign.width", lang: lang))
                    .onChange(of: stampWidth) { _, width in
                        resizeSelectedStamp(to: width)
                    }
                Action("trash", L10n.t("pdfstudio.sign.remove", lang: lang), kind: .soft) {
                    stamps.removeAll { $0.id == selectedStampID }
                    selectedStampID = nil
                }
                .disabled(isBusy || selectedStampID == nil)
            }
            Text(L10n.tf("pdfstudio.sign.count", lang: lang, stamps.count))
                .font(M.Fonts.small.monospacedDigit())
                .foregroundStyle(M.sub)
        }
    }

    private func placeStamp(at center: CGPoint, pageSize: CGSize) {
        guard !isBusy, let png = signature, let image = PDFSignatureRenderer.image(from: png), image.height > 0 else { return }
        let rect = PDFStampGeometry.rect(
            center: center,
            widthFraction: stampWidth,
            imageAspect: CGFloat(image.width) / CGFloat(image.height),
            pageSize: pageSize
        )
        guard rect.width > 0 else { return }
        let stamp = PDFStampPlacement(pageIndex: currentPageIndex, normalizedRect: rect, imagePNG: png)
        stamps.append(stamp)
        selectedStampID = stamp.id
    }

    private func resizeSelectedStamp(to width: CGFloat) {
        guard let index = stamps.firstIndex(where: { $0.id == selectedStampID }) else { return }
        let old = stamps[index].normalizedRect
        guard old.width > 0, old.height > 0 else { return }
        // Normalized aspect already includes the page aspect, so scale both axes together.
        let factor = min(width / old.width, 1 / old.height)
        var next = CGRect(x: 0, y: 0, width: old.width * factor, height: old.height * factor)
        next.origin.x = max(0, min(1 - next.width, old.midX - next.width / 2))
        next.origin.y = max(0, min(1 - next.height, old.midY - next.height / 2))
        stamps[index].normalizedRect = next
    }

    // MARK: - Field List

    @ViewBuilder
    private var fieldList: some View {
        if pageFields.isEmpty {
            Text(L10n.t("pdfstudio.form.no_fields", lang: lang))
                .font(M.Fonts.small)
                .foregroundStyle(M.sub)
        } else {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(pageFields) { field in
                        fieldRow(field)
                            .disabled(isBusy || field.isReadOnly)
                    }
                }
            }
            .frame(maxHeight: 220)
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: PDFFormField) -> some View {
        let name = field.name.isEmpty ? L10n.t("pdfstudio.form.unnamed", lang: lang) : field.name
        switch field.kind {
        case .text:
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                TextField(name, text: textBinding(field), axis: field.isMultiline ? .vertical : .horizontal)
                    .textFieldStyle(.plain)
                    .font(M.Fonts.body)
                    .foregroundStyle(M.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(M.over, in: M.shape(9))
            }
        case .checkbox:
            Toggle(name, isOn: toggleBinding(field))
                .toggleStyle(.checkbox)
                .font(M.Fonts.small)
                .foregroundStyle(M.ink)
        case .radio:
            let isOn = toggleBinding(field).wrappedValue
            let index = pageFields.filter { $0.kind == .radio && $0.name == field.name }.firstIndex { $0.id == field.id } ?? 0
            let label = field.exportValue.isEmpty || field.exportValue == "Yes"
                ? L10n.tf("pdfstudio.form.option", lang: lang, index + 1)
                : field.exportValue
            Button {
                selectRadio(field)
            } label: {
                HStack(spacing: 6) {
                    Glyph(isOn ? "largecircle.fill.circle" : "circle", 12)
                        .foregroundStyle(isOn ? M.accent : M.sub)
                    Text("\(name): \(label)")
                        .font(M.Fonts.small)
                        .foregroundStyle(M.ink)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        case .choice:
            Picker(name, selection: textBinding(field)) {
                if !field.optionValues.contains(textBinding(field).wrappedValue) {
                    Text(textBinding(field).wrappedValue).tag(textBinding(field).wrappedValue)
                }
                ForEach(Array(zip(field.optionValues, field.optionLabels).enumerated()), id: \.offset) { _, option in
                    Text(option.1).tag(option.0)
                }
            }
            .pickerStyle(.menu)
            .font(M.Fonts.small)
        }
    }

    private func textBinding(_ field: PDFFormField) -> Binding<String> {
        Binding(
            get: {
                if case .text(let pending) = values[field.id] { return pending }
                return field.text
            },
            set: { next in
                let bounded = field.maximumLength > 0 ? String(next.prefix(field.maximumLength)) : next
                values[field.id] = bounded == field.text ? nil : .text(bounded)
            }
        )
    }

    private func toggleBinding(_ field: PDFFormField) -> Binding<Bool> {
        Binding(
            get: {
                if case .toggle(let pending) = values[field.id] { return pending }
                return field.isOn
            },
            set: { next in
                values[field.id] = next == field.isOn ? nil : .toggle(next)
            }
        )
    }

    private func selectRadio(_ field: PDFFormField) {
        for other in fields where other.kind == .radio && other.name == field.name {
            values[other.id] = nil
        }
        if !field.isOn {
            values[field.id] = .toggle(true)
            // The other buttons must read as off while this selection is pending.
            for other in fields where other.kind == .radio && other.name == field.name && other.isOn {
                values[other.id] = .toggle(false)
            }
        }
    }
}
