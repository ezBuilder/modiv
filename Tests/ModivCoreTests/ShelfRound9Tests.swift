import CoreGraphics
import Foundation
import ImageIO
@testable import ModivBrokers
@testable import ModivCore
import UniformTypeIdentifiers
import XCTest

final class ShelfRound9Tests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-shelf-r9-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        tempDir = base
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        tempDir = nil
        try super.tearDownWithError()
    }

    private func makeTempFile(name: String, content: String = "original-content") throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        try Data(content.utf8).write(to: url)
        return url
    }

    // MARK: - B1: File Safety (Original Never Deleted/Overwritten, Missing Detection, State Restoration)

    func testB1_AddRemoveClearNeverDeletesOrModifiesOriginals() throws {
        let broker = NotchShelfBroker()
        let fileA = try makeTempFile(name: "alpha.txt", content: "alpha-v1")
        let fileB = try makeTempFile(name: "beta.md", content: "beta-v1")

        let added = broker.addFileURLs([fileA, fileB])
        XCTAssertEqual(added.count, 2)
        XCTAssertEqual(broker.itemsSnapshot().count, 2)

        broker.removeItem(id: added[0].id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileA.path))
        XCTAssertEqual(try String(contentsOf: fileA, encoding: .utf8), "alpha-v1")

        broker.clearItems()
        XCTAssertTrue(broker.itemsSnapshot().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileA.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileB.path))
        XCTAssertEqual(try String(contentsOf: fileB, encoding: .utf8), "beta-v1")
    }

    func testB1_DetectsMissingMovedOrDeletedOriginalsAndPrunesCleanly() throws {
        let broker = NotchShelfBroker()
        let keepFile = try makeTempFile(name: "keep.txt", content: "stay")
        let vanishFile = try makeTempFile(name: "vanish.txt", content: "gone")

        _ = broker.addFileURLs([keepFile, vanishFile])
        XCTAssertEqual(broker.missingItems().count, 0)
        XCTAssertEqual(broker.availableItems().count, 2)

        // Simulate user deleting or moving the original outside the shelf
        try FileManager.default.removeItem(at: vanishFile)

        let snap = broker.itemsSnapshot()
        XCTAssertEqual(snap.count, 2)
        let missing = broker.missingItems()
        XCTAssertEqual(missing.count, 1)
        XCTAssertEqual(missing.first?.title, "vanish.txt")
        XCTAssertEqual(missing.first?.availability, .missing)

        let available = broker.availableItems()
        XCTAssertEqual(available.count, 1)
        XCTAssertEqual(available.first?.title, "keep.txt")
        XCTAssertEqual(available.first?.availability, .available)

        let pruned = broker.pruneMissingItems()
        XCTAssertEqual(pruned, 1)
        XCTAssertEqual(broker.itemsSnapshot().count, 1)
        XCTAssertEqual(broker.itemsSnapshot().first?.title, "keep.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: keepFile.path))
    }

    func testB1_PersistenceRestoresItemsIncludingMissingStatusAndLegacySettings() throws {
        let broker1 = NotchShelfBroker()
        let f1 = try makeTempFile(name: "persisted.txt", content: "hello")
        let f2 = try makeTempFile(name: "will-move.txt", content: "bye")
        _ = broker1.addFileURLs([f1, f2])
        _ = broker1.addWebURL("https://example.com/docs")
        _ = broker1.addText("snippet text")
        broker1.updateSettings {
            $0.dragTransferMode = .move
            $0.ignoredAppBundleIDs = ["com.apple.Terminal"]
        }

        let itemsJSON = broker1.exportItemsJSON()
        let settingsJSON = broker1.exportSettingsJSON()

        // Remove f2 before restoring into a fresh broker
        try FileManager.default.removeItem(at: f2)

        let broker2 = NotchShelfBroker()
        broker2.importItemsJSON(itemsJSON)
        broker2.importSettingsJSON(settingsJSON)

        let restored = broker2.itemsSnapshot()
        XCTAssertEqual(restored.count, 4)
        XCTAssertEqual(broker2.missingItems().count, 1)
        XCTAssertEqual(broker2.missingItems().first?.title, "will-move.txt")
        XCTAssertEqual(broker2.currentSettings().dragTransferMode, .move)
        XCTAssertEqual(broker2.currentSettings().ignoredAppBundleIDs, ["com.apple.Terminal"])

        // Legacy settings JSON without dragTransferMode / ignoredAppBundleIDs still decodes safely
        let legacySettingsJSON = """
        {"shakeToOpen":true,"shakeSensitivity":1.2,"notchHoverEnabled":true,"autoClearAfterDrop":false,"hudEnabled":true}
        """
        broker2.importSettingsJSON(legacySettingsJSON)
        XCTAssertEqual(broker2.currentSettings().dragTransferMode, .copy)
        XCTAssertTrue(broker2.currentSettings().ignoredAppBundleIDs.isEmpty)
        XCTAssertEqual(broker2.currentSettings().shakeSensitivity, 1.2, accuracy: 0.001)
    }

    // MARK: - B2: Drag In / Drag Out (Files, Folders, Text, Links, Images, Copy vs Move)

    func testB2_IngestsMultiFilesFoldersTextLinksAndRawImages() throws {
        let broker = NotchShelfBroker()
        let f1 = try makeTempFile(name: "doc1.txt", content: "one")
        let folder = tempDir.appendingPathComponent("ProjectFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try makeTempFile(name: "ProjectFolder/nested.txt", content: "inside")

        let addedFiles = broker.addFileURLs([f1, folder])
        XCTAssertEqual(addedFiles.count, 2)
        let addedDoc = addedFiles.first(where: { $0.title == "doc1.txt" })
        let addedFolder = addedFiles.first(where: { $0.title == "ProjectFolder" })
        XCTAssertEqual(addedDoc?.isDirectory, false)
        XCTAssertEqual(addedFolder?.isDirectory, true)

        let webItem = broker.addWebURL("https://modiv.local/guide")
        XCTAssertNotNil(webItem)
        XCTAssertEqual(webItem?.kind, .url)

        let textItem = broker.addText("Quick note for shelf")
        XCTAssertNotNil(textItem)
        XCTAssertEqual(textItem?.kind, .text)

        let imgStore = tempDir.appendingPathComponent("image-drops", isDirectory: true)
        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let imgItem = broker.addImageData(fakePNG, suggestedName: "ClipboardShot", fileExtension: "png", storageDirectory: imgStore)
        XCTAssertNotNil(imgItem)
        XCTAssertEqual(imgItem?.availability, .available)
        XCTAssertTrue(imgItem?.isImageFile ?? false)

        // Adding a second raw image with the same suggestedName must not overwrite the first
        let imgItem2 = broker.addImageData(fakePNG, suggestedName: "ClipboardShot", fileExtension: "png", storageDirectory: imgStore)
        XCTAssertNotNil(imgItem2)
        XCTAssertNotEqual(imgItem?.path, imgItem2?.path)
        XCTAssertEqual(broker.itemsSnapshot().count, 6)
    }

    func testB2_DragOutPayloadSupportsSingleAndAllAndSkipsMissing() throws {
        let broker = NotchShelfBroker()
        let f1 = try makeTempFile(name: "one.txt")
        let f2 = try makeTempFile(name: "two.txt")
        let added = broker.addFileURLs([f1, f2])
        _ = broker.addWebURL("https://example.org")
        _ = broker.addText("hello")

        try FileManager.default.removeItem(at: f2)

        broker.updateSettings { $0.dragTransferMode = .copy }
        let allPayload = broker.dragOutPayload()
        XCTAssertEqual(allPayload.mode, .copy)
        XCTAssertEqual(allPayload.fileURLs.map(\.lastPathComponent), ["one.txt"])
        XCTAssertEqual(allPayload.webURLs.count, 1)
        XCTAssertEqual(allPayload.texts, ["hello"])
        XCTAssertEqual(allPayload.skippedMissingCount, 1)

        broker.updateSettings { $0.dragTransferMode = .move }
        let oneItem = try XCTUnwrap(added.first(where: { $0.title == "one.txt" }))
        let singlePayload = broker.dragOutPayload(itemIDs: [oneItem.id])
        XCTAssertEqual(singlePayload.mode, .move)
        XCTAssertEqual(singlePayload.fileURLs.map(\.lastPathComponent), ["one.txt"])
        XCTAssertEqual(singlePayload.skippedMissingCount, 0)
    }

    func testB2_TransferExecutorCopyVsMoveWithCollisionAvoidance() throws {
        let destDir = tempDir.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

        // Pre-existing file at destination with the same name must NEVER be overwritten
        let existingAtDest = destDir.appendingPathComponent("report.txt")
        try Data("existing-do-not-overwrite".utf8).write(to: existingAtDest)

        let srcCopy = try makeTempFile(name: "report.txt", content: "new-copy-content")
        let copyResult = ShelfTransferExecutor.transfer(urls: [srcCopy], to: destDir, mode: .copy)
        guard case .completed(let copiedURLs, let skipped) = copyResult else {
            XCTFail("Expected completed copy result, got \(copyResult)")
            return
        }
        XCTAssertTrue(skipped.isEmpty)
        XCTAssertEqual(copiedURLs.count, 1)
        XCTAssertEqual(copiedURLs[0].lastPathComponent, "report (2).txt")
        // Original still exists untouched
        XCTAssertTrue(FileManager.default.fileExists(atPath: srcCopy.path))
        // Pre-existing destination file untouched
        XCTAssertEqual(try String(contentsOf: existingAtDest, encoding: .utf8), "existing-do-not-overwrite")
        XCTAssertEqual(try String(contentsOf: copiedURLs[0], encoding: .utf8), "new-copy-content")

        // Move mode relocates original and also avoids overwriting existing files
        let moveResult = ShelfTransferExecutor.transfer(urls: [srcCopy], to: destDir, mode: .move)
        guard case .completed(let movedURLs, _) = moveResult else {
            XCTFail("Expected completed move result, got \(moveResult)")
            return
        }
        XCTAssertEqual(movedURLs.count, 1)
        XCTAssertEqual(movedURLs[0].lastPathComponent, "report (3).txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: srcCopy.path))
        XCTAssertEqual(try String(contentsOf: movedURLs[0], encoding: .utf8), "new-copy-content")
    }

    // MARK: - Localization Coverage (10 Languages)

    func testShelfL10nKeysExistInAllTenLanguages() {
        let requiredKeys = [
            "shelf.safety.missing_badge",
            "shelf.safety.missing_banner",
            "shelf.safety.prune_missing",
            "shelf.safety.refresh_status",
            "shelf.drag.mode_label",
            "shelf.drag.mode_copy",
            "shelf.drag.mode_move",
            "shelf.drag.mode_copy_hint",
            "shelf.drag.mode_move_hint",
            "shelf.drag.all_items",
            "shelf.drag.folder_badge",
            "shelf.actions.title",
            "shelf.actions.resize",
            "shelf.actions.convert",
            "shelf.actions.zip",
            "shelf.actions.cancel",
            "shelf.actions.running",
            "shelf.actions.cancelled",
            "shelf.ignore.title",
            "shelf.ignore.subtitle",
            "shelf.ignore.placeholder",
            "shelf.ignore.add",
            "shelf.ignore.empty",
            "shelf.keys.hint"
        ]
        for lang in ResolvedLanguage.allCases {
            for key in requiredKeys {
                let value = L10n.t(key, lang: lang)
                XCTAssertNotEqual(value, key, "Missing L10n key '\(key)' for language \(lang)")
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}
