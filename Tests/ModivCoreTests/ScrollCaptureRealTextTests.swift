import AppKit
import XCTest
@testable import ModivBrokers

/// Renders real text pages so the stitcher is judged on what people actually scroll, not on noise.
final class ScrollCaptureRealTextTests: XCTestCase {
    private func page(width: Int, height: Int, lineGap: CGFloat, dark: Bool, words: ClosedRange<Int>) throws -> ScrollFrameBuffer {
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(dark ? CGColor(gray: 0.12, alpha: 1) : CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let vocab = ["scroll", "capture", "window", "note", "a", "of", "memory", "report", "line", "system", "to", "be"]
        var seed: UInt64 = 7
        func next(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        var y = CGFloat(height) - 40
        while y > 10 {
            let count = words.lowerBound + next(words.count)
            let text = (0..<count).map { _ in vocab[next(vocab.count)] }.joined(separator: " ")
            (text as NSString).draw(at: CGPoint(x: 30, y: y), withAttributes: [
                .font: NSFont.systemFont(ofSize: 26),
                .foregroundColor: dark ? NSColor(white: 0.85, alpha: 1) : NSColor(white: 0.1, alpha: 1)
            ])
            y -= lineGap
        }
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(ScrollFrameBuffer(cgImage: try XCTUnwrap(ctx.makeImage())))
    }

    private func check(_ name: String, lineGap: CGFloat, dark: Bool, words: ClosedRange<Int>) throws {
        let full = try page(width: 1000, height: 3600, lineGap: lineGap, dark: dark, words: words)
        let view = 900
        let stitcher = ScrollCaptureStitcher()
        var top = 0
        for step in [0, 37, 120, 260, 90, 333, 410, 61, 200] {
            top += step
            let frame = try XCTUnwrap(ScrollFrameBuffer(width: full.width, height: view, pixels: full.rowSlice(from: top, count: view)))
            let status = stitcher.append(frame: frame)
            if case .failed(let f) = status { XCTFail("\(name): \(f) at \(top) step \(step)") }
        }
        let out = try XCTUnwrap(stitcher.finalize())
        XCTAssertEqual(out.height, top + view, name)
        XCTAssertTrue(out.pixels == full.rowSlice(from: 0, count: top + view), "\(name): pixels differ")
    }

    func testDenseTextPage() throws { try check("dense", lineGap: 38, dark: false, words: 8...12) }
    func testShortLinesPage() throws { try check("short", lineGap: 38, dark: false, words: 1...5) }
    func testSparseListPage() throws { try check("sparse", lineGap: 96, dark: false, words: 1...4) }
    func testDarkPage() throws { try check("dark", lineGap: 44, dark: true, words: 3...9) }

    /// A jump past the visible area must never be glued on, and scrolling back must resume the capture.
    func testJumpIsNeverGluedAndScrollingBackResumes() throws {
        for (gap, words, dark) in [(CGFloat(38), 1...5, false), (96, 1...4, false), (44, 3...9, true)] {
            let full = try page(width: 800, height: 3000, lineGap: gap, dark: dark, words: words)
            func frame(_ top: Int) throws -> ScrollFrameBuffer { try XCTUnwrap(full.cropped(y: top, height: 700)) }
            let stitcher = ScrollCaptureStitcher()
            stitcher.append(frame: try frame(0))
            stitcher.append(frame: try frame(150))
            for far in [900, 1130, 1500, 1777, 2200] {
                switch stitcher.append(frame: try frame(far)) {
                case .failed(.noOverlap), .failed(.ambiguousPattern): break
                case let other: XCTFail("gap \(gap) jump to \(far): \(other)")
                }
            }
            XCTAssertEqual(stitcher.finalize()?.height, 850)
            stitcher.append(frame: try frame(400))
            XCTAssertTrue(stitcher.finalize()?.pixels == full.rowSlice(from: 0, count: 1100), "gap \(gap)")
        }
    }

    func testTextUnderStickyBars() throws {
        let full = try page(width: 800, height: 2600, lineGap: 60, dark: false, words: 2...7)
        let bar = [UInt8](repeating: 90, count: 800 * 4 * 64)
        let stitcher = ScrollCaptureStitcher()
        for top in [0, 80, 300, 290, 640, 900] {
            let pixels = bar + full.rowSlice(from: top, count: 600) + bar
            stitcher.append(frame: try XCTUnwrap(ScrollFrameBuffer(width: 800, height: 728, pixels: pixels)))
        }
        XCTAssertTrue(stitcher.finalize()?.pixels == bar + full.rowSlice(from: 0, count: 1500) + bar)
    }
}
