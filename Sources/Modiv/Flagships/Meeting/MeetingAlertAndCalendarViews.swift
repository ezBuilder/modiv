import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - 10-Language Domain Helpers

enum MeetingL10n {
    static func presetName(_ preset: SoundscapePreset, lang: ResolvedLanguage) -> String {
        switch preset.id {
        case "deep_focus": return L10n.t("meeting.sound.preset.deep_focus", lang: lang)
        case "rainy_cafe": return L10n.t("meeting.sound.preset.rainy_cafe", lang: lang)
        case "calm_alpha": return L10n.t("meeting.sound.preset.calm_alpha", lang: lang)
        case "pure_brown": return L10n.t("meeting.sound.preset.pure_brown", lang: lang)
        case "pure_rain": return L10n.t("meeting.sound.preset.pure_rain", lang: lang)
        default: return lang == .ko ? preset.nameKo : preset.nameEn
        }
    }

    static func layerTitle(_ layer: SoundscapeLayerKind, lang: ResolvedLanguage) -> String {
        switch layer {
        case .brownNoise: return L10n.t("meeting.sound.layer.brown", lang: lang)
        case .pinkNoise: return L10n.t("meeting.sound.layer.pink", lang: lang)
        case .whiteNoise: return L10n.t("meeting.sound.layer.white", lang: lang)
        case .rain: return L10n.t("meeting.sound.layer.rain", lang: lang)
        case .binaural: return L10n.t("meeting.sound.layer.binaural", lang: lang)
        }
    }

    static func binauralLabel(_ mode: BinauralMode, lang: ResolvedLanguage) -> String {
        switch mode {
        case .gamma40: return L10n.t("meeting.sound.binaural.gamma40", lang: lang)
        case .alpha10: return L10n.t("meeting.sound.binaural.alpha10", lang: lang)
        }
    }

    static func cityName(_ slot: WorldTimezoneSlot, lang: ResolvedLanguage) -> String {
        switch slot.identifier {
        case "Asia/Seoul": return L10n.t("meeting.city.seoul", lang: lang)
        case "Asia/Tokyo": return L10n.t("meeting.city.tokyo", lang: lang)
        case "Europe/London": return L10n.t("meeting.city.london", lang: lang)
        case "America/New_York": return L10n.t("meeting.city.new_york", lang: lang)
        case "America/Los_Angeles": return L10n.t("meeting.city.san_francisco", lang: lang)
        default: return lang == .ko ? slot.cityKo : slot.cityEn
        }
    }

    static func locale(for lang: ResolvedLanguage) -> Locale {
        switch lang {
        case .ko: return Locale(identifier: "ko_KR")
        case .en: return Locale(identifier: "en_US")
        case .ja: return Locale(identifier: "ja_JP")
        case .zhHans: return Locale(identifier: "zh_Hans_CN")
        case .zhHant: return Locale(identifier: "zh_Hant_TW")
        case .es: return Locale(identifier: "es_ES")
        case .de: return Locale(identifier: "de_DE")
        case .fr: return Locale(identifier: "fr_FR")
        case .ptBR: return Locale(identifier: "pt_BR")
        case .it: return Locale(identifier: "it_IT")
        }
    }

    static func weekdaySymbols(lang: ResolvedLanguage) -> [String] {
        [
            L10n.t("meeting.weekday.sun", lang: lang),
            L10n.t("meeting.weekday.mon", lang: lang),
            L10n.t("meeting.weekday.tue", lang: lang),
            L10n.t("meeting.weekday.wed", lang: lang),
            L10n.t("meeting.weekday.thu", lang: lang),
            L10n.t("meeting.weekday.fri", lang: lang),
            L10n.t("meeting.weekday.sat", lang: lang)
        ]
    }

    static func countdownText(_ countdown: MeetingPreviewCountdown, lang: ResolvedLanguage) -> String {
        switch countdown {
        case .ongoing:
            return L10n.t("meeting.schedule.now", lang: lang)
        case .inMinutes(let mins):
            return L10n.tf("meeting.schedule.in_minutes", lang: lang, mins)
        case .inHours(let hours, let mins):
            if mins == 0 {
                return L10n.tf("meeting.schedule.in_hours", lang: lang, hours)
            }
            return L10n.tf("meeting.schedule.in_hours_minutes", lang: lang, hours, mins)
        case .inDays(let days):
            return L10n.tf("meeting.schedule.in_days", lang: lang, days)
        }
    }
}

// MARK: - Calendar Selection Card

struct MeetingCalendarSelectionCard: View {
    let calendars: [CalendarDescriptor]
    let selection: CalendarSelectionConfig
    let isAuthorized: Bool
    let lang: ResolvedLanguage
    let onToggle: (String) -> Void
    let onSelectAll: () -> Void

    var body: some View {
        let enabledCount = selection.enabledCount(in: calendars)
        let allEnabled = calendars.isEmpty || enabledCount == calendars.count

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Glyph("checklist", 13).foregroundStyle(FlagshipPalette.indigo)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("meeting.calendars.title", lang: lang))
                        .font(M.Fonts.label)
                        .fontWeight(.semibold)
                        .foregroundStyle(M.ink)
                    Text(L10n.t("meeting.calendars.subtitle", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                if !calendars.isEmpty {
                    StatusPill(
                        label: allEnabled
                            ? L10n.t("meeting.calendars.all_enabled", lang: lang)
                            : L10n.tf("meeting.calendars.count", lang: lang, enabledCount, calendars.count),
                        tone: enabledCount == 0 ? .warn : .accent
                    )
                    if !allEnabled {
                        Action("", L10n.t("meeting.calendars.select_all", lang: lang), kind: .soft, action: onSelectAll)
                    }
                }
            }

            if !isAuthorized {
                Text(L10n.t("meeting.calendars.permission_needed", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
            } else if calendars.isEmpty {
                Text(L10n.t("meeting.calendars.none_selected", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
            } else {
                FlowChipLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(calendars) { cal in
                        let enabled = selection.isEnabled(calendarID: cal.id)
                        Button {
                            onToggle(cal.id)
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Self.color(fromHex: cal.colorHex))
                                    .frame(width: 7, height: 7)
                                Text(cal.title)
                                    .font(M.Fonts.caption)
                                    .fontWeight(enabled ? .semibold : .regular)
                                    .foregroundStyle(enabled ? M.selectedInk : M.sub)
                                    .lineLimit(1)
                                Glyph(enabled ? "checkmark" : "minus", 9)
                                    .foregroundStyle(enabled ? M.selectedInk : M.quiet)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(enabled ? M.selectedRow : M.over, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                if enabledCount == 0 {
                    Text(L10n.t("meeting.calendars.none_selected", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.warn)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(M.card, in: M.shape(14))
        .overlay(M.shape(14).strokeBorder(M.raised, lineWidth: 1))
    }

    private static func color(fromHex hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return M.accent
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}

// MARK: - Pre-Meeting Floating Alert Overlay (Single & Simultaneous Multi-Meeting)

struct MeetingAlertOverlayView: View {
    let events: [CalendarMeetingEvent]
    let lang: ResolvedLanguage
    let onJoin: (CalendarMeetingEvent) -> Void
    let onSnooze: (CalendarMeetingEvent) -> Void
    let onDismiss: (CalendarMeetingEvent) -> Void
    let onDismissAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if events.count <= 1, let event = events.first {
                singleEventBody(event)
            } else {
                multiEventBody
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .crystal(.floating, 24)
    }

    private func singleEventBody(_ event: CalendarMeetingEvent) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Glyph("bell.badge.fill", 20)
                    .foregroundStyle(M.warn)
                    .frame(width: 40, height: 40)
                    .background(M.warn.opacity(0.16), in: M.shape(12))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("meeting.alert.starting_soon", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.warn)
                    Text(event.title)
                        .font(M.Fonts.heading)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Tool("xmark", "Esc", side: 26, action: { onDismiss(event) })
            }

            HStack(spacing: 8) {
                if let link = event.meetingLink {
                    StatusPill(label: link.platformName, icon: link.iconSymbol, tone: .ok)
                }
                StatusPill(label: event.calendarName, tone: .neutral)
                Spacer()
                KeyCap(label: "Esc")
            }

            Spacer(minLength: 4)

            HStack(spacing: 8) {
                if event.meetingLink != nil {
                    Primary(title: L10n.t("meeting.alert.join_now", lang: lang), icon: "video.fill") {
                        onJoin(event)
                    }
                }
                Action("clock.arrow.circlepath", L10n.t("meeting.alert.snooze_5m", lang: lang), kind: .soft) {
                    onSnooze(event)
                }
                Spacer()
                Action("", L10n.t("meeting.alert.dismiss", lang: lang), kind: .plain) {
                    onDismiss(event)
                }
            }
        }
    }

    private var multiEventBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Glyph("bell.badge.fill", 18)
                    .foregroundStyle(M.warn)
                    .frame(width: 36, height: 36)
                    .background(M.warn.opacity(0.16), in: M.shape(10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tf("meeting.alert.multiple_starting", lang: lang, events.count))
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    Text(L10n.t("meeting.alert.starting_soon", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.warn)
                }
                Spacer(minLength: 8)
                Action("", L10n.t("meeting.alert.dismiss_all", lang: lang), kind: .plain, action: onDismissAll)
                KeyCap(label: "Esc")
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 8) {
                    ForEach(events) { event in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text(event.title)
                                    .font(M.Fonts.body)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                Text(Self.timeString(event.startDate))
                                    .font(M.Fonts.metric)
                                    .foregroundStyle(M.sub)
                            }
                            HStack(spacing: 6) {
                                if let link = event.meetingLink {
                                    StatusPill(label: link.platformName, icon: link.iconSymbol, tone: .ok)
                                }
                                StatusPill(label: event.calendarName, tone: .neutral)
                                Spacer(minLength: 4)
                                if event.meetingLink != nil {
                                    Primary(title: L10n.t("meeting.alert.join_now", lang: lang), icon: "video.fill") {
                                        onJoin(event)
                                    }
                                }
                                Action("clock.arrow.circlepath", L10n.t("meeting.alert.snooze_5m", lang: lang), kind: .soft) {
                                    onSnooze(event)
                                }
                                Tool("xmark", L10n.t("meeting.alert.dismiss", lang: lang), side: 24) {
                                    onDismiss(event)
                                }
                            }
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(M.over, in: M.shape(12))
                    }
                }
            }
        }
    }

    private static func timeString(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt.string(from: date)
    }
}


// MARK: - Opt-In Menu Bar Next-Event Preview Card (Default Off, Borderless, No Green, No Emoji)

struct MeetingMenuBarPreviewCard: View {
    let isEnabled: Bool
    let isAuthorized: Bool
    let previewText: String
    let lang: ResolvedLanguage
    let onToggle: (Bool) -> Void
    let onRequestAccess: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Glyph("menubar.rectangle", 13).foregroundStyle(FlagshipPalette.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("meeting.menubar_preview.title", lang: lang))
                        .font(M.Fonts.label)
                        .fontWeight(.semibold)
                        .foregroundStyle(M.ink)
                    Text(L10n.t("meeting.menubar_preview.subtitle", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                StatusPill(label: L10n.t("meeting.menubar_preview.local_only", lang: lang), tone: .neutral)
            }

            FlagshipToggleRow(
                icon: "calendar.badge.clock",
                tint: FlagshipPalette.indigo,
                title: L10n.t("meeting.menubar_preview.toggle", lang: lang),
                isOn: Binding(get: { isEnabled }, set: { onToggle($0) })
            )

            if !isAuthorized {
                HStack(spacing: 8) {
                    Glyph("lock.shield", 12).foregroundStyle(M.warn)
                    Text(L10n.t("meeting.menubar_preview.permission_needed", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(2)
                    Spacer(minLength: 6)
                    Action("hand.raised.fill", L10n.t("meeting.calendars.button", lang: lang), kind: .soft, action: onRequestAccess)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(M.over, in: M.shape(10))
            } else if !isEnabled {
                Text(L10n.t("meeting.menubar_preview.default_off_hint", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.quiet)
            } else if !previewText.isEmpty {
                HStack(spacing: 6) {
                    Glyph("clock", 11).foregroundStyle(M.accent)
                    Text(previewText)
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(M.selectedRow, in: M.shape(9))
            } else {
                Text(L10n.t("meeting.today_schedule.empty", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.quiet)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(M.card, in: M.shape(14))
    }
}

// MARK: - Today's Schedule List (Popover / Menu Bar Click)

struct MeetingTodayScheduleListView: View {
    let events: [CalendarMeetingEvent]
    let isAuthorized: Bool
    let lang: ResolvedLanguage
    let onJoin: (CalendarMeetingEvent) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Glyph("calendar.day.timeline.left", 12).foregroundStyle(FlagshipPalette.primary)
                Text(L10n.t("meeting.today_schedule.title", lang: lang))
                    .font(M.Fonts.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                Spacer(minLength: 6)
                if isAuthorized {
                    StatusPill(
                        label: L10n.tf("meeting.today_schedule.count", lang: lang, events.count),
                        tone: events.isEmpty ? .neutral : .accent
                    )
                }
            }

            if !isAuthorized {
                Text(L10n.t("meeting.menubar_preview.permission_needed", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .padding(.vertical, 6)
            } else if events.isEmpty {
                Text(L10n.t("meeting.today_schedule.empty", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .padding(.vertical, 6)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 5) {
                        ForEach(events) { ev in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ev.title)
                                        .font(M.Fonts.caption)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(M.ink)
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        Text(
                                            MeetingMenuBarPreviewLogic.timeRangeText(
                                                for: ev,
                                                allDayLabel: L10n.t("meeting.schedule.all_day", lang: lang)
                                            )
                                        )
                                        .font(M.Fonts.caption.monospacedDigit())
                                        .foregroundStyle(M.sub)
                                        Text(ev.calendarName)
                                            .font(M.Fonts.caption)
                                            .foregroundStyle(M.quiet)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 6)
                                if ev.isAllDay {
                                    StatusPill(label: L10n.t("meeting.schedule.all_day", lang: lang), tone: .neutral)
                                } else if ev.meetingLink != nil {
                                    Action("video.fill", L10n.t("meeting.schedule.join", lang: lang), kind: .soft) {
                                        onJoin(ev)
                                    }
                                } else if let cd = MeetingPreviewCountdown.compute(
                                    startDate: ev.startDate,
                                    endDate: ev.endDate,
                                    now: Date()
                                ) {
                                    Text(MeetingL10n.countdownText(cd, lang: lang))
                                        .font(M.Fonts.caption.monospacedDigit())
                                        .foregroundStyle(cd == .ongoing ? M.warn : M.sub)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(M.card, in: M.shape(9))
                        }
                    }
                }
                .frame(maxHeight: 170)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(M.over, in: M.shape(13))
    }
}
