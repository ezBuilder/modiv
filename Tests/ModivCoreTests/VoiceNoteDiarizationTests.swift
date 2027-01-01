import Foundation
import ModivBrokers
import ModivCore
import XCTest

final class VoiceNoteDiarizationTests: XCTestCase {
    func testAssignSpeakersAlternatesOnSilenceGapAndIntroducesSpeakerOnLongPause() {
        let segments = [
            TranscriptSegment(startSeconds: 0.0, endSeconds: 1.5, text: "Hello everyone."),
            TranscriptSegment(startSeconds: 1.8, endSeconds: 3.0, text: "Let us begin."),
            TranscriptSegment(startSeconds: 4.7, endSeconds: 6.2, text: "Thanks for joining."),
            TranscriptSegment(startSeconds: 8.0, endSeconds: 9.5, text: "Happy to be here."),
            TranscriptSegment(startSeconds: 12.6, endSeconds: 14.0, text: "One quick note.")
        ]

        let cfg = SpeakerDiarizationConfig(
            enabled: true,
            turnGapSeconds: 1.4,
            minTurnDurationSeconds: 0.6,
            maxSpeakers: 4
        )
        let result = SpeakerDiarizer.assignSpeakers(segments, config: cfg)

        XCTAssertEqual(result.segments.count, 5)
        XCTAssertEqual(result.segments[0].speakerID, "speaker_1")
        XCTAssertEqual(result.segments[1].speakerID, "speaker_1")
        XCTAssertEqual(result.segments[2].speakerID, "speaker_2")
        XCTAssertEqual(result.segments[3].speakerID, "speaker_1")
        XCTAssertEqual(result.segments[4].speakerID, "speaker_3")
        XCTAssertEqual(result.speakerNames["speaker_1"], "Speaker 1")
        XCTAssertEqual(result.speakerNames["speaker_2"], "Speaker 2")
        XCTAssertEqual(result.speakerNames["speaker_3"], "Speaker 3")
    }

    func testAssignSpeakersDisabledLeavesSegmentsUntouched() {
        let segments = [
            TranscriptSegment(startSeconds: 0.0, endSeconds: 1.0, text: "One."),
            TranscriptSegment(startSeconds: 3.0, endSeconds: 4.0, text: "Two.")
        ]
        let cfg = SpeakerDiarizationConfig(enabled: false)
        let result = SpeakerDiarizer.assignSpeakers(segments, config: cfg)

        XCTAssertEqual(result.segments, segments)
        XCTAssertTrue(result.speakerNames.isEmpty)
        XCTAssertNil(result.segments[0].speakerID)
        XCTAssertNil(result.segments[1].speakerID)
    }

    func testRenameSpeakerBatchAndBlankFallback() {
        let seg1 = TranscriptSegment(startSeconds: 0.0, endSeconds: 1.2, text: "First", speakerID: "speaker_1")
        let seg2 = TranscriptSegment(startSeconds: 2.8, endSeconds: 4.0, text: "Second", speakerID: "speaker_2")
        let seg3 = TranscriptSegment(startSeconds: 5.8, endSeconds: 7.0, text: "Third", speakerID: "speaker_1")
        let rec = VoiceTranscriptRecord(
            title: "Interview",
            localeID: "en-US",
            sourceKind: "file",
            durationSeconds: 7.0,
            segments: [seg1, seg2, seg3],
            fullText: "First Second Third",
            speakerNames: ["speaker_1": "Speaker 1", "speaker_2": "Speaker 2"]
        )

        let renamed = SpeakerDiarizer.renameSpeaker(in: rec, speakerID: "speaker_1", newName: "  Alice  ")
        XCTAssertEqual(SpeakerDiarizer.displayName(for: "speaker_1", in: renamed.speakerNames), "Alice")
        XCTAssertEqual(SpeakerDiarizer.displayName(for: "speaker_2", in: renamed.speakerNames), "Speaker 2")

        let reset = SpeakerDiarizer.renameSpeaker(in: renamed, speakerID: "speaker_1", newName: "   ")
        XCTAssertEqual(SpeakerDiarizer.displayName(for: "speaker_1", in: reset.speakerNames), "Speaker 1")
    }

    func testAssignSegmentSpeakerUpdatesSingleCueAndRegistersDefaultName() {
        let seg1 = TranscriptSegment(startSeconds: 0.0, endSeconds: 1.0, text: "A", speakerID: "speaker_1")
        let seg2 = TranscriptSegment(startSeconds: 1.1, endSeconds: 2.0, text: "B", speakerID: "speaker_1")
        let rec = VoiceTranscriptRecord(
            title: "Meeting",
            localeID: "en-US",
            sourceKind: "live",
            durationSeconds: 2.0,
            segments: [seg1, seg2],
            fullText: "A B",
            speakerNames: ["speaker_1": "Host"]
        )

        let updated = SpeakerDiarizer.assignSegmentSpeaker(in: rec, segmentID: seg2.id, speakerID: "speaker_2")
        XCTAssertEqual(updated.segments[0].speakerID, "speaker_1")
        XCTAssertEqual(updated.segments[1].speakerID, "speaker_2")
        XCTAssertEqual(updated.speakerNames["speaker_2"], "Speaker 2")
    }

    func testLegacyRecordJSONDecodesWithoutSpeakerFields() throws {
        let legacyJSON = """
        [
          {
            "id": "11111111-1111-1111-1111-111111111111",
            "title": "Legacy",
            "localeID": "ko-KR",
            "sourceKind": "live",
            "createdAt": 0,
            "durationSeconds": 4.2,
            "segments": [
              {
                "id": "22222222-2222-2222-2222-222222222222",
                "startSeconds": 0.0,
                "endSeconds": 2.0,
                "text": "안녕하세요",
                "confidence": 0.95
              }
            ],
            "fullText": "안녕하세요"
          }
        ]
        """
        let decoded = try JSONDecoder().decode([VoiceTranscriptRecord].self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.count, 1)
        XCTAssertTrue(decoded[0].speakerNames.isEmpty)
        XCTAssertNil(decoded[0].segments[0].speakerID)
    }

    func testSubtitleGroupingSplitsOnSpeakerBoundaryAndPreservesSpeakerID() {
        let raw = [
            TranscriptSegment(startSeconds: 0.0, endSeconds: 0.4, text: "Hi", speakerID: "speaker_1"),
            TranscriptSegment(startSeconds: 0.45, endSeconds: 0.9, text: "there", speakerID: "speaker_1"),
            TranscriptSegment(startSeconds: 0.95, endSeconds: 1.4, text: "Hello", speakerID: "speaker_2")
        ]
        let cues = SubtitleCueBuilder.group(raw, localeID: "en-US")
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].text, "Hi there")
        XCTAssertEqual(cues[0].speakerID, "speaker_1")
        XCTAssertEqual(cues[1].text, "Hello")
        XCTAssertEqual(cues[1].speakerID, "speaker_2")
    }

    func testSubtitleExportWithAndWithoutSpeakerTags() {
        let seg1 = TranscriptSegment(startSeconds: 0.0, endSeconds: 1.5, text: "Welcome", speakerID: "speaker_1")
        let seg2 = TranscriptSegment(startSeconds: 3.2, endSeconds: 4.8, text: "Thank you", speakerID: "speaker_2")
        let rec = VoiceTranscriptRecord(
            title: "Demo",
            localeID: "en-US",
            sourceKind: "file",
            durationSeconds: 4.8,
            segments: [seg1, seg2],
            fullText: "Welcome Thank you",
            speakerNames: ["speaker_1": "Alice", "speaker_2": "Bob"]
        )

        let srtNoTags = SubtitleFormatter.export(rec, format: .srt)
        XCTAssertFalse(srtNoTags.contains("Alice:"))
        XCTAssertTrue(srtNoTags.contains("Welcome"))

        let srtTags = SubtitleFormatter.export(rec, format: .srt, includeSpeakerLabels: true)
        XCTAssertTrue(srtTags.contains("Alice: Welcome"))
        XCTAssertTrue(srtTags.contains("Bob: Thank you"))

        let vttTags = SubtitleFormatter.export(rec, format: .vtt, includeSpeakerLabels: true)
        XCTAssertTrue(vttTags.hasPrefix("WEBVTT\n\n"))
        XCTAssertTrue(vttTags.contains("<v Alice>Welcome"))
        XCTAssertTrue(vttTags.contains("<v Bob>Thank you"))

        let mdTags = SubtitleFormatter.export(rec, format: .markdown, includeSpeakerLabels: true)
        XCTAssertTrue(mdTags.contains("**Alice:** Welcome"))
        XCTAssertTrue(mdTags.contains("**Bob:** Thank you"))

        let txtTags = SubtitleFormatter.export(rec, format: .plainText, includeSpeakerLabels: true)
        XCTAssertEqual(txtTags, "Alice: Welcome\nBob: Thank you")
    }

    func testBrokerDiarizationToggleEstimateAndRename() {
        let broker = VoiceNoteBroker()
        defer { broker.teardown() }

        XCTAssertTrue(broker.isDiarizationEnabled())
        broker.setDiarizationEnabled(false)
        XCTAssertFalse(broker.isDiarizationEnabled())

        let status = broker.execute(command: "voicenote.status", arguments: [:])
        XCTAssertEqual(status["diarization_enabled"] as? Bool, false)

        let seg1 = TranscriptSegment(startSeconds: 0.0, endSeconds: 1.2, text: "First line")
        let seg2 = TranscriptSegment(startSeconds: 3.1, endSeconds: 4.5, text: "Second line")
        let rec = VoiceTranscriptRecord(
            title: "Call",
            localeID: "en-US",
            sourceKind: "file",
            durationSeconds: 4.5,
            segments: [seg1, seg2],
            fullText: "First line Second line"
        )
        broker.addRecord(rec)

        let estimated = broker.estimateSpeakers(recordID: rec.id)
        XCTAssertEqual(estimated?.segments[0].speakerID, "speaker_1")
        XCTAssertEqual(estimated?.segments[1].speakerID, "speaker_2")

        let renamed = broker.renameSpeaker(recordID: rec.id, speakerID: "speaker_2", newName: "Minji")
        XCTAssertEqual(renamed?.speakerNames["speaker_2"], "Minji")

        let reassigned = broker.setSegmentSpeaker(recordID: rec.id, segmentID: seg1.id, speakerID: "speaker_2")
        XCTAssertEqual(reassigned?.segments[0].speakerID, "speaker_2")
    }

    func testDiarizationLocalizationKeysHaveFullTenLanguageParityAndNoEmoji() {
        let requiredKeys = [
            "voicenote.diarization.toggle_on",
            "voicenote.diarization.toggle_off",
            "voicenote.diarization.estimate",
            "voicenote.diarization.speakers_title",
            "voicenote.diarization.name_placeholder",
            "voicenote.diarization.default_fmt",
            "voicenote.diarization.estimated_fmt",
            "voicenote.diarization.none",
            "voicenote.export.include_speakers"
        ]

        let enTable = L10nVoiceNoteTables.table(for: .en)
        for lang in ResolvedLanguage.allCases {
            let table = L10nVoiceNoteTables.table(for: lang)
            XCTAssertEqual(Set(table.keys), Set(enTable.keys), "Key mismatch for \(lang.rawValue)")
            for key in requiredKeys {
                guard let value = table[key] else {
                    XCTFail("Missing \(key) for \(lang.rawValue)")
                    continue
                }
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                XCTAssertFalse(
                    value.unicodeScalars.contains { $0.properties.isEmojiPresentation },
                    "Unexpected emoji in \(lang.rawValue).\(key)"
                )
            }
            XCTAssertTrue(table["voicenote.diarization.default_fmt"]?.contains("%d") == true)
            XCTAssertTrue(table["voicenote.diarization.estimated_fmt"]?.contains("%d") == true)
        }
    }
}
