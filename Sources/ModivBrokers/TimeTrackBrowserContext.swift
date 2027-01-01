import ApplicationServices
import CoreGraphics
import Foundation

// MARK: - Browser URL & Document Title Context Models

public struct TimeTrackWindowContext: Codable, Sendable, Equatable {
    public var browserURL: String?
    public var documentTitle: String?
    public init(browserURL: String? = nil, documentTitle: String? = nil) {
        self.browserURL = browserURL
        self.documentTitle = documentTitle
    }
    public var isEmpty: Bool { (browserURL?.isEmpty ?? true) && (documentTitle?.isEmpty ?? true) }
}

public struct TimeTrackRawAXSnapshot: Sendable, Equatable {
    public var windowTitle: String?
    public var documentAttribute: String?
    public var focusedElementURL: String?
    public var addressBarValue: String?
    public var axHints: [String]
    public init(
        windowTitle: String? = nil,
        documentAttribute: String? = nil,
        focusedElementURL: String? = nil,
        addressBarValue: String? = nil,
        axHints: [String] = []
    ) {
        self.windowTitle = windowTitle
        self.documentAttribute = documentAttribute
        self.focusedElementURL = focusedElementURL
        self.addressBarValue = addressBarValue
        self.axHints = axHints
    }
}

// MARK: - Pure Decision & Normalization Engine

public enum TimeTrackBrowserContextEngine {
    public static let maxURLLength: Int = 512
    public static let maxTitleLength: Int = 240

    public static let knownBrowserBundleIDs: Set<String> = [
        "com.apple.safari", "com.apple.safaritechnologypreview",
        "com.google.chrome", "com.google.chrome.beta", "com.google.chrome.canary", "org.chromium.chromium",
        "company.thebrowser.browser",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly", "app.zen-browser.zen",
        "com.brave.browser", "com.brave.browser.beta", "com.brave.browser.nightly",
        "com.microsoft.edgemac", "com.microsoft.edgemac.beta", "com.microsoft.edgemac.canary",
        "com.operasoftware.opera", "com.operasoftware.operagx", "com.vivaldi.vivaldi", "com.kagi.kagimacos"
    ]

    private static let privateSubstrings: [String] = [
        "incognito", "incógnito", "inprivate", "inkognito",
        "private browsing", "private window", "new private tab", "tor window",
        "시크릿", "프라이빗", "비공개 브라우징", "비공개 창", "사생활 보호",
        "シークレット", "プライベートブラウズ", "プライベートウィンドウ",
        "无痕", "無痕", "隐私浏览", "隱私瀏覽", "私密浏览", "私密瀏覽",
        "navegación privada", "ventana privada", "privates surfen", "privates fenster",
        "navigation privée", "fenêtre privée", "navegação anônima", "janela anônima",
        "navegação privada", "navigazione in incognito", "finestra in incognito", "navigazione privata"
    ]

    private static let privateTitleSuffixes: [String] = [
        " - private", " — private", " (private)", " [private]",
        " - privat", " — privat", " (privat)", " - privé", " — privé", " (privé)"
    ]

    private static let privateAXHintKeywords: [String] = [
        "incognito", "inprivate", "privatebrowsing", "private-browsing", "private_browsing",
        "privatewindow", "private-window", "private_window", "otr"
    ]

    private static let addressBarKeywords: [String] = [
        "address", "location", "url", "omnibox", "smart search", "search field", "주소", "アドレス", "地址"
    ]

    public static func isKnownBrowser(bundleID: String) -> Bool {
        knownBrowserBundleIDs.contains(bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    public static func normalizeExcludedEntries(_ entries: [String]) -> [String] {
        var seen = Set<String>()
        return entries.compactMap { raw in
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return (!clean.isEmpty && seen.insert(clean).inserted) ? clean : nil
        }
    }

    public static func isExcludedApp(bundleID: String, appName: String, excludedEntries: [String]) -> Bool {
        guard !excludedEntries.isEmpty else { return false }
        let b = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let n = appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for raw in excludedEntries {
            let e = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !e.isEmpty else { continue }
            if !b.isEmpty && (b == e || (e.contains(".") && (e.hasSuffix(".") ? b.hasPrefix(e) : b.hasPrefix(e + ".")))) {
                return true
            }
            if !n.isEmpty && n == e { return true }
        }
        return false
    }

    public static func isPrivateBrowsingWindow(bundleID: String, windowTitle: String?, axHints: [String] = []) -> Bool {
        for hint in axHints {
            let h = hint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !h.isEmpty else { continue }
            if privateAXHintKeywords.contains(where: { $0 == "otr" ? (h == "otr" || h.contains("otr_") || h.contains("otr-")) : h.contains($0) }) { return true }
            if privateSubstrings.contains(where: { h.contains($0) }) { return true }
        }
        guard let t = windowTitle?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !t.isEmpty else { return false }
        if privateSubstrings.contains(where: { t.contains($0) }) { return true }
        return isKnownBrowser(bundleID: bundleID) && privateTitleSuffixes.contains(where: { t.hasSuffix($0) })
    }

    /// Strips query (`?`), fragment (`#`), and credentials (`user:pass@`); allows only `http`/`https`.
    public static func stripURLQueryAndFragment(_ raw: String?) -> String? {
        guard var candidate = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !candidate.isEmpty,
              !candidate.contains(where: { $0.isWhitespace || $0.isNewline }) else { return nil }
        if !candidate.contains("://") {
            let firstSlash = candidate.firstIndex(of: "/") ?? candidate.endIndex
            let prefix = candidate[..<firstSlash]
            guard !prefix.contains(":"), prefix.contains("."), let c = prefix.first, c.isASCII, (c.isLetter || c.isNumber) else { return nil }
            candidate = "https://" + candidate
        }
        if let q = candidate.firstIndex(of: "?") { candidate = String(candidate[..<q]) }
        if let h = candidate.firstIndex(of: "#") { candidate = String(candidate[..<h]) }
        guard var comps = URLComponents(string: candidate),
              let scheme = comps.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = comps.host?.lowercased(), !host.isEmpty else { return nil }
        comps.scheme = scheme; comps.host = host; comps.query = nil; comps.fragment = nil; comps.user = nil; comps.password =[REDACTED]
        guard var cleaned = comps.string, !cleaned.isEmpty else { return nil }
        if let q = cleaned.firstIndex(of: "?") { cleaned = String(cleaned[..<q]) }
        if let h = cleaned.firstIndex(of: "#") { cleaned = String(cleaned[..<h]) }
        return truncate(cleaned, maxLength: maxURLLength)
    }

    public static func normalizeDocumentTitle(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let parts = raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        return parts.isEmpty ? nil : truncate(parts.joined(separator: " "), maxLength: maxTitleLength)
    }

    public static func evaluateContext(
        isEnabled: Bool, bundleID: String, appName: String,
        excludedEntries: [String], snapshot: TimeTrackRawAXSnapshot?
    ) -> TimeTrackWindowContext? {
        guard isEnabled,
              !isExcludedApp(bundleID: bundleID, appName: appName, excludedEntries: excludedEntries),
              let snapshot,
              !isPrivateBrowsingWindow(bundleID: bundleID, windowTitle: snapshot.windowTitle, axHints: snapshot.axHints) else {
            return nil
        }
        let cleanedURL = (isKnownBrowser(bundleID: bundleID) ? stripURLQueryAndFragment(snapshot.addressBarValue) : nil)
            ?? stripURLQueryAndFragment(snapshot.focusedElementURL)
            ?? stripURLQueryAndFragment(snapshot.documentAttribute)
        let cleanedTitle: String? = normalizeDocumentTitle(snapshot.windowTitle) ?? {
            guard let doc = snapshot.documentAttribute, doc.lowercased().hasPrefix("file://"),
                  let u = URL(string: doc), !u.lastPathComponent.isEmpty else { return nil }
            return normalizeDocumentTitle(u.lastPathComponent)
        }()
        let ctx = TimeTrackWindowContext(browserURL: cleanedURL, documentTitle: cleanedTitle)
        return ctx.isEmpty ? nil : ctx
    }

    fileprivate static func isAddressBarHint(_ text: String) -> Bool {
        let lower = text.lowercased()
        return addressBarKeywords.contains { lower.contains($0) }
    }

    private static func truncate(_ text: String, maxLength: Int) -> String {
        text.count <= maxLength ? text : String(text.prefix(maxLength))
    }
}

// MARK: - Accessibility-Only Reader (No AppleScript, No Private APIs)

public enum TimeTrackAXContextReader {
    public static func isAccessibilityTrusted() -> Bool { AXIsProcessTrusted() }

    public static func readFocusedWindowSnapshot(pid: pid_t, bundleID: String, messagingTimeout: Float = 0.25) -> TimeTrackRawAXSnapshot? {
        guard pid > 0, AXIsProcessTrusted() else { return nil }
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, messagingTimeout)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let winEl = castAX(winRef) else { return nil }
        AXUIElementSetMessagingTimeout(winEl, messagingTimeout)
        let hints = [kAXDescriptionAttribute as String, "AXIdentifier", kAXSubroleAttribute as String]
            .compactMap { readString(winEl, attribute: $0) }.filter { !$0.isEmpty }
        let addr = TimeTrackBrowserContextEngine.isKnownBrowser(bundleID: bundleID)
            ? findAddressBarValue(in: winEl, timeout: messagingTimeout, maxDepth: 6, maxNodes: 80) : nil
        return TimeTrackRawAXSnapshot(
            windowTitle: readString(winEl, attribute: kAXTitleAttribute as String),
            documentAttribute: readString(winEl, attribute: kAXDocumentAttribute as String),
            focusedElementURL: readString(winEl, attribute: kAXURLAttribute as String),
            addressBarValue: addr, axHints: hints
        )
    }

    private static func findAddressBarValue(in root: AXUIElement, timeout: Float, maxDepth: Int, maxNodes: Int) -> String? {
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var head = 0
        while head < queue.count && head < maxNodes {
            let (el, depth) = queue[head]; head += 1
            AXUIElementSetMessagingTimeout(el, timeout)
            let role = readString(el, attribute: kAXRoleAttribute as String) ?? ""
            if role == (kAXTextFieldRole as String) || role == (kAXComboBoxRole as String) {
                let hint = [kAXDescriptionAttribute as String, "AXIdentifier", "AXPlaceholderValue"]
                    .compactMap { readString(el, attribute: $0) }.joined(separator: " ")
                if TimeTrackBrowserContextEngine.isAddressBarHint(hint) {
                    if let u = readString(el, attribute: kAXURLAttribute as String) { return u }
                    if let v = readString(el, attribute: kAXValueAttribute as String),
                       !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return v }
                }
            }
            if depth < maxDepth {
                var ref: CFTypeRef?
                if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &ref) == .success,
                   let arr = ref as? [AnyObject] {
                    for item in arr { if let child = castAX(item) { queue.append((child, depth + 1)) } }
                }
            }
        }
        return nil
    }

    private static func castAX(_ ref: CFTypeRef?) -> AXUIElement? {
        guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(ref, to: AXUIElement.self)
    }

    private static func readString(_ element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        if let str = value as? String { return str }
        if let url = value as? URL { return url.absoluteString }
        return nil
    }
}
