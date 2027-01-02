import Carbon
import Foundation

/// Global hotkey specification for Carbon `RegisterEventHotKey`.
public struct CarbonHotKeySpec: Equatable, Hashable, Sendable {
    public let id: UInt32
    public let keyCode: UInt32
    public let carbonModifiers: UInt32

    public init(id: UInt32, keyCode: UInt32, carbonModifiers: UInt32) {
        self.id = id
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    public static let controlOptionModifiers: UInt32 = UInt32(controlKey | optionKey)
}

/// Manages process-wide Carbon `RegisterEventHotKey` registrations.
/// Unlike `CGEventTap`, Carbon hotkeys work without Accessibility permission and across all applications.
@MainActor
public final class CarbonGlobalHotKeyManager {
    public static let shared = CarbonGlobalHotKeyManager()

    /// Four-char signature `'MDVQ'` for Modiv QuickSurface hotkeys.
    private static let signature: OSType = 0x4D44_5651

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var specs: [UInt32: CarbonHotKeySpec] = [:]
    private var handlers: [UInt32: () -> Void] = [:]

    public private(set) var registeredIDs: Set<UInt32> = []

    private init() {}

    /// Registers a single Carbon global hotkey. Returns `true` if `RegisterEventHotKey` succeeded.
    @discardableResult
    public func register(_ spec: CarbonHotKeySpec, handler: @escaping () -> Void) -> Bool {
        installEventHandlerIfNeeded()
        unregister(id: spec.id)

        let hotKeyID = EventHotKeyID(signature: Self.signature, id: spec.id)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            spec.keyCode,
            spec.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else {
            return false
        }
        hotKeyRefs[spec.id] = ref
        handlers[spec.id] = handler
        specs[spec.id] = spec
        registeredIDs.insert(spec.id)
        return true
    }

    /// Unregisters a single hotkey by ID.
    public func unregister(id: UInt32) {
        if let ref = hotKeyRefs.removeValue(forKey: id) {
            UnregisterEventHotKey(ref)
        }
        handlers.removeValue(forKey: id)
        specs.removeValue(forKey: id)
        registeredIDs.remove(id)
    }

    /// Unregisters all hotkeys managed by this instance.
    public func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        handlers.removeAll()
        specs.removeAll()
        registeredIDs.removeAll()
    }

    /// In-process verification hook: dispatches a registered hotkey handler matching
    /// `(keyCode, carbonModifiers)` without posting global HID events.
    @discardableResult
    public func dispatchRegisteredHotKeyForTesting(keyCode: UInt32, carbonModifiers: UInt32) -> Bool {
        guard let matched = specs.values.first(where: {
            $0.keyCode == keyCode && $0.carbonModifiers == carbonModifiers
        }), let handler = handlers[matched.id] else {
            return false
        }
        handler()
        return true
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var handlerRef: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData in
                guard let eventRef, let userData else { return noErr }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr, hotKeyID.signature == CarbonGlobalHotKeyManager.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let manager = Unmanaged<CarbonGlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                Task { @MainActor in
                    manager.dispatch(id: id)
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &handlerRef
        )
        if status == noErr {
            eventHandlerRef = handlerRef
        }
    }

    private func dispatch(id: UInt32) {
        handlers[id]?()
    }
}
