import CoreGraphics
import XCTest
@testable import ModivBrokers

final class QuickSurfaceLogicTests: XCTestCase {
    func testGlobalShortcutMatcherMappings() {
        XCTAssertEqual(
            QuickGlobalShortcutMatcher.match(
                keyCode: QuickGlobalShortcutMatcher.keyCodeR,
                control: true, option: true, command: false, shift: false
            ),
            .openRing
        )
        XCTAssertEqual(
            QuickGlobalShortcutMatcher.match(
                keyCode: QuickGlobalShortcutMatcher.keyCodeP,
                control: true, option: true, command: false, shift: false
            ),
            .openPane
        )
        XCTAssertEqual(
            QuickGlobalShortcutMatcher.match(
                keyCode: QuickGlobalShortcutMatcher.keyCodeL,
                control: true, option: true, command: false, shift: false
            ),
            .openDeck
        )
        XCTAssertEqual(
            QuickGlobalShortcutMatcher.match(
                keyCode: QuickGlobalShortcutMatcher.keyCodeSpace,
                control: true, option: true, command: false, shift: false
            ),
            .openPalette
        )
        // Must not trigger when Command or Shift is held
        XCTAssertNil(
            QuickGlobalShortcutMatcher.match(
                keyCode: QuickGlobalShortcutMatcher.keyCodeR,
                control: true, option: true, command: true, shift: false
            )
        )
        XCTAssertNil(
            QuickGlobalShortcutMatcher.match(
                keyCode: QuickGlobalShortcutMatcher.keyCodeR,
                control: false, option: true, command: false, shift: false
            )
        )
    }

    func testDeckGestureEvaluatorFlickSwipeSpreadAndDismiss() {
        // Horizontal drag left -> nextCard
        XCTAssertEqual(
            MenuBarHubDeckGestureEvaluator.evaluate(
                translation: CGSize(width: -70, height: 6),
                predictedEndTranslation: CGSize(width: -120, height: 8)
            ),
            .nextCard
        )
        // Fast flick right (short distance, high predicted end) -> previousCard
        XCTAssertEqual(
            MenuBarHubDeckGestureEvaluator.evaluate(
                translation: CGSize(width: 28, height: 4),
                predictedEndTranslation: CGSize(width: 110, height: 4)
            ),
            .previousCard
        )
        // Downward pull -> spread
        XCTAssertEqual(
            MenuBarHubDeckGestureEvaluator.evaluate(
                translation: CGSize(width: 5, height: 64),
                predictedEndTranslation: CGSize(width: 5, height: 110)
            ),
            .spread
        )
        // Upward throw -> collapseOrDismiss
        XCTAssertEqual(
            MenuBarHubDeckGestureEvaluator.evaluate(
                translation: CGSize(width: -4, height: -62),
                predictedEndTranslation: CGSize(width: -4, height: -120)
            ),
            .collapseOrDismiss
        )
        // Small jitter -> cancel
        XCTAssertEqual(
            MenuBarHubDeckGestureEvaluator.evaluate(
                translation: CGSize(width: 12, height: 8),
                predictedEndTranslation: CGSize(width: 18, height: 10)
            ),
            .cancel
        )
    }

    func testMenuBarHubStateDockCollapseToggle() {
        var state = MenuBarHubState(style: .pane)
        XCTAssertFalse(state.isDockCollapsed)
        state.toggleDockCollapsed()
        XCTAssertTrue(state.isDockCollapsed)
        state.toggleDockCollapsed()
        XCTAssertFalse(state.isDockCollapsed)
    }

    func testCarbonHotKeyIDsAndControlOptionKeyCodesDoNotCollideBetweenQuickSurfaceAndNotchBox() {
        let quickSurfaceIDs: Set<UInt32> = [1, 2, 3, 4]
        let notchIDs = Set(NotchBoxShortcutRouter.carbonHotKeyIDs.values)
        XCTAssertTrue(quickSurfaceIDs.isDisjoint(with: notchIDs), "Carbon hotkey IDs must be disjoint")
        XCTAssertEqual(notchIDs.count, NotchBoxShortcutRouter.carbonHotKeyIDs.count, "Notch hotkey IDs must be unique")

        let quickKeyCodes: Set<UInt16> = [
            UInt16(QuickGlobalShortcutMatcher.keyCodeR),
            UInt16(QuickGlobalShortcutMatcher.keyCodeP),
            UInt16(QuickGlobalShortcutMatcher.keyCodeL),
            UInt16(QuickGlobalShortcutMatcher.keyCodeSpace)
        ]
        for (action, combo) in NotchBoxShortcutRouter.defaultBindings where action != .escape {
            XCTAssertFalse(
                quickKeyCodes.contains(combo.keyCode),
                "Notch shortcut \(action.rawValue) (\(combo.displayString)) collides with QuickSurface shortcut"
            )
        }
    }
}
