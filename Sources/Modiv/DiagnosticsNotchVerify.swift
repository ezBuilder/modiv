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
        let hasRealMediaApp: Bool
        let realMediaTitle: String
        let screens: [LiveScreenRecord]
        let panelFrame: [Double]
        let topEdgeDeltaPx: Double
        let quickSurfaceHeightPt: Double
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

        // Configure QuickSurfaceRouter with real PluginHost & ModivAppState so Ring/Deck/Pane/Favorites work identically to production.
        let appState = ModivAppState()
        let host = try? PluginHost()
        if let host {
            QuickSurfaceRouter.shared.configure(
                host: host,
                appState: appState,
                onOpenMainHub: { _ in },
                onTogglePalette: { _ in },
                onToggleStatusBarPopover: {}
            )
        }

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

        // Check real Now Playing info BEFORE anything else (never fake sample media as real)
        let realMedia = NotchShelfBroker.shared.fetchNowPlaying()
        let hasRealMediaApp = realMedia.hasTrack

        // Clean shelf before test
        NotchShelfBroker.shared.clearItems()

        let controller = NotchOverlayController.shared
        controller.upsertLiveActivity(
            NotchLiveActivity(id: "live-dl", kind: .download, title: "Modiv-2.0.dmg", subtitle: "64 MB", progress: 0.72)
        )
        controller.startLiveNotch(lang: .ko)
        pumpMainLoop(0.40)

        let targetScreen = NSScreen.screens.first ?? NSScreen.main!
        let panelFrame = controller.surfacePanelFrame ?? .zero
        let topDelta = abs(panelFrame.maxY - targetScreen.frame.maxY)

        // Compute screencapture crop in CG top-left coordinates centered on the notch panel
        let cropWidth: CGFloat = 680
        let cropHeight: CGFloat = 460
        let cropX = max(targetScreen.frame.minX, panelFrame.midX - cropWidth / 2)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? targetScreen.frame.height
        let cropTopCG = primaryHeight - targetScreen.frame.maxY
        let captureRect = CGRect(x: cropX, y: cropTopCG, width: cropWidth, height: cropHeight)

        func cgPoint(forHitTarget id: String) -> CGPoint? {
            guard let r = controller.diagnosticHitTargets[id], r.width > 0, r.height > 0 else { return nil }
            let pf = controller.surfacePanelFrame ?? panelFrame
            let panelTopCG = primaryHeight - pf.maxY
            return CGPoint(x: pf.minX + r.midX, y: panelTopCG + r.midY)
        }

        func clickHitTarget(_ id: String, waitAfter: TimeInterval = 0.35) -> (clicked: Bool, point: CGPoint?) {
            guard let pt = cgPoint(forHitTarget: id) else { return (false, nil) }
            postMouseMove(to: pt)
            pumpMainLoop(0.05)
            postMouseClick(at: pt)
            pumpMainLoop(waitAfter)
            return (true, pt)
        }

        func reopenQuickTabViaCGEvent() -> Bool {
            if controller.boxPhase == .expanded && controller.activeMode == .quick {
                return true
            }
            if controller.boxPhase != .expanded {
                let awayAppKit = CGPoint(x: panelFrame.midX, y: targetScreen.frame.maxY - 260)
                controller.evaluateLivePointer(point: awayAppKit, isDragging: false)
                pumpMainLoop(0.06)

                let notchTopCG = CGPoint(x: panelFrame.midX, y: cropTopCG + 14)
                postMouseMove(to: notchTopCG)
                let notchTopAppKit = CGPoint(x: panelFrame.midX, y: targetScreen.frame.maxY - 14)
                controller.evaluateLivePointer(point: notchTopAppKit, isDragging: false)
                let waitHover = Date().addingTimeInterval(0.45)
                while controller.boxPhase != .hoverPeek && Date() < waitHover {
                    pumpMainLoop(0.02)
                }
                let surfacePt = cgPoint(forHitTarget: "notch.surface") ?? notchTopCG
                postMouseClick(at: surfacePt)
                pumpMainLoop(0.40)
            }
            if controller.boxPhase == .expanded && controller.activeMode != .quick {
                _ = clickHitTarget("tab.quick", waitAfter: 0.40)
            }
            return controller.boxPhase == .expanded && controller.activeMode == .quick
        }

        var steps: [LiveStepRecord] = []

        // Reset cursor away from top band so previous run's pointer position never suppresses hover dwell
        postMouseMove(to: CGPoint(x: panelFrame.midX, y: cropTopCG + 360))
        controller.evaluateLivePointer(point: CGPoint(x: panelFrame.midX, y: targetScreen.frame.maxY - 360), isDragging: false)
        pumpMainLoop(0.15)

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

        // Step 2: Real CGEvent hover -> HoverPeek + intermediate frames (100ms / 200ms / 400ms) for zero ghosting check
        let beforeHover = controller.boxPhase.rawValue
        let notchCenterCG = CGPoint(x: panelFrame.midX, y: cropTopCG + 14)
        postMouseMove(to: notchCenterCG)
        let notchCenterAppKit = CGPoint(x: panelFrame.midX, y: targetScreen.frame.maxY - 14)
        controller.evaluateLivePointer(point: notchCenterAppKit, isDragging: false)
        // Wait for 200ms hover dwell to trigger phase switch
        let dwellDeadline = Date().addingTimeInterval(0.35)
        while controller.boxPhase != .hoverPeek && Date() < dwellDeadline {
            pumpMainLoop(0.015)
        }
        let hover100Path = outURL.appendingPathComponent("live-02-hover-100ms.png").path
        pumpMainLoop(0.10)
        _ = captureScreen(rect: captureRect, to: hover100Path)

        let hover200Path = outURL.appendingPathComponent("live-02-hover-200ms.png").path
        pumpMainLoop(0.10)
        _ = captureScreen(rect: captureRect, to: hover200Path)

        let hover400Path = outURL.appendingPathComponent("live-02-hover-400ms.png").path
        pumpMainLoop(0.20)
        _ = captureScreen(rect: captureRect, to: hover400Path)
        let hoverPath = outURL.appendingPathComponent("live-02-hover-peek.png").path
        try? FileManager.default.removeItem(atPath: hoverPath)
        try? FileManager.default.copyItem(atPath: hover400Path, toPath: hoverPath)

        steps.append(LiveStepRecord(
            step: "hover_peek_spring_frames",
            passed: controller.boxPhase == .hoverPeek,
            phaseBefore: beforeHover,
            phaseAfter: controller.boxPhase.rawValue,
            detail: "Captured 100ms/200ms/400ms frames at (\(Int(notchCenterCG.x)),\(Int(notchCenterCG.y)))",
            capturePath: hover400Path
        ))

        // Step 3: Real CGEvent click -> Expanded Shelf (NO state fallback!)
        let beforeClick = controller.boxPhase.rawValue
        let clickTarget = cgPoint(forHitTarget: "notch.surface") ?? notchCenterCG
        postMouseClick(at: clickTarget)
        pumpMainLoop(0.45)
        let expandPath = outURL.appendingPathComponent("live-03-expanded-shelf.png").path
        _ = captureScreen(rect: captureRect, to: expandPath)
        steps.append(LiveStepRecord(
            step: "click_expand_shelf",
            passed: controller.boxPhase == .expanded && controller.activeMode == .shelf,
            phaseBefore: beforeClick,
            phaseAfter: controller.boxPhase.rawValue,
            detail: "Real CGEvent click at (\(Int(clickTarget.x)),\(Int(clickTarget.y))) -> phase=\(controller.boxPhase.rawValue) mode=\(controller.activeMode.rawValue)",
            capturePath: expandPath
        ))

        // Step 4: Real Finder file drag-and-drop via CGEvent leftMouseDown -> leftMouseDragged -> leftMouseUp (NO handleDroppedProviders direct call!)
        // Drag directly from Finder icon onto the expanded Shelf dropzone center (below the 30pt menu bar).
        let beforeDropCount = controller.items.count
        let dropTargetCG = cgPoint(forHitTarget: "shelf.dropzone") ?? CGPoint(x: panelFrame.midX, y: cropTopCG + 105)
        let dragResult = performRealFinderDragToNotch(
            targetDropPointCG: dropTargetCG,
            controller: controller
        )
        pumpMainLoop(0.55)
        let dropPath = outURL.appendingPathComponent("live-04-file-drop.png").path
        _ = captureScreen(rect: captureRect, to: dropPath)
        let dropPassed = controller.items.count > beforeDropCount
        steps.append(LiveStepRecord(
            step: "real_finder_file_drag_drop",
            passed: dropPassed,
            phaseBefore: "items=\(beforeDropCount)",
            phaseAfter: "items=\(controller.items.count)",
            detail: dragResult,
            capturePath: dropPath
        ))

        // Step 5: Real CGEvent click on Media tab + Play/Pause & Next button clicks
        if controller.boxPhase != .expanded {
            let awayAppKit = CGPoint(x: panelFrame.midX, y: targetScreen.frame.maxY - 260)
            controller.evaluateLivePointer(point: awayAppKit, isDragging: false)
            pumpMainLoop(0.06)
            postMouseMove(to: notchCenterCG)
            controller.evaluateLivePointer(point: notchCenterAppKit, isDragging: false)
            let waitH = Date().addingTimeInterval(0.45)
            while controller.boxPhase != .hoverPeek && Date() < waitH { pumpMainLoop(0.02) }
            postMouseClick(at: cgPoint(forHitTarget: "notch.surface") ?? notchCenterCG)
            pumpMainLoop(0.40)
        }
        let beforeMediaMode = controller.activeMode.rawValue
        let mediaTabClick = clickHitTarget("tab.media", waitAfter: 0.40)
        let mediaPath = outURL.appendingPathComponent("live-05-media-tab.png").path
        _ = captureScreen(rect: captureRect, to: mediaPath)
        let mediaTabSwitched = controller.boxPhase == .expanded && controller.activeMode == .media

        // Click Play/Pause and Next via real CGEvent
        controller.lastMediaCommandTriggered = nil
        let playBefore = controller.media.isPlaying
        let playClick = clickHitTarget("media.playPause", waitAfter: 0.30)
        let playCmdTriggered = controller.lastMediaCommandTriggered == "togglePlayPause"
        let playAfter = controller.media.isPlaying

        controller.lastMediaCommandTriggered = nil
        let titleBefore = controller.media.title
        let nextClick = clickHitTarget("media.next", waitAfter: 0.30)
        let nextCmdTriggered = controller.lastMediaCommandTriggered == "nextTrack"
        let titleAfter = controller.media.title

        steps.append(LiveStepRecord(
            step: "media_tab_click_and_controls",
            passed: mediaTabClick.clicked && mediaTabSwitched && playClick.clicked && playCmdTriggered && nextClick.clicked && nextCmdTriggered,
            phaseBefore: beforeMediaMode,
            phaseAfter: controller.activeMode.rawValue,
            detail: "tabClicked=\(mediaTabClick.clicked) playPauseClicked=\(playClick.clicked)(cmd=\(playCmdTriggered),playing:\(playBefore)->\(playAfter)) nextClicked=\(nextClick.clicked)(cmd=\(nextCmdTriggered),title:\(titleBefore)->\(titleAfter)) hasRealMediaApp=\(hasRealMediaApp)",
            capturePath: mediaPath
        ))

        // Step 6: Real CGEvent click on Quick Launch tab + height check
        let beforeQuickMode = controller.activeMode.rawValue
        let quickTabClick = clickHitTarget("tab.quick", waitAfter: 0.45)
        let quickSurfaceHeight = Double(controller.diagnosticHitTargets["notch.surface"]?.height ?? 0)
        let quickPath = outURL.appendingPathComponent("live-06-quick-tab.png").path
        _ = captureScreen(rect: captureRect, to: quickPath)
        steps.append(LiveStepRecord(
            step: "quick_tab_click_and_fit_height",
            passed: quickTabClick.clicked && controller.activeMode == .quick && quickSurfaceHeight > 180 && quickSurfaceHeight < 330,
            phaseBefore: beforeQuickMode,
            phaseAfter: controller.activeMode.rawValue,
            detail: String(format: "tabClicked=%@ surfaceHeightPt=%.1f favorites=%d liveActivities=%d", "\(quickTabClick.clicked)", quickSurfaceHeight, controller.favoriteActionIDs.count, controller.liveActivities.count),
            capturePath: quickPath
        ))

        // Step 6a: Real CGEvent clicks on Ring / Deck / Pane surface cards
        // Ring
        _ = reopenQuickTabViaCGEvent()
        let ringClick = clickHitTarget("quick.ring", waitAfter: 0.40)
        let ringOpened = ActionRingController.shared.isVisible
        ActionRingController.shared.dismiss()
        pumpMainLoop(0.20)
        steps.append(LiveStepRecord(
            step: "quick_launch_ring_click",
            passed: ringClick.clicked && ringOpened,
            phaseBefore: "closed",
            phaseAfter: ringOpened ? "visible" : "closed",
            detail: "clicked=\(ringClick.clicked) ActionRing.isVisible=\(ringOpened)",
            capturePath: ""
        ))

        // Deck
        _ = reopenQuickTabViaCGEvent()
        let deckClick = clickHitTarget("quick.deck", waitAfter: 0.40)
        let deckOpened = MenuBarHubPanelController.shared.isVisible
        MenuBarHubPanelController.shared.dismiss()
        pumpMainLoop(0.20)
        steps.append(LiveStepRecord(
            step: "quick_launch_deck_click",
            passed: deckClick.clicked && deckOpened,
            phaseBefore: "closed",
            phaseAfter: deckOpened ? "visible" : "closed",
            detail: "clicked=\(deckClick.clicked) HubPanel(Deck).isVisible=\(deckOpened)",
            capturePath: ""
        ))

        // Pane
        _ = reopenQuickTabViaCGEvent()
        let paneClick = clickHitTarget("quick.pane", waitAfter: 0.40)
        let paneOpened = MenuBarHubPanelController.shared.isVisible
        MenuBarHubPanelController.shared.dismiss()
        pumpMainLoop(0.20)
        steps.append(LiveStepRecord(
            step: "quick_launch_pane_click",
            passed: paneClick.clicked && paneOpened,
            phaseBefore: "closed",
            phaseAfter: paneOpened ? "visible" : "closed",
            detail: "clicked=\(paneClick.clicked) HubPanel(Pane).isVisible=\(paneOpened)",
            capturePath: ""
        ))

        // Step 6b: Real CGEvent clicks on each of the 5 Favorites
        let favoritesToTest = ["capture_area", "quick_ocr", "keep_awake", "pure_paste", "dark_mode"]
        for favID in favoritesToTest {
            _ = reopenQuickTabViaCGEvent()
            switch favID {
            case "capture_area", "quick_ocr":
                controller.statusNote = nil
                let favClick = clickHitTarget("quick.fav.\(favID)", waitAfter: 0.35)
                let screencapRunning = isProcessRunning(name: "screencapture")
                let noteSet = (controller.statusNote != nil)
                // Cancel interactive screencapture if it spawned so verification doesn't stall
                if screencapRunning {
                    postKeyPress(keyCode: 53, flags: [])
                    pumpMainLoop(0.20)
                    terminateProcesses(named: "screencapture")
                    pumpMainLoop(0.15)
                }
                steps.append(LiveStepRecord(
                    step: "quick_fav_\(favID)_click",
                    passed: favClick.clicked && (screencapRunning || noteSet),
                    phaseBefore: "idle",
                    phaseAfter: screencapRunning ? "screencapture_spawned" : (noteSet ? "triggered" : "unchanged"),
                    detail: "clicked=\(favClick.clicked) screencaptureSpawned=\(screencapRunning) statusNote=\(controller.statusNote ?? "nil")",
                    capturePath: ""
                ))

            case "keep_awake":
                let before = PowerBroker.shared.isKeepAwakeActive()
                let favClick = clickHitTarget("quick.fav.keep_awake", waitAfter: 0.25)
                let after = PowerBroker.shared.isKeepAwakeActive()
                if after != before {
                    _ = PowerBroker.shared.setKeepAwake(enabled: before)
                }
                steps.append(LiveStepRecord(
                    step: "quick_fav_keep_awake_click",
                    passed: favClick.clicked && (after != before),
                    phaseBefore: "keepAwake=\(before)",
                    phaseAfter: "keepAwake=\(after)",
                    detail: "clicked=\(favClick.clicked) toggled \(before)->\(after) (restored)",
                    capturePath: ""
                ))

            case "pure_paste":
                let before = NativeBrokerHub.shared.clipboard.purePasteDefault
                let favClick = clickHitTarget("quick.fav.pure_paste", waitAfter: 0.25)
                let after = NativeBrokerHub.shared.clipboard.purePasteDefault
                if after != before {
                    NativeBrokerHub.shared.clipboard.purePasteDefault = before
                }
                steps.append(LiveStepRecord(
                    step: "quick_fav_pure_paste_click",
                    passed: favClick.clicked && (after != before),
                    phaseBefore: "purePaste=\(before)",
                    phaseAfter: "purePaste=\(after)",
                    detail: "clicked=\(favClick.clicked) toggled \(before)->\(after) (restored)",
                    capturePath: ""
                ))

            case "dark_mode":
                let before = currentSystemDarkMode()
                let favClick = clickHitTarget("quick.fav.dark_mode", waitAfter: 0.55)
                let after = currentSystemDarkMode()
                if after != before {
                    _ = NativeBrokerHub.shared.system.toggle(key: "dark_mode")
                    pumpMainLoop(0.35)
                }
                steps.append(LiveStepRecord(
                    step: "quick_fav_dark_mode_click",
                    passed: favClick.clicked && (after != before),
                    phaseBefore: "darkMode=\(before)",
                    phaseAfter: "darkMode=\(after)",
                    detail: "clicked=\(favClick.clicked) toggled \(before)->\(after) (restored)",
                    capturePath: ""
                ))

            default:
                break
            }
        }

        // Step 7: Real CGEvent Escape key -> Collapse back to idlePill (NO fallback!)
        _ = reopenQuickTabViaCGEvent()
        let beforeEsc = controller.boxPhase.rawValue
        postKeyPress(keyCode: 53, flags: [])
        pumpMainLoop(0.40)
        let escPath = outURL.appendingPathComponent("live-07-escape-collapse.png").path
        _ = captureScreen(rect: captureRect, to: escPath)
        steps.append(LiveStepRecord(
            step: "escape_collapse_to_idle",
            passed: controller.boxPhase == .idlePill,
            phaseBefore: beforeEsc,
            phaseAfter: controller.boxPhase.rawValue,
            detail: "Real CGEvent Escape key -> phase=\(controller.boxPhase.rawValue)",
            capturePath: escPath
        ))

        controller.stopLiveNotch()
        QuickSurfaceRouter.shared.teardown()

        let report = LiveVerifyReport(
            generatedAt: ISO8601DateFormatter().string(from: Date()),
            hasPhysicalBuiltInNotch: hasPhysicalNotch,
            hasRealMediaApp: hasRealMediaApp,
            realMediaTitle: realMedia.title,
            screens: screenRecords,
            panelFrame: rectArray(panelFrame),
            topEdgeDeltaPx: Double(topDelta),
            quickSurfaceHeightPt: quickSurfaceHeight,
            steps: steps
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let reportURL = outURL.appendingPathComponent("live-report.json")
        try encoder.encode(report).write(to: reportURL, options: .atomic)
        print("NOTCH_VERIFY_LIVE_OK \(reportURL.path)")
    }

    /// Opens a real Finder window containing a test file, locates the file icon via Accessibility/Finder,
    /// and drags it to the Notch Shelf via real CGEvent `leftMouseDown -> leftMouseDragged -> leftMouseUp`.
    private static func performRealFinderDragToNotch(
        targetDropPointCG: CGPoint,
        controller: NotchOverlayController
    ) -> String {
        let dirURL = URL(fileURLWithPath: "/tmp/modiv-n394-drag-dir", isDirectory: true)
        let fileName = "modiv-n394-drop-sample.txt"
        let fileURL = dirURL.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: dirURL)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        try? "Modiv N394 real Finder drag drop test".write(to: fileURL, atomically: true, encoding: .utf8)

        let winLeft = max(80, Int(targetDropPointCG.x) - 220)
        let winTop = max(480, Int(targetDropPointCG.y) + 340)
        let winRight = winLeft + 440
        let winBottom = winTop + 260

        let openScript = """
        tell application "Finder"
            activate
            set targetFolder to POSIX file "\(dirURL.path)" as alias
            set w to make new Finder window to targetFolder
            set current view of w to icon view
            set toolbar visible of w to false
            set statusbar visible of w to false
            set sidebar width of w to 0
            set bounds of w to {\(winLeft), \(winTop), \(winRight), \(winBottom)}
            delay 0.25
            set position of item "\(fileName)" of w to {140, 95}
            select item "\(fileName)" of w
        end tell
        """
        _ = runAppleScript(openScript)
        pumpMainLoop(0.45)

        // Locate file icon center via Accessibility on Finder, falling back to deterministic icon-view position
        let fallbackStart = CGPoint(x: CGFloat(winLeft + 140), y: CGFloat(winTop + 28 + 95))
        let axPoint = findFinderFileAXCenter(fileName: fileName)
        let startCG = axPoint ?? fallbackStart

        // Perform real CGEvent drag: leftMouseDown on Finder file -> smooth leftMouseDragged to Shelf dropzone -> leftMouseUp
        let dragSrc = CGEventSource(stateID: .hidSystemState)
        postMouseMove(to: startCG)
        pumpMainLoop(0.08)
        if let down = CGEvent(mouseEventSource: dragSrc, mouseType: .leftMouseDown, mouseCursorPosition: startCG, mouseButton: .left) {
            down.setIntegerValueField(.mouseEventClickState, value: 1)
            down.post(tap: .cghidEventTap)
        }
        usleep(120_000)

        let totalSteps = 28
        for i in 1...totalSteps {
            let t = CGFloat(i) / CGFloat(totalSteps)
            let pt = CGPoint(
                x: startCG.x + (targetDropPointCG.x - startCG.x) * t,
                y: startCG.y + (targetDropPointCG.y - startCG.y) * t
            )
            if let drag = CGEvent(mouseEventSource: dragSrc, mouseType: .leftMouseDragged, mouseCursorPosition: pt, mouseButton: .left) {
                drag.post(tap: .cghidEventTap)
            }
            usleep(18_000)
        }
        for _ in 0..<4 {
            if let drag = CGEvent(mouseEventSource: dragSrc, mouseType: .leftMouseDragged, mouseCursorPosition: targetDropPointCG, mouseButton: .left) {
                drag.post(tap: .cghidEventTap)
            }
            usleep(45_000)
        }
        if let up = CGEvent(mouseEventSource: dragSrc, mouseType: .leftMouseUp, mouseCursorPosition: targetDropPointCG, mouseButton: .left) {
            up.setIntegerValueField(.mouseEventClickState, value: 1)
            up.post(tap: .cghidEventTap)
        }
        pumpMainLoop(0.45)

        // Close our temporary Finder window
        let closeScript = """
        tell application "Finder"
            try
                close (every Finder window whose name is "modiv-n394-drag-dir")
            end try
        end tell
        """
        _ = runAppleScript(closeScript)

        return String(
            format: "Real CGEvent Finder drag (%@) from (%.0f,%.0f) -> (%.0f,%.0f), shelfItems=%d",
            axPoint != nil ? "AX" : "iconViewFallback",
            startCG.x, startCG.y, targetDropPointCG.x, targetDropPointCG.y, controller.items.count
        )
    }

    private static func findFinderFileAXCenter(fileName: String) -> CGPoint? {
        guard let finderApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else {
            return nil
        }
        let appElem = AXUIElementCreateApplication(finderApp.processIdentifier)
        var focusedWin: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElem, kAXFocusedWindowAttribute as CFString, &focusedWin) == .success,
              let winRef = focusedWin else {
            return nil
        }
        let root = winRef as! AXUIElement
        var queue: [AXUIElement] = [root]
        var visited = 0
        while !queue.isEmpty && visited < 400 {
            let elem = queue.removeFirst()
            visited += 1
            var titleRef: CFTypeRef?
            let title = (AXUIElementCopyAttributeValue(elem, kAXTitleAttribute as CFString, &titleRef) == .success) ? (titleRef as? String) : nil
            var descRef: CFTypeRef?
            let desc = (AXUIElementCopyAttributeValue(elem, kAXDescriptionAttribute as CFString, &descRef) == .success) ? (descRef as? String) : nil
            if title == fileName || desc == fileName {
                var posRef: CFTypeRef?
                var sizeRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(elem, kAXPositionAttribute as CFString, &posRef) == .success,
                   AXUIElementCopyAttributeValue(elem, kAXSizeAttribute as CFString, &sizeRef) == .success,
                   let posVal = posRef, let sizeVal = sizeRef {
                    var pt = CGPoint.zero
                    var sz = CGSize.zero
                    if AXValueGetValue(posVal as! AXValue, .cgPoint, &pt),
                       AXValueGetValue(sizeVal as! AXValue, .cgSize, &sz),
                       sz.width > 4, sz.height > 4 {
                        return CGPoint(x: pt.x + sz.width / 2, y: pt.y + sz.height / 2)
                    }
                }
            }
            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(elem, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                queue.append(contentsOf: children)
            }
        }
        return nil
    }

    private static func runAppleScript(_ source: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", source]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    private static func isProcessRunning(name: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        proc.arguments = ["-x", name]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func terminateProcesses(named name: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        proc.arguments = ["-x", name]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try? proc.run()
        proc.waitUntilExit()
    }

    private static func currentSystemDarkMode() -> Bool {
        let out = runAppleScript("tell application \"System Events\" to tell appearance preferences to return dark mode")
        return out?.lowercased() == "true"
    }

    private static func pumpMainLoop(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { break }
            let slice = min(0.015, remaining)
            if let event = NSApp.nextEvent(
                matching: .any,
                until: Date().addingTimeInterval(slice),
                inMode: .default,
                dequeue: true
            ) {
                NSApp.sendEvent(event)
                NSApp.updateWindows()
            } else {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005))
            }
        }
    }

    private static func postMouseMove(to point: CGPoint) {
        let src = CGEventSource(stateID: .hidSystemState)
        guard let ev = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) else { return }
        ev.post(tap: .cghidEventTap)
    }

    private static func postMouseClick(at point: CGPoint) {
        let src = CGEventSource(stateID: .hidSystemState)
        if let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) {
            move.post(tap: .cghidEventTap)
        }
        pumpMainLoop(0.03)
        if let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left) {
            down.setIntegerValueField(.mouseEventClickState, value: 1)
            down.post(tap: .cghidEventTap)
        }
        pumpMainLoop(0.05)
        if let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) {
            up.setIntegerValueField(.mouseEventClickState, value: 1)
            up.post(tap: .cghidEventTap)
        }
        pumpMainLoop(0.05)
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
