import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// Controls the pointer-centered radial Action Ring overlay backed by `ActionRingPluginRegistry`.
/// Triggers:
/// 1) Configurable drag-modifier hold while dragging files (with hold threshold & deadzone-cancel to avoid Finder Option-copy conflict).
/// 2) Unified entry via `QuickSurfaceRouter.shared.open(.actionRing(...))` (`⌃⌥R`, Status Bar, Command Palette).
@MainActor
final class ActionRingController: ObservableObject {
    static let shared = ActionRingController()

    private static let optionDragPrefKey = "modiv.actionRing.optionDragEnabled"
    /// Minimum drag-with-modifier hold duration before opening the Ring so quick Finder Option-copy drags are unaffected.
    private static let dragHoldThresholdSeconds: TimeInterval = 0.16

    @Published private(set) var isVisible: Bool = false
    @Published private(set) var lastStatusMessage: String?
    @Published private(set) var lastPluginResult: ActionRingPluginResult?
    @Published private(set) var executionSequence: Int = 0
    @Published private(set) var lastEntryTrigger: ActionRingEntryTrigger = .programmatic

    var suppressFinderRevealForTesting: Bool = false
    var suppressCompletionCardForTesting: Bool = false
    var pluginResolver: ([URL]) -> ActionRingContext = { ActionRingLogic.resolveContext(urls: $0) }
    var defaultPlacementMode: ActionRingPlacementMode = .rememberedOrCursor
    var currentPlugins: [ActionRingPluginDescriptor] { viewModel.context.plugins }
    var selectedIndex: Int? { viewModel.selectedIndex }

    private let viewModel = ActionRingViewModel()
    private weak var host: PluginHost?
    private var tapToken: GlobalEventTapHub.SubscriptionToken?
    private var keyMonitor: Any?
    private var mouseClickOutsideMonitor: Any?
    private var openedViaOptionDrag: Bool = false
    private var dragHoldStartTime: Date?
    private var anchorCenterScreen: CGPoint = .zero
    private var lastMouseLocationForHover: CGPoint?
    private let executionQueue = DispatchQueue(label: "com.modiv.actionring.exec", qos: .userInitiated)

    private init() {}

    func configure(host: PluginHost) {
        self.host = host
        installOptionDragTriggers()
    }

    func teardown() {
        dismiss()
        ActionRingCompletionCardController.shared.dismiss()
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

    func toggleAtPointer(
        explicitURLs: [URL]? = nil,
        trigger: ActionRingEntryTrigger = .shortcut,
        placement: ActionRingPlacementMode? = nil
    ) {
        if isVisible {
            dismiss()
            return
        }
        let urls = explicitURLs ?? detectContextFileURLs()
        show(urls: urls, at: NSEvent.mouseLocation, trigger: trigger, placement: placement ?? .cursorCentered)
    }

    func show(urls: [URL], at screenPoint: CGPoint, viaOptionDrag: Bool) {
        show(
            urls: urls,
            at: screenPoint,
            trigger: viaOptionDrag ? .optionDrag : .programmatic,
            placement: viaOptionDrag ? .cursorCentered : defaultPlacementMode
        )
    }

    func show(
        urls: [URL],
        at screenPoint: CGPoint,
        trigger: ActionRingEntryTrigger,
        placement: ActionRingPlacementMode
    ) {
        ActionRingCompletionCardController.shared.dismiss()
        MenuBarHubPanelController.shared.dismiss()
        let viaOptionDrag = (trigger == .optionDrag)
        let resolved = pluginResolver(urls)
        viewModel.context = resolved
        viewModel.selectedIndex = nil
        lastMouseLocationForHover = NSEvent.mouseLocation
        viewModel.lang = host?.resolvedLanguage ?? .ko
        viewModel.statusBanner = lastStatusMessage
        openedViaOptionDrag = viaOptionDrag
        lastEntryTrigger = trigger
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
        if placement == .rememberedOrCursor,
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
                onSelectPlugin: { [weak self] plugin in
                    self?.execute(plugin: plugin)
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
        dragHoldStartTime = nil
        lastMouseLocationForHover = nil
        viewModel.selectedIndex = nil
        removeLocalMonitors()
        OverlayPanelManager.shared.hide(slot: .actionRing)
    }

    @discardableResult
    func performUndoForLastResult() -> Bool {
        guard let record = lastPluginResult?.undoRecord else { return false }
        return ActionRingPluginRegistry.shared.undo(record: record)
    }

    // MARK: - Plugin Execution

    func execute(plugin: ActionRingPluginDescriptor) {
        let urls = viewModel.context.urls
        let dominantKind = viewModel.context.dominantKind
        let lang = host?.resolvedLanguage ?? .ko
        let cardAnchor = anchorCenterScreen
        dismiss()

        let allowReveal = !suppressFinderRevealForTesting
        let suppressCard = suppressCompletionCardForTesting

        // Starter / UI-routed plugins execute on MainActor through QuickSurfaceRouter
        if !plugin.requiresFiles {
            let result = executeStarterUIAction(pluginID: plugin.id, urls: urls)
            completePluginExecution(
                plugin: plugin,
                result: result,
                lang: lang,
                cardAnchor: cardAnchor,
                suppressCard: suppressCard
            )
            return
        }

        // File plugins run off-main via ActionRingPluginRegistry
        executionQueue.async { [weak self] in
            let result = ActionRingExecutor.shared.executePlugin(
                id: plugin.id,
                urls: urls,
                dominantKind: dominantKind,
                revealInFinder: allowReveal
            )
            DispatchQueue.main.async {
                guard let self else { return }
                self.completePluginExecution(
                    plugin: plugin,
                    result: result,
                    lang: lang,
                    cardAnchor: cardAnchor,
                    suppressCard: suppressCard
                )
                if result.succeeded, plugin.id == "luma.file.float_shelf", !self.suppressFinderRevealForTesting {
                    QuickSurfaceRouter.shared.openNotchShelf()
                }
            }
        }
    }

    private func completePluginExecution(
        plugin: ActionRingPluginDescriptor,
        result: ActionRingPluginResult,
        lang: ResolvedLanguage,
        cardAnchor: CGPoint,
        suppressCard: Bool
    ) {
        let translated = L10n.t(plugin.titleKey, lang: lang)
        let title = translated == plugin.titleKey ? plugin.fallbackTitle : translated
        let msg = result.succeeded
            ? L10n.tf("ring.status.done", lang: lang, title)
            : L10n.tf("ring.status.failed", lang: lang, title)
        lastStatusMessage = msg
        viewModel.statusBanner = msg
        lastPluginResult = result
        executionSequence += 1

        if !suppressCard && (plugin.requiresFiles || !result.succeeded) {
            ActionRingCompletionCardController.shared.show(
                result: result,
                lang: lang,
                near: cardAnchor,
                onUndo: { record in
                    ActionRingPluginRegistry.shared.undo(record: record)
                }
            )
        }
    }

    private func executeStarterUIAction(pluginID: String, urls: [URL]) -> ActionRingPluginResult {
        switch pluginID {
        case "luma.starter.screenshot":
            QuickSurfaceRouter.shared.runInstantAction(.captureArea)
            return ActionRingPluginResult(pluginID: pluginID, succeeded: true, summary: "Screenshot started", canRevealInFinder: false)
        case "luma.starter.clipboard":
            QuickSurfaceRouter.shared.open(.mainHub(pluginID: "clipboard"))
            return ActionRingPluginResult(pluginID: pluginID, succeeded: true, summary: "Opened Clipboard", canRevealInFinder: false)
        case "luma.starter.keep_awake":
            let r = NativeBrokerHub.shared.system.toggle(key: "keep_awake")
            let ok = (r["ok"] as? Bool) ?? true
            let active = (r["keep_awake"] as? Bool) ?? false
            return ActionRingPluginResult(pluginID: pluginID, succeeded: ok, summary: active ? "Keep Awake On" : "Keep Awake Off", canRevealInFinder: false)
        case "luma.starter.dark_mode":
            let r = NativeBrokerHub.shared.system.toggle(key: "dark_mode")
            let ok = (r["ok"] as? Bool) ?? true
            let active = (r["dark_mode"] as? Bool) ?? false
            return ActionRingPluginResult(pluginID: pluginID, succeeded: ok, summary: active ? "Dark Mode On" : "Light Mode On", canRevealInFinder: false)
        case "luma.starter.mute":
            let muted = AudioBroker.shared.toggleMute()
            return ActionRingPluginResult(pluginID: pluginID, succeeded: true, summary: muted ? "Muted" : "Unmuted", canRevealInFinder: false)
        case "luma.starter.pick_color":
            QuickSurfaceRouter.shared.open(.mainHub(pluginID: "colorpicker"))
            return ActionRingPluginResult(pluginID: pluginID, succeeded: true, summary: "Opened Color Picker", canRevealInFinder: false)
        case "modiv.starter.quick_ocr":
            QuickSurfaceRouter.shared.runInstantAction(.quickOCR)
            return ActionRingPluginResult(pluginID: pluginID, succeeded: true, summary: "Screen OCR started", canRevealInFinder: false)
        case "modiv.starter.pure_paste":
            QuickSurfaceRouter.shared.runInstantAction(.togglePurePaste)
            return ActionRingPluginResult(pluginID: pluginID, succeeded: true, summary: "Toggled Pure Paste", canRevealInFinder: false)
        case "modiv.starter.open_pane":
            QuickSurfaceRouter.shared.open(.hubPane(focusedSuit: nil))
            return ActionRingPluginResult(pluginID: pluginID, succeeded: true, summary: "Opened Pane", canRevealInFinder: false)
        case "modiv.starter.open_deck":
            QuickSurfaceRouter.shared.open(.hubDeck(frontSuit: nil, spread: false))
            return ActionRingPluginResult(pluginID: pluginID, succeeded: true, summary: "Opened Deck", canRevealInFinder: false)
        case "modiv.starter.open_palette":
            QuickSurfaceRouter.shared.open(.commandPalette(initialQuery: ""))
            return ActionRingPluginResult(pluginID: pluginID, succeeded: true, summary: "Opened Command Palette", canRevealInFinder: false)
        default:
            return ActionRingExecutor.shared.executePlugin(id: pluginID, urls: urls, dominantKind: ActionRingFileKind.none, revealInFinder: false)
        }
    }

    // MARK: - Drag + Modifier Gesture Tracking (Finder Option-Copy Conflict Safe)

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
        let dragModifier = ActionRingPluginRegistry.shared.dragTriggerModifier
        let modifierMatches = dragModifier.matches(flags: flags)

        // Drag + configured modifier trigger (gated by AX trust, user preference, and hold threshold)
        if type == .leftMouseDragged {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.isVisible {
                    self.updateSelectionFromMouseLocation(NSEvent.mouseLocation)
                    return
                }
                guard self.isOptionDragEnabled else { return }
                if !modifierMatches {
                    self.dragHoldStartTime = nil
                    return
                }
                let now = Date()
                if let start = self.dragHoldStartTime {
                    guard now.timeIntervalSince(start) >= Self.dragHoldThresholdSeconds else { return }
                } else {
                    self.dragHoldStartTime = now
                    return
                }
                let dragged = self.readDragPasteboardURLs()
                guard !dragged.isEmpty else { return }
                self.dragHoldStartTime = nil
                self.show(urls: dragged, at: NSEvent.mouseLocation, viaOptionDrag: true)
            }
            return
        }

        // While open: track pointer direction smoothly (ignore stationary jitter so keyboard nav is preserved)
        if type == .mouseMoved {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isVisible else { return }
                let loc = NSEvent.mouseLocation
                if let last = self.lastMouseLocationForHover,
                   hypot(loc.x - last.x, loc.y - last.y) < 2.0 {
                    return
                }
                self.lastMouseLocationForHover = loc
                self.updateSelectionFromMouseLocation(loc)
            }
            return
        }

        // Release mouse or trigger modifier while opened via Drag -> execute highlighted wedge,
        // or silently cancel if pointer is inside center deadzone (preserving Finder's Option-copy drag).
        if type == .leftMouseUp || (type == .flagsChanged && !modifierMatches) {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.dragHoldStartTime = nil
                guard self.isVisible, self.openedViaOptionDrag else { return }
                if let idx = self.viewModel.selectedIndex,
                   idx >= 0,
                   idx < self.viewModel.context.plugins.count {
                    self.execute(plugin: self.viewModel.context.plugins[idx])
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
            itemCount: viewModel.context.plugins.count
        )
        if idx != viewModel.selectedIndex {
            viewModel.selectedIndex = idx
        }
    }

    private func installActiveMonitors() {
        removeLocalMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            let mods = event.modifierFlags.intersection([.command, .control, .option])
            guard mods.isEmpty else { return event }
            let count = self.viewModel.context.plugins.count

            switch event.keyCode {
            case 53: // Esc
                self.dismiss()
                return nil
            case 124, 125: // Right Arrow, Down Arrow -> clockwise next
                guard count > 0 else { return nil }
                if let cur = self.viewModel.selectedIndex {
                    self.viewModel.selectedIndex = (cur + 1) % count
                } else {
                    self.viewModel.selectedIndex = 0
                }
                return nil
            case 123, 126: // Left Arrow, Up Arrow -> counter-clockwise previous
                guard count > 0 else { return nil }
                if let cur = self.viewModel.selectedIndex {
                    self.viewModel.selectedIndex = (cur - 1 + count) % count
                } else {
                    self.viewModel.selectedIndex = count - 1
                }
                return nil
            case 36, 76: // Return / Enter
                if let idx = self.viewModel.selectedIndex, idx >= 0, idx < count {
                    self.execute(plugin: self.viewModel.context.plugins[idx])
                    return nil
                }
            default:
                break
            }

            if let chars = event.charactersIgnoringModifiers,
               chars.count == 1,
               let num = Int(chars),
               num >= 1,
               num <= count {
                self.execute(plugin: self.viewModel.context.plugins[num - 1])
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
