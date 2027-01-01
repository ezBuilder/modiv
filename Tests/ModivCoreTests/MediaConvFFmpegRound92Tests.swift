import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class MediaConvFFmpegRound92Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-r92-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    func testDetectExecutablePathHonorsOrderAndRejectsRelativeEntries() {
        let missing = MediaArchiveFFmpeg.detectExecutablePath(
            environment: ["PATH": "relative/bin:/no/such/dir"],
            extraPaths: ["bin/ffmpeg"],
            isExecutableFile: { _ in false }
        )
        XCTAssertNil(missing)

        let fromExtra = MediaArchiveFFmpeg.detectExecutablePath(
            environment: ["PATH": "/custom/bin"],
            extraPaths: ["/opt/custom/ffmpeg"],
            isExecutableFile: { $0 == "/opt/custom/ffmpeg" || $0 == "/opt/homebrew/bin/ffmpeg" }
        )
        XCTAssertEqual(fromExtra, "/opt/custom/ffmpeg")

        let fromStandard = MediaArchiveFFmpeg.detectExecutablePath(
            environment: ["PATH": "/custom/bin"],
            isExecutableFile: { $0 == "/usr/local/bin/ffmpeg" || $0 == "/custom/bin/ffmpeg" }
        )
        XCTAssertEqual(fromStandard, "/usr/local/bin/ffmpeg")

        let fromPath = MediaArchiveFFmpeg.detectExecutablePath(
            environment: ["PATH": "relative:/custom/bin:/other/bin"],
            isExecutableFile: { $0 == "/custom/bin/ffmpeg" }
        )
        XCTAssertEqual(fromPath, "/custom/bin/ffmpeg")
    }

    func testVisibleFormatsGatedByDetection() {
        XCTAssertTrue(FFmpegOutputFormat.visibleFormats(detectedExecutablePath: nil).isEmpty)
        XCTAssertTrue(FFmpegOutputFormat.visibleFormats(detectedExecutablePath: "   ").isEmpty)
        XCTAssertEqual(
            FFmpegOutputFormat.visibleFormats(detectedExecutablePath: "/opt/homebrew/bin/ffmpeg"),
            [.webm, .av1, .flac]
        )
    }

    func testBuildArgumentsUsesArrayWithoutShellAndMapsCodecs() {
        let opts = VideoExportOptions(preset: .hd720, trimStartSeconds: 2.5, trimEndSeconds: 12.5)

        let webmArgs = MediaArchiveFFmpeg.buildArguments(
            inputPath: "/tmp/in file.mov",
            stagingOutputPath: "/tmp/stage.webm",
            format: .webm,
            options: opts
        )
        XCTAssertFalse(webmArgs.contains("/bin/sh"))
        XCTAssertFalse(webmArgs.contains("-c"))
        XCTAssertTrue(webmArgs.contains("-n"))
        XCTAssertTrue(webmArgs.contains("-nostdin"))
        XCTAssertTrue(webmArgs.contains("pipe:1"))
        XCTAssertTrue(webmArgs.contains("libvpx-vp9"))
        XCTAssertTrue(webmArgs.contains("libopus"))
        XCTAssertTrue(webmArgs.contains("/tmp/in file.mov"))
        XCTAssertTrue(webmArgs.contains("-ss"))
        XCTAssertTrue(webmArgs.contains("2.500"))
        XCTAssertTrue(webmArgs.contains("-t"))
        XCTAssertTrue(webmArgs.contains("10.000"))
        XCTAssertTrue(webmArgs.contains("-vf"))
        XCTAssertEqual(webmArgs.last, "/tmp/stage.webm")

        let av1Args = MediaArchiveFFmpeg.buildArguments(
            inputPath: "/tmp/in.mp4",
            stagingOutputPath: "/tmp/stage.mp4",
            format: .av1,
            options: VideoExportOptions(preset: .highest)
        )
        XCTAssertTrue(av1Args.contains("libsvtav1"))
        XCTAssertTrue(av1Args.contains("aac"))
        XCTAssertTrue(av1Args.contains("+faststart"))
        XCTAssertFalse(av1Args.contains("-vf"))
        XCTAssertEqual(av1Args.last, "/tmp/stage.mp4")

        let flacArgs = MediaArchiveFFmpeg.buildArguments(
            inputPath: "/tmp/in.mov",
            stagingOutputPath: "/tmp/stage.flac",
            format: .flac,
            options: VideoExportOptions()
        )
        XCTAssertTrue(flacArgs.contains("-vn"))
        XCTAssertTrue(flacArgs.contains("flac"))
        XCTAssertEqual(flacArgs.last, "/tmp/stage.flac")
    }

    func testParseProgressLine() {
        XCTAssertNil(MediaArchiveFFmpeg.parseProgressLine("", totalDurationSeconds: 100))
        XCTAssertNil(MediaArchiveFFmpeg.parseProgressLine("bitrate=1200kbits/s", totalDurationSeconds: 100))
        XCTAssertNil(MediaArchiveFFmpeg.parseProgressLine("out_time_us=N/A", totalDurationSeconds: 100))
        XCTAssertNil(MediaArchiveFFmpeg.parseProgressLine("out_time_us=-500", totalDurationSeconds: 100))
        XCTAssertNil(MediaArchiveFFmpeg.parseProgressLine("out_time_us=5000000", totalDurationSeconds: 0))

        XCTAssertEqual(
            MediaArchiveFFmpeg.parseProgressLine("out_time_us=25000000", totalDurationSeconds: 100) ?? -1,
            0.25,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            MediaArchiveFFmpeg.parseProgressLine("out_time_ms=50000000", totalDurationSeconds: 100) ?? -1,
            0.50,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            MediaArchiveFFmpeg.parseProgressLine("out_time=00:01:30.000000", totalDurationSeconds: 120) ?? -1,
            0.75,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            MediaArchiveFFmpeg.parseProgressLine("out_time_us=999000000", totalDurationSeconds: 10) ?? -1,
            1.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            MediaArchiveFFmpeg.parseProgressLine("progress=end", totalDurationSeconds: 0) ?? -1,
            1.0,
            accuracy: 0.0001
        )
    }

    func testDefaultOutputURLAndSameFileOverwriteBlocked() throws {
        let input = tempRoot.appendingPathComponent("clip.mp4")
        try Data("sample".utf8).write(to: input)

        let webmOut = MediaArchiveFFmpeg.defaultOutputURL(for: input, format: .webm)
        let av1Out = MediaArchiveFFmpeg.defaultOutputURL(for: input, format: .av1)
        let flacOut = MediaArchiveFFmpeg.defaultOutputURL(for: input, format: .flac)

        XCTAssertEqual(webmOut.lastPathComponent, "clip_modiv.webm")
        XCTAssertEqual(av1Out.lastPathComponent, "clip_av1.mp4")
        XCTAssertEqual(flacOut.lastPathComponent, "clip_audio.flac")

        let sameResult = MediaArchiveFFmpeg.resolveSafeOutputURL(inputURL: input, requestedOutputURL: input)
        if case .failure(.sameInputAndOutput) = sameResult {
            // expected
        } else {
            XCTFail("Expected .sameInputAndOutput, got \(sameResult)")
        }
    }

    func testRunExportMissingExecutableAndPreCancelLeaveNoPartialFile() throws {
        let input = tempRoot.appendingPathComponent("source.mov")
        try Data("video-bytes".utf8).write(to: input)
        let outDir = tempRoot.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let target = outDir.appendingPathComponent("result.webm")

        let missingResult = MediaArchiveFFmpeg.runExport(
            executablePath: "/no/such/ffmpeg",
            inputURL: input,
            outputURL: target,
            format: .webm
        )
        if case .failure(.exportFailed) = missingResult {
            // expected
        } else {
            XCTFail("Expected .exportFailed, got \(missingResult)")
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: outDir.path).isEmpty)

        let fakeExec = tempRoot.appendingPathComponent("fake-ffmpeg")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: fakeExec)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeExec.path)

        let cancelHandle = MediaExportCancellationToken()
        cancelHandle.cancel()
        let cancelledResult = MediaArchiveFFmpeg.runExport(
            executablePath: fakeExec.path,
            inputURL: input,
            outputURL: target,
            format: .webm,
            cancelHandle: cancelHandle
        )
        if case .failure(.cancelled) = cancelledResult {
            // expected
        } else {
            XCTFail("Expected .cancelled, got \(cancelledResult)")
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: outDir.path).isEmpty)
    }

    func testLocalizationKeysPresentInAll10Languages() {
        let requiredKeys = [
            "mediaconv.ffmpeg.title",
            "mediaconv.ffmpeg.not_found_hint",
            "mediaconv.ffmpeg.detected",
            "mediaconv.ffmpeg.format.webm",
            "mediaconv.ffmpeg.format.av1",
            "mediaconv.ffmpeg.format.flac",
            "mediaconv.ffmpeg.working",
            "mediaconv.ffmpeg.done",
            "mediaconv.ffmpeg.cancel",
            "mediaconv.ffmpeg.unavailable"
        ]
        for lang in ResolvedLanguage.allCases {
            let table = L10nMediaConvTables.table(for: lang)
            for key in requiredKeys {
                XCTAssertNotNil(table[key], "Missing \(key) in \(lang)")
                XCTAssertFalse((table[key] ?? "").isEmpty, "Empty \(key) in \(lang)")
            }
        }
    }
}
