// Modiv — MenuBarHubPanelController
//
// Standalone borderless floating controller for the Pane & Deck spatial hub.
// Backed by OverlayPanelManager (.menuBarHub) so users can inspect system vitals,
// hidden menu bar icons, culprit apps, and immediate actions without entering the main window.
// Strictly preserves 0-Polling (vitals & icon snapshots are captured on demand only).

import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

@MainActor
final class MenuBarHubPanelViewModel: ObservableObject {
    @Published var hubState: MenuBarHubState
    @Published var icons: [MenuBarHubIconItem] = []
    @Published var vitals: MenuBarHubVitalsSnapshot = MenuBarHubVitalsSnapshot.captureOnDemand(
        rightSafeWidth: 260,
        includeNetworkThroughput: false
    )
    @Published var lang: ResolvedLanguage = .ko

    let audio = MenuBarHubAudio()

    init(style: MenuBarHubStyle = .pane) {
        self.hubState = MenuBarHubState(style: style)
    }

    func refreshOnDemand(includeNetwork: Bool) {
        vitals = MenuBarHubVitalsSnapshot.captureOnDemand(
            rightSafeWidth: 260,
            includeNetworkThroughput: includeNetwork
        )
        let analysis = MenuBarManagerBroker.shared.analyzeMenuBar()
        icons = analysis.items
            .filter { $0.section == .hidden || $0.section == .alwaysHidden }
            .map { item in
                MenuBarHubIconItem(
                    id: String(item.id),
                    bundleID: item.bundleID,
                    name: item.ownerName,
                    pid: item.ownerPID,
                    isHidden: true,
                    isSystemHost: item.isSystemHost
                )
            }
    }
}

@MainActor
final class MenuBarHubPanelController {
    static let shared = MenuBarHubPanelController()

    private(set) var isVisible: Bool = false
    private let viewModel = MenuBarHubPanelViewModel()
    private var keyMonitor: Any?
    private var clickOutsideMonitor: Any?
    private weak var host: PluginHost?

    private init() {}

    func configure(host: PluginHost) {
        self.host = host
    }

    func show(
        style: MenuBarHubStyle,
        focusedSuit: MenuBarHubSuit? = nil,
        spread: Bool = false
    ) {
        let lang = host?.resolvedLanguage ?? .ko
        viewModel.lang = lang
        viewModel.hubState.style = style
        viewModel.hubState.isSpread = (style == .deck) ? spread : false
        viewModel.hubState.query = ""
        viewModel.hubState.selectedIconIndex = 0
        if let suit = focusedSuit {
            viewModel.hubState.selectSuit(suit)
            if style == .deck && spread {
                viewModel.hubState.isSpread = true
            }
        } else if style == .pane {
            viewModel.hubState.focusedSuit = nil
        }

        viewModel.refreshOnDemand(includeNetwork: focusedSuit == .network)
        isVisible = true

        let panelSize = CGSize(width: 580, height: 392)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = CGPoint(
            x: round(visibleFrame.midX - panelSize.width / 2),
            y: round(visibleFrame.maxY - panelSize.height - 28)
        )
        let frame = NSRect(origin: origin, size: panelSize)

        OverlayPanelManager.shared.show(
            slot: .menuBarHub,
            frame: frame,
            activates: true,
            ignoresMouseEvents: false,
            onEscape: { [weak self] in
                self?.handleEscapeKey()
            }
        ) {
            MenuBarHubFloatingShellView(
                viewModel: self.viewModel,
                onOpenRing: {
                    self.dismiss()
                    QuickSurfaceRouter.shared.open(.actionRing(urls: nil))
                },
                onDismiss: {
                    self.dismiss()
                }
            )
        }

        installMonitors(panelFrame: frame)
    }

    func toggle(style: MenuBarHubStyle, focusedSuit: MenuBarHubSuit? = nil, spread: Bool = false) {
        if isVisible && viewModel.hubState.style == style && focusedSuit == nil {
            dismiss()
        } else {
            show(style: style, focusedSuit: focusedSuit, spread: spread)
        }
    }

    func dismiss() {
        guard isVisible else { return }
        isVisible = false
        removeMonitors()
        OverlayPanelManager.shared.hide(slot: .menuBarHub)
    }

    // MARK: - Keyboard Handling

    private func handleEscapeKey() {
        let filtered = MenuBarHubSearch.filter(viewModel.icons, query: viewModel.hubState.query)
        let result = viewModel.hubState.handleKeyAction(.escape, visibleIconCount: filtered.count)
        if result == .requestClose {
            dismiss()
        }
    }

    private func installMonitors(panelFrame: NSRect) {
        removeMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            if self.handleLocalKeyDown(event) {
                return nil
            }
            return event
        }
        clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.isVisible else { return }
                let pt = NSEvent.mouseLocation
                if !panelFrame.insetBy(dx: -8, dy: -8).contains(pt) {
                    self.dismiss()
                }
            }
        }
    }

    private func removeMonitors() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let clickOutsideMonitor {
            NSEvent.removeMonitor(clickOutsideMonitor)
            self.clickOutsideMonitor = nil
        }
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> Bool {
        // Ignore modifier shortcuts (Cmd/Ctrl/Opt) so system/global hotkeys still work.
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty else { return false }

        let filtered = MenuBarHubSearch.filter(viewModel.icons, query: viewModel.hubState.query)
        let keyCode = event.keyCode
        let isShift = event.modifierFlags.contains(.shift)

        let action: MenuBarHubKeyAction?
        switch keyCode {
        case 53: // Esc
            action = .escape
        case 48: // Tab
            action = .tab(reverse: isShift)
        case 49: // Space
            if viewModel.hubState.query.isEmpty {
                action = .space
            } else {
                action = .typeCharacter(" ")
            }
        case 36, 76: // Return / Enter
            action = .submit
        case 51: // Backspace
            action = .backspace
        case 123: action = .arrow(.left)
        case 124: action = .arrow(.right)
        case 125: action = .arrow(.down)
        case 126: action = .arrow(.up)
        default:
            if let chars = event.charactersIgnoringModifiers, chars.count == 1, let ch = chars.first {
                if viewModel.hubState.query.isEmpty, let num = Int(String(ch)), (1...6).contains(num) {
                    action = .number(num)
                } else if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == "." {
                    action = .typeCharacter(String(ch))
                } else {
                    action = nil
                }
            } else {
                action = nil
            }
        }

        guard let action else { return false }
        let result = viewModel.hubState.handleKeyAction(action, visibleIconCount: filtered.count)
        switch result {
        case .handled:
            let activeSuit = (viewModel.hubState.style == .deck)
                ? viewModel.hubState.frontSuit
                : viewModel.hubState.focusedSuit
            if activeSuit == .network {
                viewModel.refreshOnDemand(includeNetwork: true)
            }
            return true
        case .requestClose:
            dismiss()
            return true
        case .activateSelectedIcon:
            if let idx = filtered.indices.contains(viewModel.hubState.selectedIconIndex)
                ? viewModel.hubState.selectedIconIndex : nil {
                let item = filtered[idx]
                MenuBarManagerBroker.shared.openHiddenAppMenuOrFallback(bundleID: item.bundleID, pid: item.pid)
                dismiss()
            }
            return true
        case .ignored:
            return false
        }
    }
}

private struct MenuBarHubFloatingShellView: View {
    @ObservedObject var viewModel: MenuBarHubPanelViewModel
    let onOpenRing: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            headerBar

            if viewModel.hubState.style == .pane {
                MenuBarHubPaneView(
                    state: $viewModel.hubState,
                    icons: viewModel.icons,
                    vitals: viewModel.vitals,
                    lang: viewModel.lang,
                    audio: viewModel.audio,
                    onOpenIconMenu: { item in
                        MenuBarManagerBroker.shared.openHiddenAppMenuOrFallback(bundleID: item.bundleID, pid: item.pid)
                        onDismiss()
                    },
                    onPromoteIcon: { item in
                        MenuBarManagerBroker.shared.setKeptBundleID(item.bundleID, kept: true)
                        viewModel.refreshOnDemand(includeNetwork: false)
                    },
                    onRefreshVitals: { includeNet in
                        viewModel.refreshOnDemand(includeNetwork: includeNet)
                    },
                    onDismiss: onDismiss
                )
            } else {
                MenuBarHubDeckView(
                    state: $viewModel.hubState,
                    icons: viewModel.icons,
                    vitals: viewModel.vitals,
                    lang: viewModel.lang,
                    audio: viewModel.audio,
                    onOpenIconMenu: { item in
                        MenuBarManagerBroker.shared.openHiddenAppMenuOrFallback(bundleID: item.bundleID, pid: item.pid)
                        onDismiss()
                    },
                    onPromoteIcon: { item in
                        MenuBarManagerBroker.shared.setKeptBundleID(item.bundleID, kept: true)
                        viewModel.refreshOnDemand(includeNetwork: false)
                    },
                    onRefreshVitals: { includeNet in
                        viewModel.refreshOnDemand(includeNetwork: includeNet)
                    },
                    onDismiss: onDismiss
                )
            }
        }
        .padding(14)
        .frame(width: 580)
        .crystal(.floating, 22)
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            ModivMark(size: 15)
            Text(viewModel.hubState.style == .pane
                 ? L10n.t("menubar.hub.pane", lang: viewModel.lang)
                 : L10n.t("menubar.hub.deck", lang: viewModel.lang))
                .font(M.Fonts.title)
                .foregroundStyle(M.ink)

            Spacer()

            // Pane / Deck segmented switcher
            HStack(spacing: 3) {
                styleButton(.pane, title: L10n.t("menubar.hub.pane", lang: viewModel.lang), symbol: "square.grid.2x2")
                styleButton(.deck, title: L10n.t("menubar.hub.deck", lang: viewModel.lang), symbol: "rectangle.stack")
            }
            .padding(3)
            .background(M.over, in: Capsule())

            // Jump to Action Ring
            Button(action: onOpenRing) {
                HStack(spacing: 4) {
                    Glyph("circle.hexagongrid", 11)
                    Text(L10n.t("menubar.hub.ring", lang: viewModel.lang))
                        .font(M.Fonts.caption)
                }
                .foregroundStyle(M.ink)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(M.over, in: Capsule())
            }
            .buttonStyle(.plain)

            // Audio toggle
            Button {
                viewModel.audio.isEnabled.toggle()
            } label: {
                Glyph(viewModel.audio.isEnabled ? "speaker.wave.2" : "speaker.slash", 11)
                    .foregroundStyle(M.sub)
                    .frame(width: 26, height: 26)
                    .background(M.over, in: Circle())
            }
            .buttonStyle(.plain)

            // Close
            Button(action: onDismiss) {
                Glyph("xmark", 10)
                    .foregroundStyle(M.sub)
                    .frame(width: 26, height: 26)
                    .background(M.over, in: Circle())
            }
            .buttonStyle(.plain)
        }
    }

    private func styleButton(_ style: MenuBarHubStyle, title: String, symbol: String) -> some View {
        let active = viewModel.hubState.style == style
        return Button {
            viewModel.hubState.style = style
            viewModel.hubState.isSpread = false
        } label: {
            HStack(spacing: 4) {
                Glyph(symbol, 10)
                Text(title)
                    .font(M.Fonts.caption)
            }
            .foregroundStyle(active ? M.selectedInk : M.sub)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(active ? M.selectedRow : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
