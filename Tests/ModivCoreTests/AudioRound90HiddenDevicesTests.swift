import Foundation
@testable import ModivBrokers
@testable import ModivCore
import XCTest

final class AudioRound90HiddenDevicesTests: XCTestCase {
    private func makeDevice(
        id: UInt32,
        name: String,
        uid: String,
        isOutput: Bool = true,
        isInput: Bool = false,
        isBluetooth: Bool = false,
        isBuiltIn: Bool = false,
        isDefaultOutput: Bool = false,
        isDefaultInput: Bool = false
    ) -> AudioDeviceInfo {
        AudioDeviceInfo(
            id: id,
            name: name,
            uid: uid,
            isOutput: isOutput,
            isInput: isInput,
            isBluetooth: isBluetooth,
            isBuiltIn: isBuiltIn,
            isDefaultOutput: isDefaultOutput,
            isDefaultInput: isDefaultInput
        )
    }

    func testDefaultConfigIsEmptyAndDecodeCompatibleHandlesInvalidAndPartialJSON() {
        XCTAssertTrue(AudioHiddenDevicesConfig.empty.isEmpty)
        XCTAssertEqual(AudioHiddenDevicesConfig.empty.totalHiddenCount, 0)

        XCTAssertEqual(AudioHiddenDevicesConfig.decodeCompatible(from: nil), .empty)
        XCTAssertEqual(AudioHiddenDevicesConfig.decodeCompatible(from: ""), .empty)
        XCTAssertEqual(AudioHiddenDevicesConfig.decodeCompatible(from: "{bad json"), .empty)

        let partial = AudioHiddenDevicesConfig.decodeCompatible(from: #"{"hiddenOutputUIDs":[" hdmi-1 ","", "hdmi-1"]}"#)
        XCTAssertEqual(partial.hiddenOutputUIDs, ["hdmi-1"])
        XCTAssertEqual(partial.hiddenInputUIDs, [])
    }

    func testNormalizationTrimsDeduplicatesAndSorts() {
        let cfg = AudioHiddenDevicesConfig(
            hiddenOutputUIDs: [" out-b ", "", "   ", "out-a", "out-b"],
            hiddenInputUIDs: ["in-z", "in-a", " in-z "]
        )
        XCTAssertEqual(cfg.hiddenOutputUIDs, ["out-a", "out-b"])
        XCTAssertEqual(cfg.hiddenInputUIDs, ["in-a", "in-z"])
        XCTAssertEqual(cfg.totalHiddenCount, 4)

        let json = cfg.encodedJSONString()
        XCTAssertNotNil(json)
        XCTAssertEqual(AudioHiddenDevicesConfig.decodeCompatible(from: json), cfg)
    }

    func testVisibleDevicesHidesOnlyMatchingDirectionAndNeverHidesActiveDevice() {
        let speakers = makeDevice(id: 1, name: "Built-in Speakers", uid: "spk", isOutput: true, isBuiltIn: true, isDefaultOutput: true)
        let hdmi = makeDevice(id: 2, name: "Display HDMI", uid: "hdmi", isOutput: true)
        let usbOut = makeDevice(id: 3, name: "USB DAC", uid: "shared-uid", isOutput: true, isInput: true, isDefaultInput: false)
        let builtInMic = makeDevice(id: 4, name: "MacBook Mic", uid: "mic", isOutput: false, isInput: true, isBuiltIn: true, isDefaultInput: true)

        let all = [speakers, hdmi, usbOut, builtInMic]
        let cfg = AudioHiddenDevicesConfig(
            hiddenOutputUIDs: ["spk", "hdmi"],
            hiddenInputUIDs: ["mic", "shared-uid"]
        )

        // Active output ("spk") remains visible despite being saved in hiddenOutputUIDs.
        let visibleOutputs = AudioHiddenDevicesFilter.visibleDevices(from: all, config: cfg, isInput: false)
        XCTAssertEqual(visibleOutputs.map(\.uid), ["spk", "shared-uid"])

        // Active input ("mic") remains visible despite being saved in hiddenInputUIDs.
        let visibleInputs = AudioHiddenDevicesFilter.visibleDevices(from: all, config: cfg, isInput: true)
        XCTAssertEqual(visibleInputs.map(\.uid), ["mic"])
    }

    func testToggleBlocksActiveDeviceAndAllowsUnhiding() {
        let activeOut = makeDevice(id: 1, name: "Speakers", uid: "spk", isOutput: true, isDefaultOutput: true)
        let idleOut = makeDevice(id: 2, name: "HDMI", uid: "hdmi", isOutput: true)
        let activeIn = makeDevice(id: 3, name: "Mic", uid: "mic", isOutput: false, isInput: true, isDefaultInput: true)

        var cfg = AudioHiddenDevicesConfig.empty

        XCTAssertFalse(AudioHiddenDevicesFilter.canHide(device: activeOut, isInput: false))
        XCTAssertFalse(AudioHiddenDevicesFilter.canHide(device: activeIn, isInput: true))
        XCTAssertTrue(AudioHiddenDevicesFilter.canHide(device: idleOut, isInput: false))

        XCTAssertEqual(AudioHiddenDevicesFilter.toggle(device: activeOut, isInput: false, config: &cfg), .blockedCurrentDevice)
        XCTAssertEqual(AudioHiddenDevicesFilter.toggle(device: activeIn, isInput: true, config: &cfg), .blockedCurrentDevice)
        XCTAssertTrue(cfg.isEmpty)

        XCTAssertEqual(AudioHiddenDevicesFilter.toggle(device: idleOut, isInput: false, config: &cfg), .hidden)
        XCTAssertTrue(cfg.isHidden(uid: "hdmi", isInput: false))

        XCTAssertEqual(AudioHiddenDevicesFilter.toggle(device: idleOut, isInput: false, config: &cfg), .shown)
        XCTAssertFalse(cfg.isHidden(uid: "hdmi", isInput: false))

        // If a hidden device later becomes active, users can still unhide it.
        var becameActiveCfg = AudioHiddenDevicesConfig(hiddenOutputUIDs: ["spk"])
        XCTAssertEqual(AudioHiddenDevicesFilter.toggle(device: activeOut, isInput: false, config: &becameActiveCfg), .shown)
        XCTAssertFalse(becameActiveCfg.isHidden(uid: "spk", isInput: false))
    }

    func testToggleRejectsEmptyUID() {
        let blank = makeDevice(id: 9, name: "Blank", uid: "   ", isOutput: true)
        var cfg = AudioHiddenDevicesConfig.empty
        XCTAssertEqual(AudioHiddenDevicesFilter.toggle(device: blank, isInput: false, config: &cfg), .invalidUID)
        XCTAssertTrue(cfg.isEmpty)
    }

    func testHiddenConnectedAndDisconnectedUIDsAndUnhideAll() {
        let activeOut = makeDevice(id: 1, name: "Speakers", uid: "spk", isOutput: true, isDefaultOutput: true)
        let hdmi = makeDevice(id: 2, name: "HDMI", uid: "hdmi", isOutput: true)
        let all = [activeOut, hdmi]

        var cfg = AudioHiddenDevicesConfig(
            hiddenOutputUIDs: ["spk", "hdmi", "offline-dock"],
            hiddenInputUIDs: ["offline-mic"]
        )

        XCTAssertEqual(AudioHiddenDevicesFilter.hiddenConnectedDevices(from: all, config: cfg, isInput: false).map(\.uid), ["hdmi"])
        XCTAssertEqual(AudioHiddenDevicesFilter.disconnectedHiddenUIDs(from: all, config: cfg, isInput: false), ["offline-dock"])
        XCTAssertEqual(AudioHiddenDevicesFilter.disconnectedHiddenUIDs(from: all, config: cfg, isInput: true), ["offline-mic"])

        XCTAssertTrue(AudioHiddenDevicesFilter.unhide(uid: "offline-dock", isInput: false, config: &cfg))
        XCTAssertFalse(AudioHiddenDevicesFilter.unhide(uid: "offline-dock", isInput: false, config: &cfg))
        XCTAssertEqual(AudioHiddenDevicesFilter.disconnectedHiddenUIDs(from: all, config: cfg, isInput: false), [])

        AudioHiddenDevicesFilter.unhideAll(config: &cfg)
        XCTAssertTrue(cfg.isEmpty)
    }

    func testTenLanguageLocalizationKeysExistAndHaveNoEmoji() {
        let keys = [
            "audio.hidden.title",
            "audio.hidden.subtitle",
            "audio.hidden.count_badge",
            "audio.hidden.none_badge",
            "audio.hidden.outputs",
            "audio.hidden.inputs",
            "audio.hidden.hide",
            "audio.hidden.show",
            "audio.hidden.show_all",
            "audio.hidden.in_use",
            "audio.hidden.hidden_badge",
            "audio.hidden.disconnected",
            "audio.hidden.blocked_in_use_toast"
        ]
        for lang in ResolvedLanguage.allCases {
            let table = L10nAudioTables.table(for: lang)
            for key in keys {
                let value = table[key] ?? ""
                XCTAssertFalse(value.isEmpty, "Missing \(key) for \(lang)")
                XCTAssertFalse(value.unicodeScalars.contains { $0.properties.isEmojiPresentation }, "Emoji not allowed in \(key) for \(lang)")
            }
        }
    }
}
