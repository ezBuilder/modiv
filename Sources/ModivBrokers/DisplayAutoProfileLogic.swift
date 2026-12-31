import Foundation
import AppKit

// MARK: - Stable Display Identity & Topology Fingerprinting

public enum DisplayIdentityHelper {
    /// Returns a stable hardware key independent of CGDirectDisplayID.
    public static func effectivePersistentKey(for node: DisplayTopologyNode) -> String {
        if !node.persistentKey.isEmpty {
            return node.persistentKey
        }
        return DisplayRestoreDecisionEngine.persistentKey(
            vendor: node.vendorNumber,
            model: node.modelNumber,
            serial: node.serialNumber,
            name: node.name
        )
    }

    /// Returns the stable hardware key stored on a profile item, if available.
    public static func effectivePersistentKey(for item: DisplayProfileItem) -> String? {
        if let key = item.persistentKey, !key.isEmpty {
            return key
        }
        if let vendor = item.vendorNumber, let model = item.modelNumber {
            let serial = item.serialNumber ?? 0
            if vendor != 0 || model != 0 || serial != 0 {
                return DisplayRestoreDecisionEngine.persistentKey(
                    vendor: vendor,
                    model: model,
                    serial: serial,
                    name: item.displayName
                )
            }
        }
        return nil
    }

    /// Sorted multiset of stable display keys for physical (non-virtual) displays.
    /// Falls back to all nodes if only virtual displays are present.
    public static func canonicalDisplayKeys(for nodes: [DisplayTopologyNode]) -> [String] {
        let physical = nodes.filter { !$0.isVirtual }
        let target = physical.isEmpty ? nodes : physical
        return target.map { effectivePersistentKey(for: $0) }.sorted()
    }

    /// Order-independent, CGDirectDisplayID-independent topology fingerprint.
    /// Preserves multiplicity so 1x vs 2x identical serial-less monitors produce distinct keys.
    public static func canonicalTopologyKey(for nodes: [DisplayTopologyNode]) -> String {
        let keys = canonicalDisplayKeys(for: nodes)
        guard !keys.isEmpty else { return "empty" }
        return keys.joined(separator: "|")
    }

    /// Assigns deterministic 0-based instance indices among displays sharing the same persistentKey,
    /// ordered by spatial arrangement (originX, originY) then display ID.
    public static func assignInstanceIndices(for nodes: [DisplayTopologyNode]) -> [UInt32: Int] {
        var grouped: [String: [DisplayTopologyNode]] = [:]
        for node in nodes {
            grouped[effectivePersistentKey(for: node), default: []].append(node)
        }
        var result: [UInt32: Int] = [:]
        for (_, group) in grouped {
            let ordered = group.sorted { lhs, rhs in
                if lhs.originX != rhs.originX { return lhs.originX < rhs.originX }
                if lhs.originY != rhs.originY { return lhs.originY < rhs.originY }
                return lhs.id < rhs.id
            }
            for (idx, node) in ordered.enumerated() {
                result[node.id] = idx
            }
        }
        return result
    }

    /// 1-to-1 matching between saved profile items and currently connected displays.
    /// Handles identical serial-less monitors without collapsing both items onto one display.
    public static func matchProfileItems(
        _ items: [DisplayProfileItem],
        to connected: [DisplayTopologyNode]
    ) -> [(item: DisplayProfileItem, node: DisplayTopologyNode?)] {
        let instanceIndices = assignInstanceIndices(for: connected)
        let orderedConnected = connected.sorted { lhs, rhs in
            if lhs.originX != rhs.originX { return lhs.originX < rhs.originX }
            if lhs.originY != rhs.originY { return lhs.originY < rhs.originY }
            return lhs.id < rhs.id
        }

        var usedNodeIDs: Set<UInt32> = []
        var matched: [Int: DisplayTopologyNode] = [:]

        // Pass 1: Exact persistentKey with non-zero hardware serial
        for (idx, item) in items.enumerated() {
            guard matched[idx] == nil,
                  let itemKey = effectivePersistentKey(for: item),
                  (item.serialNumber ?? 0) != 0 else { continue }
            if let node = orderedConnected.first(where: {
                !usedNodeIDs.contains($0.id) && effectivePersistentKey(for: $0) == itemKey
            }) {
                matched[idx] = node
                usedNodeIDs.insert(node.id)
            }
        }

        // Pass 2: Exact persistentKey + matching positional instanceIndex (for identical serial-less monitors)
        for (idx, item) in items.enumerated() {
            guard matched[idx] == nil,
                  let itemKey = effectivePersistentKey(for: item),
                  let wantedInstance = item.instanceIndex else { continue }
            if let node = orderedConnected.first(where: {
                !usedNodeIDs.contains($0.id)
                    && effectivePersistentKey(for: $0) == itemKey
                    && instanceIndices[$0.id] == wantedInstance
            }) {
                matched[idx] = node
                usedNodeIDs.insert(node.id)
            }
        }

        // Pass 3: Exact persistentKey (any remaining unmatched monitor of the same model)
        for (idx, item) in items.enumerated() {
            guard matched[idx] == nil,
                  let itemKey = effectivePersistentKey(for: item) else { continue }
            if let node = orderedConnected.first(where: {
                !usedNodeIDs.contains($0.id) && effectivePersistentKey(for: $0) == itemKey
            }) {
                matched[idx] = node
                usedNodeIDs.insert(node.id)
            }
        }

        // Pass 4: Legacy fallback — displayID
        for (idx, item) in items.enumerated() {
            guard matched[idx] == nil else { continue }
            if let node = orderedConnected.first(where: {
                !usedNodeIDs.contains($0.id) && $0.id == item.displayID
            }) {
                matched[idx] = node
                usedNodeIDs.insert(node.id)
            }
        }

        // Pass 5: Legacy fallback — displayName
        for (idx, item) in items.enumerated() {
            guard matched[idx] == nil else { continue }
            if let node = orderedConnected.first(where: {
                !usedNodeIDs.contains($0.id) && $0.name == item.displayName
            }) {
                matched[idx] = node
                usedNodeIDs.insert(node.id)
            }
        }

        return items.enumerated().map { idx, item in
            (item: item, node: matched[idx])
        }
    }
}

// MARK: - Honest Profile Apply Reporting

public enum DisplayAttributeApplyStatus: String, Codable, Sendable, Equatable {
    case applied
    case unchanged
    case unsupported
    case failed
    case notApplicable
    case skippedUserProtected
}

public enum DisplayApplyOutcomeStatus: String, Codable, Sendable, Equatable {
    case applied
    case partial
    case unsupported
    case failed
    case disconnected
    case protectedByUser
}

public struct DisplayProfileDisplayResult: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let matchedDisplayID: UInt32?
    public let persistentKey: String?
    public let status: DisplayApplyOutcomeStatus
    public let brightnessStatus: DisplayAttributeApplyStatus
    public let contrastStatus: DisplayAttributeApplyStatus
    public let inputStatus: DisplayAttributeApplyStatus
    public let modeStatus: DisplayAttributeApplyStatus

    public init(
        id: String,
        displayName: String,
        matchedDisplayID: UInt32?,
        persistentKey: String?,
        status: DisplayApplyOutcomeStatus,
        brightnessStatus: DisplayAttributeApplyStatus,
        contrastStatus: DisplayAttributeApplyStatus,
        inputStatus: DisplayAttributeApplyStatus,
        modeStatus: DisplayAttributeApplyStatus
    ) {
        self.id = id
        self.displayName = displayName
        self.matchedDisplayID = matchedDisplayID
        self.persistentKey = persistentKey
        self.status = status
        self.brightnessStatus = brightnessStatus
        self.contrastStatus = contrastStatus
        self.inputStatus = inputStatus
        self.modeStatus = modeStatus
    }
}

public enum DisplayProfileApplyTrigger: String, Codable, Sendable, Equatable {
    case manual
    case autoTopology
}

public struct DisplayProfileApplyReport: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let profileID: UUID
    public let profileName: String
    public let trigger: DisplayProfileApplyTrigger
    public let timestamp: Date
    public let results: [DisplayProfileDisplayResult]

    public init(
        id: UUID = UUID(),
        profileID: UUID,
        profileName: String,
        trigger: DisplayProfileApplyTrigger,
        timestamp: Date = Date(),
        results: [DisplayProfileDisplayResult]
    ) {
        self.id = id
        self.profileID = profileID
        self.profileName = profileName
        self.trigger = trigger
        self.timestamp = timestamp
        self.results = results
    }

    public var appliedCount: Int {
        results.filter { $0.status == .applied }.count
    }

    public var partialCount: Int {
        results.filter { $0.status == .partial }.count
    }

    public var unsupportedCount: Int {
        results.filter { $0.status == .unsupported }.count
    }

    public var failedCount: Int {
        results.filter { $0.status == .failed }.count
    }

    public var disconnectedCount: Int {
        results.filter { $0.status == .disconnected }.count
    }

    public var protectedCount: Int {
        results.filter { $0.status == .protectedByUser }.count
    }

    /// Number of monitors where at least one setting succeeded cleanly (applied or partial).
    public var succeededDisplayCount: Int {
        appliedCount + partialCount
    }

    public var overallStatus: DisplayApplyOutcomeStatus {
        guard !results.isEmpty else { return .applied }
        if appliedCount == results.count {
            return .applied
        }
        if succeededDisplayCount > 0 {
            return .partial
        }
        if failedCount > 0 {
            return .failed
        }
        if unsupportedCount > 0 {
            return .unsupported
        }
        if protectedCount == results.count {
            return .protectedByUser
        }
        if disconnectedCount == results.count {
            return .disconnected
        }
        return .partial
    }
}

// MARK: - Profile Apply Backend & Applier

public protocol DisplayProfileApplyBackend {
    func connectedNodes() -> [DisplayTopologyNode]
    func setBrightness(_ value: Float, for displayID: UInt32, node: DisplayTopologyNode) -> Bool
    func setContrast(_ value: Int, for displayID: UInt32, node: DisplayTopologyNode) -> Bool
    func switchInputSource(_ source: DisplayInputSource, for displayID: UInt32, node: DisplayTopologyNode) -> Bool
    func applyMode(
        width: Int,
        height: Int,
        isHiDPI: Bool,
        refreshRate: Double,
        for displayID: UInt32,
        node: DisplayTopologyNode
    ) -> Bool
    func didApplyProfileBrightness(
        brightness: Float,
        contrast: Int,
        for node: DisplayTopologyNode
    )
}

public final class LiveDisplayProfileApplyBackend: DisplayProfileApplyBackend {
    private let broker: DisplayBroker
    private let ddc: DisplayDDCAdapter

    public init(broker: DisplayBroker, ddc: DisplayDDCAdapter) {
        self.broker = broker
        self.ddc = ddc
    }

    public func connectedNodes() -> [DisplayTopologyNode] {
        broker.topologySnapshot()
    }

    public func setBrightness(_ value: Float, for displayID: UInt32, node: DisplayTopologyNode) -> Bool {
        ddc.setBrightness(value, for: displayID, allowUltraLow: true).ok
    }

    public func setContrast(_ value: Int, for displayID: UInt32, node: DisplayTopologyNode) -> Bool {
        ddc.setContrast(value, for: displayID).ok
    }

    public func switchInputSource(_ source: DisplayInputSource, for displayID: UInt32, node: DisplayTopologyNode) -> Bool {
        ddc.switchInputSource(source, for: displayID).ok
    }

    public func applyMode(
        width: Int,
        height: Int,
        isHiDPI: Bool,
        refreshRate: Double,
        for displayID: UInt32,
        node: DisplayTopologyNode
    ) -> Bool {
        broker.applyMode(
            width: width,
            height: height,
            isHiDPI: isHiDPI,
            refreshRate: refreshRate,
            for: displayID
        )
    }

    public func didApplyProfileBrightness(
        brightness: Float,
        contrast: Int,
        for node: DisplayTopologyNode
    ) {
        let pct = Int((min(max(brightness, 0), 1) * 100).rounded())
        DisplayBrightnessRestoreEngine.shared.syncTargetFromProfile(
            brightnessPercent: pct,
            contrast: node.isBuiltIn ? nil : contrast,
            displayKey: DisplayIdentityHelper.effectivePersistentKey(for: node),
            displayName: node.name,
            isBuiltIn: node.isBuiltIn
        )
    }
}

public enum DisplayProfileApplier {
    public static func apply(
        profile: DisplayEnvironmentProfile,
        backend: DisplayProfileApplyBackend,
        trigger: DisplayProfileApplyTrigger = .manual,
        protectedDisplayKeys: Set<String> = [],
        now: Date = Date()
    ) -> DisplayProfileApplyReport {
        let connected = backend.connectedNodes()
        let matches = DisplayIdentityHelper.matchProfileItems(profile.items, to: connected)

        var results: [DisplayProfileDisplayResult] = []
        results.reserveCapacity(matches.count)

        for (idx, pair) in matches.enumerated() {
            let item = pair.item
            let resultID = "\(item.displayID)-\(idx)"

            guard let target = pair.node else {
                results.append(DisplayProfileDisplayResult(
                    id: resultID,
                    displayName: item.displayName,
                    matchedDisplayID: nil,
                    persistentKey: DisplayIdentityHelper.effectivePersistentKey(for: item),
                    status: .disconnected,
                    brightnessStatus: .notApplicable,
                    contrastStatus: .notApplicable,
                    inputStatus: .notApplicable,
                    modeStatus: .notApplicable
                ))
                continue
            }

            let targetKey = DisplayIdentityHelper.effectivePersistentKey(for: target)

            if trigger == .autoTopology && protectedDisplayKeys.contains(targetKey) {
                results.append(DisplayProfileDisplayResult(
                    id: resultID,
                    displayName: target.name,
                    matchedDisplayID: target.id,
                    persistentKey: targetKey,
                    status: .protectedByUser,
                    brightnessStatus: .skippedUserProtected,
                    contrastStatus: .skippedUserProtected,
                    inputStatus: .skippedUserProtected,
                    modeStatus: .skippedUserProtected
                ))
                continue
            }

            // 1. Brightness
            let brightnessStatus: DisplayAttributeApplyStatus
            if target.controlMethod == .unsupported && !target.isBuiltIn && !target.supportsDDC {
                brightnessStatus = .unsupported
            } else {
                let ok = backend.setBrightness(item.brightness, for: target.id, node: target)
                brightnessStatus = ok ? .applied : .failed
            }

            // 2. Contrast (external DDC only)
            let contrastStatus: DisplayAttributeApplyStatus
            if target.isBuiltIn {
                contrastStatus = .notApplicable
            } else if !target.supportsDDC {
                contrastStatus = .unsupported
            } else {
                let ok = backend.setContrast(item.contrast, for: target.id, node: target)
                contrastStatus = ok ? .applied : .failed
            }

            // 3. Input Source (external DDC only, when saved)
            let inputStatus: DisplayAttributeApplyStatus
            if target.isBuiltIn || item.inputSource == nil {
                inputStatus = .notApplicable
            } else if !target.supportsDDC {
                inputStatus = .unsupported
            } else if let src = item.inputSource {
                if target.activeInput == src {
                    inputStatus = .unchanged
                } else {
                    let ok = backend.switchInputSource(src, for: target.id, node: target)
                    inputStatus = ok ? .applied : .failed
                }
            } else {
                inputStatus = .notApplicable
            }

            // 4. Resolution / HiDPI / Refresh Mode
            let modeStatus: DisplayAttributeApplyStatus
            let sameRefresh = item.refreshRate <= 0 || abs(target.refreshRate - item.refreshRate) < 0.5
            if target.width == item.width
                && target.height == item.height
                && target.isHiDPI == item.isHiDPI
                && sameRefresh {
                modeStatus = .unchanged
            } else {
                let ok = backend.applyMode(
                    width: item.width,
                    height: item.height,
                    isHiDPI: item.isHiDPI,
                    refreshRate: item.refreshRate,
                    for: target.id,
                    node: target
                )
                modeStatus = ok ? .applied : .failed
            }

            if brightnessStatus == .applied {
                backend.didApplyProfileBrightness(
                    brightness: item.brightness,
                    contrast: item.contrast,
                    for: target
                )
            }

            let outcome = resolveDisplayOutcome(
                brightness: brightnessStatus,
                contrast: contrastStatus,
                input: inputStatus,
                mode: modeStatus
            )

            results.append(DisplayProfileDisplayResult(
                id: resultID,
                displayName: target.name,
                matchedDisplayID: target.id,
                persistentKey: targetKey,
                status: outcome,
                brightnessStatus: brightnessStatus,
                contrastStatus: contrastStatus,
                inputStatus: inputStatus,
                modeStatus: modeStatus
            ))
        }

        return DisplayProfileApplyReport(
            profileID: profile.id,
            profileName: profile.name,
            trigger: trigger,
            timestamp: now,
            results: results
        )
    }

    private static func resolveDisplayOutcome(
        brightness: DisplayAttributeApplyStatus,
        contrast: DisplayAttributeApplyStatus,
        input: DisplayAttributeApplyStatus,
        mode: DisplayAttributeApplyStatus
    ) -> DisplayApplyOutcomeStatus {
        let relevant = [brightness, contrast, input, mode].filter { $0 != .notApplicable }
        guard !relevant.isEmpty else { return .applied }

        let hasApplied = relevant.contains { $0 == .applied }
        let hasFailure = relevant.contains { $0 == .failed }
        let hasUnsupported = relevant.contains { $0 == .unsupported }

        if hasApplied {
            return (hasFailure || hasUnsupported) ? .partial : .applied
        }
        if hasFailure {
            return .failed
        }
        if hasUnsupported {
            return .unsupported
        }
        return .applied
    }
}

// MARK: - Auto Profile Switch Configuration & Pure State Machine

public struct DisplayAutoProfileConfig: Codable, Sendable, Equatable {
    /// Default OFF: user opts in and binds a monitor set per profile.
    public var enabled: Bool
    public var debounceSeconds: TimeInterval
    public var wakeGraceSeconds: TimeInterval
    public var manualEditGraceSeconds: TimeInterval
    public var restoreHandoverSeconds: TimeInterval

    public init(
        enabled: Bool = false,
        debounceSeconds: TimeInterval = 1.5,
        wakeGraceSeconds: TimeInterval = 4.0,
        manualEditGraceSeconds: TimeInterval = 12.0,
        restoreHandoverSeconds: TimeInterval = 8.0
    ) {
        self.enabled = enabled
        self.debounceSeconds = debounceSeconds
        self.wakeGraceSeconds = wakeGraceSeconds
        self.manualEditGraceSeconds = manualEditGraceSeconds
        self.restoreHandoverSeconds = restoreHandoverSeconds
    }
}

public enum DisplayAutoProfileDeferReason: String, Sendable, Equatable {
    case debounce
    case wakeGrace
}

public enum DisplayAutoProfileDecision: Sendable, Equatable {
    case none
    case deferUntil(Date, reason: DisplayAutoProfileDeferReason)
    case apply(profile: DisplayEnvironmentProfile, topologyKey: String, protectedDisplayKeys: Set<String>)
}

/// Pure, deterministic state machine for topology-based auto profile switching.
/// Handles debouncing, sleep/wake grace, manual edit protection, and brightness restore handover.
public struct DisplayAutoProfileEngine: Sendable {
    public var config: DisplayAutoProfileConfig
    public private(set) var lastAppliedTopologyKey: String?
    public private(set) var pendingTopologyKey: String?
    public private(set) var pendingNodes: [DisplayTopologyNode] = []
    public private(set) var debounceUntil: Date?
    public private(set) var wakeGraceUntil: Date?
    public private(set) var restoreHandoverUntil: Date?
    public private(set) var isSleeping: Bool = false
    public private(set) var manualEditAtByDisplayKey: [String: Date] = [:]

    public init(config: DisplayAutoProfileConfig = DisplayAutoProfileConfig()) {
        self.config = config
    }

    /// Sets the initial connected monitor set without triggering an auto-apply.
    public mutating func syncBaseline(nodes: [DisplayTopologyNode], at now: Date) {
        lastAppliedTopologyKey = DisplayIdentityHelper.canonicalTopologyKey(for: nodes)
        pendingTopologyKey = nil
        pendingNodes = []
        debounceUntil = nil
        _ = now
    }

    public mutating func recordSystemWillSleep(at now: Date) {
        isSleeping = true
        pendingTopologyKey = nil
        pendingNodes = []
        debounceUntil = nil
        _ = now
    }

    public mutating func recordSystemDidWake(at now: Date) {
        isSleeping = false
        wakeGraceUntil = now.addingTimeInterval(config.wakeGraceSeconds)
    }

    public mutating func recordManualEdit(displayKey: String, at now: Date) {
        guard !displayKey.isEmpty else { return }
        manualEditAtByDisplayKey[displayKey] = now
    }

    /// True while an auto profile switch is pending or has just applied,
    /// signalling DisplayBrightnessRestoreEngine to yield so it never overwrites the profile.
    public func shouldBrightnessRestoreYield(at now: Date) -> Bool {
        if pendingTopologyKey != nil {
            return true
        }
        if let until = restoreHandoverUntil, now < until {
            return true
        }
        return false
    }

    public func recentlyEditedDisplayKeys(at now: Date) -> Set<String> {
        let grace = config.manualEditGraceSeconds
        var result: Set<String> = []
        for (key, editedAt) in manualEditAtByDisplayKey {
            if now.timeIntervalSince(editedAt) < grace {
                result.insert(key)
            }
        }
        return result
    }

    /// Processes a display reconfiguration snapshot.
    public mutating func handleTopologyChange(
        nodes: [DisplayTopologyNode],
        profiles: [DisplayEnvironmentProfile],
        at now: Date
    ) -> DisplayAutoProfileDecision {
        let topologyKey = DisplayIdentityHelper.canonicalTopologyKey(for: nodes)

        if isSleeping {
            return .none
        }

        guard config.enabled else {
            lastAppliedTopologyKey = topologyKey
            pendingTopologyKey = nil
            pendingNodes = []
            debounceUntil = nil
            return .none
        }

        // If topology returned to the already-active baseline, cancel any pending switch.
        if topologyKey == lastAppliedTopologyKey {
            pendingTopologyKey = nil
            pendingNodes = []
            debounceUntil = nil
            return .none
        }

        // Check if any profile is bound to this topology.
        guard matchingProfile(for: topologyKey, in: profiles) != nil else {
            lastAppliedTopologyKey = topologyKey
            pendingTopologyKey = nil
            pendingNodes = []
            debounceUntil = nil
            return .none
        }

        pendingTopologyKey = topologyKey
        pendingNodes = nodes
        let nextDebounce = now.addingTimeInterval(config.debounceSeconds)
        debounceUntil = nextDebounce

        if let wakeUntil = wakeGraceUntil, wakeUntil > nextDebounce {
            return .deferUntil(wakeUntil, reason: .wakeGrace)
        }
        return .deferUntil(nextDebounce, reason: .debounce)
    }

    /// Evaluates whether a debounced / wake-deferred topology change is ready to apply.
    public mutating func evaluatePending(
        profiles: [DisplayEnvironmentProfile],
        at now: Date
    ) -> DisplayAutoProfileDecision {
        guard config.enabled, !isSleeping, let pendingKey = pendingTopologyKey else {
            return .none
        }

        if let wakeUntil = wakeGraceUntil, now < wakeUntil {
            return .deferUntil(wakeUntil, reason: .wakeGrace)
        }
        if let dbUntil = debounceUntil, now < dbUntil {
            return .deferUntil(dbUntil, reason: .debounce)
        }

        guard let profile = matchingProfile(for: pendingKey, in: profiles) else {
            pendingTopologyKey = nil
            pendingNodes = []
            debounceUntil = nil
            return .none
        }

        let protected = recentlyEditedDisplayKeys(at: now)
        let targetKeys = Set(DisplayIdentityHelper.canonicalDisplayKeys(for: pendingNodes))

        // Consume pending state
        lastAppliedTopologyKey = pendingKey
        pendingTopologyKey = nil
        pendingNodes = []
        debounceUntil = nil

        // If every connected monitor in this topology was just manually edited by the user,
        // respect the user's manual edits and skip auto-applying.
        if !targetKeys.isEmpty && targetKeys.isSubset(of: protected) {
            return .none
        }

        restoreHandoverUntil = now.addingTimeInterval(config.restoreHandoverSeconds)
        return .apply(profile: profile, topologyKey: pendingKey, protectedDisplayKeys: protected)
    }

    private func matchingProfile(
        for topologyKey: String,
        in profiles: [DisplayEnvironmentProfile]
    ) -> DisplayEnvironmentProfile? {
        profiles.first { $0.boundTopologyKey == topologyKey }
    }
}

// MARK: - View-Independent Coordinator

@MainActor
public final class DisplayAutoProfileCoordinator: ObservableObject {
    public static let shared = DisplayAutoProfileCoordinator()

    @Published public private(set) var config: DisplayAutoProfileConfig
    @Published public private(set) var profiles: [DisplayEnvironmentProfile] = []
    @Published public private(set) var lastApplyReport: DisplayProfileApplyReport?
    @Published public private(set) var isActive: Bool = false

    private var engine: DisplayAutoProfileEngine
    private var scheduledTask: Task<Void, Never>?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?

    private let backendFactory: () -> DisplayProfileApplyBackend
    private let nowProvider: () -> Date
    private let onSuppressRestoreEngine: (TimeInterval) -> Void
    private let reconfigObserverRegistrar: ((@Sendable ([DisplayTopologyNode]) -> Void)?) -> Void
    private let useSystemSleepWakeNotifications: Bool

    public init(
        config: DisplayAutoProfileConfig = DisplayAutoProfileConfig(),
        backendFactory: (() -> DisplayProfileApplyBackend)? = nil,
        nowProvider: @escaping () -> Date = { Date() },
        onSuppressRestoreEngine: @escaping (TimeInterval) -> Void = { duration in
            DisplayBrightnessRestoreEngine.shared.suppressForPendingProfileSwitch(duration: duration)
        },
        reconfigObserverRegistrar: @escaping ((@Sendable ([DisplayTopologyNode]) -> Void)?) -> Void = { handler in
            DisplayBroker.shared.setReconfigurationObserver(id: "display.auto_profile_coordinator", onChange: handler)
        },
        useSystemSleepWakeNotifications: Bool = true
    ) {
        self.config = config
        self.engine = DisplayAutoProfileEngine(config: config)
        self.backendFactory = backendFactory ?? {
            LiveDisplayProfileApplyBackend(broker: .shared, ddc: .shared)
        }
        self.nowProvider = nowProvider
        self.onSuppressRestoreEngine = onSuppressRestoreEngine
        self.reconfigObserverRegistrar = reconfigObserverRegistrar
        self.useSystemSleepWakeNotifications = useSystemSleepWakeNotifications
    }

    /// Starts topology monitoring independent of any SwiftUI view lifecycle.
    public func activate(
        profiles: [DisplayEnvironmentProfile],
        config: DisplayAutoProfileConfig,
        initialNodes: [DisplayTopologyNode]? = nil
    ) {
        self.profiles = profiles
        self.config = config
        self.engine.config = config

        let baseline = initialNodes ?? backendFactory().connectedNodes()
        self.engine.syncBaseline(nodes: baseline, at: nowProvider())

        guard !isActive else { return }
        isActive = true

        reconfigObserverRegistrar { [weak self] nodes in
            Task { @MainActor [weak self] in
                self?.handleTopologyChanged(nodes)
            }
        }

        if useSystemSleepWakeNotifications {
            let nc = NSWorkspace.shared.notificationCenter
            sleepObserver = nc.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemWillSleep()
                }
            }
            wakeObserver = nc.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemDidWake()
                }
            }
        }
    }

    public func suspend() {
        scheduledTask?.cancel()
        scheduledTask = nil
        reconfigObserverRegistrar(nil)
        let nc = NSWorkspace.shared.notificationCenter
        if let sleepObserver {
            nc.removeObserver(sleepObserver)
            self.sleepObserver = nil
        }
        if let wakeObserver {
            nc.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        isActive = false
    }

    public func teardown() {
        suspend()
    }

    public func updateProfiles(_ profiles: [DisplayEnvironmentProfile]) {
        self.profiles = profiles
    }

    public func updateConfig(_ config: DisplayAutoProfileConfig) {
        self.config = config
        self.engine.config = config
        if !config.enabled {
            scheduledTask?.cancel()
            scheduledTask = nil
        }
    }

    public func recordManualEdit(displayKey: String) {
        engine.recordManualEdit(displayKey: displayKey, at: nowProvider())
    }

    public func handleSystemWillSleep() {
        scheduledTask?.cancel()
        scheduledTask = nil
        engine.recordSystemWillSleep(at: nowProvider())
    }

    public func handleSystemDidWake() {
        engine.recordSystemDidWake(at: nowProvider())
    }

    public func handleTopologyChanged(_ nodes: [DisplayTopologyNode]) {
        guard isActive else { return }
        let now = nowProvider()
        let decision = engine.handleTopologyChange(nodes: nodes, profiles: profiles, at: now)
        handleDecision(decision, now: now)
    }

    /// Evaluates pending debounced work immediately (useful for deterministic tests and timer callbacks).
    @discardableResult
    public func evaluatePendingNow() -> DisplayProfileApplyReport? {
        guard isActive else { return nil }
        let now = nowProvider()
        let decision = engine.evaluatePending(profiles: profiles, at: now)
        return handleDecision(decision, now: now)
    }

    @discardableResult
    public func applyProfile(
        _ profile: DisplayEnvironmentProfile,
        trigger: DisplayProfileApplyTrigger = .manual,
        protectedDisplayKeys: Set<String> = []
    ) -> DisplayProfileApplyReport {
        if trigger == .manual {
            onSuppressRestoreEngine(config.restoreHandoverSeconds)
        }
        let backend = backendFactory()
        let report = DisplayProfileApplier.apply(
            profile: profile,
            backend: backend,
            trigger: trigger,
            protectedDisplayKeys: protectedDisplayKeys,
            now: nowProvider()
        )
        lastApplyReport = report
        return report
    }

    public func dismissApplyReport() {
        lastApplyReport = nil
    }

    @discardableResult
    private func handleDecision(
        _ decision: DisplayAutoProfileDecision,
        now: Date
    ) -> DisplayProfileApplyReport? {
        switch decision {
        case .none:
            scheduledTask?.cancel()
            scheduledTask = nil
            return nil

        case .deferUntil(let targetDate, _):
            let delay = max(0.05, targetDate.timeIntervalSince(now))
            // Signal brightness restore engine to yield while this profile switch is pending.
            onSuppressRestoreEngine(delay + config.restoreHandoverSeconds)
            scheduledTask?.cancel()
            scheduledTask = Task { @MainActor [weak self] in
                let nanos = UInt64(delay * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled else { return }
                _ = self?.evaluatePendingNow()
            }
            return nil

        case .apply(let profile, _, let protectedKeys):
            scheduledTask?.cancel()
            scheduledTask = nil
            onSuppressRestoreEngine(config.restoreHandoverSeconds)
            return applyProfile(profile, trigger: .autoTopology, protectedDisplayKeys: protectedKeys)
        }
    }
}
