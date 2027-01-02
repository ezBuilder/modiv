import CoreGraphics
import Foundation
import XCTest
@testable import ModivBrokers

final class FloatingPanelGeometryTests: XCTestCase {

    func testFloatingPanelPolicyContracts() {
        // Action Ring: freely movable, non-resizable, key-capable
        XCTAssertTrue(FloatingPanelPolicy.actionRing.isMovable)
        XCTAssertTrue(FloatingPanelPolicy.actionRing.isMovableByWindowBackground)
        XCTAssertFalse(FloatingPanelPolicy.actionRing.isResizable)
        XCTAssertTrue(FloatingPanelPolicy.actionRing.canBecomeKey)

        // Pane: freely movable, resizable, key-capable, activates app
        XCTAssertTrue(FloatingPanelPolicy.pane.isMovable)
        XCTAssertTrue(FloatingPanelPolicy.pane.isMovableByWindowBackground)
        XCTAssertTrue(FloatingPanelPolicy.pane.isResizable)
        XCTAssertTrue(FloatingPanelPolicy.pane.canBecomeKey)
        XCTAssertTrue(FloatingPanelPolicy.pane.activatesAppOnShow)
        XCTAssertLessThanOrEqual(FloatingPanelPolicy.pane.minSize.width, FloatingPanelPolicy.pane.maxSize.width)
        XCTAssertLessThanOrEqual(FloatingPanelPolicy.pane.minSize.height, FloatingPanelPolicy.pane.maxSize.height)

        // Deck: freely movable, resizable, immediately key-capable
        XCTAssertTrue(FloatingPanelPolicy.deck.isMovable)
        XCTAssertTrue(FloatingPanelPolicy.deck.isMovableByWindowBackground)
        XCTAssertTrue(FloatingPanelPolicy.deck.isResizable)
        XCTAssertTrue(FloatingPanelPolicy.deck.canBecomeKey)
        XCTAssertTrue(FloatingPanelPolicy.deck.activatesAppOnShow)

        // Notch expanded vs passive
        XCTAssertTrue(FloatingPanelPolicy.notchExpanded.canBecomeKey)
        XCTAssertTrue(FloatingPanelPolicy.notchExpanded.activatesAppOnShow)
        XCTAssertFalse(FloatingPanelPolicy.notchPassive.canBecomeKey)
        XCTAssertFalse(FloatingPanelPolicy.notchPassive.activatesAppOnShow)
    }

    func testPixelAlignedFor1xAnd2xBackingScales() {
        let raw = CGRect(x: 10.3, y: 20.7, width: 344.2, height: 344.8)

        let aligned1x = FloatingPanelGeometry.pixelAligned(raw, scale: 1.0)
        XCTAssertEqual(aligned1x.origin.x, 10.0, accuracy: 0.001)
        XCTAssertEqual(aligned1x.origin.y, 21.0, accuracy: 0.001)
        XCTAssertEqual(aligned1x.size.width, 344.0, accuracy: 0.001)
        XCTAssertEqual(aligned1x.size.height, 345.0, accuracy: 0.001)

        let aligned2x = FloatingPanelGeometry.pixelAligned(raw, scale: 2.0)
        XCTAssertEqual(aligned2x.origin.x, 10.5, accuracy: 0.001)
        XCTAssertEqual(aligned2x.origin.y, 20.5, accuracy: 0.001)
        XCTAssertEqual(aligned2x.size.width, 344.0, accuracy: 0.001)
        XCTAssertEqual(aligned2x.size.height, 345.0, accuracy: 0.001)
    }

    func testClampFrameRecoversOffScreenAndMultiMonitorNegativeCoords() {
        // External monitor positioned to the left of main display (negative X)
        let leftMonitor = CGRect(x: -1920, y: 0, width: 1920, height: 1055)
        let offScreenFrame = CGRect(x: -2400, y: -300, width: 600, height: 556)
        let clamped = FloatingPanelGeometry.clampFrame(
            offScreenFrame,
            to: leftMonitor,
            margin: 12,
            minSize: FloatingPanelPolicy.pane.minSize,
            maxSize: FloatingPanelPolicy.pane.maxSize,
            scale: 1.0
        )
        XCTAssertGreaterThanOrEqual(clamped.minX, leftMonitor.minX + 12)
        XCTAssertGreaterThanOrEqual(clamped.minY, leftMonitor.minY + 12)
        XCTAssertLessThanOrEqual(clamped.maxX, leftMonitor.maxX - 12)
        XCTAssertLessThanOrEqual(clamped.maxY, leftMonitor.maxY - 12)
        XCTAssertEqual(clamped.width, 600, accuracy: 0.5)
        XCTAssertEqual(clamped.height, 556, accuracy: 0.5)

        // Oversized window on a small display shrinks to fit visibleFrame
        let smallScreen = CGRect(x: 0, y: 0, width: 800, height: 600)
        let huge = CGRect(x: 100, y: 100, width: 1200, height: 900)
        let fitted = FloatingPanelGeometry.clampFrame(huge, to: smallScreen, margin: 16, scale: 2.0)
        XCTAssertLessThanOrEqual(fitted.width, smallScreen.width - 32)
        XCTAssertLessThanOrEqual(fitted.height, smallScreen.height - 32)
        XCTAssertGreaterThanOrEqual(fitted.minX, smallScreen.minX + 16)
        XCTAssertGreaterThanOrEqual(fitted.minY, smallScreen.minY + 16)
    }

    func testPerScreenFrameStorePersistenceAndOffScreenClamping() {
        let suiteName = "modiv.test.panelstore.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create ephemeral UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = FloatingPanelFrameStore(defaults: defaults)
        let mainScreen = FloatingScreenDescriptor(
            id: "display-1",
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 0, y: 40, width: 2560, height: 1370),
            backingScaleFactor: 2.0
        )
        let smallScreen = FloatingScreenDescriptor(
            id: "display-1",
            frame: CGRect(x: 0, y: 0, width: 1280, height: 800),
            visibleFrame: CGRect(x: 0, y: 40, width: 1280, height: 730),
            backingScaleFactor: 1.0
        )
        let secondScreen = FloatingScreenDescriptor(
            id: "display-2",
            frame: CGRect(x: 2560, y: 0, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 2560, y: 0, width: 1920, height: 1055),
            backingScaleFactor: 1.0
        )

        // Save distinct positions for Ring on display-1 and display-2
        let ringFrame1 = CGRect(x: 1900, y: 900, width: 344, height: 344)
        let ringFrame2 = CGRect(x: 3100, y: 400, width: 344, height: 344)
        store.save(frame: ringFrame1, surface: .actionRing, screenID: mainScreen.id)
        store.save(frame: ringFrame2, surface: .actionRing, screenID: secondScreen.id)

        let loaded1 = store.loadClamped(surface: .actionRing, screen: mainScreen, margin: 12)
        let loaded2 = store.loadClamped(surface: .actionRing, screen: secondScreen, margin: 12)
        XCTAssertEqual(loaded1, ringFrame1)
        XCTAssertEqual(loaded2, ringFrame2)

        // If display-1 resolution shrinks, saved frame is safely clamped back inside visibleFrame
        let recovered = store.loadClamped(surface: .actionRing, screen: smallScreen, margin: 12)
        XCTAssertNotNil(recovered)
        if let r = recovered {
            XCTAssertLessThanOrEqual(r.maxX, smallScreen.visibleFrame.maxX - 12)
            XCTAssertLessThanOrEqual(r.maxY, smallScreen.visibleFrame.maxY - 12)
            XCTAssertGreaterThanOrEqual(r.minX, smallScreen.visibleFrame.minX + 12)
            XCTAssertGreaterThanOrEqual(r.minY, smallScreen.visibleFrame.minY + 12)
        }

        store.clear(surface: .actionRing, screenID: mainScreen.id)
        XCTAssertNil(store.loadRaw(surface: .actionRing, screenID: mainScreen.id))
    }

    func testActionRingShadowPaddingInvariant() {
        let padding = ActionRingGeometry.panelDiameter - ActionRingGeometry.outerRingDiameter
        XCTAssertGreaterThanOrEqual(padding, 32, "Action Ring panel must leave enough shadow padding to prevent edge clipping")
    }
}
