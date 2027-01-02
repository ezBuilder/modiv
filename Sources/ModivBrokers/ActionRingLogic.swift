import CoreGraphics
import Foundation

// MARK: - File Classification

public enum ActionRingFileKind: String, Sendable, Equatable, Hashable, CaseIterable {
    case image
    case pdf
    case video
    case audio
    case archive
    case folder
    case generic
    case none
}

// MARK: - Radial Tool Definitions

public enum ActionRingTool: String, Sendable, Equatable, Hashable, CaseIterable, Identifiable {
    // Image tools (MediaConv)
    case convertHEIC
    case convertJPG
    case stripEXIF

    // PDF tools (PDF Studio)
    case compressPDF
    case watermarkPDF
    case mergePDFs
    case pdfToPNG

    // Video / Audio tools (MediaConv)
    case extractAudioM4A
    case transcodeMP4

    // Archive & File tools (Clean Archive / Shelf)
    case cleanZIP
    case safeExtractZIP
    case addToShelf
    case quickLook

    // Windowless Instant tools (no file required)
    case captureArea
    case quickOCR
    case purePaste
    case openPane
    case openDeck
    case openPalette

    public var id: String { rawValue }

    public var l10nKey: String {
        switch self {
        case .convertHEIC: return "ring.tool.convert_heic"
        case .convertJPG: return "ring.tool.convert_jpg"
        case .stripEXIF: return "ring.tool.strip_exif"
        case .compressPDF: return "ring.tool.compress_pdf"
        case .watermarkPDF: return "ring.tool.watermark_pdf"
        case .mergePDFs: return "ring.tool.merge_pdf"
        case .pdfToPNG: return "ring.tool.pdf_to_png"
        case .extractAudioM4A: return "ring.tool.extract_audio"
        case .transcodeMP4: return "ring.tool.transcode_mp4"
        case .cleanZIP: return "ring.tool.clean_zip"
        case .safeExtractZIP: return "ring.tool.safe_extract"
        case .addToShelf: return "ring.tool.add_shelf"
        case .quickLook: return "ring.tool.quick_look"
        case .captureArea: return "ring.tool.capture_area"
        case .quickOCR: return "ring.tool.quick_ocr"
        case .purePaste: return "ring.tool.pure_paste"
        case .openPane: return "ring.tool.open_pane"
        case .openDeck: return "ring.tool.open_deck"
        case .openPalette: return "ring.tool.open_palette"
        }
    }

    public var symbolName: String {
        switch self {
        case .convertHEIC: return "photo.badge.arrow.down"
        case .convertJPG: return "photo"
        case .stripEXIF: return "eye.slash"
        case .compressPDF: return "arrow.down.right.and.arrow.up.left"
        case .watermarkPDF: return "signature"
        case .mergePDFs: return "doc.on.doc"
        case .pdfToPNG: return "photo.on.rectangle.angled"
        case .extractAudioM4A: return "waveform"
        case .transcodeMP4: return "film"
        case .cleanZIP: return "archivebox"
        case .safeExtractZIP: return "tray.and.arrow.up"
        case .addToShelf: return "tray.and.arrow.down"
        case .quickLook: return "eye"
        case .captureArea: return "viewfinder"
        case .quickOCR: return "text.viewfinder"
        case .purePaste: return "doc.plaintext"
        case .openPane: return "square.grid.2x2"
        case .openDeck: return "rectangle.stack"
        case .openPalette: return "command"
        }
    }

    public var requiresFiles: Bool {
        switch self {
        case .captureArea, .quickOCR, .purePaste, .openPane, .openDeck, .openPalette:
            return false
        default:
            return true
        }
    }
}

// MARK: - Context Resolution

public struct ActionRingContext: Sendable, Equatable {
    public let urls: [URL]
    public let dominantKind: ActionRingFileKind
    public let tools: [ActionRingTool]

    public init(urls: [URL], dominantKind: ActionRingFileKind, tools: [ActionRingTool]) {
        self.urls = urls
        self.dominantKind = dominantKind
        self.tools = tools
    }
}

public enum ActionRingLogic {
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "heif", "tif", "tiff", "bmp", "gif", "avif"
    ]
    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "webm", "avi", "ts"
    ]
    private static let audioExtensions: Set<String> = [
        "m4a", "mp3", "wav", "aac", "flac", "ogg", "opus", "aiff"
    ]
    private static let archiveExtensions: Set<String> = [
        "zip", "cbz", "jar", "ipa", "apk"
    ]

    public static func classify(url: URL, isDirectoryOverride: Bool? = nil) -> ActionRingFileKind {
        let isDir: Bool
        if let override = isDirectoryOverride {
            isDir = override
        } else {
            var flag: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &flag) {
                isDir = flag.boolValue
            } else {
                isDir = url.hasDirectoryPath
            }
        }
        if isDir {
            return .folder
        }

        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { return .pdf }
        if imageExtensions.contains(ext) { return .image }
        if videoExtensions.contains(ext) { return .video }
        if audioExtensions.contains(ext) { return .audio }
        if archiveExtensions.contains(ext) { return .archive }
        return .generic
    }

    public static func resolveContext(
        urls: [URL],
        directoryDetector: ((URL) -> Bool)? = nil
    ) -> ActionRingContext {
        guard !urls.isEmpty else {
            return ActionRingContext(
                urls: [],
                dominantKind: .none,
                tools: [.captureArea, .quickOCR, .purePaste, .openPane, .openDeck, .openPalette]
            )
        }

        let kinds = urls.map { url -> ActionRingFileKind in
            classify(url: url, isDirectoryOverride: directoryDetector?(url))
        }
        let uniqueKinds = Set(kinds)

        let dominant: ActionRingFileKind
        if uniqueKinds.count == 1, let single = uniqueKinds.first {
            dominant = single
        } else if uniqueKinds.isSubset(of: [.image, .pdf]) && kinds.allSatisfy({ $0 == .image || $0 == .pdf }) {
            dominant = kinds.contains(.pdf) ? .pdf : .image
        } else {
            dominant = .generic
        }

        let tools: [ActionRingTool]
        switch dominant {
        case .image:
            tools = [.convertHEIC, .convertJPG, .stripEXIF, .addToShelf, .cleanZIP, .quickLook]
        case .pdf:
            if urls.count >= 2 && kinds.allSatisfy({ $0 == .pdf }) {
                tools = [.mergePDFs, .compressPDF, .watermarkPDF, .pdfToPNG, .addToShelf, .cleanZIP]
            } else {
                tools = [.compressPDF, .watermarkPDF, .pdfToPNG, .addToShelf, .cleanZIP, .quickLook]
            }
        case .video:
            tools = [.extractAudioM4A, .transcodeMP4, .addToShelf, .cleanZIP, .quickLook]
        case .audio:
            tools = [.extractAudioM4A, .addToShelf, .cleanZIP, .quickLook]
        case .archive:
            tools = [.safeExtractZIP, .addToShelf, .quickLook, .captureArea]
        case .folder:
            tools = [.cleanZIP, .addToShelf, .quickLook, .captureArea]
        case .generic:
            tools = [.addToShelf, .cleanZIP, .quickLook, .captureArea, .openPane]
        case .none:
            tools = [.captureArea, .quickOCR, .purePaste, .openPane, .openDeck, .openPalette]
        }

        return ActionRingContext(urls: urls, dominantKind: dominant, tools: tools)
    }
}

// MARK: - Radial Geometry & Directional Gesture Math

public enum ActionRingGeometry {
    public static let panelDiameter: CGFloat = 344
    public static let outerRingDiameter: CGFloat = 296
    public static let innerDeadzoneRadius: CGFloat = 44
    public static let outerOrbitRadius: CGFloat = 104

    /// Computes clockwise radial index starting at 12 o'clock (dx = 0, dy = -1 in SwiftUI Y-down coords).
    /// Returns `nil` when pointer is inside the center deadzone or `itemCount <= 0`.
    public static func selectedIndex(
        offset: CGVector,
        itemCount: Int,
        deadzoneRadius: CGFloat = innerDeadzoneRadius
    ) -> Int? {
        guard itemCount > 0 else { return nil }
        let dist = hypot(offset.dx, offset.dy)
        guard dist >= deadzoneRadius else { return nil }

        // Clockwise angle from 12 o'clock (0 ..< 2pi)
        var angle = atan2(offset.dx, -offset.dy)
        if angle < 0 {
            angle += 2 * .pi
        }
        let step = (2 * .pi) / CGFloat(itemCount)
        let shifted = (angle + step / 2).truncatingRemainder(dividingBy: 2 * .pi)
        let index = Int(floor(shifted / step)) % itemCount
        return max(0, min(itemCount - 1, index))
    }

    /// Returns the offset from ring center for wedge `index` in SwiftUI Y-down coordinates.
    public static func itemOffset(
        index: Int,
        count: Int,
        radius: CGFloat = outerOrbitRadius
    ) -> CGPoint {
        guard count > 0 else { return .zero }
        let step = (2 * .pi) / CGFloat(count)
        let angle = CGFloat(index) * step
        return CGPoint(
            x: sin(angle) * radius,
            y: -cos(angle) * radius
        )
    }

    /// Clamps the floating panel's origin so the radial ring stays completely inside `visibleFrame`.
    public static func clampedPanelOrigin(
        centeredAt pointer: CGPoint,
        panelSize: CGSize,
        visibleFrame: CGRect,
        margin: CGFloat = 12
    ) -> CGPoint {
        let rawX = pointer.x - panelSize.width / 2
        let rawY = pointer.y - panelSize.height / 2

        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - panelSize.width - margin)
        let minY = visibleFrame.minY + margin
        let maxY = max(minY, visibleFrame.maxY - panelSize.height - margin)

        return CGPoint(
            x: min(max(rawX, minX), maxX),
            y: min(max(rawY, minY), maxY)
        )
    }
}

// MARK: - Safe Activation Policy

public enum ActionRingActivationPolicy {
    /// Option+Drag automatic trigger is only enabled when Accessibility permission is granted.
    /// Manual trigger (global shortcut `⌃⌥R`, menu bar button, Command Palette) always works.
    public static func isOptionDragTriggerEnabled(
        accessibilityTrusted: Bool,
        userPreference: Bool?
    ) -> Bool {
        guard accessibilityTrusted else { return false }
        return userPreference ?? true
    }
}
