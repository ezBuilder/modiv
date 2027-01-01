import ApplicationServices
import CoreGraphics
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class DialogJumpRound24Tests: XCTestCase {
    // MARK: - 1. Legacy JSON Decode Compatibility

    func testLegacySettingsJSONDecodesSafely() throws {
        let legacyJSON = """
        {
          "autoAttachEnabled": true,
          "favorites": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "name": "다운로드",
              "path": "/Users/tester/Downloads",
              "hotkeyIndex": 1,
              "iconSymbol": "arrow.down.circle.fill"
            },
            {
              "name": "내 프로젝트",
              "path": "/Users/tester/Projects",
              "hotkeyIndex": 2
            }
          ],
          "recentPaths": ["/Users/tester/Documents"]
        }
        """
        let broker = DialogJumpBroker()
        broker.importSettingsJSON(legacyJSON)
        let st = broker.currentSettings()

        XCTAssertTrue(st.autoAttachEnabled)
        XCTAssertEqual(st.favorites.count, 2)
        XCTAssertEqual(st.recentPaths, ["/Users/tester/Documents"])
        XCTAssertTrue(st.rememberAppDefaultFolders, "Legacy JSON should default rememberAppDefaultFolders to true")
        XCTAssertTrue(st.appDefaultFolders.isEmpty, "Legacy JSON should default appDefaultFolders to empty")
        XCTAssertNil(st.favorites[0].defaultKey)
        XCTAssertEqual(st.favorites[1].name, "내 프로젝트")
        XCTAssertEqual(st.favorites[1].iconSymbol, "folder.fill")
    }

    // MARK: - 2. Structural Dialog Detection (Title-less / Non-English / Child AXSheet)

    func testStructuralDetectionFindsUntitledSheetAndStandalonePanels() {
        let savePanelSheet = DialogAXNodeSnapshot(
            role: "AXSheet",
            subrole: "",
            title: "",
            identifier: "",
            frame: CGRect(x: 200, y: 200, width: 640, height: 420),
            children: [
                DialogAXNodeSnapshot(
                    role: "AXSplitGroup",
                    children: [
                        DialogAXNodeSnapshot(role: "AXOutline"),
                        DialogAXNodeSnapshot(role: "AXBrowser")
                    ]
                ),
                DialogAXNodeSnapshot(role: "AXPopUpButton"),
                DialogAXNodeSnapshot(role: "AXTextField", identifier: "saveAsNameTextField"),
                DialogAXNodeSnapshot(role: "AXButton", title: ""),
                DialogAXNodeSnapshot(role: "AXButton", title: "")
            ]
        )
        let hostWindow = DialogAXNodeSnapshot(
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: "Document 1",
            frame: CGRect(x: 100, y: 100, width: 1000, height: 700),
            children: [savePanelSheet]
        )

        let detected = DialogJumpMatcher.detectDialog(
            in: hostWindow,
            appName: "Preview",
            bundleID: "com.apple.Preview",
            pid: 4242
        )
        XCTAssertNotNil(detected)
        XCTAssertEqual(detected?.role, "AXSheet")
        XCTAssertEqual(detected?.isSheet, true)
        XCTAssertEqual(detected?.isSavePanel, true)
        XCTAssertEqual(detected?.pid, 4242)
    }

    func testStructuralDetectionIgnoresRegularFinderBrowserWindow() {
        let finderBrowser = DialogAXNodeSnapshot(
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: "Documents",
            frame: CGRect(x: 100, y: 100, width: 900, height: 600),
            children: [
                DialogAXNodeSnapshot(
                    role: "AXSplitGroup",
                    children: [
                        DialogAXNodeSnapshot(role: "AXOutline"),
                        DialogAXNodeSnapshot(role: "AXBrowser")
                    ]
                ),
                DialogAXNodeSnapshot(role: "AXPopUpButton"),
                DialogAXNodeSnapshot(role: "AXButton", title: "Back"),
                DialogAXNodeSnapshot(role: "AXButton", title: "Forward")
            ]
        )
        let detected = DialogJumpMatcher.detectDialog(
            in: finderBrowser,
            appName: "Finder",
            bundleID: "com.apple.finder",
            pid: 100
        )
        XCTAssertNil(detected, "Regular Finder browser window must not be misclassified as an Open/Save dialog")
    }

    func testGoToFolderInputExcludesSaveAsFilenameField() {
        let saveFieldFrame = CGRect(x: 300, y: 360, width: 220, height: 24)
        let goToFieldFrame = CGRect(x: 260, y: 300, width: 320, height: 28)
        let root = DialogAXNodeSnapshot(
            role: "AXSheet",
            children: [
                DialogAXNodeSnapshot(role: "AXTextField", identifier: "saveAsNameTextField", frame: saveFieldFrame),
                DialogAXNodeSnapshot(
                    role: "AXSheet",
                    children: [
                        DialogAXNodeSnapshot(role: "AXComboBox", identifier: "goToPathField", frame: goToFieldFrame)
                    ]
                )
            ]
        )
        let found = DialogJumpMatcher.findGoToFolderInput(in: root, excludedSaveFieldFrames: [saveFieldFrame])
        XCTAssertEqual(found?.identifier, "goToPathField")
        XCTAssertEqual(found?.frame, goToFieldFrame)
    }

    // MARK: - 3. Safe CF Type Checking

    func testSafeCastRejectsMismatchedCFTypes() {
        let wrongType: CFTypeRef = "not-an-ax-element" as CFString
        XCTAssertNil(DialogJumpBroker.safeCastAXElement(wrongType))
        XCTAssertNil(DialogJumpBroker.safeCastAXValue(wrongType))
        XCTAssertNil(DialogJumpBroker.safeCastAXElement(nil))
        XCTAssertNil(DialogJumpBroker.safeCastAXValue(nil))
    }

    // MARK: - 4. Jump Behavior (Zero Silent Fallback to Finder, Preserves Filename)

    func testJumpFailsWithoutSilentFinderFallback() {
        let broker = DialogJumpBroker()
        var finderCalled = false

        broker.accessibilityCheckProvider = { true }
        broker.directoryExistsProvider = { $0 == "/mock/docs" }
        broker.activeDialogProvider = { nil }
        broker.finderOpener = { _ in
            finderCalled = true
            return true
        }

        // Case A: no active dialog
        let noDialogRes = broker.jumpToActiveDialog(path: "/mock/docs")
        XCTAssertFalse(noDialogRes.succeeded)
        XCTAssertEqual(noDialogRes.failureReason, .noActiveDialog)
        XCTAssertFalse(finderCalled, "Must never silently fall back to Finder when no dialog is active")

        // Case B: missing folder
        let missingRes = broker.jumpToActiveDialog(path: "/mock/nonexistent")
        XCTAssertFalse(missingRes.succeeded)
        XCTAssertEqual(missingRes.failureReason, .folderMissing)
        XCTAssertFalse(finderCalled)

        // Case C: active dialog exists, navigation fails -> must NOT open Finder
        let dialog = ActiveDialogInfo(
            appName: "TextEdit",
            bundleID: "com.apple.TextEdit",
            role: "AXSheet",
            frame: CGRect(x: 100, y: 100, width: 600, height: 400),
            isSavePanel: true,
            pid: 555,
            isSheet: true
        )
        broker.activeDialogProvider = { dialog }
        broker.dialogNavigator = { _, path in
            .failed(.goToSheetNotFound, path: path, appBundleID: dialog.bundleID)
        }
        let navFailRes = broker.jumpToActiveDialog(path: "/mock/docs")
        XCTAssertFalse(navFailRes.succeeded)
        XCTAssertEqual(navFailRes.failureReason, .goToSheetNotFound)
        XCTAssertFalse(finderCalled, "Must never silently fall back to Finder when dialog jump fails")

        // Case D: missing accessibility permission
        broker.accessibilityCheckProvider = { false }
        let permRes = broker.jumpToActiveDialog(path: "/mock/docs", targetDialog: dialog)
        XCTAssertFalse(permRes.succeeded)
        XCTAssertEqual(permRes.failureReason, .missingAccessibility)
        XCTAssertFalse(finderCalled)
    }

    func testJumpSuccessRecordsRecentAndAppDefaultAndPreservesFilename() {
        let broker = DialogJumpBroker()
        let dialog = ActiveDialogInfo(
            appName: "TextEdit",
            bundleID: "com.apple.TextEdit",
            role: "AXSheet",
            frame: CGRect(x: 100, y: 100, width: 600, height: 400),
            isSavePanel: true,
            pid: 555,
            isSheet: true
        )
        broker.accessibilityCheckProvider = { true }
        broker.directoryExistsProvider = { $0 == "/mock/projects" }
        broker.activeDialogProvider = { dialog }
        broker.dialogNavigator = { d, path in
            DialogJumpResult(
                succeeded: true,
                mode: .jumpedDialog,
                targetPath: path,
                appBundleID: d.bundleID,
                preservedFilename: "report.md"
            )
        }

        let res = broker.jumpToActiveDialog(path: "/mock/projects")
        XCTAssertTrue(res.succeeded)
        XCTAssertEqual(res.mode, .jumpedDialog)
        XCTAssertEqual(res.preservedFilename, "report.md")
        XCTAssertEqual(broker.currentSettings().recentPaths.first, "/mock/projects")
        XCTAssertEqual(
            DialogJumpMatcher.defaultFolder(for: "com.apple.TextEdit", in: broker.currentSettings()),
            "/mock/projects"
        )
    }

    func testExplicitOpenFolderInFinderUsesFinderOpener() {
        let broker = DialogJumpBroker()
        var openedPath: String?
        broker.directoryExistsProvider = { $0 == "/mock/target" }
        broker.finderOpener = { path in
            openedPath = path
            return true
        }

        let res = broker.openFolderInFinder(path: "/mock/target")
        XCTAssertTrue(res.succeeded)
        XCTAssertEqual(res.mode, .openedInFinder)
        XCTAssertEqual(openedPath, "/mock/target")
    }

    // MARK: - 5. Per-App Default Folder Memory

    func testPerAppDefaultMemoryToggleAndClear() {
        var st = DialogJumpSettings(rememberAppDefaultFolders: true)
        DialogJumpMatcher.rememberAppDefault(bundleID: "com.apple.Notes", path: "/mock/notes", in: &st)
        XCTAssertEqual(DialogJumpMatcher.defaultFolder(for: "com.apple.Notes", in: st), "/mock/notes")

        st.rememberAppDefaultFolders = false
        DialogJumpMatcher.rememberAppDefault(bundleID: "com.apple.Safari", path: "/mock/safari", in: &st)
        XCTAssertNil(DialogJumpMatcher.defaultFolder(for: "com.apple.Notes", in: st))
        XCTAssertNil(DialogJumpMatcher.defaultFolder(for: "com.apple.Safari", in: st))

        st.rememberAppDefaultFolders = true
        DialogJumpMatcher.removeAppDefault(bundleID: "com.apple.Notes", from: &st)
        XCTAssertNil(DialogJumpMatcher.defaultFolder(for: "com.apple.Notes", in: st))

        DialogJumpMatcher.rememberAppDefault(bundleID: "com.a.one", path: "/mock/1", in: &st)
        DialogJumpMatcher.rememberAppDefault(bundleID: "com.a.two", path: "/mock/2", in: &st)
        DialogJumpMatcher.clearAllAppDefaults(in: &st)
        XCTAssertTrue(st.appDefaultFolders.isEmpty)
    }

    // MARK: - 6. Default Favorite Localization vs Custom Name Preservation

    func testLocalizedDefaultNamesAndCustomRenamePreservation() {
        let home = "/Users/tester"
        var st = DialogJumpSettings(favorites: DialogJumpMatcher.defaultFavorites(homePath: home))
        let loc: (String) -> String = { key in
            L10nDialogJumpTables.table(for: .ja)[key] ?? key
        }

        let downloadsName = DialogJumpMatcher.localizedDisplayName(for: st.favorites[0], homePath: home, localize: loc)
        XCTAssertEqual(downloadsName, "ダウンロード")

        // User renames Downloads -> must preserve custom name even when locale changes
        let downloadsID = st.favorites[0].id
        DialogJumpMatcher.renameFavorite(id: downloadsID, newName: "Work Inbox", in: &st)
        XCTAssertNil(st.favorites[0].defaultKey)
        let renamedDisplay = DialogJumpMatcher.localizedDisplayName(for: st.favorites[0], homePath: home, localize: loc)
        XCTAssertEqual(renamedDisplay, "Work Inbox")

        // Legacy Korean default name still translates when path matches standard folder
        let legacyFav = FavoriteFolder(name: "다운로드", path: "\(home)/Downloads", hotkeyIndex: 1, defaultKey: nil)
        XCTAssertEqual(
            DialogJumpMatcher.localizedDisplayName(for: legacyFav, homePath: home, localize: loc),
            "ダウンロード"
        )
    }

    // MARK: - 7. Permissions & Attach Panel State / Geometry

    func testPermissionStatusStickyDenialAndStatusCommand() {
        let broker = DialogJumpBroker()
        broker.accessibilityCheckProvider = { false }
        broker.finderAutomationCheckProvider = { .denied }

        let p1 = broker.permissionStatus()
        XCTAssertFalse(p1.accessibilityGranted)
        XCTAssertEqual(p1.finderAutomation, .denied)

        // Subsequent passive notDetermined keeps known denial
        broker.finderAutomationCheckProvider = { .notDetermined }
        let p2 = broker.permissionStatus()
        XCTAssertEqual(p2.finderAutomation, .denied)

        let cmd = broker.execute(command: "dialogjump.status", arguments: [:])
        XCTAssertEqual(cmd["ok"] as? Bool, true)
        XCTAssertEqual(cmd["accessibility_granted"] as? Bool, false)
        XCTAssertEqual(cmd["finder_automation"] as? String, "denied")
    }

    func testAttachPanelGeometryStaysInsideVisibleScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let panelSize = CGSize(width: 248, height: 340)

        // Normal dialog with space on right
        let normalDialog = CGRect(x: 200, y: 300, width: 600, height: 400)
        let rightFrame = DialogJumpPanelGeometry.attachPanelFrame(
            dialogFrameAppKit: normalDialog,
            panelSize: panelSize,
            screenVisibleFrames: [screen]
        )
        XCTAssertGreaterThanOrEqual(rightFrame.minX, normalDialog.maxX)
        XCTAssertTrue(screen.contains(rightFrame))

        // Dialog near right edge -> flips to left and stays on screen
        let edgeDialog = CGRect(x: 800, y: 300, width: 620, height: 400)
        let leftFrame = DialogJumpPanelGeometry.attachPanelFrame(
            dialogFrameAppKit: edgeDialog,
            panelSize: panelSize,
            screenVisibleFrames: [screen]
        )
        XCTAssertLessThanOrEqual(leftFrame.maxX, edgeDialog.minX)
        XCTAssertTrue(screen.contains(leftFrame))

        // AX top-left to AppKit bottom-left conversion
        let converted = DialogJumpPanelGeometry.convertAXFrameToAppKit(
            CGRect(x: 100, y: 50, width: 400, height: 300),
            primaryScreenMaxY: 900
        )
        XCTAssertEqual(converted, CGRect(x: 100, y: 550, width: 400, height: 300))
    }

    func testAttachPanelStateMarksMissingFoldersAndIncludesFinderAndRecent() {
        let broker = DialogJumpBroker()
        let dialog = ActiveDialogInfo(
            appName: "Preview",
            bundleID: "com.apple.Preview",
            role: "AXSheet",
            frame: CGRect(x: 100, y: 100, width: 600, height: 400),
            isSavePanel: false,
            pid: 777
        )
        broker.directoryExistsProvider = { $0 == "/mock/exists" }
        broker.finderWindowProvider = {
            ([FinderWindowSnapshot(title: "exists", path: "/mock/exists")], .granted)
        }
        _ = broker.discoverOpenFinderWindows()
        broker.updateSettings { st in
            st.favorites = [
                FavoriteFolder(name: "Alive", path: "/mock/exists", hotkeyIndex: 1),
                FavoriteFolder(name: "Gone", path: "/mock/missing", hotkeyIndex: 2)
            ]
            st.recentPaths = ["/mock/missing"]
        }

        let state = broker.buildAttachPanelState(for: dialog)
        XCTAssertEqual(state.favorites.count, 2)
        XCTAssertTrue(state.favorites[0].exists)
        XCTAssertFalse(state.favorites[1].exists)
        XCTAssertEqual(state.finderWindows.count, 1)
        XCTAssertTrue(state.finderWindows[0].exists)
        XCTAssertEqual(state.recentFolders.count, 1)
        XCTAssertFalse(state.recentFolders[0].exists)
    }

    // MARK: - 8. Lifecycle (start / stop / teardown)

    func testAutoAttachLifecycleStartStopTeardown() {
        let broker = DialogJumpBroker()
        broker.updateSettings { $0.autoAttachEnabled = true }
        broker.start()
        XCTAssertTrue(broker.isAutoAttachScheduled())
        broker.stop()
        XCTAssertFalse(broker.isAutoAttachScheduled())
        broker.teardown()
        XCTAssertFalse(broker.isAutoAttachScheduled())
    }

    @MainActor
    func testDetectionFinishingAfterStopDoesNotReopenPanel() async {
        let broker = DialogJumpBroker()
        let dialog = ActiveDialogInfo(
            appName: "Preview", bundleID: "com.apple.Preview", role: "AXSheet",
            frame: CGRect(x: 100, y: 100, width: 600, height: 400), isSavePanel: false, pid: 777
        )
        broker.accessibilityCheckProvider = { true }
        broker.finderAutomationCheckProvider = { .granted }
        broker.finderWindowProvider = { ([], .granted) }
        broker.directoryExistsProvider = { _ in true }
        broker.activeDialogProvider = { dialog }
        let shown = PanelShowCounter()
        broker.attachPanelPresenter = { state in if state != nil { shown.count += 1 } }
        broker.updateSettings { $0.autoAttachEnabled = true }

        broker.start()
        broker.pollAutoAttachTick()
        await drain(broker)
        XCTAssertGreaterThan(shown.count, 0, "Panel must appear while auto-attach runs")

        broker.stop()
        await drain(broker)
        shown.count = 0
        broker.pollAutoAttachTick()
        await drain(broker)
        XCTAssertEqual(shown.count, 0, "A late detection must not reopen the panel after stop()")
    }

    @MainActor
    private func drain(_ broker: DialogJumpBroker) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            broker.detectActiveFileDialogAsync { _ in DispatchQueue.main.async { done.resume() } }
        }
    }

    // MARK: - Go-To container safety

    func testHostWindowOfSheetIsNeverTreatedAsGoToWindow() {
        let host = AXUIElementCreateApplication(900_001)
        let sheet = AXUIElementCreateApplication(900_002)
        let goTo = AXUIElementCreateApplication(900_003)
        XCTAssertFalse(DialogJumpBroker.isNewGoToWindow(host, dialogRoot: sheet, hostWindow: host))
        XCTAssertFalse(DialogJumpBroker.isNewGoToWindow(sheet, dialogRoot: sheet, hostWindow: host))
        XCTAssertFalse(DialogJumpBroker.isNewGoToWindow(goTo, dialogRoot: sheet, hostWindow: nil))
        XCTAssertTrue(DialogJumpBroker.isNewGoToWindow(goTo, dialogRoot: sheet, hostWindow: host))
    }

    // MARK: - 9. 10-Language Table Key Parity

    func testAllTenDialogJumpLocalizationTablesHaveMatchingKeys() {
        let refKeys = Set(L10nDialogJumpTables.enTable.keys)
        XCTAssertFalse(refKeys.isEmpty)
        for lang in ResolvedLanguage.allCases {
            let table = L10nDialogJumpTables.table(for: lang)
            XCTAssertEqual(Set(table.keys), refKeys, "Key mismatch for \(lang.rawValue)")
            for (k, v) in table {
                XCTAssertFalse(v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(lang.rawValue): \(k)")
            }
        }
    }
}

@MainActor
private final class PanelShowCounter {
    var count = 0
}
