import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class MediaConvTracksRound79Tests: XCTestCase {
    private func sampleInventory() -> MediaAssetTrackInventory {
        MediaAssetTrackInventory(
            url: URL(fileURLWithPath: "/tmp/sample.mov"),
            audioTracks: [
                .init(id: "audio:1", kind: .audio, trackID: 1, displayName: "Korean", languageCode: "ko", extendedLanguageTag: "ko-KR", isDefault: true),
                .init(id: "audio:2", kind: .audio, trackID: 2, displayName: "English", languageCode: "en", extendedLanguageTag: "en-US"),
                .init(id: "audio:3", kind: .audio, trackID: 3, displayName: "Commentary", languageCode: "en", extendedLanguageTag: "en")
            ],
            subtitleTracks: [
                .init(id: "subtitle:10", kind: .subtitle, trackID: 10, displayName: "Korean", languageCode: "ko", extendedLanguageTag: "ko-KR", isDefault: true),
                .init(id: "subtitle:11", kind: .subtitle, trackID: 11, displayName: "English Forced", languageCode: "en", extendedLanguageTag: "en-US", isForced: true)
            ]
        )
    }

    func testOutputContainerSubtitleSupportMatrix() {
        XCTAssertTrue(MediaOutputContainer.mp4.supportsSubtitles)
        XCTAssertTrue(MediaOutputContainer.mov.supportsSubtitles)
        XCTAssertFalse(MediaOutputContainer.m4a.supportsSubtitles)
        XCTAssertEqual(MediaOutputContainer.from(fileExtension: "MP4"), .mp4)
        XCTAssertEqual(MediaOutputContainer.from(fileExtension: "m4v"), .mp4)
        XCTAssertEqual(MediaOutputContainer.from(fileExtension: " mov "), .mov)
        XCTAssertEqual(MediaOutputContainer.from(fileExtension: "m4a"), .m4a)
        XCTAssertNil(MediaOutputContainer.from(fileExtension: "mp3"))
    }

    func testNormalizedLanguageCodeAndLabelFormatting() {
        XCTAssertNil(MediaTrackPlanner.normalizedLanguageCode(nil))
        XCTAssertNil(MediaTrackPlanner.normalizedLanguageCode("   "))
        XCTAssertNil(MediaTrackPlanner.normalizedLanguageCode("und"))
        XCTAssertEqual(MediaTrackPlanner.normalizedLanguageCode("  KO-KR "), "ko-kr")
        XCTAssertEqual(MediaTrackPlanner.formatTrackLabel(displayName: "Korean", languageCode: "ko", extendedLanguageTag: "ko-KR", fallbackIndex: 1, kind: .audio), "Korean (ko-kr)")
        XCTAssertEqual(MediaTrackPlanner.formatTrackLabel(displayName: "Korean (ko-KR)", languageCode: "ko", extendedLanguageTag: "ko-KR", fallbackIndex: 1, kind: .audio), "Korean (ko-KR)")
        XCTAssertEqual(MediaTrackPlanner.formatTrackLabel(displayName: nil, languageCode: "ja", extendedLanguageTag: nil, fallbackIndex: 2, kind: .subtitle), "Subtitle 2 (ja)")
        XCTAssertEqual(MediaTrackPlanner.formatTrackLabel(displayName: "", languageCode: "und", extendedLanguageTag: nil, fallbackIndex: 3, kind: .audio), "Audio 3")
    }

    func testDefaultSelectionAndFilteringPreserveOrder() {
        let inv = sampleInventory()
        let opts = VideoExportOptions()
        XCTAssertTrue(opts.trackSelection.isDefault)
        XCTAssertEqual(MediaTrackPlanner.resolveAudioTracks(from: inv, selection: opts.trackSelection).map(\.id), ["audio:1", "audio:2", "audio:3"])
        XCTAssertEqual(MediaTrackPlanner.resolveSubtitleTracks(from: inv, selection: opts.trackSelection).map(\.id), ["subtitle:10", "subtitle:11"])

        let custom = MediaTrackSelection(keepAudioTrackIDs: ["audio:3", "audio:1", "audio:999"], keepSubtitleTrackIDs: [])
        XCTAssertEqual(MediaTrackPlanner.resolveAudioTracks(from: inv, selection: custom).map(\.id), ["audio:1", "audio:3"])
        XCTAssertTrue(MediaTrackPlanner.resolveSubtitleTracks(from: inv, selection: custom).isEmpty)
    }

    func testValidateTrackSelectionWarnsAndBlocksSubtitleForM4A() {
        let inv = sampleInventory()
        let mp4 = MediaTrackPlanner.validateTrackSelection(selection: .init(keepSubtitleTrackIDs: ["subtitle:10"]), inventory: inv, container: .mp4)
        XCTAssertFalse(mp4.shouldBlock)
        XCTAssertNil(mp4.subtitleWarning)

        let m4aBlocked = MediaTrackPlanner.validateTrackSelection(selection: .init(keepSubtitleTrackIDs: ["subtitle:10"]), inventory: inv, container: .m4a)
        XCTAssertTrue(m4aBlocked.shouldBlock)
        XCTAssertEqual(m4aBlocked.subtitleWarning, .containerDoesNotSupportSubtitles(container: .m4a, selectedCount: 1))

        let m4aDefault = MediaTrackPlanner.validateTrackSelection(selection: .keepDefault, inventory: inv, container: .m4a)
        XCTAssertFalse(m4aDefault.shouldBlock)
        XCTAssertEqual(m4aDefault.droppedSubtitleCount, 2)

        let m4aNoSubs = MediaTrackPlanner.validateTrackSelection(selection: .init(keepAudioTrackIDs: ["audio:1"], keepSubtitleTrackIDs: []), inventory: inv, container: .m4a)
        XCTAssertFalse(m4aNoSubs.shouldBlock)
        XCTAssertNil(m4aNoSubs.subtitleWarning)

        let m4aNoAudio = MediaTrackPlanner.validateTrackSelection(selection: .init(keepAudioTrackIDs: [], keepSubtitleTrackIDs: []), inventory: inv, container: .m4a)
        XCTAssertTrue(m4aNoAudio.shouldBlock)
        XCTAssertTrue(m4aNoAudio.isExplicitAudioMute)
    }

    func testTrackSelectionLocalizationKeysExistInAllTenLanguagesWithoutEmoji() {
        let keys = [
            "mediaconv.tracks.title", "mediaconv.tracks.inspect_btn", "mediaconv.tracks.clear_btn",
            "mediaconv.tracks.audio_label", "mediaconv.tracks.subtitle_label", "mediaconv.tracks.none_audio",
            "mediaconv.tracks.none_subtitle", "mediaconv.tracks.default_hint", "mediaconv.tracks.default_badge",
            "mediaconv.tracks.forced_badge", "mediaconv.tracks.subtitle_container_warn",
            "mediaconv.tracks.subtitle_container_block", "mediaconv.tracks.selected_file",
            "mediaconv.warn.subtitles_dropped", "mediaconv.error.subtitle_container_unsupported"
        ]
        for lang in [ResolvedLanguage.ko, .en, .ja, .zhHans, .zhHant, .es, .de, .fr, .ptBR, .it] {
            let table = L10nMediaConvTables.table(for: lang)
            for key in keys {
                let value = table[key] ?? ""
                XCTAssertFalse(value.isEmpty, "Missing localization for \(lang) key \(key)")
                for scalar in value.unicodeScalars {
                    let v = scalar.value
                    XCTAssertFalse((0x1F300...0x1FAFF).contains(v) || (0x2600...0x27BF).contains(v))
                }
            }
        }
    }
}
