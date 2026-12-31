import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class MediaConvRound22Tests: XCTestCase {
    private var tempRoot: URL!
    private let broker = MediaArchiveBroker()

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModivMediaConvR22-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func makeRGBAImage(
        width: Int,
        height: Int,
        fill: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)
    ) throws -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b, a) = fill(x, y)
                let idx = (y * width + x) * 4
                bytes[idx] = r
                bytes[idx + 1] = g
                bytes[idx + 2] = b
                bytes[idx + 3] = a
            }
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ), let img = ctx.makeImage() else {
            throw NSError(domain: "MediaConvR22Test", code: 1)
        }
        return img
    }

    private func writeImage(
        _ image: CGImage,
        to url: URL,
        utType: CFString,
        properties: [CFString: Any] = [:]
    ) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, utType, 1, nil) else {
            throw NSError(domain: "MediaConvR22Test", code: 2)
        }
        CGImageDestinationAddImage(dest, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func readPixelRGB(at url: URL, x: Int, y: Int) throws -> (r: UInt8, g: UInt8, b: UInt8) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw NSError(domain: "MediaConvR22Test", code: 3)
        }
        let w = img.width
        let h = img.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: &bytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw NSError(domain: "MediaConvR22Test", code: 4)
        }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let idx = (y * w + x) * 4
        return (bytes[idx], bytes[idx + 1], bytes[idx + 2])
    }

    private func runProcess(_ executable: String, args: [String], cwd: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        if let cwd { process.currentDirectoryURL = cwd }
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "\(executable) \(args.joined(separator: " ")) failed")
    }

    private func createSyntheticVideo(
        at url: URL,
        durationSeconds: Double = 2.0,
        width: Int = 160,
        height: Int = 120,
        fps: Int32 = 15,
        videoBitrate: Int? = nil,
        noisy: Bool = false,
        includeAudio: Bool = true,
        audioSampleRate: Double = 44100.0,
        audioChannels: Int = 1,
        usePCMAudio: Bool = false,
        preferredTransform: CGAffineTransform = .identity
    ) throws {
        let totalFrames = Int(durationSeconds * Double(fps))

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)

        var videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ]
        if let videoBitrate {
            videoSettings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: videoBitrate,
                AVVideoMaxKeyFrameIntervalKey: Int(fps)
            ]
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = preferredTransform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )
        writer.add(videoInput)

        let sampleRate = audioSampleRate
        let channels = max(1, audioChannels)
        var audioInput: AVAssetWriterInput?
        if includeAudio {
            let audioSettings: [String: Any]
            if usePCMAudio {
                audioSettings = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: sampleRate,
                    AVNumberOfChannelsKey: channels,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
            } else {
                audioSettings = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: sampleRate,
                    AVNumberOfChannelsKey: channels,
                    AVEncoderBitRateKey: 64_000
                ]
            }
            let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            aInput.expectsMediaDataInRealTime = false
            writer.add(aInput)
            audioInput = aInput
        }

        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        let group = DispatchGroup()

        group.enter()
        let videoQueue = DispatchQueue(label: "test.video.writer")
        var frameIdx = 0
        var videoDone = false
        var prngState: UInt64 = 0x9E37_79B9_7F4A_7C15
        videoInput.requestMediaDataWhenReady(on: videoQueue) {
            guard !videoDone else { return }
            while videoInput.isReadyForMoreMediaData && frameIdx < totalFrames {
                var pixelBufferOut: CVPixelBuffer?
                CVPixelBufferCreate(
                    kCFAllocatorDefault,
                    width,
                    height,
                    kCVPixelFormatType_32BGRA,
                    nil,
                    &pixelBufferOut
                )
                if let pb = pixelBufferOut {
                    CVPixelBufferLockBaseAddress(pb, [])
                    if let base = CVPixelBufferGetBaseAddress(pb) {
                        let rowBytes = CVPixelBufferGetBytesPerRow(pb)
                        if noisy {
                            // Fast native random bytes so H.264 encoder faces realistic high-entropy noise
                            arc4random_buf(base, rowBytes * height)
                        } else {
                            let colorByte = UInt8((frameIdx * 12) % 255)
                            memset(base, Int32(colorByte), rowBytes * height)
                        }
                    }
                    CVPixelBufferUnlockBaseAddress(pb, [])
                    let pts = CMTime(value: CMTimeValue(frameIdx), timescale: fps)
                    adaptor.append(pb, withPresentationTime: pts)
                }
                frameIdx += 1
            }
            if frameIdx >= totalFrames {
                videoDone = true
                videoInput.markAsFinished()
                group.leave()
            }
        }

        // Append PCM audio buffers covering durationSeconds when includeAudio == true
        if let audioInput {
            let totalSamples = Int(sampleRate * durationSeconds)
            let chunkSamples = 1024
            let bytesPerFrame = UInt32(2 * channels)
            var asbd = AudioStreamBasicDescription(
                mSampleRate: sampleRate,
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                mBytesPerPacket: bytesPerFrame,
                mFramesPerPacket: 1,
                mBytesPerFrame: bytesPerFrame,
                mChannelsPerFrame: UInt32(channels),
                mBitsPerChannel: 16,
                mReserved: 0
            )
            var formatDesc: CMAudioFormatDescription?
            CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                asbd: &asbd,
                layoutSize: 0,
                layout: nil,
                magicCookieSize: 0,
                magicCookie: nil,
                extensions: nil,
                formatDescriptionOut: &formatDesc
            )

            group.enter()
            let audioQueue = DispatchQueue(label: "test.audio.writer")
            var writtenSamples = 0
            var audioDone = false
            audioInput.requestMediaDataWhenReady(on: audioQueue) {
                guard !audioDone else { return }
                guard let formatDesc else {
                    audioDone = true
                    audioInput.markAsFinished()
                    group.leave()
                    return
                }
                while audioInput.isReadyForMoreMediaData && writtenSamples < totalSamples {
                    let count = min(chunkSamples, totalSamples - writtenSamples)
                    let byteCount = count * Int(bytesPerFrame)
                var samples = [Int16](repeating: 0, count: count * channels)
                for i in 0..<count {
                    let t = Double(writtenSamples + i) / sampleRate
                    let val = Int16(sin(2.0 * .pi * 440.0 * t) * 8000.0)
                    for ch in 0..<channels {
                        samples[i * channels + ch] = val
                    }
                }
                var blockBuffer: CMBlockBuffer?
                CMBlockBufferCreateWithMemoryBlock(
                    allocator: kCFAllocatorDefault,
                    memoryBlock: nil,
                    blockLength: byteCount,
                    blockAllocator: kCFAllocatorDefault,
                    customBlockSource: nil,
                    offsetToData: 0,
                    dataLength: byteCount,
                    flags: 0,
                    blockBufferOut: &blockBuffer
                )
                if let blockBuffer {
                    samples.withUnsafeBytes { raw in
                        if let ptr = raw.baseAddress {
                            CMBlockBufferReplaceDataBytes(
                                with: ptr,
                                blockBuffer: blockBuffer,
                                offsetIntoDestination: 0,
                                dataLength: byteCount
                            )
                        }
                    }
                    var sampleBuffer: CMSampleBuffer?
                    let pts = CMTime(value: CMTimeValue(writtenSamples), timescale: CMTimeScale(sampleRate))
                    var timing = CMSampleTimingInfo(
                        duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
                        presentationTimeStamp: pts,
                        decodeTimeStamp: .invalid
                    )
                    CMSampleBufferCreate(
                        allocator: kCFAllocatorDefault,
                        dataBuffer: blockBuffer,
                        dataReady: true,
                        makeDataReadyCallback: nil,
                        refcon: nil,
                        formatDescription: formatDesc,
                        sampleCount: count,
                        sampleTimingEntryCount: 1,
                        sampleTimingArray: &timing,
                        sampleSizeEntryCount: 0,
                        sampleSizeArray: nil,
                        sampleBufferOut: &sampleBuffer
                    )
                    if let sampleBuffer {
                        audioInput.append(sampleBuffer)
                    }
                }
                writtenSamples += count
            }
            if writtenSamples >= totalSamples {
                audioDone = true
                audioInput.markAsFinished()
                group.leave()
            }
        }
        }

        XCTAssertEqual(group.wait(timeout: .now() + 90.0), .success, "Synthetic video writer timed out")

        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting {
            sem.signal()
        }
        sem.wait()
        XCTAssertEqual(writer.status, .completed, "Synthetic video writer failed: \(writer.error?.localizedDescription ?? "none")")
    }

    // MARK: - 1. Source & Existing File Protection (Priority 1)

    func testSameInputOutputRejectedForImageIncludingSymlinkAndCaseVariant() throws {
        let img = try makeRGBAImage(width: 24, height: 24) { _, _ in (40, 120, 220, 255) }
        let inputURL = tempRoot.appendingPathComponent("sample.png")
        try writeImage(img, to: inputURL, utType: UTType.png.identifier as CFString)
        let originalData = try Data(contentsOf: inputURL)

        // 1) Direct same path
        let res1 = broker.convertImageDetailed(inputURL: inputURL, outputURL: inputURL, format: .png, quality: 0.9)
        if case .failure(let err) = res1 {
            XCTAssertEqual(err, .sameInputAndOutput)
        } else {
            XCTFail("Expected .sameInputAndOutput for direct same path")
        }

        // 2) Symlink pointing to input
        let symlinkURL = tempRoot.appendingPathComponent("sample_link.png")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: inputURL)
        let res2 = broker.convertImageDetailed(inputURL: inputURL, outputURL: symlinkURL, format: .png, quality: 0.9)
        if case .failure(let err) = res2 {
            XCTAssertEqual(err, .sameInputAndOutput)
        } else {
            XCTFail("Expected .sameInputAndOutput for symlink pointing to input")
        }

        // 3) Case-variant path on case-insensitive APFS
        let upperURL = tempRoot.appendingPathComponent("SAMPLE.PNG")
        if MediaArchiveFileSafety.areSameFile(inputURL, upperURL) {
            let res3 = broker.convertImageDetailed(inputURL: inputURL, outputURL: upperURL, format: .png, quality: 0.9)
            if case .failure(let err) = res3 {
                XCTAssertEqual(err, .sameInputAndOutput)
            } else {
                XCTFail("Expected .sameInputAndOutput for case-variant path")
            }
        }

        // Original bytes must remain untouched
        XCTAssertEqual(try Data(contentsOf: inputURL), originalData)
    }

    func testExistingOutputNotOverwrittenCreatesUniqueNameAndPreservesOriginal() throws {
        let img = try makeRGBAImage(width: 32, height: 32) { _, _ in (20, 180, 90, 255) }
        let inputURL = tempRoot.appendingPathComponent("photo.png")
        try writeImage(img, to: inputURL, utType: UTType.png.identifier as CFString)

        let existingOut = tempRoot.appendingPathComponent("result.jpg")
        let sentinel = Data("EXISTING_OUTPUT_DO_NOT_OVERWRITE".utf8)
        try sentinel.write(to: existingOut)

        let res = broker.convertImageDetailed(inputURL: inputURL, outputURL: existingOut, format: .jpeg, quality: 0.85)
        switch res {
        case .success(let info):
            XCTAssertNotEqual(info.outputURL.standardizedFileURL, existingOut.standardizedFileURL)
            XCTAssertEqual(info.outputURL.lastPathComponent, "result (1).jpg")
            XCTAssertTrue(FileManager.default.fileExists(atPath: info.outputURL.path))
            XCTAssertTrue(info.warnings.contains { warning in
                if case .renamedToAvoidOverwrite = warning { return true }
                return false
            })
        case .failure(let err):
            XCTFail("Unexpected failure: \(err)")
        }

        // Existing file must remain completely untouched
        XCTAssertEqual(try Data(contentsOf: existingOut), sentinel)

        // Verify .tar.gz compound extension unique naming
        let existingTar = tempRoot.appendingPathComponent("bundle.tar.gz")
        try sentinel.write(to: existingTar)
        let uniqueTar = MediaArchiveFileSafety.uniqueOutputURL(for: existingTar)
        XCTAssertEqual(uniqueTar.lastPathComponent, "bundle (1).tar.gz")
    }

    func testCleanZipNeverAppendsToExistingArchive() throws {
        let srcDir = tempRoot.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        let fileA = srcDir.appendingPathComponent("a.txt")
        let fileB = srcDir.appendingPathComponent("b.txt")
        let dsStore = srcDir.appendingPathComponent(".DS_Store")
        try Data("alpha".utf8).write(to: fileA)
        try Data("beta".utf8).write(to: fileB)
        try Data("junk".utf8).write(to: dsStore)

        let requestedZip = tempRoot.appendingPathComponent("Project_clean.zip")
        let first = broker.createCleanArchiveDetailed(sourceDir: srcDir, outputURL: requestedZip, format: .zipClean)
        guard case .success(let firstRes) = first else {
            return XCTFail("First clean archive failed: \(first)")
        }
        XCTAssertEqual(firstRes.outputURL.lastPathComponent, "Project_clean.zip")
        let firstReport = broker.inspectZipArchive(archiveURL: firstRes.outputURL)
        XCTAssertEqual(firstReport.status, .safe)
        XCTAssertTrue(firstReport.entryNames.contains { $0.hasSuffix("a.txt") })
        XCTAssertTrue(firstReport.entryNames.contains { $0.hasSuffix("b.txt") })
        XCTAssertFalse(firstReport.entryNames.contains { $0.contains(".DS_Store") })
        let firstArchiveBytes = try Data(contentsOf: firstRes.outputURL)

        // Remove b.txt, then archive again to the SAME requested URL
        try FileManager.default.removeItem(at: fileB)
        let second = broker.createCleanArchiveDetailed(sourceDir: srcDir, outputURL: requestedZip, format: .zipClean)
        guard case .success(let secondRes) = second else {
            return XCTFail("Second clean archive failed: \(second)")
        }
        // Must create a brand-new unique archive without touching or appending to the old one
        XCTAssertEqual(secondRes.outputURL.lastPathComponent, "Project_clean (1).zip")
        XCTAssertEqual(try Data(contentsOf: firstRes.outputURL), firstArchiveBytes)

        let secondReport = broker.inspectZipArchive(archiveURL: secondRes.outputURL)
        XCTAssertEqual(secondReport.status, .safe)
        XCTAssertTrue(secondReport.entryNames.contains { $0.hasSuffix("a.txt") })
        XCTAssertFalse(secondReport.entryNames.contains { $0.hasSuffix("b.txt") }, "Stale b.txt leaked into second archive!")
    }

    func testSafeExtractNeverOverwritesExistingDestinationDir() throws {
        let srcDir = tempRoot.appendingPathComponent("Pack", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try Data("NEW_CONTENT".utf8).write(to: srcDir.appendingPathComponent("readme.txt"))

        let zipURL = tempRoot.appendingPathComponent("Pack.zip")
        guard case .success = broker.createCleanArchiveDetailed(sourceDir: srcDir, outputURL: zipURL, format: .zipClean) else {
            return XCTFail("Failed to create test ZIP")
        }

        // Pre-populate destination directory with existing file
        let destDir = tempRoot.appendingPathComponent("Extracted", isDirectory: true)
        let existingSub = destDir.appendingPathComponent("Pack", isDirectory: true)
        try FileManager.default.createDirectory(at: existingSub, withIntermediateDirectories: true)
        let existingFile = existingSub.appendingPathComponent("readme.txt")
        try Data("OLD_EXISTING_CONTENT".utf8).write(to: existingFile)

        let extractRes = broker.safeExtractZipDetailed(archiveURL: zipURL, destinationDir: destDir)
        guard case .success(let info) = extractRes else {
            return XCTFail("Extract failed: \(extractRes)")
        }
        XCTAssertNotEqual(info.destinationURL.standardizedFileURL, destDir.standardizedFileURL)
        XCTAssertEqual(info.destinationURL.lastPathComponent, "Extracted (1)")

        // Existing file untouched
        XCTAssertEqual(try String(contentsOf: existingFile, encoding: .utf8), "OLD_EXISTING_CONTENT")
        // Newly extracted file exists in unique directory
        let extractedFile = info.destinationURL.appendingPathComponent("Pack/readme.txt")
        XCTAssertEqual(try String(contentsOf: extractedFile, encoding: .utf8), "NEW_CONTENT")
    }

    func testFailureLeavesNoStagingTempFiles() throws {
        let corruptURL = tempRoot.appendingPathComponent("corrupt.png")
        try Data("NOT_A_REAL_PNG".utf8).write(to: corruptURL)
        let outURL = tempRoot.appendingPathComponent("out.jpg")

        let res = broker.convertImageDetailed(inputURL: corruptURL, outputURL: outURL, format: .jpeg, quality: 0.85)
        if case .success = res {
            XCTFail("Corrupt image should not succeed")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: outURL.path))

        let entries = try FileManager.default.contentsOfDirectory(atPath: tempRoot.path)
        XCTAssertFalse(entries.contains { $0.hasPrefix(".modiv-tmp-") || $0.hasPrefix(".modiv-extract-") })
    }

    // MARK: - 2. Image Conversion Accuracy (Priority 2)

    func testExifOrientationAppliedWithoutResizeForBothStripModes() throws {
        // Landscape raw image 80x40: left half RED, right half BLUE.
        // With EXIF orientation 6 (90° CW), displayed upright should be 40x80
        // with TOP half RED and BOTTOM half BLUE.
        let raw = try makeRGBAImage(width: 80, height: 40) { x, _ in
            x < 40 ? (230, 30, 30, 255) : (30, 60, 230, 255)
        }
        let orientedInput = tempRoot.appendingPathComponent("portrait_exif6.jpg")
        try writeImage(
            raw,
            to: orientedInput,
            utType: UTType.jpeg.identifier as CFString,
            properties: [
                kCGImagePropertyOrientation: 6,
                kCGImageDestinationLossyCompressionQuality: 0.98
            ]
        )

        for strip in [true, false] {
            let outURL = tempRoot.appendingPathComponent("upright_strip_\(strip).jpg")
            let res = broker.convertImageDetailed(
                inputURL: orientedInput,
                outputURL: outURL,
                format: .jpeg,
                quality: 0.98,
                maxDimension: nil,
                stripMetadata: strip
            )
            guard case .success(let info) = res else {
                return XCTFail("Convert failed for strip=\(strip): \(res)")
            }
            // Dimensions must be rotated to 40x80 even without resize
            XCTAssertEqual(info.width, 40, "strip=\(strip) width should be 40")
            XCTAssertEqual(info.height, 80, "strip=\(strip) height should be 80")

            // Output EXIF orientation must be 1 (or absent) so viewers don't rotate a second time
            let src = try XCTUnwrap(CGImageSourceCreateWithURL(info.outputURL as CFURL, nil))
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
            let outOrientation = props?[kCGImagePropertyOrientation] as? Int ?? 1
            XCTAssertEqual(outOrientation, 1, "strip=\(strip) output orientation must be normalized to 1")
            if let tiff = props?[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
               let tiffOrient = tiff[kCGImagePropertyTIFFOrientation] as? Int {
                XCTAssertEqual(tiffOrient, 1, "strip=\(strip) TIFF orientation must be normalized to 1")
            }

            // Pixel verification: top-center (20, 10) should be reddish, bottom-center (20, 70) should be bluish
            let topPx = try readPixelRGB(at: info.outputURL, x: 20, y: 10)
            let botPx = try readPixelRGB(at: info.outputURL, x: 20, y: 70)
            XCTAssertGreaterThan(Int(topPx.r), Int(topPx.b) + 100, "strip=\(strip) top should be red, got \(topPx)")
            XCTAssertGreaterThan(Int(botPx.b), Int(botPx.r) + 100, "strip=\(strip) bottom should be blue, got \(botPx)")
        }
    }

    func testStripMetadataTrueRemovesSensitiveMetadataAndFalsePreservesIt() throws {
        let img = try makeRGBAImage(width: 40, height: 40) { _, _ in (100, 150, 200, 255) }
        let inputURL = tempRoot.appendingPathComponent("with_gps.jpg")
        let props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.95,
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 37.5665,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 126.9780,
                kCGImagePropertyGPSLongitudeRef: "E"
            ],
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "TestCam",
                kCGImagePropertyTIFFModel: "ModelX"
            ],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifUserComment: "SecretNote"
            ]
        ]
        try writeImage(img, to: inputURL, utType: UTType.jpeg.identifier as CFString, properties: props)

        // stripMetadata == true -> GPS / TIFF Make / EXIF UserComment removed
        let strippedURL = tempRoot.appendingPathComponent("stripped.jpg")
        guard case .success = broker.convertImageDetailed(
            inputURL: inputURL,
            outputURL: strippedURL,
            format: .jpeg,
            quality: 0.9,
            stripMetadata: true
        ) else {
            return XCTFail("Stripped conversion failed")
        }
        let strippedSrc = try XCTUnwrap(CGImageSourceCreateWithURL(strippedURL as CFURL, nil))
        let strippedProps = CGImageSourceCopyPropertiesAtIndex(strippedSrc, 0, nil) as? [CFString: Any] ?? [:]
        XCTAssertNil(strippedProps[kCGImagePropertyGPSDictionary], "GPS dictionary must be stripped")
        let strippedTiff = strippedProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        XCTAssertNil(strippedTiff?[kCGImagePropertyTIFFMake], "TIFF Make must be stripped")
        let strippedExif = strippedProps[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertNil(strippedExif?[kCGImagePropertyExifUserComment], "EXIF UserComment must be stripped")

        // stripMetadata == false -> GPS / TIFF Make preserved
        let keptURL = tempRoot.appendingPathComponent("kept.jpg")
        guard case .success = broker.convertImageDetailed(
            inputURL: inputURL,
            outputURL: keptURL,
            format: .jpeg,
            quality: 0.9,
            stripMetadata: false
        ) else {
            return XCTFail("Metadata-preserving conversion failed")
        }
        let keptSrc = try XCTUnwrap(CGImageSourceCreateWithURL(keptURL as CFURL, nil))
        let keptProps = CGImageSourceCopyPropertiesAtIndex(keptSrc, 0, nil) as? [CFString: Any] ?? [:]
        let keptGPS = keptProps[kCGImagePropertyGPSDictionary] as? [CFString: Any]
        XCTAssertNotNil(keptGPS, "GPS dictionary should be preserved when stripMetadata == false")
        if let lat = keptGPS?[kCGImagePropertyGPSLatitude] as? Double {
            XCTAssertEqual(lat, 37.5665, accuracy: 0.001)
        } else {
            XCTFail("GPS latitude missing")
        }
        let keptTiff = keptProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        XCTAssertEqual(keptTiff?[kCGImagePropertyTIFFMake] as? String, "TestCam")
    }

    func testTransparentPngToJpegCompositesOnWhiteBackground() throws {
        // 32x32 RGBA PNG: corners fully transparent (0,0,0,0), center opaque red
        let img = try makeRGBAImage(width: 32, height: 32) { x, y in
            if x >= 10 && x < 22 && y >= 10 && y < 22 {
                return (220, 20, 20, 255)
            }
            return (0, 0, 0, 0)
        }
        let pngURL = tempRoot.appendingPathComponent("transparent.png")
        try writeImage(img, to: pngURL, utType: UTType.png.identifier as CFString)

        let jpgURL = tempRoot.appendingPathComponent("flattened.jpg")
        guard case .success = broker.convertImageDetailed(
            inputURL: pngURL,
            outputURL: jpgURL,
            format: .jpeg,
            quality: 0.98
        ) else {
            return XCTFail("PNG to JPEG failed")
        }

        let corner = try readPixelRGB(at: jpgURL, x: 1, y: 1)
        XCTAssertGreaterThan(corner.r, 240, "Transparent corner should be composited on white, got \(corner)")
        XCTAssertGreaterThan(corner.g, 240, "Transparent corner should be composited on white, got \(corner)")
        XCTAssertGreaterThan(corner.b, 240, "Transparent corner should be composited on white, got \(corner)")

        let center = try readPixelRGB(at: jpgURL, x: 16, y: 16)
        XCTAssertGreaterThan(Int(center.r), Int(center.b) + 120)
    }

    func testMultiFrameImageEmitsWarning() throws {
        let frame1 = try makeRGBAImage(width: 16, height: 16) { _, _ in (255, 0, 0, 255) }
        let frame2 = try makeRGBAImage(width: 16, height: 16) { _, _ in (0, 255, 0, 255) }
        let gifURL = tempRoot.appendingPathComponent("anim.gif")
        guard let dest = CGImageDestinationCreateWithURL(gifURL as CFURL, UTType.gif.identifier as CFString, 2, nil) else {
            return XCTFail("Failed to create GIF destination")
        }
        CGImageDestinationAddImage(dest, frame1, nil)
        CGImageDestinationAddImage(dest, frame2, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let outURL = tempRoot.appendingPathComponent("anim_first.png")
        let res = broker.convertImageDetailed(inputURL: gifURL, outputURL: outURL, format: .png, quality: 0.9)
        guard case .success(let info) = res else {
            return XCTFail("GIF to PNG failed: \(res)")
        }
        XCTAssertEqual(info.sourceFrameCount, 2)
        XCTAssertTrue(info.warnings.contains(.multiFrameDropped(sourceFrames: 2)))
    }

    // MARK: - 3. ZIP Inspection & Extraction Parity (Priority 2)

    func testCorruptOrUnreadableZipIsNotSafeZero() throws {
        let corruptZip = tempRoot.appendingPathComponent("broken.zip")
        try Data("THIS IS NOT A ZIP ARCHIVE".utf8).write(to: corruptZip)

        let report = broker.inspectZipArchive(archiveURL: corruptZip)
        if case .unreadable = report.status {} else {
            XCTFail("Expected .unreadable, got \(report.status)")
        }
        XCTAssertFalse(report.isSafeToExtract)

        let destDir = tempRoot.appendingPathComponent("broken_out", isDirectory: true)
        let extractRes = broker.safeExtractZipDetailed(archiveURL: corruptZip, destinationDir: destDir)
        if case .failure(.archiveUnreadable) = extractRes {} else {
            XCTFail("Corrupt ZIP must fail extraction with .archiveUnreadable, got \(extractRes)")
        }
    }

    func testSymlinkZipBlockedInBothInspectAndExtract() throws {
        let srcDir = tempRoot.appendingPathComponent("SymSrc", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: srcDir.appendingPathComponent("escape_link").path,
            withDestinationPath: "/etc/hosts"
        )
        let symZip = tempRoot.appendingPathComponent("symlink.zip")
        try runProcess("/usr/bin/zip", args: ["-r", "--symlinks", "-q", symZip.path, "SymSrc"], cwd: tempRoot)

        let report = broker.inspectZipArchive(archiveURL: symZip)
        if case .containsSymlinks = report.status {} else {
            XCTFail("Expected .containsSymlinks, got \(report.status)")
        }
        XCTAssertFalse(report.isSafeToExtract)
        XCTAssertTrue(broker.containsSymlinkEntries(archiveURL: symZip))

        let destDir = tempRoot.appendingPathComponent("sym_out", isDirectory: true)
        let extractRes = broker.safeExtractZipDetailed(archiveURL: symZip, destinationDir: destDir)
        if case .failure(.archiveContainsSymlinks) = extractRes {} else {
            XCTFail("Symlink ZIP must fail extraction with .archiveContainsSymlinks, got \(extractRes)")
        }
    }

    func testKoreanFilenameZipPreservedInInspectAndExtract() throws {
        let srcDir = tempRoot.appendingPathComponent("한글폴더", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try Data("안녕하세요 모디브".utf8).write(to: srcDir.appendingPathComponent("한글 파일.txt"))

        let koZip = tempRoot.appendingPathComponent("korean.zip")
        guard case .success = broker.createCleanArchiveDetailed(sourceDir: srcDir, outputURL: koZip, format: .zipClean) else {
            return XCTFail("Failed to create Korean ZIP")
        }

        let report = broker.inspectZipArchive(archiveURL: koZip)
        XCTAssertEqual(report.status, .safe)
        XCTAssertTrue(report.isSafeToExtract)
        XCTAssertTrue(
            report.entryNames.contains { $0.contains("한글 파일.txt") },
            "Expected Korean filename in inspect report, got: \(report.entryNames)"
        )

        let destDir = tempRoot.appendingPathComponent("ko_out", isDirectory: true)
        guard case .success(let info) = broker.safeExtractZipDetailed(archiveURL: koZip, destinationDir: destDir) else {
            return XCTFail("Korean ZIP extraction failed")
        }
        let extracted = info.destinationURL.appendingPathComponent("한글폴더/한글 파일.txt")
        XCTAssertEqual(try String(contentsOf: extracted, encoding: .utf8), "안녕하세요 모디브")
    }

    func testEncryptedZipBlockedInInspectAndExtract() throws {
        let srcDir = tempRoot.appendingPathComponent("SecretSrc", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try Data("top secret".utf8).write(to: srcDir.appendingPathComponent("secret.txt"))

        let encZip = tempRoot.appendingPathComponent("encrypted.zip")
        try runProcess("/usr/bin/zip", args: ["-r", "-q", "-P", "modiv123", encZip.path, "SecretSrc"], cwd: tempRoot)

        let report = broker.inspectZipArchive(archiveURL: encZip)
        XCTAssertEqual(report.status, .encrypted)
        XCTAssertFalse(report.isSafeToExtract)

        let destDir = tempRoot.appendingPathComponent("enc_out", isDirectory: true)
        let extractRes = broker.safeExtractZipDetailed(archiveURL: encZip, destinationDir: destDir)
        if case .failure(let err) = extractRes {
            XCTAssertEqual(err, .archiveEncrypted)
        } else {
            XCTFail("Encrypted ZIP must fail extraction")
        }
    }

    func testZipBombLimitsEntryCountSizeRatioAndDiskSpace() throws {
        // Create a highly compressible archive with 5 zero-filled files (256 KB each = 1.28 MB uncompressed, ~2 KB compressed)
        let bombSrc = tempRoot.appendingPathComponent("BombSrc", isDirectory: true)
        try FileManager.default.createDirectory(at: bombSrc, withIntermediateDirectories: true)
        let zeros = Data(repeating: 0, count: 256 * 1024)
        for i in 0..<5 {
            try zeros.write(to: bombSrc.appendingPathComponent("zero_\(i).bin"))
        }
        let bombZip = tempRoot.appendingPathComponent("bomb.zip")
        try runProcess("/usr/bin/zip", args: ["-r", "-q", bombZip.path, "BombSrc"], cwd: tempRoot)

        // 1) Entry count limit
        let countLimit = ZipSafetyLimits(maxEntryCount: 3)
        let rCount = broker.inspectZipArchive(archiveURL: bombZip, limits: countLimit)
        if case .bombDetected(.tooManyEntries) = rCount.status {} else {
            XCTFail("Expected tooManyEntries, got \(rCount.status)")
        }

        // 2) Total uncompressed bytes limit
        let sizeLimit = ZipSafetyLimits(maxTotalUncompressedBytes: 100 * 1024)
        let rSize = broker.inspectZipArchive(archiveURL: bombZip, limits: sizeLimit)
        if case .bombDetected(.totalUncompressedTooLarge) = rSize.status {} else {
            XCTFail("Expected totalUncompressedTooLarge, got \(rSize.status)")
        }

        // 3) Compression ratio limit (zeros compress > 200x)
        let ratioLimit = ZipSafetyLimits(maxCompressionRatio: 50, minBytesForRatioCheck: 64 * 1024)
        let rRatio = broker.inspectZipArchive(archiveURL: bombZip, limits: ratioLimit)
        if case .bombDetected(.suspiciousCompressionRatio) = rRatio.status {} else {
            XCTFail("Expected suspiciousCompressionRatio, got \(rRatio.status)")
        }

        // 4) Insufficient free disk space
        let rDisk = broker.inspectZipArchive(
            archiveURL: bombZip,
            limits: .default,
            availableDiskBytesOverride: 512 * 1024
        )
        if case .bombDetected(.insufficientDiskSpace) = rDisk.status {} else {
            XCTFail("Expected insufficientDiskSpace, got \(rDisk.status)")
        }

        // Extraction must also block with same limits
        let destDir = tempRoot.appendingPathComponent("bomb_out", isDirectory: true)
        let exRes = broker.safeExtractZipDetailed(archiveURL: bombZip, destinationDir: destDir, limits: ratioLimit)
        if case .failure(.archiveBombDetected) = exRes {} else {
            XCTFail("Expected archiveBombDetected on extract, got \(exRes)")
        }
    }

    // MARK: - 4. Video Trim, Target Size, Unsupported Format, M4A Extract (Priority 4)

    func testUnsupportedFormatAndInvalidTrimRejectedBeforeExport() throws {
        let txtURL = tempRoot.appendingPathComponent("notes.txt")
        try Data("not a video".utf8).write(to: txtURL)

        let valRes = broker.validateMediaInput(inputURL: txtURL, requireVideo: true, requireAudio: false)
        if case .failure(.unsupportedFormat) = valRes {} else {
            XCTFail("Text file must fail pre-validation with .unsupportedFormat, got \(valRes)")
        }

        let videoURL = tempRoot.appendingPathComponent("clip.mov")
        try createSyntheticVideo(at: videoURL, durationSeconds: 2.0)

        let badTrim = VideoExportOptions(preset: .hd720, trimStartSeconds: 1.5, trimEndSeconds: 1.0)
        let badTrimOut = tempRoot.appendingPathComponent("bad_trim.mp4")
        let exp = expectation(description: "bad trim fails")
        broker.transcodeVideoMP4Detailed(inputURL: videoURL, outputURL: badTrimOut, options: badTrim) { result in
            if case .failure(let err) = result {
                XCTAssertEqual(err, .invalidTrimRange)
            } else {
                XCTFail("Invalid trim range must fail")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: 10.0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: badTrimOut.path))
    }

    func testVideoTrimTargetSizeWarningAndM4AExtractAndSameFileProtection() throws {
        let videoURL = tempRoot.appendingPathComponent("source_video.mov")
        try createSyntheticVideo(at: videoURL, durationSeconds: 2.0)

        // 1) Trim 0.2s .. 1.2s + tiny targetSizeMB to verify trim + missed target warning
        let trimmedURL = tempRoot.appendingPathComponent("trimmed.mp4")
        let options = VideoExportOptions(
            preset: .hd720,
            trimStartSeconds: 0.2,
            trimEndSeconds: 1.2,
            targetSizeMB: 0.001
        )
        let expTrim = expectation(description: "trim export")
        var trimResult: Result<MediaExportResult, MediaArchiveError>?
        broker.transcodeVideoMP4Detailed(inputURL: videoURL, outputURL: trimmedURL, options: options) { res in
            trimResult = res
            expTrim.fulfill()
        }
        wait(for: [expTrim], timeout: 25.0)

        guard case .success(let trimInfo) = trimResult else {
            return XCTFail("Trimmed MP4 export failed: \(String(describing: trimResult))")
        }
        XCTAssertGreaterThan(trimInfo.outputBytes, 0)
        XCTAssertLessThan(trimInfo.durationSeconds, 1.5, "Trimmed video should be ~1.0s, got \(trimInfo.durationSeconds)")
        XCTAssertGreaterThan(trimInfo.durationSeconds, 0.5)
        XCTAssertTrue(trimInfo.warnings.contains {
            if case .targetSizeMissed = $0 { return true }
            return false
        }, "Tiny targetSizeMB should emit targetSizeMissed warning")

        // 2) Same-file MP4 transcode rejected & original untouched
        let originalMP4Data = try Data(contentsOf: trimInfo.outputURL)
        let expSameMP4 = expectation(description: "same mp4 rejected")
        broker.transcodeVideoMP4Detailed(
            inputURL: trimInfo.outputURL,
            outputURL: trimInfo.outputURL,
            options: VideoExportOptions(preset: .hd720)
        ) { res in
            if case .failure(let err) = res {
                XCTAssertEqual(err, .sameInputAndOutput)
            } else {
                XCTFail("Same MP4 input/output must be rejected")
            }
            expSameMP4.fulfill()
        }
        wait(for: [expSameMP4], timeout: 10.0)
        XCTAssertEqual(try Data(contentsOf: trimInfo.outputURL), originalMP4Data)

        // 3) Extract M4A from synthetic video
        let m4aURL = tempRoot.appendingPathComponent("extracted_audio.m4a")
        let expM4A = expectation(description: "extract m4a")
        var m4aResult: Result<MediaExportResult, MediaArchiveError>?
        broker.extractAudioM4ADetailed(inputURL: videoURL, outputURL: m4aURL) { res in
            m4aResult = res
            expM4A.fulfill()
        }
        wait(for: [expM4A], timeout: 25.0)
        guard case .success(let m4aInfo) = m4aResult else {
            return XCTFail("M4A extract failed: \(String(describing: m4aResult))")
        }
        XCTAssertGreaterThan(m4aInfo.outputBytes, 0)
        let originalM4AData = try Data(contentsOf: m4aInfo.outputURL)

        // 4) Extract M4A onto same .m4a file rejected & original preserved
        let expSameM4A = expectation(description: "same m4a rejected")
        broker.extractAudioM4ADetailed(inputURL: m4aInfo.outputURL, outputURL: m4aInfo.outputURL) { res in
            if case .failure(let err) = res {
                XCTAssertEqual(err, .sameInputAndOutput)
            } else {
                XCTFail("Same M4A input/output must be rejected")
            }
            expSameM4A.fulfill()
        }
        wait(for: [expSameM4A], timeout: 10.0)
        XCTAssertEqual(try Data(contentsOf: m4aInfo.outputURL), originalM4AData)
    }

    // MARK: - 5. Headless Batch Queue (Priority 3)

    func testHeadlessBatchQueueIsolationRetryAndCancel() throws {
        let validImg = try makeRGBAImage(width: 24, height: 24) { _, _ in (50, 140, 220, 255) }
        let validPNG = tempRoot.appendingPathComponent("q_valid.png")
        try writeImage(validImg, to: validPNG, utType: UTType.png.identifier as CFString)

        let corruptPNG = tempRoot.appendingPathComponent("q_corrupt.png")
        try Data("BROKEN_IMAGE".utf8).write(to: corruptPNG)

        let validVideo = tempRoot.appendingPathComponent("q_video.mov")
        try createSyntheticVideo(at: validVideo, durationSeconds: 1.0)

        let unsupportedTxt = tempRoot.appendingPathComponent("q_note.txt")
        try Data("hello".utf8).write(to: unsupportedTxt)

        let queue = MediaConversionQueue(broker: broker)
        let enqueued = queue.enqueue(urls: [validPNG, corruptPNG, validVideo, unsupportedTxt])
        XCTAssertEqual(enqueued.count, 4)

        let config = MediaQueueJobConfig(
            imageFormat: .jpeg,
            imageQuality: 0.85,
            stripMetadata: true,
            videoOptions: VideoExportOptions(preset: .hd720),
            extractAudioOnlyForVideo: false
        )

        let expRun = expectation(description: "batch queue completes")
        var summary: MediaQueueSummary?
        queue.start(config: config) { res in
            summary = res
            expRun.fulfill()
        }
        wait(for: [expRun], timeout: 30.0)

        XCTAssertEqual(summary?.total, 4)
        XCTAssertEqual(summary?.succeeded, 2, "Valid PNG and valid MOV should succeed despite failures")
        XCTAssertEqual(summary?.failed, 2, "Corrupt PNG and .txt should fail cleanly")
        XCTAssertEqual(summary?.cancelled, 0)

        // Retry failed only: fix corruptPNG into a valid image first, leave unsupportedTxt broken
        try writeImage(validImg, to: corruptPNG, utType: UTType.png.identifier as CFString)
        let expRetry = expectation(description: "retry failed only")
        var retrySummary: MediaQueueSummary?
        queue.retryFailed(config: config) { res in
            retrySummary = res
            expRetry.fulfill()
        }
        wait(for: [expRetry], timeout: 20.0)

        XCTAssertEqual(retrySummary?.succeeded, 3, "Fixed PNG should now succeed on retry")
        XCTAssertEqual(retrySummary?.failed, 1, "Unsupported .txt still fails")

        // Verify no staging temp files leaked
        let dirEntries = try FileManager.default.contentsOfDirectory(atPath: tempRoot.path)
        XCTAssertFalse(dirEntries.contains { $0.hasPrefix(".modiv-tmp-") })
    }

    // MARK: - 6. Legacy State Decode & 10-Language Localization

    func testLegacyMacSuperchargeStateDecodeAndLocalizationParity() throws {
        let legacyJSON = """
        {
          "screenshotFormat": "png",
          "disableScreenshotShadow": true,
          "showAllFileExtensions": true,
          "showFinderPathBar": true,
          "showFinderStatusBar": false,
          "fastDockAutoHide": false,
          "enableKeyRepeat": true
        }
        """
        let decoded = try JSONDecoder().decode(MacSuperchargeState.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.screenshotFormat, "png")
        XCTAssertTrue(decoded.disableScreenshotShadow)

        // Verify all mediaconv.* keys exist and are non-empty across all 10 languages
        let enKeys = L10nMediaConvTables.table(for: .en).keys
        XCTAssertGreaterThanOrEqual(enKeys.count, 74)
        for lang in ResolvedLanguage.allCases {
            let table = L10nMediaConvTables.table(for: lang)
            for key in enKeys {
                let value = L10n.t(key, lang: lang)
                XCTAssertFalse(value.isEmpty, "Empty value for \(key) in \(lang)")
                XCTAssertNotEqual(value, key, "Missing translation for \(key) in \(lang)")
                XCTAssertNotNil(table[key], "Missing table entry for \(key) in \(lang)")
            }
        }
    }

    // MARK: - 7. Round 22 Follow-up: Bitrate-Controlled Target Size (Noisy, Trim, Portrait, Silent)

    func testBitratePlanDownscalesResolutionForLowTargetBitrate() {
        let highPlan = MediaArchiveBroker.computeVideoBitratePlan(
            targetBytes: 20 * 1024 * 1024,
            durationSeconds: 30,
            naturalSize: CGSize(width: 1280, height: 720),
            preset: .hd720,
            hasAudio: true
        )
        XCTAssertEqual(highPlan.width, 1280)
        XCTAssertEqual(highPlan.height, 720)
        XCTAssertEqual(highPlan.audioBitrate, 128_000)

        let lowPlan = MediaArchiveBroker.computeVideoBitratePlan(
            targetBytes: 1 * 1024 * 1024,
            durationSeconds: 30,
            naturalSize: CGSize(width: 1280, height: 720),
            preset: .hd720,
            hasAudio: true
        )
        XCTAssertLessThan(lowPlan.width, 1280, "Very low bitrate must downscale resolution")
        XCTAssertEqual(lowPlan.width % 2, 0)
        XCTAssertEqual(lowPlan.height % 2, 0)
        XCTAssertLessThan(lowPlan.videoBitrate, highPlan.videoBitrate)

        let silentPlan = MediaArchiveBroker.computeVideoBitratePlan(
            targetBytes: 2 * 1024 * 1024,
            durationSeconds: 30,
            naturalSize: CGSize(width: 1280, height: 720),
            preset: .hd720,
            hasAudio: false
        )
        XCTAssertEqual(silentPlan.audioBitrate, 0)
    }

    func testNoisyVideoTargetSizeAchievedWithFullDurationAndProgress() throws {
        // High-entropy noisy 640x360 24fps 5s video (~3.5MB at 6Mbps) -> target 0.9MB
        let srcURL = tempRoot.appendingPathComponent("noisy_5s.mov")
        try createSyntheticVideo(
            at: srcURL,
            durationSeconds: 5.0,
            width: 640,
            height: 360,
            fps: 24,
            videoBitrate: 6_000_000,
            noisy: true,
            includeAudio: true
        )
        let srcBytes = Int64((try srcURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        XCTAssertGreaterThan(srcBytes, 1_500_000, "Noisy source video should be large enough to require compression")

        let outURL = tempRoot.appendingPathComponent("noisy_5s_target.mp4")
        let targetMB = 0.9
        let targetBytes = Int64(targetMB * 1024.0 * 1024.0)
        let options = VideoExportOptions(preset: .hd720, targetSizeMB: targetMB)

        let progressLock = NSLock()
        var progressValues: [Double] = []
        let exp = expectation(description: "noisy target export")
        var result: Result<MediaExportResult, MediaArchiveError>?
        broker.transcodeVideoMP4Detailed(
            inputURL: srcURL,
            outputURL: outURL,
            options: options,
            progress: { value in
                progressLock.lock()
                progressValues.append(value)
                progressLock.unlock()
            },
            completion: { res in
                result = res
                exp.fulfill()
            }
        )
        wait(for: [exp], timeout: 45.0)

        guard case .success(let info) = result else {
            return XCTFail("Noisy target export failed: \(String(describing: result))")
        }
        XCTAssertLessThanOrEqual(info.outputBytes, targetBytes, "Output (\(info.outputBytes)) must be <= target (\(targetBytes))")
        XCTAssertLessThan(info.outputBytes, srcBytes)
        XCTAssertEqual(info.durationSeconds, 5.0, accuracy: 0.35, "Duration must match source")
        XCTAssertFalse(info.warnings.contains {
            if case .targetSizeMissed = $0 { return true }
            return false
        })

        let outAsset = AVURLAsset(url: info.outputURL)
        XCTAssertFalse(outAsset.tracks(withMediaType: .video).isEmpty)
        XCTAssertFalse(outAsset.tracks(withMediaType: .audio).isEmpty, "Audio track must be preserved")

        progressLock.lock()
        let count = progressValues.count
        let last = progressValues.last ?? 0
        progressLock.unlock()
        XCTAssertGreaterThanOrEqual(count, 2, "Progress callback should fire during encoding")
        XCTAssertEqual(last, 1.0, accuracy: 0.001)

        // Verify no staging files leaked
        let entries = try FileManager.default.contentsOfDirectory(atPath: tempRoot.path)
        let leaked = entries.filter { $0.hasPrefix(".modiv-tmp-") }
        XCTAssertTrue(leaked.isEmpty, "Unexpected staging temp files leaked: \(leaked)")
    }

    func testNoisyVideoTrimmedWithTargetSizePreservesTrimmedDuration() throws {
        let srcURL = tempRoot.appendingPathComponent("noisy_trim_src.mov")
        try createSyntheticVideo(
            at: srcURL,
            durationSeconds: 5.0,
            width: 640,
            height: 360,
            fps: 24,
            videoBitrate: 5_000_000,
            noisy: true,
            includeAudio: true
        )

        let outURL = tempRoot.appendingPathComponent("noisy_trimmed_target.mp4")
        let targetMB = 0.5
        let targetBytes = Int64(targetMB * 1024.0 * 1024.0)
        let options = VideoExportOptions(
            preset: .highest,
            trimStartSeconds: 1.0,
            trimEndSeconds: 3.5,
            targetSizeMB: targetMB
        )

        let exp = expectation(description: "noisy trim target export")
        var result: Result<MediaExportResult, MediaArchiveError>?
        broker.transcodeVideoMP4Detailed(inputURL: srcURL, outputURL: outURL, options: options) { res in
            result = res
            exp.fulfill()
        }
        wait(for: [exp], timeout: 45.0)

        guard case .success(let info) = result else {
            return XCTFail("Noisy trimmed target export failed: \(String(describing: result))")
        }
        XCTAssertLessThanOrEqual(info.outputBytes, targetBytes, "Output (\(info.outputBytes)) must be <= target (\(targetBytes))")
        XCTAssertEqual(info.durationSeconds, 2.5, accuracy: 0.35, "Duration must match trimmed range 2.5s")
    }

    func testPortraitVideoTargetSizePreservesPreferredTransformAndOrientation() throws {
        // 640x360 encoded frame rotated 90 degrees -> portrait display (360x640)
        let srcURL = tempRoot.appendingPathComponent("portrait_noisy.mov")
        let portraitTransform = CGAffineTransform(rotationAngle: .pi / 2)
        try createSyntheticVideo(
            at: srcURL,
            durationSeconds: 4.0,
            width: 640,
            height: 360,
            fps: 24,
            videoBitrate: 5_000_000,
            noisy: true,
            includeAudio: true,
            preferredTransform: portraitTransform
        )

        let outURL = tempRoot.appendingPathComponent("portrait_target.mp4")
        let targetMB = 0.75
        let targetBytes = Int64(targetMB * 1024.0 * 1024.0)
        let options = VideoExportOptions(preset: .hd720, targetSizeMB: targetMB)

        let exp = expectation(description: "portrait target export")
        var result: Result<MediaExportResult, MediaArchiveError>?
        broker.transcodeVideoMP4Detailed(inputURL: srcURL, outputURL: outURL, options: options) { res in
            result = res
            exp.fulfill()
        }
        wait(for: [exp], timeout: 45.0)

        guard case .success(let info) = result else {
            return XCTFail("Portrait target export failed: \(String(describing: result))")
        }
        XCTAssertLessThanOrEqual(info.outputBytes, targetBytes)
        XCTAssertEqual(info.durationSeconds, 4.0, accuracy: 0.35)

        let outAsset = AVURLAsset(url: info.outputURL)
        guard let vTrack = outAsset.tracks(withMediaType: .video).first else {
            return XCTFail("Missing video track in portrait output")
        }
        let displaySize = vTrack.naturalSize.applying(vTrack.preferredTransform)
        XCTAssertGreaterThan(abs(displaySize.height), abs(displaySize.width),
                             "Portrait orientation must be preserved after target-size encoding (displaySize=\(displaySize))")
    }

    func testSilentVideoTargetSizeSucceedsWithoutAudioTrack() throws {
        let srcURL = tempRoot.appendingPathComponent("silent_noisy.mov")
        try createSyntheticVideo(
            at: srcURL,
            durationSeconds: 4.0,
            width: 640,
            height: 360,
            fps: 24,
            videoBitrate: 5_000_000,
            noisy: true,
            includeAudio: false
        )

        let outURL = tempRoot.appendingPathComponent("silent_target.mp4")
        let targetMB = 0.7
        let targetBytes = Int64(targetMB * 1024.0 * 1024.0)
        let options = VideoExportOptions(preset: .hd720, targetSizeMB: targetMB)

        let exp = expectation(description: "silent target export")
        var result: Result<MediaExportResult, MediaArchiveError>?
        broker.transcodeVideoMP4Detailed(inputURL: srcURL, outputURL: outURL, options: options) { res in
            result = res
            exp.fulfill()
        }
        wait(for: [exp], timeout: 45.0)

        guard case .success(let info) = result else {
            return XCTFail("Silent target export failed: \(String(describing: result))")
        }
        XCTAssertLessThanOrEqual(info.outputBytes, targetBytes)
        XCTAssertEqual(info.durationSeconds, 4.0, accuracy: 0.35)

        let outAsset = AVURLAsset(url: info.outputURL)
        XCTAssertFalse(outAsset.tracks(withMediaType: .video).isEmpty)
        XCTAssertTrue(outAsset.tracks(withMediaType: .audio).isEmpty, "Silent video should remain audio-less")
    }

    // MARK: - 8. Round 22 Second Follow-up: Bloat Cap & AAC Compatibility

    func testBitratePlanCapsToSourceBitratesWithoutDownscaling() {
        // Huge target (100MB for 10s -> ~80Mbps), but source is 1.2Mbps video + 64kbps audio
        let cappedPlan = MediaArchiveBroker.computeVideoBitratePlan(
            targetBytes: 100 * 1024 * 1024,
            durationSeconds: 10,
            naturalSize: CGSize(width: 1280, height: 720),
            preset: .hd720,
            hasAudio: true,
            sourceVideoBitrate: 1_200_000,
            sourceAudioBitrate: 64_000
        )
        XCTAssertLessThanOrEqual(cappedPlan.videoBitrate, 1_200_000, "Video bitrate must be capped at source bitrate")
        XCTAssertLessThanOrEqual(cappedPlan.audioBitrate, 64_000, "Audio bitrate must be capped at source audio bitrate")
        XCTAssertEqual(cappedPlan.width, 1280, "Generous target must not downscale resolution even when source bitrate is low")
        XCTAssertEqual(cappedPlan.height, 720)

        // Small target (1MB for 30s) still compresses below source bitrate
        let compressedPlan = MediaArchiveBroker.computeVideoBitratePlan(
            targetBytes: 1 * 1024 * 1024,
            durationSeconds: 30,
            naturalSize: CGSize(width: 1280, height: 720),
            preset: .hd720,
            hasAudio: true,
            sourceVideoBitrate: 10_000_000,
            sourceAudioBitrate: 128_000
        )
        XCTAssertLessThan(compressedPlan.videoBitrate, 500_000)
        XCTAssertLessThan(compressedPlan.width, 1280)
    }

    func testResolveCompatibleAACSettingsNormalizesRateChannelsAndBitrate() {
        // 96kHz stereo -> 48kHz stereo
        let plan96 = MediaArchiveBroker.resolveCompatibleAACSettings(
            sourceSampleRate: 96_000,
            sourceChannels: 2,
            requestedBitrate: 128_000
        )
        XCTAssertEqual(plan96.sampleRate, 48_000)
        XCTAssertEqual(plan96.channels, 2)
        XCTAssertEqual(plan96.bitrate, 128_000)

        // 88.2kHz stereo -> 44.1kHz stereo
        let plan88 = MediaArchiveBroker.resolveCompatibleAACSettings(
            sourceSampleRate: 88_200,
            sourceChannels: 2,
            requestedBitrate: 128_000
        )
        XCTAssertEqual(plan88.sampleRate, 44_100)
        XCTAssertEqual(plan88.channels, 2)

        // 8kHz mono with 128kbps requested -> clamped to supported 8kHz mono max (<= 32kbps)
        let plan8k = MediaArchiveBroker.resolveCompatibleAACSettings(
            sourceSampleRate: 8_000,
            sourceChannels: 1,
            requestedBitrate: 128_000
        )
        XCTAssertEqual(plan8k.sampleRate, 8_000)
        XCTAssertEqual(plan8k.channels, 1)
        XCTAssertLessThanOrEqual(plan8k.bitrate, 32_000)
        XCTAssertGreaterThanOrEqual(plan8k.bitrate, 12_000)

        // 6-channel surround -> downmixed to stereo (2ch)
        let planSurround = MediaArchiveBroker.resolveCompatibleAACSettings(
            sourceSampleRate: 48_000,
            sourceChannels: 6,
            requestedBitrate: 128_000
        )
        XCTAssertEqual(planSurround.channels, 2)
        XCTAssertEqual(planSurround.sampleRate, 48_000)
    }

    func testTargetSizeLargerThanSourceDoesNotBloatOutput() throws {
        // 6s noisy 640x360 24fps at 1.2Mbps (~0.95MB) with a huge 100MB target
        let srcURL = tempRoot.appendingPathComponent("small_noisy.mov")
        try createSyntheticVideo(
            at: srcURL,
            durationSeconds: 6.0,
            width: 640,
            height: 360,
            fps: 24,
            videoBitrate: 1_200_000,
            noisy: true,
            includeAudio: true
        )
        let srcBytes = Int64((try srcURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        XCTAssertGreaterThan(srcBytes, 500_000)

        let outURL = tempRoot.appendingPathComponent("small_noisy_100mb_target.mp4")
        let options = VideoExportOptions(preset: .hd720, targetSizeMB: 100.0)

        let exp = expectation(description: "oversized target export")
        var result: Result<MediaExportResult, MediaArchiveError>?
        broker.transcodeVideoMP4Detailed(inputURL: srcURL, outputURL: outURL, options: options) { res in
            result = res
            exp.fulfill()
        }
        wait(for: [exp], timeout: 45.0)

        guard case .success(let info) = result else {
            return XCTFail("Oversized target export failed: \(String(describing: result))")
        }
        XCTAssertLessThanOrEqual(
            info.outputBytes,
            Int64(Double(srcBytes) * 1.10),
            "Output (\(info.outputBytes)) must not bloat above source (\(srcBytes)) when targetSizeMB >> source size"
        )
    }

    func testTargetSizeExportWith96kHzAudioPreservesAudio() throws {
        let srcURL = tempRoot.appendingPathComponent("audio_96khz.mov")
        try createSyntheticVideo(
            at: srcURL,
            durationSeconds: 2.0,
            width: 320,
            height: 180,
            fps: 15,
            videoBitrate: 1_000_000,
            noisy: false,
            includeAudio: true,
            audioSampleRate: 96_000.0,
            audioChannels: 2,
            usePCMAudio: true
        )

        let outURL = tempRoot.appendingPathComponent("audio_96khz_out.mp4")
        let options = VideoExportOptions(preset: .hd720, targetSizeMB: 5.0)

        let exp = expectation(description: "96kHz audio target export")
        var result: Result<MediaExportResult, MediaArchiveError>?
        broker.transcodeVideoMP4Detailed(inputURL: srcURL, outputURL: outURL, options: options) { res in
            result = res
            exp.fulfill()
        }
        wait(for: [exp], timeout: 30.0)

        guard case .success(let info) = result else {
            return XCTFail("96kHz audio export failed: \(String(describing: result))")
        }
        let outAsset = AVURLAsset(url: info.outputURL)
        let audioTracks = outAsset.tracks(withMediaType: .audio)
        XCTAssertFalse(audioTracks.isEmpty, "96kHz audio track must not be silently dropped")
    }

    func testTargetSizeExportWith8kHzMonoAudioAndHighTargetBitratePreservesAudio() throws {
        let srcURL = tempRoot.appendingPathComponent("audio_8khz_mono.mov")
        try createSyntheticVideo(
            at: srcURL,
            durationSeconds: 2.0,
            width: 320,
            height: 180,
            fps: 15,
            videoBitrate: 1_000_000,
            noisy: false,
            includeAudio: true,
            audioSampleRate: 8_000.0,
            audioChannels: 1,
            usePCMAudio: true
        )

        let outURL = tempRoot.appendingPathComponent("audio_8khz_mono_out.mp4")
        // 5MB for 2s -> totalBps >> 1.2Mbps -> audioBitrate = 128kbps
        let options = VideoExportOptions(preset: .hd720, targetSizeMB: 5.0)

        let exp = expectation(description: "8kHz mono audio target export")
        var result: Result<MediaExportResult, MediaArchiveError>?
        broker.transcodeVideoMP4Detailed(inputURL: srcURL, outputURL: outURL, options: options) { res in
            result = res
            exp.fulfill()
        }
        wait(for: [exp], timeout: 30.0)

        guard case .success(let info) = result else {
            return XCTFail("8kHz mono audio export failed: \(String(describing: result))")
        }
        let outAsset = AVURLAsset(url: info.outputURL)
        let audioTracks = outAsset.tracks(withMediaType: .audio)
        XCTAssertFalse(audioTracks.isEmpty, "8kHz mono audio track must not be silently dropped")
    }

    func testNoisyVideoTargetSizeAchievesLowerBoundWithinMaxPasses() throws {
        // 6s 1280x720 30fps noisy video (~10MB source) with 1.6MB target
        // (same bitrate-per-second ratio as 30s 720p -> 8MB target).
        // Previously double-cutting bitrate + resolution collapsed output to ~31% of target at 640x360.
        let srcURL = tempRoot.appendingPathComponent("noisy_lower_bound_6s.mov")
        try createSyntheticVideo(
            at: srcURL,
            durationSeconds: 6.0,
            width: 1280,
            height: 720,
            fps: 30,
            videoBitrate: 14_000_000,
            noisy: true,
            includeAudio: true
        )

        let targetMB = 1.6
        let targetBytes = Int64(targetMB * 1_048_576.0)
        let outURL = tempRoot.appendingPathComponent("noisy_lower_bound_out.mp4")
        let opts = VideoExportOptions(preset: .hd720, targetSizeMB: targetMB)

        let passLock = NSLock()
        var recordedPasses: [(Int, MediaArchiveBroker.VideoBitratePlan, Int64)] = []
        broker.bitratePassObserver = { idx, plan, bytes in
            passLock.lock()
            recordedPasses.append((idx, plan, bytes))
            passLock.unlock()
        }
        defer { broker.bitratePassObserver = nil }

        let exp = expectation(description: "noisy lower bound export")
        var result: Result<MediaExportResult, MediaArchiveError>?
        broker.transcodeVideoMP4Detailed(inputURL: srcURL, outputURL: outURL, options: opts) { res in
            result = res
            exp.fulfill()
        }
        wait(for: [exp], timeout: 60.0)

        guard case .success(let info) = result else {
            return XCTFail("Noisy lower-bound export failed: \(String(describing: result))")
        }

        passLock.lock()
        let passCount = recordedPasses.count
        passLock.unlock()

        XCTAssertGreaterThanOrEqual(passCount, 1)
        XCTAssertLessThanOrEqual(passCount, 3, "Bitrate correction must not exceed 3 encoding passes")
        XCTAssertLessThanOrEqual(info.outputBytes, targetBytes, "Output must stay within target size")
        let minExpectedBytes = Int64(Double(targetBytes) * 0.65)
        XCTAssertGreaterThanOrEqual(
            info.outputBytes,
            minExpectedBytes,
            "Output \(info.outputBytes) bytes fell below 65% of achievable target \(targetBytes) bytes"
        )
        XCTAssertFalse(
            info.warnings.contains {
                if case .targetSizeMissed = $0 { return true }
                return false
            },
            "Achievable target must not emit targetSizeMissed"
        )
        XCTAssertGreaterThan(info.durationSeconds, 5.0)

        let outAsset = AVURLAsset(url: info.outputURL)
        let videoTracks = outAsset.tracks(withMediaType: .video)
        let audioTracks = outAsset.tracks(withMediaType: .audio)
        XCTAssertFalse(videoTracks.isEmpty, "Video track must be preserved")
        XCTAssertFalse(audioTracks.isEmpty, "Audio track must be preserved")
        if let vTrack = videoTracks.first {
            XCTAssertGreaterThan(
                max(vTrack.naturalSize.width, vTrack.naturalSize.height),
                720,
                "Correction pass must not over-shrink resolution to 640x360 for achievable target"
            )
        }

        let dirEntries = try FileManager.default.contentsOfDirectory(atPath: tempRoot.path)
        XCTAssertFalse(dirEntries.contains { $0.hasPrefix(".modiv-tmp-") }, "No temp staging files should leak")
    }
}
