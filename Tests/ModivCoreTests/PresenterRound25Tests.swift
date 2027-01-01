import CoreGraphics
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

private struct FakePresenterSystem: PresenterSystemProviding {
    var accessibilityGranted: Bool = false
    var inputMonitoringGranted: Bool = false
    var secureInputEnabled: Bool = false
    var darkModeEnabled: Bool = false
    var activePID: Int32? = 100
    var activeBundleID: String? = "com.example.editor"
    var windows: [PresenterWindowInfo] = []
    var apps: [PresenterRunningAppInfo] = []

    func isAccessibilityGranted() -> Bool { accessibilityGranted }
    func isInputMonitoringGranted() -> Bool { inputMonitoringGranted }
    func isSecureEventInputEnabled() -> Bool { secureInputEnabled }
    func isDarkModeEnabled() -> Bool { darkModeEnabled }
    func frontmostAppPID() -> Int32? { activePID }
    func frontmostAppBundleID() -> String? { activeBundleID }
    func onScreenWindows() -> [PresenterWindowInfo] { windows }
    func runningApps() -> [PresenterRunningAppInfo] { apps }
}

final class PresenterRound25Tests: XCTestCase {
    // MARK: - Backward-Compatible JSON Decoding

    func testLegacyPresenterSettingsJSONDecodesWithDefaults() throws {
        let legacyJSON = """
        {
          "dimEnabled": true,
          "dimOpacity": 0.6,
          "dimTone": "warm",
          "keycasterEnabled": true,
          "keycasterPosition": "topRight",
          "keycasterShortcutsOnly": false,
          "annotationColorHex": "#EF4444",
          "annotationWidth": 6.0,
          "spotlightEnabled": true,
          "spotlightRadius": 140.0
        }
        """
        let decoded = try JSONDecoder().decode(PresenterSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decoded.dimEnabled)
        XCTAssertEqual(decoded.dimOpacity, 0.6, accuracy: 0.001)
        XCTAssertEqual(decoded.dimTone, .warm)
        XCTAssertTrue(decoded.keycasterEnabled)
        XCTAssertEqual(decoded.keycasterPosition, .topRight)
        XCTAssertFalse(decoded.keycasterShortcutsOnly)
        XCTAssertEqual(decoded.annotationColorHex, "#EF4444")
        XCTAssertEqual(decoded.annotationWidth, 6.0, accuracy: 0.001)
        XCTAssertTrue(decoded.spotlightEnabled)
        XCTAssertEqual(decoded.spotlightRadius, 140.0, accuracy: 0.001)
        // New fields default cleanly without losing existing fields.
        XCTAssertEqual(decoded.dimExcludedBundleIDs, [])
        XCTAssertEqual(decoded.annotationTool, .freehand)
        XCTAssertFalse(decoded.annotationAutoFadeEnabled)
        XCTAssertEqual(decoded.annotationAutoFadeSeconds, 3.0, accuracy: 0.001)
        // Legacy single dimming settings migrate cleanly to both Light and Dark modes.
        XCTAssertEqual(decoded.dimLightOpacity, 0.6, accuracy: 0.001)
        XCTAssertEqual(decoded.dimLightTone, .warm)
        XCTAssertEqual(decoded.dimDarkOpacity, 0.6, accuracy: 0.001)
        XCTAssertEqual(decoded.dimDarkTone, .warm)
        XCTAssertFalse(decoded.dimFnHoldPauseEnabled)
    }

    func testPartialEmptyJSONDecodesWithAllDefaults() throws {
        let decoded = try JSONDecoder().decode(PresenterSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(decoded, PresenterSettings())
    }

    func testDimAppearanceProfilesPersistIndependently() throws {
        var settings = PresenterSettings()
        settings.setDimOpacity(0.25, for: .light)
        settings.setDimTone(.warm, for: .light)
        settings.setDimOpacity(0.75, for: .dark)
        settings.setDimTone(.obsidian, for: .dark)
        settings.dimFnHoldPauseEnabled = true

        XCTAssertEqual(settings.dimStyle(for: .light).opacity, 0.25, accuracy: 0.001)
        XCTAssertEqual(settings.dimStyle(for: .light).tone, .warm)
        XCTAssertEqual(settings.dimStyle(for: .dark).opacity, 0.75, accuracy: 0.001)
        XCTAssertEqual(settings.dimStyle(for: .dark).tone, .obsidian)

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(PresenterSettings.self, from: data)
        XCTAssertEqual(decoded, settings)
    }

    func testFnHoldPauseLogicAndPermissionStates() {
        XCTAssertTrue(PresenterLogic.isFnPressed(flags: [.maskSecondaryFn]))
        XCTAssertFalse(PresenterLogic.isFnPressed(flags: [.maskCommand]))
        XCTAssertFalse(PresenterLogic.isFnPressed(flags: []))
        XCTAssertFalse(PresenterLogic.shouldShowDim(
            dimEnabled: true,
            frontmostBundleID: "com.example.Notes",
            excludedBundleIDs: [],
            pausedByFnHold: true
        ))
        XCTAssertEqual(PresenterLogic.fnHoldPauseState(enabled: false, accessibilityGranted: false, inputMonitoringGranted: false, eventTapActive: false), .disabled)
        XCTAssertEqual(PresenterLogic.fnHoldPauseState(enabled: true, accessibilityGranted: false, inputMonitoringGranted: false, eventTapActive: false), .missingPermissions)
        XCTAssertEqual(PresenterLogic.fnHoldPauseState(enabled: true, accessibilityGranted: false, inputMonitoringGranted: true, eventTapActive: false), .missingAccessibility)
        XCTAssertEqual(PresenterLogic.fnHoldPauseState(enabled: true, accessibilityGranted: true, inputMonitoringGranted: false, eventTapActive: false), .missingInputMonitoring)
        XCTAssertEqual(PresenterLogic.fnHoldPauseState(enabled: true, accessibilityGranted: true, inputMonitoringGranted: true, eventTapActive: false), .tapFailed)
        XCTAssertEqual(PresenterLogic.fnHoldPauseState(enabled: true, accessibilityGranted: true, inputMonitoringGranted: true, eventTapActive: true), .active)
    }

    func testBrokerReportsAppearanceModeAndFnHoldMissingPermissionState() {
        let fake = FakePresenterSystem(
            accessibilityGranted: false,
            inputMonitoringGranted: true,
            darkModeEnabled: true,
            activePID: 100,
            activeBundleID: "com.example.editor"
        )
        let broker = PresenterOverlayBroker(system: fake)
        broker.updateSettings {
            $0.dimEnabled = true
            $0.dimFnHoldPauseEnabled = true
        }
        broker.start()
        let status = broker.runtimeStatus()
        XCTAssertEqual(status.dimAppearanceMode, .dark)
        XCTAssertEqual(status.dimFnHoldState, .missingAccessibility)
        XCTAssertTrue(status.dimActive)
        XCTAssertFalse(status.dimPausedByFn)
        broker.teardown()
    }

    // MARK: - Defect 1: Background Dimming Target Window & Exclusion List

    func testTargetWindowNumberSelectsTopmostNormalLayerWindow() {
        let windows: [PresenterWindowInfo] = [
            PresenterWindowInfo(windowNumber: 11, ownerPID: 200, layer: 25), // status bar
            PresenterWindowInfo(windowNumber: 12, ownerPID: 100, layer: 25), // active app non-normal layer
            PresenterWindowInfo(windowNumber: 42, ownerPID: 100, layer: 0),  // topmost normal window of active app
            PresenterWindowInfo(windowNumber: 41, ownerPID: 100, layer: 0),  // lower window of active app
            PresenterWindowInfo(windowNumber: 99, ownerPID: 200, layer: 0)
        ]
        XCTAssertEqual(PresenterLogic.targetWindowNumber(frontmostPID: 100, windows: windows), 42)
        XCTAssertNotEqual(PresenterLogic.targetWindowNumber(frontmostPID: 100, windows: windows, excluding: [42]), 42)
        XCTAssertNil(PresenterLogic.targetWindowNumber(frontmostPID: 999, windows: windows))
        XCTAssertNil(PresenterLogic.targetWindowNumber(frontmostPID: nil, windows: windows))
    }

    func testDimExclusionMatchesCaseInsensitively() {
        XCTAssertTrue(PresenterLogic.isAppExcluded(
            bundleID: "com.Apple.Terminal",
            excludedBundleIDs: ["  com.apple.terminal  "]
        ))
        XCTAssertFalse(PresenterLogic.shouldShowDim(
            dimEnabled: true,
            frontmostBundleID: "com.apple.Terminal",
            excludedBundleIDs: ["com.apple.terminal"]
        ))
        XCTAssertTrue(PresenterLogic.shouldShowDim(
            dimEnabled: true,
            frontmostBundleID: "com.example.Notes",
            excludedBundleIDs: ["com.apple.terminal"]
        ))
        XCTAssertFalse(PresenterLogic.shouldShowDim(
            dimEnabled: false,
            frontmostBundleID: "com.example.Notes",
            excludedBundleIDs: []
        ))
    }

    // MARK: - Defect 2: Dim Panel In-Place Reuse & Display Connect/Disconnect

    func testDimPanelPlanReusesExistingDisplays() {
        let s1 = PresenterScreenInfo(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        let s2 = PresenterScreenInfo(displayID: 2, frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080))
        let s3 = PresenterScreenInfo(displayID: 3, frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080))

        let plan = PresenterLogic.dimPanelPlan(screens: [s1, s3], existingDisplayIDs: [1, 2])
        XCTAssertEqual(plan.toUpdate, [s1])
        XCTAssertEqual(plan.toCreate, [s3])
        XCTAssertEqual(plan.toRemove, [2])
    }

    // MARK: - Defect 3: Annotation Tool, Color, Arrow/Rect Geometry & Auto-Fade

    func testAnnotationArrowAndRectGeometry() {
        let head = PresenterLogic.arrowGeometry(from: .zero, to: CGPoint(x: 100, y: 0), headLength: 20)
        XCTAssertNotNil(head)
        if let head {
            XCTAssertLessThan(head.left.x, 100)
            XCTAssertLessThan(head.right.x, 100)
            XCTAssertEqual(head.left.y, -head.right.y, accuracy: 0.001)
        }
        XCTAssertNil(PresenterLogic.arrowGeometry(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 5, y: 5)))

        let rect = PresenterLogic.normalizedRect(from: CGPoint(x: 50, y: 80), to: CGPoint(x: 10, y: 20))
        XCTAssertEqual(rect, CGRect(x: 10, y: 20, width: 40, height: 60))
    }

    func testAnnotationAutoFadeAndPruning() {
        let base = Date(timeIntervalSince1970: 1_000)
        var state = AnnotationCanvasState()
        state.addStroke(AnnotationStroke(
            points: [.zero, CGPoint(x: 20, y: 20)],
            colorHex: "#EF4444",
            lineWidth: 5,
            kind: .arrow,
            createdAt: base
        ))
        XCTAssertEqual(state.strokes.first?.kind, .arrow)
        XCTAssertEqual(state.strokes.first?.colorHex, "#EF4444")

        // Default auto-fade off keeps stroke forever
        XCTAssertEqual(PresenterLogic.annotationOpacity(createdAt: base, now: base.addingTimeInterval(100), autoFadeEnabled: false, fadeSeconds: 3), 1.0)
        XCTAssertFalse(state.pruneExpired(now: base.addingTimeInterval(100), autoFadeEnabled: false, fadeSeconds: 3))
        XCTAssertEqual(state.strokes.count, 1)

        // When enabled, opacity fades smoothly and prunes after duration
        XCTAssertEqual(PresenterLogic.annotationOpacity(createdAt: base, now: base.addingTimeInterval(1.0), autoFadeEnabled: true, fadeSeconds: 3.0), 1.0, accuracy: 0.001)
        let midOpacity = PresenterLogic.annotationOpacity(createdAt: base, now: base.addingTimeInterval(2.7), autoFadeEnabled: true, fadeSeconds: 3.0, fadeWindow: 0.6)
        XCTAssertEqual(midOpacity, 0.5, accuracy: 0.01)
        XCTAssertTrue(state.pruneExpired(now: base.addingTimeInterval(3.1), autoFadeEnabled: true, fadeSeconds: 3.0))
        XCTAssertTrue(state.strokes.isEmpty)
    }

    // MARK: - Defect 4: Multi-Monitor Spotlight Coordinates

    func testMultiMonitorScreenSelectionAndLocalCoordinates() {
        let left = PresenterScreenInfo(displayID: 1, frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080))
        let main = PresenterScreenInfo(displayID: 2, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        let screens = [left, main]

        let cursorOnLeft = CGPoint(x: -500, y: 300)
        XCTAssertEqual(PresenterLogic.screenIndex(containing: cursorOnLeft, in: screens), 0)
        XCTAssertEqual(
            PresenterLogic.localPoint(fromGlobal: cursorOnLeft, in: left.frame),
            CGPoint(x: 1420, y: 300)
        )

        let cursorOnMain = CGPoint(x: 200, y: 400)
        XCTAssertEqual(PresenterLogic.screenIndex(containing: cursorOnMain, in: screens), 1)
        XCTAssertEqual(
            PresenterLogic.localPoint(fromGlobal: cursorOnMain, in: main.frame),
            CGPoint(x: 200, y: 400)
        )
    }

    // MARK: - Defect 5: Extended Keycast Formatter & HUD Sizing

    func testKeycastFormatterExtendedKeysAndLayoutOverride() {
        // Punctuation, function keys, navigation, numpad
        XCTAssertEqual(KeycastFormatter.format(keyCode: 33, flags: [], shortcutsOnly: false), "[")
        XCTAssertEqual(KeycastFormatter.format(keyCode: 30, flags: [], shortcutsOnly: false), "]")
        XCTAssertEqual(KeycastFormatter.format(keyCode: 41, flags: [], shortcutsOnly: false), ";")
        XCTAssertEqual(KeycastFormatter.format(keyCode: 43, flags: [], shortcutsOnly: false), ",")
        XCTAssertEqual(KeycastFormatter.format(keyCode: 47, flags: [], shortcutsOnly: false), ".")
        XCTAssertEqual(KeycastFormatter.format(keyCode: 44, flags: [], shortcutsOnly: false), "/")
        XCTAssertEqual(KeycastFormatter.format(keyCode: 50, flags: [], shortcutsOnly: false), "`")
        XCTAssertEqual(KeycastFormatter.format(keyCode: 122, flags: [], shortcutsOnly: false), "F1")
        XCTAssertEqual(KeycastFormatter.format(keyCode: 111, flags: [], shortcutsOnly: false), "F12")
        XCTAssertEqual(KeycastFormatter.format(keyCode: 115, flags: [], shortcutsOnly: false), "Home")
        XCTAssertEqual(KeycastFormatter.format(keyCode: 119, flags: [], shortcutsOnly: false), "End")
        XCTAssertEqual(KeycastFormatter.format(keyCode: 116, flags: [], shortcutsOnly: false), "PgUp")
        XCTAssertEqual(KeycastFormatter.format(keyCode: 121, flags: [], shortcutsOnly: false), "PgDn")
        XCTAssertEqual(KeycastFormatter.format(keyCode: 82, flags: [], shortcutsOnly: false), "Num0")
        XCTAssertEqual(KeycastFormatter.format(keyCode: 76, flags: [], shortcutsOnly: false), "Enter")

        // Layout lookup overrides printable letter key
        let azerty = KeycastFormatter.format(
            keyCode: 0,
            flags: [.maskCommand],
            shortcutsOnly: true,
            isSecureInput: false,
            characterLookup: { code, _ in code == 0 ? "q" : nil }
        )
        XCTAssertEqual(azerty, "⌘Q")

        // Secure input always hides key output even with layout lookup
        let hidden = KeycastFormatter.format(
            keyCode: 0,
            flags: [.maskCommand],
            shortcutsOnly: true,
            isSecureInput: true,
            characterLookup: { _, _ in "q" }
        )
        XCTAssertNil(hidden)
    }

    func testKeycastHUDSizeClampsLongText() {
        let size = PresenterLogic.keycastHUDSize(textWidth: 2500, textHeight: 60, maxScreenWidth: 1280)
        XCTAssertEqual(size.width, 1280 - 72, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(size.height, 80)
    }

    // MARK: - Defect 6: Permissions & 10-Language Localization

    func testKeycasterPermissionStatesAndBrokerStatus() {
        XCTAssertEqual(PresenterLogic.keycasterState(enabled: false, accessibilityGranted: false, inputMonitoringGranted: false, eventTapActive: false), .disabled)
        XCTAssertEqual(PresenterLogic.keycasterState(enabled: true, accessibilityGranted: false, inputMonitoringGranted: false, eventTapActive: false), .missingPermissions)
        XCTAssertEqual(PresenterLogic.keycasterState(enabled: true, accessibilityGranted: false, inputMonitoringGranted: true, eventTapActive: false), .missingAccessibility)
        XCTAssertEqual(PresenterLogic.keycasterState(enabled: true, accessibilityGranted: true, inputMonitoringGranted: false, eventTapActive: false), .missingInputMonitoring)
        XCTAssertEqual(PresenterLogic.keycasterState(enabled: true, accessibilityGranted: true, inputMonitoringGranted: true, eventTapActive: false), .tapFailed)
        XCTAssertEqual(PresenterLogic.keycasterState(enabled: true, accessibilityGranted: true, inputMonitoringGranted: true, eventTapActive: true), .active)

        let fake = FakePresenterSystem(
            accessibilityGranted: false,
            inputMonitoringGranted: true,
            activePID: 100,
            activeBundleID: "com.example.excluded"
        )
        let broker = PresenterOverlayBroker(system: fake)
        broker.updateSettings {
            $0.dimEnabled = true
            $0.dimExcludedBundleIDs = ["com.example.excluded"]
            $0.keycasterEnabled = true
        }
        broker.start()
        let status = broker.runtimeStatus()
        XCTAssertEqual(status.keycasterState, .missingAccessibility)
        XCTAssertTrue(status.dimExcludedActive)
        XCTAssertFalse(status.dimActive)
        broker.teardown()
        XCTAssertFalse(broker.isRunning())
    }

    func testPresenterLocalizationCompleteAcrossTenLanguages() {
        let baseKeys = Set(L10nPresenterTables.enTable.keys)
        XCTAssertFalse(baseKeys.isEmpty)
        for key in baseKeys {
            XCTAssertTrue(key.hasPrefix("presenter."), "Key must start with presenter.: \(key)")
        }
        for lang in ResolvedLanguage.allCases {
            let table = L10nPresenterTables.table(for: lang)
            XCTAssertEqual(Set(table.keys), baseKeys, "Missing or extra keys in \(lang.rawValue)")
            for (k, v) in table {
                XCTAssertFalse(v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(k) in \(lang.rawValue)")
            }
        }
    }

    func testRunGenerationGuardPreventsStaleTasks() {
        var guardState = RunGenerationGuard()
        let token1 = guardState.start()
        XCTAssertTrue(guardState.isCurrent(token1))
        guardState.stop()
        XCTAssertFalse(guardState.isCurrent(token1))
        let token2 = guardState.start()
        XCTAssertFalse(guardState.isCurrent(token1))
        XCTAssertTrue(guardState.isCurrent(token2))
    }
}
