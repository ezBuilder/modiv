import Combine
import Foundation

// MARK: - EQ Snapshot & Legacy Compatibility

public struct AudioEQSnapshot: Codable, Sendable, Equatable {
    public var preset: EQPreset
    public var gains: [Float]
    public var enabled: Bool

    public init(
        preset: EQPreset = .flat,
        gains: [Float]? = nil,
        enabled: Bool = true
    ) {
        self.preset = preset
        let source = gains ?? preset.defaultGains
        self.gains = Self.normalizeGains(source, fallback: preset.defaultGains)
        self.enabled = enabled
    }

    public static func normalizeGains(_ raw: [Float], fallback: [Float]) -> [Float] {
        let expected = EQPreset.centerFrequencies.count
        var result = [Float](repeating: 0, count: expected)
        for idx in 0..<expected {
            let value = idx < raw.count ? raw[idx] : (idx < fallback.count ? fallback[idx] : 0)
            result[idx] = value.isFinite ? min(12.0, max(-12.0, value)) : 0
        }
        return result
    }

    /// 기존 Vault KV(`eq_preset`, `eq_gains_json`, `eq_enabled`)를 하위 호환 방식으로 디코딩한다.
    public static func decodeLegacy(
        presetRaw: String?,
        gainsJSON: String?,
        enabledRaw: String?
    ) -> AudioEQSnapshot {
        let preset = presetRaw.flatMap(EQPreset.init(rawValue:)) ?? .flat
        let enabled = enabledRaw != "false"
        if preset == .custom,
           let gainsJSON,
           let data = gainsJSON.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([Float].self, from: data),
           !decoded.isEmpty {
            return AudioEQSnapshot(preset: .custom, gains: decoded, enabled: enabled)
        }
        return AudioEQSnapshot(preset: preset, gains: preset.defaultGains, enabled: enabled)
    }

    enum CodingKeys: String, CodingKey {
        case preset
        case gains
        case enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let preset = (try? c.decode(EQPreset.self, forKey: .preset)) ?? .flat
        let rawGains = try? c.decode([Float].self, forKey: .gains)
        let enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        self.init(preset: preset, gains: rawGains, enabled: enabled)
    }
}

// MARK: - Quick Config Model

public struct AudioQuickConfig: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var name: String
    public var outputDeviceUID: String?
    public var outputDeviceName: String?
    public var outputVolume: Float?
    public var outputMuted: Bool?
    public var inputDeviceUID: String?
    public var inputDeviceName: String?
    public var inputVolume: Float?
    public var inputMuted: Bool?
    public var appMixRules: [AppMixRule]
    public var eq: AudioEQSnapshot
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        outputDeviceUID: String? = nil,
        outputDeviceName: String? = nil,
        outputVolume: Float? = nil,
        outputMuted: Bool? = nil,
        inputDeviceUID: String? = nil,
        inputDeviceName: String? = nil,
        inputVolume: Float? = nil,
        inputMuted: Bool? = nil,
        appMixRules: [AppMixRule] = [],
        eq: AudioEQSnapshot = AudioEQSnapshot(),
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.outputDeviceUID = outputDeviceUID?.isEmpty == true ? nil : outputDeviceUID
        self.outputDeviceName = outputDeviceName?.isEmpty == true ? nil : outputDeviceName
        self.outputVolume = outputVolume.map { min(1.0, max(0.0, $0)) }
        self.outputMuted = outputMuted
        self.inputDeviceUID = inputDeviceUID?.isEmpty == true ? nil : inputDeviceUID
        self.inputDeviceName = inputDeviceName?.isEmpty == true ? nil : inputDeviceName
        self.inputVolume = inputVolume.map { min(1.0, max(0.0, $0)) }
        self.inputMuted = inputMuted
        self.appMixRules = appMixRules
        self.eq = eq
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public static func capture(
        name: String,
        from state: AudioSystemState,
        at now: Date = Date()
    ) -> AudioQuickConfig {
        AudioQuickConfig(
            name: name,
            outputDeviceUID: state.outputDeviceUID,
            outputDeviceName: state.outputDeviceName,
            outputVolume: state.outputVolume,
            outputMuted: state.outputMuted,
            inputDeviceUID: state.inputDeviceUID,
            inputDeviceName: state.inputDeviceName,
            inputVolume: state.inputVolume,
            inputMuted: state.inputMuted,
            appMixRules: state.appMixRules,
            eq: state.eq,
            createdAt: now,
            updatedAt: now
        )
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case outputDeviceUID
        case outputDeviceName
        case outputVolume
        case outputMuted
        case inputDeviceUID
        case inputDeviceName
        case inputVolume
        case inputMuted
        case appMixRules
        case eq
        case createdAt
        case updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        let name = (try? c.decode(String.self, forKey: .name)) ?? "Config"
        let outUID = try? c.decode(String.self, forKey: .outputDeviceUID)
        let outName = try? c.decode(String.self, forKey: .outputDeviceName)
        let outVol = try? c.decode(Float.self, forKey: .outputVolume)
        let outMuted = try? c.decode(Bool.self, forKey: .outputMuted)
        let inUID = try? c.decode(String.self, forKey: .inputDeviceUID)
        let inName = try? c.decode(String.self, forKey: .inputDeviceName)
        let inVol = try? c.decode(Float.self, forKey: .inputVolume)
        let inMuted = try? c.decode(Bool.self, forKey: .inputMuted)
        let rules = (try? c.decode([AppMixRule].self, forKey: .appMixRules)) ?? []
        let eq = (try? c.decode(AudioEQSnapshot.self, forKey: .eq)) ?? AudioEQSnapshot()
        let created = (try? c.decode(Date.self, forKey: .createdAt)) ?? Date(timeIntervalSince1970: 0)
        let updated = (try? c.decode(Date.self, forKey: .updatedAt)) ?? created
        self.init(
            id: id,
            name: name,
            outputDeviceUID: outUID,
            outputDeviceName: outName,
            outputVolume: outVol,
            outputMuted: outMuted,
            inputDeviceUID: inUID,
            inputDeviceName: inName,
            inputVolume: inVol,
            inputMuted: inMuted,
            appMixRules: rules,
            eq: eq,
            createdAt: created,
            updatedAt: updated
        )
    }

    public static func decodeListCompatible(from json: String) -> [AudioQuickConfig] {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([AudioQuickConfig].self, from: data) else {
            return []
        }
        return decoded
    }
}

// MARK: - System State Snapshot & Injectable Backend

public struct AudioSystemState: Sendable, Equatable {
    public var outputDeviceUID: String?
    public var outputDeviceName: String?
    public var outputVolume: Float
    public var outputMuted: Bool
    public var inputDeviceUID: String?
    public var inputDeviceName: String?
    public var inputVolume: Float
    public var inputMuted: Bool
    public var appMixRules: [AppMixRule]
    public var eq: AudioEQSnapshot

    public init(
        outputDeviceUID: String? = nil,
        outputDeviceName: String? = nil,
        outputVolume: Float = 0.5,
        outputMuted: Bool = false,
        inputDeviceUID: String? = nil,
        inputDeviceName: String? = nil,
        inputVolume: Float = 0.5,
        inputMuted: Bool = false,
        appMixRules: [AppMixRule] = [],
        eq: AudioEQSnapshot = AudioEQSnapshot()
    ) {
        self.outputDeviceUID = outputDeviceUID
        self.outputDeviceName = outputDeviceName
        self.outputVolume = min(1.0, max(0.0, outputVolume))
        self.outputMuted = outputMuted
        self.inputDeviceUID = inputDeviceUID
        self.inputDeviceName = inputDeviceName
        self.inputVolume = min(1.0, max(0.0, inputVolume))
        self.inputMuted = inputMuted
        self.appMixRules = appMixRules
        self.eq = eq
    }
}

public protocol AudioQuickConfigBackend: AnyObject {
    func listDevices() -> [AudioDeviceInfo]
    func captureState() -> AudioSystemState
    func setDefaultOutputDevice(id: UInt32) -> Bool
    func setDefaultInputDevice(id: UInt32) -> Bool
    func setOutputVolume(_ volume: Float) -> Bool
    func setOutputMuted(_ muted: Bool) -> Bool
    func setInputVolume(_ volume: Float) -> Bool
    func setInputMuted(_ muted: Bool) -> Bool
    func applyAppMixRules(_ rules: [AppMixRule]) -> Bool
    func applyEQ(_ eq: AudioEQSnapshot) -> Bool
}

public final class LiveAudioQuickConfigBackend: AudioQuickConfigBackend {
    private let audioBroker: AudioBroker
    private let tapEngine: AudioProcessTapEngine

    public init(
        audioBroker: AudioBroker = .shared,
        tapEngine: AudioProcessTapEngine = .shared
    ) {
        self.audioBroker = audioBroker
        self.tapEngine = tapEngine
    }

    public func listDevices() -> [AudioDeviceInfo] {
        audioBroker.listDevices()
    }

    public func captureState() -> AudioSystemState {
        let snap = audioBroker.masterSnapshot()
        let outDev = snap.outputs.first(where: \.isDefaultOutput)
        let inDev = snap.inputs.first(where: \.isDefaultInput)
        let eqState = tapEngine.currentEQState()
        return AudioSystemState(
            outputDeviceUID: outDev?.uid,
            outputDeviceName: outDev?.name,
            outputVolume: snap.outputVolume,
            outputMuted: snap.outputMuted,
            inputDeviceUID: inDev?.uid,
            inputDeviceName: inDev?.name,
            inputVolume: snap.inputVolume,
            inputMuted: snap.inputMuted,
            appMixRules: tapEngine.exportMixRules(),
            eq: AudioEQSnapshot(preset: eqState.preset, gains: eqState.gains, enabled: eqState.enabled)
        )
    }

    public func setDefaultOutputDevice(id: UInt32) -> Bool {
        audioBroker.setDefaultDevice(id, isInput: false)
    }

    public func setDefaultInputDevice(id: UInt32) -> Bool {
        audioBroker.setDefaultDevice(id, isInput: true)
    }

    public func setOutputVolume(_ volume: Float) -> Bool {
        audioBroker.setOutputVolume(volume)
    }

    public func setOutputMuted(_ muted: Bool) -> Bool {
        audioBroker.setOutputMuted(muted)
    }

    public func setInputVolume(_ volume: Float) -> Bool {
        audioBroker.setInputVolume(volume)
    }

    public func setInputMuted(_ muted: Bool) -> Bool {
        audioBroker.setInputMuted(muted)
    }

    public func applyAppMixRules(_ rules: [AppMixRule]) -> Bool {
        tapEngine.importMixRules(rules)
        return true
    }

    public func applyEQ(_ eq: AudioEQSnapshot) -> Bool {
        tapEngine.setEQEnabled(eq.enabled)
        if eq.preset == .custom {
            tapEngine.setEQGains(eq.gains, preset: .custom)
        } else {
            tapEngine.applyEQPreset(eq.preset)
        }
        return true
    }
}

// MARK: - Quick Config Applier (Missing-Device Skip + Transactional Rollback)

public enum AudioQuickConfigSkipReason: String, Codable, Sendable, Equatable {
    case missingOutputDevice
    case missingInputDevice
    case missingAppRoutingDevice
}

public struct AudioQuickConfigSkippedItem: Sendable, Equatable, Identifiable {
    public let id: String
    public let reason: AudioQuickConfigSkipReason
    public let label: String

    public init(reason: AudioQuickConfigSkipReason, label: String) {
        self.id = "\(reason.rawValue)|\(label)"
        self.reason = reason
        self.label = label
    }
}

public enum AudioQuickConfigApplyStatus: String, Sendable, Equatable {
    case applied
    case appliedWithSkips
    case rolledBack
}

public struct AudioQuickConfigApplyReport: Sendable, Equatable {
    public let configID: UUID
    public let configName: String
    public let status: AudioQuickConfigApplyStatus
    public let appliedSteps: [String]
    public let skippedItems: [AudioQuickConfigSkippedItem]
    public let failedStep: String?
    public let rolledBack: Bool
    public let previousState: AudioSystemState
    public let appliedOutputVolume: Float?
    public let volumeCappedFrom: Float?

    public init(
        configID: UUID,
        configName: String,
        status: AudioQuickConfigApplyStatus,
        appliedSteps: [String],
        skippedItems: [AudioQuickConfigSkippedItem],
        failedStep: String?,
        rolledBack: Bool,
        previousState: AudioSystemState,
        appliedOutputVolume: Float?,
        volumeCappedFrom: Float?
    ) {
        self.configID = configID
        self.configName = configName
        self.status = status
        self.appliedSteps = appliedSteps
        self.skippedItems = skippedItems
        self.failedStep = failedStep
        self.rolledBack = rolledBack
        self.previousState = previousState
        self.appliedOutputVolume = appliedOutputVolume
        self.volumeCappedFrom = volumeCappedFrom
    }
}

public enum AudioQuickConfigApplier {
    /// 빠른 구성을 적용한다.
    /// - 저장된 장치가 현재 연결 목록에 없으면 해당 항목만 건너뛰고 `skippedItems`에 기록한다.
    /// - 중간 단계가 실패하면 적용 직전 상태(`previousState`)로 모두 되돌리고 `.rolledBack`을 반환한다.
    /// - `volumeCap`이 주어지면 출력 음량이 상한을 넘지 않도록 제한한다.
    public static func apply(
        config: AudioQuickConfig,
        backend: AudioQuickConfigBackend,
        volumeCap: Float? = nil
    ) -> AudioQuickConfigApplyReport {
        let previousState = backend.captureState()
        let devices = backend.listDevices()
        var appliedSteps: [String] = []
        var skippedItems: [AudioQuickConfigSkippedItem] = []
        var appliedOutputVolume: Float?
        var volumeCappedFrom: Float?

        func failAndRollback(step: String) -> AudioQuickConfigApplyReport {
            restore(state: previousState, backend: backend, devices: devices)
            return AudioQuickConfigApplyReport(
                configID: config.id,
                configName: config.name,
                status: .rolledBack,
                appliedSteps: appliedSteps,
                skippedItems: skippedItems,
                failedStep: step,
                rolledBack: true,
                previousState: previousState,
                appliedOutputVolume: nil,
                volumeCappedFrom: nil
            )
        }

        // 1. Output device
        if let outUID = config.outputDeviceUID {
            if let dev = devices.first(where: { $0.isOutput && $0.uid == outUID }) {
                guard backend.setDefaultOutputDevice(id: dev.id) else {
                    return failAndRollback(step: "output_device")
                }
                appliedSteps.append("output_device")
            } else {
                skippedItems.append(
                    AudioQuickConfigSkippedItem(
                        reason: .missingOutputDevice,
                        label: config.outputDeviceName ?? outUID
                    )
                )
            }
        }

        // 2. Output mute & volume
        if let muted = config.outputMuted {
            guard backend.setOutputMuted(muted) else {
                return failAndRollback(step: "output_mute")
            }
            appliedSteps.append("output_mute")
        }

        if let rawVol = config.outputVolume {
            var targetVol = min(1.0, max(0.0, rawVol))
            if let cap = volumeCap {
                let clampedCap = min(1.0, max(0.0, cap))
                if targetVol > clampedCap {
                    volumeCappedFrom = targetVol
                    targetVol = clampedCap
                }
            }
            guard backend.setOutputVolume(targetVol) else {
                return failAndRollback(step: "output_volume")
            }
            appliedOutputVolume = targetVol
            appliedSteps.append("output_volume")
        }

        // 3. Input device
        if let inUID = config.inputDeviceUID {
            if let dev = devices.first(where: { $0.isInput && $0.uid == inUID }) {
                guard backend.setDefaultInputDevice(id: dev.id) else {
                    return failAndRollback(step: "input_device")
                }
                appliedSteps.append("input_device")
            } else {
                skippedItems.append(
                    AudioQuickConfigSkippedItem(
                        reason: .missingInputDevice,
                        label: config.inputDeviceName ?? inUID
                    )
                )
            }
        }

        // 4. Input mute & volume
        if let muted = config.inputMuted {
            guard backend.setInputMuted(muted) else {
                return failAndRollback(step: "input_mute")
            }
            appliedSteps.append("input_mute")
        }

        if let rawVol = config.inputVolume {
            let targetVol = min(1.0, max(0.0, rawVol))
            guard backend.setInputVolume(targetVol) else {
                return failAndRollback(step: "input_volume")
            }
            appliedSteps.append("input_volume")
        }

        // 5. Per-app mix rules (skip unavailable per-app output routes, keep volume/mute)
        let availableOutputUIDs = Set(devices.filter(\.isOutput).map(\.uid))
        var resolvedRules: [AppMixRule] = []
        for var rule in config.appMixRules {
            if let targetUID = rule.targetOutputDeviceUID, !targetUID.isEmpty, !availableOutputUIDs.contains(targetUID) {
                skippedItems.append(
                    AudioQuickConfigSkippedItem(
                        reason: .missingAppRoutingDevice,
                        label: "\(rule.bundleID) -> \(targetUID)"
                    )
                )
                rule.targetOutputDeviceUID = nil
            }
            resolvedRules.append(rule)
        }
        guard backend.applyAppMixRules(resolvedRules) else {
            return failAndRollback(step: "app_mix")
        }
        appliedSteps.append("app_mix")

        // 6. 10-Band EQ
        guard backend.applyEQ(config.eq) else {
            return failAndRollback(step: "eq")
        }
        appliedSteps.append("eq")

        return AudioQuickConfigApplyReport(
            configID: config.id,
            configName: config.name,
            status: skippedItems.isEmpty ? .applied : .appliedWithSkips,
            appliedSteps: appliedSteps,
            skippedItems: skippedItems,
            failedStep: nil,
            rolledBack: false,
            previousState: previousState,
            appliedOutputVolume: appliedOutputVolume,
            volumeCappedFrom: volumeCappedFrom
        )
    }

    /// 지정된 상태 스냅샷으로 오디오 구성을 되돌린다.
    public static func restore(
        state: AudioSystemState,
        backend: AudioQuickConfigBackend,
        devices: [AudioDeviceInfo]? = nil
    ) {
        let currentDevices = devices ?? backend.listDevices()
        if let outUID = state.outputDeviceUID,
           let outDev = currentDevices.first(where: { $0.isOutput && $0.uid == outUID }) {
            _ = backend.setDefaultOutputDevice(id: outDev.id)
        }
        _ = backend.setOutputMuted(state.outputMuted)
        _ = backend.setOutputVolume(state.outputVolume)

        if let inUID = state.inputDeviceUID,
           let inDev = currentDevices.first(where: { $0.isInput && $0.uid == inUID }) {
            _ = backend.setDefaultInputDevice(id: inDev.id)
        }
        _ = backend.setInputMuted(state.inputMuted)
        _ = backend.setInputVolume(state.inputVolume)

        _ = backend.applyAppMixRules(state.appMixRules)
        _ = backend.applyEQ(state.eq)
    }
}

// MARK: - Device-Connect Auto-Apply Rules & Engine

public struct AudioAutoApplyRule: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var triggerDeviceUID: String
    public var triggerDeviceName: String
    public var configID: UUID
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        triggerDeviceUID: String,
        triggerDeviceName: String,
        configID: UUID,
        enabled: Bool = true
    ) {
        self.id = id
        self.triggerDeviceUID = triggerDeviceUID
        self.triggerDeviceName = triggerDeviceName
        self.configID = configID
        self.enabled = enabled
    }
}

public struct AudioAutoApplyConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var debounceSeconds: TimeInterval
    public var manualOverrideGraceSeconds: TimeInterval
    public var maxOutputVolumeCap: Float
    public var rules: [AudioAutoApplyRule]

    public static let `default` = AudioAutoApplyConfig(
        enabled: false,
        debounceSeconds: 2.0,
        manualOverrideGraceSeconds: 30.0,
        maxOutputVolumeCap: 0.70,
        rules: []
    )

    public var clampedVolumeCap: Float {
        min(1.0, max(0.10, maxOutputVolumeCap))
    }

    public init(
        enabled: Bool = false,
        debounceSeconds: TimeInterval = 2.0,
        manualOverrideGraceSeconds: TimeInterval = 30.0,
        maxOutputVolumeCap: Float = 0.70,
        rules: [AudioAutoApplyRule] = []
    ) {
        self.enabled = enabled
        self.debounceSeconds = max(0, debounceSeconds)
        self.manualOverrideGraceSeconds = max(0, manualOverrideGraceSeconds)
        self.maxOutputVolumeCap = min(1.0, max(0.10, maxOutputVolumeCap))
        self.rules = rules
    }

    enum CodingKeys: String, CodingKey {
        case enabled
        case debounceSeconds
        case manualOverrideGraceSeconds
        case maxOutputVolumeCap
        case rules
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? false
        let debounce = (try? c.decode(TimeInterval.self, forKey: .debounceSeconds)) ?? 2.0
        let grace = (try? c.decode(TimeInterval.self, forKey: .manualOverrideGraceSeconds)) ?? 30.0
        let cap = (try? c.decode(Float.self, forKey: .maxOutputVolumeCap)) ?? 0.70
        let rules = (try? c.decode([AudioAutoApplyRule].self, forKey: .rules)) ?? []
        self.init(
            enabled: enabled,
            debounceSeconds: debounce,
            manualOverrideGraceSeconds: grace,
            maxOutputVolumeCap: cap,
            rules: rules
        )
    }

    public static func decodeCompatible(from json: String) -> AudioAutoApplyConfig {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(AudioAutoApplyConfig.self, from: data) else {
            return .default
        }
        return decoded
    }
}

public enum AudioAutoApplySuppressionReason: String, Sendable, Equatable {
    case disabled
    case debounced
    case manualOverrideGrace
    case deviceDisconnectedBeforeSettle
    case missingConfig
}

public enum AudioAutoApplyDecision: Sendable, Equatable {
    case noChange
    case pending(deviceUID: String, configID: UUID, readyAt: Date)
    case apply(config: AudioQuickConfig, triggerDeviceUID: String, volumeCap: Float)
    case suppressed(AudioAutoApplySuppressionReason)
}

/// 장치 연결 시 자동 구성 적용 상태 머신.
/// - 기본 꺼짐(`config.enabled == false`)
/// - 짧은 연결/해제 반복(flapping)을 `debounceSeconds` 안정화 대기와 쿨다운으로 억제
/// - 사용자가 수동으로 값을 바꾼 직후(`manualOverrideGraceSeconds`)에는 덮어쓰지 않음
/// - 갑작스러운 큰 소리를 막기 위해 `maxOutputVolumeCap` 상한을 적용
public final class AudioAutoApplyEngine: @unchecked Sendable {
    private struct PendingTrigger {
        let deviceUID: String
        let rule: AudioAutoApplyRule
        let detectedAt: Date
    }

    private let lock = NSLock()
    private var hasBaseline: Bool = false
    private var knownDeviceUIDs: Set<String> = []
    private var pending: PendingTrigger?
    private var lastAppliedAtByDevice: [String: Date] = [:]
    private var lastManualChangeAt: Date?

    public init() {}

    public func syncBaseline(devices: [AudioDeviceInfo]) {
        lock.lock()
        knownDeviceUIDs = Set(devices.map(\.uid))
        hasBaseline = true
        pending = nil
        lock.unlock()
    }

    public func recordManualChange(at now: Date = Date()) {
        lock.lock()
        lastManualChangeAt = now
        pending = nil
        lock.unlock()
    }

    public func reset() {
        lock.lock()
        hasBaseline = false
        knownDeviceUIDs = []
        pending = nil
        lastAppliedAtByDevice = [:]
        lastManualChangeAt = nil
        lock.unlock()
    }

    public func handleDeviceListChange(
        devices: [AudioDeviceInfo],
        config: AudioAutoApplyConfig,
        quickConfigs: [AudioQuickConfig],
        at now: Date = Date()
    ) -> AudioAutoApplyDecision {
        lock.lock()
        defer { lock.unlock() }

        let currentUIDs = Set(devices.map(\.uid))
        if !config.enabled {
            knownDeviceUIDs = currentUIDs
            hasBaseline = true
            pending = nil
            return .suppressed(.disabled)
        }

        if !hasBaseline {
            knownDeviceUIDs = currentUIDs
            hasBaseline = true
            return .noChange
        }

        let newlyConnected = currentUIDs.subtracting(knownDeviceUIDs)
        let disconnected = knownDeviceUIDs.subtracting(currentUIDs)
        knownDeviceUIDs = currentUIDs

        if let currentPending = pending, disconnected.contains(currentPending.deviceUID) {
            pending = nil
        }

        guard !newlyConnected.isEmpty else {
            return .noChange
        }

        // 규칙 순서대로 새로 연결된 장치와 일치하는 첫 번째 활성 규칙을 찾는다.
        guard let matchedRule = config.rules.first(where: { rule in
            rule.enabled && newlyConnected.contains(rule.triggerDeviceUID)
        }) else {
            return .noChange
        }

        guard let targetConfig = quickConfigs.first(where: { $0.id == matchedRule.configID }) else {
            return .suppressed(.missingConfig)
        }

        if let manualAt = lastManualChangeAt,
           now.timeIntervalSince(manualAt) < config.manualOverrideGraceSeconds {
            pending = nil
            return .suppressed(.manualOverrideGrace)
        }

        if let lastApplied = lastAppliedAtByDevice[matchedRule.triggerDeviceUID],
           now.timeIntervalSince(lastApplied) < config.debounceSeconds {
            return .suppressed(.debounced)
        }

        if config.debounceSeconds <= 0 {
            pending = nil
            lastAppliedAtByDevice[matchedRule.triggerDeviceUID] = now
            return .apply(
                config: targetConfig,
                triggerDeviceUID: matchedRule.triggerDeviceUID,
                volumeCap: config.clampedVolumeCap
            )
        }

        pending = PendingTrigger(
            deviceUID: matchedRule.triggerDeviceUID,
            rule: matchedRule,
            detectedAt: now
        )
        return .pending(
            deviceUID: matchedRule.triggerDeviceUID,
            configID: matchedRule.configID,
            readyAt: now.addingTimeInterval(config.debounceSeconds)
        )
    }

    public func evaluatePending(
        devices: [AudioDeviceInfo],
        config: AudioAutoApplyConfig,
        quickConfigs: [AudioQuickConfig],
        at now: Date = Date()
    ) -> AudioAutoApplyDecision {
        lock.lock()
        defer { lock.unlock() }

        guard config.enabled else {
            pending = nil
            return .suppressed(.disabled)
        }

        guard let currentPending = pending else {
            return .noChange
        }

        let currentUIDs = Set(devices.map(\.uid))
        guard currentUIDs.contains(currentPending.deviceUID) else {
            pending = nil
            return .suppressed(.deviceDisconnectedBeforeSettle)
        }

        if let manualAt = lastManualChangeAt,
           now.timeIntervalSince(manualAt) < config.manualOverrideGraceSeconds {
            pending = nil
            return .suppressed(.manualOverrideGrace)
        }

        let readyAt = currentPending.detectedAt.addingTimeInterval(config.debounceSeconds)
        if now < readyAt {
            return .pending(
                deviceUID: currentPending.deviceUID,
                configID: currentPending.rule.configID,
                readyAt: readyAt
            )
        }

        pending = nil
        guard let targetConfig = quickConfigs.first(where: { $0.id == currentPending.rule.configID }) else {
            return .suppressed(.missingConfig)
        }

        lastAppliedAtByDevice[currentPending.deviceUID] = now
        return .apply(
            config: targetConfig,
            triggerDeviceUID: currentPending.deviceUID,
            volumeCap: config.clampedVolumeCap
        )
    }
}

// MARK: - View-Independent Auto-Apply Coordinator

/// 오디오 스튜디오 화면 수명주기와 무관하게 activate/suspend/teardown에 맞춰
/// 장치 연결 자동 적용과 빠른 구성 적용 상태를 관리하는 단일 조정자.
@MainActor
public final class AudioAutoApplyCoordinator: ObservableObject {
    public static let shared = AudioAutoApplyCoordinator()
    nonisolated public static let observerID = "audio.auto_apply"

    public typealias DelayedScheduler = @MainActor (_ delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> () -> Void
    public typealias DeviceListenerRegistrar = (_ handler: (@Sendable () -> Void)?) -> Void

    @Published public private(set) var isActive: Bool = false
    @Published public private(set) var quickConfigs: [AudioQuickConfig] = []
    @Published public private(set) var autoApplyConfig: AudioAutoApplyConfig = .default
    @Published public private(set) var lastPreApplyState: AudioSystemState?
    @Published public private(set) var lastApplyReport: AudioQuickConfigApplyReport?
    @Published public private(set) var applyCount: Int = 0

    private let backendFactory: () -> AudioQuickConfigBackend
    private let nowProvider: () -> Date
    private let scheduleDelayed: DelayedScheduler
    private let registerDeviceListener: DeviceListenerRegistrar
    private let engine = AudioAutoApplyEngine()
    private var cancelPendingWork: (() -> Void)?
    private var onApplied: ((AudioQuickConfigApplyReport) -> Void)?
    private var onStateRestored: (() -> Void)?

    public init(
        backendFactory: @escaping () -> AudioQuickConfigBackend = { LiveAudioQuickConfigBackend() },
        now: @escaping () -> Date = { Date() },
        scheduleDelayed: @escaping DelayedScheduler = { delay, action in
            let work = DispatchWorkItem {
                Task { @MainActor in
                    action()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, delay), execute: work)
            return { work.cancel() }
        },
        registerDeviceListener: @escaping DeviceListenerRegistrar = { handler in
            AudioBroker.shared.setDeviceListObserver(id: AudioAutoApplyCoordinator.observerID, handler: handler)
        }
    ) {
        self.backendFactory = backendFactory
        self.nowProvider = now
        self.scheduleDelayed = scheduleDelayed
        self.registerDeviceListener = registerDeviceListener
    }

    public func activate(
        quickConfigs: [AudioQuickConfig],
        autoApplyConfig: AudioAutoApplyConfig,
        onApplied: ((AudioQuickConfigApplyReport) -> Void)? = nil,
        onStateRestored: (() -> Void)? = nil
    ) {
        cancelPending()
        self.quickConfigs = quickConfigs
        self.autoApplyConfig = autoApplyConfig
        self.onApplied = onApplied
        self.onStateRestored = onStateRestored
        self.isActive = true

        engine.syncBaseline(devices: backendFactory().listDevices())
        updateDeviceListener()
    }

    public func suspend() {
        isActive = false
        cancelPending()
        registerDeviceListener(nil)
    }

    public func teardown() {
        suspend()
        onApplied = nil
        onStateRestored = nil
        engine.reset()
    }

    public func updateQuickConfigs(_ configs: [AudioQuickConfig]) {
        quickConfigs = configs
    }

    public func updateAutoApplyConfig(_ config: AudioAutoApplyConfig) {
        let wasEnabled = autoApplyConfig.enabled
        autoApplyConfig = config
        if !config.enabled {
            cancelPending()
        }
        if !wasEnabled && config.enabled {
            engine.syncBaseline(devices: backendFactory().listDevices())
        }
        updateDeviceListener()
    }

    public func recordManualChange() {
        cancelPending()
        engine.recordManualChange(at: nowProvider())
    }

    public func handleDeviceListChanged() {
        guard isActive, autoApplyConfig.enabled else { return }
        let now = nowProvider()
        let devices = backendFactory().listDevices()
        let decision = engine.handleDeviceListChange(
            devices: devices,
            config: autoApplyConfig,
            quickConfigs: quickConfigs,
            at: now
        )
        switch decision {
        case let .pending(_, _, readyAt):
            cancelPending()
            let delay = max(0, readyAt.timeIntervalSince(now))
            cancelPendingWork = scheduleDelayed(delay) { [weak self] in
                guard let self, self.isActive else { return }
                self.cancelPendingWork = nil
                let settledDevices = self.backendFactory().listDevices()
                let settled = self.engine.evaluatePending(
                    devices: settledDevices,
                    config: self.autoApplyConfig,
                    quickConfigs: self.quickConfigs,
                    at: self.nowProvider()
                )
                if case let .apply(cfg, _, cap) = settled {
                    self.performApply(config: cfg, volumeCap: cap)
                }
            }
        case let .apply(cfg, _, cap):
            cancelPending()
            performApply(config: cfg, volumeCap: cap)
        case .noChange, .suppressed:
            break
        }
    }

    @discardableResult
    public func applyQuickConfig(_ config: AudioQuickConfig) -> AudioQuickConfigApplyReport {
        performApply(config: config, volumeCap: nil)
    }

    @discardableResult
    public func restorePreviousState() -> Bool {
        guard let prev = lastPreApplyState else { return false }
        AudioQuickConfigApplier.restore(state: prev, backend: backendFactory())
        lastPreApplyState = nil
        lastApplyReport = nil
        applyCount += 1
        onStateRestored?()
        return true
    }

    public func dismissApplyReport() {
        lastApplyReport = nil
    }

    public var hasPendingAutoApply: Bool {
        cancelPendingWork != nil
    }

    @discardableResult
    private func performApply(config: AudioQuickConfig, volumeCap: Float?) -> AudioQuickConfigApplyReport {
        let report = AudioQuickConfigApplier.apply(
            config: config,
            backend: backendFactory(),
            volumeCap: volumeCap
        )
        lastApplyReport = report
        if !report.rolledBack {
            lastPreApplyState = report.previousState
        }
        applyCount += 1
        onApplied?(report)
        return report
    }

    private func cancelPending() {
        cancelPendingWork?()
        cancelPendingWork = nil
    }

    private func updateDeviceListener() {
        guard isActive, autoApplyConfig.enabled else {
            registerDeviceListener(nil)
            return
        }
        registerDeviceListener { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleDeviceListChanged()
            }
        }
    }
}

// MARK: - Input Volume Lock (SoundSource-style)

public struct AudioInputVolumeLockConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var targetVolume: Float
    public var epsilon: Float
    public var cooldownSeconds: TimeInterval

    public static let defaultTargetVolume: Float = 0.75
    public static let defaultEpsilon: Float = 0.01
    public static let defaultCooldownSeconds: TimeInterval = 0.35

    public static let `default` = AudioInputVolumeLockConfig(
        enabled: false,
        targetVolume: defaultTargetVolume,
        epsilon: defaultEpsilon,
        cooldownSeconds: defaultCooldownSeconds
    )

    public init(
        enabled: Bool = false,
        targetVolume: Float = defaultTargetVolume,
        epsilon: Float = defaultEpsilon,
        cooldownSeconds: TimeInterval = defaultCooldownSeconds
    ) {
        self.enabled = enabled
        let safeTarget = targetVolume.isFinite ? targetVolume : Self.defaultTargetVolume
        self.targetVolume = min(1.0, max(0.0, safeTarget))
        let safeEpsilon = epsilon.isFinite ? epsilon : Self.defaultEpsilon
        self.epsilon = max(0.0, safeEpsilon)
        self.cooldownSeconds = cooldownSeconds.isFinite ? max(0.0, cooldownSeconds) : Self.defaultCooldownSeconds
    }

    enum CodingKeys: String, CodingKey {
        case enabled
        case targetVolume
        case epsilon
        case cooldownSeconds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? false
        let target = (try? c.decode(Float.self, forKey: .targetVolume)) ?? Self.defaultTargetVolume
        let epsilon = (try? c.decode(Float.self, forKey: .epsilon)) ?? Self.defaultEpsilon
        let cooldown = (try? c.decode(TimeInterval.self, forKey: .cooldownSeconds)) ?? Self.defaultCooldownSeconds
        self.init(enabled: enabled, targetVolume: target, epsilon: epsilon, cooldownSeconds: cooldown)
    }

    public static func decodeCompatible(from json: String) -> AudioInputVolumeLockConfig {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(AudioInputVolumeLockConfig.self, from: data) else {
            return .default
        }
        return decoded
    }
}

public enum AudioInputVolumeLockSkipReason: String, Sendable, Equatable {
    case disabled
    case noInputDevice
    case volumeNotSupported
    case inputMuted
    case withinTolerance
    case selfWriteCooldown
    case invalidVolume
}

public enum AudioInputVolumeLockDecision: Sendable, Equatable {
    case restore(targetVolume: Float)
    case skip(AudioInputVolumeLockSkipReason)
}

/// 입력 볼륨 고정 판정기.
/// - 기본 꺼짐(`config.enabled == false`)
/// - 마이크 음소거 중(하드웨어/소프트웨어)에는 되돌리지 않음
/// - 볼륨 설정을 지원하지 않는 입력 장치는 안전하게 건너뜀
/// - 허용 오차(`epsilon`)와 자체 쓰기 억제 쿨다운으로 반복 루프 방지
public final class AudioInputVolumeLockEngine: @unchecked Sendable {
    private let lock = NSLock()
    private var lastWriteAt: Date?
    private var lastWriteDeviceID: UInt32?

    public init() {}

    public func reset() {
        lock.lock()
        lastWriteAt = nil
        lastWriteDeviceID = nil
        lock.unlock()
    }

    public func recordSelfWrite(deviceID: UInt32, at now: Date = Date()) {
        lock.lock()
        lastWriteAt = now
        lastWriteDeviceID = deviceID
        lock.unlock()
    }

    public func evaluate(
        config: AudioInputVolumeLockConfig,
        deviceID: UInt32,
        currentVolume: Float,
        isMuted: Bool,
        supportsVolumeWrite: Bool,
        at now: Date = Date()
    ) -> AudioInputVolumeLockDecision {
        guard config.enabled else {
            return .skip(.disabled)
        }
        guard deviceID != 0 else {
            return .skip(.noInputDevice)
        }
        guard supportsVolumeWrite else {
            return .skip(.volumeNotSupported)
        }
        guard !isMuted else {
            return .skip(.inputMuted)
        }
        guard currentVolume.isFinite, config.targetVolume.isFinite else {
            return .skip(.invalidVolume)
        }

        let target = min(1.0, max(0.0, config.targetVolume))
        let current = min(1.0, max(0.0, currentVolume))
        let epsilon = max(0.0, config.epsilon)

        if abs(current - target) <= epsilon {
            return .skip(.withinTolerance)
        }

        lock.lock()
        let writeAt = lastWriteAt
        let writeDeviceID = lastWriteDeviceID
        lock.unlock()

        if let writeAt,
           writeDeviceID == deviceID,
           now.timeIntervalSince(writeAt) >= 0,
           now.timeIntervalSince(writeAt) < config.cooldownSeconds {
            return .skip(.selfWriteCooldown)
        }

        return .restore(targetVolume: target)
    }
}
