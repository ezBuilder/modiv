import AppKit
import AVFoundation
import CoreAudio
import Foundation

public struct AppAudioProcess: Identifiable, Codable, Sendable, Equatable {
    public let pid: pid_t
    public let audioObjectID: UInt32
    public let name: String
    public let bundleID: String
    public let isRunningOutput: Bool
    public var volume: Float
    public var isMuted: Bool
    public var targetOutputDeviceUID: String?
    public var balance: Float
    public var isTapped: Bool
    public var peakLeft: Float
    public var peakRight: Float
    public var rmsLeft: Float
    public var rmsRight: Float

    public var id: pid_t { pid }

    public init(
        pid: pid_t,
        audioObjectID: UInt32,
        name: String,
        bundleID: String,
        isRunningOutput: Bool,
        volume: Float = 1.0,
        isMuted: Bool = false,
        targetOutputDeviceUID: String? = nil,
        balance: Float = 0.0,
        isTapped: Bool = false,
        peakLeft: Float = 0,
        peakRight: Float = 0,
        rmsLeft: Float = 0,
        rmsRight: Float = 0
    ) {
        self.pid = pid
        self.audioObjectID = audioObjectID
        self.name = name
        self.bundleID = bundleID
        self.isRunningOutput = isRunningOutput
        self.volume = min(2.0, max(0.0, volume))
        self.isMuted = isMuted
        self.targetOutputDeviceUID = targetOutputDeviceUID
        self.balance = AudioProcessTapEngine.clampBalance(balance)
        self.isTapped = isTapped
        self.peakLeft = peakLeft
        self.peakRight = peakRight
        self.rmsLeft = rmsLeft
        self.rmsRight = rmsRight
    }
}

public struct AppMixRule: Codable, Sendable, Equatable {
    public let bundleID: String
    public var volume: Float
    public var isMuted: Bool
    public var targetOutputDeviceUID: String?
    public var balance: Float

    public init(
        bundleID: String,
        volume: Float = 1.0,
        isMuted: Bool = false,
        targetOutputDeviceUID: String? = nil,
        balance: Float = 0.0
    ) {
        self.bundleID = bundleID
        self.volume = min(2.0, max(0.0, volume))
        self.isMuted = isMuted
        self.targetOutputDeviceUID = targetOutputDeviceUID
        self.balance = AudioProcessTapEngine.clampBalance(balance)
    }

    private enum CodingKeys: String, CodingKey {
        case bundleID, volume, isMuted, targetOutputDeviceUID, balance
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.bundleID = try c.decode(String.self, forKey: .bundleID)
        let rawVol = try c.decodeIfPresent(Float.self, forKey: .volume) ?? 1.0
        self.volume = min(2.0, max(0.0, rawVol))
        self.isMuted = try c.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        self.targetOutputDeviceUID = try c.decodeIfPresent(String.self, forKey: .targetOutputDeviceUID)
        let rawBalance = try c.decodeIfPresent(Float.self, forKey: .balance) ?? 0.0
        self.balance = AudioProcessTapEngine.clampBalance(rawBalance)
    }
}

public enum EQPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case flat
    case vocalClarity
    case bassBoost
    case lateNight
    case airPodsPro
    case studioReference
    case custom

    public var id: String { rawValue }

    /// 10밴드 파라메트릭 EQ 표준 중심 주파수 (Hz).
    public static let centerFrequencies: [Float] = [
        32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000
    ]

    public static let frequencyLabels: [String] = [
        "32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"
    ]

    public var defaultGains: [Float] {
        switch self {
        case .flat:
            return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .vocalClarity:
            return [-2.0, -1.5, -0.5, 0.5, 2.0, 3.5, 4.0, 3.0, 1.0, -0.5]
        case .bassBoost:
            return [5.5, 5.0, 3.5, 1.5, 0.0, -0.5, 0.0, 1.0, 1.5, 1.0]
        case .lateNight:
            return [-3.5, -2.5, -1.0, 1.0, 2.5, 2.5, 2.0, 1.0, -1.0, -2.5]
        case .airPodsPro:
            return [1.5, 1.0, 0.0, -1.0, 0.5, 1.5, 2.0, 1.0, -0.5, 1.0]
        case .studioReference:
            return [0.5, 0.5, 0.0, -0.5, 0.0, 0.0, 0.5, 1.0, 0.5, 0.0]
        case .custom:
            return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        }
    }

    public func title(isKo: Bool) -> String {
        switch self {
        case .flat: return isKo ? "플랫" : "Flat"
        case .vocalClarity: return isKo ? "보컬 명료화" : "Vocal Clarity"
        case .bassBoost: return isKo ? "베이스 부스트" : "Bass Boost"
        case .lateNight: return isKo ? "야간 컴팩트" : "Late Night"
        case .airPodsPro: return "AirPods Pro"
        case .studioReference: return isKo ? "스튜디오 레퍼런스" : "Studio Ref"
        case .custom: return isKo ? "사용자 지정" : "Custom"
        }
    }
}

public struct ProcessTapCapability: Sendable, Equatable {
    public let osSupported: Bool
    public let permissionGranted: Bool
    public let activeTapCount: Int
    public let fallbackReason: String?

    public init(osSupported: Bool, permissionGranted: Bool, activeTapCount: Int, fallbackReason: String?) {
        self.osSupported = osSupported
        self.permissionGranted = permissionGranted
        self.activeTapCount = activeTapCount
        self.fallbackReason = fallbackReason
    }
}

public struct VUMeterSample: Sendable, Equatable {
    public let peakLeft: Float
    public let peakRight: Float
    public let rmsLeft: Float
    public let rmsRight: Float

    public static let zero = VUMeterSample(peakLeft: 0, peakRight: 0, rmsLeft: 0, rmsRight: 0)
}

/// macOS 14.2+ AudioHardwareCreateProcessTap + AVAudioEngine 기반 앱별 볼륨(0~200%)·뮤트·개별 출력 라우팅·
/// 실시간 L/R VU 미터 및 10밴드 파라메트릭 AVAudioUnitEQ 엔진 (TCC 미허용 시 크래시 없는 안전 폴백).
public final class AudioProcessTapEngine: @unchecked Sendable {
    public static let shared = AudioProcessTapEngine()

    private final class ActiveTapSession {
        let pid: pid_t
        let bundleID: String
        let tapID: AudioObjectID
        let aggregateDeviceID: AudioDeviceID
        let engine: AVAudioEngine
        let eqNode: AVAudioUnitEQ
        let gainMixer: AVAudioMixerNode
        let isMono: Bool

        init(
            pid: pid_t,
            bundleID: String,
            tapID: AudioObjectID,
            aggregateDeviceID: AudioDeviceID,
            engine: AVAudioEngine,
            eqNode: AVAudioUnitEQ,
            gainMixer: AVAudioMixerNode,
            isMono: Bool
        ) {
            self.pid = pid
            self.bundleID = bundleID
            self.tapID = tapID
            self.aggregateDeviceID = aggregateDeviceID
            self.engine = engine
            self.eqNode = eqNode
            self.gainMixer = gainMixer
            self.isMono = isMono
        }
    }

    private let lock = NSLock()
    private let audioBroker: AudioBroker
    private var mixRulesByBundle: [String: AppMixRule] = [:]
    private var activeSessions: [pid_t: ActiveTapSession] = [:]
    private var meterByPID: [pid_t: VUMeterSample] = [:]
    private var lastFallbackReason: String?

    // 10-band Parametric EQ state + reference AVAudioUnitEQ template
    private var eqPreset: EQPreset = .flat
    private var eqGains: [Float] = EQPreset.flat.defaultGains
    private var eqEnabled: Bool = true
    private let referenceEQ: AVAudioUnitEQ

    public init(audioBroker: AudioBroker = .shared) {
        self.audioBroker = audioBroker
        self.referenceEQ = Self.makeConfiguredEQNode(gains: EQPreset.flat.defaultGains, enabled: true)
    }

    deinit {
        stopAllTaps()
    }

    // MARK: - Capability & Process Discovery

    public func capability() -> ProcessTapCapability {
        let osOK: Bool
        if #available(macOS 14.2, *) {
            osOK = true
        } else {
            osOK = false
        }
        let perm = PermissionCenter.shared.status(for: .audioCapture).isGranted
        lock.lock()
        let activeCount = activeSessions.count
        let reason = lastFallbackReason
        lock.unlock()

        let effectiveReason: String?
        if !osOK {
            effectiveReason = "Requires macOS 14.2 or later for CoreAudio ProcessTap."
        } else if !perm {
            effectiveReason = reason ?? "System Audio Capture permission not granted; per-app rules are saved and master audio remains active."
        } else {
            effectiveReason = reason
        }
        return ProcessTapCapability(
            osSupported: osOK,
            permissionGranted: perm,
            activeTapCount: activeCount,
            fallbackReason: effectiveReason
        )
    }

    /// CoreAudio Process Object 목록(macOS 14.2+)을 스캔해 오디오 앱 목록을 반환한다.
    public func discoverAudioProcesses() -> [AppAudioProcess] {
        let selfPID = getpid()
        var discovered: [AppAudioProcess] = []
        var seenPIDs = Set<pid_t>()

        if #available(macOS 14.2, *) {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyProcessObjectList,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var size: UInt32 = 0
            if AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
               size > 0 {
                let count = Int(size) / MemoryLayout<AudioObjectID>.size
                var objects = [AudioObjectID](repeating: 0, count: count)
                if AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &objects) == noErr {
                    for objID in objects {
                        guard let pid = readProcessPID(objID), pid > 0, pid != selfPID else { continue }
                        let isRunningOut = readProcessBool(objID, selector: kAudioProcessPropertyIsRunningOutput)
                        let runningApp = NSRunningApplication(processIdentifier: pid)
                        let rawBundle = readProcessString(objID, selector: kAudioProcessPropertyBundleID)
                            ?? runningApp?.bundleIdentifier
                            ?? "pid.\(pid)"
                        let isRegularApp = runningApp?.activationPolicy == .regular
                        guard isRunningOut || isRegularApp else { continue }
                        guard seenPIDs.insert(pid).inserted else { continue }

                        let name = runningApp?.localizedName
                            ?? rawBundle.split(separator: ".").last.map(String.init)
                            ?? "App \(pid)"

                        discovered.append(buildAppProcess(
                            pid: pid,
                            audioObjectID: objID,
                            name: name,
                            bundleID: rawBundle,
                            isRunningOutput: isRunningOut
                        ))
                    }
                }
            }
        }

        // 실행 중인 주요 오디오/브라우저/화상회의 앱 보완 노출
        let mediaHints: Set<String> = [
            "com.apple.Music", "com.spotify.client", "com.apple.Safari",
            "com.google.Chrome", "company.thebrowser.Browser", "us.zoom.xos",
            "com.tinyspeck.slackmacgap", "com.hnc.Discord", "com.microsoft.teams2"
        ]
        for app in NSWorkspace.shared.runningApplications {
            guard app.processIdentifier != selfPID,
                  let bid = app.bundleIdentifier,
                  mediaHints.contains(bid),
                  seenPIDs.insert(app.processIdentifier).inserted else { continue }
            let objID = translatePIDToAudioObject(app.processIdentifier) ?? 0
            discovered.append(buildAppProcess(
                pid: app.processIdentifier,
                audioObjectID: objID,
                name: app.localizedName ?? bid,
                bundleID: bid,
                isRunningOutput: false
            ))
        }

        return discovered.sorted { lhs, rhs in
            if lhs.isRunningOutput != rhs.isRunningOutput { return lhs.isRunningOutput && !rhs.isRunningOutput }
            if lhs.isTapped != rhs.isTapped { return lhs.isTapped && !rhs.isTapped }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private func buildAppProcess(
        pid: pid_t,
        audioObjectID: UInt32,
        name: String,
        bundleID: String,
        isRunningOutput: Bool
    ) -> AppAudioProcess {
        lock.lock()
        let rule = mixRulesByBundle[bundleID]
        let tapped = activeSessions[pid] != nil
        let meter = meterByPID[pid] ?? .zero
        lock.unlock()

        return AppAudioProcess(
            pid: pid,
            audioObjectID: audioObjectID,
            name: name,
            bundleID: bundleID,
            isRunningOutput: isRunningOutput,
            volume: rule?.volume ?? 1.0,
            isMuted: rule?.isMuted ?? false,
            targetOutputDeviceUID: rule?.targetOutputDeviceUID,
            balance: rule?.balance ?? 0.0,
            isTapped: tapped,
            peakLeft: meter.peakLeft,
            peakRight: meter.peakRight,
            rmsLeft: meter.rmsLeft,
            rmsRight: meter.rmsRight
        )
    }

    // MARK: - Per-App Volume (0~200%), Mute & Output Routing

    public static func clampBalance(_ balance: Float) -> Float {
        guard balance.isFinite else { return 0.0 }
        let clamped = min(1.0, max(-1.0, balance))
        return clamped == 0.0 ? 0.0 : clamped
    }

    public static func effectivePan(for balance: Float, channelCount: Int) -> Float {
        guard channelCount >= 2 else { return 0.0 }
        return clampBalance(balance)
    }

    public static func balanceGains(for balance: Float, channelCount: Int) -> (left: Float, right: Float) {
        guard channelCount >= 2 else { return (1.0, 1.0) }
        let pan = clampBalance(balance)
        if pan == 0.0 { return (1.0, 1.0) }
        if pan < 0.0 { return (1.0, 1.0 + pan) }
        return (1.0 - pan, 1.0)
    }

    /// Zero-allocation, lock-free stereo balance DSP helper.
    /// Returns immediately without touching samples when centered (0.0) or mono (channelCount < 2).
    public static func applyBalance(
        _ balance: Float,
        toStereoBuffers left: UnsafeMutablePointer<Float>,
        right: UnsafeMutablePointer<Float>,
        frameCount: Int,
        channelCount: Int
    ) {
        guard channelCount >= 2, frameCount > 0 else { return }
        let gains = balanceGains(for: balance, channelCount: channelCount)
        if gains.left == 1.0 && gains.right == 1.0 { return }
        for i in 0..<frameCount {
            left[i] *= gains.left
            right[i] *= gains.right
        }
    }

    public func setAppVolume(pid: pid_t, bundleID: String, volume: Float) {
        let clamped = min(2.0, max(0.0, volume))
        lock.lock()
        var rule = mixRulesByBundle[bundleID] ?? AppMixRule(bundleID: bundleID)
        rule.volume = clamped
        mixRulesByBundle[bundleID] = rule
        let session = activeSessions[pid]
        lock.unlock()

        if let session {
            session.gainMixer.outputVolume = rule.isMuted ? 0.0 : clamped
        }
    }

    public func setAppMuted(pid: pid_t, bundleID: String, muted: Bool) {
        lock.lock()
        var rule = mixRulesByBundle[bundleID] ?? AppMixRule(bundleID: bundleID)
        rule.isMuted = muted
        mixRulesByBundle[bundleID] = rule
        let session = activeSessions[pid]
        lock.unlock()

        if let session {
            session.gainMixer.outputVolume = muted ? 0.0 : rule.volume
        }
    }

    public func setAppBalance(pid: pid_t, bundleID: String, balance: Float) {
        let clamped = Self.clampBalance(balance)
        lock.lock()
        var rule = mixRulesByBundle[bundleID] ?? AppMixRule(bundleID: bundleID)
        rule.balance = clamped
        mixRulesByBundle[bundleID] = rule
        let session = activeSessions[pid]
        lock.unlock()

        if let session {
            session.gainMixer.pan = session.isMono ? 0.0 : clamped
        }
    }

    public func setAppOutputDevice(pid: pid_t, bundleID: String, deviceUID: String?) {
        let normalized = (deviceUID?.isEmpty == true) ? nil : deviceUID
        lock.lock()
        var rule = mixRulesByBundle[bundleID] ?? AppMixRule(bundleID: bundleID)
        rule.targetOutputDeviceUID = normalized
        mixRulesByBundle[bundleID] = rule
        let wasActive = activeSessions[pid] != nil
        lock.unlock()

        if wasActive {
            stopTap(for: pid)
            _ = startTap(for: pid, bundleID: bundleID)
        }
    }

    public func rule(for bundleID: String) -> AppMixRule {
        lock.lock()
        defer { lock.unlock() }
        return mixRulesByBundle[bundleID] ?? AppMixRule(bundleID: bundleID)
    }

    public func exportMixRules() -> [AppMixRule] {
        lock.lock()
        defer { lock.unlock() }
        return Array(mixRulesByBundle.values).sorted { $0.bundleID < $1.bundleID }
    }

    public func importMixRules(_ rules: [AppMixRule]) {
        lock.lock()
        let updated = Dictionary(uniqueKeysWithValues: rules.map { ($0.bundleID, $0) })
        mixRulesByBundle = updated
        let updates: [(session: ActiveTapSession, rule: AppMixRule)] = activeSessions.values.compactMap { session in
            guard let rule = updated[session.bundleID] else { return nil }
            return (session, rule)
        }
        lock.unlock()

        for item in updates {
            item.session.gainMixer.outputVolume = item.rule.isMuted ? 0.0 : item.rule.volume
            item.session.gainMixer.pan = item.session.isMono ? 0.0 : item.rule.balance
        }
    }

    public func meterLevels(for pid: pid_t) -> VUMeterSample {
        lock.lock()
        defer { lock.unlock() }
        return meterByPID[pid] ?? .zero
    }

    // MARK: - CoreAudio ProcessTap + AVAudioEngine Lifecycle

    /// macOS 14.2+ AudioHardwareCreateProcessTap + AggregateDevice + AVAudioEngine 실시간 믹서/EQ/VU 시작.
    /// TCC 미허용 또는 유효하지 않은 PID 시 크래시 없이 false와 안전 폴백 사유를 기록한다.
    @discardableResult
    public func startTap(for pid: pid_t, bundleID: String) -> Bool {
        guard pid > 0, pid != getpid() else {
            recordFallback("Invalid target PID for ProcessTap.")
            return false
        }

        lock.lock()
        if activeSessions[pid] != nil {
            lock.unlock()
            return true
        }
        let rule = mixRulesByBundle[bundleID] ?? AppMixRule(bundleID: bundleID)
        let gains = eqGains
        let eqOn = eqEnabled
        lock.unlock()

        guard #available(macOS 14.2, *) else {
            recordFallback("CoreAudio ProcessTap requires macOS 14.2+.")
            return false
        }

        guard let processObjectID = translatePIDToAudioObject(pid), processObjectID != 0 else {
            recordFallback("Target process has no active CoreAudio process object.")
            return false
        }

        let tapDesc = CATapDescription(stereoMixdownOfProcesses: [processObjectID])
        tapDesc.name = "Modiv Tap \(bundleID)"
        tapDesc.isPrivate = true
        tapDesc.muteBehavior = .mutedWhenTapped

        var tapID: AudioObjectID = 0
        let tapErr = AudioHardwareCreateProcessTap(tapDesc, &tapID)
        guard tapErr == noErr, tapID != 0 else {
            recordFallback("ProcessTap creation denied or unavailable (OSStatus \(tapErr)).")
            return false
        }

        let targetOutUID = rule.targetOutputDeviceUID ?? defaultOutputDeviceUID()
        let aggUID = "app.ezbuilder.modiv.tap.\(pid).\(UUID().uuidString.prefix(8))"
        var aggDict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Modiv Tap \(pid)",
            kAudioAggregateDeviceUIDKey: aggUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapDesc.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true
                ]
            ]
        ]
        if let targetOutUID, !targetOutUID.isEmpty {
            aggDict[kAudioAggregateDeviceMainSubDeviceKey] = targetOutUID
            aggDict[kAudioAggregateDeviceSubDeviceListKey] = [
                [kAudioSubDeviceUIDKey: targetOutUID]
            ]
        }

        var aggDeviceID: AudioDeviceID = 0
        let aggErr = AudioHardwareCreateAggregateDevice(aggDict as CFDictionary, &aggDeviceID)
        guard aggErr == noErr, aggDeviceID != 0 else {
            _ = AudioHardwareDestroyProcessTap(tapID)
            recordFallback("Aggregate tap device creation failed (OSStatus \(aggErr)).")
            return false
        }

        let engine = AVAudioEngine()
        let eqNode = Self.makeConfiguredEQNode(gains: gains, enabled: eqOn)
        let gainMixer = AVAudioMixerNode()
        gainMixer.outputVolume = rule.isMuted ? 0.0 : rule.volume

        engine.attach(eqNode)
        engine.attach(gainMixer)

        // Bind input & output HAL audio units to the aggregate tap device
        if let inputAU = engine.inputNode.audioUnit {
            var dev = aggDeviceID
            AudioUnitSetProperty(
                inputAU,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &dev,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
        }
        if let outputAU = engine.outputNode.audioUnit {
            var dev = aggDeviceID
            AudioUnitSetProperty(
                outputAU,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &dev,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
        }

        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            _ = AudioHardwareDestroyAggregateDevice(aggDeviceID)
            _ = AudioHardwareDestroyProcessTap(tapID)
            recordFallback("Invalid audio stream format on tapped process.")
            return false
        }

        let isMono = format.channelCount < 2
        gainMixer.pan = Self.effectivePan(for: rule.balance, channelCount: Int(format.channelCount))

        engine.connect(engine.inputNode, to: eqNode, format: format)
        engine.connect(eqNode, to: gainMixer, format: format)
        engine.connect(gainMixer, to: engine.mainMixerNode, format: format)

        gainMixer.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            let sample = Self.computeVUSample(from: buffer)
            self?.updateMeter(pid: pid, sample: sample)
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            gainMixer.removeTap(onBus: 0)
            engine.stop()
            _ = AudioHardwareDestroyAggregateDevice(aggDeviceID)
            _ = AudioHardwareDestroyProcessTap(tapID)
            recordFallback("AVAudioEngine start failed: \(error.localizedDescription)")
            return false
        }

        let session = ActiveTapSession(
            pid: pid,
            bundleID: bundleID,
            tapID: tapID,
            aggregateDeviceID: aggDeviceID,
            engine: engine,
            eqNode: eqNode,
            gainMixer: gainMixer,
            isMono: isMono
        )
        lock.lock()
        activeSessions[pid] = session
        lastFallbackReason = nil
        lock.unlock()
        return true
    }

    public func stopTap(for pid: pid_t) {
        lock.lock()
        let session = activeSessions.removeValue(forKey: pid)
        meterByPID.removeValue(forKey: pid)
        lock.unlock()

        guard let session else { return }
        session.gainMixer.removeTap(onBus: 0)
        session.engine.stop()
        _ = AudioHardwareDestroyAggregateDevice(session.aggregateDeviceID)
        if #available(macOS 14.2, *) {
            _ = AudioHardwareDestroyProcessTap(session.tapID)
        }
    }

    public func stopAllTaps() {
        lock.lock()
        let pids = Array(activeSessions.keys)
        lock.unlock()
        for pid in pids {
            stopTap(for: pid)
        }
    }

    // MARK: - 10-Band Parametric AVAudioUnitEQ

    public func currentEQState() -> (preset: EQPreset, gains: [Float], enabled: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (eqPreset, eqGains, eqEnabled)
    }

    public func applyEQPreset(_ preset: EQPreset) {
        let gains = preset.defaultGains
        lock.lock()
        eqPreset = preset
        eqGains = gains
        let sessions = Array(activeSessions.values)
        let enabled = eqEnabled
        lock.unlock()

        Self.applyGains(gains, enabled: enabled, to: referenceEQ)
        for session in sessions {
            Self.applyGains(gains, enabled: enabled, to: session.eqNode)
        }
    }

    public func setEQBand(index: Int, gainDB: Float) {
        guard index >= 0 && index < EQPreset.centerFrequencies.count else { return }
        let clamped = min(12.0, max(-12.0, gainDB))
        lock.lock()
        eqGains[index] = clamped
        eqPreset = .custom
        let gains = eqGains
        let enabled = eqEnabled
        let sessions = Array(activeSessions.values)
        lock.unlock()

        Self.applyGains(gains, enabled: enabled, to: referenceEQ)
        for session in sessions {
            Self.applyGains(gains, enabled: enabled, to: session.eqNode)
        }
    }

    public func setEQGains(_ gains: [Float], preset: EQPreset = .custom) {
        guard gains.count == EQPreset.centerFrequencies.count else { return }
        let clamped = gains.map { min(12.0, max(-12.0, $0)) }
        lock.lock()
        eqGains = clamped
        eqPreset = preset
        let enabled = eqEnabled
        let sessions = Array(activeSessions.values)
        lock.unlock()

        Self.applyGains(clamped, enabled: enabled, to: referenceEQ)
        for session in sessions {
            Self.applyGains(clamped, enabled: enabled, to: session.eqNode)
        }
    }

    public func setEQEnabled(_ enabled: Bool) {
        lock.lock()
        eqEnabled = enabled
        let gains = eqGains
        let sessions = Array(activeSessions.values)
        lock.unlock()

        Self.applyGains(gains, enabled: enabled, to: referenceEQ)
        for session in sessions {
            Self.applyGains(gains, enabled: enabled, to: session.eqNode)
        }
    }

    /// 10밴드 파라메트릭 EQ 게인으로부터 로그 주파수 축(20Hz..20kHz) 응답 곡선 샘플을 계산한다.
    public static func frequencyResponseCurve(gains: [Float], sampleCount: Int = 60) -> [Float] {
        guard sampleCount >= 2, gains.count == EQPreset.centerFrequencies.count else { return [] }
        let logMin = log10(20.0)
        let logMax = log10(20_000.0)
        let centers = EQPreset.centerFrequencies.map { log10(Double($0)) }
        let sigma = 0.24

        var curve = [Float](repeating: 0, count: sampleCount)
        for i in 0..<sampleCount {
            let t = Double(i) / Double(sampleCount - 1)
            let logF = logMin + (logMax - logMin) * t
            var sum = 0.0
            for (idx, center) in centers.enumerated() {
                let d = (logF - center) / sigma
                sum += Double(gains[idx]) * exp(-0.5 * d * d)
            }
            curve[i] = Float(min(14.0, max(-14.0, sum)))
        }
        return curve
    }

    public func referenceEQBandGains() -> [Float] {
        referenceEQ.bands.map(\.gain)
    }

    public func estimatedMemoryBytes() -> UInt64 {
        lock.lock()
        let sessions = activeSessions.count
        let rules = mixRulesByBundle.count
        lock.unlock()
        return UInt64(96 * 1024 + sessions * 512 * 1024 + rules * 128)
    }

    // MARK: - Private Audio & CoreAudio Helpers

    private static func makeConfiguredEQNode(gains: [Float], enabled: Bool) -> AVAudioUnitEQ {
        let eq = AVAudioUnitEQ(numberOfBands: EQPreset.centerFrequencies.count)
        applyGains(gains, enabled: enabled, to: eq)
        return eq
    }

    private static func applyGains(_ gains: [Float], enabled: Bool, to eq: AVAudioUnitEQ) {
        eq.bypass = !enabled
        for (idx, freq) in EQPreset.centerFrequencies.enumerated() where idx < eq.bands.count {
            let band = eq.bands[idx]
            band.filterType = .parametric
            band.frequency = freq
            band.bandwidth = 1.0
            band.gain = idx < gains.count ? min(12.0, max(-12.0, gains[idx])) : 0.0
            band.bypass = !enabled
        }
    }

    private static func computeVUSample(from buffer: AVAudioPCMBuffer) -> VUMeterSample {
        guard let channelData = buffer.floatChannelData, buffer.frameLength > 0 else {
            return .zero
        }
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        func analyze(_ ptr: UnsafeMutablePointer<Float>) -> (peak: Float, rms: Float) {
            var peak: Float = 0
            var sumSq: Float = 0
            for i in 0..<frames {
                let s = abs(ptr[i])
                if s > peak { peak = s }
                sumSq += s * s
            }
            let rms = sqrt(sumSq / Float(max(1, frames)))
            return (min(1.0, peak), min(1.0, rms * 1.45))
        }
        let left = analyze(channelData[0])
        let right = channels > 1 ? analyze(channelData[1]) : left
        return VUMeterSample(peakLeft: left.peak, peakRight: right.peak, rmsLeft: left.rms, rmsRight: right.rms)
    }

    private func updateMeter(pid: pid_t, sample: VUMeterSample) {
        lock.lock()
        meterByPID[pid] = sample
        lock.unlock()
    }

    private func recordFallback(_ message: String) {
        lock.lock()
        lastFallbackReason = message
        lock.unlock()
    }

    private func defaultOutputDeviceUID() -> String? {
        let outID = audioBroker.defaultDeviceID(isInput: false)
        return audioBroker.listDevices().first(where: { $0.id == outID })?.uid
    }

    private func translatePIDToAudioObject(_ pid: pid_t) -> AudioObjectID? {
        guard #available(macOS 14.2, *) else { return nil }
        var targetPID = pid
        var objID: AudioObjectID = 0
        var outSize = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            UInt32(MemoryLayout<pid_t>.size),
            &targetPID,
            &outSize,
            &objID
        )
        return status == noErr ? objID : nil
    }

    private func readProcessPID(_ objID: AudioObjectID) -> pid_t? {
        guard #available(macOS 14.2, *) else { return nil }
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        return AudioObjectGetPropertyData(objID, &addr, 0, nil, &size, &pid) == noErr ? pid : nil
    }

    private func readProcessBool(_ objID: AudioObjectID, selector: AudioObjectPropertySelector) -> Bool {
        var flag: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(objID, &addr, 0, nil, &size, &flag) == noErr else { return false }
        return flag != 0
    }

    private func readProcessString(_ objID: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var cfStr: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = withUnsafeMutablePointer(to: &cfStr) { ptr in
            AudioObjectGetPropertyData(objID, &addr, 0, nil, &size, ptr)
        }
        guard status == noErr else { return nil }
        return cfStr as String
    }
}
