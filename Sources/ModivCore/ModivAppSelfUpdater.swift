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

public struct ModivStagedUpdate: Sendable, Equatable {
    public let workDir: URL
    public let stagedAppURL: URL
    public let targetAppURL: URL
    public let previousVersion: String?
    public let signatureInfo: ModivBundleSignatureInfo
    public let sha256Verified: Bool

    public init(
        workDir: URL,
        stagedAppURL: URL,
        targetAppURL: URL,
        previousVersion: String?,
        signatureInfo: ModivBundleSignatureInfo,
        sha256Verified: Bool
    ) {
        self.workDir = workDir
        self.stagedAppURL = stagedAppURL
        self.targetAppURL = targetAppURL
        self.previousVersion = previousVersion
        self.signatureInfo = signatureInfo
        self.sha256Verified = sha256Verified
    }
}

public struct ModivUpdateHelperPlan: Sendable, Equatable {
    public let helperScriptURL: URL
    public let logFileURL: URL
    public let statusFileURL: URL
    public let backupAppURL: URL
    public let stagedUpdate: ModivStagedUpdate

    public init(
        helperScriptURL: URL,
        logFileURL: URL,
        statusFileURL: URL,
        backupAppURL: URL,
        stagedUpdate: ModivStagedUpdate
    ) {
        self.helperScriptURL = helperScriptURL
        self.logFileURL = logFileURL
        self.statusFileURL = statusFileURL
        self.backupAppURL = backupAppURL
        self.stagedUpdate = stagedUpdate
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

    /// 다운로드된 `.dmg` 또는 `.zip`을 앱 번들 밖 임시 위치에 압축 해제·격리 속성 제거·코드서명/팀 ID/번들 ID/다운그레이드 검증까지 완료한다.
    public static func stageAndVerifyArchive(
        _ archiveURL: URL,
        for targetAppURL: URL,
        expectedBundleID: String,
        expectedTeamID: String?,
        sha256Verified: Bool = false,
        allowDowngrade: Bool = false
    ) throws -> ModivStagedUpdate {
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
        var succeeded = false

        defer {
            if let vol = mountedVolumeURL {
                _ = runTool("/usr/bin/hdiutil", ["detach", vol.path, "-quiet", "-force"])
            }
            if !succeeded {
                try? fm.removeItem(at: workDir)
            }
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

        // 2. 스테이징 복사 후 격리 속성(com.apple.quarantine) 제거 + 코드 서명 + 번들 ID + 팀 ID 엄격 검증
        let stagedAppURL = workDir.appendingPathComponent("Modiv.app", isDirectory: true)
        let stageCopy = runTool("/usr/bin/ditto", [sourceAppURL.path, stagedAppURL.path])
        guard stageCopy.exitCode == 0 else {
            throw ModivSelfUpdateError.invalidArchive(stageCopy.stderr)
        }
        _ = runTool("/usr/bin/xattr", ["-dr", "com.apple.quarantine", stagedAppURL.path])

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

        succeeded = true
        return ModivStagedUpdate(
            workDir: workDir,
            stagedAppURL: stagedAppURL,
            targetAppURL: targetAppURL,
            previousVersion: previousInfo?.version,
            signatureInfo: newInfo,
            sha256Verified: sha256Verified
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
        let staged = try stageAndVerifyArchive(
            archiveURL,
            for: targetAppURL,
            expectedBundleID: expectedBundleID,
            expectedTeamID: expectedTeamID,
            sha256Verified: sha256Verified,
            allowDowngrade: allowDowngrade
        )
        let fm = FileManager.default
        defer { try? fm.removeItem(at: staged.workDir) }

        let parentDir = targetAppURL.deletingLastPathComponent()
        let backupURL = parentDir.appendingPathComponent(".\(targetAppURL.lastPathComponent).update-backup-\(UUID().uuidString.prefix(8))")
        let hadExisting = fm.fileExists(atPath: targetAppURL.path)
        if hadExisting {
            try fm.moveItem(at: targetAppURL, to: backupURL)
        }

        do {
            let installCopy = runTool("/usr/bin/ditto", [staged.stagedAppURL.path, targetAppURL.path])
            guard installCopy.exitCode == 0 else {
                throw ModivSelfUpdateError.atomicReplacementFailed(installCopy.stderr)
            }
            _ = runTool("/usr/bin/xattr", ["-dr", "com.apple.quarantine", targetAppURL.path])
            let verifiedAfter = try inspectSignedBundle(at: targetAppURL)
            guard verifiedAfter.bundleID == expectedBundleID && verifiedAfter.version == staged.signatureInfo.version else {
                throw ModivSelfUpdateError.atomicReplacementFailed("교체 후 번들 재검증 불일치")
            }
            if hadExisting {
                try? fm.removeItem(at: backupURL)
            }
            return ModivSelfUpdateReceipt(
                targetAppURL: targetAppURL,
                previousVersion: staged.previousVersion,
                installedVersion: verifiedAfter.version,
                bundleID: verifiedAfter.bundleID,
                teamID: verifiedAfter.teamID,
                sha256Verified: sha256Verified
            )
        } catch {
            try? fm.removeItem(at: targetAppURL)
            if hadExisting && fm.fileExists(atPath: backupURL.path) {
                try? fm.moveItem(at: backupURL, to: targetAppURL)
            }
            throw error
        }
    }

    /// 앱 번들 밖 임시 위치에 독립 설치 헬퍼 스크립트를 생성한다.
    /// 헬퍼는 본 앱과 데몬 PID가 모두 종료될 때까지 기다린 뒤 백업 rename -> 원자적 교체 -> 격리 해제 -> 서명 재검증 -> 자동 재실행(실패 시 롤백 후 재실행)을 수행한다.
    public static func prepareInstallHelper(
        staged: ModivStagedUpdate,
        waitPIDs: [pid_t],
        relaunch: Bool = true,
        waitTimeoutSeconds: Int = 15,
        relaunchEnv: [String: String] = [:],
        injectFailureStage: String? = nil
    ) throws -> ModivUpdateHelperPlan {
        let fm = FileManager.default
        let parentDir = staged.targetAppURL.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: parentDir.path) else {
            throw ModivSelfUpdateError.targetNotWritable(staged.targetAppURL)
        }

        let backupURL = parentDir.appendingPathComponent(".\(staged.targetAppURL.lastPathComponent).update-backup-\(UUID().uuidString.prefix(8))")
        let helperURL = staged.workDir.appendingPathComponent("modiv-install-helper.sh", isDirectory: false)
        let logURL = staged.workDir.appendingPathComponent("install-helper.log", isDirectory: false)
        let statusURL = staged.workDir.appendingPathComponent("install-status.txt", isDirectory: false)

        let uniquePIDs = Array(Set(waitPIDs.filter { $0 > 1 })).sorted()
        let pidListStr = uniquePIDs.map(String.init).joined(separator: " ")

        var openEnvArgs = ""
        for (key, value) in relaunchEnv.sorted(by: { $0.key < $1.key }) where !key.isEmpty && !value.isEmpty {
            openEnvArgs += " --env \(shellQuote("\(key)=\(value)"))"
        }

        let script = """
        #!/bin/sh
        trap '' HUP
        set -u

        STAGED_APP=\(shellQuote(staged.stagedAppURL.path))
        TARGET_APP=\(shellQuote(staged.targetAppURL.path))
        BACKUP_APP=\(shellQuote(backupURL.path))
        LOG_FILE=\(shellQuote(logURL.path))
        STATUS_FILE=\(shellQuote(statusURL.path))
        EXPECTED_BUNDLE_ID=\(shellQuote(staged.signatureInfo.bundleID))
        EXPECTED_VERSION=\(shellQuote(staged.signatureInfo.version))
        WAIT_PIDS=\(shellQuote(pidListStr))
        WAIT_TIMEOUT=\(max(1, waitTimeoutSeconds))
        RELAUNCH=\(relaunch ? "1" : "0")
        INJECT_FAILURE=\(shellQuote(injectFailureStage ?? ""))
        HAD_EXISTING=0

        log() {
            printf '[%s] %s\\n' "$(/bin/date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG_FILE"
        }

        write_status() {
            printf 'status=%s\\nversion=%s\\nreason=%s\\n' "$1" "$2" "$3" > "$STATUS_FILE"
        }

        relaunch_app() {
            if [ "$RELAUNCH" = "1" ] && [ -d "$TARGET_APP" ]; then
                log "Relaunching $TARGET_APP"
                /usr/bin/open -n\(openEnvArgs) "$TARGET_APP" >> "$LOG_FILE" 2>&1 || true
            fi
        }

        rollback_and_exit() {
            REASON="$1"
            log "ERROR: $REASON — rolling back"
            /bin/rm -rf "$TARGET_APP" 2>/dev/null || true
            if [ "$HAD_EXISTING" = "1" ] && [ -e "$BACKUP_APP" ]; then
                /bin/mv "$BACKUP_APP" "$TARGET_APP" >> "$LOG_FILE" 2>&1 || true
                log "Restored backup to $TARGET_APP"
            fi
            /bin/rm -rf "$STAGED_APP" 2>/dev/null || true
            write_status "rolled_back" "" "$REASON"
            relaunch_app
            exit 1
        }

        log "Helper started for target=$TARGET_APP expected=$EXPECTED_BUNDLE_ID@$EXPECTED_VERSION pids=[$WAIT_PIDS]"

        # 1. Wait for main app and all owned daemon PIDs to exit (single-PID only)
        if [ -n "$WAIT_PIDS" ]; then
            DEADLINE=$(( $(/bin/date +%s) + WAIT_TIMEOUT ))
            while :; do
                ANY_ALIVE=0
                for PID in $WAIT_PIDS; do
                    if /bin/kill -0 "$PID" 2>/dev/null; then
                        ANY_ALIVE=1
                    fi
                done
                if [ "$ANY_ALIVE" -eq 0 ]; then
                    break
                fi
                if [ "$(/bin/date +%s)" -ge "$DEADLINE" ]; then
                    log "Wait timeout reached; sending SIGTERM to remaining PIDs"
                    for PID in $WAIT_PIDS; do
                        if /bin/kill -0 "$PID" 2>/dev/null; then
                            /bin/kill -TERM "$PID" 2>/dev/null || true
                        fi
                    done
                    /bin/sleep 1
                    for PID in $WAIT_PIDS; do
                        if /bin/kill -0 "$PID" 2>/dev/null; then
                            log "Escalating SIGKILL to PID $PID"
                            /bin/kill -KILL "$PID" 2>/dev/null || true
                        fi
                    done
                    /bin/sleep 0.3
                    break
                fi
                /bin/sleep 0.1
            done
        fi
        log "All waited PIDs exited"

        # 2. Atomic rename of existing bundle to backup
        /bin/rm -rf "$BACKUP_APP" 2>/dev/null || true
        if [ -e "$TARGET_APP" ]; then
            if ! /bin/mv "$TARGET_APP" "$BACKUP_APP" >> "$LOG_FILE" 2>&1; then
                write_status "failed" "" "backup_rename_failed"
                exit 1
            fi
            HAD_EXISTING=1
            log "Moved existing app to backup $BACKUP_APP"
        fi

        if [ "$INJECT_FAILURE" = "after_backup" ]; then
            rollback_and_exit "injected_failure_after_backup"
        fi

        # 3. Install staged app + clear quarantine attribute
        if ! /usr/bin/ditto "$STAGED_APP" "$TARGET_APP" >> "$LOG_FILE" 2>&1; then
            rollback_and_exit "ditto_install_failed"
        fi
        /usr/bin/xattr -dr com.apple.quarantine "$TARGET_APP" >> "$LOG_FILE" 2>&1 || true

        # 4. Post-install verification (codesign + BundleID + Version)
        if [ "$INJECT_FAILURE" = "post_verify" ]; then
            rollback_and_exit "injected_failure_post_verify"
        fi
        if ! /usr/bin/codesign --verify --deep --strict "$TARGET_APP" >> "$LOG_FILE" 2>&1; then
            rollback_and_exit "post_codesign_verify_failed"
        fi
        ACTUAL_BUNDLE_ID=$(/usr/bin/plutil -extract CFBundleIdentifier raw "$TARGET_APP/Contents/Info.plist" 2>/dev/null || true)
        ACTUAL_VERSION=$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$TARGET_APP/Contents/Info.plist" 2>/dev/null || true)
        if [ "$ACTUAL_BUNDLE_ID" != "$EXPECTED_BUNDLE_ID" ] || [ "$ACTUAL_VERSION" != "$EXPECTED_VERSION" ]; then
            rollback_and_exit "post_plist_mismatch_${ACTUAL_BUNDLE_ID}_${ACTUAL_VERSION}"
        fi

        # 5. Cleanup backup + staged payload, record success, and relaunch
        if [ "$HAD_EXISTING" = "1" ] && [ -e "$BACKUP_APP" ]; then
            /bin/rm -rf "$BACKUP_APP" >> "$LOG_FILE" 2>&1 || true
        fi
        /bin/rm -rf "$STAGED_APP" 2>/dev/null || true
        log "Swap succeeded: $ACTUAL_BUNDLE_ID @ $ACTUAL_VERSION"
        write_status "ok" "$ACTUAL_VERSION" ""
        relaunch_app
        exit 0
        """

        try script.write(to: helperURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: NSNumber(value: Int16(0o755))], ofItemAtPath: helperURL.path)

        return ModivUpdateHelperPlan(
            helperScriptURL: helperURL,
            logFileURL: logURL,
            statusFileURL: statusURL,
            backupAppURL: backupURL,
            stagedUpdate: staged
        )
    }

    /// 준비된 외부 설치 헬퍼를 분리된 프로세스로 기동한다.
    @discardableResult
    public static func launchInstallHelper(_ plan: ModivUpdateHelperPlan) throws -> pid_t {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [plan.helperScriptURL.path]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        return proc.processIdentifier
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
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
