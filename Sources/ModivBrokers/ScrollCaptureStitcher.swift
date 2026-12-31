import CoreGraphics
import Foundation

// MARK: - Pure Swift Scroll Capture Frame Buffer & Stitcher

/// RGBA8 pixel buffer in top-left origin layout (row 0 is the top edge of the image).
public struct ScrollFrameBuffer: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public var pixels: [UInt8]

    public static let bytesPerPixel: Int = 4

    public init?(width: Int, height: Int, pixels: [UInt8]) {
        guard width > 0, height > 0 else { return nil }
        let bpr = width * Self.bytesPerPixel
        guard pixels.count == bpr * height else { return nil }
        self.width = width
        self.height = height
        self.bytesPerRow = bpr
        self.pixels = pixels
    }

    public init?(cgImage: CGImage) {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        let bpr = w * Self.bytesPerPixel
        var data = [UInt8](repeating: 0, count: h * bpr)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &data,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bpr,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        self.width = w
        self.height = h
        self.bytesPerRow = bpr
        self.pixels = data
    }

    public var byteCount: Int { pixels.count }

    public func makeCGImage() -> CGImage? {
        guard width > 0, height > 0, pixels.count == bytesPerRow * height else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var copy = pixels
        return copy.withUnsafeMutableBytes { rawBuffer -> CGImage? in
            guard let base = rawBuffer.baseAddress else { return nil }
            guard let ctx = CGContext(
                data: base,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return nil
            }
            return ctx.makeImage()
        }
    }

    public func rowSlice(from startRow: Int, count: Int) -> [UInt8] {
        guard count > 0, startRow >= 0, startRow + count <= height else { return [] }
        let startByte = startRow * bytesPerRow
        let endByte = (startRow + count) * bytesPerRow
        return Array(pixels[startByte..<endByte])
    }

    public func cropped(y: Int, height cropHeight: Int) -> ScrollFrameBuffer? {
        guard y >= 0, cropHeight > 0, y + cropHeight <= height else { return nil }
        let slice = rowSlice(from: y, count: cropHeight)
        return ScrollFrameBuffer(width: width, height: cropHeight, pixels: slice)
    }

    /// Reads an RGBA tuple at `(x, y)` with top-left origin.
    public func pixel(x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let idx = y * bytesPerRow + x * Self.bytesPerPixel
        return (pixels[idx], pixels[idx + 1], pixels[idx + 2], pixels[idx + 3])
    }
}

public struct ScrollStitchConfig: Sendable, Equatable {
    /// Maximum stitched output image height in pixels (default 16,384 px).
    public var maxHeightPixels: Int
    /// Maximum accumulated pixel buffer memory in bytes (default 128 MB).
    public var maxMemoryBytes: Int
    /// Maximum fraction of a single frame inspected from top/bottom for sticky headers/footers.
    public var maxStickyFraction: Double
    /// Mean luma difference (0...255) below which two rows count as the same sticky row.
    public var identicalRowThreshold: Double
    /// Highest accepted mismatch, relative to the vertical detail inside the overlap (0 = identical, about 1 = unrelated).
    public var matchThreshold: Double
    /// Minimum overlap height in pixels required to accept a stitch match.
    public var minOverlapPixels: Int
    /// Minimum vertical shift in pixels to count as real scroll movement.
    public var minShiftPixels: Int
    /// Minimum combined vertical/horizontal mean pixel variation inside the overlap band.
    /// Rejects solid or near-uniform overlaps that cannot prove unique alignment.
    public var minOverlapTextureVariance: Double
    /// Margin above the best match cost within which a second distinct shift signals ambiguity.
    public var ambiguityMargin: Double
    /// Maximum number of horizontal columns sampled during row/shift scoring.
    public var maxSampleColumns: Int
    /// Optional explicit sticky header height override (nil enables auto-detection).
    public var fixedHeaderOverride: Int?
    /// Optional explicit sticky footer height override (nil enables auto-detection).
    public var fixedFooterOverride: Int?

    public init(
        maxHeightPixels: Int = 16_384,
        maxMemoryBytes: Int = 128 * 1024 * 1024,
        maxStickyFraction: Double = 0.30,
        identicalRowThreshold: Double = 0.5,
        matchThreshold: Double = 0.2,
        minOverlapPixels: Int = 24,
        minShiftPixels: Int = 4,
        minOverlapTextureVariance: Double = 0.02,
        ambiguityMargin: Double = 0.01,
        maxSampleColumns: Int = 96,
        fixedHeaderOverride: Int? = nil,
        fixedFooterOverride: Int? = nil
    ) {
        self.maxHeightPixels = max(64, maxHeightPixels)
        self.maxMemoryBytes = max(4 * 1024, maxMemoryBytes)
        self.maxStickyFraction = min(0.45, max(0.0, maxStickyFraction))
        self.identicalRowThreshold = max(0.0, identicalRowThreshold)
        self.matchThreshold = max(0.01, matchThreshold)
        self.minOverlapPixels = max(8, minOverlapPixels)
        self.minShiftPixels = max(1, minShiftPixels)
        self.minOverlapTextureVariance = max(0.0, minOverlapTextureVariance)
        self.ambiguityMargin = max(0.001, ambiguityMargin)
        self.maxSampleColumns = max(8, maxSampleColumns)
        self.fixedHeaderOverride = fixedHeaderOverride
        self.fixedFooterOverride = fixedFooterOverride
    }
}

public enum ScrollStitchFailure: String, Sendable, Equatable, Error {
    case emptyFrame
    case widthMismatch
    case noOverlap
    case ambiguousPattern
    case heightLimitReached
    case memoryLimitReached
}

public enum ScrollAppendStatus: Sendable, Equatable {
    case initialized(height: Int)
    case appended(shift: Int, overlap: Int, totalHeight: Int, stickyTop: Int, stickyBottom: Int)
    case ignoredNoMotion
    case ignoredRewind(estimatedShift: Int)
    case failed(ScrollStitchFailure)
}

public struct ScrollCaptureStatusSnapshot: Sendable, Equatable {
    public let frameCount: Int
    public let acceptedCount: Int
    public let ignoredNoMotionCount: Int
    public let ignoredRewindCount: Int
    public let width: Int
    public let totalHeight: Int
    public let estimatedBytes: Int
    public let stickyTop: Int
    public let stickyBottom: Int
    public let lastFailure: ScrollStitchFailure?

    public init(
        frameCount: Int,
        acceptedCount: Int,
        ignoredNoMotionCount: Int,
        ignoredRewindCount: Int,
        width: Int,
        totalHeight: Int,
        estimatedBytes: Int,
        stickyTop: Int,
        stickyBottom: Int,
        lastFailure: ScrollStitchFailure?
    ) {
        self.frameCount = frameCount
        self.acceptedCount = acceptedCount
        self.ignoredNoMotionCount = ignoredNoMotionCount
        self.ignoredRewindCount = ignoredRewindCount
        self.width = width
        self.totalHeight = totalHeight
        self.estimatedBytes = estimatedBytes
        self.stickyTop = stickyTop
        self.stickyBottom = stickyBottom
        self.lastFailure = lastFailure
    }
}

/// Pure Swift vertical scrolling screenshot stitcher.
/// Supports sticky header/footer exclusion, stationary frame rejection, rewind detection,
/// uniform/repeating pattern ambiguity rejection, zero-overlap abort, and height/memory caps.
public final class ScrollCaptureStitcher: @unchecked Sendable {
    public let config: ScrollStitchConfig

    private var width: Int = 0
    private var stitchedPixels: [UInt8] = []
    private var stitchedBodyHeight: Int = 0
    private var lastFooterPixels: [UInt8] = []
    private var hasLockedStickyRegions: Bool = false
    public private(set) var stickyTop: Int = 0
    public private(set) var stickyBottom: Int = 0

    private let lock = NSRecursiveLock()
    private var lastSignature: RowSignature?
    private var frameHeight: Int = 0
    private var frameCount: Int = 0
    private var acceptedCount: Int = 0
    private var ignoredNoMotionCount: Int = 0
    private var ignoredRewindCount: Int = 0
    private var lastFailure: ScrollStitchFailure?

    public init(config: ScrollStitchConfig = ScrollStitchConfig()) {
        self.config = config
    }

    public var currentTotalHeight: Int {
        stitchedBodyHeight + stickyBottom
    }

    public var estimatedMemoryBytes: Int {
        let base = stitchedPixels.count + lastFooterPixels.count
        return base + (lastSignature?.values.count ?? 0)
    }

    public func statusSnapshot() -> ScrollCaptureStatusSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return ScrollCaptureStatusSnapshot(
            frameCount: frameCount,
            acceptedCount: acceptedCount,
            ignoredNoMotionCount: ignoredNoMotionCount,
            ignoredRewindCount: ignoredRewindCount,
            width: width,
            totalHeight: currentTotalHeight,
            estimatedBytes: estimatedMemoryBytes,
            stickyTop: stickyTop,
            stickyBottom: stickyBottom,
            lastFailure: lastFailure
        )
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        width = 0
        stitchedPixels.removeAll(keepingCapacity: false)
        stitchedBodyHeight = 0
        lastFooterPixels.removeAll(keepingCapacity: false)
        hasLockedStickyRegions = false
        stickyTop = 0
        stickyBottom = 0
        lastSignature = nil
        frameHeight = 0
        frameCount = 0
        acceptedCount = 0
        ignoredNoMotionCount = 0
        ignoredRewindCount = 0
        lastFailure = nil
    }

    @discardableResult
    public func append(cgImage: CGImage) -> ScrollAppendStatus {
        guard let buffer = ScrollFrameBuffer(cgImage: cgImage) else {
            lastFailure = .emptyFrame
            return .failed(.emptyFrame)
        }
        return append(frame: buffer)
    }

    @discardableResult
    public func append(frame: ScrollFrameBuffer) -> ScrollAppendStatus {
        lock.lock()
        defer { lock.unlock() }
        frameCount += 1

        guard frame.width > 0, frame.height > 0 else {
            lastFailure = .emptyFrame
            return .failed(.emptyFrame)
        }

        // First frame initializes the canvas.
        let signature = RowSignature(frame: frame, maxColumns: config.maxSampleColumns)
        guard let prev = lastSignature else {
            if frame.height > config.maxHeightPixels {
                lastFailure = .heightLimitReached
                return .failed(.heightLimitReached)
            }
            if frame.byteCount > config.maxMemoryBytes {
                lastFailure = .memoryLimitReached
                return .failed(.memoryLimitReached)
            }
            width = frame.width
            stitchedPixels = frame.pixels
            stitchedBodyHeight = frame.height
            frameHeight = frame.height
            lastSignature = signature
            acceptedCount = 1
            lastFailure = nil
            return .initialized(height: frame.height)
        }

        guard frame.width == width, frame.height == frameHeight else {
            lastFailure = .widthMismatch
            return .failed(.widthMismatch)
        }

        let h = frame.height
        let w = frame.width

        // 1. Exact duplicate check over the whole frame.
        if prev.values == signature.values {
            ignoredNoMotionCount += 1
            return .ignoredNoMotion
        }

        // 2. Determine sticky header / footer heights on first actual scroll (or from overrides).
        let candidateTop: Int
        let candidateBottom: Int
        if hasLockedStickyRegions {
            candidateTop = stickyTop
            candidateBottom = stickyBottom
        } else {
            let maxSticky = Int(Double(h) * config.maxStickyFraction)
            if let headerOverride = config.fixedHeaderOverride {
                candidateTop = max(0, min(headerOverride, h / 2))
            } else {
                candidateTop = detectStickyTop(prev: prev, curr: signature, maxRows: maxSticky)
            }
            if let footerOverride = config.fixedFooterOverride {
                candidateBottom = max(0, min(footerOverride, h - candidateTop - config.minOverlapPixels))
            } else {
                candidateBottom = detectStickyBottom(
                    prev: prev,
                    curr: signature,
                    minRow: candidateTop + config.minOverlapPixels,
                    maxRows: maxSticky
                )
            }
        }

        let bodyStart = candidateTop
        let bodyEnd = h - candidateBottom
        let bodyHeight = bodyEnd - bodyStart

        guard bodyHeight >= config.minOverlapPixels + config.minShiftPixels else {
            lastFailure = .noOverlap
            return .failed(.noOverlap)
        }

        // 3. Search for the best vertical shift: none, forward (scroll down) and reverse (rewind).
        let alignment = findBestShift(prev: prev, curr: signature, bodyStart: bodyStart, bodyHeight: bodyHeight)

        switch alignment {
        case .still:
            ignoredNoMotionCount += 1
            return .ignoredNoMotion
        case .noOverlap:
            lastFailure = .noOverlap
            return .failed(.noOverlap)
        case .ambiguousPattern:
            lastFailure = .ambiguousPattern
            return .failed(.ambiguousPattern)
        case .rewind(let upwardShift):
            ignoredRewindCount += 1
            return .ignoredRewind(estimatedShift: upwardShift)
        case .forward(let shift, let overlap):
            // 4. Enforce height & memory caps BEFORE mutating stitched buffer.
            let alreadyTrimmedFooter = hasLockedStickyRegions ? stickyBottom : 0
            let projectedBodyHeight = stitchedBodyHeight - (candidateBottom - alreadyTrimmedFooter) + shift
            let projectedTotalHeight = projectedBodyHeight + candidateBottom
            if projectedTotalHeight > config.maxHeightPixels {
                lastFailure = .heightLimitReached
                return .failed(.heightLimitReached)
            }
            let projectedBytes = projectedTotalHeight * w * ScrollFrameBuffer.bytesPerPixel
            if projectedBytes > config.maxMemoryBytes {
                lastFailure = .memoryLimitReached
                return .failed(.memoryLimitReached)
            }

            // 5. Commit sticky footer trimming on the first real scroll.
            if !hasLockedStickyRegions {
                stickyTop = candidateTop
                stickyBottom = candidateBottom
                hasLockedStickyRegions = true
                if stickyBottom > 0 {
                    let trimBytes = stickyBottom * frame.bytesPerRow
                    let keepBytes = stitchedPixels.count - trimBytes
                    if keepBytes > 0 {
                        stitchedPixels.removeSubrange(keepBytes..<stitchedPixels.count)
                        stitchedBodyHeight -= stickyBottom
                    }
                }
            }

            // 6. Append newly revealed scrollable rows (excluding sticky header and sticky footer).
            let newStartRow = bodyStart + overlap
            let newRows = frame.rowSlice(from: newStartRow, count: shift)
            stitchedPixels.append(contentsOf: newRows)
            stitchedBodyHeight += shift

            // Keep the latest sticky footer rows to re-attach once on finalize().
            if stickyBottom > 0 {
                lastFooterPixels = frame.rowSlice(from: h - stickyBottom, count: stickyBottom)
            }

            lastSignature = signature
            acceptedCount += 1
            lastFailure = nil
            return .appended(
                shift: shift,
                overlap: overlap,
                totalHeight: currentTotalHeight,
                stickyTop: stickyTop,
                stickyBottom: stickyBottom
            )
        }
    }

    /// Returns the finalized stitched RGBA buffer (including the latest sticky footer if present).
    public func finalize() -> ScrollFrameBuffer? {
        lock.lock()
        defer { lock.unlock() }
        guard width > 0, stitchedBodyHeight > 0 else { return nil }
        var combined = stitchedPixels
        var finalHeight = stitchedBodyHeight
        if stickyBottom > 0, lastFooterPixels.count == stickyBottom * width * ScrollFrameBuffer.bytesPerPixel {
            combined.append(contentsOf: lastFooterPixels)
            finalHeight += stickyBottom
        }
        return ScrollFrameBuffer(width: width, height: finalHeight, pixels: combined)
    }

    public func finalizeCGImage() -> CGImage? {
        finalize()?.makeCGImage()
    }

    // MARK: - Shift Search & Scoring

    private enum ShiftAlignment {
        case still
        case forward(shift: Int, overlap: Int)
        case rewind(upwardShift: Int)
        case noOverlap
        case ambiguousPattern
    }

    private struct ShiftCandidate {
        let shift: Int // positive = scrolled down, negative = scrolled up (rewind), 0 = not moved
        let ratio: Double
        let hasDetail: Bool
    }

    /// Mismatch is measured relative to the vertical detail in the overlap, so sparse lists, dense text and
    /// dark pages are judged on the same scale. Overlaps without detail (blank margins) can never win.
    private func findBestShift(
        prev: RowSignature,
        curr: RowSignature,
        bodyStart: Int,
        bodyHeight: Int
    ) -> ShiftAlignment {
        let maxS = bodyHeight - max(config.minOverlapPixels, bodyHeight / 10)
        guard maxS >= config.minShiftPixels else { return .noOverlap }

        func candidate(_ shift: Int, rowStep: Int) -> ShiftCandidate {
            let overlap = bodyHeight - abs(shift)
            let prevRow = bodyStart + max(0, shift)
            let currRow = bodyStart + max(0, -shift)
            let detail = (prev.detail(from: prevRow, count: overlap) + curr.detail(from: currRow, count: overlap)) / 2
            let diff = RowSignature.difference(prev, prevRow, curr, currRow, rows: overlap, rowStep: rowStep)
            let floor = config.minOverlapTextureVariance * Double(overlap * prev.columns)
            return ShiftCandidate(shift: shift, ratio: diff / max(detail, floor, 1), hasDetail: detail > floor)
        }

        // Every shift is scanned on a subset of rows, then the leaders are re-scored on all rows.
        let coarseStep = max(1, bodyHeight / 160)
        var coarse: [ShiftCandidate] = []
        coarse.reserveCapacity(maxS * 2 + 1)
        for shift in -maxS...maxS {
            coarse.append(candidate(shift, rowStep: coarseStep))
        }
        coarse.sort { $0.ratio < $1.ratio }

        let separation = max(4, config.minShiftPixels)
        var leaders: [ShiftCandidate] = []
        for entry in coarse where entry.hasDetail {
            if leaders.contains(where: { abs($0.shift - entry.shift) < separation }) { continue }
            leaders.append(candidate(entry.shift, rowStep: 1))
            if leaders.count == 24 { break }
        }
        leaders.sort { $0.ratio < $1.ratio }

        guard let best = leaders.first, best.ratio <= config.matchThreshold else {
            // Only blank areas line up: the position cannot be known.
            let blankMatch = coarse.contains { !$0.hasDetail && $0.ratio <= config.matchThreshold }
            return blankMatch ? .ambiguousPattern : .noOverlap
        }
        if abs(best.shift) < config.minShiftPixels { return .still }
        if leaders.count > 1, leaders[1].ratio <= best.ratio * 1.5 + config.ambiguityMargin {
            return .ambiguousPattern
        }
        return best.shift > 0
            ? .forward(shift: best.shift, overlap: bodyHeight - best.shift)
            : .rewind(upwardShift: -best.shift)
    }

    // MARK: - Sticky Region Detection

    private func rowsMatch(_ prev: RowSignature, _ curr: RowSignature, row: Int) -> Bool {
        RowSignature.difference(prev, row, curr, row, rows: 1, rowStep: 1)
            <= config.identicalRowThreshold * Double(prev.columns)
    }

    private func detectStickyTop(prev: RowSignature, curr: RowSignature, maxRows: Int) -> Int {
        var top = 0
        while top < maxRows, rowsMatch(prev, curr, row: top) { top += 1 }
        return top
    }

    private func detectStickyBottom(prev: RowSignature, curr: RowSignature, minRow: Int, maxRows: Int) -> Int {
        var bottom = 0
        while bottom < maxRows {
            let row = prev.rows - 1 - bottom
            if row < minRow || !rowsMatch(prev, curr, row: row) { break }
            bottom += 1
        }
        return bottom
    }
}

// MARK: - Row Signature

/// Each pixel row reduced to a few averaged luma blocks. Every pixel contributes, so thin text is never skipped.
private struct RowSignature {
    let rows: Int
    let columns: Int
    let values: [UInt8]
    /// Running sum of the change from one row to the next; `detailSum[r]` covers rows before `r`.
    private let detailSum: [Int]

    init(frame: ScrollFrameBuffer, maxColumns: Int) {
        let width = frame.width
        let rows = frame.height
        let columns = min(width, maxColumns)
        let edges = (0...columns).map { $0 * width / columns }
        var out = [UInt8](repeating: 0, count: rows * columns)
        var sums = [Int](repeating: 0, count: rows + 1)
        frame.pixels.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for r in 0..<rows {
                    let base = r * frame.bytesPerRow
                    var change = 0
                    for c in 0..<columns {
                        var sum = 0
                        var p = base + edges[c] * 4
                        let end = base + edges[c + 1] * 4
                        while p < end {
                            sum += Int(src[p]) * 77 + Int(src[p + 1]) * 150 + Int(src[p + 2]) * 29
                            p += 4
                        }
                        let value = UInt8(sum / ((edges[c + 1] - edges[c]) * 256))
                        dst[r * columns + c] = value
                        if r > 0 { change += abs(Int(value) - Int(dst[(r - 1) * columns + c])) }
                    }
                    sums[r + 1] = sums[r] + change
                }
            }
        }
        self.rows = rows
        self.columns = columns
        values = out
        detailSum = sums
    }

    func detail(from row: Int, count: Int) -> Double {
        guard count > 1 else { return 0 }
        return Double(detailSum[row + count] - detailSum[row + 1])
    }

    /// Total absolute difference, scaled up to all rows when `rowStep` skips some.
    static func difference(_ a: RowSignature, _ aRow: Int, _ b: RowSignature, _ bRow: Int, rows: Int, rowStep: Int) -> Double {
        let columns = a.columns
        var total = 0
        var sampled = 0
        a.values.withUnsafeBufferPointer { pa in
            b.values.withUnsafeBufferPointer { pb in
                var r = 0
                while r < rows {
                    let ia = (aRow + r) * columns
                    let ib = (bRow + r) * columns
                    var c = 0
                    while c < columns {
                        total += abs(Int(pa[ia + c]) - Int(pb[ib + c]))
                        c += 1
                    }
                    sampled += 1
                    r += rowStep
                }
            }
        }
        return sampled > 0 ? Double(total) * Double(rows) / Double(sampled) : 0
    }
}
