import Foundation
import ModivBrokers
import ModivCore
import XCTest

// MARK: - Deterministic Fake Speech Driver (No Mic, No System Permission Prompts)

private final class FakeLiveHandle: VoiceLiveSessionHandle, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var stopAudioInputCount = 0
    private(set) var finishTaskCount = 0
    private(set) var cancelTaskCount = 0

    func stopAudioInput() {
        lock.lock()
        stopAudioInputCount += 1
        lock.unlock()
    }

    func finishTask() {
        lock.lock()
        finishTaskCount += 1
        lock.unlock()
    }

    func cancelTask() {
        lock.lock()
        cancelTaskCount += 1
        lock.unlock()
    }
}

private final class FakeFileHandle: VoiceFileTranscriptionHandle, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var cancelCount = 0

    func cancel() {
        lock.lock()
        cancelCount += 1
        lock.unlock()
    }
}

private final class FakeVoiceNoteSpeechDriver: VoiceNoteSpeechDriver, @unchecked Sendable {
    private let lock = NSLock()

    var authStatus: VoiceSpeechAuthStatus = .authorized
    var holdAuthCallbacks: Bool = false
    private var pendingAuthCallbacks: [@Sendable (VoiceSpeechAuthStatus) -> Void] = []

    var onDeviceSupportedLocales: Set<String> = ["ko-KR", "en-US", "ja-JP", "zh-CN"]
    var availableLocales: Set<String> = ["ko-KR", "en-US", "ja-JP", "zh-CN"]
    var stubAudioDuration: Double? = 20.0
    var failEngineStartWith: Error?

    private(set) var startLiveCalls: [(localeID: String, requiresOnDevice: Bool)] = []
    private(set) var startFileCalls: [(url: URL, localeID: String, requiresOnDevice: Bool)] = []
    private(set) var liveHandles: [FakeLiveHandle] = []
    private(set) var fileHandles: [FakeFileHandle] = []

    private var liveResultCallbacks: [@Sendable (VoiceSpeechRecognitionUpdate) -> Void] = []
    private var liveErrorCallbacks: [@Sendable (String) -> Void] = []
    private var fileResultCallbacks: [@Sendable (VoiceSpeechRecognitionUpdate) -> Void] = []
    private var fileErrorCallbacks: [@Sendable (String) -> Void] = []

    func requestAuthorization(_ completion: @escaping @Sendable (VoiceSpeechAuthStatus) -> Void) {
        lock.lock()
        if holdAuthCallbacks {
            pendingAuthCallbacks.append(completion)
            lock.unlock()
            return
        }
        let status = authStatus
        lock.unlock()
        completion(status)
    }

    func flushPendingAuth(_ status: VoiceSpeechAuthStatus) {
        lock.lock()
        let cbs = pendingAuthCallbacks
        pendingAuthCallbacks.removeAll()
        lock.unlock()
        for cb in cbs { cb(status) }
    }

    func supportsOnDeviceRecognition(localeID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return onDeviceSupportedLocales.contains(localeID)
    }

    func isRecognizerAvailable(localeID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return availableLocales.contains(localeID)
    }

    func audioDurationSeconds(url: URL) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        return stubAudioDuration
    }

    func startLiveSession(
        localeID: String,
        requiresOnDevice: Bool,
        onAudioLevel: @escaping @Sendable (Double) -> Void,
        onResult: @escaping @Sendable (VoiceSpeechRecognitionUpdate) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) throws -> any VoiceLiveSessionHandle {
        lock.lock()
        startLiveCalls.append((localeID, requiresOnDevice))
        if let err = failEngineStartWith {
            lock.unlock()
            throw err
        }
        let handle = FakeLiveHandle()
        liveHandles.append(handle)
        liveResultCallbacks.append(onResult)
        liveErrorCallbacks.append(onError)
        lock.unlock()
        return handle
    }

    func startFileTranscription(
        url: URL,
        localeID: String,
        requiresOnDevice: Bool,
        onResult: @escaping @Sendable (VoiceSpeechRecognitionUpdate) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) throws -> any VoiceFileTranscriptionHandle {
        lock.lock()
        startFileCalls.append((url, localeID, requiresOnDevice))
        let handle = FakeFileHandle()
        fileHandles.append(handle)
        fileResultCallbacks.append(onResult)
        fileErrorCallbacks.append(onError)
        lock.unlock()
        return handle
    }

    func emitLiveResult(sessionIndex: Int, update: VoiceSpeechRecognitionUpdate) {
        lock.lock()
        let cb = sessionIndex < liveResultCallbacks.count ? liveResultCallbacks[sessionIndex] : nil
        lock.unlock()
        cb?(update)
    }

    func emitLiveError(sessionIndex: Int, message: String) {
        lock.lock()
        let cb = sessionIndex < liveErrorCallbacks.count ? liveErrorCallbacks[sessionIndex] : nil
        lock.unlock()
        cb?(message)
    }

    func emitFileResult(jobIndex: Int, update: VoiceSpeechRecognitionUpdate) {
        lock.lock()
        let cb = jobIndex < fileResultCallbacks.count ? fileResultCallbacks[jobIndex] : nil
        lock.unlock()
        cb?(update)
    }
}

// MARK: - VoiceNoteRound24Tests

final class VoiceNoteRound24Tests: XCTestCase {

    // 1. On-device strictly required: never falls back to cloud servers
    func testOnDeviceStrictlyEnforcedForLiveAndFile() {
        let driver = FakeVoiceNoteSpeechDriver()
        driver.onDeviceSupportedLocales = ["en-US"] // ko-KR unsupported on-device
        let broker = VoiceNoteBroker(driver: driver)

        var liveError: String?
        broker.startLiveDictation(
            locale: .korean,
            onPartial: { _, _ in },
            onError: { liveError = $0 }
        )
        XCTAssertNotNil(liveError)
        XCTAssertTrue(driver.startLiveCalls.isEmpty, "Unsupported locale must never start live recognition")
        XCTAssertFalse(broker.isLiveDictationActive())

        let fileURL = URL(fileURLWithPath: "/tmp/sample.m4a")
        var fileResult: Result<VoiceTranscriptRecord, Error>?
        broker.transcribeAudioFile(url: fileURL, locale: .korean) { fileResult = $0 }
        XCTAssertTrue(driver.startFileCalls.isEmpty, "Unsupported locale must never start file transcription")
        if case .failure(let err) = fileResult {
            XCTAssertEqual(err as? VoiceNoteError, .onDeviceUnsupported(localeID: "ko-KR"))
        } else {
            XCTFail("Expected onDeviceUnsupported error")
        }

        // Supported locale must pass requiresOnDevice == true
        broker.startLiveDictation(locale: .englishUS, onPartial: { _, _ in }, onError: { XCTFail($0) })
        XCTAssertEqual(driver.startLiveCalls.count, 1)
        XCTAssertEqual(driver.startLiveCalls.first?.requiresOnDevice, true)
        broker.stop()
    }

    // 2. Recognition error & engine start failure & suspend all shut down mic and preserve text
    func testRecognitionErrorShutsDownMicAndPreservesPartialTranscript() {
        let driver = FakeVoiceNoteSpeechDriver()
        let broker = VoiceNoteBroker(driver: driver)
        var notices: [VoiceNoteNotice] = []
        broker.onNotice = { notices.append($0) }

        var receivedError: String?
        broker.startLiveDictation(
            locale: .korean,
            onPartial: { _, _ in },
            onError: { receivedError = $0 }
        )

        driver.emitLiveResult(
            sessionIndex: 0,
            update: VoiceSpeechRecognitionUpdate(
                text: "오류 전까지 받아쓴 중요한 메모",
                segments: [
                    TranscriptSegment(startSeconds: 0.0, endSeconds: 0.8, text: "오류"),
                    TranscriptSegment(startSeconds: 0.8, endSeconds: 1.5, text: "전까지"),
                    TranscriptSegment(startSeconds: 1.5, endSeconds: 2.3, text: "받아쓴"),
                    TranscriptSegment(startSeconds: 2.3, endSeconds: 3.1, text: "중요한"),
                    TranscriptSegment(startSeconds: 3.1, endSeconds: 3.9, text: "메모")
                ],
                isFinal: false
            )
        )

        driver.emitLiveError(sessionIndex: 0, message: "Audio session interrupted")

        XCTAssertEqual(receivedError, "Audio session interrupted")
        XCTAssertFalse(broker.isLiveDictationActive())
        XCTAssertEqual(driver.liveHandles.first?.stopAudioInputCount, 1)
        XCTAssertEqual(driver.liveHandles.first?.cancelTaskCount, 1)
        XCTAssertEqual(broker.records().count, 1)
        XCTAssertTrue(broker.records().first?.fullText.contains("중요한 메모") == true)
        XCTAssertTrue(notices.contains(where: {
            if case .partialTranscriptPreserved = $0 { return true }
            return false
        }))
    }

    func testEngineStartFailureAndSuspendCleanup() {
        let driver = FakeVoiceNoteSpeechDriver()
        driver.failEngineStartWith = VoiceNoteError.audioEngineStartFailed("No input device")
        let broker = VoiceNoteBroker(driver: driver)

        var errMsg: String?
        broker.startLiveDictation(locale: .englishUS, onPartial: { _, _ in }, onError: { errMsg = $0 })
        XCTAssertNotNil(errMsg)
        XCTAssertFalse(broker.isLiveDictationActive())

        // Now succeed and verify suspend/stop shuts down mic and saves text
        driver.failEngineStartWith = nil
        broker.startLiveDictation(locale: .englishUS, onPartial: { _, _ in }, onError: { XCTFail($0) })
        driver.emitLiveResult(
            sessionIndex: 0,
            update: VoiceSpeechRecognitionUpdate(
                text: "Captured before suspend",
                segments: [TranscriptSegment(startSeconds: 0.0, endSeconds: 1.2, text: "Captured before suspend")],
                isFinal: false
            )
        )
        broker.stop()
        XCTAssertEqual(driver.liveHandles.last?.stopAudioInputCount, 1)
        XCTAssertEqual(driver.liveHandles.last?.cancelTaskCount, 1)
        XCTAssertEqual(broker.records().first?.fullText, "Captured before suspend")
    }

    // 3. Stop while awaiting authorization & stale session callbacks cannot overwrite new session
    func testStopWhileAwaitingAuthPreventsLateStartAndStaleCallbacksIgnored() {
        let driver = FakeVoiceNoteSpeechDriver()
        driver.holdAuthCallbacks = true
        let broker = VoiceNoteBroker(driver: driver)

        broker.startLiveDictation(locale: .korean, onPartial: { _, _ in }, onError: { XCTFail($0) })
        // User stops before authorization callback fires
        broker.stop()
        driver.flushPendingAuth(.authorized)

        XCTAssertTrue(driver.startLiveCalls.isEmpty, "Late auth callback must not start recording after stop()")
        XCTAssertFalse(broker.isLiveDictationActive())

        // Session 1 starts, then Session 2 replaces it; stale Session 1 callback must not overwrite Session 2
        driver.holdAuthCallbacks = false
        var latestPartial = ""
        broker.startLiveDictation(locale: .englishUS, onPartial: { _, _ in }, onError: { _ in })
        broker.startLiveDictation(locale: .englishUS, onPartial: { txt, _ in latestPartial = txt }, onError: { _ in })

        XCTAssertEqual(driver.liveHandles.count, 2)
        XCTAssertEqual(driver.liveHandles[0].stopAudioInputCount, 1)

        driver.emitLiveResult(
            sessionIndex: 1,
            update: VoiceSpeechRecognitionUpdate(
                text: "Session two text",
                segments: [TranscriptSegment(startSeconds: 0.0, endSeconds: 1.0, text: "Session two text")],
                isFinal: false
            )
        )
        // Late callback from session 0 arrives
        driver.emitLiveResult(
            sessionIndex: 0,
            update: VoiceSpeechRecognitionUpdate(
                text: "STALE SESSION ONE",
                segments: [TranscriptSegment(startSeconds: 0.0, endSeconds: 1.0, text: "STALE SESSION ONE")],
                isFinal: false
            )
        )

        XCTAssertEqual(latestPartial, "Session two text")
        let saved = broker.stopLiveDictation()
        XCTAssertEqual(saved?.fullText, "Session two text")
    }

    // 4. Graceful stop waits briefly off main thread for final result so trailing words are not dropped
    func testGracefulStopWaitsForFinalResultWithoutDroppingTrailingWords() {
        let driver = FakeVoiceNoteSpeechDriver()
        let broker = VoiceNoteBroker(driver: driver, finalizeTimeoutSeconds: 0.5)

        broker.startLiveDictation(locale: .korean, onPartial: { _, _ in }, onError: { XCTFail($0) })
        driver.emitLiveResult(
            sessionIndex: 0,
            update: VoiceSpeechRecognitionUpdate(
                text: "안녕하세",
                segments: [TranscriptSegment(startSeconds: 0.0, endSeconds: 0.5, text: "안녕하세")],
                isFinal: false
            )
        )

        let exp = expectation(description: "Finalized with trailing words")
        var savedRecord: VoiceTranscriptRecord?
        broker.stopLiveDictation(timeoutSeconds: 0.5) { rec in
            savedRecord = rec
            exp.fulfill()
        }

        // Immediately after stop: mic stopped, task NOT cancelled yet!
        XCTAssertEqual(driver.liveHandles[0].stopAudioInputCount, 1)
        XCTAssertEqual(driver.liveHandles[0].cancelTaskCount, 0)

        // Final result arrives shortly after endAudio
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            driver.emitLiveResult(
                sessionIndex: 0,
                update: VoiceSpeechRecognitionUpdate(
                    text: "안녕하세요 마지막 단어까지 저장",
                    segments: [
                        TranscriptSegment(startSeconds: 0.0, endSeconds: 0.6, text: "안녕하세요"),
                        TranscriptSegment(startSeconds: 0.6, endSeconds: 1.2, text: "마지막"),
                        TranscriptSegment(startSeconds: 1.2, endSeconds: 1.8, text: "단어까지"),
                        TranscriptSegment(startSeconds: 1.8, endSeconds: 2.4, text: "저장")
                    ],
                    isFinal: true
                )
            )
        }

        wait(for: [exp], timeout: 2.0)
        XCTAssertEqual(driver.liveHandles[0].finishTaskCount, 1)
        XCTAssertEqual(driver.liveHandles[0].cancelTaskCount, 0)
        XCTAssertEqual(savedRecord?.fullText, "안녕하세요 마지막 단어까지 저장")
    }

    func testGracefulStopFallsBackOnTimeoutWithoutBlockingMainThread() {
        let driver = FakeVoiceNoteSpeechDriver()
        let broker = VoiceNoteBroker(driver: driver, finalizeTimeoutSeconds: 0.1)

        broker.startLiveDictation(locale: .englishUS, onPartial: { _, _ in }, onError: { XCTFail($0) })
        driver.emitLiveResult(
            sessionIndex: 0,
            update: VoiceSpeechRecognitionUpdate(
                text: "Timeout fallback transcript",
                segments: [TranscriptSegment(startSeconds: 0.0, endSeconds: 1.0, text: "Timeout fallback transcript")],
                isFinal: false
            )
        )

        let exp = expectation(description: "Timeout fallback completes")
        var saved: VoiceTranscriptRecord?
        let t0 = Date()
        broker.stopLiveDictation(timeoutSeconds: 0.08) { rec in
            saved = rec
            exp.fulfill()
        }
        // Calling stopLiveDictation returns immediately on main thread
        XCTAssertLessThan(Date().timeIntervalSince(t0), 0.05)

        wait(for: [exp], timeout: 1.0)
        XCTAssertEqual(driver.liveHandles[0].cancelTaskCount, 1)
        XCTAssertEqual(saved?.fullText, "Timeout fallback transcript")
    }

    // 5. Corrupted JSON preserves original without overwriting & 50-record limit notifies
    func testCorruptedJSONPreservesOriginalAndHistoryTrimmingNotifies() {
        let driver = FakeVoiceNoteSpeechDriver()
        let broker = VoiceNoteBroker(driver: driver, maxHistoryCount: 3)

        var persistedPayloads: [String] = []
        var backedUpPayloads: [String] = []
        var notices: [VoiceNoteNotice] = []
        broker.onPersistRecords = { persistedPayloads.append($0) }
        broker.onBackupCorruptedJSON = { backedUpPayloads.append($0) }
        broker.onNotice = { notices.append($0) }

        let brokenJSON = "{ broken json [1, 2,"
        let decodeResult = broker.importRecordsJSON(brokenJSON)
        if case .corrupted(let original, _) = decodeResult {
            XCTAssertEqual(original, brokenJSON)
        } else {
            XCTFail("Expected corrupted result")
        }
        XCTAssertEqual(broker.corruptedOriginalJSON(), brokenJSON)
        XCTAssertEqual(backedUpPayloads, [brokenJSON])
        XCTAssertTrue(broker.storageStatus().hasCorruptedBackup)

        // Adding a record while corrupted must NOT overwrite primary storage!
        let rec1 = VoiceTranscriptRecord(title: "R1", localeID: "ko-KR", sourceKind: "live", durationSeconds: 2, segments: [], fullText: "one")
        broker.addRecord(rec1)
        XCTAssertTrue(persistedPayloads.isEmpty, "Must not overwrite corrupted primary JSON before acknowledgement")

        // After user acknowledges backup, normal persistence resumes
        broker.acknowledgeCorruptedStorage()
        XCTAssertFalse(broker.storageStatus().hasCorruptedBackup)
        XCTAssertEqual(persistedPayloads.count, 1)

        // Exceeding maxHistoryCount (3) notifies user
        for i in 2...4 {
            broker.addRecord(VoiceTranscriptRecord(title: "R\(i)", localeID: "ko-KR", sourceKind: "live", durationSeconds: 2, segments: [], fullText: "text \(i)"))
        }
        XCTAssertEqual(broker.records().count, 3)
        XCTAssertTrue(notices.contains(.historyTrimmed(removedCount: 1, limit: 3)))
    }

    // Legacy JSON compatibility test
    func testLegacyRecordJSONDecodesWithoutDataLoss() throws {
        let legacyJSON = """
        [
          {
            "id": "11111111-1111-1111-1111-111111111111",
            "title": "예전 회의 기록",
            "localeID": "ko-KR",
            "sourceKind": "live",
            "createdAt": 750000000,
            "durationSeconds": 12.5,
            "segments": [
              {
                "id": "22222222-2222-2222-2222-222222222222",
                "startSeconds": 0.0,
                "endSeconds": 4.2,
                "text": "기존 저장 형식 호환 확인",
                "confidence": 0.92
              }
            ],
            "fullText": "기존 저장 형식 호환 확인"
          }
        ]
        """
        let broker = VoiceNoteBroker(driver: FakeVoiceNoteSpeechDriver())
        let res = broker.importRecordsJSON(legacyJSON)
        if case .decoded(let list) = res {
            XCTAssertEqual(list.count, 1)
            XCTAssertEqual(list[0].title, "예전 회의 기록")
            XCTAssertEqual(list[0].segments.first?.text, "기존 저장 형식 호환 확인")
        } else {
            XCTFail("Legacy JSON should decode cleanly")
        }
    }

    // 6. Subtitle cue grouping (Latin, Korean, Japanese, Chinese) & monotonic non-overlapping timestamps
    func testSubtitleCueBuilderGroupsLatinAndCJKWithoutOverlaps() {
        // Word-level Korean tokens with a pause at 2.0s
        let koTokens: [TranscriptSegment] = [
            TranscriptSegment(startSeconds: 0.0, endSeconds: 0.4, text: "안녕하세요"),
            TranscriptSegment(startSeconds: 0.4, endSeconds: 0.8, text: "모디브"),
            TranscriptSegment(startSeconds: 0.8, endSeconds: 1.2, text: "음성"),
            TranscriptSegment(startSeconds: 1.2, endSeconds: 1.6, text: "자막입니다."),
            // 1.0s pause -> new cue
            TranscriptSegment(startSeconds: 2.6, endSeconds: 3.0, text: "온디바이스로"),
            TranscriptSegment(startSeconds: 3.0, endSeconds: 3.5, text: "안전하게"),
            TranscriptSegment(startSeconds: 3.5, endSeconds: 4.0, text: "처리합니다")
        ]
        let koCues = SubtitleCueBuilder.group(koTokens, localeID: "ko-KR")
        XCTAssertEqual(koCues.count, 2)
        XCTAssertEqual(koCues[0].text, "안녕하세요 모디브 음성 자막입니다.")
        XCTAssertEqual(koCues[1].text, "온디바이스로 안전하게 처리합니다")
        XCTAssertLessThanOrEqual(koCues[0].endSeconds, koCues[1].startSeconds)

        // Japanese compact spacing (no artificial spaces between Japanese tokens)
        let jaTokens: [TranscriptSegment] = [
            TranscriptSegment(startSeconds: 0.0, endSeconds: 0.4, text: "こんにちは"),
            TranscriptSegment(startSeconds: 0.4, endSeconds: 0.8, text: "オンデバイス"),
            TranscriptSegment(startSeconds: 0.8, endSeconds: 1.2, text: "字幕です。")
        ]
        let jaCues = SubtitleCueBuilder.group(jaTokens, localeID: "ja-JP")
        XCTAssertEqual(jaCues.count, 1)
        XCTAssertEqual(jaCues[0].text, "こんにちはオンデバイス字幕です。")

        // Chinese compact spacing + character budget split
        let zhTokens: [TranscriptSegment] = [
            TranscriptSegment(startSeconds: 0.0, endSeconds: 0.5, text: "这是一段"),
            TranscriptSegment(startSeconds: 0.5, endSeconds: 1.0, text: "用于测试本地字幕"),
            TranscriptSegment(startSeconds: 1.0, endSeconds: 1.5, text: "自动分段功能的"),
            TranscriptSegment(startSeconds: 1.5, endSeconds: 2.0, text: "中文语音识别文本内容")
        ]
        let zhCues = SubtitleCueBuilder.group(zhTokens, localeID: "zh-CN")
        XCTAssertGreaterThanOrEqual(zhCues.count, 2, "Long CJK sentence should wrap into multiple readable cues")
        for cue in zhCues {
            XCTAssertLessThanOrEqual(cue.text.count, SubtitleGroupingConfig.default.maxCharactersCJK)
        }

        // Overlapping / out-of-order timestamps must normalize monotonically with zero overlap
        let messy: [TranscriptSegment] = [
            TranscriptSegment(startSeconds: 5.0, endSeconds: 4.0, text: "Later"),
            TranscriptSegment(startSeconds: 1.0, endSeconds: 3.5, text: "First"),
            TranscriptSegment(startSeconds: 2.0, endSeconds: 2.5, text: "Overlapping")
        ]
        let normalized = SubtitleCueBuilder.normalizeTimeline(messy)
        XCTAssertEqual(normalized.count, 3)
        for i in 0..<normalized.count {
            XCTAssertGreaterThan(normalized[i].endSeconds, normalized[i].startSeconds)
            if i > 0 {
                XCTAssertGreaterThanOrEqual(normalized[i].startSeconds, normalized[i - 1].endSeconds)
            }
        }
    }

    // 7. Segment editing and 4-format export (SRT, VTT, TXT, MD)
    func testSegmentEditingAndFourFormatExport() {
        let broker = VoiceNoteBroker(driver: FakeVoiceNoteSpeechDriver())
        let seg1 = TranscriptSegment(startSeconds: 0.0, endSeconds: 2.0, text: "첫 번째 줄")
        let seg2 = TranscriptSegment(startSeconds: 2.0, endSeconds: 4.5, text: "두 번째 줄")
        let rec = VoiceTranscriptRecord(
            title: "회의록",
            localeID: "ko-KR",
            sourceKind: "live",
            durationSeconds: 4.5,
            segments: [seg1, seg2],
            fullText: "첫 번째 줄 두 번째 줄"
        )
        broker.addRecord(rec)

        let edited = broker.updateSegment(recordID: rec.id, segmentID: seg1.id, text: "수정된 첫 줄")
        XCTAssertEqual(edited?.segments[0].text, "수정된 첫 줄")
        XCTAssertEqual(edited?.fullText, "수정된 첫 줄 두 번째 줄")

        let inserted = broker.insertSegment(recordID: rec.id, afterSegmentID: seg2.id, text: "추가된 세 번째 줄")
        XCTAssertEqual(inserted?.segments.count, 3)

        let deleted = broker.deleteSegment(recordID: rec.id, segmentID: seg2.id)
        XCTAssertEqual(deleted?.segments.count, 2)

        guard let finalRec = broker.records().first else { return XCTFail("Record missing") }
        XCTAssertTrue(SubtitleFormatter.export(finalRec, format: .srt).contains("수정된 첫 줄"))
        XCTAssertTrue(SubtitleFormatter.export(finalRec, format: .vtt).hasPrefix("WEBVTT"))
        XCTAssertTrue(SubtitleFormatter.export(finalRec, format: .markdown).contains("# 회의록"))
        XCTAssertEqual(SubtitleFormatter.export(finalRec, format: .plainText), "수정된 첫 줄 추가된 세 번째 줄")
    }

    // 8. File transcription progress reporting & cancellation
    func testFileTranscriptionProgressAndCancellation() {
        let driver = FakeVoiceNoteSpeechDriver()
        driver.stubAudioDuration = 10.0
        let broker = VoiceNoteBroker(driver: driver)
        let url = URL(fileURLWithPath: "/tmp/interview.wav")

        var progressStates: [FileTranscriptionProgress] = []
        var completedRec: VoiceTranscriptRecord?
        broker.transcribeAudioFile(
            url: url,
            locale: .englishUS,
            onProgress: { progressStates.append($0) },
            completion: { result in
                if case .success(let rec) = result { completedRec = rec }
            }
        )

        driver.emitFileResult(
            jobIndex: 0,
            update: VoiceSpeechRecognitionUpdate(
                text: "Hello world",
                segments: [
                    TranscriptSegment(startSeconds: 0.0, endSeconds: 2.5, text: "Hello"),
                    TranscriptSegment(startSeconds: 2.5, endSeconds: 5.0, text: "world")
                ],
                isFinal: false
            )
        )
        XCTAssertNotNil(broker.activeFileTranscriptionProgress())
        XCTAssertEqual(broker.activeFileTranscriptionProgress()?.progress ?? 0, 0.5, accuracy: 0.05)

        driver.emitFileResult(
            jobIndex: 0,
            update: VoiceSpeechRecognitionUpdate(
                text: "Hello world final",
                segments: [
                    TranscriptSegment(startSeconds: 0.0, endSeconds: 2.5, text: "Hello"),
                    TranscriptSegment(startSeconds: 2.5, endSeconds: 5.0, text: "world"),
                    TranscriptSegment(startSeconds: 5.0, endSeconds: 9.0, text: "final")
                ],
                isFinal: true
            )
        )
        XCTAssertEqual(completedRec?.title, "interview")
        // 셋을 합치면 9초라 자막 한 개의 최대 길이(5.5초)를 넘으므로 두 개로 나뉜다.
        XCTAssertEqual(completedRec?.segments.map(\.text), ["Hello world", "final"])
        XCTAssertNil(broker.activeFileTranscriptionProgress())
        XCTAssertTrue(progressStates.contains(where: { $0.state == .completed }))

        // Cancellation test
        var cancelResult: Result<VoiceTranscriptRecord, Error>?
        let jobID = broker.transcribeAudioFile(
            url: url,
            locale: .englishUS,
            onProgress: { progressStates.append($0) },
            completion: { cancelResult = $0 }
        )
        broker.cancelFileTranscription(jobID: jobID)
        XCTAssertEqual(driver.fileHandles.last?.cancelCount, 1)
        if case .failure(let err) = cancelResult {
            XCTAssertEqual(err as? VoiceNoteError, .cancelled)
        } else {
            XCTFail("Expected cancelled error")
        }
    }

    // 9. 10-language L10n parity for voicenote.*
    func testVoiceNoteLocalizationAllTenLanguages() {
        let baseKeys = Set(L10nVoiceNoteTables.enTable.keys)
        XCTAssertGreaterThanOrEqual(baseKeys.count, 40)
        for lang in ResolvedLanguage.allCases {
            let table = L10nVoiceNoteTables.table(for: lang)
            let missing = baseKeys.subtracting(table.keys)
            XCTAssertTrue(missing.isEmpty, "VoiceNote missing keys in \(lang.rawValue): \(missing.sorted())")
            for key in baseKeys {
                let val = L10n.t(key, lang: lang)
                XCTAssertFalse(val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(lang.rawValue).\(key)")
            }
        }
    }
}
