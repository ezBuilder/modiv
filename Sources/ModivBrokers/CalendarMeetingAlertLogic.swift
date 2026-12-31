import Foundation

/// Lightweight, privacy-safe descriptor for a macOS Calendar source.
public struct CalendarDescriptor: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let sourceTitle: String
    public let colorHex: String

    public init(id: String, title: String, sourceTitle: String = "", colorHex: String = "#0A84FF") {
        self.id = id
        self.title = title
        self.sourceTitle = sourceTitle
        self.colorHex = colorHex
    }
}

/// Denylist-based calendar selection configuration.
///
/// Storing excluded calendar IDs guarantees:
/// 1. Default state (empty set) enables every calendar.
/// 2. Newly added calendars are automatically enabled without migration.
/// 3. Disappeared calendar IDs are harmlessly ignored and safely pruned on reconcile.
/// 4. Disabling every available calendar produces an empty event set (never falls back to all calendars).
public struct CalendarSelectionConfig: Equatable, Codable, Sendable {
    public var excludedCalendarIDs: Set<String>

    public static let allEnabled = CalendarSelectionConfig(excludedCalendarIDs: [])

    public init(excludedCalendarIDs: Set<String> = []) {
        self.excludedCalendarIDs = excludedCalendarIDs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.excludedCalendarIDs = try container.decodeIfPresent(Set<String>.self, forKey: .excludedCalendarIDs) ?? []
    }

    public func isEnabled(calendarID: String) -> Bool {
        guard !calendarID.isEmpty else { return true }
        return !excludedCalendarIDs.contains(calendarID)
    }

    public mutating func setEnabled(_ enabled: Bool, for calendarID: String) {
        guard !calendarID.isEmpty else { return }
        if enabled {
            excludedCalendarIDs.remove(calendarID)
        } else {
            excludedCalendarIDs.insert(calendarID)
        }
    }

    public mutating func enableAll() {
        excludedCalendarIDs.removeAll()
    }

    public mutating func disableAll(availableCalendarIDs: [String]) {
        excludedCalendarIDs = Set(availableCalendarIDs.filter { !$0.isEmpty })
    }

    /// Prunes calendar IDs that no longer exist on the system while preserving user exclusions for active calendars.
    /// Newly added calendars are absent from `excludedCalendarIDs`, so they remain enabled automatically.
    @discardableResult
    public mutating func reconcile(availableCalendarIDs: Set<String>) -> Bool {
        let cleaned = excludedCalendarIDs.intersection(availableCalendarIDs)
        if cleaned != excludedCalendarIDs {
            excludedCalendarIDs = cleaned
            return true
        }
        return false
    }

    public func enabledCount(in available: [CalendarDescriptor]) -> Int {
        available.filter { isEnabled(calendarID: $0.id) }.count
    }

    public func matchingCalendarIDs(from availableIDs: [String]) -> [String] {
        availableIDs.filter { isEnabled(calendarID: $0) }
    }

    public func filter(events: [CalendarMeetingEvent]) -> [CalendarMeetingEvent] {
        events.filter { isEnabled(calendarID: $0.calendarID) }
    }
}

/// Uniquely identifies a specific occurrence of a meeting event by `(eventID, startEpoch)`.
///
/// Using both `eventID` and `startDate` ensures:
/// - Recurring event occurrences sharing the same identifier alert independently.
/// - Rescheduled events whose start time changes get a new occurrence key and re-alert cleanly.
public struct MeetingOccurrenceKey: Hashable, Codable, Sendable {
    public let eventID: String
    public let startEpoch: Int

    public init(eventID: String, startDate: Date) {
        self.eventID = eventID
        self.startEpoch = Int(startDate.timeIntervalSince1970.rounded())
    }

    public init(event: CalendarMeetingEvent) {
        self.init(eventID: event.id, startDate: event.startDate)
    }
}

/// Pure, deterministic pre-meeting alert evaluation engine.
///
/// Handles:
/// - Snooze expiration re-alerting even after `startDate + 60s` while the meeting is still ongoing (`now < endDate`).
/// - Multiple simultaneous meetings returned in a single deterministic batch.
/// - Recurring event occurrences and rescheduled start times via `MeetingOccurrenceKey`.
/// - System sleep/wake suppression for meetings that started or ended while asleep.
/// - Filtering out all-day, canceled, declined, and unselected-calendar events.
public struct MeetingAlertEngine: Sendable {
    public var alertLeadMinutes: Int
    public var graceAfterStartSeconds: TimeInterval

    public private(set) var alertedKeys: Set<MeetingOccurrenceKey> = []
    public private(set) var dismissedKeys: Set<MeetingOccurrenceKey> = []
    public private(set) var snoozedUntilByKey: [MeetingOccurrenceKey: Date] = [:]

    /// Tracks the most recently evaluated occurrence key for a given `eventID` so legacy ID-only snooze/dismiss calls
    /// still target the exact occurrence without leaking to future recurrences.
    private var lastSeenKeyByEventID: [String: MeetingOccurrenceKey] = [:]
    private var pendingLegacySnoozeByEventID: [String: Date] = [:]
    private var pendingLegacyDismissEventIDs: Set<String> = []

    public private(set) var lastSleepDate: Date?
    public private(set) var lastWakeDate: Date?

    public init(alertLeadMinutes: Int = 1, graceAfterStartSeconds: TimeInterval = 60) {
        self.alertLeadMinutes = max(1, alertLeadMinutes)
        self.graceAfterStartSeconds = max(0, graceAfterStartSeconds)
    }

    public mutating func recordSystemWillSleep(at date: Date) {
        lastSleepDate = date
    }

    public mutating func recordSystemDidWake(at date: Date) {
        lastWakeDate = date
    }

    public mutating func snooze(event: CalendarMeetingEvent, minutes: Int = 5, now: Date) {
        let key = MeetingOccurrenceKey(event: event)
        snooze(key: key, minutes: minutes, now: now)
    }

    public mutating func snooze(key: MeetingOccurrenceKey, minutes: Int = 5, now: Date) {
        let until = now.addingTimeInterval(TimeInterval(max(1, minutes) * 60))
        snoozedUntilByKey[key] = until
        alertedKeys.remove(key)
        dismissedKeys.remove(key)
        lastSeenKeyByEventID[key.eventID] = key
    }

    public mutating func snooze(eventID: String, minutes: Int = 5, now: Date) {
        let until = now.addingTimeInterval(TimeInterval(max(1, minutes) * 60))
        if let knownKey = lastSeenKeyByEventID[eventID] {
            snoozedUntilByKey[knownKey] = until
            alertedKeys.remove(knownKey)
            dismissedKeys.remove(knownKey)
        } else {
            pendingLegacySnoozeByEventID[eventID] = until
            alertedKeys = alertedKeys.filter { $0.eventID != eventID }
            dismissedKeys = dismissedKeys.filter { $0.eventID != eventID }
        }
    }

    public mutating func dismiss(event: CalendarMeetingEvent) {
        let key = MeetingOccurrenceKey(event: event)
        dismiss(key: key)
    }

    public mutating func dismiss(key: MeetingOccurrenceKey) {
        dismissedKeys.insert(key)
        alertedKeys.insert(key)
        snoozedUntilByKey.removeValue(forKey: key)
        lastSeenKeyByEventID[key.eventID] = key
    }

    public mutating func dismiss(eventID: String) {
        if let knownKey = lastSeenKeyByEventID[eventID] {
            dismiss(key: knownKey)
        } else {
            pendingLegacyDismissEventIDs.insert(eventID)
        }
        pendingLegacySnoozeByEventID.removeValue(forKey: eventID)
    }

    public mutating func reset() {
        alertedKeys.removeAll()
        dismissedKeys.removeAll()
        snoozedUntilByKey.removeAll()
        lastSeenKeyByEventID.removeAll()
        pendingLegacySnoozeByEventID.removeAll()
        pendingLegacyDismissEventIDs.removeAll()
        lastSleepDate = nil
        lastWakeDate = nil
    }

    /// Evaluates all events and returns every meeting occurrence that is due to alert at `now`.
    public mutating func evaluateDueEvents(
        events: [CalendarMeetingEvent],
        selection: CalendarSelectionConfig = .allEnabled,
        now: Date
    ) -> [CalendarMeetingEvent] {
        let leadSec = TimeInterval(max(1, alertLeadMinutes) * 60)

        let eligible = events
            .filter { ev in
                guard !ev.isAllDay else { return false }
                guard !ev.isCanceled else { return false }
                guard !ev.isDeclined else { return false }
                guard selection.isEnabled(calendarID: ev.calendarID) else { return false }
                // Never alert for meetings that have already ended (including after wake from sleep).
                guard now < ev.endDate else { return false }
                return true
            }
            .sorted { lhs, rhs in
                if lhs.startDate != rhs.startDate {
                    return lhs.startDate < rhs.startDate
                }
                return lhs.id < rhs.id
            }

        var due: [CalendarMeetingEvent] = []

        for ev in eligible {
            let key = MeetingOccurrenceKey(event: ev)

            // Bind any legacy ID-only actions that arrived before this occurrence was seen.
            if pendingLegacyDismissEventIDs.remove(ev.id) != nil {
                dismissedKeys.insert(key)
                alertedKeys.insert(key)
                snoozedUntilByKey.removeValue(forKey: key)
                lastSeenKeyByEventID[ev.id] = key
                continue
            }
            if let legacySnoozeUntil = pendingLegacySnoozeByEventID.removeValue(forKey: ev.id) {
                snoozedUntilByKey[key] = legacySnoozeUntil
                alertedKeys.remove(key)
                lastSeenKeyByEventID[ev.id] = key
            }

            if dismissedKeys.contains(key) || alertedKeys.contains(key) {
                continue
            }

            if let snoozeUntil = snoozedUntilByKey[key] {
                if now < snoozeUntil {
                    continue
                }
                // If the snooze expired while the system was asleep, suppress stale wake burst.
                if let wake = lastWakeDate, let sleep = lastSleepDate, wake >= sleep, snoozeUntil < wake {
                    dismissedKeys.insert(key)
                    snoozedUntilByKey.removeValue(forKey: key)
                    continue
                }
                // Snooze expired while awake and meeting has not ended (`now < ev.endDate` verified above).
                due.append(ev)
                alertedKeys.insert(key)
                snoozedUntilByKey.removeValue(forKey: key)
                lastSeenKeyByEventID[ev.id] = key
                continue
            }

            // If the meeting already started while the Mac was asleep, suppress stale post-wake alert.
            if let wake = lastWakeDate, let sleep = lastSleepDate, wake >= sleep, ev.startDate < wake {
                dismissedKeys.insert(key)
                continue
            }

            let delta = ev.startDate.timeIntervalSince(now)
            if delta <= leadSec && delta >= -graceAfterStartSeconds {
                due.append(ev)
                alertedKeys.insert(key)
                lastSeenKeyByEventID[ev.id] = key
            }
        }

        return due
    }
}

/// Pure helper for managing the active meeting alert batch shown in the floating overlay.
/// Ensures incoming simultaneous meetings merge cleanly without overwriting existing un-dismissed alerts.
public enum MeetingAlertBatchMerger {
    public static func merge(
        existing: [CalendarMeetingEvent],
        incoming: [CalendarMeetingEvent]
    ) -> [CalendarMeetingEvent] {
        var result = existing
        var seen = Set(existing.map { MeetingOccurrenceKey(event: $0) })
        for event in incoming {
            let key = MeetingOccurrenceKey(event: event)
            if seen.insert(key).inserted {
                result.append(event)
            }
        }
        return result.sorted { lhs, rhs in
            if lhs.startDate != rhs.startDate {
                return lhs.startDate < rhs.startDate
            }
            return lhs.id < rhs.id
        }
    }

    public static func removing(
        event: CalendarMeetingEvent,
        from existing: [CalendarMeetingEvent]
    ) -> [CalendarMeetingEvent] {
        let targetKey = MeetingOccurrenceKey(event: event)
        return existing.filter { MeetingOccurrenceKey(event: $0) != targetKey }
    }
}
