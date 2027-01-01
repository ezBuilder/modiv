import Foundation

/// Color tag options for named shelves (Dropover-inspired visual separation).
public enum ShelfColorTag: String, Codable, Sendable, CaseIterable, Equatable {
    case blue, indigo, teal, green, amber, rose, slate

    public var hexValue: UInt32 {
        switch self {
        case .blue: return 0x3B82F6
        case .indigo: return 0x6366F1
        case .teal: return 0x14B8A6
        case .green: return 0x22C55E
        case .amber: return 0xF59E0B
        case .rose: return 0xF43F5E
        case .slate: return 0x64748B
        }
    }

    public var localizationKey: String { "shelf.multi.color.\(rawValue)" }
}

/// A named, colored shelf containing an isolated list of reference-only items.
public struct ShelfGroup: Identifiable, Codable, Sendable, Equatable {
    public static let defaultID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    public static let defaultName = "Default"

    public let id: UUID
    public var name: String
    public var color: ShelfColorTag
    public let isDefault: Bool
    public var items: [NotchShelfItem]
    public let createdAt: Date

    public init(id: UUID = UUID(), name: String, color: ShelfColorTag = .blue, isDefault: Bool = false, items: [NotchShelfItem] = [], createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.color = color
        self.isDefault = isDefault
        self.items = items
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey { case id, name, color, isDefault, items, createdAt }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(UUID.self, forKey: .id)
        self.id = id
        self.name = ShelfCollectionsLogic.normalizeName(try c.decodeIfPresent(String.self, forKey: .name) ?? Self.defaultName)
        self.color = try c.decodeIfPresent(ShelfColorTag.self, forKey: .color) ?? .blue
        self.isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? (id == Self.defaultID)
        self.items = try c.decodeIfPresent([NotchShelfItem].self, forKey: .items) ?? []
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
    }
}

/// Persisted multi-shelf state with an active shelf pointer.
public struct ShelfCollectionState: Codable, Sendable, Equatable {
    public var shelves: [ShelfGroup]
    public var activeShelfID: UUID

    public init(shelves: [ShelfGroup], activeShelfID: UUID) {
        self.shelves = shelves
        self.activeShelfID = activeShelfID
    }

    public static func initialDefault(items: [NotchShelfItem] = [], now: Date = Date()) -> ShelfCollectionState {
        let def = ShelfGroup(id: ShelfGroup.defaultID, name: ShelfGroup.defaultName, color: .blue, isDefault: true, items: items, createdAt: now)
        return ShelfCollectionState(shelves: [def], activeShelfID: def.id)
    }
}

/// Result of decoding a multi-shelf JSON or migrating a legacy item array.
public struct ShelfCollectionDecodeResult: Sendable, Equatable {
    public let state: ShelfCollectionState
    public let isCorrupted: Bool
    public let droppedCount: Int
    public let migratedFromLegacy: Bool
    public var hasLoss: Bool { !isCorrupted && droppedCount > 0 }
}

/// Pure helpers for multi-shelf management, invariants, and lossless legacy migration.
public enum ShelfCollectionsLogic {
    public static let maxShelves = 20
    public static let maxNameLength = 40

    public static func normalizeName(_ raw: String, fallback: String = ShelfGroup.defaultName) -> String {
        let clean = raw.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return fallback }
        return clean.count > maxNameLength ? String(clean.prefix(maxNameLength)).trimmingCharacters(in: .whitespacesAndNewlines) : clean
    }

    public static func isValidItem(_ item: NotchShelfItem) -> Bool {
        switch item.kind {
        case .file, .image: return !(item.path?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        case .url: return !(item.urlString?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        case .text: return true
        }
    }

    public static func ensureInvariants(_ state: ShelfCollectionState) -> ShelfCollectionState {
        var shelves = state.shelves
        guard !shelves.isEmpty else { return .initialDefault() }
        var seenDefault = false
        for i in shelves.indices {
            let makeDefault = shelves[i].isDefault ? !seenDefault : false
            if makeDefault { seenDefault = true }
            if shelves[i].isDefault != makeDefault {
                let s = shelves[i]
                shelves[i] = ShelfGroup(id: s.id, name: s.name, color: s.color, isDefault: makeDefault, items: s.items, createdAt: s.createdAt)
            }
        }
        if !seenDefault {
            let s = shelves[0]
            shelves[0] = ShelfGroup(id: s.id, name: s.name, color: s.color, isDefault: true, items: s.items, createdAt: s.createdAt)
        }
        if shelves.count > maxShelves {
            let def = shelves.first(where: { $0.isDefault })
            shelves = (def.map { [$0] } ?? []) + shelves.filter { !$0.isDefault }.prefix(maxShelves - (def == nil ? 0 : 1))
        }
        let activeID = shelves.contains(where: { $0.id == state.activeShelfID }) ? state.activeShelfID : (shelves.first(where: { $0.isDefault })?.id ?? shelves[0].id)
        return ShelfCollectionState(shelves: shelves, activeShelfID: activeID)
    }

    public static func defaultShelfID(in state: ShelfCollectionState) -> UUID {
        state.shelves.first(where: { $0.isDefault })?.id ?? state.shelves.first?.id ?? ShelfGroup.defaultID
    }

    public static func canDeleteShelf(id: UUID, in state: ShelfCollectionState) -> Bool {
        guard state.shelves.count > 1, let target = state.shelves.first(where: { $0.id == id }) else { return false }
        return !target.isDefault
    }

    public static func decodeOrMigrate(from json: String) -> ShelfCollectionDecodeResult {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            return ShelfCollectionDecodeResult(state: .initialDefault(), isCorrupted: true, droppedCount: 0, migratedFromLegacy: false)
        }
        if trimmed.hasPrefix("{") {
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let rawShelves = obj["shelves"] as? [Any],
               let shelvesData = try? JSONSerialization.data(withJSONObject: rawShelves),
               let shelvesJSON = String(data: shelvesData, encoding: .utf8) {
                let list = ResilientListDecoder.decodeList(ShelfGroup.self, from: shelvesJSON, isValid: { _ in true })
                if !list.isCorrupted, !list.items.isEmpty {
                    var dropped = list.droppedCount
                    let sanitized = list.items.map { shelf -> ShelfGroup in
                        var copy = shelf
                        let valid = shelf.items.filter(isValidItem)
                        dropped += shelf.items.count - valid.count
                        copy.items = valid
                        return copy
                    }
                    let activeID = (obj["activeShelfID"] as? String).flatMap(UUID.init(uuidString:)) ?? ShelfGroup.defaultID
                    return ShelfCollectionDecodeResult(state: ensureInvariants(ShelfCollectionState(shelves: sanitized, activeShelfID: activeID)), isCorrupted: false, droppedCount: dropped, migratedFromLegacy: false)
                }
            }
            return ShelfCollectionDecodeResult(state: .initialDefault(), isCorrupted: true, droppedCount: 0, migratedFromLegacy: false)
        }
        if trimmed.hasPrefix("[") {
            let legacy = ResilientListDecoder.decodeList(NotchShelfItem.self, from: trimmed, isValid: isValidItem)
            if legacy.isCorrupted {
                return ShelfCollectionDecodeResult(state: .initialDefault(), isCorrupted: true, droppedCount: 0, migratedFromLegacy: false)
            }
            return ShelfCollectionDecodeResult(state: .initialDefault(items: legacy.items), isCorrupted: false, droppedCount: legacy.droppedCount, migratedFromLegacy: true)
        }
        return ShelfCollectionDecodeResult(state: .initialDefault(), isCorrupted: true, droppedCount: 0, migratedFromLegacy: false)
    }

    public static func encodeJSON(_ state: ShelfCollectionState) -> String? {
        guard let data = try? JSONEncoder().encode(state) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
