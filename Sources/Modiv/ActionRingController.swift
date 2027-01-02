import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// Controls the pointer-centered radial Action Ring overlay.
/// Triggers:
/// 1) Option (`⌥`) held while dragging files (auto-enabled only when Accessibility permission is granted).
/// 2) Unified entry via `QuickSurfaceRouter.shared.open(.actionRing(...))` (including `⌃⌥R`, Status Bar, Command Palette, and future N385 Notch Box).
@MainActor
final class ActionRingController: ObservableObject {
    static let shared = ActionRingController()

    private static let optionDragPrefKey = "modiv.actionRing.optionDragEnabled"

    @Published private(set) var isVisible: Bool = false
    @Published private(set) var lastStatusMessage: String?

    private let viewModel = ActionRingViewModel()
    private weak var host: PluginHost?
    private var tapToken: GlobalEventTapHub.SubscriptionToken?
    private var keyMonitor: Any?
    private var mouseClickOutsideMonitor: Any?
    private var openedViaOptionDrag: Bool = false
    private var anchorCenterScreen: CGPoint = .zero
    private let executionQueue = DispatchQueue(label: "com.modiv.actionring.exec", qos: .userInitiated)

    private init() {}

    func configure(host: PluginHost) {
        self.host = host
        installOptionDragTriggers()
    }

    func teardown() {
        dismiss()
        if let token = tapToken {
            GlobalEventTapHub.shared.unregister(token: token)
            tapToken = nil
        }
        removeLocalMonitors()
    }

    var isOptionDragEnabled: Bool {
        let trusted = AXIsProcessTrusted()
        let stored: Bool? = UserDefaults.standard.object(forKey: Self.optionDragPrefKey) as? Bool
        return ActionRingActivationPolicy.isOptionDragTriggerEnabled(
            accessibilityTrusted: trusted,
            userPreference: stored
        )
    }

    func setOptionDragEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.optionDragPrefKey)
    }

    // MARK: - Presentation

    func toggleAtPointer(explicitURLs: [URL]? = nil) {
        if isVisible {
            dismiss()
            return
        }
        let urls = explicitURLs ?? detectContextFileURLs()
        show(urls: urls, at: NSEvent.mouseLocation, viaOptionDrag: false)
    }

    func show(urls: [URL], at screenPoint: CGPoint, viaOptionDrag: Bool) {
        let resolved = ActionRingLogic.resolveContext(urls: urls)
        viewModel.context = resolved
        viewModel.selectedIndex = nil
        viewModel.lang = host?.resolvedLanguage ?? .ko
        viewModel.statusBanner = lastStatusMessage
        openedViaOptionDrag = viaOptionDrag
        isVisible = true

        let diameter = ActionRingGeometry.panelDiameter
        let size = CGSize(width: diameter, height: diameter)
        let screen = NSScreen.modivScreen(containing: screenPoint)
        let descriptor = screen?.modivDescriptor ?? FloatingScreenDescriptor(
            id: "display-main",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            backingScaleFactor: 2.0
        )

        let targetFrame: CGRect
        if !viaOptionDrag,
           let saved = FloatingPanelFrameStore.shared.loadClamped(
               surface: .actionRing,
               screen: descriptor,
               minSize: size,
               maxSize: size,
               margin: 12
           ) {
            targetFrame = saved
        } else {
            targetFrame = FloatingPanelGeometry.clampCentered(
                at: screenPoint,
                size: size,
                to: descriptor.visibleFrame,
                margin: 12,
                scale: descriptor.backingScaleFactor
            )
        }
        anchorCenterScreen = CGPoint(x: targetFrame.midX, y: targetFrame.midY)

        var ringPolicy = FloatingPanelPolicy.actionRing
        ringPolicy.activatesAppOnShow = !viaOptionDrag

        OverlayPanelManager.shared.show(
            slot: .actionRing,
            frame: targetFrame,
            activates: !viaOptionDrag,
            ignoresMouseEvents: false,
            policy: ringPolicy,
            onEscape: { [weak self] in self?.dismiss() },
            onFrameChanged: { [weak self] movedFrame in
                guard let self, self.isVisible else { return }
                self.anchorCenterScreen = CGPoint(x: movedFrame.midX, y: movedFrame.midY)
                let center = CGPoint(x: movedFrame.midX, y: movedFrame.midY)
                if let activeScreen = NSScreen.modivScreen(containing: center) {
                    FloatingPanelFrameStore.shared.save(
                        frame: movedFrame,
                        surface: .actionRing,
                        screenID: activeScreen.modivScreenID
                    )
                }
            }
        ) {
            ActionRingOverlayView(
                viewModel: self.viewModel,
                onSelectTool: { [weak self] tool in
                    self?.execute(tool: tool)
                },
                onHoverIndex: { [weak self] idx in
                    guard let self, self.viewModel.selectedIndex != idx else { return }
                    self.viewModel.selectedIndex = idx
                },
                onDismiss: { [weak self] in
                    self?.dismiss()
                }
            )
        }

        installActiveMonitors()
    }

    func dismiss() {
        guard isVisible else { return }
        isVisible = false
        openedViaOptionDrag = false
        viewModel.selectedIndex = nil
        removeLocalMonitors()
        OverlayPanelManager.shared.hide(slot: .actionRing)
    }

    // MARK: - Execution

    func execute(tool: ActionRingTool) {
        let urls = viewModel.context.urls
        let lang = host?.resolvedLanguage ?? .ko
        dismiss()

        // Windowless UI tools delegated to the unified router
        switch tool {
        case .captureArea:
            QuickSurfaceRouter.shared.runInstantAction(.captureArea)
            return
        case .quickOCR:
            QuickSurfaceRouter.shared.runInstantAction(.quickOCR)
            return
        case .purePaste:
            QuickSurfaceRouter.shared.runInstantAction(.togglePurePaste)
            return
        case .openPane:
            QuickSurfaceRouter.shared.open(.hubPane(focusedSuit: nil))
            return
        case .openDeck:
            QuickSurfaceRouter.shared.open(.hubDeck(frontSuit: nil, spread: false))
            return
        case .openPalette:
            QuickSurfaceRouter.shared.open(.commandPalette(initialQuery: ""))
            return
        default:
            break
        }

        // File tools executed off-main via existing brokers
        executionQueue.async { [weak self] in
            let outcome = ActionRingExecutor.shared.executeFileTool(tool, urls: urls)
            DispatchQueue.main.async {
                guard let self else { return }
                let toolTitle = L10n.t(tool.l10nKey, lang: lang)
                let msg = outcome.succeeded
                    ? L10n.tf("ring.status.done", lang: lang, toolTitle)
                    : L10n.tf("ring.status.failed", lang: lang, toolTitle)
                self.lastStatusMessage = msg
                self.viewModel.statusBanner = msg
                if outcome.succeeded, let firstOut = outcome.outputURLs.first, tool != .addToShelf, tool != .quickLook {
                    NSWorkspace.shared.activateFileViewerSelecting([firstOut])
                } else if outcome.succeeded, tool == .addToShelf {
                    QuickSurfaceRouter.shared.openNotchShelf()
                }
            }
        }
    }

    // MARK: - Option + Drag Gesture Tracking

    private func installOptionDragTriggers() {
        guard tapToken == nil else { return }
        let mask: CGEventMask =
            (1 << CGEventType.leftMouseDragged.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
            | (1 << CGEventType.mouseMoved.rawValue)

        tapToken = GlobalEventTapHub.shared.register(
            owner: "ActionRingController",
            eventsOfInterest: mask
        ) { [weak self] type, event in
            self?.handleGlobalEvent(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }
    }

    private nonisolated func handleGlobalEvent(type: CGEventType, event: CGEvent) {
        let flags = event.flags

        // Option + Drag trigger (safely gated by AX trust + user preference)
        if type == .leftMouseDragged, flags.contains(.maskAlternate) {
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isVisible, self.isOptionDragEnabled else { return }
                let dragged = self.readDragPasteboardURLs()
                guard !dragged.isEmpty else { return }
                self.show(urls: dragged, at: NSEvent.mouseLocation, viaOptionDrag: true)
            }
            return
        }

        // While open: track pointer direction smoothly
        if type == .mouseMoved || type == .leftMouseDragged {
            DispatchQueue.main.async { [weak self] in
                self?.updateSelectionFromMouseLocation(NSEvent.mouseLocation)
            }
            return
        }

        // Release mouse or Option key while opened via Option+Drag -> execute highlighted wedge
        if type == .leftMouseUp || (type == .flagsChanged && !flags.contains(.maskAlternate)) {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isVisible, self.openedViaOptionDrag else { return }
                if let idx = self.viewModel.selectedIndex,
                   idx >= 0,
                   idx < self.viewModel.context.tools.count {
                    self.execute(tool: self.viewModel.context.tools[idx])
                } else {
                    self.dismiss()
                }
            }
        }
    }

    private func liveRingCenter() -> CGPoint {
        if let frame = OverlayPanelManager.shared.currentFrame(for: .actionRing) {
            return CGPoint(x: frame.midX, y: frame.midY)
        }
        return anchorCenterScreen
    }

    private func updateSelectionFromMouseLocation(_ screenPoint: CGPoint) {
        guard isVisible else { return }
        let center = liveRingCenter()
        let dx = screenPoint.x - center.x
        let dy = -(screenPoint.y - center.y)
        let idx = ActionRingGeometry.selectedIndex(
            offset: CGVector(dx: dx, dy: dy),
            itemCount: viewModel.context.tools.count
        )
        if idx != viewModel.selectedIndex {
            viewModel.selectedIndex = idx
        }
    }

    private func installActiveMonitors() {
        removeLocalMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            if event.keyCode == 53 { // Esc
                self.dismiss()
                return nil
            }
            if event.keyCode == 36 || event.keyCode == 76 { // Return
                if let idx = self.viewModel.selectedIndex,
                   idx >= 0,
                   idx < self.viewModel.context.tools.count {
                    self.execute(tool: self.viewModel.context.tools[idx])
                    return nil
                }
            }
            if let chars = event.charactersIgnoringModifiers,
               chars.count == 1,
               let num = Int(chars),
               num >= 1,
               num <= self.viewModel.context.tools.count {
                self.execute(tool: self.viewModel.context.tools[num - 1])
                return nil
            }
            return event
        }
        mouseClickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.isVisible else { return }
                let pt = NSEvent.mouseLocation
                let center = self.liveRingCenter()
                let dist = hypot(pt.x - center.x, pt.y - center.y)
                if dist > ActionRingGeometry.panelDiameter / 2 + 8 {
                    self.dismiss()
                }
            }
        }
    }

    private func removeLocalMonitors() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let mouseClickOutsideMonitor {
            NSEvent.removeMonitor(mouseClickOutsideMonitor)
            self.mouseClickOutsideMonitor = nil
        }
    }

    // MARK: - File Detection

    private func readDragPasteboardURLs() -> [URL] {
        let pb = NSPasteboard(name: .drag)
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (pb.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
    }

    private func detectContextFileURLs() -> [URL] {
        let dragged = readDragPasteboardURLs()
        if !dragged.isEmpty { return dragged }

        let pb = NSPasteboard.general
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty {
            return urls
        }
        return []
    }
}
