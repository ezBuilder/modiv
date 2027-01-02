import AppKit
import SwiftUI

/// Continuous top-anchored notch silhouette: concave top flares that merge smoothly into the
/// display's top edge (or physical camera housing) paired with convex bottom corners.
/// Both radii are animatable so spring transitions between collapsed, hover-peek, drag-receive,
/// compact HUD, and expanded states morph as a single surface.
struct ModivNotchSurfaceShape: Shape {
    var bottomRadius: CGFloat
    var flareRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, flareRadius) }
        set {
            bottomRadius = newValue.first
            flareRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let flare = max(0, min(flareRadius, rect.width / 4.0, rect.height / 2.0))
        let bodyLeading = rect.minX + flare
        let bodyTrailing = rect.maxX - flare
        let bodyWidth = max(0, bodyTrailing - bodyLeading)
        let bottom = max(0, min(bottomRadius, bodyWidth / 2.0, rect.height - flare))

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))

        // Concave leading flare tangent to the top screen edge and the left vertical edge.
        path.addQuadCurve(
            to: CGPoint(x: bodyLeading, y: rect.minY + flare),
            control: CGPoint(x: bodyLeading, y: rect.minY)
        )

        path.addLine(to: CGPoint(x: bodyLeading, y: rect.maxY - bottom))
        path.addQuadCurve(
            to: CGPoint(x: bodyLeading + bottom, y: rect.maxY),
            control: CGPoint(x: bodyLeading, y: rect.maxY)
        )

        path.addLine(to: CGPoint(x: bodyTrailing - bottom, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: bodyTrailing, y: rect.maxY - bottom),
            control: CGPoint(x: bodyTrailing, y: rect.maxY)
        )

        path.addLine(to: CGPoint(x: bodyTrailing, y: rect.minY + flare))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: bodyTrailing, y: rect.minY)
        )

        path.closeSubpath()
        return path
    }
}

/// Dedicated menu-bar-overlapping borderless NSPanel for the Modiv Notch Box.
///
/// Overrides `constrainFrameRect(_:to:)` so AppKit never pushes the panel below
/// `screen.visibleFrame.maxY` (preventing menu-bar clipping), and renders above `.statusBar`
/// so both hardware-notch wings and external-monitor virtual notches sit flush with `screen.frame.maxY`.
@MainActor
final class NotchSurfacePanel: NSPanel {
    var allowBecomeKey: Bool = false
    var onEscape: (() -> Void)?

    init(contentRect: CGRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.title = "Modiv.notchSurface"
        self.isFloatingPanel = true
        self.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = false
        self.appearance = NSAppearance(named: .darkAqua)
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false
        self.isMovable = false
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .stationary,
            .fullScreenAuxiliary,
            .ignoresCycle
        ]
    }

    override var canBecomeKey: Bool { allowBecomeKey }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Never clamp top edge to visibleFrame.maxY — the notch surface must sit flush at screen.frame.maxY.
        frameRect
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

/// NSHostingView subclass for the non-activating Notch Surface Panel.
///
/// 1. Returns `true` from `acceptsFirstMouse(for:)` so clicking the hover pill or any expanded
///    tab/button fires on the very first click even when another app (e.g. Finder) is frontmost.
/// 2. Implements AppKit `NSDraggingDestination` for `.fileURL` so real Finder file drags land
///    reliably on the non-activating panel without requiring the app to become active first.
@MainActor
final class NotchFirstMouseHostingView<Content: View>: NSHostingView<Content> {
    var onFileURLsDropped: (([URL]) -> Bool)?
    var onDragHoverChanged: ((Bool) -> Void)?

    required init(rootView: Content) {
        super.init(rootView: rootView)
        registerForDraggedTypes([.fileURL, .URL, .string])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override var mouseDownCanMoveWindow: Bool {
        false
    }

    private func extractFileURLs(from sender: NSDraggingInfo) -> [URL] {
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty {
            return urls.filter(\.isFileURL)
        }
        if let items = pb.pasteboardItems {
            let parsed = items.compactMap { item -> URL? in
                guard let str = item.string(forType: .fileURL) else { return nil }
                return URL(string: str)
            }.filter(\.isFileURL)
            if !parsed.isEmpty { return parsed }
        }
        return []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = extractFileURLs(from: sender)
        if !urls.isEmpty {
            onDragHoverChanged?(true)
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = extractFileURLs(from: sender)
        if !urls.isEmpty {
            return .copy
        }
        return super.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragHoverChanged?(false)
        super.draggingExited(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDragHoverChanged?(false)
        let urls = extractFileURLs(from: sender)
        if !urls.isEmpty, let onFileURLsDropped {
            return onFileURLsDropped(urls)
        }
        return super.performDragOperation(sender)
    }
}
