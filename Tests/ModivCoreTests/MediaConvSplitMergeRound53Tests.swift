import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class MediaConvSplitMergeRound53Tests: XCTestCase {
    func testParseSplitRangesSupportsSecondsAndMinutesFormat() {
        let result = MediaSplitMergePlanner.parseSplitRanges(from: "0-10, 10.5-25; 1:00-1:30\n0:02:00-0:02:15")
        guard case .success(let ranges) = result else {
            XCTFail("Expected valid parsed ranges")
            return
        }
        XCTAssertEqual(ranges.count, 4)
        XCTAssertEqual(ranges[0], MediaTimeRange(startSeconds: 0, endSeconds: 10))
        XCTAssertEqual(ranges[1].durationSeconds, 14.5, accuracy: 1e-6)
        XCTAssertEqual(ranges[2], MediaTimeRange(startSeconds: 60, endSeconds: 90))
        XCTAssertEqual(ranges[3], MediaTimeRange(startSeconds: 120, endSeconds: 135))
    }

    func testParseSplitRangesRejectsInvalidOrEmptyInputs() {
        let invalidInputs = ["", "   ", "10", "10-5", "10-10", "-5-10", "abc-def", "1:2:3:4-10"]
        for raw in invalidInputs {
            if case .success = MediaSplitMergePlanner.parseSplitRanges(from: raw) {
                XCTFail("Expected failure for input: \(raw)")
            }
        }
    }

    func testValidateAndClampSplitRangesClampsEndToTotalDuration() {
        let input = [
            MediaTimeRange(startSeconds: 0, endSeconds: 12),
            MediaTimeRange(startSeconds: 10, endSeconds: 99)
        ]
        let result = MediaSplitMergePlanner.validateAndClampSplitRanges(input, totalDurationSeconds: 20)
        guard case .success(let clamped) = result else {
            XCTFail("Expected clamped ranges")
            return
        }
        XCTAssertEqual(clamped[0].endSeconds, 12, accuracy: 1e-6)
        XCTAssertEqual(clamped[1].endSeconds, 20, accuracy: 1e-6)
        XCTAssertEqual(clamped[1].durationSeconds, 10, accuracy: 1e-6)
    }

    func testValidateAndClampSplitRangesRejectsOutOfBoundsAndInvalidRanges() {
        let cases: [[MediaTimeRange]] = [
            [],
            [MediaTimeRange(startSeconds: -1, endSeconds: 5)],
            [MediaTimeRange(startSeconds: 5, endSeconds: 5)],
            [MediaTimeRange(startSeconds: 8, endSeconds: 4)],
            [MediaTimeRange(startSeconds: 25, endSeconds: 30)],
            [MediaTimeRange(startSeconds: .nan, endSeconds: 5)],
            [MediaTimeRange(startSeconds: 0, endSeconds: .infinity)]
        ]
        for ranges in cases {
            XCTAssertEqual(
                MediaSplitMergePlanner.validateAndClampSplitRanges(ranges, totalDurationSeconds: 20),
                .failure(.invalidSplitRange)
            )
        }
    }

    func testComputeEqualSplitRangesHandlesRemainderSegment() {
        let result = MediaSplitMergePlanner.computeEqualSplitRanges(
            totalDurationSeconds: 25,
            segmentDurationSeconds: 10
        )
        guard case .success(let ranges) = result else {
            XCTFail("Expected 3 split segments")
            return
        }
        XCTAssertEqual(ranges.count, 3)
        XCTAssertEqual(ranges[0].durationSeconds, 10, accuracy: 1e-6)
        XCTAssertEqual(ranges[1].durationSeconds, 10, accuracy: 1e-6)
        XCTAssertEqual(ranges[2].startSeconds, 20, accuracy: 1e-6)
        XCTAssertEqual(ranges[2].endSeconds, 25, accuracy: 1e-6)
    }

    func testComputeEqualSplitRangesRejectsNonPositiveValues() {
        XCTAssertEqual(
            MediaSplitMergePlanner.computeEqualSplitRanges(totalDurationSeconds: 0, segmentDurationSeconds: 5),
            .failure(.invalidSplitRange)
        )
        XCTAssertEqual(
            MediaSplitMergePlanner.computeEqualSplitRanges(totalDurationSeconds: 10, segmentDurationSeconds: -2),
            .failure(.invalidSplitRange)
        )
    }

    func testBuildMergeTimelineComputesCumulativeOffsets() {
        let clips: [(url: URL, durationSeconds: Double)] = [
            (URL(fileURLWithPath: "/tmp/a.mp4"), 3.5),
            (URL(fileURLWithPath: "/tmp/b.mp4"), 4.25),
            (URL(fileURLWithPath: "/tmp/c.mp4"), 2.0)
        ]
        let result = MediaSplitMergePlanner.buildMergeTimeline(clips: clips)
        guard case .success(let plan) = result else {
            XCTFail("Expected merge timeline plan")
            return
        }
        XCTAssertEqual(plan.count, 3)
        XCTAssertEqual(plan[0].timelineOffsetSeconds, 0.0, accuracy: 1e-6)
        XCTAssertEqual(plan[1].timelineOffsetSeconds, 3.5, accuracy: 1e-6)
        XCTAssertEqual(plan[2].timelineOffsetSeconds, 7.75, accuracy: 1e-6)
    }

    func testBuildMergeTimelineRejectsFewerThanTwoClipsOrInvalidDuration() {
        let single = [(url: URL(fileURLWithPath: "/tmp/only.mp4"), durationSeconds: 5.0)]
        XCTAssertEqual(
            MediaSplitMergePlanner.buildMergeTimeline(clips: single),
            .failure(.mergeRequiresTwoClips)
        )

        let zeroDur = [
            (url: URL(fileURLWithPath: "/tmp/a.mp4"), durationSeconds: 5.0),
            (url: URL(fileURLWithPath: "/tmp/b.mp4"), durationSeconds: 0.0)
        ]
        XCTAssertEqual(
            MediaSplitMergePlanner.buildMergeTimeline(clips: zeroDur),
            .failure(.invalidSplitRange)
        )
    }

    func testMakeSegmentOutputURLUsesZeroPaddedPartName() {
        let input = URL(fileURLWithPath: "/tmp/source/demo.mov")
        let outDir = URL(fileURLWithPath: "/tmp/out")
        let part1 = MediaSplitMergePlanner.makeSegmentOutputURL(
            inputURL: input,
            outputDirectory: outDir,
            partIndex: 1,
            totalParts: 12,
            fileExtension: "mp4"
        )
        let part12 = MediaSplitMergePlanner.makeSegmentOutputURL(
            inputURL: input,
            outputDirectory: outDir,
            partIndex: 12,
            totalParts: 12,
            fileExtension: ".mp4"
        )
        XCTAssertEqual(part1.lastPathComponent, "demo_part01.mp4")
        XCTAssertEqual(part12.lastPathComponent, "demo_part12.mp4")
        XCTAssertNotEqual(part1, input)
    }

    func testSplitMergeLocalizationKeysExistInAllTenLanguages() {
        let keys = [
            "mediaconv.split.title",
            "mediaconv.split.ranges_label",
            "mediaconv.split.ranges_placeholder",
            "mediaconv.split.choose_file",
            "mediaconv.split.audio_only",
            "mediaconv.split.working",
            "mediaconv.split.done",
            "mediaconv.merge.title",
            "mediaconv.merge.add_clips",
            "mediaconv.merge.clear_clips",
            "mediaconv.merge.run",
            "mediaconv.merge.clips_count",
            "mediaconv.merge.working",
            "mediaconv.merge.done",
            "mediaconv.error.invalid_split_range",
            "mediaconv.error.merge_requires_two"
        ]
        let languages: [ResolvedLanguage] = [
            .ko, .en, .ja, .zhHans, .zhHant, .es, .de, .fr, .ptBR, .it
        ]
        for lang in languages {
            let table = L10nMediaConvTables.table(for: lang)
            for key in keys {
                let value = table[key] ?? ""
                XCTAssertFalse(value.isEmpty, "Missing localization for \(lang) key \(key)")
            }
        }
    }
}
