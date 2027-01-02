import Foundation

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

    public var totalRemainingBytes: UInt64 {
        remainingModuleBytes + remainingVaultBytes
    }

    public var isZeroResidueVerified: Bool {
        totalRemainingBytes == 0 && remainingKVRows == 0 && remainingKeychainSecrets == 0
    }

    public func removalSummary(lang: ResolvedLanguage) -> String {
        if isZeroResidueVerified { return L10n.t("monitor.verified_zero", lang: lang) }
        return L10n.tf("error.purge.verify_left", lang: lang,
                       String(totalRemainingBytes), String(remainingKVRows), String(remainingKeychainSecrets))
    }

    public init(
        pluginID: String,
        timestamp: Date = Date(),
        steps: [PurgeStepReceipt],
        remainingModuleBytes: UInt64,
        remainingVaultBytes: UInt64,
        remainingKVRows: Int,
        remainingKeychainSecrets: Int,
        backupArchivePath: String?
    ) {
        self.pluginID = pluginID
        self.timestamp = timestamp
        self.steps = steps
        self.remainingModuleBytes = remainingModuleBytes
        self.remainingVaultBytes = remainingVaultBytes
        self.remainingKVRows = remainingKVRows
        self.remainingKeychainSecrets = remainingKeychainSecrets
        self.backupArchivePath = backupArchivePath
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

/// Six-step plugin removal. An optional backup must finish before removal starts.
public final class PurgeEngine: @unchecked Sendable {
    private let vault: VaultStorage
    private let keychain: KeychainStoring
    private let fm = FileManager.default
    private let writeArchive: @Sendable (URL, URL) throws -> Void

    public convenience init(vault: VaultStorage, keychain: KeychainStoring) {
        self.init(vault: vault, keychain: keychain) { try Self.zip($0, to: $1) }
    }

    init(vault: VaultStorage, keychain: KeychainStoring, writeArchive: @escaping @Sendable (URL, URL) throws -> Void) {
        self.vault = vault
        self.keychain = keychain
        self.writeArchive = writeArchive
    }

    public func purge(
        pluginID: String,
        backupBeforeDelete: Bool = false,
        backupDestinationDir: URL? = nil,
        prepareBackup: () throws -> Void = {},
        terminateWorker: () -> Void,
        unbindMultiplexer: () -> Void
    ) throws -> PurgeAuditReport {
        let vaultDir = try vault.vaultDirectory(for: pluginID)
        var backupPath: String?
        if backupBeforeDelete {
            let destination = try backupFolder(backupDestinationDir)
            // A temporary pause may flush pending data. Export the original run state.
            let originalState = try vault.allKV(for: pluginID)["state"]
            try prepareBackup()
            backupPath = try createBackupArchive(
                pluginID: pluginID,
                vaultDir: vaultDir,
                originalState: originalState,
                destinationDir: destination
            ).path
        }

        var steps: [PurgeStepReceipt] = []

        // Step 1: Quiesce & Terminate WASM worker
        terminateWorker()
        steps.append(PurgeStepReceipt(
            step: 1,
            title: "워커 동결 및 즉시 종료",
            succeeded: true,
            detail: "활성 WASI 인스턴스 언로드 및 대기 IPC 취소 완료"
        ))

        // Step 2: Multiplexer Unbind
        unbindMultiplexer()
        steps.append(PurgeStepReceipt(
            step: 2,
            title: "멀티플렉서 핸들 일괄 해제",
            succeeded: true,
            detail: "단축키·클립보드 팬아웃·스케줄러 바인딩 해제 완료"
        ))

        // Step 3: Keychain Secret Wipe
        let wipedSecrets = try keychain.deleteAllSecrets(for: pluginID)
        steps.append(PurgeStepReceipt(
            step: 3,
            title: "키체인 격리 토큰 파기",
            succeeded: true,
            detail: "modiv.plugin.\(pluginID) 시크릿 \(wipedSecrets)건 삭제"
        ))

        // Step 4: Virtual SQLite KV Purge + incremental_vacuum
        let deletedKV = try vault.purgeKV(for: pluginID)
        steps.append(PurgeStepReceipt(
            step: 4,
            title: "가상 SQLite KV 소거 및 Vacuum",
            succeeded: true,
            detail: "레코드 \(deletedKV)건 삭제 및 incremental_vacuum 완료"
        ))

        // Step 5: Module & Vault Removal
        let moduleDirs = try vault.allModuleDirectories(for: pluginID)
        for dir in moduleDirs where fm.fileExists(atPath: dir.path) {
            try fm.removeItem(at: dir)
        }
        if fm.fileExists(atPath: vaultDir.path) {
            try fm.removeItem(at: vaultDir)
        }
        steps.append(PurgeStepReceipt(
            step: 5,
            title: "모듈 및 볼트 디렉토리 제거",
            succeeded: true,
            detail: backupPath != nil ? "백업 ZIP 생성 후 모듈·볼트 완전 삭제" : "모듈 및 볼트 즉시 완전 소거"
        ))

        // Step 6: Post-Purge 0-Byte Integrity Audit
        let usage = try vault.usage(for: pluginID)
        let remainingSecrets = try keychain.secretCount(for: pluginID)
        let zeroOK = usage.totalBytes == 0 && usage.kvRowCount == 0 && remainingSecrets == 0
        steps.append(PurgeStepReceipt(
            step: 6,
            title: "사후 0-Byte 무결성 감사",
            succeeded: zeroOK,
            detail: zeroOK
                ? "잔여 파일·설정 0 Bytes — 완전히 삭제됨"
                : "잔여 감지: \(usage.totalBytes) Bytes, KV \(usage.kvRowCount)건, 키체인 \(remainingSecrets)건"
        ))

        return PurgeAuditReport(
            pluginID: pluginID,
            steps: steps,
            remainingModuleBytes: usage.moduleBytes,
            remainingVaultBytes: usage.dataBytes + usage.cacheBytes,
            remainingKVRows: usage.kvRowCount,
            remainingKeychainSecrets: remainingSecrets,
            backupArchivePath: backupPath
        )
    }

    private func backupFolder(_ folder: URL?) throws -> URL {
        let invalid = VaultError.ioError("Modiv 저장소와 임시 폴더, 휴지통 밖의 폴더를 선택하세요.")
        guard let folder, folder.isFileURL else { throw invalid }
        let target = folder.resolvingSymlinksInPath().standardizedFileURL
        guard try target.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true,
              !target.pathComponents.contains(where: { [".trash", ".trashes"].contains($0.lowercased()) })
        else { throw invalid }
        for root in [vault.rootURL, fm.temporaryDirectory, URL(fileURLWithPath: "/tmp"), URL(fileURLWithPath: "/var/tmp")] {
            var relation = FileManager.URLRelationship.other
            try fm.getRelationship(&relation, ofDirectoryAt: root.resolvingSymlinksInPath(), toItemAt: target)
            guard relation == .other else { throw invalid }
        }
        return target
    }

    private func createBackupArchive(
        pluginID: String,
        vaultDir: URL,
        originalState: String?,
        destinationDir: URL
    ) throws -> URL {
        let kvSnapshot = try vault.allKV(for: pluginID)
        var settings = kvSnapshot
        settings["state"] = originalState
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("modiv-backup-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stagingDir) }

        guard try fm.attributesOfItem(atPath: vaultDir.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw VaultError.ioError("백업 검증에 실패했습니다. 모듈은 유지되었습니다.")
        }
        let copiedVault = stagingDir.appendingPathComponent("vault", isDirectory: true)
        try fm.copyItem(at: vaultDir, to: copiedVault)

        let restoreInfo = RestoreInfo(pluginID: pluginID, vaultPath: vaultDir.path, kvRecords: settings)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let infoData = try encoder.encode(restoreInfo)
        try infoData.write(to: stagingDir.appendingPathComponent("Restore-Info.json"), options: .atomic)

        // Publish with a same-volume move only after reading the ZIP back successfully.
        let work = destinationDir.appendingPathComponent(".\(stagingDir.lastPathComponent)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        let archive = work.appendingPathComponent("backup.zip")
        try writeArchive(stagingDir, archive)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: archive.path)

        let check = stagingDir.appendingPathComponent("check", isDirectory: true)
        try Self.runDitto(["-x", "-k", archive.path, check.path])
        let restored = check.appendingPathComponent(stagingDir.lastPathComponent)
        guard try Data(contentsOf: restored.appendingPathComponent("Restore-Info.json")) == infoData,
              fm.contentsEqual(atPath: restored.appendingPathComponent("vault").path, andPath: vaultDir.path),
              try vault.allKV(for: pluginID) == kvSnapshot else {
            throw VaultError.ioError("백업 검증에 실패했습니다. 모듈은 유지되었습니다.")
        }

        let name = "\(pluginID)-backup-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).zip"
        let final = destinationDir.appendingPathComponent(name)
        try fm.moveItem(at: archive, to: final)
        return final
    }

    static func zip(_ source: URL, to archive: URL) throws {
        try runDitto(["-c", "-k", "--sequesterRsrc", "--keepParent", source.path, archive.path])
    }

    private static func runDitto(_ arguments: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = arguments
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationReason == .exit, proc.terminationStatus == 0 else {
            throw VaultError.ioError("백업 ZIP 생성 실패 (exit \(proc.terminationStatus))")
        }
    }
}
