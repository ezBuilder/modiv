import CoreGraphics
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class WindowRound3Tests: XCTestCase {

    // MARK: - 1. Coordinate Conversion & Multi-Monitor Geometry

    func testPrimaryMaxYAndVerticalStackedMonitorConversion() {
        // Put the secondary display at index 0 intentionally to catch screens.first assumptions.
        let upperExternal = DisplayBounds(
            displayID: 2,
            frame: CGRect(x: 0, y: 982, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 0, y: 982, width: 2560, height: 1415),
            backingScaleFactor: 1.0,
            isPrimary: false
        )
        let primaryLaptop = DisplayBounds(
            displayID: 1,
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 58, width: 1512, height: 886),
            backingScaleFactor: 2.0,
            isPrimary: true
        )
        let displays = [upperExternal, primaryLaptop]

        let pMaxY = WindowCoordinateSpace.primaryMaxY(from: displays)
        XCTAssertEqual(pMaxY, 982, accuracy: 0.01)

        // Display above primary must map to negative AX Y coordinates.
        let upperAX = WindowCoordinateSpace.axVisibleFrame(for: upperExternal, allDisplays: displays)
        XCTAssertEqual(upperAX.minY, -1415, accuracy: 0.01)
        XCTAssertEqual(upperAX.height, 1415, accuracy: 0.01)

        let primaryAX = WindowCoordinateSpace.axVisibleFrame(for: primaryLaptop, allDisplays: displays)
        XCTAssertEqual(primaryAX.minY, 38, accuracy: 0.01)
        XCTAssertEqual(primaryAX.height, 886, accuracy: 0.01)

        // Round-trip rect conversion
        let backToAppKit = WindowCoordinateSpace.axToAppKit(rect: upperAX, primaryMaxY: pMaxY)
        XCTAssertEqual(backToAppKit, upperExternal.visibleFrame)

        // Round-trip point conversion
        let axPt = WindowCoordinateSpace.appKitPointToAX(point: CGPoint(x: 500, y: 200), primaryMaxY: pMaxY)
        XCTAssertEqual(axPt.y, 782, accuracy: 0.01)
        XCTAssertEqual(WindowCoordinateSpace.axPointToAppKit(point: axPt, primaryMaxY: pMaxY).y, 200, accuracy: 0.01)
    }

    func testBestDisplayIndexUsesLargestOverlapAndFullFrame() {
        let left = DisplayBounds(
            displayID: 1,
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 60, width: 1440, height: 815),
            isPrimary: true
        )
        let right = DisplayBounds(
            displayID: 2,
            frame: CGRect(x: 1440, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 1440, y: 0, width: 2560, height: 1415),
            isPrimary: false
        )
        let displays = [left, right]

        // Window mostly on right monitor (only 10pt overlapping left) must select index 1.
        let straddling = CGRect(x: 1430, y: 100, width: 800, height: 600)
        XCTAssertEqual(WindowDisplayPlanner.bestDisplayIndex(forAXRect: straddling, in: displays), 1)

        // Window sitting partially above menu bar (center in menu bar band) still resolves to left monitor.
        let underMenuBar = CGRect(x: 100, y: -10, width: 400, height: 40)
        XCTAssertEqual(WindowDisplayPlanner.bestDisplayIndex(forAXRect: underMenuBar, in: displays), 0)
    }

    func testSpatialDisplayOrderingIgnoresArbitraryArrayOrder() {
        let right = DisplayBounds(displayID: 3, frame: CGRect(x: 3000, y: 0, width: 1920, height: 1080))
        let center = DisplayBounds(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), isPrimary: true)
        let left = DisplayBounds(displayID: 2, frame: CGRect(x: -1440, y: 0, width: 1440, height: 900))
        let displays = [right, center, left]

        XCTAssertEqual(WindowDisplayPlanner.spatiallyOrderedIndices(for: displays), [2, 1, 0])
        XCTAssertEqual(WindowDisplayPlanner.adjacentDisplayIndex(from: 2, direction: .next, in: displays), 1)
        XCTAssertEqual(WindowDisplayPlanner.adjacentDisplayIndex(from: 1, direction: .next, in: displays), 0)
        XCTAssertEqual(WindowDisplayPlanner.adjacentDisplayIndex(from: 0, direction: .next, in: displays), 2)
        XCTAssertEqual(WindowDisplayPlanner.adjacentDisplayIndex(from: 2, direction: .previous, in: displays), 0)
    }

    func testProjectRectDoesNotInflateSmallUtilityWindowAndTargetRectClampsGap() {
        let ultrawide = CGRect(x: 0, y: 25, width: 3440, height: 1415)
        let laptop = CGRect(x: 3440, y: 38, width: 1512, height: 944)
        let smallTool = CGRect(x: 100, y: 100, width: 200, height: 150)

        let projected = WindowDisplayPlanner.projectRect(smallTool, fromScreen: ultrawide, toScreen: laptop)
        XCTAssertLessThan(projected.width, 160, "Small window must not be forced to 15% of ultrawide width")
        XCTAssertTrue(laptop.contains(projected))

        // Narrow viewport with maximum gap must still yield positive dimensions.
        let tiny = CGRect(x: 0, y: 0, width: 90, height: 70)
        let left = WindowDisplayPlanner.targetRect(for: "left_third", visibleBounds: tiny, gap: 36)
        XCTAssertGreaterThan(left.width, 0)
        XCTAssertGreaterThan(left.height, 0)

        // Two-pass frame apply should trigger when both moving and resizing.
        XCTAssertTrue(WindowDisplayPlanner.needsTwoPassFrameApply(
            current: CGRect(x: 0, y: 0, width: 800, height: 600),
            target: CGRect(x: 1600, y: 100, width: 1200, height: 900)
        ))
        XCTAssertFalse(WindowDisplayPlanner.needsTwoPassFrameApply(
            current: CGRect(x: 100, y: 100, width: 800, height: 600),
            target: CGRect(x: 100, y: 100, width: 800, height: 600)
        ))
    }

    // MARK: - 2. Switcher Visibility, Ordering, Selection & Ghost Filtering

    func testWindowVisibilityDistinguishesHiddenOtherSpaceAndMinimized() {
        XCTAssertEqual(WindowSwitcherLogic.classifyVisibility(isOnScreen: true, isAppHidden: false, isAXMinimized: false), .onScreen)
        XCTAssertEqual(WindowSwitcherLogic.classifyVisibility(isOnScreen: false, isAppHidden: true, isAXMinimized: false), .hidden)
        XCTAssertEqual(WindowSwitcherLogic.classifyVisibility(isOnScreen: false, isAppHidden: false, isAXMinimized: false), .otherSpace)
        XCTAssertEqual(WindowSwitcherLogic.classifyVisibility(isOnScreen: false, isAppHidden: false, isAXMinimized: true), .minimized)

        // Ghost alpha=0 windows must be excluded.
        XCTAssertFalse(WindowSwitcherLogic.shouldIncludeCGWindow(layer: 0, width: 800, height: 600, alpha: 0.0, ownerName: "Chrome", isRegularApp: true))
        XCTAssertTrue(WindowSwitcherLogic.shouldIncludeCGWindow(layer: 0, width: 800, height: 600, alpha: 1.0, ownerName: "Safari", isRegularApp: true))
    }

    func testOffscreenHelperFilterAndFrameMatching() {
        XCTAssertFalse(WindowSwitcherLogic.isPlausibleOffscreenWindow(isOnScreen: false, title: "", titlesReadable: true))
        XCTAssertTrue(WindowSwitcherLogic.isPlausibleOffscreenWindow(isOnScreen: false, title: "", titlesReadable: false))
        XCTAssertTrue(WindowSwitcherLogic.isPlausibleOffscreenWindow(isOnScreen: true, title: "", titlesReadable: true))
        XCTAssertTrue(WindowSwitcherLogic.isPlausibleOffscreenWindow(isOnScreen: false, title: "Doc", titlesReadable: true))
        let frame = CGRect(x: 10, y: 20, width: 800, height: 600)
        XCTAssertTrue(WindowSwitcherLogic.matchesAnyFrame(frame, in: [frame.offsetBy(dx: 1, dy: -1)]))
        XCTAssertFalse(WindowSwitcherLogic.matchesAnyFrame(frame, in: [frame.offsetBy(dx: 40, dy: 0)]))
        XCTAssertFalse(WindowSwitcherLogic.matchesAnyFrame(frame, in: []))
    }

    func testSwitcherOrderingSelectionWrapAndReconciliation() {
        let items = [
            WindowCandidate(id: 1, pid: 10, bundleID: "a", appName: "MinApp", title: "Doc", visibility: .minimized, zOrderIndex: 0),
            WindowCandidate(id: 2, pid: 20, bundleID: "b", appName: "OtherSpace", title: "Mail", visibility: .otherSpace, zOrderIndex: 1),
            WindowCandidate(id: 3, pid: 30, bundleID: "c", appName: "HiddenApp", title: "Notes", visibility: .hidden, zOrderIndex: 2),
            WindowCandidate(id: 4, pid: 40, bundleID: "d", appName: "BackApp", title: "Web", visibility: .onScreen, zOrderIndex: 3),
            WindowCandidate(id: 5, pid: 50, bundleID: "e", appName: "FrontApp", title: "Code", visibility: .onScreen, zOrderIndex: 4)
        ]

        let sorted = WindowSwitcherLogic.sortWindows(items)
        XCTAssertEqual(sorted.map(\.id), [4, 5, 3, 2, 1])

        // Front app has two windows with another app between them: index 1 must be that other app.
        let interleaved = [
            WindowCandidate(id: 1, pid: 50, bundleID: "e", appName: "Front", title: "A", visibility: .onScreen, zOrderIndex: 0),
            WindowCandidate(id: 2, pid: 40, bundleID: "d", appName: "Prev", title: "B", visibility: .onScreen, zOrderIndex: 1),
            WindowCandidate(id: 3, pid: 50, bundleID: "e", appName: "Front", title: "C", visibility: .onScreen, zOrderIndex: 2)
        ]
        XCTAssertEqual(WindowSwitcherLogic.sortWindows(interleaved).map(\.id), [1, 2, 3])

        // Backward open selects last window, not index 1.
        XCTAssertEqual(WindowSwitcherLogic.initialSelectedIndex(count: 4, backward: false), 1)
        XCTAssertEqual(WindowSwitcherLogic.initialSelectedIndex(count: 4, backward: true), 3)
        XCTAssertEqual(WindowSwitcherLogic.initialSelectedIndex(count: 1, backward: true), 0)
        XCTAssertEqual(WindowSwitcherLogic.initialSelectedIndex(count: 0, backward: false), 0)

        // Wrap-around cycling
        XCTAssertEqual(WindowSwitcherLogic.cycleIndex(current: 0, count: 4, backward: true), 3)
        XCTAssertEqual(WindowSwitcherLogic.cycleIndex(current: 3, count: 4, backward: false), 0)

        // Reconciliation preserves selected ID across list reorder
        XCTAssertEqual(
            WindowSwitcherLogic.reconcileSelectedIndex(previousSelectedID: 42, previousIndex: 1, newIDs: [10, 20, 42, 99]),
            2
        )
        // Clamps when previously selected window disappears
        XCTAssertEqual(
            WindowSwitcherLogic.reconcileSelectedIndex(previousSelectedID: 42, previousIndex: 5, newIDs: [10, 20]),
            1
        )
        XCTAssertEqual(
            WindowSwitcherLogic.reconcileSelectedIndex(previousSelectedID: 42, previousIndex: 2, newIDs: []),
            0
        )

        // Equal-score fuzzy ties rank on-screen ahead of minimized.
        let tied = [
            WindowCandidate(id: 100, pid: 1, bundleID: "x", appName: "Notes", title: "One", visibility: .minimized),
            WindowCandidate(id: 200, pid: 2, bundleID: "x", appName: "Notes", title: "Two", visibility: .onScreen)
        ]
        XCTAssertEqual(WindowSwitcherLogic.filterAndRank(tied, query: "notes").map(\.id), [200, 100])
    }

    // MARK: - 3. 10-Language Window Localization

    func testWindowLocalizationAllTenLanguagesParity() {
        let baseKeys = Set(L10nWindowTables.en.keys)
        XCTAssertGreaterThan(baseKeys.count, 70)

        for lang in ResolvedLanguage.allCases {
            let table = L10nWindowTables.table(for: lang)
            let missing = baseKeys.subtracting(table.keys)
            XCTAssertTrue(missing.isEmpty, "Window L10n \(lang.rawValue) missing: \(missing.sorted())")
            for key in baseKeys {
                let value = L10n.t(key, lang: lang)
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(lang.rawValue).\(key)")
            }
            for preset in WindowBroker.layoutCatalog {
                let title = L10nWindowTables.presetTitle(for: preset.id, lang: lang, fallback: "")
                XCTAssertFalse(title.isEmpty, "Missing preset title for \(preset.id) in \(lang.rawValue)")
            }
            for cat in WindowLayoutCategory.allCases {
                let title = L10nWindowTables.categoryTitle(for: cat.rawValue, lang: lang)
                XCTAssertFalse(title.isEmpty, "Missing category title for \(cat.rawValue) in \(lang.rawValue)")
            }
        }
    }
}
