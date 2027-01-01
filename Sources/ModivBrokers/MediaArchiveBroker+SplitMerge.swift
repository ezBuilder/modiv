import AVFoundation
import CoreMedia
import Foundation

// MARK: - Split & Merge Models

public struct MediaTimeRange: Codable, Sendable, Equatable {
    public let startSeconds: Double
    public let endSeconds: Double
    public var durationSeconds: Double { max(0, endSeconds - startSeconds) }

    public init(startSeconds: Double, endSeconds: Double) {
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
    }
}

public struct MediaMergeClipPlan: Sendable, Equatable {
    public let index: Int
    public let url: URL
    public let timelineOffsetSeconds: Double
    public let durationSeconds: Double
}

public struct MediaSplitResult: Sendable, Equatable {
    public let outputURLs: [URL]
    public let segmentDurations: [Double]
    public let totalBytes: Int64
    public let warnings: [MediaArchiveWarning]

    public init(outputURLs: [URL], segmentDurations: [Double], totalBytes: Int64, warnings: [MediaArchiveWarning] = []) {
        self.outputURLs = outputURLs
        self.segmentDurations = segmentDurations
        self.totalBytes = totalBytes
        self.warnings = warnings
    }
}

public struct MediaMergeResult: Sendable, Equatable {
    public let outputURL: URL
    public let outputBytes: Int64
    public let durationSeconds: Double
    public let clipCount: Int
    public let warnings: [MediaArchiveWarning]

    public init(outputURL: URL, outputBytes: Int64, durationSeconds: Double, clipCount: Int, warnings: [MediaArchiveWarning] = []) {
        self.outputURL = outputURL
        self.outputBytes = outputBytes
        self.durationSeconds = durationSeconds
        self.clipCount = clipCount
        self.warnings = warnings
    }
}

// MARK: - Pure Time-Range Calculation & Validation Helpers

public enum MediaSplitMergePlanner {
    /// Parses comma/semicolon/newline-separated ranges such as "0-10, 10-25.5" or "0:00-1:15".
    public static func parseSplitRanges(from raw: String) -> Result<[MediaTimeRange], MediaArchiveError> {
        let chunks = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !chunks.isEmpty else { return .failure(.invalidSplitRange) }

        var parsed: [MediaTimeRange] = []
        for chunk in chunks {
            let bounds = chunk.split(separator: "-", omittingEmptySubsequences: false)
            guard bounds.count == 2,
                  let start = parseSecondsComponent(String(bounds[0])),
                  let end = parseSecondsComponent(String(bounds[1])),
                  start.isFinite, end.isFinite, start >= 0, end > start else {
                return .failure(.invalidSplitRange)
            }
            parsed.append(MediaTimeRange(startSeconds: start, endSeconds: end))
        }
        return .success(parsed)
    }

    private static func parseSecondsComponent(_ raw: String) -> Double? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if cleaned.contains(":") {
            let parts = cleaned.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2 || parts.count == 3 else { return nil }
            let values = parts.compactMap { Double($0) }
            guard values.count == parts.count, values.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
            return values.count == 2
                ? values[0] * 60.0 + values[1]
                : values[0] * 3600.0 + values[1] * 60.0 + values[2]
        }
        guard let v = Double(cleaned), v.isFinite, v >= 0 else { return nil }
        return v
    }

    /// Validates ranges and clamps upper bounds to `totalDurationSeconds` when positive.
    public static func validateAndClampSplitRanges(
        _ ranges: [MediaTimeRange],
        totalDurationSeconds: Double
    ) -> Result<[MediaTimeRange], MediaArchiveError> {
        guard !ranges.isEmpty else { return .failure(.invalidSplitRange) }
        let hasTotal = totalDurationSeconds.isFinite && totalDurationSeconds > 0
        var resolved: [MediaTimeRange] = []
        for range in ranges {
            guard range.startSeconds.isFinite, range.endSeconds.isFinite,
                  range.startSeconds >= 0, range.endSeconds > range.startSeconds else {
                return .failure(.invalidSplitRange)
            }
            if hasTotal {
                guard range.startSeconds < totalDurationSeconds else { return .failure(.invalidSplitRange) }
                let clampedEnd = min(range.endSeconds, totalDurationSeconds)
                guard clampedEnd > range.startSeconds else { return .failure(.invalidSplitRange) }
                resolved.append(MediaTimeRange(startSeconds: range.startSeconds, endSeconds: clampedEnd))
            } else {
                resolved.append(range)
            }
        }
        return .success(resolved)
    }

    /// Splits `[0, totalDurationSeconds]` into contiguous segments of at most `segmentDurationSeconds`.
    public static func computeEqualSplitRanges(
        totalDurationSeconds: Double,
        segmentDurationSeconds: Double
    ) -> Result<[MediaTimeRange], MediaArchiveError> {
        guard totalDurationSeconds.isFinite, segmentDurationSeconds.isFinite,
              totalDurationSeconds > 0, segmentDurationSeconds > 0 else {
            return .failure(.invalidSplitRange)
        }
        var ranges: [MediaTimeRange] = []
        var cursor: Double = 0
        let eps = 1e-6
        while cursor + eps < totalDurationSeconds {
            let nextEnd = min(cursor + segmentDurationSeconds, totalDurationSeconds)
            if nextEnd - cursor > eps {
                ranges.append(MediaTimeRange(startSeconds: cursor, endSeconds: nextEnd))
            }
            cursor = nextEnd
        }
        return ranges.isEmpty ? .failure(.invalidSplitRange) : .success(ranges)
    }

    /// Builds a sequential merge timeline with cumulative offsets for two or more valid clips.
    public static func buildMergeTimeline(
        clips: [(url: URL, durationSeconds: Double)]
    ) -> Result<[MediaMergeClipPlan], MediaArchiveError> {
        guard clips.count >= 2 else { return .failure(.mergeRequiresTwoClips) }
        var plans: [MediaMergeClipPlan] = []
        var offset: Double = 0
        for (idx, clip) in clips.enumerated() {
            guard clip.durationSeconds.isFinite, clip.durationSeconds > 0 else {
                return .failure(.invalidSplitRange)
            }
            plans.append(MediaMergeClipPlan(
                index: idx,
                url: clip.url.standardizedFileURL,
                timelineOffsetSeconds: offset,
                durationSeconds: clip.durationSeconds
            ))
            offset += clip.durationSeconds
        }
        return .success(plans)
    }

    /// Generates a zero-padded segment output URL inside `outputDirectory`.
    public static func makeSegmentOutputURL(
        inputURL: URL,
        outputDirectory: URL,
        partIndex: Int,
        totalParts: Int,
        fileExtension: String
    ) -> URL {
        let stem = inputURL.deletingPathExtension().lastPathComponent
        let digits = max(2, String(max(1, totalParts)).count)
        let partLabel = String(format: "%0*d", digits, partIndex)
        let ext = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return outputDirectory.appendingPathComponent("\(stem)_part\(partLabel).\(ext)")
    }
}

// MARK: - MediaArchiveBroker Split & Merge Operations (AVFoundation Only)

extension MediaArchiveBroker {
    private static func selectCompatiblePreset(
        for asset: AVAsset,
        exportAudioOnly: Bool,
        requested: VideoTranscodePreset
    ) -> String? {
        let wanted = exportAudioOnly ? AVAssetExportPresetAppleM4A : requested.avPresetName
        let compat = AVAssetExportSession.exportPresets(compatibleWith: asset)
        if compat.contains(wanted) { return wanted }
        if exportAudioOnly && compat.contains(AVAssetExportPresetAppleM4A) { return AVAssetExportPresetAppleM4A }
        if !exportAudioOnly && compat.contains(AVAssetExportPresetHighestQuality) { return AVAssetExportPresetHighestQuality }
        return nil
    }

    private static func verifyAndCommitStaging(
        stagingURL: URL,
        requestedURL: URL,
        exportAudioOnly: Bool,
        fileManager: FileManager
    ) -> Result<(url: URL, bytes: Int64, duration: Double, warning: MediaArchiveWarning?), MediaArchiveError> {
        let outAsset = AVURLAsset(url: stagingURL)
        let outBytes = Int64((try? stagingURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let outDur = CMTimeGetSeconds(outAsset.duration)
        let hasTrack = exportAudioOnly
            ? !outAsset.tracks(withMediaType: .audio).isEmpty
            : (!outAsset.tracks(withMediaType: .video).isEmpty || !outAsset.tracks(withMediaType: .audio).isEmpty)
        guard outBytes > 0, hasTrack else { return .failure(.outputVerificationFailed) }

        let finalURL = MediaArchiveFileSafety.uniqueOutputURL(for: requestedURL, fileManager: fileManager)
        do {
            try fileManager.moveItem(at: stagingURL, to: finalURL)
        } catch {
            return .failure(.fileOperationFailed(error.localizedDescription))
        }
        let warn: MediaArchiveWarning? = finalURL.lastPathComponent != requestedURL.lastPathComponent
            ? .renamedToAvoidOverwrite(originalName: requestedURL.lastPathComponent, actualName: finalURL.lastPathComponent)
            : nil
        return .success((finalURL, outBytes, outDur.isFinite ? max(0, outDur) : 0, warn))
    }

    /// Splits a video or audio file into multiple time-range segments using AVFoundation only.
    /// Original source files are never overwritten; partial outputs are deleted on error/cancel.
    @discardableResult
    public func splitMediaDetailed(
        inputURL: URL,
        outputDirectory: URL,
        ranges: [MediaTimeRange],
        outputAsAudioOnly: Bool = false,
        preset: VideoTranscodePreset = .highest,
        progress: (@Sendable (Double) -> Void)? = nil,
        completion: @escaping @Sendable (Result<MediaSplitResult, MediaArchiveError>) -> Void
    ) -> MediaExportCancellationToken {
        let cancelHandle = MediaExportCancellationToken()
        let fm = FileManager.default
        let stdInput = inputURL.standardizedFileURL
        let stdOutDir = outputDirectory.standardizedFileURL

        guard fm.fileExists(atPath: stdInput.path) else {
            completion(.failure(.inputNotFound))
            return cancelHandle
        }

        let asset = AVURLAsset(url: stdInput)
        let vTracks = asset.tracks(withMediaType: .video)
        let aTracks = asset.tracks(withMediaType: .audio)
        guard !vTracks.isEmpty || !aTracks.isEmpty, asset.isExportable else {
            completion(.failure(.unsupportedFormat(stdInput.pathExtension.lowercased())))
            return cancelHandle
        }

        let audioOnly = outputAsAudioOnly || vTracks.isEmpty
        if audioOnly && aTracks.isEmpty {
            completion(.failure(.noAudioTrack))
            return cancelHandle
        }

        let validated: [MediaTimeRange]
        switch MediaSplitMergePlanner.validateAndClampSplitRanges(ranges, totalDurationSeconds: CMTimeGetSeconds(asset.duration)) {
        case .success(let list): validated = list
        case .failure(let err):
            completion(.failure(err))
            return cancelHandle
        }

        let fileType: AVFileType = audioOnly ? .m4a : .mp4
        let fileExt = audioOnly ? "m4a" : "mp4"
        guard let chosenPreset = Self.selectCompatiblePreset(for: asset, exportAudioOnly: audioOnly, requested: preset) else {
            completion(.failure(.unsupportedFormat(stdInput.pathExtension.lowercased())))
            return cancelHandle
        }
        do {
            try fm.createDirectory(at: stdOutDir, withIntermediateDirectories: true)
        } catch {
            completion(.failure(.fileOperationFailed(error.localizedDescription)))
            return cancelHandle
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let localFM = FileManager.default
            var created: [URL] = []
            var durations: [Double] = []
            var warnings: [MediaArchiveWarning] = []
            var totalBytes: Int64 = 0
            let cleanupAll = {
                for u in created where localFM.fileExists(atPath: u.path) { try? localFM.removeItem(at: u) }
            }

            for (idx, range) in validated.enumerated() {
                if cancelHandle.isCancelled { cleanupAll(); completion(.failure(.cancelled)); return }
                guard let exporter = AVAssetExportSession(asset: asset, presetName: chosenPreset),
                      exporter.supportedFileTypes.contains(fileType) else {
                    cleanupAll(); completion(.failure(.unsupportedFormat(fileExt))); return
                }

                let stagingURL = MediaArchiveFileSafety.makeStagingFileURL(in: stdOutDir, fileExtension: fileExt)
                let dropStaging = {
                    if localFM.fileExists(atPath: stagingURL.path) { try? localFM.removeItem(at: stagingURL) }
                }
                exporter.outputURL = stagingURL
                exporter.outputFileType = fileType
                exporter.shouldOptimizeForNetworkUse = (fileType == .mp4)
                exporter.timeRange = CMTimeRange(
                    start: CMTime(seconds: range.startSeconds, preferredTimescale: 600),
                    duration: CMTime(seconds: range.durationSeconds, preferredTimescale: 600)
                )
                cancelHandle.setCancelHandler { exporter.cancelExport() }
                if cancelHandle.isCancelled { dropStaging(); cleanupAll(); completion(.failure(.cancelled)); return }

                let sem = DispatchSemaphore(value: 0)
                var timer: DispatchSourceTimer?
                if let progress {
                    let src = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                    src.schedule(deadline: .now() + .milliseconds(80), repeating: .milliseconds(100))
                    src.setEventHandler {
                        progress((Double(idx) + Double(max(0, min(1, exporter.progress)))) / Double(validated.count))
                    }
                    src.resume()
                    timer = src
                }
                exporter.exportAsynchronously { timer?.cancel(); sem.signal() }
                sem.wait()

                if cancelHandle.isCancelled || exporter.status == .cancelled {
                    dropStaging(); cleanupAll(); completion(.failure(.cancelled)); return
                }
                guard exporter.status == .completed else {
                    let reason = exporter.error?.localizedDescription ?? "Export status \(exporter.status.rawValue)"
                    dropStaging(); cleanupAll(); completion(.failure(.exportFailed(reason))); return
                }

                let requestedURL = MediaSplitMergePlanner.makeSegmentOutputURL(
                    inputURL: stdInput, outputDirectory: stdOutDir,
                    partIndex: idx + 1, totalParts: validated.count, fileExtension: fileExt
                )
                switch Self.verifyAndCommitStaging(stagingURL: stagingURL, requestedURL: requestedURL, exportAudioOnly: audioOnly, fileManager: localFM) {
                case .success(let committed):
                    if let w = committed.warning { warnings.append(w) }
                    if MediaArchiveFileSafety.areSameFile(stdInput, committed.url) {
                        try? localFM.removeItem(at: committed.url)
                        cleanupAll(); completion(.failure(.sameInputAndOutput)); return
                    }
                    created.append(committed.url)
                    durations.append(committed.duration > 0 ? committed.duration : range.durationSeconds)
                    totalBytes += committed.bytes
                case .failure(let err):
                    dropStaging(); cleanupAll(); completion(.failure(err)); return
                }
            }

            progress?(1.0)
            completion(.success(MediaSplitResult(outputURLs: created, segmentDurations: durations, totalBytes: totalBytes, warnings: warnings)))
        }
        return cancelHandle
    }

    /// Merges two or more video/audio clips into one output file using AVMutableComposition.
    /// Original source files are never overwritten; temporary staging files are removed on error/cancel.
    @discardableResult
    public func mergeMediaClipsDetailed(
        clipURLs: [URL],
        outputURL: URL,
        outputAsAudioOnly: Bool = false,
        preset: VideoTranscodePreset = .highest,
        progress: (@Sendable (Double) -> Void)? = nil,
        completion: @escaping @Sendable (Result<MediaMergeResult, MediaArchiveError>) -> Void
    ) -> MediaExportCancellationToken {
        let cancelHandle = MediaExportCancellationToken()
        let fm = FileManager.default
        let stdClips = clipURLs.map { $0.standardizedFileURL }
        let stdOutput = outputURL.standardizedFileURL

        guard stdClips.count >= 2 else {
            completion(.failure(.mergeRequiresTwoClips))
            return cancelHandle
        }
        for clip in stdClips {
            guard fm.fileExists(atPath: clip.path) else { completion(.failure(.inputNotFound)); return cancelHandle }
            if MediaArchiveFileSafety.areSameFile(clip, stdOutput) { completion(.failure(.sameInputAndOutput)); return cancelHandle }
        }

        let composition = AVMutableComposition()
        var videoTrack: AVMutableCompositionTrack?
        var audioTrack: AVMutableCompositionTrack?
        var cursorTime = CMTime.zero
        var hasVideo = false
        var hasAudio = false

        for clip in stdClips {
            let asset = AVURLAsset(url: clip)
            let vTracks = asset.tracks(withMediaType: .video)
            let aTracks = asset.tracks(withMediaType: .audio)
            guard !vTracks.isEmpty || !aTracks.isEmpty else {
                completion(.failure(.unsupportedFormat(clip.pathExtension.lowercased())))
                return cancelHandle
            }
            if outputAsAudioOnly && aTracks.isEmpty { completion(.failure(.noAudioTrack)); return cancelHandle }

            let dur = asset.duration
            guard CMTimeGetSeconds(dur).isFinite, CMTimeGetSeconds(dur) > 0 else {
                completion(.failure(.invalidSplitRange))
                return cancelHandle
            }
            let clipRange = CMTimeRange(start: .zero, duration: dur)
            do {
                if !outputAsAudioOnly, let srcV = vTracks.first {
                    if videoTrack == nil {
                        videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
                        videoTrack?.preferredTransform = srcV.preferredTransform
                    }
                    try videoTrack?.insertTimeRange(clipRange, of: srcV, at: cursorTime)
                    hasVideo = true
                }
                if let srcA = aTracks.first {
                    if audioTrack == nil {
                        audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                    }
                    try audioTrack?.insertTimeRange(clipRange, of: srcA, at: cursorTime)
                    hasAudio = true
                }
            } catch {
                completion(.failure(.exportFailed(error.localizedDescription)))
                return cancelHandle
            }
            cursorTime = CMTimeAdd(cursorTime, dur)
        }

        let audioOnly = outputAsAudioOnly || !hasVideo
        if audioOnly && !hasAudio { completion(.failure(.noAudioTrack)); return cancelHandle }
        let fileType: AVFileType = audioOnly ? .m4a : .mp4
        let fileExt = audioOnly ? "m4a" : "mp4"

        guard let chosenPreset = Self.selectCompatiblePreset(for: composition, exportAudioOnly: audioOnly, requested: preset),
              let exporter = AVAssetExportSession(asset: composition, presetName: chosenPreset),
              exporter.supportedFileTypes.contains(fileType) else {
            completion(.failure(.unsupportedFormat(fileExt)))
            return cancelHandle
        }

        let outputDir = stdOutput.deletingLastPathComponent()
        do { try fm.createDirectory(at: outputDir, withIntermediateDirectories: true) }
        catch { completion(.failure(.fileOperationFailed(error.localizedDescription))); return cancelHandle }

        let stagingURL = MediaArchiveFileSafety.makeStagingFileURL(in: outputDir, fileExtension: fileExt)
        exporter.outputURL = stagingURL
        exporter.outputFileType = fileType
        exporter.shouldOptimizeForNetworkUse = (fileType == .mp4)
        cancelHandle.setCancelHandler { exporter.cancelExport() }
        if cancelHandle.isCancelled {
            if fm.fileExists(atPath: stagingURL.path) { try? fm.removeItem(at: stagingURL) }
            completion(.failure(.cancelled))
            return cancelHandle
        }

        var timer: DispatchSourceTimer?
        if let progress {
            let src = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            src.schedule(deadline: .now() + .milliseconds(80), repeating: .milliseconds(100))
            src.setEventHandler { progress(Double(max(0, min(1, exporter.progress)))) }
            src.resume()
            timer = src
        }

        let clipCount = stdClips.count
        let fallbackDuration = CMTimeGetSeconds(cursorTime)
        exporter.exportAsynchronously {
            timer?.cancel()
            let localFM = FileManager.default
            defer {
                if localFM.fileExists(atPath: stagingURL.path) { try? localFM.removeItem(at: stagingURL) }
            }
            if cancelHandle.isCancelled || exporter.status == .cancelled {
                completion(.failure(.cancelled)); return
            }
            guard exporter.status == .completed else {
                let reason = exporter.error?.localizedDescription ?? "Export status \(exporter.status.rawValue)"
                completion(.failure(.exportFailed(reason))); return
            }
            switch Self.verifyAndCommitStaging(stagingURL: stagingURL, requestedURL: stdOutput, exportAudioOnly: audioOnly, fileManager: localFM) {
            case .success(let committed):
                let warnings = committed.warning.map { [$0] } ?? []
                progress?(1.0)
                completion(.success(MediaMergeResult(
                    outputURL: committed.url,
                    outputBytes: committed.bytes,
                    durationSeconds: committed.duration > 0 ? committed.duration : fallbackDuration,
                    clipCount: clipCount,
                    warnings: warnings
                )))
            case .failure(let err):
                completion(.failure(err))
            }
        }
        return cancelHandle
    }
}

