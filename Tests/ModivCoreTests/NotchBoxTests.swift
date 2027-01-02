import CoreGraphics
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class NotchBoxTests: XCTestCase {

    // MARK: - 1. 5-State Machine Tests

    func testHoverPeekRequiresDwellAndRespectsBottomGuard() {
        var sm = NotchBoxStateMachine()
        XCTAssertEqual(sm.phase, .idlePill)

        // Guard rejection: y > notchHeight + 2pt (32 + 2 = 34pt) must NOT trigger hover peek.
        let guarded = sm.handle(.pointerEnteredTopBand(depthFromTop: 35.0, notchHeight: 32.0, isDragging: false, timestamp: 10.0))
        XCTAssertTrue(guarded.rejectedByBottomGuard)
        XCTAssertEqual(guarded.phase, .idlePill)
        XCTAssertEqual(guarded.timerDirective, .none)

        // Inside guard band (depthFromTop <= 34pt) schedules 200ms hover dwell.
        let entered = sm.handle(.pointerEnteredTopBand(depthFromTop: 34.0, notchHeight: 32.0, isDragging: false, timestamp: 10.0))
        XCTAssertFalse(entered.rejectedByBottomGuard)
        XCTAssertEqual(entered.phase, .idlePill)
        XCTAssertEqual(entered.timerDirective, .scheduleHoverDwell(delay: 0.20))

        // Early timer firing before 200ms stays in idlePill.
        let early = sm.handle(.hoverDwellElapsed(timestamp: 10.10))
        XCTAssertEqual(early.phase, .idlePill)

        // After 200ms dwell -> transitions to hoverPeek.
        let ready = sm.handle(.hoverDwellElapsed(timestamp: 10.21))
        XCTAssertEqual(ready.phase, .hoverPeek)
        XCTAssertTrue(ready.didChangePhase)
        XCTAssertFalse(ready.ignoresMouseEvents)
    }

    func testDragReceiveRespondsImmediatelyAndExpandsOnDrop() {
        var sm = NotchBoxStateMachine()

        // Drag entry delay is 30ms (within 0-60ms spec).
        let enter = sm.handle(.pointerEnteredTopBand(depthFromTop: 40.0, notchHeight: 32.0, isDragging: true, timestamp: 1.0))
        XCTAssertEqual(enter.timerDirective, .scheduleDragDwell(delay: 0.03))

        let dragReady = sm.handle(.dragDwellElapsed(timestamp: 1.04))
        XCTAssertEqual(dragReady.phase, .dragReceive)
        XCTAssertEqual(dragReady.activeTab, .shelf)

        // Dropping expands directly into Shelf tab.
        let dropped = sm.handle(.dropCompleted)
        XCTAssertEqual(dropped.phase, .expanded)
        XCTAssertEqual(dropped.activeTab, .shelf)
    }

    func testExitHysteresis150msPeekAnd350msExpandedWithPinOverride() {
        var sm = NotchBoxStateMachine()
        _ = sm.handle(.pointerEnteredTopBand(depthFromTop: 20, notchHeight: 32, isDragging: false, timestamp: 0.0))
        _ = sm.handle(.hoverDwellElapsed(timestamp: 0.21))
        XCTAssertEqual(sm.phase, .hoverPeek)

        // Leave HoverPeek -> 150ms hysteresis.
        let leavePeek = sm.handle(.pointerLeftHitZone(isDragging: false, hasActiveMenuPopup: false, timestamp: 1.0))
        XCTAssertEqual(leavePeek.timerDirective, .scheduleExitHysteresis(delay: 0.15))
        let backIdle = sm.handle(.exitHysteresisElapsed(timestamp: 1.16))
        XCTAssertEqual(backIdle.phase, .idlePill)

        // Expanded unpinned -> 350ms hysteresis.
        _ = sm.handle(.openExpanded(tab: .media))
        XCTAssertEqual(sm.phase, .expanded)
        let leaveExp = sm.handle(.pointerLeftHitZone(isDragging: false, hasActiveMenuPopup: false, timestamp: 2.0))
        XCTAssertEqual(leaveExp.timerDirective, .scheduleExitHysteresis(delay: 0.35))
        let stillOpen = sm.handle(.exitHysteresisElapsed(timestamp: 2.20))
        XCTAssertEqual(stillOpen.phase, .expanded)
        let closed = sm.handle(.exitHysteresisElapsed(timestamp: 2.36))
        XCTAssertEqual(closed.phase, .idlePill)

        // Expanded pinned -> ignores pointer leave.
        _ = sm.handle(.openExpanded(tab: .shelf))
        _ = sm.handle(.setPinned(true))
        let pinnedLeave = sm.handle(.pointerLeftHitZone(isDragging: false, hasActiveMenuPopup: false, timestamp: 3.0))
        XCTAssertEqual(pinnedLeave.timerDirective, .none)
        XCTAssertEqual(pinnedLeave.phase, .expanded)
    }

    func testCompactHUDIgnoresMouseEventsAndAutoDismissesAfter1800ms() {
        var sm = NotchBoxStateMachine()
        let note = NotchHUDNotification(kind: .ddcBrightness, title: "External DDC", subtitle: "Studio Display", level: 0.75)

        let shown = sm.handle(.hudTriggered(note, timestamp: 5.0))
        XCTAssertEqual(shown.phase, .compactHUD)
        XCTAssertTrue(shown.ignoresMouseEvents)
        XCTAssertEqual(shown.timerDirective, .scheduleHUDAutoDismiss(delay: 1.80))

        // Premature tick keeps HUD alive.
        let premature = sm.handle(.hudAutoDismissElapsed(timestamp: 6.2))
        XCTAssertEqual(premature.phase, .compactHUD)

        // After 1.8s -> auto-dismisses back to idlePill.
        let dismissed = sm.handle(.hudAutoDismissElapsed(timestamp: 6.81))
        XCTAssertEqual(dismissed.phase, .idlePill)
        XCTAssertNil(dismissed.activeHUD)
        XCTAssertFalse(dismissed.ignoresMouseEvents)
    }

    func testThreeStepEscapeAndReduceMotionFallback() {
        var sm = NotchBoxStateMachine()
        _ = sm.handle(.openExpanded(tab: .iceBar))

        // Step 1: clear search
        let s1 = sm.handle(.escapePressed(searchHasText: true, hasFocusOrDeckExpanded: true))
        XCTAssertEqual(s1.escapeStep, .clearSearch)
        XCTAssertEqual(s1.phase, .expanded)

        // Step 2: clear focus / deck
        let s2 = sm.handle(.escapePressed(searchHasText: false, hasFocusOrDeckExpanded: true))
        XCTAssertEqual(s2.escapeStep, .clearFocusOrDeck)
        XCTAssertEqual(s2.phase, .expanded)

        // Step 3: collapse to idle
        let s3 = sm.handle(.escapePressed(searchHasText: false, hasFocusOrDeckExpanded: false))
        XCTAssertEqual(s3.escapeStep, .collapseToIdle)
        XCTAssertEqual(s3.phase, .idlePill)

        // Animation spec: spring (0.38 / 0.80) vs Reduce Motion fade (0.12s).
        let normalAnim = sm.animationSpec(reduceMotion: false)
        XCTAssertTrue(normalAnim.useSpring)
        XCTAssertEqual(normalAnim.response, 0.38, accuracy: 0.001)
        XCTAssertEqual(normalAnim.damping, 0.80, accuracy: 0.001)

        let reducedAnim = sm.animationSpec(reduceMotion: true)
        XCTAssertFalse(reducedAnim.useSpring)
        XCTAssertEqual(reducedAnim.fadeDuration, 0.12, accuracy: 0.001)
    }

    // MARK: - 2. Notch / Non-Notch Geometry & Multi-Display Fallback Tests

    func testNotchAndExternalMonitorFallbackGeometry() {
        let builtInNotch = NotchBoxScreenInfo(
            id: "builtin-1",
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 945),
            safeAreaTop: 37,
            notchWidth: 180,
            menuBarHeight: 37,
            isBuiltIn: true
        )
        let external4K = NotchBoxScreenInfo(
            id: "ext-4k",
            frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1416),
            safeAreaTop: 0,
            notchWidth: 0,
            menuBarHeight: 24,
            isBuiltIn: false
        )

        // Pointer on built-in notch display -> notchAttached flush to top edge.
        let pNotch = NotchBoxGeometry.computePlacement(
            screens: [builtInNotch, external4K],
            pointerLocation: CGPoint(x: 500, y: 500),
            phase: .expanded,
            panelSize: CGSize(width: 476, height: 276),
            scope: .pointerScreen,
            fallbackStyle: .floatingIsland
        )
        XCTAssertEqual(pNotch.screenID, "builtin-1")
        XCTAssertEqual(pNotch.anchorStyle, .notchAttached)
        XCTAssertEqual(pNotch.frame.maxY, builtInNotch.frame.maxY, accuracy: 1.0)

        // Pointer on external monitor with Floating Island fallback -> pill below menu bar.
        let pIsland = NotchBoxGeometry.computePlacement(
            screens: [builtInNotch, external4K],
            pointerLocation: CGPoint(x: 2000, y: 800),
            phase: .expanded,
            panelSize: CGSize(width: 476, height: 276),
            scope: .pointerScreen,
            fallbackStyle: .floatingIsland
        )
        XCTAssertEqual(pIsland.screenID, "ext-4k")
        XCTAssertEqual(pIsland.anchorStyle, .floatingIsland)
        XCTAssertEqual(pIsland.frame.maxY, external4K.visibleFrame.maxY - NotchBoxGeometry.floatingIslandTopGap, accuracy: 1.0)

        // Pointer on external monitor with Edge Dock fallback -> docked to right edge.
        let pEdge = NotchBoxGeometry.computePlacement(
            screens: [builtInNotch, external4K],
            pointerLocation: CGPoint(x: 2000, y: 800),
            phase: .expanded,
            panelSize: CGSize(width: 476, height: 276),
            scope: .pointerScreen,
            fallbackStyle: .edgeDock
        )
        XCTAssertEqual(pEdge.screenID, "ext-4k")
        XCTAssertEqual(pEdge.anchorStyle, .edgeDock)

        // Scope = builtInNotchOnly ignores pointer on external screen.
        let pBuiltInOnly = NotchBoxGeometry.computePlacement(
            screens: [builtInNotch, external4K],
            pointerLocation: CGPoint(x: 2000, y: 800),
            phase: .hoverPeek,
            panelSize: CGSize(width: 292, height: 38),
            scope: .builtInNotchOnly
        )
        XCTAssertEqual(pBuiltInOnly.screenID, "builtin-1")
        XCTAssertEqual(pBuiltInOnly.anchorStyle, .notchAttached)
    }

    func testFullscreenAutoHideAndOrphanScreenCleanup() {
        let fullscreenExt = NotchBoxScreenInfo(
            id: "ext-fs",
            frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            safeAreaTop: 0,
            isFullscreenActive: true
        )

        // Expanded auto-hides in fullscreen when allowInFullscreen == false.
        let hidden = NotchBoxGeometry.computePlacement(
            screens: [fullscreenExt],
            pointerLocation: CGPoint(x: 500, y: 500),
            phase: .expanded,
            panelSize: CGSize(width: 476, height: 276),
            allowInFullscreen: false,
            activeScreenIDs: ["ext-fs", "disconnected-monitor-2"]
        )
        XCTAssertTrue(hidden.shouldHideForFullscreen)
        XCTAssertEqual(hidden.orphanedScreenIDs, ["disconnected-monitor-2"])

        // CompactHUD still appears transiently even in fullscreen.
        let hudInFS = NotchBoxGeometry.computePlacement(
            screens: [fullscreenExt],
            pointerLocation: CGPoint(x: 500, y: 500),
            phase: .compactHUD,
            panelSize: CGSize(width: 320, height: 50),
            allowInFullscreen: false
        )
        XCTAssertFalse(hudInFS.shouldHideForFullscreen)
    }

    // MARK: - 3. Hybrid Media Bridge Tests

    private final class StubMediaProvider: NotchMediaProvider, @unchecked Sendable {
        let sourceTag: String
        var snapshot: NotchMediaSnapshot?
        var commandResult: Bool
        private(set) var fetchCount = 0
        private(set) var lastCommand: PrivateAPIGuards.MediaRemoteCommand?

        init(sourceTag: String, snapshot: NotchMediaSnapshot?, commandResult: Bool = true) {
            self.sourceTag = sourceTag
            self.snapshot = snapshot
            self.commandResult = commandResult
        }

        func fetchNowPlaying() -> NotchMediaSnapshot? {
            fetchCount += 1
            return snapshot
        }

        func sendCommand(_ command: PrivateAPIGuards.MediaRemoteCommand) -> Bool {
            lastCommand = command
            return commandResult
        }
    }

    func testHybridMediaBridgePrefersAppleEventsAndFallsBackSafely() {
        let appleSnap = NotchMediaSnapshot(title: "Track A", artist: "Artist A", isPlaying: true, source: "apple_events")
        let fallbackSnap = NotchMediaSnapshot(title: "Track B", artist: "Artist B", isPlaying: true, source: "mediaremote_fallback")

        let primary = StubMediaProvider(sourceTag: "apple_events", snapshot: appleSnap, commandResult: true)
        let fallback = StubMediaProvider(sourceTag: "mediaremote_fallback", snapshot: fallbackSnap, commandResult: true)
        let bridge = NotchMediaBridge(primary: primary, fallback: fallback, minRefreshInterval: 1.0)

        // Primary Apple Events wins.
        let first = bridge.fetchNowPlaying(force: false, now: 100.0)
        XCTAssertEqual(first.title, "Track A")
        XCTAssertEqual(primary.fetchCount, 1)
        XCTAssertEqual(fallback.fetchCount, 0)

        // Within throttle window -> served from cache (0 extra queries).
        let cached = bridge.fetchNowPlaying(force: false, now: 100.3)
        XCTAssertEqual(cached.title, "Track A")
        XCTAssertEqual(primary.fetchCount, 1)

        // When primary returns nil (e.g. neither Music nor Spotify running), fallback is used.
        primary.snapshot = nil
        let second = bridge.fetchNowPlaying(force: false, now: 102.0)
        XCTAssertEqual(second.title, "Track B")
        XCTAssertEqual(fallback.fetchCount, 1)

        // Command invalidates cache and routes primary -> fallback.
        primary.commandResult = false
        XCTAssertTrue(bridge.sendCommand(.togglePlayPause))
        XCTAssertEqual(primary.lastCommand, .togglePlayPause)
        XCTAssertEqual(fallback.lastCommand, .togglePlayPause)
    }

    // MARK: - 4. Global Shortcut Routing & Accessibility Fallback Tests

    func testGlobalShortcutMatchingAndAccessibilityFallback() {
        let router = NotchBoxShortcutRouter()

        XCTAssertEqual(router.match(keyCode: 45, modifiers: .controlOption, isOverlayOpen: false), .toggleNotch)
        XCTAssertEqual(router.match(keyCode: 1, modifiers: .controlOption, isOverlayOpen: false), .openShelf)
        XCTAssertEqual(router.match(keyCode: 46, modifiers: .controlOption, isOverlayOpen: false), .openMedia)
        XCTAssertEqual(router.match(keyCode: 31, modifiers: .controlOption, isOverlayOpen: false), .toggleIceBar)
        XCTAssertEqual(router.match(keyCode: 4, modifiers: .controlOption, isOverlayOpen: false), .peekHUD)

        // Escape only matches when overlay is open.
        XCTAssertNil(router.match(keyCode: 53, modifiers: [], isOverlayOpen: false))
        XCTAssertEqual(router.match(keyCode: 53, modifiers: [], isOverlayOpen: true), .escape)

        // Accessibility denied -> returns false cleanly without crashing (fallback to app/menu bar).
        let started = router.startGlobalListening(
            accessibilityCheck: { false },
            isOverlayOpen: { false },
            onAction: { _ in }
        )
        XCTAssertFalse(started)
    }

    // MARK: - 5. 10-Language Localization & Settings Backwards Compatibility

    func testNotchBoxLocalizationCoversAll10Languages() {
        let expectedKeys = Set(L10nNotchBoxTables.table(for: .en).keys)
        XCTAssertGreaterThanOrEqual(expectedKeys.count, 25)
        for lang in ResolvedLanguage.allCases {
            let table = L10nNotchBoxTables.table(for: lang)
            XCTAssertEqual(Set(table.keys), expectedKeys, "Missing or extra keys for language \(lang)")
            for (k, v) in table {
                XCTAssertFalse(v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(lang).\(k)")
            }
        }
    }

    func testShelfSettingsLegacyJSONDecodingCompatibility() throws {
        let legacyJSON = """
        {
          "shakeToOpen": true,
          "notchHoverEnabled": false,
          "edgeDockEnabled": true
        }
        """
        let decoded = try JSONDecoder().decode(ShelfSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decoded.shakeToOpen)
        XCTAssertFalse(decoded.notchHoverEnabled)
        XCTAssertTrue(decoded.edgeDockEnabled)
        XCTAssertEqual(decoded.notchDisplayScope, .pointerScreen)
        XCTAssertEqual(decoded.notchFallbackStyle, .floatingIsland)
        XCTAssertTrue(decoded.notchAutoHideOnFullscreen)
        XCTAssertEqual(decoded.notchHoverDelayMs, 200)
        XCTAssertFalse(decoded.notchPinned)
        XCTAssertTrue(decoded.notchAlwaysShowIdlePill)
        XCTAssertEqual(decoded.notchFavoriteActions, ShelfSettings.defaultFavoriteActions)
    }

    // MARK: - 6. N394 Exact Notch Surface Metrics (GainMesh-Aligned Hardware & Virtual Notch)

    func testHardwareNotchSurfaceMetricsAlignFlushToAuxiliaryCutout() {
        // MacBook Pro 14" (1512x982, safeAreaTop=37, auxLeft=0..662, auxRight=850..1512 -> notchWidth=188)
        let notchRect = CGRect(x: 662, y: 945, width: 188, height: 37)
        let mbp = NotchBoxScreenInfo(
            id: "mbp-14",
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 945),
            safeAreaTop: 37,
            notchWidth: 188,
            notchRect: notchRect,
            menuBarHeight: 37,
            backingScaleFactor: 2.0,
            isBuiltIn: true
        )

        let metrics = NotchBoxGeometry.computeSurfaceMetrics(
            screen: mbp,
            expandedContentSize: CGSize(width: 528, height: 424)
        )

        XCTAssertTrue(metrics.isHardwareNotch)
        // Top edge MUST be flush with screen.frame.maxY (0.0px gap, zero menu-bar clipping)
        XCTAssertEqual(metrics.canvasFrame.maxY, mbp.frame.maxY, accuracy: 0.5)
        // Notch rect preserved to 0px accuracy
        XCTAssertEqual(metrics.notchRect.minX, 662, accuracy: 0.5)
        XCTAssertEqual(metrics.notchRect.maxX, 850, accuracy: 0.5)
        XCTAssertEqual(metrics.notchRect.width, 188, accuracy: 0.5)
        XCTAssertEqual(metrics.notchRect.height, 37, accuracy: 0.5)
        // Hardware notch inset matches safeAreaTop so expanded content starts cleanly below cutout
        XCTAssertEqual(metrics.notchInsetHeight, 37, accuracy: 0.5)
        // Closed notch hugs physical notch width + wings
        XCTAssertEqual(metrics.idleBody.height, 37, accuracy: 0.5)
        XCTAssertGreaterThan(metrics.idleWingBody.width, 188)
        // Canvas centered on exact notch midX (756)
        XCTAssertEqual(metrics.canvasFrame.midX, notchRect.midX, accuracy: 0.5)
    }

    func testExternalMonitorVirtualNotchFlushInMenuBarAndAvoidsStatusItems() {
        let ext = NotchBoxScreenInfo(
            id: "ext-ultrawide",
            frame: CGRect(x: 0, y: 0, width: 3840, height: 1620),
            visibleFrame: CGRect(x: 49, y: 0, width: 3791, height: 1590),
            safeAreaTop: 0,
            notchWidth: 0,
            notchRect: nil,
            menuBarHeight: 30,
            backingScaleFactor: 2.0,
            isBuiltIn: false
        )

        let centered = NotchBoxGeometry.computeSurfaceMetrics(
            screen: ext,
            expandedContentSize: CGSize(width: 528, height: 424),
            statusAreaMinX: 3200
        )

        XCTAssertFalse(centered.isHardwareNotch)
        XCTAssertEqual(centered.canvasFrame.maxY, ext.frame.maxY, accuracy: 0.5)
        XCTAssertEqual(centered.idleBody.height, 30, accuracy: 0.5)
        XCTAssertEqual(centered.notchInsetHeight, 0, accuracy: 0.5)
        XCTAssertEqual(centered.canvasFrame.midX, ext.frame.midX, accuracy: 0.5)

        // When right-side status icons crowd near center, virtual notch shifts left cleanly
        let narrow = NotchBoxScreenInfo(
            id: "ext-narrow",
            frame: CGRect(x: 0, y: 0, width: 1280, height: 800),
            visibleFrame: CGRect(x: 0, y: 0, width: 1280, height: 774),
            safeAreaTop: 0,
            notchWidth: 0,
            notchRect: nil,
            menuBarHeight: 26,
            backingScaleFactor: 1.0,
            isBuiltIn: false
        )
        let shifted = NotchBoxGeometry.computeSurfaceMetrics(
            screen: narrow,
            expandedContentSize: CGSize(width: 480, height: 320),
            statusAreaMinX: 700
        )
        XCTAssertLessThan(shifted.notchRect.maxX, 700)
        XCTAssertEqual(shifted.canvasFrame.maxY, narrow.frame.maxY, accuracy: 0.5)
    }

    func testLiveActivityProgressClampingAndMediaSnapshotFraction() {
        let act = NotchLiveActivity(
            id: "dl-1",
            kind: .download,
            title: "Modiv-2.0.dmg",
            subtitle: "42 MB",
            progress: 1.45
        )
        XCTAssertEqual(act.progress ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(act.kind.iconSymbol, "arrow.down.circle.fill")

        let negAct = NotchLiveActivity(id: "conv-1", kind: .conversion, title: "ZIP", progress: -0.2)
        XCTAssertEqual(negAct.progress ?? -1, 0.0, accuracy: 0.0001)

        let media = NotchMediaSnapshot(
            title: "Focus Track",
            artist: "Modiv",
            isPlaying: true,
            duration: 200,
            elapsed: 50,
            artworkData: Data([0x89, 0x50, 0x4E, 0x47])
        )
        XCTAssertEqual(media.progressFraction, 0.25, accuracy: 0.0001)
        XCTAssertEqual(media.artworkData?.count, 4)
    }
}

final class GlobalShortcutConflictTests: XCTestCase {
    /// Notch box, Quick Surface, and Rectangle snap shortcuts all use ⌃⌥ + key; none may overlap.
    func testControlOptionShortcutsDoNotOverlapWindowSnap() {
        let flags: CGEventFlags = [.maskControl, .maskAlternate]
        let notchKeys: [Int64] = [45, 1, 46, 31, 4]
        let quickKeys: [Int64] = [
            QuickGlobalShortcutMatcher.keyCodeR, QuickGlobalShortcutMatcher.keyCodeP,
            QuickGlobalShortcutMatcher.keyCodeL, QuickGlobalShortcutMatcher.keyCodeSpace,
        ]
        for key in notchKeys + quickKeys {
            XCTAssertNil(WindowSwitcherEngine.resolveGlobalSnapShortcut(keyCode: key, flags: flags), "⌃⌥ keyCode \(key) collides with window snap")
        }
        XCTAssertEqual(Set(notchKeys).intersection(quickKeys).count, 0)
    }
}
