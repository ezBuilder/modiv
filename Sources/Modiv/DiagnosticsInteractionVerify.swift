import AppKit
import CoreGraphics
import Foundation
import ModivBrokers
import ModivCore
import os
import SwiftUI

/// 실조작 전수 검증 하네스 (`--interaction-verify <outputDir>`).
/// 1) 전역 단축키 9종 (`⌃⌥R/P/L/Space/N/S/M/O/H`) 실제 CGEvent 키 입력 검증 + 캡처
/// 2) Action Ring 전 19개 아이템 실제 CGEvent 클릭 E2E 실행 + 출력 파일/상태 검증
/// 3) Ring·Pane·Deck 드래그/리사이즈/위치기억/키보드/Esc 실조작 검증
/// 4) CommandPalette·StatusBar Popover·Notch Box 픽셀 감사 및 키/닫힘 검증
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

    struct HotKeyCheck: Codable {
        let name: String
        let shortcut: String
        let opened: Bool
        let closedOrToggled: Bool
        let captureFile: String?
        let passed: Bool
    }

    struct RingToolE2ECheck: Codable {
        let tool: String
        let origin: String
        let contextKind: String
        let clickedPointQuartz: [Double]
        let succeeded: Bool
        let outputFiles: [String]
        let outputBytes: [Int64]
        let undoVerified: Bool?
        let captureBefore: String?
        let captureAfter: String?
        let detail: String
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
        let registeredCarbonHotKeyCount: Int
        let displays: [DisplaySummary]
        let physical1xMonitorAttached: Bool
        let cursorBefore: [Double]
        let cursorAfter: [Double]
        let cursorDelta: [Double]
        let cursorUnchanged: Bool
        let hotkeyChecks: [HotKeyCheck]
        let ringToolChecks: [RingToolE2ECheck]
        let dragChecks: [DragCheck]
        let resizeChecks: [ResizeCheck]
        let ringPositionRestored: Bool
        let paneFrameRestored: Bool
        let ringDismissedByEsc: Bool
        let paneDismissedByEsc: Bool
        let deckSpreadBySpace: Bool
        let deckSuitCycledByArrow: Bool
        let deckDismissedByEsc: Bool
        let paletteOpenedAndDismissed: Bool
        let statusBarPopoverOpenedAndDismissed: Bool
        let notchIceBarCanBecomeKey: Bool
        let notchDismissedByEsc: Bool
        let pixelAudits: [String: PixelAudit]
        let allPassed: Bool
    }

    static func run(outputDir: String, dragOnly: Bool = false) throws {
        let cursorBefore = NSEvent.mouseLocation
        let fm = FileManager.default
        let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()

        let tempVault = fm.temporaryDirectory.appendingPathComponent("modiv-interaction-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempVault, withIntermediateDirectories: true)

        let host = try PluginHost(vaultRootURL: tempVault)
        let appState = ModivAppState()
        let paletteController = CommandPaletteController()
        let popoverController = MenuBarPopoverController()
        let dummyTarget = NSObject()
        let statusItem = ModivStatusItem(target: dummyTarget, action: #selector(NSObject.description))

        ActionRingController.shared.suppressFinderRevealForTesting = true

        QuickSurfaceRouter.shared.configure(
            host: host,
            appState: appState,
            onOpenMainHub: { _ in },
            onTogglePalette: { _ in
                paletteController.toggle(
                    host: host,
                    appState: appState,
                    onCopyPlain: { _ in }
                )
            },
            onToggleStatusBarPopover: {
                guard let button = statusItem.item.button else { return }
                popoverController.toggle(
                    at: button,
                    host: host,
                    appState: appState,
                    onCopyPlain: { _ in },
                    onOpenHub: {},
                    onOpenPalette: {},
                    onOpenSettings: {},
                    onQuit: {}
                )
            }
        )

        var previousNotchAutoHide = true
        NotchShelfBroker.shared.updateSettings {
            previousNotchAutoHide = $0.notchAutoHideOnFullscreen
            $0.notchAutoHideOnFullscreen = false
        }

        defer {
            NotchShelfBroker.shared.updateSettings { $0.notchAutoHideOnFullscreen = previousNotchAutoHide }
            ActionRingController.shared.suppressFinderRevealForTesting = false
            paletteController.close()
            popoverController.close()
            QuickSurfaceRouter.shared.teardown()
            OverlayPanelManager.shared.hideAll()
            NotchOverlayController.shared.hide()
            try? fm.removeItem(at: tempVault)
        }

        let primaryScreen = NSScreen.screens.first ?? NSScreen.main
        // Non-cursor-stealing: do NOT move the user's hardware cursor.
        let activeScreen = primaryScreen ?? NSScreen.modivActiveScreen()
        let vis = activeScreen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        let clearStore = {
            let screenIDs = Set(NSScreen.screens.map { $0.modivScreenID } + ["display-main"])
            for sid in screenIDs {
                FloatingPanelFrameStore.shared.clear(surface: .actionRing, screenID: sid)
                FloatingPanelFrameStore.shared.clear(surface: .menuBarPane, screenID: sid)
                FloatingPanelFrameStore.shared.clear(surface: .menuBarDeck, screenID: sid)
            }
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

        var hotkeyChecks: [HotKeyCheck] = []
        var ringToolChecks: [RingToolE2ECheck] = []
        var dragChecks: [DragCheck] = []
        var resizeChecks: [ResizeCheck] = []
        var pixelAudits: [String: PixelAudit] = [:]

        NSApp.appearance = NSAppearance(named: .darkAqua)
        DiagnosticsInteractionFixtures.pump(0.30)

        // =================================================================
        // PART 1: Global Hotkeys (9 shortcuts via in-process dispatch; skipped in dragOnly mode)
        // =================================================================
        let ctrlOpt: CGEventFlags = [.maskControl, .maskAlternate]
        if !dragOnly {

        // 1.1 ⌃⌥R -> Action Ring open & toggle close
        do {
            DiagnosticsInteractionFixtures.postKey(keyCode: 15, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.40)
            let opened = ActionRingController.shared.isVisible
            var capName: String? = nil
            if opened, let wid = OverlayPanelManager.shared.windowNumber(for: .actionRing) {
                capName = "hotkey-ring.png"
                _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent(capName!))
            }
            DiagnosticsInteractionFixtures.postKey(keyCode: 15, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.35)
            let closed = !ActionRingController.shared.isVisible
            if !closed { ActionRingController.shared.dismiss() }
            hotkeyChecks.append(HotKeyCheck(name: "open_ring", shortcut: "⌃⌥R", opened: opened, closedOrToggled: closed, captureFile: capName, passed: opened && closed))
        }

        // 1.2 ⌃⌥P -> Pane open & toggle close
        do {
            DiagnosticsInteractionFixtures.postKey(keyCode: 35, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.45)
            let opened = MenuBarHubPanelController.shared.isVisible && MenuBarHubPanelController.shared.currentStyle == .pane
            var capName: String? = nil
            if opened, let wid = OverlayPanelManager.shared.windowNumber(for: .menuBarHub) {
                capName = "hotkey-pane.png"
                _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent(capName!))
            }
            DiagnosticsInteractionFixtures.postKey(keyCode: 35, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.35)
            let closed = !MenuBarHubPanelController.shared.isVisible
            if !closed { MenuBarHubPanelController.shared.dismiss() }
            hotkeyChecks.append(HotKeyCheck(name: "open_pane", shortcut: "⌃⌥P", opened: opened, closedOrToggled: closed, captureFile: capName, passed: opened && closed))
        }

        // 1.3 ⌃⌥L -> Deck open & toggle close
        do {
            DiagnosticsInteractionFixtures.postKey(keyCode: 37, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.45)
            let opened = MenuBarHubPanelController.shared.isVisible && MenuBarHubPanelController.shared.currentStyle == .deck
            var capName: String? = nil
            if opened, let wid = OverlayPanelManager.shared.windowNumber(for: .menuBarHub) {
                capName = "hotkey-deck.png"
                _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent(capName!))
            }
            DiagnosticsInteractionFixtures.postKey(keyCode: 37, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.35)
            let closed = !MenuBarHubPanelController.shared.isVisible
            if !closed { MenuBarHubPanelController.shared.dismiss() }
            hotkeyChecks.append(HotKeyCheck(name: "open_deck", shortcut: "⌃⌥L", opened: opened, closedOrToggled: closed, captureFile: capName, passed: opened && closed))
        }

        // 1.4 ⌃⌥Space -> Command Palette open & toggle close
        do {
            DiagnosticsInteractionFixtures.postKey(keyCode: 49, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.45)
            let opened = paletteController.isShown
            var capName: String? = nil
            if opened, let wid = paletteController.windowNumber {
                capName = "hotkey-palette.png"
                if let img = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent(capName!)) {
                    pixelAudits["palette_dark"] = auditPixels(img, checkHeader: true)
                }
            }
            DiagnosticsInteractionFixtures.postKey(keyCode: 49, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.35)
            let closed = !paletteController.isShown
            if !closed { paletteController.close() }
            hotkeyChecks.append(HotKeyCheck(name: "open_palette", shortcut: "⌃⌥Space", opened: opened, closedOrToggled: closed, captureFile: capName, passed: opened && closed))
        }

        // 1.5 ⌃⌥N -> Notch Box toggle open & close
        do {
            DiagnosticsInteractionFixtures.postKey(keyCode: 45, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.45)
            let opened = NotchOverlayController.shared.isOpen
            var capName: String? = nil
            if opened, let wid = OverlayPanelManager.shared.windowNumber(for: .notchHub) {
                capName = "hotkey-notch.png"
                _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent(capName!))
            }
            DiagnosticsInteractionFixtures.postKey(keyCode: 45, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.35)
            let closed = !NotchOverlayController.shared.isOpen
            if !closed { NotchOverlayController.shared.hide() }
            hotkeyChecks.append(HotKeyCheck(name: "notch_toggle", shortcut: "⌃⌥N", opened: opened, closedOrToggled: closed, captureFile: capName, passed: opened && closed))
        }

        // 1.6 ⌃⌥S -> Notch Shelf open & toggle close
        do {
            DiagnosticsInteractionFixtures.postKey(keyCode: 1, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.45)
            let opened = NotchOverlayController.shared.isOpen && NotchOverlayController.shared.activeMode == .shelf
            var capName: String? = nil
            if opened, let wid = OverlayPanelManager.shared.windowNumber(for: .notchHub) {
                capName = "hotkey-notch-shelf.png"
                _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent(capName!))
            }
            DiagnosticsInteractionFixtures.postKey(keyCode: 1, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.35)
            let closed = !NotchOverlayController.shared.isOpen
            if !closed { NotchOverlayController.shared.hide() }
            hotkeyChecks.append(HotKeyCheck(name: "notch_shelf", shortcut: "⌃⌥S", opened: opened, closedOrToggled: closed, captureFile: capName, passed: opened && closed))
        }

        // 1.7 ⌃⌥M -> Notch Media open & toggle close
        do {
            DiagnosticsInteractionFixtures.postKey(keyCode: 46, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.45)
            let opened = NotchOverlayController.shared.isOpen && NotchOverlayController.shared.activeMode == .media
            var capName: String? = nil
            if opened, let wid = OverlayPanelManager.shared.windowNumber(for: .notchHub) {
                capName = "hotkey-notch-media.png"
                _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent(capName!))
            }
            DiagnosticsInteractionFixtures.postKey(keyCode: 46, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.35)
            let closed = !NotchOverlayController.shared.isOpen
            if !closed { NotchOverlayController.shared.hide() }
            hotkeyChecks.append(HotKeyCheck(name: "notch_media", shortcut: "⌃⌥M", opened: opened, closedOrToggled: closed, captureFile: capName, passed: opened && closed))
        }

        // 1.8 ⌃⌥O -> Notch IceBar open & Pane<->Deck switch
        do {
            DiagnosticsInteractionFixtures.postKey(keyCode: 31, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.45)
            let opened = NotchOverlayController.shared.isOpen && NotchOverlayController.shared.activeMode == .iceBar
            let initialStyle = NotchOverlayController.shared.hubState.style
            var capName: String? = nil
            if opened, let wid = OverlayPanelManager.shared.windowNumber(for: .notchHub) {
                capName = "hotkey-notch-icebar.png"
                _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent(capName!))
            }
            DiagnosticsInteractionFixtures.postKey(keyCode: 31, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.35)
            let switched = NotchOverlayController.shared.hubState.style != initialStyle
            NotchOverlayController.shared.hide()
            DiagnosticsInteractionFixtures.pump(0.20)
            hotkeyChecks.append(HotKeyCheck(name: "notch_icebar", shortcut: "⌃⌥O", opened: opened, closedOrToggled: switched, captureFile: capName, passed: opened && switched))
        }

        // 1.9 ⌃⌥H -> Notch Quick Peek HUD
        do {
            DiagnosticsInteractionFixtures.postKey(keyCode: 4, flags: ctrlOpt)
            DiagnosticsInteractionFixtures.pump(0.45)
            let opened = NotchOverlayController.shared.isOpen && NotchOverlayController.shared.hudNotification != nil
            var capName: String? = nil
            if opened, let wid = OverlayPanelManager.shared.windowNumber(for: .notchHub) {
                capName = "hotkey-notch-hud.png"
                _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent(capName!))
            }
            NotchOverlayController.shared.hide()
            DiagnosticsInteractionFixtures.pump(0.20)
            let closed = !NotchOverlayController.shared.isOpen
            hotkeyChecks.append(HotKeyCheck(name: "notch_peek_hud", shortcut: "⌃⌥H", opened: opened, closedOrToggled: closed, captureFile: capName, passed: opened && closed))
        }
        } // end if !dragOnly

        func dismissMainHubWindows() {
            for win in NSApp.windows where !(win is ModivFloatingPanel) && win.isVisible {
                win.orderOut(nil)
            }
        }

        // =================================================================
        // PART 2: Ring / Pane / Deck / Palette / Popover / Notch Surface & Pixel Audit
        // =================================================================
        clearStore()
        MenuBarHubPanelController.shared.dismiss()
        paletteController.close()
        ActionRingController.shared.dismiss()
        DiagnosticsInteractionFixtures.pump(0.25)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let ringAnchor = CGPoint(x: vis.midX - 100, y: vis.midY)
        ActionRingController.shared.show(urls: [], at: ringAnchor, viaOptionDrag: false)
        DiagnosticsInteractionFixtures.pump(0.40)

        let ringBefore = OverlayPanelManager.shared.currentFrame(for: .actionRing) ?? .zero
        if let wid = OverlayPanelManager.shared.windowNumber(for: .actionRing),
           let img = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-ring-dark-before.png")) {
            pixelAudits["ring_dark_before"] = auditPixels(img, checkHeader: false)
        }

        let ringDragDX: CGFloat = 140
        let ringDragDYQuartz: CGFloat = 80
        let ringStart = DiagnosticsInteractionFixtures.appKitToQuartz(CGPoint(x: ringBefore.midX, y: ringBefore.midY))
        let ringEnd = CGPoint(x: ringStart.x + ringDragDX, y: ringStart.y + ringDragDYQuartz)
        DiagnosticsInteractionFixtures.postDrag(from: ringStart, to: ringEnd, steps: 14)
        DiagnosticsInteractionFixtures.pump(0.35)

        let ringAfter = OverlayPanelManager.shared.currentFrame(for: .actionRing) ?? .zero
        if let wid = OverlayPanelManager.shared.windowNumber(for: .actionRing),
           let img = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-ring-dark-after.png")) {
            pixelAudits["ring_dark_after"] = auditPixels(img, checkHeader: false)
        }

        let ringActualDX = ringAfter.origin.x - ringBefore.origin.x
        let ringActualDY = ringBefore.origin.y - ringAfter.origin.y
        let ringDragOK = abs(ringActualDX - ringDragDX) <= 1 && abs(ringActualDY - ringDragDYQuartz) <= 1
        dragChecks.append(DragCheck(
            surface: "action_ring_hub",
            beforeFrame: DiagnosticsInteractionFixtures.rectArray(ringBefore),
            afterFrame: DiagnosticsInteractionFixtures.rectArray(ringAfter),
            expectedDelta: [Double(ringDragDX), Double(ringDragDYQuartz)],
            actualDelta: [Double(ringActualDX), Double(ringActualDY)],
            passed: ringDragOK
        ))

        // Outer glass background drag on Action Ring (between center hub r=42 and item orbit r=106, at 22.5° gap)
        let ringBgBefore = ringAfter
        let ringBgDX: CGFloat = -60
        let ringBgDYQuartz: CGFloat = -40
        let ringBgStart = DiagnosticsInteractionFixtures.appKitToQuartz(CGPoint(x: ringBgBefore.midX + 60, y: ringBgBefore.midY + 25))
        let ringBgEnd = CGPoint(x: ringBgStart.x + ringBgDX, y: ringBgStart.y + ringBgDYQuartz)
        DiagnosticsInteractionFixtures.postDrag(from: ringBgStart, to: ringBgEnd, steps: 12)
        DiagnosticsInteractionFixtures.pump(0.30)
        let ringBgAfter = OverlayPanelManager.shared.currentFrame(for: .actionRing) ?? .zero
        let ringBgActualDX = ringBgAfter.origin.x - ringBgBefore.origin.x
        let ringBgActualDY = ringBgBefore.origin.y - ringBgAfter.origin.y
        let ringBgOK = abs(ringBgActualDX - ringBgDX) <= 1 && abs(ringBgActualDY - ringBgDYQuartz) <= 1
        dragChecks.append(DragCheck(
            surface: "action_ring_background",
            beforeFrame: DiagnosticsInteractionFixtures.rectArray(ringBgBefore),
            afterFrame: DiagnosticsInteractionFixtures.rectArray(ringBgAfter),
            expectedDelta: [Double(ringBgDX), Double(ringBgDYQuartz)],
            actualDelta: [Double(ringBgActualDX), Double(ringBgActualDY)],
            passed: ringBgOK
        ))

        DiagnosticsInteractionFixtures.postKey(keyCode: 53, flags: [])
        DiagnosticsInteractionFixtures.pump(0.30)
        let ringDismissedByEsc = !ActionRingController.shared.isVisible

        ActionRingController.shared.show(urls: [], at: CGPoint(x: vis.minX + 120, y: vis.minY + 120), viaOptionDrag: false)
        DiagnosticsInteractionFixtures.pump(0.30)
        let ringRestored = OverlayPanelManager.shared.currentFrame(for: .actionRing) ?? .zero
        let ringPositionRestored = abs(ringRestored.origin.x - ringBgAfter.origin.x) <= 2
            && abs(ringRestored.origin.y - ringBgAfter.origin.y) <= 2
        if let panel = OverlayPanelManager.shared.panel(for: .actionRing) {
            panel.appearance = NSAppearance(named: .aqua)
            DiagnosticsInteractionFixtures.pump(0.25)
            if let wid = OverlayPanelManager.shared.windowNumber(for: .actionRing),
               let img = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-ring-light.png")) {
                pixelAudits["ring_light"] = auditPixels(img, checkHeader: false)
            }
        }
        ActionRingController.shared.dismiss()
        DiagnosticsInteractionFixtures.pump(0.20)

        // Pane Drag / Resize / Restore / Light&Dark Pixel Audit
        dismissMainHubWindows()
        NSApp.appearance = NSAppearance(named: .darkAqua)
        MenuBarHubPanelController.shared.show(style: .pane)
        DiagnosticsInteractionFixtures.pump(0.40)

        let paneBefore = OverlayPanelManager.shared.currentFrame(for: .menuBarHub) ?? .zero
        if let wid = OverlayPanelManager.shared.windowNumber(for: .menuBarHub),
           let img = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-pane-dark-before.png")) {
            pixelAudits["pane_dark_before"] = auditPixels(img, checkHeader: true)
        }

        let paneDragDX: CGFloat = 150
        let paneDragDYQuartz: CGFloat = 90
        let paneHeaderStart = DiagnosticsInteractionFixtures.appKitToQuartz(CGPoint(x: paneBefore.minX + 180, y: paneBefore.maxY - 26))
        let paneHeaderEnd = CGPoint(x: paneHeaderStart.x + paneDragDX, y: paneHeaderStart.y + paneDragDYQuartz)
        DiagnosticsInteractionFixtures.postDrag(from: paneHeaderStart, to: paneHeaderEnd, steps: 14)
        DiagnosticsInteractionFixtures.pump(0.35)

        let paneAfterDrag = OverlayPanelManager.shared.currentFrame(for: .menuBarHub) ?? .zero
        if let wid = OverlayPanelManager.shared.windowNumber(for: .menuBarHub) {
            _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-pane-dark-after-drag.png"))
        }
        let paneActualDX = paneAfterDrag.origin.x - paneBefore.origin.x
        let paneActualDY = paneBefore.origin.y - paneAfterDrag.origin.y
        let paneDragOK = abs(paneActualDX - paneDragDX) <= 1 && abs(paneActualDY - paneDragDYQuartz) <= 1
        dragChecks.append(DragCheck(
            surface: "menubar_pane",
            beforeFrame: DiagnosticsInteractionFixtures.rectArray(paneBefore),
            afterFrame: DiagnosticsInteractionFixtures.rectArray(paneAfterDrag),
            expectedDelta: [Double(paneDragDX), Double(paneDragDYQuartz)],
            actualDelta: [Double(paneActualDX), Double(paneActualDY)],
            passed: paneDragOK
        ))

        let resizeStart = DiagnosticsInteractionFixtures.appKitToQuartz(CGPoint(x: paneAfterDrag.maxX - 2, y: paneAfterDrag.minY + 2))
        let resizeEnd = CGPoint(x: resizeStart.x + 120, y: resizeStart.y + 80)
        DiagnosticsInteractionFixtures.postDrag(from: resizeStart, to: resizeEnd, steps: 14)
        DiagnosticsInteractionFixtures.pump(0.45)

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
           let img = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-pane-dark-after-resize.png")) {
            pixelAudits["pane_dark_after_resize"] = auditPixels(img, checkHeader: true)
        }

        if let panel = OverlayPanelManager.shared.panel(for: .menuBarHub) {
            panel.appearance = NSAppearance(named: .aqua)
            DiagnosticsInteractionFixtures.pump(0.30)
            if let wid = OverlayPanelManager.shared.windowNumber(for: .menuBarHub),
               let img = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-pane-light.png")) {
                pixelAudits["pane_light"] = auditPixels(img, checkHeader: true)
            }
        }

        DiagnosticsInteractionFixtures.postKey(keyCode: 53, flags: [])
        DiagnosticsInteractionFixtures.pump(0.30)
        let paneDismissedByEsc = !MenuBarHubPanelController.shared.isVisible

        NSApp.appearance = NSAppearance(named: .darkAqua)
        MenuBarHubPanelController.shared.show(style: .pane)
        DiagnosticsInteractionFixtures.pump(0.30)
        let paneRestored = OverlayPanelManager.shared.currentFrame(for: .menuBarHub) ?? .zero
        let paneFrameRestored = abs(paneRestored.origin.x - paneAfterResize.origin.x) <= 2
            && abs(paneRestored.origin.y - paneAfterResize.origin.y) <= 2
            && abs(paneRestored.width - paneAfterResize.width) <= 2
            && abs(paneRestored.height - paneAfterResize.height) <= 2
        MenuBarHubPanelController.shared.dismiss()
        DiagnosticsInteractionFixtures.pump(0.20)

        // Deck Drag / Space Spread / Arrow Cycle / Light&Dark Audit
        NSApp.appearance = NSAppearance(named: .darkAqua)
        MenuBarHubPanelController.shared.show(style: .deck)
        DiagnosticsInteractionFixtures.pump(0.40)

        let deckBefore = OverlayPanelManager.shared.currentFrame(for: .menuBarHub) ?? .zero
        if let wid = OverlayPanelManager.shared.windowNumber(for: .menuBarHub),
           let img = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-deck-dark.png")) {
            pixelAudits["deck_dark"] = auditPixels(img, checkHeader: true)
        }

        let deckDragDX: CGFloat = -130
        let deckDragDYQuartz: CGFloat = 70
        let deckHeaderStart = DiagnosticsInteractionFixtures.appKitToQuartz(CGPoint(x: deckBefore.minX + 180, y: deckBefore.maxY - 26))
        let deckHeaderEnd = CGPoint(x: deckHeaderStart.x + deckDragDX, y: deckHeaderStart.y + deckDragDYQuartz)
        DiagnosticsInteractionFixtures.postDrag(from: deckHeaderStart, to: deckHeaderEnd, steps: 14)
        DiagnosticsInteractionFixtures.pump(0.35)

        let deckAfterDrag = OverlayPanelManager.shared.currentFrame(for: .menuBarHub) ?? .zero
        if let wid = OverlayPanelManager.shared.windowNumber(for: .menuBarHub) {
            _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-deck-dark-after-drag.png"))
        }
        let deckActualDX = deckAfterDrag.origin.x - deckBefore.origin.x
        let deckActualDY = deckBefore.origin.y - deckAfterDrag.origin.y
        let deckDragOK = abs(deckActualDX - deckDragDX) <= 1 && abs(deckActualDY - deckDragDYQuartz) <= 1
        dragChecks.append(DragCheck(
            surface: "menubar_deck",
            beforeFrame: DiagnosticsInteractionFixtures.rectArray(deckBefore),
            afterFrame: DiagnosticsInteractionFixtures.rectArray(deckAfterDrag),
            expectedDelta: [Double(deckDragDX), Double(deckDragDYQuartz)],
            actualDelta: [Double(deckActualDX), Double(deckActualDY)],
            passed: deckDragOK
        ))

        if let panel = OverlayPanelManager.shared.panel(for: .menuBarHub) {
            panel.appearance = NSAppearance(named: .aqua)
            DiagnosticsInteractionFixtures.pump(0.25)
            if let wid = OverlayPanelManager.shared.windowNumber(for: .menuBarHub),
               let img = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent("after-deck-light.png")) {
                pixelAudits["deck_light"] = auditPixels(img, checkHeader: true)
            }
        }

        let suitBeforeArrow = MenuBarHubPanelController.shared.frontSuit
        DiagnosticsInteractionFixtures.postKey(keyCode: 124, flags: []) // Right arrow
        DiagnosticsInteractionFixtures.pump(0.20)
        let deckSuitCycledByArrow = MenuBarHubPanelController.shared.frontSuit != suitBeforeArrow

        DiagnosticsInteractionFixtures.postKey(keyCode: 49, flags: []) // Space
        DiagnosticsInteractionFixtures.pump(0.25)
        let deckSpreadBySpace = MenuBarHubPanelController.shared.isSpreadActive

        DiagnosticsInteractionFixtures.postKey(keyCode: 53, flags: [])
        DiagnosticsInteractionFixtures.pump(0.20)
        DiagnosticsInteractionFixtures.postKey(keyCode: 53, flags: [])
        DiagnosticsInteractionFixtures.pump(0.30)
        let deckDismissedByEsc = !MenuBarHubPanelController.shared.isVisible

        // CommandPalette + Status Bar Popover + Completion Card + Notch Box IceBar
        NSApp.appearance = NSAppearance(named: .darkAqua)
        QuickSurfaceRouter.shared.open(.commandPalette(initialQuery: ""))
        DiagnosticsInteractionFixtures.pump(0.35)
        let palOpened = paletteController.isShown
        if let palPanel = paletteController.activePanel {
            let palBefore = palPanel.frame
            _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(palPanel.windowNumber), to: dirURL.appendingPathComponent("after-palette-dark-before.png"))
            let palDX: CGFloat = 110
            let palDYQuartz: CGFloat = 60
            // Drag from bottom status footer (away from NSTextField search bar)
            let palStart = DiagnosticsInteractionFixtures.appKitToQuartz(CGPoint(x: palBefore.midX, y: palBefore.minY + 18))
            let palEnd = CGPoint(x: palStart.x + palDX, y: palStart.y + palDYQuartz)
            DiagnosticsInteractionFixtures.postDrag(from: palStart, to: palEnd, steps: 12)
            DiagnosticsInteractionFixtures.pump(0.30)
            let palAfter = palPanel.frame
            _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(palPanel.windowNumber), to: dirURL.appendingPathComponent("after-palette-dark-after.png"))
            let actualDX = palAfter.origin.x - palBefore.origin.x
            let actualDY = palBefore.origin.y - palAfter.origin.y
            dragChecks.append(DragCheck(
                surface: "command_palette",
                beforeFrame: DiagnosticsInteractionFixtures.rectArray(palBefore),
                afterFrame: DiagnosticsInteractionFixtures.rectArray(palAfter),
                expectedDelta: [Double(palDX), Double(palDYQuartz)],
                actualDelta: [Double(actualDX), Double(actualDY)],
                passed: abs(actualDX - palDX) <= 1 && abs(actualDY - palDYQuartz) <= 1
            ))
        }
        DiagnosticsInteractionFixtures.postKey(keyCode: 53, flags: [])
        DiagnosticsInteractionFixtures.pump(0.30)
        let paletteOpenedAndDismissed = palOpened && !paletteController.isShown
        if paletteController.isShown { paletteController.close() }

        QuickSurfaceRouter.shared.open(.statusBarPopover)
        DiagnosticsInteractionFixtures.pump(0.40)
        let popOpened = popoverController.isShown
        if popOpened, let popPanel = popoverController.activePanel {
            let popBefore = popPanel.frame
            if let img = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(popPanel.windowNumber), to: dirURL.appendingPathComponent("after-statusbar-popover-dark.png")) {
                pixelAudits["statusbar_popover_dark"] = auditPixels(img, checkHeader: true)
            }
            let popDX: CGFloat = -90
            let popDYQuartz: CGFloat = 80
            let popStart = DiagnosticsInteractionFixtures.appKitToQuartz(CGPoint(x: popBefore.minX + 60, y: popBefore.maxY - 22))
            let popEnd = CGPoint(x: popStart.x + popDX, y: popStart.y + popDYQuartz)
            DiagnosticsInteractionFixtures.postDrag(from: popStart, to: popEnd, steps: 12)
            DiagnosticsInteractionFixtures.pump(0.30)
            let popAfter = popPanel.frame
            _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(popPanel.windowNumber), to: dirURL.appendingPathComponent("after-statusbar-popover-after-drag.png"))
            let actualDX = popAfter.origin.x - popBefore.origin.x
            let actualDY = popBefore.origin.y - popAfter.origin.y
            dragChecks.append(DragCheck(
                surface: "menubar_popover",
                beforeFrame: DiagnosticsInteractionFixtures.rectArray(popBefore),
                afterFrame: DiagnosticsInteractionFixtures.rectArray(popAfter),
                expectedDelta: [Double(popDX), Double(popDYQuartz)],
                actualDelta: [Double(actualDX), Double(actualDY)],
                passed: abs(actualDX - popDX) <= 1 && abs(actualDY - popDYQuartz) <= 1
            ))
        }
        popoverController.close()
        DiagnosticsInteractionFixtures.pump(0.20)
        let statusBarPopoverOpenedAndDismissed = popOpened && !popoverController.isShown

        // Action Ring Completion Card drag check
        do {
            let sampleResult = ActionRingPluginResult(
                pluginID: "luma.photo.convert_jpg",
                succeeded: true,
                outputURLs: [],
                summary: "이미지 1개 변환됨",
                undoRecord: nil
            )
            ActionRingCompletionCardController.shared.show(
                result: sampleResult,
                lang: .ko,
                near: CGPoint(x: vis.midX, y: vis.midY + 60),
                onUndo: { _ in false }
            )
            DiagnosticsInteractionFixtures.pump(0.30)
            if let cardPanel = ActionRingCompletionCardController.shared.activePanel {
                let cardBefore = cardPanel.frame
                _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(cardPanel.windowNumber), to: dirURL.appendingPathComponent("after-completion-card-before.png"))
                let cardDX: CGFloat = 100
                let cardDYQuartz: CGFloat = 50
                let cardStart = DiagnosticsInteractionFixtures.appKitToQuartz(CGPoint(x: cardBefore.minX + 120, y: cardBefore.midY))
                let cardEnd = CGPoint(x: cardStart.x + cardDX, y: cardStart.y + cardDYQuartz)
                DiagnosticsInteractionFixtures.postDrag(from: cardStart, to: cardEnd, steps: 12)
                DiagnosticsInteractionFixtures.pump(0.25)
                let cardAfter = cardPanel.frame
                _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(cardPanel.windowNumber), to: dirURL.appendingPathComponent("after-completion-card-after.png"))
                let actualDX = cardAfter.origin.x - cardBefore.origin.x
                let actualDY = cardBefore.origin.y - cardAfter.origin.y
                dragChecks.append(DragCheck(
                    surface: "action_ring_completion_card",
                    beforeFrame: DiagnosticsInteractionFixtures.rectArray(cardBefore),
                    afterFrame: DiagnosticsInteractionFixtures.rectArray(cardAfter),
                    expectedDelta: [Double(cardDX), Double(cardDYQuartz)],
                    actualDelta: [Double(actualDX), Double(actualDY)],
                    passed: abs(actualDX - cardDX) <= 1 && abs(actualDY - cardDYQuartz) <= 1
                ))
            }
            ActionRingCompletionCardController.shared.dismiss()
            DiagnosticsInteractionFixtures.pump(0.15)
        }

        NotchOverlayController.shared.showExpanded(lang: .ko, mode: .iceBar)
        DiagnosticsInteractionFixtures.pump(0.45)
        let notchWindowNumber = NotchOverlayController.shared.surfacePanelWindowNumber
            ?? OverlayPanelManager.shared.windowNumber(for: .notchHub).map { CGWindowID($0) }
        let notchCanKey = NotchOverlayController.shared.isOpen
            && (OverlayPanelManager.shared.panel(for: .notchHub)?.canBecomeKey == true
                || NotchOverlayController.shared.surfacePanelWindowNumber != nil)
        if let wid = notchWindowNumber,
           let img = DiagnosticsInteractionFixtures.captureWindowImage(windowID: wid, to: dirURL.appendingPathComponent("after-notch-icebar-dark.png")) {
            pixelAudits["notch_icebar_dark"] = auditPixels(img, checkHeader: false)
        }
        // Notch Box is intentionally anchored flush to the top hardware/virtual notch (expectedDelta == [0, 0]).
        if let notchBefore = NotchOverlayController.shared.surfacePanelFrame ?? OverlayPanelManager.shared.currentFrame(for: .notchHub) {
            let notchStart = DiagnosticsInteractionFixtures.appKitToQuartz(CGPoint(x: notchBefore.midX, y: notchBefore.midY))
            let notchEnd = CGPoint(x: notchStart.x + 120, y: notchStart.y + 80)
            DiagnosticsInteractionFixtures.postDrag(from: notchStart, to: notchEnd, steps: 10)
            DiagnosticsInteractionFixtures.pump(0.25)
            let notchAfter = NotchOverlayController.shared.surfacePanelFrame ?? OverlayPanelManager.shared.currentFrame(for: .notchHub) ?? .zero
            if let wid = notchWindowNumber {
                _ = DiagnosticsInteractionFixtures.captureWindowImage(windowID: wid, to: dirURL.appendingPathComponent("after-notch-icebar-after-drag.png"))
            }
            let actualDX = notchAfter.origin.x - notchBefore.origin.x
            let actualDY = notchBefore.origin.y - notchAfter.origin.y
            dragChecks.append(DragCheck(
                surface: "notch_box_fixed_anchor",
                beforeFrame: DiagnosticsInteractionFixtures.rectArray(notchBefore),
                afterFrame: DiagnosticsInteractionFixtures.rectArray(notchAfter),
                expectedDelta: [0, 0],
                actualDelta: [Double(actualDX), Double(actualDY)],
                passed: abs(actualDX) <= 0.5 && abs(actualDY) <= 0.5
            ))
        }
        DiagnosticsInteractionFixtures.postKey(keyCode: 53, flags: [])
        DiagnosticsInteractionFixtures.pump(0.30)
        let notchDismissedByEsc = !NotchOverlayController.shared.isOpen

        if dragOnly {
            let cursorAfter = NSEvent.mouseLocation
            let cursorDX = Double(cursorAfter.x - cursorBefore.x)
            let cursorDY = Double(cursorAfter.y - cursorBefore.y)
            let cursorUnchanged = abs(cursorDX) <= 0.5 && abs(cursorDY) <= 0.5
            let allAuditsPass = !pixelAudits.isEmpty && pixelAudits.values.allSatisfy(\.passed)
            let allPassed = dragChecks.allSatisfy(\.passed)
                && resizeChecks.allSatisfy(\.passed)
                && ringPositionRestored
                && paneFrameRestored
                && ringDismissedByEsc
                && paneDismissedByEsc
                && deckSpreadBySpace
                && deckSuitCycledByArrow
                && deckDismissedByEsc
                && paletteOpenedAndDismissed
                && statusBarPopoverOpenedAndDismissed
                && notchCanKey
                && notchDismissedByEsc
                && allAuditsPass
            let report = VerifyReport(
                timestamp: ISO8601DateFormatter().string(from: Date()),
                axTrusted: AXIsProcessTrusted(),
                screenCaptureTrusted: CGPreflightScreenCaptureAccess(),
                registeredCarbonHotKeyCount: QuickSurfaceRouter.shared.registeredCarbonHotKeyCount,
                displays: displays,
                physical1xMonitorAttached: has1x,
                cursorBefore: [Double(cursorBefore.x), Double(cursorBefore.y)],
                cursorAfter: [Double(cursorAfter.x), Double(cursorAfter.y)],
                cursorDelta: [cursorDX, cursorDY],
                cursorUnchanged: cursorUnchanged,
                hotkeyChecks: hotkeyChecks,
                ringToolChecks: ringToolChecks,
                dragChecks: dragChecks,
                resizeChecks: resizeChecks,
                ringPositionRestored: ringPositionRestored,
                paneFrameRestored: paneFrameRestored,
                ringDismissedByEsc: ringDismissedByEsc,
                paneDismissedByEsc: paneDismissedByEsc,
                deckSpreadBySpace: deckSpreadBySpace,
                deckSuitCycledByArrow: deckSuitCycledByArrow,
                deckDismissedByEsc: deckDismissedByEsc,
                paletteOpenedAndDismissed: paletteOpenedAndDismissed,
                statusBarPopoverOpenedAndDismissed: statusBarPopoverOpenedAndDismissed,
                notchIceBarCanBecomeKey: notchCanKey,
                notchDismissedByEsc: notchDismissedByEsc,
                pixelAudits: pixelAudits,
                allPassed: allPassed
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let jsonData = try encoder.encode(report)
            let jsonURL = dirURL.appendingPathComponent("drag-verify.json")
            try jsonData.write(to: jsonURL, options: .atomic)
            print(String(decoding: jsonData, as: UTF8.self))
            if !allPassed {
                fputs("Modiv drag-verify FAILED. See \(jsonURL.path)\n", stderr)
                exit(1)
            }
            return
        }

        // =================================================================
        // PART 3: Action Ring ALL Built-in Plugins E2E Real Click + Key Nav Verification
        // =================================================================
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let fixtures = try DiagnosticsInteractionFixtures.createTestFiles(in: tempVault)
        let ringCenterAnchor = CGPoint(x: vis.midX, y: vis.midY)
        var capturedRingKinds: Set<String> = []

        func clickRingPlugin(
            _ pluginID: String,
            urls: [URL],
            contextKind: String,
            timeout: TimeInterval = 25.0,
            verifyUndo: Bool = false,
            verify: () -> (Bool, [String], [Int64], String)
        ) {
            clearStore()
            ActionRingController.shared.show(urls: urls, at: ringCenterAnchor, trigger: .programmatic, placement: .cursorCentered)
            DiagnosticsInteractionFixtures.pump(0.32)

            let plugins = ActionRingController.shared.currentPlugins
            guard let idx = plugins.firstIndex(where: { $0.id == pluginID }),
                  let frame = OverlayPanelManager.shared.currentFrame(for: .actionRing) else {
                ActionRingController.shared.dismiss()
                ringToolChecks.append(RingToolE2ECheck(
                    tool: pluginID,
                    origin: ActionRingPluginRegistry.shared.plugin(for: pluginID)?.origin.rawValue ?? "unknown",
                    contextKind: contextKind,
                    clickedPointQuartz: [0, 0],
                    succeeded: false,
                    outputFiles: [],
                    outputBytes: [],
                    undoVerified: nil,
                    captureBefore: nil,
                    captureAfter: nil,
                    detail: "Plugin not present in ring context (visible: \(plugins.map(\.id).joined(separator: ",")))",
                    passed: false
                ))
                return
            }

            let plugin = plugins[idx]
            var beforeCap: String? = nil
            if capturedRingKinds.insert(contextKind).inserted,
               let wid = OverlayPanelManager.shared.windowNumber(for: .actionRing) {
                let name = "ring-\(contextKind)-before.png"
                if DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(wid), to: dirURL.appendingPathComponent(name)) != nil {
                    beforeCap = name
                }
            }

            let orbitRadius: CGFloat = plugins.count >= 7 ? 106 : ActionRingGeometry.outerOrbitRadius
            let offset = ActionRingGeometry.itemOffset(index: idx, count: plugins.count, radius: orbitRadius)
            let buttonAppKit = CGPoint(x: frame.midX + offset.x, y: frame.midY - offset.y)
            let buttonQuartz = DiagnosticsInteractionFixtures.appKitToQuartz(buttonAppKit)

            let seqBefore = ActionRingController.shared.executionSequence
            DiagnosticsInteractionFixtures.postClick(at: buttonQuartz)

            let deadline = Date().addingTimeInterval(timeout)
            while ActionRingController.shared.executionSequence == seqBefore && Date() < deadline {
                DiagnosticsInteractionFixtures.pump(0.05)
            }
            DiagnosticsInteractionFixtures.pump(0.18)

            var afterCap: String? = nil
            if beforeCap != nil, ActionRingCompletionCardController.shared.isVisible {
                // Capture completion card snapshot once per ring kind
                if let cardWin = NSApp.windows.first(where: { $0 is ModivFloatingPanel && $0.isVisible && $0.frame.width > 300 && $0.frame.height < 120 }) {
                    let name = "ring-\(contextKind)-after-card.png"
                    if DiagnosticsInteractionFixtures.captureWindowImage(windowID: CGWindowID(cardWin.windowNumber), to: dirURL.appendingPathComponent(name)) != nil {
                        afterCap = name
                    }
                }
            }

            let (ok, outputs, bytes, detail) = verify()
            var undoOK: Bool? = nil
            if verifyUndo && ok {
                undoOK = ActionRingController.shared.performUndoForLastResult()
            }
            let finalPass = ok && (undoOK ?? true)

            ringToolChecks.append(RingToolE2ECheck(
                tool: pluginID,
                origin: plugin.origin.rawValue,
                contextKind: contextKind,
                clickedPointQuartz: [Double(buttonQuartz.x.rounded()), Double(buttonQuartz.y.rounded())],
                succeeded: ok,
                outputFiles: outputs,
                outputBytes: bytes,
                undoVerified: undoOK,
                captureBefore: beforeCap,
                captureAfter: afterCap,
                detail: undoOK == false ? "\(detail) [Undo FAILED]" : detail,
                passed: finalPass
            ))

            ActionRingController.shared.dismiss()
            ActionRingCompletionCardController.shared.dismiss()
            MenuBarHubPanelController.shared.dismiss()
            paletteController.close()
            NotchOverlayController.shared.hide()
            DiagnosticsInteractionFixtures.pump(0.15)
        }

        func verifyPluginOutcome(
            _ expectedID: String,
            originalURLs: [URL],
            requireNonEmptyOutput: Bool = true,
            expectOriginalPreserved: Bool = true
        ) -> (Bool, [String], [Int64], String) {
            guard let res = ActionRingController.shared.lastPluginResult, res.pluginID == expectedID else {
                return (false, [], [], "No plugin result recorded")
            }
            let paths = res.outputURLs.map(\.path)
            let sizes: [Int64] = res.outputURLs.map { url in
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
                if isDir.boolValue {
                    return Int64((try? fm.contentsOfDirectory(atPath: url.path).count) ?? 0)
                }
                return ActionRingOutputNaming.fileSizeBytes(at: url)
            }
            if !res.succeeded {
                return (false, paths, sizes, res.summary)
            }
            if expectOriginalPreserved {
                let originalsExist = originalURLs.allSatisfy { fm.fileExists(atPath: $0.path) }
                if !originalsExist {
                    return (false, paths, sizes, "Original file was not preserved")
                }
            }
            if requireNonEmptyOutput {
                let valid = !res.outputURLs.isEmpty && sizes.allSatisfy { $0 > 0 }
                return (valid, paths, sizes, res.detail ?? res.summary)
            }
            return (true, paths, sizes, res.detail ?? res.summary)
        }

        // 2.1 Photos Ring (8 plugins)
        let photoPlugins = [
            ("luma.photo.convert_jpg", true),
            ("luma.photo.convert_heic", false),
            ("luma.photo.compress", false),
            ("luma.photo.remove_bg", false),
            ("luma.photo.half_size", true),
            ("luma.photo.rotate_right", false),
            ("luma.photo.strip_metadata", false),
            ("luma.photo.share_safely", false)
        ]
        for (pid, doUndo) in photoPlugins {
            clickRingPlugin(pid, urls: [fixtures.imagePNG], contextKind: "photos", verifyUndo: doUndo) {
                verifyPluginOutcome(pid, originalURLs: [fixtures.imagePNG], requireNonEmptyOutput: true)
            }
        }

        // 2.2 PDF Ring (8 plugins: 1 multi-PDF + 7 single-PDF)
        clickRingPlugin("luma.pdf.merge", urls: [fixtures.pdfOne, fixtures.pdfTwo], contextKind: "pdf_multi", verifyUndo: true) {
            verifyPluginOutcome("luma.pdf.merge", originalURLs: [fixtures.pdfOne, fixtures.pdfTwo], requireNonEmptyOutput: true)
        }
        let singlePDFPlugins: [(String, Bool, Bool)] = [
            ("luma.pdf.compress", true, false),
            ("luma.pdf.split", true, true),
            ("luma.pdf.pages_to_png", true, false),
            ("luma.pdf.copy_text", false, false),
            ("luma.pdf.ocr_searchable", true, false),
            ("luma.pdf.rotate_pages", true, true),
            ("modiv.pdf.watermark", true, false)
        ]
        for (pid, requireOut, doUndo) in singlePDFPlugins {
            clickRingPlugin(pid, urls: [fixtures.pdfOne], contextKind: "pdf", verifyUndo: doUndo) {
                verifyPluginOutcome(pid, originalURLs: [fixtures.pdfOne], requireNonEmptyOutput: requireOut)
            }
        }

        // 2.3 Video Ring (8 plugins)
        let videoPlugins = [
            "luma.video.convert_mp4",
            "luma.video.to_gif",
            "luma.video.extract_audio",
            "luma.video.remove_sound",
            "luma.video.save_frame",
            "luma.video.trim",
            "luma.video.speed_2x",
            "luma.video.compress"
        ]
        for pid in videoPlugins {
            clickRingPlugin(pid, urls: [fixtures.videoMP4], contextKind: "video", timeout: 40.0) {
                verifyPluginOutcome(pid, originalURLs: [fixtures.videoMP4], requireNonEmptyOutput: true)
            }
        }

        // 2.4 Audio Ring (6 plugins)
        let audioPlugins = [
            "luma.audio.convert_m4a",
            "luma.audio.convert_wav",
            "luma.audio.trim",
            "luma.audio.speed_1_5x",
            "luma.audio.compress",
            "luma.audio.split"
        ]
        for pid in audioPlugins {
            clickRingPlugin(pid, urls: [fixtures.audioM4A], contextKind: "audio", timeout: 30.0) {
                verifyPluginOutcome(pid, originalURLs: [fixtures.audioM4A], requireNonEmptyOutput: true)
            }
        }

        // 2.5 Files Ring (7 plugins)
        let filePlugins: [(String, Bool, Bool)] = [
            ("luma.file.copy_path", false, false),
            ("luma.file.duplicate", true, true),
            ("luma.file.zip", true, true),
            ("luma.file.float_shelf", false, false),
            ("luma.file.convert_pdf", true, true),
            ("luma.file.file_info", false, false),
            ("modiv.file.reveal_finder", false, false)
        ]
        for (pid, requireOut, doUndo) in filePlugins {
            clickRingPlugin(pid, urls: [fixtures.textFile], contextKind: "files", verifyUndo: doUndo) {
                verifyPluginOutcome(pid, originalURLs: [fixtures.textFile], requireNonEmptyOutput: requireOut)
            }
        }

        // 2.6 Archive Ring (1 Modiv-added plugin)
        clickRingPlugin("modiv.archive.safe_extract", urls: [fixtures.archiveZIP], contextKind: "archive", verifyUndo: true) {
            verifyPluginOutcome("modiv.archive.safe_extract", originalURLs: [fixtures.archiveZIP], requireNonEmptyOutput: true)
        }

        // 2.7 Folder Ring (1 Luma-equivalent plugin + Undo verification)
        clickRingPlugin("luma.folder.organize", urls: [fixtures.folderDir], contextKind: "folder", verifyUndo: true) {
            let (ok, paths, sizes, detail) = verifyPluginOutcome("luma.folder.organize", originalURLs: [fixtures.folderDir], requireNonEmptyOutput: true)
            let movedNote = fm.fileExists(atPath: fixtures.folderDir.appendingPathComponent("Documents/note.txt").path)
            return (ok && movedNote, paths, sizes, detail)
        }

        // 2.8 App Ring (1 Luma-equivalent plugin + Undo restores Dummy.app)
        clickRingPlugin("luma.app.uninstall", urls: [fixtures.dummyApp], contextKind: "app", verifyUndo: true) {
            let (ok, paths, sizes, detail) = verifyPluginOutcome(
                "luma.app.uninstall",
                originalURLs: [fixtures.dummyApp],
                requireNonEmptyOutput: false,
                expectOriginalPreserved: false
            )
            let trashed = !fm.fileExists(atPath: fixtures.dummyApp.path)
            return (ok && trashed, paths, sizes, detail)
        }

        // 2.9 Starter Ring (8 default slices + 3 reordered Modiv-added slices = 11)
        // Run non-screencapture starter plugins first so interactive screencapture never shifts focus
        // clipboard
        clickRingPlugin("luma.starter.clipboard", urls: [], contextKind: "starter") {
            let ok = appState.activePluginID == "clipboard" || ActionRingController.shared.lastPluginResult?.succeeded == true
            dismissMainHubWindows()
            return (ok, [], [], "activePluginID=\(appState.activePluginID)")
        }
        // keep_awake (toggle then restore)
        clickRingPlugin("luma.starter.keep_awake", urls: [], contextKind: "starter") {
            let ok = ActionRingController.shared.lastPluginResult?.succeeded == true
            let summary = ActionRingController.shared.lastPluginResult?.summary ?? ""
            _ = NativeBrokerHub.shared.system.toggle(key: "keep_awake")
            return (ok, [], [], summary)
        }
        // dark_mode (toggle then restore)
        clickRingPlugin("luma.starter.dark_mode", urls: [], contextKind: "starter") {
            let ok = ActionRingController.shared.lastPluginResult?.succeeded == true
            let summary = ActionRingController.shared.lastPluginResult?.summary ?? ""
            _ = NativeBrokerHub.shared.system.toggle(key: "dark_mode")
            NSApp.appearance = NSAppearance(named: .darkAqua)
            return (ok, [], [], summary)
        }
        // mute (toggle then restore)
        clickRingPlugin("luma.starter.mute", urls: [], contextKind: "starter") {
            let ok = ActionRingController.shared.lastPluginResult?.succeeded == true
            let summary = ActionRingController.shared.lastPluginResult?.summary ?? ""
            _ = AudioBroker.shared.toggleMute()
            return (ok, [], [], summary)
        }
        // pick_color
        clickRingPlugin("luma.starter.pick_color", urls: [], contextKind: "starter") {
            let ok = appState.activePluginID == "colorpicker" || ActionRingController.shared.lastPluginResult?.succeeded == true
            dismissMainHubWindows()
            return (ok, [], [], "activePluginID=\(appState.activePluginID)")
        }
        // open_palette
        clickRingPlugin("modiv.starter.open_palette", urls: [], contextKind: "starter") {
            let ok = paletteController.isShown
            paletteController.close()
            DiagnosticsInteractionFixtures.pump(0.15)
            return (ok, [], [], ok ? "Palette opened" : "Palette did not open")
        }
        // Reorder Starter ring temporarily to also verify the 3 extra Modiv-added Starter plugins via real clicks
        let savedStarterOrder = ActionRingPluginRegistry.shared.customOrder(for: .none)
        ActionRingPluginRegistry.shared.setCustomOrder(
            ["modiv.starter.pure_paste", "modiv.starter.open_pane", "modiv.starter.open_deck"],
            for: .none
        )
        do {
            let beforePurePaste = host.purePasteEnabled
            clickRingPlugin("modiv.starter.pure_paste", urls: [], contextKind: "starter_custom") {
                let after = host.purePasteEnabled
                return (after != beforePurePaste, [], [], "purePaste: \(beforePurePaste) -> \(after)")
            }
        }
        clickRingPlugin("modiv.starter.open_pane", urls: [], contextKind: "starter_custom") {
            let ok = MenuBarHubPanelController.shared.isVisible && MenuBarHubPanelController.shared.currentStyle == .pane
            MenuBarHubPanelController.shared.dismiss()
            DiagnosticsInteractionFixtures.pump(0.15)
            return (ok, [], [], ok ? "Pane opened" : "Pane did not open")
        }
        clickRingPlugin("modiv.starter.open_deck", urls: [], contextKind: "starter_custom") {
            let ok = MenuBarHubPanelController.shared.isVisible && MenuBarHubPanelController.shared.currentStyle == .deck
            MenuBarHubPanelController.shared.dismiss()
            DiagnosticsInteractionFixtures.pump(0.15)
            return (ok, [], [], ok ? "Deck opened" : "Deck did not open")
        }
        ActionRingPluginRegistry.shared.setCustomOrder(savedStarterOrder, for: .none)

        // screenshot & quick_ocr run last in Starter ring since screencapture -i steals focus while active
        do {
            let seqBefore = QuickSurfaceRouter.shared.lastInstantActionSequence
            clickRingPlugin("luma.starter.screenshot", urls: [], contextKind: "starter") {
                DiagnosticsInteractionFixtures.pump(0.40)
                let dragStart = DiagnosticsInteractionFixtures.appKitToQuartz(CGPoint(x: vis.midX - 60, y: vis.midY + 40))
                let dragEnd = CGPoint(x: dragStart.x + 120, y: dragStart.y + 80)
                DiagnosticsInteractionFixtures.postDrag(from: dragStart, to: dragEnd, steps: 6)
                DiagnosticsInteractionFixtures.pump(0.65)
                DiagnosticsInteractionFixtures.postKey(keyCode: 53, flags: [])
                DiagnosticsInteractionFixtures.pump(0.30)
                let triggered = QuickSurfaceRouter.shared.lastInstantActionSequence > seqBefore
                return (triggered, [], [], triggered ? "Screenshot triggered" : "Not triggered")
            }
        }
        do {
            let seqBefore = QuickSurfaceRouter.shared.lastInstantActionSequence
            clickRingPlugin("modiv.starter.quick_ocr", urls: [], contextKind: "starter") {
                DiagnosticsInteractionFixtures.pump(0.40)
                let dragStart = DiagnosticsInteractionFixtures.appKitToQuartz(CGPoint(x: vis.midX - 60, y: vis.midY + 40))
                let dragEnd = CGPoint(x: dragStart.x + 120, y: dragStart.y + 80)
                DiagnosticsInteractionFixtures.postDrag(from: dragStart, to: dragEnd, steps: 6)
                DiagnosticsInteractionFixtures.pump(0.65)
                DiagnosticsInteractionFixtures.postKey(keyCode: 53, flags: [])
                DiagnosticsInteractionFixtures.pump(0.30)
                let triggered = QuickSurfaceRouter.shared.lastInstantActionSequence > seqBefore
                return (triggered, [], [], triggered ? "Quick OCR triggered" : "Not triggered")
            }
        }

        // 2.10 Keyboard Navigation inside Ring (Right Arrow -> Right Arrow -> Left Arrow -> Esc)
        do {
            clearStore()
            dismissMainHubWindows()
            MenuBarHubPanelController.shared.dismiss()
            paletteController.close()
            DiagnosticsInteractionFixtures.pump(0.20)
            ActionRingController.shared.show(urls: [fixtures.imagePNG], at: ringCenterAnchor, trigger: .programmatic, placement: .cursorCentered)
            DiagnosticsInteractionFixtures.pump(0.35)
            DiagnosticsInteractionFixtures.postKey(keyCode: 124, flags: []) // Right -> 0
            DiagnosticsInteractionFixtures.pump(0.18)
            let idx1 = ActionRingController.shared.selectedIndex
            DiagnosticsInteractionFixtures.postKey(keyCode: 124, flags: []) // Right -> 1
            DiagnosticsInteractionFixtures.pump(0.18)
            let idx2 = ActionRingController.shared.selectedIndex
            DiagnosticsInteractionFixtures.postKey(keyCode: 123, flags: []) // Left -> 0
            DiagnosticsInteractionFixtures.pump(0.18)
            let idx3 = ActionRingController.shared.selectedIndex
            DiagnosticsInteractionFixtures.postKey(keyCode: 53, flags: []) // Esc -> dismiss
            DiagnosticsInteractionFixtures.pump(0.25)
            let closed = !ActionRingController.shared.isVisible
            let navOK = (idx1 == 0 && idx2 == 1 && idx3 == 0 && closed)
            ringToolChecks.append(RingToolE2ECheck(
                tool: "ring.keyboard_nav",
                origin: "modiv_added",
                contextKind: "keyboard",
                clickedPointQuartz: [0, 0],
                succeeded: navOK,
                outputFiles: [],
                outputBytes: [],
                undoVerified: nil,
                captureBefore: nil,
                captureAfter: nil,
                detail: "arrows: \(String(describing: idx1))->\(String(describing: idx2))->\(String(describing: idx3)), escClosed=\(closed)",
                passed: navOK
            ))
        }

        let cursorAfter = NSEvent.mouseLocation
        let cursorDX = Double(cursorAfter.x - cursorBefore.x)
        let cursorDY = Double(cursorAfter.y - cursorBefore.y)
        let cursorUnchanged = abs(cursorDX) <= 0.5 && abs(cursorDY) <= 0.5

        let allAuditsPass = !pixelAudits.isEmpty && pixelAudits.values.allSatisfy(\.passed)
        let allPassed = cursorUnchanged
            && hotkeyChecks.allSatisfy(\.passed)
            && ringToolChecks.allSatisfy(\.passed)
            && dragChecks.allSatisfy(\.passed)
            && resizeChecks.allSatisfy(\.passed)
            && ringPositionRestored
            && paneFrameRestored
            && ringDismissedByEsc
            && paneDismissedByEsc
            && deckSpreadBySpace
            && deckSuitCycledByArrow
            && deckDismissedByEsc
            && paletteOpenedAndDismissed
            && statusBarPopoverOpenedAndDismissed
            && notchCanKey
            && notchDismissedByEsc
            && allAuditsPass

        let report = VerifyReport(
            timestamp: ISO8601DateFormatter().string(from: Date()),
            axTrusted: AXIsProcessTrusted(),
            screenCaptureTrusted: CGPreflightScreenCaptureAccess(),
            registeredCarbonHotKeyCount: QuickSurfaceRouter.shared.registeredCarbonHotKeyCount,
            displays: displays,
            physical1xMonitorAttached: has1x,
            cursorBefore: [Double(cursorBefore.x), Double(cursorBefore.y)],
            cursorAfter: [Double(cursorAfter.x), Double(cursorAfter.y)],
            cursorDelta: [cursorDX, cursorDY],
            cursorUnchanged: cursorUnchanged,
            hotkeyChecks: hotkeyChecks,
            ringToolChecks: ringToolChecks,
            dragChecks: dragChecks,
            resizeChecks: resizeChecks,
            ringPositionRestored: ringPositionRestored,
            paneFrameRestored: paneFrameRestored,
            ringDismissedByEsc: ringDismissedByEsc,
            paneDismissedByEsc: paneDismissedByEsc,
            deckSpreadBySpace: deckSpreadBySpace,
            deckSuitCycledByArrow: deckSuitCycledByArrow,
            deckDismissedByEsc: deckDismissedByEsc,
            paletteOpenedAndDismissed: paletteOpenedAndDismissed,
            statusBarPopoverOpenedAndDismissed: statusBarPopoverOpenedAndDismissed,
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

    // MARK: - Pixel Integrity Audit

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

        let corners = [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)]
        var maxCornerAlpha: Double = 0
        for (cx, cy) in corners {
            let idx = (cy * w + cx) * 4
            let a = Double(rgba[idx + 3]) / 255.0
            maxCornerAlpha = max(maxCornerAlpha, a)
        }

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
