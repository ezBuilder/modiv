import Darwin
import Foundation

// MARK: - DevOps Data Models

public struct ListeningPortEntry: Sendable, Codable, Identifiable, Equatable {
    public var id: String { "\(pid):\(protocolType):\(port)" }
    public let port: Int
    public let pid: Int32
    public let processName: String
    public let address: String
    public let gitRoot: String
    public let ownedByCurrentUser: Bool

    // Enriched Flagship #12 fields (with backward-compatible defaults)
    public let protocolType: String
    public let cwd: String
    public let runtime: String
    public let gitBranch: String
    public let gitDirtyCount: Int
    public let memoryBytes: UInt64

    // Round 17 safety & conflict-cause fields (with backward-compatible defaults)
    public let execPath: String
    public let startTimeSec: UInt64
    public let startTimeUsec: UInt64
    public let parentPID: Int32
    public let parentProcessName: String
    public let addresses: [String]

    private enum CodingKeys: String, CodingKey {
        case port, pid, processName, address, gitRoot, ownedByCurrentUser
        case protocolType, cwd, runtime, gitBranch, gitDirtyCount, memoryBytes
        case execPath, startTimeSec, startTimeUsec, parentPID, parentProcessName, addresses
    }

    public init(
        port: Int,
        pid: Int32,
        processName: String,
        address: String,
        gitRoot: String,
        ownedByCurrentUser: Bool,
        protocolType: String = "TCP",
        cwd: String = "",
        runtime: String = "",
        gitBranch: String = "",
        gitDirtyCount: Int = 0,
        memoryBytes: UInt64 = 0,
        execPath: String = "",
        startTimeSec: UInt64 = 0,
        startTimeUsec: UInt64 = 0,
        parentPID: Int32 = 0,
        parentProcessName: String = "",
        addresses: [String] = []
    ) {
        self.port = port
        self.pid = pid
        self.processName = processName
        self.address = address
        self.gitRoot = gitRoot
        self.ownedByCurrentUser = ownedByCurrentUser
        self.protocolType = protocolType
        self.cwd = cwd
        self.runtime = runtime
        self.gitBranch = gitBranch
        self.gitDirtyCount = gitDirtyCount
        self.memoryBytes = memoryBytes
        self.execPath = execPath
        self.startTimeSec = startTimeSec
        self.startTimeUsec = startTimeUsec
        self.parentPID = parentPID
        self.parentProcessName = parentProcessName
        self.addresses = addresses.isEmpty ? (address.isEmpty ? [] : [address]) : addresses
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.port = try c.decode(Int.self, forKey: .port)
        self.pid = try c.decode(Int32.self, forKey: .pid)
        self.processName = try c.decode(String.self, forKey: .processName)
        self.address = try c.decode(String.self, forKey: .address)
        self.gitRoot = try c.decodeIfPresent(String.self, forKey: .gitRoot) ?? ""
        self.ownedByCurrentUser = try c.decodeIfPresent(Bool.self, forKey: .ownedByCurrentUser) ?? false
        self.protocolType = try c.decodeIfPresent(String.self, forKey: .protocolType) ?? "TCP"
        self.cwd = try c.decodeIfPresent(String.self, forKey: .cwd) ?? ""
        self.runtime = try c.decodeIfPresent(String.self, forKey: .runtime) ?? ""
        self.gitBranch = try c.decodeIfPresent(String.self, forKey: .gitBranch) ?? ""
        self.gitDirtyCount = try c.decodeIfPresent(Int.self, forKey: .gitDirtyCount) ?? 0
        self.memoryBytes = try c.decodeIfPresent(UInt64.self, forKey: .memoryBytes) ?? 0
        self.execPath = try c.decodeIfPresent(String.self, forKey: .execPath) ?? ""
        self.startTimeSec = try c.decodeIfPresent(UInt64.self, forKey: .startTimeSec) ?? 0
        self.startTimeUsec = try c.decodeIfPresent(UInt64.self, forKey: .startTimeUsec) ?? 0
        self.parentPID = try c.decodeIfPresent(Int32.self, forKey: .parentPID) ?? 0
        self.parentProcessName = try c.decodeIfPresent(String.self, forKey: .parentProcessName) ?? ""
        let decodedAddrs = try c.decodeIfPresent([String].self, forKey: .addresses) ?? []
        self.addresses = decodedAddrs.isEmpty ? (self.address.isEmpty ? [] : [self.address]) : decodedAddrs
    }

    public func processIdentity(uid: UInt32) -> ProcessIdentitySnapshot {
        ProcessIdentitySnapshot(
            pid: pid,
            uid: uid,
            startTimeSec: startTimeSec,
            startTimeUsec: startTimeUsec,
            executablePath: execPath,
            processName: processName,
            parentPID: parentPID,
            parentProcessName: parentProcessName
        )
    }

    public func toDictionary() -> [String: Any] {
        [
            "port": port,
            "pid": Int(pid),
            "process_name": processName,
            "address": address,
            "addresses": addresses,
            "git_root": gitRoot,
            "owned_by_current_user": ownedByCurrentUser,
            "protocol": protocolType,
            "cwd": cwd,
            "runtime": runtime,
            "git_branch": gitBranch,
            "git_dirty_count": gitDirtyCount,
            "memory_bytes": memoryBytes,
            "exec_path": execPath,
            "start_time_sec": startTimeSec,
            "parent_pid": Int(parentPID),
            "parent_process_name": parentProcessName
        ]
    }
}

public struct ProcessSocketConnection: Sendable, Codable, Identifiable, Equatable {
    public let id: String
    public let pid: Int32
    public let processName: String
    public let protocolType: String
    public let state: String
    public let localAddress: String
    public let localPort: Int
    public let remoteAddress: String
    public let remotePort: Int
    public let isOutbound: Bool
    public let ownedByCurrentUser: Bool

    public init(
        id: String,
        pid: Int32,
        processName: String,
        protocolType: String,
        state: String,
        localAddress: String,
        localPort: Int,
        remoteAddress: String,
        remotePort: Int,
        isOutbound: Bool,
        ownedByCurrentUser: Bool
    ) {
        self.id = id
        self.pid = pid
        self.processName = processName
        self.protocolType = protocolType
        self.state = state
        self.localAddress = localAddress
        self.localPort = localPort
        self.remoteAddress = remoteAddress
        self.remotePort = remotePort
        self.isOutbound = isOutbound
        self.ownedByCurrentUser = ownedByCurrentUser
    }

    public var localEndpoint: String { "\(localAddress):\(localPort)" }
    public var remoteEndpoint: String {
        remotePort > 0 ? "\(remoteAddress):\(remotePort)" : "*"
    }
}

public struct HomebrewServiceInfo: Sendable, Codable, Identifiable, Equatable {
    public var id: String { name }
    public let name: String
    public let status: String
    public let user: String
    public let file: String
    public let exitCode: Int?

    public init(name: String, status: String, user: String, file: String, exitCode: Int?) {
        self.name = name
        self.status = status
        self.user = user
        self.file = file
        self.exitCode = exitCode
    }

    public var isRunning: Bool {
        status.lowercased() == "started" || status.lowercased() == "running"
    }
}

public struct HomebrewServicesSnapshot: Sendable, Equatable {
    public let brewAvailable: Bool
    public let brewPath: String?
    public let services: [HomebrewServiceInfo]
    public let error: String?

    public init(brewAvailable: Bool, brewPath: String?, services: [HomebrewServiceInfo], error: String?) {
        self.brewAvailable = brewAvailable
        self.brewPath = brewPath
        self.services = services
        self.error = error
    }
}

public struct GitRepoStatus: Sendable, Codable, Identifiable, Equatable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let branch: String
    public let dirtyCount: Int
    public let ahead: Int
    public let behind: Int
    public let lastCommitShort: String
    public let lastCommitSubject: String

    public init(
        path: String,
        name: String,
        branch: String,
        dirtyCount: Int,
        ahead: Int,
        behind: Int,
        lastCommitShort: String,
        lastCommitSubject: String
    ) {
        self.path = path
        self.name = name
        self.branch = branch
        self.dirtyCount = dirtyCount
        self.ahead = ahead
        self.behind = behind
        self.lastCommitShort = lastCommitShort
        self.lastCommitSubject = lastCommitSubject
    }
}

// MARK: - DevOps Broker (libproc + lsof fallback + Homebrew + Git + Safe Signal Guard)

public final class DevOpsBroker: @unchecked Sendable {
    public static let shared = DevOpsBroker()

    private struct GitCacheEntry {
        let rootName: String
        let rootPath: String
        let branch: String
        let dirtyCount: Int
        let cachedAt: Date
    }

    private let lock = NSLock()
    private var gitCache: [String: GitCacheEntry] = [:]

    public init() {}

    // MARK: - Native libproc Socket Enumeration (Zero Subprocess Overhead)

    /// Enumerates listening TCP/UDP ports and open/outbound sockets directly via Darwin libproc.
    public func enumerateSocketsViaLibproc(resolveGitContext: Bool = true) -> (listening: [ListeningPortEntry], connections: [ProcessSocketConnection]) {
        let currentUID = getuid()
        let pids = listAllPIDs()
        guard !pids.isEmpty else { return ([], []) }

        var listening: [ListeningPortEntry] = []
        var connections: [ProcessSocketConnection] = []
        var seenConn = Set<String>()
        var parentNameCache: [Int32: String] = [:]

        let fdInfoSize = Int32(MemoryLayout<proc_fdinfo>.size)
        let sockInfoSize = Int32(MemoryLayout<socket_fdinfo>.size)

        for pid in pids where pid > 0 {
            var bsdInfo = proc_bsdinfo()
            let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, bsdSize) == bsdSize else { continue }

            let procName = withUnsafePointer(to: &bsdInfo.pbi_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) * 2) { String(cString: $0) }
            }
            let owned = (bsdInfo.pbi_uid == currentUID)
            let startSec = bsdInfo.pbi_start_tvsec
            let startUsec = bsdInfo.pbi_start_tvusec
            let parentPID = Int32(bsdInfo.pbi_ppid)

            // Fetch FD list buffer size first
            let bytesNeeded = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard bytesNeeded > 0 else { continue }
            let fdCount = Int(bytesNeeded) / Int(fdInfoSize)
            guard fdCount > 0 else { continue }

            var fdList = [proc_fdinfo](repeating: proc_fdinfo(), count: fdCount)
            let bytesReturned = fdList.withUnsafeMutableBytes { rawBuf in
                proc_pidinfo(pid, PROC_PIDLISTFDS, 0, rawBuf.baseAddress, bytesNeeded)
            }
            guard bytesReturned > 0 else { continue }
            let actualCount = Int(bytesReturned) / Int(fdInfoSize)

            // Lazily resolve expensive per-PID metadata only when this PID actually holds a matching socket
            var resolvedCWD: String?
            var resolvedExecPath: String?
            var resolvedMem: UInt64?
            var resolvedParentName: String?

            for i in 0..<actualCount {
                let fdInfo = fdList[i]
                guard fdInfo.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { continue }

                var sockInfo = socket_fdinfo()
                let ret = proc_pidfdinfo(pid, fdInfo.proc_fd, PROC_PIDFDSOCKETINFO, &sockInfo, sockInfoSize)
                guard ret == sockInfoSize else { continue }

                let family = sockInfo.psi.soi_family
                guard family == AF_INET || family == AF_INET6 else { continue }
                let kind = sockInfo.psi.soi_kind
                guard kind == SOCKINFO_TCP || kind == SOCKINFO_IN else { continue }

                let isTCP = (kind == SOCKINFO_TCP)
                let protoName = isTCP ? "TCP" : "UDP"
                let ini: in_sockinfo = isTCP ? sockInfo.psi.soi_proto.pri_tcp.tcpsi_ini : sockInfo.psi.soi_proto.pri_in
                let tcpStateCode: Int32 = isTCP ? sockInfo.psi.soi_proto.pri_tcp.tcpsi_state : -1

                let localPort = Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: ini.insi_lport)))
                let remotePort = Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: ini.insi_fport)))
                guard localPort > 0 || remotePort > 0 else { continue }

                let isIPv6 = (family == AF_INET6) || ((ini.insi_vflag & UInt8(INI_IPV6)) != 0)
                let localAddr = formatIPAddress(inAddr: ini.insi_laddr, isIPv6: isIPv6)
                let remoteAddr = formatIPAddress(inAddr: ini.insi_faddr, isIPv6: isIPv6)
                let stateStr = isTCP ? tcpStateName(tcpStateCode) : "BOUND"
                let isListen = isTCP && tcpStateCode == Int32(TSI_S_LISTEN)
                let isOutbound = remotePort > 0 && !isListen && (stateStr == "ESTABLISHED" || stateStr == "SYN_SENT" || stateStr == "CLOSE_WAIT" || !isTCP)

                if isListen && localPort > 0 {
                    let cwd = resolvedCWD ?? {
                        let c = resolveProcessCWD(pid: pid)
                        resolvedCWD = c
                        return c
                    }()
                    let execPath = resolvedExecPath ?? {
                        let p = resolveProcessExecPath(pid: pid)
                        resolvedExecPath = p
                        return p
                    }()
                    let mem = resolvedMem ?? {
                        let m = resolveProcessMemoryBytes(pid: pid)
                        resolvedMem = m
                        return m
                    }()
                    let parentName = resolvedParentName ?? {
                        let pn: String
                        if let cached = parentNameCache[parentPID] {
                            pn = cached
                        } else {
                            pn = resolveProcessName(pid: parentPID)
                            parentNameCache[parentPID] = pn
                        }
                        resolvedParentName = pn
                        return pn
                    }()
                    let runtime = Self.inferRuntime(processName: procName, execPath: execPath, cwd: cwd, port: localPort)
                    let gitInfo = resolveGitContext ? resolveGitContextForCWD(cwd) : nil

                    listening.append(ListeningPortEntry(
                        port: localPort,
                        pid: pid,
                        processName: procName,
                        address: localAddr,
                        gitRoot: gitInfo?.rootName ?? "",
                        ownedByCurrentUser: owned,
                        protocolType: protoName,
                        cwd: cwd,
                        runtime: runtime,
                        gitBranch: gitInfo?.branch ?? "",
                        gitDirtyCount: gitInfo?.dirtyCount ?? 0,
                        memoryBytes: mem,
                        execPath: execPath,
                        startTimeSec: startSec,
                        startTimeUsec: startUsec,
                        parentPID: parentPID,
                        parentProcessName: parentName,
                        addresses: [localAddr]
                    ))
                }

                let connKey = "\(pid):\(protoName):\(localAddr):\(localPort)->\(remoteAddr):\(remotePort):\(stateStr)"
                if !seenConn.contains(connKey) && (isListen || remotePort > 0) {
                    seenConn.insert(connKey)
                    connections.append(ProcessSocketConnection(
                        id: connKey,
                        pid: pid,
                        processName: procName,
                        protocolType: protoName,
                        state: stateStr,
                        localAddress: localAddr,
                        localPort: localPort,
                        remoteAddress: remoteAddr,
                        remotePort: remotePort,
                        isOutbound: isOutbound,
                        ownedByCurrentUser: owned
                    ))
                }
            }
        }

        let deduplicatedListening = PortConflictAnalyzer.deduplicateListeningPorts(listening)
        connections.sort { lhs, rhs in
            if lhs.isOutbound != rhs.isOutbound { return lhs.isOutbound }
            if lhs.processName != rhs.processName { return lhs.processName < rhs.processName }
            return lhs.localPort < rhs.localPort
        }
        return (deduplicatedListening, connections)
    }

    private let portCacheLock = NSLock()
    private var cachedPortsAt: CFAbsoluteTime = 0
    private var cachedPorts: [ListeningPortEntry] = []

    /// 대시보드·메뉴바 빠른 전환용 캐시 포트 조회 (기본 12초 캐시로 불필요한 전체 PID 소켓 순회 방지).
    public func cachedListeningPorts(maxAgeSeconds: TimeInterval = 12.0) -> [ListeningPortEntry] {
        let now = CFAbsoluteTimeGetCurrent()
        portCacheLock.lock()
        if cachedPortsAt > 0 && (now - cachedPortsAt) < maxAgeSeconds {
            let hit = cachedPorts
            portCacheLock.unlock()
            return hit
        }
        portCacheLock.unlock()

        let fresh = listListeningPorts()
        portCacheLock.lock()
        cachedPorts = fresh
        cachedPortsAt = now
        portCacheLock.unlock()
        return fresh
    }

    public func invalidatePortCache() {
        portCacheLock.lock()
        cachedPortsAt = 0
        cachedPorts.removeAll(keepingCapacity: false)
        portCacheLock.unlock()
    }

    /// Lists listening local ports using native libproc first, falling back to `lsof` if needed.
    public func listListeningPorts() -> [ListeningPortEntry] {
        let native = enumerateSocketsViaLibproc(resolveGitContext: true).listening
        if !native.isEmpty {
            return native
        }
        let output = runCommand(executable: "/usr/sbin/lsof", arguments: ["-nP", "-iTCP", "-sTCP:LISTEN"])
        return parseLsofOutput(output, resolveGitRoot: true)
    }

    public func listOpenSockets() -> [ProcessSocketConnection] {
        enumerateSocketsViaLibproc(resolveGitContext: false).connections
    }

    /// Backward-compatible `lsof -nP -iTCP -sTCP:LISTEN` parser (retained for fallback & NativeBrokersTests).
    public func parseLsofOutput(_ output: String, resolveGitRoot: Bool = true) -> [ListeningPortEntry] {
        var entries: [ListeningPortEntry] = []
        var seen = Set<String>()

        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("COMMAND") else { continue }
            let parts = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 9 else { continue }

            let procName = String(parts[0])
            guard let pid = Int32(parts[1]) else { continue }

            var nameField = ""
            if parts.last == "(LISTEN)", parts.count >= 2 {
                nameField = String(parts[parts.count - 2])
            } else {
                nameField = String(parts.last ?? "")
            }

            guard let colonIdx = nameField.lastIndex(of: ":") else { continue }
            let portStr = String(nameField[nameField.index(after: colonIdx)...])
            guard let port = Int(portStr) else { continue }
            let address = String(nameField[..<colonIdx])

            let dedupKey = "\(pid):\(port):\(address)"
            guard !seen.contains(dedupKey) else { continue }
            seen.insert(dedupKey)

            let owned = isOwnedByCurrentUser(pid: pid)
            let cwd = resolveGitRoot ? resolveProcessCWD(pid: pid) : ""
            let gitInfo = resolveGitRoot ? resolveGitContextForCWD(cwd) : nil
            let identity = resolveGitRoot ? inspectProcessIdentity(pid: pid) : nil
            let runtime = Self.inferRuntime(processName: procName, execPath: identity?.executablePath ?? "", cwd: cwd, port: port)

            entries.append(ListeningPortEntry(
                port: port,
                pid: pid,
                processName: procName,
                address: address,
                gitRoot: gitInfo?.rootName ?? "",
                ownedByCurrentUser: owned,
                protocolType: "TCP",
                cwd: cwd,
                runtime: runtime,
                gitBranch: gitInfo?.branch ?? "",
                gitDirtyCount: gitInfo?.dirtyCount ?? 0,
                memoryBytes: resolveGitRoot ? resolveProcessMemoryBytes(pid: pid) : 0,
                execPath: identity?.executablePath ?? "",
                startTimeSec: identity?.startTimeSec ?? 0,
                startTimeUsec: identity?.startTimeUsec ?? 0,
                parentPID: identity?.parentPID ?? 0,
                parentProcessName: identity?.parentProcessName ?? "",
                addresses: [address]
            ))
        }

        return PortConflictAnalyzer.deduplicateListeningPorts(entries)
    }

    // MARK: - UID & Identity Guard & 2-Stage Termination (SIGTERM -> SIGKILL)

    /// Inspects live process metadata (UID, start time, executable path, parent PID/name) via libproc.
    public func inspectProcessIdentity(pid: Int32) -> ProcessIdentitySnapshot? {
        guard pid > 0 else { return nil }
        var bsdInfo = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let ret = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, size)
        guard ret == size else { return nil }

        let procName = withUnsafePointer(to: &bsdInfo.pbi_name) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) * 2) { String(cString: $0) }
        }
        let execPath = resolveProcessExecPath(pid: pid)
        let parentPID = Int32(bsdInfo.pbi_ppid)
        let parentName = resolveProcessName(pid: parentPID)

        return ProcessIdentitySnapshot(
            pid: pid,
            uid: bsdInfo.pbi_uid,
            startTimeSec: bsdInfo.pbi_start_tvsec,
            startTimeUsec: bsdInfo.pbi_start_tvusec,
            executablePath: execPath,
            processName: procName,
            parentPID: parentPID,
            parentProcessName: parentName
        )
    }

    public func isOwnedByCurrentUser(pid: Int32) -> Bool {
        guard pid > 1 else { return false }
        guard let identity = inspectProcessIdentity(pid: pid) else { return false }
        return identity.uid == getuid()
    }

    /// Sends SIGTERM strictly to a process owned by the current UID (blocks PID <= 1, self, system processes, other users, PID reuse).
    public func killOwnProcess(pid: Int32, expectedIdentity: ProcessIdentitySnapshot? = nil) -> [String: Any] {
        let report = ProcessTerminationGuard.executeSingleSignal(
            pid: pid,
            signal: SIGTERM,
            signalName: "SIGTERM",
            expectedIdentity: expectedIdentity,
            currentPID: getpid(),
            currentUID: getuid(),
            inspect: { [weak self] targetPID in self?.inspectProcessIdentity(pid: targetPID) },
            sendSignal: { targetPID, sig in
                Darwin.kill(targetPID, sig) == 0 ? 0 : errno
            }
        )
        return report.toDictionary()
    }

    /// 2-stage safe termination with explicit identity re-verification before SIGTERM and before SIGKILL.
    public func terminateOwnProcess(
        entry: ListeningPortEntry,
        escalateToSIGKILL: Bool = true,
        graceMs: Int = 650
    ) async -> ProcessTerminationReport {
        let expected: ProcessIdentitySnapshot? = (entry.startTimeSec > 0 || !entry.execPath.isEmpty)
            ? entry.processIdentity(uid: getuid())
            : nil
        return await ProcessTerminationGuard.executeSafeTermination(
            pid: entry.pid,
            expectedIdentity: expected,
            escalateToSIGKILL: escalateToSIGKILL,
            graceMs: graceMs,
            currentPID: getpid(),
            currentUID: getuid(),
            inspect: { [weak self] targetPID in self?.inspectProcessIdentity(pid: targetPID) },
            sendSignal: { targetPID, sig in
                Darwin.kill(targetPID, sig) == 0 ? 0 : errno
            },
            sleep: { ms in
                try? await Task.sleep(for: .milliseconds(ms))
            }
        )
    }

    /// 2-stage safe termination: SIGTERM first, optionally escalates to SIGKILL after grace window if still alive.
    public func terminateOwnProcess(pid: Int32, escalateToSIGKILL: Bool = true, graceMs: Int = 650) async -> [String: Any] {
        let report = await ProcessTerminationGuard.executeSafeTermination(
            pid: pid,
            expectedIdentity: nil,
            escalateToSIGKILL: escalateToSIGKILL,
            graceMs: graceMs,
            currentPID: getpid(),
            currentUID: getuid(),
            inspect: { [weak self] targetPID in self?.inspectProcessIdentity(pid: targetPID) },
            sendSignal: { targetPID, sig in
                Darwin.kill(targetPID, sig) == 0 ? 0 : errno
            },
            sleep: { ms in
                try? await Task.sleep(for: .milliseconds(ms))
            }
        )
        return report.toDictionary()
    }

    // MARK: - Homebrew Services

    public func listHomebrewServices() -> HomebrewServicesSnapshot {
        let candidates = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        guard let brewPath = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return HomebrewServicesSnapshot(brewAvailable: false, brewPath: nil, services: [], error: "brew_not_installed")
        }

        let out = runCommand(executable: brewPath, arguments: ["services", "list", "--json"])
        let services = Self.parseBrewServicesJSON(out)
        return HomebrewServicesSnapshot(brewAvailable: true, brewPath: brewPath, services: services, error: nil)
    }

    public func controlHomebrewService(name: String, action: String) -> (ok: Bool, message: String) {
        let allowedActions: Set<String> = ["start", "stop", "restart"]
        guard allowedActions.contains(action) else {
            return (false, "invalid_action")
        }
        guard name.range(of: #"^[A-Za-z0-9._@-]+$"#, options: .regularExpression) != nil else {
            return (false, "invalid_service_name")
        }
        let candidates = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        guard let brewPath = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return (false, "brew_not_installed")
        }
        let result = runCommandWithStatus(executable: brewPath, arguments: ["services", action, name])
        return (result.exitCode == 0, result.output.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public static func parseBrewServicesJSON(_ raw: String) -> [HomebrewServiceInfo] {
        guard let data = raw.data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return []
        }
        return arr.compactMap { obj in
            guard let name = obj["name"] as? String, !name.isEmpty else { return nil }
            let status = obj["status"] as? String ?? "none"
            let user = obj["user"] as? String ?? ""
            let file = obj["file"] as? String ?? ""
            let exitCode = (obj["exit_code"] as? NSNumber)?.intValue
            return HomebrewServiceInfo(name: name, status: status, user: user, file: file, exitCode: exitCode)
        }.sorted { lhs, rhs in
            if lhs.isRunning != rhs.isRunning { return lhs.isRunning }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - Favorite Git Repositories Mini Dashboard

    public func inspectGitRepository(at path: String) -> GitRepoStatus? {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) else {
            return nil
        }

        let statusOut = runCommand(executable: "/usr/bin/git", arguments: ["-C", url.path, "status", "--porcelain=v2", "--branch"])
        var branch = readGitBranchFast(repoURL: url)
        var ahead = 0
        var behind = 0
        var dirty = 0

        for line in statusOut.split(separator: "\n") {
            if line.hasPrefix("# branch.head ") {
                branch = String(line.dropFirst("# branch.head ".count))
            } else if line.hasPrefix("# branch.ab ") {
                let parts = line.dropFirst("# branch.ab ".count).split(separator: " ")
                if parts.count >= 2 {
                    ahead = abs(Int(parts[0]) ?? 0)
                    behind = abs(Int(parts[1]) ?? 0)
                }
            } else if !line.hasPrefix("#") && !line.isEmpty {
                dirty += 1
            }
        }

        let logOut = runCommand(executable: "/usr/bin/git", arguments: ["-C", url.path, "log", "-1", "--pretty=format:%h|%s"])
        let logParts = logOut.split(separator: "|", maxSplits: 1).map(String.init)
        let shortHash = logParts.first ?? ""
        let subject = logParts.count > 1 ? logParts[1] : ""

        return GitRepoStatus(
            path: url.path,
            name: url.lastPathComponent,
            branch: branch.isEmpty ? "HEAD" : branch,
            dirtyCount: dirty,
            ahead: ahead,
            behind: behind,
            lastCommitShort: shortHash,
            lastCommitSubject: subject
        )
    }

    // MARK: - Runtime Heuristic & AI CLI Probe (Backward Compatibility)

    public static func inferRuntime(processName: String, execPath: String, cwd: String, port: Int) -> String {
        let name = processName.lowercased()
        let path = execPath.lowercased()
        let lowerCWD = cwd.lowercased()

        if name.contains("postgres") || port == 5432 { return "PostgreSQL" }
        if name.contains("redis") || port == 6379 { return "Redis" }
        if name.contains("mysqld") || name.contains("mariadb") || port == 3306 { return "MySQL" }
        if name.contains("mongod") || port == 27017 { return "MongoDB" }
        if name.contains("nginx") { return "Nginx" }
        if name.contains("caddy") { return "Caddy" }
        if name.contains("docker") || name.contains("orbstack") || name.contains("vpnkit") { return "Docker" }
        if name.contains("bun") { return "Bun" }
        if name.contains("deno") { return "Deno" }
        if name.contains("node") || path.contains("/node") {
            if port == 5173 || port == 5174 || lowerCWD.contains("vite") { return "Vite" }
            if port == 3000 || port == 3001 { return "Node / Next" }
            return "Node.js"
        }
        if name.contains("python") || name.contains("uvicorn") || name.contains("gunicorn") { return "Python" }
        if name.contains("ruby") || name.contains("puma") { return "Ruby" }
        if name.contains("java") || name.contains("gradle") { return "JVM" }
        if name.contains("go") || path.contains("/go-build") { return "Go" }
        if name.contains("cargo") || path.contains("/target/debug/") || path.contains("/target/release/") { return "Rust" }
        if path.contains("/.build/") || name.contains("swift") { return "Swift" }
        return "Native"
    }

    /// Local AI CLI safe status probe (preserves NativeBrokersTests compatibility).
    public func aiQuotaSnapshot() -> [String: Any] {
        let userHome = NSHomeDirectory()
        let searchPaths = [
            "\(userHome)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin"
        ]
        let candidates: [(id: String, name: String, binary: String)] = [
            ("claude", "Claude Code", "claude"),
            ("codex", "Codex CLI", "codex"),
            ("agx", "AGX Web Pool", "agx"),
            ("gemini", "Gemini CLI", "gemini"),
            ("ollama", "Ollama Local", "ollama")
        ]

        var tools: [[String: Any]] = []
        for item in candidates {
            let foundPath = locateBinary(item.binary, in: searchPaths)
            tools.append([
                "id": item.id,
                "name": item.name,
                "installed": foundPath != nil,
                "path": foundPath ?? ""
            ])
        }

        return [
            "tools": tools,
            "installed_count": tools.filter { ($0["installed"] as? Bool) == true }.count,
            "home_checked": userHome
        ]
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "devports.list":
            let ports = listListeningPorts()
            return [
                "ports": ports.map { $0.toDictionary() },
                "count": ports.count
            ]
        case "devports.kill_own":
            guard let pidStr = arguments["pid"], let pid = Int32(pidStr) else {
                return ["ok": false, "error": "missing_pid"]
            }
            return killOwnProcess(pid: pid)
        case "aiquota.snapshot":
            return aiQuotaSnapshot()
        default:
            return ["error": "unknown_devops_command", "command": command]
        }
    }

    // MARK: - Low-Level libproc & Git Helpers

    private func listAllPIDs() -> [Int32] {
        let estimated = proc_listallpids(nil, 0)
        guard estimated > 0 else { return [] }
        let capacity = Int(estimated) + 64
        var buffer = [Int32](repeating: 0, count: capacity)
        let bytes = Int32(capacity * MemoryLayout<Int32>.size)
        let count = buffer.withUnsafeMutableBytes { rawBuf in
            proc_listallpids(rawBuf.baseAddress, bytes)
        }
        guard count > 0 else { return [] }
        return Array(buffer.prefix(Int(count))).filter { $0 > 0 }
    }

    private func resolveProcessCWD(pid: Int32) -> String {
        var vnodeInfo = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        let ret = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnodeInfo, size)
        guard ret == size else { return "" }
        return withUnsafePointer(to: &vnodeInfo.pvi_cdir.vip_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
    }

    private func resolveProcessExecPath(pid: Int32) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        guard len > 0 else { return "" }
        return String(cString: buf)
    }

    private func resolveProcessName(pid: Int32) -> String {
        guard pid > 0 else { return "" }
        var bsdInfo = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, size) == size else { return "" }
        return withUnsafePointer(to: &bsdInfo.pbi_name) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) * 2) { String(cString: $0) }
        }
    }

    private func resolveProcessMemoryBytes(pid: Int32) -> UInt64 {
        var taskInfo = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, size) == size else { return 0 }
        return taskInfo.pti_resident_size
    }

    private func resolveGitContextForCWD(_ cwd: String) -> GitCacheEntry? {
        guard !cwd.isEmpty else { return nil }
        let now = Date()
        lock.lock()
        if let cached = gitCache[cwd], now.timeIntervalSince(cached.cachedAt) < 12.0 {
            lock.unlock()
            return cached
        }
        lock.unlock()

        var url = URL(fileURLWithPath: cwd)
        let fm = FileManager.default
        var foundRoot: URL?
        for _ in 0..<8 {
            if fm.fileExists(atPath: url.appendingPathComponent(".git").path) {
                foundRoot = url
                break
            }
            let parent = url.deletingLastPathComponent()
            if parent.path == url.path { break }
            url = parent
        }
        guard let root = foundRoot else { return nil }

        let branch = readGitBranchFast(repoURL: root)
        let porcelain = runCommand(executable: "/usr/bin/git", arguments: ["-C", root.path, "status", "--porcelain"])
        let dirtyCount = porcelain.split(separator: "\n").filter { !$0.isEmpty }.count

        let entry = GitCacheEntry(
            rootName: root.lastPathComponent,
            rootPath: root.path,
            branch: branch,
            dirtyCount: dirtyCount,
            cachedAt: now
        )
        lock.lock()
        if gitCache.count > 128 { gitCache.removeAll() }
        gitCache[cwd] = entry
        lock.unlock()
        return entry
    }

    private func readGitBranchFast(repoURL: URL) -> String {
        let headURL = repoURL.appendingPathComponent(".git/HEAD")
        guard let content = try? String(contentsOf: headURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines) else {
            return ""
        }
        if content.hasPrefix("ref: refs/heads/") {
            return String(content.dropFirst("ref: refs/heads/".count))
        }
        return String(content.prefix(7))
    }

    private func formatIPAddress(inAddr: in_sockinfo.__Unnamed_union_insi_laddr, isIPv6: Bool) -> String {
        if isIPv6 {
            var addr6 = inAddr.ina_6
            var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            if inet_ntop(AF_INET6, &addr6, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil {
                let s = String(cString: buf)
                return s == "::" ? "*" : "[\(s)]"
            }
            return "[::]"
        } else {
            var addr4 = inAddr.ina_46.i46a_addr4
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            if inet_ntop(AF_INET, &addr4, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                let s = String(cString: buf)
                return s == "0.0.0.0" ? "*" : s
            }
            return "0.0.0.0"
        }
    }

    private func formatIPAddress(inAddr: in_sockinfo.__Unnamed_union_insi_faddr, isIPv6: Bool) -> String {
        if isIPv6 {
            var addr6 = inAddr.ina_6
            var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            if inet_ntop(AF_INET6, &addr6, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil {
                let s = String(cString: buf)
                return s == "::" ? "*" : "[\(s)]"
            }
            return "[::]"
        } else {
            var addr4 = inAddr.ina_46.i46a_addr4
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            if inet_ntop(AF_INET, &addr4, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                let s = String(cString: buf)
                return s == "0.0.0.0" ? "*" : s
            }
            return "0.0.0.0"
        }
    }

    private func tcpStateName(_ code: Int32) -> String {
        switch code {
        case Int32(TSI_S_CLOSED): return "CLOSED"
        case Int32(TSI_S_LISTEN): return "LISTEN"
        case Int32(TSI_S_SYN_SENT): return "SYN_SENT"
        case Int32(TSI_S_SYN_RECEIVED): return "SYN_RCVD"
        case Int32(TSI_S_ESTABLISHED): return "ESTABLISHED"
        case Int32(TSI_S__CLOSE_WAIT): return "CLOSE_WAIT"
        case Int32(TSI_S_FIN_WAIT_1): return "FIN_WAIT_1"
        case Int32(TSI_S_CLOSING): return "CLOSING"
        case Int32(TSI_S_LAST_ACK): return "LAST_ACK"
        case Int32(TSI_S_FIN_WAIT_2): return "FIN_WAIT_2"
        case Int32(TSI_S_TIME_WAIT): return "TIME_WAIT"
        default: return "TCP"
        }
    }

    private func locateBinary(_ name: String, in dirs: [String]) -> String? {
        let fm = FileManager.default
        for dir in dirs {
            let full = "\(dir)/\(name)"
            if fm.isExecutableFile(atPath: full) {
                return full
            }
        }
        return nil
    }

    private func runCommand(executable: String, arguments: [String]) -> String {
        runCommandWithStatus(executable: executable, arguments: arguments).output
    }

    private func runCommandWithStatus(executable: String, arguments: [String]) -> (exitCode: Int32, output: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return (proc.terminationStatus, String(data: data, encoding: .utf8) ?? "")
        } catch {
            return (-1, "")
        }
    }
}
