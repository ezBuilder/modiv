import Foundation

// MARK: - On-Device Silence/Gap Speaker Diarization (Pure Logic, Zero Network)

public struct SpeakerDiarizationConfig: Sendable, Equatable {
    public var enabled: Bool
    public var turnGapSeconds: Double
    public var minTurnDurationSeconds: Double
    public var maxSpeakers: Int

    public static let `default` = SpeakerDiarizationConfig()

    public init(
        enabled: Bool = true,
        turnGapSeconds: Double = 1.4,
        minTurnDurationSeconds: Double = 0.6,
        maxSpeakers: Int = 4
    ) {
        self.enabled = enabled
        self.turnGapSeconds = max(0.3, turnGapSeconds)
        self.minTurnDurationSeconds = max(0.1, minTurnDurationSeconds)
        self.maxSpeakers = max(2, min(8, maxSpeakers))
    }
}

public enum SpeakerDiarizer {
    public static func defaultSpeakerID(index: Int) -> String {
        let safeIndex = max(0, index)
        return "speaker_\(safeIndex + 1)"
    }

    public static func speakerNumber(from speakerID: String) -> Int? {
        guard speakerID.hasPrefix("speaker_") else { return nil }
        let suffix = speakerID.dropFirst("speaker_".count)
        guard let num = Int(suffix), num >= 1 else { return nil }
        return num
    }

    public static func defaultDisplayName(for speakerID: String) -> String {
        if let num = speakerNumber(from: speakerID) {
            return "Speaker \(num)"
        }
        return speakerID
    }

    public static func displayName(
        for speakerID: String?,
        in speakerNames: [String: String]
    ) -> String? {
        guard let rawID = speakerID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawID.isEmpty else {
            return nil
        }
        if let custom = speakerNames[rawID]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        return defaultDisplayName(for: rawID)
    }

    public static func orderedSpeakerIDs(in record: VoiceTranscriptRecord) -> [String] {
        var seen: Set<String> = []
        var ordered: [String] = []
        for seg in record.segments {
            guard let id = seg.speakerID?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !id.isEmpty,
                  seen.insert(id).inserted else {
                continue
            }
            ordered.append(id)
        }
        return ordered
    }

    /// Assigns speaker IDs purely from silence gaps and utterance duration on-device.
    /// No external network requests or paid APIs are used.
    public static func assignSpeakers(
        _ segments: [TranscriptSegment],
        config: SpeakerDiarizationConfig = .default
    ) -> (segments: [TranscriptSegment], speakerNames: [String: String]) {
        guard config.enabled, !segments.isEmpty else {
            return (segments, [:])
        }

        let sorted = segments.enumerated().sorted { lhs, rhs in
            if lhs.element.startSeconds != rhs.element.startSeconds {
                return lhs.element.startSeconds < rhs.element.startSeconds
            }
            return lhs.offset < rhs.offset
        }.map(\.element)

        let strongGap = config.turnGapSeconds * 1.8
        let maxSpeakers = max(2, config.maxSpeakers)

        var currentIndex = 0
        var seenSpeakerCount = 1
        var currentTurnStart = sorted[0].startSeconds
        var prevEnd = sorted[0].endSeconds

        var assigned: [TranscriptSegment] = []
        assigned.reserveCapacity(sorted.count)
        var names: [String: String] = [:]

        for (i, seg) in sorted.enumerated() {
            if i > 0 {
                let gap = seg.startSeconds - prevEnd
                let currentTurnDuration = prevEnd - currentTurnStart

                if gap >= strongGap && seenSpeakerCount < maxSpeakers {
                    currentIndex = seenSpeakerCount
                    seenSpeakerCount += 1
                    currentTurnStart = seg.startSeconds
                } else if gap >= config.turnGapSeconds && currentTurnDuration >= config.minTurnDurationSeconds {
                    let poolSize = max(2, seenSpeakerCount)
                    currentIndex = (currentIndex + 1) % poolSize
                    seenSpeakerCount = max(seenSpeakerCount, currentIndex + 1)
                    currentTurnStart = seg.startSeconds
                } else if gap >= config.turnGapSeconds * 1.5 {
                    let poolSize = max(2, seenSpeakerCount)
                    currentIndex = (currentIndex + 1) % poolSize
                    seenSpeakerCount = max(seenSpeakerCount, currentIndex + 1)
                    currentTurnStart = seg.startSeconds
                }
            }

            let spkID = defaultSpeakerID(index: currentIndex)
            if names[spkID] == nil {
                names[spkID] = defaultDisplayName(for: spkID)
            }

            assigned.append(
                TranscriptSegment(
                    id: seg.id,
                    startSeconds: seg.startSeconds,
                    endSeconds: seg.endSeconds,
                    text: seg.text,
                    confidence: seg.confidence,
                    speakerID: spkID
                )
            )
            prevEnd = max(prevEnd, seg.endSeconds)
        }

        return (assigned, names)
    }

    public static func renameSpeaker(
        in record: VoiceTranscriptRecord,
        speakerID: String,
        newName: String
    ) -> VoiceTranscriptRecord {
        var next = record
        let trimmedID = speakerID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { return record }

        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        next.speakerNames[trimmedID] = trimmedName.isEmpty
            ? defaultDisplayName(for: trimmedID)
            : trimmedName
        return next
    }

    public static func assignSegmentSpeaker(
        in record: VoiceTranscriptRecord,
        segmentID: UUID,
        speakerID: String?
    ) -> VoiceTranscriptRecord {
        var next = record
        guard let idx = next.segments.firstIndex(where: { $0.id == segmentID }) else {
            return record
        }
        let normalized = speakerID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalID = (normalized?.isEmpty == false) ? normalized : nil
        next.segments[idx].speakerID = finalID
        if let finalID, next.speakerNames[finalID] == nil {
            next.speakerNames[finalID] = defaultDisplayName(for: finalID)
        }
        return next
    }

    public static func applySpeakerLabel(
        text: String,
        speakerID: String?,
        speakerNames: [String: String],
        format: SubtitleExportFormat
    ) -> String {
        guard let name = displayName(for: speakerID, in: speakerNames) else {
            return text
        }
        switch format {
        case .vtt:
            return "<v \(name)>\(text)"
        case .srt, .plainText:
            return "\(name): \(text)"
        case .markdown:
            return "**\(name):** \(text)"
        }
    }
}
