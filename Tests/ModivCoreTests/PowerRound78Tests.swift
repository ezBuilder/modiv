import Foundation
import ModivBrokers
import ModivCore
import XCTest

final class PowerRound78Tests: XCTestCase {
    private let writableCap = PrivateAPIGuards.SMCCapability(canRead: true, canWrite: true, requiresPrivilegedHelper: false, fallbackReason: "w")
    private let privCap = PrivateAPIGuards.SMCCapability(canRead: true, canWrite: false, requiresPrivilegedHelper: true, fallbackReason: "p")
    private let unsupCap = PrivateAPIGuards.SMCCapability(canRead: false, canWrite: false, requiresPrivilegedHelper: false, fallbackReason: "u")

    private func utcCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    func testScheduledCalibrationDefaultsAndClamping() {
        let def = ScheduledCalibrationConfig()
        XCTAssertFalse(def.enabled)
        XCTAssertEqual(def.intervalDays, 30)
        XCTAssertNil(def.nextRunAt)
        XCTAssertNil(def.lastRunAt)
        XCTAssertEqual(ScheduledCalibrationConfig(enabled: true, intervalDays: 1).intervalDays, ScheduledCalibrationConfig.minIntervalDays)
        XCTAssertEqual(ScheduledCalibrationConfig(enabled: true, intervalDays: 999).intervalDays, ScheduledCalibrationConfig.maxIntervalDays)
    }

    func testScheduledCalibrationCodableClampsAndHandlesLegacyJSON() throws {
        let decoder = JSONDecoder()
        let outOfRange = #"{"enabled":true,"intervalDays":2}"#
        let decodedLow = try decoder.decode(ScheduledCalibrationConfig.self, from: Data(outOfRange.utf8))
        XCTAssertTrue(decodedLow.enabled)
        XCTAssertEqual(decodedLow.intervalDays, ScheduledCalibrationConfig.minIntervalDays)
        XCTAssertNil(decodedLow.nextRunAt)

        let tooHigh = #"{"enabled":true,"intervalDays":500}"#
        let decodedHigh = try decoder.decode(ScheduledCalibrationConfig.self, from: Data(tooHigh.utf8))
        XCTAssertEqual(decodedHigh.intervalDays, ScheduledCalibrationConfig.maxIntervalDays)

        let minimal = #"{}"#
        let decodedMinimal = try decoder.decode(ScheduledCalibrationConfig.self, from: Data(minimal.utf8))
        XCTAssertFalse(decodedMinimal.enabled)
        XCTAssertEqual(decodedMinimal.intervalDays, ScheduledCalibrationConfig.defaultIntervalDays)
    }

    func testScheduledCalibrationPeriodCalculationRespectsDST() {
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = TimeZone(identifier: "America/New_York")!
        // 2026-03-01 09:00 EST -> +30 calendar days crosses US DST spring-forward on 2026-03-08
        let start = ny.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 9, minute: 0))!
        let next = ScheduledCalibrationConfig.computeNextRunDate(from: start, intervalDays: 30, calendar: ny)
        let comps = ny.dateComponents([.year, .month, .day, .hour, .minute], from: next)
        XCTAssertEqual(comps.year, 2026)
        XCTAssertEqual(comps.month, 3)
        XCTAssertEqual(comps.day, 31)
        XCTAssertEqual(comps.hour, 9)
        XCTAssertEqual(comps.minute, 0)
    }

    func testScheduledCalibrationEnsureNextRunDateAndRestartPersistence() throws {
        let cal = utcCalendar()
        let lastRun = Date(timeIntervalSince1970: 1_700_000_000)
        let now = lastRun.addingTimeInterval(20 * 86_400)

        var cfg = ScheduledCalibrationConfig(enabled: true, intervalDays: 30, nextRunAt: nil, lastRunAt: lastRun)
        XCTAssertTrue(cfg.ensureNextRunDate(from: now, calendar: cal))
        let expected = ScheduledCalibrationConfig.computeNextRunDate(from: lastRun, intervalDays: 30, calendar: cal)
        XCTAssertEqual(cfg.nextRunAt, expected)
        // Second call must be a no-op so callers only persist once.
        XCTAssertFalse(cfg.ensureNextRunDate(from: now, calendar: cal))

        let encoded = try JSONEncoder().encode(cfg)
        var restored = try JSONDecoder().decode(ScheduledCalibrationConfig.self, from: encoded)
        XCTAssertFalse(restored.ensureNextRunDate(from: now.addingTimeInterval(5 * 86_400), calendar: cal))
        XCTAssertEqual(restored.nextRunAt, expected)

        // When lastRunAt is nil, anchor to now.
        var fresh = ScheduledCalibrationConfig(enabled: true, intervalDays: 14, nextRunAt: nil, lastRunAt: nil)
        XCTAssertTrue(fresh.ensureNextRunDate(from: now, calendar: cal))
        XCTAssertEqual(fresh.nextRunAt, ScheduledCalibrationConfig.computeNextRunDate(from: now, intervalDays: 14, calendar: cal))
    }

    func testScheduledCalibrationReconciledRules() {
        let cal = utcCalendar()
        let lastRun = Date(timeIntervalSince1970: 1_700_000_000)
        let now = lastRun.addingTimeInterval(10 * 86_400)

        // Disabled -> enabled resets anchor to now (avoids immediate fire from old lastRunAt).
        let prevDisabled = ScheduledCalibrationConfig(enabled: false, intervalDays: 30, nextRunAt: nil, lastRunAt: lastRun)
        let enabledNow = ScheduledCalibrationConfig.reconciled(previous: prevDisabled, enabled: true, intervalDays: 30, now: now, calendar: cal)
        XCTAssertTrue(enabledNow.enabled)
        XCTAssertEqual(enabledNow.lastRunAt, lastRun)
        XCTAssertEqual(enabledNow.nextRunAt, ScheduledCalibrationConfig.computeNextRunDate(from: now, intervalDays: 30, calendar: cal))

        // Already enabled -> changing interval anchors to lastRunAt when present.
        let changedInterval = ScheduledCalibrationConfig.reconciled(previous: enabledNow, enabled: true, intervalDays: 14, now: now, calendar: cal)
        XCTAssertEqual(changedInterval.intervalDays, 14)
        XCTAssertEqual(changedInterval.nextRunAt, ScheduledCalibrationConfig.computeNextRunDate(from: lastRun, intervalDays: 14, calendar: cal))

        // Disabling clears nextRunAt but keeps lastRunAt.
        let disabledAgain = ScheduledCalibrationConfig.reconciled(previous: changedInterval, enabled: false, intervalDays: 14, now: now, calendar: cal)
        XCTAssertFalse(disabledAgain.enabled)
        XCTAssertNil(disabledAgain.nextRunAt)
        XCTAssertEqual(disabledAgain.lastRunAt, lastRun)
    }

    func testScheduledCalibrationMachineTransitions() {
        let cal = utcCalendar()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let due = ScheduledCalibrationConfig(enabled: true, intervalDays: 30, nextRunAt: now.addingTimeInterval(-60))
        let futureDate = now.addingTimeInterval(86_400 * 5)
        let future = ScheduledCalibrationConfig(enabled: true, intervalDays: 30, nextRunAt: futureDate)

        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: ScheduledCalibrationConfig(), calibrationState: .idle, hasBattery: true, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: writableCap, at: now, calendar: cal), .disabled)
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: due, calibrationState: .idle, hasBattery: true, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: unsupCap, at: now, calendar: cal), .unsupported)
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: due, calibrationState: .idle, hasBattery: false, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: writableCap, at: now, calendar: cal), .unsupported)
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: due, calibrationState: .idle, hasBattery: true, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: privCap, at: now, calendar: cal), .privilegeRequired)
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: future, calibrationState: .idle, hasBattery: true, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: writableCap, at: now, calendar: cal), .notDue(nextRunAt: futureDate))
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: due, calibrationState: .idle, hasBattery: true, isPluggedIn: false, temperatureC: 30, heatLimitCelsius: 39, smcCapability: writableCap, at: now, calendar: cal), .waitingForAC)
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: due, calibrationState: .idle, hasBattery: true, isPluggedIn: true, temperatureC: 41, heatLimitCelsius: 39, smcCapability: writableCap, at: now, calendar: cal), .blocked(.overheated))
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: due, calibrationState: BatteryCalibrationState(phase: .dischargingToTarget), hasBattery: true, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: writableCap, at: now, calendar: cal), .blocked(.alreadyRunning))

        // nil nextRunAt with overdue lastRunAt evaluates as due immediately after restart.
        let overdueByLastRun = ScheduledCalibrationConfig(enabled: true, intervalDays: 30, nextRunAt: nil, lastRunAt: now.addingTimeInterval(-31 * 86_400))
        let next = ScheduledCalibrationConfig.computeNextRunDate(from: now, intervalDays: 30, calendar: cal)
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: overdueByLastRun, calibrationState: .idle, hasBattery: true, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: writableCap, at: now, calendar: cal), .shouldStart(nextScheduledAfter: next))
        XCTAssertEqual(ScheduledCalibrationMachine.evaluate(schedule: due, calibrationState: .idle, hasBattery: true, isPluggedIn: true, temperatureC: 30, heatLimitCelsius: 39, smcCapability: writableCap, at: now, calendar: cal), .shouldStart(nextScheduledAfter: next))
    }

    func testPowerAutomationLocalizationAllTenLanguages() {
        let keys = Array(L10nPowerAutomationTables.table(for: .en).keys)
        XCTAssertEqual(keys.count, 9)
        XCTAssertTrue(keys.allSatisfy { !$0.hasPrefix("power.autodischarge.") })
        for lang in ResolvedLanguage.allCases {
            let table = L10nPowerAutomationTables.table(for: lang)
            XCTAssertEqual(table.keys.count, 9, "Key count mismatch for \(lang)")
            for key in keys {
                XCTAssertFalse((table[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Missing \(lang).\(key)")
            }
        }
    }
}
