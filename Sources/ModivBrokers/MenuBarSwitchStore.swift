// Design inspired by Cloche (https://github.com/Khizarshah01/cloche, MIT License)
// for macOS 27 trackedApplications binary plist layout and bundle-deletion recovery concepts.
// Newly designed and implemented for Modiv with strict write-ahead rollback, fd leak prevention,
// and permanent exclusion of Apple system items.

import CoreFoundation
import Darwin
import Foundation

// MARK: - Policy Constants

public enum MenuBarSwitchPolicy {
    /// Native macOS 27 menu bar switch control is disabled by default until explicit user opt-in.
    public static let defaultEnabled: Bool = false

    /// Apple-owned bundle identifiers are permanently excluded from switch modification.
    public static let excludedBundleIDPrefix: String = "com.apple."

    /// Returns true when the current macOS version supports native ControlCenter menu bar switches.
    public static var isSupportedOSVersion: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    }

    /// Returns true when a bundle identifier must never be modified or mended by Modiv.
    public static func isProtectedBundleID(
        _ bundleID: String,
        selfBundleID: String? = Bundle.main.bundleIdentifier
    ) -> Bool {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if trimmed.lowercased().hasPrefix(excludedBundleIDPrefix) {
            return true
        }
        if let selfBundleID, !selfBundleID.isEmpty, trimmed == selfBundleID {
            return true
        }
        return false
    }
}

// MARK: - Binary Plist Switch Document

/// Immutable parser, inspector, and serializer for macOS 27 `group.com.apple.controlcenter.plist`
/// `trackedApplications` binary plist payloads.
public struct MenuBarSwitchDocument: @unchecked Sendable {
    public struct Entry: Equatable, Sendable {
        public let owner: String
        public let isAllowed: Bool
        public let coveredBundleIDs: Set<String>
        public let hasExplicitOwnerLocation: Bool

        public init(
            owner: String,
            isAllowed: Bool,
            coveredBundleIDs: Set<String>,
            hasExplicitOwnerLocation: Bool = true
        ) {
            self.owner = owner
            self.isAllowed = isAllowed
            self.coveredBundleIDs = coveredBundleIDs.union([owner])
            self.hasExplicitOwnerLocation = hasExplicitOwnerLocation
        }
    }

    private let rawList: [Any]
    public let entries: [Entry]
    public let duplicateOwners: Set<String>
    public let skippedMalformedCount: Int

    public init?(data: Data) {
        guard let list = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [Any],
              list.count.isMultiple(of: 2)
        else {
            return nil
        }

        var parsedEntries: [Entry] = []
        var seenOwners: Set<String> = []
        var duplicates: Set<String> = []
        var malformedCount = 0

        for index in stride(from: 0, to: list.count, by: 2) {
            guard let owner = Self.extractBundleID(from: list[index]) else {
                // Non-bundle-keyed entries are preserved verbatim in rawList.
                continue
            }
            guard let valueDict = list[index + 1] as? [String: Any],
                  let flag = valueDict["isAllowed"] as? NSNumber,
                  CFGetTypeID(flag) == CFBooleanGetTypeID()
            else {
                malformedCount += 1
                continue
            }

            if seenOwners.contains(owner) {
                duplicates.insert(owner)
                continue
            }
            seenOwners.insert(owner)

            let rawLocations = valueDict["menuItemLocations"] as? [Any] ?? []
            let locationBundleIDs = rawLocations.compactMap(Self.extractBundleID(from:))
            let hasExplicitOwner = locationBundleIDs.contains(owner)
            let covered = Set(locationBundleIDs).union([owner])

            parsedEntries.append(
                Entry(
                    owner: owner,
                    isAllowed: flag.boolValue,
                    coveredBundleIDs: covered,
                    hasExplicitOwnerLocation: hasExplicitOwner
                )
            )
        }

        self.rawList = list
        self.entries = parsedEntries
        self.duplicateOwners = duplicates
        self.skippedMalformedCount = malformedCount
    }

    /// Resolves the canonical switch owner for `bundleID`.
    /// Returns `nil` if multiple distinct owners cover `bundleID` (ambiguity defense).
    public func owner(of bundleID: String) -> String? {
        if entries.contains(where: { $0.owner == bundleID }) {
            return bundleID
        }
        let matches = entries.filter { $0.coveredBundleIDs.contains(bundleID) }
        return matches.count == 1 ? matches[0].owner : nil
    }

    /// Returns the parsed entry for `bundleID` if resolvable unambiguously.
    public func entry(for bundleID: String) -> Entry? {
        guard let resolvedOwner = owner(of: bundleID) else { return nil }
        return entries.first(where: { $0.owner == resolvedOwner })
    }

    /// Returns true if the app's switch is currently off and NOT managed by Modiv's ledger.
    public func isUserHidden(_ bundleID: String, managedOwners: Set<String>) -> Bool {
        guard let resolvedOwner = owner(of: bundleID),
              let entry = entries.first(where: { $0.owner == resolvedOwner })
        else {
            return false
        }
        return !entry.isAllowed && !managedOwners.contains(resolvedOwner)
    }

    /// Produces a binary plist with updated `isAllowed` flags for the specified owners.
    /// Non-Boolean entries and unrelated keys are preserved untouched.
    public func setting(_ changes: [String: Bool]) -> Data? {
        var updated = rawList
        for index in stride(from: 0, to: updated.count, by: 2) {
            guard let owner = Self.extractBundleID(from: updated[index]),
                  let newAllowed = changes[owner],
                  var valueDict = updated[index + 1] as? [String: Any],
                  let existingFlag = valueDict["isAllowed"] as? NSNumber,
                  CFGetTypeID(existingFlag) == CFBooleanGetTypeID()
            else {
                continue
            }
            valueDict["isAllowed"] = newAllowed
            updated[index + 1] = valueDict
        }
        return try? PropertyListSerialization.data(fromPropertyList: updated, format: .binary, options: 0)
    }

    /// Appends the owner's own bundle location into `menuItemLocations` when macOS tied the
    /// switch only to a stray copy (e.g. a build artifact). Existing locations are never removed.
    /// Returns `nil` if no mend is needed, the bundle is protected, or the entry is absent.
    public func mending(bundleID: String) -> Data? {
        guard !MenuBarSwitchPolicy.isProtectedBundleID(bundleID, selfBundleID: nil) else {
            return nil
        }
        var updated = rawList
        for index in stride(from: 0, to: updated.count, by: 2) {
            guard Self.extractBundleID(from: updated[index]) == bundleID,
                  var valueDict = updated[index + 1] as? [String: Any],
                  let existingFlag = valueDict["isAllowed"] as? NSNumber,
                  CFGetTypeID(existingFlag) == CFBooleanGetTypeID()
            else {
                continue
            }
            let existingLocations = valueDict["menuItemLocations"] as? [Any] ?? []
            if existingLocations.contains(where: { Self.extractBundleID(from: $0) == bundleID }) {
                return nil
            }
            let ownerLocation: [String: Any] = ["bundle": ["_0": bundleID]]
            valueDict["menuItemLocations"] = existingLocations + [ownerLocation]
            updated[index + 1] = valueDict
            return try? PropertyListSerialization.data(fromPropertyList: updated, format: .binary, options: 0)
        }
        return nil
    }

    /// Encodes a list of entries (and optional raw pairs) into a binary plist suitable for testing
    /// or constructing synthetic switch payloads.
    public static func encode(
        entries: [Entry],
        extraRawPairs: [(Any, Any)] = []
    ) -> Data? {
        var list: [Any] = []
        list.reserveCapacity((entries.count + extraRawPairs.count) * 2)

        for entry in entries {
            let keyDict: [String: Any] = ["bundle": ["_0": entry.owner]]
            var locationIDs = entry.coveredBundleIDs
            if !entry.hasExplicitOwnerLocation {
                locationIDs.remove(entry.owner)
            }
            let locations: [[String: Any]] = locationIDs.sorted().map { ["bundle": ["_0": $0]] }
            let valueDict: [String: Any] = [
                "isAllowed": entry.isAllowed,
                "location": keyDict,
                "menuItemLocations": locations
            ]
            list.append(keyDict)
            list.append(valueDict)
        }

        for (rawKey, rawValue) in extraRawPairs {
            list.append(rawKey)
            list.append(rawValue)
        }

        return try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
    }

    private static func extractBundleID(from value: Any) -> String? {
        guard let dict = value as? [String: Any],
              dict.count == 1,
              let bundleDict = dict["bundle"] as? [String: Any],
              let bundleID = bundleDict["_0"] as? String,
              !bundleID.isEmpty
        else {
            return nil
        }
        return bundleID
    }
}

// MARK: - Switch Backend Protocol & Implementations

public enum MenuBarSwitchBackendError: Error, Equatable, Sendable {
    case unauthorized
    case unreadable
    case serializationFailed
    case writeFailed
    case verificationMismatch(expected: [String: Bool])
    case invalidBookmarkPath(actual: String, expected: String)
}

public protocol MenuBarSwitchBackend: AnyObject, Sendable {
    func readDocument() throws -> MenuBarSwitchDocument
    func writeDocumentData(_ data: Data) throws
    func isAvailable() -> Bool
}

/// Production backend accessing `group.com.apple.controlcenter.plist` via CFPreferences
/// with strict Security-Scoped Bookmark path verification and guaranteed resource release.
public final class ControlCenterPreferencesBackend: MenuBarSwitchBackend, @unchecked Sendable {
    public static let trackedApplicationsKey: String = "trackedApplications"

    public static var defaultPreferencesFolderURL: URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent(
                "Library/Group Containers/group.com.apple.controlcenter/Library/Preferences",
                isDirectory: true
            )
    }

    private let preferencesFolderURL: URL
    private let plistDomain: String
    private let lock = NSLock()
    private var scopedFolderURL: URL?

    public init(preferencesFolderURL: URL = ControlCenterPreferencesBackend.defaultPreferencesFolderURL) {
        self.preferencesFolderURL = preferencesFolderURL
        self.plistDomain = preferencesFolderURL
            .appendingPathComponent("group.com.apple.controlcenter.plist")
            .deletingPathExtension()
            .path
    }

    deinit {
        releaseSecurityScopedAccess()
    }

    /// Compares two directory URLs after resolving symlinks and standardizing paths.
    public static func isMatchingPreferencesFolder(
        _ candidate: URL,
        expected: URL = ControlCenterPreferencesBackend.defaultPreferencesFolderURL
    ) -> Bool {
        let candidatePath = candidate.resolvingSymlinksInPath().standardizedFileURL.path
        let expectedPath = expected.resolvingSymlinksInPath().standardizedFileURL.path
        return candidatePath == expectedPath
    }

    /// Resolves and activates a security-scoped bookmark for the ControlCenter Preferences folder.
    /// Returns refreshed bookmark data if the bookmark was stale, or `nil` if still fresh.
    @discardableResult
    public func activateBookmark(_ bookmarkData: Data) throws -> Data? {
        var isStale = false
        let resolvedURL: URL
        do {
            resolvedURL = try URL(
                resolvingBookmarkData: bookmarkData,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
        } catch {
            throw MenuBarSwitchBackendError.unauthorized
        }

        let actualPath = resolvedURL.resolvingSymlinksInPath().standardizedFileURL.path
        let expectedPath = preferencesFolderURL.resolvingSymlinksInPath().standardizedFileURL.path
        guard actualPath == expectedPath else {
            throw MenuBarSwitchBackendError.invalidBookmarkPath(actual: actualPath, expected: expectedPath)
        }

        guard resolvedURL.startAccessingSecurityScopedResource() else {
            throw MenuBarSwitchBackendError.unauthorized
        }

        lock.lock()
        let previousURL = scopedFolderURL
        scopedFolderURL = resolvedURL
        lock.unlock()

        if let previousURL, previousURL != resolvedURL {
            previousURL.stopAccessingSecurityScopedResource()
        }

        if isStale {
            return try? resolvedURL.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        }
        return nil
    }

    /// Stops accessing any active security-scoped folder resource.
    public func releaseSecurityScopedAccess() {
        lock.lock()
        let activeURL = scopedFolderURL
        scopedFolderURL = nil
        lock.unlock()

        activeURL?.stopAccessingSecurityScopedResource()
    }

    public var hasActiveSecurityScope: Bool {
        lock.lock()
        defer { lock.unlock() }
        return scopedFolderURL != nil
    }

    public func isAvailable() -> Bool {
        guard MenuBarSwitchPolicy.isSupportedOSVersion, hasActiveSecurityScope else {
            return false
        }
        return (try? readDocument()) != nil
    }

    public func readDocument() throws -> MenuBarSwitchDocument {
        let domain = plistDomain as CFString
        let key = Self.trackedApplicationsKey as CFString
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
              let rawData = CFPreferencesCopyValue(
                  key,
                  domain,
                  kCFPreferencesCurrentUser,
                  kCFPreferencesAnyHost
              ) as? Data,
              let document = MenuBarSwitchDocument(data: rawData)
        else {
            throw MenuBarSwitchBackendError.unreadable
        }
        return document
    }

    public func writeDocumentData(_ data: Data) throws {
        let domain = plistDomain as CFString
        let key = Self.trackedApplicationsKey as CFString
        CFPreferencesSetValue(key, data as CFData, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw MenuBarSwitchBackendError.writeFailed
        }
    }
}

/// Thread-safe in-memory backend for deterministic unit and recovery testing without touching system files.
public final class InMemoryMenuBarSwitchBackend: MenuBarSwitchBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var documentData: Data?
    private var availableFlag: Bool
    private var failAllWritesFlag: Bool = false
    private var failNextWritesRemaining: Int = 0
    private var readCounter: Int = 0
    private var writeCounter: Int = 0

    public init(documentData: Data?, available: Bool = true) {
        self.documentData = documentData
        self.availableFlag = available
    }

    public convenience init(
        entries: [MenuBarSwitchDocument.Entry],
        extraRawPairs: [(Any, Any)] = [],
        available: Bool = true
    ) {
        let data = MenuBarSwitchDocument.encode(entries: entries, extraRawPairs: extraRawPairs)
        self.init(documentData: data, available: available)
    }

    public var readCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return readCounter
    }

    public var writeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return writeCounter
    }

    public func setFailAllWrites(_ shouldFail: Bool) {
        lock.lock()
        failAllWritesFlag = shouldFail
        lock.unlock()
    }

    public func failNextWrites(_ count: Int) {
        lock.lock()
        failNextWritesRemaining = max(0, count)
        lock.unlock()
    }

    public func currentDocument() -> MenuBarSwitchDocument? {
        lock.lock()
        let data = documentData
        lock.unlock()
        guard let data else { return nil }
        return MenuBarSwitchDocument(data: data)
    }

    public func isAvailable() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return availableFlag && documentData != nil
    }

    public func readDocument() throws -> MenuBarSwitchDocument {
        lock.lock()
        readCounter += 1
        let data = documentData
        lock.unlock()

        guard let data, let doc = MenuBarSwitchDocument(data: data) else {
            throw MenuBarSwitchBackendError.unreadable
        }
        return doc
    }

    public func writeDocumentData(_ data: Data) throws {
        lock.lock()
        writeCounter += 1
        if failAllWritesFlag {
            lock.unlock()
            throw MenuBarSwitchBackendError.writeFailed
        }
        if failNextWritesRemaining > 0 {
            failNextWritesRemaining -= 1
            lock.unlock()
            throw MenuBarSwitchBackendError.writeFailed
        }
        documentData = data
        lock.unlock()
    }
}

// MARK: - Write-Ahead Ledger Store

public struct MenuBarLedgerSnapshot: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let updatedAt: Date
    public let managedOwners: [String]

    public init(schemaVersion: Int = 1, updatedAt: Date = Date(), managedOwners: [String]) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.managedOwners = managedOwners.sorted()
    }
}

public protocol MenuBarLedgerStore: AnyObject, Sendable {
    func loadManagedOwners() throws -> Set<String>
    func saveManagedOwners(_ owners: Set<String>) throws
    func clear() throws
}

/// Atomic JSON file-backed write-ahead ledger for crash and force-quit recovery.
public final class FileMenuBarLedgerStore: MenuBarLedgerStore, @unchecked Sendable {
    public let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func loadManagedOwners() throws -> Set<String> {
        lock.lock()
        defer { lock.unlock() }

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let snapshot = try decoder.decode(MenuBarLedgerSnapshot.self, from: data)
        return Set(snapshot.managedOwners)
    }

    public func saveManagedOwners(_ owners: Set<String>) throws {
        lock.lock()
        defer { lock.unlock() }

        let fm = FileManager.default
        if owners.isEmpty {
            if fm.fileExists(atPath: fileURL.path) {
                try fm.removeItem(at: fileURL)
            }
            return
        }

        let directory = fileURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let snapshot = MenuBarLedgerSnapshot(managedOwners: Array(owners))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        try data.write(to: fileURL, options: .atomic)
    }

    public func clear() throws {
        try saveManagedOwners([])
    }
}

/// Thread-safe in-memory ledger store for fast unit tests.
public final class InMemoryMenuBarLedgerStore: MenuBarLedgerStore, @unchecked Sendable {
    private let lock = NSLock()
    private var owners: Set<String>

    public init(initialOwners: Set<String> = []) {
        self.owners = initialOwners
    }

    public func loadManagedOwners() throws -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return owners
    }

    public func saveManagedOwners(_ owners: Set<String>) throws {
        lock.lock()
        self.owners = owners
        lock.unlock()
    }

    public func clear() throws {
        lock.lock()
        owners.removeAll()
        lock.unlock()
    }
}

// MARK: - Switch Controller Results

public struct RestoreResult: Equatable, Sendable {
    public let succeeded: Bool
    public let restoredOwners: Set<String>
    public let remainingLedgerOwners: Set<String>
    public let errorDescription: String?

    public init(
        succeeded: Bool,
        restoredOwners: Set<String>,
        remainingLedgerOwners: Set<String>,
        errorDescription: String? = nil
    ) {
        self.succeeded = succeeded
        self.restoredOwners = restoredOwners
        self.remainingLedgerOwners = remainingLedgerOwners
        self.errorDescription = errorDescription
    }
}

public struct SwitchSyncResult: Equatable, Sendable {
    public let succeeded: Bool
    public let hiddenOwners: Set<String>
    public let restoredOwners: Set<String>
    public let mendedOwners: Set<String>
    public let ledgerOwners: Set<String>
    public let errorDescription: String?

    public init(
        succeeded: Bool,
        hiddenOwners: Set<String>,
        restoredOwners: Set<String>,
        mendedOwners: Set<String> = [],
        ledgerOwners: Set<String>,
        errorDescription: String? = nil
    ) {
        self.succeeded = succeeded
        self.hiddenOwners = hiddenOwners
        self.restoredOwners = restoredOwners
        self.mendedOwners = mendedOwners
        self.ledgerOwners = ledgerOwners
        self.errorDescription = errorDescription
    }
}

// MARK: - Switch Controller (Write-Ahead Ledger + Rollback + Recovery)

/// Coordinates menu bar switch hiding, temporary lending, stray-copy mending,
/// write-ahead ledger durability, and crash/restart/deletion recovery.
public final class MenuBarSwitchController: @unchecked Sendable {
    private let backend: any MenuBarSwitchBackend
    private let ledgerStore: any MenuBarLedgerStore
    private let selfBundleID: String
    private let lock = NSLock()
    private var cachedManagedOwners: Set<String>

    public init(
        backend: any MenuBarSwitchBackend,
        ledgerStore: any MenuBarLedgerStore,
        selfBundleID: String = Bundle.main.bundleIdentifier ?? ""
    ) {
        self.backend = backend
        self.ledgerStore = ledgerStore
        self.selfBundleID = selfBundleID
        self.cachedManagedOwners = (try? ledgerStore.loadManagedOwners()) ?? []
    }

    public var managedOwners: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return cachedManagedOwners
    }

    /// Returns true when the given bundle ID is hidden by the user in System Settings rather than Modiv.
    public func isUserHidden(_ bundleID: String) -> Bool {
        guard let doc = try? backend.readDocument() else { return false }
        return doc.isUserHidden(bundleID, managedOwners: managedOwners)
    }

    /// Synchronizes hidden menu bar switches to match `bundleIDs` minus `keeping`.
    /// Persists the write-ahead ledger before writing to the backend and rolls back on write failure.
    @discardableResult
    public func hide(
        bundleIDs: Set<String>,
        keeping: Set<String> = []
    ) -> SwitchSyncResult {
        lock.lock()
        defer { lock.unlock() }

        let previousLedger = (try? ledgerStore.loadManagedOwners()) ?? cachedManagedOwners
        cachedManagedOwners = previousLedger

        let doc: MenuBarSwitchDocument
        do {
            doc = try backend.readDocument()
        } catch {
            return SwitchSyncResult(
                succeeded: false,
                hiddenOwners: [],
                restoredOwners: [],
                ledgerOwners: previousLedger,
                errorDescription: String(describing: error)
            )
        }

        let keepingOwners = Set(keeping.compactMap(doc.owner(of:)))
        let candidateOwners = Set(bundleIDs.compactMap(doc.owner(of:)))
            .subtracting(keepingOwners)
            .filter { !MenuBarSwitchPolicy.isProtectedBundleID($0, selfBundleID: selfBundleID) }

        let currentState = Dictionary(uniqueKeysWithValues: doc.entries.map { ($0.owner, $0.isAllowed) })

        var changes: [String: Bool] = [:]
        for owner in candidateOwners where currentState[owner] == true {
            changes[owner] = false
        }
        for owner in previousLedger.subtracting(candidateOwners) where currentState[owner] == false {
            changes[owner] = true
        }

        let newlyHidden = Set(changes.filter { !$0.value }.keys)
        let restored = Set(changes.filter { $0.value }.keys)

        // Write-Ahead Ledger: record newly hidden owners before mutating system preferences.
        let writeAheadLedger = previousLedger.union(newlyHidden)
        if writeAheadLedger != previousLedger {
            do {
                try ledgerStore.saveManagedOwners(writeAheadLedger)
                cachedManagedOwners = writeAheadLedger
            } catch {
                return SwitchSyncResult(
                    succeeded: false,
                    hiddenOwners: [],
                    restoredOwners: [],
                    ledgerOwners: previousLedger,
                    errorDescription: String(describing: error)
                )
            }
        }

        if !changes.isEmpty {
            guard let updatedData = doc.setting(changes) else {
                rollbackLedgerLocked(to: previousLedger)
                return SwitchSyncResult(
                    succeeded: false,
                    hiddenOwners: [],
                    restoredOwners: [],
                    ledgerOwners: previousLedger,
                    errorDescription: String(describing: MenuBarSwitchBackendError.serializationFailed)
                )
            }

            do {
                try backend.writeDocumentData(updatedData)
                let verifiedDoc = try backend.readDocument()
                let verifiedState = Dictionary(uniqueKeysWithValues: verifiedDoc.entries.map { ($0.owner, $0.isAllowed) })
                let allMatched = changes.allSatisfy { owner, expected in
                    verifiedState[owner] == expected
                }
                guard allMatched else {
                    rollbackLedgerLocked(to: previousLedger)
                    return SwitchSyncResult(
                        succeeded: false,
                        hiddenOwners: [],
                        restoredOwners: [],
                        ledgerOwners: previousLedger,
                        errorDescription: String(describing: MenuBarSwitchBackendError.verificationMismatch(expected: changes))
                    )
                }
            } catch {
                // Roll back write-ahead ledger on backend failure so no ghost entries remain.
                rollbackLedgerLocked(to: previousLedger)
                return SwitchSyncResult(
                    succeeded: false,
                    hiddenOwners: [],
                    restoredOwners: [],
                    ledgerOwners: previousLedger,
                    errorDescription: String(describing: error)
                )
            }
        }

        // Retain owners still desired hidden (that we actually manage) plus any temporarily absent from plist.
        let finalLedger = writeAheadLedger.filter { owner in
            candidateOwners.contains(owner) || currentState[owner] == nil
        }

        do {
            try ledgerStore.saveManagedOwners(finalLedger)
            cachedManagedOwners = finalLedger
        } catch {
            return SwitchSyncResult(
                succeeded: false,
                hiddenOwners: newlyHidden,
                restoredOwners: restored,
                ledgerOwners: cachedManagedOwners,
                errorDescription: String(describing: error)
            )
        }

        return SwitchSyncResult(
            succeeded: true,
            hiddenOwners: newlyHidden,
            restoredOwners: restored,
            ledgerOwners: finalLedger
        )
    }

    /// Temporarily shows (`visible: true`) or re-hides (`visible: false`) a single managed app
    /// without removing it from the write-ahead ledger.
    @discardableResult
    public func lend(bundleID: String, visible: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard !MenuBarSwitchPolicy.isProtectedBundleID(bundleID, selfBundleID: selfBundleID) else {
            return false
        }

        let currentLedger = (try? ledgerStore.loadManagedOwners()) ?? cachedManagedOwners
        cachedManagedOwners = currentLedger

        guard let doc = try? backend.readDocument(),
              let owner = doc.owner(of: bundleID),
              currentLedger.contains(owner),
              let updatedData = doc.setting([owner: visible])
        else {
            return false
        }

        do {
            try backend.writeDocumentData(updatedData)
            let verifiedDoc = try backend.readDocument()
            return verifiedDoc.entry(for: owner)?.isAllowed == visible
        } catch {
            return false
        }
    }

    /// Mends a managed app's switch entry so `menuItemLocations` explicitly includes the app itself.
    @discardableResult
    public func mend(bundleID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return mendLocked(bundleID: bundleID)
    }

    /// Restores every switch currently recorded in the write-ahead ledger back to `isAllowed = true`.
    /// User-hidden switches outside the ledger are never modified.
    @discardableResult
    public func restoreAll() -> RestoreResult {
        lock.lock()
        defer { lock.unlock() }

        let previousLedger = (try? ledgerStore.loadManagedOwners()) ?? cachedManagedOwners
        cachedManagedOwners = previousLedger

        if previousLedger.isEmpty {
            return RestoreResult(
                succeeded: true,
                restoredOwners: [],
                remainingLedgerOwners: []
            )
        }

        let doc: MenuBarSwitchDocument
        do {
            doc = try backend.readDocument()
        } catch {
            return RestoreResult(
                succeeded: false,
                restoredOwners: [],
                remainingLedgerOwners: previousLedger,
                errorDescription: String(describing: error)
            )
        }

        let currentState = Dictionary(uniqueKeysWithValues: doc.entries.map { ($0.owner, $0.isAllowed) })
        var changes: [String: Bool] = [:]
        for owner in previousLedger where currentState[owner] == false {
            changes[owner] = true
        }

        if !changes.isEmpty {
            guard let updatedData = doc.setting(changes) else {
                return RestoreResult(
                    succeeded: false,
                    restoredOwners: [],
                    remainingLedgerOwners: previousLedger,
                    errorDescription: String(describing: MenuBarSwitchBackendError.serializationFailed)
                )
            }

            do {
                try backend.writeDocumentData(updatedData)
                let verifiedDoc = try backend.readDocument()
                let verifiedState = Dictionary(uniqueKeysWithValues: verifiedDoc.entries.map { ($0.owner, $0.isAllowed) })
                let allRestored = changes.keys.allSatisfy { verifiedState[$0] == true }
                guard allRestored else {
                    return RestoreResult(
                        succeeded: false,
                        restoredOwners: [],
                        remainingLedgerOwners: previousLedger,
                        errorDescription: String(describing: MenuBarSwitchBackendError.verificationMismatch(expected: changes))
                    )
                }
            } catch {
                return RestoreResult(
                    succeeded: false,
                    restoredOwners: [],
                    remainingLedgerOwners: previousLedger,
                    errorDescription: String(describing: error)
                )
            }
        }

        let remainingLedger = previousLedger.filter { currentState[$0] == nil }
        do {
            if remainingLedger.isEmpty {
                try ledgerStore.clear()
            } else {
                try ledgerStore.saveManagedOwners(remainingLedger)
            }
            cachedManagedOwners = remainingLedger
        } catch {
            return RestoreResult(
                succeeded: false,
                restoredOwners: Set(changes.keys),
                remainingLedgerOwners: cachedManagedOwners,
                errorDescription: String(describing: error)
            )
        }

        return RestoreResult(
            succeeded: true,
            restoredOwners: Set(changes.keys),
            remainingLedgerOwners: remainingLedger
        )
    }

    /// Reconciles switch state on app launch, restart, upgrade, or wake.
    /// - When `desiredEnabled` is `false`: restores any leftover ledger entries from a prior crash/force-quit.
    /// - When `desiredEnabled` is `true`: applies hiding for `bundleIDsToHide` (or all non-kept entries when nil)
    ///   and mends stray-copy locations on managed entries.
    @discardableResult
    public func reconcileOnLaunch(
        desiredEnabled: Bool,
        bundleIDsToHide: Set<String>? = nil,
        keeping: Set<String> = [],
        mendManagedOwners: Bool = true
    ) -> SwitchSyncResult {
        if !desiredEnabled {
            let restore = restoreAll()
            return SwitchSyncResult(
                succeeded: restore.succeeded,
                hiddenOwners: [],
                restoredOwners: restore.restoredOwners,
                mendedOwners: [],
                ledgerOwners: restore.remainingLedgerOwners,
                errorDescription: restore.errorDescription
            )
        }

        let targets: Set<String>
        if let explicitTargets = bundleIDsToHide {
            targets = explicitTargets
        } else {
            do {
                let doc = try backend.readDocument()
                targets = Set(doc.entries.map(\.owner))
            } catch {
                return SwitchSyncResult(
                    succeeded: false,
                    hiddenOwners: [],
                    restoredOwners: [],
                    mendedOwners: [],
                    ledgerOwners: managedOwners,
                    errorDescription: String(describing: error)
                )
            }
        }

        let syncResult = hide(bundleIDs: targets, keeping: keeping)
        guard syncResult.succeeded else {
            return syncResult
        }

        var mended: Set<String> = []
        if mendManagedOwners {
            lock.lock()
            for owner in syncResult.ledgerOwners {
                if mendLocked(bundleID: owner) {
                    mended.insert(owner)
                }
            }
            lock.unlock()
        }

        return SwitchSyncResult(
            succeeded: true,
            hiddenOwners: syncResult.hiddenOwners,
            restoredOwners: syncResult.restoredOwners,
            mendedOwners: mended,
            ledgerOwners: syncResult.ledgerOwners
        )
    }

    /// Creates a `BundleDeletionWatcher` wired to automatically invoke `restoreAll()` if the
    /// app bundle is deleted or moved into a Trash directory while running.
    public func makeBundleDeletionWatcher(
        bundleURL: URL = Bundle.main.bundleURL,
        settleDelay: TimeInterval = 0.25,
        onFileDescriptorClosed: (@Sendable () -> Void)? = nil,
        onRestored: (@Sendable (RestoreResult) -> Void)? = nil
    ) -> BundleDeletionWatcher {
        BundleDeletionWatcher(
            bundleURL: bundleURL,
            settleDelay: settleDelay,
            onFileDescriptorClosed: onFileDescriptorClosed
        ) { [weak self] in
            guard let self else { return }
            let result = self.restoreAll()
            onRestored?(result)
        }
    }

    // MARK: - Private Locked Helpers

    private func rollbackLedgerLocked(to previousLedger: Set<String>) {
        if previousLedger.isEmpty {
            try? ledgerStore.clear()
        } else {
            try? ledgerStore.saveManagedOwners(previousLedger)
        }
        cachedManagedOwners = previousLedger
    }

    private func mendLocked(bundleID: String) -> Bool {
        guard !MenuBarSwitchPolicy.isProtectedBundleID(bundleID, selfBundleID: selfBundleID),
              cachedManagedOwners.contains(bundleID),
              let doc = try? backend.readDocument(),
              doc.owner(of: bundleID) == bundleID,
              let mendedData = doc.mending(bundleID: bundleID)
        else {
            return false
        }

        do {
            try backend.writeDocumentData(mendedData)
            let verifiedDoc = try backend.readDocument()
            return verifiedDoc.entry(for: bundleID)?.hasExplicitOwnerLocation == true
        } catch {
            return false
        }
    }
}

// MARK: - Bundle Deletion / Trash Watcher

/// Monitors the running application bundle using `O_EVTONLY` + `DispatchSourceFileSystemObject`
/// and triggers recovery if the bundle is deleted or moved into Trash.
/// Guarantees `close(fd)` in the cancel handler and explicit `cancel()` on `stop()` and `deinit`.
public final class BundleDeletionWatcher: @unchecked Sendable {
    private let lock = NSLock()
    private let queue: DispatchQueue
    private let settleDelay: TimeInterval
    private let onBundleRemoved: @Sendable () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var activeFD: Int32 = -1
    private var isStopped: Bool = false
    private var hasTriggered: Bool = false

    public init(
        bundleURL: URL = Bundle.main.bundleURL,
        queue: DispatchQueue = DispatchQueue(label: "com.modiv.menubar.bundle-deletion-watcher"),
        settleDelay: TimeInterval = 0.25,
        onFileDescriptorClosed: (@Sendable () -> Void)? = nil,
        onBundleRemoved: @escaping @Sendable () -> Void
    ) {
        self.queue = queue
        self.settleDelay = max(0, settleDelay)
        self.onBundleRemoved = onBundleRemoved

        let fd = open(bundleURL.path, O_EVTONLY)
        guard fd >= 0 else {
            return
        }

        let fileSource = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.rename, .delete, .link],
            queue: queue
        )

        self.activeFD = fd
        self.source = fileSource

        fileSource.setCancelHandler { [weak self] in
            close(fd)
            if let self {
                self.lock.lock()
                if self.activeFD == fd {
                    self.activeFD = -1
                }
                self.lock.unlock()
            }
            onFileDescriptorClosed?()
        }

        fileSource.setEventHandler { [weak self] in
            self?.scheduleEvaluation(for: fd)
        }

        fileSource.resume()
    }

    deinit {
        stop()
    }

    public var isWatching: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !isStopped && source != nil
    }

    public var hasOpenFileDescriptor: Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeFD >= 0
    }

    /// Explicitly cancels the dispatch source, causing the cancel handler to close the file descriptor.
    public func stop() {
        lock.lock()
        guard !isStopped else {
            lock.unlock()
            return
        }
        isStopped = true
        let existingSource = source
        source = nil
        lock.unlock()

        existingSource?.cancel()
    }

    /// Resolves the current filesystem path of an open `O_EVTONLY` descriptor via `fcntl(F_GETPATH)`.
    public static func currentPath(forFileDescriptor fd: Int32) -> String? {
        guard fd >= 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &buffer) == 0 else { return nil }
        return String(cString: buffer)
    }

    /// Returns true when the bundle path no longer exists on disk or has moved into Trash.
    public static func isRemovedOrTrashedPath(_ path: String?) -> Bool {
        guard let path, !path.isEmpty else { return true }
        if !FileManager.default.fileExists(atPath: path) {
            return true
        }
        return path.contains("/.Trash/") || path.contains("/.Trashes/")
    }

    private func scheduleEvaluation(for fd: Int32) {
        queue.asyncAfter(deadline: .now() + settleDelay) { [weak self] in
            guard let self else { return }

            self.lock.lock()
            let canInspect = !self.isStopped && !self.hasTriggered && self.activeFD == fd
            self.lock.unlock()
            guard canInspect else { return }

            let resolvedPath = Self.currentPath(forFileDescriptor: fd)
            guard Self.isRemovedOrTrashedPath(resolvedPath) else { return }

            self.lock.lock()
            guard !self.isStopped, !self.hasTriggered else {
                self.lock.unlock()
                return
            }
            self.hasTriggered = true
            self.lock.unlock()

            self.onBundleRemoved()
        }
    }
}
