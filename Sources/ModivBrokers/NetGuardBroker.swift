import CoreWLAN
import Foundation
import Security

// MARK: - Network & Persistence Audit Models

public struct NetworkConnectionRow: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let pid: Int32
    public let processName: String
    public let protocolName: String
    public let localEndpoint: String
    public let remoteEndpoint: String
    public let state: String
    public let isExternal: Bool
    public let remoteScope: NetworkAddressScope

    public init(
        pid: Int32,
        processName: String,
        protocolName: String,
        localEndpoint: String,
        remoteEndpoint: String,
        state: String,
        isExternal: Bool,
        remoteScope: NetworkAddressScope? = nil
    ) {
        self.id = "\(pid)-\(protocolName)-\(localEndpoint)-\(remoteEndpoint)"
        self.pid = pid
        self.processName = processName
        self.protocolName = protocolName
        self.localEndpoint = localEndpoint
        self.remoteEndpoint = remoteEndpoint
        self.state = state
        let resolvedScope = remoteScope ?? NetGuardLogic.classifyEndpointScope(remoteEndpoint)
        self.remoteScope = resolvedScope
        self.isExternal = isExternal
    }
}

public enum CodeSignTrustLevel: String, Codable, Sendable, Equatable, CaseIterable {
    case appleSigned
    case developerID
    case adHocSigned
    case tampered
    case unsignedWarning
    case verificationFailed
    case missingBinary

    public var isWarning: Bool {
        switch self {
        case .appleSigned, .developerID:
            return false
        case .adHocSigned, .tampered, .unsignedWarning, .verificationFailed, .missingBinary:
            return true
        }
    }

    public var severityRank: Int {
        switch self {
        case .tampered: return 0
        case .unsignedWarning: return 1
        case .adHocSigned: return 2
        case .missingBinary: return 3
        case .verificationFailed: return 4
        case .developerID: return 5
        case .appleSigned: return 6
        }
    }

    public var l10nKey: String {
        switch self {
        case .appleSigned: return "netguard.trust.apple"
        case .developerID: return "netguard.trust.developer_id"
        case .adHocSigned: return "netguard.trust.adhoc"
        case .tampered: return "netguard.trust.tampered"
        case .unsignedWarning: return "netguard.trust.unsigned"
        case .verificationFailed: return "netguard.trust.failed"
        case .missingBinary: return "netguard.trust.missing"
        }
    }

    public var titleKo: String {
        switch self {
        case .appleSigned: return "Apple 공식 서명"
        case .developerID: return "Developer ID 검증"
        case .adHocSigned: return "임시 서명 (Ad-Hoc)"
        case .tampered: return "서명 변조됨"
        case .unsignedWarning: return "서명 없음 (주의)"
        case .verificationFailed: return "서명 확인 실패"
        case .missingBinary: return "실행 파일 없음"
        }
    }
}

public struct PersistenceItem: Identifiable, Sendable, Equatable {
    public var id: String { plistPath }
    public let label: String
    public let plistPath: String
    public let executablePath: String
    public let programArguments: [String]
    public let scope: String
    public let runAtLoad: Bool
    public let trustLevel: CodeSignTrustLevel
    public let interpreterInfo: InterpreterScriptInfo?
    public let plistSHA256: String?

    public var needsAttention: Bool {
        trustLevel.isWarning || interpreterInfo != nil
    }

    public init(
        label: String,
        plistPath: String,
        executablePath: String,
        scope: String,
        runAtLoad: Bool,
        trustLevel: CodeSignTrustLevel,
        programArguments: [String] = [],
        interpreterInfo: InterpreterScriptInfo? = nil,
        plistSHA256: String? = nil
    ) {
        self.label = label
        self.plistPath = plistPath
        self.executablePath = executablePath
        self.programArguments = programArguments
        self.scope = scope
        self.runAtLoad = runAtLoad
        self.trustLevel = trustLevel
        self.interpreterInfo = interpreterInfo
        self.plistSHA256 = plistSHA256
    }
}

public struct WiFiDiagnosticsSnapshot: Sendable, Equatable {
    /// 위치 권한이 없어 이름을 읽지 못하면 빈 문자열.
    public let ssid: String
    public let channel: Int
    public let bandLabel: String
    public let rssiDBm: Int
    public let noiseDBm: Int
    public let snrDB: Int
    public let transmitRateMbps: Double
    /// 화면에서 `L10n.t`로 옮기는 문구 키.
    public let securityLabel: String
    public let qualityLabelKo: String

    /// 화면 표시용 품질 문구 키. 기준은 `qualityLabelKo`와 같다.
    public var qualityKey: String {
        if snrDB >= 35 { return "netguard.wifi.quality_excellent" }
        if snrDB >= 22 { return "netguard.wifi.quality_good" }
        return "netguard.wifi.quality_weak"
    }

    public init(
        ssid: String,
        channel: Int,
        bandLabel: String,
        rssiDBm: Int,
        noiseDBm: Int,
        transmitRateMbps: Double,
        securityLabel: String
    ) {
        self.ssid = ssid
        self.channel = channel
        self.bandLabel = bandLabel
        self.rssiDBm = rssiDBm
        self.noiseDBm = noiseDBm
        self.snrDB = max(0, rssiDBm - noiseDBm)
        self.transmitRateMbps = transmitRateMbps
        self.securityLabel = securityLabel
        if snrDB >= 35 {
            self.qualityLabelKo = "최상 (안정)"
        } else if snrDB >= 22 {
            self.qualityLabelKo = "양호"
        } else {
            self.qualityLabelKo = "신호 약함"
        }
    }
}

// MARK: - Injectable Process Runner

public struct NetGuardCommandOutput: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool
    public let launchError: String?

    public init(
        exitCode: Int32,
        stdout: String,
        stderr: String = "",
        timedOut: Bool = false,
        launchError: String? = nil
    ) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
        self.launchError = launchError
    }
}

public struct NetGuardAuditSnapshot: Sendable, Equatable {
    public let connectionsResult: ConnectionScanResult
    public let persistenceResult: PersistenceScanResult
    public let wifi: WiFiDiagnosticsSnapshot?

    public init(
        connectionsResult: ConnectionScanResult,
        persistenceResult: PersistenceScanResult,
        wifi: WiFiDiagnosticsSnapshot?
    ) {
        self.connectionsResult = connectionsResult
        self.persistenceResult = persistenceResult
        self.wifi = wifi
    }
}

// MARK: - NetGuardBroker

public final class NetGuardBroker: @unchecked Sendable {
    public static let shared = NetGuardBroker()

    public typealias CommandRunner = @Sendable (_ executable: String, _ arguments: [String], _ timeout: TimeInterval) -> NetGuardCommandOutput
    public typealias WiFiProvider = @Sendable () -> WiFiDiagnosticsSnapshot?

    public static let defaultConnectionTimeout: TimeInterval = 5.0
    public static let defaultPersistenceTimeout: TimeInterval = 10.0

    private let lock = NSLock()
    private let lifecycleLock = NSLock()
    private let persistenceSnapshotLock = NSLock()
    private let workQueue = DispatchQueue(label: "modiv.netguard.audit", qos: .userInitiated)
    private let snapshotStoreURL: URL?
    private let commandRunner: CommandRunner
    private let wifiProvider: WiFiProvider
    private let backgroundPersistenceDirectories: [(scope: String, path: String)]?

    private var cachedConnectionResult = ConnectionScanResult(connections: [], status: .idle, scannedAt: .distantPast)
    private var lastConnScanAt: Date = .distantPast
    private var cachedPersistenceResult = PersistenceScanResult(items: [])
    private var cachedWiFi: WiFiDiagnosticsSnapshot?
    private var backgroundTimer: DispatchSourceTimer?
    private var isActivated: Bool = false
    private var backgroundScanCount: Int = 0
    private var lifecycleGeneration: UInt64 = 0

    public init(
        snapshotStoreURL: URL? = NetGuardBroker.defaultSnapshotStoreURL(),
        commandRunner: @escaping CommandRunner = NetGuardBroker.defaultCommandRunner,
        wifiProvider: @escaping WiFiProvider = NetGuardBroker.defaultWiFiProvider,
        backgroundPersistenceDirectories: [(scope: String, path: String)]? = nil
    ) {
        self.snapshotStoreURL = snapshotStoreURL
        self.commandRunner = commandRunner
        self.wifiProvider = wifiProvider
        self.backgroundPersistenceDirectories = backgroundPersistenceDirectories
    }

    public static func defaultSnapshotStoreURL() -> URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return appSupport
            .appendingPathComponent(ModivIdentity.id, isDirectory: true)
            .appendingPathComponent("Vaults", isDirectory: true)
            .appendingPathComponent("modiv.netguard", isDirectory: true)
            .appendingPathComponent("data", isDirectory: true)
            .appendingPathComponent("netguard-persistence-snapshot.json")
    }

    // MARK: - Lifecycle (Headless Background Operation)

    /// A nil or denied provider stops background monitoring. The caller must
    /// authorize the connection operation before returning a result.
    public func activate(refreshInterval: TimeInterval = 30.0,
                         authorizedConnections: (@Sendable () -> ConnectionScanResult?)? = nil) {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        lock.lock()
        guard !isActivated, let authorizedConnections else { lock.unlock(); return }
        isActivated = true
        lifecycleGeneration &+= 1
        let generation = lifecycleGeneration
        let timer = DispatchSource.makeTimerSource(queue: workQueue)
        let interval = max(1.0, refreshInterval)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            self?.performBackgroundRefresh(includePersistence: false, generation: generation,
                                           authorizedConnections: authorizedConnections)
        }
        backgroundTimer = timer
        timer.resume()
        lock.unlock()
        workQueue.async { [weak self] in
            self?.performBackgroundRefresh(includePersistence: true, generation: generation,
                                           authorizedConnections: authorizedConnections)
        }
    }

    public func suspend() {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        lock.lock()
        isActivated = false
        lifecycleGeneration &+= 1
        backgroundTimer?.cancel()
        backgroundTimer = nil
        lock.unlock()
    }

    public func teardown() {
        suspend()
        lock.lock()
        cachedConnectionResult = ConnectionScanResult(connections: [], status: .idle, scannedAt: .distantPast)
        lastConnScanAt = .distantPast
        cachedPersistenceResult = PersistenceScanResult(items: [])
        cachedWiFi = nil
        backgroundScanCount = 0
        lock.unlock()
    }

    public var isMonitoringActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isActivated
    }

    public var completedBackgroundScanCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return backgroundScanCount
    }

    private func isCurrentGeneration(_ generation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isActivated && lifecycleGeneration == generation
    }

    private func performBackgroundRefresh(includePersistence: Bool, generation: UInt64,
                                          authorizedConnections: @Sendable () -> ConnectionScanResult?) {
        guard isCurrentGeneration(generation) else { return }
        guard let connResult = authorizedConnections() else {
            lock.lock()
            if isActivated && lifecycleGeneration == generation {
                isActivated = false
                lifecycleGeneration &+= 1
                backgroundTimer?.cancel()
                backgroundTimer = nil
            }
            lock.unlock()
            return
        }
        guard isCurrentGeneration(generation) else { return }
        let wifi = wifiProvider()
        guard isCurrentGeneration(generation) else { return }
        if includePersistence {
            _ = scanPersistenceDetailed(directories: backgroundPersistenceDirectories, timeout: Self.defaultPersistenceTimeout,
                                        backgroundGeneration: generation)
        }
        lock.lock()
        if isActivated && lifecycleGeneration == generation {
            cachedWiFi = wifi
            cachedConnectionResult = connResult
            lastConnScanAt = connResult.scannedAt
            backgroundScanCount += 1
        }
        lock.unlock()
    }

    // MARK: - 1. Outbound Network Socket Parser & Timed lsof Runner

    public static func parseLsofSocketOutput(_ output: String) -> [NetworkConnectionRow] {
        NetGuardLogic.parseLsofSocketOutput(output)
    }

    public static func defaultCommandRunner(
        executable: String,
        arguments: [String],
        timeout: TimeInterval
    ) -> NetGuardCommandOutput {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        task.standardOutput = outPipe
        task.standardError = errPipe

        let doneSemaphore = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in
            doneSemaphore.signal()
        }

        do {
            try task.run()
        } catch {
            return NetGuardCommandOutput(
                exitCode: -1,
                stdout: "",
                stderr: "",
                timedOut: false,
                launchError: error.localizedDescription
            )
        }

        let readGroup = DispatchGroup()
        let dataLock = NSLock()
        var outData = Data()
        var errData = Data()

        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            dataLock.lock()
            outData = data
            dataLock.unlock()
            readGroup.leave()
        }

        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = errPipe.fileHandleForReading.readDataToEndOfFile()
            dataLock.lock()
            errData = data
            dataLock.unlock()
            readGroup.leave()
        }

        let effectiveTimeout = max(0.1, timeout)
        if doneSemaphore.wait(timeout: .now() + effectiveTimeout) == .timedOut {
            if task.isRunning {
                task.terminate()
            }
            return NetGuardCommandOutput(
                exitCode: -1,
                stdout: "",
                stderr: "",
                timedOut: true,
                launchError: nil
            )
        }

        _ = readGroup.wait(timeout: .now() + 1.0)
        dataLock.lock()
        let stdout = String(decoding: outData, as: UTF8.self)
        let stderr = String(decoding: errData, as: UTF8.self)
        dataLock.unlock()

        return NetGuardCommandOutput(
            exitCode: task.terminationStatus,
            stdout: stdout,
            stderr: stderr,
            timedOut: false,
            launchError: nil
        )
    }

    public func scanActiveConnectionsDetailed(
        forceRefresh: Bool = false,
        timeout: TimeInterval = NetGuardBroker.defaultConnectionTimeout
    ) -> ConnectionScanResult {
        lock.lock()
        if !forceRefresh,
           Date().timeIntervalSince(lastConnScanAt) < 8.0,
           cachedConnectionResult.status != .idle {
            let copy = cachedConnectionResult
            lock.unlock()
            return copy
        }
        lock.unlock()

        let output = commandRunner("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:ESTABLISHED"], timeout)
        let result: ConnectionScanResult

        if output.timedOut {
            result = ConnectionScanResult(connections: [], status: .timedOut(timeout), scannedAt: Date())
        } else if let launchError = output.launchError {
            result = ConnectionScanResult(connections: [], status: .failed(launchError), scannedAt: Date())
        } else if output.exitCode == 0 {
            let parsed = Self.parseLsofSocketOutput(output.stdout)
            let status: ConnectionScanStatus = parsed.isEmpty ? .noConnections : .succeeded
            result = ConnectionScanResult(connections: parsed, status: status, scannedAt: Date())
        } else if output.exitCode == 1,
                  output.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  output.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // lsof exits with status 1 and empty stdout/stderr when no matching sockets exist.
            result = ConnectionScanResult(connections: [], status: .noConnections, scannedAt: Date())
        } else {
            let trimmedErr = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let reason = trimmedErr.isEmpty ? "lsof exit \(output.exitCode)" : trimmedErr
            result = ConnectionScanResult(connections: [], status: .failed(reason), scannedAt: Date())
        }

        lock.lock()
        cachedConnectionResult = result
        lastConnScanAt = result.scannedAt
        lock.unlock()
        return result
    }

    public func scanActiveConnections(forceRefresh: Bool = false) -> [NetworkConnectionRow] {
        scanActiveConnectionsDetailed(forceRefresh: forceRefresh).connections
    }

    // MARK: - 2. Persistence Auditor & Real Code Signature Verification

    public static func defaultPersistenceDirectories(homePath: String = NSHomeDirectory()) -> [(scope: String, path: String)] {
        [
            ("사용자 LaunchAgents", (homePath as NSString).appendingPathComponent("Library/LaunchAgents")),
            ("시스템 LaunchAgents", "/Library/LaunchAgents"),
            ("시스템 LaunchDaemons", "/Library/LaunchDaemons")
        ]
    }

    private static let appleRequirementString = "anchor apple"
    private static let developerIDRequirementString =
        "anchor apple generic and ((certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13]) or certificate leaf[field.1.2.840.113635.100.6.1.9]) and certificate leaf[subject.OU]"

    private static func isTamperedStatus(_ status: OSStatus) -> Bool {
        switch status {
        case errSecCSSignatureFailed,
             errSecCSSignatureInvalid,
             errSecCSSignatureNotVerifiable,
             errSecCSSignatureUnsupported,
             errSecCSBadResource,
             errSecCSResourcesNotFound,
             errSecCSResourcesNotSealed,
             errSecCSResourceDirectoryFailed,
             errSecCSBadObjectFormat,
             errSecCSStaticCodeChanged,
             errSecCSInfoPlistFailed,
             errSecCSBadDictionaryFormat,
             errSecCSBadNestedCode:
            return true
        default:
            return false
        }
    }

    public static func evaluateBinaryTrust(path: String) -> CodeSignTrustLevel {
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else {
            return .missingBinary
        }

        let url = URL(fileURLWithPath: path) as CFURL
        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(url, [], &staticCode)
        guard createStatus == errSecSuccess, let code = staticCode else {
            if createStatus == errSecCSUnsigned {
                return .unsignedWarning
            }
            return .verificationFailed
        }

        // 1. Cryptographic signature & integrity validation
        // 유니버설 파일은 기본값으로 이 맥의 아키텍처만 검사하므로, 나머지 조각의 변조도 잡도록 전부 검사한다.
        let allArchitectures = SecCSFlags(rawValue: kSecCSCheckAllArchitectures)
        let validityStatus = SecStaticCodeCheckValidity(code, allArchitectures, nil)
        if validityStatus == errSecCSUnsigned {
            return .unsignedWarning
        }
        if validityStatus != errSecSuccess {
            return isTamperedStatus(validityStatus) ? .tampered : .verificationFailed
        }

        // 2. Check signing flags to detect ad-hoc signatures (even if identifier pretends to be com.apple.*)
        var infoCF: CFDictionary?
        let infoStatus = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF)
        if infoStatus == errSecSuccess, let info = infoCF as? [String: Any] {
            if let flagsNumber = info[kSecCodeInfoFlags as String] as? NSNumber {
                let flags = flagsNumber.uint32Value
                if (flags & SecCodeSignatureFlags.adhoc.rawValue) != 0 {
                    return .adHocSigned
                }
            }
        }

        // 3. Verify Apple trust anchor requirement (`anchor apple`)
        var appleReq: SecRequirement?
        if SecRequirementCreateWithString(appleRequirementString as CFString, [], &appleReq) == errSecSuccess,
           let appleReq,
           SecStaticCodeCheckValidity(code, allArchitectures, appleReq) == errSecSuccess {
            return .appleSigned
        }

        // 4. Verify Developer ID / Mac App Store requirement
        var devIDReq: SecRequirement?
        if SecRequirementCreateWithString(developerIDRequirementString as CFString, [], &devIDReq) == errSecSuccess,
           let devIDReq,
           SecStaticCodeCheckValidity(code, allArchitectures, devIDReq) == errSecSuccess {
            return .developerID
        }

        // Valid signature, not ad-hoc, but not anchored to Apple or Developer ID
        return .verificationFailed
    }

    public func loadPersistenceSnapshot() -> PersistenceSnapshot? {
        guard let url = snapshotStoreURL,
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(PersistenceSnapshot.self, from: data) {
            return decoded
        }
        return try? JSONDecoder().decode(PersistenceSnapshot.self, from: data)
    }

    @discardableResult
    public func savePersistenceSnapshot(_ snapshot: PersistenceSnapshot) -> Bool {
        guard let url = snapshotStoreURL else { return false }
        do {
            let parent = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    public func scanPersistenceDetailed(
        directories: [(scope: String, path: String)]? = nil,
        timeout: TimeInterval = NetGuardBroker.defaultPersistenceTimeout,
        recordBaseline: Bool = true,
        backgroundGeneration: UInt64? = nil
    ) -> PersistenceScanResult {
        let targets = directories ?? Self.defaultPersistenceDirectories()
        let fm = FileManager.default
        let deadline = Date().addingTimeInterval(max(0.1, timeout))

        var found: [PersistenceItem] = []
        var unreadableDirectories: [String] = []
        var unreadablePlists: [String] = []
        var timedOut = false

        for target in targets {
            if let generation = backgroundGeneration, !isCurrentGeneration(generation) {
                timedOut = true
                break
            }
            if Date() >= deadline {
                timedOut = true
                break
            }

            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: target.path, isDirectory: &isDir) else {
                continue
            }
            guard isDir.boolValue else {
                unreadableDirectories.append(target.path)
                continue
            }

            let files: [String]
            do {
                files = try fm.contentsOfDirectory(atPath: target.path)
            } catch {
                unreadableDirectories.append(target.path)
                continue
            }

            for file in files where file.hasSuffix(".plist") {
                if let generation = backgroundGeneration, !isCurrentGeneration(generation) {
                    timedOut = true
                    break
                }
                if Date() >= deadline {
                    timedOut = true
                    break
                }
                let fullPath = (target.path as NSString).appendingPathComponent(file)
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: fullPath)),
                      let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
                    unreadablePlists.append(fullPath)
                    continue
                }

                let label = (plist["Label"] as? String) ?? file
                let runAtLoad = (plist["RunAtLoad"] as? Bool) ?? false
                let progArgs = (plist["ProgramArguments"] as? [String]) ?? []
                let execPath: String
                if let prog = plist["Program"] as? String, !prog.isEmpty {
                    execPath = prog
                } else if let first = progArgs.first {
                    execPath = first
                } else {
                    execPath = ""
                }

                let trust = Self.evaluateBinaryTrust(path: execPath)
                let interpreterInfo = NetGuardLogic.detectInterpreterScript(
                    executablePath: execPath,
                    programArguments: progArgs
                )
                let digest = NetGuardLogic.sha256Hex(of: data)

                found.append(
                    PersistenceItem(
                        label: label,
                        plistPath: fullPath,
                        executablePath: execPath,
                        scope: target.scope,
                        runAtLoad: runAtLoad,
                        trustLevel: trust,
                        programArguments: progArgs,
                        interpreterInfo: interpreterInfo,
                        plistSHA256: digest
                    )
                )
            }
            if timedOut { break }
        }

        let sorted = found.sorted { lhs, rhs in
            if lhs.needsAttention != rhs.needsAttention {
                return lhs.needsAttention
            }
            if lhs.trustLevel.severityRank != rhs.trustLevel.severityRank {
                return lhs.trustLevel.severityRank < rhs.trustLevel.severityRank
            }
            return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
        }

        persistenceSnapshotLock.lock()
        if let generation = backgroundGeneration, !isCurrentGeneration(generation) {
            persistenceSnapshotLock.unlock()
            return PersistenceScanResult(items: [], timedOut: true, scannedAt: Date())
        }
        let previous = loadPersistenceSnapshot()
        let diff = NetGuardLogic.computePersistenceDiff(
            previous: previous,
            current: sorted,
            unreadablePaths: unreadableDirectories + unreadablePlists,
            isPartial: timedOut
        )

        // Only the very first complete scan sets the baseline by itself. Later scans must not move it,
        // or a background scan would hide a change before the user has seen it.
        if recordBaseline, !timedOut, previous == nil {
            savePersistenceSnapshot(Self.makeSnapshot(of: sorted))
        }
        persistenceSnapshotLock.unlock()

        let result = PersistenceScanResult(
            items: sorted,
            unreadableDirectoryCount: unreadableDirectories.count,
            unreadablePlistCount: unreadablePlists.count,
            unreadableDirectories: unreadableDirectories,
            unreadablePlists: unreadablePlists,
            diff: diff,
            timedOut: timedOut,
            scannedAt: Date()
        )

        lock.lock()
        if backgroundGeneration == nil || (isActivated && lifecycleGeneration == backgroundGeneration) {
            cachedPersistenceResult = result
        }
        lock.unlock()
        return result
    }

    private static func makeSnapshot(of items: [PersistenceItem]) -> PersistenceSnapshot {
        PersistenceSnapshot(capturedAt: Date(), items: items.map(PersistenceSnapshotItem.init(from:)))
    }

    /// Makes the scan the user has just reviewed the new baseline. Returns nil when it could not be saved.
    /// Items the scan could not read keep their old baseline entry.
    public func acknowledgePersistenceChanges(in reviewed: PersistenceScanResult) -> PersistenceScanResult? {
        guard !reviewed.timedOut else { return nil }
        persistenceSnapshotLock.lock()
        defer { persistenceSnapshotLock.unlock() }
        let fresh = Self.makeSnapshot(of: reviewed.items)
        let unreadable = reviewed.unreadableDirectories + reviewed.unreadablePlists
        let known = Set(fresh.items.map(\.plistPath))
        let kept = (loadPersistenceSnapshot()?.items ?? []).filter {
            !known.contains($0.plistPath) && NetGuardLogic.isCovered($0.plistPath, by: unreadable)
        }
        let snapshot = PersistenceSnapshot(capturedAt: fresh.capturedAt, items: fresh.items + kept)
        guard savePersistenceSnapshot(snapshot) else { return nil }
        let result = PersistenceScanResult(
            items: reviewed.items,
            unreadableDirectoryCount: reviewed.unreadableDirectoryCount,
            unreadablePlistCount: reviewed.unreadablePlistCount,
            unreadableDirectories: reviewed.unreadableDirectories,
            unreadablePlists: reviewed.unreadablePlists,
            diff: PersistenceDiff(hasBaseline: true, added: [], modified: [], removed: []),
            timedOut: false,
            scannedAt: reviewed.scannedAt
        )
        lock.lock()
        cachedPersistenceResult = result
        lock.unlock()
        return result
    }

    public func scanPersistence(directories: [(scope: String, path: String)]? = nil) -> [PersistenceItem] {
        scanPersistenceDetailed(directories: directories, recordBaseline: false).items
    }

    // MARK: - 3. CoreWLAN Wi-Fi Diagnostics (Cached + Async)

    public static func defaultWiFiProvider() -> WiFiDiagnosticsSnapshot? {
        guard let iface = CWWiFiClient.shared().interface() else { return nil }
        let ch = iface.wlanChannel()
        let band: String
        switch ch?.channelBand {
        case .band2GHz: band = "2.4 GHz"
        case .band5GHz: band = "5 GHz"
        case .band6GHz: band = "6 GHz"
        default: band = "Wi-Fi"
        }
        let sec: String
        switch iface.security() {
        case .wpa3Personal, .wpa3Enterprise, .wpa3Transition: sec = "netguard.wifi.sec_wpa3"
        case .wpa2Personal, .wpa2Enterprise: sec = "netguard.wifi.sec_wpa2"
        case .none: sec = "netguard.wifi.sec_open"
        default: sec = "netguard.wifi.sec_other"
        }
        return WiFiDiagnosticsSnapshot(
            ssid: iface.ssid() ?? "",
            channel: ch?.channelNumber ?? 0,
            bandLabel: band,
            rssiDBm: iface.rssiValue(),
            noiseDBm: iface.noiseMeasurement(),
            transmitRateMbps: iface.transmitRate(),
            securityLabel: sec
        )
    }

    public func cachedWiFiSnapshot() -> WiFiDiagnosticsSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return cachedWiFi
    }

    public func currentWiFiSnapshot() -> WiFiDiagnosticsSnapshot? {
        let snap = wifiProvider()
        lock.lock()
        cachedWiFi = snap
        lock.unlock()
        return snap
    }

    public func cachedSnapshot() -> NetGuardAuditSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return NetGuardAuditSnapshot(
            connectionsResult: cachedConnectionResult,
            persistenceResult: cachedPersistenceResult,
            wifi: cachedWiFi
        )
    }

    /// Runs connection, persistence, and Wi-Fi audit off the main thread with timeouts.
    public func scanAllAsync(
        forceRefresh: Bool = false,
        connectionTimeout: TimeInterval = NetGuardBroker.defaultConnectionTimeout,
        persistenceTimeout: TimeInterval = NetGuardBroker.defaultPersistenceTimeout,
        completion: @escaping @Sendable (NetGuardAuditSnapshot) -> Void
    ) {
        workQueue.async { [weak self] in
            guard let self else { return }
            let wifi = self.currentWiFiSnapshot()
            let connResult = self.scanActiveConnectionsDetailed(forceRefresh: forceRefresh, timeout: connectionTimeout)
            let persResult = self.scanPersistenceDetailed(timeout: persistenceTimeout)
            let snapshot = NetGuardAuditSnapshot(
                connectionsResult: connResult,
                persistenceResult: persResult,
                wifi: wifi
            )
            DispatchQueue.main.async {
                completion(snapshot)
            }
        }
    }

    public func refreshWiFiAsync(completion: @escaping @Sendable (WiFiDiagnosticsSnapshot?) -> Void) {
        workQueue.async { [weak self] in
            guard let self else { return }
            let snap = self.currentWiFiSnapshot()
            DispatchQueue.main.async {
                completion(snap)
            }
        }
    }

    public func estimatedMemoryBytes() -> UInt64 {
        lock.lock()
        let count = cachedConnectionResult.connections.count + cachedPersistenceResult.items.count
        lock.unlock()
        return UInt64(16 * 1024 + count * 192)
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "netguard.status":
            let res = scanActiveConnectionsDetailed(timeout: Self.defaultConnectionTimeout)
            return [
                "ok": true,
                "external_connections": res.connections.filter(\.isExternal).count,
                "total_connections": res.connections.count
            ]
        default:
            return ["ok": false, "error": "unknown_netguard_command", "command": command]
        }
    }
}
