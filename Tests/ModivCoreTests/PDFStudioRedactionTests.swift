import CoreGraphics
import CoreText
import Foundation
import PDFKit
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class PDFStudioRedactionTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModivPDFRedact-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    private func makePDF(
        at url: URL,
        pageTexts: [String],
        rotation: Int = 0,
        cropBox: CGRect? = nil,
        mediaBox: CGRect = CGRect(x: 0, y: 0, width: 612, height: 792),
        metadata: [PDFDocumentAttribute: Any]? = nil,
        addAnnotationText: String? = nil
    ) throws {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            XCTFail("Failed to create PDF context")
            return
        }

        for text in pageTexts {
            var mb = mediaBox
            var cb = cropBox ?? mediaBox
            let pageInfo: [CFString: Any] = [
                kCGPDFContextMediaBox: Data(bytes: &mb, count: MemoryLayout<CGRect>.size),
                kCGPDFContextCropBox: Data(bytes: &cb, count: MemoryLayout<CGRect>.size)
            ]
            ctx.beginPDFPage(pageInfo as CFDictionary)

            let font = CTFontCreateWithName("Helvetica" as CFString, 22, nil)
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1)
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: cb.minX + 40, y: cb.midY)
            CTLineDraw(line, ctx)

            ctx.endPDFPage()
        }
        ctx.closePDF()

        let doc = try XCTUnwrap(PDFDocument(data: data as Data))
        if let metadata {
            doc.documentAttributes = metadata
        }
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            if rotation != 0 {
                page.rotation = PDFRotationMath.normalizeQuarterTurn(rotation)
            }
            if let cropBox {
                page.setBounds(cropBox, for: .cropBox)
            }
            if let addAnnotationText {
                let ann = PDFAnnotation(bounds: CGRect(x: 40, y: 40, width: 160, height: 28), forType: .freeText, withProperties: nil)
                ann.contents = addAnnotationText
                page.addAnnotation(ann)
            }
        }
        XCTAssertTrue(doc.write(to: url))
    }

    func testCoordinateConversionHandlesRotationAndCropBox() {
        let crop = CGRect(x: 20, y: 40, width: 200, height: 400)

        let size0 = PDFRedactionGeometry.displayedPageSize(cropBox: crop, rotation: 0)
        XCTAssertEqual(size0, CGSize(width: 200, height: 400))

        let size90 = PDFRedactionGeometry.displayedPageSize(cropBox: crop, rotation: 90)
        XCTAssertEqual(size90, CGSize(width: 400, height: 200))

        // Top-left corner (0, 0) in displayed space
        let p0 = PDFRedactionGeometry.pdfPagePoint(fromNormalizedTopLeft: CGPoint(x: 0, y: 0), cropBox: crop, rotation: 0)
        XCTAssertEqual(p0.x, 20, accuracy: 0.001)
        XCTAssertEqual(p0.y, 440, accuracy: 0.001)

        let p90 = PDFRedactionGeometry.pdfPagePoint(fromNormalizedTopLeft: CGPoint(x: 0, y: 0), cropBox: crop, rotation: 90)
        XCTAssertEqual(p90.x, 20, accuracy: 0.001)
        XCTAssertEqual(p90.y, 40, accuracy: 0.001)

        let p180 = PDFRedactionGeometry.pdfPagePoint(fromNormalizedTopLeft: CGPoint(x: 0, y: 0), cropBox: crop, rotation: 180)
        XCTAssertEqual(p180.x, 220, accuracy: 0.001)
        XCTAssertEqual(p180.y, 40, accuracy: 0.001)

        let p270 = PDFRedactionGeometry.pdfPagePoint(fromNormalizedTopLeft: CGPoint(x: 0, y: 0), cropBox: crop, rotation: 270)
        XCTAssertEqual(p270.x, 220, accuracy: 0.001)
        XCTAssertEqual(p270.y, 440, accuracy: 0.001)

        // Pixel rect flips Y axis from top-left normalized to bottom-left CoreGraphics
        let pxRect = PDFRedactionGeometry.pixelRect(
            fromNormalizedTopLeft: CGRect(x: 0.25, y: 0.1, width: 0.5, height: 0.2),
            imageWidth: 1000,
            imageHeight: 2000
        )
        XCTAssertEqual(pxRect.minX, 250, accuracy: 0.001)
        XCTAssertEqual(pxRect.maxX, 750, accuracy: 0.001)
        XCTAssertEqual(pxRect.minY, 1400, accuracy: 0.001)
        XCTAssertEqual(pxRect.maxY, 1800, accuracy: 0.001)
    }

    func testNonOverwritingOutputURLAvoidsCollision() {
        let input = URL(fileURLWithPath: "/tmp/contract.pdf")
        let first = PDFRedactionGeometry.makeNonOverwritingOutputURL(for: input, fileExists: { _ in false })
        XCTAssertEqual(first.lastPathComponent, "contract_redacted.pdf")
        XCTAssertNotEqual(first.standardizedFileURL, input.standardizedFileURL)

        let second = PDFRedactionGeometry.makeNonOverwritingOutputURL(
            for: input,
            fileExists: { $0.lastPathComponent == "contract_redacted.pdf" }
        )
        XCTAssertEqual(second.lastPathComponent, "contract_redacted_2.pdf")
    }

    func testPermanentRedactionRemovesSecretTextFromDocumentString() throws {
        let inputURL = tempRoot.appendingPathComponent("secret_source.pdf")
        let outputURL = tempRoot.appendingPathComponent("secret_redacted.pdf")
        let secret = "REDACTME-ALPHA-4471"
        let keepText = "PUBLIC-PAGE-VISIBLE"

        try makePDF(
            at: inputURL,
            pageTexts: [secret, keepText],
            metadata: [
                .titleAttribute: "Confidential Title",
                .authorAttribute: "Private Author",
                .keywordsAttribute: ["secret", "internal"]
            ],
            addAnnotationText: "HIDDEN-NOTE-555"
        )

        let originalData = try Data(contentsOf: inputURL)
        let originalDoc = try XCTUnwrap(PDFDocument(url: inputURL))
        XCTAssertTrue((originalDoc.string ?? "").contains(secret))

        let broker = PDFStudioBroker()
        let region = PDFRedactionRegion(pageIndex: 0, normalizedRect: CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0))
        let outcome = broker.redactPDFDetailed(
            inputURL: inputURL,
            outputURL: outputURL,
            regions: [region],
            options: PDFRedactionOptions(rasterDPI: 216, stripMetadata: true, stripAnnotations: true)
        )
        XCTAssertEqual(outcome.status, .completed)
        XCTAssertEqual(outcome.pageCount, 2)

        // Original file must never be modified
        XCTAssertEqual(try Data(contentsOf: inputURL), originalData)

        // Output document must not contain redacted text or stripped metadata/annotations
        let redactedDoc = try XCTUnwrap(PDFDocument(url: outputURL))
        let extracted = redactedDoc.string ?? ""
        XCTAssertFalse(extracted.contains(secret), "Redacted text must not exist in PDFDocument.string")
        XCTAssertTrue(extracted.contains(keepText), "Unredacted page text should remain intact")
        XCTAssertNil(redactedDoc.documentAttributes?[PDFDocumentAttribute.titleAttribute])
        XCTAssertNil(redactedDoc.documentAttributes?[PDFDocumentAttribute.authorAttribute])
        XCTAssertTrue(redactedDoc.page(at: 0)?.annotations.isEmpty ?? true)
        XCTAssertTrue(redactedDoc.page(at: 1)?.annotations.isEmpty ?? true)
    }

    func testPermanentRedactionOnRotatedCropBoxPageAndSameFileGuard() throws {
        let inputURL = tempRoot.appendingPathComponent("rotated.pdf")
        let outputURL = tempRoot.appendingPathComponent("rotated_redacted.pdf")
        let secret = "REDACTME-BRAVO-9032"

        try makePDF(
            at: inputURL,
            pageTexts: [secret],
            rotation: 90,
            cropBox: CGRect(x: 36, y: 36, width: 540, height: 720)
        )

        let broker = PDFStudioBroker()
        let region = PDFRedactionRegion(pageIndex: 0, normalizedRect: CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0))

        // Same-file overwrite guard
        let blocked = broker.redactPDFDetailed(inputURL: inputURL, outputURL: inputURL, regions: [region])
        XCTAssertEqual(blocked.status, .failed)
        XCTAssertEqual(blocked.error, .outputMatchesInput)

        let ok = broker.redactPDFDetailed(inputURL: inputURL, outputURL: outputURL, regions: [region])
        XCTAssertEqual(ok.status, .completed)

        let reopened = try XCTUnwrap(PDFDocument(url: outputURL))
        XCTAssertFalse((reopened.string ?? "").contains(secret))
    }

    func testRedactionLocalizationKeysPresentInAllTenLanguages() {
        let requiredKeys = [
            "pdfstudio.redact.title",
            "pdfstudio.redact.warning",
            "pdfstudio.redact.prev_page",
            "pdfstudio.redact.next_page",
            "pdfstudio.redact.page_indicator",
            "pdfstudio.redact.undo",
            "pdfstudio.redact.clear_page",
            "pdfstudio.redact.save",
            "pdfstudio.redact.strip_metadata",
            "pdfstudio.redact.strip_annotations",
            "pdfstudio.redact.region_count",
            "pdfstudio.redact.done",
            "pdfstudio.redact.error_empty",
            "pdfstudio.redact.error_same_file"
        ]
        for lang in ResolvedLanguage.allCases {
            let table = L10nPDFStudioTables.table(for: lang)
            for key in requiredKeys {
                XCTAssertNotNil(table[key], "Missing \(key) in \(lang.rawValue)")
            }
        }
    }
}
