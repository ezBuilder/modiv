import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Editable Annotation Project Persistence (CleanShot X style)

public enum CaptureAnnotationProjectError: Error, Sendable, Equatable {
    case fileTooLarge(bytes: Int, limit: Int)
    case imageTooLarge(bytes: Int, limit: Int)
    case tooManyAnnotations(count: Int, limit: Int)
    case corruptedData
    case unsupportedVersion(Int)
    case invalidImageData
    case invalidAnnotationData
    case cannotOverwriteImageFile
    case readFailed(String)
    case writeFailed(String)
}

/// Versioned, self-contained editable capture project storing the original image bytes,
/// annotation items, and optional presentation frame settings in a single file.
public struct CaptureAnnotationProject: Sendable, Equatable, Codable {
    public static let magicHeader: String = "modiv.capture.project"
    public static let currentFormatVersion: Int = 1
    public static let fileExtension: String = "modivcapture"
    public static let defaultMaxFileBytes: Int = 64 * 1024 * 1024
    public static let defaultMaxImageBytes: Int = 40 * 1024 * 1024
    public static let defaultMaxAnnotationCount: Int = 2000

    public let magic: String
    public let formatVersion: Int
    public let createdAt: Date
    public let imageData: Data
    public let elements: [CaptureAnnotationItem]
    public let framePreset: String?
    public let paddingAmount: Double?
    public let cornerRadiusAmount: Double?

    public init(
        magic: String = Self.magicHeader,
        formatVersion: Int = Self.currentFormatVersion,
        createdAt: Date = Date(),
        imageData: Data,
        elements: [CaptureAnnotationItem],
        framePreset: String? = nil,
        paddingAmount: Double? = nil,
        cornerRadiusAmount: Double? = nil
    ) {
        self.magic = magic
        self.formatVersion = formatVersion
        self.createdAt = createdAt
        self.imageData = imageData
        self.elements = elements
        self.framePreset = framePreset
        self.paddingAmount = paddingAmount
        self.cornerRadiusAmount = cornerRadiusAmount
    }

    /// Decodes the embedded original image bytes into a `CGImage`.
    public func decodedImage() -> CGImage? {
        Self.decodeImage(from: imageData)
    }

    fileprivate static func decodeImage(from data: Data) -> CGImage? {
        guard !data.isEmpty,
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(src) > 0,
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
              img.width > 0,
              img.height > 0 else {
            return nil
        }
        return img
    }
}

public enum CaptureAnnotationProjectStore {
    public static let protectedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "webp", "bmp"
    ]

    private struct HeaderProbe: Decodable {
        let magic: String?
        let formatVersion: Int?
    }

    /// Validates and encodes a project to versioned JSON data.
    public static func encode(
        _ project: CaptureAnnotationProject,
        maxFileBytes: Int = CaptureAnnotationProject.defaultMaxFileBytes,
        maxImageBytes: Int = CaptureAnnotationProject.defaultMaxImageBytes,
        maxAnnotationCount: Int = CaptureAnnotationProject.defaultMaxAnnotationCount
    ) throws -> Data {
        guard project.magic == CaptureAnnotationProject.magicHeader else {
            throw CaptureAnnotationProjectError.corruptedData
        }
        guard project.formatVersion == CaptureAnnotationProject.currentFormatVersion else {
            throw CaptureAnnotationProjectError.unsupportedVersion(project.formatVersion)
        }
        try validatePayload(
            project,
            maxImageBytes: maxImageBytes,
            maxAnnotationCount: maxAnnotationCount
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data: Data
        do {
            data = try encoder.encode(project)
        } catch {
            throw CaptureAnnotationProjectError.writeFailed(error.localizedDescription)
        }

        guard data.count <= maxFileBytes else {
            throw CaptureAnnotationProjectError.fileTooLarge(bytes: data.count, limit: maxFileBytes)
        }
        return data
    }

    /// Safely validates and decodes a project from raw bytes, rejecting oversized,
    /// corrupted, unsupported-version, or invalid-image payloads.
    public static func decode(
        data: Data,
        maxFileBytes: Int = CaptureAnnotationProject.defaultMaxFileBytes,
        maxImageBytes: Int = CaptureAnnotationProject.defaultMaxImageBytes,
        maxAnnotationCount: Int = CaptureAnnotationProject.defaultMaxAnnotationCount
    ) throws -> CaptureAnnotationProject {
        guard data.count <= maxFileBytes else {
            throw CaptureAnnotationProjectError.fileTooLarge(bytes: data.count, limit: maxFileBytes)
        }
        guard !data.isEmpty else {
            throw CaptureAnnotationProjectError.corruptedData
        }

        let probeDecoder = JSONDecoder()
        guard let probe = try? probeDecoder.decode(HeaderProbe.self, from: data) else {
            throw CaptureAnnotationProjectError.corruptedData
        }
        guard probe.magic == CaptureAnnotationProject.magicHeader else {
            throw CaptureAnnotationProjectError.corruptedData
        }
        guard let version = probe.formatVersion else {
            throw CaptureAnnotationProjectError.corruptedData
        }
        guard version == CaptureAnnotationProject.currentFormatVersion else {
            throw CaptureAnnotationProjectError.unsupportedVersion(version)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let project: CaptureAnnotationProject
        do {
            project = try decoder.decode(CaptureAnnotationProject.self, from: data)
        } catch {
            throw CaptureAnnotationProjectError.corruptedData
        }

        try validatePayload(
            project,
            maxImageBytes: maxImageBytes,
            maxAnnotationCount: maxAnnotationCount
        )
        return project
    }

    /// Atomically saves a project file. Refuses to overwrite `originalImageURL` or any image file path.
    public static func save(
        _ project: CaptureAnnotationProject,
        to url: URL,
        originalImageURL: URL? = nil,
        maxFileBytes: Int = CaptureAnnotationProject.defaultMaxFileBytes,
        maxImageBytes: Int = CaptureAnnotationProject.defaultMaxImageBytes,
        maxAnnotationCount: Int = CaptureAnnotationProject.defaultMaxAnnotationCount
    ) throws {
        if let originalURL = originalImageURL {
            let destPath = url.standardizedFileURL.resolvingSymlinksInPath().path
            let origPath = originalURL.standardizedFileURL.resolvingSymlinksInPath().path
            if destPath == origPath {
                throw CaptureAnnotationProjectError.cannotOverwriteImageFile
            }
        }
        let ext = url.pathExtension.lowercased()
        if protectedImageExtensions.contains(ext) {
            throw CaptureAnnotationProjectError.cannotOverwriteImageFile
        }

        let data = try encode(
            project,
            maxFileBytes: maxFileBytes,
            maxImageBytes: maxImageBytes,
            maxAnnotationCount: maxAnnotationCount
        )

        do {
            try data.write(to: url, options: [.atomic])
        } catch {
            throw CaptureAnnotationProjectError.writeFailed(error.localizedDescription)
        }
    }

    /// Reads and validates a project file from disk, enforcing `maxFileBytes` before reading full contents.
    public static func load(
        from url: URL,
        maxFileBytes: Int = CaptureAnnotationProject.defaultMaxFileBytes,
        maxImageBytes: Int = CaptureAnnotationProject.defaultMaxImageBytes,
        maxAnnotationCount: Int = CaptureAnnotationProject.defaultMaxAnnotationCount
    ) throws -> CaptureAnnotationProject {
        let reportedSize: Int?
        if let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize {
            reportedSize = size
        } else if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? NSNumber {
            reportedSize = size.intValue
        } else {
            reportedSize = nil
        }

        if let size = reportedSize, size > maxFileBytes {
            throw CaptureAnnotationProjectError.fileTooLarge(bytes: size, limit: maxFileBytes)
        }

        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw CaptureAnnotationProjectError.readFailed(error.localizedDescription)
        }

        return try decode(
            data: data,
            maxFileBytes: maxFileBytes,
            maxImageBytes: maxImageBytes,
            maxAnnotationCount: maxAnnotationCount
        )
    }

    /// Encodes a `CGImage` to lossless PNG bytes suitable for embedding inside a project file.
    public static func encodePNG(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    private static func validatePayload(
        _ project: CaptureAnnotationProject,
        maxImageBytes: Int,
        maxAnnotationCount: Int
    ) throws {
        guard project.elements.count <= maxAnnotationCount else {
            throw CaptureAnnotationProjectError.tooManyAnnotations(
                count: project.elements.count,
                limit: maxAnnotationCount
            )
        }
        for item in project.elements {
            guard item.start.x.isFinite,
                  item.start.y.isFinite,
                  item.end.x.isFinite,
                  item.end.y.isFinite,
                  item.strokeWidth.isFinite,
                  item.strokeWidth > 0 else {
                throw CaptureAnnotationProjectError.invalidAnnotationData
            }
        }
        if let pad = project.paddingAmount, (!pad.isFinite || pad < 0) {
            throw CaptureAnnotationProjectError.invalidAnnotationData
        }
        if let radius = project.cornerRadiusAmount, (!radius.isFinite || radius < 0) {
            throw CaptureAnnotationProjectError.invalidAnnotationData
        }

        guard !project.imageData.isEmpty else {
            throw CaptureAnnotationProjectError.invalidImageData
        }
        guard project.imageData.count <= maxImageBytes else {
            throw CaptureAnnotationProjectError.imageTooLarge(
                bytes: project.imageData.count,
                limit: maxImageBytes
            )
        }
        guard CaptureAnnotationProject.decodeImage(from: project.imageData) != nil else {
            throw CaptureAnnotationProjectError.invalidImageData
        }
    }
}
