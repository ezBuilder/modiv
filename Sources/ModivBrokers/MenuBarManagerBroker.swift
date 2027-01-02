import AppKit
import CoreGraphics
import Foundation

// MARK: - Data Models

public enum MenuBarItemSection: String, Codable, Sendable, CaseIterable, Identifiable {
    case visible
    case hidden
    case alwaysHidden

    public var id: String { rawValue }
}

public struct NotchGeometrySnapshot: Sendable, Equatable {
    public let hasNotch: Bool
    public let screenWidth: CGFloat
    public let screenHeight: CGFloat
    public let menuBarHeight: CGFloat
    public let notchWidth: CGFloat
    public let notchFrame: CGRect
    public let leftSafeWidth: CGFloat
    public let rightSafeWidth: CGFloat
    public let displayName: String

    public init(
        hasNotch: Bool,
        screenWidth: CGFloat,
        screenHeight: CGFloat,
        menuBarHeight: CGFloat,
        notchWidth: CGFloat,
        notchFrame: CGRect,
        leftSafeWidth: CGFloat,
        rightSafeWidth: CGFloat,
        displayName: String
    ) {
        self.hasNotch = hasNotch
        self.screenWidth = screenWidth
        self.screenHeight = screenHeight
        self.menuBarHeight = menuBarHeight
        self.notchWidth = notchWidth
        self.notchFrame = notchFrame
        self.leftSafeWidth = leftSafeWidth
        self.rightSafeWidth = rightSafeWidth
        self.displayName = displayName
    }
}

public struct MenuBarIconEntry: Identifiable, Sendable, Equatable {
    public let id: Int
    public let ownerPID: Int32
    public let ownerName: String
    public let bundleID: String
    public let title: String
    /// X coordinate relative to the analyzed screen's left edge.
    public let x: CGFloat
    public let width: CGFloat
    public let height: CGFloat
    public let isHiddenBehindNotch: Bool
    public let section: MenuBarItemSection
    public let barrierPosition: MenuBarBarrierPosition
    public let isOwnerKnown: Bool
    public let isSystemHost: Bool

    public init(
        id: Int,
        ownerPID: Int32,
        ownerName: String,
        bundleID: String,
        title: String,
        x: CGFloat,
        width: CGFloat,
        height: CGFloat,
        isHiddenBehindNotch: Bool,
        section: MenuBarItemSection,
        barrierPosition: MenuBarBarrierPosition = .unknown,
        isOwnerKnown: Bool = true,
        isSystemHost: Bool = false
    ) {
        self.id = id
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.bundleID = bundleID
        self.title = title
        self.x = x
        self.width = width
        self.height = height
        self.isHiddenBehindNotch = isHiddenBehindNotch
        self.section = section
        self.barrierPosition = barrierPosition
        self.isOwnerKnown = isOwnerKnown
        self.isSystemHost = isSystemHost
    }
}

public struct MenuBarOverflowConfig: Codable, Sendable, Equatable {
    public var separatorEnabled: Bool
    public var isCollapsed: Bool
    public var showSecondaryIceBar: Bool
    public var autoCollapseSeconds: Int
    public var sectionOverrides: [String: MenuBarItemSection]
    public var hoverToExpandEnabled: Bool
    /// macOS 27+ native ControlCenter switch mode (opt-in, default `false`).
    public var nativeSwitchEnabled: Bool
    /// Bundle IDs explicitly kept visible in the menu bar when native switch mode is active.
    public var keptBundleIDs: [String]
    /// Base64-encoded security-scoped bookmark for `group.com.apple.controlcenter/Library/Preferences`.
    public var nativeSwitchFolderBookmarkBase64: String?

    private enum CodingKeys: String, CodingKey {
        case separatorEnabled
        case isCollapsed
        case showSecondaryIceBar
        case autoCollapseSeconds
        case sectionOverrides
        case hoverToExpandEnabled
        case nativeSwitchEnabled
        case keptBundleIDs
        case nativeSwitchFolderBookmarkBase64
    }

    public init(
        separatorEnabled: Bool = false,
        isCollapsed: Bool = false,
        showSecondaryIceBar: Bool = true,
        autoCollapseSeconds: Int = 10,
        sectionOverrides: [String: MenuBarItemSection] = [:],
        hoverToExpandEnabled: Bool = false,
        nativeSwitchEnabled: Bool = MenuBarSwitchPolicy.defaultEnabled,
        keptBundleIDs: [String] = [],
        nativeSwitchFolderBookmarkBase64: String? = nil
    ) {
        self.separatorEnabled = separatorEnabled
        self.isCollapsed = isCollapsed
        self.showSecondaryIceBar = showSecondaryIceBar
        self.autoCollapseSeconds = max(0, autoCollapseSeconds)
        self.sectionOverrides = sectionOverrides
        self.hoverToExpandEnabled = hoverToExpandEnabled
        self.nativeSwitchEnabled = nativeSwitchEnabled
        self.keptBundleIDs = Array(Set(keptBundleIDs)).sorted()
        self.nativeSwitchFolderBookmarkBase64 = nativeSwitchFolderBookmarkBase64
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.separatorEnabled = try container.decodeIfPresent(Bool.self, forKey: .separatorEnabled) ?? false
        self.isCollapsed = try container.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
        self.showSecondaryIceBar = try container.decodeIfPresent(Bool.self, forKey: .showSecondaryIceBar) ?? true
        let decodedSeconds = try container.decodeIfPresent(Int.self, forKey: .autoCollapseSeconds) ?? 10
        self.autoCollapseSeconds = max(0, decodedSeconds)
        self.hoverToExpandEnabled = try container.decodeIfPresent(Bool.self, forKey: .hoverToExpandEnabled) ?? false
        self.nativeSwitchEnabled = try container.decodeIfPresent(Bool.self, forKey: .nativeSwitchEnabled) ?? MenuBarSwitchPolicy.defaultEnabled
        let rawKept = try container.decodeIfPresent([String].self, forKey: .keptBundleIDs) ?? []
        self.keptBundleIDs = Array(Set(rawKept)).sorted()
        self.nativeSwitchFolderBookmarkBase64 = try container.decodeIfPresent(String.self, forKey: .nativeSwitchFolderBookmarkBase64)

        if let rawOverrides = try container.decodeIfPresent([String: String].self, forKey: .sectionOverrides) {
            var parsed: [String: MenuBarItemSection] = [:]
            for (key, rawValue) in rawOverrides {
                if let section = MenuBarItemSection(rawValue: rawValue) {
                    parsed[key] = section
                }
            }
            self.sectionOverrides = parsed
        } else {
            self.sectionOverrides = [:]
        }
    }
}

public struct MenuBarNativeSwitchStatus: Sendable, Equatable {
    public let isSupportedOS: Bool
    public let isEnabled: Bool
    public let hasFolderAccess: Bool
    public let isEffectiveActive: Bool
    public let hiddenCount: Int
    public let ledgerOwners: [String]
    public let isRecoveryReady: Bool
    public let isAllAppsAccessibilityTrusted: Bool

    public init(
        isSupportedOS: Bool,
        isEnabled: Bool,
        hasFolderAccess: Bool,
        isEffectiveActive: Bool,
        hiddenCount: Int,
        ledgerOwners: [String],
        isRecoveryReady: Bool,
        isAllAppsAccessibilityTrusted: Bool
    ) {
        self.isSupportedOS = isSupportedOS
        self.isEnabled = isEnabled
        self.hasFolderAccess = hasFolderAccess
        self.isEffectiveActive = isEffectiveActive
        self.hiddenCount = hiddenCount
        self.ledgerOwners = ledgerOwners
        self.isRecoveryReady = isRecoveryReady
        self.isAllAppsAccessibilityTrusted = isAllAppsAccessibilityTrusted
    }
}

public struct MenuBarAnalysisSnapshot: Sendable, Equatable {
    public let geometry: NotchGeometrySnapshot
    public let items: [MenuBarIconEntry]
    public let occupiedRightWidth: CGFloat
    public let overflowCount: Int
    public let config: MenuBarOverflowConfig
    public let dividerOrder: MenuBarDividerOrder
    public let lastCollapseRefusedOrder: MenuBarDividerOrder?

    public var rightOccupancyPercent: Double {
        guard geometry.rightSafeWidth > 1 else { return 0 }
        return min(150.0, Double(occupiedRightWidth / geometry.rightSafeWidth) * 100.0)
    }

    public init(
        geometry: NotchGeometrySnapshot,
        items: [MenuBarIconEntry],
        occupiedRightWidth: CGFloat,
        overflowCount: Int,
        config: MenuBarOverflowConfig,
        dividerOrder: MenuBarDividerOrder = .unknown,
        lastCollapseRefusedOrder: MenuBarDividerOrder? = nil
    ) {
        self.geometry = geometry
        self.items = items
        self.occupiedRightWidth = occupiedRightWidth
        self.overflowCount = overflowCount
        self.config = config
        self.dividerOrder = dividerOrder
        self.lastCollapseRefusedOrder = lastCollapseRefusedOrder
    }
}

// MARK: - MenuBarManagerBroker

/// Flagship #5 menu bar overflow, notch geometry, and collapsible separator broker.
/// - `NSScreen.auxiliaryTopRightArea` notch geometry measurement
/// - `CGWindowListCopyWindowInfo` Layer-25 menu bar icon inspection (screen-scoped)
/// - `NSStatusItem` variable-length barrier control (Ice / Hidden Bar pattern)
public final class MenuBarManagerBroker: @unchecked Sendable {
    public static let shared = MenuBarManagerBroker()

    private let lock = NSLock()
    private var config = MenuBarOverflowConfig()
    private var isSuspended: Bool = false
    private var lifecycleGeneration: UInt64 = 0
    private var localizedTooltip: String = "Modiv Menu Bar Overflow"
    private var localizedToggleA11yLabel: String = "Menu Bar Toggle"
    private var lastCollapseRefusedOrder: MenuBarDividerOrder?

    // AppKit NSStatusItem and timers (main thread only)
    private var toggleStatusItem: NSStatusItem?
    private var collapsibleBarrierItem: NSStatusItem?
    private var statusItemsSettled = false
    private var settleWorkItem: DispatchWorkItem?
    private var autoCollapseWorkItem: DispatchWorkItem?
    private var hoverDwellWorkItem: DispatchWorkItem?
    private var hoverGlobalMonitor: Any?

    // Dual-Mode native switch subsystem (macOS 27+ opt-in; barrier fallback when inactive)
    private let switchBackend: any MenuBarSwitchBackend
    private let switchLedgerStore: any MenuBarLedgerStore
    private let switchController: MenuBarSwitchController
    private let resyncDelaySeconds: TimeInterval
    private let isSupportedOSProvider: @Sendable () -> Bool
    private let customOpenInPlaceDriver: (any MenuBarOpenInPlaceDriver)?
    private let enableSystemObservers: Bool
    private var openInPlaceCoordinator: MenuBarOpenInPlaceCoordinator?
    private var isSwitchWriteOwner: Bool = true
    private var bundleDeletionWatcher: BundleDeletionWatcher?
    private var resyncWorkItem: DispatchWorkItem?
    private var resyncScheduledCount: Int = 0
    private var runningAppsObservation: NSKeyValueObservation?
    private var wakeObserver: NSObjectProtocol?
    private var screenUnlockObserver: NSObjectProtocol?

    public var onConfigChanged: (@Sendable (MenuBarOverflowConfig) -> Void)?
    public var onPersistConfig: (@Sendable (String) -> Void)?
    public var onToggleIceBarRequested: (@Sendable (Bool) -> Void)?
    public var onCollapseRefused: (@Sendable (MenuBarDividerOrder) -> Void)?
    public var onResyncScheduled: (@Sendable (String, TimeInterval) -> Void)?

    public static var defaultLedgerFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("app.ezbuilder.modiv", isDirectory: true)
            .appendingPathComponent("menubar_switch_ledger.json", isDirectory: false)
    }

    public init(
        switchBackend: (any MenuBarSwitchBackend)? = nil,
        ledgerStore: (any MenuBarLedgerStore)? = nil,
        selfBundleID: String = Bundle.main.bundleIdentifier ?? "",
        resyncDelaySeconds: TimeInterval = 3.0,
        isSupportedOSProvider: @escaping @Sendable () -> Bool = { MenuBarSwitchPolicy.isSupportedOSVersion },
        openInPlaceDriver: (any MenuBarOpenInPlaceDriver)? = nil,
        enableSystemObservers: Bool = true
    ) {
        let resolvedBackend = switchBackend ?? ControlCenterPreferencesBackend()
        let resolvedLedger = ledgerStore ?? FileMenuBarLedgerStore(fileURL: Self.defaultLedgerFileURL)
        self.switchBackend = resolvedBackend
        self.switchLedgerStore = resolvedLedger
        self.switchController = MenuBarSwitchController(
            backend: resolvedBackend,
            ledgerStore: resolvedLedger,
            selfBundleID: selfBundleID
        )
        self.resyncDelaySeconds = max(0, resyncDelaySeconds)
        self.isSupportedOSProvider = isSupportedOSProvider
        self.customOpenInPlaceDriver = openInPlaceDriver
        self.enableSystemObservers = enableSystemObservers
    }

    deinit {
        cancelPendingNativeSwitchResync()
        stopNativeSwitchObservers()
        stopBundleDeletionWatcher()
        // `self` cannot be captured weakly here, so clean up directly.
        if Thread.isMainThread { removeStatusItemsOnMain() }
    }

    // MARK: - Localized Labels (Injected from ModivCore)

    public func setLocalizedLabels(tooltip: String, toggleAccessibilityLabel: String) {
        lock.lock()
        localizedTooltip = tooltip
        localizedToggleA11yLabel = toggleAccessibilityLabel
        lock.unlock()

        let work = { [weak self] in
            guard let self else { return }
            let labels = self.currentLabels()
            if let btn = self.toggleStatusItem?.button {
                btn.toolTip = labels.tooltip
                btn.setAccessibilityLabel(labels.a11y)
                btn.image?.accessibilityDescription = labels.a11y
            }
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    private func currentLabels() -> (tooltip: String, a11y: String) {
        lock.lock()
        defer { lock.unlock() }
        return (localizedTooltip, localizedToggleA11yLabel)
    }

    // MARK: - Lifecycle

    public func isCurrentlySuspended() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isSuspended
    }

    public func activate() {
        lock.lock()
        isSuspended = false
        lifecycleGeneration &+= 1
        let gen = lifecycleGeneration
        lock.unlock()
        reconcileStatusItems(generation: gen)
    }

    public func suspend() {
        lock.lock()
        isSuspended = true
        lifecycleGeneration &+= 1
        let gen = lifecycleGeneration
        lock.unlock()
        cancelPendingNativeSwitchResync()
        stopNativeSwitchObservers()
        scheduleRemovalOnMain(generation: gen)
    }

    public func teardown() {
        lock.lock()
        isSuspended = true
        lifecycleGeneration &+= 1
        let gen = lifecycleGeneration
        lock.unlock()
        cancelPendingNativeSwitchResync()
        stopNativeSwitchObservers()
        stopBundleDeletionWatcher()
        scheduleRemovalOnMain(generation: gen)
    }

    private func currentGenerationAndSuspension() -> (generation: UInt64, suspended: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (lifecycleGeneration, isSuspended)
    }

    private func scheduleRemovalOnMain(generation: UInt64) {
        let work = { [weak self] in
            guard let self else { return }
            let state = self.currentGenerationAndSuspension()
            guard state.generation == generation else { return }
            self.removeStatusItemsOnMain()
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    // MARK: - Config Persistence (Vault-Only JSON)

    public func currentConfig() -> MenuBarOverflowConfig {
        lock.lock()
        defer { lock.unlock() }
        return config
    }

    public func exportConfigJSON() -> String {
        lock.lock()
        let copy = config
        lock.unlock()
        guard let data = try? JSONEncoder().encode(copy),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    public func importConfigJSON(_ json: String) {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(MenuBarOverflowConfig.self, from: data) else {
            return
        }
        lock.lock()
        config = decoded
        let gen = lifecycleGeneration
        lock.unlock()
        reconcileStatusItems(generation: gen)
    }

    public func updateConfig(_ mutate: (inout MenuBarOverflowConfig) -> Void) {
        lock.lock()
        mutate(&config)
        config.autoCollapseSeconds = max(0, config.autoCollapseSeconds)
        let copy = config
        let gen = lifecycleGeneration
        let persist = onPersistConfig
        let cb = onConfigChanged
        lock.unlock()

        reconcileStatusItems(generation: gen)
        if let data = try? JSONEncoder().encode(copy), let json = String(data: data, encoding: .utf8) {
            persist?(json)
        }
        DispatchQueue.main.async { cb?(copy) }
    }

    /// Legacy section override setter retained for API compatibility.
    /// Public macOS APIs cannot move other apps' status items across the divider.
    public func setSection(_ section: MenuBarItemSection, for bundleKey: String) {
        updateConfig { cfg in
            cfg.sectionOverrides[bundleKey] = section
        }
    }

    public func setHoverToExpandEnabled(_ enabled: Bool) {
        updateConfig { cfg in
            cfg.hoverToExpandEnabled = enabled
        }
    }

    // MARK: - Notch Geometry Measurement

    public func measureNotchGeometry(for screen: NSScreen? = nil) -> NotchGeometrySnapshot {
        let target = screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let s = target else {
            return NotchGeometrySnapshot(
                hasNotch: false,
                screenWidth: 1440,
                screenHeight: 900,
                menuBarHeight: 28,
                notchWidth: 188,
                notchFrame: CGRect(x: 626, y: 872, width: 188, height: 28),
                leftSafeWidth: 626,
                rightSafeWidth: 626,
                displayName: "Display"
            )
        }
        return Self.computeGeometry(
            frame: s.frame,
            visibleFrame: s.visibleFrame,
            auxTopLeft: s.auxiliaryTopLeftArea,
            auxTopRight: s.auxiliaryTopRightArea,
            displayName: s.localizedName
        )
    }

    /// Pure geometry calculation (unit-testable).
    public static func computeGeometry(
        frame: CGRect,
        visibleFrame: CGRect,
        auxTopLeft: CGRect?,
        auxTopRight: CGRect?,
        displayName: String = "Built-in"
    ) -> NotchGeometrySnapshot {
        let leftW = auxTopLeft?.width ?? 0
        let rightW = auxTopRight?.width ?? 0
        let hasNotch = leftW > 0 && rightW > 0
        let barHeight = max(24, (auxTopRight?.height ?? (frame.maxY - visibleFrame.maxY)))

        if hasNotch {
            let notchW = max(120, frame.width - leftW - rightW)
            let notchX = frame.minX + leftW
            let notchY = frame.maxY - barHeight
            return NotchGeometrySnapshot(
                hasNotch: true,
                screenWidth: frame.width,
                screenHeight: frame.height,
                menuBarHeight: barHeight,
                notchWidth: notchW,
                notchFrame: CGRect(x: notchX, y: notchY, width: notchW, height: barHeight),
                leftSafeWidth: leftW,
                rightSafeWidth: rightW,
                displayName: displayName
            )
        } else {
            let virtualPillW: CGFloat = 196
            let halfSafe = max(0, (frame.width - virtualPillW) / 2.0)
            let pillX = frame.midX - virtualPillW / 2.0
            let pillY = frame.maxY - barHeight
            return NotchGeometrySnapshot(
                hasNotch: false,
                screenWidth: frame.width,
                screenHeight: frame.height,
                menuBarHeight: barHeight,
                notchWidth: virtualPillW,
                notchFrame: CGRect(x: pillX, y: pillY, width: virtualPillW, height: barHeight),
                leftSafeWidth: halfSafe,
                rightSafeWidth: halfSafe,
                displayName: displayName
            )
        }
    }

    // MARK: - Divider Order Inspection

    public func currentDividerOrder() -> MenuBarDividerOrder {
        guard Thread.isMainThread else {
            return .unknown
        }
        let barrierMinX = collapsibleBarrierItem?.button?.window?.frame.minX
        let toggleMinX = toggleStatusItem?.button?.window?.frame.minX
        return MenuBarLogic.evaluateDividerOrder(barrierMinX: barrierMinX, toggleMinX: toggleMinX)
    }

    private func currentBarrierLocalMinX(for screenFrame: CGRect) -> CGFloat? {
        guard Thread.isMainThread,
              let windowFrame = collapsibleBarrierItem?.button?.window?.frame else {
            return nil
        }
        let midX = windowFrame.midX
        guard midX >= screenFrame.minX && midX <= screenFrame.maxX else {
            return nil
        }
        return MenuBarLogic.localX(globalX: windowFrame.minX, screenMinX: screenFrame.minX)
    }

    // MARK: - Layer 25 Menu Bar Icon Analysis (Multi-Monitor Scoped)

    public func analyzeMenuBar(for screen: NSScreen? = nil) -> MenuBarAnalysisSnapshot {
        let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first
        let primaryHeight = NSScreen.screens.first?.frame.height ?? targetScreen?.frame.height ?? 900
        let screenFrame = targetScreen?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let geo = measureNotchGeometry(for: targetScreen)
        let cfg = currentConfig()

        let screenBounds = MenuBarScreenBounds(
            appKitFrame: screenFrame,
            primaryScreenHeight: primaryHeight,
            menuBarHeight: geo.menuBarHeight,
            hasNotch: geo.hasNotch,
            notchFrame: geo.notchFrame,
            leftSafeWidth: geo.leftSafeWidth,
            rightSafeWidth: geo.rightSafeWidth
        )

        let barrierLocalX = currentBarrierLocalMinX(for: screenFrame)
        let order = currentDividerOrder()

        lock.lock()
        let refusedOrder = lastCollapseRefusedOrder
        lock.unlock()

        let options: CGWindowListOption = [.optionOnScreenOnly]
        let rawList = (CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]) ?? []

        var parsed: [MenuBarIconEntry] = []

        for dict in rawList {
            let layer = dict[kCGWindowLayer as String] as? Int ?? 0
            guard layer == 25 else { continue }
            guard let boundsDict = dict[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width >= 10, bounds.width <= 340,
                  bounds.height >= 14, bounds.height <= 48 else {
                continue
            }

            // Strictly filter to the selected screen's menu bar band (CG top-left coords)
            guard MenuBarLogic.belongsToScreen(windowBounds: bounds, screen: screenBounds) else {
                continue
            }

            let localMinX = MenuBarLogic.localX(globalX: bounds.minX, screenMinX: screenBounds.screenMinX)

            // Exclude wide left-side app menu titles
            if localMinX < screenBounds.leftSafeWidth * 0.45 && bounds.width > 120 {
                continue
            }

            let wid = dict[kCGWindowNumber as String] as? Int ?? 0
            let pid = dict[kCGWindowOwnerPID as String] as? Int32 ?? 0
            let rawOwnerName = (dict[kCGWindowOwnerName as String] as? String) ?? ""
            let rawTitle = (dict[kCGWindowName as String] as? String) ?? ""

            let runningApp = pid > 0 ? NSRunningApplication(processIdentifier: pid) : nil
            let owner = MenuBarLogic.resolveOwner(
                runningAppName: runningApp?.localizedName,
                runningAppBundleID: runningApp?.bundleIdentifier,
                windowOwnerName: rawOwnerName,
                windowTitle: rawTitle
            )

            let displayName: String
            let resolvedBundleID: String
            let isOwnerKnown: Bool
            let isSystemHost: Bool

            switch owner {
            case .app(let name, let bundleID):
                displayName = name
                resolvedBundleID = bundleID
                isOwnerKnown = true
                isSystemHost = false
            case .systemHost(let hostName, let itemTitle):
                displayName = itemTitle ?? hostName
                resolvedBundleID = ""
                isOwnerKnown = false
                isSystemHost = true
            case .unknown(let fallbackLabel):
                displayName = fallbackLabel
                resolvedBundleID = ""
                isOwnerKnown = false
                isSystemHost = false
            }

            let hiddenByNotch = MenuBarLogic.isHiddenBehindNotch(
                localMinX: localMinX,
                width: bounds.width,
                screen: screenBounds
            )
            let position = MenuBarLogic.barrierPosition(
                itemLocalMinX: localMinX,
                barrierLocalMinX: barrierLocalX
            )

            let section: MenuBarItemSection
            if position == .leftOfBarrier || hiddenByNotch {
                section = .hidden
            } else {
                section = .visible
            }

            parsed.append(MenuBarIconEntry(
                id: wid,
                ownerPID: pid,
                ownerName: displayName,
                bundleID: resolvedBundleID,
                title: rawTitle,
                x: localMinX,
                width: bounds.width,
                height: bounds.height,
                isHiddenBehindNotch: hiddenByNotch,
                section: section,
                barrierPosition: position,
                isOwnerKnown: isOwnerKnown,
                isSystemHost: isSystemHost
            ))
        }

        // Sort right to left in screen-relative coordinates
        parsed.sort { $0.x > $1.x }

        let occupiedRight = MenuBarLogic.computeOccupiedRightWidth(
            items: parsed.map { (localX: $0.x, width: $0.width) },
            screen: screenBounds
        )
        let overflowCount = parsed.filter { $0.isHiddenBehindNotch || $0.section != .visible }.count

        return MenuBarAnalysisSnapshot(
            geometry: geo,
            items: parsed,
            occupiedRightWidth: occupiedRight,
            overflowCount: overflowCount,
            config: cfg,
            dividerOrder: order,
            lastCollapseRefusedOrder: refusedOrder
        )
    }

    // MARK: - Collapsible NSStatusItem Separator Control (Ice / Hidden Bar Pattern)

    public func toggleOverflowCollapsed() {
        updateConfig { cfg in
            cfg.isCollapsed.toggle()
        }
    }

    public func expandOverflow() {
        updateConfig { cfg in
            cfg.separatorEnabled = true
            cfg.isCollapsed = false
        }
    }

    /// Always forces the barrier open regardless of divider ordering.
    public func forceExpand() {
        lock.lock()
        lastCollapseRefusedOrder = nil
        lock.unlock()
        updateConfig { cfg in
            cfg.isCollapsed = false
        }
    }

    public func setSeparatorEnabled(_ enabled: Bool) {
        updateConfig { cfg in
            cfg.separatorEnabled = enabled
            if !enabled {
                cfg.isCollapsed = false
            }
        }
    }

    private func reconcileStatusItems(generation: UInt64) {
        let cfg = currentConfig()
        let work = { [weak self] in
            guard let self else { return }
            let state = self.currentGenerationAndSuspension()
            guard state.generation == generation, !state.suspended else {
                return
            }

            guard cfg.separatorEnabled else {
                self.removeStatusItemsOnMain()
                return
            }

            self.ensureStatusItemsOnMain()
            guard self.statusItemsSettled || !cfg.isCollapsed else {
                // New items have no final position yet: judging the order now could
                // misread it as reversed and overwrite the saved collapsed state.
                self.applyCollapsedStateOnMain(collapsed: false)
                self.syncHoverMonitorOnMain(generation: generation)
                return
            }
            let appliedCollapsed = self.applyCollapsedStateOnMain(collapsed: cfg.isCollapsed)

            // If collapse was refused due to reversed divider order, persist uncollapsed state
            if cfg.isCollapsed && !appliedCollapsed {
                self.lock.lock()
                self.config.isCollapsed = false
                let updated = self.config
                let persist = self.onPersistConfig
                let refusedCb = self.onCollapseRefused
                let refusedOrder = self.lastCollapseRefusedOrder ?? .reversed
                let changedCb = self.onConfigChanged
                self.lock.unlock()

                if let data = try? JSONEncoder().encode(updated),
                   let json = String(data: data, encoding: .utf8) {
                    persist?(json)
                }
                refusedCb?(refusedOrder)
                changedCb?(updated)
            }

            // Centralized auto-collapse scheduling on every state change
            self.rescheduleAutoCollapseOnMain(generation: generation)
            // Opt-in hover-to-expand monitor sync
            self.syncHoverMonitorOnMain(generation: generation)
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    private func ensureStatusItemsOnMain() {
        let isCreating = toggleStatusItem == nil || collapsibleBarrierItem == nil
        // macOS places each new item to the left of existing ones, so the toggle comes first
        // and the barrier ends up on its left.
        if toggleStatusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: 22)
            item.autosaveName = "app.ezbuilder.modiv.menubar.toggle"
            let labels = currentLabels()
            if let btn = item.button {
                btn.target = self
                btn.action = #selector(handleStatusSeparatorClick(_:))
                btn.toolTip = labels.tooltip
                btn.setAccessibilityLabel(labels.a11y)
            }
            toggleStatusItem = item
        }
        if collapsibleBarrierItem == nil {
            let barrier = NSStatusBar.system.statusItem(withLength: 8)
            barrier.autosaveName = "app.ezbuilder.modiv.menubar.barrier"
            if let btn = barrier.button {
                btn.title = ""
                btn.image = nil
                btn.isEnabled = false
            }
            collapsibleBarrierItem = barrier
        }
        if isCreating { scheduleSettleOnMain() }
    }

    private func scheduleSettleOnMain() {
        statusItemsSettled = false
        settleWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.settleWorkItem = nil
            self.statusItemsSettled = true
            self.reconcileStatusItems(generation: self.currentGenerationAndSuspension().generation)
        }
        settleWorkItem = item
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .milliseconds(MenuBarLogic.statusItemSettleMilliseconds),
            execute: item
        )
    }

    /// Returns the effective collapsed state actually applied (false if collapse was refused).
    @discardableResult
    private func applyCollapsedStateOnMain(collapsed: Bool) -> Bool {
        let effectiveCollapsed: Bool
        if collapsed {
            let order = currentDividerOrder()
            if order == .reversed {
                // Refuse to collapse: barrier length 10,000 would push toggle offscreen.
                lock.lock()
                lastCollapseRefusedOrder = .reversed
                lock.unlock()
                effectiveCollapsed = false
            } else {
                lock.lock()
                lastCollapseRefusedOrder = nil
                lock.unlock()
                effectiveCollapsed = true
            }
        } else {
            lock.lock()
            lastCollapseRefusedOrder = nil
            lock.unlock()
            effectiveCollapsed = false
        }

        collapsibleBarrierItem?.length = effectiveCollapsed ? 10_000 : 6
        if let btn = toggleStatusItem?.button {
            let labels = currentLabels()
            let symbol = effectiveCollapsed ? "chevron.left.circle.fill" : "chevron.right.circle"
            let img = NSImage(systemSymbolName: symbol, accessibilityDescription: labels.a11y)
            img?.isTemplate = true
            btn.image = img
            btn.toolTip = labels.tooltip
            btn.setAccessibilityLabel(labels.a11y)
        }
        return effectiveCollapsed
    }

    private func removeStatusItemsOnMain() {
        settleWorkItem?.cancel()
        settleWorkItem = nil
        statusItemsSettled = false
        cancelAutoCollapseOnMain()
        stopHoverMonitorOnMain()
        if let item = toggleStatusItem {
            NSStatusBar.system.removeStatusItem(item)
            toggleStatusItem = nil
        }
        if let barrier = collapsibleBarrierItem {
            NSStatusBar.system.removeStatusItem(barrier)
            collapsibleBarrierItem = nil
        }
    }

    @objc private func handleStatusSeparatorClick(_ sender: Any?) {
        toggleOverflowCollapsed()
        let cfg = currentConfig()
        if cfg.showSecondaryIceBar {
            onToggleIceBarRequested?(!cfg.isCollapsed)
        }
    }

    // MARK: - Centralized Auto-Collapse Scheduling

    private func cancelAutoCollapseOnMain() {
        autoCollapseWorkItem?.cancel()
        autoCollapseWorkItem = nil
    }

    private func rescheduleAutoCollapseOnMain(generation: UInt64) {
        let state = currentGenerationAndSuspension()
        let cfg = currentConfig()
        guard state.generation == generation else { return }

        let action = MenuBarLogic.autoCollapseAction(
            isSuspended: state.suspended,
            separatorEnabled: cfg.separatorEnabled,
            isCollapsed: cfg.isCollapsed,
            autoCollapseSeconds: cfg.autoCollapseSeconds
        )

        cancelAutoCollapseOnMain()
        guard case .schedule(let delaySeconds) = action else { return }
        scheduleAutoCollapseCheckOnMain(after: delaySeconds, generation: generation)
    }

    private func scheduleAutoCollapseCheckOnMain(after seconds: Int, generation: UInt64) {
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let state = self.currentGenerationAndSuspension()
            guard state.generation == generation, !state.suspended else { return }

            let cfg = self.currentConfig()
            guard cfg.separatorEnabled, !cfg.isCollapsed, cfg.autoCollapseSeconds > 0 else {
                self.autoCollapseWorkItem = nil
                return
            }

            if MenuBarLogic.shouldDeferAutoCollapse(
                cursorInMenuBar: self.isCursorInAnyMenuBar(),
                isMenuOpen: self.isAnyMenuOpen()
            ) {
                self.scheduleAutoCollapseCheckOnMain(
                    after: MenuBarLogic.deferCheckSeconds,
                    generation: generation
                )
                return
            }

            self.autoCollapseWorkItem = nil
            self.updateConfig { $0.isCollapsed = true }
        }
        autoCollapseWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds), execute: item)
    }

    private func isCursorInAnyMenuBar() -> Bool {
        let mouse = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            let barHeight = max(
                24,
                screen.auxiliaryTopRightArea?.height ?? (screen.frame.maxY - screen.visibleFrame.maxY)
            )
            if MenuBarLogic.isCursorInMenuBar(
                mouseLocation: mouse,
                screenFrame: screen.frame,
                menuBarHeight: barHeight
            ) {
                return true
            }
        }
        return false
    }

    private func isAnyMenuOpen() -> Bool {
        if NSApp.mainMenu?.highlightedItem != nil {
            return true
        }
        if NSEvent.pressedMouseButtons != 0 && isCursorInAnyMenuBar() {
            return true
        }
        return NSApp.windows.contains { $0.isVisible && $0.level == .popUpMenu }
    }

    // MARK: - Opt-In Hover-to-Expand (No Accessibility Permission Required)

    private func syncHoverMonitorOnMain(generation: UInt64) {
        let state = currentGenerationAndSuspension()
        let cfg = currentConfig()
        guard state.generation == generation,
              !state.suspended,
              cfg.separatorEnabled,
              cfg.hoverToExpandEnabled else {
            stopHoverMonitorOnMain()
            return
        }

        if hoverGlobalMonitor != nil { return }
        hoverGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            guard let self else { return }
            self.handleGlobalMouseMoved()
        }
    }

    private func stopHoverMonitorOnMain() {
        hoverDwellWorkItem?.cancel()
        hoverDwellWorkItem = nil
        if let monitor = hoverGlobalMonitor {
            NSEvent.removeMonitor(monitor)
            hoverGlobalMonitor = nil
        }
    }

    private func handleGlobalMouseMoved() {
        let state = currentGenerationAndSuspension()
        let generation = state.generation
        let cfg = currentConfig()
        let inBar = isCursorInAnyMenuBar()

        guard MenuBarLogic.shouldTriggerHoverExpand(
            isSuspended: state.suspended,
            hoverToExpandEnabled: cfg.hoverToExpandEnabled,
            separatorEnabled: cfg.separatorEnabled,
            isCollapsed: cfg.isCollapsed,
            cursorInMenuBar: inBar
        ) else {
            hoverDwellWorkItem?.cancel()
            hoverDwellWorkItem = nil
            return
        }

        guard hoverDwellWorkItem == nil else { return }
        let dwell = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hoverDwellWorkItem = nil
            let latestState = self.currentGenerationAndSuspension()
            guard latestState.generation == generation, !latestState.suspended else { return }
            let latestCfg = self.currentConfig()
            guard MenuBarLogic.shouldTriggerHoverExpand(
                isSuspended: latestState.suspended,
                hoverToExpandEnabled: latestCfg.hoverToExpandEnabled,
                separatorEnabled: latestCfg.separatorEnabled,
                isCollapsed: latestCfg.isCollapsed,
                cursorInMenuBar: self.isCursorInAnyMenuBar()
            ) else {
                return
            }
            self.updateConfig { $0.isCollapsed = false }
        }
        hoverDwellWorkItem = dwell
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .milliseconds(MenuBarLogic.hoverDwellMilliseconds),
            execute: dwell
        )
    }

    public func estimatedMemoryBytes() -> UInt64 {
        lock.lock()
        let active = (config.separatorEnabled || config.nativeSwitchEnabled) && !isSuspended
        lock.unlock()
        return active ? 49_152 : 16_384
    }

    // MARK: - Dual-Mode Native Switch Integration (macOS 27+ Opt-In)

    public var isCurrentSwitchWriteOwner: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isSwitchWriteOwner
    }

    public var scheduledResyncCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return resyncScheduledCount
    }

    public var hasPendingResync: Bool {
        lock.lock()
        defer { lock.unlock() }
        return resyncWorkItem != nil
    }

    /// Returns a snapshot of the native macOS 27+ switch mode and recovery ledger state.
    public func nativeSwitchStatus() -> MenuBarNativeSwitchStatus {
        let cfg = currentConfig()
        let supported = isSupportedOSProvider()
        let hasFolder: Bool
        if let ccBackend = switchBackend as? ControlCenterPreferencesBackend {
            hasFolder = ccBackend.hasActiveSecurityScope || (cfg.nativeSwitchFolderBookmarkBase64?.isEmpty == false)
        } else {
            hasFolder = switchBackend.isAvailable()
        }
        let owners = switchController.managedOwners.sorted()
        let effectiveActive = supported && cfg.nativeSwitchEnabled && switchBackend.isAvailable()
        let recoveryReady = owners.isEmpty || hasFolder
        return MenuBarNativeSwitchStatus(
            isSupportedOS: supported,
            isEnabled: cfg.nativeSwitchEnabled,
            hasFolderAccess: hasFolder,
            isEffectiveActive: effectiveActive,
            hiddenCount: owners.count,
            ledgerOwners: owners,
            isRecoveryReady: recoveryReady,
            isAllAppsAccessibilityTrusted: MenuBarAXTrustChecker.isAllApplicationsTrusted()
        )
    }

    /// Updates the set of bundle IDs kept visible in the menu bar when native switch mode is active.
    public func setKeptBundleID(_ bundleID: String, kept: Bool) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        updateConfig { cfg in
            var set = Set(cfg.keptBundleIDs)
            if kept {
                set.insert(trimmed)
            } else {
                set.remove(trimmed)
            }
            cfg.keptBundleIDs = set.sorted()
        }
        _ = applyNativeSwitchPolicyIfEnabled()
    }

    /// Enables or disables native macOS 27+ switch mode.
    /// Turning it off immediately restores all Modiv-managed switches from the write-ahead ledger.
    @discardableResult
    public func setNativeSwitchEnabled(_ enabled: Bool) -> SwitchSyncResult {
        updateConfig { cfg in
            cfg.nativeSwitchEnabled = enabled
        }
        if enabled {
            return applyNativeSwitchPolicyIfEnabled()
        }
        let restore = restoreAllNativeSwitchesSync()
        return SwitchSyncResult(
            succeeded: restore.succeeded,
            hiddenOwners: [],
            restoredOwners: restore.restoredOwners,
            mendedOwners: [],
            ledgerOwners: restore.remainingLedgerOwners,
            errorDescription: restore.errorDescription
        )
    }

    /// Validates and persists a security-scoped bookmark for the ControlCenter Preferences folder.
    @discardableResult
    public func storeNativeSwitchFolderURL(_ folderURL: URL) -> Bool {
        guard ControlCenterPreferencesBackend.isMatchingPreferencesFolder(folderURL) else {
            return false
        }
        guard let bookmarkData = try? folderURL.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) else {
            return false
        }
        return activateNativeSwitchBookmark(bookmarkData)
    }

    /// Resolves and activates a security-scoped bookmark on the ControlCenter backend,
    /// refreshing and persisting it in config if macOS reports the bookmark as stale.
    @discardableResult
    public func activateNativeSwitchBookmark(_ bookmarkData: Data) -> Bool {
        guard let ccBackend = switchBackend as? ControlCenterPreferencesBackend else {
            updateConfig { cfg in
                cfg.nativeSwitchFolderBookmarkBase64 = bookmarkData.base64EncodedString()
            }
            return switchBackend.isAvailable()
        }
        do {
            let refreshed = try ccBackend.activateBookmark(bookmarkData)
            let dataToStore = refreshed ?? bookmarkData
            let encoded = dataToStore.base64EncodedString()
            if currentConfig().nativeSwitchFolderBookmarkBase64 != encoded {
                updateConfig { cfg in
                    cfg.nativeSwitchFolderBookmarkBase64 = encoded
                }
            }
            return true
        } catch {
            return false
        }
    }

    /// Presents `NSOpenPanel` pre-navigated to `group.com.apple.controlcenter/Library/Preferences`
    /// so the user can explicitly authorize folder access before enabling native switch mode.
    @MainActor
    @discardableResult
    public func requestNativeSwitchFolderAccess() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.directoryURL = ControlCenterPreferencesBackend.defaultPreferencesFolderURL
        guard panel.runModal() == .OK, let selectedURL = panel.url else {
            return false
        }
        return storeNativeSwitchFolderURL(selectedURL)
    }

    /// Synchronously restores all switches managed by Modiv's write-ahead ledger.
    /// User-hidden switches and `com.apple.` entries are never modified.
    @discardableResult
    public func restoreAllNativeSwitchesSync() -> RestoreResult {
        cancelPendingNativeSwitchResync()
        stopNativeSwitchObservers()
        stopBundleDeletionWatcher()
        _ = activateStoredBookmarkIfNeeded()
        return switchController.restoreAll()
    }

    /// Applies the configured native switch policy (`keptBundleIDs` + `mend`) if and only if
    /// this process is the Single Writer owner, native mode is enabled, OS is macOS 27+, and backend is available.
    /// Never touches system plists when disabled or unauthorized (falls back to barrier mode).
    @discardableResult
    public func applyNativeSwitchPolicyIfEnabled() -> SwitchSyncResult {
        let state: (isOwner: Bool, cfg: MenuBarOverflowConfig) = {
            lock.lock()
            defer { lock.unlock() }
            return (isSwitchWriteOwner, config)
        }()

        guard state.isOwner else {
            return SwitchSyncResult(
                succeeded: true,
                hiddenOwners: [],
                restoredOwners: [],
                ledgerOwners: switchController.managedOwners
            )
        }

        guard state.cfg.nativeSwitchEnabled, isSupportedOSProvider() else {
            stopNativeSwitchObservers()
            stopBundleDeletionWatcher()
            return SwitchSyncResult(
                succeeded: true,
                hiddenOwners: [],
                restoredOwners: [],
                ledgerOwners: switchController.managedOwners
            )
        }

        _ = activateStoredBookmarkIfNeeded()
        guard switchBackend.isAvailable() else {
            return SwitchSyncResult(
                succeeded: false,
                hiddenOwners: [],
                restoredOwners: [],
                ledgerOwners: switchController.managedOwners,
                errorDescription: String(describing: MenuBarSwitchBackendError.unauthorized)
            )
        }

        let result = switchController.reconcileOnLaunch(
            desiredEnabled: true,
            bundleIDsToHide: nil,
            keeping: Set(state.cfg.keptBundleIDs),
            mendManagedOwners: true
        )
        if result.succeeded {
            startBundleDeletionWatcherIfNeeded()
            startNativeSwitchObserversIfNeeded()
        }
        return result
    }

    /// Reconciles native macOS 27+ switches on launch or daemon handoff under the Single Writer invariant.
    /// - Parameter isDaemonOwner: Pass `true` when this process is the Single Writer owner
    ///   (CoreDaemon, or standalone UI when `isCoreDelegatedToDaemon == false`).
    ///   Pass `false` when a separate CoreDaemon owns writes so this UI process never writes or watches.
    @discardableResult
    public func reconcileNativeSwitchesOnLaunch(isDaemonOwner: Bool) -> SwitchSyncResult {
        lock.lock()
        isSwitchWriteOwner = isDaemonOwner
        let cfg = config
        lock.unlock()

        guard isDaemonOwner else {
            cancelPendingNativeSwitchResync()
            stopNativeSwitchObservers()
            stopBundleDeletionWatcher()
            return SwitchSyncResult(
                succeeded: true,
                hiddenOwners: [],
                restoredOwners: [],
                ledgerOwners: switchController.managedOwners
            )
        }

        _ = activateStoredBookmarkIfNeeded()

        if !cfg.nativeSwitchEnabled || !isSupportedOSProvider() {
            stopNativeSwitchObservers()
            stopBundleDeletionWatcher()
            if !switchController.managedOwners.isEmpty && switchBackend.isAvailable() {
                return switchController.reconcileOnLaunch(desiredEnabled: false)
            }
            return SwitchSyncResult(
                succeeded: true,
                hiddenOwners: [],
                restoredOwners: [],
                ledgerOwners: switchController.managedOwners
            )
        }

        return applyNativeSwitchPolicyIfEnabled()
    }

    /// Opens a hidden app's menu via AX proxy `NSMenu`, or falls back to non-blocking `openInPlace`
    /// (native mode) / barrier expansion + app activation (barrier mode).
    /// Never blocks a serial queue, never calls `DispatchQueue.main.sync`, and never kills `MenuBarAgent`.
    @MainActor
    @discardableResult
    public func openHiddenAppMenuOrFallback(
        bundleID: String,
        pid: pid_t,
        anchorView: NSView? = nil,
        anchorPoint: CGPoint? = nil
    ) -> Task<Void, Never> {
        let target = MenuBarAXExtraTarget(bundleID: bundleID, pid: pid, index: 0)
        let coordinator = resolvedOpenInPlaceCoordinator()
        let nativeActive = nativeSwitchStatus().isEffectiveActive

        return Task { @MainActor [weak self] in
            if MenuBarAXTrustChecker.isAllApplicationsTrusted() {
                let snapshot = await Task.detached(priority: .userInitiated) {
                    MenuBarAXMenuService.fetchMenuSnapshot(for: target)
                }.value

                if let snapshot, let proxy = MenuBarAXProxyMenu.build(from: snapshot) {
                    let point = anchorPoint ?? NSEvent.mouseLocation
                    withExtendedLifetime(proxy) {
                        _ = proxy.menu.popUp(positioning: nil, at: point, in: anchorView)
                    }
                    return
                }
            }

            if nativeActive {
                _ = await coordinator.openInPlace(target)
            } else {
                self?.expandOverflow()
                if let app = NSRunningApplication(processIdentifier: pid) {
                    _ = app.activate()
                }
            }
        }
    }

    /// Schedules a debounced delayed resync (`nudge`/`mend`, default 3.0s) after wake, unlock, or app launch.
    public func scheduleNativeSwitchResync(reason: String, delay: TimeInterval? = nil) {
        let snapshot: (isOwner: Bool, enabled: Bool, callback: (@Sendable (String, TimeInterval) -> Void)?) = {
            lock.lock()
            defer { lock.unlock() }
            return (isSwitchWriteOwner, config.nativeSwitchEnabled, onResyncScheduled)
        }()

        guard snapshot.isOwner, snapshot.enabled, isSupportedOSProvider() else {
            return
        }

        let effectiveDelay = max(0, delay ?? resyncDelaySeconds)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.resyncWorkItem = nil
            self.lock.unlock()
            _ = self.applyNativeSwitchPolicyIfEnabled()
        }

        lock.lock()
        resyncWorkItem?.cancel()
        resyncWorkItem = work
        resyncScheduledCount += 1
        lock.unlock()

        snapshot.callback?(reason, effectiveDelay)
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + effectiveDelay,
            execute: work
        )
    }

    /// Emergency CLI recovery entry point (`Modiv --restore-menubar`): restores all hidden switches
    /// recorded in the saved file ledger using the stored bookmark (if any) without launching the UI.
    @discardableResult
    public static func restoreAllFromSavedLedgerSync(
        configJSON: String? = nil,
        ledgerURL: URL = MenuBarManagerBroker.defaultLedgerFileURL,
        backend: (any MenuBarSwitchBackend)? = nil
    ) -> RestoreResult {
        let ledgerStore = FileMenuBarLedgerStore(fileURL: ledgerURL)
        let resolvedBackend: any MenuBarSwitchBackend
        let ownedCCBackend: ControlCenterPreferencesBackend?

        if let backend {
            resolvedBackend = backend
            ownedCCBackend = nil
        } else {
            let cc = ControlCenterPreferencesBackend()
            if let configJSON,
               let data = configJSON.data(using: .utf8),
               let cfg = try? JSONDecoder().decode(MenuBarOverflowConfig.self, from: data),
               let base64 = cfg.nativeSwitchFolderBookmarkBase64,
               let bookmarkData = Data(base64Encoded: base64) {
                _ = try? cc.activateBookmark(bookmarkData)
            }
            resolvedBackend = cc
            ownedCCBackend = cc
        }

        defer {
            ownedCCBackend?.releaseSecurityScopedAccess()
        }

        let controller = MenuBarSwitchController(
            backend: resolvedBackend,
            ledgerStore: ledgerStore
        )
        return controller.restoreAll()
    }

    // MARK: - Private Native Switch Helpers

    private func activateStoredBookmarkIfNeeded() -> Bool {
        guard let ccBackend = switchBackend as? ControlCenterPreferencesBackend else {
            return switchBackend.isAvailable()
        }
        if ccBackend.hasActiveSecurityScope {
            return true
        }
        guard let base64 = currentConfig().nativeSwitchFolderBookmarkBase64,
              let bookmarkData = Data(base64Encoded: base64) else {
            return false
        }
        return activateNativeSwitchBookmark(bookmarkData)
    }

    private func resolvedOpenInPlaceCoordinator() -> MenuBarOpenInPlaceCoordinator {
        lock.lock()
        defer { lock.unlock() }
        if let existing = openInPlaceCoordinator {
            return existing
        }
        let driver: any MenuBarOpenInPlaceDriver
        if let custom = customOpenInPlaceDriver {
            driver = custom
        } else {
            let controller = switchController
            driver = LiveMenuBarOpenInPlaceDriver { bundleID, visible in
                controller.lend(bundleID: bundleID, visible: visible)
            }
        }
        let coordinator = MenuBarOpenInPlaceCoordinator(driver: driver)
        openInPlaceCoordinator = coordinator
        return coordinator
    }

    private func startBundleDeletionWatcherIfNeeded() {
        guard enableSystemObservers else { return }
        lock.lock()
        if bundleDeletionWatcher != nil {
            lock.unlock()
            return
        }
        let watcher = switchController.makeBundleDeletionWatcher()
        bundleDeletionWatcher = watcher
        lock.unlock()
    }

    private func stopBundleDeletionWatcher() {
        lock.lock()
        let watcher = bundleDeletionWatcher
        bundleDeletionWatcher = nil
        lock.unlock()
        watcher?.stop()
    }

    private func cancelPendingNativeSwitchResync() {
        lock.lock()
        let pending = resyncWorkItem
        resyncWorkItem = nil
        lock.unlock()
        pending?.cancel()
    }

    private func startNativeSwitchObserversIfNeeded() {
        guard enableSystemObservers else { return }
        lock.lock()
        let alreadyRegistered = runningAppsObservation != nil || wakeObserver != nil || screenUnlockObserver != nil
        lock.unlock()
        guard !alreadyRegistered else { return }

        let appsObs = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] _, _ in
            self?.scheduleNativeSwitchResync(reason: "runningApplications")
        }
        let wakeObs = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.scheduleNativeSwitchResync(reason: "didWake")
        }
        let unlockObs = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.scheduleNativeSwitchResync(reason: "screenIsUnlocked")
        }

        lock.lock()
        if runningAppsObservation == nil {
            runningAppsObservation = appsObs
            wakeObserver = wakeObs
            screenUnlockObserver = unlockObs
            lock.unlock()
        } else {
            lock.unlock()
            appsObs.invalidate()
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObs)
            DistributedNotificationCenter.default().removeObserver(unlockObs)
        }
    }

    private func stopNativeSwitchObservers() {
        lock.lock()
        let appsObs = runningAppsObservation
        let wakeObs = wakeObserver
        let unlockObs = screenUnlockObserver
        runningAppsObservation = nil
        wakeObserver = nil
        screenUnlockObserver = nil
        lock.unlock()

        appsObs?.invalidate()
        if let wakeObs {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObs)
        }
        if let unlockObs {
            DistributedNotificationCenter.default().removeObserver(unlockObs)
        }
    }
}
