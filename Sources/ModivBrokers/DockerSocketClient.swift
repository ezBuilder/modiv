import Darwin
import Foundation

public enum DockerRuntimeKind: String, Codable, Sendable, Equatable {
    case orbstack
    case dockerDesktop
    case colima
    case custom
    case unavailable

    public func displayName(isKo: Bool) -> String {
        switch self {
        case .orbstack: return "OrbStack"
        case .dockerDesktop: return "Docker Desktop"
        case .colima: return "Colima"
        case .custom: return isKo ? "사용자 소켓" : "Custom Socket"
        case .unavailable: return isKo ? "데몬 미실행" : "Daemon Offline"
        }
    }
}

public struct DockerPortMapping: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(privatePort)-\(publicPort ?? 0)-\(type)" }
    public let privatePort: Int
    public let publicPort: Int?
    public let type: String
    public let ip: String?

    public var label: String {
        if let pub = publicPort {
            return "\(pub):\(privatePort)/\(type)"
        }
        return "\(privatePort)/\(type)"
    }
}

public struct DockerContainerInfo: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let shortID: String
    public let name: String
    public let image: String
    public let state: String
    public let status: String
    public let composeProject: String?
    public let composeService: String?
    public let ports: [DockerPortMapping]
    public let createdAt: Date

    public var isRunning: Bool {
        state.lowercased() == "running"
    }
}

public struct DockerComposeGroup: Identifiable, Sendable, Equatable {
    public var id: String { projectName }
    public let projectName: String
    public let isStandalone: Bool
    public let containers: [DockerContainerInfo]

    public init(projectName: String, isStandalone: Bool, containers: [DockerContainerInfo]) {
        self.projectName = projectName
        self.isStandalone = isStandalone
        self.containers = containers
    }

    public var runningCount: Int {
        containers.filter(\.isRunning).count
    }
}

public struct DockerSnapshot: Sendable, Equatable {
    public let runtime: DockerRuntimeKind
    public let socketPath: String?
    public let isReachable: Bool
    public let containers: [DockerContainerInfo]
    public let groups: [DockerComposeGroup]
    public let errorMessage: String?

    public init(
        runtime: DockerRuntimeKind,
        socketPath: String?,
        isReachable: Bool,
        containers: [DockerContainerInfo],
        groups: [DockerComposeGroup],
        errorMessage: String?
    ) {
        self.runtime = runtime
        self.socketPath = socketPath
        self.isReachable = isReachable
        self.containers = containers
        self.groups = groups
        self.errorMessage = errorMessage
    }

    public var runningCount: Int {
        containers.filter(\.isRunning).count
    }

    public static func offline(socketPath: String? = nil, reason: String? = nil) -> DockerSnapshot {
        DockerSnapshot(
            runtime: .unavailable,
            socketPath: socketPath,
            isReachable: false,
            containers: [],
            groups: [],
            errorMessage: reason
        )
    }
}

public struct DockerActionResult: Sendable, Equatable {
    public let ok: Bool
    public let statusCode: Int
    public let message: String

    public init(ok: Bool, statusCode: Int, message: String) {
        self.ok = ok
        self.statusCode = statusCode
        self.message = message
    }
}

/// Supported Docker Compose project-level lifecycle actions.
/// Destructive teardown (`down`, container/network/volume deletion) is intentionally excluded.
public enum DockerComposeAction: String, Codable, Sendable, Equatable, CaseIterable {
    case start
    case stop
    case restart
}

public struct DockerComposeContainerOutcome: Sendable, Equatable, Identifiable {
    public var id: String { containerID }
    public let containerID: String
    public let containerName: String
    public let result: DockerActionResult

    public init(containerID: String, containerName: String, result: DockerActionResult) {
        self.containerID = containerID
        self.containerName = containerName
        self.result = result
    }
}

public struct DockerComposeActionResult: Sendable, Equatable {
    public let projectName: String
    public let action: DockerComposeAction
    public let outcomes: [DockerComposeContainerOutcome]
    public let errorMessage: String?

    public init(
        projectName: String,
        action: DockerComposeAction,
        outcomes: [DockerComposeContainerOutcome],
        errorMessage: String? = nil
    ) {
        self.projectName = projectName
        self.action = action
        self.outcomes = outcomes
        self.errorMessage = errorMessage
    }

    public var totalCount: Int { outcomes.count }
    public var succeededCount: Int { outcomes.filter { $0.result.ok }.count }
    public var failedCount: Int { outcomes.filter { !$0.result.ok }.count }
    public var allSucceeded: Bool { errorMessage == nil && !outcomes.isEmpty && failedCount == 0 }
    public var isPartialFailure: Bool { succeededCount > 0 && failedCount > 0 }
    public var failedOutcomes: [DockerComposeContainerOutcome] { outcomes.filter { !$0.result.ok } }
}

/// Cancellable handle for a live local Unix-socket Docker container log stream.
public final class DockerLogStreamSession: @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32 = -1
    private var cancelled: Bool = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    internal func attach(fd newFD: Int32) -> Bool {
        lock.lock()
        if cancelled {
            lock.unlock()
            if newFD >= 0 {
                _ = Darwin.close(newFD)
            }
            return false
        }
        fd = newFD
        lock.unlock()
        return true
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let currentFD = fd
        fd = -1
        lock.unlock()
        if currentFD >= 0 {
            _ = Darwin.shutdown(currentFD, SHUT_RDWR)
            _ = Darwin.close(currentFD)
        }
    }

    internal func closeSocketIfNeeded() {
        lock.lock()
        let currentFD = fd
        fd = -1
        lock.unlock()
        if currentFD >= 0 {
            _ = Darwin.close(currentFD)
        }
    }

    deinit {
        cancel()
    }
}

/// Pure POSIX AF_UNIX HTTP-over-UDS client for Docker Engine & OrbStack sockets.
/// Auto-detects `~/.orbstack/run/docker.sock`, `/var/run/docker.sock`, `~/.docker/run/docker.sock`, and Colima.
/// Fails safely into an idle offline state whenever no daemon is running.
public final class DockerSocketClient: @unchecked Sendable {
    public static let shared = DockerSocketClient()

    private let lock = NSLock()
    private var overrideSocketPath: String?

    public init(overrideSocketPath: String? = nil) {
        self.overrideSocketPath = overrideSocketPath
    }

    public func setSocketOverride(_ path: String?) {
        lock.lock()
        let cleaned = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        overrideSocketPath = (cleaned?.isEmpty == false) ? cleaned : nil
        lock.unlock()
    }

    public func currentSocketOverride() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return overrideSocketPath
    }

    /// Detects the first existing Unix domain socket for OrbStack / Docker Desktop / Colima.
    public func detectSocket(homeDirectory: String = NSHomeDirectory()) -> (kind: DockerRuntimeKind, path: String)? {
        let fm = FileManager.default
        if let custom = currentSocketOverride(), fm.fileExists(atPath: custom) {
            return (.custom, custom)
        }

        let candidates: [(DockerRuntimeKind, String)] = [
            (.orbstack, "\(homeDirectory)/.orbstack/run/docker.sock"),
            (.dockerDesktop, "/var/run/docker.sock"),
            (.dockerDesktop, "\(homeDirectory)/.docker/run/docker.sock"),
            (.colima, "\(homeDirectory)/.colima/default/docker.sock")
        ]

        for (kind, path) in candidates {
            let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            if let attrs = try? fm.attributesOfItem(atPath: resolved),
               let fileType = attrs[.type] as? FileAttributeType,
               fileType == .typeSocket {
                return (kind, resolved)
            }
        }
        return nil
    }

    /// Fetches all containers (running & stopped) grouped by Docker Compose project.
    public func snapshot() -> DockerSnapshot {
        guard let detected = detectSocket() else {
            return .offline(reason: "socket_not_found")
        }

        let response = sendHTTPRequest(
            method: "GET",
            path: "/containers/json?all=1",
            socketPath: detected.path,
            timeoutSeconds: 2.0
        )

        guard response.connected else {
            return DockerSnapshot(
                runtime: .unavailable,
                socketPath: detected.path,
                isReachable: false,
                containers: [],
                groups: [],
                errorMessage: response.error ?? "daemon_unreachable"
            )
        }

        guard (200...299).contains(response.statusCode) else {
            return DockerSnapshot(
                runtime: detected.kind,
                socketPath: detected.path,
                isReachable: false,
                containers: [],
                groups: [],
                errorMessage: "HTTP \(response.statusCode)"
            )
        }

        let containers = Self.parseContainersJSON(response.body)
        let groups = Self.groupByCompose(containers)
        return DockerSnapshot(
            runtime: detected.kind,
            socketPath: detected.path,
            isReachable: true,
            containers: containers,
            groups: groups,
            errorMessage: nil
        )
    }

    public func startContainer(id: String) -> DockerActionResult {
        performContainerAction(id: id, action: "start")
    }

    public func stopContainer(id: String) -> DockerActionResult {
        performContainerAction(id: id, action: "stop")
    }

    public func restartContainer(id: String) -> DockerActionResult {
        performContainerAction(id: id, action: "restart")
    }

    public func startComposeProject(_ projectName: String) -> DockerComposeActionResult {
        performComposeProjectAction(projectName: projectName, action: .start)
    }

    public func stopComposeProject(_ projectName: String) -> DockerComposeActionResult {
        performComposeProjectAction(projectName: projectName, action: .stop)
    }

    public func restartComposeProject(_ projectName: String) -> DockerComposeActionResult {
        performComposeProjectAction(projectName: projectName, action: .restart)
    }

    /// Performs start, stop, or restart on every container matching `com.docker.compose.project == projectName`.
    /// Re-queries `/containers/json?all=1` live over UDS before issuing per-container POST requests so other
    /// projects and standalone containers are never touched. Never performs `compose down` or deletion.
    public func performComposeProjectAction(
        projectName: String,
        action: DockerComposeAction
    ) -> DockerComposeActionResult {
        let trimmed = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return DockerComposeActionResult(
                projectName: projectName,
                action: action,
                outcomes: [],
                errorMessage: "invalid_project_name"
            )
        }

        let snap = snapshot()
        guard snap.isReachable else {
            return DockerComposeActionResult(
                projectName: trimmed,
                action: action,
                outcomes: [],
                errorMessage: snap.errorMessage ?? "daemon_unreachable"
            )
        }

        let targets = Self.containers(inComposeProject: trimmed, from: snap.containers)
        guard !targets.isEmpty else {
            return DockerComposeActionResult(
                projectName: trimmed,
                action: action,
                outcomes: [],
                errorMessage: "project_not_found"
            )
        }

        var outcomes: [DockerComposeContainerOutcome] = []
        outcomes.reserveCapacity(targets.count)
        for container in targets {
            let res = performContainerAction(id: container.id, action: action.rawValue)
            outcomes.append(DockerComposeContainerOutcome(
                containerID: container.id,
                containerName: container.name,
                result: res
            ))
        }

        return DockerComposeActionResult(
            projectName: trimmed,
            action: action,
            outcomes: outcomes,
            errorMessage: nil
        )
    }

    /// Fetches recent stdout/stderr logs for a container and demultiplexes Docker's 8-byte stream framing.
    public func fetchLogs(containerID: String, tail: Int = 120) -> [String] {
        guard Self.isSafeContainerID(containerID),
              let detected = detectSocket() else {
            return []
        }
        let clampedTail = min(500, max(10, tail))
        let path = "/containers/\(containerID)/logs?stdout=1&stderr=1&tail=\(clampedTail)&timestamps=0"
        let res = sendHTTPRequest(method: "GET", path: path, socketPath: detected.path, timeoutSeconds: 2.5)
        guard res.connected, (200...299).contains(res.statusCode) else {
            return []
        }
        return Self.demultiplexDockerLogs(res.body)
    }

    /// Streams live stdout/stderr logs over the local AF_UNIX Docker socket (`follow=1`).
    /// Calling `cancel()` on the returned session shuts down and closes the socket immediately.
    @discardableResult
    public func startLogStream(
        containerID: String,
        tail: Int = 200,
        onLines: @escaping @Sendable ([DockerLogLine]) -> Void,
        onStateChange: @escaping @Sendable (DockerLogStreamState) -> Void
    ) -> DockerLogStreamSession? {
        guard Self.isSafeContainerID(containerID) else {
            onStateChange(.failed("invalid_container_id"))
            return nil
        }
        guard let detected = detectSocket() else {
            onStateChange(.failed("socket_not_found"))
            return nil
        }

        let session = DockerLogStreamSession()
        let clampedTail = min(1_000, max(10, tail))
        let socketPath = detected.path
        let reqPath = "/containers/\(containerID)/logs?stdout=1&stderr=1&follow=1&tail=\(clampedTail)&timestamps=0"

        onStateChange(.connecting)

        DispatchQueue.global(qos: .userInitiated).async {
            Self.runLogStreamLoop(
                session: session,
                socketPath: socketPath,
                requestPath: reqPath,
                onLines: onLines,
                onStateChange: onStateChange
            )
        }
        return session
    }

    private static func runLogStreamLoop(
        session: DockerLogStreamSession,
        socketPath: String,
        requestPath: String,
        onLines: @escaping @Sendable ([DockerLogLine]) -> Void,
        onStateChange: @escaping @Sendable (DockerLogStreamState) -> Void
    ) {
        defer { session.closeSocketIfNeeded() }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            onStateChange(.failed("socket_create_failed"))
            return
        }
        guard session.attach(fd: fd) else {
            return
        }

        var sendTV = timeval(tv_sec: 2, tv_usec: 0)
        var recvTV = timeval(tv_sec: 0, tv_usec: 500_000)
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &sendTV, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &recvTV, socklen_t(MemoryLayout<timeval>.size))
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)
        let pathUTF8 = Array(socketPath.utf8)
        guard pathUTF8.count < maxPathLen else {
            onStateChange(.failed("socket_path_too_long"))
            return
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: UInt8.self, capacity: maxPathLen) { buf in
                for i in 0..<pathUTF8.count {
                    buf[i] = pathUTF8[i]
                }
                buf[pathUTF8.count] = 0
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, addrLen)
            }
        }
        guard connectResult == 0 else {
            if !session.isCancelled {
                onStateChange(.failed("connect_errno_\(errno)"))
            }
            return
        }

        let reqStr = "GET \(requestPath) HTTP/1.1\r\nHost: localhost\r\nUser-Agent: Modiv/3.0\r\nAccept: */*\r\nConnection: close\r\n\r\n"
        let reqData = Data(reqStr.utf8)
        var sent = 0
        while sent < reqData.count {
            if session.isCancelled { return }
            let n = reqData.withUnsafeBytes { rawBuf -> Int in
                guard let base = rawBuf.baseAddress else { return -1 }
                return Darwin.send(fd, base.advanced(by: sent), reqData.count - sent, 0)
            }
            if n <= 0 {
                if !session.isCancelled {
                    onStateChange(.failed("send_failed"))
                }
                return
            }
            sent += n
        }

        var headerBuf = Data()
        let headerSep = Data("\r\n\r\n".utf8)
        var readBuf = [UInt8](repeating: 0, count: 8_192)
        var initialBody = Data()
        var statusCode = 0
        var isChunked = false

        while !session.isCancelled {
            let n = Darwin.recv(fd, &readBuf, readBuf.count, 0)
            if n > 0 {
                headerBuf.append(readBuf, count: n)
                if let sepRange = headerBuf.range(of: headerSep) {
                    let headerData = headerBuf.subdata(in: headerBuf.startIndex..<sepRange.lowerBound)
                    initialBody = headerBuf.subdata(in: sepRange.upperBound..<headerBuf.endIndex)
                    let headerText = String(data: headerData, encoding: .utf8) ?? ""
                    let headerLines = headerText.components(separatedBy: "\r\n")
                    let statusParts = (headerLines.first ?? "").split(separator: " ")
                    statusCode = statusParts.count >= 2 ? (Int(statusParts[1]) ?? 0) : 0
                    isChunked = headerLines.contains { line in
                        let lower = line.lowercased()
                        return lower.hasPrefix("transfer-encoding:") && lower.contains("chunked")
                    }
                    break
                }
                if headerBuf.count > 64 * 1024 {
                    onStateChange(.failed("malformed_http_header"))
                    return
                }
            } else if n == 0 {
                if !session.isCancelled {
                    onStateChange(.ended)
                }
                return
            } else {
                let err = errno
                if err == EAGAIN || err == EWOULDBLOCK || err == EINTR {
                    continue
                }
                if !session.isCancelled {
                    onStateChange(.failed("recv_errno_\(err)"))
                }
                return
            }
        }

        if session.isCancelled { return }
        guard (200...299).contains(statusCode) else {
            onStateChange(.failed("HTTP \(statusCode)"))
            return
        }

        onStateChange(.streaming)

        var chunkedDecoder = IncrementalChunkedDecoder()
        var logDecoder = DockerLogStreamDecoder()

        func processRawBody(_ chunk: Data) -> Bool {
            guard !chunk.isEmpty else { return true }
            let payload = isChunked ? chunkedDecoder.feed(chunk) : chunk
            if !payload.isEmpty {
                let lines = logDecoder.feed(payload)
                if !lines.isEmpty && !session.isCancelled {
                    onLines(lines)
                }
            }
            return !(isChunked && chunkedDecoder.isFinished)
        }

        if !initialBody.isEmpty {
            if !processRawBody(initialBody) {
                let tailLines = logDecoder.finish()
                if !tailLines.isEmpty && !session.isCancelled {
                    onLines(tailLines)
                }
                if !session.isCancelled {
                    onStateChange(.ended)
                }
                return
            }
        }

        while !session.isCancelled {
            let n = Darwin.recv(fd, &readBuf, readBuf.count, 0)
            if n > 0 {
                let chunk = Data(bytes: readBuf, count: n)
                if !processRawBody(chunk) {
                    break
                }
            } else if n == 0 {
                break
            } else {
                let err = errno
                if err == EAGAIN || err == EWOULDBLOCK || err == EINTR {
                    continue
                }
                if !session.isCancelled {
                    onStateChange(.failed("recv_errno_\(err)"))
                }
                return
            }
        }

        if !session.isCancelled {
            let tailLines = logDecoder.finish()
            if !tailLines.isEmpty {
                onLines(tailLines)
            }
            onStateChange(.ended)
        }
    }

    private func performContainerAction(id: String, action: String) -> DockerActionResult {
        guard Self.isSafeContainerID(id) else {
            return DockerActionResult(ok: false, statusCode: 400, message: "invalid_container_id")
        }
        guard let detected = detectSocket() else {
            return DockerActionResult(ok: false, statusCode: 0, message: "socket_not_found")
        }
        let res = sendHTTPRequest(
            method: "POST",
            path: "/containers/\(id)/\(action)",
            socketPath: detected.path,
            timeoutSeconds: 8.0
        )
        guard res.connected else {
            return DockerActionResult(ok: false, statusCode: 0, message: res.error ?? "connection_failed")
        }
        // Docker returns 204 No Content on success, 304 Not Modified if already started/stopped
        let ok = (200...299).contains(res.statusCode) || res.statusCode == 304
        let msg = ok ? "ok" : (String(data: res.body, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "HTTP \(res.statusCode)")
        return DockerActionResult(ok: ok, statusCode: res.statusCode, message: msg)
    }

    public static func isSafeContainerID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 128 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == ".") }
    }

    // MARK: - POSIX AF_UNIX HTTP/1.1 Transport

    private struct UDSHTTPResponse {
        let connected: Bool
        let statusCode: Int
        let body: Data
        let error: String?
    }

    private func sendHTTPRequest(
        method: String,
        path: String,
        socketPath: String,
        timeoutSeconds: Double
    ) -> UDSHTTPResponse {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            return UDSHTTPResponse(connected: false, statusCode: 0, body: Data(), error: "socket_create_failed")
        }
        defer { Darwin.close(fd) }

        var tv = timeval(
            tv_sec: Int(timeoutSeconds),
            tv_usec: Int32((timeoutSeconds - floor(timeoutSeconds)) * 1_000_000)
        )
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)
        let pathUTF8 = Array(socketPath.utf8)
        guard pathUTF8.count < maxPathLen else {
            return UDSHTTPResponse(connected: false, statusCode: 0, body: Data(), error: "socket_path_too_long")
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: UInt8.self, capacity: maxPathLen) { buf in
                for i in 0..<pathUTF8.count {
                    buf[i] = pathUTF8[i]
                }
                buf[pathUTF8.count] = 0
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, addrLen)
            }
        }
        guard connectResult == 0 else {
            return UDSHTTPResponse(connected: false, statusCode: 0, body: Data(), error: "connect_errno_\(errno)")
        }

        let reqStr = "\(method) \(path) HTTP/1.1\r\nHost: localhost\r\nUser-Agent: Modiv/3.0\r\nAccept: */*\r\nConnection: close\r\n\r\n"
        let reqData = Data(reqStr.utf8)
        var sent = 0
        while sent < reqData.count {
            let n = reqData.withUnsafeBytes { rawBuf -> Int in
                guard let base = rawBuf.baseAddress else { return -1 }
                return Darwin.send(fd, base.advanced(by: sent), reqData.count - sent, 0)
            }
            if n <= 0 {
                return UDSHTTPResponse(connected: false, statusCode: 0, body: Data(), error: "send_failed")
            }
            sent += n
        }

        var rawResponse = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        let maxBytes = 2 * 1024 * 1024 // 2 MB cap
        while rawResponse.count < maxBytes {
            let n = Darwin.recv(fd, &buffer, buffer.count, 0)
            if n > 0 {
                rawResponse.append(buffer, count: n)
            } else {
                break
            }
        }

        return Self.parseRawHTTPResponse(rawResponse)
    }

    // MARK: - Parsers (Public for deterministic unit tests)

    private static func parseRawHTTPResponse(_ raw: Data) -> UDSHTTPResponse {
        let separator = Data("\r\n\r\n".utf8)
        guard let range = raw.range(of: separator) else {
            return UDSHTTPResponse(connected: true, statusCode: 0, body: raw, error: "malformed_http_response")
        }
        let headerData = raw.subdata(in: raw.startIndex..<range.lowerBound)
        let bodyRaw = raw.subdata(in: range.upperBound..<raw.endIndex)
        let headerText = String(data: headerData, encoding: .utf8) ?? ""
        let headerLines = headerText.components(separatedBy: "\r\n")
        let statusLine = headerLines.first ?? ""
        let statusParts = statusLine.split(separator: " ")
        let statusCode = statusParts.count >= 2 ? (Int(statusParts[1]) ?? 0) : 0

        let isChunked = headerLines.contains { line in
            let lower = line.lowercased()
            return lower.hasPrefix("transfer-encoding:") && lower.contains("chunked")
        }

        let body = isChunked ? decodeChunkedHTTPBody(bodyRaw) : bodyRaw
        return UDSHTTPResponse(connected: true, statusCode: statusCode, body: body, error: nil)
    }

    /// Decodes HTTP/1.1 Transfer-Encoding: chunked body frames cleanly.
    public static func decodeChunkedHTTPBody(_ data: Data) -> Data {
        var output = Data()
        var offset = data.startIndex
        let crlf = Data("\r\n".utf8)

        while offset < data.endIndex {
            guard let lineEnd = data.range(of: crlf, in: offset..<data.endIndex) else { break }
            let sizeLineData = data.subdata(in: offset..<lineEnd.lowerBound)
            guard let sizeStr = String(data: sizeLineData, encoding: .utf8)?
                .split(separator: ";").first?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  let chunkSize = Int(sizeStr, radix: 16) else {
                break
            }
            if chunkSize == 0 { break }
            let chunkStart = lineEnd.upperBound
            let chunkEnd = chunkStart + chunkSize
            guard chunkEnd <= data.endIndex else {
                output.append(data.subdata(in: chunkStart..<data.endIndex))
                break
            }
            output.append(data.subdata(in: chunkStart..<chunkEnd))
            offset = min(data.endIndex, chunkEnd + 2)
        }
        return output
    }

    /// Parses Docker Engine `/containers/json` payload into typed container models.
    public static func parseContainersJSON(_ data: Data) -> [DockerContainerInfo] {
        guard let rawArray = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return []
        }

        var items: [DockerContainerInfo] = []
        for obj in rawArray {
            let id = obj["Id"] as? String ?? ""
            guard !id.isEmpty else { continue }
            let names = obj["Names"] as? [String] ?? []
            let rawName = names.first ?? String(id.prefix(12))
            let cleanName = rawName.hasPrefix("/") ? String(rawName.dropFirst()) : rawName
            let image = obj["Image"] as? String ?? ""
            let state = obj["State"] as? String ?? "unknown"
            let status = obj["Status"] as? String ?? state
            let createdUnix = (obj["Created"] as? NSNumber)?.doubleValue ?? 0
            let labels = obj["Labels"] as? [String: String] ?? [:]
            let composeProject = labels["com.docker.compose.project"]
            let composeService = labels["com.docker.compose.service"]

            var ports: [DockerPortMapping] = []
            if let rawPorts = obj["Ports"] as? [[String: Any]] {
                for p in rawPorts {
                    if let priv = (p["PrivatePort"] as? NSNumber)?.intValue {
                        let pub = (p["PublicPort"] as? NSNumber)?.intValue
                        let type = p["Type"] as? String ?? "tcp"
                        let ip = p["IP"] as? String
                        let mapping = DockerPortMapping(privatePort: priv, publicPort: pub, type: type, ip: ip)
                        if !ports.contains(mapping) {
                            ports.append(mapping)
                        }
                    }
                }
            }

            items.append(DockerContainerInfo(
                id: id,
                shortID: String(id.prefix(12)),
                name: cleanName,
                image: image,
                state: state,
                status: status,
                composeProject: composeProject,
                composeService: composeService,
                ports: ports,
                createdAt: Date(timeIntervalSince1970: createdUnix)
            ))
        }

        return items.sorted { lhs, rhs in
            if lhs.isRunning != rhs.isRunning { return lhs.isRunning }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Returns containers strictly matching the given `com.docker.compose.project` label, sorted by name.
    /// Standalone containers and containers belonging to other projects are excluded.
    public static func containers(
        inComposeProject projectName: String,
        from containers: [DockerContainerInfo]
    ) -> [DockerContainerInfo] {
        guard !projectName.isEmpty else { return [] }
        return containers
            .filter { $0.composeProject == projectName }
            .sorted { lhs, rhs in
                lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    public static func groupByCompose(_ containers: [DockerContainerInfo]) -> [DockerComposeGroup] {
        var byProject: [String: [DockerContainerInfo]] = [:]
        var standalone: [DockerContainerInfo] = []

        for c in containers {
            if let proj = c.composeProject, !proj.isEmpty {
                byProject[proj, default: []].append(c)
            } else {
                standalone.append(c)
            }
        }

        var groups: [DockerComposeGroup] = byProject.keys.sorted().map { project in
            DockerComposeGroup(
                projectName: project,
                isStandalone: false,
                containers: byProject[project] ?? []
            )
        }

        if !standalone.isEmpty {
            groups.append(DockerComposeGroup(
                projectName: "Standalone",
                isStandalone: true,
                containers: standalone
            ))
        }
        return groups
    }

    /// Strips Docker's 8-byte multiplexed log headers (`[stream,0,0,0,len3,len2,len1,len0]`) or falls back to plain text.
    public static func demultiplexDockerLogs(_ data: Data) -> [String] {
        guard !data.isEmpty else { return [] }
        var decoder = DockerLogStreamDecoder()
        var lines = decoder.feed(data)
        lines.append(contentsOf: decoder.finish())
        return lines.map(\.text)
    }
}
