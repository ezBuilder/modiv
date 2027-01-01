import CoreGraphics
import Foundation

// MARK: - Annotation Tool & Element (Pure Swift, testable without AppKit UI)

public enum CaptureAnnotationTool: String, CaseIterable, Identifiable, Sendable, Codable {
    case arrow
    case stepNumber
    case highlighter
    case textCallout
    case mosaic
    case blur
    case pixelRuler

    public var id: String { rawValue }

    /// CleanShot X style single-key tool switching (1...7).
    public var shortcutDigit: Int {
        switch self {
        case .arrow: return 1
        case .stepNumber: return 2
        case .highlighter: return 3
        case .textCallout: return 4
        case .mosaic: return 5
        case .blur: return 6
        case .pixelRuler: return 7
        }
    }

    public static func from(shortcutDigit digit: Int) -> CaptureAnnotationTool? {
        allCases.first { $0.shortcutDigit == digit }
    }

    public var isRedaction: Bool {
        self == .mosaic || self == .blur
    }
}

public struct CaptureAnnotationItem: Identifiable, Sendable, Equatable, Codable {
    public let id: UUID
    public let tool: CaptureAnnotationTool
    public var start: CGPoint        // Normalized 0...1 coordinates relative to image
    public var end: CGPoint          // Normalized 0...1 coordinates relative to image
    public var colorHex: Int
    public var strokeWidth: CGFloat
    public var stepNumber: Int
    public var text: String

    public init(
        id: UUID = UUID(),
        tool: CaptureAnnotationTool,
        start: CGPoint,
        end: CGPoint,
        colorHex: Int,
        strokeWidth: CGFloat,
        stepNumber: Int = 1,
        text: String = ""
    ) {
        self.id = id
        self.tool = tool
        self.start = start
        self.end = end
        self.colorHex = colorHex
        self.strokeWidth = strokeWidth
        self.stepNumber = stepNumber
        self.text = text
    }

    public var normalizedRect: CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    public func translated(dx: CGFloat, dy: CGFloat) -> CaptureAnnotationItem {
        var copy = self
        copy.start = Self.clampNormalized(CGPoint(x: start.x + dx, y: start.y + dy))
        copy.end = Self.clampNormalized(CGPoint(x: end.x + dx, y: end.y + dy))
        return copy
    }

    private static func clampNormalized(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(1.0, max(0.0, p.x)), y: min(1.0, max(0.0, p.y)))
    }
}

public struct CaptureCalloutMetrics: Sendable, Equatable {
    public let width: CGFloat
    public let height: CGFloat
    public let cornerRadius: CGFloat
    public let fontSize: CGFloat
    public let label: String

    public init(width: CGFloat, height: CGFloat, cornerRadius: CGFloat, fontSize: CGFloat, label: String) {
        self.width = width
        self.height = height
        self.cornerRadius = cornerRadius
        self.fontSize = fontSize
        self.label = label
    }
}

// MARK: - Keyboard Commands

public enum CaptureKeyCommand: Sendable, Equatable {
    case undo
    case redo
    case deleteSelected
    case duplicateSelected
    case bringToFront
    case sendToBack
    case increaseStroke
    case decreaseStroke
    case nudge(dx: CGFloat, dy: CGFloat)
    case deselect
    case selectTool(CaptureAnnotationTool)

    /// Maps normalized key input (lowercased character or special keyCode) into an annotation command.
    public static func parse(
        characters: String,
        keyCode: UInt16,
        command: Bool,
        shift: Bool,
        option: Bool = false
    ) -> CaptureKeyCommand? {
        if command && !option {
            let lower = characters.lowercased()
            if lower == "z" {
                return shift ? .redo : .undo
            }
            if lower == "d" && !shift {
                return .duplicateSelected
            }
            if shift && (characters == "}" || keyCode == 30) {
                return .bringToFront
            }
            if shift && (characters == "{" || keyCode == 33) {
                return .sendToBack
            }
            return nil
        }

        guard !command && !option else { return nil }

        // Escape
        if keyCode == 53 {
            return .deselect
        }
        // Delete / Forward Delete
        if keyCode == 51 || keyCode == 117 {
            return .deleteSelected
        }
        // Arrow keys (macOS virtual keyCodes)
        let step: CGFloat = shift ? 10.0 : 1.0
        switch keyCode {
        case 123: return .nudge(dx: -step, dy: 0)   // Left
        case 124: return .nudge(dx: step, dy: 0)    // Right
        case 125: return .nudge(dx: 0, dy: step)    // Down (top-left origin)
        case 126: return .nudge(dx: 0, dy: -step)   // Up (top-left origin)
        default: break
        }
        // Stroke width brackets
        if characters == "]" { return .increaseStroke }
        if characters == "[" { return .decreaseStroke }
        // Tool digits 1...7
        if characters.count == 1, let digit = Int(characters), let tool = CaptureAnnotationTool.from(shortcutDigit: digit) {
            return .selectTool(tool)
        }
        return nil
    }
}

// MARK: - Annotation History & Editing Engine (CleanShot X Annotate Parity)

public struct CaptureAnnotationEngine: Sendable, Equatable {
    public private(set) var elements: [CaptureAnnotationItem] = []
    public private(set) var selectedID: UUID?
    public private(set) var undoStack: [[CaptureAnnotationItem]] = []
    public private(set) var redoStack: [[CaptureAnnotationItem]] = []
    public let maxHistory: Int
    private var activeMoveSnapshot: [CaptureAnnotationItem]?
    private var activeMoveElementID: UUID?
    private var activeMoveOriginalItem: CaptureAnnotationItem?

    public static let minStrokeWidth: CGFloat = 2.0
    public static let maxStrokeWidth: CGFloat = 10.0
    public static let strokeWidthStep: CGFloat = 0.5

    public init(maxHistory: Int = 64) {
        self.maxHistory = max(1, maxHistory)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public var selectedElement: CaptureAnnotationItem? {
        guard let selectedID else { return nil }
        return elements.first { $0.id == selectedID }
    }

    /// Always derived from current elements so undo/redo/delete never drifts out of sync.
    public var nextStepNumber: Int {
        let maxStep = elements
            .filter { $0.tool == .stepNumber }
            .map(\.stepNumber)
            .max() ?? 0
        return maxStep + 1
    }

    public mutating func reset() {
        elements.removeAll()
        selectedID = nil
        undoStack.removeAll()
        redoStack.removeAll()
        activeMoveSnapshot = nil
        activeMoveElementID = nil
        activeMoveOriginalItem = nil
    }

    /// Replaces elements from a reopened project and clears history/selection so subsequent edits are undoable.
    public mutating func load(elements newElements: [CaptureAnnotationItem]) {
        elements = newElements
        selectedID = nil
        undoStack.removeAll()
        redoStack.removeAll()
        activeMoveSnapshot = nil
        activeMoveElementID = nil
        activeMoveOriginalItem = nil
    }

    public mutating func add(_ element: CaptureAnnotationItem) {
        pushUndoSnapshot()
        var item = element
        if item.tool == .stepNumber {
            item.stepNumber = nextStepNumber
        }
        elements.append(item)
        selectedID = item.id
    }

    public mutating func select(id: UUID?) {
        if let id, elements.contains(where: { $0.id == id }) {
            selectedID = id
        } else {
            selectedID = nil
        }
    }

    public mutating func clearAll() {
        guard !elements.isEmpty else { return }
        pushUndoSnapshot()
        elements.removeAll()
        selectedID = nil
    }

    @discardableResult
    public mutating func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(elements)
        elements = previous
        if let sid = selectedID, !elements.contains(where: { $0.id == sid }) {
            selectedID = nil
        }
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(elements)
        elements = next
        if let sid = selectedID, !elements.contains(where: { $0.id == sid }) {
            selectedID = nil
        }
        return true
    }

    @discardableResult
    public mutating func deleteSelected() -> Bool {
        guard let sid = selectedID,
              let idx = elements.firstIndex(where: { $0.id == sid }) else { return false }
        pushUndoSnapshot()
        elements.remove(at: idx)
        selectedID = nil
        return true
    }

    @discardableResult
    public mutating func duplicateSelected(offsetNormalized: CGFloat = 0.025) -> CaptureAnnotationItem? {
        guard let original = selectedElement else { return nil }
        pushUndoSnapshot()
        var copy = CaptureAnnotationItem(
            id: UUID(),
            tool: original.tool,
            start: original.start,
            end: original.end,
            colorHex: original.colorHex,
            strokeWidth: original.strokeWidth,
            stepNumber: original.tool == .stepNumber ? nextStepNumber : original.stepNumber,
            text: original.text
        )
        copy = copy.translated(dx: offsetNormalized, dy: offsetNormalized)
        elements.append(copy)
        selectedID = copy.id
        return copy
    }

    @discardableResult
    public mutating func bringSelectedToFront() -> Bool {
        guard let sid = selectedID,
              let idx = elements.firstIndex(where: { $0.id == sid }),
              idx < elements.count - 1 else { return false }
        pushUndoSnapshot()
        let item = elements.remove(at: idx)
        elements.append(item)
        return true
    }

    @discardableResult
    public mutating func sendSelectedToBack() -> Bool {
        guard let sid = selectedID,
              let idx = elements.firstIndex(where: { $0.id == sid }),
              idx > 0 else { return false }
        pushUndoSnapshot()
        let item = elements.remove(at: idx)
        elements.insert(item, at: 0)
        return true
    }

    @discardableResult
    public mutating func nudgeSelected(dxPixels: CGFloat, dyPixels: CGFloat, imageWidth: Int, imageHeight: Int) -> Bool {
        guard let sid = selectedID,
              let idx = elements.firstIndex(where: { $0.id == sid }) else { return false }
        let safeW = CGFloat(max(1, imageWidth))
        let safeH = CGFloat(max(1, imageHeight))
        let moved = elements[idx].translated(dx: dxPixels / safeW, dy: dyPixels / safeH)
        guard moved != elements[idx] else { return false }
        pushUndoSnapshot()
        elements[idx] = moved
        return true
    }

    @discardableResult
    public mutating func adjustSelectedStroke(delta: CGFloat) -> CGFloat? {
        guard let sid = selectedID,
              let idx = elements.firstIndex(where: { $0.id == sid }) else { return nil }
        let next = min(Self.maxStrokeWidth, max(Self.minStrokeWidth, elements[idx].strokeWidth + delta))
        guard abs(next - elements[idx].strokeWidth) > 0.001 else { return next }
        pushUndoSnapshot()
        elements[idx].strokeWidth = next
        return next
    }

    /// Begins a mouse drag-to-move session. A single undo snapshot is recorded only on `endMoveElement()`
    /// if the element actually moved from its starting position.
    @discardableResult
    public mutating func beginMoveElement(id: UUID) -> Bool {
        guard let item = elements.first(where: { $0.id == id }) else { return false }
        selectedID = id
        activeMoveSnapshot = elements
        activeMoveElementID = id
        activeMoveOriginalItem = item
        return true
    }

    /// Translates the actively dragged element relative to its position at `beginMoveElement(id:)`.
    @discardableResult
    public mutating func updateMoveElement(id: UUID, dxNormalized: CGFloat, dyNormalized: CGFloat) -> Bool {
        guard activeMoveElementID == id,
              let original = activeMoveOriginalItem,
              let idx = elements.firstIndex(where: { $0.id == id }) else { return false }
        let moved = original.translated(dx: dxNormalized, dy: dyNormalized)
        guard moved != elements[idx] else { return false }
        elements[idx] = moved
        return true
    }

    /// Finalizes the active drag-to-move session. Commits exactly one undo entry when the element moved.
    @discardableResult
    public mutating func endMoveElement() -> Bool {
        guard let snapshot = activeMoveSnapshot,
              let id = activeMoveElementID,
              let original = activeMoveOriginalItem else {
            activeMoveSnapshot = nil
            activeMoveElementID = nil
            activeMoveOriginalItem = nil
            return false
        }
        activeMoveSnapshot = nil
        activeMoveElementID = nil
        activeMoveOriginalItem = nil
        guard let current = elements.first(where: { $0.id == id }), current != original else {
            return false
        }
        undoStack.append(snapshot)
        if undoStack.count > maxHistory {
            undoStack.removeFirst(undoStack.count - maxHistory)
        }
        redoStack.removeAll()
        return true
    }

    /// Top-most hit-test in normalized 0...1 coordinates.
    public func hitTest(point: CGPoint, tolerance: CGFloat = 0.03) -> UUID? {
        for item in elements.reversed() {
            switch item.tool {
            case .arrow:
                if Self.distanceFromPoint(point, toSegmentStart: item.start, end: item.end) <= tolerance {
                    return item.id
                }
            case .stepNumber:
                let dist = hypot(point.x - item.start.x, point.y - item.start.y)
                if dist <= max(tolerance, 0.035) {
                    return item.id
                }
            case .textCallout:
                let rect = CGRect(
                    x: item.start.x - tolerance,
                    y: item.start.y - max(tolerance, 0.04),
                    width: max(0.14, CGFloat(max(4, item.text.count)) * 0.015) + tolerance * 2,
                    height: max(0.08, tolerance * 2.5)
                )
                if rect.contains(point) {
                    return item.id
                }
            case .highlighter, .mosaic, .blur:
                if item.normalizedRect.insetBy(dx: -tolerance * 0.5, dy: -tolerance * 0.5).contains(point) {
                    return item.id
                }
            case .pixelRuler:
                continue
            }
        }
        return nil
    }

    public func redactionRects(imageWidth: Int, imageHeight: Int) -> (pixelate: [CGRect], blur: [CGRect]) {
        let w = CGFloat(max(1, imageWidth))
        let h = CGFloat(max(1, imageHeight))
        var pix: [CGRect] = []
        var blur: [CGRect] = []
        for item in elements {
            let nr = item.normalizedRect
            let rect = CGRect(x: nr.origin.x * w, y: nr.origin.y * h, width: nr.width * w, height: nr.height * h)
            guard rect.width >= 2, rect.height >= 2 else { continue }
            if item.tool == .mosaic { pix.append(rect) }
            if item.tool == .blur { blur.append(rect) }
        }
        return (pix, blur)
    }

    private mutating func pushUndoSnapshot() {
        undoStack.append(elements)
        if undoStack.count > maxHistory {
            undoStack.removeFirst(undoStack.count - maxHistory)
        }
        redoStack.removeAll()
    }

    private static func distanceFromPoint(_ p: CGPoint, toSegmentStart a: CGPoint, end b: CGPoint) -> CGFloat {
        let abx = b.x - a.x
        let aby = b.y - a.y
        let lenSq = abx * abx + aby * aby
        guard lenSq > 1e-8 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * abx + (p.y - a.y) * aby) / lenSq))
        let projX = a.x + t * abx
        let projY = a.y + t * aby
        return hypot(p.x - projX, p.y - projY)
    }
}

// MARK: - Display Scale, Multi-Monitor Pin Geometry & Memory Budget

public enum CaptureDisplayGeometry {
    /// Maximum single edge sent to ScreenCaptureKit to prevent runaway backing store allocations.
    public static let maxCaptureEdgePixels: Int = 7680

    /// Computes exact pixel dimensions for a logical rect and monitor backing scale (1.0, 2.0, 1.5, etc.).
    public static func pixelDimensions(
        logicalWidth: CGFloat,
        logicalHeight: CGFloat,
        backingScale: CGFloat
    ) -> (width: Int, height: Int) {
        let safeScale = max(1.0, min(4.0, backingScale.isFinite ? backingScale : 1.0))
        let rawW = max(1.0, (logicalWidth.isFinite ? logicalWidth : 1.0) * safeScale)
        let rawH = max(1.0, (logicalHeight.isFinite ? logicalHeight : 1.0) * safeScale)
        let clampRatio = min(1.0, CGFloat(maxCaptureEdgePixels) / max(rawW, rawH))
        return (
            width: max(1, Int((rawW * clampRatio).rounded())),
            height: max(1, Int((rawH * clampRatio).rounded()))
        )
    }

    /// 1-based display index for `/usr/sbin/screencapture -D <index>`.
    public static func cliDisplayIndex(targetID: CGDirectDisplayID, activeDisplayIDs: [CGDirectDisplayID]) -> Int? {
        guard let idx = activeDisplayIDs.firstIndex(of: targetID) else { return nil }
        return idx + 1
    }

    /// Computes a clamped pinned-screenshot frame on the screen containing `preferredPoint` (or the first frame).
    public static func pinnedOverlayFrame(
        imageWidth: Int,
        imageHeight: Int,
        visibleFrames: [CGRect],
        preferredPoint: CGPoint?
    ) -> CGRect {
        let fallback = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let screen: CGRect
        if let pt = preferredPoint, let match = visibleFrames.first(where: { $0.contains(pt) }) {
            screen = match
        } else {
            screen = visibleFrames.first ?? fallback
        }

        let safeW = CGFloat(max(1, imageWidth))
        let safeH = CGFloat(max(1, imageHeight))
        let aspect = safeW / safeH
        let maxW = max(240, min(460, screen.width - 48))
        let maxH = max(160, min(380, screen.height - 96))

        var w = min(maxW, max(240, safeW * 0.5))
        var h = w / aspect
        if h > maxH {
            h = maxH
            w = max(200, min(maxW, h * aspect))
        }
        let totalH = h + 36
        let originX = max(screen.minX + 12, min(screen.maxX - w - 24, screen.maxX - w - 24))
        let originY = max(screen.minY + 12, min(screen.maxY - totalH - 40, screen.maxY - totalH - 40))
        return CGRect(x: originX, y: originY, width: w, height: totalH)
    }

    /// Computes downsampled thumbnail pixel size for gallery cards (avoids decoding full 5K PNGs into RAM).
    public static func thumbnailMaxPixelSize(targetPointWidth: CGFloat = 320, backingScale: CGFloat = 2.0) -> Int {
        let safeW = max(64, targetPointWidth)
        let safeScale = max(1.0, min(3.0, backingScale))
        return Int((safeW * safeScale).rounded())
    }

    /// Shared metrics for callout text badges used by both Canvas preview and CGContext PNG export.
    public static func calloutMetrics(text: String, scaleFactor: CGFloat, fallbackLabel: String) -> CaptureCalloutMetrics {
        let label = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallbackLabel : text
        let s = max(1.0, scaleFactor)
        let fontSize: CGFloat = 12 * s
        let estimatedTextWidth = label.reduce(CGFloat(0)) { acc, ch in
            acc + (ch.isASCII ? fontSize * 0.58 : fontSize * 0.96)
        }
        let width = max(54 * s, estimatedTextWidth + 20 * s)
        let height = 26 * s
        return CaptureCalloutMetrics(
            width: width,
            height: height,
            cornerRadius: 8 * s,
            fontSize: fontSize,
            label: label
        )
    }

    /// Converts an AppKit global rect (bottom-left origin relative to the primary display)
    /// into a CoreGraphics / ScreenCaptureKit global rect (top-left origin relative to the primary display).
    public static func globalTopLeftRect(fromAppKitRect appKitRect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
        let normalized = appKitRect.standardized
        let topY = primaryDisplayHeight - normalized.maxY
        return CGRect(x: normalized.minX, y: topY, width: normalized.width, height: normalized.height)
    }

    /// Converts a CoreGraphics / ScreenCaptureKit global rect (top-left origin)
    /// back into an AppKit global rect (bottom-left origin).
    public static func appKitRect(fromGlobalTopLeftRect topLeftRect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
        let normalized = topLeftRect.standardized
        let bottomY = primaryDisplayHeight - normalized.maxY
        return CGRect(x: normalized.minX, y: bottomY, width: normalized.width, height: normalized.height)
    }

    /// Converts a global top-left rect into a display-local `SCStreamConfiguration.sourceRect` (points, top-left origin).
    /// Returns nil when the rect does not intersect the display bounds by at least 1x1 point.
    public static func displayLocalSourceRect(globalTopLeftRect: CGRect, displayBounds: CGRect) -> CGRect? {
        let clipped = globalTopLeftRect.standardized.intersection(displayBounds)
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { return nil }
        return CGRect(
            x: clipped.origin.x - displayBounds.origin.x,
            y: clipped.origin.y - displayBounds.origin.y,
            width: clipped.width,
            height: clipped.height
        )
    }

    /// Places the compact scroll-capture status HUD outside the selected capture region
    /// so it never occludes content being stitched, clamped inside the display's visible frame.
    public static func scrollHUDFrame(
        selectionAppKitRect: CGRect,
        visibleFrames: [CGRect],
        hudSize: CGSize = CGSize(width: 348, height: 64),
        margin: CGFloat = 12
    ) -> CGRect {
        let fallback = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let center = CGPoint(x: selectionAppKitRect.midX, y: selectionAppKitRect.midY)
        let screen = visibleFrames.first(where: { $0.contains(center) })
            ?? visibleFrames.first(where: { $0.intersects(selectionAppKitRect) })
            ?? visibleFrames.first
            ?? fallback

        let w = min(hudSize.width, max(220, screen.width - margin * 2))
        let h = min(hudSize.height, max(48, screen.height - margin * 2))
        let x = max(screen.minX + margin, min(screen.maxX - w - margin, selectionAppKitRect.midX - w / 2))

        // Prefer directly above the selection (AppKit top = maxY), then below, then inside top edge as last resort.
        let aboveY = selectionAppKitRect.maxY + margin
        let belowY = selectionAppKitRect.minY - h - margin
        let y: CGFloat
        if aboveY + h <= screen.maxY - margin {
            y = aboveY
        } else if belowY >= screen.minY + margin {
            y = belowY
        } else {
            y = max(screen.minY + margin, min(screen.maxY - h - margin, screen.maxY - h - margin))
        }
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

// MARK: - Vault Retention Policy

public enum CaptureVaultPolicy {
    public static let defaultMaxRecords: Int = 24

    /// Splits records into kept (newest `maxCount`) and evicted (oldest overflow whose files should be removed).
    public static func partition(
        records: [CaptureRecord],
        maxCount: Int = defaultMaxRecords
    ) -> (kept: [CaptureRecord], evicted: [CaptureRecord]) {
        let limit = max(0, maxCount)
        guard records.count > limit else { return (records, []) }
        let kept = Array(records.prefix(limit))
        let evicted = Array(records.dropFirst(limit))
        return (kept, evicted)
    }
}

// MARK: - OCR Feedback Classification

public enum CaptureOCRFeedbackKind: String, Sendable, Equatable {
    case copiedText
    case barcodesOnly
    case empty
}

public enum CaptureOCRFeedback {
    public static func classify(_ result: OCRResult) -> CaptureOCRFeedbackKind {
        let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return .copiedText
        }
        if !result.barcodes.isEmpty {
            return .barcodesOnly
        }
        return .empty
    }

    public static func shouldCopyText(for result: OCRResult) -> Bool {
        classify(result) == .copiedText
    }
}
