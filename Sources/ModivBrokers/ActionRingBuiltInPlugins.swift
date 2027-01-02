import AppKit
import CoreGraphics
import Foundation
import PDFKit

// MARK: - PDF Ring Plugins

public struct PDFMergePlugin: ActionRingPlugin {
    public let id = "luma.pdf.merge"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.merge_pdf"
    public let fallbackTitle = "Merge PDFs"
    public let symbolName = "doc.on.doc"
    public let supportedKinds: Set<ActionRingFileKind> = [.pdf]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 10

    public init() {}

    public func matches(urls: [URL], dominantKind: ActionRingFileKind) -> Bool {
        dominantKind == .pdf && urls.filter { $0.pathExtension.lowercased() == "pdf" }.count >= 2
    }

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        let pdfURLs = context.urls.filter { $0.pathExtension.lowercased() == "pdf" }
        guard pdfURLs.count >= 2, let first = pdfURLs.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "Select 2+ PDF files")
        }
        progress(0.25, "Merging PDFs")
        let dir = ActionRingOutputNaming.outputDirectory(for: first, override: context.destinationDirectory)
        let outURL = ActionRingOutputNaming.uniqueOutputURL(baseName: "merged", ext: "pdf", in: dir)
        guard let outcome = PDFStudioBroker.shared.mergePDFs(urls: pdfURLs, outputURL: outURL) else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "PDF merge failed")
        }
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: true,
            outputURLs: [outcome.outputURL],
            summary: "Merged \(pdfURLs.count) PDFs",
            detail: "\(outcome.outputURL.lastPathComponent) (\(outcome.pageCount) pages)",
            undoRecord: ActionRingUndoRecord(
                pluginID: id,
                description: "Remove merged PDF",
                createdURLs: [outcome.outputURL]
            )
        )
    }
}

public struct PDFCompressPlugin: ActionRingPlugin {
    public let id = "luma.pdf.compress"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.compress_pdf"
    public let fallbackTitle = "Compress PDF"
    public let symbolName = "arrow.down.right.and.arrow.up.left"
    public let supportedKinds: Set<ActionRingFileKind> = [.pdf]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 20

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        let pdfURLs = context.urls.filter { $0.pathExtension.lowercased() == "pdf" }
        guard !pdfURLs.isEmpty else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No PDF files")
        }
        var outputs: [URL] = []
        var totalIn: Int64 = 0
        var totalOut: Int64 = 0
        var lastError: String?

        for (index, url) in pdfURLs.enumerated() {
            progress(Double(index) / Double(pdfURLs.count), url.lastPathComponent)
            let outURL = ActionRingOutputNaming.outputURL(
                for: url,
                suffix: "compressed",
                newExtension: "pdf",
                destinationDirectory: context.destinationDirectory
            )
            if let outcome = PDFStudioBroker.shared.compressPDF(
                inputURL: url,
                outputURL: outURL,
                preset: .ebook150
            ) {
                outputs.append(outcome.outputURL)
                totalIn += ActionRingOutputNaming.fileSizeBytes(at: url)
                totalOut += ActionRingOutputNaming.fileSizeBytes(at: outcome.outputURL)
            } else {
                lastError = "PDF compression failed"
            }
        }
        progress(1.0, nil)
        guard !outputs.isEmpty else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: lastError ?? "Compress failed")
        }
        let savings = ActionRingOutputNaming.savingsSummary(originalBytes: totalIn, outputBytes: totalOut)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: true,
            outputURLs: outputs,
            summary: "Compressed \(outputs.count) PDF",
            detail: savings ?? outputs.first?.lastPathComponent,
            undoRecord: ActionRingUndoRecord(
                pluginID: id,
                description: "Remove compressed PDF",
                createdURLs: outputs
            )
        )
    }
}

public struct PDFSplitPlugin: ActionRingPlugin {
    public let id = "luma.pdf.split"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.split_pdf"
    public let fallbackTitle = "Split PDF"
    public let symbolName = "scissors"
    public let supportedKinds: Set<ActionRingFileKind> = [.pdf]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 30

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let url = context.urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No PDF file")
        }
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "Cannot open PDF")
        }
        let parentDir = ActionRingOutputNaming.outputDirectory(for: url, override: context.destinationDirectory)
        let stem = url.deletingPathExtension().lastPathComponent
        let splitDir = ActionRingOutputNaming.uniqueDirectoryURL(baseName: "\(stem)_split", in: parentDir)
        do {
            try FileManager.default.createDirectory(at: splitDir, withIntermediateDirectories: true)
            var outputs: [URL] = []
            for pageIndex in 1...doc.pageCount {
                progress(Double(pageIndex - 1) / Double(doc.pageCount), "Page \(pageIndex)/\(doc.pageCount)")
                let outURL = splitDir.appendingPathComponent("\(stem)_p\(pageIndex).pdf")
                if let outcome = PDFStudioBroker.shared.extractPages(
                    from: url,
                    rangeExpression: "\(pageIndex)",
                    rotateDegrees: 0,
                    outputURL: outURL
                ) {
                    outputs.append(outcome.outputURL)
                }
            }
            progress(1.0, nil)
            return ActionRingPluginResult(
                pluginID: id,
                succeeded: !outputs.isEmpty,
                outputURLs: outputs,
                summary: "Split into \(outputs.count) PDFs",
                detail: splitDir.lastPathComponent,
                undoRecord: ActionRingUndoRecord(
                    pluginID: id,
                    description: "Remove split PDF folder",
                    createdURLs: [splitDir]
                )
            )
        } catch {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: error.localizedDescription)
        }
    }
}

public struct PDFPagesToPNGPlugin: ActionRingPlugin {
    public let id = "luma.pdf.pages_to_png"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.pdf_to_png"
    public let fallbackTitle = "Pages to PNG"
    public let symbolName = "photo.stack"
    public let supportedKinds: Set<ActionRingFileKind> = [.pdf]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 40

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let url = context.urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No PDF file")
        }
        progress(0.2, url.lastPathComponent)
        let parentDir = ActionRingOutputNaming.outputDirectory(for: url, override: context.destinationDirectory)
        let stem = url.deletingPathExtension().lastPathComponent
        let pngDir = ActionRingOutputNaming.uniqueDirectoryURL(baseName: "\(stem)_pages", in: parentDir)
        let outputs = PDFStudioBroker.shared.exportPagesToPNG(inputURL: url, outputDirectory: pngDir, dpi: 150)
        progress(1.0, nil)
        guard !outputs.isEmpty else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "PDF PNG export failed")
        }
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: true,
            outputURLs: outputs,
            summary: "Exported \(outputs.count) PNGs",
            detail: pngDir.lastPathComponent,
            undoRecord: ActionRingUndoRecord(
                pluginID: id,
                description: "Remove exported PNG folder",
                createdURLs: [pngDir]
            )
        )
    }
}

public struct PDFCopyTextPlugin: ActionRingPlugin {
    public let id = "luma.pdf.copy_text"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.pdf_copy_text"
    public let fallbackTitle = "Copy Text"
    public let symbolName = "doc.on.clipboard"
    public let supportedKinds: Set<ActionRingFileKind> = [.pdf]
    public let requiresFiles = true
    public let supportsUndo = false
    public let defaultPriority = 50

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let url = context.urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No PDF file")
        }
        progress(0.3, url.lastPathComponent)
        var text = PDFStudioBroker.shared.extractAllText(inputURL: url)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = PDFStudioBroker.shared.extractTextWithVisionOCR(inputURL: url, maxPages: 10).text
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: true,
            outputURLs: [url],
            summary: "Copied PDF text",
            detail: "\(text.count) chars copied",
            canRevealInFinder: false
        )
    }
}

public struct PDFOCRSearchablePlugin: ActionRingPlugin {
    public let id = "luma.pdf.ocr_searchable"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.pdf_ocr"
    public let fallbackTitle = "PDF OCR"
    public let symbolName = "text.viewfinder"
    public let supportedKinds: Set<ActionRingFileKind> = [.pdf]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 60

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let url = context.urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No PDF file")
        }
        progress(0.25, "Running OCR")
        do {
            let ocrResult = PDFStudioBroker.shared.extractTextWithVisionOCR(inputURL: url, maxPages: 20)
            let ocrText = ocrResult.text
            let outURL = ActionRingOutputNaming.outputURL(
                for: url,
                suffix: "ocr",
                newExtension: "txt",
                destinationDirectory: context.destinationDirectory
            )
            let payload = ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "(No recognized text)"
                : ocrText
            try payload.write(to: outURL, atomically: true, encoding: .utf8)
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(payload, forType: .string)
            progress(1.0, nil)
            return ActionRingPluginResult(
                pluginID: id,
                succeeded: true,
                outputURLs: [outURL],
                summary: "PDF OCR complete",
                detail: outURL.lastPathComponent,
                undoRecord: ActionRingUndoRecord(
                    pluginID: id,
                    description: "Remove OCR text file",
                    createdURLs: [outURL]
                )
            )
        } catch {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: error.localizedDescription)
        }
    }
}

public struct PDFRotatePagesPlugin: ActionRingPlugin {
    public let id = "luma.pdf.rotate_pages"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.pdf_rotate"
    public let fallbackTitle = "Rotate Pages"
    public let symbolName = "rotate.right"
    public let supportedKinds: Set<ActionRingFileKind> = [.pdf]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 70

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let url = context.urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No PDF file")
        }
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "Cannot open PDF")
        }
        progress(0.3, url.lastPathComponent)
        let outURL = ActionRingOutputNaming.outputURL(
            for: url,
            suffix: "rotated",
            newExtension: "pdf",
            destinationDirectory: context.destinationDirectory
        )
        guard let outcome = PDFStudioBroker.shared.extractPages(
            from: url,
            rangeExpression: "1-\(doc.pageCount)",
            rotateDegrees: 90,
            outputURL: outURL
        ) else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "PDF rotation failed")
        }
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: true,
            outputURLs: [outcome.outputURL],
            summary: "Rotated \(outcome.pageCount) pages 90°",
            detail: outcome.outputURL.lastPathComponent,
            undoRecord: ActionRingUndoRecord(
                pluginID: id,
                description: "Remove rotated PDF",
                createdURLs: [outcome.outputURL]
            )
        )
    }
}

public struct PDFWatermarkPlugin: ActionRingPlugin {
    public let id = "modiv.pdf.watermark"
    public let origin: ActionRingPluginOrigin = .modivAdded
    public let titleKey = "ring.tool.watermark_pdf"
    public let fallbackTitle = "Watermark PDF"
    public let symbolName = "drop.halffull"
    public let supportedKinds: Set<ActionRingFileKind> = [.pdf]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 80

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let url = context.urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No PDF file")
        }
        progress(0.3, url.lastPathComponent)
        let outURL = ActionRingOutputNaming.outputURL(
            for: url,
            suffix: "watermarked",
            newExtension: "pdf",
            destinationDirectory: context.destinationDirectory
        )
        guard let outcome = PDFStudioBroker.shared.addWatermark(
            inputURL: url,
            outputURL: outURL,
            text: "CONFIDENTIAL",
            opacity: 0.25
        ) else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "PDF watermark failed")
        }
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: true,
            outputURLs: [outcome.outputURL],
            summary: "Watermarked PDF",
            detail: outcome.outputURL.lastPathComponent,
            undoRecord: ActionRingUndoRecord(
                pluginID: id,
                description: "Remove watermarked PDF",
                createdURLs: [outcome.outputURL]
            )
        )
    }
}

// MARK: - Files, Archive, Folder & App Ring Plugins

public struct FileCopyPathPlugin: ActionRingPlugin {
    public let id = "luma.file.copy_path"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.copy_path"
    public let fallbackTitle = "Copy Path"
    public let symbolName = "link"
    public let supportedKinds: Set<ActionRingFileKind> = [.generic, .archive, .folder, .app]
    public let requiresFiles = true
    public let supportsUndo = false
    public let defaultPriority = 10

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard !context.urls.isEmpty else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No files")
        }
        let joined = context.urls.map(\.path).joined(separator: "\n")
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(joined, forType: .string)
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: true,
            outputURLs: context.urls,
            summary: "Copied \(context.urls.count) path(s)",
            detail: context.urls.first?.lastPathComponent,
            canRevealInFinder: false
        )
    }
}

public struct FileDuplicatePlugin: ActionRingPlugin {
    public let id = "luma.file.duplicate"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.duplicate"
    public let fallbackTitle = "Duplicate"
    public let symbolName = "plus.square.on.square"
    public let supportedKinds: Set<ActionRingFileKind> = [.generic, .archive]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 20

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard !context.urls.isEmpty else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No files")
        }
        var outputs: [URL] = []
        let fm = FileManager.default
        for (index, url) in context.urls.enumerated() {
            progress(Double(index) / Double(context.urls.count), url.lastPathComponent)
            let outURL = ActionRingOutputNaming.outputURL(
                for: url,
                suffix: "copy",
                destinationDirectory: context.destinationDirectory
            )
            do {
                try fm.copyItem(at: url, to: outURL)
                outputs.append(outURL)
            } catch {
                continue
            }
        }
        progress(1.0, nil)
        guard !outputs.isEmpty else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "Duplicate failed")
        }
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: true,
            outputURLs: outputs,
            summary: "Duplicated \(outputs.count) item(s)",
            detail: outputs.first?.lastPathComponent,
            undoRecord: ActionRingUndoRecord(
                pluginID: id,
                description: "Remove duplicate",
                createdURLs: outputs
            )
        )
    }
}

public struct FileCleanZIPPlugin: ActionRingPlugin {
    public let id = "luma.file.zip"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.clean_zip"
    public let fallbackTitle = "ZIP"
    public let symbolName = "archivebox"
    public let supportedKinds: Set<ActionRingFileKind> = [.generic, .folder]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 30

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No files")
        }
        progress(0.25, "Creating ZIP")
        let fm = FileManager.default
        let dir = ActionRingOutputNaming.outputDirectory(for: first, override: context.destinationDirectory)
        let base = context.urls.count == 1 ? first.deletingPathExtension().lastPathComponent : "archive"
        let outURL = ActionRingOutputNaming.uniqueOutputURL(baseName: "\(base)_clean", ext: "zip", in: dir)

        var isDir: ObjCBool = false
        let ok: Bool
        if context.urls.count == 1, fm.fileExists(atPath: first.path, isDirectory: &isDir), isDir.boolValue {
            ok = MediaArchiveBroker.shared.createCleanArchive(sourceDir: first, outputURL: outURL, format: .zipClean)
        } else {
            let stagingDir = fm.temporaryDirectory.appendingPathComponent("modiv-ring-zip-\(UUID().uuidString)", isDirectory: true)
            do {
                try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: stagingDir) }
                for url in context.urls {
                    try fm.copyItem(at: url, to: stagingDir.appendingPathComponent(url.lastPathComponent))
                }
                ok = MediaArchiveBroker.shared.createCleanArchive(sourceDir: stagingDir, outputURL: outURL, format: .zipClean)
            } catch {
                return ActionRingPluginResult(pluginID: id, succeeded: false, summary: error.localizedDescription)
            }
        }
        progress(1.0, nil)
        guard ok else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "Clean ZIP failed")
        }
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: true,
            outputURLs: [outURL],
            summary: "Created Clean ZIP",
            detail: outURL.lastPathComponent,
            undoRecord: ActionRingUndoRecord(
                pluginID: id,
                description: "Remove ZIP archive",
                createdURLs: [outURL]
            )
        )
    }
}

public struct ArchiveSafeExtractPlugin: ActionRingPlugin {
    public let id = "modiv.archive.safe_extract"
    public let origin: ActionRingPluginOrigin = .modivAdded
    public let titleKey = "ring.tool.safe_extract"
    public let fallbackTitle = "Safe Extract"
    public let symbolName = "archivebox.fill"
    public let supportedKinds: Set<ActionRingFileKind> = [.archive]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 15

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No archive")
        }
        progress(0.25, first.lastPathComponent)
        let dir = ActionRingOutputNaming.outputDirectory(for: first, override: context.destinationDirectory)
        let outDir = ActionRingOutputNaming.uniqueDirectoryURL(
            baseName: first.deletingPathExtension().lastPathComponent + "_extracted",
            in: dir
        )
        let ok = MediaArchiveBroker.shared.safeExtractZip(archiveURL: first, destinationDir: outDir)
        progress(1.0, nil)
        guard ok else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "Safe extract failed")
        }
        let count = (try? FileManager.default.contentsOfDirectory(atPath: outDir.path).count) ?? 0
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: true,
            outputURLs: [outDir],
            summary: "Extracted \(count) item(s)",
            detail: outDir.lastPathComponent,
            undoRecord: ActionRingUndoRecord(
                pluginID: id,
                description: "Remove extracted folder",
                createdURLs: [outDir]
            )
        )
    }
}

public struct FileFloatShelfPlugin: ActionRingPlugin {
    public let id = "luma.file.float_shelf"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.add_shelf"
    public let fallbackTitle = "Float to Shelf"
    public let symbolName = "tray.and.arrow.down"
    public let supportedKinds: Set<ActionRingFileKind> = [.generic, .archive, .folder]
    public let requiresFiles = true
    public let supportsUndo = false
    public let defaultPriority = 40

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard !context.urls.isEmpty else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No files")
        }
        _ = NotchShelfBroker.shared.addFileURLs(context.urls)
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: true,
            outputURLs: context.urls,
            summary: "Added \(context.urls.count) to Shelf",
            detail: context.urls.first?.lastPathComponent,
            canRevealInFinder: false
        )
    }
}

public struct FileConvertToPDFPlugin: ActionRingPlugin {
    public let id = "luma.file.convert_pdf"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.convert_pdf"
    public let fallbackTitle = "Convert to PDF"
    public let symbolName = "doc.richtext"
    public let supportedKinds: Set<ActionRingFileKind> = [.generic]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 50

    private static let supportedTextExtensions: Set<String> = [
        "txt", "md", "markdown", "rtf", "html", "htm", "json", "csv", "log", "swift", "py", "js", "ts", "yaml", "yml", "xml"
    ]

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let url = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No file")
        }
        progress(0.25, url.lastPathComponent)
        let ext = url.pathExtension.lowercased()
        let outURL = ActionRingOutputNaming.outputURL(
            for: url,
            suffix: nil,
            newExtension: "pdf",
            destinationDirectory: context.destinationDirectory
        )
        let text: String
        if Self.supportedTextExtensions.contains(ext),
           let content = try? String(contentsOf: url, encoding: .utf8) {
            text = content
        } else if let data = try? Data(contentsOf: url),
                  let decoded = String(data: data, encoding: .utf8) {
            text = decoded
        } else {
            return ActionRingPluginResult(
                pluginID: id,
                succeeded: false,
                summary: "Unsupported file for local PDF conversion"
            )
        }

        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(url: outURL as CFURL) else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "Cannot create PDF output")
        }
        var mediaBox = pageRect
        guard let pdfContext = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "Cannot initialize PDF context")
        }

        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black
        ]
        let attrString = NSAttributedString(string: text.isEmpty ? url.lastPathComponent : text, attributes: attrs)
        let framesetter = CTFramesetterCreateWithAttributedString(attrString)
        let contentRect = pageRect.insetBy(dx: 48, dy: 48)
        var currentIndex = 0
        let totalLength = attrString.length

        while currentIndex < totalLength {
            pdfContext.beginPDFPage(nil)
            let path = CGPath(rect: contentRect, transform: nil)
            let frame = CTFramesetterCreateFrame(
                framesetter,
                CFRange(location: currentIndex, length: 0),
                path,
                nil
            )
            CTFrameDraw(frame, pdfContext)
            pdfContext.endPDFPage()
            let visible = CTFrameGetVisibleStringRange(frame)
            if visible.length <= 0 { break }
            currentIndex += visible.length
        }
        pdfContext.closePDF()

        progress(1.0, nil)
        guard FileManager.default.fileExists(atPath: outURL.path) else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "PDF write failed")
        }
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: true,
            outputURLs: [outURL],
            summary: "Converted to PDF",
            detail: outURL.lastPathComponent,
            undoRecord: ActionRingUndoRecord(
                pluginID: id,
                description: "Remove generated PDF",
                createdURLs: [outURL]
            )
        )
    }
}

public struct FileInfoPlugin: ActionRingPlugin {
    public let id = "luma.file.file_info"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.file_info"
    public let fallbackTitle = "File Info"
    public let symbolName = "info.circle"
    public let supportedKinds: Set<ActionRingFileKind> = [.generic, .archive, .folder, .app]
    public let requiresFiles = true
    public let supportsUndo = false
    public let defaultPriority = 60

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No file")
        }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        let exists = fm.fileExists(atPath: first.path, isDirectory: &isDir)
        guard exists else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "File not found")
        }
        let detail: String
        if isDir.boolValue {
            let count = (try? fm.contentsOfDirectory(atPath: first.path).count) ?? 0
            detail = "\(first.lastPathComponent) · \(count) items"
        } else {
            let bytes = ActionRingOutputNaming.fileSizeBytes(at: first)
            let formatted = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            let ext = first.pathExtension.isEmpty ? "file" : first.pathExtension.uppercased()
            detail = "\(first.lastPathComponent) · \(ext) · \(formatted)"
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(detail, forType: .string)
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: true,
            outputURLs: [first],
            summary: "File Info",
            detail: detail,
            canRevealInFinder: true
        )
    }
}

public struct FileRevealFinderPlugin: ActionRingPlugin {
    public let id = "modiv.file.reveal_finder"
    public let origin: ActionRingPluginOrigin = .modivAdded
    public let titleKey = "ring.tool.quick_look"
    public let fallbackTitle = "Show in Finder"
    public let symbolName = "folder"
    public let supportedKinds: Set<ActionRingFileKind> = [.generic, .archive, .app]
    public let requiresFiles = true
    public let supportsUndo = false
    public let defaultPriority = 70

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard !context.urls.isEmpty else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No files")
        }
        if context.revealInFinder {
            NSWorkspace.shared.activateFileViewerSelecting(context.urls)
        }
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: true,
            outputURLs: context.urls,
            summary: "Revealed in Finder",
            detail: context.urls.first?.lastPathComponent,
            canRevealInFinder: false
        )
    }
}

// MARK: - App Ring Plugin

public struct AppUninstallPlugin: ActionRingPlugin {
    public let id = "luma.app.uninstall"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.uninstall_app"
    public let fallbackTitle = "Uninstall App"
    public let symbolName = "trash"
    public let supportedKinds: Set<ActionRingFileKind> = [.app]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 5

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let appURL = context.urls.first(where: { $0.pathExtension.lowercased() == "app" }) else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No .app bundle")
        }
        progress(0.25, appURL.lastPathComponent)
        let broker = CleanerAuditBroker.shared
        let appName = appURL.deletingPathExtension().lastPathComponent
        let bundleID = Bundle(url: appURL)?.bundleIdentifier ?? ""
        if !bundleID.isEmpty {
            let artifacts = broker.inspectApp(bundleID: bundleID, appName: appName, appPath: appURL.path)
            let paths = Array(Set([appURL.path] + artifacts.map(\.path)))
            let preview = broker.buildUninstallPreview(bundleID: bundleID, paths: paths)

            if !preview.willTrashItems.isEmpty {
                let report = broker.executeUninstall(plan: preview, bundleID: bundleID)
                progress(1.0, nil)
                if !report.trashed.isEmpty {
                    let saved = ByteCountFormatter.string(fromByteCount: Int64(report.reclaimedBytes), countStyle: .file)
                    return ActionRingPluginResult(
                        pluginID: id,
                        succeeded: true,
                        outputURLs: [appURL],
                        summary: "Uninstalled \(appName)",
                        detail: "\(report.trashed.count) item(s) · \(saved)",
                        undoRecord: ActionRingUndoRecord(
                            pluginID: id,
                            description: "Restore \(appName)",
                            cleanerBatchID: report.batchID
                        ),
                        canRevealInFinder: false
                    )
                }
            }
        }

        // Safe fallback for .app bundles outside /Applications (e.g., Desktop, Downloads, temp verification)
        do {
            var trashedURL: NSURL?
            try FileManager.default.trashItem(at: appURL, resultingItemURL: &trashedURL)
            progress(1.0, nil)
            var movedPairs: [ActionRingUndoMovePair] = []
            if let resulting = trashedURL as URL? {
                movedPairs.append(ActionRingUndoMovePair(from: appURL, to: resulting))
            }
            return ActionRingPluginResult(
                pluginID: id,
                succeeded: true,
                outputURLs: [appURL],
                summary: "Moved \(appURL.lastPathComponent) to Trash",
                detail: "Undo available",
                undoRecord: ActionRingUndoRecord(
                    pluginID: id,
                    description: "Restore \(appURL.lastPathComponent)",
                    movedPairs: movedPairs
                ),
                canRevealInFinder: false
            )
        } catch {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: error.localizedDescription)
        }
    }
}

// MARK: - Folder Ring Plugin

public struct FolderOrganizePlugin: ActionRingPlugin {
    public let id = "luma.folder.organize"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.organize_folder"
    public let fallbackTitle = "Organize Folder"
    public let symbolName = "folder.badge.gearshape"
    public let supportedKinds: Set<ActionRingFileKind> = [.folder]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 5

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let folderURL = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No folder")
        }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: folderURL.path, isDirectory: &isDir), isDir.boolValue else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "Not a folder")
        }
        let items: [URL]
        do {
            items = try fm.contentsOfDirectory(
                at: folderURL,
                includingPropertiesForKeys: [.isDirectoryKey, .isHiddenKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: error.localizedDescription)
        }

        let files = items.filter { item in
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey])
            return values?.isDirectory != true
        }
        guard !files.isEmpty else {
            return ActionRingPluginResult(
                pluginID: id,
                succeeded: true,
                outputURLs: [folderURL],
                summary: "Folder already organized",
                detail: "0 loose files"
            )
        }

        var movedPairs: [ActionRingUndoMovePair] = []
        var createdDirs: [URL] = []
        var createdSet: Set<String> = []

        for (index, fileURL) in files.enumerated() {
            progress(Double(index) / Double(files.count), fileURL.lastPathComponent)
            let bucket = Self.categoryName(for: fileURL)
            let targetDir = folderURL.appendingPathComponent(bucket, isDirectory: true)
            if !fm.fileExists(atPath: targetDir.path) {
                try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
                if createdSet.insert(targetDir.path).inserted {
                    createdDirs.append(targetDir)
                }
            }
            let stem = fileURL.deletingPathExtension().lastPathComponent
            let ext = fileURL.pathExtension
            let destURL = ActionRingOutputNaming.uniqueOutputURL(baseName: stem, ext: ext, in: targetDir)
            if (try? fm.moveItem(at: fileURL, to: destURL)) != nil {
                movedPairs.append(ActionRingUndoMovePair(from: fileURL, to: destURL))
            }
        }
        progress(1.0, nil)

        return ActionRingPluginResult(
            pluginID: id,
            succeeded: !movedPairs.isEmpty,
            outputURLs: [folderURL],
            summary: "Organized \(movedPairs.count) file(s)",
            detail: "\(createdDirs.count) group folder(s)",
            undoRecord: ActionRingUndoRecord(
                pluginID: id,
                description: "Restore folder layout",
                movedPairs: movedPairs,
                createdDirectories: createdDirs
            )
        )
    }

    private static func categoryName(for url: URL) -> String {
        switch ActionRingLogic.classify(url) {
        case .image: return "Images"
        case .pdf: return "Documents"
        case .video: return "Videos"
        case .audio: return "Audio"
        case .archive: return "Archives"
        case .generic, .folder, .app, .none:
            let ext = url.pathExtension.lowercased()
            if ["txt", "md", "doc", "docx", "rtf", "pages", "xls", "xlsx", "csv", "ppt", "pptx"].contains(ext) {
                return "Documents"
            }
            return "Other"
        }
    }
}

// MARK: - Starter Ring Plugin (No-File Shortcut Ring)

public struct StarterActionPlugin: ActionRingPlugin {
    public let id: String
    public let origin: ActionRingPluginOrigin
    public let titleKey: String
    public let fallbackTitle: String
    public let symbolName: String
    public let supportedKinds: Set<ActionRingFileKind> = [.none]
    public let requiresFiles = false
    public let supportsUndo = false
    public let defaultPriority: Int

    public init(
        id: String,
        origin: ActionRingPluginOrigin,
        titleKey: String,
        fallbackTitle: String,
        symbolName: String,
        priority: Int
    ) {
        self.id = id
        self.origin = origin
        self.titleKey = titleKey
        self.fallbackTitle = fallbackTitle
        self.symbolName = symbolName
        self.defaultPriority = priority
    }

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        progress(0.5, fallbackTitle)
        if let handler = context.uiActionHandler {
            let result = handler(id, context.urls)
            progress(1.0, nil)
            return result
        }
        // Headless fallback for system-level starter toggles
        switch id {
        case "luma.starter.keep_awake":
            let r = NativeBrokerHub.shared.system.toggle(key: "keep_awake")
            let ok = (r["ok"] as? Bool) ?? true
            let active = (r["keep_awake"] as? Bool) ?? false
            progress(1.0, nil)
            return ActionRingPluginResult(pluginID: id, succeeded: ok, summary: active ? "Keep Awake On" : "Keep Awake Off", canRevealInFinder: false)
        case "luma.starter.dark_mode":
            let r = NativeBrokerHub.shared.system.toggle(key: "dark_mode")
            let ok = (r["ok"] as? Bool) ?? true
            let active = (r["dark_mode"] as? Bool) ?? false
            progress(1.0, nil)
            return ActionRingPluginResult(pluginID: id, succeeded: ok, summary: active ? "Dark Mode On" : "Light Mode On", canRevealInFinder: false)
        case "luma.starter.mute":
            let muted = AudioBroker.shared.toggleMute()
            progress(1.0, nil)
            return ActionRingPluginResult(
                pluginID: id,
                succeeded: true,
                summary: muted ? "Muted" : "Unmuted",
                canRevealInFinder: false
            )
        default:
            progress(1.0, nil)
            return ActionRingPluginResult(
                pluginID: id,
                succeeded: true,
                summary: fallbackTitle,
                canRevealInFinder: false
            )
        }
    }
}

// MARK: - Built-in Registration

public enum ActionRingBuiltInPlugins {
    public static func registerAll(into registry: ActionRingPluginRegistry) {
        // Photos Ring (8 Luma-equivalent plugins)
        registry.register(ImageConvertFormatPlugin(
            id: "luma.photo.convert_jpg",
            titleKey: "ring.tool.convert_jpg",
            fallbackTitle: "Convert JPG",
            symbolName: "photo",
            format: .jpeg,
            fileExtension: "jpg",
            suffix: "converted",
            priority: 10
        ))
        registry.register(ImageConvertFormatPlugin(
            id: "luma.photo.convert_heic",
            titleKey: "ring.tool.convert_heic",
            fallbackTitle: "Convert HEIC",
            symbolName: "photo.badge.arrow.down",
            format: .heic,
            fileExtension: "heic",
            suffix: "converted",
            priority: 15
        ))
        registry.register(ImageCompressPlugin())
        registry.register(ImageRemoveBackgroundPlugin())
        registry.register(ImageHalfSizePlugin())
        registry.register(ImageRotateRightPlugin())
        registry.register(ImageStripMetadataPlugin())
        registry.register(ImageShareSafelyPlugin())

        // PDF Ring (7 Luma-equivalent + 1 Modiv-added)
        registry.register(PDFMergePlugin())
        registry.register(PDFCompressPlugin())
        registry.register(PDFSplitPlugin())
        registry.register(PDFPagesToPNGPlugin())
        registry.register(PDFCopyTextPlugin())
        registry.register(PDFOCRSearchablePlugin())
        registry.register(PDFRotatePagesPlugin())
        registry.register(PDFWatermarkPlugin())

        // Video Ring (8 Luma-equivalent plugins)
        registry.register(VideoConvertMP4Plugin())
        registry.register(VideoToGIFPlugin())
        registry.register(VideoExtractAudioPlugin())
        registry.register(VideoRemoveSoundPlugin())
        registry.register(VideoSaveFramePlugin())
        registry.register(VideoTrimPlugin())
        registry.register(VideoSpeed2xPlugin())
        registry.register(VideoCompressPlugin())

        // Audio Ring (6 Luma-equivalent plugins)
        registry.register(AudioConvertM4APlugin())
        registry.register(AudioConvertWAVPlugin())
        registry.register(AudioTrimPlugin())
        registry.register(AudioSpeedPlugin())
        registry.register(AudioCompressPlugin())
        registry.register(AudioSplitPlugin())

        // Files, Archive, Folder & App Rings
        registry.register(FileCopyPathPlugin())
        registry.register(FileDuplicatePlugin())
        registry.register(FileCleanZIPPlugin())
        registry.register(ArchiveSafeExtractPlugin())
        registry.register(FileFloatShelfPlugin())
        registry.register(FileConvertToPDFPlugin())
        registry.register(FileInfoPlugin())
        registry.register(FileRevealFinderPlugin())
        registry.register(AppUninstallPlugin())
        registry.register(FolderOrganizePlugin())

        // Starter Ring (6 Luma-equivalent + 5 Modiv-added)
        registry.register(StarterActionPlugin(
            id: "luma.starter.screenshot",
            origin: .lumaEquivalent,
            titleKey: "ring.tool.capture_area",
            fallbackTitle: "Screenshot",
            symbolName: "viewfinder",
            priority: 10
        ))
        registry.register(StarterActionPlugin(
            id: "luma.starter.clipboard",
            origin: .lumaEquivalent,
            titleKey: "ring.tool.clipboard",
            fallbackTitle: "Clipboard",
            symbolName: "doc.on.clipboard",
            priority: 20
        ))
        registry.register(StarterActionPlugin(
            id: "luma.starter.keep_awake",
            origin: .lumaEquivalent,
            titleKey: "ring.tool.keep_awake",
            fallbackTitle: "Keep Awake",
            symbolName: "bolt.fill",
            priority: 30
        ))
        registry.register(StarterActionPlugin(
            id: "luma.starter.dark_mode",
            origin: .lumaEquivalent,
            titleKey: "ring.tool.dark_mode",
            fallbackTitle: "Dark Mode",
            symbolName: "circle.lefthalf.filled",
            priority: 40
        ))
        registry.register(StarterActionPlugin(
            id: "luma.starter.mute",
            origin: .lumaEquivalent,
            titleKey: "ring.tool.mute",
            fallbackTitle: "Mute",
            symbolName: "speaker.slash.fill",
            priority: 50
        ))
        registry.register(StarterActionPlugin(
            id: "luma.starter.pick_color",
            origin: .lumaEquivalent,
            titleKey: "ring.tool.pick_color",
            fallbackTitle: "Pick Color",
            symbolName: "eyedropper",
            priority: 60
        ))
        registry.register(StarterActionPlugin(
            id: "modiv.starter.quick_ocr",
            origin: .modivAdded,
            titleKey: "ring.tool.quick_ocr",
            fallbackTitle: "Screen OCR",
            symbolName: "text.viewfinder",
            priority: 70
        ))
        registry.register(StarterActionPlugin(
            id: "modiv.starter.open_palette",
            origin: .modivAdded,
            titleKey: "ring.tool.open_palette",
            fallbackTitle: "Command Palette",
            symbolName: "command",
            priority: 80
        ))
        registry.register(StarterActionPlugin(
            id: "modiv.starter.pure_paste",
            origin: .modivAdded,
            titleKey: "ring.tool.pure_paste",
            fallbackTitle: "Pure Paste",
            symbolName: "doc.plaintext",
            priority: 90
        ))
        registry.register(StarterActionPlugin(
            id: "modiv.starter.open_pane",
            origin: .modivAdded,
            titleKey: "ring.tool.open_pane",
            fallbackTitle: "Open Pane",
            symbolName: "square.grid.2x2",
            priority: 100
        ))
        registry.register(StarterActionPlugin(
            id: "modiv.starter.open_deck",
            origin: .modivAdded,
            titleKey: "ring.tool.open_deck",
            fallbackTitle: "Open Deck",
            symbolName: "rectangle.stack",
            priority: 110
        ))
    }
}
