import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class TimeTrackCalendarImportRound91Tests: XCTestCase {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    func testFiltersAllDayCanceledDeclinedOngoingFutureAndOtherDay() {
        let now = date(2027, 1, 2, 15, 0)
        let events: [CalendarMeetingEvent] = [
            CalendarMeetingEvent(id: "ok-1", title: "Standup", startDate: date(2027, 1, 2, 9, 0), endDate: date(2027, 1, 2, 9, 30), calendarName: "Work"),
            CalendarMeetingEvent(id: "all-day", title: "Holiday", startDate: date(2027, 1, 2, 0, 0), endDate: date(2027, 1, 3, 0, 0), isAllDay: true, calendarName: "Work"),
            CalendarMeetingEvent(id: "canceled", title: "Canceled Sync", startDate: date(2027, 1, 2, 10, 0), endDate: date(2027, 1, 2, 10, 30), calendarName: "Work", isCanceled: true),
            CalendarMeetingEvent(id: "declined", title: "Declined Sync", startDate: date(2027, 1, 2, 11, 0), endDate: date(2027, 1, 2, 11, 30), calendarName: "Work", isDeclined: true),
            CalendarMeetingEvent(id: "ongoing", title: "Now Meeting", startDate: date(2027, 1, 2, 14, 30), endDate: date(2027, 1, 2, 15, 30), calendarName: "Work"),
            CalendarMeetingEvent(id: "future", title: "Later Sync", startDate: date(2027, 1, 2, 16, 0), endDate: date(2027, 1, 2, 17, 0), calendarName: "Work"),
            CalendarMeetingEvent(id: "yesterday", title: "Old Sync", startDate: date(2027, 1, 1, 10, 0), endDate: date(2027, 1, 1, 11, 0), calendarName: "Work")
        ]

        let candidates = TimeTrackCalendarImportEngine.finishedUnloggedCandidates(
            events: events,
            existingSessions: [],
            referenceDate: now,
            calendar: calendar
        )
        XCTAssertEqual(candidates.map(\.id), ["ok-1"])
        XCTAssertEqual(candidates.first?.unloggedSeconds, 1_800)
        XCTAssertEqual(candidates.first?.overlappedSeconds, 0)
    }

    func testPreventsDuplicateImportAndDoubleCountingOnOverlap() {
        let now = date(2027, 1, 2, 18, 0)
        let splitEvent = CalendarMeetingEvent(
            id: "ev-split",
            title: "Design Review",
            startDate: date(2027, 1, 2, 10, 0),
            endDate: date(2027, 1, 2, 11, 0),
            calendarName: "Product"
        )
        let fullyCoveredEvent = CalendarMeetingEvent(
            id: "ev-covered",
            title: "Already Tracked",
            startDate: date(2027, 1, 2, 13, 0),
            endDate: date(2027, 1, 2, 13, 30),
            calendarName: "Product"
        )
        let trackedSessions = [
            // Covers 10:15 - 10:35 inside ev-split (leaves 10:00-10:15 = 900s and 10:35-11:00 = 1500s)
            ActivitySession(bundleID: "com.figma.Desktop", appName: "Figma", category: .design, projectTag: "UI 디자인", startedAt: date(2027, 1, 2, 10, 15), durationSeconds: 1_200),
            // Covers entire ev-covered
            ActivitySession(bundleID: "us.zoom.xos", appName: "Zoom", category: .communication, projectTag: "회의", startedAt: date(2027, 1, 2, 12, 50), durationSeconds: 3_000)
        ]

        let candidates = TimeTrackCalendarImportEngine.finishedUnloggedCandidates(
            events: [splitEvent, fullyCoveredEvent],
            existingSessions: trackedSessions,
            referenceDate: now,
            calendar: calendar
        )
        XCTAssertEqual(candidates.map(\.id), ["ev-split"])
        XCTAssertEqual(candidates[0].eventDurationSeconds, 3_600)
        XCTAssertEqual(candidates[0].unloggedSeconds, 2_400)
        XCTAssertEqual(candidates[0].overlappedSeconds, 1_200)
        XCTAssertEqual(candidates[0].unloggedIntervals.count, 2)

        let built = TimeTrackCalendarImportEngine.buildSessions(
            for: splitEvent,
            existingSessions: trackedSessions,
            referenceDate: now,
            calendar: calendar
        )
        XCTAssertEqual(built.count, 2)
        XCTAssertEqual(built.map(\.durationSeconds), [900, 1_500])
        XCTAssertTrue(built.allSatisfy { $0.calendarEventID == "ev-split" && $0.isManual })

        // Re-importing the same event produces zero sessions
        let duplicate = TimeTrackCalendarImportEngine.buildSessions(
            for: splitEvent,
            existingSessions: trackedSessions + built,
            referenceDate: now,
            calendar: calendar
        )
        XCTAssertTrue(duplicate.isEmpty)
    }

    func testBrokerDefaultsOffOverlappingBatchPersistenceAndUndo() {
        let now = date(2027, 1, 2, 18, 0)
        let broker = TimeTrackerBroker()
        XCTAssertFalse(broker.calendarEventImportEnabled())

        let evA = CalendarMeetingEvent(id: "ev-a", title: "Planning", startDate: date(2027, 1, 2, 9, 0), endDate: date(2027, 1, 2, 10, 0), calendarName: "Work")
        let evB = CalendarMeetingEvent(id: "ev-b", title: "Retro", startDate: date(2027, 1, 2, 9, 30), endDate: date(2027, 1, 2, 10, 30), calendarName: "Work")

        // Pass evA twice plus overlapping evB in a single batch
        let first = broker.importCalendarEvents([evA, evA, evB], referenceDate: now, calendar: calendar)
        XCTAssertEqual(first.addedEventCount, 2)
        // Total union of 09:00-10:00 and 09:30-10:30 is 90 minutes (5400s), never 120 minutes
        XCTAssertEqual(first.addedSeconds, 5_400)
        XCTAssertEqual(broker.currentSessions().reduce(0) { $0 + $1.durationSeconds }, 5_400)

        // Importing again adds nothing
        let second = broker.importCalendarEvents([evA, evB], referenceDate: now, calendar: calendar)
        XCTAssertEqual(second.addedEventCount, 0)
        XCTAssertEqual(second.addedSeconds, 0)

        broker.setCalendarEventImportEnabled(true)
        let restored = TimeTrackerBroker()
        if case .loaded = restored.importJSON(broker.exportJSON()) {
            XCTAssertTrue(restored.calendarEventImportEnabled())
            XCTAssertTrue(restored.currentSessions().contains { $0.calendarEventID == "ev-a" })
            XCTAssertTrue(restored.currentSessions().contains { $0.calendarEventID == "ev-b" })
            XCTAssertEqual(restored.currentSessions().reduce(0) { $0 + $1.durationSeconds }, 5_400)
        } else {
            XCTFail("Expected .loaded")
        }

        // Legacy JSON without calendarEventImportEnabled keeps default OFF
        let legacy = TimeTrackerBroker()
        _ = legacy.importJSON(#"{"version":2,"dailyBuckets":{},"rules":[],"isTracking":true,"retentionDays":365,"idleCutoffSeconds":120}"#)
        XCTAssertFalse(legacy.calendarEventImportEnabled())

        // Undo removes imported calendar sessions
        XCTAssertEqual(broker.undoLastMutation(), .calendarImport)
        XCTAssertTrue(broker.currentSessions().isEmpty)
    }

    func testTenLanguageLocalizationCompleteness() {
        let keys = [
            "timetrack.calendar_toggle.title",
            "timetrack.calendar_toggle.subtitle",
            "timetrack.calendar_toggle.permission_required",
            "timetrack.calendar_toggle.request_permission",
            "timetrack.calendar.section_title",
            "timetrack.calendar.refresh",
            "timetrack.calendar.select_all",
            "timetrack.calendar.clear_selection",
            "timetrack.calendar.add_selected",
            "timetrack.calendar.empty",
            "timetrack.calendar.overlap_note",
            "timetrack.calendar.toast_added",
            "timetrack.calendar.toast_none_added"
        ]
        for lang in ResolvedLanguage.allCases {
            let table = L10nTimeTrackCalendarTables.table(for: lang)
            for key in keys {
                XCTAssertFalse((table[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Missing \(key) for \(lang)")
            }
        }
    }
}
