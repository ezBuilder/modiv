import Foundation

// MARK: - Deletion Preview Models

public struct CleanerPreviewRequestItem: Sendable, Equatable, Hashable {
    public let path: String
    public let displayName: String
    public let category: String
    public let reason: String
    public let targetBundleID: String?
    public let duplicateGroupID: String?

    public init(
        path: String,
        displayName: String? = nil,
        category: String,
        reason: String,
        targetBundleID: String? = nil,
        duplicateGroupID: String? = nil
    ) {
        let stdPath = URL(fileURLWithPath: path).standardizedFileURL.path
        self.path = stdPath
        self.displayName = displayName ?? URL(fileURLWithPath: stdPath).lastPathComponent
        self.category = category
        self.reason = reason
        self.targetBundleID = targetBundleID
        self.duplicateGroupID = duplicateGroupID
    }
}

public struct CleanerPreviewItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let path: String
    public let displayName: String
    public let category: String
    public let reason: String
    public let diskBytes: UInt64
    public let fingerprint: CleanerFileFingerprint?
    public let skipReason: CleanerSkipReason?
    public let targetBundleID: String?
    public let duplicateGroupID: String?

    public var willTrash: Bool { skipReason == nil }

    public init(
        id: String = UUID().uuidString,
        path: String,
        displayName: String,
        category: String,
        reason: String,
        diskBytes: UInt64,
        fingerprint: CleanerFileFingerprint?,
        skipReason: CleanerSkipReason?,
        targetBundleID: String? = nil,
        duplicateGroupID: String? = nil
    ) {
        self.id = id
        self.path = path
        self.displayName = displayName
        self.category = category
        self.reason = reason
        self.diskBytes = diskBytes
        self.fingerprint = fingerprint
        self.skipReason = skipReason
        self.targetBundleID = targetBundleID
        self.duplicateGroupID = duplicateGroupID
    }
}

public struct CleanerDeletionPlan: Identifiable, Sendable, Equatable {
    public let id: String
    public let createdAt: Date
    public let items: [CleanerPreviewItem]
    public let plannedReclaimBytes: UInt64
    public let allowedRoots: [URL]?
    public let otherInstalledBundleIDs: Set<String>
    public let protectUserDocumentSubtrees: Bool
    public let duplicateGroupTotalCounts: [String: Int]

    public var willTrashItems: [CleanerPreviewItem] {
        items.filter(\.willTrash)
    }

    public var willSkipItems: [CleanerPreviewItem] {
        items.filter { !$0.willTrash }
    }

    public init(
        id: String = UUID().uuidString,
        createdAt: Date = Date(),
        items: [CleanerPreviewItem],
        plannedReclaimBytes: UInt64,
        allowedRoots: [URL]? = nil,
        otherInstalledBundleIDs: Set<String> = [],
        protectUserDocumentSubtrees: Bool = false,
        duplicateGroupTotalCounts: [String: Int] = [:]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.items = items
        self.plannedReclaimBytes = plannedReclaimBytes
        self.allowedRoots = allowedRoots
        self.otherInstalledBundleIDs = otherInstalledBundleIDs
        self.protectUserDocumentSubtrees = protectUserDocumentSubtrees
        self.duplicateGroupTotalCounts = duplicateGroupTotalCounts
    }
}

// MARK: - Trash Journal & Undo Models

public struct CleanerTrashRecord: Identifiable, Sendable, Codable, Equatable {
    public let id: String
    public let batchID: String
    public let originalPath: String
    public let trashedPath: String
    public let displayName: String
    public let category: String
    public let reason: String
    public let diskBytes: UInt64
    public let trashedAt: Date
    public var restoredAt: Date?
    public let isRestorable: Bool
    public let unrestorableReason: String?

    public var isRestored: Bool { restoredAt != nil }

    public init(
        id: String = UUID().uuidString,
        batchID: String,
        originalPath: String,
        trashedPath: String,
        displayName: String,
        category: String,
        reason: String,
        diskBytes: UInt64,
        trashedAt: Date = Date(),
        restoredAt: Date? = nil,
        isRestorable: Bool = true,
        unrestorableReason: String? = nil
    ) {
        self.id = id
        self.batchID = batchID
        self.originalPath = originalPath
        self.trashedPath = trashedPath
        self.displayName = displayName
        self.category = category
        self.reason = reason
        self.diskBytes = diskBytes
        self.trashedAt = trashedAt
        self.restoredAt = restoredAt
        self.isRestorable = isRestorable && !trashedPath.isEmpty
        self.unrestorableReason = unrestorableReason
    }

    private enum CodingKeys: String, CodingKey {
        case id, batchID, originalPath, trashedPath, displayName, category, reason, diskBytes, trashedAt, restoredAt
        case isRestorable, unrestorableReason
        // 구버전 호환 키
        case path, sizeBytes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        self.batchID = try c.decodeIfPresent(String.self, forKey: .batchID) ?? "legacy"
        let decodedOrig = try c.decodeIfPresent(String.self, forKey: .originalPath)
            ?? c.decodeIfPresent(String.self, forKey: .path)
            ?? ""
        self.originalPath = decodedOrig
        let decodedTrash = try c.decodeIfPresent(String.self, forKey: .trashedPath) ?? ""
        self.trashedPath = decodedTrash
        self.displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
            ?? URL(fileURLWithPath: decodedOrig).lastPathComponent
        self.category = try c.decodeIfPresent(String.self, forKey: .category) ?? "Cleaner"
        self.reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
        self.diskBytes = try c.decodeIfPresent(UInt64.self, forKey: .diskBytes)
            ?? c.decodeIfPresent(UInt64.self, forKey: .sizeBytes)
            ?? 0
        self.trashedAt = try c.decodeIfPresent(Date.self, forKey: .trashedAt) ?? Date(timeIntervalSince1970: 0)
        self.restoredAt = try c.decodeIfPresent(Date.self, forKey: .restoredAt)
        self.isRestorable = try c.decodeIfPresent(Bool.self, forKey: .isRestorable) ?? !decodedTrash.isEmpty
        self.unrestorableReason = try c.decodeIfPresent(String.self, forKey: .unrestorableReason)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(batchID, forKey: .batchID)
        try c.encode(originalPath, forKey: .originalPath)
        try c.encode(trashedPath, forKey: .trashedPath)
        try c.encode(displayName, forKey: .displayName)
        try c.encode(category, forKey: .category)
        try c.encode(reason, forKey: .reason)
        try c.encode(diskBytes, forKey: .diskBytes)
        try c.encode(trashedAt, forKey: .trashedAt)
        try c.encodeIfPresent(restoredAt, forKey: .restoredAt)
        try c.encode(isRestorable, forKey: .isRestorable)
        try c.encodeIfPresent(unrestorableReason, forKey: .unrestorableReason)
    }
}

public struct CleanerUndoHistoryPayload: Sendable, Codable, Equatable {
    public let schemaVersion: Int
    public let records: [CleanerTrashRecord]

    public init(schemaVersion: Int = 1, records: [CleanerTrashRecord]) {
        self.schemaVersion = schemaVersion
        self.records = records
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, records
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.records = try c.decodeIfPresent([CleanerTrashRecord].self, forKey: .records) ?? []
    }
}

public struct CleanerSkippedOutcome: Identifiable, Sendable, Equatable {
    public let id: String
    public let path: String
    public let displayName: String
    public let reason: CleanerSkipReason

    public init(id: String = UUID().uuidString, path: String, displayName: String, reason: CleanerSkipReason) {
        self.id = id
        self.path = path
        self.displayName = displayName
        self.reason = reason
    }
}

public struct CleanerFailedOutcome: Identifiable, Sendable, Equatable {
    public let id: String
    public let path: String
    public let displayName: String
    public let reason: CleanerFailureReason

    public init(id: String = UUID().uuidString, path: String, displayName: String, reason: CleanerFailureReason) {
        self.id = id
        self.path = path
        self.displayName = displayName
        self.reason = reason
    }
}

public struct CleanerExecutionReport: Sendable, Equatable {
    public let planID: String
    public let batchID: String
    public let executedAt: Date
    public let trashed: [CleanerTrashRecord]
    public let skipped: [CleanerSkippedOutcome]
    public let failed: [CleanerFailedOutcome]
    public let reclaimedBytes: UInt64
    public let plannedReclaimBytes: UInt64
    public let plannedTrashCount: Int

    /// 미리보기에서 삭제 예정이던 항목 수·용량과 실제 실행 결과가 일치하는지 여부.
    public var matchesPreview: Bool {
        trashed.count == plannedTrashCount
            && failed.isEmpty
            && reclaimedBytes == plannedReclaimBytes
    }

    public init(
        planID: String,
        batchID: String,
        executedAt: Date = Date(),
        trashed: [CleanerTrashRecord],
        skipped: [CleanerSkippedOutcome],
        failed: [CleanerFailedOutcome],
        reclaimedBytes: UInt64,
        plannedReclaimBytes: UInt64,
        plannedTrashCount: Int
    ) {
        self.planID = planID
        self.batchID = batchID
        self.executedAt = executedAt
        self.trashed = trashed
        self.skipped = skipped
        self.failed = failed
        self.reclaimedBytes = reclaimedBytes
        self.plannedReclaimBytes = plannedReclaimBytes
        self.plannedTrashCount = plannedTrashCount
    }
}

public enum CleanerRestoreOutcome: Sendable, Equatable {
    case restored(CleanerTrashRecord)
    case failed(recordID: String, originalPath: String, reason: CleanerFailureReason)
}

public struct CleanerRestoreReport: Sendable, Equatable {
    public let outcomes: [CleanerRestoreOutcome]

    public var restoredRecords: [CleanerTrashRecord] {
        outcomes.compactMap {
            if case .restored(let rec) = $0 { return rec }
            return nil
        }
    }

    public var failures: [(recordID: String, originalPath: String, reason: CleanerFailureReason)] {
        outcomes.compactMap {
            if case .failed(let rid, let path, let reason) = $0 { return (rid, path, reason) }
            return nil
        }
    }

    public init(outcomes: [CleanerRestoreOutcome]) {
        self.outcomes = outcomes
    }
}

// MARK: - Thread-Safe Undo Store

public final class CleanerUndoStore: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [CleanerTrashRecord] = []
    private let maxRecords: Int

    public init(maxRecords: Int = 200) {
        self.maxRecords = max(1, maxRecords)
    }

    public func allRecords() -> [CleanerTrashRecord] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    public func record(id: String) -> CleanerTrashRecord? {
        lock.lock()
        defer { lock.unlock() }
        return storage.first { $0.id == id }
    }

    public func append(_ newRecords: [CleanerTrashRecord]) {
        guard !newRecords.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        storage.insert(contentsOf: newRecords.reversed(), at: 0)
        if storage.count > maxRecords {
            storage = Array(storage.prefix(maxRecords))
        }
    }

    @discardableResult
    public func markRestored(id: String, at date: Date = Date()) -> CleanerTrashRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard let idx = storage.firstIndex(where: { $0.id == id }) else { return nil }
        storage[idx].restoredAt = date
        return storage[idx]
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        storage.removeAll()
    }

    public func exportJSONData() throws -> Data {
        let snapshot = allRecords()
        let payload = CleanerUndoHistoryPayload(schemaVersion: 1, records: snapshot)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(payload)
    }

    /// 버전 페이로드 및 구버전 배열 JSON을 모두 안전하게 복원한다.
    public func importJSONData(_ data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let loaded: [CleanerTrashRecord]
        if let payload = try? decoder.decode(CleanerUndoHistoryPayload.self, from: data) {
            loaded = payload.records
        } else if let legacyArray = try? decoder.decode([CleanerTrashRecord].self, from: data) {
            loaded = legacyArray
        } else {
            // 기본 Date 전략(타임스탬프 숫자) 구버전 폴백
            let fallbackDecoder = JSONDecoder()
            if let payload = try? fallbackDecoder.decode(CleanerUndoHistoryPayload.self, from: data) {
                loaded = payload.records
            } else {
                loaded = try fallbackDecoder.decode([CleanerTrashRecord].self, from: data)
            }
        }

        lock.lock()
        defer { lock.unlock() }
        storage = Array(loaded.prefix(maxRecords))
    }
}

// MARK: - Safe Trash Engine (Preview -> Parity Execute -> Restore)

public final class CleanerSafeTrashEngine: @unchecked Sendable {
    public let safetyGuard: CleanerSafetyGuard
    public let trashPerformer: CleanerTrashPerformer
    public let undoStore: CleanerUndoStore

    public init(
        safetyGuard: CleanerSafetyGuard = CleanerSafetyGuard(),
        trashPerformer: CleanerTrashPerformer = SystemTrashPerformer(),
        undoStore: CleanerUndoStore = CleanerUndoStore()
    ) {
        self.safetyGuard = safetyGuard
        self.trashPerformer = trashPerformer
        self.undoStore = undoStore
    }

    /// 삭제 전 미리보기 계획을 생성한다.
    /// - 각 항목의 안전성·존재 여부·지문(TOCTOU)을 검사한다.
    /// - 중복 파일 그룹의 경우 최소 1개 사본이 반드시 남도록 자동 보호한다.
    /// - 하드링크와 중첩 경로를 중복 계산하지 않은 실제 회수 예상 용량을 계산한다.
    public func buildPreview(
        requests: [CleanerPreviewRequestItem],
        allowedRoots: [URL]? = nil,
        otherInstalledBundleIDs: Set<String> = [],
        protectUserDocumentSubtrees: Bool = false,
        duplicateGroupTotalCounts: [String: Int] = [:],
        ignoredRunningBundleIDs: Set<String> = []
    ) -> CleanerDeletionPlan {
        var seenPaths = Set<String>()
        var uniqueRequests: [CleanerPreviewRequestItem] = []
        for req in requests {
            if seenPaths.insert(req.path).inserted {
                uniqueRequests.append(req)
            }
        }

        var groupPlannedTrashCount: [String: Int] = [:]
        var seenInodes = Set<CleanerInodeKey>()
        var plannedPaths: [String] = []
        var items: [CleanerPreviewItem] = []

        for req in uniqueRequests {
            // 1. 안전 가드 검사
            if let skip = safetyGuard.validateForTrash(
                rawPath: req.path,
                allowedRoots: allowedRoots,
                targetBundleID: req.targetBundleID,
                otherInstalledBundleIDs: otherInstalledBundleIDs,
                protectUserDocumentSubtrees: protectUserDocumentSubtrees,
                ignoredRunningBundleIDs: ignoredRunningBundleIDs
            ) {
                items.append(CleanerPreviewItem(
                    path: req.path,
                    displayName: req.displayName,
                    category: req.category,
                    reason: req.reason,
                    diskBytes: 0,
                    fingerprint: nil,
                    skipReason: skip,
                    targetBundleID: req.targetBundleID,
                    duplicateGroupID: req.duplicateGroupID
                ))
                continue
            }

            // 2. 파일 지문 캡처 (존재 여부 포함)
            guard let fp = CleanerFileFingerprint.capture(at: req.path) else {
                items.append(CleanerPreviewItem(
                    path: req.path,
                    displayName: req.displayName,
                    category: req.category,
                    reason: req.reason,
                    diskBytes: 0,
                    fingerprint: nil,
                    skipReason: .missingAtExecution,
                    targetBundleID: req.targetBundleID,
                    duplicateGroupID: req.duplicateGroupID
                ))
                continue
            }

            // 3. 중복 파일 그룹 최소 1개 보존 규칙
            if let gid = req.duplicateGroupID, let totalInGroup = duplicateGroupTotalCounts[gid] {
                let alreadySelected = groupPlannedTrashCount[gid, default: 0]
                if totalInGroup <= 1 || alreadySelected + 1 >= totalInGroup {
                    items.append(CleanerPreviewItem(
                        path: req.path,
                        displayName: req.displayName,
                        category: req.category,
                        reason: req.reason,
                        diskBytes: 0,
                        fingerprint: fp,
                        skipReason: .duplicateMustKeepOne(groupID: gid),
                        targetBundleID: req.targetBundleID,
                        duplicateGroupID: gid
                    ))
                    continue
                }
                groupPlannedTrashCount[gid] = alreadySelected + 1
            }

            // 4. 하드링크/중첩 경로를 중복 집계하지 않는 실제 디스크 용량 계산
            let alreadyCoveredByParent = plannedPaths.contains { parent in
                req.path == parent || req.path.hasPrefix(parent + "/")
            }
            let diskBytes: UInt64
            if alreadyCoveredByParent {
                diskBytes = 0
            } else {
                diskBytes = CleanerSizeCalculator.diskUsageBytes(
                    at: URL(fileURLWithPath: req.path),
                    seenInodes: &seenInodes
                )
                plannedPaths.append(req.path)
            }

            items.append(CleanerPreviewItem(
                path: req.path,
                displayName: req.displayName,
                category: req.category,
                reason: req.reason,
                diskBytes: diskBytes,
                fingerprint: fp,
                skipReason: nil,
                targetBundleID: req.targetBundleID,
                duplicateGroupID: req.duplicateGroupID
            ))
        }

        let plannedReclaim = items.filter(\.willTrash).reduce(UInt64(0)) { $0 &+ $1.diskBytes }
        return CleanerDeletionPlan(
            items: items,
            plannedReclaimBytes: plannedReclaim,
            allowedRoots: allowedRoots,
            otherInstalledBundleIDs: otherInstalledBundleIDs,
            protectUserDocumentSubtrees: protectUserDocumentSubtrees,
            duplicateGroupTotalCounts: duplicateGroupTotalCounts
        )
    }

    /// 미리보기 계획을 실제 휴지통으로 실행한다.
    /// - 실행 직전 안전성(실행 중 앱, 심볼릭 링크 등)과 TOCTOU(스캔 이후 파일 변경)를 다시 검증한다.
    /// - `trashPerformer.moveToTrash`만 호출하며 실패 시 영구 삭제(`removeItem`)로 절대 폴백하지 않는다.
    public func execute(plan: CleanerDeletionPlan) -> CleanerExecutionReport {
        let batchID = UUID().uuidString
        var trashed: [CleanerTrashRecord] = []
        var skipped: [CleanerSkippedOutcome] = []
        var failed: [CleanerFailedOutcome] = []
        var reclaimed: UInt64 = 0
        var groupTrashedCount: [String: Int] = [:]

        for item in plan.items {
            if let presetSkip = item.skipReason {
                skipped.append(CleanerSkippedOutcome(
                    path: item.path,
                    displayName: item.displayName,
                    reason: presetSkip
                ))
                continue
            }

            // 실행 직전 안전 가드 재검증 (스캔 이후 앱이 실행됐거나 링크가 바뀐 경우 차단)
            if let recheckSkip = safetyGuard.validateForTrash(
                rawPath: item.path,
                allowedRoots: plan.allowedRoots,
                targetBundleID: item.targetBundleID,
                otherInstalledBundleIDs: plan.otherInstalledBundleIDs,
                protectUserDocumentSubtrees: plan.protectUserDocumentSubtrees
            ) {
                skipped.append(CleanerSkippedOutcome(
                    path: item.path,
                    displayName: item.displayName,
                    reason: recheckSkip
                ))
                continue
            }

            // TOCTOU 검증: 미리보기 시점과 현재 디스크의 inode/크기/수정시각 일치 확인
            guard let expectedFP = item.fingerprint else {
                skipped.append(CleanerSkippedOutcome(
                    path: item.path,
                    displayName: item.displayName,
                    reason: .changedSinceScan
                ))
                continue
            }
            guard let currentFP = CleanerFileFingerprint.capture(at: item.path) else {
                skipped.append(CleanerSkippedOutcome(
                    path: item.path,
                    displayName: item.displayName,
                    reason: .missingAtExecution
                ))
                continue
            }
            if expectedFP != currentFP {
                skipped.append(CleanerSkippedOutcome(
                    path: item.path,
                    displayName: item.displayName,
                    reason: .changedSinceScan
                ))
                continue
            }

            // 중복 파일 최소 1개 보존 재검증
            if let gid = item.duplicateGroupID, let totalInGroup = plan.duplicateGroupTotalCounts[gid] {
                let done = groupTrashedCount[gid, default: 0]
                if totalInGroup <= 1 || done + 1 >= totalInGroup {
                    skipped.append(CleanerSkippedOutcome(
                        path: item.path,
                        displayName: item.displayName,
                        reason: .duplicateMustKeepOne(groupID: gid)
                    ))
                    continue
                }
            }

            // 휴지통 이동만 수행 (실패 시 영구 삭제 폴백 절대 금지)
            do {
                let resultingURL = try trashPerformer.moveToTrash(itemURL: URL(fileURLWithPath: item.path))
                if let gid = item.duplicateGroupID {
                    groupTrashedCount[gid, default: 0] += 1
                }
                let record = CleanerTrashRecord(
                    batchID: batchID,
                    originalPath: item.path,
                    trashedPath: resultingURL.standardizedFileURL.path,
                    displayName: item.displayName,
                    category: item.category,
                    reason: item.reason,
                    diskBytes: item.diskBytes,
                    trashedAt: Date()
                )
                trashed.append(record)
                reclaimed &+= item.diskBytes
            } catch {
                failed.append(CleanerFailedOutcome(
                    path: item.path,
                    displayName: item.displayName,
                    reason: .trashFailed(error.localizedDescription)
                ))
            }
        }

        if !trashed.isEmpty {
            undoStore.append(trashed)
        }

        return CleanerExecutionReport(
            planID: plan.id,
            batchID: batchID,
            executedAt: Date(),
            trashed: trashed,
            skipped: skipped,
            failed: failed,
            reclaimedBytes: reclaimed,
            plannedReclaimBytes: plan.plannedReclaimBytes,
            plannedTrashCount: plan.willTrashItems.count
        )
    }

    /// 휴지통으로 보낸 단일 항목을 원래 경로로 안전하게 복원한다.
    /// - 원래 경로에 이미 다른 파일이 있으면 절대 덮어쓰지 않고 `.destinationOccupied`를 반환한다.
    public func restore(recordID: String) -> CleanerRestoreOutcome {
        guard let record = undoStore.record(id: recordID) else {
            return .failed(recordID: recordID, originalPath: "", reason: .recordNotFound)
        }
        guard record.isRestorable else {
            return .failed(
                recordID: record.id,
                originalPath: record.originalPath,
                reason: .notRestorable(record.unrestorableReason ?? "")
            )
        }
        guard !record.trashedPath.isEmpty, trashPerformer.fileExists(atPath: record.trashedPath) else {
            return .failed(recordID: record.id, originalPath: record.originalPath, reason: .trashedItemMissing)
        }
        if trashPerformer.fileExists(atPath: record.originalPath) {
            return .failed(
                recordID: record.id,
                originalPath: record.originalPath,
                reason: .destinationOccupied(record.originalPath)
            )
        }
        if let unsafe = safetyGuard.isProtectedOrSymlinkEscape(record.originalPath, protectUserDocumentSubtrees: false) {
            return .failed(
                recordID: record.id,
                originalPath: record.originalPath,
                reason: .destinationUnsafe(unsafe.localizationKey)
            )
        }

        do {
            try trashPerformer.restoreFromTrash(
                trashedURL: URL(fileURLWithPath: record.trashedPath),
                to: URL(fileURLWithPath: record.originalPath)
            )
            let updated = undoStore.markRestored(id: record.id) ?? record
            return .restored(updated)
        } catch {
            return .failed(
                recordID: record.id,
                originalPath: record.originalPath,
                reason: .restoreFailed(error.localizedDescription)
            )
        }
    }

    /// 특정 실행 배치에 속한 미복원 항목을 일괄 복원한다.
    public func restoreBatch(batchID: String) -> CleanerRestoreReport {
        let targets = undoStore.allRecords().filter { $0.batchID == batchID && !$0.isRestored }
        let outcomes = targets.map { restore(recordID: $0.id) }
        return CleanerRestoreReport(outcomes: outcomes)
    }
}
