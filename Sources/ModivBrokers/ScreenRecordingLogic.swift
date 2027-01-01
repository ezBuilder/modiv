import CoreGraphics
import Foundation

public enum ScreenRecordingMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case fullScreen, window, region
    public var id: String { rawValue }
}

public enum ScreenRecordingTarget: Sendable, Equatable {
    case fullScreen(displayID: CGDirectDisplayID?)
    case window(windowID: CGWindowID, title: String)
    case region(globalTopLeftRect: CGRect)

    public var mode: ScreenRecordingMode {
        switch self {
        case .fullScreen: return .fullScreen
        case .window: return .window
        case .region: return .region
        }
    }
}

public struct ScreenRecordingConfig: Sendable, Equatable, Codable {
    public var includeSystemAudio: Bool
    public var includeMicrophone: Bool
    public var frameRate: Int
    public var showsCursor: Bool

    public static let minFrameRate = 15
    public static let maxFrameRate = 60

    public init(includeSystemAudio: Bool = false, includeMicrophone: Bool = false, frameRate: Int = 30, showsCursor: Bool = true) {
        self.includeSystemAudio = includeSystemAudio
        self.includeMicrophone = includeMicrophone
        self.frameRate = min(Self.maxFrameRate, max(Self.minFrameRate, frameRate))
        self.showsCursor = showsCursor
    }

    public var hasAudio: Bool { includeSystemAudio || includeMicrophone }
}

public enum ScreenRecordingError: Error, Sendable, Equatable {
    case screenRecordingPermissionDenied
    case microphonePermissionDenied
    case invalidRegion
    case targetNotFound
    case writerSetupFailed(String)
    case streamFailed(String)
    case noFramesRecorded
    case finalizeFailed(String)
    case cancelled
    case alreadyActive

    public var localizationKey: String {
        switch self {
        case .screenRecordingPermissionDenied: return "capture.rec.err_screen_perm"
        case .microphonePermissionDenied: return "capture.rec.err_mic_perm"
        case .invalidRegion: return "capture.rec.err_invalid_region"
        case .targetNotFound: return "capture.rec.err_target_missing"
        case .cancelled: return "capture.rec.toast_cancelled"
        case .alreadyActive: return "capture.rec.err_already_active"
        case .writerSetupFailed, .streamFailed, .noFramesRecorded, .finalizeFailed: return "capture.rec.err_failed"
        }
    }
}

public enum ScreenRecordingPermissionPolicy {
    /// Screen Recording permission is always required; Microphone is required only when `wantsMicrophone` is true.
    public static func evaluate(
        screenRecording: TCCPermissionState,
        microphone: TCCPermissionState,
        wantsMicrophone: Bool
    ) -> ScreenRecordingError? {
        guard screenRecording == .granted else { return .screenRecordingPermissionDenied }
        if wantsMicrophone && microphone != .granted { return .microphonePermissionDenied }
        return nil
    }
}

public enum ScreenRecordingPhase: Sendable, Equatable {
    case idle, selecting, finalizing
    case recording(startedAt: Date)
    case completed(outputURL: URL, durationSeconds: TimeInterval, byteSize: Int64)
    case failed(ScreenRecordingError)

    public var isActive: Bool {
        switch self {
        case .selecting, .recording, .finalizing: return true
        case .idle, .completed, .failed: return false
        }
    }
}

public struct ScreenRecordingStateMachine: Sendable, Equatable {
    public private(set) var phase: ScreenRecordingPhase = .idle
    public init(phase: ScreenRecordingPhase = .idle) { self.phase = phase }

    @discardableResult
    public mutating func beginSelection() -> Bool {
        guard !phase.isActive else { return false }
        phase = .selecting
        return true
    }

    @discardableResult
    public mutating func startRecording(at date: Date = Date()) -> Bool {
        switch phase {
        case .idle, .selecting, .completed, .failed:
            phase = .recording(startedAt: date)
            return true
        case .recording, .finalizing:
            return false
        }
    }

    @discardableResult
    public mutating func beginFinalizing() -> Bool {
        guard case .recording = phase else { return false }
        phase = .finalizing
        return true
    }

    @discardableResult
    public mutating func complete(outputURL: URL, durationSeconds: TimeInterval, byteSize: Int64) -> Bool {
        guard case .finalizing = phase else { return false }
        phase = .completed(outputURL: outputURL, durationSeconds: max(0, durationSeconds), byteSize: max(0, byteSize))
        return true
    }

    public mutating func fail(_ error: ScreenRecordingError) { phase = .failed(error) }
    public mutating func cancel() { phase = .idle }
}

public struct ScreenRecordingFilePair: Sendable, Equatable {
    public let tempURL: URL
    public let finalURL: URL
}

public enum ScreenRecordingFilePolicy {
    public static let minVideoDimension = 16
    public static let maxVideoDimension = 7680

    /// H.264 requires even integer dimensions.
    public static func evenDimension(_ rawValue: Int) -> Int {
        let clamped = min(maxVideoDimension, max(minVideoDimension, rawValue))
        return clamped % 2 == 0 ? clamped : max(minVideoDimension, clamped - 1)
    }

    public static func formatElapsed(_ seconds: TimeInterval) -> String {
        let safe = seconds.isFinite ? max(0, Int(seconds.rounded(.down))) : 0
        let h = safe / 3600, m = (safe % 3600) / 60, s = safe % 60
        return h > 0 ? String(format: "%02d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    public static func defaultOutputDirectory(fileManager: FileManager = .default) -> URL {
        fileManager.urls(for: .moviesDirectory, in: .userDomainMask).first ?? fileManager.temporaryDirectory
    }

    /// Creates a hidden sibling temp file and a non-overwriting final `.mp4` URL in the same directory for atomic move.
    public static func makeFilePair(
        in directory: URL,
        now: Date = Date(),
        uniqueID: UUID = UUID(),
        fileManager: FileManager = .default
    ) -> ScreenRecordingFilePair {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd-HHmmss"
        let base = "Modiv-Recording-\(df.string(from: now))"
        var finalURL = directory.appendingPathComponent("\(base).mp4")
        var n = 2
        while fileManager.fileExists(atPath: finalURL.path) {
            finalURL = directory.appendingPathComponent("\(base)-\(n).mp4")
            n += 1
        }
        let tempURL = directory.appendingPathComponent(".modiv-rec-\(uniqueID.uuidString).tmp.mp4")
        return ScreenRecordingFilePair(tempURL: tempURL, finalURL: finalURL)
    }

    /// Atomically moves a valid, non-empty temp MP4 to `finalURL`; deletes `tempURL` on any failure.
    public static func commitTempFile(tempURL: URL, to finalURL: URL, fileManager: FileManager = .default) -> Result<Int64, ScreenRecordingError> {
        guard fileManager.fileExists(atPath: tempURL.path) else {
            return .failure(.finalizeFailed("Temporary file missing"))
        }
        let size = ((try? fileManager.attributesOfItem(atPath: tempURL.path))?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            cleanupTempFile(tempURL, fileManager: fileManager)
            return .failure(.noFramesRecorded)
        }
        do {
            var dst = finalURL
            if fileManager.fileExists(atPath: dst.path) {
                let stem = finalURL.deletingPathExtension().lastPathComponent
                let dir = finalURL.deletingLastPathComponent()
                var idx = 2
                while fileManager.fileExists(atPath: dir.appendingPathComponent("\(stem)-\(idx).mp4").path) { idx += 1 }
                dst = dir.appendingPathComponent("\(stem)-\(idx).mp4")
            }
            try fileManager.moveItem(at: tempURL, to: dst)
            return .success(size)
        } catch {
            cleanupTempFile(tempURL, fileManager: fileManager)
            return .failure(.finalizeFailed(error.localizedDescription))
        }
    }

    public static func cleanupTempFile(_ tempURL: URL, fileManager: FileManager = .default) {
        if fileManager.fileExists(atPath: tempURL.path) { try? fileManager.removeItem(at: tempURL) }
    }
}
