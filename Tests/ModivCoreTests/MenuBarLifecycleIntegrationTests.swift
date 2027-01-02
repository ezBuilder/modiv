import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class MenuBarLifecycleIntegrationTests: XCTestCase {
    private func makeTempLedgerURL() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-menubar-lifecycle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir.appendingPathComponent("menubar_switch_ledger.json", isDirectory: false)
    }

    private func makeSampleBackend() -> InMemoryMenuBarSwitchBackend {
        InMemoryMenuBarSwitchBackend(entries: [
            MenuBarSwitchDocument.Entry(
                owner: "com.apple.controlcenter",
                isAllowed: true,
                coveredBundleIDs: ["com.apple.controlcenter"]
            ),
            MenuBarSwitchDocument.Entry(
                owner: "app.ezbuilder.modiv",
                isAllowed: true,
                coveredBundleIDs: ["app.ezbuilder.modiv"]
            ),
            MenuBarSwitchDocument.Entry(
                owner: "com.example.kept",
                isAllowed: true,
                coveredBundleIDs: ["com.example.kept"]
            ),
            MenuBarSwitchDocument.Entry(
                owner: "com.example.slack",
                isAllowed: true,
                coveredBundleIDs: ["com.example.slack"]
            ),
            MenuBarSwitchDocument.Entry(
                owner: "com.example.dropbox",
                isAllowed: true,
                coveredBundleIDs: ["com.example.dropbox"]
            ),
            MenuBarSwitchDocument.Entry(
                owner: "com.example.userhidden",
                isAllowed: false,
                coveredBundleIDs: ["com.example.userhidden"]
            )
        ])
    }

    // MARK: - 1. Dual-Mode Default Off

    func testDualModeDefaultOffAndLegacyConfigDecoding() throws {
        let defaultConfig = MenuBarOverflowConfig()
        XCTAssertFalse(defaultConfig.nativeSwitchEnabled)
        XCTAssertTrue(defaultConfig.keptBundleIDs.isEmpty)
        XCTAssertNil(defaultConfig.nativeSwitchFolderBookmarkBase64)

        // Legacy JSON stored before Wave 2 must decode safely with nativeSwitchEnabled == false
        let legacyJSON = #"{"separatorEnabled":true,"isCollapsed":false,"showSecondaryIceBar":true,"autoCollapseSeconds":10,"sectionOverrides":{},"hoverToExpandEnabled":true}"#
        let decoded = try JSONDecoder().decode(MenuBarOverflowConfig.self, from: Data(legacyJSON.utf8))
        XCTAssertFalse(decoded.nativeSwitchEnabled)
        XCTAssertTrue(decoded.keptBundleIDs.isEmpty)
        XCTAssertTrue(decoded.separatorEnabled)
        XCTAssertTrue(decoded.hoverToExpandEnabled)

        let backend = makeSampleBackend()
        let ledgerURL = try makeTempLedgerURL()
        let broker = MenuBarManagerBroker(
            switchBackend: backend,
            ledgerStore: FileMenuBarLedgerStore(fileURL: ledgerURL),
            selfBundleID: "app.ezbuilder.modiv",
            isSupportedOSProvider: { true },
            enableSystemObservers: false
        )

        let launchResult = broker.reconcileNativeSwitchesOnLaunch(isDaemonOwner: true)
        XCTAssertTrue(launchResult.succeeded)
        XCTAssertTrue(launchResult.hiddenOwners.isEmpty)
        XCTAssertEqual(backend.writeCount, 0)

        let status = broker.nativeSwitchStatus()
        XCTAssertFalse(status.isEnabled)
        XCTAssertFalse(status.isEffectiveActive)
        XCTAssertEqual(status.hiddenCount, 0)
        XCTAssertTrue(status.isRecoveryReady)
    }

    // MARK: - 2. Single Writer Branching (Daemon Active vs Standalone UI)

    func testSingleWriterBranchingDaemonOwnerVsDelegatedUI() throws {
        let backend = makeSampleBackend()
        let ledgerURL = try makeTempLedgerURL()
        let broker = MenuBarManagerBroker(
            switchBackend: backend,
            ledgerStore: FileMenuBarLedgerStore(fileURL: ledgerURL),
            selfBundleID: "app.ezbuilder.modiv",
            isSupportedOSProvider: { true },
            enableSystemObservers: false
        )

        let enabledConfig = MenuBarOverflowConfig(
            nativeSwitchEnabled: true,
            keptBundleIDs: ["com.example.kept"]
        )
        let configJSON = String(data: try JSONEncoder().encode(enabledConfig), encoding: .utf8)!
        broker.importConfigJSON(configJSON)

        // Delegated UI process (CoreDaemon owns writes): MUST NOT write to backend
        let delegatedResult = broker.reconcileNativeSwitchesOnLaunch(isDaemonOwner: false)
        XCTAssertTrue(delegatedResult.succeeded)
        XCTAssertFalse(broker.isCurrentSwitchWriteOwner)
        XCTAssertEqual(backend.writeCount, 0)
        XCTAssertTrue(broker.applyNativeSwitchPolicyIfEnabled().hiddenOwners.isEmpty)
        XCTAssertEqual(backend.writeCount, 0)

        // Active owner process (CoreDaemon or standalone UI): applies policy with exclusions
        let ownerResult = broker.reconcileNativeSwitchesOnLaunch(isDaemonOwner: true)
        XCTAssertTrue(ownerResult.succeeded)
        XCTAssertTrue(broker.isCurrentSwitchWriteOwner)
        XCTAssertEqual(ownerResult.hiddenOwners, Set(["com.example.slack", "com.example.dropbox"]))
        XCTAssertEqual(ownerResult.ledgerOwners, Set(["com.example.slack", "com.example.dropbox"]))
        XCTAssertGreaterThan(backend.writeCount, 0)

        let docAfterHide = try XCTUnwrap(backend.currentDocument())
        XCTAssertEqual(docAfterHide.entry(for: "com.apple.controlcenter")?.isAllowed, true)
        XCTAssertEqual(docAfterHide.entry(for: "app.ezbuilder.modiv")?.isAllowed, true)
        XCTAssertEqual(docAfterHide.entry(for: "com.example.kept")?.isAllowed, true)
        XCTAssertEqual(docAfterHide.entry(for: "com.example.slack")?.isAllowed, false)
        XCTAssertEqual(docAfterHide.entry(for: "com.example.dropbox")?.isAllowed, false)
        XCTAssertEqual(docAfterHide.entry(for: "com.example.userhidden")?.isAllowed, false)

        // Sync restore on termination restores only Modiv-managed owners and preserves user-hidden apps
        let restoreResult = broker.restoreAllNativeSwitchesSync()
        XCTAssertTrue(restoreResult.succeeded)
        XCTAssertEqual(restoreResult.restoredOwners, Set(["com.example.slack", "com.example.dropbox"]))
        XCTAssertTrue(restoreResult.remainingLedgerOwners.isEmpty)

        let docAfterRestore = try XCTUnwrap(backend.currentDocument())
        XCTAssertEqual(docAfterRestore.entry(for: "com.example.slack")?.isAllowed, true)
        XCTAssertEqual(docAfterRestore.entry(for: "com.example.dropbox")?.isAllowed, true)
        XCTAssertEqual(docAfterRestore.entry(for: "com.example.userhidden")?.isAllowed, false)
    }

    // MARK: - 3. --restore-menubar Emergency CLI Recovery Path

    func testRestoreMenubarCLIRecoveryPath() throws {
        let backend = makeSampleBackend()
        let ledgerURL = try makeTempLedgerURL()
        let broker = MenuBarManagerBroker(
            switchBackend: backend,
            ledgerStore: FileMenuBarLedgerStore(fileURL: ledgerURL),
            selfBundleID: "app.ezbuilder.modiv",
            isSupportedOSProvider: { true },
            enableSystemObservers: false
        )

        broker.setKeptBundleID("com.example.kept", kept: true)
        let enableResult = broker.setNativeSwitchEnabled(true)
        XCTAssertTrue(enableResult.succeeded)
        XCTAssertEqual(enableResult.ledgerOwners, Set(["com.example.slack", "com.example.dropbox"]))

        // Simulate abrupt crash followed by `Modiv --restore-menubar`
        let cliResult = MenuBarManagerBroker.restoreAllFromSavedLedgerSync(
            configJSON: nil,
            ledgerURL: ledgerURL,
            backend: backend
        )
        XCTAssertTrue(cliResult.succeeded)
        XCTAssertEqual(cliResult.restoredOwners, Set(["com.example.slack", "com.example.dropbox"]))
        XCTAssertTrue(cliResult.remainingLedgerOwners.isEmpty)

        let doc = try XCTUnwrap(backend.currentDocument())
        XCTAssertEqual(doc.entry(for: "com.example.slack")?.isAllowed, true)
        XCTAssertEqual(doc.entry(for: "com.example.dropbox")?.isAllowed, true)
        XCTAssertEqual(doc.entry(for: "com.example.userhidden")?.isAllowed, false)

        // Ledger file is cleared after CLI recovery
        let ledgerAfter = try FileMenuBarLedgerStore(fileURL: ledgerURL).loadManagedOwners()
        XCTAssertTrue(ledgerAfter.isEmpty)
    }

    // MARK: - 4. Wake / Screen Unlock / App Launch Resync Scheduling

    func testWakeUnlockAndAppLaunchResyncScheduling() throws {
        let backend = makeSampleBackend()
        let ledgerURL = try makeTempLedgerURL()
        let broker = MenuBarManagerBroker(
            switchBackend: backend,
            ledgerStore: FileMenuBarLedgerStore(fileURL: ledgerURL),
            selfBundleID: "app.ezbuilder.modiv",
            resyncDelaySeconds: 3.0,
            isSupportedOSProvider: { true },
            enableSystemObservers: false
        )

        // Disabled mode must NOT schedule resyncs
        broker.scheduleNativeSwitchResync(reason: "didWake")
        XCTAssertEqual(broker.scheduledResyncCount, 0)
        XCTAssertFalse(broker.hasPendingResync)

        // Enable native switch mode and verify default 3.0s delay scheduling
        let recordedLock = NSLock()
        var recorded: [(String, TimeInterval)] = []
        broker.onResyncScheduled = { reason, delay in
            recordedLock.lock()
            recorded.append((reason, delay))
            recordedLock.unlock()
        }

        _ = broker.setNativeSwitchEnabled(true)
        broker.scheduleNativeSwitchResync(reason: "didWake")
        broker.scheduleNativeSwitchResync(reason: "screenIsUnlocked")
        XCTAssertEqual(broker.scheduledResyncCount, 2)
        XCTAssertTrue(broker.hasPendingResync)

        recordedLock.lock()
        let snapshot = recorded
        recordedLock.unlock()
        XCTAssertEqual(snapshot.count, 2)
        XCTAssertEqual(snapshot[0].0, "didWake")
        XCTAssertEqual(snapshot[0].1, 3.0, accuracy: 0.001)
        XCTAssertEqual(snapshot[1].0, "screenIsUnlocked")
        XCTAssertEqual(snapshot[1].1, 3.0, accuracy: 0.001)

        // Switching to non-owner cancels pending resync and prevents further scheduling
        _ = broker.reconcileNativeSwitchesOnLaunch(isDaemonOwner: false)
        XCTAssertFalse(broker.hasPendingResync)
        broker.scheduleNativeSwitchResync(reason: "runningApplications")
        XCTAssertEqual(broker.scheduledResyncCount, 2)
    }

    func testDelayedResyncExecutesPolicyAfterShortDelay() throws {
        let backend = makeSampleBackend()
        let ledgerURL = try makeTempLedgerURL()
        let broker = MenuBarManagerBroker(
            switchBackend: backend,
            ledgerStore: FileMenuBarLedgerStore(fileURL: ledgerURL),
            selfBundleID: "app.ezbuilder.modiv",
            resyncDelaySeconds: 0.05,
            isSupportedOSProvider: { true },
            enableSystemObservers: false
        )

        broker.setKeptBundleID("com.example.kept", kept: true)
        _ = broker.setNativeSwitchEnabled(true)
        let writesBefore = backend.writeCount

        // Simulate macOS re-enabling a previously hidden icon after wake/unlock
        let mutatedData = try XCTUnwrap(backend.currentDocument()?.setting(["com.example.slack": true]))
        try backend.writeDocumentData(mutatedData)
        XCTAssertEqual(backend.currentDocument()?.entry(for: "com.example.slack")?.isAllowed, true)

        let exp = expectation(description: "Delayed resync re-applies policy")
        broker.scheduleNativeSwitchResync(reason: "didWake")
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25) {
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)

        XCTAssertGreaterThan(backend.writeCount, writesBefore)
        XCTAssertEqual(backend.currentDocument()?.entry(for: "com.example.slack")?.isAllowed, false)
        XCTAssertFalse(broker.hasPendingResync)
    }

    // MARK: - 5. PermissionCenter All-Apps Trust Safe Fallback

    func testPermissionCenterAllAppsTrustFallback() {
        let expectedFallback = MenuBarAXTrustChecker.isAllApplicationsTrusted(symbolResolver: { _ in nil })
        let actual = PermissionCenter.shared.isAccessibilityAllApplicationsTrusted(symbolResolver: { _ in nil })
        XCTAssertEqual(actual, expectedFallback)
    }

    // MARK: - 6. Localization Parity for Native Switch Keys

    func testNativeSwitchLocalizationParityAcrossAllTenLanguages() {
        let requiredKeys = [
            "shelf.ice.native_title",
            "shelf.ice.native_sub",
            "shelf.ice.native_os_req",
            "shelf.ice.native_ledger_count",
            "shelf.ice.native_recovery_ready",
            "shelf.ice.native_restore_now",
            "shelf.ice.native_consent_body",
            "shelf.ice.native_consent_confirm"
        ]
        let tables: [(String, [String: String])] = [
            ("en", L10nShelfTables.en),
            ("ko", L10nShelfTables.ko),
            ("ja", L10nShelfTables.ja),
            ("zhHans", L10nShelfTables.zhHans),
            ("zhHant", L10nShelfTables.zhHant),
            ("es", L10nShelfTables.es),
            ("de", L10nShelfTables.de),
            ("fr", L10nShelfTables.fr),
            ("ptBR", L10nShelfTables.ptBR),
            ("it", L10nShelfTables.it)
        ]

        for (langName, table) in tables {
            for key in requiredKeys {
                let value = table[key] ?? ""
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Missing \(key) in \(langName)")
            }
            let countLabel = table["shelf.ice.native_ledger_count"] ?? ""
            XCTAssertTrue(countLabel.contains("%1$d"), "Missing %1$d placeholder in \(langName)")
        }
    }
}
