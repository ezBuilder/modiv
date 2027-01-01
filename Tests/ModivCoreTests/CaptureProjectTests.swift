import CoreGraphics
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class CaptureProjectTests: XCTestCase {
    private func makeTestImageData(width: Int = 16, height: Int = 16) throws -> Data {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "CaptureProjectTests", code: 1)
        }
        ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.45, blue: 0.9, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx.makeImage(),
              let png = CaptureAnnotationProjectStore.encodePNG(image) else {
            throw NSError(domain: "CaptureProjectTests", code: 2)
        }
        return png
    }

    private func makeSampleElements() -> [CaptureAnnotationItem] {
        [
            CaptureAnnotationItem(
                tool: .arrow,
                start: CGPoint(x: 0.1, y: 0.2),
                end: CGPoint(x: 0.5, y: 0.4),
                colorHex: 0xE11D48,
                strokeWidth: 3.5
            ),
            CaptureAnnotationItem(
                tool: .stepNumber,
                start: CGPoint(x: 0.3, y: 0.3),
                end: CGPoint(x: 0.3, y: 0.3),
                colorHex: 0x0066EE,
                strokeWidth: 3.0,
                stepNumber: 1
            ),
            CaptureAnnotationItem(
                tool: .textCallout,
                start: CGPoint(x: 0.4, y: 0.7),
                end: CGPoint(x: 0.4, y: 0.7),
                colorHex: 0x0F172A,
                strokeWidth: 2.5,
                text: "Verify button"
            ),
            CaptureAnnotationItem(
                tool: .mosaic,
                start: CGPoint(x: 0.6, y: 0.1),
                end: CGPoint(x: 0.9, y: 0.3),
                colorHex: 0x0F172A,
                strokeWidth: 2.0
            )
        ]
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-capture-project-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Round-Trip & Reopen Editing / Undo

    func testSaveAndReopenRoundTripPreservesImageAnnotationsAndFrameSettings() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let png = try makeTestImageData(width: 24, height: 18)
        let items = makeSampleElements()
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

        let project = CaptureAnnotationProject(
            createdAt: fixedDate,
            imageData: png,
            elements: items,
            framePreset: "cobaltOcean",
            paddingAmount: 32,
            cornerRadiusAmount: 16
        )

        let url = dir.appendingPathComponent("sample.\(CaptureAnnotationProject.fileExtension)")
        try CaptureAnnotationProjectStore.save(project, to: url)

        let reopened = try CaptureAnnotationProjectStore.load(from: url)
        XCTAssertEqual(reopened.magic, CaptureAnnotationProject.magicHeader)
        XCTAssertEqual(reopened.formatVersion, CaptureAnnotationProject.currentFormatVersion)
        XCTAssertEqual(reopened.imageData, png)
        XCTAssertEqual(reopened.elements, items)
        XCTAssertEqual(reopened.framePreset, "cobaltOcean")
        XCTAssertEqual(reopened.paddingAmount, 32)
        XCTAssertEqual(reopened.cornerRadiusAmount, 16)

        let decodedImage = reopened.decodedImage()
        XCTAssertNotNil(decodedImage)
        XCTAssertEqual(decodedImage?.width, 24)
        XCTAssertEqual(decodedImage?.height, 18)
    }

    func testReopenedElementsSupportSelectMoveEditAndUndo() throws {
        let png = try makeTestImageData()
        let items = makeSampleElements()
        let project = CaptureAnnotationProject(imageData: png, elements: items)
        let data = try CaptureAnnotationProjectStore.encode(project)
        let reopened = try CaptureAnnotationProjectStore.decode(data: data)

        var engine = CaptureAnnotationEngine()
        engine.load(elements: reopened.elements)
        XCTAssertEqual(engine.elements.count, items.count)
        XCTAssertFalse(engine.canUndo)

        let arrowID = items[0].id
        engine.select(id: arrowID)
        XCTAssertEqual(engine.selectedID, arrowID)

        // Move and undo
        let originalStart = engine.selectedElement!.start
        XCTAssertTrue(engine.beginMoveElement(id: arrowID))
        XCTAssertTrue(engine.updateMoveElement(id: arrowID, dxNormalized: 0.1, dyNormalized: 0.05))
        XCTAssertTrue(engine.endMoveElement())
        XCTAssertEqual(engine.selectedElement!.start.x, originalStart.x + 0.1, accuracy: 0.0001)
        XCTAssertTrue(engine.canUndo)

        XCTAssertTrue(engine.undo())
        XCTAssertEqual(engine.selectedElement!.start.x, originalStart.x, accuracy: 0.0001)
        XCTAssertTrue(engine.canRedo)

        // Edit stroke width and undo
        let updatedStroke = engine.adjustSelectedStroke(delta: 1.0)
        XCTAssertEqual(updatedStroke, 4.5)
        XCTAssertTrue(engine.undo())
        XCTAssertEqual(engine.selectedElement!.strokeWidth, 3.5)

        // Delete and undo
        XCTAssertTrue(engine.deleteSelected())
        XCTAssertEqual(engine.elements.count, items.count - 1)
        XCTAssertTrue(engine.undo())
        XCTAssertEqual(engine.elements.count, items.count)
    }

    // MARK: - Rejection Paths

    func testRejectsCorruptedPayloads() {
        let cases: [Data] = [
            Data(),
            Data("not json at all".utf8),
            Data("{\"magic\":\"modiv.capture.project\"".utf8),
            Data("{\"magic\":\"other.app\",\"formatVersion\":1}".utf8),
            Data("{\"formatVersion\":1}".utf8)
        ]
        for payload in cases {
            XCTAssertThrowsError(try CaptureAnnotationProjectStore.decode(data: payload)) { error in
                XCTAssertEqual(error as? CaptureAnnotationProjectError, .corruptedData)
            }
        }
    }

    func testRejectsUnsupportedFormatVersions() {
        for version in [0, 2, 99] {
            let json = "{\"magic\":\"\(CaptureAnnotationProject.magicHeader)\",\"formatVersion\":\(version)}"
            XCTAssertThrowsError(try CaptureAnnotationProjectStore.decode(data: Data(json.utf8))) { error in
                XCTAssertEqual(error as? CaptureAnnotationProjectError, .unsupportedVersion(version))
            }
        }
    }

    func testRejectsOversizedFileInDecodeAndLoad() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let png = try makeTestImageData()
        let project = CaptureAnnotationProject(imageData: png, elements: makeSampleElements())
        let data = try CaptureAnnotationProjectStore.encode(project)
        let limit = max(16, data.count - 1)

        XCTAssertThrowsError(try CaptureAnnotationProjectStore.decode(data: data, maxFileBytes: limit)) { error in
            XCTAssertEqual(error as? CaptureAnnotationProjectError, .fileTooLarge(bytes: data.count, limit: limit))
        }

        let url = dir.appendingPathComponent("oversized.\(CaptureAnnotationProject.fileExtension)")
        try data.write(to: url)
        XCTAssertThrowsError(try CaptureAnnotationProjectStore.load(from: url, maxFileBytes: limit)) { error in
            XCTAssertEqual(error as? CaptureAnnotationProjectError, .fileTooLarge(bytes: data.count, limit: limit))
        }
    }

    func testRejectsTooManyAnnotations() throws {
        let png = try makeTestImageData()
        let items = makeSampleElements()
        let project = CaptureAnnotationProject(imageData: png, elements: items)

        XCTAssertThrowsError(
            try CaptureAnnotationProjectStore.encode(project, maxAnnotationCount: items.count - 1)
        ) { error in
            XCTAssertEqual(
                error as? CaptureAnnotationProjectError,
                .tooManyAnnotations(count: items.count, limit: items.count - 1)
            )
        }
    }

    func testRejectsInvalidOrEmptyImageData() throws {
        let empty = CaptureAnnotationProject(imageData: Data(), elements: [])
        XCTAssertThrowsError(try CaptureAnnotationProjectStore.encode(empty)) { error in
            XCTAssertEqual(error as? CaptureAnnotationProjectError, .invalidImageData)
        }

        let garbage = CaptureAnnotationProject(imageData: Data("not-a-real-image".utf8), elements: [])
        XCTAssertThrowsError(try CaptureAnnotationProjectStore.encode(garbage)) { error in
            XCTAssertEqual(error as? CaptureAnnotationProjectError, .invalidImageData)
        }
    }

    func testRejectsInvalidAnnotationValues() throws {
        let png = try makeTestImageData()
        let badStroke = CaptureAnnotationItem(
            tool: .arrow,
            start: CGPoint(x: 0.1, y: 0.1),
            end: CGPoint(x: 0.5, y: 0.5),
            colorHex: 0xE11D48,
            strokeWidth: 0
        )
        let project = CaptureAnnotationProject(imageData: png, elements: [badStroke])
        XCTAssertThrowsError(try CaptureAnnotationProjectStore.encode(project)) { error in
            XCTAssertEqual(error as? CaptureAnnotationProjectError, .invalidAnnotationData)
        }

        let badPadding = CaptureAnnotationProject(imageData: png, elements: [], paddingAmount: -8)
        XCTAssertThrowsError(try CaptureAnnotationProjectStore.encode(badPadding)) { error in
            XCTAssertEqual(error as? CaptureAnnotationProjectError, .invalidAnnotationData)
        }
    }

    // MARK: - Original Image Protection & Atomic Save

    func testRefusesToOverwriteOriginalImageFile() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let png = try makeTestImageData()
        let project = CaptureAnnotationProject(imageData: png, elements: [])

        let originalURL = dir.appendingPathComponent("capture.png")
        try png.write(to: originalURL)

        XCTAssertThrowsError(
            try CaptureAnnotationProjectStore.save(project, to: originalURL, originalImageURL: originalURL)
        ) { error in
            XCTAssertEqual(error as? CaptureAnnotationProjectError, .cannotOverwriteImageFile)
        }
        XCTAssertEqual(try Data(contentsOf: originalURL), png)

        let anyPNG = dir.appendingPathComponent("other.jpg")
        XCTAssertThrowsError(try CaptureAnnotationProjectStore.save(project, to: anyPNG)) { error in
            XCTAssertEqual(error as? CaptureAnnotationProjectError, .cannotOverwriteImageFile)
        }

        let sameCustomExt = dir.appendingPathComponent("raw.\(CaptureAnnotationProject.fileExtension)")
        try png.write(to: sameCustomExt)
        XCTAssertThrowsError(
            try CaptureAnnotationProjectStore.save(project, to: sameCustomExt, originalImageURL: sameCustomExt)
        ) { error in
            XCTAssertEqual(error as? CaptureAnnotationProjectError, .cannotOverwriteImageFile)
        }
        XCTAssertEqual(try Data(contentsOf: sameCustomExt), png)
    }

    func testAtomicOverwriteUpdatesCleanlyWithoutTempArtifacts() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let png = try makeTestImageData()
        let url = dir.appendingPathComponent("work.\(CaptureAnnotationProject.fileExtension)")

        let v1 = CaptureAnnotationProject(imageData: png, elements: [])
        try CaptureAnnotationProjectStore.save(v1, to: url)

        let items = makeSampleElements()
        let v2 = CaptureAnnotationProject(imageData: png, elements: items)
        try CaptureAnnotationProjectStore.save(v2, to: url)

        let loaded = try CaptureAnnotationProjectStore.load(from: url)
        XCTAssertEqual(loaded.elements, items)

        let contents = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(contents, ["work.\(CaptureAnnotationProject.fileExtension)"])
    }
}
