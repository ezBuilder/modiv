import AppKit
import Foundation

// MARK: - Smart Link & Browser Router Models (OpenIn + Choosy + Velja + Finicky Replacement)

public struct InstalledBrowser: Identifiable, Codable, Sendable, Equatable {
    public var id: String { bundleID }
    public let bundleID: String
    public let name: String
    public let appPath: String

    public init(bundleID: String, name: String, appPath: String) {
        self.bundleID = bundleID
        self.name = name
        self.appPath = appPath
    }
}

public enum LinkMatchKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case domainSuffix
    case contains
    case regex

    public var id: String { rawValue }
    public var titleKo: String {
        switch self {
        case .domainSuffix: return "도메인 일치"
        case .contains: return "문자열 포함"
        case .regex: return "정규식"
        }
    }
}

public struct LinkRouteRule: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    public var pattern: String
    public var pathPrefix: String?
    public var matchKind: LinkMatchKind
    public var targetBundleID: String
    public var profileDirectory: String?
    public var action: LinkRouteAction
    public var requiredModifiers: Set<LinkRouteModifier>
    public var stripTrackers: Bool
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        pattern: String,
        pathPrefix: String? = nil,
        matchKind: LinkMatchKind = .domainSuffix,
        targetBundleID: String,
        profileDirectory: String? = nil,
        action: LinkRouteAction = .openBrowser,
        requiredModifiers: Set<LinkRouteModifier> = [],
        stripTrackers: Bool = true,
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.pathPrefix = pathPrefix
        self.matchKind = matchKind
        self.targetBundleID = targetBundleID
        self.profileDirectory = profileDirectory
        self.action = action
        self.requiredModifiers = requiredModifiers
        self.stripTrackers = stripTrackers
        self.enabled = enabled
    }

    enum CodingKeys: String, CodingKey {
        case id, name, pattern, pathPrefix, matchKind, targetBundleID, profileDirectory, action, requiredModifiers, stripTrackers, enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decode(String.self, forKey: .name)
        self.pattern = try c.decode(String.self, forKey: .pattern)
        self.pathPrefix = try c.decodeIfPresent(String.self, forKey: .pathPrefix)
        self.matchKind = try c.decodeIfPresent(LinkMatchKind.self, forKey: .matchKind) ?? .domainSuffix
        self.targetBundleID = try c.decodeIfPresent(String.self, forKey: .targetBundleID) ?? "com.apple.Safari"
        self.profileDirectory = try c.decodeIfPresent(String.self, forKey: .profileDirectory)
        self.action = try c.decodeIfPresent(LinkRouteAction.self, forKey: .action) ?? .openBrowser
        self.requiredModifiers = try c.decodeIfPresent(Set<LinkRouteModifier>.self, forKey: .requiredModifiers) ?? []
        self.stripTrackers = try c.decodeIfPresent(Bool.self, forKey: .stripTrackers) ?? true
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }

    public static let builtInDefaults: [LinkRouteRule] = [
        LinkRouteRule(name: "개발 · GitHub / Localhost", pattern: "github.com", matchKind: .domainSuffix, targetBundleID: "com.google.Chrome"),
        LinkRouteRule(name: "Google Meet 화상회의", pattern: "meet.google.com", matchKind: .domainSuffix, targetBundleID: "com.google.Chrome"),
        LinkRouteRule(name: "Figma 디자인 링크", pattern: "figma.com", matchKind: .domainSuffix, targetBundleID: "com.figma.Desktop"),
        LinkRouteRule(name: "일반 웹 링크", pattern: ".", matchKind: .contains, targetBundleID: "com.apple.Safari")
    ]
}

public struct LinkRouteResult: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let originalURL: String
    public let cleanedURL: String
    public let strippedParams: [String]
    public let matchedRuleName: String
    public let targetBundleID: String
    public let profileDirectory: String?
    public let action: LinkRouteAction
    public let fallbackReason: LinkRouteFallbackReason
    public let preservedForAuthOrSignature: Bool
    public let rewrittenURL: String?
    public let appliedRewriteRules: [String]
    public let rewriteSkipReason: LinkRewriteSkipReason
    public let launchPlan: LinkLaunchPlan?
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        originalURL: String,
        cleanedURL: String,
        strippedParams: [String],
        matchedRuleName: String,
        targetBundleID: String,
        profileDirectory: String? = nil,
        action: LinkRouteAction = .openBrowser,
        fallbackReason: LinkRouteFallbackReason = .none,
        preservedForAuthOrSignature: Bool = false,
        rewrittenURL: String? = nil,
        appliedRewriteRules: [String] = [],
        rewriteSkipReason: LinkRewriteSkipReason = .none,
        launchPlan: LinkLaunchPlan? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.originalURL = originalURL
        self.cleanedURL = cleanedURL
        self.strippedParams = strippedParams
        self.matchedRuleName = matchedRuleName
        self.targetBundleID = targetBundleID
        self.profileDirectory = profileDirectory
        self.action = action
        self.fallbackReason = fallbackReason
        self.preservedForAuthOrSignature = preservedForAuthOrSignature
        self.rewrittenURL = rewrittenURL
        self.appliedRewriteRules = appliedRewriteRules
        self.rewriteSkipReason = rewriteSkipReason
        self.launchPlan = launchPlan
        self.timestamp = timestamp
    }
}

// MARK: - LinkRouterBroker

public final class LinkRouterBroker: @unchecked Sendable {
    public static let shared = LinkRouterBroker()

    /// 30+ 대표적인 URL 추적 파라미터 화이트리스트 제거 집합
    public static let trackingParamNames: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "utm_id", "utm_reader",
        "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "ttclid",
        "mc_cid", "mc_eid", "igshid", "si", "ref_src", "ref_url", "mkt_tok",
        "_hsenc", "_hsmi", "vero_id", "vero_conv", "spm", "scm", "oly_anon_id", "oly_enc_id",
        "__s", "rb_clickid", "s_cid", "wickedid", "twclid"
    ]

    private let lock = NSLock()
    private var rules: [LinkRouteRule] = LinkRouteRule.builtInDefaults
    private var rewriteEnabled: Bool = false
    private var rewriteRules: [LinkRewriteRule] = []
    private var defaultBrowserBundleID: String = "com.apple.Safari"
    private var history: [LinkRouteResult] = []
    private var pickerQueue = LinkPickerQueue()

    public var onPersistRules: (@Sendable (String) -> Void)?
    public var onBackupCorruptRules: (@Sendable (String) -> Bool)?
    private var rulesPersistenceGuard = ResilientPersistenceGuard()
    public var onRulesChanged: (@Sendable ([LinkRouteRule]) -> Void)?
    public var onPersistRewriteEnabled: (@Sendable (Bool) -> Void)?
    public var onPersistRewriteRules: (@Sendable (String) -> Void)?
    public var onBackupCorruptRewriteRules: (@Sendable (String) -> Bool)?
    private var rewriteRulesPersistenceGuard = ResilientPersistenceGuard()
    public var onRewriteRulesChanged: (@Sendable ([LinkRewriteRule]) -> Void)?
    public var onPresentPicker: (@Sendable (LinkPickerRequest, Int) -> Void)?

    /// Test & runtime injection hooks (never touch real browsers or user folders in tests).
    public var selfBundleIDProvider: @Sendable () -> String? = { Bundle.main.bundleIdentifier }
    public var installedBrowsersProvider: (@Sendable () -> [InstalledBrowser])?
    public var applicationSupportURLProvider: (@Sendable () -> URL?)?
    public var activeModifiersProvider: @Sendable () -> Set<LinkRouteModifier> = { LinkRouterBroker.currentActiveModifiers() }
    public var launchExecutor: (@Sendable (LinkLaunchPlan, URL) -> Bool)?

    public init() {}

    public func currentRules() -> [LinkRouteRule] {
        lock.lock()
        defer { lock.unlock() }
        return rules
    }

    public func setRules(_ newRules: [LinkRouteRule]) {
        lock.lock()
        rules = newRules
        let persistCB = onPersistRules
        let changedCB = onRulesChanged
        let backup = onBackupCorruptRules
        let allowed = rulesPersistenceGuard.canProceedWithSave { raw in
            guard let backup else { return false }
            return backup(raw)
        }
        lock.unlock()
        if allowed, let data = try? JSONEncoder().encode(newRules), let json = String(data: data, encoding: .utf8) {
            persistCB?(json)
        }
        changedCB?(newRules)
    }

    public func moveRule(from sourceIndex: Int, to destinationIndex: Int) {
        var copy = currentRules()
        guard sourceIndex >= 0, sourceIndex < copy.count,
              destinationIndex >= 0, destinationIndex < copy.count,
              sourceIndex != destinationIndex else { return }
        let item = copy.remove(at: sourceIndex)
        copy.insert(item, at: destinationIndex)
        setRules(copy)
    }

    public func isRewriteEnabled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return rewriteEnabled
    }

    public func setRewriteEnabled(_ enabled: Bool) {
        lock.lock()
        rewriteEnabled = enabled
        let persistCB = onPersistRewriteEnabled
        lock.unlock()
        persistCB?(enabled)
    }

    public func currentRewriteRules() -> [LinkRewriteRule] {
        lock.lock()
        defer { lock.unlock() }
        return rewriteRules
    }

    @discardableResult
    public func setRewriteRules(_ newRules: [LinkRewriteRule]) -> LinkRewriteValidationError? {
        if let err = LinkRouterRewriteLogic.validateRules(newRules) {
            return err
        }
        lock.lock()
        rewriteRules = newRules
        let persistCB = onPersistRewriteRules
        let changedCB = onRewriteRulesChanged
        let backup = onBackupCorruptRewriteRules
        let allowed = rewriteRulesPersistenceGuard.canProceedWithSave { raw in
            guard let backup else { return false }
            return backup(raw)
        }
        lock.unlock()
        if allowed, let data = try? JSONEncoder().encode(newRules), let json = String(data: data, encoding: .utf8) {
            persistCB?(json)
        }
        changedCB?(newRules)
        return nil
    }

    @discardableResult
    public func addRewriteRule(_ rule: LinkRewriteRule) -> LinkRewriteValidationError? {
        if let err = LinkRouterRewriteLogic.validateRule(rule) {
            return err
        }
        var updated = currentRewriteRules()
        updated.insert(rule, at: 0)
        return setRewriteRules(updated)
    }

    public func moveRewriteRule(from sourceIndex: Int, to destinationIndex: Int) {
        var copy = currentRewriteRules()
        guard sourceIndex >= 0, sourceIndex < copy.count,
              destinationIndex >= 0, destinationIndex < copy.count,
              sourceIndex != destinationIndex else { return }
        let item = copy.remove(at: sourceIndex)
        copy.insert(item, at: destinationIndex)
        _ = setRewriteRules(copy)
    }

    @discardableResult
    public func importRewriteRulesJSON(_ json: String) -> ResilientListResult<LinkRewriteRule> {
        let result = ResilientListDecoder.decodeList(
            LinkRewriteRule.self,
            from: json,
            isValid: LinkRouterRewriteLogic.isValidRule
        )
        lock.lock()
        rewriteRulesPersistenceGuard.recordDecode(raw: json, isCorrupted: result.isCorrupted, droppedCount: result.droppedCount)
        guard !result.isCorrupted else {
            if let backup = onBackupCorruptRewriteRules {
                _ = rewriteRulesPersistenceGuard.writePendingBackupIfNeeded(backup)
            }
            lock.unlock()
            return result
        }
        rewriteRules = result.items
        if result.hasLoss, let backup = onBackupCorruptRewriteRules {
            _ = rewriteRulesPersistenceGuard.writePendingBackupIfNeeded(backup)
        }
        let changedCB = onRewriteRulesChanged
        lock.unlock()
        changedCB?(result.items)
        return result
    }

    public func exportRewriteRulesJSON() -> String {
        guard let data = try? JSONEncoder().encode(currentRewriteRules()), let s = String(data: data, encoding: .utf8) else { return "[]" }
        return s
    }

    @discardableResult
    public func addAlwaysRule(
        host: String,
        bundleID: String,
        profileDirectory: String? = nil,
        ruleName: String? = nil
    ) -> LinkRouteRule? {
        let (domain, _) = LinkRouterEngine.normalizeDomainPattern(host)
        guard !domain.isEmpty else { return nil }
        let rule = LinkRouteRule(
            name: (ruleName?.isEmpty == false ? ruleName! : domain),
            pattern: domain,
            matchKind: .domainSuffix,
            targetBundleID: bundleID,
            profileDirectory: profileDirectory,
            action: .openBrowser,
            stripTrackers: true,
            enabled: true
        )
        var updated = currentRules()
        updated.insert(rule, at: 0)
        setRules(updated)
        return rule
    }

    public func currentDefaultBrowserBundleID() -> String {
        lock.lock()
        defer { lock.unlock() }
        return defaultBrowserBundleID
    }

    public func setDefaultBrowserBundleID(_ bundleID: String) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.lock()
        defaultBrowserBundleID = trimmed
        lock.unlock()
    }

    @discardableResult
    public func importRulesJSON(_ json: String) -> ResilientListResult<LinkRouteRule> {
        let result = ResilientListDecoder.decodeList(
            LinkRouteRule.self,
            from: json,
            isValid: {
                !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !$0.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        )
        lock.lock()
        rulesPersistenceGuard.recordDecode(raw: json, isCorrupted: result.isCorrupted, droppedCount: result.droppedCount)
        guard !result.isCorrupted else {
            if let backup = onBackupCorruptRules {
                _ = rulesPersistenceGuard.writePendingBackupIfNeeded(backup)
            }
            lock.unlock()
            return result
        }
        rules = result.items
        if result.hasLoss, let backup = onBackupCorruptRules {
            _ = rulesPersistenceGuard.writePendingBackupIfNeeded(backup)
        }
        let changedCB = onRulesChanged
        lock.unlock()
        changedCB?(result.items)
        return result
    }

    public func exportRulesJSON() -> String {
        guard let data = try? JSONEncoder().encode(currentRules()), let s = String(data: data, encoding: .utf8) else { return "[]" }
        return s
    }

    public func recentHistory(limit: Int = 20) -> [LinkRouteResult] {
        lock.lock()
        defer { lock.unlock() }
        return Array(history.suffix(limit).reversed())
    }

    public func discoverInstalledBrowsers() -> [InstalledBrowser] {
        if let provider = installedBrowsersProvider {
            let selfID = selfBundleIDProvider()
            return provider().filter { !LinkRouterEngine.isSelfBundleID($0.bundleID, selfBundleID: selfID) }
        }
        guard let probeURL = URL(string: "https://example.com") else { return [] }
        let selfID = selfBundleIDProvider()
        let appURLs = NSWorkspace.shared.urlsForApplications(toOpen: probeURL)
        var seen = Set<String>()
        var result: [InstalledBrowser] = []
        for appURL in appURLs {
            guard let bundle = Bundle(url: appURL),
                  let bid = bundle.bundleIdentifier,
                  !seen.contains(bid),
                  !LinkRouterEngine.isSelfBundleID(bid, selfBundleID: selfID) else { continue }
            seen.insert(bid)
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? appURL.deletingPathExtension().lastPathComponent
            result.append(InstalledBrowser(bundleID: bid, name: name, appPath: appURL.path))
        }
        return result.sorted { $0.name < $1.name }
    }

    public func supportsProfiles(bundleID: String) -> Bool {
        LinkRouterProfileDiscovery.supportsProfiles(bundleID: bundleID)
    }

    public func discoverProfiles(for bundleID: String) -> [BrowserProfile] {
        let appSupport = applicationSupportURLProvider?()
        return LinkRouterProfileDiscovery.discoverProfiles(for: bundleID, applicationSupportURL: appSupport)
    }

    public func discoverAllProfiles(for browsers: [InstalledBrowser]) -> [String: [BrowserProfile]] {
        let appSupport = applicationSupportURLProvider?()
        return LinkRouterProfileDiscovery.discoverAllProfiles(for: browsers, applicationSupportURL: appSupport)
    }

    /// URL에서 30종+ 추적 파라미터를 제거하고 정화된 URL과 제거된 파라미터 목록을 반환한다.
    /// 로그인·OAuth·서명(S3/GCS/SAS/HMAC) 링크는 파라미터를 손상시키지 않고 원문을 보존한다.
    public static func cleanTrackingParameters(urlString: String) -> (cleaned: String, stripped: [String]) {
        let res = LinkRouterEngine.cleanTrackingParameters(
            urlString: urlString,
            trackingParamNames: trackingParamNames
        )
        return (res.cleaned, res.stripped)
    }

    public static func currentActiveModifiers(from flags: NSEvent.ModifierFlags = NSEvent.modifierFlags) -> Set<LinkRouteModifier> {
        var result: Set<LinkRouteModifier> = []
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.shift) { result.insert(.shift) }
        return result
    }

    /// 규칙 우선순위에 따라 대상 브라우저를 결정하고 URL 트래커를 세탁한다.
    public func resolveRoute(
        urlString: String,
        rules customRules: [LinkRouteRule]? = nil,
        defaultBundleID: String? = nil,
        installedBrowsers: [InstalledBrowser]? = nil,
        modifiers: Set<LinkRouteModifier> = [],
        rewriteRules customRewriteRules: [LinkRewriteRule]? = nil,
        rewriteEnabled customRewriteEnabled: Bool? = nil
    ) -> LinkRouteResult {
        let effectiveRewriteEnabled = customRewriteEnabled ?? isRewriteEnabled()
        let effectiveRewriteRules = customRewriteRules ?? currentRewriteRules()
        let rewriteRes = LinkRouterRewriteLogic.applyRules(
            to: urlString,
            rules: effectiveRewriteRules,
            enabled: effectiveRewriteEnabled
        )
        let routedURLString = rewriteRes.rewrittenURL

        let activeRules = (customRules ?? currentRules()).filter(\.enabled)
        let parsedURL = URL(string: routedURLString)

        var matchedRule: LinkRouteRule?
        for r in activeRules {
            if LinkRouterEngine.ruleMatches(r, url: parsedURL, rawURLString: routedURLString, modifiers: modifiers) {
                matchedRule = r
                break
            }
        }

        let shouldStrip = matchedRule?.stripTrackers ?? true
        let cleanRes: (cleaned: String, stripped: [String], preservedForAuthOrSignature: Bool)
        if shouldStrip {
            cleanRes = LinkRouterEngine.cleanTrackingParameters(
                urlString: routedURLString,
                trackingParamNames: Self.trackingParamNames
            )
        } else {
            cleanRes = (routedURLString, [], false)
        }

        let action = matchedRule?.action ?? .openBrowser
        let fallbackDefault = defaultBundleID ?? currentDefaultBrowserBundleID()
        let requestedTarget = matchedRule?.targetBundleID ?? fallbackDefault
        let requestedProfile = matchedRule?.profileDirectory
        let selfID = selfBundleIDProvider()

        let availableBrowsers = installedBrowsers ?? installedBrowsersProvider?()

        var resolvedBundleID = requestedTarget
        var resolvedProfile = requestedProfile
        var fallbackReason: LinkRouteFallbackReason = .none
        var launchPlan: LinkLaunchPlan?

        if action == .openBrowser {
            if let availableBrowsers {
                let targetRes = LinkRouterEngine.resolveTargetBrowser(
                    requestedBundleID: requestedTarget,
                    defaultBundleID: fallbackDefault,
                    installedBrowsers: availableBrowsers,
                    selfBundleID: selfID
                )
                fallbackReason = targetRes.fallbackReason
                if let browser = targetRes.browser {
                    resolvedBundleID = browser.bundleID
                    launchPlan = LinkRouterEngine.buildLaunchPlan(
                        cleanedURL: cleanRes.cleaned,
                        targetBrowser: browser,
                        profileDirectory: requestedProfile,
                        fallbackReason: fallbackReason
                    )
                    resolvedProfile = launchPlan?.profileDirectory
                } else {
                    resolvedBundleID = ""
                    resolvedProfile = nil
                    launchPlan = nil
                }
            } else if LinkRouterEngine.isSelfBundleID(requestedTarget, selfBundleID: selfID) {
                // Even without an explicit browser list, never allow routing back into Modiv itself.
                let discovered = discoverInstalledBrowsers()
                let targetRes = LinkRouterEngine.resolveTargetBrowser(
                    requestedBundleID: requestedTarget,
                    defaultBundleID: fallbackDefault,
                    installedBrowsers: discovered,
                    selfBundleID: selfID
                )
                fallbackReason = targetRes.fallbackReason
                if let browser = targetRes.browser {
                    resolvedBundleID = browser.bundleID
                    launchPlan = LinkRouterEngine.buildLaunchPlan(
                        cleanedURL: cleanRes.cleaned,
                        targetBrowser: browser,
                        profileDirectory: requestedProfile,
                        fallbackReason: fallbackReason
                    )
                    resolvedProfile = launchPlan?.profileDirectory
                } else {
                    resolvedBundleID = ""
                    resolvedProfile = nil
                    launchPlan = nil
                }
            }
        } else {
            resolvedProfile = nil
            launchPlan = nil
        }

        let res = LinkRouteResult(
            originalURL: urlString,
            cleanedURL: cleanRes.cleaned,
            strippedParams: cleanRes.stripped,
            matchedRuleName: matchedRule?.name ?? "",
            targetBundleID: resolvedBundleID,
            profileDirectory: resolvedProfile,
            action: action,
            fallbackReason: fallbackReason,
            preservedForAuthOrSignature: cleanRes.preservedForAuthOrSignature || rewriteRes.skipReason == .protectedAuthOrSignature,
            rewrittenURL: rewriteRes.didRewrite ? rewriteRes.rewrittenURL : nil,
            appliedRewriteRules: rewriteRes.appliedRuleNames,
            rewriteSkipReason: rewriteRes.skipReason,
            launchPlan: launchPlan
        )
        recordHistory(res)
        return res
    }

    @discardableResult
    public func openRoutedURL(_ urlString: String, modifiers: Set<LinkRouteModifier>? = nil) -> LinkRouteResult {
        let browsers = discoverInstalledBrowsers()
        let activeMods = modifiers ?? activeModifiersProvider()
        let res = resolveRoute(urlString: urlString, installedBrowsers: browsers, modifiers: activeMods)

        if res.action == .askEveryTime {
            enqueuePickerRequest(for: res, browsers: browsers)
            return res
        }

        if let plan = res.launchPlan, let url = URL(string: res.cleanedURL) {
            _ = executeLaunchPlan(plan, url: url)
        }
        return res
    }

    // MARK: - Picker Queue Integration

    public func buildPickerOptions(browsers: [InstalledBrowser]? = nil) -> [LinkPickerOption] {
        let list = browsers ?? discoverInstalledBrowsers()
        let profilesByBrowser = discoverAllProfiles(for: list)
        var options: [LinkPickerOption] = []
        for browser in list {
            if let profiles = profilesByBrowser[browser.bundleID], !profiles.isEmpty {
                for profile in profiles {
                    options.append(LinkPickerOption(
                        bundleID: browser.bundleID,
                        browserName: browser.name,
                        profileDirectory: profile.directoryName,
                        profileName: profile.displayName,
                        appPath: browser.appPath
                    ))
                }
            } else {
                options.append(LinkPickerOption(
                    bundleID: browser.bundleID,
                    browserName: browser.name,
                    appPath: browser.appPath
                ))
            }
        }
        return options
    }

    public func enqueuePickerRequest(for result: LinkRouteResult, browsers: [InstalledBrowser]? = nil) {
        let options = buildPickerOptions(browsers: browsers)
        let host = URL(string: result.cleanedURL)?.host?.lowercased() ?? ""
        let request = LinkPickerRequest(
            originalURL: result.originalURL,
            cleanedURL: result.cleanedURL,
            host: host,
            strippedParams: result.strippedParams,
            matchedRuleName: result.matchedRuleName,
            options: options
        )
        lock.lock()
        _ = pickerQueue.enqueue(request)
        let active = pickerQueue.activeRequest
        let pending = pickerQueue.pendingCount
        let presenter = onPresentPicker
        lock.unlock()

        if let active {
            presenter?(active, pending)
        }
    }

    public func activePickerRequest() -> LinkPickerRequest? {
        lock.lock()
        defer { lock.unlock() }
        return pickerQueue.activeRequest
    }

    public func pendingPickerCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return pickerQueue.pendingCount
    }

    @discardableResult
    public func completeActivePicker(option: LinkPickerOption, alwaysForHost: Bool) -> LinkRouteResult? {
        lock.lock()
        let transition = pickerQueue.completeCurrent(option: option, alwaysForHost: alwaysForHost)
        let pendingAfter = pickerQueue.pendingCount
        let presenter = onPresentPicker
        lock.unlock()

        guard let (completed, next) = transition else { return nil }

        if alwaysForHost, !completed.host.isEmpty {
            addAlwaysRule(
                host: completed.host,
                bundleID: option.bundleID,
                profileDirectory: option.profileDirectory,
                ruleName: completed.host
            )
        }

        let targetBrowser = InstalledBrowser(
            bundleID: option.bundleID,
            name: option.browserName,
            appPath: option.appPath
        )
        let plan = LinkRouterEngine.buildLaunchPlan(
            cleanedURL: completed.cleanedURL,
            targetBrowser: targetBrowser,
            profileDirectory: option.profileDirectory,
            fallbackReason: .none
        )
        if let plan, let url = URL(string: completed.cleanedURL) {
            _ = executeLaunchPlan(plan, url: url)
        }

        let result = LinkRouteResult(
            originalURL: completed.originalURL,
            cleanedURL: completed.cleanedURL,
            strippedParams: completed.strippedParams,
            matchedRuleName: completed.matchedRuleName,
            targetBundleID: option.bundleID,
            profileDirectory: option.profileDirectory,
            action: .openBrowser,
            fallbackReason: .none,
            preservedForAuthOrSignature: false,
            launchPlan: plan
        )
        recordHistory(result)

        if let next {
            presenter?(next, pendingAfter)
        }
        return result
    }

    public func cancelActivePicker() {
        lock.lock()
        let transition = pickerQueue.cancelCurrent()
        let pendingAfter = pickerQueue.pendingCount
        let presenter = onPresentPicker
        lock.unlock()

        if let next = transition?.next {
            presenter?(next, pendingAfter)
        }
    }

    // MARK: - Shell-Free Launch Execution

    @discardableResult
    public func executeLaunchPlan(_ plan: LinkLaunchPlan, url: URL) -> Bool {
        if let customExecutor = launchExecutor {
            return customExecutor(plan, url)
        }
        if !plan.usesWorkspaceOpen {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: plan.executablePath)
            process.arguments = plan.arguments
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            do {
                try process.run()
                return true
            } catch {
                return false
            }
        }
        let appURL = URL(fileURLWithPath: plan.appPath)
        guard FileManager.default.fileExists(atPath: appURL.path) else {
            return false
        }
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
        return true
    }

    private func recordHistory(_ res: LinkRouteResult) {
        lock.lock()
        history.append(res)
        if history.count > 100 { history.removeFirst(history.count - 100) }
        lock.unlock()
    }

    public func teardown() {
        lock.lock()
        history.removeAll()
        pickerQueue.clear()
        onPresentPicker = nil
        lock.unlock()
    }

    public func estimatedMemoryBytes() -> UInt64 {
        UInt64(12 * 1024 + recentHistory().count * 128)
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "linkrouter.clean":
            let url = arguments["url"] ?? ""
            let res = Self.cleanTrackingParameters(urlString: url)
            return ["ok": true, "cleaned": res.cleaned, "stripped_count": res.stripped.count]
        default:
            return ["ok": false, "error": "unknown_linkrouter_command", "command": command]
        }
    }
}
