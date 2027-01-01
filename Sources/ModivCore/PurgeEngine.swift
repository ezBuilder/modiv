import Foundation
import ModivBrokers

public enum PurgeFailure: Error, LocalizedError {
    case cleanupPending(String)
    case rollbackPending(String)

    public var errorDescription: String? {
        switch self {
        case .cleanupPending(let detail):
            return "Module removal committed, but cleanup remains pending: \(detail)"
        case .rollbackPending(let detail):
            return "Module removal rollback requires recovery: \(detail)"
        }
    }
}

public struct PurgeStepReceipt: Codable, Sendable, Equatable, Identifiable {
    public let step: Int
    public let title: String
    public let succeeded: Bool
    public let detail: String

    public var id: Int { step }

    public init(step: Int, title: String, succeeded: Bool, detail: String) {
        self.step = step
        self.title = title
        self.succeeded = succeeded
        self.detail = detail
    }
}

public struct PurgeAuditReport: Codable, Sendable, Equatable {
    public let pluginID: String
    public let timestamp: Date
    public let steps: [PurgeStepReceipt]
    public let remainingModuleBytes: UInt64
    public let remainingVaultBytes: UInt64
    public let remainingKVRows: Int
    public let remainingKeychainSecrets: Int
    public let backupArchivePath: String?
    /// Nil means that filesystem enumeration was unavailable or incomplete.
    public let remainingItemCount: Int?
    /// Nil on older receipts, which did not record measurement completeness.
    public let measurementComplete: Bool?

    public var totalRemainingBytes: UInt64 {
        remainingModuleBytes + remainingVaultBytes
    }

    public var isZeroResidueVerified: Bool {
        measurementComplete == true && remainingItemCount == 0 &&
            steps.count == 6 && Set(steps.map(\.step)) == Set(1...6) && steps.allSatisfy(\.succeeded) &&
            totalRemainingBytes == 0 && remainingKVRows == 0 && remainingKeychainSecrets == 0
    }

    public init(
        pluginID: String,
        timestamp: Date = Date(),
        steps: [PurgeStepReceipt],
        remainingModuleBytes: UInt64,
        remainingVaultBytes: UInt64,
        remainingKVRows: Int,
        remainingKeychainSecrets: Int,
        backupArchivePath: String?,
        remainingItemCount: Int? = nil,
        measurementComplete: Bool? = nil
    ) {
        self.pluginID = pluginID
        self.timestamp = timestamp
        self.steps = steps
        self.remainingModuleBytes = remainingModuleBytes
        self.remainingVaultBytes = remainingVaultBytes
        self.remainingKVRows = remainingKVRows
        self.remainingKeychainSecrets = remainingKeychainSecrets
        self.backupArchivePath = backupArchivePath
        self.remainingItemCount = remainingItemCount
        self.measurementComplete = measurementComplete
    }
}

public struct RestoreInfo: Codable, Sendable, Equatable {
    public let pluginID: String
    public let exportedAt: Date
    public let vaultPath: String
    public let kvRecords: [String: String]

    public init(pluginID: String, exportedAt: Date = Date(), vaultPath: String, kvRecords: [String: String]) {
        self.pluginID = pluginID
        self.exportedAt = exportedAt
        self.vaultPath = vaultPath
        self.kvRecords = kvRecords
    }
}

/// 6-step atomic Zero-Residue plugin purge engine.
public final class PurgeEngine: @unchecked Sendable {
    private let vault: VaultStorage
    private let keychain: KeychainStoring
    private let fm = FileManager.default
    private let allowTemporaryBackupDestinations: Bool
    private let failureHook: ((PurgePhase) throws -> Void)?

    enum PurgePhase: CaseIterable {
        case snapshot, archive, verification, publication, moduleRemoval, sqliteCommit, credentialCleanup
    }

    public init(vault: VaultStorage, keychain: KeychainStoring) {
        self.vault = vault
        self.keychain = keychain
        self.allowTemporaryBackupDestinations = false
        self.failureHook = nil
    }

    // Tests use disposable roots while exercising the same archive logic.
    init(vault: VaultStorage, keychain: KeychainStoring, allowTemporaryBackupDestinations: Bool,
         failureHook: ((PurgePhase) throws -> Void)? = nil) {
        self.vault = vault
        self.keychain = keychain
        self.allowTemporaryBackupDestinations = allowTemporaryBackupDestinations
        self.failureHook = failureHook
    }

    public func purge(
        pluginID: String,
        backupBeforeDelete: Bool = false,
        backupDestinationDir: URL? = nil,
        backupRecoverySecret: String? = nil,
        terminateWorker: () -> Void,
        unbindMultiplexer: () -> Void,
        onCommit: () -> Void = {}
    ) throws -> PurgeAuditReport {
        try vault.validatePluginID(pluginID)
        try requireResolvedRemoval(for: pluginID)
        if pluginID == FlagshipCatalog.clipboardID {
            let pending = vault.vaultsRootURL.appendingPathComponent(".clipboard-migration-\(pluginID)")
            guard !fm.fileExists(atPath: pending.path) else {
                throw VaultError.ioError("Reopen clipboard storage to finish migration before removing it.")
            }
        }
        var steps: [PurgeStepReceipt] = []

        // Validate the destination and secret before quiescing or deleting anything.
        if backupBeforeDelete {
            guard let destination = backupDestinationDir, let secret = backupRecoverySecret, !secret.isEmpty else {
                throw VaultError.ioError("Choose a backup folder and enter a recovery secret.")
            }
            try validateBackupDestination(destination)
        }

        terminateWorker()
        steps.append(PurgeStepReceipt(step: 1, title: "모듈 중지", succeeded: true, detail: "워커 중지됨"))
        unbindMultiplexer()
        steps.append(PurgeStepReceipt(step: 2, title: "모듈 연결 해제", succeeded: true, detail: "연결 해제됨"))

        let vaultDir = try vault.vaultDirectory(for: pluginID)
        var backupPath: String?
        if backupBeforeDelete, let destination = backupDestinationDir, let secret = backupRecoverySecret {
            try failureHook?(.snapshot)
            let snapshot = try vault.allKV(for: pluginID)
            let archive = try createBackupArchive(pluginID: pluginID, vaultDir: vaultDir,
                                                 kvSnapshot: snapshot, destinationDir: destination, secret: secret)
            backupPath = archive.path
        }

        // Stage filesystem changes on the vault filesystem. The journal permits rollback
        // before commit and retry of credential cleanup after commit.
        let pendingKV = try vault.allKV(for: pluginID)
        let moduleDirs = try moduleDirectories(for: pluginID)
        let tx = try beginRemoval(pluginID: pluginID, kv: pendingKV, moduleDirs: moduleDirs)
        var committed = false
        let deletedKV: Int
        var wipedSecrets = 0
        do {
            try stageRemoval(tx, moduleDirs: moduleDirs, vaultDir: vaultDir)
            try failureHook?(.moduleRemoval)
            deletedKV = try vault.purgeKV(for: pluginID)
            try failureHook?(.sqliteCommit)
            try markRemovalCommitted(tx)
            committed = true
            onCommit()
            try failureHook?(.credentialCleanup)
            wipedSecrets = try keychain.deleteAllSecrets(for: pluginID)
            try fm.removeItem(at: tx.directory)
        } catch {
            if !committed {
                do { try rollbackRemoval(tx) }
                catch { throw PurgeFailure.rollbackPending(error.localizedDescription) }
            }
            if committed { throw PurgeFailure.cleanupPending(error.localizedDescription) }
            throw error
        }
        steps.append(PurgeStepReceipt(step: 3, title: "설정 제거", succeeded: true,
                                      detail: "설정 \(deletedKV)개 제거"))
        steps.append(PurgeStepReceipt(step: 4, title: "모듈 파일 제거", succeeded: true,
                                      detail: backupPath == nil ? "모듈 파일 제거됨" : "백업 후 모듈 파일 제거됨"))
        steps.append(PurgeStepReceipt(step: 5, title: "자격 증명 제거", succeeded: true,
                                      detail: "자격 증명 \(wipedSecrets)개 제거"))

        // Step 6: Check the stores covered by this receipt.
        let usage = try vault.usage(for: pluginID)
        let measuredSecrets = try? keychain.secretCount(for: pluginID)
        let complete = usage.measurementComplete && measuredSecrets != nil
        let remainingSecrets = measuredSecrets ?? 0
        let zeroOK = complete && usage.remainingItemCount == 0 && usage.totalBytes == 0 && usage.kvRowCount == 0 && remainingSecrets == 0
        steps.append(PurgeStepReceipt(
            step: 6,
            title: "모듈 저장소 확인",
            succeeded: zeroOK,
            detail: complete
                ? "잔여 항목: \(usage.remainingItemCount ?? 0), 바이트: \(usage.totalBytes), 설정: \(usage.kvRowCount), 자격 증명: \(remainingSecrets)."
                : "잔여 저장소 중 하나 이상을 측정할 수 없습니다."
        ))

        return PurgeAuditReport(
            pluginID: pluginID,
            steps: steps,
            remainingModuleBytes: usage.moduleBytes,
            remainingVaultBytes: usage.dataBytes + usage.cacheBytes,
            remainingKVRows: usage.kvRowCount,
            remainingKeychainSecrets: remainingSecrets,
            backupArchivePath: backupPath,
            remainingItemCount: usage.remainingItemCount,
            measurementComplete: complete
        )
    }

    private struct RemovalJournal: Codable {
        let pluginID: String
        let kv: [String: String]
        let moduleNames: [String]
        var committed: Bool
    }
    private struct RemovalTransaction {
        let directory: URL
        var journal: RemovalJournal
        var journalURL: URL { directory.appendingPathComponent("journal.json") }
    }

    private var transactionsRoot: URL { vault.rootURL.appendingPathComponent("PurgeTransactions", isDirectory: true) }

    /// Credentials are scoped to a module ID. Do not reuse that ID while a
    /// journal can still delete its credentials or roll its files back.
    func requireResolvedRemoval(for pluginID: String) throws {
        try vault.validatePluginID(pluginID)
        guard fm.fileExists(atPath: transactionsRoot.path) else { return }
        for directory in try fm.contentsOfDirectory(at: transactionsRoot, includingPropertiesForKeys: nil) {
            let data = try Data(contentsOf: directory.appendingPathComponent("journal.json"))
            let journal = try JSONDecoder().decode(RemovalJournal.self, from: data)
            if journal.pluginID == pluginID {
                if journal.committed, try hasReplacement(for: pluginID) {
                    throw PurgeFailure.cleanupPending("A replacement installation exists. Review the earlier removal before reusing this module.")
                }
                let message = "Restart Modiv to finish recovery before reusing this module."
                if journal.committed { throw PurgeFailure.cleanupPending(message) }
                throw PurgeFailure.rollbackPending(message)
            }
        }
    }

    private func beginRemoval(pluginID: String, kv: [String: String], moduleDirs: [URL]) throws -> RemovalTransaction {
        let directory = transactionsRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let tx = RemovalTransaction(directory: directory,
            journal: RemovalJournal(pluginID: pluginID, kv: kv,
                                    moduleNames: moduleDirs.map(\.lastPathComponent), committed: false))
        do { try writeJournal(tx) } catch { try? fm.removeItem(at: directory); throw error }
        return tx
    }

    private func writeJournal(_ tx: RemovalTransaction) throws {
        try JSONEncoder().encode(tx.journal).write(to: tx.journalURL, options: .atomic)
    }

    private func stageRemoval(_ tx: RemovalTransaction, moduleDirs: [URL], vaultDir: URL) throws {
        let moduleStage = tx.directory.appendingPathComponent("modules", isDirectory: true)
        try fm.createDirectory(at: moduleStage, withIntermediateDirectories: true)
        for module in moduleDirs { try fm.moveItem(at: module, to: moduleStage.appendingPathComponent(module.lastPathComponent)) }
        if fm.fileExists(atPath: vaultDir.path) { try fm.moveItem(at: vaultDir, to: tx.directory.appendingPathComponent("vault")) }
    }

    private func markRemovalCommitted(_ transaction: RemovalTransaction) throws {
        var tx = transaction
        tx.journal.committed = true
        try writeJournal(tx)
    }

    private func rollbackRemoval(_ tx: RemovalTransaction) throws {
        try vault.validatePluginID(tx.journal.pluginID)
        for name in tx.journal.moduleNames {
            guard name.hasPrefix(tx.journal.pluginID + "@"), !name.contains("/") else {
                throw VaultError.ioError("Invalid module name in removal journal.")
            }
            let staged = tx.directory.appendingPathComponent("modules").appendingPathComponent(name)
            let original = vault.modulesRootURL.appendingPathComponent(name)
            if fm.fileExists(atPath: staged.path) { try fm.moveItem(at: staged, to: original) }
        }
        let stagedVault = tx.directory.appendingPathComponent("vault")
        if fm.fileExists(atPath: stagedVault.path) {
            try fm.moveItem(at: stagedVault, to: vault.vaultDirectory(for: tx.journal.pluginID))
        }
        for (key, value) in tx.journal.kv { try vault.setKV(pluginID: tx.journal.pluginID, key: key, value: value) }
        try fm.removeItem(at: tx.directory)
    }

    private func hasReplacement(for pluginID: String) throws -> Bool {
        try !moduleDirectories(for: pluginID).isEmpty ||
            vault.getKV(pluginID: pluginID, key: "installed_sha256") != nil
    }

    /// Recover pre-commit removals and retry credential cleanup after committed removals.
    /// A host may defer a legacy reinstall conflict while continuing to recover
    /// unrelated modules. The retained journal still prevents reuse of that ID.
    public func recoverPendingRemovals(onReplacement: ((String) -> Void)? = nil) throws {
        guard fm.fileExists(atPath: transactionsRoot.path) else { return }
        let pending = try fm.contentsOfDirectory(at: transactionsRoot, includingPropertiesForKeys: nil)
        guard !pending.isEmpty else { return }
        let lease = ProcessLease(vault.rootURL.appendingPathComponent("core_daemon.lock"))
        defer { withExtendedLifetime(lease) {} }
        for directory in pending {
            let journalURL = directory.appendingPathComponent("journal.json")
            let journal = try JSONDecoder().decode(RemovalJournal.self, from: Data(contentsOf: journalURL))
            let tx = RemovalTransaction(directory: directory, journal: journal)
            try vault.validatePluginID(journal.pluginID)
            // Read-only deferral is also safe when the daemon holds the lease.
            // Never mutate files or credentials without exclusive ownership.
            if journal.committed, try hasReplacement(for: journal.pluginID) {
                if let onReplacement {
                    onReplacement(journal.pluginID)
                    continue
                }
                throw PurgeFailure.cleanupPending("A replacement installation exists. Its credentials were preserved.")
            }
            guard lease != nil else {
                throw VaultError.ioError("Turn off the Core Engine before recovering an interrupted module removal.")
            }
            if journal.committed {
                _ = try keychain.deleteAllSecrets(for: journal.pluginID)
                try fm.removeItem(at: directory)
            } else {
                try rollbackRemoval(tx)
            }
        }
    }

    private func moduleDirectories(for pluginID: String) throws -> [URL] {
        try vault.validatePluginID(pluginID)
        return try fm.contentsOfDirectory(at: vault.modulesRootURL, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(pluginID + "@") }
    }

    private func validateBackupDestination(_ directory: URL) throws {
        let resolved = directory.standardizedFileURL.resolvingSymlinksInPath()
        var forbidden = [vault.rootURL, fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")]
        if !allowTemporaryBackupDestinations {
            forbidden.append(contentsOf: [fm.temporaryDirectory, URL(fileURLWithPath: "/tmp"), URL(fileURLWithPath: "/var/tmp")])
        }
        if resolved.pathComponents.contains(".Trash") || resolved.pathComponents.contains(".Trashes") {
            throw VaultError.ioError("Choose a folder outside Trash.")
        }
        for root in forbidden.map({ $0.standardizedFileURL.resolvingSymlinksInPath().path }) {
            if resolved.path == root || resolved.path.hasPrefix(root + "/") {
                throw VaultError.ioError("Choose a folder outside the vault, temporary folders and Trash.")
            }
        }
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: resolved.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw VaultError.ioError("The selected backup folder does not exist.")
        }
    }

    private func createBackupArchive(pluginID: String, vaultDir: URL,
                                     kvSnapshot: [String: String], destinationDir: URL,
                                     secret: String) throws -> URL {
        let work = fm.temporaryDirectory.appendingPathComponent("modiv-backup-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        let staging = work.appendingPathComponent("snapshot", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        if fm.fileExists(atPath: vaultDir.path) {
            try fm.copyItem(at: vaultDir, to: staging.appendingPathComponent("vault"))
        }
        let modules = staging.appendingPathComponent("modules", isDirectory: true)
        try fm.createDirectory(at: modules, withIntermediateDirectories: true)
        for directory in try moduleDirectories(for: pluginID) {
            try fm.copyItem(at: directory, to: modules.appendingPathComponent(directory.lastPathComponent))
        }
        // Avoid recording the source installation path in a portable archive.
        let info = RestoreInfo(pluginID: pluginID, vaultPath: "vault", kvRecords: kvSnapshot)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(info).write(to: staging.appendingPathComponent("Restore-Info.json"), options: .atomic)
        try rejectSymlinks(in: staging)
        if pluginID == FlagshipCatalog.clipboardID, fm.fileExists(atPath: staging.appendingPathComponent("vault/data/clipboard.sqlite").path) {
            try ClipboardCipher.rekeySnapshot(vault: staging.appendingPathComponent("vault"), secret: secret, exporting: true)
        }
        let zip = work.appendingPathComponent("snapshot.zip")
        try failureHook?(.archive)
        try runDitto(["-c", "-k", "--sequesterRsrc", "--keepParent", staging.path, zip.path])
        let protected = try PortableBackup.seal(Data(contentsOf: zip), secret: secret)
        let temporary = destinationDir.appendingPathComponent(".modiv-\(UUID().uuidString).partial")
        defer { try? fm.removeItem(at: temporary) }
        try protected.write(to: temporary, options: .withoutOverwriting)
        // Read back, authenticate and restore the complete archive before it becomes visible.
        try failureHook?(.verification)
        let recovered = try PortableBackup.open(Data(contentsOf: temporary), secret: secret)
        guard recovered == (try Data(contentsOf: zip)) else { throw VaultError.ioError("Backup verification failed.") }
        let recoveredZip = work.appendingPathComponent("recovered.zip")
        try recovered.write(to: recoveredZip)
        let restored = work.appendingPathComponent("restored", isDirectory: true)
        try fm.createDirectory(at: restored, withIntermediateDirectories: true)
        try runDitto(["-x", "-k", recoveredZip.path, restored.path])
        guard fm.contentsEqual(atPath: staging.path, andPath: restored.appendingPathComponent("snapshot").path) else {
            throw VaultError.ioError("Backup restore verification failed.")
        }
        let final = destinationDir.appendingPathComponent("\(pluginID)-backup-\(UUID().uuidString).modivbackup")
        // A hard link gives no-overwrite publication on the same filesystem.
        try failureHook?(.publication)
        try fm.linkItem(at: temporary, to: final)
        return final
    }

    /// Restores into an installation which has no data for this module. Credentials must be reauthorized.
    public func restoreBackup(at archive: URL, recoverySecret: String) throws -> String {
        let data = try PortableBackup.open(Data(contentsOf: archive), secret: recoverySecret)
        let work = fm.temporaryDirectory.appendingPathComponent("modiv-restore-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        let zip = work.appendingPathComponent("backup.zip")
        try data.write(to: zip)
        try validateZipEntries(zip)
        let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
        try fm.createDirectory(at: unpacked, withIntermediateDirectories: true)
        try runDitto(["-x", "-k", zip.path, unpacked.path])
        try rejectSymlinks(in: unpacked)
        let snapshot = unpacked.appendingPathComponent("snapshot", isDirectory: true)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let info = try decoder.decode(RestoreInfo.self, from: Data(contentsOf: snapshot.appendingPathComponent("Restore-Info.json")))
        try requireResolvedRemoval(for: info.pluginID)
        let destinationVault = try vault.vaultDirectory(for: info.pluginID)
        guard !fm.fileExists(atPath: destinationVault.path),
              try moduleDirectories(for: info.pluginID).isEmpty,
              try vault.kvCount(for: info.pluginID) == 0 else {
            throw VaultError.ioError("Module data already exists. Restore into a fresh installation.")
        }
        let sourceVault = snapshot.appendingPathComponent("vault", isDirectory: true)
        if info.pluginID == FlagshipCatalog.clipboardID, fm.fileExists(atPath: sourceVault.appendingPathComponent("data/clipboard.sqlite").path) {
            try ClipboardCipher.rekeySnapshot(vault: sourceVault, secret: recoverySecret, exporting: false)
        }
        let moduleRoot = snapshot.appendingPathComponent("modules", isDirectory: true)
        let modules = try fm.contentsOfDirectory(at: moduleRoot, includingPropertiesForKeys: nil)
        guard modules.allSatisfy({ $0.lastPathComponent.hasPrefix(info.pluginID + "@") }) else {
            throw VaultError.ioError("Unexpected module directory in backup.")
        }
        var created: [URL] = []
        do {
            if fm.fileExists(atPath: sourceVault.path) {
                try fm.copyItem(at: sourceVault, to: destinationVault)
                created.append(destinationVault)
            }
            for module in modules {
                let target = vault.modulesRootURL.appendingPathComponent(module.lastPathComponent)
                try fm.copyItem(at: module, to: target)
                created.append(target)
            }
            for (key, value) in info.kvRecords {
                try vault.setKV(pluginID: info.pluginID, key: key, value: value)
            }
        } catch {
            for path in created { try? fm.removeItem(at: path) }
            _ = try? vault.purgeKV(for: info.pluginID)
            throw error
        }
        return info.pluginID
    }

    private func rejectSymlinks(in root: URL) throws {
        var enumerationError: Error?
        guard let items = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [], errorHandler: { _, error in
            enumerationError = error
            return false
        }) else {
            throw VaultError.ioError("Could not inspect backup files.")
        }
        for case let item as URL in items {
            if try item.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
                throw VaultError.ioError("Backups containing symbolic links are not supported.")
            }
        }
        if let enumerationError { throw enumerationError }
    }

    private func validateZipEntries(_ zip: URL) throws {
        let listing = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-Z", "-1", zip.path]
        process.standardOutput = listing
        try process.run()
        let output = listing.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, let names = String(data: output, encoding: .utf8) else {
            throw VaultError.ioError("Could not inspect backup archive.")
        }
        for name in names.split(separator: "\n") {
            let components = name.split(separator: "/", omittingEmptySubsequences: false)
            guard !name.hasPrefix("/"), !components.contains("..") else {
                throw VaultError.ioError("Unsafe path in backup archive.")
            }
        }
    }

    private func runDitto(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw VaultError.ioError("Backup archive operation failed (exit \(process.terminationStatus)).")
        }
    }
}
