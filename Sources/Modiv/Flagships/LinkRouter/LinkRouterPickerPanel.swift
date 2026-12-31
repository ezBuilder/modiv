import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - Observable State for Floating Browser Picker

@MainActor
public final class LinkPickerPanelState: ObservableObject {
    @Published public var request: LinkPickerRequest
    @Published public var pendingCount: Int
    @Published public var selectedIndex: Int = 0
    @Published public var alwaysForThisHost: Bool = false

    public init(request: LinkPickerRequest, pendingCount: Int = 0) {
        self.request = request
        self.pendingCount = pendingCount
    }

    public func update(request: LinkPickerRequest, pendingCount: Int) {
        if self.request.id != request.id {
            self.request = request
            self.selectedIndex = 0
            self.alwaysForThisHost = false
        }
        self.pendingCount = pendingCount
    }

    public func moveSelection(delta: Int) {
        let count = request.options.count
        guard count > 0 else { return }
        selectedIndex = (selectedIndex + delta + count) % count
    }

    public var selectedOption: LinkPickerOption? {
        guard selectedIndex >= 0, selectedIndex < request.options.count else { return nil }
        return request.options[selectedIndex]
    }
}

// MARK: - Floating Cursor-Near Browser Picker Panel Controller

@MainActor
public final class LinkRouterPickerPanelController {
    public static let shared = LinkRouterPickerPanelController()

    private final class PickerPanel: NSPanel {
        var onKeyEvent: ((LinkPickerKeyEvent) -> Bool)?

        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }

        override func cancelOperation(_ sender: Any?) {
            _ = onKeyEvent?(.cancel)
        }

        override func keyDown(with event: NSEvent) {
            let mods = event.modifierFlags.intersection([.command, .control, .option])
            if mods.isEmpty {
                switch event.keyCode {
                case 53: // Escape
                    if onKeyEvent?(.cancel) == true { return }
                case 126: // Up arrow
                    if onKeyEvent?(.moveUp) == true { return }
                case 125: // Down arrow
                    if onKeyEvent?(.moveDown) == true { return }
                case 36, 76: // Return / Keypad Enter
                    if onKeyEvent?(.confirm) == true { return }
                default:
                    if let chars = event.charactersIgnoringModifiers,
                       chars.count == 1,
                       let digit = Int(chars),
                       (1...9).contains(digit) {
                        if onKeyEvent?(.number(digit)) == true { return }
                    }
                }
            }
            super.keyDown(with: event)
        }
    }

    private var panel: PickerPanel?
    private var state: LinkPickerPanelState?

    public init() {}

    public func present(
        request: LinkPickerRequest,
        pendingCount: Int,
        lang: ResolvedLanguage,
        onPick: @escaping (LinkPickerOption, Bool) -> Void,
        onCancel: @escaping () -> Void
    ) {
        if let existingPanel = panel, let existingState = state, existingPanel.isVisible {
            existingState.update(request: request, pendingCount: pendingCount)
            existingPanel.makeKeyAndOrderFront(nil)
            return
        }

        dismissSilently()

        let panelState = LinkPickerPanelState(request: request, pendingCount: pendingCount)
        self.state = panelState

        let width: CGFloat = 380
        let rowsHeight = CGFloat(min(max(request.options.count, 1), 6)) * 42
        let height = min(460, max(230, 152 + rowsHeight))

        let cursor = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(cursor, $0.frame, false) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 100, y: 100, width: 1280, height: 800)
        let origin = LinkRouterEngine.clampedPanelOrigin(
            cursor: cursor,
            panelSize: CGSize(width: width, height: height),
            visibleFrame: visible
        )
        let frame = CGRect(origin: origin, size: CGSize(width: width, height: height))

        let p = PickerPanel(
            contentRect: frame,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let pickAction: (LinkPickerOption, Bool) -> Void = { [weak self] option, always in
            let hadNext = LinkRouterBroker.shared.pendingPickerCount() > 0
            if !hadNext {
                self?.dismissSilently()
            }
            onPick(option, always)
        }

        let cancelAction: () -> Void = { [weak self] in
            let hadNext = LinkRouterBroker.shared.pendingPickerCount() > 0
            if !hadNext {
                self?.dismissSilently()
            }
            onCancel()
        }

        p.onKeyEvent = { [weak panelState] keyEvent in
            guard let panelState else { return false }
            switch keyEvent {
            case .cancel:
                cancelAction()
                return true
            case .moveUp:
                panelState.moveSelection(delta: -1)
                return true
            case .moveDown:
                panelState.moveSelection(delta: 1)
                return true
            case .confirm:
                if let option = panelState.selectedOption {
                    pickAction(option, panelState.alwaysForThisHost)
                }
                return true
            case .number(let digit):
                let idx = digit - 1
                guard idx >= 0, idx < panelState.request.options.count else { return true }
                panelState.selectedIndex = idx
                pickAction(panelState.request.options[idx], panelState.alwaysForThisHost)
                return true
            case .toggleAlways:
                panelState.alwaysForThisHost.toggle()
                return true
            }
        }

        let rootView = LinkRouterPickerView(
            state: panelState,
            lang: lang,
            onPick: pickAction,
            onCancel: cancelAction
        )
        .frame(width: width, height: height)

        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        p.contentView = hosting

        self.panel = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    public func dismissSilently() {
        guard let p = panel else { return }
        p.onKeyEvent = nil
        p.orderOut(nil)
        p.contentView = nil
        panel = nil
        state = nil
    }
}

// MARK: - LinkRouterPickerView

public struct LinkRouterPickerView: View {
    @ObservedObject var state: LinkPickerPanelState
    let lang: ResolvedLanguage
    let onPick: (LinkPickerOption, Bool) -> Void
    let onCancel: () -> Void

    public init(
        state: LinkPickerPanelState,
        lang: ResolvedLanguage,
        onPick: @escaping (LinkPickerOption, Bool) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.state = state
        self.lang = lang
        self.onPick = onPick
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(M.accent.opacity(0.14))
                        .frame(width: 32, height: 32)
                    Glyph("arrow.triangle.branch", 15).foregroundStyle(M.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("linkrouter.picker.title", lang: lang))
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    Text(state.request.host.isEmpty ? state.request.cleanedURL : state.request.host)
                        .font(M.Fonts.mono(11))
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if state.pendingCount > 0 {
                    StatusPill(label: L10n.tf("linkrouter.picker.queued", lang: lang, state.pendingCount), tone: .accent)
                }
                Tool("xmark", L10n.t("linkrouter.picker.cancel", lang: lang), side: 24, action: onCancel)
            }

            // Browser / Profile Options
            if state.request.options.isEmpty {
                Text(L10n.t("linkrouter.picker.no_browsers", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(M.over, in: M.shape(10))
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(Array(state.request.options.enumerated()), id: \.element.id) { idx, option in
                            let isSelected = idx == state.selectedIndex
                            Button {
                                state.selectedIndex = idx
                                onPick(option, state.alwaysForThisHost)
                            } label: {
                                HStack(spacing: 10) {
                                    Text(idx < 9 ? "\(idx + 1)" : "-")
                                        .font(M.Fonts.mono(11))
                                        .fontWeight(.semibold)
                                        .foregroundStyle(isSelected ? M.accent : M.sub)
                                        .frame(width: 22, height: 22)
                                        .background(
                                            (isSelected ? M.accent.opacity(0.18) : M.card.opacity(0.7)),
                                            in: M.shape(6)
                                        )
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(option.browserName)
                                            .font(M.Fonts.body)
                                            .fontWeight(isSelected ? .semibold : .regular)
                                            .foregroundStyle(M.ink)
                                            .lineLimit(1)
                                        if let profileName = option.profileName, !profileName.isEmpty {
                                            Text(L10n.tf("linkrouter.profile.badge", lang: lang, profileName))
                                                .font(M.Fonts.caption)
                                                .foregroundStyle(M.sub)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                    if isSelected {
                                        Glyph("return", 12).foregroundStyle(M.accent)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    isSelected ? M.accent.opacity(0.12) : M.over,
                                    in: M.shape(9)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // Always open this site toggle
            if !state.request.host.isEmpty {
                Button {
                    state.alwaysForThisHost.toggle()
                } label: {
                    HStack(spacing: 8) {
                        ModivSwitch(isOn: state.alwaysForThisHost)
                        Text(L10n.t("linkrouter.picker.always_site", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
            }

            // Keyboard hints footer
            Text(L10n.t("linkrouter.picker.hints", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.muted)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(M.card, in: M.shape(16))
    }
}
