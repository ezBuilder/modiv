import AppKit
import CoreGraphics
import CoreText
import Foundation
import PDFKit
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class PDFStudioRound21Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModivPDFRound21-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    // MARK: - Test PDF Generators

    private func makeTextPDF(
        at url: URL,
        pageTexts: [String],
        rotation: Int = 0,
        cropBox: CGRect? = nil,
        mediaBox: CGRect = CGRect(x: 0, y: 0, width: 612, height: 792),
        embedLargeImage: Bool = false,
        addLinkURL: URL? = nil
    ) throws {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            XCTFail("Failed to create PDF CGContext")
            return
        }

        let bitmapImage: CGImage? = embedLargeImage ? makeNoisyImage(width: 900, height: 900) : nil

        for text in pageTexts {
            var mb = mediaBox
            var cb = cropBox ?? mediaBox
            let pageInfo: [CFString: Any] = [
                kCGPDFContextMediaBox: Data(bytes: &mb, count: MemoryLayout<CGRect>.size),
                kCGPDFContextCropBox: Data(bytes: &cb, count: MemoryLayout<CGRect>.size)
            ]
            ctx.beginPDFPage(pageInfo as CFDictionary)

            if let bitmapImage {
                ctx.draw(bitmapImage, in: CGRect(x: 60, y: 60, width: 320, height: 320))
            }

            let font = CTFontCreateWithName("Helvetica" as CFString, 20, nil)
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1.0)
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: cb.minX + 36, y: cb.maxY - 60)
            CTLineDraw(line, ctx)

            ctx.endPDFPage()
        }
        ctx.closePDF()

        guard let doc = PDFDocument(data: data as Data) else {
            XCTFail("Failed to reopen generated PDF")
            return
        }
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            if rotation != 0 {
                page.rotation = PDFRotationMath.normalizeQuarterTurn(rotation)
            }
            if let cropBox {
                page.setBounds(cropBox, for: .cropBox)
            }
            if let addLinkURL {
                let link = PDFAnnotation(bounds: CGRect(x: 50, y: 50, width: 120, height: 24), forType: .link, withProperties: nil)
                link.url = addLinkURL
                page.addAnnotation(link)
            }
        }
        XCTAssertTrue(doc.write(to: url))
    }

    private func makeImageOnlyPDF(at url: URL, pages: Int) throws {
        let doc = PDFDocument()
        let img = makeNoisyImage(width: 240, height: 180)
        let nsImg = NSImage(cgImage: img, size: NSSize(width: 240, height: 180))
        for i in 0..<pages {
            if let page = PDFPage(image: nsImg) {
                doc.insert(page, at: i)
            }
        }
        XCTAssertTrue(doc.write(to: url))
    }

    private func makeNoisyImage(width: Int, height: Int) -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var state: UInt32 = 0x1234_5678
        for idx in stride(from: 0, to: pixels.count, by: 4) {
            state = state &* 1_664_525 &+ 1_013_904_223
            pixels[idx] = UInt8((state >> 24) & 0xFF)
            pixels[idx + 1] = UInt8((state >> 16) & 0xFF)
            pixels[idx + 2] = UInt8((state >> 8) & 0xFF)
            pixels[idx + 3] = 255
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
    }

    // MARK: - 1. Strict Page Range Parser & Negative Rotation

    func testStrictPageRangeParserRejectsInvalidAndAcceptsValid() {
        XCTAssertEqual(PDFPageRangeParser.parse("1-3, 5", totalPages: 6), .success([0, 1, 2, 4]))
        XCTAssertEqual(PDFPageRangeParser.parse("2, 2, 1-2", totalPages: 5), .success([1, 0]))
        XCTAssertEqual(PDFPageRangeParser.parse("3-", totalPages: 5), .failure(.malformedToken("3-")))
        XCTAssertEqual(PDFPageRangeParser.parse("-2", totalPages: 5), .failure(.malformedToken("-2")))
        XCTAssertEqual(PDFPageRangeParser.parse("abc", totalPages: 5), .failure(.malformedToken("abc")))
        XCTAssertEqual(PDFPageRangeParser.parse("1,,2", totalPages: 5), .failure(.malformedToken("")))
        XCTAssertEqual(PDFPageRangeParser.parse("1-2-3", totalPages: 5), .failure(.malformedToken("1-2-3")))
        XCTAssertEqual(PDFPageRangeParser.parse("0", totalPages: 5), .failure(.outOfBounds(page: 0, totalPages: 5)))
        XCTAssertEqual(PDFPageRangeParser.parse("6", totalPages: 5), .failure(.outOfBounds(page: 6, totalPages: 5)))
        XCTAssertEqual(PDFPageRangeParser.parse("4-2", totalPages: 5), .failure(.reversedRange(start: 4, end: 2)))
        XCTAssertEqual(PDFPageRangeParser.parse("   ", totalPages: 5), .failure(.emptyExpression))
    }

    func testNegativeRotationNormalizationAndExtract() throws {
        XCTAssertEqual(PDFRotationMath.normalizeQuarterTurn(-90), 270)
        XCTAssertEqual(PDFRotationMath.normalizeQuarterTurn(-180), 180)
        XCTAssertEqual(PDFRotationMath.normalizeQuarterTurn(-270), 90)
        XCTAssertEqual(PDFRotationMath.normalizeQuarterTurn(-360), 0)
        XCTAssertEqual(PDFRotationMath.combine(base: 90, delta: -90), 0)
        XCTAssertEqual(PDFRotationMath.combine(base: 0, delta: -90), 270)

        let src = tempRoot.appendingPathComponent("rot_src.pdf")
        let out = tempRoot.appendingPathComponent("rot_out.pdf")
        try makeTextPDF(at: src, pageTexts: ["Page One", "Page Two"])

        let broker = PDFStudioBroker()
        let res = broker.extractPagesDetailed(from: src, rangeExpression: "1", rotateDegrees: -90, outputURL: out)
        XCTAssertEqual(res.status, .completed)
        let outDoc = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertEqual(outDoc.pageCount, 1)
        XCTAssertEqual(outDoc.page(at: 0)?.rotation, 270)

        // Invalid range must fail loudly, not silently ignore
        let badOut = tempRoot.appendingPathComponent("bad_out.pdf")
        let badRes = broker.extractPagesDetailed(from: src, rangeExpression: "3-", rotateDegrees: 0, outputURL: badOut)
        XCTAssertEqual(badRes.status, .failed)
        XCTAssertEqual(badRes.error, .invalidPageRange(.malformedToken("3-")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: badOut.path))
    }

    // MARK: - 2. File Safety, Honest Merge Failures, Atomic Overwrite, Password

    func testMergeHonestFailureReportingAndPartialCompletion() throws {
        let valid = tempRoot.appendingPathComponent("valid.pdf")
        let missing = tempRoot.appendingPathComponent("missing.pdf")
        let corrupt = tempRoot.appendingPathComponent("corrupt.pdf")
        try makeTextPDF(at: valid, pageTexts: ["Valid Page"])
        try Data("not a pdf at all".utf8).write(to: corrupt)

        let out = tempRoot.appendingPathComponent("merged_partial.pdf")
        let broker = PDFStudioBroker()
        let res = broker.mergePDFsDetailed(urls: [valid, missing, corrupt], outputURL: out)

        XCTAssertEqual(res.status, .partial)
        XCTAssertEqual(res.pageCount, 1)
        XCTAssertEqual(res.failures.count, 2)
        let failedNames = Set(res.failures.compactMap(\.fileName))
        XCTAssertEqual(failedNames, ["missing.pdf", "corrupt.pdf"])

        // Legacy mergePDFs must not silently report success when inputs fail
        let outLegacy = tempRoot.appendingPathComponent("merged_legacy.pdf")
        XCTAssertNil(broker.mergePDFs(urls: [valid, missing], outputURL: outLegacy))
    }

    func testAtomicSameFileOverwriteAndFailurePreservesOriginal() throws {
        let target = tempRoot.appendingPathComponent("in_place.pdf")
        try makeTextPDF(at: target, pageTexts: ["Original A", "Original B"])
        let originalBytes = try Data(contentsOf: target)

        let broker = PDFStudioBroker()

        // Failing in-place operation must leave original file 100% untouched
        let failed = broker.extractPagesDetailed(from: target, rangeExpression: "99", rotateDegrees: 0, outputURL: target)
        XCTAssertEqual(failed.status, .failed)
        XCTAssertEqual(try Data(contentsOf: target), originalBytes)

        // Succeeding in-place operation writes via temp file, verifies page count, then replaces atomically
        let succeeded = broker.addWatermarkDetailed(inputURL: target, outputURL: target, text: "SAFE WRITE")
        XCTAssertEqual(succeeded.status, .completed)
        let reopened = try XCTUnwrap(PDFDocument(url: target))
        XCTAssertEqual(reopened.pageCount, 2)
        XCTAssertTrue((reopened.string ?? "").contains("Original A"))

        // No stray temp files left behind
        let files = try FileManager.default.contentsOfDirectory(atPath: tempRoot.path)
        XCTAssertTrue(files.filter { $0.contains(".tmp.") }.isEmpty)
    }

    func testEncryptedPDFUnlockWrongPasswordAndSuccess() throws {
        let plain = tempRoot.appendingPathComponent("plain.pdf")
        let locked = tempRoot.appendingPathComponent("locked.pdf")
        try makeTextPDF(at: plain, pageTexts: ["Secret Clause 7"])

        let broker = PDFStudioBroker()
        let protectRes = broker.protectPDFDetailed(inputURL: plain, outputURL: locked, newPassword: "modiv-secret")
        XCTAssertEqual(protectRes.status, .completed)

        let lockedInfo = try XCTUnwrap(broker.inspect(url: locked))
        XCTAssertTrue(lockedInfo.isEncrypted)
        XCTAssertTrue(lockedInfo.isLocked)

        // Without password -> passwordRequired
        let noPw = broker.extractPagesDetailed(from: locked, rangeExpression: "1", outputURL: tempRoot.appendingPathComponent("e1.pdf"))
        XCTAssertEqual(noPw.status, .failed)
        XCTAssertEqual(noPw.error, .passwordRequired("locked.pdf"))

        // Wrong password -> wrongPassword
        let wrongPw = broker.extractPagesDetailed(from: locked, rangeExpression: "1", outputURL: tempRoot.appendingPathComponent("e2.pdf"), password: "wrong")
        XCTAssertEqual(wrongPw.status, .failed)
        XCTAssertEqual(wrongPw.error, .wrongPassword("locked.pdf"))

        // Correct password -> succeeds
        let unlockedInfo = try XCTUnwrap(broker.inspect(url: locked, password: "modiv-secret"))
        XCTAssertFalse(unlockedInfo.isLocked)
        let okOut = tempRoot.appendingPathComponent("e3.pdf")
        let okRes = broker.extractPagesDetailed(from: locked, rangeExpression: "1", outputURL: okOut, password: "modiv-secret")
        XCTAssertEqual(okRes.status, .completed)
        let okOutInfo = try XCTUnwrap(broker.inspect(url: okOut))
        XCTAssertTrue(okOutInfo.isLocked, "Extracted PDF from an encrypted source must remain password-protected")
        XCTAssertFalse(broker.extractAllText(inputURL: okOut).contains("Secret Clause 7"))
        XCTAssertTrue(broker.extractAllText(inputURL: okOut, password: "modiv-secret").contains("Secret Clause 7"))
    }

    // MARK: - 3. Honest Compression Size & Text/Vector/Rotation/CropBox Preservation

    func testCompressionHonestSizeKeepsOriginalWhenLarger() throws {
        let tiny = tempRoot.appendingPathComponent("tiny.pdf")
        try makeTextPDF(at: tiny, pageTexts: ["Tiny"])
        let origData = try Data(contentsOf: tiny)

        let broker = PDFStudioBroker()
        // Rasterizing a tiny text PDF produces a much larger JPEG-backed PDF -> must keep original and report honestly
        let res = broker.compressPDFDetailed(inputURL: tiny, outputURL: tiny, preset: .balanced200, mode: .rasterizeImages)
        XCTAssertEqual(res.status, .completed)
        XCTAssertTrue(res.keptOriginal)
        XCTAssertTrue(res.didGrow)
        XCTAssertGreaterThanOrEqual(res.attemptedOutputBytes, res.originalBytes)
        XCTAssertGreaterThanOrEqual(res.sizeDeltaPercent, 0)
        // Original bytes must remain untouched
        XCTAssertEqual(try Data(contentsOf: tiny), origData)
    }

    func testCompressionPreserveTextKeepsSelectableTextRotationAndCropBox() throws {
        let src = tempRoot.appendingPathComponent("heavy_text.pdf")
        let out = tempRoot.appendingPathComponent("heavy_compressed.pdf")
        let customCrop = CGRect(x: 40, y: 50, width: 420, height: 540)
        try makeTextPDF(
            at: src,
            pageTexts: ["Selectable Vector Text 2026"],
            rotation: 90,
            cropBox: customCrop,
            embedLargeImage: true
        )

        let broker = PDFStudioBroker()
        let res = broker.compressPDFDetailed(inputURL: src, outputURL: out, preset: .screen72, mode: .preserveText)
        XCTAssertEqual(res.status, .completed)

        let resultURL = try XCTUnwrap(res.outputURL)
        let outDoc = try XCTUnwrap(PDFDocument(url: resultURL))
        XCTAssertEqual(outDoc.pageCount, 1)
        XCTAssertTrue((outDoc.string ?? "").contains("Selectable Vector Text 2026"))
        let outPage = try XCTUnwrap(outDoc.page(at: 0))
        XCTAssertEqual(outPage.rotation, 90)
        let outCrop = outPage.bounds(for: .cropBox)
        XCTAssertEqual(outCrop.width, customCrop.width, accuracy: 2.0)
        XCTAssertEqual(outCrop.height, customCrop.height, accuracy: 2.0)
    }

    func testRasterizeCompressionRespectsRotationAndCropBox() throws {
        let src = tempRoot.appendingPathComponent("rot_crop.pdf")
        let out = tempRoot.appendingPathComponent("rot_crop_raster.pdf")
        let customCrop = CGRect(x: 30, y: 40, width: 300, height: 500)
        try makeTextPDF(
            at: src,
            pageTexts: ["Rotated Page"],
            rotation: 90,
            cropBox: customCrop,
            embedLargeImage: true
        )

        let broker = PDFStudioBroker()
        let res = broker.compressPDFDetailed(inputURL: src, outputURL: out, preset: .screen72, mode: .rasterizeImages)
        XCTAssertEqual(res.status, .completed)
        let resultURL = try XCTUnwrap(res.outputURL)
        let outDoc = try XCTUnwrap(PDFDocument(url: resultURL))
        let outPage = try XCTUnwrap(outDoc.page(at: 0))
        if !res.keptOriginal {
            // Rotated 90 deg: 300x500 cropBox becomes 500x300 landscape
            let box = outPage.bounds(for: .cropBox)
            XCTAssertEqual(box.width, 500, accuracy: 4.0)
            XCTAssertEqual(box.height, 300, accuracy: 4.0)
        }
    }

    func testWatermarkPreservesSelectableTextRotationCropBoxAndLinks() throws {
        let src = tempRoot.appendingPathComponent("wm_src.pdf")
        let out = tempRoot.appendingPathComponent("wm_out.pdf")
        let customCrop = CGRect(x: 36, y: 48, width: 440, height: 600)
        let linkURL = URL(string: "https://example.com/modiv")!
        try makeTextPDF(
            at: src,
            pageTexts: ["Contract Clause 42"],
            rotation: 90,
            cropBox: customCrop,
            addLinkURL: linkURL
        )

        let broker = PDFStudioBroker()
        let res = broker.addWatermarkDetailed(inputURL: src, outputURL: out, text: "CONFIDENTIAL")
        XCTAssertEqual(res.status, .completed)

        let outDoc = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertEqual(outDoc.pageCount, 1)
        let text = outDoc.string ?? ""
        XCTAssertTrue(text.contains("Contract Clause 42"), "Original selectable text must be preserved")
        XCTAssertTrue(text.contains("CONFIDENTIAL"), "Vector watermark text should be present")

        let outPage = try XCTUnwrap(outDoc.page(at: 0))
        XCTAssertEqual(outPage.rotation, 90)
        let outCrop = outPage.bounds(for: .cropBox)
        XCTAssertEqual(outCrop.width, customCrop.width, accuracy: 2.0)
        XCTAssertEqual(outCrop.height, customCrop.height, accuracy: 2.0)
        XCTAssertTrue(outPage.annotations.contains(where: { $0.url == linkURL }))
    }

    // MARK: - 4. Page Organizer Pure Logic, Apply Plan & Lazy Thumbnail Cache

    func testPageOrganizerPureLogicAndApplyPlan() throws {
        var state = PDFPageOrganizerState(pageCount: 3, rotations: [0, 90, 0])
        XCTAssertFalse(state.hasChanges)
        XCTAssertFalse(state.canUndo)

        let p0 = state.pages[0].id
        let p2 = state.pages[2].id

        // Move page 0 right by +1 (keyboard reorder) -> [1, 0, 2]
        XCTAssertTrue(state.movePage(id: p0, by: 1))
        XCTAssertEqual(state.pages.map(\.sourcePageIndex), [1, 0, 2])
        XCTAssertTrue(state.canUndo)

        // Rotate page 0 by -90 -> 270
        XCTAssertTrue(state.rotatePage(id: p0, by: -90))
        XCTAssertEqual(state.pages[1].effectiveRotation, 270)

        // Delete page 2 -> [1, 0]
        XCTAssertTrue(state.deletePage(id: p2))
        XCTAssertEqual(state.pages.map(\.sourcePageIndex), [1, 0])

        // Undo delete -> [1, 0, 2]
        XCTAssertTrue(state.undo())
        XCTAssertEqual(state.pages.map(\.sourcePageIndex), [1, 0, 2])
        XCTAssertTrue(state.canRedo)

        // Redo delete -> [1, 0]
        XCTAssertTrue(state.redo())
        XCTAssertEqual(state.pages.map(\.sourcePageIndex), [1, 0])

        // Guard: deleting down to 1 page works, deleting the last remaining page is refused
        XCTAssertTrue(state.deletePage(id: state.pages[0].id))
        XCTAssertEqual(state.pages.count, 1)
        XCTAssertFalse(state.deletePage(id: state.pages[0].id))

        // Undo once so we have [1, 0] and apply to an actual PDF
        XCTAssertTrue(state.undo())
        let src = tempRoot.appendingPathComponent("org_src.pdf")
        let out = tempRoot.appendingPathComponent("org_out.pdf")
        try makeTextPDF(at: src, pageTexts: ["AlphaPage", "BetaPage", "GammaPage"])

        let broker = PDFStudioBroker()
        let res = broker.applyPagePlanDetailed(inputURL: src, outputURL: out, plan: state.pages)
        XCTAssertEqual(res.status, .completed)
        let outDoc = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertEqual(outDoc.pageCount, 2)
        XCTAssertTrue((outDoc.page(at: 0)?.string ?? "").contains("BetaPage"))
        XCTAssertTrue((outDoc.page(at: 1)?.string ?? "").contains("AlphaPage"))
        XCTAssertEqual(outDoc.page(at: 1)?.rotation, 270)
    }

    func testLazyThumbnailCacheIsBoundedAndOnDemand() throws {
        let src = tempRoot.appendingPathComponent("thumbs.pdf")
        try makeTextPDF(at: src, pageTexts: ["P1", "P2", "P3", "P4", "P5", "P6"])

        let broker = PDFStudioBroker()
        XCTAssertEqual(broker.cachedThumbnailCount, 0)
        XCTAssertNotNil(broker.thumbnail(for: src, pageIndex: 0))
        XCTAssertNotNil(broker.thumbnail(for: src, pageIndex: 4))
        XCTAssertEqual(broker.cachedThumbnailCount, 2)

        // LRU eviction check
        let lru = PDFBoundedLRUCache<Int, String>(capacity: 2)
        lru.insert("a", for: 1)
        lru.insert("b", for: 2)
        _ = lru.value(for: 1) // touch 1 so 2 becomes least recently used
        lru.insert("c", for: 3)
        XCTAssertEqual(lru.count, 2)
        XCTAssertNotNil(lru.value(for: 1))
        XCTAssertNil(lru.value(for: 2))
        XCTAssertNotNil(lru.value(for: 3))
    }

    // MARK: - 5. Cancellation Cleanup, Progress & OCR Limit Disclosure

    func testCancellationStopsWorkAndLeavesZeroTempOrPartialFiles() throws {
        let src = tempRoot.appendingPathComponent("cancel_src.pdf")
        try makeTextPDF(at: src, pageTexts: ["P1", "P2", "P3", "P4", "P5"])
        let pngDir = tempRoot.appendingPathComponent("cancel_pngs", isDirectory: true)

        let broker = PDFStudioBroker()
        let token = PDFCancellationToken()

        let pngRes = broker.exportPagesToPNGDetailed(
            inputURL: src,
            outputDirectory: pngDir,
            dpi: 72,
            cancellation: token,
            progress: { progress in
                if progress.completedUnits >= 1 {
                    token.cancel()
                }
            }
        )
        XCTAssertEqual(pngRes.status, .cancelled)
        // Directory should either not exist or have 0 partial PNGs
        if FileManager.default.fileExists(atPath: pngDir.path) {
            let leftover = try FileManager.default.contentsOfDirectory(atPath: pngDir.path)
            XCTAssertTrue(leftover.isEmpty, "Cancelled PNG export left partial files: \(leftover)")
        }

        // Cancel watermark before completion -> output file must not exist
        let wmOut = tempRoot.appendingPathComponent("cancel_wm.pdf")
        let wmToken = PDFCancellationToken()
        wmToken.cancel()
        let wmRes = broker.addWatermarkDetailed(inputURL: src, outputURL: wmOut, text: "STOP", cancellation: wmToken)
        XCTAssertEqual(wmRes.status, .cancelled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: wmOut.path))
    }

    func testOCRPageLimitDisclosure() throws {
        let scanned = tempRoot.appendingPathComponent("scanned_5p.pdf")
        try makeImageOnlyPDF(at: scanned, pages: 5)

        let broker = PDFStudioBroker()
        let res = broker.extractTextWithVisionOCRDetailed(inputURL: scanned, maxPages: 2)
        XCTAssertEqual(res.status, .completed)
        XCTAssertTrue(res.usedOCR)
        XCTAssertEqual(res.totalPages, 5)
        XCTAssertEqual(res.processedPages, 2)
        XCTAssertTrue(res.truncatedByLimit)
    }

    // MARK: - 6. Headless Lifecycle, Legacy Codable & 10-Language L10n

    func testHeadlessLifecycleAndCommandBus() throws {
        let src = tempRoot.appendingPathComponent("headless.pdf")
        try makeTextPDF(at: src, pageTexts: ["Headless Page"])

        let broker = PDFStudioBroker()
        broker.activate()
        XCTAssertTrue(broker.isModuleActive)

        let status = broker.execute(command: "pdfstudio.status", arguments: [:])
        XCTAssertEqual(status["ok"] as? Bool, true)
        XCTAssertEqual(status["active"] as? Bool, true)

        let inspected = broker.execute(command: "pdfstudio.inspect", arguments: ["path": src.path])
        XCTAssertEqual(inspected["ok"] as? Bool, true)
        XCTAssertEqual(inspected["pageCount"] as? Int, 1)

        _ = broker.thumbnail(for: src, pageIndex: 0)
        XCTAssertEqual(broker.cachedThumbnailCount, 1)

        let token = PDFCancellationToken()
        broker.registerCancellationToken(token)
        broker.teardown()

        XCTAssertFalse(broker.isModuleActive)
        XCTAssertTrue(token.isCancelled)
        XCTAssertEqual(broker.cachedThumbnailCount, 0)
    }

    func testLegacyCodableJSONDecodeAnd10LanguageL10nCompleteness() throws {
        // Legacy JSON without "mode" field must decode cleanly with preserveText default
        let legacyJSON = #"{"preset":"ebook150"}"#
        let decoded = try JSONDecoder().decode(PDFCompressionSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.preset, .ebook150)
        XCTAssertEqual(decoded.mode, .preserveText)

        // All 10 languages must cover every key in koTable and start with "pdfstudio."
        let expectedKeys = Set(L10nPDFStudioTables.koTable.keys)
        XCTAssertFalse(expectedKeys.isEmpty)
        for key in expectedKeys {
            XCTAssertTrue(key.hasPrefix("pdfstudio."), "Key must be prefixed with pdfstudio.: \(key)")
        }
        for lang in ResolvedLanguage.allCases {
            let table = L10nPDFStudioTables.table(for: lang)
            for key in expectedKeys {
                let value = table[key]
                XCTAssertNotNil(value, "Missing key '\(key)' for language \(lang.rawValue)")
                XCTAssertFalse((value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for '\(key)' in \(lang.rawValue)")
            }
        }

        // Verify L10n.t wiring
        XCTAssertEqual(L10n.t("pdfstudio.menubar.summary", lang: .en), "PDF Pro")
        XCTAssertEqual(L10n.t("pdfstudio.menubar.summary", lang: .ko), "PDF 프로")

        // Verify zero isKo remnants in PDFStudio UI folder
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let uiDir = packageRoot.appendingPathComponent("Sources/Modiv/Flagships/PDFStudio")
        let files = try FileManager.default.contentsOfDirectory(at: uiDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let src = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(src.contains("isKo"), "Leftover isKo found in \(file.lastPathComponent)")
        }
    }

    // MARK: - 7. Encrypted PDF Output Preservation Across All Single-Source Paths

    func testEncryptedPDFSingleSourceOutputsPreservePasswordEncryption() throws {
        let plain = tempRoot.appendingPathComponent("enc_base_plain.pdf")
        let encrypted = tempRoot.appendingPathComponent("enc_source.pdf")
        let password = "keep-secret-r21"
        try makeTextPDF(
            at: plain,
            pageTexts: ["Locked Page 1", "Locked Page 2", "Locked Page 3"],
            embedLargeImage: true
        )

        let broker = PDFStudioBroker()
        let prot = broker.protectPDFDetailed(inputURL: plain, outputURL: encrypted, newPassword: password)
        XCTAssertEqual(prot.status, .completed)

        XCTAssertTrue(broker.containsEncryptedDocument(urls: [encrypted]))
        XCTAssertTrue(broker.containsEncryptedDocument(urls: [plain, encrypted]))
        XCTAssertFalse(broker.containsEncryptedDocument(urls: [plain]))

        func assertLockedWithPassword(_ url: URL, expectedPages: Int, context: String) throws {
            let reopened = try XCTUnwrap(PDFDocument(url: url), "\(context): failed to reopen")
            XCTAssertTrue(reopened.isLocked, "\(context): output PDF must remain password-locked")
            XCTAssertFalse(reopened.unlock(withPassword: "wrong-password"), "\(context): wrong password must fail")
            XCTAssertTrue(reopened.unlock(withPassword: password), "\(context): original password must unlock output")
            XCTAssertEqual(reopened.pageCount, expectedPages, "\(context): page count mismatch")
        }

        // 1. Watermark
        let wmOut = tempRoot.appendingPathComponent("enc_watermark.pdf")
        let wmRes = broker.addWatermarkDetailed(inputURL: encrypted, outputURL: wmOut, text: "SECRET", password: password)
        XCTAssertEqual(wmRes.status, .completed)
        try assertLockedWithPassword(wmOut, expectedPages: 3, context: "watermark")

        // 2. Extract pages
        let extOut = tempRoot.appendingPathComponent("enc_extract.pdf")
        let extRes = broker.extractPagesDetailed(from: encrypted, rangeExpression: "1,3", rotateDegrees: 90, outputURL: extOut, password: password)
        XCTAssertEqual(extRes.status, .completed)
        try assertLockedWithPassword(extOut, expectedPages: 2, context: "extract")

        // 3. Page organizer save order
        let orgOut = tempRoot.appendingPathComponent("enc_organized.pdf")
        var state = PDFPageOrganizerState(pageCount: 3)
        XCTAssertTrue(state.movePage(id: state.pages[0].id, by: 2))
        let orgRes = broker.applyPagePlanDetailed(inputURL: encrypted, outputURL: orgOut, plan: state.pages, password: password)
        XCTAssertEqual(orgRes.status, .completed)
        try assertLockedWithPassword(orgOut, expectedPages: 3, context: "organize")

        // 4. Compression (preserve text)
        let compTextOut = tempRoot.appendingPathComponent("enc_compress_text.pdf")
        let compTextRes = broker.compressPDFDetailed(inputURL: encrypted, outputURL: compTextOut, preset: .screen72, mode: .preserveText, password: password)
        XCTAssertEqual(compTextRes.status, .completed)
        let compTextURL = try XCTUnwrap(compTextRes.outputURL)
        try assertLockedWithPassword(compTextURL, expectedPages: 3, context: "compress_preserveText")

        // 5. Compression (rasterize images)
        let compRasterOut = tempRoot.appendingPathComponent("enc_compress_raster.pdf")
        let compRasterRes = broker.compressPDFDetailed(inputURL: encrypted, outputURL: compRasterOut, preset: .screen72, mode: .rasterizeImages, password: password)
        XCTAssertEqual(compRasterRes.status, .completed)
        let compRasterURL = try XCTUnwrap(compRasterRes.outputURL)
        try assertLockedWithPassword(compRasterURL, expectedPages: 3, context: "compress_rasterizeImages")
    }

    func testOwnerPasswordOnlyPDFRestrictionWarningAndActualPDFKitBehavior() throws {
        let plain = tempRoot.appendingPathComponent("owner_plain.pdf")
        let restricted = tempRoot.appendingPathComponent("owner_restricted.pdf")
        let userLocked = tempRoot.appendingPathComponent("owner_user_locked.pdf")
        let userPassword = "user-secret-r23"
        try makeTextPDF(
            at: plain,
            pageTexts: ["Restricted Page 1", "Restricted Page 2"],
            embedLargeImage: true
        )

        let srcDoc = try XCTUnwrap(PDFDocument(url: plain))
        let ownerOnlyOpts: [PDFDocumentWriteOption: Any] = [
            .ownerPasswordOption: "owner-only-r23",
            PDFDocumentWriteOption(rawValue: kCGPDFContextAllowsCopying as String): false,
            PDFDocumentWriteOption(rawValue: kCGPDFContextAllowsPrinting as String): false
        ]
        XCTAssertTrue(srcDoc.write(to: restricted, withOptions: ownerOnlyOpts))

        let broker = PDFStudioBroker()
        let protRes = broker.protectPDFDetailed(inputURL: plain, outputURL: userLocked, newPassword: userPassword)
        XCTAssertEqual(protRes.status, .completed)

        let origRestricted = try XCTUnwrap(PDFDocument(url: restricted))
        XCTAssertTrue(origRestricted.isEncrypted)
        XCTAssertFalse(origRestricted.isLocked)
        XCTAssertFalse(origRestricted.allowsCopying)
        XCTAssertTrue(broker.isRestrictionOnlyEncryptedDocument(url: restricted))
        XCTAssertFalse(broker.isRestrictionOnlyEncryptedDocument(url: plain))
        XCTAssertFalse(broker.isRestrictionOnlyEncryptedDocument(url: userLocked))

        // 1. Plain PDF must never trigger warning
        let allOps: [PDFUnencryptedOutputOperation] = [
            .merge, .exportPNG, .extractPages, .watermark, .organizePages, .compressPreserveText, .compressRasterize
        ]
        for op in allOps {
            XCTAssertFalse(broker.willStripEncryptionOrRestrictions(urls: [plain], operation: op, password: nil), "Plain PDF should not warn for \(op)")
        }

        // 2. Owner-password-only PDF without password: warns on paths that drop restrictions, NOT on preserveText compression
        XCTAssertTrue(broker.willStripEncryptionOrRestrictions(urls: [restricted], operation: .watermark, password: nil))
        XCTAssertTrue(broker.willStripEncryptionOrRestrictions(urls: [restricted], operation: .extractPages, password: nil))
        XCTAssertTrue(broker.willStripEncryptionOrRestrictions(urls: [restricted], operation: .organizePages, password: nil))
        XCTAssertTrue(broker.willStripEncryptionOrRestrictions(urls: [restricted], operation: .compressRasterize, password: nil))
        XCTAssertTrue(broker.willStripEncryptionOrRestrictions(urls: [restricted], operation: .merge, password: nil))
        XCTAssertTrue(broker.willStripEncryptionOrRestrictions(urls: [restricted], operation: .exportPNG, password: nil))
        XCTAssertFalse(broker.willStripEncryptionOrRestrictions(urls: [restricted], operation: .compressPreserveText, password: nil))

        // 3. User-locked PDF with known opening password: encryption is preserved on single-source paths, so no warning there; still warns on merge/PNG
        XCTAssertFalse(broker.willStripEncryptionOrRestrictions(urls: [userLocked], operation: .watermark, password: userPassword))
        XCTAssertFalse(broker.willStripEncryptionOrRestrictions(urls: [userLocked], operation: .extractPages, password: userPassword))
        XCTAssertFalse(broker.willStripEncryptionOrRestrictions(urls: [userLocked], operation: .organizePages, password: userPassword))
        XCTAssertFalse(broker.willStripEncryptionOrRestrictions(urls: [userLocked], operation: .compressRasterize, password: userPassword))
        XCTAssertFalse(broker.willStripEncryptionOrRestrictions(urls: [userLocked], operation: .compressPreserveText, password: userPassword))
        XCTAssertTrue(broker.willStripEncryptionOrRestrictions(urls: [userLocked], operation: .merge, password: userPassword))
        XCTAssertTrue(broker.willStripEncryptionOrRestrictions(urls: [userLocked], operation: .exportPNG, password: userPassword))

        // 4. User-locked PDF without password: single-source ops fail cleanly before writing, so no restriction-loss prompt
        XCTAssertFalse(broker.willStripEncryptionOrRestrictions(urls: [userLocked], operation: .watermark, password: nil))
        XCTAssertFalse(broker.willStripEncryptionOrRestrictions(urls: [userLocked], operation: .extractPages, password: nil))
        XCTAssertFalse(broker.willStripEncryptionOrRestrictions(urls: [userLocked], operation: .organizePages, password: nil))
        XCTAssertFalse(broker.willStripEncryptionOrRestrictions(urls: [userLocked], operation: .compressRasterize, password: nil))

        // 5. Verify empirical PDFKit behavior matches the warning matrix
        let wmOut = tempRoot.appendingPathComponent("owner_wm.pdf")
        let wmRes = broker.addWatermarkDetailed(inputURL: restricted, outputURL: wmOut, text: "WM", password: nil)
        XCTAssertEqual(wmRes.status, .completed)
        let wmDoc = try XCTUnwrap(PDFDocument(url: wmOut))
        XCTAssertFalse(wmDoc.isEncrypted)

        let extOut = tempRoot.appendingPathComponent("owner_ext.pdf")
        let extRes = broker.extractPagesDetailed(from: restricted, rangeExpression: "1", outputURL: extOut, password: nil)
        XCTAssertEqual(extRes.status, .completed)
        let extDoc = try XCTUnwrap(PDFDocument(url: extOut))
        XCTAssertFalse(extDoc.isEncrypted)

        let orgOut = tempRoot.appendingPathComponent("owner_org.pdf")
        var state = PDFPageOrganizerState(pageCount: 2)
        XCTAssertTrue(state.movePage(id: state.pages[0].id, by: 1))
        let orgRes = broker.applyPagePlanDetailed(inputURL: restricted, outputURL: orgOut, plan: state.pages, password: nil)
        XCTAssertEqual(orgRes.status, .completed)
        let orgDoc = try XCTUnwrap(PDFDocument(url: orgOut))
        XCTAssertFalse(orgDoc.isEncrypted)

        let compTextOut = tempRoot.appendingPathComponent("owner_comp_text.pdf")
        let compTextRes = broker.compressPDFDetailed(inputURL: restricted, outputURL: compTextOut, preset: .screen72, mode: .preserveText, password: nil)
        XCTAssertEqual(compTextRes.status, .completed)
        let compTextDoc = try XCTUnwrap(PDFDocument(url: try XCTUnwrap(compTextRes.outputURL)))
        XCTAssertTrue(compTextDoc.isEncrypted, "preserveText compression must preserve owner-password restrictions")
        XCTAssertFalse(compTextDoc.allowsCopying)

        let compRasterOut = tempRoot.appendingPathComponent("owner_comp_raster.pdf")
        let compRasterRes = broker.compressPDFDetailed(inputURL: restricted, outputURL: compRasterOut, preset: .screen72, mode: .rasterizeImages, password: nil)
        XCTAssertEqual(compRasterRes.status, .completed)
        let compRasterDoc = try XCTUnwrap(PDFDocument(url: try XCTUnwrap(compRasterRes.outputURL)))
        XCTAssertFalse(compRasterDoc.isEncrypted)
    }
}
