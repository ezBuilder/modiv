import Foundation

/// Pure filtering and state-tracking logic for Notch & File Shelf watched folder auto-add.
/// Reference-only: never copies, moves, or deletes original files on disk.
public enum ShelfWatchFolderLogic {
    /// Extensions treated as temporary, backup, or in-progress partial downloads.
    public static let excludedExtensions: Set<String> = [
        "download",
        "part",
        "crdownload",
        "tmp",
        "temp",
        "opdownload",
        "partial",
        "filepart",
        "swp",
        "swo",
        "bak"
    ]

    /// Returns true if a file should be ignored by watched-folder auto-add
    /// (hidden files, temporary files, or partial browser downloads).
    public static func shouldIgnoreFile(at url: URL) -> Bool {
        let name = url.lastPathComponent
        if name.isEmpty || name.hasPrefix(".") || name.hasSuffix("~") {
            return true
        }
        let ext = url.pathExtension.lowercased()
        if !ext.isEmpty && excludedExtensions.contains(ext) {
            return true
        }
        return false
    }

    /// Captures direct child paths already present when watching starts so existing files are never auto-added.
    public static func snapshotExistingPaths(
        in directory: URL,
        fileManager: FileManager = .default
    ) -> Set<String> {
        let stdDir = directory.standardizedFileURL
        guard let children = try? fileManager.contentsOfDirectory(
            at: stdDir,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            return []
        }
        return Set(children.map { $0.standardizedFileURL.path })
    }

    /// Filters candidate URLs down to newly created, eligible direct-child regular files.
    public static func filterNewEligibleURLs(
        candidates: [URL],
        knownPaths: Set<String>,
        alreadyOnShelfPaths: Set<String>,
        watchedDirectory: URL,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        isDirectory: (String) -> Bool = { path in
            var dirFlag: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &dirFlag) && dirFlag.boolValue
        }
    ) -> [URL] {
        let stdWatchPath = watchedDirectory.standardizedFileURL.path
        var seenInBatch: Set<String> = []
        var accepted: [URL] = []

        for rawURL in candidates {
            let stdURL = rawURL.standardizedFileURL
            let path = stdURL.path
            let parentPath = stdURL.deletingLastPathComponent().standardizedFileURL.path

            guard parentPath == stdWatchPath else { continue }
            guard !shouldIgnoreFile(at: stdURL) else { continue }
            guard !knownPaths.contains(path) else { continue }
            guard !alreadyOnShelfPaths.contains(path) else { continue }
            guard !seenInBatch.contains(path) else { continue }
            guard fileExists(path) else { continue }
            guard !isDirectory(path) else { continue }

            seenInBatch.insert(path)
            accepted.append(stdURL)
        }
        return accepted
    }
}

/// Pure value-type state tracker for a single watched folder session.
public struct ShelfWatchFolderState: Sendable, Equatable {
    public private(set) var watchedDirectoryPath: String?
    public private(set) var knownPaths: Set<String>

    public init(watchedDirectoryPath: String? = nil, knownPaths: Set<String> = []) {
        self.watchedDirectoryPath = watchedDirectoryPath
        self.knownPaths = knownPaths
    }

    public mutating func beginWatching(directory: URL, initialExistingPaths: Set<String>) {
        self.watchedDirectoryPath = directory.standardizedFileURL.path
        self.knownPaths = initialExistingPaths
    }

    public mutating func stopWatching() {
        self.watchedDirectoryPath = nil
        self.knownPaths = []
    }

    public mutating func acceptNewCandidates(
        _ candidates: [URL],
        alreadyOnShelfPaths: Set<String>,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        isDirectory: (String) -> Bool = { path in
            var dirFlag: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &dirFlag) && dirFlag.boolValue
        }
    ) -> [URL] {
        guard let dirPath = watchedDirectoryPath else { return [] }
        let eligible = ShelfWatchFolderLogic.filterNewEligibleURLs(
            candidates: candidates,
            knownPaths: knownPaths,
            alreadyOnShelfPaths: alreadyOnShelfPaths,
            watchedDirectory: URL(fileURLWithPath: dirPath, isDirectory: true),
            fileExists: fileExists,
            isDirectory: isDirectory
        )
        for url in eligible {
            knownPaths.insert(url.path)
        }
        return eligible
    }
}
