import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

private final class MockAudioQuickConfigBackend: AudioQuickConfigBackend {
    var devices: [AudioDeviceInfo]
    var state: AudioSystemState
    var failAtStep: String?
    var recordedCalls: [String] = []

    init(devices: [AudioDeviceInfo], initialState: AudioSystemState) {
        self.devices = devices
        self.state = initialState
    }

    func listDevices() -> [AudioDeviceInfo] {
        devices
    }

    func captureState() -> AudioSystemState {
        state
    }

    func setDefaultOutputDevice(id: UInt32) -> Bool {
        recordedCalls.append("output_device:\(id)")
        if failAtStep == "output_device" { return false }
        guard let dev = devices.first(where: { $0.id == id && $0.isOutput }) else { return false }
        state.outputDeviceUID = dev.uid
        state.outputDeviceName = dev.name
        return true
    }

    func setDefaultInputDevice(id: UInt32) -> Bool {
        recordedCalls.append("input_device:\(id)")
        if failAtStep == "input_device" { return false }
        guard let dev = devices.first(where: { $0.id == id && $0.isInput }) else { return false }
        state.inputDeviceUID = dev.uid
        state.inputDeviceName = dev.name
        return true
    }

    func setOutputVolume(_ volume: Float) -> Bool {
        recordedCalls.append("output_volume")
        if failAtStep == "output_volume" { return false }
        state.outputVolume = min(1.0, max(0.0, volume))
        return true
    }

    func setOutputMuted(_ muted: Bool) -> Bool {
        recordedCalls.append("output_mute")
        if failAtStep == "output_mute" { return false }
        state.outputMuted = muted
        return true
    }

    func setInputVolume(_ volume: Float) -> Bool {
        recordedCalls.append("input_volume")
        if failAtStep == "input_volume" { return false }
        state.inputVolume = min(1.0, max(0.0, volume))
        return true
    }

    func setInputMuted(_ muted: Bool) -> Bool {
        recordedCalls.append("input_mute")
        if failAtStep == "input_mute" { return false }
        state.inputMuted = muted
        return true
    }

    func applyAppMixRules(_ rules: [AppMixRule]) -> Bool {
        recordedCalls.append("app_mix")
        if failAtStep == "app_mix" { return false }
        state.appMixRules = rules
        return true
    }

    func applyEQ(_ eq: AudioEQSnapshot) -> Bool {
        recordedCalls.append("eq")
        if failAtStep == "eq" { return false }
        state.eq = eq
        return true
    }
}

final class AudioRound11Tests: XCTestCase {
    private let builtInOut = AudioDeviceInfo(
        id: 101,
        name: "MacBook Pro Speakers",
        uid: "uid-builtin-out",
        isOutput: true,
        isInput: false,
        isBluetooth: false,
        isBuiltIn: true,
        isDefaultOutput: true,
        isDefaultInput: false
    )

    private let usbDacOut = AudioDeviceInfo(
        id: 102,
        name: "Desk USB DAC",
        uid: "uid-usb-dac",
        isOutput: true,
        isInput: false,
        isBluetooth: false,
        isBuiltIn: false,
        isDefaultOutput: false,
        isDefaultInput: false
    )

    private let builtInMic = AudioDeviceInfo(
        id: 201,
        name: "MacBook Pro Microphone",
        uid: "uid-builtin-mic",
        isOutput: false,
        isInput: true,
        isBluetooth: false,
        isBuiltIn: true,
        isDefaultOutput: false,
        isDefaultInput: true
    )

    private let usbMic = AudioDeviceInfo(
        id: 202,
        name: "Studio USB Mic",
        uid: "uid-usb-mic",
        isOutput: false,
        isInput: true,
        isBluetooth: false,
        isBuiltIn: false,
        isDefaultOutput: false,
        isDefaultInput: false
    )

    private func makeBaselineState() -> AudioSystemState {
        AudioSystemState(
            outputDeviceUID: builtInOut.uid,
            outputDeviceName: builtInOut.name,
            outputVolume: 0.40,
            outputMuted: false,
            inputDeviceUID: builtInMic.uid,
            inputDeviceName: builtInMic.name,
            inputVolume: 0.65,
            inputMuted: false,
            appMixRules: [
                AppMixRule(bundleID: "com.apple.Music", volume: 0.80, isMuted: false, targetOutputDeviceUID: nil)
            ],
            eq: AudioEQSnapshot(preset: .flat, gains: EQPreset.flat.defaultGains, enabled: true)
        )
    }

    func testQuickConfigSaveAndApplyFullState() {
        let initial = makeBaselineState()
        let backend = MockAudioQuickConfigBackend(
            devices: [builtInOut, usbDacOut, builtInMic, usbMic],
            initialState: initial
        )

        let desiredState = AudioSystemState(
            outputDeviceUID: usbDacOut.uid,
            outputDeviceName: usbDacOut.name,
            outputVolume: 0.72,
            outputMuted: false,
            inputDeviceUID: usbMic.uid,
            inputDeviceName: usbMic.name,
            inputVolume: 0.85,
            inputMuted: true,
            appMixRules: [
                AppMixRule(bundleID: "com.spotify.client", volume: 1.25, isMuted: false, targetOutputDeviceUID: usbDacOut.uid),
                AppMixRule(bundleID: "us.zoom.xos", volume: 1.0, isMuted: true, targetOutputDeviceUID: nil)
            ],
            eq: AudioEQSnapshot(preset: .vocalClarity, gains: EQPreset.vocalClarity.defaultGains, enabled: true)
        )
        let config = AudioQuickConfig.capture(name: "Desk Studio", from: desiredState)

        let report = AudioQuickConfigApplier.apply(config: config, backend: backend, volumeCap: nil)

        XCTAssertEqual(report.status, .applied)
        XCTAssertTrue(report.skippedItems.isEmpty)
        XCTAssertFalse(report.rolledBack)
        XCTAssertEqual(report.previousState, initial)
        XCTAssertEqual(backend.state, desiredState)
    }

    func testQuickConfigSkipsMissingDevicesAndReportsSkippedItems() {
        let initial = makeBaselineState()
        let backend = MockAudioQuickConfigBackend(
            devices: [builtInOut, builtInMic],
            initialState: initial
        )

        let config = AudioQuickConfig(
            name: "Missing Dock Setup",
            outputDeviceUID: "uid-missing-dac",
            outputDeviceName: "Missing DAC",
            outputVolume: 0.55,
            outputMuted: false,
            inputDeviceUID: "uid-missing-mic",
            inputDeviceName: "Missing Mic",
            inputVolume: 0.70,
            inputMuted: false,
            appMixRules: [
                AppMixRule(bundleID: "com.apple.Music", volume: 1.2, isMuted: false, targetOutputDeviceUID: "uid-missing-route")
            ],
            eq: AudioEQSnapshot(preset: .bassBoost, gains: EQPreset.bassBoost.defaultGains, enabled: true)
        )

        let report = AudioQuickConfigApplier.apply(config: config, backend: backend)

        XCTAssertEqual(report.status, .appliedWithSkips)
        XCTAssertFalse(report.rolledBack)
        XCTAssertEqual(report.skippedItems.count, 3)
        XCTAssertTrue(report.skippedItems.contains { $0.reason == .missingOutputDevice && $0.label == "Missing DAC" })
        XCTAssertTrue(report.skippedItems.contains { $0.reason == .missingInputDevice && $0.label == "Missing Mic" })
        XCTAssertTrue(report.skippedItems.contains { $0.reason == .missingAppRoutingDevice })

        // Remaining settings still applied cleanly.
        XCTAssertEqual(backend.state.outputDeviceUID, builtInOut.uid)
        XCTAssertEqual(backend.state.inputDeviceUID, builtInMic.uid)
        XCTAssertEqual(backend.state.outputVolume, 0.55, accuracy: 0.001)
        XCTAssertEqual(backend.state.inputVolume, 0.70, accuracy: 0.001)
        XCTAssertEqual(backend.state.appMixRules.first?.volume ?? 0, 1.2, accuracy: 0.001)
        XCTAssertNil(backend.state.appMixRules.first?.targetOutputDeviceUID)
        XCTAssertEqual(backend.state.eq.preset, .bassBoost)
    }

    func testQuickConfigRollbackOnMidwayFailure() {
        let initial = makeBaselineState()
        let backend = MockAudioQuickConfigBackend(
            devices: [builtInOut, usbDacOut, builtInMic, usbMic],
            initialState: initial
        )
        backend.failAtStep = "input_volume"

        let config = AudioQuickConfig(
            name: "Failing Preset",
            outputDeviceUID: usbDacOut.uid,
            outputDeviceName: usbDacOut.name,
            outputVolume: 0.80,
            outputMuted: true,
            inputDeviceUID: usbMic.uid,
            inputDeviceName: usbMic.name,
            inputVolume: 0.90,
            inputMuted: true,
            appMixRules: [
                AppMixRule(bundleID: "com.spotify.client", volume: 1.5, isMuted: false, targetOutputDeviceUID: nil)
            ],
            eq: AudioEQSnapshot(preset: .lateNight, gains: EQPreset.lateNight.defaultGains, enabled: false)
        )

        let report = AudioQuickConfigApplier.apply(config: config, backend: backend)

        XCTAssertEqual(report.status, .rolledBack)
        XCTAssertTrue(report.rolledBack)
        XCTAssertEqual(report.failedStep, "input_volume")
        // Verify rollback restored exact pre-apply state (devices, volumes, mutes, app rules, EQ).
        XCTAssertEqual(backend.state, initial)
    }

    func testQuickConfigOneClickRestorePreviousState() {
        let initial = makeBaselineState()
        let backend = MockAudioQuickConfigBackend(
            devices: [builtInOut, usbDacOut, builtInMic, usbMic],
            initialState: initial
        )

        let config = AudioQuickConfig(
            name: "Meeting",
            outputDeviceUID: usbDacOut.uid,
            outputDeviceName: usbDacOut.name,
            outputVolume: 0.60,
            outputMuted: false,
            inputDeviceUID: usbMic.uid,
            inputDeviceName: usbMic.name,
            inputVolume: 0.80,
            inputMuted: false,
            appMixRules: [],
            eq: AudioEQSnapshot(preset: .vocalClarity, gains: EQPreset.vocalClarity.defaultGains, enabled: true)
        )

        let report = AudioQuickConfigApplier.apply(config: config, backend: backend)
        XCTAssertEqual(report.status, .applied)
        XCTAssertEqual(backend.state.outputDeviceUID, usbDacOut.uid)

        AudioQuickConfigApplier.restore(state: report.previousState, backend: backend)
        XCTAssertEqual(backend.state, initial)
    }

    func testAutoApplyDefaultOff() {
        let config = AudioAutoApplyConfig.default
        XCTAssertFalse(config.enabled)

        let engine = AudioAutoApplyEngine()
        let preset = AudioQuickConfig(name: "DAC", outputDeviceUID: usbDacOut.uid, outputVolume: 0.5)
        engine.syncBaseline(devices: [builtInOut, builtInMic])

        let decision = engine.handleDeviceListChange(
            devices: [builtInOut, usbDacOut, builtInMic],
            config: config,
            quickConfigs: [preset],
            at: Date(timeIntervalSince1970: 1_000)
        )
        XCTAssertEqual(decision, .suppressed(.disabled))
    }

    func testAutoApplyDebounceSuppressesFlapping() {
        let preset = AudioQuickConfig(name: "DAC", outputDeviceUID: usbDacOut.uid, outputVolume: 0.85)
        let rule = AudioAutoApplyRule(
            triggerDeviceUID: usbDacOut.uid,
            triggerDeviceName: usbDacOut.name,
            configID: preset.id,
            enabled: true
        )
        let autoConfig = AudioAutoApplyConfig(
            enabled: true,
            debounceSeconds: 2.0,
            manualOverrideGraceSeconds: 30.0,
            maxOutputVolumeCap: 0.65,
            rules: [rule]
        )

        let engine = AudioAutoApplyEngine()
        let t0 = Date(timeIntervalSince1970: 10_000)
        engine.syncBaseline(devices: [builtInOut, builtInMic])

        // 1. Connect DAC at t0 -> pending until t0 + 2s
        let d1 = engine.handleDeviceListChange(
            devices: [builtInOut, usbDacOut, builtInMic],
            config: autoConfig,
            quickConfigs: [preset],
            at: t0
        )
        XCTAssertEqual(d1, .pending(deviceUID: usbDacOut.uid, configID: preset.id, readyAt: t0.addingTimeInterval(2.0)))

        // 2. Rapid disconnect at t0 + 0.5s -> cancels pending
        let d2 = engine.handleDeviceListChange(
            devices: [builtInOut, builtInMic],
            config: autoConfig,
            quickConfigs: [preset],
            at: t0.addingTimeInterval(0.5)
        )
        XCTAssertEqual(d2, .noChange)
        XCTAssertEqual(
            engine.evaluatePending(devices: [builtInOut, builtInMic], config: autoConfig, quickConfigs: [preset], at: t0.addingTimeInterval(2.5)),
            .noChange
        )

        // 3. Reconnect at t0 + 1.0s -> pending until t0 + 3.0s
        let d3 = engine.handleDeviceListChange(
            devices: [builtInOut, usbDacOut, builtInMic],
            config: autoConfig,
            quickConfigs: [preset],
            at: t0.addingTimeInterval(1.0)
        )
        XCTAssertEqual(d3, .pending(deviceUID: usbDacOut.uid, configID: preset.id, readyAt: t0.addingTimeInterval(3.0)))

        // 4. Before settle (t0 + 2.5s) -> still pending
        let d4 = engine.evaluatePending(
            devices: [builtInOut, usbDacOut, builtInMic],
            config: autoConfig,
            quickConfigs: [preset],
            at: t0.addingTimeInterval(2.5)
        )
        XCTAssertEqual(d4, .pending(deviceUID: usbDacOut.uid, configID: preset.id, readyAt: t0.addingTimeInterval(3.0)))

        // 5. Settled at t0 + 3.0s -> apply with volumeCap 0.65
        let d5 = engine.evaluatePending(
            devices: [builtInOut, usbDacOut, builtInMic],
            config: autoConfig,
            quickConfigs: [preset],
            at: t0.addingTimeInterval(3.0)
        )
        XCTAssertEqual(d5, .apply(config: preset, triggerDeviceUID: usbDacOut.uid, volumeCap: 0.65))
    }

    func testAutoApplyRespectsManualOverrideGrace() {
        let preset = AudioQuickConfig(name: "DAC", outputDeviceUID: usbDacOut.uid, outputVolume: 0.60)
        let rule = AudioAutoApplyRule(
            triggerDeviceUID: usbDacOut.uid,
            triggerDeviceName: usbDacOut.name,
            configID: preset.id,
            enabled: true
        )
        let autoConfig = AudioAutoApplyConfig(
            enabled: true,
            debounceSeconds: 1.0,
            manualOverrideGraceSeconds: 30.0,
            maxOutputVolumeCap: 0.70,
            rules: [rule]
        )

        let engine = AudioAutoApplyEngine()
        let t0 = Date(timeIntervalSince1970: 20_000)
        engine.syncBaseline(devices: [builtInOut, builtInMic])

        // User manually changes volume at t0.
        engine.recordManualChange(at: t0)

        // Device connects 10s later -> suppressed by manual override grace.
        let d1 = engine.handleDeviceListChange(
            devices: [builtInOut, usbDacOut, builtInMic],
            config: autoConfig,
            quickConfigs: [preset],
            at: t0.addingTimeInterval(10.0)
        )
        XCTAssertEqual(d1, .suppressed(.manualOverrideGrace))

        // Disconnect and reconnect after grace period (t0 + 35s) -> allowed.
        _ = engine.handleDeviceListChange(
            devices: [builtInOut, builtInMic],
            config: autoConfig,
            quickConfigs: [preset],
            at: t0.addingTimeInterval(32.0)
        )
        let d2 = engine.handleDeviceListChange(
            devices: [builtInOut, usbDacOut, builtInMic],
            config: autoConfig,
            quickConfigs: [preset],
            at: t0.addingTimeInterval(35.0)
        )
        XCTAssertEqual(d2, .pending(deviceUID: usbDacOut.uid, configID: preset.id, readyAt: t0.addingTimeInterval(36.0)))
    }

    func testAutoApplyVolumeSafetyCap() {
        let initial = makeBaselineState()
        let backend = MockAudioQuickConfigBackend(
            devices: [builtInOut, usbDacOut, builtInMic],
            initialState: initial
        )
        let loudConfig = AudioQuickConfig(
            name: "Loud Desk",
            outputDeviceUID: usbDacOut.uid,
            outputDeviceName: usbDacOut.name,
            outputVolume: 0.95,
            outputMuted: false
        )

        let report = AudioQuickConfigApplier.apply(config: loudConfig, backend: backend, volumeCap: 0.65)
        XCTAssertEqual(report.status, .applied)
        XCTAssertEqual(backend.state.outputVolume, 0.65, accuracy: 0.001)
        XCTAssertEqual(report.appliedOutputVolume ?? 0, 0.65, accuracy: 0.001)
        XCTAssertEqual(report.volumeCappedFrom ?? 0, 0.95, accuracy: 0.001)
    }

    func testLegacyEQAndConfigCompatibilityDecoding() {
        // 1. Legacy custom EQ with eq_enabled = "false"
        let customEQ = AudioEQSnapshot.decodeLegacy(
            presetRaw: "custom",
            gainsJSON: "[2.5, 1.0, 0.0, -1.0, -2.0, 0.5, 1.5, 2.0, 3.0, 1.0]",
            enabledRaw: "false"
        )
        XCTAssertEqual(customEQ.preset, .custom)
        XCTAssertFalse(customEQ.enabled)
        XCTAssertEqual(customEQ.gains.count, 10)
        XCTAssertEqual(customEQ.gains[0], 2.5, accuracy: 0.001)
        XCTAssertEqual(customEQ.gains[4], -2.0, accuracy: 0.001)

        // 2. Legacy named preset with nil enabledRaw (defaults to true)
        let vocalEQ = AudioEQSnapshot.decodeLegacy(
            presetRaw: EQPreset.vocalClarity.rawValue,
            gainsJSON: nil,
            enabledRaw: nil
        )
        XCTAssertEqual(vocalEQ.preset, .vocalClarity)
        XCTAssertTrue(vocalEQ.enabled)
        XCTAssertEqual(vocalEQ.gains, EQPreset.vocalClarity.defaultGains)

        // 3. Unknown / corrupt legacy input falls back to flat safely
        let fallbackEQ = AudioEQSnapshot.decodeLegacy(
            presetRaw: "unknown_future_preset",
            gainsJSON: "not-json",
            enabledRaw: nil
        )
        XCTAssertEqual(fallbackEQ.preset, .flat)
        XCTAssertTrue(fallbackEQ.enabled)

        // 4. Minimal legacy JSON for QuickConfig list and AutoApplyConfig
        let decodedConfigs = AudioQuickConfig.decodeListCompatible(from: #"[{"name":"Minimal"}]"#)
        XCTAssertEqual(decodedConfigs.count, 1)
        XCTAssertEqual(decodedConfigs.first?.name, "Minimal")
        XCTAssertEqual(decodedConfigs.first?.eq.preset, .flat)

        let decodedAuto = AudioAutoApplyConfig.decodeCompatible(from: "{}")
        XCTAssertFalse(decodedAuto.enabled)
        XCTAssertEqual(decodedAuto.maxOutputVolumeCap, 0.70, accuracy: 0.001)
    }

    func testAudioLocalization10LanguageParity() {
        let englishKeys = Set(L10nAudioTables.table(for: .en).keys)
        XCTAssertFalse(englishKeys.isEmpty)

        for lang in ResolvedLanguage.allCases {
            let table = L10nAudioTables.table(for: lang)
            XCTAssertEqual(
                Set(table.keys),
                englishKeys,
                "Audio localization key mismatch for language: \(lang.rawValue)"
            )
            for (key, value) in table {
                XCTAssertFalse(
                    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "Empty value for key \(key) in \(lang.rawValue)"
                )
                XCTAssertEqual(L10n.t(key, lang: lang), value)
            }
        }
    }
}
