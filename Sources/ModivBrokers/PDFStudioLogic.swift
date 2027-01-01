import Foundation

// MARK: - PDF Studio Pure Logic & Models (Round 21)

public enum PDFCompressionMode: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Preserves selectable text, vectors, links, rotation, and cropBox by optimizing embedded images / streams.
    case preserveText
    /// Rasterizes every page into JPEG images. Text selection, search, and links are lost.
    case rasterizeImages

    public var id: String { rawValue }
}

public struct PDFCompressionSettings: Codable, Sendable, Equatable {
    public var preset: PDFCompressionPreset
    public var mode: PDFCompressionMode

    public init(preset: PDFCompressionPreset = .ebook150, mode: PDFCompressionMode = .preserveText) {
        self.preset = preset
        self.mode = mode
    }

    private enum CodingKeys: String, CodingKey {
        case preset
        case mode
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.preset = try container.decodeIfPresent(PDFCompressionPreset.self, forKey: .preset) ?? .ebook150
        self.mode = try container.decodeIfPresent(PDFCompressionMode.self, forKey: .mode) ?? .preserveText
    }
}

public enum PDFUnencryptedOutputOperation: String, Sendable, Equatable {
    case merge
    case exportPNG
    case extractPages
    case watermark
    case organizePages
    case compressPreserveText
    case compressRasterize
    case redact
    case fillForm
}

public enum PDFOperationStatus: String, Codable, Sendable, Equatable {
    case completed
    case partial
    case failed
    case cancelled
}

public enum PDFStudioError: Error, Sendable, Equatable {
    case fileNotFound(String)
    case unreadableDocument(String)
    case passwordRequired(String)
    case wrongPassword(String)
    case emptyDocument(String)
    case invalidPageRange(PDFPageRangeError)
    case emptyWatermarkText
    case emptyPassword
    case noRedactionRegions
    case noFormChanges
    case outputMatchesInput
    case noPagesProduced
    case writeFailed(String)
    case verificationFailed(expectedPages: Int, actualPages: Int)
    case cancelled
}

public struct PDFItemFailure: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let fileName: String?
    public let pageNumber: Int?
    public let reason: String

    public init(id: UUID = UUID(), fileName: String? = nil, pageNumber: Int? = nil, reason: String) {
        self.id = id
        self.fileName = fileName
        self.pageNumber = pageNumber
        self.reason = reason
    }
}

public struct PDFOperationProgress: Sendable, Equatable {
    public let completedUnits: Int
    public let totalUnits: Int
    public let currentPage: Int?
    public let currentFile: String?

    public var fraction: Double {
        guard totalUnits > 0 else { return 0 }
        return min(1.0, max(0.0, Double(completedUnits) / Double(totalUnits)))
    }

    public init(completedUnits: Int, totalUnits: Int, currentPage: Int? = nil, currentFile: String? = nil) {
        self.completedUnits = completedUnits
        self.totalUnits = totalUnits
        self.currentPage = currentPage
        self.currentFile = currentFile
    }
}

/// Thread-safe cooperative cancellation token for long-running PDF tasks.
public final class PDFCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelledFlag = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelledFlag
    }

    public func cancel() {
        lock.lock()
        cancelledFlag = true
        lock.unlock()
    }
}

public struct PDFDetailedOutcome: Sendable, Equatable {
    public let status: PDFOperationStatus
    public let outputURL: URL?
    public let outputURLs: [URL]
    public let originalBytes: Int64
    public let outputBytes: Int64
    /// Actual byte size of the newly built file before deciding to keep the original (for compression bloat guard).
    public let attemptedOutputBytes: Int64
    public let keptOriginal: Bool
    public let pageCount: Int
    public let expectedPageCount: Int
    public let failures: [PDFItemFailure]
    public let error: PDFStudioError?

    /// Honest size delta in percent: negative means smaller (e.g. -35%), positive means larger (e.g. +12%).
    public var sizeDeltaPercent: Double {
        guard originalBytes > 0 else { return 0 }
        return ((Double(attemptedOutputBytes) - Double(originalBytes)) / Double(originalBytes)) * 100.0
    }

    /// Honest saved percent: positive when smaller, negative when larger.
    public var honestSavedPercent: Double {
        guard originalBytes > 0 else { return 0 }
        return (1.0 - Double(attemptedOutputBytes) / Double(originalBytes)) * 100.0
    }

    public var didGrow: Bool {
        originalBytes > 0 && attemptedOutputBytes >= originalBytes
    }

    public var legacyOutcome: PDFOperationOutcome? {
        guard status == .completed || status == .partial, let url = outputURL else { return nil }
        return PDFOperationOutcome(
            outputURL: url,
            originalBytes: originalBytes,
            outputBytes: outputBytes,
            pageCount: pageCount,
            attemptedOutputBytes: attemptedOutputBytes,
            keptOriginal: keptOriginal
        )
    }

    public init(
        status: PDFOperationStatus,
        outputURL: URL? = nil,
        outputURLs: [URL] = [],
        originalBytes: Int64 = 0,
        outputBytes: Int64 = 0,
        attemptedOutputBytes: Int64? = nil,
        keptOriginal: Bool = false,
        pageCount: Int = 0,
        expectedPageCount: Int = 0,
        failures: [PDFItemFailure] = [],
        error: PDFStudioError? = nil
    ) {
        self.status = status
        self.outputURL = outputURL
        self.outputURLs = outputURLs
        self.originalBytes = originalBytes
        self.outputBytes = outputBytes
        self.attemptedOutputBytes = attemptedOutputBytes ?? outputBytes
        self.keptOriginal = keptOriginal
        self.pageCount = pageCount
        self.expectedPageCount = expectedPageCount
        self.failures = failures
        self.error = error
    }
}

public struct PDFOCROutcome: Sendable, Equatable {
    public let status: PDFOperationStatus
    public let text: String
    public let usedOCR: Bool
    public let totalPages: Int
    public let processedPages: Int
    public let maxPageLimit: Int
    public let truncatedByLimit: Bool
    public let failedPages: [Int]
    public let error: PDFStudioError?

    public init(
        status: PDFOperationStatus,
        text: String,
        usedOCR: Bool,
        totalPages: Int,
        processedPages: Int,
        maxPageLimit: Int,
        truncatedByLimit: Bool,
        failedPages: [Int] = [],
        error: PDFStudioError? = nil
    ) {
        self.status = status
        self.text = text
        self.usedOCR = usedOCR
        self.totalPages = totalPages
        self.processedPages = processedPages
        self.maxPageLimit = maxPageLimit
        self.truncatedByLimit = truncatedByLimit
        self.failedPages = failedPages
        self.error = error
    }
}

// MARK: - Strict Page Range Parser

public enum PDFPageRangeError: Error, Sendable, Equatable {
    case emptyExpression
    case emptyDocument
    case malformedToken(String)
    case outOfBounds(page: Int, totalPages: Int)
    case reversedRange(start: Int, end: Int)
}

public enum PDFPageRangeParser {
    /// Parses a 1-based page range expression (e.g. "1-3, 5, 8-10") into unique 0-based indices.
    /// Unlike the legacy lenient parser, rejects malformed tokens ("3-", "abc", "1,,2"),
    /// reversed ranges ("5-2"), and out-of-bounds page numbers ("0", "99").
    public static func parse(_ expression: String, totalPages: Int) -> Result<[Int], PDFPageRangeError> {
        guard totalPages > 0 else {
            return .failure(.emptyDocument)
        }
        let trimmedAll = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAll.isEmpty else {
            return .failure(.emptyExpression)
        }

        let rawParts = trimmedAll.components(separatedBy: ",")
        var indices: [Int] = []
        var seen = Set<Int>()

        for rawPart in rawParts {
            let token = rawPart.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else {
                return .failure(.malformedToken(rawPart))
            }

            if token.contains("-") {
                let segments = token.components(separatedBy: "-")
                guard segments.count == 2 else {
                    return .failure(.malformedToken(token))
                }
                let startStr = segments[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let endStr = segments[1].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !startStr.isEmpty, !endStr.isEmpty,
                      let start = Int(startStr),
                      let end = Int(endStr) else {
                    return .failure(.malformedToken(token))
                }
                guard start >= 1 && start <= totalPages else {
                    return .failure(.outOfBounds(page: start, totalPages: totalPages))
                }
                guard end >= 1 && end <= totalPages else {
                    return .failure(.outOfBounds(page: end, totalPages: totalPages))
                }
                guard start <= end else {
                    return .failure(.reversedRange(start: start, end: end))
                }
                for p in start...end {
                    let idx = p - 1
                    if seen.insert(idx).inserted {
                        indices.append(idx)
                    }
                }
            } else {
                guard let page = Int(token) else {
                    return .failure(.malformedToken(token))
                }
                guard page >= 1 && page <= totalPages else {
                    return .failure(.outOfBounds(page: page, totalPages: totalPages))
                }
                let idx = page - 1
                if seen.insert(idx).inserted {
                    indices.append(idx)
                }
            }
        }

        guard !indices.isEmpty else {
            return .failure(.emptyExpression)
        }
        return .success(indices)
    }
}

// MARK: - Rotation Math (Handles Negative & Arbitrary Multiples)

public enum PDFRotationMath {
    /// Normalizes any integer degree (including negative values such as -90, -180, -450)
    /// into PDFKit's canonical {0, 90, 180, 270} quarter-turn space.
    public static func normalizeQuarterTurn(_ degrees: Int) -> Int {
        let mod = ((degrees % 360) + 360) % 360
        let quarters = Int((Double(mod) / 90.0).rounded()) % 4
        return quarters * 90
    }

    /// Combines an existing page rotation with a delta (positive or negative).
    public static func combine(base: Int, delta: Int) -> Int {
        normalizeQuarterTurn(base + delta)
    }
}

// MARK: - Page Organizer Pure State (Reorder, Rotate, Delete, Undo/Redo)

public struct PDFPageDraft: Identifiable, Sendable, Equatable, Codable {
    public let id: UUID
    public let sourcePageIndex: Int
    public let originalRotation: Int
    public var addedRotation: Int

    public var effectiveRotation: Int {
        PDFRotationMath.combine(base: originalRotation, delta: addedRotation)
    }

    public init(id: UUID = UUID(), sourcePageIndex: Int, originalRotation: Int = 0, addedRotation: Int = 0) {
        self.id = id
        self.sourcePageIndex = sourcePageIndex
        self.originalRotation = PDFRotationMath.normalizeQuarterTurn(originalRotation)
        self.addedRotation = PDFRotationMath.normalizeQuarterTurn(addedRotation)
    }
}

public struct PDFPageOrganizerState: Sendable, Equatable {
    public private(set) var pages: [PDFPageDraft]
    public private(set) var undoStack: [[PDFPageDraft]] = []
    public private(set) var redoStack: [[PDFPageDraft]] = []
    private let initialSnapshot: [PDFPageDraft]
    private let maxUndoDepth: Int

    public init(pages: [PDFPageDraft], maxUndoDepth: Int = 50) {
        self.pages = pages
        self.initialSnapshot = pages
        self.maxUndoDepth = max(1, maxUndoDepth)
    }

    public init(pageCount: Int, rotations: [Int] = []) {
        let drafts = (0..<max(0, pageCount)).map { idx in
            let rot = idx < rotations.count ? rotations[idx] : 0
            return PDFPageDraft(sourcePageIndex: idx, originalRotation: rot, addedRotation: 0)
        }
        self.init(pages: drafts)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public var hasChanges: Bool {
        guard pages.count == initialSnapshot.count else { return true }
        for (a, b) in zip(pages, initialSnapshot) {
            if a.sourcePageIndex != b.sourcePageIndex || a.effectiveRotation != b.effectiveRotation {
                return true
            }
        }
        return false
    }

    private mutating func pushUndoSnapshot() {
        undoStack.append(pages)
        if undoStack.count > maxUndoDepth {
            undoStack.removeFirst(undoStack.count - maxUndoDepth)
        }
        redoStack.removeAll()
    }

    /// Moves a page from `fromIndex` to `toIndex` (destination index after removal or SwiftUI move semantics).
    @discardableResult
    public mutating func movePage(from fromIndex: Int, to toIndex: Int) -> Bool {
        guard pages.indices.contains(fromIndex),
              toIndex >= 0, toIndex < pages.count,
              fromIndex != toIndex else {
            return false
        }
        pushUndoSnapshot()
        let item = pages.remove(at: fromIndex)
        pages.insert(item, at: toIndex)
        return true
    }

    /// Keyboard-friendly move by relative offset (e.g. -1 for earlier, +1 for later).
    @discardableResult
    public mutating func movePage(id: UUID, by delta: Int) -> Bool {
        guard let idx = pages.firstIndex(where: { $0.id == id }) else { return false }
        let target = idx + delta
        return movePage(from: idx, to: target)
    }

    /// Rotates a specific page by `deltaDegrees` (supports negative values like -90).
    @discardableResult
    public mutating func rotatePage(id: UUID, by deltaDegrees: Int) -> Bool {
        guard let idx = pages.firstIndex(where: { $0.id == id }) else { return false }
        let normalizedDelta = PDFRotationMath.normalizeQuarterTurn(deltaDegrees)
        guard normalizedDelta != 0 else { return false }
        pushUndoSnapshot()
        pages[idx].addedRotation = PDFRotationMath.combine(base: pages[idx].addedRotation, delta: normalizedDelta)
        return true
    }

    /// Deletes a page. Refuses to delete the final remaining page so a document is never emptied accidentally.
    @discardableResult
    public mutating func deletePage(id: UUID) -> Bool {
        guard pages.count > 1, let idx = pages.firstIndex(where: { $0.id == id }) else {
            return false
        }
        pushUndoSnapshot()
        pages.remove(at: idx)
        return true
    }

    @discardableResult
    public mutating func undo() -> Bool {
        guard let prev = undoStack.popLast() else { return false }
        redoStack.append(pages)
        pages = prev
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(pages)
        pages = next
        return true
    }

    public mutating func reset() {
        guard hasChanges else { return }
        pushUndoSnapshot()
        pages = initialSnapshot
    }
}

// MARK: - Permanent Redaction Models & Pure Coordinate Geometry

public struct PDFRedactionRegion: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    /// 0-based page index in the source PDF.
    public let pageIndex: Int
    /// Normalized rectangle in [0, 1] x [0, 1] relative to the displayed page (top-left origin).
    public let normalizedRect: CGRect

    public init(id: UUID = UUID(), pageIndex: Int, normalizedRect: CGRect) {
        self.id = id
        self.pageIndex = max(0, pageIndex)
        self.normalizedRect = PDFRedactionGeometry.clampNormalizedRect(normalizedRect)
    }
}

public struct PDFRedactionOptions: Codable, Sendable, Equatable {
    /// High-resolution DPI used to rasterize only the pages containing redaction regions.
    public var rasterDPI: CGFloat
    /// Clears document-level metadata (Title, Author, Subject, Keywords, Creator, Producer, Dates).
    public var stripMetadata: Bool
    /// Removes annotations on all pages (redacted pages are rebuilt from pixels; non-redacted pages also cleared when true).
    public var stripAnnotations: Bool

    public init(
        rasterDPI: CGFloat = 216,
        stripMetadata: Bool = true,
        stripAnnotations: Bool = true
    ) {
        self.rasterDPI = max(72, min(400, rasterDPI))
        self.stripMetadata = stripMetadata
        self.stripAnnotations = stripAnnotations
    }
}

public enum PDFRedactionGeometry {
    /// Clamps any CGRect (including negative drag widths/heights) into normalized [0, 1] x [0, 1].
    public static func clampNormalizedRect(_ rect: CGRect) -> CGRect {
        let standardized = rect.standardized
        let minX = max(0, min(1, standardized.minX))
        let minY = max(0, min(1, standardized.minY))
        let maxX = max(0, min(1, standardized.maxX))
        let maxY = max(0, min(1, standardized.maxY))
        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }

    /// Returns the displayed page dimensions after applying PDF quarter-turn rotation to cropBox.
    public static func displayedPageSize(cropBox: CGRect, rotation: Int) -> CGSize {
        let box = cropBox.standardized
        let rot = PDFRotationMath.normalizeQuarterTurn(rotation)
        let isSwapped = (rot == 90 || rot == 270)
        return CGSize(
            width: isSwapped ? box.height : box.width,
            height: isSwapped ? box.width : box.height
        )
    }

    /// Converts a top-left normalized UI rect into a bottom-left CoreGraphics pixel rect for bitmap masking.
    public static func pixelRect(
        fromNormalizedTopLeft normalizedRect: CGRect,
        imageWidth: Int,
        imageHeight: Int
    ) -> CGRect {
        guard imageWidth > 0, imageHeight > 0 else { return .zero }
        let r = clampNormalizedRect(normalizedRect)
        let w = CGFloat(imageWidth)
        let h = CGFloat(imageHeight)
        let x = (r.minX * w).rounded(.down)
        let y = ((1.0 - r.maxY) * h).rounded(.down)
        let maxX = (r.maxX * w).rounded(.up)
        let maxY = ((1.0 - r.minY) * h).rounded(.up)
        let clampedX = max(0, min(w, x))
        let clampedY = max(0, min(h, y))
        let clampedMaxX = max(clampedX, min(w, maxX))
        let clampedMaxY = max(clampedY, min(h, maxY))
        return CGRect(
            x: clampedX,
            y: clampedY,
            width: clampedMaxX - clampedX,
            height: clampedMaxY - clampedY
        )
    }

    /// Converts a top-left normalized UI point on the displayed page into PDF page coordinate space,
    /// accounting for cropBox origin/size and PDF quarter-turn clockwise rotation (0, 90, 180, 270).
    public static func pdfPagePoint(
        fromNormalizedTopLeft point: CGPoint,
        cropBox: CGRect,
        rotation: Int
    ) -> CGPoint {
        let box = cropBox.standardized
        let nx = max(0, min(1, point.x))
        let ny = max(0, min(1, point.y))
        let rot = PDFRotationMath.normalizeQuarterTurn(rotation)

        switch rot {
        case 90:
            return CGPoint(x: box.minX + ny * box.width, y: box.minY + nx * box.height)
        case 180:
            return CGPoint(x: box.minX + (1.0 - nx) * box.width, y: box.minY + ny * box.height)
        case 270:
            return CGPoint(x: box.minX + (1.0 - ny) * box.width, y: box.minY + (1.0 - nx) * box.height)
        default:
            return CGPoint(x: box.minX + nx * box.width, y: box.minY + (1.0 - ny) * box.height)
        }
    }

    /// Converts a top-left normalized UI rect on the displayed page into a PDF page coordinate rect,
    /// accounting for cropBox origin/size and PDF quarter-turn clockwise rotation.
    public static func pdfPageRect(
        fromNormalizedTopLeft normalizedRect: CGRect,
        cropBox: CGRect,
        rotation: Int
    ) -> CGRect {
        let r = clampNormalizedRect(normalizedRect)
        let p1 = pdfPagePoint(fromNormalizedTopLeft: CGPoint(x: r.minX, y: r.minY), cropBox: cropBox, rotation: rotation)
        let p2 = pdfPagePoint(fromNormalizedTopLeft: CGPoint(x: r.maxX, y: r.maxY), cropBox: cropBox, rotation: rotation)
        return CGRect(
            x: min(p1.x, p2.x),
            y: min(p1.y, p2.y),
            width: abs(p2.x - p1.x),
            height: abs(p2.y - p1.y)
        )
    }

    /// Builds a sibling output URL that never overwrites the original input PDF.
    public static func makeNonOverwritingOutputURL(
        for inputURL: URL,
        suffix: String = "redacted",
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL {
        let dir = inputURL.deletingLastPathComponent()
        let stem = inputURL.deletingPathExtension().lastPathComponent
        let candidate = dir.appendingPathComponent("\(stem)_\(suffix).pdf")
        if !fileExists(candidate) && candidate.standardizedFileURL != inputURL.standardizedFileURL {
            return candidate
        }
        var index = 2
        while index < 10_000 {
            let next = dir.appendingPathComponent("\(stem)_\(suffix)_\(index).pdf")
            if !fileExists(next) && next.standardizedFileURL != inputURL.standardizedFileURL {
                return next
            }
            index += 1
        }
        return dir.appendingPathComponent("\(stem)_\(suffix)_\(UUID().uuidString.prefix(8)).pdf")
    }
}

// MARK: - Bounded LRU Cache (for Lazy Thumbnail Loading)

public final class PDFBoundedLRUCache<Key: Hashable, Value>: @unchecked Sendable {
    private let lock = NSLock()
    private let capacity: Int
    private var storage: [Key: Value] = [:]
    private var order: [Key] = []

    public init(capacity: Int = 40) {
        self.capacity = max(1, capacity)
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage.count
    }

    public func value(for key: Key) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        guard let val = storage[key] else { return nil }
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
            order.append(key)
        }
        return val
    }

    public func insert(_ value: Value, for key: Key) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
        }
        storage[key] = value
        order.append(key)
        while order.count > capacity {
            let evicted = order.removeFirst()
            storage.removeValue(forKey: evicted)
        }
    }

    public func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        storage.removeAll()
        order.removeAll()
    }
}
