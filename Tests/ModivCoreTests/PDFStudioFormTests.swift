import CoreGraphics
import Foundation
import PDFKit
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class PDFStudioFormTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModivPDFForm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    /// Hand-written AcroForm (text, checkbox, two-button radio group, combo box), as external tools produce it.
    private func makeFormPDF(at url: URL, rotation: Int = 0, cropOrigin: Int = 0, withWidgets: Bool = true) throws {
        let crop = "[\(cropOrigin) \(cropOrigin) 612 792]"
        let annots = withWidgets ? "/Annots [4 0 R 5 0 R 7 0 R 8 0 R 9 0 R]" : ""
        func stream(_ dict: String, _ body: String) -> String {
            "<< \(dict) /Length \(body.utf8.count) >>\nstream\n\(body)\nendstream"
        }
        let box = "/Type /XObject /Subtype /Form /BBox [0 0 20 20]"
        let widget = "/Type /Annot /Subtype /Widget /F 4 /P 3 0 R"
        let button = "/AP << /N << /%@ 10 0 R /Off 11 0 R >> >> /AS /Off"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R 5 0 R 6 0 R 9 0 R] /DA (/Helv 12 Tf 0 g) /DR << /Font << /Helv 12 0 R >> >> >> >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /CropBox \(crop) /Rotate \(rotation) /Resources << >> \(annots) >>",
            "<< \(widget) /FT /Tx /T (fullname) /V () /Rect [60 700 300 724] /DA (/Helv 12 Tf 0 g) >>",
            "<< \(widget) /FT /Btn /T (agree) /V /Off /Rect [60 660 80 680] \(button.replacingOccurrences(of: "%@", with: "Yes")) >>",
            "<< /FT /Btn /Ff 49152 /T (plan) /V /Off /Kids [7 0 R 8 0 R] >>",
            "<< \(widget) /Parent 6 0 R /Rect [60 620 80 640] \(button.replacingOccurrences(of: "%@", with: "basic")) >>",
            "<< \(widget) /Parent 6 0 R /Rect [100 620 120 640] \(button.replacingOccurrences(of: "%@", with: "pro")) >>",
            "<< \(widget) /FT /Ch /Ff 131072 /T (color) /V (Red) /Opt [(Red) (Blue)] /Rect [60 580 200 602] /DA (/Helv 12 Tf 0 g) >>",
            stream(box, "0 0 0 rg 4 4 12 12 re f"),
            stream(box, ""),
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
        ]
        var pdf = "%PDF-1.7\n"
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xref = pdf.utf8.count
        pdf += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        pdf += offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        pdf += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        try Data(pdf.utf8).write(to: url)
    }

    private func solidSignature() throws -> Data {
        let stroke = stride(from: CGFloat(0), through: 40, by: 2).map { y in
            [CGPoint(x: 0, y: y), CGPoint(x: 120, y: y)]
        }
        return try XCTUnwrap(PDFSignatureRenderer.png(strokes: stroke, lineWidth: 4))
    }

    /// Bounding box (top-left normalized, displayed orientation) of dark pixels in the lower half of the page.
    private func inkBounds(of url: URL) throws -> CGRect {
        let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
        let size = PDFRedactionGeometry.displayedPageSize(cropBox: page.bounds(for: .cropBox), rotation: page.rotation)
        let image = page.thumbnail(of: size, for: .cropBox)
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let width = cg.width, height = cg.height
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        var minX = width, minY = height, maxX = 0, maxY = 0
        for y in (height * 55 / 100)..<height {
            for x in 0..<width where pixels[(y * width + x) * 4] < 100 && pixels[(y * width + x) * 4 + 3] > 200 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX > minX, maxY > minY else { return .zero }
        return CGRect(
            x: CGFloat(minX) / CGFloat(width), y: CGFloat(minY) / CGFloat(height),
            width: CGFloat(maxX - minX) / CGFloat(width), height: CGFloat(maxY - minY) / CGFloat(height)
        )
    }

    func testFilledValuesSurviveReopenAndOriginalIsUntouched() throws {
        let input = tempRoot.appendingPathComponent("form.pdf")
        let output = tempRoot.appendingPathComponent("form_filled.pdf")
        try makeFormPDF(at: input)
        let original = try Data(contentsOf: input)
        let broker = PDFStudioBroker()

        let fields = try broker.formFields(url: input).get()
        XCTAssertEqual(fields.map(\.kind), [.text, .checkbox, .radio, .radio, .choice])
        XCTAssertEqual(fields.filter { $0.kind == .radio }.map(\.exportValue), ["basic", "pro"])
        XCTAssertEqual(fields.last?.optionValues, ["Red", "Blue"])

        let values: [String: PDFFormValue] = [
            fields[0].id: .text("홍길동 Alice"),
            fields[1].id: .toggle(true),
            fields[3].id: .toggle(true),
            fields[4].id: .text("Blue")
        ]
        let outcome = broker.fillFormDetailed(inputURL: input, outputURL: output, values: values, stamps: [])
        XCTAssertEqual(outcome.status, .completed, "\(String(describing: outcome.error))")
        XCTAssertEqual(try Data(contentsOf: input), original)

        let reopened = try broker.formFields(url: output).get()
        XCTAssertEqual(reopened.map(\.name), ["fullname", "agree", "plan", "plan", "color"])
        XCTAssertEqual(reopened[0].text, "홍길동 Alice")
        XCTAssertTrue(reopened[1].isOn)
        XCTAssertFalse(reopened[2].isOn)
        XCTAssertTrue(reopened[3].isOn)
        XCTAssertEqual(reopened[4].text, "Blue")
        XCTAssertEqual(reopened[1...3].map(\.exportValue), ["Yes", "basic", "pro"])

        // Switching the choice and clearing the box in an already saved file keeps every named state.
        let second = tempRoot.appendingPathComponent("form_filled_2.pdf")
        let edits: [String: PDFFormValue] = [reopened[1].id: .toggle(false), reopened[2].id: .toggle(true)]
        XCTAssertEqual(broker.fillFormDetailed(inputURL: output, outputURL: second, values: edits, stamps: []).status, .completed)
        let again = try broker.formFields(url: second).get()
        XCTAssertEqual(again[1...3].map(\.isOn), [false, true, false])
        XCTAssertEqual(again[1...3].map(\.exportValue), ["Yes", "basic", "pro"])
    }

    func testPasswordProtectedFormKeepsEncryptionAndButtonStates() throws {
        let plain = tempRoot.appendingPathComponent("plain.pdf")
        let input = tempRoot.appendingPathComponent("locked.pdf")
        let output = tempRoot.appendingPathComponent("locked_filled.pdf")
        try makeFormPDF(at: plain)
        XCTAssertTrue(try XCTUnwrap(PDFDocument(url: plain)).write(
            to: input, withOptions: [.userPasswordOption: "pw-1234", .ownerPasswordOption: "pw-1234"]
        ))
        let broker = PDFStudioBroker()
        let fields = try broker.formFields(url: input, password: "pw-1234").get()
        let values: [String: PDFFormValue] = [fields[1].id: .toggle(true), fields[3].id: .toggle(true)]

        let outcome = broker.fillFormDetailed(
            inputURL: input, outputURL: output, values: values, stamps: [], password: "pw-1234"
        )

        XCTAssertEqual(outcome.status, .completed, "\(String(describing: outcome.error))")
        XCTAssertTrue(try XCTUnwrap(PDFDocument(url: output)).isLocked)
        let reopened = try broker.formFields(url: output, password: "pw-1234").get()
        XCTAssertEqual(reopened[1...3].map(\.isOn), [true, false, true])
    }

    func testSignatureStampSurvivesReopenWherePlacedOnPlainAndRotatedCroppedPages() throws {
        let broker = PDFStudioBroker()
        let png = try solidSignature()
        let target = CGRect(x: 0.5, y: 0.7, width: 0.3, height: 0.1)

        for (rotation, cropOrigin) in [(0, 0), (90, 36), (180, 36), (270, 36)] {
            let input = tempRoot.appendingPathComponent("r\(rotation).pdf")
            let output = tempRoot.appendingPathComponent("r\(rotation)_filled.pdf")
            try makeFormPDF(at: input, rotation: rotation, cropOrigin: cropOrigin, withWidgets: false)
            XCTAssertEqual(try inkBounds(of: input), .zero)

            let stamp = PDFStampPlacement(pageIndex: 0, normalizedRect: target, imagePNG: png)
            let outcome = broker.fillFormDetailed(inputURL: input, outputURL: output, values: [:], stamps: [stamp])
            XCTAssertEqual(outcome.status, .completed, "\(String(describing: outcome.error))")

            let page = try XCTUnwrap(PDFDocument(url: output)?.page(at: 0))
            let stamps = page.annotations.filter { $0.type == "Stamp" }
            XCTAssertEqual(stamps.count, 1)
            XCTAssertTrue(stamps.allSatisfy { ($0.userName ?? "").isEmpty }, "macOS account name must not be embedded")

            let ink = try inkBounds(of: output)
            XCTAssertEqual(ink.minX, target.minX, accuracy: 0.03, "rotation \(rotation)")
            XCTAssertEqual(ink.minY, target.minY, accuracy: 0.03, "rotation \(rotation)")
            XCTAssertEqual(ink.width, target.width, accuracy: 0.04, "rotation \(rotation)")
            XCTAssertEqual(ink.height, target.height, accuracy: 0.03, "rotation \(rotation)")
        }
    }

    func testRejectsOverwritingTheOriginalAndEmptyRequests() throws {
        let input = tempRoot.appendingPathComponent("form.pdf")
        try makeFormPDF(at: input)
        let original = try Data(contentsOf: input)
        let broker = PDFStudioBroker()

        let same = broker.fillFormDetailed(inputURL: input, outputURL: input, values: ["0:0": .text("x")], stamps: [])
        XCTAssertEqual(same.error, .outputMatchesInput)
        let empty = broker.fillFormDetailed(
            inputURL: input, outputURL: tempRoot.appendingPathComponent("out.pdf"), values: [:], stamps: []
        )
        XCTAssertEqual(empty.error, .noFormChanges)
        XCTAssertEqual(try Data(contentsOf: input), original)
        XCTAssertEqual(
            PDFRedactionGeometry.makeNonOverwritingOutputURL(for: input, suffix: "filled", fileExists: { _ in false }).lastPathComponent,
            "form_filled.pdf"
        )
    }

    func testStampRectKeepsAspectAndStaysOnPage() {
        let rect = PDFStampGeometry.rect(
            center: CGPoint(x: 0.99, y: 0.99),
            widthFraction: 0.4,
            imageAspect: 2,
            pageSize: CGSize(width: 600, height: 800)
        )
        XCTAssertEqual(rect.width * 600 / (rect.height * 800), 2, accuracy: 0.001)
        XCTAssertEqual(rect.maxX, 1, accuracy: 0.001)
        XCTAssertEqual(rect.maxY, 1, accuracy: 0.001)
    }

    func testSavedSignatureIsOwnerOnlyAndDeletable() throws {
        let store = PDFSignatureStore(directory: tempRoot.appendingPathComponent("store"))
        let png = try solidSignature()
        XCTAssertTrue(store.save(png))
        XCTAssertEqual(store.load(), png)
        let mode = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        store.delete()
        XCTAssertNil(store.load())
    }

    func testFormLocalizationKeysPresentInAllTenLanguages() {
        let english = L10nPDFStudioTables.table(for: .en)
        let keys = english.keys.filter { $0.hasPrefix("pdfstudio.form.") || $0.hasPrefix("pdfstudio.sign.") }
        XCTAssertEqual(keys.count, 25)
        func placeholders(_ text: String) -> [String] {
            text.matches(of: #/%(d|@)/#).map { String($0.0) }
        }
        for lang in ResolvedLanguage.allCases {
            let table = L10nPDFStudioTables.table(for: lang)
            for key in keys {
                XCTAssertNotNil(table[key], "Missing \(key) in \(lang.rawValue)")
                XCTAssertEqual(placeholders(table[key] ?? ""), placeholders(english[key] ?? ""), "\(key) \(lang.rawValue)")
            }
        }
    }
}
