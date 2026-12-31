import Foundation
import ModivBrokers
import ModivCore
import XCTest

final class PowerRound12Tests: XCTestCase {
    private let writableCap = PrivateAPIGuards.SMCCapability(
        canRead: true,
        canWrite: true,
        requiresPrivilegedHelper: false,
        fallbackReason: "fake writable"
    )
    private let privilegeReqCap = PrivateAPIGuards.SMCCapability(
        canRead: true,
        canWrite: false,
        requiresPrivilegedHelper: true,
        fallbackReason: "fake unprivileged"
    )
    private let unsupportedCap = PrivateAPIGuards.SMCCapability(
        canRead: false,
        canWrite: false,
        requiresPrivilegedHelper: false,
        fallbackReason: "fake unsupported"
    )

    // MARK: - Task 1: Honest SMC Status & Heat Hysteresis

    func testChargeGuardHonestFourStatuses() {
        let broker = PowerBroker()
        let config = ChargeGuardConfig(
            enabled: true,
            limitPercent: 80,
            sailingDeltaPercent: 5,
            heatProtectionEnabled: true,
            heatLimitCelsius: 39.0,
            topUpActive: false
        )

        // 1. Unsupported (no SMC / desktop)
        var writerCalls = 0
        let unsupported = broker.evaluateChargeGuard(
            percentage: 85,
            isPluggedIn: true,
            temperatureC: 32.0,
            config: config,
            smcCapability: unsupportedCap,
            hasBattery: false,
            smcWriter: { _, _ in
                writerCalls += 1
                return true
            }
        )
        XCTAssertEqual(unsupported.controlStatus, .unsupported)
        XCTAssertFalse(unsupported.smcApplied)
        XCTAssertFalse(unsupported.isHardwareLimitingActive)
        XCTAssertEqual(writerCalls, 0)

        // 2. Privilege Required (read ok, write blocked)
        let privReq = broker.evaluateChargeGuard(
            percentage: 85,
            isPluggedIn: true,
            temperatureC: 32.0,
            config: config,
            smcCapability: privilegeReqCap,
            hasBattery: true,
            smcWriter: { _, _ in
                writerCalls += 1
                return true
            }
        )
        XCTAssertEqual(privReq.controlStatus, .privilegeRequired)
        XCTAssertFalse(privReq.smcApplied)
        XCTAssertFalse(privReq.isHardwareLimitingActive)
        XCTAssertEqual(writerCalls, 0)

        // 3. Applied (writable + fake SMC write succeeds)
        var writtenKey: String?
        var writtenBytes: [UInt8] = []
        let applied = broker.evaluateChargeGuard(
            percentage: 85,
            isPluggedIn: true,
            temperatureC: 32.0,
            config: config,
            smcCapability: writableCap,
            applyHardwareSMC: true,
            hasBattery: true,
            smcWriter: { key, bytes in
                writerCalls += 1
                writtenKey = key
                writtenBytes = bytes
                return true
            }
        )
        XCTAssertEqual(applied.controlStatus, .applied)
        XCTAssertTrue(applied.smcApplied)
        XCTAssertTrue(applied.isHardwareLimitingActive)
        XCTAssertEqual(applied.mode, .limiting)
        XCTAssertEqual(writtenKey, "CH0B")
        XCTAssertEqual(writtenBytes, [0x02])
        XCTAssertEqual(writerCalls, 1)

        // 4. Failed (writable + fake SMC write returns false)
        let failed = broker.evaluateChargeGuard(
            percentage: 85,
            isPluggedIn: true,
            temperatureC: 32.0,
            config: config,
            smcCapability: writableCap,
            applyHardwareSMC: true,
            hasBattery: true,
            smcWriter: { _, _ in false }
        )
        XCTAssertEqual(failed.controlStatus, .failed)
        XCTAssertFalse(failed.smcApplied)
        XCTAssertFalse(failed.isHardwareLimitingActive)
    }

    func testHeatProtectionHysteresisAndMissingTemperatureSensor() {
        let broker = PowerBroker()
        let config = ChargeGuardConfig(
            enabled: true,
            limitPercent: 80,
            sailingDeltaPercent: 5,
            heatProtectionEnabled: true,
            heatLimitCelsius: 39.0,
            topUpActive: false
        )

        // Missing/invalid temperature sensor (0.0, NaN, -5.0) must NOT falsely trigger heatPaused
        for invalidTemp in [0.0, -5.0, Double.nan, 150.0] {
            let eval = broker.evaluateChargeGuard(
                percentage: 60,
                isPluggedIn: true,
                temperatureC: invalidTemp,
                config: config,
                smcCapability: writableCap,
                hasBattery: true,
                smcWriter: { _, _ in true }
            )
            XCTAssertFalse(eval.temperatureSensorAvailable, "Temp \(invalidTemp) must be marked unavailable")
            XCTAssertNotEqual(eval.mode, .heatPaused)
        }

        // Cross threshold 39.0°C -> enters heatPaused
        let hot = broker.evaluateChargeGuard(
            percentage: 60,
            isPluggedIn: true,
            temperatureC: 39.2,
            config: config,
            smcCapability: writableCap,
            applyHardwareSMC: true,
            hasBattery: true,
            smcWriter: { _, _ in true }
        )
        XCTAssertTrue(hot.temperatureSensorAvailable)
        XCTAssertEqual(hot.mode, .heatPaused)
        XCTAssertTrue(hot.shouldInhibitCharging)
        XCTAssertTrue(hot.isHardwareLimitingActive)

        // Drops slightly to 38.4°C (within 2°C hysteresis band 37.0..39.0) -> stays heatPaused
        let stillHot = broker.evaluateChargeGuard(
            percentage: 60,
            isPluggedIn: true,
            temperatureC: 38.4,
            config: config,
            smcCapability: writableCap,
            hasBattery: true,
            smcWriter: { _, _ in true }
        )
        XCTAssertEqual(stillHot.mode, .heatPaused)

        // Cools to 36.8°C (<= 39.0 - 2.0) -> exits heatPaused and resumes normal charging
        let cooled = broker.evaluateChargeGuard(
            percentage: 60,
            isPluggedIn: true,
            temperatureC: 36.8,
            config: config,
            smcCapability: writableCap,
            hasBattery: true,
            smcWriter: { _, _ in true }
        )
        XCTAssertEqual(cooled.mode, .normal)
        XCTAssertFalse(cooled.shouldInhibitCharging)
    }

    // MARK: - Task 2: Battery Calibration State Machine

    func testCalibrationBlockedWhenConditionsNotMet() {
        let idle = BatteryCalibrationState.idle
        XCTAssertEqual(
            BatteryCalibrationMachine.canStart(
                state: idle, hasBattery: false, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: writableCap
            ),
            .blocked(.noBattery)
        )
        XCTAssertEqual(
            BatteryCalibrationMachine.canStart(
                state: idle, hasBattery: true, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: unsupportedCap
            ),
            .blocked(.smcUnsupported)
        )
        XCTAssertEqual(
            BatteryCalibrationMachine.canStart(
                state: idle, hasBattery: true, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: privilegeReqCap
            ),
            .blocked(.privilegeRequired)
        )
        XCTAssertEqual(
            BatteryCalibrationMachine.canStart(
                state: idle, hasBattery: true, isPluggedIn: false, temperatureC: 30, heatLimitCelsius: 39, smcCapability: writableCap
            ),
            .blocked(.acNotConnected)
        )
        XCTAssertEqual(
            BatteryCalibrationMachine.canStart(
                state: idle, hasBattery: true, isPluggedIn: true, temperatureC: 40.5, heatLimitCelsius: 39, smcCapability: writableCap
            ),
            .blocked(.overheated)
        )
    }

    func testCalibrationFullCycleAndRestoreOriginalChargeConfig() {
        let original = ChargeGuardConfig(
            enabled: true,
            limitPercent: 80,
            sailingDeltaPercent: 5,
            heatProtectionEnabled: true,
            heatLimitCelsius: 39.0,
            topUpActive: false
        )
        let calCfg = BatteryCalibrationConfig(targetDischargePercent: 15, holdDurationSeconds: 1800)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // Start at 70% -> dischargingToTarget
        let started = BatteryCalibrationMachine.start(
            state: .idle,
            currentChargeConfig: original,
            calibrationConfig: calCfg,
            percentage: 70,
            hasBattery: true,
            isPluggedIn: true,
            temperatureC: 31.0,
            smcCapability: writableCap,
            at: t0
        )
        XCTAssertEqual(started.eligibility, .allowed)
        XCTAssertEqual(started.state.phase, .dischargingToTarget)
        XCTAssertEqual(started.command, .inhibitCharging)

        // Reach 15% -> chargingToFull
        let reachedTarget = BatteryCalibrationMachine.tick(
            state: started.state,
            percentage: 15,
            isPluggedIn: true,
            temperatureC: 32.0,
            smcCapability: writableCap,
            at: t0.addingTimeInterval(3600)
        )
        XCTAssertEqual(reachedTarget.state.phase, .chargingToFull)
        XCTAssertEqual(reachedTarget.command, .allowFullCharge)

        // Reach 100% -> holdingAtFull
        let reachedFull = BatteryCalibrationMachine.tick(
            state: reachedTarget.state,
            percentage: 100,
            isPluggedIn: true,
            temperatureC: 33.0,
            smcCapability: writableCap,
            at: t0.addingTimeInterval(7200)
        )
        XCTAssertEqual(reachedFull.state.phase, .holdingAtFull)
        XCTAssertEqual(reachedFull.command, .allowFullCharge)

        // Still holding halfway through
        let midHold = BatteryCalibrationMachine.tick(
            state: reachedFull.state,
            percentage: 100,
            isPluggedIn: true,
            temperatureC: 33.0,
            smcCapability: writableCap,
            at: t0.addingTimeInterval(7200 + 900)
        )
        XCTAssertEqual(midHold.state.phase, .holdingAtFull)
        XCTAssertEqual(midHold.command, .allowFullCharge)

        // Hold elapsed -> completed & restores original ChargeGuardConfig
        let completed = BatteryCalibrationMachine.tick(
            state: midHold.state,
            percentage: 100,
            isPluggedIn: true,
            temperatureC: 32.0,
            smcCapability: writableCap,
            at: t0.addingTimeInterval(7200 + 1800)
        )
        XCTAssertEqual(completed.state.phase, .completed)
        XCTAssertEqual(completed.command, .restoreChargeConfig(original))
    }

    func testCalibrationSafeAbortOnCancelUnplugOverheatRestartAndSMCFailure() {
        let original = ChargeGuardConfig(enabled: true, limitPercent: 75, sailingDeltaPercent: 5, heatProtectionEnabled: true, heatLimitCelsius: 38.0)
        let started = BatteryCalibrationMachine.start(
            state: .idle,
            currentChargeConfig: original,
            percentage: 60,
            hasBattery: true,
            isPluggedIn: true,
            temperatureC: 30.0,
            smcCapability: writableCap
        ).state

        // User cancel
        let cancelled = BatteryCalibrationMachine.cancel(state: started)
        XCTAssertEqual(cancelled.state.phase, .aborted)
        XCTAssertEqual(cancelled.state.lastAbortReason, .userCancelled)
        XCTAssertEqual(cancelled.command, .restoreChargeConfig(original))

        // AC unplug
        let unplugged = BatteryCalibrationMachine.tick(
            state: started, percentage: 50, isPluggedIn: false, temperatureC: 30.0, smcCapability: writableCap
        )
        XCTAssertEqual(unplugged.state.phase, .aborted)
        XCTAssertEqual(unplugged.state.lastAbortReason, .acDisconnected)
        XCTAssertEqual(unplugged.command, .restoreChargeConfig(original))

        // Overheat
        let overheated = BatteryCalibrationMachine.tick(
            state: started, percentage: 50, isPluggedIn: true, temperatureC: 39.5, smcCapability: writableCap
        )
        XCTAssertEqual(overheated.state.phase, .aborted)
        XCTAssertEqual(overheated.state.lastAbortReason, .overheated)
        XCTAssertEqual(overheated.command, .restoreChargeConfig(original))

        // SMC write failure
        let smcFailed = BatteryCalibrationMachine.tick(
            state: started, percentage: 50, isPluggedIn: true, temperatureC: 30.0, smcCapability: writableCap, smcWriteSucceeded: false
        )
        XCTAssertEqual(smcFailed.state.phase, .aborted)
        XCTAssertEqual(smcFailed.state.lastAbortReason, .hardwareControlUnavailable)
        XCTAssertEqual(smcFailed.command, .restoreChargeConfig(original))

        // App restart recovery
        let restarted = BatteryCalibrationMachine.recoverOnAppRestart(persisted: started)
        XCTAssertEqual(restarted.state.phase, .aborted)
        XCTAssertEqual(restarted.state.lastAbortReason, .appRestarted)
        XCTAssertEqual(restarted.restoreConfig, original)
    }

    func testExecuteCalibrationCommandUsesOnlyExistingCH0BKey() {
        let broker = PowerBroker()
        var writes: [(String, [UInt8])] = []
        let fakeWriter: (String, [UInt8]) -> Bool = { key, bytes in
            writes.append((key, bytes))
            return true
        }

        // Unprivileged -> must NOT write
        XCTAssertFalse(broker.executeCalibrationCommand(.inhibitCharging, smcCapability: privilegeReqCap, smcWriter: fakeWriter))
        XCTAssertTrue(writes.isEmpty)

        // Writable -> inhibit uses CH0B [0x02], allowFullCharge uses CH0B [0x00]
        XCTAssertTrue(broker.executeCalibrationCommand(.inhibitCharging, smcCapability: writableCap, smcWriter: fakeWriter))
        XCTAssertTrue(broker.executeCalibrationCommand(.allowFullCharge, smcCapability: writableCap, smcWriter: fakeWriter))
        XCTAssertEqual(writes.count, 2)
        XCTAssertEqual(writes[0].0, "CH0B")
        XCTAssertEqual(writes[0].1, [0x02])
        XCTAssertEqual(writes[1].0, "CH0B")
        XCTAssertEqual(writes[1].1, [0x00])
    }

    // MARK: - Task 1 & 3: Legacy Vault Compatibility & 10-Language Parity

    func testLegacyChargeGuardKVAndJSONCompatibility() {
        let decodedKV = ChargeGuardLegacyStore.decodeConfig(from: [
            "charge_guard_enabled": "true",
            "charge_limit_pct": "75",
            "sailing_delta_pct": "8",
            "heat_guard_enabled": "false",
            "heat_limit_c": "41.0"
        ])
        XCTAssertTrue(decodedKV.enabled)
        XCTAssertEqual(decodedKV.limitPercent, 75)
        XCTAssertEqual(decodedKV.sailingDeltaPercent, 8)
        XCTAssertFalse(decodedKV.heatProtectionEnabled)
        XCTAssertEqual(decodedKV.heatLimitCelsius, 41.0)
        XCTAssertFalse(decodedKV.topUpActive)

        let decodedJSON = ChargeGuardLegacyStore.decodeJSONCompatible(
            from: #"{"enabled":true,"limit_percent":85,"sailing_delta_pct":3}"#
        )
        XCTAssertTrue(decodedJSON.enabled)
        XCTAssertEqual(decodedJSON.limitPercent, 85)
        XCTAssertEqual(decodedJSON.sailingDeltaPercent, 3)
        XCTAssertTrue(decodedJSON.heatProtectionEnabled)
        XCTAssertEqual(decodedJSON.heatLimitCelsius, 39.0)
    }

    func testPowerLocalizationTenLanguageParity() {
        let enKeys = Set(L10nPowerTables.table(for: .en).keys)
        XCTAssertGreaterThan(enKeys.count, 90)
        for lang in ResolvedLanguage.allCases {
            let tbl = L10nPowerTables.table(for: lang)
            XCTAssertEqual(Set(tbl.keys), enKeys, "Missing or extra power L10n keys for \(lang)")
            for (k, v) in tbl {
                XCTAssertFalse(v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(lang):\(k)")
            }
        }
    }

    // MARK: - Round 14 Task 0: Safe Calibration Suspend/Teardown & View-Independent Progress

    func testCalibrationCoordinatorSuspendAbortsOnceAndPersistsState() {
        let broker = PowerBroker()
        let original = ChargeGuardConfig(
            enabled: true,
            limitPercent: 80,
            sailingDeltaPercent: 5,
            heatProtectionEnabled: true,
            heatLimitCelsius: 39.0,
            topUpActive: false
        )
        let lock = NSLock()
        var writes: [(String, [UInt8])] = []
        var persistedStates: [BatteryCalibrationState] = []
        var restoredConfigs: [ChargeGuardConfig] = []

        let telemetry = BatteryCalibrationTelemetry(
            percentage: 65,
            hasBattery: true,
            isPluggedIn: true,
            temperatureC: 31.0,
            smcCapability: writableCap
        )

        let coordinator = BatteryCalibrationCoordinator(
            pollInterval: 10.0,
            telemetryProvider: { telemetry },
            commandExecutor: { cmd, cap in
                broker.executeCalibrationCommand(cmd, smcCapability: cap) { key, bytes in
                    lock.lock()
                    writes.append((key, bytes))
                    lock.unlock()
                    return true
                }
            },
            onStateChange: { st in
                lock.lock()
                persistedStates.append(st)
                lock.unlock()
            },
            onRestoreConfig: { cfg in
                lock.lock()
                restoredConfigs.append(cfg)
                lock.unlock()
            }
        )

        let eligibility = coordinator.start(currentChargeConfig: original, telemetry: telemetry)
        XCTAssertEqual(eligibility, .allowed)
        XCTAssertEqual(coordinator.currentState().phase, .dischargingToTarget)
        XCTAssertTrue(coordinator.isTimerRunning())

        // Suspend while discharging -> must abort, send single restore CH0B [0x00], persist state
        let suspendOK = coordinator.suspend(telemetry: telemetry)
        XCTAssertTrue(suspendOK)
        XCTAssertFalse(coordinator.isTimerRunning())
        XCTAssertEqual(coordinator.currentState().phase, .aborted)
        XCTAssertEqual(coordinator.currentState().lastAbortReason, .userCancelled)
        XCTAssertFalse(coordinator.currentState().restoreFailed)

        // Calling teardown after suspend must NOT send a duplicate restore write
        let teardownOK = coordinator.teardown(telemetry: telemetry)
        XCTAssertTrue(teardownOK)

        lock.lock()
        let finalWrites = writes
        let finalPersisted = persistedStates
        let finalRestored = restoredConfigs
        lock.unlock()

        XCTAssertEqual(finalWrites.count, 2, "Expected 1 inhibit write on start + 1 restore write on suspend")
        XCTAssertEqual(finalWrites[0].0, "CH0B")
        XCTAssertEqual(finalWrites[0].1, [0x02])
        XCTAssertEqual(finalWrites[1].0, "CH0B")
        XCTAssertEqual(finalWrites[1].1, [0x00])
        XCTAssertEqual(finalRestored, [original])
        XCTAssertEqual(finalPersisted.last?.phase, .aborted)
        XCTAssertEqual(finalPersisted.last?.restoreFailed, false)
    }

    func testCalibrationCoordinatorTeardownRecordsRestoreFailure() {
        let broker = PowerBroker()
        let original = ChargeGuardConfig(enabled: true, limitPercent: 75)
        let lock = NSLock()
        var allowWrite = true
        var writeCount = 0
        var persistedStates: [BatteryCalibrationState] = []

        let telemetry = BatteryCalibrationTelemetry(
            percentage: 15,
            hasBattery: true,
            isPluggedIn: true,
            temperatureC: 30.0,
            smcCapability: writableCap
        )

        let coordinator = BatteryCalibrationCoordinator(
            pollInterval: 10.0,
            telemetryProvider: { telemetry },
            commandExecutor: { cmd, cap in
                broker.executeCalibrationCommand(cmd, smcCapability: cap) { _, _ in
                    lock.lock()
                    writeCount += 1
                    let ok = allowWrite
                    lock.unlock()
                    return ok
                }
            },
            onStateChange: { st in
                lock.lock()
                persistedStates.append(st)
                lock.unlock()
            }
        )

        // Start at 15% -> enters chargingToFull
        XCTAssertEqual(coordinator.start(currentChargeConfig: original, telemetry: telemetry), .allowed)
        XCTAssertEqual(coordinator.currentState().phase, .chargingToFull)

        // Simulate SMC write failure during teardown restore
        lock.lock()
        allowWrite = false
        lock.unlock()

        let ok = coordinator.teardown(telemetry: telemetry)
        XCTAssertFalse(ok)
        XCTAssertFalse(coordinator.isTimerRunning())
        XCTAssertEqual(coordinator.currentState().phase, .aborted)
        XCTAssertTrue(coordinator.currentState().restoreFailed)
        XCTAssertEqual(coordinator.currentState().lastAbortReason, .hardwareControlUnavailable)

        lock.lock()
        let totalWrites = writeCount
        let lastPersisted = persistedStates.last
        lock.unlock()

        XCTAssertEqual(totalWrites, 2, "1 start write + 1 failed restore attempt")
        XCTAssertEqual(lastPersisted?.restoreFailed, true)
        XCTAssertEqual(lastPersisted?.lastAbortReason, .hardwareControlUnavailable)
    }

    func testCalibrationCoordinatorAdvancesWithoutViewOpen() {
        let broker = PowerBroker()
        let original = ChargeGuardConfig(enabled: true, limitPercent: 80)
        let lock = NSLock()
        var currentPct = 60
        let reachedCharging = expectation(description: "Background timer advances discharging -> chargingToFull")
        var fulfilled = false

        let coordinator = BatteryCalibrationCoordinator(
            pollInterval: 0.03,
            telemetryProvider: { [writableCap] in
                lock.lock()
                let pct = currentPct
                lock.unlock()
                return BatteryCalibrationTelemetry(
                    percentage: pct,
                    hasBattery: true,
                    isPluggedIn: true,
                    temperatureC: 31.0,
                    smcCapability: writableCap
                )
            },
            commandExecutor: { cmd, cap in
                broker.executeCalibrationCommand(cmd, smcCapability: cap) { _, _ in true }
            },
            onStateChange: { st in
                if st.phase == .chargingToFull {
                    lock.lock()
                    if !fulfilled {
                        fulfilled = true
                        reachedCharging.fulfill()
                    }
                    lock.unlock()
                }
            }
        )

        XCTAssertEqual(coordinator.start(currentChargeConfig: original), .allowed)
        XCTAssertEqual(coordinator.currentState().phase, .dischargingToTarget)

        // Simulate battery dropping to 15% while no Studio view is open
        lock.lock()
        currentPct = 15
        lock.unlock()

        wait(for: [reachedCharging], timeout: 2.0)
        XCTAssertEqual(coordinator.currentState().phase, .chargingToFull)

        _ = coordinator.teardown()
        XCTAssertFalse(coordinator.isTimerRunning())
    }

    func testCalibrationStateLegacyJSONWithoutRestoreFailedDecodes() throws {
        let legacyJSON = """
        {
            "phase": "aborted",
            "config": { "targetDischargePercent": 15, "holdDurationSeconds": 3600 },
            "lastAbortReason": "userCancelled"
        }
        """
        let decoded = try JSONDecoder().decode(BatteryCalibrationState.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.phase, .aborted)
        XCTAssertEqual(decoded.lastAbortReason, .userCancelled)
        XCTAssertFalse(decoded.restoreFailed)
    }
}
