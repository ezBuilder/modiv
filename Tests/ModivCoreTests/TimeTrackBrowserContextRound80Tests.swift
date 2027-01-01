import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class TimeTrackBrowserContextRound80Tests: XCTestCase {
    func testStripURLQueryFragmentAndSchemes() {
        let cases: [(String?, String?)] = [
            ("https://github.com/ezBuilder/modiv/pulls?state=open&page=2#issuecomment-123", "https://github.com/ezBuilder/modiv/pulls"),
            ("HTTP://EXAMPLE.COM/docs/guide?session=[REDACTED]", "http://example.com/docs/guide"),
            ("developer.apple.com/documentation/applicationservices?language=swift#overview", "https://developer.apple.com/documentation/applicationservices"),
            ("https://example.com/path#section", "https://example.com/path"),
            ("javascript:alert(1)", nil),
            ("data:text/html,<h1>x</h1>", nil),
            ("about:blank", nil),
            ("chrome://settings/privacy", nil),
            ("not a url", nil),
            ("   ", nil)
        ]
        for (input, expected) in cases {
            XCTAssertEqual(TimeTrackBrowserContextEngine.stripURLQueryAndFragment(input), expected)
        }
        let truncated = TimeTrackBrowserContextEngine.stripURLQueryAndFragment("https://example.com/" + String(repeating: "a", count: 700) + "?x=1#y")
        XCTAssertEqual(truncated?.count, TimeTrackBrowserContextEngine.maxURLLength)
        XCTAssertFalse(truncated?.contains("?") ?? true)
        XCTAssertFalse(truncated?.contains("#") ?? true)
    }

    func testNormalizeDocumentTitle() {
        XCTAssertEqual(TimeTrackBrowserContextEngine.normalizeDocumentTitle("  Spec\t\nDraft   v2  "), "Spec Draft v2")
        XCTAssertNil(TimeTrackBrowserContextEngine.normalizeDocumentTitle("   \n\t  "))
        XCTAssertEqual(
            TimeTrackBrowserContextEngine.normalizeDocumentTitle(String(repeating: "T", count: 400))?.count,
            TimeTrackBrowserContextEngine.maxTitleLength
        )
    }

    func testPrivateBrowsingDetection() {
        let privateCases: [(String, String, [String])] = [
            ("com.google.Chrome", "New Tab - Google Chrome (Incognito)", []),
            ("com.apple.Safari", "Docs — Private Browsing", []),
            ("org.mozilla.firefox", "Example — Private Window", []),
            ("com.microsoft.edgemac", "Search - InPrivate", []),
            ("com.google.Chrome", "새 탭 - Chrome (시크릿)", []),
            ("com.apple.Safari", "検索 — プライベートブラウズ", []),
            ("com.google.Chrome", "新标签页 - 无痕模式", []),
            ("com.google.Chrome", "Neuer Tab - Inkognito", []),
            ("com.apple.Safari", "Article - Private", []),
            ("com.google.Chrome", "Internal Portal", ["browser_otr_window"])
        ]
        for (bid, title, hints) in privateCases {
            XCTAssertTrue(TimeTrackBrowserContextEngine.isPrivateBrowsingWindow(bundleID: bid, windowTitle: title, axHints: hints), title)
        }
        XCTAssertFalse(TimeTrackBrowserContextEngine.isPrivateBrowsingWindow(bundleID: "com.google.Chrome", windowTitle: "Private Equity News - Google Chrome"))
        XCTAssertFalse(TimeTrackBrowserContextEngine.isPrivateBrowsingWindow(bundleID: "com.apple.dt.Xcode", windowTitle: "PrivateClass.swift"))
    }

    func testExcludedAppsMatching() {
        let excluded = TimeTrackBrowserContextEngine.normalizeExcludedEntries([
            "  com.1password.1password  ", "COM.1PASSWORD.1PASSWORD", "Signal", "", "com.apple.keychain."
        ])
        XCTAssertEqual(excluded, ["com.1password.1password", "signal", "com.apple.keychain."])
        XCTAssertTrue(TimeTrackBrowserContextEngine.isExcludedApp(bundleID: "com.1password.1password", appName: "1Password", excludedEntries: excluded))
        XCTAssertTrue(TimeTrackBrowserContextEngine.isExcludedApp(bundleID: "com.1password.1password.helper", appName: "1Password Helper", excludedEntries: excluded))
        XCTAssertTrue(TimeTrackBrowserContextEngine.isExcludedApp(bundleID: "org.whispersystems.signal-desktop", appName: "Signal", excludedEntries: excluded))
        XCTAssertTrue(TimeTrackBrowserContextEngine.isExcludedApp(bundleID: "com.apple.keychain.access", appName: "Keychain Access", excludedEntries: excluded))
        XCTAssertFalse(TimeTrackBrowserContextEngine.isExcludedApp(bundleID: "com.google.Chrome", appName: "Google Chrome", excludedEntries: excluded))
    }

    func testBrokerDefaultsOffAXGateSplitPersistenceAndRetentionPurge() {
        let broker = TimeTrackerBroker()
        XCTAssertFalse(broker.browserContextTrackingEnabled())
        XCTAssertTrue(broker.currentExcludedBrowserContextApps().isEmpty)

        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var mono = 100.0
        var activeApp: (bundleID: String, appName: String) = ("com.google.Chrome", "Google Chrome")
        var snapshot: TimeTrackRawAXSnapshot? = TimeTrackRawAXSnapshot(windowTitle: "Page A", addressBarValue: "https://example.com/a?q=1#h")
        var axTrusted = false
        broker.wallDateProvider = { now }
        broker.monotonicSecondsProvider = { mono }
        broker.idleSecondsProvider = { 0.1 }
        broker.frontmostAppProvider = { activeApp }
        broker.windowContextProvider = { _, _, _ in snapshot }
        broker.accessibilityTrustedProvider = { axTrusted }

        XCTAssertEqual(broker.sampleTick(), .anchored)
        func step() { now = now.addingTimeInterval(5); mono += 5; _ = broker.sampleTick() }

        step() // Default OFF -> nil
        XCTAssertNil(broker.currentSessions().last?.browserURL)
        XCTAssertNil(broker.currentSessions().last?.documentTitle)

        broker.setBrowserContextTrackingEnabled(true)
        step() // Enabled without AX -> nil
        XCTAssertNil(broker.currentSessions().last?.browserURL)

        axTrusted = true
        step() // Enabled with AX -> sanitized URL & title
        XCTAssertEqual(broker.currentSessions().last?.browserURL, "https://example.com/a")
        XCTAssertEqual(broker.currentSessions().last?.documentTitle, "Page A")

        snapshot = TimeTrackRawAXSnapshot(windowTitle: "Page B", addressBarValue: "https://example.com/b?foo=bar#sec")
        step() // New URL splits segment
        XCTAssertEqual(broker.currentSessions().last?.browserURL, "https://example.com/b")
        XCTAssertEqual(broker.currentSessions().last?.documentTitle, "Page B")

        snapshot = TimeTrackRawAXSnapshot(windowTitle: "Hidden - Google Chrome (Incognito)", addressBarValue: "https://secret.example.com/?a=1")
        step() // Incognito -> nil
        XCTAssertNil(broker.currentSessions().last?.browserURL)

        broker.addExcludedBrowserContextApp("com.apple.Safari")
        activeApp = ("com.apple.Safari", "Safari")
        snapshot = TimeTrackRawAXSnapshot(windowTitle: "Bank", addressBarValue: "https://bank.example.com/dashboard?id=99")
        step() // Excluded -> nil
        XCTAssertNil(broker.currentSessions().last?.browserURL)

        let restored = TimeTrackerBroker()
        if case .loaded = restored.importJSON(broker.exportJSON()) {
            XCTAssertTrue(restored.browserContextTrackingEnabled())
            XCTAssertEqual(restored.currentExcludedBrowserContextApps(), ["com.apple.safari"])
            XCTAssertTrue(restored.currentSessions().contains { $0.browserURL == "https://example.com/a" && $0.documentTitle == "Page A" })
        } else {
            XCTFail("Expected .loaded")
        }
        XCTAssertGreaterThan(restored.pruneExpiredSessions(referenceDate: now.addingTimeInterval(400 * 86_400), calendar: Calendar(identifier: .gregorian)), 0)
        XCTAssertTrue(restored.currentSessions().isEmpty)

        let fromLegacy = TimeTrackerBroker()
        _ = fromLegacy.importJSON(#"{"version":2,"dailyBuckets":{},"rules":[],"isTracking":true,"retentionDays":365,"idleCutoffSeconds":120}"#)
        XCTAssertFalse(fromLegacy.browserContextTrackingEnabled())
        XCTAssertTrue(fromLegacy.currentExcludedBrowserContextApps().isEmpty)
    }

    func testCSVExportAndTenLanguageParity() {
        let broker = TimeTrackerBroker()
        broker.setBrowserContextTrackingEnabled(true)
        broker.recordSample(
            bundleID: "com.google.Chrome", appName: "Google Chrome", durationSeconds: 30,
            now: Date(timeIntervalSince1970: 1_800_000_000), idleSeconds: 0,
            browserURL: "https://example.com/page?q=drop#frag", documentTitle: "=SUM(A1:A2)"
        )
        let csv = broker.exportCSV()
        XCTAssertTrue(csv.contains("browser_url,document_title"))
        XCTAssertTrue(csv.contains("https://example.com/page"))
        XCTAssertFalse(csv.contains("?q=drop"))
        XCTAssertFalse(csv.contains("#frag"))
        XCTAssertTrue(csv.contains("'=SUM(A1:A2)"))

        let keys = [
            "timetrack.browser_toggle.title", "timetrack.browser_toggle.subtitle",
            "timetrack.browser_toggle.ax_required", "timetrack.browser_excluded.title",
            "timetrack.browser_excluded.placeholder", "timetrack.browser_excluded.add",
            "timetrack.browser_excluded.empty", "timetrack.browser_excluded.remove",
            "timetrack.toast.excluded_added", "timetrack.toast.excluded_removed"
        ]
        for lang in ResolvedLanguage.allCases {
            let table = L10nTimeTrackTables.table(for: lang)
            for k in keys {
                XCTAssertFalse((table[k] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Missing \(k) for \(lang)")
            }
        }
    }
}
