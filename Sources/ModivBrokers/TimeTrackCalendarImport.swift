import Foundation

/// A finished calendar event from today paired with its remaining unlogged time intervals.
public struct TimeTrackCalendarCandidate: Identifiable, Sendable, Equatable {
    public let event: CalendarMeetingEvent
    public let unloggedIntervals: [DateInterval]
    public let eventDurationSeconds: Int
    public let unloggedSeconds: Int

    public var id: String { event.id }

    public var overlappedSeconds: Int {
        max(0, eventDurationSeconds - unloggedSeconds)
    }

    public init(
        event: CalendarMeetingEvent,
        unloggedIntervals: [DateInterval],
        eventDurationSeconds: Int,
        unloggedSeconds: Int
    ) {
        self.event = event
        self.unloggedIntervals = unloggedIntervals
        self.eventDurationSeconds = max(0, eventDurationSeconds)
        self.unloggedSeconds = max(0, unloggedSeconds)
    }
}

/// Pure, EventKit-free logic for turning finished calendar events into non-overlapping Time Tracker sessions.
public enum TimeTrackCalendarImportEngine {
    public static let calendarBundleID = "modiv.calendar"
    public static let defaultProjectTag = "회의"

    /// Sorts and merges overlapping or adjacent intervals.
    public static func mergeIntervals(_ intervals: [DateInterval]) -> [DateInterval] {
        let valid = intervals
            .filter { $0.duration > 0 }
            .sorted { lhs, rhs in
                if lhs.start != rhs.start { return lhs.start < rhs.start }
                return lhs.end < rhs.end
            }
        guard var current = valid.first else { return [] }
        var merged: [DateInterval] = []
        merged.reserveCapacity(valid.count)

        for next in valid.dropFirst() {
            if next.start <= current.end {
                let end = max(current.end, next.end)
                current = DateInterval(start: current.start, end: end)
            } else {
                merged.append(current)
                current = next
            }
        }
        merged.append(current)
        return merged
    }

    /// Returns the sub-intervals of `base` not covered by any interval in `blocked`.
    public static func subtractIntervals(
        from base: DateInterval,
        subtracting blocked: [DateInterval]
    ) -> [DateInterval] {
        guard base.duration > 0 else { return [] }
        let mergedBlocked = mergeIntervals(blocked)
        guard !mergedBlocked.isEmpty else { return [base] }

        var remaining: [DateInterval] = []
        var cursor = base.start

        for block in mergedBlocked {
            if block.end <= cursor {
                continue
            }
            if block.start >= base.end {
                break
            }
            if block.start > cursor {
                let pieceEnd = min(block.start, base.end)
                if pieceEnd > cursor {
                    remaining.append(DateInterval(start: cursor, end: pieceEnd))
                }
            }
            if block.end > cursor {
                cursor = min(block.end, base.end)
            }
            if cursor >= base.end {
                break
            }
        }

        if cursor < base.end {
            remaining.append(DateInterval(start: cursor, end: base.end))
        }
        return remaining
    }

    /// Returns finished events overlapping today that have not been imported yet and still have unlogged time.
    /// Excludes all-day, canceled, declined, ongoing/future, already-imported, and fully-overlapped events.
    public static func finishedUnloggedCandidates(
        events: [CalendarMeetingEvent],
        existingSessions: [ActivitySession],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [TimeTrackCalendarCandidate] {
        let dayStart = calendar.startOfDay(for: referenceDate)
        let dayInterval = calendar.dateInterval(of: .day, for: referenceDate)
            ?? DateInterval(start: dayStart, duration: 86_400)

        let importedEventIDs = Set(
            existingSessions.compactMap { session -> String? in
                guard let id = session.calendarEventID, !id.isEmpty else { return nil }
                return id
            }
        )
        let blockedIntervals = sessionIntervals(from: existingSessions)

        var seenEventIDs: Set<String> = []
        var candidates: [TimeTrackCalendarCandidate] = []

        for event in events {
            guard isEligibleBaseEvent(event) else { continue }
            guard event.endDate <= referenceDate else { continue }
            guard !importedEventIDs.contains(event.id) else { continue }
            guard seenEventIDs.insert(event.id).inserted else { continue }

            guard let clipped = clippedInterval(
                start: event.startDate,
                end: event.endDate,
                within: dayInterval
            ) else { continue }

            let eventSecs = wholeSeconds(for: clipped)
            guard eventSecs > 0 else { continue }

            let unloggedSlices = subtractIntervals(from: clipped, subtracting: blockedIntervals)
                .filter { wholeSeconds(for: $0) > 0 }
            let unloggedSecs = unloggedSlices.reduce(0) { $0 + wholeSeconds(for: $1) }
            guard unloggedSecs > 0 else { continue }

            candidates.append(
                TimeTrackCalendarCandidate(
                    event: event,
                    unloggedIntervals: unloggedSlices,
                    eventDurationSeconds: eventSecs,
                    unloggedSeconds: unloggedSecs
                )
            )
        }

        return candidates.sorted { lhs, rhs in
            if lhs.event.startDate != rhs.event.startDate {
                return lhs.event.startDate < rhs.event.startDate
            }
            return lhs.event.id < rhs.event.id
        }
    }

    /// Converts a single calendar event into non-overlapping `ActivitySession` entries.
    /// Returns an empty array if the event is excluded, already imported, or fully covered by tracked time.
    public static func buildSessions(
        for event: CalendarMeetingEvent,
        existingSessions: [ActivitySession],
        category: ActivityCategory = .communication,
        projectTag: String = defaultProjectTag,
        referenceDate: Date? = nil,
        calendar: Calendar? = nil
    ) -> [ActivitySession] {
        guard isEligibleBaseEvent(event) else { return [] }
        if existingSessions.contains(where: { $0.calendarEventID == event.id }) {
            return []
        }

        let targetInterval: DateInterval
        if let ref = referenceDate, let cal = calendar {
            guard event.endDate <= ref else { return [] }
            let dayStart = cal.startOfDay(for: ref)
            let dayInterval = cal.dateInterval(of: .day, for: ref)
                ?? DateInterval(start: dayStart, duration: 86_400)
            guard let clipped = clippedInterval(
                start: event.startDate,
                end: event.endDate,
                within: dayInterval
            ) else { return [] }
            targetInterval = clipped
        } else {
            targetInterval = DateInterval(start: event.startDate, end: event.endDate)
        }

        let blocked = sessionIntervals(from: existingSessions)
        let slices = subtractIntervals(from: targetInterval, subtracting: blocked)
        let cleanTitle = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let appName = cleanTitle.isEmpty ? "Calendar Event" : cleanTitle
        let cleanTag = projectTag.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTag = cleanTag.isEmpty ? defaultProjectTag : cleanTag

        return slices.compactMap { slice in
            let secs = wholeSeconds(for: slice)
            guard secs > 0 else { return nil }
            return ActivitySession(
                bundleID: calendarBundleID,
                appName: appName,
                category: category,
                projectTag: finalTag,
                startedAt: slice.start,
                durationSeconds: secs,
                isManual: true,
                note: event.calendarName,
                calendarEventID: event.id
            )
        }
    }

    private static func isEligibleBaseEvent(_ event: CalendarMeetingEvent) -> Bool {
        !event.id.isEmpty
            && !event.isAllDay
            && !event.isCanceled
            && !event.isDeclined
            && event.endDate > event.startDate
    }

    private static func clippedInterval(
        start: Date,
        end: Date,
        within bounds: DateInterval
    ) -> DateInterval? {
        let s = max(start, bounds.start)
        let e = min(end, bounds.end)
        guard e > s else { return nil }
        return DateInterval(start: s, end: e)
    }

    private static func sessionIntervals(from sessions: [ActivitySession]) -> [DateInterval] {
        sessions.compactMap { session in
            guard session.durationSeconds > 0 else { return nil }
            return DateInterval(start: session.startedAt, duration: Double(session.durationSeconds))
        }
    }

    private static func wholeSeconds(for interval: DateInterval) -> Int {
        max(0, Int(interval.duration.rounded()))
    }
}
