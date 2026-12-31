import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Shelf Round 9 Core Types

/// 드래그 아웃 시 원본을 복사할지 이동할지 명확히 구분하는 전송 모드.
public enum ShelfDragTransferMode: String, Codable, Sendable, CaseIterable {
    case copy
    case move

    public var dragOperation: NSDragOperation {
        switch self {
        case .copy: return .copy
        case .move: return .move
        }
    }
}

/// 선반 항목의 원본 파일 디스크 존재 상태.
public enum ShelfItemAvailability: String, Codable, Sendable, Equatable {
    case available
    case missing
}

/// 즉시 포맷 변환 대상 이미지 형식 (ImageIO 네이티브 지원).
public enum ShelfImageFormat: String, Codable, Sendable, CaseIterable {
    case png
    case jpeg
    case tiff
    case heic

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .tiff: return "tiff"
        case .heic: return "heic"
        }
    }

    public var utTypeIdentifier: CFString {
        switch self {
        case .png: return UTType.png.identifier as CFString
        case .jpeg: return UTType.jpeg.identifier as CFString
        case .tiff: return UTType.tiff.identifier as CFString
        case .heic: return UTType.heic.identifier as CFString
        }
    }

    public var displayLabel: String {
        rawValue.uppercased()
    }
}

/// 드래그 아웃 페이로드 (단일 항목 또는 전체 항목, 누락 원본 제외).
public struct ShelfDragOutPayload: Sendable, Equatable {
    public let mode: ShelfDragTransferMode
    public let fileURLs: [URL]
    public let webURLs: [URL]
    public let texts: [String]
    public let skippedMissingCount: Int

    public var isEmpty: Bool {
        fileURLs.isEmpty && webURLs.isEmpty && texts.isEmpty
    }

    public init(
        mode: ShelfDragTransferMode,
        fileURLs: [URL],
        webURLs: [URL] = [],
        texts: [String] = [],
        skippedMissingCount: Int = 0
    ) {
        self.mode = mode
        self.fileURLs = fileURLs
        self.webURLs = webURLs
        self.texts = texts
        self.skippedMissingCount = skippedMissingCount
    }
}

/// 즉시 동작(리사이즈·포맷 변환·ZIP 압축) 취소 토큰.
public final class ShelfActionCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private weak var activeProcess: Process?

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func registerProcess(_ process: Process?) {
        lock.lock()
        activeProcess = process
        let shouldTerminate = cancelled
        lock.unlock()
        if shouldTerminate, let process, process.isRunning {
            process.terminate()
        }
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let proc = activeProcess
        lock.unlock()
        if let proc, proc.isRunning {
            proc.terminate()
        }
    }
}

/// 즉시 동작 실행 결과.
public enum ShelfInstantActionResult: Sendable, Equatable {
    case completed(createdURLs: [URL], skippedPaths: [String])
    case cancelled(createdURLs: [URL])
    case failed(String)

    public var createdURLs: [URL] {
        switch self {
        case .completed(let urls, _): return urls
        case .cancelled(let urls): return urls
        case .failed: return []
        }
    }
}

// MARK: - Collision-Safe Output Naming

public enum ShelfFileCollisionHelper {
    /// 대상 디렉터리에 기존 파일이 있으면 `name (2).ext`, `name (3).ext` 식으로 번호를 붙여
    /// 절대 기존 파일이나 원본을 덮어쓰지 않는 고유 경로를 반환한다.
    public static func uniqueOutputURL(
        in directory: URL,
        baseName: String,
        fileExtension: String,
        fileManager: FileManager = .default
    ) -> URL {
        let safeBase = sanitizeFilenameComponent(baseName).isEmpty ? "Modiv-Output" : sanitizeFilenameComponent(baseName)
        let ext = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let firstName = ext.isEmpty ? safeBase : "\(safeBase).\(ext)"
        var candidate = directory.appendingPathComponent(firstName)
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            let numbered = ext.isEmpty ? "\(safeBase) (\(counter))" : "\(safeBase) (\(counter)).\(ext)"
            candidate = directory.appendingPathComponent(numbered)
            counter += 1
        }
        return candidate
    }

    public static func sanitizeFilenameComponent(_ raw: String) -> String {
        let stripped = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped
    }
}

// MARK: - Explicit Copy vs Move Transfer Executor

public enum ShelfTransferExecutor {
    /// 드래그 전송 모드(`.copy` vs `.move`)에 따라 파일을 목적지 디렉터리로 안전하게 전송한다.
    /// 어떤 모드에서도 목적지의 기존 파일을 덮어쓰지 않고 번호를 붙여 새 경로를 선택한다.
    public static func transfer(
        urls: [URL],
        to destinationDirectory: URL,
        mode: ShelfDragTransferMode,
        token: ShelfActionCancellationToken? = nil,
        fileManager: FileManager = .default
    ) -> ShelfInstantActionResult {
        var created: [URL] = []
        var skipped: [String] = []

        do {
            try fileManager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        } catch {
            return .failed(error.localizedDescription)
        }

        for url in urls {
            if token?.isCancelled == true {
                return .cancelled(createdURLs: created)
            }
            let standardized = url.standardizedFileURL
            guard fileManager.fileExists(atPath: standardized.path) else {
                skipped.append(standardized.path)
                continue
            }
            let ext = standardized.pathExtension
            let base = ext.isEmpty ? standardized.lastPathComponent : standardized.deletingPathExtension().lastPathComponent
            let destURL = ShelfFileCollisionHelper.uniqueOutputURL(
                in: destinationDirectory,
                baseName: base,
                fileExtension: ext,
                fileManager: fileManager
            )
            do {
                switch mode {
                case .copy:
                    try fileManager.copyItem(at: standardized, to: destURL)
                case .move:
                    try fileManager.moveItem(at: standardized, to: destURL)
                }
                created.append(destURL)
            } catch {
                skipped.append(standardized.path)
            }
        }

        return .completed(createdURLs: created, skippedPaths: skipped)
    }
}

// MARK: - Instant Drop Actions (Image Resize, Format Convert, Cancellable ZIP)

public enum ShelfInstantActionEngine {
    /// 이미지 파일들을 지정한 최대 변 길이(`maxDimension`)로 비율을 유지해 리사이즈한다.
    /// 항상 번호 회피를 적용한 새 파일을 생성하며 원본을 수정·덮어쓰지 않는다.
    public static func resizeImages(
        urls: [URL],
        maxDimension: Int,
        outputDirectory: URL? = nil,
        token: ShelfActionCancellationToken? = nil,
        fileManager: FileManager = .default
    ) -> ShelfInstantActionResult {
        let clampedMax = max(32, min(8192, maxDimension))
        var created: [URL] = []
        var skipped: [String] = []

        for url in urls {
            if token?.isCancelled == true {
                return .cancelled(createdURLs: created)
            }
            let standardized = url.standardizedFileURL
            guard fileManager.fileExists(atPath: standardized.path),
                  let source = CGImageSourceCreateWithURL(standardized as CFURL, nil) else {
                skipped.append(standardized.path)
                continue
            }

            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: clampedMax
            ]
            guard let resized = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                skipped.append(standardized.path)
                continue
            }

            if token?.isCancelled == true {
                return .cancelled(createdURLs: created)
            }

            let targetDir = outputDirectory ?? standardized.deletingLastPathComponent()
            try? fileManager.createDirectory(at: targetDir, withIntermediateDirectories: true)

            let sourceUTType = CGImageSourceGetType(source) ?? (UTType.png.identifier as CFString)
            let ext = standardized.pathExtension.isEmpty ? "png" : standardized.pathExtension.lowercased()
            let base = "\(standardized.deletingPathExtension().lastPathComponent)-\(clampedMax)px"
            let outURL = ShelfFileCollisionHelper.uniqueOutputURL(
                in: targetDir,
                baseName: base,
                fileExtension: ext,
                fileManager: fileManager
            )

            guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, sourceUTType, 1, nil) else {
                skipped.append(standardized.path)
                continue
            }
            CGImageDestinationAddImage(dest, resized, nil)
            if CGImageDestinationFinalize(dest) {
                created.append(outURL)
            } else {
                try? fileManager.removeItem(at: outURL)
                skipped.append(standardized.path)
            }
        }

        if created.isEmpty && !skipped.isEmpty {
            return .failed("No images could be resized.")
        }
        return .completed(createdURLs: created, skippedPaths: skipped)
    }

    /// 이미지 파일들을 지정한 포맷(`PNG / JPEG / TIFF / HEIC`)으로 변환한다.
    /// 항상 새 파일을 생성하며 원본을 덮어쓰지 않는다.
    public static func convertImages(
        urls: [URL],
        targetFormat: ShelfImageFormat,
        jpegQuality: Double = 0.88,
        outputDirectory: URL? = nil,
        token: ShelfActionCancellationToken? = nil,
        fileManager: FileManager = .default
    ) -> ShelfInstantActionResult {
        var created: [URL] = []
        var skipped: [String] = []

        for url in urls {
            if token?.isCancelled == true {
                return .cancelled(createdURLs: created)
            }
            let standardized = url.standardizedFileURL
            guard fileManager.fileExists(atPath: standardized.path),
                  let source = CGImageSourceCreateWithURL(standardized as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                skipped.append(standardized.path)
                continue
            }

            if token?.isCancelled == true {
                return .cancelled(createdURLs: created)
            }

            let targetDir = outputDirectory ?? standardized.deletingLastPathComponent()
            try? fileManager.createDirectory(at: targetDir, withIntermediateDirectories: true)

            let base = standardized.deletingPathExtension().lastPathComponent
            let outURL = ShelfFileCollisionHelper.uniqueOutputURL(
                in: targetDir,
                baseName: base,
                fileExtension: targetFormat.fileExtension,
                fileManager: fileManager
            )

            guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, targetFormat.utTypeIdentifier, 1, nil) else {
                skipped.append(standardized.path)
                continue
            }
            let props: [CFString: Any]? = (targetFormat == .jpeg || targetFormat == .heic)
                ? [kCGImageDestinationLossyCompressionQuality: max(0.1, min(1.0, jpegQuality))]
                : nil
            CGImageDestinationAddImage(dest, cgImage, props as CFDictionary?)
            if CGImageDestinationFinalize(dest) {
                created.append(outURL)
            } else {
                try? fileManager.removeItem(at: outURL)
                skipped.append(standardized.path)
            }
        }

        if created.isEmpty && !skipped.isEmpty {
            return .failed("No images could be converted.")
        }
        return .completed(createdURLs: created, skippedPaths: skipped)
    }

    /// `/usr/bin/ditto`로 취소 가능한 ZIP 아카이브를 새 파일로 생성한다.
    public static func archiveToZIP(
        urls: [URL],
        outputDirectory: URL? = nil,
        token: ShelfActionCancellationToken? = nil,
        fileManager: FileManager = .default
    ) -> ShelfInstantActionResult {
        if token?.isCancelled == true {
            return .cancelled(createdURLs: [])
        }
        let existing = urls.map(\.standardizedFileURL).filter { fileManager.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else {
            return .failed(NotchShelfError.noFilesToArchive.localizedDescription)
        }

        let targetDir = outputDirectory ?? existing[0].deletingLastPathComponent()
        try? fileManager.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let baseName = existing.count == 1
            ? existing[0].deletingPathExtension().lastPathComponent
            : "Modiv-Shelf-\(formatter.string(from: Date()))"
        let zipURL = ShelfFileCollisionHelper.uniqueOutputURL(
            in: targetDir,
            baseName: baseName,
            fileExtension: "zip",
            fileManager: fileManager
        )

        let stagingDir: URL?
        let sourceToZip: URL
        if existing.count == 1 {
            stagingDir = nil
            sourceToZip = existing[0]
        } else {
            let tmp = fileManager.temporaryDirectory.appendingPathComponent("modiv-shelf-zip-\(UUID().uuidString)", isDirectory: true)
            do {
                try fileManager.createDirectory(at: tmp, withIntermediateDirectories: true)
                for src in existing {
                    if token?.isCancelled == true {
                        try? fileManager.removeItem(at: tmp)
                        return .cancelled(createdURLs: [])
                    }
                    let ext = src.pathExtension
                    let base = ext.isEmpty ? src.lastPathComponent : src.deletingPathExtension().lastPathComponent
                    let dst = ShelfFileCollisionHelper.uniqueOutputURL(
                        in: tmp,
                        baseName: base,
                        fileExtension: ext,
                        fileManager: fileManager
                    )
                    do {
                        try fileManager.linkItem(at: src, to: dst)
                    } catch {
                        try fileManager.copyItem(at: src, to: dst)
                    }
                }
                stagingDir = tmp
                sourceToZip = tmp
            } catch {
                try? fileManager.removeItem(at: tmp)
                return .failed(error.localizedDescription)
            }
        }
        defer {
            if let stagingDir {
                try? fileManager.removeItem(at: stagingDir)
            }
        }

        if token?.isCancelled == true {
            return .cancelled(createdURLs: [])
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        var args = ["-c", "-k", "--sequesterRsrc"]
        if existing.count == 1 {
            args.append("--keepParent")
        }
        args.append(contentsOf: [sourceToZip.path, zipURL.path])
        proc.arguments = args
        let errPipe = Pipe()
        proc.standardError = errPipe

        token?.registerProcess(proc)
        defer { token?.registerProcess(nil) }

        do {
            try proc.run()
            proc.waitUntilExit()
            if token?.isCancelled == true {
                try? fileManager.removeItem(at: zipURL)
                return .cancelled(createdURLs: [])
            }
            if proc.terminationStatus == 0 && fileManager.fileExists(atPath: zipURL.path) {
                return .completed(createdURLs: [zipURL], skippedPaths: [])
            }
            try? fileManager.removeItem(at: zipURL)
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "exit \(proc.terminationStatus)"
            return .failed(errText.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            try? fileManager.removeItem(at: zipURL)
            return .failed(error.localizedDescription)
        }
    }
}

// MARK: - Keyboard Navigation State Machine (Pure Testable)

public enum ShelfKeyboardAction: Equatable, Sendable {
    case moveUp
    case moveDown
    case selectFirst
    case selectLast
    case previewSelected
    case removeSelected
    case clearSelection
}

public enum ShelfKeyboardNavigator {
    public static func nextSelection(
        current: UUID?,
        items: [NotchShelfItem],
        direction: ShelfKeyboardAction
    ) -> UUID? {
        guard !items.isEmpty else { return nil }
        switch direction {
        case .selectFirst:
            return items.first?.id
        case .selectLast:
            return items.last?.id
        case .clearSelection:
            return nil
        case .moveDown:
            guard let current, let idx = items.firstIndex(where: { $0.id == current }) else {
                return items.first?.id
            }
            let nextIdx = min(items.count - 1, idx + 1)
            return items[nextIdx].id
        case .moveUp:
            guard let current, let idx = items.firstIndex(where: { $0.id == current }) else {
                return items.last?.id
            }
            let prevIdx = max(0, idx - 1)
            return items[prevIdx].id
        case .previewSelected, .removeSelected:
            return current ?? items.first?.id
        }
    }

    public static func selectionAfterRemoving(
        removedID: UUID,
        from previousItems: [NotchShelfItem]
    ) -> UUID? {
        guard let idx = previousItems.firstIndex(where: { $0.id == removedID }) else { return nil }
        let remaining = previousItems.filter { $0.id != removedID }
        guard !remaining.isEmpty else { return nil }
        let clamped = min(idx, remaining.count - 1)
        return remaining[clamped].id
    }
}
