import CoreGraphics
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class ShelfEdgeDockRound88Tests: XCTestCase {
    private let panelSize = CGSize(width: 468, height: 248)

    private func containsEmoji(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x1F300...0x1FAFF).contains(v) || (0x2600...0x27BF).contains(v) {
                return true
            }
        }
        return false
    }

    func testDefaultSettingsKeepEdgeDockDisabledAndDecodeLegacyJSON() throws {
        let defaults = ShelfSettings()
        XCTAssertFalse(defaults.edgeDockEnabled)
        XCTAssertEqual(defaults.edgeDockEdge, .right)
        XCTAssertNil(defaults.edgeDockPreferredScreenID)
        XCTAssertEqual(defaults.edgeDockVerticalFraction, 0.5, accuracy: 0.001)

        let legacyJSON = """
        {
          "shakeToOpen": true,
          "notchHoverEnabled": false,
          "autoClearAfterDrop": true
        }
        """
        let decoded = try JSONDecoder().decode(ShelfSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertFalse(decoded.edgeDockEnabled)
        XCTAssertEqual(decoded.edgeDockEdge, .right)
        XCTAssertNil(decoded.edgeDockPreferredScreenID)
        XCTAssertEqual(decoded.edgeDockVerticalFraction, 0.5, accuracy: 0.001)
    }

    func testDisabledEdgeDockUsesTopCenterNotchPlacement() {
        let main = ShelfScreenBounds(
            id: "display-1",
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 944),
            hasNotch: true
        )
        let placement = ShelfEdgeDockLayout.computeFrame(
            screens: [main],
            panelSize: panelSize,
            preferences: ShelfEdgeDockPreferences(enabled: false, edge: .right)
        )
        XCTAssertFalse(placement.isEdgeDocked)
        XCTAssertNil(placement.edge)
        XCTAssertEqual(placement.screenID, "display-1")
        XCTAssertEqual(placement.frame.midX, main.frame.midX, accuracy: 1.0)
        XCTAssertTrue(main.visibleFrame.contains(placement.frame))
    }

    func testDockLeftAndRightRespectVisibleFrameAndEdgeInset() {
        let main = ShelfScreenBounds(
            id: "display-1",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 72, y: 0, width: 1368, height: 876),
            hasNotch: false
        )

        let left = ShelfEdgeDockLayout.computeFrame(
            screens: [main],
            panelSize: panelSize,
            preferences: ShelfEdgeDockPreferences(enabled: true, edge: .left, verticalFraction: 0.5),
            edgeInset: 10
        )
        XCTAssertTrue(left.isEdgeDocked)
        XCTAssertEqual(left.edge, .left)
        XCTAssertEqual(left.frame.minX, main.visibleFrame.minX + 10, accuracy: 1.0)
        XCTAssertTrue(main.visibleFrame.contains(left.frame))

        let right = ShelfEdgeDockLayout.computeFrame(
            screens: [main],
            panelSize: panelSize,
            preferences: ShelfEdgeDockPreferences(enabled: true, edge: .right, verticalFraction: 0.5),
            edgeInset: 10
        )
        XCTAssertTrue(right.isEdgeDocked)
        XCTAssertEqual(right.edge, .right)
        XCTAssertEqual(right.frame.maxX, main.visibleFrame.maxX - 10, accuracy: 1.0)
        XCTAssertTrue(main.visibleFrame.contains(right.frame))
    }

    func testVerticalFractionClampingAndInvalidValues() {
        let main = ShelfScreenBounds(
            id: "display-1",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 836)
        )

        let bottom = ShelfEdgeDockLayout.computeFrame(
            screens: [main],
            panelSize: panelSize,
            preferences: ShelfEdgeDockPreferences(enabled: true, edge: .right, verticalFraction: -2.0),
            edgeInset: 10
        )
        XCTAssertEqual(bottom.frame.minY, main.visibleFrame.minY + 10, accuracy: 1.0)

        let top = ShelfEdgeDockLayout.computeFrame(
            screens: [main],
            panelSize: panelSize,
            preferences: ShelfEdgeDockPreferences(enabled: true, edge: .right, verticalFraction: 3.5),
            edgeInset: 10
        )
        XCTAssertEqual(top.frame.maxY, main.visibleFrame.maxY - 10, accuracy: 1.0)

        XCTAssertEqual(ShelfEdgeDockLayout.clampVerticalFraction(.nan), 0.5, accuracy: 0.001)
        XCTAssertEqual(ShelfEdgeDockLayout.clampVerticalFraction(.infinity), 0.5, accuracy: 0.001)
    }

    func testMultiMonitorPlacementAndDisconnectFallbackNeverLeaveOffScreen() {
        let primary = ShelfScreenBounds(
            id: "display-primary",
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 944),
            hasNotch: true
        )
        let leftExternal = ShelfScreenBounds(
            id: "display-ext-left",
            frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
            visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055),
            hasNotch: false
        )

        let prefs = ShelfEdgeDockPreferences(
            enabled: true,
            edge: .left,
            preferredScreenID: "display-ext-left",
            verticalFraction: 0.6
        )

        let onExternal = ShelfEdgeDockLayout.computeFrame(
            screens: [primary, leftExternal],
            panelSize: panelSize,
            preferences: prefs,
            fallbackScreenID: primary.id
        )
        XCTAssertFalse(onExternal.didFallbackScreen)
        XCTAssertEqual(onExternal.screenID, "display-ext-left")
        XCTAssertTrue(leftExternal.visibleFrame.contains(onExternal.frame))

        // Simulate unplugging the external display
        let afterDisconnect = ShelfEdgeDockLayout.computeFrame(
            screens: [primary],
            panelSize: panelSize,
            preferences: prefs,
            fallbackScreenID: primary.id
        )
        XCTAssertTrue(afterDisconnect.didFallbackScreen)
        XCTAssertEqual(afterDisconnect.screenID, "display-primary")
        XCTAssertTrue(primary.visibleFrame.contains(afterDisconnect.frame))
    }

    func testTinyDisplayAndEmptyScreensAreClampedSafely() {
        let tiny = ShelfScreenBounds(
            id: "display-tiny",
            frame: CGRect(x: 0, y: 0, width: 320, height: 220),
            visibleFrame: CGRect(x: 0, y: 0, width: 320, height: 200)
        )
        let tinyPlacement = ShelfEdgeDockLayout.computeFrame(
            screens: [tiny],
            panelSize: panelSize,
            preferences: ShelfEdgeDockPreferences(enabled: true, edge: .right)
        )
        XCTAssertTrue(tiny.visibleFrame.contains(tinyPlacement.frame))
        XCTAssertLessThanOrEqual(tinyPlacement.frame.width, tiny.visibleFrame.width)
        XCTAssertLessThanOrEqual(tinyPlacement.frame.height, tiny.visibleFrame.height)

        let emptyPlacement = ShelfEdgeDockLayout.computeFrame(
            screens: [],
            panelSize: panelSize,
            preferences: ShelfEdgeDockPreferences(enabled: true, edge: .left)
        )
        XCTAssertNil(emptyPlacement.screenID)
        XCTAssertEqual(emptyPlacement.frame.origin, .zero)
    }

    func testMultiShelfStackOffsetsStayInsideVisibleBounds() {
        let main = ShelfScreenBounds(
            id: "display-1",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 876)
        )
        let prefs = ShelfEdgeDockPreferences(enabled: true, edge: .right, verticalFraction: 1.0)
        let first = ShelfEdgeDockLayout.computeFrame(
            screens: [main],
            panelSize: panelSize,
            preferences: prefs,
            activeShelfIndex: 0,
            activeShelfCount: 3
        )
        let third = ShelfEdgeDockLayout.computeFrame(
            screens: [main],
            panelSize: panelSize,
            preferences: prefs,
            activeShelfIndex: 2,
            activeShelfCount: 3
        )
        XCTAssertTrue(main.visibleFrame.contains(first.frame))
        XCTAssertTrue(main.visibleFrame.contains(third.frame))
        XCTAssertLessThan(third.frame.minY, first.frame.minY)
    }

    func testEdgeDockLocalizationParityAcrossTenLanguagesAndNoEmoji() {
        let baseKeys = Set(L10nShelfEdgeDockTables.table(for: .en).keys)
        XCTAssertGreaterThanOrEqual(baseKeys.count, 10)
        for key in baseKeys {
            XCTAssertTrue(key.hasPrefix("shelf.edge_dock."), "Invalid key prefix: \(key)")
        }

        for lang in ResolvedLanguage.allCases {
            let table = L10nShelfEdgeDockTables.table(for: lang)
            XCTAssertEqual(Set(table.keys), baseKeys, "Key mismatch for \(lang.rawValue)")
            for key in baseKeys {
                let value = L10n.t(key, lang: lang)
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                XCTAssertFalse(containsEmoji(value), "Emoji forbidden in \(lang.rawValue).\(key)")
            }
        }
    }
}
