import CoreGraphics
import Foundation

// MARK: - Todo Mode Models (Pure Swift, No AppKit Dependency)

public enum TodoModeEdge: String, Codable, Sendable, CaseIterable, Identifiable {
    case left, right
    public var id: String { rawValue }
}

/// Persisted config for Window Studio Todo mode (defaults to OFF).
public struct TodoModeConfig: Codable, Sendable, Equatable {
    public var isEnabled: Bool
    public var targetBundleID: String
    public var targetAppName: String
    public var edge: TodoModeEdge
    public var widthPx: Double
    public var displayUUID: String?
    public var displayIndex: Int

    public init(
        isEnabled: Bool = false,
        targetBundleID: String = "",
        targetAppName: String = "",
        edge: TodoModeEdge = .right,
        widthPx: Double = WindowTodoModeLogic.defaultWidthPx,
        displayUUID: String? = nil,
        displayIndex: Int = 0
    ) {
        self.isEnabled = isEnabled
        self.targetBundleID = targetBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.targetAppName = targetAppName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.edge = edge
        self.widthPx = WindowTodoModeLogic.clampConfiguredWidth(widthPx)
        self.displayUUID = displayUUID
        self.displayIndex = max(0, displayIndex)
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, targetBundleID, targetAppName, edge, widthPx, displayUUID, displayIndex
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TodoModeConfig()
        self.isEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? d.isEnabled
        self.targetBundleID = ((try? c.decodeIfPresent(String.self, forKey: .targetBundleID)) ?? d.targetBundleID).trimmingCharacters(in: .whitespacesAndNewlines)
        self.targetAppName = ((try? c.decodeIfPresent(String.self, forKey: .targetAppName)) ?? d.targetAppName).trimmingCharacters(in: .whitespacesAndNewlines)
        self.edge = (try? c.decodeIfPresent(TodoModeEdge.self, forKey: .edge)) ?? d.edge
        self.widthPx = WindowTodoModeLogic.clampConfiguredWidth((try? c.decodeIfPresent(Double.self, forKey: .widthPx)) ?? d.widthPx)
        self.displayUUID = try? c.decodeIfPresent(String.self, forKey: .displayUUID)
        self.displayIndex = max(0, (try? c.decodeIfPresent(Int.self, forKey: .displayIndex)) ?? d.displayIndex)
    }
}

public struct TodoModeRuntimeState: Sendable, Equatable {
    public var isActive: Bool
    public var activePID: Int32?
    public var activeBundleID: String?
    public var activeDisplayUUID: String?
    public var activeDisplayIndex: Int?
    public var savedOriginalFrame: CGRect?
    public var windowHash: UInt?

    public init(
        isActive: Bool = false,
        activePID: Int32? = nil,
        activeBundleID: String? = nil,
        activeDisplayUUID: String? = nil,
        activeDisplayIndex: Int? = nil,
        savedOriginalFrame: CGRect? = nil,
        windowHash: UInt? = nil
    ) {
        self.isActive = isActive
        self.activePID = activePID
        self.activeBundleID = activeBundleID
        self.activeDisplayUUID = activeDisplayUUID
        self.activeDisplayIndex = activeDisplayIndex
        self.savedOriginalFrame = savedOriginalFrame
        self.windowHash = windowHash
    }

    public static let inactive = TodoModeRuntimeState()
}

public struct TodoModeRegionLayout: Sendable, Equatable {
    public let todoRect: CGRect
    public let remainingRect: CGRect
    public let effectiveWidth: CGFloat

    public init(todoRect: CGRect, remainingRect: CGRect, effectiveWidth: CGFloat) {
        self.todoRect = todoRect
        self.remainingRect = remainingRect
        self.effectiveWidth = effectiveWidth
    }
}

public enum TodoModeToggleDecision: Sendable, Equatable {
    case activate(pid: Int32, bundleID: String, displayUUID: String?, displayIndex: Int, savedOriginalFrame: CGRect?)
    case deactivate(restorePID: Int32?, restoreFrame: CGRect?, windowHash: UInt?)
    case missingConfig
    case appNotRunning
}

// MARK: - Pure Region & State-Transition Logic

public enum WindowTodoModeLogic {
    public static let minWidthPx: Double = 220
    public static let maxWidthPx: Double = 900
    public static let defaultWidthPx: Double = 340
    public static let minRemainingWidthPx: CGFloat = 320

    public static func clampConfiguredWidth(_ raw: Double) -> Double {
        guard raw.isFinite else { return defaultWidthPx }
        return max(minWidthPx, min(maxWidthPx, raw)).rounded()
    }

    public static func clampedWidth(_ raw: CGFloat, in visibleBounds: CGRect, gap: CGFloat = 0) -> CGFloat {
        let g = max(0, min(36, gap))
        let configured = CGFloat(clampConfiguredWidth(Double(raw)))
        let available = max(2, max(1, visibleBounds.width) - g)
        let maxAllowed = available >= CGFloat(minWidthPx) + minRemainingWidthPx
            ? min(CGFloat(maxWidthPx), available - minRemainingWidthPx)
            : max(1, (available * 0.5).rounded(.down))
        let minAllowed = min(CGFloat(minWidthPx), maxAllowed)
        return max(minAllowed, min(maxAllowed, configured)).rounded()
    }

    /// Splits `visibleBounds` horizontally into pinned Todo and remaining snap areas (works in AX & AppKit).
    public static func computeRegions(visibleBounds: CGRect, edge: TodoModeEdge, width: CGFloat, gap: CGFloat = 0) -> TodoModeRegionLayout {
        let g = max(0, min(36, gap))
        let effW = clampedWidth(width, in: visibleBounds, gap: g)
        let innerGap = min(g, max(0, visibleBounds.width - effW - 1))
        let remW = max(1, visibleBounds.width - effW - innerGap)
        switch edge {
        case .left:
            return TodoModeRegionLayout(
                todoRect: CGRect(x: visibleBounds.minX, y: visibleBounds.minY, width: effW, height: visibleBounds.height),
                remainingRect: CGRect(x: visibleBounds.minX + effW + innerGap, y: visibleBounds.minY, width: remW, height: visibleBounds.height),
                effectiveWidth: effW
            )
        case .right:
            return TodoModeRegionLayout(
                todoRect: CGRect(x: visibleBounds.minX + remW + innerGap, y: visibleBounds.minY, width: effW, height: visibleBounds.height),
                remainingRect: CGRect(x: visibleBounds.minX, y: visibleBounds.minY, width: remW, height: visibleBounds.height),
                effectiveWidth: effW
            )
        }
    }

    public static func matchesDisplay(displayUUID: String?, displayIndex: Int, activeUUID: String?, activeIndex: Int?) -> Bool {
        if let activeUUID, !activeUUID.isEmpty, let displayUUID, !displayUUID.isEmpty {
            return activeUUID == displayUUID
        }
        return activeIndex == displayIndex
    }

    public static func resolveDisplayIndex(preferredUUID: String?, fallbackIndex: Int?, availableUUIDs: [String?], availableCount: Int) -> Int? {
        guard availableCount > 0 else { return nil }
        if let preferredUUID, !preferredUUID.isEmpty,
           let matched = availableUUIDs.firstIndex(where: { $0 == preferredUUID }),
           matched < availableCount { return matched }
        if let fallbackIndex, fallbackIndex >= 0, fallbackIndex < availableCount { return fallbackIndex }
        return 0
    }

    public static func effectiveVisibleFrame(
        for displayVisibleBounds: CGRect,
        displayUUID: String?,
        displayIndex: Int,
        config: TodoModeConfig,
        runtime: TodoModeRuntimeState,
        gap: CGFloat = 0,
        targetPID: Int32? = nil
    ) -> CGRect {
        guard config.isEnabled && runtime.isActive else { return displayVisibleBounds }
        if let targetPID, targetPID == runtime.activePID { return displayVisibleBounds }
        guard matchesDisplay(
            displayUUID: displayUUID,
            displayIndex: displayIndex,
            activeUUID: runtime.activeDisplayUUID ?? config.displayUUID,
            activeIndex: runtime.activeDisplayIndex ?? config.displayIndex
        ) else { return displayVisibleBounds }
        return computeRegions(visibleBounds: displayVisibleBounds, edge: config.edge, width: CGFloat(config.widthPx), gap: gap).remainingRect
    }

    public static func resolveToggle(
        config: TodoModeConfig,
        runtime: TodoModeRuntimeState,
        targetPID: Int32?,
        currentFrame: CGRect?,
        targetDisplayUUID: String?,
        targetDisplayIndex: Int?
    ) -> TodoModeToggleDecision {
        if runtime.isActive {
            return .deactivate(restorePID: runtime.activePID, restoreFrame: runtime.savedOriginalFrame, windowHash: runtime.windowHash)
        }
        let bid = config.targetBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bid.isEmpty else { return .missingConfig }
        guard let pid = targetPID, pid > 0 else { return .appNotRunning }
        return .activate(
            pid: pid,
            bundleID: bid,
            displayUUID: targetDisplayUUID ?? config.displayUUID,
            displayIndex: max(0, targetDisplayIndex ?? config.displayIndex),
            savedOriginalFrame: currentFrame
        )
    }

    public static func shouldDeactivateOnAppTermination(terminatedPID: Int32, terminatedBundleID: String?, config: TodoModeConfig, runtime: TodoModeRuntimeState) -> Bool {
        guard runtime.isActive else { return false }
        if let activePID = runtime.activePID, activePID == terminatedPID { return true }
        guard let bid = terminatedBundleID, !bid.isEmpty else { return false }
        let activeBID = runtime.activeBundleID ?? config.targetBundleID
        return !activeBID.isEmpty && activeBID == bid
    }

    public static func encodeConfigJSON(_ config: TodoModeConfig) -> String {
        guard let data = try? JSONEncoder().encode(config), let str = String(data: data, encoding: .utf8) else { return "{}" }
        return str
    }

    public static func decodeConfigJSON(_ json: String) -> TodoModeConfig {
        guard let data = json.data(using: .utf8), let decoded = try? JSONDecoder().decode(TodoModeConfig.self, from: data) else { return TodoModeConfig() }
        return decoded
    }
}
