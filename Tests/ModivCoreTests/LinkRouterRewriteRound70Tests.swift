import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class LinkRouterRewriteRound70Tests: XCTestCase {
    private let safari = InstalledBrowser(
        bundleID: "com.apple.Safari",
        name: "Safari",
        appPath: "/Applications/Safari.app"
    )
    private let chrome = InstalledBrowser(
        bundleID: "com.google.Chrome",
        name: "Google Chrome",
        appPath: "/Applications/Google Chrome.app"
    )

    func testRewriteDefaultsToDisabled() {
        let router = LinkRouterBroker()
        router.installedBrowsersProvider = { [self.safari, self.chrome] }
        XCTAssertFalse(router.isRewriteEnabled())

        let rule = LinkRewriteRule(
            name: "Rewrite Old Host",
            pattern: "^https://old\\.example\\.com/(.*)$",
            replacement: "https://new.example.com/$1",
            enabled: true
        )
        XCTAssertNil(router.setRewriteRules([rule]))
        router.setRules([
            LinkRouteRule(name: "New Host Chrome", pattern: "new.example.com", targetBundleID: chrome.bundleID),
            LinkRouteRule(name: "Fallback Safari", pattern: ".", matchKind: .contains, targetBundleID: safari.bundleID)
        ])

        let res = router.resolveRoute(urlString: "https://old.example.com/docs/1")
        XCTAssertNil(res.rewrittenURL)
        XCTAssertEqual(res.rewriteSkipReason, .disabled)
        XCTAssertEqual(res.cleanedURL, "https://old.example.com/docs/1")
        XCTAssertEqual(res.targetBundleID, safari.bundleID)
    }

    func testRegexCaptureRewriteHappensBeforeRouting() {
        let router = LinkRouterBroker()
        router.installedBrowsersProvider = { [self.safari, self.chrome] }
        router.setRewriteEnabled(true)

        let rule = LinkRewriteRule(
            name: "Old To GitHub",
            pattern: "^https://code\\.internal/([^/]+)/(.*)$",
            replacement: "https://github.com/$1/$2",
            enabled: true
        )
        XCTAssertNil(router.addRewriteRule(rule))
        router.setRules([
            LinkRouteRule(name: "GitHub Chrome", pattern: "github.com", targetBundleID: chrome.bundleID),
            LinkRouteRule(name: "Fallback Safari", pattern: ".", matchKind: .contains, targetBundleID: safari.bundleID)
        ])

        let res = router.resolveRoute(urlString: "https://code.internal/apple/swift?utm_source=chat")
        XCTAssertEqual(res.originalURL, "https://code.internal/apple/swift?utm_source=chat")
        XCTAssertEqual(res.rewrittenURL, "https://github.com/apple/swift?utm_source=chat")
        XCTAssertEqual(res.cleanedURL, "https://github.com/apple/swift")
        XCTAssertEqual(res.appliedRewriteRules, ["Old To GitHub"])
        XCTAssertEqual(res.matchedRuleName, "GitHub Chrome")
        XCTAssertEqual(res.targetBundleID, chrome.bundleID)
    }

    func testInvalidRegexRejectedOnValidationAndSave() {
        XCTAssertEqual(LinkRouterRewriteLogic.validateRule(pattern: "   ", replacement: "https://example.com/$1"), .emptyPattern)
        XCTAssertEqual(
            LinkRouterRewriteLogic.validateRule(
                pattern: String(repeating: "a", count: LinkRouterRewriteLogic.maxPatternLength + 1),
                replacement: "https://example.com"
            ),
            .patternTooLong
        )
        XCTAssertEqual(
            LinkRouterRewriteLogic.validateRule(
                pattern: "^https://example\\.com/(.*)$",
                replacement: String(repeating: "b", count: LinkRouterRewriteLogic.maxReplacementLength + 1)
            ),
            .replacementTooLong
        )

        if case .invalidRegex = LinkRouterRewriteLogic.validateRule(pattern: "(unclosed", replacement: "https://example.com/$1") {
            // Expected
        } else {
            XCTFail("Expected invalidRegex error for unclosed group")
        }

        let router = LinkRouterBroker()
        var persistedCount = 0
        router.onPersistRewriteRules = { _ in persistedCount += 1 }
        let badRule = LinkRewriteRule(name: "Bad", pattern: "[invalid", replacement: "https://example.com", enabled: true)
        XCTAssertNotNil(router.setRewriteRules([badRule]))
        XCTAssertTrue(router.currentRewriteRules().isEmpty)
        XCTAssertEqual(persistedCount, 0)
    }

    func testNonHTTPSchemesAreBlocked() {
        let schemes = ["javascript:alert(1)", "file:///etc/passwd", "data:text/html,hi", "ftp://example.com/file"]
        for badOutput in schemes {
            let rule = LinkRewriteRule(
                name: "Bad Scheme",
                pattern: "^https://example\\.com/.*$",
                replacement: badOutput,
                enabled: true
            )
            let res = LinkRouterRewriteLogic.applyRules(
                to: "https://example.com/page",
                rules: [rule],
                enabled: true
            )
            XCTAssertFalse(res.didRewrite, "Scheme output should be blocked: \(badOutput)")
            XCTAssertEqual(res.rewrittenURL, "https://example.com/page")
            XCTAssertEqual(res.skipReason, .blockedOutputScheme)
            XCTAssertEqual(res.blockedRuleNames, ["Bad Scheme"])
        }

        let nonHTTPInput = "mailto:user@example.com"
        let inputRes = LinkRouterRewriteLogic.applyRules(
            to: nonHTTPInput,
            rules: [LinkRewriteRule(name: "Any", pattern: ".*", replacement: "https://example.com", enabled: true)],
            enabled: true
        )
        XCTAssertFalse(inputRes.didRewrite)
        XCTAssertEqual(inputRes.rewrittenURL, nonHTTPInput)
        XCTAssertEqual(inputRes.skipReason, .unsupportedInputScheme)
    }

    func testProtectedAuthAndSignedURLsAreNotRewritten() {
        let s3URL = "https://bucket.s3.amazonaws.com/doc.pdf?X-Amz-Credential=[REDACTED]&X-Amz-Signature=[REDACTED]"
        let oauthURL = "https://accounts.example.com/oauth/authorize?client_id=app1&redirect_uri=https%3A%2F%2Fapp.example.com%2Fcb&state=xyz"
        let rule = LinkRewriteRule(
            name: "Rewrite All",
            pattern: "^[REDACTED_URL]",
            replacement: "https://mirror.example.com/$1/$2",
            enabled: true
        )

        for protected in [s3URL, oauthURL] {
            let res = LinkRouterRewriteLogic.applyRules(to: protected, rules: [rule], enabled: true)
            XCTAssertFalse(res.didRewrite)
            XCTAssertEqual(res.rewrittenURL, protected)
            XCTAssertEqual(res.skipReason, .protectedAuthOrSignature)
        }
    }

    func testSinglePassNoRecursionAndLengthCap() {
        let expandOnce = LinkRewriteRule(
            name: "Expand Once",
            pattern: "^https://example\\.com/(.*)$",
            replacement: "https://sub.example.com/$1",
            enabled: true
        )
        let firstRes = LinkRouterRewriteLogic.applyRules(
            to: "https://example.com/a",
            rules: [expandOnce],
            enabled: true
        )
        XCTAssertTrue(firstRes.didRewrite)
        XCTAssertEqual(firstRes.rewrittenURL, "https://sub.example.com/a")
        XCTAssertEqual(firstRes.appliedRuleNames, ["Expand Once"])

        // Rule order is strictly single-pass; earlier rule does not re-run after later rule matches
        let ruleA = LinkRewriteRule(name: "A", pattern: "alpha\\.example\\.com", replacement: "beta.example.com", enabled: true)
        let ruleB = LinkRewriteRule(name: "B", pattern: "beta\\.example\\.com", replacement: "alpha.example.com", enabled: true)
        let cycleRes = LinkRouterRewriteLogic.applyRules(
            to: "https://alpha.example.com/path",
            rules: [ruleA, ruleB],
            enabled: true
        )
        XCTAssertEqual(cycleRes.rewrittenURL, "https://alpha.example.com/path")
        XCTAssertEqual(cycleRes.appliedRuleNames, ["A", "B"])

        // Input length cap
        let longPath = String(repeating: "x", count: LinkRouterRewriteLogic.maxInputURLLength + 10)
        let tooLongURL = "https://example.com/\(longPath)"
        let lenRes = LinkRouterRewriteLogic.applyRules(to: tooLongURL, rules: [expandOnce], enabled: true)
        XCTAssertFalse(lenRes.didRewrite)
        XCTAssertEqual(lenRes.rewrittenURL, tooLongURL)
        XCTAssertEqual(lenRes.skipReason, .inputTooLong)
    }

    func testRewriteRuleJSONImportDropsInvalidRegexAndDecodesDefaultDisabled() {
        let rawJSON = """
        [
          { "name": "Valid", "pattern": "^https://a\\\\.example/(.*)$", "replacement": "https://b.example/$1" },
          { "name": "Bad", "pattern": "[unclosed", "replacement": "https://b.example" }
        ]
        """
        let router = LinkRouterBroker()
        let imported = router.importRewriteRulesJSON(rawJSON)
        XCTAssertEqual(imported.items.count, 1)
        XCTAssertEqual(imported.droppedCount, 1)
        XCTAssertEqual(imported.items[0].name, "Valid")
        XCTAssertFalse(imported.items[0].enabled)
    }

    func testRewriteLocalizationParityAcrossAll10Languages() {
        let rewriteKeys = L10nLinkRouterTables.enTable.keys.filter { $0.hasPrefix("linkrouter.rewrite.") }
        XCTAssertGreaterThanOrEqual(rewriteKeys.count, 18)

        for lang in ResolvedLanguage.allCases {
            let table = L10nLinkRouterTables.table(for: lang)
            for key in rewriteKeys {
                let value = table[key] ?? ""
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Missing \(lang.rawValue).\(key)")
            }
        }
    }
}
