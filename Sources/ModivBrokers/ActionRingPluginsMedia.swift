import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

// MARK: - Photos Ring Plugins (.image)

public struct ImageConvertFormatPlugin: ActionRingPlugin {
    public let id: String
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey: String
    public let fallbackTitle: String
    public let symbolName: String
    public let supportedKinds: Set<ActionRingFileKind> = [.image]
    public let requiresFiles: Bool = true
    public let supportsUndo: Bool = true
    public let defaultPriority: Int

    private let format: MediaImageFormat
    private let fileExtension: String
    private let suffix: String

    public init(
        id: String,
        titleKey: String,
        fallbackTitle: String,
        symbolName: String,
        format: MediaImageFormat,
        fileExtension: String,
        suffix: String,
        priority: Int
    ) {
        self.id = id
        self.titleKey = titleKey
        self.fallbackTitle = fallbackTitle
        self.symbolName = symbolName
        self.format = format
        self.fileExtension = fileExtension
        self.suffix = suffix
        self.defaultPriority = priority
    }

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard !context.urls.isEmpty else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input files", canRevealInFinder: false)
        }
        var outputs: [URL] = []
        let total = Double(context.urls.count)
        for (idx, url) in context.urls.enumerated() {
            progress(Double(idx) / total, url.lastPathComponent)
            let outURL = ActionRingOutputNaming.outputURL(
                for: url,
                suffix: suffix,
                newExtension: fileExtension,
                destinationDirectory: context.destinationDirectory
            )
            if let res = MediaArchiveBroker.shared.convertImage(
                inputURL: url,
                outputURL: outURL,
                format: format,
                quality: 0.88,
                stripMetadata: false
            ) {
                outputs.append(res.outputURL)
            }
        }
        progress(1.0, nil)
        let ok = !outputs.isEmpty
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: outputs,
            summary: ok ? "\(outputs.count) image(s) converted" : "Image conversion failed",
            detail: outputs.first?.lastPathComponent,
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: outputs) : nil
        )
    }
}

public struct ImageCompressPlugin: ActionRingPlugin {
    public let id = "luma.photo.compress"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.compress_image"
    public let fallbackTitle = "Compress"
    public let symbolName = "arrow.down.right.and.arrow.up.left"
    public let supportedKinds: Set<ActionRingFileKind> = [.image]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 30

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard !context.urls.isEmpty else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input files", canRevealInFinder: false)
        }
        var outputs: [URL] = []
        var totalOrig: Int64 = 0
        var totalOut: Int64 = 0
        for (idx, url) in context.urls.enumerated() {
            progress(Double(idx) / Double(context.urls.count), url.lastPathComponent)
            guard let data = try? Data(contentsOf: url) else { continue }
            totalOrig += Int64(data.count)
            let ext = url.pathExtension.lowercased()
            let targetFmt: MediaFormat = (ext == "png") ? .png : .jpeg
            let outExt = targetFmt == .png ? "png" : "jpg"
            let outURL = ActionRingOutputNaming.outputURL(
                for: url,
                suffix: "compressed",
                newExtension: outExt,
                destinationDirectory: context.destinationDirectory
            )
            if let res = MediaOptimizerBroker.shared.optimizeImageData(
                data,
                targetFormat: targetFmt,
                preset: .balanced,
                stripMetadata: true,
                sourceName: url.lastPathComponent,
                outputPath: outURL.path,
                origin: "action_ring"
            ) {
                try? res.data.write(to: outURL, options: .atomic)
                if FileManager.default.fileExists(atPath: outURL.path) {
                    outputs.append(outURL)
                    totalOut += ActionRingOutputNaming.fileSizeBytes(at: outURL)
                }
            }
        }
        progress(1.0, nil)
        let ok = !outputs.isEmpty
        let savings = ActionRingOutputNaming.savingsSummary(originalBytes: totalOrig, outputBytes: totalOut)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: outputs,
            summary: ok ? "\(outputs.count) image(s) compressed" : "Image compression failed",
            detail: savings ?? outputs.first?.lastPathComponent,
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: outputs) : nil
        )
    }
}

public struct ImageRemoveBackgroundPlugin: ActionRingPlugin {
    public let id = "luma.photo.remove_bg"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.remove_bg"
    public let fallbackTitle = "Remove BG"
    public let symbolName = "person.and.background.dotted"
    public let supportedKinds: Set<ActionRingFileKind> = [.image]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 40

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard !context.urls.isEmpty else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input files", canRevealInFinder: false)
        }
        var outputs: [URL] = []
        let ciContext = CIContext(options: nil)
        for (idx, url) in context.urls.enumerated() {
            progress(Double(idx) / Double(context.urls.count), url.lastPathComponent)
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
            let outURL = ActionRingOutputNaming.outputURL(
                for: url,
                suffix: "nobg",
                newExtension: "png",
                destinationDirectory: context.destinationDirectory
            )
            let masked = removeBackground(from: cgImage, ciContext: ciContext)
            if let finalCG = masked ?? removeSolidCornerBackground(from: cgImage),
               writePNG(cgImage: finalCG, to: outURL) {
                outputs.append(outURL)
            }
        }
        progress(1.0, nil)
        let ok = !outputs.isEmpty
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: outputs,
            summary: ok ? "\(outputs.count) background(s) removed" : "Background removal failed",
            detail: outputs.first?.lastPathComponent,
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: outputs) : nil
        )
    }

    private func removeBackground(from cgImage: CGImage, ciContext: CIContext) -> CGImage? {
        if #available(macOS 14.0, *) {
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
                guard let obs = request.results?.first, !obs.allInstances.isEmpty else {
                    return nil
                }
                let maskPB = try obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler)
                let inputCI = CIImage(cgImage: cgImage)
                let maskCI = CIImage(cvPixelBuffer: maskPB)
                let clearBG = CIImage(color: .clear).cropped(to: inputCI.extent)
                guard let blend = CIFilter(name: "CIBlendWithMask") else { return nil }
                blend.setValue(inputCI, forKey: kCIInputImageKey)
                blend.setValue(clearBG, forKey: kCIInputBackgroundImageKey)
                blend.setValue(maskCI, forKey: kCIInputMaskImageKey)
                guard let outCI = blend.outputImage else { return nil }
                return ciContext.createCGImage(outCI, from: inputCI.extent)
            } catch {
                return nil
            }
        }
        return nil
    }

    /// Fallback for flat synthetic icons/graphics where Vision finds no photographic subject:
    /// keys out pixels matching the top-left corner color within a small tolerance.
    private func removeSolidCornerBackground(from cgImage: CGImage) -> CGImage? {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        let cs = CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        let bgR = Int(pixels[0])
        let bgG = Int(pixels[1])
        let bgB = Int(pixels[2])
        let threshold = 32
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let dr = abs(Int(pixels[i]) - bgR)
            let dg = abs(Int(pixels[i + 1]) - bgG)
            let db = abs(Int(pixels[i + 2]) - bgB)
            if dr <= threshold && dg <= threshold && db <= threshold {
                pixels[i] = 0
                pixels[i + 1] = 0
                pixels[i + 2] = 0
                pixels[i + 3] = 0
            }
        }
        return ctx.makeImage()
    }
}

public struct ImageHalfSizePlugin: ActionRingPlugin {
    public let id = "luma.photo.half_size"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.half_size"
    public let fallbackTitle = "Half Size"
    public let symbolName = "arrow.down.left.and.arrow.up.right"
    public let supportedKinds: Set<ActionRingFileKind> = [.image]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 50

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard !context.urls.isEmpty else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input files", canRevealInFinder: false)
        }
        var outputs: [URL] = []
        for (idx, url) in context.urls.enumerated() {
            progress(Double(idx) / Double(context.urls.count), url.lastPathComponent)
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
            let newW = max(1, cgImage.width / 2)
            let newH = max(1, cgImage.height / 2)
            let cs = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: newW,
                height: newH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { continue }
            ctx.interpolationQuality = .high
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: newW, height: newH))
            guard let resized = ctx.makeImage() else { continue }
            let outURL = ActionRingOutputNaming.outputURL(
                for: url,
                suffix: "half",
                newExtension: "png",
                destinationDirectory: context.destinationDirectory
            )
            if writePNG(cgImage: resized, to: outURL) {
                outputs.append(outURL)
            }
        }
        progress(1.0, nil)
        let ok = !outputs.isEmpty
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: outputs,
            summary: ok ? "\(outputs.count) image(s) resized 50%" : "Resize failed",
            detail: outputs.first?.lastPathComponent,
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: outputs) : nil
        )
    }
}

public struct ImageRotateRightPlugin: ActionRingPlugin {
    public let id = "luma.photo.rotate_right"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.rotate_right"
    public let fallbackTitle = "Rotate 90°"
    public let symbolName = "rotate.right"
    public let supportedKinds: Set<ActionRingFileKind> = [.image]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 60

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard !context.urls.isEmpty else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input files", canRevealInFinder: false)
        }
        var outputs: [URL] = []
        for (idx, url) in context.urls.enumerated() {
            progress(Double(idx) / Double(context.urls.count), url.lastPathComponent)
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
            let newW = cgImage.height
            let newH = cgImage.width
            let cs = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: newW,
                height: newH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { continue }
            ctx.translateBy(x: CGFloat(newW) / 2, y: CGFloat(newH) / 2)
            ctx.rotate(by: -.pi / 2)
            ctx.draw(cgImage, in: CGRect(x: -CGFloat(cgImage.width) / 2, y: -CGFloat(cgImage.height) / 2, width: CGFloat(cgImage.width), height: CGFloat(cgImage.height)))
            guard let rotated = ctx.makeImage() else { continue }
            let outURL = ActionRingOutputNaming.outputURL(
                for: url,
                suffix: "rotated",
                newExtension: "png",
                destinationDirectory: context.destinationDirectory
            )
            if writePNG(cgImage: rotated, to: outURL) {
                outputs.append(outURL)
            }
        }
        progress(1.0, nil)
        let ok = !outputs.isEmpty
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: outputs,
            summary: ok ? "\(outputs.count) image(s) rotated" : "Rotation failed",
            detail: outputs.first?.lastPathComponent,
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: outputs) : nil
        )
    }
}

public struct ImageStripMetadataPlugin: ActionRingPlugin {
    public let id = "luma.photo.strip_metadata"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.strip_exif"
    public let fallbackTitle = "Strip EXIF"
    public let symbolName = "eye.slash"
    public let supportedKinds: Set<ActionRingFileKind> = [.image]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 70

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard !context.urls.isEmpty else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input files", canRevealInFinder: false)
        }
        var outputs: [URL] = []
        for (idx, url) in context.urls.enumerated() {
            progress(Double(idx) / Double(context.urls.count), url.lastPathComponent)
            let ext = url.pathExtension.lowercased()
            let format: MediaImageFormat = (ext == "png") ? .png : .jpeg
            let outExt = format == .png ? "png" : "jpg"
            let outURL = ActionRingOutputNaming.outputURL(
                for: url,
                suffix: "clean",
                newExtension: outExt,
                destinationDirectory: context.destinationDirectory
            )
            if let res = MediaArchiveBroker.shared.convertImage(
                inputURL: url,
                outputURL: outURL,
                format: format,
                quality: 0.92,
                stripMetadata: true
            ) {
                outputs.append(res.outputURL)
            }
        }
        progress(1.0, nil)
        let ok = !outputs.isEmpty
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: outputs,
            summary: ok ? "\(outputs.count) image(s) cleaned" : "EXIF strip failed",
            detail: outputs.first?.lastPathComponent,
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: outputs) : nil
        )
    }
}

public struct ImageShareSafelyPlugin: ActionRingPlugin {
    public let id = "luma.photo.share_safely"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.share_safely"
    public let fallbackTitle = "Share Safely"
    public let symbolName = "shield.lefthalf.filled"
    public let supportedKinds: Set<ActionRingFileKind> = [.image]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 80

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard !context.urls.isEmpty else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input files", canRevealInFinder: false)
        }
        var outputs: [URL] = []
        var totalFacesBlurred = 0
        let ciContext = CIContext(options: nil)
        for (idx, url) in context.urls.enumerated() {
            progress(Double(idx) / Double(context.urls.count), url.lastPathComponent)
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }

            let faceReq = VNDetectFaceRectanglesRequest()
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([faceReq])
            let faces = faceReq.results ?? []
            totalFacesBlurred += faces.count

            var finalCG = cgImage
            if !faces.isEmpty {
                let ciInput = CIImage(cgImage: cgImage)
                let blurred = ciInput.clampedToExtent().applyingGaussianBlur(sigma: 18).cropped(to: ciInput.extent)
                var composed = ciInput
                for face in faces {
                    let rect = CGRect(
                        x: face.boundingBox.minX * ciInput.extent.width,
                        y: face.boundingBox.minY * ciInput.extent.height,
                        width: face.boundingBox.width * ciInput.extent.width,
                        height: face.boundingBox.height * ciInput.extent.height
                    )
                    composed = blurred.cropped(to: rect).composited(over: composed)
                }
                if let rendered = ciContext.createCGImage(composed, from: ciInput.extent) {
                    finalCG = rendered
                }
            }

            let outURL = ActionRingOutputNaming.outputURL(
                for: url,
                suffix: "safe",
                newExtension: "png",
                destinationDirectory: context.destinationDirectory
            )
            // Writing fresh CGImage via ImageIO without source properties strips all EXIF/GPS metadata.
            if writePNG(cgImage: finalCG, to: outURL) {
                outputs.append(outURL)
            }
        }
        progress(1.0, nil)
        let ok = !outputs.isEmpty
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: outputs,
            summary: ok ? "\(outputs.count) image(s) sanitized" : "Share Safely failed",
            detail: "EXIF stripped · \(totalFacesBlurred) face(s) blurred",
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: outputs) : nil
        )
    }
}

// MARK: - Video Ring Plugins (.video)

public struct VideoConvertMP4Plugin: ActionRingPlugin {
    public let id = "luma.video.convert_mp4"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.transcode_mp4"
    public let fallbackTitle = "Convert MP4"
    public let symbolName = "film"
    public let supportedKinds: Set<ActionRingFileKind> = [.video]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 10

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input", canRevealInFinder: false)
        }
        progress(0.1, first.lastPathComponent)
        let outURL = ActionRingOutputNaming.outputURL(
            for: first,
            suffix: "converted",
            newExtension: "mp4",
            destinationDirectory: context.destinationDirectory
        )
        let sema = DispatchSemaphore(value: 0)
        var ok = false
        MediaArchiveBroker.shared.transcodeVideoMP4(inputURL: first, outputURL: outURL) { success, _ in
            ok = success
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 45)
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: ok ? [outURL] : [],
            summary: ok ? outURL.lastPathComponent : "MP4 transcode failed",
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: [outURL]) : nil
        )
    }
}

public struct VideoToGIFPlugin: ActionRingPlugin {
    public let id = "luma.video.to_gif"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.video_to_gif"
    public let fallbackTitle = "To GIF"
    public let symbolName = "photo.stack"
    public let supportedKinds: Set<ActionRingFileKind> = [.video]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 20

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input", canRevealInFinder: false)
        }
        progress(0.1, first.lastPathComponent)
        let outURL = ActionRingOutputNaming.outputURL(
            for: first,
            suffix: nil,
            newExtension: "gif",
            destinationDirectory: context.destinationDirectory
        )
        let sema = DispatchSemaphore(value: 0)
        var ok = false
        Task {
            if let res = await MediaOptimizerBroker.shared.convertVideoToGIF(
                videoURL: first,
                fps: 10,
                maxWidth: 480,
                maxDurationSeconds: 10.0,
                outputURL: outURL
            ) {
                if !FileManager.default.fileExists(atPath: outURL.path) {
                    try? res.data.write(to: outURL, options: .atomic)
                }
                ok = FileManager.default.fileExists(atPath: outURL.path)
            }
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 45)
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: ok ? [outURL] : [],
            summary: ok ? outURL.lastPathComponent : "GIF export failed",
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: [outURL]) : nil
        )
    }
}

public struct VideoExtractAudioPlugin: ActionRingPlugin {
    public let id = "luma.video.extract_audio"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.extract_audio"
    public let fallbackTitle = "Extract Audio"
    public let symbolName = "waveform"
    public let supportedKinds: Set<ActionRingFileKind> = [.video]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 30

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input", canRevealInFinder: false)
        }
        progress(0.1, first.lastPathComponent)
        let outURL = ActionRingOutputNaming.outputURL(
            for: first,
            suffix: "audio",
            newExtension: "m4a",
            destinationDirectory: context.destinationDirectory
        )
        let sema = DispatchSemaphore(value: 0)
        var ok = false
        MediaArchiveBroker.shared.extractAudioM4A(inputURL: first, outputURL: outURL) { success, _ in
            ok = success
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 30)
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: ok ? [outURL] : [],
            summary: ok ? outURL.lastPathComponent : "Audio extraction failed",
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: [outURL]) : nil
        )
    }
}

public struct VideoRemoveSoundPlugin: ActionRingPlugin {
    public let id = "luma.video.remove_sound"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.video_remove_sound"
    public let fallbackTitle = "Mute Video"
    public let symbolName = "speaker.slash"
    public let supportedKinds: Set<ActionRingFileKind> = [.video]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 40

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input", canRevealInFinder: false)
        }
        progress(0.1, first.lastPathComponent)
        let outURL = ActionRingOutputNaming.outputURL(
            for: first,
            suffix: "muted",
            newExtension: "mp4",
            destinationDirectory: context.destinationDirectory
        )
        let ok = exportVideoComposition(
            inputURL: first,
            outputURL: outURL,
            includeAudio: false,
            speedMultiplier: 1.0,
            trimFraction: 1.0,
            preset: AVAssetExportPresetHighestQuality
        )
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: ok ? [outURL] : [],
            summary: ok ? outURL.lastPathComponent : "Mute video failed",
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: [outURL]) : nil
        )
    }
}

public struct VideoSaveFramePlugin: ActionRingPlugin {
    public let id = "luma.video.save_frame"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.video_save_frame"
    public let fallbackTitle = "Save Frame"
    public let symbolName = "camera.viewfinder"
    public let supportedKinds: Set<ActionRingFileKind> = [.video]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 50

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input", canRevealInFinder: false)
        }
        progress(0.2, first.lastPathComponent)
        let asset = AVURLAsset(url: first)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        let outURL = ActionRingOutputNaming.outputURL(
            for: first,
            suffix: "frame",
            newExtension: "png",
            destinationDirectory: context.destinationDirectory
        )
        var ok = false
        if let cgImage = try? gen.copyCGImage(at: .zero, actualTime: nil) {
            ok = writePNG(cgImage: cgImage, to: outURL)
        }
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: ok ? [outURL] : [],
            summary: ok ? outURL.lastPathComponent : "Frame export failed",
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: [outURL]) : nil
        )
    }
}

public struct VideoTrimPlugin: ActionRingPlugin {
    public let id = "luma.video.trim"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.video_trim"
    public let fallbackTitle = "Trim Video"
    public let symbolName = "scissors"
    public let supportedKinds: Set<ActionRingFileKind> = [.video]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 60

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input", canRevealInFinder: false)
        }
        progress(0.1, first.lastPathComponent)
        let outURL = ActionRingOutputNaming.outputURL(
            for: first,
            suffix: "trimmed",
            newExtension: "mp4",
            destinationDirectory: context.destinationDirectory
        )
        let ok = exportVideoComposition(
            inputURL: first,
            outputURL: outURL,
            includeAudio: true,
            speedMultiplier: 1.0,
            trimFraction: 0.5,
            preset: AVAssetExportPresetHighestQuality
        )
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: ok ? [outURL] : [],
            summary: ok ? outURL.lastPathComponent : "Video trim failed",
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: [outURL]) : nil
        )
    }
}

public struct VideoSpeed2xPlugin: ActionRingPlugin {
    public let id = "luma.video.speed_2x"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.video_speed_2x"
    public let fallbackTitle = "Speed 2x"
    public let symbolName = "gauge.with.needle"
    public let supportedKinds: Set<ActionRingFileKind> = [.video]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 70

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input", canRevealInFinder: false)
        }
        progress(0.1, first.lastPathComponent)
        let outURL = ActionRingOutputNaming.outputURL(
            for: first,
            suffix: "2x",
            newExtension: "mp4",
            destinationDirectory: context.destinationDirectory
        )
        let ok = exportVideoComposition(
            inputURL: first,
            outputURL: outURL,
            includeAudio: true,
            speedMultiplier: 2.0,
            trimFraction: 1.0,
            preset: AVAssetExportPresetHighestQuality
        )
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: ok ? [outURL] : [],
            summary: ok ? outURL.lastPathComponent : "Speed change failed",
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: [outURL]) : nil
        )
    }
}

public struct VideoCompressPlugin: ActionRingPlugin {
    public let id = "luma.video.compress"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.video_compress"
    public let fallbackTitle = "Compress"
    public let symbolName = "arrow.down.right.and.arrow.up.left"
    public let supportedKinds: Set<ActionRingFileKind> = [.video]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 80

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input", canRevealInFinder: false)
        }
        progress(0.1, first.lastPathComponent)
        let origBytes = ActionRingOutputNaming.fileSizeBytes(at: first)
        let outURL = ActionRingOutputNaming.outputURL(
            for: first,
            suffix: "compressed",
            newExtension: "mp4",
            destinationDirectory: context.destinationDirectory
        )
        let ok = exportVideoComposition(
            inputURL: first,
            outputURL: outURL,
            includeAudio: true,
            speedMultiplier: 1.0,
            trimFraction: 1.0,
            preset: AVAssetExportPresetMediumQuality
        )
        progress(1.0, nil)
        let outBytes = ok ? ActionRingOutputNaming.fileSizeBytes(at: outURL) : 0
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: ok ? [outURL] : [],
            summary: ok ? outURL.lastPathComponent : "Video compression failed",
            detail: ActionRingOutputNaming.savingsSummary(originalBytes: origBytes, outputBytes: outBytes),
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: [outURL]) : nil
        )
    }
}

// MARK: - Audio Ring Plugins (.audio)

public struct AudioConvertM4APlugin: ActionRingPlugin {
    public let id = "luma.audio.convert_m4a"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.audio_convert_m4a"
    public let fallbackTitle = "Convert M4A"
    public let symbolName = "waveform"
    public let supportedKinds: Set<ActionRingFileKind> = [.audio]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 10

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input", canRevealInFinder: false)
        }
        progress(0.1, first.lastPathComponent)
        let outURL = ActionRingOutputNaming.outputURL(
            for: first,
            suffix: "converted",
            newExtension: "m4a",
            destinationDirectory: context.destinationDirectory
        )
        let sema = DispatchSemaphore(value: 0)
        var ok = false
        MediaArchiveBroker.shared.extractAudioM4A(inputURL: first, outputURL: outURL) { success, _ in
            ok = success
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 30)
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: ok ? [outURL] : [],
            summary: ok ? outURL.lastPathComponent : "M4A conversion failed",
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: [outURL]) : nil
        )
    }
}

public struct AudioConvertWAVPlugin: ActionRingPlugin {
    public let id = "luma.audio.convert_wav"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.audio_convert_wav"
    public let fallbackTitle = "Convert WAV"
    public let symbolName = "waveform.path"
    public let supportedKinds: Set<ActionRingFileKind> = [.audio]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 20

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input", canRevealInFinder: false)
        }
        progress(0.1, first.lastPathComponent)
        let outURL = ActionRingOutputNaming.outputURL(
            for: first,
            suffix: nil,
            newExtension: "wav",
            destinationDirectory: context.destinationDirectory
        )
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        proc.arguments = ["-f", "WAVE", "-d", "LEI16", first.path, outURL.path]
        var ok = false
        if (try? proc.run()) != nil {
            proc.waitUntilExit()
            ok = proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: outURL.path)
        }
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: ok ? [outURL] : [],
            summary: ok ? outURL.lastPathComponent : "WAV conversion failed",
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: [outURL]) : nil
        )
    }
}

public struct AudioTrimPlugin: ActionRingPlugin {
    public let id = "luma.audio.trim"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.audio_trim"
    public let fallbackTitle = "Trim Audio"
    public let symbolName = "scissors"
    public let supportedKinds: Set<ActionRingFileKind> = [.audio]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 30

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input", canRevealInFinder: false)
        }
        progress(0.1, first.lastPathComponent)
        let outURL = ActionRingOutputNaming.outputURL(
            for: first,
            suffix: "trimmed",
            newExtension: "m4a",
            destinationDirectory: context.destinationDirectory
        )
        let ok = exportAudioComposition(inputURL: first, outputURL: outURL, speedMultiplier: 1.0, trimStartFrac: 0.0, trimEndFrac: 0.5)
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: ok ? [outURL] : [],
            summary: ok ? outURL.lastPathComponent : "Audio trim failed",
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: [outURL]) : nil
        )
    }
}

public struct AudioSpeedPlugin: ActionRingPlugin {
    public let id = "luma.audio.speed_1_5x"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.audio_speed"
    public let fallbackTitle = "Speed 1.5x"
    public let symbolName = "gauge.with.needle"
    public let supportedKinds: Set<ActionRingFileKind> = [.audio]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 40

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input", canRevealInFinder: false)
        }
        progress(0.1, first.lastPathComponent)
        let outURL = ActionRingOutputNaming.outputURL(
            for: first,
            suffix: "1_5x",
            newExtension: "m4a",
            destinationDirectory: context.destinationDirectory
        )
        let ok = exportAudioComposition(inputURL: first, outputURL: outURL, speedMultiplier: 1.5, trimStartFrac: 0.0, trimEndFrac: 1.0)
        progress(1.0, nil)
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: ok ? [outURL] : [],
            summary: ok ? outURL.lastPathComponent : "Audio speed failed",
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: [outURL]) : nil
        )
    }
}

public struct AudioCompressPlugin: ActionRingPlugin {
    public let id = "luma.audio.compress"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.audio_compress"
    public let fallbackTitle = "Compress"
    public let symbolName = "arrow.down.right.and.arrow.up.left"
    public let supportedKinds: Set<ActionRingFileKind> = [.audio]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 50

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input", canRevealInFinder: false)
        }
        progress(0.1, first.lastPathComponent)
        let origBytes = ActionRingOutputNaming.fileSizeBytes(at: first)
        let outURL = ActionRingOutputNaming.outputURL(
            for: first,
            suffix: "compressed",
            newExtension: "m4a",
            destinationDirectory: context.destinationDirectory
        )
        let ok = exportAudioComposition(inputURL: first, outputURL: outURL, speedMultiplier: 1.0, trimStartFrac: 0.0, trimEndFrac: 1.0)
        progress(1.0, nil)
        let outBytes = ok ? ActionRingOutputNaming.fileSizeBytes(at: outURL) : 0
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: ok ? [outURL] : [],
            summary: ok ? outURL.lastPathComponent : "Audio compression failed",
            detail: ActionRingOutputNaming.savingsSummary(originalBytes: origBytes, outputBytes: outBytes),
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: [outURL]) : nil
        )
    }
}

public struct AudioSplitPlugin: ActionRingPlugin {
    public let id = "luma.audio.split"
    public let origin: ActionRingPluginOrigin = .lumaEquivalent
    public let titleKey = "ring.tool.audio_split"
    public let fallbackTitle = "Split Audio"
    public let symbolName = "rectangle.split.2x1"
    public let supportedKinds: Set<ActionRingFileKind> = [.audio]
    public let requiresFiles = true
    public let supportsUndo = true
    public let defaultPriority = 60

    public init() {}

    public func execute(
        context: ActionRingExecutionContext,
        progress: @escaping @Sendable (Double, String?) -> Void
    ) -> ActionRingPluginResult {
        guard let first = context.urls.first else {
            return ActionRingPluginResult(pluginID: id, succeeded: false, summary: "No input", canRevealInFinder: false)
        }
        progress(0.1, first.lastPathComponent)
        let dir = ActionRingOutputNaming.outputDirectory(for: first, override: context.destinationDirectory)
        let outDir = ActionRingOutputNaming.uniqueDirectoryURL(
            baseName: "\(first.deletingPathExtension().lastPathComponent)_parts",
            in: dir
        )
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let part1 = outDir.appendingPathComponent("part_1.m4a")
        let part2 = outDir.appendingPathComponent("part_2.m4a")
        let ok1 = exportAudioComposition(inputURL: first, outputURL: part1, speedMultiplier: 1.0, trimStartFrac: 0.0, trimEndFrac: 0.5)
        let ok2 = exportAudioComposition(inputURL: first, outputURL: part2, speedMultiplier: 1.0, trimStartFrac: 0.5, trimEndFrac: 1.0)
        progress(1.0, nil)
        let ok = ok1 && ok2
        if !ok {
            try? FileManager.default.removeItem(at: outDir)
        }
        return ActionRingPluginResult(
            pluginID: id,
            succeeded: ok,
            outputURLs: ok ? [part1, part2] : [],
            summary: ok ? "2 audio parts exported" : "Audio split failed",
            detail: ok ? outDir.lastPathComponent : nil,
            undoRecord: ok ? ActionRingUndoRecord(pluginID: id, description: fallbackTitle, createdURLs: [outDir]) : nil
        )
    }
}

// MARK: - Shared Private Media Helpers

private func writePNG(cgImage: CGImage, to url: URL) -> Bool {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        return false
    }
    CGImageDestinationAddImage(dest, cgImage, nil)
    return CGImageDestinationFinalize(dest)
}

private func exportVideoComposition(
    inputURL: URL,
    outputURL: URL,
    includeAudio: Bool,
    speedMultiplier: Double,
    trimFraction: Double,
    preset: String
) -> Bool {
    let asset = AVURLAsset(url: inputURL)
    let duration = asset.duration
    guard duration.isValid, CMTimeGetSeconds(duration) > 0.01 else { return false }

    let endSeconds = max(0.05, CMTimeGetSeconds(duration) * min(1.0, max(0.1, trimFraction)))
    let sourceRange = CMTimeRange(start: .zero, duration: CMTime(seconds: endSeconds, preferredTimescale: 600))

    let comp = AVMutableComposition()
    if let vTrack = asset.tracks(withMediaType: .video).first,
       let compV = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
        try? compV.insertTimeRange(sourceRange, of: vTrack, at: .zero)
        compV.preferredTransform = vTrack.preferredTransform
    } else {
        return false
    }

    if includeAudio,
       let aTrack = asset.tracks(withMediaType: .audio).first,
       let compA = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
        try? compA.insertTimeRange(sourceRange, of: aTrack, at: .zero)
    }

    if speedMultiplier != 1.0 && speedMultiplier > 0 {
        let scaledDuration = CMTime(seconds: endSeconds / speedMultiplier, preferredTimescale: 600)
        comp.scaleTimeRange(CMTimeRange(start: .zero, duration: sourceRange.duration), toDuration: scaledDuration)
    }

    guard let exporter = AVAssetExportSession(asset: comp, presetName: preset) else { return false }
    exporter.outputURL = outputURL
    exporter.outputFileType = .mp4
    exporter.shouldOptimizeForNetworkUse = true

    let sema = DispatchSemaphore(value: 0)
    exporter.exportAsynchronously {
        sema.signal()
    }
    _ = sema.wait(timeout: .now() + 45)
    return exporter.status == .completed && FileManager.default.fileExists(atPath: outputURL.path)
}

private func exportAudioComposition(
    inputURL: URL,
    outputURL: URL,
    speedMultiplier: Double,
    trimStartFrac: Double,
    trimEndFrac: Double
) -> Bool {
    let asset = AVURLAsset(url: inputURL)
    let duration = asset.duration
    let totalSec = CMTimeGetSeconds(duration)
    guard duration.isValid, totalSec > 0.01 else { return false }

    let startSec = max(0, totalSec * trimStartFrac)
    let endSec = min(totalSec, max(startSec + 0.05, totalSec * trimEndFrac))
    let sourceRange = CMTimeRange(
        start: CMTime(seconds: startSec, preferredTimescale: 600),
        duration: CMTime(seconds: endSec - startSec, preferredTimescale: 600)
    )

    let comp = AVMutableComposition()
    guard let aTrack = asset.tracks(withMediaType: .audio).first,
          let compA = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
        return false
    }
    try? compA.insertTimeRange(sourceRange, of: aTrack, at: .zero)

    if speedMultiplier != 1.0 && speedMultiplier > 0 {
        let scaledDuration = CMTime(seconds: (endSec - startSec) / speedMultiplier, preferredTimescale: 600)
        comp.scaleTimeRange(CMTimeRange(start: .zero, duration: sourceRange.duration), toDuration: scaledDuration)
    }

    guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetAppleM4A) else { return false }
    exporter.outputURL = outputURL
    exporter.outputFileType = .m4a

    let sema = DispatchSemaphore(value: 0)
    exporter.exportAsynchronously {
        sema.signal()
    }
    _ = sema.wait(timeout: .now() + 30)
    return exporter.status == .completed && FileManager.default.fileExists(atPath: outputURL.path)
}
