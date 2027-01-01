import AppKit
import AVFoundation
import CoreGraphics
import CoreServices
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

public enum MediaFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case png
    case jpeg
    case heic
    case pdf
    case gif

    public var id: String { rawValue }

    public var utTypeIdentifier: String {
        switch self {
        case .png: return UTType.png.identifier
        case .jpeg: return UTType.jpeg.identifier
        case .heic: return UTType.heic.identifier
        case .pdf: return UTType.pdf.identifier
        case .gif: return UTType.gif.identifier
        }
    }

    public var fileExtension: String { rawValue }

    public static func detect(from data: Data, fileExtension ext: String? = nil) -> MediaFormat {
        if let ext = ext?.lowercased() {
            switch ext {
            case "jpg", "jpeg": return .jpeg
            case "heic", "heif": return .heic
            case "pdf": return .pdf
            case "gif": return .gif
            case "png": return .png
            default: break
            }
        }
        if data.count >= 4 {
            let bytes = [UInt8](data.prefix(12))
            if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return .png }
            if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return .jpeg }
            if bytes.starts(with: [0x25, 0x50, 0x44, 0x46]) { return .pdf }
            if bytes.starts(with: [0x47, 0x49, 0x46, 0x38]) { return .gif }
            if data.count >= 12,
               bytes[4] == 0x66, bytes[5] == 0x74, bytes[6] == 0x79, bytes[7] == 0x70 {
                return .heic
            }
        }
        return .png
    }
}

public enum OptimizationPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case lossless
    case balanced
    case compact

    public var id: String { rawValue }

    public var lossyQuality: Double {
        switch self {
        case .lossless: return 0.94
        case .balanced: return 0.78
        case .compact: return 0.58
        }
    }

    public var pdfDPI: CGFloat {
        switch self {
        case .lossless: return 144
        case .balanced: return 110
        case .compact: return 84
        }
    }
}

public struct OptimizationRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let sourceName: String
    public let format: MediaFormat
    public let originalBytes: Int
    public let optimizedBytes: Int
    public let savedBytes: Int
    public let savingsPercent: Double
    public let originalBackupPath: String?
    public let outputPath: String?
    public var restored: Bool
    public let origin: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        sourceName: String,
        format: MediaFormat,
        originalBytes: Int,
        optimizedBytes: Int,
        originalBackupPath: String? = nil,
        outputPath: String? = nil,
        restored: Bool = false,
        origin: String = "manual"
    ) {
        self.id = id
        self.timestamp = timestamp
        self.sourceName = sourceName
        self.format = format
        self.originalBytes = max(0, originalBytes)
        self.optimizedBytes = max(0, optimizedBytes)
        self.savedBytes = max(0, originalBytes - optimizedBytes)
        self.savingsPercent = originalBytes > 0
            ? max(0, Double(originalBytes - optimizedBytes) / Double(originalBytes) * 100.0)
            : 0
        self.originalBackupPath = originalBackupPath
        self.outputPath = outputPath
        self.restored = restored
        self.origin = origin
    }

    private enum CodingKeys: String, CodingKey {
        case id, timestamp, sourceName, format, originalBytes, optimizedBytes, savedBytes, savingsPercent, originalBackupPath, outputPath, restored, origin
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.timestamp = try c.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date(timeIntervalSince1970: 0)
        self.sourceName = try c.decode(String.self, forKey: .sourceName)
        self.format = try c.decode(MediaFormat.self, forKey: .format)
        let orig = max(0, try c.decodeIfPresent(Int.self, forKey: .originalBytes) ?? 0)
        let opt = max(0, try c.decodeIfPresent(Int.self, forKey: .optimizedBytes) ?? 0)
        self.originalBytes = orig
        self.optimizedBytes = opt
        self.savedBytes = try c.decodeIfPresent(Int.self, forKey: .savedBytes) ?? max(0, orig - opt)
        self.savingsPercent = try c.decodeIfPresent(Double.self, forKey: .savingsPercent) ?? (orig > 0 ? max(0, Double(orig - opt) / Double(orig) * 100.0) : 0)
        self.originalBackupPath = try c.decodeIfPresent(String.self, forKey: .originalBackupPath)
        self.outputPath = try c.decodeIfPresent(String.self, forKey: .outputPath)
        self.restored = try c.decodeIfPresent(Bool.self, forKey: .restored) ?? false
        self.origin = try c.decodeIfPresent(String.self, forKey: .origin) ?? "manual"
    }
}

public struct OptimizationStats: Codable, Sendable, Equatable {
    public let totalItems: Int
    public let totalOriginalBytes: Int64
    public let totalOptimizedBytes: Int64
    public let totalSavedBytes: Int64

    public var overallSavingsPercent: Double {
        guard totalOriginalBytes > 0 else { return 0 }
        return max(0, Double(totalSavedBytes) / Double(totalOriginalBytes) * 100.0)
    }

    public init(totalItems: Int, totalOriginalBytes: Int64, totalOptimizedBytes: Int64, totalSavedBytes: Int64) {
        self.totalItems = totalItems
        self.totalOriginalBytes = totalOriginalBytes
        self.totalOptimizedBytes = totalOptimizedBytes
        self.totalSavedBytes = totalSavedBytes
    }
}

public struct OptimizationResult: Sendable {
    public let data: Data
    public let format: MediaFormat
    public let originalBytes: Int
    public let optimizedBytes: Int
    public let savedBytes: Int
    public let savingsPercent: Double
    public let record: OptimizationRecord

    public init(data: Data, record: OptimizationRecord) {
        self.data = data
        self.format = record.format
        self.originalBytes = record.originalBytes
        self.optimizedBytes = record.optimizedBytes
        self.savedBytes = record.savedBytes
        self.savingsPercent = record.savingsPercent
        self.record = record
    }
}

/// ImageIO / PDFKit / AVAssetReader 기반 PNG·JPEG·HEIC·PDF·GIF 무손실·고효율 압축,
/// 클립보드·감시 폴더(FSEvents) 자동 최적화, 절감 바이트 통계 및 원본 1클릭 복원 브로커.
public final class MediaOptimizerBroker: @unchecked Sendable {
    public static let shared = MediaOptimizerBroker()

    private let lock = NSLock()
    private let workQueue = DispatchQueue(label: "app.ezbuilder.modiv.mediaopt", qos: .utility)
    private var records: [OptimizationRecord] = []

    // Clipboard monitor state
    private var clipboardJobID: UUID?
    private var lastClipboardChangeCount: Int = -1
    private var lastSelfClipboardChangeCount: Int = -1
    private var clipboardPreset: OptimizationPreset = .balanced
    private var clipboardBackupDir: URL?
    private var clipboardCallback: (@Sendable (OptimizationRecord) -> Void)?

    // FSEvents watch folder state
    private var fsStream: FSEventStreamRef?
    private var watchedFolderURL: URL?
    private var watchPreset: OptimizationPreset = .balanced
    private var watchBackupDir: URL?
    private var watchCallback: (@Sendable (OptimizationRecord) -> Void)?
    private var recentlyProcessedPaths: [String: Date] = [:]

    public init() {}

    deinit {
        stopClipboardMonitor()
        stopWatchingFolder()
    }

    // MARK: - Image Optimization (PNG / JPEG / HEIC)

    public func optimizeImageData(
        _ data: Data,
        targetFormat: MediaFormat? = nil,
        preset: OptimizationPreset = .balanced,
        stripMetadata: Bool = true,
        maxDimension: Int? = nil,
        sourceName: String = "Image",
        outputPath: String? = nil,
        backupDirectory: URL? = nil,
        origin: String = "manual"
    ) -> OptimizationResult? {
        guard !data.isEmpty,
              let src = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }

        let detected = MediaFormat.detect(from: data)
        let format = targetFormat ?? detected

        let cgImage: CGImage?
        if let maxDim = maxDimension, maxDim >= 64 {
            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDim
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary)
        } else {
            cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil)
        }

        guard let image = cgImage else { return nil }

        let encoded = encodeImage(image, format: format, preset: preset, stripMetadata: stripMetadata)
        let chosenData: Data
        let chosenFormat: MediaFormat
        if let encoded, targetFormat != nil || encoded.count < data.count {
            chosenData = encoded
            chosenFormat = format
        } else if targetFormat == nil && format == .png && preset != .lossless,
                  let heicFallback = encodeImage(image, format: .jpeg, preset: preset, stripMetadata: stripMetadata),
                  heicFallback.count < data.count {
            chosenData = heicFallback
            chosenFormat = .jpeg
        } else {
            chosenData = data
            chosenFormat = detected
        }

        let backupPath = saveOriginalBackup(data: data, ext: detected.fileExtension, backupDirectory: backupDirectory)
        let record = OptimizationRecord(
            sourceName: sourceName,
            format: chosenFormat,
            originalBytes: data.count,
            optimizedBytes: chosenData.count,
            originalBackupPath: backupPath,
            outputPath: outputPath,
            restored: false,
            origin: origin
        )
        appendRecord(record)
        return OptimizationResult(data: chosenData, record: record)
    }

    private func encodeImage(
        _ image: CGImage,
        format: MediaFormat,
        preset: OptimizationPreset,
        stripMetadata: Bool
    ) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, format.utTypeIdentifier as CFString, 1, nil) else {
            return nil
        }

        var options: [CFString: Any] = [:]
        switch format {
        case .jpeg, .heic:
            options[kCGImageDestinationLossyCompressionQuality] = preset.lossyQuality
        case .png:
            options[kCGImageDestinationOptimizeColorForSharing] = true
        case .pdf, .gif:
            break
        }
        if stripMetadata {
            options[kCGImageMetadataShouldExcludeGPS] = true
            options[kCGImagePropertyExifDictionary] = kCFNull
            options[kCGImagePropertyIPTCDictionary] = kCFNull
            options[kCGImagePropertyGPSDictionary] = kCFNull
            options[kCGImagePropertyTIFFDictionary] = kCFNull
        }

        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    // MARK: - PDF Optimization (PDFKit + ImageIO JPEG Recompression)

    public func optimizePDFData(
        _ data: Data,
        preset: OptimizationPreset = .balanced,
        sourceName: String = "Document.pdf",
        outputPath: String? = nil,
        backupDirectory: URL? = nil,
        origin: String = "manual"
    ) -> OptimizationResult? {
        guard let doc = PDFDocument(data: data), doc.pageCount > 0 else {
            return nil
        }

        let outData = NSMutableData()
        guard let consumer = CGDataConsumer(data: outData as CFMutableData) else { return nil }
        var mediaBox = doc.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let pdfCtx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return nil }

        let scale = max(1.0, preset.pdfDPI / 72.0)
        let maxPages = min(doc.pageCount, 80)

        for idx in 0..<maxPages {
            guard let page = doc.page(at: idx) else { continue }
            var box = page.bounds(for: .mediaBox)
            let pixW = max(1, Int((box.width * scale).rounded()))
            let pixH = max(1, Int((box.height * scale).rounded()))

            let rgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            if let rasterCtx = CGContext(
                data: nil,
                width: pixW,
                height: pixH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: rgb,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) {
                rasterCtx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
                rasterCtx.fill(CGRect(x: 0, y: 0, width: pixW, height: pixH))
                rasterCtx.scaleBy(x: scale, y: scale)
                page.draw(with: .mediaBox, to: rasterCtx)
                if let pageImg = rasterCtx.makeImage(),
                   let jpegData = encodeImage(pageImg, format: .jpeg, preset: preset, stripMetadata: true),
                   let provider = CGDataProvider(data: jpegData as CFData),
                   let recompressed = CGImage(
                    jpegDataProviderSource: provider,
                    decode: nil,
                    shouldInterpolate: true,
                    intent: .defaultIntent
                   ) {
                    pdfCtx.beginPage(mediaBox: &box)
                    pdfCtx.draw(recompressed, in: box)
                    pdfCtx.endPage()
                    continue
                }
            }
            pdfCtx.beginPage(mediaBox: &box)
            page.draw(with: .mediaBox, to: pdfCtx)
            pdfCtx.endPage()
        }
        pdfCtx.closePDF()

        let candidate = outData as Data
        let chosen = (!candidate.isEmpty && candidate.count < data.count) ? candidate : data
        let backupPath = saveOriginalBackup(data: data, ext: "pdf", backupDirectory: backupDirectory)
        let record = OptimizationRecord(
            sourceName: sourceName,
            format: .pdf,
            originalBytes: data.count,
            optimizedBytes: chosen.count,
            originalBackupPath: backupPath,
            outputPath: outputPath,
            restored: false,
            origin: origin
        )
        appendRecord(record)
        return OptimizationResult(data: chosen, record: record)
    }

    // MARK: - Animated GIF Encoding & Video -> GIF (AVAssetReader + ImageIO)

    public func createAnimatedGIF(from frames: [CGImage], frameDelay: Double = 0.08) -> Data? {
        guard !frames.isEmpty else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.gif.identifier as CFString, frames.count, nil) else {
            return nil
        }

        let fileProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: 0
            ]
        ]
        CGImageDestinationSetProperties(dest, fileProps as CFDictionary)

        let delay = max(0.02, frameDelay)
        let frameProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay,
                kCGImagePropertyGIFUnclampedDelayTime: delay
            ]
        ]

        for frame in frames {
            CGImageDestinationAddImage(dest, frame, frameProps as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    public func convertVideoToGIF(
        videoURL: URL,
        fps: Int = 12,
        maxWidth: Int = 720,
        maxDurationSeconds: Double = 12.0,
        outputURL: URL? = nil
    ) async -> OptimizationResult? {
        let originalBytes = (try? FileManager.default.attributesOfItem(atPath: videoURL.path)[.size] as? Int) ?? 0
        let asset = AVURLAsset(url: videoURL)
        guard let tracks = try? await asset.loadTracks(withMediaType: .video),
              let videoTrack = tracks.first else {
            return nil
        }

        let durationCM = (try? await asset.load(.duration)) ?? .zero
        let totalSec = min(maxDurationSeconds, max(0.1, CMTimeGetSeconds(durationCM)))
        let safeFPS = max(4, min(24, fps))
        let frameCount = max(1, min(180, Int((totalSec * Double(safeFPS)).rounded())))
        let step = totalSec / Double(frameCount)

        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        let trackOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: outputSettings)
        trackOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(trackOutput) else { return nil }
        reader.add(trackOutput)
        guard reader.startReading() else { return nil }

        var frames: [CGImage] = []
        var nextCaptureSec: Double = 0
        let ciCtx = CIContext(options: nil)

        while reader.status == .reading && frames.count < frameCount {
            guard let sampleBuffer = trackOutput.copyNextSampleBuffer() else { break }
            let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
            if pts + 0.001 < nextCaptureSec { continue }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }

            var ciImg = CIImage(cvPixelBuffer: pixelBuffer)
            let rawW = ciImg.extent.width
            if rawW > CGFloat(maxWidth) && rawW > 0 {
                let scale = CGFloat(maxWidth) / rawW
                ciImg = ciImg.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            }
            if let cg = ciCtx.createCGImage(ciImg, from: ciImg.extent) {
                frames.append(cg)
                nextCaptureSec += step
            }
        }
        reader.cancelReading()

        guard let gifData = createAnimatedGIF(from: frames, frameDelay: 1.0 / Double(safeFPS)) else {
            return nil
        }
        if let outputURL {
            try? gifData.write(to: outputURL, options: .atomic)
        }
        let record = OptimizationRecord(
            sourceName: videoURL.deletingPathExtension().lastPathComponent + ".gif",
            format: .gif,
            originalBytes: max(originalBytes, gifData.count),
            optimizedBytes: gifData.count,
            originalBackupPath: nil,
            outputPath: outputURL?.path,
            restored: false,
            origin: "video_gif"
        )
        appendRecord(record)
        return OptimizationResult(data: gifData, record: record)
    }

    // MARK: - File Optimization Entrypoint

    public func optimizeFile(
        at url: URL,
        preset: OptimizationPreset = .balanced,
        inPlace: Bool = true,
        backupDirectory: URL? = nil,
        origin: String = "manual"
    ) -> OptimizationResult? {
        guard let raw = try? Data(contentsOf: url), !raw.isEmpty else { return nil }
        let ext = url.pathExtension.lowercased()
        let detected = MediaFormat.detect(from: raw, fileExtension: ext)

        let result: OptimizationResult?
        switch detected {
        case .pdf:
            result = optimizePDFData(
                raw,
                preset: preset,
                sourceName: url.lastPathComponent,
                outputPath: inPlace ? url.path : nil,
                backupDirectory: backupDirectory,
                origin: origin
            )
        case .png, .jpeg, .heic:
            result = optimizeImageData(
                raw,
                targetFormat: detected,
                preset: preset,
                stripMetadata: true,
                sourceName: url.lastPathComponent,
                outputPath: inPlace ? url.path : nil,
                backupDirectory: backupDirectory,
                origin: origin
            )
        case .gif:
            return nil
        }

        if let res = result, inPlace, res.optimizedBytes < res.originalBytes {
            try? res.data.write(to: url, options: .atomic)
        }
        return result
    }

    // MARK: - Clipboard Auto-Optimization Monitor

    public func optimizeClipboardNow(
        preset: OptimizationPreset = .balanced,
        backupDirectory: URL? = nil,
        origin: String = "clipboard"
    ) -> OptimizationResult? {
        let pb = NSPasteboard.general
        let rawData: Data?
        let ext: String
        if let png = pb.data(forType: .png) {
            rawData = png
            ext = "png"
        } else if let tiff = pb.data(forType: .tiff) {
            rawData = tiff
            ext = "png"
        } else if let jpeg = pb.data(forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier)) {
            rawData = jpeg
            ext = "jpeg"
        } else {
            return nil
        }

        guard let data = rawData,
              let res = optimizeImageData(
                data,
                targetFormat: ext == "jpeg" ? .jpeg : .png,
                preset: preset,
                stripMetadata: true,
                sourceName: "Clipboard.\(ext)",
                backupDirectory: backupDirectory,
                origin: origin
              ) else {
            return nil
        }

        if res.optimizedBytes < res.originalBytes {
            pb.clearContents()
            let pbType: NSPasteboard.PasteboardType = (res.format == .png)
                ? .png
                : NSPasteboard.PasteboardType(res.format.utTypeIdentifier)
            pb.setData(res.data, forType: pbType)
            lock.lock()
            lastSelfClipboardChangeCount = pb.changeCount
            lastClipboardChangeCount = pb.changeCount
            lock.unlock()
        }
        return res
    }

    public func startClipboardMonitor(
        owner: String = "modiv.capture",
        preset: OptimizationPreset = .balanced,
        backupDirectory: URL? = nil,
        onOptimized: (@Sendable (OptimizationRecord) -> Void)? = nil
    ) {
        stopClipboardMonitor()
        lock.lock()
        clipboardPreset = preset
        clipboardBackupDir = backupDirectory
        clipboardCallback = onOptimized
        lastClipboardChangeCount = NSPasteboard.general.changeCount
        lock.unlock()

        let jobID = DemandDrivenScheduler.shared.register(
            owner: owner,
            tier: .foreground,
            interval: 1.2,
            tolerance: 0.4
        ) { [weak self] in
            self?.pollClipboardIfChanged()
        }
        lock.lock()
        clipboardJobID = jobID
        lock.unlock()
    }

    public func stopClipboardMonitor() {
        lock.lock()
        let id = clipboardJobID
        clipboardJobID = nil
        clipboardCallback = nil
        lock.unlock()
        if let id {
            DemandDrivenScheduler.shared.unregister(id: id)
        }
    }

    private func pollClipboardIfChanged() {
        let changeCount = NSPasteboard.general.changeCount
        lock.lock()
        let prev = lastClipboardChangeCount
        let selfCount = lastSelfClipboardChangeCount
        let preset = clipboardPreset
        let backupDir = clipboardBackupDir
        let cb = clipboardCallback
        if changeCount == prev || changeCount == selfCount {
            lock.unlock()
            return
        }
        lastClipboardChangeCount = changeCount
        lock.unlock()

        if let res = optimizeClipboardNow(preset: preset, backupDirectory: backupDir, origin: "clipboard") {
            cb?(res.record)
        }
    }

    // MARK: - FSEvents Watch Folder Auto-Optimization

    @discardableResult
    public func startWatchingFolder(
        _ folderURL: URL,
        preset: OptimizationPreset = .balanced,
        backupDirectory: URL? = nil,
        onOptimized: (@Sendable (OptimizationRecord) -> Void)? = nil
    ) -> Bool {
        stopWatchingFolder()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folderURL.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }

        lock.lock()
        watchedFolderURL = folderURL
        watchPreset = preset
        watchBackupDir = backupDirectory
        watchCallback = onOptimized
        lock.unlock()

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let paths = [folderURL.path] as CFArray
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
        )
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            Self.fsEventsCallback,
            &context,
            paths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.35,
            flags
        ) else {
            return false
        }

        FSEventStreamSetDispatchQueue(stream, workQueue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return false
        }

        lock.lock()
        fsStream = stream
        lock.unlock()
        return true
    }

    public func stopWatchingFolder() {
        lock.lock()
        let stream = fsStream
        fsStream = nil
        watchedFolderURL = nil
        watchCallback = nil
        recentlyProcessedPaths.removeAll()
        lock.unlock()

        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    public var isWatchingFolder: Bool {
        lock.lock()
        defer { lock.unlock() }
        return fsStream != nil
    }

    private static let fsEventsCallback: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
        guard let info, numEvents > 0 else { return }
        let broker = Unmanaged<MediaOptimizerBroker>.fromOpaque(info).takeUnretainedValue()
        let cfArray = unsafeBitCast(eventPaths, to: CFArray.self)
        let count = CFArrayGetCount(cfArray)
        var urls: [URL] = []
        for idx in 0..<count {
            if let raw = CFArrayGetValueAtIndex(cfArray, idx) {
                let path = unsafeBitCast(raw, to: CFString.self) as String
                urls.append(URL(fileURLWithPath: path))
            }
        }
        broker.handleWatchedFiles(urls)
    }

    private func handleWatchedFiles(_ urls: [URL]) {
        let allowed: Set<String> = ["png", "jpg", "jpeg", "heic", "pdf"]
        let now = Date()
        for url in urls {
            let ext = url.pathExtension.lowercased()
            guard allowed.contains(ext),
                  FileManager.default.fileExists(atPath: url.path) else { continue }

            lock.lock()
            if let prev = recentlyProcessedPaths[url.path], now.timeIntervalSince(prev) < 6.0 {
                lock.unlock()
                continue
            }
            recentlyProcessedPaths[url.path] = now
            let preset = watchPreset
            let backupDir = watchBackupDir
            let cb = watchCallback
            lock.unlock()

            if let res = optimizeFile(at: url, preset: preset, inPlace: true, backupDirectory: backupDir, origin: "watch_folder") {
                cb?(res.record)
            }
        }
    }

    // MARK: - 1-Click Original Restore & Stats

    @discardableResult
    public func restoreOriginal(recordID: UUID) -> Bool {
        lock.lock()
        guard let idx = records.firstIndex(where: { $0.id == recordID }),
              let backupPath = records[idx].originalBackupPath else {
            lock.unlock()
            return false
        }
        let targetPath = records[idx].outputPath
        let origin = records[idx].origin
        let format = records[idx].format
        lock.unlock()

        let backupURL = URL(fileURLWithPath: backupPath)
        guard let originalData = try? Data(contentsOf: backupURL), !originalData.isEmpty else {
            return false
        }

        if let targetPath, !targetPath.isEmpty {
            do {
                try originalData.write(to: URL(fileURLWithPath: targetPath), options: .atomic)
            } catch {
                return false
            }
        } else if origin == "clipboard" {
            let pb = NSPasteboard.general
            pb.clearContents()
            let pbType: NSPasteboard.PasteboardType = (format == .png)
                ? .png
                : NSPasteboard.PasteboardType(format.utTypeIdentifier)
            pb.setData(originalData, forType: pbType)
            lock.lock()
            lastSelfClipboardChangeCount = pb.changeCount
            lastClipboardChangeCount = pb.changeCount
            lock.unlock()
        }

        lock.lock()
        if let idx = records.firstIndex(where: { $0.id == recordID }) {
            records[idx].restored = true
        }
        lock.unlock()
        return true
    }

    public func recentRecords() -> [OptimizationRecord] {
        lock.lock()
        defer { lock.unlock() }
        return records
    }

    public func loadHistory(_ history: [OptimizationRecord]) {
        lock.lock()
        records = Array(history.prefix(64))
        lock.unlock()
    }

    public func clearHistory() {
        lock.lock()
        records.removeAll()
        lock.unlock()
    }

    public func statsSnapshot() -> OptimizationStats {
        lock.lock()
        let active = records.filter { !$0.restored }
        lock.unlock()
        let orig = active.reduce(Int64(0)) { $0 + Int64($1.originalBytes) }
        let opt = active.reduce(Int64(0)) { $0 + Int64($1.optimizedBytes) }
        let saved = active.reduce(Int64(0)) { $0 + Int64($1.savedBytes) }
        return OptimizationStats(
            totalItems: active.count,
            totalOriginalBytes: orig,
            totalOptimizedBytes: opt,
            totalSavedBytes: saved
        )
    }

    public func estimatedMemoryBytes() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return UInt64(records.count * 384 + recentlyProcessedPaths.count * 128)
    }

    private func appendRecord(_ record: OptimizationRecord) {
        lock.lock()
        records.insert(record, at: 0)
        if records.count > 64 {
            records = Array(records.prefix(64))
        }
        lock.unlock()
    }

    private func saveOriginalBackup(data: Data, ext: String, backupDirectory: URL?) -> String? {
        guard let backupDirectory else { return nil }
        do {
            try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
            let fileURL = backupDirectory.appendingPathComponent("orig-\(UUID().uuidString).\(ext)")
            try data.write(to: fileURL, options: .atomic)
            return fileURL.path
        } catch {
            return nil
        }
    }
}
