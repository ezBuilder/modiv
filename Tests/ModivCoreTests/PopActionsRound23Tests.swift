import CoreGraphics
import Foundation
@testable import ModivBrokers
import ModivCore
import XCTest

final class PopActionsRound23Tests: XCTestCase {

    // MARK: - B1.1 Context Ranking & Overflow Partitioning

    func testContextRankingAndOverflowMakesAllActionsReachable() {
        let allEnabled = PopActionKind.allCases
        let custom = PopCustomAction(
            name: "Wikipedia",
            urlTemplate: "https://en.wikipedia.org/wiki/Special:Search?search={text}"
        )

        // URL context prioritizes cleanURL first
        let urlText = "https://example.com/item?utm_source=news&id=42"
        let urlActions = PopTextTransformEngine.availableActions(for: urlText, enabledActions: allEnabled)
        XCTAssertEqual(urlActions.first, .cleanURL)
        XCTAssertTrue(urlActions.contains(.wordCount))
        XCTAssertTrue(urlActions.contains(.speakTTS))

        // Math context prioritizes smartCalc first
        let mathActions = PopTextTransformEngine.availableActions(for: "120 * 3 + 40", enabledActions: allEnabled)
        XCTAssertEqual(mathActions.first, .smartCalc)

        // Partitioning keeps primary <= maxVisibleSlots - 1 + More slot and puts all remaining items in overflow
        let barItems = PopTextTransformEngine.availableBarItems(
            for: urlText,
            enabledActions: allEnabled,
            customActions: [custom]
        )
        XCTAssertEqual(barItems.count, urlActions.count + 1)

        let partition = PopActionLayout.partition(items: barItems, maxVisibleSlots: 6)
        XCTAssertTrue(partition.hasOverflow)
        XCTAssertEqual(partition.primary.count, 5)
        XCTAssertEqual(partition.primary.first, .builtIn(.cleanURL))
        XCTAssertEqual(partition.primary.count + partition.overflow.count, barItems.count)
        XCTAssertTrue(partition.overflow.contains(.builtIn(.wordCount)))
        XCTAssertTrue(partition.overflow.contains(.builtIn(.speakTTS)))
        XCTAssertTrue(partition.overflow.contains(.custom(custom)))

        // Small action list does not produce overflow
        let small = [PopBarActionItem.builtIn(.copy), .builtIn(.webSearch)]
        let smallPartition = PopActionLayout.partition(items: small, maxVisibleSlots: 6)
        XCTAssertFalse(smallPartition.hasOverflow)
        XCTAssertEqual(smallPartition.primary, small)
    }

    // MARK: - B1.2 RFC 3986 Web Search Query Encoding

    func testWebSearchEncodesReservedQueryCharacters() {
        let query = "C++ & C# 100% #tag"
        let result = PopTextTransformEngine.apply(.webSearch, to: query)
        XCTAssertTrue(result.outputText.hasPrefix("https://www.google.com/search?q="))

        let encodedPart = String(result.outputText.dropFirst("https://www.google.com/search?q=".count))
        XCTAssertTrue(encodedPart.contains("C%2B%2B"))
        XCTAssertTrue(encodedPart.contains("%26"))
        XCTAssertTrue(encodedPart.contains("C%23"))
        XCTAssertTrue(encodedPart.contains("100%25"))
        XCTAssertTrue(encodedPart.contains("%23tag"))
        XCTAssertFalse(encodedPart.contains("&"))
        XCTAssertFalse(encodedPart.contains("#"))
        XCTAssertFalse(encodedPart.contains("+"))

        let components = URLComponents(string: result.outputText)
        XCTAssertEqual(components?.queryItems?.first(where: { $0.name == "q" })?.value, query)
    }

    // MARK: - B1.3 Strip Formatting (HTML-only & Line Preservation)

    func testStripFormattingPreservesComparisonsAndNewlines() {
        let comparison = "a < b, c > d"
        XCTAssertEqual(PopTextTransformEngine.apply(.stripFormatting, to: comparison).outputText, comparison)

        let html = "<b>Hello</b>   World"
        XCTAssertEqual(PopTextTransformEngine.apply(.stripFormatting, to: html).outputText, "Hello World")

        let multiline = "<p>Line 1</p>\n<div>Line   2</div>\n<!-- secret -->a < b & c > d"
        let stripped = PopTextTransformEngine.apply(.stripFormatting, to: multiline).outputText
        XCTAssertEqual(stripped, "Line 1\nLine 2\na < b & c > d")
    }

    // MARK: - B1.4 Whitespace Preservation

    func testTransformsPreserveLeadingAndTrailingWhitespace() {
        let padded = "  hello world \n"
        XCTAssertEqual(PopTextTransformEngine.apply(.copy, to: padded).outputText, padded)
        XCTAssertEqual(PopTextTransformEngine.apply(.uppercase, to: padded).outputText, "  HELLO WORLD \n")
        XCTAssertEqual(PopTextTransformEngine.apply(.lowercase, to: "  HELLO \t").outputText, "  hello \t")
        XCTAssertEqual(PopTextTransformEngine.apply(.titleCase, to: "  hello world  ").outputText, "  Hello World  ")
        XCTAssertEqual(PopTextTransformEngine.apply(.stripFormatting, to: "  <b>Hi</b>  ").outputText, "  Hi  ")

        let paddedURL = "  https://modiv.app/p?utm_source=x&ok=1  "
        XCTAssertEqual(
            PopTextTransformEngine.apply(.cleanURL, to: paddedURL).outputText,
            "  https://modiv.app/p?ok=1  "
        )

        let paddedMath = " 10 + 5 "
        XCTAssertEqual(PopTextTransformEngine.apply(.smartCalc, to: paddedMath).outputText, " 15 ")

        // Whitespace-only input yields no actions
        XCTAssertTrue(PopTextTransformEngine.availableActions(for: "   \n\t  ", enabledActions: PopActionKind.allCases).isEmpty)
    }

    // MARK: - B1.5 10-Language L10n & Zero isKo

    func testPopActionsLocalizationCoversAll10LanguagesAndZeroIsKo() throws {
        let allKeys = Array(L10nPopActionsTables.koTable.keys).sorted()
        XCTAssertFalse(allKeys.isEmpty)

        for key in allKeys {
            XCTAssertTrue(key.hasPrefix("popactions."), "Unexpected key prefix: \(key)")
            for lang in ResolvedLanguage.allCases {
                let value = L10n.t(key, lang: lang)
                XCTAssertNotEqual(value, key, "Missing \(lang.rawValue) translation for \(key)")
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty \(lang.rawValue) translation for \(key)")
            }
        }

        XCTAssertEqual(L10n.t("popactions.action.cleanURL", lang: .en), "Clean URL")
        XCTAssertEqual(L10n.t("popactions.action.cleanURL", lang: .ko), "URL 세탁")

        // Verify zero `isKo` bifurcations in PopActions UI source directory
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let popActionsDir = repoRoot.appendingPathComponent("Sources/Modiv/Flagships/PopActions")
        let files = try FileManager.default.contentsOfDirectory(at: popActionsDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let content = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(content.contains("isKo"), "Found forbidden isKo bifurcation in \(file.lastPathComponent)")
        }
    }

    // MARK: - B1.6 Popup Geometry Clamping & Rapid Double-Click Guard

    func testPopupGeometryClampsToPrimaryAndSecondaryDisplays() {
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let secondaryLeft = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let screens = [primary, secondaryLeft]
        let panelSize = CGSize(width: 420, height: 42)

        // Top-right corner of primary display
        let topRight = PopPopupGeometry.clampedFrame(
            anchor: CGPoint(x: 1435, y: 895),
            panelSize: panelSize,
            screenVisibleFrames: screens
        )
        XCTAssertTrue(primary.contains(topRight), "Panel escaped primary top-right: \(topRight)")

        // Bottom-left corner of primary display
        let bottomLeft = PopPopupGeometry.clampedFrame(
            anchor: CGPoint(x: 5, y: 5),
            panelSize: panelSize,
            screenVisibleFrames: screens
        )
        XCTAssertTrue(primary.contains(bottomLeft), "Panel escaped primary bottom-left: \(bottomLeft)")

        // Secondary display with negative X coordinates (top-left corner)
        let secTopLeft = PopPopupGeometry.clampedFrame(
            anchor: CGPoint(x: -1910, y: 1070),
            panelSize: panelSize,
            screenVisibleFrames: screens
        )
        XCTAssertTrue(secondaryLeft.contains(secTopLeft), "Panel escaped secondary display: \(secTopLeft)")
        XCTAssertLessThan(secTopLeft.maxX, 0)
    }

    func testRapidDoubleClickSuppressionGuard() {
        let broker = PopActionsBroker()
        let now = CFAbsoluteTimeGetCurrent()
        // Outside any panel and no recent dismiss -> not suppressed
        XCTAssertFalse(broker.shouldSuppressPopupTrigger(appKitMousePoint: CGPoint(x: 200, y: 200), now: now))
    }

    // MARK: - B1.7 Honest Runtime Status

    func testRuntimeStatusReflectsSettingsAccessibilityAndEventTap() {
        let broker = PopActionsBroker()
        broker.accessibilityCheckProvider = { false }
        broker.eventTapActiveProvider = { false }

        // Disabled by default
        XCTAssertEqual(broker.runtimeStatus(), .disabled)

        // Enabled without Accessibility
        broker.updateSettings { $0.enabled = true }
        XCTAssertEqual(broker.runtimeStatus(), .missingAccessibility)

        // Enabled with Accessibility but tap inactive
        broker.accessibilityCheckProvider = { true }
        XCTAssertEqual(broker.runtimeStatus(), .tapFailed)

        // Enabled with Accessibility and active tap
        broker.eventTapActiveProvider = { true }
        XCTAssertEqual(broker.runtimeStatus(), .active)

        let cmd = broker.execute(command: "popactions.status", arguments: [:])
        XCTAssertEqual(cmd["ok"] as? Bool, true)
        XCTAssertEqual(cmd["runtime_status"] as? String, "active")
        XCTAssertEqual(cmd["accessibility_granted"] as? Bool, true)
        XCTAssertEqual(cmd["event_tap_active"] as? Bool, true)

        broker.teardown()
    }

    // MARK: - B2 Safe In-Place Replacement

    func testInPlaceReplacementEditableReadOnlyAndContextChanged() {
        final class Box: @unchecked Sendable {
            var copiedTexts: [String] = []
            var replacedArgs: [(String?, String, String)] = []
        }
        let box = Box()

        let broker = PopActionsBroker()
        broker.clipboardWriter = { text in
            box.copiedTexts.append(text)
        }
        let ctx = PopAXSelectionSnapshot(
            frontmostBundleID: "com.apple.Notes",
            selectedText: "hello modiv",
            isEditable: true
        )

        // 1. Editable element succeeds -> replacedInPlace, clipboard NOT touched
        broker.axReplaceProvider = { bundleID, expected, replacement in
            box.replacedArgs.append((bundleID, expected, replacement))
            return .replacedInPlace
        }
        let r1 = broker.executeAction(.uppercase, on: "hello modiv", performSideEffects: true, selectionContext: ctx)
        XCTAssertTrue(r1.replacedInPlace)
        XCTAssertFalse(r1.copiedToClipboard)
        XCTAssertEqual(r1.replaceStatus, .replacedInPlace)
        XCTAssertEqual(r1.outputText, "HELLO MODIV")
        XCTAssertTrue(box.copiedTexts.isEmpty, "Clipboard must not be overwritten when in-place replace succeeds")
        XCTAssertEqual(box.replacedArgs.count, 1)
        XCTAssertEqual(box.replacedArgs[0].2, "HELLO MODIV")

        // 2. Read-only / AX write failure -> fallback to clipboard
        broker.axReplaceProvider = { _, _, _ in .fallbackCopiedToClipboard }
        let r2 = broker.executeAction(.uppercase, on: "hello modiv", performSideEffects: true, selectionContext: ctx)
        XCTAssertFalse(r2.replacedInPlace)
        XCTAssertTrue(r2.copiedToClipboard)
        XCTAssertEqual(r2.replaceStatus, .fallbackCopiedToClipboard)
        XCTAssertEqual(box.copiedTexts, ["HELLO MODIV"])

        // 3. Frontmost app or selection changed -> abort safely (neither replace nor clipboard)
        broker.axReplaceProvider = { _, _, _ in .contextChanged }
        let r3 = broker.executeAction(.lowercase, on: "HELLO", performSideEffects: true, selectionContext: ctx)
        XCTAssertFalse(r3.replacedInPlace)
        XCTAssertFalse(r3.copiedToClipboard)
        XCTAssertEqual(r3.replaceStatus, .contextChanged)
        XCTAssertEqual(box.copiedTexts, ["HELLO MODIV"], "Clipboard must not change when contextChanged aborts")

        broker.teardown()
    }

    // MARK: - B3 Per-App Rules & Ordering

    func testPerAppOverridesDefaultExclusionsAndActionOrdering() {
        var settings = PopActionsSettings()

        // Default password managers & terminals excluded
        XCTAssertNil(settings.effectiveActions(for: "com.1password.1password"))
        XCTAssertNil(settings.effectiveActions(for: "com.bitwarden.desktop"))
        XCTAssertNil(settings.effectiveActions(for: "com.apple.keychainaccess"))
        XCTAssertNil(settings.effectiveActions(for: "com.apple.Terminal"))
        XCTAssertNil(settings.effectiveActions(for: "com.mitchellh.ghostty"))

        // Per-app disabled rule
        settings.appOverrides.append(PopAppOverride(bundleID: "com.apple.Safari", displayName: "Safari", disabled: true))
        XCTAssertNil(settings.effectiveActions(for: "com.apple.Safari"))

        // Per-app custom action subset
        settings.appOverrides.append(
            PopAppOverride(
                bundleID: "com.apple.Notes",
                displayName: "Notes",
                disabled: false,
                customActions: [.copy, .uppercase]
            )
        )
        XCTAssertEqual(settings.effectiveActions(for: "com.apple.Notes"), [.copy, .uppercase])
        XCTAssertEqual(settings.effectiveActions(for: "com.apple.TextEdit"), settings.enabledActions)

        // Ordering
        let initialFirst = settings.enabledActions[0]
        let initialSecond = settings.enabledActions[1]
        settings.moveAction(initialSecond, by: -1)
        XCTAssertEqual(settings.enabledActions[0], initialSecond)
        XCTAssertEqual(settings.enabledActions[1], initialFirst)
    }

    // MARK: - B4 Custom URL Actions & Scheme Validation

    func testCustomActionValidationAndExecution() {
        // Allowed schemes
        if case .success = PopCustomActionValidator.validate(name: "Google", urlTemplate: "https://google.com/search?q={text}") {} else {
            XCTFail("Expected https template to be valid")
        }
        if case .success = PopCustomActionValidator.validate(name: "Local", urlTemplate: "http://localhost:8080/q={text}") {} else {
            XCTFail("Expected http template to be valid")
        }
        if case .success = PopCustomActionValidator.validate(name: "Dictionary", urlTemplate: "dict://{text}") {} else {
            XCTFail("Expected dict template to be valid")
        }

        // Rejected schemes & malformed templates
        func assertFailure(_ name: String, _ template: String, expected: PopCustomActionValidationError, file: StaticString = #filePath, line: UInt = #line) {
            switch PopCustomActionValidator.validate(name: name, urlTemplate: template) {
            case .success:
                XCTFail("Expected failure \(expected)", file: file, line: line)
            case .failure(let actual):
                XCTAssertEqual(actual, expected, file: file, line: line)
            }
        }
        assertFailure("", "https://a.com/{text}", expected: .emptyName)
        assertFailure("Empty", "", expected: .emptyTemplate)
        assertFailure("NoToken", "https://a.com/search", expected: .missingPlaceholder)
        assertFailure("JS", "javascript:alert({text})", expected: .unsupportedScheme("javascript"))
        assertFailure("File", "file:///tmp/{text}", expected: .unsupportedScheme("file"))
        assertFailure("Script", "applescript://com.apple.scripteditor?action={text}", expected: .unsupportedScheme("applescript"))
        assertFailure("NoHost", "https:///search?q={text}", expected: .invalidURL)

        // Execution uses injected urlOpener and RFC 3986 encoding
        final class URLBox: @unchecked Sendable {
            var opened: [URL] = []
        }
        let urlBox = URLBox()
        let broker = PopActionsBroker()
        broker.urlOpener = { url in
            urlBox.opened.append(url)
            return true
        }
        let custom = PopCustomAction(name: "Naver", urlTemplate: "https://search.naver.com/search.naver?query={text}")
        let res = broker.executeCustomAction(custom, on: "A&B + C#1", performSideEffects: true)
        XCTAssertEqual(res.customActionName, "Naver")
        XCTAssertEqual(urlBox.opened.count, 1)
        XCTAssertTrue(urlBox.opened[0].absoluteString.contains("A%26B%20%2B%20C%231"))

        broker.teardown()
    }

    // MARK: - B5 Backward-Compatible Codable

    func testLegacySettingsJSONDecodesWithDefaultsAndSkipsUnknownActions() throws {
        let legacyJSON = """
        {
            "enabled": true,
            "enabledActions": ["copy", "unknownFutureAction", "cleanURL", "copy"],
            "excludedBundleIDs": ["com.apple.Terminal"],
            "autoHideSeconds": 3.0
        }
        """
        let data = try XCTUnwrap(legacyJSON.data(using: .utf8))
        let decoded = try JSONDecoder().decode(PopActionsSettings.self, from: data)

        XCTAssertTrue(decoded.enabled)
        XCTAssertEqual(decoded.enabledActions, [.copy, .cleanURL])
        XCTAssertEqual(decoded.excludedBundleIDs, ["com.apple.Terminal"])
        XCTAssertEqual(decoded.autoHideSeconds, 3.0, accuracy: 0.001)
        XCTAssertTrue(decoded.replaceInPlaceWhenEditable)
        XCTAssertTrue(decoded.appOverrides.isEmpty)
        XCTAssertTrue(decoded.customActions.isEmpty)
    }

    // MARK: - AX Queueing

    func testSelectionReadUsedByMouseGestureCompletes() {
        let broker = PopActionsBroker()
        broker.axReader = { bundleID, _ in
            PopAXSelectionSnapshot(frontmostBundleID: bundleID, selectedText: "picked", isEditable: true)
        }
        let done = expectation(description: "snapshot delivered")
        broker.requestSelectionSnapshot(frontmostBundleID: "com.example.editor") { snapshot in
            XCTAssertEqual(snapshot.selectedText, "picked")
            XCTAssertEqual(snapshot.frontmostBundleID, "com.example.editor")
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testUnresponsiveAppDoesNotBlockSynchronousRead() {
        let broker = PopActionsBroker()
        let release = DispatchSemaphore(value: 0)
        broker.frontmostBundleIDProvider = { "com.example.hung" }
        broker.axReader = { _, _ in
            release.wait()
            return nil
        }
        XCTAssertNil(broker.readSelectionSnapshotViaAX(timeoutSeconds: 0.05))
        release.signal()
    }

    func testReplacementIsNeverWrittenAfterCallerGaveUp() {
        let timedOut = PopReplaceGate()
        XCTAssertTrue(timedOut.abandon())
        XCTAssertFalse(timedOut.beginWrite())

        let writing = PopReplaceGate()
        XCTAssertTrue(writing.beginWrite())
        XCTAssertFalse(writing.abandon())
    }

    // MARK: - Lifecycle Headless Cleanup

    func testHeadlessLifecycleTeardownClearsTransientState() {
        let broker = PopActionsBroker()
        _ = broker.executeAction(.copy, on: "ephemeral text", performSideEffects: false)
        XCTAssertEqual(broker.recentExecutions().count, 1)
        broker.teardown()
        XCTAssertTrue(broker.recentExecutions().isEmpty)
    }

    // MARK: - B6 Browser Domain Exclusions (r59)

    func testDomainMatcherNormalizesAndGuardsSubdomainBoundaries() {
        XCTAssertEqual(PopDomainMatcher.normalizePattern("  *.GitHub.COM  "), "github.com")
        XCTAssertEqual(PopDomainMatcher.normalizePattern("https://docs.github.com/en/actions"), "docs.github.com")
        XCTAssertEqual(PopDomainMatcher.normalizePattern("example.com."), "example.com")
        XCTAssertEqual(PopDomainMatcher.normalizePattern("localhost"), "localhost")
        XCTAssertNil(PopDomainMatcher.normalizePattern(""))
        XCTAssertNil(PopDomainMatcher.normalizePattern("not a domain"))
        XCTAssertNil(PopDomainMatcher.normalizePattern("file:///etc/passwd"))
        XCTAssertNil(PopDomainMatcher.normalizePattern("about:blank"))
        XCTAssertNil(PopDomainMatcher.normalizePattern("javascript:alert(1)"))

        // Exact & subdomain match
        XCTAssertTrue(PopDomainMatcher.matches(host: "https://github.com/ezBuilder/modiv", pattern: "github.com"))
        XCTAssertTrue(PopDomainMatcher.matches(host: "https://gist.github.com/abc", pattern: "github.com"))
        XCTAssertTrue(PopDomainMatcher.matches(host: "https://a.b.example.com/path", pattern: "*.example.com"))

        // Substring false-positive protection
        XCTAssertFalse(PopDomainMatcher.matches(host: "https://notgithub.com/foo", pattern: "github.com"))
        XCTAssertFalse(PopDomainMatcher.matches(host: "https://github.com.evil.org", pattern: "github.com"))

        // Non-http(s) tabs are not excluded
        XCTAssertFalse(PopDomainMatcher.isExcluded(url: "about:blank", excludedDomains: ["blank"]))
        XCTAssertFalse(PopDomainMatcher.isExcluded(url: "file:///tmp/example.com/index.html", excludedDomains: ["example.com"]))
        XCTAssertFalse(PopDomainMatcher.isExcluded(url: nil, excludedDomains: ["example.com"]))
    }

    func testExcludedDomainsEffectiveActionsFailOpenAndPreserveLegacyCodable() throws {
        // Legacy JSON without excludedDomains defaults to []
        let legacyJSON = """
        {
            "enabled": true,
            "enabledActions": ["copy"],
            "excludedBundleIDs": ["com.apple.Terminal"]
        }
        """
        let legacyData = try XCTUnwrap(legacyJSON.data(using: .utf8))
        let legacyDecoded = try JSONDecoder().decode(PopActionsSettings.self, from: legacyData)
        XCTAssertTrue(legacyDecoded.excludedDomains.isEmpty)

        // Normalization & deduplication on decode
        let domainJSON = """
        {
            "enabled": true,
            "excludedDomains": ["*.BANK.example", "https://bank.example/login", "invalid domain", ""]
        }
        """
        let domainData = try XCTUnwrap(domainJSON.data(using: .utf8))
        let settings = try JSONDecoder().decode(PopActionsSettings.self, from: domainData)
        XCTAssertEqual(settings.excludedDomains, ["bank.example"])

        // Excluded domain blocks popup on exact and subdomain tabs
        XCTAssertNil(settings.effectiveActions(for: "com.apple.Safari", activeURL: "https://bank.example/account"))
        XCTAssertNil(settings.effectiveActions(for: "com.google.Chrome", activeURL: "https://secure.bank.example/"))
        // Allowed domain keeps popup active
        XCTAssertEqual(settings.effectiveActions(for: "com.apple.Safari", activeURL: "https://docs.swift.org"), settings.enabledActions)
        // Missing/unreadable URL fails open to app-level rules
        XCTAssertEqual(settings.effectiveActions(for: "com.apple.Safari", activeURL: nil), settings.enabledActions)
        // App exclusion still takes precedence over allowed URL
        XCTAssertNil(settings.effectiveActions(for: "com.1password.1password", activeURL: "https://docs.swift.org"))

        // Broker status exposes count only (never URLs or domain strings)
        let broker = PopActionsBroker()
        broker.updateSettings { $0.excludedDomains = ["bank.example"] }
        XCTAssertTrue(broker.isExcludedDomain(url: "https://sub.bank.example/page"))
        XCTAssertFalse(broker.isExcludedDomain(url: nil))
        let status = broker.execute(command: "popactions.status", arguments: [:])
        XCTAssertEqual(status["excluded_domains_count"] as? Int, 1)
        XCTAssertNil(status["excluded_domains"])
        XCTAssertNil(status["active_url"])
        broker.teardown()
    }
}
