import Darwin
import Foundation

// MARK: - 1. Safe Process Termination Guard (PID + Start Time + Executable Path)

/// Immutable identity snapshot of a process used to prevent killing an unrelated process on PID reuse.
public struct ProcessIdentitySnapshot: Sendable, Codable, Equatable {
    public let pid: Int32
    public let uid: UInt32
    public let startTimeSec: UInt64
    public let startTimeUsec: UInt64
    public let executablePath: String
    public let processName: String
    public let parentPID: Int32
    public let parentProcessName: String

    public init(
        pid: Int32,
        uid: UInt32,
        startTimeSec: UInt64 = 0,
        startTimeUsec: UInt64 = 0,
        executablePath: String = "",
        processName: String = "",
        parentPID: Int32 = 0,
        parentProcessName: String = ""
    ) {
        self.pid = pid
        self.uid = uid
        self.startTimeSec = startTimeSec
        self.startTimeUsec = startTimeUsec
        self.executablePath = executablePath
        self.processName = processName
        self.parentPID = parentPID
        self.parentProcessName = parentProcessName
    }
}

public enum ProcessTerminationErrorCode: String, Sendable, Codable, Equatable {
    case systemPIDBlocked = "system_pid_blocked"
    case selfPIDBlocked = "self_pid_blocked"
    case systemProcessBlocked = "system_process_blocked"
    case notOwnedByCurrentUser = "not_owned_by_current_user"
    case processNotFound = "process_not_found"
    case pidReusedIdentityMismatch = "pid_reused_identity_mismatch"
    case permissionDenied = "permission_denied"
    case signalFailed = "signal_failed"
}

public struct ProcessTerminationReport: Sendable, Equatable {
    public let ok: Bool
    public let pid: Int32
    public let signal: String?
    public let escalated: Bool
    public let errorCode: ProcessTerminationErrorCode?
    public let errnoCode: Int32
    public let detail: String?

    public init(
        ok: Bool,
        pid: Int32,
        signal: String? = nil,
        escalated: Bool = false,
        errorCode: ProcessTerminationErrorCode? = nil,
        errnoCode: Int32 = 0,
        detail: String? = nil
    ) {
        self.ok = ok
        self.pid = pid
        self.signal = signal
        self.escalated = escalated
        self.errorCode = errorCode
        self.errnoCode = errnoCode
        self.detail = detail
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "ok": ok,
            "pid": Int(pid),
            "escalated": escalated,
            "errno": Int(errnoCode)
        ]
        if let signal {
            dict["signal"] = signal
        }
        if let errorCode {
            dict["error"] = errorCode.rawValue
        }
        if let detail, !detail.isEmpty {
            dict["detail"] = detail
        }
        return dict
    }
}

public enum ProcessTerminationGuard {
    private static let protectedSystemPathPrefixes: [String] = [
        "/System/",
        "/sbin/",
        "/usr/libexec/",
        "/Library/Apple/"
    ]

    private static let protectedSystemProcessNames: Set<String> = [
        "launchd",
        "kernel_task",
        "windowserver",
        "loginwindow",
        "syslogd",
        "diskarbitrationd",
        "mds",
        "mds_stores",
        "configd",
        "notifyd",
        "opendirectoryd",
        "securityd",
        "trustd",
        "coreaudiod",
        "bluetoothd",
        "airportd",
        "usereventagent",
        "cfprefsd",
        "distnoted",
        "lsd",
        "tccd",
        "fseventsd",
        "powerd",
        "thermald",
        "finder",
        "dock"
    ]

    public static func isSystemProtectedProcess(uid: UInt32, executablePath: String, processName: String) -> Bool {
        if uid == 0 {
            return true
        }
        if !executablePath.isEmpty {
            for prefix in protectedSystemPathPrefixes where executablePath.hasPrefix(prefix) {
                return true
            }
        }
        let lowerName = processName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !lowerName.isEmpty && protectedSystemProcessNames.contains(lowerName) {
            return true
        }
        return false
    }

    public static func matchesExpectedIdentity(
        expected: ProcessIdentitySnapshot,
        current: ProcessIdentitySnapshot
    ) -> Bool {
        guard expected.pid == current.pid else { return false }
        if expected.startTimeSec > 0 || expected.startTimeUsec > 0 {
            guard expected.startTimeSec == current.startTimeSec,
                  expected.startTimeUsec == current.startTimeUsec else {
                return false
            }
        }
        if !expected.executablePath.isEmpty && !current.executablePath.isEmpty {
            guard expected.executablePath == current.executablePath else {
                return false
            }
        } else if !expected.processName.isEmpty && !current.processName.isEmpty {
            guard expected.processName == current.processName else {
                return false
            }
        }
        return true
    }

    /// Validates whether `pid` is safe to signal right now. Returns `nil` if safe, or a specific block reason.
    public static func validateTarget(
        pid: Int32,
        expected: ProcessIdentitySnapshot?,
        current: ProcessIdentitySnapshot?,
        currentPID: Int32,
        currentUID: UInt32
    ) -> ProcessTerminationErrorCode? {
        guard pid > 1 else { return .systemPIDBlocked }
        guard pid != currentPID else { return .selfPIDBlocked }
        guard let current else { return .processNotFound }
        if isSystemProtectedProcess(
            uid: current.uid,
            executablePath: current.executablePath,
            processName: current.processName
        ) {
            return .systemProcessBlocked
        }
        guard current.uid == currentUID else {
            return .notOwnedByCurrentUser
        }
        if let expected, !matchesExpectedIdentity(expected: expected, current: current) {
            return .pidReusedIdentityMismatch
        }
        return nil
    }

    /// Sends a single signal (default SIGTERM) after re-verifying PID, start time, executable path, and UID.
    /// `sendSignal` returns `0` on success or POSIX `errno` on failure.
    public static func executeSingleSignal(
        pid: Int32,
        signal: Int32 = SIGTERM,
        signalName: String = "SIGTERM",
        expectedIdentity: ProcessIdentitySnapshot?,
        currentPID: Int32,
        currentUID: UInt32,
        inspect: (Int32) -> ProcessIdentitySnapshot?,
        sendSignal: (Int32, Int32) -> Int32
    ) -> ProcessTerminationReport {
        let current = inspect(pid)
        if let error = validateTarget(
            pid: pid,
            expected: expectedIdentity,
            current: current,
            currentPID: currentPID,
            currentUID: currentUID
        ) {
            let errCode: Int32 = (error == .processNotFound) ? ESRCH : (error == .permissionDenied ? EPERM : 0)
            return ProcessTerminationReport(ok: false, pid: pid, errorCode: error, errnoCode: errCode)
        }

        let err = sendSignal(pid, signal)
        if err == 0 {
            return ProcessTerminationReport(ok: true, pid: pid, signal: signalName, escalated: signal == SIGKILL)
        }
        return reportForSignalErrno(err, pid: pid, signalName: signalName, escalated: signal == SIGKILL)
    }

    /// 2-stage safe termination: verifies identity before SIGTERM, polls during grace window,
    /// and re-verifies identity right before escalating to SIGKILL so PID reuse can never kill an innocent process.
    public static func executeSafeTermination(
        pid: Int32,
        expectedIdentity: ProcessIdentitySnapshot?,
        escalateToSIGKILL: Bool,
        graceMs: Int,
        currentPID: Int32,
        currentUID: UInt32,
        inspect: (Int32) -> ProcessIdentitySnapshot?,
        sendSignal: (Int32, Int32) -> Int32,
        sleep: (Int) async -> Void
    ) async -> ProcessTerminationReport {
        let initialSnapshot = inspect(pid)
        if let error = validateTarget(
            pid: pid,
            expected: expectedIdentity,
            current: initialSnapshot,
            currentPID: currentPID,
            currentUID: currentUID
        ) {
            let errCode: Int32 = (error == .processNotFound) ? ESRCH : 0
            return ProcessTerminationReport(ok: false, pid: pid, errorCode: error, errnoCode: errCode)
        }

        let verifiedIdentity = expectedIdentity ?? initialSnapshot

        let termErr = sendSignal(pid, SIGTERM)
        if termErr != 0 {
            return reportForSignalErrno(termErr, pid: pid, signalName: "SIGTERM", escalated: false)
        }

        guard escalateToSIGKILL else {
            return ProcessTerminationReport(ok: true, pid: pid, signal: "SIGTERM", escalated: false)
        }

        let checks = max(1, graceMs / 100)
        for _ in 0..<checks {
            await sleep(100)
            guard let polled = inspect(pid) else {
                // Original process exited cleanly during grace window.
                return ProcessTerminationReport(ok: true, pid: pid, signal: "SIGTERM", escalated: false)
            }
            if let verifiedIdentity, !matchesExpectedIdentity(expected: verifiedIdentity, current: polled) {
                // Original process exited and OS reused the PID; do NOT escalate.
                return ProcessTerminationReport(ok: true, pid: pid, signal: "SIGTERM", escalated: false)
            }
        }

        // Re-verify right before SIGKILL.
        let beforeKill = inspect(pid)
        if let error = validateTarget(
            pid: pid,
            expected: verifiedIdentity,
            current: beforeKill,
            currentPID: currentPID,
            currentUID: currentUID
        ) {
            if error == .processNotFound || error == .pidReusedIdentityMismatch {
                return ProcessTerminationReport(ok: true, pid: pid, signal: "SIGTERM", escalated: false)
            }
            return ProcessTerminationReport(ok: false, pid: pid, errorCode: error)
        }

        let killErr = sendSignal(pid, SIGKILL)
        if killErr == 0 || killErr == ESRCH {
            return ProcessTerminationReport(ok: true, pid: pid, signal: "SIGKILL", escalated: true)
        }
        return reportForSignalErrno(killErr, pid: pid, signalName: "SIGKILL", escalated: true)
    }

    private static func reportForSignalErrno(
        _ err: Int32,
        pid: Int32,
        signalName: String,
        escalated: Bool
    ) -> ProcessTerminationReport {
        switch err {
        case EPERM:
            return ProcessTerminationReport(
                ok: false,
                pid: pid,
                signal: signalName,
                escalated: escalated,
                errorCode: .permissionDenied,
                errnoCode: EPERM,
                detail: String(cString: strerror(EPERM))
            )
        case ESRCH:
            return ProcessTerminationReport(
                ok: false,
                pid: pid,
                signal: signalName,
                escalated: escalated,
                errorCode: .processNotFound,
                errnoCode: ESRCH,
                detail: String(cString: strerror(ESRCH))
            )
        default:
            return ProcessTerminationReport(
                ok: false,
                pid: pid,
                signal: signalName,
                escalated: escalated,
                errorCode: .signalFailed,
                errnoCode: err,
                detail: String(cString: strerror(err))
            )
        }
    }
}

// MARK: - 2. Port Conflict Cause Analysis & IPv4/IPv6 Deduplication

public struct PortContainerLink: Sendable, Equatable, Identifiable {
    public var id: String { "\(containerID):\(publicPort):\(privatePort):\(protocolType)" }
    public let containerID: String
    public let containerShortID: String
    public let containerName: String
    public let composeProject: String?
    public let image: String
    public let isRunning: Bool
    public let publicPort: Int
    public let privatePort: Int
    public let protocolType: String

    public init(
        containerID: String,
        containerShortID: String,
        containerName: String,
        composeProject: String?,
        image: String,
        isRunning: Bool,
        publicPort: Int,
        privatePort: Int,
        protocolType: String
    ) {
        self.containerID = containerID
        self.containerShortID = containerShortID
        self.containerName = containerName
        self.composeProject = composeProject
        self.image = image
        self.isRunning = isRunning
        self.publicPort = publicPort
        self.privatePort = privatePort
        self.protocolType = protocolType
    }
}

public struct PortConflictGroup: Sendable, Equatable, Identifiable {
    public var id: String { "\(protocolType):\(port)" }
    public let port: Int
    public let protocolType: String
    public let entries: [ListeningPortEntry]
    public let linkedContainers: [PortContainerLink]
    public let hasConflict: Bool
    public let isDualStackShadowing: Bool

    public init(
        port: Int,
        protocolType: String,
        entries: [ListeningPortEntry],
        linkedContainers: [PortContainerLink],
        hasConflict: Bool,
        isDualStackShadowing: Bool
    ) {
        self.port = port
        self.protocolType = protocolType
        self.entries = entries
        self.linkedContainers = linkedContainers
        self.hasConflict = hasConflict
        self.isDualStackShadowing = isDualStackShadowing
    }
}

public enum PortConflictAnalyzer {
    public static func normalizeAddress(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "0.0.0.0" || trimmed == "::" || trimmed == "[::]" || trimmed == "*" {
            return "*"
        }
        if trimmed == "::1" {
            return "[::1]"
        }
        return trimmed
    }

    public static func isIPv6Address(_ address: String) -> Bool {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.contains(":")
    }

    public static func isContainerRuntimeProcess(_ entry: ListeningPortEntry) -> Bool {
        let name = entry.processName.lowercased()
        let path = entry.execPath.lowercased()
        let runtime = entry.runtime.lowercased()
        return runtime == "docker"
            || name.contains("docker")
            || name.contains("orbstack")
            || name.contains("vpnkit")
            || name.contains("limactl")
            || name.contains("colima")
            || path.contains("orbstack")
            || path.contains("docker")
            || path.contains("colima")
    }

    /// Merges duplicate IPv4/IPv6 sockets held by the same `(pid, protocolType, port)` into a single entry
    /// while preserving all distinct bound addresses in `entry.addresses`.
    public static func deduplicateListeningPorts(_ entries: [ListeningPortEntry]) -> [ListeningPortEntry] {
        struct Key: Hashable {
            let pid: Int32
            let proto: String
            let port: Int
        }

        var grouped: [Key: [ListeningPortEntry]] = [:]
        var keyOrder: [Key] = []

        for entry in entries {
            let key = Key(pid: entry.pid, proto: entry.protocolType.uppercased(), port: entry.port)
            if grouped[key] == nil {
                keyOrder.append(key)
            }
            grouped[key, default: []].append(entry)
        }

        var merged: [ListeningPortEntry] = []
        merged.reserveCapacity(keyOrder.count)

        for key in keyOrder {
            guard let bucket = grouped[key], let first = bucket.first else { continue }
            var allAddresses: [String] = []
            for item in bucket {
                let rawList = item.addresses.isEmpty ? [item.address] : item.addresses
                for raw in rawList {
                    let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty && !allAddresses.contains(cleaned) {
                        allAddresses.append(cleaned)
                    }
                }
            }

            // Collapse redundant wildcard pairs (`*`, `0.0.0.0`, `[::]`) into a single `*` when no specific IP is present.
            let normalizedSet = Set(allAddresses.map(normalizeAddress))
            let finalAddresses: [String]
            if normalizedSet == ["*"] {
                finalAddresses = ["*"]
            } else {
                var deduped: [String] = []
                for addr in allAddresses {
                    let norm = normalizeAddress(addr)
                    if !deduped.contains(norm) {
                        deduped.append(norm)
                    }
                }
                finalAddresses = deduped.isEmpty ? [normalizeAddress(first.address)] : deduped
            }

            let primaryAddress = finalAddresses.count > 1
                ? finalAddresses.joined(separator: ", ")
                : (finalAddresses.first ?? normalizeAddress(first.address))

            let bestCWD = bucket.first(where: { !$0.cwd.isEmpty })?.cwd ?? ""
            let bestExecPath = bucket.first(where: { !$0.execPath.isEmpty })?.execPath ?? ""
            let bestGitRoot = bucket.first(where: { !$0.gitRoot.isEmpty })?.gitRoot ?? ""
            let bestGitBranch = bucket.first(where: { !$0.gitBranch.isEmpty })?.gitBranch ?? ""
            let bestRuntime = bucket.first(where: { !$0.runtime.isEmpty && $0.runtime != "Native" })?.runtime
                ?? bucket.first(where: { !$0.runtime.isEmpty })?.runtime ?? ""
            let bestDirty = bucket.map(\.gitDirtyCount).max() ?? 0
            let bestMem = bucket.map(\.memoryBytes).max() ?? 0
            let bestStartSec = bucket.first(where: { $0.startTimeSec > 0 })?.startTimeSec ?? 0
            let bestStartUsec = bucket.first(where: { $0.startTimeSec > 0 || $0.startTimeUsec > 0 })?.startTimeUsec ?? 0
            let bestParentPID = bucket.first(where: { $0.parentPID > 0 })?.parentPID ?? 0
            let bestParentName = bucket.first(where: { !$0.parentProcessName.isEmpty })?.parentProcessName ?? ""
            let owned = bucket.contains(where: \.ownedByCurrentUser)

            merged.append(ListeningPortEntry(
                port: first.port,
                pid: first.pid,
                processName: first.processName,
                address: primaryAddress,
                gitRoot: bestGitRoot,
                ownedByCurrentUser: owned,
                protocolType: key.proto,
                cwd: bestCWD,
                runtime: bestRuntime,
                gitBranch: bestGitBranch,
                gitDirtyCount: bestDirty,
                memoryBytes: bestMem,
                execPath: bestExecPath,
                startTimeSec: bestStartSec,
                startTimeUsec: bestStartUsec,
                parentPID: bestParentPID,
                parentProcessName: bestParentName,
                addresses: finalAddresses
            ))
        }

        return merged.sorted { lhs, rhs in
            if lhs.port != rhs.port { return lhs.port < rhs.port }
            if lhs.protocolType != rhs.protocolType { return lhs.protocolType < rhs.protocolType }
            return lhs.pid < rhs.pid
        }
    }

    /// Analyzes listening ports and Docker containers to identify port conflicts,
    /// IPv4/IPv6 dual-stack shadowing, parent-process ownership, and container port links.
    public static func analyze(
        ports: [ListeningPortEntry],
        containers: [DockerContainerInfo]
    ) -> [PortConflictGroup] {
        struct PortKey: Hashable {
            let proto: String
            let port: Int
        }

        let deduped = deduplicateListeningPorts(ports)
        var entriesByPort: [PortKey: [ListeningPortEntry]] = [:]
        for entry in deduped {
            let key = PortKey(proto: entry.protocolType.uppercased(), port: entry.port)
            entriesByPort[key, default: []].append(entry)
        }

        var containersByPort: [PortKey: [PortContainerLink]] = [:]
        for container in containers {
            for mapping in container.ports {
                guard let pub = mapping.publicPort, pub > 0 else { continue }
                let proto = mapping.type.uppercased()
                let key = PortKey(proto: proto, port: pub)
                let link = PortContainerLink(
                    containerID: container.id,
                    containerShortID: container.shortID,
                    containerName: container.name,
                    composeProject: container.composeProject,
                    image: container.image,
                    isRunning: container.isRunning,
                    publicPort: pub,
                    privatePort: mapping.privatePort,
                    protocolType: proto
                )
                if !(containersByPort[key]?.contains(link) ?? false) {
                    containersByPort[key, default: []].append(link)
                }
            }
        }

        let allKeys = Set(entriesByPort.keys).union(containersByPort.keys)
        var groups: [PortConflictGroup] = []

        for key in allKeys {
            let portEntries = (entriesByPort[key] ?? []).sorted { $0.pid < $1.pid }
            let portContainers = (containersByPort[key] ?? []).sorted { lhs, rhs in
                if lhs.isRunning != rhs.isRunning { return lhs.isRunning }
                return lhs.containerName.localizedCaseInsensitiveCompare(rhs.containerName) == .orderedAscending
            }

            let distinctPIDs = Set(portEntries.map(\.pid))
            let runningContainers = portContainers.filter(\.isRunning)
            let nonDockerHostEntries = portEntries.filter { !isContainerRuntimeProcess($0) }

            let multiPIDConflict = distinctPIDs.count >= 2
            let hostVsContainerConflict = !nonDockerHostEntries.isEmpty && !runningContainers.isEmpty
            let multiContainerConflict = Set(runningContainers.map(\.containerID)).count >= 2
            let hasConflict = multiPIDConflict || hostVsContainerConflict || multiContainerConflict

            var hasV4OnlyPID = false
            var hasV6OnlyPID = false
            if distinctPIDs.count >= 2 {
                for entry in portEntries {
                    let addrs = entry.addresses.isEmpty ? [entry.address] : entry.addresses
                    let v6Count = addrs.filter(isIPv6Address).count
                    let v4Count = addrs.filter { !isIPv6Address($0) && $0 != "*" }.count
                    if v4Count > 0 && v6Count == 0 { hasV4OnlyPID = true }
                    if v6Count > 0 && v4Count == 0 { hasV6OnlyPID = true }
                }
            }
            let isDualStackShadowing = hasV4OnlyPID && hasV6OnlyPID

            groups.append(PortConflictGroup(
                port: key.port,
                protocolType: key.proto,
                entries: portEntries,
                linkedContainers: portContainers,
                hasConflict: hasConflict,
                isDualStackShadowing: isDualStackShadowing
            ))
        }

        return groups.sorted { lhs, rhs in
            if lhs.hasConflict != rhs.hasConflict { return lhs.hasConflict }
            if lhs.port != rhs.port { return lhs.port < rhs.port }
            return lhs.protocolType < rhs.protocolType
        }
    }
}

// MARK: - 3. Incremental Docker Log Stream Decoder & Bounded Ring Buffer

public enum DockerLogStreamKind: String, Sendable, Codable, Equatable {
    case stdout
    case stderr
    case raw
}

public struct DockerLogLine: Sendable, Equatable, Identifiable {
    public let id: UInt64
    public let stream: DockerLogStreamKind
    public let text: String
    public let byteCount: Int

    public init(id: UInt64, stream: DockerLogStreamKind, text: String, byteCount: Int? = nil) {
        self.id = id
        self.stream = stream
        self.text = text
        self.byteCount = byteCount ?? text.utf8.count
    }
}

public enum DockerLogStreamState: Sendable, Equatable {
    case idle
    case connecting
    case streaming
    case paused
    case ended
    case failed(String)
}

/// Incremental HTTP/1.1 `Transfer-Encoding: chunked` decoder that handles arbitrarily split chunks.
public struct IncrementalChunkedDecoder: Sendable {
    private enum Phase {
        case readingSizeLine
        case readingPayload(remaining: Int)
        case readingTrailingCRLF
        case finished
    }

    private var buffer = Data()
    private var phase: Phase = .readingSizeLine
    public private(set) var isFinished: Bool = false

    public init() {}

    public mutating func feed(_ chunk: Data) -> Data {
        guard !isFinished, !chunk.isEmpty else { return Data() }
        buffer.append(chunk)
        var output = Data()
        let crlf = Data("\r\n".utf8)

        while !isFinished {
            switch phase {
            case .readingSizeLine:
                guard let lineEnd = buffer.range(of: crlf) else {
                    return output
                }
                let sizeData = buffer.subdata(in: buffer.startIndex..<lineEnd.lowerBound)
                buffer.removeSubrange(buffer.startIndex..<lineEnd.upperBound)
                guard let sizeStr = String(data: sizeData, encoding: .utf8)?
                    .split(separator: ";").first?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                      let chunkSize = Int(sizeStr, radix: 16),
                      chunkSize >= 0 else {
                    phase = .finished
                    isFinished = true
                    return output
                }
                if chunkSize == 0 {
                    phase = .finished
                    isFinished = true
                    return output
                }
                phase = .readingPayload(remaining: chunkSize)

            case .readingPayload(let remaining):
                guard !buffer.isEmpty else { return output }
                let take = min(remaining, buffer.count)
                output.append(buffer.prefix(take))
                buffer.removeFirst(take)
                let left = remaining - take
                if left == 0 {
                    phase = .readingTrailingCRLF
                } else {
                    phase = .readingPayload(remaining: left)
                    return output
                }

            case .readingTrailingCRLF:
                guard buffer.count >= 2 else { return output }
                if buffer.prefix(2) == crlf {
                    buffer.removeFirst(2)
                }
                phase = .readingSizeLine

            case .finished:
                isFinished = true
                return output
            }
        }
        return output
    }
}

/// Streaming Docker log demultiplexer that handles:
/// - Fragmented 8-byte Docker multiplexed headers (`[stream, 0, 0, 0, len3, len2, len1, len0]`)
/// - Fragmented frame payloads across arbitrary socket read boundaries
/// - Multi-byte UTF-8 characters split across frame or packet boundaries
/// - Automatic fallback to raw (TTY) streams when data is not Docker-multiplexed
public struct DockerLogStreamDecoder: Sendable {
    private enum Mode {
        case detecting
        case multiplexed
        case raw
    }

    private struct StreamState {
        var pendingUTF8: [UInt8] = []
        var currentLine: String = ""
    }

    private var mode: Mode = .detecting
    private var rawBuffer: [UInt8] = []
    private var stdoutState = StreamState()
    private var stderrState = StreamState()
    private var rawState = StreamState()
    private var nextLineID: UInt64 = 1
    private let maxLineBytes: Int

    public init(maxLineBytes: Int = 8 * 1024) {
        self.maxLineBytes = max(256, maxLineBytes)
    }

    public mutating func feed(_ data: Data) -> [DockerLogLine] {
        guard !data.isEmpty else { return [] }
        rawBuffer.append(contentsOf: data)
        var emitted: [DockerLogLine] = []

        if mode == .detecting {
            if rawBuffer.count >= 8 {
                if Self.looksLikeDockerHeader(rawBuffer, at: 0) {
                    mode = .multiplexed
                } else {
                    mode = .raw
                }
            } else {
                // Wait for at least 8 bytes unless a newline is clearly raw text with non-header prefix
                if !rawBuffer.isEmpty && rawBuffer[0] != 0 && rawBuffer[0] != 1 && rawBuffer[0] != 2 {
                    mode = .raw
                } else {
                    return []
                }
            }
        }

        switch mode {
        case .detecting:
            return []

        case .multiplexed:
            var offset = 0
            while offset + 8 <= rawBuffer.count {
                let streamByte = rawBuffer[offset]
                guard Self.looksLikeDockerHeader(rawBuffer, at: offset) else {
                    // Unexpected non-header bytes; drain remainder as raw to avoid deadlock
                    let remainder = Array(rawBuffer[offset...])
                    rawBuffer.removeAll(keepingCapacity: true)
                    emitted.append(contentsOf: appendBytes(remainder, to: .raw))
                    return emitted
                }
                let frameLen = (Int(rawBuffer[offset + 4]) << 24)
                    | (Int(rawBuffer[offset + 5]) << 16)
                    | (Int(rawBuffer[offset + 6]) << 8)
                    | Int(rawBuffer[offset + 7])

                guard frameLen >= 0 else {
                    offset += 8
                    continue
                }
                if offset + 8 + frameLen > rawBuffer.count {
                    // Incomplete frame payload; keep remaining bytes for next feed()
                    break
                }
                let payload = Array(rawBuffer[(offset + 8)..<(offset + 8 + frameLen)])
                let kind: DockerLogStreamKind = (streamByte == 2) ? .stderr : .stdout
                emitted.append(contentsOf: appendBytes(payload, to: kind))
                offset += 8 + frameLen
            }
            if offset > 0 {
                rawBuffer.removeFirst(offset)
            }

        case .raw:
            let bytes = rawBuffer
            rawBuffer.removeAll(keepingCapacity: true)
            emitted.append(contentsOf: appendBytes(bytes, to: .raw))
        }

        return emitted
    }

    /// Flushes any trailing incomplete UTF-8 bytes and unterminated lines when the stream ends.
    public mutating func finish() -> [DockerLogLine] {
        var emitted: [DockerLogLine] = []
        if !rawBuffer.isEmpty {
            if mode == .detecting || mode == .raw {
                let bytes = rawBuffer
                rawBuffer.removeAll(keepingCapacity: false)
                emitted.append(contentsOf: appendBytes(bytes, to: .raw))
            } else {
                rawBuffer.removeAll(keepingCapacity: false)
            }
        }
        emitted.append(contentsOf: flushStream(.stdout))
        emitted.append(contentsOf: flushStream(.stderr))
        emitted.append(contentsOf: flushStream(.raw))
        return emitted
    }

    private static func looksLikeDockerHeader(_ bytes: [UInt8], at offset: Int) -> Bool {
        guard offset + 8 <= bytes.count else { return false }
        let s = bytes[offset]
        return (s == 0 || s == 1 || s == 2)
            && bytes[offset + 1] == 0
            && bytes[offset + 2] == 0
            && bytes[offset + 3] == 0
    }

    private mutating func appendBytes(_ bytes: [UInt8], to kind: DockerLogStreamKind) -> [DockerLogLine] {
        guard !bytes.isEmpty else { return [] }
        var state = stateFor(kind)
        state.pendingUTF8.append(contentsOf: bytes)

        let completeCount = Self.longestCompleteUTF8PrefixLength(state.pendingUTF8)
        guard completeCount > 0 else {
            setState(state, for: kind)
            return []
        }

        let validSlice = state.pendingUTF8[0..<completeCount]
        let decoded = String(decoding: validSlice, as: UTF8.self)
        state.pendingUTF8.removeFirst(completeCount)

        var emitted: [DockerLogLine] = []
        for ch in decoded {
            if ch == "\n" {
                let cleaned = Self.cleanLine(state.currentLine, maxBytes: maxLineBytes)
                state.currentLine.removeAll(keepingCapacity: true)
                if !cleaned.isEmpty {
                    emitted.append(makeLine(stream: kind, text: cleaned))
                }
            } else if ch == "\r" {
                continue
            } else {
                if state.currentLine.utf8.count < maxLineBytes + 32 {
                    state.currentLine.append(ch)
                }
            }
        }

        setState(state, for: kind)
        return emitted
    }

    private mutating func flushStream(_ kind: DockerLogStreamKind) -> [DockerLogLine] {
        var state = stateFor(kind)
        var emitted: [DockerLogLine] = []

        if !state.pendingUTF8.isEmpty {
            let tail = String(decoding: state.pendingUTF8, as: UTF8.self)
            state.pendingUTF8.removeAll(keepingCapacity: false)
            state.currentLine.append(tail)
        }
        if !state.currentLine.isEmpty {
            let cleaned = Self.cleanLine(state.currentLine, maxBytes: maxLineBytes)
            state.currentLine.removeAll(keepingCapacity: false)
            if !cleaned.isEmpty {
                emitted.append(makeLine(stream: kind, text: cleaned))
            }
        }

        setState(state, for: kind)
        return emitted
    }

    private func stateFor(_ kind: DockerLogStreamKind) -> StreamState {
        switch kind {
        case .stdout: return stdoutState
        case .stderr: return stderrState
        case .raw: return rawState
        }
    }

    private mutating func setState(_ state: StreamState, for kind: DockerLogStreamKind) {
        switch kind {
        case .stdout: stdoutState = state
        case .stderr: stderrState = state
        case .raw: rawState = state
        }
    }

    private mutating func makeLine(stream: DockerLogStreamKind, text: String) -> DockerLogLine {
        let id = nextLineID
        nextLineID &+= 1
        return DockerLogLine(id: id, stream: stream, text: text)
    }

    /// Returns the length of the prefix excluding any trailing incomplete multi-byte UTF-8 sequence (1..3 bytes).
    public static func longestCompleteUTF8PrefixLength(_ bytes: [UInt8]) -> Int {
        let count = bytes.count
        guard count > 0 else { return 0 }

        // Check up to the last 3 bytes for a leading byte whose multi-byte sequence is not yet complete.
        let lookback = min(3, count)
        for trailing in 1...lookback {
            let idx = count - trailing
            let b = bytes[idx]
            if (b & 0x80) == 0 {
                // ASCII byte; everything up to and including it is complete.
                return count
            }
            if (b & 0xC0) == 0x80 {
                // Continuation byte; keep walking left to find the lead byte.
                continue
            }
            // Found a UTF-8 lead byte at `idx`.
            let expectedLen: Int
            if (b & 0xE0) == 0xC0 {
                expectedLen = 2
            } else if (b & 0xF0) == 0xE0 {
                expectedLen = 3
            } else if (b & 0xF8) == 0xF0 {
                expectedLen = 4
            } else {
                // Invalid lead byte; let UTF-8 decoder emit U+FFFD rather than stalling.
                return count
            }
            let available = count - idx
            if available < expectedLen {
                return idx
            }
            return count
        }
        return count
    }

    private static func cleanLine(_ raw: String, maxBytes: Int) -> String {
        let trimmed = raw.trimmingCharacters(in: .controlCharacters.subtracting(.whitespaces))
        if trimmed.utf8.count <= maxBytes {
            return trimmed
        }
        var result = ""
        result.reserveCapacity(maxBytes + 3)
        var used = 0
        for ch in trimmed {
            let len = String(ch).utf8.count
            if used + len > maxBytes {
                break
            }
            result.append(ch)
            used += len
        }
        return result + "..."
    }
}

/// Bounded in-memory ring buffer for live container logs with both line-count and byte-size caps.
public struct DockerLogBuffer: Sendable, Equatable {
    public let maxLines: Int
    public let maxBytes: Int

    public private(set) var lines: [DockerLogLine] = []
    public private(set) var currentBytes: Int = 0
    public private(set) var droppedLineCount: Int = 0

    public init(maxLines: Int = 1_000, maxBytes: Int = 512 * 1024) {
        self.maxLines = max(1, maxLines)
        self.maxBytes = max(1, maxBytes)
    }

    public mutating func append(_ newLines: [DockerLogLine]) {
        guard !newLines.isEmpty else { return }
        for line in newLines {
            lines.append(line)
            currentBytes += line.byteCount
        }
        enforceCaps()
    }

    public mutating func clear() {
        lines.removeAll(keepingCapacity: false)
        currentBytes = 0
        droppedLineCount = 0
    }

    public func filtered(query: String, stream: DockerLogStreamKind? = nil) -> [DockerLogLine] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lines.filter { line in
            if let stream, line.stream != stream {
                return false
            }
            if q.isEmpty { return true }
            return line.text.lowercased().contains(q)
        }
    }

    private mutating func enforceCaps() {
        var removeCount = 0
        var bytesAfterRemoval = currentBytes
        let total = lines.count

        while (total - removeCount) > maxLines || (bytesAfterRemoval > maxBytes && (total - removeCount) > 1) {
            bytesAfterRemoval -= lines[removeCount].byteCount
            removeCount += 1
        }

        if removeCount > 0 {
            lines.removeFirst(removeCount)
            currentBytes = max(0, bytesAfterRemoval)
            droppedLineCount += removeCount
        }
    }
}
