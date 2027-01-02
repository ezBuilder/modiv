// Modiv Vitals Question-Action Diagnosis Engine.
// Design ideas for Responsibility PID aggregation and plain-language vitals cards
// reference Cloche (MIT License), re-architected for Modiv's 0-Polling model,
// external volume safety, bidirectional network quality, and read-only privacy summary.

import Darwin
import Foundation
import Network
#if canImport(AppKit)
import AppKit
#endif
#if canImport(ApplicationServices)
import ApplicationServices
#endif
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Core Diagnosis Models

public enum StatsVitalsCardKind: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case storage
    case memory
    case cpu
    case network

    public var id: String { rawValue }
}

public enum StatsVitalsVerdict: String, CaseIterable, Codable, Sendable, Hashable, Comparable {
    case good
    case caution
    case critical
    case unknown

    public var severityRank: Int {
        switch self {
        case .unknown: return 0
        case .good: return 1
        case .caution: return 2
        case .critical: return 3
        }
    }

    public static func < (lhs: StatsVitalsVerdict, rhs: StatsVitalsVerdict) -> Bool {
        lhs.severityRank < rhs.severityRank
    }
}

public struct StatsAppAttribution: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let bundleIdentifier: String?
    public let bundlePath: String?
    public let pid: pid_t?
    public let memoryBytes: UInt64
    public let cpuPercent: Double
    public let processCount: Int
    public let canQuit: Bool

    public init(
        id: String,
        name: String,
        bundleIdentifier: String? = nil,
        bundlePath: String? = nil,
        pid: pid_t? = nil,
        memoryBytes: UInt64 = 0,
        cpuPercent: Double = 0,
        processCount: Int = 1,
        canQuit: Bool = true
    ) {
        self.id = id
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.bundlePath = bundlePath
        self.pid = pid
        self.memoryBytes = memoryBytes
        self.cpuPercent = cpuPercent.isFinite && cpuPercent >= 0 ? cpuPercent : 0
        self.processCount = max(1, processCount)
        self.canQuit = canQuit
    }

    public var memoryGB: Double {
        Double(memoryBytes) / 1_073_741_824.0
    }
}

public enum StatsVitalsQuickAction: Codable, Sendable, Equatable, Hashable, Identifiable {
    case openStorageSettings
    case ejectExternalVolumes(count: Int)
    case showApp(StatsAppAttribution)
    case quitApp(StatsAppAttribution)
    case openActivityMonitorMemory
    case openActivityMonitorCPU
    case openActivityMonitorNetwork
    case runSpeedTest

    public var id: String {
        switch self {
        case .openStorageSettings:
            return "open_storage_settings"
        case .ejectExternalVolumes(let count):
            return "eject_external_volumes_\(count)"
        case .showApp(let app):
            return "show_app_\(app.id)"
        case .quitApp(let app):
            return "quit_app_\(app.id)"
        case .openActivityMonitorMemory:
            return "open_activity_monitor_memory"
        case .openActivityMonitorCPU:
            return "open_activity_monitor_cpu"
        case .openActivityMonitorNetwork:
            return "open_activity_monitor_network"
        case .runSpeedTest:
            return "run_speed_test"
        }
    }
}

public struct StatsVitalsCardDiagnosis: Identifiable, Codable, Sendable, Equatable {
    public var id: String { kind.rawValue }
    public let kind: StatsVitalsCardKind
    public let verdict: StatsVitalsVerdict
    public let headlineKey: String
    public let headline: String
    public let detail: String
    public let topApps: [StatsAppAttribution]
    public let actions: [StatsVitalsQuickAction]

    public init(
        kind: StatsVitalsCardKind,
        verdict: StatsVitalsVerdict,
        headlineKey: String,
        headline: String,
        detail: String,
        topApps: [StatsAppAttribution] = [],
        actions: [StatsVitalsQuickAction] = []
    ) {
        self.kind = kind
        self.verdict = verdict
        self.headlineKey = headlineKey
        self.headline = headline
        self.detail = detail
        self.topApps = topApps
        self.actions = actions
    }
}

// MARK: - Safe Quick Action Guard & Executor

public enum StatsAppQuickActionResult: Equatable, Sendable {
    case succeeded
    case blockedProtectedApp(reason: String)
    case appNotFound
    case failed(String)
}

public enum StatsAppQuickAction {
    public static let protectedBundleIdentifiers: Set<String> = [
        "com.apple.finder",
        "com.apple.loginwindow",
        "com.apple.windowserver",
        "com.apple.dock",
        "com.apple.systemuiserver",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui"
    ]

    public static func isProtected(
        bundleIdentifier: String?,
        bundlePath: String? = nil,
        pid: pid_t? = nil,
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> Bool {
        if let pid {
            if pid <= 1 || pid == currentPID {
                return true
            }
        }
        if let bundleID = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !bundleID.isEmpty,
           protectedBundleIdentifiers.contains(bundleID) {
            return true
        }
        if let path = bundlePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !path.isEmpty,
           path.hasPrefix("/System/Library/CoreServices/") {
            return true
        }
        if bundleIdentifier == nil && bundlePath == nil && pid == nil {
            return true
        }
        return false
    }

    public static func canQuit(
        _ app: StatsAppAttribution,
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> Bool {
        guard app.canQuit else { return false }
        return !isProtected(
            bundleIdentifier: app.bundleIdentifier,
            bundlePath: app.bundlePath,
            pid: app.pid,
            currentPID: currentPID
        )
    }

    public static func validateQuit(
        _ app: StatsAppAttribution,
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> StatsAppQuickActionResult {
        guard canQuit(app, currentPID: currentPID) else {
            return .blockedProtectedApp(reason: "Protected or system app cannot be quit safely")
        }
        return .succeeded
    }

    @discardableResult
    public static func quitApp(
        _ app: StatsAppAttribution,
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        terminator: ((StatsAppAttribution) -> Bool)? = nil
    ) -> StatsAppQuickActionResult {
        let validation = validateQuit(app, currentPID: currentPID)
        guard validation == .succeeded else {
            return validation
        }

        if let terminator {
            return terminator(app) ? .succeeded : .failed("Termination request rejected")
        }

        #if canImport(AppKit)
        if let running = findRunningApplication(for: app) {
            return running.terminate() ? .succeeded : .failed("Application declined graceful terminate")
        }
        return .appNotFound
        #else
        return .failed("AppKit unavailable on this platform")
        #endif
    }

    @discardableResult
    public static func showApp(
        _ app: StatsAppAttribution,
        activator: ((StatsAppAttribution) -> Bool)? = nil
    ) -> StatsAppQuickActionResult {
        if let activator {
            return activator(app) ? .succeeded : .failed("Activation request rejected")
        }

        #if canImport(AppKit)
        if let running = findRunningApplication(for: app) {
            return running.activate(options: []) ? .succeeded : .failed("Unable to activate application")
        }
        if let path = app.bundlePath, !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            let ok = NSWorkspace.shared.open(url)
            return ok ? .succeeded : .failed("Unable to open application bundle")
        }
        return .appNotFound
        #else
        return .failed("AppKit unavailable on this platform")
        #endif
    }

    @discardableResult
    public static func openStorageSettings() -> Bool {
        #if canImport(AppKit)
        guard let url = URL(string: "x-apple.systempreferences:com.apple.settings.Storage") else {
            return false
        }
        return NSWorkspace.shared.open(url)
        #else
        return false
        #endif
    }

    @discardableResult
    public static func openActivityMonitor() -> Bool {
        #if canImport(AppKit)
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        return NSWorkspace.shared.open(url)
        #else
        return false
        #endif
    }

    #if canImport(AppKit)
    private static func findRunningApplication(for app: StatsAppAttribution) -> NSRunningApplication? {
        if let pid = app.pid, pid > 0, let byPID = NSRunningApplication(processIdentifier: pid) {
            return byPID
        }
        if let bundleID = app.bundleIdentifier, !bundleID.isEmpty,
           let byBundle = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            return byBundle
        }
        return nil
    }
    #endif
}

// MARK: - Responsibility PID App-Level Aggregation

public struct StatsProcessResourceSample: Sendable, Codable, Equatable {
    public let pid: pid_t
    public let name: String
    public let bundleIdentifier: String?
    public let bundlePath: String?
    public let memoryBytes: UInt64
    public let cpuPercent: Double

    public init(
        pid: pid_t,
        name: String,
        bundleIdentifier: String? = nil,
        bundlePath: String? = nil,
        memoryBytes: UInt64 = 0,
        cpuPercent: Double = 0
    ) {
        self.pid = pid
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.bundlePath = bundlePath
        self.memoryBytes = memoryBytes
        self.cpuPercent = cpuPercent.isFinite && cpuPercent >= 0 ? cpuPercent : 0
    }
}

public struct StatsResponsibleAppIdentity: Sendable, Codable, Equatable, Hashable {
    public let responsiblePID: pid_t
    public let name: String
    public let bundleIdentifier: String?
    public let bundlePath: String?

    public init(
        responsiblePID: pid_t,
        name: String,
        bundleIdentifier: String? = nil,
        bundlePath: String? = nil
    ) {
        self.responsiblePID = responsiblePID
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.bundlePath = bundlePath
    }
}

public struct StatsAggregatedResources: Sendable, Codable, Equatable {
    public let topMemoryApps: [StatsAppAttribution]
    public let topCPUApps: [StatsAppAttribution]
    public let allApps: [StatsAppAttribution]

    public init(
        topMemoryApps: [StatsAppAttribution],
        topCPUApps: [StatsAppAttribution],
        allApps: [StatsAppAttribution]
    ) {
        self.topMemoryApps = topMemoryApps
        self.topCPUApps = topCPUApps
        self.allApps = allApps
    }
}

public struct StatsResponsibilityAggregator: Sendable, Equatable {
    public static let defaultEMAPreviousWeight: Double = 0.65
    public static let defaultEMACurrentWeight: Double = 0.35

    private typealias ResponsibilityFn = @convention(c) (pid_t) -> pid_t
    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
    private static let responsibilitySymbol: ResponsibilityFn? = {
        guard let sym = dlsym(rtldDefault, "responsibility_get_pid_responsible_for_pid") else {
            return nil
        }
        return unsafeBitCast(sym, to: ResponsibilityFn.self)
    }()

    public private(set) var smoothedCPUByAppID: [String: Double]
    public let emaPreviousWeight: Double
    public let emaCurrentWeight: Double

    public init(
        smoothedCPUByAppID: [String: Double] = [:],
        emaPreviousWeight: Double = StatsResponsibilityAggregator.defaultEMAPreviousWeight,
        emaCurrentWeight: Double = StatsResponsibilityAggregator.defaultEMACurrentWeight
    ) {
        self.smoothedCPUByAppID = smoothedCPUByAppID
        self.emaPreviousWeight = max(0, min(1, emaPreviousWeight))
        self.emaCurrentWeight = max(0, min(1, emaCurrentWeight))
    }

    public mutating func resetEMA() {
        smoothedCPUByAppID.removeAll()
    }

    /// Dynamically resolves the responsible parent PID via `responsibility_get_pid_responsible_for_pid`.
    /// Falls back to `pid` itself when the symbol is unavailable or returns an invalid PID.
    public static func responsiblePID(for pid: pid_t) -> pid_t {
        guard pid > 0 else { return pid }
        guard let fn = responsibilitySymbol else { return pid }
        let resolved = fn(pid)
        return resolved > 0 ? resolved : pid
    }

    /// Extracts the enclosing `.app` bundle path for a PID using `proc_pidpath`.
    public static func bundlePath(for pid: pid_t) -> String? {
        guard pid > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let execPath = String(cString: buffer)
        guard let range = execPath.range(of: ".app/") else { return nil }
        return String(execPath[..<range.lowerBound]) + ".app"
    }

    /// Default resolver that maps a process sample to its responsible parent app identity.
    public static func defaultIdentity(for sample: StatsProcessResourceSample) -> StatsResponsibleAppIdentity {
        let ownerPID = responsiblePID(for: sample.pid)
        let resolvedPath = bundlePath(for: ownerPID) ?? sample.bundlePath ?? bundlePath(for: sample.pid)

        var resolvedBundleID = sample.bundleIdentifier
        var resolvedName = sample.name

        #if canImport(AppKit)
        if let app = NSRunningApplication(processIdentifier: ownerPID) {
            if let bid = app.bundleIdentifier, !bid.isEmpty {
                resolvedBundleID = bid
            }
            if let localized = app.localizedName, !localized.isEmpty {
                resolvedName = localized
            }
        }
        #endif

        if resolvedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let path = resolvedPath {
            let last = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            if !last.isEmpty {
                resolvedName = last
            }
        }

        return StatsResponsibleAppIdentity(
            responsiblePID: ownerPID,
            name: resolvedName,
            bundleIdentifier: resolvedBundleID,
            bundlePath: resolvedPath
        )
    }

    /// Pure EMA smoothing helper (`0.65 * previous + 0.35 * current` by default).
    public static func smoothEMA(
        previous: Double?,
        current: Double,
        previousWeight: Double = defaultEMAPreviousWeight,
        currentWeight: Double = defaultEMACurrentWeight
    ) -> Double {
        let sanitizedCurrent = current.isFinite && current >= 0 ? current : 0
        guard let previous, previous.isFinite, previous >= 0 else {
            return sanitizedCurrent
        }
        return previous * previousWeight + sanitizedCurrent * currentWeight
    }

    /// Pure aggregation function: groups child/helper samples under their responsible app,
    /// sums memory bytes and CPU %, optionally applies EMA smoothing, marks protected apps
    /// (`canQuit = false`), and returns deterministic Top N lists.
    public static func aggregate(
        samples: [StatsProcessResourceSample],
        topCount: Int = 3,
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        previousCPUSmoothed: [String: Double]? = nil,
        emaPreviousWeight: Double = defaultEMAPreviousWeight,
        emaCurrentWeight: Double = defaultEMACurrentWeight,
        resolver: (StatsProcessResourceSample) -> StatsResponsibleAppIdentity = defaultIdentity(for:)
    ) -> StatsAggregatedResources {
        struct Bucket {
            var id: String
            var name: String
            var bundleIdentifier: String?
            var bundlePath: String?
            var responsiblePID: pid_t
            var memoryBytes: UInt64
            var cpuPercent: Double
            var processCount: Int
        }

        var buckets: [String: Bucket] = [:]

        for sample in samples {
            let identity = resolver(sample)
            let key = canonicalKey(for: identity)
            let safeCPU = sample.cpuPercent.isFinite && sample.cpuPercent >= 0 ? sample.cpuPercent : 0

            if var existing = buckets[key] {
                let (sumBytes, overflow) = existing.memoryBytes.addingReportingOverflow(sample.memoryBytes)
                existing.memoryBytes = overflow ? UInt64.max : sumBytes
                existing.cpuPercent += safeCPU
                existing.processCount += 1
                if existing.bundleIdentifier == nil, let bid = identity.bundleIdentifier, !bid.isEmpty {
                    existing.bundleIdentifier = bid
                }
                if existing.bundlePath == nil, let path = identity.bundlePath, !path.isEmpty {
                    existing.bundlePath = path
                }
                if sample.pid == identity.responsiblePID, !identity.name.isEmpty {
                    existing.name = identity.name
                }
                buckets[key] = existing
            } else {
                let displayName = identity.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? sample.name
                    : identity.name
                buckets[key] = Bucket(
                    id: key,
                    name: displayName,
                    bundleIdentifier: identity.bundleIdentifier,
                    bundlePath: identity.bundlePath,
                    responsiblePID: identity.responsiblePID,
                    memoryBytes: sample.memoryBytes,
                    cpuPercent: safeCPU,
                    processCount: 1
                )
            }
        }

        let hasPreviousEMA = previousCPUSmoothed != nil && !(previousCPUSmoothed?.isEmpty ?? true)
        var allApps: [StatsAppAttribution] = []
        allApps.reserveCapacity(buckets.count)

        for bucket in buckets.values {
            let finalCPU: Double
            if hasPreviousEMA, let previousMap = previousCPUSmoothed {
                let prev = previousMap[bucket.id] ?? 0
                finalCPU = smoothEMA(
                    previous: prev,
                    current: bucket.cpuPercent,
                    previousWeight: emaPreviousWeight,
                    currentWeight: emaCurrentWeight
                )
            } else {
                finalCPU = bucket.cpuPercent
            }

            let isProtected = StatsAppQuickAction.isProtected(
                bundleIdentifier: bucket.bundleIdentifier,
                bundlePath: bucket.bundlePath,
                pid: bucket.responsiblePID,
                currentPID: currentPID
            )

            allApps.append(
                StatsAppAttribution(
                    id: bucket.id,
                    name: bucket.name,
                    bundleIdentifier: bucket.bundleIdentifier,
                    bundlePath: bucket.bundlePath,
                    pid: bucket.responsiblePID,
                    memoryBytes: bucket.memoryBytes,
                    cpuPercent: finalCPU,
                    processCount: bucket.processCount,
                    canQuit: !isProtected
                )
            )
        }

        let limit = max(0, topCount)
        let sortedMemory = allApps.sorted { lhs, rhs in
            if lhs.memoryBytes != rhs.memoryBytes {
                return lhs.memoryBytes > rhs.memoryBytes
            }
            let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            return cmp != .orderedSame ? cmp == .orderedAscending : lhs.id < rhs.id
        }
        let sortedCPU = allApps.sorted { lhs, rhs in
            if lhs.cpuPercent != rhs.cpuPercent {
                return lhs.cpuPercent > rhs.cpuPercent
            }
            let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            return cmp != .orderedSame ? cmp == .orderedAscending : lhs.id < rhs.id
        }

        return StatsAggregatedResources(
            topMemoryApps: Array(sortedMemory.prefix(limit)),
            topCPUApps: Array(sortedCPU.prefix(limit)),
            allApps: sortedMemory
        )
    }

    /// Stateful EMA-smoothed aggregation across consecutive on-demand snapshots.
    public mutating func aggregateWithEMA(
        samples: [StatsProcessResourceSample],
        topCount: Int = 3,
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        resolver: (StatsProcessResourceSample) -> StatsResponsibleAppIdentity = defaultIdentity(for:)
    ) -> StatsAggregatedResources {
        let result = Self.aggregate(
            samples: samples,
            topCount: topCount,
            currentPID: currentPID,
            previousCPUSmoothed: smoothedCPUByAppID.isEmpty ? nil : smoothedCPUByAppID,
            emaPreviousWeight: emaPreviousWeight,
            emaCurrentWeight: emaCurrentWeight,
            resolver: resolver
        )

        var nextMap: [String: Double] = [:]
        for app in result.allApps where app.cpuPercent >= 0.05 {
            nextMap[app.id] = app.cpuPercent
        }
        smoothedCPUByAppID = nextMap
        return result
    }

    private static func canonicalKey(for identity: StatsResponsibleAppIdentity) -> String {
        if let bid = identity.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !bid.isEmpty {
            return bid
        }
        if let path = identity.bundlePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !path.isEmpty {
            return path
        }
        return "pid:\(identity.responsiblePID)"
    }
}

// MARK: - Network Reachability & Speed Interpretation

public enum StatsNetworkReachability: String, Codable, Sendable, Equatable, Hashable {
    case online
    case noInternet = "no_internet"
    case offline
    case checking
}

public enum StatsCaptiveProbeOutcome: Sendable, Equatable {
    case notChecked
    case checking
    case reachable(latencyMs: Int)
    case unreachable
}

public enum StatsSpeedTier: String, Codable, Sendable, Equatable, Hashable {
    case slow
    case basic
    case comfortable
    case abundant
}

public struct StatsSpeedInterpretation: Codable, Sendable, Equatable {
    public let tier: StatsSpeedTier
    public let summaryKey: String
    public let summary: String

    public init(tier: StatsSpeedTier, summaryKey: String, summary: String) {
        self.tier = tier
        self.summaryKey = summaryKey
        self.summary = summary
    }
}

/// Opt-in, on-demand reachability probe against Apple's captive portal endpoint.
/// Never starts any background timer or periodic polling.
public enum StatsCaptiveReachabilityChecker {
    public static let probeURLString = "https://captive.apple.com/hotspot-detect.html"

    public static func isSuccessResponse(statusCode: Int, body: String) -> Bool {
        (200..<300).contains(statusCode) && body.localizedCaseInsensitiveContains("Success")
    }

    public static func check(
        timeoutSeconds: TimeInterval = 4.0,
        session: URLSession? = nil
    ) async -> StatsCaptiveProbeOutcome {
        guard let url = URL(string: probeURLString) else {
            return .unreachable
        }
        var request = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
            timeoutInterval: max(1.0, timeoutSeconds)
        )
        request.httpShouldHandleCookies = false

        let ownsSession = session == nil
        let activeSession = session ?? URLSession(configuration: .ephemeral)
        defer {
            if ownsSession {
                activeSession.finishTasksAndInvalidate()
            }
        }

        let start = ProcessInfo.processInfo.systemUptime
        do {
            let (data, response) = try await activeSession.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .unreachable
            }
            let body = String(decoding: data, as: UTF8.self)
            guard isSuccessResponse(statusCode: http.statusCode, body: body) else {
                return .unreachable
            }
            let elapsedMs = max(1, Int(((ProcessInfo.processInfo.systemUptime - start) * 1000.0).rounded()))
            return .reachable(latencyMs: elapsedMs)
        } catch {
            return .unreachable
        }
    }
}

// MARK: - 4-Card Vitals Diagnoser

public struct StatsStorageDiagnosisInput: Sendable, Codable, Equatable {
    public let freeGB: Double?
    public let totalGB: Double?
    public let externalVolumeCount: Int

    public init(freeGB: Double?, totalGB: Double?, externalVolumeCount: Int = 0) {
        self.freeGB = freeGB
        self.totalGB = totalGB
        self.externalVolumeCount = max(0, externalVolumeCount)
    }

    public init(
        availableBytes: Int64?,
        totalBytes: Int64?,
        externalVolumes: [ExternalVolumeInfo] = []
    ) {
        self.freeGB = availableBytes.flatMap { $0 >= 0 ? Double($0) / 1_000_000_000.0 : nil }
        self.totalGB = totalBytes.flatMap { $0 > 0 ? Double($0) / 1_000_000_000.0 : nil }
        self.externalVolumeCount = externalVolumes.count
    }
}

public struct StatsMemoryDiagnosisInput: Sendable, Codable, Equatable {
    public let pressureLevel: Int?
    public let usedGB: Double?
    public let totalGB: Double?
    public let topApps: [StatsAppAttribution]

    public init(
        pressureLevel: Int?,
        usedGB: Double?,
        totalGB: Double?,
        topApps: [StatsAppAttribution] = []
    ) {
        self.pressureLevel = pressureLevel
        self.usedGB = usedGB
        self.totalGB = totalGB
        self.topApps = topApps
    }
}

public struct StatsCPUDiagnosisInput: Sendable, Equatable {
    public let usagePercent: Double?
    public let thermalState: ProcessInfo.ThermalState
    public let topApps: [StatsAppAttribution]

    public init(
        usagePercent: Double?,
        thermalState: ProcessInfo.ThermalState = .nominal,
        topApps: [StatsAppAttribution] = []
    ) {
        self.usagePercent = usagePercent
        self.thermalState = thermalState
        self.topApps = topApps
    }
}

public struct StatsNetworkDiagnosisInput: Sendable, Equatable {
    public let pathStatus: NWPath.Status
    public let captiveOutcome: StatsCaptiveProbeOutcome
    public let downloadMbps: Double?
    public let uploadMbps: Double?
    public let interfaceName: String?

    public init(
        pathStatus: NWPath.Status,
        captiveOutcome: StatsCaptiveProbeOutcome = .notChecked,
        downloadMbps: Double? = nil,
        uploadMbps: Double? = nil,
        interfaceName: String? = nil
    ) {
        self.pathStatus = pathStatus
        self.captiveOutcome = captiveOutcome
        self.downloadMbps = downloadMbps
        self.uploadMbps = uploadMbps
        self.interfaceName = interfaceName
    }
}

public enum StatsVitalsDiagnoser {
    /// On-demand read of `kern.memorystatus_vm_pressure_level` (1=normal, 2=warning, 4=critical).
    public static func readMemoryPressureLevel() -> Int? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else {
            return nil
        }
        return Int(level)
    }

    // MARK: Storage

    public static func diagnoseStorage(_ input: StatsStorageDiagnosisInput) -> StatsVitalsCardDiagnosis {
        var actions: [StatsVitalsQuickAction] = [.openStorageSettings]
        if input.externalVolumeCount > 0 {
            actions.append(.ejectExternalVolumes(count: input.externalVolumeCount))
        }

        guard let freeGB = input.freeGB,
              let totalGB = input.totalGB,
              freeGB.isFinite,
              totalGB.isFinite,
              totalGB > 0,
              freeGB >= 0 else {
            let detail = input.externalVolumeCount > 0
                ? "시동 디스크 용량을 확인할 수 없음 · 외장 볼륨 \(input.externalVolumeCount)개 연결됨"
                : "시동 디스크 용량을 확인할 수 없음"
            return StatsVitalsCardDiagnosis(
                kind: .storage,
                verdict: .unknown,
                headlineKey: "stats.vitals.storage.unknown",
                headline: "확인 불가",
                detail: detail,
                topApps: [],
                actions: actions
            )
        }

        let clampedFree = min(freeGB, totalGB)
        let freeRatio = clampedFree / totalGB
        let verdict: StatsVitalsVerdict
        let headlineKey: String
        let headline: String

        if freeRatio < 0.10 || clampedFree < 15.0 {
            verdict = .critical
            headlineKey = "stats.vitals.storage.critical"
            headline = "저장 공간 부족"
        } else if freeRatio < 0.20 {
            verdict = .caution
            headlineKey = "stats.vitals.storage.caution"
            headline = "저장 공간 주의"
        } else {
            verdict = .good
            headlineKey = "stats.vitals.storage.good"
            headline = "저장 공간 여유"
        }

        let freePct = Int((freeRatio * 100.0).rounded())
        var detail = String(format: "%.1f / %.0f GB 남음 (%d%%)", clampedFree, totalGB, freePct)
        if input.externalVolumeCount > 0 {
            detail += " · 외장 볼륨 \(input.externalVolumeCount)개 연결됨"
        }

        return StatsVitalsCardDiagnosis(
            kind: .storage,
            verdict: verdict,
            headlineKey: headlineKey,
            headline: headline,
            detail: detail,
            topApps: [],
            actions: actions
        )
    }

    // MARK: Memory

    public static func diagnoseMemory(
        _ input: StatsMemoryDiagnosisInput,
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> StatsVitalsCardDiagnosis {
        let verdict: StatsVitalsVerdict
        let headlineKey: String
        let headline: String

        switch input.pressureLevel {
        case 1:
            verdict = .good
            headlineKey = "stats.vitals.memory.good"
            headline = "메모리 여유"
        case 2, 3:
            verdict = .caution
            headlineKey = "stats.vitals.memory.caution"
            headline = "메모리 압박"
        case let level? where level >= 4:
            verdict = .critical
            headlineKey = "stats.vitals.memory.critical"
            headline = "메모리 부족"
        default:
            verdict = .unknown
            headlineKey = "stats.vitals.memory.unknown"
            headline = "확인 불가"
        }

        let top3 = Array(input.topApps.prefix(3))
        let detail: String
        if let used = input.usedGB, let total = input.totalGB,
           used.isFinite, total.isFinite, used >= 0, total > 0 {
            detail = String(format: "%.1f / %.0f GB 사용 중", used, total)
        } else {
            detail = "메모리 사용량 확인 중"
        }

        var actions: [StatsVitalsQuickAction] = []
        for app in top3 {
            actions.append(.showApp(app))
            if StatsAppQuickAction.canQuit(app, currentPID: currentPID) {
                actions.append(.quitApp(app))
            }
        }
        actions.append(.openActivityMonitorMemory)

        return StatsVitalsCardDiagnosis(
            kind: .memory,
            verdict: verdict,
            headlineKey: headlineKey,
            headline: headline,
            detail: detail,
            topApps: top3,
            actions: actions
        )
    }

    // MARK: CPU

    public static func diagnoseCPU(
        _ input: StatsCPUDiagnosisInput,
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> StatsVitalsCardDiagnosis {
        let baseVerdict: StatsVitalsVerdict
        if let usage = input.usagePercent, usage.isFinite, usage >= 0 {
            if usage < 35.0 {
                baseVerdict = .good
            } else if usage < 70.0 {
                baseVerdict = .caution
            } else {
                baseVerdict = .critical
            }
        } else {
            baseVerdict = .unknown
        }

        let verdict = escalateForThermal(base: baseVerdict, thermalState: input.thermalState)
        let headlineKey: String
        let headline: String
        switch verdict {
        case .good:
            headlineKey = "stats.vitals.cpu.good"
            headline = "CPU 안정"
        case .caution:
            headlineKey = "stats.vitals.cpu.caution"
            headline = "CPU 바쁨"
        case .critical:
            headlineKey = "stats.vitals.cpu.critical"
            headline = "CPU 과부하"
        case .unknown:
            headlineKey = "stats.vitals.cpu.unknown"
            headline = "확인 불가"
        }

        let thermalNote: String?
        switch input.thermalState {
        case .nominal:
            thermalNote = nil
        case .fair:
            thermalNote = "온도 다소 높음"
        case .serious:
            thermalNote = "발열 주의(성능 제한 가능)"
        case .critical:
            thermalNote = "고온 경고(즉시 냉각 필요)"
        @unknown default:
            thermalNote = nil
        }

        let usageText: String
        if let usage = input.usagePercent, usage.isFinite, usage >= 0 {
            usageText = "\(Int(usage.rounded()))% 사용 중"
        } else {
            usageText = "사용률 확인 중"
        }
        let detail = thermalNote.map { "\(usageText) · \($0)" } ?? usageText

        let top3 = Array(input.topApps.prefix(3))
        var actions: [StatsVitalsQuickAction] = []
        for app in top3 {
            actions.append(.showApp(app))
            if StatsAppQuickAction.canQuit(app, currentPID: currentPID) {
                actions.append(.quitApp(app))
            }
        }
        actions.append(.openActivityMonitorCPU)

        return StatsVitalsCardDiagnosis(
            kind: .cpu,
            verdict: verdict,
            headlineKey: headlineKey,
            headline: headline,
            detail: detail,
            topApps: top3,
            actions: actions
        )
    }

    private static func escalateForThermal(
        base: StatsVitalsVerdict,
        thermalState: ProcessInfo.ThermalState
    ) -> StatsVitalsVerdict {
        switch thermalState {
        case .nominal, .fair:
            return base
        case .serious:
            switch base {
            case .unknown, .good: return .caution
            case .caution, .critical: return .critical
            }
        case .critical:
            return .critical
        @unknown default:
            return base
        }
    }

    // MARK: Network

    public static func resolveReachability(
        pathStatus: NWPath.Status,
        captiveOutcome: StatsCaptiveProbeOutcome = .notChecked
    ) -> StatsNetworkReachability {
        switch pathStatus {
        case .unsatisfied:
            return .offline
        case .requiresConnection:
            return .checking
        case .satisfied:
            switch captiveOutcome {
            case .reachable, .notChecked:
                return .online
            case .unreachable:
                return .noInternet
            case .checking:
                return .checking
            }
        @unknown default:
            return .checking
        }
    }

    public static func interpretDownloadSpeed(mbps: Double) -> StatsSpeedInterpretation {
        let safe = mbps.isFinite && mbps >= 0 ? mbps : 0
        if safe < 5.0 {
            return StatsSpeedInterpretation(
                tier: .slow,
                summaryKey: "stats.vitals.network.speed.slow",
                summary: "느림"
            )
        }
        if safe < 25.0 {
            return StatsSpeedInterpretation(
                tier: .basic,
                summaryKey: "stats.vitals.network.speed.basic",
                summary: "일반 웹/화상회의"
            )
        }
        if safe < 100.0 {
            return StatsSpeedInterpretation(
                tier: .comfortable,
                summaryKey: "stats.vitals.network.speed.comfortable",
                summary: "스트리밍·작업 쾌적"
            )
        }
        return StatsSpeedInterpretation(
            tier: .abundant,
            summaryKey: "stats.vitals.network.speed.abundant",
            summary: "대용량·4K 여유"
        )
    }

    public static func diagnoseNetwork(_ input: StatsNetworkDiagnosisInput) -> StatsVitalsCardDiagnosis {
        let reachability = resolveReachability(
            pathStatus: input.pathStatus,
            captiveOutcome: input.captiveOutcome
        )

        let verdict: StatsVitalsVerdict
        let headlineKey: String
        let headline: String
        var detailParts: [String] = []

        switch reachability {
        case .online:
            verdict = .good
            headlineKey = "stats.vitals.network.online"
            headline = "온라인"
            if case .reachable(let latencyMs) = input.captiveOutcome {
                detailParts.append("응답 \(latencyMs) ms")
            }
        case .noInternet:
            verdict = .caution
            headlineKey = "stats.vitals.network.no_internet"
            headline = "인터넷 연결 없음"
            detailParts.append("네트워크 인터페이스는 연결되었으나 외부 도달 불가")
        case .offline:
            verdict = .critical
            headlineKey = "stats.vitals.network.offline"
            headline = "오프라인"
            detailParts.append("연결된 네트워크 없음")
        case .checking:
            verdict = .unknown
            headlineKey = "stats.vitals.network.checking"
            headline = "연결 확인 중"
            detailParts.append("네트워크 경로 상태 확인 중")
        }

        if let dl = input.downloadMbps, dl.isFinite, dl >= 0, reachability == .online {
            let speedText = dl < 10.0 ? String(format: "%.1f Mbps", dl) : String(format: "%.0f Mbps", dl)
            let interp = interpretDownloadSpeed(mbps: dl)
            detailParts.append("\(speedText) · \(interp.summary)")
        }

        if let iface = input.interfaceName?.trimmingCharacters(in: .whitespacesAndNewlines), !iface.isEmpty {
            detailParts.append(iface)
        }

        let detail = detailParts.isEmpty ? "네트워크 정상" : detailParts.joined(separator: " · ")

        return StatsVitalsCardDiagnosis(
            kind: .network,
            verdict: verdict,
            headlineKey: headlineKey,
            headline: headline,
            detail: detail,
            topApps: [],
            actions: [.runSpeedTest, .openActivityMonitorNetwork]
        )
    }
}

// MARK: - Read-Only Privacy Access Summary (Camera, Mic, Accessibility, Input Monitoring)

public enum StatsPrivacyCapability: String, CaseIterable, Codable, Sendable, Hashable {
    case camera
    case microphone
    case accessibility
    case inputMonitoring = "input_monitoring"
}

public struct StatsPrivacyAppEntry: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let bundleIdentifier: String?
    public let bundlePath: String?
    public let pid: pid_t?
    public let capabilities: [StatsPrivacyCapability]
    public let isRunning: Bool

    public init(
        id: String? = nil,
        name: String,
        bundleIdentifier: String? = nil,
        bundlePath: String? = nil,
        pid: pid_t? = nil,
        capabilities: [StatsPrivacyCapability],
        isRunning: Bool = true
    ) {
        let resolvedID: String
        if let id, !id.isEmpty {
            resolvedID = id
        } else if let bid = bundleIdentifier, !bid.isEmpty {
            resolvedID = bid.lowercased()
        } else if let path = bundlePath, !path.isEmpty {
            resolvedID = path
        } else if let pid {
            resolvedID = "pid:\(pid)"
        } else {
            resolvedID = name.lowercased()
        }
        self.id = resolvedID
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.bundlePath = bundlePath
        self.pid = pid
        self.capabilities = Array(Set(capabilities)).sorted { $0.rawValue < $1.rawValue }
        self.isRunning = isRunning
    }
}

/// Strictly read-only summary of hardware privacy (camera/microphone) and
/// public accessibility / input monitoring status for running apps.
/// Never modifies OS privacy settings or suppresses macOS security indicators.
public struct StatsPrivacyAccessSummary: Codable, Sendable, Equatable {
    public let cameraActive: Bool
    public let microphoneActive: Bool
    public let currentProcessAccessibilityTrusted: Bool
    public let currentProcessInputMonitoringTrusted: Bool
    public let observedApps: [StatsPrivacyAppEntry]

    public init(
        cameraActive: Bool = false,
        microphoneActive: Bool = false,
        currentProcessAccessibilityTrusted: Bool = false,
        currentProcessInputMonitoringTrusted: Bool = false,
        observedApps: [StatsPrivacyAppEntry] = []
    ) {
        self.cameraActive = cameraActive
        self.microphoneActive = microphoneActive
        self.currentProcessAccessibilityTrusted = currentProcessAccessibilityTrusted
        self.currentProcessInputMonitoringTrusted = currentProcessInputMonitoringTrusted
        self.observedApps = observedApps
    }

    public var isAnyHardwareActive: Bool {
        cameraActive || microphoneActive
    }

    public var accessibilityApps: [StatsPrivacyAppEntry] {
        observedApps.filter { $0.capabilities.contains(.accessibility) }
    }

    public var inputMonitoringApps: [StatsPrivacyAppEntry] {
        observedApps.filter { $0.capabilities.contains(.inputMonitoring) }
    }

    public static func build(
        hardware: HardwarePrivacySnapshot = HardwarePrivacySnapshot(),
        currentAccessibilityTrusted: Bool,
        currentInputMonitoringTrusted: Bool,
        runningApps: [StatsPrivacyAppEntry]
    ) -> StatsPrivacyAccessSummary {
        var merged: [String: StatsPrivacyAppEntry] = [:]
        for entry in runningApps where !entry.capabilities.isEmpty {
            if let existing = merged[entry.id] {
                let unionCaps = Array(Set(existing.capabilities).union(entry.capabilities))
                merged[entry.id] = StatsPrivacyAppEntry(
                    id: existing.id,
                    name: existing.name.isEmpty ? entry.name : existing.name,
                    bundleIdentifier: existing.bundleIdentifier ?? entry.bundleIdentifier,
                    bundlePath: existing.bundlePath ?? entry.bundlePath,
                    pid: existing.pid ?? entry.pid,
                    capabilities: unionCaps,
                    isRunning: existing.isRunning || entry.isRunning
                )
            } else {
                merged[entry.id] = entry
            }
        }

        let sortedApps = merged.values.sorted { lhs, rhs in
            let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            return order != .orderedSame ? order == .orderedAscending : lhs.id < rhs.id
        }

        return StatsPrivacyAccessSummary(
            cameraActive: hardware.cameraActive,
            microphoneActive: hardware.microphoneActive,
            currentProcessAccessibilityTrusted: currentAccessibilityTrusted,
            currentProcessInputMonitoringTrusted: currentInputMonitoringTrusted,
            observedApps: sortedApps
        )
    }

    /// Reads public, read-only permission status for the current process without prompting.
    public static func readCurrentProcessStatus() -> (accessibilityTrusted: Bool, inputMonitoringTrusted: Bool) {
        let axTrusted: Bool
        #if canImport(ApplicationServices)
        axTrusted = AXIsProcessTrusted()
        #else
        axTrusted = false
        #endif

        let inputTrusted: Bool
        #if canImport(CoreGraphics)
        inputTrusted = CGPreflightListenEventAccess()
        #else
        inputTrusted = false
        #endif

        return (axTrusted, inputTrusted)
    }
}
