import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - TimeTrackFlagshipModule (#19 Timing + ActivityWatch Replacement)

@MainActor
public struct TimeTrackFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.timeTrackID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(TimeTrackStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(TimeTrackPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let lang = AppLanguage.system.resolved()
        let sum = TimeTrackerBroker.shared.summarize(period: .day(Date()))
        return TimeTrackMenuBarFormatter.summaryText(
            summary: sum,
            showFocusTime: TimeTrackerBroker.shared.isMenuBarFocusTimeEnabled(),
            scoreText: { score in
                L10n.tf("timetrack.menubar.summary", lang: lang, score)
            },
            focusTimeText: { duration in
                L10n.tf("timetrack.menubar.focus_time", lang: lang, duration)
            }
        )
    }

    public func estimatedMemoryBytes() -> UInt64 {
        TimeTrackerBroker.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        let vault = host.vault
        let pid = Self.pluginID
        TimeTrackerBroker.shared.onPersistState = { json in
            try? vault.setKV(pluginID: pid, key: "timetrack_state_json", value: json)
        }
        if let json = try? vault.getKV(pluginID: pid, key: "timetrack_state_json"), !json.isEmpty {
            _ = TimeTrackerBroker.shared.importJSON(json)
        }
        TimeTrackerBroker.shared.start()
    }

    public func suspend() {
        TimeTrackerBroker.shared.stop()
    }

    public func teardown() {
        TimeTrackerBroker.shared.teardown()
    }
}

// MARK: - View Mode

private enum TimeTrackViewGranularity: String, CaseIterable, Identifiable {
    case day
    case week

    var id: String { rawValue }
}

// MARK: - TimeTrackStudioView

struct TimeTrackStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var granularity: TimeTrackViewGranularity = .day
    @State private var anchorDate: Date = Date()
    @State private var summary: DailyProductivitySummary = TimeTrackerBroker.shared.summarize(period: .day(Date()))
    @State private var periodSessions: [ActivitySession] = []
    @State private var trackingOn: Bool = TimeTrackerBroker.shared.trackingEnabled()
    @State private var showFocusTimeInMenuBar: Bool = TimeTrackerBroker.shared.isMenuBarFocusTimeEnabled()
    @State private var browserContextOn: Bool = TimeTrackerBroker.shared.browserContextTrackingEnabled()
    @State private var excludedApps: [String] = TimeTrackerBroker.shared.currentExcludedBrowserContextApps()
    @State private var newExcludedApp: String = ""
    @State private var axTrusted: Bool = TimeTrackerBroker.shared.isAccessibilityPermissionGranted()
    @State private var calendarImportOn: Bool = TimeTrackerBroker.shared.calendarEventImportEnabled()
    @State private var calendarAuthorized: Bool = false
    @State private var calendarCandidates: [TimeTrackCalendarCandidate] = []
    @State private var selectedCalendarEventIDs: Set<String> = []
    @State private var retentionDays: Int = TimeTrackerBroker.shared.currentRetentionDays()
    @State private var isCorrupted: Bool = TimeTrackerBroker.shared.isPersistenceProtectedDueToCorruption()
    @State private var canUndo: Bool = TimeTrackerBroker.shared.canUndo()

    // CSV filter
    @State private var csvProjectFilter: String = ""

    // Manual entry / Edit form
    @State private var showManualForm: Bool = false
    @State private var editingSessionID: UUID? = nil
    @State private var draftAppName: String = ""
    @State private var draftProjectTag: String = ""
    @State private var draftCategory: ActivityCategory = .coding
    @State private var draftMinutes: String = "30"
    @State private var draftNote: String = ""

    // Rules form
    @State private var rules: [AppCategoryRule] = TimeTrackerBroker.shared.currentRules()
    @State private var newRuleField: RuleMatchField = .bundleID
    @State private var newRuleMode: RuleMatchMode = .prefix
    @State private var newRulePattern: String = ""
    @State private var newRuleCategory: ActivityCategory = .coding
    @State private var newRuleProjectTag: String = ""
    @State private var reapplyPreview: RuleReapplyPreview? = nil

    private var lang: ResolvedLanguage { appState.lang }

    private var activePeriod: TimeTrackPeriod {
        switch granularity {
        case .day: return .day(anchorDate)
        case .week: return .week(anchorDate)
        }
    }

    private var periodTitle: String {
        let cal = Calendar.current
        let df = DateFormatter()
        df.locale = Locale(identifier: lang.bcp47)
        switch granularity {
        case .day:
            df.dateStyle = .medium
            df.timeStyle = .none
            return df.string(from: anchorDate)
        case .week:
            guard let interval = cal.dateInterval(of: .weekOfYear, for: anchorDate) else {
                df.dateStyle = .medium
                return df.string(from: anchorDate)
            }
            let endDisplay = cal.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
            df.dateFormat = "MM/dd"
            return "\(df.string(from: interval.start)) - \(df.string(from: endDisplay))"
        }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if isCorrupted {
                    corruptionBanner
                }

                periodToolbar

                HStack(spacing: 12) {
                    FlagshipKPITile(
                        icon: "chart.pie.fill",
                        tint: M.accent,
                        title: L10n.t("timetrack.kpi.focus_score", lang: lang),
                        value: L10n.tf("timetrack.score_value", lang: lang, summary.focusScore),
                        subtitle: L10n.t("timetrack.kpi.local_only", lang: lang)
                    )
                    FlagshipKPITile(
                        icon: "clock.fill",
                        tint: M.ok,
                        title: L10n.t("timetrack.kpi.active_time", lang: lang),
                        value: formatDuration(summary.totalActiveSeconds),
                        subtitle: L10n.tf("timetrack.kpi.deep_work", lang: lang, formatDuration(summary.deepWorkSeconds))
                    )
                }

                FlagshipToggleRow(
                    icon: "record.circle",
                    title: L10n.t("timetrack.toggle.title", lang: lang),
                    subtitle: L10n.t("timetrack.toggle.subtitle", lang: lang),
                    isOn: Binding(
                        get: { trackingOn },
                        set: { v in
                            trackingOn = v
                            TimeTrackerBroker.shared.setTrackingEnabled(v)
                        }
                    )
                )

                FlagshipToggleRow(
                    icon: "menubar.rectangle",
                    title: L10n.t("timetrack.menubar_toggle.title", lang: lang),
                    subtitle: L10n.t("timetrack.menubar_toggle.subtitle", lang: lang),
                    isOn: Binding(
                        get: { showFocusTimeInMenuBar },
                        set: { v in
                            showFocusTimeInMenuBar = v
                            TimeTrackerBroker.shared.setMenuBarFocusTimeEnabled(v)
                            host.refreshMenuBarBadge()
                        }
                    )
                )

                FlagshipToggleRow(
                    icon: "globe",
                    title: L10n.t("timetrack.browser_toggle.title", lang: lang),
                    subtitle: L10n.t("timetrack.browser_toggle.subtitle", lang: lang),
                    isOn: Binding(
                        get: { browserContextOn },
                        set: { v in
                            browserContextOn = v
                            TimeTrackerBroker.shared.setBrowserContextTrackingEnabled(v)
                            axTrusted = TimeTrackerBroker.shared.isAccessibilityPermissionGranted()
                        }
                    )
                )

                if browserContextOn && !axTrusted {
                    HStack(spacing: 8) {
                        Glyph("lock.shield", 13)
                            .foregroundStyle(M.warn)
                        Text(L10n.t("timetrack.browser_toggle.ax_required", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(M.over, in: M.shape(9))
                }

                if browserContextOn {
                    excludedAppsCard
                }

                FlagshipToggleRow(
                    icon: "calendar.badge.plus",
                    title: L10n.t("timetrack.calendar_toggle.title", lang: lang),
                    subtitle: L10n.t("timetrack.calendar_toggle.subtitle", lang: lang),
                    isOn: Binding(
                        get: { calendarImportOn },
                        set: { v in
                            setCalendarImportEnabled(v)
                        }
                    )
                )

                if calendarImportOn && !calendarAuthorized {
                    calendarPermissionBanner
                }

                if calendarImportOn && calendarAuthorized {
                    calendarEventsCard
                }

                categoryBreakdownCard
                timelineCard
                topAppsAndCSVCard
                sessionsAndManualCard
                rulesCard
            }
            .padding(.bottom, 16)
        }
        .onAppear {
            reloadState()
        }
    }

    // MARK: - Sections

    private var corruptionBanner: some View {
        HStack(spacing: 10) {
            Glyph("exclamationmark.triangle.fill", 14)
                .foregroundStyle(M.warn)
            Text(L10n.t("timetrack.corruption.banner", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Action("arrow.counterclockwise", L10n.t("timetrack.corruption.reset", lang: lang), kind: .soft) {
                TimeTrackerBroker.shared.acknowledgeCorruptionAndReset()
                reloadState()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(M.over, in: M.shape(10))
    }

    private var periodToolbar: some View {
        FlagshipFitRow {
            Picker("", selection: $granularity) {
                Text(L10n.t("timetrack.period.day", lang: lang)).tag(TimeTrackViewGranularity.day)
                Text(L10n.t("timetrack.period.week", lang: lang)).tag(TimeTrackViewGranularity.week)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 140)
            .onChange(of: granularity) { _, _ in reloadState() }

            Tool("chevron.left", L10n.t("timetrack.period.prev", lang: lang), side: 26) {
                shiftPeriod(by: -1)
            }
            Text(periodTitle)
                .font(M.Fonts.label)
                .foregroundStyle(M.ink)
                .lineLimit(1)
                .frame(minWidth: 110)
            Tool("chevron.right", L10n.t("timetrack.period.next", lang: lang), side: 26) {
                shiftPeriod(by: 1)
            }
            Action("calendar", L10n.t("timetrack.period.today", lang: lang), kind: .soft) {
                anchorDate = Date()
                reloadState()
            }

        } trailing: {
            HStack(spacing: 4) {
                Text(L10n.t("timetrack.retention.label", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
                Picker("", selection: $retentionDays) {
                    Text(L10n.tf("timetrack.retention.days", lang: lang, 90)).tag(90)
                    Text(L10n.tf("timetrack.retention.days", lang: lang, 180)).tag(180)
                    Text(L10n.tf("timetrack.retention.days", lang: lang, 365)).tag(365)
                    Text(L10n.t("timetrack.retention.unlimited", lang: lang)).tag(0)
                }
                .labelsHidden()
                .frame(width: 96)
                .onChange(of: retentionDays) { _, newValue in
                    TimeTrackerBroker.shared.setRetentionDays(newValue)
                    reloadState()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(M.over, in: M.shape(10))
    }

    private var categoryBreakdownCard: some View {
        FlagshipSectionCard(
            title: L10n.t("timetrack.section.category", lang: lang),
            icon: "chart.bar.xaxis",
            tint: FlagshipPalette.indigo
        ) {
            if summary.categoryTotals.isEmpty {
                Text(L10n.t("timetrack.section.category_empty", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
            } else {
                VStack(spacing: 8) {
                    ForEach(summary.categoryTotals, id: \.category) { row in
                        let ratio = summary.totalActiveSeconds > 0 ? Double(row.seconds) / Double(summary.totalActiveSeconds) : 0
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(categoryTitle(row.category))
                                    .font(M.Fonts.label)
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(formatDuration(row.seconds)) (\(Int((ratio * 100).rounded()))%)")
                                    .font(M.Fonts.metric)
                                    .foregroundStyle(M.accent)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(M.over)
                                    Capsule().fill(M.primaryFill).frame(width: max(6, geo.size.width * ratio))
                                }
                            }
                            .frame(height: 6)
                        }
                    }
                }
            }
        }
    }

    private var timelineCard: some View {
        FlagshipSectionCard(
            title: L10n.t(
                granularity == .day ? "timetrack.section.timeline_day" : "timetrack.section.timeline_week",
                lang: lang
            ),
            icon: "clock.badge.checkmark",
            tint: FlagshipPalette.cyan
        ) {
            if granularity == .day {
                let maxSec = max(60, summary.hourlySeconds.max() ?? 60)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(0..<24, id: \.self) { hour in
                            let sec = hour < summary.hourlySeconds.count ? summary.hourlySeconds[hour] : 0
                            let ratio = CGFloat(sec) / CGFloat(maxSec)
                            Capsule()
                                .fill(sec > 0 ? M.primaryFill : M.over)
                                .frame(maxWidth: .infinity)
                                .frame(height: max(4, ratio * 64))
                        }
                    }
                    .frame(height: 68, alignment: .bottom)
                    HStack {
                        Text("00h").font(M.Fonts.mono(9.5)).foregroundStyle(M.sub)
                        Spacer()
                        Text("06h").font(M.Fonts.mono(9.5)).foregroundStyle(M.sub)
                        Spacer()
                        Text("12h").font(M.Fonts.mono(9.5)).foregroundStyle(M.sub)
                        Spacer()
                        Text("18h").font(M.Fonts.mono(9.5)).foregroundStyle(M.sub)
                        Spacer()
                        Text("23h").font(M.Fonts.mono(9.5)).foregroundStyle(M.sub)
                    }
                }
            } else {
                let days = summary.dailyBreakdown
                let maxSec = max(60, days.map(\.totalSeconds).max() ?? 60)
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(days) { day in
                        let ratio = CGFloat(day.totalSeconds) / CGFloat(maxSec)
                        VStack(spacing: 4) {
                            Text(day.totalSeconds > 0 ? formatDuration(day.totalSeconds) : "-")
                                .font(M.Fonts.mono(9))
                                .foregroundStyle(M.sub)
                                .lineLimit(1)
                            Capsule()
                                .fill(day.totalSeconds > 0 ? M.primaryFill : M.over)
                                .frame(maxWidth: .infinity)
                                .frame(height: max(4, ratio * 56))
                            Text(shortWeekday(day.date))
                                .font(M.Fonts.mono(9.5))
                                .foregroundStyle(M.ink)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(height: 92, alignment: .bottom)
            }
        }
    }

    private var topAppsAndCSVCard: some View {
        FlagshipSectionCard(
            title: L10n.t("timetrack.section.top_apps", lang: lang),
            icon: "app.badge",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if summary.topAppEntries.isEmpty {
                    Text(L10n.t("timetrack.section.top_apps_empty", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                } else {
                    ForEach(summary.topAppEntries.prefix(8)) { row in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.appName)
                                    .font(M.Fonts.label)
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)
                                Text(row.bundleID)
                                    .font(M.Fonts.mono(9.5))
                                    .foregroundStyle(M.sub)
                                    .lineLimit(1)
                            }
                            StatusPill(label: categoryTitle(row.category), tone: .neutral)
                            Spacer()
                            Text(formatDuration(row.seconds))
                                .font(M.Fonts.metric)
                                .foregroundStyle(M.accent)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(M.over, in: M.shape(9))
                    }
                }

                HStack(spacing: 8) {
                    Picker("", selection: $csvProjectFilter) {
                        Text(L10n.t("timetrack.csv.all_projects", lang: lang)).tag("")
                        ForEach(TimeTrackerBroker.shared.distinctProjectTags(), id: \.self) { tag in
                            Text(L10nTimeTrackTables.projectTitle(for: tag, lang: lang)).tag(tag)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 180)

                    Spacer()

                    Action("doc.on.clipboard", L10n.t("timetrack.csv.copy", lang: lang), kind: .soft) {
                        let filterTag = csvProjectFilter.isEmpty ? nil : csvProjectFilter
                        let csv = TimeTrackerBroker.shared.exportCSV(period: activePeriod, projectTag: filterTag)
                        ClipboardProBroker.shared.copyPlainString(csv)
                        appState.showToast(L10n.t("timetrack.csv.copied_toast", lang: lang))
                    }
                }
            }
        }
    }

    private var sessionsAndManualCard: some View {
        FlagshipSectionCard(
            title: L10n.t("timetrack.section.sessions", lang: lang),
            icon: "list.bullet.rectangle",
            tint: FlagshipPalette.indigo
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Action("plus.circle", L10n.t("timetrack.sessions.add", lang: lang), kind: .primary) {
                        editingSessionID = nil
                        draftAppName = ""
                        draftProjectTag = ""
                        draftCategory = .coding
                        draftMinutes = "30"
                        draftNote = ""
                        showManualForm = true
                    }

                    if canUndo {
                        Action("arrow.uturn.backward", L10n.t("timetrack.sessions.undo", lang: lang), kind: .soft) {
                            if TimeTrackerBroker.shared.undoLastMutation() != nil {
                                reloadState()
                                appState.showToast(L10n.t("timetrack.toast.undone", lang: lang))
                            }
                        }
                    }
                    Spacer()
                }

                if showManualForm {
                    manualEntryForm
                }

                if periodSessions.isEmpty {
                    Text(L10n.t("timetrack.sessions.empty", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                } else {
                    ForEach(periodSessions.reversed().prefix(10)) { session in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(session.appName)
                                        .font(M.Fonts.label)
                                        .foregroundStyle(M.ink)
                                        .lineLimit(1)
                                    if session.isManual {
                                        StatusPill(label: L10n.t("timetrack.sessions.manual_badge", lang: lang), tone: .accent)
                                    }
                                }
                                Text("\(shortTime(session.startedAt)) · \(L10nTimeTrackTables.projectTitle(for: session.projectTag, lang: lang))")
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                                    .lineLimit(1)
                                if let docTitle = session.documentTitle, !docTitle.isEmpty {
                                    Text(docTitle)
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.ink)
                                        .lineLimit(1)
                                }
                                if let pageURL = session.browserURL, !pageURL.isEmpty {
                                    Text(pageURL)
                                        .font(M.Fonts.mono(9.5))
                                        .foregroundStyle(M.sub)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Text(formatDuration(session.durationSeconds))
                                .font(M.Fonts.metric)
                                .foregroundStyle(M.accent)
                            Tool("pencil", L10n.t("timetrack.sessions.edit", lang: lang), side: 24) {
                                editingSessionID = session.id
                                draftAppName = session.appName
                                draftProjectTag = L10nTimeTrackTables.projectTitle(for: session.projectTag, lang: lang)
                                draftCategory = session.category
                                draftMinutes = String(max(1, session.durationSeconds / 60))
                                draftNote = session.note
                                showManualForm = true
                            }
                            Tool("trash", L10n.t("timetrack.sessions.delete", lang: lang), side: 24) {
                                if TimeTrackerBroker.shared.deleteSession(id: session.id) {
                                    reloadState()
                                    appState.showToast(L10n.t("timetrack.toast.session_deleted", lang: lang))
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(M.over, in: M.shape(8))
                    }
                }
            }
        }
    }

    private var manualEntryForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField(L10n.t("timetrack.sessions.app_placeholder", lang: lang), text: $draftAppName)
                    .textFieldStyle(.roundedBorder)
                TextField(L10n.t("timetrack.sessions.project_placeholder", lang: lang), text: $draftProjectTag)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 140)
                TextField(L10n.t("timetrack.sessions.minutes_placeholder", lang: lang), text: $draftMinutes)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 60)
            }
            HStack(spacing: 8) {
                Picker("", selection: $draftCategory) {
                    ForEach(ActivityCategory.allCases) { c in
                        Text(categoryTitle(c)).tag(c)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 170)

                TextField(L10n.t("timetrack.sessions.note_placeholder", lang: lang), text: $draftNote)
                    .textFieldStyle(.roundedBorder)

                Action("checkmark", L10n.t("timetrack.sessions.save", lang: lang), kind: .primary) {
                    saveManualForm()
                }
                Action("xmark", L10n.t("timetrack.sessions.cancel", lang: lang), kind: .soft) {
                    showManualForm = false
                    editingSessionID = nil
                }
            }
        }
        .padding(10)
        .background(M.over, in: M.shape(9))
    }

    private var calendarPermissionBanner: some View {
        HStack(spacing: 8) {
            Glyph("calendar.badge.exclamationmark", 13)
                .foregroundStyle(M.warn)
            Text(L10n.t("timetrack.calendar_toggle.permission_required", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Action("lock.open", L10n.t("timetrack.calendar_toggle.request_permission", lang: lang), kind: .soft) {
                requestCalendarPermissionAndRefresh()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(M.over, in: M.shape(9))
    }

    private var calendarEventsCard: some View {
        FlagshipSectionCard(
            title: L10n.t("timetrack.calendar.section_title", lang: lang),
            icon: "calendar.badge.clock",
            tint: FlagshipPalette.cyan
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Action("arrow.clockwise", L10n.t("timetrack.calendar.refresh", lang: lang), kind: .soft) {
                        refreshCalendarCandidates()
                    }
                    if !calendarCandidates.isEmpty {
                        let allSelected = selectedCalendarEventIDs.count == calendarCandidates.count
                        Action(
                            allSelected ? "square" : "checkmark.square",
                            L10n.t(
                                allSelected ? "timetrack.calendar.clear_selection" : "timetrack.calendar.select_all",
                                lang: lang
                            ),
                            kind: .soft
                        ) {
                            if allSelected {
                                selectedCalendarEventIDs.removeAll()
                            } else {
                                selectedCalendarEventIDs = Set(calendarCandidates.map(\.id))
                            }
                        }
                    }
                    Spacer()
                    Action("plus.circle", L10n.t("timetrack.calendar.add_selected", lang: lang), kind: .primary) {
                        addSelectedCalendarEvents()
                    }
                    .disabled(selectedCalendarEventIDs.isEmpty)
                }

                if calendarCandidates.isEmpty {
                    Text(L10n.t("timetrack.calendar.empty", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                } else {
                    ForEach(calendarCandidates) { candidate in
                        let isSelected = selectedCalendarEventIDs.contains(candidate.id)
                        Button {
                            if isSelected {
                                selectedCalendarEventIDs.remove(candidate.id)
                            } else {
                                selectedCalendarEventIDs.insert(candidate.id)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Glyph(isSelected ? "checkmark.square.fill" : "square", 14)
                                    .foregroundStyle(isSelected ? M.accent : M.sub)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(candidate.event.title)
                                        .font(M.Fonts.label)
                                        .foregroundStyle(M.ink)
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        Text("\(shortTime(candidate.event.startDate)) - \(shortTime(candidate.event.endDate)) · \(candidate.event.calendarName)")
                                            .font(M.Fonts.caption)
                                            .foregroundStyle(M.sub)
                                            .lineLimit(1)
                                        if candidate.overlappedSeconds > 0 {
                                            StatusPill(
                                                label: L10n.tf("timetrack.calendar.overlap_note", lang: lang, formatDuration(candidate.overlappedSeconds)),
                                                tone: .neutral
                                            )
                                        }
                                    }
                                }
                                Spacer()
                                Text(formatDuration(candidate.unloggedSeconds))
                                    .font(M.Fonts.metric)
                                    .foregroundStyle(M.accent)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(M.over, in: M.shape(8))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var excludedAppsCard: some View {
        FlagshipSectionCard(
            title: L10n.t("timetrack.browser_excluded.title", lang: lang),
            icon: "nosign",
            tint: FlagshipPalette.indigo
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    TextField(
                        L10n.t("timetrack.browser_excluded.placeholder", lang: lang),
                        text: $newExcludedApp
                    )
                    .textFieldStyle(.roundedBorder)

                    Action("plus", L10n.t("timetrack.browser_excluded.add", lang: lang), kind: .soft) {
                        let entry = newExcludedApp.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !entry.isEmpty else { return }
                        TimeTrackerBroker.shared.addExcludedBrowserContextApp(entry)
                        excludedApps = TimeTrackerBroker.shared.currentExcludedBrowserContextApps()
                        newExcludedApp = ""
                        appState.showToast(L10n.t("timetrack.toast.excluded_added", lang: lang))
                    }
                }

                if excludedApps.isEmpty {
                    Text(L10n.t("timetrack.browser_excluded.empty", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                } else {
                    ForEach(excludedApps, id: \.self) { entry in
                        HStack(spacing: 6) {
                            Text(entry)
                                .font(M.Fonts.mono(10.5))
                                .foregroundStyle(M.ink)
                                .lineLimit(1)
                            Spacer()
                            Tool("trash", L10n.t("timetrack.browser_excluded.remove", lang: lang), side: 22) {
                                TimeTrackerBroker.shared.removeExcludedBrowserContextApp(entry)
                                excludedApps = TimeTrackerBroker.shared.currentExcludedBrowserContextApps()
                                appState.showToast(L10n.t("timetrack.toast.excluded_removed", lang: lang))
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(M.over, in: M.shape(8))
                    }
                }
            }
        }
    }

    private var rulesCard: some View {
        FlagshipSectionCard(
            title: L10n.t("timetrack.section.rules", lang: lang),
            icon: "tag.fill",
            tint: FlagshipPalette.indigo
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Picker("", selection: $newRuleField) {
                        Text(L10n.t("timetrack.rules.field_bundle", lang: lang)).tag(RuleMatchField.bundleID)
                        Text(L10n.t("timetrack.rules.field_app", lang: lang)).tag(RuleMatchField.appName)
                    }
                    .labelsHidden()
                    .frame(width: 105)

                    Picker("", selection: $newRuleMode) {
                        Text(L10n.t("timetrack.rules.mode_prefix", lang: lang)).tag(RuleMatchMode.prefix)
                        Text(L10n.t("timetrack.rules.mode_exact", lang: lang)).tag(RuleMatchMode.exact)
                        Text(L10n.t("timetrack.rules.mode_word", lang: lang)).tag(RuleMatchMode.word)
                        Text(L10n.t("timetrack.rules.mode_contains", lang: lang)).tag(RuleMatchMode.contains)
                    }
                    .labelsHidden()
                    .frame(width: 95)

                    TextField(
                        L10n.t(
                            newRuleField == .bundleID
                                ? "timetrack.rules.pattern_bundle_placeholder"
                                : "timetrack.rules.pattern_app_placeholder",
                            lang: lang
                        ),
                        text: $newRulePattern
                    )
                    .textFieldStyle(.roundedBorder)
                }

                HStack(spacing: 6) {
                    TextField(L10n.t("timetrack.sessions.project_placeholder", lang: lang), text: $newRuleProjectTag)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 150)

                    Picker("", selection: $newRuleCategory) {
                        ForEach(ActivityCategory.allCases) { c in
                            Text(categoryTitle(c)).tag(c)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 165)

                    Spacer()

                    Action("plus", L10n.t("timetrack.rules.add", lang: lang), kind: .primary) {
                        let pat = newRulePattern.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !pat.isEmpty else { return }
                        let tag = L10nTimeTrackTables.storedProjectTag(from: newRuleProjectTag, lang: lang)
                        let rule = AppCategoryRule(
                            matchField: newRuleField,
                            matchMode: newRuleMode,
                            pattern: pat,
                            category: newRuleCategory,
                            projectTag: tag.isEmpty ? "기본" : tag
                        )
                        rules.insert(rule, at: 0)
                        TimeTrackerBroker.shared.setRules(rules)
                        newRulePattern = ""
                        newRuleProjectTag = ""
                        reapplyPreview = nil
                        appState.showToast(L10n.t("timetrack.toast.rule_saved", lang: lang))
                    }
                }

                ForEach(Array(rules.prefix(8).enumerated()), id: \.element.id) { idx, rule in
                    HStack(spacing: 6) {
                        Text("\(idx + 1).")
                            .font(M.Fonts.mono(10))
                            .foregroundStyle(M.sub)
                            .frame(width: 18, alignment: .trailing)
                        Text(rule.effectivePattern)
                            .font(M.Fonts.mono(10.5))
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
                        StatusPill(label: categoryTitle(rule.category), tone: .neutral)
                        Text(L10nTimeTrackTables.projectTitle(for: rule.projectTag, lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .lineLimit(1)
                        Spacer()
                        Tool("chevron.up", L10n.t("timetrack.rules.move_up", lang: lang), side: 22) {
                            guard idx > 0 else { return }
                            TimeTrackerBroker.shared.moveRule(fromIndex: idx, toIndex: idx - 1)
                            rules = TimeTrackerBroker.shared.currentRules()
                            reapplyPreview = nil
                        }
                        Tool("chevron.down", L10n.t("timetrack.rules.move_down", lang: lang), side: 22) {
                            guard idx + 1 < rules.count else { return }
                            TimeTrackerBroker.shared.moveRule(fromIndex: idx, toIndex: idx + 1)
                            rules = TimeTrackerBroker.shared.currentRules()
                            reapplyPreview = nil
                        }
                        Tool("trash", L10n.t("timetrack.rules.delete", lang: lang), side: 22) {
                            rules.removeAll { $0.id == rule.id }
                            TimeTrackerBroker.shared.setRules(rules)
                            reapplyPreview = nil
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(M.over, in: M.shape(8))
                }

                HStack(spacing: 8) {
                    Action("eye", L10n.t("timetrack.rules.preview", lang: lang), kind: .soft) {
                        reapplyPreview = TimeTrackerBroker.shared.previewReapplyRules()
                    }
                    Action("arrow.triangle.2.circlepath", L10n.t("timetrack.rules.apply", lang: lang), kind: .soft) {
                        let count = TimeTrackerBroker.shared.reapplyRulesToHistory()
                        reapplyPreview = nil
                        reloadState()
                        appState.showToast(L10n.tf("timetrack.toast.reapplied", lang: lang, count))
                    }
                    if let preview = reapplyPreview {
                        Text(
                            preview.affectedCount > 0
                                ? L10n.tf("timetrack.rules.preview_summary", lang: lang, preview.affectedCount, formatDuration(preview.affectedSeconds))
                                : L10n.t("timetrack.rules.preview_none", lang: lang)
                        )
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                    }
                    Spacer()
                }
            }
        }
    }

    // MARK: - Actions & Helpers

    private func reloadState() {
        summary = TimeTrackerBroker.shared.summarize(period: activePeriod)
        periodSessions = TimeTrackerBroker.shared.sessions(in: activePeriod)
        trackingOn = TimeTrackerBroker.shared.trackingEnabled()
        showFocusTimeInMenuBar = TimeTrackerBroker.shared.isMenuBarFocusTimeEnabled()
        browserContextOn = TimeTrackerBroker.shared.browserContextTrackingEnabled()
        excludedApps = TimeTrackerBroker.shared.currentExcludedBrowserContextApps()
        axTrusted = TimeTrackerBroker.shared.isAccessibilityPermissionGranted()
        retentionDays = TimeTrackerBroker.shared.currentRetentionDays()
        isCorrupted = TimeTrackerBroker.shared.isPersistenceProtectedDueToCorruption()
        canUndo = TimeTrackerBroker.shared.canUndo()
        rules = TimeTrackerBroker.shared.currentRules()
        calendarImportOn = TimeTrackerBroker.shared.calendarEventImportEnabled()
        if calendarImportOn {
            calendarAuthorized = PermissionCenter.shared.isGranted(.calendar)
            if calendarAuthorized {
                refreshCalendarCandidates()
            } else {
                calendarCandidates = []
                selectedCalendarEventIDs.removeAll()
            }
        } else {
            calendarCandidates = []
            selectedCalendarEventIDs.removeAll()
        }
    }

    private func setCalendarImportEnabled(_ enabled: Bool) {
        calendarImportOn = enabled
        TimeTrackerBroker.shared.setCalendarEventImportEnabled(enabled)
        guard enabled else {
            calendarCandidates = []
            selectedCalendarEventIDs.removeAll()
            return
        }
        if PermissionCenter.shared.isGranted(.calendar) {
            calendarAuthorized = true
            refreshCalendarCandidates()
        } else {
            requestCalendarPermissionAndRefresh()
        }
    }

    private func requestCalendarPermissionAndRefresh() {
        Task {
            let state = await PermissionCenter.shared.request(.calendar, prompt: true)
            await MainActor.run {
                calendarAuthorized = (state == .granted)
                if calendarAuthorized && calendarImportOn {
                    refreshCalendarCandidates()
                }
            }
        }
    }

    private func refreshCalendarCandidates() {
        guard calendarImportOn, PermissionCenter.shared.isGranted(.calendar) else {
            calendarCandidates = []
            selectedCalendarEventIDs.removeAll()
            return
        }
        let todayEvents = CalendarFocusBroker.shared.fetchTodayEvents()
        let next = TimeTrackerBroker.shared.finishedCalendarEventCandidates(events: todayEvents)
        calendarCandidates = next
        let validIDs = Set(next.map(\.id))
        selectedCalendarEventIDs = selectedCalendarEventIDs.intersection(validIDs)
    }

    private func addSelectedCalendarEvents() {
        let chosen = calendarCandidates
            .filter { selectedCalendarEventIDs.contains($0.id) }
            .map(\.event)
        guard !chosen.isEmpty else { return }
        let result = TimeTrackerBroker.shared.importCalendarEvents(chosen)
        selectedCalendarEventIDs.removeAll()
        reloadState()
        if result.addedEventCount > 0 {
            appState.showToast(
                L10n.tf("timetrack.calendar.toast_added", lang: lang, result.addedEventCount, formatDuration(result.addedSeconds))
            )
        } else {
            appState.showToast(L10n.t("timetrack.calendar.toast_none_added", lang: lang))
        }
    }

    private func shiftPeriod(by delta: Int) {
        let cal = Calendar.current
        switch granularity {
        case .day:
            anchorDate = cal.date(byAdding: .day, value: delta, to: anchorDate) ?? anchorDate
        case .week:
            anchorDate = cal.date(byAdding: .weekOfYear, value: delta, to: anchorDate) ?? anchorDate
        }
        reloadState()
    }

    private func saveManualForm() {
        let minutes = max(1, Int(draftMinutes.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 30)
        let seconds = minutes * 60
        if let editID = editingSessionID {
            _ = TimeTrackerBroker.shared.updateSession(
                id: editID,
                appName: draftAppName,
                category: draftCategory,
                projectTag: L10nTimeTrackTables.storedProjectTag(from: draftProjectTag, lang: lang),
                durationSeconds: seconds,
                note: draftNote
            )
            appState.showToast(L10n.t("timetrack.toast.session_updated", lang: lang))
        } else {
            let start = Calendar.current.isDateInToday(anchorDate)
                ? Date().addingTimeInterval(-Double(seconds))
                : Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: anchorDate) ?? anchorDate
            _ = TimeTrackerBroker.shared.addManualSession(
                appName: draftAppName,
                category: draftCategory,
                projectTag: L10nTimeTrackTables.storedProjectTag(from: draftProjectTag, lang: lang),
                startedAt: start,
                durationSeconds: seconds,
                note: draftNote
            )
            appState.showToast(L10n.t("timetrack.toast.manual_added", lang: lang))
        }
        showManualForm = false
        editingSessionID = nil
        reloadState()
    }

    private func categoryTitle(_ category: ActivityCategory) -> String {
        L10n.t("timetrack.cat.\(category.rawValue)", lang: lang)
    }

    private func formatDuration(_ sec: Int) -> String {
        let h = sec / 3600
        let m = (sec % 3600) / 60
        if h > 0 {
            return L10n.tf("timetrack.duration.hm", lang: lang, h, m)
        }
        return L10n.tf("timetrack.duration.m", lang: lang, max(0, m))
    }

    private func shortWeekday(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: lang.bcp47)
        df.dateFormat = "E"
        return df.string(from: date)
    }

    private func shortTime(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: lang.bcp47)
        df.dateStyle = .none
        df.timeStyle = .short
        return df.string(from: date)
    }
}

// MARK: - TimeTrackPopoverCompactView

struct TimeTrackPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @State private var summary = TimeTrackerBroker.shared.summarize(period: .day(Date()))

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Glyph("chart.pie.fill", 15).foregroundStyle(M.accent)
                Text(L10n.t("timetrack.popover.title", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Spacer()
                StatusPill(label: L10n.tf("timetrack.score_value", lang: lang, summary.focusScore), tone: .ok)
            }
            Text(
                L10n.tf(
                    "timetrack.popover.summary",
                    lang: lang,
                    formatDuration(summary.totalActiveSeconds),
                    formatDuration(summary.deepWorkSeconds)
                )
            )
            .font(M.Fonts.caption)
            .foregroundStyle(M.sub)
        }
        .padding(14)
        .onAppear { summary = TimeTrackerBroker.shared.summarize(period: .day(Date())) }
    }

    private func formatDuration(_ sec: Int) -> String {
        let h = sec / 3600
        let m = (sec % 3600) / 60
        if h > 0 {
            return L10n.tf("timetrack.duration.hm", lang: lang, h, m)
        }
        return L10n.tf("timetrack.duration.m", lang: lang, max(0, m))
    }
}
