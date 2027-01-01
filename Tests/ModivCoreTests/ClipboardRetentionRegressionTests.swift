import XCTest
import SQLite3
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import ModivBrokers

final class ClipboardRetentionRegressionTests: XCTestCase {
    func testInclusiveExpiryForAllRetentionPeriodsWithoutMonitoring() throws {
        for days in [7, 30, 90, 365] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            var now = Date()
            let broker = ClipboardProBroker(keyProvider: { _ in Data(repeating: 42, count: 32) }, vaultDataURL: root.appendingPathComponent("data"),
                                            vaultCacheURL: root.appendingPathComponent("cache"),
                                            now: { now })
            broker.retentionDays = days
            let item = try XCTUnwrap(broker.ingestText("expiry-\(days)"))
            now = item.updatedAt.addingTimeInterval(Double(days) * 86400 - 1)
            XCTAssertEqual(broker.purgeExpired(), 0)
            XCTAssertNotNil(broker.entry(byID: item.id))
            now = item.updatedAt.addingTimeInterval(Double(days) * 86400)
            XCTAssertEqual(broker.purgeExpired(), 1)
            XCTAssertNil(broker.entry(byID: item.id))
            XCTAssertTrue(broker.search(query: "expiry-\(days)").entries.isEmpty)
        }
    }

    func testPinnedItemExpiresWhenUnpinned() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var now = Date()
        let broker = ClipboardProBroker(keyProvider: { _ in Data(repeating: 42, count: 32) }, vaultDataURL: root.appendingPathComponent("data"),
                                        vaultCacheURL: root.appendingPathComponent("cache"),
                                        now: { now })
        let item = try XCTUnwrap(broker.ingestText("pinned-expiry"))
        broker.togglePin(entryID: item.id)
        now = item.updatedAt.addingTimeInterval(31 * 86400)
        XCTAssertEqual(broker.purgeExpired(), 0)
        XCTAssertNotNil(broker.entry(byID: item.id))
        broker.togglePin(entryID: item.id)
        XCTAssertNil(broker.entry(byID: item.id))
    }
    func testThumbnailFailureDoesNotLeaveAnImageAfterRestart() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let data = root.appendingPathComponent("data")
        let cache = root.appendingPathComponent("cache")
        func open() -> ClipboardProBroker {
            ClipboardProBroker(keyProvider: { _ in Data(repeating: 42, count: 32) },
                               vaultDataURL: data, vaultCacheURL: cache)
        }
        let broker = open()
        let conflict = cache.appendingPathComponent("thumbs")
        try Data([1]).write(to: conflict, options: .withoutOverwriting)
        XCTAssertNil(broker.ingestImage(data: try tinyPNG(red: 1)))
        broker.teardown()
        try fm.removeItem(at: conflict)
        let reopened = open()
        XCTAssertEqual(reopened.totalCount(), 0)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: data.appendingPathComponent("images").path).isEmpty)
        reopened.teardown()
    }

    func testImageInsertionFailureAndInterruptedWritesDoNotDeleteExistingImage() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let dataDir = root.appendingPathComponent("data")
        let cacheDir = root.appendingPathComponent("cache")
        let key = Data(repeating: 42, count: 32)
        func makeBroker() -> ClipboardProBroker {
            ClipboardProBroker(keyProvider: { _ in key }, vaultDataURL: dataDir, vaultCacheURL: cacheDir)
        }
        let broker = makeBroker()
        let firstImage = try tinyPNG(red: 1)
        let existing = try XCTUnwrap(broker.ingestImage(data: firstImage))
        let existingPath = dataDir.appendingPathComponent(try XCTUnwrap(existing.imageRelativePath))
        let existingBytes = try Data(contentsOf: existingPath)
        let db = try ClipboardCipher.connect(dataDir.appendingPathComponent("clipboard.sqlite"), key: key)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TRIGGER reject_image BEFORE INSERT ON clip_items WHEN NEW.kind = 'image' BEGIN SELECT RAISE(ABORT, 'fixture'); END;", nil, nil, nil), SQLITE_OK)
        // The existing entry must not be rewritten even when the same image is captured again.
        XCTAssertEqual(broker.ingestImage(data: firstImage)?.id, existing.id)
        XCTAssertEqual(try Data(contentsOf: existingPath), existingBytes)
        XCTAssertNil(broker.ingestImage(data: try tinyPNG(red: 0)))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dataDir.appendingPathComponent("images").path).count, 1)
        XCTAssertEqual(broker.totalCount(), 1)

        // Simulate termination after cleanup intent and file creation, before the row insert.
        let orphan = "images/" + String(repeating: "a", count: 64) + ".png"
        let orphanPath = dataDir.appendingPathComponent(orphan)
        try Data("orphan fixture".utf8).write(to: orphanPath)
        let legacyOrphan = dataDir.appendingPathComponent("images/" + String(repeating: "b", count: 24) + ".png")
        try Data("legacy orphan".utf8).write(to: legacyOrphan)
        XCTAssertEqual(sqlite3_exec(db, "INSERT INTO media_cleanup(path, thumbnail) VALUES ('\(orphan)', 0);", nil, nil, nil), SQLITE_OK)
        broker.teardown()
        let reopened = makeBroker()
        XCTAssertFalse(fm.fileExists(atPath: orphanPath.path))
        XCTAssertFalse(fm.fileExists(atPath: legacyOrphan.path))
        XCTAssertEqual(try Data(contentsOf: existingPath), existingBytes)
        XCTAssertEqual(reopened.entry(byID: existing.id)?.id, existing.id)
    }

    private func tinyPNG(red: CGFloat) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8,
                                               bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(),
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: red, green: 0, blue: 1 - red, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

}
