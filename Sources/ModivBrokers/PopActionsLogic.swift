import CoreGraphics
import Foundation

// MARK: - PopActions Core Models & Pure Headless Logic

public enum PopActionKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case copy
    case webSearch
    case smartCalc
    case uppercase
    case lowercase
    case titleCase
    case stripFormatting
    case cleanURL
    case wordCount
    case speakTTS

    public var id: String { rawValue }

    public var localizationKey: String {
        "popactions.action.\(rawValue)"
    }

    public var supportsInPlaceReplace: Bool {
        switch self {
        case .uppercase, .lowercase, .titleCase, .stripFormatting, .cleanURL, .smartCalc:
            return true
        case .copy, .webSearch, .wordCount, .speakTTS:
            return false
        }
    }

    public var titleKo: String {
        switch self {
        case .copy: return "복사"
        case .webSearch: return "웹 검색"
        case .smartCalc: return "즉시 계산"
        case .uppercase: return "대문자"
        case .lowercase: return "소문자"
        case .titleCase: return "타이틀 케이스"
        case .stripFormatting: return "서식 제거"
        case .cleanURL: return "URL 세탁"
        case .wordCount: return "글자·단어 수"
        case .speakTTS: return "음성 읽기"
        }
    }

    public var titleEn: String {
        switch self {
        case .copy: return "Copy"
        case .webSearch: return "Web Search"
        case .smartCalc: return "Smart Calc"
        case .uppercase: return "UPPER"
        case .lowercase: return "lower"
        case .titleCase: return "Title Case"
        case .stripFormatting: return "Plain Text"
        case .cleanURL: return "Clean URL"
        case .wordCount: return "Word Count"
        case .speakTTS: return "Speak"
        }
    }

    public var iconSymbol: String {
        switch self {
        case .copy: return "doc.on.doc"
        case .webSearch: return "magnifyingglass"
        case .smartCalc: return "function"
        case .uppercase: return "textformat.size.larger"
        case .lowercase: return "textformat.size.smaller"
        case .titleCase: return "textformat"
        case .stripFormatting: return "sparkles"
        case .cleanURL: return "link"
        case .wordCount: return "number"
        case .speakTTS: return "speaker.wave.2.fill"
        }
    }
}

public enum PopActionsRuntimeStatus: String, Sendable, Equatable {
    case disabled
    case missingAccessibility
    case tapFailed
    case active
}

public enum PopInPlaceReplaceStatus: String, Sendable, Equatable {
    case notApplicable
    case replacedInPlace
    case fallbackCopiedToClipboard
    case contextChanged
}

public struct PopCustomAction: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var urlTemplate: String
    public var iconSymbol: String
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        urlTemplate: String,
        iconSymbol: String = "arrow.up.right.square",
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.urlTemplate = urlTemplate
        self.iconSymbol = iconSymbol
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case urlTemplate
        case iconSymbol
        case enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.urlTemplate = try c.decodeIfPresent(String.self, forKey: .urlTemplate) ?? ""
        self.iconSymbol = try c.decodeIfPresent(String.self, forKey: .iconSymbol) ?? "arrow.up.right.square"
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

public enum PopCustomActionValidationError: Error, Sendable, Equatable {
    case emptyName
    case emptyTemplate
    case missingPlaceholder
    case unsupportedScheme(String)
    case invalidURL
}

public enum PopCustomActionValidator {
    public static let allowedSchemes: Set<String> = ["http", "https", "dict"]

    public static func validate(name: String, urlTemplate: String) -> Result<Void, PopCustomActionValidationError> {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return .failure(.emptyName) }

        let trimmedTemplate = urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTemplate.isEmpty else { return .failure(.emptyTemplate) }
        guard trimmedTemplate.contains("{text}") else { return .failure(.missingPlaceholder) }

        let probeString = trimmedTemplate.replacingOccurrences(of: "{text}", with: "sample")
        guard let url = URL(string: probeString), let rawScheme = url.scheme?.lowercased(), !rawScheme.isEmpty else {
            return .failure(.invalidURL)
        }
        guard allowedSchemes.contains(rawScheme) else {
            return .failure(.unsupportedScheme(rawScheme))
        }
        if rawScheme == "http" || rawScheme == "https" {
            guard let host = url.host, !host.isEmpty else {
                return .failure(.invalidURL)
            }
        }
        return .success(())
    }

    public static func buildURL(template: String, text: String) -> URL? {
        let trimmedTemplate = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedTemplate.contains("{text}") else { return nil }
        let encoded = PopTextTransformEngine.percentEncodeQueryValue(text)
        let built = trimmedTemplate.replacingOccurrences(of: "{text}", with: encoded)
        guard let url = URL(string: built),
              let scheme = url.scheme?.lowercased(),
              allowedSchemes.contains(scheme) else {
            return nil
        }
        if (scheme == "http" || scheme == "https") && (url.host?.isEmpty ?? true) {
            return nil
        }
        return url
    }
}

public struct PopAppOverride: Codable, Sendable, Equatable, Identifiable {
    public var bundleID: String
    public var displayName: String?
    public var disabled: Bool
    public var customActions: [PopActionKind]?

    public var id: String { bundleID.lowercased() }

    public init(
        bundleID: String,
        displayName: String? = nil,
        disabled: Bool = false,
        customActions: [PopActionKind]? = nil
    ) {
        self.bundleID = bundleID
        self.displayName = displayName
        self.disabled = disabled
        self.customActions = customActions
    }

    private enum CodingKeys: String, CodingKey {
        case bundleID
        case displayName
        case disabled
        case customActions
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.bundleID = try c.decode(String.self, forKey: .bundleID)
        self.displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        self.disabled = try c.decodeIfPresent(Bool.self, forKey: .disabled) ?? false
        if let rawActions = try c.decodeIfPresent([String].self, forKey: .customActions) {
            self.customActions = rawActions.compactMap(PopActionKind.init(rawValue:))
        } else {
            self.customActions = nil
        }
    }
}

public struct PopRunningAppInfo: Identifiable, Sendable, Equatable {
    public let bundleID: String
    public let name: String

    public var id: String { bundleID }

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

/// Single-level action group (folder) for the popup bar.
/// By design it holds only leaf built-in/custom action references, so nested groups cannot exist.
public struct PopActionGroup: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var iconSymbol: String
    public var actions: [PopActionKind]
    public var customActionIDs: [UUID]

    public init(
        id: UUID = UUID(),
        name: String,
        iconSymbol: String = "folder.fill",
        actions: [PopActionKind] = [],
        customActionIDs: [UUID] = []
    ) {
        self.id = id
        self.name = name
        self.iconSymbol = iconSymbol
        self.actions = actions
        self.customActionIDs = customActionIDs
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case iconSymbol
        case actions
        case customActionIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.iconSymbol = try c.decodeIfPresent(String.self, forKey: .iconSymbol) ?? "folder.fill"
        if let rawActions = try c.decodeIfPresent([String].self, forKey: .actions) {
            var seen: Set<PopActionKind> = []
            self.actions = rawActions.compactMap { raw in
                guard let kind = PopActionKind(rawValue: raw), seen.insert(kind).inserted else { return nil }
                return kind
            }
        } else {
            self.actions = []
        }
        if let rawIDs = try c.decodeIfPresent([UUID].self, forKey: .customActionIDs) {
            var seenIDs: Set<UUID> = []
            self.customActionIDs = rawIDs.filter { seenIDs.insert($0).inserted }
        } else {
            self.customActionIDs = []
        }
    }

    public var isEmpty: Bool {
        actions.isEmpty && customActionIDs.isEmpty
    }
}

public struct PopActionsSettings: Codable, Sendable, Equatable {
    public static let defaultExcludedBundleIDs: [String] = [
        "com.1password.1password",
        "com.bitwarden.desktop",
        "com.apple.keychainaccess",
        "com.apple.Terminal",
        "com.mitchellh.ghostty"
    ]

    public var enabled: Bool
    public var enabledActions: [PopActionKind]
    public var excludedBundleIDs: [String]
    public var excludedDomains: [String]
    public var autoHideSeconds: Double
    public var replaceInPlaceWhenEditable: Bool
    public var appOverrides: [PopAppOverride]
    public var customActions: [PopCustomAction]
    public var actionGroups: [PopActionGroup]

    public init(
        enabled: Bool = false,
        enabledActions: [PopActionKind] = PopActionKind.allCases,
        excludedBundleIDs: [String] = PopActionsSettings.defaultExcludedBundleIDs,
        excludedDomains: [String] = [],
        autoHideSeconds: Double = 4.5,
        replaceInPlaceWhenEditable: Bool = true,
        appOverrides: [PopAppOverride] = [],
        customActions: [PopCustomAction] = [],
        actionGroups: [PopActionGroup] = []
    ) {
        self.enabled = enabled
        self.enabledActions = enabledActions
        self.excludedBundleIDs = excludedBundleIDs
        self.excludedDomains = excludedDomains
        self.autoHideSeconds = autoHideSeconds
        self.replaceInPlaceWhenEditable = replaceInPlaceWhenEditable
        self.appOverrides = appOverrides
        self.customActions = customActions
        self.actionGroups = actionGroups
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case enabledActions
        case excludedBundleIDs
        case excludedDomains
        case autoHideSeconds
        case replaceInPlaceWhenEditable
        case appOverrides
        case customActions
        case actionGroups
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false

        if c.contains(.enabledActions) {
            let rawActions = (try? c.decode([String].self, forKey: .enabledActions)) ?? []
            var seen: Set<PopActionKind> = []
            self.enabledActions = rawActions.compactMap { raw in
                guard let kind = PopActionKind(rawValue: raw), seen.insert(kind).inserted else { return nil }
                return kind
            }
        } else {
            self.enabledActions = PopActionKind.allCases
        }

        self.excludedBundleIDs = try c.decodeIfPresent([String].self, forKey: .excludedBundleIDs)
            ?? Self.defaultExcludedBundleIDs
        let rawDomains = try c.decodeIfPresent([String].self, forKey: .excludedDomains) ?? []
        var seenDomains: Set<String> = []
        self.excludedDomains = rawDomains.compactMap { raw in
            guard let normalized = PopDomainMatcher.normalizePattern(raw),
                  seenDomains.insert(normalized).inserted else { return nil }
            return normalized
        }
        self.autoHideSeconds = try c.decodeIfPresent(Double.self, forKey: .autoHideSeconds) ?? 4.5
        self.replaceInPlaceWhenEditable = try c.decodeIfPresent(Bool.self, forKey: .replaceInPlaceWhenEditable) ?? true
        self.appOverrides = try c.decodeIfPresent([PopAppOverride].self, forKey: .appOverrides) ?? []
        let decodedCustom = try c.decodeIfPresent([PopCustomAction].self, forKey: .customActions) ?? []
        self.customActions = decodedCustom.filter { action in
            if case .success = PopCustomActionValidator.validate(name: action.name, urlTemplate: action.urlTemplate) {
                return true
            }
            return false
        }
        let decodedGroups = try c.decodeIfPresent([PopActionGroup].self, forKey: .actionGroups) ?? []
        self.actionGroups = decodedGroups.compactMap { group in
            let trimmed = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            var normalized = group
            normalized.name = trimmed
            return normalized
        }
    }

    public func isDomainExcluded(url: String?) -> Bool {
        PopDomainMatcher.isExcluded(url: url, excludedDomains: excludedDomains)
    }

    public func effectiveActions(for bundleID: String?, activeURL: String? = nil) -> [PopActionKind]? {
        if let bundleID, !bundleID.isEmpty {
            if excludedBundleIDs.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame }) {
                return nil
            }
            if isDomainExcluded(url: activeURL) {
                return nil
            }
            if let override = appOverrides.first(where: { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }) {
                if override.disabled { return nil }
                if let custom = override.customActions {
                    return custom
                }
            }
        }
        if isDomainExcluded(url: activeURL) {
            return nil
        }
        return enabledActions
    }

    public mutating func moveAction(_ action: PopActionKind, by delta: Int) {
        guard let idx = enabledActions.firstIndex(of: action) else { return }
        let target = max(0, min(enabledActions.count - 1, idx + delta))
        guard target != idx else { return }
        let item = enabledActions.remove(at: idx)
        enabledActions.insert(item, at: target)
    }

    @discardableResult
    public mutating func addActionGroup(name: String, iconSymbol: String = "folder.fill") -> PopActionGroup? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let group = PopActionGroup(name: trimmed, iconSymbol: iconSymbol)
        actionGroups.append(group)
        return group
    }

    @discardableResult
    public mutating func renameActionGroup(id: UUID, to newName: String) -> Bool {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = actionGroups.firstIndex(where: { $0.id == id }) else {
            return false
        }
        actionGroups[idx].name = trimmed
        return true
    }

    public mutating func removeActionGroup(id: UUID) {
        actionGroups.removeAll { $0.id == id }
    }

    public mutating func addAction(_ action: PopActionKind, toGroup groupID: UUID) {
        guard let targetIdx = actionGroups.firstIndex(where: { $0.id == groupID }) else { return }
        for idx in actionGroups.indices where actionGroups[idx].id != groupID {
            actionGroups[idx].actions.removeAll { $0 == action }
        }
        if !actionGroups[targetIdx].actions.contains(action) {
            actionGroups[targetIdx].actions.append(action)
        }
    }

    public mutating func removeAction(_ action: PopActionKind, fromGroup groupID: UUID) {
        guard let idx = actionGroups.firstIndex(where: { $0.id == groupID }) else { return }
        actionGroups[idx].actions.removeAll { $0 == action }
    }

    public mutating func addCustomAction(_ customID: UUID, toGroup groupID: UUID) {
        guard let targetIdx = actionGroups.firstIndex(where: { $0.id == groupID }) else { return }
        for idx in actionGroups.indices where actionGroups[idx].id != groupID {
            actionGroups[idx].customActionIDs.removeAll { $0 == customID }
        }
        if !actionGroups[targetIdx].customActionIDs.contains(customID) {
            actionGroups[targetIdx].customActionIDs.append(customID)
        }
    }

    public mutating func removeCustomAction(_ customID: UUID, fromGroup groupID: UUID) {
        guard let idx = actionGroups.firstIndex(where: { $0.id == groupID }) else { return }
        actionGroups[idx].customActionIDs.removeAll { $0 == customID }
    }
}

// MARK: - Browser Domain Exclusion Matcher (Subdomain-Aware, Pure & Headless)

public enum PopDomainMatcher {
    public static let knownBrowserBundleIDs: Set<String> = [
        "com.apple.safari",
        "com.google.chrome",
        "company.thebrowser.browser",
        "com.brave.browser",
        "com.microsoft.edgemac",
        "org.mozilla.firefox",
        "org.chromium.chromium",
        "com.kagi.kagimacos",
        "com.vivaldi.vivaldi"
    ]

    public static func isKnownBrowser(bundleID: String?) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        return knownBrowserBundleIDs.contains(bundleID.lowercased())
    }

    /// Normalizes a user-supplied domain rule (e.g. "*.Example.COM", "https://docs.example.com/path").
    /// Returns nil for empty, malformed, whitespace-containing, or non-http(s) inputs.
    public static func normalizePattern(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) != nil { return nil }

        var candidate = trimmed
        if candidate.hasPrefix("*.") {
            candidate = String(candidate.dropFirst(2))
        }

        guard let host = extractHost(from: candidate) else { return nil }
        let cleaned = host
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !cleaned.isEmpty,
              !cleaned.contains(".."),
              cleaned.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            return nil
        }
        let labels = cleaned.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 || cleaned == "localhost" else { return nil }
        for label in labels {
            guard !label.isEmpty,
                  !label.hasPrefix("-"),
                  !label.hasSuffix("-"),
                  label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
                return nil
            }
        }
        return cleaned
    }

    /// Extracts a lowercase host from an http(s) URL or bare host string.
    /// Non-http(s) schemes (file, about, chrome, data, javascript, etc.) return nil.
    public static func extractHost(from rawURL: String) -> String? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("://") {
            guard let url = URL(string: trimmed),
                  let scheme = url.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  let host = url.host, !host.isEmpty else {
                return nil
            }
            return host.lowercased()
        }
        if let colonIdx = trimmed.firstIndex(of: ":") {
            let prefix = trimmed[..<colonIdx].lowercased()
            if prefix == "about" || prefix == "file" || prefix == "data" || prefix == "javascript" || prefix == "chrome" {
                return nil
            }
        }
        guard let url = URL(string: "https://\(trimmed)"),
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return host.lowercased()
    }

    /// Matches exact domain or any subdomain boundary (prevents substring false positives like notexample.com vs example.com).
    public static func matches(host: String, pattern: String) -> Bool {
        guard let cleanHost = extractHost(from: host)?
            .trimmingCharacters(in: CharacterSet(charactersIn: ".")),
              let cleanPattern = normalizePattern(pattern) else {
            return false
        }
        return cleanHost == cleanPattern || cleanHost.hasSuffix(".\(cleanPattern)")
    }

    /// Returns true only when `url` parses to an http(s) host matching an excluded domain.
    /// When `url` is nil or unreadable (e.g. missing permission or non-http tab), returns false (fail-open to app rules).
    public static func isExcluded(url: String?, excludedDomains: [String]) -> Bool {
        guard !excludedDomains.isEmpty, let url, let host = extractHost(from: url) else {
            return false
        }
        return excludedDomains.contains { matches(host: host, pattern: $0) }
    }
}

public struct PopActionExecutionResult: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let action: PopActionKind
    public let customActionName: String?
    public let inputPreview: String
    public let outputText: String
    public let summary: String
    public let copiedToClipboard: Bool
    public let replacedInPlace: Bool
    public let replaceStatus: PopInPlaceReplaceStatus
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        action: PopActionKind,
        customActionName: String? = nil,
        inputPreview: String,
        outputText: String,
        summary: String,
        copiedToClipboard: Bool,
        replacedInPlace: Bool = false,
        replaceStatus: PopInPlaceReplaceStatus = .notApplicable,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.action = action
        self.customActionName = customActionName
        self.inputPreview = inputPreview
        self.outputText = outputText
        self.summary = summary
        self.copiedToClipboard = copiedToClipboard
        self.replacedInPlace = replacedInPlace
        self.replaceStatus = replaceStatus
        self.timestamp = timestamp
    }
}

// MARK: - Popup Bar Action Item & Overflow Partitioning

public enum PopBarActionItem: Identifiable, Sendable, Equatable {
    case builtIn(PopActionKind)
    case custom(PopCustomAction)

    public var id: String {
        switch self {
        case .builtIn(let kind): return "builtin.\(kind.rawValue)"
        case .custom(let custom): return "custom.\(custom.id.uuidString)"
        }
    }

    public var iconSymbol: String {
        switch self {
        case .builtIn(let kind): return kind.iconSymbol
        case .custom(let custom): return custom.iconSymbol
        }
    }
}

/// Top-level popup bar entry. Groups contain only leaf `PopBarActionItem`s (single level only).
public enum PopBarEntry: Identifiable, Sendable, Equatable {
    case action(PopBarActionItem)
    case group(PopActionGroup, items: [PopBarActionItem])

    public var id: String {
        switch self {
        case .action(let item): return item.id
        case .group(let group, _): return "group.\(group.id.uuidString)"
        }
    }

    public var iconSymbol: String {
        switch self {
        case .action(let item): return item.iconSymbol
        case .group(let group, _): return group.iconSymbol
        }
    }
}

public struct PopBarActionPartition: Sendable, Equatable {
    public let primary: [PopBarActionItem]
    public let overflow: [PopBarActionItem]

    public var hasOverflow: Bool { !overflow.isEmpty }
}

public struct PopBarEntryPartition: Sendable, Equatable {
    public let primary: [PopBarEntry]
    public let overflow: [PopBarEntry]

    public var hasOverflow: Bool { !overflow.isEmpty }
}

public enum PopActionLayout {
    /// Partitions all context-matched actions into primary bar buttons and a "More" overflow menu
    /// so every enabled action (and custom action) remains reachable.
    public static func partition(items: [PopBarActionItem], maxVisibleSlots: Int = 6) -> PopBarActionPartition {
        let slots = max(2, maxVisibleSlots)
        guard items.count > slots else {
            return PopBarActionPartition(primary: items, overflow: [])
        }
        let primaryCount = max(1, slots - 1)
        return PopBarActionPartition(
            primary: Array(items.prefix(primaryCount)),
            overflow: Array(items.dropFirst(primaryCount))
        )
    }

    /// Partitions top-level bar entries (leaf actions and single-level groups) into primary buttons and overflow.
    public static func partitionEntries(entries: [PopBarEntry], maxVisibleSlots: Int = 6) -> PopBarEntryPartition {
        let slots = max(2, maxVisibleSlots)
        guard entries.count > slots else {
            return PopBarEntryPartition(primary: entries, overflow: [])
        }
        let primaryCount = max(1, slots - 1)
        return PopBarEntryPartition(
            primary: Array(entries.prefix(primaryCount)),
            overflow: Array(entries.dropFirst(primaryCount))
        )
    }
}

// MARK: - Popup Screen-Clamped Geometry

public enum PopPopupGeometry {
    public static func clampedFrame(
        anchor: CGPoint,
        panelSize: CGSize,
        screenVisibleFrames: [CGRect],
        padding: CGFloat = 10,
        offsetY: CGFloat = 16
    ) -> CGRect {
        let targetScreen = selectScreen(containing: anchor, from: screenVisibleFrames)
        let preferredX = anchor.x - panelSize.width / 2
        let preferredAboveY = anchor.y + offsetY
        let preferredBelowY = anchor.y - panelSize.height - offsetY

        guard let screen = targetScreen else {
            return CGRect(origin: CGPoint(x: preferredX, y: preferredAboveY), size: panelSize)
        }

        let minX = screen.minX + padding
        let maxX = max(minX, screen.maxX - panelSize.width - padding)
        let clampedX = min(max(preferredX, minX), maxX)

        let minY = screen.minY + padding
        let maxY = max(minY, screen.maxY - panelSize.height - padding)

        let chosenY: CGFloat
        if preferredAboveY + panelSize.height <= screen.maxY - padding {
            chosenY = max(preferredAboveY, minY)
        } else if preferredBelowY >= minY {
            chosenY = min(preferredBelowY, maxY)
        } else {
            chosenY = min(max(preferredAboveY, minY), maxY)
        }

        return CGRect(origin: CGPoint(x: clampedX, y: chosenY), size: panelSize)
    }

    private static func selectScreen(containing point: CGPoint, from frames: [CGRect]) -> CGRect? {
        if let exact = frames.first(where: { $0.contains(point) }) {
            return exact
        }
        return frames.min { a, b in
            distanceSquared(from: point, to: a) < distanceSquared(from: point, to: b)
        }
    }

    private static func distanceSquared(from p: CGPoint, to rect: CGRect) -> CGFloat {
        let clampedX = min(max(p.x, rect.minX), rect.maxX)
        let clampedY = min(max(p.y, rect.minY), rect.maxY)
        let dx = p.x - clampedX
        let dy = p.y - clampedY
        return dx * dx + dy * dy
    }
}

// MARK: - Pure Testable Text Transform & Context Filter Engine

public enum PopTextTransformEngine {
    /// RFC 3986 unreserved characters for safe query-value percent-encoding.
    /// Encodes `&`, `+`, `#`, `=`, `?`, `/`, `%`, spaces, and non-ASCII UTF-8 bytes cleanly.
    private static let queryValueAllowed: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return set
    }()

    public static func percentEncodeQueryValue(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) ?? raw
    }

    /// Context-aware action list: filters context-gated actions (`cleanURL`, `smartCalc`) and
    /// ranks context-relevant actions first while preserving the user's configured order for all others.
    public static func availableActions(for text: String, enabledActions: [PopActionKind]) -> [PopActionKind] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let lower = trimmed.lowercased()
        let isURL = lower.hasPrefix("http://") || lower.hasPrefix("https://")
        let calcEval = SmartMathEngine.shared.evaluateSheet(content: trimmed).lines.first
        let hasMathResult = (calcEval?.numericValue != nil && !(calcEval?.formatted.isEmpty ?? true))

        var contextPriority: [PopActionKind] = []
        var standard: [PopActionKind] = []

        for action in enabledActions {
            switch action {
            case .cleanURL:
                if isURL { contextPriority.append(action) }
            case .smartCalc:
                if hasMathResult { contextPriority.append(action) }
            default:
                standard.append(action)
            }
        }
        return contextPriority + standard
    }

    public static func availableBarItems(
        for text: String,
        enabledActions: [PopActionKind],
        customActions: [PopCustomAction]
    ) -> [PopBarActionItem] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let builtIns = availableActions(for: text, enabledActions: enabledActions).map { PopBarActionItem.builtIn($0) }
        let customs = customActions.filter { custom in
            guard custom.enabled else { return false }
            if case .success = PopCustomActionValidator.validate(name: custom.name, urlTemplate: custom.urlTemplate) {
                return true
            }
            return false
        }.map { PopBarActionItem.custom($0) }
        return builtIns + customs
    }

    /// Builds top-level popup bar entries with single-level groups.
    /// Ungrouped active actions remain at the top level in their existing order; non-empty groups follow.
    /// Any action assigned to a group is omitted from top level so it is never duplicated.
    public static func availableBarEntries(
        for text: String,
        enabledActions: [PopActionKind],
        customActions: [PopCustomAction],
        actionGroups: [PopActionGroup]
    ) -> [PopBarEntry] {
        let leafItems = availableBarItems(
            for: text,
            enabledActions: enabledActions,
            customActions: customActions
        )
        guard !leafItems.isEmpty else { return [] }
        guard !actionGroups.isEmpty else {
            return leafItems.map { .action($0) }
        }

        var builtInByKind: [PopActionKind: PopBarActionItem] = [:]
        var customByID: [UUID: PopBarActionItem] = [:]
        for item in leafItems {
            switch item {
            case .builtIn(let kind):
                builtInByKind[kind] = item
            case .custom(let custom):
                customByID[custom.id] = item
            }
        }

        var claimedIDs: Set<String> = []
        var groupEntries: [PopBarEntry] = []

        for group in actionGroups {
            var members: [PopBarActionItem] = []
            for kind in group.actions {
                if let item = builtInByKind[kind], claimedIDs.insert(item.id).inserted {
                    members.append(item)
                }
            }
            for customID in group.customActionIDs {
                if let item = customByID[customID], claimedIDs.insert(item.id).inserted {
                    members.append(item)
                }
            }
            if !members.isEmpty {
                groupEntries.append(.group(group, items: members))
            }
        }

        let ungroupedEntries = leafItems
            .filter { !claimedIDs.contains($0.id) }
            .map { PopBarEntry.action($0) }

        return ungroupedEntries + groupEntries
    }

    /// Strips actual HTML tags and comments without deleting plain-text comparisons like `a < b, c > d`,
    /// preserves line breaks, and preserves leading/trailing whitespace.
    public static func stripHTMLPreservingLines(_ text: String) -> String {
        let normalizedNewlines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        // Remove HTML comments first
        var result = normalizedNewlines.replacingOccurrences(
            of: "<!--[\\s\\S]*?-->",
            with: "",
            options: .regularExpression
        )
        // Remove DOCTYPE declarations
        result = result.replacingOccurrences(
            of: "<!DOCTYPE[^>]*>",
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        // Remove genuine HTML open/close/self-closing tags only: <tag ...> or </tag>
        result = result.replacingOccurrences(
            of: "</?[A-Za-z][A-Za-z0-9:_-]*(?:\\s+(?:\"[^\"]*\"|'[^']*'|[^<>\"'])*)?/?>",
            with: "",
            options: .regularExpression
        )

        // Collapse runs of internal horizontal whitespace (2+ spaces/tabs between non-whitespace) per line,
        // preserving line breaks and leading/trailing whitespace on each line.
        let lines = result.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let str = String(line)
            return str.replacingOccurrences(
                of: "(?<=\\S)[ \\t]{2,}(?=\\S)",
                with: " ",
                options: .regularExpression
            )
        }
        return lines.joined(separator: "\n")
    }

    private static func splitSurroundingWhitespace(_ text: String) -> (leading: String, core: String, trailing: String) {
        let chars = Array(text)
        var start = 0
        while start < chars.count && (chars[start].isWhitespace || chars[start].isNewline) {
            start += 1
        }
        var end = chars.count
        while end > start && (chars[end - 1].isWhitespace || chars[end - 1].isNewline) {
            end -= 1
        }
        let leading = String(chars[0..<start])
        let core = String(chars[start..<end])
        let trailing = String(chars[end..<chars.count])
        return (leading, core, trailing)
    }

    public static func apply(
        _ action: PopActionKind,
        to text: String,
        localize: ((String) -> String)? = nil
    ) -> PopActionExecutionResult {
        let t: (String, String) -> String = { key, fallback in
            localize?(key) ?? fallback
        }
        let preview = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))

        switch action {
        case .copy:
            return PopActionExecutionResult(
                action: action,
                inputPreview: preview,
                outputText: text,
                summary: t("popactions.summary.copied", "클립보드 복사"),
                copiedToClipboard: true
            )
        case .webSearch:
            let querySource = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let encoded = percentEncodeQueryValue(querySource)
            let url = "https://www.google.com/search?q=\(encoded)"
            return PopActionExecutionResult(
                action: action,
                inputPreview: preview,
                outputText: url,
                summary: t("popactions.summary.web_search", "웹 검색 URL 생성"),
                copiedToClipboard: false
            )
        case .smartCalc:
            let parts = splitSurroundingWhitespace(text)
            let eval = SmartMathEngine.shared.evaluateSheet(content: parts.core).lines.first
            let formattedCore = (eval?.formatted.isEmpty == false) ? (eval?.formatted ?? parts.core) : parts.core
            let out = parts.leading + formattedCore + parts.trailing
            let fmt = t("popactions.summary.smart_calc_fmt", "계산 결과: %@")
            let summary = String(format: fmt, formattedCore)
            return PopActionExecutionResult(
                action: action,
                inputPreview: preview,
                outputText: out,
                summary: summary,
                copiedToClipboard: true
            )
        case .uppercase:
            let out = text.uppercased()
            return PopActionExecutionResult(
                action: action,
                inputPreview: preview,
                outputText: out,
                summary: t("popactions.summary.uppercase", "대문자 변환"),
                copiedToClipboard: true
            )
        case .lowercase:
            let out = text.lowercased()
            return PopActionExecutionResult(
                action: action,
                inputPreview: preview,
                outputText: out,
                summary: t("popactions.summary.lowercase", "소문자 변환"),
                copiedToClipboard: true
            )
        case .titleCase:
            let out = text.localizedCapitalized
            return PopActionExecutionResult(
                action: action,
                inputPreview: preview,
                outputText: out,
                summary: t("popactions.summary.title_case", "타이틀 케이스 변환"),
                copiedToClipboard: true
            )
        case .stripFormatting:
            let cleaned = stripHTMLPreservingLines(text)
            return PopActionExecutionResult(
                action: action,
                inputPreview: preview,
                outputText: cleaned,
                summary: t("popactions.summary.strip_formatting", "서식 · 태그 제거"),
                copiedToClipboard: true
            )
        case .cleanURL:
            let parts = splitSurroundingWhitespace(text)
            let res = LinkRouterBroker.cleanTrackingParameters(urlString: parts.core)
            let out = parts.leading + res.cleaned + parts.trailing
            let fmt = t("popactions.summary.clean_url_fmt", "트래커 %d건 제거")
            let summary = String(format: fmt, res.stripped.count)
            return PopActionExecutionResult(
                action: action,
                inputPreview: preview,
                outputText: out,
                summary: summary,
                copiedToClipboard: true
            )
        case .wordCount:
            let words = text.split { $0.isWhitespace || $0.isNewline }.count
            let chars = text.count
            let bytes = text.utf8.count
            let fmt = t("popactions.summary.word_count_fmt", "%d자 · %d단어 · %dB")
            let out = String(format: fmt, chars, words, bytes)
            return PopActionExecutionResult(
                action: action,
                inputPreview: preview,
                outputText: out,
                summary: out,
                copiedToClipboard: false
            )
        case .speakTTS:
            return PopActionExecutionResult(
                action: action,
                inputPreview: preview,
                outputText: text,
                summary: t("popactions.summary.speak_tts", "음성 읽기 시작"),
                copiedToClipboard: false
            )
        }
    }
}
