import Foundation

/// 서명된 macOS `.app` 번들의 코드서명·팀 ID·번들 ID·버전 검증 결과.
public struct ModivBundleSignatureInfo: Sendable, Equatable {
    public let bundleID: String
    public let version: String
    public let teamID: String?
    public let codesignValid: Bool

    public init(bundleID: String, version: String, teamID: String?, codesignValid: Bool) {
        self.bundleID = bundleID
        self.version = version
        self.teamID = teamID
        self.codesignValid = codesignValid
    }
}

public enum ModivSelfUpdateError: Error, LocalizedError, Sendable {
    case invalidArchive(String)
    case appNotFoundInArchive
    case codesignVerificationFailed(String)
    case bundleIDMismatch(expected: String, actual: String)
    case teamIDMismatch(expected: String, actual: String)
    case downgradeBlocked(current: String, incoming: String)
    case targetNotWritable(URL)
    case atomicReplacementFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidArchive(let detail):
            return "업데이트 패키지 압축 해제/마운트 실패: \(detail)"
        case .appNotFoundInArchive:
            return "업데이트 패키지 안에서 Modiv.app을 찾을 수 없습니다."
        case .codesignVerificationFailed(let detail):
            return "코드 서명 검증 실패로 업데이트를 중단했습니다: \(detail)"
        case .bundleIDMismatch(let expected, let actual):
            return "번들 ID 불일치 (기대: \(expected), 실제: \(actual))"
        case .teamIDMismatch(let expected, let actual):
            return "개발자 서명 팀 ID 불일치 (기대: \(expected), 실제: \(actual))"
        case .downgradeBlocked(let current, let incoming):
            return "구버전 다운그레이드 차단 (현재: v\(current), 수신: v\(incoming))"
        case .targetNotWritable(let url):
            return "앱 경로 쓰기 권한 없음: \(url.path)"
        case .atomicReplacementFailed(let detail):
            return "앱 원자적 교체 실패 (기존 버전으로 복원됨): \(detail)"
        }
    }
}

public struct ModivSelfUpdateReceipt: Sendable, Equatable {
    public let targetAppURL: URL
    public let previousVersion: String?
    public let installedVersion: String
    public let bundleID: String
    public let teamID: String?
    public let sha256Verified: Bool

    public init(
        targetAppURL: URL,
        previousVersion: String?,
        installedVersion: String,
        bundleID: String,
        teamID: String?,
        sha256Verified: Bool
    ) {
        self.targetAppURL = targetAppURL
        self.previousVersion = previousVersion
        self.installedVersion = installedVersion
        self.bundleID = bundleID
        self.teamID = teamID
        self.sha256Verified = sha256Verified
    }
}

/// 검증된 DMG/ZIP 릴리스 패키지를 마운트·코드서명 검증·원자적 교체(실패 시 자동 롤백)하는 네이티브 셀프 업데이터.
public enum ModivAppSelfUpdater {

    /// `.app` 번들의 `Info.plist` + `codesign --verify --deep --strict` + TeamIdentifier를 검증한다.
    public static func inspectSignedBundle(at appURL: URL) throws -> ModivBundleSignatureInfo {
        let infoURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bundleID = plist["CFBundleIdentifier"] as? String,
              !bundleID.isEmpty else {
            throw ModivSelfUpdateError.invalidArchive("Info.plist 누락 또는 손상 (\(appURL.lastPathComponent))")
        }
        let version = (plist["CFBundleShortVersionString"] as? String) ?? "0.0.0"

        let verify = runTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", appURL.path])
        guard verify.exitCode == 0 else {
            throw ModivSelfUpdateError.codesignVerificationFailed(verify.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let display = runTool("/usr/bin/codesign", ["-dv", appURL.path])
        let combined = display.stdout + "\n" + display.stderr
        var teamID: String?
        for line in combined.components(separatedBy: .newlines) {
            if line.hasPrefix("TeamIdentifier=") {
                let raw = String(line.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty && raw != "not set" {
                    teamID = raw
                }
            }
        }

        return ModivBundleSignatureInfo(
            bundleID: bundleID,
            version: version,
            teamID: teamID,
            codesignValid: true
        )
    }

    /// 다운로드된 `.dmg` 또는 `.zip`에서 `Modiv.app`을 추출·서명 검증 후 대상 `.app`을 원자적으로 교체한다.
    /// 교체 중 오류가 발생하면 기존 `.app` 백업에서 즉시 롤백한다.
    @discardableResult
    public static func applyDownloadedArchive(
        _ archiveURL: URL,
        replacing targetAppURL: URL,
        expectedBundleID: String,
        expectedTeamID: String?,
        sha256Verified: Bool = false,
        allowDowngrade: Bool = false
    ) throws -> ModivSelfUpdateReceipt {
        guard sha256Verified else {
            throw NSError(domain: "ModivUpdater", code: 422, userInfo: [NSLocalizedDescriptionKey: "Update requires a verified SHA-256 checksum."])
        }
        let fm = FileManager.default
        let parentDir = targetAppURL.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: parentDir.path) else {
            throw ModivSelfUpdateError.targetNotWritable(targetAppURL)
        }

        let previousInfo = try? inspectSignedBundle(at: targetAppURL)
        let workDir = fm.temporaryDirectory.appendingPathComponent("ModivSelfUpdate-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        var mountedVolumeURL: URL?

        defer {
            if let vol = mountedVolumeURL {
                _ = runTool("/usr/bin/hdiutil", ["detach", vol.path, "-quiet", "-force"])
            }
            try? fm.removeItem(at: workDir)
        }

        // 1. 아카이브 열기 (.dmg 마운트 또는 .zip 해제)
        let ext = archiveURL.pathExtension.lowercased()
        let sourceAppURL: URL
        if ext == "dmg" {
            let attach = runTool("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-plist", archiveURL.path])
            guard attach.exitCode == 0,
                  let plistData = attach.stdout.data(using: .utf8),
                  let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
                  let entities = plist["system-entities"] as? [[String: Any]],
                  let mountPath = entities.compactMap({ $0["mount-point"] as? String }).first else {
                throw ModivSelfUpdateError.invalidArchive(attach.stderr.isEmpty ? "hdiutil attach 실패" : attach.stderr)
            }
            let volURL = URL(fileURLWithPath: mountPath, isDirectory: true)
            mountedVolumeURL = volURL
            guard let found = findAppBundle(in: volURL) else {
                throw ModivSelfUpdateError.appNotFoundInArchive
            }
            sourceAppURL = found
        } else if ext == "zip" {
            let unpackDir = workDir.appendingPathComponent("unpacked", isDirectory: true)
            try fm.createDirectory(at: unpackDir, withIntermediateDirectories: true)
            let unzip = runTool("/usr/bin/ditto", ["-xk", archiveURL.path, unpackDir.path])
            guard unzip.exitCode == 0 else {
                throw ModivSelfUpdateError.invalidArchive(unzip.stderr)
            }
            guard let found = findAppBundle(in: unpackDir) else {
                throw ModivSelfUpdateError.appNotFoundInArchive
            }
            sourceAppURL = found
        } else {
            throw ModivSelfUpdateError.invalidArchive("지원하지 않는 형식: .\(ext)")
        }

        // 2. 스테이징 복사 후 코드 서명 + 번들 ID + 팀 ID 엄격 검증
        let stagedAppURL = workDir.appendingPathComponent("Modiv.app", isDirectory: true)
        let stageCopy = runTool("/usr/bin/ditto", [sourceAppURL.path, stagedAppURL.path])
        guard stageCopy.exitCode == 0 else {
            throw ModivSelfUpdateError.invalidArchive(stageCopy.stderr)
        }

        let newInfo = try inspectSignedBundle(at: stagedAppURL)
        guard newInfo.bundleID == expectedBundleID else {
            throw ModivSelfUpdateError.bundleIDMismatch(expected: expectedBundleID, actual: newInfo.bundleID)
        }
        if let expectedTeamID, !expectedTeamID.isEmpty {
            guard newInfo.teamID == expectedTeamID else {
                throw ModivSelfUpdateError.teamIDMismatch(expected: expectedTeamID, actual: newInfo.teamID ?? "none")
            }
        }
        if !allowDowngrade,
           let prev = previousInfo,
           ModivCommunityClient.isNewerVersion(prev.version, than: newInfo.version) {
            throw ModivSelfUpdateError.downgradeBlocked(current: prev.version, incoming: newInfo.version)
        }

        // 3. 원자적 교체 (기존 앱 백업 -> 신규 복사 -> 사후 서명 재검증 -> 실패 시 롤백)
        let backupURL = parentDir.appendingPathComponent(".\(targetAppURL.lastPathComponent).update-backup-\(UUID().uuidString.prefix(8))")
        let hadExisting = fm.fileExists(atPath: targetAppURL.path)
        if hadExisting {
            try fm.moveItem(at: targetAppURL, to: backupURL)
        }

        do {
            let installCopy = runTool("/usr/bin/ditto", [stagedAppURL.path, targetAppURL.path])
            guard installCopy.exitCode == 0 else {
                throw ModivSelfUpdateError.atomicReplacementFailed(installCopy.stderr)
            }
            let verifiedAfter = try inspectSignedBundle(at: targetAppURL)
            guard verifiedAfter.bundleID == expectedBundleID && verifiedAfter.version == newInfo.version else {
                throw ModivSelfUpdateError.atomicReplacementFailed("교체 후 번들 재검증 불일치")
            }
            if hadExisting {
                try? fm.removeItem(at: backupURL)
            }
            return ModivSelfUpdateReceipt(
                targetAppURL: targetAppURL,
                previousVersion: previousInfo?.version,
                installedVersion: verifiedAfter.version,
                bundleID: verifiedAfter.bundleID,
                teamID: verifiedAfter.teamID,
                sha256Verified: sha256Verified
            )
        } catch {
            // 실패 시 즉시 기존 버전으로 자동 롤백
            try? fm.removeItem(at: targetAppURL)
            if hadExisting && fm.fileExists(atPath: backupURL.path) {
                try? fm.moveItem(at: backupURL, to: targetAppURL)
            }
            throw error
        }
    }

    private static func findAppBundle(in root: URL) -> URL? {
        let fm = FileManager.default
        let direct = root.appendingPathComponent("Modiv.app", isDirectory: true)
        if fm.fileExists(atPath: direct.path) { return direct }
        guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return nil
        }
        return items.first { $0.pathExtension.lowercased() == "app" }
    }

    private static func runTool(_ executable: String, _ args: [String]) -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
        } catch {
            return (-1, "", error.localizedDescription)
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (
            proc.terminationStatus,
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? ""
        )
    }
}
