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
        light: Bool
    ) throws {
        let appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        let wrapped = view
            .frame(width: size.width, height: size.height)
            .background(M.canvas)
            .environment(\.colorScheme, light ? .light : .dark)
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
        window.isOpaque = true
        window.backgroundColor = light ? NSColor.windowBackgroundColor : NSColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1.0)
        window.contentView = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        hosting.displayIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            window.close()
            throw NSError(domain: "ModivMenuBarVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap rep"])
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            window.close()
            throw NSError(domain: "ModivMenuBarVerify", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
        }
        try data.write(to: url, options: .atomic)
        window.close()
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
                size: CGSize(width: 400, height: 460),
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
                size: CGSize(width: 420, height: 480),
                light: light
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
                "vitals-cards-dark.png",
                "vitals-cards-light.png"
            ]
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try jsonData.write(to: outURL.appendingPathComponent("modiv-bench.json"), options: .atomic)
        print(String(data: jsonData, encoding: .utf8) ?? "{}")
    }
}
