import Foundation
import XCTest
@testable import ModivBrokers

final class MenuBarHubLogicTests: XCTestCase {

    private func sampleIcons() -> [MenuBarHubIconItem] {
        [
            MenuBarHubIconItem(bundleID: "com.google.Chrome", name: "Google Chrome", pid: 101),
            MenuBarHubIconItem(bundleID: "com.apple.ActivityMonitor", name: "Activity Monitor", pid: 102),
            MenuBarHubIconItem(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code", pid: 103),
            MenuBarHubIconItem(bundleID: "com.example.chrome.ko", name: "크롬", pid: 104),
            MenuBarHubIconItem(bundleID: "com.example.kakao", name: "카카오톡", pid: 105),
            MenuBarHubIconItem(bundleID: "app.ezbuilder.modiv", name: "모디브", pid: 106)
        ]
    }

    // MARK: - 1. Defaults & Suit Mapping

    func testDefaultsAndSixSuitsMapping() {
        let state = MenuBarHubState()
        XCTAssertEqual(state.style, .pane)
        XCTAssertNil(state.focusedSuit)
        XCTAssertFalse(state.isSpread)
        XCTAssertEqual(state.query, "")
        XCTAssertEqual(state.selectedIconIndex, 0)
        XCTAssertEqual(MenuBarHubSuit.allCases, [.icons, .memory, .cpu, .storage, .network, .privacy])
        XCTAssertEqual(MenuBarHubSuit.allCases.count, 6)

        XCTAssertEqual(MenuBarHubSuit.from(shortcutNumber: 1), .icons)
        XCTAssertEqual(MenuBarHubSuit.from(shortcutNumber: 2), .memory)
        XCTAssertEqual(MenuBarHubSuit.from(shortcutNumber: 3), .cpu)
        XCTAssertEqual(MenuBarHubSuit.from(shortcutNumber: 4), .storage)
        XCTAssertEqual(MenuBarHubSuit.from(shortcutNumber: 5), .network)
        XCTAssertEqual(MenuBarHubSuit.from(shortcutNumber: 6), .privacy)
        XCTAssertNil(MenuBarHubSuit.from(shortcutNumber: 0))
        XCTAssertNil(MenuBarHubSuit.from(shortcutNumber: 7))
    }

    // MARK: - 2. Icon Search (English Substring, Initials, Korean Choseong)

    func testEnglishSubstringSearch() {
        let icons = sampleIcons()
        let chromeMatches = MenuBarHubSearch.filter(icons, query: "chr")
        XCTAssertTrue(chromeMatches.contains(where: { $0.bundleID == "com.google.Chrome" }))

        let monitorMatches = MenuBarHubSearch.filter(icons, query: "MONITOR")
        XCTAssertEqual(monitorMatches.map(\.bundleID), ["com.apple.ActivityMonitor"])
    }

    func testEnglishInitialsSearch() {
        let icons = sampleIcons()
        XCTAssertEqual(MenuBarHubSearch.englishInitials(of: "Activity Monitor"), "am")
        XCTAssertEqual(MenuBarHubSearch.englishInitials(of: "Visual Studio Code"), "vsc")

        let amMatches = MenuBarHubSearch.filter(icons, query: "am")
        XCTAssertEqual(amMatches.map(\.bundleID), ["com.apple.ActivityMonitor"])

        let vscMatches = MenuBarHubSearch.filter(icons, query: "vsc")
        XCTAssertEqual(vscMatches.map(\.bundleID), ["com.microsoft.VSCode"])
    }

    func testKoreanChoseongSearch() {
        let icons = sampleIcons()
        XCTAssertEqual(MenuBarHubSearch.hangulChoseong(of: "크롬"), "ㅋㄹ")
        XCTAssertEqual(MenuBarHubSearch.hangulChoseong(of: "구글 크롬"), "ㄱㄱㅋㄹ")
        XCTAssertTrue(MenuBarHubSearch.isHangulChoseongQuery("ㅋㄹ"))
        XCTAssertFalse(MenuBarHubSearch.isHangulChoseongQuery("크롬"))

        let chromeKo = MenuBarHubSearch.filter(icons, query: "ㅋㄹ")
        XCTAssertEqual(chromeKo.map(\.name), ["크롬"])

        let kakao = MenuBarHubSearch.filter(icons, query: "ㅋㅋㅇ")
        XCTAssertEqual(kakao.map(\.name), ["카카오톡"])

        let modiv = MenuBarHubSearch.filter(icons, query: "ㅁㄷㅂ")
        XCTAssertEqual(modiv.map(\.name), ["모디브"])
    }

    // MARK: - 3. Pane Mode Keyboard Transitions

    func testPaneKeyboardNumberTabSpaceAndThreeStageEscape() {
        var state = MenuBarHubState(style: .pane)

        // Number keys 1..6
        XCTAssertEqual(state.handleKeyAction(.number(2)), .handled)
        XCTAssertEqual(state.focusedSuit, .memory)
        XCTAssertEqual(state.handleKeyAction(.number(6)), .handled)
        XCTAssertEqual(state.focusedSuit, .privacy)
        XCTAssertEqual(state.handleKeyAction(.number(1)), .handled)
        XCTAssertNil(state.focusedSuit)

        // Tab & Shift+Tab
        XCTAssertEqual(state.handleKeyAction(.tab(reverse: false)), .handled)
        XCTAssertEqual(state.focusedSuit, .memory)
        XCTAssertEqual(state.handleKeyAction(.tab(reverse: false)), .handled)
        XCTAssertEqual(state.focusedSuit, .cpu)
        XCTAssertEqual(state.handleKeyAction(.tab(reverse: true)), .handled)
        XCTAssertEqual(state.focusedSuit, .memory)

        // Space clears focus in Pane mode
        XCTAssertEqual(state.handleKeyAction(.space), .handled)
        XCTAssertNil(state.focusedSuit)

        // 3-stage Escape in Pane: (1) clear query -> (2) clear focus -> (3) requestClose
        state.focusedSuit = .storage
        state.query = "am"
        XCTAssertEqual(state.handleKeyAction(.escape), .handled)
        XCTAssertEqual(state.query, "")
        XCTAssertEqual(state.focusedSuit, .storage)

        XCTAssertEqual(state.handleKeyAction(.escape), .handled)
        XCTAssertNil(state.focusedSuit)

        XCTAssertEqual(state.handleKeyAction(.escape), .requestClose)
    }

    // MARK: - 4. Deck Mode Keyboard Transitions

    func testDeckKeyboardNumberTabSpaceAndThreeStageEscape() {
        var state = MenuBarHubState(style: .deck)
        XCTAssertEqual(state.frontSuit, .icons)

        // Space toggles spread
        XCTAssertEqual(state.handleKeyAction(.space), .handled)
        XCTAssertTrue(state.isSpread)

        // Number key brings suit to front and collapses spread
        XCTAssertEqual(state.handleKeyAction(.number(4)), .handled)
        XCTAssertEqual(state.frontSuit, .storage)
        XCTAssertFalse(state.isSpread)

        // Tab / Shift+Tab rotates cardOrder
        let orderBeforeTab = state.cardOrder
        XCTAssertEqual(state.handleKeyAction(.tab(reverse: false)), .handled)
        XCTAssertEqual(state.frontSuit, orderBeforeTab[1])
        XCTAssertEqual(state.handleKeyAction(.tab(reverse: true)), .handled)
        XCTAssertEqual(state.frontSuit, orderBeforeTab[0])

        // 3-stage Escape in Deck: (1) clear query -> (2) collapse spread -> (3) requestClose
        state.isSpread = true
        state.query = "ㅋㄹ"
        XCTAssertEqual(state.handleKeyAction(.escape), .handled)
        XCTAssertEqual(state.query, "")
        XCTAssertTrue(state.isSpread)

        XCTAssertEqual(state.handleKeyAction(.escape), .handled)
        XCTAssertFalse(state.isSpread)

        XCTAssertEqual(state.handleKeyAction(.escape), .requestClose)
    }

    // MARK: - 5. Typing, Backspace, Arrows & Submit

    func testTypingBackspaceArrowsAndSubmit() {
        var state = MenuBarHubState(style: .deck)
        state.selectSuit(.cpu)
        state.isSpread = true

        // Typing switches Deck to .icons, collapses spread, and accumulates query
        XCTAssertEqual(state.handleKeyAction(.typeCharacter("a"), visibleIconCount: 3), .handled)
        XCTAssertEqual(state.handleKeyAction(.typeCharacter("m"), visibleIconCount: 3), .handled)
        XCTAssertEqual(state.query, "am")
        XCTAssertEqual(state.frontSuit, .icons)
        XCTAssertFalse(state.isSpread)
        XCTAssertEqual(state.selectedIconIndex, 0)

        // Arrow navigation wraps across visible icons
        XCTAssertEqual(state.handleKeyAction(.arrow(.right), visibleIconCount: 3), .handled)
        XCTAssertEqual(state.selectedIconIndex, 1)
        XCTAssertEqual(state.handleKeyAction(.arrow(.left), visibleIconCount: 3), .handled)
        XCTAssertEqual(state.selectedIconIndex, 0)
        XCTAssertEqual(state.handleKeyAction(.arrow(.left), visibleIconCount: 3), .handled)
        XCTAssertEqual(state.selectedIconIndex, 2)

        // Submit activates selected icon
        XCTAssertEqual(state.handleKeyAction(.submit, visibleIconCount: 3), .activateSelectedIcon)

        // Backspace trims query and resets selection
        XCTAssertEqual(state.handleKeyAction(.backspace, visibleIconCount: 3), .handled)
        XCTAssertEqual(state.query, "a")
        XCTAssertEqual(state.selectedIconIndex, 0)
    }

    // MARK: - 6. Drag Reorder & Promote to Menu Bar

    func testIconDragReorderAndPromoteToMenuBar() {
        let icons = sampleIcons()
        var state = MenuBarHubState(style: .pane)
        state.syncOrderedBundleIDs(with: icons)

        XCTAssertEqual(state.orderedBundleIDs.first, "com.google.Chrome")
        XCTAssertEqual(state.orderedBundleIDs[2], "com.microsoft.VSCode")

        // Drag index 2 -> index 0
        state.reorderIcon(from: 2, to: 0)
        XCTAssertEqual(state.orderedBundleIDs[0], "com.microsoft.VSCode")
        XCTAssertEqual(state.orderedBundleIDs[1], "com.google.Chrome")
        XCTAssertEqual(state.orderedBundleIDs[2], "com.apple.ActivityMonitor")

        // Out-of-bounds reorder is safely ignored
        let snapshot = state.orderedBundleIDs
        state.reorderIcon(from: 99, to: 0)
        XCTAssertEqual(state.orderedBundleIDs, snapshot)

        // Ordered items reflect user drag order
        let ordered = state.orderedAndFilteredIcons(from: icons)
        XCTAssertEqual(ordered.first?.bundleID, "com.microsoft.VSCode")

        // Promote to menu bar removes from tray order and filtered list
        state.selectedIconIndex = state.orderedBundleIDs.count - 1
        XCTAssertTrue(state.promoteToMenuBar(bundleID: "com.microsoft.VSCode"))
        XCTAssertFalse(state.orderedBundleIDs.contains("com.microsoft.VSCode"))
        XCTAssertTrue(state.promotedBundleIDs.contains("com.microsoft.VSCode"))
        XCTAssertFalse(state.orderedAndFilteredIcons(from: icons).contains(where: { $0.bundleID == "com.microsoft.VSCode" }))
        XCTAssertLessThan(state.selectedIconIndex, state.orderedBundleIDs.count)

        // Empty bundleID cannot be promoted
        XCTAssertFalse(state.promoteToMenuBar(bundleID: "   "))
    }

    // MARK: - 7. Popover Search, Keyboard Selection & Module Prioritization

    func testPopoverSearchMatchesKoreanChoseongEnglishAndKeywords() {
        let capture = MenuBarPopoverSearchEntry(
            id: "action.capture",
            title: "영역 캡처",
            keywords: "capture screenshot 영역 캡처"
        )
        let display = MenuBarPopoverSearchEntry(
            id: "module.display",
            title: "디스플레이 DDC",
            keywords: "display monitor 밝기"
        )

        XCTAssertTrue(MenuBarPopoverLogic.matches(capture, query: ""))
        XCTAssertTrue(MenuBarPopoverLogic.matches(capture, query: "   "))
        XCTAssertTrue(MenuBarPopoverLogic.matches(capture, query: "캡처"))
        XCTAssertTrue(MenuBarPopoverLogic.matches(capture, query: "ㅋㅊ"))
        XCTAssertTrue(MenuBarPopoverLogic.matches(capture, query: "screen"))
        XCTAssertFalse(MenuBarPopoverLogic.matches(capture, query: "밝기"))

        XCTAssertTrue(MenuBarPopoverLogic.matches(display, query: "ddc"))
        XCTAssertTrue(MenuBarPopoverLogic.matches(display, query: "ㄷㅅ"))
        XCTAssertTrue(MenuBarPopoverLogic.matches(display, query: "밝기"))
    }

    func testPopoverKeyboardSelectionWrapsAndHandlesEmptyList() {
        XCTAssertNil(MenuBarPopoverLogic.moveSelection(current: nil, delta: 1, count: 0))
        XCTAssertNil(MenuBarPopoverLogic.moveSelection(current: 0, delta: -1, count: 0))

        // Starting from nil: down picks first (0), up picks last (count - 1)
        XCTAssertEqual(MenuBarPopoverLogic.moveSelection(current: nil, delta: 1, count: 4), 0)
        XCTAssertEqual(MenuBarPopoverLogic.moveSelection(current: nil, delta: -1, count: 4), 3)

        // Wrap forward and backward
        XCTAssertEqual(MenuBarPopoverLogic.moveSelection(current: 3, delta: 1, count: 4), 0)
        XCTAssertEqual(MenuBarPopoverLogic.moveSelection(current: 0, delta: -1, count: 4), 3)
        XCTAssertEqual(MenuBarPopoverLogic.moveSelection(current: 1, delta: 1, count: 4), 2)
    }

    func testPopoverPrioritizeModuleIDsOrdersPinnedRecentFavoriteAndDeduplicates() {
        let prioritized = MenuBarPopoverLogic.prioritizeModuleIDs(
            allIDs: ["clipboard", "capture", "display", "cleaner", "mxmouse"],
            pinnedIDs: ["mxmouse", "unknown_id", "display"],
            recentID: "cleaner",
            favoriteIDs: ["capture", "mxmouse"]
        )

        XCTAssertEqual(prioritized.map(\.id), ["mxmouse", "display", "cleaner", "capture", "clipboard"])
        XCTAssertEqual(prioritized[0].badge, .pinned)
        XCTAssertEqual(prioritized[1].badge, .pinned)
        XCTAssertEqual(prioritized[2].badge, .recent)
        XCTAssertEqual(prioritized[3].badge, .none)
        XCTAssertEqual(prioritized[4].badge, .none)

        // Recent that is already pinned keeps .pinned and is not duplicated
        let pinnedRecent = MenuBarPopoverLogic.prioritizeModuleIDs(
            allIDs: ["mxmouse", "clipboard"],
            pinnedIDs: ["mxmouse"],
            recentID: "mxmouse",
            favoriteIDs: []
        )
        XCTAssertEqual(pinnedRecent.map(\.id), ["mxmouse", "clipboard"])
        XCTAssertEqual(pinnedRecent[0].badge, .pinned)
    }
}
