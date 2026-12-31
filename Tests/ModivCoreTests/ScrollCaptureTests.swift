import CoreGraphics
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class ScrollCaptureTests: XCTestCase {
    // MARK: - Synthetic Frame Builders

    private func makeUniqueBuffer(width: Int, height: Int, seedOffset: Int = 0) -> ScrollFrameBuffer {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                pixels[i] = UInt8((y * 7 + x * 3 + (y / 11) * 31 + seedOffset) & 0xFF)
                pixels[i + 1] = UInt8((y * 13 + x * 5 + (y / 7) * 53 + seedOffset * 3) & 0xFF)
                pixels[i + 2] = UInt8((y * 19 + x * 11 + (y / 5) * 97 + seedOffset * 5) & 0xFF)
                pixels[i + 3] = 255
            }
        }
        return ScrollFrameBuffer(width: width, height: height, pixels: pixels)!
    }

    private func makeSolidBuffer(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8) -> ScrollFrameBuffer {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for idx in stride(from: 0, to: pixels.count, by: 4) {
            pixels[idx] = r
            pixels[idx + 1] = g
            pixels[idx + 2] = b
            pixels[idx + 3] = 255
        }
        return ScrollFrameBuffer(width: width, height: height, pixels: pixels)!
    }

    private func makeRepeatingStripeBuffer(width: Int, height: Int, period: Int, phase: Int) -> ScrollFrameBuffer {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let v: UInt8 = ((y + phase) % period) < (period / 2) ? 240 : 20
            for x in 0..<width {
                let i = (y * width + x) * 4
                pixels[i] = v
                pixels[i + 1] = v
                pixels[i + 2] = v
                pixels[i + 3] = 255
            }
        }
        return ScrollFrameBuffer(width: width, height: height, pixels: pixels)!
    }

    private func combineVertically(_ buffers: [ScrollFrameBuffer]) -> ScrollFrameBuffer {
        guard let first = buffers.first else {
            fatalError("Expected at least one buffer")
        }
        var combined: [UInt8] = []
        var totalH = 0
        for b in buffers {
            precondition(b.width == first.width)
            combined.append(contentsOf: b.pixels)
            totalH += b.height
        }
        return ScrollFrameBuffer(width: first.width, height: totalH, pixels: combined)!
    }

    // MARK: - Stitcher Pixel-Exact Tests

    func testNormalMultiFrameScrollMatchesGroundTruthPixelForPixel() {
        let canvas = makeUniqueBuffer(width: 64, height: 420)
        let stitcher = ScrollCaptureStitcher()

        let f0 = canvas.cropped(y: 0, height: 160)!
        let f1 = canvas.cropped(y: 60, height: 160)!
        let f2 = canvas.cropped(y: 120, height: 160)!
        let f3 = canvas.cropped(y: 210, height: 160)!

        XCTAssertEqual(stitcher.append(frame: f0), .initialized(height: 160))
        XCTAssertEqual(
            stitcher.append(frame: f1),
            .appended(shift: 60, overlap: 100, totalHeight: 220, stickyTop: 0, stickyBottom: 0)
        )
        XCTAssertEqual(
            stitcher.append(frame: f2),
            .appended(shift: 60, overlap: 100, totalHeight: 280, stickyTop: 0, stickyBottom: 0)
        )
        XCTAssertEqual(
            stitcher.append(frame: f3),
            .appended(shift: 90, overlap: 70, totalHeight: 370, stickyTop: 0, stickyBottom: 0)
        )

        let result = stitcher.finalize()
        let expected = canvas.cropped(y: 0, height: 370)!
        XCTAssertEqual(result?.width, expected.width)
        XCTAssertEqual(result?.height, expected.height)
        XCTAssertEqual(result?.pixels, expected.pixels)
    }

    func testStickyHeaderAndFooterExcludedAndPreservedOnce() {
        let body = makeUniqueBuffer(width: 64, height: 360)
        let header = makeSolidBuffer(width: 64, height: 20, r: 20, g: 40, b: 220)
        let footer = makeSolidBuffer(width: 64, height: 20, r: 220, g: 40, b: 20)

        let f0 = combineVertically([header, body.cropped(y: 0, height: 120)!, footer])
        let f1 = combineVertically([header, body.cropped(y: 50, height: 120)!, footer])
        let f2 = combineVertically([header, body.cropped(y: 110, height: 120)!, footer])

        let stitcher = ScrollCaptureStitcher()
        XCTAssertEqual(stitcher.append(frame: f0), .initialized(height: 160))
        XCTAssertEqual(
            stitcher.append(frame: f1),
            .appended(shift: 50, overlap: 70, totalHeight: 210, stickyTop: 20, stickyBottom: 20)
        )
        XCTAssertEqual(
            stitcher.append(frame: f2),
            .appended(shift: 60, overlap: 60, totalHeight: 270, stickyTop: 20, stickyBottom: 20)
        )

        let result = stitcher.finalize()
        let expected = combineVertically([header, body.cropped(y: 0, height: 230)!, footer])
        XCTAssertEqual(result?.height, 270)
        XCTAssertEqual(result?.pixels, expected.pixels)
    }

    func testStationaryDuplicateFrameIsIgnored() {
        let canvas = makeUniqueBuffer(width: 64, height: 240)
        let stitcher = ScrollCaptureStitcher()
        let f0 = canvas.cropped(y: 0, height: 160)!

        XCTAssertEqual(stitcher.append(frame: f0), .initialized(height: 160))
        XCTAssertEqual(stitcher.append(frame: f0), .ignoredNoMotion)
        XCTAssertEqual(stitcher.statusSnapshot().ignoredNoMotionCount, 1)
        XCTAssertEqual(stitcher.finalize()?.height, 160)
    }

    func testRewindUpwardScrollIsIgnoredAndForwardResumesCleanly() {
        let canvas = makeUniqueBuffer(width: 64, height: 360)
        let stitcher = ScrollCaptureStitcher()

        XCTAssertEqual(stitcher.append(frame: canvas.cropped(y: 0, height: 160)!), .initialized(height: 160))
        XCTAssertEqual(
            stitcher.append(frame: canvas.cropped(y: 80, height: 160)!),
            .appended(shift: 80, overlap: 80, totalHeight: 240, stickyTop: 0, stickyBottom: 0)
        )
        XCTAssertEqual(
            stitcher.append(frame: canvas.cropped(y: 30, height: 160)!),
            .ignoredRewind(estimatedShift: 50)
        )
        XCTAssertEqual(
            stitcher.append(frame: canvas.cropped(y: 140, height: 160)!),
            .appended(shift: 60, overlap: 100, totalHeight: 300, stickyTop: 0, stickyBottom: 0)
        )

        let expected = canvas.cropped(y: 0, height: 300)!
        XCTAssertEqual(stitcher.finalize()?.pixels, expected.pixels)
    }

    func testRepeatingStripePatternIsRejectedAsAmbiguous() {
        let stitcher = ScrollCaptureStitcher()
        let f0 = makeRepeatingStripeBuffer(width: 64, height: 160, period: 20, phase: 0)
        let f1 = makeRepeatingStripeBuffer(width: 64, height: 160, period: 20, phase: 10)

        XCTAssertEqual(stitcher.append(frame: f0), .initialized(height: 160))
        XCTAssertEqual(stitcher.append(frame: f1), .failed(.ambiguousPattern))
        XCTAssertEqual(stitcher.finalize()?.height, 160)
    }

    func testUniformSolidOverlapIsRejectedAsAmbiguous() {
        let stitcher = ScrollCaptureStitcher()
        let f0 = makeSolidBuffer(width: 64, height: 160, r: 240, g: 240, b: 240)
        let topStrip = makeSolidBuffer(width: 64, height: 140, r: 240, g: 240, b: 240)
        let bottomStrip = makeUniqueBuffer(width: 64, height: 20, seedOffset: 77)
        let f1 = combineVertically([topStrip, bottomStrip])

        XCTAssertEqual(stitcher.append(frame: f0), .initialized(height: 160))
        XCTAssertEqual(stitcher.append(frame: f1), .failed(.ambiguousPattern))
        XCTAssertEqual(stitcher.finalize()?.height, 160)
    }

    func testZeroOverlapAbortsWithoutCorruptingOutput() {
        let stitcher = ScrollCaptureStitcher()
        let f0 = makeUniqueBuffer(width: 64, height: 160, seedOffset: 0)
        let f1 = makeUniqueBuffer(width: 64, height: 160, seedOffset: 137)

        XCTAssertEqual(stitcher.append(frame: f0), .initialized(height: 160))
        XCTAssertEqual(stitcher.append(frame: f1), .failed(.noOverlap))
        XCTAssertEqual(stitcher.finalize()?.pixels, f0.pixels)
    }

    func testHeightAndMemoryLimitsStopCleanly() {
        let canvas = makeUniqueBuffer(width: 64, height: 300)

        let heightLimited = ScrollCaptureStitcher(config: ScrollStitchConfig(maxHeightPixels: 200))
        XCTAssertEqual(heightLimited.append(frame: canvas.cropped(y: 0, height: 160)!), .initialized(height: 160))
        XCTAssertEqual(heightLimited.append(frame: canvas.cropped(y: 60, height: 160)!), .failed(.heightLimitReached))
        XCTAssertEqual(heightLimited.finalize()?.height, 160)

        let memoryLimited = ScrollCaptureStitcher(config: ScrollStitchConfig(maxMemoryBytes: 64 * 200 * 4))
        XCTAssertEqual(memoryLimited.append(frame: canvas.cropped(y: 0, height: 160)!), .initialized(height: 160))
        XCTAssertEqual(memoryLimited.append(frame: canvas.cropped(y: 60, height: 160)!), .failed(.memoryLimitReached))
        XCTAssertEqual(memoryLimited.finalize()?.height, 160)
    }

    func testWidthMismatchReturnsFailure() {
        let stitcher = ScrollCaptureStitcher()
        XCTAssertEqual(stitcher.append(frame: makeUniqueBuffer(width: 64, height: 120)), .initialized(height: 120))
        XCTAssertEqual(stitcher.append(frame: makeUniqueBuffer(width: 80, height: 120)), .failed(.widthMismatch))
    }

    // MARK: - Coordinate Conversion & Multi-Monitor Geometry

    func testAppKitAndTopLeftCoordinateRoundTrip() {
        let primaryHeight: CGFloat = 982
        let appKit = CGRect(x: 120, y: 582, width: 400, height: 300)
        let topLeft = CaptureDisplayGeometry.globalTopLeftRect(fromAppKitRect: appKit, primaryDisplayHeight: primaryHeight)

        XCTAssertEqual(topLeft.origin.x, 120, accuracy: 0.001)
        XCTAssertEqual(topLeft.origin.y, 100, accuracy: 0.001)
        XCTAssertEqual(topLeft.width, 400, accuracy: 0.001)
        XCTAssertEqual(topLeft.height, 300, accuracy: 0.001)

        let roundTripped = CaptureDisplayGeometry.appKitRect(fromGlobalTopLeftRect: topLeft, primaryDisplayHeight: primaryHeight)
        XCTAssertEqual(roundTripped.origin.x, appKit.origin.x, accuracy: 0.001)
        XCTAssertEqual(roundTripped.origin.y, appKit.origin.y, accuracy: 0.001)
        XCTAssertEqual(roundTripped.width, appKit.width, accuracy: 0.001)
        XCTAssertEqual(roundTripped.height, appKit.height, accuracy: 0.001)
    }

    func testDisplayLocalSourceRectClampsToSecondaryMonitor() {
        let secondaryBounds = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let selection = CGRect(x: -500, y: 200, width: 600, height: 400)
        let local = CaptureDisplayGeometry.displayLocalSourceRect(globalTopLeftRect: selection, displayBounds: secondaryBounds)

        XCTAssertNotNil(local)
        XCTAssertEqual(local!.origin.x, 1420, accuracy: 0.001)
        XCTAssertEqual(local!.origin.y, 200, accuracy: 0.001)
        XCTAssertEqual(local!.width, 500, accuracy: 0.001)
        XCTAssertEqual(local!.height, 400, accuracy: 0.001)

        let disjoint = CGRect(x: 100, y: 100, width: 200, height: 200)
        XCTAssertNil(CaptureDisplayGeometry.displayLocalSourceRect(globalTopLeftRect: disjoint, displayBounds: secondaryBounds))
    }

    func testScrollHUDFrameAvoidsOverlappingSelection() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let selection = CGRect(x: 300, y: 200, width: 500, height: 400)
        let hud = CaptureDisplayGeometry.scrollHUDFrame(
            selectionAppKitRect: selection,
            visibleFrames: [screen],
            hudSize: CGSize(width: 396, height: 66),
            margin: 12
        )

        XCTAssertTrue(screen.contains(hud))
        XCTAssertFalse(hud.intersects(selection))
    }

    // MARK: - Annotation Drag-to-Move Single Undo Step

    func testDragMoveCommitsExactlyOneUndoEntry() {
        var engine = CaptureAnnotationEngine()
        let arrow = CaptureAnnotationItem(
            tool: .arrow,
            start: CGPoint(x: 0.2, y: 0.2),
            end: CGPoint(x: 0.5, y: 0.2),
            colorHex: 0xE11D48,
            strokeWidth: 3.0
        )
        engine.add(arrow)
        XCTAssertEqual(engine.undoStack.count, 1)

        // Simulate a drag gesture with multiple incremental updates.
        XCTAssertTrue(engine.beginMoveElement(id: arrow.id))
        XCTAssertTrue(engine.updateMoveElement(id: arrow.id, dxNormalized: 0.05, dyNormalized: 0.02))
        XCTAssertTrue(engine.updateMoveElement(id: arrow.id, dxNormalized: 0.10, dyNormalized: 0.04))
        XCTAssertTrue(engine.updateMoveElement(id: arrow.id, dxNormalized: 0.15, dyNormalized: 0.06))
        XCTAssertTrue(engine.endMoveElement())

        // Exactly ONE undo step added for the entire drag.
        XCTAssertEqual(engine.undoStack.count, 2)
        XCTAssertEqual(engine.selectedElement!.start.x, 0.35, accuracy: 0.0001)
        XCTAssertEqual(engine.selectedElement!.start.y, 0.26, accuracy: 0.0001)

        // Single undo restores exact pre-drag position.
        XCTAssertTrue(engine.undo())
        XCTAssertEqual(engine.selectedElement!.start.x, 0.2, accuracy: 0.0001)
        XCTAssertEqual(engine.selectedElement!.start.y, 0.2, accuracy: 0.0001)

        // Redo restores exact post-drag position.
        XCTAssertTrue(engine.redo())
        XCTAssertEqual(engine.selectedElement!.start.x, 0.35, accuracy: 0.0001)
        XCTAssertEqual(engine.selectedElement!.start.y, 0.26, accuracy: 0.0001)
    }

    func testZeroDistanceDragDoesNotPushUndoEntry() {
        var engine = CaptureAnnotationEngine()
        let step = CaptureAnnotationItem(
            tool: .stepNumber,
            start: CGPoint(x: 0.4, y: 0.4),
            end: CGPoint(x: 0.4, y: 0.4),
            colorHex: 0x0066EE,
            strokeWidth: 3.0
        )
        engine.add(step)
        let beforeCount = engine.undoStack.count

        XCTAssertTrue(engine.beginMoveElement(id: step.id))
        XCTAssertFalse(engine.updateMoveElement(id: step.id, dxNormalized: 0, dyNormalized: 0))
        XCTAssertFalse(engine.endMoveElement())
        XCTAssertEqual(engine.undoStack.count, beforeCount)
    }
}
