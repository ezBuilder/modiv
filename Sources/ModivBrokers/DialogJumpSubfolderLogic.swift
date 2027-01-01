import Foundation

// MARK: - DialogJump Hierarchical Subfolder Menu Models & Pure Logic

public enum DialogSubfolderStatus: String, Sendable, Equatable, Codable {
    case loaded
    case permissionDenied
    case symlinkCycle
    case missing
    case depthLimitReached
}

public struct DialogSubfolderNode: Identifiable, Sendable, Equatable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let isSymlink: Bool
    public let status: DialogSubfolderStatus
    public let children: [DialogSubfolderNode]
    public let truncatedCount: Int

    public init(
        name: String,
        path: String,
        isSymlink: Bool = false,
        status: DialogSubfolderStatus = .loaded,
        children: [DialogSubfolderNode] = [],
        truncatedCount: Int = 0
    ) {
        self.name = name
        self.path = path
        self.isSymlink = isSymlink
        self.status = status
        self.children = children
        self.truncatedCount = truncatedCount
    }
}

public struct DialogSubfolderLimits: Sendable, Equatable, Codable {
    public static let defaultMaxDepth = 3
    public static let defaultMaxItemsPerFolder = 30
    public static let defaultMaxTotalNodes = 150

    public static let maxDepthRange = 1...5
    public static let maxItemsRange = 5...60
    public static let maxTotalNodesRange = 20...400

    public let maxDepth: Int
    public let maxItemsPerFolder: Int
    public let maxTotalNodes: Int

    public init(
        maxDepth: Int = defaultMaxDepth,
        maxItemsPerFolder: Int = defaultMaxItemsPerFolder,
        maxTotalNodes: Int = defaultMaxTotalNodes
    ) {
        self.maxDepth = min(max(maxDepth, Self.maxDepthRange.lowerBound), Self.maxDepthRange.upperBound)
        self.maxItemsPerFolder = min(max(maxItemsPerFolder, Self.maxItemsRange.lowerBound), Self.maxItemsRange.upperBound)
        self.maxTotalNodes = min(max(maxTotalNodes, Self.maxTotalNodesRange.lowerBound), Self.maxTotalNodesRange.upperBound)
    }

    public static let standard = DialogSubfolderLimits()
}

public struct DialogSubfolderDirectoryEntry: Sendable, Equatable {
    public let name: String
    public let path: String
    public let isSymlink: Bool
    public let canonicalPath: String

    public init(name: String, path: String, isSymlink: Bool = false, canonicalPath: String? = nil) {
        self.name = name
        self.path = path
        self.isSymlink = isSymlink
        self.canonicalPath = canonicalPath ?? path
    }
}

public enum DialogSubfolderReadOutcome: Sendable, Equatable {
    case entries([DialogSubfolderDirectoryEntry])
    case permissionDenied
    case missing
}

public enum DialogSubfolderTreeBuilder {
    public typealias DirectoryReader = @Sendable (String) -> DialogSubfolderReadOutcome
    public typealias CanonicalPathResolver = @Sendable (String) -> String

    /// Builds a bounded hierarchical subfolder tree rooted at `rootPath`.
    /// Pure and deterministic when supplied with injectable `reader` and `canonicalResolver`.
    public static func buildTree(
        rootPath: String,
        rootName: String? = nil,
        homePath: String = NSHomeDirectory(),
        limits: DialogSubfolderLimits = .standard,
        canonicalResolver: CanonicalPathResolver = defaultCanonicalPathResolver,
        reader: DirectoryReader = systemDirectoryReader
    ) -> DialogSubfolderNode {
        let normalizedRoot = DialogJumpMatcher.normalizePath(rootPath, homePath: homePath)
        let displayRoot = rootName.flatMap { $0.isEmpty ? nil : $0 }
            ?? {
                let last = URL(fileURLWithPath: normalizedRoot).lastPathComponent
                return last.isEmpty ? normalizedRoot : last
            }()

        guard !normalizedRoot.isEmpty else {
            return DialogSubfolderNode(name: displayRoot, path: normalizedRoot, status: .missing)
        }

        let canonicalRoot = normalizeCanonical(canonicalResolver(normalizedRoot))
        var remainingBudget = max(0, limits.maxTotalNodes)
        var ancestors: Set<String> = [canonicalRoot]

        return buildNode(
            name: displayRoot,
            path: normalizedRoot,
            isSymlink: false,
            depth: 0,
            limits: limits,
            ancestors: &ancestors,
            remainingBudget: &remainingBudget,
            canonicalResolver: canonicalResolver,
            reader: reader
        )
    }

    private static func buildNode(
        name: String,
        path: String,
        isSymlink: Bool,
        depth: Int,
        limits: DialogSubfolderLimits,
        ancestors: inout Set<String>,
        remainingBudget: inout Int,
        canonicalResolver: CanonicalPathResolver,
        reader: DirectoryReader
    ) -> DialogSubfolderNode {
        guard depth < limits.maxDepth else {
            return DialogSubfolderNode(
                name: name,
                path: path,
                isSymlink: isSymlink,
                status: .depthLimitReached
            )
        }

        guard remainingBudget > 0 else {
            return DialogSubfolderNode(
                name: name,
                path: path,
                isSymlink: isSymlink,
                status: .loaded,
                children: [],
                truncatedCount: 0
            )
        }

        switch reader(path) {
        case .permissionDenied:
            return DialogSubfolderNode(
                name: name,
                path: path,
                isSymlink: isSymlink,
                status: .permissionDenied
            )
        case .missing:
            return DialogSubfolderNode(
                name: name,
                path: path,
                isSymlink: isSymlink,
                status: .missing
            )
        case .entries(let rawEntries):
            let filtered = rawEntries
                .filter { !$0.name.isEmpty && !$0.name.hasPrefix(".") }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

            let availableForFolder = min(limits.maxItemsPerFolder, remainingBudget)
            let visible = filtered.prefix(availableForFolder)
            let truncated = max(0, filtered.count - visible.count)

            var children: [DialogSubfolderNode] = []
            children.reserveCapacity(visible.count)

            for entry in visible {
                guard remainingBudget > 0 else { break }
                remainingBudget -= 1

                let canonicalCandidate = normalizeCanonical(
                    entry.canonicalPath.isEmpty ? canonicalResolver(entry.path) : entry.canonicalPath
                )

                if ancestors.contains(canonicalCandidate) {
                    children.append(
                        DialogSubfolderNode(
                            name: entry.name,
                            path: entry.path,
                            isSymlink: entry.isSymlink,
                            status: .symlinkCycle
                        )
                    )
                    continue
                }

                if depth + 1 >= limits.maxDepth {
                    children.append(
                        DialogSubfolderNode(
                            name: entry.name,
                            path: entry.path,
                            isSymlink: entry.isSymlink,
                            status: .depthLimitReached
                        )
                    )
                    continue
                }

                ancestors.insert(canonicalCandidate)
                let childNode = buildNode(
                    name: entry.name,
                    path: entry.path,
                    isSymlink: entry.isSymlink,
                    depth: depth + 1,
                    limits: limits,
                    ancestors: &ancestors,
                    remainingBudget: &remainingBudget,
                    canonicalResolver: canonicalResolver,
                    reader: reader
                )
                ancestors.remove(canonicalCandidate)
                children.append(childNode)
            }

            return DialogSubfolderNode(
                name: name,
                path: path,
                isSymlink: isSymlink,
                status: .loaded,
                children: children,
                truncatedCount: truncated
            )
        }
    }

    private static func normalizeCanonical(_ path: String) -> String {
        let std = (path as NSString).standardizingPath
        return std.isEmpty ? path : std
    }

    public static func defaultCanonicalPathResolver(_ path: String) -> String {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return (resolved as NSString).standardizingPath
    }

    /// Reads direct, non-hidden child directories for `path` using `FileManager`.
    /// Intended to be invoked off the main thread.
    public static func systemDirectoryReader(at path: String) -> DialogSubfolderReadOutcome {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: path, isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            return .missing
        }

        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isHiddenKey, .nameKey]
        let contents: [URL]
        do {
            contents = try fm.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles]
            )
        } catch let error as NSError {
            if isPermissionError(error) {
                return .permissionDenied
            }
            if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
                return .missing
            }
            return .permissionDenied
        }

        var entries: [DialogSubfolderDirectoryEntry] = []
        entries.reserveCapacity(contents.count)

        for itemURL in contents {
            let values = try? itemURL.resourceValues(forKeys: Set(keys))
            if values?.isHidden == true { continue }

            let isSymlink = values?.isSymbolicLink == true
            let itemPath = itemURL.path
            let isDirectory: Bool
            if values?.isDirectory == true {
                isDirectory = true
            } else if isSymlink {
                var targetIsDir: ObjCBool = false
                isDirectory = fm.fileExists(atPath: itemPath, isDirectory: &targetIsDir) && targetIsDir.boolValue
            } else {
                isDirectory = false
            }
            guard isDirectory else { continue }

            let name = values?.name ?? itemURL.lastPathComponent
            guard !name.isEmpty, !name.hasPrefix(".") else { continue }

            let canonical = defaultCanonicalPathResolver(itemPath)
            entries.append(
                DialogSubfolderDirectoryEntry(
                    name: name,
                    path: itemPath,
                    isSymlink: isSymlink,
                    canonicalPath: canonical
                )
            )
        }

        return .entries(entries)
    }

    private static func isPermissionError(_ error: NSError) -> Bool {
        if error.domain == NSCocoaErrorDomain {
            return error.code == NSFileReadNoPermissionError || error.code == NSFileWriteNoPermissionError
        }
        if error.domain == NSPOSIXErrorDomain {
            return error.code == Int(EACCES) || error.code == Int(EPERM)
        }
        return false
    }
}
