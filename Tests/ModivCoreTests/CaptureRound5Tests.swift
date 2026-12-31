import CoreGraphics
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class CaptureRound5Tests: XCTestCase {
    // MARK: - Display Scale & Multi-Monitor Pin Geometry

    func testPixelDimensionsRespectsBackingScaleAndClampsHugeDisplays() {
        let nonRetina = CaptureDisplayGeometry.pixelDimensions(logicalWidth: 1920, logicalHeight: 1080, backingScale: 1.0)
        XCTAssertEqual(nonRetina.width, 1920)
        XCTAssertEqual(nonRetina.height, 1080)

        let retina = CaptureDisplayGeometry.pixelDimensions(logicalWidth: 1512, logicalHeight: 982, backingScale: 2.0)
        XCTAssertEqual(retina.width, 3024)
        XCTAssertEqual(retina.height, 1964)

        let scaled15 = CaptureDisplayGeometry.pixelDimensions(logicalWidth: 1600, logicalHeight: 900, backingScale: 1.5)
        XCTAssertEqual(scaled15.width, 2400)
        XCTAssertEqual(scaled15.height, 1350)

        let huge = CaptureDisplayGeometry.pixelDimensions(logicalWidth: 6000, logicalHeight: 4000, backingScale: 2.0)
        XCTAssertLessThanOrEqual(huge.width, CaptureDisplayGeometry.maxCaptureEdgePixels)
        XCTAssertLessThanOrEqual(huge.height, CaptureDisplayGeometry.maxCaptureEdgePixels)
    }

    func testCliDisplayIndexMatchesActiveDisplaysOneBased() {
        let ids: [CGDirectDisplayID] = [101, 202, 303]
        XCTAssertEqual(CaptureDisplayGeometry.cliDisplayIndex(targetID: 101, activeDisplayIDs: ids), 1)
        XCTAssertEqual(CaptureDisplayGeometry.cliDisplayIndex(targetID: 202, activeDisplayIDs: ids), 2)
        XCTAssertNil(CaptureDisplayGeometry.cliDisplayIndex(targetID: 999, activeDisplayIDs: ids))
    }

    func testPinnedOverlayFrameStaysOnMonitorContainingCursor() {
        let leftScreen = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let mainScreen = CGRect(x: 0, y: 0, width: 1512, height: 945)

        let frame = CaptureDisplayGeometry.pinnedOverlayFrame(
            imageWidth: 1200,
            imageHeight: 800,
            visibleFrames: [mainScreen, leftScreen],
            preferredPoint: CGPoint(x: -500, y: 400)
        )
        XCTAssertTrue(leftScreen.contains(CGPoint(x: frame.midX, y: frame.midY)))
        XCTAssertLessThanOrEqual(frame.maxX, leftScreen.maxX)
        XCTAssertGreaterThanOrEqual(frame.minX, leftScreen.minX)
    }

    func testCalloutMetricsScaleAndUseFallbackWhenEmpty() {
        let empty = CaptureDisplayGeometry.calloutMetrics(text: "   ", scaleFactor: 2.0, fallbackLabel: "Note")
        XCTAssertEqual(empty.label, "Note")
        XCTAssertGreaterThanOrEqual(empty.width, 108)

        let short = CaptureDisplayGeometry.calloutMetrics(text: "Hi", scaleFactor: 1.0, fallbackLabel: "Note")
        let long = CaptureDisplayGeometry.calloutMetrics(text: "Important deployment step here", scaleFactor: 1.0, fallbackLabel: "Note")
        XCTAssertGreaterThan(long.width, short.width)
    }

    // MARK: - Annotation Engine: Undo/Redo, Selection, Step Numbering, Keyboard Actions

    func testAnnotationEngineUndoRedoAndStepNumbersNeverDrift() {
        var engine = CaptureAnnotationEngine()
        XCTAssertEqual(engine.nextStepNumber, 1)
        XCTAssertFalse(engine.canUndo)
        XCTAssertFalse(engine.canRedo)

        let s1 = CaptureAnnotationItem(tool: .stepNumber, start: CGPoint(x: 0.2, y: 0.2), end: CGPoint(x: 0.2, y: 0.2), colorHex: 0xE11D48, strokeWidth: 3)
        let s2 = CaptureAnnotationItem(tool: .stepNumber, start: CGPoint(x: 0.5, y: 0.5), end: CGPoint(x: 0.5, y: 0.5), colorHex: 0x0066EE, strokeWidth: 3)
        engine.add(s1)
        engine.add(s2)

        XCTAssertEqual(engine.elements.map(\.stepNumber), [1, 2])
        XCTAssertEqual(engine.nextStepNumber, 3)

        XCTAssertTrue(engine.undo())
        XCTAssertEqual(engine.elements.count, 1)
        XCTAssertEqual(engine.nextStepNumber, 2)
        XCTAssertTrue(engine.canRedo)

        XCTAssertTrue(engine.redo())
        XCTAssertEqual(engine.elements.count, 2)
        XCTAssertEqual(engine.nextStepNumber, 3)

        // Delete step 2 -> nextStepNumber returns to 2; delete step 1 -> returns to 1.
        engine.select(id: engine.elements.last?.id)
        XCTAssertTrue(engine.deleteSelected())
        XCTAssertEqual(engine.nextStepNumber, 2)

        engine.select(id: engine.elements.first?.id)
        XCTAssertTrue(engine.deleteSelected())
        XCTAssertEqual(engine.nextStepNumber, 1)

        // Undo restores deleted item.
        XCTAssertTrue(engine.undo())
        XCTAssertEqual(engine.elements.count, 1)
    }

    func testAnnotationEngineDuplicateReorderNudgeAndStrokeAdjust() {
        var engine = CaptureAnnotationEngine()
        let arrow = CaptureAnnotationItem(
            tool: .arrow,
            start: CGPoint(x: 0.1, y: 0.1),
            end: CGPoint(x: 0.4, y: 0.1),
            colorHex: 0xE11D48,
            strokeWidth: 4.0
        )
        engine.add(arrow)
        XCTAssertEqual(engine.selectedID, arrow.id)

        let dup = engine.duplicateSelected(offsetNormalized: 0.05)
        XCTAssertNotNil(dup)
        XCTAssertEqual(engine.elements.count, 2)
        XCTAssertEqual(engine.selectedID, dup?.id)
        XCTAssertEqual(engine.elements.last?.id, dup?.id)

        XCTAssertTrue(engine.sendSelectedToBack())
        XCTAssertEqual(engine.elements.first?.id, dup?.id)

        XCTAssertTrue(engine.bringSelectedToFront())
        XCTAssertEqual(engine.elements.last?.id, dup?.id)

        let before = engine.selectedElement!.start
        XCTAssertTrue(engine.nudgeSelected(dxPixels: 10, dyPixels: 0, imageWidth: 1000, imageHeight: 500))
        let after = engine.selectedElement!.start
        XCTAssertEqual(after.x - before.x, 0.01, accuracy: 0.0001)

        let widened = engine.adjustSelectedStroke(delta: 0.5)
        XCTAssertEqual(widened, 4.5)
    }

    func testAnnotationHitTestPrefersTopMostElement() {
        var engine = CaptureAnnotationEngine()
        let bottom = CaptureAnnotationItem(
            tool: .highlighter,
            start: CGPoint(x: 0.2, y: 0.2),
            end: CGPoint(x: 0.6, y: 0.4),
            colorHex: 0xD97706,
            strokeWidth: 3
        )
        let top = CaptureAnnotationItem(
            tool: .highlighter,
            start: CGPoint(x: 0.2, y: 0.2),
            end: CGPoint(x: 0.6, y: 0.4),
            colorHex: 0x0066EE,
            strokeWidth: 3
        )
        engine.add(bottom)
        engine.add(top)
        XCTAssertEqual(engine.hitTest(point: CGPoint(x: 0.4, y: 0.3)), top.id)
    }

    func testKeyCommandParserCoversCleanShotShortcuts() {
        XCTAssertEqual(CaptureKeyCommand.parse(characters: "z", keyCode: 6, command: true, shift: false), .undo)
        XCTAssertEqual(CaptureKeyCommand.parse(characters: "Z", keyCode: 6, command: true, shift: true), .redo)
        XCTAssertEqual(CaptureKeyCommand.parse(characters: "d", keyCode: 2, command: true, shift: false), .duplicateSelected)
        XCTAssertEqual(CaptureKeyCommand.parse(characters: "}", keyCode: 30, command: true, shift: true), .bringToFront)
        XCTAssertEqual(CaptureKeyCommand.parse(characters: "{", keyCode: 33, command: true, shift: true), .sendToBack)
        XCTAssertEqual(CaptureKeyCommand.parse(characters: "", keyCode: 51, command: false, shift: false), .deleteSelected)
        XCTAssertEqual(CaptureKeyCommand.parse(characters: "", keyCode: 53, command: false, shift: false), .deselect)
        XCTAssertEqual(CaptureKeyCommand.parse(characters: "", keyCode: 124, command: false, shift: true), .nudge(dx: 10, dy: 0))
        XCTAssertEqual(CaptureKeyCommand.parse(characters: "[", keyCode: 33, command: false, shift: false), .decreaseStroke)
        XCTAssertEqual(CaptureKeyCommand.parse(characters: "]", keyCode: 30, command: false, shift: false), .increaseStroke)
        XCTAssertEqual(CaptureKeyCommand.parse(characters: "5", keyCode: 23, command: false, shift: false), .selectTool(.mosaic))
    }

    // MARK: - Vault Retention & OCR Feedback

    func testVaultPolicyPartitionsEvictedRecords() {
        let records = (0..<27).map { i in
            CaptureRecord(mode: .area, width: 100, height: 100, relativePath: "captures/\(i).png", byteSize: 100)
        }
        let result = CaptureVaultPolicy.partition(records: records, maxCount: 24)
        XCTAssertEqual(result.kept.count, 24)
        XCTAssertEqual(result.evicted.count, 3)
        XCTAssertEqual(result.evicted.map(\.relativePath), ["captures/24.png", "captures/25.png", "captures/26.png"])
    }

    func testOCRFeedbackDoesNotClaimEmptyTextWasCopied() {
        let empty = OCRResult(text: "   ", lines: [], barcodes: [])
        XCTAssertEqual(CaptureOCRFeedback.classify(empty), .empty)
        XCTAssertFalse(CaptureOCRFeedback.shouldCopyText(for: empty))

        let qrOnly = OCRResult(text: "", lines: [], barcodes: ["https://example.com"])
        XCTAssertEqual(CaptureOCRFeedback.classify(qrOnly), .barcodesOnly)
        XCTAssertFalse(CaptureOCRFeedback.shouldCopyText(for: qrOnly))

        let withText = OCRResult(text: "Hello", lines: ["Hello"], barcodes: [])
        XCTAssertEqual(CaptureOCRFeedback.classify(withText), .copiedText)
        XCTAssertTrue(CaptureOCRFeedback.shouldCopyText(for: withText))
    }

    // MARK: - 10-Language Localization Parity

    func testCaptureLocalizationCoversAllTenLanguagesAndKeys() {
        let baseKeys = Set(L10nCaptureTables.en.keys)
        XCTAssertGreaterThanOrEqual(baseKeys.count, 90)
        for lang in ResolvedLanguage.allCases {
            let table = L10nCaptureTables.table(for: lang)
            let missing = baseKeys.subtracting(table.keys)
            XCTAssertTrue(missing.isEmpty, "Missing capture keys for \(lang.rawValue): \(missing.sorted())")
            for (k, v) in table {
                XCTAssertFalse(v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(lang.rawValue).\(k)")
            }
        }
    }
}
