import Foundation
@testable import ModivBrokers
import ModivCore
import XCTest

final class WellnessRound25Tests: XCTestCase {
    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func makeDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: - 1. Daily Break Counter Rollover, Meaningful Persist & 7-Day History

    func testDailyRolloverHistoryAndMeaningfulPersistence() {
        let cal = utcCalendar
        let day1 = makeDate(2026, 5, 10)
        let day2 = makeDate(2026, 5, 11)
        let day1Key = WellnessDayHistory.dayKey(for: day1, calendar: cal)
        let day2Key = WellnessDayHistory.dayKey(for: day2, calendar: cal)

        var sm = EyeBreakStateMachine(
            workIntervalSeconds: 60,
            breakDurationSeconds: 10,
            idlePauseThresholdSeconds: 60,
            lastStatsDateKey: day1Key
        )

        // Normal working tick must NOT request persistence every second.
        let t1 = sm.advance(deltaSeconds: 30, systemIdleSeconds: 0, now: day1, calendar: cal)
        XCTAssertEqual(t1.phase, .working)
        XCTAssertFalse(t1.shouldPersist)

        let t2 = sm.advance(deltaSeconds: 30, systemIdleSeconds: 0, now: day1, calendar: cal)
        XCTAssertEqual(t2.phase, .breakDue)
        XCTAssertFalse(t2.shouldPersist)

        // Completing a break IS meaningful -> persist and increment today's counter.
        let t3 = sm.advance(deltaSeconds: 10, systemIdleSeconds: 0, now: day1, calendar: cal)
        XCTAssertEqual(t3.phase, .working)
        XCTAssertTrue(t3.didCompleteBreak)
        XCTAssertTrue(t3.shouldPersist)
        XCTAssertEqual(sm.completedBreaksToday, 1)

        // Record snooze and skip on day 1.
        sm.snooze(minutes: 5, now: day1, calendar: cal)
        sm.skipBreak(now: day1, calendar: cal)

        let day1Stats = sm.recentSevenDays(now: day1, calendar: cal).last
        XCTAssertEqual(day1Stats?.dateKey, day1Key)
        XCTAssertEqual(day1Stats?.completed, 1)
        XCTAssertEqual(day1Stats?.snoozed, 1)
        XCTAssertEqual(day1Stats?.skipped, 1)

        // Date change rolls over completedBreaksToday to 0 and triggers persist once.
        let roll = sm.advance(deltaSeconds: 1, systemIdleSeconds: 0, now: day2, calendar: cal)
        XCTAssertTrue(roll.didRollOverDay)
        XCTAssertTrue(roll.shouldPersist)
        XCTAssertEqual(sm.completedBreaksToday, 0)
        XCTAssertEqual(sm.lastStatsDateKey, day2Key)

        // Next tick on the same day does NOT persist.
        let next = sm.advance(deltaSeconds: 1, systemIdleSeconds: 0, now: day2, calendar: cal)
        XCTAssertFalse(next.didRollOverDay)
        XCTAssertFalse(next.shouldPersist)

        // Padded 7-day series always contains 7 days ending on day2.
        let series = sm.recentSevenDays(now: day2, calendar: cal)
        XCTAssertEqual(series.count, 7)
        XCTAssertEqual(series.last?.dateKey, day2Key)
        XCTAssertEqual(series[5].dateKey, day1Key)
        XCTAssertEqual(series[5].completed, 1)
    }

    // MARK: - 2. Long Idle Reset

    func testLongIdleResetsWorkTimerOnlyAfterThresholdPlusBreakDuration() {
        let cal = utcCalendar
        let now = makeDate(2026, 5, 10)
        var sm = EyeBreakStateMachine(
            workIntervalSeconds: 120,
            breakDurationSeconds: 20,
            idlePauseThresholdSeconds: 60,
            elapsedWorkSeconds: 100,
            lastStatsDateKey: WellnessDayHistory.dayKey(for: now, calendar: cal)
        )

        // Idle >= threshold (60) but < threshold + break (80): paused without resetting work timer.
        let shortIdle = sm.advance(deltaSeconds: 10, systemIdleSeconds: 65, now: now, calendar: cal)
        XCTAssertEqual(shortIdle.phase, .pausedIdle)
        XCTAssertFalse(shortIdle.didResetForIdleOrSleep)
        XCTAssertEqual(sm.elapsedWorkSeconds, 100)

        // Idle >= threshold + break (80): treated as rested, resets work timer and requests persist.
        let longIdle = sm.advance(deltaSeconds: 10, systemIdleSeconds: 95, now: now, calendar: cal)
        XCTAssertEqual(longIdle.phase, .pausedIdle)
        XCTAssertTrue(longIdle.didResetForIdleOrSleep)
        XCTAssertTrue(longIdle.shouldPersist)
        XCTAssertEqual(sm.elapsedWorkSeconds, 0)
    }

    // MARK: - 3. Monotonic Clock Delta & Sleep Exclusion

    func testMonotonicClockTracksAwakeDeltaAndExcludesSleep() {
        var clock = WellnessMonotonicClock()
        let t0 = makeDate(2026, 5, 10, 10, 0)

        // First sample establishes baseline.
        let s0 = clock.sample(uptime: 1000.0, wallDate: t0)
        XCTAssertEqual(s0.workDeltaSeconds, 0)
        XCTAssertFalse(s0.didWakeFromSleep)

        // Sub-second accumulation: 0.4s then 0.7s -> 1 whole second.
        let s1 = clock.sample(uptime: 1000.4, wallDate: t0.addingTimeInterval(0.4))
        XCTAssertEqual(s1.workDeltaSeconds, 0)
        let s2 = clock.sample(uptime: 1001.1, wallDate: t0.addingTimeInterval(1.1))
        XCTAssertEqual(s2.workDeltaSeconds, 1)

        // Delayed timer while awake (no sleep gap): adds full 7 seconds.
        let s3 = clock.sample(uptime: 1008.1, wallDate: t0.addingTimeInterval(8.1))
        XCTAssertEqual(s3.workDeltaSeconds, 7)
        XCTAssertFalse(s3.didWakeFromSleep)

        // Mac slept for 600s while awake uptime only advanced 2s.
        let s4 = clock.sample(uptime: 1010.1, wallDate: t0.addingTimeInterval(610.1))
        XCTAssertEqual(s4.workDeltaSeconds, 2)
        XCTAssertTrue(s4.didWakeFromSleep)
        XCTAssertEqual(s4.sleepGapSeconds, 600, accuracy: 0.01)

        // Clock jumped backwards safely resets without negative delta.
        let s5 = clock.sample(uptime: 500.0, wallDate: t0)
        XCTAssertEqual(s5.workDeltaSeconds, 0)
        XCTAssertFalse(s5.didWakeFromSleep)

        // Sleep gap >= max(idleThreshold, breakDuration) resets work timer in state machine.
        var sm = EyeBreakStateMachine(
            workIntervalSeconds: 120,
            breakDurationSeconds: 20,
            idlePauseThresholdSeconds: 60,
            elapsedWorkSeconds: 90,
            lastStatsDateKey: WellnessDayHistory.dayKey(for: t0, calendar: utcCalendar)
        )
        let slept = sm.advance(deltaSeconds: 2, systemIdleSeconds: 0, sleepGapSeconds: 600, now: t0, calendar: utcCalendar)
        XCTAssertEqual(slept.phase, .pausedIdle)
        XCTAssertTrue(slept.didResetForIdleOrSleep)
        XCTAssertEqual(sm.elapsedWorkSeconds, 0)
    }

    // MARK: - 4. Stale remainingBreakSeconds Sanitization & Disable Cancellation

    func testImportSanitizesStaleBreakStateAndDisablingCancelsActiveBreak() throws {
        let broker = WellnessStudioBroker(deferralProbe: { (false, false) })
        let midBreakJSON = """
        {
          "mirrorFlipped": false,
          "ringLightEnabled": true,
          "eyeBreak": {
            "workIntervalSeconds": 1200,
            "breakDurationSeconds": 20,
            "idlePauseThresholdSeconds": 180,
            "elapsedWorkSeconds": 400,
            "remainingBreakSeconds": 14,
            "remainingPreviewSeconds": 6,
            "completedBreaksToday": 3,
            "enabled": true
          },
          "keySoundEnabled": false,
          "keySoundProfile": "cherryBrown",
          "keySoundVolume": 0.4,
          "muteInSecureInput": true
        }
        """
        broker.importSettingsJSON(midBreakJSON)
        let loaded = broker.currentSettings()
        XCTAssertEqual(loaded.eyeBreak.remainingBreakSeconds, 0)
        XCTAssertEqual(loaded.eyeBreak.remainingPreviewSeconds, 0)
        XCTAssertEqual(loaded.mirrorFlipped, false)
        XCTAssertEqual(loaded.ringLightEnabled, true)
        XCTAssertEqual(loaded.keySoundProfile, .cherryBrown)

        // Turning eyeBreak off cancels any active break immediately.
        broker.updateSettings {
            $0.eyeBreak.startBreakNow()
        }
        XCTAssertGreaterThan(broker.currentSettings().eyeBreak.remainingBreakSeconds, 0)
        broker.updateSettings {
            $0.eyeBreak.enabled = false
        }
        XCTAssertEqual(broker.currentSettings().eyeBreak.remainingBreakSeconds, 0)
        XCTAssertEqual(broker.currentSettings().eyeBreak.remainingPreviewSeconds, 0)
        broker.teardown()
    }

    // MARK: - 5. Preview Phase & 6. Auto-Deferral Evaluation

    func testPreviewPhaseAndMeetingVideoDeferral() {
        let cal = utcCalendar
        let now = makeDate(2026, 5, 10)
        var sm = EyeBreakStateMachine(
            workIntervalSeconds: 60,
            breakDurationSeconds: 20,
            idlePauseThresholdSeconds: 60,
            previewDurationSeconds: 10,
            lastStatsDateKey: WellnessDayHistory.dayKey(for: now, calendar: cal)
        )

        // Reach work interval -> enters non-focus-stealing preview first.
        let p1 = sm.advance(deltaSeconds: 60, systemIdleSeconds: 0, deferReason: .none, now: now, calendar: cal)
        XCTAssertEqual(p1.phase, .breakPreview)
        XCTAssertEqual(sm.remainingPreviewSeconds, 10)

        // If camera turns on during preview, preview cancels and holds in .deferred.
        let d1 = sm.advance(
            deltaSeconds: 2,
            systemIdleSeconds: 0,
            deferReason: WellnessDeferralEvaluator.evaluate(enabled: true, cameraInUse: true, displaySleepPrevented: false),
            now: now,
            calendar: cal
        )
        XCTAssertEqual(d1.phase, .deferred)
        XCTAssertEqual(d1.deferReason, .cameraInUse)
        XCTAssertEqual(sm.remainingPreviewSeconds, 0)

        // When deferral ends, break resumes with preview -> full breakDue.
        let p2 = sm.advance(deltaSeconds: 1, systemIdleSeconds: 0, deferReason: .none, now: now, calendar: cal)
        XCTAssertEqual(p2.phase, .breakPreview)
        let b1 = sm.advance(deltaSeconds: 10, systemIdleSeconds: 0, deferReason: .none, now: now, calendar: cal)
        XCTAssertEqual(b1.phase, .breakDue)
        XCTAssertEqual(sm.remainingBreakSeconds, 20)

        // A long hands-off video is screen time: it keeps counting, never resets, and the break follows it.
        var video = EyeBreakStateMachine(
            workIntervalSeconds: 60,
            breakDurationSeconds: 20,
            idlePauseThresholdSeconds: 60,
            elapsedWorkSeconds: 30,
            previewDurationSeconds: 10,
            lastStatsDateKey: WellnessDayHistory.dayKey(for: now, calendar: cal)
        )
        let v1 = video.advance(deltaSeconds: 300, systemIdleSeconds: 300, deferReason: .displaySleepPrevented, now: now, calendar: cal)
        XCTAssertEqual(v1.phase, .deferred)
        XCTAssertEqual(video.elapsedWorkSeconds, 60)
        let v2 = video.advance(deltaSeconds: 1, systemIdleSeconds: 0, deferReason: .none, now: now, calendar: cal)
        XCTAssertEqual(v2.phase, .breakPreview)

        // Evaluator matrix.
        XCTAssertEqual(WellnessDeferralEvaluator.evaluate(enabled: false, cameraInUse: true, displaySleepPrevented: true), .none)
        XCTAssertEqual(WellnessDeferralEvaluator.evaluate(enabled: true, cameraInUse: false, displaySleepPrevented: true), .displaySleepPrevented)
        XCTAssertEqual(WellnessDeferralEvaluator.evaluate(enabled: true, cameraInUse: true, displaySleepPrevented: true), .cameraAndDisplaySleep)
        XCTAssertEqual(WellnessDeferralEvaluator.evaluate(enabled: true, cameraInUse: false, displaySleepPrevented: false), .none)
    }

    // MARK: - 7. Key Sound Policy

    func testKeySoundPolicySuppressesRepeatAndSecureInput() {
        XCTAssertFalse(WellnessKeySoundPolicy.shouldPlayKeyEvent(enabled: false, isAutoRepeat: false, isSecureInput: false, muteInSecureInput: true))
        XCTAssertFalse(WellnessKeySoundPolicy.shouldPlayKeyEvent(enabled: true, isAutoRepeat: true, isSecureInput: false, muteInSecureInput: true))
        XCTAssertFalse(WellnessKeySoundPolicy.shouldPlayKeyEvent(enabled: true, isAutoRepeat: false, isSecureInput: true, muteInSecureInput: true))
        XCTAssertTrue(WellnessKeySoundPolicy.shouldPlayKeyEvent(enabled: true, isAutoRepeat: false, isSecureInput: true, muteInSecureInput: false))
        XCTAssertTrue(WellnessKeySoundPolicy.shouldPlayKeyEvent(enabled: true, isAutoRepeat: false, isSecureInput: false, muteInSecureInput: true))

        XCTAssertEqual(WellnessKeySoundPolicy.roundRobinNextIndex(current: 3, poolSize: 4), 0)
        XCTAssertEqual(WellnessKeySoundPolicy.roundRobinNextIndex(current: 1, poolSize: 4), 2)
    }

    // MARK: - 8. Legacy JSON Backward Compatibility

    func testLegacyWellnessJSONDecodesWithoutLosingSettings() throws {
        let legacyJSON = """
        {
          "mirrorFlipped": false,
          "ringLightEnabled": true,
          "eyeBreak": {
            "workIntervalSeconds": 1500,
            "breakDurationSeconds": 25,
            "idlePauseThresholdSeconds": 240,
            "elapsedWorkSeconds": 120,
            "remainingBreakSeconds": 0,
            "completedBreaksToday": 2,
            "enabled": true
          },
          "keySoundEnabled": true,
          "keySoundProfile": "holyPanda",
          "keySoundVolume": 0.8,
          "muteInSecureInput": false
        }
        """
        let decoded = try JSONDecoder().decode(WellnessSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertFalse(decoded.mirrorFlipped)
        XCTAssertTrue(decoded.ringLightEnabled)
        XCTAssertEqual(decoded.eyeBreak.workIntervalSeconds, 1500)
        XCTAssertEqual(decoded.eyeBreak.breakDurationSeconds, 25)
        XCTAssertEqual(decoded.eyeBreak.idlePauseThresholdSeconds, 240)
        XCTAssertEqual(decoded.eyeBreak.completedBreaksToday, 2)
        XCTAssertEqual(decoded.eyeBreak.previewDurationSeconds, 10)
        XCTAssertTrue(decoded.autoDeferDuringMeetingsOrVideo)
        XCTAssertFalse(decoded.cursorCountdownEnabled)
        XCTAssertEqual(decoded.breakStartShortcutName, "")
        XCTAssertEqual(decoded.breakEndShortcutName, "")
        XCTAssertTrue(decoded.keySoundEnabled)
        XCTAssertEqual(decoded.keySoundProfile, .holyPanda)
        XCTAssertEqual(decoded.keySoundVolume, 0.8, accuracy: 0.001)
        XCTAssertFalse(decoded.muteInSecureInput)
    }

    // MARK: - 9. 10-Language Localization & Zero isKo

    func testWellnessLocalizationCoversAll10LanguagesAndZeroIsKo() throws {
        let allKeys = Array(L10nWellnessTables.koTable.keys).sorted()
        XCTAssertFalse(allKeys.isEmpty)

        for key in allKeys {
            XCTAssertTrue(key.hasPrefix("wellness."), "Unexpected key prefix: \(key)")
            for lang in ResolvedLanguage.allCases {
                let value = L10n.t(key, lang: lang)
                XCTAssertNotEqual(value, key, "Missing \(lang.rawValue) translation for \(key)")
                XCTAssertFalse(
                    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "Empty \(lang.rawValue) translation for \(key)"
                )
            }
        }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewDir = repoRoot.appendingPathComponent("Sources/Modiv/Flagships/Wellness")
        let files = try FileManager.default.contentsOfDirectory(at: viewDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let content = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(content.contains("isKo"), "Found forbidden isKo bifurcation in \(file.lastPathComponent)")
        }
    }

    // MARK: - 10. Cursor Countdown Policy & Clamping (Round 65)

    func testCursorCountdownPolicyAndClamping() {
        let defaults = WellnessSettings()
        XCTAssertFalse(defaults.cursorCountdownEnabled)

        XCTAssertFalse(WellnessCursorCountdownPolicy.shouldShow(enabled: false, phase: .breakPreview, remainingPreviewSeconds: 10))
        XCTAssertFalse(WellnessCursorCountdownPolicy.shouldShow(enabled: true, phase: .working, remainingPreviewSeconds: 10))
        XCTAssertFalse(WellnessCursorCountdownPolicy.shouldShow(enabled: true, phase: .breakDue, remainingPreviewSeconds: 10))
        XCTAssertFalse(WellnessCursorCountdownPolicy.shouldShow(enabled: true, phase: .resting, remainingPreviewSeconds: 10))
        XCTAssertFalse(WellnessCursorCountdownPolicy.shouldShow(enabled: true, phase: .deferred, remainingPreviewSeconds: 10))
        XCTAssertFalse(WellnessCursorCountdownPolicy.shouldShow(enabled: true, phase: .breakPreview, remainingPreviewSeconds: 0))
        XCTAssertTrue(WellnessCursorCountdownPolicy.shouldShow(enabled: true, phase: .breakPreview, remainingPreviewSeconds: 5))

        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 76, height: 28)

        // Center of screen: placed slightly right and below cursor.
        let centerOrigin = WellnessCursorCountdownPolicy.panelOrigin(
            mouseLocation: CGPoint(x: 500, y: 500),
            panelSize: size,
            visibleFrame: screen
        )
        XCTAssertEqual(centerOrigin.x, 516, accuracy: 0.01)
        XCTAssertEqual(centerOrigin.y, 472, accuracy: 0.01)

        // Near right/bottom edges: flips and stays strictly inside visibleFrame.
        let cornerOrigin = WellnessCursorCountdownPolicy.panelOrigin(
            mouseLocation: CGPoint(x: 1435, y: 4),
            panelSize: size,
            visibleFrame: screen
        )
        XCTAssertGreaterThanOrEqual(cornerOrigin.x, screen.minX + 8)
        XCTAssertLessThanOrEqual(cornerOrigin.x + size.width, screen.maxX - 8)
        XCTAssertGreaterThanOrEqual(cornerOrigin.y, screen.minY + 8)
        XCTAssertLessThanOrEqual(cornerOrigin.y + size.height, screen.maxY - 8)
    }

    // MARK: - 11. Shortcuts Launch Plan Sanitization & Arguments (Round 65)

    func testShortcutLaunchPlanSanitizationAndArguments() {
        let defaults = WellnessSettings()
        XCTAssertEqual(defaults.breakStartShortcutName, "")
        XCTAssertEqual(defaults.breakEndShortcutName, "")

        // Valid names including spaces, Unicode, and shell metacharacters stay in a single argument.
        let dangerousLooking = "Focus; rm -rf / && $(whoami)"
        let plan = WellnessShortcutPolicy.buildLaunchPlan(shortcutName: "  \(dangerousLooking)  ")
        XCTAssertEqual(plan?.executablePath, "/usr/bin/shortcuts")
        XCTAssertEqual(plan?.arguments, ["run", dangerousLooking])
        XCTAssertEqual(plan?.shortcutName, dangerousLooking)

        let koreanPlan = WellnessShortcutPolicy.buildLaunchPlan(shortcutName: "휴식 집중 모드")
        XCTAssertEqual(koreanPlan?.arguments, ["run", "휴식 집중 모드"])

        // Invalid names are rejected.
        XCTAssertNil(WellnessShortcutPolicy.buildLaunchPlan(shortcutName: ""))
        XCTAssertNil(WellnessShortcutPolicy.buildLaunchPlan(shortcutName: "   \n\t  "))
        XCTAssertNil(WellnessShortcutPolicy.buildLaunchPlan(shortcutName: "--list"))
        XCTAssertNil(WellnessShortcutPolicy.buildLaunchPlan(shortcutName: "-h"))
        XCTAssertNil(WellnessShortcutPolicy.buildLaunchPlan(shortcutName: "bad\nname"))
        XCTAssertNil(WellnessShortcutPolicy.buildLaunchPlan(shortcutName: String(repeating: "a", count: 129)))

        // Shortcut list parser trims, skips blanks/flags, and deduplicates preserving order.
        let parsed = WellnessShortcutPolicy.parseShortcutListOutput("Focus On\n\n  Break End  \nFocus On\n--bad\nRelax")
        XCTAssertEqual(parsed, ["Focus On", "Break End", "Relax"])
    }

    // MARK: - 12. Break Start/End Shortcut State Transitions & Broker Dispatch (Round 65)

    func testShortcutTransitionEventsAndBrokerDispatch() {
        // Pure transition matrix.
        XCTAssertEqual(WellnessShortcutTransition.events(wasInBreak: false, isInBreak: true, didCompleteBreak: false), [.breakStart])
        XCTAssertEqual(WellnessShortcutTransition.events(wasInBreak: true, isInBreak: true, didCompleteBreak: false), [])
        XCTAssertEqual(WellnessShortcutTransition.events(wasInBreak: true, isInBreak: false, didCompleteBreak: true), [.breakEnd])
        XCTAssertEqual(WellnessShortcutTransition.events(wasInBreak: true, isInBreak: false, didCompleteBreak: false), [.breakEnd])
        XCTAssertEqual(WellnessShortcutTransition.events(wasInBreak: false, isInBreak: false, didCompleteBreak: false), [])

        let expStart = expectation(description: "breakStart shortcut dispatched")
        let expEnd = expectation(description: "breakEnd shortcut dispatched")
        let recorderLock = NSLock()
        var recordedPlans: [WellnessShortcutLaunchPlan] = []

        let broker = WellnessStudioBroker(
            deferralProbe: { (false, false) },
            shortcutExecutor: { plan in
                recorderLock.lock()
                recordedPlans.append(plan)
                let count = recordedPlans.count
                recorderLock.unlock()
                if count == 1 { expStart.fulfill() }
                if count == 2 { expEnd.fulfill() }
            }
        )
        broker.updateSettings {
            $0.breakStartShortcutName = "Start Break Mode"
            $0.breakEndShortcutName = "End Break Mode"
        }

        // Starting break triggers breakStart exactly once.
        broker.triggerEyeBreakOverlayNow()
        // Calling again while already in break must NOT double-fire.
        broker.triggerEyeBreakOverlayNow()
        wait(for: [expStart], timeout: 2.0)

        // Skipping during active break triggers breakEnd.
        broker.updateSettings {
            $0.eyeBreak.skipBreak()
        }
        wait(for: [expEnd], timeout: 2.0)

        // Disabling while NOT in break must not dispatch extra commands.
        broker.updateSettings {
            $0.eyeBreak.enabled = false
        }
        Thread.sleep(forTimeInterval: 0.1)

        recorderLock.lock()
        let snapshot = recordedPlans
        recorderLock.unlock()
        XCTAssertEqual(snapshot.count, 2)
        XCTAssertEqual(snapshot[0].arguments, ["run", "Start Break Mode"])
        XCTAssertEqual(snapshot[1].arguments, ["run", "End Break Mode"])
        broker.teardown()
    }
}
