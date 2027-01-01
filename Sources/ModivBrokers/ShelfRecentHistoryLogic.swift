import Foundation

/// Reason a shelf item group was captured into local recent history.
public enum ShelfRecentHistoryReason: String, Codable, Sendable, Equatable {
    case cleared
    case closed
}

/// Reference-only snapshot of a cleared or closed shelf bundle.
/// Never copies, moves, or deletes original files on disk.
public struct ShelfHistoryEntry: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let savedAt: Date
    public let reason: ShelfRecentHistoryReason
    public let items: [NotchShelfItem]
    public let shelfID: UUID?
    public let shelfName: String?
    public let shelfColor: ShelfColorTag?

    public var itemCount: Int { items.count }
    public var missingCount: Int { items.filter { $0.availability == .missing }.count }

    public init(
        id: UUID = UUID(),
        savedAt: Date = Date(),
        reason: ShelfRecentHistoryReason,
        items: [NotchShelfItem],
        shelfID: UUID? = nil,
        shelfName: String? = nil,
        shelfColor: ShelfColorTag? = nil
    ) {
        self.id = id
        self.savedAt = savedAt
        self.reason = reason
        self.items = items
        self.shelfID = shelfID
        self.shelfName = shelfName
        self.shelfColor = shelfColor
    }

    private enum CodingKeys: String, CodingKey {
        case id, savedAt, reason, items, shelfID, shelfName, shelfColor
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.savedAt = try c.decodeIfPresent(Date.self, forKey: .savedAt) ?? Date(timeIntervalSince1970: 0)
        self.reason = try c.decodeIfPresent(ShelfRecentHistoryReason.self, forKey: .reason) ?? .cleared
        self.items = try c.decode([NotchShelfItem].self, forKey: .items)
        self.shelfID = try c.decodeIfPresent(UUID.self, forKey: .shelfID)
        self.shelfName = try c.decodeIfPresent(String.self, forKey: .shelfName)
        self.shelfColor = try c.decodeIfPresent(ShelfColorTag.self, forKey: .shelfColor)
    }
}

/// Pure helper for capping, deduplicating, and resiliently decoding recent shelf bundles.
public enum ShelfRecentHistoryLogic {
    public static let maxEntries: Int = 10

    private struct ItemSignature: Equatable {
        let id: UUID
        let kind: ShelfItemKind
        let path: String?
        let urlString: String?
        let textContent: String?
    }

    private static func signatures(for items: [NotchShelfItem]) -> [ItemSignature] {
        items.map {
            ItemSignature(
                id: $0.id,
                kind: $0.kind,
                path: $0.path,
                urlString: $0.urlString,
                textContent: $0.textContent
            )
        }
    }

    /// Prepends a reference-only snapshot into `history`, capped at `maxEntries`.
    /// Skips recording when disabled, when `items` is empty, or when identical to the newest entry.
    public static func record(
        items: [NotchShelfItem],
        reason: ShelfRecentHistoryReason,
        into history: [ShelfHistoryEntry],
        enabled: Bool,
        now: Date = Date(),
        maxEntries: Int = maxEntries,
        id: UUID = UUID(),
        shelfID: UUID? = nil,
        shelfName: String? = nil,
        shelfColor: ShelfColorTag? = nil
    ) -> [ShelfHistoryEntry] {
        guard enabled, !items.isEmpty, maxEntries > 0 else { return history }
        if let latest = history.first,
           latest.shelfID == shelfID,
           signatures(for: latest.items) == signatures(for: items) {
            return history
        }
        let entry = ShelfHistoryEntry(
            id: id,
            savedAt: now,
            reason: reason,
            items: items,
            shelfID: shelfID,
            shelfName: shelfName,
            shelfColor: shelfColor
        )
        var next = history
        next.insert(entry, at: 0)
        if next.count > maxEntries {
            next = Array(next.prefix(maxEntries))
        }
        return next
    }

    /// Decodes recent shelf history using the shared r37 element-by-element decoder.
    public static func decodeResilient(_ json: String) -> ResilientListResult<ShelfHistoryEntry> {
        ResilientListDecoder.decodeList(
            ShelfHistoryEntry.self,
            from: json,
            isValid: { !$0.items.isEmpty }
        )
    }

    public static func encodeJSON(_ history: [ShelfHistoryEntry]) -> String? {
        guard let data = try? JSONEncoder().encode(history) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
