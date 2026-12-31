import Foundation
import ModivBrokers
import ModivCore
import XCTest

final class MeetingRound15Tests: XCTestCase {

    // MARK: - 1. Legacy JSON Decode Compatibility

    func testLegacyCalendarMeetingEventAndSelectionDecode() throws {
        // Legacy CalendarMeetingEvent JSON without `isCanceled` / `isDeclined` fields.
        let legacyEventJSON = """
        {
          "id": "legacy-evt-1",
          "title": "Architecture Review",
          "startDate": 757382400,
          "endDate": 757384200,
          "isAllDay": false,
          "calendarName": "Work",
          "calendarID": "cal-work",
          "location": "Room 4A"
        }
        """
        let decoded = try JSONDecoder().decode(CalendarMeetingEvent.self, from: Data(legacyEventJSON.utf8))
        XCTAssertEqual(decoded.id, "legacy-evt-1")
        XCTAssertEqual(decoded.calendarID, "cal-work")
        XCTAssertFalse(decoded.isCanceled)
        XCTAssertFalse(decoded.isDeclined)

        // Legacy / empty CalendarSelectionConfig JSON defaults to all enabled.
        let emptySelection = try JSONDecoder().decode(CalendarSelectionConfig.self, from: Data("{}".utf8))
        XCTAssertTrue(emptySelection.excludedCalendarIDs.isEmpty)
        XCTAssertTrue(emptySelection.isEnabled(calendarID: "cal-work"))
    }

    // MARK: - 2. Alert Accuracy (가)~(바)

    func testSnoozedMeetingReAlertsAfterStartPlus60SecondsWhileOngoing() {
        var engine = MeetingAlertEngine(alertLeadMinutes: 1)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let event = CalendarMeetingEvent(
            id: "evt-snooze",
            title: "Design Critique",
            startDate: base.addingTimeInterval(60),      // T + 1m
            endDate: base.addingTimeInterval(1860),      // T + 31m
            calendarName: "Work",
            calendarID: "cal-work"
        )

        // Initial alert at T+0 (1 minute before start).
        let first = engine.evaluateDueEvents(events: [event], now: base)
        XCTAssertEqual(first.map(\.id), ["evt-snooze"])

        // User snoozes for 5 minutes at T+0 -> snoozed until T+5m (which is 4 minutes AFTER start!).
        engine.snooze(event: event, minutes: 5, now: base)

        // Still snoozed at T+3m -> no alert.
        XCTAssertTrue(engine.evaluateDueEvents(events: [event], now: base.addingTimeInterval(180)).isEmpty)

        // Snooze expires at T+5m (startDate + 240s, > 60s grace, but meeting ends at T+31m) -> MUST re-alert!
        let reAlerted = engine.evaluateDueEvents(events: [event], now: base.addingTimeInterval(300))
        XCTAssertEqual(reAlerted.map(\.id), ["evt-snooze"])

        // Subsequent poll 15s later -> no duplicate alert.
        XCTAssertTrue(engine.evaluateDueEvents(events: [event], now: base.addingTimeInterval(315)).isEmpty)

        // If snoozed past meeting endDate -> never alerts after meeting has ended.
        engine.snooze(event: event, minutes: 30, now: base.addingTimeInterval(315))
        XCTAssertTrue(engine.evaluateDueEvents(events: [event], now: base.addingTimeInterval(2200)).isEmpty)
    }

    func testTwoSimultaneousMeetingsBothAlertWithoutOverwriting() {
        var engine = MeetingAlertEngine(alertLeadMinutes: 1)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let m1 = CalendarMeetingEvent(
            id: "evt-a",
            title: "Product Sync",
            startDate: now.addingTimeInterval(45),
            endDate: now.addingTimeInterval(1845),
            calendarName: "Work",
            calendarID: "cal-work"
        )
        let m2 = CalendarMeetingEvent(
            id: "evt-b",
            title: "Client Demo",
            startDate: now.addingTimeInterval(45),
            endDate: now.addingTimeInterval(1845),
            calendarName: "Client",
            calendarID: "cal-client"
        )

        let due = engine.evaluateDueEvents(events: [m2, m1], now: now)
        XCTAssertEqual(due.map(\.id), ["evt-a", "evt-b"])

        // Batch merger merges sequentially arriving alerts without overwriting active ones.
        let batch1 = MeetingAlertBatchMerger.merge(existing: [], incoming: [m1])
        let batch2 = MeetingAlertBatchMerger.merge(existing: batch1, incoming: [m2])
        XCTAssertEqual(batch2.map(\.id), ["evt-a", "evt-b"])

        // Dismissing only m1 leaves m2 intact in the overlay.
        let afterDismissM1 = MeetingAlertBatchMerger.removing(event: m1, from: batch2)
        XCTAssertEqual(afterDismissM1.map(\.id), ["evt-b"])
    }

    func testRecurringOccurrencesWithSameEventIDAlertIndependently() {
        var engine = MeetingAlertEngine(alertLeadMinutes: 1)
        let day1 = Date(timeIntervalSince1970: 1_800_000_000)
        let day2 = day1.addingTimeInterval(86_400)

        let occ1 = CalendarMeetingEvent(
            id: "recurring-standup",
            title: "Daily Standup",
            startDate: day1.addingTimeInterval(60),
            endDate: day1.addingTimeInterval(960),
            calendarName: "Work",
            calendarID: "cal-work"
        )
        let occ2 = CalendarMeetingEvent(
            id: "recurring-standup",
            title: "Daily Standup",
            startDate: day2.addingTimeInterval(60),
            endDate: day2.addingTimeInterval(960),
            calendarName: "Work",
            calendarID: "cal-work"
        )

        XCTAssertEqual(engine.evaluateDueEvents(events: [occ1, occ2], now: day1).map(\.startDate), [occ1.startDate])
        engine.dismiss(event: occ1)
        XCTAssertTrue(engine.evaluateDueEvents(events: [occ1, occ2], now: day1.addingTimeInterval(15)).isEmpty)

        // Next day's occurrence with the same ID must alert cleanly!
        let nextDayDue = engine.evaluateDueEvents(events: [occ1, occ2], now: day2)
        XCTAssertEqual(nextDayDue.count, 1)
        XCTAssertEqual(nextDayDue.first?.startDate, occ2.startDate)
    }

    func testRescheduledEventReAlertsAtNewStartTime() {
        var engine = MeetingAlertEngine(alertLeadMinutes: 1)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let original = CalendarMeetingEvent(
            id: "evt-reschedule",
            title: "1:1 Sync",
            startDate: t0.addingTimeInterval(60),
            endDate: t0.addingTimeInterval(1860),
            calendarName: "Work",
            calendarID: "cal-work"
        )

        XCTAssertEqual(engine.evaluateDueEvents(events: [original], now: t0).map(\.id), ["evt-reschedule"])
        engine.dismiss(event: original)

        // Event is moved 1 hour later (same ID, new startDate).
        let movedStart = t0.addingTimeInterval(3660)
        let rescheduled = CalendarMeetingEvent(
            id: "evt-reschedule",
            title: "1:1 Sync",
            startDate: movedStart,
            endDate: movedStart.addingTimeInterval(1800),
            calendarName: "Work",
            calendarID: "cal-work"
        )

        // 1 minute before the new start time -> must re-alert!
        let dueAtNewTime = engine.evaluateDueEvents(events: [rescheduled], now: movedStart.addingTimeInterval(-60))
        XCTAssertEqual(dueAtNewTime.map(\.id), ["evt-reschedule"])
    }

    func testSleepWakeSuppressesMissedAndEndedMeetingsButAlertsUpcoming() {
        var engine = MeetingAlertEngine(alertLeadMinutes: 1)
        let sleepAt = Date(timeIntervalSince1970: 1_800_000_000)

        // Meeting started at sleep+10m, ends at sleep+40m.
        let startedDuringSleep = CalendarMeetingEvent(
            id: "evt-started-asleep",
            title: "Started During Sleep",
            startDate: sleepAt.addingTimeInterval(600),
            endDate: sleepAt.addingTimeInterval(2400),
            calendarName: "Work",
            calendarID: "cal-work"
        )
        // Meeting ended before wake.
        let endedDuringSleep = CalendarMeetingEvent(
            id: "evt-ended-asleep",
            title: "Ended During Sleep",
            startDate: sleepAt.addingTimeInterval(120),
            endDate: sleepAt.addingTimeInterval(420),
            calendarName: "Work",
            calendarID: "cal-work"
        )
        // Meeting snoozed before sleep whose snooze expired while asleep.
        let snoozedDuringSleep = CalendarMeetingEvent(
            id: "evt-snoozed-asleep",
            title: "Snoozed Before Sleep",
            startDate: sleepAt.addingTimeInterval(60),
            endDate: sleepAt.addingTimeInterval(2400),
            calendarName: "Work",
            calendarID: "cal-work"
        )
        _ = engine.evaluateDueEvents(events: [snoozedDuringSleep], now: sleepAt)
        engine.snooze(event: snoozedDuringSleep, minutes: 5, now: sleepAt) // expires at sleep+5m

        // Upcoming meeting starting 30s after wake.
        let wakeAt = sleepAt.addingTimeInterval(630) // sleep + 10m30s
        let upcomingAfterWake = CalendarMeetingEvent(
            id: "evt-upcoming-wake",
            title: "Fresh After Wake",
            startDate: wakeAt.addingTimeInterval(30),
            endDate: wakeAt.addingTimeInterval(1830),
            calendarName: "Work",
            calendarID: "cal-work"
        )

        engine.recordSystemWillSleep(at: sleepAt)
        engine.recordSystemDidWake(at: wakeAt)

        let due = engine.evaluateDueEvents(
            events: [startedDuringSleep, endedDuringSleep, snoozedDuringSleep, upcomingAfterWake],
            now: wakeAt
        )
        XCTAssertEqual(due.map(\.id), ["evt-upcoming-wake"])
    }

    func testDeclinedAndCanceledMeetingsAreNotAlerted() {
        var engine = MeetingAlertEngine(alertLeadMinutes: 1)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let canceled = CalendarMeetingEvent(
            id: "evt-canceled",
            title: "Canceled Sync",
            startDate: now.addingTimeInterval(30),
            endDate: now.addingTimeInterval(1830),
            calendarName: "Work",
            calendarID: "cal-work",
            isCanceled: true
        )
        let declined = CalendarMeetingEvent(
            id: "evt-declined",
            title: "Declined Sync",
            startDate: now.addingTimeInterval(30),
            endDate: now.addingTimeInterval(1830),
            calendarName: "Work",
            calendarID: "cal-work",
            isDeclined: true
        )
        let accepted = CalendarMeetingEvent(
            id: "evt-accepted",
            title: "Accepted Sync",
            startDate: now.addingTimeInterval(30),
            endDate: now.addingTimeInterval(1830),
            calendarName: "Work",
            calendarID: "cal-work"
        )

        let due = engine.evaluateDueEvents(events: [canceled, declined, accepted], now: now)
        XCTAssertEqual(due.map(\.id), ["evt-accepted"])
    }

    // MARK: - 3. Calendar Selection (Shared List & Alert Filter)

    func testCalendarSelectionDefaultsReconcileDisableAllAndSharedFiltering() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var selection = CalendarSelectionConfig.allEnabled

        let workEvent = CalendarMeetingEvent(
            id: "e-work",
            title: "Work Sync",
            startDate: now.addingTimeInterval(45),
            endDate: now.addingTimeInterval(1845),
            calendarName: "Work",
            calendarID: "cal-work"
        )
        let personalEvent = CalendarMeetingEvent(
            id: "e-personal",
            title: "Dentist",
            startDate: now.addingTimeInterval(45),
            endDate: now.addingTimeInterval(1845),
            calendarName: "Personal",
            calendarID: "cal-personal"
        )
        let newCalEvent = CalendarMeetingEvent(
            id: "e-new",
            title: "New Team",
            startDate: now.addingTimeInterval(45),
            endDate: now.addingTimeInterval(1845),
            calendarName: "Team",
            calendarID: "cal-new-team"
        )

        // Default = all enabled.
        XCTAssertEqual(selection.filter(events: [workEvent, personalEvent]).count, 2)

        // Exclude personal -> both list filter and alert engine exclude it.
        selection.setEnabled(false, for: "cal-personal")
        XCTAssertEqual(selection.filter(events: [workEvent, personalEvent]).map(\.id), ["e-work"])

        var engine = MeetingAlertEngine(alertLeadMinutes: 1)
        let alertDue = engine.evaluateDueEvents(events: [workEvent, personalEvent], selection: selection, now: now)
        XCTAssertEqual(alertDue.map(\.id), ["e-work"])

        // Disappeared calendar ID pruned safely; newly added calendar automatically enabled.
        selection.setEnabled(false, for: "cal-deleted")
        let changed = selection.reconcile(availableCalendarIDs: ["cal-work", "cal-personal", "cal-new-team"])
        XCTAssertTrue(changed)
        XCTAssertFalse(selection.excludedCalendarIDs.contains("cal-deleted"))
        XCTAssertTrue(selection.isEnabled(calendarID: "cal-new-team"))
        XCTAssertEqual(selection.filter(events: [workEvent, personalEvent, newCalEvent]).map(\.id), ["e-work", "e-new"])

        // Disable all calendars -> empty list & empty alerts (NEVER falls back to all!).
        selection.disableAll(availableCalendarIDs: ["cal-work", "cal-personal", "cal-new-team"])
        XCTAssertTrue(selection.filter(events: [workEvent, personalEvent, newCalEvent]).isEmpty)
        var engine2 = MeetingAlertEngine(alertLeadMinutes: 1)
        XCTAssertTrue(engine2.evaluateDueEvents(events: [workEvent, personalEvent, newCalEvent], selection: selection, now: now).isEmpty)

        // Codable round-trip.
        let encoded = try JSONEncoder().encode(selection)
        let decoded = try JSONDecoder().decode(CalendarSelectionConfig.self, from: encoded)
        XCTAssertEqual(decoded, selection)
    }

    // MARK: - 4. Headless (No-View) Lifecycle Test (activate -> alert -> suspend/teardown)

    func testHeadlessBrokerLifecycleFiresWithoutViewAndStopsOnSuspend() {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("modiv-r15-headless-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }

        let broker = CalendarFocusBroker(vaultDataURL: tmp)
        defer { broker.teardown() }

        let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
        var currentEvents: [CalendarMeetingEvent] = [
            CalendarMeetingEvent(
                id: "headless-1",
                title: "Headless Sync 1",
                startDate: fixedNow.addingTimeInterval(30),
                endDate: fixedNow.addingTimeInterval(1830),
                calendarName: "Work",
                calendarID: "cal-work"
            ),
            CalendarMeetingEvent(
                id: "headless-2",
                title: "Headless Sync 2",
                startDate: fixedNow.addingTimeInterval(30),
                endDate: fixedNow.addingTimeInterval(1830),
                calendarName: "Work",
                calendarID: "cal-work"
            )
        ]

        broker.alertLeadMinutes = 1
        broker.alertInitialDelaySeconds = 0.05
        broker.alertPollIntervalSeconds = 0.08
        broker.customNowProvider = { fixedNow }
        broker.customAlertEventsProvider = { _ in currentEvents }

        let exp = expectation(description: "Headless pre-meeting batch alert fires without any SwiftUI view")
        var receivedBatches: [[CalendarMeetingEvent]] = []
        broker.onPreMeetingAlerts = { batch in
            receivedBatches.append(batch)
            if receivedBatches.count == 1 {
                exp.fulfill()
            }
        }

        // Activate monitoring without creating any view.
        broker.startObserving()
        wait(for: [exp], timeout: 2.0)

        XCTAssertEqual(receivedBatches.count, 1)
        XCTAssertEqual(receivedBatches[0].map(\.id), ["headless-1", "headless-2"])

        // Suspend monitoring -> adding a new due event must NOT fire.
        broker.stopObserving()
        currentEvents.append(
            CalendarMeetingEvent(
                id: "headless-after-suspend",
                title: "Should Not Fire",
                startDate: fixedNow.addingTimeInterval(30),
                endDate: fixedNow.addingTimeInterval(1830),
                calendarName: "Work",
                calendarID: "cal-work"
            )
        )

        let noFireWait = expectation(description: "Wait briefly after suspend")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            noFireWait.fulfill()
        }
        wait(for: [noFireWait], timeout: 1.0)
        XCTAssertEqual(receivedBatches.count, 1)
    }

    // MARK: - 5. 10-Language Localization Parity

    func testMeetingLocalizationAll10LanguagesParity() {
        let baseKeys = Set(L10nMeetingTables.enTable.keys)
        XCTAssertFalse(baseKeys.isEmpty)

        for key in baseKeys {
            XCTAssertTrue(key.hasPrefix("meeting."), "Key must start with meeting.: \(key)")
        }

        for lang in ResolvedLanguage.allCases {
            let table = L10nMeetingTables.table(for: lang)
            XCTAssertEqual(Set(table.keys), baseKeys, "Key mismatch in L10nMeetingTables for \(lang.rawValue)")
            for (k, v) in table {
                XCTAssertFalse(v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(k) in \(lang.rawValue)")
            }
        }

        // Verify wired through L10n.t
        XCTAssertEqual(L10n.t("meeting.calendars.title", lang: .ko), "표시 및 알림 캘린더")
        XCTAssertEqual(L10n.t("meeting.calendars.title", lang: .en), "Active Calendars")
        XCTAssertEqual(L10n.t("meeting.calendars.title", lang: .ja), "表示・通知するカレンダー")
    }
}
