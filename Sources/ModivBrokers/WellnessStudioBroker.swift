import AppKit
@preconcurrency import AVFoundation
import Carbon
import CoreGraphics
import CoreMediaIO
import Foundation
import IOKit.pwr_mgt

// MARK: - Wellness Studio Models (Hand Mirror + LookAway + Klack Replacement)

public struct CameraDeviceInfo: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public enum MechanicalSwitchProfile: String, Codable, CaseIterable, Sendable, Identifiable {
    case cherryBlue
    case cherryBrown
    case topre
    case holyPanda

    public var id: String { rawValue }

    public var titleLocalizationKey: String {
        switch self {
        case .cherryBlue: return "wellness.switch.cherryBlue"
        case .cherryBrown: return "wellness.switch.cherryBrown"
        case .topre: return "wellness.switch.topre"
        case .holyPanda: return "wellness.switch.holyPanda"
        }
    }

    public var titleKo: String {
        switch self {
        case .cherryBlue: return "Cherry MX Blue"
        case .cherryBrown: return "Cherry MX Brown"
        case .topre: return "Topre"
        case .holyPanda: return "Holy Panda"
        }
    }

    public var baseFrequencyHz: Double {
        switch self {
        case .cherryBlue: return 2800
        case .cherryBrown: return 1400
        case .topre: return 420
        case .holyPanda: return 950
        }
    }
}

public enum EyeBreakPhase: String, Sendable, Equatable {
    case working
    case breakPreview
    case breakDue
    case resting
    case pausedIdle
    case deferred
}

public struct EyeBreakStateMachine: Codable, Sendable, Equatable {
    public var workIntervalSeconds: Int
    public var breakDurationSeconds: Int
    public var previewDurationSeconds: Int
    public var idlePauseThresholdSeconds: Int
    public var elapsedWorkSeconds: Int
    public var remainingPreviewSeconds: Int
    public var remainingBreakSeconds: Int
    public var completedBreaksToday: Int
    public var lastStatsDateKey: String
    public var dailyHistory: [WellnessDayStats]
    public var enabled: Bool

    private enum CodingKeys: String, CodingKey {
        case workIntervalSeconds
        case breakDurationSeconds
        case previewDurationSeconds
        case idlePauseThresholdSeconds
        case elapsedWorkSeconds
        case remainingPreviewSeconds
        case remainingBreakSeconds
        case completedBreaksToday
        case lastStatsDateKey
        case dailyHistory
        case enabled
    }

    public init(
        workIntervalSeconds: Int = 20 * 60,
        breakDurationSeconds: Int = 20,
        idlePauseThresholdSeconds: Int = 180,
        elapsedWorkSeconds: Int = 0,
        remainingBreakSeconds: Int = 0,
        completedBreaksToday: Int = 0,
        enabled: Bool = true,
        previewDurationSeconds: Int = 0,
        remainingPreviewSeconds: Int = 0,
        lastStatsDateKey: String? = nil,
        dailyHistory: [WellnessDayStats] = []
    ) {
        self.workIntervalSeconds = max(60, workIntervalSeconds)
        self.breakDurationSeconds = max(5, breakDurationSeconds)
        self.previewDurationSeconds = max(0, previewDurationSeconds)
        self.idlePauseThresholdSeconds = max(30, idlePauseThresholdSeconds)
        self.elapsedWorkSeconds = max(0, elapsedWorkSeconds)
        self.remainingPreviewSeconds = max(0, remainingPreviewSeconds)
        self.remainingBreakSeconds = max(0, remainingBreakSeconds)
        self.completedBreaksToday = max(0, completedBreaksToday)
        let key = lastStatsDateKey ?? WellnessDayHistory.dayKey(for: Date())
        self.lastStatsDateKey = key
        var history = dailyHistory
        if completedBreaksToday > 0 && !history.contains(where: { $0.dateKey == key }) {
            history.append(WellnessDayStats(dateKey: key, completed: completedBreaksToday))
        }
        self.dailyHistory = history
        self.enabled = enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let work = try c.decodeIfPresent(Int.self, forKey: .workIntervalSeconds) ?? 20 * 60
        let brk = try c.decodeIfPresent(Int.self, forKey: .breakDurationSeconds) ?? 20
        let preview = try c.decodeIfPresent(Int.self, forKey: .previewDurationSeconds) ?? 10
        let idle = try c.decodeIfPresent(Int.self, forKey: .idlePauseThresholdSeconds) ?? 180
        let elapsed = try c.decodeIfPresent(Int.self, forKey: .elapsedWorkSeconds) ?? 0
        let remPreview = try c.decodeIfPresent(Int.self, forKey: .remainingPreviewSeconds) ?? 0
        let remBreak = try c.decodeIfPresent(Int.self, forKey: .remainingBreakSeconds) ?? 0
        let completed = try c.decodeIfPresent(Int.self, forKey: .completedBreaksToday) ?? 0
        let dateKey = try c.decodeIfPresent(String.self, forKey: .lastStatsDateKey)
        let history = try c.decodeIfPresent([WellnessDayStats].self, forKey: .dailyHistory) ?? []
        let enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true

        self.init(
            workIntervalSeconds: work,
            breakDurationSeconds: brk,
            idlePauseThresholdSeconds: idle,
            elapsedWorkSeconds: elapsed,
            remainingBreakSeconds: remBreak,
            completedBreaksToday: completed,
            enabled: enabled,
            previewDurationSeconds: preview,
            remainingPreviewSeconds: remPreview,
            lastStatsDateKey: dateKey,
            dailyHistory: history
        )
    }

    @discardableResult
    public mutating func rolloverDayIfNeeded(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        let todayKey = WellnessDayHistory.dayKey(for: now, calendar: calendar)
        guard lastStatsDateKey != todayKey else { return false }
        lastStatsDateKey = todayKey
        dailyHistory = WellnessDayHistory.pruned(dailyHistory, endingOn: now, keepDays: 7, calendar: calendar)
        completedBreaksToday = dailyHistory.first(where: { $0.dateKey == todayKey })?.completed ?? 0
        return true
    }

    public mutating func sanitizeForLaunch(now: Date = Date(), calendar: Calendar = .current) {
        remainingBreakSeconds = 0
        remainingPreviewSeconds = 0
        rolloverDayIfNeeded(now: now, calendar: calendar)
        dailyHistory = WellnessDayHistory.pruned(dailyHistory, endingOn: now, keepDays: 7, calendar: calendar)
    }

    public mutating func cancelActiveBreak() {
        remainingBreakSeconds = 0
        remainingPreviewSeconds = 0
    }

    public mutating func tick(deltaSeconds: Int, systemIdleSeconds: Double) -> EyeBreakPhase {
        advance(
            deltaSeconds: deltaSeconds,
            systemIdleSeconds: systemIdleSeconds,
            deferReason: .none,
            now: Date(),
            calendar: .current
        ).phase
    }

    public mutating func advance(
        deltaSeconds: Int,
        systemIdleSeconds: Double,
        deferReason: WellnessDeferReason = .none,
        sleepGapSeconds: TimeInterval = 0,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WellnessTickOutcome {
        let rolledOver = rolloverDayIfNeeded(now: now, calendar: calendar)
        guard enabled else {
            let hadActive = remainingBreakSeconds > 0 || remainingPreviewSeconds > 0
            remainingBreakSeconds = 0
            remainingPreviewSeconds = 0
            return WellnessTickOutcome(
                phase: .working,
                shouldPersist: rolledOver || hadActive,
                didCompleteBreak: false,
                didRollOverDay: rolledOver,
                didResetForIdleOrSleep: false,
                deferReason: .none
            )
        }

        let safeDelta = max(0, deltaSeconds)

        if remainingBreakSeconds > 0 {
            remainingBreakSeconds = max(0, remainingBreakSeconds - safeDelta)
            if remainingBreakSeconds == 0 {
                let todayKey = WellnessDayHistory.dayKey(for: now, calendar: calendar)
                WellnessDayHistory.increment(.completed, in: &dailyHistory, on: todayKey)
                dailyHistory = WellnessDayHistory.pruned(dailyHistory, endingOn: now, keepDays: 7, calendar: calendar)
                completedBreaksToday = dailyHistory.first(where: { $0.dateKey == todayKey })?.completed ?? (completedBreaksToday + 1)
                elapsedWorkSeconds = 0
                return WellnessTickOutcome(
                    phase: .working,
                    shouldPersist: true,
                    didCompleteBreak: true,
                    didRollOverDay: rolledOver,
                    didResetForIdleOrSleep: false,
                    deferReason: .none
                )
            }
            return WellnessTickOutcome(
                phase: .resting,
                shouldPersist: rolledOver,
                didCompleteBreak: false,
                didRollOverDay: rolledOver,
                didResetForIdleOrSleep: false,
                deferReason: .none
            )
        }

        // Long sleep counts as rested and resets the work timer (sleep time is never added to work time).
        if sleepGapSeconds >= Double(max(idlePauseThresholdSeconds, breakDurationSeconds)) {
            let didReset = elapsedWorkSeconds > 0 || remainingPreviewSeconds > 0
            elapsedWorkSeconds = 0
            remainingPreviewSeconds = 0
            return WellnessTickOutcome(
                phase: .pausedIdle,
                shouldPersist: rolledOver || didReset,
                didCompleteBreak: false,
                didRollOverDay: rolledOver,
                didResetForIdleOrSleep: didReset,
                deferReason: .none
            )
        }

        if deferReason.isDeferred {
            // Checked before idle: watching a video or listening in a call has no input but is not rest.
            // Screen time keeps counting (capped at the interval) so the break comes right after the deferral ends.
            elapsedWorkSeconds = min(max(elapsedWorkSeconds, workIntervalSeconds), elapsedWorkSeconds + safeDelta)
            remainingPreviewSeconds = 0
            return WellnessTickOutcome(
                phase: .deferred,
                shouldPersist: rolledOver,
                didCompleteBreak: false,
                didRollOverDay: rolledOver,
                didResetForIdleOrSleep: false,
                deferReason: deferReason
            )
        }

        if systemIdleSeconds >= Double(idlePauseThresholdSeconds) {
            var didReset = false
            if WellnessIdlePolicy.shouldResetWorkAfterIdle(
                idleSeconds: systemIdleSeconds,
                idlePauseThresholdSeconds: idlePauseThresholdSeconds,
                breakDurationSeconds: breakDurationSeconds
            ) {
                didReset = elapsedWorkSeconds > 0 || remainingPreviewSeconds > 0
                elapsedWorkSeconds = 0
                remainingPreviewSeconds = 0
            }
            return WellnessTickOutcome(
                phase: .pausedIdle,
                shouldPersist: rolledOver || didReset,
                didCompleteBreak: false,
                didRollOverDay: rolledOver,
                didResetForIdleOrSleep: didReset,
                deferReason: .none
            )
        }

        if remainingPreviewSeconds > 0 {
            remainingPreviewSeconds = max(0, remainingPreviewSeconds - safeDelta)
            if remainingPreviewSeconds == 0 {
                remainingBreakSeconds = breakDurationSeconds
                return WellnessTickOutcome(
                    phase: .breakDue,
                    shouldPersist: rolledOver,
                    didCompleteBreak: false,
                    didRollOverDay: rolledOver,
                    didResetForIdleOrSleep: false,
                    deferReason: .none
                )
            }
            return WellnessTickOutcome(
                phase: .breakPreview,
                shouldPersist: rolledOver,
                didCompleteBreak: false,
                didRollOverDay: rolledOver,
                didResetForIdleOrSleep: false,
                deferReason: .none
            )
        }

        elapsedWorkSeconds += safeDelta
        if elapsedWorkSeconds >= workIntervalSeconds {
            if previewDurationSeconds > 0 {
                remainingPreviewSeconds = previewDurationSeconds
                return WellnessTickOutcome(
                    phase: .breakPreview,
                    shouldPersist: rolledOver,
                    didCompleteBreak: false,
                    didRollOverDay: rolledOver,
                    didResetForIdleOrSleep: false,
                    deferReason: .none
                )
            }
            remainingBreakSeconds = breakDurationSeconds
            return WellnessTickOutcome(
                phase: .breakDue,
                shouldPersist: rolledOver,
                didCompleteBreak: false,
                didRollOverDay: rolledOver,
                didResetForIdleOrSleep: false,
                deferReason: .none
            )
        }

        return WellnessTickOutcome(
            phase: .working,
            shouldPersist: rolledOver,
            didCompleteBreak: false,
            didRollOverDay: rolledOver,
            didResetForIdleOrSleep: false,
            deferReason: .none
        )
    }

    public mutating func startBreakNow() {
        remainingPreviewSeconds = 0
        remainingBreakSeconds = breakDurationSeconds
    }

    public mutating func recordCompletedBreak(now: Date = Date(), calendar: Calendar = .current) {
        rolloverDayIfNeeded(now: now, calendar: calendar)
        let todayKey = WellnessDayHistory.dayKey(for: now, calendar: calendar)
        WellnessDayHistory.increment(.completed, in: &dailyHistory, on: todayKey)
        dailyHistory = WellnessDayHistory.pruned(dailyHistory, endingOn: now, keepDays: 7, calendar: calendar)
        completedBreaksToday = dailyHistory.first(where: { $0.dateKey == todayKey })?.completed ?? (completedBreaksToday + 1)
        remainingPreviewSeconds = 0
        remainingBreakSeconds = 0
        elapsedWorkSeconds = 0
    }

    public mutating func snooze(minutes: Int = 5, now: Date = Date(), calendar: Calendar = .current) {
        rolloverDayIfNeeded(now: now, calendar: calendar)
        let todayKey = WellnessDayHistory.dayKey(for: now, calendar: calendar)
        WellnessDayHistory.increment(.snoozed, in: &dailyHistory, on: todayKey)
        dailyHistory = WellnessDayHistory.pruned(dailyHistory, endingOn: now, keepDays: 7, calendar: calendar)
        remainingPreviewSeconds = 0
        remainingBreakSeconds = 0
        elapsedWorkSeconds = max(0, workIntervalSeconds - max(1, minutes) * 60)
    }

    public mutating func skipBreak(now: Date = Date(), calendar: Calendar = .current) {
        rolloverDayIfNeeded(now: now, calendar: calendar)
        let todayKey = WellnessDayHistory.dayKey(for: now, calendar: calendar)
        WellnessDayHistory.increment(.skipped, in: &dailyHistory, on: todayKey)
        dailyHistory = WellnessDayHistory.pruned(dailyHistory, endingOn: now, keepDays: 7, calendar: calendar)
        remainingPreviewSeconds = 0
        remainingBreakSeconds = 0
        elapsedWorkSeconds = 0
    }

    public var remainingWorkSeconds: Int {
        max(0, workIntervalSeconds - elapsedWorkSeconds)
    }

    public func recentSevenDays(now: Date = Date(), calendar: Calendar = .current) -> [WellnessDayStats] {
        WellnessDayHistory.paddedSeries(from: dailyHistory, endingOn: now, count: 7, calendar: calendar)
    }

    public func weeklyComplianceStats(now: Date = Date(), calendar: Calendar = .current) -> WellnessWeeklyComplianceStats {
        WellnessComplianceAggregator.aggregate(
            history: dailyHistory,
            endingOn: now,
            windowDays: WellnessComplianceAggregator.defaultWindowDays,
            calendar: calendar
        )
    }

    public mutating func clearBreakHistory(now: Date = Date(), calendar: Calendar = .current) {
        dailyHistory = []
        completedBreaksToday = 0
        lastStatsDateKey = WellnessDayHistory.dayKey(for: now, calendar: calendar)
    }
}

public struct WellnessSettings: Codable, Sendable, Equatable {
    public var mirrorFlipped: Bool
    public var ringLightEnabled: Bool
    public var eyeBreak: EyeBreakStateMachine
    public var autoDeferDuringMeetingsOrVideo: Bool
    public var cursorCountdownEnabled: Bool
    public var breakStartShortcutName: String
    public var breakEndShortcutName: String
    public var keySoundEnabled: Bool
    public var keySoundProfile: MechanicalSwitchProfile
    public var keySoundVolume: Double
    public var muteInSecureInput: Bool

    private enum CodingKeys: String, CodingKey {
        case mirrorFlipped
        case ringLightEnabled
        case eyeBreak
        case autoDeferDuringMeetingsOrVideo
        case cursorCountdownEnabled
        case breakStartShortcutName
        case breakEndShortcutName
        case keySoundEnabled
        case keySoundProfile
        case keySoundVolume
        case muteInSecureInput
    }

    public init(
        mirrorFlipped: Bool = true,
        ringLightEnabled: Bool = false,
        eyeBreak: EyeBreakStateMachine = EyeBreakStateMachine(previewDurationSeconds: 10),
        autoDeferDuringMeetingsOrVideo: Bool = true,
        cursorCountdownEnabled: Bool = false,
        breakStartShortcutName: String = "",
        breakEndShortcutName: String = "",
        keySoundEnabled: Bool = false,
        keySoundProfile: MechanicalSwitchProfile = .topre,
        keySoundVolume: Double = 0.55,
        muteInSecureInput: Bool = true
    ) {
        self.mirrorFlipped = mirrorFlipped
        self.ringLightEnabled = ringLightEnabled
        self.eyeBreak = eyeBreak
        self.autoDeferDuringMeetingsOrVideo = autoDeferDuringMeetingsOrVideo
        self.cursorCountdownEnabled = cursorCountdownEnabled
        self.breakStartShortcutName = breakStartShortcutName
        self.breakEndShortcutName = breakEndShortcutName
        self.keySoundEnabled = keySoundEnabled
        self.keySoundProfile = keySoundProfile
        self.keySoundVolume = keySoundVolume
        self.muteInSecureInput = muteInSecureInput
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.mirrorFlipped = try c.decodeIfPresent(Bool.self, forKey: .mirrorFlipped) ?? true
        self.ringLightEnabled = try c.decodeIfPresent(Bool.self, forKey: .ringLightEnabled) ?? false
        self.eyeBreak = try c.decodeIfPresent(EyeBreakStateMachine.self, forKey: .eyeBreak) ?? EyeBreakStateMachine(previewDurationSeconds: 10)
        self.autoDeferDuringMeetingsOrVideo = try c.decodeIfPresent(Bool.self, forKey: .autoDeferDuringMeetingsOrVideo) ?? true
        self.cursorCountdownEnabled = try c.decodeIfPresent(Bool.self, forKey: .cursorCountdownEnabled) ?? false
        self.breakStartShortcutName = try c.decodeIfPresent(String.self, forKey: .breakStartShortcutName) ?? ""
        self.breakEndShortcutName = try c.decodeIfPresent(String.self, forKey: .breakEndShortcutName) ?? ""
        self.keySoundEnabled = try c.decodeIfPresent(Bool.self, forKey: .keySoundEnabled) ?? false
        self.keySoundProfile = try c.decodeIfPresent(MechanicalSwitchProfile.self, forKey: .keySoundProfile) ?? .topre
        self.keySoundVolume = try c.decodeIfPresent(Double.self, forKey: .keySoundVolume) ?? 0.55
        self.muteInSecureInput = try c.decodeIfPresent(Bool.self, forKey: .muteInSecureInput) ?? true
    }
}

// MARK: - Procedural Mechanical Switch DSP (0 MB External Audio Files)

public enum MechanicalKeySoundDSP {
    public static func synthesizeSwitchSamples(
        profile: MechanicalSwitchProfile,
        isKeyDown: Bool,
        sampleRate: Double = 44_100,
        volume: Double = 0.6
    ) -> [Float] {
        let durationSec = isKeyDown ? 0.028 : 0.020
        let count = max(64, Int(sampleRate * durationSec))
        let freq = profile.baseFrequencyHz * (isKeyDown ? 1.0 : 1.18)
        let decay = isKeyDown ? 140.0 : 190.0
        let vol = max(0.0, min(1.0, volume))
        var samples = [Float](repeating: 0, count: count)
        var rng: UInt64 = isKeyDown ? 0x9E3779B97F4A7C15 : 0xBF58476D1CE4E5B9

        for i in 0..<count {
            let t = Double(i) / sampleRate
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let noise = (Double(Int64(bitPattern: rng) >> 33) / Double(Int32.max)) * exp(-t * 420.0)
            let body = sin(2.0 * .pi * freq * t) * exp(-t * decay)
            let thock = sin(2.0 * .pi * 160.0 * t) * exp(-t * 95.0) * (profile == .topre ? 0.65 : 0.28)
            let mixed = (body * 0.55 + noise * 0.35 + thock) * vol
            samples[i] = Float(max(-0.98, min(0.98, mixed)))
        }
        return samples
    }
}

// MARK: - Non-Focus-Stealing Preview Banner & Multi-Monitor Glass Eye Break Overlay

@MainActor
private final class EyeBreakPreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class EyeBreakPreviewContentView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let countdownLabel = NSTextField(labelWithString: "")
    private let formatSeconds: @Sendable (Int) -> String
    private var onSnooze: (() -> Void)?
    private var onStartNow: (() -> Void)?

    init(
        frame: NSRect,
        remainingSeconds: Int,
        titleText: String,
        snoozeTitle: String,
        startNowTitle: String,
        formatSeconds: @escaping @Sendable (Int) -> String,
        onSnooze: @escaping () -> Void,
        onStartNow: @escaping () -> Void
    ) {
        self.formatSeconds = formatSeconds
        self.onSnooze = onSnooze
        self.onStartNow = onStartNow
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true

        let effect = NSVisualEffectView(frame: bounds)
        effect.autoresizingMask = [.width, .height]
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .darkAqua)
        addSubview(effect)

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = titleText
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .white

        countdownLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .bold)
        countdownLabel.textColor = NSColor(srgbRed: 0.38, green: 0.65, blue: 0.98, alpha: 1.0)
        countdownLabel.stringValue = formatSeconds(max(1, remainingSeconds))

        let snoozeBtn = NSButton(title: snoozeTitle, target: self, action: #selector(handleSnooze))
        snoozeBtn.bezelStyle = .rounded
        snoozeBtn.controlSize = .small

        let nowBtn = NSButton(title: startNowTitle, target: self, action: #selector(handleStartNow))
        nowBtn.bezelStyle = .rounded
        nowBtn.controlSize = .small

        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(countdownLabel)
        stack.addArrangedSubview(snoozeBtn)
        stack.addArrangedSubview(nowBtn)

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func updateCountdown(_ seconds: Int) {
        countdownLabel.stringValue = formatSeconds(max(0, seconds))
    }

    @objc private func handleSnooze() { onSnooze?() }
    @objc private func handleStartNow() { onStartNow?() }
}

@MainActor
private final class EyeBreakCursorCountdownPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class EyeBreakCursorCountdownView: NSView {
    private let countdownLabel = NSTextField(labelWithString: "")
    private let formatSeconds: @Sendable (Int) -> String

    init(
        frame: NSRect,
        remainingSeconds: Int,
        formatSeconds: @escaping @Sendable (Int) -> String
    ) {
        self.formatSeconds = formatSeconds
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = frame.height / 2
        layer?.masksToBounds = true

        let effect = NSVisualEffectView(frame: bounds)
        effect.autoresizingMask = [.width, .height]
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .darkAqua)
        addSubview(effect)

        countdownLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold)
        countdownLabel.textColor = NSColor(srgbRed: 0.38, green: 0.65, blue: 0.98, alpha: 1.0)
        countdownLabel.alignment = .center
        countdownLabel.stringValue = formatSeconds(max(1, remainingSeconds))
        countdownLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(countdownLabel)
        NSLayoutConstraint.activate([
            countdownLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            countdownLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func updateCountdown(_ seconds: Int) {
        countdownLabel.stringValue = formatSeconds(max(0, seconds))
    }
}

@MainActor
private final class EyeBreakOverlayPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

@MainActor
private final class EyeBreakOverlayContentView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let countdownLabel = NSTextField(labelWithString: "")
    private let formatSeconds: @Sendable (Int) -> String
    private var onSnooze: (() -> Void)?
    private var onSkip: (() -> Void)?

    init(
        frame: NSRect,
        remainingSeconds: Int,
        titleText: String,
        subtitleText: String,
        snoozeTitle: String,
        skipTitle: String,
        formatSeconds: @escaping @Sendable (Int) -> String,
        onSnooze: @escaping () -> Void,
        onSkip: @escaping () -> Void
    ) {
        self.formatSeconds = formatSeconds
        self.onSnooze = onSnooze
        self.onSkip = onSkip
        super.init(frame: frame)
        wantsLayer = true

        let effect = NSVisualEffectView(frame: bounds)
        effect.autoresizingMask = [.width, .height]
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .darkAqua)
        addSubview(effect)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = titleText
        titleLabel.font = NSFont.systemFont(ofSize: 28, weight: .bold)
        titleLabel.textColor = .white

        subtitleLabel.stringValue = subtitleText
        subtitleLabel.font = NSFont.systemFont(ofSize: 15, weight: .medium)
        subtitleLabel.textColor = NSColor.white.withAlphaComponent(0.80)

        countdownLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 64, weight: .bold)
        countdownLabel.textColor = NSColor(srgbRed: 0.38, green: 0.65, blue: 0.98, alpha: 1.0)
        countdownLabel.stringValue = formatSeconds(max(1, remainingSeconds))

        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 12

        let snoozeBtn = NSButton(title: snoozeTitle, target: self, action: #selector(handleSnooze))
        snoozeBtn.bezelStyle = .rounded
        snoozeBtn.controlSize = .large

        let skipBtn = NSButton(title: skipTitle, target: self, action: #selector(handleSkip))
        skipBtn.bezelStyle = .rounded
        skipBtn.controlSize = .large

        btnRow.addArrangedSubview(snoozeBtn)
        btnRow.addArrangedSubview(skipBtn)

        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(countdownLabel)
        stack.addArrangedSubview(subtitleLabel)
        stack.addArrangedSubview(btnRow)

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func updateCountdown(_ seconds: Int) {
        countdownLabel.stringValue = formatSeconds(max(0, seconds))
    }

    @objc private func handleSnooze() { onSnooze?() }
    @objc private func handleSkip() { onSkip?() }
}

// MARK: - WellnessStudioBroker

public final class WellnessStudioBroker: @unchecked Sendable {
    public static let shared = WellnessStudioBroker()
    private static let ownerID = "modiv.wellness"
    private static let eyeBreakTimerOwnerID = "modiv.wellness.eyebreak"
    private static let audioPoolSize = 4

    private let lock = NSLock()
    private let cameraQueue = DispatchQueue(label: "app.ezbuilder.modiv.wellness.camera", qos: .userInitiated)
    private let audioQueue = DispatchQueue(label: "app.ezbuilder.modiv.wellness.audio", qos: .userInteractive)
    private let shortcutQueue = DispatchQueue(label: "app.ezbuilder.modiv.wellness.shortcuts", qos: .utility)
    private let deferralProbe: WellnessSystemDeferralProbe.Provider
    private let shortcutExecutor: WellnessShortcutRunner.Executor

    private var settings = WellnessSettings()
    private var monotonicClock = WellnessMonotonicClock()
    private var lastDeferReason: WellnessDeferReason = .none
    private var isActive: Bool = false

    private var tapToken: GlobalEventTapHub.SubscriptionToken?
    private var audioConfigObserver: NSObjectProtocol?

    // Single-owner camera session state
    private var captureSession: AVCaptureSession?
    private var activeCameraDeviceID: String = ""
    private var cameraGeneration: UInt64 = 0

    // Pre-generated audio state (accessed exclusively on `audioQueue`)
    private var audioEngine: AVAudioEngine?
    private var playerPool: [AVAudioPlayerNode] = []
    private var nextPoolIndex: Int = 0
    private var cachedBuffers: [WellnessKeySoundPolicy.CacheKey: AVAudioPCMBuffer] = [:]
    private var lastKeyDispatchUptime: TimeInterval = 0
    private var audioGeneration: UInt64 = 0

    // Overlay state (accessed on MainActor, guarded by `overlayGeneration` under `lock`)
    private var overlayGeneration: UInt64 = 0
    private var eyeBreakPanels: [EyeBreakOverlayPanel] = []
    private var eyeBreakContentViews: [EyeBreakOverlayContentView] = []
    private var previewPanels: [EyeBreakPreviewPanel] = []
    private var previewContentViews: [EyeBreakPreviewContentView] = []
    private var cursorCountdownPanel: EyeBreakCursorCountdownPanel?
    private var cursorCountdownView: EyeBreakCursorCountdownView?
    private var cursorFollowTimer: Timer?

    public var onPersistSettings: (@Sendable (String) -> Void)?
    public var onEyeBreakStateChanged: (@Sendable (EyeBreakStateMachine, EyeBreakPhase) -> Void)?
    public var onDeferReasonChanged: (@Sendable (WellnessDeferReason) -> Void)?
    public var localizeString: (@Sendable (String) -> String)?

    public init(
        deferralProbe: @escaping WellnessSystemDeferralProbe.Provider = WellnessStudioBroker.defaultSystemDeferralProbe,
        shortcutExecutor: @escaping WellnessShortcutRunner.Executor = WellnessShortcutRunner.defaultExecute
    ) {
        self.deferralProbe = deferralProbe
        self.shortcutExecutor = shortcutExecutor
    }

    deinit {
        teardown()
    }

    private func localized(_ key: String, fallback: String) -> String {
        lock.lock()
        let fn = localizeString
        lock.unlock()
        if let value = fn?(key), !value.isEmpty, value != key {
            return value
        }
        return fallback
    }

    private func formattedSeconds(_ seconds: Int) -> String {
        let template = localized("wellness.overlay.seconds_fmt", fallback: "%ds")
        return String(format: template, max(0, seconds))
    }

    public func currentSettings() -> WellnessSettings {
        lock.lock()
        defer { lock.unlock() }
        return settings
    }

    public func currentDeferReason() -> WellnessDeferReason {
        lock.lock()
        defer { lock.unlock() }
        return lastDeferReason
    }

    public func updateSettings(_ mutate: (inout WellnessSettings) -> Void) {
        lock.lock()
        let wasEnabled = settings.eyeBreak.enabled
        let wasInBreak = settings.eyeBreak.remainingBreakSeconds > 0
        let wasCursorEnabled = settings.cursorCountdownEnabled
        mutate(&settings)
        let shouldDismissOverlays = wasEnabled && !settings.eyeBreak.enabled
        if shouldDismissOverlays {
            settings.eyeBreak.cancelActiveBreak()
            overlayGeneration &+= 1
        }
        let isInBreak = settings.eyeBreak.remainingBreakSeconds > 0
        let shouldCloseCursor = wasCursorEnabled && !settings.cursorCountdownEnabled
        let copy = settings
        let cb = onPersistSettings
        let keySoundActive = isActive && copy.keySoundEnabled
        lock.unlock()

        let events = WellnessShortcutTransition.events(
            wasInBreak: wasInBreak,
            isInBreak: isInBreak,
            didCompleteBreak: false
        )
        dispatchShortcutEvents(events, settings: copy)

        persistSettings(copy, callback: cb)
        reconcileKeySoundTap(enabled: keySoundActive)

        if shouldDismissOverlays {
            dismissEyeBreakOverlay()
        } else if shouldCloseCursor {
            DispatchQueue.main.async { [weak self] in
                self?.closeCursorCountdownOnMain()
            }
        }
    }

    private func persistSettings(_ snapshot: WellnessSettings, callback: (@Sendable (String) -> Void)?) {
        guard let callback,
              let data = try? JSONEncoder().encode(snapshot),
              let json = String(data: data, encoding: .utf8) else { return }
        callback(json)
    }

    public func importSettingsJSON(_ json: String) {
        guard let data = json.data(using: .utf8),
              var decoded = try? JSONDecoder().decode(WellnessSettings.self, from: data) else { return }
        decoded.eyeBreak.sanitizeForLaunch(now: Date())
        lock.lock()
        settings = decoded
        lock.unlock()
    }

    public func exportSettingsJSON() -> String {
        let cur = currentSettings()
        guard let data = try? JSONEncoder().encode(cur), let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    public func clearBreakStats(now: Date = Date(), calendar: Calendar = .current) {
        updateSettings { $0.eyeBreak.clearBreakHistory(now: now, calendar: calendar) }
    }

    public func availableCameraDevices() -> [CameraDeviceInfo] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external],
            mediaType: .video,
            position: .unspecified
        )
        return discovery.devices.map { CameraDeviceInfo(id: $0.uniqueID, name: $0.localizedName) }
    }

    public func availableCameraNames() -> [String] {
        availableCameraDevices().map(\.name)
    }

    // MARK: - Single-Owner Camera Session (All startRunning/stopRunning on dedicated serial queue)

    public func startCameraSession(
        deviceID: String,
        onReady: @escaping @Sendable (AVCaptureSession?) -> Void
    ) {
        lock.lock()
        cameraGeneration &+= 1
        let gen = cameraGeneration
        let existing = captureSession
        let existingID = activeCameraDeviceID
        lock.unlock()

        if let existing, existingID == deviceID {
            onReady(existing)
            return
        }

        // Stop any previous session first on the same serial queue.
        if let existing {
            lock.lock()
            captureSession = nil
            activeCameraDeviceID = ""
            lock.unlock()
            cameraQueue.async {
                if existing.isRunning {
                    existing.stopRunning()
                }
            }
        }

        cameraQueue.async { [weak self] in
            guard let self else {
                onReady(nil)
                return
            }
            guard self.isCameraGenerationCurrent(gen) else {
                onReady(nil)
                return
            }
            guard let device = AVCaptureDevice(uniqueID: deviceID) ?? AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                onReady(nil)
                return
            }
            let session = AVCaptureSession()
            session.sessionPreset = .medium
            guard session.canAddInput(input) else {
                onReady(nil)
                return
            }
            session.addInput(input)

            guard self.isCameraGenerationCurrent(gen) else {
                onReady(nil)
                return
            }

            self.lock.lock()
            guard self.cameraGeneration == gen else {
                self.lock.unlock()
                onReady(nil)
                return
            }
            self.captureSession = session
            self.activeCameraDeviceID = device.uniqueID
            self.lock.unlock()

            onReady(session)
            session.startRunning()

            if !self.isCameraGenerationCurrent(gen) && session.isRunning {
                session.stopRunning()
            }
        }
    }

    public func stopCameraSession() {
        lock.lock()
        cameraGeneration &+= 1
        let session = captureSession
        captureSession = nil
        activeCameraDeviceID = ""
        lock.unlock()

        guard let session else { return }
        cameraQueue.async {
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    private func isCameraGenerationCurrent(_ gen: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cameraGeneration == gen
    }

    // MARK: - Break Overlay Controls

    public func triggerEyeBreakOverlayNow() {
        lock.lock()
        let wasInBreak = settings.eyeBreak.remainingBreakSeconds > 0
        settings.eyeBreak.startBreakNow()
        let isInBreak = settings.eyeBreak.remainingBreakSeconds > 0
        let copy = settings
        let rem = settings.eyeBreak.remainingBreakSeconds
        overlayGeneration &+= 1
        let gen = overlayGeneration
        let persistCB = onPersistSettings
        let stateCB = onEyeBreakStateChanged
        lock.unlock()

        let events = WellnessShortcutTransition.events(
            wasInBreak: wasInBreak,
            isInBreak: isInBreak,
            didCompleteBreak: false
        )
        dispatchShortcutEvents(events, settings: copy)

        persistSettings(copy, callback: persistCB)
        stateCB?(copy.eyeBreak, .breakDue)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isOverlayGenerationCurrent(gen) else { return }
            self.showEyeBreakOverlaysOnMain(remainingSeconds: rem, expectedGeneration: gen)
        }
    }

    public func dismissEyeBreakOverlay() {
        lock.lock()
        overlayGeneration &+= 1
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.closeAllOverlaysOnMain()
        }
    }

    private func isOverlayGenerationCurrent(_ gen: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return overlayGeneration == gen && isActive
    }

    // MARK: - Shortcuts Dispatch & Discovery

    public func availableShortcuts(completion: @escaping @Sendable ([String]) -> Void) {
        shortcutQueue.async {
            completion(WellnessShortcutRunner.listInstalledShortcuts())
        }
    }

    private func dispatchShortcutEvents(_ events: [WellnessShortcutEvent], settings snapshot: WellnessSettings) {
        guard !events.isEmpty else { return }
        for event in events {
            guard let rawName = WellnessShortcutPolicy.resolveShortcutName(
                for: event,
                breakStartName: snapshot.breakStartShortcutName,
                breakEndName: snapshot.breakEndShortcutName
            ), let plan = WellnessShortcutPolicy.buildLaunchPlan(shortcutName: rawName) else {
                continue
            }
            let executor = shortcutExecutor
            shortcutQueue.async {
                executor(plan)
            }
        }
    }

    // MARK: - Key Sound Preview

    public func playPreviewClick(profile: MechanicalSwitchProfile? = nil) {
        let cfg = currentSettings()
        let p = profile ?? cfg.keySoundProfile
        let vol = cfg.keySoundVolume
        lock.lock()
        let gen = audioGeneration
        lock.unlock()

        audioQueue.async { [weak self] in
            self?.playCachedSoundOnAudioQueue(profile: p, isKeyDown: true, volume: vol, expectedGeneration: gen, allowInactivePreview: true)
        }
    }

    // MARK: - Lifecycle

    public func start() {
        lock.lock()
        isActive = true
        overlayGeneration &+= 1
        monotonicClock.reset(uptime: ProcessInfo.processInfo.systemUptime, wallDate: Date())
        let keySoundEnabled = settings.keySoundEnabled
        let didRoll = settings.eyeBreak.rolloverDayIfNeeded(now: Date())
        settings.eyeBreak.sanitizeForLaunch(now: Date())
        let snapshot = settings
        let persistCB = onPersistSettings
        lock.unlock()

        if didRoll {
            persistSettings(snapshot, callback: persistCB)
        }

        reconcileKeySoundTap(enabled: keySoundEnabled)
        DemandDrivenScheduler.shared.register(owner: Self.eyeBreakTimerOwnerID, tier: .menuBar, interval: 1.0) { [weak self] in
            self?.tickEyeBreak()
        }
    }

    public func stop() {
        DemandDrivenScheduler.shared.unregister(owner: Self.eyeBreakTimerOwnerID)

        lock.lock()
        isActive = false
        overlayGeneration &+= 1
        audioGeneration &+= 1
        let audioObs = audioConfigObserver
        audioConfigObserver = nil
        lastDeferReason = .none
        lock.unlock()

        if let audioObs {
            NotificationCenter.default.removeObserver(audioObs)
        }

        reconcileKeySoundTap(enabled: false)
        stopCameraSession()

        DispatchQueue.main.async { [weak self] in
            self?.closeAllOverlaysOnMain()
        }

        audioQueue.async { [weak self] in
            self?.shutdownAudioOnAudioQueue()
        }
    }

    public func teardown() {
        stop()
    }

    public func estimatedMemoryBytes() -> UInt64 {
        UInt64(24 * 1024)
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "wellness.status":
            let st = currentSettings()
            let deferReason = currentDeferReason()
            return [
                "ok": true,
                "eye_break_enabled": st.eyeBreak.enabled,
                "remaining_work_seconds": st.eyeBreak.remainingWorkSeconds,
                "completed_breaks_today": st.eyeBreak.completedBreaksToday,
                "cursor_countdown_enabled": st.cursorCountdownEnabled,
                "defer_reason": deferReason.rawValue,
                "key_sound": st.keySoundEnabled,
                "cameras": availableCameraNames().count
            ]
        default:
            return ["ok": false, "error": "unknown_wellness_command", "command": command]
        }
    }

    // MARK: - Monotonic Timer & Deferral Tick

    private func tickEyeBreak() {
        let now = Date()
        let uptime = ProcessInfo.processInfo.systemUptime
        let anyEvent = CGEventType(rawValue: ~0) ?? .keyDown
        let idleSec = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyEvent)

        let autoDeferEnabled = currentSettings().autoDeferDuringMeetingsOrVideo
        let probe = autoDeferEnabled ? deferralProbe() : (cameraInUse: false, displaySleepPrevented: false)
        let deferReason = WellnessDeferralEvaluator.evaluate(
            enabled: autoDeferEnabled,
            cameraInUse: probe.cameraInUse,
            displaySleepPrevented: probe.displaySleepPrevented
        )

        lock.lock()
        guard isActive else {
            lock.unlock()
            return
        }
        let wasInBreak = settings.eyeBreak.remainingBreakSeconds > 0
        let clockSample = monotonicClock.sample(uptime: uptime, wallDate: now)
        let outcome = settings.eyeBreak.advance(
            deltaSeconds: clockSample.workDeltaSeconds,
            systemIdleSeconds: idleSec,
            deferReason: deferReason,
            sleepGapSeconds: clockSample.sleepGapSeconds,
            now: now
        )
        let isInBreak = settings.eyeBreak.remainingBreakSeconds > 0
        let settingsSnapshot = settings
        let ebSnapshot = settings.eyeBreak
        let deferChanged = lastDeferReason != deferReason
        lastDeferReason = deferReason
        let stateCB = onEyeBreakStateChanged
        let deferCB = onDeferReasonChanged
        let persistCB = onPersistSettings
        let currentGen = overlayGeneration
        lock.unlock()

        let shortcutEvents = WellnessShortcutTransition.events(
            wasInBreak: wasInBreak,
            isInBreak: isInBreak,
            didCompleteBreak: outcome.didCompleteBreak
        )
        dispatchShortcutEvents(shortcutEvents, settings: settingsSnapshot)

        if outcome.shouldPersist {
            persistSettings(settingsSnapshot, callback: persistCB)
        }
        if deferChanged {
            deferCB?(deferReason)
        }
        stateCB?(ebSnapshot, outcome.phase)

        switch outcome.phase {
        case .breakPreview:
            let rem = ebSnapshot.remainingPreviewSeconds
            let showCursor = WellnessCursorCountdownPolicy.shouldShow(
                enabled: settingsSnapshot.cursorCountdownEnabled,
                phase: outcome.phase,
                remainingPreviewSeconds: rem
            )
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isOverlayGenerationCurrent(currentGen) else { return }
                if self.previewPanels.isEmpty {
                    self.showPreviewOverlaysOnMain(remainingSeconds: rem, expectedGeneration: currentGen)
                } else {
                    for view in self.previewContentViews {
                        view.updateCountdown(rem)
                    }
                }
                if showCursor {
                    self.showOrUpdateCursorCountdownOnMain(remainingSeconds: rem, expectedGeneration: currentGen)
                } else {
                    self.closeCursorCountdownOnMain()
                }
            }
        case .breakDue:
            let rem = ebSnapshot.remainingBreakSeconds
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isOverlayGenerationCurrent(currentGen) else { return }
                self.showEyeBreakOverlaysOnMain(remainingSeconds: rem, expectedGeneration: currentGen)
            }
        case .resting:
            let rem = ebSnapshot.remainingBreakSeconds
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isOverlayGenerationCurrent(currentGen) else { return }
                for view in self.eyeBreakContentViews {
                    view.updateCountdown(rem)
                }
            }
        case .working, .pausedIdle, .deferred:
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if !self.eyeBreakPanels.isEmpty || !self.previewPanels.isEmpty || self.cursorCountdownPanel != nil {
                    self.closeAllOverlaysOnMain()
                }
            }
        }
    }

    // MARK: - Public-API Deferral Probes (Never Open Camera / Never Request Permission)

    public static func defaultSystemDeferralProbe() -> (cameraInUse: Bool, displaySleepPrevented: Bool) {
        (cameraInUse: isAnyCameraRunningSomewhere(), displaySleepPrevented: isOtherAppPreventingDisplaySleep())
    }

    private static func isAnyCameraRunningSomewhere() -> Bool {
        var addr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return false
        }
        let count = Int(dataSize) / MemoryLayout<CMIODeviceID>.size
        var ids = [CMIODeviceID](repeating: 0, count: count)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, dataSize, &used, &ids) == noErr else {
            return false
        }

        for devID in ids {
            var streamAddr = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyStreams),
                mScope: CMIOObjectPropertyScope(kCMIODevicePropertyScopeInput),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
            )
            var streamSize: UInt32 = 0
            guard CMIOObjectGetPropertyDataSize(devID, &streamAddr, 0, nil, &streamSize) == noErr,
                  streamSize > 0 else {
                continue
            }

            var runningAddr = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
            )
            var running: UInt32 = 0
            var runningUsed: UInt32 = 0
            if CMIOObjectGetPropertyData(devID, &runningAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &runningUsed, &running) == noErr,
               running != 0 {
                return true
            }
        }
        return false
    }

    private static func isOtherAppPreventingDisplaySleep() -> Bool {
        var assertionsRef: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&assertionsRef) == kIOReturnSuccess,
              let dict = assertionsRef?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else {
            return false
        }
        let selfPID = getpid()
        for (pidNum, assertions) in dict {
            if pidNum.int32Value == selfPID { continue }
            for entry in assertions {
                guard let type = entry[kIOPMAssertionTypeKey as String] as? String else { continue }
                let onLevel = Int(kIOPMAssertionLevelOn)
                let level = (entry[kIOPMAssertionLevelKey as String] as? NSNumber)?.intValue ?? onLevel
                if level == onLevel &&
                    (type == kIOPMAssertionTypePreventUserIdleDisplaySleep as String ||
                     type == kIOPMAssertionTypeNoDisplaySleep as String) {
                    return true
                }
            }
        }
        return false
    }

    // MARK: - Overlay Presentation (MainActor)

    @MainActor
    private func showPreviewOverlaysOnMain(remainingSeconds: Int, expectedGeneration: UInt64) {
        guard isOverlayGenerationCurrent(expectedGeneration) else { return }
        closePreviewOverlaysOnMain()

        let title = localized("wellness.preview.title", fallback: "Eye break soon")
        let snoozeTitle = localized("wellness.overlay.snooze_5m", fallback: "Snooze +5m")
        let startNowTitle = localized("wellness.preview.start_now", fallback: "Break Now")

        let panelsize = NSSize(width: 440, height: 52)
        for screen in NSScreen.screens {
            let vf = screen.visibleFrame
            let origin = NSPoint(
                x: vf.midX - panelsize.width / 2,
                y: vf.maxY - panelsize.height - 16
            )
            let rect = NSRect(origin: origin, size: panelsize)
            let panel = EyeBreakPreviewPanel(
                contentRect: rect,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .floating
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

            let content = EyeBreakPreviewContentView(
                frame: NSRect(origin: .zero, size: panelsize),
                remainingSeconds: remainingSeconds,
                titleText: title,
                snoozeTitle: snoozeTitle,
                startNowTitle: startNowTitle,
                formatSeconds: { [weak self] s in
                    self?.formattedSeconds(s) ?? "\(s)s"
                },
                onSnooze: { [weak self] in
                    self?.updateSettings { $0.eyeBreak.snooze(minutes: 5) }
                    self?.dismissEyeBreakOverlay()
                },
                onStartNow: { [weak self] in
                    self?.triggerEyeBreakOverlayNow()
                }
            )
            panel.contentView = content
            panel.orderFrontRegardless()
            previewPanels.append(panel)
            previewContentViews.append(content)
        }
    }

    @MainActor
    private func showEyeBreakOverlaysOnMain(remainingSeconds: Int, expectedGeneration: UInt64) {
        guard isOverlayGenerationCurrent(expectedGeneration) else { return }
        closeAllOverlaysOnMain()

        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        let title = localized("wellness.overlay.title", fallback: "20-20-20 Eye Break")
        let subtitle = localized("wellness.overlay.subtitle", fallback: "Look at something 6 m away and rest your eyes")
        let snoozeTitle = localized("wellness.overlay.snooze_5m", fallback: "Snooze +5m")
        let skipTitle = localized("wellness.overlay.skip_esc", fallback: "Skip (ESC)")

        let keyScreen = NSScreen.main ?? screens.first
        for screen in screens {
            let panel = EyeBreakOverlayPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.backgroundColor = NSColor.black.withAlphaComponent(0.35)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.onEscape = { [weak self] in
                self?.updateSettings { $0.eyeBreak.skipBreak() }
                self?.dismissEyeBreakOverlay()
            }

            let content = EyeBreakOverlayContentView(
                frame: CGRect(origin: .zero, size: screen.frame.size),
                remainingSeconds: remainingSeconds,
                titleText: title,
                subtitleText: subtitle,
                snoozeTitle: snoozeTitle,
                skipTitle: skipTitle,
                formatSeconds: { [weak self] s in
                    self?.formattedSeconds(s) ?? "\(s)s"
                },
                onSnooze: { [weak self] in
                    self?.updateSettings { $0.eyeBreak.snooze(minutes: 5) }
                    self?.dismissEyeBreakOverlay()
                },
                onSkip: { [weak self] in
                    self?.updateSettings { $0.eyeBreak.skipBreak() }
                    self?.dismissEyeBreakOverlay()
                }
            )
            panel.contentView = content
            if screen == keyScreen {
                panel.makeKeyAndOrderFront(nil)
            } else {
                panel.orderFrontRegardless()
            }
            eyeBreakPanels.append(panel)
            eyeBreakContentViews.append(content)
        }
    }

    @MainActor
    private func showOrUpdateCursorCountdownOnMain(remainingSeconds: Int, expectedGeneration: UInt64) {
        guard isOverlayGenerationCurrent(expectedGeneration) else { return }
        if let existingView = cursorCountdownView, let panel = cursorCountdownPanel {
            existingView.updateCountdown(remainingSeconds)
            positionCursorCountdownPanel(panel)
            return
        }

        let size = WellnessCursorCountdownPolicy.defaultPanelSize
        let panel = EyeBreakCursorCountdownPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let view = EyeBreakCursorCountdownView(
            frame: NSRect(origin: .zero, size: size),
            remainingSeconds: remainingSeconds,
            formatSeconds: { [weak self] s in
                self?.formattedSeconds(s) ?? "\(s)s"
            }
        )
        panel.contentView = view
        cursorCountdownPanel = panel
        cursorCountdownView = view
        positionCursorCountdownPanel(panel)
        panel.orderFrontRegardless()

        cursorFollowTimer?.invalidate()
        cursorFollowTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let activePanel = self.cursorCountdownPanel else { return }
                self.positionCursorCountdownPanel(activePanel)
            }
        }
    }

    @MainActor
    private func positionCursorCountdownPanel(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let visibleFrame = screen?.visibleFrame else { return }
        let origin = WellnessCursorCountdownPolicy.panelOrigin(
            mouseLocation: mouse,
            panelSize: panel.frame.size,
            visibleFrame: visibleFrame
        )
        panel.setFrameOrigin(origin)
    }

    @MainActor
    private func closeCursorCountdownOnMain() {
        cursorFollowTimer?.invalidate()
        cursorFollowTimer = nil
        if let panel = cursorCountdownPanel {
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
        }
        cursorCountdownPanel = nil
        cursorCountdownView = nil
    }

    @MainActor
    private func closePreviewOverlaysOnMain() {
        closeCursorCountdownOnMain()
        for panel in previewPanels {
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
        }
        previewPanels.removeAll()
        previewContentViews.removeAll()
    }

    @MainActor
    private func closeAllOverlaysOnMain() {
        closePreviewOverlaysOnMain()
        for panel in eyeBreakPanels {
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
        }
        eyeBreakPanels.removeAll()
        eyeBreakContentViews.removeAll()
    }

    // MARK: - Key Sound Tap & Pre-Generated Audio Pool

    private func reconcileKeySoundTap(enabled: Bool) {
        lock.lock()
        let existing = tapToken
        lock.unlock()

        if enabled && existing == nil {
            let cfg = currentSettings()
            lock.lock()
            let gen = audioGeneration
            lock.unlock()
            audioQueue.async { [weak self] in
                self?.prepareAudioEngineAndWarmCacheOnAudioQueue(
                    profile: cfg.keySoundProfile,
                    volume: cfg.keySoundVolume,
                    expectedGeneration: gen
                )
            }

            let mask = GlobalEventTapHub.mask(for: [.keyDown, .keyUp])
            let token = GlobalEventTapHub.shared.register(owner: Self.ownerID, eventsOfInterest: mask, priority: 30) { [weak self] type, event in
                let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                self?.handleKeyAcousticCallback(isDown: type == .keyDown, isAutoRepeat: isRepeat)
                return Unmanaged.passUnretained(event)
            }
            lock.lock()
            tapToken = token
            lock.unlock()
        } else if !enabled, let existing {
            lock.lock()
            tapToken = nil
            lock.unlock()
            GlobalEventTapHub.shared.unregister(token: existing)
        }
    }

    private func handleKeyAcousticCallback(isDown: Bool, isAutoRepeat: Bool) {
        lock.lock()
        let cfg = settings
        let active = isActive
        let gen = audioGeneration
        lock.unlock()

        guard active else { return }
        let isSecure = cfg.muteInSecureInput ? IsSecureEventInputEnabled() : false
        guard WellnessKeySoundPolicy.shouldPlayKeyEvent(
            enabled: cfg.keySoundEnabled,
            isAutoRepeat: isAutoRepeat,
            isSecureInput: isSecure,
            muteInSecureInput: cfg.muteInSecureInput
        ) else { return }

        let nowUptime = ProcessInfo.processInfo.systemUptime
        let profile = cfg.keySoundProfile
        let volume = cfg.keySoundVolume

        // Keep callback non-blocking: dispatch pre-buffered playback onto dedicated serial audioQueue.
        audioQueue.async { [weak self] in
            guard let self else { return }
            if nowUptime - self.lastKeyDispatchUptime < WellnessKeySoundPolicy.minDispatchIntervalSeconds {
                return
            }
            self.lastKeyDispatchUptime = nowUptime
            self.playCachedSoundOnAudioQueue(
                profile: profile,
                isKeyDown: isDown,
                volume: volume,
                expectedGeneration: gen,
                allowInactivePreview: false
            )
        }
    }

    private func prepareAudioEngineAndWarmCacheOnAudioQueue(
        profile: MechanicalSwitchProfile,
        volume: Double,
        expectedGeneration: UInt64
    ) {
        guard isAudioGenerationValid(expectedGeneration, allowInactive: false) else { return }
        _ = bufferForKey(profile: profile, isKeyDown: true, volume: volume)
        _ = bufferForKey(profile: profile, isKeyDown: false, volume: volume)
        _ = ensureRunningEngineOnAudioQueue(expectedGeneration: expectedGeneration, allowInactive: false)
    }

    private func playCachedSoundOnAudioQueue(
        profile: MechanicalSwitchProfile,
        isKeyDown: Bool,
        volume: Double,
        expectedGeneration: UInt64,
        allowInactivePreview: Bool
    ) {
        guard isAudioGenerationValid(expectedGeneration, allowInactive: allowInactivePreview) else { return }
        guard let buffer = bufferForKey(profile: profile, isKeyDown: isKeyDown, volume: volume),
              ensureRunningEngineOnAudioQueue(expectedGeneration: expectedGeneration, allowInactive: allowInactivePreview),
              !playerPool.isEmpty else {
            return
        }

        let node = playerPool[nextPoolIndex]
        nextPoolIndex = WellnessKeySoundPolicy.roundRobinNextIndex(current: nextPoolIndex, poolSize: playerPool.count)
        node.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
        if !node.isPlaying {
            node.play()
        }
    }

    private func bufferForKey(
        profile: MechanicalSwitchProfile,
        isKeyDown: Bool,
        volume: Double
    ) -> AVAudioPCMBuffer? {
        let key = WellnessKeySoundPolicy.CacheKey(profileRaw: profile.rawValue, isKeyDown: isKeyDown, volume: volume)
        if let cached = cachedBuffers[key] {
            return cached
        }
        let samples = MechanicalKeySoundDSP.synthesizeSwitchSamples(
            profile: profile,
            isKeyDown: isKeyDown,
            volume: Double(key.volumePercent) / 100.0
        )
        guard !samples.isEmpty,
              let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1),
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else {
            return nil
        }
        buf.frameLength = AVAudioFrameCount(samples.count)
        if let ch = buf.floatChannelData?[0] {
            for i in 0..<samples.count { ch[i] = samples[i] }
        }
        if cachedBuffers.count > 24 {
            cachedBuffers.removeAll(keepingCapacity: true)
        }
        cachedBuffers[key] = buf
        return buf
    }

    private func ensureRunningEngineOnAudioQueue(expectedGeneration: UInt64, allowInactive: Bool) -> Bool {
        guard isAudioGenerationValid(expectedGeneration, allowInactive: allowInactive) else { return false }

        if audioEngine == nil {
            let engine = AVAudioEngine()
            guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return false }
            var pool: [AVAudioPlayerNode] = []
            for _ in 0..<Self.audioPoolSize {
                let node = AVAudioPlayerNode()
                engine.attach(node)
                engine.connect(node, to: engine.mainMixerNode, format: format)
                pool.append(node)
            }
            let observer = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: engine,
                queue: nil
            ) { [weak self] _ in
                self?.handleAudioConfigurationChange()
            }
            audioEngine = engine
            playerPool = pool
            nextPoolIndex = 0
            lock.lock()
            let oldObs = audioConfigObserver
            audioConfigObserver = observer
            lock.unlock()
            if let oldObs {
                NotificationCenter.default.removeObserver(oldObs)
            }
        }

        guard let engine = audioEngine else { return false }
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                return false
            }
        }
        return engine.isRunning
    }

    private func handleAudioConfigurationChange() {
        lock.lock()
        let active = isActive
        let gen = audioGeneration
        let keySoundEnabled = settings.keySoundEnabled
        lock.unlock()
        guard active && keySoundEnabled else { return }

        audioQueue.async { [weak self] in
            guard let self, self.isAudioGenerationValid(gen, allowInactive: false) else { return }
            if let engine = self.audioEngine, !engine.isRunning {
                _ = try? engine.start()
            }
        }
    }

    private func shutdownAudioOnAudioQueue() {
        for node in playerPool {
            node.stop()
        }
        audioEngine?.stop()
        audioEngine = nil
        playerPool.removeAll()
        cachedBuffers.removeAll()
        nextPoolIndex = 0
    }

    private func isAudioGenerationValid(_ gen: UInt64, allowInactive: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if allowInactive { return true }
        return isActive && audioGeneration == gen
    }
}
