import Foundation

// MARK: - Subtitle Grouping & Timeline Normalization (Pure Logic)

public struct SubtitleGroupingConfig: Sendable, Equatable {
    public var maxPauseSeconds: Double
    public var maxDurationSeconds: Double
    public var maxCharactersLatin: Int
    public var maxCharactersCJK: Int
    public var minCueDurationSeconds: Double

    public static let `default` = SubtitleGroupingConfig()

    public init(
        maxPauseSeconds: Double = 0.7,
        maxDurationSeconds: Double = 5.5,
        maxCharactersLatin: Int = 42,
        maxCharactersCJK: Int = 22,
        minCueDurationSeconds: Double = 0.2
    ) {
        self.maxPauseSeconds = max(0.1, maxPauseSeconds)
        self.maxDurationSeconds = max(1.0, maxDurationSeconds)
        self.maxCharactersLatin = max(10, maxCharactersLatin)
        self.maxCharactersCJK = max(6, maxCharactersCJK)
        self.minCueDurationSeconds = max(0.05, minCueDurationSeconds)
    }
}

public enum SubtitleCueBuilder {
    private static let sentenceEndings: Set<Character> = [".", "?", "!", "。", "？", "！"]
    private static let noLeadingSpaceChars: Set<Character> = [".", ",", "!", "?", ";", ":", "…", ")", "]", "}", "。", "、", "，", "！", "？", "」", "』", "）"]

    public static func isCJKLocale(_ localeID: String) -> Bool {
        let lower = localeID.lowercased()
        return lower.hasPrefix("ko") || lower.hasPrefix("ja") || lower.hasPrefix("zh")
    }

    public static func usesCompactCJKSpacing(localeID: String) -> Bool {
        let lower = localeID.lowercased()
        return lower.hasPrefix("ja") || lower.hasPrefix("zh")
    }

    public static func containsCJK(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0xAC00...0xD7AF).contains(v) // Hangul Syllables
                || (0x1100...0x11FF).contains(v) // Hangul Jamo
                || (0x3040...0x309F).contains(v) // Hiragana
                || (0x30A0...0x30FF).contains(v) // Katakana
                || (0x4E00...0x9FFF).contains(v) // CJK Unified Ideographs
                || (0x3400...0x4DBF).contains(v) {
                return true
            }
        }
        return false
    }

    /// Groups word-level or raw segments into readable subtitle cues based on pause, character budget,
    /// and maximum cue duration, guaranteeing monotonic non-overlapping timestamps.
    public static func group(
        _ rawSegments: [TranscriptSegment],
        localeID: String,
        config: SubtitleGroupingConfig = .default
    ) -> [TranscriptSegment] {
        let cleaned: [(index: Int, seg: TranscriptSegment, trimmed: String)] = rawSegments.enumerated().compactMap { idx, seg in
            let t = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return nil }
            return (idx, seg, t)
        }
        guard !cleaned.isEmpty else { return [] }

        let sorted = cleaned.sorted { lhs, rhs in
            if lhs.seg.startSeconds != rhs.seg.startSeconds {
                return lhs.seg.startSeconds < rhs.seg.startSeconds
            }
            return lhs.index < rhs.index
        }

        let compactSpacing = usesCompactCJKSpacing(localeID: localeID)
        let localeIsCJK = isCJKLocale(localeID)

        var cues: [TranscriptSegment] = []
        var curText = ""
        var curStart: Double = 0
        var curEnd: Double = 0
        var curConfSum: Double = 0
        var curTokenCount: Int = 0
        var curSpeakerID: String?

        func flushCurrent() {
            guard curTokenCount > 0, !curText.isEmpty else { return }
            let avgConf = curConfSum / Double(curTokenCount)
            cues.append(
                TranscriptSegment(
                    startSeconds: curStart,
                    endSeconds: max(curStart + config.minCueDurationSeconds, curEnd),
                    text: curText,
                    confidence: avgConf,
                    speakerID: curSpeakerID
                )
            )
            curText = ""
            curStart = 0
            curEnd = 0
            curConfSum = 0
            curTokenCount = 0
            curSpeakerID = nil
        }

        for item in sorted {
            let token = item.trimmed
            let tokStart = max(0, item.seg.startSeconds)
            let tokEnd = max(tokStart, item.seg.endSeconds)

            if curTokenCount == 0 {
                curText = token
                curStart = tokStart
                curEnd = tokEnd
                curConfSum = item.seg.confidence
                curTokenCount = 1
                curSpeakerID = item.seg.speakerID
                continue
            }

            let pause = tokStart - curEnd
            let candidate = joinTokens(curText, token, compactSpacing: compactSpacing)
            let isCJK = localeIsCJK || containsCJK(candidate)
            let charLimit = isCJK ? config.maxCharactersCJK : config.maxCharactersLatin
            let candidateDuration = max(curEnd, tokEnd) - curStart
            let endedSentence = curText.last.map { sentenceEndings.contains($0) } ?? false

            let speakerChanged = (curSpeakerID != nil || item.seg.speakerID != nil) && curSpeakerID != item.seg.speakerID
            let shouldSplit =
                speakerChanged
                || pause >= config.maxPauseSeconds
                || candidate.count > charLimit
                || candidateDuration > config.maxDurationSeconds
                || (endedSentence && (curText.count >= max(6, charLimit / 3) || pause >= 0.2))

            if shouldSplit {
                flushCurrent()
                curText = token
                curStart = tokStart
                curEnd = tokEnd
                curConfSum = item.seg.confidence
                curTokenCount = 1
                curSpeakerID = item.seg.speakerID
            } else {
                curText = candidate
                curEnd = max(curEnd, tokEnd)
                curConfSum += item.seg.confidence
                curTokenCount += 1
            }
        }
        flushCurrent()

        return normalizeTimeline(cues, minDuration: config.minCueDurationSeconds)
    }

    /// Ensures all cues have non-negative, monotonic, non-overlapping timestamps (`0 <= start < end` and `prev.end <= next.start`).
    public static func normalizeTimeline(
        _ segments: [TranscriptSegment],
        minDuration: Double = 0.2
    ) -> [TranscriptSegment] {
        guard !segments.isEmpty else { return [] }
        let safeMin = max(0.05, minDuration)
        let indexed = segments.enumerated().sorted { lhs, rhs in
            if lhs.element.startSeconds != rhs.element.startSeconds {
                return lhs.element.startSeconds < rhs.element.startSeconds
            }
            return lhs.offset < rhs.offset
        }.map(\.element)

        var result: [TranscriptSegment] = []
        result.reserveCapacity(indexed.count)
        var cursor: Double = 0

        for i in 0..<indexed.count {
            let seg = indexed[i]
            let start = max(0, max(cursor, seg.startSeconds))
            let rawEnd = max(seg.endSeconds, start + safeMin)

            var end = rawEnd
            if i + 1 < indexed.count {
                let nextOrigStart = max(0, indexed[i + 1].startSeconds)
                if nextOrigStart > start + 0.05, end > nextOrigStart {
                    end = max(start + min(safeMin, nextOrigStart - start), nextOrigStart)
                }
            }
            if end <= start {
                end = start + safeMin
            }

            result.append(
                TranscriptSegment(
                    id: seg.id,
                    startSeconds: start,
                    endSeconds: end,
                    text: seg.text,
                    confidence: seg.confidence,
                    speakerID: seg.speakerID
                )
            )
            cursor = end
        }
        return result
    }

    public static func rebuildFullText(from segments: [TranscriptSegment], localeID: String) -> String {
        let texts = segments.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !texts.isEmpty else { return "" }
        if usesCompactCJKSpacing(localeID: localeID) {
            return texts.joined(separator: "\n")
        }
        return texts.joined(separator: " ")
    }

    private static func joinTokens(_ left: String, _ right: String, compactSpacing: Bool) -> String {
        guard let first = right.first else { return left }
        if noLeadingSpaceChars.contains(first) {
            return left + right
        }
        if compactSpacing {
            let leftIsASCIIWord = left.last.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false
            let rightIsASCIIWord = first.isASCII && (first.isLetter || first.isNumber)
            if leftIsASCIIWord && rightIsASCIIWord {
                return left + " " + right
            }
            return left + right
        }
        return left + " " + right
    }
}

// MARK: - Storage Guard & History Trimming

public enum VoiceNoteDecodeResult: Sendable, Equatable {
    case empty
    case decoded([VoiceTranscriptRecord])
    case corrupted(originalJSON: String, reason: String)
}

public enum VoiceNoteStorageGuard {
    public static let defaultMaxHistoryCount = 50

    public static func decodeRecords(from json: String) -> VoiceNoteDecodeResult {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        guard let data = json.data(using: .utf8) else {
            return .corrupted(originalJSON: json, reason: "invalid_utf8")
        }
        do {
            let decoded = try JSONDecoder().decode([VoiceTranscriptRecord].self, from: data)
            return .decoded(decoded)
        } catch {
            return .corrupted(originalJSON: json, reason: error.localizedDescription)
        }
    }

    public static func appendRecord(
        _ record: VoiceTranscriptRecord,
        to history: [VoiceTranscriptRecord],
        limit: Int = defaultMaxHistoryCount
    ) -> (updated: [VoiceTranscriptRecord], trimmedCount: Int) {
        let safeLimit = max(1, limit)
        var next = history
        next.insert(record, at: 0)
        if next.count > safeLimit {
            let trimmed = next.count - safeLimit
            next = Array(next.prefix(safeLimit))
            return (next, trimmed)
        }
        return (next, 0)
    }
}

// MARK: - Errors, Notices & File Transcription Progress

public enum VoiceNoteError: Error, LocalizedError, Sendable, Equatable {
    case authorizationDenied
    case recognizerUnavailable(localeID: String)
    case onDeviceUnsupported(localeID: String)
    case audioEngineStartFailed(String)
    case recognitionFailed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .authorizationDenied:
            return "Speech recognition permission is required."
        case .recognizerUnavailable(let localeID):
            return "Speech recognizer is unavailable for \(localeID)."
        case .onDeviceUnsupported(let localeID):
            return "On-device speech recognition is not supported for \(localeID). Cloud fallback is disabled."
        case .audioEngineStartFailed(let detail):
            return "Audio engine failed to start: \(detail)"
        case .recognitionFailed(let detail):
            return detail
        case .cancelled:
            return "Transcription cancelled."
        }
    }
}

public enum VoiceNoteNotice: Sendable, Equatable {
    case corruptedStoragePreserved(byteCount: Int)
    case historyTrimmed(removedCount: Int, limit: Int)
    case partialTranscriptPreserved(recordID: UUID)
}

public struct VoiceNoteStorageStatus: Sendable, Equatable {
    public let hasCorruptedBackup: Bool
    public let corruptedByteCount: Int
    public let lastTrimmedCount: Int
    public let maxHistoryCount: Int

    public init(
        hasCorruptedBackup: Bool = false,
        corruptedByteCount: Int = 0,
        lastTrimmedCount: Int = 0,
        maxHistoryCount: Int = VoiceNoteStorageGuard.defaultMaxHistoryCount
    ) {
        self.hasCorruptedBackup = hasCorruptedBackup
        self.corruptedByteCount = corruptedByteCount
        self.lastTrimmedCount = lastTrimmedCount
        self.maxHistoryCount = maxHistoryCount
    }
}

public enum FileTranscriptionState: String, Sendable, Equatable {
    case preparing
    case running
    case completed
    case cancelled
    case failed
}

public struct FileTranscriptionProgress: Sendable, Equatable {
    public let jobID: UUID
    public let fileName: String
    public let state: FileTranscriptionState
    public let progress: Double?
    public let partialText: String
    public let segmentCount: Int

    public init(
        jobID: UUID,
        fileName: String,
        state: FileTranscriptionState,
        progress: Double? = nil,
        partialText: String = "",
        segmentCount: Int = 0
    ) {
        self.jobID = jobID
        self.fileName = fileName
        self.state = state
        self.progress = progress
        self.partialText = partialText
        self.segmentCount = segmentCount
    }
}

// MARK: - Injectable Speech Driver Boundary (Testable without Mic / Permission Prompts)

public enum VoiceSpeechAuthStatus: Sendable, Equatable {
    case authorized
    case denied
    case restricted
    case notDetermined
}

public struct VoiceSpeechRecognitionUpdate: Sendable, Equatable {
    public let text: String
    public let segments: [TranscriptSegment]
    public let isFinal: Bool

    public init(text: String, segments: [TranscriptSegment], isFinal: Bool) {
        self.text = text
        self.segments = segments
        self.isFinal = isFinal
    }
}

public protocol VoiceLiveSessionHandle: AnyObject, Sendable {
    /// Stops microphone capture and signals end-of-audio so final recognition can flush.
    func stopAudioInput()
    /// Requests normal completion of the recognition task.
    func finishTask()
    /// Force-cancels the recognition task.
    func cancelTask()
}

public protocol VoiceFileTranscriptionHandle: AnyObject, Sendable {
    func cancel()
}

public protocol VoiceNoteSpeechDriver: AnyObject, Sendable {
    func requestAuthorization(_ completion: @escaping @Sendable (VoiceSpeechAuthStatus) -> Void)
    func supportsOnDeviceRecognition(localeID: String) -> Bool
    func isRecognizerAvailable(localeID: String) -> Bool
    func audioDurationSeconds(url: URL) -> Double?
    func startLiveSession(
        localeID: String,
        requiresOnDevice: Bool,
        onAudioLevel: @escaping @Sendable (Double) -> Void,
        onResult: @escaping @Sendable (VoiceSpeechRecognitionUpdate) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) throws -> any VoiceLiveSessionHandle
    func startFileTranscription(
        url: URL,
        localeID: String,
        requiresOnDevice: Bool,
        onResult: @escaping @Sendable (VoiceSpeechRecognitionUpdate) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) throws -> any VoiceFileTranscriptionHandle
}
