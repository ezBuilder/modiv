import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class MXMouseRound16Tests: XCTestCase {

    // MARK: - 1. Per-App Profile "Follow Global" & Legacy JSON Compatibility

    func testNewProfileDefaultsToNilAndFollowsGlobalChanges() {
        var settings = MXMouseSettings()
        settings.scrollEngineMode = .logiSmooth
        settings.scrollSpeedMultiplier = 0.75
        settings.thumbWheelRole = .horizontalScroll
        settings.backAction = .navigateBack
        settings.forwardAction = .navigateForward
        settings.middleAction = .systemDefault
        settings.tiltLeftAction = .desktopLeft
        settings.tiltRightAction = .desktopRight
        settings.thumbGestures = MXGestureMap(
            tap: .missionControl,
            swipeUp: .missionControl,
            swipeDown: .appExpose,
            swipeLeft: .desktopLeft,
            swipeRight: .desktopRight,
            thresholdPx: 55
        )

        let safariProfile = MXAppProfile(bundleID: "com.apple.Safari", appName: "Safari")
        XCTAssertNil(safariProfile.scrollMode)
        XCTAssertNil(safariProfile.scrollSpeedMultiplier)
        XCTAssertNil(safariProfile.thumbWheelRole)
        XCTAssertNil(safariProfile.backAction)
        XCTAssertNil(safariProfile.forwardAction)
        XCTAssertNil(safariProfile.middleAction)
        XCTAssertNil(safariProfile.tiltLeftAction)
        XCTAssertNil(safariProfile.tiltRightAction)
        XCTAssertNil(safariProfile.thumbGestures)
        XCTAssertEqual(safariProfile.overrideCount, 0)

        settings.appProfiles = [safariProfile]

        let table1 = MXProfileLookupTable(settings: settings)
        let resolved1 = table1.resolve(forBundleID: "com.apple.Safari")
        XCTAssertEqual(resolved1.matchedProfileBundleID, "com.apple.Safari")
        XCTAssertEqual(resolved1.thumbWheelRole, .horizontalScroll)
        XCTAssertEqual(resolved1.backAction, .navigateBack)
        XCTAssertEqual(resolved1.middleAction, .systemDefault)
        XCTAssertEqual(resolved1.tiltLeftAction, .desktopLeft)
        XCTAssertEqual(resolved1.thumbGestures.tap, .missionControl)

        // Global changes propagate automatically to nil fields
        settings.thumbWheelRole = .zoomInOut
        settings.backAction = .copy
        settings.middleAction = .missionControl
        settings.tiltLeftAction = .tabPrevious
        settings.thumbGestures.tap = .spotlight

        let table2 = MXProfileLookupTable(settings: settings)
        let resolved2 = table2.resolve(forBundleID: "COM.APPLE.SAFARI")
        XCTAssertEqual(resolved2.thumbWheelRole, .zoomInOut)
        XCTAssertEqual(resolved2.backAction, .copy)
        XCTAssertEqual(resolved2.middleAction, .missionControl)
        XCTAssertEqual(resolved2.tiltLeftAction, .tabPrevious)
        XCTAssertEqual(resolved2.thumbGestures.tap, .spotlight)
    }

    func testLegacyProfileJSONPreservesExplicitValuesAndDefaultsMissingNewFieldsToNil() throws {
        let legacyJSON = """
        {
          "bundleID": "com.microsoft.VSCode",
          "appName": "VS Code",
          "enabled": true,
          "scrollMode": "crispLines",
          "scrollSpeedMultiplier": 0.9,
          "thumbWheelRole": "switchTabs",
          "backAction": "undo",
          "forwardAction": "redo",
          "middleAction": "systemDefault"
        }
        """
        let data = try XCTUnwrap(legacyJSON.data(using: .utf8))
        let decoded = try JSONDecoder().decode(MXAppProfile.self, from: data)

        XCTAssertEqual(decoded.bundleID, "com.microsoft.VSCode")
        XCTAssertEqual(decoded.appName, "VS Code")
        XCTAssertTrue(decoded.enabled)
        XCTAssertEqual(decoded.scrollMode, .crispLines)
        XCTAssertEqual(decoded.scrollSpeedMultiplier, 0.9)
        XCTAssertEqual(decoded.thumbWheelRole, .switchTabs)
        XCTAssertEqual(decoded.backAction, .undo)
        XCTAssertEqual(decoded.forwardAction, .redo)
        XCTAssertEqual(decoded.middleAction, .systemDefault)
        XCTAssertNil(decoded.tiltLeftAction)
        XCTAssertNil(decoded.tiltRightAction)
        XCTAssertNil(decoded.thumbGestures)
        XCTAssertEqual(decoded.overrideCount, 6)
    }

    func testPerAppOverridesAndDisabledProfileFallback() {
        var settings = MXMouseSettings()
        settings.thumbWheelRole = .horizontalScroll
        settings.tiltLeftAction = .desktopLeft
        settings.tiltRightAction = .desktopRight
        settings.thumbGestures = MXGestureMap(
            tap: .missionControl,
            swipeUp: .missionControl,
            swipeDown: .appExpose,
            swipeLeft: .desktopLeft,
            swipeRight: .desktopRight
        )

        let customGestures = MXGestureMap(
            tap: .spotlight,
            swipeUp: .copy,
            swipeDown: .paste,
            swipeLeft: .tabPrevious,
            swipeRight: .tabNext,
            thresholdPx: 48
        )
        let activeProfile = MXAppProfile(
            bundleID: "com.figma.Desktop",
            appName: "Figma",
            enabled: true,
            scrollMode: .hiresRaw,
            scrollSpeedMultiplier: 0.4,
            thumbWheelRole: .zoomInOut,
            backAction: .undo,
            forwardAction: .redo,
            middleAction: .systemDefault,
            tiltLeftAction: .tabPrevious,
            tiltRightAction: .tabNext,
            thumbGestures: customGestures
        )
        let disabledProfile = MXAppProfile(
            bundleID: "com.apple.Terminal",
            appName: "Terminal",
            enabled: false,
            thumbWheelRole: .volumeControl,
            backAction: .paste
        )
        settings.appProfiles = [activeProfile, disabledProfile]

        let table = MXProfileLookupTable(settings: settings)

        let figma = table.resolve(forBundleID: "com.figma.Desktop")
        XCTAssertEqual(figma.scrollMode, .hiresRaw)
        XCTAssertEqual(figma.scrollSpeedMultiplier, 0.4)
        XCTAssertEqual(figma.thumbWheelRole, .zoomInOut)
        XCTAssertEqual(figma.backAction, .undo)
        XCTAssertEqual(figma.forwardAction, .redo)
        XCTAssertEqual(figma.tiltLeftAction, .tabPrevious)
        XCTAssertEqual(figma.tiltRightAction, .tabNext)
        XCTAssertEqual(figma.thumbGestures, customGestures)

        // Disabled profile must fall back completely to global
        let terminal = table.resolve(forBundleID: "com.apple.Terminal")
        XCTAssertNil(terminal.matchedProfileBundleID)
        XCTAssertEqual(terminal.thumbWheelRole, .horizontalScroll)
        XCTAssertEqual(terminal.backAction, settings.backAction)
    }

    // MARK: - 2. Unified Event Path & Zero State Leak on App Switch

    func testThumbWheelAccumulatorStepsAndReset() {
        var acc = MXThumbWheelAccumulator()
        // At thumbWheelSpeed = 1.0, stepThreshold = 36
        XCTAssertEqual(acc.consume(rotation: 20, thumbWheelSpeed: 1.0), 0)
        XCTAssertEqual(acc.residual, 20)
        XCTAssertEqual(acc.consume(rotation: 20, thumbWheelSpeed: 1.0), 1)
        XCTAssertEqual(acc.residual, 4)

        // Reset clears residual so next app never inherits leftover rotation
        acc.reset()
        XCTAssertEqual(acc.residual, 0)
        XCTAssertEqual(acc.consume(rotation: 20, thumbWheelSpeed: 1.0), 0)
        XCTAssertEqual(acc.residual, 20)
    }

    func testAppSwitchUpdatesEffectiveConfigAndFlushesScrollAndThumbState() {
        let engine = MXPointerScrollEngine.shared
        let original = engine.currentSettings()
        defer {
            engine.updateSettings({ $0 = original }, syncHardware: false, applySystemPointer: false)
            engine.handleFrontmostAppChanged(bundleID: nil)
        }

        var testSettings = MXMouseSettings()
        testSettings.thumbWheelRole = .horizontalScroll
        testSettings.backAction = .navigateBack
        testSettings.appProfiles = [
            MXAppProfile(
                bundleID: "com.test.AppA",
                appName: "App A",
                enabled: true,
                scrollMode: .logiSmooth,
                thumbWheelRole: .switchTabs,
                backAction: .undo
            ),
            MXAppProfile(
                bundleID: "com.test.AppB",
                appName: "App B",
                enabled: true,
                scrollMode: .crispLines,
                thumbWheelRole: .zoomInOut,
                backAction: .copy
            ),
        ]

        engine.updateSettings({ $0 = testSettings }, syncHardware: false, applySystemPointer: false)

        // Switch to App A without any UI open
        engine.handleFrontmostAppChanged(bundleID: "com.test.AppA")
        let cfgA = engine.activeEffectiveConfigSnapshot()
        XCTAssertEqual(cfgA.matchedProfileBundleID, "com.test.AppA")
        XCTAssertEqual(cfgA.scrollMode, .logiSmooth)
        XCTAssertEqual(cfgA.thumbWheelRole, .switchTabs)
        XCTAssertEqual(cfgA.backAction, .undo)

        // Inject smooth scroll velocity and partial thumb wheel residual in App A
        engine.injectScrollImpulseForTesting(deltaY: -120.0, deltaX: 42.0)
        let stepsBeforeSwitch = engine.injectThumbWheelRotationForTesting(rotation: 24)
        XCTAssertEqual(stepsBeforeSwitch, 0)
        XCTAssertGreaterThan(abs(engine.currentScrollVelocityForTesting().y), 0.1)
        XCTAssertGreaterThan(abs(engine.currentScrollVelocityForTesting().x), 0.1)
        XCTAssertEqual(engine.currentThumbResidualForTesting(), 24)

        // Switch to App B -> active config updates immediately AND scroll/thumb state is zeroed
        engine.handleFrontmostAppChanged(bundleID: "com.test.AppB")
        let cfgB = engine.activeEffectiveConfigSnapshot()
        XCTAssertEqual(cfgB.matchedProfileBundleID, "com.test.AppB")
        XCTAssertEqual(cfgB.scrollMode, .crispLines)
        XCTAssertEqual(cfgB.thumbWheelRole, .zoomInOut)
        XCTAssertEqual(cfgB.backAction, .copy)

        let velAfter = engine.currentScrollVelocityForTesting()
        XCTAssertEqual(velAfter.x, 0.0, accuracy: 0.0001)
        XCTAssertEqual(velAfter.y, 0.0, accuracy: 0.0001)
        XCTAssertEqual(engine.currentThumbResidualForTesting(), 0)

        // Switching to unknown app falls back to global
        engine.handleFrontmostAppChanged(bundleID: "com.test.Unknown")
        let cfgGlobal = engine.activeEffectiveConfigSnapshot()
        XCTAssertNil(cfgGlobal.matchedProfileBundleID)
        XCTAssertEqual(cfgGlobal.thumbWheelRole, .horizontalScroll)
        XCTAssertEqual(cfgGlobal.backAction, .navigateBack)
    }

    // MARK: - 3. Versioned JSON Backup & Restore + Validation + Diff Preview

    func testBackupEncodeDecodeRoundTripAndDiffPreview() throws {
        var current = MXMouseSettings()
        current.hardwareDPI = 1200
        current.scrollEngineMode = .logiSmooth
        current.appProfiles = [
            MXAppProfile(bundleID: "com.apple.Safari", appName: "Safari", thumbWheelRole: .switchTabs),
            MXAppProfile(bundleID: "com.old.RemovedApp", appName: "Removed App", backAction: .undo),
        ]

        var incoming = current
        incoming.hardwareDPI = 2400
        incoming.scrollEngineMode = .crispLines
        incoming.thumbWheelRole = .zoomInOut
        incoming.appProfiles = [
            MXAppProfile(bundleID: "com.apple.Safari", appName: "Safari", thumbWheelRole: .zoomInOut),
            MXAppProfile(bundleID: "com.new.AddedApp", appName: "Added App", forwardAction: .redo),
        ]

        let data = try MXProfileBackupCodec.encodeBackup(settings: incoming)
        let result = MXProfileBackupCodec.decodeAndPreview(data: data, against: current)

        switch result {
        case .failure(let err):
            XCTFail("Expected valid backup preview, got error: \(err)")
        case .success(let preview):
            XCTAssertEqual(preview.archive.schemaVersion, MXProfileBackupArchive.currentSchemaVersion)
            XCTAssertEqual(preview.archive.format, MXProfileBackupArchive.expectedFormat)
            XCTAssertTrue(preview.hasChanges)
            XCTAssertTrue(preview.globalChanges.contains(.hardwareDPI))
            XCTAssertTrue(preview.globalChanges.contains(.scrollEngine))
            XCTAssertTrue(preview.globalChanges.contains(.thumbWheel))
            XCTAssertEqual(preview.addedProfiles.map(\.bundleID), ["com.new.AddedApp"])
            XCTAssertEqual(preview.updatedProfiles.map(\.bundleID), ["com.apple.Safari"])
            XCTAssertEqual(preview.removedProfiles.map(\.bundleID), ["com.old.RemovedApp"])
            XCTAssertEqual(preview.unchangedProfileCount, 0)
        }
    }

    func testBackupRejectsCorruptedJSONWrongFormatNewerVersionAndOutOfRangeValues() throws {
        let current = MXMouseSettings()

        // 1. Corrupted JSON
        let badJSON = Data("{ not valid json".utf8)
        XCTAssertEqual(
            MXProfileBackupCodec.decodeAndPreview(data: badJSON, against: current),
            .failure(.invalidJSON)
        )

        // 2. Unsupported format
        let wrongFormat = Data("""
        {"schemaVersion": 1, "format": "other.app.backup", "exportedAtISO8601": "2026-01-01T00:00:00Z", "settings": {}}
        """.utf8)
        XCTAssertEqual(
            MXProfileBackupCodec.decodeAndPreview(data: wrongFormat, against: current),
            .failure(.unsupportedFormat(found: "other.app.backup"))
        )

        // 3. Invalid schema version (0)
        let zeroVersion = Data("""
        {"schemaVersion": 0, "format": "modiv.mxmouse.profile-backup", "exportedAtISO8601": "2026-01-01T00:00:00Z", "settings": {}}
        """.utf8)
        XCTAssertEqual(
            MXProfileBackupCodec.decodeAndPreview(data: zeroVersion, against: current),
            .failure(.invalidSchemaVersion(found: 0))
        )

        // 4. Newer schema version (99)
        let futureVersion = Data("""
        {"schemaVersion": 99, "format": "modiv.mxmouse.profile-backup", "exportedAtISO8601": "2026-01-01T00:00:00Z", "settings": {}}
        """.utf8)
        XCTAssertEqual(
            MXProfileBackupCodec.decodeAndPreview(data: futureVersion, against: current),
            .failure(.newerSchemaVersion(found: 99, maxSupported: MXProfileBackupArchive.currentSchemaVersion))
        )

        // 5. Out-of-range hardwareDPI
        var badDPI = MXMouseSettings()
        badDPI.hardwareDPI = 99999
        let badDPIArchive = MXProfileBackupArchive(settings: badDPI)
        let badDPIData = try JSONEncoder().encode(badDPIArchive)
        if case .failure(.outOfRange(let field, _)) = MXProfileBackupCodec.decodeAndPreview(data: badDPIData, against: current) {
            XCTAssertEqual(field, "hardwareDPI")
        } else {
            XCTFail("Expected outOfRange error for hardwareDPI")
        }

        // 6. Duplicate bundleID in appProfiles
        var dupProfiles = MXMouseSettings()
        dupProfiles.appProfiles = [
            MXAppProfile(bundleID: "com.apple.Safari", appName: "Safari"),
            MXAppProfile(bundleID: "COM.APPLE.SAFARI", appName: "Safari Dup"),
        ]
        let dupData = try JSONEncoder().encode(MXProfileBackupArchive(settings: dupProfiles))
        if case .failure(.invalidProfile) = MXProfileBackupCodec.decodeAndPreview(data: dupData, against: current) {
            // expected
        } else {
            XCTFail("Expected invalidProfile error for duplicate bundleID")
        }
    }

    func testApplyValidatedBackupUpdatesEngineWithoutHardwareSync() throws {
        let engine = MXPointerScrollEngine.shared
        let original = engine.currentSettings()
        defer {
            engine.updateSettings({ $0 = original }, syncHardware: false, applySystemPointer: false)
            engine.handleFrontmostAppChanged(bundleID: nil)
        }

        var target = MXMouseSettings()
        target.hardwareDPI = 1800
        target.thumbWheelRole = .volumeControl
        target.appProfiles = [
            MXAppProfile(bundleID: "com.backup.TestApp", appName: "Backup App", backAction: .copy)
        ]

        let data = try MXProfileBackupCodec.encodeBackup(settings: target)
        let preview = try MXProfileBackupCodec.decodeAndPreview(data: data, against: engine.currentSettings()).get()

        engine.applyValidatedBackup(preview)
        let updated = engine.currentSettings()
        XCTAssertEqual(updated.hardwareDPI, 1800)
        XCTAssertEqual(updated.thumbWheelRole, .volumeControl)
        XCTAssertEqual(engine.effectiveConfig(forBundleID: "com.backup.TestApp").backAction, .copy)
    }

    // MARK: - 4. 10-Language Localization Parity

    func testMXMouseLocalizationTenLanguageParity() {
        let enKeys = Set(L10nMXMouseTables.en.keys)
        XCTAssertGreaterThan(enKeys.count, 100, "Expected rich mxmouse localization table")

        for lang in ResolvedLanguage.allCases {
            let table = L10nMXMouseTables.table(for: lang)
            let missing = enKeys.subtracting(table.keys)
            let extra = Set(table.keys).subtracting(enKeys)
            XCTAssertTrue(missing.isEmpty, "Missing mxmouse keys in \(lang.rawValue): \(missing.sorted())")
            XCTAssertTrue(extra.isEmpty, "Extra mxmouse keys in \(lang.rawValue): \(extra.sorted())")

            for key in enKeys {
                let value = L10n.t(key, lang: lang)
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(key) in \(lang.rawValue)")
                XCTAssertNotEqual(value, key, "Unresolved localization key \(key) in \(lang.rawValue)")
            }
        }
    }
}
