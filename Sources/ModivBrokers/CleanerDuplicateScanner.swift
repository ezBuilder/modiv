import CryptoKit
import Darwin
import Foundation

// MARK: - Duplicate & Large File Models

public final class CleanerScanCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    public func isCancelled() -> Bool {
        lock.lock()
        let v = cancelled
        lock.unlock()
        return v
    }
}

public struct DuplicateFileItem: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let path: String
    public let fileName: String
    public let logicalSize: UInt64
    public let allocatedSize: UInt64
    public let modifiedAt: Date
    public let inodeKey: CleanerInodeKey

    public init(
        path: String,
        fileName: String,
        logicalSize: UInt64,
        allocatedSize: UInt64,
        modifiedAt: Date,
        inodeKey: CleanerInodeKey
    ) {
        self.id = path
        self.path = path
        self.fileName = fileName
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.modifiedAt = modifiedAt
        self.inodeKey = inodeKey
    }
}

public struct DuplicateFileGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let sha256: String
    public let logicalSize: UInt64
    /// 가장 오래된 원본 후보가 맨 앞(`items[0]`)에 오도록 정렬된다.
    public let items: [DuplicateFileItem]

    public var reclaimableBytes: UInt64 {
        items.dropFirst().reduce(UInt64(0)) { $0 &+ $1.allocatedSize }
    }

    public init(sha256: String, logicalSize: UInt64, items: [DuplicateFileItem]) {
        self.id = sha256
        self.sha256 = sha256
        self.logicalSize = logicalSize
        self.items = items
    }
}

public struct LargeFileItem: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let path: String
    public let fileName: String
    public let logicalSize: UInt64
    public let allocatedSize: UInt64
    public let modifiedAt: Date

    public init(
        path: String,
        fileName: String,
        logicalSize: UInt64,
        allocatedSize: UInt64,
        modifiedAt: Date
    ) {
        self.id = path
        self.path = path
        self.fileName = fileName
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.modifiedAt = modifiedAt
    }
}

public enum DuplicateScanPhase: String, Sendable {
    case enumerating
    case partialHashing
    case fullHashing
    case completed
    case cancelled
}

public struct DuplicateScanProgress: Sendable, Equatable {
    public let phase: DuplicateScanPhase
    public let scannedFiles: Int
    public let candidateFiles: Int
    public let hashedFiles: Int

    public init(phase: DuplicateScanPhase, scannedFiles: Int, candidateFiles: Int, hashedFiles: Int) {
        self.phase = phase
        self.scannedFiles = scannedFiles
        self.candidateFiles = candidateFiles
        self.hashedFiles = hashedFiles
    }
}

public struct DuplicateScanResult: Sendable, Equatable {
    public let rootPath: String
    public let scannedFiles: Int
    public let duplicateGroups: [DuplicateFileGroup]
    public let largeFiles: [LargeFileItem]
    public let totalDuplicateReclaimableBytes: UInt64
    public let wasCancelled: Bool
    public let durationMs: Int

    public init(
        rootPath: String,
        scannedFiles: Int,
        duplicateGroups: [DuplicateFileGroup],
        largeFiles: [LargeFileItem],
        totalDuplicateReclaimableBytes: UInt64,
        wasCancelled: Bool,
        durationMs: Int
    ) {
        self.rootPath = rootPath
        self.scannedFiles = scannedFiles
        self.duplicateGroups = duplicateGroups
        self.largeFiles = largeFiles
        self.totalDuplicateReclaimableBytes = totalDuplicateReclaimableBytes
        self.wasCancelled = wasCancelled
        self.durationMs = durationMs
    }
}

// MARK: - Duplicate Keep-At-Least-One Selection Guard

public enum CleanerDuplicateSelectionGuard {
    /// 중복 그룹마다 최소 1개 사본이 반드시 남도록 선택 집합을 정제한다.
    /// 그룹 내 모든 파일이 선택돼 있으면 첫 번째 항목(가장 오래된 사본)을 자동으로 선택 해제해 보호한다.
    public static func sanitizeSelection(
        selectedPaths: Set<String>,
        groups: [DuplicateFileGroup]
    ) -> (allowed: Set<String>, protectedPaths: Set<String>) {
        var allowed = selectedPaths
        var protectedPaths = Set<String>()

        for group in groups where !group.items.isEmpty {
            let groupPaths = group.items.map(\.path)
            let selectedInGroup = groupPaths.filter { allowed.contains($0) }
            if selectedInGroup.count >= groupPaths.count, let keepPath = groupPaths.first {
                allowed.remove(keepPath)
                protectedPaths.insert(keepPath)
            }
        }
        return (allowed, protectedPaths)
    }

    /// 각 중복 그룹에서 가장 오래된 1개만 남기고 나머지 중복 사본을 자동 선택한다.
    public static func autoSelectRedundantCopies(groups: [DuplicateFileGroup]) -> Set<String> {
        var selected = Set<String>()
        for group in groups {
            for item in group.items.dropFirst() {
                selected.insert(item.path)
            }
        }
        return selected
    }

    /// 각 중복 그룹의 총 파일 수 맵 (CleanerSafeTrashEngine.buildPreview에 전달용).
    public static func groupTotalCounts(groups: [DuplicateFileGroup]) -> [String: Int] {
        var map: [String: Int] = [:]
        for group in groups {
            map[group.id] = group.items.count
        }
        return map
    }
}

// MARK: - 3-Stage Streaming Duplicate & Large File Scanner

/// 3단계 중복 파일 탐지 + 대용량 파일 스캐너:
/// 1단계: 파일 크기(logicalSize)로 1차 그룹핑 (단일 크기 즉시 제외)
/// 2단계: 앞 4KB + 뒤 4KB 부분 SHA256 비교 (고정 4KB 버퍼)
/// 3단계: 64KB 청크 스트리밍 전체 SHA256 검증 (파일 크기와 무관하게 O(1) 메모리, 청크 단위 취소 가능)
/// 하드링크(동일 device+inode)는 중복 파일로 오탐하거나 용량을 두 번 세지 않도록 제외한다.
public final class CleanerDuplicateScanner: @unchecked Sendable {
    private static let partialWindowBytes = 4_096
    private static let streamChunkBytes = 65_536

    public let safetyGuard: CleanerSafetyGuard

    public init(safetyGuard: CleanerSafetyGuard = CleanerSafetyGuard()) {
        self.safetyGuard = safetyGuard
    }

    public func scan(
        rootURL: URL,
        minDuplicateBytes: UInt64 = 1_024,
        minLargeFileBytes: UInt64 = 50 * 1_024 * 1_024,
        maxLargeFiles: Int = 100,
        maxFiles: Int = 200_000,
        cancellation: CleanerScanCancellation = CleanerScanCancellation(),
        onProgress: ((DuplicateScanProgress) -> Void)? = nil
    ) -> DuplicateScanResult {
        let start = Date()
        let stdRoot = rootURL.standardizedFileURL

        var rootStat = Darwin.stat()
        guard Darwin.lstat(stdRoot.path, &rootStat) == 0,
              (rootStat.st_mode & S_IFMT) == S_IFDIR else {
            return DuplicateScanResult(
                rootPath: stdRoot.path,
                scannedFiles: 0,
                duplicateGroups: [],
                largeFiles: [],
                totalDuplicateReclaimableBytes: 0,
                wasCancelled: false,
                durationMs: 0
            )
        }

        // 1단계: 디렉터리 순회 + 크기별 버킷팅 + 대용량 파일 수집
        var sizeBuckets: [UInt64: [DuplicateFileItem]] = [:]
        var largeCandidates: [LargeFileItem] = []
        var seenInodes = Set<CleanerInodeKey>()
        var scannedCount = 0

        walkDirectory(
            path: stdRoot.path,
            rootDev: rootStat.st_dev,
            minDuplicateBytes: minDuplicateBytes,
            minLargeFileBytes: minLargeFileBytes,
            maxFiles: maxFiles,
            cancellation: cancellation,
            seenInodes: &seenInodes,
            sizeBuckets: &sizeBuckets,
            largeCandidates: &largeCandidates,
            scannedCount: &scannedCount,
            onProgress: onProgress
        )

        let sortedLarge = largeCandidates
            .sorted {
                if $0.allocatedSize != $1.allocatedSize {
                    return $0.allocatedSize > $1.allocatedSize
                }
                return $0.path < $1.path
            }
            .prefix(max(0, maxLargeFiles))

        if cancellation.isCancelled() {
            onProgress?(DuplicateScanProgress(
                phase: .cancelled,
                scannedFiles: scannedCount,
                candidateFiles: 0,
                hashedFiles: 0
            ))
            return DuplicateScanResult(
                rootPath: stdRoot.path,
                scannedFiles: scannedCount,
                duplicateGroups: [],
                largeFiles: Array(sortedLarge),
                totalDuplicateReclaimableBytes: 0,
                wasCancelled: true,
                durationMs: Int(Date().timeIntervalSince(start) * 1000)
            )
        }

        // 2단계: 같은 크기 그룹(>= 2)에 대해 부분 해시(앞 4KB + 뒤 4KB) 계산
        let sizeCandidateGroups = sizeBuckets.values.filter { $0.count >= 2 }
        let totalSizeCandidates = sizeCandidateGroups.reduce(0) { $0 + $1.count }
        var partialBuckets: [String: [DuplicateFileItem]] = [:]
        var partialHashed = 0

        onProgress?(DuplicateScanProgress(
            phase: .partialHashing,
            scannedFiles: scannedCount,
            candidateFiles: totalSizeCandidates,
            hashedFiles: 0
        ))

        for group in sizeCandidateGroups {
            if cancellation.isCancelled() { break }
            for item in group {
                if cancellation.isCancelled() { break }
                if let pHash = Self.computePartialHash(atPath: item.path, logicalSize: item.logicalSize) {
                    let key = "\(item.logicalSize):\(pHash)"
                    partialBuckets[key, default: []].append(item)
                }
                partialHashed += 1
                if partialHashed % 64 == 0 {
                    onProgress?(DuplicateScanProgress(
                        phase: .partialHashing,
                        scannedFiles: scannedCount,
                        candidateFiles: totalSizeCandidates,
                        hashedFiles: partialHashed
                    ))
                }
            }
        }

        if cancellation.isCancelled() {
            onProgress?(DuplicateScanProgress(
                phase: .cancelled,
                scannedFiles: scannedCount,
                candidateFiles: totalSizeCandidates,
                hashedFiles: partialHashed
            ))
            return DuplicateScanResult(
                rootPath: stdRoot.path,
                scannedFiles: scannedCount,
                duplicateGroups: [],
                largeFiles: Array(sortedLarge),
                totalDuplicateReclaimableBytes: 0,
                wasCancelled: true,
                durationMs: Int(Date().timeIntervalSince(start) * 1000)
            )
        }

        // 3단계: 부분 해시가 일치하는 그룹(>= 2)에 대해 64KB 스트리밍 전체 SHA256 계산
        let partialCandidateGroups = partialBuckets.values.filter { $0.count >= 2 }
        let totalFullCandidates = partialCandidateGroups.reduce(0) { $0 + $1.count }
        var fullBuckets: [String: [DuplicateFileItem]] = [:]
        var fullHashed = 0

        onProgress?(DuplicateScanProgress(
            phase: .fullHashing,
            scannedFiles: scannedCount,
            candidateFiles: totalFullCandidates,
            hashedFiles: 0
        ))

        for group in partialCandidateGroups {
            if cancellation.isCancelled() { break }
            for item in group {
                if cancellation.isCancelled() { break }
                if let fHash = Self.computeStreamingFullSHA256(atPath: item.path, cancellation: cancellation) {
                    fullBuckets[fHash, default: []].append(item)
                }
                fullHashed += 1
                if fullHashed % 16 == 0 {
                    onProgress?(DuplicateScanProgress(
                        phase: .fullHashing,
                        scannedFiles: scannedCount,
                        candidateFiles: totalFullCandidates,
                        hashedFiles: fullHashed
                    ))
                }
            }
        }

        let cancelled = cancellation.isCancelled()
        let groups: [DuplicateFileGroup] = fullBuckets.compactMap { hash, items in
            guard items.count >= 2 else { return nil }
            let sorted = items.sorted {
                if $0.modifiedAt != $1.modifiedAt {
                    return $0.modifiedAt < $1.modifiedAt
                }
                return $0.path < $1.path
            }
            return DuplicateFileGroup(
                sha256: hash,
                logicalSize: sorted[0].logicalSize,
                items: sorted
            )
        }
        .sorted {
            if $0.reclaimableBytes != $1.reclaimableBytes {
                return $0.reclaimableBytes > $1.reclaimableBytes
            }
            return $0.sha256 < $1.sha256
        }

        let totalReclaimable = groups.reduce(UInt64(0)) { $0 &+ $1.reclaimableBytes }
        onProgress?(DuplicateScanProgress(
            phase: cancelled ? .cancelled : .completed,
            scannedFiles: scannedCount,
            candidateFiles: totalFullCandidates,
            hashedFiles: fullHashed
        ))

        return DuplicateScanResult(
            rootPath: stdRoot.path,
            scannedFiles: scannedCount,
            duplicateGroups: groups,
            largeFiles: Array(sortedLarge),
            totalDuplicateReclaimableBytes: totalReclaimable,
            wasCancelled: cancelled,
            durationMs: Int(Date().timeIntervalSince(start) * 1000)
        )
    }

    // MARK: - Private Traversal & Streaming Hash Helpers

    private func walkDirectory(
        path: String,
        rootDev: dev_t,
        minDuplicateBytes: UInt64,
        minLargeFileBytes: UInt64,
        maxFiles: Int,
        cancellation: CleanerScanCancellation,
        seenInodes: inout Set<CleanerInodeKey>,
        sizeBuckets: inout [UInt64: [DuplicateFileItem]],
        largeCandidates: inout [LargeFileItem],
        scannedCount: inout Int,
        onProgress: ((DuplicateScanProgress) -> Void)?
    ) {
        if cancellation.isCancelled() || scannedCount >= maxFiles { return }
        guard let dir = Darwin.opendir(path) else { return }
        defer { Darwin.closedir(dir) }

        while !cancellation.isCancelled() && scannedCount < maxFiles,
              let entryPtr = Darwin.readdir(dir) {
            let name = withUnsafePointer(to: entryPtr.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) {
                    String(cString: $0)
                }
            }
            if name == "." || name == ".." { continue }

            let childPath = path == "/" ? "/\(name)" : "\(path)/\(name)"
            var st = Darwin.stat()
            guard Darwin.lstat(childPath, &st) == 0 else { continue }
            let mode = st.st_mode & S_IFMT

            // 심볼릭 링크는 따라가지 않는다.
            if mode == S_IFLNK { continue }

            if mode == S_IFDIR {
                if st.st_dev != rootDev { continue }
                // 패키지 내부나 시스템 보호 경로는 스캔하지 않는다.
                if name.hasSuffix(".app") || name == ".Trash" || name == ".git" { continue }
                if safetyGuard.isProtectedOrSymlinkEscape(childPath, protectUserDocumentSubtrees: false) != nil {
                    continue
                }
                walkDirectory(
                    path: childPath,
                    rootDev: rootDev,
                    minDuplicateBytes: minDuplicateBytes,
                    minLargeFileBytes: minLargeFileBytes,
                    maxFiles: maxFiles,
                    cancellation: cancellation,
                    seenInodes: &seenInodes,
                    sizeBuckets: &sizeBuckets,
                    largeCandidates: &largeCandidates,
                    scannedCount: &scannedCount,
                    onProgress: onProgress
                )
            } else if mode == S_IFREG {
                scannedCount += 1
                if scannedCount % 256 == 0 {
                    onProgress?(DuplicateScanProgress(
                        phase: .enumerating,
                        scannedFiles: scannedCount,
                        candidateFiles: 0,
                        hashedFiles: 0
                    ))
                }

                let inodeKey = CleanerInodeKey(
                    device: UInt64(bitPattern: Int64(st.st_dev)),
                    inode: UInt64(st.st_ino)
                )
                // 하드링크는 동일 실체이므로 중복 파일로 오탐하거나 용량을 중복 집계하지 않는다.
                guard seenInodes.insert(inodeKey).inserted else { continue }

                let logical = UInt64(max(0, st.st_size))
                let allocated = st.st_blocks > 0 ? UInt64(st.st_blocks) * 512 : logical
                let modDate = Date(
                    timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)
                        + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000
                )

                if logical >= minDuplicateBytes {
                    let item = DuplicateFileItem(
                        path: childPath,
                        fileName: name,
                        logicalSize: logical,
                        allocatedSize: allocated,
                        modifiedAt: modDate,
                        inodeKey: inodeKey
                    )
                    sizeBuckets[logical, default: []].append(item)
                }

                if allocated >= minLargeFileBytes {
                    largeCandidates.append(LargeFileItem(
                        path: childPath,
                        fileName: name,
                        logicalSize: logical,
                        allocatedSize: allocated,
                        modifiedAt: modDate
                    ))
                }
            }
        }
    }

    /// 앞 4KB + 뒤 4KB 부분 SHA256 (고정 소형 버퍼 사용).
    public static func computePartialHash(atPath path: String, logicalSize: UInt64) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }

        var hasher = SHA256()
        do {
            if let head = try fh.read(upToCount: partialWindowBytes), !head.isEmpty {
                hasher.update(data: head)
            }
            if logicalSize > UInt64(partialWindowBytes * 2) {
                try fh.seek(toOffset: logicalSize - UInt64(partialWindowBytes))
                if let tail = try fh.read(upToCount: partialWindowBytes), !tail.isEmpty {
                    hasher.update(data: tail)
                }
            } else if logicalSize > UInt64(partialWindowBytes) {
                try fh.seek(toOffset: UInt64(partialWindowBytes))
                if let rest = try fh.read(upToCount: partialWindowBytes), !rest.isEmpty {
                    hasher.update(data: rest)
                }
            }
        } catch {
            return nil
        }
        return hexString(from: hasher.finalize())
    }

    /// 64KB 청크 스트리밍 전체 SHA256 (O(1) 메모리, 청크마다 취소 확인).
    public static func computeStreamingFullSHA256(
        atPath path: String,
        cancellation: CleanerScanCancellation = CleanerScanCancellation()
    ) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }

        var hasher = SHA256()
        while !cancellation.isCancelled() {
            do {
                guard let chunk = try fh.read(upToCount: streamChunkBytes), !chunk.isEmpty else {
                    break
                }
                hasher.update(data: chunk)
            } catch {
                return nil
            }
        }
        if cancellation.isCancelled() { return nil }
        return hexString(from: hasher.finalize())
    }

    private static func hexString(from digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
