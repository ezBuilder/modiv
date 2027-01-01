import CoreGraphics
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class MXMouseChordingAndSnapTests: XCTestCase {

    // MARK: - 1. Chording State Machine

    func testChordingDefaultsAreSafeAndDisabled() {
        let defaults = MXMouseChordingSettings()
        XCTAssertFalse(defaults.chordingEnabled)
        XCTAssertEqual(defaults.chordWindowMs, 150)
        XCTAssertFalse(defaults.cursorSnappingEnabled, "Cursor snapping MUST default to false")
        XCTAssertGreaterThanOrEqual(defaults.cursorSnapCooldownMs, 100)
    }

    func testChordingDisabledPassesEverythingThrough() {
        var sm = MXChordStateMachine()
        let down = sm.handleButtonDown(
            .back,
            location: CGPoint(x: 10, y: 20),
            at: 1.0,
            enabled: false,
            windowMs: 150,
            bindings: MXChordBinding.builtInDefaults
        )
        XCTAssertEqual(down, .passThrough)
        XCTAssertEqual(sm.phase, .idle)

        let up = sm.handleButtonUp(.back, enabled: false)
        XCTAssertEqual(up, .passThrough)
    }

    func testChordingMatchesPairWithinWindowInEitherOrder() {
        let bindings = [
            MXChordBinding(id: "bf", primary: .back, secondary: .forward, action: .missionControl, enabled: true)
        ]

        // Order A: back -> forward
        var smA = MXChordStateMachine()
        let d1 = smA.handleButtonDown(.back, location: CGPoint(x: 100, y: 100), at: 10.0, enabled: true, windowMs: 150, bindings: bindings)
        guard case let .deferFirstButton(btn, _, _) = d1 else {
            return XCTFail("Expected deferFirstButton, got \(d1)")
        }
        XCTAssertEqual(btn, .back)

        let d2 = smA.handleButtonDown(.forward, location: CGPoint(x: 100, y: 100), at: 10.08, enabled: true, windowMs: 150, bindings: bindings)
        XCTAssertEqual(d2, .fireChord(bindingID: "bf", action: .missionControl, first: .back, second: .forward))

        // Both releases consumed and return cleanly to idle
        XCTAssertEqual(smA.handleButtonUp(.back, enabled: true), .consume)
        XCTAssertNotEqual(smA.phase, .idle)
        XCTAssertEqual(smA.handleButtonUp(.forward, enabled: true), .consume)
        XCTAssertEqual(smA.phase, .idle)

        // Order B: forward -> back
        var smB = MXChordStateMachine()
        _ = smB.handleButtonDown(.forward, location: CGPoint(x: 50, y: 50), at: 20.0, enabled: true, windowMs: 150, bindings: bindings)
        let d3 = smB.handleButtonDown(.back, location: CGPoint(x: 50, y: 50), at: 20.14, enabled: true, windowMs: 150, bindings: bindings)
        XCTAssertEqual(d3, .fireChord(bindingID: "bf", action: .missionControl, first: .forward, second: .back))
        XCTAssertEqual(smB.handleButtonUp(.forward, enabled: true), .consume)
        XCTAssertEqual(smB.handleButtonUp(.back, enabled: true), .consume)
        XCTAssertEqual(smB.phase, .idle)
    }

    func testChordingSingleButtonUpReplaysNormalClick() {
        var sm = MXChordStateMachine()
        let loc = CGPoint(x: 240, y: 360)
        let d1 = sm.handleButtonDown(.back, location: loc, at: 5.0, enabled: true, windowMs: 150, bindings: MXChordBinding.builtInDefaults)
        guard case .deferFirstButton = d1 else {
            return XCTFail("Expected deferFirstButton, got \(d1)")
        }

        let up = sm.handleButtonUp(.back, enabled: true)
        XCTAssertEqual(up, .replayNormalClick(button: .back, downLocation: loc))
        XCTAssertEqual(sm.phase, .idle)
    }

    func testChordingTimeoutFlushesDeferredDownAndPassesSubsequentUp() {
        var sm = MXChordStateMachine()
        let loc = CGPoint(x: 120, y: 220)
        let d1 = sm.handleButtonDown(.middle, location: loc, at: 1.0, enabled: true, windowMs: 150, bindings: MXChordBinding.builtInDefaults)
        guard case let .deferFirstButton(_, token, _) = d1 else {
            return XCTFail("Expected deferFirstButton, got \(d1)")
        }

        // Before deadline: no flush
        XCTAssertNil(sm.checkTimeout(token: token, at: 1.10, windowMs: 150))

        // At/after deadline: flush deferred down
        let flushed = sm.checkTimeout(token: token, at: 1.16, windowMs: 150)
        XCTAssertEqual(flushed, .flushDeferredDown(button: .middle, downLocation: loc))

        // Releasing held button now passes through and resets to idle
        XCTAssertEqual(sm.handleButtonUp(.middle, enabled: true), .passThrough)
        XCTAssertEqual(sm.phase, .idle)
    }

    func testChordingNonMatchingSecondButtonFlushesFirstAndPassesSecond() {
        let bindings = [
            MXChordBinding(id: "bf", primary: .back, secondary: .forward, action: .missionControl, enabled: true)
        ]
        var sm = MXChordStateMachine()
        let loc = CGPoint(x: 15, y: 25)
        _ = sm.handleButtonDown(.back, location: loc, at: 3.0, enabled: true, windowMs: 150, bindings: bindings)
        let d2 = sm.handleButtonDown(.left, location: CGPoint(x: 15, y: 25), at: 3.05, enabled: true, windowMs: 150, bindings: bindings)
        XCTAssertEqual(d2, .flushDeferredDownAndPassSecond(first: .back, firstDownLocation: loc))
        XCTAssertEqual(sm.handleButtonUp(.back, enabled: true), .passThrough)
        XCTAssertEqual(sm.phase, .idle)
    }

    func testChordingDuplicateDownIsConsumedAndResetClearsPhase() {
        var sm = MXChordStateMachine()
        _ = sm.handleButtonDown(.back, at: 2.0, enabled: true, windowMs: 150, bindings: MXChordBinding.builtInDefaults)
        XCTAssertEqual(
            sm.handleButtonDown(.back, at: 2.02, enabled: true, windowMs: 150, bindings: MXChordBinding.builtInDefaults),
            .consume
        )
        sm.reset()
        XCTAssertEqual(sm.phase, .idle)
    }

    func testChordingWindowClampingAndLegacyJSONDecode() throws {
        XCTAssertEqual(MXChordStateMachine.clampedWindowMs(10), 50)
        XCTAssertEqual(MXChordStateMachine.clampedWindowMs(900), 500)
        XCTAssertEqual(MXChordStateMachine.clampedWindowMs(180), 180)

        let emptyJSON = Data("{}".utf8)
        let decoded = try JSONDecoder().decode(MXMouseChordingSettings.self, from: emptyJSON)
        XCTAssertFalse(decoded.chordingEnabled)
        XCTAssertFalse(decoded.cursorSnappingEnabled)
        XCTAssertEqual(decoded.chordWindowMs, 150)

        var custom = MXMouseChordingSettings(chordingEnabled: true, chordWindowMs: 220, cursorSnappingEnabled: true, cursorSnapCooldownMs: 600)
        custom.chordBindings[0].action = .spotlight
        let data = try JSONEncoder().encode(custom)
        let roundTrip = try JSONDecoder().decode(MXMouseChordingSettings.self, from: data)
        XCTAssertEqual(roundTrip, custom)
    }

    // MARK: - 2. Cursor Snapping Policy (Default OFF, Strictly No Auto-Click)

    func testCursorSnapDisabledByDefaultSkips() {
        var policy = MXCursorSnapPolicy()
        let candidate = MXCursorSnapCandidate(
            pid: 1234,
            windowTitle: "Confirm",
            isDialogOrSheet: true,
            buttonFrameQuartz: CGRect(x: 500, y: 300, width: 100, height: 32),
            screenBoundsQuartz: CGRect(x: 0, y: 0, width: 1440, height: 900)
        )
        let decision = policy.evaluate(
            candidate: candidate,
            currentCursorQuartz: CGPoint(x: 100, y: 100),
            enabled: MXMouseChordingSettings().cursorSnappingEnabled,
            cooldownMs: 400,
            at: 10.0
        )
        XCTAssertEqual(decision, .skip(reason: .disabled))
    }

    func testCursorSnapMovesToCenterOnlyForValidDialogAndRespectsCooldown() {
        var policy = MXCursorSnapPolicy()
        let candidate = MXCursorSnapCandidate(
            pid: 4242,
            windowTitle: "Save",
            isDialogOrSheet: true,
            buttonFrameQuartz: CGRect(x: 600, y: 400, width: 80, height: 30),
            screenBoundsQuartz: CGRect(x: 0, y: 0, width: 1440, height: 900)
        )

        let first = policy.evaluate(
            candidate: candidate,
            currentCursorQuartz: CGPoint(x: 50, y: 50),
            enabled: true,
            cooldownMs: 400,
            at: 10.0
        )
        guard case let .snap(target, _) = first else {
            return XCTFail("Expected snap, got \(first)")
        }
        XCTAssertEqual(target.x, 640, accuracy: 0.01)
        XCTAssertEqual(target.y, 415, accuracy: 0.01)

        // Same dialog within cooldown -> skipped
        let repeated = policy.evaluate(
            candidate: candidate,
            currentCursorQuartz: CGPoint(x: 50, y: 50),
            enabled: true,
            cooldownMs: 400,
            at: 10.2
        )
        XCTAssertEqual(repeated, .skip(reason: .cooldownActive))

        // After cooldown -> allowed again
        let afterCooldown = policy.evaluate(
            candidate: candidate,
            currentCursorQuartz: CGPoint(x: 50, y: 50),
            enabled: true,
            cooldownMs: 400,
            at: 10.5
        )
        if case .snap = afterCooldown {
            // ok
        } else {
            XCTFail("Expected snap after cooldown, got \(afterCooldown)")
        }
    }

    func testCursorSnapSkipsInvalidNonDialogOutOfBoundsAndAlreadyInside() {
        var policy = MXCursorSnapPolicy()
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

        let nonDialog = MXCursorSnapCandidate(pid: 1, isDialogOrSheet: false, buttonFrameQuartz: CGRect(x: 100, y: 100, width: 80, height: 30), screenBoundsQuartz: screen)
        XCTAssertEqual(policy.evaluate(candidate: nonDialog, currentCursorQuartz: .zero, enabled: true, cooldownMs: 400, at: 1.0), .skip(reason: .notDialogOrSheet))

        let zeroFrame = MXCursorSnapCandidate(pid: 1, isDialogOrSheet: true, buttonFrameQuartz: CGRect(x: 100, y: 100, width: 0, height: 30), screenBoundsQuartz: screen)
        XCTAssertEqual(policy.evaluate(candidate: zeroFrame, currentCursorQuartz: .zero, enabled: true, cooldownMs: 400, at: 1.0), .skip(reason: .invalidFrame))

        let nanFrame = MXCursorSnapCandidate(pid: 1, isDialogOrSheet: true, buttonFrameQuartz: CGRect(x: CGFloat.nan, y: 100, width: 80, height: 30), screenBoundsQuartz: screen)
        XCTAssertEqual(policy.evaluate(candidate: nanFrame, currentCursorQuartz: .zero, enabled: true, cooldownMs: 400, at: 1.0), .skip(reason: .invalidFrame))

        let offScreen = MXCursorSnapCandidate(pid: 1, isDialogOrSheet: true, buttonFrameQuartz: CGRect(x: 3000, y: 100, width: 80, height: 30), screenBoundsQuartz: screen)
        XCTAssertEqual(policy.evaluate(candidate: offScreen, currentCursorQuartz: .zero, enabled: true, cooldownMs: 400, at: 1.0), .skip(reason: .outOfBounds))

        let valid = MXCursorSnapCandidate(pid: 1, isDialogOrSheet: true, buttonFrameQuartz: CGRect(x: 400, y: 400, width: 80, height: 30), screenBoundsQuartz: screen)
        XCTAssertEqual(policy.evaluate(candidate: valid, currentCursorQuartz: CGPoint(x: 440, y: 415), enabled: true, cooldownMs: 400, at: 1.0), .skip(reason: .alreadyInsideButton))
    }

    // MARK: - 3. 10-Language Localization Parity

    func testChordingAndSnapLocalizationTenLanguageParity() {
        let enKeys = Set(L10nMXMouseChordingTables.en.keys)
        XCTAssertEqual(enKeys.count, 15)

        for lang in ResolvedLanguage.allCases {
            let table = L10nMXMouseChordingTables.table(for: lang)
            let missing = enKeys.subtracting(table.keys)
            let extra = Set(table.keys).subtracting(enKeys)
            XCTAssertTrue(missing.isEmpty, "Missing chording/snap keys in \(lang.rawValue): \(missing.sorted())")
            XCTAssertTrue(extra.isEmpty, "Extra chording/snap keys in \(lang.rawValue): \(extra.sorted())")

            for key in enKeys {
                let value = L10n.t(key, lang: lang)
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(key) in \(lang.rawValue)")
                XCTAssertNotEqual(value, key, "Unresolved key \(key) in \(lang.rawValue)")
            }
        }
    }
}
