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
        installGlobalShortcuts()
    }

    func teardown() {
        if let token = globalShortcutToken {
            GlobalEventTapHub.shared.unregister(token: token)
            globalShortcutToken = nil
        }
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
        switch action {
        case .captureArea:
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                _ = await NativeBrokerHub.shared.capture.captureInteractive(mode: .area)
            }

        case .quickOCR:
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.08) {
                _ = NativeBrokerHub.shared.capture.snapAndOCR(hideDesktop: false, joinLines: true)
            }

        case .togglePurePaste:
            let next = !NativeBrokerHub.shared.clipboard.purePasteDefault
            NativeBrokerHub.shared.clipboard.purePasteDefault = next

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
        guard globalShortcutToken == nil else { return }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
        globalShortcutToken = GlobalEventTapHub.shared.register(
            owner: "QuickSurfaceRouter",
            eventsOfInterest: mask
        ) { [weak self] type, event in
            guard type == .keyDown else { return Unmanaged.passUnretained(event) }
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            guard let action = QuickGlobalShortcutMatcher.match(keyCode: keyCode, flags: event.flags) else {
                return Unmanaged.passUnretained(event)
            }
            DispatchQueue.main.async {
                self?.runInstantAction(action)
            }
            return nil
        }
    }
}
