import CoreGraphics
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class WindowRound36Tests: XCTestCase {

    // MARK: - 1. Per-Window Stash Keying & Re-stash Original Frame Preservation

    func testPerWindowStashKeyingKeepsTwoWindowsOfSamePID() {
        var store = StashStateStore()
        let rectA = CGRect(x: 100, y: 120, width: 800, height: 600)
        let rectB = CGRect(x: 420, y: 180, width: 900, height: 700)

        let a = store.recordStash(windowID: 1001, pid: 500, appName: "Notes", title: "A", edge: .left, currentRect: rectA)
        let b = store.recordStash(windowID: 1002, pid: 500, appName: "Notes", title: "B", edge: .right, currentRect: rectB)

        XCTAssertEqual(store.count, 2)
        XCTAssertNotEqual(a.id, b.id)
        XCTAssertEqual(store.record(forKey: a.id)?.originalRect, rectA)
        XCTAssertEqual(store.record(forKey: b.id)?.originalRect, rectB)
    }

    func testRestashPreservesFirstOriginalFrame() {
        var store = StashStateStore()
        let initial = CGRect(x: 200, y: 150, width: 800, height: 600)
        let offscreen = CGRect(x: -772, y: 150, width: 800, height: 600)

        let first = store.recordStash(windowID: 2001, pid: 600, appName: "Safari", title: "Doc", edge: .left, currentRect: initial)
        let effective = store.effectiveOriginalRect(pid: 600, windowID: 2001, currentRect: offscreen)
        XCTAssertEqual(effective, initial)

        let second = store.recordStash(windowID: 2001, pid: 600, appName: "Safari", title: "Doc", edge: .right, currentRect: offscreen)
        XCTAssertEqual(second.id, first.id)
        XCTAssertEqual(second.edge, .right)
        XCTAssertEqual(second.originalRect, initial)
    }

    // MARK: - 2. Unstash Failure Retention & Closed Cleanup

    func testUnstashRemovesOnlyOnSuccessOrClosedWindow() {
        var store = StashStateStore()
        let visible = [CGRect(x: 0, y: 25, width: 1440, height: 875)]
        let rec = store.recordStash(
            windowID: 3001,
            pid: 700,
            appName: "Finder",
            title: "Downloads",
            edge: .left,
            currentRect: CGRect(x: 100, y: 100, width: 700, height: 500)
        )

        // Rejected move keeps record with reason
        let okRejected = store.attemptUnstash(key: rec.id, visibleRects: visible) { _, _ in .rejected }
        XCTAssertFalse(okRejected)
        XCTAssertEqual(store.count, 1)
        XCTAssertEqual(store.record(forKey: rec.id)?.lastFailureReason, .moveRejected)

        // Unavailable keeps record with reason
        let okUnavail = store.attemptUnstash(key: rec.id, visibleRects: visible) { _, _ in .unavailable }
        XCTAssertFalse(okUnavail)
        XCTAssertEqual(store.count, 1)
        XCTAssertEqual(store.record(forKey: rec.id)?.lastFailureReason, .windowUnavailable)

        // Success removes record
        let okRestored = store.attemptUnstash(key: rec.id, visibleRects: visible) { _, _ in .restored }
        XCTAssertTrue(okRestored)
        XCTAssertEqual(store.count, 0)

        // Window already closed cleans up stale record
        let rec2 = store.recordStash(
            windowID: 3002,
            pid: 701,
            appName: "Terminal",
            title: "zsh",
            edge: .right,
            currentRect: CGRect(x: 200, y: 120, width: 640, height: 480)
        )
        let okClosed = store.attemptUnstash(key: rec2.id, visibleRects: visible) { _, _ in .windowClosed }
        XCTAssertFalse(okClosed)
        XCTAssertEqual(store.count, 0)
    }

    // MARK: - 3. Screen Clamping After Unplug / Resolution Shrink

    func testClampedRectBringsOffscreenWindowInsideVisibleDisplay() {
        let laptop = CGRect(x: 0, y: 38, width: 1512, height: 944)
        let fromUnpluggedMonitor = CGRect(x: 2200, y: 100, width: 1800, height: 1100)

        let clamped = WindowStashLogic.clampedRect(fromUnpluggedMonitor, into: [laptop])
        XCTAssertTrue(laptop.contains(clamped))
        XCTAssertLessThanOrEqual(clamped.width, laptop.width)
        XCTAssertLessThanOrEqual(clamped.height, laptop.height)
    }

    // MARK: - 4. Minimal Persisted Stash JSON (No Window Title on Disk)

    func testPersistedStashJSONOmitsTitleAndRecoversValidEntries() {
        var store = StashStateStore()
        store.recordStash(
            windowID: 4001,
            pid: 800,
            appName: "SecretApp",
            title: "CONFIDENTIAL-TITLE-123",
            edge: .left,
            currentRect: CGRect(x: 120, y: 120, width: 700, height: 500)
        )
        let json = store.persistedJSON()
        XCTAssertFalse(json.contains("CONFIDENTIAL-TITLE-123"))
        XCTAssertFalse(json.contains("title"))
        XCTAssertFalse(json.contains("appName"))

        let decoded = WindowStashLogic.decodePersistedStashesJSON(json)
        XCTAssertFalse(decoded.isCorrupt)
        XCTAssertEqual(decoded.items.count, 1)
        XCTAssertEqual(decoded.items[0].windowID, 4001)
        XCTAssertEqual(decoded.items[0].pid, 800)

        // Corrupt single element keeps valid element
        let mixed = """
        [
          {"windowID":4002,"pid":801,"edge":"right","originalX":10,"originalY":20,"originalWidth":300,"originalHeight":200},
          {"windowID":"broken","pid":802}
        ]
        """
        let mixedOutcome = WindowStashLogic.decodePersistedStashesJSON(mixed)
        XCTAssertFalse(mixedOutcome.isCorrupt)
        XCTAssertEqual(mixedOutcome.items.count, 1)
        XCTAssertEqual(mixedOutcome.droppedCount, 1)
        XCTAssertEqual(mixedOutcome.items[0].peekWidth, 28, accuracy: 0.01)

        // Completely corrupt root JSON
        let corrupt = WindowStashLogic.decodePersistedStashesJSON("{not-an-array")
        XCTAssertTrue(corrupt.isCorrupt)
    }

    // MARK: - 5. Workspace Display UUID & Duplicate Window Prevention

    func testWorkspaceTargetDisplayPrefersPersistentUUIDThenFallsBackToIndex() {
        let uuids: [String?] = ["DISP-EXT-B", "DISP-BUILTIN-A"]

        // Order swapped: builtin moved from index 0 to index 1
        let matched = WindowStashLogic.targetDisplayIndex(
            preferredUUID: "DISP-BUILTIN-A",
            fallbackIndex: 0,
            availableDisplayUUIDs: uuids,
            availableCount: 2
        )
        XCTAssertEqual(matched, 1)

        // Legacy slot without UUID falls back to displayIndex
        let fallback = WindowStashLogic.targetDisplayIndex(
            preferredUUID: nil,
            fallbackIndex: 1,
            availableDisplayUUIDs: uuids,
            availableCount: 2
        )
        XCTAssertEqual(fallback, 1)

        // Disconnected UUID falls back to displayIndex
        let missing = WindowStashLogic.targetDisplayIndex(
            preferredUUID: "DISP-GONE-Z",
            fallbackIndex: 0,
            availableDisplayUUIDs: uuids,
            availableCount: 2
        )
        XCTAssertEqual(missing, 0)
    }

    func testChooseUnusedWindowIndexNeverReusesSameWindow() {
        let windows = [
            AXWindowDescriptor(index: 0, title: "Main", frame: CGRect(x: 0, y: 0, width: 800, height: 600)),
            AXWindowDescriptor(index: 1, title: "Main", frame: CGRect(x: 800, y: 0, width: 800, height: 600))
        ]
        var used = Set<Int>()

        let first = WindowStashLogic.chooseUnusedWindowIndex(descriptors: windows, matchingTitle: "Main", usedIndices: used)
        XCTAssertEqual(first, 0)
        used.insert(first!)

        let second = WindowStashLogic.chooseUnusedWindowIndex(descriptors: windows, matchingTitle: "Main", usedIndices: used)
        XCTAssertEqual(second, 1)
        used.insert(second!)

        let third = WindowStashLogic.chooseUnusedWindowIndex(descriptors: windows, matchingTitle: "Main", usedIndices: used)
        XCTAssertNil(third)
    }

    // MARK: - 6. Resilient JSON Decoding & Corrupt Guard

    func testLegacyAndPartiallyCorruptWorkspaceJSON() {
        // Legacy workspace missing displayUUID, iconSymbol, createdAt, displayCount, id
        let legacyJSON = """
        [
          {
            "name": "Legacy Setup",
            "slots": [
              {
                "bundleID": "com.apple.Terminal",
                "appName": "Terminal",
                "normalizedX": 0.0,
                "normalizedY": 0.0,
                "normalizedW": 0.5,
                "normalizedH": 1.0
              },
              {
                "bundleID": "",
                "normalizedW": -1
              }
            ]
          },
          {
            "name": ""
          }
        ]
        """
        let outcome = WindowStashLogic.decodeWorkspacesResilient(legacyJSON)
        XCTAssertFalse(outcome.isCorrupt)
        XCTAssertEqual(outcome.items.count, 1)
        XCTAssertEqual(outcome.droppedCount, 1)
        XCTAssertEqual(outcome.items[0].name, "Legacy Setup")
        XCTAssertEqual(outcome.items[0].slots.count, 1)
        XCTAssertNil(outcome.items[0].slots[0].displayUUID)
    }

    func testLegacyAndPartiallyCorruptAppRulesJSON() {
        let legacyJSON = """
        [
          {"bundleID": "com.apple.Safari", "preset": "left_two_thirds"},
          {"bundleID": "", "preset": "maximize"}
        ]
        """
        let outcome = WindowStashLogic.decodeAppRulesResilient(legacyJSON)
        XCTAssertFalse(outcome.isCorrupt)
        XCTAssertEqual(outcome.items.count, 1)
        XCTAssertEqual(outcome.droppedCount, 1)
        XCTAssertEqual(outcome.items[0].bundleID, "com.apple.Safari")
        XCTAssertTrue(outcome.items[0].enabled)
        XCTAssertEqual(outcome.items[0].displayIndex, 0)
    }

    func testCorruptRootJSONDoesNotOverwriteOriginalOnSave() {
        let broker = WindowBroker()
        var persistedCount = 0
        broker.onPersistWorkspaces = { _ in persistedCount += 1 }
        broker.onPersistAppRules = { _ in persistedCount += 1 }

        broker.loadWorkspacesJSON("<<<corrupt>>>")
        XCTAssertTrue(broker.isWorkspacesDataCorrupt())
        broker.saveWorkspace(WorkspaceSnapshot(name: "New", slots: []))
        XCTAssertEqual(persistedCount, 0)

        broker.loadAppRulesJSON("{\"not\":\"array\"}")
        XCTAssertTrue(broker.isAppRulesDataCorrupt())
        broker.upsertAppRule(AppWindowRule(bundleID: "com.apple.Finder", appName: "Finder", preset: "center"))
        XCTAssertEqual(persistedCount, 0)
    }

    // MARK: - 7. 10-Language Localization Parity

    func testRound36LocalizationKeysPresentInAll10Languages() {
        let requiredKeys = [
            "window.stash.edge_left",
            "window.stash.edge_right",
            "window.stash.restore_one",
            "window.stash.dismiss",
            "window.stash.fail_ax",
            "window.stash.fail_unavailable",
            "window.stash.fail_rejected",
            "window.stash.fail_closed",
            "window.stash.restore_failed_toast",
            "window.ws.restored_with_skip_toast",
            "window.ws.skip_app_off",
            "window.ws.skip_no_window",
            "window.ws.skip_move_rejected",
            "window.ws.skip_no_display",
            "window.ws.corrupt_notice",
            "window.rules.corrupt_notice"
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
