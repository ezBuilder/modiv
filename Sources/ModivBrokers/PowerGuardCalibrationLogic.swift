import Foundation

// MARK: - Honest Hardware Control Status

/// SMC 충전 제어의 정직한 실제 적용 상태.
/// 하드웨어 제어가 불가능하거나 쓰기가 실패했을 때 제한 중으로 오인하지 않도록 분리한다.
public enum ChargeGuardControlStatus: String, Sendable, Codable, Equatable {
    /// 배터리 없음(데스크톱 맥) 또는 AppleSMC 서비스 미지원/열기 불가
    case unsupported
    /// AppleSMC 읽기는 가능하지만 쓰기에 특권 도우미/루트 권한 필요
    case privilegeRequired
    /// 하드웨어 제어 가능하지만 현재 쓰기 대기(가드 꺼짐 또는 방전 중)
    case ready
    /// 하드웨어 SMC 쓰기를 시도했고 성공함
    case applied
    /// 하드웨어 SMC 쓰기를 시도했으나 실패함
    case failed

    public static func resolve(
        hasBattery: Bool,
        smcCapability: PrivateAPIGuards.SMCCapability,
        writeAttempted: Bool,
        writeSucceeded: Bool
    ) -> ChargeGuardControlStatus {
        guard hasBattery && smcCapability.canRead else {
            return .unsupported
        }
        guard smcCapability.canWrite else {
            return smcCapability.requiresPrivilegedHelper ? .privilegeRequired : .unsupported
        }
        if writeAttempted {
            return writeSucceeded ? .applied : .failed
        }
        return .ready
    }
}

// MARK: - Legacy Vault KV Compatibility

/// 기존 사용자 Vault KV 저장값(charge_guard_enabled, charge_limit_pct, sailing_delta_pct 등) 호환 디코더.
public enum ChargeGuardLegacyStore {
    public static func decodeConfig(from kv: [String: String]) -> ChargeGuardConfig {
        var enabled = false
        if let raw = kv["charge_guard_enabled"] {
            enabled = (raw == "true" || raw == "1")
        }
        let limitPct = kv["charge_limit_pct"].flatMap(Int.init) ?? 80
        let sailingDelta = kv["sailing_delta_pct"].flatMap(Int.init) ?? 5
        let heatEnabled: Bool
        if let raw = kv["heat_guard_enabled"] {
            heatEnabled = (raw != "false" && raw != "0")
        } else {
            heatEnabled = true
        }
        let heatLimit = kv["heat_limit_c"].flatMap(Double.init) ?? 39.0
        return ChargeGuardConfig(
            enabled: enabled,
            limitPercent: limitPct,
            sailingDeltaPercent: sailingDelta,
            heatProtectionEnabled: heatEnabled,
            heatLimitCelsius: heatLimit,
            topUpActive: false
        )
    }

    /// 구형/부분 JSON으로 저장된 ChargeGuardConfig도 기본값으로 안전하게 디코드한다.
    public static func decodeJSONCompatible(from json: String) -> ChargeGuardConfig {
        guard let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ChargeGuardConfig()
        }
        let enabled = (dict["enabled"] as? Bool) ?? false
        let limitPct = (dict["limitPercent"] as? Int) ?? (dict["limit_percent"] as? Int) ?? 80
        let sailingDelta = (dict["sailingDeltaPercent"] as? Int) ?? (dict["sailing_delta_pct"] as? Int) ?? 5
        let heatEnabled = (dict["heatProtectionEnabled"] as? Bool) ?? (dict["heat_protection_enabled"] as? Bool) ?? true
        let heatLimit = (dict["heatLimitCelsius"] as? Double) ?? (dict["heat_limit_c"] as? Double) ?? 39.0
        return ChargeGuardConfig(
            enabled: enabled,
            limitPercent: limitPct,
            sailingDeltaPercent: sailingDelta,
            heatProtectionEnabled: heatEnabled,
            heatLimitCelsius: heatLimit,
            topUpActive: false
        )
    }
}

// MARK: - Battery Calibration Pure State Machine

public enum BatteryCalibrationPhase: String, Sendable, Codable, Equatable {
    case idle
    case dischargingToTarget
    case chargingToFull
    case holdingAtFull
    case completed
    case aborted

    public var isActive: Bool {
        switch self {
        case .dischargingToTarget, .chargingToFull, .holdingAtFull:
            return true
        case .idle, .completed, .aborted:
            return false
        }
    }
}

public enum BatteryCalibrationAbortReason: String, Sendable, Codable, Equatable {
    case userCancelled
    case acDisconnected
    case overheated
    case appRestarted
    case hardwareControlUnavailable
}

public enum BatteryCalibrationBlockReason: String, Sendable, Codable, Equatable {
    case noBattery
    case smcUnsupported
    case privilegeRequired
    case acNotConnected
    case overheated
    case alreadyRunning
}

public enum BatteryCalibrationStartEligibility: Sendable, Equatable {
    case allowed
    case blocked(BatteryCalibrationBlockReason)

    public var isAllowed: Bool {
        if case .allowed = self { return true }
        return false
    }

    public var blockReason: BatteryCalibrationBlockReason? {
        if case let .blocked(reason) = self { return reason }
        return nil
    }
}

public struct BatteryCalibrationConfig: Sendable, Codable, Equatable {
    public var targetDischargePercent: Int
    public var holdDurationSeconds: TimeInterval

    public static let `default` = BatteryCalibrationConfig(
        targetDischargePercent: 15,
        holdDurationSeconds: 3600
    )

    public init(
        targetDischargePercent: Int = 15,
        holdDurationSeconds: TimeInterval = 3600
    ) {
        self.targetDischargePercent = min(30, max(10, targetDischargePercent))
        self.holdDurationSeconds = min(7200, max(300, holdDurationSeconds))
    }
}

public struct BatteryCalibrationState: Sendable, Codable, Equatable {
    public var phase: BatteryCalibrationPhase
    public var config: BatteryCalibrationConfig
    public var originalChargeConfig: ChargeGuardConfig?
    public var startedAt: Date?
    public var holdStartedAt: Date?
    public var endedAt: Date?
    public var lastAbortReason: BatteryCalibrationAbortReason?
    public var restoreFailed: Bool

    public static let idle = BatteryCalibrationState()

    enum CodingKeys: String, CodingKey {
        case phase
        case config
        case originalChargeConfig
        case startedAt
        case holdStartedAt
        case endedAt
        case lastAbortReason
        case restoreFailed
    }

    public init(
        phase: BatteryCalibrationPhase = .idle,
        config: BatteryCalibrationConfig = .default,
        originalChargeConfig: ChargeGuardConfig? = nil,
        startedAt: Date? = nil,
        holdStartedAt: Date? = nil,
        endedAt: Date? = nil,
        lastAbortReason: BatteryCalibrationAbortReason? = nil,
        restoreFailed: Bool = false
    ) {
        self.phase = phase
        self.config = config
        self.originalChargeConfig = originalChargeConfig
        self.startedAt = startedAt
        self.holdStartedAt = holdStartedAt
        self.endedAt = endedAt
        self.lastAbortReason = lastAbortReason
        self.restoreFailed = restoreFailed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.phase = try c.decodeIfPresent(BatteryCalibrationPhase.self, forKey: .phase) ?? .idle
        self.config = try c.decodeIfPresent(BatteryCalibrationConfig.self, forKey: .config) ?? .default
        self.originalChargeConfig = try c.decodeIfPresent(ChargeGuardConfig.self, forKey: .originalChargeConfig)
        self.startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt)
        self.holdStartedAt = try c.decodeIfPresent(Date.self, forKey: .holdStartedAt)
        self.endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt)
        self.lastAbortReason = try c.decodeIfPresent(BatteryCalibrationAbortReason.self, forKey: .lastAbortReason)
        self.restoreFailed = try c.decodeIfPresent(Bool.self, forKey: .restoreFailed) ?? false
    }

    public func remainingHoldSeconds(at now: Date = Date()) -> TimeInterval {
        guard phase == .holdingAtFull, let holdStartedAt else { return 0 }
        return max(0, config.holdDurationSeconds - now.timeIntervalSince(holdStartedAt))
    }
}

public enum BatteryCalibrationCommand: Sendable, Equatable {
    case none
    case inhibitCharging
    case allowFullCharge
    case restoreChargeConfig(ChargeGuardConfig)
}

/// 캘리브레이션 순서(목표까지 방전 -> 100% 충전 -> 유지 -> 원래 제한 복귀) 순수 상태 기계.
/// 기본 꺼짐, 사용자 명시 시작, 언제든 취소, 전원 분리·과열·앱 재시작·하드웨어 실패 시 안전 정지 및 원래 제한 복귀.
public enum BatteryCalibrationMachine {
    public static func isValidTemperature(_ temperatureC: Double) -> Bool {
        temperatureC.isFinite && temperatureC > 0.0 && temperatureC < 120.0
    }

    public static func canStart(
        state: BatteryCalibrationState,
        hasBattery: Bool,
        isPluggedIn: Bool,
        temperatureC: Double,
        heatLimitCelsius: Double,
        smcCapability: PrivateAPIGuards.SMCCapability
    ) -> BatteryCalibrationStartEligibility {
        if state.phase.isActive {
            return .blocked(.alreadyRunning)
        }
        guard hasBattery else {
            return .blocked(.noBattery)
        }
        guard smcCapability.canRead else {
            return .blocked(.smcUnsupported)
        }
        guard smcCapability.canWrite else {
            return .blocked(smcCapability.requiresPrivilegedHelper ? .privilegeRequired : .smcUnsupported)
        }
        guard isPluggedIn else {
            return .blocked(.acNotConnected)
        }
        if isValidTemperature(temperatureC) && temperatureC >= heatLimitCelsius {
            return .blocked(.overheated)
        }
        return .allowed
    }

    public static func start(
        state: BatteryCalibrationState,
        currentChargeConfig: ChargeGuardConfig,
        calibrationConfig: BatteryCalibrationConfig = .default,
        percentage: Int,
        hasBattery: Bool,
        isPluggedIn: Bool,
        temperatureC: Double,
        smcCapability: PrivateAPIGuards.SMCCapability,
        at now: Date = Date()
    ) -> (state: BatteryCalibrationState, command: BatteryCalibrationCommand, eligibility: BatteryCalibrationStartEligibility) {
        let eligibility = canStart(
            state: state,
            hasBattery: hasBattery,
            isPluggedIn: isPluggedIn,
            temperatureC: temperatureC,
            heatLimitCelsius: currentChargeConfig.heatLimitCelsius,
            smcCapability: smcCapability
        )
        guard eligibility.isAllowed else {
            return (state, .none, eligibility)
        }

        let cleanConfig = BatteryCalibrationConfig(
            targetDischargePercent: calibrationConfig.targetDischargePercent,
            holdDurationSeconds: calibrationConfig.holdDurationSeconds
        )
        let savedOriginal = ChargeGuardConfig(
            enabled: currentChargeConfig.enabled,
            limitPercent: currentChargeConfig.limitPercent,
            sailingDeltaPercent: currentChargeConfig.sailingDeltaPercent,
            heatProtectionEnabled: currentChargeConfig.heatProtectionEnabled,
            heatLimitCelsius: currentChargeConfig.heatLimitCelsius,
            topUpActive: false
        )

        if percentage <= cleanConfig.targetDischargePercent {
            let next = BatteryCalibrationState(
                phase: .chargingToFull,
                config: cleanConfig,
                originalChargeConfig: savedOriginal,
                startedAt: now,
                holdStartedAt: nil,
                endedAt: nil,
                lastAbortReason: nil
            )
            return (next, .allowFullCharge, .allowed)
        }

        let next = BatteryCalibrationState(
            phase: .dischargingToTarget,
            config: cleanConfig,
            originalChargeConfig: savedOriginal,
            startedAt: now,
            holdStartedAt: nil,
            endedAt: nil,
            lastAbortReason: nil
        )
        return (next, .inhibitCharging, .allowed)
    }

    public static func tick(
        state: BatteryCalibrationState,
        percentage: Int,
        isPluggedIn: Bool,
        temperatureC: Double,
        smcCapability: PrivateAPIGuards.SMCCapability,
        smcWriteSucceeded: Bool = true,
        at now: Date = Date()
    ) -> (state: BatteryCalibrationState, command: BatteryCalibrationCommand) {
        guard state.phase.isActive else {
            return (state, .none)
        }

        let original = state.originalChargeConfig ?? ChargeGuardConfig()

        // 1. 전원 분리 시 안전 중단 및 원래 제한 복귀
        guard isPluggedIn else {
            return abort(state: state, reason: .acDisconnected, original: original, at: now)
        }

        // 2. 하드웨어 제어 불가 또는 SMC 쓰기 실패 시 안전 중단
        guard smcCapability.canWrite && smcWriteSucceeded else {
            return abort(state: state, reason: .hardwareControlUnavailable, original: original, at: now)
        }

        // 3. 과열 시 안전 중단 (유효 온도 센서가 있을 때만 판정)
        if original.heatProtectionEnabled,
           isValidTemperature(temperatureC),
           temperatureC >= original.heatLimitCelsius {
            return abort(state: state, reason: .overheated, original: original, at: now)
        }

        switch state.phase {
        case .dischargingToTarget:
            if percentage <= state.config.targetDischargePercent {
                var next = state
                next.phase = .chargingToFull
                return (next, .allowFullCharge)
            }
            return (state, .inhibitCharging)

        case .chargingToFull:
            if percentage >= 100 {
                var next = state
                next.phase = .holdingAtFull
                next.holdStartedAt = now
                return (next, .allowFullCharge)
            }
            return (state, .allowFullCharge)

        case .holdingAtFull:
            let holdStart = state.holdStartedAt ?? now
            if now.timeIntervalSince(holdStart) >= state.config.holdDurationSeconds {
                var next = state
                next.phase = .completed
                next.endedAt = now
                next.lastAbortReason = nil
                return (next, .restoreChargeConfig(original))
            }
            var next = state
            if next.holdStartedAt == nil {
                next.holdStartedAt = holdStart
            }
            return (next, .allowFullCharge)

        case .idle, .completed, .aborted:
            return (state, .none)
        }
    }

    public static func cancel(
        state: BatteryCalibrationState,
        at now: Date = Date()
    ) -> (state: BatteryCalibrationState, command: BatteryCalibrationCommand) {
        guard state.phase.isActive else {
            return (state, .none)
        }
        let original = state.originalChargeConfig ?? ChargeGuardConfig()
        return abort(state: state, reason: .userCancelled, original: original, at: now)
    }

    /// 앱 재시작 시 이전 실행에서 진행 중이던 캘리브레이션이 있으면 안전하게 멈추고 원래 제한을 복귀시킨다.
    public static func recoverOnAppRestart(
        persisted: BatteryCalibrationState?,
        at now: Date = Date()
    ) -> (state: BatteryCalibrationState, restoreConfig: ChargeGuardConfig?) {
        guard let persisted, persisted.phase.isActive else {
            return (.idle, nil)
        }
        let original = persisted.originalChargeConfig ?? ChargeGuardConfig()
        let next = BatteryCalibrationState(
            phase: .aborted,
            config: persisted.config,
            originalChargeConfig: original,
            startedAt: persisted.startedAt,
            holdStartedAt: persisted.holdStartedAt,
            endedAt: now,
            lastAbortReason: .appRestarted
        )
        return (next, original)
    }

    private static func abort(
        state: BatteryCalibrationState,
        reason: BatteryCalibrationAbortReason,
        original: ChargeGuardConfig,
        at now: Date
    ) -> (state: BatteryCalibrationState, command: BatteryCalibrationCommand) {
        let next = BatteryCalibrationState(
            phase: .aborted,
            config: state.config,
            originalChargeConfig: original,
            startedAt: state.startedAt,
            holdStartedAt: state.holdStartedAt,
            endedAt: now,
            lastAbortReason: reason
        )
        return (next, .restoreChargeConfig(original))
    }
}

// MARK: - View-Independent Calibration Coordinator

public struct BatteryCalibrationTelemetry: Sendable, Equatable {
    public var percentage: Int
    public var hasBattery: Bool
    public var isPluggedIn: Bool
    public var temperatureC: Double
    public var smcCapability: PrivateAPIGuards.SMCCapability

    public init(
        percentage: Int,
        hasBattery: Bool,
        isPluggedIn: Bool,
        temperatureC: Double,
        smcCapability: PrivateAPIGuards.SMCCapability
    ) {
        self.percentage = percentage
        self.hasBattery = hasBattery
        self.isPluggedIn = isPluggedIn
        self.temperatureC = temperatureC
        self.smcCapability = smcCapability
    }
}

/// 화면(PowerStudioView)이 닫혀 있어도 캘리브레이션 진행을 유지하고,
/// suspend / teardown / cancel 시 진행 중인 보정을 안전 중단해 원래 제한 복귀 명령을 정확히 한 번 보내는 조정기.
public final class BatteryCalibrationCoordinator: @unchecked Sendable {
    private let lock = NSLock()
    private var state: BatteryCalibrationState = .idle
    private var pollTimer: DispatchSourceTimer?
    private let pollInterval: TimeInterval
    private let queue: DispatchQueue

    private let telemetryProvider: @Sendable () -> BatteryCalibrationTelemetry
    private let commandExecutor: @Sendable (BatteryCalibrationCommand, PrivateAPIGuards.SMCCapability) -> Bool
    private let onStateChange: @Sendable (BatteryCalibrationState) -> Void
    private let onRestoreConfig: @Sendable (ChargeGuardConfig) -> Void

    public init(
        pollInterval: TimeInterval = 5.0,
        queue: DispatchQueue = DispatchQueue(label: "app.ezbuilder.modiv.power.calibration", qos: .utility),
        telemetryProvider: @escaping @Sendable () -> BatteryCalibrationTelemetry,
        commandExecutor: @escaping @Sendable (BatteryCalibrationCommand, PrivateAPIGuards.SMCCapability) -> Bool,
        onStateChange: @escaping @Sendable (BatteryCalibrationState) -> Void = { _ in },
        onRestoreConfig: @escaping @Sendable (ChargeGuardConfig) -> Void = { _ in }
    ) {
        self.pollInterval = max(0.02, pollInterval)
        self.queue = queue
        self.telemetryProvider = telemetryProvider
        self.commandExecutor = commandExecutor
        self.onStateChange = onStateChange
        self.onRestoreConfig = onRestoreConfig
    }

    deinit {
        lock.lock()
        stopTimerLocked()
        lock.unlock()
    }

    public func currentState() -> BatteryCalibrationState {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    public func isTimerRunning() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return pollTimer != nil
    }

    public func setState(_ newState: BatteryCalibrationState) {
        lock.lock()
        state = newState
        if !newState.phase.isActive {
            stopTimerLocked()
        }
        lock.unlock()
    }

    @discardableResult
    public func start(
        currentChargeConfig: ChargeGuardConfig,
        calibrationConfig: BatteryCalibrationConfig? = nil,
        telemetry: BatteryCalibrationTelemetry? = nil,
        at now: Date = Date()
    ) -> BatteryCalibrationStartEligibility {
        let sample = telemetry ?? telemetryProvider()

        lock.lock()
        let result = BatteryCalibrationMachine.start(
            state: state,
            currentChargeConfig: currentChargeConfig,
            calibrationConfig: calibrationConfig ?? state.config,
            percentage: sample.percentage,
            hasBattery: sample.hasBattery,
            isPluggedIn: sample.isPluggedIn,
            temperatureC: sample.temperatureC,
            smcCapability: sample.smcCapability,
            at: now
        )
        guard result.eligibility.isAllowed else {
            lock.unlock()
            return result.eligibility
        }
        state = result.state
        lock.unlock()

        onStateChange(result.state)

        let ok = commandExecutor(result.command, sample.smcCapability)
        if !ok {
            lock.lock()
            let aborted = BatteryCalibrationMachine.tick(
                state: state,
                percentage: sample.percentage,
                isPluggedIn: sample.isPluggedIn,
                temperatureC: sample.temperatureC,
                smcCapability: sample.smcCapability,
                smcWriteSucceeded: false,
                at: now
            )
            stopTimerLocked()
            state = aborted.state
            lock.unlock()

            if case let .restoreChargeConfig(orig) = aborted.command {
                let restoreOK = commandExecutor(.restoreChargeConfig(orig), sample.smcCapability)
                lock.lock()
                if !restoreOK {
                    state.restoreFailed = true
                }
                let finalState = state
                lock.unlock()
                onStateChange(finalState)
                onRestoreConfig(orig)
            } else {
                onStateChange(aborted.state)
            }
            return .allowed
        }

        lock.lock()
        if state.phase.isActive {
            startTimerLocked()
        }
        lock.unlock()
        return .allowed
    }

    @discardableResult
    public func tick(
        telemetry: BatteryCalibrationTelemetry? = nil,
        at now: Date = Date()
    ) -> BatteryCalibrationState {
        lock.lock()
        guard state.phase.isActive else {
            stopTimerLocked()
            let current = state
            lock.unlock()
            return current
        }
        lock.unlock()

        let sample = telemetry ?? telemetryProvider()

        lock.lock()
        guard state.phase.isActive else {
            stopTimerLocked()
            let current = state
            lock.unlock()
            return current
        }
        let step = BatteryCalibrationMachine.tick(
            state: state,
            percentage: sample.percentage,
            isPluggedIn: sample.isPluggedIn,
            temperatureC: sample.temperatureC,
            smcCapability: sample.smcCapability,
            at: now
        )
        state = step.state
        if !step.state.phase.isActive {
            stopTimerLocked()
        }
        lock.unlock()

        switch step.command {
        case .none:
            onStateChange(step.state)
            return step.state

        case .inhibitCharging, .allowFullCharge:
            onStateChange(step.state)
            let ok = commandExecutor(step.command, sample.smcCapability)
            if !ok {
                lock.lock()
                let failed = BatteryCalibrationMachine.tick(
                    state: state,
                    percentage: sample.percentage,
                    isPluggedIn: sample.isPluggedIn,
                    temperatureC: sample.temperatureC,
                    smcCapability: sample.smcCapability,
                    smcWriteSucceeded: false,
                    at: now
                )
                stopTimerLocked()
                state = failed.state
                lock.unlock()

                if case let .restoreChargeConfig(orig) = failed.command {
                    let restoreOK = commandExecutor(.restoreChargeConfig(orig), sample.smcCapability)
                    lock.lock()
                    if !restoreOK {
                        state.restoreFailed = true
                    }
                    let finalState = state
                    lock.unlock()
                    onStateChange(finalState)
                    onRestoreConfig(orig)
                    return finalState
                }
                onStateChange(failed.state)
                return failed.state
            }
            return step.state

        case let .restoreChargeConfig(orig):
            let restoreOK = commandExecutor(.restoreChargeConfig(orig), sample.smcCapability)
            lock.lock()
            if !restoreOK {
                state.restoreFailed = true
                state.phase = .aborted
                state.lastAbortReason = .hardwareControlUnavailable
            }
            let finalState = state
            lock.unlock()
            onStateChange(finalState)
            onRestoreConfig(orig)
            return finalState
        }
    }

    @discardableResult
    public func cancel(
        telemetry: BatteryCalibrationTelemetry? = nil,
        at now: Date = Date()
    ) -> Bool {
        abortActiveAndRestore(telemetry: telemetry, at: now)
    }

    /// 모듈 suspend 시 타이머를 멈추고 진행 중인 캘리브레이션이 있으면 안전 중단·복귀 명령 1회 전송·상태 저장.
    @discardableResult
    public func suspend(
        telemetry: BatteryCalibrationTelemetry? = nil,
        at now: Date = Date()
    ) -> Bool {
        abortActiveAndRestore(telemetry: telemetry, at: now)
    }

    /// 모듈 teardown 시 타이머를 멈추고 진행 중인 캘리브레이션이 있으면 안전 중단·복귀 명령 1회 전송·상태 저장.
    @discardableResult
    public func teardown(
        telemetry: BatteryCalibrationTelemetry? = nil,
        at now: Date = Date()
    ) -> Bool {
        abortActiveAndRestore(telemetry: telemetry, at: now)
    }

    private func abortActiveAndRestore(
        telemetry: BatteryCalibrationTelemetry?,
        at now: Date
    ) -> Bool {
        lock.lock()
        stopTimerLocked()
        guard state.phase.isActive else {
            lock.unlock()
            return true
        }
        let result = BatteryCalibrationMachine.cancel(state: state, at: now)
        state = result.state
        lock.unlock()

        guard case let .restoreChargeConfig(orig) = result.command else {
            onStateChange(result.state)
            return true
        }

        let sample = telemetry ?? telemetryProvider()
        let restoreOK = commandExecutor(.restoreChargeConfig(orig), sample.smcCapability)

        lock.lock()
        if !restoreOK {
            state.restoreFailed = true
            state.lastAbortReason = .hardwareControlUnavailable
        }
        let finalState = state
        lock.unlock()

        onStateChange(finalState)
        onRestoreConfig(orig)
        return restoreOK
    }

    private func startTimerLocked() {
        stopTimerLocked()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let intervalMs = max(20, Int(pollInterval * 1000.0))
        timer.schedule(
            deadline: .now() + .milliseconds(intervalMs),
            repeating: .milliseconds(intervalMs),
            leeway: .milliseconds(min(200, intervalMs / 2))
        )
        timer.setEventHandler { [weak self] in
            _ = self?.tick()
        }
        pollTimer = timer
        timer.resume()
    }

    private func stopTimerLocked() {
        pollTimer?.setEventHandler {}
        pollTimer?.cancel()
        pollTimer = nil
    }
}

// MARK: - Scheduled Calibration State Machine (Round 78)

/// 주기적 배터리 예약 보정 설정.
/// 기본 꺼짐(enabled = false), 기본 주기 30일.
public struct ScheduledCalibrationConfig: Sendable, Codable, Equatable {
    public var enabled: Bool
    public var intervalDays: Int
    public var nextRunAt: Date?
    public var lastRunAt: Date?

    public static let defaultIntervalDays = 30
    public static let minIntervalDays = 7
    public static let maxIntervalDays = 180

    public init(
        enabled: Bool = false,
        intervalDays: Int = ScheduledCalibrationConfig.defaultIntervalDays,
        nextRunAt: Date? = nil,
        lastRunAt: Date? = nil
    ) {
        self.enabled = enabled
        self.intervalDays = min(Self.maxIntervalDays, max(Self.minIntervalDays, intervalDays))
        self.nextRunAt = nextRunAt
        self.lastRunAt = lastRunAt
    }

    public static func computeNextRunDate(from reference: Date, intervalDays: Int) -> Date {
        let clamped = min(maxIntervalDays, max(minIntervalDays, intervalDays))
        return reference.addingTimeInterval(TimeInterval(clamped * 86_400))
    }

    public mutating func ensureNextRunDate(from now: Date = Date()) {
        guard enabled else { return }
        if nextRunAt == nil {
            nextRunAt = Self.computeNextRunDate(from: now, intervalDays: intervalDays)
        }
    }
}

public enum ScheduledCalibrationDecision: Sendable, Equatable {
    case disabled
    case unsupported
    case notDue(nextRunAt: Date)
    case waitingForAC
    case blocked(BatteryCalibrationBlockReason)
    case shouldStart(nextScheduledAfter: Date)
}

/// 예약 보정 실행 시점을 판정하는 순수 상태 기계.
/// 전원(AC) 연결 상태 및 SMC 쓰기 가능 환경에서만 기존 보정 상태머신을 시작한다.
public enum ScheduledCalibrationMachine {
    public static func evaluate(
        schedule: ScheduledCalibrationConfig,
        calibrationState: BatteryCalibrationState,
        hasBattery: Bool,
        isPluggedIn: Bool,
        temperatureC: Double,
        heatLimitCelsius: Double,
        smcCapability: PrivateAPIGuards.SMCCapability,
        at now: Date = Date()
    ) -> ScheduledCalibrationDecision {
        guard schedule.enabled else { return .disabled }
        guard hasBattery && smcCapability.canRead && smcCapability.canWrite else {
            return .unsupported
        }
        if calibrationState.phase.isActive {
            return .blocked(.alreadyRunning)
        }
        guard let nextRun = schedule.nextRunAt else {
            let scheduled = ScheduledCalibrationConfig.computeNextRunDate(
                from: now,
                intervalDays: schedule.intervalDays
            )
            return .notDue(nextRunAt: scheduled)
        }
        guard now >= nextRun else {
            return .notDue(nextRunAt: nextRun)
        }
        guard isPluggedIn else {
            return .waitingForAC
        }
        let eligibility = BatteryCalibrationMachine.canStart(
            state: calibrationState,
            hasBattery: hasBattery,
            isPluggedIn: isPluggedIn,
            temperatureC: temperatureC,
            heatLimitCelsius: heatLimitCelsius,
            smcCapability: smcCapability
        )
        guard eligibility.isAllowed else {
            return .blocked(eligibility.blockReason ?? .smcUnsupported)
        }
        let nextAfter = ScheduledCalibrationConfig.computeNextRunDate(
            from: now,
            intervalDays: schedule.intervalDays
        )
        return .shouldStart(nextScheduledAfter: nextAfter)
    }
}

// MARK: - Auto Discharge Above Charge Limit State Machine (Round 78)

public enum AutoDischargePhase: String, Sendable, Codable, Equatable {
    case idle
    case discharging
    case restored
}

public enum AutoDischargeStopReason: String, Sendable, Codable, Equatable {
    case disabled
    case reachedLimit
    case acDisconnected
    case overheated
    case appTerminating
    case hardwareUnsupported
    case calibrationActive
    case topUpActive
    case writeFailed
}

/// 한도 초과 시 자동 방전 설정. 기본 꺼짐(enabled = false).
public struct AutoDischargeConfig: Sendable, Codable, Equatable {
    public var enabled: Bool

    public init(enabled: Bool = false) {
        self.enabled = enabled
    }
}

public struct AutoDischargeState: Sendable, Codable, Equatable {
    public var phase: AutoDischargePhase
    public var lastStopReason: AutoDischargeStopReason?
    public var targetLimitPercent: Int?
    public var updatedAt: Date?

    public static let idle = AutoDischargeState()

    public init(
        phase: AutoDischargePhase = .idle,
        lastStopReason: AutoDischargeStopReason? = nil,
        targetLimitPercent: Int? = nil,
        updatedAt: Date? = nil
    ) {
        self.phase = phase
        self.lastStopReason = lastStopReason
        self.targetLimitPercent = targetLimitPercent
        self.updatedAt = updatedAt
    }

    public var isDischarging: Bool {
        phase == .discharging
    }
}

public enum AutoDischargeCommand: Sendable, Equatable {
    case none
    /// 방전 유도 (기존 검증된 SMC CH0B 키로 충전 차단: 0x02)
    case inhibitCharging
    /// 충전 상태 안전 원복 (기존 검증된 SMC CH0B 키로 충전 허용: 0x00)
    case restoreCharging
}

/// 잔량이 설정 한도보다 높을 때 한도까지 자동 방전(충전 차단)하고,
/// 과열·어댑터 분리·앱 종료·한도 도달·하드웨어 미지원 시 충전 상태를 안전하게 원복하는 순수 상태 기계.
public enum AutoDischargeMachine {
    public static func evaluate(
        state: AutoDischargeState,
        autoDischargeEnabled: Bool,
        chargeConfig: ChargeGuardConfig,
        calibrationActive: Bool,
        percentage: Int,
        hasBattery: Bool,
        isPluggedIn: Bool,
        temperatureC: Double,
        smcCapability: PrivateAPIGuards.SMCCapability,
        smcWriteSucceeded: Bool = true,
        at now: Date = Date()
    ) -> (state: AutoDischargeState, command: AutoDischargeCommand) {
        let wasActive = state.isDischarging

        func stop(_ reason: AutoDischargeStopReason) -> (AutoDischargeState, AutoDischargeCommand) {
            let next = AutoDischargeState(
                phase: wasActive ? .restored : .idle,
                lastStopReason: reason,
                targetLimitPercent: chargeConfig.limitPercent,
                updatedAt: now
            )
            return (next, wasActive ? .restoreCharging : .none)
        }

        // 1. 배터리 없음 또는 SMC 미지원/쓰기 불가 시 안전 비활성화
        guard hasBattery && smcCapability.canRead && smcCapability.canWrite else {
            return stop(.hardwareUnsupported)
        }

        // 2. SMC 쓰기 실패 시 안전 원복
        guard smcWriteSucceeded else {
            return stop(.writeFailed)
        }

        // 3. 자동 방전 꺼짐 또는 충전 상한 가드 꺼짐
        guard autoDischargeEnabled && chargeConfig.enabled else {
            return stop(.disabled)
        }

        // 4. 캘리브레이션 또는 Top Up 진행 중에는 자동 방전을 양보하고 원복
        if calibrationActive {
            return stop(.calibrationActive)
        }
        if chargeConfig.topUpActive {
            return stop(.topUpActive)
        }

        // 5. 어댑터 분리 시 안전 원복
        guard isPluggedIn else {
            return stop(.acDisconnected)
        }

        // 6. 과열 시 안전 원복 (유효 온도 센서가 있을 때만 판정)
        if chargeConfig.heatProtectionEnabled,
           BatteryCalibrationMachine.isValidTemperature(temperatureC),
           temperatureC >= chargeConfig.heatLimitCelsius {
            return stop(.overheated)
        }

        // 7. 한도 초과 시 방전 유도, 한도 이하 도달 시 원복
        if percentage > chargeConfig.limitPercent {
            let next = AutoDischargeState(
                phase: .discharging,
                lastStopReason: nil,
                targetLimitPercent: chargeConfig.limitPercent,
                updatedAt: now
            )
            return (next, .inhibitCharging)
        }

        return stop(.reachedLimit)
    }

    /// 앱 종료(teardown/willTerminate) 시 진행 중인 자동 방전을 종료하고 충전 원복 명령을 반환한다.
    public static func restoreOnTerminate(
        state: AutoDischargeState,
        at now: Date = Date()
    ) -> (state: AutoDischargeState, command: AutoDischargeCommand) {
        guard state.isDischarging else {
            return (state, .none)
        }
        let next = AutoDischargeState(
            phase: .restored,
            lastStopReason: .appTerminating,
            targetLimitPercent: state.targetLimitPercent,
            updatedAt: now
        )
        return (next, .restoreCharging)
    }
}
