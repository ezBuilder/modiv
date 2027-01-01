import CoreGraphics
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class WindowTodoModeTests: XCTestCase {
    private let mainVisible = CGRect(x: 0, y: 25, width: 1440, height: 875)

    func testDefaultConfigIsOff() {
        let cfg = TodoModeConfig()
        XCTAssertFalse(cfg.isEnabled)
        XCTAssertEqual(cfg.edge, .right)
        XCTAssertEqual(cfg.widthPx, WindowTodoModeLogic.defaultWidthPx)
        XCTAssertTrue(cfg.targetBundleID.isEmpty)
        XCTAssertEqual(cfg.displayIndex, 0)
    }

    func testComputeRegionsLeftAndRightWithGap() {
        let right = WindowTodoModeLogic.computeRegions(visibleBounds: mainVisible, edge: .right, width: 340, gap: 0)
        XCTAssertEqual(right.remainingRect, CGRect(x: 0, y: 25, width: 1100, height: 875))
        XCTAssertEqual(right.todoRect, CGRect(x: 1100, y: 25, width: 340, height: 875))

        let left = WindowTodoModeLogic.computeRegions(visibleBounds: mainVisible, edge: .left, width: 300, gap: 10)
        XCTAssertEqual(left.todoRect, CGRect(x: 0, y: 25, width: 300, height: 875))
        XCTAssertEqual(left.remainingRect, CGRect(x: 310, y: 25, width: 1130, height: 875))
    }

    func testWidthClampingAndNarrowDisplaySafety() {
        XCTAssertEqual(WindowTodoModeLogic.clampConfiguredWidth(50), 220)
        XCTAssertEqual(WindowTodoModeLogic.clampConfiguredWidth(2500), 900)
        XCTAssertEqual(WindowTodoModeLogic.clampConfiguredWidth(.nan), WindowTodoModeLogic.defaultWidthPx)

        let narrow = CGRect(x: 0, y: 0, width: 600, height: 800)
        let r = WindowTodoModeLogic.computeRegions(visibleBounds: narrow, edge: .right, width: 900, gap: 8)
        XCTAssertEqual(r.todoRect.width, 272)
        XCTAssertEqual(r.remainingRect.width, WindowTodoModeLogic.minRemainingWidthPx)
        XCTAssertEqual(r.remainingRect.maxX + 8, r.todoRect.minX, accuracy: 0.5)
    }

    func testMultiMonitorIsolationAndTargetExclusion() {
        let cfg = TodoModeConfig(isEnabled: true, targetBundleID: "com.example.todo", targetAppName: "Todo", edge: .right, widthPx: 360, displayUUID: "DISP-A", displayIndex: 0)
        let rt = TodoModeRuntimeState(isActive: true, activePID: 4242, activeBundleID: "com.example.todo", activeDisplayUUID: "DISP-A", activeDisplayIndex: 0, savedOriginalFrame: CGRect(x: 100, y: 100, width: 600, height: 500), windowHash: 99)
        let displayB = CGRect(x: 1440, y: 25, width: 1920, height: 1055)

        XCTAssertEqual(WindowTodoModeLogic.effectiveVisibleFrame(for: mainVisible, displayUUID: "DISP-A", displayIndex: 0, config: cfg, runtime: rt, gap: 0, targetPID: 1000), CGRect(x: 0, y: 25, width: 1080, height: 875))
        XCTAssertEqual(WindowTodoModeLogic.effectiveVisibleFrame(for: displayB, displayUUID: "DISP-B", displayIndex: 1, config: cfg, runtime: rt, gap: 0, targetPID: 1000), displayB)
        XCTAssertEqual(WindowTodoModeLogic.effectiveVisibleFrame(for: mainVisible, displayUUID: "DISP-A", displayIndex: 0, config: cfg, runtime: rt, gap: 0, targetPID: 4242), mainVisible)
    }

    func testToggleStateTransitions() {
        XCTAssertEqual(WindowTodoModeLogic.resolveToggle(config: TodoModeConfig(), runtime: .inactive, targetPID: 123, currentFrame: nil, targetDisplayUUID: "DISP-A", targetDisplayIndex: 0), .missingConfig)
        let cfg = TodoModeConfig(isEnabled: false, targetBundleID: "com.example.todo", targetAppName: "Todo", edge: .left, widthPx: 320, displayUUID: "DISP-A", displayIndex: 0)
        XCTAssertEqual(WindowTodoModeLogic.resolveToggle(config: cfg, runtime: .inactive, targetPID: nil, currentFrame: nil, targetDisplayUUID: "DISP-A", targetDisplayIndex: 0), .appNotRunning)

        let orig = CGRect(x: 200, y: 120, width: 520, height: 640)
        XCTAssertEqual(WindowTodoModeLogic.resolveToggle(config: cfg, runtime: .inactive, targetPID: 555, currentFrame: orig, targetDisplayUUID: "DISP-A", targetDisplayIndex: 0), .activate(pid: 555, bundleID: "com.example.todo", displayUUID: "DISP-A", displayIndex: 0, savedOriginalFrame: orig))

        let active = TodoModeRuntimeState(isActive: true, activePID: 555, activeBundleID: "com.example.todo", activeDisplayUUID: "DISP-A", activeDisplayIndex: 0, savedOriginalFrame: orig, windowHash: 777)
        XCTAssertEqual(WindowTodoModeLogic.resolveToggle(config: cfg, runtime: active, targetPID: 555, currentFrame: CGRect(x: 0, y: 25, width: 320, height: 875), targetDisplayUUID: "DISP-A", targetDisplayIndex: 0), .deactivate(restorePID: 555, restoreFrame: orig, windowHash: 777))
    }

    func testDeactivateOnTargetAppTermination() {
        let cfg = TodoModeConfig(isEnabled: true, targetBundleID: "com.example.todo", targetAppName: "Todo")
        let rt = TodoModeRuntimeState(isActive: true, activePID: 888, activeBundleID: "com.example.todo")
        XCTAssertTrue(WindowTodoModeLogic.shouldDeactivateOnAppTermination(terminatedPID: 888, terminatedBundleID: nil, config: cfg, runtime: rt))
        XCTAssertTrue(WindowTodoModeLogic.shouldDeactivateOnAppTermination(terminatedPID: 999, terminatedBundleID: "com.example.todo", config: cfg, runtime: rt))
        XCTAssertFalse(WindowTodoModeLogic.shouldDeactivateOnAppTermination(terminatedPID: 1001, terminatedBundleID: "com.other.app", config: cfg, runtime: rt))
    }

    func testConfigJSONRoundTripAndCorruptFallback() {
        let orig = TodoModeConfig(isEnabled: true, targetBundleID: "com.apple.Notes", targetAppName: "Notes", edge: .left, widthPx: 410, displayUUID: "UUID-123", displayIndex: 1)
        XCTAssertEqual(WindowTodoModeLogic.decodeConfigJSON(WindowTodoModeLogic.encodeConfigJSON(orig)), orig)
        let fb = WindowTodoModeLogic.decodeConfigJSON("{not-valid-json")
        XCTAssertFalse(fb.isEnabled)
        XCTAssertEqual(fb.widthPx, WindowTodoModeLogic.defaultWidthPx)
    }

    func testGlobalShortcutCtrlOptB() {
        XCTAssertEqual(WindowSwitcherEngine.resolveGlobalSnapShortcut(keyCode: 11, flags: [.maskControl, .maskAlternate]), .toggleTodoMode)
        XCTAssertNil(WindowSwitcherEngine.resolveGlobalSnapShortcut(keyCode: 11, flags: [.maskControl, .maskAlternate, .maskCommand]))
        XCTAssertNil(WindowSwitcherEngine.resolveGlobalSnapShortcut(keyCode: 11, flags: [.maskControl, .maskAlternate, .maskShift]))
    }
}
