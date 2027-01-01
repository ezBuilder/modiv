import CoreGraphics
import Darwin
import Foundation
import ImageIO

// MARK: - Similar Photo Models

public struct SimilarPhotoItem: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let path: String
    public let fileName: String
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let logicalSize: UInt64
    public let allocatedSize: UInt64
    public let modifiedAt: Date
    public let inodeKey: CleanerInodeKey
    public let dHash: UInt64

    public var pixelCount: Int { pixelWidth * pixelHeight }
    public var resolutionLabel: String {
        guard pixelWidth > 0 && pixelHeight > 0 else { return "-" }
        return "\(pixelWidth)x\(pixelHeight)"
    }

    public init(path: String, fileName: String, pixelWidth: Int, pixelHeight: Int, logicalSize: UInt64, allocatedSize: UInt64, modifiedAt: Date, inodeKey: CleanerInodeKey, dHash: UInt64) {
        self.id = path
        self.path = path
        self.fileName = fileName
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.modifiedAt = modifiedAt
        self.inodeKey = inodeKey
        self.dHash = dHash
    }
}

public struct SimilarPhotoGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let referenceHash: UInt64
    /// Sorted by keep priority: highest resolution, largest size, oldest mtime, lexical path. `items[0]` is recommended keep.
    public let items: [SimilarPhotoItem]
    public let maxHammingDistance: Int

    public var reclaimableBytes: UInt64 {
        items.dropFirst().reduce(UInt64(0)) { $0 &+ $1.allocatedSize }
    }

    public init(id: String, referenceHash: UInt64, items: [SimilarPhotoItem], maxHammingDistance: Int) {
        self.id = id
        self.referenceHash = referenceHash
        self.items = items
        self.maxHammingDistance = maxHammingDistance
    }
}

public enum SimilarPhotoScanPhase: String, Sendable {
    case enumerating, hashing, grouping, completed, cancelled
}

public struct SimilarPhotoScanProgress: Sendable, Equatable {
    public let phase: SimilarPhotoScanPhase
    public let scannedFiles: Int
    public let candidatePhotos: Int
    public let hashedPhotos: Int

    public init(phase: SimilarPhotoScanPhase, scannedFiles: Int, candidatePhotos: Int, hashedPhotos: Int) {
        self.phase = phase
        self.scannedFiles = scannedFiles
        self.candidatePhotos = candidatePhotos
        self.hashedPhotos = hashedPhotos
    }
}

public struct SimilarPhotoScanResult: Sendable, Equatable {
    public let rootPath: String
    public let scannedFiles: Int
    public let scannedPhotos: Int
    public let groups: [SimilarPhotoGroup]
    public let totalReclaimableBytes: UInt64
    public let wasCancelled: Bool
    public let durationMs: Int

    public init(rootPath: String, scannedFiles: Int, scannedPhotos: Int, groups: [SimilarPhotoGroup], totalReclaimableBytes: UInt64, wasCancelled: Bool, durationMs: Int) {
        self.rootPath = rootPath
        self.scannedFiles = scannedFiles
        self.scannedPhotos = scannedPhotos
        self.groups = groups
        self.totalReclaimableBytes = totalReclaimableBytes
        self.wasCancelled = wasCancelled
        self.durationMs = durationMs
    }
}

// MARK: - Keep-At-Least-One Selection Guard

public enum CleanerSimilarPhotoSelectionGuard {
    public static func sanitizeSelection(selectedPaths: Set<String>, groups: [SimilarPhotoGroup]) -> (allowed: Set<String>, protectedPaths: Set<String>) {
        var allowed = selectedPaths
        var protectedPaths = Set<String>()
        for group in groups where !group.items.isEmpty {
            let groupPaths = group.items.map(\.path)
            if groupPaths.filter({ allowed.contains($0) }).count >= groupPaths.count, let keepPath = groupPaths.first {
                allowed.remove(keepPath)
                protectedPaths.insert(keepPath)
            }
        }
        return (allowed, protectedPaths)
    }

    public static func groupTotalCounts(groups: [SimilarPhotoGroup]) -> [String: Int] {
        var map: [String: Int] = [:]
        for group in groups { map[group.id] = group.items.count }
        return map
    }
}

// MARK: - Perceptual Difference Hash (64-bit dHash)

public enum CleanerPerceptualHash {
    public static let hashWidth = 9
    public static let hashHeight = 8
    public static let defaultMaxHammingDistance = 8
    public static let supportedExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "tiff", "tif", "bmp", "gif"]

    public static func isSupportedImageExtension(_ fileName: String) -> Bool {
        supportedExtensions.contains((fileName as NSString).pathExtension.lowercased())
    }

    public static func computeDHash(grayscale9x8 pixels: [UInt8]) -> UInt64? {
        guard pixels.count == hashWidth * hashHeight else { return nil }
        var hash: UInt64 = 0
        var bit = 0
        for row in 0..<hashHeight {
            let rowOffset = row * hashWidth
            for col in 0..<(hashWidth - 1) {
                if pixels[rowOffset + col] > pixels[rowOffset + col + 1] {
                    hash |= (UInt64(1) << UInt64(bit))
                }
                bit += 1
            }
        }
        return hash
    }

    public static func hammingDistance(_ lhs: UInt64, _ rhs: UInt64) -> Int {
        (lhs ^ rhs).nonzeroBitCount
    }

    public static func computeDHash(from image: CGImage) -> UInt64? {
        var pixels = [UInt8](repeating: 0, count: hashWidth * hashHeight)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let rendered = pixels.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let ctx = CGContext(data: baseAddress, width: hashWidth, height: hashHeight, bitsPerComponent: 8, bytesPerRow: hashWidth, space: colorSpace, bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
                return false
            }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: hashWidth, height: hashHeight))
            return true
        }
        return rendered ? computeDHash(grayscale9x8: pixels) : nil
    }

    public static func computePhotoMetadataAndDHash(atPath path: String) -> (dHash: UInt64, width: Int, height: Int)? {
        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        var width = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        var height = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary),
              let dHash = computeDHash(from: thumbnail) else {
            return nil
        }
        if width <= 0 { width = thumbnail.width }
        if height <= 0 { height = thumbnail.height }
        return (dHash, width, height)
    }

    public static func keepPriorityAscending(_ lhs: SimilarPhotoItem, _ rhs: SimilarPhotoItem) -> Bool {
        if lhs.pixelCount != rhs.pixelCount { return lhs.pixelCount > rhs.pixelCount }
        if lhs.logicalSize != rhs.logicalSize { return lhs.logicalSize > rhs.logicalSize }
        if lhs.modifiedAt != rhs.modifiedAt { return lhs.modifiedAt < rhs.modifiedAt }
        return lhs.path < rhs.path
    }

    public static func groupSimilarPhotos(_ items: [SimilarPhotoItem], maxDistance: Int = defaultMaxHammingDistance, cancellation: CleanerScanCancellation = CleanerScanCancellation()) -> [SimilarPhotoGroup] {
        guard items.count >= 2 else { return [] }
        let threshold = max(0, min(64, maxDistance))
        let ordered = items.sorted(by: keepPriorityAscending)
        var assigned = [Bool](repeating: false, count: ordered.count)
        var groups: [SimilarPhotoGroup] = []

        for i in 0..<ordered.count {
            if cancellation.isCancelled() { break }
            if assigned[i] { continue }
            let leader = ordered[i]
            assigned[i] = true
            var members: [SimilarPhotoItem] = [leader]
            var maxSeen = 0
            for j in (i + 1)..<ordered.count {
                if cancellation.isCancelled() { break }
                if assigned[j] { continue }
                let dist = hammingDistance(leader.dHash, ordered[j].dHash)
                if dist <= threshold {
                    assigned[j] = true
                    members.append(ordered[j])
                    if dist > maxSeen { maxSeen = dist }
                }
            }
            if members.count >= 2 {
                let hex = String(format: "%016llx", leader.dHash)
                groups.append(SimilarPhotoGroup(id: "similar:\(hex):\(groups.count)", referenceHash: leader.dHash, items: members, maxHammingDistance: maxSeen))
            }
        }
        return groups.sorted {
            $0.reclaimableBytes != $1.reclaimableBytes ? $0.reclaimableBytes > $1.reclaimableBytes : $0.id < $1.id
        }
    }
}

// MARK: - Similar Photo Scanner

public final class CleanerSimilarPhotoScanner: @unchecked Sendable {
    public let safetyGuard: CleanerSafetyGuard

    public init(safetyGuard: CleanerSafetyGuard = CleanerSafetyGuard()) {
        self.safetyGuard = safetyGuard
    }

    public func scan(rootURL: URL, maxHammingDistance: Int = CleanerPerceptualHash.defaultMaxHammingDistance, maxFiles: Int = 50_000, cancellation: CleanerScanCancellation = CleanerScanCancellation(), onProgress: ((SimilarPhotoScanProgress) -> Void)? = nil) -> SimilarPhotoScanResult {
        let start = Date()
        let stdRoot = rootURL.standardizedFileURL
        guard safetyGuard.isProtectedOrSymlinkEscape(stdRoot.path, protectUserDocumentSubtrees: false) == nil else {
            return SimilarPhotoScanResult(rootPath: stdRoot.path, scannedFiles: 0, scannedPhotos: 0, groups: [], totalReclaimableBytes: 0, wasCancelled: false, durationMs: 0)
        }
        var rootStat = Darwin.stat()
        guard Darwin.lstat(stdRoot.path, &rootStat) == 0, (rootStat.st_mode & S_IFMT) == S_IFDIR else {
            return SimilarPhotoScanResult(rootPath: stdRoot.path, scannedFiles: 0, scannedPhotos: 0, groups: [], totalReclaimableBytes: 0, wasCancelled: false, durationMs: 0)
        }

        var candidates: [PhotoCandidate] = []
        var seenInodes = Set<CleanerInodeKey>()
        var scannedCount = 0
        walkDirectory(path: stdRoot.path, rootDev: rootStat.st_dev, maxFiles: maxFiles, cancellation: cancellation, seenInodes: &seenInodes, candidates: &candidates, scannedCount: &scannedCount, onProgress: onProgress)
        if cancellation.isCancelled() {
            onProgress?(SimilarPhotoScanProgress(phase: .cancelled, scannedFiles: scannedCount, candidatePhotos: candidates.count, hashedPhotos: 0))
            return SimilarPhotoScanResult(rootPath: stdRoot.path, scannedFiles: scannedCount, scannedPhotos: 0, groups: [], totalReclaimableBytes: 0, wasCancelled: true, durationMs: Int(Date().timeIntervalSince(start) * 1000))
        }

        onProgress?(SimilarPhotoScanProgress(phase: .hashing, scannedFiles: scannedCount, candidatePhotos: candidates.count, hashedPhotos: 0))
        var hashedItems: [SimilarPhotoItem] = []
        var hashedCount = 0
        for candidate in candidates {
            if cancellation.isCancelled() { break }
            if let meta = CleanerPerceptualHash.computePhotoMetadataAndDHash(atPath: candidate.path) {
                hashedItems.append(SimilarPhotoItem(path: candidate.path, fileName: candidate.fileName, pixelWidth: meta.width, pixelHeight: meta.height, logicalSize: candidate.logicalSize, allocatedSize: candidate.allocatedSize, modifiedAt: candidate.modifiedAt, inodeKey: candidate.inodeKey, dHash: meta.dHash))
            }
            hashedCount += 1
            if hashedCount % 16 == 0 {
                onProgress?(SimilarPhotoScanProgress(phase: .hashing, scannedFiles: scannedCount, candidatePhotos: candidates.count, hashedPhotos: hashedCount))
            }
        }
        if cancellation.isCancelled() {
            onProgress?(SimilarPhotoScanProgress(phase: .cancelled, scannedFiles: scannedCount, candidatePhotos: candidates.count, hashedPhotos: hashedCount))
            return SimilarPhotoScanResult(rootPath: stdRoot.path, scannedFiles: scannedCount, scannedPhotos: hashedItems.count, groups: [], totalReclaimableBytes: 0, wasCancelled: true, durationMs: Int(Date().timeIntervalSince(start) * 1000))
        }

        onProgress?(SimilarPhotoScanProgress(phase: .grouping, scannedFiles: scannedCount, candidatePhotos: candidates.count, hashedPhotos: hashedCount))
        let groups = CleanerPerceptualHash.groupSimilarPhotos(hashedItems, maxDistance: maxHammingDistance, cancellation: cancellation)
        let cancelled = cancellation.isCancelled()
        let totalReclaimable = cancelled ? 0 : groups.reduce(UInt64(0)) { $0 &+ $1.reclaimableBytes }
        onProgress?(SimilarPhotoScanProgress(phase: cancelled ? .cancelled : .completed, scannedFiles: scannedCount, candidatePhotos: candidates.count, hashedPhotos: hashedCount))
        return SimilarPhotoScanResult(rootPath: stdRoot.path, scannedFiles: scannedCount, scannedPhotos: hashedItems.count, groups: cancelled ? [] : groups, totalReclaimableBytes: totalReclaimable, wasCancelled: cancelled, durationMs: Int(Date().timeIntervalSince(start) * 1000))
    }

    private struct PhotoCandidate {
        let path: String
        let fileName: String
        let logicalSize: UInt64
        let allocatedSize: UInt64
        let modifiedAt: Date
        let inodeKey: CleanerInodeKey
    }

    private func walkDirectory(path: String, rootDev: dev_t, maxFiles: Int, cancellation: CleanerScanCancellation, seenInodes: inout Set<CleanerInodeKey>, candidates: inout [PhotoCandidate], scannedCount: inout Int, onProgress: ((SimilarPhotoScanProgress) -> Void)?) {
        if cancellation.isCancelled() || scannedCount >= maxFiles { return }
        guard let dir = Darwin.opendir(path) else { return }
        defer { Darwin.closedir(dir) }

        while !cancellation.isCancelled() && scannedCount < maxFiles, let entryPtr = Darwin.readdir(dir) {
            let name = withUnsafePointer(to: entryPtr.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { String(cString: $0) }
            }
            if name == "." || name == ".." { continue }
            let childPath = path == "/" ? "/\(name)" : "\(path)/\(name)"
            var st = Darwin.stat()
            guard Darwin.lstat(childPath, &st) == 0 else { continue }
            let mode = st.st_mode & S_IFMT
            if mode == S_IFLNK { continue }

            if mode == S_IFDIR {
                if st.st_dev != rootDev { continue }
                if name.hasSuffix(".app") || name.hasSuffix(".photoslibrary") || name == ".Trash" || name == ".git" { continue }
                if safetyGuard.isProtectedOrSymlinkEscape(childPath, protectUserDocumentSubtrees: false) != nil { continue }
                walkDirectory(path: childPath, rootDev: rootDev, maxFiles: maxFiles, cancellation: cancellation, seenInodes: &seenInodes, candidates: &candidates, scannedCount: &scannedCount, onProgress: onProgress)
            } else if mode == S_IFREG {
                scannedCount += 1
                if scannedCount % 256 == 0 {
                    onProgress?(SimilarPhotoScanProgress(phase: .enumerating, scannedFiles: scannedCount, candidatePhotos: candidates.count, hashedPhotos: 0))
                }
                guard CleanerPerceptualHash.isSupportedImageExtension(name) else { continue }
                if safetyGuard.isProtectedOrSymlinkEscape(childPath, protectUserDocumentSubtrees: false) != nil { continue }
                let inodeKey = CleanerInodeKey(device: UInt64(bitPattern: Int64(st.st_dev)), inode: UInt64(st.st_ino))
                guard seenInodes.insert(inodeKey).inserted else { continue }
                let logical = UInt64(max(0, st.st_size))
                guard logical > 0 else { continue }
                let allocated = st.st_blocks > 0 ? UInt64(st.st_blocks) * 512 : logical
                let modDate = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec) + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000)
                candidates.append(PhotoCandidate(path: childPath, fileName: name, logicalSize: logical, allocatedSize: allocated, modifiedAt: modDate, inodeKey: inodeKey))
            }
        }
    }
}
