import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// Stage 2B Flagship #10 Studio Module (`modiv.meeting`).
@MainActor
public struct MeetingFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.meetingID

    public init() {}

    public func makeHubStudioView(
        host: PluginHost,
        appState: ModivAppState,
        availableWidth: CGFloat
    ) -> AnyView {
        AnyView(
            MeetingHubStudioView(
                store: MeetingStudioStore.shared,
                host: host,
                appState: appState,
                availableWidth: availableWidth
            )
        )
    }

    public func makePopoverCompactView(
        host: PluginHost,
        appState: ModivAppState
    ) -> AnyView {
        AnyView(
            MeetingPopoverCompactView(
                store: MeetingStudioStore.shared,
                host: host,
                appState: appState
            )
        )
    }

    public func liveMenuBarSummary() -> String {
        MeetingStudioStore.shared.menuBarBadgeText()
    }

    public func estimatedMemoryBytes() -> UInt64 {
        let base: UInt64 = 128 * 1024
        let audioBytes: UInt64 = SoundscapeEngine.shared.isPlaying ? 512 * 1024 : 0
        return base + audioBytes
    }

    public func activate(host: PluginHost) {
        MeetingStudioStore.shared.activate(host: host)
    }

    public func suspend() {
        MeetingStudioStore.shared.suspend()
    }

    public func teardown() {
        MeetingStudioStore.shared.teardown()
    }
}

// MARK: - Observable Store

@MainActor
final class MeetingStudioStore: ObservableObject {
    static let shared = MeetingStudioStore()

    // Calendar & Meetings
    @Published var isCalendarAuthorized: Bool = false
    @Published var availableCalendars: [CalendarDescriptor] = []
    @Published var calendarSelection: CalendarSelectionConfig = .allEnabled
    @Published var displayedMonth: Date = Date()
    @Published var selectedDate: Date = Date()
    @Published var monthEvents: [CalendarMeetingEvent] = []
    @Published var upcomingEvents: [CalendarMeetingEvent] = []
    @Published var todayEvents: [CalendarMeetingEvent] = []
    @Published var menuBarPreviewEnabled: Bool = MeetingMenuBarPreviewLogic.defaultPreviewEnabled
    @Published var quickEventInput: String = ""
    @Published var alertLeadMinutes: Int = 1
    @Published var activeAlertEvents: [CalendarMeetingEvent] = []

    // Timezones
    @Published var timezoneSlots: [WorldTimezoneSlot] = WorldTimezoneSlot.defaults
    @Published var timezoneOffsetMinutes: Double = 0

    // Deep Work Pomodoro
    @Published var focusPhase: FocusPhase = .idle
    @Published var focusDurationMinutes: Int = 25
    @Published var breakDurationMinutes: Int = 5
    @Published var remainingSeconds: Int = 25 * 60
    @Published var distractionApps: [DistractionAppItem] = DistractionAppItem.defaults
    @Published var heatmapDays: [FocusHeatmapDay] = []
    @Published var recentSessions: [FocusSessionRecord] = []

    // On-device DSP Soundscape
    @Published var soundscapeConfig: SoundscapeMixConfig = .deepFocus
    @Published var soundscapePlaying: Bool = false
    @Published var autoFadeInOnFocus: Bool = true
    @Published var autoFadeOutOnJoin: Bool = true

    private weak var boundHost: PluginHost?
    private weak var lastAppState: ModivAppState?
    private var isActive: Bool = false
    private var pomodoroTimer: Timer?
    private var sessionStartedAt: Date?

    private init() {}

    func activate(host: PluginHost) {
        boundHost = host
        if let dirs = try? host.vault.ensurePluginVault(pluginID: FlagshipCatalog.meetingID) {
            CalendarFocusBroker.shared.configureVault(dataDirectory: dirs.data)
        }
        loadPreferences(from: host)

        CalendarFocusBroker.shared.onEventsChanged = { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshCalendar()
            }
        }
        CalendarFocusBroker.shared.onPreMeetingAlerts = { [weak self] events in
            Task { @MainActor [weak self] in
                self?.presentPreMeetingOverlay(events: events)
            }
        }
        CalendarFocusBroker.shared.onPreMeetingAlert = { [weak self] event in
            Task { @MainActor [weak self] in
                self?.presentPreMeetingOverlay(events: [event])
            }
        }
        CalendarFocusBroker.shared.startObserving()
        isActive = true
        refreshCalendar()
        refreshFocusHistory()
    }

    func suspend() {
        isActive = false
        CalendarFocusBroker.shared.stopObserving()
        pomodoroTimer?.invalidate()
        pomodoroTimer = nil
        if SoundscapeEngine.shared.isPlaying {
            SoundscapeEngine.shared.stop(fadeOutSeconds: 0.4)
            soundscapePlaying = false
        }
        activeAlertEvents = []
        OverlayPanelManager.shared.hide(slot: .meetingAlert)
    }

    func teardown() {
        isActive = false
        pomodoroTimer?.invalidate()
        pomodoroTimer = nil
        CalendarFocusBroker.shared.teardown()
        SoundscapeEngine.shared.teardown()
        activeAlertEvents = []
        OverlayPanelManager.shared.hide(slot: .meetingAlert)
        soundscapePlaying = false
        availableCalendars = []
        upcomingEvents = []
        monthEvents = []
        heatmapDays = []
        recentSessions = []
        boundHost = nil
    }

    func ensureActivated(host: PluginHost, appState: ModivAppState) {
        lastAppState = appState
        if !isActive || boundHost !== host {
            activate(host: host)
        }
    }

    // MARK: - Calendar & Quick Event

    func refreshCalendar() {
        isCalendarAuthorized = CalendarFocusBroker.shared.isCalendarAuthorized()
        guard isCalendarAuthorized else {
            availableCalendars = []
            upcomingEvents = []
            todayEvents = []
            monthEvents = []
            return
        }
        let calendars = CalendarFocusBroker.shared.availableCalendars()
        availableCalendars = calendars
        var updatedSelection = calendarSelection
        if updatedSelection.reconcile(availableCalendarIDs: Set(calendars.map(\.id))) {
            calendarSelection = updatedSelection
            CalendarFocusBroker.shared.calendarSelection = updatedSelection
            saveJSONKV(key: "calendar_selection_json", value: updatedSelection)
        } else {
            CalendarFocusBroker.shared.calendarSelection = calendarSelection
        }
        upcomingEvents = CalendarFocusBroker.shared.fetchUpcomingEvents(hoursAhead: 48)
        todayEvents = CalendarFocusBroker.shared.fetchTodayEvents()
        monthEvents = CalendarFocusBroker.shared.fetchMonthEvents(containing: displayedMonth)
    }

    func toggleCalendarSelection(calendarID: String) {
        var next = calendarSelection
        let currentlyEnabled = next.isEnabled(calendarID: calendarID)
        next.setEnabled(!currentlyEnabled, for: calendarID)
        calendarSelection = next
        CalendarFocusBroker.shared.calendarSelection = next
        saveJSONKV(key: "calendar_selection_json", value: next)
        refreshCalendar()
    }

    func selectAllCalendars() {
        var next = calendarSelection
        next.enableAll()
        calendarSelection = next
        CalendarFocusBroker.shared.calendarSelection = next
        saveJSONKV(key: "calendar_selection_json", value: next)
        refreshCalendar()
    }

    func requestCalendarAccess() {
        Task { @MainActor [weak self] in
            _ = await CalendarFocusBroker.shared.requestCalendarAccess()
            CalendarFocusBroker.shared.startObserving()
            self?.refreshCalendar()
        }
    }

    func shiftMonth(by delta: Int) {
        if let next = Calendar.current.date(byAdding: .month, value: delta, to: displayedMonth) {
            displayedMonth = next
            refreshCalendar()
        }
    }

    func events(on day: Date) -> [CalendarMeetingEvent] {
        let cal = Calendar.current
        return monthEvents.filter { cal.isDate($0.startDate, inSameDayAs: day) }
    }

    func submitQuickEvent(appState: ModivAppState) {
        let trimmed = quickEventInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let result = CalendarFocusBroker.shared.createQuickEvent(from: trimmed)
        let lang = appState.lang
        if result.saved, let parsed = result.parsed {
            quickEventInput = ""
            refreshCalendar()
            appState.showToast(L10n.tf("meeting.toast.event_added", lang: lang, parsed.title))
        } else if let parsed = result.parsed, result.error == "calendar_permission_required" {
            appState.showToast(L10n.tf("meeting.toast.event_parsed_no_perm", lang: lang, parsed.title))
        } else {
            appState.showToast(L10n.t("meeting.toast.parse_failed", lang: lang))
        }
    }

    func join(_ event: CalendarMeetingEvent, appState: ModivAppState) {
        let opened = CalendarFocusBroker.shared.joinMeeting(event)
        soundscapePlaying = SoundscapeEngine.shared.isPlaying
        let lang = appState.lang
        if opened {
            let platform = event.meetingLink?.platformName ?? L10n.t("meeting.toast.meeting_fallback", lang: lang)
            appState.showToast(L10n.tf("meeting.toast.joining", lang: lang, platform))
        }
    }

    // MARK: - 1-Minute Pre-Meeting Alert Overlay

    func presentPreMeetingOverlay(events: [CalendarMeetingEvent]) {
        guard !events.isEmpty else { return }
        activeAlertEvents = MeetingAlertBatchMerger.merge(existing: activeAlertEvents, incoming: events)
        renderPreMeetingOverlay()
    }

    func presentPreMeetingOverlay(event: CalendarMeetingEvent) {
        presentPreMeetingOverlay(events: [event])
    }

    private func renderPreMeetingOverlay() {
        guard !activeAlertEvents.isEmpty else {
            OverlayPanelManager.shared.hide(slot: .meetingAlert)
            return
        }
        let lang = lastAppState?.lang ?? .en
        let currentBatch = activeAlertEvents
        let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let width: CGFloat = currentBatch.count > 1 ? 500 : 460
        let height: CGFloat = currentBatch.count > 1
            ? min(440, 118 + CGFloat(currentBatch.count) * 104)
            : 232
        let frame = CGRect(
            x: screenFrame.midX - width / 2,
            y: screenFrame.midY - height / 2 + 80,
            width: width,
            height: height
        )
        OverlayPanelManager.shared.show(
            slot: .meetingAlert,
            frame: frame,
            appearance: lastAppState?.nsAppearance,
            activates: true,
            ignoresMouseEvents: false,
            onEscape: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.dismissAllActiveAlerts()
                }
            }
        ) {
            MeetingAlertOverlayView(
                events: currentBatch,
                lang: lang,
                onJoin: { [weak self] ev in
                    _ = CalendarFocusBroker.shared.joinMeeting(ev)
                    self?.dismissSingleAlert(ev)
                },
                onSnooze: { [weak self] ev in
                    self?.snoozeSingleAlert(ev)
                },
                onDismiss: { [weak self] ev in
                    self?.dismissSingleAlert(ev)
                },
                onDismissAll: { [weak self] in
                    self?.dismissAllActiveAlerts()
                }
            )
        }
    }

    private func dismissSingleAlert(_ event: CalendarMeetingEvent) {
        CalendarFocusBroker.shared.dismissAlert(event: event)
        activeAlertEvents = MeetingAlertBatchMerger.removing(event: event, from: activeAlertEvents)
        renderPreMeetingOverlay()
    }

    private func snoozeSingleAlert(_ event: CalendarMeetingEvent) {
        CalendarFocusBroker.shared.snoozeAlert(event: event, minutes: 5)
        activeAlertEvents = MeetingAlertBatchMerger.removing(event: event, from: activeAlertEvents)
        renderPreMeetingOverlay()
    }

    private func dismissAllActiveAlerts() {
        for ev in activeAlertEvents {
            CalendarFocusBroker.shared.dismissAlert(event: ev)
        }
        activeAlertEvents = []
        OverlayPanelManager.shared.hide(slot: .meetingAlert)
    }

    func previewPreMeetingAlert() {
        let lang = lastAppState?.lang ?? .en
        let sample = upcomingEvents.first ?? CalendarMeetingEvent(
            id: "preview-\(UUID().uuidString)",
            title: L10n.t("meeting.alert.sample_title", lang: lang),
            startDate: Date().addingTimeInterval(60),
            endDate: Date().addingTimeInterval(1860),
            calendarName: "Modiv",
            meetingLink: ParsedMeetingLink(url: "https://meet.google.com/abc-defg-hij", platformName: "Google Meet", iconSymbol: "video.badge.checkmark")
        )
        presentPreMeetingOverlay(events: [sample])
    }

    // MARK: - Pomodoro Engine

    var formattedRemainingTime: String {
        let clamped = max(0, remainingSeconds)
        let m = clamped / 60
        let s = clamped % 60
        return String(format: "%02d:%02d", m, s)
    }

    var pomodoroProgress: Double {
        let total = max(1, (focusPhase == .onBreak ? breakDurationMinutes : focusDurationMinutes) * 60)
        return min(1.0, max(0.0, 1.0 - (Double(remainingSeconds) / Double(total))))
    }

    func selectFocusPreset(minutes: Int) {
        focusDurationMinutes = minutes
        breakDurationMinutes = minutes >= 90 ? 15 : (minutes >= 50 ? 10 : 5)
        if focusPhase == .idle || focusPhase == .awaitingReflection {
            remainingSeconds = focusDurationMinutes * 60
        }
    }

    func startPomodoro(appState: ModivAppState) {
        if focusPhase == .idle || focusPhase == .awaitingReflection {
            remainingSeconds = focusDurationMinutes * 60
            sessionStartedAt = Date()
            _ = hideEnabledDistractionApps()
            if autoFadeInOnFocus {
                SoundscapeEngine.shared.updateConfig(soundscapeConfig)
                SoundscapeEngine.shared.fadeInForFocus()
                soundscapePlaying = SoundscapeEngine.shared.isPlaying
            }
        }
        focusPhase = .focusing
        startTickTimer()
    }

    func pausePomodoro() {
        pomodoroTimer?.invalidate()
        pomodoroTimer = nil
        if focusPhase == .focusing || focusPhase == .onBreak {
            focusPhase = .paused
        }
    }

    func resetPomodoro() {
        pomodoroTimer?.invalidate()
        pomodoroTimer = nil
        focusPhase = .idle
        remainingSeconds = focusDurationMinutes * 60
        sessionStartedAt = nil
    }

    func completeSessionNow() {
        pomodoroTimer?.invalidate()
        pomodoroTimer = nil
        focusPhase = .awaitingReflection
        remainingSeconds = 0
    }

    func saveReflection(category: String, note: String) {
        let start = sessionStartedAt ?? Date().addingTimeInterval(Double(-focusDurationMinutes * 60))
        let elapsedMin = max(1, Int(round(Date().timeIntervalSince(start) / 60.0)))
        let recordedMin = min(max(elapsedMin, 1), focusDurationMinutes)
        _ = CalendarFocusBroker.shared.recordFocusSession(
            startedAt: start,
            durationMinutes: recordedMin,
            category: category,
            reflection: note
        )
        refreshFocusHistory()
        focusPhase = .onBreak
        remainingSeconds = breakDurationMinutes * 60
        startTickTimer()
    }

    func refreshFocusHistory() {
        heatmapDays = CalendarFocusBroker.shared.focusHeatmap(days: 28)
        recentSessions = CalendarFocusBroker.shared.listFocusSessions()
    }

    func toggleDistractionApp(bundleID: String) {
        if let idx = distractionApps.firstIndex(where: { $0.bundleID == bundleID }) {
            distractionApps[idx].enabled.toggle()
            saveJSONKV(key: "distraction_apps_json", value: distractionApps)
        }
    }

    @discardableResult
    func hideEnabledDistractionApps() -> Int {
        let targets = distractionApps.filter(\.enabled).map(\.bundleID)
        return CalendarFocusBroker.shared.hideDistractionApps(bundleIDs: targets)
    }

    private func startTickTimer() {
        pomodoroTimer?.invalidate()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickPomodoro()
            }
        }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        pomodoroTimer = t
    }

    private func tickPomodoro() {
        guard focusPhase == .focusing || focusPhase == .onBreak else { return }
        if remainingSeconds > 1 {
            remainingSeconds -= 1
        } else {
            pomodoroTimer?.invalidate()
            pomodoroTimer = nil
            remainingSeconds = 0
            if focusPhase == .focusing {
                focusPhase = .awaitingReflection
            } else {
                focusPhase = .idle
                remainingSeconds = focusDurationMinutes * 60
            }
        }
    }

    // MARK: - Soundscape Controls

    func toggleSoundscape() {
        if SoundscapeEngine.shared.isPlaying {
            SoundscapeEngine.shared.stop(fadeOutSeconds: 0.7)
            soundscapePlaying = false
        } else {
            SoundscapeEngine.shared.updateConfig(soundscapeConfig)
            soundscapePlaying = SoundscapeEngine.shared.start(fadeInSeconds: 1.0)
        }
    }

    func applySoundscapePreset(_ preset: SoundscapePreset) {
        soundscapeConfig = preset.config
        SoundscapeEngine.shared.updateConfig(preset.config)
        saveJSONKV(key: "soundscape_mix_json", value: soundscapeConfig)
    }

    func updateMasterVolume(_ volume: Double) {
        soundscapeConfig.masterVolume = min(1.0, max(0.0, volume))
        SoundscapeEngine.shared.setMasterVolume(soundscapeConfig.masterVolume)
        saveJSONKV(key: "soundscape_mix_json", value: soundscapeConfig)
    }

    func updateLayerGain(_ gain: Double, for layer: SoundscapeLayerKind) {
        soundscapeConfig.setGain(gain, for: layer)
        SoundscapeEngine.shared.setLayerGain(gain, for: layer)
        saveJSONKV(key: "soundscape_mix_json", value: soundscapeConfig)
    }

    func updateBinauralMode(_ mode: BinauralMode) {
        soundscapeConfig.binauralMode = mode
        SoundscapeEngine.shared.setBinauralMode(mode)
        saveJSONKV(key: "soundscape_mix_json", value: soundscapeConfig)
    }

    func setAutoFadeInOnFocus(_ on: Bool) {
        autoFadeInOnFocus = on
        CalendarFocusBroker.shared.autoFadeInSoundscapeOnFocus = on
        try? boundHost?.vault.setKV(pluginID: FlagshipCatalog.meetingID, key: "auto_fade_focus", value: on ? "true" : "false")
    }

    func setAutoFadeOutOnJoin(_ on: Bool) {
        autoFadeOutOnJoin = on
        CalendarFocusBroker.shared.autoFadeOutSoundscapeOnJoin = on
        try? boundHost?.vault.setKV(pluginID: FlagshipCatalog.meetingID, key: "auto_fade_join", value: on ? "true" : "false")
    }

    func setMenuBarPreviewEnabled(_ on: Bool) {
        menuBarPreviewEnabled = on
        try? boundHost?.vault.setKV(
            pluginID: FlagshipCatalog.meetingID,
            key: MeetingMenuBarPreviewLogic.menuBarPreviewKVKey,
            value: on ? "true" : "false"
        )
    }

    func nextEventPreviewText(now: Date = Date()) -> String {
        let combined = MeetingMenuBarPreviewLogic.deduplicate(todayEvents + upcomingEvents)
        return MeetingMenuBarPreviewLogic.menuBarBadgeText(
            enabled: menuBarPreviewEnabled,
            isAuthorized: isCalendarAuthorized,
            events: combined,
            selection: calendarSelection,
            now: now
        )
    }

    // MARK: - Menu Bar Summary (<= 24 chars, Next Event Preview Default Off)

    func menuBarBadgeText() -> String {
        if focusPhase == .focusing {
            return "\(formattedRemainingTime) Focus"
        }
        if focusPhase == .onBreak {
            return "\(formattedRemainingTime) Break"
        }
        if menuBarPreviewEnabled {
            let preview = nextEventPreviewText()
            if !preview.isEmpty { return preview }
        }
        return soundscapePlaying ? "Soundscape On" : ""
    }

    // MARK: - Vault KV Persistence (Zero UserDefaults)

    private func loadPreferences(from host: PluginHost) {
        if let raw = try? host.vault.getKV(pluginID: FlagshipCatalog.meetingID, key: "soundscape_mix_json"),
           let data = raw.data(using: .utf8),
           let cfg = try? JSONDecoder().decode(SoundscapeMixConfig.self, from: data) {
            soundscapeConfig = cfg
            SoundscapeEngine.shared.updateConfig(cfg)
        }
        if let raw = try? host.vault.getKV(pluginID: FlagshipCatalog.meetingID, key: "distraction_apps_json") {
            let res = ResilientListDecoder.decodeList(
                DistractionAppItem.self,
                from: raw,
                isValid: { !$0.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            )
            if res.hasLoss {
                try? host.vault.setKV(
                    pluginID: FlagshipCatalog.meetingID,
                    key: ResilientPersistenceGuard.backupKVKey(for: "distraction_apps_json"),
                    value: raw
                )
            }
            if !res.isCorrupted {
                distractionApps = res.items
            }
        }
        if let raw = try? host.vault.getKV(pluginID: FlagshipCatalog.meetingID, key: "alert_lead_minutes"),
           let mins = Int(raw) {
            alertLeadMinutes = max(1, min(15, mins))
            CalendarFocusBroker.shared.alertLeadMinutes = alertLeadMinutes
        }
        if let raw = try? host.vault.getKV(pluginID: FlagshipCatalog.meetingID, key: "auto_fade_focus") {
            autoFadeInOnFocus = (raw != "false")
            CalendarFocusBroker.shared.autoFadeInSoundscapeOnFocus = autoFadeInOnFocus
        }
        if let raw = try? host.vault.getKV(pluginID: FlagshipCatalog.meetingID, key: "auto_fade_join") {
            autoFadeOutOnJoin = (raw != "false")
            CalendarFocusBroker.shared.autoFadeOutSoundscapeOnJoin = autoFadeOutOnJoin
        }
        if let raw = try? host.vault.getKV(pluginID: FlagshipCatalog.meetingID, key: "calendar_selection_json"),
           let data = raw.data(using: .utf8),
           let cfg = try? JSONDecoder().decode(CalendarSelectionConfig.self, from: data) {
            calendarSelection = cfg
            CalendarFocusBroker.shared.calendarSelection = cfg
        } else {
            calendarSelection = .allEnabled
            CalendarFocusBroker.shared.calendarSelection = .allEnabled
        }
        if let raw = try? host.vault.getKV(pluginID: FlagshipCatalog.meetingID, key: MeetingMenuBarPreviewLogic.menuBarPreviewKVKey) {
            menuBarPreviewEnabled = (raw == "true")
        } else {
            menuBarPreviewEnabled = MeetingMenuBarPreviewLogic.defaultPreviewEnabled
        }
    }

    private func saveJSONKV<T: Encodable>(key: String, value: T) {
        guard let data = try? JSONEncoder().encode(value),
              let str = String(data: data, encoding: .utf8) else { return }
        try? boundHost?.vault.setKV(pluginID: FlagshipCatalog.meetingID, key: key, value: str)
    }
}

// MARK: - Main Hub Studio View

struct MeetingHubStudioView: View {
    @ObservedObject var store: MeetingStudioStore
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    private var lang: ResolvedLanguage { appState.lang }
    private var twoColumns: Bool { availableWidth >= 860 }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                quickEventBar

                if !store.isCalendarAuthorized {
                    FlagshipPermissionBanner(kind: .calendar, lang: appState.lang) {
                        store.requestCalendarAccess()
                    }
                }

                if twoColumns {
                    HStack(alignment: .top, spacing: 14) {
                        calendarAndTimezoneColumn
                            .frame(maxWidth: .infinity)
                        FocusSoundscapeView(store: store, appState: appState)
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    calendarAndTimezoneColumn
                    FocusSoundscapeView(store: store, appState: appState)
                }
            }
            .padding(.bottom, 16)
        }
        .onAppear { store.ensureActivated(host: host, appState: appState) }
    }

    // MARK: - Natural Language Quick Event Bar

    private var quickEventBar: some View {
        // 예시 문구가 잘리지 않게, 한 줄에 다 들어가지 않으면 입력칸을 윗줄로 올린다.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                quickEventField
                    .frame(minWidth: 420, idealWidth: 420, maxWidth: .infinity)
                quickEventButtons
            }
            VStack(alignment: .leading, spacing: 10) {
                quickEventField
                HStack(spacing: 10) { quickEventButtons }
            }
        }
        .padding(12)
        .elevatedCard(16)
    }

    private var quickEventField: some View {
        Field(
            hint: L10n.t("meeting.quick.hint", lang: lang),
            value: $store.quickEventInput,
            icon: "calendar.badge.plus"
        )
        .onSubmit { store.submitQuickEvent(appState: appState) }
    }

    @ViewBuilder
    private var quickEventButtons: some View {
        Primary(title: L10n.t("meeting.quick.add", lang: lang), icon: "plus") {
            store.submitQuickEvent(appState: appState)
        }

        Action("bell.badge.fill", L10n.t("meeting.action.preview_alert", lang: lang), kind: .soft) {
            store.previewPreMeetingAlert()
        }

        Tool("arrow.clockwise", L10n.t("meeting.action.refresh", lang: lang), side: 30) {
            store.refreshCalendar()
        }
    }

    // MARK: - Left Column: Mini Calendar + Calendar Selection + Upcoming Meetings + Multi-Timezone Slider

    private var calendarAndTimezoneColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            miniMonthlyCalendarCard
            MeetingCalendarSelectionCard(
                calendars: store.availableCalendars,
                selection: store.calendarSelection,
                isAuthorized: store.isCalendarAuthorized,
                lang: lang,
                onToggle: { store.toggleCalendarSelection(calendarID: $0) },
                onSelectAll: { store.selectAllCalendars() }
            )
            MeetingMenuBarPreviewCard(
                isEnabled: store.menuBarPreviewEnabled,
                isAuthorized: store.isCalendarAuthorized,
                previewText: store.nextEventPreviewText(),
                lang: lang,
                onToggle: { store.setMenuBarPreviewEnabled($0) },
                onRequestAccess: { store.requestCalendarAccess() }
            )
            upcomingMeetingsCard
            multiTimezoneSliderCard
        }
    }

    private var miniMonthlyCalendarCard: some View {
        let cal = Calendar.current
        let monthTitle = monthHeaderString(store.displayedMonth)
        let weekdaySymbols = MeetingL10n.weekdaySymbols(lang: lang)
        let days = calendarDaysForMonth(store.displayedMonth, calendar: cal)
        let gridCols = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 4), count: 7)

        return FlagshipSectionCard(
            title: monthTitle,
            icon: "calendar",
            tint: FlagshipPalette.primary,
            headerTrailing: {
                HStack(spacing: 4) {
                    Tool("chevron.left", L10n.t("meeting.calendar.prev_month", lang: lang), side: 24) { store.shiftMonth(by: -1) }
                    Action("", L10n.t("meeting.calendar.today", lang: lang), kind: .soft) {
                        store.displayedMonth = Date()
                        store.selectedDate = Date()
                        store.refreshCalendar()
                    }
                    Tool("chevron.right", L10n.t("meeting.calendar.next_month", lang: lang), side: 24) { store.shiftMonth(by: 1) }
                }
            }
        ) {
            VStack(spacing: 6) {
                LazyVGrid(columns: gridCols, spacing: 4) {
                    ForEach(weekdaySymbols, id: \.self) { sym in
                        Text(sym)
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .frame(maxWidth: .infinity)
                    }
                }

                LazyVGrid(columns: gridCols, spacing: 4) {
                    ForEach(Array(days.enumerated()), id: \.offset) { _, dateOpt in
                        if let date = dateOpt {
                            let isToday = cal.isDateInToday(date)
                            let isSelected = cal.isDate(date, inSameDayAs: store.selectedDate)
                            let hasEvents = !store.events(on: date).isEmpty
                            let dayNum = cal.component(.day, from: date)

                            Button {
                                store.selectedDate = date
                            } label: {
                                VStack(spacing: 2) {
                                    Text("\(dayNum)")
                                        .font(M.Fonts.label.monospacedDigit())
                                        .fontWeight(isToday || isSelected ? .bold : .regular)
                                        .foregroundStyle(isSelected ? M.selectedInk : (isToday ? M.accent : M.ink))
                                    Circle()
                                        .fill(hasEvents ? FlagshipPalette.secondary : Color.clear)
                                        .frame(width: 4.5, height: 4.5)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 32)
                                .background(
                                    isSelected ? M.selectedRow : (isToday ? M.accent.opacity(0.11) : Color.clear),
                                    in: M.shape(8)
                                )
                            }
                            .buttonStyle(.plain)
                        } else {
                            Color.clear.frame(height: 32)
                        }
                    }
                }
            }
        }
    }

    private var upcomingMeetingsCard: some View {
        let dayEvents = store.events(on: store.selectedDate)
        let list = dayEvents.isEmpty ? store.upcomingEvents : dayEvents

        return FlagshipSectionCard(
            title: L10n.t("meeting.schedule.title", lang: lang),
            icon: "video.fill",
            tint: FlagshipPalette.secondary,
            headerTrailing: {
                StatusPill(
                    label: L10n.tf("meeting.schedule.parsers_badge", lang: lang, MeetingLinkParser.supportedPlatformCount),
                    tone: .neutral
                )
            }
        ) {
            if list.isEmpty {
                VStack(spacing: 6) {
                    Glyph("calendar.badge.checkmark", 20).foregroundStyle(M.quiet)
                    Text(L10n.t("meeting.schedule.empty", lang: lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            } else {
                VStack(spacing: 7) {
                    ForEach(list.prefix(8)) { ev in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(timeRangeString(start: ev.startDate, end: ev.endDate, allDay: ev.isAllDay))
                                    .font(M.Fonts.metric)
                                    .foregroundStyle(ev.isOngoing() ? M.accent : M.sub)
                                Text(ev.title)
                                    .font(M.Fonts.body)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(ev.calendarName)
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.quiet)
                                    if let link = ev.meetingLink {
                                        StatusPill(label: link.platformName, icon: link.iconSymbol, tone: .ok)
                                    }
                                }
                            }
                            Spacer(minLength: 6)

                            let mins = ev.minutesUntilStart()
                            if !ev.isAllDay && mins >= 0 && mins <= 180 {
                                Text(L10n.tf("meeting.schedule.in_minutes", lang: lang, mins))
                                    .font(M.Fonts.metric)
                                    .foregroundStyle(mins <= 5 ? M.warn : M.sub)
                            }

                            if ev.meetingLink != nil {
                                Primary(title: L10n.t("meeting.schedule.join", lang: lang), icon: "video.fill") {
                                    store.join(ev, appState: appState)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(M.over, in: M.shape(11))
                    }
                }
            }
        }
    }

    private var multiTimezoneSliderCard: some View {
        let rows = CalendarFocusBroker.compareTimezones(
            slots: store.timezoneSlots,
            offsetMinutes: Int(store.timezoneOffsetMinutes),
            locale: MeetingL10n.locale(for: lang)
        )
        let hrs = store.timezoneOffsetMinutes / 60.0
        let offsetBadge = store.timezoneOffsetMinutes == 0
            ? L10n.t("meeting.tz.current_time", lang: lang)
            : String(format: "%+.1fh", hrs)

        return FlagshipSectionCard(
            title: L10n.t("meeting.tz.title", lang: lang),
            icon: "globe.asia.australia.fill",
            tint: FlagshipPalette.cyan,
            headerTrailing: {
                HStack(spacing: 6) {
                    StatusPill(label: offsetBadge, tone: store.timezoneOffsetMinutes == 0 ? .neutral : .accent)
                    if store.timezoneOffsetMinutes != 0 {
                        Action("", L10n.t("meeting.tz.reset_now", lang: lang), kind: .soft) {
                            store.timezoneOffsetMinutes = 0
                        }
                    }
                }
            }
        ) {
            VStack(spacing: 8) {
                Slider(value: $store.timezoneOffsetMinutes, in: -720...720, step: 15)
                    .tint(FlagshipPalette.cyan)

                VStack(spacing: 5) {
                    ForEach(rows) { row in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(MeetingL10n.cityName(row.slot, lang: lang))
                                    .font(M.Fonts.label)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(M.ink)
                                Text("\(row.utcOffsetLabel) · \(row.dateString)")
                                    .font(M.Fonts.caption.monospacedDigit())
                                    .foregroundStyle(M.sub)
                            }
                            Spacer()
                            if row.dayDelta != 0 {
                                Text(row.dayDelta > 0 ? "+\(row.dayDelta)d" : "\(row.dayDelta)d")
                                    .font(M.Fonts.mono(10))
                                    .foregroundStyle(M.warn)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(M.warn.opacity(0.14), in: Capsule())
                            }
                            StatusPill(
                                label: row.isWorkHours ? L10n.t("meeting.tz.work", lang: lang) : L10n.t("meeting.tz.off", lang: lang),
                                tone: row.isWorkHours ? .ok : .neutral
                            )
                            Text(row.timeString)
                                .font(.system(size: 15, weight: .bold, design: .monospaced).monospacedDigit())
                                .foregroundStyle(M.ink)
                                .frame(width: 56, alignment: .trailing)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(M.over, in: M.shape(10))
                    }
                }
            }
        }
    }

    // MARK: - Date Helpers

    private func monthHeaderString(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = MeetingL10n.locale(for: lang)
        fmt.setLocalizedDateFormatFromTemplate("yMMMM")
        return fmt.string(from: date)
    }

    private func timeRangeString(start: Date, end: Date, allDay: Bool) -> String {
        if allDay { return L10n.t("meeting.schedule.all_day", lang: lang) }
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return "\(fmt.string(from: start)) – \(fmt.string(from: end))"
    }

    private func calendarDaysForMonth(_ monthDate: Date, calendar: Calendar) -> [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: monthDate),
              let range = calendar.range(of: .day, in: .month, for: monthDate) else {
            return []
        }
        let firstWeekday = calendar.component(.weekday, from: interval.start) - 1
        var result: [Date?] = Array(repeating: nil, count: max(0, firstWeekday))
        for day in range {
            if let d = calendar.date(byAdding: .day, value: day - 1, to: interval.start) {
                result.append(d)
            }
        }
        return result
    }
}

// MARK: - Popover Compact View (376x590)

struct MeetingPopoverCompactView: View {
    @ObservedObject var store: MeetingStudioStore
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        let now = Date()
        let combinedEvents = MeetingMenuBarPreviewLogic.deduplicate(store.todayEvents + store.upcomingEvents)
        let todayList = MeetingMenuBarPreviewLogic.todaySchedule(
            events: combinedEvents,
            selection: store.calendarSelection,
            now: now
        )
        let nextTimed = MeetingMenuBarPreviewLogic.nextTimedEvent(
            events: combinedEvents,
            selection: store.calendarSelection,
            now: now
        )

        return VStack(alignment: .leading, spacing: 10) {
            if !store.isCalendarAuthorized {
                FlagshipPermissionBanner(kind: .calendar, lang: lang) {
                    store.requestCalendarAccess()
                }
            } else if let next = nextTimed {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        StatusPill(label: L10n.t("meeting.popover.up_next", lang: lang), icon: "video.fill", tone: .accent)
                        Spacer()
                        if let cd = MeetingPreviewCountdown.compute(startDate: next.startDate, endDate: next.endDate, now: now) {
                            Text(MeetingL10n.countdownText(cd, lang: lang))
                                .font(M.Fonts.metric)
                                .foregroundStyle(cd == .ongoing ? M.warn : M.sub)
                        }
                    }
                    Text(next.title)
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    if let link = next.meetingLink {
                        Primary(title: L10n.tf("meeting.schedule.join_platform", lang: lang, link.platformName), icon: link.iconSymbol) {
                            store.join(next, appState: appState)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(M.over, in: M.shape(13))
            } else {
                HStack(spacing: 8) {
                    Glyph("calendar", 15).foregroundStyle(M.sub)
                    Text(L10n.t("meeting.popover.no_upcoming", lang: lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                    Spacer()
                }
                .padding(11)
                .background(M.over, in: M.shape(12))
            }

            // Today's Schedule List (click menu bar to view)
            MeetingTodayScheduleListView(
                events: todayList,
                isAuthorized: store.isCalendarAuthorized,
                lang: lang,
                onJoin: { store.join($0, appState: appState) }
            )

            // Quick Opt-In Menu Bar Preview Toggle (Default Off)
            FlagshipToggleRow(
                icon: "menubar.rectangle",
                tint: FlagshipPalette.indigo,
                title: L10n.t("meeting.menubar_preview.toggle", lang: lang),
                isOn: Binding(
                    get: { store.menuBarPreviewEnabled },
                    set: { store.setMenuBarPreviewEnabled($0) }
                )
            )

            // Compact Pomodoro Bar
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("meeting.popover.deep_work", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    Text(store.formattedRemainingTime)
                        .font(.system(size: 20, weight: .bold, design: .monospaced).monospacedDigit())
                        .foregroundStyle(M.ink)
                }
                Spacer()
                if store.focusPhase == .focusing {
                    Action("pause.fill", L10n.t("meeting.focus.pause", lang: lang), kind: .selected) {
                        store.pausePomodoro()
                    }
                } else {
                    Primary(title: L10n.t("meeting.popover.focus_short", lang: lang), icon: "play.fill") {
                        store.startPomodoro(appState: appState)
                    }
                }
            }
            .padding(12)
            .background(M.over, in: M.shape(13))

            // On-Device Soundscape Quick Bar
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Glyph("waveform", 13).foregroundStyle(FlagshipPalette.indigo)
                    Text(L10n.t("meeting.popover.soundscape", lang: lang))
                        .font(M.Fonts.label)
                        .fontWeight(.semibold)
                    Spacer()
                    Action(
                        store.soundscapePlaying ? "stop.fill" : "play.fill",
                        store.soundscapePlaying ? L10n.t("meeting.sound.stop", lang: lang) : L10n.t("meeting.sound.play", lang: lang),
                        kind: store.soundscapePlaying ? .destructive : .selected
                    ) {
                        store.toggleSoundscape()
                    }
                }
                FlowChipLayout(spacing: 5, rowSpacing: 5) {
                    ForEach(SoundscapePreset.builtIn.prefix(4)) { preset in
                        Button {
                            store.applySoundscapePreset(preset)
                        } label: {
                            Text(MeetingL10n.presetName(preset, lang: lang))
                                .font(M.Fonts.caption)
                                .foregroundStyle(store.soundscapeConfig == preset.config ? M.selectedInk : M.sub)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(store.soundscapeConfig == preset.config ? M.selectedRow : M.card, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(12)
            .background(M.over, in: M.shape(13))

            Spacer()

            HStack {
                StatusPill(label: "0 MB DSP", tone: .ok)
                Spacer()
                Text(L10n.t("meeting.popover.video_platforms", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.quiet)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(M.cell, in: M.shape(14))
        .onAppear { store.ensureActivated(host: host, appState: appState) }
    }
}
