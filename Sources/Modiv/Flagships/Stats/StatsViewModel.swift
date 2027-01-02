import AppKit
import Foundation
import ModivBrokers
import ModivCore
import Network
import SwiftUI

enum StatsStudioTab: String, CaseIterable, Hashable {
    case overview
    case coresPower
    case networkDisk
    case processesSpecs
    case alertsMenuBar

    func label(lang: ResolvedLanguage) -> String {
        switch self {
        case .overview: return L10n.t("stats.tab.overview", lang: lang)
        case .coresPower: return L10n.t("stats.tab.cores_power", lang: lang)
        case .networkDisk: return L10n.t("stats.tab.network_disk", lang: lang)
        case .processesSpecs: return L10n.t("stats.tab.processes_specs", lang: lang)
        case .alertsMenuBar: return L10n.t("stats.tab.alerts_menubar", lang: lang)
        }
    }
}

enum StatsProcessSort: String, CaseIterable, Hashable {
    case memory
    case cpu
    case energy

    func label(lang: ResolvedLanguage) -> String {
        switch self {
        case .memory: return L10n.t("stats.sort.memory", lang: lang)
        case .cpu: return L10n.t("stats.sort.cpu", lang: lang)
        case .energy: return L10n.t("stats.sort.energy", lang: lang)
        }
    }
}

enum StatsMenuBarMetric: String, CaseIterable, Hashable {
    case cpuMem = "cpu_mem"
    case cpuOnly = "cpu_only"
    case powerTemp = "power_temp"
    case netSpeed = "net_speed"

    func label(lang: ResolvedLanguage) -> String {
        switch self {
        case .cpuMem: return L10n.t("stats.menubar.metric_cpu_mem", lang: lang)
        case .cpuOnly: return L10n.t("stats.menubar.metric_cpu_only", lang: lang)
        case .powerTemp: return L10n.t("stats.menubar.metric_power_temp", lang: lang)
        case .netSpeed: return L10n.t("stats.menubar.metric_net_speed", lang: lang)
        }
    }
}

struct ExternalVolumeBannerMessage: Equatable {
    enum Kind: Equatable {
        case ejectedOne(name: String)
        case batchResult(succeeded: Int, failed: Int)
    }

    let kind: Kind
    let isWarning: Bool
}

/// `#2 시스템 모니터 프로(modiv.stats)` 메인 액터 뷰모델.
/// DemandDrivenScheduler 3계층(foreground 1Hz, menuBar 3s, idle 0-Polling),
/// 임계치 알림 엔진, 메뉴바 레이아웃 구성, 1h/24h 기록 저장소, 저부하 샘플링 게이트를 통합 관리한다.
@MainActor
final class StatsViewModel: ObservableObject {
    static let shared = StatsViewModel()

    @Published var snapshot: MachTelemetrySnapshot
    @Published var privacy: HardwarePrivacySnapshot
    @Published var selectedTab: StatsStudioTab = .overview
    @Published var processSort: StatsProcessSort = .memory
    @Published var processSearch: String = ""
    @Published var menuBarMetric: StatsMenuBarMetric = .cpuMem
    @Published var menuBarConfig: StatsMenuBarConfig = .default
    @Published var alertConfig: StatsAlertConfig = .default
    @Published var activeAlertBanner: StatsAlertEvent?
    @Published var selectedHistoryRange: StatsHistoryRange = .live
    @Published var privacyAlertEnabled: Bool = true
    @Published var sampleIntervalSec: Double = 1.0
    @Published var privacyBannerDismissed: Bool = false
    @Published var networkQualityRunning: Bool = false
    @Published var networkQualityError: NetworkQualityError?
    @Published var networkQualityHistory: [NetworkQualityResult] = []
    @Published var externalVolumes: [ExternalVolumeInfo] = []
    @Published var ejectingVolumePaths: Set<String> = []
    @Published var externalVolumesEjectingAll: Bool = false
    @Published var volumeEjectFailures: [String: ExternalVolumeEjectResult] = [:]
    @Published var externalVolumesSummaryBanner: ExternalVolumeBannerMessage?
    @Published var vitalsDiagnoses: [StatsVitalsCardDiagnosis] = []
    @Published var privacyAccessSummary: StatsPrivacyAccessSummary = StatsPrivacyAccessSummary()
    @Published var networkPathStatus: NWPath.Status = .requiresConnection
    @Published var networkCaptiveOutcome: StatsCaptiveProbeOutcome = .notChecked
    @Published var networkReachabilityChecking: Bool = false

    let alertEngine: StatsAlertEngine
    let samplingController: StatsSamplingController
    var alertNotifier: ((StatsAlertEvent) -> Void)?

    private let hostAlertNotifier = StatsAlertHostNotifier()
    private weak var boundHost: PluginHost?
    private let telemetry: MachTelemetryBroker
    private let privacyMonitor: HardwarePrivacyMonitor
    private let scheduler: DemandDrivenScheduler
    private var isActivated = false
    private var isUIVisible = false
    private var cachedMenuBarSummary: String = "CPU --%"
    private var wakeObserver: NSObjectProtocol?
    private var alertWatchTimer: DispatchSourceTimer?
    private let networkQualityRunner: NetworkQualityRunner
    private var networkQualityStore = NetworkQualityHistoryStore()
    private let externalVolumeBroker: ExternalVolumeBroker
    private var responsibilityAggregator = StatsResponsibilityAggregator()
    private var pathMonitor: NWPathMonitor?
    private let pathMonitorQueue = DispatchQueue(label: "com.modiv.stats.nwpath", qos: .utility)
    private var networkPathInterfaceName: String?
    private var captiveProbeTask: Task<Void, Never>?

    private static let pluginID = FlagshipCatalog.statsID
    private static let menuBarConfigKey = "stats_menubar_config_v2"
    private static let alertConfigKey = "stats_alert_config_v1"

    init(
        telemetry: MachTelemetryBroker = .shared,
        privacyMonitor: HardwarePrivacyMonitor = .shared,
        scheduler: DemandDrivenScheduler = .shared,
        alertEngine: StatsAlertEngine = StatsAlertEngine(),
        samplingController: StatsSamplingController = StatsSamplingController(),
        networkQualityRunner: NetworkQualityRunner = NetworkQualityRunner(),
        externalVolumeBroker: ExternalVolumeBroker = ExternalVolumeBroker()
    ) {
        self.telemetry = telemetry
        self.privacyMonitor = privacyMonitor
        self.scheduler = scheduler
        self.alertEngine = alertEngine
        self.samplingController = samplingController
        self.networkQualityRunner = networkQualityRunner
        self.externalVolumeBroker = externalVolumeBroker
        let initial = telemetry.snapshot()
        self.snapshot = initial
        self.privacy = privacyMonitor.snapshot()
        self.cachedMenuBarSummary = Self.formatSummary(
            snap: initial,
            privacy: self.privacy,
            config: .default
        )
        self.recomputeVitalsDiagnosis()
    }

    // MARK: - Flagship Lifecycle

    func activate(host: PluginHost) {
        boundHost = host
        hostAlertNotifier.activate(host: host)
        alertNotifier = hostAlertNotifier.makeNotifier()
        loadSettingsFromVault(host: host)

        guard !isActivated else {
            reconcileSamplingState()
            return
        }
        isActivated = true
        installWakeObserver()
        reconcileSamplingState()
        if privacyAlertEnabled {
            startPrivacyListener()
        }
        // 화면이 닫혀 있고 알림도 꺼져 있으며 메뉴바 미고정이면 불필요한 측정을 하지 않는다.
        if samplingController.currentMode != .idle {
            refreshFullSnapshotAsync()
        }
    }

    func suspend() {
        isActivated = false
        isUIVisible = false
        stopNetworkPathMonitor()
        cancelCaptiveProbe()
        responsibilityAggregator.resetEMA()
        cancelNetworkQualityTest(setCancelledMessage: false)
        hostAlertNotifier.suspend()
        alertNotifier = nil
        stopAlertWatchTimer()
        removeWakeObserver()
        scheduler.unregister(owner: Self.pluginID)
        privacyMonitor.stopMonitoring()
        samplingController.updateState(isUIVisible: false, isMenuBarPinned: false, hasActiveAlerts: false)
    }

    func teardown() {
        isActivated = false
        isUIVisible = false
        stopNetworkPathMonitor()
        cancelCaptiveProbe()
        responsibilityAggregator.resetEMA()
        cancelNetworkQualityTest(setCancelledMessage: false)
        hostAlertNotifier.teardown()
        alertNotifier = nil
        stopAlertWatchTimer()
        removeWakeObserver()
        scheduler.unregister(owner: Self.pluginID)
        privacyMonitor.stopMonitoring()
        privacyMonitor.clearEventHistory()
        telemetry.resetHistories()
        alertEngine.reset()
        activeAlertBanner = nil
        samplingController.updateState(isUIVisible: false, isMenuBarPinned: false, hasActiveAlerts: false)
        boundHost = nil
    }

    func onStudioAppear(host: PluginHost) {
        isUIVisible = true
        if !isActivated {
            activate(host: host)
        } else {
            boundHost = host
            reconcileSamplingState()
        }
        startNetworkPathMonitor()
        refreshExternalVolumes()
        recomputeVitalsDiagnosis()
        scheduler.setActiveForegroundOwner(Self.pluginID)
        refreshFullSnapshotAsync()
    }

    func onStudioDisappear() {
        isUIVisible = false
        stopNetworkPathMonitor()
        cancelCaptiveProbe()
        responsibilityAggregator.resetEMA()
        if scheduler.currentForegroundOwner() == Self.pluginID {
            scheduler.setActiveForegroundOwner(nil)
        }
        reconcileSamplingState()
    }

    func liveMenuBarSummary() -> String {
        String(cachedMenuBarSummary.prefix(36))
    }

    func estimatedMemoryBytes() -> UInt64 {
        telemetry.estimatedCacheBytes() &+ 65_536
    }

    // MARK: - History Series (Live / 1h / 24h)

    func historySeries(for metric: StatsHistoryMetric) -> [Double] {
        if selectedHistoryRange == .live {
            switch metric {
            case .cpu: return snapshot.cpuHistory
            case .memory: return snapshot.memHistory
            case .networkDown: return snapshot.netDownHistory
            case .networkUp: return snapshot.netUpHistory
            case .diskRead: return snapshot.diskReadHistory
            case .diskWrite: return snapshot.diskWriteHistory
            case .power: return snapshot.powerHistory
            case .temperature: return telemetry.historySeries(for: .temperature, range: .live)
            }
        }
        let stored = telemetry.historySeries(for: metric, range: selectedHistoryRange)
        if stored.count >= 2 {
            return stored
        }
        // 데이터가 아직 쌓이지 않은 초기 구간에서는 실시간 시계열이 있으면 보여준다(온도 측정 불가 시 빈 배열 유지).
        if metric == .temperature {
            return stored
        }
        switch metric {
        case .cpu: return stored.isEmpty ? snapshot.cpuHistory : stored
        case .memory: return stored.isEmpty ? snapshot.memHistory : stored
        case .networkDown: return stored.isEmpty ? snapshot.netDownHistory : stored
        case .networkUp: return stored.isEmpty ? snapshot.netUpHistory : stored
        case .diskRead: return stored.isEmpty ? snapshot.diskReadHistory : stored
        case .diskWrite: return stored.isEmpty ? snapshot.diskWriteHistory : stored
        case .power: return stored.isEmpty ? snapshot.powerHistory : stored
        case .temperature: return stored
        }
    }

    func historyPointCount(for range: StatsHistoryRange) -> Int {
        if range == .live {
            return snapshot.cpuHistory.count
        }
        return telemetry.historyBucketCount(for: range)
    }

    func menuBarPreviewSummary() -> String {
        Self.formatSummary(snap: snapshot, privacy: privacy, config: menuBarConfig)
    }

    func menuBarHistory(for kind: StatsMenuBarItemKind) -> [Double] {
        switch kind {
        case .cpu: return snapshot.cpuHistory
        case .memory: return snapshot.memHistory
        case .diskFree: return [snapshot.diskFreeGB]
        case .network:
            return zip(snapshot.netDownHistory, snapshot.netUpHistory).map(+)
        case .power: return snapshot.powerHistory
        case .temperature: return telemetry.historySeries(for: .temperature, range: .live)
        }
    }

    // MARK: - Actions & Vault KV Persistence

    func refreshFullSnapshotAsync() {
        let broker = telemetry
        let privMon = privacyMonitor
        Task { @MainActor [weak self] in
            let now = Date()
            let (snap, priv) = await Task.detached(priority: .utility) {
                (broker.snapshot(at: now), privMon.snapshot())
            }.value
            guard let self, self.isActivated else { return }
            self.applyFullSnapshot(snap, privacy: priv, at: now)
        }
    }

    func applyFullSnapshot(_ snap: MachTelemetrySnapshot, privacy priv: HardwarePrivacySnapshot, at now: Date = Date()) {
        self.snapshot = snap
        self.privacy = priv
        if !priv.isAnyActive {
            self.privacyBannerDismissed = false
        }
        self.cachedMenuBarSummary = Self.formatSummary(
            snap: snap,
            privacy: priv,
            config: self.menuBarConfig
        )
        if isUIVisible {
            recomputeVitalsDiagnosis()
        }
        evaluateAlerts(sample: snap.toTelemetrySample(at: now), at: now)
    }

    func evaluateAlerts(sample: StatsTelemetrySample, at now: Date = Date()) {
        let events = alertEngine.evaluate(sample: sample, config: alertConfig, at: now)
        if let latest = events.last {
            activeAlertBanner = latest
            for event in events {
                alertNotifier?(event)
            }
        }
    }

    func setMenuBarMetric(_ next: StatsMenuBarMetric) {
        menuBarMetric = next
        persistKV(key: "menubar_metrics", value: next.rawValue)
        let migrated = StatsMenuBarConfig.fromLegacyMetricString(next.rawValue)
        updateMenuBarConfig(migrated)
    }

    func updateMenuBarConfig(_ next: StatsMenuBarConfig) {
        menuBarConfig = next
        if let data = try? JSONEncoder().encode(next),
           let json = String(data: data, encoding: .utf8) {
            persistKV(key: Self.menuBarConfigKey, value: json)
        }
        cachedMenuBarSummary = Self.formatSummary(snap: snapshot, privacy: privacy, config: next)
    }

    func toggleMenuBarItem(_ kind: StatsMenuBarItemKind, enabled: Bool) {
        var next = menuBarConfig
        next.setEnabled(enabled, for: kind)
        updateMenuBarConfig(next)
    }

    func setMenuBarItemStyle(_ kind: StatsMenuBarItemKind, style: StatsMenuBarDisplayStyle) {
        var next = menuBarConfig
        next.setDisplayStyle(style, for: kind)
        updateMenuBarConfig(next)
    }

    func moveMenuBarItem(_ kind: StatsMenuBarItemKind, offset: Int) {
        var next = menuBarConfig
        next.moveItem(kind: kind, offset: offset)
        updateMenuBarConfig(next)
    }

    func updateAlertConfig(_ next: StatsAlertConfig) {
        alertConfig = next
        if !next.enabled {
            activeAlertBanner = nil
        }
        if let data = try? JSONEncoder().encode(next),
           let json = String(data: data, encoding: .utf8) {
            persistKV(key: Self.alertConfigKey, value: json)
        }
        reconcileSamplingState()
    }

    func updateAlertRule(_ rule: StatsAlertRule) {
        var next = alertConfig
        next.updateRule(rule)
        updateAlertConfig(next)
    }

    func setPrivacyAlertEnabled(_ enabled: Bool) {
        privacyAlertEnabled = enabled
        persistKV(key: "privacy_alert_enabled", value: enabled ? "true" : "false")
        if enabled {
            startPrivacyListener()
        } else {
            privacyMonitor.stopMonitoring()
        }
    }

    func setSampleInterval(_ seconds: Double) {
        let clamped = min(5.0, max(0.5, seconds))
        sampleIntervalSec = clamped
        persistKV(key: "sample_interval_sec", value: String(format: "%.1f", clamped))
        if isActivated {
            reconcileSamplingState()
        }
    }

    func terminateProcess(_ entry: ProcessMemoryEntry, force: Bool = false) -> (ok: Bool, detail: String) {
        let res = telemetry.killOwnProcess(pid: entry.pid, force: force)
        let ok = (res["ok"] as? Bool) ?? false
        let err = (res["error"] as? String) ?? ""
        if ok {
            refreshFullSnapshotAsync()
            return (true, entry.name)
        }
        return (false, err.isEmpty ? "failed" : err)
    }

    var filteredSortedProcesses: [ProcessMemoryEntry] {
        let q = processSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = q.isEmpty
            ? snapshot.topProcesses
            : snapshot.topProcesses.filter {
                $0.name.lowercased().contains(q) || String($0.pid).contains(q)
            }
        switch processSort {
        case .memory:
            return base.sorted { $0.memoryMB > $1.memoryMB }
        case .cpu:
            return base.sorted { $0.cpuPercent > $1.cpuPercent }
        case .energy:
            return base.sorted { $0.energyImpact > $1.energyImpact }
        }
    }

    // MARK: - Network Quality (On-Demand)

    func runNetworkQualityTest() {
        guard !networkQualityRunning else { return }
        networkQualityRunning = true
        networkQualityError = nil

        networkQualityRunner.run { [weak self] outcome in
            DispatchQueue.main.async {
                guard let self else { return }
                self.networkQualityRunning = false
                switch outcome {
                case .success(let result):
                    self.networkQualityError = nil
                    self.networkQualityStore.record(result)
                    self.networkQualityHistory = self.networkQualityStore.entries
                    self.persistNetworkQualityHistory()
                    if self.isUIVisible {
                        self.recomputeVitalsDiagnosis()
                    }
                case .failure(let error):
                    self.networkQualityError = error
                }
            }
        }
    }

    func cancelNetworkQualityTest(setCancelledMessage: Bool = true) {
        let wasRunning = networkQualityRunning || networkQualityRunner.isRunning
        networkQualityRunner.cancel()
        networkQualityRunning = false
        if wasRunning && setCancelledMessage {
            networkQualityError = .cancelled
        }
    }

    func deleteNetworkQualityResult(id: UUID) {
        networkQualityStore.delete(id: id)
        networkQualityHistory = networkQualityStore.entries
        persistNetworkQualityHistory()
        if isUIVisible {
            recomputeVitalsDiagnosis()
        }
    }

    func clearNetworkQualityHistory() {
        networkQualityStore.clear()
        networkQualityHistory = networkQualityStore.entries
        persistNetworkQualityHistory()
        if isUIVisible {
            recomputeVitalsDiagnosis()
        }
    }

    private func persistNetworkQualityHistory() {
        guard let encoded = networkQualityStore.encodeJSONString() else { return }
        persistKV(key: NetworkQualityHistoryStore.vaultKey, value: encoded)
    }

    // MARK: - External Volumes (Public FileManager / NSWorkspace)

    func refreshExternalVolumes() {
        externalVolumeBroker.listExternalVolumesAsync { [weak self] volumes in
            DispatchQueue.main.async {
                guard let self else { return }
                self.externalVolumes = volumes
                let activePaths = Set(volumes.map(\.path))
                self.volumeEjectFailures = self.volumeEjectFailures.filter { activePaths.contains($0.key) }
                if self.isUIVisible {
                    self.recomputeVitalsDiagnosis()
                }
            }
        }
    }

    func ejectExternalVolume(_ volume: ExternalVolumeInfo) {
        guard !ejectingVolumePaths.contains(volume.path), !externalVolumesEjectingAll else { return }
        ejectingVolumePaths.insert(volume.path)
        volumeEjectFailures.removeValue(forKey: volume.path)
        externalVolumesSummaryBanner = nil

        externalVolumeBroker.ejectAsync(volume: volume) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.ejectingVolumePaths.remove(volume.path)
                if result.succeeded {
                    self.externalVolumes.removeAll { $0.path == volume.path }
                    self.volumeEjectFailures.removeValue(forKey: volume.path)
                    self.externalVolumesSummaryBanner = ExternalVolumeBannerMessage(
                        kind: .ejectedOne(name: result.name),
                        isWarning: false
                    )
                } else {
                    self.volumeEjectFailures[volume.path] = result
                }
                self.refreshExternalVolumes()
            }
        }
    }

    func ejectAllExternalVolumes() {
        let targets = externalVolumes
        guard !targets.isEmpty, !externalVolumesEjectingAll, ejectingVolumePaths.isEmpty else { return }
        externalVolumesEjectingAll = true
        externalVolumesSummaryBanner = nil
        volumeEjectFailures.removeAll()

        externalVolumeBroker.ejectAllAsync(volumes: targets) { [weak self] outcome in
            DispatchQueue.main.async {
                guard let self else { return }
                self.externalVolumesEjectingAll = false
                let succeededPaths = outcome.succeededPaths
                self.externalVolumes.removeAll { succeededPaths.contains($0.path) }
                for failure in outcome.failures {
                    self.volumeEjectFailures[failure.path] = failure
                }
                self.externalVolumesSummaryBanner = ExternalVolumeBannerMessage(
                    kind: .batchResult(succeeded: outcome.succeededCount, failed: outcome.failedCount),
                    isWarning: outcome.failedCount > 0
                )
                self.refreshExternalVolumes()
            }
        }
    }

    func dismissExternalVolumesBanner() {
        externalVolumesSummaryBanner = nil
    }

    // MARK: - Vitals Question-Action Diagnosis & Quick Actions

    func vitalsDiagnosis(for kind: StatsVitalsCardKind) -> StatsVitalsCardDiagnosis? {
        vitalsDiagnoses.first { $0.kind == kind }
    }

    @discardableResult
    func showApp(pid: pid_t) -> Bool {
        guard pid > 0, let running = NSRunningApplication(processIdentifier: pid) else {
            return false
        }
        return running.activate(options: .activateIgnoringOtherApps)
    }

    @discardableResult
    func showApp(_ app: StatsAppAttribution) -> Bool {
        if let pid = app.pid, showApp(pid: pid) {
            return true
        }
        return StatsAppQuickAction.showApp(app) == .succeeded
    }

    @discardableResult
    func quitApp(pid: pid_t, bundleID: String? = nil) -> StatsAppQuickActionResult {
        let running = pid > 0 ? NSRunningApplication(processIdentifier: pid) : nil
        let resolvedBundleID = bundleID ?? running?.bundleIdentifier
        let resolvedBundlePath = running?.bundleURL?.path
        let attribution = StatsAppAttribution(
            id: resolvedBundleID ?? "pid:\(pid)",
            name: running?.localizedName ?? "PID \(pid)",
            bundleIdentifier: resolvedBundleID,
            bundlePath: resolvedBundlePath,
            pid: pid,
            canQuit: true
        )
        let validation = StatsAppQuickAction.validateQuit(attribution)
        guard validation == .succeeded else {
            return validation
        }
        guard let target = running else {
            return .appNotFound
        }
        let ok = target.terminate()
        if ok {
            refreshFullSnapshotAsync()
            return .succeeded
        }
        return .failed("Application declined graceful terminate")
    }

    @discardableResult
    func quitApp(_ app: StatsAppAttribution) -> StatsAppQuickActionResult {
        if let pid = app.pid {
            return quitApp(pid: pid, bundleID: app.bundleIdentifier)
        }
        let result = StatsAppQuickAction.quitApp(app)
        if result == .succeeded {
            refreshFullSnapshotAsync()
        }
        return result
    }

    @discardableResult
    func openSystemStorageSettings() -> Bool {
        StatsAppQuickAction.openStorageSettings()
    }

    @discardableResult
    func openActivityMonitor() -> Bool {
        StatsAppQuickAction.openActivityMonitor()
    }

    /// On-demand reachability probe against Apple's captive endpoint (zero background polling).
    func checkNetworkReachability() {
        guard !networkReachabilityChecking else { return }
        networkReachabilityChecking = true
        networkCaptiveOutcome = .checking
        if isUIVisible {
            recomputeVitalsDiagnosis()
        }

        captiveProbeTask?.cancel()
        captiveProbeTask = Task { @MainActor [weak self] in
            let outcome = await StatsCaptiveReachabilityChecker.check()
            guard !Task.isCancelled, let self else { return }
            self.networkReachabilityChecking = false
            self.networkCaptiveOutcome = outcome
            if self.isUIVisible {
                self.recomputeVitalsDiagnosis()
            }
        }
    }

    /// Recomputes 4-card Vitals diagnoses and read-only Privacy & Access summary.
    /// Invoked only on initialization or while the UI is open (preserves 0-Polling when idle).
    func recomputeVitalsDiagnosis() {
        let snap = snapshot
        let samples: [StatsProcessResourceSample] = snap.topProcesses.map { proc in
            StatsProcessResourceSample(
                pid: proc.pid,
                name: proc.name,
                memoryBytes: UInt64(max(0, proc.memoryMB) * 1_048_576.0),
                cpuPercent: proc.cpuPercent
            )
        }

        let aggregated = responsibilityAggregator.aggregateWithEMA(samples: samples, topCount: 3)

        let storageInput = StatsStorageDiagnosisInput(
            freeGB: snap.diskTotalGB > 0 ? snap.diskFreeGB : nil,
            totalGB: snap.diskTotalGB > 0 ? snap.diskTotalGB : nil,
            externalVolumeCount: externalVolumes.count
        )
        let storageCard = StatsVitalsDiagnoser.diagnoseStorage(storageInput)

        let memoryInput = StatsMemoryDiagnosisInput(
            pressureLevel: StatsVitalsDiagnoser.readMemoryPressureLevel(),
            usedGB: snap.memoryTotalGB > 0 ? snap.memoryUsedGB : nil,
            totalGB: snap.memoryTotalGB > 0 ? snap.memoryTotalGB : nil,
            topApps: aggregated.topMemoryApps
        )
        let memoryCard = StatsVitalsDiagnoser.diagnoseMemory(memoryInput)

        let cpuInput = StatsCPUDiagnosisInput(
            usagePercent: snap.cpuPercent,
            thermalState: Self.parseThermalState(snap.thermalState),
            topApps: aggregated.topCPUApps
        )
        let cpuCard = StatsVitalsDiagnoser.diagnoseCPU(cpuInput)

        let latestSpeed = networkQualityHistory.first
        let ifaceName = networkPathInterfaceName
            ?? (snap.network.primaryInterface.isEmpty ? nil : snap.network.primaryInterface)
        let networkInput = StatsNetworkDiagnosisInput(
            pathStatus: networkPathStatus,
            captiveOutcome: networkCaptiveOutcome,
            downloadMbps: latestSpeed?.downloadMbps,
            uploadMbps: latestSpeed?.uploadMbps,
            interfaceName: ifaceName
        )
        let networkCard = StatsVitalsDiagnoser.diagnoseNetwork(networkInput)

        vitalsDiagnoses = [storageCard, memoryCard, cpuCard, networkCard]
        privacyAccessSummary = Self.buildReadOnlyPrivacySummary(hardware: privacy)
    }

    private func startNetworkPathMonitor() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let status = path.status
            let iface = path.availableInterfaces.first?.name
            Task { @MainActor [weak self] in
                guard let self else { return }
                let changed = (self.networkPathStatus != status) || (self.networkPathInterfaceName != iface)
                self.networkPathStatus = status
                self.networkPathInterfaceName = iface
                if status != .satisfied {
                    self.networkCaptiveOutcome = .notChecked
                }
                if changed && self.isUIVisible {
                    self.recomputeVitalsDiagnosis()
                }
            }
        }
        pathMonitor = monitor
        monitor.start(queue: pathMonitorQueue)
    }

    private func stopNetworkPathMonitor() {
        pathMonitor?.pathUpdateHandler = nil
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    private func cancelCaptiveProbe() {
        captiveProbeTask?.cancel()
        captiveProbeTask = nil
        networkReachabilityChecking = false
    }

    private static func parseThermalState(_ raw: String) -> ProcessInfo.ThermalState {
        switch raw.lowercased() {
        case "fair": return .fair
        case "serious": return .serious
        case "critical": return .critical
        default: return .nominal
        }
    }

    private static func buildReadOnlyPrivacySummary(hardware: HardwarePrivacySnapshot) -> StatsPrivacyAccessSummary {
        let currentStatus = StatsPrivacyAccessSummary.readCurrentProcessStatus()
        var entries: [StatsPrivacyAppEntry] = []

        // Current app read-only Accessibility / Input Monitoring status
        var selfCapabilities: [StatsPrivacyCapability] = []
        if currentStatus.accessibilityTrusted {
            selfCapabilities.append(.accessibility)
        }
        if currentStatus.inputMonitoringTrusted {
            selfCapabilities.append(.inputMonitoring)
        }
        if !selfCapabilities.isEmpty {
            let currentApp = NSRunningApplication.current
            entries.append(
                StatsPrivacyAppEntry(
                    name: currentApp.localizedName ?? "Modiv",
                    bundleIdentifier: currentApp.bundleIdentifier,
                    bundlePath: currentApp.bundleURL?.path,
                    pid: currentApp.processIdentifier,
                    capabilities: selfCapabilities,
                    isRunning: true
                )
            )
        }

        // Active camera / microphone suspected apps from HardwarePrivacyMonitor
        if hardware.isAnyActive {
            var activeHWCapabilities: [StatsPrivacyCapability] = []
            if hardware.cameraActive { activeHWCapabilities.append(.camera) }
            if hardware.microphoneActive { activeHWCapabilities.append(.microphone) }

            let runningApps = NSWorkspace.shared.runningApplications
            for suspectedName in hardware.suspectedProcesses {
                let trimmed = suspectedName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let matched = runningApps.first { app in
                    guard let name = app.localizedName else { return false }
                    return name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
                }
                entries.append(
                    StatsPrivacyAppEntry(
                        name: matched?.localizedName ?? trimmed,
                        bundleIdentifier: matched?.bundleIdentifier,
                        bundlePath: matched?.bundleURL?.path,
                        pid: matched?.processIdentifier,
                        capabilities: activeHWCapabilities,
                        isRunning: matched != nil
                    )
                )
            }
        }

        return StatsPrivacyAccessSummary.build(
            hardware: hardware,
            currentAccessibilityTrusted: currentStatus.accessibilityTrusted,
            currentInputMonitoringTrusted: currentStatus.inputMonitoringTrusted,
            runningApps: entries
        )
    }

    // MARK: - Private Helpers

    private func loadSettingsFromVault(host: PluginHost) {
        if let rawConfig = try? host.vault.getKV(pluginID: Self.pluginID, key: Self.menuBarConfigKey),
           !rawConfig.isEmpty {
            menuBarConfig = StatsMenuBarConfig.decodeCompatible(from: rawConfig)
        } else if let rawLegacy = try? host.vault.getKV(pluginID: Self.pluginID, key: "menubar_metrics"),
                  !rawLegacy.isEmpty {
            if let parsed = StatsMenuBarMetric(rawValue: rawLegacy) {
                menuBarMetric = parsed
            }
            menuBarConfig = StatsMenuBarConfig.decodeCompatible(from: rawLegacy)
        }

        if let rawAlert = try? host.vault.getKV(pluginID: Self.pluginID, key: Self.alertConfigKey),
           !rawAlert.isEmpty {
            alertConfig = StatsAlertConfig.decodeCompatible(from: rawAlert)
        }

        if let rawPriv = try? host.vault.getKV(pluginID: Self.pluginID, key: "privacy_alert_enabled") {
            privacyAlertEnabled = (rawPriv != "false")
        }
        if let rawInt = try? host.vault.getKV(pluginID: Self.pluginID, key: "sample_interval_sec"),
           let parsed = Double(rawInt), parsed >= 0.5, parsed <= 5.0 {
            sampleIntervalSec = parsed
        }
        if let rawNQ = try? host.vault.getKV(pluginID: Self.pluginID, key: NetworkQualityHistoryStore.vaultKey) {
            networkQualityStore = NetworkQualityHistoryStore.decodeCompatible(from: rawNQ)
            networkQualityHistory = networkQualityStore.entries
        }
        cachedMenuBarSummary = Self.formatSummary(snap: snapshot, privacy: privacy, config: menuBarConfig)
    }

    private func persistKV(key: String, value: String) {
        guard let host = boundHost else { return }
        try? host.vault.setKV(pluginID: Self.pluginID, key: key, value: value)
    }

    private func isMenuBarPinned() -> Bool {
        guard let host = boundHost else { return false }
        return host.pinnedMenuBarPluginIDs.contains(Self.pluginID)
    }

    private func reconcileSamplingState() {
        let isDaemon = FlagshipStudioRouter.shared.isRunningAsCoreDaemon
        let pinned = isDaemon ? false : isMenuBarPinned()
        let alertsOn = alertConfig.hasAnyEnabledRule
        samplingController.updateState(
            isUIVisible: isDaemon ? false : isUIVisible,
            isMenuBarPinned: pinned,
            hasActiveAlerts: alertsOn
        )
        guard isActivated else { return }
        registerSchedulerJobs()

        // 화면이 닫혀 있고 알림만 켜져 있는 경우에만 저빈도(3초) 알림 감시 타이머를 돌린다.
        if !isUIVisible && alertsOn {
            startAlertWatchTimer()
        } else {
            stopAlertWatchTimer()
        }
    }

    private func registerSchedulerJobs() {
        scheduler.unregister(owner: Self.pluginID)

        // 헤드리스 코어 데몬(`--core-daemon`)에는 UI·메뉴바가 없으므로 `.foreground`/`.menuBar` 잡을 등록하지 않는다.
        guard !FlagshipStudioRouter.shared.isRunningAsCoreDaemon else { return }

        // Foreground active studio: 1Hz full telemetry snapshot (only runs when foreground owner == modiv.stats)
        scheduler.register(
            owner: Self.pluginID,
            tier: .foreground,
            interval: sampleIntervalSec,
            tolerance: 0.15
        ) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isUIVisible else { return }
                self.refreshFullSnapshotAsync()
            }
        }

        // MenuBar pinned background: ultra-light path (~0.1ms, E-core coalescing)
        let broker = telemetry
        scheduler.register(
            owner: Self.pluginID,
            tier: .menuBar,
            interval: 3.0,
            tolerance: 0.5
        ) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.isMenuBarPinned() || self.isUIVisible else { return }
                let now = Date()
                let light = await Task.detached(priority: .utility) {
                    broker.lightSnapshot(at: now)
                }.value
                let sample = light.toTelemetrySample(at: now)
                self.cachedMenuBarSummary = StatsMenuBarRenderer.renderSummary(
                    config: self.menuBarConfig,
                    sample: sample,
                    histories: [.cpu: light.cpuHistory],
                    privacyCameraActive: self.privacyAlertEnabled && self.privacy.cameraActive,
                    privacyMicActive: self.privacyAlertEnabled && self.privacy.microphoneActive
                )
            }
        }
    }

    private func startAlertWatchTimer() {
        guard alertWatchTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 3.0, repeating: 3.0, leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isUIVisible, self.alertConfig.hasAnyEnabledRule else { return }
                self.refreshFullSnapshotAsync()
            }
        }
        alertWatchTimer = timer
        timer.resume()
    }

    private func stopAlertWatchTimer() {
        alertWatchTimer?.setEventHandler {}
        alertWatchTimer?.cancel()
        alertWatchTimer = nil
    }

    private func installWakeObserver() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.alertEngine.recordWake(at: Date())
            }
        }
    }

    private func removeWakeObserver() {
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            wakeObserver = nil
        }
    }

    private func startPrivacyListener() {
        privacyMonitor.startMonitoring { [weak self] updated in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let becameActive = updated.isAnyActive && !self.privacy.isAnyActive
                self.privacy = updated
                if becameActive {
                    self.privacyBannerDismissed = false
                }
                self.cachedMenuBarSummary = Self.formatSummary(
                    snap: self.snapshot,
                    privacy: updated,
                    config: self.menuBarConfig
                )
                if self.isUIVisible {
                    self.recomputeVitalsDiagnosis()
                }
            }
        }
    }

    private static func formatSummary(
        snap: MachTelemetrySnapshot,
        privacy: HardwarePrivacySnapshot,
        config: StatsMenuBarConfig
    ) -> String {
        let sample = snap.toTelemetrySample()
        let histories: [StatsMenuBarItemKind: [Double]] = [
            .cpu: snap.cpuHistory,
            .memory: snap.memHistory,
            .diskFree: [snap.diskFreeGB],
            .network: zip(snap.netDownHistory, snap.netUpHistory).map(+),
            .power: snap.powerHistory
        ]
        return StatsMenuBarRenderer.renderSummary(
            config: config,
            sample: sample,
            histories: histories,
            privacyCameraActive: privacy.cameraActive,
            privacyMicActive: privacy.microphoneActive
        )
    }
}
