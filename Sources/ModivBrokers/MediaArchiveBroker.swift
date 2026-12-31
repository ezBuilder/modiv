import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox

public enum VideoTranscodePreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case hd720
    case medium
    case highest

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .hd720: return "mediaconv.preset.hd720"
        case .medium: return "mediaconv.preset.medium"
        case .highest: return "mediaconv.preset.highest"
        }
    }

    public var titleKo: String {
        switch self {
        case .hd720: return "HD 720p (균형)"
        case .medium: return "경량 웹 (Medium)"
        case .highest: return "원본 고화질"
        }
    }

    public var avPresetName: String {
        switch self {
        case .hd720: return AVAssetExportPreset1280x720
        case .medium: return AVAssetExportPresetMediumQuality
        case .highest: return AVAssetExportPresetHighestQuality
        }
    }
}

// MARK: - Media Converter, Clean Archive & Mac Tweaks Models (Permute + Keka + Supercharge Replacement)

public enum MediaImageFormat: String, Codable, CaseIterable, Sendable, Identifiable {
    case png
    case jpeg
    case heic
    case tiff

    public var id: String { rawValue }
    public var utTypeIdentifier: String {
        switch self {
        case .png: return UTType.png.identifier
        case .jpeg: return UTType.jpeg.identifier
        case .heic: return UTType.heic.identifier
        case .tiff: return UTType.tiff.identifier
        }
    }
    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .tiff: return "tiff"
        }
    }
}

public struct ImageConvertResult: Sendable, Equatable {
    public let outputURL: URL
    public let originalBytes: Int64
    public let outputBytes: Int64
    public let width: Int
    public let height: Int
    public let sourceFrameCount: Int
    public let warnings: [MediaArchiveWarning]

    public init(
        outputURL: URL,
        originalBytes: Int64,
        outputBytes: Int64,
        width: Int,
        height: Int,
        sourceFrameCount: Int = 1,
        warnings: [MediaArchiveWarning] = []
    ) {
        self.outputURL = outputURL
        self.originalBytes = originalBytes
        self.outputBytes = outputBytes
        self.width = width
        self.height = height
        self.sourceFrameCount = sourceFrameCount
        self.warnings = warnings
    }
}

public struct ArchiveCreateResult: Sendable, Equatable {
    public let outputURL: URL
    public let outputBytes: Int64
    public let warnings: [MediaArchiveWarning]

    public init(outputURL: URL, outputBytes: Int64, warnings: [MediaArchiveWarning] = []) {
        self.outputURL = outputURL
        self.outputBytes = outputBytes
        self.warnings = warnings
    }
}

public struct ArchiveExtractResult: Sendable, Equatable {
    public let destinationURL: URL
    public let entryCount: Int
    public let warnings: [MediaArchiveWarning]

    public init(destinationURL: URL, entryCount: Int, warnings: [MediaArchiveWarning] = []) {
        self.destinationURL = destinationURL
        self.entryCount = entryCount
        self.warnings = warnings
    }
}

public struct VideoExportOptions: Sendable, Equatable {
    public var preset: VideoTranscodePreset
    public var trimStartSeconds: Double?
    public var trimEndSeconds: Double?
    public var targetSizeMB: Double?

    public init(
        preset: VideoTranscodePreset = .hd720,
        trimStartSeconds: Double? = nil,
        trimEndSeconds: Double? = nil,
        targetSizeMB: Double? = nil
    ) {
        self.preset = preset
        self.trimStartSeconds = trimStartSeconds
        self.trimEndSeconds = trimEndSeconds
        self.targetSizeMB = targetSizeMB
    }

    public var targetBytes: Int64? {
        guard let mb = targetSizeMB, mb > 0 else { return nil }
        return Int64((mb * 1_048_576.0).rounded())
    }
}

public struct MediaExportResult: Sendable, Equatable {
    public let outputURL: URL
    public let outputBytes: Int64
    public let durationSeconds: Double
    public let warnings: [MediaArchiveWarning]

    public init(
        outputURL: URL,
        outputBytes: Int64,
        durationSeconds: Double = 0,
        warnings: [MediaArchiveWarning] = []
    ) {
        self.outputURL = outputURL
        self.outputBytes = outputBytes
        self.durationSeconds = durationSeconds
        self.warnings = warnings
    }
}

public final class MediaExportCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var onCancelHandler: (() -> Void)?

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func setCancelHandler(_ handler: @escaping () -> Void) {
        var shouldRunNow = false
        lock.lock()
        if cancelled {
            shouldRunNow = true
        } else {
            onCancelHandler = handler
        }
        lock.unlock()
        if shouldRunNow {
            handler()
        }
    }

    public func cancel() {
        var handler: (() -> Void)?
        lock.lock()
        if !cancelled {
            cancelled = true
            handler = onCancelHandler
            onCancelHandler = nil
        }
        lock.unlock()
        handler?()
    }
}

public enum CleanArchiveFormat: String, Codable, CaseIterable, Sendable, Identifiable {
    case zipClean
    case tarGz

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .zipClean: return "mediaconv.archive.format.zip"
        case .tarGz: return "mediaconv.archive.format.targz"
        }
    }

    public var titleKo: String {
        switch self {
        case .zipClean: return "클린 ZIP (.DS_Store 제외)"
        case .tarGz: return "TAR.GZ (.tar.gz)"
        }
    }

    public var fileExtension: String {
        switch self {
        case .zipClean: return "zip"
        case .tarGz: return "tar.gz"
        }
    }
}

public struct MacSuperchargeState: Codable, Sendable, Equatable {
    public var screenshotFormat: String
    public var disableScreenshotShadow: Bool
    public var showAllFileExtensions: Bool
    public var showFinderPathBar: Bool
    public var showFinderStatusBar: Bool
    public var fastDockAutoHide: Bool
    public var enableKeyRepeat: Bool

    public init(
        screenshotFormat: String = "png",
        disableScreenshotShadow: Bool = false,
        showAllFileExtensions: Bool = true,
        showFinderPathBar: Bool = true,
        showFinderStatusBar: Bool = true,
        fastDockAutoHide: Bool = false,
        enableKeyRepeat: Bool = false
    ) {
        self.screenshotFormat = screenshotFormat
        self.disableScreenshotShadow = disableScreenshotShadow
        self.showAllFileExtensions = showAllFileExtensions
        self.showFinderPathBar = showFinderPathBar
        self.showFinderStatusBar = showFinderStatusBar
        self.fastDockAutoHide = fastDockAutoHide
        self.enableKeyRepeat = enableKeyRepeat
    }
}

// MARK: - MediaArchiveBroker

public final class MediaArchiveBroker: @unchecked Sendable {
    public static let shared = MediaArchiveBroker()

    public init() {}

    // MARK: - 1. Image Format Converter + Resize + EXIF Orientation & Metadata Strip/Preserve

    public func convertImage(
        inputURL: URL,
        outputURL: URL,
        format: MediaImageFormat,
        quality: Double = 0.85,
        maxDimension: Int? = nil,
        stripMetadata: Bool = true
    ) -> ImageConvertResult? {
        switch convertImageDetailed(
            inputURL: inputURL,
            outputURL: outputURL,
            format: format,
            quality: quality,
            maxDimension: maxDimension,
            stripMetadata: stripMetadata
        ) {
        case .success(let result):
            return result
        case .failure:
            return nil
        }
    }

    public func convertImageDetailed(
        inputURL: URL,
        outputURL: URL,
        format: MediaImageFormat,
        quality: Double = 0.85,
        maxDimension: Int? = nil,
        stripMetadata: Bool = true,
        jpegBackgroundRGB: (r: CGFloat, g: CGFloat, b: CGFloat) = (1.0, 1.0, 1.0)
    ) -> Result<ImageConvertResult, MediaArchiveError> {
        let fm = FileManager.default
        let stdInput = inputURL.standardizedFileURL
        guard fm.fileExists(atPath: stdInput.path) else {
            return .failure(.inputNotFound)
        }

        let safeOutputURL: URL
        switch MediaArchiveFileSafety.resolveSafeOutputURL(inputURL: stdInput, requestedOutputURL: outputURL, fileManager: fm) {
        case .success(let url):
            safeOutputURL = url
        case .failure(let err):
            return .failure(err)
        }

        guard let src = CGImageSourceCreateWithURL(stdInput as CFURL, nil) else {
            return .failure(.imageDecodeFailed)
        }
        let frameCount = CGImageSourceGetCount(src)
        guard frameCount > 0 else {
            return .failure(.imageDecodeFailed)
        }

        let origBytes = Int64((try? stdInput.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let sourceProps = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]) ?? [:]
        let rawOrientation = extractOrientation(from: sourceProps)

        // 1) 디코딩 + EXIF 방향 정규화 (리사이즈 유무와 무관하게 픽셀을 정방향 orientation=1로 통일)
        var workingImage: CGImage?
        if let maxDim = maxDimension, maxDim > 0 {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDim
            ]
            workingImage = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        } else {
            if let raw = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                workingImage = Self.applyOrientation(to: raw, orientation: rawOrientation) ?? raw
            }
        }
        guard var img = workingImage else {
            return .failure(.imageDecodeFailed)
        }

        // 2) 투명 이미지를 JPEG로 변환할 때 지정 배경색으로 합성 (검은 배경 깨짐 방지)
        if format == .jpeg, Self.hasAlphaChannel(img) {
            if let flattened = Self.flattenAlpha(img, backgroundRGB: jpegBackgroundRGB) {
                img = flattened
            }
        }

        // 3) 출력 폴더에 임시 스테이징 파일 생성 -> 쓰기 -> 열림 검증 -> 최종 안전 경로로 이동
        let outputDir = safeOutputURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)
        } catch {
            return .failure(.fileOperationFailed(error.localizedDescription))
        }

        let stagingURL = MediaArchiveFileSafety.makeStagingFileURL(in: outputDir, fileExtension: format.fileExtension)
        defer {
            if fm.fileExists(atPath: stagingURL.path) {
                try? fm.removeItem(at: stagingURL)
            }
        }

        guard let dest = CGImageDestinationCreateWithURL(stagingURL as CFURL, format.utTypeIdentifier as CFString, 1, nil) else {
            return .failure(.imageEncodeFailed)
        }

        let props = buildImageDestinationProperties(
            sourceProps: sourceProps,
            outputWidth: img.width,
            outputHeight: img.height,
            quality: quality,
            stripMetadata: stripMetadata
        )

        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            return .failure(.imageEncodeFailed)
        }

        // 4) 스테이징 파일이 정상적으로 열리는지 검증
        guard verifyImageFile(at: stagingURL) else {
            return .failure(.outputVerificationFailed)
        }

        // 5) 최종 안전 경로로 원자적 이동 (중간에 이름 충돌이 생겼으면 재할당)
        let finalURL = MediaArchiveFileSafety.uniqueOutputURL(for: safeOutputURL, fileManager: fm)
        do {
            try fm.moveItem(at: stagingURL, to: finalURL)
        } catch {
            return .failure(.fileOperationFailed(error.localizedDescription))
        }

        var warnings: [MediaArchiveWarning] = []
        if frameCount > 1 {
            warnings.append(.multiFrameDropped(sourceFrames: frameCount))
        }
        if finalURL.lastPathComponent != outputURL.standardizedFileURL.lastPathComponent {
            warnings.append(.renamedToAvoidOverwrite(
                originalName: outputURL.lastPathComponent,
                actualName: finalURL.lastPathComponent
            ))
        }

        let outBytes = Int64((try? finalURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        return .success(ImageConvertResult(
            outputURL: finalURL,
            originalBytes: origBytes,
            outputBytes: outBytes,
            width: img.width,
            height: img.height,
            sourceFrameCount: frameCount,
            warnings: warnings
        ))
    }

    private func extractOrientation(from props: [CFString: Any]) -> UInt32 {
        if let val = props[kCGImagePropertyOrientation] as? UInt32, (1...8).contains(val) {
            return val
        }
        if let num = props[kCGImagePropertyOrientation] as? NSNumber {
            let val = num.uint32Value
            if (1...8).contains(val) { return val }
        }
        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
           let num = tiff[kCGImagePropertyTIFFOrientation] as? NSNumber {
            let val = num.uint32Value
            if (1...8).contains(val) { return val }
        }
        return 1
    }

    private func buildImageDestinationProperties(
        sourceProps: [CFString: Any],
        outputWidth: Int,
        outputHeight: Int,
        quality: Double,
        stripMetadata: Bool
    ) -> [CFString: Any] {
        let clampedQuality = max(0.1, min(1.0, quality))
        if stripMetadata {
            return [
                kCGImageDestinationLossyCompressionQuality: clampedQuality,
                kCGImagePropertyOrientation: 1
            ]
        }

        var props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: clampedQuality,
            kCGImagePropertyOrientation: 1,
            kCGImagePropertyPixelWidth: outputWidth,
            kCGImagePropertyPixelHeight: outputHeight
        ]

        if let gps = sourceProps[kCGImagePropertyGPSDictionary] {
            props[kCGImagePropertyGPSDictionary] = gps
        }
        if var exif = sourceProps[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = outputWidth
            exif[kCGImagePropertyExifPixelYDimension] = outputHeight
            props[kCGImagePropertyExifDictionary] = exif
        }
        if var tiff = sourceProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            // 픽셀 자체가 이미 정방향(1)으로 회전되었으므로 Orientation을 1로 맞춰 두 번 돌지 않게 한다.
            tiff[kCGImagePropertyTIFFOrientation] = 1
            props[kCGImagePropertyTIFFDictionary] = tiff
        }
        if let iptc = sourceProps[kCGImagePropertyIPTCDictionary] {
            props[kCGImagePropertyIPTCDictionary] = iptc
        }
        if let aux = sourceProps[kCGImagePropertyExifAuxDictionary] {
            props[kCGImagePropertyExifAuxDictionary] = aux
        }
        return props
    }

    public static func applyOrientation(to image: CGImage, orientation: UInt32) -> CGImage? {
        guard (2...8).contains(orientation) else { return image }

        let origW = CGFloat(image.width)
        let origH = CGFloat(image.height)
        let swapsAxes = (orientation == 5 || orientation == 6 || orientation == 7 || orientation == 8)
        let outW = swapsAxes ? image.height : image.width
        let outH = swapsAxes ? image.width : image.height

        let colorSpace = (image.colorSpace?.model == .rgb ? image.colorSpace : nil)
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        // CoreGraphics 좌표계(원점 좌하단)에서 EXIF 방향 2~8을 정방향(1)으로 변환한다.
        var transform = CGAffineTransform.identity
        switch orientation {
        case 2: // 좌우 반전
            transform = transform.translatedBy(x: origW, y: 0).scaledBy(x: -1, y: 1)
        case 3: // 180도 회전
            transform = transform.translatedBy(x: origW, y: origH).rotated(by: .pi)
        case 4: // 상하 반전
            transform = transform.translatedBy(x: 0, y: origH).scaledBy(x: 1, y: -1)
        case 5: // 전치 (좌우 반전 + 시계 90도)
            transform = transform.translatedBy(x: origH, y: origW).rotated(by: -.pi / 2).scaledBy(x: -1, y: 1)
        case 6: // 시계 방향 90도 회전 필요 (세로 사진)
            transform = transform.translatedBy(x: 0, y: origW).rotated(by: -.pi / 2)
        case 7: // 반대 전치
            transform = transform.scaledBy(x: -1, y: 1).rotated(by: .pi / 2)
        case 8: // 반시계 방향 90도 회전 필요
            transform = transform.translatedBy(x: origH, y: 0).rotated(by: .pi / 2)
        default:
            break
        }

        ctx.concatenate(transform)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: origW, height: origH))
        return ctx.makeImage()
    }

    public static func hasAlphaChannel(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly:
            return true
        default:
            return false
        }
    }

    public static func flattenAlpha(_ image: CGImage, backgroundRGB: (r: CGFloat, g: CGFloat, b: CGFloat)) -> CGImage? {
        let width = image.width
        let height = image.height
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        ctx.setFillColor(red: backgroundRGB.r, green: backgroundRGB.g, blue: backgroundRGB.b, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    private func verifyImageFile(at url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(src) > 0,
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
              img.width > 0, img.height > 0 else {
            return false
        }
        return true
    }

    // MARK: - 2. Clean Archive Creator & Unified Safe Extractor

    public func createCleanArchive(sourceDir: URL, outputURL: URL, format: CleanArchiveFormat) -> Bool {
        switch createCleanArchiveDetailed(sourceDir: sourceDir, outputURL: outputURL, format: format) {
        case .success:
            return true
        case .failure:
            return false
        }
    }

    public func createCleanArchiveDetailed(
        sourceDir: URL,
        outputURL: URL,
        format: CleanArchiveFormat
    ) -> Result<ArchiveCreateResult, MediaArchiveError> {
        let fm = FileManager.default
        let stdSource = sourceDir.standardizedFileURL
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: stdSource.path, isDirectory: &isDir), isDir.boolValue else {
            return .failure(.inputNotFound)
        }

        if MediaArchiveFileSafety.areSameFile(stdSource, outputURL) {
            return .failure(.sameInputAndOutput)
        }
        if MediaArchiveFileSafety.isSubpath(outputURL, of: stdSource) {
            return .failure(.outputInsideSourceDirectory)
        }

        let safeOutputURL: URL
        switch MediaArchiveFileSafety.resolveSafeOutputURL(inputURL: stdSource, requestedOutputURL: outputURL, fileManager: fm) {
        case .success(let url):
            safeOutputURL = url
        case .failure(let err):
            return .failure(err)
        }

        let outputDir = safeOutputURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)
        } catch {
            return .failure(.fileOperationFailed(error.localizedDescription))
        }

        // 존재하지 않는 새 스테이징 경로를 사용해 zip -r이 기존 ZIP에 항목을 덧붙이는 문제를 원천 차단한다.
        let stagingURL = MediaArchiveFileSafety.makeStagingFileURL(in: outputDir, fileExtension: format.fileExtension)
        defer {
            if fm.fileExists(atPath: stagingURL.path) {
                try? fm.removeItem(at: stagingURL)
            }
        }

        let task = Process()
        task.currentDirectoryURL = stdSource.deletingLastPathComponent()
        let folderName = stdSource.lastPathComponent
        switch format {
        case .zipClean:
            task.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            task.arguments = ["-r", "-q", stagingURL.path, folderName, "-x", "*.DS_Store", "*__MACOSX*", "*/._*"]
        case .tarGz:
            task.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            task.arguments = ["--exclude=.DS_Store", "--exclude=._*", "-czf", stagingURL.path, folderName]
        }
        let errPipe = Pipe()
        task.standardOutput = FileHandle.nullDevice
        task.standardError = errPipe
        do {
            try task.run()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else {
                let errMsg = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                return .failure(.archiveCreationFailed(errMsg))
            }
        } catch {
            return .failure(.archiveCreationFailed(error.localizedDescription))
        }

        // 생성된 임시 아카이브가 정상적으로 열리는지 검증
        guard verifyCreatedArchive(at: stagingURL, format: format) else {
            return .failure(.outputVerificationFailed)
        }

        let finalURL = MediaArchiveFileSafety.uniqueOutputURL(for: safeOutputURL, fileManager: fm)
        do {
            try fm.moveItem(at: stagingURL, to: finalURL)
        } catch {
            return .failure(.fileOperationFailed(error.localizedDescription))
        }

        var warnings: [MediaArchiveWarning] = []
        if finalURL.lastPathComponent != outputURL.standardizedFileURL.lastPathComponent {
            warnings.append(.renamedToAvoidOverwrite(
                originalName: outputURL.lastPathComponent,
                actualName: finalURL.lastPathComponent
            ))
        }
        let outBytes = Int64((try? finalURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        return .success(ArchiveCreateResult(outputURL: finalURL, outputBytes: outBytes, warnings: warnings))
    }

    private func verifyCreatedArchive(at url: URL, format: CleanArchiveFormat) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        switch format {
        case .zipClean:
            let report = ZipCentralDirectoryInspector.inspect(archiveURL: url)
            if case .unreadable = report.status { return false }
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            task.arguments = ["-t", "-qq", url.path]
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            do {
                try task.run()
                task.waitUntilExit()
                return task.terminationStatus == 0
            } catch {
                return false
            }
        case .tarGz:
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            task.arguments = ["-tzf", url.path]
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            do {
                try task.run()
                task.waitUntilExit()
                return task.terminationStatus == 0
            } catch {
                return false
            }
        }
    }

    /// 미리보기와 해제가 정확히 같은 판정을 쓰도록 통합 ZIP 검사를 제공한다.
    public func inspectZipArchive(
        archiveURL: URL,
        destinationDir: URL? = nil,
        limits: ZipSafetyLimits = .default,
        availableDiskBytesOverride: Int64? = nil
    ) -> ZipInspectionReport {
        ZipCentralDirectoryInspector.inspect(
            archiveURL: archiveURL,
            destinationDir: destinationDir,
            limits: limits,
            availableDiskBytesOverride: availableDiskBytesOverride
        )
    }

    public func listZipEntries(archiveURL: URL) -> [String] {
        let report = inspectZipArchive(archiveURL: archiveURL)
        if case .unreadable = report.status { return [] }
        return report.entryNames
    }

    /// Zip-Slip 경로 탈출(`../`, 절대 경로 `/`, 역슬래시 `\`, NUL 바이트) 사전 차단 검사.
    public static func containsUnsafeArchivePath(_ entries: [String]) -> Bool {
        for entry in entries where ZipCentralDirectoryInspector.isUnsafeEntryPath(entry) {
            return true
        }
        return false
    }

    /// ZIP 메타데이터에서 심볼릭 링크 엔트리가 포함되어 있는지 검사한다 (읽기 실패 시 fail-closed).
    public func containsSymlinkEntries(archiveURL: URL) -> Bool {
        let report = inspectZipArchive(archiveURL: archiveURL)
        switch report.status {
        case .containsSymlinks:
            return true
        case .unreadable:
            return true // fail-closed
        default:
            return report.entries.contains(where: \.isSymlink)
        }
    }

    public func safeExtractZip(archiveURL: URL, destinationDir: URL) -> Bool {
        switch safeExtractZipDetailed(archiveURL: archiveURL, destinationDir: destinationDir) {
        case .success:
            return true
        case .failure:
            return false
        }
    }

    public func safeExtractZipDetailed(
        archiveURL: URL,
        destinationDir: URL,
        limits: ZipSafetyLimits = .default,
        availableDiskBytesOverride: Int64? = nil
    ) -> Result<ArchiveExtractResult, MediaArchiveError> {
        let fm = FileManager.default
        let stdArchive = archiveURL.standardizedFileURL
        let stdRequestedDest = destinationDir.standardizedFileURL

        // 1) 미리보기와 동일한 통합 안전 검사 실행
        let report = inspectZipArchive(
            archiveURL: stdArchive,
            destinationDir: stdRequestedDest,
            limits: limits,
            availableDiskBytesOverride: availableDiskBytesOverride
        )
        if let blocking = report.blockingError {
            return .failure(blocking)
        }

        // 2) 기존 파일을 덮어쓰지 않도록 대상의 부모 폴더에 새 임시 디렉토리 생성 후 해제
        let parentDir = stdRequestedDest.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        } catch {
            return .failure(.fileOperationFailed(error.localizedDescription))
        }

        let stagingDir = MediaArchiveFileSafety.makeStagingDirectoryURL(in: parentDir)
        do {
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        } catch {
            return .failure(.fileOperationFailed(error.localizedDescription))
        }
        defer {
            if fm.fileExists(atPath: stagingDir.path) {
                try? fm.removeItem(at: stagingDir)
            }
        }

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        task.arguments = ["-q", stdArchive.path, "-d", stagingDir.path]
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "en_US.UTF-8"
        task.environment = env
        let errPipe = Pipe()
        task.standardOutput = FileHandle.nullDevice
        task.standardError = errPipe
        do {
            try task.run()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else {
                let msg = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                return .failure(.archiveExtractionFailed(msg))
            }
        } catch {
            return .failure(.archiveExtractionFailed(error.localizedDescription))
        }

        // 3) 해제 후 심볼릭 링크 방어 재검증 (defense-in-depth)
        if directoryContainsSymlink(stagingDir) {
            return .failure(.archiveContainsSymlinks(["extracted_symlink"]))
        }

        // 4) 최종 안전 폴더 결정 (기존 파일이 있으면 절대 덮어쓰지 않고 겹치지 않는 새 폴더로 이동)
        let finalDest = MediaArchiveFileSafety.uniqueDirectoryURL(for: stdRequestedDest, fileManager: fm)
        do {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: finalDest.path, isDirectory: &isDir), isDir.boolValue {
                // 비어 있는 기존 디렉토리라면 안으로 항목 이동
                let items = try fm.contentsOfDirectory(at: stagingDir, includingPropertiesForKeys: nil)
                for item in items {
                    try fm.moveItem(at: item, to: finalDest.appendingPathComponent(item.lastPathComponent))
                }
            } else {
                try fm.moveItem(at: stagingDir, to: finalDest)
            }
        } catch {
            return .failure(.fileOperationFailed(error.localizedDescription))
        }

        var warnings: [MediaArchiveWarning] = []
        if finalDest.lastPathComponent != stdRequestedDest.lastPathComponent {
            warnings.append(.renamedToAvoidOverwrite(
                originalName: stdRequestedDest.lastPathComponent,
                actualName: finalDest.lastPathComponent
            ))
        }

        return .success(ArchiveExtractResult(
            destinationURL: finalDest,
            entryCount: report.entries.count,
            warnings: warnings
        ))
    }

    private func directoryContainsSymlink(_ dir: URL) -> Bool {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) else {
            return false
        }
        for case let url as URL in enumerator {
            if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]),
               values.isSymbolicLink == true {
                return true
            }
        }
        return false
    }

    // MARK: - 3. Safe macOS Supercharge Tweaks (Behavior Preserved)

    public func readCurrentTweaks() -> MacSuperchargeState {
        let sc = UserDefaults(suiteName: "com.apple.screencapture")
        let finder = UserDefaults(suiteName: "com.apple.finder")
        let dock = UserDefaults(suiteName: "com.apple.dock")
        let global = UserDefaults.standard
        return MacSuperchargeState(
            screenshotFormat: sc?.string(forKey: "type") ?? "png",
            disableScreenshotShadow: sc?.bool(forKey: "disable-shadow") ?? false,
            showAllFileExtensions: global.bool(forKey: "AppleShowAllExtensions"),
            showFinderPathBar: finder?.bool(forKey: "ShowPathbar") ?? false,
            showFinderStatusBar: finder?.bool(forKey: "ShowStatusBar") ?? false,
            fastDockAutoHide: (dock?.object(forKey: "autohide-delay") as? Double) == 0.0,
            enableKeyRepeat: (global.object(forKey: "ApplePressAndHoldEnabled") as? Bool) == false
        )
    }

    public func applyTweak(domain: String, key: String, value: String, typeFlag: String) -> Bool {
        let allowedDomains: Set<String> = ["com.apple.screencapture", "com.apple.finder", "com.apple.dock", "-g"]
        guard allowedDomains.contains(domain) else { return false }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        task.arguments = ["write", domain, key, typeFlag, value]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            task.waitUntilExit()
            return task.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - 4. Video MP4 Transcode & Audio M4A Extract (Protected + Trim + Target Size + Validation)

    public func validateMediaInput(
        inputURL: URL,
        requireVideo: Bool,
        requireAudio: Bool,
        options: VideoExportOptions = VideoExportOptions()
    ) -> Result<Double, MediaArchiveError> {
        let stdInput = inputURL.standardizedFileURL
        guard FileManager.default.fileExists(atPath: stdInput.path) else {
            return .failure(.inputNotFound)
        }

        let asset = AVURLAsset(url: stdInput)
        let videoTracks = asset.tracks(withMediaType: .video)
        let audioTracks = asset.tracks(withMediaType: .audio)
        let durationSeconds = CMTimeGetSeconds(asset.duration)

        if videoTracks.isEmpty && audioTracks.isEmpty {
            return .failure(.unsupportedFormat(stdInput.pathExtension.lowercased()))
        }
        if !asset.isExportable {
            return .failure(.unsupportedFormat(stdInput.pathExtension.lowercased()))
        }
        if requireVideo && videoTracks.isEmpty {
            return .failure(.noVideoTrack)
        }
        if requireAudio && audioTracks.isEmpty {
            return .failure(.noAudioTrack)
        }

        let start = options.trimStartSeconds ?? 0
        if start < 0 {
            return .failure(.invalidTrimRange)
        }
        if let end = options.trimEndSeconds {
            if end <= start {
                return .failure(.invalidTrimRange)
            }
            if durationSeconds.isFinite && durationSeconds > 0 && start >= durationSeconds {
                return .failure(.invalidTrimRange)
            }
        } else if durationSeconds.isFinite && durationSeconds > 0 && start >= durationSeconds {
            return .failure(.invalidTrimRange)
        }

        return .success(durationSeconds.isFinite ? max(0, durationSeconds) : 0)
    }

    public func extractAudioM4A(inputURL: URL, outputURL: URL, completion: @escaping @Sendable (Bool, Int64) -> Void) {
        _ = extractAudioM4ADetailed(inputURL: inputURL, outputURL: outputURL) { result in
            switch result {
            case .success(let res):
                completion(true, res.outputBytes)
            case .failure:
                completion(false, 0)
            }
        }
    }

    @discardableResult
    public func extractAudioM4ADetailed(
        inputURL: URL,
        outputURL: URL,
        options: VideoExportOptions = VideoExportOptions(),
        progress: (@Sendable (Double) -> Void)? = nil,
        completion: @escaping @Sendable (Result<MediaExportResult, MediaArchiveError>) -> Void
    ) -> MediaExportCancellationToken {
        exportMediaAsset(
            inputURL: inputURL,
            outputURL: outputURL,
            presetName: AVAssetExportPresetAppleM4A,
            fileType: .m4a,
            fileExtension: "m4a",
            requireVideo: false,
            requireAudio: true,
            options: options,
            progress: progress,
            completion: completion
        )
    }

    public func transcodeVideoMP4(
        inputURL: URL,
        outputURL: URL,
        preset: VideoTranscodePreset = .hd720,
        completion: @escaping @Sendable (Bool, Int64) -> Void
    ) {
        let opts = VideoExportOptions(preset: preset)
        _ = transcodeVideoMP4Detailed(inputURL: inputURL, outputURL: outputURL, options: opts) { result in
            switch result {
            case .success(let res):
                completion(true, res.outputBytes)
            case .failure:
                completion(false, 0)
            }
        }
    }

    @discardableResult
    public func transcodeVideoMP4Detailed(
        inputURL: URL,
        outputURL: URL,
        options: VideoExportOptions = VideoExportOptions(),
        progress: (@Sendable (Double) -> Void)? = nil,
        completion: @escaping @Sendable (Result<MediaExportResult, MediaArchiveError>) -> Void
    ) -> MediaExportCancellationToken {
        exportMediaAsset(
            inputURL: inputURL,
            outputURL: outputURL,
            presetName: options.preset.avPresetName,
            fileType: .mp4,
            fileExtension: "mp4",
            requireVideo: true,
            requireAudio: false,
            options: options,
            progress: progress,
            completion: completion
        )
    }

    private func exportMediaAsset(
        inputURL: URL,
        outputURL: URL,
        presetName: String,
        fileType: AVFileType,
        fileExtension: String,
        requireVideo: Bool,
        requireAudio: Bool,
        options: VideoExportOptions,
        progress: (@Sendable (Double) -> Void)?,
        completion: @escaping @Sendable (Result<MediaExportResult, MediaArchiveError>) -> Void
    ) -> MediaExportCancellationToken {
        let token = MediaExportCancellationToken()
        let fm = FileManager.default
        let stdInput = inputURL.standardizedFileURL

        // 1) 원본/기존 파일 보호: 원본과 출력이 같은 파일이면 즉시 거절, 기존 파일은 절대 먼저 지우지 않음!
        let safeOutputURL: URL
        switch MediaArchiveFileSafety.resolveSafeOutputURL(inputURL: stdInput, requestedOutputURL: outputURL, fileManager: fm) {
        case .success(let url):
            safeOutputURL = url
        case .failure(let err):
            completion(.failure(err))
            return token
        }

        // 2) 사전 형식/트랙/구간 검증
        let totalDuration: Double
        switch validateMediaInput(inputURL: stdInput, requireVideo: requireVideo, requireAudio: requireAudio, options: options) {
        case .success(let dur):
            totalDuration = dur
        case .failure(let err):
            completion(.failure(err))
            return token
        }

        // 목표 용량이 지정된 비디오 MP4 변환은 AVAssetExportSession.fileLengthLimit만으로는
        // hd720/highest에서 비트레이트가 거의 줄지 않으므로 AVAssetReader/Writer 비트레이트 제어 경로를 사용한다.
        if requireVideo, fileType == .mp4, let targetBytes = options.targetBytes, targetBytes > 0 {
            return exportVideoWithBitrateControl(
                inputURL: stdInput,
                requestedOutputURL: outputURL,
                safeOutputURL: safeOutputURL,
                totalDuration: totalDuration,
                targetBytes: targetBytes,
                options: options,
                token: token,
                progress: progress,
                completion: completion
            )
        }

        let asset = AVURLAsset(url: stdInput)
        let compatiblePresets = AVAssetExportSession.exportPresets(compatibleWith: asset)
        let chosenPreset: String
        if compatiblePresets.contains(presetName) {
            chosenPreset = presetName
        } else if !requireVideo && compatiblePresets.contains(AVAssetExportPresetAppleM4A) {
            chosenPreset = AVAssetExportPresetAppleM4A
        } else if requireVideo && compatiblePresets.contains(AVAssetExportPresetHighestQuality) {
            chosenPreset = AVAssetExportPresetHighestQuality
        } else {
            completion(.failure(.unsupportedFormat(stdInput.pathExtension.lowercased())))
            return token
        }

        guard let exporter = AVAssetExportSession(asset: asset, presetName: chosenPreset) else {
            completion(.failure(.unsupportedFormat(stdInput.pathExtension.lowercased())))
            return token
        }
        guard exporter.supportedFileTypes.contains(fileType) else {
            completion(.failure(.unsupportedFormat(fileExtension)))
            return token
        }

        let outputDir = safeOutputURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)
        } catch {
            completion(.failure(.fileOperationFailed(error.localizedDescription)))
            return token
        }

        // 3) 같은 폴더에 임시 스테이징 파일 생성 -> export -> 검증 -> 이동
        let stagingURL = MediaArchiveFileSafety.makeStagingFileURL(in: outputDir, fileExtension: fileExtension)
        exporter.outputURL = stagingURL
        exporter.outputFileType = fileType
        exporter.shouldOptimizeForNetworkUse = (fileType == .mp4)

        // 구간 자르기 설정
        if options.trimStartSeconds != nil || options.trimEndSeconds != nil {
            let startSec = max(0, options.trimStartSeconds ?? 0)
            let endSec: Double
            if let requestedEnd = options.trimEndSeconds {
                endSec = totalDuration > 0 ? min(requestedEnd, totalDuration) : requestedEnd
            } else {
                endSec = totalDuration
            }
            if endSec <= startSec {
                completion(.failure(.invalidTrimRange))
                return token
            }
            let startTime = CMTime(seconds: startSec, preferredTimescale: 600)
            let durTime = CMTime(seconds: endSec - startSec, preferredTimescale: 600)
            exporter.timeRange = CMTimeRange(start: startTime, duration: durTime)
        }

        // 목표 용량 설정
        if let targetBytes = options.targetBytes, targetBytes > 0 {
            exporter.fileLengthLimit = targetBytes
        }

        token.setCancelHandler {
            exporter.cancelExport()
        }

        if token.isCancelled {
            try? fm.removeItem(at: stagingURL)
            completion(.failure(.cancelled))
            return token
        }

        // 진행률 타이머 (progress 콜백이 있을 때만 생성·시작하여 suspended DispatchSource 해제 크래시 방지)
        var timer: DispatchSourceTimer?
        if let progress {
            let source = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            source.schedule(deadline: .now() + .milliseconds(80), repeating: .milliseconds(100))
            source.setEventHandler {
                progress(Double(max(0, min(1, exporter.progress))))
            }
            source.resume()
            timer = source
        }

        exporter.exportAsynchronously {
            timer?.cancel()
            defer {
                if FileManager.default.fileExists(atPath: stagingURL.path) {
                    try? FileManager.default.removeItem(at: stagingURL)
                }
            }

            if token.isCancelled || exporter.status == .cancelled {
                completion(.failure(.cancelled))
                return
            }

            guard exporter.status == .completed else {
                let reason = exporter.error?.localizedDescription ?? "Export status \(exporter.status.rawValue)"
                completion(.failure(.exportFailed(reason)))
                return
            }

            // 스테이징 파일 열림 및 트랙 검증
            let outAsset = AVURLAsset(url: stagingURL)
            let outBytes = Int64((try? stagingURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let outDuration = CMTimeGetSeconds(outAsset.duration)
            let hasRequiredTrack = (requireVideo ? !outAsset.tracks(withMediaType: .video).isEmpty : true)
                && (requireAudio ? !outAsset.tracks(withMediaType: .audio).isEmpty : true)

            guard outBytes > 0, hasRequiredTrack else {
                completion(.failure(.outputVerificationFailed))
                return
            }

            let finalURL = MediaArchiveFileSafety.uniqueOutputURL(for: safeOutputURL)
            do {
                try FileManager.default.moveItem(at: stagingURL, to: finalURL)
            } catch {
                completion(.failure(.fileOperationFailed(error.localizedDescription)))
                return
            }

            var warnings: [MediaArchiveWarning] = []
            if let targetBytes = options.targetBytes, outBytes > targetBytes {
                warnings.append(.targetSizeMissed(targetBytes: targetBytes, actualBytes: outBytes))
            }
            if finalURL.lastPathComponent != outputURL.standardizedFileURL.lastPathComponent {
                warnings.append(.renamedToAvoidOverwrite(
                    originalName: outputURL.lastPathComponent,
                    actualName: finalURL.lastPathComponent
                ))
            }

            progress?(1.0)
            completion(.success(MediaExportResult(
                outputURL: finalURL,
                outputBytes: outBytes,
                durationSeconds: outDuration.isFinite ? max(0, outDuration) : 0,
                warnings: warnings
            )))
        }

        return token
    }

    // MARK: - Bitrate-Controlled MP4 Export (AVAssetReader / AVAssetWriter)

    public struct VideoBitratePlan: Sendable, Equatable {
        public let width: Int
        public let height: Int
        public let videoBitrate: Int
        public let audioBitrate: Int
    }

    public struct AACAudioSettingsPlan: Sendable, Equatable {
        public let sampleRate: Double
        public let channels: Int
        public let bitrate: Int
    }

    public static func resolveCompatibleAACSettings(
        sourceSampleRate: Double,
        sourceChannels: Int,
        requestedBitrate: Int
    ) -> AACAudioSettingsPlan {
        // CoreAudio MPEG-4 AAC-LC supported sample rates on macOS
        let supportedRates: [Double] = [8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000]
        let clampedRate: Double
        if !sourceSampleRate.isFinite || sourceSampleRate <= 0 {
            clampedRate = 44_100
        } else if sourceSampleRate > 48_000 {
            let is441Family = abs(sourceSampleRate.truncatingRemainder(dividingBy: 44_100)) < 1.0
            clampedRate = is441Family ? 44_100 : 48_000
        } else if sourceSampleRate < 8_000 {
            clampedRate = 8_000
        } else {
            clampedRate = supportedRates.min(by: { abs($0 - sourceSampleRate) < abs($1 - sourceSampleRate) }) ?? 44_100
        }

        let channels = max(1, min(2, sourceChannels > 0 ? sourceChannels : 2))

        // Valid AAC-LC bitrate range per sample rate and channel count on macOS AudioToolbox
        let (minBps, maxBps): (Int, Int)
        switch Int(clampedRate) {
        case 8_000:
            (minBps, maxBps) = channels == 1 ? (12_000, 24_000) : (24_000, 48_000)
        case 11_025, 12_000:
            (minBps, maxBps) = channels == 1 ? (16_000, 32_000) : (32_000, 64_000)
        case 16_000:
            (minBps, maxBps) = channels == 1 ? (24_000, 48_000) : (48_000, 96_000)
        case 22_050, 24_000:
            (minBps, maxBps) = channels == 1 ? (32_000, 64_000) : (64_000, 128_000)
        case 32_000:
            (minBps, maxBps) = channels == 1 ? (32_000, 96_000) : (64_000, 160_000)
        default: // 44_100, 48_000
            (minBps, maxBps) = channels == 1 ? (32_000, 128_000) : (64_000, 192_000)
        }

        let safeBitrate = max(minBps, min(maxBps, requestedBitrate))
        return AACAudioSettingsPlan(sampleRate: clampedRate, channels: channels, bitrate: safeBitrate)
    }

    public static func computeVideoBitratePlan(
        targetBytes: Int64,
        durationSeconds: Double,
        naturalSize: CGSize,
        preset: VideoTranscodePreset,
        hasAudio: Bool,
        safetyFactor: Double = 0.88,
        maxDimensionOverride: Double? = nil,
        sourceVideoBitrate: Int? = nil,
        sourceAudioBitrate: Int? = nil
    ) -> VideoBitratePlan {
        let safeDuration = max(0.1, durationSeconds)
        let totalBps = (Double(max(1, targetBytes)) * 8.0 * safetyFactor) / safeDuration

        let rawAudioBitrate: Int
        if hasAudio {
            if totalBps >= 1_200_000 {
                rawAudioBitrate = 128_000
            } else if totalBps >= 500_000 {
                rawAudioBitrate = 96_000
            } else if totalBps >= 240_000 {
                rawAudioBitrate = 64_000
            } else {
                rawAudioBitrate = max(32_000, min(48_000, Int((totalBps * 0.28).rounded())))
            }
        } else {
            rawAudioBitrate = 0
        }

        let audioBitrate: Int
        if hasAudio {
            if let srcAudioBps = sourceAudioBitrate, srcAudioBps > 0 {
                audioBitrate = min(rawAudioBitrate, max(12_000, srcAudioBps))
            } else {
                audioBitrate = rawAudioBitrate
            }
        } else {
            audioBitrate = 0
        }

        let rawVideoBps = totalBps - Double(audioBitrate)
        let targetVideoBitrate = max(60_000, Int(rawVideoBps.rounded()))
        let videoBitrate: Int
        if let srcVideoBps = sourceVideoBitrate, srcVideoBps > 0 {
            videoBitrate = min(targetVideoBitrate, max(60_000, srcVideoBps))
        } else {
            videoBitrate = targetVideoBitrate
        }

        let srcW = max(16.0, Double(abs(naturalSize.width)))
        let srcH = max(16.0, Double(abs(naturalSize.height)))
        let srcMaxDim = max(srcW, srcH)

        let presetMaxDim: Double
        switch preset {
        case .hd720:
            presetMaxDim = 1280
        case .medium:
            presetMaxDim = 640
        case .highest:
            presetMaxDim = srcMaxDim
        }

        let bitrateMaxDim: Double
        if targetVideoBitrate < 220_000 {
            bitrateMaxDim = 360
        } else if targetVideoBitrate < 450_000 {
            bitrateMaxDim = 480
        } else if targetVideoBitrate < 900_000 {
            bitrateMaxDim = 640
        } else if targetVideoBitrate < 1_800_000 {
            bitrateMaxDim = 960
        } else {
            bitrateMaxDim = srcMaxDim
        }

        var capDim = min(srcMaxDim, min(presetMaxDim, bitrateMaxDim))
        if let overrideDim = maxDimensionOverride {
            capDim = min(capDim, max(160.0, overrideDim))
        }
        let scale = capDim < srcMaxDim ? (capDim / srcMaxDim) : 1.0

        func evenDim(_ value: Double) -> Int {
            let floored = Int(floor(value / 2.0)) * 2
            return max(64, floored)
        }

        let outW = evenDim(srcW * scale)
        let outH = evenDim(srcH * scale)

        return VideoBitratePlan(
            width: outW,
            height: outH,
            videoBitrate: videoBitrate,
            audioBitrate: audioBitrate
        )
    }

    private func exportVideoWithBitrateControl(
        inputURL: URL,
        requestedOutputURL: URL,
        safeOutputURL: URL,
        totalDuration: Double,
        targetBytes: Int64,
        options: VideoExportOptions,
        token: MediaExportCancellationToken,
        progress: (@Sendable (Double) -> Void)?,
        completion: @escaping @Sendable (Result<MediaExportResult, MediaArchiveError>) -> Void
    ) -> MediaExportCancellationToken {
        let startSec = max(0, options.trimStartSeconds ?? 0)
        let endSec: Double
        if let requestedEnd = options.trimEndSeconds {
            endSec = totalDuration > 0 ? min(requestedEnd, totalDuration) : requestedEnd
        } else {
            endSec = totalDuration
        }
        if endSec <= startSec {
            completion(.failure(.invalidTrimRange))
            return token
        }

        let effectiveDuration = max(0.1, endSec - startSec)
        let timeRange = CMTimeRange(
            start: CMTime(seconds: startSec, preferredTimescale: 600),
            duration: CMTime(seconds: endSec - startSec, preferredTimescale: 600)
        )

        let outputDir = safeOutputURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        } catch {
            completion(.failure(.fileOperationFailed(error.localizedDescription)))
            return token
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let asset = AVURLAsset(url: inputURL)
            guard let videoTrack = asset.tracks(withMediaType: .video).first else {
                completion(.failure(.noVideoTrack))
                return
            }
            let audioTrack = asset.tracks(withMediaType: .audio).first

            let sourceFileBytes = Int64((try? inputURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let rawAudioRate = audioTrack?.estimatedDataRate ?? 0
            let sourceAudioBitrate: Int? = (rawAudioRate.isFinite && rawAudioRate > 0) ? Int(rawAudioRate.rounded()) : nil

            let rawVideoRate = videoTrack.estimatedDataRate
            let sourceVideoBitrate: Int?
            if rawVideoRate.isFinite && rawVideoRate > 0 {
                sourceVideoBitrate = Int(rawVideoRate.rounded())
            } else if sourceFileBytes > 0 && totalDuration > 0 {
                let fileAvgBps = (Double(sourceFileBytes) * 8.0) / totalDuration
                let audioSub = Double(sourceAudioBitrate ?? 0)
                sourceVideoBitrate = max(60_000, Int(max(0, fileAvgBps - audioSub).rounded()))
            } else {
                sourceVideoBitrate = nil
            }

            let plan1 = Self.computeVideoBitratePlan(
                targetBytes: targetBytes,
                durationSeconds: effectiveDuration,
                naturalSize: videoTrack.naturalSize,
                preset: options.preset,
                hasAudio: audioTrack != nil,
                safetyFactor: 0.88,
                sourceVideoBitrate: sourceVideoBitrate,
                sourceAudioBitrate: sourceAudioBitrate
            )

            let staging1 = MediaArchiveFileSafety.makeStagingFileURL(in: outputDir, fileExtension: "mp4")
            var chosenStaging: URL? = nil
            defer {
                if fm.fileExists(atPath: staging1.path), chosenStaging != staging1 {
                    try? fm.removeItem(at: staging1)
                }
            }

            let pass1Result = self.runReaderWriterPass(
                asset: asset,
                videoTrack: videoTrack,
                audioTrack: audioTrack,
                timeRange: timeRange,
                plan: plan1,
                outputURL: staging1,
                token: token,
                progressRange: (0.0, 0.90),
                progress: progress
            )

            let pass1Bytes: Int64
            switch pass1Result {
            case .success(let bytes):
                pass1Bytes = bytes
                chosenStaging = staging1
            case .failure(let err):
                try? fm.removeItem(at: staging1)
                completion(.failure(err))
                return
            }

            var finalBytes = pass1Bytes
            var staging2: URL? = nil
            defer {
                if let s2 = staging2, fm.fileExists(atPath: s2.path), chosenStaging != s2 {
                    try? fm.removeItem(at: s2)
                }
            }

            // 1차 결과가 목표 용량을 초과했고 비트레이트/해상도를 더 낮출 여지가 있으면 1회 보정 인코딩 수행
            if pass1Bytes > targetBytes, !token.isCancelled {
                let ratio = Double(targetBytes) / Double(max(1, pass1Bytes))
                let adjustedSafety = max(0.18, min(0.78, 0.88 * ratio * 0.82))
                let currentMaxDim = Double(max(plan1.width, plan1.height))
                let reducedMaxDim = max(160.0, currentMaxDim * min(0.85, sqrt(max(0.15, ratio)) * 0.90))
                let plan2 = Self.computeVideoBitratePlan(
                    targetBytes: targetBytes,
                    durationSeconds: effectiveDuration,
                    naturalSize: videoTrack.naturalSize,
                    preset: options.preset,
                    hasAudio: audioTrack != nil,
                    safetyFactor: adjustedSafety,
                    maxDimensionOverride: reducedMaxDim,
                    sourceVideoBitrate: sourceVideoBitrate,
                    sourceAudioBitrate: sourceAudioBitrate
                )
                if plan2.videoBitrate < plan1.videoBitrate || plan2.width < plan1.width || plan2.height < plan1.height {
                    let s2 = MediaArchiveFileSafety.makeStagingFileURL(in: outputDir, fileExtension: "mp4")
                    staging2 = s2
                    let pass2Result = self.runReaderWriterPass(
                        asset: asset,
                        videoTrack: videoTrack,
                        audioTrack: audioTrack,
                        timeRange: timeRange,
                        plan: plan2,
                        outputURL: s2,
                        token: token,
                        progressRange: (0.90, 0.99),
                        progress: progress
                    )
                    switch pass2Result {
                    case .success(let bytes2):
                        if bytes2 > 0 && bytes2 < pass1Bytes {
                            chosenStaging = s2
                            finalBytes = bytes2
                            try? fm.removeItem(at: staging1)
                        } else {
                            try? fm.removeItem(at: s2)
                        }
                    case .failure(let err):
                        try? fm.removeItem(at: s2)
                        if err == .cancelled {
                            try? fm.removeItem(at: staging1)
                            completion(.failure(.cancelled))
                            return
                        }
                    }
                }
            }

            if token.isCancelled {
                if let chosen = chosenStaging { try? fm.removeItem(at: chosen) }
                if fm.fileExists(atPath: staging1.path) { try? fm.removeItem(at: staging1) }
                if let s2 = staging2, fm.fileExists(atPath: s2.path) { try? fm.removeItem(at: s2) }
                completion(.failure(.cancelled))
                return
            }

            guard let validStaging = chosenStaging else {
                completion(.failure(.outputVerificationFailed))
                return
            }

            let outAsset = AVURLAsset(url: validStaging)
            let outDuration = CMTimeGetSeconds(outAsset.duration)
            let hasVideo = !outAsset.tracks(withMediaType: .video).isEmpty
            let hasExpectedAudio = (audioTrack == nil) || !outAsset.tracks(withMediaType: .audio).isEmpty
            guard finalBytes > 0, hasVideo, hasExpectedAudio else {
                try? fm.removeItem(at: validStaging)
                completion(.failure(.outputVerificationFailed))
                return
            }

            let finalURL = MediaArchiveFileSafety.uniqueOutputURL(for: safeOutputURL)
            do {
                try fm.moveItem(at: validStaging, to: finalURL)
            } catch {
                try? fm.removeItem(at: validStaging)
                completion(.failure(.fileOperationFailed(error.localizedDescription)))
                return
            }

            // completion 호출 전 남은 임시 스테이징 파일을 모두 즉시 정리
            if fm.fileExists(atPath: staging1.path) { try? fm.removeItem(at: staging1) }
            if let s2 = staging2, fm.fileExists(atPath: s2.path) { try? fm.removeItem(at: s2) }

            var warnings: [MediaArchiveWarning] = []
            if finalBytes > targetBytes {
                warnings.append(.targetSizeMissed(targetBytes: targetBytes, actualBytes: finalBytes))
            }
            if finalURL.lastPathComponent != requestedOutputURL.standardizedFileURL.lastPathComponent {
                warnings.append(.renamedToAvoidOverwrite(
                    originalName: requestedOutputURL.lastPathComponent,
                    actualName: finalURL.lastPathComponent
                ))
            }

            progress?(1.0)
            completion(.success(MediaExportResult(
                outputURL: finalURL,
                outputBytes: finalBytes,
                durationSeconds: outDuration.isFinite ? max(0, outDuration) : 0,
                warnings: warnings
            )))
        }

        return token
    }

    private func runReaderWriterPass(
        asset: AVURLAsset,
        videoTrack: AVAssetTrack,
        audioTrack: AVAssetTrack?,
        timeRange: CMTimeRange,
        plan: VideoBitratePlan,
        outputURL: URL,
        token: MediaExportCancellationToken,
        progressRange: (Double, Double),
        progress: (@Sendable (Double) -> Void)?
    ) -> Result<Int64, MediaArchiveError> {
        if token.isCancelled {
            return .failure(.cancelled)
        }

        let reader: AVAssetReader
        let writer: AVAssetWriter
        do {
            reader = try AVAssetReader(asset: asset)
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            return .failure(.exportFailed(error.localizedDescription))
        }

        let fm = FileManager.default
        let writerTempDir = fm.temporaryDirectory.appendingPathComponent("modiv-avwriter-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: writerTempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: writerTempDir) }

        reader.timeRange = timeRange
        writer.shouldOptimizeForNetworkUse = true
        writer.directoryForTemporaryFiles = writerTempDir

        // Video reader/writer setup
        let readerVideoSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        ]
        let readerVideoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: readerVideoSettings)
        readerVideoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(readerVideoOutput) else {
            return .failure(.exportFailed("Cannot add video reader output"))
        }
        reader.add(readerVideoOutput)

        let nominalFPS = videoTrack.nominalFrameRate > 0 ? Int(videoTrack.nominalFrameRate.rounded()) : 30
        let maxBytesPerSec = max(10_000, Int((Double(plan.videoBitrate) / 8.0) * 1.12))
        let writerVideoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: plan.width,
            AVVideoHeightKey: plan.height,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: plan.videoBitrate,
                kVTCompressionPropertyKey_DataRateLimits as String: [maxBytesPerSec, 1.0],
                AVVideoExpectedSourceFrameRateKey: max(1, nominalFPS),
                AVVideoMaxKeyFrameIntervalKey: max(30, nominalFPS * 2),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264MainAutoLevel
            ]
        ]
        let writerVideoInput = AVAssetWriterInput(mediaType: .video, outputSettings: writerVideoSettings)
        writerVideoInput.expectsMediaDataInRealTime = false
        writerVideoInput.transform = videoTrack.preferredTransform
        guard writer.canAdd(writerVideoInput) else {
            return .failure(.exportFailed("Cannot add video writer input"))
        }
        writer.add(writerVideoInput)

        // Optional Audio reader/writer setup (never silently drop audio if an audio track exists)
        var readerAudioOutput: AVAssetReaderTrackOutput?
        var writerAudioInput: AVAssetWriterInput?
        if let audioTrack {
            var sourceSampleRate: Double = 44_100
            var sourceChannels: Int = 2
            if let descAny = audioTrack.formatDescriptions.first {
                let desc = descAny as! CMAudioFormatDescription
                if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                    if asbd.mSampleRate > 0 { sourceSampleRate = asbd.mSampleRate }
                    if asbd.mChannelsPerFrame > 0 { sourceChannels = Int(asbd.mChannelsPerFrame) }
                }
            }

            let requestedAudioBitrate = plan.audioBitrate > 0 ? plan.audioBitrate : 64_000
            var aacPlan = Self.resolveCompatibleAACSettings(
                sourceSampleRate: sourceSampleRate,
                sourceChannels: sourceChannels,
                requestedBitrate: requestedAudioBitrate
            )

            var writerAudioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: aacPlan.sampleRate,
                AVNumberOfChannelsKey: aacPlan.channels,
                AVEncoderBitRateKey: aacPlan.bitrate
            ]

            if !writer.canApply(outputSettings: writerAudioSettings, forMediaType: .audio) {
                let fallbackBitrate = aacPlan.channels == 1 ? 64_000 : 96_000
                aacPlan = AACAudioSettingsPlan(sampleRate: 44_100, channels: aacPlan.channels, bitrate: fallbackBitrate)
                writerAudioSettings = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: aacPlan.sampleRate,
                    AVNumberOfChannelsKey: aacPlan.channels,
                    AVEncoderBitRateKey: aacPlan.bitrate
                ]
            }

            guard writer.canApply(outputSettings: writerAudioSettings, forMediaType: .audio) else {
                return .failure(.exportFailed("Incompatible AAC audio settings for export"))
            }

            let readerAudioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: aacPlan.sampleRate,
                AVNumberOfChannelsKey: aacPlan.channels,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let rAudio = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: readerAudioSettings)
            rAudio.alwaysCopiesSampleData = false

            let wAudio = AVAssetWriterInput(mediaType: .audio, outputSettings: writerAudioSettings)
            wAudio.expectsMediaDataInRealTime = false

            guard reader.canAdd(rAudio), writer.canAdd(wAudio) else {
                return .failure(.exportFailed("Cannot add audio reader/writer track"))
            }
            reader.add(rAudio)
            writer.add(wAudio)
            readerAudioOutput = rAudio
            writerAudioInput = wAudio
        }

        token.setCancelHandler {
            reader.cancelReading()
            writer.cancelWriting()
        }

        guard reader.startReading() else {
            return .failure(.exportFailed(reader.error?.localizedDescription ?? "AVAssetReader failed to start"))
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            return .failure(.exportFailed(writer.error?.localizedDescription ?? "AVAssetWriter failed to start"))
        }

        writer.startSession(atSourceTime: timeRange.start)

        let group = DispatchGroup()
        let startSec = CMTimeGetSeconds(timeRange.start)
        let durSec = max(0.1, CMTimeGetSeconds(timeRange.duration))
        let pMin = progressRange.0
        let pSpan = max(0, progressRange.1 - progressRange.0)

        // Video pumping
        group.enter()
        let videoQueue = DispatchQueue(label: "modiv.mediaconv.video.pump")
        var videoDone = false
        var lastReportedFraction: Double = -1
        writerVideoInput.requestMediaDataWhenReady(on: videoQueue) {
            while writerVideoInput.isReadyForMoreMediaData && !videoDone {
                if token.isCancelled {
                    videoDone = true
                    writerVideoInput.markAsFinished()
                    reader.cancelReading()
                    group.leave()
                    return
                }
                if let sample = readerVideoOutput.copyNextSampleBuffer() {
                    if let progress {
                        let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
                        if pts.isFinite {
                            let localFrac = max(0, min(1, (pts - startSec) / durSec))
                            if localFrac - lastReportedFraction >= 0.02 {
                                lastReportedFraction = localFrac
                                progress(pMin + pSpan * localFrac)
                            }
                        }
                    }
                    if !writerVideoInput.append(sample) {
                        videoDone = true
                        writerVideoInput.markAsFinished()
                        reader.cancelReading()
                        group.leave()
                        return
                    }
                } else {
                    videoDone = true
                    writerVideoInput.markAsFinished()
                    group.leave()
                    return
                }
            }
        }

        // Audio pumping
        if let rAudio = readerAudioOutput, let wAudio = writerAudioInput {
            group.enter()
            let audioQueue = DispatchQueue(label: "modiv.mediaconv.audio.pump")
            var audioDone = false
            wAudio.requestMediaDataWhenReady(on: audioQueue) {
                while wAudio.isReadyForMoreMediaData && !audioDone {
                    if token.isCancelled {
                        audioDone = true
                        wAudio.markAsFinished()
                        reader.cancelReading()
                        group.leave()
                        return
                    }
                    if let sample = rAudio.copyNextSampleBuffer() {
                        if !wAudio.append(sample) {
                            audioDone = true
                            wAudio.markAsFinished()
                            reader.cancelReading()
                            group.leave()
                            return
                        }
                    } else {
                        audioDone = true
                        wAudio.markAsFinished()
                        group.leave()
                        return
                    }
                }
            }
        }

        group.wait()

        if token.isCancelled {
            reader.cancelReading()
            writer.cancelWriting()
            return .failure(.cancelled)
        }

        if reader.status == .failed {
            writer.cancelWriting()
            return .failure(.exportFailed(reader.error?.localizedDescription ?? "AVAssetReader failed"))
        }

        let finishSema = DispatchSemaphore(value: 0)
        writer.finishWriting {
            finishSema.signal()
        }
        finishSema.wait()

        if token.isCancelled {
            return .failure(.cancelled)
        }

        guard writer.status == .completed else {
            return .failure(.exportFailed(writer.error?.localizedDescription ?? "AVAssetWriter status \(writer.status.rawValue)"))
        }

        let outBytes = Int64((try? outputURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard outBytes > 0 else {
            return .failure(.outputVerificationFailed)
        }
        return .success(outBytes)
    }

    /// 화이트리스트 Mac 트윅 키만 Apple 기본값으로 안전 복원한다.
    public func resetAllTweaksToAppleDefaults() -> Bool {
        let targets: [(String, String)] = [
            ("com.apple.screencapture", "type"),
            ("com.apple.screencapture", "disable-shadow"),
            ("com.apple.finder", "ShowPathbar"),
            ("com.apple.finder", "ShowStatusBar"),
            ("com.apple.dock", "autohide-delay"),
            ("-g", "AppleShowAllExtensions"),
            ("-g", "ApplePressAndHoldEnabled")
        ]
        for (domain, key) in targets {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
            task.arguments = ["delete", domain, key]
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            try? task.run()
            task.waitUntilExit()
        }
        return true
    }

    public func estimatedMemoryBytes() -> UInt64 {
        UInt64(14 * 1024)
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "mediaconv.status":
            let tw = readCurrentTweaks()
            return ["ok": true, "screenshot_format": tw.screenshotFormat]
        default:
            return ["ok": false, "error": "unknown_mediaconv_command", "command": command]
        }
    }
}
