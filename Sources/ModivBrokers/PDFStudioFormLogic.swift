import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Form Fill & Signature Stamp Models

public enum PDFFormFieldKind: String, Sendable, Equatable {
    case text
    case checkbox
    case radio
    case choice
}

/// One fillable widget. Identified by its page and annotation order, which is stable for an unchanged file.
public struct PDFFormField: Identifiable, Sendable, Equatable {
    public let pageIndex: Int
    public let annotationIndex: Int
    public let name: String
    public let kind: PDFFormFieldKind
    /// Current text value, or the selected export value of a choice field.
    public let text: String
    /// Current state of a checkbox or radio button.
    public let isOn: Bool
    /// Choice labels shown to the user, index-aligned with `optionValues`.
    public let optionLabels: [String]
    public let optionValues: [String]
    /// Export value of a checkbox or radio button ("on" state name).
    public let exportValue: String
    public let isMultiline: Bool
    public let maximumLength: Int
    public let isReadOnly: Bool

    public var id: String { "\(pageIndex):\(annotationIndex)" }
}

public enum PDFFormValue: Sendable, Equatable {
    case text(String)
    case toggle(Bool)
}

/// A signature image placed on a page. `normalizedRect` is relative to the displayed page (top-left origin).
public struct PDFStampPlacement: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let pageIndex: Int
    public var normalizedRect: CGRect
    public let imagePNG: Data

    public init(id: UUID = UUID(), pageIndex: Int, normalizedRect: CGRect, imagePNG: Data) {
        self.id = id
        self.pageIndex = max(0, pageIndex)
        self.normalizedRect = PDFRedactionGeometry.clampNormalizedRect(normalizedRect)
        self.imagePNG = imagePNG
    }
}

public enum PDFStampGeometry {
    /// Builds a rect of the requested width (fraction of page width) centered on `center`,
    /// keeping the image aspect ratio (width / height) and staying inside the page.
    public static func rect(
        center: CGPoint,
        widthFraction: CGFloat,
        imageAspect: CGFloat,
        pageSize: CGSize
    ) -> CGRect {
        guard imageAspect > 0, pageSize.width > 0, pageSize.height > 0 else { return .zero }
        var width = max(0.02, min(1, widthFraction))
        var height = width * pageSize.width / imageAspect / pageSize.height
        if height > 1 {
            width /= height
            height = 1
        }
        let x = max(0, min(1 - width, center.x - width / 2))
        let y = max(0, min(1 - height, center.y - height / 2))
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

// MARK: - Signature Image Rendering (transparent PNG)

public enum PDFSignatureRenderer {
    private static let scale: CGFloat = 3
    private static let maxImportDimension = 1600

    private static var ink: CGColor { CGColor(red: 0.05, green: 0.09, blue: 0.22, alpha: 1) }

    public static func image(from png: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Renders hand-drawn strokes (top-left origin points), cropped to the ink.
    public static func png(strokes: [[CGPoint]], lineWidth: CGFloat = 2.5) -> Data? {
        let points = strokes.flatMap { $0 }
        guard points.count > 1,
              let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minY = points.map(\.y).min(), let maxY = points.map(\.y).max(),
              maxX - minX > 4 || maxY - minY > 4 else { return nil }
        let bounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .insetBy(dx: -lineWidth * 2, dy: -lineWidth * 2)
        return render(size: bounds.size) { ctx in
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(lineWidth)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for stroke in strokes {
                guard let first = stroke.first else { continue }
                let map = { (p: CGPoint) in CGPoint(x: p.x - bounds.minX, y: bounds.maxY - p.y) }
                ctx.move(to: map(first))
                for point in stroke.dropFirst() {
                    ctx.addLine(to: map(point))
                }
                if stroke.count == 1 { ctx.addLine(to: map(first)) }
                ctx.strokePath()
            }
        }
    }

    /// Renders a typed signature in a script face; CoreText falls back for non-Latin names.
    public static func png(typedName: String) -> Data? {
        let name = typedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let font = CTFontCreateWithName("SnellRoundhand" as CFString, 48, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: name, attributes: attrs))
        let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).insetBy(dx: -6, dy: -6)
        guard glyphs.width > 0, glyphs.height > 0 else { return nil }
        return render(size: glyphs.size) { ctx in
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: -glyphs.minX, y: -glyphs.minY)
            CTLineDraw(line, ctx)
        }
    }

    /// Normalizes any readable image file into a size-bounded PNG, honoring EXIF orientation.
    public static func png(importing url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxImportDimension
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return encodePNG(image)
    }

    private static func render(size: CGSize, draw: (CGContext) -> Void) -> Data? {
        let width = Int((size.width * scale).rounded(.up))
        let height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0, width <= 8192, height <= 8192,
              let ctx = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        draw(ctx)
        return ctx.makeImage().flatMap(encodePNG)
    }

    private static func encodePNG(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}

// MARK: - Saved Signature (single, owner-readable file on this Mac)

public struct PDFSignatureStore: Sendable {
    public let fileURL: URL

    public init(directory: URL = PDFSignatureStore.defaultDirectory) {
        self.fileURL = directory.appendingPathComponent("signature.png")
    }

    public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Modiv/PDFStudio", isDirectory: true)
    }

    public func load() -> Data? {
        try? Data(contentsOf: fileURL)
    }

    @discardableResult
    public func save(_ png: Data) -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png.write(to: fileURL, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            return true
        } catch {
            return false
        }
    }

    public func delete() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
