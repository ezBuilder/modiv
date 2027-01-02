import CoreGraphics
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class ActionRingLogicTests: XCTestCase {
    func testClassifyFileKinds() {
        XCTAssertEqual(ActionRingLogic.classify(url: URL(fileURLWithPath: "/tmp/a.png")), .image)
        XCTAssertEqual(ActionRingLogic.classify(url: URL(fileURLWithPath: "/tmp/a.HEIC")), .image)
        XCTAssertEqual(ActionRingLogic.classify(url: URL(fileURLWithPath: "/tmp/doc.pdf")), .pdf)
        XCTAssertEqual(ActionRingLogic.classify(url: URL(fileURLWithPath: "/tmp/clip.mov")), .video)
        XCTAssertEqual(ActionRingLogic.classify(url: URL(fileURLWithPath: "/tmp/song.flac")), .audio)
        XCTAssertEqual(ActionRingLogic.classify(url: URL(fileURLWithPath: "/tmp/pack.zip")), .archive)
        XCTAssertEqual(ActionRingLogic.classify(url: URL(fileURLWithPath: "/Applications/Sample.app"), isDirectoryOverride: true), .app)
        XCTAssertEqual(ActionRingLogic.classify(url: URL(fileURLWithPath: "/tmp/folder"), isDirectoryOverride: true), .folder)
        XCTAssertEqual(ActionRingLogic.classify(url: URL(fileURLWithPath: "/tmp/notes.txt")), .generic)
    }

    func testResolveContextPluginsForImages() {
        let ctx = ActionRingLogic.resolveContext(urls: [URL(fileURLWithPath: "/tmp/photo.png")])
        XCTAssertEqual(ctx.dominantKind, .image)
        XCTAssertEqual(ctx.plugins.count, 8)
        let ids = Set(ctx.plugins.map(\.id))
        XCTAssertTrue(ids.contains("luma.photo.convert_jpg"))
        XCTAssertTrue(ids.contains("luma.photo.convert_heic"))
        XCTAssertTrue(ids.contains("luma.photo.compress"))
        XCTAssertTrue(ids.contains("luma.photo.remove_bg"))
        XCTAssertTrue(ids.contains("luma.photo.half_size"))
        XCTAssertTrue(ids.contains("luma.photo.rotate_right"))
        XCTAssertTrue(ids.contains("luma.photo.strip_metadata"))
        XCTAssertTrue(ids.contains("luma.photo.share_safely"))
    }

    func testResolveContextPluginsForSingleVsMultiplePDFs() {
        let single = ActionRingLogic.resolveContext(urls: [URL(fileURLWithPath: "/tmp/one.pdf")])
        XCTAssertEqual(single.dominantKind, .pdf)
        let singleIDs = Set(single.plugins.map(\.id))
        XCTAssertTrue(singleIDs.contains("luma.pdf.compress"))
        XCTAssertTrue(singleIDs.contains("luma.pdf.split"))
        XCTAssertTrue(singleIDs.contains("modiv.pdf.watermark"))
        XCTAssertFalse(singleIDs.contains("luma.pdf.merge"))

        let multi = ActionRingLogic.resolveContext(urls: [
            URL(fileURLWithPath: "/tmp/one.pdf"),
            URL(fileURLWithPath: "/tmp/two.pdf")
        ])
        XCTAssertEqual(multi.dominantKind, .pdf)
        XCTAssertTrue(multi.plugins.map(\.id).contains("luma.pdf.merge"))
    }

    func testResolveContextPluginsWhenEmptyReturnsStarterRing() {
        let ctx = ActionRingLogic.resolveContext(urls: [])
        XCTAssertEqual(ctx.dominantKind, .none)
        XCTAssertEqual(ctx.plugins.count, 8)
        let ids = Set(ctx.plugins.map(\.id))
        XCTAssertTrue(ids.contains("luma.starter.screenshot"))
        XCTAssertTrue(ids.contains("luma.starter.clipboard"))
        XCTAssertTrue(ids.contains("luma.starter.keep_awake"))
        XCTAssertTrue(ids.contains("luma.starter.dark_mode"))
        XCTAssertTrue(ids.contains("luma.starter.mute"))
        XCTAssertTrue(ids.contains("luma.starter.pick_color"))
    }

    func testRadialGeometrySelectionAndDeadzone() {
        // Inside deadzone -> nil
        XCTAssertNil(ActionRingGeometry.selectedIndex(offset: CGVector(dx: 5, dy: -5), itemCount: 6))

        // 12 o'clock (dx=0, dy=-80 in Y-down SwiftUI coordinates) -> index 0
        XCTAssertEqual(ActionRingGeometry.selectedIndex(offset: CGVector(dx: 0, dy: -80), itemCount: 6), 0)

        // 3 o'clock (dx=80, dy=0) -> between 2 o'clock (idx 1, 60°) and 4 o'clock (idx 2, 120°); 90° -> idx 2 (or 1 at boundary)
        let rightIdx = ActionRingGeometry.selectedIndex(offset: CGVector(dx: 80, dy: -40), itemCount: 6)
        XCTAssertEqual(rightIdx, 1)

        // 6 o'clock (dx=0, dy=80) -> index 3
        XCTAssertEqual(ActionRingGeometry.selectedIndex(offset: CGVector(dx: 0, dy: 80), itemCount: 6), 3)

        // 10 o'clock (dx=-80, dy=-40) -> index 5
        XCTAssertEqual(ActionRingGeometry.selectedIndex(offset: CGVector(dx: -80, dy: -40), itemCount: 6), 5)
    }

    func testPanelOriginClampsInsideVisibleScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 280, height: 280)
        let topLeftClamped = ActionRingGeometry.clampedPanelOrigin(
            centeredAt: CGPoint(x: 10, y: 895),
            panelSize: size,
            visibleFrame: screen
        )
        XCTAssertGreaterThanOrEqual(topLeftClamped.x, screen.minX + 12)
        XCTAssertLessThanOrEqual(topLeftClamped.y + size.height, screen.maxY - 12)
    }

    func testActivationPolicyRespectsAccessibilityTrustAndOverride() {
        XCTAssertFalse(ActionRingActivationPolicy.isOptionDragTriggerEnabled(accessibilityTrusted: false, userPreference: nil))
        XCTAssertFalse(ActionRingActivationPolicy.isOptionDragTriggerEnabled(accessibilityTrusted: false, userPreference: true))
        XCTAssertTrue(ActionRingActivationPolicy.isOptionDragTriggerEnabled(accessibilityTrusted: true, userPreference: nil))
        XCTAssertFalse(ActionRingActivationPolicy.isOptionDragTriggerEnabled(accessibilityTrusted: true, userPreference: false))
    }

    func testCleanArchiveZipExecutionOnTempFile() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-ring-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let sampleFile = tmpDir.appendingPathComponent("hello.txt")
        try "hello modiv ring".write(to: sampleFile, atomically: true, encoding: .utf8)

        let outcome = ActionRingExecutor.shared.executePlugin(id: "luma.file.zip", urls: [sampleFile], revealInFinder: false)
        XCTAssertTrue(outcome.succeeded)
        XCTAssertEqual(outcome.outputURLs.count, 1)
        if let zipURL = outcome.outputURLs.first {
            XCTAssertTrue(FileManager.default.fileExists(atPath: zipURL.path))
            XCTAssertEqual(zipURL.pathExtension.lowercased(), "zip")
            XCTAssertTrue(FileManager.default.fileExists(atPath: sampleFile.path), "Original file must be preserved")
            if let undoRecord = outcome.undoRecord {
                XCTAssertTrue(ActionRingExecutor.shared.undo(undoRecord))
                XCTAssertFalse(FileManager.default.fileExists(atPath: zipURL.path))
            }
        }

        let revealOutcome = ActionRingExecutor.shared.executePlugin(id: "modiv.file.reveal_finder", urls: [sampleFile], revealInFinder: false)
        XCTAssertTrue(revealOutcome.succeeded)
        XCTAssertEqual(revealOutcome.outputURLs, [sampleFile])
    }

    func testEntryTriggerAndPlacementModeDecoupling() {
        XCTAssertEqual(ActionRingEntryTrigger.allCases.count, 5)
        XCTAssertEqual(ActionRingPlacementMode.allCases.count, 2)
        XCTAssertNotEqual(ActionRingPlacementMode.cursorCentered, ActionRingPlacementMode.rememberedOrCursor)
    }

    func testRingAndHubLocalizationCoversAll10Languages() {
        let requiredKeys = [
            "ring.title",
            "ring.tool.convert_heic",
            "ring.tool.merge_pdf",
            "ring.tool.clean_zip",
            "hub.card.question.memory",
            "hub.card.action.quit",
            "hub.deck.hint",
            "hub.pane.hint",
            "menubar.hub.spatial",
            "menubar.hub.ring",
            "menubar.hub.pane",
            "menubar.hub.deck",
            "menubar.hub.quick",
            "menubar.hub.vitals"
        ]
        for lang in ResolvedLanguage.allCases {
            for key in requiredKeys {
                let value = L10n.t(key, lang: lang)
                XCTAssertNotEqual(value, key, "Missing localization for key=\(key) lang=\(lang)")
                XCTAssertFalse(value.isEmpty)
            }
        }
    }
}
