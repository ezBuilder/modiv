import Foundation
@testable import ModivBrokers
@testable import ModivCore
import XCTest

final class AudioRound72InputVolumeLockTests: XCTestCase {
    func testDefaultConfigIsDisabled() {
        let cfg = AudioInputVolumeLockConfig.default
        XCTAssertFalse(cfg.enabled)
        XCTAssertEqual(cfg.targetVolume, AudioInputVolumeLockConfig.defaultTargetVolume, accuracy: 0.0001)
        XCTAssertEqual(cfg.epsilon, AudioInputVolumeLockConfig.defaultEpsilon, accuracy: 0.0001)
        XCTAssertGreaterThan(cfg.cooldownSeconds, 0)
    }

    func testDecodeCompatibleFallsBackToDefaultOnInvalidJSON() {
        let decoded = AudioInputVolumeLockConfig.decodeCompatible(from: "{invalid")
        XCTAssertEqual(decoded, .default)
        XCTAssertFalse(decoded.enabled)
    }

    func testDisabledSkipsRestore() {
        let engine = AudioInputVolumeLockEngine()
        let cfg = AudioInputVolumeLockConfig(enabled: false, targetVolume: 0.70)
        let decision = engine.evaluate(
            config: cfg,
            deviceID: 10,
            currentVolume: 0.20,
            isMuted: false,
            supportsVolumeWrite: true
        )
        XCTAssertEqual(decision, .skip(.disabled))
    }

    func testNoDeviceAndUnsupportedDeviceSkipSafely() {
        let engine = AudioInputVolumeLockEngine()
        let cfg = AudioInputVolumeLockConfig(enabled: true, targetVolume: 0.70)

        XCTAssertEqual(
            engine.evaluate(
                config: cfg,
                deviceID: 0,
                currentVolume: 0.20,
                isMuted: false,
                supportsVolumeWrite: true
            ),
            .skip(.noInputDevice)
        )

        XCTAssertEqual(
            engine.evaluate(
                config: cfg,
                deviceID: 42,
                currentVolume: 0.20,
                isMuted: false,
                supportsVolumeWrite: false
            ),
            .skip(.volumeNotSupported)
        )
    }

    func testMutedInputDoesNotRestore() {
        let engine = AudioInputVolumeLockEngine()
        let cfg = AudioInputVolumeLockConfig(enabled: true, targetVolume: 0.80)
        let decision = engine.evaluate(
            config: cfg,
            deviceID: 11,
            currentVolume: 0.0,
            isMuted: true,
            supportsVolumeWrite: true
        )
        XCTAssertEqual(decision, .skip(.inputMuted))
    }

    func testWithinToleranceSkipsAndOutsideToleranceRestores() {
        let engine = AudioInputVolumeLockEngine()
        let cfg = AudioInputVolumeLockConfig(enabled: true, targetVolume: 0.75, epsilon: 0.02)

        XCTAssertEqual(
            engine.evaluate(
                config: cfg,
                deviceID: 12,
                currentVolume: 0.765,
                isMuted: false,
                supportsVolumeWrite: true
            ),
            .skip(.withinTolerance)
        )

        XCTAssertEqual(
            engine.evaluate(
                config: cfg,
                deviceID: 12,
                currentVolume: 0.40,
                isMuted: false,
                supportsVolumeWrite: true
            ),
            .restore(targetVolume: 0.75)
        )
    }

    func testSelfWriteCooldownPreventsFeedbackLoopAndExpires() {
        let engine = AudioInputVolumeLockEngine()
        let t0 = Date(timeIntervalSince1970: 1_000)
        let cfg = AudioInputVolumeLockConfig(enabled: true, targetVolume: 0.80, epsilon: 0.01, cooldownSeconds: 0.5)

        engine.recordSelfWrite(deviceID: 20, at: t0)

        XCTAssertEqual(
            engine.evaluate(
                config: cfg,
                deviceID: 20,
                currentVolume: 0.30,
                isMuted: false,
                supportsVolumeWrite: true,
                at: t0.addingTimeInterval(0.20)
            ),
            .skip(.selfWriteCooldown)
        )

        // Switching to a different input device should not be blocked by the previous device's cooldown.
        XCTAssertEqual(
            engine.evaluate(
                config: cfg,
                deviceID: 21,
                currentVolume: 0.30,
                isMuted: false,
                supportsVolumeWrite: true,
                at: t0.addingTimeInterval(0.20)
            ),
            .restore(targetVolume: 0.80)
        )

        XCTAssertEqual(
            engine.evaluate(
                config: cfg,
                deviceID: 20,
                currentVolume: 0.30,
                isMuted: false,
                supportsVolumeWrite: true,
                at: t0.addingTimeInterval(0.60)
            ),
            .restore(targetVolume: 0.80)
        )
    }

    func testInvalidVolumeSkipsAndConfigClampsOutOfRange() {
        let engine = AudioInputVolumeLockEngine()
        let cfg = AudioInputVolumeLockConfig(enabled: true, targetVolume: 1.5, epsilon: -0.5, cooldownSeconds: -1.0)
        XCTAssertEqual(cfg.targetVolume, 1.0, accuracy: 0.0001)
        XCTAssertEqual(cfg.epsilon, 0.0, accuracy: 0.0001)
        XCTAssertEqual(cfg.cooldownSeconds, 0.0, accuracy: 0.0001)

        XCTAssertEqual(
            engine.evaluate(
                config: cfg,
                deviceID: 30,
                currentVolume: .nan,
                isMuted: false,
                supportsVolumeWrite: true
            ),
            .skip(.invalidVolume)
        )
    }

    func testTenLanguageLocalizationKeysExistAndAreNonEmpty() {
        let keys = [
            "audio.input_lock.toggle_title",
            "audio.input_lock.toggle_subtitle",
            "audio.input_lock.paused_muted",
            "audio.input_lock.unsupported",
            "audio.input_lock.enabled_toast",
            "audio.input_lock.restored_toast"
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
