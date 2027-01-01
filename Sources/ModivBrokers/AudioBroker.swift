import CoreAudio
import Foundation

public struct AudioDeviceInfo: Sendable, Codable, Equatable, Identifiable {
    public let id: UInt32
    public let name: String
    public let uid: String
    public let isOutput: Bool
    public let isInput: Bool
    public let isBluetooth: Bool
    public let isBuiltIn: Bool
    public let isDefaultOutput: Bool
    public let isDefaultInput: Bool

    public init(
        id: UInt32,
        name: String,
        uid: String,
        isOutput: Bool,
        isInput: Bool,
        isBluetooth: Bool,
        isBuiltIn: Bool,
        isDefaultOutput: Bool,
        isDefaultInput: Bool
    ) {
        self.id = id
        self.name = name
        self.uid = uid
        self.isOutput = isOutput
        self.isInput = isInput
        self.isBluetooth = isBluetooth
        self.isBuiltIn = isBuiltIn
        self.isDefaultOutput = isDefaultOutput
        self.isDefaultInput = isDefaultInput
    }

    public func toDictionary() -> [String: Any] {
        [
            "id": Int(id),
            "name": name,
            "uid": uid,
            "is_output": isOutput,
            "is_input": isInput,
            "is_bluetooth": isBluetooth,
            "is_built_in": isBuiltIn,
            "is_default_output": isDefaultOutput,
            "is_default_input": isDefaultInput
        ]
    }
}

public struct DevicePriorityRule: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let deviceUID: String
    public let deviceName: String
    public let isInput: Bool
    public var priority: Int
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        deviceUID: String,
        deviceName: String,
        isInput: Bool,
        priority: Int,
        enabled: Bool = true
    ) {
        self.id = id
        self.deviceUID = deviceUID
        self.deviceName = deviceName
        self.isInput = isInput
        self.priority = priority
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, deviceUID, deviceName, isInput, priority, enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.deviceUID = try c.decode(String.self, forKey: .deviceUID)
        self.deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
        self.isInput = try c.decodeIfPresent(Bool.self, forKey: .isInput) ?? false
        self.priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? 0
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

public struct BluetoothGuardStatus: Sendable, Equatable {
    public let enabled: Bool
    public let preferredMicUID: String?
    public let preferredMicName: String?
    public let bluetoothOutputActive: Bool
    public let bluetoothOutputName: String?
    public let interventionsCount: Int
    public let lastInterventionAt: Date?

    public init(
        enabled: Bool,
        preferredMicUID: String?,
        preferredMicName: String?,
        bluetoothOutputActive: Bool,
        bluetoothOutputName: String?,
        interventionsCount: Int,
        lastInterventionAt: Date?
    ) {
        self.enabled = enabled
        self.preferredMicUID = preferredMicUID
        self.preferredMicName = preferredMicName
        self.bluetoothOutputActive = bluetoothOutputActive
        self.bluetoothOutputName = bluetoothOutputName
        self.interventionsCount = interventionsCount
        self.lastInterventionAt = lastInterventionAt
    }
}

public struct AudioMasterSnapshot: Sendable {
    public let devices: [AudioDeviceInfo]
    public let outputVolume: Float
    public let outputMuted: Bool
    public let inputVolume: Float
    public let inputMuted: Bool
    public let micActiveElsewhere: Bool
    public let btGuard: BluetoothGuardStatus

    public init(
        devices: [AudioDeviceInfo],
        outputVolume: Float,
        outputMuted: Bool,
        inputVolume: Float,
        inputMuted: Bool,
        micActiveElsewhere: Bool,
        btGuard: BluetoothGuardStatus
    ) {
        self.devices = devices
        self.outputVolume = outputVolume
        self.outputMuted = outputMuted
        self.inputVolume = inputVolume
        self.inputMuted = inputMuted
        self.micActiveElsewhere = micActiveElsewhere
        self.btGuard = btGuard
    }

    public var outputs: [AudioDeviceInfo] { devices.filter(\.isOutput) }
    public var inputs: [AudioDeviceInfo] { devices.filter(\.isInput) }
}

/// CoreAudio 입출력 기기 전환, 마스터/입력 볼륨, 전역 하드웨어 마이크 음소거,
/// 에어팟 Output Only 0ms 마이크 자동 복구 가드, 기기 연결 우선순위 규칙 브로커.
public final class AudioBroker: @unchecked Sendable {
    public static let shared = AudioBroker()

    private let lock = NSLock()
    private let listenerQueue = DispatchQueue(label: "app.ezbuilder.modiv.audio.events", qos: .userInteractive)

    // Bluetooth Output-Only Mic Guard state
    private var btGuardEnabled: Bool = false
    private var preferredMicUID: String?
    private var interventionsCount: Int = 0
    private var lastInterventionAt: Date?
    private var onGuardIntervention: (@Sendable (String) -> Void)?
    private var onDevicesChanged: (@Sendable () -> Void)?
    private var deviceListObservers: [String: @Sendable () -> Void] = [:]

    // Software input mute fallback when hardware input lacks settable kAudioDevicePropertyMute
    private var softwareInputMuted: Bool = false
    private var savedInputVolumeBeforeMute: Float = 0.75

    // Input Volume Lock state (default off)
    private var inputVolumeLockConfig: AudioInputVolumeLockConfig = .default
    private let inputVolumeLockEngine = AudioInputVolumeLockEngine()
    private var onInputVolumeLockRestored: (@Sendable (Float) -> Void)?
    private var inputVolumeListenerDeviceID: AudioDeviceID = 0
    private var inputVolumeListenerElements: [AudioObjectPropertyElement] = []
    private var inputVolumeListener: AudioObjectPropertyListenerBlock?

    // Connection priority rules
    private var priorityRules: [DevicePriorityRule] = []

    // CoreAudio listener blocks
    private var listenersInstalled: Bool = false
    private var defaultInputListener: AudioObjectPropertyListenerBlock?
    private var deviceListListener: AudioObjectPropertyListenerBlock?

    public init() {}

    deinit {
        removeCoreAudioListeners()
    }

    // MARK: - Device Enumeration & Switching

    public func listDevices() -> [AudioDeviceInfo] {
        let defaultOut = defaultDeviceID(isInput: false)
        let defaultIn = defaultDeviceID(isInput: true)

        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize, &deviceIDs) == noErr else {
            return []
        }

        return deviceIDs.compactMap { devID -> AudioDeviceInfo? in
            let name = deviceStringProperty(devID, selector: kAudioDevicePropertyDeviceNameCFString) ?? "Unknown Audio"
            let uid = deviceStringProperty(devID, selector: kAudioDevicePropertyDeviceUID) ?? "\(devID)"
            let outChannels = channelCount(devID, scope: kAudioDevicePropertyScopeOutput)
            let inChannels = channelCount(devID, scope: kAudioDevicePropertyScopeInput)
            guard outChannels > 0 || inChannels > 0 else { return nil }

            let transport = transportType(devID)
            let isBT = transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
            let isBuiltIn = transport == kAudioDeviceTransportTypeBuiltIn

            return AudioDeviceInfo(
                id: devID,
                name: name,
                uid: uid,
                isOutput: outChannels > 0,
                isInput: inChannels > 0,
                isBluetooth: isBT,
                isBuiltIn: isBuiltIn,
                isDefaultOutput: devID == defaultOut,
                isDefaultInput: devID == defaultIn
            )
        }
    }

    public func masterSnapshot() -> AudioMasterSnapshot {
        let devices = listDevices()
        return AudioMasterSnapshot(
            devices: devices,
            outputVolume: outputVolume(),
            outputMuted: isOutputMuted(),
            inputVolume: inputVolume(),
            inputMuted: isInputMuted(),
            micActiveElsewhere: isAnyMicrophoneRunning(devices: devices),
            btGuard: bluetoothGuardStatus(devices: devices)
        )
    }

    public func defaultDeviceID(isInput: Bool) -> AudioDeviceID {
        var addr = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var devID: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID) == noErr else {
            return 0
        }
        return devID
    }

    @discardableResult
    public func setDefaultDevice(_ deviceID: AudioDeviceID, isInput: Bool) -> Bool {
        var devID = deviceID
        var addr = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, size, &devID) == noErr
    }

    // MARK: - Output Volume & Mute

    public func outputVolume() -> Float {
        readVolume(deviceID: defaultDeviceID(isInput: false), scope: kAudioDevicePropertyScopeOutput)
    }

    @discardableResult
    public func setOutputVolume(_ volume: Float) -> Bool {
        writeVolume(volume, deviceID: defaultDeviceID(isInput: false), scope: kAudioDevicePropertyScopeOutput)
    }

    public func isOutputMuted() -> Bool {
        readMute(deviceID: defaultDeviceID(isInput: false), scope: kAudioDevicePropertyScopeOutput) ?? false
    }

    @discardableResult
    public func setOutputMuted(_ muted: Bool) -> Bool {
        writeMute(muted, deviceID: defaultDeviceID(isInput: false), scope: kAudioDevicePropertyScopeOutput)
    }

    @discardableResult
    public func toggleMute() -> Bool {
        let next = !isOutputMuted()
        return setOutputMuted(next)
    }

    // MARK: - Global Hardware Microphone Mute & Input Volume

    public func inputVolume() -> Float {
        readVolume(deviceID: defaultDeviceID(isInput: true), scope: kAudioDevicePropertyScopeInput)
    }

    public func supportsInputVolumeWrite(deviceID: AudioDeviceID? = nil) -> Bool {
        let devID = deviceID ?? defaultDeviceID(isInput: true)
        guard devID != 0 else { return false }
        for element in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: element
            )
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(devID, &addr),
               AudioObjectIsPropertySettable(devID, &addr, &settable) == noErr,
               settable.boolValue {
                return true
            }
        }
        return false
    }

    @discardableResult
    public func setInputVolume(_ volume: Float) -> Bool {
        let clamped = min(1.0, max(0.0, volume))
        let devID = defaultDeviceID(isInput: true)
        if clamped > 0.01 {
            lock.lock()
            softwareInputMuted = false
            savedInputVolumeBeforeMute = clamped
            lock.unlock()
        }
        inputVolumeLockEngine.recordSelfWrite(deviceID: devID)
        return writeVolume(clamped, deviceID: devID, scope: kAudioDevicePropertyScopeInput)
    }

    public func isInputMuted() -> Bool {
        let devID = defaultDeviceID(isInput: true)
        if let hwMuted = readMute(deviceID: devID, scope: kAudioDevicePropertyScopeInput) {
            return hwMuted
        }
        lock.lock()
        let sw = softwareInputMuted
        lock.unlock()
        if sw { return true }
        return devID != 0 && inputVolume() <= 0.001
    }

    @discardableResult
    public func setInputMuted(_ muted: Bool) -> Bool {
        let devID = defaultDeviceID(isInput: true)
        guard devID != 0 else { return false }

        if writeMute(muted, deviceID: devID, scope: kAudioDevicePropertyScopeInput) {
            lock.lock()
            softwareInputMuted = muted
            lock.unlock()
            return true
        }

        // 하드웨어 마이크가 Mute 속성을 노출하지 않을 때 입력 게인 0/복원 안전 폴백
        if muted {
            let cur = inputVolume()
            lock.lock()
            if cur > 0.02 { savedInputVolumeBeforeMute = cur }
            softwareInputMuted = true
            lock.unlock()
            inputVolumeLockEngine.recordSelfWrite(deviceID: devID)
            return writeVolume(0.0, deviceID: devID, scope: kAudioDevicePropertyScopeInput)
        } else {
            lock.lock()
            let restore = inputVolumeLockConfig.enabled
                ? inputVolumeLockConfig.targetVolume
                : max(0.25, savedInputVolumeBeforeMute)
            softwareInputMuted = false
            lock.unlock()
            inputVolumeLockEngine.recordSelfWrite(deviceID: devID)
            return writeVolume(restore, deviceID: devID, scope: kAudioDevicePropertyScopeInput)
        }
    }

    @discardableResult
    public func toggleInputMute() -> Bool {
        setInputMuted(!isInputMuted())
    }

    // MARK: - Input Volume Lock

    public func inputVolumeLockStatus() -> AudioInputVolumeLockConfig {
        lock.lock()
        defer { lock.unlock() }
        return inputVolumeLockConfig
    }

    public func setInputVolumeLock(
        config: AudioInputVolumeLockConfig,
        onRestored: (@Sendable (Float) -> Void)? = nil
    ) {
        lock.lock()
        inputVolumeLockConfig = config
        if let onRestored {
            onInputVolumeLockRestored = onRestored
        }
        if !config.enabled {
            inputVolumeLockEngine.reset()
        }
        let needListeners = btGuardEnabled || inputVolumeLockConfig.enabled || !priorityRules.isEmpty || onDevicesChanged != nil || !deviceListObservers.isEmpty
        lock.unlock()

        if needListeners {
            installCoreAudioListenersIfNeeded()
        } else {
            removeCoreAudioListeners()
        }

        if config.enabled {
            rebindInputVolumeListener()
            _ = enforceInputVolumeLock()
        } else {
            removeInputVolumeListener()
        }
    }

    public func updateInputVolumeLockTarget(_ targetVolume: Float) {
        let clamped = min(1.0, max(0.0, targetVolume.isFinite ? targetVolume : AudioInputVolumeLockConfig.defaultTargetVolume))
        lock.lock()
        inputVolumeLockConfig.targetVolume = clamped
        lock.unlock()
    }

    @discardableResult
    public func enforceInputVolumeLock(at now: Date = Date()) -> Bool {
        lock.lock()
        let config = inputVolumeLockConfig
        lock.unlock()

        guard config.enabled else { return false }

        let devID = defaultDeviceID(isInput: true)
        let supported = supportsInputVolumeWrite(deviceID: devID)
        let muted = isInputMuted()
        let current = readVolume(deviceID: devID, scope: kAudioDevicePropertyScopeInput)

        let decision = inputVolumeLockEngine.evaluate(
            config: config,
            deviceID: devID,
            currentVolume: current,
            isMuted: muted,
            supportsVolumeWrite: supported,
            at: now
        )

        guard case let .restore(target) = decision else {
            return false
        }

        // Record self-write before touching CoreAudio so the resulting notification is suppressed.
        inputVolumeLockEngine.recordSelfWrite(deviceID: devID, at: now)
        let ok = writeVolume(target, deviceID: devID, scope: kAudioDevicePropertyScopeInput)
        if ok {
            lock.lock()
            let cb = onInputVolumeLockRestored
            lock.unlock()
            cb?(target)
        }
        return ok
    }

    public func isAnyMicrophoneRunning(devices: [AudioDeviceInfo]? = nil) -> Bool {
        let list = devices ?? listDevices()
        for dev in list where dev.isInput {
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectHasProperty(dev.id, &addr),
               AudioObjectGetPropertyData(dev.id, &addr, 0, nil, &size, &running) == noErr,
               running != 0 {
                return true
            }
        }
        return false
    }

    // MARK: - AirPods / Bluetooth Output-Only 0ms Mic Guard

    public func setBluetoothMicGuard(
        enabled: Bool,
        preferredMicUID: String? = nil,
        onIntervention: (@Sendable (String) -> Void)? = nil,
        onDevicesChanged: (@Sendable () -> Void)? = nil
    ) {
        lock.lock()
        btGuardEnabled = enabled
        if let preferredMicUID {
            self.preferredMicUID = preferredMicUID.isEmpty ? nil : preferredMicUID
        }
        if let onIntervention {
            self.onGuardIntervention = onIntervention
        }
        if let onDevicesChanged {
            self.onDevicesChanged = onDevicesChanged
        }
        let needListeners = enabled || inputVolumeLockConfig.enabled || !priorityRules.isEmpty || self.onDevicesChanged != nil || !deviceListObservers.isEmpty
        lock.unlock()

        if needListeners {
            installCoreAudioListenersIfNeeded()
        } else {
            removeCoreAudioListeners()
        }

        if enabled {
            _ = enforceBluetoothMicGuard()
        }
    }

    public func bluetoothGuardStatus(devices: [AudioDeviceInfo]? = nil) -> BluetoothGuardStatus {
        let list = devices ?? listDevices()
        lock.lock()
        let enabled = btGuardEnabled
        let prefUID = preferredMicUID
        let count = interventionsCount
        let lastAt = lastInterventionAt
        lock.unlock()

        let activeBT = list.first { $0.isDefaultOutput && $0.isBluetooth }
        let prefDev = list.first { $0.isInput && $0.uid == prefUID }
            ?? list.first { $0.isInput && $0.isBuiltIn }
            ?? list.first { $0.isInput && !$0.isBluetooth }

        return BluetoothGuardStatus(
            enabled: enabled,
            preferredMicUID: prefDev?.uid ?? prefUID,
            preferredMicName: prefDev?.name,
            bluetoothOutputActive: activeBT != nil,
            bluetoothOutputName: activeBT?.name,
            interventionsCount: count,
            lastInterventionAt: lastAt
        )
    }

    /// Bluetooth 출력이 활성화되었거나 기본 입력이 Bluetooth로 전환된 즉시 지정 내장/USB 마이크로 0ms 복구.
    public func enforceBluetoothMicGuard() -> [String: Any] {
        let devices = listDevices()
        let activeBTOut = devices.first { $0.isDefaultOutput && $0.isBluetooth }
        let currentInput = devices.first { $0.isDefaultInput }

        lock.lock()
        let prefUID = preferredMicUID
        lock.unlock()

        let preferredMic = devices.first { $0.isInput && !$0.isBluetooth && $0.uid == prefUID }
            ?? devices.first { $0.isInput && $0.isBuiltIn }
            ?? devices.first { $0.isInput && !$0.isBluetooth }

        let shouldIntervene = (activeBTOut != nil && currentInput?.id != preferredMic?.id)
            || (currentInput?.isBluetooth == true)

        guard shouldIntervene, let mic = preferredMic else {
            return [
                "guarded": false,
                "bluetooth_output_active": activeBTOut != nil,
                "built_in_mic_found": preferredMic != nil
            ]
        }

        let switched = setDefaultDevice(mic.id, isInput: true)
        if switched {
            lock.lock()
            interventionsCount += 1
            lastInterventionAt = Date()
            let cb = onGuardIntervention
            lock.unlock()
            cb?(mic.name)
        }

        return [
            "guarded": switched,
            "bluetooth_output": activeBTOut?.name ?? "",
            "input_device": mic.name,
            "input_id": Int(mic.id)
        ]
    }

    /// Registers or removes a named CoreAudio device-list change observer without colliding with other callers.
    public func setDeviceListObserver(id: String, handler: (@Sendable () -> Void)?) {
        lock.lock()
        if let handler {
            deviceListObservers[id] = handler
        } else {
            deviceListObservers.removeValue(forKey: id)
        }
        let needListeners = btGuardEnabled || inputVolumeLockConfig.enabled || !priorityRules.isEmpty || onDevicesChanged != nil || !deviceListObservers.isEmpty
        lock.unlock()

        if needListeners {
            installCoreAudioListenersIfNeeded()
        } else {
            removeCoreAudioListeners()
        }
    }

    // MARK: - Device Connection Priority Rules

    public func setPriorityRules(_ rules: [DevicePriorityRule]) {
        lock.lock()
        priorityRules = rules.sorted { $0.priority < $1.priority }
        let needListeners = btGuardEnabled || inputVolumeLockConfig.enabled || !priorityRules.isEmpty || onDevicesChanged != nil || !deviceListObservers.isEmpty
        lock.unlock()

        if needListeners {
            installCoreAudioListenersIfNeeded()
        }
    }

    public func currentPriorityRules() -> [DevicePriorityRule] {
        lock.lock()
        defer { lock.unlock() }
        return priorityRules
    }

    /// 순수 기기 우선순위 판별 헬퍼(BT 마이크 가드 활성 시 Bluetooth 입력 자동 배제).
    public static func selectPreferredDevice(
        from devices: [AudioDeviceInfo],
        rules: [DevicePriorityRule],
        isInput: Bool,
        blockBluetoothInput: Bool
    ) -> AudioDeviceInfo? {
        let candidates = devices.filter { dev in
            let matchesDir = isInput ? dev.isInput : dev.isOutput
            guard matchesDir else { return false }
            if isInput && blockBluetoothInput && dev.isBluetooth {
                return false
            }
            return true
        }
        guard !candidates.isEmpty else { return nil }

        let sortedRules = rules
            .filter { $0.enabled && $0.isInput == isInput }
            .sorted { $0.priority < $1.priority }

        for rule in sortedRules {
            if let match = candidates.first(where: { $0.uid == rule.deviceUID || $0.name == rule.deviceName }) {
                return match
            }
        }
        return nil
    }

    @discardableResult
    public func applyDevicePriorityRules(devices: [AudioDeviceInfo]? = nil) -> (outputSwitched: String?, inputSwitched: String?) {
        let list = devices ?? listDevices()
        lock.lock()
        let rules = priorityRules
        let guardOn = btGuardEnabled
        lock.unlock()

        var outName: String?
        var inName: String?

        if let preferredOut = Self.selectPreferredDevice(
            from: list,
            rules: rules,
            isInput: false,
            blockBluetoothInput: false
        ), !preferredOut.isDefaultOutput {
            if setDefaultDevice(preferredOut.id, isInput: false) {
                outName = preferredOut.name
            }
        }

        if let preferredIn = Self.selectPreferredDevice(
            from: list,
            rules: rules,
            isInput: true,
            blockBluetoothInput: guardOn
        ), !preferredIn.isDefaultInput {
            if setDefaultDevice(preferredIn.id, isInput: true) {
                inName = preferredIn.name
            }
        }

        if guardOn {
            _ = enforceBluetoothMicGuard()
        }
        return (outName, inName)
    }

    // MARK: - CoreAudio Property Listeners (Event-Driven 0ms)

    public var hasActiveListeners: Bool {
        lock.lock()
        defer { lock.unlock() }
        return listenersInstalled
    }

    private func installCoreAudioListenersIfNeeded() {
        lock.lock()
        guard !listenersInstalled else {
            lock.unlock()
            return
        }
        listenersInstalled = true

        let inputBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.lock.lock()
            let guardOn = self.btGuardEnabled
            let lockOn = self.inputVolumeLockConfig.enabled
            let cb = self.onDevicesChanged
            let observers = Array(self.deviceListObservers.values)
            self.lock.unlock()
            if guardOn {
                _ = self.enforceBluetoothMicGuard()
            }
            if lockOn {
                self.rebindInputVolumeListener()
                _ = self.enforceInputVolumeLock()
            }
            cb?()
            for observer in observers {
                observer()
            }
        }

        let devicesBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.lock.lock()
            let hasRules = !self.priorityRules.isEmpty
            let guardOn = self.btGuardEnabled
            let cb = self.onDevicesChanged
            let observers = Array(self.deviceListObservers.values)
            self.lock.unlock()
            if hasRules {
                _ = self.applyDevicePriorityRules()
            } else if guardOn {
                _ = self.enforceBluetoothMicGuard()
            }
            cb?()
            for observer in observers {
                observer()
            }
        }

        defaultInputListener = inputBlock
        deviceListListener = devicesBlock
        lock.unlock()

        var inputAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &inputAddr, listenerQueue, inputBlock)

        var devicesAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devicesAddr, listenerQueue, devicesBlock)

        lock.lock()
        let lockOn = inputVolumeLockConfig.enabled
        lock.unlock()
        if lockOn {
            rebindInputVolumeListener()
        }
    }

    private func rebindInputVolumeListener() {
        let devID = defaultDeviceID(isInput: true)
        lock.lock()
        if devID == inputVolumeListenerDeviceID && inputVolumeListener != nil {
            lock.unlock()
            return
        }
        let oldDevID = inputVolumeListenerDeviceID
        let oldElements = inputVolumeListenerElements
        let oldBlock = inputVolumeListener
        inputVolumeListenerDeviceID = 0
        inputVolumeListenerElements = []
        inputVolumeListener = nil
        lock.unlock()

        if let oldBlock, oldDevID != 0 {
            for element in oldElements {
                var addr = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyVolumeScalar,
                    mScope: kAudioDevicePropertyScopeInput,
                    mElement: element
                )
                AudioObjectRemovePropertyListenerBlock(oldDevID, &addr, listenerQueue, oldBlock)
            }
        }

        guard devID != 0 else { return }

        var attachElements: [AudioObjectPropertyElement] = []
        for element in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: element
            )
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(devID, &addr),
               AudioObjectIsPropertySettable(devID, &addr, &settable) == noErr,
               settable.boolValue {
                attachElements.append(element)
            }
        }
        guard !attachElements.isEmpty else { return }

        let volBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.lock.lock()
            let lockOn = self.inputVolumeLockConfig.enabled
            let observers = Array(self.deviceListObservers.values)
            self.lock.unlock()
            if lockOn {
                _ = self.enforceInputVolumeLock()
            }
            for observer in observers {
                observer()
            }
        }

        lock.lock()
        inputVolumeListenerDeviceID = devID
        inputVolumeListenerElements = attachElements
        inputVolumeListener = volBlock
        lock.unlock()

        for element in attachElements {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: element
            )
            AudioObjectAddPropertyListenerBlock(devID, &addr, listenerQueue, volBlock)
        }
    }

    private func removeInputVolumeListener() {
        lock.lock()
        let oldDevID = inputVolumeListenerDeviceID
        let oldElements = inputVolumeListenerElements
        let oldBlock = inputVolumeListener
        inputVolumeListenerDeviceID = 0
        inputVolumeListenerElements = []
        inputVolumeListener = nil
        lock.unlock()

        if let oldBlock, oldDevID != 0 {
            for element in oldElements {
                var addr = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyVolumeScalar,
                    mScope: kAudioDevicePropertyScopeInput,
                    mElement: element
                )
                AudioObjectRemovePropertyListenerBlock(oldDevID, &addr, listenerQueue, oldBlock)
            }
        }
    }

    public func removeCoreAudioListeners() {
        removeInputVolumeListener()
        lock.lock()
        guard listenersInstalled else {
            lock.unlock()
            return
        }
        listenersInstalled = false
        let inBlock = defaultInputListener
        let devBlock = deviceListListener
        defaultInputListener = nil
        deviceListListener = nil
        onGuardIntervention = nil
        onInputVolumeLockRestored = nil
        onDevicesChanged = nil
        deviceListObservers.removeAll()
        lock.unlock()

        if let inBlock {
            var inputAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &inputAddr, listenerQueue, inBlock)
        }
        if let devBlock {
            var devicesAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devicesAddr, listenerQueue, devBlock)
        }
    }

    // MARK: - Command Router (Backwards Compatible)

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "audio.snapshot":
            let snap = masterSnapshot()
            return [
                "devices": snap.devices.map { $0.toDictionary() },
                "outputs": snap.outputs.map { $0.toDictionary() },
                "inputs": snap.inputs.map { $0.toDictionary() },
                "volume": Int((snap.outputVolume * 100).rounded()),
                "muted": snap.outputMuted,
                "input_volume": Int((snap.inputVolume * 100).rounded()),
                "input_muted": snap.inputMuted,
                "bluetooth_active": snap.btGuard.bluetoothOutputActive
            ]
        case "audio.set_output":
            guard let idStr = arguments["id"], let id = UInt32(idStr) else {
                return ["ok": false, "error": "missing_device_id"]
            }
            return ["ok": setDefaultDevice(id, isInput: false), "id": Int(id)]
        case "audio.set_input":
            guard let idStr = arguments["id"], let id = UInt32(idStr) else {
                return ["ok": false, "error": "missing_device_id"]
            }
            return ["ok": setDefaultDevice(id, isInput: true), "id": Int(id)]
        case "audio.set_volume":
            let raw = Float(arguments["volume"] ?? "50") ?? 50
            let scalar = raw > 1.0 ? raw / 100.0 : raw
            let ok = setOutputVolume(scalar)
            return ["ok": ok, "volume": Int((outputVolume() * 100).rounded())]
        case "audio.toggle_mute":
            let ok = toggleMute()
            return ["ok": ok, "muted": isOutputMuted()]
        case "audio.toggle_input_mute":
            let ok = toggleInputMute()
            return ["ok": ok, "input_muted": isInputMuted()]
        case "audio.bt_mic_guard":
            return enforceBluetoothMicGuard()
        default:
            return ["error": "unknown_audio_command", "command": command]
        }
    }

    // MARK: - Low-Level CoreAudio Property Helpers

    private func readVolume(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Float {
        guard deviceID != 0 else { return 0 }
        var vol: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        for element in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: scope,
                mElement: element
            )
            if AudioObjectHasProperty(deviceID, &addr),
               AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &vol) == noErr {
                return vol
            }
        }
        return 0
    }

    private func writeVolume(_ volume: Float, deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Bool {
        guard deviceID != 0 else { return false }
        var clamped = min(1.0, max(0.0, volume))
        let size = UInt32(MemoryLayout<Float32>.size)
        var ok = false
        for element in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: scope,
                mElement: element
            )
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(deviceID, &addr),
               AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr,
               settable.boolValue,
               AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &clamped) == noErr {
                ok = true
            }
        }
        return ok
    }

    private func readMute(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Bool? {
        guard deviceID != 0 else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        for element in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: scope,
                mElement: element
            )
            if AudioObjectHasProperty(deviceID, &addr),
               AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &muted) == noErr {
                return muted != 0
            }
        }
        return nil
    }

    private func writeMute(_ muted: Bool, deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Bool {
        guard deviceID != 0 else { return false }
        var flag: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        for element in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: scope,
                mElement: element
            )
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(deviceID, &addr),
               AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr,
               settable.boolValue,
               AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &flag) == noErr {
                return true
            }
        }
        return false
    }

    private func deviceStringProperty(_ devID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfStr: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        let status = withUnsafeMutablePointer(to: &cfStr) { ptr in
            AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, ptr)
        }
        guard status == noErr else { return nil }
        return cfStr as String
    }

    private func transportType(_ devID: AudioDeviceID) -> UInt32 {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var val: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &val) == noErr else {
            return 0
        }
        return val
    }

    private func channelCount(_ devID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(devID, &addr, 0, nil, &size) == noErr, size > 0 else {
            return 0
        }
        let rawPtr = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawPtr.deallocate() }
        guard AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, rawPtr) == noErr else {
            return 0
        }
        let bufferList = rawPtr.assumingMemoryBound(to: AudioBufferList.self)
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}
