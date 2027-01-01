import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class ClipboardPasteStackRound43Tests: XCTestCase {

    func testEnqueueOrderDuplicatesAndFIFODequeue() {
        var stack = PasteStackQueue()
        XCTAssertTrue(stack.isEmpty)
        XCTAssertEqual(stack.count, 0)
        XCTAssertNil(stack.nextID)

        XCTAssertTrue(stack.enqueue("a"))
        XCTAssertFalse(stack.enqueue("a"))
        XCTAssertTrue(stack.enqueue("b"))
        XCTAssertEqual(stack.enqueueMany(["b", "c", "d", "c"]), 2)

        XCTAssertEqual(stack.itemIDs, ["a", "b", "c", "d"])
        XCTAssertEqual(stack.position(of: "a"), 1)
        XCTAssertEqual(stack.position(of: "c"), 3)
        XCTAssertNil(stack.position(of: "missing"))

        XCTAssertEqual(stack.dequeue(), "a")
        XCTAssertEqual(stack.dequeue(), "b")
        XCTAssertEqual(stack.itemIDs, ["c", "d"])
        XCTAssertEqual(stack.position(of: "c"), 1)
    }

    func testToggleRemovePrependPruneAndClear() {
        var stack = PasteStackQueue(itemIDs: ["a", "b", "a", "c"])
        XCTAssertEqual(stack.itemIDs, ["a", "b", "c"])

        XCTAssertFalse(stack.toggle("b"))
        XCTAssertEqual(stack.itemIDs, ["a", "c"])
        XCTAssertTrue(stack.toggle("d"))
        XCTAssertEqual(stack.itemIDs, ["a", "c", "d"])

        stack.prepend("d")
        XCTAssertEqual(stack.itemIDs, ["d", "a", "c"])

        stack.remove("a")
        XCTAssertEqual(stack.itemIDs, ["d", "c"])

        stack.prune(validIDs: ["c", "x"])
        XCTAssertEqual(stack.itemIDs, ["c"])

        stack.clear()
        XCTAssertTrue(stack.isEmpty)
        XCTAssertNil(stack.dequeue())
    }

    func testShouldAdvancePolicyMatchesPasteOutcomes() {
        XCTAssertTrue(PasteStackQueue.shouldAdvance(for: .pastedViaCGEvent))
        XCTAssertTrue(PasteStackQueue.shouldAdvance(for: .copiedFallbackNoAccessibility))
        XCTAssertFalse(PasteStackQueue.shouldAdvance(for: .copiedSelfWindowBlocked))
        XCTAssertFalse(PasteStackQueue.shouldAdvance(for: .copiedTargetNotActivated))
        XCTAssertFalse(PasteStackQueue.shouldAdvance(for: .failed))
    }

    func testStackKeyboardShortcutsRespectSearchFocusAndIME() {
        let toggleInput = ClipboardKeyInput(key: .character("q"), modifiers: [.option])
        let pasteNextInput = ClipboardKeyInput(key: .returnKey, modifiers: [.option])

        XCTAssertEqual(
            ClipboardKeyboardNavigator.resolveAction(input: toggleInput, isSearchFieldFocused: false, isIMEComposing: false),
            .toggleStackSelected
        )
        XCTAssertEqual(
            ClipboardKeyboardNavigator.resolveAction(input: pasteNextInput, isSearchFieldFocused: false, isIMEComposing: false),
            .pasteNextFromStack
        )

        for input in [toggleInput, pasteNextInput] {
            XCTAssertEqual(
                ClipboardKeyboardNavigator.resolveAction(input: input, isSearchFieldFocused: true, isIMEComposing: false),
                .passthrough
            )
            XCTAssertEqual(
                ClipboardKeyboardNavigator.resolveAction(input: input, isSearchFieldFocused: false, isIMEComposing: true),
                .passthrough
            )
        }
    }

    func testBlockedSourceAppExcludesPasswordManagers() {
        XCTAssertTrue(ClipboardProBroker.isBlockedSourceApp(bundleID: "com.1password.1password"))
        XCTAssertTrue(ClipboardProBroker.isBlockedSourceApp(bundleID: "COM.BITWARDEN.DESKTOP"))
        XCTAssertTrue(ClipboardProBroker.isBlockedSourceApp(bundleID: "com.apple.Passwords"))
        XCTAssertFalse(ClipboardProBroker.isBlockedSourceApp(bundleID: "com.apple.Notes"))
        XCTAssertFalse(ClipboardProBroker.isBlockedSourceApp(bundleID: nil))
        XCTAssertFalse(ClipboardProBroker.isBlockedSourceApp(bundleID: ""))
    }

    func testPasteStackLocalizationParityAcrossAll10Languages() {
        let requiredKeys = [
            "clipboard.stack_add",
            "clipboard.stack_remove",
            "clipboard.stack_remaining",
            "clipboard.stack_paste_next",
            "clipboard.stack_clear",
            "clipboard.stack_empty",
            "clipboard.stack_cleared",
            "clipboard.stack_blocked_sensitive",
            "clipboard.stack_added_count"
        ]
        for lang in ResolvedLanguage.allCases {
            for key in requiredKeys {
                let value = L10n.t(key, lang: lang)
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(lang.rawValue).\(key)")
                XCTAssertNotEqual(value, key, "Missing translation for \(lang.rawValue).\(key)")
            }
            XCTAssertTrue(L10n.t("clipboard.stack_remaining", lang: lang).contains("%d"))
            XCTAssertTrue(L10n.t("clipboard.stack_added_count", lang: lang).contains("%d"))
        }
    }
}
