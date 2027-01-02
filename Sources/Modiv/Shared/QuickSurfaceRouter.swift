// Modiv — QuickSurfaceRouter
//
// Unified Entry & Instant-Action Router (Single Entry Point for N385).
// Consolidates entry into Action Ring, Pane, Deck, Status Bar Popover,
// Command Palette, and Windowless Instant Actions so that:
//   - Status Bar (`MenuBarPill.swift`)
//   - Action Ring (`ActionRingController.swift`)
//   - Pane / Deck (`MenuBarHubPanelController.swift`)
//   - Command Palette (`CommandPalette.swift`)
//   - Global Shortcuts (`⌃⌥R`, `⌃⌥P`, `⌃⌥L`, `⌃⌥Space`)
//   - Future Notch Box (`NotchFloatingPanelView` / `NotchShelfBroker`, N385)
// all attach to this single routing surface without duplicating entry logic.

import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

@MainActor
final class QuickSurfaceRouter: ObservableObject {
    static let shared = QuickSurfaceRouter()

    private weak var host: PluginHost?
    private weak var appState: ModivAppState?
    private var onOpenMainHub: ((String?) -> Void)?
    private var onTogglePalette: ((String) -> Void)?
    private var onToggleStatusBarPopover: (() -> Void)?

    private var globalShortcutToken: GlobalEventTapHub.SubscriptionToken?
    private var carbonHotKeyActions: [UInt32: QuickInstantAction] = [:]
    private(set) var lastCaptureOutput: CaptureOutput?
    private(set) var lastOCRResult: [String: Any]?
    private(set) var lastInstantActionSequence: Int = 0

    var registeredCarbonHotKeyCount: Int {
        CarbonGlobalHotKeyManager.shared.registeredIDs.count
    }

    private init() {}

    /// Configures the unified router once during app launch.
    func configure(
        host: PluginHost,
        appState: ModivAppState,
        onOpenMainHub: @escaping (String?) -> Void,
        onTogglePalette: @escaping (String) -> Void,
        onToggleStatusBarPopover: @escaping () -> Void
    ) {
        self.host = host
        self.appState = appState
        self.onOpenMainHub = onOpenMainHub
        self.onTogglePalette = onTogglePalette
        self.onToggleStatusBarPopover = onToggleStatusBarPopover

        MenuBarHubPanelController.shared.configure(host: host)
        ActionRingController.shared.configure(host: host)
        NotchOverlayController.shared.activateShortcuts(lang: host.resolvedLanguage)
        installGlobalShortcuts()
    }

    func teardown() {
        for id in carbonHotKeyActions.keys {
            CarbonGlobalHotKeyManager.shared.unregister(id: id)
        }
        carbonHotKeyActions.removeAll()
        if let token = globalShortcutToken {
            GlobalEventTapHub.shared.unregister(token: token)
            globalShortcutToken = nil
        }
        NotchOverlayController.shared.deactivateShortcuts()
        MenuBarHubPanelController.shared.dismiss()
        ActionRingController.shared.teardown()
    }

    // MARK: - Unified Destination Routing

    func open(_ destination: QuickSurfaceDestination) {
        switch destination {
        case .actionRing(let urls):
            MenuBarHubPanelController.shared.dismiss()
            ActionRingController.shared.toggleAtPointer(explicitURLs: urls)

        case .hubPane(let focusedSuit):
            ActionRingController.shared.dismiss()
            MenuBarHubPanelController.shared.toggle(style: .pane, focusedSuit: focusedSuit, spread: false)

        case .hubDeck(let frontSuit, let spread):
            ActionRingController.shared.dismiss()
            MenuBarHubPanelController.shared.toggle(style: .deck, focusedSuit: frontSuit, spread: spread)

        case .statusBarPopover:
            ActionRingController.shared.dismiss()
            MenuBarHubPanelController.shared.dismiss()
            onToggleStatusBarPopover?()

        case .commandPalette(let initialQuery):
            ActionRingController.shared.dismiss()
            MenuBarHubPanelController.shared.dismiss()
            onTogglePalette?(initialQuery)

        case .mainHub(let pluginID):
            ActionRingController.shared.dismiss()
            MenuBarHubPanelController.shared.dismiss()
            if let pluginID {
                appState?.activePluginID = pluginID
            }
            onOpenMainHub?(pluginID)
        }
    }

    /// Opens the Notch Shelf overlay (for Action Ring's "Add to Shelf" feedback or future N385 triggers).
    func openNotchShelf() {
        let lang = host?.resolvedLanguage ?? .ko
        NotchOverlayController.shared.showExpanded(lang: lang, mode: .shelf)
    }

    // MARK: - Windowless Instant Actions

    func runInstantAction(_ action: QuickInstantAction) {
        lastInstantActionSequence += 1
        switch action {
        case .captureArea:
            lastCaptureOutput = nil
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                let output = await NativeBrokerHub.shared.capture.captureInteractive(mode: .area)
                self.lastCaptureOutput = output
            }

        case .quickOCR:
            lastOCRResult = nil
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.08) {
                let res = NativeBrokerHub.shared.capture.snapAndOCR(hideDesktop: false, joinLines: true)
                DispatchQueue.main.async {
                    self.lastOCRResult = res
                }
            }

        case .togglePurePaste:
            if let host {
                host.togglePurePaste()
                NativeBrokerHub.shared.clipboard.purePasteDefault = host.purePasteEnabled
            } else {
                let next = !NativeBrokerHub.shared.clipboard.purePasteDefault
                NativeBrokerHub.shared.clipboard.purePasteDefault = next
            }

        case .toggleKeepAwake:
            _ = NativeBrokerHub.shared.system.toggle(key: "keep_awake")

        case .toggleHideDesktop:
            _ = NativeBrokerHub.shared.system.toggle(key: "hide_desktop")

        case .toggleDarkMode:
            _ = NativeBrokerHub.shared.system.toggle(key: "dark_mode")

        case .openRing:
            open(.actionRing(urls: nil))

        case .openPane:
            open(.hubPane(focusedSuit: nil))

        case .openDeck:
            open(.hubDeck(frontSuit: nil, spread: false))

        case .openPalette:
            open(.commandPalette(initialQuery: ""))
        }
    }

    // MARK: - Global Shortcuts (⌃⌥R / ⌃⌥P / ⌃⌥L / ⌃⌥Space)

    private func installGlobalShortcuts() {
        let bindings: [(id: UInt32, keyCode: Int64, action: QuickInstantAction)] = [
            (1, QuickGlobalShortcutMatcher.keyCodeR, .openRing),
            (2, QuickGlobalShortcutMatcher.keyCodeP, .openPane),
            (3, QuickGlobalShortcutMatcher.keyCodeL, .openDeck),
            (4, QuickGlobalShortcutMatcher.keyCodeSpace, .openPalette)
        ]

        // Primary: Carbon RegisterEventHotKey (works without Accessibility permission and across all apps).
        var fallbackActions: Set<QuickInstantAction> = []
        for binding in bindings {
            let spec = CarbonHotKeySpec(
                id: binding.id,
                keyCode: UInt32(binding.keyCode),
                carbonModifiers: CarbonHotKeySpec.controlOptionModifiers
            )
            let ok = CarbonGlobalHotKeyManager.shared.register(spec) { [weak self] in
                self?.runInstantAction(binding.action)
            }
            if ok {
                carbonHotKeyActions[binding.id] = binding.action
            } else {
                fallbackActions.insert(binding.action)
            }
        }

        // Fallback: only intercept via GlobalEventTapHub for shortcuts where Carbon registration failed,
        // preventing any double-trigger when both Carbon and CGEventTap are active.
        if let existing = globalShortcutToken {
            GlobalEventTapHub.shared.unregister(token: existing)
            globalShortcutToken = nil
        }
        guard !fallbackActions.isEmpty else { return }

        let fallbackSnapshot = fallbackActions
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
        globalShortcutToken = GlobalEventTapHub.shared.register(
            owner: "QuickSurfaceRouter",
            eventsOfInterest: mask,
            priority: 70
        ) { [weak self] type, event in
            guard type == .keyDown else { return Unmanaged.passUnretained(event) }
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            guard let action = QuickGlobalShortcutMatcher.match(keyCode: keyCode, flags: event.flags),
                  fallbackSnapshot.contains(action) else {
                return Unmanaged.passUnretained(event)
            }
            DispatchQueue.main.async {
                self?.runInstantAction(action)
            }
            return nil
        }
    }
}
