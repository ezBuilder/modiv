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

    private func makeTempPNG(name: String, width: Int, height: Int) throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "ShelfRound9Tests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGContext"])
        }
        ctx.setFillColor(red: 0.2, green: 0.45, blue: 0.85, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let cgImage = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "ShelfRound9Tests", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create PNG destination"])
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "ShelfRound9Tests", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize PNG"])
        }
        return url
    }

    private func imagePixelSize(at url: URL) -> (width: Int, height: Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }
        return (w, h)
    }

    // MARK: - B3: Instant Drop Actions (Resize, Format Convert, Cancellable ZIP)

    func testB3_ResizeImagesPreservesAspectRatioAndNeverOverwritesOriginal() throws {
        let broker = NotchShelfBroker()
        let srcPNG = try makeTempPNG(name: "banner.png", width: 320, height: 160)
        let outDir = tempDir.appendingPathComponent("resized", isDirectory: true)
        _ = broker.addFileURLs([srcPNG])

        let first = broker.runResizeImages(maxDimension: 128, outputDirectory: outDir)
        guard case .completed(let firstURLs, let skipped) = first else {
            XCTFail("Expected completed resize, got \(first)")
            return
        }
        XCTAssertTrue(skipped.isEmpty)
        XCTAssertEqual(firstURLs.count, 1)
        XCTAssertEqual(firstURLs[0].lastPathComponent, "banner-128px.png")
        let resizedDims = try XCTUnwrap(imagePixelSize(at: firstURLs[0]))
        XCTAssertEqual(resizedDims.width, 128)
        XCTAssertEqual(resizedDims.height, 64)

        // Original remains completely untouched
        let origDims = try XCTUnwrap(imagePixelSize(at: srcPNG))
        XCTAssertEqual(origDims.width, 320)
        XCTAssertEqual(origDims.height, 160)

        // Running again avoids overwriting the previous resized output
        let second = broker.runResizeImages(maxDimension: 128, outputDirectory: outDir)
        guard case .completed(let secondURLs, _) = second else {
            XCTFail("Expected completed second resize, got \(second)")
            return
        }
        XCTAssertEqual(secondURLs.count, 1)
        XCTAssertEqual(secondURLs[0].lastPathComponent, "banner-128px (2).png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstURLs[0].path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondURLs[0].path))
    }

    func testB3_ConvertImagesCreatesTargetFormatWithoutTouchingOriginal() throws {
        let broker = NotchShelfBroker()
        let srcPNG = try makeTempPNG(name: "photo.png", width: 120, height: 90)
        let outDir = tempDir.appendingPathComponent("converted", isDirectory: true)
        _ = broker.addFileURLs([srcPNG])

        let jpegRes = broker.runConvertImages(targetFormat: .jpeg, outputDirectory: outDir)
        guard case .completed(let jpegURLs, _) = jpegRes else {
            XCTFail("Expected completed JPEG convert, got \(jpegRes)")
            return
        }
        XCTAssertEqual(jpegURLs.count, 1)
        XCTAssertEqual(jpegURLs[0].pathExtension.lowercased(), "jpg")
        let jpegSrc = try XCTUnwrap(CGImageSourceCreateWithURL(jpegURLs[0] as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(jpegSrc) as String?, UTType.jpeg.identifier)

        let tiffRes = broker.runConvertImages(targetFormat: .tiff, outputDirectory: outDir)
        guard case .completed(let tiffURLs, _) = tiffRes else {
            XCTFail("Expected completed TIFF convert, got \(tiffRes)")
            return
        }
        XCTAssertEqual(tiffURLs.count, 1)
        XCTAssertEqual(tiffURLs[0].pathExtension.lowercased(), "tiff")
        let tiffSrc = try XCTUnwrap(CGImageSourceCreateWithURL(tiffURLs[0] as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(tiffSrc) as String?, UTType.tiff.identifier)

        // Original PNG still intact
        XCTAssertTrue(FileManager.default.fileExists(atPath: srcPNG.path))
        let origSrc = try XCTUnwrap(CGImageSourceCreateWithURL(srcPNG as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(origSrc) as String?, UTType.png.identifier)
    }

    func testB3_CancellableZIPCreatesArchiveAvoidsCollisionAndHonorsCancel() throws {
        let broker = NotchShelfBroker()
        let f1 = try makeTempFile(name: "notes.txt", content: "archive-payload-1")
        let outDir = tempDir.appendingPathComponent("archives", isDirectory: true)
        _ = broker.addFileURLs([f1])

        // 1. Pre-cancelled token must abort immediately without creating any output
        let cancelledToken = ShelfActionCancellationToken()
        cancelledToken.cancel()
        let cancelRes = broker.runArchiveZIP(outputDirectory: outDir, token: cancelledToken)
        XCTAssertEqual(cancelRes, .cancelled(createdURLs: []))
        XCTAssertFalse(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("notes.zip").path))

        // 2. Normal execution creates ZIP cleanly
        let okRes1 = broker.runArchiveZIP(outputDirectory: outDir)
        guard case .completed(let urls1, _) = okRes1 else {
            XCTFail("Expected completed ZIP archive, got \(okRes1)")
            return
        }
        XCTAssertEqual(urls1.count, 1)
        XCTAssertEqual(urls1[0].lastPathComponent, "notes.zip")
        XCTAssertTrue(FileManager.default.fileExists(atPath: urls1[0].path))

        // 3. Second execution avoids overwriting first ZIP
        let okRes2 = broker.runArchiveZIP(outputDirectory: outDir)
        guard case .completed(let urls2, _) = okRes2 else {
            XCTFail("Expected completed second ZIP archive, got \(okRes2)")
            return
        }
        XCTAssertEqual(urls2.count, 1)
        XCTAssertEqual(urls2[0].lastPathComponent, "notes (2).zip")
        XCTAssertTrue(FileManager.default.fileExists(atPath: urls1[0].path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: urls2[0].path))
    }

    // MARK: - B4: Per-App Ignore List & Keyboard Navigation

    func testB4_AppIgnoreListSuppressesShakeTriggerCaseInsensitively() {
        let broker = NotchShelfBroker()
        broker.updateSettings { $0.shakeToOpen = true }
        broker.addIgnoredApp(bundleID: "com.apple.FinalCut")
        broker.addIgnoredApp(bundleID: "com.figma.Desktop")

        XCTAssertTrue(broker.isAppIgnored(bundleID: "com.apple.finalcut"))
        XCTAssertTrue(broker.isAppIgnored(bundleID: "com.figma.Desktop"))
        XCTAssertFalse(broker.isAppIgnored(bundleID: "com.apple.finder"))

        broker.frontmostBundleIDProvider = { "com.apple.FINALCUT" }
        XCTAssertFalse(broker.shouldTriggerShake())

        broker.frontmostBundleIDProvider = { "com.apple.finder" }
        XCTAssertTrue(broker.shouldTriggerShake())

        broker.removeIgnoredApp(bundleID: "com.apple.finalcut")
        broker.frontmostBundleIDProvider = { "com.apple.FinalCut" }
        XCTAssertTrue(broker.shouldTriggerShake())
    }

    func testB4_KeyboardNavigatorHandlesArrowsFirstLastClearAndRemoval() throws {
        let broker = NotchShelfBroker()
        let f1 = try makeTempFile(name: "a.txt")
        let f2 = try makeTempFile(name: "b.txt")
        let f3 = try makeTempFile(name: "c.txt")
        _ = broker.addFileURLs([f1, f2, f3])
        let items = broker.itemsSnapshot()
        XCTAssertEqual(items.count, 3)

        let id0 = items[0].id
        let id1 = items[1].id
        let id2 = items[2].id

        XCTAssertEqual(ShelfKeyboardNavigator.nextSelection(current: nil, items: items, direction: .moveDown), id0)
        XCTAssertEqual(ShelfKeyboardNavigator.nextSelection(current: id0, items: items, direction: .moveDown), id1)
        XCTAssertEqual(ShelfKeyboardNavigator.nextSelection(current: id2, items: items, direction: .moveDown), id2)
        XCTAssertEqual(ShelfKeyboardNavigator.nextSelection(current: nil, items: items, direction: .moveUp), id2)
        XCTAssertEqual(ShelfKeyboardNavigator.nextSelection(current: id2, items: items, direction: .moveUp), id1)
        XCTAssertEqual(ShelfKeyboardNavigator.nextSelection(current: id0, items: items, direction: .moveUp), id0)
        XCTAssertEqual(ShelfKeyboardNavigator.nextSelection(current: id1, items: items, direction: .selectFirst), id0)
        XCTAssertEqual(ShelfKeyboardNavigator.nextSelection(current: id0, items: items, direction: .selectLast), id2)
        XCTAssertNil(ShelfKeyboardNavigator.nextSelection(current: id1, items: items, direction: .clearSelection))

        XCTAssertEqual(ShelfKeyboardNavigator.selectionAfterRemoving(removedID: id1, from: items), id2)
        XCTAssertEqual(ShelfKeyboardNavigator.selectionAfterRemoving(removedID: id2, from: items), id1)
        XCTAssertNil(ShelfKeyboardNavigator.selectionAfterRemoving(removedID: id0, from: [items[0]]))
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
