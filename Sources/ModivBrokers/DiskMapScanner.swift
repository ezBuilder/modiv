import Darwin
import Foundation

public struct DiskNode: Identifiable, Sendable, Codable, Equatable {
    public let id: String
    public let name: String
    public let path: String
    public let sizeBytes: UInt64
    public let isDirectory: Bool
    public let fileCount: Int
    public let depth: Int
    public let children: [DiskNode]

    public init(
        name: String,
        path: String,
        sizeBytes: UInt64,
        isDirectory: Bool,
        fileCount: Int,
        depth: Int,
        children: [DiskNode] = []
    ) {
        self.id = path
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
        self.isDirectory = isDirectory
        self.fileCount = fileCount
        self.depth = depth
        self.children = children
    }
}

public struct DiskScanProgress: Sendable, Equatable {
    public let scannedFiles: Int
    public let scannedBytes: UInt64
    public let currentPath: String
    public let isFinished: Bool
    public let elapsedSeconds: Double

    public init(
        scannedFiles: Int,
        scannedBytes: UInt64,
        currentPath: String,
        isFinished: Bool,
        elapsedSeconds: Double
    ) {
        self.scannedFiles = scannedFiles
        self.scannedBytes = scannedBytes
        self.currentPath = currentPath
        self.isFinished = isFinished
        self.elapsedSeconds = elapsedSeconds
    }
}

public struct DiskScanResult: Sendable, Equatable {
    public let root: DiskNode
    public let volumeTotalBytes: UInt64
    public let volumeAvailableBytes: UInt64
    public let scannedFiles: Int
    public let elapsedSeconds: Double
    public let cancelled: Bool

    public init(
        root: DiskNode,
        volumeTotalBytes: UInt64,
        volumeAvailableBytes: UInt64,
        scannedFiles: Int,
        elapsedSeconds: Double,
        cancelled: Bool
    ) {
        self.root = root
        self.volumeTotalBytes = volumeTotalBytes
        self.volumeAvailableBytes = volumeAvailableBytes
        self.scannedFiles = scannedFiles
        self.elapsedSeconds = elapsedSeconds
        self.cancelled = cancelled
    }
}

public struct CollectorTrashReport: Codable, Sendable, Equatable {
    public let trashed: [String]
    public let blocked: [String]
    public let failed: [String]
    public let freedBytes: UInt64

    public var ok: Bool { blocked.isEmpty && failed.isEmpty }

    public init(trashed: [String], blocked: [String], failed: [String], freedBytes: UInt64) {
        self.trashed = trashed
        self.blocked = blocked
        self.failed = failed
        self.freedBytes = freedBytes
    }
}

/// Darwin `getattrlistbulk` 기반 병렬 APFS 디스크 트리·용량 스캐너 및 수집함(Collector) 안전 휴지통 관리자.
/// - 심볼릭 링크를 따라가지 않고 동일 볼륨(`st_dev`) 경계 내에서 `ATTR_FILE_ALLOCSIZE` 실점유 블록 크기를 합산한다.
/// - 보호 경로(`Group Containers`, `Documents`, `Desktop`, `Downloads`, 시스템 루트, Modiv 볼트)는 삭제를 원천 차단한다.
public final class DiskMapScanner: @unchecked Sendable {
    public static let shared = DiskMapScanner()

    private final class ScanControl: @unchecked Sendable {
        let lock = NSLock()
        var cancelled = false
        var scannedFiles = 0
        var scannedBytes: UInt64 = 0
        var lastProgressAt: CFAbsoluteTime = 0
        let rootDev: dev_t
        let startTime: CFAbsoluteTime
        let maxDepth: Int
        let maxChildrenPerNode: Int
        let onProgress: (@Sendable (DiskScanProgress) -> Void)?
        var seenFileIDs = Set<UInt64>()

        init(
            rootDev: dev_t,
            maxDepth: Int,
            maxChildrenPerNode: Int,
            onProgress: (@Sendable (DiskScanProgress) -> Void)?
        ) {
            self.rootDev = rootDev
            self.startTime = CFAbsoluteTimeGetCurrent()
            self.maxDepth = maxDepth
            self.maxChildrenPerNode = maxChildrenPerNode
            self.onProgress = onProgress
        }

        func markFileIDIfNew(_ fileID: UInt64) -> Bool {
            guard fileID != 0 else { return true }
            lock.lock()
            let inserted = seenFileIDs.insert(fileID).inserted
            lock.unlock()
            return inserted
        }

        func isCancelled() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }

        func record(files: Int, bytes: UInt64, path: String) {
            let now = CFAbsoluteTimeGetCurrent()
            var emit: DiskScanProgress?
            lock.lock()
            scannedFiles += files
            scannedBytes &+= bytes
            if onProgress != nil && (now - lastProgressAt >= 0.12) {
                lastProgressAt = now
                emit = DiskScanProgress(
                    scannedFiles: scannedFiles,
                    scannedBytes: scannedBytes,
                    currentPath: path,
                    isFinished: false,
                    elapsedSeconds: now - startTime
                )
            }
            lock.unlock()
            if let emit {
                onProgress?(emit)
            }
        }
    }

    private let activeLock = NSLock()
    private var activeControl: ScanControl?

    private static let skippedSystemPaths: Set<String> = [
        "/dev", "/Volumes", "/System/Volumes", "/private/var/vm"
    ]

    public init() {}

    public func cancelCurrentScan() {
        activeLock.lock()
        let ctrl = activeControl
        activeLock.unlock()
        ctrl?.cancel()
    }

    /// 현재 볼륨 가용/전체 용량 조회 (메뉴바 요약 및 헤더 바용 초경량 경로).
    public func volumeCapacity(for path: String = "/") -> (availableBytes: UInt64, totalBytes: UInt64) {
        let url = URL(fileURLWithPath: path)
        if let vals = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
           let total = vals.volumeTotalCapacity,
           let avail = vals.volumeAvailableCapacityForImportantUsage {
            return (UInt64(max(0, avail)), UInt64(max(0, total)))
        }
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: path) {
            let total = (attrs[.systemSize] as? NSNumber)?.uint64Value ?? 0
            let free = (attrs[.systemFreeSize] as? NSNumber)?.uint64Value ?? 0
            return (free, total)
        }
        return (0, 0)
    }

    /// 지정 경로를 `getattrlistbulk` 병렬 스캔하여 Sunburst/트리맵용 `DiskNode` 트리를 생성한다.
    public func scan(
        rootURL: URL,
        maxDepth: Int = 5,
        maxChildrenPerNode: Int = 28,
        onProgress: (@Sendable (DiskScanProgress) -> Void)? = nil
    ) -> DiskScanResult {
        let stdRoot = rootURL.standardizedFileURL
        var rootStat = Darwin.stat()
        guard Darwin.lstat(stdRoot.path, &rootStat) == 0 else {
            let vol = volumeCapacity(for: "/")
            let empty = DiskNode(name: stdRoot.lastPathComponent, path: stdRoot.path, sizeBytes: 0, isDirectory: true, fileCount: 0, depth: 0)
            return DiskScanResult(root: empty, volumeTotalBytes: vol.totalBytes, volumeAvailableBytes: vol.availableBytes, scannedFiles: 0, elapsedSeconds: 0, cancelled: false)
        }

        let control = ScanControl(
            rootDev: rootStat.st_dev,
            maxDepth: max(1, maxDepth),
            maxChildrenPerNode: max(6, maxChildrenPerNode),
            onProgress: onProgress
        )
        activeLock.lock()
        activeControl?.cancel()
        activeControl = control
        activeLock.unlock()

        let rootNode = scanRootParallel(path: stdRoot.path, control: control)

        activeLock.lock()
        if activeControl === control {
            activeControl = nil
        }
        activeLock.unlock()

        let elapsed = CFAbsoluteTimeGetCurrent() - control.startTime
        let vol = volumeCapacity(for: stdRoot.path)
        control.lock.lock()
        let totalFiles = control.scannedFiles
        let wasCancelled = control.cancelled
        control.lock.unlock()

        onProgress?(DiskScanProgress(
            scannedFiles: totalFiles,
            scannedBytes: rootNode.sizeBytes,
            currentPath: stdRoot.path,
            isFinished: true,
            elapsedSeconds: elapsed
        ))

        return DiskScanResult(
            root: rootNode,
            volumeTotalBytes: vol.totalBytes,
            volumeAvailableBytes: vol.availableBytes,
            scannedFiles: totalFiles,
            elapsedSeconds: elapsed,
            cancelled: wasCancelled
        )
    }

    /// 단일 디렉터리의 실제 APFS 할당 용량(바이트)을 `getattrlistbulk`로 고속 계산한다(하드링크 중복 제거).
    public func fastDirectorySize(at url: URL, maxEntries: Int = 200_000) -> UInt64 {
        let std = url.standardizedFileURL
        var st = Darwin.stat()
        guard Darwin.lstat(std.path, &st) == 0 else { return 0 }
        let mode = st.st_mode & S_IFMT
        if mode == S_IFREG {
            return UInt64(max(0, st.st_blocks * 512 > 0 ? st.st_blocks * 512 : st.st_size))
        }
        guard mode == S_IFDIR else { return 0 }

        var remaining = maxEntries
        var seenFileIDs = Set<UInt64>()
        return fastSizeRecursive(path: std.path, rootDev: st.st_dev, remaining: &remaining, seenFileIDs: &seenFileIDs)
    }

    /// 보호 경로 불변식: `Group Containers`, `Documents`, `Desktop`, `Downloads`, 시스템 루트, 홈 루트, Modiv 볼트 및 심볼릭 링크 탈출 차단.
    public static func isProtectedPath(_ rawPath: String) -> Bool {
        let guardChecker = CleanerSafetyGuard()
        return guardChecker.isProtectedOrSymlinkEscape(rawPath, protectUserDocumentSubtrees: true) != nil
    }

    /// 수집함(Collector)에 담긴 경로들을 보호 불변식(심볼릭 링크 탈출·실행 중 앱 포함) 검증 후 복구 가능한 휴지통으로 이동한다.
    public func trashCollectedPaths(
        _ paths: [String],
        safetyGuard: CleanerSafetyGuard = CleanerSafetyGuard(),
        trashPerformer: CleanerTrashPerformer = SystemTrashPerformer()
    ) -> CollectorTrashReport {
        var trashed: [String] = []
        var blocked: [String] = []
        var failed: [String] = []
        var freedBytes: UInt64 = 0

        for raw in paths {
            let url = URL(fileURLWithPath: raw).standardizedFileURL
            let stdPath = url.path

            if safetyGuard.validateForTrash(rawPath: stdPath, protectUserDocumentSubtrees: true) != nil {
                blocked.append(stdPath)
                continue
            }
            guard trashPerformer.fileExists(atPath: stdPath) else {
                failed.append(stdPath)
                continue
            }

            let size = fastDirectorySize(at: url, maxEntries: 50_000)
            do {
                _ = try trashPerformer.moveToTrash(itemURL: url)
                trashed.append(stdPath)
                freedBytes &+= size
            } catch {
                failed.append(stdPath)
            }
        }

        return CollectorTrashReport(
            trashed: trashed,
            blocked: blocked,
            failed: failed,
            freedBytes: freedBytes
        )
    }

    // MARK: - Darwin getattrlistbulk Implementation

    private struct BulkEntry {
        let name: String
        let isDirectory: Bool
        let allocSize: UInt64
        let fileID: UInt64
    }

    private func readDirectoryBulk(path: String) -> [BulkEntry] {
        let fd = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NONBLOCK)
        guard fd >= 0 else { return [] }
        defer { Darwin.close(fd) }

        var attrList = attrlist()
        attrList.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrList.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
            | attrgroup_t(ATTR_CMN_NAME)
            | attrgroup_t(ATTR_CMN_OBJTYPE)
            | attrgroup_t(ATTR_CMN_FILEID)
        attrList.fileattr = attrgroup_t(ATTR_FILE_TOTALSIZE) | attrgroup_t(ATTR_FILE_ALLOCSIZE)

        let bufferSize = 64 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 8)
        defer { buffer.deallocate() }

        var results: [BulkEntry] = []

        while true {
            let count = getattrlistbulk(fd, &attrList, buffer, bufferSize, 0)
            if count <= 0 { break }

            var offset = 0
            for _ in 0..<count {
                guard offset + 4 <= bufferSize else { break }
                let entryStart = buffer.advanced(by: offset)
                let entryLen = Int(entryStart.loadUnaligned(as: UInt32.self))
                guard entryLen >= 4, offset + entryLen <= bufferSize else { break }

                var cursor = entryStart.advanced(by: 4)
                let returned = cursor.loadUnaligned(as: attribute_set_t.self)
                cursor = cursor.advanced(by: MemoryLayout<attribute_set_t>.size)

                var name = ""
                if (returned.commonattr & attrgroup_t(ATTR_CMN_NAME)) != 0 {
                    let nameRef = cursor.loadUnaligned(as: attrreference_t.self)
                    let strPtr = cursor.advanced(by: Int(nameRef.attr_dataoffset))
                    name = String(cString: strPtr.assumingMemoryBound(to: CChar.self))
                    cursor = cursor.advanced(by: MemoryLayout<attrreference_t>.size)
                }

                var objType: fsobj_type_t = 0
                if (returned.commonattr & attrgroup_t(ATTR_CMN_OBJTYPE)) != 0 {
                    objType = cursor.loadUnaligned(as: fsobj_type_t.self)
                    cursor = cursor.advanced(by: MemoryLayout<fsobj_type_t>.size)
                }

                var fileID: UInt64 = 0
                if (returned.commonattr & attrgroup_t(ATTR_CMN_FILEID)) != 0 {
                    fileID = cursor.loadUnaligned(as: UInt64.self)
                    cursor = cursor.advanced(by: MemoryLayout<UInt64>.size)
                }

                var totalSize: off_t = 0
                if (returned.fileattr & attrgroup_t(ATTR_FILE_TOTALSIZE)) != 0 {
                    totalSize = cursor.loadUnaligned(as: off_t.self)
                    cursor = cursor.advanced(by: MemoryLayout<off_t>.size)
                }

                var allocSize: off_t = 0
                if (returned.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE)) != 0 {
                    allocSize = cursor.loadUnaligned(as: off_t.self)
                }

                offset += entryLen

                if name.isEmpty || name == "." || name == ".." { continue }
                // Skip symlinks (VLNK = 5) so we never double count or loop
                if objType == UInt32(VLNK.rawValue) { continue }

                let isDir = (objType == UInt32(VDIR.rawValue))
                let effectiveSize: UInt64
                if isDir {
                    effectiveSize = 0
                } else {
                    let chosen = allocSize > 0 ? allocSize : totalSize
                    effectiveSize = UInt64(max(0, chosen))
                }
                results.append(BulkEntry(name: name, isDirectory: isDir, allocSize: effectiveSize, fileID: fileID))
            }
        }
        return results
    }

    private func scanRootParallel(path: String, control: ScanControl) -> DiskNode {
        let entries = readDirectoryBulk(path: path)
        var dirs: [BulkEntry] = []
        var fileNodes: [DiskNode] = []
        var directFileBytes: UInt64 = 0
        var directFileCount = 0

        for entry in entries {
            let childPath = path == "/" ? "/\(entry.name)" : "\(path)/\(entry.name)"
            if entry.isDirectory {
                if Self.skippedSystemPaths.contains(childPath) { continue }
                var st = Darwin.stat()
                if Darwin.lstat(childPath, &st) == 0 && st.st_dev != control.rootDev { continue }
                dirs.append(entry)
            } else {
                let effectiveBytes = control.markFileIDIfNew(entry.fileID) ? entry.allocSize : 0
                directFileBytes &+= effectiveBytes
                directFileCount += 1
                if effectiveBytes >= 1_048_576 {
                    fileNodes.append(DiskNode(
                        name: entry.name,
                        path: childPath,
                        sizeBytes: effectiveBytes,
                        isDirectory: false,
                        fileCount: 1,
                        depth: 1
                    ))
                }
            }
        }

        control.record(files: directFileCount, bytes: directFileBytes, path: path)

        // Parallel scan across top-level subdirectories
        var dirNodes = [DiskNode?](repeating: nil, count: dirs.count)
        let dirLock = NSLock()
        if !dirs.isEmpty {
            DispatchQueue.concurrentPerform(iterations: dirs.count) { idx in
                if control.isCancelled() { return }
                let d = dirs[idx]
                let childPath = path == "/" ? "/\(d.name)" : "\(path)/\(d.name)"
                let node = scanDirectoryRecursive(path: childPath, name: d.name, depth: 1, control: control)
                dirLock.lock()
                dirNodes[idx] = node
                dirLock.unlock()
            }
        }

        var children = dirNodes.compactMap { $0 } + fileNodes
        let totalDirBytes = dirNodes.compactMap { $0 }.reduce(UInt64(0)) { $0 &+ $1.sizeBytes }
        let totalDirFiles = dirNodes.compactMap { $0 }.reduce(0) { $0 + $1.fileCount }
        let totalBytes = totalDirBytes &+ directFileBytes
        let totalFiles = totalDirFiles + directFileCount

        children = pruneAndSortChildren(children, parentPath: path, depth: 1, maxChildren: control.maxChildrenPerNode)

        let displayName = URL(fileURLWithPath: path).lastPathComponent
        return DiskNode(
            name: displayName.isEmpty ? path : displayName,
            path: path,
            sizeBytes: totalBytes,
            isDirectory: true,
            fileCount: totalFiles,
            depth: 0,
            children: children
        )
    }

    private func scanDirectoryRecursive(
        path: String,
        name: String,
        depth: Int,
        control: ScanControl
    ) -> DiskNode {
        if control.isCancelled() {
            return DiskNode(name: name, path: path, sizeBytes: 0, isDirectory: true, fileCount: 0, depth: depth)
        }

        let entries = readDirectoryBulk(path: path)
        var totalBytes: UInt64 = 0
        var totalFiles = 0
        var children: [DiskNode] = []
        let buildChildren = depth < control.maxDepth

        var batchFiles = 0
        var batchBytes: UInt64 = 0

        for entry in entries {
            if control.isCancelled() { break }
            let childPath = "\(path)/\(entry.name)"
            if entry.isDirectory {
                if Self.skippedSystemPaths.contains(childPath) { continue }
                if buildChildren {
                    let sub = scanDirectoryRecursive(path: childPath, name: entry.name, depth: depth + 1, control: control)
                    totalBytes &+= sub.sizeBytes
                    totalFiles += sub.fileCount
                    if sub.sizeBytes > 0 {
                        children.append(sub)
                    }
                } else {
                    var subCount = 0
                    let subSize = accumulateSubtreeSize(path: childPath, control: control, fileCount: &subCount)
                    totalBytes &+= subSize
                    totalFiles += subCount
                }
            } else {
                let effectiveBytes = control.markFileIDIfNew(entry.fileID) ? entry.allocSize : 0
                totalBytes &+= effectiveBytes
                totalFiles += 1
                batchFiles += 1
                batchBytes &+= effectiveBytes
                if buildChildren && effectiveBytes >= 512_000 {
                    children.append(DiskNode(
                        name: entry.name,
                        path: childPath,
                        sizeBytes: effectiveBytes,
                        isDirectory: false,
                        fileCount: 1,
                        depth: depth + 1
                    ))
                }
            }
        }

        if batchFiles > 0 {
            control.record(files: batchFiles, bytes: batchBytes, path: path)
        }

        if buildChildren && !children.isEmpty {
            children = pruneAndSortChildren(children, parentPath: path, depth: depth + 1, maxChildren: control.maxChildrenPerNode)
        }

        return DiskNode(
            name: name,
            path: path,
            sizeBytes: totalBytes,
            isDirectory: true,
            fileCount: totalFiles,
            depth: depth,
            children: children
        )
    }

    private func accumulateSubtreeSize(path: String, control: ScanControl, fileCount: inout Int) -> UInt64 {
        if control.isCancelled() { return 0 }
        let entries = readDirectoryBulk(path: path)
        var total: UInt64 = 0
        var localFiles = 0
        var localBytes: UInt64 = 0
        for entry in entries {
            if control.isCancelled() { break }
            if entry.isDirectory {
                let childPath = "\(path)/\(entry.name)"
                if Self.skippedSystemPaths.contains(childPath) { continue }
                total &+= accumulateSubtreeSize(path: childPath, control: control, fileCount: &fileCount)
            } else {
                let effectiveBytes = control.markFileIDIfNew(entry.fileID) ? entry.allocSize : 0
                total &+= effectiveBytes
                fileCount += 1
                localFiles += 1
                localBytes &+= effectiveBytes
            }
        }
        if localFiles > 0 {
            control.record(files: localFiles, bytes: localBytes, path: path)
        }
        return total
    }

    private func fastSizeRecursive(
        path: String,
        rootDev: dev_t,
        remaining: inout Int,
        seenFileIDs: inout Set<UInt64>
    ) -> UInt64 {
        guard remaining > 0 else { return 0 }
        let entries = readDirectoryBulk(path: path)
        var total: UInt64 = 0
        for entry in entries {
            remaining -= 1
            if remaining <= 0 { break }
            if entry.isDirectory {
                let childPath = "\(path)/\(entry.name)"
                if Self.skippedSystemPaths.contains(childPath) { continue }
                total &+= fastSizeRecursive(path: childPath, rootDev: rootDev, remaining: &remaining, seenFileIDs: &seenFileIDs)
            } else {
                if entry.fileID == 0 || seenFileIDs.insert(entry.fileID).inserted {
                    total &+= entry.allocSize
                }
            }
        }
        return total
    }

    private func pruneAndSortChildren(
        _ nodes: [DiskNode],
        parentPath: String,
        depth: Int,
        maxChildren: Int
    ) -> [DiskNode] {
        let sorted = nodes.sorted { $0.sizeBytes > $1.sizeBytes }
        guard sorted.count > maxChildren else { return sorted }
        let kept = Array(sorted.prefix(maxChildren - 1))
        let tail = sorted.dropFirst(maxChildren - 1)
        let otherBytes = tail.reduce(UInt64(0)) { $0 &+ $1.sizeBytes }
        let otherFiles = tail.reduce(0) { $0 + $1.fileCount }
        guard otherBytes > 0 else { return kept }
        let otherNode = DiskNode(
            name: "Other (\(tail.count))",
            path: "\(parentPath)/__modiv_other__",
            sizeBytes: otherBytes,
            isDirectory: false,
            fileCount: otherFiles,
            depth: depth
        )
        return kept + [otherNode]
    }
}
