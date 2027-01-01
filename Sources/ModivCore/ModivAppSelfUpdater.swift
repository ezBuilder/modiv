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
    case installationUnavailable
    case invalidTrustConfiguration
    case versionMismatch(expected: String, actual: String)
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
        case .invalidTrustConfiguration:
            return "The Developer ID team is not configured."
        case .versionMismatch(let expected, let actual):
            return "Update version mismatch: expected \(expected), found \(actual)."
        case .installationUnavailable:
            return "Automatic installation is unavailable until the signing identity and recovery-capable updater are configured and verified."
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

    /// This must be set to the application's Developer ID team in reviewed source before
    /// enabling updates. A value supplied by the downloaded package is not trusted.
    public static let teamIDInfoKey = "ModivUpdaterTeamID"
    /// Only set true in reviewed source after trusted signing and recovery acceptance.
    public static let signedAcceptanceComplete = false

    public static func configuredTeamID(in appURL: URL) -> String? {
        let infoURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let teamID = plist[teamIDInfoKey] as? String, teamID.count == 10,
              teamID.unicodeScalars.allSatisfy({ (48...57).contains($0.value) || (65...90).contains($0.value) }) else { return nil }
        return teamID
    }
    public static let distributionBundleID = "app.ezbuilder.modiv"
    public static let updaterIdentifier = "app.ezbuilder.modiv.updater"

    /// Validate an installed or staged app against the application's pinned Developer ID.
    /// `--deep --strict` checks nested code integrity. The independently signed
    /// updater helper is also checked against its own identifier and the same team.
    public static func inspectTrustedDistribution(at appURL: URL, expectedTeamID: String) throws -> ModivBundleSignatureInfo {
        guard expectedTeamID.count == 10,
              expectedTeamID.unicodeScalars.allSatisfy({ (48...57).contains($0.value) || (65...90).contains($0.value) }) else {
            throw ModivSelfUpdateError.invalidTrustConfiguration
        }
        let info = try inspectSignedBundle(at: appURL)
        guard info.bundleID == distributionBundleID else {
            throw ModivSelfUpdateError.bundleIDMismatch(expected: distributionBundleID, actual: info.bundleID)
        }
        guard info.teamID == expectedTeamID else {
            throw ModivSelfUpdateError.teamIDMismatch(expected: expectedTeamID, actual: info.teamID ?? "none")
        }
        let requirement = "=anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"\(expectedTeamID)\" and identifier \"\(distributionBundleID)\""
        let appVerify = runTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R", requirement, appURL.path])
        guard appVerify.exitCode == 0 else {
            throw ModivSelfUpdateError.codesignVerificationFailed(appVerify.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let helperURL = appURL.appendingPathComponent("Contents/Library/Helpers/ModivUpdater")
        try inspectTrustedHelper(at: helperURL, expectedTeamID: expectedTeamID)
        // Deep verification checks integrity; also require the configured Team ID on
        // every nested code bundle and executable shipped in the standard locations.
        let teamRequirement = "=anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"\(expectedTeamID)\""
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        for component in ["Frameworks", "PlugIns", "XPCServices", "Library"] {
            let root = contents.appendingPathComponent(component, isDirectory: true)
            guard FileManager.default.fileExists(atPath: root.path) else { continue }
            guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isExecutableKey, .isSymbolicLinkKey], options: []) else {
                throw ModivSelfUpdateError.codesignVerificationFailed("Cannot enumerate nested code")
            }
            for case let url as URL in enumerator {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isExecutableKey, .isSymbolicLinkKey])
                if values.isSymbolicLink == true { continue }
                let extensionIsCode = ["app", "framework", "xpc", "appex", "dylib", "so"].contains(url.pathExtension.lowercased())
                let helperExecutable = url.path.contains("/Helpers/") && values.isRegularFile == true && values.isExecutable == true
                guard extensionIsCode || helperExecutable else { continue }
                let nested = runTool("/usr/bin/codesign", ["--verify", "--strict", "-R", teamRequirement, url.path])
                guard nested.exitCode == 0 else {
                    throw ModivSelfUpdateError.codesignVerificationFailed("Nested code signature failed: \(url.lastPathComponent)")
                }
            }
        }
        return info
    }

    public static func inspectTrustedHelper(at helperURL: URL, expectedTeamID: String) throws {
        guard expectedTeamID.count == 10,
              expectedTeamID.unicodeScalars.allSatisfy({ (48...57).contains($0.value) || (65...90).contains($0.value) }) else {
            throw ModivSelfUpdateError.invalidTrustConfiguration
        }
        let requirement = "=anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"\(expectedTeamID)\" and identifier \"\(updaterIdentifier)\""
        let check = runTool("/usr/bin/codesign", ["--verify", "--strict", "-R", requirement, helperURL.path])
        guard check.exitCode == 0 else { throw ModivSelfUpdateError.codesignVerificationFailed("Updater helper signature failed.") }
    }

    /// Check version and identity after cryptographic signature inspection.
    public static func validateUpdateIdentities(current: ModivBundleSignatureInfo,
                                                candidate: ModivBundleSignatureInfo,
                                                expectedVersion: String,
                                                expectedTeamID: String) throws {
        guard expectedTeamID.count == 10,
              expectedTeamID.unicodeScalars.allSatisfy({ (48...57).contains($0.value) || (65...90).contains($0.value) }) else {
            throw ModivSelfUpdateError.invalidTrustConfiguration
        }
        for info in [current, candidate] {
            guard info.codesignValid else { throw ModivSelfUpdateError.codesignVerificationFailed("Signature invalid") }
            guard info.bundleID == distributionBundleID else {
                throw ModivSelfUpdateError.bundleIDMismatch(expected: distributionBundleID, actual: info.bundleID)
            }
            guard info.teamID == expectedTeamID else {
                throw ModivSelfUpdateError.teamIDMismatch(expected: expectedTeamID, actual: info.teamID ?? "none")
            }
        }
        guard candidate.version == expectedVersion else {
            throw ModivSelfUpdateError.versionMismatch(expected: expectedVersion, actual: candidate.version)
        }
        let pattern = #"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$"#
        guard current.version.range(of: pattern, options: .regularExpression) != nil,
              expectedVersion.range(of: pattern, options: .regularExpression) != nil,
              ModivCommunityClient.isNewerVersion(expectedVersion, than: current.version) else {
            throw ModivSelfUpdateError.downgradeBlocked(current: current.version, incoming: expectedVersion)
        }
    }

    /// Installation remains disabled until the application has a configured signing identity,
    /// an independent updater, and recoverable atomic replacement.
    @discardableResult
    public static func applyDownloadedArchive(
        _ artifact: VerifiedUpdateArtifact,
        replacing targetAppURL: URL,
        expectedBundleID: String,
        expectedTeamID: String?
    ) throws -> ModivSelfUpdateReceipt {
        throw ModivSelfUpdateError.installationUnavailable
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
