import AppKit
import CoreGraphics
import Foundation
import PDFKit
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class AutoFolderContentRound44Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        let canonicalTmp = AutoFolderPathGuard.canonicalPath(FileManager.default.temporaryDirectory.path)
        tempRoot = URL(fileURLWithPath: canonicalTmp, isDirectory: true)
            .appendingPathComponent("modiv-autofolder-r44-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    // MARK: - Helpers

    private func writeTextPDF(to url: URL, text: String, password=[REDACTED] = nil) throws {
        let pageRect = CGRect(x: 0, y: 0, width: 320, height: 180)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else {
            XCTFail("Failed to create CGDataConsumer")
            return
        }
        var mediaBox = pageRect
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            XCTFail("Failed to create PDF CGContext")
            return
        }
        ctx.beginPDFPage(nil)
        let nsGC = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsGC
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 18),
            .foregroundColor: NSColor.black
        ]
        (text as NSString).draw(at: NSPoint(x: 20, y: 80), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        ctx.endPDFPage()
        ctx.closePDF()

        if let password, !password.isEmpty {
            guard let built = PDFDocument(data: data as Data) else {
                XCTFail("Failed to reload generated PDF")
                return
            }
            let opts: [PDFDocumentWriteOption: Any] = [
                .userPasswordOption: password,
                .ownerPasswordOption: password
            ]
            XCTAssertTrue(built.write(to: url, withOptions: opts))
        } else {
            try (data as Data).write(to: url)
        }
    }

    private func writeImageOnlyPDF(to url: URL, width: Int = 200, height: Int = 100) throws {
        guard let imgCtx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("Failed to create image context")
            return
        }
        imgCtx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        imgCtx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let cgImg = imgCtx.makeImage() else {
            XCTFail("Failed to create CGImage")
            return
        }
        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData) else {
            XCTFail("Failed to create consumer")
            return
        }
        var mediaBox = CGRect(x: 0, y: 0, width: width, height: height)
        guard let pdfCtx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            XCTFail("Failed to create PDF context")
            return
        }
        pdfCtx.beginPDFPage(nil)
        pdfCtx.draw(cgImg, in: mediaBox)
        pdfCtx.endPDFPage()
        pdfCtx.closePDF()
        try (pdfData as Data).write(to: url)
    }

    private func writeBlankPNG(to url: URL, width: Int = 120, height: Int = 80) throws {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            XCTFail("Failed to encode PNG")
            return
        }
        try pngData.write(to: url)
    }

    // MARK: - 1. Plain Text & Negation Semantics

    func testPlainTextContentContainsAndNegation() throws {
        let watchDir = tempRoot.appendingPathComponent("TextWatch", isDirectory: true)
        let destDir = tempRoot.appendingPathComponent("TextDest", isDirectory: true)
        try FileManager.default.createDirectory(at: watchDir, withIntermediateDirectories: true)

        let hit = watchDir.appendingPathComponent("a.txt")
        let miss = watchDir.appendingPathComponent("b.md")
        try Data("Monthly Invoice #2026".utf8).write(to: hit)
        try Data("Meeting notes only".utf8).write(to: miss)

        let broker = AutoFolderBroker()
        let containsRule = AutoFolderRule(
            name: "Content Invoice",
            watchPath: watchDir.path,
            actionKind: .moveToFolder,
            destinationPath: destDir.path,
            conditionGroup: AutoFolderConditionGroup(
                matchMode: .all,
                conditions: [AutoFolderCondition(field: .contentContains, value: "invoice")]
            )
        )
        let plan = broker.plan(rule: containsRule)
        XCTAssertEqual(plan.matchedItems.map(\.sourcePath), [hit.path])
        XCTAssertEqual(plan.skippedItems.map(\.reason), [.conditionNotMatched])

        let negatedRule = AutoFolderRule(
            name: "Content Not Invoice",
            watchPath: watchDir.path,
            actionKind: .moveToFolder,
            destinationPath: destDir.path,
            conditionGroup: AutoFolderConditionGroup(
                matchMode: .all,
                conditions: [AutoFolderCondition(field: .contentContains, value: "invoice", negated: true)]
            )
        )
        let negPlan = broker.plan(rule: negatedRule)
        XCTAssertEqual(negPlan.matchedItems.map(\.sourcePath), [miss.path])
        XCTAssertEqual(negPlan.skippedItems.map(\.reason), [.conditionNotMatched])
    }

    // MARK: - 2. Unreadable & Encrypted Never Match (Even When Negated or NONE)

    func testUnreadableAndEncryptedNeverMatchEvenWhenNegatedOrNone() throws {
        let watchDir = tempRoot.appendingPathComponent("SafeWatch", isDirectory: true)
        let destDir = tempRoot.appendingPathComponent("SafeDest", isDirectory: true)
        try FileManager.default.createDirectory(at: watchDir, withIntermediateDirectories: true)

        let encryptedPDF = watchDir.appendingPathComponent("locked.pdf")
        try writeTextPDF(to: encryptedPDF, text: "Secret Invoice", password=[REDACTED])

        let corruptPDF = watchDir.appendingPathComponent("corrupt.pdf")
        try Data("NOT A REAL PDF".utf8).write(to: corruptPDF)

        let unsupportedBin = watchDir.appendingPathComponent("archive.bin")
        try Data([0x00, 0x01, 0x02, 0xFF]).write(to: unsupportedBin)

        let normalHit = watchDir.appendingPathComponent("normal.txt")
        try Data("Public memo".utf8).write(to: normalHit)

        let broker = AutoFolderBroker()

        // Positive condition
        let posRule = AutoFolderRule(
            name: "Contains Secret",
            watchPath: watchDir.path,
            actionKind: .moveToFolder,
            destinationPath: destDir.path,
            conditionGroup: AutoFolderConditionGroup(
                matchMode: .all,
                conditions: [AutoFolderCondition(field: .contentContains, value: "secret")]
            )
        )
        let posPlan = broker.plan(rule: posRule)
        XCTAssertTrue(posPlan.matchedItems.isEmpty)
        XCTAssertTrue(posPlan.skippedItems.contains { $0.sourcePath == encryptedPDF.path && $0.reason == .contentUnreadable })
        XCTAssertTrue(posPlan.skippedItems.contains { $0.sourcePath == corruptPDF.path && $0.reason == .contentUnreadable })
        XCTAssertTrue(posPlan.skippedItems.contains { $0.sourcePath == unsupportedBin.path && $0.reason == .contentUnreadable })

        // Negated condition: only readable normal.txt may match; locked/corrupt/bin MUST be skipped.
        let negRule = AutoFolderRule(
            name: "Not Secret",
            watchPath: watchDir.path,
            actionKind: .moveToFolder,
            destinationPath: destDir.path,
            conditionGroup: AutoFolderConditionGroup(
                matchMode: .all,
                conditions: [AutoFolderCondition(field: .contentContains, value: "secret", negated: true)]
            )
        )
        let negPlan = broker.plan(rule: negRule)
        XCTAssertEqual(negPlan.matchedItems.map(\.sourcePath), [normalHit.path])
        for blocked in [encryptedPDF.path, corruptPDF.path, unsupportedBin.path] {
            XCTAssertTrue(negPlan.skippedItems.contains { $0.sourcePath == blocked && $0.reason == .contentUnreadable })
        }

        // NONE matchMode: must also propagate indeterminate so unreadable files are NOT moved.
        let noneRule = AutoFolderRule(
            name: "None Match Secret",
            watchPath: watchDir.path,
            actionKind: .moveToFolder,
            destinationPath: destDir.path,
            conditionGroup: AutoFolderConditionGroup(
                matchMode: .none,
                conditions: [AutoFolderCondition(field: .contentContains, value: "secret")]
            )
        )
        let nonePlan = broker.plan(rule: noneRule)
        XCTAssertEqual(nonePlan.matchedItems.map(\.sourcePath), [normalHit.path])
        for blocked in [encryptedPDF.path, corruptPDF.path, unsupportedBin.path] {
            XCTAssertTrue(nonePlan.skippedItems.contains { $0.sourcePath == blocked && $0.reason == .contentUnreadable })
        }
    }

    // MARK: - 3. PDF Text Layer & OCR Fallback (Scanned PDF + Image)

    func testPDFTextLayerAndOCRFallbackForScannedPDFAndImage() throws {
        let textPDF = tempRoot.appendingPathComponent("text_layer.pdf")
        try writeTextPDF(to: textPDF, text: "Receipt Total 45000")

        let scannedPDF = tempRoot.appendingPathComponent("scanned.pdf")
        try writeImageOnlyPDF(to: scannedPDF)

        let pngFile = tempRoot.appendingPathComponent("scan.png")
        try writeBlankPNG(to: pngFile)

        var ocrCalls = 0
        let reader = AutoFolderContentReader { _ in
            ocrCalls += 1
            return "OCR Recognized Invoice"
        }

        // PDF text layer is used directly without calling OCR.
        let textResult = reader.readContent(at: textPDF)
        if case .text(let s) = textResult {
            XCTAssertTrue(s.localizedCaseInsensitiveContains("Receipt"))
        } else {
            XCTFail("Expected .text for PDF with text layer, got \(textResult)")
        }
        XCTAssertEqual(ocrCalls, 0)

        // Scanned PDF without text layer falls back to OCR.
        let scanPDFResult = reader.readContent(at: scannedPDF)
        XCTAssertEqual(scanPDFResult, .text("OCR Recognized Invoice"))
        XCTAssertEqual(ocrCalls, 1)

        // Image uses OCR.
        let pngResult = reader.readContent(at: pngFile)
        XCTAssertEqual(pngResult, .text("OCR Recognized Invoice"))
        XCTAssertEqual(ocrCalls, 2)

        // OCR failure returns .unreadable (never matches even when negated).
        let failingReader = AutoFolderContentReader { _ in nil }
        XCTAssertEqual(failingReader.readContent(at: pngFile), .unreadable)
        XCTAssertEqual(failingReader.readContent(at: scannedPDF), .unreadable)
    }

    // MARK: - 4. Size Limit & mtime Cache Invalidation

    func testSizeLimitAndMtimeCacheInvalidation() throws {
        let textFile = tempRoot.appendingPathComponent("note.txt")
        try Data("alpha keyword".utf8).write(to: textFile)
        let t1 = Date(timeIntervalSince1970: 1_767_000_000)
        try FileManager.default.setAttributes([.modificationDate: t1], ofItemAtPath: textFile.path)

        let smallLimitReader = AutoFolderContentReader(maxTextFileBytes: 5)
        XCTAssertEqual(smallLimitReader.readContent(at: textFile), .exceededLimit)

        let pngFile = tempRoot.appendingPathComponent("cached.png")
        try writeBlankPNG(to: pngFile)
        try FileManager.default.setAttributes([.modificationDate: t1], ofItemAtPath: pngFile.path)

        var ocrCount = 0
        let cachingReader = AutoFolderContentReader { _ in
            ocrCount += 1
            return "Run \(ocrCount)"
        }

        XCTAssertEqual(cachingReader.readContent(at: pngFile), .text("Run 1"))
        XCTAssertEqual(cachingReader.readContent(at: pngFile), .text("Run 1"))
        XCTAssertEqual(ocrCount, 1)
        XCTAssertEqual(cachingReader.cachedCount(), 1)

        // Changing mtime invalidates cache entry.
        let t2 = t1.addingTimeInterval(60)
        try FileManager.default.setAttributes([.modificationDate: t2], ofItemAtPath: pngFile.path)
        XCTAssertEqual(cachingReader.readContent(at: pngFile), .text("Run 2"))
        XCTAssertEqual(ocrCount, 2)

        cachingReader.clearCache()
        XCTAssertEqual(cachingReader.cachedCount(), 0)
    }

    // MARK: - 5. Rule JSON Round-Trip & Async Plan/Execute

    func testContentContainsJSONRoundTripAndAsyncExecution() async throws {
        let watchDir = tempRoot.appendingPathComponent("AsyncWatch", isDirectory: true)
        let destDir = tempRoot.appendingPathComponent("AsyncDest", isDirectory: true)
        try FileManager.default.createDirectory(at: watchDir, withIntermediateDirectories: true)

        let target = watchDir.appendingPathComponent("doc.txt")
        try Data("Project Alpha Contract".utf8).write(to: target)

        let rule = AutoFolderRule(
            name: "Alpha Contract",
            watchPath: watchDir.path,
            actionKind: .moveToFolder,
            destinationPath: destDir.path,
            conditionGroup: AutoFolderConditionGroup(
                matchMode: .all,
                conditions: [AutoFolderCondition(field: .contentContains, value: "contract")]
            )
        )

        let encoded = try JSONEncoder().encode([rule])
        let json = String(decoding: encoded, as: UTF8.self)
        let broker = AutoFolderBroker()
        broker.importRulesJSON(json)
        let decoded = try XCTUnwrap(broker.currentRules().first)
        XCTAssertEqual(decoded.effectiveConditionGroup.conditions.first?.field, .contentContains)

        let plan = await broker.planAsync(rule: decoded)
        XCTAssertEqual(plan.matchedItems.map(\.sourcePath), [target.path])

        let report = await broker.executeWithReportAsync(rule: decoded)
        XCTAssertEqual(report.executedEntries.count, 1)
        broker.teardown()
        XCTAssertEqual(broker.contentCacheCount, 0)
    }

    // MARK: - 6. 10-Language Localization Check

    func testContentContainsAndSkipReasonLocalizedInAllTenLanguages() {
        let keys = [
            "autofolder.cond.field.contentContains",
            "autofolder.skip.contentUnreadable"
        ]
        for lang in ResolvedLanguage.allCases {
            let table = L10nAutoFolderTables.table(for: lang)
            for key in keys {
                let value = table[key]
                XCTAssertNotNil(value, "Missing key \(key) for language \(lang)")
                XCTAssertFalse(value?.isEmpty ?? true, "Empty value for \(key) in \(lang)")
            }
        }
    }
}
