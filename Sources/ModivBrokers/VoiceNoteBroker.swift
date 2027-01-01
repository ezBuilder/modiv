import AVFoundation
import Foundation
import Speech

// MARK: - VoiceNote Models (#25 MacWhisper + Superwhisper + Whisper.cpp Replacement)

public enum VoiceLocaleOption: String, Codable, CaseIterable, Sendable, Identifiable {
    case korean = "ko-KR"
    case englishUS = "en-US"
    case japanese = "ja-JP"
    case chineseSimplified = "zh-CN"

    public var id: String { rawValue }

    public var titleKo: String {
        switch self {
        case .korean: return "한국어 (ko-KR)"
        case .englishUS: return "English (en-US)"
        case .japanese: return "日本語 (ja-JP)"
        case .chineseSimplified: return "简体中文 (zh-CN)"
        }
    }

    public var shortNativeTitle: String {
        switch self {
        case .korean: return "한국어"
        case .englishUS: return "English"
        case .japanese: return "日本語"
        case .chineseSimplified: return "简体中文"
        }
    }
}

public struct TranscriptSegment: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var startSeconds: Double
    public var endSeconds: Double
    public var text: String
    public var confidence: Double
    public var speakerID: String?

    public init(
        id: UUID = UUID(),
        startSeconds: Double,
        endSeconds: Double,
        text: String,
        confidence: Double = 0.95,
        speakerID: String? = nil
    ) {
        self.id = id
        self.startSeconds = max(0, startSeconds)
        self.endSeconds = max(self.startSeconds, endSeconds)
        self.text = text
        self.confidence = confidence
        self.speakerID = speakerID
    }
}

public struct VoiceTranscriptRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var title: String
    public let localeID: String
    public let sourceKind: String
    public let createdAt: Date
    public var durationSeconds: Double
    public var segments: [TranscriptSegment]
    public var fullText: String
    public var speakerNames: [String: String]

    public init(
        id: UUID = UUID(),
        title: String,
        localeID: String,
        sourceKind: String,
        createdAt: Date = Date(),
        durationSeconds: Double,
        segments: [TranscriptSegment],
        fullText: String,
        speakerNames: [String: String] = [:]
    ) {
        self.id = id
        self.title = title
        self.localeID = localeID
        self.sourceKind = sourceKind
        self.createdAt = createdAt
        self.durationSeconds = durationSeconds
        self.segments = segments
        self.fullText = fullText
        self.speakerNames = speakerNames
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, localeID, sourceKind, createdAt, durationSeconds, segments, fullText, speakerNames
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        localeID = try container.decode(String.self, forKey: .localeID)
        sourceKind = try container.decode(String.self, forKey: .sourceKind)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        durationSeconds = try container.decode(Double.self, forKey: .durationSeconds)
        segments = try container.decode([TranscriptSegment].self, forKey: .segments)
        fullText = try container.decode(String.self, forKey: .fullText)
        speakerNames = try container.decodeIfPresent([String: String].self, forKey: .speakerNames) ?? [:]
    }
}

public enum SubtitleExportFormat: String, Codable, CaseIterable, Sendable, Identifiable {
    case srt
    case vtt
    case markdown
    case plainText

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .srt: return "SRT"
        case .vtt: return "WebVTT"
        case .markdown: return "Markdown"
        case .plainText: return "TXT"
        }
    }
    public var fileExtension: String {
        switch self {
        case .srt: return "srt"
        case .vtt: return "vtt"
        case .markdown: return "md"
        case .plainText: return "txt"
        }
    }
}

// MARK: - Pure Testable SRT / WebVTT / Markdown Subtitle Formatter

public enum SubtitleFormatter {
    public static func formatSRTTimestamp(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let totalMs = Int((clamped * 1000.0).rounded())
        let ms = totalMs % 1000
        let totalSec = totalMs / 1000
        let sec = totalSec % 60
        let min = (totalSec / 60) % 60
        let hour = totalSec / 3600
        return String(format: "%02d:%02d:%02d,%03d", hour, min, sec, ms)
    }

    public static func formatVTTTimestamp(_ seconds: Double) -> String {
        formatSRTTimestamp(seconds).replacingOccurrences(of: ",", with: ".")
    }

    public static func formatShortMMSS(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    public static func export(
        _ record: VoiceTranscriptRecord,
        format: SubtitleExportFormat,
        includeSpeakerLabels: Bool = false
    ) -> String {
        let normalized = record.segments.isEmpty
            ? []
            : SubtitleCueBuilder.normalizeTimeline(record.segments, minDuration: 0.1)

        func renderedText(for seg: TranscriptSegment, format: SubtitleExportFormat) -> String {
            guard includeSpeakerLabels else { return seg.text }
            return SpeakerDiarizer.applySpeakerLabel(
                text: seg.text,
                speakerID: seg.speakerID,
                speakerNames: record.speakerNames,
                format: format
            )
        }

        switch format {
        case .srt:
            if normalized.isEmpty {
                return "1\n00:00:00,000 --> \(formatSRTTimestamp(max(1.0, record.durationSeconds)))\n\(record.fullText)\n"
            }
            return normalized.enumerated().map { idx, seg in
                "\(idx + 1)\n\(formatSRTTimestamp(seg.startSeconds)) --> \(formatSRTTimestamp(seg.endSeconds))\n\(renderedText(for: seg, format: .srt))"
            }.joined(separator: "\n\n") + "\n"

        case .vtt:
            let body: String
            if normalized.isEmpty {
                body = "00:00:00.000 --> \(formatVTTTimestamp(max(1.0, record.durationSeconds)))\n\(record.fullText)"
            } else {
                body = normalized.map { seg in
                    "\(formatVTTTimestamp(seg.startSeconds)) --> \(formatVTTTimestamp(seg.endSeconds))\n\(renderedText(for: seg, format: .vtt))"
                }.joined(separator: "\n\n")
            }
            return "WEBVTT\n\n\(body)\n"

        case .markdown:
            var lines: [String] = ["# \(record.title)", ""]
            if normalized.isEmpty {
                lines.append(record.fullText)
            } else {
                for seg in normalized {
                    lines.append("- **[\(formatShortMMSS(seg.startSeconds))]** \(renderedText(for: seg, format: .markdown))")
                }
            }
            return lines.joined(separator: "\n") + "\n"

        case .plainText:
            if includeSpeakerLabels, !normalized.isEmpty {
                let hasAnySpeaker = normalized.contains {
                    guard let id = $0.speakerID?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
                    return !id.isEmpty
                }
                if hasAnySpeaker {
                    return normalized.map { renderedText(for: $0, format: .plainText) }.joined(separator: "\n")
                }
            }
            if !record.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return record.fullText
            }
            return SubtitleCueBuilder.rebuildFullText(from: normalized, localeID: record.localeID)
        }
    }

    public static func searchSegments(in record: VoiceTranscriptRecord, query: String) -> [TranscriptSegment] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return record.segments }
        return record.segments.filter { $0.text.localizedCaseInsensitiveContains(q) }
    }
}

// MARK: - Production Apple Speech + AVAudioEngine Driver

private final class AppleLiveSessionHandle: VoiceLiveSessionHandle, @unchecked Sendable {
    private let lock = NSLock()
    private var audioEngine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var audioStopped = false

    init(
        audioEngine: AVAudioEngine,
        request: SFSpeechAudioBufferRecognitionRequest,
        task: SFSpeechRecognitionTask
    ) {
        self.audioEngine = audioEngine
        self.request = request
        self.task = task
    }

    func stopAudioInput() {
        lock.lock()
        if audioStopped {
            lock.unlock()
            return
        }
        audioStopped = true
        let engine = audioEngine
        let req = request
        audioEngine = nil
        request = nil
        lock.unlock()

        engine?.inputNode.removeTap(onBus: 0)
        if engine?.isRunning == true {
            engine?.stop()
        }
        req?.endAudio()
    }

    func finishTask() {
        stopAudioInput()
        lock.lock()
        let t = task
        task = nil
        lock.unlock()
        t?.finish()
    }

    func cancelTask() {
        stopAudioInput()
        lock.lock()
        let t = task
        task = nil
        lock.unlock()
        t?.cancel()
    }
}

private final class AppleFileTranscriptionHandle: VoiceFileTranscriptionHandle, @unchecked Sendable {
    private let lock = NSLock()
    private var task: SFSpeechRecognitionTask?

    init(task: SFSpeechRecognitionTask) {
        self.task = task
    }

    func cancel() {
        lock.lock()
        let t = task
        task = nil
        lock.unlock()
        t?.cancel()
    }
}

public final class AppleSpeechVoiceNoteDriver: VoiceNoteSpeechDriver, @unchecked Sendable {
    public init() {}

    public func requestAuthorization(_ completion: @escaping @Sendable (VoiceSpeechAuthStatus) -> Void) {
        SFSpeechRecognizer.requestAuthorization { auth in
            switch auth {
            case .authorized: completion(.authorized)
            case .denied: completion(.denied)
            case .restricted: completion(.restricted)
            case .notDetermined: completion(.notDetermined)
            @unknown default: completion(.denied)
            }
        }
    }

    public func supportsOnDeviceRecognition(localeID: String) -> Bool {
        SFSpeechRecognizer(locale: Locale(identifier: localeID))?.supportsOnDeviceRecognition ?? false
    }

    public func isRecognizerAvailable(localeID: String) -> Bool {
        SFSpeechRecognizer(locale: Locale(identifier: localeID))?.isAvailable ?? false
    }

    public func audioDurationSeconds(url: URL) -> Double? {
        guard let audioFile = try? AVAudioFile(forReading: url) else { return nil }
        let sampleRate = audioFile.processingFormat.sampleRate
        guard sampleRate > 0 else { return nil }
        let duration = Double(audioFile.length) / sampleRate
        return duration.isFinite && duration > 0 ? duration : nil
    }

    public func startLiveSession(
        localeID: String,
        requiresOnDevice: Bool,
        onAudioLevel: @escaping @Sendable (Double) -> Void,
        onResult: @escaping @Sendable (VoiceSpeechRecognitionUpdate) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) throws -> any VoiceLiveSessionHandle {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID)), recognizer.isAvailable else {
            throw VoiceNoteError.recognizerUnavailable(localeID: localeID)
        }
        if requiresOnDevice && !recognizer.supportsOnDeviceRecognition {
            throw VoiceNoteError.onDeviceUnsupported(localeID: localeID)
        }

        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
            var rms: Double = 0
            if let ch = buffer.floatChannelData?[0] {
                let frames = Int(buffer.frameLength)
                var sum: Float = 0
                for i in 0..<frames { sum += ch[i] * ch[i] }
                rms = min(1.0, Double(sqrt(sum / max(1, Float(frames)))) * 6.0)
            }
            onAudioLevel(rms)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            // Always clean up tap and engine when start fails so microphone is never left active.
            inputNode.removeTap(onBus: 0)
            if engine.isRunning {
                engine.stop()
            }
            request.endAudio()
            throw VoiceNoteError.audioEngineStartFailed(error.localizedDescription)
        }

        let task = recognizer.recognitionTask(with: request) { result, error in
            if let result {
                let segs = result.bestTranscription.segments.map {
                    TranscriptSegment(
                        startSeconds: $0.timestamp,
                        endSeconds: $0.timestamp + max(0.2, $0.duration),
                        text: $0.substring,
                        confidence: Double($0.confidence)
                    )
                }
                onResult(
                    VoiceSpeechRecognitionUpdate(
                        text: result.bestTranscription.formattedString,
                        segments: segs,
                        isFinal: result.isFinal
                    )
                )
            }
            if let error {
                onError(error.localizedDescription)
            }
        }

        return AppleLiveSessionHandle(audioEngine: engine, request: request, task: task)
    }

    public func startFileTranscription(
        url: URL,
        localeID: String,
        requiresOnDevice: Bool,
        onResult: @escaping @Sendable (VoiceSpeechRecognitionUpdate) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) throws -> any VoiceFileTranscriptionHandle {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID)), recognizer.isAvailable else {
            throw VoiceNoteError.recognizerUnavailable(localeID: localeID)
        }
        if requiresOnDevice && !recognizer.supportsOnDeviceRecognition {
            throw VoiceNoteError.onDeviceUnsupported(localeID: localeID)
        }

        let req = SFSpeechURLRecognitionRequest(url: url)
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = true

        let task = recognizer.recognitionTask(with: req) { result, error in
            if let result {
                let segs = result.bestTranscription.segments.map {
                    TranscriptSegment(
                        startSeconds: $0.timestamp,
                        endSeconds: $0.timestamp + max(0.2, $0.duration),
                        text: $0.substring,
                        confidence: Double($0.confidence)
                    )
                }
                onResult(
                    VoiceSpeechRecognitionUpdate(
                        text: result.bestTranscription.formattedString,
                        segments: segs,
                        isFinal: result.isFinal
                    )
                )
            }
            if let error {
                onError(error.localizedDescription)
            }
        }

        return AppleFileTranscriptionHandle(task: task)
    }
}

// MARK: - VoiceNoteBroker (100% On-Device Apple Speech + AVAudioEngine)

public final class VoiceNoteBroker: @unchecked Sendable {
    public static let shared = VoiceNoteBroker()

    private struct ActiveFileJob {
        let id: UUID
        let fileName: String
        let localeID: String
        let totalDuration: Double?
        var handle: (any VoiceFileTranscriptionHandle)?
        var cancelled: Bool = false
        var finished: Bool = false
        var lastProgress: FileTranscriptionProgress
        let onProgress: (@Sendable (FileTranscriptionProgress) -> Void)?
        let completion: @Sendable (Result<VoiceTranscriptRecord, Error>) -> Void
    }

    private let lock = NSLock()
    private let finalizeQueue = DispatchQueue(label: "com.modiv.voicenote.finalize", qos: .userInitiated)
    private let driver: any VoiceNoteSpeechDriver
    private let finalizeTimeoutSeconds: Double
    private let maxHistoryCount: Int

    private var history: [VoiceTranscriptRecord] = []
    private var preservedCorruptedJSON: String?
    private var storageProtectedByCorruption: Bool = false
    private var lastTrimmedCount: Int = 0

    // Live dictation session state guarded by monotonic sessionID
    private var sessionCounter: UInt64 = 0
    private var activeLiveSessionID: UInt64?
    private var finalizingSessionID: UInt64?
    private var liveHandle: (any VoiceLiveSessionHandle)?
    private var liveStartDate: Date?
    private var liveLocaleID: String = VoiceLocaleOption.korean.rawValue
    private var liveAccumulatedText: String = ""
    private var liveRawSegments: [TranscriptSegment] = []
    private var liveOnPartial: (@Sendable (String, Double) -> Void)?
    private var liveOnError: (@Sendable (String) -> Void)?
    private var pendingFinalizeCompletion: (@Sendable (VoiceTranscriptRecord?) -> Void)?
    private var pendingFinalizeTimer: DispatchWorkItem?

    // Active file transcription jobs (cancellable + progress reporting)
    private var activeFileJobs: [UUID: ActiveFileJob] = [:]
    private var diarizationConfigStorage: SpeakerDiarizationConfig = .default

    public var groupingConfig: SubtitleGroupingConfig = .default
    public var onPersistRecords: (@Sendable (String) -> Void)?
    public var onBackupCorruptedJSON: (@Sendable (String) -> Void)?
    public var onNotice: (@Sendable (VoiceNoteNotice) -> Void)?

    public init(
        driver: any VoiceNoteSpeechDriver = AppleSpeechVoiceNoteDriver(),
        finalizeTimeoutSeconds: Double = 1.2,
        maxHistoryCount: Int = VoiceNoteStorageGuard.defaultMaxHistoryCount
    ) {
        self.driver = driver
        self.finalizeTimeoutSeconds = max(0.05, finalizeTimeoutSeconds)
        self.maxHistoryCount = max(1, maxHistoryCount)
    }

    deinit {
        teardown()
    }

    // MARK: - Records & Storage Safety

    public func records() -> [VoiceTranscriptRecord] {
        lock.lock()
        defer { lock.unlock() }
        return history
    }

    public func storageStatus() -> VoiceNoteStorageStatus {
        lock.lock()
        defer { lock.unlock() }
        return VoiceNoteStorageStatus(
            hasCorruptedBackup: preservedCorruptedJSON != nil,
            corruptedByteCount: preservedCorruptedJSON?.utf8.count ?? 0,
            lastTrimmedCount: lastTrimmedCount,
            maxHistoryCount: maxHistoryCount
        )
    }

    public func corruptedOriginalJSON() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return preservedCorruptedJSON
    }

    /// Acknowledges that the corrupted JSON has been inspected/backed up and re-enables normal persistence.
    public func acknowledgeCorruptedStorage() {
        lock.lock()
        preservedCorruptedJSON = nil
        storageProtectedByCorruption = false
        let snapshot = history
        let cb = onPersistRecords
        lock.unlock()
        persist(snapshot, via: cb)
    }

    public func addRecord(_ record: VoiceTranscriptRecord) {
        _ = addRecordWithTrimCount(record)
    }

    @discardableResult
    public func addRecordWithTrimCount(_ record: VoiceTranscriptRecord) -> Int {
        lock.lock()
        let (updated, trimmed) = VoiceNoteStorageGuard.appendRecord(record, to: history, limit: maxHistoryCount)
        history = updated
        if trimmed > 0 {
            lastTrimmedCount = trimmed
        }
        let snapshot = history
        let cb = storageProtectedByCorruption ? nil : onPersistRecords
        let noticeCB = onNotice
        let limit = maxHistoryCount
        lock.unlock()

        persist(snapshot, via: cb)
        if trimmed > 0 {
            noticeCB?(.historyTrimmed(removedCount: trimmed, limit: limit))
        }
        return trimmed
    }

    public func deleteRecord(id: UUID) {
        lock.lock()
        history.removeAll { $0.id == id }
        let snapshot = history
        let cb = storageProtectedByCorruption ? nil : onPersistRecords
        lock.unlock()
        persist(snapshot, via: cb)
    }

    @discardableResult
    public func updateRecordTitle(id: UUID, title: String) -> VoiceTranscriptRecord? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        lock.lock()
        guard let idx = history.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return nil
        }
        history[idx].title = trimmed
        let updated = history[idx]
        let snapshot = history
        let cb = storageProtectedByCorruption ? nil : onPersistRecords
        lock.unlock()
        persist(snapshot, via: cb)
        return updated
    }

    @discardableResult
    public func updateSegment(
        recordID: UUID,
        segmentID: UUID,
        text: String,
        startSeconds: Double? = nil,
        endSeconds: Double? = nil
    ) -> VoiceTranscriptRecord? {
        lock.lock()
        guard let rIdx = history.firstIndex(where: { $0.id == recordID }),
              let sIdx = history[rIdx].segments.firstIndex(where: { $0.id == segmentID }) else {
            lock.unlock()
            return nil
        }
        history[rIdx].segments[sIdx].text = text
        if let start = startSeconds {
            history[rIdx].segments[sIdx].startSeconds = max(0, start)
        }
        if let end = endSeconds {
            history[rIdx].segments[sIdx].endSeconds = max(history[rIdx].segments[sIdx].startSeconds + 0.1, end)
        }
        history[rIdx].segments = SubtitleCueBuilder.normalizeTimeline(history[rIdx].segments, minDuration: 0.1)
        history[rIdx].fullText = SubtitleCueBuilder.rebuildFullText(
            from: history[rIdx].segments,
            localeID: history[rIdx].localeID
        )
        if let lastEnd = history[rIdx].segments.last?.endSeconds {
            history[rIdx].durationSeconds = max(history[rIdx].durationSeconds, lastEnd)
        }
        let updated = history[rIdx]
        let snapshot = history
        let cb = storageProtectedByCorruption ? nil : onPersistRecords
        lock.unlock()
        persist(snapshot, via: cb)
        return updated
    }

    @discardableResult
    public func deleteSegment(recordID: UUID, segmentID: UUID) -> VoiceTranscriptRecord? {
        lock.lock()
        guard let rIdx = history.firstIndex(where: { $0.id == recordID }) else {
            lock.unlock()
            return nil
        }
        history[rIdx].segments.removeAll { $0.id == segmentID }
        history[rIdx].segments = SubtitleCueBuilder.normalizeTimeline(history[rIdx].segments, minDuration: 0.1)
        history[rIdx].fullText = SubtitleCueBuilder.rebuildFullText(
            from: history[rIdx].segments,
            localeID: history[rIdx].localeID
        )
        let updated = history[rIdx]
        let snapshot = history
        let cb = storageProtectedByCorruption ? nil : onPersistRecords
        lock.unlock()
        persist(snapshot, via: cb)
        return updated
    }

    @discardableResult
    public func insertSegment(recordID: UUID, afterSegmentID: UUID?, text: String) -> VoiceTranscriptRecord? {
        lock.lock()
        guard let rIdx = history.firstIndex(where: { $0.id == recordID }) else {
            lock.unlock()
            return nil
        }
        var segs = history[rIdx].segments
        let insertIndex: Int
        let startSec: Double
        if let afterID = afterSegmentID, let idx = segs.firstIndex(where: { $0.id == afterID }) {
            insertIndex = idx + 1
            startSec = segs[idx].endSeconds
        } else {
            insertIndex = segs.count
            startSec = segs.last?.endSeconds ?? 0
        }
        let newSeg = TranscriptSegment(startSeconds: startSec, endSeconds: startSec + 1.0, text: text, confidence: 1.0)
        segs.insert(newSeg, at: insertIndex)
        history[rIdx].segments = SubtitleCueBuilder.normalizeTimeline(segs, minDuration: 0.1)
        history[rIdx].fullText = SubtitleCueBuilder.rebuildFullText(
            from: history[rIdx].segments,
            localeID: history[rIdx].localeID
        )
        if let lastEnd = history[rIdx].segments.last?.endSeconds {
            history[rIdx].durationSeconds = max(history[rIdx].durationSeconds, lastEnd)
        }
        let updated = history[rIdx]
        let snapshot = history
        let cb = storageProtectedByCorruption ? nil : onPersistRecords
        lock.unlock()
        persist(snapshot, via: cb)
        return updated
    }

    @discardableResult
    public func regroupRecordSegments(recordID: UUID, config: SubtitleGroupingConfig? = nil) -> VoiceTranscriptRecord? {
        lock.lock()
        guard let rIdx = history.firstIndex(where: { $0.id == recordID }) else {
            lock.unlock()
            return nil
        }
        let cfg = config ?? groupingConfig
        let regrouped = SubtitleCueBuilder.group(history[rIdx].segments, localeID: history[rIdx].localeID, config: cfg)
        history[rIdx].segments = regrouped
        history[rIdx].fullText = SubtitleCueBuilder.rebuildFullText(from: regrouped, localeID: history[rIdx].localeID)
        let updated = history[rIdx]
        let snapshot = history
        let cb = storageProtectedByCorruption ? nil : onPersistRecords
        lock.unlock()
        persist(snapshot, via: cb)
        return updated
    }

    // MARK: - On-Device Speaker Diarization & Batch Rename

    public func isDiarizationEnabled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return diarizationConfigStorage.enabled
    }

    public func setDiarizationEnabled(_ enabled: Bool) {
        lock.lock()
        diarizationConfigStorage.enabled = enabled
        lock.unlock()
    }

    public func currentDiarizationConfig() -> SpeakerDiarizationConfig {
        lock.lock()
        defer { lock.unlock() }
        return diarizationConfigStorage
    }

    public func setDiarizationConfig(_ config: SpeakerDiarizationConfig) {
        lock.lock()
        diarizationConfigStorage = config
        lock.unlock()
    }

    @discardableResult
    public func estimateSpeakers(
        recordID: UUID,
        config: SpeakerDiarizationConfig? = nil
    ) -> VoiceTranscriptRecord? {
        lock.lock()
        guard let rIdx = history.firstIndex(where: { $0.id == recordID }) else {
            lock.unlock()
            return nil
        }
        var cfg = config ?? diarizationConfigStorage
        cfg.enabled = true
        let existingNames = history[rIdx].speakerNames
        let result = SpeakerDiarizer.assignSpeakers(history[rIdx].segments, config: cfg)
        history[rIdx].segments = result.segments
        var mergedNames = result.speakerNames
        for (spkID, customName) in existingNames {
            let trimmed = customName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                mergedNames[spkID] = trimmed
            }
        }
        history[rIdx].speakerNames = mergedNames
        let updated = history[rIdx]
        let snapshot = history
        let cb = storageProtectedByCorruption ? nil : onPersistRecords
        lock.unlock()
        persist(snapshot, via: cb)
        return updated
    }

    @discardableResult
    public func renameSpeaker(
        recordID: UUID,
        speakerID: String,
        newName: String
    ) -> VoiceTranscriptRecord? {
        lock.lock()
        guard let rIdx = history.firstIndex(where: { $0.id == recordID }) else {
            lock.unlock()
            return nil
        }
        history[rIdx] = SpeakerDiarizer.renameSpeaker(in: history[rIdx], speakerID: speakerID, newName: newName)
        let updated = history[rIdx]
        let snapshot = history
        let cb = storageProtectedByCorruption ? nil : onPersistRecords
        lock.unlock()
        persist(snapshot, via: cb)
        return updated
    }

    @discardableResult
    public func setSegmentSpeaker(
        recordID: UUID,
        segmentID: UUID,
        speakerID: String?
    ) -> VoiceTranscriptRecord? {
        lock.lock()
        guard let rIdx = history.firstIndex(where: { $0.id == recordID }) else {
            lock.unlock()
            return nil
        }
        history[rIdx] = SpeakerDiarizer.assignSegmentSpeaker(
            in: history[rIdx],
            segmentID: segmentID,
            speakerID: speakerID
        )
        let updated = history[rIdx]
        let snapshot = history
        let cb = storageProtectedByCorruption ? nil : onPersistRecords
        lock.unlock()
        persist(snapshot, via: cb)
        return updated
    }

    @discardableResult
    public func importRecordsJSON(_ json: String) -> VoiceNoteDecodeResult {
        let result = VoiceNoteStorageGuard.decodeRecords(from: json)
        switch result {
        case .empty:
            lock.lock()
            history = []
            preservedCorruptedJSON = nil
            storageProtectedByCorruption = false
            lock.unlock()
        case .decoded(let decoded):
            lock.lock()
            history = decoded
            preservedCorruptedJSON = nil
            storageProtectedByCorruption = false
            lock.unlock()
        case .corrupted(let originalJSON, _):
            lock.lock()
            preservedCorruptedJSON = originalJSON
            storageProtectedByCorruption = true
            let backupCB = onBackupCorruptedJSON
            let noticeCB = onNotice
            lock.unlock()
            backupCB?(originalJSON)
            noticeCB?(.corruptedStoragePreserved(byteCount: originalJSON.utf8.count))
        }
        return result
    }

    public func exportRecordsJSON() -> String {
        guard let data = try? JSONEncoder().encode(records()), let s = String(data: data, encoding: .utf8) else { return "[]" }
        return s
    }

    public func supportsOnDeviceRecognition(locale: VoiceLocaleOption) -> Bool {
        driver.supportsOnDeviceRecognition(localeID: locale.rawValue)
    }

    public func isLiveDictationActive() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeLiveSessionID != nil
    }

    // MARK: - Live Dictation (On-Device Only, Session-Guarded, Graceful Finalize)

    public func startLiveDictation(
        locale: VoiceLocaleOption,
        onPartial: @escaping @Sendable (String, Double) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) {
        // Cancel any previous live session cleanly before opening a new one.
        cancelAndCleanupLiveSession(preserveTranscript: false)

        lock.lock()
        sessionCounter += 1
        let mySession = sessionCounter
        activeLiveSessionID = mySession
        liveStartDate = Date()
        liveLocaleID = locale.rawValue
        liveAccumulatedText = ""
        liveRawSegments = []
        liveOnPartial = onPartial
        liveOnError = onError
        lock.unlock()

        driver.requestAuthorization { [weak self] auth in
            guard let self else { return }

            // Guard against stop() or newer startLiveDictation() while awaiting authorization.
            self.lock.lock()
            guard self.activeLiveSessionID == mySession else {
                self.lock.unlock()
                return
            }
            self.lock.unlock()

            guard auth == .authorized else {
                self.failLiveSession(sessionID: mySession, error: VoiceNoteError.authorizationDenied)
                return
            }

            guard self.driver.isRecognizerAvailable(localeID: locale.rawValue) else {
                self.failLiveSession(sessionID: mySession, error: VoiceNoteError.recognizerUnavailable(localeID: locale.rawValue))
                return
            }

            // Strictly enforce 100% on-device recognition; never fall back to Apple cloud servers.
            guard self.driver.supportsOnDeviceRecognition(localeID: locale.rawValue) else {
                self.failLiveSession(sessionID: mySession, error: VoiceNoteError.onDeviceUnsupported(localeID: locale.rawValue))
                return
            }

            do {
                let handle = try self.driver.startLiveSession(
                    localeID: locale.rawValue,
                    requiresOnDevice: true,
                    onAudioLevel: { [weak self] rms in
                        guard let self else { return }
                        self.lock.lock()
                        guard self.activeLiveSessionID == mySession else {
                            self.lock.unlock()
                            return
                        }
                        let curText = self.liveAccumulatedText
                        let partialCB = self.liveOnPartial
                        self.lock.unlock()
                        partialCB?(curText, rms)
                    },
                    onResult: { [weak self] update in
                        self?.handleLiveResult(sessionID: mySession, update: update)
                    },
                    onError: { [weak self] msg in
                        self?.handleLiveError(sessionID: mySession, message: msg)
                    }
                )

                self.lock.lock()
                if self.activeLiveSessionID == mySession {
                    self.liveHandle = handle
                    self.liveStartDate = Date()
                    self.lock.unlock()
                } else {
                    // Stopped or superseded while audio engine was starting.
                    self.lock.unlock()
                    handle.stopAudioInput()
                    handle.cancelTask()
                }
            } catch {
                self.failLiveSession(sessionID: mySession, error: error)
            }
        }
    }

    /// Gracefully stops microphone input (`endAudio`) and waits briefly off the main thread for
    /// final recognition results before cancelling the task so trailing words are not dropped.
    public func stopLiveDictation(
        timeoutSeconds: Double? = nil,
        completion: @escaping @Sendable (VoiceTranscriptRecord?) -> Void
    ) {
        let waitDuration = max(0.05, timeoutSeconds ?? finalizeTimeoutSeconds)

        lock.lock()
        guard let mySession = activeLiveSessionID else {
            lock.unlock()
            completion(nil)
            return
        }
        let handle = liveHandle
        activeLiveSessionID = nil

        if let handle {
            // Keep finalizingSessionID active so late isFinal callback can land.
            finalizingSessionID = mySession
            pendingFinalizeCompletion = completion

            let timer = DispatchWorkItem { [weak self] in
                self?.completeFinalizingSession(sessionID: mySession, forceCancel: true)
            }
            pendingFinalizeTimer?.cancel()
            pendingFinalizeTimer = timer
            lock.unlock()

            // Immediately stop microphone capture and flush audio without calling task.cancel() yet.
            handle.stopAudioInput()
            finalizeQueue.asyncAfter(deadline: .now() + waitDuration, execute: timer)
        } else {
            // Stopped before authorization / engine start completed.
            let record = buildLiveRecordLocked()
            clearLiveStateLocked()
            lock.unlock()
            if let record {
                addRecord(record)
            }
            completion(record)
        }
    }

    /// Synchronous stop retained for compatibility; immediately stops microphone and saves accumulated text.
    @discardableResult
    public func stopLiveDictation() -> VoiceTranscriptRecord? {
        return cancelAndCleanupLiveSession(preserveTranscript: true)
    }

    // MARK: - File Transcription (On-Device Only, Progress & Cancellation)

    public func transcribeAudioFile(
        url: URL,
        locale: VoiceLocaleOption,
        completion: @escaping @Sendable (Result<VoiceTranscriptRecord, Error>) -> Void
    ) {
        _ = transcribeAudioFile(url: url, locale: locale, onProgress: nil, completion: completion)
    }

    @discardableResult
    public func transcribeAudioFile(
        url: URL,
        locale: VoiceLocaleOption,
        onProgress: (@Sendable (FileTranscriptionProgress) -> Void)?,
        completion: @escaping @Sendable (Result<VoiceTranscriptRecord, Error>) -> Void
    ) -> UUID {
        let jobID = UUID()
        let fileName = url.lastPathComponent
        let totalDuration = driver.audioDurationSeconds(url: url)
        let initialProgress = FileTranscriptionProgress(
            jobID: jobID,
            fileName: fileName,
            state: .preparing,
            progress: 0,
            partialText: "",
            segmentCount: 0
        )

        lock.lock()
        activeFileJobs[jobID] = ActiveFileJob(
            id: jobID,
            fileName: fileName,
            localeID: locale.rawValue,
            totalDuration: totalDuration,
            handle: nil,
            cancelled: false,
            finished: false,
            lastProgress: initialProgress,
            onProgress: onProgress,
            completion: completion
        )
        lock.unlock()
        onProgress?(initialProgress)

        driver.requestAuthorization { [weak self] auth in
            guard let self else { return }

            self.lock.lock()
            guard let job = self.activeFileJobs[jobID], !job.cancelled, !job.finished else {
                self.lock.unlock()
                return
            }
            self.lock.unlock()

            guard auth == .authorized else {
                self.finishFileJob(jobID: jobID, result: .failure(VoiceNoteError.authorizationDenied))
                return
            }
            guard self.driver.isRecognizerAvailable(localeID: locale.rawValue) else {
                self.finishFileJob(jobID: jobID, result: .failure(VoiceNoteError.recognizerUnavailable(localeID: locale.rawValue)))
                return
            }
            guard self.driver.supportsOnDeviceRecognition(localeID: locale.rawValue) else {
                self.finishFileJob(jobID: jobID, result: .failure(VoiceNoteError.onDeviceUnsupported(localeID: locale.rawValue)))
                return
            }

            do {
                let handle = try self.driver.startFileTranscription(
                    url: url,
                    localeID: locale.rawValue,
                    requiresOnDevice: true,
                    onResult: { [weak self] update in
                        self?.handleFileResult(jobID: jobID, url: url, update: update)
                    },
                    onError: { [weak self] msg in
                        self?.finishFileJob(jobID: jobID, result: .failure(VoiceNoteError.recognitionFailed(msg)))
                    }
                )

                self.lock.lock()
                if var current = self.activeFileJobs[jobID], !current.cancelled, !current.finished {
                    current.handle = handle
                    let running = FileTranscriptionProgress(
                        jobID: jobID,
                        fileName: fileName,
                        state: .running,
                        progress: 0.05,
                        partialText: "",
                        segmentCount: 0
                    )
                    current.lastProgress = running
                    self.activeFileJobs[jobID] = current
                    let progCB = current.onProgress
                    self.lock.unlock()
                    progCB?(running)
                } else {
                    self.lock.unlock()
                    handle.cancel()
                }
            } catch {
                self.finishFileJob(jobID: jobID, result: .failure(error))
            }
        }

        return jobID
    }

    public func cancelFileTranscription(jobID: UUID? = nil) {
        var toCancel: [ActiveFileJob] = []
        lock.lock()
        if let jobID {
            if var job = activeFileJobs[jobID], !job.finished {
                job.cancelled = true
                job.finished = true
                activeFileJobs.removeValue(forKey: jobID)
                toCancel.append(job)
            }
        } else {
            for (id, var job) in activeFileJobs where !job.finished {
                job.cancelled = true
                job.finished = true
                activeFileJobs.removeValue(forKey: id)
                toCancel.append(job)
            }
        }
        lock.unlock()

        for job in toCancel {
            job.handle?.cancel()
            let cancelledProgress = FileTranscriptionProgress(
                jobID: job.id,
                fileName: job.fileName,
                state: .cancelled,
                progress: job.lastProgress.progress,
                partialText: job.lastProgress.partialText,
                segmentCount: job.lastProgress.segmentCount
            )
            job.onProgress?(cancelledProgress)
            job.completion(.failure(VoiceNoteError.cancelled))
        }
    }

    public func activeFileTranscriptionProgress() -> FileTranscriptionProgress? {
        lock.lock()
        defer { lock.unlock() }
        return activeFileJobs.values.first(where: { !$0.finished && !$0.cancelled })?.lastProgress
    }

    // MARK: - Lifecycle

    public func stop() {
        _ = cancelAndCleanupLiveSession(preserveTranscript: true)
        cancelFileTranscription(jobID: nil)
    }

    public func teardown() {
        _ = cancelAndCleanupLiveSession(preserveTranscript: false)
        cancelFileTranscription(jobID: nil)
        lock.lock()
        history.removeAll()
        preservedCorruptedJSON = nil
        storageProtectedByCorruption = false
        lock.unlock()
    }

    public func estimatedMemoryBytes() -> UInt64 {
        UInt64(18 * 1024 + records().count * 512)
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "voicenote.status":
            let st = storageStatus()
            return [
                "ok": true,
                "records_count": records().count,
                "on_device_ko": supportsOnDeviceRecognition(locale: .korean),
                "on_device_en": supportsOnDeviceRecognition(locale: .englishUS),
                "on_device_ja": supportsOnDeviceRecognition(locale: .japanese),
                "on_device_zh": supportsOnDeviceRecognition(locale: .chineseSimplified),
                "is_recording": isLiveDictationActive(),
                "corrupted_storage": st.hasCorruptedBackup,
                "diarization_enabled": isDiarizationEnabled()
            ]
        default:
            return ["ok": false, "error": "unknown_voicenote_command", "command": command]
        }
    }

    // MARK: - Internal Session Handlers

    private func handleLiveResult(sessionID: UInt64, update: VoiceSpeechRecognitionUpdate) {
        lock.lock()
        let isActive = (activeLiveSessionID == sessionID)
        let isFinalizing = (finalizingSessionID == sessionID)
        guard isActive || isFinalizing else {
            lock.unlock()
            return
        }

        liveAccumulatedText = update.text
        liveRawSegments = update.segments
        let partialCB = isActive ? liveOnPartial : nil
        lock.unlock()

        partialCB?(update.text, 0.25)

        if isFinalizing && update.isFinal {
            completeFinalizingSession(sessionID: sessionID, forceCancel: false)
        }
    }

    private func handleLiveError(sessionID: UInt64, message: String) {
        lock.lock()
        if finalizingSessionID == sessionID {
            lock.unlock()
            completeFinalizingSession(sessionID: sessionID, forceCancel: true)
            return
        }
        guard activeLiveSessionID == sessionID else {
            lock.unlock()
            return
        }

        // Preserve any transcript accumulated before the error, and immediately shut down mic.
        let preserved = buildLiveRecordLocked()
        let handle = liveHandle
        let errorCB = liveOnError
        let noticeCB = onNotice
        clearLiveStateLocked()
        lock.unlock()

        handle?.stopAudioInput()
        handle?.cancelTask()

        if let preserved {
            addRecord(preserved)
            noticeCB?(.partialTranscriptPreserved(recordID: preserved.id))
        }
        errorCB?(message)
    }

    private func failLiveSession(sessionID: UInt64, error: Error) {
        lock.lock()
        guard activeLiveSessionID == sessionID else {
            lock.unlock()
            return
        }
        let handle = liveHandle
        let errorCB = liveOnError
        clearLiveStateLocked()
        lock.unlock()

        handle?.stopAudioInput()
        handle?.cancelTask()
        errorCB?(error.localizedDescription)
    }

    private func completeFinalizingSession(sessionID: UInt64, forceCancel: Bool) {
        lock.lock()
        guard finalizingSessionID == sessionID else {
            lock.unlock()
            return
        }
        let handle = liveHandle
        let completion = pendingFinalizeCompletion
        let timer = pendingFinalizeTimer
        let record = buildLiveRecordLocked()
        clearLiveStateLocked()
        lock.unlock()

        timer?.cancel()
        if forceCancel {
            handle?.cancelTask()
        } else {
            handle?.finishTask()
        }

        if let record {
            addRecord(record)
        }
        completion?(record)
    }

    @discardableResult
    private func cancelAndCleanupLiveSession(preserveTranscript: Bool) -> VoiceTranscriptRecord? {
        lock.lock()
        let hasLive = (activeLiveSessionID != nil || finalizingSessionID != nil || liveHandle != nil)
        let record = (preserveTranscript && hasLive) ? buildLiveRecordLocked() : nil
        let handle = liveHandle
        let completion = pendingFinalizeCompletion
        let timer = pendingFinalizeTimer
        clearLiveStateLocked()
        lock.unlock()

        timer?.cancel()
        handle?.stopAudioInput()
        handle?.cancelTask()

        if let record {
            addRecord(record)
        }
        completion?(record)
        return record
    }

    private func buildLiveRecordLocked() -> VoiceTranscriptRecord? {
        let text = liveAccumulatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let started = liveStartDate ?? Date()
        let loc = liveLocaleID
        let grouped = SubtitleCueBuilder.group(liveRawSegments, localeID: loc, config: groupingConfig)
        let diarized = SpeakerDiarizer.assignSpeakers(grouped, config: diarizationConfigStorage)
        let finalSegments = diarized.segments
        let dur = max(1.0, max(Date().timeIntervalSince(started), finalSegments.last?.endSeconds ?? 0))
        let finalText = finalSegments.isEmpty ? text : SubtitleCueBuilder.rebuildFullText(from: finalSegments, localeID: loc)
        return VoiceTranscriptRecord(
            title: "VoiceNote \(SubtitleFormatter.formatShortMMSS(dur))",
            localeID: loc,
            sourceKind: "live",
            durationSeconds: dur,
            segments: finalSegments,
            fullText: finalText.isEmpty ? text : finalText,
            speakerNames: diarized.speakerNames
        )
    }

    private func clearLiveStateLocked() {
        activeLiveSessionID = nil
        finalizingSessionID = nil
        liveHandle = nil
        liveStartDate = nil
        liveAccumulatedText = ""
        liveRawSegments = []
        liveOnPartial = nil
        liveOnError = nil
        pendingFinalizeCompletion = nil
        pendingFinalizeTimer = nil
    }

    private func handleFileResult(jobID: UUID, url: URL, update: VoiceSpeechRecognitionUpdate) {
        lock.lock()
        guard var job = activeFileJobs[jobID], !job.cancelled, !job.finished else {
            lock.unlock()
            return
        }

        let lastEnd = update.segments.last?.endSeconds ?? 0
        let computedProgress: Double?
        if update.isFinal {
            computedProgress = 1.0
        } else if let total = job.totalDuration, total > 0 {
            computedProgress = min(0.98, max(0.05, lastEnd / total))
        } else {
            computedProgress = nil
        }

        let prog = FileTranscriptionProgress(
            jobID: jobID,
            fileName: job.fileName,
            state: update.isFinal ? .completed : .running,
            progress: computedProgress,
            partialText: update.text,
            segmentCount: update.segments.count
        )
        job.lastProgress = prog
        activeFileJobs[jobID] = job
        let progCB = job.onProgress
        let locID = job.localeID
        let cfg = groupingConfig
        let diarCfg = diarizationConfigStorage
        lock.unlock()

        progCB?(prog)

        if update.isFinal {
            let grouped = SubtitleCueBuilder.group(update.segments, localeID: locID, config: cfg)
            let diarized = SpeakerDiarizer.assignSpeakers(grouped, config: diarCfg)
            let finalSegments = diarized.segments
            let dur = max(1.0, max(job.totalDuration ?? 0, finalSegments.last?.endSeconds ?? 0))
            let fullText = update.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? SubtitleCueBuilder.rebuildFullText(from: finalSegments, localeID: locID)
                : update.text
            let rec = VoiceTranscriptRecord(
                title: url.deletingPathExtension().lastPathComponent,
                localeID: locID,
                sourceKind: "file",
                durationSeconds: dur,
                segments: finalSegments,
                fullText: fullText,
                speakerNames: diarized.speakerNames
            )
            addRecord(rec)
            finishFileJob(jobID: jobID, result: .success(rec))
        }
    }

    private func finishFileJob(jobID: UUID, result: Result<VoiceTranscriptRecord, Error>) {
        lock.lock()
        guard var job = activeFileJobs[jobID], !job.finished else {
            lock.unlock()
            return
        }
        job.finished = true
        activeFileJobs.removeValue(forKey: jobID)
        lock.unlock()

        if case .failure = result {
            let failed = FileTranscriptionProgress(
                jobID: job.id,
                fileName: job.fileName,
                state: .failed,
                progress: job.lastProgress.progress,
                partialText: job.lastProgress.partialText,
                segmentCount: job.lastProgress.segmentCount
            )
            job.onProgress?(failed)
        }
        job.completion(result)
    }

    private func persist(_ snapshot: [VoiceTranscriptRecord], via cb: (@Sendable (String) -> Void)?) {
        guard let cb, let data = try? JSONEncoder().encode(snapshot), let json = String(data: data, encoding: .utf8) else { return }
        cb(json)
    }
}
