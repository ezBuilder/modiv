import Darwin
import Foundation

// MARK: - Execution Plan, Skip Reasons & Audit Records

public enum AutoFolderSkipReason: String, Codable, CaseIterable, Sendable, Equatable {
    case conditionNotMatched
    case protectedPath
    case fileInUse
    case loopPrevented
    case sameSourceAndDestination
    case tagAlreadyPresent
    case noOpSameName
    case emptyDestination
    case symlinkBlocked
    case sourceMissing
    case executionFailed
    case contentUnreadable
}

public enum AutoFolderExecutionOutcome: Codable, Sendable, Equatable {
    case executed
    case skipped(AutoFolderSkipReason)
    case failed(String)
}

public struct AutoFolderSkippedItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let sourcePath: String
    public let reason: AutoFolderSkipReason

    public init(id: UUID = UUID(), sourcePath: String, reason: AutoFolderSkipReason) {
        self.id = id
        self.sourcePath = sourcePath
        self.reason = reason
    }
}

public struct AutoFolderExecutionRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let ruleID: UUID?
    public let ruleName: String
    public let sourcePath: String
    public let destinationPath: String?
    public let actionKind: AutoFolderActionKind
    public let outcome: AutoFolderExecutionOutcome
    public let matchedReasons: [String]
    public let undoEntryID: UUID?
    public var undoneAt: Date?
    public var undoneToPath: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        ruleID: UUID? = nil,
        ruleName: String,
        sourcePath: String,
        destinationPath: String? = nil,
        actionKind: AutoFolderActionKind,
        outcome: AutoFolderExecutionOutcome,
        matchedReasons: [String] = [],
        undoEntryID: UUID? = nil,
        undoneAt: Date? = nil,
        undoneToPath: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.ruleID = ruleID
        self.ruleName = ruleName
        self.sourcePath = sourcePath
        self.destinationPath = destinationPath
        self.actionKind = actionKind
        self.outcome = outcome
        self.matchedReasons = matchedReasons
        self.undoEntryID = undoEntryID
        self.undoneAt = undoneAt
        self.undoneToPath = undoneToPath
    }
}

public struct AutoFolderPlan: Sendable, Equatable {
    public let ruleID: UUID
    public let ruleName: String
    public let matchedItems: [AutoFolderPreviewItem]
    public let skippedItems: [AutoFolderSkippedItem]

    public init(
        ruleID: UUID,
        ruleName: String,
        matchedItems: [AutoFolderPreviewItem],
        skippedItems: [AutoFolderSkippedItem]
    ) {
        self.ruleID = ruleID
        self.ruleName = ruleName
        self.matchedItems = matchedItems
        self.skippedItems = skippedItems
    }
}

public struct AutoFolderExecutionReport: Sendable, Equatable {
    public let executedEntries: [AutoFolderUndoEntry]
    public let records: [AutoFolderExecutionRecord]

    public init(executedEntries: [AutoFolderUndoEntry], records: [AutoFolderExecutionRecord]) {
        self.executedEntries = executedEntries
        self.records = records
    }
}

// MARK: - Undo Safety Models

public enum AutoFolderUndoConflictPolicy: String, Codable, Sendable, Equatable {
    /// Never overwrite an existing file at originalPath; restore beside it with a unique name.
    case keepBoth
    /// Never overwrite; leave the item in place and keep the undo entry available.
    case skipOnConflict
}

public enum AutoFolderUndoResult: Sendable, Equatable {
    case restored(to: String)
    case restoredWithNewName(to: String)
    case skippedConflict(existingPath: String)
    case failedMissingSource
    case failedProtectedPath
    case alreadyUndone
    case notFound
    case failed(String)

    public var didRestore: Bool {
        switch self {
        case .restored, .restoredWithNewName:
            return true
        default:
            return false
        }
    }
}

// MARK: - Symlink-Aware Protected Path Guard

public enum AutoFolderPathGuard {
    private static let blockedRoots = [
        "/System",
        "/Library",
        "/Applications",
        "/usr",
        "/bin",
        "/sbin",
        "/etc",
        "/private/etc"
    ]

    private static func realpathString(_ path: String) -> String {
        if let cStr = realpath(path, nil) {
            defer { free(cStr) }
            return String(cString: cStr)
        }
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    /// Resolves symlinks even when trailing path components do not yet exist.
    public static func canonicalPath(_ rawPath: String) -> String {
        let expanded = (rawPath as NSString).expandingTildeInPath
        let standardized = (expanded as NSString).standardizingPath
        let fm = FileManager.default

        if fm.fileExists(atPath: standardized) {
            return realpathString(standardized)
        }

        // Walk upward until we find an existing ancestor, resolve symlinks on it, then re-append tail.
        var cursor = URL(fileURLWithPath: standardized)
        var tail: [String] = []
        while cursor.path != "/" && !fm.fileExists(atPath: cursor.path) {
            tail.append(cursor.lastPathComponent)
            cursor.deleteLastPathComponent()
        }
        var resolved = URL(fileURLWithPath: realpathString(cursor.path))
        for component in tail.reversed() {
            resolved.appendPathComponent(component)
        }
        return (resolved.path as NSString).standardizingPath
    }

    public static func isProtectedPath(_ path: String) -> Bool {
        let expanded = (path as NSString).expandingTildeInPath
        let standardized = (expanded as NSString).standardizingPath
        let resolved = canonicalPath(expanded)

        if checkProtectedSinglePath(standardized) || checkProtectedSinglePath(resolved) {
            return true
        }

        // Also check direct symlink destination if path itself is a symlink (even dangling).
        if let linkTarget = try? FileManager.default.destinationOfSymbolicLink(atPath: standardized) {
            let fullTarget: String
            if linkTarget.hasPrefix("/") {
                fullTarget = (linkTarget as NSString).standardizingPath
            } else {
                let parent = (standardized as NSString).deletingLastPathComponent
                fullTarget = ((parent as NSString).appendingPathComponent(linkTarget) as NSString).standardizingPath
            }
            if checkProtectedSinglePath(fullTarget) || checkProtectedSinglePath(canonicalPath(fullTarget)) {
                return true
            }
        }
        return false
    }

    public static func isSymlink(_ url: URL) -> Bool {
        guard let rv = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]) else {
            return false
        }
        return rv.isSymbolicLink == true
    }

    private static func checkProtectedSinglePath(_ std: String) -> Bool {
        if std == "/" { return true }

        for root in blockedRoots {
            if std == root || std.hasPrefix(root + "/") {
                return true
            }
        }

        // Block /private/var and /var except macOS temporary directories (/private/var/folders, /private/var/tmp).
        if std == "/private/var" || std.hasPrefix("/private/var/") {
            let allowedVar = std == "/private/var/folders"
                || std.hasPrefix("/private/var/folders/")
                || std == "/private/var/tmp"
                || std.hasPrefix("/private/var/tmp/")
            if !allowedVar {
                return true
            }
        }
        if std == "/var" || std.hasPrefix("/var/") {
            let allowedVar = std == "/var/folders"
                || std.hasPrefix("/var/folders/")
                || std == "/var/tmp"
                || std.hasPrefix("/var/tmp/")
            if !allowedVar {
                return true
            }
        }

        let sensitiveSegments = ["/.git", "/.ssh", "/.gnupg"]
        for seg in sensitiveSegments {
            if std.contains(seg + "/") || std.hasSuffix(seg) {
                return true
            }
        }
        return false
    }

    /// Computes a collision-free URL inside `directory`, never overwriting existing files or already-reserved targets.
    public static func uniqueDestinationURL(
        in directory: URL,
        fileName: String,
        reserving reservedLowerPaths: inout Set<String>,
        suffixTag: String? = nil,
        excludingSourcePath: String? = nil
    ) -> URL {
        let fm = FileManager.default
        let excludedLower = excludingSourcePath.map { canonicalPath($0).lowercased() }

        func isAvailable(_ candidate: URL) -> Bool {
            let lower = canonicalPath(candidate.path).lowercased()
            if reservedLowerPaths.contains(lower) {
                return false
            }
            if let excludedLower, lower == excludedLower {
                return true
            }
            return !fm.fileExists(atPath: candidate.path)
        }

        let initial = directory.appendingPathComponent(fileName)
        if suffixTag == nil && isAvailable(initial) {
            reservedLowerPaths.insert(canonicalPath(initial.path).lowercased())
            return initial
        }

        let ext = initial.pathExtension
        let stem = initial.deletingPathExtension().lastPathComponent

        if let tag = suffixTag {
            let taggedName = ext.isEmpty ? "\(stem) (\(tag))" : "\(stem) (\(tag)).\(ext)"
            let tagged = directory.appendingPathComponent(taggedName)
            if isAvailable(tagged) {
                reservedLowerPaths.insert(canonicalPath(tagged.path).lowercased())
                return tagged
            }
            for i in 2...999 {
                let candidateName = ext.isEmpty ? "\(stem) (\(tag) \(i))" : "\(stem) (\(tag) \(i)).\(ext)"
                let candidate = directory.appendingPathComponent(candidateName)
                if isAvailable(candidate) {
                    reservedLowerPaths.insert(canonicalPath(candidate.path).lowercased())
                    return candidate
                }
            }
        } else {
            for i in 2...999 {
                let candidateName = ext.isEmpty ? "\(stem) (\(i))" : "\(stem) (\(i)).\(ext)"
                let candidate = directory.appendingPathComponent(candidateName)
                if isAvailable(candidate) {
                    reservedLowerPaths.insert(canonicalPath(candidate.path).lowercased())
                    return candidate
                }
            }
        }

        let fallback = directory.appendingPathComponent("\(UUID().uuidString)_\(fileName)")
        reservedLowerPaths.insert(canonicalPath(fallback.path).lowercased())
        return fallback
    }
}

// MARK: - In-Use / Active Download Detector

public enum AutoFolderInUseDetector {
    /// Extensions commonly used by browsers, download managers, and partial copies.
    public static let inProgressExtensions: Set<String> = [
        "crdownload",
        "download",
        "part",
        "partial",
        "tmp",
        "temp",
        "incomplete",
        "filepart",
        "opdownload",
        "aria2",
        "!qb",
        "bc!"
    ]

    public static func isFileInUse(
        url: URL,
        now: Date = Date(),
        settlingSeconds: TimeInterval = 0
    ) -> Bool {
        let ext = url.pathExtension.lowercased()
        if inProgressExtensions.contains(ext) {
            return true
        }

        let lowerName = url.lastPathComponent.lowercased()
        if lowerName.hasSuffix(".crdownload")
            || lowerName.hasSuffix(".part")
            || lowerName.hasSuffix(".download")
            || lowerName.hasSuffix(".!qb")
            || lowerName.hasSuffix(".aria2") {
            return true
        }

        // macOS standard download / Finder copy progress extended attribute.
        let path = url.path
        if getxattr(path, "com.apple.progress.fractionCompleted", nil, 0, 0, 0) >= 0 {
            return true
        }

        // iCloud Drive placeholder not yet downloaded.
        if let rv = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey, .contentModificationDateKey]) {
            if rv.ubiquitousItemDownloadingStatus == .notDownloaded {
                return true
            }
            if settlingSeconds > 0, let modDate = rv.contentModificationDate {
                let age = now.timeIntervalSince(modDate)
                if age >= 0 && age < settlingSeconds {
                    return true
                }
            }
        }

        // Check advisory exclusive lock via non-blocking flock.
        let fd = open(path, O_RDONLY | O_NONBLOCK)
        if fd >= 0 {
            defer { close(fd) }
            if flock(fd, LOCK_EX | LOCK_NB) != 0 {
                if errno == EWOULDBLOCK || errno == EAGAIN {
                    return true
                }
            } else {
                _ = flock(fd, LOCK_UN)
            }
        }

        return false
    }
}

// MARK: - File Identity & Loop Prevention Guard

public struct AutoFolderFileIdentity: Hashable, Sendable {
    public let key: String

    public static func identify(url: URL) -> AutoFolderFileIdentity {
        var st = stat()
        if stat(url.path, &st) == 0 {
            return AutoFolderFileIdentity(key: "ino:\(st.st_dev):\(st.st_ino)")
        }
        return AutoFolderFileIdentity(key: "path:\(AutoFolderPathGuard.canonicalPath(url.path))")
    }
}

public final class AutoFolderLoopGuard: @unchecked Sendable {
    private let lock = NSLock()
    /// ruleID -> fileIdentityKey -> (byteSize, mtimeSeconds)
    private var appliedFingerprints: [UUID: [String: (Int64, Int64)]] = [:]
    /// fileIdentityKey -> set of canonical directories already visited
    private var visitedDirectories: [String: Set<String>] = [:]
    /// fileIdentityKey -> total transitions count
    private var transitionCounts: [String: Int] = [:]
    private let maxTransitionsPerFile: Int

    public init(maxTransitionsPerFile: Int = 4) {
        self.maxTransitionsPerFile = maxTransitionsPerFile
    }

    public func shouldBlock(
        ruleID: UUID,
        fileIdentity: AutoFolderFileIdentity,
        byteSize: Int64,
        modificationDate: Date?,
        proposedDestinationDir: String?
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        let mtimeSec = Int64((modificationDate ?? .distantPast).timeIntervalSince1970)
        if let prev = appliedFingerprints[ruleID]?[fileIdentity.key],
           prev.0 == byteSize && prev.1 == mtimeSec {
            return true
        }

        if let destDir = proposedDestinationDir {
            let canonDest = AutoFolderPathGuard.canonicalPath(destDir).lowercased()
            if let visited = visitedDirectories[fileIdentity.key], visited.contains(canonDest) {
                return true
            }
            if (transitionCounts[fileIdentity.key] ?? 0) >= maxTransitionsPerFile {
                return true
            }
        }
        return false
    }

    public func recordExecution(
        ruleID: UUID,
        fileIdentity: AutoFolderFileIdentity,
        byteSize: Int64,
        modificationDate: Date?,
        sourceDir: String,
        destinationDir: String?
    ) {
        lock.lock()
        defer { lock.unlock() }

        let mtimeSec = Int64((modificationDate ?? .distantPast).timeIntervalSince1970)
        var byRule = appliedFingerprints[ruleID] ?? [:]
        byRule[fileIdentity.key] = (byteSize, mtimeSec)
        appliedFingerprints[ruleID] = byRule

        let canonSrc = AutoFolderPathGuard.canonicalPath(sourceDir).lowercased()
        var visited = visitedDirectories[fileIdentity.key] ?? []
        visited.insert(canonSrc)
        if let destDir = destinationDir {
            let canonDest = AutoFolderPathGuard.canonicalPath(destDir).lowercased()
            if canonDest != canonSrc {
                transitionCounts[fileIdentity.key, default: 0] += 1
            }
        }
        visitedDirectories[fileIdentity.key] = visited
    }

    public func clearRecord(for fileIdentity: AutoFolderFileIdentity) {
        lock.lock()
        defer { lock.unlock() }
        for ruleID in appliedFingerprints.keys {
            appliedFingerprints[ruleID]?.removeValue(forKey: fileIdentity.key)
        }
        visitedDirectories.removeValue(forKey: fileIdentity.key)
        transitionCounts.removeValue(forKey: fileIdentity.key)
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        appliedFingerprints.removeAll()
        visitedDirectories.removeAll()
        transitionCounts.removeAll()
    }
}

// MARK: - Two-Phase Safe Batch Renamer (Swaps, Cycles, Case-Only Renames, Zero Overwrite)

public struct SafeBatchRenameItem: Sendable, Equatable {
    public let sourceURL: URL
    public let proposedName: String

    public init(sourceURL: URL, proposedName: String) {
        self.sourceURL = sourceURL
        self.proposedName = proposedName
    }
}

public enum SafeBatchRenamer {
    /// Applies batch renames using a two-phase temporary staging protocol:
    /// - Case-only renames (`a.txt` -> `A.txt`) succeed on case-insensitive APFS without `(2)` suffix.
    /// - Swaps (`a.txt` -> `b.txt`, `b.txt` -> `a.txt`) and cycles (`a->b->c->a`) succeed atomically.
    /// - Collisions with external existing files or duplicate batch targets never overwrite; unique names are assigned.
    /// - Failure during staging rolls back all already-staged files to their original names.
    public static func apply(
        items: [SafeBatchRenameItem],
        ruleName: String = "Batch Rename",
        now: Date = Date(),
        settlingSeconds: TimeInterval = 0
    ) -> [AutoFolderUndoEntry] {
        let fm = FileManager.default

        // Filter valid, changing, non-protected, non-in-use items.
        var active: [(source: URL, parent: URL, targetName: String)] = []
        var seenSources: Set<String> = []
        for item in items {
            let trimmedName = item.proposedName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty, !trimmedName.contains("/") else { continue }
            guard item.sourceURL.lastPathComponent != trimmedName else { continue }

            let parent = item.sourceURL.deletingLastPathComponent()
            guard !AutoFolderPathGuard.isProtectedPath(parent.path),
                  !AutoFolderPathGuard.isProtectedPath(item.sourceURL.path),
                  !AutoFolderPathGuard.isSymlink(item.sourceURL) else { continue }
            guard fm.fileExists(atPath: item.sourceURL.path) else { continue }
            guard !AutoFolderInUseDetector.isFileInUse(url: item.sourceURL, now: now, settlingSeconds: settlingSeconds) else { continue }

            let canonSrc = AutoFolderPathGuard.canonicalPath(item.sourceURL.path).lowercased()
            guard !seenSources.contains(canonSrc) else { continue }
            seenSources.insert(canonSrc)
            active.append((item.sourceURL, parent, trimmedName))
        }

        guard !active.isEmpty else { return [] }

        // Phase 1: Stage every active source to a unique temporary file in its own parent directory.
        struct StagedEntry {
            let originalURL: URL
            let parent: URL
            let tempURL: URL
            let desiredName: String
        }

        var staged: [StagedEntry] = []
        for entry in active {
            let tempName = ".modiv-rename-tmp-\(UUID().uuidString)-\(entry.source.lastPathComponent)"
            let tempURL = entry.parent.appendingPathComponent(tempName)
            do {
                try fm.moveItem(at: entry.source, to: tempURL)
                staged.append(StagedEntry(
                    originalURL: entry.source,
                    parent: entry.parent,
                    tempURL: tempURL,
                    desiredName: entry.targetName
                ))
            } catch {
                // Roll back all previously staged items so no files are stranded.
                for done in staged.reversed() {
                    try? fm.moveItem(at: done.tempURL, to: done.originalURL)
                }
                return []
            }
        }

        // Phase 2: Move each staged temp file to its collision-free final destination.
        var reserved: Set<String> = []
        var completed: [AutoFolderUndoEntry] = []

        for entry in staged {
            let finalURL = AutoFolderPathGuard.uniqueDestinationURL(
                in: entry.parent,
                fileName: entry.desiredName,
                reserving: &reserved
            )
            do {
                try fm.moveItem(at: entry.tempURL, to: finalURL)
                completed.append(
                    AutoFolderUndoEntry(
                        timestamp: now,
                        ruleName: ruleName,
                        originalPath: entry.originalURL.path,
                        newPath: finalURL.path,
                        actionKind: .renamePattern
                    )
                )
            } catch {
                // Restore this item back to its original path if final move failed.
                try? fm.moveItem(at: entry.tempURL, to: entry.originalURL)
            }
        }

        return completed
    }
}
