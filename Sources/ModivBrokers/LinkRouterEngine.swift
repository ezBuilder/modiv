import CoreGraphics
import Foundation

// MARK: - Link Router Actions, Fallback Reasons & Browser Profiles

public enum LinkRouteAction: String, Codable, CaseIterable, Sendable, Identifiable {
    case openBrowser
    case askEveryTime

    public var id: String { rawValue }
}

public enum LinkRouteModifier: String, Codable, CaseIterable, Sendable, Identifiable, Hashable {
    case command
    case option
    case shift

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .command: return "⌘"
        case .option: return "⌥"
        case .shift: return "⇧"
        }
    }
}

public enum LinkRouteFallbackReason: String, Codable, Sendable, Equatable {
    case none
    case missingBrowser
    case selfLoopPrevented
    case noAvailableBrowser
}

public struct BrowserProfile: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let browserBundleID: String
    public let directoryName: String
    public let displayName: String

    public init(browserBundleID: String, directoryName: String, displayName: String) {
        self.id = "\(browserBundleID)::\(directoryName)"
        self.browserBundleID = browserBundleID
        self.directoryName = directoryName
        self.displayName = displayName
    }
}

public struct LinkLaunchPlan: Sendable, Equatable {
    public let executablePath: String
    public let arguments: [String]
    public let targetBundleID: String
    public let appPath: String
    public let profileDirectory: String?
    public let usesWorkspaceOpen: Bool
    public let fallbackReason: LinkRouteFallbackReason

    public init(
        executablePath: String,
        arguments: [String],
        targetBundleID: String,
        appPath: String,
        profileDirectory: String?,
        usesWorkspaceOpen: Bool,
        fallbackReason: LinkRouteFallbackReason
    ) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.targetBundleID = targetBundleID
        self.appPath = appPath
        self.profileDirectory = profileDirectory
        self.usesWorkspaceOpen = usesWorkspaceOpen
        self.fallbackReason = fallbackReason
    }
}

// MARK: - Read-Only Chromium Profile Discovery

public enum LinkRouterProfileDiscovery {
    public static let chromeBundleID = "com.google.Chrome"
    public static let edgeBundleID = "com.microsoft.edgemac"
    public static let braveBundleID = "com.brave.Browser"

    public static let profileSupportedBundleIDs: Set<String> = [
        chromeBundleID,
        edgeBundleID,
        braveBundleID
    ]

    public static func supportsProfiles(bundleID: String) -> Bool {
        profileSupportedBundleIDs.contains(bundleID)
    }

    public static func localStateRelativePath(for bundleID: String) -> String? {
        switch bundleID {
        case chromeBundleID:
            return "Google/Chrome/Local State"
        case edgeBundleID:
            return "Microsoft Edge/Local State"
        case braveBundleID:
            return "BraveSoftware/Brave-Browser/Local State"
        default:
            return nil
        }
    }

    public static func discoverProfiles(
        for bundleID: String,
        applicationSupportURL: URL? = nil
    ) -> [BrowserProfile] {
        guard let relPath = localStateRelativePath(for: bundleID) else { return [] }
        let baseURL = applicationSupportURL
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        guard let baseURL else { return [] }
        let localStateURL = baseURL.appendingPathComponent(relPath, isDirectory: false)
        guard FileManager.default.isReadableFile(atPath: localStateURL.path),
              let data = try? Data(contentsOf: localStateURL, options: [.mappedIfSafe]) else {
            return []
        }
        return parseLocalStateJSON(data, browserBundleID: bundleID)
    }

    public static func discoverAllProfiles(
        for browsers: [InstalledBrowser],
        applicationSupportURL: URL? = nil
    ) -> [String: [BrowserProfile]] {
        var result: [String: [BrowserProfile]] = [:]
        for browser in browsers where supportsProfiles(bundleID: browser.bundleID) {
            let profiles = discoverProfiles(for: browser.bundleID, applicationSupportURL: applicationSupportURL)
            if !profiles.isEmpty {
                result[browser.bundleID] = profiles
            }
        }
        return result
    }

    /// Parses Chromium `Local State` JSON (`profile.info_cache`) in a read-only, privacy-preserving manner.
    public static func parseLocalStateJSON(_ data: Data, browserBundleID: String) -> [BrowserProfile] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profileDict = root["profile"] as? [String: Any],
              let infoCache = profileDict["info_cache"] as? [String: Any] else {
            return []
        }

        var profiles: [BrowserProfile] = []
        for (dirName, rawMeta) in infoCache {
            let trimmedDir = dirName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedDir.isEmpty else { continue }
            var display = trimmedDir
            if let meta = rawMeta as? [String: Any] {
                if let name = (meta["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                    display = name
                } else if let shortcut = (meta["shortcut_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !shortcut.isEmpty {
                    display = shortcut
                } else if let gaia = (meta["gaia_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !gaia.isEmpty {
                    display = gaia
                }
            }
            profiles.append(BrowserProfile(
                browserBundleID: browserBundleID,
                directoryName: trimmedDir,
                displayName: display
            ))
        }

        return profiles.sorted { lhs, rhs in
            if lhs.directoryName == "Default", rhs.directoryName != "Default" { return true }
            if rhs.directoryName == "Default", lhs.directoryName != "Default" { return false }
            let cmp = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return lhs.directoryName < rhs.directoryName
        }
    }
}

// MARK: - Pure Link Routing Engine

public enum LinkRouterEngine {
    public static let knownSelfBundleIDs: Set<String> = [
        "com.modiv.app",
        "com.ezbuilder.modiv",
        "dev.modiv.app"
    ]

    public static let fallbackBrowserOrder: [String] = [
        "com.apple.Safari",
        "com.google.Chrome",
        "org.mozilla.firefox",
        "com.microsoft.edgemac",
        "com.brave.Browser",
        "company.thebrowser.Browser"
    ]

    /// Query parameter names that indicate a cryptographically signed URL where ANY query mutation breaks the signature.
    private static let signedParamNames: Set<String> = [
        "x-amz-signature", "x-amz-credential", "x-amz-security-token", "awsaccesskeyid",
        "x-goog-signature", "x-goog-credential", "googleaccessid",
        "x-signature", "hmac", "key-pair-id"
    ]

    /// Query parameter names that indicate an OAuth / OIDC / SAML / magic-link authentication flow.
    private static let authParamNames: Set<String> = [
        "client_id", "redirect_uri", "response_type", "code_challenge", "code_challenge_method",
        "id_token", "access_token", "refresh_token", "samlrequest", "samlresponse",
        "oauth_token", "oauth_verifier", "magic_token", "reset_token", "verify_token",
        "auth_token", "session_token", "login_hint", "nonce"
    ]

    private static let authPathMarkers: [String] = [
        "/oauth", "/oauth2", "/authorize", "/login", "/signin", "/sign-in",
        "/sso", "/saml", "/auth/callback", "/callback", "/magic-link",
        "/verify", "/reset-password", "/confirm-email"
    ]

    public static func isSelfBundleID(_ bundleID: String, selfBundleID: String?) -> Bool {
        let lower = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if let selfID = selfBundleID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !selfID.isEmpty,
           lower == selfID {
            return true
        }
        return knownSelfBundleIDs.contains { $0.lowercased() == lower }
    }

    /// Normalizes a domain rule pattern (strips scheme, leading `*.`/`.`, port, trailing dot) and extracts an optional embedded path.
    public static func normalizeDomainPattern(_ raw: String) -> (domain: String, embeddedPath: String?) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("https://") {
            s = String(s.dropFirst("https://".count))
        } else if s.hasPrefix("http://") {
            s = String(s.dropFirst("http://".count))
        }
        if s.hasPrefix("*.") {
            s = String(s.dropFirst(2))
        }
        while s.hasPrefix(".") {
            s = String(s.dropFirst())
        }

        var embeddedPath: String?
        if let slashIdx = s.firstIndex(of: "/") {
            let pathPart = String(s[slashIdx...])
            s = String(s[..<slashIdx])
            let normalized = normalizePathPrefix(pathPart)
            if let normalized, normalized != "/" {
                embeddedPath = normalized
            }
        }

        if let colonIdx = s.firstIndex(of: ":"), !s.hasPrefix("[") {
            s = String(s[..<colonIdx])
        }
        while s.hasSuffix(".") {
            s = String(s.dropLast())
        }
        return (s, embeddedPath)
    }

    public static func normalizePathPrefix(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.hasPrefix("/") {
            trimmed = "/" + trimmed
        }
        return trimmed
    }

    /// Strict host boundary matching: `example.com` matches `example.com` and `sub.example.com`,
    /// and NEVER matches `notexample.com` or `example.com.evil.org`.
    public static func hostMatches(host rawHost: String, domainPattern rawPattern: String) -> Bool {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while host.hasSuffix(".") {
            host = String(host.dropLast())
        }
        let (domain, _) = normalizeDomainPattern(rawPattern)
        guard !host.isEmpty, !domain.isEmpty else { return false }
        return host == domain || host.hasSuffix("." + domain)
    }

    /// Path prefix matching on segment boundaries:
    /// `/docs` matches `/docs`, `/docs/`, `/docs/guide`, and NOT `/docs2`.
    public static func pathMatches(path rawPath: String, prefix rawPrefix: String) -> Bool {
        guard let normPrefix = normalizePathPrefix(rawPrefix) else { return true }
        let path = rawPath.isEmpty ? "/" : rawPath
        let lowerPath = path.lowercased()
        let lowerPrefix = normPrefix.lowercased()
        if lowerPrefix == "/" { return true }
        if lowerPrefix.hasSuffix("/") {
            return lowerPath.hasPrefix(lowerPrefix)
        }
        return lowerPath == lowerPrefix || lowerPath.hasPrefix(lowerPrefix + "/")
    }

    public static func ruleMatches(
        _ rule: LinkRouteRule,
        url: URL?,
        rawURLString: String,
        modifiers: Set<LinkRouteModifier> = []
    ) -> Bool {
        let pat = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pat.isEmpty else { return false }
        guard rule.requiredModifiers.isSubset(of: modifiers) else { return false }

        let host = url?.host?.lowercased() ?? ""
        let path = url?.path ?? "/"

        let explicitPath = normalizePathPrefix(rule.pathPrefix)

        switch rule.matchKind {
        case .domainSuffix:
            let (domain, embeddedPath) = normalizeDomainPattern(pat)
            guard !domain.isEmpty, hostMatches(host: host, domainPattern: domain) else {
                return false
            }
            let effectivePath = explicitPath ?? embeddedPath
            if let effectivePath {
                return pathMatches(path: path, prefix: effectivePath)
            }
            return true

        case .contains:
            guard rawURLString.lowercased().contains(pat.lowercased()) else { return false }
            if let explicitPath {
                return pathMatches(path: path, prefix: explicitPath)
            }
            return true

        case .regex:
            guard let rx = try? NSRegularExpression(pattern: pat),
                  rx.firstMatch(in: rawURLString, range: NSRange(rawURLString.startIndex..., in: rawURLString)) != nil else {
                return false
            }
            if let explicitPath {
                return pathMatches(path: path, prefix: explicitPath)
            }
            return true
        }
    }

    /// Detects cryptographically signed URLs (S3, GCS, Azure SAS, generic HMAC) and login/OAuth/SSO links
    /// whose query parameters must not be stripped or mutated.
    public static func isProtectedAuthOrSignedURL(_ urlString: String) -> Bool {
        guard let comps = URLComponents(string: urlString) else { return false }
        let items = comps.queryItems ?? []
        let names = Set(items.map { $0.name.lowercased() })

        // 1. Cryptographically signed URLs
        if !names.isDisjoint(with: signedParamNames) {
            return true
        }
        // Azure SAS: `sig` paired with `se`, `sv`, or `sp`
        if names.contains("sig") && (names.contains("se") || names.contains("sv") || names.contains("sp")) {
            return true
        }
        // Generic signed URL: `signature` paired with `expires` / `exp` / `policy` / `ts` / `timestamp`
        if names.contains("signature") && (
            names.contains("expires") || names.contains("exp") || names.contains("policy") ||
            names.contains("ts") || names.contains("timestamp")
        ) {
            return true
        }

        // 2. OAuth / OIDC / SAML / Magic-link query parameters
        if !names.isDisjoint(with: authParamNames) {
            return true
        }
        if names.contains("code") && (names.contains("state") || names.contains("scope")) {
            return true
        }
        if names.contains("token") && (names.contains("email") || names.contains("redirect") || names.contains("next")) {
            return true
        }

        // 3. Authentication path endpoints with query parameters
        let lowerPath = comps.path.lowercased()
        if !items.isEmpty && authPathMarkers.contains(where: { marker in
            lowerPath == marker || lowerPath.hasPrefix(marker + "/") || lowerPath.contains(marker + "/")
        }) {
            return true
        }

        return false
    }

    public static func cleanTrackingParameters(
        urlString: String,
        trackingParamNames: Set<String>
    ) -> (cleaned: String, stripped: [String], preservedForAuthOrSignature: Bool) {
        if isProtectedAuthOrSignedURL(urlString) {
            return (urlString, [], true)
        }
        guard var comps = URLComponents(string: urlString),
              let items = comps.queryItems, !items.isEmpty else {
            return (urlString, [], false)
        }
        var kept: [URLQueryItem] = []
        var stripped: [String] = []
        for item in items {
            let lower = item.name.lowercased()
            if trackingParamNames.contains(lower) || lower.hasPrefix("utm_") {
                stripped.append(item.name)
            } else {
                kept.append(item)
            }
        }
        guard !stripped.isEmpty else {
            return (urlString, [], false)
        }
        comps.queryItems = kept.isEmpty ? nil : kept
        return (comps.string ?? urlString, stripped, false)
    }

    /// Resolves the actual target browser while preventing self-looping into Modiv and recovering from uninstalled browsers.
    public static func resolveTargetBrowser(
        requestedBundleID: String,
        defaultBundleID: String,
        installedBrowsers: [InstalledBrowser],
        selfBundleID: String?
    ) -> (browser: InstalledBrowser?, fallbackReason: LinkRouteFallbackReason) {
        let nonSelfBrowsers = installedBrowsers.filter { !isSelfBundleID($0.bundleID, selfBundleID: selfBundleID) }

        let requestedIsSelf = isSelfBundleID(requestedBundleID, selfBundleID: selfBundleID)
        if !requestedIsSelf,
           let direct = nonSelfBrowsers.first(where: { $0.bundleID.caseInsensitiveCompare(requestedBundleID) == .orderedSame }) {
            return (direct, .none)
        }

        let reason: LinkRouteFallbackReason = requestedIsSelf ? .selfLoopPrevented : .missingBrowser

        // 1. Try default browser if not self and installed
        if !isSelfBundleID(defaultBundleID, selfBundleID: selfBundleID),
           let defBrowser = nonSelfBrowsers.first(where: { $0.bundleID.caseInsensitiveCompare(defaultBundleID) == .orderedSame }) {
            return (defBrowser, reason)
        }

        // 2. Try well-known browsers in fallback order
        for candidateID in fallbackBrowserOrder {
            if let hit = nonSelfBrowsers.first(where: { $0.bundleID.caseInsensitiveCompare(candidateID) == .orderedSame }) {
                return (hit, reason)
            }
        }

        // 3. Any other non-self installed browser
        if let firstAvailable = nonSelfBrowsers.first {
            return (firstAvailable, reason)
        }

        return (nil, .noAvailableBrowser)
    }

    /// Builds a shell-free launch plan. Uses `/usr/bin/open` with an explicit argument array when a Chromium profile is selected.
    public static func buildLaunchPlan(
        cleanedURL: String,
        targetBrowser: InstalledBrowser?,
        profileDirectory: String?,
        fallbackReason: LinkRouteFallbackReason
    ) -> LinkLaunchPlan? {
        guard let targetBrowser else { return nil }
        let trimmedProfile = profileDirectory?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveProfile: String? = {
            guard let p = trimmedProfile,
                  !p.isEmpty,
                  fallbackReason == .none,
                  LinkRouterProfileDiscovery.supportsProfiles(bundleID: targetBrowser.bundleID) else {
                return nil
            }
            return p
        }()

        if let effectiveProfile {
            return LinkLaunchPlan(
                executablePath: "/usr/bin/open",
                arguments: ["-na", targetBrowser.appPath, "--args", "--profile-directory=\(effectiveProfile)", cleanedURL],
                targetBundleID: targetBrowser.bundleID,
                appPath: targetBrowser.appPath,
                profileDirectory: effectiveProfile,
                usesWorkspaceOpen: false,
                fallbackReason: fallbackReason
            )
        }

        return LinkLaunchPlan(
            executablePath: "/usr/bin/open",
            arguments: ["-a", targetBrowser.appPath, cleanedURL],
            targetBundleID: targetBrowser.bundleID,
            appPath: targetBrowser.appPath,
            profileDirectory: nil,
            usesWorkspaceOpen: true,
            fallbackReason: fallbackReason
        )
    }

    /// Computes a floating picker panel origin near the cursor while keeping the panel fully inside `visibleFrame`.
    public static func clampedPanelOrigin(
        cursor: CGPoint,
        panelSize: CGSize,
        visibleFrame: CGRect,
        margin: CGFloat = 12
    ) -> CGPoint {
        let preferredX = cursor.x - panelSize.width / 2
        let preferredY = cursor.y - panelSize.height - 14

        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - panelSize.width - margin)
        let minY = visibleFrame.minY + margin
        let maxY = max(minY, visibleFrame.maxY - panelSize.height - margin)

        let clampedX = min(max(preferredX, minX), maxX)
        let clampedY = min(max(preferredY, minY), maxY)
        return CGPoint(x: clampedX, y: clampedY)
    }
}

// MARK: - Browser Picker Models & FIFO Queue State Machine

public struct LinkPickerOption: Identifiable, Sendable, Equatable {
    public let id: String
    public let bundleID: String
    public let browserName: String
    public let profileDirectory: String?
    public let profileName: String?
    public let appPath: String

    public init(
        bundleID: String,
        browserName: String,
        profileDirectory: String? = nil,
        profileName: String? = nil,
        appPath: String
    ) {
        if let dir = profileDirectory, !dir.isEmpty {
            self.id = "\(bundleID)::\(dir)"
        } else {
            self.id = bundleID
        }
        self.bundleID = bundleID
        self.browserName = browserName
        self.profileDirectory = profileDirectory
        self.profileName = profileName
        self.appPath = appPath
    }

    public var displayTitle: String {
        if let profileName, !profileName.isEmpty {
            return "\(browserName) — \(profileName)"
        }
        return browserName
    }
}

public struct LinkPickerRequest: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let originalURL: String
    public let cleanedURL: String
    public let host: String
    public let strippedParams: [String]
    public let matchedRuleName: String
    public let options: [LinkPickerOption]
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        originalURL: String,
        cleanedURL: String,
        host: String,
        strippedParams: [String],
        matchedRuleName: String,
        options: [LinkPickerOption],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.originalURL = originalURL
        self.cleanedURL = cleanedURL
        self.host = host
        self.strippedParams = strippedParams
        self.matchedRuleName = matchedRuleName
        self.options = options
        self.createdAt = createdAt
    }
}

public enum LinkPickerKeyEvent: Sendable, Equatable {
    case number(Int) // 1...9
    case moveUp
    case moveDown
    case confirm
    case cancel
    case toggleAlways
}

public enum LinkPickerKeyResult: Sendable, Equatable {
    case none
    case selectionChanged(Int)
    case alwaysToggled(Bool)
    case picked(option: LinkPickerOption, alwaysForHost: Bool)
    case cancelled
}

/// Pure FIFO queue + keyboard navigation state machine for the Browser Picker.
/// Guarantees consecutive links arriving while the picker is open are queued and never lost.
public struct LinkPickerQueue: Sendable, Equatable {
    public private(set) var activeRequest: LinkPickerRequest?
    public private(set) var pendingRequests: [LinkPickerRequest] = []
    public private(set) var selectedIndex: Int = 0
    public private(set) var alwaysForThisHost: Bool = false

    public init() {}

    public var pendingCount: Int { pendingRequests.count }

    /// Enqueues a request. Returns `true` if it became the active request immediately, `false` if queued behind an active one.
    @discardableResult
    public mutating func enqueue(_ request: LinkPickerRequest) -> Bool {
        if activeRequest == nil {
            activeRequest = request
            selectedIndex = 0
            alwaysForThisHost = false
            return true
        }
        pendingRequests.append(request)
        return false
    }

    public mutating func selectIndex(_ index: Int) {
        guard let active = activeRequest, !active.options.isEmpty else { return }
        selectedIndex = min(max(index, 0), active.options.count - 1)
    }

    public mutating func setAlwaysForThisHost(_ enabled: Bool) {
        alwaysForThisHost = enabled
    }

    public mutating func handleKey(_ event: LinkPickerKeyEvent) -> LinkPickerKeyResult {
        guard let active = activeRequest else { return .none }
        let count = active.options.count
        switch event {
        case .cancel:
            return .cancelled
        case .toggleAlways:
            alwaysForThisHost.toggle()
            return .alwaysToggled(alwaysForThisHost)
        case .moveUp:
            guard count > 0 else { return .none }
            selectedIndex = (selectedIndex - 1 + count) % count
            return .selectionChanged(selectedIndex)
        case .moveDown:
            guard count > 0 else { return .none }
            selectedIndex = (selectedIndex + 1) % count
            return .selectionChanged(selectedIndex)
        case .confirm:
            guard count > 0, selectedIndex < count else { return .none }
            return .picked(option: active.options[selectedIndex], alwaysForHost: alwaysForThisHost)
        case .number(let digit):
            let idx = digit - 1
            guard idx >= 0, idx < count else { return .none }
            selectedIndex = idx
            return .picked(option: active.options[idx], alwaysForHost: alwaysForThisHost)
        }
    }

    public mutating func completeCurrent(
        option: LinkPickerOption,
        alwaysForHost: Bool
    ) -> (completed: LinkPickerRequest, next: LinkPickerRequest?)? {
        guard let completed = activeRequest else { return nil }
        advanceToNext()
        return (completed, activeRequest)
    }

    public mutating func cancelCurrent() -> (cancelled: LinkPickerRequest, next: LinkPickerRequest?)? {
        guard let cancelled = activeRequest else { return nil }
        advanceToNext()
        return (cancelled, activeRequest)
    }

    public mutating func clear() {
        activeRequest = nil
        pendingRequests.removeAll()
        selectedIndex = 0
        alwaysForThisHost = false
    }

    private mutating func advanceToNext() {
        if !pendingRequests.isEmpty {
            activeRequest = pendingRequests.removeFirst()
        } else {
            activeRequest = nil
        }
        selectedIndex = 0
        alwaysForThisHost = false
    }
}
