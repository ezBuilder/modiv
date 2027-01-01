import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class LinkRouterRound18Tests: XCTestCase {
    private var tempRoot: URL!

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
    private let edge = InstalledBrowser(
        bundleID: "com.microsoft.edgemac",
        name: "Microsoft Edge",
        appPath: "/Applications/Microsoft Edge.app"
    )
    private let brave = InstalledBrowser(
        bundleID: "com.brave.Browser",
        name: "Brave Browser",
        appPath: "/Applications/Brave Browser.app"
    )
    private let modivSelf = InstalledBrowser(
        bundleID: "com.modiv.app",
        name: "Modiv",
        appPath: "/Applications/Modiv.app"
    )

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-linkrouter-r18-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    // MARK: - 1. Routing Accuracy: Rule Order, Host Boundary, Subdomains & Path Conditions

    func testHostBoundaryPreventsSubstringFalsePositives() {
        XCTAssertTrue(LinkRouterEngine.hostMatches(host: "example.com", domainPattern: "example.com"))
        XCTAssertTrue(LinkRouterEngine.hostMatches(host: "sub.example.com", domainPattern: "example.com"))
        XCTAssertTrue(LinkRouterEngine.hostMatches(host: "a.b.example.com", domainPattern: "example.com"))
        XCTAssertTrue(LinkRouterEngine.hostMatches(host: "EXAMPLE.COM.", domainPattern: "*.example.com"))

        // Must NOT match adjacent or suffix-spoofed domains
        XCTAssertFalse(LinkRouterEngine.hostMatches(host: "notexample.com", domainPattern: "example.com"))
        XCTAssertFalse(LinkRouterEngine.hostMatches(host: "myexample.com", domainPattern: "example.com"))
        XCTAssertFalse(LinkRouterEngine.hostMatches(host: "example.com.evil.org", domainPattern: "example.com"))
    }

    func testPathPrefixBoundaryAndRulePriorityOrder() {
        let router = LinkRouterBroker()
        router.installedBrowsersProvider = { [self.safari, self.chrome, self.brave] }

        let adminRule = LinkRouteRule(
            name: "Admin Path",
            pattern: "example.com",
            pathPrefix: "/admin",
            matchKind: .domainSuffix,
            targetBundleID: chrome.bundleID
        )
        let disabledRule = LinkRouteRule(
            name: "Disabled Override",
            pattern: "example.com",
            matchKind: .domainSuffix,
            targetBundleID: brave.bundleID,
            enabled: false
        )
        let generalRule = LinkRouteRule(
            name: "General Example",
            pattern: "example.com",
            matchKind: .domainSuffix,
            targetBundleID: safari.bundleID
        )
        router.setRules([adminRule, disabledRule, generalRule])

        // Exact path and subpath match /admin
        XCTAssertEqual(router.resolveRoute(urlString: "https://example.com/admin").targetBundleID, chrome.bundleID)
        XCTAssertEqual(router.resolveRoute(urlString: "https://sub.example.com/admin/users").targetBundleID, chrome.bundleID)

        // /admin2 must NOT match /admin segment boundary -> falls through to generalRule
        XCTAssertEqual(router.resolveRoute(urlString: "https://example.com/admin2").targetBundleID, safari.bundleID)

        // notexample.com must NOT match any example.com rule -> default browser
        let spoofed = router.resolveRoute(urlString: "https://notexample.com/admin")
        XCTAssertEqual(spoofed.matchedRuleName, "")
        XCTAssertEqual(spoofed.targetBundleID, safari.bundleID)

        // Reorder rules: moving generalRule above adminRule makes generalRule win
        router.moveRule(from: 2, to: 0)
        XCTAssertEqual(router.resolveRoute(urlString: "https://example.com/admin").targetBundleID, safari.bundleID)
    }

    // MARK: - 2. Safety: Missing Browser Fallback & Self-Loop Protection

    func testMissingBrowserFallsBackWithoutLosingLink() {
        let router = LinkRouterBroker()
        router.selfBundleIDProvider = { "com.modiv.app" }
        router.installedBrowsersProvider = { [self.safari, self.chrome] }
        router.setDefaultBrowserBundleID(safari.bundleID)

        var launched: [(LinkLaunchPlan, URL)] = []
        router.launchExecutor = { plan, url in
            launched.append((plan, url))
            return true
        }

        let rule = LinkRouteRule(
            name: "Uninstalled Firefox",
            pattern: "mozilla.org",
            matchKind: .domainSuffix,
            targetBundleID: "org.mozilla.firefox"
        )
        router.setRules([rule])

        let res = router.openRoutedURL("https://mozilla.org/en-US/?utm_source=test")
        XCTAssertEqual(res.fallbackReason, .missingBrowser)
        XCTAssertEqual(res.targetBundleID, safari.bundleID)
        XCTAssertEqual(launched.count, 1)
        XCTAssertEqual(launched[0].0.targetBundleID, safari.bundleID)
        XCTAssertEqual(launched[0].1.absoluteString, "https://mozilla.org/en-US/")
    }

    func testSelfLoopIntoModivIsBlockedAndReroutedToExternalBrowser() {
        let router = LinkRouterBroker()
        router.selfBundleIDProvider = { "com.modiv.app" }
        router.installedBrowsersProvider = { [self.modivSelf, self.chrome] }
        router.setDefaultBrowserBundleID("com.modiv.app")

        let selfRule = LinkRouteRule(
            name: "Accidental Self Route",
            pattern: "modiv.dev",
            matchKind: .domainSuffix,
            targetBundleID: "com.modiv.app"
        )
        router.setRules([selfRule])

        let res = router.resolveRoute(urlString: "https://modiv.dev/docs")
        XCTAssertEqual(res.fallbackReason, .selfLoopPrevented)
        XCTAssertEqual(res.targetBundleID, chrome.bundleID)
        XCTAssertNotEqual(res.targetBundleID, "com.modiv.app")

        // When ONLY Modiv is present, never loop: return noAvailableBrowser & nil launchPlan
        let isolated = LinkRouterBroker()
        isolated.selfBundleIDProvider = { "com.modiv.app" }
        isolated.installedBrowsersProvider = { [self.modivSelf] }
        isolated.setRules([selfRule])

        let blocked = isolated.resolveRoute(urlString: "https://modiv.dev/docs")
        XCTAssertEqual(blocked.fallbackReason, .noAvailableBrowser)
        XCTAssertNil(blocked.launchPlan)
        XCTAssertTrue(blocked.targetBundleID.isEmpty)
    }

    // MARK: - 3. Auth & Signed URL Protection

    func testTrackerStrippingPreservesLoginOAuthAndSignedURLs() {
        // AWS S3 presigned URL
        let s3URL = "https://bucket.s3.amazonaws.com/report.pdf?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=AKIA&X-Amz-Signature=deadbeef&utm_source=email"
        let s3Clean = LinkRouterEngine.cleanTrackingParameters(
            urlString: s3URL,
            trackingParamNames: LinkRouterBroker.trackingParamNames
        )
        XCTAssertTrue(s3Clean.preservedForAuthOrSignature)
        XCTAssertEqual(s3Clean.cleaned, s3URL)
        XCTAssertTrue(s3Clean.stripped.isEmpty)

        // Azure SAS URL
        let sasURL = "https://acct.blob.core.windows.net/c/file.zip?sv=2022-11-02&se=2026-12-31&sp=r&sig=abc123&si=policy1"
        let sasClean = LinkRouterEngine.cleanTrackingParameters(
            urlString: sasURL,
            trackingParamNames: LinkRouterBroker.trackingParamNames
        )
        XCTAssertTrue(sasClean.preservedForAuthOrSignature)
        XCTAssertEqual(sasClean.cleaned, sasURL)
        XCTAssertTrue(sasClean.stripped.isEmpty)

        // OAuth callback / login URL with `si`, `state`, `code`, `redirect_uri`
        let oauthURL = "https://accounts.example.com/oauth/authorize?client_id=app1&redirect_uri=https%3A%2F%2Fapp.example.com%2Fcb&state=xyz&si=session_hint"
        let oauthClean = LinkRouterEngine.cleanTrackingParameters(
            urlString: oauthURL,
            trackingParamNames: LinkRouterBroker.trackingParamNames
        )
        XCTAssertTrue(oauthClean.preservedForAuthOrSignature)
        XCTAssertEqual(oauthClean.cleaned, oauthURL)

        // Regular marketing URL still strips trackers cleanly
        let normalURL = "https://example.com/post?id=42&utm_source=newsletter&fbclid=abc&gclid=def"
        let normalClean = LinkRouterEngine.cleanTrackingParameters(
            urlString: normalURL,
            trackingParamNames: LinkRouterBroker.trackingParamNames
        )
        XCTAssertFalse(normalClean.preservedForAuthOrSignature)
        XCTAssertEqual(normalClean.stripped.count, 3)
        XCTAssertTrue(normalClean.cleaned.contains("id=42"))
        XCTAssertFalse(normalClean.cleaned.contains("utm_source"))
    }

    // MARK: - 4. Browser Profile Discovery (Read-Only) & Shell-Free Launch Plan

    func testReadOnlyChromiumProfileDiscoveryAndUnsupportedBrowsers() throws {
        // Create mock Local State files for Chrome, Edge, and Brave inside tempRoot
        let chromeDir = tempRoot.appendingPathComponent("Google/Chrome", isDirectory: true)
        let edgeDir = tempRoot.appendingPathComponent("Microsoft Edge", isDirectory: true)
        let braveDir = tempRoot.appendingPathComponent("BraveSoftware/Brave-Browser", isDirectory: true)
        try FileManager.default.createDirectory(at: chromeDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: edgeDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: braveDir, withIntermediateDirectories: true)

        let chromeLocalState = """
        {
          "profile": {
            "info_cache": {
              "Profile 2": { "name": "Work" },
              "Default": { "name": "Personal" },
              "Profile 1": { "name": "Client A" }
            }
          }
        }
        """
        let edgeLocalState = """
        {
          "profile": {
            "info_cache": {
              "Default": { "name": "Edge Default" },
              "Profile 1": { "shortcut_name": "Enterprise" }
            }
          }
        }
        """
        let braveLocalState = """
        {
          "profile": {
            "info_cache": {
              "Default": { "name": "Shields" }
            }
          }
        }
        """

        try chromeLocalState.write(to: chromeDir.appendingPathComponent("Local State"), atomically: true, encoding: .utf8)
        try edgeLocalState.write(to: edgeDir.appendingPathComponent("Local State"), atomically: true, encoding: .utf8)
        try braveLocalState.write(to: braveDir.appendingPathComponent("Local State"), atomically: true, encoding: .utf8)

        let router = LinkRouterBroker()
        router.applicationSupportURLProvider = { self.tempRoot }

        // Support matrix
        XCTAssertTrue(router.supportsProfiles(bundleID: chrome.bundleID))
        XCTAssertTrue(router.supportsProfiles(bundleID: edge.bundleID))
        XCTAssertTrue(router.supportsProfiles(bundleID: brave.bundleID))
        XCTAssertFalse(router.supportsProfiles(bundleID: safari.bundleID))

        // Chrome profiles: Default first, then alphabetical by displayName
        let chromeProfiles = router.discoverProfiles(for: chrome.bundleID)
        XCTAssertEqual(chromeProfiles.map(\.directoryName), ["Default", "Profile 1", "Profile 2"])
        XCTAssertEqual(chromeProfiles.map(\.displayName), ["Personal", "Client A", "Work"])

        // Edge & Brave profiles
        let edgeProfiles = router.discoverProfiles(for: edge.bundleID)
        XCTAssertEqual(edgeProfiles.map(\.displayName), ["Edge Default", "Enterprise"])

        let braveProfiles = router.discoverProfiles(for: brave.bundleID)
        XCTAssertEqual(braveProfiles.map(\.displayName), ["Shields"])

        // Safari returns empty safely
        XCTAssertTrue(router.discoverProfiles(for: safari.bundleID).isEmpty)
    }

    func testProfileLaunchPlanUsesArgumentArrayWithoutShell() {
        let router = LinkRouterBroker()
        router.installedBrowsersProvider = { [self.chrome, self.safari] }

        var capturedPlan: LinkLaunchPlan?
        router.launchExecutor = { plan, _ in
            capturedPlan = plan
            return true
        }

        let workRule = LinkRouteRule(
            name: "Work Chrome Profile",
            pattern: "corp.example.com",
            matchKind: .domainSuffix,
            targetBundleID: chrome.bundleID,
            profileDirectory: "Profile 2"
        )
        router.setRules([workRule])

        let res = router.openRoutedURL("https://corp.example.com/dashboard?utm_campaign=q4")
        XCTAssertEqual(res.profileDirectory, "Profile 2")
        XCTAssertNotNil(capturedPlan)
        XCTAssertEqual(capturedPlan?.executablePath, "/usr/bin/open")
        XCTAssertEqual(capturedPlan?.usesWorkspaceOpen, false)
        XCTAssertEqual(capturedPlan?.arguments, [
            "-na",
            chrome.appPath,
            "--args",
            "--profile-directory=Profile 2",
            "https://corp.example.com/dashboard"
        ])
        // Never uses shell
        XCTAssertFalse(capturedPlan?.executablePath.contains("sh") == true)
    }

    // MARK: - 5. Browser Picker: Headless Ask-Every-Time, Consecutive Queue, Keyboard & Always Rule

    func testAskEveryTimeQueuesConsecutiveLinksAndCreatesAlwaysRuleHeadlessly() {
        let router = LinkRouterBroker()
        router.selfBundleIDProvider = { "com.modiv.app" }
        router.installedBrowsersProvider = { [self.safari, self.chrome] }
        router.applicationSupportURLProvider = { self.tempRoot } // empty temp dir, no real user profiles

        var presented: [(host: String, pending: Int)] = []
        router.onPresentPicker = { req, pending in
            presented.append((req.host, pending))
        }

        var persistedJSON: String?
        router.onPersistRules = { json in
            persistedJSON = json
        }

        var launched: [(LinkLaunchPlan, URL)] = []
        router.launchExecutor = { plan, url in
            launched.append((plan, url))
            return true
        }

        let askRule = LinkRouteRule(
            name: "Ask For Everything",
            pattern: ".",
            matchKind: .contains,
            targetBundleID: safari.bundleID,
            action: .askEveryTime
        )
        router.setRules([askRule])

        // Two links arrive back-to-back while picker is open
        _ = router.openRoutedURL("https://alpha.example.com/one?utm_source=a")
        _ = router.openRoutedURL("https://beta.example.com/two")
        _ = router.openRoutedURL("https://gamma.example.com/three")

        XCTAssertEqual(router.activePickerRequest()?.host, "alpha.example.com")
        XCTAssertEqual(router.pendingPickerCount(), 2)
        XCTAssertEqual(presented.first?.host, "alpha.example.com")

        // Pick Chrome for alpha.example.com with "Always for this site" enabled
        let chromeOpt = LinkPickerOption(bundleID: chrome.bundleID, browserName: chrome.name, appPath: chrome.appPath)
        let pickedAlpha = router.completeActivePicker(option: chromeOpt, alwaysForHost: true)
        XCTAssertEqual(pickedAlpha?.targetBundleID, chrome.bundleID)
        XCTAssertEqual(launched.count, 1)
        XCTAssertEqual(launched[0].1.absoluteString, "https://alpha.example.com/one")

        // Second link (beta.example.com) automatically became active, 1 still pending
        XCTAssertEqual(router.activePickerRequest()?.host, "beta.example.com")
        XCTAssertEqual(router.pendingPickerCount(), 1)

        // Cancel beta -> third link (gamma.example.com) automatically becomes active
        router.cancelActivePicker()
        XCTAssertEqual(router.activePickerRequest()?.host, "gamma.example.com")
        XCTAssertEqual(router.pendingPickerCount(), 0)

        // Pick Safari for gamma -> queue becomes empty
        let safariOpt = LinkPickerOption(bundleID: safari.bundleID, browserName: safari.name, appPath: safari.appPath)
        _ = router.completeActivePicker(option: safariOpt, alwaysForHost: false)
        XCTAssertNil(router.activePickerRequest())
        XCTAssertEqual(router.pendingPickerCount(), 0)
        XCTAssertEqual(launched.count, 2)

        // Verify "Always for alpha.example.com" persisted & routes directly without asking
        XCTAssertNotNil(persistedJSON)
        XCTAssertEqual(router.currentRules().first?.pattern, "alpha.example.com")
        let nextAlpha = router.resolveRoute(urlString: "https://alpha.example.com/next")
        XCTAssertEqual(nextAlpha.action, .openBrowser)
        XCTAssertEqual(nextAlpha.targetBundleID, chrome.bundleID)
    }

    func testPickerQueueKeyboardNavigationAndClampedOrigin() {
        var queue = LinkPickerQueue()
        let opt1 = LinkPickerOption(bundleID: safari.bundleID, browserName: safari.name, appPath: safari.appPath)
        let opt2 = LinkPickerOption(bundleID: chrome.bundleID, browserName: chrome.name, profileDirectory: "Profile 1", profileName: "Work", appPath: chrome.appPath)
        let opt3 = LinkPickerOption(bundleID: brave.bundleID, browserName: brave.name, appPath: brave.appPath)

        let req = LinkPickerRequest(
            originalURL: "https://docs.example.com",
            cleanedURL: "https://docs.example.com",
            host: "docs.example.com",
            strippedParams: [],
            matchedRuleName: "Ask",
            options: [opt1, opt2, opt3]
        )

        XCTAssertTrue(queue.enqueue(req))
        XCTAssertEqual(queue.selectedIndex, 0)

        // Down arrow moves to 1, Up arrow wraps from 0 -> 2
        XCTAssertEqual(queue.handleKey(.moveDown), .selectionChanged(1))
        XCTAssertEqual(queue.handleKey(.moveUp), .selectionChanged(0))
        XCTAssertEqual(queue.handleKey(.moveUp), .selectionChanged(2))

        // Toggle always & confirm picks opt3 with always == true
        XCTAssertEqual(queue.handleKey(.toggleAlways), .alwaysToggled(true))
        XCTAssertEqual(queue.handleKey(.confirm), .picked(option: opt3, alwaysForHost: true))

        // Number key 2 picks opt2 immediately
        XCTAssertEqual(queue.handleKey(.number(2)), .picked(option: opt2, alwaysForHost: true))

        // Esc cancels
        XCTAssertEqual(queue.handleKey(.cancel), .cancelled)

        // Clamped panel origin stays inside visibleFrame even at screen edges
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 380, height: 280)
        let cornerOrigin = LinkRouterEngine.clampedPanelOrigin(cursor: CGPoint(x: 1435, y: 10), panelSize: size, visibleFrame: screen)
        XCTAssertGreaterThanOrEqual(cornerOrigin.x, screen.minX + 12)
        XCTAssertLessThanOrEqual(cornerOrigin.x + size.width, screen.maxX - 12)
        XCTAssertGreaterThanOrEqual(cornerOrigin.y, screen.minY + 12)
        XCTAssertLessThanOrEqual(cornerOrigin.y + size.height, screen.maxY - 12)
    }

    // MARK: - 6. Legacy JSON Backward Compatibility

    func testLegacyLinkRouteRuleJSONDecodesCleanly() throws {
        let legacyJSON = """
        [
          {
            "id": "11111111-1111-1111-1111-111111111111",
            "name": "Legacy GitHub Rule",
            "pattern": "github.com",
            "matchKind": "domainSuffix",
            "targetBundleID": "com.google.Chrome",
            "stripTrackers": true,
            "enabled": true
          }
        ]
        """
        let decoded = try JSONDecoder().decode([LinkRouteRule].self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].name, "Legacy GitHub Rule")
        XCTAssertEqual(decoded[0].pattern, "github.com")
        XCTAssertNil(decoded[0].pathPrefix)
        XCTAssertNil(decoded[0].profileDirectory)
        XCTAssertEqual(decoded[0].action, .openBrowser)
        XCTAssertTrue(decoded[0].requiredModifiers.isEmpty)
        XCTAssertTrue(decoded[0].stripTrackers)
        XCTAssertTrue(decoded[0].enabled)
    }

    func testModifierKeyConditionMatching() {
        let chrome = InstalledBrowser(bundleID: "com.google.Chrome", name: "Chrome", appPath: "/Applications/Google Chrome.app")
        let firefox = InstalledBrowser(bundleID: "org.mozilla.firefox", name: "Firefox", appPath: "/Applications/Firefox.app")
        let safari = InstalledBrowser(bundleID: "com.apple.Safari", name: "Safari", appPath: "/Applications/Safari.app")

        let cmdShiftRule = LinkRouteRule(
            name: "GitHub Cmd+Shift",
            pattern: "github.com",
            targetBundleID: firefox.bundleID,
            requiredModifiers: [.command, .shift]
        )
        let cmdRule = LinkRouteRule(
            name: "GitHub Cmd",
            pattern: "github.com",
            targetBundleID: chrome.bundleID,
            requiredModifiers: [.command]
        )
        let defaultRule = LinkRouteRule(
            name: "GitHub Default",
            pattern: "github.com",
            targetBundleID: safari.bundleID
        )

        let router = LinkRouterBroker()
        router.installedBrowsersProvider = { [chrome, firefox, safari] }
        router.setRules([cmdShiftRule, cmdRule, defaultRule])
        router.launchExecutor = { _, _ in true }

        XCTAssertEqual(router.resolveRoute(urlString: "https://github.com/apple/swift", modifiers: []).targetBundleID, safari.bundleID)
        XCTAssertEqual(router.resolveRoute(urlString: "https://github.com/apple/swift", modifiers: [.option]).targetBundleID, safari.bundleID)
        XCTAssertEqual(router.resolveRoute(urlString: "https://github.com/apple/swift", modifiers: [.command]).targetBundleID, chrome.bundleID)
        XCTAssertEqual(router.resolveRoute(urlString: "https://github.com/apple/swift", modifiers: [.command, .option]).targetBundleID, chrome.bundleID)
        XCTAssertEqual(router.resolveRoute(urlString: "https://github.com/apple/swift", modifiers: [.command, .shift]).targetBundleID, firefox.bundleID)

        router.activeModifiersProvider = { [.command, .shift] }
        XCTAssertEqual(router.openRoutedURL("https://github.com/apple/swift").targetBundleID, firefox.bundleID)

        XCTAssertEqual(LinkRouterBroker.currentActiveModifiers(from: [.command, .shift, .control]), [.command, .shift])
    }

    // MARK: - 7. 10-Language Localization Parity & No Legacy isKo

    func testLinkRouterLocalizationParityAcrossAll10Languages() throws {
        let enKeys = Set(L10nLinkRouterTables.enTable.keys)
        XCTAssertGreaterThanOrEqual(enKeys.count, 40)

        for lang in ResolvedLanguage.allCases {
            let table = L10nLinkRouterTables.table(for: lang)
            let missing = enKeys.subtracting(table.keys)
            XCTAssertTrue(missing.isEmpty, "Language \(lang.rawValue) missing LinkRouter keys: \(missing.sorted())")
            for key in enKeys {
                let value = L10n.t(key, lang: lang)
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(lang.rawValue).\(key)")
                XCTAssertNotEqual(value, key, "Key \(key) not wired in L10n.t for \(lang.rawValue)")
            }
        }

        // Verify zero `isKo` remains in Sources/Modiv/Flagships/LinkRouter
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let linkRouterDir = root.appendingPathComponent("Sources/Modiv/Flagships/LinkRouter")
        let files = try FileManager.default.contentsOfDirectory(at: linkRouterDir, includingPropertiesForKeys: nil)
        for file in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(text.contains("isKo"), "Legacy isKo found in \(file.lastPathComponent)")
        }
    }
}
