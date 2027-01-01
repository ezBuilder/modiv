import Foundation

// MARK: - Condition Group Models (Hazel-grade All / Any / None + 1-level Subgroup)

public enum AutoFolderMatchMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case all
    case any
    case none

    public var id: String { rawValue }
}

public enum AutoFolderConditionField: String, Codable, CaseIterable, Sendable, Identifiable {
    case fileExtension
    case nameContains
    case namePrefix
    case nameSuffix
    case nameRegex
    case sizeAtLeastMB
    case sizeAtMostMB
    case olderThanDays
    case newerThanDays
    case hasTag
    case contentContains

    public var id: String { rawValue }
}

public struct AutoFolderCondition: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var field: AutoFolderConditionField
    public var value: String
    public var negated: Bool

    public init(
        id: UUID = UUID(),
        field: AutoFolderConditionField,
        value: String,
        negated: Bool = false
    ) {
        self.id = id
        self.field = field
        self.value = value
        self.negated = negated
    }

    private enum CodingKeys: String, CodingKey {
        case id, field, value, negated
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.field = try c.decode(AutoFolderConditionField.self, forKey: .field)
        self.value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        self.negated = try c.decodeIfPresent(Bool.self, forKey: .negated) ?? false
    }
}

/// Condition group supporting All / Any / None matching and one level of nested subgroups.
public struct AutoFolderConditionGroup: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var matchMode: AutoFolderMatchMode
    public var conditions: [AutoFolderCondition]
    public var subgroups: [AutoFolderConditionGroup]

    public init(
        id: UUID = UUID(),
        matchMode: AutoFolderMatchMode = .all,
        conditions: [AutoFolderCondition] = [],
        subgroups: [AutoFolderConditionGroup] = []
    ) {
        self.id = id
        self.matchMode = matchMode
        self.conditions = conditions
        self.subgroups = subgroups
    }

    private enum CodingKeys: String, CodingKey {
        case id, matchMode, conditions, subgroups
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.matchMode = try c.decodeIfPresent(AutoFolderMatchMode.self, forKey: .matchMode) ?? .all
        self.conditions = try c.decodeIfPresent([AutoFolderCondition].self, forKey: .conditions) ?? []
        self.subgroups = try c.decodeIfPresent([AutoFolderConditionGroup].self, forKey: .subgroups) ?? []
    }

    public var isEmpty: Bool {
        conditions.isEmpty && subgroups.isEmpty
    }

    /// Returns true when this group or any nested subgroup checks file content.
    public var usesContentCondition: Bool {
        if conditions.contains(where: { $0.field == .contentContains }) {
            return true
        }
        return subgroups.contains(where: { $0.usesContentCondition })
    }

    /// Clamps nesting to at most 1 subgroup level (root -> subgroup), discarding deeper subgroups.
    public func normalizedOneLevel() -> AutoFolderConditionGroup {
        let clampedSubs = subgroups.map { sub in
            AutoFolderConditionGroup(
                id: sub.id,
                matchMode: sub.matchMode,
                conditions: sub.conditions,
                subgroups: []
            )
        }
        return AutoFolderConditionGroup(
            id: id,
            matchMode: matchMode,
            conditions: conditions,
            subgroups: clampedSubs
        )
    }
}

// MARK: - Pure File Metadata & Evaluation

public struct AutoFolderFileMetadata: Sendable, Equatable {
    public let fileName: String
    public let baseName: String
    public let fileExtension: String
    public let byteSize: Int64
    public let modificationDate: Date?
    public let tags: [String]
    public let contentResult: AutoFolderContentReadResult?

    public init(
        fileName: String,
        baseName: String? = nil,
        fileExtension: String? = nil,
        byteSize: Int64 = 0,
        modificationDate: Date? = nil,
        tags: [String] = [],
        contentResult: AutoFolderContentReadResult? = nil
    ) {
        self.fileName = fileName
        let ns = fileName as NSString
        self.fileExtension = (fileExtension ?? ns.pathExtension).lowercased()
        self.baseName = baseName ?? ns.deletingPathExtension
        self.byteSize = byteSize
        self.modificationDate = modificationDate
        self.tags = tags
        self.contentResult = contentResult
    }

    public init(
        url: URL,
        byteSize: Int64,
        modificationDate: Date?,
        tags: [String],
        contentResult: AutoFolderContentReadResult? = nil
    ) {
        self.fileName = url.lastPathComponent
        self.baseName = url.deletingPathExtension().lastPathComponent
        self.fileExtension = url.pathExtension.lowercased()
        self.byteSize = byteSize
        self.modificationDate = modificationDate
        self.tags = tags
        self.contentResult = contentResult
    }
}

public struct AutoFolderConditionEvaluation: Sendable, Equatable {
    public let matched: Bool
    public let matchedReasons: [String]
    public let isIndeterminate: Bool

    public init(matched: Bool, matchedReasons: [String], isIndeterminate: Bool = false) {
        self.matched = matched
        self.matchedReasons = matchedReasons
        self.isIndeterminate = isIndeterminate
    }
}

public enum AutoFolderConditionEvaluator {
    /// Builds an equivalent `.all` condition group from legacy flat rule fields.
    public static func legacyConditionGroup(
        matchExtensions: [String],
        nameRegex: String,
        minSizeMB: Double,
        olderThanDays: Int
    ) -> AutoFolderConditionGroup {
        var conditions: [AutoFolderCondition] = []
        let cleanExts = matchExtensions
            .map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }
            .filter { !$0.isEmpty }
        if !cleanExts.isEmpty {
            conditions.append(
                AutoFolderCondition(field: .fileExtension, value: cleanExts.joined(separator: ", "))
            )
        }
        let trimmedRegex = nameRegex.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedRegex.isEmpty {
            conditions.append(AutoFolderCondition(field: .nameRegex, value: trimmedRegex))
        }
        if minSizeMB > 0 {
            conditions.append(AutoFolderCondition(field: .sizeAtLeastMB, value: formatNumber(minSizeMB)))
        }
        if olderThanDays > 0 {
            conditions.append(AutoFolderCondition(field: .olderThanDays, value: "\(olderThanDays)"))
        }
        return AutoFolderConditionGroup(matchMode: .all, conditions: conditions, subgroups: [])
    }

    public static func evaluate(
        group: AutoFolderConditionGroup,
        file: AutoFolderFileMetadata,
        now: Date = Date()
    ) -> AutoFolderConditionEvaluation {
        evaluateGroup(group.normalizedOneLevel(), file: file, now: now, depth: 0)
    }

    private static func evaluateGroup(
        _ group: AutoFolderConditionGroup,
        file: AutoFolderFileMetadata,
        now: Date,
        depth: Int
    ) -> AutoFolderConditionEvaluation {
        var childResults: [AutoFolderConditionEvaluation] = []
        for condition in group.conditions {
            childResults.append(evaluateCondition(condition, file: file, now: now))
        }
        if depth == 0 {
            for subgroup in group.subgroups where !subgroup.isEmpty {
                childResults.append(evaluateGroup(subgroup, file: file, now: now, depth: 1))
            }
        }

        // Empty group matches all regular files (preserving legacy empty-filter behavior).
        if childResults.isEmpty {
            return AutoFolderConditionEvaluation(matched: true, matchedReasons: ["all files"])
        }

        switch group.matchMode {
        case .all:
            let allMatched = childResults.allSatisfy(\.matched)
            if allMatched {
                return AutoFolderConditionEvaluation(
                    matched: true,
                    matchedReasons: childResults.flatMap(\.matchedReasons)
                )
            }
            return AutoFolderConditionEvaluation(
                matched: false,
                matchedReasons: [],
                isIndeterminate: childResults.contains(where: \.isIndeterminate)
            )

        case .any:
            let hits = childResults.filter(\.matched)
            if !hits.isEmpty {
                return AutoFolderConditionEvaluation(
                    matched: true,
                    matchedReasons: hits.flatMap(\.matchedReasons)
                )
            }
            return AutoFolderConditionEvaluation(
                matched: false,
                matchedReasons: [],
                isIndeterminate: childResults.contains(where: \.isIndeterminate)
            )

        case .none:
            // Never match a negated group when any child condition could not be evaluated (e.g. encrypted/unreadable).
            if childResults.contains(where: \.isIndeterminate) {
                return AutoFolderConditionEvaluation(
                    matched: false,
                    matchedReasons: [],
                    isIndeterminate: true
                )
            }
            let noneMatched = childResults.allSatisfy { !$0.matched }
            if noneMatched {
                let summary = group.conditions.map { describeCondition($0, negatedPrefix: false) }
                let label = summary.isEmpty ? "none matched" : "not (\(summary.joined(separator: ", ")))"
                return AutoFolderConditionEvaluation(matched: true, matchedReasons: [label])
            }
            return AutoFolderConditionEvaluation(matched: false, matchedReasons: [])
        }
    }

    public static func evaluateCondition(
        _ condition: AutoFolderCondition,
        file: AutoFolderFileMetadata,
        now: Date = Date()
    ) -> AutoFolderConditionEvaluation {
        let rawMatch: Bool
        let val = condition.value.trimmingCharacters(in: .whitespacesAndNewlines)

        switch condition.field {
        case .fileExtension:
            let exts = Set(
                val.split(separator: ",")
                    .map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". \t\n")) }
                    .filter { !$0.isEmpty }
            )
            rawMatch = exts.isEmpty ? true : exts.contains(file.fileExtension)

        case .nameContains:
            rawMatch = val.isEmpty ? true : file.fileName.localizedCaseInsensitiveContains(val)

        case .namePrefix:
            rawMatch = val.isEmpty ? true : file.fileName.lowercased().hasPrefix(val.lowercased())

        case .nameSuffix:
            if val.isEmpty {
                rawMatch = true
            } else {
                let lowerVal = val.lowercased()
                rawMatch = file.baseName.lowercased().hasSuffix(lowerVal)
                    || file.fileName.lowercased().hasSuffix(lowerVal)
            }

        case .nameRegex:
            if val.isEmpty {
                rawMatch = true
            } else if let regex = try? NSRegularExpression(pattern: val) {
                let range = NSRange(file.fileName.startIndex..., in: file.fileName)
                rawMatch = regex.firstMatch(in: file.fileName, range: range) != nil
            } else {
                rawMatch = false
            }

        case .sizeAtLeastMB:
            if let mb = Double(val), mb > 0 {
                rawMatch = Double(file.byteSize) >= mb * 1024.0 * 1024.0
            } else {
                rawMatch = true
            }

        case .sizeAtMostMB:
            if let mb = Double(val), mb >= 0 {
                rawMatch = Double(file.byteSize) <= mb * 1024.0 * 1024.0
            } else {
                rawMatch = true
            }

        case .olderThanDays:
            if let days = Double(val), days > 0 {
                if let modDate = file.modificationDate {
                    rawMatch = now.timeIntervalSince(modDate) / 86400.0 >= days
                } else {
                    rawMatch = false
                }
            } else {
                rawMatch = true
            }

        case .newerThanDays:
            if let days = Double(val), days > 0 {
                if let modDate = file.modificationDate {
                    let ageDays = now.timeIntervalSince(modDate) / 86400.0
                    rawMatch = ageDays >= 0 && ageDays <= days
                } else {
                    rawMatch = false
                }
            } else {
                rawMatch = true
            }

        case .hasTag:
            if val.isEmpty {
                rawMatch = !file.tags.isEmpty
            } else {
                let wanted = val.lowercased()
                rawMatch = file.tags.contains { $0.lowercased() == wanted }
            }

        case .contentContains:
            if val.isEmpty {
                rawMatch = true
            } else if case .text(let text) = file.contentResult {
                rawMatch = text.localizedCaseInsensitiveContains(val)
            } else {
                // Unreadable, encrypted, oversized, or unsupported files never match — even when negated.
                return AutoFolderConditionEvaluation(
                    matched: false,
                    matchedReasons: [],
                    isIndeterminate: true
                )
            }
        }

        let effective = condition.negated ? !rawMatch : rawMatch
        if effective {
            return AutoFolderConditionEvaluation(
                matched: true,
                matchedReasons: [describeCondition(condition, negatedPrefix: condition.negated)]
            )
        }
        return AutoFolderConditionEvaluation(matched: false, matchedReasons: [])
    }

    public static func describeCondition(_ condition: AutoFolderCondition, negatedPrefix: Bool) -> String {
        let prefix = negatedPrefix ? "not " : ""
        let val = condition.value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch condition.field {
        case .fileExtension: return "\(prefix)ext(\(val))"
        case .nameContains: return "\(prefix)contains(\(val))"
        case .namePrefix: return "\(prefix)prefix(\(val))"
        case .nameSuffix: return "\(prefix)suffix(\(val))"
        case .nameRegex: return "\(prefix)regex(\(val))"
        case .sizeAtLeastMB: return "\(prefix)size>=\(val)MB"
        case .sizeAtMostMB: return "\(prefix)size<=\(val)MB"
        case .olderThanDays: return "\(prefix)age>=\(val)d"
        case .newerThanDays: return "\(prefix)age<=\(val)d"
        case .hasTag: return "\(prefix)tag(\(val))"
        case .contentContains: return "\(prefix)contentContains(\(val))"
        }
    }

    private static func formatNumber(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        return String(format: "%.2f", value)
    }
}
