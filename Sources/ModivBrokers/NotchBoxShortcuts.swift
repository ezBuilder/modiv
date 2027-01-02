import CoreGraphics
import Foundation
#if canImport(AppKit)
import AppKit
#endif
#if canImport(ApplicationServices)
import ApplicationServices
#endif

// MARK: - Global Shortcuts for Notch Box

/// Actions bound to the Notch Box shortcut namespace (`⌃⌥` + letter, plus 3-step `Esc`).
public enum NotchBoxShortcutAction: String, Codable, Sendable, CaseIterable {
    case toggleNotch    // ⌃⌥N
    case openShelf      // ⌃⌥S
    case openMedia      // ⌃⌥M
    case toggleIceBar   // ⌃⌥O
    case peekHUD        // ⌃⌥H
    case escape         // Esc
}

/// Platform-independent modifier bitmask for unit-testable shortcut matching.
public struct NotchBoxModifiers: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let control = NotchBoxModifiers(rawValue: 1 << 0)
    public static let option  = NotchBoxModifiers(rawValue: 1 << 1)
    public static let command = NotchBoxModifiers(rawValue: 1 << 2)
    public static let shift   = NotchBoxModifiers(rawValue: 1 << 3)

    public static let controlOption: NotchBoxModifiers = [.control, .option]

    public static func from(cgFlags: CGEventFlags) -> NotchBoxModifiers {
        var result: NotchBoxModifiers = []
        if cgFlags.contains(.maskControl) { result.insert(.control) }
        if cgFlags.contains(.maskAlternate) { result.insert(.option) }
        if cgFlags.contains(.maskCommand) { result.insert(.command) }
        if cgFlags.contains(.maskShift) { result.insert(.shift) }
        return result
    }

    #if canImport(AppKit)
    public static func from(nsFlags: NSEvent.ModifierFlags) -> NotchBoxModifiers {
        var result: NotchBoxModifiers = []
        if nsFlags.contains(.control) { result.insert(.control) }
        if nsFlags.contains(.option) { result.insert(.option) }
        if nsFlags.contains(.command) { result.insert(.command) }
        if nsFlags.contains(.shift) { result.insert(.shift) }
        return result
    }
    #endif
}

/// A single key binding (macOS virtual key code + modifier set).
public struct NotchBoxKeyCombo: Codable, Sendable, Equatable, Hashable {
    public let keyCode: UInt16
    public let modifiers: NotchBoxModifiers
    public let keyLabel: String

    public init(keyCode: UInt16, modifiers: NotchBoxModifiers, keyLabel: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyLabel = keyLabel
    }

    public var displayString: String {
        var parts = ""
        if modifiers.contains(.control) { parts += "⌃" }
        if modifiers.contains(.option) { parts += "⌥" }
        if modifiers.contains(.shift) { parts += "⇧" }
        if modifiers.contains(.command) { parts += "⌘" }
        parts += keyLabel
        return parts
    }
}

/// Pure shortcut matcher + Carbon `RegisterEventHotKey` (Primary) with `GlobalEventTapHub` fallback.
public final class NotchBoxShortcutRouter: @unchecked Sendable {
    public static let ownerID = "modiv.shelf.shortcuts"

    /// Carbon HotKey IDs reserved for Notch Box (disjoint from QuickSurfaceRouter IDs 1...4).
    public static let carbonHotKeyIDs: [NotchBoxShortcutAction: UInt32] = [
        .toggleNotch: 101,
        .openShelf: 102,
        .openMedia: 103,
        .toggleIceBar: 104,
        .peekHUD: 105
    ]

    public static let defaultBindings: [NotchBoxShortcutAction: NotchBoxKeyCombo] = [
        .toggleNotch:  NotchBoxKeyCombo(keyCode: 45, modifiers: .controlOption, keyLabel: "N"),
        .openShelf:    NotchBoxKeyCombo(keyCode: 1,  modifiers: .controlOption, keyLabel: "S"),
        .openMedia:    NotchBoxKeyCombo(keyCode: 46, modifiers: .controlOption, keyLabel: "M"),
        .toggleIceBar: NotchBoxKeyCombo(keyCode: 31, modifiers: .controlOption, keyLabel: "O"),
        .peekHUD:      NotchBoxKeyCombo(keyCode: 4,  modifiers: .controlOption, keyLabel: "H"),
        .escape:       NotchBoxKeyCombo(keyCode: 53, modifiers: [],             keyLabel: "Esc")
    ]

    private let lock = NSLock()
    private var bindings: [NotchBoxShortcutAction: NotchBoxKeyCombo]
    private var tapToken: GlobalEventTapHub.SubscriptionToken?
    private var registeredCarbonActions: Set<NotchBoxShortcutAction> = []
    private var registeredCarbonIDs: [UInt32] = []
    private var onAction: (@Sendable (NotchBoxShortcutAction) -> Void)?
    private var isOverlayOpenProvider: (@Sendable () -> Bool)?

    public init(bindings: [NotchBoxShortcutAction: NotchBoxKeyCombo] = NotchBoxShortcutRouter.defaultBindings) {
        self.bindings = bindings
    }

    deinit {
        stopGlobalListening()
    }

    public func currentBindings() -> [NotchBoxShortcutAction: NotchBoxKeyCombo] {
        lock.lock()
        defer { lock.unlock() }
        return bindings
    }

    public func setBinding(_ combo: NotchBoxKeyCombo, for action: NotchBoxShortcutAction) {
        lock.lock()
        bindings[action] = combo
        lock.unlock()
    }

    /// Matches a keyDown event against registered bindings.
    /// Escape is only matched when `isOverlayOpen` is true so normal apps are never disrupted.
    public func match(
        keyCode: UInt16,
        modifiers: NotchBoxModifiers,
        isOverlayOpen: Bool
    ) -> NotchBoxShortcutAction? {
        lock.lock()
        let copy = bindings
        lock.unlock()

        for (action, combo) in copy {
            if action == .escape && !isOverlayOpen { continue }
            if combo.keyCode == keyCode && combo.modifiers == modifiers {
                return action
            }
        }
        return nil
    }

    /// Checks whether Accessibility permission is available for global CGEventTap listening.
    public static func isAccessibilityTrusted() -> Bool {
        #if canImport(ApplicationServices)
        return AXIsProcessTrusted()
        #else
        return false
        #endif
    }

    /// Registers Notch Box global shortcuts via Carbon `RegisterEventHotKey` (works without Accessibility).
    /// Must be called on MainActor. Returns the number of registered Carbon hotkeys.
    @MainActor
    @discardableResult
    public func registerCarbonHotKeys(
        onAction: @escaping @Sendable (NotchBoxShortcutAction) -> Void
    ) -> Int {
        lock.lock()
        self.onAction = onAction
        let copy = bindings
        let oldIDs = registeredCarbonIDs
        registeredCarbonActions.removeAll()
        registeredCarbonIDs.removeAll()
        lock.unlock()

        for id in oldIDs {
            CarbonGlobalHotKeyManager.shared.unregister(id: id)
        }

        var succeededActions: Set<NotchBoxShortcutAction> = []
        var succeededIDs: [UInt32] = []
        for (action, id) in Self.carbonHotKeyIDs {
            guard let combo = copy[action] else { continue }
            var carbonMods: UInt32 = 0
            if combo.modifiers.contains(.control) { carbonMods |= UInt32(0x1000) } // controlKey
            if combo.modifiers.contains(.option)  { carbonMods |= UInt32(0x0800) } // optionKey
            if combo.modifiers.contains(.shift)   { carbonMods |= UInt32(0x0200) } // shiftKey
            if combo.modifiers.contains(.command) { carbonMods |= UInt32(0x0100) } // cmdKey
            let spec = CarbonHotKeySpec(id: id, keyCode: UInt32(combo.keyCode), carbonModifiers: carbonMods)
            let ok = CarbonGlobalHotKeyManager.shared.register(spec) {
                onAction(action)
            }
            if ok {
                succeededActions.insert(action)
                succeededIDs.append(id)
            }
        }

        lock.lock()
        registeredCarbonActions = succeededActions
        registeredCarbonIDs = succeededIDs
        lock.unlock()
        return succeededIDs.count
    }

    /// Starts global shortcut listening via `GlobalEventTapHub` if Accessibility is granted.
    /// Actions already registered via Carbon are skipped in the event tap to prevent double-triggering.
    /// Returns `false` when Accessibility is unavailable (Carbon hotkeys + menu-bar controls remain active).
    @discardableResult
    public func startGlobalListening(
        accessibilityCheck: () -> Bool = NotchBoxShortcutRouter.isAccessibilityTrusted,
        isOverlayOpen: @escaping @Sendable () -> Bool,
        onAction: @escaping @Sendable (NotchBoxShortcutAction) -> Void
    ) -> Bool {
        lock.lock()
        self.onAction = onAction
        self.isOverlayOpenProvider = isOverlayOpen
        lock.unlock()

        guard accessibilityCheck() else {
            return false
        }

        lock.lock()
        if tapToken != nil {
            lock.unlock()
            return true
        }
        lock.unlock()

        let mask = GlobalEventTapHub.mask(for: [.keyDown])
        let token = GlobalEventTapHub.shared.register(
            owner: Self.ownerID,
            eventsOfInterest: mask,
            priority: 40
        ) { [weak self] type, event in
            guard let self, type == .keyDown else {
                // Critical memory-safety rule: never retain pass-through CGEvents.
                return Unmanaged.passUnretained(event)
            }
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let mods = NotchBoxModifiers.from(cgFlags: event.flags)
            let open = self.isOverlayOpenProvider?() ?? false
            if let action = self.match(keyCode: keyCode, modifiers: mods, isOverlayOpen: open) {
                self.lock.lock()
                let handledByCarbon = self.registeredCarbonActions.contains(action)
                self.lock.unlock()
                if handledByCarbon {
                    // Let Carbon hotkey handle it without double-firing.
                    return Unmanaged.passUnretained(event)
                }
                let cb = self.onAction
                DispatchQueue.main.async {
                    cb?(action)
                }
                return nil
            }
            return Unmanaged.passUnretained(event)
        }

        lock.lock()
        tapToken = token
        lock.unlock()
        return true
    }

    public func stopGlobalListening() {
        lock.lock()
        let token = tapToken
        tapToken = nil
        let idsToUnregister = registeredCarbonIDs
        registeredCarbonActions.removeAll()
        registeredCarbonIDs.removeAll()
        lock.unlock()
        if let token {
            GlobalEventTapHub.shared.unregister(token: token)
        }
        if !idsToUnregister.isEmpty {
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    for id in idsToUnregister {
                        CarbonGlobalHotKeyManager.shared.unregister(id: id)
                    }
                }
            } else {
                Task { @MainActor in
                    for id in idsToUnregister {
                        CarbonGlobalHotKeyManager.shared.unregister(id: id)
                    }
                }
            }
        }
    }
}
