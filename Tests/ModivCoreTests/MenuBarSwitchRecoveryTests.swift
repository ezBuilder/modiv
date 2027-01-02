import Foundation
import XCTest
@testable import ModivBrokers

final class MenuBarSwitchRecoveryTests: XCTestCase {
    private var tempDirectoryURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-menubar-switch-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirectoryURL = dir
    }

    override func tearDownWithError() throws {
        if let dir = tempDirectoryURL, FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirectoryURL = nil
        try super.tearDownWithError()
    }

    // MARK: - Policy, Document Safety, and Bookmark Path Validation

    func testPolicyDefaultsAndAppleExclusion() {
        XCTAssertFalse(MenuBarSwitchPolicy.defaultEnabled)
        XCTAssertTrue(MenuBarSwitchPolicy.isProtectedBundleID("com.apple.controlcenter", selfBundleID: "com.modiv.app"))
        XCTAssertTrue(MenuBarSwitchPolicy.isProtectedBundleID("COM.APPLE.SystemUIServer", selfBundleID: "com.modiv.app"))
        XCTAssertTrue(MenuBarSwitchPolicy.isProtectedBundleID("com.modiv.app", selfBundleID: "com.modiv.app"))
        XCTAssertTrue(MenuBarSwitchPolicy.isProtectedBundleID("", selfBundleID: "com.modiv.app"))
        XCTAssertFalse(MenuBarSwitchPolicy.isProtectedBundleID("com.example.alpha", selfBundleID: "com.modiv.app"))
    }

    func testDocumentHandlesDuplicatesNonBooleanEntriesAndAmbiguousOwners() throws {
        let validEntries: [MenuBarSwitchDocument.Entry] = [
            .init(owner: "com.example.alpha", isAllowed: true, coveredBundleIDs: ["com.example.alpha", "com.example.shared"]),
            .init(owner: "com.example.beta", isAllowed: true, coveredBundleIDs: ["com.example.beta", "com.example.shared", "com.example.beta.helper"])
        ]

        // Include: (1) duplicate owner, (2) non-Boolean integer isAllowed, (3) non-bundle key entry.
        let extraPairs: [(Any, Any)] = [
            (
                ["bundle": ["_0": "com.example.alpha"]],
                ["isAllowed": false, "menuItemLocations": [["bundle": ["_0": "com.example.alpha"]]]]
            ),
            (
                ["bundle": ["_0": "com.example.malformed"]],
                ["isAllowed": 1, "menuItemLocations": []]
            ),
            (
                ["path": ["_0": "/Applications/Custom.app"]],
                ["isAllowed": true]
            )
        ]

        let data = try XCTUnwrap(MenuBarSwitchDocument.encode(entries: validEntries, extraRawPairs: extraPairs))
        let doc = try XCTUnwrap(MenuBarSwitchDocument(data: data))

        XCTAssertEqual(doc.entries.count, 2)
        XCTAssertEqual(doc.duplicateOwners, ["com.example.alpha"])
        XCTAssertEqual(doc.skippedMalformedCount, 1)

        // Exact owner match
        XCTAssertEqual(doc.owner(of: "com.example.alpha"), "com.example.alpha")
        // Unique helper match
        XCTAssertEqual(doc.owner(of: "com.example.beta.helper"), "com.example.beta")
        // Multi-match ambiguity defense: both alpha and beta cover com.example.shared -> must return nil
        XCTAssertNil(doc.owner(of: "com.example.shared"))

        // Mutating alpha preserves valid boolean serialization and does not crash on malformed/non-bundle entries
        let updatedData = try XCTUnwrap(doc.setting(["com.example.alpha": false]))
        let reparsed = try XCTUnwrap(MenuBarSwitchDocument(data: updatedData))
        XCTAssertEqual(reparsed.entry(for: "com.example.alpha")?.isAllowed, false)
        XCTAssertEqual(reparsed.entry(for: "com.example.beta")?.isAllowed, true)
        XCTAssertEqual(reparsed.skippedMalformedCount, 1)
    }

    func testBookmarkFolderPathMatchingResolvesSymlinks() throws {
        let realFolder = tempDirectoryURL.appendingPathComponent("real-prefs", isDirectory: true)
        let otherFolder = tempDirectoryURL.appendingPathComponent("other-prefs", isDirectory: true)
        let symlinkFolder = tempDirectoryURL.appendingPathComponent("symlink-prefs", isDirectory: true)

        try FileManager.default.createDirectory(at: realFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: otherFolder, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symlinkFolder, withDestinationURL: realFolder)

        XCTAssertTrue(ControlCenterPreferencesBackend.isMatchingPreferencesFolder(symlinkFolder, expected: realFolder))
        XCTAssertFalse(ControlCenterPreferencesBackend.isMatchingPreferencesFolder(otherFolder, expected: realFolder))
    }

    // MARK: - Scenario 1: Normal Exit Recovery

    func testScenario1NormalExitRestoresLedgerAndPreservesUserHidden() throws {
        let backend = InMemoryMenuBarSwitchBackend(entries: [
            .init(owner: "com.example.slack", isAllowed: true, coveredBundleIDs: ["com.example.slack"]),
            .init(owner: "com.example.dropbox", isAllowed: true, coveredBundleIDs: ["com.example.dropbox"]),
            .init(owner: "com.example.userhidden", isAllowed: false, coveredBundleIDs: ["com.example.userhidden"]),
            .init(owner: "com.apple.controlcenter", isAllowed: true, coveredBundleIDs: ["com.apple.controlcenter"]),
            .init(owner: "com.modiv.app", isAllowed: true, coveredBundleIDs: ["com.modiv.app"])
        ])
        let ledgerStore = InMemoryMenuBarLedgerStore()
        let controller = MenuBarSwitchController(
            backend: backend,
            ledgerStore: ledgerStore,
            selfBundleID: "com.modiv.app"
        )

        XCTAssertTrue(controller.isUserHidden("com.example.userhidden"))
        XCTAssertFalse(controller.isUserHidden("com.example.slack"))

        // Attempt to hide everything including Apple system app, self, and user-hidden app.
        let hideResult = controller.hide(
            bundleIDs: [
                "com.example.slack",
                "com.example.dropbox",
                "com.example.userhidden",
                "com.apple.controlcenter",
                "com.modiv.app"
            ]
        )
        XCTAssertTrue(hideResult.succeeded)
        XCTAssertEqual(hideResult.hiddenOwners, ["com.example.slack", "com.example.dropbox"])
        XCTAssertEqual(hideResult.ledgerOwners, ["com.example.slack", "com.example.dropbox"])
        XCTAssertEqual(controller.managedOwners, ["com.example.slack", "com.example.dropbox"])

        let afterHide = try XCTUnwrap(backend.currentDocument())
        XCTAssertEqual(afterHide.entry(for: "com.example.slack")?.isAllowed, false)
        XCTAssertEqual(afterHide.entry(for: "com.example.dropbox")?.isAllowed, false)
        XCTAssertEqual(afterHide.entry(for: "com.example.userhidden")?.isAllowed, false)
        XCTAssertEqual(afterHide.entry(for: "com.apple.controlcenter")?.isAllowed, true)
        XCTAssertEqual(afterHide.entry(for: "com.modiv.app")?.isAllowed, true)
        XCTAssertTrue(controller.isUserHidden("com.example.userhidden"))
        XCTAssertFalse(controller.isUserHidden("com.example.slack"))

        // Temporary lend keeps owner in ledger while toggling visibility.
        XCTAssertTrue(controller.lend(bundleID: "com.example.slack", visible: true))
        XCTAssertEqual(backend.currentDocument()?.entry(for: "com.example.slack")?.isAllowed, true)
        XCTAssertTrue(controller.managedOwners.contains("com.example.slack"))
        XCTAssertTrue(controller.lend(bundleID: "com.example.slack", visible: false))
        XCTAssertEqual(backend.currentDocument()?.entry(for: "com.example.slack")?.isAllowed, false)
        XCTAssertFalse(controller.lend(bundleID: "com.example.userhidden", visible: true))

        // Normal exit calls restoreAll().
        let restore = controller.restoreAll()
        XCTAssertTrue(restore.succeeded)
        XCTAssertEqual(restore.restoredOwners, ["com.example.slack", "com.example.dropbox"])
        XCTAssertTrue(restore.remainingLedgerOwners.isEmpty)
        XCTAssertTrue(controller.managedOwners.isEmpty)
        XCTAssertTrue(try ledgerStore.loadManagedOwners().isEmpty)

        let afterRestore = try XCTUnwrap(backend.currentDocument())
        XCTAssertEqual(afterRestore.entry(for: "com.example.slack")?.isAllowed, true)
        XCTAssertEqual(afterRestore.entry(for: "com.example.dropbox")?.isAllowed, true)
        // User-hidden entry remains hidden.
        XCTAssertEqual(afterRestore.entry(for: "com.example.userhidden")?.isAllowed, false)
        XCTAssertEqual(afterRestore.entry(for: "com.apple.controlcenter")?.isAllowed, true)
    }

    // MARK: - Scenario 2: Force Quit / Crash Simulation + Write Failure Rollback (SEC-03)

    func testScenario2ForceQuitCrashRecoveryFromDiskLedgerAndRollbackOnWriteFailure() throws {
        let ledgerURL = tempDirectoryURL.appendingPathComponent("menubar-ledger.json")
        let backend = InMemoryMenuBarSwitchBackend(entries: [
            .init(owner: "com.example.one", isAllowed: true, coveredBundleIDs: ["com.example.one"]),
            .init(owner: "com.example.two", isAllowed: true, coveredBundleIDs: ["com.example.two"]),
            .init(owner: "com.example.useroff", isAllowed: false, coveredBundleIDs: ["com.example.useroff"])
        ])

        // Process A hides apps, persisting the write-ahead ledger to disk, then "crashes" without restoreAll().
        do {
            let storeA = FileMenuBarLedgerStore(fileURL: ledgerURL)
            let controllerA = MenuBarSwitchController(backend: backend, ledgerStore: storeA, selfBundleID: "com.modiv.app")
            let result = controllerA.hide(bundleIDs: ["com.example.one", "com.example.two"])
            XCTAssertTrue(result.succeeded)
            XCTAssertTrue(FileManager.default.fileExists(atPath: ledgerURL.path))
        }

        // Verify SEC-03: if backend write fails, ledger must roll back without leaving ghost entries.
        do {
            let storeFail = FileMenuBarLedgerStore(fileURL: ledgerURL)
            // Add a third visible entry to test write failure on hiding a new owner.
            let expandedBackend = InMemoryMenuBarSwitchBackend(entries: [
                .init(owner: "com.example.one", isAllowed: false, coveredBundleIDs: ["com.example.one"]),
                .init(owner: "com.example.two", isAllowed: false, coveredBundleIDs: ["com.example.two"]),
                .init(owner: "com.example.ghost", isAllowed: true, coveredBundleIDs: ["com.example.ghost"])
            ])
            expandedBackend.failNextWrites(1)
            let failingController = MenuBarSwitchController(backend: expandedBackend, ledgerStore: storeFail, selfBundleID: "com.modiv.app")
            let failedHide = failingController.hide(bundleIDs: ["com.example.one", "com.example.two", "com.example.ghost"])

            XCTAssertFalse(failedHide.succeeded)
            XCTAssertEqual(failedHide.ledgerOwners, ["com.example.one", "com.example.two"])
            XCTAssertEqual(try storeFail.loadManagedOwners(), ["com.example.one", "com.example.two"])
            XCTAssertFalse(failingController.managedOwners.contains("com.example.ghost"))
        }

        // Process B launches after force-quit with desiredEnabled == false -> must restore 100%.
        let storeB = FileMenuBarLedgerStore(fileURL: ledgerURL)
        let controllerB = MenuBarSwitchController(backend: backend, ledgerStore: storeB, selfBundleID: "com.modiv.app")
        XCTAssertEqual(controllerB.managedOwners, ["com.example.one", "com.example.two"])

        let recovery = controllerB.reconcileOnLaunch(desiredEnabled: false)
        XCTAssertTrue(recovery.succeeded)
        XCTAssertEqual(recovery.restoredOwners, ["com.example.one", "com.example.two"])
        XCTAssertTrue(recovery.ledgerOwners.isEmpty)
        XCTAssertTrue(try storeB.loadManagedOwners().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledgerURL.path))

        let recoveredDoc = try XCTUnwrap(backend.currentDocument())
        XCTAssertEqual(recoveredDoc.entry(for: "com.example.one")?.isAllowed, true)
        XCTAssertEqual(recoveredDoc.entry(for: "com.example.two")?.isAllowed, true)
        XCTAssertEqual(recoveredDoc.entry(for: "com.example.useroff")?.isAllowed, false)
    }

    // MARK: - Scenario 3: Restart / Upgrade / Wake Resync + Stray-Copy Mend

    func testScenario3RestartUpgradeResyncReappliesPolicyAndMendsStrayCopy() throws {
        let ledgerURL = tempDirectoryURL.appendingPathComponent("upgrade-ledger.json")
        let backend = InMemoryMenuBarSwitchBackend(entries: [
            .init(owner: "com.example.keep", isAllowed: true, coveredBundleIDs: ["com.example.keep"]),
            .init(owner: "com.example.hide", isAllowed: true, coveredBundleIDs: ["com.example.hide"]),
            .init(
                owner: "com.example.stray",
                isAllowed: true,
                coveredBundleIDs: ["com.example.stray.devbuild"],
                hasExplicitOwnerLocation: false
            ),
            .init(owner: "com.example.userhidden", isAllowed: false, coveredBundleIDs: ["com.example.userhidden"]),
            .init(owner: "com.apple.systemuiserver", isAllowed: true, coveredBundleIDs: ["com.apple.systemuiserver"])
        ])

        // Verify stray entry starts without explicit owner location.
        XCTAssertEqual(backend.currentDocument()?.entry(for: "com.example.stray")?.hasExplicitOwnerLocation, false)

        // Pre-upgrade session hides apps and cleanly restores before exiting for upgrade.
        let store1 = FileMenuBarLedgerStore(fileURL: ledgerURL)
        let controller1 = MenuBarSwitchController(backend: backend, ledgerStore: store1, selfBundleID: "com.modiv.app")
        let initialHide = controller1.hide(
            bundleIDs: ["com.example.hide", "com.example.stray"],
            keeping: ["com.example.keep"]
        )
        XCTAssertTrue(initialHide.succeeded)

        let preUpgradeRestore = controller1.restoreAll()
        XCTAssertTrue(preUpgradeRestore.succeeded)
        XCTAssertTrue(preUpgradeRestore.remainingLedgerOwners.isEmpty)
        XCTAssertEqual(backend.currentDocument()?.entry(for: "com.example.hide")?.isAllowed, true)
        XCTAssertEqual(backend.currentDocument()?.entry(for: "com.example.stray")?.isAllowed, true)

        // Post-restart/upgrade launch reconciles policy and automatically mends stray entry.
        let store2 = FileMenuBarLedgerStore(fileURL: ledgerURL)
        let controller2 = MenuBarSwitchController(backend: backend, ledgerStore: store2, selfBundleID: "com.modiv.app")
        let resync = controller2.reconcileOnLaunch(
            desiredEnabled: true,
            keeping: ["com.example.keep"]
        )

        XCTAssertTrue(resync.succeeded)
        XCTAssertEqual(resync.hiddenOwners, ["com.example.hide", "com.example.stray"])
        XCTAssertEqual(resync.mendedOwners, ["com.example.stray"])
        XCTAssertEqual(resync.ledgerOwners, ["com.example.hide", "com.example.stray"])

        let finalDoc = try XCTUnwrap(backend.currentDocument())
        XCTAssertEqual(finalDoc.entry(for: "com.example.keep")?.isAllowed, true)
        XCTAssertEqual(finalDoc.entry(for: "com.example.hide")?.isAllowed, false)
        XCTAssertEqual(finalDoc.entry(for: "com.example.stray")?.isAllowed, false)
        XCTAssertEqual(finalDoc.entry(for: "com.example.stray")?.hasExplicitOwnerLocation, true)
        // Original stray location is preserved alongside the mended owner location.
        XCTAssertTrue(finalDoc.entry(for: "com.example.stray")?.coveredBundleIDs.contains("com.example.stray.devbuild") == true)
        XCTAssertEqual(finalDoc.entry(for: "com.example.userhidden")?.isAllowed, false)
        XCTAssertEqual(finalDoc.entry(for: "com.apple.systemuiserver")?.isAllowed, true)
        XCTAssertFalse(controller2.managedOwners.contains("com.example.userhidden"))
    }

    // MARK: - Scenario 4: Bundle Deletion / Move to Trash Watcher + FD Leak Prevention (SEC-05)

    func testScenario4MoveToTrashTriggersAutomaticRestoreAndClosesFileDescriptor() throws {
        let dummyBundle = tempDirectoryURL.appendingPathComponent("DummyModiv.app", isDirectory: true)
        let fakeTrash = tempDirectoryURL.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: dummyBundle, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fakeTrash, withIntermediateDirectories: true)

        let backend = InMemoryMenuBarSwitchBackend(entries: [
            .init(owner: "com.example.app1", isAllowed: true, coveredBundleIDs: ["com.example.app1"]),
            .init(owner: "com.example.app2", isAllowed: true, coveredBundleIDs: ["com.example.app2"])
        ])
        let ledgerStore = FileMenuBarLedgerStore(
            fileURL: tempDirectoryURL.appendingPathComponent("trash-watcher-ledger.json")
        )
        let controller = MenuBarSwitchController(backend: backend, ledgerStore: ledgerStore, selfBundleID: "com.modiv.app")
        XCTAssertTrue(controller.hide(bundleIDs: ["com.example.app1", "com.example.app2"]).succeeded)

        let restoredExpectation = expectation(description: "Moving bundle to .Trash restores all switches")
        let fdClosedExpectation = expectation(description: "Watcher closes file descriptor on stop")

        let watcher = controller.makeBundleDeletionWatcher(
            bundleURL: dummyBundle,
            settleDelay: 0.05,
            onFileDescriptorClosed: {
                fdClosedExpectation.fulfill()
            },
            onRestored: { result in
                if result.succeeded && result.remainingLedgerOwners.isEmpty {
                    restoredExpectation.fulfill()
                }
            }
        )
        XCTAssertTrue(watcher.isWatching)
        XCTAssertTrue(watcher.hasOpenFileDescriptor)

        // Move dummy .app bundle into temporary /.Trash/ directory.
        let trashedBundle = fakeTrash.appendingPathComponent("DummyModiv.app", isDirectory: true)
        try FileManager.default.moveItem(at: dummyBundle, to: trashedBundle)

        wait(for: [restoredExpectation], timeout: 3.0)

        let restoredDoc = try XCTUnwrap(backend.currentDocument())
        XCTAssertEqual(restoredDoc.entry(for: "com.example.app1")?.isAllowed, true)
        XCTAssertEqual(restoredDoc.entry(for: "com.example.app2")?.isAllowed, true)
        XCTAssertTrue(controller.managedOwners.isEmpty)
        XCTAssertTrue(try ledgerStore.loadManagedOwners().isEmpty)

        watcher.stop()
        wait(for: [fdClosedExpectation], timeout: 2.0)
        XCTAssertFalse(watcher.isWatching)
        XCTAssertFalse(watcher.hasOpenFileDescriptor)
    }

    func testScenario4DirectDeletionTriggersRestoreAndDeinitClosesFileDescriptor() throws {
        let dummyBundle = tempDirectoryURL.appendingPathComponent("DummyModivDelete.app", isDirectory: true)
        try FileManager.default.createDirectory(at: dummyBundle, withIntermediateDirectories: true)

        let backend = InMemoryMenuBarSwitchBackend(entries: [
            .init(owner: "com.example.deletecase", isAllowed: true, coveredBundleIDs: ["com.example.deletecase"])
        ])
        let ledgerStore = InMemoryMenuBarLedgerStore()
        let controller = MenuBarSwitchController(backend: backend, ledgerStore: ledgerStore, selfBundleID: "com.modiv.app")
        XCTAssertTrue(controller.hide(bundleIDs: ["com.example.deletecase"]).succeeded)

        let restoredExpectation = expectation(description: "Deleting bundle restores all switches")
        let deinitClosedExpectation = expectation(description: "Deallocating watcher closes file descriptor")

        var watcher: BundleDeletionWatcher? = controller.makeBundleDeletionWatcher(
            bundleURL: dummyBundle,
            settleDelay: 0.05,
            onFileDescriptorClosed: {
                deinitClosedExpectation.fulfill()
            },
            onRestored: { result in
                if result.succeeded && result.remainingLedgerOwners.isEmpty {
                    restoredExpectation.fulfill()
                }
            }
        )
        XCTAssertNotNil(watcher)

        try FileManager.default.removeItem(at: dummyBundle)
        wait(for: [restoredExpectation], timeout: 3.0)

        XCTAssertEqual(backend.currentDocument()?.entry(for: "com.example.deletecase")?.isAllowed, true)
        XCTAssertTrue(controller.managedOwners.isEmpty)

        // Release watcher without calling stop() manually -> deinit must cancel and close fd (SEC-05).
        watcher = nil
        wait(for: [deinitClosedExpectation], timeout: 2.0)
    }
}
