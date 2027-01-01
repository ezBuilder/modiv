import AppKit
import CoreGraphics
import Foundation
import PDFKit

// MARK: - Signature Stamp Annotation

/// Stamp whose image is baked into the annotation appearance stream when PDFKit writes the file.
/// Properties are optional so PDFKit's inherited initializers (used when copying) stay available.
final class PDFSignatureStampAnnotation: PDFAnnotation {
    var signatureImage: CGImage?
    var pageRotation = 0

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard let image = signatureImage else {
            super.draw(with: box, in: context)
            return
        }
        // Counter the page's clockwise display rotation so the signature reads upright.
        let swapped = pageRotation == 90 || pageRotation == 270
        let size = CGSize(
            width: swapped ? bounds.height : bounds.width,
            height: swapped ? bounds.width : bounds.height
        )
        context.saveGState()
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.rotate(by: CGFloat(pageRotation) * .pi / 180)
        context.draw(image, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        context.restoreGState()
    }
}

// MARK: - Form Fill + Signature Stamp

extension PDFStudioBroker {
    public func formFields(url: URL, password: String? = nil) -> Result<[PDFFormField], PDFStudioError> {
        openDocument(url: url, password: password).map { formFields(in: $0) }
    }

    /// Renders a page with pending values applied, including widget appearances.
    public func formPreview(
        url: URL,
        pageIndex: Int,
        values: [String: PDFFormValue],
        maxDimension: CGFloat = 900,
        password: String? = nil
    ) -> NSImage? {
        guard case .success(let doc) = openDocument(url: url, password: password),
              let page = doc.page(at: pageIndex) else { return nil }
        apply(values, to: doc, fields: formFields(in: doc), writeButtons: true)
        let crop = page.bounds(for: .cropBox)
        let size = PDFRedactionGeometry.displayedPageSize(cropBox: crop, rotation: page.rotation)
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = maxDimension / max(size.width, size.height)
        return page.thumbnail(of: NSSize(width: size.width * scale, height: size.height * scale), for: .cropBox)
    }

    /// Writes form values and signature stamps to a new file; the input is never modified.
    public func fillFormDetailed(
        inputURL: URL,
        outputURL: URL,
        values: [String: PDFFormValue],
        stamps: [PDFStampPlacement],
        password: String? = nil,
        cancellation: PDFCancellationToken? = nil,
        progress: (@Sendable (PDFOperationProgress) -> Void)? = nil
    ) -> PDFDetailedOutcome {
        if let token = cancellation { registerCancellationToken(token) }
        defer { if let token = cancellation { unregisterCancellationToken(token) } }

        if inputURL.standardizedFileURL.resolvingSymlinksInPath() == outputURL.standardizedFileURL.resolvingSymlinksInPath() {
            return PDFDetailedOutcome(status: .failed, error: .outputMatchesInput)
        }
        guard !values.isEmpty || !stamps.isEmpty else {
            return PDFDetailedOutcome(status: .failed, error: .noFormChanges)
        }

        let doc: PDFDocument
        switch openDocument(url: inputURL, password: password) {
        case .failure(let err):
            return PDFDetailedOutcome(status: .failed, error: err)
        case .success(let opened):
            doc = opened
        }

        let origBytes = fileByteSize(inputURL)
        let totalPages = doc.pageCount
        let failed = { (error: PDFStudioError) in
            PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: totalPages, error: error)
        }

        let fields = formFields(in: doc)
        let edits = apply(values, to: doc, fields: fields, writeButtons: false)
        let expected = edits.expected

        var stampCounts: [Int: Int] = [:]
        for (index, stamp) in stamps.enumerated() {
            if cancellation?.isCancelled == true {
                return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
            }
            progress?(PDFOperationProgress(completedUnits: index, totalUnits: stamps.count))
            guard let page = doc.page(at: stamp.pageIndex),
                  let image = PDFSignatureRenderer.image(from: stamp.imagePNG),
                  stamp.normalizedRect.width > 0, stamp.normalizedRect.height > 0 else {
                return failed(.writeFailed(outputURL.lastPathComponent))
            }
            if stampCounts[stamp.pageIndex] == nil {
                stampCounts[stamp.pageIndex] = stampAnnotationCount(page)
            }
            stampCounts[stamp.pageIndex, default: 0] += 1

            let rotation = PDFRotationMath.normalizeQuarterTurn(page.rotation)
            let rect = PDFRedactionGeometry.pdfPageRect(
                fromNormalizedTopLeft: stamp.normalizedRect,
                cropBox: page.bounds(for: .cropBox),
                rotation: rotation
            )
            let annotation = PDFSignatureStampAnnotation(bounds: rect, forType: .stamp, withProperties: nil)
            annotation.signatureImage = image
            annotation.pageRotation = rotation
            // PDFKit fills the author with the macOS account name; do not leak it into shared documents.
            annotation.userName = nil
            annotation.shouldPrint = true
            page.addAnnotation(annotation)
        }

        if cancellation?.isCancelled == true {
            return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
        }

        let written = atomicWritePDF(
            doc,
            to: outputURL,
            expectedPageCount: totalPages,
            options: preservedEncryptionOptions(for: doc, password: password),
            unlockPassword: password,
            finalize: { PDFButtonStatePatch.apply(edits.buttons, to: $0) }
        ) { reopened in
            let actual = Dictionary(uniqueKeysWithValues: self.formFields(in: reopened).map { ($0.id, $0) })
            let valuesKept = expected.allSatisfy { id, value in
                switch value {
                case .text(let text): return actual[id]?.text == text
                case .toggle(let on): return actual[id]?.isOn == on
                }
            }
            let stampsKept = stampCounts.allSatisfy { pageIndex, count in
                reopened.page(at: pageIndex).map { self.stampAnnotationCount($0) } == count
            }
            return valuesKept && stampsKept
        }

        switch written {
        case .failure(let err):
            return failed(err)
        case .success(let outBytes):
            progress?(PDFOperationProgress(completedUnits: 1, totalUnits: 1))
            return PDFDetailedOutcome(
                status: .completed,
                outputURL: outputURL,
                originalBytes: origBytes,
                outputBytes: outBytes,
                pageCount: totalPages,
                expectedPageCount: totalPages
            )
        }
    }

    private func stampAnnotationCount(_ page: PDFPage) -> Int {
        page.annotations.filter { $0.type == "Stamp" }.count
    }

    private func formFields(in doc: PDFDocument) -> [PDFFormField] {
        var fields: [PDFFormField] = []
        for pageIndex in 0..<doc.pageCount {
            guard let page = doc.page(at: pageIndex) else { continue }
            for (annotationIndex, annotation) in page.annotations.enumerated() where annotation.type == "Widget" {
                let kind: PDFFormFieldKind
                switch annotation.widgetFieldType {
                case .text: kind = .text
                case .choice: kind = .choice
                case .button:
                    switch annotation.widgetControlType {
                    case .checkBoxControl: kind = .checkbox
                    case .radioButtonControl: kind = .radio
                    default: continue
                    }
                default: continue
                }
                let labels = annotation.choices ?? []
                let exports = annotation.values ?? []
                fields.append(PDFFormField(
                    pageIndex: pageIndex,
                    annotationIndex: annotationIndex,
                    name: annotation.fieldName ?? "",
                    kind: kind,
                    text: kind == .text || kind == .choice ? annotation.widgetStringValue ?? "" : "",
                    isOn: (kind == .checkbox || kind == .radio) && annotation.buttonWidgetState == .onState,
                    optionLabels: labels,
                    optionValues: exports.count == labels.count ? exports : labels,
                    exportValue: kind == .radio || kind == .checkbox ? annotation.buttonWidgetStateString : "",
                    isMultiline: kind == .text && annotation.isMultiline,
                    maximumLength: kind == .text ? annotation.maximumLength : 0,
                    isReadOnly: annotation.isReadOnly
                ))
            }
        }
        return fields
    }

    /// Applies edits and returns the state every touched widget must show after reopening.
    /// With `writeButtons` false, checkbox and radio states are only listed for `PDFButtonStatePatch`.
    @discardableResult
    private func apply(
        _ values: [String: PDFFormValue],
        to doc: PDFDocument,
        fields: [PDFFormField],
        writeButtons: Bool
    ) -> (expected: [String: PDFFormValue], buttons: [PDFButtonStatePatch.Change]) {
        var expected: [String: PDFFormValue] = [:]
        var buttons: [PDFButtonStatePatch.Change] = []
        func widget(_ field: PDFFormField) -> PDFAnnotation? {
            doc.page(at: field.pageIndex)?.annotations[field.annotationIndex]
        }
        func setButton(_ field: PDFFormField, on: Bool) {
            if writeButtons {
                widget(field)?.buttonWidgetState = on ? .onState : .offState
            }
            buttons.append(PDFButtonStatePatch.Change(
                pageIndex: field.pageIndex,
                annotationIndex: field.annotationIndex,
                onState: on ? (field.exportValue.isEmpty ? "Yes" : field.exportValue) : nil
            ))
            expected[field.id] = .toggle(on)
        }
        for field in fields where !field.isReadOnly {
            guard let value = values[field.id], let annotation = widget(field) else { continue }
            switch (field.kind, value) {
            case (.text, .text(let raw)):
                let text = field.maximumLength > 0 ? String(raw.prefix(field.maximumLength)) : raw
                annotation.widgetStringValue = text
                expected[field.id] = .text(text)
            case (.choice, .text(let text)):
                annotation.widgetStringValue = text
                expected[field.id] = .text(text)
            case (.checkbox, .toggle(let on)):
                setButton(field, on: on)
            case (.radio, .toggle(true)):
                // Selecting one button clears the rest of its group, which may span pages.
                for other in fields where other.kind == .radio && other.name == field.name && other.id != field.id {
                    setButton(other, on: false)
                }
                setButton(field, on: true)
            default:
                continue
            }
        }
        return (expected, buttons)
    }
}
