import Foundation

// MARK: - Injectable Telemetry Sample

/// 시각과 센서 값을 주입할 수 있는 순수 텔레메트리 샘플.
/// 읽을 수 없는 센서(예: 온도)는 0이 아니라 `nil`("측정 불가")로 표현한다.
public struct StatsTelemetrySample: Sendable, Codable, Equatable {
    public let timestamp: Date
    public let cpuPercent: Double?
    public let memoryPressurePercent: Double?
    public let memoryUsedGB: Double?
    public let memoryTotalGB: Double?
    public let diskFreeGB: Double?
    public let diskTotalGB: Double?
    public let networkDownloadMBps: Double?
    public let networkUploadMBps: Double?
    public let diskReadMBps: Double?
    public let diskWriteMBps: Double?
    public let packagePowerW: Double?
    public let cpuTempC: Double?

    public init(
        timestamp: Date = Date(),
        cpuPercent: Double? = nil,
        memoryPressurePercent: Double? = nil,
        memoryUsedGB: Double? = nil,
        memoryTotalGB: Double? = nil,
        diskFreeGB: Double? = nil,
        diskTotalGB: Double? = nil,
        networkDownloadMBps: Double? = nil,
        networkUploadMBps: Double? = nil,
        diskReadMBps: Double? = nil,
        diskWriteMBps: Double? = nil,
        packagePowerW: Double? = nil,
        cpuTempC: Double? = nil
    ) {
        self.timestamp = timestamp
        self.cpuPercent = Self.sanitize(cpuPercent, min: 0, max: 100)
        self.memoryPressurePercent = Self.sanitize(memoryPressurePercent, min: 0, max: 100)
        self.memoryUsedGB = Self.sanitize(memoryUsedGB, min: 0)
        self.memoryTotalGB = Self.sanitize(memoryTotalGB, min: 0)
        self.diskFreeGB = Self.sanitize(diskFreeGB, min: 0)
        self.diskTotalGB = Self.sanitize(diskTotalGB, min: 0)
        self.networkDownloadMBps = Self.sanitize(networkDownloadMBps, min: 0)
        self.networkUploadMBps = Self.sanitize(networkUploadMBps, min: 0)
        self.diskReadMBps = Self.sanitize(diskReadMBps, min: 0)
        self.diskWriteMBps = Self.sanitize(diskWriteMBps, min: 0)
        self.packagePowerW = Self.sanitize(packagePowerW, min: 0)
        self.cpuTempC = Self.sanitize(cpuTempC, min: -40, max: 150)
    }

    public var networkTotalMBps: Double? {
        switch (networkDownloadMBps, networkUploadMBps) {
        case let (d?, u?): return d + u
        case let (d?, nil): return d
        case let (nil, u?): return u
        case (nil, nil): return nil
        }
    }

    public func value(for metric: StatsAlertMetric) -> Double? {
        switch metric {
        case .cpu: return cpuPercent
        case .memory: return memoryPressurePercent
        case .diskFree: return diskFreeGB
        case .network: return networkTotalMBps
        case .temperature: return cpuTempC
        }
    }

    public func value(for metric: StatsHistoryMetric) -> Double? {
        switch metric {
        case .cpu: return cpuPercent
        case .memory: return memoryPressurePercent
        case .networkDown: return networkDownloadMBps
        case .networkUp: return networkUploadMBps
        case .diskRead: return diskReadMBps
        case .diskWrite: return diskWriteMBps
        case .power: return packagePowerW
        case .temperature: return cpuTempC
        }
    }

    private static func sanitize(_ value: Double?, min lower: Double, max upper: Double? = nil) -> Double? {
        guard let v = value, v.isFinite else { return nil }
        if v < lower { return nil }
        if let upper, v > upper { return nil }
        return v
    }
}

// MARK: - 1. Threshold Alerts (Sustain, Hysteresis, Cooldown, Quiet Hours, Wake Grace)

public enum StatsAlertMetric: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case cpu
    case memory
    case diskFree = "disk_free"
    case network
    case temperature

    public var id: String { rawValue }

    /// 디스크 여유 공간은 임계치 이하일 때 알림을 울린다.
    public var isLowerBound: Bool {
        self == .diskFree
    }

    public var unitSymbol: String {
        switch self {
        case .cpu, .memory: return "%"
        case .diskFree: return "GB"
        case .network: return "MB/s"
        case .temperature: return "°C"
        }
    }

    public var defaultThreshold: Double {
        switch self {
        case .cpu: return 85
        case .memory: return 85
        case .diskFree: return 15
        case .network: return 50
        case .temperature: return 85
        }
    }

    public var defaultHysteresis: Double {
        switch self {
        case .cpu: return 10
        case .memory: return 8
        case .diskFree: return 5
        case .network: return 10
        case .temperature: return 6
        }
    }

    public var thresholdRange: ClosedRange<Double> {
        switch self {
        case .cpu: return 20...99
        case .memory: return 30...99
        case .diskFree: return 2...200
        case .network: return 1...500
        case .temperature: return 45...110
        }
    }
}

public struct StatsAlertRule: Identifiable, Codable, Sendable, Equatable {
    public var id: String { metric.rawValue }
    public var metric: StatsAlertMetric
    public var enabled: Bool
    public var threshold: Double
    public var hysteresis: Double
    public var sustainSeconds: TimeInterval
    public var cooldownSeconds: TimeInterval

    public init(
        metric: StatsAlertMetric,
        enabled: Bool = false,
        threshold: Double? = nil,
        hysteresis: Double? = nil,
        sustainSeconds: TimeInterval = 10,
        cooldownSeconds: TimeInterval = 300
    ) {
        self.metric = metric
        self.enabled = enabled
        self.threshold = threshold ?? metric.defaultThreshold
        self.hysteresis = max(0, hysteresis ?? metric.defaultHysteresis)
        self.sustainSeconds = max(0, sustainSeconds)
        self.cooldownSeconds = max(0, cooldownSeconds)
    }

    public var releaseThreshold: Double {
        if metric.isLowerBound {
            return threshold + hysteresis
        }
        return max(0, threshold - hysteresis)
    }

    private enum CodingKeys: String, CodingKey {
        case metric, enabled, threshold, hysteresis, sustainSeconds, cooldownSeconds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let metric = try c.decode(StatsAlertMetric.self, forKey: .metric)
        self.metric = metric
        self.enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? false
        self.threshold = (try? c.decode(Double.self, forKey: .threshold)) ?? metric.defaultThreshold
        self.hysteresis = max(0, (try? c.decode(Double.self, forKey: .hysteresis)) ?? metric.defaultHysteresis)
        self.sustainSeconds = max(0, (try? c.decode(TimeInterval.self, forKey: .sustainSeconds)) ?? 10)
        self.cooldownSeconds = max(0, (try? c.decode(TimeInterval.self, forKey: .cooldownSeconds)) ?? 300)
    }
}

public struct StatsQuietHours: Codable, Sendable, Equatable {
    public var enabled: Bool
    /// 0...1439 (분 단위, 예: 22:00 = 1320)
    public var startMinutes: Int
    /// 0...1439 (분 단위, 예: 07:00 = 420)
    public var endMinutes: Int

    public init(enabled: Bool = false, startMinutes: Int = 22 * 60, endMinutes: Int = 7 * 60) {
        self.enabled = enabled
        self.startMinutes = Self.clampMinutes(startMinutes)
        self.endMinutes = Self.clampMinutes(endMinutes)
    }

    public func isQuiet(at date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled else { return false }
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let current = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if startMinutes == endMinutes {
            return true
        }
        if startMinutes < endMinutes {
            return current >= startMinutes && current < endMinutes
        }
        // 야간 걸침 (예: 22:00 ~ 07:00)
        return current >= startMinutes || current < endMinutes
    }

    public static func formatMinutes(_ minutes: Int) -> String {
        let clamped = clampMinutes(minutes)
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }

    private static func clampMinutes(_ minutes: Int) -> Int {
        let mod = minutes % 1440
        return mod < 0 ? mod + 1440 : mod
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, startMinutes, endMinutes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? false
        self.startMinutes = Self.clampMinutes((try? c.decode(Int.self, forKey: .startMinutes)) ?? (22 * 60))
        self.endMinutes = Self.clampMinutes((try? c.decode(Int.self, forKey: .endMinutes)) ?? (7 * 60))
    }
}

public struct StatsAlertConfig: Codable, Sendable, Equatable {
    /// 기본값은 꺼짐.
    public var enabled: Bool
    /// 잠자기에서 깬 직후 튀는 값으로 알림이 울리지 않도록 억제하는 유예 시간(초).
    public var wakeGraceSeconds: TimeInterval
    public var quietHours: StatsQuietHours
    public var rules: [StatsAlertRule]

    public init(
        enabled: Bool = false,
        wakeGraceSeconds: TimeInterval = 15,
        quietHours: StatsQuietHours = StatsQuietHours(),
        rules: [StatsAlertRule]? = nil
    ) {
        self.enabled = enabled
        self.wakeGraceSeconds = max(0, wakeGraceSeconds)
        self.quietHours = quietHours
        self.rules = Self.normalizedRules(rules ?? Self.defaultRules)
    }

    public static var defaultRules: [StatsAlertRule] {
        StatsAlertMetric.allCases.map { StatsAlertRule(metric: $0, enabled: false) }
    }

    public static let `default` = StatsAlertConfig()

    public var hasAnyEnabledRule: Bool {
        enabled && rules.contains(where: \.enabled)
    }

    public func rule(for metric: StatsAlertMetric) -> StatsAlertRule {
        rules.first(where: { $0.metric == metric }) ?? StatsAlertRule(metric: metric, enabled: false)
    }

    public mutating func updateRule(_ updated: StatsAlertRule) {
        if let idx = rules.firstIndex(where: { $0.metric == updated.metric }) {
            rules[idx] = updated
        } else {
            rules.append(updated)
        }
    }

    private static func normalizedRules(_ incoming: [StatsAlertRule]) -> [StatsAlertRule] {
        var byMetric: [StatsAlertMetric: StatsAlertRule] = [:]
        for r in incoming {
            byMetric[r.metric] = r
        }
        return StatsAlertMetric.allCases.map { metric in
            byMetric[metric] ?? StatsAlertRule(metric: metric, enabled: false)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, wakeGraceSeconds, quietHours, rules
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? false
        self.wakeGraceSeconds = max(0, (try? c.decode(TimeInterval.self, forKey: .wakeGraceSeconds)) ?? 15)
        self.quietHours = (try? c.decode(StatsQuietHours.self, forKey: .quietHours)) ?? StatsQuietHours()
        let decodedRules = (try? c.decode([StatsAlertRule].self, forKey: .rules)) ?? Self.defaultRules
        self.rules = Self.normalizedRules(decodedRules)
    }

    public static func decodeCompatible(from raw: String) -> StatsAlertConfig {
        guard let data = raw.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(StatsAlertConfig.self, from: data) else {
            return .default
        }
        return parsed
    }
}

public struct StatsAlertEvent: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let metric: StatsAlertMetric
    public let value: Double
    public let threshold: Double
    public let sustainedSeconds: TimeInterval
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        metric: StatsAlertMetric,
        value: Double,
        threshold: Double,
        sustainedSeconds: TimeInterval,
        timestamp: Date
    ) {
        self.id = id
        self.metric = metric
        self.value = value
        self.threshold = threshold
        self.sustainedSeconds = sustainedSeconds
        self.timestamp = timestamp
    }
}

public struct StatsAlertRuleState: Sendable, Equatable {
    public var breachStart: Date?
    public var isActive: Bool
    public var lastAlertAt: Date?

    public init(breachStart: Date? = nil, isActive: Bool = false, lastAlertAt: Date? = nil) {
        self.breachStart = breachStart
        self.isActive = isActive
        self.lastAlertAt = lastAlertAt
    }
}

/// 순수 상태 머신 기반 임계치 알림 엔진.
/// 시각과 센서 값을 외부에서 주입받으므로 결정적 단위 테스트가 가능하다.
public final class StatsAlertEngine: @unchecked Sendable {
    private let lock = NSLock()
    private var states: [StatsAlertMetric: StatsAlertRuleState] = [:]
    private var lastWakeAt: Date?

    public init() {}

    public func recordWake(at date: Date) {
        lock.lock()
        lastWakeAt = date
        // 잠자기 직전 누적된 지속 타이머는 깨어난 뒤 오탐을 막기 위해 초기화한다.
        for metric in states.keys {
            states[metric]?.breachStart = nil
        }
        lock.unlock()
    }

    public func reset() {
        lock.lock()
        states.removeAll()
        lastWakeAt = nil
        lock.unlock()
    }

    public func state(for metric: StatsAlertMetric) -> StatsAlertRuleState {
        lock.lock()
        defer { lock.unlock() }
        return states[metric] ?? StatsAlertRuleState()
    }

    public func isInWakeGrace(at now: Date, config: StatsAlertConfig) -> Bool {
        lock.lock()
        let wake = lastWakeAt
        lock.unlock()
        guard let wake else { return false }
        let elapsed = now.timeIntervalSince(wake)
        return elapsed >= 0 && elapsed < config.wakeGraceSeconds
    }

    @discardableResult
    public func evaluate(
        sample: StatsTelemetrySample,
        config: StatsAlertConfig,
        at now: Date? = nil,
        calendar: Calendar = .current
    ) -> [StatsAlertEvent] {
        let evalTime = now ?? sample.timestamp
        lock.lock()
        defer { lock.unlock() }

        guard config.enabled else {
            states.removeAll()
            return []
        }

        // 잠자기에서 깬 직후 유예 시간 동안은 튀는 값을 무시한다.
        if let wake = lastWakeAt {
            let sinceWake = evalTime.timeIntervalSince(wake)
            if sinceWake >= 0 && sinceWake < config.wakeGraceSeconds {
                for metric in states.keys {
                    states[metric]?.breachStart = nil
                }
                return []
            }
        }

        let quiet = config.quietHours.isQuiet(at: evalTime, calendar: calendar)
        var emitted: [StatsAlertEvent] = []

        for rule in config.rules {
            guard rule.enabled else {
                states[rule.metric] = StatsAlertRuleState()
                continue
            }

            // 측정 불가(nil)이면 0으로 치지 않고 알림을 내지 않는다.
            guard let value = sample.value(for: rule.metric), value.isFinite else {
                var st = states[rule.metric] ?? StatsAlertRuleState()
                st.breachStart = nil
                states[rule.metric] = st
                continue
            }

            var st = states[rule.metric] ?? StatsAlertRuleState()
            let breached: Bool
            let released: Bool
            if rule.metric.isLowerBound {
                breached = value <= rule.threshold
                released = value >= rule.releaseThreshold
            } else {
                breached = value >= rule.threshold
                released = value <= rule.releaseThreshold
            }

            if breached {
                if st.breachStart == nil {
                    st.breachStart = evalTime
                }
                let sustained = max(0, evalTime.timeIntervalSince(st.breachStart ?? evalTime))
                if sustained >= rule.sustainSeconds {
                    let cooldownReady: Bool
                    if let last = st.lastAlertAt {
                        cooldownReady = evalTime.timeIntervalSince(last) >= rule.cooldownSeconds
                    } else {
                        cooldownReady = true
                    }

                    // 아직 미발동이거나(히스테리시스 해제 이후 첫 발동), 재알림 간격이 지났을 때 발동
                    let shouldFire: Bool
                    if !st.isActive {
                        shouldFire = cooldownReady
                    } else {
                        shouldFire = rule.cooldownSeconds > 0 && cooldownReady
                    }

                    if shouldFire && !quiet {
                        st.isActive = true
                        st.lastAlertAt = evalTime
                        emitted.append(
                            StatsAlertEvent(
                                metric: rule.metric,
                                value: value,
                                threshold: rule.threshold,
                                sustainedSeconds: sustained,
                                timestamp: evalTime
                            )
                        )
                    }
                }
            } else if released {
                st.isActive = false
                st.breachStart = nil
            } else {
                // 히스테리시스 구간: 아직 활성 경보가 아니라면 지속 타이머만 리셋, 활성 경보는 해제 기준 도달 전까지 유지
                if !st.isActive {
                    st.breachStart = nil
                }
            }

            states[rule.metric] = st
        }

        return emitted
    }
}

// MARK: - 2. Menu Bar Configuration & Preview Renderer

public enum StatsMenuBarItemKind: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case cpu
    case memory
    case diskFree = "disk_free"
    case network
    case power
    case temperature

    public var id: String { rawValue }

    public var shortPrefix: String {
        switch self {
        case .cpu: return "CPU"
        case .memory: return "RAM"
        case .diskFree: return "SSD"
        case .network: return "NET"
        case .power: return "PWR"
        case .temperature: return "TMP"
        }
    }

    public var defaultMaxScale: Double {
        switch self {
        case .cpu, .memory: return 100
        case .diskFree: return 512
        case .network: return 50
        case .power: return 60
        case .temperature: return 105
        }
    }
}

public enum StatsMenuBarDisplayStyle: String, CaseIterable, Codable, Sendable, Hashable {
    case numeric
    case miniGraph = "mini_graph"
    case both
}

public struct StatsMenuBarItemConfig: Identifiable, Codable, Sendable, Equatable {
    public var id: String { kind.rawValue }
    public var kind: StatsMenuBarItemKind
    public var enabled: Bool
    public var displayStyle: StatsMenuBarDisplayStyle

    public init(
        kind: StatsMenuBarItemKind,
        enabled: Bool = false,
        displayStyle: StatsMenuBarDisplayStyle = .numeric
    ) {
        self.kind = kind
        self.enabled = enabled
        self.displayStyle = displayStyle
    }

    private enum CodingKeys: String, CodingKey {
        case kind, enabled, displayStyle
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try c.decode(StatsMenuBarItemKind.self, forKey: .kind)
        self.enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? false
        self.displayStyle = (try? c.decode(StatsMenuBarDisplayStyle.self, forKey: .displayStyle)) ?? .numeric
    }
}

public struct StatsMenuBarConfig: Codable, Sendable, Equatable {
    public var items: [StatsMenuBarItemConfig]

    public init(items: [StatsMenuBarItemConfig]? = nil) {
        self.items = Self.normalizedItems(items ?? Self.defaultItems)
    }

    public static var defaultItems: [StatsMenuBarItemConfig] {
        [
            StatsMenuBarItemConfig(kind: .cpu, enabled: true, displayStyle: .numeric),
            StatsMenuBarItemConfig(kind: .memory, enabled: true, displayStyle: .numeric),
            StatsMenuBarItemConfig(kind: .network, enabled: false, displayStyle: .numeric),
            StatsMenuBarItemConfig(kind: .diskFree, enabled: false, displayStyle: .numeric),
            StatsMenuBarItemConfig(kind: .power, enabled: false, displayStyle: .numeric),
            StatsMenuBarItemConfig(kind: .temperature, enabled: false, displayStyle: .numeric)
        ]
    }

    public static let `default` = StatsMenuBarConfig()

    public var enabledItems: [StatsMenuBarItemConfig] {
        items.filter(\.enabled)
    }

    public mutating func setEnabled(_ enabled: Bool, for kind: StatsMenuBarItemKind) {
        guard let idx = items.firstIndex(where: { $0.kind == kind }) else { return }
        items[idx].enabled = enabled
    }

    public mutating func setDisplayStyle(_ style: StatsMenuBarDisplayStyle, for kind: StatsMenuBarItemKind) {
        guard let idx = items.firstIndex(where: { $0.kind == kind }) else { return }
        items[idx].displayStyle = style
    }

    public mutating func moveItem(kind: StatsMenuBarItemKind, offset: Int) {
        guard let idx = items.firstIndex(where: { $0.kind == kind }) else { return }
        let target = idx + offset
        guard target >= 0 && target < items.count && target != idx else { return }
        let item = items.remove(at: idx)
        items.insert(item, at: target)
    }

    public mutating func moveItem(from sourceIndex: Int, to destinationIndex: Int) {
        guard sourceIndex >= 0, sourceIndex < items.count,
              destinationIndex >= 0, destinationIndex < items.count,
              sourceIndex != destinationIndex else { return }
        let item = items.remove(at: sourceIndex)
        items.insert(item, at: destinationIndex)
    }

    private static func normalizedItems(_ incoming: [StatsMenuBarItemConfig]) -> [StatsMenuBarItemConfig] {
        var result: [StatsMenuBarItemConfig] = []
        var seen: Set<StatsMenuBarItemKind> = []
        for item in incoming where !seen.contains(item.kind) {
            seen.insert(item.kind)
            result.append(item)
        }
        for kind in StatsMenuBarItemKind.allCases where !seen.contains(kind) {
            result.append(StatsMenuBarItemConfig(kind: kind, enabled: false, displayStyle: .numeric))
        }
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case items
        case metric
        case legacyMetric = "menubar_metrics"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let decodedItems = try? c.decode([StatsMenuBarItemConfig].self, forKey: .items), !decodedItems.isEmpty {
            self.items = Self.normalizedItems(decodedItems)
            return
        }
        if let legacy = (try? c.decode(String.self, forKey: .metric))
            ?? (try? c.decode(String.self, forKey: .legacyMetric)) {
            self = Self.fromLegacyMetricString(legacy)
            return
        }
        self.items = Self.defaultItems
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(items, forKey: .items)
    }

    /// 이전 버전의 단일 문자열 설정(`cpu_mem`, `cpu_only`, `power_temp`, `net_speed`)을 새 구성으로 무손실 변환한다.
    public static func fromLegacyMetricString(_ raw: String) -> StatsMenuBarConfig {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch trimmed {
        case "cpu_only":
            return StatsMenuBarConfig(items: [
                StatsMenuBarItemConfig(kind: .cpu, enabled: true, displayStyle: .numeric)
            ])
        case "power_temp":
            return StatsMenuBarConfig(items: [
                StatsMenuBarItemConfig(kind: .power, enabled: true, displayStyle: .numeric),
                StatsMenuBarItemConfig(kind: .temperature, enabled: true, displayStyle: .numeric)
            ])
        case "net_speed":
            return StatsMenuBarConfig(items: [
                StatsMenuBarItemConfig(kind: .network, enabled: true, displayStyle: .numeric)
            ])
        case "cpu_mem":
            return StatsMenuBarConfig(items: [
                StatsMenuBarItemConfig(kind: .cpu, enabled: true, displayStyle: .numeric),
                StatsMenuBarItemConfig(kind: .memory, enabled: true, displayStyle: .numeric)
            ])
        default:
            return .default
        }
    }

    /// JSON(신규/구형)과 구형 단일 문자열을 모두 안전하게 디코드한다.
    public static func decodeCompatible(from raw: String) -> StatsMenuBarConfig {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .default }
        if trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
           let parsed = try? JSONDecoder().decode(StatsMenuBarConfig.self, from: data) {
            return parsed
        }
        return fromLegacyMetricString(trimmed)
    }
}

public enum StatsMenuBarRenderer {
    // U+2581..U+2588 블록 기호(이모지 아님)
    private static let sparkBlocks: [Character] = ["▁", "▂", "▃", "▄", "▅", "▆", "▇", "█"]

    public static func sparklineGlyphs(values: [Double], maxScale: Double, width: Int = 5) -> String {
        let clampedWidth = max(2, min(12, width))
        guard !values.isEmpty else {
            return String(repeating: "▁", count: clampedWidth)
        }
        let tail = Array(values.suffix(clampedWidth))
        let ceiling = max(0.01, max(maxScale, tail.max() ?? 0.01))
        var out = ""
        if tail.count < clampedWidth {
            out += String(repeating: "▁", count: clampedWidth - tail.count)
        }
        for v in tail {
            let norm = min(1.0, max(0.0, (v.isFinite ? v : 0) / ceiling))
            let idx = min(sparkBlocks.count - 1, max(0, Int((norm * Double(sparkBlocks.count - 1)).rounded())))
            out.append(sparkBlocks[idx])
        }
        return out
    }

    public static func numericText(for kind: StatsMenuBarItemKind, sample: StatsTelemetrySample) -> String {
        switch kind {
        case .cpu:
            guard let v = sample.cpuPercent else { return "CPU --" }
            return String(format: "CPU %d%%", Int(v.rounded()))
        case .memory:
            if let used = sample.memoryUsedGB {
                return String(format: "%.1fG", used)
            }
            if let pct = sample.memoryPressurePercent {
                return String(format: "RAM %d%%", Int(pct.rounded()))
            }
            return "RAM --"
        case .diskFree:
            guard let free = sample.diskFreeGB else { return "SSD --" }
            return String(format: "%.0fG", free)
        case .network:
            guard let d = sample.networkDownloadMBps, let u = sample.networkUploadMBps else {
                return "NET --"
            }
            return String(format: "D%.1f U%.1f", d, u)
        case .power:
            guard let p = sample.packagePowerW else { return "PWR --" }
            return String(format: "%.1fW", p)
        case .temperature:
            guard let t = sample.cpuTempC else { return "--°C" }
            return String(format: "%.0f°C", t)
        }
    }

    public static func renderItem(
        _ item: StatsMenuBarItemConfig,
        sample: StatsTelemetrySample,
        history: [Double]
    ) -> String {
        let numeric = numericText(for: item.kind, sample: sample)
        let graph = sparklineGlyphs(values: history, maxScale: item.kind.defaultMaxScale, width: 5)
        switch item.displayStyle {
        case .numeric:
            return numeric
        case .miniGraph:
            return "\(item.kind.shortPrefix) \(graph)"
        case .both:
            return "\(numeric) \(graph)"
        }
    }

    public static func renderSummary(
        config: StatsMenuBarConfig,
        sample: StatsTelemetrySample,
        histories: [StatsMenuBarItemKind: [Double]] = [:],
        privacyCameraActive: Bool = false,
        privacyMicActive: Bool = false,
        maxLength: Int = 36
    ) -> String {
        var parts: [String] = []
        if privacyCameraActive {
            parts.append("CAM")
        } else if privacyMicActive {
            parts.append("MIC")
        }

        let active = config.enabledItems
        if active.isEmpty {
            parts.append(numericText(for: .cpu, sample: sample))
        } else {
            for item in active {
                parts.append(renderItem(item, sample: sample, history: histories[item.kind] ?? []))
            }
        }
        let joined = parts.joined(separator: " ")
        return String(joined.prefix(max(12, maxLength)))
    }
}

// MARK: - 3. Bounded Multi-Tier History Store (Live / 1h / 24h with Rollup)

public enum StatsHistoryRange: String, CaseIterable, Codable, Sendable, Hashable {
    case live
    case oneHour = "1h"
    case twentyFourHours = "24h"
}

public enum StatsHistoryMetric: String, CaseIterable, Codable, Sendable, Hashable {
    case cpu
    case memory
    case networkDown = "network_down"
    case networkUp = "network_up"
    case diskRead = "disk_read"
    case diskWrite = "disk_write"
    case power
    case temperature
}

public struct StatsMetricAccumulator: Codable, Sendable, Equatable {
    public var sum: Double
    public var minValue: Double
    public var maxValue: Double
    public var count: Int

    public init(value: Double) {
        self.sum = value
        self.minValue = value
        self.maxValue = value
        self.count = 1
    }

    public var average: Double {
        count > 0 ? sum / Double(count) : 0
    }

    public mutating func add(_ value: Double) {
        guard value.isFinite else { return }
        sum += value
        if value < minValue { minValue = value }
        if value > maxValue { maxValue = value }
        count += 1
    }
}

public struct StatsHistoryBucket: Codable, Sendable, Equatable {
    public let bucketStart: TimeInterval
    public var metrics: [StatsHistoryMetric: StatsMetricAccumulator]

    public init(bucketStart: TimeInterval, metrics: [StatsHistoryMetric: StatsMetricAccumulator] = [:]) {
        self.bucketStart = bucketStart
        self.metrics = metrics
    }

    public mutating func ingest(_ sample: StatsTelemetrySample) {
        for metric in StatsHistoryMetric.allCases {
            guard let val = sample.value(for: metric), val.isFinite else { continue }
            if var acc = metrics[metric] {
                acc.add(val)
                metrics[metric] = acc
            } else {
                metrics[metric] = StatsMetricAccumulator(value: val)
            }
        }
    }

    public func average(for metric: StatsHistoryMetric) -> Double? {
        metrics[metric]?.average
    }
}

/// 보관 개수 상한을 유지하면서 오래된 샘플을 1분(1시간 창)·15분(24시간 창) 버킷으로 자동 롤업하는 저장소.
public final class StatsHistoryStore: @unchecked Sendable {
    public let liveCapacity: Int
    public let hourBucketCapacity: Int
    public let dayBucketCapacity: Int
    public let hourBucketSeconds: TimeInterval
    public let dayBucketSeconds: TimeInterval

    private let lock = NSLock()
    private var liveSamples: [StatsTelemetrySample] = []
    private var hourBuckets: [StatsHistoryBucket] = []
    private var dayBuckets: [StatsHistoryBucket] = []

    public init(
        liveCapacity: Int = 60,
        hourBucketCapacity: Int = 60,
        dayBucketCapacity: Int = 96,
        hourBucketSeconds: TimeInterval = 60,
        dayBucketSeconds: TimeInterval = 900
    ) {
        self.liveCapacity = max(1, liveCapacity)
        self.hourBucketCapacity = max(1, hourBucketCapacity)
        self.dayBucketCapacity = max(1, dayBucketCapacity)
        self.hourBucketSeconds = max(1, hourBucketSeconds)
        self.dayBucketSeconds = max(1, dayBucketSeconds)
    }

    public var maxTotalStoredPoints: Int {
        liveCapacity + hourBucketCapacity + dayBucketCapacity
    }

    public var totalStoredPoints: Int {
        lock.lock()
        defer { lock.unlock() }
        return liveSamples.count + hourBuckets.count + dayBuckets.count
    }

    public func record(_ sample: StatsTelemetrySample) {
        lock.lock()
        defer { lock.unlock() }

        liveSamples.append(sample)
        if liveSamples.count > liveCapacity {
            liveSamples.removeFirst(liveSamples.count - liveCapacity)
        }

        let ts = sample.timestamp.timeIntervalSince1970
        ingestBucket(
            into: &hourBuckets,
            sample: sample,
            bucketStart: floor(ts / hourBucketSeconds) * hourBucketSeconds,
            capacity: hourBucketCapacity
        )
        ingestBucket(
            into: &dayBuckets,
            sample: sample,
            bucketStart: floor(ts / dayBucketSeconds) * dayBucketSeconds,
            capacity: dayBucketCapacity
        )
    }

    public func reset() {
        lock.lock()
        liveSamples.removeAll(keepingCapacity: false)
        hourBuckets.removeAll(keepingCapacity: false)
        dayBuckets.removeAll(keepingCapacity: false)
        lock.unlock()
    }

    public func bucketCount(for range: StatsHistoryRange) -> Int {
        lock.lock()
        defer { lock.unlock() }
        switch range {
        case .live: return liveSamples.count
        case .oneHour: return hourBuckets.count
        case .twentyFourHours: return dayBuckets.count
        }
    }

    /// 측정 불가(`nil`)를 보존한 시계열을 반환한다.
    public func optionalSeries(for metric: StatsHistoryMetric, range: StatsHistoryRange) -> [Double?] {
        lock.lock()
        defer { lock.unlock() }
        switch range {
        case .live:
            return liveSamples.map { $0.value(for: metric) }
        case .oneHour:
            return hourBuckets.map { $0.average(for: metric) }
        case .twentyFourHours:
            return dayBuckets.map { $0.average(for: metric) }
        }
    }

    /// 그래프 렌더링용 유효 시계열(측정 불가 항목은 제외, 모두 측정 불가면 빈 배열).
    public func series(for metric: StatsHistoryMetric, range: StatsHistoryRange) -> [Double] {
        optionalSeries(for: metric, range: range).compactMap { $0 }
    }

    public func estimatedBytes() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        let liveBytes = liveSamples.count * MemoryLayout<StatsTelemetrySample>.stride
        let bucketBytes = (hourBuckets.count + dayBuckets.count) * 256
        return UInt64(liveBytes + bucketBytes)
    }

    private func ingestBucket(
        into buckets: inout [StatsHistoryBucket],
        sample: StatsTelemetrySample,
        bucketStart: TimeInterval,
        capacity: Int
    ) {
        if let lastIdx = buckets.indices.last, buckets[lastIdx].bucketStart == bucketStart {
            buckets[lastIdx].ingest(sample)
        } else if let existingIdx = buckets.firstIndex(where: { $0.bucketStart == bucketStart }) {
            buckets[existingIdx].ingest(sample)
        } else {
            var bucket = StatsHistoryBucket(bucketStart: bucketStart)
            bucket.ingest(sample)
            buckets.append(bucket)
            buckets.sort { $0.bucketStart < $1.bucketStart }
            if buckets.count > capacity {
                buckets.removeFirst(buckets.count - capacity)
            }
        }
    }
}

// MARK: - 4. Low-Overhead Sampling Gate Controller

public enum StatsSamplingMode: String, Sendable, Equatable {
    /// 화면이 닫혀 있고, 메뉴바 미고정이며, 알림도 꺼져 있음 -> 0회 측정.
    case idle
    /// 화면은 닫혀 있고 알림은 꺼져 있으나 메뉴바에만 고정 -> 경량 측정만 수행.
    case menuBarOnly
    /// 화면은 닫혀 있으나 임계치 알림이 켜져 있음 -> 알림 감시용 측정 수행.
    case alertWatch
    /// 스튜디오/팝오버 화면이 열려 있음 -> 전체 측정 수행.
    case foregroundFull
}

public enum StatsSamplingPolicy {
    public static func resolve(
        isUIVisible: Bool,
        isMenuBarPinned: Bool,
        hasActiveAlerts: Bool
    ) -> StatsSamplingMode {
        if isUIVisible { return .foregroundFull }
        if hasActiveAlerts { return .alertWatch }
        if isMenuBarPinned { return .menuBarOnly }
        return .idle
    }
}

/// 화면 열림/닫힘, 메뉴바 고정, 알림 활성화 여부에 따라 불필요한 측정을 차단하는 컨트롤러.
public final class StatsSamplingController: @unchecked Sendable {
    private let lock = NSLock()
    private var isUIVisible: Bool = false
    private var isMenuBarPinned: Bool = false
    private var hasActiveAlerts: Bool = false

    private var _fullSampleCount: Int = 0
    private var _lightSampleCount: Int = 0
    private var _skippedTickCount: Int = 0

    public init() {}

    public var currentMode: StatsSamplingMode {
        lock.lock()
        defer { lock.unlock() }
        return StatsSamplingPolicy.resolve(
            isUIVisible: isUIVisible,
            isMenuBarPinned: isMenuBarPinned,
            hasActiveAlerts: hasActiveAlerts
        )
    }

    public var fullSampleCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _fullSampleCount
    }

    public var lightSampleCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _lightSampleCount
    }

    public var totalSampleCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _fullSampleCount + _lightSampleCount
    }

    public var skippedTickCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _skippedTickCount
    }

    public func updateState(
        isUIVisible: Bool? = nil,
        isMenuBarPinned: Bool? = nil,
        hasActiveAlerts: Bool? = nil
    ) {
        lock.lock()
        if let isUIVisible { self.isUIVisible = isUIVisible }
        if let isMenuBarPinned { self.isMenuBarPinned = isMenuBarPinned }
        if let hasActiveAlerts { self.hasActiveAlerts = hasActiveAlerts }
        lock.unlock()
    }

    public func resetCounters() {
        lock.lock()
        _fullSampleCount = 0
        _lightSampleCount = 0
        _skippedTickCount = 0
        lock.unlock()
    }

    /// 스케줄러 틱이 들어왔을 때 현재 모드에 맞는 측정만 수행한다.
    /// `.idle` 상태에서는 어떤 측정 클로저도 호출하지 않는다.
    @discardableResult
    public func handleTick(
        fullSample: () -> Void,
        lightSample: () -> Void
    ) -> StatsSamplingMode {
        let mode = currentMode
        switch mode {
        case .idle:
            lock.lock()
            _skippedTickCount += 1
            lock.unlock()
        case .menuBarOnly:
            lightSample()
            lock.lock()
            _lightSampleCount += 1
            lock.unlock()
        case .alertWatch, .foregroundFull:
            fullSample()
            lock.lock()
            _fullSampleCount += 1
            lock.unlock()
        }
        return mode
    }
}

// MARK: - 5. Bluetooth Peripheral Battery Parser (Public IOKit HID Properties)

public enum BluetoothBatteryKind: String, Codable, Sendable, Equatable, CaseIterable {
    case keyboard
    case mouse
    case trackpad
    case headphones
    case controller
    case other

    public var symbolName: String {
        switch self {
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse"
        case .trackpad: return "hand.draw"
        case .headphones: return "headphones"
        case .controller: return "gamecontroller"
        case .other: return "dot.radiowaves.left.and.right"
        }
    }
}

public struct BluetoothPeripheralBattery: Identifiable, Sendable, Codable, Equatable {
    public let id: String
    public let name: String
    public let kind: BluetoothBatteryKind
    /// Valid range 0...100. `nil` means unreadable/unavailable (never fabricated).
    public let batteryPercent: Int?
    public let isCharging: Bool?
    public let transport: String

    public var isReadable: Bool { batteryPercent != nil }

    public init(
        id: String,
        name: String,
        kind: BluetoothBatteryKind,
        batteryPercent: Int? = nil,
        isCharging: Bool? = nil,
        transport: String = "Bluetooth"
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        if let pct = batteryPercent, (0...100).contains(pct) {
            self.batteryPercent = pct
        } else {
            self.batteryPercent = nil
        }
        self.isCharging = isCharging
        self.transport = transport
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "id": id,
            "name": name,
            "kind": kind.rawValue,
            "transport": transport,
            "is_readable": isReadable
        ]
        if let batteryPercent {
            dict["battery_percent"] = batteryPercent
        } else {
            dict["battery_percent"] = NSNull()
        }
        if let isCharging {
            dict["is_charging"] = isCharging
        }
        return dict
    }
}

public enum BluetoothBatteryParser {
    /// Parses public IORegistry HID property dictionaries (`AppleDeviceManagementHIDEventService`, `IOHIDDevice`)
    /// into deduplicated, sorted Bluetooth peripheral battery entries.
    /// Devices that do not expose a valid 0...100 `BatteryPercent` keep `batteryPercent == nil`.
    public static func parse(entries: [[String: Any]]) -> [BluetoothPeripheralBattery] {
        var byKey: [String: BluetoothPeripheralBattery] = [:]

        for props in entries {
            guard let transport = extractTransport(from: props),
                  isBluetoothTransport(transport) else {
                continue
            }

            let rawName = (props["Product"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rawAddress = (props["DeviceAddress"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rawSerial = (props["SerialNumber"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            guard !rawName.isEmpty || !rawAddress.isEmpty || !rawSerial.isEmpty else {
                continue
            }

            let displayName = rawName.isEmpty ? "Bluetooth Device" : rawName
            let dedupKey: String
            if !rawAddress.isEmpty {
                dedupKey = "addr:\(rawAddress.lowercased())"
            } else if !rawSerial.isEmpty {
                dedupKey = "sn:\(rawSerial.lowercased())"
            } else {
                dedupKey = "name:\(displayName.lowercased())"
            }

            let battery = parseBatteryPercent(from: props["BatteryPercent"])
            let charging = parseChargingState(from: props)
            let kind = classifyKind(name: displayName)

            let candidate = BluetoothPeripheralBattery(
                id: dedupKey,
                name: displayName,
                kind: kind,
                batteryPercent: battery,
                isCharging: charging,
                transport: transport
            )

            if let existing = byKey[dedupKey] {
                if !existing.isReadable && candidate.isReadable {
                    byKey[dedupKey] = candidate
                } else if existing.isReadable == candidate.isReadable,
                          existing.isCharging == nil,
                          candidate.isCharging != nil {
                    byKey[dedupKey] = candidate
                }
            } else {
                byKey[dedupKey] = candidate
            }
        }

        return byKey.values.sorted { lhs, rhs in
            switch (lhs.batteryPercent, rhs.batteryPercent) {
            case let (l?, r?):
                if l != r { return l < r }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }
    }

    public static func isBluetoothTransport(_ transport: String) -> Bool {
        let lower = transport.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower == "bluetooth"
            || lower == "bluetooth low energy"
            || lower == "ble"
            || lower == "bt"
            || lower.contains("bluetooth")
    }

    public static func parseBatteryPercent(from raw: Any?) -> Int? {
        guard let raw else { return nil }
        let candidate: Int?
        if let num = raw as? NSNumber {
            // Reject booleans bridged as NSNumber
            if CFGetTypeID(num) == CFBooleanGetTypeID() { return nil }
            let d = num.doubleValue
            guard d.isFinite else { return nil }
            candidate = Int(d.rounded())
        } else if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "%", with: "")
            guard let d = Double(trimmed), d.isFinite else { return nil }
            candidate = Int(d.rounded())
        } else {
            return nil
        }
        guard let value = candidate, (0...100).contains(value) else { return nil }
        return value
    }

    public static func classifyKind(name: String) -> BluetoothBatteryKind {
        let lower = name.lowercased()
        if lower.contains("keyboard") || lower.contains("keychron") {
            return .keyboard
        }
        if lower.contains("trackpad") {
            return .trackpad
        }
        if lower.contains("mouse") || lower.contains("mx master") || lower.contains("mx anywhere") {
            return .mouse
        }
        if lower.contains("airpods") || lower.contains("headphone") || lower.contains("headset")
            || lower.contains("beats") || lower.contains("buds") || lower.contains("earphone") {
            return .headphones
        }
        if lower.contains("controller") || lower.contains("gamepad") || lower.contains("xbox")
            || lower.contains("dualshock") || lower.contains("dualsense") {
            return .controller
        }
        return .other
    }

    private static func extractTransport(from props: [String: Any]) -> String? {
        if let transport = props["Transport"] as? String {
            let trimmed = transport.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    private static func parseChargingState(from props: [String: Any]) -> Bool? {
        if let flag = props["IsCharging"] as? Bool {
            return flag
        }
        if let num = props["IsCharging"] as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue
            }
            return num.intValue != 0
        }
        return nil
    }
}
