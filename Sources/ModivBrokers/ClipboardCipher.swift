import CModivRuntime
import CryptoKit
import Darwin
import Foundation
import Security
import SQLite3

public enum ClipboardCipher {
    enum Failure: Error { case unavailable, invalidDatabase, invalidMedia }
    public static let service = ModivIdentity.pluginServicePrefix() + "modiv.clipboard"
    private static let marker = Data("MDC1".utf8)

    static func installationKey(create: Bool) throws -> Data {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: "storage-v1"
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, data.count == 32 { return data }
        guard status == errSecItemNotFound, create else { throw Failure.unavailable }
        let data = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let added = SecItemAdd(add as CFDictionary, nil)
        if added == errSecDuplicateItem { return try installationKey(create: false) }
        guard added == errSecSuccess else { throw Failure.unavailable }
        return data
    }

    static func seal(_ bytes: Data, key: Data) throws -> Data {
        guard let sealed = try AES.GCM.seal(bytes, using: SymmetricKey(data: key)).combined else {
            throw Failure.invalidMedia
        }
        return marker + sealed
    }

    static func read(_ url: URL, key: Data) throws -> Data {
        let bytes = try Data(contentsOf: url)
        guard bytes.starts(with: marker) else { throw Failure.invalidMedia }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: bytes.dropFirst(marker.count)), using: SymmetricKey(data: key))
    }

    private static func convertMedia(_ directories: [URL], old: Data?, new: Data) throws {
        let fm = FileManager.default
        for dir in directories where fm.fileExists(atPath: dir.path) {
            guard try dir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { throw Failure.invalidMedia }
            for url in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink == false else { throw Failure.invalidMedia }
                let original = try Data(contentsOf: url)
                if old == nil && original.starts(with: marker) {
                    _ = try read(url, key: new)
                    continue
                }
                let bytes = try old.map { try read(url, key: $0) } ?? original
                try seal(bytes, key: new).write(to: url, options: .atomic)
                guard try read(url, key: new) == bytes else { throw Failure.invalidMedia }
            }
        }
    }

    private static func sql(_ db: OpaquePointer, _ command: String) throws {
        guard sqlite3_exec(db, command, nil, nil, nil) == SQLITE_OK else { throw Failure.invalidDatabase }
    }

    private static func scalar(_ db: OpaquePointer, _ command: String) throws -> String {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, command, -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW, let value = sqlite3_column_text(stmt, 0) else { throw Failure.invalidDatabase }
        return String(cString: value)
    }

    static func connect(_ url: URL, key: Data?) throws -> OpaquePointer {
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let db = handle else {
            sqlite3_close(handle)
            throw Failure.invalidDatabase
        }
        do {
            if let key {
                guard key.count == 32, key.withUnsafeBytes({ sqlite3_key(UnsafeMutableRawPointer(db), $0.baseAddress, 32) }) == SQLITE_OK,
                      try !scalar(db, "PRAGMA cipher_version").isEmpty else { throw Failure.unavailable }
            }
            try sql(db, "PRAGMA temp_store=MEMORY; SELECT count(*) FROM sqlite_master;")
            return db
        } catch {
            sqlite3_close(db)
            throw error
        }
    }

    static func isLegacyDatabase(_ url: URL) throws -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try file.read(upToCount: 16) == Data("SQLite format 3\0".utf8)
    }

    /// Check the retained source too. Enumerating only the destination would
    /// silently accept a missing file or an entire missing media directory.
    private static func verifyEncryptedMedia(in root: URL, original: URL, key: Data) throws {
        let fm = FileManager.default
        func files(in directory: URL) throws -> Set<String> {
            var info = stat()
            guard lstat(directory.path, &info) == 0 else {
                if errno == ENOENT { return [] }
                throw Failure.invalidMedia
            }
            guard info.st_mode & S_IFMT == S_IFDIR else { throw Failure.invalidMedia }
            return Set(try fm.contentsOfDirectory(atPath: directory.path))
        }
        for path in ["data/images", "cache/thumbs"] {
            let directory = root.appendingPathComponent(path)
            let source = original.appendingPathComponent(path)
            let expected = try files(in: source)
            let actual = try files(in: directory)
            // Cleanup may already have removed part of the original after verification.
            guard expected.isSubset(of: actual) else { throw Failure.invalidMedia }
            for name in actual {
                let file = directory.appendingPathComponent(name)
                let properties = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard properties.isRegularFile == true, properties.isSymbolicLink == false else { throw Failure.invalidMedia }
                let converted = try read(file, key: key)
                if expected.contains(name) {
                    let prior = source.appendingPathComponent(name)
                    let info = try prior.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard info.isRegularFile == true, info.isSymbolicLink == false else { throw Failure.invalidMedia }
                    let bytes = try Data(contentsOf: prior)
                    let plain = bytes.starts(with: marker) ? try read(prior, key: key) : bytes
                    guard converted == plain else { throw Failure.invalidMedia }
                }
            }
        }
    }

    /// The database is exported through SQLite so committed WAL frames are
    /// included. Copying SQLite files directly can produce inconsistent snapshots.
    private static func stageVaultFiles(from root: URL, to candidate: URL) throws {
        let fm = FileManager.default
        let stagedData = candidate.appendingPathComponent("data", isDirectory: true)
        try fm.createDirectory(at: stagedData, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let databaseFiles = ["clipboard.sqlite", "clipboard.sqlite-wal", "clipboard.sqlite-shm", "clipboard.sqlite-journal"]
        for child in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            if child.lastPathComponent == "data" {
                for file in try fm.contentsOfDirectory(at: child, includingPropertiesForKeys: nil)
                    where !databaseFiles.contains(file.lastPathComponent) {
                    try fm.copyItem(at: file, to: stagedData.appendingPathComponent(file.lastPathComponent))
                }
            } else {
                try fm.copyItem(at: child, to: candidate.appendingPathComponent(child.lastPathComponent))
            }
        }
    }

    /// The complete vault is exchanged in one filesystem operation. Before the
    /// exchange the live vault is untouched. Afterwards the original is kept
    /// under the transaction directory until the encrypted copy is verified.
    static func open(_ url: URL, cache: URL, provider: (Bool) throws -> Data,
                     allowCreationAndMigration: Bool = true,
                     migrationHook: ((MigrationPhase) throws -> Void)? = nil) throws -> (OpaquePointer, Data) {
        let fm = FileManager.default
        let data = url.deletingLastPathComponent().standardizedFileURL
        let root = data.deletingLastPathComponent().standardizedFileURL
        let cache = cache.standardizedFileURL
        guard cache.deletingLastPathComponent() == root, data.lastPathComponent == "data",
              cache.lastPathComponent == "cache", url.lastPathComponent == "clipboard.sqlite" else {
            // Custom storage layouts may open encrypted or new databases. Only
            // the owned, standard vault layout supports whole-directory exchange.
            guard try !isLegacyDatabase(url) else { throw Failure.unavailable }
            let exists = fm.fileExists(atPath: url.path)
            guard exists || allowCreationAndMigration else { throw Failure.unavailable }
            let key = try provider(!exists)
            return (try connect(url, key: key), key)
        }
        for path in [root, data, cache, url] where fm.fileExists(atPath: path.path) {
            guard try path.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
                throw Failure.invalidMedia
            }
        }
        let parent = root.deletingLastPathComponent()
        let transaction = parent.appendingPathComponent(".clipboard-migration-\(root.lastPathComponent)", isDirectory: true)
        let candidate = transaction.appendingPathComponent("candidate", isDirectory: true)
        let lockPath = parent.appendingPathComponent(".clipboard-migration.lock")
        guard let lease = ProcessLease(lockPath, wait: true) else { throw Failure.unavailable }
        defer { withExtendedLifetime(lease) {} }
        let exists = fm.fileExists(atPath: url.path)
        // Never replace a key when a transaction exists but the live database is absent.
        guard exists || !fm.fileExists(atPath: transaction.path) else { throw Failure.unavailable }
        let legacy = try isLegacyDatabase(url)
        // Recheck under the migration lease. Paused maintenance may open an
        // encrypted store, but must never convert an older installation.
        guard allowCreationAndMigration || (exists && !legacy) else { throw Failure.unavailable }
        let key = try provider(!exists || legacy)
        guard key.count == 32 else { throw Failure.unavailable }

        if fm.fileExists(atPath: transaction.path) {
            if !legacy && fm.fileExists(atPath: candidate.path) {
                // A crash may have followed the exchange. Keep the old vault
                // until the new database and every converted media file open.
                let check = try connect(url, key: key)
                do {
                    defer { sqlite3_close(check) }
                    guard try scalar(check, "PRAGMA integrity_check") == "ok" else { throw Failure.invalidDatabase }
                }
                try verifyEncryptedMedia(in: root, original: candidate, key: key)
            }
            try fm.removeItem(at: transaction)
        }
        guard legacy else { return (try connect(url, key: key), key) }

        try fm.createDirectory(at: transaction, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var exchanged = false
        defer { if !exchanged { try? fm.removeItem(at: transaction) } }
        do {
            // A legacy writer may not know about the migration lease. Reserve
            // its database before copying anything and hold it through the swap.
            let reservation = try connect(url, key: nil)
            defer { sqlite3_close(reservation) }
            try sql(reservation, "BEGIN IMMEDIATE")
            try migrationHook?(.beforeCopy)
            try stageVaultFiles(from: root, to: candidate)
            let stagedDatabase = candidate.appendingPathComponent("data/clipboard.sqlite")
            let reader = try connect(url, key: nil)
            do {
                defer { sqlite3_close(reader) }
                let path = stagedDatabase.path.replacingOccurrences(of: "'", with: "''")
                let hex = key.map { String(format: "%02x", $0) }.joined()
                try sql(reader, "ATTACH DATABASE '\(path)' AS sealed KEY X'\(hex)'; SELECT sqlcipher_export('sealed'); DETACH DATABASE sealed;")
                let check = try connect(stagedDatabase, key: key)
                defer { sqlite3_close(check) }
                guard try scalar(check, "PRAGMA integrity_check") == "ok",
                      try scalar(check, "SELECT count(*) FROM clip_items") == scalar(reader, "SELECT count(*) FROM clip_items") else {
                    throw Failure.invalidDatabase
                }
            }
            try migrationHook?(.beforeMedia)
            try convertMedia([candidate.appendingPathComponent("data/images"),
                              candidate.appendingPathComponent("cache/thumbs")], old: nil, new: key)
            try migrationHook?(.beforeExchange)
            guard renameatx_np(AT_FDCWD, root.path, AT_FDCWD, candidate.path, UInt32(RENAME_SWAP)) == 0 else {
                throw Failure.unavailable
            }
            exchanged = true
        }
        try migrationHook?(.afterExchange)
        let result = try connect(url, key: key)
        do {
            guard try scalar(result, "PRAGMA integrity_check") == "ok" else { throw Failure.invalidDatabase }
            try verifyEncryptedMedia(in: root, original: candidate, key: key)
            try fm.removeItem(at: transaction)
            return (result, key)
        } catch {
            sqlite3_close(result)
            throw error
        }
    }

    enum MigrationPhase { case beforeCopy, beforeMedia, beforeExchange, afterExchange }

    // Only operate on an isolated copy inside the password-protected archive workflow.
    public static func rekeySnapshot(vault: URL, secret: String, exporting: Bool) throws {
        try rekeySnapshot(vault: vault, secret: secret, exporting: exporting,
                          keyProvider: { create in try installationKey(create: create) })
    }

    // Injection permits isolated fixtures to exercise the production rekey path without a user Keychain.
    static func rekeySnapshot(vault: URL, secret: String, exporting: Bool,
                              keyProvider: (Bool) throws -> Data) throws {
        let file = vault.appendingPathComponent("data/clipboard.sqlite")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let local = try keyProvider(!exporting)
        guard local.count == 32 else { throw Failure.unavailable }
        let portable = Data(SHA256.hash(data: Data(("modiv-archive-v1/" + secret).utf8)))
        let (old, new) = exporting ? (local, portable) : (portable, local)
        let db = try connect(file, key: old)
        do {
            defer { sqlite3_close(db) }
            guard try scalar(db, "PRAGMA journal_mode=DELETE") == "delete",
                  new.withUnsafeBytes({ sqlite3_rekey(UnsafeMutableRawPointer(db), $0.baseAddress, 32) }) == SQLITE_OK else {
                throw Failure.invalidDatabase
            }
        }
        let verified = try connect(file, key: new)
        defer { sqlite3_close(verified) }
        guard try scalar(verified, "PRAGMA integrity_check") == "ok" else { throw Failure.invalidDatabase }
        try convertMedia([vault.appendingPathComponent("data/images"), vault.appendingPathComponent("cache/thumbs")],
                         old: old, new: new)
    }
}
