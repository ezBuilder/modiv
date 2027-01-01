import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class TimeTrackRound20Tests: XCTestCase {

    // MARK: - 1. Elapsed-Time Clock, Idle, Sleep/Lock/UserSwitch, Headless Background Timer

    func testActivityClockMeasuresRealElapsedTimeAndHandlesDelaysAndClockJumps() {
        var clock = TimeTrackActivityClockState(idleCutoffSeconds: 120.0, maxTickCreditSeconds: 30.0)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // First tick anchors without adding bogus time
        XCTAssertEqual(clock.processTick(now: t0, monotonicSeconds: 100.0, idleSeconds: 0.2), .anchored)

        // Normal 5s tick
        let d1 = clock.processTick(now: t0.addingTimeInterval(5), monotonicSeconds: 105.0, idleSeconds: 0.5)
        XCTAssertEqual(d1, .record(startedAt: t0, durationSeconds: 5))

        // Delayed 8.6s tick + 4.4s tick -> fractional accumulation yields 8s then 5s = 13s exact
        let d2 = clock.processTick(now: t0.addingTimeInterval(13.6), monotonicSeconds: 113.6, idleSeconds: 1.0)
        if case .record(_, let sec2) = d2 {
            XCTAssertEqual(sec2, 8)
        } else {
            XCTFail("Expected .record for delayed tick, got \(d2)")
        }

        let d3 = clock.processTick(now: t0.addingTimeInterval(18.0), monotonicSeconds: 118.0, idleSeconds: 0.2)
        if case .record(_, let sec3) = d3 {
            XCTAssertEqual(sec3, 5)
        } else {
            XCTFail("Expected .record with fractional carry, got \(d3)")
        }

        // Wall-clock jumps backwards by 3600s (NTP), monotonic advances by 6s -> still credits 6s, no negative/huge value
        let backwardWall = t0.addingTimeInterval(-3600)
        let d4 = clock.processTick(now: backwardWall, monotonicSeconds: 124.0, idleSeconds: 0.1)
        XCTAssertEqual(d4, .record(startedAt: backwardWall.addingTimeInterval(-6), durationSeconds: 6))

        // Wall-clock jumps forward by 7200s, monotonic advances by 5s -> still credits 5s (not 7200s!)
        let forwardWall = backwardWall.addingTimeInterval(7200)
        let d5 = clock.processTick(now: forwardWall, monotonicSeconds: 129.0, idleSeconds: 0.1)
        XCTAssertEqual(d5, .record(startedAt: forwardWall.addingTimeInterval(-5), durationSeconds: 5))

        // Process stalled for 180s (>= idleCutoffSeconds) -> re-anchors, does NOT credit 180s
        let d6 = clock.processTick(now: forwardWall.addingTimeInterval(180), monotonicSeconds: 309.0, idleSeconds: 0.1)
        XCTAssertEqual(d6, .anchored)

        // Idle >= 120s -> returns .idle and does not credit
        let d7 = clock.processTick(now: forwardWall.addingTimeInterval(185), monotonicSeconds: 314.0, idleSeconds: 125.0)
        XCTAssertEqual(d7, .idle(125.0))
    }

    func testOverlappingSleepScreenLockAndUserSwitchPauseReasons() {
        var clock = TimeTrackActivityClockState(idleCutoffSeconds: 120.0)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertEqual(clock.processTick(now: t0, monotonicSeconds: 10.0, idleSeconds: 0), .anchored)

        // Lock screen AND then display sleeps
        clock.pause(reason: .screenLocked)
        clock.pause(reason: .screenSleep)
        XCTAssertTrue(clock.isPaused)

        // Display wakes while screen is STILL locked -> MUST stay paused!
        clock.resume(reason: .screenSleep)
        XCTAssertTrue(clock.isPaused)
        if case .paused(let reasons) = clock.processTick(now: t0.addingTimeInterval(600), monotonicSeconds: 610.0, idleSeconds: 0) {
            XCTAssertEqual(reasons, [.screenLocked])
        } else {
            XCTFail("Expected still paused while screenLocked")
        }

        // Screen unlocks -> first tick re-anchors without crediting the 600s sleep/lock duration
        clock.resume(reason: .screenLocked)
        XCTAssertFalse(clock.isPaused)
        XCTAssertEqual(clock.processTick(now: t0.addingTimeInterval(605), monotonicSeconds: 615.0, idleSeconds: 0), .anchored)

        // Subsequent active 5s tick records normally
        XCTAssertEqual(
            clock.processTick(now: t0.addingTimeInterval(610), monotonicSeconds: 620.0, idleSeconds: 0),
            .record(startedAt: t0.addingTimeInterval(605), durationSeconds: 5)
        )

        // Fast user switching pause
        clock.pause(reason: .sessionResigned)
        if case .paused(let reasons) = clock.processTick(now: t0.addingTimeInterval(620), monotonicSeconds: 630.0, idleSeconds: 0) {
            XCTAssertEqual(reasons, [.sessionResigned])
        } else {
            XCTFail("Expected paused during fast user switch")
        }
        clock.resume(reason: .sessionResigned)
        XCTAssertEqual(clock.processTick(now: t0.addingTimeInterval(625), monotonicSeconds: 635.0, idleSeconds: 0), .anchored)
    }

    func testHeadlessBackgroundTimerTracksWithoutOpeningUI() {
        let tracker = TimeTrackerBroker()
        let baseDate = Date(timeIntervalSince1970: 1_800_100_000)
        let lock = NSLock()
        var tickCount = 0

        tracker.idleSecondsProvider = { 0.0 }
        tracker.monotonicSecondsProvider = {
            lock.lock()
            defer { lock.unlock() }
            tickCount += 1
            return Double(tickCount) * 5.0
        }
        tracker.wallDateProvider = {
            lock.lock()
            defer { lock.unlock() }
            return baseDate.addingTimeInterval(Double(tickCount) * 5.0)
        }
        tracker.frontmostAppProvider = {
            ("com.apple.dt.Xcode", "Xcode")
        }

        // Start background timer without creating any SwiftUI View
        tracker.start(interval: 0.05)
        XCTAssertTrue(tracker.isSamplingRunning())

        let exp = expectation(description: "Background timer records activity")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.35) {
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)

        tracker.stop()
        XCTAssertFalse(tracker.isSamplingRunning())
        XCTAssertGreaterThanOrEqual(tracker.summarize().totalActiveSeconds, 5)
    }

    // MARK: - 2. Retention (>500 sessions preserved), Batched Persistence, Teardown Safety, Corruption Protection

    func testPreservesOver500SessionsAndPrunesOnlyByExplicitRetentionDays() {
        let tracker = TimeTrackerBroker()
        tracker.setPersistBatchInterval(3600)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let base = Date(timeIntervalSince1970: 1_800_000_000)

        // Record 1,000 distinct non-merging sessions (each separated by 120s)
        for i in 0..<1000 {
            let bundle = i.isMultiple(of: 2) ? "com.apple.dt.Xcode" : "com.figma.Desktop"
            let name = i.isMultiple(of: 2) ? "Xcode" : "Figma"
            tracker.recordSample(
                bundleID: bundle,
                appName: name,
                durationSeconds: 30,
                now: base.addingTimeInterval(Double(i) * 120.0),
                idleSeconds: 0
            )
        }

        XCTAssertEqual(tracker.currentSessions().count, 1000, "500개 초과 세션이 조용히 삭제되면 안 됩니다.")

        // Export v2 JSON uses dailyBuckets and round-trips all 1,000 sessions
        let json = tracker.exportJSON()
        XCTAssertTrue(json.contains("\"dailyBuckets\""))

        let restored = TimeTrackerBroker()
        let loadResult = restored.importJSON(json)
        XCTAssertEqual(loadResult, .loaded(sessionCount: 1000, ruleCount: AppCategoryRule.builtInDefaults.count))
        XCTAssertEqual(restored.currentSessions().count, 1000)

        // Add one old session (400 days before `base`) and prune with 365-day retention
        let oldDate = cal.date(byAdding: .day, value: -400, to: base)!
        restored.addManualSession(
            appName: "LegacyApp",
            category: .other,
            projectTag: "Old",
            startedAt: oldDate,
            durationSeconds: 600
        )
        XCTAssertEqual(restored.currentSessions().count, 1001)

        let pruned = restored.pruneExpiredSessions(referenceDate: base, calendar: cal)
        XCTAssertEqual(pruned, 1)
        XCTAssertEqual(restored.currentSessions().count, 1000)
    }

    func testBatchedPersistenceAndTeardownNeverSavesEmptyState() {
        let tracker = TimeTrackerBroker()
        let lock = NSLock()
        var persistedPayloads: [String] = []
        var mono = 100.0

        tracker.monotonicSecondsProvider = {
            lock.lock()
            defer { lock.unlock() }
            return mono
        }
        tracker.setPersistBatchInterval(30.0)
        tracker.onPersistState = { json in
            lock.lock()
            persistedPayloads.append(json)
            lock.unlock()
        }

        let base = Date(timeIntervalSince1970: 1_800_000_000)
        // First sample persists (since initial lastPersistMonotonic is -1e9)
        tracker.recordSample(bundleID: "com.apple.dt.Xcode", appName: "Xcode", durationSeconds: 10, now: base, idleSeconds: 0)
        // Next 3 samples within 30s batch window should NOT trigger disk writes
        mono = 105.0
        tracker.recordSample(bundleID: "com.apple.dt.Xcode", appName: "Xcode", durationSeconds: 10, now: base.addingTimeInterval(15), idleSeconds: 0)
        mono = 110.0
        tracker.recordSample(bundleID: "com.apple.dt.Xcode", appName: "Xcode", durationSeconds: 10, now: base.addingTimeInterval(25), idleSeconds: 0)

        lock.lock()
        let writesBeforeTeardown = persistedPayloads.count
        lock.unlock()
        XCTAssertEqual(writesBeforeTeardown, 1, "배치 간격 내 반복 샘플은 쓰기를 묶어야 합니다.")

        // Teardown must flush the 30s total BEFORE clearing memory, and never write empty sessions afterwards!
        tracker.teardown()
        XCTAssertTrue(tracker.currentSessions().isEmpty)

        // Attempt another flush/mutation after teardown -> must not write empty state
        tracker.flushPersistence()

        lock.lock()
        let finalPayloads = persistedPayloads
        lock.unlock()
        XCTAssertEqual(finalPayloads.count, 2, "teardown 직전 1회 flush 후 빈 상태 저장이 없어야 합니다.")

        let verifyTracker = TimeTrackerBroker()
        _ = verifyTracker.importJSON(finalPayloads.last!)
        XCTAssertEqual(verifyTracker.summarize().totalActiveSeconds, 30, "teardown 직전 기록이 유실 없이 보존되어야 합니다.")
    }

    func testCorruptedJSONNeverOverwritesStorageAndLegacyJSONDecodesCleanly() {
        let tracker = TimeTrackerBroker()
        var persistCount = 0
        tracker.onPersistState = { _ in persistCount += 1 }

        let result = tracker.importJSON("{not valid json!!!")
        if case .corrupted = result {
            // expected
        } else {
            XCTFail("Expected .corrupted, got \(result)")
        }
        XCTAssertTrue(tracker.isPersistenceProtectedDueToCorruption())

        // Subsequent activity, toggle, or explicit flush must NOT overwrite corrupted storage
        tracker.recordSample(bundleID: "com.apple.dt.Xcode", appName: "Xcode", durationSeconds: 60, now: Date(), idleSeconds: 0)
        tracker.setTrackingEnabled(false)
        tracker.flushPersistence()
        XCTAssertEqual(persistCount, 0, "손상된 저장 데이터는 빈 기록으로 덮어쓰면 안 됩니다.")

        // Legacy v1 JSON (no version, no dailyBuckets, no isManual/note/matchField/matchMode/isEnabled)
        let legacyJSON = """
        {
          "isTracking": true,
          "rules": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "bundlePrefix": "com.custom.ide",
              "category": "coding",
              "projectTag": "레거시 프로젝트"
            }
          ],
          "sessions": [
            {
              "id": "22222222-2222-2222-2222-222222222222",
              "bundleID": "com.custom.ide",
              "appName": "CustomIDE",
              "category": "coding",
              "projectTag": "레거시 프로젝트",
              "startedAt": 750000000,
              "durationSeconds": 420
            }
          ]
        }
        """
        let legacyResult = tracker.importJSON(legacyJSON)
        XCTAssertEqual(legacyResult, .loaded(sessionCount: 1, ruleCount: 1))
        XCTAssertFalse(tracker.isPersistenceProtectedDueToCorruption())
        XCTAssertEqual(tracker.currentSessions().first?.projectTag, "레거시 프로젝트")
        XCTAssertEqual(tracker.currentSessions().first?.isManual, false)
        XCTAssertEqual(tracker.currentRules().first?.matchField, .bundleID)
        XCTAssertEqual(tracker.currentRules().first?.matchMode, .prefix)
    }

    // MARK: - 3. Aggregation: Day/Week, Midnight, Hour Boundaries, DST, Bundle ID Separation

    func testMidnightHourSplittingAndBundleIDSeparation() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Seoul")!

        // 2026-06-15 23:30:00 KST -> 90 minutes (30m on June 15 hour 23, 60m on June 16 hour 0)
        let june15Late = cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 23, minute: 30))!
        let june16Noon = cal.date(from: DateComponents(year: 2026, month: 6, day: 16, hour: 12, minute: 0))!

        // Two apps with identical appName ("Helper") but different bundleIDs
        let sessions = [
            ActivitySession(bundleID: "com.apple.dt.Xcode", appName: "Xcode", category: .coding, projectTag: "Core", startedAt: june15Late, durationSeconds: 5400),
            ActivitySession(bundleID: "com.alpha.Helper", appName: "Helper", category: .coding, projectTag: "A", startedAt: june16Noon, durationSeconds: 600),
            ActivitySession(bundleID: "com.beta.Helper", appName: "Helper", category: .browsing, projectTag: "B", startedAt: june16Noon.addingTimeInterval(600), durationSeconds: 300)
        ]

        let day15 = TimeTrackAggregator.summarize(sessions: sessions, period: .day(june15Late), calendar: cal)
        XCTAssertEqual(day15.totalActiveSeconds, 1800)
        XCTAssertEqual(day15.hourlySeconds[23], 1800)
        XCTAssertEqual(day15.hourlySeconds[0], 0)

        let day16 = TimeTrackAggregator.summarize(sessions: sessions, period: .day(june16Noon), calendar: cal)
        XCTAssertEqual(day16.totalActiveSeconds, 3600 + 600 + 300)
        XCTAssertEqual(day16.hourlySeconds[0], 3600)
        XCTAssertEqual(day16.hourlySeconds[12], 900)

        // Same appName, different bundleID -> MUST be counted separately
        let helpers = day16.topAppEntries.filter { $0.appName == "Helper" }
        XCTAssertEqual(helpers.count, 2)
        XCTAssertEqual(helpers.first(where: { $0.bundleID == "com.alpha.Helper" })?.seconds, 600)
        XCTAssertEqual(helpers.first(where: { $0.bundleID == "com.beta.Helper" })?.seconds, 300)

        // Weekly summary includes both days and has 7 daily buckets
        let week = TimeTrackAggregator.summarize(sessions: sessions, period: .week(june16Noon), calendar: cal)
        XCTAssertEqual(week.totalActiveSeconds, 5400 + 600 + 300)
        XCTAssertEqual(week.dailyBreakdown.count, 7)
    }

    func testDSTSpringForwardAndFallBackDays() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!

        // Spring forward: 2026-03-08 (02:00 EST jumps to 03:00 EDT)
        // Session starts at 01:30 EST for 60 minutes -> 30m in hour 1, 0m in hour 2, 30m in hour 3
        let springStart = cal.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 1, minute: 30))!
        let springSession = ActivitySession(
            bundleID: "com.apple.dt.Xcode",
            appName: "Xcode",
            category: .coding,
            projectTag: "DST",
            startedAt: springStart,
            durationSeconds: 3600
        )
        let springSummary = TimeTrackAggregator.summarize(sessions: [springSession], period: .day(springStart), calendar: cal)
        XCTAssertEqual(springSummary.totalActiveSeconds, 3600)
        XCTAssertEqual(springSummary.hourlySeconds[1], 1800)
        XCTAssertEqual(springSummary.hourlySeconds[2], 0)
        XCTAssertEqual(springSummary.hourlySeconds[3], 1800)

        // Fall back: 2026-11-01 (01:00–02:00 occurs twice: EDT then EST)
        // Session starts at 00:30 EDT for 180 minutes (3 hours) -> 30m in hour 0, 120m across repeated hour 1, 30m in hour 2
        let fallStart = cal.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 0, minute: 30))!
        let fallSession = ActivitySession(
            bundleID: "com.apple.dt.Xcode",
            appName: "Xcode",
            category: .coding,
            projectTag: "DST",
            startedAt: fallStart,
            durationSeconds: 10_800
        )
        let fallSummary = TimeTrackAggregator.summarize(sessions: [fallSession], period: .day(fallStart), calendar: cal)
        XCTAssertEqual(fallSummary.totalActiveSeconds, 10_800)
        XCTAssertEqual(fallSummary.hourlySeconds[0], 1800)
        XCTAssertEqual(fallSummary.hourlySeconds[1], 7200)
        XCTAssertEqual(fallSummary.hourlySeconds[2], 1800)
    }

    // MARK: - 4. Ordered Rules, No False-Positive Substrings, Preview/Reapply/Undo

    func testOrderedRulesAvoidSubstringFalsePositivesAndSupportPreviewReapplyUndo() {
        let tracker = TimeTrackerBroker()

        // False-positive substring traps ("arc", "git", "code", "term", "mail")
        XCTAssertEqual(tracker.classify(bundleID: "com.apple.archiveutility", appName: "Archive Utility").0, .other)
        XCTAssertEqual(tracker.classify(bundleID: "com.apple.DigitalColorMeter", appName: "Digital Color Meter").0, .other)
        XCTAssertEqual(tracker.classify(bundleID: "com.example.barcode", appName: "Barcode Scanner").0, .other)
        XCTAssertEqual(tracker.classify(bundleID: "com.example.search", appName: "Search Helper").0, .other)
        XCTAssertEqual(tracker.classify(bundleID: "com.example.thumbnailer", appName: "Thumbnailer").0, .other)

        // True matches still work
        XCTAssertEqual(tracker.classify(bundleID: "company.thebrowser.Browser", appName: "Arc").0, .browsing)
        XCTAssertEqual(tracker.classify(bundleID: "com.apple.dt.Xcode", appName: "Xcode").0, .coding)

        // Record sessions before adding custom rules
        let t0 = Date(timeIntervalSince1970: 1_800_200_000)
        tracker.recordSample(bundleID: "com.acme.studio", appName: "Acme Studio", durationSeconds: 1200, now: t0, idleSeconds: 0)
        tracker.addManualSession(appName: "Acme Studio", bundleID: "com.acme.studio", category: .writing, projectTag: "ManualKeep", startedAt: t0.addingTimeInterval(2000), durationSeconds: 600)

        // Ordered rules: first matching wins
        let r1 = AppCategoryRule(matchField: .appName, matchMode: .word, pattern: "Acme", category: .design, projectTag: "Client A")
        let r2 = AppCategoryRule(matchField: .bundleID, matchMode: .prefix, pattern: "com.acme", category: .coding, projectTag: "Client B")
        tracker.setRules([r1, r2])
        XCTAssertEqual(tracker.classify(bundleID: "com.acme.studio", appName: "Acme Studio").1, "Client A")

        // Move r2 above r1 -> now r2 wins!
        tracker.moveRule(fromIndex: 1, toIndex: 0)
        XCTAssertEqual(tracker.classify(bundleID: "com.acme.studio", appName: "Acme Studio").1, "Client B")

        // Preview does not mutate sessions
        let preview = tracker.previewReapplyRules()
        XCTAssertEqual(preview.affectedCount, 1, "수동 기록은 기본 유지하고 자동 기록 1건만 변경 예고해야 합니다.")
        XCTAssertEqual(preview.affectedSeconds, 1200)
        XCTAssertEqual(tracker.currentSessions().first(where: { !$0.isManual })?.projectTag, "일반")

        // Apply to history
        let updated = tracker.reapplyRulesToHistory()
        XCTAssertEqual(updated, 1)
        XCTAssertEqual(tracker.currentSessions().first(where: { !$0.isManual })?.projectTag, "Client B")
        XCTAssertEqual(tracker.currentSessions().first(where: { $0.isManual })?.projectTag, "ManualKeep")

        // Undo restores previous classification
        XCTAssertEqual(tracker.undoLastMutation(), .reapplyRules)
        XCTAssertEqual(tracker.currentSessions().first(where: { !$0.isManual })?.projectTag, "일반")
    }

    // MARK: - 5. Manual Session CRUD + Undo + Filtered CSV (RFC 4180 + Formula Injection)

    func testManualSessionCRUDUndoAndSafeFilteredCSV() {
        let tracker = TimeTrackerBroker()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let day1 = cal.date(from: DateComponents(year: 2026, month: 7, day: 10, hour: 10))!
        let day2 = cal.date(from: DateComponents(year: 2026, month: 7, day: 11, hour: 10))!

        // Add manual session with quotes, commas, newlines, and formula-injection prefixes
        let added = tracker.addManualSession(
            appName: "=SUM(A1:A2), \"Quoted\"\nApp",
            bundleID: "+cmd|'/C calc'!A0",
            category: .writing,
            projectTag: "-Project,Alpha",
            startedAt: day1,
            durationSeconds: 1800,
            note: "@HYPERLINK(\"http://evil\")"
        )
        let otherDay = tracker.addManualSession(
            appName: "OtherDayApp",
            category: .coding,
            projectTag: "Beta",
            startedAt: day2,
            durationSeconds: 900
        )

        // Filtered CSV for day1 & projectTag "-Project,Alpha"
        let csv = tracker.exportCSV(period: .day(day1), projectTag: "-Project,Alpha", calendar: cal)
        XCTAssertFalse(csv.contains("OtherDayApp"))
        XCTAssertTrue(csv.contains("\"'=SUM(A1:A2), \"\"Quoted\"\"\nApp\""), "CSV must neutralize leading '=' and RFC 4180 quote commas/quotes/newlines")
        XCTAssertTrue(csv.contains("'+cmd|'/C calc'!A0"), "CSV must neutralize leading '+'")
        XCTAssertTrue(csv.contains("\"'-Project,Alpha\""), "CSV must neutralize leading '-' and quote comma")
        XCTAssertTrue(csv.contains("\"'@HYPERLINK(\"\"http://evil\"\")\""), "CSV must neutralize leading '@'")

        // Edit session
        XCTAssertTrue(tracker.updateSession(id: added.id, appName: "RenamedApp", durationSeconds: 2400))
        XCTAssertEqual(tracker.currentSessions().first(where: { $0.id == added.id })?.durationSeconds, 2400)

        // Undo edit
        XCTAssertEqual(tracker.undoLastMutation(), .manualEdit)
        XCTAssertEqual(tracker.currentSessions().first(where: { $0.id == added.id })?.durationSeconds, 1800)

        // Delete session + undo delete
        XCTAssertTrue(tracker.deleteSession(id: otherDay.id))
        XCTAssertEqual(tracker.currentSessions().count, 1)
        XCTAssertEqual(tracker.undoLastMutation(), .manualDelete)
        XCTAssertEqual(tracker.currentSessions().count, 2)
    }

    // MARK: - 6. 10-Language Localization Completeness

    func testAllTenLanguagesHaveCompleteTimeTrackLocalizationKeys() {
        let baseKeys = Set(L10nTimeTrackTables.enTable.keys)
        XCTAssertGreaterThanOrEqual(baseKeys.count, 50)
        for key in baseKeys {
            XCTAssertTrue(key.hasPrefix("timetrack."), "All keys must start with timetrack.: \(key)")
        }
        for lang in ResolvedLanguage.allCases {
            let table = L10nTimeTrackTables.table(for: lang)
            for key in baseKeys {
                let value = table[key]
                XCTAssertNotNil(value, "Missing key '\(key)' in language \(lang.rawValue)")
                XCTAssertFalse(value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true, "Empty value for '\(key)' in \(lang.rawValue)")
                XCTAssertEqual(L10n.t(key, lang: lang), value)
            }
        }
    }

    // MARK: - 7. Follow-up: Auto-Prune on Load & Day Change, Legacy v1 & Corruption Protection, Idle Tail Rollback

    func testRetentionAutoPrunesOnLoadAndDayChangeAndProtectsCorruptedAndLegacyV1() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let day1 = cal.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 12, minute: 0))!
        let day2 = cal.date(byAdding: .day, value: 1, to: day1)!
        let oldExpired = cal.date(byAdding: .day, value: -400, to: day1)!
        // Exactly 365 days before day1 (kept on day1, expires on day2!)
        let boundarySessionDate = cal.date(byAdding: .day, value: -365, to: cal.startOfDay(for: day1))!.addingTimeInterval(3600)

        // Build v2 payload with retentionDays = 365 containing 1 expired, 1 boundary, 1 recent session
        let source = TimeTrackerBroker()
        source.setRetentionDays(0) // keep all while seeding
        source.addManualSession(appName: "ExpiredApp", category: .other, projectTag: "Old", startedAt: oldExpired, durationSeconds: 300)
        source.addManualSession(appName: "BoundaryApp", category: .coding, projectTag: "B", startedAt: boundarySessionDate, durationSeconds: 300)
        source.addManualSession(appName: "RecentApp", category: .coding, projectTag: "Now", startedAt: day1, durationSeconds: 300)
        let rawJSON = source.exportJSON().replacingOccurrences(of: "\"retentionDays\":0", with: "\"retentionDays\":365")

        // 1) Importing v2 auto-prunes expired sessions immediately based on wallDateProvider
        let lock = NSLock()
        var currentNow = day1
        var currentMono = 100.0
        let restored = TimeTrackerBroker()
        restored.wallDateProvider = {
            lock.lock(); defer { lock.unlock() }
            return currentNow
        }
        restored.monotonicSecondsProvider = {
            lock.lock(); defer { lock.unlock() }
            return currentMono
        }
        restored.idleSecondsProvider = { 0.0 }
        restored.frontmostAppProvider = { ("com.apple.dt.Xcode", "Xcode") }

        let loaded = restored.importJSON(rawJSON)
        XCTAssertEqual(loaded, .loaded(sessionCount: 2, ruleCount: AppCategoryRule.builtInDefaults.count))
        XCTAssertFalse(restored.currentSessions().contains(where: { $0.appName == "ExpiredApp" }), "만료된 세션은 불러온 직후 자동 정리되어야 합니다.")
        XCTAssertTrue(restored.currentSessions().contains(where: { $0.appName == "BoundaryApp" }))

        // 2) Day changes -> next sampleTick auto-prunes newly expired boundary session
        lock.lock()
        currentNow = day2
        currentMono = 110.0
        lock.unlock()
        _ = restored.sampleTick()
        XCTAssertFalse(restored.currentSessions().contains(where: { $0.appName == "BoundaryApp" }), "날짜가 바뀌면 새로 만료된 세션이 자동 정리되어야 합니다.")
        XCTAssertTrue(restored.currentSessions().contains(where: { $0.appName == "RecentApp" }))

        // 3) Corrupted storage blocks pruning completely
        let corruptedTracker = TimeTrackerBroker()
        corruptedTracker.addManualSession(appName: "KeepMe", category: .other, projectTag: "X", startedAt: oldExpired, durationSeconds: 600)
        _ = corruptedTracker.importJSON("{corrupt")
        XCTAssertTrue(corruptedTracker.isPersistenceProtectedDueToCorruption())
        XCTAssertEqual(corruptedTracker.pruneExpiredSessions(referenceDate: day1, calendar: cal), 0)
        XCTAssertEqual(corruptedTracker.pruneIfDayChanged(referenceDate: day2, calendar: cal), 0)
        XCTAssertEqual(corruptedTracker.currentSessions().count, 1)

        // 4) Legacy v1 JSON sets retentionDays = 0 (unlimited) so old sessions are never silently deleted
        let legacyJSON = """
        {
          "isTracking": true,
          "rules": [],
          "sessions": [
            {
              "id": "33333333-3333-3333-3333-333333333333",
              "bundleID": "com.legacy.app",
              "appName": "LegacyApp",
              "category": "coding",
              "projectTag": "V1",
              "startedAt": 600000000,
              "durationSeconds": 900
            }
          ]
        }
        """
        let v1Tracker = TimeTrackerBroker()
        let v1Res = v1Tracker.importJSON(legacyJSON)
        XCTAssertEqual(v1Res, .loaded(sessionCount: 1, ruleCount: 0))
        XCTAssertEqual(v1Tracker.currentRetentionDays(), 0, "옛 v1 데이터는 사용자가 고르기 전까지 무제한(0)으로 보존해야 합니다.")
        XCTAssertEqual(v1Tracker.currentSessions().count, 1)
    }

    func testIdleTransitionRollsBackTrailingPreIdleActivityWindow() {
        let tracker = TimeTrackerBroker()
        tracker.setIdleCutoffSeconds(120.0)
        tracker.setPersistBatchInterval(3600.0)

        let lock = NSLock()
        let base = Date(timeIntervalSince1970: 1_800_100_000)
        var now = base
        var mono = 1000.0
        var idle = 0.0

        tracker.wallDateProvider = { lock.lock(); defer { lock.unlock() }; return now }
        tracker.monotonicSecondsProvider = { lock.lock(); defer { lock.unlock() }; return mono }
        tracker.idleSecondsProvider = { lock.lock(); defer { lock.unlock() }; return idle }
        tracker.frontmostAppProvider = { ("com.apple.dt.Xcode", "Xcode") }

        // Anchor tick at t=0
        _ = tracker.sampleTick()

        // Active for 60s (12 ticks of 5s, idle = 0)
        for step in 1...12 {
            lock.lock()
            now = base.addingTimeInterval(Double(step * 5))
            mono = 1000.0 + Double(step * 5)
            idle = 0.0
            lock.unlock()
            _ = tracker.sampleTick()
        }
        XCTAssertEqual(tracker.summarize().totalActiveSeconds, 60)

        // Add a manual session overlapping the window (minimum 60s) -> must never be rolled back
        tracker.addManualSession(appName: "ManualCall", category: .communication, projectTag: "Sync", startedAt: base.addingTimeInterval(70), durationSeconds: 60)

        // User stops input at t=60; ticks continue every 5s until t=175 (idle = 5..115)
        for step in 13...35 {
            lock.lock()
            now = base.addingTimeInterval(Double(step * 5))
            mono = 1000.0 + Double(step * 5)
            idle = Double((step - 12) * 5)
            lock.unlock()
            _ = tracker.sampleTick()
        }
        // Before idle cutoff, 60 (active) + 115 (speculative pre-idle) + 60 (manual) = 235s
        XCTAssertEqual(tracker.summarize().totalActiveSeconds, 235)

        // At t=180, idle reaches 120s -> transitions to .idle and rolls back the 115s pre-idle tail!
        lock.lock()
        now = base.addingTimeInterval(180)
        mono = 1180.0
        idle = 120.0
        lock.unlock()
        let idleDecision = tracker.sampleTick()
        XCTAssertEqual(idleDecision, .idle(120.0))
        XCTAssertEqual(tracker.summarize().totalActiveSeconds, 120, "유휴 진입 시 마지막 입력 뒤 선적립된 115초 꼬리만 제거되고 실제 활동 60초 + 수동 60초 = 120초가 남아야 합니다.")

        // Subsequent idle tick must not roll back anything further
        lock.lock()
        now = base.addingTimeInterval(185)
        mono = 1185.0
        idle = 125.0
        lock.unlock()
        _ = tracker.sampleTick()
        XCTAssertEqual(tracker.summarize().totalActiveSeconds, 120)
    }

    // MARK: - 8. Menu Bar Focus Time Formatter & Default-Off Persistence

    func testMenuBarFocusTimeFormatterAndDefaultOffPersistence() {
        XCTAssertEqual(TimeTrackMenuBarFormatter.formatCompactDuration(seconds: -10), "0m")
        XCTAssertEqual(TimeTrackMenuBarFormatter.formatCompactDuration(seconds: 0), "0m")
        XCTAssertEqual(TimeTrackMenuBarFormatter.formatCompactDuration(seconds: 59), "0m")
        XCTAssertEqual(TimeTrackMenuBarFormatter.formatCompactDuration(seconds: 60), "1m")
        XCTAssertEqual(TimeTrackMenuBarFormatter.formatCompactDuration(seconds: 3599), "59m")
        XCTAssertEqual(TimeTrackMenuBarFormatter.formatCompactDuration(seconds: 3600), "1h")
        XCTAssertEqual(TimeTrackMenuBarFormatter.formatCompactDuration(seconds: 3900), "1h 05m")
        XCTAssertEqual(TimeTrackMenuBarFormatter.formatCompactDuration(seconds: 7265), "2h 01m")

        let summary = DailyProductivitySummary(
            totalActiveSeconds: 5400,
            deepWorkSeconds: 3900,
            focusScore: 88,
            hourlySeconds: Array(repeating: 0, count: 24),
            categoryTotals: [],
            topApps: []
        )
        let scoreOnly = TimeTrackMenuBarFormatter.summaryText(
            summary: summary,
            showFocusTime: false,
            scoreText: { "Focus · \($0)" },
            focusTimeText: { "Focus \($0)" }
        )
        let focusTime = TimeTrackMenuBarFormatter.summaryText(
            summary: summary,
            showFocusTime: true,
            scoreText: { "Focus · \($0)" },
            focusTimeText: { "Focus \($0)" }
        )
        XCTAssertEqual(scoreOnly, "Focus · 88")
        XCTAssertEqual(focusTime, "Focus 1h 05m")

        let tracker = TimeTrackerBroker()
        XCTAssertFalse(tracker.isMenuBarFocusTimeEnabled())
        tracker.setMenuBarFocusTimeEnabled(true)
        XCTAssertTrue(tracker.isMenuBarFocusTimeEnabled())

        let encoded = tracker.exportJSON()
        let restored = TimeTrackerBroker()
        XCTAssertEqual(restored.importJSON(encoded), .loaded(sessionCount: 0, ruleCount: AppCategoryRule.builtInDefaults.count))
        XCTAssertTrue(restored.isMenuBarFocusTimeEnabled())

        // Backward compatibility: v2 JSON without showFocusTimeInMenuBar defaults to false
        let withoutField = encoded.replacingOccurrences(of: ",\"showFocusTimeInMenuBar\":true", with: "")
        let legacyV2 = TimeTrackerBroker()
        XCTAssertEqual(legacyV2.importJSON(withoutField), .loaded(sessionCount: 0, ruleCount: AppCategoryRule.builtInDefaults.count))
        XCTAssertFalse(legacyV2.isMenuBarFocusTimeEnabled())
    }
}
