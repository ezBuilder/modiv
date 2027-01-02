import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

enum CleanerStudioTab: String, CaseIterable, Hashable {
    case diskMap
    case appsUninstaller
    case devSystemCaches
    case duplicates
    case undoHistory
    case updatesLogin

    func label(lang: ResolvedLanguage) -> String {
        switch self {
        case .diskMap: return L10n.t("cleaner.tab.disk_map", lang: lang)
        case .appsUninstaller: return L10n.t("cleaner.tab.uninstaller", lang: lang)
        case .devSystemCaches: return L10n.t("cleaner.tab.dev_caches", lang: lang)
        case .duplicates: return L10n.t("cleaner.tab.duplicates", lang: lang)
        case .undoHistory: return L10n.t("cleaner.tab.undo", lang: lang)
        case .updatesLogin: return L10n.t("cleaner.tab.updates_login", lang: lang)
        }
    }
}

/// `#3 Mac 클리너·앱 완전 삭제·디스크 맵(modiv.cleaner)` 메인 액터 뷰모델.
/// Zero-Residue: 모든 설정(sentinel_enabled 등)은 VaultStorage KV에만 저장한다.
@MainActor
final class CleanerViewModel: ObservableObject {
    static let shared = CleanerViewModel()

    @Published var selectedTab: CleanerStudioTab = .diskMap
    @Published var hasFullDiskAccess: Bool = PermissionCenter.shared.isGranted(.fullDiskAccess)

    // Disk Map Sunburst state
    @Published var scanRootURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches")
    @Published var isScanningDisk: Bool = false
    @Published var diskScanProgress: DiskScanProgress?
    @Published var diskScanResult: DiskScanResult?
    @Published var breadcrumbStack: [DiskNode] = []
    @Published var collectedNodes: [DiskNode] = []

    // App Uninstaller & Orphans & Trash Sentinel
    @Published var installedApps: [InstalledAppSummary] = []
    @Published var selectedApp: InstalledAppSummary?
    @Published var inspectedArtifacts: [AppArtifactEntry] = []
    @Published var selectedArtifactPaths: Set<String> = []
    @Published var showOrphansMode: Bool = false
    @Published var orphanedLeftovers: [OrphanedLeftoverEntry] = []
    @Published var selectedOrphanPaths: Set<String> = []
    @Published var sentinelEnabled: Bool = true
    @Published var sentinelEvents: [TrashSentinelEvent] = []
    @Published var appSearchQuery: String = ""

    // Dev & System Caches (safe guard: all unchecked by default!)
    @Published var systemJunkSummary: [String: Any] = [:]
    @Published var devCaches: [DeveloperCacheEntry] = []
    @Published var selectedDevCacheKinds: Set<DeveloperCacheKind> = []
    @Published var isScanningCaches: Bool = false

    // Updates & LaunchAgents
    @Published var updateEntries: [AppUpdateCheckEntry] = []
    @Published var isCheckingUpdates: Bool = false
    @Published var launchAgents: [LaunchAgentEntry] = []

    // Deletion Preview, Execution Report & Undo History
    @Published var pendingDeletionPlan: CleanerDeletionPlan?
    @Published var lastExecutionReport: CleanerExecutionReport?
    @Published var trashRecords: [CleanerTrashRecord] = []

    // Duplicates & Large File Finder
    @Published var duplicateScanRootURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
    @Published var minLargeFileBytes: UInt64 = 50 * 1_024 * 1_024
    @Published var isScanningDuplicates: Bool = false
    @Published var duplicateProgress: DuplicateScanProgress?
    @Published var duplicateResult: DuplicateScanResult?
    @Published var selectedDuplicatePaths: Set<String> = []
    @Published var selectedLargeFilePaths: Set<String> = []
    private var duplicateCancellation: CleanerScanCancellation?
    @Published var isScanningSimilarPhotos: Bool = false
    @Published var similarPhotoProgress: SimilarPhotoScanProgress?
    @Published var similarPhotoResult: SimilarPhotoScanResult?
    @Published var selectedSimilarPhotoPaths: Set<String> = []
    @Published var similarPhotoMaxDistance: Int = CleanerPerceptualHash.defaultMaxHammingDistance
    private var similarPhotoCancellation: CleanerScanCancellation?
    private var pendingPlanCompletion: (() -> Void)?
    private var pendingUninstallBundleID: String?

    private weak var boundHost: PluginHost?
    private let cleaner: CleanerAuditBroker
    private let scanner: DiskMapScanner
    private let scheduler: DemandDrivenScheduler
    private var isActivated = false
    private var cachedMenuBarSummary: String = "Free --G"

    private static let pluginID = FlagshipCatalog.cleanerID

    init(
        cleaner: CleanerAuditBroker = .shared,
        scanner: DiskMapScanner = .shared,
        scheduler: DemandDrivenScheduler = .shared
    ) {
        self.cleaner = cleaner
        self.scanner = scanner
        self.scheduler = scheduler
        refreshFreeSpaceSummary()
    }

    // MARK: - Flagship Lifecycle

    func activate(host: PluginHost) {
        boundHost = host
        if let raw = try? host.vault.getKV(pluginID: Self.pluginID, key: "sentinel_enabled") {
            sentinelEnabled = (raw != "false")
        }
        if let rawUndo = try? host.vault.getKV(pluginID: Self.pluginID, key: "undo_history_v1"),
           let data = rawUndo.data(using: .utf8) {
            cleaner.importUndoHistoryJSON(data)
            trashRecords = cleaner.allTrashRecords()
        }
        guard !isActivated else { return }
        isActivated = true

        refreshFreeSpaceSummary()
        if sentinelEnabled {
            startSentinel()
        }

        scheduler.unregister(owner: Self.pluginID)
        guard !FlagshipStudioRouter.shared.isRunningAsCoreDaemon else { return }
        let diskScanner = scanner
        scheduler.register(owner: Self.pluginID, tier: .menuBar, interval: 15.0, tolerance: 2.0) { [weak self] in
            let cap = diskScanner.volumeCapacity(for: "/")
            let freeGB = Int((Double(cap.availableBytes) / 1_073_741_824.0).rounded())
            Task { @MainActor [weak self] in
                self?.cachedMenuBarSummary = "Free \(freeGB)G"
            }
        }
    }

    func suspend() {
        isActivated = false
        scanner.cancelCurrentScan()
        duplicateCancellation?.cancel()
        isScanningDuplicates = false
        similarPhotoCancellation?.cancel()
        isScanningSimilarPhotos = false
        cleaner.stopTrashSentinel()
        scheduler.unregister(owner: Self.pluginID)
    }

    func teardown() {
        suspend()
        diskScanResult = nil
        breadcrumbStack.removeAll()
        collectedNodes.removeAll()
        installedApps.removeAll()
        inspectedArtifacts.removeAll()
        orphanedLeftovers.removeAll()
        devCaches.removeAll()
        updateEntries.removeAll()
        launchAgents.removeAll()
        sentinelEvents.removeAll()
        boundHost = nil
    }

    func onStudioAppear(host: PluginHost) {
        if !isActivated { activate(host: host) }
        else { boundHost = host }
        hasFullDiskAccess = PermissionCenter.shared.isGranted(.fullDiskAccess)
        if installedApps.isEmpty { loadInstalledAppsAsync() }
        if devCaches.isEmpty { scanDevAndSystemCachesAsync() }
        if launchAgents.isEmpty { loadUpdatesAndAgentsAsync() }
        if diskScanResult == nil && !isScanningDisk {
            startDiskScan(root: scanRootURL)
        }
    }

    func liveMenuBarSummary() -> String {
        String(cachedMenuBarSummary.prefix(24))
    }

    func estimatedMemoryBytes() -> UInt64 {
        let appMem = UInt64(installedApps.count * 256 + orphanedLeftovers.count * 192 + launchAgents.count * 256)
        let treeMem: UInt64 = diskScanResult == nil ? 0 : 262_144
        return appMem &+ treeMem &+ 32_768
    }

    // MARK: - Disk Map Actions

    func startDiskScan(root: URL) {
        scanRootURL = root
        isScanningDisk = true
        diskScanProgress = DiskScanProgress(scannedFiles: 0, scannedBytes: 0, currentPath: root.path, isFinished: false, elapsedSeconds: 0)
        let diskScanner = scanner
        let progressCallback: @Sendable (DiskScanProgress) -> Void = { [weak self] prog in
            Task { @MainActor in
                self?.diskScanProgress = prog
            }
        }

        Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                diskScanner.scan(rootURL: root, maxDepth: 4, maxChildrenPerNode: 24, onProgress: progressCallback)
            }.value
            guard let self else { return }
            self.isScanningDisk = false
            self.diskScanResult = result
            self.breadcrumbStack = [result.root]
            self.refreshFreeSpaceSummary()
        }
    }

    func cancelDiskScan() {
        scanner.cancelCurrentScan()
        isScanningDisk = false
    }

    func drillDown(to node: DiskNode) {
        guard node.isDirectory else { return }
        breadcrumbStack.append(node)
    }

    func selectBreadcrumb(index: Int) {
        guard index >= 0 && index < breadcrumbStack.count else { return }
        breadcrumbStack = Array(breadcrumbStack.prefix(index + 1))
    }

    func goUpOneLevel() {
        if breadcrumbStack.count > 1 {
            breadcrumbStack.removeLast()
        }
    }

    var currentDiskNode: DiskNode? {
        breadcrumbStack.last ?? diskScanResult?.root
    }

    var collectedPathSet: Set<String> {
        Set(collectedNodes.map(\.path))
    }

    var totalCollectedBytes: UInt64 {
        collectedNodes.reduce(UInt64(0)) { $0 &+ $1.sizeBytes }
    }

    func toggleCollect(_ node: DiskNode) {
        guard !DiskMapScanner.isProtectedPath(node.path) else { return }
        if let idx = collectedNodes.firstIndex(where: { $0.path == node.path }) {
            collectedNodes.remove(at: idx)
        } else {
            collectedNodes.append(node)
        }
    }

    func trashCollectorItems() -> CollectorTrashReport {
        let paths = collectedNodes.map(\.path)
        let report = scanner.trashCollectedPaths(paths)
        let trashedSet = Set(report.trashed)
        collectedNodes.removeAll { trashedSet.contains($0.path) }
        if !report.trashed.isEmpty {
            startDiskScan(root: scanRootURL)
        }
        return report
    }

    // MARK: - App Uninstaller & Sentinel

    func setSentinelEnabled(_ enabled: Bool) {
        sentinelEnabled = enabled
        if let host = boundHost {
            try? host.vault.setKV(pluginID: Self.pluginID, key: "sentinel_enabled", value: enabled ? "true" : "false")
        }
        if enabled {
            startSentinel()
        } else {
            cleaner.stopTrashSentinel()
        }
    }

    private func startSentinel() {
        let existing = cleaner.inspectTrashedAppsNow()
        if !existing.isEmpty {
            sentinelEvents = existing
        }
        cleaner.startTrashSentinel { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !self.sentinelEvents.contains(where: { $0.bundleID == event.bundleID }) {
                    self.sentinelEvents.insert(event, at: 0)
                }
            }
        }
    }

    func loadInstalledAppsAsync() {
        let broker = cleaner
        Task { @MainActor [weak self] in
            let (apps, orphans) = await Task.detached(priority: .utility) {
                (broker.scanApplications(limit: 80), broker.scanOrphanedLeftovers(limit: 40))
            }.value
            guard let self else { return }
            self.installedApps = apps
            self.orphanedLeftovers = orphans
            if self.selectedApp == nil, let first = apps.first {
                self.selectApp(first)
            }
        }
    }

    func selectApp(_ app: InstalledAppSummary) {
        selectedApp = app
        let broker = cleaner
        Task { @MainActor [weak self] in
            let artifacts = await Task.detached(priority: .utility) {
                broker.inspectApp(bundleID: app.bundleID, appName: app.name, appPath: app.path)
            }.value
            guard let self else { return }
            self.inspectedArtifacts = artifacts
            self.selectedArtifactPaths = Set(artifacts.map(\.path))
        }
    }

    func trashSelectedArtifacts() -> [String: Any] {
        let paths = Array(selectedArtifactPaths)
        let res: [String: Any]
        if let app = selectedApp {
            let plan = cleaner.buildUninstallPreview(bundleID: app.bundleID, paths: paths, ignoreRunningTargetApp: true)
            let report = cleaner.executeUninstall(plan: plan, bundleID: app.bundleID)
            lastExecutionReport = report
            persistUndoHistory()
            let trashed = report.trashed.map(\.originalPath)
            var blocked: [String] = []
            for skipped in report.skipped {
                if case .missingAtExecution = skipped.reason { continue }
                blocked.append(skipped.path)
            }
            let failed = report.failed.map(\.path)
            let freedBytes = report.reclaimedBytes
            res = [
                "ok": failed.isEmpty && blocked.isEmpty,
                "trashed": trashed,
                "blocked": blocked,
                "failed": failed,
                "freed_bytes": freedBytes,
                "freed_mb": ((Double(freedBytes) / 1_048_576.0) * 100).rounded() / 100,
                "batch_id": report.batchID
            ]
            if !FileManager.default.fileExists(atPath: app.path) {
                selectedApp = nil
                inspectedArtifacts = []
                selectedArtifactPaths = []
            } else {
                selectApp(app)
            }
            loadInstalledAppsAsync()
        } else {
            res = cleaner.trashPaths(paths)
            persistUndoHistory()
        }
        refreshFreeSpaceSummary()
        return res
    }

    func presentUninstallPreview() {
        let paths = Array(selectedArtifactPaths)
        guard let app = selectedApp, !paths.isEmpty else { return }
        let plan = cleaner.buildUninstallPreview(
            bundleID: app.bundleID,
            paths: paths,
            ignoreRunningTargetApp: true
        )
        pendingUninstallBundleID = app.bundleID
        pendingPlanCompletion = { [weak self] in
            guard let self else { return }
            if !FileManager.default.fileExists(atPath: app.path) {
                self.selectedApp = nil
                self.inspectedArtifacts = []
                self.selectedArtifactPaths = []
            } else {
                self.selectApp(app)
            }
            self.loadInstalledAppsAsync()
        }
        pendingDeletionPlan = plan
    }

    func trashSentinelLeftovers(_ event: TrashSentinelEvent) -> [String: Any] {
        let res = cleaner.trashPaths(event.leftovers.map(\.path))
        sentinelEvents.removeAll { $0.id == event.id }
        refreshFreeSpaceSummary()
        return res
    }

    func trashSelectedOrphans() -> [String: Any] {
        let res = cleaner.trashPaths(Array(selectedOrphanPaths))
        selectedOrphanPaths.removeAll()
        loadInstalledAppsAsync()
        refreshFreeSpaceSummary()
        return res
    }

    // MARK: - Dev & System Caches

    func scanDevAndSystemCachesAsync() {
        isScanningCaches = true
        let broker = cleaner
        Task { @MainActor [weak self] in
            let dev = await Task.detached(priority: .utility) {
                broker.scanDeveloperCaches()
            }.value
            let junk = broker.scanReclaimableJunk()
            guard let self else { return }
            self.systemJunkSummary = junk
            self.devCaches = dev
            // 안전 가드: 스캔 시 항상 기본 미선택 상태 유지
            self.selectedDevCacheKinds.removeAll()
            self.isScanningCaches = false
        }
    }

    func trashSelectedDevCaches() -> CollectorTrashReport {
        let chosen = devCaches.filter { selectedDevCacheKinds.contains($0.kind) }
        let report = cleaner.trashDeveloperCaches(chosen)
        selectedDevCacheKinds.removeAll()
        scanDevAndSystemCachesAsync()
        refreshFreeSpaceSummary()
        return report
    }

    // MARK: - Updates & LaunchAgents

    func loadUpdatesAndAgentsAsync() {
        let broker = cleaner
        Task { @MainActor [weak self] in
            let (sources, agents) = await Task.detached(priority: .utility) {
                (broker.scanAppUpdateSources(limit: 80), broker.scanLaunchAgents())
            }.value
            guard let self else { return }
            self.updateEntries = sources
            self.launchAgents = agents
        }
    }

    func checkOnlineUpdatesAsync() {
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        let current = updateEntries.isEmpty ? cleaner.scanAppUpdateSources(limit: 80) : updateEntries
        let broker = cleaner
        Task { @MainActor [weak self] in
            let checked = await broker.checkSparkleUpdates(entries: current)
            guard let self else { return }
            self.updateEntries = checked
            self.isCheckingUpdates = false
        }
    }

    func toggleLaunchAgent(_ agent: LaunchAgentEntry) -> Bool {
        let ok = cleaner.setUserLaunchAgentDisabled(plistPath: agent.plistPath, disabled: !agent.isDisabled)
        if ok {
            launchAgents = cleaner.scanLaunchAgents()
        }
        return ok
    }

    func refreshFreeSpaceSummary() {
        let cap = scanner.volumeCapacity(for: "/")
        let freeGB = Int((Double(cap.availableBytes) / 1_073_741_824.0).rounded())
        cachedMenuBarSummary = "Free \(freeGB)G"
    }

    // MARK: - Deletion Preview, Safe Execute & Undo History

    private func persistUndoHistory() {
        trashRecords = cleaner.allTrashRecords()
        if let host = boundHost,
           let data = cleaner.exportUndoHistoryJSON(),
           let text = String(data: data, encoding: .utf8) {
            try? host.vault.setKV(pluginID: Self.pluginID, key: "undo_history_v1", value: text)
        }
    }

    func presentCollectorDeletionPreview() {
        let requests = collectedNodes.map { node in
            CleanerPreviewRequestItem(
                path: node.path,
                displayName: node.name,
                category: "Disk Map",
                reason: "Selected in Disk Map Collector"
            )
        }
        let plan = cleaner.buildDeletionPreview(requests: requests, protectUserDocumentSubtrees: false)
        pendingPlanCompletion = { [weak self] in
            guard let self else { return }
            let trashedSet = Set((self.lastExecutionReport?.trashed ?? []).map(\.originalPath))
            self.collectedNodes.removeAll { trashedSet.contains($0.path) }
            if !trashedSet.isEmpty {
                self.startDiskScan(root: self.scanRootURL)
            }
        }
        pendingDeletionPlan = plan
    }

    func presentDuplicateDeletionPreview() {
        guard let result = duplicateResult else { return }
        let sanitized = CleanerDuplicateSelectionGuard.sanitizeSelection(
            selectedPaths: selectedDuplicatePaths,
            groups: result.duplicateGroups
        )
        selectedDuplicatePaths = sanitized.allowed
        let groupCounts = CleanerDuplicateSelectionGuard.groupTotalCounts(groups: result.duplicateGroups)

        var requests: [CleanerPreviewRequestItem] = []
        for group in result.duplicateGroups {
            for item in group.items where sanitized.allowed.contains(item.path) {
                requests.append(CleanerPreviewRequestItem(
                    path: item.path,
                    displayName: item.fileName,
                    category: "Duplicate",
                    reason: "Duplicate copy (SHA-256 \(String(group.sha256.prefix(8))))",
                    duplicateGroupID: group.id
                ))
            }
        }
        let plan = cleaner.buildDeletionPreview(
            requests: requests,
            protectUserDocumentSubtrees: false,
            duplicateGroupTotalCounts: groupCounts
        )
        pendingPlanCompletion = { [weak self] in
            guard let self else { return }
            self.selectedDuplicatePaths.removeAll()
            self.startDuplicateScan(root: self.duplicateScanRootURL)
        }
        pendingDeletionPlan = plan
    }

    func presentLargeFileDeletionPreview() {
        guard let result = duplicateResult else { return }
        let requests = result.largeFiles
            .filter { selectedLargeFilePaths.contains($0.path) }
            .map { item in
                CleanerPreviewRequestItem(
                    path: item.path,
                    displayName: item.fileName,
                    category: "Large File",
                    reason: "Selected large file (\(CleanerSunburstView.formatBytes(item.allocatedSize)))"
                )
            }
        let plan = cleaner.buildDeletionPreview(requests: requests, protectUserDocumentSubtrees: false)
        pendingPlanCompletion = { [weak self] in
            guard let self else { return }
            self.selectedLargeFilePaths.removeAll()
            self.startDuplicateScan(root: self.duplicateScanRootURL)
        }
        pendingDeletionPlan = plan
    }

    @discardableResult
    func confirmPendingDeletionPlan() -> CleanerExecutionReport? {
        guard let plan = pendingDeletionPlan else { return nil }
        pendingDeletionPlan = nil
        let uninstallBundleID = pendingUninstallBundleID
        pendingUninstallBundleID = nil
        let report: CleanerExecutionReport
        if let bid = uninstallBundleID {
            report = cleaner.executeUninstall(plan: plan, bundleID: bid)
        } else {
            report = cleaner.executeDeletionPlan(plan)
        }
        lastExecutionReport = report
        persistUndoHistory()
        refreshFreeSpaceSummary()
        pendingPlanCompletion?()
        pendingPlanCompletion = nil
        return report
    }

    func cancelPendingDeletionPlan() {
        pendingDeletionPlan = nil
        pendingUninstallBundleID = nil
        pendingPlanCompletion = nil
    }

    func restoreTrashRecord(_ record: CleanerTrashRecord) -> CleanerRestoreOutcome {
        let outcome = cleaner.restoreTrashRecord(id: record.id)
        persistUndoHistory()
        refreshFreeSpaceSummary()
        return outcome
    }

    // MARK: - Duplicate & Large File Scanner

    func startDuplicateScan(root: URL) {
        duplicateCancellation?.cancel()
        let token = CleanerScanCancellation()
        duplicateCancellation = token
        duplicateScanRootURL = root
        isScanningDuplicates = true
        selectedDuplicatePaths.removeAll()
        selectedLargeFilePaths.removeAll()
        duplicateProgress = DuplicateScanProgress(phase: .enumerating, scannedFiles: 0, candidateFiles: 0, hashedFiles: 0)

        let broker = cleaner
        let minLarge = minLargeFileBytes
        Task { @MainActor [weak self] in
            let res = await Task.detached(priority: .userInitiated) {
                broker.scanDuplicatesAndLargeFiles(
                    rootURL: root,
                    minDuplicateBytes: 1_024,
                    minLargeFileBytes: minLarge,
                    maxLargeFiles: 100,
                    cancellation: token
                ) { prog in
                    Task { @MainActor [weak self] in
                        self?.duplicateProgress = prog
                    }
                }
            }.value
            guard let self else { return }
            self.isScanningDuplicates = false
            self.duplicateResult = res
        }
    }

    func cancelDuplicateScan() {
        duplicateCancellation?.cancel()
        isScanningDuplicates = false
    }

    func toggleDuplicateSelection(path: String, group: DuplicateFileGroup) {
        if selectedDuplicatePaths.contains(path) {
            selectedDuplicatePaths.remove(path)
        } else {
            var next = selectedDuplicatePaths
            next.insert(path)
            let sanitized = CleanerDuplicateSelectionGuard.sanitizeSelection(
                selectedPaths: next,
                groups: [group]
            )
            selectedDuplicatePaths = sanitized.allowed
        }
    }

    func autoSelectRedundantDuplicates() {
        guard let groups = duplicateResult?.duplicateGroups else { return }
        selectedDuplicatePaths = CleanerDuplicateSelectionGuard.autoSelectRedundantCopies(groups: groups)
    }

    // MARK: - Perceptual-Hash Similar Photo Finder

    func startSimilarPhotoScan(root: URL) {
        similarPhotoCancellation?.cancel()
        let token = CleanerScanCancellation()
        similarPhotoCancellation = token
        duplicateScanRootURL = root
        isScanningSimilarPhotos = true
        selectedSimilarPhotoPaths.removeAll()
        similarPhotoProgress = SimilarPhotoScanProgress(
            phase: .enumerating,
            scannedFiles: 0,
            candidatePhotos: 0,
            hashedPhotos: 0
        )

        let broker = cleaner
        let maxDistance = similarPhotoMaxDistance
        Task { @MainActor [weak self] in
            let res = await Task.detached(priority: .userInitiated) {
                broker.scanSimilarPhotos(
                    rootURL: root,
                    maxHammingDistance: maxDistance,
                    cancellation: token
                ) { prog in
                    Task { @MainActor [weak self] in
                        self?.similarPhotoProgress = prog
                    }
                }
            }.value
            guard let self else { return }
            self.isScanningSimilarPhotos = false
            self.similarPhotoResult = res
        }
    }

    func cancelSimilarPhotoScan() {
        similarPhotoCancellation?.cancel()
        isScanningSimilarPhotos = false
    }

    func toggleSimilarPhotoSelection(path: String, group: SimilarPhotoGroup) {
        if selectedSimilarPhotoPaths.contains(path) {
            selectedSimilarPhotoPaths.remove(path)
        } else {
            var next = selectedSimilarPhotoPaths
            next.insert(path)
            let sanitized = CleanerSimilarPhotoSelectionGuard.sanitizeSelection(
                selectedPaths: next,
                groups: [group]
            )
            selectedSimilarPhotoPaths = sanitized.allowed
        }
    }

    func presentSimilarPhotoDeletionPreview() {
        guard let result = similarPhotoResult, !selectedSimilarPhotoPaths.isEmpty else { return }
        let sanitized = CleanerSimilarPhotoSelectionGuard.sanitizeSelection(
            selectedPaths: selectedSimilarPhotoPaths,
            groups: result.groups
        )
        selectedSimilarPhotoPaths = sanitized.allowed
        let groupCounts = CleanerSimilarPhotoSelectionGuard.groupTotalCounts(groups: result.groups)

        var requests: [CleanerPreviewRequestItem] = []
        for group in result.groups {
            for item in group.items where sanitized.allowed.contains(item.path) {
                requests.append(CleanerPreviewRequestItem(
                    path: item.path,
                    displayName: item.fileName,
                    category: "Similar Photo",
                    reason: "Similar photo (dHash \(String(format: "%016llx", group.referenceHash).prefix(8)))",
                    duplicateGroupID: group.id
                ))
            }
        }
        let plan = cleaner.buildDeletionPreview(
            requests: requests,
            protectUserDocumentSubtrees: false,
            duplicateGroupTotalCounts: groupCounts
        )
        pendingPlanCompletion = { [weak self] in
            guard let self else { return }
            self.selectedSimilarPhotoPaths.removeAll()
            self.startSimilarPhotoScan(root: self.duplicateScanRootURL)
        }
        pendingDeletionPlan = plan
    }
}

// MARK: - FlagshipStudioModule Conformance

public struct CleanerFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.cleanerID

    public init() {}

    public func makeHubStudioView(
        host: PluginHost,
        appState: ModivAppState,
        availableWidth: CGFloat
    ) -> AnyView {
        AnyView(
            CleanerStudioView(
                viewModel: .shared,
                host: host,
                appState: appState,
                availableWidth: availableWidth
            )
        )
    }

    public func makePopoverCompactView(
        host: PluginHost,
        appState: ModivAppState
    ) -> AnyView {
        AnyView(
            CleanerPopoverCompactView(
                viewModel: .shared,
                host: host,
                appState: appState
            )
        )
    }

    public func liveMenuBarSummary() -> String {
        CleanerViewModel.shared.liveMenuBarSummary()
    }

    public func estimatedMemoryBytes() -> UInt64 {
        CleanerViewModel.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        CleanerViewModel.shared.activate(host: host)
    }

    public func suspend() {
        CleanerViewModel.shared.suspend()
    }

    public func teardown() {
        CleanerViewModel.shared.teardown()
    }
}

// MARK: - Main Cleaner Studio View

struct CleanerStudioView: View {
    @ObservedObject var viewModel: CleanerViewModel
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    private var compact: Bool { availableWidth < 720 }
    private var splitListHeight: CGFloat { max(180, min(680, appState.windowHeight - 405)) }
    private var detailListHeight: CGFloat { max(140, splitListHeight - 54) }
    private var orphanListHeight: CGFloat { max(160, min(560, appState.windowHeight - 465)) }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if !viewModel.hasFullDiskAccess {
                    FlagshipPermissionBanner(kind: .fullDiskAccess, lang: appState.lang) {
                        viewModel.hasFullDiskAccess = PermissionCenter.shared.isGranted(.fullDiskAccess)
                    }
                }

                if let firstSentinel = viewModel.sentinelEvents.first {
                    trashSentinelBanner(firstSentinel)
                }

                HStack(spacing: 10) {
                    FlagshipTabBar(items: CleanerStudioTab.allCases, selection: $viewModel.selectedTab) { tab in
                        tab.label(lang: appState.lang)
                    }
                    Spacer(minLength: 4)
                    StatusPill(
                        label: L10n.t("cleaner.status.recoverable_trash", lang: appState.lang),
                        icon: "checkmark.shield.fill",
                        tone: .ok
                    )
                }

                if let report = viewModel.lastExecutionReport {
                    CleanerExecutionReportBanner(report: report, lang: appState.lang) {
                        viewModel.lastExecutionReport = nil
                    }
                }

                switch viewModel.selectedTab {
                case .diskMap:
                    diskMapTab
                case .appsUninstaller:
                    appUninstallerTab
                case .devSystemCaches:
                    devAndSystemCachesTab
                case .duplicates:
                    CleanerDuplicatesTabView(viewModel: viewModel, appState: appState)
                case .undoHistory:
                    CleanerUndoHistoryTabView(viewModel: viewModel, appState: appState)
                case .updatesLogin:
                    updatesAndLoginTab
                }
            }
            .padding(.bottom, 16)
        }
        .onAppear { viewModel.onStudioAppear(host: host) }
        .sheet(item: $viewModel.pendingDeletionPlan) { plan in
            CleanerDeletionPreviewSheet(
                plan: plan,
                lang: appState.lang,
                onCancel: { viewModel.cancelPendingDeletionPlan() },
                onConfirm: {
                    if let report = viewModel.confirmPendingDeletionPlan() {
                        appState.showToast(
                            L10n.tf("cleaner.toast.trashed_reclaimed", lang: appState.lang, report.trashed.count, CleanerSunburstView.formatBytes(report.reclaimedBytes))
                        )
                    }
                }
            )
        }
    }

    private func trashSentinelBanner(_ event: TrashSentinelEvent) -> some View {
        HStack(spacing: 12) {
            Glyph("trash.circle.fill", 18)
                .foregroundStyle(M.warn)
                .frame(width: 36, height: 36)
                .background(M.warn.opacity(0.15), in: M.shape(10))

            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tf("cleaner.sentinel.detected", lang: appState.lang, event.appName, event.leftovers.count))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(event.bundleID) · \(CleanerSunburstView.formatBytes(event.totalLeftoverBytes))")
                    .font(M.Fonts.caption.monospacedDigit())
                    .foregroundStyle(M.sub)
            }

            Spacer(minLength: 6)

            Action("trash", L10n.t("cleaner.sentinel.clean_leftovers", lang: appState.lang), kind: .primary) {
                let res = viewModel.trashSentinelLeftovers(event)
                let mb = (res["freed_mb"] as? Double) ?? 0
                appState.showToast(L10n.tf("cleaner.sentinel.toast_moved_mb", lang: appState.lang, mb))
            }
        }
        .padding(14)
        .background(M.warn.opacity(0.10), in: M.shape(16))
    }

    // MARK: - Tab 1: Sunburst Disk Map + Collector

    private var diskMapTab: some View {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let presets: [(String, URL)] = [
            (L10n.t("cleaner.disk.preset.user_caches", lang: appState.lang), home.appendingPathComponent("Library/Caches")),
            ("~/Library", home.appendingPathComponent("Library")),
            (L10n.t("cleaner.disk.preset.home", lang: appState.lang), home),
            ("/Applications", URL(fileURLWithPath: "/Applications"))
        ]

        return VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: L10n.t("cleaner.disk.title", lang: appState.lang),
                icon: "chart.pie.fill",
                tint: FlagshipPalette.primary,
                headerTrailing: {
                    if viewModel.isScanningDisk {
                        Action("stop.fill", L10n.t("cleaner.disk.cancel", lang: appState.lang), kind: .destructive) {
                            viewModel.cancelDiskScan()
                        }
                    } else {
                        Action("arrow.clockwise", L10n.t("cleaner.disk.rescan", lang: appState.lang), kind: .selected) {
                            viewModel.startDiskScan(root: viewModel.scanRootURL)
                        }
                    }
                }
            ) {
                FlowChipLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(presets, id: \.1) { preset in
                        let active = viewModel.scanRootURL.standardizedFileURL == preset.1.standardizedFileURL
                        Action("folder", preset.0, kind: active ? .selected : .soft) {
                            viewModel.startDiskScan(root: preset.1)
                        }
                    }
                    Action("folder.badge.plus", L10n.t("cleaner.disk.choose_folder", lang: appState.lang), kind: .soft) {
                        chooseCustomScanFolder()
                    }
                }

                if viewModel.isScanningDisk, let prog = viewModel.diskScanProgress {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.tf("cleaner.disk.scanning", lang: appState.lang, prog.scannedFiles, CleanerSunburstView.formatBytes(prog.scannedBytes)))
                                .font(M.Fonts.label.monospacedDigit())
                                .foregroundStyle(M.ink)
                            Text(prog.currentPath)
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.quiet)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                    }
                    .padding(11)
                    .background(M.over, in: M.shape(11))
                } else if let current = viewModel.currentDiskNode {
                    CleanerSunburstView(
                        rootNode: current,
                        breadcrumbPath: viewModel.breadcrumbStack,
                        collectedPaths: viewModel.collectedPathSet,
                        lang: appState.lang,
                        compact: compact,
                        onDrillDown: { viewModel.drillDown(to: $0) },
                        onSelectBreadcrumb: { viewModel.selectBreadcrumb(index: $0) },
                        onGoUp: { viewModel.goUpOneLevel() },
                        onToggleCollect: { viewModel.toggleCollect($0) },
                        onRevealInFinder: { _ = CleanerAuditBroker.shared.revealPath($0) }
                    )
                }
            }

            collectorDockCard
        }
    }

    private var collectorDockCard: some View {
        FlagshipSectionCard(
            title: L10n.t("cleaner.collector.title", lang: appState.lang),
            icon: "tray.full.fill",
            tint: viewModel.collectedNodes.isEmpty ? M.sub : M.danger,
            headerTrailing: {
                Text(L10n.tf("cleaner.collector.summary", lang: appState.lang, viewModel.collectedNodes.count, CleanerSunburstView.formatBytes(viewModel.totalCollectedBytes)))
                    .font(M.Fonts.metric)
                    .foregroundStyle(viewModel.collectedNodes.isEmpty ? M.sub : M.danger)
            }
        ) {
            if viewModel.collectedNodes.isEmpty {
                Text(L10n.t("cleaner.collector.empty", lang: appState.lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
            } else {
                VStack(spacing: 6) {
                    ForEach(viewModel.collectedNodes) { node in
                        HStack(spacing: 8) {
                            Glyph(node.isDirectory ? "folder.fill" : "doc.fill", 12).foregroundStyle(M.danger)
                            Text(node.path)
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.ink)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(CleanerSunburstView.formatBytes(node.sizeBytes))
                                .font(M.Fonts.metric)
                                .foregroundStyle(M.sub)
                            Tool("xmark", L10n.t("cleaner.collector.remove", lang: appState.lang), side: 22) {
                                viewModel.toggleCollect(node)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(M.over, in: M.shape(9))
                    }
                }

                HStack(spacing: 8) {
                    Action("xmark", L10n.t("cleaner.collector.clear", lang: appState.lang), kind: .soft) {
                        viewModel.collectedNodes.removeAll()
                    }
                    Spacer()
                    Primary(
                        title: "\(L10n.t("cleaner.preview.button", lang: appState.lang)) (\(CleanerSunburstView.formatBytes(viewModel.totalCollectedBytes)))",
                        icon: "eye"
                    ) {
                        viewModel.presentCollectorDeletionPreview()
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: App Uninstaller (8-Area) & Orphaned Leftovers

    private var appUninstallerTab: some View {
        let q = viewModel.appSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filteredApps = q.isEmpty
            ? viewModel.installedApps
            : viewModel.installedApps.filter {
                $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q)
            }

        return VStack(alignment: .leading, spacing: 14) {
            FlagshipToggleRow(
                icon: "bin.xmark.fill",
                tint: FlagshipPalette.primary,
                title: L10n.t("cleaner.sentinel.toggle_title", lang: appState.lang),
                subtitle: L10n.t("cleaner.sentinel.toggle_subtitle", lang: appState.lang),
                isOn: Binding(
                    get: { viewModel.sentinelEnabled },
                    set: { viewModel.setSentinelEnabled($0) }
                )
            )

            HStack(spacing: 8) {
                Action("app.badge.checkmark", L10n.tf("cleaner.uninstaller.installed_apps_count", lang: appState.lang, viewModel.installedApps.count), kind: viewModel.showOrphansMode ? .soft : .selected) {
                    viewModel.showOrphansMode = false
                }
                Action("doc.questionmark", L10n.tf("cleaner.uninstaller.orphans_count", lang: appState.lang, viewModel.orphanedLeftovers.count), kind: viewModel.showOrphansMode ? .selected : .soft) {
                    viewModel.showOrphansMode = true
                }
                Spacer()
                Tool("arrow.clockwise", L10n.t("common.refresh", lang: appState.lang), side: 28) {
                    viewModel.loadInstalledAppsAsync()
                }
            }

            if viewModel.showOrphansMode {
                orphansCard
            } else {
                Field(hint: L10n.t("cleaner.uninstaller.search_hint", lang: appState.lang), value: $viewModel.appSearchQuery)

                if compact {
                    VStack(spacing: 12) {
                        installedAppsListCard(filteredApps)
                        selectedAppLeftoversCard
                    }
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        installedAppsListCard(filteredApps).frame(maxWidth: 320)
                        selectedAppLeftoversCard.frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private func installedAppsListCard(_ apps: [InstalledAppSummary]) -> some View {
        FlagshipSectionCard(
            title: L10n.tf("cleaner.uninstaller.installed_list_title", lang: appState.lang, apps.count),
            icon: "square.grid.2x2.fill",
            tint: FlagshipPalette.primary
        ) {
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 5) {
                    ForEach(apps) { app in
                        let active = viewModel.selectedApp?.bundleID == app.bundleID
                        Button {
                            viewModel.selectApp(app)
                        } label: {
                            HStack(spacing: 9) {
                                AppGlyph(bundle: app.bundleID, size: 22)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(app.name)
                                        .font(M.Fonts.body)
                                        .fontWeight(active ? .bold : .medium)
                                        .foregroundStyle(active ? M.selectedInk : M.ink)
                                        .lineLimit(1)
                                    Text(app.bundleID)
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.quiet)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(CleanerSunburstView.formatBytes(app.sizeBytes))
                                    .font(M.Fonts.metric)
                                    .foregroundStyle(M.sub)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(active ? M.selectedRow : M.over, in: M.shape(10))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.trailing, 4)
            }
            .frame(height: compact ? 220 : splitListHeight)
        }
    }

    private var selectedAppLeftoversCard: some View {
        let totalSelected = viewModel.inspectedArtifacts
            .filter { viewModel.selectedArtifactPaths.contains($0.path) }
            .reduce(UInt64(0)) { $0 &+ $1.sizeBytes }

        return FlagshipSectionCard(
            title: viewModel.selectedApp.map { L10n.tf("cleaner.uninstaller.selected_app_title", lang: appState.lang, $0.name) }
                ?? L10n.t("cleaner.uninstaller.select_app_placeholder", lang: appState.lang),
            icon: "magnifyingglass.circle.fill",
            tint: FlagshipPalette.secondary,
            headerTrailing: {
                Text(CleanerSunburstView.formatBytes(totalSelected))
                    .font(M.Fonts.metric)
                    .foregroundStyle(FlagshipPalette.secondary)
            }
        ) {
            if viewModel.inspectedArtifacts.isEmpty {
                FlagshipEmptyState(
                    icon: "checkmark.seal.fill",
                    title: L10n.t("cleaner.uninstaller.no_leftovers_title", lang: appState.lang),
                    subtitle: L10n.t("cleaner.uninstaller.no_leftovers_subtitle", lang: appState.lang)
                )
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 6) {
                            ForEach(viewModel.inspectedArtifacts) { art in
                                let checked = viewModel.selectedArtifactPaths.contains(art.path)
                                HStack(spacing: 8) {
                                    Button {
                                        if checked { viewModel.selectedArtifactPaths.remove(art.path) }
                                        else { viewModel.selectedArtifactPaths.insert(art.path) }
                                    } label: {
                                        Glyph(checked ? "checkmark.circle.fill" : "circle", 15)
                                            .foregroundStyle(checked ? FlagshipPalette.primary : M.quiet)
                                    }
                                    .buttonStyle(.plain)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(art.localizedCategory { L10n.t($0, lang: appState.lang) })
                                            .font(M.Fonts.small)
                                            .foregroundStyle(FlagshipPalette.primary)
                                        Text(art.path)
                                            .font(M.Fonts.caption)
                                            .foregroundStyle(M.sub)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                    Text(CleanerSunburstView.formatBytes(art.sizeBytes))
                                        .font(M.Fonts.metric)
                                        .foregroundStyle(M.ink)
                                    Tool("folder", L10n.t("cleaner.common.reveal_in_finder", lang: appState.lang), side: 22) {
                                        _ = CleanerAuditBroker.shared.revealPath(art.path)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(M.over, in: M.shape(10))
                            }
                        }
                        .padding(.trailing, 4)
                    }
                    .frame(height: compact ? 200 : detailListHeight)

                    HStack {
                        Action("checkmark.circle", L10n.t("cleaner.common.select_all", lang: appState.lang), kind: .soft) {
                            viewModel.selectedArtifactPaths = Set(viewModel.inspectedArtifacts.map(\.path))
                        }
                        Action("circle", L10n.t("cleaner.common.clear_selection", lang: appState.lang), kind: .soft) {
                            viewModel.selectedArtifactPaths.removeAll()
                        }
                        Spacer()
                        Primary(
                            title: L10n.t("cleaner.uninstaller.uninstall_button", lang: appState.lang),
                            icon: "trash"
                        ) {
                            viewModel.presentUninstallPreview()
                        }
                        .disabled(viewModel.selectedArtifactPaths.isEmpty)
                    }
                }
            }
        }
    }

    private var orphansCard: some View {
        let selectedBytes = viewModel.orphanedLeftovers
            .filter { viewModel.selectedOrphanPaths.contains($0.path) }
            .reduce(UInt64(0)) { $0 &+ $1.sizeBytes }

        return FlagshipSectionCard(
            title: L10n.t("cleaner.orphans.title", lang: appState.lang),
            icon: "doc.questionmark.fill",
            tint: FlagshipPalette.amber,
            headerTrailing: {
                Text(CleanerSunburstView.formatBytes(selectedBytes))
                    .font(M.Fonts.metric)
                    .foregroundStyle(FlagshipPalette.amber)
            }
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Glyph("info.circle.fill", 13).foregroundStyle(M.accent)
                    Text(L10n.t("cleaner.orphans.info", lang: appState.lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.ink)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(M.accent.opacity(0.11), in: M.shape(10))

                if viewModel.orphanedLeftovers.isEmpty {
                    FlagshipEmptyState(
                        icon: "checkmark.shield.fill",
                        title: L10n.t("cleaner.orphans.empty_title", lang: appState.lang),
                        subtitle: L10n.t("cleaner.orphans.empty_subtitle", lang: appState.lang)
                    )
                } else {
                    HStack(spacing: 8) {
                        Action("checkmark.circle.fill", L10n.tf("cleaner.orphans.select_all_count", lang: appState.lang, viewModel.orphanedLeftovers.count), kind: .soft) {
                            viewModel.selectedOrphanPaths = Set(viewModel.orphanedLeftovers.map(\.path))
                        }
                        Action("sparkles", L10n.t("cleaner.orphans.caches_only", lang: appState.lang), kind: .soft) {
                            viewModel.selectedOrphanPaths = Set(
                                viewModel.orphanedLeftovers
                                    .filter { $0.category == "Caches" || $0.category == "Saved Application State" }
                                    .map(\.path)
                            )
                        }
                        Action("circle", L10n.t("cleaner.common.clear_selection", lang: appState.lang), kind: .soft) {
                            viewModel.selectedOrphanPaths.removeAll()
                        }
                        Spacer()
                    }

                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 6) {
                            ForEach(viewModel.orphanedLeftovers) { orphan in
                                let checked = viewModel.selectedOrphanPaths.contains(orphan.path)
                                HStack(spacing: 8) {
                                    Button {
                                        if checked { viewModel.selectedOrphanPaths.remove(orphan.path) }
                                        else { viewModel.selectedOrphanPaths.insert(orphan.path) }
                                    } label: {
                                        Glyph(checked ? "checkmark.circle.fill" : "circle", 15)
                                            .foregroundStyle(checked ? FlagshipPalette.amber : M.quiet)
                                    }
                                    .buttonStyle(.plain)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(orphan.bundleID)
                                            .font(M.Fonts.label)
                                            .foregroundStyle(M.ink)
                                            .lineLimit(1)
                                        Text("\(orphan.category) · \(orphan.path)")
                                            .font(M.Fonts.caption)
                                            .foregroundStyle(M.quiet)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                    Text(CleanerSunburstView.formatBytes(orphan.sizeBytes))
                                        .font(M.Fonts.metric)
                                        .foregroundStyle(M.ink)
                                    Tool("folder", L10n.t("cleaner.common.reveal_in_finder", lang: appState.lang), side: 22) {
                                        _ = CleanerAuditBroker.shared.revealPath(orphan.path)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(M.over, in: M.shape(10))
                            }
                        }
                        .padding(.trailing, 4)
                    }
                    .frame(height: compact ? 200 : orphanListHeight)

                    HStack {
                        Text(L10n.tf("cleaner.orphans.selected_summary", lang: appState.lang, viewModel.selectedOrphanPaths.count, CleanerSunburstView.formatBytes(selectedBytes)))
                            .font(M.Fonts.label)
                            .foregroundStyle(M.sub)
                        Spacer()
                        Primary(
                            title: L10n.tf("cleaner.orphans.trash_selected", lang: appState.lang, viewModel.selectedOrphanPaths.count),
                            icon: "trash"
                        ) {
                            let res = viewModel.trashSelectedOrphans()
                            let count = (res["trashed"] as? [String])?.count ?? 0
                            appState.showToast(L10n.tf("cleaner.orphans.toast_trashed", lang: appState.lang, count))
                        }
                        .disabled(viewModel.selectedOrphanPaths.isEmpty)
                    }
                }
            }
        }
    }

    // MARK: - Tab 3: Developer & System Caches (Safe Guard)

    private var devAndSystemCachesTab: some View {
        let cachesMB = (viewModel.systemJunkSummary["caches_mb"] as? Double) ?? 0
        let logsMB = (viewModel.systemJunkSummary["logs_mb"] as? Double) ?? 0
        let trashMB = (viewModel.systemJunkSummary["trash_mb"] as? Double) ?? 0
        let derivedMB = (viewModel.systemJunkSummary["derived_mb"] as? Double) ?? 0
        let selectedDevBytes = viewModel.devCaches
            .filter { viewModel.selectedDevCacheKinds.contains($0.kind) }
            .reduce(UInt64(0)) { $0 &+ $1.sizeBytes }
        let kpiCols = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: compact ? 2 : 4)

        return VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: kpiCols, spacing: 10) {
                FlagshipKPITile(icon: "archivebox.fill", tint: FlagshipPalette.primary, title: L10n.t("cleaner.kpi.user_caches", lang: appState.lang), value: String(format: "%.1f MB", cachesMB))
                FlagshipKPITile(icon: "doc.text.fill", tint: FlagshipPalette.secondary, title: L10n.t("cleaner.kpi.logs", lang: appState.lang), value: String(format: "%.1f MB", logsMB))
                FlagshipKPITile(icon: "trash.fill", tint: FlagshipPalette.amber, title: L10n.t("cleaner.kpi.trash", lang: appState.lang), value: String(format: "%.1f MB", trashMB))
                FlagshipKPITile(icon: "hammer.fill", tint: FlagshipPalette.indigo, title: "DerivedData", value: String(format: "%.1f MB", derivedMB))
            }

            FlagshipSectionCard(
                title: L10n.t("cleaner.dev.title", lang: appState.lang),
                icon: "wrench.and.screwdriver.fill",
                tint: FlagshipPalette.indigo,
                headerTrailing: {
                    Tool("arrow.clockwise", L10n.t("cleaner.disk.rescan", lang: appState.lang), side: 26) {
                        viewModel.scanDevAndSystemCachesAsync()
                    }
                }
            ) {
                HStack(spacing: 8) {
                    Glyph("exclamationmark.triangle.fill", 13).foregroundStyle(M.warn)
                    Text(L10n.t("cleaner.dev.safety_guard", lang: appState.lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(M.warn.opacity(0.09), in: M.shape(10))

                if viewModel.devCaches.isEmpty {
                    FlagshipEmptyState(
                        icon: "sparkles",
                        title: L10n.t("cleaner.dev.empty_title", lang: appState.lang),
                        subtitle: L10n.t("cleaner.dev.empty_subtitle", lang: appState.lang)
                    )
                } else {
                    VStack(spacing: 6) {
                        ForEach(viewModel.devCaches) { item in
                            let checked = viewModel.selectedDevCacheKinds.contains(item.kind)
                            HStack(spacing: 10) {
                                Button {
                                    if checked { viewModel.selectedDevCacheKinds.remove(item.kind) }
                                    else { viewModel.selectedDevCacheKinds.insert(item.kind) }
                                } label: {
                                    Glyph(checked ? "checkmark.circle.fill" : "circle", 16)
                                        .foregroundStyle(checked ? FlagshipPalette.indigo : M.quiet)
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L10n.t(item.titleLocalizationKey, lang: appState.lang))
                                        .font(M.Fonts.body)
                                        .fontWeight(.medium)
                                        .foregroundStyle(M.ink)
                                    Text(L10n.t(item.ssdRebuildWarningLocalizationKey, lang: appState.lang))
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.sub)
                                        .lineLimit(3)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer()
                                Text(CleanerSunburstView.formatBytes(item.sizeBytes))
                                    .font(M.Fonts.metric)
                                    .foregroundStyle(M.ink)
                                Tool("folder", "Finder", side: 24) {
                                    _ = CleanerAuditBroker.shared.revealPath(item.path)
                                }
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(M.over, in: M.shape(11))
                        }
                    }

                    HStack {
                        Spacer()
                        Primary(
                            title: L10n.tf("cleaner.dev.trash_selected", lang: appState.lang, CleanerSunburstView.formatBytes(selectedDevBytes)),
                            icon: "trash"
                        ) {
                            let rep = viewModel.trashSelectedDevCaches()
                            appState.showToast(
                                L10n.tf("cleaner.dev.toast_trashed", lang: appState.lang, rep.trashed.count, CleanerSunburstView.formatBytes(rep.freedBytes))
                            )
                        }
                        .disabled(viewModel.selectedDevCacheKinds.isEmpty)
                    }
                }
            }
        }
    }

    // MARK: - Tab 4: App Updates (Sparkle / Homebrew Cask) & LaunchAgents

    private var updatesAndLoginTab: some View {
        let sparkleCount = viewModel.updateEntries.filter { $0.source == .sparkle }.count
        let caskCount = viewModel.updateEntries.filter { $0.source == .homebrewCask }.count
        let availCount = viewModel.updateEntries.filter(\.hasUpdate).count

        return VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: L10n.t("cleaner.updates.title", lang: appState.lang),
                icon: "arrow.down.app.fill",
                tint: FlagshipPalette.primary,
                headerTrailing: {
                    HStack(spacing: 8) {
                        StatusPill(label: "Sparkle \(sparkleCount) · Cask \(caskCount)", tone: .neutral)
                        Action(
                            viewModel.isCheckingUpdates ? "hourglass" : "arrow.triangle.2.circlepath",
                            viewModel.isCheckingUpdates ? L10n.t("cleaner.updates.checking", lang: appState.lang) : L10n.t("cleaner.updates.check_now", lang: appState.lang),
                            kind: .primary
                        ) {
                            viewModel.checkOnlineUpdatesAsync()
                        }
                    }
                }
            ) {
                if availCount > 0 {
                    StatusPill(
                        label: L10n.tf("cleaner.updates.available_count", lang: appState.lang, availCount),
                        icon: "sparkles",
                        tone: .ok
                    )
                }

                let tracked = viewModel.updateEntries.filter { $0.source != .localOnly }
                let displayList = tracked.isEmpty ? Array(viewModel.updateEntries.prefix(12)) : Array(tracked.prefix(20))

                VStack(spacing: 6) {
                    ForEach(displayList) { entry in
                        HStack(spacing: 10) {
                            AppGlyph(bundle: entry.bundleID, size: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.appName)
                                    .font(M.Fonts.body)
                                    .fontWeight(.medium)
                                    .foregroundStyle(M.ink)
                                Text(entry.source == .sparkle ? "Sparkle Feed" : (entry.source == .homebrewCask ? "Homebrew Cask (\(entry.caskToken ?? ""))" : entry.bundleID))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.quiet)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if let latest = entry.latestVersion, entry.hasUpdate {
                                StatusPill(label: "v\(entry.currentVersion) -> v\(latest)", tone: .ok)
                            } else {
                                Text("v\(entry.currentVersion)")
                                    .font(M.Fonts.metric)
                                    .foregroundStyle(M.sub)
                            }
                            Tool("folder", "Finder", side: 24) {
                                _ = CleanerAuditBroker.shared.revealPath(entry.appPath)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(M.over, in: M.shape(10))
                    }
                }
            }

            FlagshipSectionCard(
                title: L10n.t("cleaner.login.title", lang: appState.lang),
                icon: "gearshape.2.fill",
                tint: FlagshipPalette.secondary,
                headerTrailing: {
                    StatusPill(label: L10n.tf("cleaner.login.count", lang: appState.lang, viewModel.launchAgents.count), tone: .neutral)
                }
            ) {
                if viewModel.launchAgents.isEmpty {
                    FlagshipEmptyState(
                        icon: "checkmark.circle",
                        title: L10n.t("cleaner.login.empty_title", lang: appState.lang),
                        subtitle: L10n.t("cleaner.login.empty_subtitle", lang: appState.lang)
                    )
                } else {
                    VStack(spacing: 6) {
                        ForEach(viewModel.launchAgents.prefix(20)) { agent in
                            HStack(spacing: 10) {
                                Glyph(agent.isUserScope ? "person.crop.circle" : "lock.desktopcomputer", 14)
                                    .foregroundStyle(agent.isDisabled ? M.quiet : FlagshipPalette.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(agent.label)
                                        .font(M.Fonts.body)
                                        .fontWeight(.medium)
                                        .foregroundStyle(agent.isDisabled ? M.sub : M.ink)
                                        .lineLimit(1)
                                    Text(agent.program)
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.quiet)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                if agent.isUserScope {
                                    Button {
                                        if viewModel.toggleLaunchAgent(agent) {
                                            appState.showToast(L10n.tf("cleaner.login.toast_updated", lang: appState.lang, agent.label))
                                        }
                                    } label: {
                                        ModivSwitch(isOn: !agent.isDisabled)
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    StatusPill(label: L10n.t("cleaner.login.system_ro", lang: appState.lang), tone: .neutral)
                                }
                                Tool("folder", "Finder", side: 24) {
                                    _ = CleanerAuditBroker.shared.revealPath(agent.plistPath)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(M.over, in: M.shape(10))
                        }
                    }
                }
            }
        }
    }

    private func chooseCustomScanFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.t("cleaner.disk.choose_folder_prompt", lang: appState.lang)
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.startDiskScan(root: url)
        }
    }
}

// MARK: - Popover Compact View (376x590)

struct CleanerPopoverCompactView: View {
    @ObservedObject var viewModel: CleanerViewModel
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState

    var body: some View {
        let cap = DiskMapScanner.shared.volumeCapacity(for: "/")
        let totalGB = Double(cap.totalBytes) / 1_073_741_824.0
        let freeGB = Double(cap.availableBytes) / 1_073_741_824.0
        let usedPct = totalGB > 0 ? min(100, max(0, ((totalGB - freeGB) / totalGB) * 100.0)) : 0
        let reclaimMB = (viewModel.systemJunkSummary["total_mb"] as? Double) ?? 0

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Glyph("internaldrive.fill", 13).foregroundStyle(FlagshipPalette.primary)
                        Text(L10n.t("cleaner.popover.startup_free", lang: appState.lang))
                            .font(M.Fonts.label).fontWeight(.semibold).foregroundStyle(M.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer()
                        Text(String(format: "%.1f GB", freeGB))
                            .font(M.Fonts.metric).foregroundStyle(FlagshipPalette.primary)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(M.over)
                            Capsule()
                                .fill(usedPct > 88 ? M.danger : FlagshipPalette.primary)
                                .frame(width: max(6, geo.size.width * (usedPct / 100.0)))
                        }
                    }
                    .frame(height: 8)
                    Text(L10n.tf("cleaner.popover.used_summary", lang: appState.lang, usedPct, totalGB))
                        .font(M.Fonts.caption.monospacedDigit())
                        .foregroundStyle(M.sub)
                }
                .padding(12)
                .background(M.cell, in: M.shape(14))

                FlagshipMetricRow(
                    label: L10n.t("cleaner.popover.reclaimable_junk", lang: appState.lang),
                    value: String(format: "%.1f MB", reclaimMB),
                    icon: "sparkles",
                    tint: FlagshipPalette.secondary
                )

                FlagshipToggleRow(
                    icon: "bin.xmark.fill",
                    tint: FlagshipPalette.primary,
                    title: L10n.t("cleaner.popover.sentinel_title", lang: appState.lang),
                    isOn: Binding(
                        get: { viewModel.sentinelEnabled },
                        set: { viewModel.setSentinelEnabled($0) }
                    )
                )

                if let ev = viewModel.sentinelEvents.first {
                    HStack(spacing: 8) {
                        Glyph("exclamationmark.circle.fill", 13).foregroundStyle(M.warn)
                        Text("\(ev.appName): \(CleanerSunburstView.formatBytes(ev.totalLeftoverBytes))")
                            .font(M.Fonts.caption.monospacedDigit())
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
                        Spacer()
                        Action("trash", L10n.t("cleaner.popover.clean_button", lang: appState.lang), kind: .selected) {
                            _ = viewModel.trashSentinelLeftovers(ev)
                        }
                    }
                    .padding(10)
                    .background(M.warn.opacity(0.10), in: M.shape(12))
                }

                Action("arrow.clockwise", L10n.t("cleaner.popover.rescan_button", lang: appState.lang), kind: .primary, expand: true) {
                    viewModel.scanDevAndSystemCachesAsync()
                }
            }
        }
        .onAppear { viewModel.onStudioAppear(host: host) }
    }
}
