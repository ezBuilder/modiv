import Foundation
import UniformTypeIdentifiers

public enum MediaQueueItemKind: String, Codable, Sendable, Equatable {
    case image
    case video
    case audio
    case unsupported

    public static func detect(for url: URL) -> MediaQueueItemKind {
        let ext = url.pathExtension.lowercased()
        if let utType = UTType(filenameExtension: ext) {
            if utType.conforms(to: .image) { return .image }
            if utType.conforms(to: .movie) || utType.conforms(to: .video) { return .video }
            if utType.conforms(to: .audio) { return .audio }
        }
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp"]
        let videoExts: Set<String> = ["mp4", "mov", "m4v", "avi", "mkv", "mts", "m2ts", "3gp"]
        let audioExts: Set<String> = ["m4a", "mp3", "wav", "aiff", "aif", "aac", "flac", "caf"]
        if imageExts.contains(ext) { return .image }
        if videoExts.contains(ext) { return .video }
        if audioExts.contains(ext) { return .audio }
        return .unsupported
    }
}

public enum MediaQueueItemStatus: Sendable, Equatable {
    case pending
    case running
    case succeeded
    case failed(MediaArchiveError)
    case cancelled
}

public struct MediaQueueJobConfig: Sendable, Equatable {
    public var imageFormat: MediaImageFormat
    public var imageQuality: Double
    public var imageMaxDimension: Int?
    public var stripMetadata: Bool
    public var videoOptions: VideoExportOptions
    public var extractAudioOnlyForVideo: Bool
    public var outputDirectoryOverride: URL?

    public init(
        imageFormat: MediaImageFormat = .jpeg,
        imageQuality: Double = 0.85,
        imageMaxDimension: Int? = nil,
        stripMetadata: Bool = true,
        videoOptions: VideoExportOptions = VideoExportOptions(),
        extractAudioOnlyForVideo: Bool = false,
        outputDirectoryOverride: URL? = nil
    ) {
        self.imageFormat = imageFormat
        self.imageQuality = imageQuality
        self.imageMaxDimension = imageMaxDimension
        self.stripMetadata = stripMetadata
        self.videoOptions = videoOptions
        self.extractAudioOnlyForVideo = extractAudioOnlyForVideo
        self.outputDirectoryOverride = outputDirectoryOverride
    }
}

public struct MediaQueueItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let inputURL: URL
    public let kind: MediaQueueItemKind
    public var status: MediaQueueItemStatus
    public var progress: Double
    public var outputURL: URL?
    public var outputBytes: Int64
    public var warnings: [MediaArchiveWarning]

    public var fileName: String { inputURL.lastPathComponent }

    public init(
        id: UUID = UUID(),
        inputURL: URL,
        kind: MediaQueueItemKind? = nil,
        status: MediaQueueItemStatus = .pending,
        progress: Double = 0,
        outputURL: URL? = nil,
        outputBytes: Int64 = 0,
        warnings: [MediaArchiveWarning] = []
    ) {
        self.id = id
        self.inputURL = inputURL.standardizedFileURL
        self.kind = kind ?? MediaQueueItemKind.detect(for: inputURL)
        self.status = status
        self.progress = progress
        self.outputURL = outputURL
        self.outputBytes = outputBytes
        self.warnings = warnings
    }
}

public struct MediaQueueSummary: Sendable, Equatable {
    public let total: Int
    public let succeeded: Int
    public let failed: Int
    public let cancelled: Int

    public init(total: Int, succeeded: Int, failed: Int, cancelled: Int) {
        self.total = total
        self.succeeded = succeeded
        self.failed = failed
        self.cancelled = cancelled
    }
}

/// 화면 없이도 백그라운드에서 안전하게 동작하는 미디어 변환 대기열 엔진.
/// 동영상/오디오는 한 번에 하나씩 순차 처리하며, 하나가 실패해도 나머지를 계속 실행한다.
public final class MediaConversionQueue: @unchecked Sendable {
    public static let shared = MediaConversionQueue()

    private let broker: MediaArchiveBroker
    private let stateLock = NSLock()
    private let workQueue = DispatchQueue(label: "com.modiv.mediaconv.queue", qos: .userInitiated)

    private var _items: [MediaQueueItem] = []
    private var _isRunning: Bool = false
    private var _cancelAllRequested: Bool = false
    private var _cancelledItemIDs: Set<UUID> = []
    private var _activeToken: MediaExportCancellationToken?
    private var _activeItemID: UUID?
    private var _onStateChange: (@Sendable ([MediaQueueItem], Bool) -> Void)?

    public init(broker: MediaArchiveBroker = .shared) {
        self.broker = broker
    }

    public var items: [MediaQueueItem] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _items
    }

    public var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isRunning
    }

    public func setStateObserver(_ observer: (@Sendable ([MediaQueueItem], Bool) -> Void)?) {
        stateLock.lock()
        _onStateChange = observer
        let snap = _items
        let running = _isRunning
        stateLock.unlock()
        observer?(snap, running)
    }

    @discardableResult
    public func enqueue(urls: [URL]) -> [MediaQueueItem] {
        var added: [MediaQueueItem] = []
        stateLock.lock()
        for url in urls {
            let std = url.standardizedFileURL
            let item = MediaQueueItem(inputURL: std)
            _items.append(item)
            added.append(item)
        }
        let snap = _items
        let running = _isRunning
        let observer = _onStateChange
        stateLock.unlock()
        observer?(snap, running)
        return added
    }

    public func removeItem(id: UUID) {
        var tokenToCancel: MediaExportCancellationToken?
        stateLock.lock()
        if _activeItemID == id {
            _cancelledItemIDs.insert(id)
            tokenToCancel = _activeToken
        }
        _items.removeAll { $0.id == id }
        let snap = _items
        let running = _isRunning
        let observer = _onStateChange
        stateLock.unlock()
        tokenToCancel?.cancel()
        observer?(snap, running)
    }

    public func clearCompleted() {
        stateLock.lock()
        _items.removeAll { item in
            switch item.status {
            case .succeeded, .cancelled:
                return true
            case .pending, .running, .failed:
                return false
            }
        }
        let snap = _items
        let running = _isRunning
        let observer = _onStateChange
        stateLock.unlock()
        observer?(snap, running)
    }

    public func clearAll() {
        cancelAll()
        stateLock.lock()
        _items.removeAll()
        let snap = _items
        let running = _isRunning
        let observer = _onStateChange
        stateLock.unlock()
        observer?(snap, running)
    }

    public func cancelItem(id: UUID) {
        var tokenToCancel: MediaExportCancellationToken?
        stateLock.lock()
        _cancelledItemIDs.insert(id)
        if _activeItemID == id {
            tokenToCancel = _activeToken
        }
        if let idx = _items.firstIndex(where: { $0.id == id }),
           case .pending = _items[idx].status {
            _items[idx].status = .cancelled
            _items[idx].progress = 0
        }
        let snap = _items
        let running = _isRunning
        let observer = _onStateChange
        stateLock.unlock()
        tokenToCancel?.cancel()
        observer?(snap, running)
    }

    public func cancelAll() {
        var tokenToCancel: MediaExportCancellationToken?
        stateLock.lock()
        _cancelAllRequested = true
        tokenToCancel = _activeToken
        for idx in _items.indices {
            if case .pending = _items[idx].status {
                _items[idx].status = .cancelled
                _items[idx].progress = 0
            }
        }
        let snap = _items
        let running = _isRunning
        let observer = _onStateChange
        stateLock.unlock()
        tokenToCancel?.cancel()
        observer?(snap, running)
    }

    /// 실패한 항목만 대기 상태(.pending)로 되돌려 재실행 준비를 한다.
    @discardableResult
    public func resetFailedToPending() -> Int {
        stateLock.lock()
        var count = 0
        for idx in _items.indices {
            if case .failed = _items[idx].status {
                _items[idx].status = .pending
                _items[idx].progress = 0
                _items[idx].outputURL = nil
                _items[idx].outputBytes = 0
                _items[idx].warnings = []
                _cancelledItemIDs.remove(_items[idx].id)
                count += 1
            }
        }
        let snap = _items
        let running = _isRunning
        let observer = _onStateChange
        stateLock.unlock()
        observer?(snap, running)
        return count
    }

    public func retryFailed(
        config: MediaQueueJobConfig,
        completion: (@Sendable (MediaQueueSummary) -> Void)? = nil
    ) {
        let count = resetFailedToPending()
        if count == 0 {
            completion?(currentSummary())
            return
        }
        start(config: config, completion: completion)
    }

    public func currentSummary() -> MediaQueueSummary {
        stateLock.lock()
        defer { stateLock.unlock() }
        var succeeded = 0
        var failed = 0
        var cancelled = 0
        for item in _items {
            switch item.status {
            case .succeeded: succeeded += 1
            case .failed: failed += 1
            case .cancelled: cancelled += 1
            case .pending, .running: break
            }
        }
        return MediaQueueSummary(total: _items.count, succeeded: succeeded, failed: failed, cancelled: cancelled)
    }

    public func start(
        config: MediaQueueJobConfig,
        completion: (@Sendable (MediaQueueSummary) -> Void)? = nil
    ) {
        stateLock.lock()
        if _isRunning {
            stateLock.unlock()
            return
        }
        _isRunning = true
        _cancelAllRequested = false
        let snap = _items
        let observer = _onStateChange
        stateLock.unlock()
        observer?(snap, true)

        workQueue.async { [weak self] in
            guard let self else { return }
            self.runLoop(config: config)
            let summary = self.finishRun()
            completion?(summary)
        }
    }

    private func finishRun() -> MediaQueueSummary {
        stateLock.lock()
        _isRunning = false
        _activeToken = nil
        _activeItemID = nil
        _cancelAllRequested = false
        var succeeded = 0
        var failed = 0
        var cancelled = 0
        for item in _items {
            switch item.status {
            case .succeeded: succeeded += 1
            case .failed: failed += 1
            case .cancelled: cancelled += 1
            case .pending, .running: break
            }
        }
        let summary = MediaQueueSummary(total: _items.count, succeeded: succeeded, failed: failed, cancelled: cancelled)
        let snap = _items
        let observer = _onStateChange
        stateLock.unlock()
        observer?(snap, false)
        return summary
    }

    private func runLoop(config: MediaQueueJobConfig) {
        while true {
            guard let next = nextPendingItem() else { break }

            if isCancelled(itemID: next.id) {
                updateItem(id: next.id) { item in
                    item.status = .cancelled
                    item.progress = 0
                }
                continue
            }

            updateItem(id: next.id) { item in
                item.status = .running
                item.progress = 0.05
            }

            processItem(next, config: config)
        }
    }

    private func nextPendingItem() -> MediaQueueItem? {
        stateLock.lock()
        defer { stateLock.unlock() }
        if _cancelAllRequested {
            for idx in _items.indices where _items[idx].status == .pending {
                _items[idx].status = .cancelled
                _items[idx].progress = 0
            }
            return nil
        }
        return _items.first { $0.status == .pending }
    }

    private func isCancelled(itemID: UUID) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _cancelAllRequested || _cancelledItemIDs.contains(itemID)
    }

    private func processItem(_ item: MediaQueueItem, config: MediaQueueJobConfig) {
        let baseDir = config.outputDirectoryOverride ?? item.inputURL.deletingLastPathComponent()
        let stem = item.inputURL.deletingPathExtension().lastPathComponent

        switch item.kind {
        case .unsupported:
            updateItem(id: item.id) { it in
                it.status = .failed(.unsupportedFormat(item.inputURL.pathExtension.lowercased()))
                it.progress = 0
            }

        case .image:
            let requestedOut = baseDir.appendingPathComponent("\(stem)_conv.\(config.imageFormat.fileExtension)")
            let result = broker.convertImageDetailed(
                inputURL: item.inputURL,
                outputURL: requestedOut,
                format: config.imageFormat,
                quality: config.imageQuality,
                maxDimension: config.imageMaxDimension,
                stripMetadata: config.stripMetadata
            )
            if isCancelled(itemID: item.id) {
                updateItem(id: item.id) { it in
                    it.status = .cancelled
                    it.progress = 0
                }
                return
            }
            switch result {
            case .success(let conv):
                updateItem(id: item.id) { it in
                    it.status = .succeeded
                    it.progress = 1.0
                    it.outputURL = conv.outputURL
                    it.outputBytes = conv.outputBytes
                    it.warnings = conv.warnings
                }
            case .failure(let err):
                updateItem(id: item.id) { it in
                    it.status = .failed(err)
                    it.progress = 0
                }
            }

        case .video:
            let extractAudio = config.extractAudioOnlyForVideo
            let requestedOut = extractAudio
                ? baseDir.appendingPathComponent("\(stem)_audio.m4a")
                : baseDir.appendingPathComponent("\(stem)_modiv.mp4")

            let sem = DispatchSemaphore(value: 0)
            var exportResult: Result<MediaExportResult, MediaArchiveError> = .failure(.cancelled)

            let token: MediaExportCancellationToken
            if extractAudio {
                token = broker.extractAudioM4ADetailed(
                    inputURL: item.inputURL,
                    outputURL: requestedOut,
                    options: config.videoOptions,
                    progress: { [weak self] p in
                        self?.updateItem(id: item.id) { it in
                            if it.status == .running {
                                it.progress = max(0.05, min(0.99, p))
                            }
                        }
                    },
                    completion: { res in
                        exportResult = res
                        sem.signal()
                    }
                )
            } else {
                token = broker.transcodeVideoMP4Detailed(
                    inputURL: item.inputURL,
                    outputURL: requestedOut,
                    options: config.videoOptions,
                    progress: { [weak self] p in
                        self?.updateItem(id: item.id) { it in
                            if it.status == .running {
                                it.progress = max(0.05, min(0.99, p))
                            }
                        }
                    },
                    completion: { res in
                        exportResult = res
                        sem.signal()
                    }
                )
            }

            setActive(token: token, itemID: item.id)
            sem.wait()
            setActive(token: nil, itemID: nil)

            applyExportResult(exportResult, itemID: item.id)

        case .audio:
            // 원본이 이미 .m4a여도 겹치지 않는 이름(_audio.m4a)으로 안전하게 추출
            let requestedOut = baseDir.appendingPathComponent("\(stem)_audio.m4a")
            let sem = DispatchSemaphore(value: 0)
            var exportResult: Result<MediaExportResult, MediaArchiveError> = .failure(.cancelled)

            let token = broker.extractAudioM4ADetailed(
                inputURL: item.inputURL,
                outputURL: requestedOut,
                options: config.videoOptions,
                progress: { [weak self] p in
                    self?.updateItem(id: item.id) { it in
                        if it.status == .running {
                            it.progress = max(0.05, min(0.99, p))
                        }
                    }
                },
                completion: { res in
                    exportResult = res
                    sem.signal()
                }
            )

            setActive(token: token, itemID: item.id)
            sem.wait()
            setActive(token: nil, itemID: nil)

            applyExportResult(exportResult, itemID: item.id)
        }
    }

    private func setActive(token: MediaExportCancellationToken?, itemID: UUID?) {
        stateLock.lock()
        _activeToken = token
        _activeItemID = itemID
        let shouldCancel = (token != nil) && (_cancelAllRequested || (itemID.map { _cancelledItemIDs.contains($0) } ?? false))
        stateLock.unlock()
        if shouldCancel {
            token?.cancel()
        }
    }

    private func applyExportResult(_ result: Result<MediaExportResult, MediaArchiveError>, itemID: UUID) {
        switch result {
        case .success(let res):
            updateItem(id: itemID) { it in
                it.status = .succeeded
                it.progress = 1.0
                it.outputURL = res.outputURL
                it.outputBytes = res.outputBytes
                it.warnings = res.warnings
            }
        case .failure(.cancelled):
            updateItem(id: itemID) { it in
                it.status = .cancelled
                it.progress = 0
            }
        case .failure(let err):
            updateItem(id: itemID) { it in
                it.status = .failed(err)
                it.progress = 0
            }
        }
    }

    private func updateItem(id: UUID, mutate: (inout MediaQueueItem) -> Void) {
        stateLock.lock()
        if let idx = _items.firstIndex(where: { $0.id == id }) {
            mutate(&_items[idx])
        }
        let snap = _items
        let running = _isRunning
        let observer = _onStateChange
        stateLock.unlock()
        observer?(snap, running)
    }
}
