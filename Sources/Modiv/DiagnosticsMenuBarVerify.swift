import AppKit
import Darwin
import ModivBrokers
import ModivCore
import SwiftUI

/// Headless visual snapshot (Light & Dark) and menu bar hub latency/CPU/memory benchmark runner.
/// Invoked via `Modiv --menubar-verify <outputDir>`. Never touches real system menu bar settings.
@MainActor
enum DiagnosticsMenuBarVerify {
    private static func sampleIcons() -> [MenuBarHubIconItem] {
        [
            MenuBarHubIconItem(bundleID: "com.apple.Safari", name: "Safari", pid: 101),
            MenuBarHubIconItem(bundleID: "com.apple.Terminal", name: "Terminal", pid: 102),
            MenuBarHubIconItem(bundleID: "com.apple.ActivityMonitor", name: "Activity Monitor", pid: 103),
            MenuBarHubIconItem(bundleID: "com.apple.Music", name: "Music", pid: 104),
            MenuBarHubIconItem(bundleID: "com.apple.Notes", name: "Notes", pid: 105),
            MenuBarHubIconItem(bundleID: "com.apple.Calendar", name: "Calendar", pid: 106)
        ]
    }

    private static func cpuTimeSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        let user = Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1_000_000.0
        let sys = Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1_000_000.0
        return user + sys
    }

    private static func physFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / 1_048_576.0
    }

    private static func renderViewPNG<V: View>(
        _ view: V,
        to url: URL,
        size: CGSize,
        light: Bool,
        scale: Int? = nil
    ) throws {
        let appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        let resolvedHeight: CGFloat
        if size.height <= 0 {
            let probe = view
                .frame(width: size.width)
                .environment(\.colorScheme, light ? .light : .dark)
                .environment(\.appLanguage, .ko)
            let probeHost = NSHostingView(rootView: probe)
            probeHost.appearance = appearance
            probeHost.layoutSubtreeIfNeeded()
            resolvedHeight = max(120, ceil(probeHost.fittingSize.height))
        } else {
            resolvedHeight = size.height
        }
        let finalSize = CGSize(width: size.width, height: resolvedHeight)
        let wrapped = view
            .frame(width: finalSize.width, height: finalSize.height)
            .background(M.canvas)
            .environment(\.colorScheme, light ? .light : .dark)
            .environment(\.appLanguage, .ko)

        let hosting = NSHostingView(rootView: wrapped)
        hosting.frame = CGRect(origin: .zero, size: finalSize)
        hosting.appearance = appearance

        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: finalSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.isOpaque = true
        window.backgroundColor = light ? NSColor.windowBackgroundColor : NSColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1.0)
        window.contentView = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        hosting.displayIfNeeded()

        let rep: NSBitmapImageRep
        if let scale, scale > 0 {
            guard let scaledRep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(finalSize.width) * scale,
                pixelsHigh: Int(finalSize.height) * scale,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else {
                window.close()
                throw NSError(domain: "ModivMenuBarVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate scaled bitmap rep"])
            }
            scaledRep.size = finalSize
            rep = scaledRep
        } else {
            guard let nativeRep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
                window.close()
                throw NSError(domain: "ModivMenuBarVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap rep"])
            }
            rep = nativeRep
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            window.close()
            throw NSError(domain: "ModivMenuBarVerify", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
        }
        try data.write(to: url, options: .atomic)
        window.close()
    }

    private static func renderMenuBarIconPNG(
        to url: URL,
        light: Bool,
        scale: Int
    ) throws {
        let ptW: CGFloat = 120
        let ptH: CGFloat = 34
        let pxW = Int(ptW) * scale
        let pxH = Int(ptH) * scale

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "ModivMenuBarVerify", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate icon bitmap"])
        }
        rep.size = NSSize(width: ptW, height: ptH)

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            let appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            appearance?.performAsCurrentDrawingAppearance {
                // Realistic macOS menu bar chrome strip
                let bg = light
                    ? NSColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1.0)
                    : NSColor(red: 0.11, green: 0.12, blue: 0.14, alpha: 1.0)
                bg.setFill()
                NSRect(x: 0, y: 0, width: ptW, height: ptH).fill()

                // Monochrome template ModivMark icon tinted with system labelColor (same as NSStatusBarButton)
                let iconSize: CGFloat = 18
                let templateImg = ModivMarkRenderer.menuBarTemplateImage(size: iconSize, accessibilityDescription: "Modiv")
                let tinted = NSImage(size: NSSize(width: iconSize, height: iconSize), flipped: false) { rect in
                    templateImg.draw(in: rect)
                    (light ? NSColor.black : NSColor.white).set()
                    rect.fill(using: .sourceAtop)
                    return true
                }
                let iconRect = NSRect(
                    x: 16,
                    y: floor((ptH - iconSize) / 2),
                    width: iconSize,
                    height: iconSize
                )
                tinted.draw(in: iconRect)

                // Adjacent label preview ("Modiv") for visual balance & spacing inspection
                let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: light ? NSColor.black : NSColor.white
                ]
                let label = NSAttributedString(string: "Modiv", attributes: attrs)
                let labelSize = label.size()
                label.draw(at: NSPoint(x: iconRect.maxX + 8, y: floor((ptH - labelSize.height) / 2)))
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "ModivMenuBarVerify", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to encode icon PNG"])
        }
        try data.write(to: url, options: .atomic)
    }

    static func run(outputDir: String) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        let icons = sampleIcons()
        let vitals = MenuBarHubVitalsSnapshot.captureOnDemand(rightSafeWidth: 260, includeNetworkThroughput: false)
        let audio = MenuBarHubAudio()
        audio.isEnabled = false

        // 1. Open latency benchmark on clean process (10 iterations of warm panel reuse)
        var warmState = MenuBarHubState(style: .pane)
        let warmHosting = NSHostingView(
            rootView: MenuBarHubPaneView(
                state: Binding(get: { warmState }, set: { warmState = $0 }),
                icons: icons,
                vitals: vitals,
                lang: .ko,
                audio: audio,
                onOpenIconMenu: { _ in },
                onPromoteIcon: { _ in },
                onRefreshVitals: { _ in }
            ).frame(width: 380, height: 460)
        )
        warmHosting.frame = CGRect(x: 0, y: 0, width: 380, height: 460)
        let warmPanel = NSPanel(
            contentRect: CGRect(x: -10_000, y: -10_000, width: 380, height: 460),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        warmPanel.contentView = warmHosting
        warmPanel.layoutIfNeeded()
        warmHosting.layoutSubtreeIfNeeded()
        warmPanel.orderOut(nil)

        var latenciesMs: [Double] = []
        for _ in 0..<10 {
            let t0 = CACurrentMediaTime()
            warmPanel.setFrame(CGRect(x: -10_000, y: -10_000, width: 380, height: 460), display: false)
            warmPanel.orderFrontRegardless()
            warmPanel.layoutIfNeeded()
            warmHosting.layoutSubtreeIfNeeded()
            warmHosting.displayIfNeeded()
            let elapsedMs = (CACurrentMediaTime() - t0) * 1000.0
            latenciesMs.append(elapsedMs)
            warmPanel.orderOut(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        warmPanel.close()
        let sortedLat = latenciesMs.sorted()
        let p50 = sortedLat[sortedLat.count / 2]
        let p95 = sortedLat[min(sortedLat.count - 1, Int(Double(sortedLat.count) * 0.95))]

        // 2. Open (5s) and closed/idle (6s) CPU & memory measurement on clean process
        var openState = MenuBarHubState(style: .pane)
        let openHosting = NSHostingView(
            rootView: MenuBarHubPaneView(
                state: Binding(get: { openState }, set: { openState = $0 }),
                icons: icons,
                vitals: vitals,
                lang: .ko,
                audio: audio,
                onOpenIconMenu: { _ in },
                onPromoteIcon: { _ in },
                onRefreshVitals: { _ in }
            ).frame(width: 380, height: 460)
        )
        let openPanel = NSPanel(
            contentRect: CGRect(x: -10_000, y: -10_000, width: 380, height: 460),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        openPanel.contentView = openHosting
        openPanel.layoutIfNeeded()
        openHosting.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))

        let openCPUStart = cpuTimeSeconds()
        RunLoop.main.run(until: Date().addingTimeInterval(5.0))
        let openCPUPct = (cpuTimeSeconds() - openCPUStart) / 5.0 * 100.0
        let openMemMB = physFootprintMB()

        openPanel.close()
        audio.rest()
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))

        let idleCPUStart = cpuTimeSeconds()
        RunLoop.main.run(until: Date().addingTimeInterval(6.0))
        let idleCPUPct = (cpuTimeSeconds() - idleCPUStart) / 6.0 * 100.0
        let idleMemMB = physFootprintMB()

        // 3. Light & Dark visual captures for Pane, Deck, and Vitals Cards
        let statsVM = StatsViewModel.shared
        statsVM.snapshot = MachTelemetryBroker.shared.snapshot()
        statsVM.recomputeVitalsDiagnosis()

        let sampleRingContext = ActionRingLogic.resolveContext(
            urls: [
                URL(fileURLWithPath: "/tmp/modiv-sample-hero.png"),
                URL(fileURLWithPath: "/tmp/modiv-sample-card.jpg")
            ]
        )
        let sampleQuickModules: [MenuBarPopoverQuickModuleItem] = [
            MenuBarPopoverQuickModuleItem(id: "mxmouse", name: "MX 마우스 프로", iconSymbol: "computermouse", badge: .pinned),
            MenuBarPopoverQuickModuleItem(id: "cleaner", name: "Mac 클리너·디스크 맵", iconSymbol: "internaldrive", badge: .recent),
            MenuBarPopoverQuickModuleItem(id: "display", name: "디스플레이 DDC", iconSymbol: "display"),
            MenuBarPopoverQuickModuleItem(id: "clipboard", name: "클립보드", iconSymbol: "doc.on.clipboard")
        ]

        for light in [false, true] {
            let suffix = light ? "light" : "dark"

            var paneState = MenuBarHubState(style: .pane)
            let paneView = MenuBarHubPaneView(
                state: Binding(get: { paneState }, set: { paneState = $0 }),
                icons: icons,
                vitals: vitals,
                lang: .ko,
                audio: audio,
                onOpenIconMenu: { _ in },
                onPromoteIcon: { _ in },
                onRefreshVitals: { _ in }
            ).padding(12)
            try renderViewPNG(
                paneView,
                to: outURL.appendingPathComponent("hub-pane-\(suffix).png"),
                size: CGSize(width: 440, height: 500),
                light: light
            )

            var deckState = MenuBarHubState(style: .deck)
            let deckView = MenuBarHubDeckView(
                state: Binding(get: { deckState }, set: { deckState = $0 }),
                icons: icons,
                vitals: vitals,
                lang: .ko,
                audio: audio,
                onOpenIconMenu: { _ in },
                onPromoteIcon: { _ in },
                onRefreshVitals: { _ in }
            ).padding(12)
            try renderViewPNG(
                deckView,
                to: outURL.appendingPathComponent("hub-deck-\(suffix).png"),
                size: CGSize(width: 440, height: 500),
                light: light
            )

            let ringView = ActionRingOverlayView(
                context: sampleRingContext,
                selectedIndex: 0,
                lang: .ko
            )
            .padding(16)
            try renderViewPNG(
                ringView,
                to: outURL.appendingPathComponent("action-ring-\(suffix).png"),
                size: CGSize(width: 340, height: 340),
                light: light
            )

            let statusPopoverView = MenuBarHubPopoverShell(
                lang: .ko,
                vitals: vitals,
                toggles: MenuBarPopoverToggleStates(purePasteOn: true, keepAwakeOn: false, darkModeOn: !light),
                modules: sampleQuickModules,
                selectedModuleID: "cleaner",
                onSelectModule: { _ in },
                onOpenDestination: { _ in },
                onRunInstantAction: { _ in },
                onOpenHub: {},
                onOpenSettings: {},
                onQuit: {}
            ) {
                EmptyView()
            }
            .padding(12)
            try renderViewPNG(
                statusPopoverView,
                to: outURL.appendingPathComponent("statusbar-popover-\(suffix).png"),
                size: CGSize(width: 400, height: 0),
                light: light,
                scale: 2
            )
            try renderViewPNG(
                statusPopoverView,
                to: outURL.appendingPathComponent("statusbar-popover-\(suffix)-1x.png"),
                size: CGSize(width: 400, height: 0),
                light: light,
                scale: 1
            )
            try renderViewPNG(
                statusPopoverView,
                to: outURL.appendingPathComponent("statusbar-popover-\(suffix)-2x.png"),
                size: CGSize(width: 400, height: 0),
                light: light,
                scale: 2
            )

            let updateBannerPopoverView = MenuBarHubPopoverShell(
                lang: .ko,
                vitals: vitals,
                toggles: MenuBarPopoverToggleStates(purePasteOn: true, keepAwakeOn: true, darkModeOn: !light),
                modules: sampleQuickModules,
                selectedModuleID: "mxmouse",
                onSelectModule: { _ in },
                onOpenDestination: { _ in },
                onRunInstantAction: { _ in },
                onOpenHub: {},
                onOpenSettings: {},
                onQuit: {},
                availableUpdateVersion: "2.4.0",
                onInstallUpdate: {}
            ) {
                EmptyView()
            }
            .padding(12)
            try renderViewPNG(
                updateBannerPopoverView,
                to: outURL.appendingPathComponent("statusbar-popover-update-\(suffix)-2x.png"),
                size: CGSize(width: 400, height: 0),
                light: light,
                scale: 2
            )

            try renderMenuBarIconPNG(
                to: outURL.appendingPathComponent("menubar-icon-\(suffix)-1x.png"),
                light: light,
                scale: 1
            )
            try renderMenuBarIconPNG(
                to: outURL.appendingPathComponent("menubar-icon-\(suffix)-2x.png"),
                light: light,
                scale: 2
            )

            let vitalsView = ScrollView {
                StatsVitalsCardsView(viewModel: statsVM, lang: .ko, compact: false)
                    .padding(16)
            }
            try renderViewPNG(
                vitalsView,
                to: outURL.appendingPathComponent("vitals-cards-\(suffix).png"),
                size: CGSize(width: 780, height: 620),
                light: light
            )
        }
        statsVM.suspend()

        let report: [String: Any] = [
            "openLatencyMsP50": (p50 * 100).rounded() / 100,
            "openLatencyMsP95": (p95 * 100).rounded() / 100,
            "openStillCPUPercent": (openCPUPct * 100).rounded() / 100,
            "closedIdleCPUPercent": (idleCPUPct * 100).rounded() / 100,
            "openPhysFootprintMB": (openMemMB * 100).rounded() / 100,
            "idlePhysFootprintMB": (idleMemMB * 100).rounded() / 100,
            "screenshots": [
                "hub-pane-dark.png",
                "hub-pane-light.png",
                "hub-deck-dark.png",
                "hub-deck-light.png",
                "action-ring-dark.png",
                "action-ring-light.png",
                "statusbar-popover-dark.png",
                "statusbar-popover-light.png",
                "statusbar-popover-dark-1x.png",
                "statusbar-popover-dark-2x.png",
                "statusbar-popover-light-1x.png",
                "statusbar-popover-light-2x.png",
                "statusbar-popover-update-dark-2x.png",
                "statusbar-popover-update-light-2x.png",
                "menubar-icon-dark-1x.png",
                "menubar-icon-dark-2x.png",
                "menubar-icon-light-1x.png",
                "menubar-icon-light-2x.png",
                "vitals-cards-dark.png",
                "vitals-cards-light.png"
            ]
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try jsonData.write(to: outURL.appendingPathComponent("modiv-bench.json"), options: .atomic)
        print(String(data: jsonData, encoding: .utf8) ?? "{}")
    }
}
