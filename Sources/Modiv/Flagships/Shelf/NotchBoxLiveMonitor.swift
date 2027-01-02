import AppKit
import ModivBrokers

/// Event-driven global + local pointer monitor for the Modiv Notch Box.
/// Works without requiring Accessibility permission (uses `NSEvent.addGlobalMonitorForEvents`),
/// consumes 0% CPU when idle, and pauses cleanly on display sleep.
@MainActor
final class NotchBoxLiveMonitor {
    struct Callbacks {
        var isEnabled: () -> Bool
        var currentPhase: () -> NotchBoxPhase
        var currentPanelFrame: () -> CGRect?
        var displayScope: () -> NotchDisplayScope
        var hoverGuardPt: () -> CGFloat
        var onEnterTopBand: (_ depthFromTop: CGFloat, _ notchHeight: CGFloat, _ isDragging: Bool) -> Void
        var onLeaveHitZone: (_ isDragging: Bool) -> Void
        var onReenterHitZone: () -> Void
        var onDragEnded: () -> Void
    }

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var callbacks: Callbacks?
    private var isSleeping: Bool = false
    private var wasInsideHitZone: Bool = false
    private var lastEvalTimestamp: TimeInterval = 0

    func start(callbacks: Callbacks) {
        stop()
        self.callbacks = callbacks
        self.wasInsideHitZone = false

        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseUp]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            let eventType = event.type
            let isDragging = (eventType == .leftMouseDragged)
            Task { @MainActor [weak self] in
                self?.processPointerEvent(type: eventType, isDragging: isDragging)
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            let eventType = event.type
            let isDragging = (eventType == .leftMouseDragged)
            self?.processPointerEvent(type: eventType, isDragging: isDragging)
            return event
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        sleepObserver = wsCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isSleeping = true
            }
        }
        wakeObserver = wsCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isSleeping = false
            }
        }
    }

    func stop() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        let wsCenter = NSWorkspace.shared.notificationCenter
        if let sleepObserver {
            wsCenter.removeObserver(sleepObserver)
            self.sleepObserver = nil
        }
        if let wakeObserver {
            wsCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        callbacks = nil
        wasInsideHitZone = false
    }

    /// Directly evaluates a screen point (also callable from automated CGEvent / diagnostic harnesses).
    func evaluate(point: CGPoint, isDragging: Bool, isMouseUp: Bool = false) {
        guard !isSleeping, let cb = callbacks else { return }

        if isMouseUp {
            cb.onDragEnded()
            return
        }

        let phase = cb.currentPhase()
        if !cb.isEnabled() && !isDragging && phase == .idlePill {
            return
        }

        let screens = NotchBoxGeometry.liveScreens()
        guard let screen = resolveScreen(for: point, screens: screens, scope: cb.displayScope()) else {
            if wasInsideHitZone {
                wasInsideHitZone = false
                cb.onLeaveHitZone(isDragging)
            }
            return
        }

        let hit = NotchBoxGeometry.hitTestTopBand(
            point: point,
            screen: screen,
            guardPt: cb.hoverGuardPt(),
            isDragging: isDragging
        )

        if phase == .idlePill || phase == .compactHUD {
            if hit.isInside {
                if !wasInsideHitZone {
                    wasInsideHitZone = true
                    cb.onEnterTopBand(hit.depthFromTop, hit.notchHeight, isDragging)
                }
            } else if wasInsideHitZone {
                wasInsideHitZone = false
                cb.onLeaveHitZone(isDragging)
            }
        } else {
            let panelExpandedHit: Bool
            if let panelFrame = cb.currentPanelFrame() {
                panelExpandedHit = panelFrame.insetBy(dx: -10, dy: -10).contains(point)
            } else {
                panelExpandedHit = false
            }
            let insideActiveSurface = hit.isInside || panelExpandedHit
            if insideActiveSurface {
                if !wasInsideHitZone {
                    wasInsideHitZone = true
                    cb.onReenterHitZone()
                }
            } else if wasInsideHitZone || phase == .hoverPeek || phase == .expanded || phase == .dragReceive {
                wasInsideHitZone = false
                cb.onLeaveHitZone(isDragging)
            }
        }
    }

    private func processPointerEvent(type: NSEvent.EventType, isDragging: Bool) {
        let now = CFAbsoluteTimeGetCurrent()
        if type != .leftMouseUp && (now - lastEvalTimestamp) < 0.016 {
            return
        }
        lastEvalTimestamp = now
        let location = NSEvent.mouseLocation
        evaluate(point: location, isDragging: isDragging, isMouseUp: type == .leftMouseUp)
    }

    private func resolveScreen(
        for point: CGPoint,
        screens: [NotchBoxScreenInfo],
        scope: NotchDisplayScope
    ) -> NotchBoxScreenInfo? {
        guard !screens.isEmpty else { return nil }
        switch scope {
        case .builtInNotchOnly:
            guard let notch = screens.first(where: { $0.hasNotch && $0.isBuiltIn }) ?? screens.first(where: { $0.hasNotch }) else {
                return nil
            }
            return notch.frame.contains(point) ? notch : nil
        case .pointerScreen, .allDisplays:
            return screens.first(where: { $0.frame.contains(point) })
        }
    }
}
