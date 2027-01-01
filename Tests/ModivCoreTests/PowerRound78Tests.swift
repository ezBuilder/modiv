import Foundation
import ModivBrokers
import ModivCore
import XCTest

final class PowerRound78Tests: XCTestCase {
    private let writableCap = PrivateAPIGuards.SMCCapability(canRead: true, canWrite: true, requiresPrivilegedHelper: false, fallbackReason: "w")
    private let privCap = PrivateAPIGuards.SMCCapability(canRead: true, canWrite: false, requiresPrivilegedHelper: true, fallbackReason: "p")
    private let unsupCap = PrivateAPIGuards.SMCCapability(canRead: false, canWrite: false, requiresPrivilegedHelper: false, fallbackReason: "u")

    func testScheduledCalibrationDefaultsAndClamping() {
        let def = ScheduledCalibrationConfig()
        XCTAssertFalse(def.enabled)
        XCTAssertEqual(def.intervalDays, 30)
        XCTAssertNil(def.nextRunAt)
        XCTAssertEqual(ScheduledCalibrationConfig(enabled: true, intervalDays: 1).intervalDays, ScheduledCalibrationConfig.minIntervalDays)
        XCTAssertEqual(ScheduledCalibrationConfig(enabled: true, intervalDays: 999).intervalDays, ScheduledCalibrationConfig.maxIntervalDays)
    }

    func testScheduledCalibrationMachineTransitions() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let due = ScheduledCalibrationConfig(enabled: true, intervalDays: 30, nextRunAt: now.addingTimeInterval(-60))
        let futureDate = now.addingTimeInterval(86_400 * 5)
        let future = ScheduledCalibrationConfig(enabled: true, intervalDays: 30, nextRunAt: futureDate)

        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: ScheduledCalibrationConfig(), calibrationState: .idle, hasBattery: true, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: writableCap, at: now), .disabled)
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: due, calibrationState: .idle, hasBattery: true, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: unsupCap, at: now), .unsupported)
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: due, calibrationState: .idle, hasBattery: false, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: writableCap, at: now), .unsupported)
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: due, calibrationState: .idle, hasBattery: true, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: privCap, at: now), .unsupported)
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: future, calibrationState: .idle, hasBattery: true, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: writableCap, at: now), .notDue(nextRunAt: futureDate))
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: due, calibrationState: .idle, hasBattery: true, isPluggedIn: false, temperatureC: 30, heatLimitCelsius: 39, smcCapability: writableCap, at: now), .waitingForAC)
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: due, calibrationState: .idle, hasBattery: true, isPluggedIn: true, temperatureC: 41, heatLimitCelsius: 39, smcCapability: writableCap, at: now), .blocked(.overheated))
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: due, calibrationState: BatteryCalibrationState(phase: .dischargingToTarget), hasBattery: true, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: writableCap, at: now), .blocked(.alreadyRunning))

        let next = ScheduledCalibrationConfig.computeNextRunDate(from: now, intervalDays: 30)
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: due, calibrationState: .idle, hasBattery: true, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: writableCap, at: now), .shouldStart(nextScheduledAfter: next))
    }

    func testAutoDischargeMachineStartsAndRestoresSafely() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let cfg = ChargeGuardConfig(enabled: true, limitPercent: 80, heatProtectionEnabled: true, heatLimitCelsius: 39)
        XCTAssertFalse(AutoDischargeConfig().enabled)

        let started = AutoDischargeMachine.evaluate(state: .idle, autoDischargeEnabled: true, chargeConfig: cfg, calibrationActive: false, percentage: 92, hasBattery: true, isPluggedIn: true, temperatureC: 31, smcCapability: writableCap, at: now)
        XCTAssertEqual(started.state.phase, .discharging)
        XCTAssertEqual(started.command, .inhibitCharging)

        let reached = AutoDischargeMachine.evaluate(state: started.state, autoDischargeEnabled: true, chargeConfig: cfg, calibrationActive: false, percentage: 80, hasBattery: true, isPluggedIn: true, temperatureC: 31, smcCapability: writableCap, at: now)
        XCTAssertEqual(reached.state.lastStopReason, .reachedLimit)
        XCTAssertEqual(reached.command, .restoreCharging)

        let hot = AutoDischargeMachine.evaluate(state: started.state, autoDischargeEnabled: true, chargeConfig: cfg, calibrationActive: false, percentage: 90, hasBattery: true, isPluggedIn: true, temperatureC: 40.5, smcCapability: writableCap, at: now)
        XCTAssertEqual(hot.state.lastStopReason, .overheated)
        XCTAssertEqual(hot.command, .restoreCharging)

        let unplugged = AutoDischargeMachine.evaluate(state: started.state, autoDischargeEnabled: true, chargeConfig: cfg, calibrationActive: false, percentage: 90, hasBattery: true, isPluggedIn: false, temperatureC: 31, smcCapability: writableCap, at: now)
        XCTAssertEqual(unplugged.state.lastStopReason, .acDisconnected)
        XCTAssertEqual(unplugged.command, .restoreCharging)

        let terminated = AutoDischargeMachine.restoreOnTerminate(state: started.state, at: now)
        XCTAssertEqual(terminated.state.lastStopReason, .appTerminating)
        XCTAssertEqual(terminated.command, .restoreCharging)

        let unsup = AutoDischargeMachine.evaluate(state: started.state, autoDischargeEnabled: true, chargeConfig: cfg, calibrationActive: false, percentage: 90, hasBattery: true, isPluggedIn: true, temperatureC: 31, smcCapability: unsupCap, at: now)
        XCTAssertEqual(unsup.state.lastStopReason, .hardwareUnsupported)
        XCTAssertEqual(unsup.command, .restoreCharging)

        let calActive = AutoDischargeMachine.evaluate(state: started.state, autoDischargeEnabled: true, chargeConfig: cfg, calibrationActive: true, percentage: 90, hasBattery: true, isPluggedIn: true, temperatureC: 31, smcCapability: writableCap, at: now)
        XCTAssertEqual(calActive.state.lastStopReason, .calibrationActive)
        XCTAssertEqual(calActive.command, .restoreCharging)
    }

    func testPowerBrokerAutoDischargeSMCWriteAndTerminateRestore() {
        let broker = PowerBroker()
        _ = broker.updateChargeGuardConfig(ChargeGuardConfig(enabled: true, limitPercent: 80, heatProtectionEnabled: true, heatLimitCelsius: 39))
        _ = broker.updateAutoDischargeConfig(AutoDischargeConfig(enabled: true))
        var writes: [(String, [UInt8])] = []
        let st = broker.evaluateAndApplyAutoDischarge(percentage: 90, hasBattery: true, isPluggedIn: true, temperatureC: 32, smcCapability: writableCap) { k, b in
            writes.append((k, b)); return true
        }
        XCTAssertTrue(st.isDischarging)
        XCTAssertEqual(writes.count, 1)
        XCTAssertEqual(writes[0].0, "CH0B")
        XCTAssertEqual(writes[0].1, [0x02])

        XCTAssertTrue(broker.restoreAutoDischargeOnTerminate(smcCapability: writableCap) { k, b in
            writes.append((k, b)); return true
        })
        XCTAssertFalse(broker.currentAutoDischargeState().isDischarging)
        XCTAssertEqual(writes.count, 2)
        XCTAssertEqual(writes[1].0, "CH0B")
        XCTAssertEqual(writes[1].1, [0x00])
    }

    func testPowerAutomationLocalizationAllTenLanguages() {
        let keys = Array(L10nPowerAutomationTables.table(for: .en).keys)
        XCTAssertEqual(keys.count, 20)
        for lang in ResolvedLanguage.allCases {
            let table = L10nPowerAutomationTables.table(for: lang)
            for key in keys {
                XCTAssertFalse((table[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Missing \(lang).\(key)")
            }
        }
    }
}
