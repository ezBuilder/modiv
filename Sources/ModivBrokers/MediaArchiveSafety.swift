import Foundation
#if canImport(Darwin)
import Darwin
#endif

// MARK: - Errors & Warnings

public enum ZipBombReason: Sendable, Equatable {
    case tooManyEntries(count: Int, limit: Int)
    case totalUncompressedTooLarge(bytes: Int64, limit: Int64)
    case suspiciousCompressionRatio(ratio: Double, limit: Double)
    case insufficientDiskSpace(requiredBytes: Int64, availableBytes: Int64)
}

public enum MediaArchiveWarning: Sendable, Equatable {
    case multiFrameDropped(sourceFrames: Int)
    case targetSizeMissed(targetBytes: Int64, actualBytes: Int64)
    case renamedToAvoidOverwrite(originalName: String, actualName: String)
    case subtitlesDroppedForContainer(container: String, count: Int)
}

public enum MediaArchiveError: Error, LocalizedError, Sendable, Equatable {
    case inputNotFound
    case sameInputAndOutput
    case outputInsideSourceDirectory
    case unsupportedFormat(String)
    case noVideoTrack
    case noAudioTrack
    case subtitleNotSupportedByContainer(String)
    case invalidTrimRange
    case invalidSplitRange
    case mergeRequiresTwoClips
    case imageDecodeFailed
    case imageEncodeFailed
    case outputVerificationFailed
    case archiveCreationFailed(String)
    case archiveUnreadable(String)
    case archiveEmpty
    case archiveEncrypted
    case archivePasswordRequired
    case archiveWrongPassword
    case archiveEncryptionUnsupported(String)
    case archivePasswordFormatUnsupported
    case archivePasswordInvalid
    case archiveUnsafePath([String])
    case archiveContainsSymlinks([String])
    case archiveBombDetected(ZipBombReason)
    case archiveExtractionFailed(String)
    case exportFailed(String)
    case cancelled
    case fileOperationFailed(String)

    public var localizationKey: String {
        switch self {
        case .inputNotFound: return "mediaconv.error.input_not_found"
        case .sameInputAndOutput: return "mediaconv.error.same_input_output"
        case .outputInsideSourceDirectory: return "mediaconv.error.output_inside_source"
        case .unsupportedFormat: return "mediaconv.error.unsupported_format"
        case .noVideoTrack: return "mediaconv.error.no_video_track"
        case .noAudioTrack: return "mediaconv.error.no_audio_track"
        case .subtitleNotSupportedByContainer: return "mediaconv.error.subtitle_container_unsupported"
        case .invalidTrimRange: return "mediaconv.error.invalid_trim_range"
        case .invalidSplitRange: return "mediaconv.error.invalid_split_range"
        case .mergeRequiresTwoClips: return "mediaconv.error.merge_requires_two"
        case .imageDecodeFailed: return "mediaconv.error.image_decode"
        case .imageEncodeFailed: return "mediaconv.error.image_encode"
        case .outputVerificationFailed: return "mediaconv.error.verify_failed"
        case .archiveCreationFailed: return "mediaconv.error.archive_create"
        case .archiveUnreadable: return "mediaconv.error.archive_unreadable"
        case .archiveEmpty: return "mediaconv.error.archive_empty"
        case .archiveEncrypted: return "mediaconv.error.archive_encrypted"
        case .archivePasswordRequired: return "mediaconv.error.archive_password_required"
        case .archiveWrongPassword: return "mediaconv.error.archive_wrong_password"
        case .archiveEncryptionUnsupported: return "mediaconv.error.archive_encryption_unsupported"
        case .archivePasswordFormatUnsupported: return "mediaconv.error.archive_password_format_unsupported"
        case .archivePasswordInvalid: return "mediaconv.error.archive_password_invalid"
        case .archiveUnsafePath: return "mediaconv.error.archive_unsafe_path"
        case .archiveContainsSymlinks: return "mediaconv.error.archive_symlinks"
        case .archiveBombDetected: return "mediaconv.error.archive_bomb"
        case .archiveExtractionFailed: return "mediaconv.error.archive_extract"
        case .exportFailed: return "mediaconv.error.export_failed"
        case .cancelled: return "mediaconv.error.cancelled"
        case .fileOperationFailed: return "mediaconv.error.file_op"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .inputNotFound:
            return "Input file does not exist."
        case .sameInputAndOutput:
            return "Output path resolves to the same file as the input."
        case .outputInsideSourceDirectory:
            return "Archive output cannot be placed inside the source folder."
        case .unsupportedFormat(let detail):
            return detail.isEmpty ? "Unsupported media format." : "Unsupported format: \(detail)"
        case .noVideoTrack:
            return "No video track found in input file."
        case .noAudioTrack:
            return "No audio track found in input file."
        case .subtitleNotSupportedByContainer(let container):
            return "The \(container.uppercased()) container does not support subtitle tracks."
        case .invalidTrimRange:
            return "Invalid trim start or end time."
        case .invalidSplitRange:
            return "Invalid split time range."
        case .mergeRequiresTwoClips:
            return "Select at least two media clips to merge."
        case .imageDecodeFailed:
            return "Failed to decode input image."
        case .imageEncodeFailed:
            return "Failed to encode output image."
        case .outputVerificationFailed:
            return "Output file verification failed."
        case .archiveCreationFailed(let detail):
            return detail.isEmpty ? "Failed to create archive." : "Archive creation failed: \(detail)"
        case .archiveUnreadable(let detail):
            return detail.isEmpty ? "Archive could not be read." : "Archive unreadable: \(detail)"
        case .archiveEmpty:
            return "Archive contains no entries."
        case .archiveEncrypted:
            return "This ZIP archive is encrypted. Enter the password to extract it (ZipCrypto supported)."
        case .archivePasswordRequired:
            return "Enter a password to extract this encrypted ZIP archive."
        case .archiveWrongPassword:
            return "The ZIP password is incorrect."
        case .archiveEncryptionUnsupported(let scheme):
            return "Unsupported ZIP encryption format: \(scheme). Only standard ZipCrypto is supported."
        case .archivePasswordInvalid:
            return "Use a password of up to 79 bytes without control characters."
        case .archivePasswordFormatUnsupported:
            return "Password protection is only supported for clean ZIP archives, not TAR.GZ."
        case .archiveUnsafePath:
            return "Archive contains unsafe traversal paths."
        case .archiveContainsSymlinks:
            return "Archive contains symbolic links."
        case .archiveBombDetected(let reason):
            switch reason {
            case .tooManyEntries(let count, let limit):
                return "Archive has too many entries (\(count) > \(limit))."
            case .totalUncompressedTooLarge(let bytes, let limit):
                return "Uncompressed size (\(bytes) B) exceeds limit (\(limit) B)."
            case .suspiciousCompressionRatio(let ratio, let limit):
                return String(format: "Suspicious compression ratio (%.1fx > %.1fx).", ratio, limit)
            case .insufficientDiskSpace(let required, let available):
                return "Insufficient disk space (need \(required) B, available \(available) B)."
            }
        case .archiveExtractionFailed(let detail):
            return detail.isEmpty ? "Archive extraction failed." : "Archive extraction failed: \(detail)"
        case .exportFailed(let detail):
            return detail.isEmpty ? "Media export failed." : "Media export failed: \(detail)"
        case .cancelled:
            return "Operation was cancelled."
        case .fileOperationFailed(let detail):
            return detail.isEmpty ? "File operation failed." : detail
        }
    }
}

// MARK: - File Protection & Atomic Staging

public enum MediaArchiveFileSafety {
    private static let compoundExtensions: [String] = [
        "tar.gz", "tar.bz2", "tar.xz", "tar.zst"
    ]

    /// 두 URL이 심볼릭 링크·하드링크·대소문자 무시 파일시스템을 포함해 같은 파일을 가리키는지 판별한다.
    public static func areSameFile(_ a: URL, _ b: URL) -> Bool {
        let stdA = a.standardizedFileURL
        let stdB = b.standardizedFileURL

        // 1) 둘 다 실제로 존재하면 POSIX stat(st_dev, st_ino)로 정확히 비교 (심볼릭/하드링크/대소문자 포함)
        var stA = stat()
        var stB = stat()
        let existsA = stat(stdA.path, &stA) == 0
        let existsB = stat(stdB.path, &stB) == 0
        if existsA && existsB {
            if stA.st_dev == stB.st_dev && stA.st_ino == stB.st_ino {
                return true
            }
        }

        // 2) 경로 기반 비교 (존재하지 않는 출력 경로라도 부모 심볼릭 링크와 대소문자 무시 볼륨을 반영)
        let resolvedA = resolvePathThroughExistingAncestors(stdA)
        let resolvedB = resolvePathThroughExistingAncestors(stdB)
        if resolvedA == resolvedB {
            return true
        }

        // 대소문자 무시 파일시스템(macOS 기본 APFS 등) 체크
        let caseSensitiveA = isVolumeCaseSensitive(for: stdA)
        let caseSensitiveB = isVolumeCaseSensitive(for: stdB)
        if !caseSensitiveA || !caseSensitiveB {
            if resolvedA.lowercased() == resolvedB.lowercased() {
                return true
            }
        }
        return false
    }

    /// child가 parent 디렉토리 내부에 위치하는지 판별한다.
    public static func isSubpath(_ child: URL, of parent: URL) -> Bool {
        let rParent = resolvePathThroughExistingAncestors(parent.standardizedFileURL)
        let rChild = resolvePathThroughExistingAncestors(child.standardizedFileURL)
        let caseSensitive = isVolumeCaseSensitive(for: parent)
        let normParent = (caseSensitive ? rParent : rParent.lowercased()).hasSuffix("/")
            ? (caseSensitive ? rParent : rParent.lowercased())
            : (caseSensitive ? rParent : rParent.lowercased()) + "/"
        let normChild = caseSensitive ? rChild : rChild.lowercased()
        return normChild.hasPrefix(normParent)
    }

    /// 존재하는 가장 가까운 조상 디렉토리까지 심볼릭 링크를 해소한 표준 경로 문자열을 반환한다.
    private static func resolvePathThroughExistingAncestors(_ url: URL) -> String {
        let fm = FileManager.default
        var current = url.standardizedFileURL
        var trailingComponents: [String] = []
        while !fm.fileExists(atPath: current.path) {
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            trailingComponents.append(current.lastPathComponent)
            current = parent
        }
        var resolved = current.resolvingSymlinksInPath().standardizedFileURL
        for comp in trailingComponents.reversed() {
            resolved.appendPathComponent(comp)
        }
        return resolved.standardizedFileURL.path
    }

    private static func isVolumeCaseSensitive(for url: URL) -> Bool {
        let fm = FileManager.default
        var probe = url.standardizedFileURL
        while !fm.fileExists(atPath: probe.path) {
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path { break }
            probe = parent
        }
        if let vals = try? probe.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]),
           let sensitive = vals.volumeSupportsCaseSensitiveNames {
            return sensitive
        }
        return false // macOS 기본값은 case-insensitive
    }

    public static func splitFileNameAndExtension(_ fileName: String) -> (stem: String, ext: String) {
        let lower = fileName.lowercased()
        for compound in compoundExtensions {
            let suffix = "." + compound
            if lower.hasSuffix(suffix) && fileName.count > suffix.count {
                let stemEnd = fileName.index(fileName.endIndex, offsetBy: -suffix.count)
                let stem = String(fileName[..<stemEnd])
                let ext = String(fileName[fileName.index(after: stemEnd)...])
                return (stem, ext)
            }
        }
        let ns = fileName as NSString
        let ext = ns.pathExtension
        if ext.isEmpty {
            return (fileName, "")
        }
        let stem = ns.deletingPathExtension
        return (stem, ext)
    }

    /// 이미 파일/디렉토리가 존재하면 기존 파일을 덮어쓰지 않고 겹치지 않는 새 URL을 반환한다.
    public static func uniqueOutputURL(for requestedURL: URL, fileManager: FileManager = .default) -> URL {
        let std = requestedURL.standardizedFileURL
        if !fileManager.fileExists(atPath: std.path) {
            return std
        }
        let dir = std.deletingLastPathComponent()
        let (stem, ext) = splitFileNameAndExtension(std.lastPathComponent)
        for index in 1...10_000 {
            let candidateName = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
            let candidate = dir.appendingPathComponent(candidateName)
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        let fallbackName = ext.isEmpty
            ? "\(stem)-\(UUID().uuidString.prefix(8))"
            : "\(stem)-\(UUID().uuidString.prefix(8)).\(ext)"
        return dir.appendingPathComponent(fallbackName)
    }

    /// 해제 대상 폴더가 존재하지 않거나 비어 있으면 그대로 쓰고, 기존 파일이 들어 있으면 겹치지 않는 새 폴더 URL을 반환한다.
    public static func uniqueDirectoryURL(for requestedDir: URL, fileManager: FileManager = .default) -> URL {
        let std = requestedDir.standardizedFileURL
        var isDir: ObjCBool = false
        if !fileManager.fileExists(atPath: std.path, isDirectory: &isDir) {
            return std
        }
        if isDir.boolValue,
           let contents = try? fileManager.contentsOfDirectory(atPath: std.path),
           contents.isEmpty {
            return std
        }
        let parent = std.deletingLastPathComponent()
        let baseName = std.lastPathComponent
        for index in 1...10_000 {
            let candidate = parent.appendingPathComponent("\(baseName) (\(index))", isDirectory: true)
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return parent.appendingPathComponent("\(baseName)-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    /// 원본과 출력이 같은 파일이면 거절하고, 기존 파일이 있으면 겹치지 않는 새 경로를 반환한다.
    public static func resolveSafeOutputURL(
        inputURL: URL?,
        requestedOutputURL: URL,
        fileManager: FileManager = .default
    ) -> Result<URL, MediaArchiveError> {
        if let inputURL, areSameFile(inputURL, requestedOutputURL) {
            return .failure(.sameInputAndOutput)
        }
        let unique = uniqueOutputURL(for: requestedOutputURL, fileManager: fileManager)
        if let inputURL, areSameFile(inputURL, unique) {
            return .failure(.sameInputAndOutput)
        }
        return .success(unique)
    }

    /// 출력 대상과 같은 폴더에 충돌 없는 임시 스테이징 파일 경로를 생성한다 (파일 자체는 생성하지 않음).
    public static func makeStagingFileURL(in directory: URL, fileExtension: String) -> URL {
        let token = UUID().uuidString.lowercased()
        let ext = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let name = ext.isEmpty ? ".modiv-tmp-\(token)" : ".modiv-tmp-\(token).\(ext)"
        return directory.standardizedFileURL.appendingPathComponent(name)
    }

    /// 해제 대상의 부모 폴더에 충돌 없는 임시 스테이징 디렉토리 경로를 생성한다.
    public static func makeStagingDirectoryURL(in parentDirectory: URL) -> URL {
        let token = UUID().uuidString.lowercased()
        return parentDirectory.standardizedFileURL.appendingPathComponent(".modiv-extract-\(token)", isDirectory: true)
    }

    public static func availableDiskBytes(at url: URL) -> Int64? {
        let fm = FileManager.default
        var probe = url.standardizedFileURL
        while !fm.fileExists(atPath: probe.path) {
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path { break }
            probe = parent
        }
        if let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let important = values.volumeAvailableCapacityForImportantUsage {
            return important
        }
        if let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
           let cap = values.volumeAvailableCapacity {
            return Int64(cap)
        }
        return nil
    }
}

// MARK: - Unified ZIP Inspection (Central Directory Parser + Bomb/Symlink/Encryption/Zip-Slip Guard)

public struct ZipSafetyLimits: Sendable, Equatable {
    public let maxEntryCount: Int
    public let maxTotalUncompressedBytes: Int64
    public let maxCompressionRatio: Double
    public let minBytesForRatioCheck: Int64
    public let minFreeDiskHeadroomBytes: Int64

    public static let `default` = ZipSafetyLimits(
        maxEntryCount: 10_000,
        maxTotalUncompressedBytes: 2 * 1024 * 1024 * 1024, // 2 GiB
        maxCompressionRatio: 100.0,
        minBytesForRatioCheck: 10 * 1024 * 1024, // 10 MiB 이상일 때만 압축률 의심
        minFreeDiskHeadroomBytes: 64 * 1024 * 1024 // 64 MiB 여유 공간
    )

    public init(
        maxEntryCount: Int = 10_000,
        maxTotalUncompressedBytes: Int64 = 2 * 1024 * 1024 * 1024,
        maxCompressionRatio: Double = 100.0,
        minBytesForRatioCheck: Int64 = 10 * 1024 * 1024,
        minFreeDiskHeadroomBytes: Int64 = 64 * 1024 * 1024
    ) {
        self.maxEntryCount = maxEntryCount
        self.maxTotalUncompressedBytes = maxTotalUncompressedBytes
        self.maxCompressionRatio = maxCompressionRatio
        self.minBytesForRatioCheck = minBytesForRatioCheck
        self.minFreeDiskHeadroomBytes = minFreeDiskHeadroomBytes
    }
}

public struct ZipEntryMetadata: Sendable, Equatable {
    public let name: String
    public let compressedSize: Int64
    public let uncompressedSize: Int64
    public let isEncrypted: Bool
    public let isAESEncrypted: Bool
    public let compressionMethod: UInt16
    public let isSymlink: Bool
    public let isDirectory: Bool

    public init(
        name: String,
        compressedSize: Int64,
        uncompressedSize: Int64,
        isEncrypted: Bool,
        isSymlink: Bool,
        isDirectory: Bool,
        isAESEncrypted: Bool = false,
        compressionMethod: UInt16 = 0
    ) {
        self.name = name
        self.compressedSize = compressedSize
        self.uncompressedSize = uncompressedSize
        self.isEncrypted = isEncrypted
        self.isAESEncrypted = isAESEncrypted
        self.compressionMethod = compressionMethod
        self.isSymlink = isSymlink
        self.isDirectory = isDirectory
    }
}

public enum ZipInspectionStatus: Sendable, Equatable {
    case safe
    case empty
    case unreadable(String)
    case encrypted
    case unsupportedEncryption(String)
    case unsafePath([String])
    case containsSymlinks([String])
    case bombDetected(ZipBombReason)
}

public struct ZipInspectionReport: Sendable, Equatable {
    public let archiveURL: URL
    public let status: ZipInspectionStatus
    public let entries: [ZipEntryMetadata]
    public let totalCompressedBytes: Int64
    public let totalUncompressedBytes: Int64
    public let hasAESEncryption: Bool

    public var entryNames: [String] { entries.map(\.name) }
    public var hasEncryptedEntries: Bool { entries.contains(where: \.isEncrypted) }
    public var isSafeToExtract: Bool { status == .safe }
    public var isSafeToExtractWithPassword: Bool { status == .encrypted && !hasAESEncryption }

    public var blockingError: MediaArchiveError? {
        switch status {
        case .safe: return nil
        case .empty: return .archiveEmpty
        case .unreadable(let msg): return .archiveUnreadable(msg)
        case .encrypted: return .archiveEncrypted
        case .unsupportedEncryption(let scheme): return .archiveEncryptionUnsupported(scheme)
        case .unsafePath(let paths): return .archiveUnsafePath(paths)
        case .containsSymlinks(let links): return .archiveContainsSymlinks(links)
        case .bombDetected(let reason): return .archiveBombDetected(reason)
        }
    }

    public init(
        archiveURL: URL,
        status: ZipInspectionStatus,
        entries: [ZipEntryMetadata],
        totalCompressedBytes: Int64,
        totalUncompressedBytes: Int64,
        hasAESEncryption: Bool = false
    ) {
        self.archiveURL = archiveURL
        self.status = status
        self.entries = entries
        self.totalCompressedBytes = totalCompressedBytes
        self.totalUncompressedBytes = totalUncompressedBytes
        self.hasAESEncryption = hasAESEncryption
    }
}

public enum ZipCentralDirectoryInspector {
    private static let eocdSignature: UInt32 = 0x0605_4b50
    private static let cdSignature: UInt32 = 0x0201_4b50
    private static let zip64LocatorSignature: UInt32 = 0x0706_4b50
    private static let zip64EocdSignature: UInt32 = 0x0606_4b50

    public static func inspect(
        archiveURL: URL,
        destinationDir: URL? = nil,
        limits: ZipSafetyLimits = .default,
        availableDiskBytesOverride: Int64? = nil,
        allowEncrypted: Bool = false
    ) -> ZipInspectionReport {
        let stdURL = archiveURL.standardizedFileURL
        guard FileManager.default.fileExists(atPath: stdURL.path) else {
            return ZipInspectionReport(archiveURL: stdURL, status: .unreadable("File not found"), entries: [], totalCompressedBytes: 0, totalUncompressedBytes: 0)
        }

        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: stdURL)
        } catch {
            return ZipInspectionReport(archiveURL: stdURL, status: .unreadable(error.localizedDescription), entries: [], totalCompressedBytes: 0, totalUncompressedBytes: 0)
        }
        defer { try? handle.close() }

        let fileSize: UInt64
        do {
            fileSize = try handle.seekToEnd()
        } catch {
            return ZipInspectionReport(archiveURL: stdURL, status: .unreadable(error.localizedDescription), entries: [], totalCompressedBytes: 0, totalUncompressedBytes: 0)
        }

        guard fileSize >= 22 else {
            return ZipInspectionReport(archiveURL: stdURL, status: .unreadable("Not a valid ZIP archive"), entries: [], totalCompressedBytes: 0, totalUncompressedBytes: 0)
        }

        // EOCD는 끝에서 최대 65,557바이트(22 + 65535 comment) 안에 존재한다.
        let tailLen = min(fileSize, 65_557)
        let tailStart = fileSize - tailLen
        guard let tailData = readBytes(handle: handle, offset: tailStart, count: Int(tailLen)) else {
            return ZipInspectionReport(archiveURL: stdURL, status: .unreadable("Failed to read archive trailer"), entries: [], totalCompressedBytes: 0, totalUncompressedBytes: 0)
        }

        guard let eocdRelOffset = findEOCDOffset(in: tailData) else {
            return ZipInspectionReport(archiveURL: stdURL, status: .unreadable("Missing ZIP End of Central Directory"), entries: [], totalCompressedBytes: 0, totalUncompressedBytes: 0)
        }

        let eocdAbsOffset = tailStart + UInt64(eocdRelOffset)
        var entryCount = UInt64(readUInt16(tailData, at: eocdRelOffset + 10))
        var cdSize = UInt64(readUInt32(tailData, at: eocdRelOffset + 12))
        var cdOffset = UInt64(readUInt32(tailData, at: eocdRelOffset + 16))

        // ZIP64 EOCD 지원
        if entryCount == 0xFFFF || cdSize == 0xFFFF_FFFF || cdOffset == 0xFFFF_FFFF {
            if eocdAbsOffset >= 20,
               let locData = readBytes(handle: handle, offset: eocdAbsOffset - 20, count: 20),
               readUInt32(locData, at: 0) == zip64LocatorSignature {
                let zip64EocdOffset = readUInt64(locData, at: 8)
                if zip64EocdOffset + 56 <= fileSize,
                   let z64Data = readBytes(handle: handle, offset: zip64EocdOffset, count: 56),
                   readUInt32(z64Data, at: 0) == zip64EocdSignature {
                    entryCount = readUInt64(z64Data, at: 32)
                    cdSize = readUInt64(z64Data, at: 40)
                    cdOffset = readUInt64(z64Data, at: 48)
                }
            }
        }

        if entryCount == 0 {
            return ZipInspectionReport(archiveURL: stdURL, status: .empty, entries: [], totalCompressedBytes: 0, totalUncompressedBytes: 0)
        }

        // 항목 수 상한을 Central Directory 읽기 전에 1차 차단
        if entryCount > UInt64(limits.maxEntryCount) {
            return ZipInspectionReport(
                archiveURL: stdURL,
                status: .bombDetected(.tooManyEntries(count: Int(min(entryCount, UInt64(Int.max))), limit: limits.maxEntryCount)),
                entries: [],
                totalCompressedBytes: 0,
                totalUncompressedBytes: 0
            )
        }

        // Central Directory 경계 검사 및 최대 메모리 보호 (64 MiB 상한)
        guard cdOffset + cdSize <= fileSize, cdSize <= 64 * 1024 * 1024 else {
            return ZipInspectionReport(archiveURL: stdURL, status: .unreadable("Corrupted ZIP central directory"), entries: [], totalCompressedBytes: 0, totalUncompressedBytes: 0)
        }

        guard let cdData = readBytes(handle: handle, offset: cdOffset, count: Int(cdSize)) else {
            return ZipInspectionReport(archiveURL: stdURL, status: .unreadable("Failed to read ZIP central directory"), entries: [], totalCompressedBytes: 0, totalUncompressedBytes: 0)
        }

        var entries: [ZipEntryMetadata] = []
        entries.reserveCapacity(Int(min(entryCount, 4096)))

        var cursor = 0
        var totalCompressed: Int64 = 0
        var totalUncompressed: Int64 = 0
        var unsafePaths: [String] = []
        var symlinkPaths: [String] = []
        var hasEncrypted = false
        var hasAES = false

        while cursor + 46 <= cdData.count {
            let sig = readUInt32(cdData, at: cursor)
            guard sig == cdSignature else {
                return ZipInspectionReport(archiveURL: stdURL, status: .unreadable("Invalid central directory header"), entries: [], totalCompressedBytes: 0, totalUncompressedBytes: 0)
            }

            let versionMadeBy = readUInt16(cdData, at: cursor + 4)
            let flags = readUInt16(cdData, at: cursor + 8)
            let compressionMethod = readUInt16(cdData, at: cursor + 10)
            var compSize = UInt64(readUInt32(cdData, at: cursor + 20))
            var uncompSize = UInt64(readUInt32(cdData, at: cursor + 24))
            let nameLen = Int(readUInt16(cdData, at: cursor + 28))
            let extraLen = Int(readUInt16(cdData, at: cursor + 30))
            let commentLen = Int(readUInt16(cdData, at: cursor + 32))
            let externalAttr = readUInt32(cdData, at: cursor + 38)

            let recordEnd = cursor + 46 + nameLen + extraLen + commentLen
            guard recordEnd <= cdData.count else {
                return ZipInspectionReport(archiveURL: stdURL, status: .unreadable("Truncated central directory entry"), entries: [], totalCompressedBytes: 0, totalUncompressedBytes: 0)
            }

            let nameSlice = cdData.subdata(in: (cursor + 46)..<(cursor + 46 + nameLen))
            let isUTF8Flag = (flags & 0x0800) != 0
            let name = decodeZipFileName(nameSlice, utf8Flag: isUTF8Flag)

            let extraStart = cursor + 46 + nameLen
            let extraEnd = extraStart + extraLen

            // ZIP64 Extra Field 파싱 (headerID == 0x0001)
            if compSize == 0xFFFF_FFFF || uncompSize == 0xFFFF_FFFF {
                parseZip64ExtraField(cdData, range: extraStart..<extraEnd, uncompSize: &uncompSize, compSize: &compSize)
            }

            // WinZip AES Extra Field (headerID == 0x9901) 또는 compression method 99 감지
            let isAES = (compressionMethod == 99) || hasWinZipAESExtraField(cdData, range: extraStart..<extraEnd)
            let isEncrypted = ((flags & 0x0001) != 0) || isAES
            if isEncrypted { hasEncrypted = true }
            if isAES { hasAES = true }

            let unixMode = (externalAttr >> 16) & 0xFFFF
            let hostOS = versionMadeBy >> 8
            // Unix(3) 또는 macOS(19)에서 S_IFLNK (0o120000 == 0xA000) 확인
            let isSymlink = ((hostOS == 3 || hostOS == 19) && (unixMode & 0xF000) == 0xA000)
            let isDirectory = name.hasSuffix("/") || ((hostOS == 3 || hostOS == 19) && (unixMode & 0xF000) == 0x4000)

            let clampedComp = Int64(min(compSize, UInt64(Int64.max)))
            let clampedUncomp = Int64(min(uncompSize, UInt64(Int64.max)))

            let (nextComp, compOverflow) = totalCompressed.addingReportingOverflow(clampedComp)
            let (nextUncomp, uncompOverflow) = totalUncompressed.addingReportingOverflow(clampedUncomp)
            totalCompressed = compOverflow ? Int64.max : nextComp
            totalUncompressed = uncompOverflow ? Int64.max : nextUncomp

            let meta = ZipEntryMetadata(
                name: name,
                compressedSize: clampedComp,
                uncompressedSize: clampedUncomp,
                isEncrypted: isEncrypted,
                isSymlink: isSymlink,
                isDirectory: isDirectory,
                isAESEncrypted: isAES,
                compressionMethod: compressionMethod
            )
            entries.append(meta)

            if isUnsafeEntryPath(name) {
                unsafePaths.append(name)
            }
            if isSymlink {
                symlinkPaths.append(name)
            }

            cursor = recordEnd
        }

        if entries.isEmpty {
            return ZipInspectionReport(archiveURL: stdURL, status: .empty, entries: [], totalCompressedBytes: 0, totalUncompressedBytes: 0)
        }

        // 우선순위 판정: 위험 경로 -> 심볼릭 링크 -> 미지원 AES -> 압축 폭탄 -> (비밀번호 미지정 시) 암호화 -> 안전
        if !unsafePaths.isEmpty {
            return ZipInspectionReport(
                archiveURL: stdURL,
                status: .unsafePath(unsafePaths),
                entries: entries,
                totalCompressedBytes: totalCompressed,
                totalUncompressedBytes: totalUncompressed,
                hasAESEncryption: hasAES
            )
        }

        if !symlinkPaths.isEmpty {
            return ZipInspectionReport(
                archiveURL: stdURL,
                status: .containsSymlinks(symlinkPaths),
                entries: entries,
                totalCompressedBytes: totalCompressed,
                totalUncompressedBytes: totalUncompressed,
                hasAESEncryption: hasAES
            )
        }

        if hasAES {
            return ZipInspectionReport(
                archiveURL: stdURL,
                status: .unsupportedEncryption("WinZip AES"),
                entries: entries,
                totalCompressedBytes: totalCompressed,
                totalUncompressedBytes: totalUncompressed,
                hasAESEncryption: true
            )
        }

        if entries.count > limits.maxEntryCount {
            return ZipInspectionReport(
                archiveURL: stdURL,
                status: .bombDetected(.tooManyEntries(count: entries.count, limit: limits.maxEntryCount)),
                entries: entries,
                totalCompressedBytes: totalCompressed,
                totalUncompressedBytes: totalUncompressed,
                hasAESEncryption: hasAES
            )
        }

        if totalUncompressed > limits.maxTotalUncompressedBytes {
            return ZipInspectionReport(
                archiveURL: stdURL,
                status: .bombDetected(.totalUncompressedTooLarge(bytes: totalUncompressed, limit: limits.maxTotalUncompressedBytes)),
                entries: entries,
                totalCompressedBytes: totalCompressed,
                totalUncompressedBytes: totalUncompressed,
                hasAESEncryption: hasAES
            )
        }

        if totalUncompressed >= limits.minBytesForRatioCheck {
            let denom = max(Int64(1), totalCompressed)
            let ratio = Double(totalUncompressed) / Double(denom)
            if ratio > limits.maxCompressionRatio {
                return ZipInspectionReport(
                    archiveURL: stdURL,
                    status: .bombDetected(.suspiciousCompressionRatio(ratio: ratio, limit: limits.maxCompressionRatio)),
                    entries: entries,
                    totalCompressedBytes: totalCompressed,
                    totalUncompressedBytes: totalUncompressed,
                    hasAESEncryption: hasAES
                )
            }
        }

        let targetForDiskCheck = destinationDir ?? stdURL.deletingLastPathComponent()
        if let avail = availableDiskBytesOverride ?? MediaArchiveFileSafety.availableDiskBytes(at: targetForDiskCheck) {
            let (needed, overflow) = totalUncompressed.addingReportingOverflow(limits.minFreeDiskHeadroomBytes)
            let requiredBytes = overflow ? Int64.max : needed
            if requiredBytes > avail {
                return ZipInspectionReport(
                    archiveURL: stdURL,
                    status: .bombDetected(.insufficientDiskSpace(requiredBytes: requiredBytes, availableBytes: avail)),
                    entries: entries,
                    totalCompressedBytes: totalCompressed,
                    totalUncompressedBytes: totalUncompressed,
                    hasAESEncryption: hasAES
                )
            }
        }

        if hasEncrypted && !allowEncrypted {
            return ZipInspectionReport(
                archiveURL: stdURL,
                status: .encrypted,
                entries: entries,
                totalCompressedBytes: totalCompressed,
                totalUncompressedBytes: totalUncompressed,
                hasAESEncryption: hasAES
            )
        }

        return ZipInspectionReport(
            archiveURL: stdURL,
            status: .safe,
            entries: entries,
            totalCompressedBytes: totalCompressed,
            totalUncompressedBytes: totalUncompressed,
            hasAESEncryption: hasAES
        )
    }

    public static func isUnsafeEntryPath(_ entry: String) -> Bool {
        if entry.contains("\0") || entry.contains("\\") { return true }
        let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") { return true }
        let comps = trimmed.split(separator: "/")
        if comps.contains("..") { return true }
        return false
    }

    private static func decodeZipFileName(_ data: Data, utf8Flag: Bool) -> String {
        if utf8Flag, let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        // Windows 한글 ZIP (CP949 / EUC-KR) 폴백
        let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue)))
        if let kr = String(data: data, encoding: cp949) {
            return kr
        }
        let eucKR = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.EUC_KR.rawValue)))
        if let kr = String(data: data, encoding: eucKR) {
            return kr
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func findEOCDOffset(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        for offset in stride(from: data.count - 22, through: 0, by: -1) {
            if readUInt32(data, at: offset) == eocdSignature {
                let commentLen = Int(readUInt16(data, at: offset + 20))
                if offset + 22 + commentLen == data.count {
                    return offset
                }
            }
        }
        return nil
    }

    private static func parseZip64ExtraField(_ data: Data, range: Range<Int>, uncompSize: inout UInt64, compSize: inout UInt64) {
        var pos = range.lowerBound
        while pos + 4 <= range.upperBound {
            let headerID = readUInt16(data, at: pos)
            let fieldLen = Int(readUInt16(data, at: pos + 2))
            let fieldStart = pos + 4
            let fieldEnd = fieldStart + fieldLen
            guard fieldEnd <= range.upperBound else { break }
            if headerID == 0x0001 {
                var fPos = fieldStart
                if uncompSize == 0xFFFF_FFFF && fPos + 8 <= fieldEnd {
                    uncompSize = readUInt64(data, at: fPos)
                    fPos += 8
                }
                if compSize == 0xFFFF_FFFF && fPos + 8 <= fieldEnd {
                    compSize = readUInt64(data, at: fPos)
                    fPos += 8
                }
                return
            }
            pos = fieldEnd
        }
    }

    public static func hasWinZipAESExtraField(_ data: Data, range: Range<Int>) -> Bool {
        var pos = range.lowerBound
        while pos + 4 <= range.upperBound {
            let headerID = readUInt16(data, at: pos)
            let fieldLen = Int(readUInt16(data, at: pos + 2))
            let fieldStart = pos + 4
            let fieldEnd = fieldStart + fieldLen
            guard fieldEnd <= range.upperBound else { break }
            if headerID == 0x9901 {
                return true
            }
            pos = fieldEnd
        }
        return false
    }

    private static func readBytes(handle: FileHandle, offset: UInt64, count: Int) -> Data? {
        guard count > 0 else { return Data() }
        do {
            try handle.seek(toOffset: offset)
            return try handle.read(upToCount: count)
        } catch {
            return nil
        }
    }

    private static func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func readUInt64(_ data: Data, at offset: Int) -> UInt64 {
        let lo = UInt64(readUInt32(data, at: offset))
        let hi = UInt64(readUInt32(data, at: offset + 4))
        return lo | (hi << 32)
    }
}
