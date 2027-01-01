import AVFoundation
import Foundation
import Speech

public struct VoiceRecognitionAvailability: Sendable {
    public let isAvailable: Bool
    public let supportsOnDevice: Bool

    public init(isAvailable: Bool, supportsOnDevice: Bool) {
        self.isAvailable = isAvailable
        self.supportsOnDevice = supportsOnDevice
    }
}

public struct VoiceRecognitionUpdate: Sendable {
    public let text: String
    public let segments: [TranscriptSegment]
    public let isFinal: Bool

    public init(text: String, segments: [TranscriptSegment], isFinal: Bool) {
        self.text = text
        self.segments = segments
        self.isFinal = isFinal
    }
}

public protocol VoiceSpeechSession: AnyObject, Sendable {
    func stop()
    func stopAudioInput()
    func finishTask()
}

public extension VoiceSpeechSession {
    func stopAudioInput() { stop() }
    func finishTask() { stop() }
}

/// System boundaries used by the production broker and deterministic tests.
public protocol VoiceSpeechSystem: Sendable {
    func availability(locale: VoiceLocaleOption) -> VoiceRecognitionAvailability
    func requestSpeechAuthorization(_ completion: @escaping @Sendable (Bool) -> Void)
    func requestMicrophoneAuthorization(_ completion: @escaping @Sendable (Bool) -> Void)
    func startLive(locale: VoiceLocaleOption, requiresOnDevice: Bool,
                   onUpdate: @escaping @Sendable (VoiceRecognitionUpdate) -> Void,
                   onLevel: @escaping @Sendable (Double) -> Void,
                   onError: @escaping @Sendable (Error) -> Void) throws -> any VoiceSpeechSession
    func transcribe(url: URL, locale: VoiceLocaleOption, requiresOnDevice: Bool,
                    onUpdate: @escaping @Sendable (VoiceRecognitionUpdate) -> Void,
                    onError: @escaping @Sendable (Error) -> Void) throws -> any VoiceSpeechSession
}

public enum VoiceSpeechError: LocalizedError {
    case unavailable
    case speechDenied
    case microphoneDenied

    public var errorDescription: String? {
        switch self {
        case .unavailable:
            return "On-device speech is unavailable. Download offline speech assets or choose another language in System Settings."
        case .speechDenied:
            return "Enable speech recognition for Modiv in System Settings."
        case .microphoneDenied:
            return "Enable microphone access for Modiv in System Settings."
        }
    }
}

public final class AppleVoiceSpeechSystem: VoiceSpeechSystem, @unchecked Sendable {
    public init() {}

    public func availability(locale: VoiceLocaleOption) -> VoiceRecognitionAvailability {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale.rawValue)) else {
            return .init(isAvailable: false, supportsOnDevice: false)
        }
        return .init(isAvailable: recognizer.isAvailable, supportsOnDevice: recognizer.supportsOnDeviceRecognition)
    }

    public func requestSpeechAuthorization(_ completion: @escaping @Sendable (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { completion($0 == .authorized) }
    }

    public func requestMicrophoneAuthorization(_ completion: @escaping @Sendable (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio, completionHandler: completion)
    }

    public func startLive(locale: VoiceLocaleOption, requiresOnDevice: Bool,
                          onUpdate: @escaping @Sendable (VoiceRecognitionUpdate) -> Void,
                          onLevel: @escaping @Sendable (Double) -> Void,
                          onError: @escaping @Sendable (Error) -> Void) throws -> any VoiceSpeechSession {
        guard requiresOnDevice,
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale.rawValue)),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { throw VoiceSpeechError.unavailable }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        let session = AppleVoiceSession(recognizer: recognizer, request: request, onError: onError)
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak session] buffer, _ in
            guard let session, session.canContinue else { return }
            request.append(buffer)
            var rms: Double = 0
            if let ch = buffer.floatChannelData?[0] {
                let frames = Int(buffer.frameLength)
                var sum: Float = 0
                for i in 0..<frames { sum += ch[i] * ch[i] }
                rms = min(1, Double(sqrt(sum / max(1, Float(frames)))) * 6)
            }
            onLevel(rms)
        }
        guard session.attachEngine(engine) else {
            input.removeTap(onBus: 0)
            request.endAudio()
            throw VoiceSpeechError.unavailable
        }
        guard session.canContinue else { session.stop(); throw VoiceSpeechError.unavailable }
        engine.prepare()
        guard session.canContinue else { session.stop(); throw VoiceSpeechError.unavailable }
        do { try engine.start() } catch { session.stop(); throw error }
        guard session.canContinue else {
            // A loss can stop the session while engine.start() is in progress.
            engine.stop()
            session.stop()
            throw VoiceSpeechError.unavailable
        }
        let task = recognizer.recognitionTask(with: request) { [weak session] result, error in
            guard let session, session.canContinue else { return }
            if let error { onError(error); return }
            if let result { onUpdate(Self.update(result)) }
        }
        guard session.attachTask(task) else {
            task.cancel()
            session.stop()
            throw VoiceSpeechError.unavailable
        }
        return session
    }

    public func transcribe(url: URL, locale: VoiceLocaleOption, requiresOnDevice: Bool,
                           onUpdate: @escaping @Sendable (VoiceRecognitionUpdate) -> Void,
                           onError: @escaping @Sendable (Error) -> Void) throws -> any VoiceSpeechSession {
        guard requiresOnDevice,
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale.rawValue)),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { throw VoiceSpeechError.unavailable }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        let session = AppleVoiceSession(recognizer: recognizer, request: request, onError: onError)
        guard session.canContinue else { session.stop(); throw VoiceSpeechError.unavailable }
        let task = recognizer.recognitionTask(with: request) { [weak session] result, error in
            guard let session, session.canContinue else { return }
            if let error { onError(error); return }
            if let result { onUpdate(Self.update(result)) }
        }
        guard session.attachTask(task) else {
            task.cancel()
            session.stop()
            throw VoiceSpeechError.unavailable
        }
        return session
    }

    private static func update(_ result: SFSpeechRecognitionResult) -> VoiceRecognitionUpdate {
        let segments = result.bestTranscription.segments.map {
            TranscriptSegment(startSeconds: $0.timestamp, endSeconds: $0.timestamp + max(0.2, $0.duration),
                              text: $0.substring, confidence: Double($0.confidence))
        }
        return .init(text: result.bestTranscription.formattedString, segments: segments, isFinal: result.isFinal)
    }
}

private final class AppleVoiceSession: NSObject, VoiceSpeechSession, SFSpeechRecognizerDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var availabilityLossReported = false
    private let recognizer: SFSpeechRecognizer
    private let request: SFSpeechRecognitionRequest
    private let onError: @Sendable (Error) -> Void
    var engine: AVAudioEngine?
    var task: SFSpeechRecognitionTask?

    init(recognizer: SFSpeechRecognizer, request: SFSpeechRecognitionRequest,
         onError: @escaping @Sendable (Error) -> Void) {
        self.recognizer = recognizer
        self.request = request
        self.onError = onError
        super.init()
        recognizer.delegate = self
    }

    var canContinue: Bool {
        lock.lock()
        let active = !stopped && !availabilityLossReported
        lock.unlock()
        guard active else { return false }
        guard recognizer.isAvailable && recognizer.supportsOnDeviceRecognition else {
            reportAvailabilityLoss()
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        return !stopped && !availabilityLossReported
    }

    func attachEngine(_ engine: AVAudioEngine) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped && !availabilityLossReported else { return false }
        self.engine = engine
        return true
    }

    func attachTask(_ task: SFSpeechRecognitionTask) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped && !availabilityLossReported else { return false }
        self.task = task
        return true
    }

    func speechRecognizer(_ speechRecognizer: SFSpeechRecognizer, availabilityDidChange available: Bool) {
        if !available || !speechRecognizer.supportsOnDeviceRecognition { reportAvailabilityLoss() }
    }

    private func reportAvailabilityLoss() {
        lock.lock()
        guard !stopped && !availabilityLossReported else { lock.unlock(); return }
        availabilityLossReported = true
        lock.unlock()
        // The recognizer can report loss from the real-time input tap. Stopping an
        // engine there can block that tap, so cancel it on a separate queue.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let shouldReport = !self.stopped && self.availabilityLossReported
            self.lock.unlock()
            guard shouldReport else { return }
            self.stop()
            self.onError(VoiceSpeechError.unavailable)
        }
    }

    func stopAudioInput() {
        lock.lock()
        let engine = self.engine
        self.engine = nil
        lock.unlock()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        if engine != nil { (request as? SFSpeechAudioBufferRecognitionRequest)?.endAudio() }
    }

    func finishTask() {
        stopAudioInput()
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        stopped = true
        let task = self.task
        self.task = nil
        lock.unlock()
        task?.finish()
    }

    func stop() {
        stopAudioInput()
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        stopped = true
        let task = self.task
        self.task = nil
        lock.unlock()
        task?.cancel()
    }
}

/// Bridges the upstream lifecycle coordinator to the injectable system boundary.
protocol VoiceMicrophoneAuthorizingDriver {
    func requestMicrophoneAuthorization(_ completion: @escaping @Sendable (Bool) -> Void)
}

extension AppleSpeechVoiceNoteDriver: VoiceMicrophoneAuthorizingDriver {
    func requestMicrophoneAuthorization(_ completion: @escaping @Sendable (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio, completionHandler: completion)
    }
}

private final class VoiceSystemSessionAdapter: VoiceLiveSessionHandle, VoiceFileTranscriptionHandle, @unchecked Sendable {
    let session: any VoiceSpeechSession
    init(_ session: any VoiceSpeechSession) { self.session = session }
    func stopAudioInput() { session.stopAudioInput() }
    func finishTask() { session.finishTask() }
    func cancelTask() { session.stop() }
    func cancel() { session.stop() }
}

final class VoiceSpeechSystemDriver: VoiceNoteSpeechDriver, VoiceMicrophoneAuthorizingDriver, @unchecked Sendable {
    let system: any VoiceSpeechSystem
    init(system: any VoiceSpeechSystem) { self.system = system }
    func requestAuthorization(_ completion: @escaping @Sendable (VoiceSpeechAuthStatus) -> Void) {
        system.requestSpeechAuthorization { completion($0 ? .authorized : .denied) }
    }
    func requestMicrophoneAuthorization(_ completion: @escaping @Sendable (Bool) -> Void) {
        system.requestMicrophoneAuthorization(completion)
    }
    func supportsOnDeviceRecognition(localeID: String) -> Bool {
        guard let locale = VoiceLocaleOption(rawValue: localeID) else { return false }
        return system.availability(locale: locale).supportsOnDevice
    }
    func isRecognizerAvailable(localeID: String) -> Bool {
        guard let locale = VoiceLocaleOption(rawValue: localeID) else { return false }
        return system.availability(locale: locale).isAvailable
    }
    func audioDurationSeconds(url: URL) -> Double? {
        guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 else { return nil }
        let duration = Double(file.length) / file.processingFormat.sampleRate
        return duration.isFinite && duration > 0 ? duration : nil
    }
    func startLiveSession(localeID: String, requiresOnDevice: Bool,
                          onAudioLevel: @escaping @Sendable (Double) -> Void,
                          onResult: @escaping @Sendable (VoiceSpeechRecognitionUpdate) -> Void,
                          onError: @escaping @Sendable (String) -> Void) throws -> any VoiceLiveSessionHandle {
        guard requiresOnDevice, let locale = VoiceLocaleOption(rawValue: localeID) else { throw VoiceSpeechError.unavailable }
        return VoiceSystemSessionAdapter(try system.startLive(locale: locale, requiresOnDevice: true,
            onUpdate: { onResult(.init(text: $0.text, segments: $0.segments, isFinal: $0.isFinal)) },
            onLevel: onAudioLevel, onError: { onError($0.localizedDescription) }))
    }
    func startFileTranscription(url: URL, localeID: String, requiresOnDevice: Bool,
                                onResult: @escaping @Sendable (VoiceSpeechRecognitionUpdate) -> Void,
                                onError: @escaping @Sendable (String) -> Void) throws -> any VoiceFileTranscriptionHandle {
        guard requiresOnDevice, let locale = VoiceLocaleOption(rawValue: localeID) else { throw VoiceSpeechError.unavailable }
        return VoiceSystemSessionAdapter(try system.transcribe(url: url, locale: locale, requiresOnDevice: true,
            onUpdate: { onResult(.init(text: $0.text, segments: $0.segments, isFinal: $0.isFinal)) },
            onError: { onError($0.localizedDescription) }))
    }
}

public enum VoiceRecognitionPolicy {
    public static func allowsRecognition(isAuthorized: Bool, isAvailable: Bool, supportsOnDevice: Bool) -> Bool {
        isAuthorized && isAvailable && supportsOnDevice
    }
}
