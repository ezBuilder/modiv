import Foundation

/// Outcome of decoding a persisted JSON array one element at a time.
public struct ResilientListResult<Element: Sendable>: Sendable {
    public let items: [Element]
    public let droppedCount: Int
    public let isCorrupted: Bool

    public var hasLoss: Bool {
        isCorrupted || droppedCount > 0
    }

    public init(items: [Element], droppedCount: Int, isCorrupted: Bool) {
        self.items = items
        self.droppedCount = max(0, droppedCount)
        self.isCorrupted = isCorrupted
    }
}

/// Outcome of decoding a persisted JSON object.
public struct ResilientObjectResult<Value: Sendable>: Sendable {
    public let value: Value?
    public let isCorrupted: Bool

    public init(value: Value?, isCorrupted: Bool) {
        self.value = value
        self.isCorrupted = isCorrupted
    }
}

/// Tracks whether a persisted store saw corruption or dropped entries and ensures
/// a single backup copy of the original raw JSON is preserved before overwriting.
/// Mirrors `TimeTrackerBroker.persistenceBlockedDueToCorruption` semantics.
/// Never logs raw JSON or personal contents.
public struct ResilientPersistenceGuard: Sendable, Equatable {
    public private(set) var persistenceBlockedDueToCorruption: Bool = false
    public private(set) var pendingBackupPayload: String? = nil
    public private(set) var backupWritten: Bool = false
    public private(set) var lastDroppedCount: Int = 0
    public private(set) var lastWasCorrupted: Bool = false

    public init() {}

    /// Records the outcome of a load/decode pass.
    /// - When `isCorrupted` is `true`, persistence is blocked until the original raw JSON
    ///   is preserved (or explicitly acknowledged and backed up).
    /// - When `droppedCount > 0`, valid items remain usable, and the original raw JSON is
    ///   staged to be written once to a single backup slot before any new save overwrites it.
    /// - When decoding succeeded cleanly, the guard resets to unblocked.
    public mutating func recordDecode(raw: String, isCorrupted: Bool, droppedCount: Int) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasContent = !trimmed.isEmpty
        if isCorrupted && hasContent {
            persistenceBlockedDueToCorruption = true
            pendingBackupPayload = raw
            backupWritten = false
            lastDroppedCount = max(0, droppedCount)
            lastWasCorrupted = true
        } else if droppedCount > 0 && hasContent {
            persistenceBlockedDueToCorruption = true
            pendingBackupPayload = raw
            backupWritten = false
            lastDroppedCount = droppedCount
            lastWasCorrupted = false
        } else {
            persistenceBlockedDueToCorruption = false
            pendingBackupPayload = nil
            backupWritten = false
            lastDroppedCount = 0
            lastWasCorrupted = false
        }
    }

    /// Immediately attempts to write the single backup slot if one is pending.
    /// Returns `true` if a backup was written.
    /// Once the original is preserved, later saves are allowed again; otherwise every edit
    /// made after a damaged load would be lost silently on the next launch.
    @discardableResult
    public mutating func writePendingBackupIfNeeded(_ writer: (String) -> Bool) -> Bool {
        guard let payload = pendingBackupPayload, !backupWritten else {
            return false
        }
        guard writer(payload) else {
            return false
        }
        backupWritten = true
        pendingBackupPayload = nil
        persistenceBlockedDueToCorruption = false
        return true
    }

    /// Checks whether a normal save is allowed right now.
    /// Writes the single backup slot first when one is pending; returns `false` if that fails.
    public mutating func canProceedWithSave(writeBackup: (String) -> Bool) -> Bool {
        if pendingBackupPayload != nil && !backupWritten {
            _ = writePendingBackupIfNeeded(writeBackup)
        }
        return !persistenceBlockedDueToCorruption
    }

    public mutating func reset() {
        persistenceBlockedDueToCorruption = false
        pendingBackupPayload = nil
        backupWritten = false
        lastDroppedCount = 0
        lastWasCorrupted = false
    }

    /// Deterministic single backup KV key so backups never accumulate.
    public static func backupKVKey(for key: String) -> String {
        "\(key).corrupt_backup"
    }

    /// Deterministic single backup file URL so backups never accumulate.
    public static func backupFileURL(for fileURL: URL) -> URL {
        fileURL.appendingPathExtension("corrupt_backup")
    }
}

/// Shared element-by-element resilient JSON decoder.
/// Preserves readable entries, skips broken entries (counting them), and reports
/// top-level corruption when the JSON cannot be parsed as the expected container.
public enum ResilientListDecoder {
    private struct AnyJSONValue: Decodable {
        init(from decoder: Decoder) throws {
            if let container = try? decoder.container(keyedBy: DynamicCodingKey.self) {
                for key in container.allKeys {
                    _ = try? container.decode(AnyJSONValue.self, forKey: key)
                }
            } else if var unkeyed = try? decoder.unkeyedContainer() {
                while !unkeyed.isAtEnd {
                    if (try? unkeyed.decodeNil()) == true {
                        continue
                    }
                    _ = try? unkeyed.decode(AnyJSONValue.self)
                }
            } else if let single = try? decoder.singleValueContainer() {
                if single.decodeNil() { return }
                if (try? single.decode(Bool.self)) != nil { return }
                if (try? single.decode(Double.self)) != nil { return }
                if (try? single.decode(String.self)) != nil { return }
                throw DecodingError.dataCorruptedError(
                    in: single,
                    debugDescription: "Unsupported JSON value"
                )
            }
        }
    }

    private struct DynamicCodingKey: CodingKey {
        let stringValue: String
        let intValue: Int?

        init?(stringValue: String) {
            self.stringValue = stringValue
            self.intValue = nil
        }

        init?(intValue: Int) {
            self.stringValue = String(intValue)
            self.intValue = intValue
        }
    }

    private struct LossyArrayEnvelope<Element: Decodable & Sendable>: Decodable {
        let items: [Element]
        let droppedCount: Int

        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            var kept: [Element] = []
            var dropped = 0
            while !container.isAtEnd {
                do {
                    let element = try container.decode(Element.self)
                    kept.append(element)
                } catch {
                    dropped += 1
                    if (try? container.decodeNil()) == true {
                        continue
                    }
                    _ = try container.decode(AnyJSONValue.self)
                }
            }
            self.items = kept
            self.droppedCount = dropped
        }
    }

    /// Decodes a JSON array string one element at a time.
    /// - Parameters:
    ///   - type: Element type conforming to `Decodable & Sendable`.
    ///   - raw: Raw UTF-8 JSON string.
    ///   - decoder: `JSONDecoder` to use (preserves date/key strategies).
    ///   - isValid: Optional semantic validator for required fields (e.g., non-empty ID/path/bundleID).
    public static func decodeList<Element: Decodable & Sendable>(
        _ type: Element.Type,
        from raw: String,
        decoder: JSONDecoder = JSONDecoder(),
        isValid: ((Element) -> Bool)? = nil
    ) -> ResilientListResult<Element> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ResilientListResult(items: [], droppedCount: 0, isCorrupted: false)
        }
        guard let data = trimmed.data(using: .utf8) else {
            return ResilientListResult(items: [], droppedCount: 0, isCorrupted: true)
        }
        return decodeList(type, from: data, decoder: decoder, isValid: isValid)
    }

    /// Decodes a JSON array `Data` buffer one element at a time.
    public static func decodeList<Element: Decodable & Sendable>(
        _ type: Element.Type,
        from data: Data,
        decoder: JSONDecoder = JSONDecoder(),
        isValid: ((Element) -> Bool)? = nil
    ) -> ResilientListResult<Element> {
        guard !data.isEmpty else {
            return ResilientListResult(items: [], droppedCount: 0, isCorrupted: false)
        }
        // Fast path: if the entire array decodes cleanly (common case for valid JSON),
        // avoid AnyJSONValue overhead and preserve exact existing behavior.
        if let fast = try? decoder.decode([Element].self, from: data) {
            if let isValid {
                var kept: [Element] = []
                var dropped = 0
                kept.reserveCapacity(fast.count)
                for item in fast {
                    if isValid(item) {
                        kept.append(item)
                    } else {
                        dropped += 1
                    }
                }
                return ResilientListResult(items: kept, droppedCount: dropped, isCorrupted: false)
            }
            return ResilientListResult(items: fast, droppedCount: 0, isCorrupted: false)
        }

        // Resilient path: decode element by element, skipping corrupted entries.
        guard let envelope = try? decoder.decode(LossyArrayEnvelope<Element>.self, from: data) else {
            return ResilientListResult(items: [], droppedCount: 0, isCorrupted: true)
        }

        if let isValid {
            var kept: [Element] = []
            var invalidCount = 0
            kept.reserveCapacity(envelope.items.count)
            for item in envelope.items {
                if isValid(item) {
                    kept.append(item)
                } else {
                    invalidCount += 1
                }
            }
            return ResilientListResult(
                items: kept,
                droppedCount: envelope.droppedCount + invalidCount,
                isCorrupted: false
            )
        }

        return ResilientListResult(
            items: envelope.items,
            droppedCount: envelope.droppedCount,
            isCorrupted: false
        )
    }

    /// Decodes a single JSON object, reporting whether non-empty input failed to decode.
    public static func decodeObject<Value: Decodable & Sendable>(
        _ type: Value.Type,
        from raw: String,
        decoder: JSONDecoder = JSONDecoder()
    ) -> ResilientObjectResult<Value> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ResilientObjectResult(value: nil, isCorrupted: false)
        }
        guard let data = trimmed.data(using: .utf8),
              let decoded = try? decoder.decode(Value.self, from: data) else {
            return ResilientObjectResult(value: nil, isCorrupted: true)
        }
        return ResilientObjectResult(value: decoded, isCorrupted: false)
    }

    /// Helper to extract raw UTF-8 JSON for a key inside a top-level JSON object without
    /// modifying or failing on sibling keys. Returns `nil` if the input is not a JSON object
    /// or the key is absent.
    public static func extractSubJSON(from raw: String, key: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: []),
              let dict = obj as? [String: Any],
              let sub = dict[key],
              JSONSerialization.isValidJSONObject(sub) || sub is NSNull else {
            return nil
        }
        if sub is NSNull {
            return nil
        }
        guard let subData = try? JSONSerialization.data(withJSONObject: sub, options: []),
              let subStr = String(data: subData, encoding: .utf8) else {
            return nil
        }
        return subStr
    }
}
