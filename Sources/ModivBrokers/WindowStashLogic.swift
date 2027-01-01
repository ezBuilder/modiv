import CoreGraphics
import Foundation

// MARK: - Stash Failure & Persistence Models (Pure Swift, No AppKit)

public enum StashFailureReason: String, Codable, Sendable, Equatable {
    case accessibilityRequired
    case windowUnavailable
    case windowClosed
    case moveRejected
}

public enum StashRestoreAttemptResult: Sendable, Equatable {
    case restored
    case windowClosed
    case rejected
    case unavailable
}

/// Minimal persisted stash record written to disk for crash/failed-restore recovery.
/// Intentionally omits window title and app name so no sensitive text is persisted.
public struct PersistedStashRecord: Identifiable, Codable, Sendable, Equatable {
    public var id: String { WindowStashLogic.makeStashKey(pid: pid, windowID: windowID) }
    public let windowID: Int
    public let pid: Int32
    public let edge: WindowStashEdge
    public let originalX: Double
    public let originalY: Double
    public let originalWidth: Double
    public let originalHeight: Double
    public let peekWidth: Double

    public var originalRect: CGRect {
        CGRect(x: originalX, y: originalY, width: originalWidth, height: originalHeight)
    }

    public init(
        windowID: Int,
        pid: Int32,
        edge: WindowStashEdge,
        originalRect: CGRect,
        peekWidth: Double = 28
    ) {
        self.windowID = windowID
        self.pid = pid
        self.edge = edge
        self.originalX = originalRect.origin.x
        self.originalY = originalRect.origin.y
        self.originalWidth = originalRect.size.width
        self.originalHeight = originalRect.size.height
        self.peekWidth = peekWidth
    }

    public init(from record: StashedWindowRecord) {
        self.init(
            windowID: record.windowID,
            pid: record.pid,
            edge: record.edge,
            originalRect: record.originalRect,
            peekWidth: record.peekWidth
        )
    }

    private enum CodingKeys: String, CodingKey {
        case windowID, pid, edge, originalX, originalY, originalWidth, originalHeight, peekWidth
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.windowID = try c.decode(Int.self, forKey: .windowID)
        self.pid = try c.decode(Int32.self, forKey: .pid)
        self.edge = try c.decode(WindowStashEdge.self, forKey: .edge)
        self.originalX = try c.decode(Double.self, forKey: .originalX)
        self.originalY = try c.decode(Double.self, forKey: .originalY)
        let w = try c.decode(Double.self, forKey: .originalWidth)
        let h = try c.decode(Double.self, forKey: .originalHeight)
        guard w.isFinite, h.isFinite, w > 0, h > 0,
              originalX.isFinite, originalY.isFinite else {
            throw DecodingError.dataCorruptedError(forKey: .originalWidth, in: c, debugDescription: "Invalid stashed rect")
        }
        self.originalWidth = w
        self.originalHeight = h
        self.peekWidth = (try c.decodeIfPresent(Double.self, forKey: .peekWidth)) ?? 28
    }
}

// MARK: - Workspace Restore Skip Details

public enum WorkspaceRestoreSkipReason: String, Codable, Sendable, Equatable {
    case appNotRunning
    case windowNotFound
    case moveRejected
    case noDisplay
}

public struct WorkspaceRestoreSkip: Sendable, Equatable {
    public let slotID: UUID
    public let appName: String
    public let bundleID: String
    public let reason: WorkspaceRestoreSkipReason

    public init(slotID: UUID, appName: String, bundleID: String, reason: WorkspaceRestoreSkipReason) {
        self.slotID = slotID
        self.appName = appName
        self.bundleID = bundleID
        self.reason = reason
    }
}

// MARK: - Resilient JSON Decode Outcome

public enum ResilientJSONDecodeOutcome<T: Sendable>: Sendable {
    case ok(items: [T], droppedCount: Int)
    case corrupt(raw: String)

    public var items: [T] {
        switch self {
        case .ok(let items, _): return items
        case .corrupt: return []
        }
    }

    public var isCorrupt: Bool {
        if case .corrupt = self { return true }
        return false
    }

    public var droppedCount: Int {
        switch self {
        case .ok(_, let dropped): return dropped
        case .corrupt: return 0
        }
    }
}

// MARK: - Pure Window Stash & Workspace Logic

public enum WindowStashLogic {
    public static func makeStashKey(pid: Int32, windowID: Int) -> String {
        "\(pid):\(windowID)"
    }

    /// Clamps an AX-coordinate rectangle into the best matching currently visible display rect.
    /// Guarantees windows remain reachable after monitor unplug or resolution shrinkage.
    public static func clampedRect(_ rect: CGRect, into visibleRects: [CGRect]) -> CGRect {
        guard !visibleRects.isEmpty else { return rect }

        let target: CGRect
        if visibleRects.count == 1 {
            target = visibleRects[0]
        } else {
            let center = CGPoint(x: rect.midX, y: rect.midY)
            var bestAreaRect: CGRect?
            var bestArea: CGFloat = 0
            var nearestRect = visibleRects[0]
            var nearestDistSq: CGFloat = .greatestFiniteMagnitude

            for candidate in visibleRects {
                let dx = center.x - candidate.midX
                let dy = center.y - candidate.midY
                let distSq = dx * dx + dy * dy
                if distSq < nearestDistSq {
                    nearestDistSq = distSq
                    nearestRect = candidate
                }
                let inter = candidate.intersection(rect)
                if !inter.isNull && !inter.isEmpty {
                    let area = inter.width * inter.height
                    if area > bestArea {
                        bestArea = area
                        bestAreaRect = candidate
                    }
                }
            }
            target = bestAreaRect ?? nearestRect
        }

        let safeW = max(1, target.width)
        let safeH = max(1, target.height)
        let w = max(min(80, safeW), min(rect.width, safeW)).rounded()
        let h = max(min(60, safeH), min(rect.height, safeH)).rounded()
        let maxX = max(target.minX, target.maxX - w)
        let maxY = max(target.minY, target.maxY - h)
        let x = min(maxX, max(target.minX, rect.origin.x)).rounded()
        let y = min(maxY, max(target.minY, rect.origin.y)).rounded()
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Resolves the target display index for workspace restore.
    /// Prefers a persistent display UUID match, falling back to `displayIndex` only when absent or missing.
    public static func targetDisplayIndex(
        preferredUUID: String?,
        fallbackIndex: Int,
        availableDisplayUUIDs: [String?],
        availableCount: Int
    ) -> Int? {
        guard availableCount > 0 else { return nil }
        if let uuid = preferredUUID?.trimmingCharacters(in: .whitespacesAndNewlines), !uuid.isEmpty {
            if let matched = availableDisplayUUIDs.firstIndex(where: { $0 == uuid }), matched < availableCount {
                return matched
            }
        }
        if fallbackIndex >= 0 && fallbackIndex < availableCount {
            return fallbackIndex
        }
        return 0
    }

    /// Picks an unused window index for a workspace slot so multiple slots for the same app
    /// do not overwrite the same single window.
    public static func chooseUnusedWindowIndex(
        descriptors: [AXWindowDescriptor],
        matchingTitle: String?,
        usedIndices: Set<Int>
    ) -> Int? {
        let unused = descriptors.filter { !usedIndices.contains($0.index) }
        guard !unused.isEmpty else { return nil }

        // Re-index to match `WindowAXMatcher`'s array-based lookup safely
        let remapped = unused.enumerated().map { offset, d in
            AXWindowDescriptor(index: offset, title: d.title, frame: d.frame)
        }
        let hasTitle = matchingTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        if hasTitle {
            switch WindowAXMatcher.selectWindow(in: remapped, matchingTitle: matchingTitle, targetFrame: nil) {
            case .unique(let pos):
                return unused[pos].index
            case .ambiguous(let positions):
                if let first = positions.first {
                    return unused[first].index
                }
            case .none:
                break
            }
        }
        return unused[0].index
    }

    // MARK: - Minimal Stash Persistence (No Window Titles)

    public static func encodePersistedStashesJSON(_ records: [StashedWindowRecord]) -> String {
        let minimal = records
            .sorted { $0.id < $1.id }
            .map { PersistedStashRecord(from: $0) }
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(minimal),
              let str = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return str
    }

    public static func decodePersistedStashesJSON(_ json: String) -> ResilientJSONDecodeOutcome<PersistedStashRecord> {
        decodeArrayResilient(json, dateStrategy: nil)
    }

    // MARK: - Resilient Workspaces & App Rules Decoding

    public static func decodeWorkspacesResilient(_ json: String) -> ResilientJSONDecodeOutcome<WorkspaceSnapshot> {
        decodeArrayResilient(json, dateStrategy: .iso8601)
    }

    public static func decodeAppRulesResilient(_ json: String) -> ResilientJSONDecodeOutcome<AppWindowRule> {
        decodeArrayResilient(json, dateStrategy: nil)
    }

    private static func decodeArrayResilient<T: Decodable & Sendable>(
        _ json: String,
        dateStrategy: JSONDecoder.DateDecodingStrategy?
    ) -> ResilientJSONDecodeOutcome<T> {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return .ok(items: [], droppedCount: 0)
        }
        guard let data = trimmed.data(using: .utf8),
              let rawArray = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return .corrupt(raw: json)
        }
        let decoder = JSONDecoder()
        if let dateStrategy {
            decoder.dateDecodingStrategy = dateStrategy
        }
        var items: [T] = []
        var dropped = 0
        for element in rawArray {
            guard JSONSerialization.isValidJSONObject(element) || element is String || element is NSNumber,
                  let elemData = try? JSONSerialization.data(withJSONObject: element, options: .fragmentsAllowed),
                  let decoded = try? decoder.decode(T.self, from: elemData) else {
                dropped += 1
                continue
            }
            items.append(decoded)
        }
        return .ok(items: items, droppedCount: dropped)
    }
}

// MARK: - Pure Per-Window Stash State Store

/// Pure, testable state store for edge-stashed windows.
/// - Keyed per window (`pid:windowID`) rather than only `pid`.
/// - Preserves the initial `originalRect` on re-stash.
/// - Removes records only after restore succeeds or the window is confirmed closed.
/// - Retains failed records with their failure reason for retry or manual dismissal.
public struct StashStateStore: Sendable {
    public private(set) var records: [String: StashedWindowRecord] = [:]

    public init() {}

    public var count: Int { records.count }

    public var sortedRecords: [StashedWindowRecord] {
        records.values.sorted {
            if $0.appName != $1.appName { return $0.appName < $1.appName }
            return $0.windowID < $1.windowID
        }
    }

    public func record(forKey key: String) -> StashedWindowRecord? {
        records[key]
    }

    public func keys(forPID pid: Int32) -> [String] {
        records.values.filter { $0.pid == pid }.map(\.id).sorted()
    }

    /// Saves or updates a stashed record, keeping the first recorded `originalRect` on re-stash.
    @discardableResult
    public mutating func recordStash(
        windowID: Int,
        pid: Int32,
        appName: String,
        title: String,
        edge: WindowStashEdge,
        currentRect: CGRect,
        peekWidth: Double = 28
    ) -> StashedWindowRecord {
        let key = WindowStashLogic.makeStashKey(pid: pid, windowID: windowID)
        let original = records[key]?.originalRect ?? currentRect
        let updated = StashedWindowRecord(
            windowID: windowID,
            pid: pid,
            appName: appName,
            title: title,
            edge: edge,
            originalRect: original,
            peekWidth: peekWidth,
            lastFailureReason: nil
        )
        records[key] = updated
        return updated
    }

    /// Returns the original rect to use when stashing a window (preserving initial frame if already stashed).
    public func effectiveOriginalRect(pid: Int32, windowID: Int, currentRect: CGRect) -> CGRect {
        let key = WindowStashLogic.makeStashKey(pid: pid, windowID: windowID)
        return records[key]?.originalRect ?? currentRect
    }

    /// Attempts to unstash a single record by key.
    /// Removes the record only when `apply` reports `.restored` or `.windowClosed`.
    /// Otherwise keeps the record with its `lastFailureReason`.
    @discardableResult
    public mutating func attemptUnstash(
        key: String,
        visibleRects: [CGRect],
        apply: (StashedWindowRecord, CGRect) -> StashRestoreAttemptResult
    ) -> Bool {
        guard let record = records[key] else { return false }
        let clamped = WindowStashLogic.clampedRect(record.originalRect, into: visibleRects)
        let outcome = apply(record, clamped)
        switch outcome {
        case .restored:
            records.removeValue(forKey: key)
            return true
        case .windowClosed:
            records.removeValue(forKey: key)
            return false
        case .rejected:
            records[key] = StashedWindowRecord(
                windowID: record.windowID,
                pid: record.pid,
                appName: record.appName,
                title: record.title,
                edge: record.edge,
                originalRect: record.originalRect,
                peekWidth: record.peekWidth,
                lastFailureReason: .moveRejected
            )
            return false
        case .unavailable:
            records[key] = StashedWindowRecord(
                windowID: record.windowID,
                pid: record.pid,
                appName: record.appName,
                title: record.title,
                edge: record.edge,
                originalRect: record.originalRect,
                peekWidth: record.peekWidth,
                lastFailureReason: .windowUnavailable
            )
            return false
        }
    }

    /// Marks an existing record with a specific failure reason without removing it.
    public mutating func markFailure(key: String, reason: StashFailureReason) {
        guard let record = records[key] else { return }
        records[key] = StashedWindowRecord(
            windowID: record.windowID,
            pid: record.pid,
            appName: record.appName,
            title: record.title,
            edge: record.edge,
            originalRect: record.originalRect,
            peekWidth: record.peekWidth,
            lastFailureReason: reason
        )
    }

    @discardableResult
    public mutating func remove(key: String) -> StashedWindowRecord? {
        records.removeValue(forKey: key)
    }

    @discardableResult
    public mutating func removeAll(forPID pid: Int32) -> Int {
        let toRemove = keys(forPID: pid)
        for key in toRemove {
            records.removeValue(forKey: key)
        }
        return toRemove.count
    }

    public mutating func removeAll() {
        records.removeAll()
    }

    /// Loads minimal persisted records (no titles) for recovery on next launch.
    public mutating func hydrate(from persisted: [PersistedStashRecord], appNameResolver: (Int32) -> String = { _ in "App" }) {
        for item in persisted {
            let key = item.id
            if records[key] != nil { continue }
            records[key] = StashedWindowRecord(
                windowID: item.windowID,
                pid: item.pid,
                appName: appNameResolver(item.pid),
                title: "",
                edge: item.edge,
                originalRect: item.originalRect,
                peekWidth: item.peekWidth,
                lastFailureReason: nil
            )
        }
    }

    public func persistedJSON() -> String {
        WindowStashLogic.encodePersistedStashesJSON(Array(records.values))
    }
}
