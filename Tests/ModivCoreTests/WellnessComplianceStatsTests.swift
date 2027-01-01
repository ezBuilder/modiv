import Foundation
@testable import ModivBrokers
import ModivCore
import XCTest

final class WellnessComplianceStatsTests: XCTestCase {
    private func calendar(timeZoneIdentifier: String) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: timeZoneIdentifier)!
        return cal
    }

    private func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int = 12,
        _ minute: Int = 0,
        _ second: Int = 0,
        in cal: Calendar
    ) -> Date {
        cal.date(from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        ))!
    }

    // MARK: - Empty & Basic Aggregation

    func testEmptyHistoryProducesZeroCountsAndNilComplianceRate() {
        let utc = calendar(timeZoneIdentifier: "UTC")
        let now = date(2026, 5, 10, 12, 0, 0, in: utc)

        let stats = WellnessComplianceAggregator.aggregate(history: [], endingOn: now, windowDays: 7, calendar: utc)

        XCTAssertEqual(stats.windowDays, 7)
        XCTAssertEqual(stats.days.count, 7)
        XCTAssertEqual(stats.completed, 0)
        XCTAssertEqual(stats.skipped, 0)
        XCTAssertEqual(stats.snoozed, 0)
        XCTAssertEqual(stats.totalEvents, 0)
        XCTAssertFalse(stats.hasData)
        XCTAssertNil(stats.complianceRate)
        XCTAssertNil(stats.compliancePercent)
    }

    func testAggregatesRecentSevenDaysMergesDuplicatesAndExcludesOutOfWindow() {
        let utc = calendar(timeZoneIdentifier: "UTC")
        let now = date(2026, 5, 10, 18, 0, 0, in: utc)

        let history: [WellnessDayStats] = [
            // Older than 7-day window (2026-05-03) -> excluded
            WellnessDayStats(dateKey: "2026-05-03", completed: 99, skipped: 5, snoozed: 2),
            // Oldest day inside window (2026-05-04)
            WellnessDayStats(dateKey: "2026-05-04", completed: 2, skipped: 1, snoozed: 0),
            // Duplicate key on 2026-05-08 -> merged
            WellnessDayStats(dateKey: "2026-05-08", completed: 1, skipped: 0, snoozed: 1),
            WellnessDayStats(dateKey: "2026-05-08", completed: 2, skipped: 1, snoozed: 0),
            // Today (2026-05-10)
            WellnessDayStats(dateKey: "2026-05-10", completed: 1, skipped: 0, snoozed: 1),
            // Future entry (2026-05-11) -> excluded
            WellnessDayStats(dateKey: "2026-05-11", completed: 50, skipped: 0, snoozed: 0)
        ]

        let stats = WellnessComplianceAggregator.aggregate(history: history, endingOn: now, windowDays: 7, calendar: utc)

        XCTAssertEqual(stats.days.count, 7)
        XCTAssertEqual(stats.days.first?.dateKey, "2026-05-04")
        XCTAssertEqual(stats.days.last?.dateKey, "2026-05-10")
        XCTAssertEqual(stats.completed, 6)
        XCTAssertEqual(stats.skipped, 2)
        XCTAssertEqual(stats.snoozed, 2)
        XCTAssertEqual(stats.totalEvents, 10)
        XCTAssertTrue(stats.hasData)
        XCTAssertEqual(stats.complianceRate ?? -1, 0.6, accuracy: 0.0001)
        XCTAssertEqual(stats.compliancePercent, 60)
    }

    func testComplianceRateDirectHelperHandlesZeroAndNonZero() {
        XCTAssertNil(WellnessComplianceAggregator.complianceRate(completed: 0, skipped: 0, snoozed: 0))
        XCTAssertNil(WellnessComplianceAggregator.complianceRate(completed: -2, skipped: -1, snoozed: 0))
        XCTAssertEqual(WellnessComplianceAggregator.complianceRate(completed: 3, skipped: 1, snoozed: 0) ?? -1, 0.75, accuracy: 0.0001)
        XCTAssertEqual(WellnessComplianceAggregator.complianceRate(completed: 0, skipped: 2, snoozed: 1) ?? -1, 0.0, accuracy: 0.0001)
    }

    // MARK: - Date Boundary & Timezone Changes

    func testMidnightBoundaryRollsWindowForwardByOneDay() {
        let seoul = calendar(timeZoneIdentifier: "Asia/Seoul")
        let beforeMidnight = date(2026, 5, 10, 23, 59, 59, in: seoul)
        let afterMidnight = date(2026, 5, 11, 0, 0, 0, in: seoul)

        let history: [WellnessDayStats] = [
            WellnessDayStats(dateKey: "2026-05-04", completed: 4, skipped: 0, snoozed: 0),
            WellnessDayStats(dateKey: "2026-05-10", completed: 2, skipped: 1, snoozed: 0)
        ]

        let statsBefore = WellnessComplianceAggregator.aggregate(history: history, endingOn: beforeMidnight, calendar: seoul)
        XCTAssertEqual(statsBefore.days.first?.dateKey, "2026-05-04")
        XCTAssertEqual(statsBefore.days.last?.dateKey, "2026-05-10")
        XCTAssertEqual(statsBefore.completed, 6)
        XCTAssertEqual(statsBefore.skipped, 1)

        XCTAssertTrue(WellnessComplianceAggregator.didDayKeyChange(
            previousKey: WellnessDayHistory.dayKey(for: beforeMidnight, calendar: seoul),
            at: afterMidnight,
            calendar: seoul
        ))

        let statsAfter = WellnessComplianceAggregator.aggregate(history: history, endingOn: afterMidnight, calendar: seoul)
        XCTAssertEqual(statsAfter.days.first?.dateKey, "2026-05-05")
        XCTAssertEqual(statsAfter.days.last?.dateKey, "2026-05-11")
        XCTAssertEqual(statsAfter.completed, 2)
        XCTAssertEqual(statsAfter.skipped, 1)
    }

    func testTimezoneChangeShiftsLocalWindowAtSameInstant() {
        let utc = calendar(timeZoneIdentifier: "UTC")
        let seoul = calendar(timeZoneIdentifier: "Asia/Seoul")
        let la = calendar(timeZoneIdentifier: "America/Los_Angeles")

        // 2026-05-10 23:30 UTC is:
        // - 2026-05-11 08:30 in Asia/Seoul (UTC+9)
        // - 2026-05-10 16:30 in America/Los_Angeles (UTC-7)
        let instant = date(2026, 5, 10, 23, 30, 0, in: utc)

        let utcKey = WellnessDayHistory.dayKey(for: instant, calendar: utc)
        let seoulKey = WellnessDayHistory.dayKey(for: instant, calendar: seoul)
        let laKey = WellnessDayHistory.dayKey(for: instant, calendar: la)

        XCTAssertEqual(utcKey, "2026-05-10")
        XCTAssertEqual(seoulKey, "2026-05-11")
        XCTAssertEqual(laKey, "2026-05-10")
        XCTAssertTrue(WellnessComplianceAggregator.didDayKeyChange(previousKey: utcKey, at: instant, calendar: seoul))
        XCTAssertFalse(WellnessComplianceAggregator.didDayKeyChange(previousKey: utcKey, at: instant, calendar: la))

        let history: [WellnessDayStats] = [
            WellnessDayStats(dateKey: "2026-05-04", completed: 3, skipped: 0, snoozed: 0),
            WellnessDayStats(dateKey: "2026-05-10", completed: 1, skipped: 1, snoozed: 0),
            WellnessDayStats(dateKey: "2026-05-11", completed: 2, skipped: 0, snoozed: 0)
        ]

        let seoulStats = WellnessComplianceAggregator.aggregate(history: history, endingOn: instant, calendar: seoul)
        XCTAssertEqual(seoulStats.days.first?.dateKey, "2026-05-05")
        XCTAssertEqual(seoulStats.days.last?.dateKey, "2026-05-11")
        XCTAssertEqual(seoulStats.completed, 3) // excludes 05-04, includes 05-10 & 05-11
        XCTAssertEqual(seoulStats.skipped, 1)

        let laStats = WellnessComplianceAggregator.aggregate(history: history, endingOn: instant, calendar: la)
        XCTAssertEqual(laStats.days.first?.dateKey, "2026-05-04")
        XCTAssertEqual(laStats.days.last?.dateKey, "2026-05-10")
        XCTAssertEqual(laStats.completed, 4) // includes 05-04 & 05-10, excludes future 05-11
        XCTAssertEqual(laStats.skipped, 1)
    }

    func testDSTTransitionWindowAlwaysHasSevenDistinctDays() {
        let ny = calendar(timeZoneIdentifier: "America/New_York")

        // Spring forward (2026-03-08)
        let springNow = date(2026, 3, 10, 12, 0, 0, in: ny)
        let springKeys = WellnessDayHistory.lastDayKeys(endingOn: springNow, count: 7, calendar: ny)
        XCTAssertEqual(springKeys.count, 7)
        XCTAssertEqual(Set(springKeys).count, 7)
        XCTAssertEqual(springKeys.first, "2026-03-04")
        XCTAssertEqual(springKeys.last, "2026-03-10")

        // Fall back (2026-11-01)
        let fallNow = date(2026, 11, 3, 12, 0, 0, in: ny)
        let fallKeys = WellnessDayHistory.lastDayKeys(endingOn: fallNow, count: 7, calendar: ny)
        XCTAssertEqual(fallKeys.count, 7)
        XCTAssertEqual(Set(fallKeys).count, 7)
        XCTAssertEqual(fallKeys.first, "2026-10-28")
        XCTAssertEqual(fallKeys.last, "2026-11-03")
    }

    // MARK: - Clear / Reset & Local Persistence

    func testClearBreakStatsResetsHistoryPersistsLocallyAndKeepsSettings() throws {
        let utc = calendar(timeZoneIdentifier: "UTC")
        let now = date(2026, 5, 10, 12, 0, 0, in: utc)

        let persistLock = NSLock()
        var persistedJSONs: [String] = []

        let broker = WellnessStudioBroker(deferralProbe: { (false, false) })
        broker.onPersistSettings = { json in
            persistLock.lock()
            persistedJSONs.append(json)
            persistLock.unlock()
        }

        broker.updateSettings {
            $0.eyeBreak.workIntervalSeconds = 1500
            $0.eyeBreak.enabled = true
            $0.eyeBreak.recordCompletedBreak(now: now, calendar: utc)
            $0.eyeBreak.snooze(minutes: 5, now: now, calendar: utc)
            $0.eyeBreak.skipBreak(now: now, calendar: utc)
        }

        let before = broker.currentSettings().eyeBreak.weeklyComplianceStats(now: now, calendar: utc)
        XCTAssertEqual(before.completed, 1)
        XCTAssertEqual(before.snoozed, 1)
        XCTAssertEqual(before.skipped, 1)
        XCTAssertEqual(before.compliancePercent, 33)

        broker.clearBreakStats(now: now, calendar: utc)

        let afterSettings = broker.currentSettings()
        let after = afterSettings.eyeBreak.weeklyComplianceStats(now: now, calendar: utc)
        XCTAssertEqual(after.totalEvents, 0)
        XCTAssertNil(after.complianceRate)
        XCTAssertEqual(afterSettings.eyeBreak.completedBreaksToday, 0)
        XCTAssertTrue(afterSettings.eyeBreak.dailyHistory.isEmpty)
        XCTAssertEqual(afterSettings.eyeBreak.workIntervalSeconds, 1500)
        XCTAssertTrue(afterSettings.eyeBreak.enabled)

        // Verify local persistence callback received cleared JSON without losing settings.
        persistLock.lock()
        let lastJSON = persistedJSONs.last
        persistLock.unlock()
        XCTAssertNotNil(lastJSON)
        let decoded = try JSONDecoder().decode(WellnessSettings.self, from: Data(lastJSON!.utf8))
        XCTAssertTrue(decoded.eyeBreak.dailyHistory.isEmpty)
        XCTAssertEqual(decoded.eyeBreak.completedBreaksToday, 0)
        XCTAssertEqual(decoded.eyeBreak.workIntervalSeconds, 1500)

        broker.teardown()
    }
}
