import AppKit
import CoreGraphics
import Foundation

// MARK: - Automatic Time Tracker & Focus Analytics Models (Timing + ActivityWatch Replacement)

public enum ActivityCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case coding
    case design
    case writing
    case communication
    case browsing
    case other

    public var id: String { rawValue }

    public var titleKo: String {
        switch self {
        case .coding: return "개발 · 엔지니어링"
        case .design: return "디자인 · 크리에이티브"
        case .writing: return "문서 · 기획"
        case .communication: return "커뮤니케이션 · 회의"
        case .browsing: return "웹 리서치"
        case .other: return "기타"
        }
    }

    public var productivityWeight: Double {
        switch self {
        case .coding, .design, .writing: return 1.0
        case .communication: return 0.65
        case .browsing: return 0.50
        case .other: return 0.40
        }
    }
}

public struct ActivitySession: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var bundleID: String
    public var appName: String
    public var category: ActivityCategory
    public var projectTag: String
    public var startedAt: Date
    public var durationSeconds: Int
    public var isManual: Bool
    public var note: String
    public var browserURL: String?
    public var documentTitle: String?
    public var calendarEventID: String?

    public init(
        id: UUID = UUID(),
        bundleID: String,
        appName: String,
        category: ActivityCategory,
        projectTag: String = "일반",
        startedAt: Date = Date(),
        durationSeconds: Int,
        isManual: Bool = false,
        note: String = "",
        browserURL: String? = nil,
        documentTitle: String? = nil,
        calendarEventID: String? = nil
    ) {
        self.id = id
        self.bundleID = bundleID
        self.appName = appName
        self.category = category
        self.projectTag = projectTag
        self.startedAt = startedAt
        self.durationSeconds = durationSeconds
        self.isManual = isManual
        self.note = note
        self.browserURL = browserURL
        self.documentTitle = documentTitle
        self.calendarEventID = calendarEventID
    }

    private enum CodingKeys: String, CodingKey {
        case id, bundleID, appName, category, projectTag, startedAt, durationSeconds, isManual, note, browserURL, documentTitle, calendarEventID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.bundleID = try c.decode(String.self, forKey: .bundleID)
        self.appName = try c.decode(String.self, forKey: .appName)
        self.category = try c.decode(ActivityCategory.self, forKey: .category)
        self.projectTag = try c.decodeIfPresent(String.self, forKey: .projectTag) ?? "일반"
        self.startedAt = try c.decode(Date.self, forKey: .startedAt)
        self.durationSeconds = try c.decode(Int.self, forKey: .durationSeconds)
        self.isManual = try c.decodeIfPresent(Bool.self, forKey: .isManual) ?? false
        self.note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        self.browserURL = try c.decodeIfPresent(String.self, forKey: .browserURL)
        self.documentTitle = try c.decodeIfPresent(String.self, forKey: .documentTitle)
        self.calendarEventID = try c.decodeIfPresent(String.self, forKey: .calendarEventID)
    }
}

public struct AppCategoryRule: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var bundlePrefix: String
    public var matchField: RuleMatchField
    public var matchMode: RuleMatchMode
    public var pattern: String?
    public var category: ActivityCategory
    public var projectTag: String
    public var isEnabled: Bool

    public var effectivePattern: String {
        if let p = pattern, !p.isEmpty { return p }
        return bundlePrefix
    }

    public init(
        id: UUID = UUID(),
        bundlePrefix: String,
        category: ActivityCategory,
        projectTag: String = "기본",
        matchField: RuleMatchField = .bundleID,
        matchMode: RuleMatchMode = .prefix,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.bundlePrefix = bundlePrefix
        self.matchField = matchField
        self.matchMode = matchMode
        self.pattern = bundlePrefix
        self.category = category
        self.projectTag = projectTag
        self.isEnabled = isEnabled
    }

    public init(
        id: UUID = UUID(),
        matchField: RuleMatchField,
        matchMode: RuleMatchMode,
        pattern: String,
        category: ActivityCategory,
        projectTag: String = "기본",
        isEnabled: Bool = true
    ) {
        self.id = id
        self.bundlePrefix = pattern
        self.matchField = matchField
        self.matchMode = matchMode
        self.pattern = pattern
        self.category = category
        self.projectTag = projectTag
        self.isEnabled = isEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, bundlePrefix, matchField, matchMode, pattern, category, projectTag, isEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let bp = try c.decodeIfPresent(String.self, forKey: .bundlePrefix) ?? ""
        let pat = try c.decodeIfPresent(String.self, forKey: .pattern)
        self.bundlePrefix = bp.isEmpty ? (pat ?? "") : bp
        self.pattern = pat ?? bp
        self.matchField = try c.decodeIfPresent(RuleMatchField.self, forKey: .matchField) ?? .bundleID
        self.matchMode = try c.decodeIfPresent(RuleMatchMode.self, forKey: .matchMode) ?? .prefix
        self.category = try c.decode(ActivityCategory.self, forKey: .category)
        self.projectTag = try c.decodeIfPresent(String.self, forKey: .projectTag) ?? "기본"
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }

    public static let builtInDefaults: [AppCategoryRule] = [
        AppCategoryRule(bundlePrefix: "com.apple.dt.Xcode", category: .coding, projectTag: "macOS 개발"),
        AppCategoryRule(bundlePrefix: "com.microsoft.VSCode", category: .coding, projectTag: "코드"),
        AppCategoryRule(bundlePrefix: "com.todesktop.230313mzl4w4u92", category: .coding, projectTag: "Cursor"),
        AppCategoryRule(bundlePrefix: "com.apple.Terminal", category: .coding, projectTag: "터미널"),
        AppCategoryRule(bundlePrefix: "com.mitchellh.ghostty", category: .coding, projectTag: "터미널"),
        AppCategoryRule(bundlePrefix: "com.figma.Desktop", category: .design, projectTag: "UI 디자인"),
        AppCategoryRule(bundlePrefix: "com.apple.Notes", category: .writing, projectTag: "문서"),
        AppCategoryRule(bundlePrefix: "md.obsidian", category: .writing, projectTag: "지식 베이스"),
        AppCategoryRule(bundlePrefix: "com.tinyspeck.slackmacgap", category: .communication, projectTag: "팀 협업"),
        AppCategoryRule(bundlePrefix: "us.zoom.xos", category: .communication, projectTag: "회의"),
        AppCategoryRule(bundlePrefix: "com.apple.Safari", category: .browsing, projectTag: "웹"),
        AppCategoryRule(bundlePrefix: "com.google.Chrome", category: .browsing, projectTag: "웹")
    ]
}

public struct DailyProductivitySummary: Sendable, Equatable {
    public let totalActiveSeconds: Int
    public let deepWorkSeconds: Int
    public let focusScore: Int
    public let hourlySeconds: [Int]
    public let categoryTotals: [(category: ActivityCategory, seconds: Int)]
    public let topApps: [(appName: String, category: ActivityCategory, seconds: Int)]
    public let topAppEntries: [AppUsageSummary]
    public let projectTotals: [ProjectUsageSummary]
    public let dailyBreakdown: [DayUsageSummary]

    public init(
        totalActiveSeconds: Int,
        deepWorkSeconds: Int,
        focusScore: Int,
        hourlySeconds: [Int],
        categoryTotals: [(category: ActivityCategory, seconds: Int)],
        topApps: [(appName: String, category: ActivityCategory, seconds: Int)],
        topAppEntries: [AppUsageSummary] = [],
        projectTotals: [ProjectUsageSummary] = [],
        dailyBreakdown: [DayUsageSummary] = []
    ) {
        self.totalActiveSeconds = totalActiveSeconds
        self.deepWorkSeconds = deepWorkSeconds
        self.focusScore = focusScore
        self.hourlySeconds = hourlySeconds
        self.categoryTotals = categoryTotals
        self.topApps = topApps
        self.topAppEntries = topAppEntries
        self.projectTotals = projectTotals
        self.dailyBreakdown = dailyBreakdown
    }

    public static func == (lhs: DailyProductivitySummary, rhs: DailyProductivitySummary) -> Bool {
        lhs.totalActiveSeconds == rhs.totalActiveSeconds
            && lhs.focusScore == rhs.focusScore
            && lhs.deepWorkSeconds == rhs.deepWorkSeconds
            && lhs.hourlySeconds == rhs.hourlySeconds
            && lhs.topAppEntries == rhs.topAppEntries
            && lhs.projectTotals == rhs.projectTotals
            && lhs.dailyBreakdown == rhs.dailyBreakdown
    }
}

public enum TimeTrackImportResult: Sendable, Equatable {
    case loaded(sessionCount: Int, ruleCount: Int)
    case empty
    case corrupted(reason: String)
}

public enum TimeTrackUndoKind: String, Sendable, Equatable {
    case manualAdd
    case manualEdit
    case manualDelete
    case calendarImport
    case reapplyRules
}

// MARK: - TimeTrackerBroker

public final class TimeTrackerBroker: @unchecked Sendable {
    public static let shared = TimeTrackerBroker()
    private static let ownerID = "modiv.timetrack"
    private static let maxUndoDepth = 20

    private let lock = NSLock()
    private let samplingQueue = DispatchQueue(label: "app.ezbuilder.modiv.timetrack.sampling", qos: .utility)

    private var sessions: [ActivitySession] = []
    private var rules: [AppCategoryRule] = AppCategoryRule.builtInDefaults
    private var isTracking: Bool = true
    private var retentionDays: Int = TimeTrackRetentionStore.defaultRetentionDays
    private var showFocusTimeInMenuBar: Bool = false
    private var isBrowserContextTrackingEnabled: Bool = false
    private var excludedBrowserContextApps: [String] = []
    private var isCalendarEventImportEnabled: Bool = false
    private var clockState: TimeTrackActivityClockState = TimeTrackActivityClockState(idleCutoffSeconds: 120.0, maxTickCreditSeconds: 30.0)

    private var isDirty: Bool = false
    private var lastPersistMonotonic: Double = -1e9
    private var persistBatchInterval: TimeInterval = 30.0
    private var persistenceBlockedDueToCorruption: Bool = false
    private var lastImportError: String? = nil
    private var isTornDown: Bool = false

    private var undoStack: [(kind: TimeTrackUndoKind, sessions: [ActivitySession])] = []
    private var revision: Int = 0

    private var samplingTimer: DispatchSourceTimer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var dayChangedObserver: NSObjectProtocol?
    private var lastPrunedDayKey: String?
    private var isRunning: Bool = false

    public var onPersistState: (@Sendable (String) -> Void)?
    public var idleSecondsProvider: @Sendable () -> Double = { TimeTrackSystemIdle.currentIdleSeconds() }
    public var monotonicSecondsProvider: @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }
    public var wallDateProvider: @Sendable () -> Date = { Date() }
    public var frontmostAppProvider: (@Sendable () -> (bundleID: String, appName: String)?)?
    public var windowContextProvider: (@Sendable (_ pid: pid_t, _ bundleID: String, _ appName: String) -> TimeTrackRawAXSnapshot?)?
    public var accessibilityTrustedProvider: @Sendable () -> Bool = { TimeTrackAXContextReader.isAccessibilityTrusted() }

    public init() {}

    deinit {
        stop()
    }

    private struct PersistedStateV2: Codable {
        var version: Int
        var dailyBuckets: [String: [ActivitySession]]
        var rules: [AppCategoryRule]
        var isTracking: Bool
        var retentionDays: Int
        var idleCutoffSeconds: Double
        var showFocusTimeInMenuBar: Bool?
        var browserContextTrackingEnabled: Bool?
        var excludedBrowserContextApps: [String]?
        var calendarEventImportEnabled: Bool?
    }

    private struct LegacyPersistedState: Codable {
        var sessions: [ActivitySession]
        var rules: [AppCategoryRule]
        var isTracking: Bool
    }

    // MARK: - State Accessors

    public func currentSessions() -> [ActivitySession] {
        lock.lock()
        defer { lock.unlock() }
        return sessions
    }

    public func currentRules() -> [AppCategoryRule] {
        lock.lock()
        defer { lock.unlock() }
        return rules
    }

    public func currentRevision() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return revision
    }

    public func trackingEnabled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isTracking
    }

    public func isMenuBarFocusTimeEnabled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return showFocusTimeInMenuBar
    }

    public func browserContextTrackingEnabled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isBrowserContextTrackingEnabled
    }

    public func calendarEventImportEnabled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCalendarEventImportEnabled
    }

    public func currentExcludedBrowserContextApps() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return excludedBrowserContextApps
    }

    public func isAccessibilityPermissionGranted() -> Bool {
        accessibilityTrustedProvider()
    }

    public func currentRetentionDays() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return retentionDays
    }

    public func currentIdleCutoffSeconds() -> Double {
        lock.lock()
        defer { lock.unlock() }
        return clockState.idleCutoffSeconds
    }

    public func activePauseReasons() -> Set<TimeTrackPauseReason> {
        lock.lock()
        defer { lock.unlock() }
        return clockState.pauseReasons
    }

    public func isPersistenceProtectedDueToCorruption() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return persistenceBlockedDueToCorruption
    }

    public func currentImportError() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return lastImportError
    }

    public func isSamplingRunning() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isRunning
    }

    public func setPersistBatchInterval(_ seconds: TimeInterval) {
        lock.lock()
        persistBatchInterval = max(0, seconds)
        lock.unlock()
    }

    public func setIdleCutoffSeconds(_ seconds: Double) {
        lock.lock()
        clockState.idleCutoffSeconds = max(10.0, seconds)
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
    }

    public func setRetentionDays(_ days: Int, referenceDate: Date = Date(), calendar: Calendar = .current) {
        lock.lock()
        retentionDays = max(0, days)
        if retentionDays > 0 {
            let pruned = TimeTrackRetentionStore.prune(sessions, retentionDays: retentionDays, referenceDate: referenceDate, calendar: calendar)
            sessions = pruned.kept
        }
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
    }

    @discardableResult
    public func pruneExpiredSessions(referenceDate: Date = Date(), calendar: Calendar = .current) -> Int {
        lock.lock()
        guard !persistenceBlockedDueToCorruption else {
            lock.unlock()
            return 0
        }
        lastPrunedDayKey = TimeTrackRetentionStore.dayKey(for: referenceDate, calendar: calendar)
        let days = retentionDays
        guard days > 0 else {
            lock.unlock()
            return 0
        }
        let result = TimeTrackRetentionStore.prune(sessions, retentionDays: days, referenceDate: referenceDate, calendar: calendar)
        if result.prunedCount > 0 {
            sessions = result.kept
            isDirty = true
            revision += 1
        }
        lock.unlock()
        if result.prunedCount > 0 {
            flushPersistence()
        }
        return result.prunedCount
    }

    @discardableResult
    public func pruneIfDayChanged(referenceDate: Date? = nil, calendar: Calendar = .current) -> Int {
        let ref = referenceDate ?? wallDateProvider()
        let todayKey = TimeTrackRetentionStore.dayKey(for: ref, calendar: calendar)
        lock.lock()
        guard !persistenceBlockedDueToCorruption else {
            lock.unlock()
            return 0
        }
        if lastPrunedDayKey == todayKey {
            lock.unlock()
            return 0
        }
        lastPrunedDayKey = todayKey
        let days = retentionDays
        guard days > 0 else {
            lock.unlock()
            return 0
        }
        let result = TimeTrackRetentionStore.prune(sessions, retentionDays: days, referenceDate: ref, calendar: calendar)
        if result.prunedCount > 0 {
            sessions = result.kept
            isDirty = true
            revision += 1
        }
        lock.unlock()
        if result.prunedCount > 0 {
            flushPersistence()
        }
        return result.prunedCount
    }

    public func setRules(_ newRules: [AppCategoryRule]) {
        lock.lock()
        rules = newRules
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
    }

    public func moveRule(fromIndex: Int, toIndex: Int) {
        lock.lock()
        guard rules.indices.contains(fromIndex), rules.indices.contains(toIndex), fromIndex != toIndex else {
            lock.unlock()
            return
        }
        let item = rules.remove(at: fromIndex)
        rules.insert(item, at: toIndex)
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
    }

    public func setTrackingEnabled(_ enabled: Bool) {
        lock.lock()
        isTracking = enabled
        clockState.resetAnchor()
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
    }

    public func setMenuBarFocusTimeEnabled(_ enabled: Bool) {
        lock.lock()
        showFocusTimeInMenuBar = enabled
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
    }

    public func setBrowserContextTrackingEnabled(_ enabled: Bool) {
        lock.lock()
        isBrowserContextTrackingEnabled = enabled
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
    }

    public func setCalendarEventImportEnabled(_ enabled: Bool) {
        lock.lock()
        isCalendarEventImportEnabled = enabled
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
    }

    public func setExcludedBrowserContextApps(_ entries: [String]) {
        let normalized = TimeTrackBrowserContextEngine.normalizeExcludedEntries(entries)
        lock.lock()
        excludedBrowserContextApps = normalized
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
    }

    public func addExcludedBrowserContextApp(_ entry: String) {
        let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.lock()
        excludedBrowserContextApps = TimeTrackBrowserContextEngine.normalizeExcludedEntries(
            excludedBrowserContextApps + [trimmed]
        )
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
    }

    public func removeExcludedBrowserContextApp(_ entry: String) {
        let target = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        lock.lock()
        excludedBrowserContextApps.removeAll { $0 == target }
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
    }

    // MARK: - Classification & Rule Re-Apply

    public func classify(bundleID: String, appName: String) -> (ActivityCategory, String) {
        let curRules = currentRules()
        return TimeTrackRuleEngine.classify(bundleID: bundleID, appName: appName, rules: curRules)
    }

    public func previewReapplyRules(_ customRules: [AppCategoryRule]? = nil, includeManual: Bool = false) -> RuleReapplyPreview {
        lock.lock()
        let curSessions = sessions
        let targetRules = customRules ?? rules
        lock.unlock()
        return TimeTrackRuleEngine.previewReapply(sessions: curSessions, rules: targetRules, includeManual: includeManual)
    }

    @discardableResult
    public func reapplyRulesToHistory(includeManual: Bool = false) -> Int {
        lock.lock()
        let result = TimeTrackRuleEngine.applyRules(to: sessions, rules: rules, includeManual: includeManual)
        guard result.changedCount > 0 else {
            lock.unlock()
            return 0
        }
        pushUndoLocked(kind: .reapplyRules, snapshot: sessions)
        sessions = result.updated
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
        return result.changedCount
    }

    // MARK: - Manual Session CRUD & Undo

    @discardableResult
    public func addManualSession(
        appName: String,
        bundleID: String = "modiv.manual",
        category: ActivityCategory,
        projectTag: String,
        startedAt: Date,
        durationSeconds: Int,
        note: String = ""
    ) -> ActivitySession {
        let clampedDuration = max(60, durationSeconds)
        let cleanApp = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTag = projectTag.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = ActivitySession(
            bundleID: bundleID.isEmpty ? "modiv.manual" : bundleID,
            appName: cleanApp.isEmpty ? "Manual" : cleanApp,
            category: category,
            projectTag: cleanTag.isEmpty ? "일반" : cleanTag,
            startedAt: startedAt,
            durationSeconds: clampedDuration,
            isManual: true,
            note: note
        )
        lock.lock()
        pushUndoLocked(kind: .manualAdd, snapshot: sessions)
        sessions.append(entry)
        sessions.sort { $0.startedAt < $1.startedAt }
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
        return entry
    }

    @discardableResult
    public func updateSession(
        id: UUID,
        appName: String? = nil,
        category: ActivityCategory? = nil,
        projectTag: String? = nil,
        startedAt: Date? = nil,
        durationSeconds: Int? = nil,
        note: String? = nil
    ) -> Bool {
        lock.lock()
        guard let idx = sessions.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return false
        }
        pushUndoLocked(kind: .manualEdit, snapshot: sessions)
        if let appName {
            let trimmed = appName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { sessions[idx].appName = trimmed }
        }
        if let category { sessions[idx].category = category }
        if let projectTag {
            let trimmed = projectTag.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { sessions[idx].projectTag = trimmed }
        }
        if let startedAt { sessions[idx].startedAt = startedAt }
        if let durationSeconds { sessions[idx].durationSeconds = max(1, durationSeconds) }
        if let note { sessions[idx].note = note }
        sessions[idx].isManual = true
        sessions.sort { $0.startedAt < $1.startedAt }
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
        return true
    }

    /// Returns today's finished calendar events that have not been imported yet and still have unlogged time.
    public func finishedCalendarEventCandidates(
        events: [CalendarMeetingEvent],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [TimeTrackCalendarCandidate] {
        lock.lock()
        let snapshot = sessions
        lock.unlock()
        return TimeTrackCalendarImportEngine.finishedUnloggedCandidates(
            events: events,
            existingSessions: snapshot,
            referenceDate: referenceDate,
            calendar: calendar
        )
    }

    /// Adds only the user-selected finished calendar events without duplicating event IDs or double-counting overlaps.
    @discardableResult
    public func importCalendarEvents(
        _ selectedEvents: [CalendarMeetingEvent],
        category: ActivityCategory = .communication,
        projectTag: String = TimeTrackCalendarImportEngine.defaultProjectTag,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> (addedSessions: [ActivitySession], addedEventCount: Int, addedSeconds: Int) {
        guard !selectedEvents.isEmpty else { return ([], 0, 0) }
        lock.lock()
        var working = sessions
        var added: [ActivitySession] = []
        var addedEventCount = 0

        for event in selectedEvents {
            let built = TimeTrackCalendarImportEngine.buildSessions(
                for: event,
                existingSessions: working,
                category: category,
                projectTag: projectTag,
                referenceDate: referenceDate,
                calendar: calendar
            )
            guard !built.isEmpty else { continue }
            working.append(contentsOf: built)
            added.append(contentsOf: built)
            addedEventCount += 1
        }

        guard !added.isEmpty else {
            lock.unlock()
            return ([], 0, 0)
        }

        pushUndoLocked(kind: .calendarImport, snapshot: sessions)
        working.sort { $0.startedAt < $1.startedAt }
        sessions = working
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()

        let addedSeconds = added.reduce(0) { $0 + $1.durationSeconds }
        return (added, addedEventCount, addedSeconds)
    }

    @discardableResult
    public func deleteSession(id: UUID) -> Bool {
        lock.lock()
        guard let idx = sessions.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return false
        }
        pushUndoLocked(kind: .manualDelete, snapshot: sessions)
        sessions.remove(at: idx)
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
        return true
    }

    public func canUndo() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !undoStack.isEmpty
    }

    public func lastUndoKind() -> TimeTrackUndoKind? {
        lock.lock()
        defer { lock.unlock() }
        return undoStack.last?.kind
    }

    @discardableResult
    public func undoLastMutation() -> TimeTrackUndoKind? {
        lock.lock()
        guard let last = undoStack.popLast() else {
            lock.unlock()
            return nil
        }
        sessions = last.sessions
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
        return last.kind
    }

    private func pushUndoLocked(kind: TimeTrackUndoKind, snapshot: [ActivitySession]) {
        undoStack.append((kind: kind, sessions: snapshot))
        if undoStack.count > Self.maxUndoDepth {
            undoStack.removeFirst(undoStack.count - Self.maxUndoDepth)
        }
    }

    // MARK: - Recording & Accurate Tick Sampling

    /// 1회 샘플 기록 (연속 동일 앱이면 기존 세그먼트에 병합, 500개 강제 삭제 없음).
    public func recordSample(
        bundleID: String,
        appName: String,
        durationSeconds: Int = 5,
        now: Date = Date(),
        idleSeconds: Double = 0,
        browserURL: String? = nil,
        documentTitle: String? = nil
    ) {
        lock.lock()
        let cutoff = clockState.idleCutoffSeconds
        let paused = clockState.isPaused
        let contextOn = isBrowserContextTrackingEnabled
        let excluded = excludedBrowserContextApps
        lock.unlock()

        guard !paused, idleSeconds.isFinite, idleSeconds < cutoff, durationSeconds > 0 else { return }
        let sanitized = TimeTrackBrowserContextEngine.evaluateContext(
            isEnabled: contextOn,
            bundleID: bundleID,
            appName: appName,
            excludedEntries: excluded,
            snapshot: (browserURL != nil || documentTitle != nil)
                ? TimeTrackRawAXSnapshot(windowTitle: documentTitle, addressBarValue: browserURL)
                : nil
        )
        recordMeasuredSample(
            bundleID: bundleID,
            appName: appName,
            startedAt: now,
            durationSeconds: durationSeconds,
            browserURL: sanitized?.browserURL,
            documentTitle: sanitized?.documentTitle
        )
    }

    private func recordMeasuredSample(
        bundleID: String,
        appName: String,
        startedAt: Date,
        durationSeconds: Int,
        browserURL: String? = nil,
        documentTitle: String? = nil
    ) {
        guard durationSeconds > 0 else { return }
        let (cat, tag) = classify(bundleID: bundleID, appName: appName)

        lock.lock()
        if let lastIdx = sessions.indices.last,
           !sessions[lastIdx].isManual,
           sessions[lastIdx].bundleID == bundleID,
           sessions[lastIdx].category == cat,
           sessions[lastIdx].projectTag == tag,
           sessions[lastIdx].browserURL == browserURL,
           sessions[lastIdx].documentTitle == documentTitle {
            let lastEnd = sessions[lastIdx].startedAt.addingTimeInterval(Double(sessions[lastIdx].durationSeconds))
            let gap = startedAt.timeIntervalSince(lastEnd)
            if gap >= -1.0 && gap < 30.0 {
                sessions[lastIdx].durationSeconds += durationSeconds
            } else {
                sessions.append(
                    ActivitySession(
                        bundleID: bundleID,
                        appName: appName,
                        category: cat,
                        projectTag: tag,
                        startedAt: startedAt,
                        durationSeconds: durationSeconds,
                        browserURL: browserURL,
                        documentTitle: documentTitle
                    )
                )
            }
        } else {
            sessions.append(
                ActivitySession(
                    bundleID: bundleID,
                    appName: appName,
                    category: cat,
                    projectTag: tag,
                    startedAt: startedAt,
                    durationSeconds: durationSeconds,
                    browserURL: browserURL,
                    documentTitle: documentTitle
                )
            )
        }
        isDirty = true
        revision += 1
        lock.unlock()

        persistIfDue()
    }

    /// Performs one elapsed-time sampling tick using the configured clock/idle/frontmost providers.
    /// Can be driven by the background timer or invoked directly in headless tests.
    @discardableResult
    public func sampleTick() -> TimeTrackTickDecision {
        lock.lock()
        guard isTracking else {
            clockState.resetAnchor()
            lock.unlock()
            return .anchored
        }
        let idle = idleSecondsProvider()
        let mono = monotonicSecondsProvider()
        let now = wallDateProvider()
        let decision = clockState.processTick(now: now, monotonicSeconds: mono, idleSeconds: idle)
        let rollbackCutoff: Date?
        if case .idle = decision {
            rollbackCutoff = clockState.lastIdleRollbackCutoff
        } else {
            rollbackCutoff = nil
        }
        var didTrimIdleTail = false
        if let cutoff = rollbackCutoff {
            let trimmed = TimeTrackRetentionStore.trimAutoSessionsAfter(sessions, cutoff: cutoff)
            if trimmed.trimmedSeconds > 0 {
                sessions = trimmed.kept
                isDirty = true
                revision += 1
                didTrimIdleTail = true
            }
        }
        let customFrontmost = frontmostAppProvider
        let contextOn = isBrowserContextTrackingEnabled
        let excludedApps = excludedBrowserContextApps
        let customContextProvider = windowContextProvider
        let trustProvider = accessibilityTrustedProvider
        lock.unlock()

        _ = pruneIfDayChanged(referenceDate: now, calendar: .current)
        if didTrimIdleTail {
            persistIfDue()
        }

        if case .record(let startedAt, let durationSeconds) = decision {
            if let customFrontmost {
                if let app = customFrontmost(), !app.bundleID.isEmpty {
                    let ctx = Self.resolveWindowContext(
                        pid: 0, bundleID: app.bundleID, appName: app.appName,
                        isEnabled: contextOn, excludedApps: excludedApps,
                        customProvider: customContextProvider, trustProvider: trustProvider
                    )
                    recordMeasuredSample(
                        bundleID: app.bundleID, appName: app.appName,
                        startedAt: startedAt, durationSeconds: durationSeconds,
                        browserURL: ctx?.browserURL, documentTitle: ctx?.documentTitle
                    )
                }
            } else {
                DispatchQueue.main.async { [weak self] in
                    guard let self, let app = NSWorkspace.shared.frontmostApplication,
                          let bid = app.bundleIdentifier else { return }
                    let appName = app.localizedName ?? bid
                    let ctx = Self.resolveWindowContext(
                        pid: app.processIdentifier, bundleID: bid, appName: appName,
                        isEnabled: contextOn, excludedApps: excludedApps,
                        customProvider: customContextProvider, trustProvider: trustProvider
                    )
                    self.recordMeasuredSample(
                        bundleID: bid, appName: appName,
                        startedAt: startedAt, durationSeconds: durationSeconds,
                        browserURL: ctx?.browserURL, documentTitle: ctx?.documentTitle
                    )
                }
            }
        }
        return decision
    }

    private static func resolveWindowContext(
        pid: pid_t, bundleID: String, appName: String,
        isEnabled: Bool, excludedApps: [String],
        customProvider: (@Sendable (_ pid: pid_t, _ bundleID: String, _ appName: String) -> TimeTrackRawAXSnapshot?)?,
        trustProvider: @Sendable () -> Bool
    ) -> TimeTrackWindowContext? {
        guard isEnabled, trustProvider(),
              !TimeTrackBrowserContextEngine.isExcludedApp(bundleID: bundleID, appName: appName, excludedEntries: excludedApps) else {
            return nil
        }
        let raw = customProvider?(pid, bundleID, appName)
            ?? (pid > 0 ? TimeTrackAXContextReader.readFocusedWindowSnapshot(pid: pid, bundleID: bundleID) : nil)
        return TimeTrackBrowserContextEngine.evaluateContext(
            isEnabled: true, bundleID: bundleID, appName: appName, excludedEntries: excludedApps, snapshot: raw
        )
    }

    public func pauseForSystemEvent(_ reason: TimeTrackPauseReason) {
        flushPersistence()
        lock.lock()
        clockState.pause(reason: reason)
        revision += 1
        lock.unlock()
    }

    public func resumeFromSystemEvent(_ reason: TimeTrackPauseReason) {
        lock.lock()
        clockState.resume(reason: reason)
        revision += 1
        lock.unlock()
    }

    // MARK: - Aggregation & Queries

    public func summarize(for sessionsInput: [ActivitySession]? = nil) -> DailyProductivitySummary {
        let list = sessionsInput ?? currentSessions()
        return TimeTrackAggregator.summarize(sessions: list, period: .all, calendar: .current)
    }

    public func summarize(
        period: TimeTrackPeriod,
        calendar: Calendar = .current,
        sessionsInput: [ActivitySession]? = nil
    ) -> DailyProductivitySummary {
        let list = sessionsInput ?? currentSessions()
        return TimeTrackAggregator.summarize(sessions: list, period: period, calendar: calendar)
    }

    public func sessions(
        in period: TimeTrackPeriod,
        projectTag: String? = nil,
        calendar: Calendar = .current
    ) -> [ActivitySession] {
        TimeTrackAggregator.sessionsOverlapping(
            sessions: currentSessions(),
            period: period,
            projectTag: projectTag,
            calendar: calendar
        )
    }

    public func distinctProjectTags() -> [String] {
        lock.lock()
        var set = Set(sessions.map(\.projectTag))
        for r in rules where !r.projectTag.isEmpty {
            set.insert(r.projectTag)
        }
        lock.unlock()
        return set.filter { !$0.isEmpty }.sorted()
    }

    // MARK: - CSV & JSON Serialization

    public func exportCSV() -> String {
        exportCSV(period: .all, projectTag: nil, calendar: .current)
    }

    public func exportCSV(
        period: TimeTrackPeriod,
        projectTag: String? = nil,
        calendar: Calendar = .current
    ) -> String {
        TimeTrackCSVExporter.export(
            sessions: currentSessions(),
            period: period,
            projectTag: projectTag,
            calendar: calendar
        )
    }

    public func exportJSON() -> String {
        lock.lock()
        let buckets = TimeTrackRetentionStore.bucketByDay(sessions, calendar: .current)
        let st = PersistedStateV2(
            version: 2,
            dailyBuckets: buckets,
            rules: rules,
            isTracking: isTracking,
            retentionDays: retentionDays,
            idleCutoffSeconds: clockState.idleCutoffSeconds,
            showFocusTimeInMenuBar: showFocusTimeInMenuBar,
            browserContextTrackingEnabled: isBrowserContextTrackingEnabled,
            excludedBrowserContextApps: excludedBrowserContextApps,
            calendarEventImportEnabled: isCalendarEventImportEnabled
        )
        lock.unlock()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(st), let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    @discardableResult
    public func importJSON(_ json: String) -> TimeTrackImportResult {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .empty
        }
        guard let data = trimmed.data(using: .utf8) else {
            lock.lock()
            persistenceBlockedDueToCorruption = true
            lastImportError = "invalid_utf8"
            lock.unlock()
            return .corrupted(reason: "invalid_utf8")
        }

        let decoder = JSONDecoder()

        if let v2 = try? decoder.decode(PersistedStateV2.self, from: data) {
            let loadedSessions = TimeTrackRetentionStore.flattenBuckets(v2.dailyBuckets)
            let now = wallDateProvider()
            let loadedRetention = max(0, v2.retentionDays)
            let pruned = loadedRetention > 0
                ? TimeTrackRetentionStore.prune(loadedSessions, retentionDays: loadedRetention, referenceDate: now, calendar: .current)
                : (kept: loadedSessions, prunedCount: 0)
            lock.lock()
            sessions = pruned.kept
            rules = v2.rules
            isTracking = v2.isTracking
            retentionDays = loadedRetention
            showFocusTimeInMenuBar = v2.showFocusTimeInMenuBar ?? false
            isBrowserContextTrackingEnabled = v2.browserContextTrackingEnabled ?? false
            excludedBrowserContextApps = TimeTrackBrowserContextEngine.normalizeExcludedEntries(
                v2.excludedBrowserContextApps ?? []
            )
            isCalendarEventImportEnabled = v2.calendarEventImportEnabled ?? false
            clockState.idleCutoffSeconds = max(10.0, v2.idleCutoffSeconds)
            clockState.resetAnchor()
            lastPrunedDayKey = TimeTrackRetentionStore.dayKey(for: now, calendar: .current)
            persistenceBlockedDueToCorruption = false
            lastImportError = nil
            isDirty = pruned.prunedCount > 0
            revision += 1
            lock.unlock()
            if pruned.prunedCount > 0 {
                flushPersistence()
            }
            return .loaded(sessionCount: pruned.kept.count, ruleCount: v2.rules.count)
        }

        if let legacy = try? decoder.decode(LegacyPersistedState.self, from: data) {
            let sorted = legacy.sessions.sorted { $0.startedAt < $1.startedAt }
            let now = wallDateProvider()
            lock.lock()
            sessions = sorted
            rules = legacy.rules
            isTracking = legacy.isTracking
            // Legacy v1 had no retention setting: default to unlimited (0) so historical records
            // are never silently deleted before the user explicitly chooses a retention window.
            retentionDays = 0
            showFocusTimeInMenuBar = false
            isBrowserContextTrackingEnabled = false
            isCalendarEventImportEnabled = false
            excludedBrowserContextApps = []
            clockState.resetAnchor()
            lastPrunedDayKey = TimeTrackRetentionStore.dayKey(for: now, calendar: .current)
            persistenceBlockedDueToCorruption = false
            lastImportError = nil
            isDirty = false
            revision += 1
            lock.unlock()
            return .loaded(sessionCount: sorted.count, ruleCount: legacy.rules.count)
        }

        lock.lock()
        persistenceBlockedDueToCorruption = true
        lastImportError = "corrupted_json"
        lock.unlock()
        return .corrupted(reason: "corrupted_json")
    }

    public func acknowledgeCorruptionAndReset() {
        lock.lock()
        persistenceBlockedDueToCorruption = false
        lastImportError = nil
        isDirty = true
        revision += 1
        lock.unlock()
        flushPersistence()
    }

    // MARK: - Batched Persistence

    private func persistIfDue() {
        lock.lock()
        guard isDirty, !persistenceBlockedDueToCorruption, !isTornDown else {
            lock.unlock()
            return
        }
        let nowMono = monotonicSecondsProvider()
        guard nowMono - lastPersistMonotonic >= persistBatchInterval else {
            lock.unlock()
            return
        }
        lock.unlock()
        flushPersistence()
    }

    public func flushPersistence() {
        lock.lock()
        guard isDirty, !persistenceBlockedDueToCorruption, !isTornDown else {
            lock.unlock()
            return
        }
        let cb = onPersistState
        let nowMono = monotonicSecondsProvider()
        isDirty = false
        lastPersistMonotonic = nowMono
        lock.unlock()

        guard let cb else { return }
        let json = exportJSON()
        cb(json)
    }

    // MARK: - Lifecycle (Background Timer + System Sleep/Lock/Session Observers)

    public func start(interval: TimeInterval = 5.0) {
        lock.lock()
        isTornDown = false
        guard !isRunning else {
            lock.unlock()
            return
        }
        isRunning = true
        clockState.resetAnchor()

        let wsCenter = NSWorkspace.shared.notificationCenter
        let distCenter = DistributedNotificationCenter.default()

        let wsNames: [(Notification.Name, Bool, TimeTrackPauseReason)] = [
            (NSWorkspace.willSleepNotification, true, .systemSleep),
            (NSWorkspace.didWakeNotification, false, .systemSleep),
            (NSWorkspace.screensDidSleepNotification, true, .screenSleep),
            (NSWorkspace.screensDidWakeNotification, false, .screenSleep),
            (NSWorkspace.sessionDidResignActiveNotification, true, .sessionResigned),
            (NSWorkspace.sessionDidBecomeActiveNotification, false, .sessionResigned)
        ]
        workspaceObservers = wsNames.map { name, isPause, reason in
            wsCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                if isPause {
                    self?.pauseForSystemEvent(reason)
                } else {
                    self?.resumeFromSystemEvent(reason)
                }
            }
        }

        let lockObs = distCenter.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.pauseForSystemEvent(.screenLocked)
        }
        let unlockObs = distCenter.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.resumeFromSystemEvent(.screenLocked)
        }
        distributedObservers = [lockObs, unlockObs]

        dayChangedObserver = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            _ = self.pruneIfDayChanged(referenceDate: self.wallDateProvider(), calendar: .current)
        }

        let timer = DispatchSource.makeTimerSource(queue: samplingQueue)
        let clampedInterval = max(0.05, interval)
        timer.schedule(
            deadline: .now() + clampedInterval,
            repeating: clampedInterval,
            leeway: .milliseconds(min(500, Int(clampedInterval * 100)))
        )
        timer.setEventHandler { [weak self] in
            self?.sampleTick()
        }
        samplingTimer = timer
        timer.resume()
        lock.unlock()
    }

    public func stop() {
        flushPersistence()

        lock.lock()
        isRunning = false
        clockState.resetAnchor()
        samplingTimer?.setEventHandler {}
        samplingTimer?.cancel()
        samplingTimer = nil

        let wsObs = workspaceObservers
        let distObs = distributedObservers
        let dayObs = dayChangedObserver
        workspaceObservers.removeAll()
        distributedObservers.removeAll()
        dayChangedObserver = nil
        lock.unlock()

        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in wsObs { wsCenter.removeObserver(obs) }
        let distCenter = DistributedNotificationCenter.default()
        for obs in distObs { distCenter.removeObserver(obs) }
        if let dayObs { NotificationCenter.default.removeObserver(dayObs) }

        DemandDrivenScheduler.shared.unregister(owner: Self.ownerID)
    }

    public func teardown() {
        // 1. Flush any dirty sessions BEFORE clearing memory
        flushPersistence()
        // 2. Stop timer and system observers
        stop()
        // 3. Block further persistence & clear callback BEFORE clearing in-memory sessions
        lock.lock()
        isTornDown = true
        onPersistState = nil
        isDirty = false
        sessions.removeAll()
        undoStack.removeAll()
        lastPrunedDayKey = nil
        clockState.resetAnchor()
        lock.unlock()
    }

    public func estimatedMemoryBytes() -> UInt64 {
        UInt64(16 * 1024 + currentSessions().count * 160)
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "timetrack.status":
            let sum = summarize(period: .day(Date()))
            return [
                "ok": true,
                "total_seconds": sum.totalActiveSeconds,
                "deep_work_seconds": sum.deepWorkSeconds,
                "focus_seconds": sum.deepWorkSeconds,
                "focus_score": sum.focusScore,
                "is_tracking": trackingEnabled(),
                "show_focus_time_in_menubar": isMenuBarFocusTimeEnabled(),
                "browser_context_tracking_enabled": browserContextTrackingEnabled(),
                "is_running": isSamplingRunning()
            ]
        default:
            return ["ok": false, "error": "unknown_timetrack_command", "command": command]
        }
    }
}
