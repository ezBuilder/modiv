import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import Quartz
import UniformTypeIdentifiers
import Vision

// MARK: - PDF Studio Models (PDF Squeezer + PDF Expert + PDFgear Replacement)

public struct PDFDocumentSummary: Sendable, Equatable {
    public let path: String
    public let fileName: String
    public let pageCount: Int
    public let byteSize: Int64
    public let isEncrypted: Bool
    public let isLocked: Bool
    public let title: String

    public init(
        path: String,
        fileName: String,
        pageCount: Int,
        byteSize: Int64,
        isEncrypted: Bool,
        isLocked: Bool = false,
        title: String
    ) {
        self.path = path
        self.fileName = fileName
        self.pageCount = pageCount
        self.byteSize = byteSize
        self.isEncrypted = isEncrypted
        self.isLocked = isLocked
        self.title = title
    }
}

public enum PDFCompressionPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case screen72
    case ebook150
    case balanced200

    public var id: String { rawValue }

    public var titleKo: String {
        switch self {
        case .screen72: return "초경량 웹 (72 DPI)"
        case .ebook150: return "균형 문서 (150 DPI)"
        case .balanced200: return "고화질 압축 (200 DPI)"
        }
    }

    public var dpi: CGFloat {
        switch self {
        case .screen72: return 72
        case .ebook150: return 150
        case .balanced200: return 200
        }
    }

    public var jpegQuality: CGFloat {
        switch self {
        case .screen72: return 0.55
        case .ebook150: return 0.72
        case .balanced200: return 0.84
        }
    }
}

public struct PDFOperationOutcome: Sendable, Equatable {
    public let outputURL: URL
    public let originalBytes: Int64
    public let outputBytes: Int64
    public let pageCount: Int
    public let attemptedOutputBytes: Int64
    public let keptOriginal: Bool

    /// Signed saved percent: positive when compressed smaller, negative when larger.
    public var honestSavedPercent: Double {
        guard originalBytes > 0 else { return 0 }
        return (1.0 - Double(attemptedOutputBytes) / Double(originalBytes)) * 100.0
    }

    public var savedPercent: Double {
        guard originalBytes > 0 else { return 0 }
        return max(0, (1.0 - Double(outputBytes) / Double(originalBytes)) * 100.0)
    }

    public init(
        outputURL: URL,
        originalBytes: Int64,
        outputBytes: Int64,
        pageCount: Int,
        attemptedOutputBytes: Int64? = nil,
        keptOriginal: Bool = false
    ) {
        self.outputURL = outputURL
        self.originalBytes = originalBytes
        self.outputBytes = outputBytes
        self.pageCount = pageCount
        self.attemptedOutputBytes = attemptedOutputBytes ?? outputBytes
        self.keptOriginal = keptOriginal
    }
}

public struct PDFThumbnailCacheKey: Hashable, Sendable {
    public let path: String
    public let pageIndex: Int
    public let rotation: Int
    public let maxDimension: Int

    public init(path: String, pageIndex: Int, rotation: Int, maxDimension: Int) {
        self.path = path
        self.pageIndex = pageIndex
        self.rotation = PDFRotationMath.normalizeQuarterTurn(rotation)
        self.maxDimension = maxDimension
    }
}

// MARK: - PDFStudioBroker (100% On-Device PDFKit + CoreGraphics + Quartz)

public final class PDFStudioBroker: @unchecked Sendable {
    public static let shared = PDFStudioBroker()

    private let stateLock = NSLock()
    private var isActive = false
    private var activeTokens: [ObjectIdentifier: PDFCancellationToken] = [:]
    private let thumbnailCache = PDFBoundedLRUCache<PDFThumbnailCacheKey, NSImage>(capacity: 40)

    public init() {}

    // MARK: - Headless Lifecycle (Activate / Suspend / Teardown)

    public func activate() {
        stateLock.lock()
        isActive = true
        stateLock.unlock()
    }

    public func suspend() {
        cancelActiveOperations()
        clearCaches()
        stateLock.lock()
        isActive = false
        stateLock.unlock()
    }

    public func teardown() {
        suspend()
    }

    public var isModuleActive: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return isActive
    }

    public func registerCancellationToken(_ token: PDFCancellationToken) {
        stateLock.lock()
        activeTokens[ObjectIdentifier(token)] = token
        stateLock.unlock()
    }

    public func unregisterCancellationToken(_ token: PDFCancellationToken) {
        stateLock.lock()
        activeTokens.removeValue(forKey: ObjectIdentifier(token))
        stateLock.unlock()
    }

    public func cancelActiveOperations() {
        stateLock.lock()
        let tokens = Array(activeTokens.values)
        activeTokens.removeAll()
        stateLock.unlock()
        for token in tokens {
            token.cancel()
        }
    }

    public func clearCaches() {
        thumbnailCache.removeAll()
    }

    public var cachedThumbnailCount: Int {
        thumbnailCache.count
    }

    // MARK: - Inspection & Password Handling

    public func inspect(url: URL, password: String? = nil) -> PDFDocumentSummary? {
        guard let doc = PDFDocument(url: url) else { return nil }
        if doc.isLocked, let pw = password, !pw.isEmpty {
            _ = doc.unlock(withPassword: pw)
        }
        let bytes = fileByteSize(url)
        let title = (doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return PDFDocumentSummary(
            path: url.path,
            fileName: url.lastPathComponent,
            pageCount: doc.pageCount,
            byteSize: bytes,
            isEncrypted: doc.isEncrypted,
            isLocked: doc.isLocked,
            title: title
        )
    }

    public func pageRotations(url: URL, password: String? = nil) -> Result<[Int], PDFStudioError> {
        switch openDocument(url: url, password: password) {
        case .failure(let err):
            return .failure(err)
        case .success(let doc):
            var rotations: [Int] = []
            rotations.reserveCapacity(doc.pageCount)
            for i in 0..<doc.pageCount {
                let rot = doc.page(at: i)?.rotation ?? 0
                rotations.append(PDFRotationMath.normalizeQuarterTurn(rot))
            }
            return .success(rotations)
        }
    }

    /// Legacy wrapper preserving API compatibility; delegates to strict `PDFPageRangeParser`.
    public static func parsePageRanges(_ expression: String, totalPages: Int) -> [Int] {
        switch PDFPageRangeParser.parse(expression, totalPages: totalPages) {
        case .success(let indices): return indices
        case .failure: return []
        }
    }

    // MARK: - Merge (Honest Failure Reporting + Atomic Safe Write)

    public func mergePDFs(urls: [URL], outputURL: URL) -> PDFOperationOutcome? {
        let detailed = mergePDFsDetailed(urls: urls, outputURL: outputURL)
        guard detailed.status == .completed else { return nil }
        return detailed.legacyOutcome
    }

    public func mergePDFsDetailed(
        urls: [URL],
        outputURL: URL,
        passwords: [URL: String] = [:],
        cancellation: PDFCancellationToken? = nil,
        progress: (@Sendable (PDFOperationProgress) -> Void)? = nil
    ) -> PDFDetailedOutcome {
        if let token = cancellation { registerCancellationToken(token) }
        defer { if let token = cancellation { unregisterCancellationToken(token) } }

        guard !urls.isEmpty else {
            return PDFDetailedOutcome(status: .failed, error: .noPagesProduced)
        }

        let merged = PDFDocument()
        var origBytes: Int64 = 0
        var insertIndex = 0
        var expectedPages = 0
        var failures: [PDFItemFailure] = []
        var firstFatalError: PDFStudioError?

        for (fileIdx, url) in urls.enumerated() {
            if cancellation?.isCancelled == true {
                return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
            }
            progress?(PDFOperationProgress(completedUnits: fileIdx, totalUnits: urls.count, currentFile: url.lastPathComponent))

            switch openDocument(url: url, password: passwords[url]) {
            case .failure(let err):
                failures.append(PDFItemFailure(fileName: url.lastPathComponent, reason: failureReasonKey(err)))
                if firstFatalError == nil { firstFatalError = err }
                continue
            case .success(let doc):
                origBytes += fileByteSize(url)
                expectedPages += doc.pageCount
                for i in 0..<doc.pageCount {
                    if cancellation?.isCancelled == true {
                        return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
                    }
                    if let page = doc.page(at: i)?.copy() as? PDFPage {
                        merged.insert(page, at: insertIndex)
                        insertIndex += 1
                    } else {
                        failures.append(PDFItemFailure(fileName: url.lastPathComponent, pageNumber: i + 1, reason: "page_copy_failed"))
                    }
                }
            }
        }

        guard insertIndex > 0 else {
            return PDFDetailedOutcome(
                status: .failed,
                originalBytes: origBytes,
                expectedPageCount: expectedPages,
                failures: failures,
                error: firstFatalError ?? .noPagesProduced
            )
        }

        if cancellation?.isCancelled == true {
            return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
        }

        switch atomicWritePDF(merged, to: outputURL, expectedPageCount: insertIndex) {
        case .failure(let err):
            return PDFDetailedOutcome(
                status: .failed,
                originalBytes: origBytes,
                pageCount: 0,
                expectedPageCount: expectedPages,
                failures: failures,
                error: err
            )
        case .success(let outBytes):
            progress?(PDFOperationProgress(completedUnits: urls.count, totalUnits: urls.count))
            let finalStatus: PDFOperationStatus = failures.isEmpty ? .completed : .partial
            return PDFDetailedOutcome(
                status: finalStatus,
                outputURL: outputURL,
                originalBytes: origBytes,
                outputBytes: outBytes,
                pageCount: insertIndex,
                expectedPageCount: expectedPages,
                failures: failures,
                error: firstFatalError
            )
        }
    }

    // MARK: - Extract & Rotate (Strict Range + Negative Rotation + Atomic Write)

    public func extractPages(
        from inputURL: URL,
        rangeExpression: String,
        rotateDegrees: Int = 0,
        outputURL: URL
    ) -> PDFOperationOutcome? {
        let detailed = extractPagesDetailed(
            from: inputURL,
            rangeExpression: rangeExpression,
            rotateDegrees: rotateDegrees,
            outputURL: outputURL
        )
        guard detailed.status == .completed else { return nil }
        return detailed.legacyOutcome
    }

    public func extractPagesDetailed(
        from inputURL: URL,
        rangeExpression: String,
        rotateDegrees: Int = 0,
        outputURL: URL,
        password: String? = nil,
        cancellation: PDFCancellationToken? = nil,
        progress: (@Sendable (PDFOperationProgress) -> Void)? = nil
    ) -> PDFDetailedOutcome {
        if let token = cancellation { registerCancellationToken(token) }
        defer { if let token = cancellation { unregisterCancellationToken(token) } }

        let src: PDFDocument
        switch openDocument(url: inputURL, password: password) {
        case .failure(let err):
            return PDFDetailedOutcome(status: .failed, error: err)
        case .success(let doc):
            src = doc
        }

        let indices: [Int]
        switch PDFPageRangeParser.parse(rangeExpression, totalPages: src.pageCount) {
        case .failure(let rangeErr):
            return PDFDetailedOutcome(status: .failed, error: .invalidPageRange(rangeErr))
        case .success(let parsed):
            indices = parsed
        }

        let origBytes = fileByteSize(inputURL)
        let outDoc = PDFDocument()
        var failures: [PDFItemFailure] = []

        for (step, pageIdx) in indices.enumerated() {
            if cancellation?.isCancelled == true {
                return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
            }
            progress?(PDFOperationProgress(completedUnits: step, totalUnits: indices.count, currentPage: pageIdx + 1))

            if let page = src.page(at: pageIdx)?.copy() as? PDFPage {
                if rotateDegrees != 0 {
                    page.rotation = PDFRotationMath.combine(base: page.rotation, delta: rotateDegrees)
                }
                outDoc.insert(page, at: outDoc.pageCount)
            } else {
                failures.append(PDFItemFailure(fileName: inputURL.lastPathComponent, pageNumber: pageIdx + 1, reason: "page_copy_failed"))
            }
        }

        guard outDoc.pageCount > 0 else {
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: indices.count, failures: failures, error: .noPagesProduced)
        }

        let encOpts = preservedEncryptionOptions(for: src, password: password)
        switch atomicWritePDF(outDoc, to: outputURL, expectedPageCount: outDoc.pageCount, options: encOpts, unlockPassword: password) {
        case .failure(let err):
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: indices.count, failures: failures, error: err)
        case .success(let outBytes):
            progress?(PDFOperationProgress(completedUnits: indices.count, totalUnits: indices.count))
            return PDFDetailedOutcome(
                status: failures.isEmpty ? .completed : .partial,
                outputURL: outputURL,
                originalBytes: origBytes,
                outputBytes: outBytes,
                pageCount: outDoc.pageCount,
                expectedPageCount: indices.count,
                failures: failures
            )
        }
    }

    // MARK: - Page Organizer Plan Application

    public func applyPagePlanDetailed(
        inputURL: URL,
        outputURL: URL,
        plan: [PDFPageDraft],
        password: String? = nil,
        cancellation: PDFCancellationToken? = nil,
        progress: (@Sendable (PDFOperationProgress) -> Void)? = nil
    ) -> PDFDetailedOutcome {
        if let token = cancellation { registerCancellationToken(token) }
        defer { if let token = cancellation { unregisterCancellationToken(token) } }

        guard !plan.isEmpty else {
            return PDFDetailedOutcome(status: .failed, error: .noPagesProduced)
        }

        let src: PDFDocument
        switch openDocument(url: inputURL, password: password) {
        case .failure(let err):
            return PDFDetailedOutcome(status: .failed, error: err)
        case .success(let doc):
            src = doc
        }

        let origBytes = fileByteSize(inputURL)
        let outDoc = PDFDocument()
        var failures: [PDFItemFailure] = []

        for (step, draft) in plan.enumerated() {
            if cancellation?.isCancelled == true {
                return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
            }
            progress?(PDFOperationProgress(completedUnits: step, totalUnits: plan.count, currentPage: draft.sourcePageIndex + 1))

            guard draft.sourcePageIndex >= 0, draft.sourcePageIndex < src.pageCount,
                  let page = src.page(at: draft.sourcePageIndex)?.copy() as? PDFPage else {
                failures.append(PDFItemFailure(fileName: inputURL.lastPathComponent, pageNumber: draft.sourcePageIndex + 1, reason: "page_out_of_bounds"))
                continue
            }
            page.rotation = draft.effectiveRotation
            outDoc.insert(page, at: outDoc.pageCount)
        }

        guard outDoc.pageCount > 0 else {
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: plan.count, failures: failures, error: .noPagesProduced)
        }

        let encOpts = preservedEncryptionOptions(for: src, password: password)
        switch atomicWritePDF(outDoc, to: outputURL, expectedPageCount: outDoc.pageCount, options: encOpts, unlockPassword: password) {
        case .failure(let err):
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: plan.count, failures: failures, error: err)
        case .success(let outBytes):
            progress?(PDFOperationProgress(completedUnits: plan.count, totalUnits: plan.count))
            return PDFDetailedOutcome(
                status: failures.isEmpty ? .completed : .partial,
                outputURL: outputURL,
                originalBytes: origBytes,
                outputBytes: outBytes,
                pageCount: outDoc.pageCount,
                expectedPageCount: plan.count,
                failures: failures
            )
        }
    }

    // MARK: - Compression (Text-Preserving Default + Opt-In Rasterize + Bloat Guard)

    public func compressPDF(
        inputURL: URL,
        outputURL: URL,
        preset: PDFCompressionPreset,
        mode: PDFCompressionMode = .preserveText
    ) -> PDFOperationOutcome? {
        let detailed = compressPDFDetailed(
            inputURL: inputURL,
            outputURL: outputURL,
            preset: preset,
            mode: mode
        )
        guard detailed.status == .completed || detailed.status == .partial else { return nil }
        return detailed.legacyOutcome
    }

    public func compressPDFDetailed(
        inputURL: URL,
        outputURL: URL,
        preset: PDFCompressionPreset,
        mode: PDFCompressionMode = .preserveText,
        password: String? = nil,
        cancellation: PDFCancellationToken? = nil,
        progress: (@Sendable (PDFOperationProgress) -> Void)? = nil
    ) -> PDFDetailedOutcome {
        if let token = cancellation { registerCancellationToken(token) }
        defer { if let token = cancellation { unregisterCancellationToken(token) } }

        let src: PDFDocument
        switch openDocument(url: inputURL, password: password) {
        case .failure(let err):
            return PDFDetailedOutcome(status: .failed, error: err)
        case .success(let doc):
            src = doc
        }

        let origBytes = fileByteSize(inputURL)
        let totalPages = src.pageCount

        let encOpts = preservedEncryptionOptions(for: src, password: password)
        switch mode {
        case .preserveText:
            return compressPreservingText(
                src: src,
                inputURL: inputURL,
                outputURL: outputURL,
                origBytes: origBytes,
                preset: preset,
                encryptionOptions: encOpts,
                unlockPassword: password,
                cancellation: cancellation,
                progress: progress
            )
        case .rasterizeImages:
            return compressByRasterizing(
                src: src,
                inputURL: inputURL,
                outputURL: outputURL,
                origBytes: origBytes,
                totalPages: totalPages,
                preset: preset,
                encryptionOptions: encOpts,
                unlockPassword: password,
                cancellation: cancellation,
                progress: progress
            )
        }
    }

    private func compressPreservingText(
        src: PDFDocument,
        inputURL: URL,
        outputURL: URL,
        origBytes: Int64,
        preset: PDFCompressionPreset,
        encryptionOptions: [PDFDocumentWriteOption: Any],
        unlockPassword: String?,
        cancellation: PDFCancellationToken?,
        progress: (@Sendable (PDFOperationProgress) -> Void)?
    ) -> PDFDetailedOutcome {
        let totalPages = src.pageCount
        progress?(PDFOperationProgress(completedUnits: 0, totalUnits: max(1, totalPages), currentPage: 1))

        if cancellation?.isCancelled == true {
            return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
        }

        let tempURL = makeTempURL(near: outputURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        // Build a QuartzFilter that recompresses embedded raster images while keeping all text, fonts,
        // vectors, rotation, cropBox, and links 100% intact.
        let filterProps: [String: Any] = [
            "Domains": [
                "Applications": true,
                "Printing": true
            ],
            "FilterData": [
                "ColorSettings": [
                    "ImageSettings": [
                        "CompressionQuality": Double(preset.jpegQuality),
                        "ImageCompression": "ImageJPEG",
                        "ImageScaleSettings": [
                            "ImageResolution": Int(preset.dpi),
                            "ImageScaleInterpolate": 3
                        ]
                    ]
                ]
            ],
            "FilterType": 1,
            "Name": "ModivPreserveTextCompress"
        ]

        var writeOptions: [PDFDocumentWriteOption: Any] = encryptionOptions
        if let quartzFilter = QuartzFilter(properties: filterProps) {
            writeOptions[PDFDocumentWriteOption(rawValue: "QuartzFilter")] = quartzFilter
        }

        if cancellation?.isCancelled == true {
            return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
        }

        guard src.write(to: tempURL, withOptions: writeOptions) else {
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: totalPages, error: .writeFailed(outputURL.lastPathComponent))
        }

        if cancellation?.isCancelled == true {
            return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
        }

        guard verifyWrittenPDF(
            at: tempURL,
            expectedPageCount: totalPages,
            expectsLocked: !encryptionOptions.isEmpty,
            unlockPassword: unlockPassword
        ) else {
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: totalPages, error: .verificationFailed(expectedPages: totalPages, actualPages: PDFDocument(url: tempURL)?.pageCount ?? 0))
        }

        let candidateBytes = fileByteSize(tempURL)
        progress?(PDFOperationProgress(completedUnits: totalPages, totalUnits: max(1, totalPages)))

        // Bloat guard: if compression did not reduce file size, keep the original untouched and report honestly.
        if origBytes > 0 && candidateBytes >= origBytes {
            return PDFDetailedOutcome(
                status: .completed,
                outputURL: inputURL,
                originalBytes: origBytes,
                outputBytes: origBytes,
                attemptedOutputBytes: candidateBytes,
                keptOriginal: true,
                pageCount: totalPages,
                expectedPageCount: totalPages
            )
        }

        switch promoteTempFile(tempURL, to: outputURL) {
        case .failure(let err):
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: totalPages, error: err)
        case .success(let finalBytes):
            return PDFDetailedOutcome(
                status: .completed,
                outputURL: outputURL,
                originalBytes: origBytes,
                outputBytes: finalBytes,
                attemptedOutputBytes: candidateBytes,
                keptOriginal: false,
                pageCount: totalPages,
                expectedPageCount: totalPages
            )
        }
    }

    private func compressByRasterizing(
        src: PDFDocument,
        inputURL: URL,
        outputURL: URL,
        origBytes: Int64,
        totalPages: Int,
        preset: PDFCompressionPreset,
        encryptionOptions: [PDFDocumentWriteOption: Any],
        unlockPassword: String?,
        cancellation: PDFCancellationToken?,
        progress: (@Sendable (PDFOperationProgress) -> Void)?
    ) -> PDFDetailedOutcome {
        let outDoc = PDFDocument()
        let scale = preset.dpi / 72.0
        var failures: [PDFItemFailure] = []

        for i in 0..<totalPages {
            if cancellation?.isCancelled == true {
                return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
            }
            progress?(PDFOperationProgress(completedUnits: i, totalUnits: totalPages, currentPage: i + 1))

            guard let page = src.page(at: i) else {
                failures.append(PDFItemFailure(fileName: inputURL.lastPathComponent, pageNumber: i + 1, reason: "page_missing"))
                continue
            }
            guard let rendered = renderPageRespectingCropAndRotation(page: page, scale: scale) else {
                failures.append(PDFItemFailure(fileName: inputURL.lastPathComponent, pageNumber: i + 1, reason: "render_failed"))
                continue
            }

            let jpegData = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(jpegData, UTType.jpeg.identifier as CFString, 1, nil) else {
                failures.append(PDFItemFailure(fileName: inputURL.lastPathComponent, pageNumber: i + 1, reason: "jpeg_encode_failed"))
                continue
            }
            let opts = [kCGImageDestinationLossyCompressionQuality: preset.jpegQuality] as CFDictionary
            CGImageDestinationAddImage(dest, rendered.image, opts)
            guard CGImageDestinationFinalize(dest),
                  let nsImg = NSImage(data: jpegData as Data),
                  let newPage = PDFPage(image: nsImg) else {
                failures.append(PDFItemFailure(fileName: inputURL.lastPathComponent, pageNumber: i + 1, reason: "jpeg_page_failed"))
                continue
            }
            newPage.setBounds(CGRect(origin: .zero, size: rendered.displayPoints), for: .mediaBox)
            newPage.setBounds(CGRect(origin: .zero, size: rendered.displayPoints), for: .cropBox)
            outDoc.insert(newPage, at: outDoc.pageCount)
        }

        if cancellation?.isCancelled == true {
            return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
        }

        guard outDoc.pageCount > 0 else {
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: totalPages, failures: failures, error: .noPagesProduced)
        }

        let tempURL = makeTempURL(near: outputURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        guard outDoc.write(to: tempURL, withOptions: encryptionOptions) else {
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: totalPages, failures: failures, error: .writeFailed(outputURL.lastPathComponent))
        }
        guard verifyWrittenPDF(
            at: tempURL,
            expectedPageCount: outDoc.pageCount,
            expectsLocked: !encryptionOptions.isEmpty,
            unlockPassword: unlockPassword
        ) else {
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: totalPages, failures: failures, error: .verificationFailed(expectedPages: outDoc.pageCount, actualPages: PDFDocument(url: tempURL)?.pageCount ?? 0))
        }

        let candidateBytes = fileByteSize(tempURL)
        progress?(PDFOperationProgress(completedUnits: totalPages, totalUnits: totalPages))

        if origBytes > 0 && candidateBytes >= origBytes && failures.isEmpty {
            return PDFDetailedOutcome(
                status: .completed,
                outputURL: inputURL,
                originalBytes: origBytes,
                outputBytes: origBytes,
                attemptedOutputBytes: candidateBytes,
                keptOriginal: true,
                pageCount: totalPages,
                expectedPageCount: totalPages,
                failures: failures
            )
        }

        switch promoteTempFile(tempURL, to: outputURL) {
        case .failure(let err):
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: totalPages, failures: failures, error: err)
        case .success(let finalBytes):
            return PDFDetailedOutcome(
                status: failures.isEmpty ? .completed : .partial,
                outputURL: outputURL,
                originalBytes: origBytes,
                outputBytes: finalBytes,
                attemptedOutputBytes: candidateBytes,
                keptOriginal: false,
                pageCount: outDoc.pageCount,
                expectedPageCount: totalPages,
                failures: failures
            )
        }
    }

    // MARK: - Vector & Text-Preserving Watermark

    public func addWatermark(inputURL: URL, outputURL: URL, text: String, opacity: CGFloat = 0.22) -> PDFOperationOutcome? {
        let detailed = addWatermarkDetailed(inputURL: inputURL, outputURL: outputURL, text: text, opacity: opacity)
        guard detailed.status == .completed else { return nil }
        return detailed.legacyOutcome
    }

    public func addWatermarkDetailed(
        inputURL: URL,
        outputURL: URL,
        text: String,
        opacity: CGFloat = 0.22,
        password: String? = nil,
        cancellation: PDFCancellationToken? = nil,
        progress: (@Sendable (PDFOperationProgress) -> Void)? = nil
    ) -> PDFDetailedOutcome {
        if let token = cancellation { registerCancellationToken(token) }
        defer { if let token = cancellation { unregisterCancellationToken(token) } }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return PDFDetailedOutcome(status: .failed, error: .emptyWatermarkText)
        }

        let src: PDFDocument
        switch openDocument(url: inputURL, password: password) {
        case .failure(let err):
            return PDFDetailedOutcome(status: .failed, error: err)
        case .success(let doc):
            src = doc
        }

        let origBytes = fileByteSize(inputURL)
        let totalPages = src.pageCount
        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let cgCtx = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: totalPages, error: .writeFailed(outputURL.lastPathComponent))
        }

        var failures: [PDFItemFailure] = []
        var writtenSourceIndices: [Int] = []
        let clampedAlpha = max(0.08, min(0.65, opacity))

        for i in 0..<totalPages {
            if cancellation?.isCancelled == true {
                cgCtx.closePDF()
                return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
            }
            progress?(PDFOperationProgress(completedUnits: i, totalUnits: totalPages, currentPage: i + 1))

            guard let page = src.page(at: i) else {
                failures.append(PDFItemFailure(fileName: inputURL.lastPathComponent, pageNumber: i + 1, reason: "page_missing"))
                continue
            }

            var mediaBox = page.bounds(for: .mediaBox)
            if mediaBox.width <= 0 || mediaBox.height <= 0 {
                mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
            }
            var cropBox = page.bounds(for: .cropBox)
            if cropBox.width <= 0 || cropBox.height <= 0 {
                cropBox = mediaBox
            }

            let mediaBoxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)
            let cropBoxData = Data(bytes: &cropBox, count: MemoryLayout<CGRect>.size)
            let pageInfo: [CFString: Any] = [
                kCGPDFContextMediaBox: mediaBoxData,
                kCGPDFContextCropBox: cropBoxData
            ]

            cgCtx.beginPDFPage(pageInfo as CFDictionary)

            // 1) Draw original page preserving vector content, embedded fonts, and selectable text.
            cgCtx.saveGState()
            if let cgPage = page.pageRef {
                cgCtx.drawPDFPage(cgPage)
            } else {
                page.draw(with: .mediaBox, to: cgCtx)
            }
            cgCtx.restoreGState()

            // 2) Overlay vector CoreText watermark centered in cropBox, compensated for page rotation.
            let rotation = PDFRotationMath.normalizeQuarterTurn(page.rotation)
            let watermarkAngle = (CGFloat(rotation) * .pi / 180.0) + (.pi / 4.0)
            let fontSize = max(18.0, min(cropBox.width, cropBox.height) * 0.08)
            let ctFont = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
            let color = CGColor(red: 0.14, green: 0.38, blue: 0.92, alpha: clampedAlpha)
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): ctFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
            ]
            let attrStr = NSAttributedString(string: trimmed, attributes: attrs)
            let line = CTLineCreateWithAttributedString(attrStr)
            let lineBounds = CTLineGetBoundsWithOptions(line, [])

            cgCtx.saveGState()
            cgCtx.clip(to: cropBox)
            cgCtx.translateBy(x: cropBox.midX, y: cropBox.midY)
            cgCtx.rotate(by: watermarkAngle)
            cgCtx.textMatrix = .identity
            cgCtx.textPosition = CGPoint(x: -lineBounds.width / 2.0, y: -lineBounds.height / 2.0)
            CTLineDraw(line, cgCtx)
            cgCtx.restoreGState()

            cgCtx.endPDFPage()
            writtenSourceIndices.append(i)
        }

        cgCtx.closePDF()

        if cancellation?.isCancelled == true {
            return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
        }

        guard !writtenSourceIndices.isEmpty,
              let outDoc = PDFDocument(data: pdfData as Data) else {
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: totalPages, failures: failures, error: .noPagesProduced)
        }

        // Restore page rotation, cropBox, and link annotations from source pages.
        for (outIdx, srcIdx) in writtenSourceIndices.enumerated() {
            guard let srcPage = src.page(at: srcIdx), let outPage = outDoc.page(at: outIdx) else { continue }
            outPage.rotation = PDFRotationMath.normalizeQuarterTurn(srcPage.rotation)
            let srcCrop = srcPage.bounds(for: .cropBox)
            if srcCrop.width > 0 && srcCrop.height > 0 {
                outPage.setBounds(srcCrop, for: .cropBox)
            }
            for annotation in srcPage.annotations {
                if let linkURL = annotation.url {
                    let linkCopy = PDFAnnotation(bounds: annotation.bounds, forType: .link, withProperties: nil)
                    linkCopy.url = linkURL
                    outPage.addAnnotation(linkCopy)
                } else if let copied = annotation.copy() as? PDFAnnotation {
                    if let action = annotation.action, copied.action == nil {
                        copied.action = action
                    }
                    outPage.addAnnotation(copied)
                }
            }
        }

        let encOpts = preservedEncryptionOptions(for: src, password: password)
        switch atomicWritePDF(outDoc, to: outputURL, expectedPageCount: outDoc.pageCount, options: encOpts, unlockPassword: password) {
        case .failure(let err):
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: totalPages, failures: failures, error: err)
        case .success(let outBytes):
            progress?(PDFOperationProgress(completedUnits: totalPages, totalUnits: totalPages))
            return PDFDetailedOutcome(
                status: failures.isEmpty ? .completed : .partial,
                outputURL: outputURL,
                originalBytes: origBytes,
                outputBytes: outBytes,
                pageCount: outDoc.pageCount,
                expectedPageCount: totalPages,
                failures: failures
            )
        }
    }

    // MARK: - PNG Export (Honest Failures + Cancel Cleanup + Rotation/CropBox Aware)

    public func exportPagesToPNG(inputURL: URL, outputDirectory: URL, dpi: CGFloat = 144) -> [URL] {
        let detailed = exportPagesToPNGDetailed(inputURL: inputURL, outputDirectory: outputDirectory, dpi: dpi)
        return detailed.outputURLs
    }

    public func exportPagesToPNGDetailed(
        inputURL: URL,
        outputDirectory: URL,
        dpi: CGFloat = 144,
        password: String? = nil,
        cancellation: PDFCancellationToken? = nil,
        progress: (@Sendable (PDFOperationProgress) -> Void)? = nil
    ) -> PDFDetailedOutcome {
        if let token = cancellation { registerCancellationToken(token) }
        defer { if let token = cancellation { unregisterCancellationToken(token) } }

        let src: PDFDocument
        switch openDocument(url: inputURL, password: password) {
        case .failure(let err):
            return PDFDetailedOutcome(status: .failed, error: err)
        case .success(let doc):
            src = doc
        }

        let dirExistedBefore = FileManager.default.fileExists(atPath: outputDirectory.path)
        do {
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        } catch {
            return PDFDetailedOutcome(status: .failed, error: .writeFailed(outputDirectory.lastPathComponent))
        }

        let totalPages = src.pageCount
        let scale = dpi / 72.0
        var written: [URL] = []
        var failures: [PDFItemFailure] = []
        var totalOutBytes: Int64 = 0

        func cleanupWrittenFiles() {
            for url in written {
                try? FileManager.default.removeItem(at: url)
            }
            if !dirExistedBefore {
                if let contents = try? FileManager.default.contentsOfDirectory(atPath: outputDirectory.path), contents.isEmpty {
                    try? FileManager.default.removeItem(at: outputDirectory)
                }
            }
        }

        for i in 0..<totalPages {
            if cancellation?.isCancelled == true {
                cleanupWrittenFiles()
                return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
            }
            progress?(PDFOperationProgress(completedUnits: i, totalUnits: totalPages, currentPage: i + 1))

            guard let page = src.page(at: i) else {
                failures.append(PDFItemFailure(fileName: inputURL.lastPathComponent, pageNumber: i + 1, reason: "page_missing"))
                continue
            }
            guard let rendered = renderPageRespectingCropAndRotation(page: page, scale: scale) else {
                failures.append(PDFItemFailure(fileName: inputURL.lastPathComponent, pageNumber: i + 1, reason: "render_failed"))
                continue
            }

            let outURL = outputDirectory.appendingPathComponent("page_\(i + 1).png")
            let tmpURL = outputDirectory.appendingPathComponent(".modiv_png_\(UUID().uuidString).tmp.png")
            defer { try? FileManager.default.removeItem(at: tmpURL) }

            guard let dest = CGImageDestinationCreateWithURL(tmpURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                failures.append(PDFItemFailure(fileName: inputURL.lastPathComponent, pageNumber: i + 1, reason: "png_encode_failed"))
                continue
            }
            CGImageDestinationAddImage(dest, rendered.image, nil)
            guard CGImageDestinationFinalize(dest) else {
                failures.append(PDFItemFailure(fileName: inputURL.lastPathComponent, pageNumber: i + 1, reason: "png_write_failed"))
                continue
            }

            switch promoteTempFile(tmpURL, to: outURL) {
            case .failure:
                failures.append(PDFItemFailure(fileName: inputURL.lastPathComponent, pageNumber: i + 1, reason: "png_move_failed"))
            case .success(let bytes):
                totalOutBytes += bytes
                written.append(outURL)
            }
        }

        if cancellation?.isCancelled == true {
            cleanupWrittenFiles()
            return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
        }

        progress?(PDFOperationProgress(completedUnits: totalPages, totalUnits: totalPages))

        guard !written.isEmpty else {
            return PDFDetailedOutcome(status: .failed, expectedPageCount: totalPages, failures: failures, error: .noPagesProduced)
        }

        return PDFDetailedOutcome(
            status: failures.isEmpty ? .completed : .partial,
            outputURL: outputDirectory,
            outputURLs: written,
            originalBytes: fileByteSize(inputURL),
            outputBytes: totalOutBytes,
            pageCount: written.count,
            expectedPageCount: totalPages,
            failures: failures
        )
    }

    // MARK: - Text Extraction & Vision OCR (With 20-Page Truncation Disclosure)

    public func extractAllText(inputURL: URL, password: String? = nil) -> String {
        switch openDocument(url: inputURL, password: password) {
        case .failure: return ""
        case .success(let doc): return doc.string ?? ""
        }
    }

    /// Legacy wrapper preserving API compatibility.
    public func extractTextWithVisionOCR(inputURL: URL, maxPages: Int = 20) -> (text: String, usedOCR: Bool) {
        let res = extractTextWithVisionOCRDetailed(inputURL: inputURL, maxPages: maxPages)
        return (res.text, res.usedOCR)
    }

    public func extractTextWithVisionOCRDetailed(
        inputURL: URL,
        maxPages: Int = 20,
        password: String? = nil,
        cancellation: PDFCancellationToken? = nil,
        progress: (@Sendable (PDFOperationProgress) -> Void)? = nil
    ) -> PDFOCROutcome {
        if let token = cancellation { registerCancellationToken(token) }
        defer { if let token = cancellation { unregisterCancellationToken(token) } }

        let doc: PDFDocument
        switch openDocument(url: inputURL, password: password) {
        case .failure(let err):
            return PDFOCROutcome(
                status: .failed,
                text: "",
                usedOCR: false,
                totalPages: 0,
                processedPages: 0,
                maxPageLimit: maxPages,
                truncatedByLimit: false,
                error: err
            )
        case .success(let opened):
            doc = opened
        }

        let totalPages = doc.pageCount
        let direct = (doc.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !direct.isEmpty {
            progress?(PDFOperationProgress(completedUnits: totalPages, totalUnits: totalPages))
            return PDFOCROutcome(
                status: .completed,
                text: direct,
                usedOCR: false,
                totalPages: totalPages,
                processedPages: totalPages,
                maxPageLimit: maxPages,
                truncatedByLimit: false
            )
        }

        let limit = min(totalPages, max(1, maxPages))
        let truncated = totalPages > limit
        var pagesText: [String] = []
        var failedPages: [Int] = []
        let scale: CGFloat = 2.0

        for i in 0..<limit {
            if cancellation?.isCancelled == true {
                return PDFOCROutcome(
                    status: .cancelled,
                    text: "",
                    usedOCR: true,
                    totalPages: totalPages,
                    processedPages: i,
                    maxPageLimit: maxPages,
                    truncatedByLimit: truncated,
                    failedPages: failedPages,
                    error: .cancelled
                )
            }
            progress?(PDFOperationProgress(completedUnits: i, totalUnits: limit, currentPage: i + 1))

            guard let page = doc.page(at: i),
                  let rendered = renderPageRespectingCropAndRotation(page: page, scale: scale) else {
                failedPages.append(i + 1)
                continue
            }

            let req = OCRTextRecognition.makeRequest()
            let handler = VNImageRequestHandler(cgImage: rendered.image, options: [:])
            do {
                try handler.perform([req])
                if let obs = req.results {
                    let pageLines = obs.compactMap { $0.topCandidates(1).first?.string }
                    if !pageLines.isEmpty {
                        pagesText.append(pageLines.joined(separator: "\n"))
                    }
                }
            } catch {
                failedPages.append(i + 1)
            }
        }

        progress?(PDFOperationProgress(completedUnits: limit, totalUnits: limit))
        let status: PDFOperationStatus = failedPages.isEmpty ? .completed : .partial
        return PDFOCROutcome(
            status: status,
            text: pagesText.joined(separator: "\n\n"),
            usedOCR: true,
            totalPages: totalPages,
            processedPages: limit,
            maxPageLimit: maxPages,
            truncatedByLimit: truncated,
            failedPages: failedPages
        )
    }

    // MARK: - Password Protection (Atomic Write + Verification)

    public func protectPDF(inputURL: URL, outputURL: URL, password: String) -> Bool {
        let res = protectPDFDetailed(inputURL: inputURL, outputURL: outputURL, newPassword: password)
        return res.status == .completed
    }

    public func protectPDFDetailed(
        inputURL: URL,
        outputURL: URL,
        newPassword: String,
        existingPassword: String? = nil
    ) -> PDFDetailedOutcome {
        guard !newPassword.isEmpty else {
            return PDFDetailedOutcome(status: .failed, error: .emptyPassword)
        }
        let doc: PDFDocument
        switch openDocument(url: inputURL, password: existingPassword) {
        case .failure(let err):
            return PDFDetailedOutcome(status: .failed, error: err)
        case .success(let opened):
            doc = opened
        }

        let origBytes = fileByteSize(inputURL)
        let opts: [PDFDocumentWriteOption: Any] = [
            .userPasswordOption: newPassword,
            .ownerPasswordOption: newPassword
        ]
        switch atomicWritePDF(doc, to: outputURL, expectedPageCount: doc.pageCount, options: opts, unlockPassword: newPassword) {
        case .failure(let err):
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: doc.pageCount, error: err)
        case .success(let outBytes):
            return PDFDetailedOutcome(
                status: .completed,
                outputURL: outputURL,
                originalBytes: origBytes,
                outputBytes: outBytes,
                pageCount: doc.pageCount,
                expectedPageCount: doc.pageCount
            )
        }
    }

    // MARK: - Permanent Redaction (Rasterize Target Pages, Burn Opaque Mask, Strip Metadata/Annotations)

    public func redactPDFDetailed(
        inputURL: URL,
        outputURL: URL,
        regions: [PDFRedactionRegion],
        options: PDFRedactionOptions = PDFRedactionOptions(),
        password: String? = nil,
        cancellation: PDFCancellationToken? = nil,
        progress: (@Sendable (PDFOperationProgress) -> Void)? = nil
    ) -> PDFDetailedOutcome {
        if let token = cancellation { registerCancellationToken(token) }
        defer { if let token = cancellation { unregisterCancellationToken(token) } }

        if inputURL.standardizedFileURL == outputURL.standardizedFileURL {
            return PDFDetailedOutcome(status: .failed, error: .outputMatchesInput)
        }

        let validRegions = regions.filter { $0.normalizedRect.width > 0 && $0.normalizedRect.height > 0 }
        guard !validRegions.isEmpty else {
            return PDFDetailedOutcome(status: .failed, error: .noRedactionRegions)
        }

        let src: PDFDocument
        switch openDocument(url: inputURL, password: password) {
        case .failure(let err):
            return PDFDetailedOutcome(status: .failed, error: err)
        case .success(let doc):
            src = doc
        }

        let regionsByPage = Dictionary(grouping: validRegions, by: \.pageIndex)
        let origBytes = fileByteSize(inputURL)
        let totalPages = src.pageCount
        let scale = options.rasterDPI / 72.0
        let outDoc = PDFDocument()
        var failures: [PDFItemFailure] = []

        for i in 0..<totalPages {
            if cancellation?.isCancelled == true {
                return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
            }
            progress?(PDFOperationProgress(completedUnits: i, totalUnits: totalPages, currentPage: i + 1))

            guard let srcPage = src.page(at: i) else {
                failures.append(PDFItemFailure(fileName: inputURL.lastPathComponent, pageNumber: i + 1, reason: "page_missing"))
                continue
            }

            if let pageRegions = regionsByPage[i], !pageRegions.isEmpty {
                guard let rendered = renderPageRespectingCropAndRotation(page: srcPage, scale: scale),
                      let maskedImage = burnOpaqueRedactions(
                          into: rendered.image,
                          normalizedRegions: pageRegions.map(\.normalizedRect)
                      ),
                      let newPage = makeRasterPDFPage(from: maskedImage, displayPoints: rendered.displayPoints) else {
                    failures.append(PDFItemFailure(fileName: inputURL.lastPathComponent, pageNumber: i + 1, reason: "redaction_render_failed"))
                    continue
                }
                outDoc.insert(newPage, at: outDoc.pageCount)
            } else if let copied = srcPage.copy() as? PDFPage {
                if options.stripAnnotations {
                    for annotation in copied.annotations {
                        copied.removeAnnotation(annotation)
                    }
                }
                outDoc.insert(copied, at: outDoc.pageCount)
            } else {
                failures.append(PDFItemFailure(fileName: inputURL.lastPathComponent, pageNumber: i + 1, reason: "page_copy_failed"))
            }
        }

        if cancellation?.isCancelled == true {
            return PDFDetailedOutcome(status: .cancelled, error: .cancelled)
        }

        guard outDoc.pageCount > 0 else {
            return PDFDetailedOutcome(
                status: .failed,
                originalBytes: origBytes,
                expectedPageCount: totalPages,
                failures: failures,
                error: .noPagesProduced
            )
        }

        // Policy: strip document-level metadata by default to prevent leaks via Title/Author/Keywords.
        if options.stripMetadata {
            outDoc.documentAttributes = [:]
        } else if let attrs = src.documentAttributes {
            outDoc.documentAttributes = attrs
        }

        let encOpts = preservedEncryptionOptions(for: src, password: password)
        switch atomicWritePDF(outDoc, to: outputURL, expectedPageCount: outDoc.pageCount, options: encOpts, unlockPassword: password) {
        case .failure(let err):
            return PDFDetailedOutcome(status: .failed, originalBytes: origBytes, expectedPageCount: totalPages, failures: failures, error: err)
        case .success(let outBytes):
            progress?(PDFOperationProgress(completedUnits: totalPages, totalUnits: totalPages))
            return PDFDetailedOutcome(
                status: failures.isEmpty ? .completed : .partial,
                outputURL: outputURL,
                originalBytes: origBytes,
                outputBytes: outBytes,
                pageCount: outDoc.pageCount,
                expectedPageCount: totalPages,
                failures: failures
            )
        }
    }

    // MARK: - Lazy On-Demand Thumbnail Rendering

    public func thumbnail(
        for url: URL,
        pageIndex: Int,
        rotationOverride: Int? = nil,
        maxDimension: CGFloat = 180,
        password: String? = nil
    ) -> NSImage? {
        guard pageIndex >= 0 else { return nil }
        let dimInt = max(48, Int(maxDimension.rounded()))

        if let rot = rotationOverride {
            let key = PDFThumbnailCacheKey(path: url.path, pageIndex: pageIndex, rotation: rot, maxDimension: dimInt)
            if let cached = thumbnailCache.value(for: key) {
                return cached
            }
        }

        guard case .success(let doc) = openDocument(url: url, password: password),
              pageIndex < doc.pageCount,
              let page = doc.page(at: pageIndex) else {
            return nil
        }

        let effectiveRot = PDFRotationMath.normalizeQuarterTurn(rotationOverride ?? page.rotation)
        let key = PDFThumbnailCacheKey(path: url.path, pageIndex: pageIndex, rotation: effectiveRot, maxDimension: dimInt)
        if let cached = thumbnailCache.value(for: key) {
            return cached
        }

        let cropBox = page.bounds(for: .cropBox)
        let isSwapped = (effectiveRot == 90 || effectiveRot == 270)
        let displayW = max(1, isSwapped ? cropBox.height : cropBox.width)
        let displayH = max(1, isSwapped ? cropBox.width : cropBox.height)
        let scale = min(CGFloat(dimInt) / max(displayW, displayH), 2.0)

        let renderPage: PDFPage
        if effectiveRot != PDFRotationMath.normalizeQuarterTurn(page.rotation),
           let copy = page.copy() as? PDFPage {
            copy.rotation = effectiveRot
            renderPage = copy
        } else {
            renderPage = page
        }

        guard let rendered = renderPageRespectingCropAndRotation(page: renderPage, scale: max(0.25, scale)) else {
            return nil
        }
        let img = NSImage(cgImage: rendered.image, size: NSSize(width: displayW * scale, height: displayH * scale))
        thumbnailCache.insert(img, for: key)
        return img
    }

    // MARK: - Memory & Headless Command Bus

    public func estimatedMemoryBytes() -> UInt64 {
        let base: UInt64 = 16 * 1024
        let thumbEstimate = UInt64(thumbnailCache.count) * 48 * 1024
        return base + thumbEstimate
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "pdfstudio.status":
            return [
                "ok": true,
                "engine": "PDFKit+CoreGraphics+Quartz",
                "active": isModuleActive,
                "cachedThumbnails": cachedThumbnailCount
            ]
        case "pdfstudio.inspect":
            guard let path = arguments["path"], !path.isEmpty else {
                return ["ok": false, "error": "missing_path"]
            }
            let url = URL(fileURLWithPath: path)
            guard let info = inspect(url: url) else {
                return ["ok": false, "error": "unreadable_pdf"]
            }
            return [
                "ok": true,
                "fileName": info.fileName,
                "pageCount": info.pageCount,
                "byteSize": info.byteSize,
                "isEncrypted": info.isEncrypted,
                "isLocked": info.isLocked
            ]
        case "pdfstudio.cancel":
            cancelActiveOperations()
            return ["ok": true]
        default:
            return ["ok": false, "error": "unknown_pdfstudio_command", "command": command]
        }
    }

    public func containsEncryptedDocument(urls: [URL]) -> Bool {
        urls.contains { url in
            guard let doc = PDFDocument(url: url) else { return false }
            return doc.isEncrypted || doc.isLocked
        }
    }

    public func isRestrictionOnlyEncryptedDocument(url: URL) -> Bool {
        guard let doc = PDFDocument(url: url) else { return false }
        return doc.isEncrypted && !doc.isLocked
    }

    public func willStripEncryptionOrRestrictions(
        urls: [URL],
        operation: PDFUnencryptedOutputOperation,
        password: String? = nil
    ) -> Bool {
        let hasPassword = !(password?.isEmpty ?? true)
        switch operation {
        case .merge, .exportPNG:
            return hasPassword || containsEncryptedDocument(urls: urls)
        case .compressPreserveText:
            return false
        case .extractPages, .watermark, .organizePages, .compressRasterize, .redact, .fillForm:
            if hasPassword { return false }
            return urls.contains { isRestrictionOnlyEncryptedDocument(url: $0) }
        }
    }

    // MARK: - Private Helpers

    func preservedEncryptionOptions(for src: PDFDocument, password: String?) -> [PDFDocumentWriteOption: Any] {
        guard src.isEncrypted, let pw = password, !pw.isEmpty else { return [:] }
        return [
            .ownerPasswordOption: pw,
            .userPasswordOption: pw
        ]
    }

    private func verifyWrittenPDF(
        at url: URL,
        expectedPageCount: Int,
        expectsLocked: Bool,
        unlockPassword: String?
    ) -> Bool {
        guard expectedPageCount > 0, let reopened = PDFDocument(url: url) else {
            return false
        }
        if expectsLocked {
            guard reopened.isLocked, let pw = unlockPassword, !pw.isEmpty else {
                return false
            }
            guard reopened.unlock(withPassword: pw) else {
                return false
            }
        } else if reopened.isLocked, let pw = unlockPassword, !pw.isEmpty {
            guard reopened.unlock(withPassword: pw) else {
                return false
            }
        }
        return reopened.pageCount == expectedPageCount
    }

    func openDocument(url: URL, password: String?) -> Result<PDFDocument, PDFStudioError> {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .failure(.fileNotFound(url.lastPathComponent))
        }
        guard let doc = PDFDocument(url: url) else {
            return .failure(.unreadableDocument(url.lastPathComponent))
        }
        if doc.isLocked {
            guard let pw = password, !pw.isEmpty else {
                return .failure(.passwordRequired(url.lastPathComponent))
            }
            guard doc.unlock(withPassword: pw) else {
                return .failure(.wrongPassword(url.lastPathComponent))
            }
        }
        guard doc.pageCount > 0 else {
            return .failure(.emptyDocument(url.lastPathComponent))
        }
        return .success(doc)
    }

    private func renderPageRespectingCropAndRotation(
        page: PDFPage,
        scale: CGFloat
    ) -> (image: CGImage, displayPoints: CGSize)? {
        var cropBox = page.bounds(for: .cropBox)
        if cropBox.width <= 0 || cropBox.height <= 0 {
            cropBox = page.bounds(for: .mediaBox)
        }
        guard cropBox.width > 0 && cropBox.height > 0 else { return nil }

        let rot = PDFRotationMath.normalizeQuarterTurn(page.rotation)
        let isSwapped = (rot == 90 || rot == 270)
        let displayPoints = CGSize(
            width: isSwapped ? cropBox.height : cropBox.width,
            height: isSwapped ? cropBox.width : cropBox.height
        )

        let pxW = max(64, Int((displayPoints.width * scale).rounded()))
        let pxH = max(64, Int((displayPoints.height * scale).rounded()))

        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: pxW, height: pxH))
        ctx.scaleBy(x: scale, y: scale)
        if let cgPage = page.pageRef {
            ctx.concatenate(page.transform(for: .cropBox))
            ctx.drawPDFPage(cgPage)
        } else {
            page.draw(with: .cropBox, to: ctx)
        }

        guard let cgImg = ctx.makeImage() else { return nil }
        return (cgImg, displayPoints)
    }

    private func burnOpaqueRedactions(into image: CGImage, normalizedRegions: [CGRect]) -> CGImage? {
        let pxW = image.width
        let pxH = image.height
        guard pxW > 0, pxH > 0,
              let ctx = CGContext(
                  data: nil,
                  width: pxW,
                  height: pxH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: pxW, height: pxH))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        for normRect in normalizedRegions {
            let rect = PDFRedactionGeometry.pixelRect(
                fromNormalizedTopLeft: normRect,
                imageWidth: pxW,
                imageHeight: pxH
            )
            if rect.width > 0 && rect.height > 0 {
                ctx.fill(rect)
            }
        }
        return ctx.makeImage()
    }

    private func makeRasterPDFPage(from image: CGImage, displayPoints: CGSize) -> PDFPage? {
        let pngData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(pngData, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest),
              let nsImage = NSImage(data: pngData as Data),
              let page = PDFPage(image: nsImage) else {
            return nil
        }
        page.rotation = 0
        page.setBounds(CGRect(origin: .zero, size: displayPoints), for: .mediaBox)
        page.setBounds(CGRect(origin: .zero, size: displayPoints), for: .cropBox)
        return page
    }

    private func makeTempURL(near targetURL: URL) -> URL {
        let dir = targetURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(".modiv_pdf_\(UUID().uuidString).tmp.pdf")
    }

    func atomicWritePDF(
        _ document: PDFDocument,
        to outputURL: URL,
        expectedPageCount: Int,
        options: [PDFDocumentWriteOption: Any] = [:],
        unlockPassword: String? = nil,
        finalize: ((URL) -> Bool)? = nil,
        verifyContent: ((PDFDocument) -> Bool)? = nil
    ) -> Result<Int64, PDFStudioError> {
        let tempURL = makeTempURL(near: outputURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        guard document.write(to: tempURL, withOptions: options) else {
            return .failure(.writeFailed(outputURL.lastPathComponent))
        }
        if let finalize, !finalize(tempURL) {
            return .failure(.writeFailed(outputURL.lastPathComponent))
        }

        let expectsLocked = options[.userPasswordOption] != nil
        guard verifyWrittenPDF(
            at: tempURL,
            expectedPageCount: expectedPageCount,
            expectsLocked: expectsLocked,
            unlockPassword: unlockPassword
        ) else {
            return .failure(.verificationFailed(expectedPages: expectedPageCount, actualPages: PDFDocument(url: tempURL)?.pageCount ?? 0))
        }

        if let verifyContent {
            guard let reopened = PDFDocument(url: tempURL),
                  !reopened.isLocked || reopened.unlock(withPassword: unlockPassword ?? ""),
                  verifyContent(reopened) else {
                return .failure(.verificationFailed(expectedPages: expectedPageCount, actualPages: expectedPageCount))
            }
        }

        return promoteTempFile(tempURL, to: outputURL)
    }

    private func promoteTempFile(_ tempURL: URL, to destinationURL: URL) -> Result<Int64, PDFStudioError> {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destinationURL.path) {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: destinationURL)
            }
            return .success(fileByteSize(destinationURL))
        } catch {
            return .failure(.writeFailed(destinationURL.lastPathComponent))
        }
    }

    func fileByteSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    private func failureReasonKey(_ error: PDFStudioError) -> String {
        switch error {
        case .fileNotFound: return "file_not_found"
        case .unreadableDocument: return "unreadable_document"
        case .passwordRequired: return "password_required"
        case .wrongPassword: return "wrong_password"
        case .emptyDocument: return "empty_document"
        case .invalidPageRange: return "invalid_page_range"
        case .emptyWatermarkText: return "empty_watermark"
        case .emptyPassword: return "empty_password"
        case .noRedactionRegions: return "no_redaction_regions"
        case .noFormChanges: return "no_form_changes"
        case .outputMatchesInput: return "output_matches_input"
        case .noPagesProduced: return "no_pages_produced"
        case .writeFailed: return "write_failed"
        case .verificationFailed: return "verification_failed"
        case .cancelled: return "cancelled"
        }
    }
}
