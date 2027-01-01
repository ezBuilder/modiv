import Foundation
import ModivBrokers
import ModivCore
import XCTest

final class MeetingMenuBarPreviewRound86Tests: XCTestCase {

    private func makeCalendar(identifier: String) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: identifier)!
        return cal
    }

    private func makeDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        second: Int = 0,
        timeZoneID: String
    ) -> Date {
        let cal = makeCalendar(identifier: timeZoneID)
        var comps = DateComponents()
        comps.calendar = cal
        comps.timeZone = cal.timeZone
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return cal.date(from: comps)!
    }

    // MARK: - 1. Default Off & Unauthorized

    func testMenuBarPreviewDefaultsOffAndReturnsEmptyWhenDisabledOrUnauthorized() {
        XCTAssertFalse(MeetingMenuBarPreviewLogic.defaultPreviewEnabled)

        let now = makeDate(year: 2027, month: 1, day: 2, hour: 9, minute: 0, timeZoneID: "Asia/Seoul")
        let ev = CalendarMeetingEvent(
            id: "evt-1",
            title: "Standup",
            startDate: now.addingTimeInterval(600),
            endDate: now.addingTimeInterval(1800),
            calendarName: "Work",
            calendarID: "cal-work"
        )

        XCTAssertEqual(
            MeetingMenuBarPreviewLogic.menuBarBadgeText(
                enabled: false,
                isAuthorized: true,
                events: [ev],
                now: now
            ),
            ""
        )
        XCTAssertEqual(
            MeetingMenuBarPreviewLogic.menuBarBadgeText(
                enabled: true,
                isAuthorized: false,
                events: [ev],
                now: now
            ),
            ""
        )
        XCTAssertEqual(
            MeetingMenuBarPreviewLogic.menuBarBadgeText(
                enabled: true,
                isAuthorized: true,
                events: [ev],
                now: now
            ),
            "Standup 10m"
        )
    }

    // MARK: - 2. Date Boundaries

    func testDateBoundariesMidnightCrossingAndNextDayCutoff() {
        let cal = makeCalendar(identifier: "Asia/Seoul")
        let now = makeDate(year: 2027, month: 1, day: 2, hour: 23, minute: 30, timeZoneID: "Asia/Seoul")

        let endsAtMidnight = CalendarMeetingEvent(
            id: "ends-0000",
            title: "Yesterday Wrap",
            startDate: makeDate(year: 2027, month: 1, day: 1, hour: 23, minute: 0, timeZoneID: "Asia/Seoul"),
            endDate: makeDate(year: 2027, month: 1, day: 2, hour: 0, minute: 0, timeZoneID: "Asia/Seoul"),
            calendarName: "Work",
            calendarID: "cal-work"
        )
        let spansMidnight = CalendarMeetingEvent(
            id: "spans-midnight",
            title: "Late Deploy",
            startDate: makeDate(year: 2027, month: 1, day: 2, hour: 23, minute: 45, timeZoneID: "Asia/Seoul"),
            endDate: makeDate(year: 2027, month: 1, day: 3, hour: 0, minute: 30, timeZoneID: "Asia/Seoul"),
            calendarName: "Work",
            calendarID: "cal-work"
        )
        let ongoingFromYesterday = CalendarMeetingEvent(
            id: "from-yesterday",
            title: "Incident Bridge",
            startDate: makeDate(year: 2027, month: 1, day: 1, hour: 23, minute: 0, timeZoneID: "Asia/Seoul"),
            endDate: makeDate(year: 2027, month: 1, day: 2, hour: 1, minute: 0, timeZoneID: "Asia/Seoul"),
            calendarName: "Work",
            calendarID: "cal-work"
        )
        let startsAtNextMidnight = CalendarMeetingEvent(
            id: "starts-next-0000",
            title: "Tomorrow Sync",
            startDate: makeDate(year: 2027, month: 1, day: 3, hour: 0, minute: 0, timeZoneID: "Asia/Seoul"),
            endDate: makeDate(year: 2027, month: 1, day: 3, hour: 1, minute: 0, timeZoneID: "Asia/Seoul"),
            calendarName: "Work",
            calendarID: "cal-work"
        )

        let today = MeetingMenuBarPreviewLogic.todaySchedule(
            events: [startsAtNextMidnight, spansMidnight, endsAtMidnight, ongoingFromYesterday],
            now: now,
            calendar: cal
        )
        XCTAssertEqual(today.map(\.id), ["from-yesterday", "spans-midnight"])

        // Next timed event from 23:30 is spans-midnight in 15m (from-yesterday ended at 01:00).
        let badge = MeetingMenuBarPreviewLogic.menuBarBadgeText(
            enabled: true,
            isAuthorized: true,
            events: [startsAtNextMidnight, spansMidnight, endsAtMidnight, ongoingFromYesterday],
            now: now
        )
        XCTAssertEqual(badge, "Late Deploy 15m")
    }

    // MARK: - 3. Time Zones & DST

    func testTimeZoneChangesSameInstantIntoDifferentTodaySchedules() {
        // 2027-01-02 01:00 UTC == 2027-01-02 10:00 KST == 2027-01-01 17:00 PST
        let instant = makeDate(year: 2027, month: 1, day: 2, hour: 1, minute: 0, timeZoneID: "UTC")
        let seoulCal = makeCalendar(identifier: "Asia/Seoul")
        let laCal = makeCalendar(identifier: "America/Los_Angeles")

        let event = CalendarMeetingEvent(
            id: "tz-evt",
            title: "Global Sync",
            startDate: makeDate(year: 2027, month: 1, day: 2, hour: 2, minute: 0, timeZoneID: "UTC"),
            endDate: makeDate(year: 2027, month: 1, day: 2, hour: 3, minute: 0, timeZoneID: "UTC"),
            calendarName: "Global",
            calendarID: "cal-global"
        )

        XCTAssertEqual(
            MeetingMenuBarPreviewLogic.todaySchedule(events: [event], now: instant, calendar: seoulCal).map(\.id),
            ["tz-evt"]
        )
        XCTAssertEqual(
            MeetingMenuBarPreviewLogic.todaySchedule(events: [event], now: instant, calendar: laCal).map(\.id),
            ["tz-evt"]
        )

        // Move event to 2027-01-02 08:30 UTC (17:30 KST on Jan 2, 00:30 PST on Jan 2) while `now` is 2027-01-02 01:00 UTC
        // (Jan 2 in Seoul, still Jan 1 in Los Angeles!).
        let jan2MorningUTC = CalendarMeetingEvent(
            id: "tz-split",
            title: "Seoul Afternoon",
            startDate: makeDate(year: 2027, month: 1, day: 2, hour: 8, minute: 30, timeZoneID: "UTC"),
            endDate: makeDate(year: 2027, month: 1, day: 2, hour: 9, minute: 30, timeZoneID: "UTC"),
            calendarName: "Global",
            calendarID: "cal-global"
        )
        XCTAssertEqual(
            MeetingMenuBarPreviewLogic.todaySchedule(events: [jan2MorningUTC], now: instant, calendar: seoulCal).map(\.id),
            ["tz-split"]
        )
        XCTAssertTrue(
            MeetingMenuBarPreviewLogic.todaySchedule(events: [jan2MorningUTC], now: instant, calendar: laCal).isEmpty
        )
    }

    func testDSTDayIntervalUsesCalendarArithmetic() {
        // US DST spring-forward in America/Los_Angeles: 2027-03-14 is a 23-hour day.
        let laCal = makeCalendar(identifier: "America/Los_Angeles")
        let springNow = makeDate(year: 2027, month: 3, day: 14, hour: 12, minute: 0, timeZoneID: "America/Los_Angeles")
        let interval = MeetingMenuBarPreviewLogic.todayInterval(for: springNow, calendar: laCal)
        XCTAssertEqual(interval.duration, 23 * 3600, accuracy: 1.0)
    }

    // MARK: - 4. All-Day Events

    func testAllDayEventsExcludedFromBadgeAndSortedFirstInTodaySchedule() {
        let cal = makeCalendar(identifier: "Asia/Seoul")
        let now = makeDate(year: 2027, month: 1, day: 2, hour: 8, minute: 0, timeZoneID: "Asia/Seoul")

        let allDaySingle = CalendarMeetingEvent(
            id: "allday-1",
            title: "Company Holiday",
            startDate: makeDate(year: 2027, month: 1, day: 2, hour: 0, minute: 0, timeZoneID: "Asia/Seoul"),
            endDate: makeDate(year: 2027, month: 1, day: 3, hour: 0, minute: 0, timeZoneID: "Asia/Seoul"),
            isAllDay: true,
            calendarName: "Holidays",
            calendarID: "cal-hol"
        )
        let allDayMulti = CalendarMeetingEvent(
            id: "allday-multi",
            title: "Offsite Retreat",
            startDate: makeDate(year: 2027, month: 1, day: 1, hour: 0, minute: 0, timeZoneID: "Asia/Seoul"),
            endDate: makeDate(year: 2027, month: 1, day: 4, hour: 0, minute: 0, timeZoneID: "Asia/Seoul"),
            isAllDay: true,
            calendarName: "Team",
            calendarID: "cal-team"
        )
        let timed = CalendarMeetingEvent(
            id: "timed-1",
            title: "Design Sync",
            startDate: makeDate(year: 2027, month: 1, day: 2, hour: 9, minute: 0, timeZoneID: "Asia/Seoul"),
            endDate: makeDate(year: 2027, month: 1, day: 2, hour: 9, minute: 30, timeZoneID: "Asia/Seoul"),
            calendarName: "Work",
            calendarID: "cal-work"
        )

        let badge = MeetingMenuBarPreviewLogic.menuBarBadgeText(
            enabled: true,
            isAuthorized: true,
            events: [allDaySingle, allDayMulti, timed],
            now: now
        )
        XCTAssertEqual(badge, "Design Sync 1h")

        let today = MeetingMenuBarPreviewLogic.todaySchedule(
            events: [timed, allDaySingle, allDayMulti],
            now: now,
            calendar: cal
        )
        XCTAssertEqual(today.map(\.id), ["allday-multi", "allday-1", "timed-1"])
    }

    // MARK: - 5. Calendar Selection, Canceled/Declined & Badge Clipping

    func testSelectionAndCanceledDeclinedFilteringAndMaxBadgeLength() {
        let now = makeDate(year: 2027, month: 1, day: 2, hour: 10, minute: 0, timeZoneID: "Asia/Seoul")
        let excluded = CalendarMeetingEvent(
            id: "excl",
            title: "Private",
            startDate: now.addingTimeInterval(300),
            endDate: now.addingTimeInterval(1800),
            calendarName: "Personal",
            calendarID: "cal-personal"
        )
        let canceled = CalendarMeetingEvent(
            id: "canc",
            title: "Canceled",
            startDate: now.addingTimeInterval(300),
            endDate: now.addingTimeInterval(1800),
            calendarName: "Work",
            calendarID: "cal-work",
            isCanceled: true
        )
        let declined = CalendarMeetingEvent(
            id: "decl",
            title: "Declined",
            startDate: now.addingTimeInterval(300),
            endDate: now.addingTimeInterval(1800),
            calendarName: "Work",
            calendarID: "cal-work",
            isDeclined: true
        )
        let longTitle = CalendarMeetingEvent(
            id: "long",
            title: "아주 긴 분기 제품 로드맵 및 디자인 리뷰 회의",
            startDate: now.addingTimeInterval(45 * 60),
            endDate: now.addingTimeInterval(90 * 60),
            calendarName: "Work",
            calendarID: "cal-work"
        )

        let selection = CalendarSelectionConfig(excludedCalendarIDs: ["cal-personal"])
        let badge = MeetingMenuBarPreviewLogic.menuBarBadgeText(
            enabled: true,
            isAuthorized: true,
            events: [excluded, canceled, declined, longTitle],
            selection: selection,
            now: now
        )
        XCTAssertFalse(badge.isEmpty)
        XCTAssertLessThanOrEqual(badge.count, MeetingMenuBarPreviewLogic.maxMenuBarBadgeLength)
        XCTAssertTrue(badge.hasSuffix(" 45m"))
    }

    // MARK: - 6. Countdown Classification & Localization Presence

    func testCountdownClassificationAndTenLanguageKeys() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(
            MeetingPreviewCountdown.compute(startDate: now.addingTimeInterval(-60), endDate: now.addingTimeInterval(600), now: now),
            .ongoing
        )
        XCTAssertNil(
            MeetingPreviewCountdown.compute(startDate: now.addingTimeInterval(-120), endDate: now.addingTimeInterval(-1), now: now)
        )
        XCTAssertEqual(
            MeetingPreviewCountdown.compute(startDate: now.addingTimeInterval(15 * 60), endDate: now.addingTimeInterval(3600), now: now),
            .inMinutes(15)
        )
        XCTAssertEqual(
            MeetingPreviewCountdown.compute(startDate: now.addingTimeInterval(95 * 60), endDate: now.addingTimeInterval(7200), now: now),
            .inHours(hours: 1, minutes: 35)
        )
        XCTAssertEqual(
            MeetingPreviewCountdown.compute(startDate: now.addingTimeInterval(26 * 3600), endDate: now.addingTimeInterval(28 * 3600), now: now),
            .inDays(1)
        )

        let requiredKeys = [
            "meeting.menubar_preview.title",
            "meeting.menubar_preview.subtitle",
            "meeting.menubar_preview.toggle",
            "meeting.menubar_preview.default_off_hint",
            "meeting.menubar_preview.permission_needed",
            "meeting.menubar_preview.local_only",
            "meeting.today_schedule.title",
            "meeting.today_schedule.empty",
            "meeting.today_schedule.count",
            "meeting.schedule.in_hours",
            "meeting.schedule.in_hours_minutes",
            "meeting.schedule.in_days"
        ]
        let allLangs: [ResolvedLanguage] = [.ko, .en, .ja, .zhHans, .zhHant, .es, .de, .fr, .ptBR, .it]
        for lang in allLangs {
            let table = L10nMeetingTables.table(for: lang)
            for key in requiredKeys {
                XCTAssertNotNil(table[key], "Missing key \(key) in \(lang)")
            }
        }
    }
}
