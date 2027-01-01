import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Vision

// MARK: - Limits & Read Results

public enum AutoFolderContentReaderLimits {
    public static let maxTextFileBytes: Int64 = 10 * 1024 * 1024
    public static let maxPDFFileBytes: Int64 = 50 * 1024 * 1024
    public static let maxPDFPages: Int = 20
    public static let maxImageFileBytes: Int64 = 25 * 1024 * 1024
    public static let maxCacheEntries: Int = 512
    public static let pdfOCRScale: CGFloat = 1.5
}

public enum AutoFolderContentReadResult: Sendable, Equatable {
    case text(String)
    case encrypted
    case unreadable
    case exceededLimit
    case unsupported
}

public struct AutoFolderContentCacheKey: Hashable, Sendable {
    public let canonicalPath: String
    public let modificationTimestamp: TimeInterval
    public let byteSize: Int64

    public init(canonicalPath: String, modificationTimestamp: TimeInterval, byteSize: Int64) {
        self.canonicalPath = canonicalPath
        self.modificationTimestamp = modificationTimestamp
        self.byteSize = byteSize
    }
}

// MARK: - AutoFolderContentReader (Text + PDF Layer + On-Device Vision OCR + mtime Cache)

public final class AutoFolderContentReader: @unchecked Sendable {
    public static let shared = AutoFolderContentReader()

    public static let textExtensions: Set<String> = [
        "txt", "md", "markdown", "csv", "tsv", "json", "xml",
        "html", "htm", "log", "yaml", "yml", "toml", "ini",
        "cfg", "conf", "swift", "py", "js", "ts", "css", "sql", "sh"
    ]

    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "heif", "tiff", "tif", "bmp", "gif"
    ]

    private let lock = NSLock()
    private var cache: [AutoFolderContentCacheKey: AutoFolderContentReadResult] = [:]
    private var cacheOrder: [AutoFolderContentCacheKey] = []
    private let maxCacheEntries: Int
    private let maxTextFileBytes: Int64
    private let maxPDFFileBytes: Int64
    private let maxPDFPages: Int
    private let maxImageFileBytes: Int64
    private let pdfOCRScale: CGFloat
    private let ocrImageHandler: @Sendable (CGImage) -> String?

    public init(
        maxTextFileBytes: Int64 = AutoFolderContentReaderLimits.maxTextFileBytes,
        maxPDFFileBytes: Int64 = AutoFolderContentReaderLimits.maxPDFFileBytes,
        maxPDFPages: Int = AutoFolderContentReaderLimits.maxPDFPages,
        maxImageFileBytes: Int64 = AutoFolderContentReaderLimits.maxImageFileBytes,
        maxCacheEntries: Int = AutoFolderContentReaderLimits.maxCacheEntries,
        pdfOCRScale: CGFloat = AutoFolderContentReaderLimits.pdfOCRScale,
        ocrImageHandler: @escaping @Sendable (CGImage) -> String? = AutoFolderContentReader.recognizeTextWithVision
    ) {
        self.maxTextFileBytes = maxTextFileBytes
        self.maxPDFFileBytes = maxPDFFileBytes
        self.maxPDFPages = max(1, maxPDFPages)
        self.maxImageFileBytes = maxImageFileBytes
        self.maxCacheEntries = max(1, maxCacheEntries)
        self.pdfOCRScale = max(0.5, pdfOCRScale)
        self.ocrImageHandler = ocrImageHandler
    }

    public func readContent(
        at url: URL,
        byteSize: Int64? = nil,
        modificationDate: Date? = nil
    ) -> AutoFolderContentReadResult {
        // URL은 resourceValues를 캐시하므로, 비우지 않으면 수정된 파일의 이전 mtime이 읽힌다.
        var freshURL = url
        freshURL.removeAllCachedResourceValues()
        let rv = try? freshURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let resolvedSize = byteSize ?? Int64(rv?.fileSize ?? 0)
        let resolvedModDate = modificationDate ?? rv?.contentModificationDate
        let canonical = AutoFolderPathGuard.canonicalPath(url.path)

        let cacheKey: AutoFolderContentCacheKey?
        if let modDate = resolvedModDate {
            cacheKey = AutoFolderContentCacheKey(
                canonicalPath: canonical,
                modificationTimestamp: modDate.timeIntervalSince1970,
                byteSize: resolvedSize
            )
        } else {
            cacheKey = nil
        }

        if let key = cacheKey {
            lock.lock()
            let hit = cache[key]
            lock.unlock()
            if let hit {
                return hit
            }
        }

        let ext = url.pathExtension.lowercased()
        let result: AutoFolderContentReadResult
        if Self.textExtensions.contains(ext) {
            result = readPlainText(at: url, byteSize: resolvedSize)
        } else if ext == "pdf" {
            result = readPDF(at: url, byteSize: resolvedSize)
        } else if Self.imageExtensions.contains(ext) {
            result = readImageOCR(at: url, byteSize: resolvedSize)
        } else {
            result = .unsupported
        }

        if let key = cacheKey {
            storeCache(result, for: key)
        }
        return result
    }

    public func clearCache() {
        lock.lock()
        cache.removeAll()
        cacheOrder.removeAll()
        lock.unlock()
    }

    public func cachedCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return cache.count
    }

    // MARK: - Private Readers

    private func storeCache(_ result: AutoFolderContentReadResult, for key: AutoFolderContentCacheKey) {
        lock.lock()
        defer { lock.unlock() }
        if cache[key] == nil {
            cacheOrder.append(key)
        }
        cache[key] = result
        while cacheOrder.count > maxCacheEntries {
            let evicted = cacheOrder.removeFirst()
            cache.removeValue(forKey: evicted)
        }
    }

    private func readPlainText(at url: URL, byteSize: Int64) -> AutoFolderContentReadResult {
        guard byteSize <= maxTextFileBytes else {
            return .exceededLimit
        }
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else {
            return .unreadable
        }
        guard Int64(data.count) <= maxTextFileBytes else {
            return .exceededLimit
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return .text(utf8)
        }
        if data.count >= 2 {
            let b0 = data[data.startIndex]
            let b1 = data[data.index(after: data.startIndex)]
            if (b0 == 0xFF && b1 == 0xFE) || (b0 == 0xFE && b1 == 0xFF),
               let utf16 = String(data: data, encoding: .utf16) {
                return .text(utf16)
            }
        }
        return .unreadable
    }

    private func readPDF(at url: URL, byteSize: Int64) -> AutoFolderContentReadResult {
        guard byteSize <= maxPDFFileBytes else {
            return .exceededLimit
        }
        guard let doc = PDFDocument(url: url) else {
            return .unreadable
        }
        if doc.isEncrypted || doc.isLocked {
            return .encrypted
        }

        let pageLimit = min(doc.pageCount, maxPDFPages)
        if pageLimit == 0 {
            return .text("")
        }

        var textChunks: [String] = []
        for idx in 0..<pageLimit {
            if let pageText = doc.page(at: idx)?.string {
                let trimmed = pageText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    textChunks.append(trimmed)
                }
            }
        }

        if !textChunks.isEmpty {
            return .text(textChunks.joined(separator: "\n"))
        }

        // No text layer present: fall back to on-device Vision OCR across rendered pages.
        var ocrChunks: [String] = []
        var anyPageProcessed = false
        for idx in 0..<pageLimit {
            guard let page = doc.page(at: idx),
                  let image = renderPDFPage(page, scale: pdfOCRScale) else {
                continue
            }
            if let recognized = ocrImageHandler(image) {
                anyPageProcessed = true
                let trimmed = recognized.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    ocrChunks.append(trimmed)
                }
            }
        }

        if !ocrChunks.isEmpty {
            return .text(ocrChunks.joined(separator: "\n"))
        }
        return anyPageProcessed ? .text("") : .unreadable
    }

    private func readImageOCR(at url: URL, byteSize: Int64) -> AutoFolderContentReadResult {
        guard byteSize <= maxImageFileBytes else {
            return .exceededLimit
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return .unreadable
        }
        guard let recognized = ocrImageHandler(image) else {
            return .unreadable
        }
        return .text(recognized)
    }

    private func renderPDFPage(_ page: PDFPage, scale: CGFloat) -> CGImage? {
        var cropBox = page.bounds(for: .cropBox)
        if cropBox.width <= 0 || cropBox.height <= 0 {
            cropBox = page.bounds(for: .mediaBox)
        }
        guard cropBox.width > 0 && cropBox.height > 0 else { return nil }

        let rot = PDFRotationMath.normalizeQuarterTurn(page.rotation)
        let isSwapped = (rot == 90 || rot == 270)
        let displayWidth = isSwapped ? cropBox.height : cropBox.width
        let displayHeight = isSwapped ? cropBox.width : cropBox.height

        let pxW = max(64, Int((displayWidth * scale).rounded()))
        let pxH = max(64, Int((displayHeight * scale).rounded()))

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
        return ctx.makeImage()
    }

    public static func recognizeTextWithVision(cgImage: CGImage) -> String? {
        let request = OCRTextRecognition.makeRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return OCRTextRecognition.joinWrappedLines(lines)
        } catch {
            return nil
        }
    }
}
