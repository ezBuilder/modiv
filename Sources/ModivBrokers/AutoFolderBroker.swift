import Foundation

// MARK: - AutoFolder & Batch Rename Models (Hazel + A Better Finder Rename Replacement)

public enum AutoFolderActionKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case moveToFolder
    case addTag
    case renamePattern
    case moveToTrash

    public var id: String { rawValue }

    public var titleKo: String {
        switch self {
        case .moveToFolder: return "폴더로 이동"
        case .addTag: return "Finder 태그 추가"
        case .renamePattern: return "이름 패턴 변경"
        case .moveToTrash: return "안전하게 휴지통 이동"
        }
    }

    public var titleEn: String {
        switch self {
        case .moveToFolder: return "Move to Folder"
        case .addTag: return "Add Finder Tag"
        case .renamePattern: return "Rename Pattern"
        case .moveToTrash: return "Move to Trash"
        }
    }
}

public struct AutoFolderRule: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    public var enabled: Bool
    public var watchPath: String
    public var matchExtensions: [String]
    public var nameRegex: String
    public var minSizeMB: Double
    public var olderThanDays: Int
    public var actionKind: AutoFolderActionKind
    public var destinationPath: String
    public var tagName: String
    public var renameTemplate: String
    /// Optional Hazel-style nested condition group (All / Any / None + 1-level subgroup).
    /// When `nil`, legacy flat fields (`matchExtensions`, `nameRegex`, `minSizeMB`, `olderThanDays`)
    /// are evaluated with identical `.all` semantics.
    public var conditionGroup: AutoFolderConditionGroup?
    /// Minimum seconds since last modification before acting on a file (0 disables time-based settling).
    public var settlingSeconds: TimeInterval

    public init(
        id: UUID = UUID(),
        name: String,
        enabled: Bool = true,
        watchPath: String,
        matchExtensions: [String] = [],
        nameRegex: String = "",
        minSizeMB: Double = 0,
        olderThanDays: Int = 0,
        actionKind: AutoFolderActionKind = .moveToFolder,
        destinationPath: String = "",
        tagName: String = "정리됨",
        renameTemplate: String = "{date}_{name}",
        conditionGroup: AutoFolderConditionGroup? = nil,
        settlingSeconds: TimeInterval = 0
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.watchPath = watchPath
        self.matchExtensions = matchExtensions
        self.nameRegex = nameRegex
        self.minSizeMB = minSizeMB
        self.olderThanDays = olderThanDays
        self.actionKind = actionKind
        self.destinationPath = destinationPath
        self.tagName = tagName
        self.renameTemplate = renameTemplate
        self.conditionGroup = conditionGroup
        self.settlingSeconds = settlingSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, enabled, watchPath
        case matchExtensions, nameRegex, minSizeMB, olderThanDays
        case actionKind, destinationPath, tagName, renameTemplate
        case conditionGroup, settlingSeconds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decode(String.self, forKey: .name)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.watchPath = try c.decode(String.self, forKey: .watchPath)
        self.matchExtensions = try c.decodeIfPresent([String].self, forKey: .matchExtensions) ?? []
        self.nameRegex = try c.decodeIfPresent(String.self, forKey: .nameRegex) ?? ""
        self.minSizeMB = try c.decodeIfPresent(Double.self, forKey: .minSizeMB) ?? 0
        self.olderThanDays = try c.decodeIfPresent(Int.self, forKey: .olderThanDays) ?? 0
        self.actionKind = try c.decodeIfPresent(AutoFolderActionKind.self, forKey: .actionKind) ?? .moveToFolder
        self.destinationPath = try c.decodeIfPresent(String.self, forKey: .destinationPath) ?? ""
        self.tagName = try c.decodeIfPresent(String.self, forKey: .tagName) ?? "정리됨"
        self.renameTemplate = try c.decodeIfPresent(String.self, forKey: .renameTemplate) ?? "{date}_{name}"
        self.conditionGroup = try c.decodeIfPresent(AutoFolderConditionGroup.self, forKey: .conditionGroup)
        self.settlingSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .settlingSeconds) ?? 0
    }

    /// Returns the active condition group, falling back to an equivalent `.all` group built from legacy fields.
    public var effectiveConditionGroup: AutoFolderConditionGroup {
        if let group = conditionGroup {
            return group.normalizedOneLevel()
        }
        return AutoFolderConditionEvaluator.legacyConditionGroup(
            matchExtensions: matchExtensions,
            nameRegex: nameRegex,
            minSizeMB: minSizeMB,
            olderThanDays: olderThanDays
        )
    }

    public static func builtInPresets(homePath: String = NSHomeDirectory()) -> [AutoFolderRule] {
        let downloads = (homePath as NSString).appendingPathComponent("Downloads")
        let desktop = (homePath as NSString).appendingPathComponent("Desktop")
        return [
            AutoFolderRule(
                name: "다운로드 이미지 자동 분류",
                watchPath: downloads,
                matchExtensions: ["png", "jpg", "jpeg", "webp", "heic"],
                actionKind: .moveToFolder,
                destinationPath: (downloads as NSString).appendingPathComponent("Images")
            ),
            AutoFolderRule(
                name: "바탕화면 스크린샷 정리",
                watchPath: desktop,
                matchExtensions: ["png"],
                nameRegex: "(?i)(screenshot|스크린샷)",
                actionKind: .moveToFolder,
                destinationPath: (desktop as NSString).appendingPathComponent("Screenshots")
            ),
            AutoFolderRule(
                name: "30일 지난 DMG/PKG 휴지통",
                watchPath: downloads,
                matchExtensions: ["dmg", "pkg"],
                olderThanDays: 30,
                actionKind: .moveToTrash
            ),
            AutoFolderRule(
                name: "100MB 이상 대용량 파일 태그",
                watchPath: downloads,
                minSizeMB: 100,
                actionKind: .addTag,
                tagName: "대용량"
            )
        ]
    }
}

public struct AutoFolderPreviewItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let sourcePath: String
    public let targetDescription: String
    public let byteSize: Int64
    public let actionKind: AutoFolderActionKind
    /// Exact destination path computed during planning (for move/rename), matching execution.
    public let resolvedDestinationPath: String?
    /// Human-readable condition descriptions explaining why this file matched.
    public let matchedReasons: [String]

    public init(
        id: UUID = UUID(),
        sourcePath: String,
        targetDescription: String,
        byteSize: Int64,
        actionKind: AutoFolderActionKind,
        resolvedDestinationPath: String? = nil,
        matchedReasons: [String] = []
    ) {
        self.id = id
        self.sourcePath = sourcePath
        self.targetDescription = targetDescription
        self.byteSize = byteSize
        self.actionKind = actionKind
        self.resolvedDestinationPath = resolvedDestinationPath
        self.matchedReasons = matchedReasons
    }
}

public struct AutoFolderUndoEntry: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let ruleName: String
    public let originalPath: String
    public let newPath: String
    public let actionKind: AutoFolderActionKind
    public var undoneAt: Date?
    public var undoneToPath: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        ruleName: String,
        originalPath: String,
        newPath: String,
        actionKind: AutoFolderActionKind,
        undoneAt: Date? = nil,
        undoneToPath: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.ruleName = ruleName
        self.originalPath = originalPath
        self.newPath = newPath
        self.actionKind = actionKind
        self.undoneAt = undoneAt
        self.undoneToPath = undoneToPath
    }

    private enum CodingKeys: String, CodingKey {
        case id, timestamp, ruleName, originalPath, newPath, actionKind, undoneAt, undoneToPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.timestamp = try c.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date()
        self.ruleName = try c.decode(String.self, forKey: .ruleName)
        self.originalPath = try c.decode(String.self, forKey: .originalPath)
        self.newPath = try c.decode(String.self, forKey: .newPath)
        self.actionKind = try c.decode(AutoFolderActionKind.self, forKey: .actionKind)
        self.undoneAt = try c.decodeIfPresent(Date.self, forKey: .undoneAt)
        self.undoneToPath = try c.decodeIfPresent(String.self, forKey: .undoneToPath)
    }

    public var isUndone: Bool { undoneAt != nil }
}

public enum BatchRenameCaseMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case keep
    case lowercase
    case uppercase
    case titleCase

    public var id: String { rawValue }

    public var titleKo: String {
        switch self {
        case .keep: return "유지"
        case .lowercase: return "소문자"
        case .uppercase: return "대문자"
        case .titleCase: return "첫 글자 대문자"
        }
    }
}

public struct BatchRenameSpec: Codable, Sendable, Equatable {
    public var findPattern: String
    public var replaceWith: String
    public var useRegex: Bool
    public var prefix: String
    public var suffix: String
    public var includeDatePrefix: Bool
    public var sequenceStart: Int?
    public var sequencePadding: Int
    public var caseMode: BatchRenameCaseMode

    public init(
        findPattern: String = "",
        replaceWith: String = "",
        useRegex: Bool = false,
        prefix: String = "",
        suffix: String = "",
        includeDatePrefix: Bool = false,
        sequenceStart: Int? = nil,
        sequencePadding: Int = 3,
        caseMode: BatchRenameCaseMode = .keep
    ) {
        self.findPattern = findPattern
        self.replaceWith = replaceWith
        self.useRegex = useRegex
        self.prefix = prefix
        self.suffix = suffix
        self.includeDatePrefix = includeDatePrefix
        self.sequenceStart = sequenceStart
        self.sequencePadding = sequencePadding
        self.caseMode = caseMode
    }
}

public struct BatchRenamePreview: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let sourceURL: URL
    public let originalName: String
    public let proposedName: String
    public let willChange: Bool

    public init(id: UUID = UUID(), sourceURL: URL, originalName: String, proposedName: String) {
        self.id = id
        self.sourceURL = sourceURL
        self.originalName = originalName
        self.proposedName = proposedName
        self.willChange = (originalName != proposedName)
    }
}

// MARK: - AutoFolderBroker

public final class AutoFolderBroker: @unchecked Sendable {
    public static let shared = AutoFolderBroker()

    private let lock = NSLock()
    private var rules: [AutoFolderRule] = AutoFolderRule.builtInPresets()
    private var undoLog: [AutoFolderUndoEntry] = []
    private var executionLog: [AutoFolderExecutionRecord] = []
    private let loopGuard = AutoFolderLoopGuard()
    private let contentReader: AutoFolderContentReader
    private var watcherSources: [String: (fd: Int32, source: DispatchSourceFileSystemObject)] = [:]
    private let watchQueue = DispatchQueue(label: "app.ezbuilder.modiv.autofolder.watch", qos: .utility)

    public var onPersistRules: (@Sendable (String) -> Void)?
    public var onBackupCorruptRules: (@Sendable (String) -> Bool)?
    private var rulesPersistenceGuard = ResilientPersistenceGuard()
    public var onFolderActivity: (@Sendable (String) -> Void)?

    public init(contentReader: AutoFolderContentReader = AutoFolderContentReader()) {
        self.contentReader = contentReader
    }

    public var contentCacheCount: Int {
        contentReader.cachedCount()
    }

    deinit {
        stopAllWatchers()
    }

    public static func isProtectedPath(_ path: String) -> Bool {
        AutoFolderPathGuard.isProtectedPath(path)
    }

    public func currentRules() -> [AutoFolderRule] {
        lock.lock()
        defer { lock.unlock() }
        return rules
    }

    public func setRules(_ newRules: [AutoFolderRule]) {
        lock.lock()
        rules = newRules
        let persist = onPersistRules
        let backup = onBackupCorruptRules
        let allowed = rulesPersistenceGuard.canProceedWithSave { raw in
            guard let backup else { return false }
            return backup(raw)
        }
        lock.unlock()
        guard allowed else { return }
        if let data = try? JSONEncoder().encode(newRules), let json = String(data: data, encoding: .utf8) {
            persist?(json)
        }
    }

    public func exportRulesJSON() -> String {
        let cur = currentRules()
        guard let data = try? JSONEncoder().encode(cur), let s = String(data: data, encoding: .utf8) else { return "[]" }
        return s
    }

    @discardableResult
    public func importRulesJSON(_ json: String) -> ResilientListResult<AutoFolderRule> {
        let result = ResilientListDecoder.decodeList(
            AutoFolderRule.self,
            from: json,
            isValid: {
                !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !$0.watchPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        )
        lock.lock()
        rulesPersistenceGuard.recordDecode(raw: json, isCorrupted: result.isCorrupted, droppedCount: result.droppedCount)
        if !result.isCorrupted {
            rules = result.items
        }
        if result.hasLoss, let backup = onBackupCorruptRules {
            _ = rulesPersistenceGuard.writePendingBackupIfNeeded(backup)
        }
        lock.unlock()
        return result
    }

    public func recentUndoLog(limit: Int = 40) -> [AutoFolderUndoEntry] {
        lock.lock()
        defer { lock.unlock() }
        return Array(undoLog.suffix(limit).reversed())
    }

    public func recentExecutionLog(limit: Int = 100) -> [AutoFolderExecutionRecord] {
        lock.lock()
        defer { lock.unlock() }
        return Array(executionLog.suffix(limit).reversed())
    }

    public func resetLoopGuard() {
        loopGuard.reset()
    }

    // MARK: - Unified Planning & Dry-Run (Guarantees Preview == Execution)

    public func plan(rule: AutoFolderRule, now: Date = Date()) -> AutoFolderPlan {
        let fm = FileManager.default
        let dirPath = (rule.watchPath as NSString).expandingTildeInPath
        guard !Self.isProtectedPath(dirPath) else {
            return AutoFolderPlan(
                ruleID: rule.id,
                ruleName: rule.name,
                matchedItems: [],
                skippedItems: [AutoFolderSkippedItem(sourcePath: dirPath, reason: .protectedPath)]
            )
        }

        let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
        guard let rawContents = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
                .contentModificationDateKey,
                .tagNamesKey
            ],
            options: [.skipsHiddenFiles]
        ) else {
            return AutoFolderPlan(ruleID: rule.id, ruleName: rule.name, matchedItems: [], skippedItems: [])
        }

        let sortedContents = rawContents.sorted { $0.path < $1.path }
        let conditionGroup = rule.effectiveConditionGroup
        let needsContent = conditionGroup.usesContentCondition
        let canonWatchDir = AutoFolderPathGuard.canonicalPath(dirPath)

        var matched: [AutoFolderPreviewItem] = []
        var skipped: [AutoFolderSkippedItem] = []
        var reservedLowerPaths: Set<String> = []

        for fileURL in sortedContents {
            guard let rv = try? fileURL.resourceValues(forKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
                .contentModificationDateKey,
                .tagNamesKey
            ]) else {
                continue
            }

            // Never follow or act on symlinks pointing to protected paths (or symlinks in general).
            if rv.isSymbolicLink == true {
                let reason: AutoFolderSkipReason = Self.isProtectedPath(fileURL.path) ? .protectedPath : .symlinkBlocked
                skipped.append(AutoFolderSkippedItem(sourcePath: fileURL.path, reason: reason))
                continue
            }

            guard rv.isRegularFile == true else { continue }

            if Self.isProtectedPath(fileURL.path) {
                skipped.append(AutoFolderSkippedItem(sourcePath: fileURL.path, reason: .protectedPath))
                continue
            }

            if AutoFolderInUseDetector.isFileInUse(url: fileURL, now: now, settlingSeconds: rule.settlingSeconds) {
                skipped.append(AutoFolderSkippedItem(sourcePath: fileURL.path, reason: .fileInUse))
                continue
            }

            let sizeBytes = Int64(rv.fileSize ?? 0)
            let modDate = rv.contentModificationDate
            let tags = rv.tagNames ?? []
            let contentResult: AutoFolderContentReadResult? = needsContent
                ? contentReader.readContent(at: fileURL, byteSize: sizeBytes, modificationDate: modDate)
                : nil
            let meta = AutoFolderFileMetadata(
                url: fileURL,
                byteSize: sizeBytes,
                modificationDate: modDate,
                tags: tags,
                contentResult: contentResult
            )

            let eval = AutoFolderConditionEvaluator.evaluate(group: conditionGroup, file: meta, now: now)
            guard eval.matched else {
                let skipReason: AutoFolderSkipReason = eval.isIndeterminate ? .contentUnreadable : .conditionNotMatched
                skipped.append(AutoFolderSkippedItem(sourcePath: fileURL.path, reason: skipReason))
                continue
            }

            let fileIdentity = AutoFolderFileIdentity.identify(url: fileURL)

            switch rule.actionKind {
            case .moveToFolder:
                let destDirPath = (rule.destinationPath as NSString).expandingTildeInPath
                guard !destDirPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    skipped.append(AutoFolderSkippedItem(sourcePath: fileURL.path, reason: .emptyDestination))
                    continue
                }
                guard !Self.isProtectedPath(destDirPath) else {
                    skipped.append(AutoFolderSkippedItem(sourcePath: fileURL.path, reason: .protectedPath))
                    continue
                }
                let canonDestDir = AutoFolderPathGuard.canonicalPath(destDirPath)
                if canonDestDir.lowercased() == canonWatchDir.lowercased() {
                    skipped.append(AutoFolderSkippedItem(sourcePath: fileURL.path, reason: .sameSourceAndDestination))
                    continue
                }
                if loopGuard.shouldBlock(
                    ruleID: rule.id,
                    fileIdentity: fileIdentity,
                    byteSize: sizeBytes,
                    modificationDate: modDate,
                    proposedDestinationDir: canonDestDir
                ) {
                    skipped.append(AutoFolderSkippedItem(sourcePath: fileURL.path, reason: .loopPrevented))
                    continue
                }

                let destDir = URL(fileURLWithPath: destDirPath, isDirectory: true)
                let resolved = AutoFolderPathGuard.uniqueDestinationURL(
                    in: destDir,
                    fileName: fileURL.lastPathComponent,
                    reserving: &reservedLowerPaths
                )
                matched.append(
                    AutoFolderPreviewItem(
                        sourcePath: fileURL.path,
                        targetDescription: resolved.path,
                        byteSize: sizeBytes,
                        actionKind: .moveToFolder,
                        resolvedDestinationPath: resolved.path,
                        matchedReasons: eval.matchedReasons
                    )
                )

            case .addTag:
                let cleanTag = rule.tagName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanTag.isEmpty else {
                    skipped.append(AutoFolderSkippedItem(sourcePath: fileURL.path, reason: .emptyDestination))
                    continue
                }
                if tags.contains(cleanTag) {
                    skipped.append(AutoFolderSkippedItem(sourcePath: fileURL.path, reason: .tagAlreadyPresent))
                    continue
                }
                if loopGuard.shouldBlock(
                    ruleID: rule.id,
                    fileIdentity: fileIdentity,
                    byteSize: sizeBytes,
                    modificationDate: modDate,
                    proposedDestinationDir: nil
                ) {
                    skipped.append(AutoFolderSkippedItem(sourcePath: fileURL.path, reason: .loopPrevented))
                    continue
                }
                matched.append(
                    AutoFolderPreviewItem(
                        sourcePath: fileURL.path,
                        targetDescription: cleanTag,
                        byteSize: sizeBytes,
                        actionKind: .addTag,
                        resolvedDestinationPath: cleanTag,
                        matchedReasons: eval.matchedReasons
                    )
                )

            case .renamePattern:
                let newName = Self.renderRenameTemplate(rule.renameTemplate, for: fileURL, now: now)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !newName.isEmpty, !newName.contains("/"), newName != fileURL.lastPathComponent else {
                    skipped.append(AutoFolderSkippedItem(sourcePath: fileURL.path, reason: .noOpSameName))
                    continue
                }
                if loopGuard.shouldBlock(
                    ruleID: rule.id,
                    fileIdentity: fileIdentity,
                    byteSize: sizeBytes,
                    modificationDate: modDate,
                    proposedDestinationDir: nil
                ) {
                    skipped.append(AutoFolderSkippedItem(sourcePath: fileURL.path, reason: .loopPrevented))
                    continue
                }
                let parent = fileURL.deletingLastPathComponent()
                let resolved: URL
                if newName.lowercased() == fileURL.lastPathComponent.lowercased() {
                    // Case-only rename in same directory: two-phase rename produces exact case without (2).
                    resolved = parent.appendingPathComponent(newName)
                    reservedLowerPaths.insert(AutoFolderPathGuard.canonicalPath(resolved.path).lowercased())
                } else {
                    resolved = AutoFolderPathGuard.uniqueDestinationURL(
                        in: parent,
                        fileName: newName,
                        reserving: &reservedLowerPaths,
                        excludingSourcePath: fileURL.path
                    )
                }
                matched.append(
                    AutoFolderPreviewItem(
                        sourcePath: fileURL.path,
                        targetDescription: resolved.lastPathComponent,
                        byteSize: sizeBytes,
                        actionKind: .renamePattern,
                        resolvedDestinationPath: resolved.path,
                        matchedReasons: eval.matchedReasons
                    )
                )

            case .moveToTrash:
                if loopGuard.shouldBlock(
                    ruleID: rule.id,
                    fileIdentity: fileIdentity,
                    byteSize: sizeBytes,
                    modificationDate: modDate,
                    proposedDestinationDir: nil
                ) {
                    skipped.append(AutoFolderSkippedItem(sourcePath: fileURL.path, reason: .loopPrevented))
                    continue
                }
                matched.append(
                    AutoFolderPreviewItem(
                        sourcePath: fileURL.path,
                        targetDescription: "Trash",
                        byteSize: sizeBytes,
                        actionKind: .moveToTrash,
                        resolvedDestinationPath: nil,
                        matchedReasons: eval.matchedReasons
                    )
                )
            }
        }

        return AutoFolderPlan(
            ruleID: rule.id,
            ruleName: rule.name,
            matchedItems: matched,
            skippedItems: skipped
        )
    }

    public func dryRun(rule: AutoFolderRule, now: Date = Date()) -> [AutoFolderPreviewItem] {
        plan(rule: rule, now: now).matchedItems
    }

    /// Runs rule planning off the main actor so PDF/OCR content reads never block the UI.
    public func planAsync(rule: AutoFolderRule, now: Date = Date()) async -> AutoFolderPlan {
        await Task.detached(priority: .utility) { [self] in
            self.plan(rule: rule, now: now)
        }.value
    }

    /// Executes a rule off the main actor so PDF/OCR content reads never block the UI.
    @discardableResult
    public func executeWithReportAsync(rule: AutoFolderRule, now: Date = Date()) async -> AutoFolderExecutionReport {
        await Task.detached(priority: .utility) { [self] in
            self.executeWithReport(rule: rule, now: now)
        }.value
    }

    @discardableResult
    public func executeWithReport(rule: AutoFolderRule, now: Date = Date()) -> AutoFolderExecutionReport {
        let currentPlan = plan(rule: rule, now: now)
        let fm = FileManager.default
        var executed: [AutoFolderUndoEntry] = []
        var records: [AutoFolderExecutionRecord] = []

        for skipped in currentPlan.skippedItems {
            records.append(
                AutoFolderExecutionRecord(
                    timestamp: now,
                    ruleID: rule.id,
                    ruleName: rule.name,
                    sourcePath: skipped.sourcePath,
                    destinationPath: nil,
                    actionKind: rule.actionKind,
                    outcome: .skipped(skipped.reason)
                )
            )
        }

        var runtimeReserved: Set<String> = []

        for item in currentPlan.matchedItems {
            let srcURL = URL(fileURLWithPath: item.sourcePath)
            guard fm.fileExists(atPath: srcURL.path) else {
                records.append(
                    AutoFolderExecutionRecord(
                        timestamp: now,
                        ruleID: rule.id,
                        ruleName: rule.name,
                        sourcePath: item.sourcePath,
                        destinationPath: item.resolvedDestinationPath,
                        actionKind: item.actionKind,
                        outcome: .skipped(.sourceMissing),
                        matchedReasons: item.matchedReasons
                    )
                )
                continue
            }

            // Re-check in-use right before mutating to defend against race conditions.
            if AutoFolderInUseDetector.isFileInUse(url: srcURL, now: now, settlingSeconds: rule.settlingSeconds) {
                records.append(
                    AutoFolderExecutionRecord(
                        timestamp: now,
                        ruleID: rule.id,
                        ruleName: rule.name,
                        sourcePath: item.sourcePath,
                        destinationPath: item.resolvedDestinationPath,
                        actionKind: item.actionKind,
                        outcome: .skipped(.fileInUse),
                        matchedReasons: item.matchedReasons
                    )
                )
                continue
            }

            let fileIdentity = AutoFolderFileIdentity.identify(url: srcURL)
            let rv = try? srcURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let byteSize = Int64(rv?.fileSize ?? Int(item.byteSize))
            let modDate = rv?.contentModificationDate
            let srcDir = srcURL.deletingLastPathComponent().path

            switch item.actionKind {
            case .moveToFolder:
                guard let plannedDest = item.resolvedDestinationPath else { continue }
                let destURLPlanned = URL(fileURLWithPath: plannedDest)
                let destDir = destURLPlanned.deletingLastPathComponent()
                guard !Self.isProtectedPath(destDir.path) else {
                    records.append(
                        AutoFolderExecutionRecord(
                            timestamp: now,
                            ruleID: rule.id,
                            ruleName: rule.name,
                            sourcePath: srcURL.path,
                            destinationPath: plannedDest,
                            actionKind: .moveToFolder,
                            outcome: .skipped(.protectedPath),
                            matchedReasons: item.matchedReasons
                        )
                    )
                    continue
                }
                do {
                    try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
                    // Use planned path if still free; never overwrite if an external file appeared concurrently.
                    let finalTarget: URL
                    if !fm.fileExists(atPath: destURLPlanned.path)
                        && !runtimeReserved.contains(AutoFolderPathGuard.canonicalPath(destURLPlanned.path).lowercased()) {
                        finalTarget = destURLPlanned
                        runtimeReserved.insert(AutoFolderPathGuard.canonicalPath(finalTarget.path).lowercased())
                    } else {
                        finalTarget = AutoFolderPathGuard.uniqueDestinationURL(
                            in: destDir,
                            fileName: srcURL.lastPathComponent,
                            reserving: &runtimeReserved
                        )
                    }
                    try fm.moveItem(at: srcURL, to: finalTarget)
                    let undo = AutoFolderUndoEntry(
                        timestamp: now,
                        ruleName: rule.name,
                        originalPath: srcURL.path,
                        newPath: finalTarget.path,
                        actionKind: .moveToFolder
                    )
                    executed.append(undo)
                    loopGuard.recordExecution(
                        ruleID: rule.id,
                        fileIdentity: fileIdentity,
                        byteSize: byteSize,
                        modificationDate: modDate,
                        sourceDir: srcDir,
                        destinationDir: destDir.path
                    )
                    records.append(
                        AutoFolderExecutionRecord(
                            timestamp: now,
                            ruleID: rule.id,
                            ruleName: rule.name,
                            sourcePath: srcURL.path,
                            destinationPath: finalTarget.path,
                            actionKind: .moveToFolder,
                            outcome: .executed,
                            matchedReasons: item.matchedReasons,
                            undoEntryID: undo.id
                        )
                    )
                } catch {
                    records.append(
                        AutoFolderExecutionRecord(
                            timestamp: now,
                            ruleID: rule.id,
                            ruleName: rule.name,
                            sourcePath: srcURL.path,
                            destinationPath: plannedDest,
                            actionKind: .moveToFolder,
                            outcome: .failed(error.localizedDescription),
                            matchedReasons: item.matchedReasons
                        )
                    )
                }

            case .addTag:
                let tagName = item.resolvedDestinationPath ?? rule.tagName
                let nsURL = srcURL as NSURL
                var tags = (try? srcURL.resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
                if tags.contains(tagName) {
                    records.append(
                        AutoFolderExecutionRecord(
                            timestamp: now,
                            ruleID: rule.id,
                            ruleName: rule.name,
                            sourcePath: srcURL.path,
                            destinationPath: tagName,
                            actionKind: .addTag,
                            outcome: .skipped(.tagAlreadyPresent),
                            matchedReasons: item.matchedReasons
                        )
                    )
                    continue
                }
                tags.append(tagName)
                do {
                    try nsURL.setResourceValue(tags, forKey: .tagNamesKey)
                    let undo = AutoFolderUndoEntry(
                        timestamp: now,
                        ruleName: rule.name,
                        originalPath: srcURL.path,
                        newPath: tagName,
                        actionKind: .addTag
                    )
                    executed.append(undo)
                    loopGuard.recordExecution(
                        ruleID: rule.id,
                        fileIdentity: fileIdentity,
                        byteSize: byteSize,
                        modificationDate: modDate,
                        sourceDir: srcDir,
                        destinationDir: nil
                    )
                    records.append(
                        AutoFolderExecutionRecord(
                            timestamp: now,
                            ruleID: rule.id,
                            ruleName: rule.name,
                            sourcePath: srcURL.path,
                            destinationPath: tagName,
                            actionKind: .addTag,
                            outcome: .executed,
                            matchedReasons: item.matchedReasons,
                            undoEntryID: undo.id
                        )
                    )
                } catch {
                    records.append(
                        AutoFolderExecutionRecord(
                            timestamp: now,
                            ruleID: rule.id,
                            ruleName: rule.name,
                            sourcePath: srcURL.path,
                            destinationPath: tagName,
                            actionKind: .addTag,
                            outcome: .failed(error.localizedDescription),
                            matchedReasons: item.matchedReasons
                        )
                    )
                }

            case .renamePattern:
                guard let plannedDest = item.resolvedDestinationPath else { continue }
                let desiredName = URL(fileURLWithPath: plannedDest).lastPathComponent
                let renamed = SafeBatchRenamer.apply(
                    items: [SafeBatchRenameItem(sourceURL: srcURL, proposedName: desiredName)],
                    ruleName: rule.name,
                    now: now,
                    settlingSeconds: rule.settlingSeconds
                )
                if let undo = renamed.first {
                    executed.append(undo)
                    loopGuard.recordExecution(
                        ruleID: rule.id,
                        fileIdentity: fileIdentity,
                        byteSize: byteSize,
                        modificationDate: modDate,
                        sourceDir: srcDir,
                        destinationDir: nil
                    )
                    records.append(
                        AutoFolderExecutionRecord(
                            timestamp: now,
                            ruleID: rule.id,
                            ruleName: rule.name,
                            sourcePath: srcURL.path,
                            destinationPath: undo.newPath,
                            actionKind: .renamePattern,
                            outcome: .executed,
                            matchedReasons: item.matchedReasons,
                            undoEntryID: undo.id
                        )
                    )
                } else {
                    records.append(
                        AutoFolderExecutionRecord(
                            timestamp: now,
                            ruleID: rule.id,
                            ruleName: rule.name,
                            sourcePath: srcURL.path,
                            destinationPath: plannedDest,
                            actionKind: .renamePattern,
                            outcome: .skipped(.executionFailed),
                            matchedReasons: item.matchedReasons
                        )
                    )
                }

            case .moveToTrash:
                var resulting: NSURL?
                do {
                    try fm.trashItem(at: srcURL, resultingItemURL: &resulting)
                    let trashedPath = resulting?.path ?? ""
                    let undo = AutoFolderUndoEntry(
                        timestamp: now,
                        ruleName: rule.name,
                        originalPath: srcURL.path,
                        newPath: trashedPath,
                        actionKind: .moveToTrash
                    )
                    executed.append(undo)
                    loopGuard.recordExecution(
                        ruleID: rule.id,
                        fileIdentity: fileIdentity,
                        byteSize: byteSize,
                        modificationDate: modDate,
                        sourceDir: srcDir,
                        destinationDir: nil
                    )
                    records.append(
                        AutoFolderExecutionRecord(
                            timestamp: now,
                            ruleID: rule.id,
                            ruleName: rule.name,
                            sourcePath: srcURL.path,
                            destinationPath: trashedPath,
                            actionKind: .moveToTrash,
                            outcome: .executed,
                            matchedReasons: item.matchedReasons,
                            undoEntryID: undo.id
                        )
                    )
                } catch {
                    records.append(
                        AutoFolderExecutionRecord(
                            timestamp: now,
                            ruleID: rule.id,
                            ruleName: rule.name,
                            sourcePath: srcURL.path,
                            destinationPath: nil,
                            actionKind: .moveToTrash,
                            outcome: .failed(error.localizedDescription),
                            matchedReasons: item.matchedReasons
                        )
                    )
                }
            }
        }

        appendLogs(undoEntries: executed, executionRecords: records)
        return AutoFolderExecutionReport(executedEntries: executed, records: records)
    }

    @discardableResult
    public func execute(rule: AutoFolderRule, now: Date = Date()) -> [AutoFolderUndoEntry] {
        executeWithReport(rule: rule, now: now).executedEntries
    }

    // MARK: - Per-Item & Batch Safe Undo (Never Overwrites Existing Files)

    @discardableResult
    public func undoEntry(
        id: UUID,
        conflictPolicy: AutoFolderUndoConflictPolicy = .keepBoth
    ) -> AutoFolderUndoResult {
        lock.lock()
        guard let idx = undoLog.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return .notFound
        }
        let entry = undoLog[idx]
        if entry.isUndone {
            lock.unlock()
            return .alreadyUndone
        }
        lock.unlock()

        let fm = FileManager.default

        switch entry.actionKind {
        case .moveToFolder, .renamePattern, .moveToTrash:
            let curURL = URL(fileURLWithPath: entry.newPath)
            let origURL = URL(fileURLWithPath: entry.originalPath)
            let origParent = origURL.deletingLastPathComponent()

            guard !Self.isProtectedPath(origParent.path),
                  !Self.isProtectedPath(origURL.path),
                  !Self.isProtectedPath(curURL.path) else {
                return .failedProtectedPath
            }
            guard !entry.newPath.isEmpty, fm.fileExists(atPath: curURL.path) else {
                return .failedMissingSource
            }

            let curIdent = AutoFolderFileIdentity.identify(url: curURL)
            let isCaseOnlySameFile = fm.fileExists(atPath: origURL.path)
                && AutoFolderFileIdentity.identify(url: origURL) == curIdent
                && curURL.path != origURL.path

            if isCaseOnlySameFile {
                // Safe two-phase case-only undo rename.
                let tempURL = origParent.appendingPathComponent(".modiv-undo-tmp-\(UUID().uuidString)-\(origURL.lastPathComponent)")
                do {
                    try fm.moveItem(at: curURL, to: tempURL)
                    try fm.moveItem(at: tempURL, to: origURL)
                    markEntryUndone(id: id, restoredTo: origURL.path)
                    loopGuard.clearRecord(for: curIdent)
                    return .restored(to: origURL.path)
                } catch {
                    try? fm.moveItem(at: tempURL, to: curURL)
                    return .failed(error.localizedDescription)
                }
            }

            let hasConflict = fm.fileExists(atPath: origURL.path)
            if hasConflict {
                switch conflictPolicy {
                case .skipOnConflict:
                    return .skippedConflict(existingPath: origURL.path)
                case .keepBoth:
                    var reserved: Set<String> = []
                    let safeTarget = AutoFolderPathGuard.uniqueDestinationURL(
                        in: origParent,
                        fileName: origURL.lastPathComponent,
                        reserving: &reserved,
                        suffixTag: "restored"
                    )
                    do {
                        try fm.createDirectory(at: origParent, withIntermediateDirectories: true)
                        try fm.moveItem(at: curURL, to: safeTarget)
                        markEntryUndone(id: id, restoredTo: safeTarget.path)
                        loopGuard.clearRecord(for: curIdent)
                        return .restoredWithNewName(to: safeTarget.path)
                    } catch {
                        return .failed(error.localizedDescription)
                    }
                }
            } else {
                do {
                    try fm.createDirectory(at: origParent, withIntermediateDirectories: true)
                    try fm.moveItem(at: curURL, to: origURL)
                    markEntryUndone(id: id, restoredTo: origURL.path)
                    loopGuard.clearRecord(for: curIdent)
                    return .restored(to: origURL.path)
                } catch {
                    return .failed(error.localizedDescription)
                }
            }

        case .addTag:
            let url = URL(fileURLWithPath: entry.originalPath)
            guard !Self.isProtectedPath(url.path) else { return .failedProtectedPath }
            guard fm.fileExists(atPath: url.path) else { return .failedMissingSource }
            let nsURL = url as NSURL
            do {
                var tags = (try? url.resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
                tags.removeAll { $0 == entry.newPath }
                try nsURL.setResourceValue(tags, forKey: .tagNamesKey)
                markEntryUndone(id: id, restoredTo: url.path)
                loopGuard.clearRecord(for: AutoFolderFileIdentity.identify(url: url))
                return .restored(to: url.path)
            } catch {
                return .failed(error.localizedDescription)
            }
        }
    }

    /// Restores up to `count` most recent non-undone entries safely without overwriting existing files.
    @discardableResult
    public func undoLast(
        count: Int = 10,
        conflictPolicy: AutoFolderUndoConflictPolicy = .keepBoth
    ) -> Int {
        lock.lock()
        let pendingIDs = undoLog.filter { !$0.isUndone }.suffix(count).reversed().map(\.id)
        lock.unlock()

        var restored = 0
        for id in pendingIDs {
            if undoEntry(id: id, conflictPolicy: conflictPolicy).didRestore {
                restored += 1
            }
        }
        return restored
    }

    // MARK: - Batch Rename Engine (Two-Phase Safe: Swaps, Cycles, Case-Only)

    public static func previewBatchRename(urls: [URL], spec: BatchRenameSpec, now: Date = Date()) -> [BatchRenamePreview] {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let dateStr = df.string(from: now)

        return urls.enumerated().map { idx, url in
            let ext = url.pathExtension
            var base = url.deletingPathExtension().lastPathComponent

            if !spec.findPattern.isEmpty {
                if spec.useRegex, let regex = try? NSRegularExpression(pattern: spec.findPattern) {
                    let range = NSRange(base.startIndex..., in: base)
                    base = regex.stringByReplacingMatches(in: base, range: range, withTemplate: spec.replaceWith)
                } else {
                    base = base.replacingOccurrences(of: spec.findPattern, with: spec.replaceWith)
                }
            }

            switch spec.caseMode {
            case .keep: break
            case .lowercase: base = base.lowercased()
            case .uppercase: base = base.uppercased()
            case .titleCase: base = base.capitalized
            }

            if spec.includeDatePrefix {
                base = "\(dateStr)_\(base)"
            }
            if !spec.prefix.isEmpty {
                base = spec.prefix + base
            }
            if !spec.suffix.isEmpty {
                base = base + spec.suffix
            }
            if let start = spec.sequenceStart {
                let seq = start + idx
                let fmt = "%0\(max(1, min(6, spec.sequencePadding)))d"
                base = "\(base)_\(String(format: fmt, seq))"
            }

            let proposed = ext.isEmpty ? base : "\(base).\(ext)"
            return BatchRenamePreview(sourceURL: url, originalName: url.lastPathComponent, proposedName: proposed)
        }
    }

    @discardableResult
    public func applyBatchRename(urls: [URL], spec: BatchRenameSpec, now: Date = Date()) -> [AutoFolderUndoEntry] {
        let previews = Self.previewBatchRename(urls: urls, spec: spec, now: now)
        let items = previews.filter(\.willChange).map {
            SafeBatchRenameItem(sourceURL: $0.sourceURL, proposedName: $0.proposedName)
        }
        return applyExplicitBatchRename(items: items, ruleName: "Batch Rename", now: now)
    }

    @discardableResult
    public func applyExplicitBatchRename(
        items: [SafeBatchRenameItem],
        ruleName: String = "Batch Rename",
        now: Date = Date()
    ) -> [AutoFolderUndoEntry] {
        let results = SafeBatchRenamer.apply(items: items, ruleName: ruleName, now: now)
        if !results.isEmpty {
            let records = results.map { entry in
                AutoFolderExecutionRecord(
                    timestamp: now,
                    ruleID: nil,
                    ruleName: entry.ruleName,
                    sourcePath: entry.originalPath,
                    destinationPath: entry.newPath,
                    actionKind: .renamePattern,
                    outcome: .executed,
                    undoEntryID: entry.id
                )
            }
            appendLogs(undoEntries: results, executionRecords: records)
        }
        return results
    }

    // MARK: - Live FSEvents / DispatchSource Directory Watcher

    public func startWatchingEnabledRules() {
        let activePaths = Set(currentRules().filter(\.enabled).map { ($0.watchPath as NSString).expandingTildeInPath })
        stopAllWatchers()
        for path in activePaths where !Self.isProtectedPath(path) && FileManager.default.fileExists(atPath: path) {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: watchQueue)
            src.setEventHandler { [weak self] in
                self?.onFolderActivity?(path)
            }
            src.setCancelHandler {
                close(fd)
            }
            lock.lock()
            watcherSources[path] = (fd, src)
            lock.unlock()
            src.resume()
        }
    }

    public func stopAllWatchers() {
        lock.lock()
        let copy = watcherSources
        watcherSources.removeAll()
        lock.unlock()
        for (_, pair) in copy {
            pair.source.cancel()
        }
    }

    public func teardown() {
        stopAllWatchers()
        lock.lock()
        undoLog.removeAll()
        executionLog.removeAll()
        lock.unlock()
        loopGuard.reset()
        contentReader.clearCache()
    }

    public func estimatedMemoryBytes() -> UInt64 {
        lock.lock()
        let count = rules.count + undoLog.count + executionLog.count + watcherSources.count
        lock.unlock()
        return UInt64(16 * 1024 + count * 256)
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "autofolder.status":
            let cur = currentRules()
            return [
                "ok": true,
                "rules_count": cur.count,
                "enabled_count": cur.filter(\.enabled).count,
                "undo_count": recentUndoLog().filter { !$0.isUndone }.count,
                "log_count": recentExecutionLog().count
            ]
        default:
            return ["ok": false, "error": "unknown_autofolder_command", "command": command]
        }
    }

    // MARK: - Private Helpers

    private func appendLogs(undoEntries: [AutoFolderUndoEntry], executionRecords: [AutoFolderExecutionRecord]) {
        guard !undoEntries.isEmpty || !executionRecords.isEmpty else { return }
        lock.lock()
        if !undoEntries.isEmpty {
            undoLog.append(contentsOf: undoEntries)
            if undoLog.count > 200 {
                undoLog.removeFirst(undoLog.count - 200)
            }
        }
        if !executionRecords.isEmpty {
            executionLog.append(contentsOf: executionRecords)
            if executionLog.count > 400 {
                executionLog.removeFirst(executionLog.count - 400)
            }
        }
        lock.unlock()
    }

    private func markEntryUndone(id: UUID, restoredTo: String) {
        let now = Date()
        lock.lock()
        if let idx = undoLog.firstIndex(where: { $0.id == id }) {
            undoLog[idx].undoneAt = now
            undoLog[idx].undoneToPath = restoredTo
        }
        for i in executionLog.indices where executionLog[i].undoEntryID == id {
            executionLog[i].undoneAt = now
            executionLog[i].undoneToPath = restoredTo
        }
        lock.unlock()
    }

    private static func renderRenameTemplate(_ template: String, for url: URL, now: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let rendered = template
            .replacingOccurrences(of: "{date}", with: df.string(from: now))
            .replacingOccurrences(of: "{name}", with: base)
        return ext.isEmpty ? rendered : "\(rendered).\(ext)"
    }
}
