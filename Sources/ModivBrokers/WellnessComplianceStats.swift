import Foundation

// MARK: - Weekly Break Compliance Stats (Pure Logic, Zero Network / UI Side Effects)

public struct WellnessWeeklyComplianceStats: Sendable, Equatable {
    public let windowDays: Int
    public let days: [WellnessDayStats]
    public let completed: Int
    public let skipped: Int
    public let snoozed: Int

    public init(
        windowDays: Int = 7,
        days: [WellnessDayStats],
        completed: Int,
        skipped: Int,
        snoozed: Int
    ) {
        self.windowDays = max(1, windowDays)
        self.days = days
        self.completed = max(0, completed)
        self.skipped = max(0, skipped)
        self.snoozed = max(0, snoozed)
    }

    public var totalEvents: Int { completed + skipped + snoozed }

    /// Compliance rate in 0.0...1.0 (`completed / (completed + skipped + snoozed)`).
    /// Returns `nil` when there are no recorded break events in the window.
    public var complianceRate: Double? {
        guard totalEvents > 0 else { return nil }
        return Double(completed) / Double(totalEvents)
    }

    /// Rounded whole-percent compliance rate in 0...100, or `nil` when there are no recorded events.
    public var compliancePercent: Int? {
        guard let rate = complianceRate else { return nil }
        return Int((rate * 100.0).rounded())
    }

    public var hasData: Bool { totalEvents > 0 }
}

public enum WellnessComplianceAggregator {
    public static let defaultWindowDays = 7

    /// Aggregates break events for the recent `windowDays` ending on `now` in `calendar`'s timezone.
    /// Entries outside the window (older or future) are excluded, and duplicate `dateKey` rows are merged.
    public static func aggregate(
        history: [WellnessDayStats],
        endingOn now: Date = Date(),
        windowDays: Int = defaultWindowDays,
        calendar: Calendar = .current
    ) -> WellnessWeeklyComplianceStats {
        let safeWindow = max(1, windowDays)
        let series = WellnessDayHistory.paddedSeries(
            from: history,
            endingOn: now,
            count: safeWindow,
            calendar: calendar
        )
        let completed = series.reduce(0) { $0 + $1.completed }
        let skipped = series.reduce(0) { $0 + $1.skipped }
        let snoozed = series.reduce(0) { $0 + $1.snoozed }
        return WellnessWeeklyComplianceStats(
            windowDays: safeWindow,
            days: series,
            completed: completed,
            skipped: skipped,
            snoozed: snoozed
        )
    }

    /// Convenience helper for calculating a compliance rate directly from counts.
    public static func complianceRate(completed: Int, skipped: Int, snoozed: Int) -> Double? {
        let c = max(0, completed)
        let sk = max(0, skipped)
        let sn = max(0, snoozed)
        let total = c + sk + sn
        guard total > 0 else { return nil }
        return Double(c) / Double(total)
    }

    /// Detects whether `now` falls on a different local calendar day in `calendar`'s timezone
    /// than `previousKey` (useful across midnight rollovers and timezone changes).
    public static func didDayKeyChange(
        previousKey: String,
        at now: Date,
        calendar: Calendar
    ) -> Bool {
        WellnessDayHistory.dayKey(for: now, calendar: calendar) != previousKey
    }
}
