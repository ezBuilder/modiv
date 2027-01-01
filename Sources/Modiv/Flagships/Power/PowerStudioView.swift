import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

enum PowerStudioTab: String, CaseIterable, Hashable {
    case flowGuard
    case keepAwakeTriggers
    case diagnostics

    func label(lang: ResolvedLanguage) -> String {
        switch self {
        case .flowGuard: return L10n.t("power.tab.flow_guard", lang: lang)
        case .keepAwakeTriggers: return L10n.t("power.tab.keep_awake", lang: lang)
        case .diagnostics: return L10n.t("power.tab.diagnostics", lang: lang)
        }
    }
}

/// `#8 배터리·전력 프로(modiv.power)` 메인 액터 뷰모델.
/// Zero-Residue: 모든 설정(charge_limit_pct, sailing_delta_pct, heat_limit_c, awake_triggers_json, drive_alive_paths)은
/// VaultStorage KV에만 저장한다.
@MainActor
final class PowerViewModel: ObservableObject {
    static let shared = PowerViewModel()

    @Published var snapshot: PowerSnapshot
    @Published var selectedTab: PowerStudioTab = .flowGuard
    @Published var chargeConfig: ChargeGuardConfig
    @Published var calibrationState: BatteryCalibrationState = .idle
    @Published var scheduledCalibration: ScheduledCalibrationConfig = ScheduledCalibrationConfig()
    @Published var scheduledCalibrationDecision: ScheduledCalibrationDecision = .disabled
    @Published var autoDischargeEnabled: Bool = false
    @Published var autoDischargeState: AutoDischargeState = .idle
    @Published var triggerRules: [KeepAwakeTriggerRule] = []
    @Published var allowDisplaySleepOnly: Bool = false
    @Published var mountedExternalVolumes: [String] = []
    @Published var driveAliveEnabled: Bool = false
    @Published var selectedDriveVolumes: Set<String> = []
    @Published var highEnergyApps: [HighEnergyAppSample] = []

    // Inline trigger builder form state
    @Published var newRuleKind: KeepAwakeTriggerKind = .appRunning
    @Published var newRuleAppBundleID: String = "com.apple.dt.Xcode"
    @Published var newRuleMinBattery: Double = 30
    @Published var newRuleAllowDisplaySleep: Bool = false

    private weak var boundHost: PluginHost?
    private let broker: PowerBroker
    private let scheduler: DemandDrivenScheduler
    private var calibrationCoordinator: BatteryCalibrationCoordinator?
    private let previewMode: Bool
    private var isActivated = false
    private var isHighEnergySamplingActive = false
    private var cachedMenuBarSummary: String = "100%"

    private static let pluginID = FlagshipCatalog.powerID

    init(
        broker: PowerBroker = .shared,
        scheduler: DemandDrivenScheduler = .shared
    ) {
        self.broker = broker
        self.scheduler = scheduler
        self.previewMode = false
        self.chargeConfig = broker.currentChargeGuardConfig()
        let initial = broker.snapshot()
        self.snapshot = initial
        self.cachedMenuBarSummary = Self.formatSummary(initial)
        self.calibrationCoordinator = BatteryCalibrationCoordinator(
            pollInterval: 5.0,
            telemetryProvider: { [broker] in
                Self.makeTelemetry(from: broker.snapshot())
            },
            commandExecutor: { [broker] cmd, cap in
                broker.executeCalibrationCommand(cmd, smcCapability: cap)
            },
            onStateChange: { [weak self] nextState in
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.calibrationState = nextState
                        self.broker.setCalibrationActiveForAutoDischarge(nextState.phase.isActive)
                        self.persistCalibrationState(nextState)
                    }
                } else {
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.calibrationState = nextState
                        self.broker.setCalibrationActiveForAutoDischarge(nextState.phase.isActive)
                        self.persistCalibrationState(nextState)
                    }
                }
            },
            onRestoreConfig: { [weak self] orig in
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.restoreChargeConfigFromCalibration(orig, refresh: self.isActivated)
                    }
                } else {
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.restoreChargeConfigFromCalibration(orig, refresh: self.isActivated)
                    }
                }
            }
        )
    }

    init(
        previewSnapshot: PowerSnapshot,
        chargeConfig: ChargeGuardConfig,
        calibrationState: BatteryCalibrationState = .idle,
        selectedTab: PowerStudioTab = .flowGuard
    ) {
        self.broker = .shared
        self.scheduler = .shared
        self.calibrationCoordinator = nil
        self.previewMode = true
        self.snapshot = previewSnapshot
        self.chargeConfig = chargeConfig
        self.calibrationState = calibrationState
        self.selectedTab = selectedTab
        self.cachedMenuBarSummary = Self.formatSummary(previewSnapshot)
    }

    // MARK: - Flagship Lifecycle

    func activate(host: PluginHost) {
        guard !previewMode else { return }
        boundHost = host
        loadFromVault(host: host)

        guard !isActivated else { return }
        isActivated = true
        registerSchedulerJobs()
        refreshSnapshotAsync()
    }

    func suspend() {
        guard !previewMode else { return }
        isActivated = false
        isHighEnergySamplingActive = false
        broker.pauseHighEnergySampling()
        scheduler.unregister(owner: Self.pluginID)
        let telemetry = Self.makeTelemetry(from: snapshot)
        calibrationCoordinator?.suspend(telemetry: telemetry)
    }

    func teardown() {
        guard !previewMode else { return }
        isActivated = false
        isHighEnergySamplingActive = false
        broker.pauseHighEnergySampling()
        scheduler.unregister(owner: Self.pluginID)
        let telemetry = Self.makeTelemetry(from: snapshot)
        calibrationCoordinator?.teardown(telemetry: telemetry)
        broker.teardownAll()
        boundHost = nil
    }

    func onStudioAppear(host: PluginHost) {
        guard !previewMode else { return }
        if !isActivated { activate(host: host) }
        else { boundHost = host }
        isHighEnergySamplingActive = true
        scheduler.setActiveForegroundOwner(Self.pluginID)
        mountedExternalVolumes = broker.listMountedExternalVolumes()
        refreshSnapshotAsync()
    }

    func onStudioDisappear() {
        guard !previewMode else { return }
        isHighEnergySamplingActive = false
        broker.pauseHighEnergySampling()
        if scheduler.currentForegroundOwner() == Self.pluginID {
            scheduler.setActiveForegroundOwner(nil)
        }
    }

    func liveMenuBarSummary() -> String {
        String(cachedMenuBarSummary.prefix(24))
    }

    func estimatedMemoryBytes() -> UInt64 {
        broker.estimatedCacheBytes() &+ 32_768
    }

    // MARK: - Refresh & Mutations

    func refreshSnapshotAsync() {
        guard !previewMode else { return }
        let pBroker = broker
        let shouldSampleHighEnergy = isHighEnergySamplingActive && selectedTab == .flowGuard
        Task { @MainActor [weak self] in
            let (snap, extVols, energyApps) = await Task.detached(priority: .utility) {
                _ = pBroker.reconcileTriggersNow()
                let apps = shouldSampleHighEnergy ? pBroker.sampleHighEnergyApps() : nil
                return (pBroker.snapshot(), pBroker.listMountedExternalVolumes(), apps)
            }.value
            guard let self else { return }
            self.snapshot = snap
            self.mountedExternalVolumes = extVols
            if let energyApps, self.isHighEnergySamplingActive, self.selectedTab == .flowGuard {
                self.highEnergyApps = energyApps
            }
            self.cachedMenuBarSummary = Self.formatSummary(snap)
            self.advanceCalibrationIfActive(with: snap)
            self.autoDischargeState = self.broker.currentAutoDischargeState()
            self.evaluateScheduledCalibrationIfDue(with: snap)
        }
    }

    func handleTabChange(to tab: PowerStudioTab) {
        guard !previewMode else { return }
        if tab == .flowGuard && isHighEnergySamplingActive {
            refreshSnapshotAsync()
        } else {
            broker.pauseHighEnergySampling()
        }
    }

    func requestGracefulQuit(for app: HighEnergyAppSample) -> GracefulQuitResult {
        guard !previewMode else { return .blockedProtected }
        let result = broker.requestGracefulQuit(pid: app.pid, expectedBundleID: app.bundleIdentifier)
        if result == .requested || result == .alreadyTerminated {
            highEnergyApps.removeAll { $0.pid == app.pid }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 500_000_000)
                self?.refreshSnapshotAsync()
            }
        }
        return result
    }

    func calibrationEligibility() -> BatteryCalibrationStartEligibility {
        BatteryCalibrationMachine.canStart(
            state: calibrationState,
            hasBattery: snapshot.hasBattery,
            isPluggedIn: snapshot.isPluggedIn,
            temperatureC: snapshot.temperatureC,
            heatLimitCelsius: chargeConfig.heatLimitCelsius,
            smcCapability: snapshot.smcCapability
        )
    }

    @discardableResult
    func startCalibration() -> BatteryCalibrationStartEligibility {
        if previewMode {
            let result = BatteryCalibrationMachine.start(
                state: calibrationState,
                currentChargeConfig: chargeConfig,
                calibrationConfig: calibrationState.config,
                percentage: snapshot.percentage,
                hasBattery: snapshot.hasBattery,
                isPluggedIn: snapshot.isPluggedIn,
                temperatureC: snapshot.temperatureC,
                smcCapability: snapshot.smcCapability
            )
            if result.eligibility.isAllowed {
                calibrationState = result.state
            }
            return result.eligibility
        }

        guard let coordinator = calibrationCoordinator else {
            return .blocked(.smcUnsupported)
        }
        let eligibility = coordinator.start(
            currentChargeConfig: chargeConfig,
            calibrationConfig: calibrationState.config,
            telemetry: Self.makeTelemetry(from: snapshot)
        )
        if eligibility.isAllowed && coordinator.currentState().phase.isActive {
            refreshSnapshotAsync()
        }
        return eligibility
    }

    func cancelCalibration() {
        if previewMode {
            let result = BatteryCalibrationMachine.cancel(state: calibrationState)
            calibrationState = result.state
            if case let .restoreChargeConfig(orig) = result.command {
                chargeConfig = orig
            }
            return
        }
        calibrationCoordinator?.cancel(telemetry: Self.makeTelemetry(from: snapshot))
    }

    private func advanceCalibrationIfActive(with snap: PowerSnapshot) {
        guard !previewMode, calibrationState.phase.isActive else { return }
        _ = calibrationCoordinator?.tick(telemetry: Self.makeTelemetry(from: snap))
    }

    private func persistCalibrationState(_ state: BatteryCalibrationState? = nil) {
        let target = state ?? calibrationState
        guard !previewMode,
              let data = try? JSONEncoder().encode(target),
              let json = String(data: data, encoding: .utf8) else { return }
        persistKV("calibration_state_json", json)
    }

    private func restoreChargeConfigFromCalibration(_ orig: ChargeGuardConfig, refresh: Bool) {
        chargeConfig = orig
        _ = broker.updateChargeGuardConfig(orig)
        persistKV("charge_guard_enabled", orig.enabled ? "true" : "false")
        persistKV("charge_limit_pct", "\(orig.limitPercent)")
        persistKV("sailing_delta_pct", "\(orig.sailingDeltaPercent)")
        persistKV("heat_guard_enabled", orig.heatProtectionEnabled ? "true" : "false")
        persistKV("heat_limit_c", String(format: "%.1f", orig.heatLimitCelsius))
        if refresh {
            refreshSnapshotAsync()
        }
    }

    private nonisolated static func makeTelemetry(from snap: PowerSnapshot) -> BatteryCalibrationTelemetry {
        BatteryCalibrationTelemetry(
            percentage: snap.percentage,
            hasBattery: snap.hasBattery,
            isPluggedIn: snap.isPluggedIn,
            temperatureC: snap.temperatureC,
            smcCapability: snap.smcCapability
        )
    }

    func applyChargeConfig(_ updated: ChargeGuardConfig) {
        chargeConfig = updated
        _ = broker.updateChargeGuardConfig(updated)
        persistKV("charge_guard_enabled", updated.enabled ? "true" : "false")
        persistKV("charge_limit_pct", "\(updated.limitPercent)")
        persistKV("sailing_delta_pct", "\(updated.sailingDeltaPercent)")
        persistKV("heat_guard_enabled", updated.heatProtectionEnabled ? "true" : "false")
        persistKV("heat_limit_c", String(format: "%.1f", updated.heatLimitCelsius))
        refreshSnapshotAsync()
    }

    func applyAutoDischargeEnabled(_ enabled: Bool) {
        let supported = snapshot.hasBattery && snapshot.smcCapability.canRead && snapshot.smcCapability.canWrite
        let effective = supported ? enabled : false
        autoDischargeEnabled = effective
        autoDischargeState = broker.updateAutoDischargeConfig(AutoDischargeConfig(enabled: effective))
        persistKV("auto_discharge_enabled", effective ? "true" : "false")
        refreshSnapshotAsync()
    }

    func applyScheduledCalibration(_ updated: ScheduledCalibrationConfig) {
        let supported = snapshot.hasBattery && snapshot.smcCapability.canRead && snapshot.smcCapability.canWrite
        var next = updated
        if !supported {
            next.enabled = false
            next.nextRunAt = nil
        } else if next.enabled {
            next.nextRunAt = ScheduledCalibrationConfig.computeNextRunDate(
                from: Date(),
                intervalDays: next.intervalDays
            )
        } else {
            next.nextRunAt = nil
        }
        scheduledCalibration = next
        persistScheduledCalibration(next)
        evaluateScheduledCalibrationIfDue(with: snapshot)
    }

    private func evaluateScheduledCalibrationIfDue(with snap: PowerSnapshot, at now: Date = Date()) {
        guard !previewMode else { return }
        let decision = ScheduledCalibrationMachine.evaluate(
            schedule: scheduledCalibration,
            calibrationState: calibrationState,
            hasBattery: snap.hasBattery,
            isPluggedIn: snap.isPluggedIn,
            temperatureC: snap.temperatureC,
            heatLimitCelsius: chargeConfig.heatLimitCelsius,
            smcCapability: snap.smcCapability,
            at: now
        )
        scheduledCalibrationDecision = decision
        if case let .shouldStart(nextScheduledAfter) = decision {
            let eligibility = startCalibration()
            if eligibility.isAllowed && calibrationState.phase.isActive {
                var next = scheduledCalibration
                next.lastRunAt = now
                next.nextRunAt = nextScheduledAfter
                scheduledCalibration = next
                persistScheduledCalibration(next)
            }
        }
    }

    private func persistScheduledCalibration(_ config: ScheduledCalibrationConfig) {
        guard !previewMode,
              let data = try? JSONEncoder().encode(config),
              let json = String(data: data, encoding: .utf8) else { return }
        persistKV("calibration_schedule_json", json)
    }

    func toggleTopUp() {
        var next = chargeConfig
        next.enabled = true
        next.topUpActive.toggle()
        chargeConfig = next
        _ = broker.setTopUp(enabled: next.topUpActive)
        refreshSnapshotAsync()
    }

    func setKeepAwake(enabled: Bool, minutes: Int = 0) {
        _ = broker.setKeepAwake(enabled: enabled, durationMinutes: minutes, allowDisplaySleep: allowDisplaySleepOnly, persist: true)
        persistKV("keep_awake_enabled", enabled ? "true" : "false")
        persistKV("keep_awake_allow_display_sleep", allowDisplaySleepOnly ? "true" : "false")
        if enabled && minutes > 0 {
            let untilEpoch = Int(Date().addingTimeInterval(TimeInterval(minutes * 60)).timeIntervalSince1970)
            persistKV("keep_awake_until_epoch", "\(untilEpoch)")
        } else {
            persistKV("keep_awake_until_epoch", "0")
        }
        refreshSnapshotAsync()
    }

    func addTriggerRule(lang: ResolvedLanguage) {
        let name: String
        switch newRuleKind {
        case .appRunning:
            let cleanID = newRuleAppBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanID.isEmpty else { return }
            let appLabel = NSRunningApplication.runningApplications(withBundleIdentifier: cleanID).first?.localizedName ?? cleanID
            name = L10n.tf("power.triggers.name.app", lang: lang, appLabel)
        case .onACPower:
            name = L10n.t("power.triggers.name.ac", lang: lang)
        case .batteryAbove:
            name = L10n.tf("power.triggers.name.battery", lang: lang, Int(newRuleMinBattery))
        case .externalDisplayConnected:
            name = L10n.t("power.triggers.name.display", lang: lang)
        }

        let rule = KeepAwakeTriggerRule(
            name: name,
            kind: newRuleKind,
            enabled: true,
            targetAppBundleID: newRuleKind == .appRunning ? newRuleAppBundleID.trimmingCharacters(in: .whitespacesAndNewlines) : "",
            minBatteryPercent: Int(newRuleMinBattery),
            allowDisplaySleep: newRuleAllowDisplaySleep
        )
        triggerRules.append(rule)
        syncTriggerRulesToBrokerAndVault()
    }

    func toggleTriggerRule(_ id: UUID) {
        guard let idx = triggerRules.firstIndex(where: { $0.id == id }) else { return }
        triggerRules[idx].enabled.toggle()
        syncTriggerRulesToBrokerAndVault()
    }

    func deleteTriggerRule(_ id: UUID) {
        triggerRules.removeAll { $0.id == id }
        syncTriggerRulesToBrokerAndVault()
    }

    func updateDriveAlive(enabled: Bool, paths: Set<String>) {
        driveAliveEnabled = enabled
        selectedDriveVolumes = paths
        let sorted = paths.sorted()
        broker.configureDriveAlive(enabled: enabled, volumePaths: sorted)
        persistKV("drive_alive_enabled", enabled ? "true" : "false")
        persistKV("drive_alive_paths", sorted.joined(separator: "\n"))
        refreshSnapshotAsync()
    }

    func pingDriveAliveNow() -> Int {
        let count = broker.pingDriveAliveVolumes()
        refreshSnapshotAsync()
        return count
    }

    // MARK: - Vault KV Helpers

    private func loadFromVault(host: PluginHost) {
        var kv: [String: String] = [:]
        for key in ["charge_guard_enabled", "charge_limit_pct", "sailing_delta_pct", "heat_guard_enabled", "heat_limit_c"] {
            if let raw = try? host.vault.getKV(pluginID: Self.pluginID, key: key) {
                kv[key] = raw
            }
        }
        var cfg = ChargeGuardLegacyStore.decodeConfig(from: kv)

        // 앱 재시작 시 진행 중이던 배터리 캘리브레이션이 있으면 안전 중단하고 원래 충전 제한으로 복귀
        if let rawCal = try? host.vault.getKV(pluginID: Self.pluginID, key: "calibration_state_json"),
           let data = rawCal.data(using: .utf8),
           let decodedCal = try? JSONDecoder().decode(BatteryCalibrationState.self, from: data) {
            let recovered = BatteryCalibrationMachine.recoverOnAppRestart(persisted: decodedCal)
            calibrationState = recovered.state
            calibrationCoordinator?.setState(recovered.state)
            if let orig = recovered.restoreConfig {
                cfg = orig
                if let enc = try? JSONEncoder().encode(recovered.state),
                   let json = String(data: enc, encoding: .utf8) {
                    try? host.vault.setKV(pluginID: Self.pluginID, key: "calibration_state_json", value: json)
                }
            }
        }

        chargeConfig = cfg
        _ = broker.updateChargeGuardConfig(cfg)

        broker.setCalibrationActiveForAutoDischarge(calibrationState.phase.isActive)

        if let rawAuto = try? host.vault.getKV(pluginID: Self.pluginID, key: "auto_discharge_enabled") {
            autoDischargeEnabled = (rawAuto == "true" || rawAuto == "1")
        } else {
            autoDischargeEnabled = false
        }
        autoDischargeState = broker.updateAutoDischargeConfig(AutoDischargeConfig(enabled: autoDischargeEnabled))

        if let rawSched = try? host.vault.getKV(pluginID: Self.pluginID, key: "calibration_schedule_json"),
           let data = rawSched.data(using: .utf8),
           var decodedSched = try? JSONDecoder().decode(ScheduledCalibrationConfig.self, from: data) {
            decodedSched.ensureNextRunDate()
            scheduledCalibration = decodedSched
        } else {
            scheduledCalibration = ScheduledCalibrationConfig()
        }

        if let rawRules = try? host.vault.getKV(pluginID: Self.pluginID, key: "awake_triggers_json") {
            let res = ResilientListDecoder.decodeList(KeepAwakeTriggerRule.self, from: rawRules)
            if res.hasLoss {
                try? host.vault.setKV(
                    pluginID: Self.pluginID,
                    key: ResilientPersistenceGuard.backupKVKey(for: "awake_triggers_json"),
                    value: rawRules
                )
            }
            if !res.isCorrupted {
                triggerRules = res.items
                _ = broker.setTriggerRules(res.items)
            }
        }

        if let rawDA = try? host.vault.getKV(pluginID: Self.pluginID, key: "drive_alive_enabled") {
            driveAliveEnabled = (rawDA == "true")
        }
        if let rawPaths = try? host.vault.getKV(pluginID: Self.pluginID, key: "drive_alive_paths"), !rawPaths.isEmpty {
            let paths = rawPaths.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
            selectedDriveVolumes = Set(paths)
            broker.configureDriveAlive(enabled: driveAliveEnabled, volumePaths: paths)
        }

        // 수동 잠자기 방지(무제한 또는 잔여 타이머) 영속 상태 자동 복원 (_host + modiv.power 양쪽 호환)
        let rawDisp = (try? host.vault.getKV(pluginID: Self.pluginID, key: "keep_awake_allow_display_sleep"))
            ?? (try? host.vault.getKV(pluginID: "_host", key: "keep_awake_allow_display_sleep"))
        if let rawDisp {
            allowDisplaySleepOnly = (rawDisp == "true")
        }
        let rawKA = (try? host.vault.getKV(pluginID: Self.pluginID, key: "keep_awake_enabled"))
            ?? (try? host.vault.getKV(pluginID: "_host", key: "keep_awake_enabled"))
        if rawKA == "true" {
            let epochStr = (try? host.vault.getKV(pluginID: Self.pluginID, key: "keep_awake_until_epoch"))
                ?? (try? host.vault.getKV(pluginID: "_host", key: "keep_awake_until_epoch"))
            let untilEpoch = epochStr.flatMap(Int.init) ?? 0
            if untilEpoch == 0 {
                _ = broker.setKeepAwake(enabled: true, durationMinutes: 0, allowDisplaySleep: allowDisplaySleepOnly, persist: false)
            } else {
                let remainingSec = Double(untilEpoch) - Date().timeIntervalSince1970
                if remainingSec > 30 {
                    let remMin = max(1, Int(ceil(remainingSec / 60.0)))
                    _ = broker.setKeepAwake(enabled: true, durationMinutes: remMin, allowDisplaySleep: allowDisplaySleepOnly, persist: false)
                } else {
                    try? host.vault.setKV(pluginID: Self.pluginID, key: "keep_awake_enabled", value: "false")
                    try? host.vault.setKV(pluginID: "_host", key: "keep_awake_enabled", value: "false")
                    try? host.vault.setKV(pluginID: Self.pluginID, key: "keep_awake_until_epoch", value: "0")
                    try? host.vault.setKV(pluginID: "_host", key: "keep_awake_until_epoch", value: "0")
                }
            }
        }
    }

    private func syncTriggerRulesToBrokerAndVault() {
        _ = broker.setTriggerRules(triggerRules)
        if let data = try? JSONEncoder().encode(triggerRules),
           let json = String(data: data, encoding: .utf8) {
            persistKV("awake_triggers_json", json)
        }
        refreshSnapshotAsync()
    }

    private func persistKV(_ key: String, _ value: String) {
        guard let host = boundHost else { return }
        try? host.vault.setKV(pluginID: Self.pluginID, key: key, value: value)
    }

    private func registerSchedulerJobs() {
        scheduler.unregister(owner: Self.pluginID)

        scheduler.register(owner: Self.pluginID, tier: .foreground, interval: 1.5, tolerance: 0.2) { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshSnapshotAsync()
            }
        }

        let pBroker = broker
        scheduler.register(owner: Self.pluginID, tier: .menuBar, interval: 5.0, tolerance: 0.8) { [weak self] in
            let snap = pBroker.snapshot()
            Task { @MainActor [weak self] in
                self?.cachedMenuBarSummary = Self.formatSummary(snap)
            }
        }
    }

    private static func formatSummary(_ snap: PowerSnapshot) -> String {
        if snap.keepAwakeActive {
            if snap.awakeRemainingMinutes > 0 {
                return "Awake \(snap.awakeRemainingMinutes)m"
            }
            return "Awake · \(snap.percentage)%"
        }
        return String(format: "%d%% %.0fW", snap.percentage, snap.powerFlow.systemLoadWatts)
    }
}

// MARK: - FlagshipStudioModule Conformance

public struct PowerFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.powerID

    public init() {}

    public func makeHubStudioView(
        host: PluginHost,
        appState: ModivAppState,
        availableWidth: CGFloat
    ) -> AnyView {
        AnyView(
            PowerStudioView(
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
            PowerPopoverCompactView(
                viewModel: .shared,
                host: host,
                appState: appState
            )
        )
    }

    public func liveMenuBarSummary() -> String {
        PowerViewModel.shared.liveMenuBarSummary()
    }

    public func estimatedMemoryBytes() -> UInt64 {
        PowerViewModel.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        PowerViewModel.shared.activate(host: host)
    }

    public func suspend() {
        PowerViewModel.shared.suspend()
    }

    public func teardown() {
        PowerViewModel.shared.teardown()
    }
}

// MARK: - Main Power Studio View

struct PowerStudioView: View {
    @ObservedObject var viewModel: PowerViewModel
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    private var lang: ResolvedLanguage { appState.lang }
    private var compact: Bool { availableWidth < 700 }
    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }
    private func tf(_ key: String, _ args: CVarArg...) -> String {
        String(format: L10n.t(key, lang: lang), arguments: args)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    FlagshipTabBar(items: PowerStudioTab.allCases, selection: $viewModel.selectedTab) { tab in
                        tab.label(lang: lang)
                    }
                    Spacer(minLength: 4)
                    if viewModel.snapshot.keepAwakeActive {
                        StatusPill(
                            label: viewModel.snapshot.awakeRemainingMinutes > 0
                                ? tf("power.awake_remaining", viewModel.snapshot.awakeRemainingMinutes)
                                : t("power.awake_on"),
                            icon: "cup.and.saucer.fill",
                            tone: .accent
                        )
                    }
                    Tool("arrow.clockwise", t("power.refresh"), side: 28) {
                        viewModel.refreshSnapshotAsync()
                    }
                }

                switch viewModel.selectedTab {
                case .flowGuard:
                    powerFlowAndGuardTab
                case .keepAwakeTriggers:
                    keepAwakeAndTriggersTab
                case .diagnostics:
                    diagnosticsTab
                }
            }
            .padding(.bottom, 16)
        }
        .onAppear { viewModel.onStudioAppear(host: host) }
        .onDisappear { viewModel.onStudioDisappear() }
        .onChange(of: viewModel.selectedTab) { _, next in viewModel.handleTabChange(to: next) }
    }

    // MARK: - Tab 1: Power Flow & Battery Charge Guard

    private var powerFlowAndGuardTab: some View {
        let snap = viewModel.snapshot
        let guardEval = snap.chargeGuard
        let twoCols = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 12, alignment: .top), count: compact ? 1 : 2)
        let kpiCols = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: compact ? 2 : 4)

        return VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: t("power.flow.title"),
                icon: "bolt.horizontal.circle.fill",
                tint: FlagshipPalette.primary,
                headerTrailing: {
                    HStack(spacing: 6) {
                        if snap.timeRemainingMinutes > 0 {
                            StatusPill(
                                label: formatMinutes(snap.timeRemainingMinutes),
                                icon: "clock",
                                tone: .neutral
                            )
                        }
                        StatusPill(
                            label: localizedGuardEvalLabel(guardEval, config: viewModel.chargeConfig),
                            tone: guardEvalTone(guardEval)
                        )
                    }
                }
            ) {
                PowerFlowCanvas(snapshot: snap, lang: lang)
            }

            LazyVGrid(columns: kpiCols, spacing: 10) {
                FlagshipKPITile(
                    icon: "heart.fill",
                    tint: FlagshipPalette.secondary,
                    title: t("power.kpi.health"),
                    value: "\(snap.healthPercent)%",
                    subtitle: tf("power.kpi.cycles", snap.cycleCount),
                    progress: Double(snap.healthPercent)
                )
                FlagshipKPITile(
                    icon: "thermometer.medium",
                    tint: (guardEval.temperatureSensorAvailable && snap.temperatureC >= viewModel.chargeConfig.heatLimitCelsius) ? M.danger : FlagshipPalette.amber,
                    title: t("power.kpi.temp"),
                    value: guardEval.temperatureSensorAvailable ? String(format: "%.1f°C", snap.temperatureC) : "--",
                    subtitle: guardEval.temperatureSensorAvailable
                        ? tf("power.kpi.temp_limit", viewModel.chargeConfig.heatLimitCelsius)
                        : t("power.kpi.temp_unavailable")
                )
                FlagshipKPITile(
                    icon: "bolt.batteryblock.fill",
                    tint: FlagshipPalette.primary,
                    title: t("power.kpi.voltage_current"),
                    value: String(format: "%.2f V", Double(snap.voltageMv) / 1000.0),
                    subtitle: "\(snap.amperageMa) mA"
                )
                FlagshipKPITile(
                    icon: "battery.100percent",
                    tint: FlagshipPalette.indigo,
                    title: t("power.kpi.max_capacity"),
                    value: snap.maxCapacityMah > 0 ? "\(snap.maxCapacityMah) mAh" : "--",
                    subtitle: snap.designCapacityMah > 0 ? tf("power.kpi.design_capacity", snap.designCapacityMah) : t("power.kpi.desktop_ac")
                )
            }

            // Charge Guard Control Panel (AlDente Pro)
            FlagshipSectionCard(
                title: t("power.guard.title"),
                icon: "shield.lefthalf.filled.badge.checkmark",
                tint: FlagshipPalette.indigo,
                headerTrailing: {
                    StatusPill(
                        label: controlStatusLabel(guardEval.controlStatus),
                        icon: controlStatusIcon(guardEval.controlStatus),
                        tone: controlStatusTone(guardEval.controlStatus)
                    )
                }
            ) {
                HStack(alignment: .top, spacing: 8) {
                    Glyph(controlStatusIcon(guardEval.controlStatus), 13)
                        .foregroundStyle(controlStatusTint(guardEval.controlStatus))
                        .padding(.top, 1)
                    Text(controlStatusBanner(guardEval.controlStatus))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(M.over, in: M.shape(10))

                FlagshipToggleRow(
                    icon: "battery.75percent",
                    tint: FlagshipPalette.primary,
                    title: t("power.guard.enable_title"),
                    subtitle: t("power.guard.enable_subtitle"),
                    isOn: Binding(
                        get: { viewModel.chargeConfig.enabled },
                        set: { next in
                            var c = viewModel.chargeConfig
                            c.enabled = next
                            viewModel.applyChargeConfig(c)
                        }
                    )
                )

                FlagshipSliderRow(
                    icon: "gauge.with.needle.fill",
                    tint: FlagshipPalette.primary,
                    title: t("power.guard.limit_title"),
                    valueLabel: "\(viewModel.chargeConfig.limitPercent)%",
                    value: Binding(
                        get: { Double(viewModel.chargeConfig.limitPercent) },
                        set: { val in
                            var c = viewModel.chargeConfig
                            c.limitPercent = Int(val.rounded())
                            viewModel.applyChargeConfig(c)
                        }
                    ),
                    range: 60...100,
                    step: 5
                )

                HStack(spacing: 10) {
                    Text(t("power.guard.sailing_title"))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                    Spacer()
                    let deltas = [3, 5, 8, 10]
                    FlagshipTabBar(
                        items: deltas,
                        selection: Binding(
                            get: { deltas.contains(viewModel.chargeConfig.sailingDeltaPercent) ? viewModel.chargeConfig.sailingDeltaPercent : 5 },
                            set: { val in
                                var c = viewModel.chargeConfig
                                c.sailingDeltaPercent = val
                                viewModel.applyChargeConfig(c)
                            }
                        )
                    ) { d in
                        "-\(d)% (\(max(50, viewModel.chargeConfig.limitPercent - d))%)"
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(M.over, in: M.shape(11))

                FlagshipToggleRow(
                    icon: "flame.fill",
                    tint: M.danger,
                    title: t("power.guard.heat_title"),
                    subtitle: t("power.guard.heat_subtitle"),
                    isOn: Binding(
                        get: { viewModel.chargeConfig.heatProtectionEnabled },
                        set: { next in
                            var c = viewModel.chargeConfig
                            c.heatProtectionEnabled = next
                            viewModel.applyChargeConfig(c)
                        }
                    )
                )

                if viewModel.chargeConfig.heatProtectionEnabled {
                    FlagshipSliderRow(
                        icon: "thermometer.high",
                        tint: FlagshipPalette.amber,
                        title: t("power.guard.heat_cutoff"),
                        valueLabel: String(format: "%.0f°C", viewModel.chargeConfig.heatLimitCelsius),
                        value: Binding(
                            get: { viewModel.chargeConfig.heatLimitCelsius },
                            set: { val in
                                var c = viewModel.chargeConfig
                                c.heatLimitCelsius = val.rounded()
                                viewModel.applyChargeConfig(c)
                            }
                        ),
                        range: 34...44,
                        step: 1
                    )
                }

                HStack(spacing: 8) {
                    Action(
                        "bolt.fill",
                        viewModel.chargeConfig.topUpActive
                            ? t("power.guard.top_up_stop")
                            : t("power.guard.top_up_start"),
                        kind: viewModel.chargeConfig.topUpActive ? .primary : .selected
                    ) {
                        viewModel.toggleTopUp()
                        appState.showToast(
                            viewModel.chargeConfig.topUpActive
                                ? t("power.guard.top_up_on_toast")
                                : tf("power.guard.top_up_off_toast", viewModel.chargeConfig.limitPercent)
                        )
                    }

                    Spacer()
                }

                let smcWritable = snap.hasBattery && snap.smcCapability.canRead && snap.smcCapability.canWrite
                FlagshipToggleRow(
                    icon: "bolt.slash.fill",
                    tint: FlagshipPalette.amber,
                    title: t("power.autodischarge.title"),
                    subtitle: smcWritable ? t("power.autodischarge.subtitle") : t("power.autodischarge.unsupported"),
                    isOn: Binding(
                        get: { smcWritable && viewModel.autoDischargeEnabled },
                        set: { viewModel.applyAutoDischargeEnabled($0) }
                    )
                )
                .disabled(!smcWritable || !viewModel.chargeConfig.enabled)
                .opacity((smcWritable && viewModel.chargeConfig.enabled) ? 1.0 : 0.5)

                if let autoNotice = autoDischargeNoticeText(viewModel.autoDischargeState, smcWritable: smcWritable) {
                    HStack(alignment: .top, spacing: 8) {
                        Glyph(autoDischargeNoticeIcon(viewModel.autoDischargeState, smcWritable: smcWritable), 13)
                            .foregroundStyle(autoDischargeNoticeTint(viewModel.autoDischargeState, smcWritable: smcWritable))
                            .padding(.top, 1)
                        Text(autoNotice)
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(M.over, in: M.shape(10))
                }
            }

            LazyVGrid(columns: twoCols, spacing: 12) {
                FlagshipSectionCard(
                    title: t("power.history.load_title"),
                    icon: "waveform.path.ecg",
                    tint: FlagshipPalette.primary,
                    headerTrailing: {
                        Text(String(format: "%.1f W", snap.powerFlow.systemLoadWatts))
                            .font(M.Fonts.metric)
                            .foregroundStyle(FlagshipPalette.primary)
                    }
                ) {
                    PowerTrendMiniCanvas(values: snap.powerHistoryWatts, color: FlagshipPalette.primary, minFloor: 0, unit: "W")
                        .frame(height: 76)
                }

                FlagshipSectionCard(
                    title: t("power.history.temp_title"),
                    icon: "thermometer.medium",
                    tint: FlagshipPalette.amber,
                    headerTrailing: {
                        Text(guardEval.temperatureSensorAvailable ? String(format: "%.1f°C", snap.temperatureC) : "--")
                            .font(M.Fonts.metric)
                            .foregroundStyle(FlagshipPalette.amber)
                    }
                ) {
                    PowerTrendMiniCanvas(values: snap.tempHistoryC, color: FlagshipPalette.amber, minFloor: 20, unit: "°C")
                        .frame(height: 76)
                }
            }

            PowerHighEnergySection(viewModel: viewModel, appState: appState)
        }
    }

    // MARK: - Tab 2: Smart Keep Awake & Conditional Triggers & Drive Alive

    private var keepAwakeAndTriggersTab: some View {
        let snap = viewModel.snapshot
        let timers: [(String, Int)] = [
            (t("power.awake.off"), -1),
            ("15m", 15),
            ("30m", 30),
            ("1h", 60),
            ("3h", 180),
            (t("power.awake.forever"), 0)
        ]

        return VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: t("power.awake.timer_title"),
                icon: "cup.and.saucer.fill",
                tint: FlagshipPalette.primary,
                headerTrailing: {
                    StatusPill(
                        label: snap.keepAwakeActive ? t("power.awake.active") : t("power.awake.off"),
                        tone: snap.keepAwakeActive ? .ok : .neutral
                    )
                }
            ) {
                FlowChipLayout(spacing: 8, rowSpacing: 8) {
                    ForEach(timers, id: \.0) { item in
                        let isOffBtn = item.1 == -1
                        Action(
                            isOffBtn ? "moon.zzz.fill" : "bolt.fill",
                            item.0,
                            kind: (!isOffBtn && snap.keepAwakeActive && snap.awakeRemainingMinutes == item.1) ? .primary : (isOffBtn && !snap.keepAwakeActive ? .selected : .soft)
                        ) {
                            if isOffBtn {
                                viewModel.setKeepAwake(enabled: false)
                            } else {
                                viewModel.setKeepAwake(enabled: true, minutes: item.1)
                            }
                        }
                    }
                }

                FlagshipToggleRow(
                    icon: "display",
                    tint: FlagshipPalette.secondary,
                    title: t("power.awake.allow_display_title"),
                    subtitle: t("power.awake.allow_display_subtitle"),
                    isOn: $viewModel.allowDisplaySleepOnly
                ) { _ in
                    if viewModel.snapshot.keepAwakeActive {
                        viewModel.setKeepAwake(enabled: true, minutes: viewModel.snapshot.awakeRemainingMinutes)
                    }
                }
            }

            // Conditional Trigger Builder (Amphetamine)
            FlagshipSectionCard(
                title: t("power.triggers.title"),
                icon: "bolt.badge.automatic",
                tint: FlagshipPalette.indigo,
                headerTrailing: {
                    if !snap.activeTriggerNames.isEmpty {
                        StatusPill(
                            label: tf("power.triggers.active_count", snap.activeTriggerNames.count),
                            tone: .ok
                        )
                    }
                }
            ) {
                if viewModel.triggerRules.isEmpty {
                    Text(t("power.triggers.empty"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                } else {
                    VStack(spacing: 6) {
                        ForEach(viewModel.triggerRules) { rule in
                            let isMatched = snap.activeTriggerNames.contains(rule.name)
                            HStack(spacing: 10) {
                                Glyph(iconForTrigger(rule.kind), 14)
                                    .foregroundStyle(isMatched ? M.ok : FlagshipPalette.indigo)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Text(rule.name)
                                            .font(M.Fonts.body)
                                            .fontWeight(.medium)
                                            .foregroundStyle(M.ink)
                                        if isMatched {
                                            StatusPill(label: t("power.triggers.matched"), tone: .ok)
                                        }
                                    }
                                    Text(rule.allowDisplaySleep ? t("power.triggers.display_allowed") : t("power.triggers.display_awake"))
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.quiet)
                                }
                                Spacer()
                                Button {
                                    viewModel.toggleTriggerRule(rule.id)
                                } label: {
                                    ModivSwitch(isOn: rule.enabled)
                                }
                                .buttonStyle(.plain)
                                Tool("trash", t("power.triggers.delete"), side: 24) {
                                    viewModel.deleteTriggerRule(rule.id)
                                }
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(M.over, in: M.shape(11))
                        }
                    }
                }

                // Inline Add Trigger Form
                VStack(alignment: .leading, spacing: 10) {
                    Text(t("power.triggers.add_title"))
                        .font(M.Fonts.label)
                        .fontWeight(.semibold)
                        .foregroundStyle(M.ink)

                    FlagshipTabBar(items: KeepAwakeTriggerKind.allCases, selection: $viewModel.newRuleKind) { kind in
                        labelForTrigger(kind)
                    }

                    if viewModel.newRuleKind == .appRunning {
                        Field(
                            hint: t("power.triggers.bundle_hint"),
                            value: $viewModel.newRuleAppBundleID,
                            icon: "app.badge"
                        )
                        let quickApps = runningRegularApps().prefix(5)
                        if !quickApps.isEmpty {
                            FlowChipLayout(spacing: 6, rowSpacing: 6) {
                                ForEach(Array(quickApps), id: \.bundleID) { app in
                                    Action("plus", app.name, kind: viewModel.newRuleAppBundleID == app.bundleID ? .selected : .soft) {
                                        viewModel.newRuleAppBundleID = app.bundleID
                                    }
                                }
                            }
                        }
                    } else if viewModel.newRuleKind == .batteryAbove {
                        FlagshipSliderRow(
                            icon: "battery.50percent",
                            tint: FlagshipPalette.secondary,
                            title: t("power.triggers.min_battery"),
                            valueLabel: "\(Int(viewModel.newRuleMinBattery))%",
                            value: $viewModel.newRuleMinBattery,
                            range: 15...90,
                            step: 5
                        )
                    }

                    HStack(spacing: 10) {
                        Button {
                            viewModel.newRuleAllowDisplaySleep.toggle()
                        } label: {
                            HStack(spacing: 6) {
                                Glyph(viewModel.newRuleAllowDisplaySleep ? "checkmark.circle.fill" : "circle", 14)
                                    .foregroundStyle(viewModel.newRuleAllowDisplaySleep ? FlagshipPalette.primary : M.quiet)
                                Text(t("power.triggers.allow_display_rule"))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                            }
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Primary(title: t("power.triggers.add_button"), icon: "plus") {
                            viewModel.addTriggerRule(lang: lang)
                            appState.showToast(t("power.triggers.added_toast"))
                        }
                    }
                }
                .padding(12)
                .background(M.over, in: M.shape(13))
            }

            // Drive Alive Panel
            FlagshipSectionCard(
                title: t("power.drive.title"),
                icon: "externaldrive.fill",
                tint: FlagshipPalette.cyan,
                headerTrailing: {
                    Action("wave.3.right", t("power.drive.ping_now"), kind: .soft) {
                        let count = viewModel.pingDriveAliveNow()
                        appState.showToast(tf("power.drive.ping_toast", count))
                    }
                }
            ) {
                FlagshipToggleRow(
                    icon: "externaldrive.badge.checkmark",
                    tint: FlagshipPalette.cyan,
                    title: t("power.drive.enable_title"),
                    subtitle: t("power.drive.enable_subtitle"),
                    isOn: Binding(
                        get: { viewModel.driveAliveEnabled },
                        set: { viewModel.updateDriveAlive(enabled: $0, paths: viewModel.selectedDriveVolumes) }
                    )
                )

                if viewModel.mountedExternalVolumes.isEmpty {
                    Text(t("power.drive.empty"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                } else {
                    VStack(spacing: 6) {
                        ForEach(viewModel.mountedExternalVolumes, id: \.self) { path in
                            let selected = viewModel.selectedDriveVolumes.contains(path)
                            HStack(spacing: 8) {
                                Button {
                                    var next = viewModel.selectedDriveVolumes
                                    if selected { next.remove(path) } else { next.insert(path) }
                                    viewModel.updateDriveAlive(enabled: viewModel.driveAliveEnabled, paths: next)
                                } label: {
                                    Glyph(selected ? "checkmark.circle.fill" : "circle", 15)
                                        .foregroundStyle(selected ? FlagshipPalette.cyan : M.quiet)
                                }
                                .buttonStyle(.plain)
                                Text(path)
                                    .font(M.Fonts.label)
                                    .foregroundStyle(M.ink)
                                Spacer()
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

    // MARK: - Tab 3: Battery Diagnostics & Calibration Controller

    private var diagnosticsTab: some View {
        let snap = viewModel.snapshot
        let guardEval = snap.chargeGuard
        let smcReadStr = snap.smcCapability.canRead ? t("power.diag.smc_ok") : t("power.diag.smc_no")
        let smcWriteStr: String = {
            if snap.smcCapability.canWrite { return t("power.diag.smc_ok") }
            return snap.smcCapability.requiresPrivilegedHelper ? t("power.diag.smc_priv") : t("power.diag.smc_no")
        }()
        let rows: [(String, String, String)] = [
            (t("power.diag.charge_level"), "\(snap.percentage)%", "battery.100percent"),
            (t("power.diag.health"), "\(snap.healthPercent)%", "heart.fill"),
            (t("power.diag.cycle_count"), "\(snap.cycleCount)", "arrow.triangle.2.circlepath"),
            (t("power.diag.current_capacity"), "\(snap.currentCapacityMah) mAh", "bolt.batteryblock"),
            (t("power.diag.full_capacity"), "\(snap.maxCapacityMah) mAh", "battery.75percent"),
            (t("power.diag.design_capacity"), "\(snap.designCapacityMah) mAh", "wrench"),
            (t("power.diag.voltage"), "\(snap.voltageMv) mV", "bolt.fill"),
            (t("power.diag.amperage"), "\(snap.amperageMa) mA", "waveform"),
            (t("power.diag.temperature"), guardEval.temperatureSensorAvailable ? String(format: "%.1f°C", snap.temperatureC) : "--", "thermometer.medium"),
            (t("power.diag.adapter_rating"), snap.adapterWatts > 0 ? "\(snap.adapterWatts) W" : t("power.flow.unplugged"), "powerplug.fill"),
            (t("power.diag.smc_rw"), "\(smcReadStr) / \(smcWriteStr)", "cpu"),
            (t("power.diag.low_power"), snap.isLowPowerModeEnabled ? t("power.diag.on") : t("power.diag.off"), "leaf.arrow.circlepath")
        ]
        let cols = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8), count: compact ? 1 : 2)
        let calState = viewModel.calibrationState
        let eligibility = viewModel.calibrationEligibility()
        let targetPct = calState.config.targetDischargePercent

        return VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: t("power.diag.telemetry_title"),
                icon: "list.clipboard.fill",
                tint: FlagshipPalette.primary
            ) {
                LazyVGrid(columns: cols, spacing: 8) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        FlagshipMetricRow(label: row.0, value: row.1, icon: row.2, tint: FlagshipPalette.primary)
                    }
                }
            }

            FlagshipSectionCard(
                title: t("power.cal.title"),
                icon: "checkmark.seal.fill",
                tint: FlagshipPalette.secondary,
                headerTrailing: {
                    StatusPill(
                        label: calibrationPhaseLabel(calState),
                        tone: calibrationPhaseTone(calState.phase)
                    )
                }
            ) {
                Text(tf("power.cal.subtitle", targetPct))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .fixedSize(horizontal: false, vertical: true)

                if let blockReason = eligibility.blockReason, !calState.phase.isActive {
                    HStack(alignment: .top, spacing: 8) {
                        Glyph("exclamationmark.triangle.fill", 13)
                            .foregroundStyle(FlagshipPalette.amber)
                            .padding(.top, 1)
                        Text(calibrationBlockMessage(blockReason))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(M.over, in: M.shape(10))
                } else if calState.phase == .aborted, let abortReason = calState.lastAbortReason {
                    HStack(alignment: .top, spacing: 8) {
                        Glyph("info.circle.fill", 13)
                            .foregroundStyle(FlagshipPalette.amber)
                            .padding(.top, 1)
                        Text(calibrationAbortMessage(abortReason))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(M.over, in: M.shape(10))
                }

                HStack(spacing: 8) {
                    if calState.phase.isActive {
                        Action("xmark.circle.fill", t("power.cal.cancel"), kind: .selected) {
                            viewModel.cancelCalibration()
                        }
                    } else {
                        Action(
                            "play.fill",
                            t("power.cal.start"),
                            kind: eligibility.isAllowed ? .primary : .soft
                        ) {
                            _ = viewModel.startCalibration()
                        }
                        .disabled(!eligibility.isAllowed)
                        .opacity(eligibility.isAllowed ? 1.0 : 0.48)
                    }
                    Spacer()
                }

                let steps: [(String, String, BatteryCalibrationPhase)] = [
                    (tf("power.cal.step1_title", targetPct), tf("power.cal.step1_desc", targetPct), .dischargingToTarget),
                    (t("power.cal.step2_title"), t("power.cal.step2_desc"), .chargingToFull),
                    (t("power.cal.step3_title"), t("power.cal.step3_desc"), .holdingAtFull)
                ]
                VStack(spacing: 8) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { idx, st in
                        let isCurrent = calState.phase == st.2
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(idx + 1)")
                                .font(M.Fonts.metric)
                                .foregroundStyle(.white)
                                .frame(width: 22, height: 22)
                                .background(isCurrent ? FlagshipPalette.primary : FlagshipPalette.secondary, in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(st.0)
                                    .font(M.Fonts.label)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(isCurrent ? FlagshipPalette.primary : M.ink)
                                Text(st.1)
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                            }
                            Spacer()
                        }
                        .padding(10)
                        .background(M.over, in: M.shape(11))
                    }
                }

                let calSmcWritable = snap.hasBattery && snap.smcCapability.canRead && snap.smcCapability.canWrite
                FlagshipToggleRow(
                    icon: "calendar.badge.clock",
                    tint: FlagshipPalette.secondary,
                    title: t("power.cal.schedule.title"),
                    subtitle: calSmcWritable ? t("power.cal.schedule.subtitle") : t("power.cal.schedule.unsupported"),
                    isOn: Binding(
                        get: { calSmcWritable && viewModel.scheduledCalibration.enabled },
                        set: { next in
                            var s = viewModel.scheduledCalibration
                            s.enabled = next
                            viewModel.applyScheduledCalibration(s)
                        }
                    )
                )
                .disabled(!calSmcWritable)
                .opacity(calSmcWritable ? 1.0 : 0.5)

                if calSmcWritable && viewModel.scheduledCalibration.enabled {
                    HStack(spacing: 10) {
                        Text(t("power.cal.schedule.interval"))
                            .font(M.Fonts.label)
                            .foregroundStyle(M.sub)
                        Spacer()
                        let intervals = [14, 30, 60, 90]
                        FlagshipTabBar(
                            items: intervals,
                            selection: Binding(
                                get: {
                                    intervals.contains(viewModel.scheduledCalibration.intervalDays)
                                        ? viewModel.scheduledCalibration.intervalDays
                                        : ScheduledCalibrationConfig.defaultIntervalDays
                                },
                                set: { days in
                                    var s = viewModel.scheduledCalibration
                                    s.intervalDays = days
                                    viewModel.applyScheduledCalibration(s)
                                }
                            )
                        ) { d in
                            tf("power.cal.schedule.interval_days_fmt", d)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(M.over, in: M.shape(11))

                    HStack(spacing: 8) {
                        Glyph("calendar", 13)
                            .foregroundStyle(FlagshipPalette.secondary)
                        Text(
                            viewModel.scheduledCalibration.nextRunAt.map {
                                tf("power.cal.schedule.next_run", formatShortDate($0))
                            } ?? t("power.cal.schedule.not_scheduled")
                        )
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(M.over, in: M.shape(10))

                    if case .waitingForAC = viewModel.scheduledCalibrationDecision {
                        HStack(alignment: .top, spacing: 8) {
                            Glyph("powerplug.fill", 13)
                                .foregroundStyle(FlagshipPalette.amber)
                                .padding(.top, 1)
                            Text(t("power.cal.schedule.waiting_ac"))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(M.over, in: M.shape(10))
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func localizedGuardEvalLabel(_ eval: ChargeGuardEvaluation, config: ChargeGuardConfig) -> String {
        if !eval.isHardwareLimitingActive && eval.controlStatus != .ready {
            switch eval.controlStatus {
            case .unsupported: return t("power.guard.eval.unsupported")
            case .privilegeRequired: return t("power.guard.eval.privilege_required")
            case .failed: return t("power.guard.eval.failed")
            case .ready, .applied: break
            }
        }
        switch eval.mode {
        case .normal:
            return config.enabled ? tf("power.guard.eval.charging_to_limit", config.limitPercent) : t("power.guard.eval.normal_ac")
        case .discharging:
            return t("power.guard.eval.on_battery")
        case .topUp:
            return t("power.guard.eval.top_up")
        case .heatPaused:
            return tf("power.guard.eval.heat_paused", config.heatLimitCelsius)
        case .limiting:
            return tf("power.guard.eval.limiting", config.limitPercent)
        case .sailing:
            let floorPct = max(50, config.limitPercent - config.sailingDeltaPercent)
            return tf("power.guard.eval.sailing", floorPct, config.limitPercent)
        }
    }

    private func guardEvalTone(_ eval: ChargeGuardEvaluation) -> StatusPill.Tone {
        if !eval.isHardwareLimitingActive && eval.controlStatus != .ready {
            switch eval.controlStatus {
            case .unsupported: return .neutral
            case .privilegeRequired: return .warn
            case .failed: return .danger
            case .ready, .applied: break
            }
        }
        if eval.mode == .heatPaused { return .danger }
        if eval.shouldInhibitCharging { return .accent }
        return .ok
    }

    private func controlStatusLabel(_ status: ChargeGuardControlStatus) -> String {
        switch status {
        case .unsupported: return t("power.guard.status.unsupported")
        case .privilegeRequired: return t("power.guard.status.privilege_required")
        case .ready: return t("power.guard.status.ready")
        case .applied: return t("power.guard.status.applied")
        case .failed: return t("power.guard.status.failed")
        }
    }

    private func controlStatusBanner(_ status: ChargeGuardControlStatus) -> String {
        switch status {
        case .unsupported: return t("power.guard.banner.unsupported")
        case .privilegeRequired: return t("power.guard.banner.privilege_required")
        case .ready: return t("power.guard.banner.ready")
        case .applied: return t("power.guard.banner.applied")
        case .failed: return t("power.guard.banner.failed")
        }
    }

    private func controlStatusIcon(_ status: ChargeGuardControlStatus) -> String {
        switch status {
        case .unsupported: return "desktopcomputer"
        case .privilegeRequired: return "lock.shield"
        case .ready: return "cpu"
        case .applied: return "checkmark.shield.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private func controlStatusTone(_ status: ChargeGuardControlStatus) -> StatusPill.Tone {
        switch status {
        case .unsupported: return .neutral
        case .privilegeRequired: return .warn
        case .ready: return .accent
        case .applied: return .ok
        case .failed: return .danger
        }
    }

    private func controlStatusTint(_ status: ChargeGuardControlStatus) -> Color {
        switch status {
        case .unsupported: return M.quiet
        case .privilegeRequired: return FlagshipPalette.amber
        case .ready: return FlagshipPalette.primary
        case .applied: return FlagshipPalette.secondary
        case .failed: return M.danger
        }
    }

    private func calibrationPhaseLabel(_ state: BatteryCalibrationState) -> String {
        switch state.phase {
        case .idle:
            return t("power.cal.phase.idle")
        case .dischargingToTarget:
            return tf("power.cal.phase.discharging", state.config.targetDischargePercent)
        case .chargingToFull:
            return t("power.cal.phase.charging")
        case .holdingAtFull:
            let remMin = max(1, Int(ceil(state.remainingHoldSeconds() / 60.0)))
            return tf("power.cal.phase.holding", remMin)
        case .completed:
            return t("power.cal.phase.completed")
        case .aborted:
            return t("power.cal.phase.aborted")
        }
    }

    private func calibrationPhaseTone(_ phase: BatteryCalibrationPhase) -> StatusPill.Tone {
        switch phase {
        case .idle: return .neutral
        case .dischargingToTarget, .chargingToFull, .holdingAtFull: return .accent
        case .completed: return .ok
        case .aborted: return .warn
        }
    }

    private func calibrationBlockMessage(_ reason: BatteryCalibrationBlockReason) -> String {
        switch reason {
        case .noBattery: return t("power.cal.block.no_battery")
        case .smcUnsupported: return t("power.cal.block.smc_unsupported")
        case .privilegeRequired: return t("power.cal.block.privilege_required")
        case .acNotConnected: return t("power.cal.block.ac_not_connected")
        case .overheated: return t("power.cal.block.overheated")
        case .alreadyRunning: return t("power.cal.block.already_running")
        }
    }

    private func calibrationAbortMessage(_ reason: BatteryCalibrationAbortReason) -> String {
        switch reason {
        case .userCancelled: return t("power.cal.abort.user_cancelled")
        case .acDisconnected: return t("power.cal.abort.ac_disconnected")
        case .overheated: return t("power.cal.abort.overheated")
        case .appRestarted: return t("power.cal.abort.app_restarted")
        case .hardwareControlUnavailable: return t("power.cal.abort.hardware_unavailable")
        }
    }

    private func iconForTrigger(_ kind: KeepAwakeTriggerKind) -> String {
        switch kind {
        case .appRunning: return "app.badge"
        case .onACPower: return "powerplug.fill"
        case .batteryAbove: return "battery.75percent"
        case .externalDisplayConnected: return "display.2"
        }
    }

    private func labelForTrigger(_ kind: KeepAwakeTriggerKind) -> String {
        switch kind {
        case .appRunning: return t("power.triggers.kind.app")
        case .onACPower: return t("power.triggers.kind.ac")
        case .batteryAbove: return t("power.triggers.kind.battery")
        case .externalDisplayConnected: return t("power.triggers.kind.display")
        }
    }

    private func autoDischargeNoticeText(_ state: AutoDischargeState, smcWritable: Bool) -> String? {
        guard smcWritable else { return nil }
        if state.isDischarging {
            return tf("power.autodischarge.status.discharging", state.targetLimitPercent ?? viewModel.chargeConfig.limitPercent)
        }
        guard let reason = state.lastStopReason else { return nil }
        switch reason {
        case .disabled, .calibrationActive, .topUpActive:
            return nil
        case .overheated:
            return t("power.autodischarge.stop.overheated")
        case .acDisconnected:
            return t("power.autodischarge.stop.ac_disconnected")
        case .reachedLimit:
            return tf("power.autodischarge.stop.reached_limit", state.targetLimitPercent ?? viewModel.chargeConfig.limitPercent)
        case .appTerminating:
            return t("power.autodischarge.stop.app_terminating")
        case .hardwareUnsupported:
            return t("power.autodischarge.stop.hardware_unsupported")
        case .writeFailed:
            return t("power.autodischarge.stop.write_failed")
        }
    }

    private func autoDischargeNoticeIcon(_ state: AutoDischargeState, smcWritable: Bool) -> String {
        if !smcWritable { return "desktopcomputer" }
        if state.isDischarging { return "bolt.slash.fill" }
        if state.lastStopReason == .overheated || state.lastStopReason == .writeFailed {
            return "exclamationmark.triangle.fill"
        }
        return "info.circle.fill"
    }

    private func autoDischargeNoticeTint(_ state: AutoDischargeState, smcWritable: Bool) -> Color {
        if !smcWritable { return M.quiet }
        if state.isDischarging { return FlagshipPalette.amber }
        if state.lastStopReason == .overheated || state.lastStopReason == .writeFailed {
            return M.danger
        }
        return FlagshipPalette.secondary
    }

    private func formatShortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    private func formatMinutes(_ minutes: Int) -> String {
        let h = minutes / 60
        let m = minutes % 60
        if h > 0 { return tf("power.time_left_hm", h, m) }
        return tf("power.time_left_m", m)
    }

    private func runningRegularApps() -> [(name: String, bundleID: String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> (String, String)? in
                guard let name = app.localizedName, let bid = app.bundleIdentifier, bid != Bundle.main.bundleIdentifier else {
                    return nil
                }
                return (name, bid)
            }
    }
}

// MARK: - Popover Compact View (376x590)

struct PowerPopoverCompactView: View {
    @ObservedObject var viewModel: PowerViewModel
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState

    private var lang: ResolvedLanguage { appState.lang }
    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }
    private func tf(_ key: String, _ args: CVarArg...) -> String {
        String(format: L10n.t(key, lang: lang), arguments: args)
    }

    var body: some View {
        let snap = viewModel.snapshot
        let guardEval = snap.chargeGuard
        let tempText = guardEval.temperatureSensorAvailable ? String(format: "%.1f°C", snap.temperatureC) : "--"
        let guardSub: String = {
            switch guardEval.controlStatus {
            case .unsupported: return t("power.guard.status.unsupported")
            case .privilegeRequired: return t("power.guard.status.privilege_required")
            case .failed: return t("power.guard.status.failed")
            case .ready: return t("power.guard.status.ready")
            case .applied: return t("power.guard.status.applied")
            }
        }()

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Glyph(snap.isCharging ? "battery.100percent.bolt" : "battery.75percent", 16)
                            .foregroundStyle(FlagshipPalette.primary)
                        Text("\(snap.percentage)%")
                            .font(.system(size: 20, weight: .bold).monospacedDigit())
                            .foregroundStyle(M.ink)
                        Spacer()
                        StatusPill(
                            label: String(format: "%.1f W · %@", snap.powerFlow.systemLoadWatts, tempText),
                            tone: .accent
                        )
                    }
                    HStack(spacing: 10) {
                        Text(String(format: "AC %.1fW", snap.powerFlow.adapterInputWatts))
                        Text(String(format: "Bat %+.1fW", snap.powerFlow.batteryNetWatts))
                        Spacer()
                        Text(tf("power.popover.health", snap.healthPercent))
                    }
                    .font(M.Fonts.caption.monospacedDigit())
                    .foregroundStyle(M.sub)
                }
                .padding(12)
                .background(M.cell, in: M.shape(14))

                FlagshipToggleRow(
                    icon: "shield.lefthalf.filled",
                    tint: FlagshipPalette.indigo,
                    title: tf("power.popover.limit_title", viewModel.chargeConfig.limitPercent),
                    subtitle: guardSub,
                    isOn: Binding(
                        get: { viewModel.chargeConfig.enabled },
                        set: { next in
                            var c = viewModel.chargeConfig
                            c.enabled = next
                            viewModel.applyChargeConfig(c)
                        }
                    )
                )

                Action(
                    "bolt.fill",
                    viewModel.chargeConfig.topUpActive ? t("power.guard.top_up_stop") : t("power.guard.top_up_start"),
                    kind: viewModel.chargeConfig.topUpActive ? .primary : .selected,
                    expand: true
                ) {
                    viewModel.toggleTopUp()
                }

                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(t("power.popover.keep_awake"))
                            .font(M.Fonts.label).fontWeight(.semibold).foregroundStyle(M.ink)
                        Spacer()
                        StatusPill(
                            label: snap.keepAwakeActive ? t("power.awake.active") : t("power.awake.off"),
                            tone: snap.keepAwakeActive ? .ok : .neutral
                        )
                    }
                    HStack(spacing: 6) {
                        Action("", t("power.awake.off"), kind: snap.keepAwakeActive ? .soft : .selected, expand: true) {
                            viewModel.setKeepAwake(enabled: false)
                        }
                        Action("", "15m", kind: .soft, expand: true) {
                            viewModel.setKeepAwake(enabled: true, minutes: 15)
                        }
                        Action("", "1h", kind: .soft, expand: true) {
                            viewModel.setKeepAwake(enabled: true, minutes: 60)
                        }
                        Action("", t("power.awake.on_short"), kind: .soft, expand: true) {
                            viewModel.setKeepAwake(enabled: true, minutes: 0)
                        }
                    }
                }
                .padding(11)
                .background(M.cell, in: M.shape(14))
            }
        }
        .onAppear { viewModel.onStudioAppear(host: host) }
        .onDisappear { viewModel.onStudioDisappear() }
    }
}

// MARK: - Read-Only Preview Fixtures (Safe PNG Verification)

@MainActor
enum PowerStudioPreviewFixture {
    static func makeGuardViewModel(
        controlStatus: ChargeGuardControlStatus = .privilegeRequired
    ) -> PowerViewModel {
        let snap = PowerSnapshot.previewFixture(controlStatus: controlStatus)
        let cfg = ChargeGuardConfig(
            enabled: true,
            limitPercent: 80,
            sailingDeltaPercent: 5,
            heatProtectionEnabled: true,
            heatLimitCelsius: 39.0,
            topUpActive: false
        )
        return PowerViewModel(
            previewSnapshot: snap,
            chargeConfig: cfg,
            calibrationState: .idle,
            selectedTab: .flowGuard
        )
    }

    static func makeDiagnosticsViewModel() -> PowerViewModel {
        let vm = makeGuardViewModel(controlStatus: .privilegeRequired)
        vm.selectedTab = .diagnostics
        return vm
    }
}
