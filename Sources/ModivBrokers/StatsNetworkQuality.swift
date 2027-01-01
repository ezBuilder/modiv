import Foundation

/// Single measurement captured from macOS `/usr/bin/networkQuality -c`.
public struct NetworkQualityResult: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let measuredAt: Date
    public let downloadMbps: Double
    public let uploadMbps: Double
    public let responsivenessRPM: Double?
    public let downloadRPM: Double?
    public let uploadRPM: Double?
    public let baseRTTMs: Double?
    public let interfaceName: String?
    public let testEndpoint: String?
    public let downloadFlows: Int?
    public let uploadFlows: Int?

    public init(
        id: UUID = UUID(),
        measuredAt: Date = Date(),
        downloadMbps: Double,
        uploadMbps: Double,
        responsivenessRPM: Double? = nil,
        downloadRPM: Double? = nil,
        uploadRPM: Double? = nil,
        baseRTTMs: Double? = nil,
        interfaceName: String? = nil,
        testEndpoint: String? = nil,
        downloadFlows: Int? = nil,
        uploadFlows: Int? = nil
    ) {
        self.id = id
        self.measuredAt = measuredAt
        self.downloadMbps = downloadMbps
        self.uploadMbps = uploadMbps
        self.responsivenessRPM = responsivenessRPM
        self.downloadRPM = downloadRPM
        self.uploadRPM = uploadRPM
        self.baseRTTMs = baseRTTMs
        self.interfaceName = interfaceName
        self.testEndpoint = testEndpoint
        self.downloadFlows = downloadFlows
        self.uploadFlows = uploadFlows
    }
}

public enum NetworkQualityError: Error, Equatable, Sendable {
    case unavailable
    case cancelled
    case timeout(seconds: Int)
    case nonZeroExit(code: Int32, detail: String)
    case invalidJSON
    case missingThroughput
    case launchFailed(String)
}

/// Parses the JSON output produced by `/usr/bin/networkQuality -c`.
public enum NetworkQualityParser {
    private struct RawPayload: Decodable {
        let dl_throughput: Double?
        let ul_throughput: Double?
        let responsiveness: Double?
        let dl_responsiveness: Double?
        let ul_responsiveness: Double?
        let base_rtt: Double?
        let interface_name: String?
        let test_endpoint: String?
        let dl_flows: Int?
        let ul_flows: Int?
    }

    public static func parse(
        data: Data,
        id: UUID = UUID(),
        measuredAt: Date = Date()
    ) -> Result<NetworkQualityResult, NetworkQualityError> {
        guard !data.isEmpty else {
            return .failure(.invalidJSON)
        }
        guard let raw = try? JSONDecoder().decode(RawPayload.self, from: data) else {
            return .failure(.invalidJSON)
        }

        let dlBps = sanitizedPositive(raw.dl_throughput)
        let ulBps = sanitizedPositive(raw.ul_throughput)
        guard let dlBps, let ulBps else {
            return .failure(.missingThroughput)
        }

        let dlRPM = sanitizedPositive(raw.dl_responsiveness)
        let ulRPM = sanitizedPositive(raw.ul_responsiveness)
        let combinedRPM: Double?
        if let direct = sanitizedPositive(raw.responsiveness) {
            combinedRPM = direct
        } else if let dlRPM, let ulRPM {
            combinedRPM = (dlRPM + ulRPM) / 2.0
        } else {
            combinedRPM = dlRPM ?? ulRPM
        }

        let interfaceName = sanitizedString(raw.interface_name)
        let testEndpoint = sanitizedString(raw.test_endpoint)
        let baseRTT = sanitizedPositive(raw.base_rtt)
        let dlFlows = raw.dl_flows.flatMap { $0 >= 0 ? $0 : nil }
        let ulFlows = raw.ul_flows.flatMap { $0 >= 0 ? $0 : nil }

        let result = NetworkQualityResult(
            id: id,
            measuredAt: measuredAt,
            downloadMbps: dlBps / 1_000_000.0,
            uploadMbps: ulBps / 1_000_000.0,
            responsivenessRPM: combinedRPM,
            downloadRPM: dlRPM,
            uploadRPM: ulRPM,
            baseRTTMs: baseRTT,
            interfaceName: interfaceName,
            testEndpoint: testEndpoint,
            downloadFlows: dlFlows,
            uploadFlows: ulFlows
        )
        return .success(result)
    }

    private static func sanitizedPositive(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }

    private static func sanitizedString(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Bounded local history store persisted as JSON in Vault KV.
public struct NetworkQualityHistoryStore: Codable, Equatable, Sendable {
    public static let vaultKey = "stats_network_quality_history_v1"
    public static let defaultMaxCount = 20

    public private(set) var entries: [NetworkQualityResult]
    public let maxCount: Int

    public init(entries: [NetworkQualityResult] = [], maxCount: Int = defaultMaxCount) {
        self.maxCount = max(1, maxCount)
        self.entries = Array(entries.prefix(self.maxCount))
    }

    public mutating func record(_ result: NetworkQualityResult) {
        entries.removeAll { $0.id == result.id }
        entries.insert(result, at: 0)
        if entries.count > maxCount {
            entries = Array(entries.prefix(maxCount))
        }
    }

    public mutating func delete(id: UUID) {
        entries.removeAll { $0.id == id }
    }

    public mutating func clear() {
        entries.removeAll()
    }

    public func encodeJSONString() -> String? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(entries) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func decodeCompatible(
        from raw: String,
        maxCount: Int = defaultMaxCount
    ) -> NetworkQualityHistoryStore {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            return NetworkQualityHistoryStore(entries: [], maxCount: maxCount)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([NetworkQualityResult].self, from: data) {
            return NetworkQualityHistoryStore(entries: decoded, maxCount: maxCount)
        }
        let fallbackDecoder = JSONDecoder()
        if let decoded = try? fallbackDecoder.decode([NetworkQualityResult].self, from: data) {
            return NetworkQualityHistoryStore(entries: decoded, maxCount: maxCount)
        }
        return NetworkQualityHistoryStore(entries: [], maxCount: maxCount)
    }
}

/// Executes `/usr/bin/networkQuality -c` directly via Process argument array (no shell).
/// Supports explicit cancellation and hard timeout. Only invoked on user action.
public final class NetworkQualityRunner: @unchecked Sendable {
    public static let defaultExecutablePath = "/usr/bin/networkQuality"
    public static let defaultArguments = ["-c"]
    public static let defaultTimeoutSeconds: TimeInterval = 90

    public let executablePath: String
    public let arguments: [String]
    public let timeoutSeconds: TimeInterval

    private let lock = NSLock()
    private var activeProcess: Process?
    private var activeTimeoutWork: DispatchWorkItem?
    private var activeFinish: ((Result<NetworkQualityResult, NetworkQualityError>) -> Void)?
    private var activeCancelled = false
    private var activeTimedOut = false
    private var activeRunID: UUID?

    public init(
        executablePath: String = NetworkQualityRunner.defaultExecutablePath,
        arguments: [String] = NetworkQualityRunner.defaultArguments,
        timeoutSeconds: TimeInterval = NetworkQualityRunner.defaultTimeoutSeconds
    ) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.timeoutSeconds = max(1, timeoutSeconds)
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeProcess != nil
    }

    public func makeProcess() -> Process {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = arguments
        return proc
    }

    public func run(
        completion: @escaping @Sendable (Result<NetworkQualityResult, NetworkQualityError>) -> Void
    ) {
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            completion(.failure(.unavailable))
            return
        }

        let runID = UUID()
        let proc = makeProcess()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        let bufferLock = NSLock()
        var stdoutData = Data()
        var stderrData = Data()

        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            bufferLock.lock()
            stdoutData.append(chunk)
            bufferLock.unlock()
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            bufferLock.lock()
            stderrData.append(chunk)
            bufferLock.unlock()
        }

        lock.lock()
        if activeProcess != nil {
            lock.unlock()
            completion(.failure(.launchFailed("already running")))
            return
        }
        activeRunID = runID
        activeProcess = proc
        activeCancelled = false
        activeTimedOut = false
        activeFinish = completion
        lock.unlock()

        let finishOnce: @Sendable (Result<NetworkQualityResult, NetworkQualityError>) -> Void = { [weak self] outcome in
            guard let self else { return }
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil

            self.lock.lock()
            guard self.activeRunID == runID else {
                self.lock.unlock()
                return
            }
            let callback = self.activeFinish
            self.activeTimeoutWork?.cancel()
            self.activeTimeoutWork = nil
            self.activeProcess = nil
            self.activeFinish = nil
            self.activeRunID = nil
            self.lock.unlock()

            callback?(outcome)
        }

        let timeoutWork = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard self.activeRunID == runID, let running = self.activeProcess else {
                self.lock.unlock()
                return
            }
            self.activeTimedOut = true
            self.lock.unlock()
            if running.isRunning {
                running.terminate()
            }
            finishOnce(.failure(.timeout(seconds: Int(self.timeoutSeconds.rounded()))))
        }

        lock.lock()
        if activeRunID == runID {
            activeTimeoutWork = timeoutWork
        }
        lock.unlock()

        proc.terminationHandler = { [weak self] terminated in
            guard let self else { return }
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil

            let tailOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            let tailErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            bufferLock.lock()
            stdoutData.append(tailOut)
            stderrData.append(tailErr)
            let outSnapshot = stdoutData
            let errSnapshot = stderrData
            bufferLock.unlock()

            self.lock.lock()
            let wasCancelled = self.activeCancelled
            let wasTimedOut = self.activeTimedOut
            self.lock.unlock()

            if wasCancelled {
                finishOnce(.failure(.cancelled))
                return
            }
            if wasTimedOut {
                finishOnce(.failure(.timeout(seconds: Int(self.timeoutSeconds.rounded()))))
                return
            }
            if terminated.terminationStatus != 0 {
                let errText = String(data: errSnapshot, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                finishOnce(.failure(.nonZeroExit(code: terminated.terminationStatus, detail: errText)))
                return
            }
            finishOnce(NetworkQualityParser.parse(data: outSnapshot))
        }

        do {
            try proc.run()
            DispatchQueue.global(qos: .utility).asyncAfter(
                deadline: .now() + timeoutSeconds,
                execute: timeoutWork
            )
        } catch {
            finishOnce(.failure(.launchFailed(error.localizedDescription)))
        }
    }

    public func cancel() {
        lock.lock()
        guard let proc = activeProcess else {
            lock.unlock()
            return
        }
        activeCancelled = true
        activeTimeoutWork?.cancel()
        activeTimeoutWork = nil
        let callback = activeFinish
        activeProcess = nil
        activeFinish = nil
        activeRunID = nil
        lock.unlock()

        if proc.isRunning {
            proc.terminate()
        }
        callback?(.failure(.cancelled))
    }
}
