import Foundation
import ModivBrokers
import ModivCore
import XCTest

final class InputRound67Tests: XCTestCase {

    func testRound67DefaultsAreOff() {
        let settings = PointerSettings()
        XCTAssertFalse(settings.dragScrollEnabled)
        XCTAssertEqual(settings.dragScrollTrigger, .middle)
        XCTAssertEqual(settings.dragScrollSpeed, 1.5, accuracy: 0.001)
        XCTAssertFalse(settings.dragScrollNatural)
        XCTAssertTrue(settings.clickThroughActions.isEmpty)

        let effective = EffectivePointerConfig.global(from: settings)
        XCTAssertFalse(effective.dragScrollEnabled)
        XCTAssertTrue(effective.shouldPassThrough(action: .none))
        XCTAssertFalse(effective.shouldPassThrough(action: .navigateBack))
        XCTAssertFalse(effective.shouldPassThrough(action: .missionControl))
    }

    func testLegacySettingsJSONDecodesWithRound67DefaultsOff() {
        let legacyJSON = """
        {
          "reverseExternalMouseWheel": true,
          "reverseHorizontalWheel": false,
          "smoothScrollEnabled": true,
          "smoothStepPx": 36.0,
          "smoothFriction": 0.90,
          "smoothSpeedMultiplier": 1.15,
          "disablePointerAcceleration": false,
          "button4Action": "navigateBack",
          "button5Action": "navigateForward",
          "middleButtonAction": "missionControl",
          "capsLockFastTrack": false,
          "excludedBundleIDs": [],
          "appProfiles": []
        }
        """

        let engine = PointerInertiaEngine()
        engine.importSettingsJSON(legacyJSON)
        let settings = engine.currentSettings()

        XCTAssertFalse(settings.dragScrollEnabled)
        XCTAssertEqual(settings.dragScrollTrigger, .middle)
        XCTAssertEqual(settings.dragScrollSpeed, 1.5, accuracy: 0.001)
        XCTAssertFalse(settings.dragScrollNatural)
        XCTAssertTrue(settings.clickThroughActions.isEmpty)
    }

    func testRound67SettingsJSONRoundTrip() {
        let engine = PointerInertiaEngine()
        engine.updateSettings { s in
            s.dragScrollEnabled = true
            s.dragScrollTrigger = .button4
            s.dragScrollSpeed = 2.25
            s.dragScrollNatural = true
            s.clickThroughActions = [.navigateBack, .smartZoom]
        }

        let exported = engine.exportSettingsJSON()
        let restored = PointerInertiaEngine()
        restored.importSettingsJSON(exported)
        let settings = restored.currentSettings()

        XCTAssertTrue(settings.dragScrollEnabled)
        XCTAssertEqual(settings.dragScrollTrigger, .button4)
        XCTAssertEqual(settings.dragScrollSpeed, 2.25, accuracy: 0.001)
        XCTAssertTrue(settings.dragScrollNatural)
        XCTAssertEqual(settings.clickThroughActions, [.navigateBack, .smartZoom])
    }

    func testDragScrollStateThresholdPanningAndQuickClick() {
        var state = DragScrollState()

        // Mismatched button is ignored.
        state.begin(buttonNumber: 2, x: 100, y: 100)
        let wrongButton = state.update(buttonNumber: 3, x: 120, y: 120, thresholdPx: 4, speed: 2.0, natural: false)
        XCTAssertFalse(wrongButton.shouldConsume)
        XCTAssertFalse(state.isDragging)

        // Small movement below threshold stays pressed without starting pan.
        let subThreshold = state.update(buttonNumber: 2, x: 102, y: 101, thresholdPx: 4, speed: 2.0, natural: false)
        XCTAssertTrue(subThreshold.shouldConsume)
        XCTAssertFalse(subThreshold.didStartDrag)
        XCTAssertEqual(subThreshold.deltaX, 0, accuracy: 0.001)
        XCTAssertEqual(subThreshold.deltaY, 0, accuracy: 0.001)
        XCTAssertFalse(state.isDragging)

        // Movement reaching threshold starts drag and emits scaled delta.
        let started = state.update(buttonNumber: 2, x: 110, y: 100, thresholdPx: 4, speed: 2.0, natural: false)
        XCTAssertTrue(started.shouldConsume)
        XCTAssertTrue(started.didStartDrag)
        XCTAssertEqual(started.deltaX, 20.0, accuracy: 0.001)
        XCTAssertEqual(started.deltaY, 0.0, accuracy: 0.001)

        // Natural direction inverts sign.
        let naturalMove = state.update(buttonNumber: 2, x: 110, y: 106, thresholdPx: 4, speed: 1.5, natural: true)
        XCTAssertTrue(naturalMove.shouldConsume)
        XCTAssertFalse(naturalMove.didStartDrag)
        XCTAssertEqual(naturalMove.deltaX, 0.0, accuracy: 0.001)
        XCTAssertEqual(naturalMove.deltaY, -9.0, accuracy: 0.001)

        // Ending after drag must NOT synthesize a click.
        let dragEnd = state.end(buttonNumber: 2)
        XCTAssertTrue(dragEnd.shouldConsume)
        XCTAssertTrue(dragEnd.wasDragging)
        XCTAssertFalse(dragEnd.shouldSynthesizeClick)
        XCTAssertFalse(state.isPressed)
        XCTAssertFalse(state.isDragging)

        // Quick press-and-release without crossing threshold synthesizes click.
        state.begin(buttonNumber: 2, x: 50, y: 50)
        let quickEnd = state.end(buttonNumber: 2)
        XCTAssertTrue(quickEnd.shouldConsume)
        XCTAssertFalse(quickEnd.wasDragging)
        XCTAssertTrue(quickEnd.shouldSynthesizeClick)
        XCTAssertEqual(quickEnd.buttonNumber, 2)
    }

    func testDragScrollTriggerButtonNumbers() {
        XCTAssertEqual(DragScrollTrigger.middle.mouseButtonNumber, 2)
        XCTAssertEqual(DragScrollTrigger.button4.mouseButtonNumber, 3)
        XCTAssertEqual(DragScrollTrigger.button5.mouseButtonNumber, 4)
    }

    func testPerActionClickThroughAndExcludedAppPriority() {
        let engine = PointerInertiaEngine()
        engine.updateSettings { s in
            s.dragScrollEnabled = true
            s.dragScrollTrigger = .middle
            s.clickThroughActions = [.navigateBack]
            s.excludedBundleIDs = ["com.blender.Blender"]
        }

        let safari = engine.effectiveConfig(for: "com.apple.Safari")
        XCTAssertTrue(safari.dragScrollEnabled)
        XCTAssertTrue(safari.shouldPassThrough(action: .none))
        XCTAssertTrue(safari.shouldPassThrough(action: .navigateBack))
        XCTAssertFalse(safari.shouldPassThrough(action: .navigateForward))

        let blender = engine.effectiveConfig(for: "com.blender.Blender")
        XCTAssertTrue(blender.isExcluded)
        XCTAssertFalse(blender.dragScrollEnabled)
        XCTAssertTrue(blender.shouldPassThrough(action: .navigateForward))
    }

    func testPerAppProfileOverridesDragScrollAndClickThrough() {
        let profile = PointerAppProfile(
            bundleID: "com.figma.Desktop",
            appName: "Figma",
            enabled: true,
            dragScrollEnabled: true,
            dragScrollTrigger: .middle,
            dragScrollSpeed: 2.0,
            dragScrollNatural: true,
            clickThroughActions: [.missionControl]
        )
        XCTAssertEqual(profile.overrideCount, 5)

        let engine = PointerInertiaEngine()
        engine.updateSettings { s in
            s.dragScrollEnabled = false
            s.dragScrollSpeed = 1.2
            s.clickThroughActions = [.navigateBack]
        }
        engine.upsertAppProfile(profile)

        let figma = engine.effectiveConfig(for: "com.figma.Desktop")
        XCTAssertTrue(figma.dragScrollEnabled)
        XCTAssertEqual(figma.dragScrollTrigger, .middle)
        XCTAssertEqual(figma.dragScrollSpeed, 2.0, accuracy: 0.001)
        XCTAssertTrue(figma.dragScrollNatural)
        XCTAssertTrue(figma.shouldPassThrough(action: .missionControl))
        XCTAssertFalse(figma.shouldPassThrough(action: .navigateBack))

        let other = engine.effectiveConfig(for: "com.apple.Safari")
        XCTAssertFalse(other.dragScrollEnabled)
        XCTAssertEqual(other.dragScrollSpeed, 1.2, accuracy: 0.001)
        XCTAssertTrue(other.shouldPassThrough(action: .navigateBack))
        XCTAssertFalse(other.shouldPassThrough(action: .missionControl))
    }

    func testInputRound67LocalizationAll10LanguagesParity() {
        let requiredKeys = [
            "input.drag.card_title",
            "input.drag.enable_title",
            "input.drag.enable_sub",
            "input.drag.trigger",
            "input.drag.trigger_middle",
            "input.drag.trigger_button4",
            "input.drag.trigger_button5",
            "input.drag.speed",
            "input.drag.natural_title",
            "input.drag.natural_sub",
            "input.click_through.card_title",
            "input.click_through.desc",
            "input.click_through.enabled_count",
            "input.profiles.drag_scroll"
        ]

        for lang in ResolvedLanguage.allCases {
            let table = L10nInputTables.table(for: lang)
            for key in requiredKeys {
                let value = table[key]
                XCTAssertNotNil(value, "Missing key \(key) in \(lang.rawValue)")
                XCTAssertFalse((value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(key) in \(lang.rawValue)")
            }
        }
    }
}
