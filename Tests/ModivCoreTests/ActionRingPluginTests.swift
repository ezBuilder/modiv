import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class ActionRingPluginTests: XCTestCase {

    // MARK: - Registry: Enable/Disable, Order, MaxSlices, Drag Modifier

    func testRegistryEnableDisableAndCustomOrder() {
        let suiteName = "com.modiv.tests.ring.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let registry = ActionRingPluginRegistry(defaults: defaults)
        ActionRingBuiltInPlugins.registerAll(into: registry)

        let imgURL = URL(fileURLWithPath: "/tmp/sample.png")
        let initial = registry.resolvePlugins(for: [imgURL], dominantKind: .image, maxSlices: 8)
        XCTAssertEqual(initial.count, 8)
        XCTAssertEqual(initial.first?.id, "luma.photo.convert_jpg")

        // Disable first plugin
        registry.setEnabled(false, for: "luma.photo.convert_jpg")
        XCTAssertFalse(registry.isEnabled(id: "luma.photo.convert_jpg"))
        let afterDisable = registry.resolvePlugins(for: [imgURL], dominantKind: .image, maxSlices: 8)
        XCTAssertEqual(afterDisable.count, 7)
        XCTAssertFalse(afterDisable.map(\.id).contains("luma.photo.convert_jpg"))

        // Re-enable and set custom order
        registry.setEnabled(true, for: "luma.photo.convert_jpg")
        registry.setCustomOrder(["luma.photo.rotate_right", "luma.photo.half_size"], for: .image)
        let reordered = registry.resolvePlugins(for: [imgURL], dominantKind: .image, maxSlices: 8)
        XCTAssertEqual(reordered[0].id, "luma.photo.rotate_right")
        XCTAssertEqual(reordered[1].id, "luma.photo.half_size")

        // Respects maxSlices cap
        let capped = registry.resolvePlugins(for: [imgURL], dominantKind: .image, maxSlices: 4)
        XCTAssertEqual(capped.count, 4)

        // Drag trigger modifier persistence & matching
        registry.dragTriggerModifier = .controlOption
        XCTAssertEqual(registry.dragTriggerModifier, .controlOption)
        XCTAssertTrue(ActionRingDragTriggerModifier.controlOption.matches(flags: [.maskControl, .maskAlternate]))
        XCTAssertFalse(ActionRingDragTriggerModifier.controlOption.matches(flags: [.maskAlternate]))
        XCTAssertTrue(ActionRingDragTriggerModifier.option.matches(flags: [.maskAlternate]))
        XCTAssertFalse(ActionRingDragTriggerModifier.option.matches(flags: [.maskAlternate, .maskCommand]))
        XCTAssertTrue(ActionRingDragTriggerModifier.commandOption.matches(flags: [.maskCommand, .maskAlternate]))
    }

    // MARK: - Output Naming Rules & Collision Avoidance

    func testOutputNamingPreservesOriginalAndAvoidsCollisions() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-naming-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let orig = tmpDir.appendingPathComponent("photo.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: orig)

        let first = ActionRingOutputNaming.outputURL(for: orig, suffix: "compressed", newExtension: "jpg")
        XCTAssertEqual(first.lastPathComponent, "photo_compressed.jpg")
        XCTAssertEqual(first.deletingLastPathComponent().path, tmpDir.path)

        try Data([0xFF, 0xD8]).write(to: first)
        let second = ActionRingOutputNaming.outputURL(for: orig, suffix: "compressed", newExtension: "jpg")
        XCTAssertEqual(second.lastPathComponent, "photo_compressed_1.jpg")

        XCTAssertEqual(ActionRingOutputNaming.savingsSummary(originalBytes: 1000, outputBytes: 400), "60% smaller")
        XCTAssertNil(ActionRingOutputNaming.savingsSummary(originalBytes: 1000, outputBytes: 1200))
    }

    // MARK: - Folder Organize & Undo

    func testFolderOrganizeAndUndoRestoresLayout() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-organize-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let f1 = tmpDir.appendingPathComponent("note.txt")
        let f2 = tmpDir.appendingPathComponent("pic.png")
        let f3 = tmpDir.appendingPathComponent("pack.zip")
        try "hello".write(to: f1, atomically: true, encoding: .utf8)
        try Data([0x89, 0x50]).write(to: f2)
        try Data([0x50, 0x4B]).write(to: f3)

        let res = ActionRingExecutor.shared.executePlugin(id: "luma.folder.organize", urls: [tmpDir], revealInFinder: false)
        XCTAssertTrue(res.succeeded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpDir.appendingPathComponent("Documents/note.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpDir.appendingPathComponent("Images/pic.png").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpDir.appendingPathComponent("Archives/pack.zip").path))

        let record = try XCTUnwrap(res.undoRecord)
        XCTAssertTrue(ActionRingExecutor.shared.undo(record))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f1.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f2.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f3.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmpDir.appendingPathComponent("Documents").path))
    }

    // MARK: - App Uninstall & Undo (Temp .app Bundle)

    func testAppUninstallClassificationAndUndo() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-app-\(UUID().uuidString)", isDirectory: true)
        let appURL = tmpDir.appendingPathComponent("DummySample.app", isDirectory: true)
        let contentsDir = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contentsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
            <key>CFBundleIdentifier</key><string>com.modiv.test.dummysample</string>
            <key>CFBundleName</key><string>DummySample</string>
        </dict></plist>
        """
        try plist.write(to: contentsDir.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)

        XCTAssertEqual(ActionRingLogic.classify(appURL), .app)
        let ctx = ActionRingLogic.resolveContext(urls: [appURL])
        XCTAssertEqual(ctx.dominantKind, .app)
        XCTAssertEqual(ctx.plugins.first?.id, "luma.app.uninstall")

        let res = ActionRingExecutor.shared.executePlugin(id: "luma.app.uninstall", urls: [appURL], revealInFinder: false)
        XCTAssertTrue(res.succeeded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: appURL.path))

        let record = try XCTUnwrap(res.undoRecord)
        XCTAssertTrue(ActionRingExecutor.shared.undo(record))
        XCTAssertTrue(FileManager.default.fileExists(atPath: appURL.path))
    }

    // MARK: - Files & PDF & Image Execution + Undo

    func testFileDuplicateConvertPDFAndInfo() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let txt = tmpDir.appendingPathComponent("readme.txt")
        try "Modiv Action Ring Plugin Test".write(to: txt, atomically: true, encoding: .utf8)

        // Duplicate + Undo
        let dupRes = ActionRingExecutor.shared.executePlugin(id: "luma.file.duplicate", urls: [txt], revealInFinder: false)
        XCTAssertTrue(dupRes.succeeded)
        let dupURL = try XCTUnwrap(dupRes.outputURLs.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dupURL.path))
        XCTAssertTrue(ActionRingExecutor.shared.undo(try XCTUnwrap(dupRes.undoRecord)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dupURL.path))

        // Convert to PDF + Undo
        let pdfRes = ActionRingExecutor.shared.executePlugin(id: "luma.file.convert_pdf", urls: [txt], revealInFinder: false)
        XCTAssertTrue(pdfRes.succeeded)
        let pdfURL = try XCTUnwrap(pdfRes.outputURLs.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pdfURL.path))
        XCTAssertEqual(PDFDocument(url: pdfURL)?.pageCount, 1)
        XCTAssertTrue(ActionRingExecutor.shared.undo(try XCTUnwrap(pdfRes.undoRecord)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pdfURL.path))

        // File Info
        let infoRes = ActionRingExecutor.shared.executePlugin(id: "luma.file.file_info", urls: [txt], revealInFinder: false)
        XCTAssertTrue(infoRes.succeeded)
        XCTAssertTrue(infoRes.detail?.contains("readme.txt") == true)
    }

    func testImagePluginsPreserveOriginalAndUndo() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-img-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let imgURL = tmpDir.appendingPathComponent("sample.png")
        try makeSamplePNG(at: imgURL, width: 120, height: 80)

        for pluginID in ["luma.photo.convert_jpg", "luma.photo.half_size", "luma.photo.rotate_right", "luma.photo.strip_metadata"] {
            let res = ActionRingExecutor.shared.executePlugin(id: pluginID, urls: [imgURL], revealInFinder: false)
            XCTAssertTrue(res.succeeded, "\(pluginID) failed: \(res.summary)")
            let outURL = try XCTUnwrap(res.outputURLs.first)
            XCTAssertTrue(FileManager.default.fileExists(atPath: outURL.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: imgURL.path), "Original preserved for \(pluginID)")
            XCTAssertGreaterThan(ActionRingOutputNaming.fileSizeBytes(at: outURL), 0)
            let record = try XCTUnwrap(res.undoRecord)
            XCTAssertTrue(ActionRingExecutor.shared.undo(record))
            XCTAssertFalse(FileManager.default.fileExists(atPath: outURL.path))
        }
    }

    func testPDFPluginsMergeSplitRotateAndUndo() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-pdf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let pdf1 = tmpDir.appendingPathComponent("a.pdf")
        let pdf2 = tmpDir.appendingPathComponent("b.pdf")
        try makeSamplePDF(at: pdf1, pages: 2)
        try makeSamplePDF(at: pdf2, pages: 1)

        let mergeRes = ActionRingExecutor.shared.executePlugin(id: "luma.pdf.merge", urls: [pdf1, pdf2], revealInFinder: false)
        XCTAssertTrue(mergeRes.succeeded)
        let mergedURL = try XCTUnwrap(mergeRes.outputURLs.first)
        XCTAssertEqual(PDFDocument(url: mergedURL)?.pageCount, 3)

        let splitRes = ActionRingExecutor.shared.executePlugin(id: "luma.pdf.split", urls: [pdf1], revealInFinder: false)
        XCTAssertTrue(splitRes.succeeded)
        XCTAssertEqual(splitRes.outputURLs.count, 2)
        XCTAssertTrue(ActionRingExecutor.shared.undo(try XCTUnwrap(splitRes.undoRecord)))

        let rotRes = ActionRingExecutor.shared.executePlugin(id: "luma.pdf.rotate_pages", urls: [pdf1], revealInFinder: false)
        XCTAssertTrue(rotRes.succeeded)
        let rotURL = try XCTUnwrap(rotRes.outputURLs.first)
        XCTAssertEqual(PDFDocument(url: rotURL)?.page(at: 0)?.rotation, 90)
        XCTAssertTrue(ActionRingExecutor.shared.undo(try XCTUnwrap(rotRes.undoRecord)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: rotURL.path))
    }

    // MARK: - Helpers

    private func makeSamplePNG(at url: URL, width: Int, height: Int) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw NSError(domain: "test", code: 1) }
        ctx.setFillColor(CGColor(red: 0.2, green: 0.45, blue: 0.85, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let img = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "test", code: 2)
        }
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func makeSamplePDF(at url: URL, pages: Int) throws {
        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw NSError(domain: "test", code: 3)
        }
        for _ in 0..<pages {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1))
            ctx.fill(CGRect(x: 40, y: 40, width: 120, height: 24))
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }
}
