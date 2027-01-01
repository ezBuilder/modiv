import CoreGraphics
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class MenuBarRound35Tests: XCTestCase {

    // MARK: - Task 2: Barrier vs Toggle Ordering

    func testDividerOrderEvaluation() {
        XCTAssertEqual(MenuBarLogic.evaluateDividerOrder(barrierMinX: 1200, toggleMinX: 1210), .ordered)
        XCTAssertTrue(MenuBarLogic.canSafelyCollapse(order: .ordered))

        XCTAssertEqual(MenuBarLogic.evaluateDividerOrder(barrierMinX: 1210, toggleMinX: 1200), .reversed)
        XCTAssertFalse(MenuBarLogic.canSafelyCollapse(order: .reversed))

        // Overlapping within tolerance treated as reversed (unsafe to collapse)
        XCTAssertEqual(MenuBarLogic.evaluateDividerOrder(barrierMinX: 1200, toggleMinX: 1200.5), .reversed)
        XCTAssertEqual(MenuBarLogic.evaluateDividerOrder(barrierMinX: nil, toggleMinX: 1200), .missingBarrier)
        XCTAssertFalse(MenuBarLogic.canSafelyCollapse(order: .missingBarrier))
        XCTAssertEqual(MenuBarLogic.evaluateDividerOrder(barrierMinX: 1200, toggleMinX: nil), .missingToggle)
        XCTAssertFalse(MenuBarLogic.canSafelyCollapse(order: .missingToggle))
        XCTAssertEqual(MenuBarLogic.evaluateDividerOrder(barrierMinX: .nan, toggleMinX: 1200), .unknown)
        XCTAssertFalse(MenuBarLogic.canSafelyCollapse(order: .unknown))
    }

    // MARK: - Task 3 & 10: Auto-Collapse & Opt-In Hover Logic

    func testAutoCollapseActionDecisions() {
        XCTAssertEqual(
            MenuBarLogic.autoCollapseAction(isSuspended: false, separatorEnabled: true, isCollapsed: false, autoCollapseSeconds: 10),
            .schedule(delaySeconds: 10)
        )
        XCTAssertEqual(
            MenuBarLogic.autoCollapseAction(isSuspended: false, separatorEnabled: true, isCollapsed: false, autoCollapseSeconds: 1),
            .schedule(delaySeconds: MenuBarLogic.minAutoCollapseSeconds)
        )
        XCTAssertEqual(
            MenuBarLogic.autoCollapseAction(isSuspended: false, separatorEnabled: true, isCollapsed: true, autoCollapseSeconds: 10),
            .cancel
        )
        XCTAssertEqual(
            MenuBarLogic.autoCollapseAction(isSuspended: true, separatorEnabled: true, isCollapsed: false, autoCollapseSeconds: 10),
            .cancel
        )
        XCTAssertEqual(
            MenuBarLogic.autoCollapseAction(isSuspended: false, separatorEnabled: false, isCollapsed: false, autoCollapseSeconds: 10),
            .cancel
        )
        XCTAssertEqual(
            MenuBarLogic.autoCollapseAction(isSuspended: false, separatorEnabled: true, isCollapsed: false, autoCollapseSeconds: 0),
            .cancel
        )
    }

    func testAutoCollapseDeferralAndCursorInMenuBar() {
        XCTAssertFalse(MenuBarLogic.shouldDeferAutoCollapse(cursorInMenuBar: false, isMenuOpen: false))
        XCTAssertTrue(MenuBarLogic.shouldDeferAutoCollapse(cursorInMenuBar: true, isMenuOpen: false))
        XCTAssertTrue(MenuBarLogic.shouldDeferAutoCollapse(cursorInMenuBar: false, isMenuOpen: true))

        let frame = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        XCTAssertTrue(MenuBarLogic.isCursorInMenuBar(mouseLocation: CGPoint(x: 2000, y: 1430), screenFrame: frame, menuBarHeight: 28))
        XCTAssertFalse(MenuBarLogic.isCursorInMenuBar(mouseLocation: CGPoint(x: 2000, y: 1200), screenFrame: frame, menuBarHeight: 28))
        XCTAssertFalse(MenuBarLogic.isCursorInMenuBar(mouseLocation: CGPoint(x: 500, y: 1430), screenFrame: frame, menuBarHeight: 28))
    }

    func testHoverToExpandOptInGuard() {
        XCTAssertFalse(MenuBarLogic.shouldTriggerHoverExpand(isSuspended: false, hoverToExpandEnabled: false, separatorEnabled: true, isCollapsed: true, cursorInMenuBar: true))
        XCTAssertTrue(MenuBarLogic.shouldTriggerHoverExpand(isSuspended: false, hoverToExpandEnabled: true, separatorEnabled: true, isCollapsed: true, cursorInMenuBar: true))
        XCTAssertFalse(MenuBarLogic.shouldTriggerHoverExpand(isSuspended: true, hoverToExpandEnabled: true, separatorEnabled: true, isCollapsed: true, cursorInMenuBar: true))
        XCTAssertFalse(MenuBarLogic.shouldTriggerHoverExpand(isSuspended: false, hoverToExpandEnabled: true, separatorEnabled: true, isCollapsed: false, cursorInMenuBar: true))
        XCTAssertFalse(MenuBarLogic.shouldTriggerHoverExpand(isSuspended: false, hoverToExpandEnabled: true, separatorEnabled: true, isCollapsed: true, cursorInMenuBar: false))
    }

    // MARK: - Task 5: Multi-Monitor Filtering & Screen-Relative Coordinates

    func testMultiMonitorFilteringAndLocalCoordinates() {
        let primaryHeight: CGFloat = 982
        let externalFrame = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        let externalBounds = MenuBarScreenBounds(
            appKitFrame: externalFrame,
            primaryScreenHeight: primaryHeight,
            menuBarHeight: 28,
            hasNotch: false,
            notchFrame: CGRect(x: 1512 + 1182, y: 1412, width: 196, height: 28),
            leftSafeWidth: 1182,
            rightSafeWidth: 1182
        )

        // CG top Y for external display taller than primary display is negative
        XCTAssertEqual(externalBounds.cgTopY, 982 - 1440, accuracy: 0.5)

        let onExternal = CGRect(x: 3800, y: externalBounds.cgTopY + 2, width: 28, height: 24)
        let onPrimary = CGRect(x: 1200, y: 2, width: 28, height: 24)
        XCTAssertTrue(MenuBarLogic.belongsToScreen(windowBounds: onExternal, screen: externalBounds))
        XCTAssertFalse(MenuBarLogic.belongsToScreen(windowBounds: onPrimary, screen: externalBounds))

        let local = MenuBarLogic.localX(globalX: onExternal.minX, screenMinX: externalBounds.screenMinX)
        XCTAssertEqual(local, 3800 - 1512, accuracy: 0.5)

        let occupied = MenuBarLogic.computeOccupiedRightWidth(items: [(localX: local, width: 28)], screen: externalBounds)
        XCTAssertEqual(occupied, 2560 - local, accuracy: 0.5)
    }

    func testNotchHiddenAndBarrierPosition() {
        let notchedFrame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let notched = MenuBarScreenBounds(
            appKitFrame: notchedFrame,
            primaryScreenHeight: 982,
            menuBarHeight: 38,
            hasNotch: true,
            notchFrame: CGRect(x: 654, y: 944, width: 204, height: 38),
            leftSafeWidth: 654,
            rightSafeWidth: 654
        )
        XCTAssertTrue(MenuBarLogic.isHiddenBehindNotch(localMinX: 700, width: 28, screen: notched))
        XCTAssertFalse(MenuBarLogic.isHiddenBehindNotch(localMinX: 1200, width: 28, screen: notched))

        XCTAssertEqual(MenuBarLogic.barrierPosition(itemLocalMinX: 1000, barrierLocalMinX: 1100), .leftOfBarrier)
        XCTAssertEqual(MenuBarLogic.barrierPosition(itemLocalMinX: 1200, barrierLocalMinX: 1100), .rightOfBarrier)
        XCTAssertEqual(MenuBarLogic.barrierPosition(itemLocalMinX: 1200, barrierLocalMinX: nil), .unknown)
    }

    // MARK: - Task 6: Owner Attribution

    func testOwnerResolution() {
        let ccByBundle = MenuBarLogic.resolveOwner(
            runningAppName: "Control Center",
            runningAppBundleID: "com.apple.controlcenter",
            windowOwnerName: "Control Center",
            windowTitle: "WiFi"
        )
        XCTAssertEqual(ccByBundle, .systemHost(hostName: "Control Center", itemTitle: "WiFi"))

        let ccByName = MenuBarLogic.resolveOwner(
            runningAppName: nil,
            runningAppBundleID: nil,
            windowOwnerName: "Control Center",
            windowTitle: ""
        )
        XCTAssertEqual(ccByName, .systemHost(hostName: "Control Center", itemTitle: nil))

        let knownApp = MenuBarLogic.resolveOwner(
            runningAppName: "Raycast",
            runningAppBundleID: "com.raycast.macos",
            windowOwnerName: "Raycast",
            windowTitle: ""
        )
        XCTAssertEqual(knownApp, .app(name: "Raycast", bundleID: "com.raycast.macos"))

        let unknownApp = MenuBarLogic.resolveOwner(
            runningAppName: nil,
            runningAppBundleID: nil,
            windowOwnerName: "MysteryHelper",
            windowTitle: ""
        )
        XCTAssertEqual(unknownApp, .unknown(fallbackLabel: "MysteryHelper"))
    }

    // MARK: - Task 7: Tolerant Codable Config

    func testMenuBarOverflowConfigTolerantDecoding() throws {
        // Empty JSON fills all defaults
        let empty = try JSONDecoder().decode(MenuBarOverflowConfig.self, from: Data("{}".utf8))
        XCTAssertFalse(empty.separatorEnabled)
        XCTAssertFalse(empty.isCollapsed)
        XCTAssertTrue(empty.showSecondaryIceBar)
        XCTAssertEqual(empty.autoCollapseSeconds, 10)
        XCTAssertTrue(empty.sectionOverrides.isEmpty)
        XCTAssertFalse(empty.hoverToExpandEnabled)

        // Legacy partial JSON + unknown section enum + negative autoCollapseSeconds
        let legacyJSON = """
        {
          "separatorEnabled": true,
          "autoCollapseSeconds": -5,
          "sectionOverrides": {
            "com.example.a": "hidden",
            "com.example.future": "floating"
          }
        }
        """
        let decoded = try JSONDecoder().decode(MenuBarOverflowConfig.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decoded.separatorEnabled)
        XCTAssertFalse(decoded.isCollapsed)
        XCTAssertTrue(decoded.showSecondaryIceBar)
        XCTAssertEqual(decoded.autoCollapseSeconds, 0)
        XCTAssertFalse(decoded.hoverToExpandEnabled)
        XCTAssertEqual(decoded.sectionOverrides["com.example.a"], .hidden)
        XCTAssertNil(decoded.sectionOverrides["com.example.future"])

        // Round-trip
        let data = try JSONEncoder().encode(decoded)
        let roundTrip = try JSONDecoder().decode(MenuBarOverflowConfig.self, from: data)
        XCTAssertEqual(roundTrip, decoded)
    }

    // MARK: - Task 8: Lifecycle Preserves Saved Config

    func testBrokerLifecyclePreservesConfig() {
        let broker = MenuBarManagerBroker()
        broker.importConfigJSON(#"{"separatorEnabled":true,"isCollapsed":true,"autoCollapseSeconds":15}"#)
        XCTAssertTrue(broker.currentConfig().separatorEnabled)
        XCTAssertTrue(broker.currentConfig().isCollapsed)

        broker.suspend()
        XCTAssertTrue(broker.isCurrentlySuspended())
        // Saved config must remain intact across suspend
        XCTAssertTrue(broker.currentConfig().separatorEnabled)
        XCTAssertTrue(broker.currentConfig().isCollapsed)
        XCTAssertEqual(broker.estimatedMemoryBytes(), 16_384)

        broker.activate()
        XCTAssertFalse(broker.isCurrentlySuspended())
        XCTAssertTrue(broker.currentConfig().separatorEnabled)
        XCTAssertEqual(broker.estimatedMemoryBytes(), 49_152)

        broker.teardown()
        XCTAssertTrue(broker.isCurrentlySuspended())
    }

    // MARK: - Task 9: New Localization Keys Across 10 Languages

    func testRound35LocalizationKeysPresentInAllTenLanguages() {
        let requiredKeys = [
            "shelf.ice.toggle_tooltip",
            "shelf.ice.toggle_accessibility",
            "shelf.ice.cmd_drag_hint",
            "shelf.ice.pos_left",
            "shelf.ice.pos_right",
            "shelf.ice.pos_unknown",
            "shelf.ice.order_reversed_warning",
            "shelf.ice.force_expand",
            "shelf.ice.owner_system",
            "shelf.ice.owner_unknown",
            "shelf.ice.hover_title",
            "shelf.ice.hover_sub",
            "shelf.notch.ice_expanded_note",
            "shelf.notch.ice_item_a11y"
        ]
        for lang in ResolvedLanguage.allCases {
            let table = L10nShelfTables.table(for: lang)
            for key in requiredKeys {
                let value = table[key]
                XCTAssertNotNil(value, "Missing key \(key) for \(lang)")
                XCTAssertFalse(value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true, "Empty key \(key) for \(lang)")
            }
            XCTAssertTrue(table["shelf.notch.ice_item_a11y"]?.contains("%1$@") ?? false, "Missing %1$@ placeholder for \(lang)")
        }
    }
}
