import ModivBrokers
import Foundation
import SQLite3
import Darwin

public enum VaultError: Error, LocalizedError, Sendable {
    case symlinkEscapeBlocked(String)
    case pathEscapeBlocked(String)
    case invalidPluginID(String)
    case sqliteError(String)
    case ioError(String)

    public var errorDescription: String? {
        switch self {
        case .symlinkEscapeBlocked(let path): return "심볼릭 링크 볼트 탈출이 차단되었습니다: \(path)"
        case .pathEscapeBlocked(let path): return "볼트 외부 경로 접근이 차단되었습니다: \(path)"
        case .invalidPluginID(let id): return "유효하지 않은 플러그인 ID입니다: \(id)"
        case .sqliteError(let msg): return "SQLite 가상 KV 오류: \(msg)"
        case .ioError(let msg): return "볼트 입출력 오류: \(msg)"
        }
    }
}

public struct VaultPluginUsage: Sendable, Equatable {
    public let pluginID: String
    public let moduleBytes: UInt64
    public let dataBytes: UInt64
    public let cacheBytes: UInt64
    public let kvRowCount: Int
    public let remainingItemCount: Int?
    public let measurementComplete: Bool

    public var totalBytes: UInt64 { moduleBytes + dataBytes + cacheBytes }

    public init(pluginID: String, moduleBytes: UInt64, dataBytes: UInt64, cacheBytes: UInt64, kvRowCount: Int,
                remainingItemCount: Int? = nil, measurementComplete: Bool = false) {
        self.pluginID = pluginID
        self.moduleBytes = moduleBytes
        self.dataBytes = dataBytes
        self.cacheBytes = cacheBytes
        self.kvRowCount = kvRowCount
        self.remainingItemCount = remainingItemCount
        self.measurementComplete = measurementComplete
    }
}

/// Single Opaque Vault + Virtual SQLite3 KV store (zero plugin plists in ~/Library/Preferences).
public final class VaultStorage: @unchecked Sendable {
    public let rootURL: URL
    public let modulesRootURL: URL
    public let vaultsRootURL: URL
    public let sqliteURL: URL

    private let fm = FileManager.default
    private let lock = NSLock()
    private var db: OpaquePointer?

    /// KV가 기록될 때마다 호출되는 경량 훅(상주 코어 엔진 실시간 IPC 동기화용).
    public var onDidWriteKV: (@Sendable (_ pluginID: String, _ key: String) -> Void)?

    public init(rootURL: URL? = nil) throws {
        let base: URL
        if let rootURL {
            base = rootURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            base = appSupport.appendingPathComponent(ModivIdentity.id, isDirectory: true)
        }
        self.rootURL = base.standardizedFileURL
        self.modulesRootURL = self.rootURL.appendingPathComponent("Modules", isDirectory: true)
        self.vaultsRootURL = self.rootURL.appendingPathComponent("Vaults", isDirectory: true)
        self.sqliteURL = self.rootURL.appendingPathComponent("modiv_config.sqlite", isDirectory: false)

        try fm.createDirectory(at: self.rootURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: self.modulesRootURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: self.vaultsRootURL, withIntermediateDirectories: true)
        try openSQLite()
    }

    deinit {
        closeSQLite()
    }

    // MARK: - Path Validation & Symlink Escape Prevention

    public func validatePluginID(_ pluginID: String) throws {
        let pattern = #"^[a-z0-9]+(\.[a-z0-9_-]+)+$"#
        guard pluginID.range(of: pattern, options: .regularExpression) != nil else {
            throw VaultError.invalidPluginID(pluginID)
        }
    }

    public func moduleDirectory(pluginID: String, sha256: String) throws -> URL {
        try validatePluginID(pluginID)
        let safeHash = sha256.isEmpty ? "local" : String(sha256.prefix(16))
        return modulesRootURL.appendingPathComponent("\(pluginID)@\(safeHash)", isDirectory: true)
    }

    public func allModuleDirectories(for pluginID: String) throws -> [URL] {
        try validatePluginID(pluginID)
        let prefix = "\(pluginID)@"
        let entries = try fm.contentsOfDirectory(at: modulesRootURL, includingPropertiesForKeys: nil)
        return entries.filter { $0.lastPathComponent.hasPrefix(prefix) }
    }

    public func vaultDirectory(for pluginID: String) throws -> URL {
        try validatePluginID(pluginID)
        return vaultsRootURL.appendingPathComponent(pluginID, isDirectory: true)
    }

    public func ensurePluginVault(pluginID: String) throws -> (data: URL, cache: URL) {
        let vault = try vaultDirectory(for: pluginID)
        let dataDir = vault.appendingPathComponent("data", isDirectory: true)
        let cacheDir = vault.appendingPathComponent("cache", isDirectory: true)
        try fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        return (dataDir, cacheDir)
    }

    /// Resolves a relative path inside `Vaults/<pluginID>/<bucket>` and blocks traversal or symlink escapes.
    public func safeVaultFileURL(pluginID: String, bucket: String = "data", relativePath: String) throws -> URL {
        guard bucket == "data" || bucket == "cache" else {
            throw VaultError.pathEscapeBlocked(bucket)
        }
        let dirs = try ensurePluginVault(pluginID: pluginID)
        let baseDir = (bucket == "data" ? dirs.data : dirs.cache).resolvingSymlinksInPath().standardizedFileURL
        let candidate = baseDir.appendingPathComponent(relativePath).standardizedFileURL

        let basePath = baseDir.path.hasSuffix("/") ? baseDir.path : baseDir.path + "/"
        guard candidate.path == baseDir.path || candidate.path.hasPrefix(basePath) else {
            throw VaultError.pathEscapeBlocked(relativePath)
        }

        // Check every existing path component along the way for symlinks escaping baseDir
        var cursor = baseDir
        let relComponents = candidate.path.dropFirst(baseDir.path.count).split(separator: "/").map(String.init)
        for comp in relComponents {
            cursor = cursor.appendingPathComponent(comp)
            if fm.fileExists(atPath: cursor.path) {
                let attrs = try? fm.attributesOfItem(atPath: cursor.path)
                if let fileType = attrs?[.type] as? FileAttributeType, fileType == .typeSymbolicLink {
                    let resolved = cursor.resolvingSymlinksInPath().standardizedFileURL
                    if resolved.path != baseDir.path && !resolved.path.hasPrefix(basePath) {
                        throw VaultError.symlinkEscapeBlocked(relativePath)
                    }
                }
            }
        }
        let finalResolved = candidate.resolvingSymlinksInPath().standardizedFileURL
        if finalResolved.path != baseDir.path && !finalResolved.path.hasPrefix(basePath) {
            throw VaultError.symlinkEscapeBlocked(relativePath)
        }
        return candidate
    }

    public func writeVaultData(_ data: Data, pluginID: String, bucket: String = "data", relativePath: String) throws -> URL {
        let target = try safeVaultFileURL(pluginID: pluginID, bucket: bucket, relativePath: relativePath)
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target, options: .atomic)
        return target
    }

    public func readVaultData(pluginID: String, bucket: String = "data", relativePath: String) throws -> Data {
        let target = try safeVaultFileURL(pluginID: pluginID, bucket: bucket, relativePath: relativePath)
        return try Data(contentsOf: target)
    }

    // MARK: - Byte Measurement

    private struct FileMeasurement {
        var bytes: UInt64 = 0
        var items: Int = 0
    }

    /// Counts the root and all descendants, including hidden entries, empty
    /// files, directories and symlinks. Symlink targets are never followed.
    private func measureItems(at root: URL) throws -> FileMeasurement {
        var rootStat = stat()
        if lstat(root.path, &rootStat) != 0 {
            if errno == ENOENT { return FileMeasurement() }
            throw VaultError.ioError("Cannot measure module storage")
        }
        var result = FileMeasurement()
        func record(_ info: stat) throws {
            guard result.items < Int.max else { throw VaultError.ioError("Storage item count overflow") }
            result.items += 1
            if (info.st_mode & S_IFMT) == S_IFREG {
                let size = UInt64(max(0, info.st_size))
                let (sum, overflow) = result.bytes.addingReportingOverflow(size)
                guard !overflow else { throw VaultError.ioError("Storage size overflow") }
                result.bytes = sum
            }
        }
        try record(rootStat)
        guard (rootStat.st_mode & S_IFMT) == S_IFDIR else { return result }
        var failure: Error?
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil, options: [], errorHandler: { _, error in
            failure = error
            return false
        }) else { throw VaultError.ioError("Cannot enumerate module storage") }
        for case let url as URL in enumerator {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { throw VaultError.ioError("Cannot inspect module storage") }
            try record(info)
        }
        if failure != nil { throw VaultError.ioError("Cannot enumerate module storage") }
        return result
    }

    public func directorySizeBytes(at url: URL) -> UInt64 {
        (try? measureItems(at: url).bytes) ?? 0
    }

    public func usage(for pluginID: String) throws -> VaultPluginUsage {
        func isRealDirectory(_ url: URL) -> Bool {
            var info = stat()
            return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
        }
        // A missing or replaced storage root is not evidence of an empty module.
        let modDirs = isRealDirectory(modulesRootURL) ? (try? allModuleDirectories(for: pluginID)) : nil
        let moduleMeasurements = modDirs.flatMap { dirs in try? dirs.map { try measureItems(at: $0) } }
        let modBytes = moduleMeasurements?.reduce(UInt64(0)) { $0 + $1.bytes } ?? 0
        let vaultDir = try vaultDirectory(for: pluginID)
        let vaultMeasurement = isRealDirectory(vaultsRootURL) ? (try? measureItems(at: vaultDir)) : nil
        let cacheMeasurement = isRealDirectory(vaultsRootURL) ? (try? measureItems(at: vaultDir.appendingPathComponent("cache"))) : nil
        let cacheBytes = cacheMeasurement?.bytes ?? 0
        let dataBytes = (vaultMeasurement?.bytes ?? 0) >= cacheBytes ? (vaultMeasurement?.bytes ?? 0) - cacheBytes : 0
        let rows = try? kvCount(for: pluginID)
        let complete = moduleMeasurements != nil && vaultMeasurement != nil && cacheMeasurement != nil && rows != nil
        let itemCount = complete ? (moduleMeasurements!.reduce(0) { $0 + $1.items } + vaultMeasurement!.items) : nil
        return VaultPluginUsage(
            pluginID: pluginID,
            moduleBytes: modBytes,
            dataBytes: dataBytes,
            cacheBytes: cacheBytes,
            kvRowCount: rows ?? 0,
            remainingItemCount: itemCount,
            measurementComplete: complete
        )
    }

    public func totalVaultBytes() -> UInt64 {
        directorySizeBytes(at: modulesRootURL) + directorySizeBytes(at: vaultsRootURL)
    }

    public func countPluginPlistsInUserPreferences(prefix: String = "modiv.") -> Int {
        let prefsDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Preferences", isDirectory: true)
        guard let items = try? fm.contentsOfDirectory(atPath: prefsDir.path) else { return 0 }
        return items.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".plist") }.count
    }

    // MARK: - Virtual SQLite3 KV Store

    private func openSQLite() throws {
        lock.lock()
        defer { lock.unlock() }
        if sqlite3_open(sqliteURL.path, &db) != SQLITE_OK {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            throw VaultError.sqliteError(msg)
        }
        try execUnlocked("PRAGMA auto_vacuum = INCREMENTAL;")
        try execUnlocked("PRAGMA journal_mode = WAL;")
        try execUnlocked("PRAGMA synchronous = NORMAL;")
        try execUnlocked("PRAGMA cache_size = -1024;")
        try execUnlocked("PRAGMA mmap_size = 0;")
        try execUnlocked("PRAGMA temp_store = MEMORY;")
        try execUnlocked("""
            CREATE TABLE IF NOT EXISTS plugin_kv (
                plugin_id TEXT NOT NULL,
                key TEXT NOT NULL,
                value TEXT NOT NULL,
                updated_at INTEGER NOT NULL,
                PRIMARY KEY (plugin_id, key)
            );
            """)
    }

    private func closeSQLite() {
        lock.lock()
        defer { lock.unlock() }
        if let db {
            sqlite3_close(db)
            self.db = nil
        }
    }

    private func execUnlocked(_ sql: String) throws {
        guard let db else { throw VaultError.sqliteError("database closed") }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "exec failed (\(rc))"
            sqlite3_free(errMsg)
            throw VaultError.sqliteError(msg)
        }
    }

    public func setKV(pluginID: String, key: String, value: String) throws {
        if pluginID != "_host" { try validatePluginID(pluginID) }
        let needsBarrier = pluginID == FlagshipCatalog.clipboardID && ["state", "history_consent", "excluded_app_bundle_ids"].contains(key)
        let barrier = needsBarrier ? ProcessLease(rootURL.appendingPathComponent("capture.lock"), wait: true) : nil
        guard !needsBarrier || barrier != nil else { throw VaultError.ioError("Clipboard policy lock unavailable.") }
        defer { withExtendedLifetime(barrier) {} }
        var callback: (@Sendable (String, String) -> Void)?
        do {
            lock.lock()
            defer { lock.unlock() }
            guard let db else { throw VaultError.sqliteError("database closed") }
            let sql = "INSERT OR REPLACE INTO plugin_kv (plugin_id, key, value, updated_at) VALUES (?1, ?2, ?3, ?4);"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw VaultError.sqliteError(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(stmt, 1, pluginID, -1, transient)
            sqlite3_bind_text(stmt, 2, key, -1, transient)
            sqlite3_bind_text(stmt, 3, value, -1, transient)
            sqlite3_bind_int64(stmt, 4, Int64(Date().timeIntervalSince1970 * 1000))
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw VaultError.sqliteError(String(cString: sqlite3_errmsg(db)))
            }
            callback = onDidWriteKV
        }
        callback?(pluginID, key)
    }

    public func getKV(pluginID: String, key: String) throws -> String? {
        if pluginID != "_host" { try validatePluginID(pluginID) }
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw VaultError.sqliteError("database closed") }
        let sql = "SELECT value FROM plugin_kv WHERE plugin_id = ?1 AND key = ?2;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw VaultError.sqliteError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, pluginID, -1, transient)
        sqlite3_bind_text(stmt, 2, key, -1, transient)
        if sqlite3_step(stmt) == SQLITE_ROW, let cStr = sqlite3_column_text(stmt, 0) {
            return String(cString: cStr)
        }
        return nil
    }

    public func allKV(for pluginID: String) throws -> [String: String] {
        try validatePluginID(pluginID)
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw VaultError.sqliteError("database closed") }
        let sql = "SELECT key, value FROM plugin_kv WHERE plugin_id = ?1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw VaultError.sqliteError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, pluginID, -1, transient)
        var result: [String: String] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let k = sqlite3_column_text(stmt, 0), let v = sqlite3_column_text(stmt, 1) {
                result[String(cString: k)] = String(cString: v)
            }
        }
        return result
    }

    public func kvCount(for pluginID: String) throws -> Int {
        try validatePluginID(pluginID)
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw VaultError.sqliteError("database closed") }
        let sql = "SELECT COUNT(*) FROM plugin_kv WHERE plugin_id = ?1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw VaultError.sqliteError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, pluginID, -1, transient)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return Int(sqlite3_column_int(stmt, 0))
        }
        return 0
    }

    public func purgeKV(for pluginID: String) throws -> Int {
        try validatePluginID(pluginID)
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw VaultError.sqliteError("database closed") }
        let sql = "DELETE FROM plugin_kv WHERE plugin_id = ?1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw VaultError.sqliteError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, pluginID, -1, transient)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw VaultError.sqliteError(String(cString: sqlite3_errmsg(db)))
        }
        let deleted = Int(sqlite3_changes(db))
        try execUnlocked("PRAGMA incremental_vacuum;")
        return deleted
    }

    /// 유휴 전환·메모리 압박 시 SQLite 페이지 캐시와 WAL 공간을 즉시 macOS로 반환한다.
    public func reclaimMemory() {
        lock.lock()
        defer { lock.unlock() }
        guard db != nil else { return }
        try? execUnlocked("PRAGMA wal_checkpoint(TRUNCATE);")
        try? execUnlocked("PRAGMA shrink_memory;")
        try? execUnlocked("PRAGMA incremental_vacuum;")
    }
}
