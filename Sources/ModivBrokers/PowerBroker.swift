import AppKit
import Darwin
import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

public enum ChargeGuardMode: String, Sendable, Codable, CaseIterable {
    case normal
    case limiting
    case sailing
    case heatPaused
    case topUp
    case discharging
}

public struct ChargeGuardConfig: Sendable, Codable, Equatable {
    public var enabled: Bool
    public var limitPercent: Int
    public var sailingDeltaPercent: Int
    public var heatProtectionEnabled: Bool
    public var heatLimitCelsius: Double
    public var topUpActive: Bool

    public init(
        enabled: Bool = false,
        limitPercent: Int = 80,
        sailingDeltaPercent: Int = 5,
        heatProtectionEnabled: Bool = true,
        heatLimitCelsius: Double = 39.0,
        topUpActive: Bool = false
    ) {
        self.enabled = enabled
        self.limitPercent = min(100, max(50, limitPercent))
        self.sailingDeltaPercent = min(15, max(2, sailingDeltaPercent))
        self.heatProtectionEnabled = heatProtectionEnabled
        self.heatLimitCelsius = min(46.0, max(32.0, heatLimitCelsius))
        self.topUpActive = topUpActive
    }
}

public struct ChargeGuardEvaluation: Sendable, Codable, Equatable {
    public let mode: ChargeGuardMode
    public let controlStatus: ChargeGuardControlStatus
    public let hardwareWriteSupported: Bool
    public let smcApplied: Bool
    public let shouldInhibitCharging: Bool
    public let shouldAlertLimitReached: Bool
    public let sailingFloorPercent: Int
    public let temperatureSensorAvailable: Bool
    public let statusMessageKo: String
    public let statusMessageEn: String

    /// 하드웨어 SMC 쓰기가 실제로 성공하여 충전을 억제 중인 경우에만 true.
    public var isHardwareLimitingActive: Bool {
        controlStatus == .applied && shouldInhibitCharging
    }

    public init(
        mode: ChargeGuardMode = .normal,
        controlStatus: ChargeGuardControlStatus = .unsupported,
        hardwareWriteSupported: Bool = false,
        smcApplied: Bool = false,
        shouldInhibitCharging: Bool = false,
        shouldAlertLimitReached: Bool = false,
        sailingFloorPercent: Int = 75,
        temperatureSensorAvailable: Bool = true,
        statusMessageKo: String = "표준 충전 모드",
        statusMessageEn: String = "Standard Charging"
    ) {
        self.mode = mode
        self.controlStatus = controlStatus
        self.hardwareWriteSupported = hardwareWriteSupported
        self.smcApplied = smcApplied
        self.shouldInhibitCharging = shouldInhibitCharging
        self.shouldAlertLimitReached = shouldAlertLimitReached
        self.sailingFloorPercent = sailingFloorPercent
        self.temperatureSensorAvailable = temperatureSensorAvailable
        self.statusMessageKo = statusMessageKo
        self.statusMessageEn = statusMessageEn
    }
}

public struct PowerFlowMetrics: Sendable, Codable, Equatable {
    public let adapterInputWatts: Double
    public let systemLoadWatts: Double
    public let batteryNetWatts: Double
    public let isAdapterPoweringSystem: Bool
    public let isBatteryCharging: Bool
    public let isBatteryDischarging: Bool

    public init(
        adapterInputWatts: Double = 0,
        systemLoadWatts: Double = 0,
        batteryNetWatts: Double = 0,
        isAdapterPoweringSystem: Bool = false,
        isBatteryCharging: Bool = false,
        isBatteryDischarging: Bool = false
    ) {
        self.adapterInputWatts = adapterInputWatts
        self.systemLoadWatts = systemLoadWatts
        self.batteryNetWatts = batteryNetWatts
        self.isAdapterPoweringSystem = isAdapterPoweringSystem
        self.isBatteryCharging = isBatteryCharging
        self.isBatteryDischarging = isBatteryDischarging
    }
}

public enum KeepAwakeTriggerKind: String, Sendable, Codable, CaseIterable, Identifiable {
    case appRunning
    case onACPower
    case batteryAbove
    case externalDisplayConnected

    public var id: String { rawValue }
}

public struct KeepAwakeTriggerRule: Identifiable, Sendable, Codable, Equatable {
    public let id: UUID
    public var name: String
    public var kind: KeepAwakeTriggerKind
    public var enabled: Bool
    public var targetAppBundleID: String
    public var minBatteryPercent: Int
    public var allowDisplaySleep: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        kind: KeepAwakeTriggerKind,
        enabled: Bool = true,
        targetAppBundleID: String = "",
        minBatteryPercent: Int = 30,
        allowDisplaySleep: Bool = false
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.enabled = enabled
        self.targetAppBundleID = targetAppBundleID
        self.minBatteryPercent = min(100, max(5, minBatteryPercent))
        self.allowDisplaySleep = allowDisplaySleep
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, enabled, targetAppBundleID, minBatteryPercent, allowDisplaySleep
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.kind = try c.decode(KeepAwakeTriggerKind.self, forKey: .kind)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.targetAppBundleID = try c.decodeIfPresent(String.self, forKey: .targetAppBundleID) ?? ""
        let rawMin = try c.decodeIfPresent(Int.self, forKey: .minBatteryPercent) ?? 30
        self.minBatteryPercent = min(100, max(5, rawMin))
        self.allowDisplaySleep = try c.decodeIfPresent(Bool.self, forKey: .allowDisplaySleep) ?? false
    }
}

public struct TriggerEvaluationContext: Sendable, Equatable {
    public let runningBundleIDs: Set<String>
    public let isPluggedIn: Bool
    public let batteryPercent: Int
    public let externalDisplayCount: Int

    public init(
        runningBundleIDs: Set<String>,
        isPluggedIn: Bool,
        batteryPercent: Int,
        externalDisplayCount: Int
    ) {
        self.runningBundleIDs = runningBundleIDs
        self.isPluggedIn = isPluggedIn
        self.batteryPercent = batteryPercent
        self.externalDisplayCount = externalDisplayCount
    }
}

public struct DriveAliveStatus: Sendable, Codable, Equatable {
    public var enabled: Bool
    public var volumePaths: [String]
    public var intervalSeconds: Int
    public var lastPingAt: Date?
    public var totalPings: Int

    public init(
        enabled: Bool = false,
        volumePaths: [String] = [],
        intervalSeconds: Int = 240,
        lastPingAt: Date? = nil,
        totalPings: Int = 0
    ) {
        self.enabled = enabled
        self.volumePaths = volumePaths
        self.intervalSeconds = max(30, intervalSeconds)
        self.lastPingAt = lastPingAt
        self.totalPings = totalPings
    }
}

public struct PowerSnapshot: Sendable {
    public let hasBattery: Bool
    public let percentage: Int
    public let isCharging: Bool
    public let isPluggedIn: Bool
    public let cycleCount: Int
    public let healthPercent: Int
    public let temperatureC: Double
    public let timeRemainingMinutes: Int
    public let keepAwakeActive: Bool
    public let designCapacityMah: Int
    public let maxCapacityMah: Int
    public let currentCapacityMah: Int
    public let voltageMv: Int
    public let amperageMa: Int
    public let wattageW: Double
    public let adapterWatts: Int
    public let awakeRemainingMinutes: Int
    public let allowDisplaySleepOnly: Bool
    public let isLowPowerModeEnabled: Bool
    public let powerFlow: PowerFlowMetrics
    public let chargeGuard: ChargeGuardEvaluation
    public let smcCapability: PrivateAPIGuards.SMCCapability
    public let activeTriggerNames: [String]
    public let powerHistoryWatts: [Double]
    public let tempHistoryC: [Double]
    public let driveAlive: DriveAliveStatus

    public static func previewFixture(
        controlStatus: ChargeGuardControlStatus = .privilegeRequired
    ) -> PowerSnapshot {
        let canWrite = (controlStatus == .applied || controlStatus == .ready || controlStatus == .failed)
        let cap = PrivateAPIGuards.SMCCapability(
            canRead: controlStatus != .unsupported,
            canWrite: canWrite,
            requiresPrivilegedHelper: controlStatus == .privilegeRequired,
            fallbackReason: "fixture"
        )
        let eval = ChargeGuardEvaluation(
            mode: controlStatus == .applied ? .limiting : .normal,
            controlStatus: controlStatus,
            smcApplied: controlStatus == .applied,
            shouldInhibitCharging: controlStatus == .applied,
            temperatureSensorAvailable: true,
            statusMessageKo: "",
            statusMessageEn: ""
        )
        let flow = PowerFlowMetrics(
            adapterInputWatts: 34.2,
            systemLoadWatts: 18.6,
            batteryNetWatts: controlStatus == .applied ? 0.0 : 15.6,
            isAdapterPoweringSystem: true,
            isBatteryCharging: controlStatus != .applied,
            isBatteryDischarging: false
        )
        return PowerSnapshot(
            hasBattery: true,
            percentage: 82,
            isCharging: controlStatus != .applied,
            isPluggedIn: true,
            cycleCount: 142,
            healthPercent: 94,
            temperatureC: 33.4,
            timeRemainingMinutes: 0,
            keepAwakeActive: false,
            designCapacityMah: 6075,
            maxCapacityMah: 5710,
            currentCapacityMah: 4682,
            voltageMv: 12_480,
            amperageMa: controlStatus == .applied ? 0 : 1250,
            wattageW: 18.6,
            adapterWatts: 96,
            awakeRemainingMinutes: 0,
            allowDisplaySleepOnly: false,
            isLowPowerModeEnabled: false,
            powerFlow: flow,
            chargeGuard: eval,
            smcCapability: cap,
            activeTriggerNames: [],
            powerHistoryWatts: [14.2, 16.8, 22.1, 19.4, 17.9, 18.6],
            tempHistoryC: [31.0, 31.8, 32.5, 33.1, 33.2, 33.4],
            driveAlive: DriveAliveStatus(enabled: false, volumePaths: [], lastPingAt: Date(timeIntervalSince1970: 0), totalPings: 0)
        )
    }

    public func toDictionary() -> [String: Any] {
        [
            "has_battery": hasBattery,
            "percentage": percentage,
            "is_charging": isCharging,
            "is_plugged_in": isPluggedIn,
            "cycle_count": cycleCount,
            "health_percent": healthPercent,
            "temperature_c": (temperatureC * 10).rounded() / 10,
            "time_remaining_minutes": timeRemainingMinutes,
            "keep_awake_active": keepAwakeActive,
            "design_capacity_mah": designCapacityMah,
            "max_capacity_mah": maxCapacityMah,
            "current_capacity_mah": currentCapacityMah,
            "voltage_mv": voltageMv,
            "amperage_ma": amperageMa,
            "wattage_w": (wattageW * 10).rounded() / 10,
            "adapter_watts": adapterWatts,
            "awake_remaining_minutes": awakeRemainingMinutes,
            "allow_display_sleep_only": allowDisplaySleepOnly,
            "low_power_mode": isLowPowerModeEnabled,
            "adapter_input_w": (powerFlow.adapterInputWatts * 10).rounded() / 10,
            "system_load_w": (powerFlow.systemLoadWatts * 10).rounded() / 10,
            "battery_net_w": (powerFlow.batteryNetWatts * 10).rounded() / 10,
            "charge_guard_mode": chargeGuard.mode.rawValue,
            "smc_can_write": smcCapability.canWrite,
            "active_triggers": activeTriggerNames
        ]
    }
}

/// AlDente Pro + Amphetamine급 배터리 보호·전력 흐름·조건부 잠자기 방지·Drive Alive 브로커.
/// AppleSmartBattery 정밀 텔레메트리와 PrivateAPIGuards SMC 안전 폴백을 제공한다.
public final class PowerBroker: @unchecked Sendable {
    public static let shared = PowerBroker()
    public static let ringCapacity: Int = 60

    private let lock = NSLock()
    private let privateGuards: PrivateAPIGuards

    // Keep Awake assertion state
    private var displayAssertionID: IOPMAssertionID = 0
    private var systemAssertionID: IOPMAssertionID = 0
    private var manualAwakeActive = false
    private var triggerAwakeActive = false
    private var allowDisplaySleepOnly = false
    private var awakeUntil: Date?
    private var timerWorkItem: DispatchWorkItem?

    // Charge Guard & Sailing / Heat hysteresis state
    public static let heatHysteresisCelsius: Double = 2.0
    private var chargeConfig = ChargeGuardConfig()
    private var isSailingHold = false
    private var isHeatPausedHold = false
    private var autoDischargeConfig = AutoDischargeConfig()
    private var autoDischargeState = AutoDischargeState.idle
    private var calibrationActiveFlag = false

    // Conditional Trigger Rules & Workspace Observer
    private var triggerRules: [KeepAwakeTriggerRule] = []
    private var activeTriggerNames: [String] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    // Drive Alive state
    private var driveAliveStatus = DriveAliveStatus()
    private var driveAliveTimer: DispatchSourceTimer?
    private let driveAliveQueue = DispatchQueue(label: "app.ezbuilder.modiv.drivealive", qos: .utility)

    // 60-sample power/temp histories
    private var powerRing: [Double] = []
    private var tempRing: [Double] = []

    // High-energy app activity sampler (visibility-gated by PowerStudioView)
    private let highEnergySampler = HighEnergyAppSampler()

    /// 사용자가 잠자기 방지를 켜거나 끌 때 호출되는 영속 저장 콜백(앱 종료 teardown 시에는 호출하지 않음).
    public var onPersistKeepAwake: (@Sendable (_ enabled: Bool, _ untilEpoch: Int, _ allowDisplaySleep: Bool) -> Void)?

    public init(privateGuards: PrivateAPIGuards = .shared) {
        self.privateGuards = privateGuards
    }

    deinit {
        stopWorkspaceObservers()
        stopDriveAliveTimer()
        disableKeepAwake()
    }

    public func isKeepAwakeActive() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return manualAwakeActive || triggerAwakeActive
    }

    public func currentChargeGuardConfig() -> ChargeGuardConfig {
        lock.lock()
        defer { lock.unlock() }
        return chargeConfig
    }

    public func currentTriggerRules() -> [KeepAwakeTriggerRule] {
        lock.lock()
        defer { lock.unlock() }
        return triggerRules
    }

    public func currentDriveAliveStatus() -> DriveAliveStatus {
        lock.lock()
        defer { lock.unlock() }
        return driveAliveStatus
    }

    /// Charge Guard 설정을 갱신하고 SMC 쓰기 가능 환경에서는 즉시 반영(비특권 시 안전 폴백)한다.
    @discardableResult
    public func updateChargeGuardConfig(_ config: ChargeGuardConfig) -> ChargeGuardEvaluation {
        lock.lock()
        chargeConfig = ChargeGuardConfig(
            enabled: config.enabled,
            limitPercent: config.limitPercent,
            sailingDeltaPercent: config.sailingDeltaPercent,
            heatProtectionEnabled: config.heatProtectionEnabled,
            heatLimitCelsius: config.heatLimitCelsius,
            topUpActive: config.topUpActive
        )
        if !chargeConfig.enabled || chargeConfig.topUpActive {
            isSailingHold = false
        }
        if !chargeConfig.enabled || !chargeConfig.heatProtectionEnabled {
            isHeatPausedHold = false
        }
        lock.unlock()

        let snap = snapshot()
        return snap.chargeGuard
    }

    /// 원클릭 100% 급속 충전(Top Up) 토글.
    @discardableResult
    public func setTopUp(enabled: Bool) -> ChargeGuardEvaluation {
        lock.lock()
        chargeConfig.topUpActive = enabled
        if enabled { isSailingHold = false }
        lock.unlock()
        return snapshot().chargeGuard
    }

    /// 충전 상한·세일링·과열 가드 순수 상태 평가기 (단위 테스트 및 실측 공유).
    public func evaluateChargeGuard(
        percentage: Int,
        isPluggedIn: Bool,
        temperatureC: Double,
        config: ChargeGuardConfig,
        smcCapability: PrivateAPIGuards.SMCCapability,
        applyHardwareSMC: Bool = false,
        hasBattery: Bool = true,
        smcWriter: ((String, [UInt8]) -> Bool)? = nil
    ) -> ChargeGuardEvaluation {
        let floorPct = max(45, config.limitPercent - config.sailingDeltaPercent)
        let tempAvailable = BatteryCalibrationMachine.isValidTemperature(temperatureC)
        let writeKey: (String, [UInt8]) -> Bool = smcWriter ?? { [privateGuards] key, bytes in
            privateGuards.writeSMCKey(key, bytes: bytes)
        }

        guard hasBattery else {
            lock.lock()
            isSailingHold = false
            isHeatPausedHold = false
            lock.unlock()
            return ChargeGuardEvaluation(
                mode: .normal,
                controlStatus: .unsupported,
                hardwareWriteSupported: false,
                smcApplied: false,
                shouldInhibitCharging: false,
                shouldAlertLimitReached: false,
                sailingFloorPercent: floorPct,
                temperatureSensorAvailable: tempAvailable,
                statusMessageKo: "배터리 없음 (하드웨어 제어 지원 안 됨)",
                statusMessageEn: "No Battery (Hardware Control Unsupported)"
            )
        }

        guard config.enabled else {
            lock.lock()
            isSailingHold = false
            isHeatPausedHold = false
            lock.unlock()

            var writeAttempted = false
            var writeSucceeded = false
            if applyHardwareSMC && smcCapability.canWrite {
                writeAttempted = true
                let okB = writeKey("CH0B", [0x00])
                let okC = writeKey("CH0C", [0x00])
                writeSucceeded = okB || okC
            }
            let status = ChargeGuardControlStatus.resolve(
                hasBattery: hasBattery,
                smcCapability: smcCapability,
                writeAttempted: writeAttempted,
                writeSucceeded: writeSucceeded
            )
            return ChargeGuardEvaluation(
                mode: isPluggedIn ? .normal : .discharging,
                controlStatus: status,
                hardwareWriteSupported: smcCapability.canWrite,
                smcApplied: status == .applied,
                shouldInhibitCharging: false,
                shouldAlertLimitReached: false,
                sailingFloorPercent: floorPct,
                temperatureSensorAvailable: tempAvailable,
                statusMessageKo: isPluggedIn ? "표준 충전 모드 (제한 꺼짐)" : "배터리 방전 중",
                statusMessageEn: isPluggedIn ? "Standard Charging (Guard Off)" : "Running on Battery"
            )
        }

        // 1. 과열 보호가 최우선 (유효 온도 센서가 있을 때만 평가, 경계값 히스테리시스 적용)
        let heatNow: Bool
        if config.heatProtectionEnabled && isPluggedIn && tempAvailable {
            let resumeThreshold = config.heatLimitCelsius - Self.heatHysteresisCelsius
            lock.lock()
            if temperatureC >= config.heatLimitCelsius {
                isHeatPausedHold = true
            } else if temperatureC <= resumeThreshold {
                isHeatPausedHold = false
            }
            heatNow = isHeatPausedHold
            lock.unlock()
        } else {
            lock.lock()
            isHeatPausedHold = false
            lock.unlock()
            heatNow = false
        }

        if heatNow {
            var writeAttempted = false
            var writeSucceeded = false
            if applyHardwareSMC && smcCapability.canWrite {
                writeAttempted = true
                writeSucceeded = writeKey("CH0B", [0x02])
            }
            let status = ChargeGuardControlStatus.resolve(
                hasBattery: hasBattery,
                smcCapability: smcCapability,
                writeAttempted: writeAttempted,
                writeSucceeded: writeSucceeded
            )
            let koMsg: String
            let enMsg: String
            switch status {
            case .applied:
                koMsg = String(format: "과열 보호 적용됨 (%.1f°C >= %.1f°C)", temperatureC, config.heatLimitCelsius)
                enMsg = String(format: "Heat Protection Applied (%.1f°C >= %.1f°C)", temperatureC, config.heatLimitCelsius)
            case .failed:
                koMsg = String(format: "과열 감지 (%.1f°C) · SMC 제어 실패", temperatureC)
                enMsg = String(format: "Overheat Detected (%.1f°C) · SMC Write Failed", temperatureC)
            case .privilegeRequired:
                koMsg = String(format: "과열 감지 (%.1f°C) · 권한 필요 (알림 폴백)", temperatureC)
                enMsg = String(format: "Overheat Detected (%.1f°C) · Privilege Required", temperatureC)
            case .unsupported, .ready:
                koMsg = String(format: "과열 감지 (%.1f°C) · 하드웨어 제어 미지원", temperatureC)
                enMsg = String(format: "Overheat Detected (%.1f°C) · Hardware Control Unsupported", temperatureC)
            }
            return ChargeGuardEvaluation(
                mode: .heatPaused,
                controlStatus: status,
                hardwareWriteSupported: smcCapability.canWrite,
                smcApplied: status == .applied,
                shouldInhibitCharging: true,
                shouldAlertLimitReached: true,
                sailingFloorPercent: floorPct,
                temperatureSensorAvailable: tempAvailable,
                statusMessageKo: koMsg,
                statusMessageEn: enMsg
            )
        }

        // 2. 원클릭 100% Top Up 모드
        if config.topUpActive {
            if percentage >= 100 {
                lock.lock()
                chargeConfig.topUpActive = false
                lock.unlock()
            }
            var writeAttempted = false
            var writeSucceeded = false
            if applyHardwareSMC && smcCapability.canWrite {
                writeAttempted = true
                writeSucceeded = writeKey("CH0B", [0x00])
            }
            let status = ChargeGuardControlStatus.resolve(
                hasBattery: hasBattery,
                smcCapability: smcCapability,
                writeAttempted: writeAttempted,
                writeSucceeded: writeSucceeded
            )
            return ChargeGuardEvaluation(
                mode: .topUp,
                controlStatus: status,
                hardwareWriteSupported: smcCapability.canWrite,
                smcApplied: status == .applied,
                shouldInhibitCharging: false,
                shouldAlertLimitReached: false,
                sailingFloorPercent: floorPct,
                temperatureSensorAvailable: tempAvailable,
                statusMessageKo: "원클릭 100% 급속 충전(Top Up) 진행 중",
                statusMessageEn: "Top Up to 100% Active"
            )
        }

        guard isPluggedIn else {
            lock.lock()
            isSailingHold = false
            lock.unlock()
            let status = ChargeGuardControlStatus.resolve(
                hasBattery: hasBattery,
                smcCapability: smcCapability,
                writeAttempted: false,
                writeSucceeded: false
            )
            return ChargeGuardEvaluation(
                mode: .discharging,
                controlStatus: status,
                hardwareWriteSupported: smcCapability.canWrite,
                smcApplied: false,
                shouldInhibitCharging: false,
                shouldAlertLimitReached: false,
                sailingFloorPercent: floorPct,
                temperatureSensorAvailable: tempAvailable,
                statusMessageKo: "배터리 사용 중 (상한 \(config.limitPercent)% 대기)",
                statusMessageEn: "On Battery (Limit \(config.limitPercent)% Armed)"
            )
        }

        // 3. 세일링 모드 히스테리시스 (예: 80% 도달 -> 75%까지 자연 방전 유지)
        lock.lock()
        if percentage >= config.limitPercent {
            isSailingHold = true
        } else if percentage <= floorPct {
            isSailingHold = false
        }
        let sailingNow = isSailingHold
        lock.unlock()

        if sailingNow {
            var writeAttempted = false
            var writeSucceeded = false
            if applyHardwareSMC && smcCapability.canWrite {
                writeAttempted = true
                writeSucceeded = writeKey("CH0B", [0x02])
                    || writeKey("BCLM", [UInt8(clamping: config.limitPercent)])
            }
            let status = ChargeGuardControlStatus.resolve(
                hasBattery: hasBattery,
                smcCapability: smcCapability,
                writeAttempted: writeAttempted,
                writeSucceeded: writeSucceeded
            )
            let mode: ChargeGuardMode = percentage < config.limitPercent ? .sailing : .limiting
            let koMsg: String
            let enMsg: String
            switch status {
            case .applied:
                koMsg = mode == .sailing
                    ? "세일링 대기 (\(floorPct)%까지 자연 유지 · SMC 적용됨)"
                    : "충전 상한 \(config.limitPercent)% 적용됨 · 하드웨어 억제 중"
                enMsg = mode == .sailing
                    ? "Sailing to \(floorPct)% (SMC Applied)"
                    : "Charge Limit \(config.limitPercent)% Applied (SMC Inhibit)"
            case .failed:
                koMsg = "상한 \(config.limitPercent)% 도달 · SMC 쓰기 실패 (제한 미적용)"
                enMsg = "Limit \(config.limitPercent)% Reached · SMC Write Failed (Not Enforced)"
            case .privilegeRequired:
                koMsg = "상한 \(config.limitPercent)% 도달 · 권한 필요 (알림 폴백)"
                enMsg = "Limit \(config.limitPercent)% Reached · Privilege Required (Alert Fallback)"
            case .unsupported, .ready:
                koMsg = "상한 \(config.limitPercent)% 도달 · 하드웨어 제어 지원 안 됨"
                enMsg = "Limit \(config.limitPercent)% Reached · Hardware Control Unsupported"
            }
            return ChargeGuardEvaluation(
                mode: mode,
                controlStatus: status,
                hardwareWriteSupported: smcCapability.canWrite,
                smcApplied: status == .applied,
                shouldInhibitCharging: true,
                shouldAlertLimitReached: status != .applied,
                sailingFloorPercent: floorPct,
                temperatureSensorAvailable: tempAvailable,
                statusMessageKo: koMsg,
                statusMessageEn: enMsg
            )
        }

        var writeAttempted = false
        var writeSucceeded = false
        if applyHardwareSMC && smcCapability.canWrite {
            writeAttempted = true
            writeSucceeded = writeKey("CH0B", [0x00])
        }
        let status = ChargeGuardControlStatus.resolve(
            hasBattery: hasBattery,
            smcCapability: smcCapability,
            writeAttempted: writeAttempted,
            writeSucceeded: writeSucceeded
        )
        return ChargeGuardEvaluation(
            mode: .normal,
            controlStatus: status,
            hardwareWriteSupported: smcCapability.canWrite,
            smcApplied: status == .applied,
            shouldInhibitCharging: false,
            shouldAlertLimitReached: false,
            sailingFloorPercent: floorPct,
            temperatureSensorAvailable: tempAvailable,
            statusMessageKo: "목표 상한 \(config.limitPercent)%까지 안전 충전 중",
            statusMessageEn: "Charging Safely Toward \(config.limitPercent)% Limit"
        )
    }

    /// 캘리브레이션 상태 기계가 요청한 SMC 명령을 실행한다(기존 확인된 CH0B 키만 사용).
    @discardableResult
    public func executeCalibrationCommand(
        _ command: BatteryCalibrationCommand,
        smcCapability: PrivateAPIGuards.SMCCapability? = nil,
        smcWriter: ((String, [UInt8]) -> Bool)? = nil
    ) -> Bool {
        let cap = smcCapability ?? privateGuards.smcCapability()
        let writeKey: (String, [UInt8]) -> Bool = smcWriter ?? { [privateGuards] key, bytes in
            privateGuards.writeSMCKey(key, bytes: bytes)
        }
        switch command {
        case .none:
            return true
        case .inhibitCharging:
            guard cap.canWrite else { return false }
            return writeKey("CH0B", [0x02])
        case .allowFullCharge:
            guard cap.canWrite else { return false }
            return writeKey("CH0B", [0x00])
        case let .restoreChargeConfig(original):
            lock.lock()
            chargeConfig = original
            isSailingHold = false
            isHeatPausedHold = false
            lock.unlock()
            guard cap.canWrite else { return false }
            return writeKey("CH0B", [0x00])
        }
    }

    // MARK: - Auto Discharge Above Charge Limit (Round 78)

    public func currentAutoDischargeConfig() -> AutoDischargeConfig {
        lock.lock()
        defer { lock.unlock() }
        return autoDischargeConfig
    }

    public func currentAutoDischargeState() -> AutoDischargeState {
        lock.lock()
        defer { lock.unlock() }
        return autoDischargeState
    }

    @discardableResult
    public func updateAutoDischargeConfig(_ config: AutoDischargeConfig) -> AutoDischargeState {
        lock.lock()
        let previousEnabled = autoDischargeConfig.enabled
        autoDischargeConfig = config
        let wasActive = autoDischargeState.isDischarging
        lock.unlock()

        if !config.enabled && (previousEnabled || wasActive) {
            _ = restoreAutoDischargeOnTerminate(reason: .disabled)
        }
        return currentAutoDischargeState()
    }

    public func setCalibrationActiveForAutoDischarge(_ active: Bool) {
        lock.lock()
        calibrationActiveFlag = active
        lock.unlock()
    }

    /// 현재 텔레메트리를 기준으로 한도 초과 자동 방전 상태머신을 평가하고 SMC CH0B 명령을 실행한다.
    @discardableResult
    public func evaluateAndApplyAutoDischarge(
        percentage: Int,
        hasBattery: Bool,
        isPluggedIn: Bool,
        temperatureC: Double,
        smcCapability: PrivateAPIGuards.SMCCapability,
        smcWriter: ((String, [UInt8]) -> Bool)? = nil,
        at now: Date = Date()
    ) -> AutoDischargeState {
        lock.lock()
        let currentState = autoDischargeState
        let cfg = chargeConfig
        let autoEnabled = autoDischargeConfig.enabled
        let calActive = calibrationActiveFlag
        lock.unlock()

        let step = AutoDischargeMachine.evaluate(
            state: currentState,
            autoDischargeEnabled: autoEnabled,
            chargeConfig: cfg,
            calibrationActive: calActive,
            percentage: percentage,
            hasBattery: hasBattery,
            isPluggedIn: isPluggedIn,
            temperatureC: temperatureC,
            smcCapability: smcCapability,
            at: now
        )

        let writeKey: (String, [UInt8]) -> Bool = smcWriter ?? { [privateGuards] key, bytes in
            privateGuards.writeSMCKey(key, bytes: bytes)
        }

        var finalState = step.state
        switch step.command {
        case .none:
            break
        case .inhibitCharging:
            let ok = smcCapability.canWrite && writeKey("CH0B", [0x02])
            if !ok {
                let fallback = AutoDischargeMachine.evaluate(
                    state: step.state,
                    autoDischargeEnabled: autoEnabled,
                    chargeConfig: cfg,
                    calibrationActive: calActive,
                    percentage: percentage,
                    hasBattery: hasBattery,
                    isPluggedIn: isPluggedIn,
                    temperatureC: temperatureC,
                    smcCapability: smcCapability,
                    smcWriteSucceeded: false,
                    at: now
                )
                if smcCapability.canWrite && fallback.command == .restoreCharging {
                    _ = writeKey("CH0B", [0x00])
                }
                finalState = fallback.state
            }
        case .restoreCharging:
            if smcCapability.canWrite {
                let ok = writeKey("CH0B", [0x00])
                if !ok {
                    finalState.lastStopReason = .writeFailed
                }
            }
        }

        lock.lock()
        autoDischargeState = finalState
        lock.unlock()
        return finalState
    }

    /// 앱 종료(teardown) 또는 비활성화 시 진행 중이던 자동 방전을 안전 원복한다(CH0B=0x00).
    @discardableResult
    public func restoreAutoDischargeOnTerminate(
        reason: AutoDischargeStopReason = .appTerminating,
        smcCapability: PrivateAPIGuards.SMCCapability? = nil,
        smcWriter: ((String, [UInt8]) -> Bool)? = nil,
        at now: Date = Date()
    ) -> Bool {
        lock.lock()
        let currentState = autoDischargeState
        let result = AutoDischargeMachine.restoreOnTerminate(state: currentState, at: now)
        var nextState = result.state
        if result.command == .restoreCharging {
            nextState.lastStopReason = reason
        }
        autoDischargeState = nextState
        lock.unlock()

        guard result.command == .restoreCharging else { return true }
        let cap = smcCapability ?? privateGuards.smcCapability()
        guard cap.canWrite else { return false }
        let writeKey: (String, [UInt8]) -> Bool = smcWriter ?? { [privateGuards] key, bytes in
            privateGuards.writeSMCKey(key, bytes: bytes)
        }
        let ok = writeKey("CH0B", [0x00])
        if !ok {
            lock.lock()
            autoDischargeState.lastStopReason = .writeFailed
            lock.unlock()
        }
        return ok
    }

    // MARK: - Conditional Keep Awake Triggers (Amphetamine Engine)

    /// 조건부 잠자기 방지 트리거 규칙 목록을 설정하고 즉시 평가·감시를 동기화한다.
    @discardableResult
    public func setTriggerRules(_ rules: [KeepAwakeTriggerRule]) -> [String] {
        lock.lock()
        triggerRules = rules
        let hasEnabled = rules.contains(where: \.enabled)
        lock.unlock()

        if hasEnabled {
            startWorkspaceObservers()
        } else {
            stopWorkspaceObservers()
        }
        return reconcileTriggersNow()
    }

    /// 순수 트리거 평가 함수 (테스트 가능).
    public static func evaluateTriggers(
        _ rules: [KeepAwakeTriggerRule],
        context: TriggerEvaluationContext
    ) -> [KeepAwakeTriggerRule] {
        rules.filter { rule in
            guard rule.enabled else { return false }
            switch rule.kind {
            case .appRunning:
                let target = rule.targetAppBundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !target.isEmpty else { return false }
                return context.runningBundleIDs.contains { $0.lowercased() == target || $0.lowercased().contains(target) }
            case .onACPower:
                return context.isPluggedIn
            case .batteryAbove:
                return context.batteryPercent >= rule.minBatteryPercent
            case .externalDisplayConnected:
                return context.externalDisplayCount > 0
            }
        }
    }

    @discardableResult
    public func reconcileTriggersNow() -> [String] {
        lock.lock()
        let rules = triggerRules
        lock.unlock()

        let basic = readPowerSourceSummary()
        let runningIDs = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        let extDisplays = max(0, NSScreen.screens.count - 1)
        let ctx = TriggerEvaluationContext(
            runningBundleIDs: runningIDs,
            isPluggedIn: basic.isPluggedIn,
            batteryPercent: basic.percentage,
            externalDisplayCount: extDisplays
        )

        let matched = Self.evaluateTriggers(rules, context: ctx)
        let names = matched.map(\.name)
        let shouldWake = !matched.isEmpty
        let displaySleepAllowed = matched.allSatisfy(\.allowDisplaySleep)

        lock.lock()
        activeTriggerNames = names
        triggerAwakeActive = shouldWake
        if !manualAwakeActive {
            allowDisplaySleepOnly = shouldWake ? displaySleepAllowed : false
        }
        syncAssertionsLocked()
        lock.unlock()

        return names
    }

    private func startWorkspaceObservers() {
        lock.lock()
        let already = !workspaceObservers.isEmpty
        lock.unlock()
        guard !already else { return }

        let center = NSWorkspace.shared.notificationCenter
        let launchObs = center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            _ = self?.reconcileTriggersNow()
        }
        let termObs = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            _ = self?.reconcileTriggersNow()
        }
        lock.lock()
        workspaceObservers = [launchObs, termObs]
        lock.unlock()
    }

    private func stopWorkspaceObservers() {
        lock.lock()
        let obs = workspaceObservers
        workspaceObservers.removeAll()
        lock.unlock()
        let center = NSWorkspace.shared.notificationCenter
        for o in obs {
            center.removeObserver(o)
        }
    }

    // MARK: - Drive Alive (External Disk Spin-Down Prevention)

    public func listMountedExternalVolumes() -> [String] {
        let fm = FileManager.default
        guard let urls = fm.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeIsInternalKey, .volumeIsBrowsableKey],
            options: [.skipHiddenVolumes]
        ) else { return [] }

        var externals: [String] = []
        for url in urls {
            guard url.path != "/" else { continue }
            if let vals = try? url.resourceValues(forKeys: [.volumeIsInternalKey]),
               vals.volumeIsInternal == false {
                externals.append(url.path)
            }
        }
        return externals.sorted()
    }

    public func configureDriveAlive(enabled: Bool, volumePaths: [String], intervalSeconds: Int = 240) {
        lock.lock()
        driveAliveStatus.enabled = enabled
        driveAliveStatus.volumePaths = volumePaths
        driveAliveStatus.intervalSeconds = max(30, intervalSeconds)
        lock.unlock()

        if enabled && !volumePaths.isEmpty {
            startDriveAliveTimer()
        } else {
            stopDriveAliveTimer()
        }
    }

    /// 외장 볼륨에 비파괴적 읽기 전용 `statfs` 경량 핑을 수행한다(SSD/디스크 쓰기 0).
    @discardableResult
    public func pingDriveAliveVolumes() -> Int {
        lock.lock()
        let paths = driveAliveStatus.volumePaths
        lock.unlock()

        var pinged = 0
        for path in paths {
            if (try? FileManager.default.attributesOfFileSystem(forPath: path)) != nil {
                _ = try? FileManager.default.contentsOfDirectory(atPath: path).first
                pinged += 1
            }
        }

        if pinged > 0 {
            lock.lock()
            driveAliveStatus.lastPingAt = Date()
            driveAliveStatus.totalPings += pinged
            lock.unlock()
        }
        return pinged
    }

    private func startDriveAliveTimer() {
        stopDriveAliveTimer()
        lock.lock()
        let interval = max(30, driveAliveStatus.intervalSeconds)
        lock.unlock()

        let timer = DispatchSource.makeTimerSource(queue: driveAliveQueue)
        timer.schedule(deadline: .now() + .seconds(interval), repeating: .seconds(interval), leeway: .seconds(5))
        timer.setEventHandler { [weak self] in
            _ = self?.pingDriveAliveVolumes()
        }
        lock.lock()
        driveAliveTimer = timer
        lock.unlock()
        timer.resume()
    }

    private func stopDriveAliveTimer() {
        lock.lock()
        let t = driveAliveTimer
        driveAliveTimer = nil
        lock.unlock()
        t?.setEventHandler {}
        t?.cancel()
    }

    // MARK: - Snapshot & Power Flow Telemetry

    public func snapshot() -> PowerSnapshot {
        let basic = readPowerSourceSummary()
        let smart = readAppleSmartBattery()
        let smcCap = privateGuards.smcCapability()

        lock.lock()
        let cfg = chargeConfig
        lock.unlock()

        let guardEval = evaluateChargeGuard(
            percentage: basic.percentage,
            isPluggedIn: basic.isPluggedIn,
            temperatureC: smart.temperatureC,
            config: cfg,
            smcCapability: smcCap,
            applyHardwareSMC: true,
            hasBattery: basic.hasBattery || smart.found
        )

        lock.lock()
        let shouldRunAutoDischarge = autoDischargeConfig.enabled || autoDischargeState.isDischarging
        lock.unlock()
        if shouldRunAutoDischarge {
            _ = evaluateAndApplyAutoDischarge(
                percentage: basic.percentage,
                hasBattery: basic.hasBattery || smart.found,
                isPluggedIn: basic.isPluggedIn,
                temperatureC: smart.temperatureC,
                smcCapability: smcCap
            )
        }

        let signedBatteryW: Double
        if smart.voltageMv > 0 {
            signedBatteryW = (Double(smart.voltageMv) * Double(smart.amperageMa)) / 1_000_000.0
        } else {
            signedBatteryW = 0
        }

        let isChargingNow = basic.isCharging || signedBatteryW > 0.25
        let isDischargingNow = !basic.isPluggedIn || signedBatteryW < -0.25

        let systemLoadW: Double
        let adapterInputW: Double
        if smart.systemLoadWatts > 0.1 {
            systemLoadW = smart.systemLoadWatts
        } else if isDischargingNow {
            systemLoadW = abs(signedBatteryW)
        } else {
            systemLoadW = max(3.5, smart.systemPowerInWatts - max(0, signedBatteryW))
        }

        if basic.isPluggedIn {
            if smart.systemPowerInWatts > 0.1 {
                adapterInputW = smart.systemPowerInWatts
            } else {
                adapterInputW = max(systemLoadW + max(0, signedBatteryW), Double(min(smart.adapterWatts, Int((systemLoadW + max(0, signedBatteryW)).rounded()))))
            }
        } else {
            adapterInputW = 0
        }

        let flow = PowerFlowMetrics(
            adapterInputWatts: max(0, adapterInputW),
            systemLoadWatts: max(0, systemLoadW),
            batteryNetWatts: signedBatteryW,
            isAdapterPoweringSystem: basic.isPluggedIn,
            isBatteryCharging: isChargingNow && basic.isPluggedIn,
            isBatteryDischarging: isDischargingNow
        )

        lock.lock()
        let remAwake: Int
        if manualAwakeActive, let until = awakeUntil {
            remAwake = max(0, Int(ceil(until.timeIntervalSinceNow / 60.0)))
        } else {
            remAwake = 0
        }
        let awakeNow = manualAwakeActive || triggerAwakeActive
        let dispSleepOnly = allowDisplaySleepOnly
        let triggers = activeTriggerNames
        let driveStatus = driveAliveStatus

        powerRing.append(flow.systemLoadWatts)
        tempRing.append(smart.temperatureC)
        if powerRing.count > Self.ringCapacity { powerRing.removeFirst(powerRing.count - Self.ringCapacity) }
        if tempRing.count > Self.ringCapacity { tempRing.removeFirst(tempRing.count - Self.ringCapacity) }
        let pHist = powerRing
        let tHist = tempRing
        lock.unlock()

        return PowerSnapshot(
            hasBattery: basic.hasBattery || smart.found,
            percentage: basic.percentage,
            isCharging: isChargingNow,
            isPluggedIn: basic.isPluggedIn,
            cycleCount: smart.cycleCount,
            healthPercent: smart.healthPercent,
            temperatureC: smart.temperatureC,
            timeRemainingMinutes: basic.timeRemaining,
            keepAwakeActive: awakeNow,
            designCapacityMah: smart.designCap,
            maxCapacityMah: smart.maxCap,
            currentCapacityMah: smart.currentCap,
            voltageMv: smart.voltageMv,
            amperageMa: smart.amperageMa,
            wattageW: abs(signedBatteryW),
            adapterWatts: smart.adapterWatts,
            awakeRemainingMinutes: remAwake,
            allowDisplaySleepOnly: dispSleepOnly,
            isLowPowerModeEnabled: ProcessInfo.processInfo.isLowPowerModeEnabled,
            powerFlow: flow,
            chargeGuard: guardEval,
            smcCapability: smcCap,
            activeTriggerNames: triggers,
            powerHistoryWatts: pHist,
            tempHistoryC: tHist,
            driveAlive: driveStatus
        )
    }

    /// 조건부/타이머 슬립 방지 (minutes == 0이면 무기한, allowDisplaySleep == true면 화면만 절전·시스템 활성 유지)
    @discardableResult
    public func setKeepAwake(
        enabled: Bool,
        durationMinutes: Int = 0,
        allowDisplaySleep: Bool = false,
        persist: Bool = true
    ) -> Bool {
        if !enabled {
            disableKeepAwake()
            if persist {
                lock.lock()
                let cb = onPersistKeepAwake
                lock.unlock()
                cb?(false, 0, allowDisplaySleep)
            }
            return true
        }

        lock.lock()
        timerWorkItem?.cancel()
        timerWorkItem = nil
        manualAwakeActive = true
        allowDisplaySleepOnly = allowDisplaySleep

        let ok = syncAssertionsLocked()
        if !ok {
            manualAwakeActive = false
            lock.unlock()
            return false
        }

        let untilEpoch: Int
        if durationMinutes > 0 {
            let untilDate = Date().addingTimeInterval(TimeInterval(durationMinutes * 60))
            awakeUntil = untilDate
            untilEpoch = Int(untilDate.timeIntervalSince1970)
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.disableKeepAwake()
                self.lock.lock()
                let cb = self.onPersistKeepAwake
                self.lock.unlock()
                cb?(false, 0, false)
            }
            timerWorkItem = work
            DispatchQueue.global(qos: .utility).asyncAfter(
                deadline: .now() + .seconds(durationMinutes * 60),
                execute: work
            )
        } else {
            awakeUntil = nil
            untilEpoch = 0
        }
        let cb = persist ? onPersistKeepAwake : nil
        lock.unlock()

        cb?(true, untilEpoch, allowDisplaySleep)
        return true
    }

    public func disableKeepAwake() {
        lock.lock()
        defer { lock.unlock() }
        timerWorkItem?.cancel()
        timerWorkItem = nil
        awakeUntil = nil
        manualAwakeActive = false
        triggerAwakeActive = false
        activeTriggerNames.removeAll()
        allowDisplaySleepOnly = false
        releaseAssertionsLocked()
    }

    /// 모든 옵저버·타이머·Assertion 해제 (teardown용).
    public func teardownAll() {
        _ = restoreAutoDischargeOnTerminate(reason: .appTerminating)
        stopWorkspaceObservers()
        stopDriveAliveTimer()
        disableKeepAwake()
        highEnergySampler.resetBaseline()
        lock.lock()
        powerRing.removeAll(keepingCapacity: false)
        tempRing.removeAll(keepingCapacity: false)
        lock.unlock()
    }

    // MARK: - High-Energy Apps & Graceful Quit (Round 52)

    /// 현재 실행 중인 사용자 앱의 상대적 활동 점수(추정치)를 샘플링한다.
    public func sampleHighEnergyApps(limit: Int = HighEnergyAppEvaluator.defaultLimit) -> [HighEnergyAppSample] {
        highEnergySampler.sample(limit: limit)
    }

    /// 뷰가 비활성화될 때 이전 CPU 델타 기준점을 초기화한다.
    public func pauseHighEnergySampling() {
        highEnergySampler.resetBaseline()
    }

    /// 사용자가 명시적으로 확인한 앱에만 정상 종료(NSRunningApplication.terminate)를 요청한다.
    /// 강제 종료는 사용하지 않는다.
    public func requestGracefulQuit(pid: Int32, expectedBundleID: String? = nil) -> GracefulQuitResult {
        HighEnergyAppSampler.requestGracefulQuit(pid: pid, expectedBundleID: expectedBundleID)
    }

    public func estimatedCacheBytes() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return UInt64((powerRing.count + tempRing.count) * MemoryLayout<Double>.stride + triggerRules.count * 128 + 2048)
    }

    @discardableResult
    private func syncAssertionsLocked() -> Bool {
        let shouldHold = manualAwakeActive || triggerAwakeActive
        if !shouldHold {
            releaseAssertionsLocked()
            return true
        }

        let reason = "Modiv Power Guard Keep Awake" as CFString
        var sysOK = (systemAssertionID != 0)
        if systemAssertionID == 0 {
            var sysID: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &sysID
            ) == kIOReturnSuccess {
                systemAssertionID = sysID
                sysOK = true
            }
        }

        var dispOK = (displayAssertionID != 0)
        if allowDisplaySleepOnly {
            if displayAssertionID != 0 {
                IOPMAssertionRelease(displayAssertionID)
                displayAssertionID = 0
            }
            dispOK = true
        } else if displayAssertionID == 0 {
            var dispID: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &dispID
            ) == kIOReturnSuccess {
                displayAssertionID = dispID
                dispOK = true
            }
        }
        return sysOK || dispOK
    }

    private func releaseAssertionsLocked() {
        if displayAssertionID != 0 {
            IOPMAssertionRelease(displayAssertionID)
            displayAssertionID = 0
        }
        if systemAssertionID != 0 {
            IOPMAssertionRelease(systemAssertionID)
            systemAssertionID = 0
        }
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "power.snapshot":
            return snapshot().toDictionary()
        case "power.awake":
            let enabled: Bool
            if let val = arguments["enabled"]?.lowercased() {
                enabled = (val == "true" || val == "1" || val == "on")
            } else {
                enabled = !isKeepAwakeActive()
            }
            let minutes = Int(arguments["minutes"] ?? "0") ?? 0
            let displaySleep = arguments["allow_display_sleep"] == "true"
            let ok = setKeepAwake(enabled: enabled, durationMinutes: minutes, allowDisplaySleep: displaySleep)
            return [
                "ok": ok,
                "keep_awake_active": isKeepAwakeActive(),
                "duration_minutes": minutes,
                "allow_display_sleep": displaySleep
            ]
        case "power.charge_limit":
            var cfg = currentChargeGuardConfig()
            if let en = arguments["enabled"] { cfg.enabled = (en == "true" || en == "1") }
            if let lim = arguments["limit"].flatMap(Int.init) { cfg.limitPercent = lim }
            let eval = updateChargeGuardConfig(cfg)
            return [
                "ok": true,
                "mode": eval.mode.rawValue,
                "smc_applied": eval.smcApplied,
                "hardware_write_supported": eval.hardwareWriteSupported
            ]
        default:
            return ["error": "unknown_power_command", "command": command]
        }
    }

    // MARK: - IOKit Power Sources & AppleSmartBattery Readers

    private func readPowerSourceSummary() -> (
        hasBattery: Bool, percentage: Int, isCharging: Bool, isPluggedIn: Bool, timeRemaining: Int
    ) {
        var hasBattery = false
        var percentage = 100
        var isCharging = false
        var isPluggedIn = true
        var timeRemaining = -1

        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for ps in list {
                guard let desc = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any] else {
                    continue
                }
                let type = desc[kIOPSTypeKey as String] as? String
                if type == kIOPSInternalBatteryType as String {
                    hasBattery = true
                    let cur = desc[kIOPSCurrentCapacityKey as String] as? Int ?? 0
                    let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int ?? 100
                    percentage = maxCap > 0 ? min(100, max(0, Int((Double(cur) / Double(maxCap) * 100.0).rounded()))) : cur
                    isCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
                    let sourceState = desc[kIOPSPowerSourceStateKey as String] as? String
                    isPluggedIn = (sourceState == kIOPSACPowerValue as String)
                    if let rem = desc[kIOPSTimeToEmptyKey as String] as? Int, rem > 0 {
                        timeRemaining = rem
                    } else if let rem = desc[kIOPSTimeToFullChargeKey as String] as? Int, rem > 0 {
                        timeRemaining = rem
                    }
                    break
                }
            }
        }
        return (hasBattery, percentage, isCharging, isPluggedIn, timeRemaining)
    }

    private func readAppleSmartBattery() -> (
        found: Bool, cycleCount: Int, healthPercent: Int, temperatureC: Double,
        designCap: Int, maxCap: Int, currentCap: Int,
        voltageMv: Int, amperageMa: Int, adapterWatts: Int,
        systemPowerInWatts: Double, systemLoadWatts: Double
    ) {
        let matching = IOServiceMatching("AppleSmartBattery")
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else {
            return (false, 0, 100, 0.0, 0, 0, 0, 0, 0, 0, 0, 0)
        }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == kIOReturnSuccess,
              let props = propsRef?.takeRetainedValue() as? [String: Any] else {
            return (false, 0, 100, 0.0, 0, 0, 0, 0, 0, 0, 0, 0)
        }

        let cycles = props["CycleCount"] as? Int ?? 0
        let designCap = props["DesignCapacity"] as? Int ?? 0
        let maxCap = (props["AppleRawMaxCapacity"] as? Int) ?? (props["MaxCapacity"] as? Int) ?? 0
        let currentCap = (props["AppleRawCurrentCapacity"] as? Int) ?? (props["CurrentCapacity"] as? Int) ?? 0
        let health: Int
        if designCap > 0 && maxCap > 0 {
            health = min(100, max(1, Int((Double(maxCap) / Double(designCap) * 100.0).rounded())))
        } else {
            health = 100
        }

        let tempRaw = props["Temperature"] as? Double ?? 0
        let tempC = tempRaw > 0 ? (tempRaw / 100.0) - 273.15 : 0.0
        let voltageMv = props["Voltage"] as? Int ?? 0
        let ampRaw = (props["InstantAmperage"] as? Int) ?? (props["Amperage"] as? Int) ?? 0
        let amperageMa = ampRaw > 1_000_000 ? Int(Int64(bitPattern: UInt64(ampRaw))) : ampRaw

        let adapterDict = props["AdapterDetails"] as? [String: Any]
        let adapterWatts = adapterDict?["Watts"] as? Int ?? 0

        var sysPowerInW = 0.0
        var sysLoadW = 0.0
        if let telemetry = props["PowerTelemetryData"] as? [String: Any] {
            if let mwIn = telemetry["SystemPowerIn"] as? Int, mwIn > 0 {
                sysPowerInW = Double(mwIn) / 1000.0
            }
            if let mwLoad = telemetry["SystemLoad"] as? Int, mwLoad > 0 {
                sysLoadW = Double(mwLoad) / 1000.0
            }
        }

        return (true, cycles, health, tempC, designCap, maxCap, currentCap, voltageMv, amperageMa, adapterWatts, sysPowerInW, sysLoadW)
    }
}
