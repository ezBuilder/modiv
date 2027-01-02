import CoreGraphics
import Foundation

/// Unified entry destinations shared by the Status Bar, Action Ring, Pane/Deck Hub,
/// Command Palette, Global Shortcuts, and future Notch Box (N385) integrations.
public enum QuickSurfaceDestination: Equatable, Sendable {
    case actionRing(urls: [URL]? = nil)
    case hubPane(focusedSuit: MenuBarHubSuit? = nil)
    case hubDeck(frontSuit: MenuBarHubSuit? = nil, spread: Bool = false)
    case statusBarPopover
    case commandPalette(initialQuery: String = "")
    case mainHub(pluginID: String? = nil)
}

/// Windowless instant actions that execute without opening or activating the main Modiv window.
public enum QuickInstantAction: String, CaseIterable, Equatable, Sendable, Identifiable {
    case captureArea
    case quickOCR
    case togglePurePaste
    case toggleKeepAwake
    case toggleHideDesktop
    case toggleDarkMode
    case openRing
    case openPane
    case openDeck
    case openPalette

    public var id: String { rawValue }
}

/// Pure global hotkey matcher for windowless Modiv spatial surfaces.
/// Uses Control + Option + key to avoid conflicting with standard macOS Cmd shortcuts.
public enum QuickGlobalShortcutMatcher {
    /// Carbon/CGEvent virtual key codes (US ANSI layout).
    public static let keyCodeR: Int64 = 15
    public static let keyCodeP: Int64 = 35
    public static let keyCodeL: Int64 = 37
    public static let keyCodeSpace: Int64 = 49

    public static func match(
        keyCode: Int64,
        control: Bool,
        option: Bool,
        command: Bool,
        shift: Bool
    ) -> QuickInstantAction? {
        guard control, option, !command, !shift else { return nil }
        switch keyCode {
        case keyCodeR: return .openRing
        case keyCodeP: return .openPane
        case keyCodeL: return .openDeck
        case keyCodeSpace: return .openPalette
        default: return nil
        }
    }

    public static func match(keyCode: Int64, flags: CGEventFlags) -> QuickInstantAction? {
        match(
            keyCode: keyCode,
            control: flags.contains(.maskControl),
            option: flags.contains(.maskAlternate),
            command: flags.contains(.maskCommand),
            shift: flags.contains(.maskShift)
        )
    }
}
