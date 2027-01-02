// Modiv — MenuBarAXMenuService
//
// Design inspiration acknowledged under MIT License:
// - Cloche (https://github.com/Khizarshah01/cloche, MIT): ideas for macOS 27.3
//   Accessibility trust symbol lookup, AXExtrasMenuBar submenu traversal limits,
//   MenuBarAgent rendered PID scanning, and open-in-place fallback flow.
// Re-architected from scratch for Modiv with strict non-blocking Swift Concurrency
// (resolving SEC-04: zero serial-queue 120s blocking, zero main-thread sync deadlocks),
// deterministic unit-testable protocols, and zero security-pill suppression logic.

import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

// MARK: - 1. macOS 27.3+ Accessibility All-Applications Trust Checker

/// Checks and requests Accessibility permission with macOS 27.3+ all-applications scope.
/// On earlier macOS versions where the scoped symbols are absent, safely falls back to `AXIsProcessTrusted()`.
public enum MenuBarAXTrustChecker {
    public static let targetBundleIdentifierSymbol = "kAXTrustedCheckOptionTargetBundleIdentifier"
    public static let targetAllApplicationsSymbol = "kAXTrustedCheckTargetAllApplications"
    public static let accessibilitySettingsURLString =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

    /// Safely resolves an exported `CFString` constant via `dlsym(RTLD_DEFAULT, ...)`.
    public static func resolveCFStringSymbol(_ symbolName: String) -> String? {
        // C macro RTLD_DEFAULT is ((void *) -2), which Swift does not import directly.
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        guard !symbolName.isEmpty, let symbolPtr = dlsym(rtldDefault, symbolName) else {
            return nil
        }
        let cfString = symbolPtr.load(as: CFString?.self)
        return cfString as String?
    }

    /// Builds the options dictionary for `AXIsProcessTrustedWithOptions`.
    /// Returns `nil` when `prompt == false` and the macOS 27.3+ symbols are unavailable,
    /// signaling the caller to fall back directly to `AXIsProcessTrusted()`.
    public static func buildTrustOptions(
        prompt: Bool,
        symbolResolver: (String) -> String? = resolveCFStringSymbol
    ) -> [String: Any]? {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        if let targetKey = symbolResolver(targetBundleIdentifierSymbol),
           let allAppsValue = symbolResolver(targetAllApplicationsSymbol) {
            return [
                promptKey: prompt,
                targetKey: allAppsValue
            ]
        }
        if prompt {
            return [promptKey: true]
        }
        return nil
    }

    /// Returns true if the process holds all-applications Accessibility trust.
    /// Uses macOS 27.3+ scoped check when symbols exist; falls back to `AXIsProcessTrusted()` otherwise.
    public static func isAllApplicationsTrusted(
        symbolResolver: (String) -> String? = resolveCFStringSymbol
    ) -> Bool {
        if let options = buildTrustOptions(prompt: false, symbolResolver: symbolResolver) {
            return AXIsProcessTrustedWithOptions(options as CFDictionary)
        }
        return AXIsProcessTrusted()
    }

    /// Requests all-applications Accessibility trust and optionally opens System Settings.
    @discardableResult
    public static func requestAllApplicationsTrust(
        openSettings: Bool = false,
        symbolResolver: (String) -> String? = resolveCFStringSymbol
    ) -> Bool {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = buildTrustOptions(prompt: true, symbolResolver: symbolResolver) ?? [promptKey: true]
        let trusted = AXIsProcessTrustedWithOptions(options as CFDictionary)
        if openSettings, let url = URL(string: accessibilitySettingsURLString) {
            NSWorkspace.shared.open(url)
        }
        return trusted
    }
}

// MARK: - 2. AX Menu Tree Models, Pure Parser, and Proxy NSMenu Builder

/// Identifies a single status item exposed under another application's `AXExtrasMenuBar`.
public struct MenuBarAXExtraTarget: Hashable, Sendable {
    public let bundleID: String
    public let pid: pid_t
    public let index: Int
    public let title: String?

    public init(bundleID: String, pid: pid_t, index: Int, title: String? = nil) {
        self.bundleID = bundleID
        self.pid = pid
        self.index = index
        self.title = title
    }
}

/// Limits protecting menu tree traversal from deeply nested, huge, or hung remote apps.
public struct MenuBarAXMenuLimits: Sendable, Equatable {
    public let maxDepth: Int
    public let maxItemCount: Int
    public let deadlineSeconds: TimeInterval

    public static let `default` = MenuBarAXMenuLimits(
        maxDepth: 3,
        maxItemCount: 250,
        deadlineSeconds: 0.9
    )

    public init(
        maxDepth: Int = 3,
        maxItemCount: Int = 250,
        deadlineSeconds: TimeInterval = 0.9
    ) {
        self.maxDepth = max(0, maxDepth)
        self.maxItemCount = max(1, maxItemCount)
        self.deadlineSeconds = max(0.001, deadlineSeconds)
    }
}

/// Immutable representation of a menu item extracted from an application's `AXExtrasMenuBar` menu tree.
public struct MenuBarAXMenuItem: @unchecked Sendable {
    public let title: String
    public let isEnabled: Bool
    public let isChecked: Bool
    public let isSeparator: Bool
    public let children: [MenuBarAXMenuItem]
    public let element: AXUIElement?

    public init(
        title: String,
        isEnabled: Bool,
        isChecked: Bool,
        isSeparator: Bool,
        children: [MenuBarAXMenuItem] = [],
        element: AXUIElement? = nil
    ) {
        self.title = title
        self.isEnabled = isEnabled
        self.isChecked = isChecked
        self.isSeparator = isSeparator
        self.children = children
        self.element = element
    }
}

/// Parsed snapshot of a remote menu tree with traversal diagnostics.
public struct MenuBarAXMenuSnapshot: @unchecked Sendable {
    public let items: [MenuBarAXMenuItem]
    public let totalItemCount: Int
    public let wasTruncatedByItemLimit: Bool
    public let reachedMaxDepth: Bool

    public init(
        items: [MenuBarAXMenuItem],
        totalItemCount: Int,
        wasTruncatedByItemLimit: Bool = false,
        reachedMaxDepth: Bool = false
    ) {
        self.items = items
        self.totalItemCount = totalItemCount
        self.wasTruncatedByItemLimit = wasTruncatedByItemLimit
        self.reachedMaxDepth = reachedMaxDepth
    }
}

/// Abstract readable AX node enabling deterministic unit testing of menu parsing without live AX IPC.
public protocol MenuBarAXReadableNode {
    var axRole: String? { get }
    var axTitle: String? { get }
    var axEnabled: Bool { get }
    var axHasMarkChar: Bool { get }
    var axChildren: [Self] { get }
    var rawAXElement: AXUIElement? { get }
}

/// Live `AXUIElement` adapter implementing `MenuBarAXReadableNode`.
public struct LiveMenuBarAXNode: MenuBarAXReadableNode {
    public let element: AXUIElement
    public let messagingTimeout: Float

    public init(element: AXUIElement, messagingTimeout: Float = 0.25) {
        self.element = element
        self.messagingTimeout = messagingTimeout
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
    }

    public var axRole: String? {
        MenuBarAXHelpers.stringAttribute(element, kAXRoleAttribute)
    }

    public var axTitle: String? {
        MenuBarAXHelpers.stringAttribute(element, kAXTitleAttribute)
    }

    public var axEnabled: Bool {
        MenuBarAXHelpers.attribute(element, kAXEnabledAttribute) as? Bool ?? false
    }

    public var axHasMarkChar: Bool {
        MenuBarAXHelpers.stringAttribute(element, kAXMenuItemMarkCharAttribute) != nil
    }

    public var axChildren: [LiveMenuBarAXNode] {
        MenuBarAXHelpers.children(of: element).map {
            LiveMenuBarAXNode(element: $0, messagingTimeout: messagingTimeout)
        }
    }

    public var rawAXElement: AXUIElement? {
        element
    }
}

/// Pure, bounded parser for `AXExtrasMenuBar` `kAXMenuRole` subtrees.
public enum MenuBarAXMenuParser {
    /// Locates the first `kAXMenuRole` child of an extras status item and parses its subtree.
    /// Returns `nil` when no menu child exists, the deadline expires, or only separators exist.
    public static func parse<Node: MenuBarAXReadableNode>(
        fromExtrasItem itemNode: Node,
        limits: MenuBarAXMenuLimits = .default,
        now: () -> Date = Date.init
    ) -> MenuBarAXMenuSnapshot? {
        guard let rootMenu = findSubmenu(in: itemNode) else {
            return nil
        }
        return parseMenuNode(rootMenu, limits: limits, now: now)
    }

    /// Parses directly from a `kAXMenuRole` node with depth, item-count, and deadline limits.
    public static func parseMenuNode<Node: MenuBarAXReadableNode>(
        _ rootMenu: Node,
        limits: MenuBarAXMenuLimits = .default,
        now: () -> Date = Date.init
    ) -> MenuBarAXMenuSnapshot? {
        let deadline = now().addingTimeInterval(limits.deadlineSeconds)
        var visitedCount = 0
        var truncatedByLimit = false
        var hitMaxDepth = false

        func walk(_ menuNode: Node, depth: Int) -> [MenuBarAXMenuItem]? {
            var collected: [MenuBarAXMenuItem] = []
            for child in menuNode.axChildren {
                if now() >= deadline {
                    return nil
                }
                if visitedCount >= limits.maxItemCount {
                    truncatedByLimit = true
                    break
                }
                visitedCount += 1

                let title = child.axTitle ?? ""
                let enabled = child.axEnabled
                let submenu = findSubmenu(in: child)

                // Ignore untitled active/submenu utility placeholders that are not real separators.
                if title.isEmpty && (enabled || submenu != nil) {
                    continue
                }

                var subItems: [MenuBarAXMenuItem] = []
                if let submenu {
                    if depth < limits.maxDepth {
                        guard let parsedSub = walk(submenu, depth: depth + 1) else {
                            return nil
                        }
                        subItems = parsedSub
                    } else {
                        hitMaxDepth = true
                    }
                }

                collected.append(
                    MenuBarAXMenuItem(
                        title: title,
                        isEnabled: enabled,
                        isChecked: child.axHasMarkChar,
                        isSeparator: title.isEmpty,
                        children: subItems,
                        element: child.rawAXElement
                    )
                )
            }
            return collected
        }

        guard let topItems = walk(rootMenu, depth: 0) else {
            return nil
        }
        guard topItems.contains(where: { !$0.isSeparator }) else {
            return nil
        }
        return MenuBarAXMenuSnapshot(
            items: topItems,
            totalItemCount: visitedCount,
            wasTruncatedByItemLimit: truncatedByLimit,
            reachedMaxDepth: hitMaxDepth
        )
    }

    private static func findSubmenu<Node: MenuBarAXReadableNode>(in node: Node) -> Node? {
        node.axChildren.first { $0.axRole == kAXMenuRole }
    }
}

/// Builds a native `NSMenu` proxy for a `MenuBarAXMenuSnapshot`.
/// Clicking a leaf `NSMenuItem` executes `kAXPressAction` on the original `AXUIElement` off the main thread.
/// No retain cycle: `NSMenuItem.target` is weak; caller retains `MenuBarAXProxyMenu` while presenting `menu`.
@MainActor
public final class MenuBarAXProxyMenu: NSObject {
    public let menu: NSMenu
    private let onPressItem: (MenuBarAXMenuItem) -> Void
    private var itemLookup: [ObjectIdentifier: MenuBarAXMenuItem] = [:]

    private init(
        menu: NSMenu,
        onPressItem: @escaping (MenuBarAXMenuItem) -> Void
    ) {
        self.menu = menu
        self.onPressItem = onPressItem
        super.init()
    }

    /// Returns a built proxy menu, or `nil` if the snapshot has no non-separator items.
    public static func build(
        from snapshot: MenuBarAXMenuSnapshot,
        onPress: @escaping (MenuBarAXMenuItem) -> Void = { item in
            guard let element = item.element else { return }
            MenuBarAXMenuService.pressElementAsync(element)
        }
    ) -> MenuBarAXProxyMenu? {
        guard snapshot.items.contains(where: { !$0.isSeparator }) else {
            return nil
        }
        let rootMenu = NSMenu()
        rootMenu.autoenablesItems = false
        let proxy = MenuBarAXProxyMenu(menu: rootMenu, onPressItem: onPress)
        proxy.populate(rootMenu, with: snapshot.items)
        return proxy
    }

    private func populate(_ targetMenu: NSMenu, with items: [MenuBarAXMenuItem]) {
        for item in items {
            if item.isSeparator {
                targetMenu.addItem(.separator())
                continue
            }
            let hasSubmenu = !item.children.isEmpty
            let menuItem = NSMenuItem(
                title: item.title,
                action: hasSubmenu ? nil : #selector(handleMenuItemSelected(_:)),
                keyEquivalent: ""
            )
            menuItem.target = hasSubmenu ? nil : self
            menuItem.isEnabled = item.isEnabled
            menuItem.state = item.isChecked ? .on : .off
            if hasSubmenu {
                let submenu = NSMenu()
                submenu.autoenablesItems = false
                populate(submenu, with: item.children)
                menuItem.submenu = submenu
            } else {
                itemLookup[ObjectIdentifier(menuItem)] = item
            }
            targetMenu.addItem(menuItem)
        }
    }

    @objc private func handleMenuItemSelected(_ sender: NSMenuItem) {
        guard let item = itemLookup[ObjectIdentifier(sender)] else { return }
        onPressItem(item)
    }
}

// MARK: - 3. MenuBarAgent Rendered Status Icon Scanner

/// Walks `com.apple.MenuBarAgent`'s AX window tree to identify PIDs that currently have
/// rendered status icons in the system menu bar.
public enum MenuBarRenderedStatusScanner {
    public static let menuBarAgentBundleID = "com.apple.MenuBarAgent"

    /// Returns the set of process identifiers currently rendered inside `com.apple.MenuBarAgent`.
    public static func drawnPIDs(
        maxDepth: Int = 2,
        messagingTimeout: Float = 0.25
    ) -> Set<pid_t> {
        guard let agentPID = NSRunningApplication
            .runningApplications(withBundleIdentifier: menuBarAgentBundleID)
            .first?
            .processIdentifier else {
            return []
        }

        let agentElement = AXUIElementCreateApplication(agentPID)
        AXUIElementSetMessagingTimeout(agentElement, messagingTimeout)
        let windows = MenuBarAXHelpers.attribute(agentElement, kAXWindowsAttribute) as? [AXUIElement] ?? []

        return collectDrawnPIDs(
            agentPID: agentPID,
            roots: windows,
            maxDepth: maxDepth,
            childrenOf: { element in
                AXUIElementSetMessagingTimeout(element, messagingTimeout)
                return MenuBarAXHelpers.children(of: element)
            },
            pidOf: { element in
                var pid: pid_t = 0
                return AXUIElementGetPid(element, &pid) == .success ? pid : nil
            }
        )
    }

    /// Pure traversal helper enabling deterministic unit testing of PID extraction.
    public static func collectDrawnPIDs<Element>(
        agentPID: pid_t,
        roots: [Element],
        maxDepth: Int = 2,
        childrenOf: (Element) -> [Element],
        pidOf: (Element) -> pid_t?
    ) -> Set<pid_t> {
        var result = Set<pid_t>()

        func walk(_ node: Element, depth: Int) {
            for child in childrenOf(node) {
                guard let childPID = pidOf(child) else { continue }
                if childPID != agentPID {
                    result.insert(childPID)
                } else if depth < maxDepth {
                    walk(child, depth: depth + 1)
                }
            }
        }

        for root in roots {
            walk(root, depth: 0)
        }
        return result
    }
}

// MARK: - 4. Non-Blocking Open-In-Place State Machine (SEC-04 Resolution)

/// Observable outcome of pressing a status item and watching for app response.
public enum MenuBarPressWatchOutcome: Equatable, Sendable {
    /// One or more new on-screen windows appeared for the target app.
    case openedWindows(Set<CGWindowID>)
    /// The app became frontmost or entered menu tracking without a distinct new tracked window ID.
    case activatedOrTrackedMenu
    /// No observable response occurred within the watch interval.
    case noResponse
}

/// Completion state of `MenuBarOpenInPlaceCoordinator.openInPlace(_:)`.
public enum MenuBarOpenInPlaceResult: Equatable, Sendable {
    /// Step (a): Opened directly while hidden without lending.
    case openedWhileHidden(MenuBarPressWatchOutcome)
    /// Step (b): Lent into the menu bar, stabilized, opened, and close-watch task started asynchronously.
    case openedAfterLend(MenuBarPressWatchOutcome)
    /// Step (c): Press attempts produced no response; fell back to activating the application.
    case fellBackToActivate
    /// Operation was cancelled (any lent state was restored).
    case cancelled
}

/// Timing parameters for `MenuBarOpenInPlaceCoordinator`.
public struct MenuBarOpenInPlaceTiming: Sendable, Equatable {
    public let pressWatchPollCount: Int
    public let pressWatchPollIntervalNanoseconds: UInt64
    public let settleRequiredStableFrames: Int
    public let settleMaxAttempts: Int
    public let settlePollIntervalNanoseconds: UInt64
    public let closeWatchMaxAttempts: Int
    public let closeWatchPollIntervalNanoseconds: UInt64
    public let emptyWindowGraceNanoseconds: UInt64

    public static let `default` = MenuBarOpenInPlaceTiming(
        pressWatchPollCount: 16,
        pressWatchPollIntervalNanoseconds: 50_000_000,       // 16 x 50ms = 0.8s
        settleRequiredStableFrames: 6,
        settleMaxAttempts: 60,                               // 60 x 50ms = 3.0s
        settlePollIntervalNanoseconds: 50_000_000,
        closeWatchMaxAttempts: 600,                          // 600 x 200ms = 120s
        closeWatchPollIntervalNanoseconds: 200_000_000,
        emptyWindowGraceNanoseconds: 1_500_000_000           // 1.5s
    )

    public init(
        pressWatchPollCount: Int = 16,
        pressWatchPollIntervalNanoseconds: UInt64 = 50_000_000,
        settleRequiredStableFrames: Int = 6,
        settleMaxAttempts: Int = 60,
        settlePollIntervalNanoseconds: UInt64 = 50_000_000,
        closeWatchMaxAttempts: Int = 600,
        closeWatchPollIntervalNanoseconds: UInt64 = 200_000_000,
        emptyWindowGraceNanoseconds: UInt64 = 1_500_000_000
    ) {
        self.pressWatchPollCount = max(1, pressWatchPollCount)
        self.pressWatchPollIntervalNanoseconds = pressWatchPollIntervalNanoseconds
        self.settleRequiredStableFrames = max(1, settleRequiredStableFrames)
        self.settleMaxAttempts = max(1, settleMaxAttempts)
        self.settlePollIntervalNanoseconds = settlePollIntervalNanoseconds
        self.closeWatchMaxAttempts = max(1, closeWatchMaxAttempts)
        self.closeWatchPollIntervalNanoseconds = closeWatchPollIntervalNanoseconds
        self.emptyWindowGraceNanoseconds = emptyWindowGraceNanoseconds
    }
}

/// Dependency boundary for `MenuBarOpenInPlaceCoordinator` allowing deterministic unit tests without AX or live windows.
public protocol MenuBarOpenInPlaceDriver: Sendable {
    func pressAndWatch(_ target: MenuBarAXExtraTarget) async -> MenuBarPressWatchOutcome
    func lend(bundleID: String, visible: Bool) async -> Bool
    func statusItemFrame(_ target: MenuBarAXExtraTarget) async -> CGRect?
    func menuBarFrames() async -> [CGRect]
    func onScreenWindows(for pid: pid_t) async -> Set<CGWindowID>
    func activateApp(pid: pid_t) async
}

/// Non-blocking async state machine for opening menu-less popover apps.
///
/// Resolves SEC-04:
/// - Never performs synchronous main-thread dispatch from background queues.
/// - Never blocks a shared serial queue during `waitUntilClosed` (runs close-watch in an independent cancellable `Task`).
/// - Guarantees `lend(bundleID, visible: false)` restoration on close, timeout, failure, preemption, or cancellation.
public actor MenuBarOpenInPlaceCoordinator {
    private let driver: any MenuBarOpenInPlaceDriver
    private let timing: MenuBarOpenInPlaceTiming

    private var activeCloseWatchTask: Task<Void, Never>?
    private var activeLentBundleID: String?
    private var activeOperationID: UUID?

    public init(
        driver: any MenuBarOpenInPlaceDriver,
        timing: MenuBarOpenInPlaceTiming = .default
    ) {
        self.driver = driver
        self.timing = timing
    }

    /// Executes the non-blocking open-in-place sequence:
    /// (a) Press while hidden -> if app responds, finish immediately.
    /// (b) Lend visibility -> wait for 6 stable frames inside menu bar (max 3s) -> press again ->
    ///     if opened, spawn an independent cancellable close-watch task (max 120s) that restores `lend(false)` on close.
    /// (c) If all press attempts fail, restore `lend(false)` if lent and fall back to activating the app.
    @discardableResult
    public func openInPlace(_ target: MenuBarAXExtraTarget) async -> MenuBarOpenInPlaceResult {
        // Preempt any previous close-watch task immediately without blocking on its 120s watch.
        await cancelCurrent()

        if Task.isCancelled {
            return .cancelled
        }

        let operationID = UUID()
        activeOperationID = operationID

        // Step (a): Attempt press while hidden.
        let hiddenOutcome = await driver.pressAndWatch(target)
        if Task.isCancelled {
            return .cancelled
        }
        if hiddenOutcome != .noResponse {
            return .openedWhileHidden(hiddenOutcome)
        }

        // Step (b): Temporarily lend visibility into the menu bar.
        let lent = await driver.lend(bundleID: target.bundleID, visible: true)
        if lent {
            activeLentBundleID = target.bundleID
        }

        if Task.isCancelled {
            await restoreLentIfNeeded(bundleID: target.bundleID)
            return .cancelled
        }

        if lent {
            let settled = await waitUntilDrawn(target)
            if Task.isCancelled {
                await restoreLentIfNeeded(bundleID: target.bundleID)
                return .cancelled
            }

            if settled {
                let lentOutcome = await driver.pressAndWatch(target)
                if Task.isCancelled {
                    await restoreLentIfNeeded(bundleID: target.bundleID)
                    return .cancelled
                }

                if lentOutcome != .noResponse {
                    let watchTask = Task { [weak self] in
                        guard let self else { return }
                        await self.runCloseWatch(
                            target: target,
                            outcome: lentOutcome,
                            operationID: operationID
                        )
                    }
                    activeCloseWatchTask = watchTask
                    return .openedAfterLend(lentOutcome)
                }
            }
        }

        // Step (c): Press failed — restore lent visibility and fall back to app activation.
        await restoreLentIfNeeded(bundleID: target.bundleID)
        if Task.isCancelled {
            return .cancelled
        }
        await driver.activateApp(pid: target.pid)
        return .fellBackToActivate
    }

    /// Cancels any active close-watch task and guarantees restoration of any lent bundle ID.
    public func cancelCurrent() async {
        activeCloseWatchTask?.cancel()
        activeCloseWatchTask = nil
        if let bundleID = activeLentBundleID {
            await restoreLentIfNeeded(bundleID: bundleID)
        }
    }

    /// Awaits completion of the currently running background close-watch task, if any.
    public func waitForActiveCloseWatch() async {
        if let task = activeCloseWatchTask {
            await task.value
        }
    }

    /// Returns the bundle ID currently lent into the menu bar, if any.
    public func currentLentBundleID() -> String? {
        activeLentBundleID
    }

    // MARK: - Private State Machine Helpers

    private func waitUntilDrawn(_ target: MenuBarAXExtraTarget) async -> Bool {
        let bars = await driver.menuBarFrames()
        guard !bars.isEmpty else { return false }

        var lastFrame: CGRect?
        var stableFrames = 0

        for attempt in 0..<timing.settleMaxAttempts {
            if Task.isCancelled {
                return false
            }

            if let frame = await driver.statusItemFrame(target),
               frame.width > 4,
               bars.contains(where: { $0.intersects(frame) }) {
                if frame == lastFrame {
                    stableFrames += 1
                } else {
                    stableFrames = 1
                    lastFrame = frame
                }
                if stableFrames >= timing.settleRequiredStableFrames {
                    return true
                }
            } else {
                lastFrame = nil
                stableFrames = 0
            }

            if attempt + 1 < timing.settleMaxAttempts {
                do {
                    try await Task.sleep(nanoseconds: timing.settlePollIntervalNanoseconds)
                } catch {
                    return false
                }
            }
        }
        return false
    }

    private func runCloseWatch(
        target: MenuBarAXExtraTarget,
        outcome: MenuBarPressWatchOutcome,
        operationID: UUID
    ) async {
        switch outcome {
        case .openedWindows(let trackedIDs) where !trackedIDs.isEmpty:
            for _ in 0..<timing.closeWatchMaxAttempts {
                if Task.isCancelled { break }
                let currentWindows = await driver.onScreenWindows(for: target.pid)
                if currentWindows.isDisjoint(with: trackedIDs) {
                    break
                }
                do {
                    try await Task.sleep(nanoseconds: timing.closeWatchPollIntervalNanoseconds)
                } catch {
                    break
                }
            }
        case .openedWindows, .activatedOrTrackedMenu, .noResponse:
            try? await Task.sleep(nanoseconds: timing.emptyWindowGraceNanoseconds)
        }

        await restoreLentIfNeeded(bundleID: target.bundleID)
        if activeOperationID == operationID {
            activeCloseWatchTask = nil
        }
    }

    private func restoreLentIfNeeded(bundleID: String) async {
        guard activeLentBundleID == bundleID else { return }
        activeLentBundleID = nil
        _ = await driver.lend(bundleID: bundleID, visible: false)
    }
}

// MARK: - 5. Live System Driver & AX Service Helpers

/// Sendable box for forwarding `AXUIElement` to dedicated background AX queues.
private struct AXElementBox: @unchecked Sendable {
    let element: AXUIElement
}

/// Low-level safe `AXUIElement` helpers without force-unwrapping.
public enum MenuBarAXHelpers {
    public static func safeCastAXElement(_ ref: CFTypeRef?) -> AXUIElement? {
        guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(ref, to: AXUIElement.self)
    }

    public static func safeCastAXValue(_ ref: CFTypeRef?) -> AXValue? {
        guard let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        return unsafeBitCast(ref, to: AXValue.self)
    }

    public static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    public static func children(of element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    public static func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        guard let text = attribute(element, name) as? String, !text.isEmpty else { return nil }
        return text
    }

    public static func frame(of element: AXUIElement) -> CGRect? {
        guard let posVal = safeCastAXValue(attribute(element, kAXPositionAttribute)),
              let sizeVal = safeCastAXValue(attribute(element, kAXSizeAttribute)) else {
            return nil
        }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal, .cgPoint, &origin),
              AXValueGetValue(sizeVal, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    public static func extrasElements(for pid: pid_t, messagingTimeout: Float = 0.25) -> [AXUIElement] {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, messagingTimeout)
        guard let extrasBar = safeCastAXElement(attribute(appElement, "AXExtrasMenuBar")) else {
            return []
        }
        let items = children(of: extrasBar)
        for item in items {
            AXUIElementSetMessagingTimeout(item, messagingTimeout)
        }
        return items
    }

    public static func onScreenWindows(for pid: pid_t) -> Set<CGWindowID> {
        let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        var ids = Set<CGWindowID>()
        for entry in infoList {
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t, ownerPID == pid else {
                continue
            }
            if let windowID = entry[kCGWindowNumber as String] as? CGWindowID {
                ids.insert(windowID)
            }
        }
        return ids
    }
}

/// High-level AX menu bar service coordinating scanning, menu snapshot extraction, and async element presses.
public enum MenuBarAXMenuService {
    private static let pressQueue = DispatchQueue(
        label: "com.modiv.menubar.ax.press",
        qos: .userInitiated,
        attributes: .concurrent
    )

    /// Scans `AXExtrasMenuBar` items across the supplied `(pid, bundleID)` list in parallel.
    public static func scanExtras(
        apps: [(pid: pid_t, bundleID: String)],
        messagingTimeout: Float = 0.25
    ) -> [MenuBarAXExtraTarget] {
        guard !apps.isEmpty else { return [] }
        let lock = NSLock()
        var results: [MenuBarAXExtraTarget] = []
        DispatchQueue.concurrentPerform(iterations: apps.count) { index in
            let entry = apps[index]
            let items = MenuBarAXHelpers.extrasElements(for: entry.pid, messagingTimeout: messagingTimeout)
            let targets = items.enumerated().map { offset, element in
                MenuBarAXExtraTarget(
                    bundleID: entry.bundleID,
                    pid: entry.pid,
                    index: offset,
                    title: MenuBarAXHelpers.stringAttribute(element, kAXTitleAttribute)
                )
            }
            lock.withLock {
                results.append(contentsOf: targets)
            }
        }
        return results
    }

    /// Reads and parses the `kAXMenuRole` subtree for the specified extras target.
    public static func fetchMenuSnapshot(
        for target: MenuBarAXExtraTarget,
        limits: MenuBarAXMenuLimits = .default,
        messagingTimeout: Float = 0.25
    ) -> MenuBarAXMenuSnapshot? {
        let items = MenuBarAXHelpers.extrasElements(for: target.pid, messagingTimeout: messagingTimeout)
        guard items.indices.contains(target.index) else { return nil }
        let node = LiveMenuBarAXNode(element: items[target.index], messagingTimeout: messagingTimeout)
        return MenuBarAXMenuParser.parse(fromExtrasItem: node, limits: limits)
    }

    /// Synchronously performs `kAXPressAction` on an `AXUIElement` with a bounded messaging timeout.
    @discardableResult
    public static func pressElement(_ element: AXUIElement, timeout: Float = 1.0) -> AXError {
        AXUIElementSetMessagingTimeout(element, timeout)
        return AXUIElementPerformAction(element, kAXPressAction as CFString)
    }

    /// Performs `kAXPressAction` off the main thread on a dedicated concurrent queue.
    public static func pressElementAsync(_ element: AXUIElement, timeout: Float = 1.0) {
        let box = AXElementBox(element: element)
        pressQueue.async {
            _ = pressElement(box.element, timeout: timeout)
        }
    }
}

/// Production `MenuBarOpenInPlaceDriver` backed by Accessibility, CoreGraphics, and AppKit.
public final class LiveMenuBarOpenInPlaceDriver: MenuBarOpenInPlaceDriver {
    public typealias LendHandler = @Sendable (String, Bool) async -> Bool

    private let lendHandler: LendHandler
    private let timing: MenuBarOpenInPlaceTiming
    private let pressQueue = DispatchQueue(
        label: "com.modiv.menubar.ax.openinplace.press",
        qos: .userInitiated,
        attributes: .concurrent
    )

    public init(
        timing: MenuBarOpenInPlaceTiming = .default,
        lendHandler: @escaping LendHandler
    ) {
        self.timing = timing
        self.lendHandler = lendHandler
    }

    public func pressAndWatch(_ target: MenuBarAXExtraTarget) async -> MenuBarPressWatchOutcome {
        let beforeWindows = MenuBarAXHelpers.onScreenWindows(for: target.pid)
        let wasFrontmost = await MainActor.run {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid
        }

        let pressError: AXError? = await withCheckedContinuation { continuation in
            pressQueue.async {
                let items = MenuBarAXHelpers.extrasElements(for: target.pid)
                guard items.indices.contains(target.index) else {
                    continuation.resume(returning: nil)
                    return
                }
                let err = MenuBarAXMenuService.pressElement(items[target.index], timeout: 1.0)
                continuation.resume(returning: err)
            }
        }

        guard let pressError else { return .noResponse }

        // Apps that synchronously track a menu time out (`cannotComplete`) until the menu closes.
        if pressError == .cannotComplete {
            let newWindows = MenuBarAXHelpers.onScreenWindows(for: target.pid).subtracting(beforeWindows)
            return newWindows.isEmpty ? .activatedOrTrackedMenu : .openedWindows(newWindows)
        }

        for attempt in 0..<timing.pressWatchPollCount {
            if Task.isCancelled { return .noResponse }

            let newWindows = MenuBarAXHelpers.onScreenWindows(for: target.pid).subtracting(beforeWindows)
            if !newWindows.isEmpty {
                return .openedWindows(newWindows)
            }

            let isFrontmost = await MainActor.run {
                NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid
            }
            if !wasFrontmost && isFrontmost {
                return .activatedOrTrackedMenu
            }

            if attempt + 1 < timing.pressWatchPollCount {
                do {
                    try await Task.sleep(nanoseconds: timing.pressWatchPollIntervalNanoseconds)
                } catch {
                    return .noResponse
                }
            }
        }

        return .noResponse
    }

    public func lend(bundleID: String, visible: Bool) async -> Bool {
        await lendHandler(bundleID, visible)
    }

    public func statusItemFrame(_ target: MenuBarAXExtraTarget) async -> CGRect? {
        await withCheckedContinuation { continuation in
            pressQueue.async {
                let items = MenuBarAXHelpers.extrasElements(for: target.pid)
                guard items.indices.contains(target.index) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: MenuBarAXHelpers.frame(of: items[target.index]))
            }
        }
    }

    public func menuBarFrames() async -> [CGRect] {
        await MainActor.run {
            let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? 0
            return NSScreen.screens.map { screen in
                let barHeight = max(40, screen.frame.maxY - screen.visibleFrame.maxY)
                return CGRect(
                    x: screen.frame.minX,
                    y: primaryMaxY - screen.frame.maxY,
                    width: screen.frame.width,
                    height: barHeight
                )
            }
        }
    }

    public func onScreenWindows(for pid: pid_t) async -> Set<CGWindowID> {
        MenuBarAXHelpers.onScreenWindows(for: pid)
    }

    public func activateApp(pid: pid_t) async {
        await MainActor.run {
            _ = NSRunningApplication(processIdentifier: pid)?.activate()
        }
    }
}
