import CoreGraphics
import Foundation
import IOKit

// MARK: - Pause Reasons & Accurate Elapsed-Time Clock

public enum TimeTrackPauseReason: String, Codable, Sendable, Hashable, CaseIterable {
    case systemSleep
    case screenSleep
    case screenLocked
    case sessionResigned
}

public enum TimeTrackTickDecision: Sendable, Equatable {
    case paused(Set<TimeTrackPauseReason>)
    case idle(Double)
    case anchored
    case record(startedAt: Date, durationSeconds: Int)
}

/// Pure elapsed-time state machine that measures real monotonic elapsed time,
/// ignores sleep/lock/fast-user-switch/idle periods, and resists timer stalls or wall-clock jumps.
public struct TimeTrackActivityClockState: Sendable, Equatable {
    public var pauseReasons: Set<TimeTrackPauseReason>
    public var lastMonotonicSeconds: Double?
    public var lastWallDate: Date?
    public var accumulatedFraction: Double
    public var idleCutoffSeconds: Double
    public var maxTickCreditSeconds: Double
    public var isIdle: Bool
    public private(set) var lastIdleRollbackCutoff: Date?

    public init(
        pauseReasons: Set<TimeTrackPauseReason> = [],
        lastMonotonicSeconds: Double? = nil,
        lastWallDate: Date? = nil,
        accumulatedFraction: Double = 0,
        idleCutoffSeconds: Double = 120.0,
        maxTickCreditSeconds: Double = 30.0,
        isIdle: Bool = false,
        lastIdleRollbackCutoff: Date? = nil
    ) {
        self.pauseReasons = pauseReasons
        self.lastMonotonicSeconds = lastMonotonicSeconds
        self.lastWallDate = lastWallDate
        self.accumulatedFraction = accumulatedFraction
        self.idleCutoffSeconds = max(10.0, idleCutoffSeconds)
        self.maxTickCreditSeconds = max(5.0, maxTickCreditSeconds)
        self.isIdle = isIdle
        self.lastIdleRollbackCutoff = lastIdleRollbackCutoff
    }

    public var isPaused: Bool { !pauseReasons.isEmpty }

    public mutating func pause(reason: TimeTrackPauseReason) {
        pauseReasons.insert(reason)
        resetAnchor()
    }

    public mutating func resume(reason: TimeTrackPauseReason) {
        pauseReasons.remove(reason)
        resetAnchor()
    }

    public mutating func resetAnchor() {
        lastMonotonicSeconds = nil
        lastWallDate = nil
        accumulatedFraction = 0
    }

    public mutating func processTick(
        now: Date,
        monotonicSeconds: Double,
        idleSeconds: Double
    ) -> TimeTrackTickDecision {
        if !pauseReasons.isEmpty {
            isIdle = false
            lastIdleRollbackCutoff = nil
            resetAnchor()
            return .paused(pauseReasons)
        }

        if !idleSeconds.isFinite || idleSeconds >= idleCutoffSeconds {
            if !isIdle, idleSeconds.isFinite {
                // On the exact transition from active -> idle, compute the last-input timestamp
                // so the broker can trim the trailing pre-idle window (up to idleCutoffSeconds)
                // that was speculatively credited before the idle threshold elapsed.
                let clampedIdle = min(max(0, idleSeconds), idleCutoffSeconds + maxTickCreditSeconds)
                lastIdleRollbackCutoff = now.addingTimeInterval(-clampedIdle)
            } else {
                lastIdleRollbackCutoff = nil
            }
            isIdle = true
            resetAnchor()
            return .idle(idleSeconds)
        }

        isIdle = false
        lastIdleRollbackCutoff = nil

        guard let prevMono = lastMonotonicSeconds, let prevWall = lastWallDate else {
            lastMonotonicSeconds = monotonicSeconds
            lastWallDate = now
            accumulatedFraction = 0
            return .anchored
        }

        let monoDelta = monotonicSeconds - prevMono
        let wallDelta = now.timeIntervalSince(prevWall)

        // Monotonic clock went backwards (should not happen) or duplicate rapid tick
        if monoDelta <= 0 {
            lastMonotonicSeconds = monotonicSeconds
            lastWallDate = now
            return .anchored
        }

        // Ignore very short duplicate ticks (< 0.5s) without losing the anchor
        if monoDelta < 0.5 {
            return .anchored
        }

        // If monotonic gap exceeds idle cutoff (e.g., process was frozen or missed a wake event),
        // do not attribute the unseen gap to active work.
        if monoDelta >= idleCutoffSeconds {
            lastMonotonicSeconds = monotonicSeconds
            lastWallDate = now
            accumulatedFraction = 0
            return .anchored
        }

        // Advance anchors now
        lastMonotonicSeconds = monotonicSeconds
        lastWallDate = now

        // Use monotonic delta (immune to NTP / manual wall-clock jumps), clamped to maxTickCreditSeconds
        let rawDelta = min(monoDelta, maxTickCreditSeconds)
        // If user has been idle for part of this interval, never credit more than time since last input?
        // Only subtract if idleSeconds is clearly smaller than idleCutoff; normal typing/mouse has small idleSeconds.
        let total = rawDelta + accumulatedFraction
        let wholeSeconds = Int(floor(total))
        accumulatedFraction = total - Double(wholeSeconds)

        guard wholeSeconds > 0 else {
            return .anchored
        }

        // If wall clock jumped backwards, anchor the recorded session at `now - wholeSeconds`
        // so timestamps stay consistent with the current wall clock.
        let effectiveStart: Date
        if wallDelta < 0 || abs(wallDelta - monoDelta) > 5.0 {
            effectiveStart = now.addingTimeInterval(-Double(wholeSeconds))
        } else {
            effectiveStart = now.addingTimeInterval(-Double(wholeSeconds))
        }

        return .record(startedAt: effectiveStart, durationSeconds: wholeSeconds)
    }
}

// MARK: - System Idle Detection (IOHIDSystem + Real CGEventTypes Fallback)

public enum TimeTrackSystemIdle {
    private static let realInputEvents: [CGEventType] = [
        .keyDown,
        .keyUp,
        .flagsChanged,
        .mouseMoved,
        .leftMouseDown,
        .leftMouseUp,
        .rightMouseDown,
        .rightMouseUp,
        .otherMouseDown,
        .otherMouseUp,
        .leftMouseDragged,
        .rightMouseDragged,
        .otherMouseDragged,
        .scrollWheel
    ]

    /// Returns seconds since the last real keyboard/mouse/scroll/HID input event.
    /// Uses IOHIDSystem `HIDIdleTime` first, falling back to the minimum across real CGEventTypes
    /// (never `CGEventType.null`).
    public static func currentIdleSeconds() -> Double {
        if let hidSeconds = ioHIDIdleSeconds(), hidSeconds.isFinite, hidSeconds >= 0 {
            return hidSeconds
        }
        return cgEventsMinIdleSeconds()
    }

    public static func ioHIDIdleSeconds() -> Double? {
        let matching = IOServiceMatching("IOHIDSystem")
        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        let entry = IOIteratorNext(iterator)
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }

        guard let prop = IORegistryEntryCreateCFProperty(
            entry,
            "HIDIdleTime" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }

        if let num = prop as? NSNumber {
            return num.doubleValue / 1_000_000_000.0
        }
        if let data = prop as? Data, data.count >= MemoryLayout<UInt64>.size {
            let nanos = data.withUnsafeBytes { $0.load(as: UInt64.self) }
            return Double(nanos) / 1_000_000_000.0
        }
        return nil
    }

    public static func cgEventsMinIdleSeconds() -> Double {
        var best = Double.greatestFiniteMagnitude
        for eventType in realInputEvents {
            let secs = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: eventType)
            if secs.isFinite && secs >= 0 && secs < best {
                best = secs
            }
        }
        return best.isFinite ? best : 0
    }
}

// MARK: - Rule Matching & Classification Engine

public enum RuleMatchField: String, Codable, Sendable, CaseIterable, Identifiable {
    case bundleID
    case appName

    public var id: String { rawValue }
}

public enum RuleMatchMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case prefix
    case exact
    case word
    case contains

    public var id: String { rawValue }
}

public struct RuleReapplyChange: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let appName: String
    public let bundleID: String
    public let oldCategory: ActivityCategory
    public let oldProjectTag: String
    public let newCategory: ActivityCategory
    public let newProjectTag: String
    public let durationSeconds: Int

    public init(
        id: UUID,
        appName: String,
        bundleID: String,
        oldCategory: ActivityCategory,
        oldProjectTag: String,
        newCategory: ActivityCategory,
        newProjectTag: String,
        durationSeconds: Int
    ) {
        self.id = id
        self.appName = appName
        self.bundleID = bundleID
        self.oldCategory = oldCategory
        self.oldProjectTag = oldProjectTag
        self.newCategory = newCategory
        self.newProjectTag = newProjectTag
        self.durationSeconds = durationSeconds
    }
}

public struct RuleReapplyPreview: Sendable, Equatable {
    public let affectedCount: Int
    public let affectedSeconds: Int
    public let changes: [RuleReapplyChange]

    public init(affectedCount: Int, affectedSeconds: Int, changes: [RuleReapplyChange]) {
        self.affectedCount = affectedCount
        self.affectedSeconds = affectedSeconds
        self.changes = changes
    }
}

public enum TimeTrackRuleEngine {
    /// Exact known bundle IDs for safe fallback classification (no false-positive substrings).
    private static let knownBundleFallbacks: [String: (ActivityCategory, String)] = [
        "com.apple.dt.xcode": (.coding, "macOS 개발"),
        "com.microsoft.vscode": (.coding, "코드"),
        "com.microsoft.vscodeinsiders": (.coding, "코드"),
        "com.todesktop.230313mzl4w4u92": (.coding, "Cursor"),
        "com.apple.terminal": (.coding, "터미널"),
        "com.googlecode.iterm2": (.coding, "터미널"),
        "com.mitchellh.ghostty": (.coding, "터미널"),
        "dev.warp.warp-stable": (.coding, "터미널"),
        "net.kovidgoyal.kitty": (.coding, "터미널"),
        "dev.zed.zed": (.coding, "개발"),
        "com.jetbrains.intellij": (.coding, "개발"),
        "com.jetbrains.pycharm": (.coding, "개발"),
        "com.jetbrains.webstorm": (.coding, "개발"),
        "com.github.githubclient": (.coding, "개발"),
        "com.figma.desktop": (.design, "UI 디자인"),
        "com.bohemiancoding.sketch3": (.design, "디자인"),
        "com.adobe.photoshop": (.design, "디자인"),
        "com.adobe.illustrator": (.design, "디자인"),
        "com.apple.notes": (.writing, "문서"),
        "md.obsidian": (.writing, "지식 베이스"),
        "notion.id": (.writing, "문서"),
        "com.apple.pages": (.writing, "문서"),
        "com.tinyspeck.slackmacgap": (.communication, "팀 협업"),
        "us.zoom.xos": (.communication, "회의"),
        "com.apple.mail": (.communication, "협업"),
        "com.hnc.discord": (.communication, "협업"),
        "com.microsoft.teams2": (.communication, "협업"),
        "com.apple.safari": (.browsing, "웹"),
        "com.google.chrome": (.browsing, "웹"),
        "company.thebrowser.browser": (.browsing, "웹"),
        "org.mozilla.firefox": (.browsing, "웹"),
        "com.brave.browser": (.browsing, "웹"),
        "com.operasoftware.opera": (.browsing, "웹")
    ]

    /// Tokenize a string into lowercase words (splitting on non-alphanumerics and camelCase boundaries).
    public static func tokenizeWords(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        let chars = Array(text)
        for idx in chars.indices {
            let ch = chars[idx]
            if ch.isLetter || ch.isNumber {
                if !current.isEmpty,
                   ch.isUppercase,
                   let prev = chars[safe: idx - 1],
                   prev.isLowercase {
                    tokens.append(current.lowercased())
                    current = String(ch)
                } else {
                    current.append(ch)
                }
            } else if !current.isEmpty {
                tokens.append(current.lowercased())
                current = ""
            }
        }
        if !current.isEmpty {
            tokens.append(current.lowercased())
        }
        return tokens
    }

    public static func matches(rule: AppCategoryRule, bundleID: String, appName: String) -> Bool {
        guard rule.isEnabled else { return false }
        let rawPattern = rule.effectivePattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPattern.isEmpty else { return false }
        let pattern = rawPattern.lowercased()

        let target: String
        switch rule.matchField {
        case .bundleID:
            target = bundleID.lowercased()
        case .appName:
            target = appName.lowercased()
        }
        guard !target.isEmpty else { return false }

        switch rule.matchMode {
        case .exact:
            return target == pattern
        case .prefix:
            if rule.matchField == .bundleID {
                if pattern.hasSuffix(".") {
                    return target.hasPrefix(pattern)
                }
                return target == pattern || target.hasPrefix(pattern + ".")
            }
            return target.hasPrefix(pattern)
        case .word:
            let targetWords = tokenizeWords(target)
            let patternWords = tokenizeWords(pattern)
            guard !patternWords.isEmpty, targetWords.count >= patternWords.count else { return false }
            if patternWords.count == 1 {
                return targetWords.contains(patternWords[0])
            }
            for start in 0...(targetWords.count - patternWords.count) {
                if Array(targetWords[start..<(start + patternWords.count)]) == patternWords {
                    return true
                }
            }
            return false
        case .contains:
            return target.contains(pattern)
        }
    }

    public static func classify(
        bundleID: String,
        appName: String,
        rules: [AppCategoryRule]
    ) -> (ActivityCategory, String) {
        for rule in rules {
            if matches(rule: rule, bundleID: bundleID, appName: appName) {
                return (rule.category, rule.projectTag)
            }
        }

        let lowerBundle = bundleID.lowercased()
        if let exact = knownBundleFallbacks[lowerBundle] {
            return exact
        }
        if lowerBundle.hasPrefix("com.jetbrains.") {
            return (.coding, "개발")
        }

        // Safe whole-word app name fallback (never matches "Barcode", "Digital Color Meter", "Archive Utility")
        let words = Set(tokenizeWords(appName))
        if !words.isDisjoint(with: ["xcode", "vscode", "cursor", "terminal", "iterm", "iterm2", "ghostty", "warp", "kitty", "zed", "intellij", "pycharm", "webstorm", "github"]) {
            return (.coding, "개발")
        }
        if !words.isDisjoint(with: ["figma", "sketch", "photoshop", "illustrator"]) {
            return (.design, "디자인")
        }
        if !words.isDisjoint(with: ["obsidian", "notion", "pages", "notes"]) {
            return (.writing, "문서")
        }
        if !words.isDisjoint(with: ["slack", "zoom", "discord", "teams", "mail"]) {
            return (.communication, "협업")
        }
        if !words.isDisjoint(with: ["safari", "chrome", "firefox", "brave", "opera"]) || appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "arc" {
            return (.browsing, "웹")
        }

        return (.other, "일반")
    }

    public static func previewReapply(
        sessions: [ActivitySession],
        rules: [AppCategoryRule],
        includeManual: Bool = false
    ) -> RuleReapplyPreview {
        var changes: [RuleReapplyChange] = []
        var totalSeconds = 0
        for s in sessions {
            if s.isManual && !includeManual { continue }
            let (newCat, newTag) = classify(bundleID: s.bundleID, appName: s.appName, rules: rules)
            if newCat != s.category || newTag != s.projectTag {
                changes.append(
                    RuleReapplyChange(
                        id: s.id,
                        appName: s.appName,
                        bundleID: s.bundleID,
                        oldCategory: s.category,
                        oldProjectTag: s.projectTag,
                        newCategory: newCat,
                        newProjectTag: newTag,
                        durationSeconds: s.durationSeconds
                    )
                )
                totalSeconds += s.durationSeconds
            }
        }
        return RuleReapplyPreview(affectedCount: changes.count, affectedSeconds: totalSeconds, changes: changes)
    }

    public static func applyRules(
        to sessions: [ActivitySession],
        rules: [AppCategoryRule],
        includeManual: Bool = false
    ) -> (updated: [ActivitySession], changedCount: Int) {
        var result = sessions
        var changed = 0
        for idx in result.indices {
            if result[idx].isManual && !includeManual { continue }
            let (newCat, newTag) = classify(bundleID: result[idx].bundleID, appName: result[idx].appName, rules: rules)
            if newCat != result[idx].category || newTag != result[idx].projectTag {
                result[idx].category = newCat
                result[idx].projectTag = newTag
                changed += 1
            }
        }
        return (result, changed)
    }
}

// MARK: - Period, Timezone & DST-Safe Aggregator

public enum TimeTrackPeriod: Sendable, Equatable {
    case all
    case day(Date)
    case week(Date)
    case range(start: Date, end: Date)

    public func dateInterval(calendar: Calendar) -> DateInterval? {
        switch self {
        case .all:
            return nil
        case .day(let date):
            return calendar.dateInterval(of: .day, for: date)
        case .week(let date):
            return calendar.dateInterval(of: .weekOfYear, for: date)
        case .range(let start, let end):
            guard end > start else { return DateInterval(start: start, duration: 0) }
            return DateInterval(start: start, end: end)
        }
    }
}

public struct AppUsageSummary: Identifiable, Sendable, Equatable {
    public var id: String { bundleID }
    public let bundleID: String
    public let appName: String
    public let category: ActivityCategory
    public let seconds: Int

    public init(bundleID: String, appName: String, category: ActivityCategory, seconds: Int) {
        self.bundleID = bundleID
        self.appName = appName
        self.category = category
        self.seconds = seconds
    }
}

public struct ProjectUsageSummary: Identifiable, Sendable, Equatable {
    public var id: String { projectTag }
    public let projectTag: String
    public let seconds: Int

    public init(projectTag: String, seconds: Int) {
        self.projectTag = projectTag
        self.seconds = seconds
    }
}

public struct DayUsageSummary: Identifiable, Sendable, Equatable {
    public var id: String { dayKey }
    public let dayKey: String
    public let date: Date
    public let totalSeconds: Int
    public let deepWorkSeconds: Int

    public init(dayKey: String, date: Date, totalSeconds: Int, deepWorkSeconds: Int) {
        self.dayKey = dayKey
        self.date = date
        self.totalSeconds = totalSeconds
        self.deepWorkSeconds = deepWorkSeconds
    }
}

public enum TimeTrackAggregator {
    public static func summarize(
        sessions: [ActivitySession],
        period: TimeTrackPeriod = .all,
        calendar: Calendar = .current
    ) -> DailyProductivitySummary {
        let clipInterval = period.dateInterval(calendar: calendar)

        var total = 0
        var deep = 0
        var weighted = 0.0
        var hourly = [Int](repeating: 0, count: 24)
        var byCat: [ActivityCategory: Int] = [:]
        var byBundle: [String: (appName: String, category: ActivityCategory, seconds: Int)] = [:]
        var byProject: [String: Int] = [:]
        var byDay: [String: (date: Date, total: Int, deep: Int)] = [:]

        // Pre-populate days for .week or .day so charts always have every day in order
        if case .week(let anchor) = period, let weekInterval = calendar.dateInterval(of: .weekOfYear, for: anchor) {
            var cursor = weekInterval.start
            while cursor < weekInterval.end {
                let key = TimeTrackRetentionStore.dayKey(for: cursor, calendar: calendar)
                byDay[key] = (date: cursor, total: 0, deep: 0)
                guard let nextDay = calendar.dateInterval(of: .day, for: cursor)?.end, nextDay > cursor else { break }
                cursor = nextDay
            }
        } else if case .day(let anchor) = period, let dayInterval = calendar.dateInterval(of: .day, for: anchor) {
            let key = TimeTrackRetentionStore.dayKey(for: dayInterval.start, calendar: calendar)
            byDay[key] = (date: dayInterval.start, total: 0, deep: 0)
        }

        for session in sessions {
            guard session.durationSeconds > 0 else { continue }
            let rawStart = session.startedAt
            let rawEnd = rawStart.addingTimeInterval(Double(session.durationSeconds))

            let clippedStart: Date
            let clippedEnd: Date
            if let clip = clipInterval {
                clippedStart = max(rawStart, clip.start)
                clippedEnd = min(rawEnd, clip.end)
                guard clippedEnd > clippedStart else { continue }
            } else {
                clippedStart = rawStart
                clippedEnd = rawEnd
            }

            let clippedSeconds = Int(clippedEnd.timeIntervalSince(clippedStart).rounded())
            guard clippedSeconds > 0 else { continue }

            total += clippedSeconds
            let isDeep = session.category == .coding || session.category == .design || session.category == .writing
            if isDeep {
                deep += clippedSeconds
            }
            weighted += Double(clippedSeconds) * session.category.productivityWeight
            byCat[session.category, default: 0] += clippedSeconds

            let bundleKey = session.bundleID.isEmpty ? "unknown.\(session.appName)" : session.bundleID
            let prevApp = byBundle[bundleKey] ?? (session.appName, session.category, 0)
            byBundle[bundleKey] = (session.appName, session.category, prevApp.seconds + clippedSeconds)

            byProject[session.projectTag, default: 0] += clippedSeconds

            // Split across actual calendar hour boundaries (handles midnight + DST spring-forward/fall-back)
            var cursor = clippedStart
            var remaining = clippedSeconds
            while cursor < clippedEnd && remaining > 0 {
                let hourInterval = calendar.dateInterval(of: .hour, for: cursor)
                let nextBoundary = hourInterval?.end ?? cursor.addingTimeInterval(3600)
                let segEnd = min(clippedEnd, nextBoundary)
                let segRaw = segEnd.timeIntervalSince(cursor)
                let segSeconds = min(remaining, max(1, Int(segRaw.rounded())))

                let hr = calendar.component(.hour, from: cursor)
                if hr >= 0 && hr < 24 {
                    hourly[hr] += segSeconds
                }

                let dayStart = calendar.startOfDay(for: cursor)
                let dayKey = TimeTrackRetentionStore.dayKey(for: dayStart, calendar: calendar)
                let prevDay = byDay[dayKey] ?? (date: dayStart, total: 0, deep: 0)
                byDay[dayKey] = (
                    date: prevDay.date,
                    total: prevDay.total + segSeconds,
                    deep: prevDay.deep + (isDeep ? segSeconds : 0)
                )

                remaining -= segSeconds
                if segEnd <= cursor {
                    break
                }
                cursor = segEnd
            }
        }

        let score = total > 0 ? max(0, min(100, Int(((weighted / Double(total)) * 100.0).rounded()))) : 0
        let catList = byCat.map { ($0.key, $0.value) }.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return $0.0.rawValue < $1.0.rawValue
        }
        let appEntries = byBundle.map { key, value in
            AppUsageSummary(bundleID: key, appName: value.appName, category: value.category, seconds: value.seconds)
        }.sorted {
            if $0.seconds != $1.seconds { return $0.seconds > $1.seconds }
            return $0.bundleID < $1.bundleID
        }
        let legacyTopApps = appEntries.map { ($0.appName, $0.category, $0.seconds) }
        let projectTotals = byProject.map { ProjectUsageSummary(projectTag: $0.key, seconds: $0.value) }.sorted {
            if $0.seconds != $1.seconds { return $0.seconds > $1.seconds }
            return $0.projectTag < $1.projectTag
        }
        let dailyBreakdown = byDay.map { key, val in
            DayUsageSummary(dayKey: key, date: val.date, totalSeconds: val.total, deepWorkSeconds: val.deep)
        }.sorted { $0.dayKey < $1.dayKey }

        return DailyProductivitySummary(
            totalActiveSeconds: total,
            deepWorkSeconds: deep,
            focusScore: score,
            hourlySeconds: hourly,
            categoryTotals: catList,
            topApps: legacyTopApps,
            topAppEntries: appEntries,
            projectTotals: projectTotals,
            dailyBreakdown: dailyBreakdown
        )
    }

    public static func sessionsOverlapping(
        sessions: [ActivitySession],
        period: TimeTrackPeriod,
        projectTag: String? = nil,
        calendar: Calendar = .current
    ) -> [ActivitySession] {
        let clip = period.dateInterval(calendar: calendar)
        let trimmedProject = projectTag?.trimmingCharacters(in: .whitespacesAndNewlines)
        return sessions.filter { s in
            if let proj = trimmedProject, !proj.isEmpty, s.projectTag != proj {
                return false
            }
            guard let clip else { return true }
            let end = s.startedAt.addingTimeInterval(Double(max(0, s.durationSeconds)))
            return end > clip.start && s.startedAt < clip.end
        }
    }
}

// MARK: - Date-Bucketed Storage & Explicit Retention

public enum TimeTrackRetentionStore {
    public static let defaultRetentionDays: Int = 365

    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    public static func bucketByDay(
        _ sessions: [ActivitySession],
        calendar: Calendar = .current
    ) -> [String: [ActivitySession]] {
        var buckets: [String: [ActivitySession]] = [:]
        for s in sessions {
            let key = dayKey(for: s.startedAt, calendar: calendar)
            buckets[key, default: []].append(s)
        }
        return buckets
    }

    public static func flattenBuckets(_ buckets: [String: [ActivitySession]]) -> [ActivitySession] {
        buckets.values
            .flatMap { $0 }
            .sorted { lhs, rhs in
                if lhs.startedAt != rhs.startedAt { return lhs.startedAt < rhs.startedAt }
                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    /// Prunes sessions whose end date is strictly older than `retentionDays` days before `referenceDate`.
    /// Passing `retentionDays <= 0` keeps all sessions (unlimited).
    public static func prune(
        _ sessions: [ActivitySession],
        retentionDays: Int,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> (kept: [ActivitySession], prunedCount: Int) {
        guard retentionDays > 0 else {
            return (sessions, 0)
        }
        let todayStart = calendar.startOfDay(for: referenceDate)
        guard let cutoff = calendar.date(byAdding: .day, value: -retentionDays, to: todayStart) else {
            return (sessions, 0)
        }
        var kept: [ActivitySession] = []
        var pruned = 0
        for s in sessions {
            let end = s.startedAt.addingTimeInterval(Double(max(0, s.durationSeconds)))
            if end < cutoff {
                pruned += 1
            } else {
                kept.append(s)
            }
        }
        return (kept, pruned)
    }

    /// Trims automatically recorded activity that occurred strictly after `cutoff`
    /// (used when transitioning into idle so the trailing pre-idle wait window is not credited as active work).
    /// Manual sessions are never modified.
    public static func trimAutoSessionsAfter(
        _ sessions: [ActivitySession],
        cutoff: Date
    ) -> (kept: [ActivitySession], trimmedSeconds: Int) {
        var kept: [ActivitySession] = []
        var trimmedSeconds = 0
        kept.reserveCapacity(sessions.count)

        for var s in sessions {
            if s.isManual {
                kept.append(s)
                continue
            }
            let end = s.startedAt.addingTimeInterval(Double(max(0, s.durationSeconds)))
            if end <= cutoff {
                kept.append(s)
            } else if s.startedAt >= cutoff {
                trimmedSeconds += max(0, s.durationSeconds)
            } else {
                let remaining = max(0, Int(floor(cutoff.timeIntervalSince(s.startedAt))))
                let removed = max(0, s.durationSeconds - remaining)
                trimmedSeconds += removed
                if remaining > 0 {
                    s.durationSeconds = remaining
                    kept.append(s)
                }
            }
        }
        return (kept, trimmedSeconds)
    }
}

// MARK: - RFC 4180 + Formula-Injection-Safe CSV Exporter

public enum TimeTrackCSVExporter {
    private static let formulaPrefixes: Set<Character> = ["=", "+", "-", "@", "\t", "\r"]

    /// Prevents spreadsheet formula injection (CSV/Excel/Numbers/Google Sheets)
    /// by prefixing dangerous leading characters with a single quote.
    public static func sanitizeFormula(_ value: String) -> String {
        guard let first = value.first else { return value }
        if formulaPrefixes.contains(first) {
            return "'" + value
        }
        // Also guard leading spaces followed by formula trigger characters
        if let firstNonSpace = value.first(where: { $0 != " " }),
           formulaPrefixes.contains(firstNonSpace),
           first == " " {
            return "'" + value
        }
        return value
    }

    /// RFC 4180 quoting with formula-injection protection.
    public static func escapeField(_ value: String) -> String {
        let safe = sanitizeFormula(value)
        let needsQuoting = safe.contains(",") || safe.contains("\"") || safe.contains("\n") || safe.contains("\r")
        if needsQuoting {
            let doubled = safe.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(doubled)\""
        }
        return safe
    }

    public static func export(
        sessions: [ActivitySession],
        period: TimeTrackPeriod = .all,
        projectTag: String? = nil,
        calendar: Calendar = .current
    ) -> String {
        let filtered = TimeTrackAggregator.sessionsOverlapping(
            sessions: sessions,
            period: period,
            projectTag: projectTag,
            calendar: calendar
        )
        var lines = ["started_at,app_name,bundle_id,category,project,duration_seconds,source,note,browser_url,document_title"]
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        for s in filtered {
            let row = [
                iso.string(from: s.startedAt),
                escapeField(s.appName),
                escapeField(s.bundleID),
                escapeField(s.category.rawValue),
                escapeField(s.projectTag),
                String(s.durationSeconds),
                s.isManual ? "manual" : "auto",
                escapeField(s.note),
                escapeField(s.browserURL ?? ""),
                escapeField(s.documentTitle ?? "")
            ]
            lines.append(row.joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Menu Bar Focus Time Formatter

public enum TimeTrackMenuBarFormatter {
    /// Formats duration into a compact menu bar token (e.g. `0m`, `45m`, `1h 05m`, `2h`).
    public static func formatCompactDuration(seconds: Int) -> String {
        let totalMinutes = max(0, seconds) / 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            if minutes == 0 {
                return "\(hours)h"
            }
            return String(format: "%dh %02dm", hours, minutes)
        }
        return "\(minutes)m"
    }

    /// Returns the menu bar summary string, preserving focus-score output when `showFocusTime` is off.
    public static func summaryText(
        summary: DailyProductivitySummary,
        showFocusTime: Bool,
        scoreText: (Int) -> String,
        focusTimeText: (String) -> String
    ) -> String {
        if showFocusTime {
            let duration = formatCompactDuration(seconds: summary.deepWorkSeconds)
            return focusTimeText(duration)
        }
        return scoreText(summary.focusScore)
    }
}

// MARK: - Collection Helper

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
