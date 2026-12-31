import Foundation
import XCTest
@testable import ModivBrokers

private final class FakeAudioCoordinatorBackend: AudioQuickConfigBackend, @unchecked Sendable {
    var devices: [AudioDeviceInfo]
    var defaultOutputID: UInt32
    var defaultInputID: UInt32
    var outputVolume: Float
    var outputMuted: Bool
    var inputVolume: Float
    var inputMuted: Bool
    var appMixRules: [AppMixRule]
    var eq: AudioEQSnapshot

    private(set) var appliedOutputVolumes: [Float] = []
    private(set) var setDefaultOutputCalls: [UInt32] = []

    init(
        devices: [AudioDeviceInfo],
        defaultOutputID: UInt32 = 101,
        defaultInputID: UInt32 = 201,
        outputVolume: Float = 0.40,
        outputMuted: Bool = false,
        inputVolume: Float = 0.70,
        inputMuted: Bool = false,
        appMixRules: [AppMixRule] = [],
        eq: AudioEQSnapshot = AudioEQSnapshot(preset: .flat, gains: EQPreset.flat.defaultGains, enabled: true)
    ) {
        self.devices = devices
        self.defaultOutputID = defaultOutputID
        self.defaultInputID = defaultInputID
        self.outputVolume = outputVolume
        self.outputMuted = outputMuted
        self.inputVolume = inputVolume
        self.inputMuted = inputMuted
        self.appMixRules = appMixRules
        self.eq = eq
    }

    func listDevices() -> [AudioDeviceInfo] { devices }

    func captureState() -> AudioSystemState {
        let outDev = devices.first(where: { $0.id == defaultOutputID })
        let inDev = devices.first(where: { $0.id == defaultInputID })
        return AudioSystemState(
            outputDeviceUID: outDev?.uid,
            outputDeviceName: outDev?.name,
            outputVolume: outputVolume,
            outputMuted: outputMuted,
            inputDeviceUID: inDev?.uid,
            inputDeviceName: inDev?.name,
            inputVolume: inputVolume,
            inputMuted: inputMuted,
            appMixRules: appMixRules,
            eq: eq
        )
    }

    func setDefaultOutputDevice(id: UInt32) -> Bool {
        defaultOutputID = id
        setDefaultOutputCalls.append(id)
        return true
    }

    func setDefaultInputDevice(id: UInt32) -> Bool {
        defaultInputID = id
        return true
    }

    func setOutputVolume(_ volume: Float) -> Bool {
        outputVolume = volume
        appliedOutputVolumes.append(volume)
        return true
    }

    func setOutputMuted(_ muted: Bool) -> Bool {
        outputMuted = muted
        return true
    }

    func setInputVolume(_ volume: Float) -> Bool {
        inputVolume = volume
        return true
    }

    func setInputMuted(_ muted: Bool) -> Bool {
        inputMuted = muted
        return true
    }

    func applyAppMixRules(_ rules: [AppMixRule]) -> Bool {
        appMixRules = rules
        return true
    }

    func applyEQ(_ eq: AudioEQSnapshot) -> Bool {
        self.eq = eq
        return true
    }
}

@MainActor
private final class FakeDelayScheduler {
    struct ScheduledItem {
        let id: UUID
        let fireAt: Date
        var cancelled: Bool = false
        let action: @MainActor () -> Void
    }

    var now: Date
    private(set) var items: [ScheduledItem] = []

    init(start: Date) {
        self.now = start
    }

    func schedule(delay: TimeInterval, action: @escaping @MainActor () -> Void) -> () -> Void {
        let id = UUID()
        items.append(ScheduledItem(id: id, fireAt: now.addingTimeInterval(delay), action: action))
        return { [weak self] in
            if let idx = self?.items.firstIndex(where: { $0.id == id }) {
                self?.items[idx].cancelled = true
            }
        }
    }

    func advance(by seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
        while let idx = items.firstIndex(where: { !$0.cancelled && $0.fireAt <= now }) {
            let item = items.remove(at: idx)
            item.action()
        }
    }
}

@MainActor
final class AudioRound12Tests: XCTestCase {
    private let builtInOut = AudioDeviceInfo(
        id: 101, name: "Built-in Speakers", uid: "uid-builtin-out",
        isOutput: true, isInput: false, isBluetooth: false, isBuiltIn: true,
        isDefaultOutput: true, isDefaultInput: false
    )
    private let usbDacOut = AudioDeviceInfo(
        id: 102, name: "Desk USB DAC", uid: "uid-usb-dac",
        isOutput: true, isInput: false, isBluetooth: false, isBuiltIn: false,
        isDefaultOutput: false, isDefaultInput: false
    )
    private let builtInMic = AudioDeviceInfo(
        id: 201, name: "Built-in Mic", uid: "uid-builtin-mic",
        isOutput: false, isInput: true, isBluetooth: false, isBuiltIn: true,
        isDefaultOutput: false, isDefaultInput: true
    )

    private func makeConfig(volume: Float = 0.85) -> AudioQuickConfig {
        AudioQuickConfig(
            name: "Desk DAC Studio",
            outputDeviceUID: usbDacOut.uid,
            outputDeviceName: usbDacOut.name,
            outputVolume: volume,
            outputMuted: false,
            inputDeviceUID: builtInMic.uid,
            inputDeviceName: builtInMic.name,
            inputVolume: 0.75,
            inputMuted: false,
            appMixRules: [],
            eq: AudioEQSnapshot(preset: .studioReference, gains: EQPreset.studioReference.defaultGains, enabled: true)
        )
    }

    func testHeadlessActivateAppliesOnceOnDeviceConnectWithoutOpeningView() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let scheduler = FakeDelayScheduler(start: start)
        let backend = FakeAudioCoordinatorBackend(devices: [builtInOut, builtInMic])
        var registeredListener: (@Sendable () -> Void)?

        let coordinator = AudioAutoApplyCoordinator(
            backendFactory: { backend },
            now: { scheduler.now },
            scheduleDelayed: { delay, action in scheduler.schedule(delay: delay, action: action) },
            registerDeviceListener: { handler in registeredListener = handler }
        )

        let cfg = makeConfig(volume: 0.60)
        let autoCfg = AudioAutoApplyConfig(
            enabled: true,
            debounceSeconds: 2.0,
            manualOverrideGraceSeconds: 30.0,
            maxOutputVolumeCap: 0.70,
            rules: [AudioAutoApplyRule(triggerDeviceUID: usbDacOut.uid, triggerDeviceName: usbDacOut.name, configID: cfg.id, enabled: true)]
        )

        var appliedReports: [AudioQuickConfigApplyReport] = []
        coordinator.activate(
            quickConfigs: [cfg],
            autoApplyConfig: autoCfg,
            onApplied: { appliedReports.append($0) }
        )
        XCTAssertNotNil(registeredListener)

        // Plug in USB DAC without opening AudioStudioView
        backend.devices = [builtInOut, builtInMic, usbDacOut]
        coordinator.handleDeviceListChanged()

        XCTAssertEqual(coordinator.applyCount, 0)
        XCTAssertTrue(coordinator.hasPendingAutoApply)

        scheduler.advance(by: 1.9)
        XCTAssertEqual(coordinator.applyCount, 0)

        scheduler.advance(by: 0.2)
        XCTAssertEqual(coordinator.applyCount, 1)
        XCTAssertEqual(appliedReports.count, 1)
        XCTAssertEqual(backend.defaultOutputID, usbDacOut.id)
        XCTAssertEqual(backend.outputVolume, 0.60, accuracy: 0.001)
    }

    func testDisabledAutoApplyNeverAppliesAndDoesNotRegisterListener() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let scheduler = FakeDelayScheduler(start: start)
        let backend = FakeAudioCoordinatorBackend(devices: [builtInOut, builtInMic])
        var listenerCount = 0
        var hasListener = false

        let coordinator = AudioAutoApplyCoordinator(
            backendFactory: { backend },
            now: { scheduler.now },
            scheduleDelayed: { delay, action in scheduler.schedule(delay: delay, action: action) },
            registerDeviceListener: { handler in
                if handler != nil { listenerCount += 1 }
                hasListener = (handler != nil)
            }
        )

        let cfg = makeConfig()
        let autoCfg = AudioAutoApplyConfig(
            enabled: false,
            debounceSeconds: 1.0,
            manualOverrideGraceSeconds: 30.0,
            maxOutputVolumeCap: 0.70,
            rules: [AudioAutoApplyRule(triggerDeviceUID: usbDacOut.uid, triggerDeviceName: usbDacOut.name, configID: cfg.id, enabled: true)]
        )

        coordinator.activate(quickConfigs: [cfg], autoApplyConfig: autoCfg)
        XCTAssertFalse(hasListener)
        XCTAssertEqual(listenerCount, 0)

        backend.devices = [builtInOut, builtInMic, usbDacOut]
        coordinator.handleDeviceListChanged()
        scheduler.advance(by: 5.0)

        XCTAssertEqual(coordinator.applyCount, 0)
        XCTAssertEqual(backend.defaultOutputID, builtInOut.id)
    }

    func testSuspendCancelsPendingApplyAndPreventsFutureApplies() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let scheduler = FakeDelayScheduler(start: start)
        let backend = FakeAudioCoordinatorBackend(devices: [builtInOut, builtInMic])
        var hasListener = false

        let coordinator = AudioAutoApplyCoordinator(
            backendFactory: { backend },
            now: { scheduler.now },
            scheduleDelayed: { delay, action in scheduler.schedule(delay: delay, action: action) },
            registerDeviceListener: { handler in hasListener = (handler != nil) }
        )

        let cfg = makeConfig()
        let autoCfg = AudioAutoApplyConfig(
            enabled: true,
            debounceSeconds: 2.0,
            manualOverrideGraceSeconds: 30.0,
            maxOutputVolumeCap: 0.70,
            rules: [AudioAutoApplyRule(triggerDeviceUID: usbDacOut.uid, triggerDeviceName: usbDacOut.name, configID: cfg.id, enabled: true)]
        )

        coordinator.activate(quickConfigs: [cfg], autoApplyConfig: autoCfg)
        XCTAssertTrue(hasListener)

        backend.devices = [builtInOut, builtInMic, usbDacOut]
        coordinator.handleDeviceListChanged()
        XCTAssertTrue(coordinator.hasPendingAutoApply)

        // Suspend before debounce settles -> pending work cancelled and listener removed
        coordinator.suspend()
        XCTAssertFalse(hasListener)
        XCTAssertFalse(coordinator.hasPendingAutoApply)

        scheduler.advance(by: 5.0)
        XCTAssertEqual(coordinator.applyCount, 0)
        XCTAssertEqual(backend.defaultOutputID, builtInOut.id)

        // Further device events after suspend do nothing
        coordinator.handleDeviceListChanged()
        scheduler.advance(by: 5.0)
        XCTAssertEqual(coordinator.applyCount, 0)
    }

    func testClosingAndReopeningViewDuringPendingDebounceStillAppliesExactlyOnceWithoutOverwritingListener() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let scheduler = FakeDelayScheduler(start: start)
        let backend = FakeAudioCoordinatorBackend(devices: [builtInOut, builtInMic])

        // Simulate named observer registry like AudioBroker.setDeviceListObserver(id:handler:)
        var observers: [String: @Sendable () -> Void] = [:]
        let coordinator = AudioAutoApplyCoordinator(
            backendFactory: { backend },
            now: { scheduler.now },
            scheduleDelayed: { delay, action in scheduler.schedule(delay: delay, action: action) },
            registerDeviceListener: { handler in
                if let handler {
                    observers[AudioAutoApplyCoordinator.observerID] = handler
                } else {
                    observers.removeValue(forKey: AudioAutoApplyCoordinator.observerID)
                }
            }
        )

        let cfg = makeConfig(volume: 0.55)
        let autoCfg = AudioAutoApplyConfig(
            enabled: true,
            debounceSeconds: 2.0,
            manualOverrideGraceSeconds: 30.0,
            maxOutputVolumeCap: 0.70,
            rules: [AudioAutoApplyRule(triggerDeviceUID: usbDacOut.uid, triggerDeviceName: usbDacOut.name, configID: cfg.id, enabled: true)]
        )

        coordinator.activate(quickConfigs: [cfg], autoApplyConfig: autoCfg)
        XCTAssertNotNil(observers[AudioAutoApplyCoordinator.observerID])

        // Simulate view opening (registers its own separate observer, does NOT re-activate coordinator)
        observers["audio.view.refresh"] = {}
        XCTAssertEqual(observers.count, 2)

        // Device plugs in while view is open
        backend.devices = [builtInOut, builtInMic, usbDacOut]
        coordinator.handleDeviceListChanged()
        XCTAssertTrue(coordinator.hasPendingAutoApply)

        // View closes while debounce is pending (removes only its own observer, does NOT cancel coordinator pending work)
        observers.removeValue(forKey: "audio.view.refresh")
        XCTAssertNotNil(observers[AudioAutoApplyCoordinator.observerID])
        XCTAssertTrue(coordinator.hasPendingAutoApply)

        // View reopens before debounce settles
        observers["audio.view.refresh"] = {}
        XCTAssertTrue(coordinator.hasPendingAutoApply)

        // Debounce finishes -> applies exactly once
        scheduler.advance(by: 2.1)
        XCTAssertEqual(coordinator.applyCount, 1)
        XCTAssertEqual(backend.setDefaultOutputCalls, [usbDacOut.id])
    }

    func testManualOverrideGraceAndVolumeSafetyCapPreservedInCoordinator() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let scheduler = FakeDelayScheduler(start: start)
        let backend = FakeAudioCoordinatorBackend(devices: [builtInOut, builtInMic])

        let coordinator = AudioAutoApplyCoordinator(
            backendFactory: { backend },
            now: { scheduler.now },
            scheduleDelayed: { delay, action in scheduler.schedule(delay: delay, action: action) },
            registerDeviceListener: { _ in }
        )

        // Config asks for 92% volume, safety cap is 65%
        let cfg = makeConfig(volume: 0.92)
        let autoCfg = AudioAutoApplyConfig(
            enabled: true,
            debounceSeconds: 1.0,
            manualOverrideGraceSeconds: 30.0,
            maxOutputVolumeCap: 0.65,
            rules: [AudioAutoApplyRule(triggerDeviceUID: usbDacOut.uid, triggerDeviceName: usbDacOut.name, configID: cfg.id, enabled: true)]
        )

        coordinator.activate(quickConfigs: [cfg], autoApplyConfig: autoCfg)

        // 1. User makes a manual change -> device connects within grace window -> suppressed
        coordinator.recordManualChange()
        scheduler.advance(by: 5.0)
        backend.devices = [builtInOut, builtInMic, usbDacOut]
        coordinator.handleDeviceListChanged()
        scheduler.advance(by: 2.0)
        XCTAssertEqual(coordinator.applyCount, 0)

        // 2. Device disconnects and reconnects after grace window expires -> applies with 65% volume cap
        backend.devices = [builtInOut, builtInMic]
        coordinator.handleDeviceListChanged()

        scheduler.advance(by: 30.0)
        backend.devices = [builtInOut, builtInMic, usbDacOut]
        coordinator.handleDeviceListChanged()
        scheduler.advance(by: 1.1)

        XCTAssertEqual(coordinator.applyCount, 1)
        XCTAssertEqual(backend.outputVolume, 0.65, accuracy: 0.001)
        XCTAssertEqual(coordinator.lastApplyReport?.appliedOutputVolume ?? 0, 0.65, accuracy: 0.001)
        XCTAssertEqual(coordinator.lastApplyReport?.volumeCappedFrom ?? 0, 0.92, accuracy: 0.001)
    }
}
