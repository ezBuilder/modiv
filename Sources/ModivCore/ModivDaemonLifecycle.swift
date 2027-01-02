import Darwin
import Foundation

/// Single-PID process lifecycle utilities for Modiv and its `--core-daemon` helper.
/// Strictly scopes every inspection and termination to processes whose executable lives
/// inside the same app bundle path, never using `pkill` or `killall`.
public enum ModivDaemonLifecycle {
    public static let daemonArgument = "--core-daemon"
    public static let parentPIDArgument = "--parent-pid"

    /// Canonical path of the current running `.app` bundle (or executable if run outside a bundle).
    public static var currentBundlePath: String {
        let bundleURL = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
        if bundleURL.pathExtension.lowercased() == "app" {
            return bundleURL.path
        }
        let execPath = Bundle.main.executableURL?.resolvingSymlinksInPath().standardizedFileURL.path
            ?? URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().standardizedFileURL.path
        return canonicalBundlePath(forExecutablePath: execPath) ?? execPath
    }

    /// Resolves the canonical `.app` bundle path containing `execPath`, or the canonical executable path if not inside a `.app`.
    public static func canonicalBundlePath(forExecutablePath execPath: String) -> String? {
        guard !execPath.isEmpty else { return nil }
        let resolved = URL(fileURLWithPath: execPath).resolvingSymlinksInPath().standardizedFileURL
        var cursor = resolved
        while cursor.path != "/" && !cursor.path.isEmpty {
            if cursor.pathExtension.lowercased() == "app" {
                return cursor.path
            }
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
        }
        return resolved.path
    }

    /// Returns the resolved executable path of `pid` using `proc_pidpath`, or `nil` if unavailable.
    public static func executablePath(forPID pid: pid_t) -> String? {
        guard pid > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let raw = String(cString: buffer)
        guard !raw.isEmpty else { return nil }
        return URL(fileURLWithPath: raw).resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Returns `true` iff `pid`'s executable resides inside `bundlePath` (or equals it for non-bundle binaries).
    public static func isPID(_ pid: pid_t, ownedByBundlePath bundlePath: String) -> Bool {
        guard pid > 1, !bundlePath.isEmpty else { return false }
        guard let execPath = executablePath(forPID: pid) else { return false }
        let canonicalTarget = URL(fileURLWithPath: bundlePath).resolvingSymlinksInPath().standardizedFileURL.path
        if execPath == canonicalTarget {
            return true
        }
        let prefix = canonicalTarget.hasSuffix("/") ? canonicalTarget : canonicalTarget + "/"
        return execPath.hasPrefix(prefix)
    }

    /// Reads the `argv` array of `pid` directly from the kernel via `KERN_PROCARGS2`.
    public static func commandLineArguments(forPID pid: pid_t) -> [String]? {
        guard pid > 1 else { return nil }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: size_t = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return nil
        }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return nil
        }

        let argc: Int32 = buffer.withUnsafeBytes { ptr in
            ptr.load(as: Int32.self)
        }
        guard argc > 0, argc < 4096 else { return nil }

        var offset = MemoryLayout<Int32>.size
        // Skip exec_path C string
        while offset < size && buffer[offset] != 0 {
            offset += 1
        }
        // Skip trailing NUL padding after exec_path
        while offset < size && buffer[offset] == 0 {
            offset += 1
        }

        var args: [String] = []
        args.reserveCapacity(Int(argc))
        for _ in 0..<argc {
            guard offset < size else { break }
            let start = offset
            while offset < size && buffer[offset] != 0 {
                offset += 1
            }
            if let str = String(bytes: buffer[start..<offset], encoding: .utf8) {
                args.append(str)
            }
            offset += 1
        }
        return args.isEmpty ? nil : args
    }

    /// Lists all active PIDs on the system via `proc_listallpids`.
    public static func allPIDs() -> [pid_t] {
        let initialBytes = proc_listallpids(nil, 0)
        guard initialBytes > 0 else { return [] }
        let count = Int(initialBytes) / MemoryLayout<pid_t>.size + 64
        var pids = [pid_t](repeating: 0, count: count)
        let filledBytes = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filledBytes > 0 else { return [] }
        let actualCount = Int(filledBytes) / MemoryLayout<pid_t>.size
        return Array(pids.prefix(actualCount)).filter { $0 > 1 }
    }

    /// Finds running `--core-daemon` processes belonging strictly to `bundlePath`.
    public static func findOrphanDaemonPIDs(
        bundlePath: String = currentBundlePath,
        daemonFlag: String = daemonArgument,
        excludingPIDs: Set<pid_t> = [getpid()]
    ) -> [pid_t] {
        let canonicalBundle = URL(fileURLWithPath: bundlePath).resolvingSymlinksInPath().standardizedFileURL.path
        var matches: [pid_t] = []
        for pid in allPIDs() {
            if pid <= 1 || excludingPIDs.contains(pid) { continue }
            guard isPID(pid, ownedByBundlePath: canonicalBundle) else { continue }
            guard let args = commandLineArguments(forPID: pid), args.contains(daemonFlag) else { continue }
            matches.append(pid)
        }
        return matches.sorted()
    }

    /// Checks whether a process with `pid` currently exists.
    public static func isProcessAlive(_ pid: pid_t) -> Bool {
        guard pid > 1 else { return false }
        if kill(pid, 0) == 0 {
            return true
        }
        return errno == EPERM
    }

    /// Gracefully terminates the given PIDs one by one (`SIGTERM` -> wait -> `SIGKILL`).
    /// When `bundlePath` is provided, every PID is re-verified to belong to `bundlePath` before signaling.
    @discardableResult
    public static func terminatePIDsGracefully(
        _ pids: [pid_t],
        bundlePath: String? = nil,
        timeoutSeconds: TimeInterval = 1.5
    ) -> [pid_t] {
        let selfPID = getpid()
        var targets: [pid_t] = []
        var seen: Set<pid_t> = []
        for pid in pids {
            guard pid > 1, pid != selfPID, !seen.contains(pid) else { continue }
            if let bundlePath, !isPID(pid, ownedByBundlePath: bundlePath) {
                continue
            }
            seen.insert(pid)
            targets.append(pid)
        }
        guard !targets.isEmpty else { return [] }

        for pid in targets {
            _ = kill(pid, SIGTERM)
        }

        let deadline = Date().addingTimeInterval(max(0.05, timeoutSeconds))
        while Date() < deadline {
            if targets.allSatisfy({ !isProcessAlive($0) }) {
                return targets
            }
            Thread.sleep(forTimeInterval: 0.025)
        }

        let survivors = targets.filter { isProcessAlive($0) }
        if !survivors.isEmpty {
            for pid in survivors {
                if let bundlePath, !isPID(pid, ownedByBundlePath: bundlePath) {
                    continue
                }
                _ = kill(pid, SIGKILL)
            }
            let killDeadline = Date().addingTimeInterval(0.5)
            while Date() < killDeadline {
                if survivors.allSatisfy({ !isProcessAlive($0) }) {
                    break
                }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        return targets
    }

    /// Extracts `--parent-pid <pid>` or `--parent-pid=<pid>` from CLI arguments.
    public static func parseParentPID(from arguments: [String]) -> pid_t? {
        for index in arguments.indices {
            let arg = arguments[index]
            if arg == parentPIDArgument, index + 1 < arguments.count {
                if let pid = pid_t(arguments[index + 1]), pid > 1 {
                    return pid
                }
            } else if arg.hasPrefix(parentPIDArgument + "=") {
                let raw = String(arg.dropFirst(parentPIDArgument.count + 1))
                if let pid = pid_t(raw), pid > 1 {
                    return pid
                }
            }
        }
        return nil
    }
}

/// Watches a parent process via kqueue `NOTE_EXIT` (`DispatchSourceProcess`) plus a periodic
/// liveness check so a child `--core-daemon` never survives as an orphan if its parent exits or crashes.
public final class ModivParentExitWatcher: @unchecked Sendable {
    public let parentPID: pid_t
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var didFire = false
    private var cancelled = false
    private var procSource: DispatchSourceProcess?
    private var pollTimer: DispatchSourceTimer?
    private let onParentExit: @Sendable () -> Void

    public init(
        parentPID: pid_t,
        pollIntervalSeconds: TimeInterval = 0.5,
        onParentExit: @escaping @Sendable () -> Void
    ) {
        self.parentPID = parentPID
        self.queue = DispatchQueue(label: "app.ezbuilder.modiv.parent-exit-watcher", qos: .utility)
        self.onParentExit = onParentExit
        start(pollIntervalSeconds: pollIntervalSeconds)
    }

    deinit {
        cancel()
    }

    private func start(pollIntervalSeconds: TimeInterval) {
        guard parentPID > 1 else { return }

        if !ModivDaemonLifecycle.isProcessAlive(parentPID) {
            fireOnce()
            return
        }

        let source = DispatchSource.makeProcessSource(identifier: parentPID, eventMask: .exit, queue: queue)
        source.setEventHandler { [weak self] in
            self?.fireOnce()
        }
        procSource = source
        source.resume()

        let intervalMs = max(100, Int(pollIntervalSeconds * 1000))
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(intervalMs), repeating: .milliseconds(intervalMs))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if !ModivDaemonLifecycle.isProcessAlive(self.parentPID) {
                self.fireOnce()
            }
        }
        pollTimer = timer
        timer.resume()
    }

    private func fireOnce() {
        lock.lock()
        let shouldFire = !didFire && !cancelled
        if shouldFire {
            didFire = true
        }
        lock.unlock()

        if shouldFire {
            cancel()
            onParentExit()
        }
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let ps = procSource
        let pt = pollTimer
        procSource = nil
        pollTimer = nil
        lock.unlock()

        ps?.cancel()
        pt?.cancel()
    }
}
