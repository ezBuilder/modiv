import SQLite3
import XCTest
@testable import ModivBrokers

final class ClipboardCipherTests: XCTestCase {
    func testSentinelsAbsentAndUnavailableKeysCannotOverwriteStorage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let data = root.appendingPathComponent("data")
        let cache = root.appendingPathComponent("cache")
        let key = Data(repeating: 31, count: 32)
        let sentinel = "sentinel" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let rich = Data(sentinel.utf8)
        let broker = ClipboardProBroker(keyProvider: { _ in key }, vaultDataURL: data, vaultCacheURL: cache)
        let entry = try XCTUnwrap(broker.ingestText(sentinel, rtfData: rich, htmlData: rich))
        broker.togglePin(entryID: entry.id)
        broker.updateOCRText(entryID: entry.id, ocrText: sentinel)
        let media = data.appendingPathComponent("sample")
        try ClipboardCipher.seal(rich, key: key).write(to: media)
        XCTAssertEqual(try ClipboardCipher.read(media, key: key), rich)
        for case let url as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)! {
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                XCTAssertNil(try Data(contentsOf: url).range(of: rich))
            }
        }
        broker.teardown()
        let locked = ClipboardProBroker(keyProvider: { create in
            XCTAssertFalse(create)
            throw ClipboardCipher.Failure.unavailable
        }, vaultDataURL: data, vaultCacheURL: cache)
        XCTAssertNil(locked.ingestText("no fallback"))
        let wrong = ClipboardProBroker(keyProvider: { _ in Data(repeating: 0, count: 32) }, vaultDataURL: data, vaultCacheURL: cache)
        XCTAssertNil(wrong.ingestText("wrong key"))
        let restored = ClipboardProBroker(keyProvider: { _ in key }, vaultDataURL: data, vaultCacheURL: cache)
        XCTAssertEqual(restored.search(query: sentinel).entries.first?.id, entry.id)
        let item = try XCTUnwrap(restored.entry(byID: entry.id))
        XCTAssertEqual(item.rtfData, rich)
        XCTAssertEqual(item.htmlData, rich)
        XCTAssertTrue(item.isPinned)
        XCTAssertEqual(item.ocrText, sentinel)
    }

    func testPendingMediaDeletionRecoversAfterRestart() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let data = root.appendingPathComponent("data")
        let cache = root.appendingPathComponent("cache")
        let key = Data(repeating: 5, count: 32)
        func make() -> ClipboardProBroker {
            ClipboardProBroker(keyProvider: { _ in key }, vaultDataURL: data, vaultCacheURL: cache)
        }
        let broker = make()
        let item = try XCTUnwrap(broker.ingestText("retention"))
        broker.teardown()
        let file = data.appendingPathComponent("images/stale.png")
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ClipboardCipher.seal(Data("stale".utf8), key: key).write(to: file)
        let db = try ClipboardCipher.connect(data.appendingPathComponent("clipboard.sqlite"), key: key)
        XCTAssertEqual(sqlite3_exec(db, "UPDATE clip_items SET image_rel='images/stale.png'; DELETE FROM clip_items;", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        XCTAssertTrue(fm.fileExists(atPath: file.path))
        let reopened = make()
        XCTAssertNil(reopened.entry(byID: item.id))
        XCTAssertFalse(fm.fileExists(atPath: file.path))
        XCTAssertTrue(reopened.search(query: "retention").entries.isEmpty)
    }
    func testLegacyMigrationFailurePreservesOriginalAndRecoversAfterExchange() throws {
        let fm = FileManager.default
        let parent = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: parent) }
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let key = Data(repeating: 0x41, count: 32)
        let payload = Data("legacy-clipboard-image".utf8)
        let phases: [ClipboardCipher.MigrationPhase] = [.beforeCopy, .beforeMedia, .beforeExchange, .afterExchange]
        for (index, phase) in phases.enumerated() {
            let root = parent.appendingPathComponent("vault-\(index)")
            let data = root.appendingPathComponent("data")
            let cache = root.appendingPathComponent("cache")
            try fm.createDirectory(at: data.appendingPathComponent("images"), withIntermediateDirectories: true)
            try fm.createDirectory(at: cache.appendingPathComponent("thumbs"), withIntermediateDirectories: true)
            let database = data.appendingPathComponent("clipboard.sqlite")
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(database.path, &db), SQLITE_OK)
            XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE clip_items(id TEXT PRIMARY KEY, text TEXT); INSERT INTO clip_items VALUES('fixture','legacy-value');", nil, nil, nil), SQLITE_OK)
            sqlite3_close(db)
            try payload.write(to: data.appendingPathComponent("images/image.png"))
            try payload.write(to: cache.appendingPathComponent("thumbs/thumb.jpg"))
            let originalDatabase = try Data(contentsOf: database)
            XCTAssertThrowsError(try ClipboardCipher.open(database, cache: cache, provider: { _ in key }, migrationHook: { current in
                if current == phase { throw ClipboardCipher.Failure.unavailable }
            }))
            let transaction = parent.appendingPathComponent(".clipboard-migration-\(root.lastPathComponent)")
            let source = phase == .afterExchange ? transaction.appendingPathComponent("candidate") : root
            XCTAssertEqual(try Data(contentsOf: source.appendingPathComponent("data/clipboard.sqlite")), originalDatabase)
            XCTAssertEqual(try Data(contentsOf: source.appendingPathComponent("data/images/image.png")), payload)
            XCTAssertEqual(try Data(contentsOf: source.appendingPathComponent("cache/thumbs/thumb.jpg")), payload)
            if phase == .afterExchange { XCTAssertTrue(fm.fileExists(atPath: transaction.path)) }
            let (opened, _) = try ClipboardCipher.open(database, cache: cache, provider: { _ in key })
            sqlite3_close(opened)
            XCTAssertFalse(fm.fileExists(atPath: transaction.path))
            XCTAssertEqual(try ClipboardCipher.read(data.appendingPathComponent("images/image.png"), key: key), payload)
            XCTAssertEqual(try ClipboardCipher.read(cache.appendingPathComponent("thumbs/thumb.jpg"), key: key), payload)
        }
    }

    func testLegacyMigrationKeepsSourceWhenKeyIsUnavailable() throws {
        let fm = FileManager.default
        let parent = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: parent) }
        let root = parent.appendingPathComponent("vault")
        let data = root.appendingPathComponent("data")
        let cache = root.appendingPathComponent("cache")
        try fm.createDirectory(at: data, withIntermediateDirectories: true)
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        let database = data.appendingPathComponent("clipboard.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE clip_items(id TEXT);", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let original = try Data(contentsOf: database)
        XCTAssertThrowsError(try ClipboardCipher.open(database, cache: cache, provider: { _ in throw ClipboardCipher.Failure.unavailable }))
        XCTAssertEqual(try Data(contentsOf: database), original)
    }

    func testLegacyMigrationRefusesActiveWriterAndPreservesLaterCommit() throws {
        let fm = FileManager.default
        let parent = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: parent) }
        let root = parent.appendingPathComponent("vault")
        let data = root.appendingPathComponent("data")
        let cache = root.appendingPathComponent("cache")
        try fm.createDirectory(at: data, withIntermediateDirectories: true)
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        let database = data.appendingPathComponent("clipboard.sqlite")
        var writer: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &writer), SQLITE_OK)
        let handle = try XCTUnwrap(writer)
        defer { if let writer { sqlite3_close(writer) } }
        XCTAssertEqual(sqlite3_exec(handle, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE clip_items(id TEXT PRIMARY KEY, text TEXT, image_rel TEXT, thumb_rel TEXT);
            INSERT INTO clip_items(id,text) VALUES('before','before');
            BEGIN IMMEDIATE;
            INSERT INTO clip_items(id,text) VALUES('during','during');
            """, nil, nil, nil), SQLITE_OK)

        let key = Data(repeating: 0x41, count: 32)
        var unexpectedHandle: OpaquePointer?
        XCTAssertThrowsError(try {
            let (opened, _) = try ClipboardCipher.open(database, cache: cache, provider: { _ in key })
            unexpectedHandle = opened
        }(), "Migration must refuse to exchange an active SQLite writer's vault")
        if let unexpectedHandle { sqlite3_close(unexpectedHandle) }
        let commit = sqlite3_exec(handle, "COMMIT;", nil, nil, nil)
        XCTAssertEqual(commit, SQLITE_OK, "The original writer must remain usable")
        guard commit == SQLITE_OK else { return }
        XCTAssertEqual(sqlite3_close(handle), SQLITE_OK)
        writer = nil

        let (migrated, _) = try ClipboardCipher.open(database, cache: cache, provider: { _ in key })
        defer { sqlite3_close(migrated) }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        XCTAssertEqual(sqlite3_prepare_v2(migrated, "SELECT count(*) FROM clip_items WHERE id IN ('before', 'during');", -1, &stmt, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        XCTAssertEqual(sqlite3_column_int(stmt, 0), 2)
    }

    func testMissingReferencedMediaAfterExchangePreservesLegacySource() throws {
        let fm = FileManager.default
        let parent = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: parent) }
        let root = parent.appendingPathComponent("vault")
        let data = root.appendingPathComponent("data")
        let cache = root.appendingPathComponent("cache")
        try fm.createDirectory(at: data.appendingPathComponent("images"), withIntermediateDirectories: true)
        try fm.createDirectory(at: cache.appendingPathComponent("thumbs"), withIntermediateDirectories: true)
        let database = data.appendingPathComponent("clipboard.sqlite")
        let image = Data("original-image-fixture".utf8)
        let thumbnail = Data("original-thumbnail-fixture".utf8)
        try image.write(to: data.appendingPathComponent("images/fixture.png"))
        try thumbnail.write(to: cache.appendingPathComponent("thumbs/fixture.jpg"))
        var legacy: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &legacy), SQLITE_OK)
        let handle = try XCTUnwrap(legacy)
        XCTAssertEqual(sqlite3_exec(handle, """
            CREATE TABLE clip_items(id TEXT PRIMARY KEY, text TEXT, image_rel TEXT, thumb_rel TEXT);
            INSERT INTO clip_items VALUES('fixture','image','images/fixture.png','thumbs/fixture.jpg');
            """, nil, nil, nil), SQLITE_OK)
        sqlite3_close(handle)

        let key = Data(repeating: 0x41, count: 32)
        XCTAssertThrowsError(try ClipboardCipher.open(database, cache: cache, provider: { _ in key }, migrationHook: { phase in
            if phase == .afterExchange { throw ClipboardCipher.Failure.unavailable }
        }))
        let candidate = parent.appendingPathComponent(".clipboard-migration-\(root.lastPathComponent)/candidate")
        XCTAssertTrue(fm.fileExists(atPath: candidate.appendingPathComponent("data/clipboard.sqlite").path))
        let encryptedURL = data.appendingPathComponent("images/fixture.png")
        let encrypted = try Data(contentsOf: encryptedURL)
        try fm.removeItem(at: encryptedURL)

        var unexpectedHandle: OpaquePointer?
        XCTAssertThrowsError(try {
            let (opened, _) = try ClipboardCipher.open(database, cache: cache, provider: { _ in key })
            unexpectedHandle = opened
        }(), "A missing referenced encrypted image must reject recovery")
        if let unexpectedHandle { sqlite3_close(unexpectedHandle) }
        XCTAssertTrue(fm.fileExists(atPath: candidate.appendingPathComponent("data/clipboard.sqlite").path))
        XCTAssertEqual(try Data(contentsOf: candidate.appendingPathComponent("data/images/fixture.png")), image)
        XCTAssertEqual(try Data(contentsOf: candidate.appendingPathComponent("cache/thumbs/fixture.jpg")), thumbnail)

        try ClipboardCipher.seal(thumbnail, key: key).write(to: encryptedURL)
        XCTAssertThrowsError(try ClipboardCipher.open(database, cache: cache, provider: { _ in key }))
        XCTAssertTrue(fm.fileExists(atPath: candidate.path))
        try encrypted.write(to: encryptedURL)
        let (recovered, _) = try ClipboardCipher.open(database, cache: cache, provider: { _ in key })
        sqlite3_close(recovered)
        XCTAssertEqual(try ClipboardCipher.read(encryptedURL, key: key), image)
        XCTAssertFalse(fm.fileExists(atPath: candidate.path))
    }
}
