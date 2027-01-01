import CoreGraphics
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class WindowThrowTests: XCTestCase {
    func testDeadZoneReturnsMaximize() {
        let origin = CGPoint(x: 500, y: 500)
        let res = WindowThrowAngleResolver.resolve(
            origin: origin,
            cursor: CGPoint(x: 512, y: 510),
            directionCount: .sixteen,
            deadZone: 28
        )
        XCTAssertTrue(res.isCenterZone)
        XCTAssertNil(res.sectorIndex)
        XCTAssertEqual(res.preset, "maximize")
    }

    func testSixteenDirectionsAllSectorsResolveExact() {
        let origin = CGPoint(x: 1000, y: 500)
        let radius = 120.0
        for sector in WindowThrowAngleResolver.sixteenSectors {
            let rad = sector.centerAngleDeg * .pi / 180.0
            let cursor = CGPoint(
                x: origin.x + cos(rad) * radius,
                y: origin.y + sin(rad) * radius
            )
            let res = WindowThrowAngleResolver.resolve(
                origin: origin,
                cursor: cursor,
                directionCount: .sixteen,
                deadZone: 28,
                hysteresisDeg: 4.0,
                yDownCoordinate: false
            )
            XCTAssertFalse(res.isCenterZone)
            XCTAssertEqual(res.sectorIndex, sector.index, "angle \(sector.centerAngleDeg)")
            XCTAssertEqual(res.preset, sector.preset, "angle \(sector.centerAngleDeg)")
        }
    }

    func testHysteresisPreventsBoundaryJitter() {
        let origin = CGPoint(x: 0, y: 0)
        let r = 100.0
        // Boundary between sector 0 (0 deg, right) and sector 1 (22.5 deg, right_two_thirds) is 11.25 deg.
        let nearInside = CGPoint(x: cos(13.5 * .pi / 180.0) * r, y: sin(13.5 * .pi / 180.0) * r)
        let stayed = WindowThrowAngleResolver.resolve(
            origin: origin,
            cursor: nearInside,
            directionCount: .sixteen,
            deadZone: 20,
            hysteresisDeg: 4.0,
            previousSectorIndex: 0
        )
        XCTAssertEqual(stayed.sectorIndex, 0)

        let pastHysteresis = CGPoint(x: cos(16.5 * .pi / 180.0) * r, y: sin(16.5 * .pi / 180.0) * r)
        let switched = WindowThrowAngleResolver.resolve(
            origin: origin,
            cursor: pastHysteresis,
            directionCount: .sixteen,
            deadZone: 20,
            hysteresisDeg: 4.0,
            previousSectorIndex: 0
        )
        XCTAssertEqual(switched.sectorIndex, 1)
    }

    func testYDownCoordinateFlipMatchesYUp() {
        let origin = CGPoint(x: 400, y: 400)
        // Moving up in Y-down (decreasing Y) must map to "top" (90 deg).
        let res = WindowThrowAngleResolver.resolve(
            origin: origin,
            cursor: CGPoint(x: 400, y: 300),
            directionCount: .sixteen,
            deadZone: 28,
            yDownCoordinate: true
        )
        XCTAssertEqual(res.preset, "top")
    }

    func testStateMachineCommitAndEscapeCancelSuppressesRelease() {
        var sm = WindowThrowStateMachine(directionCount: .sixteen, deadZone: 20, hysteresisDeg: 4.0)

        // 1. idle -> armed -> preview -> commit
        if case .showPreview = sm.handle(.triggerDown(cursor: CGPoint(x: 100, y: 100), displayIndex: 0)) {
            // ok
        } else {
            XCTFail("Expected preview on triggerDown")
        }
        if case .showPreview(_, _, let idx, let res) = sm.handle(.pointerMoved(cursor: CGPoint(x: 200, y: 100), displayIndex: 0)) {
            XCTAssertEqual(idx, 0)
            XCTAssertEqual(res.preset, "right")
        } else {
            XCTFail("Expected preview on pointerMoved")
        }
        XCTAssertEqual(sm.handle(.triggerReleased), .commit(preset: "right", displayIndex: 0))
        XCTAssertEqual(sm.state, .idle)

        // 2. Esc cancels and suppresses subsequent release of the same hold
        _ = sm.handle(.triggerDown(cursor: CGPoint(x: 100, y: 100), displayIndex: 0))
        _ = sm.handle(.pointerMoved(cursor: CGPoint(x: 100, y: 200), displayIndex: 0))
        XCTAssertEqual(sm.handle(.escapePressed), .cancel)
        XCTAssertEqual(sm.state, .idle)
        XCTAssertTrue(sm.isSuppressedUntilRelease)
        XCTAssertEqual(sm.handle(.triggerReleased), .none)
        XCTAssertFalse(sm.isSuppressedUntilRelease)

        // 3. appDeactivated cancels cleanly
        _ = sm.handle(.triggerDown(cursor: CGPoint(x: 100, y: 100), displayIndex: 1))
        XCTAssertEqual(sm.handle(.appDeactivated), .cancel)
        XCTAssertEqual(sm.state, .idle)
    }

    func testMultiMonitorNegativeOriginCoordinateProjection() {
        let primary = DisplayBounds(
            displayID: 1,
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 944),
            backingScaleFactor: 2.0,
            isPrimary: true
        )
        let leftMonitor = DisplayBounds(
            displayID: 2,
            frame: CGRect(x: -1920, y: -100, width: 1920, height: 1080),
            visibleFrame: CGRect(x: -1920, y: -100, width: 1920, height: 1055),
            backingScaleFactor: 1.0,
            isPrimary: false
        )
        let displays = [primary, leftMonitor]
        let leftAXVisible = WindowCoordinateSpace.axVisibleFrame(for: leftMonitor, allDisplays: displays)
        let rect = WindowDisplayPlanner.targetRect(for: "left_two_thirds", visibleBounds: leftAXVisible, gap: 8)

        XCTAssertEqual(WindowDisplayPlanner.bestDisplayIndex(forAXRect: rect, in: displays), 1)
        XCTAssertGreaterThanOrEqual(rect.minX, leftAXVisible.minX)
        XCTAssertLessThanOrEqual(rect.maxX, leftAXVisible.maxX)
        XCTAssertGreaterThan(rect.width, leftAXVisible.width * 0.6)
    }

    func testShortcutConflictDetection() {
        let loopOptionSettings = WindowSwitcherSettings(
            altTabEnabled: true,
            loopRadialEnabled: true,
            loopTriggerKey: .option,
            windowThrowEnabled: true,
            windowThrowTrigger: .controlOptionShift
        )
        let c1 = WindowThrowConflictChecker.conflicts(for: .controlOptionShift, settings: loopOptionSettings)
        XCTAssertTrue(c1.contains(.loopRadialTrigger))

        let safeSettings = WindowSwitcherSettings(
            altTabEnabled: true,
            loopRadialEnabled: true,
            loopTriggerKey: .commandShift,
            windowThrowEnabled: true,
            windowThrowTrigger: .controlOptionShift
        )
        let c2 = WindowThrowConflictChecker.conflicts(for: .controlOptionShift, settings: safeSettings)
        XCTAssertTrue(c2.isEmpty)

        let altTabConflicts = WindowThrowConflictChecker.conflicts(for: .optionShift, settings: safeSettings)
        XCTAssertTrue(altTabConflicts.contains(.altTabSwitcher))
    }

    func testLegacySettingsJSONDefaultsWindowThrowFields() throws {
        let legacyJSON = #"{"dragToEdgeEnabled":true,"globalShortcutsEnabled":true,"unsnapOnDrag":true,"altTabEnabled":true,"loopRadialEnabled":true,"loopTriggerKey":"option","showGhostPreview":true,"liveThumbnailsEnabled":true,"extendedThirdsRing":false}"#
        let decoded = try JSONDecoder().decode(WindowSwitcherSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertFalse(decoded.windowThrowEnabled)
        XCTAssertEqual(decoded.windowThrowTrigger, .controlOptionShift)
        XCTAssertEqual(decoded.windowThrowDirections, .sixteen)
    }

    func testLocalizationKeysPresentInAll10Languages() {
        let requiredKeys = [
            "window.switcher.throw_title",
            "window.switcher.throw_sub",
            "window.switcher.throw_trigger",
            "window.switcher.throw_directions",
            "window.switcher.throw_dir_8",
            "window.switcher.throw_dir_16",
            "window.switcher.throw_trigger_ctrl_opt_shift",
            "window.switcher.throw_trigger_cmd_ctrl",
            "window.switcher.throw_trigger_opt_shift",
            "window.switcher.throw_conflict_fmt",
            "window.throw.esc_cancel"
        ]
        let allLangs: [ResolvedLanguage] = [.en, .ko, .ja, .zhHans, .zhHant, .es, .de, .fr, .ptBR, .it]
        for lang in allLangs {
            let table = L10nWindowTables.table(for: lang)
            for key in requiredKeys {
                XCTAssertNotNil(table[key], "Missing key \(key) for \(lang)")
                XCTAssertFalse(table[key]?.isEmpty ?? true, "Empty key \(key) for \(lang)")
            }
        }
    }
}
