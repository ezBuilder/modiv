import Foundation

/// Pure remaining-time classification for menu bar previews and today's schedule rows.
public enum MeetingPreviewCountdown: Equatable, Sendable {
    case ongoing
    case inMinutes(Int)
    case inHours(hours: Int, minutes: Int)
    case inDays(Int)

    public static func compute(startDate: Date, endDate: Date, now: Date) -> MeetingPreviewCountdown? {
        guard endDate > now else { return nil }
        let delta = startDate.timeIntervalSince(now)
        if delta <= 0 {
            return .ongoing
        }
        let totalMinutes = Int(ceil(delta / 60.0))
        if totalMinutes < 60 {
            return .inMinutes(max(1, totalMinutes))
        }
        if totalMinutes < 24 * 60 {
            let hours = totalMinutes / 60
            let mins = totalMinutes % 60
            return .inHours(hours: hours, minutes: mins)
        }
        let days = totalMinutes / (24 * 60)
        return .inDays(max(1, days))
    }

    /// Compact ASCII suffix suitable for fixed-width menu bar pill rendering (`<= 6 chars`).
    public var compactMenuBarSuffix: String {
        switch self {
        case .ongoing:
            return "Now"
        case .inMinutes(let mins):
            return "\(mins)m"
        case .inHours(let hours, let mins):
            return mins == 0 ? "\(hours)h" : "\(hours)h\(mins)m"
        case .inDays(let days):
            return "\(days)d"
        }
    }
}

/// Pure, deterministic logic for the opt-in menu bar next-event preview and today's schedule list.
///
/// Privacy & network guarantee:
/// - Foundation-only pure functions.
/// - Never writes to disk, never persists event content, and performs zero network calls.
public enum MeetingMenuBarPreviewLogic {
    public static let maxMenuBarBadgeLength = 24
    public static let defaultPreviewEnabled = false
    public static let menuBarPreviewKVKey = "menu_bar_preview_enabled"

    /// Returns the half-open local day interval `[startOfDay, startOfNextDay)` for `now` in `calendar`.
    /// Uses `Calendar.date(byAdding: .day, value: 1, to:)` so DST transitions (23h/25h days) stay exact.
    public static func todayInterval(for now: Date, calendar: Calendar = .current) -> DateInterval {
        let dayStart = calendar.startOfDay(for: now)
        let nextDayStart = calendar.date(byAdding: .day, value: 1, to: dayStart)
            ?? dayStart.addingTimeInterval(86_400)
        return DateInterval(start: dayStart, end: max(dayStart, nextDayStart))
    }

    /// Selects the next eligible timed (non-all-day) event for the menu bar preview.
    public static func nextTimedEvent(
        events: [CalendarMeetingEvent],
        selection: CalendarSelectionConfig = .allEnabled,
        now: Date,
        withinHours: Int = 24
    ) -> CalendarMeetingEvent? {
        let horizon = withinHours > 0 ? now.addingTimeInterval(TimeInterval(withinHours) * 3600.0) : nil
        return events
            .filter { ev in
                guard !ev.isAllDay else { return false }
                guard !ev.isCanceled else { return false }
                guard !ev.isDeclined else { return false }
                guard selection.isEnabled(calendarID: ev.calendarID) else { return false }
                guard ev.endDate > now else { return false }
                if let horizon, ev.startDate > horizon {
                    return false
                }
                return true
            }
            .sorted { lhs, rhs in
                if lhs.startDate != rhs.startDate {
                    return lhs.startDate < rhs.startDate
                }
                if lhs.endDate != rhs.endDate {
                    return lhs.endDate < rhs.endDate
                }
                return lhs.id < rhs.id
            }
            .first
    }

    /// Formats the compact menu bar badge text (`<= 24 chars`).
    /// Returns an empty string when disabled (default off), unauthorized, or when no upcoming timed event exists.
    public static func menuBarBadgeText(
        enabled: Bool,
        isAuthorized: Bool,
        events: [CalendarMeetingEvent],
        selection: CalendarSelectionConfig = .allEnabled,
        now: Date,
        withinHours: Int = 24,
        fallbackTitle: String = "Meeting"
    ) -> String {
        guard enabled, isAuthorized else { return "" }
        guard let next = nextTimedEvent(
            events: events,
            selection: selection,
            now: now,
            withinHours: withinHours
        ) else {
            return ""
        }
        guard let countdown = MeetingPreviewCountdown.compute(
            startDate: next.startDate,
            endDate: next.endDate,
            now: now
        ) else {
            return ""
        }

        let suffix = countdown.compactMenuBarSuffix
        let rawTitle = next.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = rawTitle.isEmpty ? fallbackTitle : rawTitle
        let maxTitleLen = max(1, maxMenuBarBadgeLength - suffix.count - 1)
        let clippedTitle = String(title.prefix(maxTitleLen)).trimmingCharacters(in: .whitespacesAndNewlines)
        let safeTitle = clippedTitle.isEmpty ? String(fallbackTitle.prefix(maxTitleLen)) : clippedTitle
        let combined = "\(safeTitle) \(suffix)"
        return String(combined.prefix(maxMenuBarBadgeLength))
    }

    /// Returns today's schedule overlapping `[startOfDay, startOfNextDay)` in `calendar`.
    /// All-day events are kept and sorted ahead of timed events; canceled/declined/unselected events are excluded.
    public static func todaySchedule(
        events: [CalendarMeetingEvent],
        selection: CalendarSelectionConfig = .allEnabled,
        now: Date,
        calendar: Calendar = .current
    ) -> [CalendarMeetingEvent] {
        let day = todayInterval(for: now, calendar: calendar)
        let dayStart = day.start
        let nextDayStart = day.end

        var seen = Set<MeetingOccurrenceKey>()
        return events
            .filter { ev in
                guard !ev.isCanceled else { return false }
                guard !ev.isDeclined else { return false }
                guard selection.isEnabled(calendarID: ev.calendarID) else { return false }
                let overlapsDay: Bool
                if ev.endDate <= ev.startDate {
                    overlapsDay = (ev.startDate >= dayStart && ev.startDate < nextDayStart)
                } else {
                    overlapsDay = (ev.endDate > dayStart && ev.startDate < nextDayStart)
                }
                guard overlapsDay else { return false }
                return seen.insert(MeetingOccurrenceKey(event: ev)).inserted
            }
            .sorted { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay {
                    return lhs.isAllDay && !rhs.isAllDay
                }
                if lhs.startDate != rhs.startDate {
                    return lhs.startDate < rhs.startDate
                }
                if lhs.endDate != rhs.endDate {
                    return lhs.endDate < rhs.endDate
                }
                return lhs.id < rhs.id
            }
    }

    /// Deduplicates overlapping event snapshots (for example, `todayEvents + upcomingEvents`) by occurrence key.
    public static func deduplicate(_ events: [CalendarMeetingEvent]) -> [CalendarMeetingEvent] {
        var seen = Set<MeetingOccurrenceKey>()
        var result: [CalendarMeetingEvent] = []
        result.reserveCapacity(events.count)
        for ev in events {
            if seen.insert(MeetingOccurrenceKey(event: ev)).inserted {
                result.append(ev)
            }
        }
        return result
    }

    /// Formats a 24-hour clock range (`HH:mm – HH:mm`) respecting the provided calendar/time zone.
    public static func timeRangeText(
        for event: CalendarMeetingEvent,
        allDayLabel: String,
        calendar: Calendar = .current
    ) -> String {
        if event.isAllDay { return allDayLabel }
        let fmt = DateFormatter()
        fmt.calendar = calendar
        fmt.timeZone = calendar.timeZone
        fmt.dateFormat = "HH:mm"
        return "\(fmt.string(from: event.startDate)) – \(fmt.string(from: event.endDate))"
    }
}
