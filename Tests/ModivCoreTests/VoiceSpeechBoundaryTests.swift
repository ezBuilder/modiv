import Foundation
import XCTest
@testable import ModivBrokers

private final class FakeVoiceSession: VoiceSpeechSession, @unchecked Sendable {
    private let lock = NSLock()
    private var stoppedValue = false
    var stopped: Bool { lock.lock(); defer { lock.unlock() }; return stoppedValue }
    func stop() { lock.lock(); stoppedValue = true; lock.unlock() }
}

private final class FakeVoiceSystem: VoiceSpeechSystem, @unchecked Sendable {
    private let lock = NSLock()
    var speechAuthorized = true
    var microphoneAuthorized = true
    var state = VoiceRecognitionAvailability(isAvailable: true, supportsOnDevice: true)
    private(set) var microphoneRequests = 0
    private(set) var liveRequests = [Bool]()
    private(set) var fileRequests = [Bool]()
    private(set) var liveSession = FakeVoiceSession()
    private(set) var fileSession = FakeVoiceSession()
    var liveStarted: (@Sendable () -> Void)?
    var fileStarted: (@Sendable () -> Void)?
    private var liveUpdate: (@Sendable (VoiceRecognitionUpdate) -> Void)?
    private var liveFailure: (@Sendable (Error) -> Void)?
    private var fileUpdate: (@Sendable (VoiceRecognitionUpdate) -> Void)?
    private var fileFailure: (@Sendable (Error) -> Void)?

    func availability(locale: VoiceLocaleOption) -> VoiceRecognitionAvailability {
        lock.lock(); defer { lock.unlock() }; return state
    }

    func setAvailability(_ state: VoiceRecognitionAvailability) {
        lock.lock(); self.state = state; lock.unlock()
    }

    func requestSpeechAuthorization(_ completion: @escaping @Sendable (Bool) -> Void) {
        completion(speechAuthorized)
    }

    func requestMicrophoneAuthorization(_ completion: @escaping @Sendable (Bool) -> Void) {
        lock.lock(); microphoneRequests += 1; lock.unlock()
        completion(microphoneAuthorized)
    }

    func startLive(locale: VoiceLocaleOption, requiresOnDevice: Bool,
                   onUpdate: @escaping @Sendable (VoiceRecognitionUpdate) -> Void,
                   onLevel: @escaping @Sendable (Double) -> Void,
                   onError: @escaping @Sendable (Error) -> Void) throws -> any VoiceSpeechSession {
        lock.lock()
        liveRequests.append(requiresOnDevice)
        liveUpdate = onUpdate
        liveFailure = onError
        let session = liveSession
        let callback = liveStarted
        lock.unlock()
        callback?()
        return session
    }

    func transcribe(url: URL, locale: VoiceLocaleOption, requiresOnDevice: Bool,
                    onUpdate: @escaping @Sendable (VoiceRecognitionUpdate) -> Void,
                    onError: @escaping @Sendable (Error) -> Void) throws -> any VoiceSpeechSession {
        lock.lock()
        fileRequests.append(requiresOnDevice)
        fileUpdate = onUpdate
        fileFailure = onError
        let session = fileSession
        let callback = fileStarted
        lock.unlock()
        callback?()
        return session
    }

    func emitLive(_ update: VoiceRecognitionUpdate) {
        lock.lock(); let callback = liveUpdate; lock.unlock(); callback?(update)
    }

    func emitFile(_ update: VoiceRecognitionUpdate) {
        lock.lock(); let callback = fileUpdate; lock.unlock(); callback?(update)
    }

    func loseLive() {
        lock.lock(); let callback = liveFailure; lock.unlock(); callback?(VoiceSpeechError.unavailable)
    }

    func loseFile() {
        lock.lock(); let callback = fileFailure; lock.unlock(); callback?(VoiceSpeechError.unavailable)
    }

    func counts() -> (Int, [Bool], [Bool]) {
        lock.lock(); defer { lock.unlock() }; return (microphoneRequests, liveRequests, fileRequests)
    }
}

final class VoiceSpeechBoundaryTests: XCTestCase {
    func testUnavailableAndDeniedSpeechNeverOpenMicrophoneOrSubmitFile() {
        for scenario in 0..<3 {
            let system = FakeVoiceSystem()
            if scenario == 0 { system.speechAuthorized = false }
            if scenario == 1 { system.setAvailability(.init(isAvailable: false, supportsOnDevice: true)) }
            if scenario == 2 { system.setAvailability(.init(isAvailable: true, supportsOnDevice: false)) }
            let broker = VoiceNoteBroker(system: system)
            let live = expectation(description: "live rejected")
            let file = expectation(description: "file rejected")
            broker.startLiveDictation(locale: .englishUS, onPartial: { _, _ in XCTFail("unexpected output") },
                                      onError: { _ in live.fulfill() })
            broker.transcribeAudioFile(url: URL(fileURLWithPath: "/tmp/unused-fixture.wav"), locale: .englishUS) { result in
                if case .success = result { XCTFail("unexpected transcription") }
                file.fulfill()
            }
            wait(for: [live, file], timeout: 3)
            let counts = system.counts()
            XCTAssertEqual(counts.0, 0)
            XCTAssertTrue(counts.1.isEmpty)
            XCTAssertTrue(counts.2.isEmpty)
        }
    }

    func testDeniedMicrophoneNeverStartsLiveRecognition() {
        let system = FakeVoiceSystem()
        system.microphoneAuthorized = false
        let broker = VoiceNoteBroker(system: system)
        let rejected = expectation(description: "microphone denied")
        broker.startLiveDictation(locale: .englishUS, onPartial: { _, _ in XCTFail("unexpected output") },
                                  onError: { _ in rejected.fulfill() })
        wait(for: [rejected], timeout: 3)
        XCTAssertEqual(system.counts().0, 1)
        XCTAssertTrue(system.counts().1.isEmpty)
    }

    func testLiveAndFileRequestsRequireLocalRecognitionAndStopOnLoss() throws {
        let system = FakeVoiceSystem()
        let broker = VoiceNoteBroker(system: system)
        let startedLive = expectation(description: "live started")
        let startedFile = expectation(description: "file started")
        let lostLive = expectation(description: "live loss")
        let lostFile = expectation(description: "file loss")
        system.liveStarted = { startedLive.fulfill() }
        system.fileStarted = { startedFile.fulfill() }
        let input = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("input".utf8).write(to: input)
        defer { try? FileManager.default.removeItem(at: input) }
        broker.startLiveDictation(locale: .englishUS, onPartial: { _, _ in }, onError: { _ in lostLive.fulfill() })
        broker.transcribeAudioFile(url: input, locale: .englishUS) { result in
            if case .success = result { XCTFail("unexpected success") }
            lostFile.fulfill()
        }
        wait(for: [startedLive, startedFile], timeout: 3)
        XCTAssertEqual(system.counts().1, [true])
        XCTAssertEqual(system.counts().2, [true])
        system.setAvailability(.init(isAvailable: false, supportsOnDevice: false))
        system.loseLive()
        system.loseFile()
        wait(for: [lostLive, lostFile], timeout: 3)
        XCTAssertTrue(system.liveSession.stopped)
        XCTAssertTrue(system.fileSession.stopped)
        XCTAssertEqual(try Data(contentsOf: input), Data("input".utf8))
    }

    func testLiveSuccessAndSubtitleExport() {
        let system = FakeVoiceSystem()
        let broker = VoiceNoteBroker(system: system)
        let started = expectation(description: "live started")
        let partial = expectation(description: "live text")
        system.liveStarted = { started.fulfill() }
        broker.startLiveDictation(locale: .englishUS, onPartial: { text, _ in
            if text == "local words" { partial.fulfill() }
        }, onError: { _ in XCTFail("unexpected error") })
        wait(for: [started], timeout: 3)
        system.emitLive(.init(text: "local words", segments: [], isFinal: true))
        wait(for: [partial], timeout: 3)
        let record = broker.stopLiveDictation()
        XCTAssertEqual(record?.fullText, "local words")
        XCTAssertTrue(system.liveSession.stopped)
        if let record {
            XCTAssertTrue(SubtitleFormatter.export(record, format: .plainText).contains("local words"))
        }
        XCTAssertEqual(system.counts().1, [true])
    }

    func testLiveCallbackCanStopWithoutDeadlock() {
        let system = FakeVoiceSystem()
        let broker = VoiceNoteBroker(system: system)
        let started = expectation(description: "live started")
        let stopped = expectation(description: "stopped in callback")
        system.liveStarted = { started.fulfill() }
        broker.startLiveDictation(locale: .englishUS, onPartial: { [weak broker] _, _ in
            broker?.stop()
            stopped.fulfill()
        }, onError: { _ in XCTFail("unexpected error") })
        wait(for: [started], timeout: 3)
        system.emitLive(.init(text: "test", segments: [], isFinal: false))
        wait(for: [stopped], timeout: 3)
        XCTAssertTrue(system.liveSession.stopped)
    }

    func testLocalFileSuccessPersistsAndDoesNotChangeInput() throws {
        let system = FakeVoiceSystem()
        let broker = VoiceNoteBroker(system: system)
        let started = expectation(description: "file started")
        let finished = expectation(description: "file finished")
        system.fileStarted = { started.fulfill() }
        let input = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("input".utf8).write(to: input)
        defer { try? FileManager.default.removeItem(at: input) }
        broker.transcribeAudioFile(url: input, locale: .englishUS) { result in
            XCTAssertEqual(try? result.get().fullText, "offline transcript")
            finished.fulfill()
        }
        wait(for: [started], timeout: 3)
        system.emitFile(.init(text: "offline transcript", segments: [], isFinal: true))
        wait(for: [finished], timeout: 3)
        XCTAssertEqual(broker.records().first?.fullText, "offline transcript")
        XCTAssertEqual(try Data(contentsOf: input), Data("input".utf8))
    }
    func testFilePartialUpdatesAndLateCallbacksAfterCancellation() throws {
        let system = FakeVoiceSystem()
        let broker = VoiceNoteBroker(system: system)
        let started = expectation(description: "file started")
        let partial = expectation(description: "partial file update")
        let cancelled = expectation(description: "file cancelled")
        system.fileStarted = { started.fulfill() }
        let input = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("input".utf8).write(to: input)
        defer { try? FileManager.default.removeItem(at: input) }
        let jobID = broker.transcribeAudioFile(url: input, locale: .englishUS, onProgress: { progress in
            if progress.state == .running && progress.partialText == "partial words" { partial.fulfill() }
        }, completion: { result in
            if case .failure(let error) = result {
                XCTAssertEqual(error as? VoiceNoteError, .cancelled)
                cancelled.fulfill()
            } else {
                XCTFail("Unexpected completed transcription")
            }
        })
        wait(for: [started], timeout: 3)
        system.emitFile(.init(text: "partial words", segments: [], isFinal: false))
        wait(for: [partial], timeout: 3)
        broker.cancelFileTranscription(jobID: jobID)
        wait(for: [cancelled], timeout: 3)
        system.emitFile(.init(text: "late words", segments: [], isFinal: true))
        system.loseFile()
        XCTAssertTrue(broker.records().isEmpty)
        XCTAssertTrue(system.fileSession.stopped)
    }

}
