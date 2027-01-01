import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class ShelfCollectionsRound73Tests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("modiv-shelf-r73-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func containsEmoji(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x1F300...0x1FAFF).contains($0.value) || (0x2600...0x27BF).contains($0.value) }
    }

    func testCreateRenameColorSwitchDeleteAndDefaultProtection() throws {
        let broker = NotchShelfBroker()
        let defaultID = broker.activeShelfID()
        XCTAssertEqual(broker.shelvesSnapshot().count, 1)
        XCTAssertTrue(broker.shelvesSnapshot()[0].isDefault)
        XCTAssertFalse(broker.deleteShelf(id: defaultID))
        XCTAssertNil(broker.createShelf(name: "  \n ", color: .rose))

        let design = try XCTUnwrap(broker.createShelf(name: "  Design Assets  ", color: .indigo))
        XCTAssertEqual(design.name, "Design Assets")
        XCTAssertEqual(design.color, .indigo)
        XCTAssertFalse(design.isDefault)
        XCTAssertEqual(broker.activeShelfID(), design.id)

        XCTAssertTrue(broker.renameShelf(id: design.id, name: "UI Kits"))
        XCTAssertTrue(broker.setShelfColor(id: design.id, color: .teal))
        XCTAssertFalse(broker.renameShelf(id: design.id, name: "   "))
        let updated = try XCTUnwrap(broker.shelvesSnapshot().first { $0.id == design.id })
        XCTAssertEqual(updated.name, "UI Kits")
        XCTAssertEqual(updated.color, .teal)

        XCTAssertFalse(broker.deleteShelf(id: defaultID))
        XCTAssertTrue(broker.switchShelf(id: defaultID))
        XCTAssertTrue(broker.switchShelf(id: design.id))
        XCTAssertTrue(broker.deleteShelf(id: design.id))
        XCTAssertEqual(broker.shelvesSnapshot().count, 1)
        XCTAssertEqual(broker.activeShelfID(), defaultID)
    }

    func testItemsAreStrictlyIsolatedPerShelf() throws {
        let broker = NotchShelfBroker()
        let defaultID = broker.activeShelfID()
        _ = broker.addText("default-note")

        let work = try XCTUnwrap(broker.createShelf(name: "Work", color: .amber))
        XCTAssertTrue(broker.itemsSnapshot().isEmpty)
        _ = broker.addText("work-1")
        _ = broker.addText("work-2")

        XCTAssertTrue(broker.switchShelf(id: defaultID))
        XCTAssertEqual(broker.itemsSnapshot().map(\.textContent), ["default-note"])
        broker.clearItems()
        XCTAssertTrue(broker.itemsSnapshot().isEmpty)

        XCTAssertTrue(broker.switchShelf(id: work.id))
        XCTAssertEqual(Set(broker.itemsSnapshot().compactMap(\.textContent)), ["work-1", "work-2"])
    }

    func testLegacyItemsArrayMigratesLosslesslyToDefaultShelf() throws {
        let legacyJSON = """
        [
          {"id":"\(UUID().uuidString)","kind":"text","title":"Legacy Note","textContent":"keep me"},
          {"id":"\(UUID().uuidString)","kind":"url","title":"Example","urlString":"https://example.com"}
        ]
        """
        let decoded = ShelfCollectionsLogic.decodeOrMigrate(from: legacyJSON)
        XCTAssertFalse(decoded.isCorrupted)
        XCTAssertTrue(decoded.migratedFromLegacy)
        XCTAssertEqual(decoded.droppedCount, 0)
        XCTAssertEqual(decoded.state.shelves.count, 1)
        XCTAssertTrue(decoded.state.shelves[0].isDefault)
        XCTAssertEqual(decoded.state.shelves[0].items.count, 2)

        let broker = NotchShelfBroker()
        XCTAssertEqual(broker.importItemsJSON(legacyJSON).items.count, 2)
        let extra = try XCTUnwrap(broker.createShelf(name: "Clips", color: .rose))
        _ = broker.addText("clip-1")
        let exported = broker.exportShelvesJSON()

        let restored = NotchShelfBroker()
        let res = restored.importShelvesJSON(exported)
        XCTAssertFalse(res.isCorrupted)
        XCTAssertFalse(res.migratedFromLegacy)
        XCTAssertEqual(restored.shelvesSnapshot().count, 2)
        XCTAssertEqual(restored.activeShelfID(), extra.id)
        XCTAssertEqual(restored.itemsSnapshot().first?.textContent, "clip-1")
        XCTAssertTrue(restored.switchShelf(id: ShelfGroup.defaultID))
        XCTAssertEqual(restored.itemsSnapshot().count, 2)
    }

    func testCorruptCollectionPreservesOriginalUntilBackedUp() {
        let broker = NotchShelfBroker()
        var saved: [String] = []
        var backups: [String] = []
        broker.onPersistShelves = { saved.append($0) }
        broker.onBackupCorruptShelves = { _ in false }

        XCTAssertTrue(broker.importShelvesJSON("{not-valid").isCorrupted)
        _ = broker.createShelf(name: "Temp", color: .slate)
        XCTAssertTrue(saved.isEmpty)

        broker.onBackupCorruptShelves = { backups.append($0); return true }
        _ = broker.addText("trigger-backup")
        XCTAssertEqual(backups, ["{not-valid"])
        XCTAssertFalse(saved.isEmpty)
    }

    func testRecentHistoryRound55AndWatchFolderRound68Compatibility() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileA = dir.appendingPathComponent("alpha.txt")
        let fileB = dir.appendingPathComponent("beta.txt")
        try Data("alpha".utf8).write(to: fileA)
        try Data("beta".utf8).write(to: fileB)

        let broker = NotchShelfBroker()
        let defaultID = broker.activeShelfID()
        let project = try XCTUnwrap(broker.createShelf(name: "Project", color: .green))
        _ = broker.addFileURLs([fileA])
        XCTAssertTrue(broker.deleteShelf(id: project.id))

        let entry = try XCTUnwrap(broker.recentShelvesSnapshot().first)
        XCTAssertEqual(entry.shelfID, project.id)
        XCTAssertEqual(entry.shelfName, "Project")
        XCTAssertEqual(entry.shelfColor, .green)
        XCTAssertEqual(broker.activeShelfID(), defaultID)
        let restored = try XCTUnwrap(broker.restoreRecentShelf(id: entry.id))
        XCTAssertEqual(restored.first?.path, fileA.standardizedFileURL.path)

        let inbox = try XCTUnwrap(broker.createShelf(name: "Inbox", color: .blue))
        broker.beginWatchSessionForTesting(directory: dir, existingPaths: [])
        let added = broker.handleWatchFolderEvents([fileA, fileB])
        XCTAssertEqual(broker.activeShelfID(), inbox.id)
        XCTAssertEqual(added.map(\.path), [fileB.standardizedFileURL.path])
    }

    func testEnsureInvariantsAndMultiShelfLocalizationParity() {
        let many = (0..<(ShelfCollectionsLogic.maxShelves + 4)).map { ShelfGroup(name: "S\($0)") }
        let state = ShelfCollectionsLogic.ensureInvariants(ShelfCollectionState(shelves: many, activeShelfID: UUID()))
        XCTAssertEqual(state.shelves.count, ShelfCollectionsLogic.maxShelves)
        XCTAssertEqual(state.shelves.filter(\.isDefault).count, 1)
        XCTAssertTrue(state.shelves.contains { $0.id == state.activeShelfID })

        let keys = [
            "shelf.multi.default_name", "shelf.multi.new_shelf", "shelf.multi.name_placeholder",
            "shelf.multi.add", "shelf.multi.rename", "shelf.multi.delete",
            "shelf.multi.save", "shelf.multi.cancel", "shelf.multi.color_label",
            "shelf.multi.default_protected", "shelf.multi.color.blue", "shelf.multi.color.indigo",
            "shelf.multi.color.teal", "shelf.multi.color.green", "shelf.multi.color.amber",
            "shelf.multi.color.rose", "shelf.multi.color.slate"
        ]
        for lang in ResolvedLanguage.allCases {
            let table = L10nShelfTables.table(for: lang)
            for key in keys {
                let value = table[key] ?? ""
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(lang.rawValue).\(key)")
                XCTAssertFalse(containsEmoji(value), "Emoji in \(lang.rawValue).\(key)")
            }
        }
    }
}
