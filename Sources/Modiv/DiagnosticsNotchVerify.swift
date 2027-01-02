import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// Windowless headless PNG snapshot runner for N385 Unified Notch Box layout verification.
/// Invoked via `Modiv --notch-verify <outputDir>`.
@MainActor
enum DiagnosticsNotchVerify {
    private static func renderViewPNG<V: View>(
        _ view: V,
        to url: URL,
        size: CGSize
    ) throws {
        let appearance = NSAppearance(named: .darkAqua)
        let wrapped = view
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark)
            .environment(\.appLanguage, .ko)

        let hosting = NSHostingView(rootView: wrapped)
        hosting.frame = CGRect(origin: .zero, size: size)
        hosting.appearance = appearance

        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.isOpaque = false
        window.backgroundColor = NSColor(red: 0.06, green: 0.08, blue: 0.12, alpha: 1.0)
        window.contentView = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        hosting.displayIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            window.close()
            throw NSError(domain: "ModivNotchVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap rep"])
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            window.close()
            throw NSError(domain: "ModivNotchVerify", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
        }
        try data.write(to: url, options: .atomic)
        window.close()
    }

    static func run(outputDir: String) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        let sampleMedia = NotchMediaSnapshot(
            title: "Midnight Focus",
            artist: "Modiv Radio",
            album: "Ambient Sessions",
            isPlaying: true,
            bundleID: "com.apple.Music",
            duration: 214,
            elapsed: 78,
            source: "apple_events"
        )
        let samplePeek = NotchBoxQuickPeekSnapshot(
            cpuPercent: 12,
            memoryPercent: 54,
            batteryPercent: 86,
            isCharging: true,
            keepAwakeActive: true
        )

        // 1. Notch-attached HoverPeek (Built-in MacBook with hardware notch)
        let notchPeekView = ZStack(alignment: .top) {
            Color(red: 0.12, green: 0.14, blue: 0.19)
            NotchPeekPillView(
                phase: .hoverPeek,
                anchorStyle: .notchAttached,
                itemCount: 3,
                media: sampleMedia,
                quickPeek: samplePeek,
                lang: .ko,
                onTapOpen: {}
            )
            .frame(width: 312, height: 38)
        }
        try renderViewPNG(
            notchPeekView,
            to: outURL.appendingPathComponent("notch-attached-peek.png"),
            size: CGSize(width: 360, height: 64)
        )

        // 2. External monitor Floating Island Pill (Non-notch display fallback)
        let externalPillView = ZStack(alignment: .top) {
            Color(red: 0.12, green: 0.14, blue: 0.19)
            NotchPeekPillView(
                phase: .idlePill,
                anchorStyle: .floatingIsland,
                itemCount: 2,
                media: sampleMedia,
                quickPeek: samplePeek,
                lang: .ko,
                onTapOpen: {}
            )
            .frame(width: 288, height: 36)
            .padding(.top, 10)
        }
        try renderViewPNG(
            externalPillView,
            to: outURL.appendingPathComponent("external-floating-pill.png"),
            size: CGSize(width: 360, height: 64)
        )

        // 3. Expanded Notch Box (Shelf + Recent Clipboard + Quick Peek + Keep Awake)
        let controller = NotchOverlayController.shared
        controller.activeMode = .shelf
        controller.isEdgeDocked = false
        controller.anchorStyle = .notchAttached
        controller.items = [
            NotchShelfItem(kind: .file, title: "DesignSpec-N385.pdf", path: "/tmp/DesignSpec-N385.pdf", sizeBytes: 248_900),
            NotchShelfItem(kind: .image, title: "NotchPreview.png", path: "/tmp/NotchPreview.png", sizeBytes: 912_400),
            NotchShelfItem(kind: .url, title: "modiv.local/share", urlString: "https://modiv.local/share", sizeBytes: 64)
        ]
        controller.media = sampleMedia
        controller.quickPeek = samplePeek
        controller.recentClipboard = [
            NotchQuickClipboardItem(id: "c1", title: "Release checklist", preview: "Release checklist", iconSymbol: "doc.on.clipboard"),
            NotchQuickClipboardItem(id: "c2", title: "https://modiv.app", preview: "modiv.app", iconSymbol: "link")
        ]
        let expandedView = ZStack(alignment: .top) {
            Color(red: 0.08, green: 0.10, blue: 0.14)
            NotchFloatingPanelView(controller: controller, lang: .ko)
                .frame(width: 476, height: 276)
        }
        try renderViewPNG(
            expandedView,
            to: outURL.appendingPathComponent("notch-expanded-shelf.png"),
            size: CGSize(width: 500, height: 300)
        )

        // 4. Compact System HUD (External DDC Brightness + Volume/Keep Awake style)
        let hudNotification = NotchHUDNotification(
            kind: .ddcBrightness,
            title: L10n.t("notch.box.hud.ddc_brightness", lang: .ko),
            subtitle: "Studio Display 27\"",
            level: 0.72
        )
        let compactHUDView = ZStack(alignment: .top) {
            Color(red: 0.12, green: 0.14, blue: 0.19)
            NotchCompactHUDView(
                notification: hudNotification,
                anchorStyle: .notchAttached,
                lang: .ko
            )
            .frame(width: 332, height: 50)
        }
        try renderViewPNG(
            compactHUDView,
            to: outURL.appendingPathComponent("notch-compact-hud.png"),
            size: CGSize(width: 372, height: 74)
        )

        print("NOTCH_VERIFY_OK \(outURL.path)")
    }
}
