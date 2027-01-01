import Darwin
import Foundation

/// A local socket authenticates the peer process with kernel credentials.
final class UpdateHealthChannel: @unchecked Sendable {
    private let listener: Int32
    let directory: URL
    let socketPath: String
    let token: String
    private static let pathKey = "MODIV_UPDATE_HEALTH_SOCKET"
    private static let tokenKey = "MODIV_UPDATE_HEALTH_TOKEN"
    nonisolated(unsafe) private static var clientFD: Int32 = -1

    init() throws {
        var template = Array("/tmp/mu-XXXXXX\0".utf8CString)
        guard let path = mkdtemp(&template) else { throw ModivSelfUpdateError.installationUnavailable }
        directory = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        socketPath = directory.appendingPathComponent("s").path
        token = UUID().uuidString
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        Self.suppressSIGPIPE(listener)
        _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
        guard listener >= 0 else { try? FileManager.default.removeItem(at: directory); throw ModivSelfUpdateError.installationUnavailable }
        do {
            try Self.withAddress(socketPath) { address, size in
                guard bind(listener, address, size) == 0, listen(listener, 1) == 0 else { throw ModivSelfUpdateError.installationUnavailable }
            }
        } catch {
            close(listener)
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    deinit { close(listener); try? FileManager.default.removeItem(at: directory) }

    func environment(_ original: [String: String]) -> [String: String] {
        var result = original
        result[Self.pathKey] = socketPath
        result[Self.tokenKey] = token
        return result
    }

    func waitForHealth(childPID: pid_t, timeout: TimeInterval) throws -> Bool {
        guard Self.waitReadable(listener, timeout: timeout) else { return false }
        let client = accept(listener, nil, nil)
        guard client >= 0 else { return false }
        defer { close(client) }
        Self.suppressSIGPIPE(client)
        guard try Self.peerPID(client) == childPID, Self.peerUID(client) == getuid(),
              Self.waitReadable(client, timeout: 5), try Self.receive(client, count: token.utf8.count) == token else { return false }
        try Self.send(client, text: "OK")
        guard Self.waitReadable(client, timeout: timeout),
              try Self.receive(client, count: token.utf8.count) == token else { return false }
        return true
    }

    /// Called before startup recovery. Establishes the channel to the signed helper.
    static func connectIfPresent(live: URL, environment: [String: String]) throws -> Bool {
        guard environment[pathKey] != nil || environment[tokenKey] != nil else { return false }
        guard let path = environment[pathKey], let token = environment[tokenKey], UUID(uuidString: token) != nil,
              path.hasPrefix("/tmp/mu-"), path.hasSuffix("/s"),
              let team = ModivAppSelfUpdater.configuredTeamID(in: live) else { throw ModivSelfUpdateError.installationUnavailable }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ModivSelfUpdateError.installationUnavailable }
        suppressSIGPIPE(fd)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        do {
            try withAddress(path) { address, size in
                guard connect(fd, address, size) == 0 else { throw ModivSelfUpdateError.installationUnavailable }
            }
            let parent = getppid()
            guard try peerPID(fd) == parent, peerUID(fd) == getuid() else { throw ModivSelfUpdateError.installationUnavailable }
            var binary = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(parent, &binary, UInt32(binary.count)) > 0 else { throw ModivSelfUpdateError.installationUnavailable }
            try ModivAppSelfUpdater.inspectTrustedHelper(at: URL(fileURLWithPath: String(cString: binary)), expectedTeamID: team)
            try send(fd, text: token)
            guard waitReadable(fd, timeout: 5), try receive(fd, count: 2) == "OK" else { throw ModivSelfUpdateError.installationUnavailable }
            guard clientFD == -1 else { throw ModivSelfUpdateError.installationUnavailable }
            clientFD = fd
            return true
        } catch { close(fd); throw error }
    }

    static func acknowledge(environment: [String: String]) throws {
        guard clientFD >= 0 else { return }
        let fd = clientFD
        clientFD = -1
        defer { close(fd) }
        guard let token = environment[tokenKey], UUID(uuidString: token) != nil else { throw ModivSelfUpdateError.installationUnavailable }
        try send(fd, text: token)
    }

    private static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) throws -> T) throws -> T {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw ModivSelfUpdateError.installationUnavailable }
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            for (index, byte) in bytes.enumerated() { destination[index] = UInt8(bitPattern: byte) }
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return try withUnsafePointer(to: &address) { pointer in
            try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { try body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    private static func peerPID(_ fd: Int32) throws -> pid_t {
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 else { throw ModivSelfUpdateError.installationUnavailable }
        return pid
    }

    private static func peerUID(_ fd: Int32) -> uid_t? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        return getpeereid(fd, &uid, &gid) == 0 ? uid : nil
    }

    private static func waitReadable(_ fd: Int32, timeout: TimeInterval) -> Bool {
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        return poll(&descriptor, 1, Int32(timeout * 1000)) > 0 && descriptor.revents & Int16(POLLIN) != 0
    }

    private static func suppressSIGPIPE(_ fd: Int32) {
        var enabled: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
    }

    private static func send(_ fd: Int32, text: String) throws {
        let data = Array(text.utf8)
        var sent = 0
        while sent < data.count {
            let n = data.withUnsafeBytes { Darwin.send(fd, $0.baseAddress!.advanced(by: sent), data.count - sent, 0) }
            guard n > 0 else { throw ModivSelfUpdateError.installationUnavailable }
            sent += n
        }
    }

    private static func receive(_ fd: Int32, count: Int) throws -> String {
        var bytes = [UInt8](repeating: 0, count: count)
        var received = 0
        while received < count {
            guard waitReadable(fd, timeout: 5) else { throw ModivSelfUpdateError.installationUnavailable }
            let n = bytes.withUnsafeMutableBytes { Darwin.recv(fd, $0.baseAddress!.advanced(by: received), count - received, 0) }
            guard n > 0 else { throw ModivSelfUpdateError.installationUnavailable }
            received += n
        }
        guard let text = String(bytes: bytes, encoding: .utf8) else { throw ModivSelfUpdateError.installationUnavailable }
        return text
    }
}
