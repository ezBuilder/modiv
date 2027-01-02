import CoreGraphics
import Foundation

// MARK: - File Classification

public enum ActionRingFileKind: String, Sendable, Equatable, Hashable, CaseIterable {
    case image
    case pdf
    case video
    case audio
    case archive
    case app
    case folder
    case generic
    case none
}

// MARK: - Context Resolution

public struct ActionRingContext: Sendable, Equatable {
    public let urls: [URL]
    public let dominantKind: ActionRingFileKind
    public let plugins: [ActionRingPluginDescriptor]

    public init(urls: [URL], dominantKind: ActionRingFileKind, plugins: [ActionRingPluginDescriptor]) {
        self.urls = urls
        self.dominantKind = dominantKind
        self.plugins = plugins
    }
}

public enum ActionRingLogic {
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "heif", "tif", "tiff", "bmp", "gif", "avif"
    ]
    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "webm", "avi", "ts"
    ]
    private static let audioExtensions: Set<String> = [
        "m4a", "mp3", "wav", "aac", "flac", "ogg", "opus", "aiff"
    ]
    private static let archiveExtensions: Set<String> = [
        "zip", "cbz", "jar", "ipa", "apk"
    ]

    public static func classify(_ url: URL) -> ActionRingFileKind {
        classify(url: url, isDirectoryOverride: nil)
    }

    public static func classify(url: URL, isDirectoryOverride: Bool? = nil) -> ActionRingFileKind {
        let ext = url.pathExtension.lowercased()
        // macOS .app bundles are directories on disk; classify as .app before .folder.
        if ext == "app" {
            return .app
        }

        let isDir: Bool
        if let override = isDirectoryOverride {
            isDir = override
        } else {
            var flag: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &flag) {
                isDir = flag.boolValue
            } else {
                isDir = url.hasDirectoryPath
            }
        }
        if isDir {
            return .folder
        }

        if ext == "pdf" { return .pdf }
        if imageExtensions.contains(ext) { return .image }
        if videoExtensions.contains(ext) { return .video }
        if audioExtensions.contains(ext) { return .audio }
        if archiveExtensions.contains(ext) { return .archive }
        return .generic
    }

    public static func resolveContext(
        urls: [URL],
        registry: ActionRingPluginRegistry = .shared,
        maxSlices: Int = 8,
        directoryDetector: ((URL) -> Bool)? = nil
    ) -> ActionRingContext {
        guard !urls.isEmpty else {
            let starterPlugins = registry
                .resolvePlugins(for: [], dominantKind: .none, maxSlices: maxSlices)
                .map(ActionRingPluginDescriptor.init(plugin:))
            return ActionRingContext(urls: [], dominantKind: .none, plugins: starterPlugins)
        }

        let kinds = urls.map { url -> ActionRingFileKind in
            classify(url: url, isDirectoryOverride: directoryDetector?(url))
        }
        let uniqueKinds = Set(kinds)

        let dominant: ActionRingFileKind
        if uniqueKinds.count == 1, let single = uniqueKinds.first {
            dominant = single
        } else if uniqueKinds.isSubset(of: [.image, .pdf]) && kinds.allSatisfy({ $0 == .image || $0 == .pdf }) {
            dominant = kinds.contains(.pdf) ? .pdf : .image
        } else {
            dominant = .generic
        }

        let resolved = registry
            .resolvePlugins(for: urls, dominantKind: dominant, maxSlices: maxSlices)
            .map(ActionRingPluginDescriptor.init(plugin:))
        return ActionRingContext(urls: urls, dominantKind: dominant, plugins: resolved)
    }
}

// MARK: - Radial Geometry & Directional Gesture Math

public enum ActionRingGeometry {
    public static let panelDiameter: CGFloat = 344
    public static let outerRingDiameter: CGFloat = 296
    public static let innerDeadzoneRadius: CGFloat = 44
    public static let outerOrbitRadius: CGFloat = 104

    /// Computes clockwise radial index starting at 12 o'clock (dx = 0, dy = -1 in SwiftUI Y-down coords).
    /// Returns `nil` when pointer is inside the center deadzone or `itemCount <= 0`.
    public static func selectedIndex(
        offset: CGVector,
        itemCount: Int,
        deadzoneRadius: CGFloat = innerDeadzoneRadius
    ) -> Int? {
        guard itemCount > 0 else { return nil }
        let dist = hypot(offset.dx, offset.dy)
        guard dist >= deadzoneRadius else { return nil }

        // Clockwise angle from 12 o'clock (0 ..< 2pi)
        var angle = atan2(offset.dx, -offset.dy)
        if angle < 0 {
            angle += 2 * .pi
        }
        let step = (2 * .pi) / CGFloat(itemCount)
        let shifted = (angle + step / 2).truncatingRemainder(dividingBy: 2 * .pi)
        let index = Int(floor(shifted / step)) % itemCount
        return max(0, min(itemCount - 1, index))
    }

    /// Returns the offset from ring center for wedge `index` in SwiftUI Y-down coordinates.
    public static func itemOffset(
        index: Int,
        count: Int,
        radius: CGFloat = outerOrbitRadius
    ) -> CGPoint {
        guard count > 0 else { return .zero }
        let step = (2 * .pi) / CGFloat(count)
        let angle = CGFloat(index) * step
        return CGPoint(
            x: sin(angle) * radius,
            y: -cos(angle) * radius
        )
    }

    /// Clamps the floating panel's origin so the radial ring stays completely inside `visibleFrame`.
    public static func clampedPanelOrigin(
        centeredAt pointer: CGPoint,
        panelSize: CGSize,
        visibleFrame: CGRect,
        margin: CGFloat = 12
    ) -> CGPoint {
        let rawX = pointer.x - panelSize.width / 2
        let rawY = pointer.y - panelSize.height / 2

        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - panelSize.width - margin)
        let minY = visibleFrame.minY + margin
        let maxY = max(minY, visibleFrame.maxY - panelSize.height - margin)

        return CGPoint(
            x: min(max(rawX, minX), maxX),
            y: min(max(rawY, minY), maxY)
        )
    }
}

// MARK: - Entry Trigger & Placement Policy (Decoupled for future Ring layouts)

/// How the Action Ring was invoked, kept separate from tool resolution and placement.
public enum ActionRingEntryTrigger: String, Sendable, Equatable, Hashable, CaseIterable {
    case shortcut
    case optionDrag
    case menuBar
    case palette
    case programmatic
}

/// How the Action Ring chooses its on-screen origin when opened.
public enum ActionRingPlacementMode: String, Sendable, Equatable, Hashable, CaseIterable {
    /// Always open centered around the cursor/anchor point (clamped to screen visibleFrame).
    case cursorCentered
    /// Restore the last dragged position on this display if present; otherwise open at the cursor.
    case rememberedOrCursor
}

// MARK: - Safe Activation Policy

public enum ActionRingActivationPolicy {
    /// Option+Drag automatic trigger is only enabled when Accessibility permission is granted.
    /// Manual trigger (global shortcut `⌃⌥R`, menu bar button, Command Palette) always works.
    public static func isOptionDragTriggerEnabled(
        accessibilityTrusted: Bool,
        userPreference: Bool?
    ) -> Bool {
        guard accessibilityTrusted else { return false }
        return userPreference ?? true
    }
}
