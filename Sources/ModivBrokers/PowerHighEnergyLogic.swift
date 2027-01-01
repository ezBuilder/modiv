import AppKit
import Darwin
import Foundation

/// A single running user application sample ranked by relative activity score.
/// NOTE: `activityScore` is a composite estimate derived from CPU %, thread count,
/// and resident memory via public APIs. It is NOT a measured hardware wattage or energy reading.
public struct HighEnergyAppSample: Identifiable, Sendable, Equatable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let name: String
    public let bundleIdentifier: String?
    public let cpuPercent: Double
    public let threads: Int
    public let memoryMB: Double
    public let activityScore: Double
    public let ownedByCurrentUser: Bool
    public let isRegularApp: Bool
    public let isSystemProcess: Bool
    public let isSelf: Bool

    public init(
        pid: Int32,
        name: String,
        bundleIdentifier: String? = nil,
        cpuPercent: Double = 0,
        threads: Int = 0,
        memoryMB: Double = 0,
        activityScore: Double? = nil,
        ownedByCurrentUser: Bool = true,
        isRegularApp: Bool = true,
        isSystemProcess: Bool = false,
        isSelf: Bool = false
    ) {
        self.pid = pid
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        let safeCPU = max(0, cpuPercent)
        let safeThreads = max(0, threads)
        let safeMem = max(0, memoryMB)
        self.cpuPercent = safeCPU
        self.threads = safeThreads
        self.memoryMB = safeMem
        self.activityScore = activityScore ?? HighEnergyAppEvaluator.computeActivityScore(
            cpuPercent: safeCPU,
            threads: safeThreads,
            memoryMB: safeMem
        )
        self.ownedByCurrentUser = ownedByCurrentUser
        self.isRegularApp = isRegularApp
        self.isSystemProcess = isSystemProcess
        self.isSelf = isSelf
    }
}

/// Outcome of requesting a graceful quit (`NSRunningApplication.terminate()`).
public enum GracefulQuitResult: String, Sendable, Equatable {
    case requested
    case alreadyTerminated
    case blockedSelf
    case blockedProtected
    case failed
}

/// Pure, testable logic for activity scoring, sample parsing, exclusion rules, and ranking.
public enum HighEnergyAppEvaluator {
    public static let defaultLimit: Int = 8

    /// Core macOS system process names that must never appear in the user quit list.
    public static let protectedSystemProcessNames: Set<String> = [
        "kernel_task",
        "launchd",
        "WindowServer",
        "loginwindow",
        "Finder",
        "Dock",
        "SystemUIServer",
        "ControlCenter",
        "NotificationCenter",
        "Spotlight",
        "mds",
        "mds_stores",
        "mdworker",
        "mdworker_shared",
        "cfprefsd",
        "distnoted",
        "notifyd",
        "coreservicesd",
        "runningboardd",
        "bluetoothd",
        "airportd",
        "thermald",
        "powerd",
        "UserEventAgent",
        "coreaudiod",
        "mediaremoted",
        "tccd",
        "trustd",
        "securityd",
        "syslogd",
        "logd",
        "configd",
        "opendirectoryd",
        "hidd",
        "backboardd",
        "SpringBoard",
        "bird",
        "cloudd",
        "nsurlsessiond"
    ]

    /// System shell/daemon bundle IDs that must never be offered for quit.
    public static let protectedSystemBundleIDs: Set<String> = [
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.loginwindow",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.systemuiserver",
        "com.apple.spotlight",
        "com.apple.windowserver",
        "com.apple.screencaptureui",
        "com.apple.coreservices.uiagent",
        "com.apple.securityagent"
    ]

    /// System bundle ID prefixes that represent background OS services rather than user apps.
    public static let protectedSystemBundlePrefixes: [String] = [
        "com.apple.core",
        "com.apple.security.",
        "com.apple.systempreferences",
        "com.apple.wallpaper",
        "com.apple.assistant"
    ]

    /// Computes a relative composite activity score (consistent with MachTelemetryBroker).
    /// This is an estimate of resource activity, not measured hardware energy consumption.
    public static func computeActivityScore(
        cpuPercent: Double,
        threads: Int,
        memoryMB: Double
    ) -> Double {
        let cpu = max(0, cpuPercent)
        let thr = max(0, threads)
        let mem = max(0, memoryMB)
        return (cpu * 0.85) + (Double(thr) * 0.08) + (mem / 2048.0)
    }

    /// Returns true if the process name or bundle ID belongs to a protected macOS system component.
    public static func isSystemProcess(name: String, bundleIdentifier: String?) -> Bool {
        if protectedSystemProcessNames.contains(name) {
            return true
        }
        guard let rawBid = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawBid.isEmpty else {
            return false
        }
        let bid = rawBid.lowercased()
        if protectedSystemBundleIDs.contains(bid) {
            return true
        }
        return protectedSystemBundlePrefixes.contains { bid.hasPrefix($0) }
    }

    /// Returns true if the process represents Modiv itself.
    public static func isSelfProcess(
        pid: Int32,
        name: String,
        bundleIdentifier: String?,
        selfPID: Int32,
        selfBundleID: String?
    ) -> Bool {
        if pid == selfPID {
            return true
        }
        if let bid = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !bid.isEmpty {
            if let ownBid = selfBundleID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !ownBid.isEmpty,
               bid == ownBid {
                return true
            }
            if bid == "app.ezbuilder.modiv" || bid.hasPrefix("app.ezbuilder.modiv.") {
                return true
            }
        }
        if name.lowercased() == "modiv" && bundleIdentifier == nil {
            return true
        }
        return false
    }

    /// Returns true if a sample must be excluded from the high-energy user apps list.
    public static func shouldExclude(
        _ sample: HighEnergyAppSample,
        selfPID: Int32,
        selfBundleID: String?
    ) -> Bool {
        if sample.pid <= 1 { return true }
        if !sample.ownedByCurrentUser { return true }
        if !sample.isRegularApp { return true }
        if sample.isSelf || isSelfProcess(
            pid: sample.pid,
            name: sample.name,
            bundleIdentifier: sample.bundleIdentifier,
            selfPID: selfPID,
            selfBundleID: selfBundleID
        ) {
            return true
        }
        if sample.isSystemProcess || isSystemProcess(name: sample.name, bundleIdentifier: sample.bundleIdentifier) {
            return true
        }
        return false
    }

    /// Filters excluded processes, ranks by activityScore descending, and truncates to `limit`.
    public static func rankAndFilter(
        _ samples: [HighEnergyAppSample],
        selfPID: Int32,
        selfBundleID: String?,
        limit: Int = defaultLimit
    ) -> [HighEnergyAppSample] {
        guard limit > 0 else { return [] }
        let filtered = samples.filter { sample in
            !shouldExclude(sample, selfPID: selfPID, selfBundleID: selfBundleID)
        }
        let sorted = filtered.sorted { lhs, rhs in
            if lhs.activityScore != rhs.activityScore {
                return lhs.activityScore > rhs.activityScore
            }
            if lhs.cpuPercent != rhs.cpuPercent {
                return lhs.cpuPercent > rhs.cpuPercent
            }
            if lhs.memoryMB != rhs.memoryMB {
                return lhs.memoryMB > rhs.memoryMB
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        return Array(sorted.prefix(limit))
    }

    /// Parses standard `ps -axo pid,uid,%cpu,rss,comm` output rows into samples.
    /// Useful for fallback sampling and deterministic unit testing.
    public static func parsePSOutput(
        _ output: String,
        currentUID: UInt32,
        selfPID: Int32,
        selfBundleID: String? = nil,
        bundleIDByPID: [Int32: String] = [:],
        regularAppPIDs: Set<Int32>? = nil,
        limit: Int = defaultLimit
    ) -> [HighEnergyAppSample] {
        var parsed: [HighEnergyAppSample] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let parts = line.split(maxSplits: 4, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count == 5,
                  let pid = Int32(parts[0]),
                  let uid = UInt32(parts[1]),
                  let cpu = Double(parts[2]),
                  let rssKB = Double(parts[3]) else {
                continue
            }
            let rawComm = String(parts[4]).trimmingCharacters(in: .whitespacesAndNewlines)
            let name = URL(fileURLWithPath: rawComm).lastPathComponent
            guard !name.isEmpty else { continue }

            let bid = bundleIDByPID[pid]
            let isRegular = regularAppPIDs?.contains(pid) ?? true
            let memMB = rssKB / 1024.0
            let owned = (uid == currentUID)
            let sys = isSystemProcess(name: name, bundleIdentifier: bid)
            let me = isSelfProcess(
                pid: pid,
                name: name,
                bundleIdentifier: bid,
                selfPID: selfPID,
                selfBundleID: selfBundleID
            )

            parsed.append(HighEnergyAppSample(
                pid: pid,
                name: name,
                bundleIdentifier: bid,
                cpuPercent: cpu,
                threads: 0,
                memoryMB: memMB,
                ownedByCurrentUser: owned,
                isRegularApp: isRegular,
                isSystemProcess: sys,
                isSelf: me
            ))
        }
        return rankAndFilter(parsed, selfPID: selfPID, selfBundleID: selfBundleID, limit: limit)
    }
}

/// Public-API sampler for running user applications' relative activity scores.
public final class HighEnergyAppSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var prevProcCPU: [pid_t: (ns: UInt64, ts: CFAbsoluteTime)] = [:]

    public init() {}

    /// Clears cached CPU time baselines when sampling pauses (e.g. view disappears).
    public func resetBaseline() {
        lock.lock()
        prevProcCPU.removeAll(keepingCapacity: false)
        lock.unlock()
    }

    /// Samples running regular user applications using public libproc and NSWorkspace APIs.
    public func sample(limit: Int = HighEnergyAppEvaluator.defaultLimit) -> [HighEnergyAppSample] {
        guard limit > 0 else { return [] }
        let myUID = getuid()
        let myPID = getpid()
        let myBundleID = Bundle.main.bundleIdentifier
        let now = CFAbsoluteTimeGetCurrent()

        let runningApps = NSWorkspace.shared.runningApplications
        var appByPID: [pid_t: NSRunningApplication] = [:]
        appByPID.reserveCapacity(runningApps.count)
        for app in runningApps where app.activationPolicy == .regular && !app.isTerminated {
            appByPID[app.processIdentifier] = app
        }

        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let nsFactor = timebase.denom > 0 ? (Double(timebase.numer) / Double(timebase.denom)) : 1.0
        let maxCPU = Double(max(1, ProcessInfo.processInfo.processorCount)) * 100.0

        lock.lock()
        let oldProcCPU = prevProcCPU
        lock.unlock()

        var nextProcCPU: [pid_t: (ns: UInt64, ts: CFAbsoluteTime)] = [:]
        nextProcCPU.reserveCapacity(appByPID.count)

        let taskInfoSize = Int32(MemoryLayout<proc_taskinfo>.size)
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        var nameBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var samples: [HighEnergyAppSample] = []
        samples.reserveCapacity(appByPID.count)

        for (pid, app) in appByPID {
            guard pid > 1 else { continue }

            var taskInfo = proc_taskinfo()
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, taskInfoSize) == taskInfoSize else {
                continue
            }

            var bsdInfo = proc_bsdinfo()
            let owned = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, bsdSize) == bsdSize && bsdInfo.pbi_uid == myUID

            let nameLen = proc_name(pid, &nameBuf, UInt32(nameBuf.count))
            let procNameStr = nameLen > 0 ? String(cString: nameBuf) : ""
            let displayName = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = (displayName?.isEmpty == false) ? displayName! : (procNameStr.isEmpty ? "pid-\(pid)" : procNameStr)
            let bundleID = app.bundleIdentifier

            let cpuTicks = taskInfo.pti_total_user &+ taskInfo.pti_total_system
            let cpuNS = UInt64(Double(cpuTicks) * nsFactor)
            nextProcCPU[pid] = (cpuNS, now)

            var cpuPct = 0.0
            if let prev = oldProcCPU[pid], now > prev.ts, cpuNS >= prev.ns {
                let dNS = Double(cpuNS - prev.ns)
                let dSec = now - prev.ts
                if dSec >= 0.05 {
                    cpuPct = min(maxCPU, (dNS / (dSec * 1_000_000_000.0)) * 100.0)
                }
            }

            let memMB = Double(taskInfo.pti_resident_size) / 1_048_576.0
            let threads = Int(taskInfo.pti_threadnum)
            let isSys = HighEnergyAppEvaluator.isSystemProcess(name: procNameStr.isEmpty ? finalName : procNameStr, bundleIdentifier: bundleID)
            let isMe = HighEnergyAppEvaluator.isSelfProcess(
                pid: pid,
                name: procNameStr.isEmpty ? finalName : procNameStr,
                bundleIdentifier: bundleID,
                selfPID: myPID,
                selfBundleID: myBundleID
            )

            samples.append(HighEnergyAppSample(
                pid: pid,
                name: finalName,
                bundleIdentifier: bundleID,
                cpuPercent: cpuPct,
                threads: threads,
                memoryMB: memMB,
                ownedByCurrentUser: owned,
                isRegularApp: app.activationPolicy == .regular,
                isSystemProcess: isSys,
                isSelf: isMe
            ))
        }

        lock.lock()
        prevProcCPU = nextProcCPU
        lock.unlock()

        return HighEnergyAppEvaluator.rankAndFilter(
            samples,
            selfPID: myPID,
            selfBundleID: myBundleID,
            limit: limit
        )
    }

    /// Sends a graceful quit request (`NSRunningApplication.terminate()`) only.
    /// Never force-terminates or sends abrupt kill signals.
    public static func requestGracefulQuit(
        pid: Int32,
        expectedBundleID: String? = nil
    ) -> GracefulQuitResult {
        let myPID = getpid()
        let myBundleID = Bundle.main.bundleIdentifier
        guard pid > 1 else { return .blockedProtected }
        if pid == myPID { return .blockedSelf }

        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            return .alreadyTerminated
        }

        let bid = app.bundleIdentifier
        let name = app.localizedName ?? ""
        if let expected = expectedBundleID, !expected.isEmpty, bid != expected {
            return .blockedProtected
        }
        if HighEnergyAppEvaluator.isSelfProcess(
            pid: pid,
            name: name,
            bundleIdentifier: bid,
            selfPID: myPID,
            selfBundleID: myBundleID
        ) {
            return .blockedSelf
        }
        if HighEnergyAppEvaluator.isSystemProcess(name: name, bundleIdentifier: bid) || app.activationPolicy != .regular {
            return .blockedProtected
        }

        return app.terminate() ? .requested : .failed
    }
}
