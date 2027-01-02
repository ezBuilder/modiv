import UniformTypeIdentifiers
import AppKit
import Foundation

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

public enum NotchHUDKind: String, Codable, Sendable, CaseIterable {
    case volume
    case brightness
    case ddcBrightness
    case airpods
    case keepAwake
    case focusTimer
    case lanShare
    case shelfDrop
    case download
    case conversion
    case update
}

public enum NotchLiveActivityKind: String, Codable, Sendable, CaseIterable {
    case download
    case conversion
    case update
    case transfer
    case notification

    public var iconSymbol: String {
        switch self {
        case .download: return "arrow.down.circle.fill"
        case .conversion: return "arrow.triangle.2.circlepath"
        case .update: return "arrow.down.app.fill"
        case .transfer: return "wifi"
        case .notification: return "bell.badge.fill"
        }
    }
}

/// Live progress / notification item surfaced in both the collapsed Notch Pill and expanded Notch Box.
public struct NotchLiveActivity: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var kind: NotchLiveActivityKind
    public var title: String
    public var subtitle: String
    /// Progress in 0.0...1.0 when determinate; nil when indeterminate or pure notification.
    public var progress: Double?
    public var isCompleted: Bool
    public var isFailed: Bool
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        kind: NotchLiveActivityKind,
        title: String,
        subtitle: String = "",
        progress: Double? = nil,
        isCompleted: Bool = false,
        isFailed: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.progress = progress.map { max(0.0, min(1.0, $0)) }
        self.isCompleted = isCompleted
        self.isFailed = isFailed
        self.updatedAt = updatedAt
    }

    public var progressPercent: Int? {
        guard let progress else { return nil }
        return Int((progress * 100.0).rounded())
    }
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
    public let artworkData: Data?
    public let artworkURL: String?

    public var hasTrack: Bool { !title.isEmpty }

    public var progressFraction: Double {
        guard duration > 0.5 else { return 0 }
        return max(0, min(1, elapsed / duration))
    }

    public init(
        title: String = "",
        artist: String = "",
        album: String = "",
        isPlaying: Bool = false,
        bundleID: String? = nil,
        duration: Double = 0,
        elapsed: Double = 0,
        source: String = "none",
        artworkData: Data? = nil,
        artworkURL: String? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.isPlaying = isPlaying
        self.bundleID = bundleID
        self.duration = duration
        self.elapsed = elapsed
        self.source = source
        self.artworkData = artworkData
        self.artworkURL = artworkURL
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
    public var edgeDockEnabled: Bool
    public var edgeDockEdge: ShelfScreenEdge
    public var edgeDockPreferredScreenID: String?
    public var edgeDockVerticalFraction: Double
    public var notchDisplayScope: NotchDisplayScope
    public var notchFallbackStyle: NotchFallbackStyle
    public var notchAutoHideOnFullscreen: Bool
    public var notchHoverDelayMs: Int
    public var notchPinned: Bool
    public var notchAlwaysShowIdlePill: Bool
    public var notchFavoriteActions: [String]

    public static let defaultFavoriteActions: [String] = [
        "capture_area",
        "quick_ocr",
        "keep_awake",
        "pure_paste",
        "dark_mode"
    ]

    public var edgeDockPreferences: ShelfEdgeDockPreferences {
        ShelfEdgeDockPreferences(
            enabled: edgeDockEnabled,
            edge: edgeDockEdge,
            preferredScreenID: edgeDockPreferredScreenID,
            verticalFraction: edgeDockVerticalFraction
        )
    }

    public var notchTimingConfig: NotchBoxTimingConfig {
        NotchBoxTimingConfig(
            hoverEnterDelay: Double(max(60, min(300, notchHoverDelayMs))) / 1000.0
        )
    }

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
        case edgeDockEnabled
        case edgeDockEdge
        case edgeDockPreferredScreenID
        case edgeDockVerticalFraction
        case notchDisplayScope
        case notchFallbackStyle
        case notchAutoHideOnFullscreen
        case notchHoverDelayMs
        case notchPinned
        case notchAlwaysShowIdlePill
        case notchFavoriteActions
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
        watchFolderPath: String? = nil,
        edgeDockEnabled: Bool = false,
        edgeDockEdge: ShelfScreenEdge = .right,
        edgeDockPreferredScreenID: String? = nil,
        edgeDockVerticalFraction: Double = ShelfEdgeDockPreferences.defaultVerticalFraction,
        notchDisplayScope: NotchDisplayScope = .pointerScreen,
        notchFallbackStyle: NotchFallbackStyle = .floatingIsland,
        notchAutoHideOnFullscreen: Bool = true,
        notchHoverDelayMs: Int = 200,
        notchPinned: Bool = false,
        notchAlwaysShowIdlePill: Bool = true,
        notchFavoriteActions: [String] = ShelfSettings.defaultFavoriteActions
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
        self.edgeDockEnabled = edgeDockEnabled
        self.edgeDockEdge = edgeDockEdge
        let trimmedScreenID = edgeDockPreferredScreenID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.edgeDockPreferredScreenID = (trimmedScreenID?.isEmpty == false) ? trimmedScreenID : nil
        self.edgeDockVerticalFraction = ShelfEdgeDockLayout.clampVerticalFraction(edgeDockVerticalFraction)
        self.notchDisplayScope = notchDisplayScope
        self.notchFallbackStyle = notchFallbackStyle
        self.notchAutoHideOnFullscreen = notchAutoHideOnFullscreen
        self.notchHoverDelayMs = max(60, min(300, notchHoverDelayMs))
        self.notchPinned = notchPinned
        self.notchAlwaysShowIdlePill = notchAlwaysShowIdlePill
        self.notchFavoriteActions = notchFavoriteActions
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
        self.edgeDockEnabled = try c.decodeIfPresent(Bool.self, forKey: .edgeDockEnabled) ?? false
        self.edgeDockEdge = try c.decodeIfPresent(ShelfScreenEdge.self, forKey: .edgeDockEdge) ?? .right
        let decodedScreenID = try c.decodeIfPresent(String.self, forKey: .edgeDockPreferredScreenID)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.edgeDockPreferredScreenID = (decodedScreenID?.isEmpty == false) ? decodedScreenID : nil
        let rawFraction = try c.decodeIfPresent(Double.self, forKey: .edgeDockVerticalFraction)
            ?? ShelfEdgeDockPreferences.defaultVerticalFraction
        self.edgeDockVerticalFraction = ShelfEdgeDockLayout.clampVerticalFraction(rawFraction)
        self.notchDisplayScope = try c.decodeIfPresent(NotchDisplayScope.self, forKey: .notchDisplayScope) ?? .pointerScreen
        self.notchFallbackStyle = try c.decodeIfPresent(NotchFallbackStyle.self, forKey: .notchFallbackStyle) ?? .floatingIsland
        self.notchAutoHideOnFullscreen = try c.decodeIfPresent(Bool.self, forKey: .notchAutoHideOnFullscreen) ?? true
        let rawDelay = try c.decodeIfPresent(Int.self, forKey: .notchHoverDelayMs) ?? 200
        self.notchHoverDelayMs = max(60, min(300, rawDelay))
        self.notchPinned = try c.decodeIfPresent(Bool.self, forKey: .notchPinned) ?? false
        self.notchAlwaysShowIdlePill = try c.decodeIfPresent(Bool.self, forKey: .notchAlwaysShowIdlePill) ?? true
        self.notchFavoriteActions = try c.decodeIfPresent([String].self, forKey: .notchFavoriteActions) ?? ShelfSettings.defaultFavoriteActions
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
