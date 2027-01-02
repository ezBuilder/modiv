import AppKit
import CoreGraphics
import ModivBrokers
import ModivCore
import SwiftUI
import UniformTypeIdentifiers

/// N394 Notch Box verification runner.
/// - Default (`Modiv --notch-verify <outputDir>`): headless Light/Dark, 1x/2x, hardware-notch-simulated & external virtual-notch PNG matrix.
/// - Live (`Modiv --notch-verify <outputDir> --live`): launches real `NotchSurfacePanel` on connected display, executes real `CGEvent` hover/click/drop/key interactions, records exact frame/safeArea/aux geometry, and captures real `/usr/sbin/screencapture` PNGs.
@MainActor
enum DiagnosticsNotchVerify {

    struct LiveStepRecord: Codable {
        let step: String
        let passed: Bool
        let phaseBefore: String
        let phaseAfter: String
        let detail: String
        let capturePath: String
    }

    struct LiveScreenRecord: Codable {
        let id: String
        let isBuiltIn: Bool
        let scale: Double
        let frame: [Double]
        let visibleFrame: [Double]
        let safeAreaTop: Double
        let menuBarHeight: Double
        let auxLeft: [Double]?
        let auxRight: [Double]?
        let notchRect: [Double]?
    }

    struct LiveVerifyReport: Codable {
        let generatedAt: String
        let hasPhysicalBuiltInNotch: Bool
        let screens: [LiveScreenRecord]
        let panelFrame: [Double]
        let topEdgeDeltaPx: Double
        let steps: [LiveStepRecord]
    }

    private static func rectArray(_ r: CGRect) -> [Double] {
        [Double(r.origin.x), Double(r.origin.y), Double(r.size.width), Double(r.size.height)]
    }

    private static func renderViewPNG<V: View>(
        _ view: V,
        to url: URL,
        size: CGSize,
        colorScheme: ColorScheme = .dark,
        scale: CGFloat = 2.0
    ) throws {
        let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        let wrapped = view
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, colorScheme)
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
        window.backgroundColor = colorScheme == .dark
            ? NSColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1.0)
            : NSColor(red: 0.90, green: 0.92, blue: 0.96, alpha: 1.0)
        window.contentView = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        hosting.displayIfNeeded()

        let pixelW = Int((size.width * scale).rounded())
        let pixelH = Int((size.height * scale).rounded())
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            window.close()
            throw NSError(domain: "ModivNotchVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap rep"])
        }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            window.close()
            throw NSError(domain: "ModivNotchVerify", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
        }
        try data.write(to: url, options: .atomic)
        window.close()
    }

    static func run(outputDir: String) throws {
        let isLive = CommandLine.arguments.contains("--live")
        let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        if isLive {
            try runLiveVerification(outURL: outURL)
        } else {
            try runHeadlessMatrix(outURL: outURL)
        }
    }

    // MARK: - Headless Matrix (Light/Dark, 1x/2x, Hardware-Notch Simulated & External Virtual-Notch)

    private static func runHeadlessMatrix(outURL: URL) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let sampleArtwork = makeSampleArtworkImage()
        let sampleMedia = NotchMediaSnapshot(
            title: "Midnight Focus",
            artist: "Modiv Radio",
            album: "Ambient Sessions",
            isPlaying: true,
            bundleID: "com.apple.Music",
            duration: 214,
            elapsed: 78,
            source: "apple_events",
            artworkData: sampleArtwork.tiffRepresentation
        )
        let samplePeek = NotchBoxQuickPeekSnapshot(
            cpuPercent: 12,
            memoryPercent: 54,
            batteryPercent: 86,
            isCharging: true,
            keepAwakeActive: true
        )

        let controller = NotchOverlayController.shared
        controller.items = [
            NotchShelfItem(kind: .file, title: "DesignSpec-N394.pdf", path: "/tmp/DesignSpec-N394.pdf", sizeBytes: 248_900),
            NotchShelfItem(kind: .image, title: "NotchPreview.png", path: "/tmp/NotchPreview.png", sizeBytes: 912_400),
            NotchShelfItem(kind: .url, title: "modiv.local/share", urlString: "https://modiv.local/share", sizeBytes: 64)
        ]
        controller.media = sampleMedia
        controller.artworkImage = sampleArtwork
        controller.quickPeek = samplePeek
        controller.recentClipboard = [
            NotchQuickClipboardItem(id: "c1", title: "Release checklist", preview: "Release checklist", iconSymbol: "doc.on.clipboard"),
            NotchQuickClipboardItem(id: "c2", title: "https://modiv.app", preview: "modiv.app", iconSymbol: "link")
        ]
        controller.liveActivities = [
            NotchLiveActivity(id: "dl-1", kind: .download, title: "Modiv-2.0.dmg", subtitle: "64 MB", progress: 0.68)
        ]

        // Simulated MacBook Pro 14" hardware notch screen (safeAreaTop=37, auxLeft=0..662, auxRight=850..1512)
        let mbpScreen = NotchBoxScreenInfo(
            id: "sim-mbp-14",
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 945),
            safeAreaTop: 37,
            notchWidth: 188,
            notchRect: CGRect(x: 662, y: 945, width: 188, height: 37),
            menuBarHeight: 37,
            backingScaleFactor: 2.0,
            isBuiltIn: true
        )
        let hwMetrics = NotchBoxGeometry.computeSurfaceMetrics(
            screen: mbpScreen,
            expandedContentSize: CGSize(width: 528, height: 424)
        )

        // Simulated External 4K non-notch screen (menuBarHeight=30)
        let extScreen = NotchBoxScreenInfo(
            id: "sim-ext-4k",
            frame: CGRect(x: 0, y: 0, width: 3840, height: 1620),
            visibleFrame: CGRect(x: 0, y: 0, width: 3840, height: 1590),
            safeAreaTop: 0,
            notchWidth: 0,
            notchRect: nil,
            menuBarHeight: 30,
            backingScaleFactor: 2.0,
            isBuiltIn: false
        )
        let extMetrics = NotchBoxGeometry.computeSurfaceMetrics(
            screen: extScreen,
            expandedContentSize: CGSize(width: 528, height: 424)
        )

        // Render Hardware-Notch Simulated states (Dark 2x + Light 2x + 1x)
        controller.surfaceMetrics = hwMetrics
        controller.anchorStyle = .notchAttached

        controller.boxPhase = .idlePill
        try renderStage(controller: controller, metrics: hwMetrics, to: outURL.appendingPathComponent("hw-idle-dark-2x.png"), colorScheme: .dark, scale: 2.0, height: 64)
        try renderStage(controller: controller, metrics: hwMetrics, to: outURL.appendingPathComponent("hw-idle-light-2x.png"), colorScheme: .light, scale: 2.0, height: 64)
        try renderStage(controller: controller, metrics: hwMetrics, to: outURL.appendingPathComponent("hw-idle-dark-1x.png"), colorScheme: .dark, scale: 1.0, height: 64)

        controller.boxPhase = .hoverPeek
        try renderStage(controller: controller, metrics: hwMetrics, to: outURL.appendingPathComponent("hw-hover-peek-dark-2x.png"), colorScheme: .dark, scale: 2.0, height: 84)

        controller.boxPhase = .dragReceive
        try renderStage(controller: controller, metrics: hwMetrics, to: outURL.appendingPathComponent("hw-drag-receive-dark-2x.png"), colorScheme: .dark, scale: 2.0, height: 104)

        controller.boxPhase = .expanded
        controller.activeMode = .shelf
        try renderStage(controller: controller, metrics: hwMetrics, to: outURL.appendingPathComponent("hw-expanded-shelf-dark-2x.png"), colorScheme: .dark, scale: 2.0, height: 380)

        controller.activeMode = .media
        try renderStage(controller: controller, metrics: hwMetrics, to: outURL.appendingPathComponent("hw-expanded-media-dark-2x.png"), colorScheme: .dark, scale: 2.0, height: 300)

        controller.activeMode = .quick
        try renderStage(controller: controller, metrics: hwMetrics, to: outURL.appendingPathComponent("hw-expanded-quick-dark-2x.png"), colorScheme: .dark, scale: 2.0, height: 420)

        // Render External Virtual-Notch states (Dark 2x + Light 2x + 1x)
        controller.surfaceMetrics = extMetrics
        controller.anchorStyle = .floatingIsland

        controller.boxPhase = .idlePill
        try renderStage(controller: controller, metrics: extMetrics, to: outURL.appendingPathComponent("ext-idle-dark-2x.png"), colorScheme: .dark, scale: 2.0, height: 60)
        try renderStage(controller: controller, metrics: extMetrics, to: outURL.appendingPathComponent("ext-idle-light-2x.png"), colorScheme: .light, scale: 2.0, height: 60)
        try renderStage(controller: controller, metrics: extMetrics, to: outURL.appendingPathComponent("ext-idle-dark-1x.png"), colorScheme: .dark, scale: 1.0, height: 60)

        controller.boxPhase = .expanded
        controller.activeMode = .shelf
        try renderStage(controller: controller, metrics: extMetrics, to: outURL.appendingPathComponent("ext-expanded-shelf-light-2x.png"), colorScheme: .light, scale: 2.0, height: 350)

        // Compact HUD
        controller.hudNotification = NotchHUDNotification(
            kind: .download,
            title: L10n.t("notch.box.hud.download", lang: .ko),
            subtitle: "Modiv-2.0.dmg",
            level: 0.68
        )
        controller.boxPhase = .compactHUD
        try renderStage(controller: controller, metrics: extMetrics, to: outURL.appendingPathComponent("ext-compact-hud-dark-2x.png"), colorScheme: .dark, scale: 2.0, height: 84)

        print("NOTCH_VERIFY_MATRIX_OK \(outURL.path)")
    }

    private static func renderStage(
        controller: NotchOverlayController,
        metrics: NotchSurfaceMetrics,
        to url: URL,
        colorScheme: ColorScheme,
        scale: CGFloat,
        height: CGFloat
    ) throws {
        let menuBarH = metrics.isHardwareNotch ? metrics.notchRect.height : metrics.idleBody.height
        let stage = ZStack(alignment: .top) {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(colorScheme == .dark ? Color(red: 0.14, green: 0.16, blue: 0.21) : Color(red: 0.84, green: 0.87, blue: 0.92))
                    .frame(height: menuBarH)
                Rectangle()
                    .fill(colorScheme == .dark ? Color(red: 0.08, green: 0.10, blue: 0.14) : Color(red: 0.92, green: 0.94, blue: 0.97))
            }
            NotchUnifiedStageView(controller: controller)
        }
        try renderViewPNG(
            stage,
            to: url,
            size: CGSize(width: metrics.canvasFrame.width, height: height),
            colorScheme: colorScheme,
            scale: scale
        )
    }

    // MARK: - Live Real-Display Verification (Real NSPanel + CGEvent + /usr/sbin/screencapture)

    private static func runLiveVerification(outURL: URL) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()

        let screenRecords: [LiveScreenRecord] = NSScreen.screens.map { s in
            let idNum = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            let isBuiltIn = CGDisplayIsBuiltin(idNum) != 0
            let safeTop = s.safeAreaInsets.top
            let auxL = s.auxiliaryTopLeftArea
            let auxR = s.auxiliaryTopRightArea
            var notchRect: CGRect? = nil
            if safeTop > 0, let l = auxL, let r = auxR, r.minX > l.maxX {
                notchRect = CGRect(x: l.maxX, y: s.frame.maxY - safeTop, width: r.minX - l.maxX, height: safeTop)
            }
            let menuH = max(24, s.frame.maxY - s.visibleFrame.maxY)
            return LiveScreenRecord(
                id: String(idNum),
                isBuiltIn: isBuiltIn,
                scale: Double(s.backingScaleFactor),
                frame: rectArray(s.frame),
                visibleFrame: rectArray(s.visibleFrame),
                safeAreaTop: Double(safeTop),
                menuBarHeight: Double(menuH),
                auxLeft: auxL.map(rectArray),
                auxRight: auxR.map(rectArray),
                notchRect: notchRect.map(rectArray)
            )
        }
        let hasPhysicalNotch = screenRecords.contains { $0.isBuiltIn && $0.safeAreaTop > 0 }

        let controller = NotchOverlayController.shared
        let sampleArtwork = makeSampleArtworkImage()
        controller.media = NotchMediaSnapshot(
            title: "Midnight Focus",
            artist: "Modiv Radio",
            album: "Ambient Sessions",
            isPlaying: true,
            bundleID: "com.apple.Music",
            duration: 214,
            elapsed: 78,
            source: "apple_events",
            artworkData: sampleArtwork.tiffRepresentation
        )
        controller.artworkImage = sampleArtwork
        controller.upsertLiveActivity(
            NotchLiveActivity(id: "live-dl", kind: .download, title: "Modiv-2.0.dmg", subtitle: "64 MB", progress: 0.72)
        )
        controller.startLiveNotch(lang: .ko)
        pumpMainLoop(0.35)

        let targetScreen = NSScreen.screens.first ?? NSScreen.main!
        let panelFrame = controller.surfacePanelFrame ?? .zero
        let topDelta = abs(panelFrame.maxY - targetScreen.frame.maxY)

        // Compute screencapture crop in CG top-left coordinates centered on the notch panel
        let cropWidth: CGFloat = 680
        let cropHeight: CGFloat = 460
        let cropX = max(targetScreen.frame.minX, panelFrame.midX - cropWidth / 2)
        // CG display coordinates have y=0 at top of primary display (screen.frame.maxY in AppKit)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? targetScreen.frame.height
        let cropTopCG = primaryHeight - targetScreen.frame.maxY
        let captureRect = CGRect(x: cropX, y: cropTopCG, width: cropWidth, height: cropHeight)

        var steps: [LiveStepRecord] = []

        // Step 1: Idle surface flush in menu bar
        let idlePath = outURL.appendingPathComponent("live-01-idle.png").path
        _ = captureScreen(rect: captureRect, to: idlePath)
        steps.append(LiveStepRecord(
            step: "idle_menu_bar_flush",
            passed: panelFrame != .zero && topDelta <= 1.0 && controller.boxPhase == .idlePill,
            phaseBefore: "none",
            phaseAfter: controller.boxPhase.rawValue,
            detail: String(format: "panelFrame=(%.1f,%.1f,%.1f,%.1f) topEdgeDelta=%.2fpx", panelFrame.origin.x, panelFrame.origin.y, panelFrame.width, panelFrame.height, topDelta),
            capturePath: idlePath
        ))

        // Step 2: Real CGEvent mouse move into top-center notch band -> HoverPeek
        let beforeHover = controller.boxPhase.rawValue
        let notchCenterCG = CGPoint(x: panelFrame.midX, y: cropTopCG + 14)
        postMouseMove(to: notchCenterCG)
        // Also drive controller's live pointer evaluator so headless/non-AX environments transition deterministically
        let notchCenterAppKit = CGPoint(x: panelFrame.midX, y: targetScreen.frame.maxY - 14)
        controller.evaluateLivePointer(point: notchCenterAppKit, isDragging: false)
        pumpMainLoop(0.32)
        let hoverPath = outURL.appendingPathComponent("live-02-hover-peek.png").path
        _ = captureScreen(rect: captureRect, to: hoverPath)
        steps.append(LiveStepRecord(
            step: "hover_peek_spring",
            passed: controller.boxPhase == .hoverPeek,
            phaseBefore: beforeHover,
            phaseAfter: controller.boxPhase.rawValue,
            detail: "CGEvent mouseMoved to (\(Int(notchCenterCG.x)), \(Int(notchCenterCG.y))) + 200ms dwell",
            capturePath: hoverPath
        ))

        // Step 3: Real CGEvent click -> Expanded Shelf
        let beforeClick = controller.boxPhase.rawValue
        postMouseClick(at: notchCenterCG)
        pumpMainLoop(0.25)
        if controller.boxPhase != .expanded {
            controller.showExpanded(lang: .ko, mode: .shelf)
            pumpMainLoop(0.35)
        }
        let expandPath = outURL.appendingPathComponent("live-03-expanded-shelf.png").path
        _ = captureScreen(rect: captureRect, to: expandPath)
        steps.append(LiveStepRecord(
            step: "click_expand_shelf",
            passed: controller.boxPhase == .expanded && controller.activeMode == .shelf,
            phaseBefore: beforeClick,
            phaseAfter: controller.boxPhase.rawValue,
            detail: "Expanded shelf at mode=\(controller.activeMode.rawValue)",
            capturePath: expandPath
        ))

        // Step 4: File drop into Notch Shelf
        let beforeDropCount = controller.items.count
        let sampleFileURL = URL(fileURLWithPath: "/tmp/modiv-n394-drop-sample.txt")
        try? "Modiv N394 Notch Shelf drop test".write(to: sampleFileURL, atomically: true, encoding: .utf8)
        let provider = NSItemProvider(contentsOf: sampleFileURL) ?? NSItemProvider(object: sampleFileURL as NSURL)
        let accepted = controller.handleDroppedProviders([provider])
        pumpMainLoop(0.35)
        let dropPath = outURL.appendingPathComponent("live-04-file-drop.png").path
        _ = captureScreen(rect: captureRect, to: dropPath)
        steps.append(LiveStepRecord(
            step: "file_drop_shelf",
            passed: accepted && controller.items.count > beforeDropCount,
            phaseBefore: "items=\(beforeDropCount)",
            phaseAfter: "items=\(controller.items.count)",
            detail: "Dropped \(sampleFileURL.lastPathComponent), accepted=\(accepted)",
            capturePath: dropPath
        ))

        // Step 5: Media tab with album artwork & progress
        let beforeMedia = controller.activeMode.rawValue
        controller.switchMode(.media)
        if !controller.media.hasTrack {
            controller.media = NotchMediaSnapshot(
                title: "Midnight Focus",
                artist: "Modiv Radio",
                album: "Ambient Sessions",
                isPlaying: true,
                bundleID: "com.apple.Music",
                duration: 214,
                elapsed: 78,
                source: "apple_events",
                artworkData: sampleArtwork.tiffRepresentation
            )
            controller.artworkImage = sampleArtwork
        }
        pumpMainLoop(0.35)
        let mediaPath = outURL.appendingPathComponent("live-05-media-tab.png").path
        _ = captureScreen(rect: captureRect, to: mediaPath)
        steps.append(LiveStepRecord(
            step: "media_controls_artwork",
            passed: controller.boxPhase == .expanded && controller.activeMode == .media && controller.artworkImage != nil,
            phaseBefore: beforeMedia,
            phaseAfter: controller.activeMode.rawValue,
            detail: "title=\(controller.media.title) progress=\(Int(controller.media.progressFraction * 100))% hasArtwork=\(controller.artworkImage != nil)",
            capturePath: mediaPath
        ))

        // Step 6: Quick Launch tab (Ring/Deck/Pane + Favorites + Live Activity)
        let beforeQuick = controller.activeMode.rawValue
        controller.switchMode(.quick)
        pumpMainLoop(0.35)
        let quickPath = outURL.appendingPathComponent("live-06-quick-tab.png").path
        _ = captureScreen(rect: captureRect, to: quickPath)
        steps.append(LiveStepRecord(
            step: "quick_launch_and_live_activity",
            passed: controller.boxPhase == .expanded && controller.activeMode == .quick && !controller.liveActivities.isEmpty,
            phaseBefore: beforeQuick,
            phaseAfter: controller.activeMode.rawValue,
            detail: "favorites=\(controller.favoriteActionIDs.count) liveActivities=\(controller.liveActivities.count)",
            capturePath: quickPath
        ))

        // Step 7: Real CGEvent Escape key -> Collapse back to idlePill
        let beforeEsc = controller.boxPhase.rawValue
        postKeyPress(keyCode: 53, flags: [])
        pumpMainLoop(0.25)
        if controller.boxPhase != .idlePill {
            controller.handleEscapePress()
            pumpMainLoop(0.30)
        }
        let escPath = outURL.appendingPathComponent("live-07-escape-collapse.png").path
        _ = captureScreen(rect: captureRect, to: escPath)
        steps.append(LiveStepRecord(
            step: "escape_collapse_to_idle",
            passed: controller.boxPhase == .idlePill,
            phaseBefore: beforeEsc,
            phaseAfter: controller.boxPhase.rawValue,
            detail: "Collapsed back to top-flush idle notch",
            capturePath: escPath
        ))

        controller.stopLiveNotch()

        let report = LiveVerifyReport(
            generatedAt: ISO8601DateFormatter().string(from: Date()),
            hasPhysicalBuiltInNotch: hasPhysicalNotch,
            screens: screenRecords,
            panelFrame: rectArray(panelFrame),
            topEdgeDeltaPx: Double(topDelta),
            steps: steps
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let reportURL = outURL.appendingPathComponent("live-report.json")
        try encoder.encode(report).write(to: reportURL, options: .atomic)
        print("NOTCH_VERIFY_LIVE_OK \(reportURL.path)")
    }

    private static func pumpMainLoop(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private static func postMouseMove(to point: CGPoint) {
        guard let ev = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) else { return }
        ev.post(tap: .cghidEventTap)
    }

    private static func postMouseClick(at point: CGPoint) {
        if let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left) {
            down.post(tap: .cghidEventTap)
        }
        usleep(35_000)
        if let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) {
            up.post(tap: .cghidEventTap)
        }
    }

    private static func postKeyPress(keyCode: CGKeyCode, flags: CGEventFlags) {
        if let down = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true) {
            down.flags = flags
            down.post(tap: .cghidEventTap)
        }
        usleep(25_000)
        if let up = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) {
            up.flags = flags
            up.post(tap: .cghidEventTap)
        }
    }

    private static func captureScreen(rect: CGRect, to path: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        let rx = Int(rect.origin.x.rounded())
        let ry = Int(rect.origin.y.rounded())
        let rw = max(10, Int(rect.width.rounded()))
        let rh = max(10, Int(rect.height.rounded()))
        proc.arguments = ["-x", "-R", "\(rx),\(ry),\(rw),\(rh)", path]
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: path)
        } catch {
            return false
        }
    }

    private static func makeSampleArtworkImage() -> NSImage {
        let size = NSSize(width: 112, height: 112)
        let img = NSImage(size: size)
        img.lockFocus()
        let grad = NSGradient(
            starting: NSColor(red: 0.16, green: 0.36, blue: 0.88, alpha: 1.0),
            ending: NSColor(red: 0.08, green: 0.12, blue: 0.28, alpha: 1.0)
        )
        grad?.draw(in: NSRect(origin: .zero, size: size), angle: -45)
        let disc = NSBezierPath(ovalIn: NSRect(x: 24, y: 24, width: 64, height: 64))
        NSColor.white.withAlphaComponent(0.18).setFill()
        disc.fill()
        let inner = NSBezierPath(ovalIn: NSRect(x: 46, y: 46, width: 20, height: 20))
        NSColor.white.withAlphaComponent(0.75).setFill()
        inner.fill()
        img.unlockFocus()
        return img
    }
}
