import Foundation
#if canImport(AppKit)
import AppKit
#endif

public struct ActionRingExecutionOutcome: Sendable, Equatable {
    public let tool: ActionRingTool
    public let succeeded: Bool
    public let outputURLs: [URL]
    public let summary: String

    public init(tool: ActionRingTool, succeeded: Bool, outputURLs: [URL] = [], summary: String) {
        self.tool = tool
        self.succeeded = succeeded
        self.outputURLs = outputURLs
        self.summary = summary
    }
}

/// Executes file-scoped Action Ring tools using Modiv's existing on-device brokers.
public final class ActionRingExecutor: @unchecked Sendable {
    public static let shared = ActionRingExecutor()

    private let mediaBroker: MediaArchiveBroker
    private let pdfBroker: PDFStudioBroker
    private let shelfBroker: NotchShelfBroker

    public init(
        mediaBroker: MediaArchiveBroker = .shared,
        pdfBroker: PDFStudioBroker = .shared,
        shelfBroker: NotchShelfBroker = .shared
    ) {
        self.mediaBroker = mediaBroker
        self.pdfBroker = pdfBroker
        self.shelfBroker = shelfBroker
    }

    public func executeFileTool(
        _ tool: ActionRingTool,
        urls: [URL],
        destinationDirectory: URL? = nil
    ) -> ActionRingExecutionOutcome {
        guard !urls.isEmpty else {
            return ActionRingExecutionOutcome(tool: tool, succeeded: false, summary: "No input files")
        }

        switch tool {
        case .convertHEIC:
            return convertImages(urls: urls, tool: .convertHEIC, format: .heic, stripMetadata: true, suffix: "heic", destinationDirectory: destinationDirectory)
        case .convertJPG:
            return convertImages(urls: urls, tool: .convertJPG, format: .jpeg, stripMetadata: true, suffix: "jpg", destinationDirectory: destinationDirectory)
        case .stripEXIF:
            return stripEXIF(urls: urls, destinationDirectory: destinationDirectory)
        case .compressPDF:
            return compressPDFs(urls: urls, destinationDirectory: destinationDirectory)
        case .watermarkPDF:
            return watermarkPDFs(urls: urls, destinationDirectory: destinationDirectory)
        case .mergePDFs:
            return mergePDFs(urls: urls, destinationDirectory: destinationDirectory)
        case .pdfToPNG:
            return exportPDFToPNG(urls: urls, destinationDirectory: destinationDirectory)
        case .cleanZIP:
            return createCleanZIP(urls: urls, destinationDirectory: destinationDirectory)
        case .safeExtractZIP:
            return safeExtractZIPs(urls: urls, destinationDirectory: destinationDirectory)
        case .addToShelf:
            let added = shelfBroker.addFileURLs(urls)
            return ActionRingExecutionOutcome(
                tool: tool,
                succeeded: !added.isEmpty,
                outputURLs: urls,
                summary: "\(added.count) item(s) added to Shelf"
            )
        case .quickLook:
            #if canImport(AppKit)
            if let first = urls.first {
                NSWorkspace.shared.activateFileViewerSelecting([first])
            }
            #endif
            return ActionRingExecutionOutcome(tool: tool, succeeded: true, outputURLs: urls, summary: urls.first?.lastPathComponent ?? "")
        case .extractAudioM4A:
            return extractAudioSync(urls: urls, destinationDirectory: destinationDirectory)
        case .transcodeMP4:
            return transcodeMP4Sync(urls: urls, destinationDirectory: destinationDirectory)
        case .captureArea, .quickOCR, .purePaste, .openPane, .openDeck, .openPalette:
            return ActionRingExecutionOutcome(tool: tool, succeeded: false, summary: "UI-handled action")
        }
    }

    // MARK: - Private Broker Bridges

    private func outputDir(for inputURL: URL, override: URL?) -> URL {
        override ?? inputURL.deletingLastPathComponent()
    }

    private func uniqueOutputURL(baseName: String, ext: String, in directory: URL) -> URL {
        let fm = FileManager.default
        var candidate = directory.appendingPathComponent("\(baseName).\(ext)")
        var index = 1
        while fm.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(baseName)_\(index).\(ext)")
            index += 1
        }
        return candidate
    }

    private func convertImages(
        urls: [URL],
        tool: ActionRingTool,
        format: MediaImageFormat,
        stripMetadata: Bool,
        suffix: String,
        destinationDirectory: URL?
    ) -> ActionRingExecutionOutcome {
        var outputs: [URL] = []
        for url in urls {
            let dir = outputDir(for: url, override: destinationDirectory)
            let base = url.deletingPathExtension().lastPathComponent
            let outURL = uniqueOutputURL(baseName: "\(base)_\(suffix)", ext: suffix, in: dir)
            if let res = mediaBroker.convertImage(
                inputURL: url,
                outputURL: outURL,
                format: format,
                quality: 0.85,
                stripMetadata: stripMetadata
            ) {
                outputs.append(res.outputURL)
            }
        }
        let ok = !outputs.isEmpty
        return ActionRingExecutionOutcome(
            tool: tool,
            succeeded: ok,
            outputURLs: outputs,
            summary: ok ? "\(outputs.count) image(s) converted" : "Image conversion failed"
        )
    }

    private func stripEXIF(urls: [URL], destinationDirectory: URL?) -> ActionRingExecutionOutcome {
        var outputs: [URL] = []
        for url in urls {
            let dir = outputDir(for: url, override: destinationDirectory)
            let base = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension.lowercased()
            let format: MediaImageFormat = (ext == "png") ? .png : .jpeg
            let outExt = format == .png ? "png" : "jpg"
            let outURL = uniqueOutputURL(baseName: "\(base)_clean", ext: outExt, in: dir)
            if let res = mediaBroker.convertImage(
                inputURL: url,
                outputURL: outURL,
                format: format,
                quality: 0.92,
                stripMetadata: true
            ) {
                outputs.append(res.outputURL)
            }
        }
        let ok = !outputs.isEmpty
        return ActionRingExecutionOutcome(
            tool: .stripEXIF,
            succeeded: ok,
            outputURLs: outputs,
            summary: ok ? "\(outputs.count) image(s) cleaned" : "EXIF strip failed"
        )
    }

    private func compressPDFs(urls: [URL], destinationDirectory: URL?) -> ActionRingExecutionOutcome {
        var outputs: [URL] = []
        for url in urls {
            let dir = outputDir(for: url, override: destinationDirectory)
            let base = url.deletingPathExtension().lastPathComponent
            let outURL = uniqueOutputURL(baseName: "\(base)_compressed", ext: "pdf", in: dir)
            if let outcome = pdfBroker.compressPDF(inputURL: url, outputURL: outURL, preset: .ebook150) {
                outputs.append(outcome.outputURL)
            }
        }
        let ok = !outputs.isEmpty
        return ActionRingExecutionOutcome(
            tool: .compressPDF,
            succeeded: ok,
            outputURLs: outputs,
            summary: ok ? "\(outputs.count) PDF(s) compressed" : "PDF compression failed"
        )
    }

    private func watermarkPDFs(urls: [URL], destinationDirectory: URL?) -> ActionRingExecutionOutcome {
        var outputs: [URL] = []
        for url in urls {
            let dir = outputDir(for: url, override: destinationDirectory)
            let base = url.deletingPathExtension().lastPathComponent
            let outURL = uniqueOutputURL(baseName: "\(base)_marked", ext: "pdf", in: dir)
            if let outcome = pdfBroker.addWatermark(inputURL: url, outputURL: outURL, text: "CONFIDENTIAL", opacity: 0.20) {
                outputs.append(outcome.outputURL)
            }
        }
        let ok = !outputs.isEmpty
        return ActionRingExecutionOutcome(
            tool: .watermarkPDF,
            succeeded: ok,
            outputURLs: outputs,
            summary: ok ? "\(outputs.count) PDF(s) watermarked" : "PDF watermark failed"
        )
    }

    private func mergePDFs(urls: [URL], destinationDirectory: URL?) -> ActionRingExecutionOutcome {
        guard urls.count >= 2, let first = urls.first else {
            return ActionRingExecutionOutcome(tool: .mergePDFs, succeeded: false, summary: "Need at least 2 PDFs")
        }
        let dir = outputDir(for: first, override: destinationDirectory)
        let base = first.deletingPathExtension().lastPathComponent
        let outURL = uniqueOutputURL(baseName: "\(base)_merged", ext: "pdf", in: dir)
        if let outcome = pdfBroker.mergePDFs(urls: urls, outputURL: outURL) {
            return ActionRingExecutionOutcome(
                tool: .mergePDFs,
                succeeded: true,
                outputURLs: [outcome.outputURL],
                summary: "\(urls.count) PDFs merged"
            )
        }
        return ActionRingExecutionOutcome(tool: .mergePDFs, succeeded: false, summary: "PDF merge failed")
    }

    private func exportPDFToPNG(urls: [URL], destinationDirectory: URL?) -> ActionRingExecutionOutcome {
        var outputs: [URL] = []
        for url in urls {
            let dir = outputDir(for: url, override: destinationDirectory)
            let outDir = dir.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent)_pages", isDirectory: true)
            let exported = pdfBroker.exportPagesToPNG(inputURL: url, outputDirectory: outDir, dpi: 144)
            outputs.append(contentsOf: exported)
        }
        let ok = !outputs.isEmpty
        return ActionRingExecutionOutcome(
            tool: .pdfToPNG,
            succeeded: ok,
            outputURLs: outputs,
            summary: ok ? "\(outputs.count) PNG page(s) exported" : "PDF export failed"
        )
    }

    private func createCleanZIP(urls: [URL], destinationDirectory: URL?) -> ActionRingExecutionOutcome {
        guard let first = urls.first else {
            return ActionRingExecutionOutcome(tool: .cleanZIP, succeeded: false, summary: "No input")
        }
        let fm = FileManager.default
        let dir = outputDir(for: first, override: destinationDirectory)
        let baseName = urls.count == 1 ? first.deletingPathExtension().lastPathComponent : "Modiv_Archive"
        let outURL = uniqueOutputURL(baseName: baseName, ext: "zip", in: dir)

        var isDir: ObjCBool = false
        if urls.count == 1, fm.fileExists(atPath: first.path, isDirectory: &isDir), isDir.boolValue {
            let ok = mediaBroker.createCleanArchive(sourceDir: first, outputURL: outURL, format: .zipClean)
            return ActionRingExecutionOutcome(
                tool: .cleanZIP,
                succeeded: ok,
                outputURLs: ok ? [outURL] : [],
                summary: ok ? outURL.lastPathComponent : "Archive creation failed"
            )
        }

        // Stage multiple/single files into a temporary directory so Clean Archive strips .DS_Store / __MACOSX
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("modiv-ring-zip-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: stagingDir) }
            for url in urls {
                let dst = stagingDir.appendingPathComponent(url.lastPathComponent)
                try fm.copyItem(at: url, to: dst)
            }
            let ok = mediaBroker.createCleanArchive(sourceDir: stagingDir, outputURL: outURL, format: .zipClean)
            return ActionRingExecutionOutcome(
                tool: .cleanZIP,
                succeeded: ok,
                outputURLs: ok ? [outURL] : [],
                summary: ok ? outURL.lastPathComponent : "Archive creation failed"
            )
        } catch {
            return ActionRingExecutionOutcome(tool: .cleanZIP, succeeded: false, summary: error.localizedDescription)
        }
    }

    private func safeExtractZIPs(urls: [URL], destinationDirectory: URL?) -> ActionRingExecutionOutcome {
        var outputs: [URL] = []
        for url in urls {
            let dir = outputDir(for: url, override: destinationDirectory)
            let extractDir = dir.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent)_extracted", isDirectory: true)
            if mediaBroker.safeExtractZip(archiveURL: url, destinationDir: extractDir) {
                outputs.append(extractDir)
            }
        }
        let ok = !outputs.isEmpty
        return ActionRingExecutionOutcome(
            tool: .safeExtractZIP,
            succeeded: ok,
            outputURLs: outputs,
            summary: ok ? "\(outputs.count) archive(s) extracted" : "Extraction failed"
        )
    }

    private func extractAudioSync(urls: [URL], destinationDirectory: URL?) -> ActionRingExecutionOutcome {
        guard let first = urls.first else {
            return ActionRingExecutionOutcome(tool: .extractAudioM4A, succeeded: false, summary: "No input")
        }
        let dir = outputDir(for: first, override: destinationDirectory)
        let outURL = uniqueOutputURL(baseName: "\(first.deletingPathExtension().lastPathComponent)_audio", ext: "m4a", in: dir)
        let sema = DispatchSemaphore(value: 0)
        var ok = false
        mediaBroker.extractAudioM4A(inputURL: first, outputURL: outURL) { success, _ in
            ok = success
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 30)
        return ActionRingExecutionOutcome(
            tool: .extractAudioM4A,
            succeeded: ok,
            outputURLs: ok ? [outURL] : [],
            summary: ok ? outURL.lastPathComponent : "Audio extraction failed"
        )
    }

    private func transcodeMP4Sync(urls: [URL], destinationDirectory: URL?) -> ActionRingExecutionOutcome {
        guard let first = urls.first else {
            return ActionRingExecutionOutcome(tool: .transcodeMP4, succeeded: false, summary: "No input")
        }
        let dir = outputDir(for: first, override: destinationDirectory)
        let outURL = uniqueOutputURL(baseName: "\(first.deletingPathExtension().lastPathComponent)_converted", ext: "mp4", in: dir)
        let sema = DispatchSemaphore(value: 0)
        var ok = false
        mediaBroker.transcodeVideoMP4(inputURL: first, outputURL: outURL) { success, _ in
            ok = success
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 45)
        return ActionRingExecutionOutcome(
            tool: .transcodeMP4,
            succeeded: ok,
            outputURLs: ok ? [outURL] : [],
            summary: ok ? outURL.lastPathComponent : "MP4 transcode failed"
        )
    }
}
