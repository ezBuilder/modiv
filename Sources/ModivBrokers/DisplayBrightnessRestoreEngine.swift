import AppKit
import CoreGraphics
import Foundation

/// 디스플레이 전원 재투입·절전 복귀 시 복원할 모니터별 목표 설정.
public struct DisplayAutoRestoreTarget: Codable, Sendable, Equatable {
    public let displayKey: String
    public var displayName: String
    public var enabled: Bool
    public var targetBrightness: Int
    public var restorePictureSettings: Bool
    public var targetContrast: Int?
    public var targetColorPreset: UInt16?
    public var targetRedGain: Int?
    public var targetGreenGain: Int?
    public var targetBlueGain: Int?
    public var lastRestoredAtEpoch: TimeInterval?
    public var lastObservedBeforeRestore: Int?
    public var lastRestoredValue: Int?
    public var lastRestoreReason: String?

    public init(
        displayKey: String,
        displayName: String,
        enabled: Bool = true,
        targetBrightness: Int,
        restorePictureSettings: Bool = false,
        targetContrast: Int? = nil,
        targetColorPreset: UInt16? = nil,
        targetRedGain: Int? = nil,
        targetGreenGain: Int? = nil,
        targetBlueGain: Int? = nil,
        lastRestoredAtEpoch: TimeInterval? = nil,
        lastObservedBeforeRestore: Int? = nil,
        lastRestoredValue: Int? = nil,
        lastRestoreReason: String? = nil
    ) {
        self.displayKey = displayKey
        self.displayName = displayName
        self.enabled = enabled
        self.targetBrightness = min(100, max(5, targetBrightness))
        self.restorePictureSettings = restorePictureSettings
        self.targetContrast = targetContrast
        self.targetColorPreset = targetColorPreset
        self.targetRedGain = targetRedGain
        self.targetGreenGain = targetGreenGain
        self.targetBlueGain = targetBlueGain
        self.lastRestoredAtEpoch = lastRestoredAtEpoch
        self.lastObservedBeforeRestore = lastObservedBeforeRestore
        self.lastRestoredValue = lastRestoredValue
        self.lastRestoreReason = lastRestoreReason
    }
}

/// 전체 디스플레이 자동 복원 설정 (Vault `modiv.display` KV 영속 저장).
public struct DisplayAutoRestoreConfig: Codable, Sendable, Equatable {
    public var globalEnabled: Bool
    public var watchdogEnabled: Bool
    public var watchdogIntervalSeconds: Int
    public var targets: [String: DisplayAutoRestoreTarget]

    public static let defaultConfig = DisplayAutoRestoreConfig(
        globalEnabled: true,
        watchdogEnabled: true,
        watchdogIntervalSeconds: 12,
        targets: [:]
    )

    public init(
        globalEnabled: Bool = true,
        watchdogEnabled: Bool = true,
        watchdogIntervalSeconds: Int = 12,
        targets: [String: DisplayAutoRestoreTarget] = [:]
    ) {
        self.globalEnabled = globalEnabled
        self.watchdogEnabled = watchdogEnabled
        self.watchdogIntervalSeconds = min(60, max(5, watchdogIntervalSeconds))
        self.targets = targets
    }
}

/// 단일 디스플레이 복원 시도 결과.
public struct DisplayRestoreOutcome: Sendable, Equatable {
    public let displayID: CGDirectDisplayID
    public let displayKey: String
    public let displayName: String
    public let observedBefore: Int?
    public let targetBrightness: Int
    public let verifiedAfter: Int?
    public let restored: Bool
    public let skippedAlreadyMatched: Bool
    public let reason: String

    public init(
        displayID: CGDirectDisplayID,
        displayKey: String,
        displayName: String,
        observedBefore: Int?,
        targetBrightness: Int,
        verifiedAfter: Int?,
        restored: Bool,
        skippedAlreadyMatched: Bool,
        reason: String
    ) {
        self.displayID = displayID
        self.displayKey = displayKey
        self.displayName = displayName
        self.observedBefore = observedBefore
        self.targetBrightness = targetBrightness
        self.verifiedAfter = verifiedAfter
        self.restored = restored
        self.skippedAlreadyMatched = skippedAlreadyMatched
        self.reason = reason
    }
}

/// 복원 필요 여부와 사용자 편집 쿨다운을 계산하는 순수 판정기 (단위 테스트 대상).
public enum DisplayRestoreDecisionEngine {
    /// 실측 하드웨어 밝기와 목표 밝기 차이가 허용 오차(기본 3%) 이상이면 복원이 필요하다.
    public static func needsRestore(observedPercent: Int, targetPercent: Int, tolerance: Int = 3) -> Bool {
        abs(observedPercent - targetPercent) >= max(1, tolerance)
    }

    /// 방금 사용자가 슬라이더나 키보드로 직접 밝기를 조절한 직후(기본 4초)에는 백그라운드 감시가 간섭하지 않는다.
    public static func shouldSuppressForRecentUserEdit(
        lastUserEdit: Date?,
        now: Date = Date(),
        cooldownSeconds: TimeInterval = 4.0
    ) -> Bool {
        guard let lastUserEdit else { return false }
        let elapsed = now.timeIntervalSince(lastUserEdit)
        return elapsed >= 0 && elapsed < cooldownSeconds
    }

    /// 토폴로지 기반 자동 프로필 전환이 대기 중이거나 방금 적용된 직후에는 밝기 복원 엔진이 덮어쓰지 않도록 양보한다.
    public static func shouldSuppressForProfileSwitch(
        suppressUntil: Date?,
        now: Date = Date()
    ) -> Bool {
        guard let suppressUntil else { return false }
        return now < suppressUntil
    }

    /// 재부팅·핫플러그로 `CGDirectDisplayID`가 바뀌어도 동일 모니터를 식별하는 영속 키를 생성한다.
    public static func persistentKey(vendor: UInt32, model: UInt32, serial: UInt32, name: String) -> String {
        if serial != 0 {
            return "v\(vendor)-m\(model)-s\(serial)"
        }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return "v\(vendor)-m\(model)-n\(clean)"
    }

    /// 영속 키 우선 매칭 후 이름 폴백 매칭으로 대상 복원 설정을 찾는다.
    public static func matchTarget(
        forKey key: String,
        name: String,
        in targets: [String: DisplayAutoRestoreTarget]
    ) -> DisplayAutoRestoreTarget? {
        if let exact = targets[key] {
            return exact
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return targets.values.first {
            $0.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(trimmed) == .orderedSame
        }
    }
}

/// 외장 모니터 전원 끄기/켜기, 화면 절전/시스템 절전 복귀, 잠금 해제, 핫플러그 시
/// 실측 DDC VCP 0x10을 확인하고 저장된 밝기(및 선택적 화질 값)를 자동 복원·검증하는 네이티브 엔진.
public final class DisplayBrightnessRestoreEngine: @unchecked Sendable {
    public static let shared = DisplayBrightnessRestoreEngine()
    public static let restoredDistributedNotification = Notification.Name("app.ezbuilder.modiv.display.restored")

    private let ddc: DisplayDDCAdapter
    private let lock = NSLock()
    private let workQueue = DispatchQueue(label: "app.ezbuilder.modiv.display.restore", qos: .utility)

    private var config: DisplayAutoRestoreConfig = .defaultConfig
    private var isStarted: Bool = false
    private var isSystemAsleep: Bool = false
    private var isRestoringNow: Bool = false
    private var lastUserEditByKey: [String: Date] = [:]
    private var profileSwitchSuppressUntilByKey: [String: Date] = [:]
    private var globalProfileSwitchSuppressUntil: Date?
    private var burstWorkItems: [DispatchWorkItem] = []
    private var watchdogTimer: DispatchSourceTimer?
    private var consecutiveStableWatchdogPasses: Int = 0
    private var watchdogBackoffActive: Bool = false
    private static let stabilizedWatchdogIntervalSeconds: Int = 180
    private var workspaceObservers: [NSObjectProtocol] = []
    private var reconfigRegistered: Bool = false
    private var onPersistConfig: (@Sendable (DisplayAutoRestoreConfig) -> Void)?
    private var onDidRestore: (@Sendable ([DisplayRestoreOutcome]) -> Void)?

    public init(ddc: DisplayDDCAdapter = .shared) {
        self.ddc = ddc
    }

    public static func persistentKey(for displayID: CGDirectDisplayID, name: String) -> String {
        DisplayRestoreDecisionEngine.persistentKey(
            vendor: CGDisplayVendorNumber(displayID),
            model: CGDisplayModelNumber(displayID),
            serial: CGDisplaySerialNumber(displayID),
            name: name
        )
    }

    public func currentConfig() -> DisplayAutoRestoreConfig {
        lock.lock()
        defer { lock.unlock() }
        return config
    }

    public func target(for displayID: CGDirectDisplayID, name: String) -> DisplayAutoRestoreTarget? {
        let key = Self.persistentKey(for: displayID, name: name)
        lock.lock()
        let map = config.targets
        lock.unlock()
        return DisplayRestoreDecisionEngine.matchTarget(forKey: key, name: name, in: map)
    }

    /// 코어 데몬 또는 단독 UI 모드에서 자동 복원 엔진을 시작하거나 Vault 최신 설정으로 핫리로드한다.
    public func start(
        config initialConfig: DisplayAutoRestoreConfig,
        onPersist: (@Sendable (DisplayAutoRestoreConfig) -> Void)? = nil,
        onDidRestore: (@Sendable ([DisplayRestoreOutcome]) -> Void)? = nil
    ) {
        var shouldRegisterObservers = false
        lock.lock()
        config = initialConfig
        if let onPersist { onPersistConfig = onPersist }
        if let onDidRestore { self.onDidRestore = onDidRestore }
        if !isStarted {
            isStarted = true
            shouldRegisterObservers = true
        }
        lock.unlock()

        if shouldRegisterObservers {
            registerSystemObservers()
        }
        rebuildWatchdogTimer()
        if initialConfig.globalEnabled && hasAnyEnabledTarget() {
            scheduleBurstRestore(reason: "startup", delays: [1.0, 3.5, 7.5])
        }
    }

    public func stop() {
        lock.lock()
        let wasStarted = isStarted
        isStarted = false
        let items = burstWorkItems
        burstWorkItems.removeAll()
        let timer = watchdogTimer
        watchdogTimer = nil
        let observers = workspaceObservers
        workspaceObservers.removeAll()
        let wasReconfig = reconfigRegistered
        reconfigRegistered = false
        lock.unlock()

        for item in items { item.cancel() }
        timer?.cancel()
        if wasStarted {
            let nc = NSWorkspace.shared.notificationCenter
            for obs in observers { nc.removeObserver(obs) }
        }
        if wasReconfig {
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            CGDisplayRemoveReconfigurationCallback(Self.reconfigCallback, userInfo)
        }
    }

    /// UI 또는 핫리로드 시 설정만 갱신한다.
    public func updateConfig(
        _ mutate: (inout DisplayAutoRestoreConfig) -> Void,
        persist: Bool = true
    ) {
        lock.lock()
        mutate(&config)
        config.watchdogIntervalSeconds = min(60, max(5, config.watchdogIntervalSeconds))
        let updated = config
        let persistCb = onPersistConfig
        let started = isStarted
        lock.unlock()

        if persist {
            persistCb?(updated)
        }
        if started {
            rebuildWatchdogTimer()
        }
    }

    /// 사용자가 Modiv 슬라이더·팝오버·F1/F2 키로 밝기를 직접 조절했을 때 목표 밝기를 자동 기억한다.
    public func recordUserBrightness(
        _ percent: Int,
        for displayID: CGDirectDisplayID,
        displayName: String,
        isBuiltIn: Bool
    ) {
        guard !isBuiltIn else { return }
        let clamped = min(100, max(5, percent))
        let key = Self.persistentKey(for: displayID, name: displayName)
        let now = Date()

        lock.lock()
        lastUserEditByKey[key] = now
        if var existing = DisplayRestoreDecisionEngine.matchTarget(forKey: key, name: displayName, in: config.targets) {
            let oldKey = existing.displayKey
            existing.displayName = displayName
            existing.targetBrightness = clamped
            if oldKey != key {
                config.targets.removeValue(forKey: oldKey)
                existing = DisplayAutoRestoreTarget(
                    displayKey: key,
                    displayName: displayName,
                    enabled: existing.enabled,
                    targetBrightness: clamped,
                    restorePictureSettings: existing.restorePictureSettings,
                    targetContrast: existing.targetContrast,
                    targetColorPreset: existing.targetColorPreset,
                    targetRedGain: existing.targetRedGain,
                    targetGreenGain: existing.targetGreenGain,
                    targetBlueGain: existing.targetBlueGain,
                    lastRestoredAtEpoch: existing.lastRestoredAtEpoch,
                    lastObservedBeforeRestore: existing.lastObservedBeforeRestore,
                    lastRestoredValue: existing.lastRestoredValue,
                    lastRestoreReason: existing.lastRestoreReason
                )
            }
            config.targets[key] = existing
        } else {
            config.targets[key] = DisplayAutoRestoreTarget(
                displayKey: key,
                displayName: displayName,
                enabled: true,
                targetBrightness: clamped
            )
        }
        let snapshot = config
        let persistCb = onPersistConfig
        let started = isStarted
        lock.unlock()

        persistCb?(snapshot)
        if started {
            rebuildWatchdogTimer()
        }
    }

    /// 화질(명암·색온도·RGB) 수동 조절 시 해당 모니터의 화질 복원 목표도 함께 갱신한다.
    public func recordUserPictureSettings(
        for displayID: CGDirectDisplayID,
        displayName: String,
        contrast: Int? = nil,
        colorPreset: UInt16? = nil,
        rgb: (r: Int, g: Int, b: Int)? = nil
    ) {
        let key = Self.persistentKey(for: displayID, name: displayName)
        lock.lock()
        lastUserEditByKey[key] = Date()
        guard var existing = DisplayRestoreDecisionEngine.matchTarget(forKey: key, name: displayName, in: config.targets) else {
            lock.unlock()
            return
        }
        if let contrast { existing.targetContrast = min(100, max(0, contrast)) }
        if let colorPreset { existing.targetColorPreset = colorPreset }
        if let rgb {
            existing.targetRedGain = min(100, max(0, rgb.r))
            existing.targetGreenGain = min(100, max(0, rgb.g))
            existing.targetBlueGain = min(100, max(0, rgb.b))
        }
        config.targets[existing.displayKey] = existing
        let snapshot = config
        let persistCb = onPersistConfig
        lock.unlock()

        persistCb?(snapshot)
    }

    /// 토폴로지 프로필 자동 전환 대기 중에는 밝기 복원 엔진이 먼저 덮어쓰지 않도록 일시 양보한다.
    public func suppressForPendingProfileSwitch(duration: TimeInterval, now: Date = Date()) {
        let clamped = max(0, duration)
        lock.lock()
        let until = now.addingTimeInterval(clamped)
        if let existing = globalProfileSwitchSuppressUntil {
            globalProfileSwitchSuppressUntil = max(existing, until)
        } else {
            globalProfileSwitchSuppressUntil = until
        }
        lock.unlock()
    }

    /// 프로필 적용으로 외장 모니터 밝기/명암이 갱신되었을 때, 기존 복원 목표와 충돌하지 않도록 목표값을 동기화하고 유예 시간을 둔다.
    public func syncTargetFromProfile(
        brightnessPercent: Int,
        contrast: Int? = nil,
        displayKey: String,
        displayName: String,
        isBuiltIn: Bool,
        suppressDuration: TimeInterval = 8.0,
        now: Date = Date()
    ) {
        guard !isBuiltIn else { return }
        let clamped = min(100, max(5, brightnessPercent))
        let until = now.addingTimeInterval(max(0, suppressDuration))

        lock.lock()
        profileSwitchSuppressUntilByKey[displayKey] = until
        var changed = false
        if var existing = DisplayRestoreDecisionEngine.matchTarget(forKey: displayKey, name: displayName, in: config.targets) {
            existing.displayName = displayName
            existing.targetBrightness = clamped
            if let contrast {
                existing.targetContrast = min(100, max(0, contrast))
            }
            config.targets[existing.displayKey] = existing
            changed = true
        }
        let snapshot = config
        let persistCb = onPersistConfig
        lock.unlock()

        if changed {
            persistCb?(snapshot)
        }
    }

    /// 지정 모니터에 대해 프로필 전환 양보 상태인지 확인한다.
    public func isSuppressedForProfileSwitch(displayKey: String, now: Date = Date()) -> Bool {
        lock.lock()
        let globalUntil = globalProfileSwitchSuppressUntil
        let perKeyUntil = profileSwitchSuppressUntilByKey[displayKey]
        lock.unlock()
        return DisplayRestoreDecisionEngine.shouldSuppressForProfileSwitch(suppressUntil: globalUntil, now: now)
            || DisplayRestoreDecisionEngine.shouldSuppressForProfileSwitch(suppressUntil: perKeyUntil, now: now)
    }

    /// 즉시 1회 전체 또는 지정 디스플레이의 DDC 밝기 실측 확인 및 복원을 실행한다(원클릭 테스트/CLI 겸용).
    public func restoreNow(
        displayID onlyDisplayID: CGDirectDisplayID? = nil,
        reason: String = "manual",
        forceWrite: Bool = false,
        completion: (@Sendable ([DisplayRestoreOutcome]) -> Void)? = nil
    ) {
        workQueue.async { [weak self] in
            guard let self else {
                completion?([])
                return
            }
            let outcomes = self.performRestorePassSync(
                onlyDisplayID: onlyDisplayID,
                reason: reason,
                forceWrite: forceWrite
            )
            completion?(outcomes)
        }
    }

    /// 동기 실행 버전(테스트 및 CLI 실측 검증용).
    @discardableResult
    public func performRestorePassSync(
        onlyDisplayID: CGDirectDisplayID? = nil,
        reason: String = "watchdog",
        forceWrite: Bool = false
    ) -> [DisplayRestoreOutcome] {
        lock.lock()
        if isRestoringNow && !forceWrite {
            lock.unlock()
            return []
        }
        let cfg = config
        let asleep = isSystemAsleep
        let userEdits = lastUserEditByKey
        let globalProfileSuppress = globalProfileSwitchSuppressUntil
        let perKeyProfileSuppress = profileSwitchSuppressUntilByKey
        let passNow = Date()
        if !forceWrite && (!cfg.globalEnabled || asleep) {
            lock.unlock()
            return []
        }
        if !forceWrite && DisplayRestoreDecisionEngine.shouldSuppressForProfileSwitch(suppressUntil: globalProfileSuppress, now: passNow) {
            lock.unlock()
            return []
        }
        isRestoringNow = true
        lock.unlock()

        defer {
            lock.lock()
            isRestoringNow = false
            lock.unlock()
        }

        let displays = enumerateExternalDisplays()
        guard !displays.isEmpty else { return [] }

        var outcomes: [DisplayRestoreOutcome] = []
        var configChanged = false

        for disp in displays {
            if let onlyDisplayID, disp.id != onlyDisplayID { continue }
            guard let target = DisplayRestoreDecisionEngine.matchTarget(
                forKey: disp.key,
                name: disp.name,
                in: cfg.targets
            ) else { continue }
            guard forceWrite || target.enabled else { continue }

            if !forceWrite,
               DisplayRestoreDecisionEngine.shouldSuppressForRecentUserEdit(lastUserEdit: userEdits[disp.key], now: passNow)
                || DisplayRestoreDecisionEngine.shouldSuppressForProfileSwitch(suppressUntil: perKeyProfileSuppress[disp.key], now: passNow) {
                continue
            }

            // 1. 실측 하드웨어 DDC VCP 0x10 읽기 (스테일 캐시 절대 불신)
            var currentRead = ddc.readVCP(.brightness, for: disp.id)
            if currentRead == nil {
                ddc.refreshAVServices()
                currentRead = ddc.readVCP(.brightness, for: disp.id)
            }
            guard let readBefore = currentRead else {
                outcomes.append(
                    DisplayRestoreOutcome(
                        displayID: disp.id,
                        displayKey: disp.key,
                        displayName: disp.name,
                        observedBefore: nil,
                        targetBrightness: target.targetBrightness,
                        verifiedAfter: nil,
                        restored: false,
                        skippedAlreadyMatched: false,
                        reason: "\(reason):ddc_unreadable"
                    )
                )
                continue
            }

            let observedPct = readBefore.percentage
            if !forceWrite && !DisplayRestoreDecisionEngine.needsRestore(
                observedPercent: observedPct,
                targetPercent: target.targetBrightness,
                tolerance: 3
            ) {
                outcomes.append(
                    DisplayRestoreOutcome(
                        displayID: disp.id,
                        displayKey: disp.key,
                        displayName: disp.name,
                        observedBefore: observedPct,
                        targetBrightness: target.targetBrightness,
                        verifiedAfter: observedPct,
                        restored: false,
                        skippedAlreadyMatched: true,
                        reason: reason
                    )
                )
                continue
            }

            // 2. DDC 쓰기 + Readback 검증 (최대 3회)
            let targetScalar = Float(target.targetBrightness) / 100.0
            var verifiedPct: Int?
            var didRestore = false

            for attempt in 0..<3 {
                if attempt > 0 {
                    ddc.refreshAVServices()
                }
                let writeRes = ddc.setBrightness(targetScalar, for: disp.id, allowUltraLow: false)
                guard writeRes.ok && writeRes.method == .ddcHardware else {
                    usleep(300_000)
                    continue
                }
                usleep(350_000)
                if let check = ddc.readVCP(.brightness, for: disp.id) {
                    verifiedPct = check.percentage
                    if !DisplayRestoreDecisionEngine.needsRestore(
                        observedPercent: check.percentage,
                        targetPercent: target.targetBrightness,
                        tolerance: 2
                    ) {
                        didRestore = true
                        break
                    }
                }
                usleep(250_000)
            }

            // 3. 선택적 화질 설정(명암·색온도·RGB 게인) 복원
            if didRestore && target.restorePictureSettings {
                if let c = target.targetContrast {
                    _ = ddc.setContrast(c, for: disp.id)
                    usleep(40_000)
                }
                if let presetRaw = target.targetColorPreset, let preset = DDCColorPreset(rawValue: presetRaw) {
                    _ = ddc.setColorPreset(preset, for: disp.id)
                    usleep(40_000)
                }
                if let r = target.targetRedGain, let g = target.targetGreenGain, let b = target.targetBlueGain {
                    _ = ddc.setRGBGain(r: r, g: g, b: b, for: disp.id)
                }
            }

            if didRestore {
                lock.lock()
                if var mutable = config.targets[target.displayKey] {
                    mutable.lastRestoredAtEpoch = Date().timeIntervalSince1970
                    mutable.lastObservedBeforeRestore = observedPct
                    mutable.lastRestoredValue = verifiedPct ?? target.targetBrightness
                    mutable.lastRestoreReason = reason
                    config.targets[target.displayKey] = mutable
                    configChanged = true
                }
                lock.unlock()
            }

            outcomes.append(
                DisplayRestoreOutcome(
                    displayID: disp.id,
                    displayKey: disp.key,
                    displayName: disp.name,
                    observedBefore: observedPct,
                    targetBrightness: target.targetBrightness,
                    verifiedAfter: verifiedPct,
                    restored: didRestore,
                    skippedAlreadyMatched: false,
                    reason: reason
                )
            )
        }

        if configChanged {
            lock.lock()
            let updated = config
            let persistCb = onPersistConfig
            let restoredCb = onDidRestore
            lock.unlock()
            persistCb?(updated)
            restoredCb?(outcomes)
            DistributedNotificationCenter.default().postNotificationName(
                Self.restoredDistributedNotification,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
        }

        return outcomes
    }

    // MARK: - System Wake / Reconfigure / Watchdog Scheduling

    private func registerSystemObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        var tokens: [NSObjectProtocol] = []

        let wakeNames: [(NSNotification.Name, String)] = [
            (NSWorkspace.didWakeNotification, "system_wake"),
            (NSWorkspace.screensDidWakeNotification, "screen_wake"),
            (NSWorkspace.sessionDidBecomeActiveNotification, "session_unlock")
        ]
        for (name, reason) in wakeNames {
            let token = nc.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                guard let self else { return }
                self.lock.lock()
                self.isSystemAsleep = false
                self.lock.unlock()
                self.scheduleBurstRestore(reason: reason, delays: [1.5, 3.8, 7.5, 13.0, 20.0])
            }
            tokens.append(token)
        }

        for sleepName in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            let token = nc.addObserver(forName: sleepName, object: nil, queue: nil) { [weak self] _ in
                guard let self else { return }
                self.lock.lock()
                self.isSystemAsleep = true
                let items = self.burstWorkItems
                self.burstWorkItems.removeAll()
                self.lock.unlock()
                for item in items { item.cancel() }
            }
            tokens.append(token)
        }

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRegisterReconfigurationCallback(Self.reconfigCallback, userInfo)

        lock.lock()
        workspaceObservers = tokens
        reconfigRegistered = true
        lock.unlock()
    }

    private static let reconfigCallback: CGDisplayReconfigurationCallBack = { _, flags, userInfo in
        guard let userInfo, !flags.contains(.beginConfigurationFlag) else { return }
        let engine = Unmanaged<DisplayBrightnessRestoreEngine>.fromOpaque(userInfo).takeUnretainedValue()
        engine.lock.lock()
        engine.isSystemAsleep = false
        engine.lock.unlock()
        engine.scheduleBurstRestore(reason: "reconfigure", delays: [1.5, 3.8, 7.5, 13.0])
    }

    private func scheduleBurstRestore(reason: String, delays: [TimeInterval]) {
        lock.lock()
        guard isStarted && config.globalEnabled else {
            lock.unlock()
            return
        }
        let shouldResetBackoff = watchdogBackoffActive || consecutiveStableWatchdogPasses > 0
        consecutiveStableWatchdogPasses = 0
        watchdogBackoffActive = false
        for old in burstWorkItems { old.cancel() }
        burstWorkItems.removeAll()

        var scheduled: [DispatchWorkItem] = []
        for (index, delay) in delays.enumerated() {
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if index == 0 {
                    self.ddc.refreshAVServices()
                }
                let outcomes = self.performRestorePassSync(reason: reason)
                // 대상 모니터들이 모두 목표 밝기에 도달(복원 완료 또는 이미 일치)하면 남은 재시도를 조기 종료
                if !outcomes.isEmpty && outcomes.allSatisfy({ $0.restored || $0.skippedAlreadyMatched }) {
                    self.cancelPendingBurstItems()
                }
            }
            scheduled.append(item)
            workQueue.asyncAfter(deadline: .now() + delay, execute: item)
        }
        burstWorkItems = scheduled
        lock.unlock()
        if shouldResetBackoff {
            rebuildWatchdogTimer()
        }
    }

    private func cancelPendingBurstItems() {
        lock.lock()
        let items = burstWorkItems
        burstWorkItems.removeAll()
        lock.unlock()
        for item in items { item.cancel() }
    }

    private func hasAnyEnabledTarget() -> Bool {
        config.targets.values.contains(where: \.enabled)
    }

    private func rebuildWatchdogTimer() {
        lock.lock()
        watchdogTimer?.cancel()
        watchdogTimer = nil

        guard isStarted && config.globalEnabled && config.watchdogEnabled && hasAnyEnabledTarget() else {
            consecutiveStableWatchdogPasses = 0
            watchdogBackoffActive = false
            lock.unlock()
            return
        }
        let baseInterval = max(5, config.watchdogIntervalSeconds)
        let interval = watchdogBackoffActive ? max(baseInterval, Self.stabilizedWatchdogIntervalSeconds) : baseInterval
        let leewaySeconds = watchdogBackoffActive ? 30 : 3
        let timer = DispatchSource.makeTimerSource(queue: workQueue)
        timer.schedule(deadline: .now() + .seconds(interval), repeating: .seconds(interval), leeway: .seconds(leewaySeconds))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let outcomes = self.performRestorePassSync(reason: "watchdog")
            let isStable = outcomes.isEmpty || outcomes.allSatisfy { $0.skippedAlreadyMatched }
            var needsRebuild = false
            self.lock.lock()
            if isStable {
                self.consecutiveStableWatchdogPasses += 1
                if self.consecutiveStableWatchdogPasses >= 2 && !self.watchdogBackoffActive {
                    self.watchdogBackoffActive = true
                    needsRebuild = true
                }
            } else {
                self.consecutiveStableWatchdogPasses = 0
                if self.watchdogBackoffActive {
                    self.watchdogBackoffActive = false
                    needsRebuild = true
                }
            }
            self.lock.unlock()
            if needsRebuild {
                self.rebuildWatchdogTimer()
            }
        }
        timer.resume()
        watchdogTimer = timer
        lock.unlock()
    }

    private func enumerateExternalDisplays() -> [(id: CGDirectDisplayID, key: String, name: String)] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }

        let screenNames: [CGDirectDisplayID: String] = {
            if Thread.isMainThread {
                return Self.readScreenNames()
            }
            var map: [CGDirectDisplayID: String] = [:]
            DispatchQueue.main.sync {
                map = Self.readScreenNames()
            }
            return map
        }()

        var list: [(id: CGDirectDisplayID, key: String, name: String)] = []
        for id in ids.prefix(Int(count)) where CGDisplayIsBuiltin(id) == 0 {
            let name = screenNames[id] ?? "External Display #\(id)"
            let key = Self.persistentKey(for: id, name: name)
            list.append((id: id, key: key, name: name))
        }
        return list
    }

    private static func readScreenNames() -> [CGDirectDisplayID: String] {
        var names: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                names[CGDirectDisplayID(num.uint32Value)] = screen.localizedName
            }
        }
        return names
    }
}
