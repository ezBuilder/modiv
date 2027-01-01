import AppKit
import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

/// ScreenCaptureKit + AVAssetWriter local MP4 recorder (macOS 14+).
/// Writes to a hidden sibling `.tmp.mp4`, commits atomically on success, and deletes it on any failure or cancel.
public final class ScreenRecordingBroker: NSObject, @unchecked Sendable {
    public static let shared = ScreenRecordingBroker()

    private let lock = NSLock()
    private let videoQueue = DispatchQueue(label: "com.modiv.rec.video", qos: .userInitiated)
    private let audioQueue = DispatchQueue(label: "com.modiv.rec.audio", qos: .userInitiated)

    private var stream: SCStream?
    private var micSession: AVCaptureSession?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var sysAudioInput: AVAssetWriterInput?
    private var micAudioInput: AVAssetWriterInput?
    private var filePair: ScreenRecordingFilePair?
    private var sessionStarted = false
    private var frameCount = 0
    private var startedAt: Date?
    private var isStopping = false
    private var errorHandler: ((ScreenRecordingError) -> Void)?

    public override init() { super.init() }

    public var isRecording: Bool {
        lock.lock(); defer { lock.unlock() }
        return stream != nil && !isStopping
    }

    public func start(
        target: ScreenRecordingTarget,
        config: ScreenRecordingConfig = ScreenRecordingConfig(),
        outputDirectory: URL? = nil,
        excludingWindowIDs: [CGWindowID] = [],
        onUnexpectedError: @escaping (ScreenRecordingError) -> Void = { _ in }
    ) async -> Result<Date, ScreenRecordingError> {
        let screenState = PermissionCenter.shared.status(for: .screenRecording).state
        let micState = PermissionCenter.shared.status(for: .microphone).state
        if let err = ScreenRecordingPermissionPolicy.evaluate(screenRecording: screenState, microphone: micState, wantsMicrophone: config.includeMicrophone) {
            return .failure(err)
        }
        guard !isRecording else { return .failure(.alreadyActive) }

        let content: SCShareableContent
        do { content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
        catch { return .failure(.streamFailed(error.localizedDescription)) }

        let resolved: (filter: SCContentFilter, w: CGFloat, h: CGFloat, scale: CGFloat, srcRect: CGRect?)
        switch target {
        case .fullScreen(let displayID):
            let want = displayID ?? CGMainDisplayID()
            guard let d = content.displays.first(where: { $0.displayID == want }) ?? content.displays.first else {
                return .failure(.targetNotFound)
            }
            let excl = excludingWindowIDs.isEmpty ? [] : content.windows.filter { excludingWindowIDs.contains($0.windowID) }
            resolved = (SCContentFilter(display: d, excludingWindows: excl), CGFloat(d.width), CGFloat(d.height), await scale(for: d.displayID), nil)
        case .window(let wid, _):
            guard let w = content.windows.first(where: { $0.windowID == wid }) else { return .failure(.targetNotFound) }
            resolved = (SCContentFilter(desktopIndependentWindow: w), w.frame.width, w.frame.height, await scale(for: w.frame), nil)
        case .region(let globalRect):
            let rect = globalRect.standardized
            guard rect.width >= 16, rect.height >= 16 else { return .failure(.invalidRegion) }
            let center = CGPoint(x: rect.midX, y: rect.midY)
            guard let d = content.displays.first(where: { CGDisplayBounds($0.displayID).contains(center) }) ?? content.displays.first,
                  let local = CaptureDisplayGeometry.displayLocalSourceRect(globalTopLeftRect: rect, displayBounds: CGDisplayBounds(d.displayID)) else {
                return .failure(.invalidRegion)
            }
            let excl = excludingWindowIDs.isEmpty ? [] : content.windows.filter { excludingWindowIDs.contains($0.windowID) }
            resolved = (SCContentFilter(display: d, excludingWindows: excl), local.width, local.height, await scale(for: d.displayID), local)
        }

        let px = CaptureDisplayGeometry.pixelDimensions(logicalWidth: resolved.w, logicalHeight: resolved.h, backingScale: resolved.scale)
        let width = ScreenRecordingFilePolicy.evenDimension(px.width)
        let height = ScreenRecordingFilePolicy.evenDimension(px.height)

        let dir = outputDirectory ?? ScreenRecordingFilePolicy.defaultOutputDirectory()
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        catch { return .failure(.writerSetupFailed(error.localizedDescription)) }
        let pair = ScreenRecordingFilePolicy.makeFilePair(in: dir)

        let aw: AVAssetWriter
        do { aw = try AVAssetWriter(outputURL: pair.tempURL, fileType: .mp4) }
        catch { ScreenRecordingFilePolicy.cleanupTempFile(pair.tempURL); return .failure(.writerSetupFailed(error.localizedDescription)) }

        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(2_000_000, min(20_000_000, width * height * 4)),
                AVVideoExpectedSourceFrameRateKey: config.frameRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ])
        vIn.expectsMediaDataInRealTime = true
        guard aw.canAdd(vIn) else { ScreenRecordingFilePolicy.cleanupTempFile(pair.tempURL); return .failure(.writerSetupFailed("H.264 input rejected")) }
        aw.add(vIn)

        let aac: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000]
        let sIn: AVAssetWriterInput? = config.includeSystemAudio ? { let i = AVAssetWriterInput(mediaType: .audio, outputSettings: aac); i.expectsMediaDataInRealTime = true; return aw.canAdd(i) ? { aw.add(i); return i }() : nil }() : nil
        let mIn: AVAssetWriterInput? = config.includeMicrophone ? { let i = AVAssetWriterInput(mediaType: .audio, outputSettings: aac); i.expectsMediaDataInRealTime = true; return aw.canAdd(i) ? { aw.add(i); return i }() : nil }() : nil

        guard aw.startWriting() else {
            ScreenRecordingFilePolicy.cleanupTempFile(pair.tempURL)
            return .failure(.writerSetupFailed(aw.error?.localizedDescription ?? "Writer failed"))
        }

        let cfg = SCStreamConfiguration()
        cfg.width = width; cfg.height = height
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.frameRate))
        cfg.queueDepth = 5; cfg.showsCursor = config.showsCursor; cfg.pixelFormat = kCVPixelFormatType_32BGRA
        if let src = resolved.srcRect { cfg.sourceRect = src }
        if config.includeSystemAudio {
            cfg.capturesAudio = true; cfg.excludesCurrentProcessAudio = true
            cfg.sampleRate = 48_000; cfg.channelCount = 2
        }

        let sc = SCStream(filter: resolved.filter, configuration: cfg, delegate: self)
        do {
            try sc.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
            if config.includeSystemAudio { try sc.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue) }
        } catch {
            aw.cancelWriting(); ScreenRecordingFilePolicy.cleanupTempFile(pair.tempURL)
            return .failure(.streamFailed(error.localizedDescription))
        }

        var mic: AVCaptureSession?
        if config.includeMicrophone {
            do { mic = try makeMicSession() }
            catch { aw.cancelWriting(); ScreenRecordingFilePolicy.cleanupTempFile(pair.tempURL); return .failure(.streamFailed(error.localizedDescription)) }
        }

        let now = Date()
        lock.lock()
        stream = sc; micSession = mic; writer = aw; videoInput = vIn; sysAudioInput = sIn; micAudioInput = mIn
        filePair = pair; sessionStarted = false; frameCount = 0; startedAt = now; isStopping = false; errorHandler = onUnexpectedError
        lock.unlock()

        do {
            try await sc.startCapture()
            mic?.startRunning()
            return .success(now)
        } catch {
            await abort(error: .streamFailed(error.localizedDescription))
            return .failure(.streamFailed(error.localizedDescription))
        }
    }

    public func stop() async -> Result<(outputURL: URL, durationSeconds: TimeInterval, byteSize: Int64), ScreenRecordingError> {
        lock.lock()
        guard let sc = stream, let pair = filePair, let aw = writer, !isStopping else {
            lock.unlock(); return .failure(.noFramesRecorded)
        }
        isStopping = true
        let mic = micSession, startDate = startedAt ?? Date(), hadFrames = frameCount > 0
        let vIn = videoInput, sIn = sysAudioInput, mIn = micAudioInput
        lock.unlock()

        mic?.stopRunning()
        try? await sc.stopCapture()

        let result: Result<(outputURL: URL, durationSeconds: TimeInterval, byteSize: Int64), ScreenRecordingError>
        if !hadFrames {
            aw.cancelWriting(); ScreenRecordingFilePolicy.cleanupTempFile(pair.tempURL)
            result = .failure(.noFramesRecorded)
        } else {
            vIn?.markAsFinished(); sIn?.markAsFinished(); mIn?.markAsFinished()
            let status = await withCheckedContinuation { cont in aw.finishWriting { cont.resume(returning: aw.status) } }
            if status == .completed {
                result = ScreenRecordingFilePolicy.commitTempFile(tempURL: pair.tempURL, to: pair.finalURL)
                    .map { (outputURL: pair.finalURL, durationSeconds: max(0, Date().timeIntervalSince(startDate)), byteSize: $0) }
            } else {
                aw.cancelWriting(); ScreenRecordingFilePolicy.cleanupTempFile(pair.tempURL)
                result = .failure(.finalizeFailed(aw.error?.localizedDescription ?? "Writer status \(status.rawValue)"))
            }
        }
        lock.lock(); clearLocked(); lock.unlock()
        return result
    }

    public func cancel() async { await abort(error: nil) }

    private func abort(error: ScreenRecordingError?) async {
        lock.lock()
        let sc = stream, mic = micSession, aw = writer, pair = filePair, handler = errorHandler
        clearLocked(); lock.unlock()
        mic?.stopRunning()
        if let sc { try? await sc.stopCapture() }
        aw?.cancelWriting()
        if let pair { ScreenRecordingFilePolicy.cleanupTempFile(pair.tempURL) }
        if let error { handler?(error) }
    }

    private func clearLocked() {
        stream = nil; micSession = nil; writer = nil; videoInput = nil; sysAudioInput = nil; micAudioInput = nil
        filePair = nil; sessionStarted = false; frameCount = 0; startedAt = nil; isStopping = false; errorHandler = nil
    }

    private func makeMicSession() throws -> AVCaptureSession {
        guard let dev = AVCaptureDevice.default(for: .audio) else { throw ScreenRecordingError.streamFailed("No microphone") }
        let s = AVCaptureSession()
        let inp = try AVCaptureDeviceInput(device: dev)
        let out = AVCaptureAudioDataOutput()
        out.setSampleBufferDelegate(self, queue: audioQueue)
        guard s.canAddInput(inp), s.canAddOutput(out) else { throw ScreenRecordingError.streamFailed("Microphone session rejected") }
        s.addInput(inp); s.addOutput(out)
        return s
    }

    @MainActor private func scale(for displayID: CGDirectDisplayID) -> CGFloat {
        for s in NSScreen.screens {
            if let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber, CGDirectDisplayID(n.uint32Value) == displayID {
                return s.backingScaleFactor
            }
        }
        return NSScreen.main?.backingScaleFactor ?? 2.0
    }

    @MainActor private func scale(for frame: CGRect) -> CGFloat {
        NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) })?.backingScaleFactor
            ?? NSScreen.main?.backingScaleFactor ?? 2.0
    }
}

extension ScreenRecordingBroker: SCStreamOutput, SCStreamDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    public func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard CMSampleBufferDataIsReady(sb) else { return }
        if type == .screen {
            guard let att = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let raw = att.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
            appendVideo(sb)
        } else if type == .audio {
            appendAudio(sb, isMic: false)
        }
    }

    public func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        if CMSampleBufferDataIsReady(sb) { appendAudio(sb, isMic: true) }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { [weak self] in await self?.abort(error: .streamFailed(error.localizedDescription)) }
    }

    private func appendVideo(_ sb: CMSampleBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard let aw = writer, let vIn = videoInput, !isStopping else { return }
        if !sessionStarted { aw.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(sb)); sessionStarted = true }
        if aw.status == .writing && vIn.isReadyForMoreMediaData { vIn.append(sb); frameCount += 1 }
    }

    private func appendAudio(_ sb: CMSampleBuffer, isMic: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard let aw = writer, let inp = isMic ? micAudioInput : sysAudioInput, sessionStarted, !isStopping else { return }
        if aw.status == .writing && inp.isReadyForMoreMediaData { inp.append(sb) }
    }
}
