import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class ShelfWatchFolderRound68Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-shelf-watch-r68-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testSettingsDefaultOffAndLegacyJSONCompatibility() throws {
        let defaults = ShelfSettings()
        XCTAssertFalse(defaults.watchFolderEnabled)
        XCTAssertNil(defaults.watchFolderPath)

        let legacyJSON = """
        {
          "shakeToOpen": true,
          "notchHoverEnabled": false,
          "autoClearAfterDrop": true
        }
        """
        let decoded = try JSONDecoder().decode(ShelfSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertFalse(decoded.watchFolderEnabled)
        XCTAssertNil(decoded.watchFolderPath)

        let configured = ShelfSettings(watchFolderEnabled: true, watchFolderPath: tempRoot.path)
        let encoded = try JSONEncoder().encode(configured)
        let roundTrip = try JSONDecoder().decode(ShelfSettings.self, from: encoded)
        XCTAssertTrue(roundTrip.watchFolderEnabled)
        XCTAssertEqual(roundTrip.watchFolderPath, tempRoot.path)
    }

    func testShouldIgnoreHiddenTempAndPartialDownloadFiles() {
        let ignoredNames = [
            ".DS_Store",
            ".hidden.txt",
            "archive.download",
            "movie.part",
            "installer.crdownload",
            "notes.tmp",
            "notes.temp",
            "file.opdownload",
            "bundle.partial",
            "upload.filepart",
            "draft.swp",
            "draft.bak",
            "readme.md~",
            "Safari.DOWNLOAD"
        ]
        for name in ignoredNames {
            let url = tempRoot.appendingPathComponent(name)
            XCTAssertTrue(ShelfWatchFolderLogic.shouldIgnoreFile(at: url), "Expected to ignore: \(name)")
        }

        let allowedNames = [
            "report.pdf",
            "photo.png",
            "notes.txt",
            "slides.key",
            "download-guide.md"
        ]
        for name in allowedNames {
            let url = tempRoot.appendingPathComponent(name)
            XCTAssertFalse(ShelfWatchFolderLogic.shouldIgnoreFile(at: url), "Expected to allow: \(name)")
        }
    }

    func testOnlyNewEligibleDirectChildFilesAcceptedAndNeverModified() throws {
        let fm = FileManager.default
        let existingFile = tempRoot.appendingPathComponent("existing.txt")
        let hiddenFile = tempRoot.appendingPathComponent(".secret.txt")
        let partialFile = tempRoot.appendingPathComponent("clip.crdownload")
        let tmpFile = tempRoot.appendingPathComponent("work.tmp")
        let subdir = tempRoot.appendingPathComponent("nested", isDirectory: true)
        let nestedFile = subdir.appendingPathComponent("inside.txt")
        let newFile = tempRoot.appendingPathComponent("fresh.pdf")
        let onShelfFile = tempRoot.appendingPathComponent("already.png")

        try fm.createDirectory(at: subdir, withIntermediateDirectories: true)
        let payload = Data("keep original intact".utf8)
        try payload.write(to: existingFile)
        try payload.write(to: hiddenFile)
        try payload.write(to: partialFile)
        try payload.write(to: tmpFile)
        try payload.write(to: nestedFile)
        try payload.write(to: onShelfFile)

        var state = ShelfWatchFolderState()
        let initial = ShelfWatchFolderLogic.snapshotExistingPaths(in: tempRoot, fileManager: fm)
        state.beginWatching(directory: tempRoot, initialExistingPaths: initial)

        // Create a new eligible file after watch start
        try payload.write(to: newFile)

        let candidates = [
            existingFile,
            hiddenFile,
            partialFile,
            tmpFile,
            subdir,
            nestedFile,
            onShelfFile,
            newFile,
            newFile // duplicate in same batch
        ]
        let accepted = state.acceptNewCandidates(
            candidates,
            alreadyOnShelfPaths: [onShelfFile.standardizedFileURL.path]
        )

        XCTAssertEqual(accepted, [newFile.standardizedFileURL])

        // Re-emitting the same newly added file should not be accepted twice
        let reemitted = state.acceptNewCandidates([newFile], alreadyOnShelfPaths: [])
        XCTAssertTrue(reemitted.isEmpty)

        // Originals must never be moved or deleted
        XCTAssertTrue(fm.fileExists(atPath: existingFile.path))
        XCTAssertTrue(fm.fileExists(atPath: newFile.path))
        XCTAssertEqual(try Data(contentsOf: newFile), payload)
    }

    func testBrokerAddsReferenceOnlyItemWithoutMovingOrDeletingOriginal() throws {
        let fm = FileManager.default
        let existing = tempRoot.appendingPathComponent("old.txt")
        let fresh = tempRoot.appendingPathComponent("new-drop.txt")
        let partial = tempRoot.appendingPathComponent("new-drop.part")
        let content = Data("modiv r68 reference".utf8)

        try content.write(to: existing)

        let broker = NotchShelfBroker()
        broker.beginWatchSessionForTesting(
            directory: tempRoot,
            existingPaths: ShelfWatchFolderLogic.snapshotExistingPaths(in: tempRoot, fileManager: fm)
        )

        try content.write(to: fresh)
        try content.write(to: partial)

        let snapshot = broker.handleWatchFolderEvents([existing, partial, fresh])
        XCTAssertEqual(snapshot.count, 1)
        XCTAssertEqual(snapshot.first?.path, fresh.standardizedFileURL.path)
        XCTAssertTrue(fm.fileExists(atPath: fresh.path))
        XCTAssertTrue(fm.fileExists(atPath: existing.path))
        XCTAssertTrue(fm.fileExists(atPath: partial.path))
    }

    func testWatchFolderLocalizationKeysExistAcrossAllTenLanguages() {
        let keys = [
            "shelf.setting.watch_folder_title",
            "shelf.setting.watch_folder_sub",
            "shelf.setting.watch_folder_choose",
            "shelf.setting.watch_folder_clear",
            "shelf.setting.watch_folder_none",
            "shelf.setting.watch_folder_active_fmt",
            "shelf.setting.watch_folder_toast_fmt"
        ]
        for lang in ResolvedLanguage.allCases {
            let table = L10nShelfTables.table(for: lang)
            for key in keys {
                let value = table[key] ?? ""
                XCTAssertFalse(
                    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "Missing or empty \(lang.rawValue).\(key)"
                )
            }
            XCTAssertTrue(table["shelf.setting.watch_folder_active_fmt"]?.contains("%@") == true)
            XCTAssertTrue(table["shelf.setting.watch_folder_toast_fmt"]?.contains("%@") == true)
        }
    }
}
