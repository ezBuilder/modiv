import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class ShelfRecentHistoryRound55Tests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-shelf-r55-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testClearAndCloseRecordReferencesWithoutTouchingOriginals() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("sample.txt")
        try "hello".write(to: fileURL, atomically: true, encoding: .utf8)

        let broker = NotchShelfBroker()
        _ = broker.addFileURLs([fileURL])
        broker.clearItems()

        XCTAssertTrue(broker.itemsSnapshot().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        let history = broker.recentShelvesSnapshot()
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history[0].reason, .cleared)
        XCTAssertEqual(history[0].items.first?.path, fileURL.standardizedFileURL.path)

        // Restore and record on close
        let restored = broker.restoreRecentShelf(id: history[0].id)
        XCTAssertEqual(restored?.count, 1)
        XCTAssertTrue(broker.recentShelvesSnapshot().isEmpty)
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "hello")

        let closed = broker.recordCurrentShelfSnapshot(reason: .closed)
        XCTAssertNotNil(closed)
        XCTAssertEqual(closed?.reason, .closed)
        // Duplicate close of identical shelf should not append a duplicate entry
        XCTAssertNil(broker.recordCurrentShelfSnapshot(reason: .closed))
        XCTAssertEqual(broker.recentShelvesSnapshot().count, 1)
    }

    func testHistoryIsCappedAtTenEntries() {
        let broker = NotchShelfBroker()
        for i in 0..<12 {
            _ = broker.addText("note-\(i)")
            broker.clearItems()
        }
        let history = broker.recentShelvesSnapshot()
        XCTAssertEqual(history.count, ShelfRecentHistoryLogic.maxEntries)
        XCTAssertEqual(history.first?.items.first?.textContent, "note-11")
        XCTAssertEqual(history.last?.items.first?.textContent, "note-2")
    }

    func testMissingOriginalIsMarkedNotDeletedOnRestore() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("vanishing.txt")
        try "temp".write(to: fileURL, atomically: true, encoding: .utf8)

        let broker = NotchShelfBroker()
        _ = broker.addFileURLs([fileURL])
        broker.clearItems()

        try FileManager.default.removeItem(at: fileURL)
        let entry = try XCTUnwrap(broker.recentShelvesSnapshot().first)
        XCTAssertEqual(entry.missingCount, 1)

        let restored = try XCTUnwrap(broker.restoreRecentShelf(id: entry.id))
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored[0].availability, .missing)
    }

    func testDisableRecordingAndClearHistory() {
        let broker = NotchShelfBroker()
        _ = broker.addText("kept")
        broker.clearItems()
        XCTAssertEqual(broker.recentShelvesSnapshot().count, 1)

        broker.updateSettings { $0.keepRecentShelves = false }
        _ = broker.addText("skipped")
        broker.clearItems()
        XCTAssertEqual(broker.recentShelvesSnapshot().count, 1)

        let id = broker.recentShelvesSnapshot()[0].id
        broker.removeRecentShelf(id: id)
        XCTAssertTrue(broker.recentShelvesSnapshot().isEmpty)

        broker.updateSettings { $0.keepRecentShelves = true }
        _ = broker.addText("again")
        broker.clearItems()
        broker.clearRecentShelves()
        XCTAssertTrue(broker.recentShelvesSnapshot().isEmpty)
    }

    func testCorruptHistoryPreservesOriginalUntilBackedUp() throws {
        let broker = NotchShelfBroker()
        var saved: [String] = []
        var backups: [String] = []
        broker.onPersistRecentShelves = { saved.append($0) }
        broker.onBackupCorruptRecentShelves = { _ in false }

        let corruptRes = broker.importRecentShelvesJSON("{broken")
        XCTAssertTrue(corruptRes.isCorrupted)

        _ = broker.addText("first")
        broker.clearItems()
        XCTAssertTrue(saved.isEmpty)

        broker.onBackupCorruptRecentShelves = { raw in backups.append(raw); return true }
        _ = broker.addText("second")
        broker.clearItems()
        XCTAssertEqual(backups, ["{broken"])
        XCTAssertEqual(saved.count, 1)
    }

    func testPartialLossHistoryKeepsValidEntriesAndBacksUpRaw() {
        let broker = NotchShelfBroker()
        var backups: [String] = []
        broker.onBackupCorruptRecentShelves = { raw in backups.append(raw); return true }

        let goodID = UUID()
        let itemID = UUID()
        let partialJSON = """
        [
          {"id":"\(goodID.uuidString)","reason":"cleared","items":[{"id":"\(itemID.uuidString)","kind":"text","title":"OK","textContent":"hi"}]},
          {"id":"not-a-uuid","reason":"cleared","items":[]},
          {"id":"\(UUID().uuidString)","reason":"closed","items":[]}
        ]
        """
        let res = broker.importRecentShelvesJSON(partialJSON)
        XCTAssertFalse(res.isCorrupted)
        XCTAssertEqual(res.items.count, 1)
        XCTAssertEqual(res.droppedCount, 2)
        XCTAssertEqual(backups, [partialJSON])
    }

    func testLegacyShelfSettingsJSONDefaultsKeepRecentShelvesToTrue() throws {
        let legacyJSON = #"{"shakeToOpen":true}"#
        let decoded = try JSONDecoder().decode(ShelfSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decoded.keepRecentShelves)
    }
}
