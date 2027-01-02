import CoreGraphics
import Foundation

// MARK: - Plugin Origin & Metadata

/// Distinguishes features directly matching the measured Luma Ring table from Modiv-added plugins.
public enum ActionRingPluginOrigin: String, Sendable, Equatable, Hashable, Codable {
    case lumaEquivalent = "luma_equivalent"
    case modivAdded = "modiv_added"
}

/// Drag trigger modifier policy to avoid conflicts with Finder's Option-copy drag.
public enum ActionRingDragTriggerModifier: String, Sendable, Equatable, Hashable, CaseIterable, Codable {
    case option
    case controlOption
    case commandOption

    public func matches(flags: CGEventFlags) -> Bool {
        switch self {
        case .option:
            return flags.contains(.maskAlternate)
                && !flags.contains(.maskCommand)
                && !flags.contains(.maskControl)
        case .controlOption:
            return flags.contains(.maskControl)
                && flags.contains(.maskAlternate)
                && !flags.contains(.maskCommand)
        case .commandOption:
            return flags.contains(.maskCommand)
                && flags.contains(.maskAlternate)
                && !flags.contains(.maskControl)
        }
    }
}

/// Lightweight immutable descriptor rendered by UI layers without depending on concrete plugin types.
public struct ActionRingPluginDescriptor: Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let origin: ActionRingPluginOrigin
    public let titleKey: String
    public let fallbackTitle: String
    public let symbolName: String
    public let requiresFiles: Bool
    public let supportsUndo: Bool
    public let defaultPriority: Int

    public init(
        id: String,
        origin: ActionRingPluginOrigin,
        titleKey: String,
        fallbackTitle: String,
        symbolName: String,
        requiresFiles: Bool,
        supportsUndo: Bool,
        defaultPriority: Int
    ) {
        self.id = id
        self.origin = origin
        self.titleKey = titleKey
        self.fallbackTitle = fallbackTitle
        self.symbolName = symbolName
        self.requiresFiles = requiresFiles
        self.supportsUndo = supportsUndo
        self.defaultPriority = defaultPriority
    }

    public init(plugin: any ActionRingPlugin) {
        self.init(
            id: plugin.id,
            origin: plugin.origin,
            titleKey: plugin.titleKey,
            fallbackTitle: plugin.fallbackTitle,
            symbolName: plugin.symbolName,
            requiresFiles: plugin.requiresFiles,
            supportsUndo: plugin.supportsUndo,
            defaultPriority: plugin.defaultPriority
        )
    }
}

// MARK: - Execution & Undo Contracts

public struct ActionRingUndoMovePair: Sendable, Equatable, Hashable {
    public let from: URL
    public let to: URL

    public init(from: URL, to: URL) {
        self.from = from
        self.to = to
    }
}

public struct ActionRingUndoRecord: Sendable, Equatable {
    public let pluginID: String
    public let description: String
    /// Newly generated output files/directories that Undo should remove.
    public let createdURLs: [URL]
    /// File moves performed by the plugin; Undo moves each `to` back to `from`.
    public let movedPairs: [ActionRingUndoMovePair]
    /// Directories created during organize/move that Undo should clean up if empty.
    public let createdDirectories: [URL]
    /// CleanerAuditBroker trash batch ID for App Uninstall Undo.
    public let cleanerBatchID: String?

    public init(
        pluginID: String,
        description: String,
        createdURLs: [URL] = [],
        movedPairs: [ActionRingUndoMovePair] = [],
        createdDirectories: [URL] = [],
        cleanerBatchID: String? = nil
    ) {
        self.pluginID = pluginID
        self.description = description
        self.createdURLs = createdURLs
        self.movedPairs = movedPairs
        self.createdDirectories = createdDirectories
        self.cleanerBatchID = cleanerBatchID
    }
}

public struct ActionRingExecutionContext: Sendable {
    public let urls: [URL]
    public let dominantKind: ActionRingFileKind
    public let destinationDirectory: URL?
    public let revealInFinder: Bool
    /// Optional bridge for Starter/UI plugins to invoke app-level routers without circular module deps.
    public let uiActionHandler: (@Sendable (String, [URL]) -> ActionRingPluginResult)?

    public init(
        urls: [URL],
        dominantKind: ActionRingFileKind,
        destinationDirectory: URL? = nil,
        revealInFinder: Bool = true,
        uiActionHandler: (@Sendable (String, [URL]) -> ActionRingPluginResult)? = nil
    ) {
        self.urls = urls
        self.dominantKind = dominantKind
        self.destinationDirectory = destinationDirectory
        self.revealInFinder = revealInFinder
        self.uiActionHandler = uiActionHandler
    }
}

public struct ActionRingPluginResult: Sendable, Equatable {
    public let pluginID: String
    public let succeeded: Bool
    public let outputURLs: [URL]
    public let summary: String
    public let detail: String?
    public let undoRecord: ActionRingUndoRecord?
    public let canRevealInFinder: Bool

    public init(
        pluginID: String,
        succeeded: Bool,
        outputURLs: [URL] = [],
        summary: String,
        detail: String? = nil,
        undoRecord: ActionRingUndoRecord? = nil,
        canRevealInFinder: Bool = true
    ) {
        self.pluginID = pluginID
        self.succeeded = succeeded
        self.outputURLs = outputURLs
        self.summary = summary
        self.detail = detail
        self.undoRecord = undoRecord
        self.canRevealInFinder = canRevealInFinder
    }
}

/// Core plugin contract for all Action Ring tools.
public protocol ActionRingPlugin: Sendable {
    var id: String { get }
    var origin: ActionRingPluginOrigin { get }
    var titleKey: String { get }
    var fallbackTitle: String { get }
    var symbolName: String { get }
    var supportedKinds: Set<ActionRingFileKind> { get }
    var requiresFiles: Bool { get }
    var supportsUndo: Bool { get }
    var defaultPriority: Int { get }

    func matches(urls: [URL], dominantKind: ActionRingFileKind) -> Bool
    func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult
    func undo(record: ActionRingUndoRecord) -> Bool
}

public extension ActionRingPlugin {
    func matches(urls: [URL], dominantKind: ActionRingFileKind) -> Bool {
        if requiresFiles && urls.isEmpty {
            return false
        }
        return supportedKinds.contains(dominantKind)
    }

    func undo(record: ActionRingUndoRecord) -> Bool {
        ActionRingUndoExecutor.performDefaultUndo(record)
    }
}

// MARK: - Default Undo Executor

public enum ActionRingUndoExecutor {
    public static func performDefaultUndo(_ record: ActionRingUndoRecord) -> Bool {
        let fm = FileManager.default
        var anySuccess = false

        if let batchID = record.cleanerBatchID, !batchID.isEmpty {
            let report = CleanerAuditBroker.shared.restoreTrashBatch(batchID: batchID)
            if !report.restoredRecords.isEmpty {
                anySuccess = true
            }
        }

        // Restore moved files in reverse order
        for pair in record.movedPairs.reversed() {
            guard fm.fileExists(atPath: pair.to.path) else { continue }
            let targetDir = pair.from.deletingLastPathComponent()
            try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            if !fm.fileExists(atPath: pair.from.path) {
                if (try? fm.moveItem(at: pair.to, to: pair.from)) != nil {
                    anySuccess = true
                }
            }
        }

        // Clean up newly created directories if now empty
        for dir in record.createdDirectories.reversed() {
            if let contents = try? fm.contentsOfDirectory(atPath: dir.path), contents.isEmpty {
                try? fm.removeItem(at: dir)
            }
        }

        // Remove newly generated output files/directories
        for url in record.createdURLs.reversed() {
            guard fm.fileExists(atPath: url.path) else { continue }
            if (try? fm.removeItem(at: url)) != nil {
                anySuccess = true
            }
        }

        return anySuccess
    }
}

// MARK: - Output Naming Rules (Original Preserving, Next to Original)

public enum ActionRingOutputNaming {
    public static func outputDirectory(for inputURL: URL, override: URL?) -> URL {
        override ?? inputURL.deletingLastPathComponent()
    }

    public static func uniqueOutputURL(baseName: String, ext: String, in directory: URL) -> URL {
        let fm = FileManager.default
        let cleanExt = ext.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let firstName = cleanExt.isEmpty ? baseName : "\(baseName).\(cleanExt)"
        var candidate = directory.appendingPathComponent(firstName)
        var index = 1
        while fm.fileExists(atPath: candidate.path) {
            let nextName = cleanExt.isEmpty ? "\(baseName)_\(index)" : "\(baseName)_\(index).\(cleanExt)"
            candidate = directory.appendingPathComponent(nextName)
            index += 1
        }
        return candidate
    }

    public static func uniqueDirectoryURL(baseName: String, in directory: URL) -> URL {
        let fm = FileManager.default
        var candidate = directory.appendingPathComponent(baseName, isDirectory: true)
        var index = 1
        while fm.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(baseName)_\(index)", isDirectory: true)
            index += 1
        }
        return candidate
    }

    public static func outputURL(
        for inputURL: URL,
        suffix: String?,
        newExtension: String? = nil,
        destinationDirectory: URL? = nil
    ) -> URL {
        let dir = outputDirectory(for: inputURL, override: destinationDirectory)
        let stem = inputURL.deletingPathExtension().lastPathComponent
        let ext = newExtension ?? inputURL.pathExtension
        let baseName: String
        if let suffix, !suffix.isEmpty {
            baseName = "\(stem)_\(suffix)"
        } else {
            baseName = stem
        }
        return uniqueOutputURL(baseName: baseName, ext: ext, in: dir)
    }

    public static func fileSizeBytes(at url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }

    public static func savingsSummary(originalBytes: Int64, outputBytes: Int64) -> String? {
        guard originalBytes > 0, outputBytes > 0 else { return nil }
        if outputBytes < originalBytes {
            let pct = Int(((Double(originalBytes - outputBytes) / Double(originalBytes)) * 100.0).rounded())
            return "\(pct)% smaller"
        }
        return nil
    }
}

// MARK: - Thread-Safe Plugin Registry

public final class ActionRingPluginRegistry: @unchecked Sendable {
    public static let shared: ActionRingPluginRegistry = {
        let reg = ActionRingPluginRegistry(defaults: .standard)
        ActionRingBuiltInPlugins.registerAll(into: reg)
        return reg
    }()

    private static let disabledIDsKey = "modiv.actionRing.disabledPluginIDs"
    private static let customOrderPrefix = "modiv.actionRing.order."
    private static let dragModifierKey = "modiv.actionRing.dragTriggerModifier"

    private let lock = NSLock()
    private let defaults: UserDefaults
    private var pluginsByID: [String: any ActionRingPlugin] = [:]
    private var registrationOrder: [String] = []

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func register(_ plugin: any ActionRingPlugin) {
        lock.lock()
        defer { lock.unlock() }
        if pluginsByID[plugin.id] == nil {
            registrationOrder.append(plugin.id)
        }
        pluginsByID[plugin.id] = plugin
    }

    public func unregister(id: String) {
        lock.lock()
        defer { lock.unlock() }
        pluginsByID.removeValue(forKey: id)
        registrationOrder.removeAll { $0 == id }
    }

    public func plugin(for id: String) -> (any ActionRingPlugin)? {
        lock.lock()
        defer { lock.unlock() }
        return pluginsByID[id]
    }

    public func allPlugins() -> [any ActionRingPlugin] {
        lock.lock()
        defer { lock.unlock() }
        return registrationOrder.compactMap { pluginsByID[$0] }
    }

    public func allDescriptors() -> [ActionRingPluginDescriptor] {
        allPlugins().map(ActionRingPluginDescriptor.init(plugin:))
    }

    // MARK: - Settings (Enable / Disable / Order / Drag Trigger)

    public func isEnabled(id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let disabled = Set(defaults.stringArray(forKey: Self.disabledIDsKey) ?? [])
        return !disabled.contains(id)
    }

    public func setEnabled(_ enabled: Bool, for id: String) {
        lock.lock()
        defer { lock.unlock() }
        var disabled = Set(defaults.stringArray(forKey: Self.disabledIDsKey) ?? [])
        if enabled {
            disabled.remove(id)
        } else {
            disabled.insert(id)
        }
        defaults.set(Array(disabled).sorted(), forKey: Self.disabledIDsKey)
    }

    public func customOrder(for kind: ActionRingFileKind) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return defaults.stringArray(forKey: Self.customOrderPrefix + kind.rawValue) ?? []
    }

    public func setCustomOrder(_ ids: [String], for kind: ActionRingFileKind) {
        lock.lock()
        defer { lock.unlock() }
        defaults.set(ids, forKey: Self.customOrderPrefix + kind.rawValue)
    }

    public var dragTriggerModifier: ActionRingDragTriggerModifier {
        get {
            lock.lock()
            defer { lock.unlock() }
            guard let raw = defaults.string(forKey: Self.dragModifierKey),
                  let parsed = ActionRingDragTriggerModifier(rawValue: raw) else {
                return .option
            }
            return parsed
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            defaults.set(newValue.rawValue, forKey: Self.dragModifierKey)
        }
    }

    public func resetSettings() {
        lock.lock()
        defer { lock.unlock() }
        defaults.removeObject(forKey: Self.disabledIDsKey)
        defaults.removeObject(forKey: Self.dragModifierKey)
        for kind in ActionRingFileKind.allCases {
            defaults.removeObject(forKey: Self.customOrderPrefix + kind.rawValue)
        }
    }

    // MARK: - Resolution & Execution

    public func resolvePlugins(
        for urls: [URL],
        dominantKind: ActionRingFileKind,
        maxSlices: Int = 8
    ) -> [any ActionRingPlugin] {
        lock.lock()
        let disabled = Set(defaults.stringArray(forKey: Self.disabledIDsKey) ?? [])
        let order = defaults.stringArray(forKey: Self.customOrderPrefix + dominantKind.rawValue) ?? []
        let candidates = registrationOrder.compactMap { pluginsByID[$0] }
        lock.unlock()

        let orderIndex = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })

        let matched = candidates.filter { plugin in
            !disabled.contains(plugin.id) && plugin.matches(urls: urls, dominantKind: dominantKind)
        }

        let sorted = matched.sorted { lhs, rhs in
            let lo = orderIndex[lhs.id]
            let ro = orderIndex[rhs.id]
            switch (lo, ro) {
            case let (l?, r?):
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                if lhs.defaultPriority != rhs.defaultPriority {
                    return lhs.defaultPriority < rhs.defaultPriority
                }
                return lhs.id < rhs.id
            }
        }

        guard maxSlices > 0 else { return sorted }
        return Array(sorted.prefix(maxSlices))
    }

    public func execute(
        pluginID: String,
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void = { _, _ in }
    ) -> ActionRingPluginResult {
        guard let plugin = plugin(for: pluginID) else {
            return ActionRingPluginResult(
                pluginID: pluginID,
                succeeded: false,
                summary: "Unknown plugin: \(pluginID)",
                canRevealInFinder: false
            )
        }
        return plugin.execute(context: context, progress: progress)
    }

    public func undo(record: ActionRingUndoRecord) -> Bool {
        if let plugin = plugin(for: record.pluginID) {
            return plugin.undo(record: record)
        }
        return ActionRingUndoExecutor.performDefaultUndo(record)
    }
}
