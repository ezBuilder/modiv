import Foundation

// MARK: - Wellness Pure Logic Models (Testable, Zero AppKit/AV/IOKit Side Effects)

public enum WellnessBreakEventKind: String, Sendable, Equatable {
    case completed
    case skipped
    case snoozed
}

public struct WellnessDayStats: Codable, Sendable, Equatable, Identifiable {
    public let dateKey: String
    public var completed: Int
    public var skipped: Int
    public var snoozed: Int

    public var id: String { dateKey }

    public init(dateKey: String, completed: Int = 0, skipped: Int = 0, snoozed: Int = 0) {
        self.dateKey = dateKey
        self.completed = max(0, completed)
        self.skipped = max(0, skipped)
        self.snoozed = max(0, snoozed)
    }

    public var total: Int { completed + skipped + snoozed }
}

public enum WellnessDayHistory {
    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    public static func lastDayKeys(endingOn date: Date, count: Int = 7, calendar: Calendar = .current) -> [String] {
        let safeCount = max(1, count)
        let startOfDay = calendar.startOfDay(for: date)
        return (0..<safeCount).reversed().compactMap { offset in
            guard let d = calendar.date(byAdding: .day, value: -offset, to: startOfDay) else { return nil }
            return dayKey(for: d, calendar: calendar)
        }
    }

    public static func increment(
        _ kind: WellnessBreakEventKind,
        in history: inout [WellnessDayStats],
        on dateKey: String
    ) {
        if let idx = history.firstIndex(where: { $0.dateKey == dateKey }) {
            switch kind {
            case .completed: history[idx].completed += 1
            case .skipped: history[idx].skipped += 1
            case .snoozed: history[idx].snoozed += 1
            }
        } else {
            var entry = WellnessDayStats(dateKey: dateKey)
            switch kind {
            case .completed: entry.completed = 1
            case .skipped: entry.skipped = 1
            case .snoozed: entry.snoozed = 1
            }
            history.append(entry)
        }
    }

    public static func pruned(
        _ history: [WellnessDayStats],
        endingOn date: Date,
        keepDays: Int = 7,
        calendar: Calendar = .current
    ) -> [WellnessDayStats] {
        let validKeys = Set(lastDayKeys(endingOn: date, count: keepDays, calendar: calendar))
        var merged: [String: WellnessDayStats] = [:]
        for item in history where validKeys.contains(item.dateKey) {
            if var existing = merged[item.dateKey] {
                existing.completed += max(0, item.completed)
                existing.skipped += max(0, item.skipped)
                existing.snoozed += max(0, item.snoozed)
                merged[item.dateKey] = existing
            } else {
                merged[item.dateKey] = item
            }
        }
        return lastDayKeys(endingOn: date, count: keepDays, calendar: calendar).compactMap { merged[$0] }
    }

    /// Returns exact `count` days ordered oldest to newest, filling missing dates with zeros.
    public static func paddedSeries(
        from history: [WellnessDayStats],
        endingOn date: Date,
        count: Int = 7,
        calendar: Calendar = .current
    ) -> [WellnessDayStats] {
        let byKey = Dictionary(grouping: history, by: \.dateKey).mapValues { items in
            items.reduce(WellnessDayStats(dateKey: items[0].dateKey)) { acc, item in
                WellnessDayStats(
                    dateKey: acc.dateKey,
                    completed: acc.completed + max(0, item.completed),
                    skipped: acc.skipped + max(0, item.skipped),
                    snoozed: acc.snoozed + max(0, item.snoozed)
                )
            }
        }
        return lastDayKeys(endingOn: date, count: count, calendar: calendar).map { key in
            byKey[key] ?? WellnessDayStats(dateKey: key)
        }
    }
}

public enum WellnessDeferReason: String, Codable, Sendable, Equatable {
    case none
    case cameraInUse
    case displaySleepPrevented
    case cameraAndDisplaySleep

    public var isDeferred: Bool { self != .none }

    public var localizationKey: String {
        switch self {
        case .none: return "wellness.defer.none"
        case .cameraInUse: return "wellness.defer.camera"
        case .displaySleepPrevented: return "wellness.defer.video"
        case .cameraAndDisplaySleep: return "wellness.defer.both"
        }
    }
}

public enum WellnessDeferralEvaluator {
    public static func evaluate(
        enabled: Bool,
        cameraInUse: Bool,
        displaySleepPrevented: Bool
    ) -> WellnessDeferReason {
        guard enabled else { return .none }
        switch (cameraInUse, displaySleepPrevented) {
        case (true, true): return .cameraAndDisplaySleep
        case (true, false): return .cameraInUse
        case (false, true): return .displaySleepPrevented
        case (false, false): return .none
        }
    }
}

public enum WellnessIdlePolicy {
    /// Returns true once the user has been idle past both the pause threshold and a full break duration,
    /// meaning they are considered rested and the work timer should reset to 0.
    public static func shouldResetWorkAfterIdle(
        idleSeconds: Double,
        idlePauseThresholdSeconds: Int,
        breakDurationSeconds: Int
    ) -> Bool {
        let resetThreshold = Double(max(0, idlePauseThresholdSeconds) + max(0, breakDurationSeconds))
        return idleSeconds >= resetThreshold
    }
}

public struct WellnessMonotonicClock: Sendable, Equatable {
    public struct SampleResult: Sendable, Equatable {
        public let workDeltaSeconds: Int
        public let sleepGapSeconds: TimeInterval
        public let didWakeFromSleep: Bool

        public init(workDeltaSeconds: Int, sleepGapSeconds: TimeInterval, didWakeFromSleep: Bool) {
            self.workDeltaSeconds = workDeltaSeconds
            self.sleepGapSeconds = sleepGapSeconds
            self.didWakeFromSleep = didWakeFromSleep
        }
    }

    private var lastUptime: TimeInterval?
    private var lastWallDate: Date?
    private var fractionalAccumulator: TimeInterval = 0

    public init(lastUptime: TimeInterval? = nil, lastWallDate: Date? = nil) {
        self.lastUptime = lastUptime
        self.lastWallDate = lastWallDate
    }

    public mutating func reset(uptime: TimeInterval? = nil, wallDate: Date? = nil) {
        lastUptime = uptime
        lastWallDate = wallDate
        fractionalAccumulator = 0
    }

    /// Computes elapsed awake (monotonic) seconds while excluding system sleep time.
    /// `uptime` should come from `ProcessInfo.processInfo.systemUptime` (pauses during sleep on macOS).
    public mutating func sample(
        uptime: TimeInterval,
        wallDate: Date,
        sleepGapThreshold: TimeInterval = 5.0
    ) -> SampleResult {
        guard let prevUptime = lastUptime, let prevWall = lastWallDate else {
            lastUptime = uptime
            lastWallDate = wallDate
            fractionalAccumulator = 0
            return SampleResult(workDeltaSeconds: 0, sleepGapSeconds: 0, didWakeFromSleep: false)
        }

        // Guard against clock jumps backwards or rebooted uptime counters.
        let uptimeDelta = uptime - prevUptime
        let wallDelta = wallDate.timeIntervalSince(prevWall)
        lastUptime = uptime
        lastWallDate = wallDate

        guard uptimeDelta >= 0, wallDelta >= 0 else {
            fractionalAccumulator = 0
            return SampleResult(workDeltaSeconds: 0, sleepGapSeconds: 0, didWakeFromSleep: false)
        }

        let sleepGap = max(0, wallDelta - uptimeDelta)
        let didWake = sleepGap >= max(1.0, sleepGapThreshold)

        // Accumulate only awake monotonic time so sleep time is excluded from work time.
        fractionalAccumulator += uptimeDelta
        let whole = Int(fractionalAccumulator.rounded(.down))
        fractionalAccumulator -= TimeInterval(whole)

        return SampleResult(
            workDeltaSeconds: max(0, whole),
            sleepGapSeconds: sleepGap,
            didWakeFromSleep: didWake
        )
    }
}

public enum WellnessKeySoundPolicy {
    public struct CacheKey: Hashable, Sendable {
        public let profileRaw: String
        public let isKeyDown: Bool
        public let volumePercent: Int

        public init(profileRaw: String, isKeyDown: Bool, volume: Double) {
            self.profileRaw = profileRaw
            self.isKeyDown = isKeyDown
            let clamped = max(0.0, min(1.0, volume))
            self.volumePercent = Int((clamped * 100.0).rounded())
        }
    }

    public static let minDispatchIntervalSeconds: TimeInterval = 0.008

    public static func shouldPlayKeyEvent(
        enabled: Bool,
        isAutoRepeat: Bool,
        isSecureInput: Bool,
        muteInSecureInput: Bool
    ) -> Bool {
        guard enabled else { return false }
        if isAutoRepeat { return false }
        if muteInSecureInput && isSecureInput { return false }
        return true
    }

    public static func roundRobinNextIndex(current: Int, poolSize: Int) -> Int {
        guard poolSize > 0 else { return 0 }
        return (current + 1) % poolSize
    }
}

public struct WellnessTickOutcome: Sendable, Equatable {
    public let phase: EyeBreakPhase
    public let shouldPersist: Bool
    public let didCompleteBreak: Bool
    public let didRollOverDay: Bool
    public let didResetForIdleOrSleep: Bool
    public let deferReason: WellnessDeferReason

    public init(
        phase: EyeBreakPhase,
        shouldPersist: Bool,
        didCompleteBreak: Bool,
        didRollOverDay: Bool,
        didResetForIdleOrSleep: Bool,
        deferReason: WellnessDeferReason
    ) {
        self.phase = phase
        self.shouldPersist = shouldPersist
        self.didCompleteBreak = didCompleteBreak
        self.didRollOverDay = didRollOverDay
        self.didResetForIdleOrSleep = didResetForIdleOrSleep
        self.deferReason = deferReason
    }
}

// MARK: - Cursor Countdown Policy (Pure Logic)

public enum WellnessCursorCountdownPolicy {
    public static let defaultPanelSize = CGSize(width: 76, height: 28)
    public static let defaultCursorOffset = CGPoint(x: 16, y: -28)
    public static let edgePadding: CGFloat = 8

    public static func shouldShow(
        enabled: Bool,
        phase: EyeBreakPhase,
        remainingPreviewSeconds: Int
    ) -> Bool {
        enabled && phase == .breakPreview && remainingPreviewSeconds > 0
    }

    public static func panelOrigin(
        mouseLocation: CGPoint,
        panelSize: CGSize = defaultPanelSize,
        offset: CGPoint = defaultCursorOffset,
        visibleFrame: CGRect,
        padding: CGFloat = edgePadding
    ) -> CGPoint {
        let minX = visibleFrame.minX + padding
        let maxX = max(minX, visibleFrame.maxX - panelSize.width - padding)
        let minY = visibleFrame.minY + padding
        let maxY = max(minY, visibleFrame.maxY - panelSize.height - padding)

        var x = mouseLocation.x + offset.x
        if x + panelSize.width + padding > visibleFrame.maxX {
            x = mouseLocation.x - panelSize.width - abs(offset.x)
        }

        var y = mouseLocation.y + offset.y
        if y - padding < visibleFrame.minY {
            y = mouseLocation.y + abs(offset.y)
        }

        return CGPoint(
            x: max(minX, min(maxX, x)),
            y: max(minY, min(maxY, y))
        )
    }
}

// MARK: - Shortcuts Execution Policy (Safe Process + Arguments, Zero Shell Interpolation)

public enum WellnessShortcutEvent: String, Sendable, Equatable {
    case breakStart
    case breakEnd
}

public struct WellnessShortcutLaunchPlan: Sendable, Equatable {
    public let executablePath: String
    public let arguments: [String]
    public let shortcutName: String

    public init(executablePath: String, arguments: [String], shortcutName: String) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.shortcutName = shortcutName
    }
}

public enum WellnessShortcutPolicy {
    public static let executablePath = "/usr/bin/shortcuts"
    public static let maxNameLength = 128

    /// Trims whitespace and rejects empty, overlong, control-character, or flag-like names.
    /// Spaces and Unicode are allowed because the name is passed as a single Process argument.
    public static func sanitizeName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxNameLength else { return nil }
        guard !trimmed.hasPrefix("-") else { return nil }
        if trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return nil
        }
        return trimmed
    }

    public static func buildLaunchPlan(shortcutName: String) -> WellnessShortcutLaunchPlan? {
        guard let safeName = sanitizeName(shortcutName) else { return nil }
        return WellnessShortcutLaunchPlan(
            executablePath: executablePath,
            arguments: ["run", safeName],
            shortcutName: safeName
        )
    }

    public static func resolveShortcutName(
        for event: WellnessShortcutEvent,
        breakStartName: String,
        breakEndName: String
    ) -> String? {
        switch event {
        case .breakStart: return sanitizeName(breakStartName)
        case .breakEnd: return sanitizeName(breakEndName)
        }
    }

    public static func parseShortcutListOutput(_ output: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for line in output.components(separatedBy: .newlines) {
            guard let name = sanitizeName(line) else { continue }
            if seen.insert(name).inserted {
                result.append(name)
            }
        }
        return result
    }
}

public enum WellnessShortcutTransition {
    public static func events(
        wasInBreak: Bool,
        isInBreak: Bool,
        didCompleteBreak: Bool
    ) -> [WellnessShortcutEvent] {
        if !wasInBreak && isInBreak {
            return [.breakStart]
        }
        if wasInBreak && (!isInBreak || didCompleteBreak) {
            return [.breakEnd]
        }
        if !wasInBreak && didCompleteBreak {
            return [.breakEnd]
        }
        return []
    }
}

public enum WellnessShortcutRunner {
    public typealias Executor = @Sendable (WellnessShortcutLaunchPlan) -> Void

    public static func defaultExecute(plan: WellnessShortcutLaunchPlan) {
        guard FileManager.default.isExecutableFile(atPath: plan.executablePath) else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: plan.executablePath)
        process.arguments = plan.arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            // Non-fatal: shortcut execution must never disrupt break timers or UI.
        }
    }

    public static func listInstalledShortcuts() -> [String] {
        let path = WellnessShortcutPolicy.executablePath
        guard FileManager.default.isExecutableFile(atPath: path) else { return [] }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["list"]
        let pipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let output = String(data: data, encoding: .utf8) else {
                return []
            }
            return WellnessShortcutPolicy.parseShortcutListOutput(output)
        } catch {
            return []
        }
    }
}

public enum WellnessSystemDeferralProbe {
    public typealias Provider = @Sendable () -> (cameraInUse: Bool, displaySleepPrevented: Bool)
}
