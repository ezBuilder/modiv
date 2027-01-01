import Foundation
import XCTest
@testable import ModivBrokers

final class ClipboardPortableBackupTests: XCTestCase {
    func testClipboardSnapshotRekeysForDifferentInstallation() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let original = root.appendingPathComponent("original")
        let data = original.appendingPathComponent("data")
        let cache = original.appendingPathComponent("cache")
        let firstKey = Data(repeating: 0x12, count: 32)
        let secondKey = Data(repeating: 0x34, count: 32)
        let secret = "fixture recovery secret"
        let sentinel = "clipboard-sentinel-\(UUID().uuidString)"
        let broker = ClipboardProBroker(keyProvider: { _ in firstKey }, vaultDataURL: data, vaultCacheURL: cache)
        let captured = try XCTUnwrap(broker.ingestText(sentinel, rtfData: Data(sentinel.utf8), htmlData: Data(sentinel.utf8)))
        broker.togglePin(entryID: captured.id)
        broker.updateOCRText(entryID: captured.id, ocrText: sentinel)
        broker.teardown()
        let mediaDir = data.appendingPathComponent("images")
        try fm.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        let image = mediaDir.appendingPathComponent("fixture.bin")
        try ClipboardCipher.seal(Data(sentinel.utf8), key: firstKey).write(to: image)
        let snapshot = root.appendingPathComponent("snapshot")
        try fm.copyItem(at: original, to: snapshot)
        try ClipboardCipher.rekeySnapshot(vault: snapshot, secret: secret, exporting: true, keyProvider: { create in
            XCTAssertFalse(create)
            return firstKey
        })
        let db = snapshot.appendingPathComponent("data/clipboard.sqlite")
        XCTAssertThrowsError(try ClipboardCipher.connect(db, key: firstKey))
        XCTAssertThrowsError(try ClipboardCipher.rekeySnapshot(vault: snapshot, secret: "wrong", exporting: false, keyProvider: { _ in secondKey }))
        try ClipboardCipher.rekeySnapshot(vault: snapshot, secret: secret, exporting: false, keyProvider: { create in
            XCTAssertTrue(create)
            return secondKey
        })
        XCTAssertEqual(try ClipboardCipher.read(snapshot.appendingPathComponent("data/images/fixture.bin"), key: secondKey), Data(sentinel.utf8))
        let restored = ClipboardProBroker(keyProvider: { _ in secondKey },
            vaultDataURL: snapshot.appendingPathComponent("data"), vaultCacheURL: snapshot.appendingPathComponent("cache"))
        let item = try XCTUnwrap(restored.entry(byID: captured.id))
        XCTAssertEqual(item.text, sentinel)
        XCTAssertEqual(item.rtfData, Data(sentinel.utf8))
        XCTAssertEqual(item.htmlData, Data(sentinel.utf8))
        XCTAssertEqual(item.ocrText, sentinel)
        XCTAssertTrue(item.isPinned)
        XCTAssertEqual(try ClipboardCipher.read(image, key: firstKey), Data(sentinel.utf8))
        let untouched = ClipboardProBroker(keyProvider: { _ in firstKey }, vaultDataURL: data, vaultCacheURL: cache)
        XCTAssertNotNil(untouched.entry(byID: captured.id))
    }
}
