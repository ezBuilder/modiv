import CoreGraphics
import Foundation
import ImageIO
import SQLite3
import UniformTypeIdentifiers
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class ClipboardRound2Tests: XCTestCase {

    // MARK: - 1. Paste Flow & Self-Write Tracker

    func testPasteFlowResolvesExternalTargetAndBlocksSelfWindow() {
        let ownPID: Int32 = 100
        let ownBundle = "app.ezbuilder.modiv"
        let selfApp = ClipboardPasteTargetApp(pid: ownPID, bundleID: ownBundle, localizedName: "Modiv")
        let safari = ClipboardPasteTargetApp(pid: 200, bundleID: "com.apple.Safari", localizedName: "Safari")
        let notes = ClipboardPasteTargetApp(pid: 300, bundleID: "com.apple.Notes", localizedName: "Notes")

        XCTAssertTrue(ClipboardPasteFlowPlanner.isSelfApp(targetPID: ownPID, ownPID: ownPID))
        XCTAssertTrue(ClipboardPasteFlowPlanner.isSelfApp(targetPID: 999, ownPID: ownPID, targetBundleID: "APP.EZBUILDER.MODIV", ownBundleID: ownBundle))
        XCTAssertFalse(ClipboardPasteFlowPlanner.isSelfApp(targetPID: 200, ownPID: ownPID, targetBundleID: "com.apple.Safari", ownBundleID: ownBundle))

        // Prefers external current frontmost over cached lastExternal
        XCTAssertEqual(
            ClipboardPasteFlowPlanner.resolveTargetApp(currentFrontmost: notes, lastExternal: safari, ownPID: ownPID, ownBundleID: ownBundle)?.pid,
            300
        )
        // Falls back to lastExternal when Modiv is frontmost
        XCTAssertEqual(
            ClipboardPasteFlowPlanner.resolveTargetApp(currentFrontmost: selfApp, lastExternal: safari, ownPID: ownPID, ownBundleID: ownBundle)?.pid,
            200
        )
        // Returns nil when only self app is known
        XCTAssertNil(
            ClipboardPasteFlowPlanner.resolveTargetApp(currentFrontmost: selfApp, lastExternal: selfApp, ownPID: ownPID, ownBundleID: ownBundle)
        )
    }

    @MainActor
    func testPasteFlowWaitsForTargetActivationAndHandlesTimeout() async {
        var fakeTime: TimeInterval = 0
        var activePID: Int32 = 100
        var activateCalls = 0
        var polls = 0

        let activated = await ClipboardPasteFlowPlanner.waitForTargetActivation(
            targetPID: 200,
            ownPID: 100,
            timeoutSeconds: 0.2,
            pollIntervalSeconds: 0.02,
            currentFrontmostPID: {
                polls += 1
                if polls >= 3 { activePID = 200 }
                return activePID
            },
            requestActivate: {
                activateCalls += 1
                return true
            },
            now: { fakeTime },
            sleepFn: { fakeTime += $0 }
        )
        XCTAssertTrue(activated)
        XCTAssertEqual(activateCalls, 1)

        // Timeout when target app never becomes frontmost
        fakeTime = 0
        let timedOut = await ClipboardPasteFlowPlanner.waitForTargetActivation(
            targetPID: 200,
            ownPID: 100,
            timeoutSeconds: 0.1,
            pollIntervalSeconds: 0.02,
            currentFrontmostPID: { 100 },
            requestActivate: { true },
            now: { fakeTime },
            sleepFn: { fakeTime += $0 }
        )
        XCTAssertFalse(timedOut)

        // Never activates self app
        let selfActivated = await ClipboardPasteFlowPlanner.waitForTargetActivation(
            targetPID: 100,
            ownPID: 100,
            currentFrontmostPID: { 100 },
            requestActivate: { true }
        )
        XCTAssertFalse(selfActivated)

        // The main queue must keep running while we wait, or NSWorkspace never reports the new frontmost app.
        var frontmost: Int32 = 100
        let seenOnMain = await ClipboardPasteFlowPlanner.waitForTargetActivation(
            targetPID: 200,
            ownPID: 100,
            timeoutSeconds: 2,
            currentFrontmostPID: { frontmost },
            requestActivate: {
                DispatchQueue.main.async { frontmost = 200 }
                return true
            }
        )
        XCTAssertTrue(seenOnMain)
    }

    func testPasteOutcomeDecisionMatrix() {
        XCTAssertEqual(
            ClipboardPasteFlowPlanner.decideOutcome(copySucceeded: false, simulateKeystroke: true, accessibilityGranted: true, targetPID: 200, ownPID: 100, targetBecameFrontmost: true),
            .failed
        )
        XCTAssertEqual(
            ClipboardPasteFlowPlanner.decideOutcome(copySucceeded: true, simulateKeystroke: true, accessibilityGranted: false, targetPID: 200, ownPID: 100, targetBecameFrontmost: true),
            .copiedFallbackNoAccessibility
        )
        XCTAssertEqual(
            ClipboardPasteFlowPlanner.decideOutcome(copySucceeded: true, simulateKeystroke: true, accessibilityGranted: true, targetPID: 100, ownPID: 100, targetBecameFrontmost: true),
            .copiedSelfWindowBlocked
        )
        XCTAssertEqual(
            ClipboardPasteFlowPlanner.decideOutcome(copySucceeded: true, simulateKeystroke: true, accessibilityGranted: true, targetPID: 200, ownPID: 100, targetBecameFrontmost: false),
            .copiedTargetNotActivated
        )
        XCTAssertEqual(
            ClipboardPasteFlowPlanner.decideOutcome(copySucceeded: true, simulateKeystroke: true, accessibilityGranted: true, targetPID: 200, ownPID: 100, targetBecameFrontmost: true),
            .pastedViaCGEvent
        )
    }

    func testSelfWriteTrackerSuppressesOwnPasteboardWrites() {
        var tracker = ClipboardSelfWriteTracker(initialChangeCount: 10)
        XCTAssertTrue(tracker.shouldIgnoreChange(currentChangeCount: 10))
        XCTAssertFalse(tracker.shouldIgnoreChange(currentChangeCount: 11))

        tracker.beginOwnWrite()
        XCTAssertTrue(tracker.shouldIgnoreChange(currentChangeCount: 12))
        tracker.endOwnWrite(newChangeCount: 12)
        XCTAssertTrue(tracker.shouldIgnoreChange(currentChangeCount: 12))
        XCTAssertFalse(tracker.shouldIgnoreChange(currentChangeCount: 13))
    }

    // MARK: - 2. Pure Swift Keyboard Navigation

    func testKeyboardShortcutsRespectSearchFocusAndIMEComposition() {
        XCTAssertEqual(ClipboardKeyboardNavigator.resolveAction(input: .init(key: .upArrow), isSearchFieldFocused: false, isIMEComposing: false), .moveUp)
        XCTAssertEqual(ClipboardKeyboardNavigator.resolveAction(input: .init(key: .downArrow), isSearchFieldFocused: false, isIMEComposing: false), .moveDown)
        XCTAssertEqual(ClipboardKeyboardNavigator.resolveAction(input: .init(key: .returnKey), isSearchFieldFocused: false, isIMEComposing: false), .pasteSelected)
        XCTAssertEqual(ClipboardKeyboardNavigator.resolveAction(input: .init(key: .character("p"), modifiers: [.option]), isSearchFieldFocused: false, isIMEComposing: false), .togglePinSelected)
        XCTAssertEqual(ClipboardKeyboardNavigator.resolveAction(input: .init(key: .delete, modifiers: [.option]), isSearchFieldFocused: false, isIMEComposing: false), .deleteSelected)

        // Never intercept while typing in search field or composing Korean/CJK IME
        for key in [
            ClipboardKeyInput(key: .upArrow),
            ClipboardKeyInput(key: .downArrow),
            ClipboardKeyInput(key: .returnKey),
            ClipboardKeyInput(key: .character("p"), modifiers: [.option]),
            ClipboardKeyInput(key: .delete, modifiers: [.option])
        ] {
            XCTAssertEqual(ClipboardKeyboardNavigator.resolveAction(input: key, isSearchFieldFocused: true, isIMEComposing: false), .passthrough)
            XCTAssertEqual(ClipboardKeyboardNavigator.resolveAction(input: key, isSearchFieldFocused: false, isIMEComposing: true), .passthrough)
            XCTAssertEqual(ClipboardKeyboardNavigator.resolveAction(input: key, isSearchFieldFocused: true, isIMEComposing: true), .passthrough)
        }

        // Extra modifiers should pass through
        XCTAssertEqual(ClipboardKeyboardNavigator.resolveAction(input: .init(key: .character("p"), modifiers: [.option, .shift]), isSearchFieldFocused: false, isIMEComposing: false), .passthrough)
        XCTAssertEqual(ClipboardKeyboardNavigator.resolveAction(input: .init(key: .character("p"), modifiers: [.command]), isSearchFieldFocused: false, isIMEComposing: false), .passthrough)
    }

    func testKeyboardSelectionMovementAndDeleteFallback() {
        let ids = ["a", "b", "c"]
        XCTAssertNil(ClipboardKeyboardNavigator.nextSelectedID(currentID: nil, entryIDs: [], delta: 1))
        XCTAssertEqual(ClipboardKeyboardNavigator.nextSelectedID(currentID: nil, entryIDs: ids, delta: 1), "a")
        XCTAssertEqual(ClipboardKeyboardNavigator.nextSelectedID(currentID: nil, entryIDs: ids, delta: -1), "c")
        XCTAssertEqual(ClipboardKeyboardNavigator.nextSelectedID(currentID: "a", entryIDs: ids, delta: -1), "a")
        XCTAssertEqual(ClipboardKeyboardNavigator.nextSelectedID(currentID: "a", entryIDs: ids, delta: 1), "b")
        XCTAssertEqual(ClipboardKeyboardNavigator.nextSelectedID(currentID: "c", entryIDs: ids, delta: 1), "c")

        XCTAssertEqual(ClipboardKeyboardNavigator.nextSelectedIDAfterDelete(deletedID: "b", entryIDs: ids), "c")
        XCTAssertEqual(ClipboardKeyboardNavigator.nextSelectedIDAfterDelete(deletedID: "c", entryIDs: ids), "b")
        XCTAssertNil(ClipboardKeyboardNavigator.nextSelectedIDAfterDelete(deletedID: "a", entryIDs: ["a"]))
    }

    // MARK: - 3. 10-Language Clipboard Localization Parity

    func testClipboardLocalizationParityAcrossAll10Languages() {
        let baseKeys = Set(L10nClipboardTables.en.keys)
        XCTAssertGreaterThanOrEqual(baseKeys.count, 50)

        for lang in ResolvedLanguage.allCases {
            let table = L10nClipboardTables.table(for: lang)
            let missing = baseKeys.subtracting(table.keys)
            XCTAssertTrue(missing.isEmpty, "Clipboard L10n missing keys for \(lang.rawValue): \(missing.sorted())")
            for key in baseKeys {
                let value = L10n.t(key, lang: lang)
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty clipboard L10n value for \(lang.rawValue).\(key)")
            }
            for kind in ClipboardItemKind.allCases {
                let label = L10n.t(kind.localizationKey, lang: lang)
                XCTAssertFalse(label.isEmpty)
                XCTAssertNotEqual(label, kind.localizationKey)
            }
        }
    }

    // MARK: - 4. Rich Format Preservation, Migration, Size Cap & ingestImage Privacy Guard

    func testRichDataSizeCapPolicy() {
        XCTAssertNil(ClipboardRichDataPolicy.sanitized(nil))
        XCTAssertNil(ClipboardRichDataPolicy.sanitized(Data()))
        let valid = Data("{\\rtf1\\ansi Hello}".utf8)
        XCTAssertEqual(ClipboardRichDataPolicy.sanitized(valid), valid)
        let oversized = Data(repeating: 0x41, count: ClipboardRichDataPolicy.maxBytesPerFormat + 1)
        XCTAssertNil(ClipboardRichDataPolicy.sanitized(oversized))
    }

    func testLegacyDatabaseMigrationPreservesRowsAndAddsRichColumns() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("modiv-clip-migrate-\(UUID().uuidString)", isDirectory: true)
        let dataDir = tmp.appendingPathComponent("data", isDirectory: true)
        let cacheDir = tmp.appendingPathComponent("cache", isDirectory: true)
        try fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let sqliteURL = dataDir.appendingPathComponent("clipboard.sqlite")
        var rawDB: OpaquePointer?
        XCTAssertEqual(sqlite3_open(sqliteURL.path, &rawDB), SQLITE_OK)
        let legacySQL = """
            CREATE TABLE clip_items (
                id TEXT PRIMARY KEY, kind TEXT NOT NULL, text TEXT NOT NULL, raw_text TEXT NOT NULL,
                preview_title TEXT NOT NULL, code_lang TEXT, color_json TEXT, image_rel TEXT, thumb_rel TEXT,
                image_w INTEGER, image_h INTEGER, ocr_text TEXT, file_path TEXT, file_size INTEGER,
                url_host TEXT, stripped_params INTEGER NOT NULL DEFAULT 0, source_bundle TEXT, source_app TEXT,
                is_pinned INTEGER NOT NULL DEFAULT 0, content_hash TEXT NOT NULL UNIQUE,
                byte_size INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL, updated_at REAL NOT NULL
            );
            INSERT INTO clip_items (id, kind, text, raw_text, preview_title, content_hash, byte_size, created_at, updated_at)
            VALUES ('legacy-1', 'text', 'preserved', 'preserved', 'preserved', 'hash-legacy-1', 9, 1000.0, 1000.0);
            """
        XCTAssertEqual(sqlite3_exec(rawDB, legacySQL, nil, nil, nil), SQLITE_OK)
        sqlite3_close(rawDB)

        let broker = ClipboardProBroker(vaultDataURL: dataDir, vaultCacheURL: cacheDir)
        defer { broker.teardown() }

        let legacyEntry = try XCTUnwrap(broker.entry(byID: "legacy-1"))
        XCTAssertEqual(legacyEntry.text, "preserved")
        XCTAssertNil(legacyEntry.rtfData)
        XCTAssertNil(legacyEntry.htmlData)

        let rtf = Data("{\\rtf1\\ansi \\b Bold}".utf8)
        let html = Data("<b>Bold</b>".utf8)
        let richEntry = try XCTUnwrap(broker.ingestText("Bold", sourceAppBundleID: "com.apple.TextEdit", rtfData: rtf, htmlData: html))
        let reloaded = try XCTUnwrap(broker.entry(byID: richEntry.id))
        XCTAssertEqual(reloaded.rtfData, rtf)
        XCTAssertEqual(reloaded.htmlData, html)
        let listed = try XCTUnwrap(broker.search().entries.first { $0.id == richEntry.id })
        XCTAssertNil(listed.rtfData, "lists must not load rich payloads")
        XCTAssertNil(listed.htmlData, "lists must not load rich payloads")
    }

    func testIngestImageAppliesPasswordAndConcealedPrivacyGuards() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("modiv-clip-img-privacy-\(UUID().uuidString)", isDirectory: true)
        let dataDir = tmp.appendingPathComponent("data", isDirectory: true)
        let cacheDir = tmp.appendingPathComponent("cache", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }

        let broker = ClipboardProBroker(vaultDataURL: dataDir, vaultCacheURL: cacheDir)
        defer { broker.teardown() }

        let png = try XCTUnwrap(makeTinyPNG())
        XCTAssertNil(broker.ingestImage(data: png, sourceAppBundleID: "com.1password.1password"))
        XCTAssertNil(broker.ingestImage(data: png, sourceAppBundleID: "com.apple.Safari", pasteboardTypes: [ClipboardProBroker.concealedType]))
        XCTAssertNil(broker.ingestImage(data: png, sourceAppBundleID: "com.apple.Safari", pasteboardTypes: [ClipboardProBroker.transientType]))
        XCTAssertEqual(broker.blockedCaptureCount, 3)
        XCTAssertEqual(broker.totalCount(), 0)
    }

    @MainActor func testStorageReopenExpiresOnlyUnpinnedHistory() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("modiv-clip-retention-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let host = try PluginHost(vaultRootURL: root)
        let (data, cache) = try host.vault.ensurePluginVault(pluginID: FlagshipCatalog.clipboardID)

        let seed = ClipboardProBroker(vaultDataURL: data, vaultCacheURL: cache)
        XCTAssertEqual(try host.openClipboardHistory(seed), 30)
        let stale = try XCTUnwrap(seed.ingestText("stale fixture"))
        let fresh = try XCTUnwrap(seed.ingestText("fresh fixture"))
        let pinned = try XCTUnwrap(seed.ingestText("pinned fixture"))
        let boardItem = try XCTUnwrap(seed.ingestText("board fixture"))
        seed.togglePin(entryID: pinned.id)
        let board = try XCTUnwrap(seed.createPinboard(name: "Saved fixture"))
        seed.assign(entryID: boardItem.id, toPinboard: board.id, assigned: true)
        seed.teardown()

        try ageClipboardEntries([stale.id, pinned.id, boardItem.id], database: data.appendingPathComponent("clipboard.sqlite"))
        let reopened = ClipboardProBroker(vaultDataURL: data, vaultCacheURL: cache)
        defer { reopened.teardown() }
        XCTAssertEqual(try host.openClipboardHistory(reopened), 30)
        XCTAssertNil(reopened.entry(byID: stale.id))
        XCTAssertNotNil(reopened.entry(byID: fresh.id))
        XCTAssertEqual(reopened.entry(byID: pinned.id)?.isPinned, true)
        XCTAssertTrue(try XCTUnwrap(reopened.entry(byID: boardItem.id)).pinboardIDs.contains(board.id))
        XCTAssertEqual(reopened.totalCount(), 3)
        reopened.togglePin(entryID: pinned.id)
        reopened.assign(entryID: boardItem.id, toPinboard: board.id, assigned: false)
        XCTAssertEqual(reopened.search().entries.map(\.id), [fresh.id])
    }

    @MainActor func testRetentionPreservesExistingHistoryUntilUserChooses() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let host = try PluginHost(vaultRootURL: root)
        let id = FlagshipCatalog.clipboardID
        let (data, cache) = try host.vault.ensurePluginVault(pluginID: id)
        let broker = ClipboardProBroker(vaultDataURL: data, vaultCacheURL: cache)
        defer { broker.teardown() }
        broker.teardown()
        XCTAssertNil(try host.openClipboardHistory(broker), "A pre-existing empty database is not a new installation")
        let item = try XCTUnwrap(broker.ingestText("older than the new default"))
        try ageClipboardEntries([item.id], database: data.appendingPathComponent("clipboard.sqlite"))

        XCTAssertNil(try host.openClipboardHistory(broker))
        XCTAssertNil(try host.vault.getKV(pluginID: id, key: "retention_days"))
        XCTAssertEqual(broker.totalCount(), 1)
        for setting in ["invalid", "0", "90", "365"] {
            try host.vault.setKV(pluginID: id, key: "retention_days", value: setting)
            _ = try host.openClipboardHistory(broker)
            XCTAssertEqual(broker.totalCount(), 1, setting)
        }
        XCTAssertEqual(try host.openClipboardHistory(broker, choosing: 7), 7)
        XCTAssertEqual(broker.totalCount(), 0)
    }

    func testRetentionCutoffUsesLastCaptureAndIncludesExactBoundary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let data = root.appendingPathComponent("data")
        let broker = ClipboardProBroker(vaultDataURL: data, vaultCacheURL: root.appendingPathComponent("cache"))
        defer { broker.teardown() }
        for days in [7, 30, 90, 365] {
            broker.retentionDays = days
            let item = try XCTUnwrap(broker.ingestText("recaptured"))
            try ageClipboardEntries([item.id], database: data.appendingPathComponent("clipboard.sqlite"))
            let latest = try XCTUnwrap(broker.ingestText(item.text))
            XCTAssertEqual(item.id, latest.id)
            let expiry = latest.updatedAt.addingTimeInterval(Double(days) * 86400)
            XCTAssertEqual(broker.runRetentionMaintenance(at: expiry.addingTimeInterval(-1)), 0)
            XCTAssertNotNil(broker.entry(byID: latest.id))
            XCTAssertEqual(broker.runRetentionMaintenance(at: expiry, force: true), 1, "\(days) days")
            XCTAssertNil(broker.entry(byID: latest.id))
            XCTAssertEqual(broker.runRetentionMaintenance(at: expiry.addingTimeInterval(1), force: true), 0)
        }
    }

    func testRetentionRollsBackOnDatabaseFailureThenCleansIndexAndMedia() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let data = root.appendingPathComponent("data")
        let cache = root.appendingPathComponent("cache")
        let broker = ClipboardProBroker(vaultDataURL: data, vaultCacheURL: cache)
        defer { broker.teardown() }
        broker.retentionDays = 7
        let image = try XCTUnwrap(broker.ingestImage(data: XCTUnwrap(makeTinyPNG())))
        broker.updateOCRText(entryID: image.id, ocrText: "expiredtoken")
        XCTAssertNotNil(broker.thumbnailImage(for: image))
        let source = root.appendingPathComponent("original.txt")
        try Data("keep me".utf8).write(to: source)
        let file = try XCTUnwrap(broker.ingestFile(url: source))
        let database = data.appendingPathComponent("clipboard.sqlite")
        try ageClipboardEntries([image.id, file.id], database: database)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let block = "CREATE TRIGGER fail_delete BEFORE DELETE ON clip_items BEGIN SELECT RAISE(ABORT, 'blocked'); END;"
        XCTAssertEqual(sqlite3_exec(db, block, nil, nil, nil), SQLITE_OK)
        let idle = Date().addingTimeInterval(3601)
        XCTAssertEqual(broker.runRetentionMaintenance(at: idle), 0)
        XCTAssertEqual(broker.search(query: "expiredtoken").entries.first?.id, image.id)
        XCTAssertNotNil(broker.fullImageData(for: image))
        XCTAssertEqual(sqlite3_exec(db, "DROP TRIGGER fail_delete;", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(broker.runRetentionMaintenance(at: idle.addingTimeInterval(61)), 2)
        XCTAssertEqual(broker.totalCount(), 0)
        XCTAssertNil(broker.fullImageData(for: image))
        XCTAssertNil(broker.thumbnailImage(for: image))
        XCTAssertEqual(try Data(contentsOf: source), Data("keep me".utf8))
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT 1 FROM clip_fts LIMIT 1;", -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
    }

    func testRetentionRetriesPendingFilesWithoutDeletingRecapturedMedia() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let data = root.appendingPathComponent("data")
        let cache = root.appendingPathComponent("cache")
        let first = ClipboardProBroker(vaultDataURL: data, vaultCacheURL: cache)
        let png = try XCTUnwrap(makeTinyPNG())
        _ = try XCTUnwrap(first.ingestImage(data: png))
        first.teardown()
        let old = data.appendingPathComponent("images/old.png")
        let outside = root.appendingPathComponent("outside.png")
        try png.write(to: old)
        try png.write(to: outside)

        // Simulate quitting after the database commit, before the file cleanup.
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(data.appendingPathComponent("clipboard.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let pending = """
            INSERT INTO clip_pending_media SELECT image_rel, thumb_rel FROM clip_items;
            INSERT INTO clip_pending_media VALUES ('images/old.png',NULL), ('../outside.png',NULL);
            DELETE FROM clip_items;
            DELETE FROM clip_fts;
            """
        XCTAssertEqual(sqlite3_exec(db, pending, nil, nil, nil), SQLITE_OK)
        let reopened = ClipboardProBroker(vaultDataURL: data, vaultCacheURL: cache)
        defer { reopened.teardown() }
        let recaptured = try XCTUnwrap(reopened.ingestImage(data: png))
        reopened.retentionDays = 30
        XCTAssertFalse(fm.fileExists(atPath: old.path))
        XCTAssertEqual(try Data(contentsOf: outside), png)
        XCTAssertNotNil(reopened.fullImageData(for: recaptured))
        XCTAssertNotNil(reopened.thumbnailImage(for: recaptured))
    }

    private func ageClipboardEntries(_ ids: [String], database: URL) throws {
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &handle), SQLITE_OK)
        let db = try XCTUnwrap(handle)
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "UPDATE clip_items SET updated_at = ?1 WHERE id = ?2", -1, &statement, nil), SQLITE_OK)
        let stmt = try XCTUnwrap(statement)
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for id in ids {
            sqlite3_reset(stmt)
            sqlite3_bind_double(stmt, 1, Date().addingTimeInterval(-40 * 86400).timeIntervalSince1970)
            sqlite3_bind_text(stmt, 2, id, -1, transient)
            XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
            XCTAssertEqual(sqlite3_changes(db), 1)
        }
    }

    private func makeTinyPNG() -> Data? {
        guard let ctx = CGContext(
            data: nil,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let img = ctx.makeImage() else {
            return nil
        }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, img, nil)
        return CGImageDestinationFinalize(dest) ? (out as Data) : nil
    }
}
