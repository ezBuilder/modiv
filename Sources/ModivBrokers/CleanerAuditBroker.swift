import AppKit
import CoreServices
import Foundation

public struct InstalledAppSummary: Identifiable, Sendable, Codable, Equatable {
    public var id: String { bundleID }
    public let name: String
    public let bundleID: String
    public let path: String
    public let sizeBytes: UInt64
    public let version: String
    public let sparkleFeedURL: String?

    public init(
        name: String,
        bundleID: String,
        path: String,
        sizeBytes: UInt64,
        version: String = "",
        sparkleFeedURL: String? = nil
    ) {
        self.name = name
        self.bundleID = bundleID
        self.path = path
        self.sizeBytes = sizeBytes
        self.version = version
        self.sparkleFeedURL = sparkleFeedURL
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "name": name,
            "bundle_id": bundleID,
            "path": path,
            "size_bytes": sizeBytes,
            "size_mb": ((Double(sizeBytes) / 1_048_576.0) * 10).rounded() / 10,
            "version": version
        ]
        if let sparkleFeedURL { dict["sparkle_feed_url"] = sparkleFeedURL }
        return dict
    }
}

public struct AppArtifactEntry: Identifiable, Sendable, Codable, Equatable {
    // Stored/comparison category values are preserved verbatim for legacy JSON compatibility.
    public static let categoryAppBundle = "앱 본체 (.app)"
    public static let categorySystemLaunchAgents = "시스템 LaunchAgents"
    public static let categorySystemLaunchDaemons = "시스템 LaunchDaemons"
    public static let categorySystemApplicationSupport = "시스템 Application Support"
    public static let categorySystemPreferences = "시스템 Preferences"
    public static let categorySystemDaemonSupport = "시스템 데몬 지원"
    public static let categorySystemSettings = "시스템 설정"
    public static let categoryCompanionUtility = "동반 유틸리티"
    public static let categoryCompanionDriver = "동반 드라이버"

    public var id: String { path }
    public let category: String
    public let path: String
    public let sizeBytes: UInt64

    public init(category: String, path: String, sizeBytes: UInt64) {
        self.category = category
        self.path = path
        self.sizeBytes = sizeBytes
    }

    public var categoryLocalizationKey: String? {
        Self.localizationKey(forCategory: category)
    }

    public func localizedCategory(using localize: (String) -> String) -> String {
        guard let key = categoryLocalizationKey else { return category }
        return localize(key)
    }

    public static func localizationKey(forCategory rawCategory: String) -> String? {
        switch rawCategory {
        case categoryAppBundle: return "cleaner.category.app_bundle"
        case categorySystemLaunchAgents: return "cleaner.category.system_launch_agents"
        case categorySystemLaunchDaemons: return "cleaner.category.system_launch_daemons"
        case categorySystemApplicationSupport: return "cleaner.category.system_app_support"
        case categorySystemPreferences: return "cleaner.category.system_preferences"
        case categorySystemDaemonSupport: return "cleaner.category.system_daemon_support"
        case categorySystemSettings: return "cleaner.category.system_settings"
        case categoryCompanionUtility: return "cleaner.category.companion_utility"
        case categoryCompanionDriver: return "cleaner.category.companion_driver"
        default: return nil
        }
    }

    public func toDictionary() -> [String: Any] {
        [
            "category": category,
            "path": path,
            "size_bytes": sizeBytes,
            "size_mb": ((Double(sizeBytes) / 1_048_576.0) * 100).rounded() / 100
        ]
    }
}

public struct OrphanedLeftoverEntry: Identifiable, Sendable, Codable, Equatable {
    public var id: String { path }
    public let bundleID: String
    public let category: String
    public let path: String
    public let sizeBytes: UInt64

    public init(bundleID: String, category: String, path: String, sizeBytes: UInt64) {
        self.bundleID = bundleID
        self.category = category
        self.path = path
        self.sizeBytes = sizeBytes
    }
}

public struct TrashSentinelEvent: Identifiable, Sendable, Codable, Equatable {
    public let id: UUID
    public let appName: String
    public let bundleID: String
    public let trashedAppPath: String
    public let detectedAt: Date
    public let leftovers: [AppArtifactEntry]
    public let totalLeftoverBytes: UInt64

    public init(
        id: UUID = UUID(),
        appName: String,
        bundleID: String,
        trashedAppPath: String,
        detectedAt: Date = Date(),
        leftovers: [AppArtifactEntry]
    ) {
        self.id = id
        self.appName = appName
        self.bundleID = bundleID
        self.trashedAppPath = trashedAppPath
        self.detectedAt = detectedAt
        self.leftovers = leftovers
        self.totalLeftoverBytes = leftovers.reduce(UInt64(0)) { $0 &+ $1.sizeBytes }
    }
}

public enum DeveloperCacheKind: String, Sendable, Codable, CaseIterable {
    case xcodeDerivedData
    case xcodeDeviceSupport
    case coreSimulatorCaches
    case xcodeArchives
    case homebrewCache
    case npmCache
    case pnpmStore
    case yarnCache
    case cargoCache
    case gradleCache
    case cocoaPodsCache

    public var titleLocalizationKey: String {
        "cleaner.devcache.\(rawValue).title"
    }

    public var ssdRebuildWarningLocalizationKey: String {
        "cleaner.devcache.\(rawValue).warning"
    }
}

public struct DeveloperCacheEntry: Identifiable, Sendable, Codable, Equatable {
    public let id: String
    public let kind: DeveloperCacheKind
    public let titleKo: String
    public let titleEn: String
    public let path: String
    public let sizeBytes: UInt64
    public let defaultSelected: Bool
    public let ssdRebuildWarningKo: String
    public let ssdRebuildWarningEn: String

    public init(
        kind: DeveloperCacheKind,
        titleKo: String,
        titleEn: String,
        path: String,
        sizeBytes: UInt64,
        ssdRebuildWarningKo: String,
        ssdRebuildWarningEn: String
    ) {
        self.id = kind.rawValue
        self.kind = kind
        self.titleKo = titleKo
        self.titleEn = titleEn
        self.path = path
        self.sizeBytes = sizeBytes
        self.defaultSelected = false // 안전 가드: 개발자 캐시는 항상 기본 미선택
        self.ssdRebuildWarningKo = ssdRebuildWarningKo
        self.ssdRebuildWarningEn = ssdRebuildWarningEn
    }

    public var titleLocalizationKey: String { kind.titleLocalizationKey }
    public var ssdRebuildWarningLocalizationKey: String { kind.ssdRebuildWarningLocalizationKey }
}

public struct LaunchAgentEntry: Identifiable, Sendable, Codable, Equatable {
    public var id: String { plistPath }
    public let label: String
    public let program: String
    public let plistPath: String
    public let isUserScope: Bool
    public let runAtLoad: Bool
    public let isDisabled: Bool

    public init(
        label: String,
        program: String,
        plistPath: String,
        isUserScope: Bool,
        runAtLoad: Bool,
        isDisabled: Bool
    ) {
        self.label = label
        self.program = program
        self.plistPath = plistPath
        self.isUserScope = isUserScope
        self.runAtLoad = runAtLoad
        self.isDisabled = isDisabled
    }
}

public enum AppUpdateSource: String, Sendable, Codable, Equatable {
    case sparkle
    case homebrewCask
    case localOnly
}

public struct AppUpdateCheckEntry: Identifiable, Sendable, Codable, Equatable {
    public var id: String { bundleID }
    public let appName: String
    public let bundleID: String
    public let appPath: String
    public let currentVersion: String
    public let latestVersion: String?
    public let source: AppUpdateSource
    public let feedURL: String?
    public let caskToken: String?
    public let hasUpdate: Bool
    public let checkedAt: Date

    public init(
        appName: String,
        bundleID: String,
        appPath: String,
        currentVersion: String,
        latestVersion: String? = nil,
        source: AppUpdateSource,
        feedURL: String? = nil,
        caskToken: String? = nil,
        hasUpdate: Bool = false,
        checkedAt: Date = Date()
    ) {
        self.appName = appName
        self.bundleID = bundleID
        self.appPath = appPath
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.source = source
        self.feedURL = feedURL
        self.caskToken = caskToken
        self.hasUpdate = hasUpdate
        self.checkedAt = checkedAt
    }
}

/// CleanMyMac + Pearcleaner + Mole + Latest 통합 네이티브 클리너·감사 브로커.
/// - 8개 사용자 라이브러리 영역 잔여물 정밀 스캔 (Group Containers·개인 문서 보호 불변식 강제)
/// - FSEvents 기반 `~/.Trash` 휴지통 Sentinel
/// - 고아 잔여물, 개발자 대용량 캐시(기본 미선택 안전 가드), LaunchAgents, Sparkle/Homebrew Cask 업데이트 확인
public final class CleanerAuditBroker: @unchecked Sendable {
    public static let shared = CleanerAuditBroker()

    private let applicationsDir: URL
    private let libraryDir: URL
    private let diskScanner: DiskMapScanner
    public let safetyGuard: CleanerSafetyGuard
    public let trashEngine: CleanerSafeTrashEngine
    public let duplicateScanner: CleanerDuplicateScanner
    public let similarPhotoScanner: CleanerSimilarPhotoScanner
    private let launchctlRunner: CleanerLaunchctlRunner
    private let appTerminator: CleanerAppTerminator
    private let adminTrashPerformer: CleanerAdminTrashPerformer
    private let trashDirectory: URL

    private let sentinelLock = NSLock()
    private var fsEventStream: FSEventStreamRef?
    private let sentinelQueue = DispatchQueue(label: "app.ezbuilder.modiv.trash.sentinel", qos: .utility)
    private var sentinelCallback: (@Sendable (TrashSentinelEvent) -> Void)?
    private var sentinelTrashDir: URL
    private var reportedTrashedApps: Set<String> = []
    private var recentSentinelEvents: [TrashSentinelEvent] = []

    /// 8개 허용 사용자 라이브러리 잔여물 영역 (Group Containers는 절대 포함하지 않음)
    public static let allowedLibrarySubdirs: [String] = [
        "Application Support",
        "Caches",
        "Preferences",
        "Logs",
        "HTTPStorages",
        "Saved Application State",
        "Containers",
        "WebKit"
    ]

    public init(
        applicationsDir: URL = URL(fileURLWithPath: "/Applications"),
        libraryDir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library"),
        diskScanner: DiskMapScanner = .shared,
        runningAppProvider: CleanerRunningAppProvider = WorkspaceRunningAppProvider(),
        trashPerformer: CleanerTrashPerformer = SystemTrashPerformer(),
        undoStore: CleanerUndoStore = CleanerUndoStore(),
        launchctlRunner: CleanerLaunchctlRunner = SystemLaunchctlRunner(),
        appTerminator: CleanerAppTerminator? = nil,
        adminTrashPerformer: CleanerAdminTrashPerformer = AppleScriptAdminTrashPerformer(),
        trashDirectory: URL? = nil
    ) {
        self.applicationsDir = applicationsDir
        self.libraryDir = libraryDir
        self.diskScanner = diskScanner
        let derivedHome = libraryDir.deletingLastPathComponent().standardizedFileURL
        let guardObj = CleanerSafetyGuard(
            homeDirectory: derivedHome,
            runningAppProvider: runningAppProvider
        )
        self.safetyGuard = guardObj
        self.trashEngine = CleanerSafeTrashEngine(
            safetyGuard: guardObj,
            trashPerformer: trashPerformer,
            undoStore: undoStore
        )
        self.duplicateScanner = CleanerDuplicateScanner(safetyGuard: guardObj)
        self.similarPhotoScanner = CleanerSimilarPhotoScanner(safetyGuard: guardObj)
        self.launchctlRunner = launchctlRunner
        self.appTerminator = appTerminator ?? SystemCleanerAppTerminator(launchctlRunner: launchctlRunner)
        self.adminTrashPerformer = adminTrashPerformer
        let resolvedTrash = (trashDirectory ?? derivedHome.appendingPathComponent(".Trash")).standardizedFileURL
        self.trashDirectory = resolvedTrash
        self.sentinelTrashDir = resolvedTrash
    }

    deinit {
        stopTrashSentinel()
    }

    // MARK: - 1. Installed Applications & 8-Area Leftovers

    public func scanApplications(limit: Int = 80) -> [InstalledAppSummary] {
        let userApps = libraryDir.deletingLastPathComponent().appendingPathComponent("Applications")
        let searchDirs = applicationsDir.path == "/Applications" ? [applicationsDir, userApps] : [applicationsDir]

        var seenIDs = Set<String>()
        var results: [InstalledAppSummary] = []

        for dir in searchDirs {
            for url in Self.appBundleURLs(in: dir) {
                let bundle = Bundle(url: url)
                let bundleID = bundle?.bundleIdentifier ?? ""
                guard !bundleID.isEmpty, !seenIDs.contains(bundleID) else { continue }
                seenIDs.insert(bundleID)

                let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                let version = (bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
                    ?? (bundle?.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
                    ?? ""
                let feedURL = bundle?.object(forInfoDictionaryKey: "SUFeedURL") as? String
                let size = diskScanner.fastDirectorySize(at: url, maxEntries: 15_000)

                results.append(InstalledAppSummary(
                    name: name,
                    bundleID: bundleID,
                    path: url.path,
                    sizeBytes: size,
                    version: version,
                    sparkleFeedURL: feedURL
                ))
                if results.count >= limit { break }
            }
            if results.count >= limit { break }
        }
        results.sort { $0.sizeBytes > $1.sizeBytes }
        return results
    }

    /// 번들 ID 기반 앱 본체(.app) + ~/Library 9개 영역 + /Library 시스템 잔여물(LaunchAgents/Daemons/Application Support) 실측.
    /// 공유 Group Containers 및 개인 문서(Documents/Desktop/Downloads), 이름이 비슷한 다른 앱 데이터는 절대 포함하지 않음.
    public func inspectApp(bundleID: String, appName: String? = nil, appPath: String? = nil) -> [AppArtifactEntry] {
        guard !bundleID.isEmpty else { return [] }
        let fm = FileManager.default
        let lowerID = bundleID.lowercased()
        let otherInstalledBundleIDs = collectAllInstalledBundleIDs().subtracting([lowerID])
        var found: [AppArtifactEntry] = []
        var seenPaths = Set<String>()

        func appendIfValid(category: String, url: URL) {
            let std = url.standardizedFileURL.path
            guard !seenPaths.contains(std), !isProtectedPath(std), fm.fileExists(atPath: std) else { return }
            seenPaths.insert(std)
            let size = diskScanner.fastDirectorySize(at: url, maxEntries: 15_000)
            found.append(AppArtifactEntry(category: category, path: std, sizeBytes: size))
        }

        // 0. 앱 본체 (.app)
        if let appPath, !appPath.isEmpty, lowerID != "app.ezbuilder.modiv" {
            appendIfValid(category: AppArtifactEntry.categoryAppBundle, url: URL(fileURLWithPath: appPath))

            // 이름이 번들 ID와 달라도 이 앱의 실행 파일을 띄우는 launchd 등록은 함께 지운다.
            let launchDirs: [(label: String, url: URL)] = [
                ("LaunchAgents", libraryDir.appendingPathComponent("LaunchAgents")),
                (AppArtifactEntry.categorySystemLaunchAgents, URL(fileURLWithPath: "/Library/LaunchAgents")),
                (AppArtifactEntry.categorySystemLaunchDaemons, URL(fileURLWithPath: "/Library/LaunchDaemons"))
            ]
            for launchDir in launchDirs {
                let items = (try? fm.contentsOfDirectory(at: launchDir.url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                for item in items where Self.launchdPlist(at: item, runsInside: appPath) {
                    appendIfValid(category: launchDir.label, url: item)
                }
            }
        }

        // 1. 사용자 ~/Library 8개 영역 + LaunchAgents
        let userSubdirs = Self.allowedLibrarySubdirs + ["LaunchAgents"]
        for subdir in userSubdirs {
            let base = libraryDir.appendingPathComponent(subdir)
            guard let items = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for item in items {
                if CleanerAppMatching.artifactBelongsToApp(
                    fileName: item.lastPathComponent,
                    targetBundleID: bundleID,
                    targetAppName: appName,
                    otherInstalledBundleIDs: otherInstalledBundleIDs
                ) {
                    appendIfValid(category: subdir, url: item)
                }
            }
        }

        // 2. 시스템 /Library 영역 (LaunchAgents / LaunchDaemons / Application Support / Preferences)
        let systemTargets: [(label: String, path: String)] = [
            (AppArtifactEntry.categorySystemLaunchAgents, "/Library/LaunchAgents"),
            (AppArtifactEntry.categorySystemLaunchDaemons, "/Library/LaunchDaemons"),
            (AppArtifactEntry.categorySystemApplicationSupport, "/Library/Application Support"),
            (AppArtifactEntry.categorySystemPreferences, "/Library/Preferences")
        ]
        for target in systemTargets {
            let base = URL(fileURLWithPath: target.path)
            guard let items = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for item in items {
                if CleanerAppMatching.artifactBelongsToApp(
                    fileName: item.lastPathComponent,
                    targetBundleID: bundleID,
                    targetAppName: appName,
                    otherInstalledBundleIDs: otherInstalledBundleIDs
                ) {
                    appendIfValid(category: target.label, url: item)
                }
            }
        }

        // Logi Options+ 전용 시스템 서브폴더 및 동반 유틸리티/에이전트 전수 탐지
        if lowerID.contains("logi.optionsplus") || lowerID.contains("logi.pluginservice") {
            let logiPaths = [
                (AppArtifactEntry.categorySystemDaemonSupport, "/Library/Application Support/Logitech.localized/LogiOptionsPlus"),
                (AppArtifactEntry.categorySystemSettings, "/Library/Application Support/Logitech.localized/LogiOptionsPlus.app"),
                (AppArtifactEntry.categorySystemDaemonSupport, "/Library/Application Support/Logitech.localized/LogiRightSightForWebcams"),
                (AppArtifactEntry.categoryCompanionUtility, "/Applications/Utilities/LogiPluginService.app"),
                (AppArtifactEntry.categoryCompanionDriver, "/Applications/Utilities/Logi Options+ Driver Installer.bundle"),
                (AppArtifactEntry.categorySystemLaunchAgents, "/Library/LaunchAgents/com.logitech.LogiRightSight.Agent.plist")
            ]
            for (label, p) in logiPaths {
                appendIfValid(category: label, url: URL(fileURLWithPath: p))
            }
        }

        // 3. /Applications/Utilities 동반 헬퍼 앱 탐지 (정확한 번들 ID/이름 매칭만 허용)
        let utilsDir = URL(fileURLWithPath: "/Applications/Utilities")
        if let utilItems = try? fm.contentsOfDirectory(at: utilsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for item in utilItems {
                let itemBundleID = Bundle(url: item)?.bundleIdentifier?.lowercased()
                let matchesExactBundle = (itemBundleID == lowerID)
                let matchesName = CleanerAppMatching.artifactBelongsToApp(
                    fileName: item.deletingPathExtension().lastPathComponent,
                    targetBundleID: bundleID,
                    targetAppName: appName,
                    otherInstalledBundleIDs: otherInstalledBundleIDs
                )
                if matchesExactBundle || matchesName {
                    appendIfValid(category: AppArtifactEntry.categoryCompanionUtility, url: item)
                }
            }
        }

        found.sort { a, b in
            if a.category == AppArtifactEntry.categoryAppBundle && b.category != AppArtifactEntry.categoryAppBundle { return true }
            if b.category == AppArtifactEntry.categoryAppBundle && a.category != AppArtifactEntry.categoryAppBundle { return false }
            return a.sizeBytes > b.sizeBytes
        }
        return found
    }

    // MARK: - 2. Protected Path Invariant & Safe Trash

    /// 보호 경로 불변식: Group Containers, Documents, Desktop, Downloads, 시스템 루트, Modiv 볼트 및 심볼릭 링크 탈출 차단.
    public func isProtectedPath(_ rawPath: String) -> Bool {
        safetyGuard.isProtectedOrSymlinkEscape(rawPath, protectUserDocumentSubtrees: true) != nil
    }

    /// 허용된 ~/Library 8개 하위 경로만 안전하게 휴지통으로 이동 (보호 경로·심볼릭 링크 탈출·실행 중 앱·TOCTOU 차단).
    public func trashPaths(_ paths: [String], targetBundleID: String? = nil) -> [String: Any] {
        let allowedRoots = Self.allowedLibrarySubdirs.map {
            libraryDir.appendingPathComponent($0).standardizedFileURL
        }
        let otherBundleIDs = targetBundleID.map {
            collectAllInstalledBundleIDs().subtracting([$0.lowercased()])
        } ?? []

        let requests = paths.map { rawPath in
            CleanerPreviewRequestItem(
                path: rawPath,
                category: "Library",
                reason: "App leftover or cache",
                targetBundleID: targetBundleID
            )
        }
        let plan = trashEngine.buildPreview(
            requests: requests,
            allowedRoots: allowedRoots,
            otherInstalledBundleIDs: otherBundleIDs,
            protectUserDocumentSubtrees: true
        )
        let report = trashEngine.execute(plan: plan)

        let trashed = report.trashed.map(\.originalPath)
        var blocked: [String] = []
        var failed = report.failed.map(\.path)
        for skipped in report.skipped {
            if case .missingAtExecution = skipped.reason {
                failed.append(skipped.path)
            } else {
                blocked.append(skipped.path)
            }
        }
        let freedBytes = report.reclaimedBytes

        return [
            "ok": failed.isEmpty && blocked.isEmpty,
            "trashed": trashed,
            "blocked": blocked,
            "failed": failed,
            "freed_bytes": freedBytes,
            "freed_mb": ((Double(freedBytes) / 1_048_576.0) * 100).rounded() / 100
        ]
    }

    // MARK: - 2B. Preview, Safe Execute, Undo Restore & Duplicate Scanner API

    public func buildDeletionPreview(
        requests: [CleanerPreviewRequestItem],
        allowedRoots: [URL]? = nil,
        protectUserDocumentSubtrees: Bool = false,
        duplicateGroupTotalCounts: [String: Int] = [:]
    ) -> CleanerDeletionPlan {
        let installed = collectAllInstalledBundleIDs()
        return trashEngine.buildPreview(
            requests: requests,
            allowedRoots: allowedRoots,
            otherInstalledBundleIDs: installed,
            protectUserDocumentSubtrees: protectUserDocumentSubtrees,
            duplicateGroupTotalCounts: duplicateGroupTotalCounts
        )
    }

    public func executeDeletionPlan(_ plan: CleanerDeletionPlan) -> CleanerExecutionReport {
        trashEngine.execute(plan: plan)
    }

    public func restoreTrashRecord(id: String) -> CleanerRestoreOutcome {
        trashEngine.restore(recordID: id)
    }

    public func restoreTrashBatch(batchID: String) -> CleanerRestoreReport {
        trashEngine.restoreBatch(batchID: batchID)
    }

    public func allTrashRecords() -> [CleanerTrashRecord] {
        trashEngine.undoStore.allRecords()
    }

    public func exportUndoHistoryJSON() -> Data? {
        try? trashEngine.undoStore.exportJSONData()
    }

    public func importUndoHistoryJSON(_ data: Data) {
        try? trashEngine.undoStore.importJSONData(data)
    }

    public func scanDuplicatesAndLargeFiles(
        rootURL: URL,
        minDuplicateBytes: UInt64 = 1_024,
        minLargeFileBytes: UInt64 = 50 * 1_024 * 1_024,
        maxLargeFiles: Int = 100,
        cancellation: CleanerScanCancellation = CleanerScanCancellation(),
        onProgress: ((DuplicateScanProgress) -> Void)? = nil
    ) -> DuplicateScanResult {
        duplicateScanner.scan(
            rootURL: rootURL,
            minDuplicateBytes: minDuplicateBytes,
            minLargeFileBytes: minLargeFileBytes,
            maxLargeFiles: maxLargeFiles,
            cancellation: cancellation,
            onProgress: onProgress
        )
    }

    public func scanSimilarPhotos(
        rootURL: URL,
        maxHammingDistance: Int = CleanerPerceptualHash.defaultMaxHammingDistance,
        maxFiles: Int = 50_000,
        cancellation: CleanerScanCancellation = CleanerScanCancellation(),
        onProgress: ((SimilarPhotoScanProgress) -> Void)? = nil
    ) -> SimilarPhotoScanResult {
        similarPhotoScanner.scan(
            rootURL: rootURL,
            maxHammingDistance: maxHammingDistance,
            maxFiles: maxFiles,
            cancellation: cancellation,
            onProgress: onProgress
        )
    }

    /// 앱 완전 삭제 허용 루트 목록 (사용자 라이브러리 + LaunchAgents + 앱 설치 경로 + 시스템 라이브러리)
    private func uninstallAllowedRoots() -> [URL] {
        let userHome = libraryDir.deletingLastPathComponent().standardizedFileURL
        let userAllowedRoots = (Self.allowedLibrarySubdirs + ["LaunchAgents"]).map {
            libraryDir.appendingPathComponent($0).standardizedFileURL
        }
        let appRoots = [
            applicationsDir.standardizedFileURL,
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Applications/Utilities"),
            userHome.appendingPathComponent("Applications").standardizedFileURL
        ]
        let systemAllowedRoots = [
            URL(fileURLWithPath: "/Library/LaunchAgents"),
            URL(fileURLWithPath: "/Library/LaunchDaemons"),
            URL(fileURLWithPath: "/Library/Application Support"),
            URL(fileURLWithPath: "/Library/Preferences")
        ]
        return userAllowedRoots + appRoots + systemAllowedRoots
    }

    /// 앱 완전 삭제 실행 전 미리보기 계획을 생성한다.
    /// - 8회차 보호 검사(보호 경로, 제어문자, 심볼릭 링크 탈출, 다른 설치 앱 소속, 허용 루트)와 파일 지문(TOCTOU)을 기록한다.
    /// - 대상 앱 자체는 실행 직전 종료 예정이므로 미리보기 단계에서는 `ignoredRunningBundleIDs`에 포함하되,
    ///   다른 실행 중 앱의 파일은 즉시 차단한다.
    public func buildUninstallPreview(
        bundleID: String,
        paths: [String],
        ignoreRunningTargetApp: Bool = true
    ) -> CleanerDeletionPlan {
        let lowerID = bundleID.lowercased()
        let allowedRoots = uninstallAllowedRoots()
        let otherBundleIDs = collectAllInstalledBundleIDs().subtracting([lowerID])
        let requests = paths.map { rawPath in
            CleanerPreviewRequestItem(
                path: rawPath,
                category: rawPath.hasSuffix(".app") ? "App Bundle" : "App Leftover",
                reason: "Uninstall \(bundleID)",
                targetBundleID: bundleID
            )
        }
        if lowerID == "app.ezbuilder.modiv" {
            let blockedItems = requests.map { req in
                CleanerPreviewItem(
                    path: req.path,
                    displayName: req.displayName,
                    category: req.category,
                    reason: req.reason,
                    diskBytes: 0,
                    fingerprint: nil,
                    skipReason: .protectedPath,
                    targetBundleID: req.targetBundleID
                )
            }
            return CleanerDeletionPlan(
                items: blockedItems,
                plannedReclaimBytes: 0,
                allowedRoots: allowedRoots,
                otherInstalledBundleIDs: otherBundleIDs,
                protectUserDocumentSubtrees: true
            )
        }
        return trashEngine.buildPreview(
            requests: requests,
            allowedRoots: allowedRoots,
            otherInstalledBundleIDs: otherBundleIDs,
            protectUserDocumentSubtrees: true,
            ignoredRunningBundleIDs: ignoreRunningTargetApp ? [lowerID] : []
        )
    }

    /// 앱 완전 삭제 미리보기 계획을 8회차 안전장치(보호 재검증, TOCTOU, 권한 부족 한정 관리자 이동, 항목별 되돌리기 기록)로 실행한다.
    public func executeUninstall(
        plan: CleanerDeletionPlan,
        bundleID: String,
        beforeExecuteItem: ((String) -> Void)? = nil
    ) -> CleanerExecutionReport {
        let batchID = UUID().uuidString
        let lowerID = bundleID.lowercased()
        if lowerID == "app.ezbuilder.modiv" {
            let skipped = plan.items.map {
                CleanerSkippedOutcome(path: $0.path, displayName: $0.displayName, reason: .protectedPath)
            }
            return CleanerExecutionReport(
                planID: plan.id,
                batchID: batchID,
                trashed: [],
                skipped: skipped,
                failed: [],
                reclaimedBytes: 0,
                plannedReclaimBytes: plan.plannedReclaimBytes,
                plannedTrashCount: plan.willTrashItems.count
            )
        }

        // 1. 삭제 예정 항목이 있을 때만 대상 앱 + 헬퍼/launchd 잡 종료
        let candidateTargets = plan.willTrashItems.map(\.path)
        if !candidateTargets.isEmpty {
            appTerminator.terminateAppAndHelpers(bundleID: bundleID, targetPaths: candidateTargets)
        }

        var trashed: [CleanerTrashRecord] = []
        var skipped: [CleanerSkippedOutcome] = []
        var failed: [CleanerFailedOutcome] = []
        var needsAdmin: [(item: CleanerPreviewItem, expectedFP: CleanerFileFingerprint)] = []
        var reclaimed: UInt64 = 0
        let uid = getuid()

        // launchd 등록을 먼저 해제·삭제한다(앱을 먼저 옮기면 앱 안을 가리키는 plist 링크가 끊긴다).
        let orderedItems = plan.items.filter { Self.isLaunchdPlistPath($0.path) }
            + plan.items.filter { !Self.isLaunchdPlistPath($0.path) }
        for item in orderedItems {
            if let presetSkip = item.skipReason {
                skipped.append(CleanerSkippedOutcome(
                    path: item.path,
                    displayName: item.displayName,
                    reason: presetSkip
                ))
                continue
            }

            beforeExecuteItem?(item.path)

            // 실행 직전 안전 가드 재검증 (앱 종료 실패·다른 실행 앱·심볼릭 링크 교체 차단)
            if let recheckSkip = safetyGuard.validateForTrash(
                rawPath: item.path,
                allowedRoots: plan.allowedRoots,
                targetBundleID: item.targetBundleID,
                otherInstalledBundleIDs: plan.otherInstalledBundleIDs,
                protectUserDocumentSubtrees: plan.protectUserDocumentSubtrees
            ) {
                skipped.append(CleanerSkippedOutcome(
                    path: item.path,
                    displayName: item.displayName,
                    reason: recheckSkip
                ))
                continue
            }

            // TOCTOU 검증: 미리보기 시점과 현재 디스크의 inode/크기/수정시각 일치 확인
            guard let expectedFP = item.fingerprint else {
                skipped.append(CleanerSkippedOutcome(
                    path: item.path,
                    displayName: item.displayName,
                    reason: .changedSinceScan
                ))
                continue
            }
            guard let currentFP = CleanerFileFingerprint.capture(at: item.path) else {
                skipped.append(CleanerSkippedOutcome(
                    path: item.path,
                    displayName: item.displayName,
                    reason: .missingAtExecution
                ))
                continue
            }
            if expectedFP != currentFP {
                skipped.append(CleanerSkippedOutcome(
                    path: item.path,
                    displayName: item.displayName,
                    reason: .changedSinceScan
                ))
                continue
            }

            // 사용자 LaunchAgent plist는 삭제 전 반드시 launchctl bootout으로 서비스 해제
            if item.path.hasSuffix(".plist") && item.path.contains("/LaunchAgents/") {
                _ = launchctlRunner.run(arguments: ["bootout", "gui/\(uid)", item.path])
                _ = launchctlRunner.run(arguments: ["unload", "-w", item.path])
            }

            // 일반 휴지통 이동 시도 (권한 부족일 때만 관리자 이동으로 넘기고, 그 외 오류는 실패로 보고)
            do {
                let resultingURL = try trashEngine.trashPerformer.moveToTrash(itemURL: URL(fileURLWithPath: item.path))
                let record = CleanerTrashRecord(
                    batchID: batchID,
                    originalPath: item.path,
                    trashedPath: resultingURL.standardizedFileURL.path,
                    displayName: item.displayName,
                    category: item.category,
                    reason: item.reason,
                    diskBytes: item.diskBytes,
                    trashedAt: Date(),
                    isRestorable: true
                )
                trashed.append(record)
                reclaimed &+= item.diskBytes
            } catch {
                if CleanerErrorClassifier.isPermissionDenied(error) {
                    needsAdmin.append((item, expectedFP))
                } else {
                    failed.append(CleanerFailedOutcome(
                        path: item.path,
                        displayName: item.displayName,
                        reason: .trashFailed(error.localizedDescription)
                    ))
                }
            }
        }

        // 2. 권한 부족 항목만 관리자 인증으로 휴지통 이동 (이동 직전 안전·TOCTOU 재검증 + 실제 휴지통 위치 기록)
        if !needsAdmin.isEmpty {
            let ts = Int(Date().timeIntervalSince1970)
            var verifiedAdminItems: [(preview: CleanerPreviewItem, request: CleanerAdminTrashItem)] = []

            for (idx, entry) in needsAdmin.enumerated() {
                let item = entry.item
                if let recheckSkip = safetyGuard.validateForTrash(
                    rawPath: item.path,
                    allowedRoots: plan.allowedRoots,
                    targetBundleID: item.targetBundleID,
                    otherInstalledBundleIDs: plan.otherInstalledBundleIDs,
                    protectUserDocumentSubtrees: plan.protectUserDocumentSubtrees
                ) {
                    skipped.append(CleanerSkippedOutcome(
                        path: item.path,
                        displayName: item.displayName,
                        reason: recheckSkip
                    ))
                    continue
                }
                guard let currentFP = CleanerFileFingerprint.capture(at: item.path) else {
                    skipped.append(CleanerSkippedOutcome(
                        path: item.path,
                        displayName: item.displayName,
                        reason: .missingAtExecution
                    ))
                    continue
                }
                if entry.expectedFP != currentFP {
                    skipped.append(CleanerSkippedOutcome(
                        path: item.path,
                        displayName: item.displayName,
                        reason: .changedSinceScan
                    ))
                    continue
                }

                let baseName = URL(fileURLWithPath: item.path).lastPathComponent
                let destPath = trashDirectory.appendingPathComponent("\(baseName)_\(ts)_\(idx)").path
                let isPlist = item.path.hasSuffix(".plist")
                    && (item.path.contains("/LaunchAgents/") || item.path.contains("/LaunchDaemons/"))
                verifiedAdminItems.append((
                    preview: item,
                    request: CleanerAdminTrashItem(
                        sourcePath: item.path,
                        destinationPath: destPath,
                        isLaunchdPlist: isPlist
                    )
                ))
            }

            if !verifiedAdminItems.isEmpty {
                let adminResults = adminTrashPerformer.moveItemsWithAdminPrivileges(
                    verifiedAdminItems.map(\.request),
                    uid: uid
                )
                let resultsBySource = Dictionary(uniqueKeysWithValues: adminResults.map { ($0.sourcePath, $0) })

                // 삭제 직후 남아있는 헬퍼 프로세스가 있다면 1회 더 정리
                appTerminator.terminateAppAndHelpers(
                    bundleID: bundleID,
                    targetPaths: verifiedAdminItems.map(\.preview.path)
                )

                for entry in verifiedAdminItems {
                    let item = entry.preview
                    if let res = resultsBySource[item.path], res.succeeded {
                        let actualTrashPath = res.trashedPath ?? ""
                        let canRestore = res.isRestorable && !actualTrashPath.isEmpty
                        let reasonKey = canRestore
                            ? nil
                            : (res.unrestorableReason ?? (actualTrashPath.isEmpty ? "cleaner.undo.trash_path_unknown" : "cleaner.undo.requires_admin_restore"))
                        let record = CleanerTrashRecord(
                            batchID: batchID,
                            originalPath: item.path,
                            trashedPath: actualTrashPath,
                            displayName: item.displayName,
                            category: item.category,
                            reason: item.reason,
                            diskBytes: item.diskBytes,
                            trashedAt: Date(),
                            isRestorable: canRestore,
                            unrestorableReason: reasonKey
                        )
                        trashed.append(record)
                        reclaimed &+= item.diskBytes
                    } else {
                        let msg = resultsBySource[item.path]?.failureMessage ?? "Administrator move failed"
                        failed.append(CleanerFailedOutcome(
                            path: item.path,
                            displayName: item.displayName,
                            reason: .trashFailed(msg)
                        ))
                    }
                }
            }
        }

        // KeepAlive 로 되살아난 프로세스를 launchd 해제 뒤에 한 번 더 종료한다.
        if needsAdmin.isEmpty, trashed.contains(where: { Self.isLaunchdPlistPath($0.originalPath) }) {
            appTerminator.terminateAppAndHelpers(bundleID: bundleID, targetPaths: trashed.map(\.originalPath))
        }
        removeEmptyVendorFolders(after: trashed.map(\.originalPath))

        if !trashed.isEmpty {
            trashEngine.undoStore.append(trashed)
        }

        return CleanerExecutionReport(
            planID: plan.id,
            batchID: batchID,
            executedAt: Date(),
            trashed: trashed,
            skipped: skipped,
            failed: failed,
            reclaimedBytes: reclaimed,
            plannedReclaimBytes: plan.plannedReclaimBytes,
            plannedTrashCount: plan.willTrashItems.count
        )
    }

    /// 앱 본체(.app) + 사용자/시스템 잔여물을 완전 삭제(휴지통 이동)한다.
    /// 8회차 보호 검사, 검사 뒤 바뀐 파일(TOCTOU) 확인, 권한 부족 한정 관리자 이동, 항목별 되돌리기 기록을 모두 거친다.
    public func uninstallAppCompletely(bundleID: String, paths: [String]) -> [String: Any] {
        guard bundleID.lowercased() != "app.ezbuilder.modiv" else {
            return [
                "ok": false,
                "trashed": [String](),
                "blocked": paths,
                "failed": [String](),
                "freed_bytes": UInt64(0),
                "freed_mb": 0.0
            ]
        }

        let plan = buildUninstallPreview(bundleID: bundleID, paths: paths, ignoreRunningTargetApp: true)
        let report = executeUninstall(plan: plan, bundleID: bundleID)

        let trashed = report.trashed.map(\.originalPath)
        var blocked: [String] = []
        let failed = report.failed.map(\.path)
        for skipped in report.skipped {
            if case .missingAtExecution = skipped.reason {
                // 이미 없는 경로는 기존 계약대로 차단 목록에 넣지 않음
                continue
            } else {
                blocked.append(skipped.path)
            }
        }
        let freedBytes = report.reclaimedBytes

        return [
            "ok": failed.isEmpty && blocked.isEmpty,
            "trashed": trashed,
            "blocked": blocked,
            "failed": failed,
            "freed_bytes": freedBytes,
            "freed_mb": ((Double(freedBytes) / 1_048_576.0) * 100).rounded() / 100,
            "batch_id": report.batchID
        ]
    }

    // MARK: - 3. FSEvents Trash Sentinel

    public func isTrashSentinelActive() -> Bool {
        sentinelLock.lock()
        defer { sentinelLock.unlock() }
        return fsEventStream != nil
    }

    public func recentTrashSentinelEvents() -> [TrashSentinelEvent] {
        sentinelLock.lock()
        defer { sentinelLock.unlock() }
        return recentSentinelEvents
    }

    /// `~/.Trash`를 FSEvents로 감시해 `.app`이 버려지면 즉시 8개 영역 잔여물을 감사해 콜백을 호출한다.
    @discardableResult
    public func startTrashSentinel(
        trashDir: URL? = nil,
        onDetected: @escaping @Sendable (TrashSentinelEvent) -> Void
    ) -> Bool {
        stopTrashSentinel()

        let watchDir = (trashDir ?? libraryDir.deletingLastPathComponent().appendingPathComponent(".Trash")).standardizedFileURL
        guard FileManager.default.fileExists(atPath: watchDir.path) else { return false }

        sentinelLock.lock()
        sentinelTrashDir = watchDir
        sentinelCallback = onDetected
        sentinelLock.unlock()

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let broker = Unmanaged<CleanerAuditBroker>.fromOpaque(info).takeUnretainedValue()
            broker.handleTrashFSEvent()
        }

        let paths = [watchDir.path] as CFArray
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagUseCFTypes)
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            paths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.35,
            flags
        ) else {
            return false
        }

        FSEventStreamSetDispatchQueue(stream, sentinelQueue)
        let started = FSEventStreamStart(stream)
        if started {
            sentinelLock.lock()
            fsEventStream = stream
            sentinelLock.unlock()
        } else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        return started
    }

    public func stopTrashSentinel() {
        sentinelLock.lock()
        let stream = fsEventStream
        fsEventStream = nil
        sentinelCallback = nil
        sentinelLock.unlock()

        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    /// 휴지통 내 `.app` 번들을 즉시 점검해 연관 8영역 잔여물 이벤트를 반환한다.
    public func inspectTrashedAppsNow(trashDir: URL? = nil) -> [TrashSentinelEvent] {
        let dir = (trashDir ?? sentinelTrashDir).standardizedFileURL
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: []) else {
            return []
        }

        var events: [TrashSentinelEvent] = []
        for url in items where url.pathExtension == "app" {
            guard let bundle = Bundle(url: url),
                  let bid = bundle.bundleIdentifier, !bid.isEmpty else { continue }
            let appName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            let leftovers = inspectApp(bundleID: bid, appName: appName)
            if !leftovers.isEmpty {
                events.append(TrashSentinelEvent(
                    appName: appName,
                    bundleID: bid,
                    trashedAppPath: url.path,
                    leftovers: leftovers
                ))
            }
        }
        return events
    }

    private func handleTrashFSEvent() {
        let found = inspectTrashedAppsNow()
        guard !found.isEmpty else { return }

        sentinelLock.lock()
        let cb = sentinelCallback
        var newEvents: [TrashSentinelEvent] = []
        for ev in found {
            let key = "\(ev.bundleID)|\(ev.trashedAppPath)"
            if !reportedTrashedApps.contains(key) {
                reportedTrashedApps.insert(key)
                recentSentinelEvents.insert(ev, at: 0)
                newEvents.append(ev)
            }
        }
        if recentSentinelEvents.count > 20 {
            recentSentinelEvents.removeLast(recentSentinelEvents.count - 20)
        }
        sentinelLock.unlock()

        for ev in newEvents {
            cb?(ev)
        }
    }

    // MARK: - 4. Orphaned Leftovers Audit

    /// 현재 미설치된 번들 ID의 잔여 폴더/plist(삭제된 앱 잔여물)를 분류한다.
    /// Apple·Modiv·개발자 툴체인·설치된 앱과 동일한 2-세그먼트 벤더 접두사(예: com.docker.*, com.openai.*)는 오탐 방지를 위해 자동 제외한다.
    public func scanOrphanedLeftovers(limit: Int = 120) -> [OrphanedLeftoverEntry] {
        let fm = FileManager.default
        let installedBundleIDs = collectAllInstalledBundleIDs()
        // 설치된 앱의 2-세그먼트 벤더 접두사(예: com.docker., com.openai.) + 개발자 CLI 툴체인 보호 목록
        var protectedPrefixes: Set<String> = [
            "com.apple.", "apple.", "app.ezbuilder.", "modiv.",
            "org.swift.", "org.llvm.", "org.python.", "org.nodejs.",
            "io.flutter.", "com.github."
        ]
        for bid in installedBundleIDs {
            let parts = bid.split(separator: ".")
            if parts.count >= 2 {
                protectedPrefixes.insert("\(parts[0]).\(parts[1]).")
            }
        }

        let scanSubdirs = ["Application Support", "Caches", "Preferences", "Containers", "Saved Application State"]
        var orphans: [OrphanedLeftoverEntry] = []

        for subdir in scanSubdirs {
            let base = libraryDir.appendingPathComponent(subdir)
            guard let items = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for item in items {
                let rawName = item.lastPathComponent
                let cleaned = rawName
                    .replacingOccurrences(of: ".plist", with: "")
                    .replacingOccurrences(of: ".savedState", with: "")
                let lower = cleaned.lowercased()

                // reverse-DNS 패턴(최소 2개 점)만 후보로 분류해 일반 사용자 폴더 오탐 차단
                let segments = lower.split(separator: ".")
                guard segments.count >= 3 else { continue }
                if installedBundleIDs.contains(lower) { continue }
                if protectedPrefixes.contains(where: { lower.hasPrefix($0) }) { continue }
                if installedBundleIDs.contains(where: { lower.hasPrefix($0 + ".") || $0.hasPrefix(lower + ".") }) {
                    continue
                }
                if isProtectedPath(item.path) { continue }

                let size = diskScanner.fastDirectorySize(at: item, maxEntries: 5_000)
                if size >= 1_024 {
                    orphans.append(OrphanedLeftoverEntry(
                        bundleID: cleaned,
                        category: subdir,
                        path: item.path,
                        sizeBytes: size
                    ))
                }
            }
        }

        orphans.sort { $0.sizeBytes > $1.sizeBytes }
        return Array(orphans.prefix(limit))
    }

    /// 폴더 바로 아래와 한 단계 하위 폴더(제작사 폴더 등)의 .app. 숨김 폴더(백업·롤백)는 제외한다.
    private static func appBundleURLs(in dir: URL) -> [URL] {
        func children(_ url: URL) -> [URL] {
            (try? FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
        }
        let top = children(dir)
        let nested = top
            .filter { $0.pathExtension != "app" && (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .flatMap(children)
        return (top + nested).filter { $0.pathExtension == "app" }
    }

    private static func launchdPlist(at url: URL, runsInside appPath: String) -> Bool {
        guard url.pathExtension == "plist",
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return false }
        let program = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first ?? ""
        guard !program.isEmpty else { return false }
        let root = URL(fileURLWithPath: appPath).standardizedFileURL.path + "/"
        if URL(fileURLWithPath: program).standardizedFileURL.path.hasPrefix(root) {
            return true
        }
        let resolvedRoot = URL(fileURLWithPath: appPath).resolvingSymlinksInPath().standardizedFileURL.path + "/"
        return URL(fileURLWithPath: program).resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(resolvedRoot)
    }

    private static func isLaunchdPlistPath(_ path: String) -> Bool {
        path.hasSuffix(".plist") && (path.contains("/LaunchAgents/") || path.contains("/LaunchDaemons/"))
    }

    /// 삭제로 비게 된 제작사 폴더를 치운다(Applications 바로 아래 한 단계만, 비어 있을 때만).
    private func removeEmptyVendorFolders(after trashedPaths: [String]) {
        let fm = FileManager.default
        let roots = [
            applicationsDir.standardizedFileURL.path,
            libraryDir.deletingLastPathComponent().appendingPathComponent("Applications").standardizedFileURL.path
        ]
        for path in trashedPaths where path.hasSuffix(".app") {
            let folder = URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL
            guard roots.contains(folder.deletingLastPathComponent().path),
                  folder.lastPathComponent != "Utilities",
                  let rest = try? fm.contentsOfDirectory(atPath: folder.path),
                  rest.allSatisfy({ $0 == ".DS_Store" || $0 == ".localized" })
            else { continue }
            for name in rest { try? fm.removeItem(at: folder.appendingPathComponent(name)) }
            _ = Darwin.rmdir(folder.path)
        }
    }

    private func collectAllInstalledBundleIDs() -> Set<String> {
        let home = libraryDir.deletingLastPathComponent()
        let dirs = [
            applicationsDir,
            home.appendingPathComponent("Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities")
        ]
        var ids = Set<String>()
        for dir in dirs {
            for url in Self.appBundleURLs(in: dir) {
                if let bid = Bundle(url: url)?.bundleIdentifier?.lowercased() {
                    ids.insert(bid)
                }
            }
        }
        return ids
    }

    // MARK: - 5. Developer Caches (Safe Guard: Default Unselected)

    public func scanDeveloperCaches() -> [DeveloperCacheEntry] {
        let fm = FileManager.default
        let home = libraryDir.deletingLastPathComponent()

        let specs: [(DeveloperCacheKind, String, String, URL, String, String)] = [
            (
                .xcodeDerivedData,
                "Xcode DerivedData",
                "Xcode DerivedData",
                libraryDir.appendingPathComponent("Developer/Xcode/DerivedData"),
                "삭제 후 다음 Xcode 빌드 시 재컴파일 및 SSD 재기록이 발생합니다.",
                "Deleting triggers full Xcode rebuild and SSD rewrites on next build."
            ),
            (
                .xcodeDeviceSupport,
                "Xcode iOS DeviceSupport",
                "Xcode iOS DeviceSupport",
                libraryDir.appendingPathComponent("Developer/Xcode/iOS DeviceSupport"),
                "구버전 iOS 심볼 파일입니다. 해당 기기 재연결 시 다시 추출됩니다.",
                "Old iOS symbol caches. Re-extracted only if that device reconnects."
            ),
            (
                .coreSimulatorCaches,
                "CoreSimulator 캐시",
                "CoreSimulator Caches",
                libraryDir.appendingPathComponent("Developer/CoreSimulator/Caches"),
                "시뮬레이터 기기 자체는 보존하고 임시 캐시만 회수합니다.",
                "Preserves simulator devices and reclaims temporary runtime caches only."
            ),
            (
                .xcodeArchives,
                "Xcode 구 아카이브",
                "Xcode Archives",
                libraryDir.appendingPathComponent("Developer/Xcode/Archives"),
                "배포 심볼(dSYM)이 포함될 수 있으므로 백업 확인 후 정리하세요.",
                "May contain release dSYM symbols. Verify backups before trashing."
            ),
            (
                .homebrewCache,
                "Homebrew 다운로드 캐시",
                "Homebrew Download Cache",
                libraryDir.appendingPathComponent("Caches/Homebrew"),
                "설치 완료된 패키지 압축본입니다. 안전하게 정리 가능합니다.",
                "Downloaded bottle archives for installed formulae. Safe to reclaim."
            ),
            (
                .npmCache,
                "npm 캐시",
                "npm Cache",
                home.appendingPathComponent(".npm"),
                "재설치 시 패키지를 다시 내려받습니다.",
                "Packages will be re-downloaded on next npm install."
            ),
            (
                .pnpmStore,
                "pnpm 콘텐츠 스토어",
                "pnpm Store",
                libraryDir.appendingPathComponent("pnpm/store"),
                "하드링크 스토어입니다. 활성 프로젝트 설치 시 재생성됩니다.",
                "Content-addressable store; rebuilt during future pnpm installs."
            ),
            (
                .yarnCache,
                "Yarn 캐시",
                "Yarn Cache",
                libraryDir.appendingPathComponent("Caches/Yarn"),
                "재설치 시 패키지를 다시 내려받습니다.",
                "Re-downloaded when running yarn install."
            ),
            (
                .cargoCache,
                "Rust Cargo 레지스트리 캐시",
                "Rust Cargo Registry Cache",
                home.appendingPathComponent(".cargo/registry/cache"),
                "크레이트 압축 캐시만 정리하며 툴체인은 유지합니다.",
                "Clears downloaded crate archives while keeping rustup toolchains intact."
            ),
            (
                .gradleCache,
                "Gradle 빌드 캐시",
                "Gradle Build Cache",
                home.appendingPathComponent(".gradle/caches"),
                "삭제 후 Android/JVM 빌드 시 의존성을 재다운로드합니다.",
                "Dependencies re-download on next Gradle build."
            ),
            (
                .cocoaPodsCache,
                "CocoaPods 캐시",
                "CocoaPods Cache",
                libraryDir.appendingPathComponent("Caches/CocoaPods"),
                "다음 pod install 시 다시 다운로드됩니다.",
                "Re-downloaded on next pod install."
            )
        ]

        var results: [DeveloperCacheEntry] = []
        for (kind, titleKo, titleEn, url, warnKo, warnEn) in specs {
            guard fm.fileExists(atPath: url.path) else { continue }
            let size = diskScanner.fastDirectorySize(at: url, maxEntries: 35_000)
            guard size > 0 else { continue }
            results.append(DeveloperCacheEntry(
                kind: kind,
                titleKo: titleKo,
                titleEn: titleEn,
                path: url.path,
                sizeBytes: size,
                ssdRebuildWarningKo: warnKo,
                ssdRebuildWarningEn: warnEn
            ))
        }
        results.sort { $0.sizeBytes > $1.sizeBytes }
        return results
    }

    /// 명시적으로 선택한 개발자 캐시 항목의 하위 콘텐츠만 안전하게 휴지통으로 이동한다.
    public func trashDeveloperCaches(_ entries: [DeveloperCacheEntry]) -> CollectorTrashReport {
        let validPaths = Set(scanDeveloperCaches().map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
        let fm = FileManager.default
        var blocked: [String] = []
        var failed: [String] = []
        var requests: [CleanerPreviewRequestItem] = []
        var allowedRoots: [URL] = []

        for entry in entries {
            let stdPath = URL(fileURLWithPath: entry.path).standardizedFileURL.path
            guard validPaths.contains(stdPath), !isProtectedPath(stdPath) else {
                blocked.append(stdPath)
                continue
            }
            let dirURL = URL(fileURLWithPath: stdPath)
            allowedRoots.append(dirURL)
            guard let children = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil, options: []) else {
                failed.append(stdPath)
                continue
            }
            for child in children {
                requests.append(CleanerPreviewRequestItem(
                    path: child.path,
                    category: entry.titleEn,
                    reason: entry.ssdRebuildWarningEn
                ))
            }
        }

        guard !requests.isEmpty else {
            return CollectorTrashReport(trashed: [], blocked: blocked, failed: failed, freedBytes: 0)
        }

        let plan = trashEngine.buildPreview(
            requests: requests,
            allowedRoots: allowedRoots,
            protectUserDocumentSubtrees: true
        )
        let report = trashEngine.execute(plan: plan)
        blocked.append(contentsOf: report.skipped.map(\.path))
        failed.append(contentsOf: report.failed.map(\.path))
        return CollectorTrashReport(
            trashed: report.trashed.map(\.originalPath),
            blocked: blocked,
            failed: failed,
            freedBytes: report.reclaimedBytes
        )
    }

    // MARK: - 6. LaunchAgents & Login Items

    public func scanLaunchAgents() -> [LaunchAgentEntry] {
        let fm = FileManager.default
        let userDir = libraryDir.appendingPathComponent("LaunchAgents")
        let systemDir = URL(fileURLWithPath: "/Library/LaunchAgents")
        let scopes: [(URL, Bool)] = [(userDir, true), (systemDir, false)]

        var entries: [LaunchAgentEntry] = []
        for (dir, isUser) in scopes {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for file in files where file.pathExtension == "plist" {
                guard let data = try? Data(contentsOf: file),
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                    continue
                }
                let label = (plist["Label"] as? String) ?? file.deletingPathExtension().lastPathComponent
                let program: String
                if let prog = plist["Program"] as? String {
                    program = prog
                } else if let args = plist["ProgramArguments"] as? [String], let first = args.first {
                    program = first
                } else {
                    program = "-"
                }
                let runAtLoad = (plist["RunAtLoad"] as? Bool) ?? false
                let disabled = (plist["Disabled"] as? Bool) ?? false
                entries.append(LaunchAgentEntry(
                    label: label,
                    program: program,
                    plistPath: file.path,
                    isUserScope: isUser,
                    runAtLoad: runAtLoad,
                    isDisabled: disabled
                ))
            }
        }
        entries.sort { a, b in
            if a.isUserScope != b.isUserScope { return a.isUserScope }
            return a.label.localizedCaseInsensitiveCompare(b.label) == .orderedAscending
        }
        return entries
    }

    /// 사용자 스코프 LaunchAgent(`~/Library/LaunchAgents`)의 Disabled 플래그를 안전하게 전환한다.
    @discardableResult
    public func setUserLaunchAgentDisabled(plistPath: String, disabled: Bool) -> Bool {
        let std = URL(fileURLWithPath: plistPath).standardizedFileURL
        let allowedPrefix = libraryDir.appendingPathComponent("LaunchAgents").standardizedFileURL.path + "/"
        guard std.path.hasPrefix(allowedPrefix), std.pathExtension == "plist" else {
            return false
        }
        guard let data = try? Data(contentsOf: std),
              var plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return false
        }
        plist["Disabled"] = disabled
        guard let out = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) else {
            return false
        }
        do {
            try out.write(to: std, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    // MARK: - 7. Sparkle SUFeedURL & Homebrew Cask App Updates (Latest Integration)

    /// 설치된 앱 중 Sparkle(`SUFeedURL`) 및 Homebrew Cask 관리 대상 목록을 로컬 스캔한다(네트워크 0).
    public func scanAppUpdateSources(limit: Int = 80) -> [AppUpdateCheckEntry] {
        let apps = scanApplications(limit: limit)
        let caskTokens = discoverInstalledHomebrewCasks()

        return apps.map { app in
            let normalizedName = app.name.lowercased().replacingOccurrences(of: " ", with: "-")
            let matchedCask = caskTokens.first(where: { $0 == normalizedName || $0.replacingOccurrences(of: "-", with: "") == app.name.lowercased().replacingOccurrences(of: " ", with: "") })

            let source: AppUpdateSource
            if let feed = app.sparkleFeedURL, !feed.isEmpty {
                source = .sparkle
            } else if matchedCask != nil {
                source = .homebrewCask
            } else {
                source = .localOnly
            }

            return AppUpdateCheckEntry(
                appName: app.name,
                bundleID: app.bundleID,
                appPath: app.path,
                currentVersion: app.version.isEmpty ? "0.0.0" : app.version,
                latestVersion: nil,
                source: source,
                feedURL: app.sparkleFeedURL,
                caskToken: matchedCask,
                hasUpdate: false
            )
        }
    }

    /// Sparkle Appcast XML 본문에서 최신 버전 문자열을 추출하는 순수 파서.
    public static func parseSparkleAppcastLatestVersion(from xml: String) -> String? {
        let patterns = [
            #"sparkle:shortVersionString\s*=\s*"([^"]+)""#,
            #"<sparkle:shortVersionString>([^<]+)</sparkle:shortVersionString>"#,
            #"sparkle:version\s*=\s*"([^"]+)""#,
            #"<sparkle:version>([^<]+)</sparkle:version>"#
        ]
        var candidates: [String] = []
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            let range = NSRange(xml.startIndex..<xml.endIndex, in: xml)
            for match in regex.matches(in: xml, range: range) where match.numberOfRanges >= 2 {
                if let r = Range(match.range(at: 1), in: xml) {
                    let v = String(xml[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !v.isEmpty { candidates.append(v) }
                }
            }
            if !candidates.isEmpty { break }
        }
        return candidates.max { compareVersionStrings($0, $1) == .orderedAscending }
    }

    /// SemVer/숫자 점표기 버전 비교 (`1.12.0 > 1.9.3`).
    public static func compareVersionStrings(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = lhs.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "v", with: "", options: [.caseInsensitive, .anchored])
            .split(separator: ".")
            .map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let b = rhs.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "v", with: "", options: [.caseInsensitive, .anchored])
            .split(separator: ".")
            .map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av < bv { return .orderedAscending }
            if av > bv { return .orderedDescending }
        }
        return .orderedSame
    }

    /// 사용자 명시 요청 시 Sparkle `SUFeedURL` 피드를 병렬 조회해 업데이트 가능 여부를 확인한다.
    public func checkSparkleUpdates(
        entries: [AppUpdateCheckEntry],
        timeoutSeconds: TimeInterval = 5.0
    ) async -> [AppUpdateCheckEntry] {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        return await withTaskGroup(of: AppUpdateCheckEntry.self) { group in
            for entry in entries {
                group.addTask {
                    guard entry.source == .sparkle,
                          let rawURL = entry.feedURL,
                          let url = URL(string: rawURL),
                          (url.scheme == "https" || url.scheme == "http") else {
                        return entry
                    }
                    do {
                        let (data, response) = try await session.data(from: url)
                        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                              let xml = String(data: data, encoding: .utf8),
                              let latest = Self.parseSparkleAppcastLatestVersion(from: xml) else {
                            return entry
                        }
                        let hasNewer = Self.compareVersionStrings(entry.currentVersion, latest) == .orderedAscending
                        return AppUpdateCheckEntry(
                            appName: entry.appName,
                            bundleID: entry.bundleID,
                            appPath: entry.appPath,
                            currentVersion: entry.currentVersion,
                            latestVersion: latest,
                            source: entry.source,
                            feedURL: entry.feedURL,
                            caskToken: entry.caskToken,
                            hasUpdate: hasNewer,
                            checkedAt: Date()
                        )
                    } catch {
                        return entry
                    }
                }
            }
            var out: [AppUpdateCheckEntry] = []
            for await item in group {
                out.append(item)
            }
            out.sort { a, b in
                if a.hasUpdate != b.hasUpdate { return a.hasUpdate }
                return a.appName.localizedCaseInsensitiveCompare(b.appName) == .orderedAscending
            }
            return out
        }
    }

    private func discoverInstalledHomebrewCasks() -> Set<String> {
        let fm = FileManager.default
        let caskRoots = [
            "/opt/homebrew/Caskroom",
            "/usr/local/Caskroom"
        ]
        var tokens = Set<String>()
        for root in caskRoots {
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for item in items where !item.hasPrefix(".") {
                tokens.insert(item.lowercased())
            }
        }
        return tokens
    }

    // MARK: - 8. Reclaimable System Junk & Command Bridge

    /// 사용자 캐시·로그·휴지통·Xcode DerivedData 실측 스캔
    public func scanReclaimableJunk() -> [String: Any] {
        let fm = FileManager.default
        let home = libraryDir.deletingLastPathComponent()
        let cachesURL = libraryDir.appendingPathComponent("Caches")
        let logsURL = libraryDir.appendingPathComponent("Logs")
        let trashURL = home.appendingPathComponent(".Trash")
        let derivedURL = libraryDir.appendingPathComponent("Developer/Xcode/DerivedData")

        let cachesBytes = diskScanner.fastDirectorySize(at: cachesURL, maxEntries: 12_000)
        let logsBytes = diskScanner.fastDirectorySize(at: logsURL, maxEntries: 6_000)
        let trashBytes = diskScanner.fastDirectorySize(at: trashURL, maxEntries: 6_000)
        let derivedBytes = fm.fileExists(atPath: derivedURL.path) ? diskScanner.fastDirectorySize(at: derivedURL, maxEntries: 12_000) : 0

        var topCaches: [[String: Any]] = []
        if let subItems = try? fm.contentsOfDirectory(at: cachesURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            var ranked: [(name: String, path: String, bytes: UInt64)] = []
            for item in subItems.prefix(45) {
                let sz = diskScanner.fastDirectorySize(at: item, maxEntries: 2_000)
                if sz >= 1_048_576 {
                    ranked.append((item.lastPathComponent, item.path, sz))
                }
            }
            ranked.sort { $0.bytes > $1.bytes }
            topCaches = ranked.prefix(10).map {
                [
                    "name": $0.name,
                    "path": $0.path,
                    "size_bytes": $0.bytes,
                    "size_mb": ((Double($0.bytes) / 1_048_576.0) * 10).rounded() / 10
                ]
            }
        }

        let totalBytes = cachesBytes &+ logsBytes &+ trashBytes &+ derivedBytes
        return [
            "caches_mb": ((Double(cachesBytes) / 1_048_576.0) * 10).rounded() / 10,
            "logs_mb": ((Double(logsBytes) / 1_048_576.0) * 10).rounded() / 10,
            "trash_mb": ((Double(trashBytes) / 1_048_576.0) * 10).rounded() / 10,
            "derived_mb": ((Double(derivedBytes) / 1_048_576.0) * 10).rounded() / 10,
            "total_mb": ((Double(totalBytes) / 1_048_576.0) * 10).rounded() / 10,
            "caches_path": cachesURL.path,
            "logs_path": logsURL.path,
            "top_caches": topCaches
        ]
    }

    @discardableResult
    public func revealPath(_ rawPath: String) -> Bool {
        let url = URL(fileURLWithPath: rawPath).standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return true
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "cleaner.scan_apps":
            let limit = Int(arguments["limit"] ?? "40") ?? 40
            let apps = scanApplications(limit: limit)
            return [
                "apps": apps.map { $0.toDictionary() },
                "count": apps.count
            ]
        case "cleaner.scan_junk":
            return scanReclaimableJunk()
        case "cleaner.reveal":
            let path = arguments["path"] ?? ""
            return ["ok": revealPath(path), "path": path]
        case "cleaner.inspect_app":
            let bundleID = arguments["bundle_id"] ?? ""
            let appName = arguments["name"]
            let artifacts = inspectApp(bundleID: bundleID, appName: appName)
            let totalBytes = artifacts.reduce(UInt64(0)) { $0 &+ $1.sizeBytes }
            return [
                "bundle_id": bundleID,
                "artifacts": artifacts.map { $0.toDictionary() },
                "total_bytes": totalBytes,
                "total_mb": ((Double(totalBytes) / 1_048_576.0) * 100).rounded() / 100
            ]
        case "cleaner.trash_paths":
            let raw = arguments["paths"] ?? ""
            let paths = raw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
            return trashPaths(paths)
        default:
            return ["error": "unknown_cleaner_command", "command": command]
        }
    }

    private func directorySize(at url: URL) -> UInt64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
        }
        return diskScanner.fastDirectorySize(at: url, maxEntries: 50_000)
    }
}
