import CoreAudio
import Foundation
@testable import ModivBrokers
@testable import ModivCore
import XCTest

private final class FakeMultiOutputBackend: MultiOutputAudioBackend, @unchecked Sendable {
    var devices: [AudioDeviceInfo]
    var defaultOutputID: AudioDeviceID
    var nextAggregateID: AudioDeviceID = 9001
    var createdDescriptions: [[String: Any]] = []
    var createdIDs: [AudioDeviceID] = []
    var destroyedIDs: [AudioDeviceID] = []
    var setDefaultHistory: [AudioDeviceID] = []
    var failCreateError: Int32?
    var failSetDefaultForID: AudioDeviceID?

    init(devices: [AudioDeviceInfo], defaultOutputID: AudioDeviceID) {
        self.devices = devices
        self.defaultOutputID = defaultOutputID
    }

    func listOutputDevices() -> [AudioDeviceInfo] {
        devices.filter { $0.isOutput }
    }

    func currentDefaultOutputDevice() -> AudioDeviceInfo? {
        devices.first { $0.id == defaultOutputID }
    }

    func setDefaultOutputDevice(id: AudioDeviceID) -> Bool {
        if failSetDefaultForID == id { return false }
        defaultOutputID = id
        setDefaultHistory.append(id)
        return true
    }

    func createAggregateDevice(description: [String: Any]) -> Result<AudioDeviceID, MultiOutputError> {
        if let err = failCreateError { return .failure(.aggregateCreationFailed(err)) }
        let id = nextAggregateID
        nextAggregateID += 1
        createdDescriptions.append(description)
        createdIDs.append(id)
        let uid = description[kAudioAggregateDeviceUIDKey] as? String ?? "agg.\(id)"
        let name = description[kAudioAggregateDeviceNameKey] as? String ?? "Multi-Output"
        devices.append(AudioDeviceInfo(
            id: id,
            name: name,
            uid: uid,
            isOutput: true,
            isInput: false,
            isBluetooth: false,
            isBuiltIn: false,
            isDefaultOutput: false,
            isDefaultInput: false
        ))
        return .success(id)
    }

    func destroyAggregateDevice(id: AudioDeviceID) -> Bool {
        destroyedIDs.append(id)
        devices.removeAll { $0.id == id }
        return true
    }
}

final class AudioRound61MultiOutputTests: XCTestCase {
    private func makeDevices() -> [AudioDeviceInfo] {
        [
            AudioDeviceInfo(
                id: 1, name: "Built-in Speakers", uid: "uid.speakers",
                isOutput: true, isInput: false, isBluetooth: false, isBuiltIn: true,
                isDefaultOutput: true, isDefaultInput: false
            ),
            AudioDeviceInfo(
                id: 2, name: "USB DAC", uid: "uid.dac",
                isOutput: true, isInput: false, isBluetooth: false, isBuiltIn: false,
                isDefaultOutput: false, isDefaultInput: false
            ),
            AudioDeviceInfo(
                id: 3, name: "AirPods Pro", uid: "uid.airpods",
                isOutput: true, isInput: false, isBluetooth: true, isBuiltIn: false,
                isDefaultOutput: false, isDefaultInput: false
            )
        ]
    }

    func testAggregateDescriptionUsesStackedMultiOutputAndDriftCompensation() {
        let desc = AudioMultiOutputManager.buildAggregateDescription(
            name: "Desk Pair",
            uid: AudioMultiOutputManager.aggregateUIDPrefix + "test1",
            orderedMemberUIDs: ["uid.speakers", "uid.dac"]
        )
        XCTAssertEqual(desc[kAudioAggregateDeviceIsStackedKey] as? Int, 1)
        XCTAssertEqual(desc[kAudioAggregateDeviceIsPrivateKey] as? Bool, false)
        XCTAssertEqual(desc[kAudioAggregateDeviceMainSubDeviceKey] as? String, "uid.speakers")

        let subs = desc[kAudioAggregateDeviceSubDeviceListKey] as? [[String: Any]]
        XCTAssertEqual(subs?.count, 2)
        XCTAssertEqual(subs?[0][kAudioSubDeviceUIDKey] as? String, "uid.speakers")
        XCTAssertEqual(subs?[0][kAudioSubDeviceDriftCompensationKey] as? Int, 0)
        XCTAssertEqual(subs?[1][kAudioSubDeviceUIDKey] as? String, "uid.dac")
        XCTAssertEqual(subs?[1][kAudioSubDeviceDriftCompensationKey] as? Int, 1)
    }

    func testRejectsFewerThanTwoDevicesAndNesting() {
        let backend = FakeMultiOutputBackend(devices: makeDevices(), defaultOutputID: 1)
        let manager = AudioMultiOutputManager(backend: backend)

        XCTAssertEqual(
            manager.activateGroup(deviceUIDs: ["uid.speakers"], registerDeviceObserver: false),
            .failure(.requiresTwoDevices)
        )
        XCTAssertEqual(
            manager.activateGroup(deviceUIDs: ["uid.speakers", "uid.speakers"], registerDeviceObserver: false),
            .failure(.requiresTwoDevices)
        )
        XCTAssertEqual(
            manager.activateGroup(
                deviceUIDs: ["uid.speakers", AudioMultiOutputManager.aggregateUIDPrefix + "nested"],
                registerDeviceObserver: false
            ),
            .failure(.containsAggregateDevice)
        )
        XCTAssertTrue(backend.createdIDs.isEmpty)
    }

    func testActivateAndDeactivateRestoresOriginalAndDestroysAggregate() throws {
        let backend = FakeMultiOutputBackend(devices: makeDevices(), defaultOutputID: 1)
        let manager = AudioMultiOutputManager(backend: backend)

        let session = try manager.activateGroup(
            deviceUIDs: ["uid.speakers", "uid.dac"],
            registerDeviceObserver: false
        ).get()

        XCTAssertEqual(backend.defaultOutputID, session.aggregateDeviceID)
        XCTAssertEqual(session.previousDefaultOutputUID, "uid.speakers")

        let restored = manager.deactivate(reason: .manual)
        XCTAssertEqual(restored, "Built-in Speakers")
        XCTAssertEqual(backend.defaultOutputID, 1)
        XCTAssertEqual(backend.destroyedIDs, [session.aggregateDeviceID])
        XCTAssertNil(manager.currentSession)
    }

    func testDeviceDisconnectRestoresFallbackAndCleansUpAggregate() throws {
        let backend = FakeMultiOutputBackend(devices: makeDevices(), defaultOutputID: 2)
        let manager = AudioMultiOutputManager(backend: backend)

        var receivedReason: MultiOutputDeactivationReason?
        manager.setDeactivationHandler { reason, _ in
            receivedReason = reason
        }

        let session = try manager.activateGroup(
            deviceUIDs: ["uid.dac", "uid.airpods"],
            registerDeviceObserver: false
        ).get()

        // Unplug original default output (USB DAC)
        backend.devices.removeAll { $0.uid == "uid.dac" }
        let triggered = manager.handleDeviceListChanged()

        XCTAssertTrue(triggered)
        XCTAssertEqual(receivedReason, .deviceDisconnected(missingUIDs: ["uid.dac"]))
        XCTAssertEqual(backend.defaultOutputID, 3)
        XCTAssertEqual(backend.destroyedIDs, [session.aggregateDeviceID])
        XCTAssertNil(manager.currentSession)
    }

    func testTeardownRestoresOriginalAndLeavesNoAggregateDevices() throws {
        let backend = FakeMultiOutputBackend(devices: makeDevices(), defaultOutputID: 1)
        let manager = AudioMultiOutputManager(backend: backend)

        let session = try manager.activateGroup(
            deviceUIDs: ["uid.speakers", "uid.airpods"],
            registerDeviceObserver: false
        ).get()

        manager.teardown()
        XCTAssertEqual(backend.defaultOutputID, 1)
        XCTAssertEqual(backend.destroyedIDs, [session.aggregateDeviceID])
        XCTAssertTrue(backend.devices.filter { $0.uid.hasPrefix(AudioMultiOutputManager.aggregateUIDPrefix) }.isEmpty)
    }

    func testSwitchFailureRollsBackAndDestroysAggregate() {
        let backend = FakeMultiOutputBackend(devices: makeDevices(), defaultOutputID: 1)
        backend.failSetDefaultForID = 9001
        let manager = AudioMultiOutputManager(backend: backend)

        let result = manager.activateGroup(
            deviceUIDs: ["uid.speakers", "uid.dac"],
            registerDeviceObserver: false
        )
        XCTAssertEqual(result, .failure(.defaultSwitchFailed))
        XCTAssertEqual(backend.destroyedIDs, [9001])
        XCTAssertEqual(backend.defaultOutputID, 1)
        XCTAssertNil(manager.currentSession)
    }

    func testTenLanguageLocalizationKeysExistAndAreNonEmpty() {
        let keys = [
            "audio.multi_output.title",
            "audio.multi_output.subtitle",
            "audio.multi_output.active_badge",
            "audio.multi_output.inactive_badge",
            "audio.multi_output.create_activate",
            "audio.multi_output.deactivate",
            "audio.multi_output.need_two",
            "audio.multi_output.device_unplugged_toast",
            "audio.multi_output.activated_toast",
            "audio.multi_output.deactivated_toast",
            "audio.multi_output.failed_toast",
            "audio.multi_output.master_clock"
        ]
        for lang in ResolvedLanguage.allCases {
            let table = L10nAudioTables.table(for: lang)
            for key in keys {
                let value = table[key] ?? ""
                XCTAssertFalse(value.isEmpty, "Missing \(key) for \(lang)")
            }
        }
    }
}
