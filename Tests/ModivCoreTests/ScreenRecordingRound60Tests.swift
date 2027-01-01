import CoreGraphics
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class ScreenRecordingRound60Tests: XCTestCase {
    func testConfigDefaultsAudioOffAndClampsFPS() {
        let cfg = ScreenRecordingConfig()
        XCTAssertFalse(cfg.includeSystemAudio)
        XCTAssertFalse(cfg.includeMicrophone)
        XCTAssertFalse(cfg.hasAudio)
        XCTAssertEqual(cfg.frameRate, 30)
        XCTAssertEqual(ScreenRecordingConfig(frameRate: 1).frameRate, ScreenRecordingConfig.minFrameRate)
        XCTAssertEqual(ScreenRecordingConfig(frameRate: 240).frameRate, ScreenRecordingConfig.maxFrameRate)
        XCTAssertTrue(ScreenRecordingConfig(includeMicrophone: true).hasAudio)
    }

    func testPermissionPolicy() {
        XCTAssertEqual(ScreenRecordingPermissionPolicy.evaluate(screenRecording: .denied, microphone: .granted, wantsMicrophone: false), .screenRecordingPermissionDenied)
        XCTAssertEqual(ScreenRecordingPermissionPolicy.evaluate(screenRecording: .notDetermined, microphone: .notDetermined, wantsMicrophone: false), .screenRecordingPermissionDenied)
        XCTAssertNil(ScreenRecordingPermissionPolicy.evaluate(screenRecording: .granted, microphone: .denied, wantsMicrophone: false))
        XCTAssertEqual(ScreenRecordingPermissionPolicy.evaluate(screenRecording: .granted, microphone: .denied, wantsMicrophone: true), .microphonePermissionDenied)
        XCTAssertEqual(ScreenRecordingPermissionPolicy.evaluate(screenRecording: .granted, microphone: .notDetermined, wantsMicrophone: true), .microphonePermissionDenied)
        XCTAssertNil(ScreenRecordingPermissionPolicy.evaluate(screenRecording: .granted, microphone: .granted, wantsMicrophone: true))
    }

    func testStateMachineTransitions() {
        var sm = ScreenRecordingStateMachine()
        XCTAssertEqual(sm.phase, .idle)
        XCTAssertTrue(sm.beginSelection())
        XCTAssertFalse(sm.beginSelection())
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertTrue(sm.startRecording(at: start))
        XCTAssertFalse(sm.startRecording(at: start))
        XCTAssertTrue(sm.beginFinalizing())
        XCTAssertTrue(sm.complete(outputURL: URL(fileURLWithPath: "/tmp/a.mp4"), durationSeconds: 9, byteSize: 512))
        XCTAssertFalse(sm.phase.isActive)
        sm.fail(.streamFailed("err"))
        XCTAssertEqual(sm.phase, .failed(.streamFailed("err")))
        sm.cancel()
        XCTAssertEqual(sm.phase, .idle)
    }

    func testElapsedFormatAndEvenDimensions() {
        XCTAssertEqual(ScreenRecordingFilePolicy.formatElapsed(-1), "00:00")
        XCTAssertEqual(ScreenRecordingFilePolicy.formatElapsed(65.9), "01:05")
        XCTAssertEqual(ScreenRecordingFilePolicy.formatElapsed(3661), "01:01:01")
        XCTAssertEqual(ScreenRecordingFilePolicy.evenDimension(1921), 1920)
        XCTAssertEqual(ScreenRecordingFilePolicy.evenDimension(1080), 1080)
        XCTAssertEqual(ScreenRecordingFilePolicy.evenDimension(4), ScreenRecordingFilePolicy.minVideoDimension)
    }

    func testFilePairAndAtomicCommitCleanup() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("modiv-rec-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let p1 = ScreenRecordingFilePolicy.makeFilePair(in: dir, now: now)
        XCTAssertEqual(p1.tempURL.deletingLastPathComponent(), p1.finalURL.deletingLastPathComponent())
        try Data(repeating: 0xAA, count: 64).write(to: p1.tempURL)
        guard case .success(let bytes) = ScreenRecordingFilePolicy.commitTempFile(tempURL: p1.tempURL, to: p1.finalURL, fileManager: fm) else {
            return XCTFail("Expected commit success")
        }
        XCTAssertEqual(bytes, 64)
        XCTAssertFalse(fm.fileExists(atPath: p1.tempURL.path))
        XCTAssertTrue(fm.fileExists(atPath: p1.finalURL.path))

        let p2 = ScreenRecordingFilePolicy.makeFilePair(in: dir, now: now)
        XCTAssertNotEqual(p1.finalURL, p2.finalURL)
        try Data().write(to: p2.tempURL)
        guard case .failure(let err) = ScreenRecordingFilePolicy.commitTempFile(tempURL: p2.tempURL, to: p2.finalURL, fileManager: fm) else {
            return XCTFail("Expected empty temp failure")
        }
        XCTAssertEqual(err, .noFramesRecorded)
        XCTAssertFalse(fm.fileExists(atPath: p2.tempURL.path))
        XCTAssertFalse(fm.fileExists(atPath: p2.finalURL.path))
    }

    func testLocalizationParityAllTenLanguages() {
        let keys = L10nCaptureTables.en.keys.filter { $0.hasPrefix("capture.rec.") }
        XCTAssertGreaterThanOrEqual(keys.count, 18)
        for lang in ResolvedLanguage.allCases {
            let table = L10nCaptureTables.table(for: lang)
            for k in keys {
                XCTAssertFalse((table[k] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Missing \(k) in \(lang.rawValue)")
            }
        }
    }
}
