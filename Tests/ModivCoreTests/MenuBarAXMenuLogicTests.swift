import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import XCTest
@testable import ModivBrokers

final class MenuBarAXMenuLogicTests: XCTestCase {

    // MARK: - Test Doubles for Pure AX Menu Parsing

    private struct FakeAXNode: MenuBarAXReadableNode {
        let axRole: String?
        let axTitle: String?
        let axEnabled: Bool
        let axHasMarkChar: Bool
        let axChildren: [FakeAXNode]
        var rawAXElement: AXUIElement? { nil }

        static func menu(_ items: [FakeAXNode]) -> FakeAXNode {
            FakeAXNode(
                axRole: kAXMenuRole,
                axTitle: nil,
                axEnabled: true,
                axHasMarkChar: false,
                axChildren: items
            )
        }

        static func item(
            _ title: String,
            enabled: Bool = true,
            checked: Bool = false,
            submenu: [FakeAXNode]? = nil
        ) -> FakeAXNode {
            let children = submenu.map { [FakeAXNode.menu($0)] } ?? []
            return FakeAXNode(
                axRole: kAXMenuItemRole,
                axTitle: title,
                axEnabled: enabled,
                axHasMarkChar: checked,
                axChildren: children
            )
        }

        static func separator() -> FakeAXNode {
            FakeAXNode(
                axRole: kAXMenuItemRole,
                axTitle: "",
                axEnabled: false,
                axHasMarkChar: false,
                axChildren: []
            )
        }

        static func extrasItem(menuItems: [FakeAXNode]) -> FakeAXNode {
            FakeAXNode(
                axRole: "AXMenuBarItem",
                axTitle: "Status",
                axEnabled: true,
                axHasMarkChar: false,
                axChildren: [.menu(menuItems)]
            )
        }
    }

    // MARK: - 1. AX Menu Parser Limits & Filtering Tests

    func testMenuParserEnforcesMaxDepthThree() {
        // Depth 0 -> Depth 1 -> Depth 2 -> Depth 3 -> Depth 4 (must be cut off)
        let depth4Leaf = FakeAXNode.item("Depth4-Hidden")
        let depth3Node = FakeAXNode.item("Depth3", submenu: [depth4Leaf])
        let depth2Node = FakeAXNode.item("Depth2", submenu: [depth3Node])
        let depth1Node = FakeAXNode.item("Depth1", submenu: [depth2Node])
        let depth0Node = FakeAXNode.item("Depth0", submenu: [depth1Node])
        let extras = FakeAXNode.extrasItem(menuItems: [depth0Node])

        let snapshot = MenuBarAXMenuParser.parse(fromExtrasItem: extras, limits: .default)
        XCTAssertNotNil(snapshot)
        guard let snapshot else { return }

        XCTAssertTrue(snapshot.reachedMaxDepth)
        XCTAssertFalse(snapshot.wasTruncatedByItemLimit)
        XCTAssertEqual(snapshot.items.count, 1)
        XCTAssertEqual(snapshot.items[0].title, "Depth0")
        XCTAssertEqual(snapshot.items[0].children.first?.title, "Depth1")
        XCTAssertEqual(snapshot.items[0].children.first?.children.first?.title, "Depth2")
        let level3 = snapshot.items[0].children.first?.children.first?.children.first
        XCTAssertEqual(level3?.title, "Depth3")
        // Depth 4 must not be traversed when maxDepth == 3.
        XCTAssertTrue(level3?.children.isEmpty ?? false)
    }

    func testMenuParserEnforcesMaxItemCount250() {
        let manyItems = (1...300).map { FakeAXNode.item("Item \($0)") }
        let extras = FakeAXNode.extrasItem(menuItems: manyItems)

        let snapshot = MenuBarAXMenuParser.parse(fromExtrasItem: extras, limits: .default)
        XCTAssertNotNil(snapshot)
        guard let snapshot else { return }

        XCTAssertEqual(snapshot.totalItemCount, 250)
        XCTAssertEqual(snapshot.items.count, 250)
        XCTAssertTrue(snapshot.wasTruncatedByItemLimit)
        XCTAssertEqual(snapshot.items.first?.title, "Item 1")
        XCTAssertEqual(snapshot.items.last?.title, "Item 250")
    }

    func testMenuParserFiltersOutSeparatorOnlyMenu() {
        let separatorsOnly = FakeAXNode.extrasItem(menuItems: [
            .separator(),
            .separator(),
            .separator()
        ])
        XCTAssertNil(MenuBarAXMenuParser.parse(fromExtrasItem: separatorsOnly))

        let emptyMenu = FakeAXNode.extrasItem(menuItems: [])
        XCTAssertNil(MenuBarAXMenuParser.parse(fromExtrasItem: emptyMenu))
    }

    func testMenuParserAbortsOnDeadlineExceeded() {
        let items = (1...20).map { FakeAXNode.item("Item \($0)") }
        let extras = FakeAXNode.extrasItem(menuItems: items)

        let start = Date(timeIntervalSince1970: 1_000)
        var ticks = 0
        let snapshot = MenuBarAXMenuParser.parse(
            fromExtrasItem: extras,
            limits: .default,
            now: {
                defer { ticks += 1 }
                // First call sets deadline = start + 0.9s; each item advances 0.2s -> exceeds 0.9s at tick 5.
                return start.addingTimeInterval(Double(ticks) * 0.2)
            }
        )
        XCTAssertNil(snapshot, "Traversal must return nil once the 0.9s deadline is exceeded")
        XCTAssertLessThan(ticks, 20, "Parser should stop early upon hitting deadline")
    }

    @MainActor
    func testProxyNSMenuBuilderRejectsSeparatorOnlyAndDispatchesClick() {
        let separatorOnlySnapshot = MenuBarAXMenuSnapshot(
            items: [
                MenuBarAXMenuItem(title: "", isEnabled: false, isChecked: false, isSeparator: true)
            ],
            totalItemCount: 1
        )
        XCTAssertNil(MenuBarAXProxyMenu.build(from: separatorOnlySnapshot))

        let validSnapshot = MenuBarAXMenuSnapshot(
            items: [
                MenuBarAXMenuItem(title: "Sync Now", isEnabled: true, isChecked: true, isSeparator: false),
                MenuBarAXMenuItem(title: "", isEnabled: false, isChecked: false, isSeparator: true),
                MenuBarAXMenuItem(
                    title: "More",
                    isEnabled: true,
                    isChecked: false,
                    isSeparator: false,
                    children: [
                        MenuBarAXMenuItem(title: "Preferences", isEnabled: true, isChecked: false, isSeparator: false)
                    ]
                )
            ],
            totalItemCount: 4
        )

        var pressedTitles: [String] = []
        let proxy = MenuBarAXProxyMenu.build(from: validSnapshot) { item in
            pressedTitles.append(item.title)
        }
        XCTAssertNotNil(proxy)
        guard let proxy else { return }

        XCTAssertEqual(proxy.menu.items.count, 3)
        XCTAssertEqual(proxy.menu.items[0].title, "Sync Now")
        XCTAssertEqual(proxy.menu.items[0].state, .on)
        XCTAssertTrue(proxy.menu.items[1].isSeparatorItem)
        XCTAssertEqual(proxy.menu.items[2].submenu?.items.first?.title, "Preferences")

        // Verify target/action wiring and invoke directly (NSMenu.performActionForItem requires NSApp).
        let firstItem = proxy.menu.items[0]
        XCTAssertNotNil(firstItem.target)
        XCTAssertNotNil(firstItem.action)
        _ = firstItem.target?.perform(firstItem.action, with: firstItem)
        XCTAssertEqual(pressedTitles, ["Sync Now"])
    }

    // MARK: - 2. MenuBarAgent Rendered Status Scanner Pure Helper Test

    func testRenderedStatusScannerCollectsExternalPIDsWithinMaxDepth() {
        struct FakeAgentElement {
            let pid: pid_t
            let children: [FakeAgentElement]
        }

        let agentPID: pid_t = 100
        let tree = FakeAgentElement(
            pid: agentPID,
            children: [
                FakeAgentElement(pid: 201, children: []),
                FakeAgentElement(
                    pid: agentPID,
                    children: [
                        FakeAgentElement(pid: 202, children: []),
                        FakeAgentElement(
                            pid: agentPID,
                            children: [
                                FakeAgentElement(pid: 203, children: []),
                                FakeAgentElement(
                                    pid: agentPID,
                                    children: [
                                        // Depth 3: exceeds maxDepth 2 and must not be visited.
                                        FakeAgentElement(pid: 999, children: [])
                                    ]
                                )
                            ]
                        )
                    ]
                )
            ]
        )

        let drawn = MenuBarRenderedStatusScanner.collectDrawnPIDs(
            agentPID: agentPID,
            roots: [tree],
            maxDepth: 2,
            childrenOf: \.children,
            pidOf: \.pid
        )
        XCTAssertEqual(drawn, Set<pid_t>([201, 202, 203]))
        XCTAssertFalse(drawn.contains(agentPID))
        XCTAssertFalse(drawn.contains(999))
    }

    // MARK: - 3. Non-Blocking Open-In-Place Coordinator Tests

    private actor MockOpenInPlaceDriver: MenuBarOpenInPlaceDriver {
        struct LendCall: Equatable, Sendable {
            let bundleID: String
            let visible: Bool
        }

        var pressOutcomes: [MenuBarPressWatchOutcome]
        var lendResults: [Bool]
        var framesSequence: [CGRect?]
        var barFrames: [CGRect]
        var windowPolls: [Set<CGWindowID>]
        var defaultWindows: Set<CGWindowID>

        private(set) var pressCount = 0
        private(set) var lendCalls: [LendCall] = []
        private(set) var activatedPIDs: [pid_t] = []
        private(set) var frameQueryCount = 0
        private(set) var windowQueryCount = 0

        private var onFrameQueryCallback: (@Sendable (Int) -> Void)?
        private var onWindowQueryCallback: (@Sendable (Int) -> Void)?

        init(
            pressOutcomes: [MenuBarPressWatchOutcome] = [],
            lendResults: [Bool] = [true, true, true],
            framesSequence: [CGRect?] = [],
            barFrames: [CGRect] = [CGRect(x: 0, y: 0, width: 1440, height: 40)],
            windowPolls: [Set<CGWindowID>] = [],
            defaultWindows: Set<CGWindowID> = []
        ) {
            self.pressOutcomes = pressOutcomes
            self.lendResults = lendResults
            self.framesSequence = framesSequence
            self.barFrames = barFrames
            self.windowPolls = windowPolls
            self.defaultWindows = defaultWindows
        }

        func setOnFrameQuery(_ callback: (@Sendable (Int) -> Void)?) {
            onFrameQueryCallback = callback
        }

        func setOnWindowQuery(_ callback: (@Sendable (Int) -> Void)?) {
            onWindowQueryCallback = callback
        }

        func pressAndWatch(_ target: MenuBarAXExtraTarget) async -> MenuBarPressWatchOutcome {
            pressCount += 1
            if !pressOutcomes.isEmpty {
                return pressOutcomes.removeFirst()
            }
            return .noResponse
        }

        func lend(bundleID: String, visible: Bool) async -> Bool {
            lendCalls.append(LendCall(bundleID: bundleID, visible: visible))
            if !lendResults.isEmpty {
                return lendResults.removeFirst()
            }
            return true
        }

        func statusItemFrame(_ target: MenuBarAXExtraTarget) async -> CGRect? {
            frameQueryCount += 1
            let count = frameQueryCount
            onFrameQueryCallback?(count)
            if !framesSequence.isEmpty {
                return framesSequence.removeFirst()
            }
            return nil
        }

        func menuBarFrames() async -> [CGRect] {
            barFrames
        }

        func onScreenWindows(for pid: pid_t) async -> Set<CGWindowID> {
            windowQueryCount += 1
            let count = windowQueryCount
            onWindowQueryCallback?(count)
            if !windowPolls.isEmpty {
                return windowPolls.removeFirst()
            }
            return defaultWindows
        }

        func activateApp(pid: pid_t) async {
            activatedPIDs.append(pid)
        }
    }

    private var fastTiming: MenuBarOpenInPlaceTiming {
        MenuBarOpenInPlaceTiming(
            pressWatchPollCount: 2,
            pressWatchPollIntervalNanoseconds: 1_000_000,
            settleRequiredStableFrames: 6,
            settleMaxAttempts: 12,
            settlePollIntervalNanoseconds: 1_000_000,
            closeWatchMaxAttempts: 20,
            closeWatchPollIntervalNanoseconds: 2_000_000,
            emptyWindowGraceNanoseconds: 5_000_000
        )
    }

    func testOpenInPlacePath1_OpensImmediatelyWhileHidden() async {
        let target = MenuBarAXExtraTarget(bundleID: "com.example.popover", pid: 4001, index: 0)
        let driver = MockOpenInPlaceDriver(
            pressOutcomes: [.openedWindows([101])]
        )
        let coordinator = MenuBarOpenInPlaceCoordinator(driver: driver, timing: fastTiming)

        let result = await coordinator.openInPlace(target)
        XCTAssertEqual(result, .openedWhileHidden(.openedWindows([101])))

        let lendCalls = await driver.lendCalls
        let activatedPIDs = await driver.activatedPIDs
        let pressCount = await driver.pressCount
        XCTAssertTrue(lendCalls.isEmpty, "Lending must not occur when hidden press succeeds")
        XCTAssertTrue(activatedPIDs.isEmpty, "App activation fallback must not occur on success")
        XCTAssertEqual(pressCount, 1)
    }

    func testOpenInPlacePath2_LendStabilizeOpenAndRestoreAfterWindowCloses() async {
        let target = MenuBarAXExtraTarget(bundleID: "com.example.popover", pid: 4002, index: 0)
        let stableRect = CGRect(x: 1100, y: 4, width: 24, height: 24)
        let driver = MockOpenInPlaceDriver(
            pressOutcomes: [.noResponse, .openedWindows([501])],
            // 1 jitter frame + 6 identical frames inside menu bar
            framesSequence: [
                CGRect(x: 1080, y: 4, width: 24, height: 24),
                stableRect, stableRect, stableRect, stableRect, stableRect, stableRect
            ],
            // Window 501 stays open for 2 polls, then closes on 3rd poll
            windowPolls: [[501], [501], []]
        )
        let coordinator = MenuBarOpenInPlaceCoordinator(driver: driver, timing: fastTiming)

        let result = await coordinator.openInPlace(target)
        XCTAssertEqual(result, .openedAfterLend(.openedWindows([501])))

        // Wait for independent background close-watch task to detect close and restore lend(false).
        await coordinator.waitForActiveCloseWatch()

        let lendCalls = await driver.lendCalls
        let activatedPIDs = await driver.activatedPIDs
        let currentLent = await coordinator.currentLentBundleID()
        XCTAssertEqual(
            lendCalls,
            [
                .init(bundleID: "com.example.popover", visible: true),
                .init(bundleID: "com.example.popover", visible: false)
            ]
        )
        XCTAssertTrue(activatedPIDs.isEmpty)
        XCTAssertNil(currentLent)
    }

    func testOpenInPlacePath3_FallsBackToActivateWhenAllPressesFail() async {
        let target = MenuBarAXExtraTarget(bundleID: "com.example.stubborn", pid: 4003, index: 0)
        let stableRect = CGRect(x: 1200, y: 4, width: 24, height: 24)
        let driver = MockOpenInPlaceDriver(
            pressOutcomes: [.noResponse, .noResponse],
            framesSequence: Array(repeating: stableRect, count: 6)
        )
        let coordinator = MenuBarOpenInPlaceCoordinator(driver: driver, timing: fastTiming)

        let result = await coordinator.openInPlace(target)
        XCTAssertEqual(result, .fellBackToActivate)

        let lendCalls = await driver.lendCalls
        let activatedPIDs = await driver.activatedPIDs
        let currentLent = await coordinator.currentLentBundleID()
        XCTAssertEqual(
            lendCalls,
            [
                .init(bundleID: "com.example.stubborn", visible: true),
                .init(bundleID: "com.example.stubborn", visible: false)
            ],
            "Lent state must be restored before falling back to activateApp"
        )
        XCTAssertEqual(activatedPIDs, [4003])
        XCTAssertNil(currentLent)
    }

    func testOpenInPlacePath4_RestoresLendWhenCancelledDuringStabilization() async {
        let target = MenuBarAXExtraTarget(bundleID: "com.example.cancelme", pid: 4004, index: 0)
        let stableRect = CGRect(x: 1200, y: 4, width: 24, height: 24)
        let driver = MockOpenInPlaceDriver(
            pressOutcomes: [.noResponse, .openedWindows([777])],
            framesSequence: Array(repeating: stableRect, count: 20)
        )
        let slowSettleTiming = MenuBarOpenInPlaceTiming(
            pressWatchPollCount: 2,
            pressWatchPollIntervalNanoseconds: 1_000_000,
            settleRequiredStableFrames: 6,
            settleMaxAttempts: 20,
            settlePollIntervalNanoseconds: 50_000_000,
            closeWatchMaxAttempts: 10,
            closeWatchPollIntervalNanoseconds: 10_000_000,
            emptyWindowGraceNanoseconds: 10_000_000
        )
        let coordinator = MenuBarOpenInPlaceCoordinator(driver: driver, timing: slowSettleTiming)

        let reachedFrame2 = expectation(description: "Reached second stabilization frame poll")
        await driver.setOnFrameQuery { count in
            if count == 2 {
                reachedFrame2.fulfill()
            }
        }

        let openTask = Task {
            await coordinator.openInPlace(target)
        }

        await fulfillment(of: [reachedFrame2], timeout: 2.0)
        openTask.cancel()
        let result = await openTask.value

        XCTAssertEqual(result, .cancelled)
        let lendCalls = await driver.lendCalls
        let activatedPIDs = await driver.activatedPIDs
        let currentLent = await coordinator.currentLentBundleID()
        XCTAssertEqual(
            lendCalls,
            [
                .init(bundleID: "com.example.cancelme", visible: true),
                .init(bundleID: "com.example.cancelme", visible: false)
            ],
            "Cancelling during waitUntilDrawn must still guarantee lend(false) restoration"
        )
        XCTAssertTrue(activatedPIDs.isEmpty)
        XCTAssertNil(currentLent)
    }

    func testOpenInPlacePath4B_NewRequestPreemptsCloseWatchWithoutBlocking() async {
        let appA = MenuBarAXExtraTarget(bundleID: "com.example.appA", pid: 4010, index: 0)
        let appB = MenuBarAXExtraTarget(bundleID: "com.example.appB", pid: 4011, index: 0)
        let stableRect = CGRect(x: 1150, y: 4, width: 24, height: 24)

        // App A opens after lend and its window 901 stays open indefinitely.
        // App B opens immediately while hidden.
        let driver = MockOpenInPlaceDriver(
            pressOutcomes: [.noResponse, .openedWindows([901]), .openedWindows([902])],
            framesSequence: Array(repeating: stableRect, count: 6),
            defaultWindows: [901]
        )
        let longCloseWatchTiming = MenuBarOpenInPlaceTiming(
            pressWatchPollCount: 2,
            pressWatchPollIntervalNanoseconds: 1_000_000,
            settleRequiredStableFrames: 6,
            settleMaxAttempts: 12,
            settlePollIntervalNanoseconds: 1_000_000,
            closeWatchMaxAttempts: 600,
            closeWatchPollIntervalNanoseconds: 200_000_000, // 120s total if not preempted
            emptyWindowGraceNanoseconds: 10_000_000
        )
        let coordinator = MenuBarOpenInPlaceCoordinator(driver: driver, timing: longCloseWatchTiming)

        let resultA = await coordinator.openInPlace(appA)
        XCTAssertEqual(resultA, .openedAfterLend(.openedWindows([901])))

        // App B must proceed immediately without waiting 120s for App A, and App A must be restored.
        let startedB = Date()
        let resultB = await coordinator.openInPlace(appB)
        let elapsedB = Date().timeIntervalSince(startedB)

        XCTAssertEqual(resultB, .openedWhileHidden(.openedWindows([902])))
        XCTAssertLessThan(elapsedB, 2.0, "Second openInPlace must not block on prior 120s close watch")

        let lendCalls = await driver.lendCalls
        XCTAssertEqual(
            lendCalls,
            [
                .init(bundleID: "com.example.appA", visible: true),
                .init(bundleID: "com.example.appA", visible: false)
            ]
        )
    }

    // MARK: - 4. macOS 27.3+ Accessibility Trust Checker Safety Tests

    func testTrustCheckerSafeSymbolLookupAndOptionsFallback() {
        // Non-existent symbol must return nil safely without crashing.
        XCTAssertNil(MenuBarAXTrustChecker.resolveCFStringSymbol("kModivDefinitelyNonExistentAXSymbol"))
        XCTAssertNil(MenuBarAXTrustChecker.resolveCFStringSymbol(""))

        // When macOS 27.3+ symbols are absent and prompt == false, options must be nil (signals AXIsProcessTrusted() fallback).
        let fallbackOptions = MenuBarAXTrustChecker.buildTrustOptions(prompt: false) { _ in nil }
        XCTAssertNil(fallbackOptions)

        // When symbols are absent and prompt == true, only prompt key is included.
        let promptOnlyOptions = MenuBarAXTrustChecker.buildTrustOptions(prompt: true) { _ in nil }
        XCTAssertNotNil(promptOnlyOptions)
        XCTAssertEqual(promptOnlyOptions?.count, 1)

        // When macOS 27.3+ symbols are present, target all-applications scope is attached.
        let scopedOptions = MenuBarAXTrustChecker.buildTrustOptions(prompt: false) { name in
            switch name {
            case MenuBarAXTrustChecker.targetBundleIdentifierSymbol:
                return "AXTrustedCheckOptionTargetBundleIdentifier"
            case MenuBarAXTrustChecker.targetAllApplicationsSymbol:
                return "AXTrustedCheckTargetAllApplications"
            default:
                return nil
            }
        }
        XCTAssertEqual(
            scopedOptions?["AXTrustedCheckOptionTargetBundleIdentifier"] as? String,
            "AXTrustedCheckTargetAllApplications"
        )

        // Live call must execute safely on both pre-27.3 and 27.3+ systems without crashing.
        _ = MenuBarAXTrustChecker.isAllApplicationsTrusted()
        _ = MenuBarAXTrustChecker.isAllApplicationsTrusted { _ in nil }
    }
}
