import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

extension MediaArchiveBroker {
    // MARK: - Bitrate-Controlled MP4 Export (AVAssetReader / AVAssetWriter)

    public struct VideoBitratePlan: Sendable, Equatable {
        public let width: Int
        public let height: Int
        public let videoBitrate: Int
        public let audioBitrate: Int
    }

    public struct AACAudioSettingsPlan: Sendable, Equatable {
        public let sampleRate: Double
        public let channels: Int
        public let bitrate: Int
    }

    public static func resolveCompatibleAACSettings(
        sourceSampleRate: Double,
        sourceChannels: Int,
        requestedBitrate: Int
    ) -> AACAudioSettingsPlan {
        // CoreAudio MPEG-4 AAC-LC supported sample rates on macOS
        let supportedRates: [Double] = [8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000]
        let clampedRate: Double
        if !sourceSampleRate.isFinite || sourceSampleRate <= 0 {
            clampedRate = 44_100
        } else if sourceSampleRate > 48_000 {
            let is441Family = abs(sourceSampleRate.truncatingRemainder(dividingBy: 44_100)) < 1.0
            clampedRate = is441Family ? 44_100 : 48_000
        } else if sourceSampleRate < 8_000 {
            clampedRate = 8_000
        } else {
            clampedRate = supportedRates.min(by: { abs($0 - sourceSampleRate) < abs($1 - sourceSampleRate) }) ?? 44_100
        }

        let channels = max(1, min(2, sourceChannels > 0 ? sourceChannels : 2))

        // Valid AAC-LC bitrate range per sample rate and channel count on macOS AudioToolbox
        let (minBps, maxBps): (Int, Int)
        switch Int(clampedRate) {
        case 8_000:
            (minBps, maxBps) = channels == 1 ? (12_000, 24_000) : (24_000, 48_000)
        case 11_025, 12_000:
            (minBps, maxBps) = channels == 1 ? (16_000, 32_000) : (32_000, 64_000)
        case 16_000:
            (minBps, maxBps) = channels == 1 ? (24_000, 48_000) : (48_000, 96_000)
        case 22_050, 24_000:
            (minBps, maxBps) = channels == 1 ? (32_000, 64_000) : (64_000, 128_000)
        case 32_000:
            (minBps, maxBps) = channels == 1 ? (32_000, 96_000) : (64_000, 160_000)
        default: // 44_100, 48_000
            (minBps, maxBps) = channels == 1 ? (32_000, 128_000) : (64_000, 192_000)
        }

        let safeBitrate = max(minBps, min(maxBps, requestedBitrate))
        return AACAudioSettingsPlan(sampleRate: clampedRate, channels: channels, bitrate: safeBitrate)
    }

    public static func computeVideoBitratePlan(
        targetBytes: Int64,
        durationSeconds: Double,
        naturalSize: CGSize,
        preset: VideoTranscodePreset,
        hasAudio: Bool,
        safetyFactor: Double = 0.88,
        maxDimensionOverride: Double? = nil,
        sourceVideoBitrate: Int? = nil,
        sourceAudioBitrate: Int? = nil
    ) -> VideoBitratePlan {
        let safeDuration = max(0.1, durationSeconds)
        let totalBps = (Double(max(1, targetBytes)) * 8.0 * safetyFactor) / safeDuration

        let rawAudioBitrate: Int
        if hasAudio {
            if totalBps >= 1_200_000 {
                rawAudioBitrate = 128_000
            } else if totalBps >= 500_000 {
                rawAudioBitrate = 96_000
            } else if totalBps >= 240_000 {
                rawAudioBitrate = 64_000
            } else {
                rawAudioBitrate = max(32_000, min(48_000, Int((totalBps * 0.28).rounded())))
            }
        } else {
            rawAudioBitrate = 0
        }

        let audioBitrate: Int
        if hasAudio {
            if let srcAudioBps = sourceAudioBitrate, srcAudioBps > 0 {
                audioBitrate = min(rawAudioBitrate, max(12_000, srcAudioBps))
            } else {
                audioBitrate = rawAudioBitrate
            }
        } else {
            audioBitrate = 0
        }

        let rawVideoBps = totalBps - Double(audioBitrate)
        let targetVideoBitrate = max(60_000, Int(rawVideoBps.rounded()))
        let videoBitrate: Int
        if let srcVideoBps = sourceVideoBitrate, srcVideoBps > 0 {
            videoBitrate = min(targetVideoBitrate, max(60_000, srcVideoBps))
        } else {
            videoBitrate = targetVideoBitrate
        }

        let srcW = max(16.0, Double(abs(naturalSize.width)))
        let srcH = max(16.0, Double(abs(naturalSize.height)))
        let srcMaxDim = max(srcW, srcH)

        let presetMaxDim: Double
        switch preset {
        case .hd720:
            presetMaxDim = 1280
        case .medium:
            presetMaxDim = 640
        case .highest:
            presetMaxDim = srcMaxDim
        }

        let bitrateMaxDim: Double
        if targetVideoBitrate < 220_000 {
            bitrateMaxDim = 360
        } else if targetVideoBitrate < 450_000 {
            bitrateMaxDim = 480
        } else if targetVideoBitrate < 900_000 {
            bitrateMaxDim = 640
        } else if targetVideoBitrate < 1_800_000 {
            bitrateMaxDim = 960
        } else {
            bitrateMaxDim = srcMaxDim
        }

        let capDim: Double
        if let overrideDim = maxDimensionOverride {
            capDim = min(srcMaxDim, min(presetMaxDim, max(160.0, overrideDim)))
        } else {
            capDim = min(srcMaxDim, min(presetMaxDim, bitrateMaxDim))
        }
        let scale = capDim < srcMaxDim ? (capDim / srcMaxDim) : 1.0

        func evenDim(_ value: Double) -> Int {
            let floored = Int(floor(value / 2.0)) * 2
            return max(64, floored)
        }

        let outW = evenDim(srcW * scale)
        let outH = evenDim(srcH * scale)

        return VideoBitratePlan(
            width: outW,
            height: outH,
            videoBitrate: videoBitrate,
            audioBitrate: audioBitrate
        )
    }

    func exportVideoWithBitrateControl(
        inputURL: URL,
        requestedOutputURL: URL,
        safeOutputURL: URL,
        totalDuration: Double,
        targetBytes: Int64,
        options: VideoExportOptions,
        token: MediaExportCancellationToken,
        progress: (@Sendable (Double) -> Void)?,
        completion: @escaping @Sendable (Result<MediaExportResult, MediaArchiveError>) -> Void
    ) -> MediaExportCancellationToken {
        let startSec = max(0, options.trimStartSeconds ?? 0)
        let endSec: Double
        if let requestedEnd = options.trimEndSeconds {
            endSec = totalDuration > 0 ? min(requestedEnd, totalDuration) : requestedEnd
        } else {
            endSec = totalDuration
        }
        if endSec <= startSec {
            completion(.failure(.invalidTrimRange))
            return token
        }

        let effectiveDuration = max(0.1, endSec - startSec)
        let timeRange = CMTimeRange(
            start: CMTime(seconds: startSec, preferredTimescale: 600),
            duration: CMTime(seconds: endSec - startSec, preferredTimescale: 600)
        )

        let outputDir = safeOutputURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        } catch {
            completion(.failure(.fileOperationFailed(error.localizedDescription)))
            return token
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let asset = AVURLAsset(url: inputURL)
            guard let videoTrack = asset.tracks(withMediaType: .video).first else {
                completion(.failure(.noVideoTrack))
                return
            }
            let audioTrack: AVAssetTrack?
            if options.trackSelection.keepAudioTrackIDs != nil {
                audioTrack = MediaTrackPlanner.resolveSelectedAudioAVTracks(
                    in: asset,
                    url: inputURL,
                    selection: options.trackSelection
                ).first
            } else {
                audioTrack = asset.tracks(withMediaType: .audio).first
            }

            let sourceFileBytes = Int64((try? inputURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let rawAudioRate = audioTrack?.estimatedDataRate ?? 0
            let sourceAudioBitrate: Int? = (rawAudioRate.isFinite && rawAudioRate > 0) ? Int(rawAudioRate.rounded()) : nil

            let rawVideoRate = videoTrack.estimatedDataRate
            let sourceVideoBitrate: Int?
            if rawVideoRate.isFinite && rawVideoRate > 0 {
                sourceVideoBitrate = Int(rawVideoRate.rounded())
            } else if sourceFileBytes > 0 && totalDuration > 0 {
                let fileAvgBps = (Double(sourceFileBytes) * 8.0) / totalDuration
                let audioSub = Double(sourceAudioBitrate ?? 0)
                sourceVideoBitrate = max(60_000, Int(max(0, fileAvgBps - audioSub).rounded()))
            } else {
                sourceVideoBitrate = nil
            }

            let safety1 = 0.88
            let plan1 = Self.computeVideoBitratePlan(
                targetBytes: targetBytes,
                durationSeconds: effectiveDuration,
                naturalSize: videoTrack.naturalSize,
                preset: options.preset,
                hasAudio: audioTrack != nil,
                safetyFactor: safety1,
                sourceVideoBitrate: sourceVideoBitrate,
                sourceAudioBitrate: sourceAudioBitrate
            )

            let staging1 = MediaArchiveFileSafety.makeStagingFileURL(in: outputDir, fileExtension: "mp4")
            var chosenStaging: URL? = nil
            var extraStagings: [URL] = []
            defer {
                if fm.fileExists(atPath: staging1.path), chosenStaging != staging1 {
                    try? fm.removeItem(at: staging1)
                }
                for url in extraStagings where url != chosenStaging {
                    if fm.fileExists(atPath: url.path) {
                        try? fm.removeItem(at: url)
                    }
                }
            }

            let pass1Result = self.runReaderWriterPass(
                asset: asset,
                videoTrack: videoTrack,
                audioTrack: audioTrack,
                timeRange: timeRange,
                plan: plan1,
                outputURL: staging1,
                token: token,
                progressRange: (0.0, 0.70),
                progress: progress
            )

            let pass1Bytes: Int64
            switch pass1Result {
            case .success(let bytes):
                pass1Bytes = bytes
                chosenStaging = staging1
                self.bitratePassObserver?(1, plan1, bytes)
            case .failure(let err):
                try? fm.removeItem(at: staging1)
                completion(.failure(err))
                return
            }

            var finalBytes = pass1Bytes

            // 1차 결과가 목표 용량을 초과하면 최대 2회(총 3회)까지 보정 인코딩 수행.
            // - 미세 초과(ratio >= 0.72): 해상도는 유지하고 비트레이트만 비례 조정.
            // - 큰 초과(ratio < 0.72): 비트레이트 이중 삭감 없이 해상도를 비례 축소.
            // - 2차 결과가 목표를 여전히 초과하면 3차에서 추가 축소, 반대로 목표의 70% 미만으로 과도 축소되면
            //   [2차(너무 작음), 1차(너무 큼)] 구간을 보간해 목표에 가깝게 맞춘다.
            if pass1Bytes > targetBytes, !token.isCancelled {
                let ratio1 = Double(targetBytes) / Double(max(1, pass1Bytes))
                let dim1 = Double(max(plan1.width, plan1.height))

                let safety2: Double
                let dim2Override: Double
                if ratio1 >= 0.72 {
                    // 미세 초과: 해상도 유지, 비트레이트를 충분히 내려 실제 출력 크기를 목표 이하로 유도
                    safety2 = max(0.32, min(0.75, safety1 * ratio1 * 0.72))
                    dim2Override = dim1
                } else {
                    // 큰 초과: 해상도 축소 시 비트레이트를 동시에 깎지 않고 목표 수준(0.96) 유지
                    safety2 = 0.96
                    dim2Override = max(160.0, dim1 * max(0.48, min(0.92, sqrt(max(0.15, ratio1)) * 1.05)))
                }

                let plan2 = Self.computeVideoBitratePlan(
                    targetBytes: targetBytes,
                    durationSeconds: effectiveDuration,
                    naturalSize: videoTrack.naturalSize,
                    preset: options.preset,
                    hasAudio: audioTrack != nil,
                    safetyFactor: safety2,
                    maxDimensionOverride: dim2Override,
                    sourceVideoBitrate: sourceVideoBitrate,
                    sourceAudioBitrate: sourceAudioBitrate
                )

                var pass2Bytes: Int64? = nil
                var staging2URL: URL? = nil
                if plan2 != plan1 {
                    let s2 = MediaArchiveFileSafety.makeStagingFileURL(in: outputDir, fileExtension: "mp4")
                    extraStagings.append(s2)
                    let pass2Result = self.runReaderWriterPass(
                        asset: asset,
                        videoTrack: videoTrack,
                        audioTrack: audioTrack,
                        timeRange: timeRange,
                        plan: plan2,
                        outputURL: s2,
                        token: token,
                        progressRange: (0.70, 0.88),
                        progress: progress
                    )
                    switch pass2Result {
                    case .success(let bytes2):
                        self.bitratePassObserver?(2, plan2, bytes2)
                        pass2Bytes = bytes2
                        staging2URL = s2
                        if bytes2 > 0 && bytes2 < finalBytes {
                            let prev = chosenStaging
                            chosenStaging = s2
                            finalBytes = bytes2
                            if let prev, prev != s2 { try? fm.removeItem(at: prev) }
                        } else {
                            try? fm.removeItem(at: s2)
                        }
                    case .failure(let err):
                        try? fm.removeItem(at: s2)
                        if err == .cancelled {
                            if let chosen = chosenStaging { try? fm.removeItem(at: chosen) }
                            completion(.failure(.cancelled))
                            return
                        }
                    }
                }

                // 3차 보정(최대 3회):
                // (a) 2차가 여전히 목표 초과 -> 추가 축소
                // (b) 2차가 목표 이하이지만 70% 미만으로 과도 축소 -> 1차(초과)와 2차(미달) 사이를 보간
                if let bytes2 = pass2Bytes, !token.isCancelled {
                    let dim2 = Double(max(plan2.width, plan2.height))
                    let lowerBoundBytes = Int64(Double(targetBytes) * 0.70)
                    var plan3Candidate: VideoBitratePlan? = nil

                    if bytes2 > targetBytes {
                        let ratio2 = Double(targetBytes) / Double(max(1, bytes2))
                        let safety3: Double
                        let dim3Override: Double
                        if dim2 >= dim1 - 2.0 {
                            // 2차에서 해상도를 유지했는데도 초과 -> 3차에서 해상도를 완만히 줄이되 비트레이트는 이중 삭감하지 않음
                            safety3 = min(1.02, max(0.85, safety1 * 1.05))
                            dim3Override = max(160.0, dim2 * max(0.65, min(0.90, sqrt(max(0.15, ratio2)) * 0.96)))
                        } else if ratio2 >= 0.82 {
                            safety3 = max(0.18, min(safety2 * 0.94, safety2 * ratio2 * 0.92))
                            dim3Override = dim2
                        } else {
                            safety3 = max(0.18, min(safety2 * 0.94, safety2 * ratio2 * 0.90))
                            dim3Override = max(160.0, dim2 * min(0.90, sqrt(max(0.15, ratio2)) * 0.96))
                        }
                        let p3 = Self.computeVideoBitratePlan(
                            targetBytes: targetBytes,
                            durationSeconds: effectiveDuration,
                            naturalSize: videoTrack.naturalSize,
                            preset: options.preset,
                            hasAudio: audioTrack != nil,
                            safetyFactor: safety3,
                            maxDimensionOverride: dim3Override,
                            sourceVideoBitrate: sourceVideoBitrate,
                            sourceAudioBitrate: sourceAudioBitrate
                        )
                        if p3 != plan2 && p3 != plan1 {
                            plan3Candidate = p3
                        }
                    } else if bytes2 > 0 && bytes2 < lowerBoundBytes {
                        // 2차가 목표의 70% 미만으로 과도 축소 -> 실측 출력 비율을 반영해 비트레이트를 상향 보정
                        let desiredBytes = Double(targetBytes) * 0.88
                        let gain = desiredBytes / Double(max(1, bytes2))

                        let safety3: Double
                        let dim3Override: Double
                        if dim2 < dim1 {
                            safety3 = min(1.38, max(safety2 * 1.15, safety2 * min(1.85, gain * 0.95)))
                            if gain > 1.75 {
                                dim3Override = min(dim1, dim2 * 1.08)
                            } else {
                                dim3Override = dim2
                            }
                        } else {
                            let span = Double(max(1, pass1Bytes - bytes2))
                            let t = max(0.15, min(0.85, (desiredBytes - Double(bytes2)) / span))
                            safety3 = min(safety1 * 0.96, safety2 + (safety1 - safety2) * t)
                            dim3Override = dim1
                        }
                        let p3 = Self.computeVideoBitratePlan(
                            targetBytes: targetBytes,
                            durationSeconds: effectiveDuration,
                            naturalSize: videoTrack.naturalSize,
                            preset: options.preset,
                            hasAudio: audioTrack != nil,
                            safetyFactor: safety3,
                            maxDimensionOverride: dim3Override,
                            sourceVideoBitrate: sourceVideoBitrate,
                            sourceAudioBitrate: sourceAudioBitrate
                        )
                        if p3 != plan2 && p3 != plan1 {
                            plan3Candidate = p3
                        }
                    }

                    if let plan3 = plan3Candidate {
                        let s3 = MediaArchiveFileSafety.makeStagingFileURL(in: outputDir, fileExtension: "mp4")
                        extraStagings.append(s3)
                        let pass3Result = self.runReaderWriterPass(
                            asset: asset,
                            videoTrack: videoTrack,
                            audioTrack: audioTrack,
                            timeRange: timeRange,
                            plan: plan3,
                            outputURL: s3,
                            token: token,
                            progressRange: (0.88, 0.99),
                            progress: progress
                        )
                        switch pass3Result {
                        case .success(let bytes3):
                            self.bitratePassObserver?(3, plan3, bytes3)
                            let shouldAdoptPass3: Bool
                            if finalBytes <= targetBytes {
                                // 이미 목표 이하 결과가 있으면, 3차도 목표 이하이면서 더 목표에 가까운 경우에만 채택
                                shouldAdoptPass3 = (bytes3 > 0 && bytes3 <= targetBytes && bytes3 > finalBytes)
                            } else {
                                // 아직 목표 초과 상태면 더 작은 결과 채택
                                shouldAdoptPass3 = (bytes3 > 0 && bytes3 < finalBytes)
                            }
                            if shouldAdoptPass3 {
                                let prev = chosenStaging
                                chosenStaging = s3
                                finalBytes = bytes3
                                if let prev, prev != s3 { try? fm.removeItem(at: prev) }
                            } else {
                                try? fm.removeItem(at: s3)
                            }
                        case .failure(let err):
                            try? fm.removeItem(at: s3)
                            if err == .cancelled {
                                if let chosen = chosenStaging { try? fm.removeItem(at: chosen) }
                                if let s2 = staging2URL, fm.fileExists(atPath: s2.path) { try? fm.removeItem(at: s2) }
                                completion(.failure(.cancelled))
                                return
                            }
                        }
                    }
                }
            }

            if token.isCancelled {
                if let chosen = chosenStaging { try? fm.removeItem(at: chosen) }
                if fm.fileExists(atPath: staging1.path) { try? fm.removeItem(at: staging1) }
                for url in extraStagings where fm.fileExists(atPath: url.path) {
                    try? fm.removeItem(at: url)
                }
                completion(.failure(.cancelled))
                return
            }

            guard let validStaging = chosenStaging else {
                completion(.failure(.outputVerificationFailed))
                return
            }

            let outAsset = AVURLAsset(url: validStaging)
            let outDuration = CMTimeGetSeconds(outAsset.duration)
            let hasVideo = !outAsset.tracks(withMediaType: .video).isEmpty
            let hasExpectedAudio = (audioTrack == nil) || !outAsset.tracks(withMediaType: .audio).isEmpty
            guard finalBytes > 0, hasVideo, hasExpectedAudio else {
                try? fm.removeItem(at: validStaging)
                completion(.failure(.outputVerificationFailed))
                return
            }

            let finalURL = MediaArchiveFileSafety.uniqueOutputURL(for: safeOutputURL)
            do {
                try fm.moveItem(at: validStaging, to: finalURL)
            } catch {
                try? fm.removeItem(at: validStaging)
                completion(.failure(.fileOperationFailed(error.localizedDescription)))
                return
            }

            // completion 호출 전 남은 임시 스테이징 파일을 모두 즉시 정리
            if fm.fileExists(atPath: staging1.path) { try? fm.removeItem(at: staging1) }
            for url in extraStagings where fm.fileExists(atPath: url.path) {
                try? fm.removeItem(at: url)
            }

            var warnings: [MediaArchiveWarning] = []
            if finalBytes > targetBytes {
                warnings.append(.targetSizeMissed(targetBytes: targetBytes, actualBytes: finalBytes))
            }
            if finalURL.lastPathComponent != requestedOutputURL.standardizedFileURL.lastPathComponent {
                warnings.append(.renamedToAvoidOverwrite(
                    originalName: requestedOutputURL.lastPathComponent,
                    actualName: finalURL.lastPathComponent
                ))
            }

            progress?(1.0)
            completion(.success(MediaExportResult(
                outputURL: finalURL,
                outputBytes: finalBytes,
                durationSeconds: outDuration.isFinite ? max(0, outDuration) : 0,
                warnings: warnings
            )))
        }

        return token
    }

    private func runReaderWriterPass(
        asset: AVURLAsset,
        videoTrack: AVAssetTrack,
        audioTrack: AVAssetTrack?,
        timeRange: CMTimeRange,
        plan: VideoBitratePlan,
        outputURL: URL,
        token: MediaExportCancellationToken,
        progressRange: (Double, Double),
        progress: (@Sendable (Double) -> Void)?
    ) -> Result<Int64, MediaArchiveError> {
        if token.isCancelled {
            return .failure(.cancelled)
        }

        let reader: AVAssetReader
        let writer: AVAssetWriter
        do {
            reader = try AVAssetReader(asset: asset)
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            return .failure(.exportFailed(error.localizedDescription))
        }

        let fm = FileManager.default
        let writerTempDir = fm.temporaryDirectory.appendingPathComponent("modiv-avwriter-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: writerTempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: writerTempDir) }

        reader.timeRange = timeRange
        writer.shouldOptimizeForNetworkUse = true
        writer.directoryForTemporaryFiles = writerTempDir

        // Video reader/writer setup
        let readerVideoSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        ]
        let readerVideoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: readerVideoSettings)
        readerVideoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(readerVideoOutput) else {
            return .failure(.exportFailed("Cannot add video reader output"))
        }
        reader.add(readerVideoOutput)

        let nominalFPS = videoTrack.nominalFrameRate > 0 ? Int(videoTrack.nominalFrameRate.rounded()) : 30
        let maxBytesPerSec = max(10_000, Int((Double(plan.videoBitrate) / 8.0) * 1.12))
        let writerVideoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: plan.width,
            AVVideoHeightKey: plan.height,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: plan.videoBitrate,
                kVTCompressionPropertyKey_DataRateLimits as String: [maxBytesPerSec, 1.0],
                AVVideoExpectedSourceFrameRateKey: max(1, nominalFPS),
                AVVideoMaxKeyFrameIntervalKey: max(30, nominalFPS * 2),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264MainAutoLevel
            ]
        ]
        let writerVideoInput = AVAssetWriterInput(mediaType: .video, outputSettings: writerVideoSettings)
        writerVideoInput.expectsMediaDataInRealTime = false
        writerVideoInput.transform = videoTrack.preferredTransform
        guard writer.canAdd(writerVideoInput) else {
            return .failure(.exportFailed("Cannot add video writer input"))
        }
        writer.add(writerVideoInput)

        // Optional Audio reader/writer setup (never silently drop audio if an audio track exists)
        var readerAudioOutput: AVAssetReaderTrackOutput?
        var writerAudioInput: AVAssetWriterInput?
        if let audioTrack {
            var sourceSampleRate: Double = 44_100
            var sourceChannels: Int = 2
            if let descAny = audioTrack.formatDescriptions.first {
                let desc = descAny as! CMAudioFormatDescription
                if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                    if asbd.mSampleRate > 0 { sourceSampleRate = asbd.mSampleRate }
                    if asbd.mChannelsPerFrame > 0 { sourceChannels = Int(asbd.mChannelsPerFrame) }
                }
            }

            let requestedAudioBitrate = plan.audioBitrate > 0 ? plan.audioBitrate : 64_000
            var aacPlan = Self.resolveCompatibleAACSettings(
                sourceSampleRate: sourceSampleRate,
                sourceChannels: sourceChannels,
                requestedBitrate: requestedAudioBitrate
            )

            var writerAudioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: aacPlan.sampleRate,
                AVNumberOfChannelsKey: aacPlan.channels,
                AVEncoderBitRateKey: aacPlan.bitrate
            ]

            if !writer.canApply(outputSettings: writerAudioSettings, forMediaType: .audio) {
                let fallbackBitrate = aacPlan.channels == 1 ? 64_000 : 96_000
                aacPlan = AACAudioSettingsPlan(sampleRate: 44_100, channels: aacPlan.channels, bitrate: fallbackBitrate)
                writerAudioSettings = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: aacPlan.sampleRate,
                    AVNumberOfChannelsKey: aacPlan.channels,
                    AVEncoderBitRateKey: aacPlan.bitrate
                ]
            }

            guard writer.canApply(outputSettings: writerAudioSettings, forMediaType: .audio) else {
                return .failure(.exportFailed("Incompatible AAC audio settings for export"))
            }

            let readerAudioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: aacPlan.sampleRate,
                AVNumberOfChannelsKey: aacPlan.channels,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let rAudio = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: readerAudioSettings)
            rAudio.alwaysCopiesSampleData = false

            let wAudio = AVAssetWriterInput(mediaType: .audio, outputSettings: writerAudioSettings)
            wAudio.expectsMediaDataInRealTime = false

            guard reader.canAdd(rAudio), writer.canAdd(wAudio) else {
                return .failure(.exportFailed("Cannot add audio reader/writer track"))
            }
            reader.add(rAudio)
            writer.add(wAudio)
            readerAudioOutput = rAudio
            writerAudioInput = wAudio
        }

        token.setCancelHandler {
            reader.cancelReading()
            writer.cancelWriting()
        }

        guard reader.startReading() else {
            return .failure(.exportFailed(reader.error?.localizedDescription ?? "AVAssetReader failed to start"))
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            return .failure(.exportFailed(writer.error?.localizedDescription ?? "AVAssetWriter failed to start"))
        }

        writer.startSession(atSourceTime: timeRange.start)

        let group = DispatchGroup()
        let startSec = CMTimeGetSeconds(timeRange.start)
        let durSec = max(0.1, CMTimeGetSeconds(timeRange.duration))
        let pMin = progressRange.0
        let pSpan = max(0, progressRange.1 - progressRange.0)

        // Video pumping
        group.enter()
        let videoQueue = DispatchQueue(label: "modiv.mediaconv.video.pump")
        var videoDone = false
        var lastReportedFraction: Double = -1
        writerVideoInput.requestMediaDataWhenReady(on: videoQueue) {
            while writerVideoInput.isReadyForMoreMediaData && !videoDone {
                if token.isCancelled {
                    videoDone = true
                    writerVideoInput.markAsFinished()
                    reader.cancelReading()
                    group.leave()
                    return
                }
                if let sample = readerVideoOutput.copyNextSampleBuffer() {
                    if let progress {
                        let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
                        if pts.isFinite {
                            let localFrac = max(0, min(1, (pts - startSec) / durSec))
                            if localFrac - lastReportedFraction >= 0.02 {
                                lastReportedFraction = localFrac
                                progress(pMin + pSpan * localFrac)
                            }
                        }
                    }
                    if !writerVideoInput.append(sample) {
                        videoDone = true
                        writerVideoInput.markAsFinished()
                        reader.cancelReading()
                        group.leave()
                        return
                    }
                } else {
                    videoDone = true
                    writerVideoInput.markAsFinished()
                    group.leave()
                    return
                }
            }
        }

        // Audio pumping
        if let rAudio = readerAudioOutput, let wAudio = writerAudioInput {
            group.enter()
            let audioQueue = DispatchQueue(label: "modiv.mediaconv.audio.pump")
            var audioDone = false
            wAudio.requestMediaDataWhenReady(on: audioQueue) {
                while wAudio.isReadyForMoreMediaData && !audioDone {
                    if token.isCancelled {
                        audioDone = true
                        wAudio.markAsFinished()
                        reader.cancelReading()
                        group.leave()
                        return
                    }
                    if let sample = rAudio.copyNextSampleBuffer() {
                        if !wAudio.append(sample) {
                            audioDone = true
                            wAudio.markAsFinished()
                            reader.cancelReading()
                            group.leave()
                            return
                        }
                    } else {
                        audioDone = true
                        wAudio.markAsFinished()
                        group.leave()
                        return
                    }
                }
            }
        }

        group.wait()

        if token.isCancelled {
            reader.cancelReading()
            writer.cancelWriting()
            return .failure(.cancelled)
        }

        if reader.status == .failed {
            writer.cancelWriting()
            return .failure(.exportFailed(reader.error?.localizedDescription ?? "AVAssetReader failed"))
        }

        let finishSema = DispatchSemaphore(value: 0)
        writer.finishWriting {
            finishSema.signal()
        }
        finishSema.wait()

        if token.isCancelled {
            return .failure(.cancelled)
        }

        guard writer.status == .completed else {
            return .failure(.exportFailed(writer.error?.localizedDescription ?? "AVAssetWriter status \(writer.status.rawValue)"))
        }

        let outBytes = Int64((try? outputURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard outBytes > 0 else {
            return .failure(.outputVerificationFailed)
        }
        return .success(outBytes)
    }
}
