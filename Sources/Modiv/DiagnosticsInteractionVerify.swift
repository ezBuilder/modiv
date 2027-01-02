import AppKit
import CoreGraphics
import Foundation
import ModivBrokers
import ModivCore
import os
import SwiftUI

/// 실조작 검증 하네스 (`--interaction-verify <outputDir>`).
/// 실제 온스크린 ModivFloatingPanel을 띄우고 CGEvent 합성 마우스 드래그·리사이즈·키보드 이벤트를
/// 전송한 뒤, 창 frame 실측 변화량과 CGWindowListCreateImage 캡처의 픽셀 무결성을 검증한다.
@MainActor
enum DiagnosticsInteractionVerify {
    struct PixelAudit: Codable {
        let width: Int
        let height: Int
        let opaqueCoverage: Double
        let cornerMaxAlpha: Double
        let headerLumaStdDev: Double
        let passed: Bool
    }

    struct DragCheck: Codable {
        let surface: String
        let beforeFrame: [Double]
        let afterFrame: [Double]
        let expectedDelta: [Double]
        let actualDelta: [Double]
        let passed: Bool
    }

    struct ResizeCheck: Codable {
        let surface: String
        let beforeSize: [Double]
        let afterSize: [Double]
        let deltaSize: [Double]
        let passed: Bool
    }

    struct DisplaySummary: Codable {
        let id: String
        let width: Double
        let height: Double
        let backingScaleFactor: Double
    }

    struct VerifyReport: Codable {
        let timestamp: String
        let axTrusted: Bool
        let screenCaptureTrusted: Bool
        let displays: [DisplaySummary]
        let physical1xMonitorAttached: Bool
        let dragChecks: [DragCheck]
        let resizeChecks: [ResizeCheck]
        let ringPositionRestored: Bool
        let paneFrameRestored: Bool
        let ringDismissedByEsc: Bool
        let paneDismissedByEsc: Bool
        let deckSpreadBySpace: Bool
        let deckDismissedByEsc: Bool
        let notchIceBarCanBecomeKey: Bool
        let notchDismissedByEsc: Bool
        let pixelAudits: [String: PixelAudit]
        let allPassed: Bool
    }

    static func run(outputDir: String) throws {
        let fm = FileManager.default
        let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()

        let tempVault = fm.temporaryDirectory.appendingPathComponent("modiv-interaction-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempVault, withIntermediateDirectories: true)
        defer {
            OverlayPanelManager.shared.hideAll()
            ActionRingController.shared.dismiss()
            MenuBarHubPanelController.shared.dismiss()
            NotchOverlayController.shared.hide()
            try? fm.removeItem(at: tempVault)
        }

        let host = try PluginHost(vaultRootURL: tempVault)
        ActionRingController.shared.configure(host: host)
        MenuBarHubPanelController.shared.configure(host: host)

        let activeScreen = NSScreen.modivActiveScreen() ?? NSScreen.main ?? NSScreen.screens.first
        let screenID = activeScreen?.modivScreenID ?? "display-main"
        let vis = activeScreen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        // Clean any persisted frames for this screen before running deterministic checks
        let clearStore = {
            FloatingPanelFrameStore.shared.clear(surface: .actionRing, screenID: screenID)
            FloatingPanelFrameStore.shared.clear(surface: .menuBarPane, screenID: screenID)
            FloatingPanelFrameStore.shared.clear(surface: .menuBarDeck, screenID: screenID)
        }
        clearStore()
        defer { clearStore() }

        let displays = NSScreen.screens.map {
            DisplaySummary(
                id: $0.modivScreenID,
                width: Double($0.frame.width),
                height: Double($0.frame.height),
                backingScaleFactor: Double($0.backingScaleFactor)
            )
        }
        let has1x = displays.contains { $0.backingScaleFactor <= 1.05 }

        var dragChecks: [DragCheck] = []
        var resizeChecks: [ResizeCheck] = []
        var pixelAudits: [String: PixelAudit] = [:]

        // -----------------------------------------------------------------
        // 1. Action Ring: Open -> Drag Center Hub -> Verify Delta -> Esc -> Reopen Restore
        // -----------------------------------------------------------------
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let ringAnchor = CGPoint(x: vis.midX - 100, y: vis.midY)
        ActionRingController.shared.show(urls: [], at: ringAnchor, viaOptionDrag: false)
        pump(0.40)

        let ringBefore = OverlayPanelManager.shared.currentFrame(for: .actionRing) ?? .zero
        if let wid = OverlayPanelManager.shared.windowNumber(for: .actionRing),
           let img = captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-ring-dark-before.png")) {
            pixelAudits["ring_dark_before"] = auditPixels(img, checkHeader: false)
        }

        let ringDragDX: CGFloat = 140
        let ringDragDYQuartz: CGFloat = 80 // downward on screen => AppKit origin.y decreases by 80
        let ringStart = appKitToQuartz(CGPoint(x: ringBefore.midX, y: ringBefore.midY))
        let ringEnd = CGPoint(x: ringStart.x + ringDragDX, y: ringStart.y + ringDragDYQuartz)
        postDrag(from: ringStart, to: ringEnd, steps: 14)
        pump(0.40)

        let ringAfter = OverlayPanelManager.shared.currentFrame(for: .actionRing) ?? .zero
        if let wid = OverlayPanelManager.shared.windowNumber(for: .actionRing),
           let img = captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-ring-dark-after.png")) {
            pixelAudits["ring_dark_after"] = auditPixels(img, checkHeader: false)
        }

        let ringActualDX = ringAfter.origin.x - ringBefore.origin.x
        let ringActualDY = ringBefore.origin.y - ringAfter.origin.y // positive = moved down
        let ringDragOK = abs(ringActualDX - ringDragDX) <= 8 && abs(ringActualDY - ringDragDYQuartz) <= 8
        dragChecks.append(DragCheck(
            surface: "action_ring",
            beforeFrame: rectArray(ringBefore),
            afterFrame: rectArray(ringAfter),
            expectedDelta: [Double(ringDragDX), Double(ringDragDYQuartz)],
            actualDelta: [Double(ringActualDX), Double(ringActualDY)],
            passed: ringDragOK
        ))

        // Esc closes Action Ring
        postKey(keyCode: 53, flags: [])
        pump(0.30)
        let ringDismissedByEsc = !ActionRingController.shared.isVisible

        // Reopen at a different pointer location -> must restore saved position
        ActionRingController.shared.show(urls: [], at: CGPoint(x: vis.minX + 120, y: vis.minY + 120), viaOptionDrag: false)
        pump(0.30)
        let ringRestored = OverlayPanelManager.shared.currentFrame(for: .actionRing) ?? .zero
        let ringPositionRestored = abs(ringRestored.origin.x - ringAfter.origin.x) <= 2
            && abs(ringRestored.origin.y - ringAfter.origin.y) <= 2
        // Also capture Light appearance of Ring
        if let panel = OverlayPanelManager.shared.panel(for: .actionRing) {
            panel.appearance = NSAppearance(named: .aqua)
            pump(0.25)
            if let wid = OverlayPanelManager.shared.windowNumber(for: .actionRing),
               let img = captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-ring-light.png")) {
                pixelAudits["ring_light"] = auditPixels(img, checkHeader: false)
            }
        }
        ActionRingController.shared.dismiss()
        pump(0.20)

        // -----------------------------------------------------------------
        // 2. Pane: Open -> Drag Header -> Resize -> Light/Dark Audit -> Esc -> Reopen Restore
        // -----------------------------------------------------------------
        NSApp.appearance = NSAppearance(named: .darkAqua)
        MenuBarHubPanelController.shared.show(style: .pane)
        pump(0.45)

        let paneBefore = OverlayPanelManager.shared.currentFrame(for: .menuBarHub) ?? .zero
        if let wid = OverlayPanelManager.shared.windowNumber(for: .menuBarHub),
           let img = captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-pane-dark-before.png")) {
            pixelAudits["pane_dark_before"] = auditPixels(img, checkHeader: true)
        }

        let paneDragDX: CGFloat = 150
        let paneDragDYQuartz: CGFloat = 90
        // Drag on empty area of Pane header bar (between title and segmented control)
        let paneHeaderStart = appKitToQuartz(CGPoint(x: paneBefore.minX + 180, y: paneBefore.maxY - 26))
        let paneHeaderEnd = CGPoint(x: paneHeaderStart.x + paneDragDX, y: paneHeaderStart.y + paneDragDYQuartz)
        postDrag(from: paneHeaderStart, to: paneHeaderEnd, steps: 14)
        pump(0.40)

        let paneAfterDrag = OverlayPanelManager.shared.currentFrame(for: .menuBarHub) ?? .zero
        let paneActualDX = paneAfterDrag.origin.x - paneBefore.origin.x
        let paneActualDY = paneBefore.origin.y - paneAfterDrag.origin.y
        let paneDragOK = abs(paneActualDX - paneDragDX) <= 8 && abs(paneActualDY - paneDragDYQuartz) <= 8
        dragChecks.append(DragCheck(
            surface: "menubar_pane",
            beforeFrame: rectArray(paneBefore),
            afterFrame: rectArray(paneAfterDrag),
            expectedDelta: [Double(paneDragDX), Double(paneDragDYQuartz)],
            actualDelta: [Double(paneActualDX), Double(paneActualDY)],
            passed: paneDragOK
        ))

        // Resize from bottom-right corner
        let resizeStart = appKitToQuartz(CGPoint(x: paneAfterDrag.maxX - 2, y: paneAfterDrag.minY + 2))
        let resizeEnd = CGPoint(x: resizeStart.x + 120, y: resizeStart.y + 80)
        postDrag(from: resizeStart, to: resizeEnd, steps: 14)
        pump(0.45)

        let paneAfterResize = OverlayPanelManager.shared.currentFrame(for: .menuBarHub) ?? .zero
        let paneDW = paneAfterResize.width - paneAfterDrag.width
        let paneDH = paneAfterResize.height - paneAfterDrag.height
        let paneResizeOK = paneDW >= 60 && paneDH >= 40
        resizeChecks.append(ResizeCheck(
            surface: "menubar_pane",
            beforeSize: [Double(paneAfterDrag.width), Double(paneAfterDrag.height)],
            afterSize: [Double(paneAfterResize.width), Double(paneAfterResize.height)],
            deltaSize: [Double(paneDW), Double(paneDH)],
            passed: paneResizeOK
        ))
        if let wid = OverlayPanelManager.shared.windowNumber(for: .menuBarHub),
           let img = captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-pane-dark-after-resize.png")) {
            pixelAudits["pane_dark_after_resize"] = auditPixels(img, checkHeader: true)
        }

        // Light mode capture of Pane
        if let panel = OverlayPanelManager.shared.panel(for: .menuBarHub) {
            panel.appearance = NSAppearance(named: .aqua)
            pump(0.30)
            if let wid = OverlayPanelManager.shared.windowNumber(for: .menuBarHub),
               let img = captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-pane-light.png")) {
                pixelAudits["pane_light"] = auditPixels(img, checkHeader: true)
            }
        }

        // Esc closes Pane
        postKey(keyCode: 53, flags: [])
        pump(0.30)
        let paneDismissedByEsc = !MenuBarHubPanelController.shared.isVisible

        // Reopen Pane -> verify position & resized frame remembered
        NSApp.appearance = NSAppearance(named: .darkAqua)
        MenuBarHubPanelController.shared.show(style: .pane)
        pump(0.30)
        let paneRestored = OverlayPanelManager.shared.currentFrame(for: .menuBarHub) ?? .zero
        let paneFrameRestored = abs(paneRestored.origin.x - paneAfterResize.origin.x) <= 2
            && abs(paneRestored.origin.y - paneAfterResize.origin.y) <= 2
            && abs(paneRestored.width - paneAfterResize.width) <= 2
            && abs(paneRestored.height - paneAfterResize.height) <= 2
        MenuBarHubPanelController.shared.dismiss()
        pump(0.20)

        // -----------------------------------------------------------------
        // 3. Deck: Open -> Drag -> Light/Dark Audit -> Space Spread -> Esc Close
        // -----------------------------------------------------------------
        NSApp.appearance = NSAppearance(named: .darkAqua)
        MenuBarHubPanelController.shared.show(style: .deck)
        pump(0.45)

        let deckBefore = OverlayPanelManager.shared.currentFrame(for: .menuBarHub) ?? .zero
        if let wid = OverlayPanelManager.shared.windowNumber(for: .menuBarHub),
           let img = captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-deck-dark.png")) {
            pixelAudits["deck_dark"] = auditPixels(img, checkHeader: true)
        }

        let deckDragDX: CGFloat = -130
        let deckDragDYQuartz: CGFloat = 70
        let deckHeaderStart = appKitToQuartz(CGPoint(x: deckBefore.minX + 180, y: deckBefore.maxY - 26))
        let deckHeaderEnd = CGPoint(x: deckHeaderStart.x + deckDragDX, y: deckHeaderStart.y + deckDragDYQuartz)
        postDrag(from: deckHeaderStart, to: deckHeaderEnd, steps: 14)
        pump(0.40)

        let deckAfterDrag = OverlayPanelManager.shared.currentFrame(for: .menuBarHub) ?? .zero
        let deckActualDX = deckAfterDrag.origin.x - deckBefore.origin.x
        let deckActualDY = deckBefore.origin.y - deckAfterDrag.origin.y
        let deckDragOK = abs(deckActualDX - deckDragDX) <= 8 && abs(deckActualDY - deckDragDYQuartz) <= 8
        dragChecks.append(DragCheck(
            surface: "menubar_deck",
            beforeFrame: rectArray(deckBefore),
            afterFrame: rectArray(deckAfterDrag),
            expectedDelta: [Double(deckDragDX), Double(deckDragDYQuartz)],
            actualDelta: [Double(deckActualDX), Double(deckActualDY)],
            passed: deckDragOK
        ))

        if let panel = OverlayPanelManager.shared.panel(for: .menuBarHub) {
            panel.appearance = NSAppearance(named: .aqua)
            pump(0.25)
            if let wid = OverlayPanelManager.shared.windowNumber(for: .menuBarHub),
               let img = captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-deck-light.png")) {
                pixelAudits["deck_light"] = auditPixels(img, checkHeader: true)
            }
        }

        // Space toggles Deck spread
        postKey(keyCode: 49, flags: [])
        pump(0.25)
        let deckSpreadBySpace = MenuBarHubPanelController.shared.isSpreadActive

        // Esc once -> unspread, Esc twice -> close
        postKey(keyCode: 53, flags: [])
        pump(0.20)
        postKey(keyCode: 53, flags: [])
        pump(0.30)
        let deckDismissedByEsc = !MenuBarHubPanelController.shared.isVisible

        // -----------------------------------------------------------------
        // 4. Notch Box Expanded (.iceBar) -> CanBecomeKey + Capture + Esc Close
        // -----------------------------------------------------------------
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NotchOverlayController.shared.showExpanded(lang: .ko, mode: .iceBar)
        pump(0.45)
        let notchCanKey = OverlayPanelManager.shared.panel(for: .notchHub)?.canBecomeKey == true
        if let wid = OverlayPanelManager.shared.windowNumber(for: .notchHub),
           let img = captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-notch-icebar-dark.png")) {
            pixelAudits["notch_icebar_dark"] = auditPixels(img, checkHeader: true)
        }
        postKey(keyCode: 53, flags: [])
        pump(0.30)
        let notchDismissedByEsc = !NotchOverlayController.shared.isOpen

        let allAuditsPass = !pixelAudits.isEmpty && pixelAudits.values.allSatisfy(\.passed)
        let allPassed = dragChecks.allSatisfy(\.passed)
            && resizeChecks.allSatisfy(\.passed)
            && ringPositionRestored
            && paneFrameRestored
            && ringDismissedByEsc
            && paneDismissedByEsc
            && deckSpreadBySpace
            && deckDismissedByEsc
            && notchCanKey
            && notchDismissedByEsc
            && allAuditsPass

        let report = VerifyReport(
            timestamp: ISO8601DateFormatter().string(from: Date()),
            axTrusted: AXIsProcessTrusted(),
            screenCaptureTrusted: CGPreflightScreenCaptureAccess(),
            displays: displays,
            physical1xMonitorAttached: has1x,
            dragChecks: dragChecks,
            resizeChecks: resizeChecks,
            ringPositionRestored: ringPositionRestored,
            paneFrameRestored: paneFrameRestored,
            ringDismissedByEsc: ringDismissedByEsc,
            paneDismissedByEsc: paneDismissedByEsc,
            deckSpreadBySpace: deckSpreadBySpace,
            deckDismissedByEsc: deckDismissedByEsc,
            notchIceBarCanBecomeKey: notchCanKey,
            notchDismissedByEsc: notchDismissedByEsc,
            pixelAudits: pixelAudits,
            allPassed: allPassed
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let jsonData = try encoder.encode(report)
        let jsonURL = dirURL.appendingPathComponent("interaction-verify.json")
        try jsonData.write(to: jsonURL, options: .atomic)
        print(String(decoding: jsonData, as: UTF8.self))

        if !allPassed {
            fputs("Modiv interaction-verify FAILED. See \(jsonURL.path)\n", stderr)
            exit(1)
        }
    }

    // MARK: - Helpers

    private static func pump(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let event = NSApp.nextEvent(
                matching: .any,
                until: min(deadline, Date().addingTimeInterval(0.012)),
                inMode: .default,
                dequeue: true
            ) {
                NSApp.sendEvent(event)
                NSApp.updateWindows()
            }
        }
    }

    private static func rectArray(_ r: CGRect) -> [Double] {
        [Double(r.origin.x), Double(r.origin.y), Double(r.size.width), Double(r.size.height)]
    }

    /// Converts AppKit global screen coordinates (origin bottom-left of primary screen) to Quartz CGEvent coordinates (origin top-left).
    private static func appKitToQuartz(_ pt: CGPoint) -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 1080
        return CGPoint(x: pt.x, y: primaryHeight - pt.y)
    }

    private static func postKey(keyCode: CGKeyCode, flags: CGEventFlags) {
        let done = OSAllocatedUnfairLock(initialState: false)
        DispatchQueue.global(qos: .userInteractive).async {
            let src = CGEventSource(stateID: .hidSystemState)
            let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true)
            down?.flags = flags
            let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false)
            up?.flags = flags
            down?.post(tap: .cghidEventTap)
            usleep(30_000)
            up?.post(tap: .cghidEventTap)
            usleep(30_000)
            done.withLock { $0 = true }
        }
        let deadline = Date().addingTimeInterval(2.0)
        while !done.withLock({ $0 }) && Date() < deadline {
            pump(0.02)
        }
    }

    private static func postDrag(from: CGPoint, to: CGPoint, steps: Int) {
        let done = OSAllocatedUnfairLock(initialState: false)
        DispatchQueue.global(qos: .userInteractive).async {
            let src = CGEventSource(stateID: .hidSystemState)
            let move0 = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: from, mouseButton: .left)
            move0?.post(tap: .cghidEventTap)
            usleep(50_000)

            let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: from, mouseButton: .left)
            down?.post(tap: .cghidEventTap)
            usleep(70_000)

            for i in 1...max(1, steps) {
                let t = CGFloat(i) / CGFloat(max(1, steps))
                let p = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
                let drag = CGEvent(mouseEventSource: src, mouseType: .leftMouseDragged, mouseCursorPosition: p, mouseButton: .left)
                drag?.post(tap: .cghidEventTap)
                usleep(18_000)
            }

            let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: to, mouseButton: .left)
            up?.post(tap: .cghidEventTap)
            usleep(50_000)
            done.withLock { $0 = true }
        }
        let deadline = Date().addingTimeInterval(4.0)
        while !done.withLock({ $0 }) && Date() < deadline {
            pump(0.02)
        }
    }

    private static func captureWindowImage(windowID: CGWindowID, to url: URL) -> CGImage? {
        guard let img = CGWindowListCreateImage(
            .null,
            .optionIncludingWindow,
            windowID,
            [.boundsIgnoreFraming, .bestResolution]
        ) else {
            return nil
        }
        let rep = NSBitmapImageRep(cgImage: img)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url, options: .atomic)
        }
        return img
    }

    private static func auditPixels(_ image: CGImage, checkHeader: Bool) -> PixelAudit {
        let w = image.width
        let h = image.height
        guard w > 16, h > 16 else {
            return PixelAudit(width: w, height: h, opaqueCoverage: 0, cornerMaxAlpha: 1, headerLumaStdDev: 0, passed: false)
        }
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return PixelAudit(width: w, height: h, opaqueCoverage: 0, cornerMaxAlpha: 1, headerLumaStdDev: 0, passed: false)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        var opaqueCount = 0
        let total = w * h
        for i in stride(from: 0, to: total * 4, by: 4) {
            if rgba[i + 3] > 20 { opaqueCount += 1 }
        }
        let coverage = Double(opaqueCount) / Double(total)

        // Check extreme 4 corners are transparent (verifies rounded borderless corners are NOT sliced off by overflow!)
        let corners = [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)]
        var maxCornerAlpha: Double = 0
        for (cx, cy) in corners {
            let idx = (cy * w + cx) * 4
            let a = Double(rgba[idx + 3]) / 255.0
            maxCornerAlpha = max(maxCornerAlpha, a)
        }

        // Measure luminance variance in top header band (y in 4%...14%) to confirm header content is rendered and not blank/clipped
        var headerStdDev: Double = 0
        if checkHeader {
            let yStart = max(0, Int(Double(h) * 0.04))
            let yEnd = min(h, Int(Double(h) * 0.14))
            var sum: Double = 0
            var sumSq: Double = 0
            var n: Double = 0
            for y in yStart..<yEnd {
                for x in stride(from: 0, to: w, by: 2) {
                    let idx = (y * w + x) * 4
                    let luma = (0.299 * Double(rgba[idx]) + 0.587 * Double(rgba[idx + 1]) + 0.114 * Double(rgba[idx + 2])) / 255.0
                    sum += luma
                    sumSq += luma * luma
                    n += 1
                }
            }
            if n > 0 {
                let mean = sum / n
                headerStdDev = sqrt(max(0, sumSq / n - mean * mean))
            }
        } else {
            headerStdDev = 0.1
        }

        let passed = coverage >= 0.45 && maxCornerAlpha <= 0.25 && (!checkHeader || headerStdDev >= 0.015)
        return PixelAudit(
            width: w,
            height: h,
            opaqueCoverage: (coverage * 1000).rounded() / 1000,
            cornerMaxAlpha: (maxCornerAlpha * 1000).rounded() / 1000,
            headerLumaStdDev: (headerStdDev * 10000).rounded() / 10000,
            passed: passed
        )
    }
}
