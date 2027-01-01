import AppKit
import Darwin
import Foundation
import Network
import Quartz
import UniformTypeIdentifiers

// MARK: - Data Models

public enum ShelfItemKind: String, Codable, Sendable, CaseIterable {
    case file
    case url
    case text
    case image
}

/// 참조 전용 파일·URL·텍스트 선반 항목 (원본 파일 중복 복사 0 — SSD 쓰기 절약).
public struct NotchShelfItem: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let kind: ShelfItemKind
    public let title: String
    public let path: String?
    public let urlString: String?
    public let textContent: String?
    public let sizeBytes: UInt64
    public let utType: String
    public let addedAt: Date

    public init(
        id: UUID = UUID(),
        kind: ShelfItemKind,
        title: String,
        path: String? = nil,
        urlString: String? = nil,
        textContent: String? = nil,
        sizeBytes: UInt64 = 0,
        utType: String = UTType.data.identifier,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.path = path
        self.urlString = urlString
        self.textContent = textContent
        self.sizeBytes = sizeBytes
        self.utType = utType
        self.addedAt = addedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, title, path, urlString, textContent, sizeBytes, utType, addedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.kind = try c.decode(ShelfItemKind.self, forKey: .kind)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.path = try c.decodeIfPresent(String.self, forKey: .path)
        self.urlString = try c.decodeIfPresent(String.self, forKey: .urlString)
        self.textContent = try c.decodeIfPresent(String.self, forKey: .textContent)
        self.sizeBytes = try c.decodeIfPresent(UInt64.self, forKey: .sizeBytes) ?? 0
        self.utType = try c.decodeIfPresent(String.self, forKey: .utType) ?? UTType.data.identifier
        self.addedAt = try c.decodeIfPresent(Date.self, forKey: .addedAt) ?? Date(timeIntervalSince1970: 0)
    }

    public var fileURL: URL? {
        guard let path, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    public var existsOnDisk: Bool {
        guard let path, !path.isEmpty else { return true }
        return FileManager.default.fileExists(atPath: path)
    }

    public var availability: ShelfItemAvailability {
        existsOnDisk ? .available : .missing
    }

    public var isDirectory: Bool {
        guard let path, !path.isEmpty else { return false }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    public var isImageFile: Bool {
        guard existsOnDisk, let fileURL else { return false }
        if kind == .image { return true }
        if let ut = UTType(utType), ut.conforms(to: .image) { return true }
        if !fileURL.pathExtension.isEmpty,
           let extUT = UTType(filenameExtension: fileURL.pathExtension),
           extUT.conforms(to: .image) {
            return true
        }
        return false
    }

    public var iconSymbol: String {
        switch kind {
        case .file:
            if let path {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                    return "folder.fill"
                }
                let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
                if ["zip", "tar", "gz", "7z", "rar", "dmg"].contains(ext) { return "doc.zipper" }
                if ["pdf"].contains(ext) { return "doc.richtext" }
                if ["mp4", "mov", "mkv", "webm"].contains(ext) { return "film" }
                if ["mp3", "wav", "m4a", "flac"].contains(ext) { return "waveform" }
                if ["swift", "ts", "tsx", "py", "rs", "json", "md"].contains(ext) { return "doc.text" }
            }
            return "doc.fill"
        case .image:
            return "photo.fill"
        case .url:
            return "link"
        case .text:
            return "text.alignleft"
        }
    }
}

public struct LANInterfaceInfo: Identifiable, Codable, Sendable, Equatable {
    public var id: String { "\(interfaceName):\(ipAddress)" }
    public let interfaceName: String
    public let ipAddress: String

    public init(interfaceName: String, ipAddress: String) {
        self.interfaceName = interfaceName
        self.ipAddress = ipAddress
    }
}

public struct LANShareSession: Codable, Sendable, Equatable {
    public let isRunning: Bool
    public let port: UInt16
    public let primaryIP: String
    public let shareURL: String
    public let token: String
    public let sharedFileNames: [String]
    public let downloadCount: Int
    public let interfaces: [LANInterfaceInfo]

    public init(
        isRunning: Bool = false,
        port: UInt16 = 0,
        primaryIP: String = "127.0.0.1",
        shareURL: String = "",
        token: String = "",
        sharedFileNames: [String] = [],
        downloadCount: Int = 0,
        interfaces: [LANInterfaceInfo] = []
    ) {
        self.isRunning = isRunning
        self.port = port
        self.primaryIP = primaryIP
        self.shareURL = shareURL
        self.token = token
        self.sharedFileNames = sharedFileNames
        self.downloadCount = downloadCount
        self.interfaces = interfaces
    }
}

public enum NotchHUDKind: String, Codable, Sendable {
    case volume
    case brightness
    case airpods
    case lanShare
    case shelfDrop
}

public struct NotchHUDNotification: Sendable, Equatable {
    public let kind: NotchHUDKind
    public let title: String
    public let subtitle: String
    public let level: Double?
    public let timestamp: Date

    public init(
        kind: NotchHUDKind,
        title: String,
        subtitle: String = "",
        level: Double? = nil,
        timestamp: Date = Date()
    ) {
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.level = level
        self.timestamp = timestamp
    }
}

public struct NotchMediaSnapshot: Sendable, Equatable {
    public let title: String
    public let artist: String
    public let album: String
    public let isPlaying: Bool
    public let bundleID: String?
    public let duration: Double
    public let elapsed: Double
    public let source: String

    public var hasTrack: Bool { !title.isEmpty }

    public init(
        title: String = "",
        artist: String = "",
        album: String = "",
        isPlaying: Bool = false,
        bundleID: String? = nil,
        duration: Double = 0,
        elapsed: Double = 0,
        source: String = "none"
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.isPlaying = isPlaying
        self.bundleID = bundleID
        self.duration = duration
        self.elapsed = elapsed
        self.source = source
    }
}

public struct ShelfSettings: Codable, Sendable, Equatable {
    public var shakeToOpen: Bool
    public var notchHoverEnabled: Bool
    public var autoClearAfterDrop: Bool
    public var hudOverrideEnabled: Bool
    public var shakeSensitivity: Double
    public var dragTransferMode: ShelfDragTransferMode
    public var ignoredAppBundleIDs: [String]
    public var keepRecentShelves: Bool
    public var watchFolderEnabled: Bool
    public var watchFolderPath: String?

    private enum CodingKeys: String, CodingKey {
        case shakeToOpen
        case notchHoverEnabled
        case autoClearAfterDrop
        case hudOverrideEnabled
        case shakeSensitivity
        case dragTransferMode
        case ignoredAppBundleIDs
        case keepRecentShelves
        case watchFolderEnabled
        case watchFolderPath
    }

    public init(
        shakeToOpen: Bool = true,
        notchHoverEnabled: Bool = true,
        autoClearAfterDrop: Bool = true,
        hudOverrideEnabled: Bool = true,
        shakeSensitivity: Double = 1.0,
        dragTransferMode: ShelfDragTransferMode = .copy,
        ignoredAppBundleIDs: [String] = [],
        keepRecentShelves: Bool = true,
        watchFolderEnabled: Bool = false,
        watchFolderPath: String? = nil
    ) {
        self.shakeToOpen = shakeToOpen
        self.notchHoverEnabled = notchHoverEnabled
        self.autoClearAfterDrop = autoClearAfterDrop
        self.hudOverrideEnabled = hudOverrideEnabled
        self.shakeSensitivity = shakeSensitivity
        self.dragTransferMode = dragTransferMode
        self.ignoredAppBundleIDs = ignoredAppBundleIDs
        self.keepRecentShelves = keepRecentShelves
        self.watchFolderEnabled = watchFolderEnabled
        self.watchFolderPath = watchFolderPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.shakeToOpen = try c.decodeIfPresent(Bool.self, forKey: .shakeToOpen) ?? true
        self.notchHoverEnabled = try c.decodeIfPresent(Bool.self, forKey: .notchHoverEnabled) ?? true
        self.autoClearAfterDrop = try c.decodeIfPresent(Bool.self, forKey: .autoClearAfterDrop) ?? true
        self.hudOverrideEnabled = try c.decodeIfPresent(Bool.self, forKey: .hudOverrideEnabled) ?? true
        self.shakeSensitivity = try c.decodeIfPresent(Double.self, forKey: .shakeSensitivity) ?? 1.0
        self.dragTransferMode = try c.decodeIfPresent(ShelfDragTransferMode.self, forKey: .dragTransferMode) ?? .copy
        self.ignoredAppBundleIDs = try c.decodeIfPresent([String].self, forKey: .ignoredAppBundleIDs) ?? []
        self.keepRecentShelves = try c.decodeIfPresent(Bool.self, forKey: .keepRecentShelves) ?? true
        self.watchFolderEnabled = try c.decodeIfPresent(Bool.self, forKey: .watchFolderEnabled) ?? false
        self.watchFolderPath = try c.decodeIfPresent(String.self, forKey: .watchFolderPath)
    }
}

// MARK: - Shake-to-Open Detector

/// 드래그 중 마우스 급반전(흔들기) 감지 알고리즘 (순수 테스트 가능).
public final class DragShakeDetector: @unchecked Sendable {
    private let lock = NSLock()
    private var lastX: Double?
    private var lastY: Double?
    private var lastTime: TimeInterval = 0
    private var lastDirectionX: Int = 0
    private var lastDirectionY: Int = 0
    private var reversalTimestamps: [TimeInterval] = []
    private var lastTriggerTime: TimeInterval = 0

    public init() {}

    public func reset() {
        lock.lock()
        lastX = nil
        lastY = nil
        lastTime = 0
        lastDirectionX = 0
        lastDirectionY = 0
        reversalTimestamps.removeAll()
        lock.unlock()
    }

    /// 드래그 좌표를 기록하고 흔들기 임계 도달 시 true를 반환한다.
    public func recordSample(
        x: Double,
        y: Double,
        timestamp: TimeInterval,
        sensitivity: Double = 1.0
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        let clampedSens = max(0.4, min(2.0, sensitivity))
        let minStep = 14.0 / clampedSens
        let windowSec = 0.58
        let cooldownSec = 0.85

        guard let prevX = lastX, let prevY = lastY else {
            lastX = x
            lastY = y
            lastTime = timestamp
            return false
        }

        let dt = timestamp - lastTime
        if dt <= 0.001 { return false }
        if dt > 0.35 {
            // 새 드래그 구간 시작
            lastX = x
            lastY = y
            lastTime = timestamp
            lastDirectionX = 0
            lastDirectionY = 0
            reversalTimestamps.removeAll()
            return false
        }

        let dx = x - prevX
        let dy = y - prevY
        var reversed = false

        if abs(dx) >= minStep {
            let dirX = dx > 0 ? 1 : -1
            if lastDirectionX != 0 && dirX != lastDirectionX {
                reversed = true
            }
            lastDirectionX = dirX
            lastX = x
            lastTime = timestamp
        }

        if abs(dy) >= minStep {
            let dirY = dy > 0 ? 1 : -1
            if lastDirectionY != 0 && dirY != lastDirectionY {
                reversed = true
            }
            lastDirectionY = dirY
            lastY = y
            lastTime = timestamp
        }

        if reversed {
            reversalTimestamps.append(timestamp)
            reversalTimestamps = reversalTimestamps.filter { timestamp - $0 <= windowSec }
            let requiredReversals = clampedSens >= 1.35 ? 3 : 4
            if reversalTimestamps.count >= requiredReversals && (timestamp - lastTriggerTime) >= cooldownSec {
                lastTriggerTime = timestamp
                reversalTimestamps.removeAll()
                return true
            }
        }
        return false
    }
}

// MARK: - QuickLook Helper

@MainActor
private final class ShelfQuickLookController: NSObject, @preconcurrency QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = ShelfQuickLookController()
    private var previewURLs: [NSURL] = []

    func show(urls: [URL]) {
        guard !urls.isEmpty else { return }
        previewURLs = urls.map { $0 as NSURL }
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewURLs.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        guard index >= 0 && index < previewURLs.count else { return nil }
        return previewURLs[index]
    }
}

// MARK: - NotchShelfBroker

public enum NotchShelfError: Error, LocalizedError, Sendable {
    case noFilesToArchive
    case archiveFailed(String)
    case lanServerFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noFilesToArchive: return "압축할 파일이 선반에 없습니다."
        case .archiveFailed(let msg): return "ZIP 압축 실패: \(msg)"
        case .lanServerFailed(let msg): return "로컬 LAN 공유 서버 시작 실패: \(msg)"
        }
    }
}

/// 플래그십 #5 파일 드롭 선반·노치 허브·LAN 일회용 공유·미디어 컨트롤 통합 브로커.
/// Zero-Residue: UserDefaults/Preferences에 절대 기록하지 않고 JSON 직렬화를 통해 VaultStorage에만 위임한다.
public final class NotchShelfBroker: @unchecked Sendable {
    public static let shared = NotchShelfBroker()
    public static let ownerID = "modiv.shelf"

    private let lock = NSLock()
    private var shelfState: ShelfCollectionState = ShelfCollectionState.initialDefault()
    private var recentShelves: [ShelfHistoryEntry] = []

    /// Call with `lock` held. Guarantees `activeShelfID` always points to an existing shelf.
    private var activeShelfIndex: Int {
        if let idx = shelfState.shelves.firstIndex(where: { $0.id == shelfState.activeShelfID }) {
            return idx
        }
        if let defIdx = shelfState.shelves.firstIndex(where: { $0.isDefault }) {
            shelfState.activeShelfID = shelfState.shelves[defIdx].id
            return defIdx
        }
        shelfState = ShelfCollectionState.initialDefault()
        return 0
    }

    /// Call with `lock` held. Active shelf's isolated item list.
    private var items: [NotchShelfItem] {
        get { shelfState.shelves[activeShelfIndex].items }
        set { shelfState.shelves[activeShelfIndex].items = newValue }
    }
    private var settings = ShelfSettings()
    private let shakeDetector = DragShakeDetector()
    private var eventTapToken: GlobalEventTapHub.SubscriptionToken?

    // LAN HTTP Server State
    private var listener: NWListener?
    private let lanQueue = DispatchQueue(label: "app.ezbuilder.modiv.shelf.lan", qos: .utility)
    private var lanToken: String = ""
    private var lanPort: UInt16 = 0
    private var lanDownloadCount: Int = 0
    private var lanRunning: Bool = false

    // Watched Folder State (Reference-only auto-add)
    private let watchQueue = DispatchQueue(label: "app.ezbuilder.modiv.shelf.watch", qos: .utility)
    private var watchStream: FSEventStreamRef?
    private var watchState = ShelfWatchFolderState()

    // Callbacks
    public var onItemsChanged: (@Sendable ([NotchShelfItem]) -> Void)?
    public var onBackupCorruptItems: (@Sendable (String) -> Bool)?
    private var itemsPersistenceGuard = ResilientPersistenceGuard()
    public var onShelvesChanged: (@Sendable ([ShelfGroup], UUID) -> Void)?
    public var onBackupCorruptShelves: (@Sendable (String) -> Bool)?
    private var shelvesPersistenceGuard = ResilientPersistenceGuard()
    public var onRecentShelvesChanged: (@Sendable ([ShelfHistoryEntry]) -> Void)?
    public var onBackupCorruptRecentShelves: (@Sendable (String) -> Bool)?
    private var historyPersistenceGuard = ResilientPersistenceGuard()
    public var onShakeDetected: (@Sendable (CGPoint) -> Void)?
    public var onHUDNotification: (@Sendable (NotchHUDNotification) -> Void)?
    public var onLANSessionChanged: (@Sendable (LANShareSession) -> Void)?
    public var onPersistSettings: (@Sendable (String) -> Void)?
    public var onPersistItems: (@Sendable (String) -> Void)?
    public var onPersistShelves: (@Sendable (String) -> Void)?
    public var onPersistRecentShelves: (@Sendable (String) -> Void)?
    public var frontmostBundleIDProvider: @Sendable () -> String? = {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    public init() {}

    deinit {
        stopShakeMonitoring()
        stopWatchFolder()
        stopLANShare()
    }

    // MARK: - Settings

    public func currentSettings() -> ShelfSettings {
        lock.lock()
        defer { lock.unlock() }
        return settings
    }

    public func updateSettings(_ mutate: (inout ShelfSettings) -> Void) {
        lock.lock()
        mutate(&settings)
        let copy = settings
        let persist = onPersistSettings
        lock.unlock()

        if copy.shakeToOpen {
            startShakeMonitoring()
        } else {
            stopShakeMonitoring()
        }
        syncWatchFolder(for: copy)
        if let json = encodeJSON(copy) {
            persist?(json)
        }
    }

    public func exportSettingsJSON() -> String {
        lock.lock()
        let copy = settings
        lock.unlock()
        return encodeJSON(copy) ?? "{}"
    }

    public func importSettingsJSON(_ json: String) {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ShelfSettings.self, from: data) else { return }
        lock.lock()
        settings = decoded
        lock.unlock()
    }

    /// Call with `lock` held. Returns nil while a damaged original has not been backed up yet.
    private func itemsPersistLocked() -> (@Sendable (String) -> Void)? {
        let backup = onBackupCorruptItems
        let allowed = itemsPersistenceGuard.canProceedWithSave { raw in backup?(raw) ?? false }
        return allowed ? onPersistItems : nil
    }

    /// Call with `lock` held. Returns nil while a damaged multi-shelf original has not been backed up yet.
    private func shelvesPersistLocked() -> (@Sendable (String) -> Void)? {
        let backup = onBackupCorruptShelves
        let allowed = shelvesPersistenceGuard.canProceedWithSave { raw in backup?(raw) ?? false }
        return allowed ? onPersistShelves : nil
    }

    private func finishItemsLocked(notifyItems: Bool = true) -> (() -> Void) {
        let stateSnap = shelfState
        let itemSnap = items
        let itemsCB = notifyItems ? onItemsChanged : nil
        let shelvesCB = onShelvesChanged
        let itemsPersist = notifyItems ? itemsPersistLocked() : nil
        let shelvesPersist = shelvesPersistLocked()
        return { [weak self] in
            itemsCB?(itemSnap)
            shelvesCB?(stateSnap.shelves, stateSnap.activeShelfID)
            if let json = self?.encodeJSON(itemSnap) { itemsPersist?(json) }
            if let sJSON = ShelfCollectionsLogic.encodeJSON(stateSnap) { shelvesPersist?(sJSON) }
        }
    }

    /// Call with `lock` held. Returns nil while a damaged history original has not been backed up yet.
    private func historyPersistLocked() -> (@Sendable (String) -> Void)? {
        let backup = onBackupCorruptRecentShelves
        let allowed = historyPersistenceGuard.canProceedWithSave { raw in backup?(raw) ?? false }
        return allowed ? onPersistRecentShelves : nil
    }

    public func exportItemsJSON() -> String {
        lock.lock()
        let copy = items
        lock.unlock()
        return encodeJSON(copy) ?? "[]"
    }

    @discardableResult
    public func importItemsJSON(_ json: String) -> ResilientListResult<NotchShelfItem> {
        let decoded = ShelfCollectionsLogic.decodeOrMigrate(from: json)
        let activeItems: [NotchShelfItem]
        if let idx = decoded.state.shelves.firstIndex(where: { $0.id == decoded.state.activeShelfID }) {
            activeItems = decoded.state.shelves[idx].items
        } else {
            activeItems = decoded.state.shelves.first?.items ?? []
        }
        let result = ResilientListResult<NotchShelfItem>(
            items: activeItems,
            droppedCount: decoded.droppedCount,
            isCorrupted: decoded.isCorrupted
        )
        lock.lock()
        itemsPersistenceGuard.recordDecode(raw: json, isCorrupted: decoded.isCorrupted, droppedCount: decoded.droppedCount)
        guard !decoded.isCorrupted else {
            if let backup = onBackupCorruptItems {
                _ = itemsPersistenceGuard.writePendingBackupIfNeeded(backup)
            }
            lock.unlock()
            return result
        }
        if decoded.migratedFromLegacy {
            let defID = ShelfCollectionsLogic.defaultShelfID(in: shelfState)
            if let defIdx = shelfState.shelves.firstIndex(where: { $0.id == defID }) {
                shelfState.shelves[defIdx].items = activeItems
            } else {
                shelfState = decoded.state
            }
        } else {
            shelfState = decoded.state
        }
        if decoded.hasLoss, let backup = onBackupCorruptItems {
            _ = itemsPersistenceGuard.writePendingBackupIfNeeded(backup)
        }
        let stateSnapshot = shelfState
        let currentItems = items
        let cb = onItemsChanged
        let shelvesCB = onShelvesChanged
        lock.unlock()
        cb?(currentItems)
        shelvesCB?(stateSnapshot.shelves, stateSnapshot.activeShelfID)
        return result
    }

    // MARK: - Multiple Named & Colored Shelves

    public func shelvesSnapshot() -> [ShelfGroup] { lock.lock(); defer { lock.unlock() }; return shelfState.shelves }
    public func activeShelfID() -> UUID { lock.lock(); defer { lock.unlock() }; _ = activeShelfIndex; return shelfState.activeShelfID }
    public func activeShelfSnapshot() -> ShelfGroup { lock.lock(); defer { lock.unlock() }; return shelfState.shelves[activeShelfIndex] }
    public func exportShelvesJSON() -> String { lock.lock(); let copy = shelfState; lock.unlock(); return ShelfCollectionsLogic.encodeJSON(copy) ?? "{}" }

    @discardableResult
    public func importShelvesJSON(_ json: String) -> ShelfCollectionDecodeResult {
        let decoded = ShelfCollectionsLogic.decodeOrMigrate(from: json)
        lock.lock()
        shelvesPersistenceGuard.recordDecode(raw: json, isCorrupted: decoded.isCorrupted, droppedCount: decoded.droppedCount)
        guard !decoded.isCorrupted else {
            if let backup = onBackupCorruptShelves { _ = shelvesPersistenceGuard.writePendingBackupIfNeeded(backup) }
            lock.unlock(); return decoded
        }
        shelfState = ShelfCollectionsLogic.ensureInvariants(decoded.state)
        if decoded.hasLoss, let backup = onBackupCorruptShelves { _ = shelvesPersistenceGuard.writePendingBackupIfNeeded(backup) }
        let stateSnap = shelfState, activeItems = items, itemsCB = onItemsChanged, shelvesCB = onShelvesChanged
        lock.unlock()
        itemsCB?(activeItems); shelvesCB?(stateSnap.shelves, stateSnap.activeShelfID)
        return ShelfCollectionDecodeResult(state: stateSnap, isCorrupted: false, droppedCount: decoded.droppedCount, migratedFromLegacy: decoded.migratedFromLegacy)
    }

    @discardableResult
    public func createShelf(name: String, color: ShelfColorTag = .blue, activate: Bool = true) -> ShelfGroup? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        lock.lock()
        guard shelfState.shelves.count < ShelfCollectionsLogic.maxShelves else { lock.unlock(); return nil }
        let shelf = ShelfGroup(name: ShelfCollectionsLogic.normalizeName(trimmed), color: color, isDefault: false)
        shelfState.shelves.append(shelf)
        if activate { shelfState.activeShelfID = shelf.id }
        let flush = finishItemsLocked(notifyItems: activate)
        lock.unlock(); flush(); return shelf
    }

    @discardableResult
    public func renameShelf(id: UUID, name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let normalized = ShelfCollectionsLogic.normalizeName(trimmed)
        lock.lock()
        guard let idx = shelfState.shelves.firstIndex(where: { $0.id == id }) else { lock.unlock(); return false }
        guard shelfState.shelves[idx].name != normalized else { lock.unlock(); return true }
        shelfState.shelves[idx].name = normalized
        let flush = finishItemsLocked(notifyItems: false)
        lock.unlock(); flush(); return true
    }

    @discardableResult
    public func setShelfColor(id: UUID, color: ShelfColorTag) -> Bool {
        lock.lock()
        guard let idx = shelfState.shelves.firstIndex(where: { $0.id == id }) else { lock.unlock(); return false }
        guard shelfState.shelves[idx].color != color else { lock.unlock(); return true }
        shelfState.shelves[idx].color = color
        let flush = finishItemsLocked(notifyItems: false)
        lock.unlock(); flush(); return true
    }

    @discardableResult
    public func switchShelf(id: UUID) -> Bool {
        lock.lock()
        guard shelfState.shelves.contains(where: { $0.id == id }) else { lock.unlock(); return false }
        guard shelfState.activeShelfID != id else { lock.unlock(); return true }
        shelfState.activeShelfID = id
        let flush = finishItemsLocked()
        lock.unlock(); flush(); return true
    }

    @discardableResult
    public func deleteShelf(id: UUID) -> Bool {
        lock.lock()
        guard ShelfCollectionsLogic.canDeleteShelf(id: id, in: shelfState),
              let idx = shelfState.shelves.firstIndex(where: { $0.id == id }) else { lock.unlock(); return false }
        let removed = shelfState.shelves.remove(at: idx)
        var historyToNotify: [ShelfHistoryEntry]? = nil
        var historyPersist: (@Sendable (String) -> Void)? = nil
        if !removed.items.isEmpty && settings.keepRecentShelves {
            let updated = ShelfRecentHistoryLogic.record(items: removed.items, reason: .closed, into: recentShelves, enabled: true, shelfID: removed.id, shelfName: removed.name, shelfColor: removed.color)
            recentShelves = updated; historyToNotify = updated; historyPersist = historyPersistLocked()
        }
        if shelfState.activeShelfID == id { shelfState.activeShelfID = ShelfCollectionsLogic.defaultShelfID(in: shelfState) }
        shelfState = ShelfCollectionsLogic.ensureInvariants(shelfState)
        let flush = finishItemsLocked(), historyCB = onRecentShelvesChanged
        lock.unlock(); flush()
        if let historyToNotify {
            historyCB?(historyToNotify)
            if let json = ShelfRecentHistoryLogic.encodeJSON(historyToNotify) { historyPersist?(json) }
        }
        return true
    }

    // MARK: - Recent Shelves History (Local Only, Max 10, Reference Only)

    public func recentShelvesSnapshot() -> [ShelfHistoryEntry] {
        lock.lock()
        defer { lock.unlock() }
        return recentShelves
    }

    public func exportRecentShelvesJSON() -> String {
        lock.lock()
        let copy = recentShelves
        lock.unlock()
        return ShelfRecentHistoryLogic.encodeJSON(copy) ?? "[]"
    }

    @discardableResult
    public func importRecentShelvesJSON(_ json: String) -> ResilientListResult<ShelfHistoryEntry> {
        let result = ShelfRecentHistoryLogic.decodeResilient(json)
        lock.lock()
        historyPersistenceGuard.recordDecode(
            raw: json,
            isCorrupted: result.isCorrupted,
            droppedCount: result.droppedCount
        )
        guard !result.isCorrupted else {
            if let backup = onBackupCorruptRecentShelves {
                _ = historyPersistenceGuard.writePendingBackupIfNeeded(backup)
            }
            lock.unlock()
            return result
        }
        let capped = Array(result.items.prefix(ShelfRecentHistoryLogic.maxEntries))
        recentShelves = capped
        if result.hasLoss, let backup = onBackupCorruptRecentShelves {
            _ = historyPersistenceGuard.writePendingBackupIfNeeded(backup)
        }
        let cb = onRecentShelvesChanged
        lock.unlock()
        cb?(capped)
        return result
    }

    @discardableResult
    public func recordCurrentShelfSnapshot(
        reason: ShelfRecentHistoryReason,
        now: Date = Date()
    ) -> ShelfHistoryEntry? {
        lock.lock()
        let beforeCount = recentShelves.count
        let previousFirstID = recentShelves.first?.id
        let active = shelfState.shelves[activeShelfIndex]
        let updated = ShelfRecentHistoryLogic.record(
            items: active.items,
            reason: reason,
            into: recentShelves,
            enabled: settings.keepRecentShelves,
            now: now,
            shelfID: active.id,
            shelfName: active.name,
            shelfColor: active.color
        )
        guard updated.count != beforeCount || updated.first?.id != previousFirstID else {
            lock.unlock()
            return nil
        }
        recentShelves = updated
        let recorded = updated.first
        let cb = onRecentShelvesChanged
        let persist = historyPersistLocked()
        lock.unlock()

        cb?(updated)
        if let json = ShelfRecentHistoryLogic.encodeJSON(updated) { persist?(json) }
        return recorded
    }

    @discardableResult
    public func restoreRecentShelf(id: UUID, replaceCurrent: Bool = true) -> [NotchShelfItem]? {
        lock.lock()
        guard let idx = recentShelves.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return nil
        }
        let entry = recentShelves.remove(at: idx)
        if let targetID = entry.shelfID,
           shelfState.shelves.contains(where: { $0.id == targetID }) {
            shelfState.activeShelfID = targetID
        }
        let targetShelf = shelfState.shelves[activeShelfIndex]
        if replaceCurrent && !targetShelf.items.isEmpty && settings.keepRecentShelves {
            recentShelves = ShelfRecentHistoryLogic.record(
                items: targetShelf.items,
                reason: .closed,
                into: recentShelves,
                enabled: true,
                shelfID: targetShelf.id,
                shelfName: targetShelf.name,
                shelfColor: targetShelf.color
            )
        }
        items = entry.items
        let itemsSnapshotCopy = items
        let flush = finishItemsLocked()
        let historySnapshotCopy = recentShelves
        let historyCB = onRecentShelvesChanged
        let historyPersist = historyPersistLocked()
        lock.unlock()

        flush()
        historyCB?(historySnapshotCopy)
        if let json = ShelfRecentHistoryLogic.encodeJSON(historySnapshotCopy) { historyPersist?(json) }
        return itemsSnapshotCopy
    }

    public func removeRecentShelf(id: UUID) {
        lock.lock()
        let before = recentShelves.count
        recentShelves.removeAll { $0.id == id }
        guard recentShelves.count != before else {
            lock.unlock()
            return
        }
        let snapshot = recentShelves
        let cb = onRecentShelvesChanged
        let persist = historyPersistLocked()
        lock.unlock()

        cb?(snapshot)
        if let json = ShelfRecentHistoryLogic.encodeJSON(snapshot) { persist?(json) }
    }

    public func clearRecentShelves() {
        lock.lock()
        recentShelves.removeAll()
        let cb = onRecentShelvesChanged
        let persist = historyPersistLocked()
        lock.unlock()

        cb?([])
        persist?("[]")
    }

    public func missingItems() -> [NotchShelfItem] {
        itemsSnapshot().filter { $0.availability == .missing }
    }

    public func availableItems() -> [NotchShelfItem] {
        itemsSnapshot().filter { $0.availability == .available }
    }

    /// 원본이 이동되거나 삭제된 누락 항목만 선반 목록에서 정리한다(원본 파일은 절대 건드리지 않음).
    @discardableResult
    public func pruneMissingItems() -> Int {
        lock.lock()
        let before = items.count
        items.removeAll { $0.availability == .missing }
        let removedCount = before - items.count
        let flush = removedCount > 0 ? finishItemsLocked() : nil
        lock.unlock()
        flush?()
        return removedCount
    }

    /// 브라우저 등에서 드롭된 원시 이미지 데이터를 격리된 임시 폴더에 새 파일로 저장해 선반에 적재한다.
    @discardableResult
    public func addImageData(
        _ data: Data,
        suggestedName: String = "Shelf-Image",
        fileExtension: String = "png",
        storageDirectory: URL? = nil
    ) -> NotchShelfItem? {
        guard !data.isEmpty else { return nil }
        let fm = FileManager.default
        let dir = storageDirectory ?? fm.temporaryDirectory.appendingPathComponent("modiv-shelf-images", isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let outURL = ShelfFileCollisionHelper.uniqueOutputURL(
                in: dir,
                baseName: suggestedName,
                fileExtension: fileExtension,
                fileManager: fm
            )
            try data.write(to: outURL, options: .atomic)
            _ = addFileURLs([outURL])
            return itemsSnapshot().first { $0.path == outURL.standardizedFileURL.path }
        } catch {
            return nil
        }
    }

    /// 단일 항목 또는 전체 선반 항목의 드래그 아웃 페이로드를 생성한다(누락 원본은 제외).
    public func dragOutPayload(itemIDs: [UUID]? = nil) -> ShelfDragOutPayload {
        lock.lock()
        let snapshot = items
        let mode = settings.dragTransferMode
        lock.unlock()

        let targets = itemIDs == nil ? snapshot : snapshot.filter { itemIDs!.contains($0.id) }
        var fileURLs: [URL] = []
        var webURLs: [URL] = []
        var texts: [String] = []
        var missingCount = 0

        for item in targets {
            if let url = item.fileURL {
                if item.existsOnDisk {
                    fileURLs.append(url)
                } else {
                    missingCount += 1
                }
            } else if let raw = item.urlString, let url = URL(string: raw) {
                webURLs.append(url)
            } else if let text = item.textContent, !text.isEmpty {
                texts.append(text)
            }
        }

        return ShelfDragOutPayload(
            mode: mode,
            fileURLs: fileURLs,
            webURLs: webURLs,
            texts: texts,
            skippedMissingCount: missingCount
        )
    }

    // MARK: - App Ignore List (Shake-to-Open)

    public func isAppIgnored(bundleID: String?) -> Bool {
        guard let raw = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else { return false }
        lock.lock()
        let ignored = settings.ignoredAppBundleIDs
        lock.unlock()
        return ignored.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == raw }
    }

    public func addIgnoredApp(bundleID: String) {
        let normalized = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        updateSettings { cfg in
            if !cfg.ignoredAppBundleIDs.contains(where: { $0.caseInsensitiveCompare(normalized) == .orderedSame }) {
                cfg.ignoredAppBundleIDs.append(normalized)
            }
        }
    }

    public func removeIgnoredApp(bundleID: String) {
        let normalized = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        updateSettings { cfg in
            cfg.ignoredAppBundleIDs.removeAll { $0.caseInsensitiveCompare(normalized) == .orderedSame }
        }
    }

    public func shouldTriggerShake(frontmostBundleID: String? = nil) -> Bool {
        lock.lock()
        let enabled = settings.shakeToOpen
        lock.unlock()
        guard enabled else { return false }
        let activeID = frontmostBundleID ?? frontmostBundleIDProvider()
        return !isAppIgnored(bundleID: activeID)
    }

    // MARK: - Instant Drop Actions (Resize / Convert / Cancellable ZIP)

    public func runResizeImages(
        itemIDs: [UUID]? = nil,
        maxDimension: Int = 1280,
        outputDirectory: URL? = nil,
        token: ShelfActionCancellationToken? = nil
    ) -> ShelfInstantActionResult {
        let snapshot = itemsSnapshot()
        let targets = itemIDs == nil ? snapshot : snapshot.filter { itemIDs!.contains($0.id) }
        let imageURLs = targets.filter { $0.isImageFile }.compactMap(\.fileURL)
        guard !imageURLs.isEmpty else {
            return .failed("No available image files on the shelf.")
        }
        return ShelfInstantActionEngine.resizeImages(
            urls: imageURLs,
            maxDimension: maxDimension,
            outputDirectory: outputDirectory,
            token: token
        )
    }

    public func runConvertImages(
        itemIDs: [UUID]? = nil,
        targetFormat: ShelfImageFormat = .png,
        jpegQuality: Double = 0.88,
        outputDirectory: URL? = nil,
        token: ShelfActionCancellationToken? = nil
    ) -> ShelfInstantActionResult {
        let snapshot = itemsSnapshot()
        let targets = itemIDs == nil ? snapshot : snapshot.filter { itemIDs!.contains($0.id) }
        let imageURLs = targets.filter { $0.isImageFile }.compactMap(\.fileURL)
        guard !imageURLs.isEmpty else {
            return .failed("No available image files on the shelf.")
        }
        return ShelfInstantActionEngine.convertImages(
            urls: imageURLs,
            targetFormat: targetFormat,
            jpegQuality: jpegQuality,
            outputDirectory: outputDirectory,
            token: token
        )
    }

    public func runArchiveZIP(
        itemIDs: [UUID]? = nil,
        outputDirectory: URL? = nil,
        token: ShelfActionCancellationToken? = nil
    ) -> ShelfInstantActionResult {
        let fileURLs = resolveFileURLs(itemIDs: itemIDs)
        return ShelfInstantActionEngine.archiveToZIP(
            urls: fileURLs,
            outputDirectory: outputDirectory,
            token: token
        )
    }

    // MARK: - Reference-Only Shelf Operations

    public func itemsSnapshot() -> [NotchShelfItem] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }

    public func totalReferencedBytes() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return items.reduce(UInt64(0)) { $0 + $1.sizeBytes }
    }

    @discardableResult
    public func addFileURLs(_ urls: [URL]) -> [NotchShelfItem] {
        let fm = FileManager.default
        var added: [NotchShelfItem] = []

        for url in urls {
            let standardized = url.standardizedFileURL
            let path = standardized.path
            guard fm.fileExists(atPath: path) else { continue }
            let size = fileOrDirectorySize(at: standardized)
            let ut = (try? standardized.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? .data
            let isImage = ut.conforms(to: .image)
            let item = NotchShelfItem(
                kind: isImage ? .image : .file,
                title: standardized.lastPathComponent,
                path: path,
                urlString: nil,
                textContent: nil,
                sizeBytes: size,
                utType: ut.identifier
            )
            added.append(item)
        }

        lock.lock()
        for item in added {
            if let path = item.path, items.contains(where: { $0.path == path }) {
                continue
            }
            items.insert(item, at: 0)
        }
        let snapshot = items
        let flush = finishItemsLocked()
        lock.unlock()
        flush()
        return snapshot
    }

    @discardableResult
    public func addText(_ text: String, title: String? = nil) -> NotchShelfItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let derivedTitle = title?.isEmpty == false
            ? title!
            : String(trimmed.prefix(44)).replacingOccurrences(of: "\n", with: " ")
        let item = NotchShelfItem(
            kind: .text,
            title: derivedTitle,
            textContent: text,
            sizeBytes: UInt64(text.utf8.count),
            utType: UTType.utf8PlainText.identifier
        )
        lock.lock()
        items.insert(item, at: 0)
        let flush = finishItemsLocked()
        lock.unlock()
        flush()
        return item
    }

    @discardableResult
    public func addWebURL(_ rawURL: String, title: String? = nil) -> NotchShelfItem? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        let derivedTitle = title?.isEmpty == false
            ? title!
            : (url.host ?? trimmed)
        let item = NotchShelfItem(
            kind: .url,
            title: derivedTitle,
            urlString: trimmed,
            sizeBytes: UInt64(trimmed.utf8.count),
            utType: UTType.url.identifier
        )
        lock.lock()
        if !items.contains(where: { $0.urlString == trimmed }) {
            items.insert(item, at: 0)
        }
        let flush = finishItemsLocked()
        lock.unlock()
        flush()
        return item
    }

    public func removeItem(id: UUID) {
        lock.lock()
        items.removeAll { $0.id == id }
        let flush = finishItemsLocked()
        lock.unlock()
        flush()
    }

    public func clearItems() {
        lock.lock()
        let shouldRecord = settings.keepRecentShelves && !items.isEmpty
        var historyToNotify: [ShelfHistoryEntry]? = nil
        var historyPersist: (@Sendable (String) -> Void)? = nil
        if shouldRecord {
            let active = shelfState.shelves[activeShelfIndex]
            let updated = ShelfRecentHistoryLogic.record(
                items: active.items,
                reason: .cleared,
                into: recentShelves,
                enabled: true,
                shelfID: active.id,
                shelfName: active.name,
                shelfColor: active.color
            )
            recentShelves = updated
            historyToNotify = updated
            historyPersist = historyPersistLocked()
        }
        items.removeAll()
        let flush = finishItemsLocked()
        let historyCB = onRecentShelvesChanged
        lock.unlock()
        flush()
        if let historyToNotify {
            historyCB?(historyToNotify)
            if let json = ShelfRecentHistoryLogic.encodeJSON(historyToNotify) { historyPersist?(json) }
        }
    }

    public func handleDragOutCompleted(itemID: UUID) {
        lock.lock()
        let autoClear = settings.autoClearAfterDrop
        lock.unlock()
        if autoClear {
            removeItem(id: itemID)
        }
    }

    // MARK: - One-Click Shelf Actions (ZIP ditto / AirDrop / QuickLook / Reveal)

    /// 선반 파일을 `/usr/bin/ditto`로 ZIP 아카이브 생성(원본 변경 없음).
    public func compressItemsToZIP(
        itemIDs: [UUID]? = nil,
        outputDirectory: URL? = nil
    ) -> Result<URL, Error> {
        let fileURLs = resolveFileURLs(itemIDs: itemIDs)
        guard !fileURLs.isEmpty else {
            return .failure(NotchShelfError.noFilesToArchive)
        }

        let fm = FileManager.default
        let targetDir = outputDirectory ?? fileURLs[0].deletingLastPathComponent()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let zipName = fileURLs.count == 1
            ? "\(fileURLs[0].deletingPathExtension().lastPathComponent).zip"
            : "Modiv-Shelf-\(formatter.string(from: Date())).zip"
        let zipURL = uniqueFileURL(in: targetDir, preferredName: zipName)

        let stagingDir: URL?
        let sourceToZip: URL
        if fileURLs.count == 1 {
            stagingDir = nil
            sourceToZip = fileURLs[0]
        } else {
            let tmp = fm.temporaryDirectory.appendingPathComponent("modiv-shelf-zip-\(UUID().uuidString)", isDirectory: true)
            do {
                try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
                for src in fileURLs {
                    let dst = uniqueFileURL(in: tmp, preferredName: src.lastPathComponent)
                    // 같은 볼륨이면 하드링크 우선(SSD 쓰기 0), 실패 시 안전 복사
                    do {
                        try fm.linkItem(at: src, to: dst)
                    } catch {
                        try fm.copyItem(at: src, to: dst)
                    }
                }
                stagingDir = tmp
                sourceToZip = tmp
            } catch {
                try? fm.removeItem(at: tmp)
                return .failure(NotchShelfError.archiveFailed(error.localizedDescription))
            }
        }
        defer {
            if let stagingDir {
                try? fm.removeItem(at: stagingDir)
            }
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        var args = ["-c", "-k", "--sequesterRsrc"]
        if fileURLs.count == 1 {
            args.append("--keepParent")
        }
        args.append(contentsOf: [sourceToZip.path, zipURL.path])
        proc.arguments = args
        let errPipe = Pipe()
        proc.standardError = errPipe

        do {
            try proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus == 0 && fm.fileExists(atPath: zipURL.path) {
                return .success(zipURL)
            }
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "exit \(proc.terminationStatus)"
            return .failure(NotchShelfError.archiveFailed(errText.trimmingCharacters(in: .whitespacesAndNewlines)))
        } catch {
            return .failure(NotchShelfError.archiveFailed(error.localizedDescription))
        }
    }

    /// AirDrop (`NSSharingService.sendViaAirDrop`) 전송 시트 호출.
    @discardableResult
    public func shareViaAirDrop(itemIDs: [UUID]? = nil) -> Bool {
        let shareObjects = resolveShareObjects(itemIDs: itemIDs)
        guard !shareObjects.isEmpty else { return false }
        let trigger = {
            if let service = NSSharingService(named: .sendViaAirDrop),
               service.canPerform(withItems: shareObjects) {
                service.perform(withItems: shareObjects)
            }
        }
        if Thread.isMainThread {
            trigger()
        } else {
            DispatchQueue.main.async(execute: trigger)
        }
        return true
    }

    /// Quick Look (`QLPreviewPanel`) 미리보기 호출.
    @discardableResult
    public func openQuickLook(itemIDs: [UUID]? = nil) -> Bool {
        let urls = resolveFileURLs(itemIDs: itemIDs)
        guard !urls.isEmpty else { return false }
        DispatchQueue.main.async {
            ShelfQuickLookController.shared.show(urls: urls)
        }
        return true
    }

    @discardableResult
    public func revealInFinder(id: UUID) -> Bool {
        guard let item = itemsSnapshot().first(where: { $0.id == id }),
              let url = item.fileURL,
              FileManager.default.fileExists(atPath: url.path) else {
            return false
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return true
    }

    // MARK: - GlobalEventTapHub Shake Monitoring

    public func startShakeMonitoring() {
        lock.lock()
        guard eventTapToken == nil else {
            lock.unlock()
            return
        }
        lock.unlock()

        let mask = GlobalEventTapHub.mask(for: [.leftMouseDragged, .leftMouseUp])
        let token = GlobalEventTapHub.shared.register(
            owner: Self.ownerID,
            eventsOfInterest: mask,
            priority: 40
        ) { [weak self] type, event in
            guard let self else { return Unmanaged.passUnretained(event) }
            if type == .leftMouseUp {
                self.shakeDetector.reset()
                return Unmanaged.passUnretained(event)
            }
            if type == .leftMouseDragged {
                let loc = event.location
                let now = CFAbsoluteTimeGetCurrent()
                self.lock.lock()
                let enabled = self.settings.shakeToOpen
                let sens = self.settings.shakeSensitivity
                let cb = self.onShakeDetected
                self.lock.unlock()

                if enabled
                    && self.shouldTriggerShake()
                    && self.shakeDetector.recordSample(x: loc.x, y: loc.y, timestamp: now, sensitivity: sens) {
                    DispatchQueue.main.async {
                        cb?(loc)
                    }
                }
            }
            return Unmanaged.passUnretained(event)
        }

        lock.lock()
        eventTapToken = token
        lock.unlock()
    }

    public func stopShakeMonitoring() {
        lock.lock()
        let token = eventTapToken
        eventTapToken = nil
        lock.unlock()
        if let token {
            GlobalEventTapHub.shared.unregister(token: token)
        }
        shakeDetector.reset()
    }

    /// 테스트·시뮬레이션용 흔들기 감지 검증 래퍼.
    public func feedDragSample(x: Double, y: Double, timestamp: TimeInterval) -> Bool {
        lock.lock()
        let sens = settings.shakeSensitivity
        lock.unlock()
        return shakeDetector.recordSample(x: x, y: y, timestamp: timestamp, sensitivity: sens)
    }

    public func emitHUD(_ notification: NotchHUDNotification) {
        lock.lock()
        let cb = onHUDNotification
        lock.unlock()
        DispatchQueue.main.async {
            cb?(notification)
        }
    }

    // MARK: - Local LAN One-Time File Share Server (getifaddrs + NWListener)

    /// `getifaddrs` 기반 로컬 LAN 활성 IPv4 인터페이스 목록.
    public func lanInterfaces() -> [LANInterfaceInfo] {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else {
            return []
        }
        defer { freeifaddrs(ifaddrPtr) }

        var results: [LANInterfaceInfo] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let ptr = cursor {
            let iface = ptr.pointee
            let flags = Int32(iface.ifa_flags)
            let isUp = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp && !isLoopback, let addr = iface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let res = getnameinfo(
                    addr,
                    socklen_t(addr.pointee.sa_len),
                    &host,
                    socklen_t(host.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if res == 0 {
                    let ip = String(cString: host)
                    let name = String(cString: iface.ifa_name)
                    if !ip.hasPrefix("169.254.") {
                        results.append(LANInterfaceInfo(interfaceName: name, ipAddress: ip))
                    }
                }
            }
            cursor = iface.ifa_next
        }
        // en0(Wi-Fi/Ethernet) 우선 정렬
        return results.sorted { lhs, rhs in
            if lhs.interfaceName == "en0" && rhs.interfaceName != "en0" { return true }
            if rhs.interfaceName == "en0" && lhs.interfaceName != "en0" { return false }
            return lhs.interfaceName < rhs.interfaceName
        }
    }

    public func currentLANSession() -> LANShareSession {
        let ifaces = lanInterfaces()
        let primaryIP = ifaces.first?.ipAddress ?? "127.0.0.1"
        lock.lock()
        let running = lanRunning
        let port = lanPort
        let token = lanToken
        let count = lanDownloadCount
        let fileNames = items.filter { $0.fileURL != nil }.map(\.title)
        lock.unlock()

        let url = (running && port > 0 && !token.isEmpty) ? "http://\(primaryIP):\(port)/\(token)" : ""
        return LANShareSession(
            isRunning: running,
            port: port,
            primaryIP: primaryIP,
            shareURL: url,
            token: token,
            sharedFileNames: fileNames,
            downloadCount: count,
            interfaces: ifaces
        )
    }

    @discardableResult
    public func startLANShare(preferredPort: UInt16 = 0) -> Result<LANShareSession, Error> {
        stopLANShare()
        // 24자 암호학적 난수 토큰 (브루트포스 차단)
        let token = Self.generateRandomToken(length: 24)
        let nwPort: NWEndpoint.Port = preferredPort > 0
            ? (NWEndpoint.Port(rawValue: preferredPort) ?? .any)
            : .any

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: nwPort)

            let readySem = DispatchSemaphore(value: 0)
            final class StateBox: @unchecked Sendable {
                var boundPort: UInt16 = 0
                var failure: Error?
                var signaled = false
            }
            let box = StateBox()

            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    if let p = listener.port?.rawValue {
                        box.boundPort = p
                        self?.lock.lock()
                        self?.lanPort = p
                        self?.lanRunning = true
                        self?.lock.unlock()
                    }
                    if !box.signaled {
                        box.signaled = true
                        readySem.signal()
                    }
                case .failed(let err):
                    box.failure = err
                    self?.lock.lock()
                    self?.lanRunning = false
                    self?.lock.unlock()
                    if !box.signaled {
                        box.signaled = true
                        readySem.signal()
                    }
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] conn in
                self?.handleLANConnection(conn, expectedToken: token)
            }

            lock.lock()
            self.listener = listener
            self.lanToken = token
            self.lanDownloadCount = 0
            lock.unlock()

            listener.start(queue: lanQueue)
            _ = readySem.wait(timeout: .now() + 1.5)

            if let failure = box.failure {
                stopLANShare()
                return .failure(NotchShelfError.lanServerFailed(failure.localizedDescription))
            }

            let session = currentLANSession()
            lock.lock()
            let cb = onLANSessionChanged
            lock.unlock()
            DispatchQueue.main.async { cb?(session) }
            return .success(session)
        } catch {
            return .failure(NotchShelfError.lanServerFailed(error.localizedDescription))
        }
    }

    public func stopLANShare() {
        lock.lock()
        let active = listener
        listener = nil
        lanRunning = false
        lanPort = 0
        lanToken = ""
        let cb = onLANSessionChanged
        lock.unlock()

        active?.cancel()
        let session = currentLANSession()
        DispatchQueue.main.async { cb?(session) }
    }

    public static func parseHTTPRequestPath(_ rawRequest: String) -> String? {
        guard let firstLine = rawRequest.split(separator: "\r\n", maxSplits: 1).first
            ?? rawRequest.split(separator: "\n", maxSplits: 1).first else {
            return nil
        }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" else { return nil }
        return String(parts[1])
    }

    public static func buildLANIndexHTML(token: String, files: [NotchShelfItem]) -> String {
        var rows = ""
        for (idx, item) in files.enumerated() {
            let safeName = item.title
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "'", with: "&#39;")
            let kb = max(1, item.sizeBytes / 1024)
            rows += """
            <div class="row"><div><div class="name">\(safeName)</div><div class="meta">\(kb) KB</div></div><a class="btn" href="/\(token)/file/\(idx)">Download</a></div>
            """
        }
        return """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Modiv LAN Shelf</title>
        <style>body{font-family:-apple-system,sans-serif;background:#0f1522;color:#f8fafc;margin:0;padding:24px}h1{font-size:20px;margin:0 0 16px}.card{max-width:560px;margin:0 auto;background:#1a2336;border-radius:16px;padding:18px}.row{display:flex;justify-content:space-between;align-items:center;padding:12px 0}.name{font-weight:600;font-size:14px}.meta{color:#94a3b8;font-size:12px;margin-top:2px}.btn{background:#2563eb;color:#fff;text-decoration:none;padding:8px 14px;border-radius:10px;font-size:13px;font-weight:600}</style></head>
        <body><div class="card"><h1>Modiv Drop Shelf · LAN</h1>\(rows)</div></body></html>
        """
    }

    private func handleLANConnection(_ conn: NWConnection, expectedToken: String) {
        conn.start(queue: lanQueue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            guard let self, let data, let reqStr = String(data: data, encoding: .utf8),
                  let path = Self.parseHTTPRequestPath(reqStr) else {
                self?.sendHTTPResponse(conn, status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
                return
            }

            let fileItems = self.itemsSnapshot().filter { $0.fileURL != nil }
            let cleanPath = path.split(separator: "?").first.map(String.init) ?? path
            let segments = cleanPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)

            // 상수 시간 토큰 비교로 타이밍 공격 및 무작위 경로 탐색 차단
            guard let suppliedToken = segments.first,
                  Self.constantTimeEquals(suppliedToken, expectedToken) else {
                self.sendHTTPResponse(conn, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
                return
            }

            if segments.count == 1 {
                let html = Self.buildLANIndexHTML(token: expectedToken, files: fileItems)
                self.sendHTTPResponse(
                    conn,
                    status: "200 OK",
                    contentType: "text/html; charset=utf-8",
                    extraHeaders: [
                        "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'"
                    ],
                    body: Data(html.utf8)
                )
                return
            }

            if segments.count == 3,
               segments[1] == "file",
               let idx = Int(segments[2]),
               idx >= 0, idx < fileItems.count,
               let fileURL = fileItems[idx].fileURL {
                let maxShareBytes: Int64 = 256 * 1024 * 1024
                let fileSize = Int64((try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                guard fileSize >= 0, fileSize <= maxShareBytes else {
                    self.sendHTTPResponse(conn, status: "413 Payload Too Large", contentType: "text/plain", body: Data("File exceeds 256 MB LAN share limit".utf8))
                    return
                }
                guard let fileData = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else {
                    self.sendHTTPResponse(conn, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
                    return
                }
                self.lock.lock()
                self.lanDownloadCount += 1
                let cb = self.onLANSessionChanged
                self.lock.unlock()
                let updated = self.currentLANSession()
                DispatchQueue.main.async { cb?(updated) }

                // CR/LF/따옴표/역슬래시 제거로 HTTP 응답 헤더 인젝션 완전 차단
                let safeFilename = Self.sanitizeContentDispositionFilename(fileURL.lastPathComponent)
                self.sendHTTPResponse(
                    conn,
                    status: "200 OK",
                    contentType: "application/octet-stream",
                    extraHeaders: ["Content-Disposition": "attachment; filename=\"\(safeFilename)\""],
                    body: fileData
                )
                return
            }

            self.sendHTTPResponse(conn, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
        }
    }

    public static func sanitizeContentDispositionFilename(_ raw: String) -> String {
        let stripped = raw
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "\\", with: "")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? "download" : stripped
    }

    public static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= (a[i] ^ b[i])
        }
        return diff == 0
    }

    private func sendHTTPResponse(
        _ conn: NWConnection,
        status: String,
        contentType: String,
        extraHeaders: [String: String] = [:],
        body: Data
    ) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "X-Content-Type-Options: nosniff\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "Connection: close\r\n"
        for (k, v) in extraHeaders {
            header += "\(k): \(v)\r\n"
        }
        header += "\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        conn.send(content: payload, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    // MARK: - Notch Media Controls (PrivateAPIGuards + ScriptingBridge/AppleScript Fallback)

    public func fetchNowPlaying() -> NotchMediaSnapshot {
        if let info = PrivateAPIGuards.shared.fetchNowPlaying(timeoutSeconds: 0.16),
           info.source == "mediaremote" && !info.title.isEmpty {
            return NotchMediaSnapshot(
                title: info.title,
                artist: info.artist,
                album: info.album,
                isPlaying: info.isPlaying,
                bundleID: info.bundleID,
                duration: info.duration,
                elapsed: info.elapsed,
                source: info.source
            )
        }
        if let scripted = queryRunningPlayerAppleEvents() {
            return scripted
        }
        if let fallback = PrivateAPIGuards.shared.fetchNowPlaying(timeoutSeconds: 0.08) {
            return NotchMediaSnapshot(
                title: fallback.title,
                artist: fallback.artist,
                album: fallback.album,
                isPlaying: fallback.isPlaying,
                bundleID: fallback.bundleID,
                duration: fallback.duration,
                elapsed: fallback.elapsed,
                source: fallback.source
            )
        }
        return NotchMediaSnapshot()
    }

    @discardableResult
    public func sendMediaCommand(_ command: PrivateAPIGuards.MediaRemoteCommand) -> Bool {
        if PrivateAPIGuards.shared.sendMediaCommand(command) {
            return true
        }
        return sendAppleEventMediaCommand(command)
    }

    private func queryRunningPlayerAppleEvents() -> NotchMediaSnapshot? {
        let players: [(bundleID: String, appName: String)] = [
            ("com.apple.Music", "Music"),
            ("com.spotify.client", "Spotify")
        ]
        for player in players {
            guard NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).first != nil else {
                continue
            }
            let src = """
            tell application "\(player.appName)"
                if player state is playing or player state is paused then
                    set tName to name of current track
                    set tArtist to artist of current track
                    set tAlbum to album of current track
                    set tPlaying to (player state is playing)
                    return tName & "||" & tArtist & "||" & tAlbum & "||" & (tPlaying as string)
                end if
            end tell
            """
            if let script = NSAppleScript(source: src) {
                var err: NSDictionary?
                let result = script.executeAndReturnError(&err)
                if err == nil, let raw = result.stringValue, !raw.isEmpty {
                    let parts = raw.components(separatedBy: "||")
                    if parts.count >= 4 {
                        return NotchMediaSnapshot(
                            title: parts[0],
                            artist: parts[1],
                            album: parts[2],
                            isPlaying: parts[3].lowercased() == "true",
                            bundleID: player.bundleID,
                            source: "scripting_bridge"
                        )
                    }
                }
            }
        }
        return nil
    }

    private func sendAppleEventMediaCommand(_ command: PrivateAPIGuards.MediaRemoteCommand) -> Bool {
        let verb: String
        switch command {
        case .play: verb = "play"
        case .pause: verb = "pause"
        case .togglePlayPause: verb = "playpause"
        case .stop: verb = "stop"
        case .nextTrack: verb = "next track"
        case .previousTrack: verb = "previous track"
        }
        let players: [(bundleID: String, appName: String)] = [
            ("com.apple.Music", "Music"),
            ("com.spotify.client", "Spotify")
        ]
        for player in players where NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).first != nil {
            let src = "tell application \"\(player.appName)\" to \(verb)"
            if let script = NSAppleScript(source: src) {
                var err: NSDictionary?
                script.executeAndReturnError(&err)
                if err == nil { return true }
            }
        }
        return false
    }

    // MARK: - Memory & Teardown

    public func estimatedMemoryBytes() -> UInt64 {
        lock.lock()
        let count = shelfState.shelves.reduce(0) { $0 + $1.items.count }
        let historyItemCount = recentShelves.reduce(0) { $0 + $1.items.count }
        let running = lanRunning
        lock.unlock()
        return UInt64((count + historyItemCount) * 512) + (running ? 196_608 : 32_768)
    }

    // MARK: - Watched Folder Auto-Add (Reference Only, Default Off)

    public var isWatchingFolder: Bool {
        lock.lock()
        defer { lock.unlock() }
        return watchStream != nil
    }

    public func startWatchFolderIfEnabled() {
        let current = currentSettings()
        syncWatchFolder(for: current)
    }

    @discardableResult
    public func startWatchingFolder(at folderURL: URL) -> Bool {
        let stdURL = folderURL.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: stdURL.path, isDirectory: &isDir),
              isDir.boolValue else {
            stopWatchFolder()
            return false
        }

        stopWatchFolder()
        let existing = ShelfWatchFolderLogic.snapshotExistingPaths(in: stdURL)
        lock.lock()
        watchState.beginWatching(directory: stdURL, initialExistingPaths: existing)
        lock.unlock()

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let paths = [stdURL.path] as CFArray
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
        )
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            Self.watchFSEventsCallback,
            &context,
            paths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.35,
            flags
        ) else {
            stopWatchFolder()
            return false
        }

        FSEventStreamSetDispatchQueue(stream, watchQueue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            stopWatchFolder()
            return false
        }

        lock.lock()
        watchStream = stream
        lock.unlock()
        return true
    }

    public func stopWatchFolder() {
        lock.lock()
        let stream = watchStream
        watchStream = nil
        watchState.stopWatching()
        lock.unlock()

        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    private func syncWatchFolder(for config: ShelfSettings) {
        guard config.watchFolderEnabled,
              let rawPath = config.watchFolderPath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawPath.isEmpty else {
            stopWatchFolder()
            return
        }
        let targetURL = URL(fileURLWithPath: rawPath, isDirectory: true).standardizedFileURL
        lock.lock()
        let alreadyWatchingSame = watchStream != nil && watchState.watchedDirectoryPath == targetURL.path
        lock.unlock()
        if !alreadyWatchingSame {
            _ = startWatchingFolder(at: targetURL)
        }
    }

    /// Initializes watched-folder state without starting FSEvents (for deterministic unit tests).
    func beginWatchSessionForTesting(directory: URL, existingPaths: Set<String>) {
        lock.lock()
        watchState.beginWatching(directory: directory, initialExistingPaths: existingPaths)
        lock.unlock()
    }

    /// Processes candidate URLs from the watched folder and adds eligible new files by reference only.
    @discardableResult
    public func handleWatchFolderEvents(_ urls: [URL]) -> [NotchShelfItem] {
        guard !urls.isEmpty else { return [] }
        lock.lock()
        let shelfPaths = Set(shelfState.shelves.flatMap { $0.items.compactMap(\.path) })
        let eligible = watchState.acceptNewCandidates(urls, alreadyOnShelfPaths: shelfPaths)
        lock.unlock()
        guard !eligible.isEmpty else { return [] }
        return addFileURLs(eligible)
    }

    private static let watchFSEventsCallback: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
        guard let info, numEvents > 0 else { return }
        let broker = Unmanaged<NotchShelfBroker>.fromOpaque(info).takeUnretainedValue()
        let cfArray = unsafeBitCast(eventPaths, to: CFArray.self)
        let count = CFArrayGetCount(cfArray)
        var urls: [URL] = []
        urls.reserveCapacity(count)
        for idx in 0..<count {
            if let raw = CFArrayGetValueAtIndex(cfArray, idx) {
                let path = unsafeBitCast(raw, to: CFString.self) as String
                urls.append(URL(fileURLWithPath: path))
            }
        }
        _ = broker.handleWatchFolderEvents(urls)
    }

    public func teardown() {
        stopShakeMonitoring()
        stopWatchFolder()
        stopLANShare()
        GlobalEventTapHub.shared.unregister(owner: Self.ownerID)
        DemandDrivenScheduler.shared.unregister(owner: Self.ownerID)
        lock.lock()
        shelfState = ShelfCollectionState.initialDefault()
        recentShelves.removeAll()
        lock.unlock()
    }

    // MARK: - Private Helpers

    private func resolveFileURLs(itemIDs: [UUID]?) -> [URL] {
        let all = itemsSnapshot()
        let filtered: [NotchShelfItem]
        if let itemIDs, !itemIDs.isEmpty {
            let idSet = Set(itemIDs)
            filtered = all.filter { idSet.contains($0.id) }
        } else {
            filtered = all
        }
        return filtered.compactMap(\.fileURL).filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func resolveShareObjects(itemIDs: [UUID]?) -> [Any] {
        let all = itemsSnapshot()
        let filtered: [NotchShelfItem]
        if let itemIDs, !itemIDs.isEmpty {
            let idSet = Set(itemIDs)
            filtered = all.filter { idSet.contains($0.id) }
        } else {
            filtered = all
        }
        var objects: [Any] = []
        for item in filtered {
            if let fileURL = item.fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
                objects.append(fileURL)
            } else if let urlStr = item.urlString, let url = URL(string: urlStr) {
                objects.append(url)
            } else if let text = item.textContent {
                objects.append(text)
            }
        }
        return objects
    }

    private func fileOrDirectorySize(at url: URL) -> UInt64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
        }
        var total: UInt64 = 0
        if let en = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]) {
            var inspected = 0
            for case let child as URL in en {
                inspected += 1
                if inspected > 500 { break }
                if let rv = try? child.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                   rv.isRegularFile == true, let sz = rv.fileSize {
                    total += UInt64(max(0, sz))
                }
            }
        }
        return total
    }

    private func uniqueFileURL(in directory: URL, preferredName: String) -> URL {
        let fm = FileManager.default
        let base = directory.appendingPathComponent(preferredName)
        if !fm.fileExists(atPath: base.path) { return base }
        let ext = base.pathExtension
        let stem = base.deletingPathExtension().lastPathComponent
        for i in 2...999 {
            let candidateName = ext.isEmpty ? "\(stem)-\(i)" : "\(stem)-\(i).\(ext)"
            let candidate = directory.appendingPathComponent(candidateName)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return directory.appendingPathComponent("\(UUID().uuidString).\(ext)")
    }

    private static func generateRandomToken(length: Int) -> String {
        let chars = Array("abcdefghjkmnpqrstuvwxyz23456789")
        var out = ""
        out.reserveCapacity(length)
        for _ in 0..<length {
            let idx = Int(arc4random_uniform(UInt32(chars.count)))
            out.append(chars[idx])
        }
        return out
    }

    private func encodeJSON<T: Encodable>(_ value: T) -> String? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
