import Foundation
import ModivBrokers
import ModivCore
import XCTest

final class InputRound14Tests: XCTestCase {

    func testLegacyPointerSettingsJSONWithoutAppProfilesDecodesCleanly() throws {
        let legacyJSON = """
        {
          "reverseExternalMouseWheel": true,
          "reverseHorizontalWheel": false,
          "smoothScrollEnabled": true,
          "smoothStepPx": 42.0,
          "smoothFriction": 0.92,
          "smoothSpeedMultiplier": 1.3,
          "disablePointerAcceleration": false,
          "button4Action": "navigateBack",
          "button5Action": "navigateForward",
          "middleButtonAction": "missionControl",
          "capsLockFastTrack": true,
          "excludedBundleIDs": ["com.valvesoftware.steam"]
        }
        """

        let engine = PointerInertiaEngine()
        engine.importSettingsJSON(legacyJSON)
        let settings = engine.currentSettings()

        XCTAssertTrue(settings.reverseExternalMouseWheel)
        XCTAssertFalse(settings.reverseHorizontalWheel)
        XCTAssertEqual(settings.smoothStepPx, 42.0, accuracy: 0.001)
        XCTAssertEqual(settings.smoothFriction, 0.92, accuracy: 0.001)
        XCTAssertEqual(settings.smoothSpeedMultiplier, 1.3, accuracy: 0.001)
        XCTAssertEqual(settings.button4Action, .navigateBack)
        XCTAssertEqual(settings.excludedBundleIDs, ["com.valvesoftware.steam"])
        XCTAssertTrue(settings.appProfiles.isEmpty)

        // With empty appProfiles, behavior is identical to global settings.
        let normalScroll = engine.transformScrollDelta(
            isContinuous: false,
            deltaY: 3,
            deltaX: 1,
            frontmostBundleID: "com.apple.Safari"
        )
        XCTAssertTrue(normalScroll.isExternalWheel)
        XCTAssertTrue(normalScroll.shouldModify)
        XCTAssertEqual(normalScroll.deltaY, -3)
        XCTAssertEqual(normalScroll.deltaX, 1)

        let trackpad = engine.transformScrollDelta(
            isContinuous: true,
            deltaY: 3,
            deltaX: 1,
            frontmostBundleID: "com.apple.Safari"
        )
        XCTAssertFalse(trackpad.isExternalWheel)
        XCTAssertFalse(trackpad.shouldModify)
        XCTAssertEqual(trackpad.deltaY, 3)

        let excluded = engine.transformScrollDelta(
            isContinuous: false,
            deltaY: 3,
            deltaX: 1,
            frontmostBundleID: "com.valvesoftware.steam"
        )
        XCTAssertTrue(excluded.isExternalWheel)
        XCTAssertFalse(excluded.shouldModify)
        XCTAssertEqual(excluded.deltaY, 3)
    }

    func testPerAppProfilePartialOverridesInheritGlobalSettings() {
        let engine = PointerInertiaEngine()
        engine.updateSettings { s in
            s.reverseExternalMouseWheel = true
            s.reverseHorizontalWheel = false
            s.smoothScrollEnabled = true
            s.smoothStepPx = 36.0
            s.smoothFriction = 0.90
            s.smoothSpeedMultiplier = 1.15
            s.button4Action = .navigateBack
            s.button5Action = .navigateForward
            s.middleButtonAction = .missionControl
        }

        // Only override vertical reverse, smoothStepPx, and button4Action; leave others nil.
        engine.upsertAppProfile(PointerAppProfile(
            bundleID: "com.figma.Desktop",
            appName: "Figma",
            enabled: true,
            reverseExternalMouseWheel: false,
            reverseHorizontalWheel: nil,
            smoothScrollEnabled: nil,
            smoothStepPx: 24.0,
            smoothFriction: nil,
            smoothSpeedMultiplier: nil,
            button4Action: .spaceLeft,
            button5Action: nil,
            middleButtonAction: nil
        ))

        let figmaCfg = engine.effectiveConfig(for: "COM.FIGMA.DESKTOP")
        XCTAssertFalse(figmaCfg.isExcluded)
        XCTAssertEqual(figmaCfg.matchedProfileBundleID, "com.figma.desktop")
        // Overridden fields
        XCTAssertFalse(figmaCfg.reverseExternalMouseWheel)
        XCTAssertEqual(figmaCfg.smoothStepPx, 24.0, accuracy: 0.001)
        XCTAssertEqual(figmaCfg.button4Action, .spaceLeft)
        XCTAssertEqual(figmaCfg.action(forMouseButtonNumber: 3), .spaceLeft)
        // Inherited global fields
        XCTAssertFalse(figmaCfg.reverseHorizontalWheel)
        XCTAssertTrue(figmaCfg.smoothScrollEnabled)
        XCTAssertEqual(figmaCfg.smoothFriction, 0.90, accuracy: 0.001)
        XCTAssertEqual(figmaCfg.smoothSpeedMultiplier, 1.15, accuracy: 0.001)
        XCTAssertEqual(figmaCfg.button5Action, .navigateForward)
        XCTAssertEqual(figmaCfg.middleButtonAction, .missionControl)
        XCTAssertEqual(figmaCfg.action(forMouseButtonNumber: 4), .navigateForward)
        XCTAssertEqual(figmaCfg.action(forMouseButtonNumber: 2), .missionControl)

        // Scroll delta reflects vertical reverse=false override.
        let figmaScroll = engine.transformScrollDelta(
            isContinuous: false,
            deltaY: 5,
            deltaX: 2,
            frontmostBundleID: "com.figma.Desktop"
        )
        XCTAssertTrue(figmaScroll.shouldModify) // smoothScrollEnabled is still true
        XCTAssertEqual(figmaScroll.deltaY, 5)
        XCTAssertEqual(figmaScroll.deltaX, 2)

        // Unmatched app still uses global settings.
        let safariScroll = engine.transformScrollDelta(
            isContinuous: false,
            deltaY: 5,
            deltaX: 2,
            frontmostBundleID: "com.apple.Safari"
        )
        XCTAssertEqual(safariScroll.deltaY, -5)
    }

    func testDisabledAppProfileFallsBackToGlobal() {
        let engine = PointerInertiaEngine()
        engine.updateSettings { s in
            s.reverseExternalMouseWheel = true
            s.button4Action = .navigateBack
        }
        engine.upsertAppProfile(PointerAppProfile(
            bundleID: "com.microsoft.VSCode",
            appName: "VS Code",
            enabled: false,
            reverseExternalMouseWheel: false,
            button4Action: .appExpose
        ))

        let cfg = engine.effectiveConfig(for: "com.microsoft.VSCode")
        XCTAssertNil(cfg.matchedProfileBundleID)
        XCTAssertTrue(cfg.reverseExternalMouseWheel)
        XCTAssertEqual(cfg.button4Action, .navigateBack)
    }

    func testExcludedBundleIDTakesPriorityOverPerAppProfile() {
        let engine = PointerInertiaEngine()
        engine.updateSettings { s in
            s.reverseExternalMouseWheel = true
            s.smoothScrollEnabled = true
            s.button4Action = .navigateBack
            s.excludedBundleIDs = ["com.blender.Blender"]
        }
        engine.upsertAppProfile(PointerAppProfile(
            bundleID: "com.blender.Blender",
            appName: "Blender",
            enabled: true,
            reverseExternalMouseWheel: true,
            smoothScrollEnabled: true,
            button4Action: .smartZoom,
            button5Action: .missionControl,
            middleButtonAction: .appExpose
        ))

        let cfg = engine.effectiveConfig(for: "com.blender.Blender")
        XCTAssertTrue(cfg.isExcluded)
        XCTAssertNil(cfg.matchedProfileBundleID)
        XCTAssertEqual(cfg.action(forMouseButtonNumber: 2), SideButtonAction.none)
        XCTAssertEqual(cfg.action(forMouseButtonNumber: 3), SideButtonAction.none)
        XCTAssertEqual(cfg.action(forMouseButtonNumber: 4), SideButtonAction.none)

        let scroll = engine.transformScrollDelta(
            isContinuous: false,
            deltaY: 4,
            deltaX: -2,
            frontmostBundleID: "com.blender.Blender"
        )
        XCTAssertTrue(scroll.isExternalWheel)
        XCTAssertFalse(scroll.shouldModify)
        XCTAssertEqual(scroll.deltaY, 4)
        XCTAssertEqual(scroll.deltaX, -2)
    }

    func testFrontmostAppSwitchClearsInertiaVelocityAndUpdatesEffectiveConfig() {
        let engine = PointerInertiaEngine()
        engine.updateSettings { s in
            s.reverseExternalMouseWheel = true
            s.smoothScrollEnabled = true
            s.smoothStepPx = 40
            s.smoothFriction = 0.91
            s.smoothSpeedMultiplier = 1.2
        }
        engine.upsertAppProfile(PointerAppProfile(
            bundleID: "com.apple.Terminal",
            appName: "Terminal",
            enabled: true,
            reverseExternalMouseWheel: false,
            smoothScrollEnabled: false,
            button4Action: SideButtonAction.none
        ))

        // Activate Safari (global config with smooth scroll enabled) and inject scroll inertia.
        engine.handleFrontmostAppChanged(bundleID: "com.apple.Safari")
        XCTAssertTrue(engine.activeEffectiveConfigSnapshot().smoothScrollEnabled)

        engine.injectPhysicsImpulseForTesting(deltaY: 3.0, deltaX: 1.0)
        let beforeSwitch = engine.currentPhysicsVelocity()
        XCTAssertNotEqual(beforeSwitch.velocityY, 0)
        XCTAssertNotEqual(beforeSwitch.velocityX, 0)

        // Same app notification must not wipe active inertia.
        engine.handleFrontmostAppChanged(bundleID: "com.apple.Safari")
        let sameApp = engine.currentPhysicsVelocity()
        XCTAssertEqual(sameApp.velocityY, beforeSwitch.velocityY, accuracy: 0.001)

        // Switching to Terminal must immediately flush inertia velocity to 0 and swap precomputed config.
        engine.handleFrontmostAppChanged(bundleID: "com.apple.Terminal")
        let afterSwitch = engine.currentPhysicsVelocity()
        XCTAssertEqual(afterSwitch.velocityY, 0, accuracy: 0.0001)
        XCTAssertEqual(afterSwitch.velocityX, 0, accuracy: 0.0001)

        let terminalEffective = engine.activeEffectiveConfigSnapshot()
        XCTAssertEqual(terminalEffective.matchedProfileBundleID, "com.apple.terminal")
        XCTAssertFalse(terminalEffective.reverseExternalMouseWheel)
        XCTAssertFalse(terminalEffective.smoothScrollEnabled)
        XCTAssertEqual(terminalEffective.button4Action, SideButtonAction.none)
    }

    func testUpsertDeduplicatesBundleIDAndRoundTripsJSON() {
        let engine = PointerInertiaEngine()
        let first = PointerAppProfile(
            bundleID: "com.apple.dt.Xcode",
            appName: "Xcode",
            reverseHorizontalWheel: true,
            smoothFriction: 0.85
        )
        engine.upsertAppProfile(first)
        XCTAssertEqual(engine.currentSettings().appProfiles.count, 1)

        // Upsert same bundleID with different casing updates existing profile in place.
        let updated = PointerAppProfile(
            bundleID: "COM.APPLE.DT.XCODE",
            appName: "Xcode",
            reverseHorizontalWheel: false,
            smoothFriction: 0.94,
            middleButtonAction: .smartZoom
        )
        engine.upsertAppProfile(updated)
        XCTAssertEqual(engine.currentSettings().appProfiles.count, 1)
        XCTAssertEqual(engine.currentSettings().appProfiles[0].smoothFriction, 0.94)

        let exported = engine.exportSettingsJSON()
        let restored = PointerInertiaEngine()
        restored.importSettingsJSON(exported)
        XCTAssertEqual(restored.currentSettings().appProfiles.count, 1)
        XCTAssertEqual(restored.effectiveConfig(for: "com.apple.dt.Xcode").middleButtonAction, .smartZoom)

        restored.deleteAppProfile(id: restored.currentSettings().appProfiles[0].id)
        XCTAssertTrue(restored.currentSettings().appProfiles.isEmpty)
    }

    func testInputLocalizationAll10LanguagesParity() {
        let baseKeys = Set(L10nInputTables.enTable.keys)
        XCTAssertGreaterThanOrEqual(baseKeys.count, 70)

        for lang in ResolvedLanguage.allCases {
            let table = L10nInputTables.table(for: lang)
            let keys = Set(table.keys)
            XCTAssertEqual(keys, baseKeys, "Key mismatch in L10nInputTables for language: \(lang.rawValue)")
            for (k, v) in table {
                XCTAssertFalse(v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(k) in \(lang.rawValue)")
                XCTAssertEqual(L10n.t(k, lang: lang), v, "L10n.t lookup mismatch for \(k) in \(lang.rawValue)")
            }
        }
    }
}
