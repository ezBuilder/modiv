import AppKit
import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import ModivBrokers
import os
import UniformTypeIdentifiers

/// Deterministic fixture builders & CGEvent input / pixel-audit helpers for `--interaction-verify`.
@MainActor
enum DiagnosticsInteractionFixtures {
    struct TestFiles {
        let rootDir: URL
        let imagePNG: URL
        let pdfOne: URL
        let pdfTwo: URL
        let videoMP4: URL
        let audioM4A: URL
        let archiveZIP: URL
        let textFile: URL
        let folderDir: URL
        let dummyApp: URL
    }

    static func createTestFiles(in baseDir: URL) throws -> TestFiles {
        let fm = FileManager.default
        let root = baseDir.appendingPathComponent("ring-fixtures", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let pngURL = root.appendingPathComponent("sample.png")
        try createSamplePNG(at: pngURL)

        let pdf1URL = root.appendingPathComponent("sample1.pdf")
        let pdf2URL = root.appendingPathComponent("sample2.pdf")
        try createSamplePDF(at: pdf1URL, label: "Modiv N396 PDF Page 1")
        try createSamplePDF(at: pdf2URL, label: "Modiv N396 PDF Page 2")

        let mp4URL = root.appendingPathComponent("sample.mp4")
        try createSampleMP4WithAudio(at: mp4URL)

        let m4aURL = root.appendingPathComponent("sample.m4a")
        try extractSampleM4A(from: mp4URL, to: m4aURL)

        let zipURL = root.appendingPathComponent("sample.zip")
        let zipStage = root.appendingPathComponent("zip-stage", isDirectory: true)
        try fm.createDirectory(at: zipStage, withIntermediateDirectories: true)
        try Data("Modiv N396 archive fixture".utf8).write(to: zipStage.appendingPathComponent("readme.txt"))
        _ = MediaArchiveBroker.shared.createCleanArchive(sourceDir: zipStage, outputURL: zipURL, format: .zipClean)

        let txtURL = root.appendingPathComponent("sample.txt")
        try "Modiv N396 Action Ring Plugin Verification\nLine 2: Local PDF & File Tools".write(
            to: txtURL,
            atomically: true,
            encoding: .utf8
        )

        let folderURL = root.appendingPathComponent("sample_folder", isDirectory: true)
        try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
        try "loose doc".write(to: folderURL.appendingPathComponent("note.txt"), atomically: true, encoding: .utf8)
        try fm.copyItem(at: pngURL, to: folderURL.appendingPathComponent("pic.png"))
        try fm.copyItem(at: zipURL, to: folderURL.appendingPathComponent("pack.zip"))

        let appURL = root.appendingPathComponent("SampleDummy.app", isDirectory: true)
        let contentsDir = appURL.appendingPathComponent("Contents", isDirectory: true)
        try fm.createDirectory(at: contentsDir, withIntermediateDirectories: true)
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
            <key>CFBundleIdentifier</key><string>com.modiv.verify.sampledummy</string>
            <key>CFBundleName</key><string>SampleDummy</string>
            <key>CFBundleShortVersionString</key><string>1.0</string>
        </dict></plist>
        """
        try plist.write(to: contentsDir.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)

        return TestFiles(
            rootDir: root,
            imagePNG: pngURL,
            pdfOne: pdf1URL,
            pdfTwo: pdf2URL,
            videoMP4: mp4URL,
            audioM4A: m4aURL,
            archiveZIP: zipURL,
            textFile: txtURL,
            folderDir: folderURL,
            dummyApp: appURL
        )
    }

    private static func extractSampleM4A(from mp4URL: URL, to m4aURL: URL) throws {
        let sema = DispatchSemaphore(value: 0)
        var ok = false
        MediaArchiveBroker.shared.extractAudioM4A(inputURL: mp4URL, outputURL: m4aURL) { success, _ in
            ok = success
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 20)
        if !ok || !FileManager.default.fileExists(atPath: m4aURL.path) {
            throw NSError(domain: "ModivFixtures", code: 9, userInfo: [NSLocalizedDescriptionKey: "M4A fixture extraction failed"])
        }
    }

    // MARK: - Fixture Generators

    private static func createSamplePNG(at url: URL) throws {
        let w = 160
        let h = 160
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "ModivFixtures", code: 1, userInfo: [NSLocalizedDescriptionKey: "CGContext failed"])
        }
        ctx.setFillColor(red: 0.14, green: 0.42, blue: 0.88, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(red: 0.96, green: 0.72, blue: 0.22, alpha: 1.0)
        ctx.fillEllipse(in: CGRect(x: 28, y: 28, width: 104, height: 104))
        guard let img = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "ModivFixtures", code: 2, userInfo: [NSLocalizedDescriptionKey: "PNG write failed"])
        }
        let exifProps: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifUserComment: "ModivTestEXIF"
            ]
        ]
        CGImageDestinationAddImage(dest, img, exifProps as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "ModivFixtures", code: 3, userInfo: [NSLocalizedDescriptionKey: "PNG finalize failed"])
        }
    }

    private static func createSamplePDF(at url: URL, label: String) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 420, height: 280)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw NSError(domain: "ModivFixtures", code: 4, userInfo: [NSLocalizedDescriptionKey: "PDF context failed"])
        }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(red: 0.97, green: 0.98, blue: 1.0, alpha: 1.0)
        ctx.fill(mediaBox)
        ctx.setFillColor(red: 0.12, green: 0.36, blue: 0.78, alpha: 1.0)
        ctx.fill(CGRect(x: 32, y: 180, width: 356, height: 56))
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 18, weight: .semibold),
            .foregroundColor: NSColor.black
        ]
        (label as NSString).draw(at: NSPoint(x: 36, y: 120), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        ctx.endPDFPage()
        ctx.closePDF()
    }

    /// Generates a valid 0.5-second H.264 + AAC MP4 file on-device using AVAssetWriter so both
    /// `extractAudioM4A` and `transcodeMP4` can be tested end-to-end.
    private static func createSampleMP4WithAudio(at url: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)

        let width = 160
        let height = 120
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )

        let sampleRate: Double = 44_100
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000
        ]
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audioInput.expectsMediaDataInRealTime = false

        guard writer.canAdd(videoInput), writer.canAdd(audioInput) else {
            throw NSError(domain: "ModivFixtures", code: 5, userInfo: [NSLocalizedDescriptionKey: "Cannot add AVAssetWriter inputs"])
        }
        writer.add(videoInput)
        writer.add(audioInput)

        guard writer.startWriting() else {
            throw writer.error ?? NSError(domain: "ModivFixtures", code: 6, userInfo: nil)
        }
        writer.startSession(atSourceTime: .zero)

        // Write 20 video frames at 20 fps (1.0s)
        for frameIndex in 0..<20 {
            while !videoInput.isReadyForMoreMediaData {
                usleep(5_000)
            }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &pb)
            if let pb {
                CVPixelBufferLockBaseAddress(pb, [])
                if let base = CVPixelBufferGetBaseAddress(pb) {
                    let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
                    let ptr = base.assumingMemoryBound(to: UInt8.self)
                    let rVal = UInt8((frameIndex * 24) % 255)
                    for y in 0..<height {
                        for x in 0..<width {
                            let off = y * bytesPerRow + x * 4
                            ptr[off + 0] = 200 // B
                            ptr[off + 1] = 110 // G
                            ptr[off + 2] = rVal // R
                            ptr[off + 3] = 255 // A
                        }
                    }
                }
                CVPixelBufferUnlockBaseAddress(pb, [])
                let pts = CMTime(value: CMTimeValue(frameIndex), timescale: 20)
                adaptor.append(pb, withPresentationTime: pts)
            }
        }
        videoInput.markAsFinished()

        // Write 1.0s of 440Hz sine wave PCM audio -> AAC
        let totalSamples = Int(sampleRate * 1.0)
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsFloat | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 32,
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
        if let formatDesc {
            let chunkFrames = 4_410
            var offsetFrames = 0
            while offsetFrames < totalSamples {
                while !audioInput.isReadyForMoreMediaData {
                    usleep(5_000)
                }
                let count = min(chunkFrames, totalSamples - offsetFrames)
                let byteLen = count * MemoryLayout<Float>.size
                var blockBuf: CMBlockBuffer?
                CMBlockBufferCreateWithMemoryBlock(
                    allocator: kCFAllocatorDefault,
                    memoryBlock: nil,
                    blockLength: byteLen,
                    blockAllocator: kCFAllocatorDefault,
                    customBlockSource: nil,
                    offsetToData: 0,
                    dataLength: byteLen,
                    flags: 0,
                    blockBufferOut: &blockBuf
                )
                if let blockBuf {
                    var samples = [Float](repeating: 0, count: count)
                    for i in 0..<count {
                        let t = Double(offsetFrames + i) / sampleRate
                        samples[i] = Float(sin(2.0 * .pi * 440.0 * t) * 0.25)
                    }
                    samples.withUnsafeBytes { raw in
                        if let base = raw.baseAddress {
                            CMBlockBufferReplaceDataBytes(
                                with: base,
                                blockBuffer: blockBuf,
                                offsetIntoDestination: 0,
                                dataLength: byteLen
                            )
                        }
                    }
                    var sampleBuf: CMSampleBuffer?
                    let pts = CMTime(value: CMTimeValue(offsetFrames), timescale: CMTimeScale(sampleRate))
                    var timing = CMSampleTimingInfo(
                        duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
                        presentationTimeStamp: pts,
                        decodeTimeStamp: .invalid
                    )
                    var sampleSize = MemoryLayout<Float>.size
                    CMSampleBufferCreateReady(
                        allocator: kCFAllocatorDefault,
                        dataBuffer: blockBuf,
                        formatDescription: formatDesc,
                        sampleCount: count,
                        sampleTimingEntryCount: 1,
                        sampleTimingArray: &timing,
                        sampleSizeEntryCount: 1,
                        sampleSizeArray: &sampleSize,
                        sampleBufferOut: &sampleBuf
                    )
                    if let sampleBuf {
                        audioInput.append(sampleBuf)
                    }
                }
                offsetFrames += count
            }
        }
        audioInput.markAsFinished()

        let sema = DispatchSemaphore(value: 0)
        writer.finishWriting {
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 10)
        if writer.status != .completed {
            throw writer.error ?? NSError(domain: "ModivFixtures", code: 7, userInfo: [NSLocalizedDescriptionKey: "AVAssetWriter failed"])
        }
    }

    // MARK: - Event & Coordinate Helpers

    static func pump(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let event = NSApp.nextEvent(
                matching: .any,
                until: min(deadline, Date().addingTimeInterval(0.012)),
                inMode: .default,
                dequeue: true
            ) {
                NSApp.sendEvent(event)
                NSApp.updateWindows()
            }
        }
    }

    static func rectArray(_ r: CGRect) -> [Double] {
        [Double(r.origin.x), Double(r.origin.y), Double(r.size.width), Double(r.size.height)]
    }

    /// Converts AppKit global screen coordinates (origin bottom-left of primary screen) to Quartz CGEvent coordinates (origin top-left).
    static func appKitToQuartz(_ pt: CGPoint) -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 1080
        return CGPoint(x: pt.x, y: primaryHeight - pt.y)
    }

    static func postKey(keyCode: CGKeyCode, flags: CGEventFlags) {
        let done = OSAllocatedUnfairLock(initialState: false)
        DispatchQueue.global(qos: .userInteractive).async {
            let src = CGEventSource(stateID: .hidSystemState)
            let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true)
            down?.flags = flags
            let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false)
            up?.flags = flags
            down?.post(tap: .cghidEventTap)
            usleep(35_000)
            up?.post(tap: .cghidEventTap)
            usleep(35_000)
            done.withLock { $0 = true }
        }
        let deadline = Date().addingTimeInterval(2.0)
        while !done.withLock({ $0 }) && Date() < deadline {
            pump(0.02)
        }
    }

    static func postClick(at quartzPoint: CGPoint) {
        let done = OSAllocatedUnfairLock(initialState: false)
        DispatchQueue.global(qos: .userInteractive).async {
            let src = CGEventSource(stateID: .hidSystemState)
            let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: quartzPoint, mouseButton: .left)
            move?.post(tap: .cghidEventTap)
            usleep(45_000)

            let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: quartzPoint, mouseButton: .left)
            down?.post(tap: .cghidEventTap)
            usleep(45_000)

            let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: quartzPoint, mouseButton: .left)
            up?.post(tap: .cghidEventTap)
            usleep(45_000)
            done.withLock { $0 = true }
        }
        let deadline = Date().addingTimeInterval(2.0)
        while !done.withLock({ $0 }) && Date() < deadline {
            pump(0.02)
        }
    }

    static func postDrag(from: CGPoint, to: CGPoint, steps: Int) {
        let done = OSAllocatedUnfairLock(initialState: false)
        DispatchQueue.global(qos: .userInteractive).async {
            let src = CGEventSource(stateID: .hidSystemState)
            let move0 = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: from, mouseButton: .left)
            move0?.post(tap: .cghidEventTap)
            usleep(50_000)

            let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: from, mouseButton: .left)
            down?.post(tap: .cghidEventTap)
            usleep(70_000)

            for i in 1...max(1, steps) {
                let t = CGFloat(i) / CGFloat(max(1, steps))
                let p = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
                let drag = CGEvent(mouseEventSource: src, mouseType: .leftMouseDragged, mouseCursorPosition: p, mouseButton: .left)
                drag?.post(tap: .cghidEventTap)
                usleep(18_000)
            }

            let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: to, mouseButton: .left)
            up?.post(tap: .cghidEventTap)
            usleep(50_000)
            done.withLock { $0 = true }
        }
        let deadline = Date().addingTimeInterval(4.0)
        while !done.withLock({ $0 }) && Date() < deadline {
            pump(0.02)
        }
    }

    static func captureWindowImage(windowID: CGWindowID, to url: URL) -> CGImage? {
        guard let img = CGWindowListCreateImage(
            .null,
            .optionIncludingWindow,
            windowID,
            [.boundsIgnoreFraming, .bestResolution]
        ) else {
            return nil
        }
        let rep = NSBitmapImageRep(cgImage: img)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url, options: .atomic)
        }
        return img
    }
}
