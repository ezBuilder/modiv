import CoreGraphics
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class WindowRound4Tests: XCTestCase {

    // MARK: - 1. Switcher Keyboard Navigation (AltTab + IME + Search Safety)

    func testSwitcherKeyboardNavigationTabArrowsCommitCancel() {
        // Option+Tab / Option+Shift+Tab
        XCTAssertEqual(
            WindowSwitcherKeyboardNavigator.resolveAction(
                input: WindowSwitcherKeyInput(key: .tab, modifiers: [.option]),
                isSearchFieldFocused: false,
                isIMEComposing: false,
                commitOnOptionRelease: true
            ),
            .moveNext
        )
        XCTAssertEqual(
            WindowSwitcherKeyboardNavigator.resolveAction(
                input: WindowSwitcherKeyInput(key: .tab, modifiers: [.option, .shift]),
                isSearchFieldFocused: false,
                isIMEComposing: false,
                commitOnOptionRelease: true
            ),
            .movePrevious
        )

        // Arrows move selection when search is unfocused
        XCTAssertEqual(
            WindowSwitcherKeyboardNavigator.resolveAction(
                input: WindowSwitcherKeyInput(key: .rightArrow),
                isSearchFieldFocused: false,
                isIMEComposing: false,
                commitOnOptionRelease: false
            ),
            .moveNext
        )
        XCTAssertEqual(
            WindowSwitcherKeyboardNavigator.resolveAction(
                input: WindowSwitcherKeyInput(key: .leftArrow),
                isSearchFieldFocused: false,
                isIMEComposing: false,
                commitOnOptionRelease: false
            ),
            .movePrevious
        )
        XCTAssertEqual(
            WindowSwitcherKeyboardNavigator.resolveAction(
                input: WindowSwitcherKeyInput(key: .upArrow),
                isSearchFieldFocused: true,
                isIMEComposing: false,
                commitOnOptionRelease: false
            ),
            .movePrevious
        )
        XCTAssertEqual(
            WindowSwitcherKeyboardNavigator.resolveAction(
                input: WindowSwitcherKeyInput(key: .downArrow),
                isSearchFieldFocused: true,
                isIMEComposing: false,
                commitOnOptionRelease: false
            ),
            .moveNext
        )

        // Return commits, Esc cancels
        XCTAssertEqual(
            WindowSwitcherKeyboardNavigator.resolveAction(
                input: WindowSwitcherKeyInput(key: .returnKey),
                isSearchFieldFocused: true,
                isIMEComposing: false,
                commitOnOptionRelease: false
            ),
            .commit
        )
        XCTAssertEqual(
            WindowSwitcherKeyboardNavigator.resolveAction(
                input: WindowSwitcherKeyInput(key: .escape),
                isSearchFieldFocused: false,
                isIMEComposing: false,
                commitOnOptionRelease: true
            ),
            .cancel
        )
    }

    func testSwitcherKeyboardRespectsOptionReleaseSearchCaretAndIME() {
        // Option release commits only when armed and search field is not focused.
        XCTAssertEqual(
            WindowSwitcherKeyboardNavigator.resolveAction(
                input: WindowSwitcherKeyInput(key: .optionReleased),
                isSearchFieldFocused: false,
                isIMEComposing: false,
                commitOnOptionRelease: true
            ),
            .commit
        )
        XCTAssertEqual(
            WindowSwitcherKeyboardNavigator.resolveAction(
                input: WindowSwitcherKeyInput(key: .optionReleased),
                isSearchFieldFocused: false,
                isIMEComposing: false,
                commitOnOptionRelease: false
            ),
            .passthrough
        )
        XCTAssertEqual(
            WindowSwitcherKeyboardNavigator.resolveAction(
                input: WindowSwitcherKeyInput(key: .optionReleased),
                isSearchFieldFocused: true,
                isIMEComposing: false,
                commitOnOptionRelease: true
            ),
            .passthrough
        )

        // Left/Right arrows stay passthrough while editing search query without Option.
        XCTAssertEqual(
            WindowSwitcherKeyboardNavigator.resolveAction(
                input: WindowSwitcherKeyInput(key: .leftArrow),
                isSearchFieldFocused: true,
                isIMEComposing: false,
                commitOnOptionRelease: false
            ),
            .passthrough
        )
        XCTAssertEqual(
            WindowSwitcherKeyboardNavigator.resolveAction(
                input: WindowSwitcherKeyInput(key: .leftArrow, modifiers: [.option]),
                isSearchFieldFocused: true,
                isIMEComposing: false,
                commitOnOptionRelease: false
            ),
            .movePrevious
        )

        // During IME composition (Hangul/Japanese/Chinese), every key must pass through.
        let imeKeys: [WindowSwitcherKeyInput] = [
            WindowSwitcherKeyInput(key: .tab, modifiers: [.option]),
            WindowSwitcherKeyInput(key: .returnKey),
            WindowSwitcherKeyInput(key: .escape),
            WindowSwitcherKeyInput(key: .optionReleased),
            WindowSwitcherKeyInput(key: .leftArrow),
            WindowSwitcherKeyInput(key: .character("m")),
            WindowSwitcherKeyInput(key: .character("w"))
        ]
        for input in imeKeys {
            XCTAssertEqual(
                WindowSwitcherKeyboardNavigator.resolveAction(
                    input: input,
                    isSearchFieldFocused: true,
                    isIMEComposing: true,
                    commitOnOptionRelease: true
                ),
                .passthrough
            )
        }

        // Physical keyCode maps M/W even when layout produces Korean characters.
        XCTAssertEqual(WindowSwitcherKeyboardNavigator.keyForKeyCode(46, charactersIgnoringModifiers: "ㅡ"), .character("m"))
        XCTAssertEqual(WindowSwitcherKeyboardNavigator.keyForKeyCode(13, charactersIgnoringModifiers: "ㅈ"), .character("w"))
        XCTAssertEqual(
            WindowSwitcherKeyboardNavigator.resolveAction(
                input: WindowSwitcherKeyInput(key: WindowSwitcherKeyboardNavigator.keyForKeyCode(46, charactersIgnoringModifiers: "ㅡ")),
                isSearchFieldFocused: false,
                isIMEComposing: false,
                commitOnOptionRelease: false
            ),
            .minimizeSelected
        )
        XCTAssertEqual(
            WindowSwitcherKeyboardNavigator.resolveAction(
                input: WindowSwitcherKeyInput(key: WindowSwitcherKeyboardNavigator.keyForKeyCode(13, charactersIgnoringModifiers: "ㅈ")),
                isSearchFieldFocused: true,
                isIMEComposing: false,
                commitOnOptionRelease: false
            ),
            .passthrough
        )
    }

    // MARK: - 2. AX Window Disambiguation (Title + Frame)

    func testAXWindowMatcherDisambiguatesByFrameAndBlocksAmbiguousClose() {
        let winA = AXWindowDescriptor(index: 0, title: "Untitled", frame: CGRect(x: 0, y: 25, width: 720, height: 875))
        let winB = AXWindowDescriptor(index: 1, title: "Untitled", frame: CGRect(x: 720, y: 25, width: 720, height: 875))

        // Same title, distinct frame -> picks exact window B.
        XCTAssertEqual(
            WindowAXMatcher.selectWindow(
                in: [winA, winB],
                matchingTitle: "Untitled",
                targetFrame: CGRect(x: 721, y: 25, width: 720, height: 875)
            ),
            .unique(1)
        )
        XCTAssertEqual(
            WindowAXMatcher.uniqueIndexForClose(
                in: [winA, winB],
                matchingTitle: "Untitled",
                targetFrame: CGRect(x: 721, y: 25, width: 720, height: 875)
            ),
            1
        )

        // Same title and identical frame -> ambiguous; close must NOT run.
        let winBDup = AXWindowDescriptor(index: 1, title: "Untitled", frame: CGRect(x: 0, y: 25, width: 720, height: 875))
        XCTAssertEqual(
            WindowAXMatcher.selectWindow(
                in: [winA, winBDup],
                matchingTitle: "Untitled",
                targetFrame: CGRect(x: 0, y: 25, width: 720, height: 875)
            ),
            .ambiguous([0, 1])
        )
        XCTAssertNil(
            WindowAXMatcher.uniqueIndexForClose(
                in: [winA, winBDup],
                matchingTitle: "Untitled",
                targetFrame: CGRect(x: 0, y: 25, width: 720, height: 875)
            )
        )

        // Title-only duplicate without matching frame -> ambiguous; close must NOT run.
        XCTAssertNil(
            WindowAXMatcher.uniqueIndexForClose(
                in: [winA, winB],
                matchingTitle: "Untitled",
                targetFrame: nil
            )
        )

        // Blank title (no Screen Recording permission) still resolves uniquely by frame.
        let blankA = AXWindowDescriptor(index: 0, title: "", frame: CGRect(x: 20, y: 40, width: 600, height: 400))
        let blankB = AXWindowDescriptor(index: 1, title: "", frame: CGRect(x: 680, y: 40, width: 600, height: 400))
        XCTAssertEqual(
            WindowAXMatcher.uniqueIndexForClose(
                in: [blankA, blankB],
                matchingTitle: "",
                targetFrame: CGRect(x: 680, y: 40, width: 600, height: 400)
            ),
            1
        )
    }

    // MARK: - 3. Snap Repeat Cycling (1/2 -> 2/3 -> 1/3) & Min-Size Clamping

    func testSnapCycleTrackerSequenceResetsAndMinSizeClamp() {
        var tracker = SnapCycleTracker(timeoutSeconds: 3.0, frameTolerance: 12.0, clampTolerance: 4.0)
        let win1 = WindowFrameKey(pid: 100, windowHash: 111)
        let win2 = WindowFrameKey(pid: 100, windowHash: 222)

        let half = CGRect(x: 0, y: 25, width: 720, height: 875)
        let twoThirds = CGRect(x: 0, y: 25, width: 960, height: 875)
        let oneThird = CGRect(x: 0, y: 25, width: 480, height: 875)

        // Step 0 -> 1 -> 2 -> 0
        let r0 = tracker.nextPreset(for: "left", windowKey: win1, currentFrame: half, now: 10.0)
        XCTAssertEqual(r0, SnapCycleResolution(preset: "left", stepIndex: 0, didReset: true))
        tracker.recordApplied(windowKey: win1, basePreset: "left", stepIndex: r0.stepIndex, requestedFrame: half, actualFrame: half, now: 10.0)

        let r1 = tracker.nextPreset(for: "left", windowKey: win1, currentFrame: half, now: 10.6)
        XCTAssertEqual(r1, SnapCycleResolution(preset: "left_two_thirds", stepIndex: 1, didReset: false))
        tracker.recordApplied(windowKey: win1, basePreset: "left", stepIndex: r1.stepIndex, requestedFrame: twoThirds, actualFrame: twoThirds, now: 10.6)

        let r2 = tracker.nextPreset(for: "left", windowKey: win1, currentFrame: twoThirds, now: 11.2)
        XCTAssertEqual(r2, SnapCycleResolution(preset: "left_third", stepIndex: 2, didReset: false))
        tracker.recordApplied(windowKey: win1, basePreset: "left", stepIndex: r2.stepIndex, requestedFrame: oneThird, actualFrame: oneThird, now: 11.2)

        let r3 = tracker.nextPreset(for: "left", windowKey: win1, currentFrame: oneThird, now: 11.8)
        XCTAssertEqual(r3, SnapCycleResolution(preset: "left", stepIndex: 0, didReset: false))

        // Timeout resets to 1/2
        let timedOut = tracker.nextPreset(for: "left", windowKey: win1, currentFrame: oneThird, now: 16.0)
        XCTAssertEqual(timedOut, SnapCycleResolution(preset: "left", stepIndex: 0, didReset: true))

        // Different window resets to 1/2
        let otherWin = tracker.nextPreset(for: "left", windowKey: win2, currentFrame: half, now: 11.5)
        XCTAssertEqual(otherWin, SnapCycleResolution(preset: "left", stepIndex: 0, didReset: true))

        // Manual move resets to 1/2
        let moved = tracker.nextPreset(for: "left", windowKey: win1, currentFrame: CGRect(x: 90, y: 25, width: 480, height: 875), now: 11.5)
        XCTAssertEqual(moved, SnapCycleResolution(preset: "left", stepIndex: 0, didReset: true))

        // Minimum-size clamp: if 2/3 could not shrink below 1020pt, next press wraps to 1/2 instead of stalling on 1/3.
        let clampedActual = CGRect(x: 0, y: 25, width: 1020, height: 875)
        tracker.recordApplied(windowKey: win2, basePreset: "left", stepIndex: 1, requestedFrame: twoThirds, actualFrame: clampedActual, now: 20.0)
        let afterClamp = tracker.nextPreset(for: "left", windowKey: win2, currentFrame: clampedActual, now: 20.5)
        XCTAssertEqual(afterClamp, SnapCycleResolution(preset: "left", stepIndex: 0, didReset: false))

        // Vertical cycling presets produce valid non-overlapping frames.
        let visible = CGRect(x: 0, y: 25, width: 1440, height: 900)
        let topThird = WindowDisplayPlanner.targetRect(for: "top_third", visibleBounds: visible, gap: 8)
        let bottomTwoThirds = WindowDisplayPlanner.targetRect(for: "bottom_two_thirds", visibleBounds: visible, gap: 8)
        XCTAssertGreaterThan(topThird.height, 0)
        XCTAssertGreaterThan(bottomTwoThirds.height, topThird.height)
        XCTAssertLessThan(topThird.maxY, bottomTwoThirds.minY + 0.1)
    }

    // MARK: - 4. Per-Window Pre-Snap Frame Store & Exit Cleanup

    func testPreSnapFrameStoreIsolatesWindowsAndPrunesTerminatedApps() {
        var store = PreSnapFrameStore()
        let appAWin1 = WindowFrameKey(pid: 500, windowHash: 1)
        let appAWin2 = WindowFrameKey(pid: 500, windowHash: 2)
        let appBWin1 = WindowFrameKey(pid: 600, windowHash: 1)

        let frame1 = CGRect(x: 10, y: 20, width: 800, height: 600)
        let frame2 = CGRect(x: 100, y: 120, width: 900, height: 700)
        let frameB = CGRect(x: 50, y: 50, width: 640, height: 480)

        store.saveIfAbsent(for: appAWin1, frame: frame1)
        store.saveIfAbsent(for: appAWin2, frame: frame2)
        store.saveIfAbsent(for: appBWin1, frame: frameB)

        // Second save for same window does not overwrite original pre-snap frame.
        store.saveIfAbsent(for: appAWin1, frame: CGRect(x: 0, y: 0, width: 720, height: 875))

        // Each window of the same PID restores its own frame independently.
        XCTAssertEqual(store.take(for: appAWin2), frame2)
        XCTAssertEqual(store.frame(for: appAWin1), frame1)
        XCTAssertEqual(store.count, 2)

        // Terminated app cleanup removes only dead PIDs.
        store.pruneTerminated(activePIDs: [600])
        XCTAssertNil(store.frame(for: appAWin1))
        XCTAssertEqual(store.frame(for: appBWin1), frameB)
        XCTAssertEqual(store.count, 1)

        store.removeAll(forPID: 600)
        XCTAssertTrue(store.isEmpty)
    }
}
