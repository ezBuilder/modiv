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
        self.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = false
        self.appearance = NSAppearance(named: .darkAqua)
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false
        self.isFloatingPanel = true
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
