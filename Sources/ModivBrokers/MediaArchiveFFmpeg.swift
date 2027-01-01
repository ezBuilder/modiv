import Foundation

// MARK: - Optional External ffmpeg Integration (Round 92)
// Never bundled or downloaded. Only surfaces WebM / AV1 / FLAC when a user-installed
// ffmpeg binary is detected on disk. Always executes via Process.arguments array (no shell).

public enum FFmpegOutputFormat: String, Codable, CaseIterable, Sendable, Identifiable {
    case webm
    case av1
    case flac

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .webm: return "mediaconv.ffmpeg.format.webm"
        case .av1: return "mediaconv.ffmpeg.format.av1"
        case .flac: return "mediaconv.ffmpeg.format.flac"
        }
    }

    public var displayName: String {
        switch self {
        case .webm: return "WebM"
        case .av1: return "AV1"
        case .flac: return "FLAC"
        }
    }

    public var fileExtension: String {
        switch self {
        case .webm: return "webm"
        case .av1: return "mp4"
        case .flac: return "flac"
        }
    }

    public var muxerFormat: String {
        switch self {
        case .webm: return "webm"
        case .av1: return "mp4"
        case .flac: return "flac"
        }
    }

    public var defaultFileSuffix: String {
        switch self {
        case .webm: return "_modiv"
        case .av1: return "_av1"
        case .flac: return "_audio"
        }
    }

    public var requiresVideo: Bool {
        switch self {
        case .webm, .av1: return true
        case .flac: return false
        }
    }

    public static func visibleFormats(detectedExecutablePath: String?) -> [FFmpegOutputFormat] {
        guard let path = detectedExecutablePath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !path.isEmpty else {
            return []
        }
        return allCases
    }
}

public struct FFmpegInstallation: Sendable, Equatable {
    public let executablePath: String
    public let versionLine: String?

    public init(executablePath: String, versionLine: String? = nil) {
        self.executablePath = executablePath
        self.versionLine = versionLine
    }
}

public enum MediaArchiveFFmpeg {
    public static let candidatePaths: [String] = [
        "/opt/homebrew/bin/ffmpeg",
        "/usr/local/bin/ffmpeg",
        "/opt/local/bin/ffmpeg",
        "/usr/bin/ffmpeg"
    ]

    /// Finds an already-installed ffmpeg binary on the user's Mac without bundling or downloading.
    /// Rejects empty or relative entries so execution always targets an explicit absolute path.
    public static func detectExecutablePath(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        extraPaths: [String] = [],
        isExecutableFile: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        var candidates: [String] = []
        candidates.append(contentsOf: extraPaths)
        candidates.append(contentsOf: candidatePaths)

        if let rawPath = environment["PATH"], !rawPath.isEmpty {
            for entry in rawPath.split(separator: ":") {
                let trimmed = String(entry).trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.hasPrefix("/") else { continue }
                let joined = trimmed.hasSuffix("/") ? "\(trimmed)ffmpeg" : "\(trimmed)/ffmpeg"
                candidates.append(joined)
            }
        }

        var seen: Set<String> = []
        for rawCandidate in candidates {
            let trimmed = rawCandidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("/"), !seen.contains(trimmed) else { continue }
            seen.insert(trimmed)
            if isExecutableFile(trimmed) {
                return trimmed
            }
        }
        return nil
    }

    public static func detectInstallation(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        extraPaths: [String] = [],
        isExecutableFile: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> FFmpegInstallation? {
        guard let path = detectExecutablePath(
            environment: environment,
            extraPaths: extraPaths,
            isExecutableFile: isExecutableFile
        ) else {
            return nil
        }
        return FFmpegInstallation(executablePath: path, versionLine: nil)
    }

    public static func defaultOutputURL(for inputURL: URL, format: FFmpegOutputFormat) -> URL {
        let std = inputURL.standardizedFileURL
        let stem = std.deletingPathExtension().lastPathComponent
        let dir = std.deletingLastPathComponent()
        return dir.appendingPathComponent("\(stem)\(format.defaultFileSuffix).\(format.fileExtension)")
    }

    public static func resolveSafeOutputURL(
        inputURL: URL,
        requestedOutputURL: URL,
        fileManager: FileManager = .default
    ) -> Result<URL, MediaArchiveError> {
        MediaArchiveFileSafety.resolveSafeOutputURL(
            inputURL: inputURL,
            requestedOutputURL: requestedOutputURL,
            fileManager: fileManager
        )
    }

    /// Builds a direct argument array for `Process.arguments` (never invokes a shell).
    public static func buildArguments(
        inputPath: String,
        stagingOutputPath: String,
        format: FFmpegOutputFormat,
        options: VideoExportOptions = VideoExportOptions()
    ) -> [String] {
        var args: [String] = [
            "-hide_banner",
            "-nostdin",
            "-n",
            "-progress", "pipe:1",
            "-nostats"
        ]

        let startSec = options.trimStartSeconds
        if let start = startSec, start.isFinite, start > 0 {
            args.append(contentsOf: ["-ss", formatSeconds(start)])
        }

        args.append(contentsOf: ["-i", inputPath])

        if let end = options.trimEndSeconds, end.isFinite {
            let baseStart = (startSec?.isFinite == true ? max(0, startSec ?? 0) : 0)
            let span = end - baseStart
            if span > 0 {
                args.append(contentsOf: ["-t", formatSeconds(span)])
            }
        }

        switch format {
        case .webm:
            let crf = webmCRF(for: options.preset)
            if options.preset == .hd720 {
                args.append(contentsOf: ["-vf", "scale='min(1280,iw)':-2"])
            }
            args.append(contentsOf: [
                "-c:v", "libvpx-vp9",
                "-b:v", "0",
                "-crf", crf,
                "-c:a", "libopus",
                "-b:a", "128k"
            ])

        case .av1:
            let crf = av1CRF(for: options.preset)
            let speed = av1Speed(for: options.preset)
            if options.preset == .hd720 {
                args.append(contentsOf: ["-vf", "scale='min(1280,iw)':-2"])
            }
            args.append(contentsOf: [
                "-c:v", "libsvtav1",
                "-crf", crf,
                "-preset", speed,
                "-c:a", "aac",
                "-b:a", "160k",
                "-movflags", "+faststart"
            ])

        case .flac:
            args.append(contentsOf: [
                "-vn",
                "-c:a", "flac"
            ])
        }

        args.append(contentsOf: ["-f", format.muxerFormat, stagingOutputPath])
        return args
    }

    /// Parses one line of `ffmpeg -progress pipe:1` output into a clamped fraction `[0, 1]`.
    public static func parseProgressLine(_ line: String, totalDurationSeconds: Double) -> Double? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let eqIndex = trimmed.firstIndex(of: "=") else {
            return nil
        }

        let key = trimmed[..<eqIndex].trimmingCharacters(in: .whitespaces)
        let value = trimmed[trimmed.index(after: eqIndex)...].trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty, value.uppercased() != "N/A" else {
            return nil
        }

        if key == "progress" {
            return value == "end" ? 1.0 : nil
        }

        guard totalDurationSeconds.isFinite, totalDurationSeconds > 0 else {
            return nil
        }

        let elapsedSeconds: Double
        switch key {
        case "out_time_us", "out_time_ms":
            // ffmpeg historically emits microseconds for both `out_time_us` and `out_time_ms`.
            guard let rawMicros = Double(value), rawMicros.isFinite, rawMicros >= 0 else {
                return nil
            }
            elapsedSeconds = rawMicros / 1_000_000.0

        case "out_time":
            guard let parsed = parseClockDuration(value) else {
                return nil
            }
            elapsedSeconds = parsed

        default:
            return nil
        }

        return min(1.0, max(0.0, elapsedSeconds / totalDurationSeconds))
    }

    private static func parseClockDuration(_ raw: String) -> Double? {
        let parts = raw.split(separator: ":")
        guard parts.count == 3,
              let hours = Double(parts[0]),
              let minutes = Double(parts[1]),
              let seconds = Double(parts[2]),
              hours >= 0, minutes >= 0, seconds >= 0,
              hours.isFinite, minutes.isFinite, seconds.isFinite else {
            return nil
        }
        return (hours * 3600.0) + (minutes * 60.0) + seconds
    }

    private static func webmCRF(for preset: VideoTranscodePreset) -> String {
        switch preset {
        case .highest: return "24"
        case .hd720: return "30"
        case .medium: return "36"
        }
    }

    private static func av1CRF(for preset: VideoTranscodePreset) -> String {
        switch preset {
        case .highest: return "26"
        case .hd720: return "32"
        case .medium: return "38"
        }
    }

    private static func av1Speed(for preset: VideoTranscodePreset) -> String {
        switch preset {
        case .highest: return "6"
        case .hd720: return "8"
        case .medium: return "10"
        }
    }

    private static func formatSeconds(_ value: Double) -> String {
        String(format: "%.3f", value)
    }

    /// Executes an already-installed ffmpeg binary via `Process.arguments` into a temporary
    /// staging file, parses progress, supports cancellation, never overwrites the source,
    /// cleans up partial output on failure/cancel, and atomically moves the completed file.
    public static func runExport(
        executablePath: String,
        inputURL: URL,
        outputURL: URL,
        format: FFmpegOutputFormat,
        options: VideoExportOptions = VideoExportOptions(),
        durationHintSeconds: Double? = nil,
        cancelHandle: MediaExportCancellationToken = MediaExportCancellationToken(),
        progress: (@Sendable (Double) -> Void)? = nil
    ) -> Result<MediaExportResult, MediaArchiveError> {
        let trimmedExec = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedExec.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: trimmedExec) else {
            return .failure(.exportFailed("ffmpeg executable not found"))
        }

        let fm = FileManager.default
        let stdInput = inputURL.standardizedFileURL
        guard fm.fileExists(atPath: stdInput.path) else {
            return .failure(.inputNotFound)
        }

        let safeOutputURL: URL
        switch resolveSafeOutputURL(inputURL: stdInput, requestedOutputURL: outputURL, fileManager: fm) {
        case .success(let resolved):
            safeOutputURL = resolved
        case .failure(let err):
            return .failure(err)
        }

        if let start = options.trimStartSeconds, start < 0 {
            return .failure(.invalidTrimRange)
        }
        if let end = options.trimEndSeconds {
            let start = max(0, options.trimStartSeconds ?? 0)
            if end <= start {
                return .failure(.invalidTrimRange)
            }
        }

        let outputDir = safeOutputURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)
        } catch {
            return .failure(.fileOperationFailed(error.localizedDescription))
        }

        let stagingURL = MediaArchiveFileSafety.makeStagingFileURL(in: outputDir, fileExtension: format.fileExtension)
        defer {
            if fm.fileExists(atPath: stagingURL.path) {
                try? fm.removeItem(at: stagingURL)
            }
        }

        if cancelHandle.isCancelled {
            return .failure(.cancelled)
        }

        let totalDuration = resolvedTargetDuration(
            inputDuration: durationHintSeconds,
            options: options
        )

        let task = Process()
        task.executableURL = URL(fileURLWithPath: trimmedExec)
        task.arguments = buildArguments(
            inputPath: stdInput.path,
            stagingOutputPath: stagingURL.path,
            format: format,
            options: options
        )

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = stdoutPipe
        task.standardError = stderrPipe

        let stderrBuffer = BoundedStderrCollector(limitBytes: 65_536)
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty {
                stderrBuffer.append(chunk)
            }
        }

        let processState = ProcessTerminateGuard(process: task)
        cancelHandle.setCancelHandler {
            processState.terminateIfRunning()
        }

        do {
            try task.run()
        } catch {
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            return .failure(.exportFailed(error.localizedDescription))
        }

        var lineBuffer = Data()
        let outHandle = stdoutPipe.fileHandleForReading
        while true {
            let chunk = outHandle.availableData
            if chunk.isEmpty { break }
            lineBuffer.append(chunk)
            while let newlineRange = lineBuffer.range(of: Data([0x0A])) {
                let lineData = lineBuffer.subdata(in: lineBuffer.startIndex..<newlineRange.lowerBound)
                lineBuffer.removeSubrange(lineBuffer.startIndex..<newlineRange.upperBound)
                let line = String(decoding: lineData, as: UTF8.self)
                if let fraction = parseProgressLine(line, totalDurationSeconds: totalDuration) {
                    progress?(fraction)
                }
            }
        }
        if !lineBuffer.isEmpty {
            let tail = String(decoding: lineBuffer, as: UTF8.self)
            if let fraction = parseProgressLine(tail, totalDurationSeconds: totalDuration) {
                progress?(fraction)
            }
        }

        task.waitUntilExit()
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        if !remainingErr.isEmpty {
            stderrBuffer.append(remainingErr)
        }

        if cancelHandle.isCancelled {
            return .failure(.cancelled)
        }

        guard task.terminationStatus == 0 else {
            let detail = stderrBuffer.snapshotString()
            return .failure(.exportFailed(detail))
        }

        let outBytes = Int64((try? stagingURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard outBytes > 0 else {
            return .failure(.outputVerificationFailed)
        }

        let finalURL = MediaArchiveFileSafety.uniqueOutputURL(for: safeOutputURL, fileManager: fm)
        do {
            try fm.moveItem(at: stagingURL, to: finalURL)
        } catch {
            return .failure(.fileOperationFailed(error.localizedDescription))
        }

        var warnings: [MediaArchiveWarning] = []
        if finalURL.lastPathComponent != outputURL.standardizedFileURL.lastPathComponent {
            warnings.append(.renamedToAvoidOverwrite(
                originalName: outputURL.lastPathComponent,
                actualName: finalURL.lastPathComponent
            ))
        }

        progress?(1.0)
        return .success(MediaExportResult(
            outputURL: finalURL,
            outputBytes: outBytes,
            durationSeconds: totalDuration > 0 ? totalDuration : 0,
            warnings: warnings
        ))
    }

    private static func resolvedTargetDuration(inputDuration: Double?, options: VideoExportOptions) -> Double {
        let start = max(0, options.trimStartSeconds ?? 0)
        if let end = options.trimEndSeconds, end > start {
            return end - start
        }
        if let inputDuration, inputDuration.isFinite, inputDuration > start {
            return inputDuration - start
        }
        return 0
    }
}

private final class BoundedStderrCollector: @unchecked Sendable {
    private let lock = NSLock()
    private let limitBytes: Int
    private var data = Data()

    init(limitBytes: Int) {
        self.limitBytes = limitBytes
    }

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        if data.count >= limitBytes { return }
        let remaining = limitBytes - data.count
        if chunk.count <= remaining {
            data.append(chunk)
        } else {
            data.append(chunk.prefix(remaining))
        }
    }

    func snapshotString() -> String {
        lock.lock()
        let copy = data
        lock.unlock()
        return String(decoding: copy, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private final class ProcessTerminateGuard: @unchecked Sendable {
    private let process: Process

    init(process: Process) {
        self.process = process
    }

    func terminateIfRunning() {
        if process.isRunning {
            process.terminate()
        }
    }
}
