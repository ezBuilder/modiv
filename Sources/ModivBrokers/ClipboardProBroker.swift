import AppKit
import ApplicationServices
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import SQLite3
import UniformTypeIdentifiers
import Vision

// MARK: - Data Models

public enum ClipboardItemKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case text
    case code
    case image
    case color
    case file
    case link

    public var id: String { rawValue }

    public var iconSymbol: String {
        switch self {
        case .text: return "doc.text"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .image: return "photo"
        case .color: return "paintpalette"
        case .file: return "doc.fill"
        case .link: return "link"
        }
    }

    public var localizationKey: String {
        switch self {
        case .text: return "clipboard.kind.text"
        case .code: return "clipboard.kind.code"
        case .image: return "clipboard.kind.image"
        case .color: return "clipboard.kind.color"
        case .file: return "clipboard.kind.file"
        case .link: return "clipboard.kind.link"
        }
    }
}

public struct ClipboardColorInfo: Codable, Sendable, Equatable {
    public let hex: String
    public let rgbString: String
    public let hslString: String
    public let r: Double
    public let g: Double
    public let b: Double

    public init(hex: String, rgbString: String, hslString: String, r: Double, g: Double, b: Double) {
        self.hex = hex
        self.rgbString = rgbString
        self.hslString = hslString
        self.r = r
        self.g = g
        self.b = b
    }
}

public struct ClipboardPinboard: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var name: String
    public var tintIndex: Int
    public let createdAt: Date
    public let isSystem: Bool

    public static let allBoardID = "__all__"
    public static let pinnedBoardID = "__pinned__"

    public init(id: String, name: String, tintIndex: Int = 0, createdAt: Date = Date(), isSystem: Bool = false) {
        self.id = id
        self.name = name
        self.tintIndex = tintIndex
        self.createdAt = createdAt
        self.isSystem = isSystem
    }
}

public struct ClipboardEntry: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let kind: ClipboardItemKind
    public var text, rawText, previewTitle: String
    public var codeLanguage: String?
    public var colorInfo: ClipboardColorInfo?
    public var imageRelativePath, thumbnailRelativePath: String?
    public var imageWidth, imageHeight: Int?
    public var ocrText, filePath: String?
    public var fileSizeBytes: UInt64?
    public var urlHost: String?
    public var strippedTrackingParamsCount: Int
    public var sourceAppBundleID, sourceAppName: String?
    public var pinboardIDs: [String]
    public var isPinned: Bool
    public let contentHash: String
    public var byteSize: Int
    public var rtfData: Data?
    public var htmlData: Data?
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString, kind: ClipboardItemKind, text: String, rawText: String? = nil,
        previewTitle: String = "", codeLanguage: String? = nil, colorInfo: ClipboardColorInfo? = nil,
        imageRelativePath: String? = nil, thumbnailRelativePath: String? = nil,
        imageWidth: Int? = nil, imageHeight: Int? = nil, ocrText: String? = nil,
        filePath: String? = nil, fileSizeBytes: UInt64? = nil, urlHost: String? = nil,
        strippedTrackingParamsCount: Int = 0, sourceAppBundleID: String? = nil, sourceAppName: String? = nil,
        pinboardIDs: [String] = [], isPinned: Bool = false, contentHash: String, byteSize: Int,
        rtfData: Data? = nil, htmlData: Data? = nil,
        createdAt: Date = Date(), updatedAt: Date = Date()
    ) {
        self.id = id; self.kind = kind; self.text = text; self.rawText = rawText ?? text
        self.previewTitle = previewTitle; self.codeLanguage = codeLanguage; self.colorInfo = colorInfo
        self.imageRelativePath = imageRelativePath; self.thumbnailRelativePath = thumbnailRelativePath
        self.imageWidth = imageWidth; self.imageHeight = imageHeight; self.ocrText = ocrText
        self.filePath = filePath; self.fileSizeBytes = fileSizeBytes; self.urlHost = urlHost
        self.strippedTrackingParamsCount = strippedTrackingParamsCount
        self.sourceAppBundleID = sourceAppBundleID; self.sourceAppName = sourceAppName
        self.pinboardIDs = pinboardIDs; self.isPinned = isPinned; self.contentHash = contentHash
        self.byteSize = byteSize; self.rtfData = rtfData; self.htmlData = htmlData
        self.createdAt = createdAt; self.updatedAt = updatedAt
    }
}

public struct ClipboardSearchResult: Sendable {
    public let entries: [ClipboardEntry]
    public let elapsedMs: Double
    public let totalCount: Int
}

public struct ClipboardPrivacyEvaluation: Sendable, Equatable {
    public let isConcealed: Bool
    public let isAutoGenerated: Bool
    public let isTransient: Bool
    public let isPasswordManager: Bool
    public let isExcludedApp: Bool
    public let excludeTransientAndAutoGenerated: Bool
    public let blockedReason: String?

    public init(
        isConcealed: Bool,
        isAutoGenerated: Bool,
        isTransient: Bool,
        isPasswordManager: Bool,
        isExcludedApp: Bool = false,
        excludeTransientAndAutoGenerated: Bool = true,
        blockedReason: String?
    ) {
        self.isConcealed = isConcealed
        self.isAutoGenerated = isAutoGenerated
        self.isTransient = isTransient
        self.isPasswordManager = isPasswordManager
        self.isExcludedApp = isExcludedApp
        self.excludeTransientAndAutoGenerated = excludeTransientAndAutoGenerated
        self.blockedReason = blockedReason
    }

    public var shouldBlock: Bool {
        isConcealed
            || isPasswordManager
            || isExcludedApp
            || (excludeTransientAndAutoGenerated && (isAutoGenerated || isTransient))
    }
}

// MARK: - Clipboard Pro Broker

/// Flagship #1 Clipboard Pro native broker.
/// - Multi-UTI capture (text, code, image + ImageIO thumbnail, color HEX/RGB/HSL, file URL, link).
/// - Isolated SQLite3 FTS5 store under `Vaults/modiv.clipboard/` (<10ms search, unlimited pinboards).
/// - On-device Vision OCR (ko-KR / en-US), Pure Paste, UTM/fbclid/gclid stripping.
/// - Zero-Trust privacy guard for 11 password managers + Concealed/AutoGenerated/Transient pasteboard markers.
/// - CGEvent Cmd+V instant paste with clipboard-copy fallback when Accessibility is denied.
public final class ClipboardProBroker: @unchecked Sendable {
    public static let shared = ClipboardProBroker()

    public static let concealedType = "org.nspasteboard.ConcealedType"
    public static let autoGeneratedType = "org.nspasteboard.AutoGeneratedType"
    public static let transientType = "org.nspasteboard.TransientType"
    public static let onePasswordType = "com.agilebits.onepassword"

    /// 11 major password manager bundle IDs automatically blocked from capture.
    public static let passwordManagerBundles: Set<String> = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.agilebits.onepassword-osx",
        "com.bitwarden.desktop",
        "com.apple.Passwords",
        "com.apple.keychainaccess",
        "org.keepassxc.keepassxc",
        "com.dashlane.Dashlane",
        "in.sinew.Enpass-Desktop",
        "com.lastpass.LastPass",
        "com.nordpass.macos"
    ]

    /// Additional password manager bundle IDs blocked in addition to the core 11 set.
    public static let extendedPasswordManagerBundles: Set<String> = [
        "me.proton.pass.electron",
        "ch.protonmail.pass",
        "com.sibersystems.RoboForm",
        "com.sibersystems.RoboFormMac",
        "com.markmcguill.strongbox",
        "com.markmcguill.strongbox.mac",
        "com.markmcguill.strongbox.pro",
        "com.nordsec.nordpass",
        "com.outercorner.secrets",
        "net.antelle.keeweb",
        "com.1password.1password-appstore",
        "com.bitwarden.desktop.macappstore"
    ]

    private static let allBlockedPasswordBundlesLowercased: Set<String> = Set(
        passwordManagerBundles.union(extendedPasswordManagerBundles).map { $0.lowercased() }
    )

    private static let transientTypeMarkersLowercased: [String] = [
        "org.nspasteboard.transienttype",
        "de.petermaurer.transientpasteboardtype",
        "pasteboard generator type",
        "com.typeit4me.clipping",
        "net.antelle.keeweb"
    ]

    private static let trackingParamExact: Set<String> = [
        "fbclid", "gclid", "gbraid", "wbraid", "dclid", "msclkid", "yclid", "ttclid",
        "mc_cid", "mc_eid", "igshid", "si", "ref_src", "ref_url", "_hsenc", "_hsmi",
        "mkt_tok", "vero_id", "oly_enc_id", "oly_anon_id", "wickedid", "rb_clickid",
        "spm", "scm"
    ]

    private let lock = NSLock()
    private var db: OpaquePointer?
    private var dataDirURL: URL
    private var cacheDirURL: URL
    private var sqliteURL: URL
    private let fm = FileManager.default
    private let thumbCache = NSCache<NSString, NSImage>()

    private var monitorTimer: DispatchSourceTimer?
    private var idlePollCount: Int = 0
    private var isIdlePollBackoff: Bool = false
    private var selfWriteTracker = ClipboardSelfWriteTracker()
    private var workspaceObserver: NSObjectProtocol?
    private var lastExternalApp: ClipboardPasteTargetApp?
    private var isMonitoring: Bool = false
    private var onDidChange: (() -> Void)?

    public var purePasteDefault: Bool = true
    public var autoStripTrackingParams: Bool = true
    public static let retentionPeriods = [7, 30, 90, 365]
    private var createdHistory = false
    private var readRetentionDays: (@Sendable () -> Int?)?
    private var nextRetentionCheck = Date.distantPast
    private var wakeObserver: NSObjectProtocol?

    public var retentionDays: Int? {
        get { lock.withLock { readRetentionDays?() } }
        set { configureRetention { newValue } }
    }

    public var hasNewHistory: Bool {
        lock.withLock { createdHistory && totalItemCountLocked() == 0 }
    }

    public private(set) var blockedCaptureCount: Int = 0
    private var _excludedApps: [String] = []
    private var _excludeTransientAndAutoGenerated: Bool = true

    public var excludedApps: [String] {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _excludedApps
        }
        set {
            lock.lock()
            _excludedApps = ClipboardExcludedAppsPolicy.deduplicated(newValue)
            lock.unlock()
        }
    }

    public var excludeTransientAndAutoGenerated: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _excludeTransientAndAutoGenerated
        }
        set {
            lock.lock()
            _excludeTransientAndAutoGenerated = newValue
            lock.unlock()
        }
    }

    public func addExcludedApp(_ identifier: String) {
        lock.lock()
        _excludedApps = ClipboardExcludedAppsPolicy.adding(identifier, to: _excludedApps)
        lock.unlock()
    }

    public func removeExcludedApp(_ identifier: String) {
        lock.lock()
        _excludedApps = ClipboardExcludedAppsPolicy.removing(identifier, from: _excludedApps)
        lock.unlock()
    }

    private func currentPrivacySettings() -> (excludedApps: [String], excludeTransientAndAuto: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (_excludedApps, _excludeTransientAndAutoGenerated)
    }

    public init(vaultDataURL: URL? = nil, vaultCacheURL: URL? = nil) {
        let defaultRoot = Self.defaultVaultRoot()
        let dataDir = (vaultDataURL ?? defaultRoot.appendingPathComponent("data", isDirectory: true)).standardizedFileURL
        let cacheDir = (vaultCacheURL ?? defaultRoot.appendingPathComponent("cache", isDirectory: true)).standardizedFileURL
        self.dataDirURL = dataDir
        self.cacheDirURL = cacheDir
        self.sqliteURL = dataDir.appendingPathComponent("clipboard.sqlite", isDirectory: false)
        self.thumbCache.countLimit = 80
        self.thumbCache.totalCostLimit = 6 * 1024 * 1024
        try? prepareStorageLocked()
    }

    deinit {
        stopMonitoring()
        closeDatabase()
    }

    private static func defaultVaultRoot() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("app.ezbuilder.modiv", isDirectory: true)
            .appendingPathComponent("Vaults", isDirectory: true)
            .appendingPathComponent("modiv.clipboard", isDirectory: true)
    }

    /// Rebinds isolated vault directories (called by ClipboardFlagshipModule.activate with PluginHost's vault).
    public func configureVault(dataDirectory: URL, cacheDirectory: URL) {
        lock.lock()
        defer { lock.unlock() }
        let newData = dataDirectory.standardizedFileURL
        let newCache = cacheDirectory.standardizedFileURL
        if newData == dataDirURL && newCache == cacheDirURL && db != nil {
            return
        }
        readRetentionDays = nil
        closeDatabaseLocked()
        thumbCache.removeAllObjects()
        dataDirURL = newData
        cacheDirURL = newCache
        sqliteURL = newData.appendingPathComponent("clipboard.sqlite", isDirectory: false)
        try? prepareStorageLocked()
    }

    public func setChangeHandler(_ handler: (() -> Void)?) {
        lock.lock()
        onDidChange = handler
        lock.unlock()
    }

    // MARK: - Monitoring Lifecycle

    public func startMonitoring(captureInitial: Bool = true) {
        lock.lock()
        if db == nil {
            try? prepareStorageLocked()
        }
        guard !isMonitoring else {
            lock.unlock()
            return
        }
        isMonitoring = true
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: nil
        ) { [weak self] _ in self?.runRetentionMaintenance(force: true) }
        selfWriteTracker.recordObservedChange(changeCount: NSPasteboard.general.changeCount)
        if let front = NSWorkspace.shared.frontmostApplication {
            recordFrontmostApplicationLocked(front)
        }
        if workspaceObserver == nil {
            workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: nil
            ) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self?.recordFrontmostApplication(app)
                self?.resetPollCadenceToActive()
            }
        }
        lock.unlock()

        if captureInitial {
            _ = captureCurrentPasteboard()
        }

        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 0.65, repeating: 0.65, leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            self?.runRetentionMaintenance()
            self?.pollPasteboardIfChanged()
        }
        lock.lock()
        monitorTimer = timer
        lock.unlock()
        timer.resume()
    }

    public func stopMonitoring() {
        lock.lock()
        isMonitoring = false
        idlePollCount = 0
        isIdlePollBackoff = false
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        monitorTimer?.setEventHandler {}
        monitorTimer?.cancel()
        monitorTimer = nil
        if let obs = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            workspaceObserver = nil
        }
        lock.unlock()
    }

    private func trackedExternalApp() -> ClipboardPasteTargetApp? {
        lock.lock()
        defer { lock.unlock() }
        return lastExternalApp
    }

    public func recordFrontmostApplication(_ app: NSRunningApplication) {
        lock.lock()
        recordFrontmostApplicationLocked(app)
        lock.unlock()
    }

    private func recordFrontmostApplicationLocked(_ app: NSRunningApplication) {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownBundle = Bundle.main.bundleIdentifier
        if !ClipboardPasteFlowPlanner.isSelfApp(
            targetPID: app.processIdentifier,
            ownPID: ownPID,
            targetBundleID: app.bundleIdentifier,
            ownBundleID: ownBundle
        ) {
            lastExternalApp = ClipboardPasteTargetApp(
                pid: app.processIdentifier,
                bundleID: app.bundleIdentifier,
                localizedName: app.localizedName
            )
        }
    }

    /// Fully releases timers, caches, and SQLite handles for 0-Byte purge compliance.
    public func teardown() {
        stopMonitoring()
        lock.lock()
        onDidChange = nil
        readRetentionDays = nil
        thumbCache.removeAllObjects()
        closeDatabaseLocked()
        lock.unlock()
    }

    public func estimatedMemoryBytes() -> UInt64 {
        lock.lock()
        let count = totalItemCountLocked() ?? 0
        lock.unlock()
        // Lightweight metadata footprint + bounded thumbnail cache estimate
        return UInt64(max(64 * 1024, count * 512))
    }

    // MARK: - Privacy Guard

    public static func evaluatePrivacy(
        pasteboardTypeRawValues: [String],
        sourceAppBundleID: String?,
        sourceAppName: String? = nil,
        excludedApps: [String] = [],
        excludeTransientAndAutoGenerated: Bool = true
    ) -> ClipboardPrivacyEvaluation {
        ClipboardExcludedAppsPolicy.evaluate(
            pasteboardTypeRawValues: pasteboardTypeRawValues,
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName,
            excludedApps: excludedApps,
            excludeTransientAndAutoGenerated: excludeTransientAndAutoGenerated,
            passwordManagerBundlesLowercased: allBlockedPasswordBundlesLowercased,
            concealedType: concealedType,
            autoGeneratedType: autoGeneratedType,
            onePasswordType: onePasswordType,
            transientTypeMarkersLowercased: transientTypeMarkersLowercased
        )
    }

    public func isExcludedSourceApp(bundleID: String?, appName: String? = nil) -> Bool {
        if Self.isBlockedSourceApp(bundleID: bundleID) { return true }
        let excluded = excludedApps
        return ClipboardExcludedAppsPolicy.matchedRule(
            bundleID: bundleID,
            appName: appName,
            excludedEntries: excluded
        ) != nil
    }

    /// Returns true if the given source bundle ID belongs to a blocked password manager.
    public static func isBlockedSourceApp(bundleID: String?) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        return allBlockedPasswordBundlesLowercased.contains(bundleID.lowercased())
    }

    // MARK: - URL Tracking Parameter Cleaner

    /// Strips utm_*, fbclid, gclid, and common tracking parameters while preserving functional query params.
    public static func cleanTrackingParameters(from rawURLString: String) -> (cleaned: String, removedCount: Int) {
        let trimmed = rawURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let items = components.queryItems, !items.isEmpty else {
            return (trimmed, 0)
        }

        var kept: [URLQueryItem] = []
        var removed = 0
        for item in items {
            let lower = item.name.lowercased()
            if lower.hasPrefix("utm_") || trackingParamExact.contains(lower) {
                removed += 1
            } else {
                kept.append(item)
            }
        }

        guard removed > 0 else { return (trimmed, 0) }
        components.queryItems = kept.isEmpty ? nil : kept
        let cleaned = components.url?.absoluteString ?? trimmed
        return (cleaned, removed)
    }

    // MARK: - Color & Code Classifiers

    public static func parseColor(from rawText: String) -> ClipboardColorInfo? {
        let s = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count <= 48 else { return nil }

        // 1. HEX (#RGB, #RRGGBB, #RRGGBBAA)
        if s.hasPrefix("#") {
            let body = String(s.dropFirst())
            if body.allSatisfy({ $0.isHexDigit }) {
                let hex6: String?
                if body.count == 3 {
                    hex6 = body.map { "\($0)\($0)" }.joined()
                } else if body.count == 6 {
                    hex6 = body
                } else if body.count == 8 {
                    hex6 = String(body.prefix(6))
                } else {
                    hex6 = nil
                }
                if let hex6, let val = UInt32(hex6, radix: 16) {
                    let r = Double((val >> 16) & 0xFF) / 255.0
                    let g = Double((val >> 8) & 0xFF) / 255.0
                    let b = Double(val & 0xFF) / 255.0
                    return buildColorInfo(r: r, g: g, b: b)
                }
            }
        }

        // 2. rgb(r, g, b) / rgba(r, g, b, a)
        let lower = s.lowercased()
        if (lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(")), lower.hasSuffix(")") {
            if let open = lower.firstIndex(of: "("), let close = lower.lastIndex(of: ")") {
                let inner = lower[lower.index(after: open)..<close]
                let nums = inner
                    .replacingOccurrences(of: "/", with: ",")
                    .split(whereSeparator: { $0 == "," || $0 == " " })
                    .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                if nums.count >= 3,
                   nums[0] >= 0, nums[0] <= 255,
                   nums[1] >= 0, nums[1] <= 255,
                   nums[2] >= 0, nums[2] <= 255 {
                    return buildColorInfo(r: nums[0] / 255.0, g: nums[1] / 255.0, b: nums[2] / 255.0)
                }
            }
        }

        // 3. hsl(h, s%, l%)
        if (lower.hasPrefix("hsl(") || lower.hasPrefix("hsla(")), lower.hasSuffix(")") {
            if let open = lower.firstIndex(of: "("), let close = lower.lastIndex(of: ")") {
                let inner = lower[lower.index(after: open)..<close]
                let parts = inner
                    .replacingOccurrences(of: "%", with: "")
                    .replacingOccurrences(of: "deg", with: "")
                    .split(whereSeparator: { $0 == "," || $0 == " " })
                    .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                if parts.count >= 3 {
                    let h = ((parts[0].truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360) / 360.0
                    let sat = min(1.0, max(0.0, parts[1] / 100.0))
                    let lig = min(1.0, max(0.0, parts[2] / 100.0))
                    let (r, g, b) = hslToRGB(h: h, s: sat, l: lig)
                    return buildColorInfo(r: r, g: g, b: b)
                }
            }
        }

        return nil
    }

    private static func buildColorInfo(r: Double, g: Double, b: Double) -> ClipboardColorInfo {
        let cr = min(1.0, max(0.0, r))
        let cg = min(1.0, max(0.0, g))
        let cb = min(1.0, max(0.0, b))
        let ri = Int((cr * 255.0).rounded())
        let gi = Int((cg * 255.0).rounded())
        let bi = Int((cb * 255.0).rounded())
        let hex = String(format: "#%02X%02X%02X", ri, gi, bi)
        let rgbStr = "rgb(\(ri), \(gi), \(bi))"

        let maxC = max(cr, cg, cb)
        let minC = min(cr, cg, cb)
        let delta = maxC - minC
        let l = (maxC + minC) / 2.0
        var h: Double = 0
        var s: Double = 0
        if delta > 0.0001 {
            s = delta / (1.0 - abs(2.0 * l - 1.0))
            if maxC == cr {
                h = 60.0 * (((cg - cb) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxC == cg {
                h = 60.0 * (((cb - cr) / delta) + 2.0)
            } else {
                h = 60.0 * (((cr - cg) / delta) + 4.0)
            }
            if h < 0 { h += 360.0 }
        }
        let hslStr = "hsl(\(Int(h.rounded())), \(Int((s * 100).rounded()))%, \(Int((l * 100).rounded()))%)"
        return ClipboardColorInfo(hex: hex, rgbString: rgbStr, hslString: hslStr, r: cr, g: cg, b: cb)
    }

    private static func hslToRGB(h: Double, s: Double, l: Double) -> (Double, Double, Double) {
        if s <= 0.0001 { return (l, l, l) }
        let q = l < 0.5 ? l * (1.0 + s) : l + s - l * s
        let p = 2.0 * l - q
        func hue2rgb(_ tIn: Double) -> Double {
            var t = tIn
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6.0 { return p + (q - p) * 6.0 * t }
            if t < 1.0 / 2.0 { return q }
            if t < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - t) * 6.0 }
            return p
        }
        return (hue2rgb(h + 1.0 / 3.0), hue2rgb(h), hue2rgb(h - 1.0 / 3.0))
    }

    public static func detectCodeLanguage(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 12 else { return nil }

        // JSON check
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")) {
            if let data = trimmed.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) != nil {
                return "JSON"
            }
        }

        let lines = trimmed.components(separatedBy: .newlines)
        let multiLine = lines.count >= 2

        if trimmed.contains("import SwiftUI") || (trimmed.contains("func ") && (trimmed.contains("->") || trimmed.contains("let ") || trimmed.contains("struct "))) { return "Swift" }
        if trimmed.contains("fn ") && (trimmed.contains("let mut ") || trimmed.contains("impl ") || trimmed.contains("pub fn ")) { return "Rust" }
        if trimmed.contains("package ") && trimmed.contains("func ") && trimmed.contains(":=") { return "Go" }
        if trimmed.contains("def ") && trimmed.contains(":") && (trimmed.contains("import ") || trimmed.contains("return ") || multiLine) { return "Python" }
        if trimmed.contains("const ") || trimmed.contains("interface ") || trimmed.contains("export function") || trimmed.contains("=> {") { return "TypeScript" }
        let upper = trimmed.uppercased()
        if (upper.hasPrefix("SELECT ") || upper.hasPrefix("CREATE TABLE") || upper.hasPrefix("INSERT INTO") || upper.hasPrefix("UPDATE ")) && (upper.contains(" FROM ") || upper.contains(" VALUES ") || upper.contains(" SET ")) { return "SQL" }
        if trimmed.hasPrefix("#!/bin/") || trimmed.hasPrefix("curl ") || trimmed.hasPrefix("docker ") || trimmed.hasPrefix("git ") || trimmed.hasPrefix("swift ") { return "Shell" }
        if trimmed.hasPrefix("<") && (trimmed.contains("</") || trimmed.contains("/>")) && multiLine { return "HTML/XML" }
        return nil
    }

    // MARK: - Pasteboard Capture & Synthetic Ingest

    private func resetPollCadenceToActive() {
        lock.lock()
        idlePollCount = 0
        if isIdlePollBackoff, let timer = monitorTimer {
            isIdlePollBackoff = false
            timer.schedule(deadline: .now() + 0.65, repeating: 0.65, leeway: .milliseconds(250))
        }
        lock.unlock()
    }

    private func pollPasteboardIfChanged() {
        let current = NSPasteboard.general.changeCount
        lock.lock()
        let shouldIgnore = !isMonitoring || selfWriteTracker.shouldIgnoreChange(currentChangeCount: current)
        if shouldIgnore {
            if isMonitoring {
                idlePollCount += 1
                if idlePollCount >= 15 && !isIdlePollBackoff, let timer = monitorTimer {
                    isIdlePollBackoff = true
                    timer.schedule(deadline: .now() + 1.5, repeating: 1.5, leeway: .milliseconds(400))
                }
            }
            lock.unlock()
            return
        }
        idlePollCount = 0
        if isIdlePollBackoff, let timer = monitorTimer {
            isIdlePollBackoff = false
            timer.schedule(deadline: .now() + 0.65, repeating: 0.65, leeway: .milliseconds(250))
        }
        lock.unlock()
        _ = captureCurrentPasteboard()
    }

    @discardableResult
    public func captureCurrentPasteboard() -> ClipboardEntry? {
        let pb = NSPasteboard.general
        let currentCount = pb.changeCount
        lock.lock()
        if selfWriteTracker.inFlightWriteDepth > 0 {
            lock.unlock()
            return nil
        }
        selfWriteTracker.recordObservedChange(changeCount: currentCount)
        lock.unlock()

        let rawTypes = (pb.types ?? []).map(\.rawValue)
        let frontApp = NSWorkspace.shared.frontmostApplication
        let bundleID = frontApp?.bundleIdentifier
        let appName = frontApp?.localizedName

        let settings = currentPrivacySettings()
        let privacy = Self.evaluatePrivacy(
            pasteboardTypeRawValues: rawTypes,
            sourceAppBundleID: bundleID,
            sourceAppName: appName,
            excludedApps: settings.excludedApps,
            excludeTransientAndAutoGenerated: settings.excludeTransientAndAuto
        )
        if privacy.shouldBlock {
            lock.lock()
            blockedCaptureCount += 1
            lock.unlock()
            return nil
        }

        if let fileURL = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])?.first as? URL, fileURL.isFileURL {
            return ingestFile(url: fileURL, sourceAppBundleID: bundleID, sourceAppName: appName, pasteboardTypes: rawTypes)
        }
        let hasPlainText = (pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        if !hasPlainText, let imageData = pb.data(forType: .png) ?? pb.data(forType: .tiff) {
            return ingestImage(data: imageData, sourceAppBundleID: bundleID, sourceAppName: appName, pasteboardTypes: rawTypes)
        }
        if let text = pb.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let rtfData = ClipboardRichDataPolicy.sanitized(pb.data(forType: .rtf))
            let htmlData = ClipboardRichDataPolicy.sanitized(pb.data(forType: .html))
            return ingestText(
                text,
                sourceAppBundleID: bundleID,
                sourceAppName: appName,
                pasteboardTypes: rawTypes,
                rtfData: rtfData,
                htmlData: htmlData
            )
        }
        if let imageData = pb.data(forType: .png) ?? pb.data(forType: .tiff) {
            return ingestImage(data: imageData, sourceAppBundleID: bundleID, sourceAppName: appName, pasteboardTypes: rawTypes)
        }
        return nil
    }

    /// Ingests text, automatically classifying Link (with UTM strip), Color (HEX/RGB/HSL), Code, or Plain Text.
    @discardableResult
    public func ingestText(
        _ rawText: String,
        sourceAppBundleID: String? = nil,
        sourceAppName: String? = nil,
        pasteboardTypes: [String] = [],
        rtfData: Data? = nil,
        htmlData: Data? = nil
    ) -> ClipboardEntry? {
        let settings = currentPrivacySettings()
        let privacy = Self.evaluatePrivacy(
            pasteboardTypeRawValues: pasteboardTypes,
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName,
            excludedApps: settings.excludedApps,
            excludeTransientAndAutoGenerated: settings.excludeTransientAndAuto
        )
        if privacy.shouldBlock {
            lock.lock()
            blockedCaptureCount += 1
            lock.unlock()
            return nil
        }

        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var kind: ClipboardItemKind = .text
        var finalText = rawText
        var previewTitle = trimmed.components(separatedBy: .newlines).first.map { String($0.prefix(90)) } ?? ""
        var codeLang: String?
        var colorInfo: ClipboardColorInfo?
        var urlHost: String?
        var strippedCount = 0

        if let parsedColor = Self.parseColor(from: trimmed) {
            kind = .color
            colorInfo = parsedColor
            previewTitle = parsedColor.hex
            finalText = trimmed
        } else if let url = URL(string: trimmed),
                  let scheme = url.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  let host = url.host, !host.isEmpty,
                  !trimmed.contains("\n"), !trimmed.contains(" ") {
            kind = .link
            urlHost = host
            if autoStripTrackingParams {
                let cleaned = Self.cleanTrackingParameters(from: trimmed)
                finalText = cleaned.cleaned
                strippedCount = cleaned.removedCount
            } else {
                finalText = trimmed
            }
            previewTitle = host
        } else if let lang = Self.detectCodeLanguage(from: trimmed) {
            kind = .code
            codeLang = lang
            previewTitle = "\(lang) · \(trimmed.components(separatedBy: .newlines).count)L"
        }

        let safeRTF = (kind == .text) ? ClipboardRichDataPolicy.sanitized(rtfData) : nil
        let safeHTML = (kind == .text) ? ClipboardRichDataPolicy.sanitized(htmlData) : nil
        let hash = sha256Hex(Data(finalText.utf8))
        let now = Date()
        let entry = ClipboardEntry(
            kind: kind,
            text: finalText,
            rawText: rawText,
            previewTitle: previewTitle,
            codeLanguage: codeLang,
            colorInfo: colorInfo,
            urlHost: urlHost,
            strippedTrackingParamsCount: strippedCount,
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName,
            contentHash: hash,
            byteSize: finalText.utf8.count,
            rtfData: safeRTF,
            htmlData: safeHTML,
            createdAt: now,
            updatedAt: now
        )
        return upsertEntry(entry)
    }

    /// Ingests an image payload, storing PNG under `data/images/` and an ImageIO JPEG thumbnail under `cache/thumbs/`.
    @discardableResult
    public func ingestImage(
        data: Data,
        sourceAppBundleID: String? = nil,
        sourceAppName: String? = nil,
        pasteboardTypes: [String] = []
    ) -> ClipboardEntry? {
        let settings = currentPrivacySettings()
        let privacy = Self.evaluatePrivacy(
            pasteboardTypeRawValues: pasteboardTypes,
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName,
            excludedApps: settings.excludedApps,
            excludeTransientAndAutoGenerated: settings.excludeTransientAndAuto
        )
        if privacy.shouldBlock {
            lock.lock()
            blockedCaptureCount += 1
            lock.unlock()
            return nil
        }
        guard !data.isEmpty else { return nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let width = cgImage.width
        let height = cgImage.height
        let hash = sha256Hex(data)
        let shortHash = String(hash.prefix(24))
        let imgRel = "images/\(shortHash).png"
        let thumbRel = "thumbs/\(shortHash).jpg"

        let png = encodePNG(cgImage: cgImage) ?? data
        let thumbnail = createThumbnailJPEG(from: source, maxPixelSize: 360)

        let now = Date()
        let entry = ClipboardEntry(
            kind: .image,
            text: "Image \(width)x\(height)",
            rawText: "Image \(width)x\(height)",
            previewTitle: "\(width) x \(height) px",
            imageRelativePath: imgRel,
            thumbnailRelativePath: thumbRel,
            imageWidth: width,
            imageHeight: height,
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName,
            contentHash: hash,
            byteSize: png.count,
            createdAt: now,
            updatedAt: now
        )
        // Publish the row before writing a reused filename. Cleanup checks for a live owner.
        return upsertEntry(entry) {
            let image = dataDirURL.appendingPathComponent(imgRel)
            let thumb = cacheDirURL.appendingPathComponent(thumbRel)
            try? fm.createDirectory(at: image.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.createDirectory(at: thumb.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? png.write(to: image, options: .atomic)
            try? thumbnail?.write(to: thumb, options: .atomic)
        }
    }

    @discardableResult
    public func ingestFile(
        url: URL,
        sourceAppBundleID: String? = nil,
        sourceAppName: String? = nil,
        pasteboardTypes: [String] = []
    ) -> ClipboardEntry? {
        let settings = currentPrivacySettings()
        let privacy = Self.evaluatePrivacy(
            pasteboardTypeRawValues: pasteboardTypes,
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName,
            excludedApps: settings.excludedApps,
            excludeTransientAndAutoGenerated: settings.excludeTransientAndAuto
        )
        if privacy.shouldBlock {
            lock.lock()
            blockedCaptureCount += 1
            lock.unlock()
            return nil
        }
        let path = url.standardizedFileURL.path
        let attrs = try? fm.attributesOfItem(atPath: path)
        let fileSize = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
        let hash = sha256Hex(Data(("file://" + path).utf8))
        let now = Date()

        let entry = ClipboardEntry(
            kind: .file,
            text: path,
            rawText: path,
            previewTitle: url.lastPathComponent,
            filePath: path,
            fileSizeBytes: fileSize,
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName,
            contentHash: hash,
            byteSize: Int(min(UInt64(Int.max), fileSize)),
            createdAt: now,
            updatedAt: now
        )
        return upsertEntry(entry)
    }

    // MARK: - Thumbnail & Image Loading

    public func thumbnailImage(for entry: ClipboardEntry) -> NSImage? {
        guard let rel = entry.thumbnailRelativePath ?? entry.imageRelativePath else { return nil }
        if let cached = thumbCache.object(forKey: rel as NSString) {
            return cached
        }
        lock.lock()
        let url = entry.thumbnailRelativePath != nil
            ? cacheDirURL.appendingPathComponent(rel)
            : dataDirURL.appendingPathComponent(rel)
        lock.unlock()
        guard let img = NSImage(contentsOf: url) else { return nil }
        let cost = Int(img.size.width * img.size.height * 4)
        thumbCache.setObject(img, forKey: rel as NSString, cost: max(1, cost))
        return img
    }

    public func fullImageData(for entry: ClipboardEntry) -> Data? {
        guard let rel = entry.imageRelativePath else { return nil }
        lock.lock()
        let url = dataDirURL.appendingPathComponent(rel)
        lock.unlock()
        return try? Data(contentsOf: url)
    }

    // MARK: - Vision On-Device OCR

    public func recognizeText(fromImageData data: Data) async -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = OCRTextRecognition.makeRequest()
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                    let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(returning: joined.isEmpty ? nil : joined)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    @discardableResult
    public func performOCR(entryID: String) async -> String? {
        guard let entry = entry(byID: entryID),
              let data = fullImageData(for: entry) else {
            return nil
        }
        guard let recognized = await recognizeText(fromImageData: data) else {
            return nil
        }
        updateOCRText(entryID: entryID, ocrText: recognized)
        return recognized
    }

    public func updateOCRText(entryID: String, ocrText: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        execTextSQL("UPDATE clip_items SET ocr_text = ?1 WHERE id = ?2;", bindings: [ocrText, entryID], db: db)
        rebuildFTSRowLocked(entryID: entryID)
        notifyChangedUnlockedAfterLock()
    }

    // MARK: - Copy & Instant Paste (Pure Paste + CGEvent Cmd+V Fallback)

    @discardableResult
    public func copyToPasteboard(
        _ entry: ClipboardEntry,
        asPlainText: Bool? = nil,
        stripTracking: Bool? = nil
    ) -> Bool {
        let plain = asPlainText ?? purePasteDefault
        let strip = stripTracking ?? autoStripTrackingParams
        let pb = NSPasteboard.general

        lock.lock()
        selfWriteTracker.beginOwnWrite()
        lock.unlock()
        defer {
            lock.lock()
            selfWriteTracker.endOwnWrite(newChangeCount: pb.changeCount)
            lock.unlock()
        }

        pb.clearContents()
        var wrote = false

        switch entry.kind {
        case .image:
            if plain, let ocr = entry.ocrText, !ocr.isEmpty {
                wrote = pb.setString(ocr, forType: .string)
            } else if let data = fullImageData(for: entry) {
                wrote = pb.setData(data, forType: .png)
            } else {
                wrote = pb.setString(entry.text, forType: .string)
            }
        case .file:
            if plain {
                wrote = pb.setString(entry.filePath ?? entry.text, forType: .string)
            } else if let path = entry.filePath {
                wrote = pb.writeObjects([URL(fileURLWithPath: path) as NSURL])
            } else {
                wrote = pb.setString(entry.text, forType: .string)
            }
        case .link:
            let payload = strip ? Self.cleanTrackingParameters(from: entry.text).cleaned : entry.rawText
            wrote = pb.setString(payload, forType: .string)
        case .text, .code, .color:
            let payload = plain ? entry.text : entry.rawText
            wrote = pb.setString(payload, forType: .string)
            if !plain {
                let rich = (entry.rtfData == nil && entry.htmlData == nil) ? (self.entry(byID: entry.id) ?? entry) : entry
                if let rtf = ClipboardRichDataPolicy.sanitized(rich.rtfData) {
                    wrote = pb.setData(rtf, forType: .rtf) || wrote
                }
                if let html = ClipboardRichDataPolicy.sanitized(rich.htmlData) {
                    wrote = pb.setData(html, forType: .html) || wrote
                }
            }
        }

        return wrote
    }

    @discardableResult
    public func copyPlainString(_ text: String) -> Bool {
        let pb = NSPasteboard.general
        lock.lock()
        selfWriteTracker.beginOwnWrite()
        lock.unlock()
        defer {
            lock.lock()
            selfWriteTracker.endOwnWrite(newChangeCount: pb.changeCount)
            lock.unlock()
        }
        pb.clearContents()
        return pb.setString(text, forType: .string)
    }

    /// Copies entry and sends Cmd+V via CGEvent only after confirming the previous external app is frontmost.
    @MainActor
    @discardableResult
    public func pasteEntry(
        _ entry: ClipboardEntry,
        asPlainText: Bool? = nil,
        simulateKeystroke: Bool = true,
        targetAppPID: Int32? = nil,
        activationTimeout: TimeInterval = ClipboardPasteFlowPlanner.defaultActivationTimeoutSeconds
    ) async -> ClipboardPasteOutcome {
        guard copyToPasteboard(entry, asPlainText: asPlainText) else {
            return .failed
        }
        guard simulateKeystroke, AXIsProcessTrusted() else {
            return .copiedFallbackNoAccessibility
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownBundle = Bundle.main.bundleIdentifier
        let currentFrontApp = NSWorkspace.shared.frontmostApplication.map {
            ClipboardPasteTargetApp(
                pid: $0.processIdentifier,
                bundleID: $0.bundleIdentifier,
                localizedName: $0.localizedName
            )
        }

        let trackedExternal = trackedExternalApp()

        let explicitTarget = targetAppPID.map { ClipboardPasteTargetApp(pid: $0) }
        guard let target = ClipboardPasteFlowPlanner.resolveTargetApp(
            currentFrontmost: explicitTarget ?? currentFrontApp,
            lastExternal: trackedExternal,
            ownPID: ownPID,
            ownBundleID: ownBundle
        ) else {
            return .copiedSelfWindowBlocked
        }

        let targetRunningApp = NSRunningApplication(processIdentifier: target.pid)
        guard let targetRunningApp, !targetRunningApp.isTerminated else {
            return .copiedTargetNotActivated
        }

        let becameFrontmost = await ClipboardPasteFlowPlanner.waitForTargetActivation(
            targetPID: target.pid,
            ownPID: ownPID,
            timeoutSeconds: activationTimeout,
            currentFrontmostPID: { NSWorkspace.shared.frontmostApplication?.processIdentifier },
            requestActivate: { targetRunningApp.activate(options: []) }
        )

        let outcome = ClipboardPasteFlowPlanner.decideOutcome(
            copySucceeded: true,
            simulateKeystroke: simulateKeystroke,
            accessibilityGranted: true,
            targetPID: target.pid,
            ownPID: ownPID,
            targetBecameFrontmost: becameFrontmost
        )
        guard outcome == .pastedViaCGEvent else {
            return outcome
        }

        guard let src = CGEventSource(stateID: .hidSystemState),
              let vDown = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: true),
              let vUp = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: false) else {
            return .copiedFallbackNoAccessibility
        }
        vDown.flags = .maskCommand
        vUp.flags = .maskCommand
        vDown.post(tap: .cghidEventTap)
        vUp.post(tap: .cghidEventTap)
        return .pastedViaCGEvent
    }

    // MARK: - Search (SQLite3 FTS5 < 10ms) & Queries

    public func search(
        query: String = "",
        kind: ClipboardItemKind? = nil,
        pinboardID: String? = nil,
        limit: Int = 200
    ) -> ClipboardSearchResult {
        let start = CFAbsoluteTimeGetCurrent()
        lock.lock()
        defer { lock.unlock() }
        guard let db else {
            return ClipboardSearchResult(entries: [], elapsedMs: 0, totalCount: 0)
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let total = totalItemCountLocked() ?? 0
        let entries: [ClipboardEntry]

        if trimmed.isEmpty {
            entries = queryWithoutFTSLocked(db: db, kind: kind, pinboardID: pinboardID, limit: limit)
        } else {
            let ftsResult = queryWithFTSLocked(db: db, query: trimmed, kind: kind, pinboardID: pinboardID, limit: limit)
            if ftsResult.isEmpty {
                entries = queryLikeFallbackLocked(db: db, query: trimmed, kind: kind, pinboardID: pinboardID, limit: limit)
            } else {
                entries = ftsResult
            }
        }

        let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return ClipboardSearchResult(entries: entries, elapsedMs: elapsed, totalCount: total)
    }

    public func entry(byID id: String) -> ClipboardEntry? {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return nil }
        let sql = "SELECT \(Self.itemColumns) FROM clip_items WHERE id = ?1 LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, id, -1, transient)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return decodeRowLocked(stmt: stmt, db: db)
        }
        return nil
    }

    public func totalCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return totalItemCountLocked() ?? 0
    }

    // MARK: - Pinning & Unlimited Pinboards

    public func togglePin(entryID: String) {
        lock.lock()
        if let db { execTextSQL("UPDATE clip_items SET is_pinned = CASE WHEN is_pinned = 1 THEN 0 ELSE 1 END WHERE id = ?1;", bindings: [entryID], db: db) }
        lock.unlock()
        runRetentionMaintenance(force: true)
        notifyChanged()
    }

    public func listPinboards() -> [ClipboardPinboard] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, name, tint_index, created_at FROM pinboards ORDER BY created_at ASC;", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var boards: [ClipboardPinboard] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            boards.append(ClipboardPinboard(
                id: columnText(stmt, 0),
                name: columnText(stmt, 1),
                tintIndex: Int(sqlite3_column_int(stmt, 2)),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3)),
                isSystem: false
            ))
        }
        return boards
    }

    @discardableResult
    public func createPinboard(name: String, tintIndex: Int = 0) -> ClipboardPinboard? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let board = ClipboardPinboard(id: UUID().uuidString, name: trimmed, tintIndex: tintIndex, createdAt: Date(), isSystem: false)
        lock.lock()
        guard let db else { lock.unlock(); return nil }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "INSERT INTO pinboards (id, name, tint_index, created_at) VALUES (?1, ?2, ?3, ?4);", -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(stmt, 1, board.id, -1, transient)
            sqlite3_bind_text(stmt, 2, board.name, -1, transient)
            sqlite3_bind_int(stmt, 3, Int32(board.tintIndex))
            sqlite3_bind_double(stmt, 4, board.createdAt.timeIntervalSince1970)
            _ = sqlite3_step(stmt)
        }
        lock.unlock()
        notifyChanged()
        return board
    }

    public func deletePinboard(id: String) {
        lock.lock()
        if let db {
            execTextSQL("DELETE FROM pinboard_items WHERE pinboard_id = ?1;", bindings: [id], db: db)
            execTextSQL("DELETE FROM pinboards WHERE id = ?1;", bindings: [id], db: db)
        }
        lock.unlock()
        runRetentionMaintenance(force: true)
        notifyChanged()
    }

    public func assign(entryID: String, toPinboard pinboardID: String, assigned: Bool) {
        lock.lock()
        if let db {
            if assigned {
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "INSERT OR IGNORE INTO pinboard_items (pinboard_id, entry_id, added_at) VALUES (?1, ?2, ?3);", -1, &stmt, nil) == SQLITE_OK {
                    defer { sqlite3_finalize(stmt) }
                    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                    sqlite3_bind_text(stmt, 1, pinboardID, -1, transient)
                    sqlite3_bind_text(stmt, 2, entryID, -1, transient)
                    sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970)
                    _ = sqlite3_step(stmt)
                }
            } else {
                execTextSQL("DELETE FROM pinboard_items WHERE pinboard_id = ?1 AND entry_id = ?2;", bindings: [pinboardID, entryID], db: db)
            }
        }
        lock.unlock()
        if !assigned { runRetentionMaintenance(force: true) }
        notifyChanged()
    }

    // MARK: - Deletion & Retention

    public func deleteEntry(id: String) {
        var files: [(String?, String?)] = []
        lock.lock()
        if let db {
            var fStmt: OpaquePointer?
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            if sqlite3_prepare_v2(db, "SELECT image_rel, thumb_rel FROM clip_items WHERE id = ?1;", -1, &fStmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(fStmt) }
                sqlite3_bind_text(fStmt, 1, id, -1, transient)
                if sqlite3_step(fStmt) == SQLITE_ROW {
                    files.append((optionalColumnText(fStmt, 0), optionalColumnText(fStmt, 1)))
                }
            }
            execTextSQL("DELETE FROM pinboard_items WHERE entry_id = ?1;", bindings: [id], db: db)
            execTextSQL("DELETE FROM clip_fts WHERE entry_id = ?1;", bindings: [id], db: db)
            execTextSQL("DELETE FROM clip_items WHERE id = ?1;", bindings: [id], db: db)
        }
        let dURL = dataDirURL
        let cURL = cacheDirURL
        lock.unlock()
        try? removeMediaFiles(files, dataDir: dURL, cacheDir: cURL)
        notifyChanged()
    }

    public func configureRetention(_ readDays: @escaping @Sendable () -> Int?) {
        lock.withLock {
            createdHistory = false
            readRetentionDays = readDays
        }
        runRetentionMaintenance(force: true)
    }

    // The monitor ticks even when the pasteboard is idle. Never start capture for maintenance.
    @discardableResult
    func runRetentionMaintenance(at now: Date = Date(), force: Bool = false) -> Int {
        lock.withLock {
            guard force || now >= nextRetentionCheck else { return 0 }
            nextRetentionCheck = now.addingTimeInterval(3600)
            guard let days = readRetentionDays?(), Self.retentionPeriods.contains(days) else { return 0 }
            let cutoff = now.timeIntervalSince1970 - Double(days) * 86400
            return deleteMatchingUnpinnedLocked(cutoffTimestamp: cutoff)
        }
    }

    @discardableResult
    public func clearUnpinnedHistory() -> Int {
        lock.withLock { deleteMatchingUnpinnedLocked(cutoffTimestamp: nil) }
    }

    @discardableResult
    public func purgeExpired(olderThanDays days: Int? = nil) -> Int {
        lock.withLock {
            guard let days = days ?? readRetentionDays?(), days > 0 else { return 0 }
            let cutoff = Date().timeIntervalSince1970 - Double(days) * 86400
            return deleteMatchingUnpinnedLocked(cutoffTimestamp: cutoff)
        }
    }

    private func deleteMatchingUnpinnedLocked(cutoffTimestamp: Double?) -> Int {
        guard let db else { return 0 }
        var predicate = "is_pinned = 0 AND id NOT IN (SELECT entry_id FROM pinboard_items)"
        if let cutoffTimestamp { predicate += " AND updated_at <= \(cutoffTimestamp)" }
        let count: Int
        do {
            // Serialize selection and deletion with changes made by the other process.
            try execUnlocked("""
                BEGIN IMMEDIATE;
                INSERT OR IGNORE INTO clip_pending_media
                    SELECT image_rel, thumb_rel FROM clip_items WHERE image_rel IS NOT NULL AND \(predicate);
                DELETE FROM clip_items WHERE \(predicate);
                """)
            count = Int(sqlite3_changes(db))
            if count > 0 {
                try execUnlocked("DELETE FROM clip_fts WHERE entry_id NOT IN (SELECT id FROM clip_items);")
            }
            try execUnlocked("COMMIT;")
        } catch {
            try? execUnlocked("ROLLBACK;")
            nextRetentionCheck = Date().addingTimeInterval(60)
            return 0
        }
        drainExpiredMediaLocked(db)
        if count > 0 {
            try? execUnlocked("PRAGMA incremental_vacuum;")
            notifyChangedUnlockedAfterLock()
        }
        return count
    }

    // File removal follows the committed database change. Retry unfinished work on the next sweep.
    private func drainExpiredMediaLocked(_ db: OpaquePointer) {
        do {
            try execUnlocked("BEGIN IMMEDIATE;")
            let query = """
                SELECT image_rel, thumb_rel FROM clip_pending_media
                WHERE image_rel NOT IN (SELECT image_rel FROM clip_items WHERE image_rel IS NOT NULL)
                  AND (thumb_rel IS NULL OR thumb_rel NOT IN (SELECT thumb_rel FROM clip_items WHERE thumb_rel IS NOT NULL));
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }
            defer { sqlite3_finalize(stmt) }
            var status = sqlite3_step(stmt)
            while status == SQLITE_ROW {
                try removeMediaFiles([(optionalColumnText(stmt, 0), optionalColumnText(stmt, 1))], dataDir: dataDirURL, cacheDir: cacheDirURL)
                status = sqlite3_step(stmt)
            }
            guard status == SQLITE_DONE else { throw CocoaError(.fileReadCorruptFile) }
            try execUnlocked("DELETE FROM clip_pending_media; COMMIT;")
        } catch {
            try? execUnlocked("ROLLBACK;")
        }
    }

    private func removeMediaFiles(_ files: [(String?, String?)], dataDir: URL, cacheDir: URL) throws {
        func remove(_ path: String, in root: URL, folder: String) throws {
            let url = root.appendingPathComponent(path)
            let parent = root.resolvingSymlinksInPath().appendingPathComponent(folder)
            guard path == "\(folder)/\(url.lastPathComponent)",
                  url.deletingLastPathComponent().resolvingSymlinksInPath().path == parent.path,
                  fm.fileExists(atPath: url.path),
                  try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return }
            try fm.removeItem(at: url)
        }
        for (img, thumb) in files {
            if let img { try remove(img, in: dataDir, folder: "images") }
            if let thumb {
                thumbCache.removeObject(forKey: thumb as NSString)
                try remove(thumb, in: cacheDir, folder: "thumbs")
            }
        }
    }

    // MARK: - SQLite3 Internals

    private static let itemColumns = """
        id, kind, text, raw_text, preview_title, code_lang, color_json,
        image_rel, thumb_rel, image_w, image_h, ocr_text, file_path, file_size,
        url_host, stripped_params, source_bundle, source_app, is_pinned,
        content_hash, byte_size, created_at, updated_at, rtf_data, html_data
        """

    private func prepareStorageLocked() throws {
        try fm.createDirectory(at: dataDirURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: cacheDirURL, withIntermediateDirectories: true)
        createdHistory = !fm.fileExists(atPath: sqliteURL.path)
        if sqlite3_open(sqliteURL.path, &db) != SQLITE_OK {
            closeDatabaseLocked()
            return
        }
        sqlite3_busy_timeout(db, 250)
        try execUnlocked("PRAGMA journal_mode = WAL; PRAGMA auto_vacuum = INCREMENTAL; PRAGMA cache_size = -1000; PRAGMA foreign_keys = ON;")
        try execUnlocked("""
            CREATE TABLE IF NOT EXISTS clip_items (
                id TEXT PRIMARY KEY, kind TEXT NOT NULL, text TEXT NOT NULL, raw_text TEXT NOT NULL,
                preview_title TEXT NOT NULL, code_lang TEXT, color_json TEXT, image_rel TEXT, thumb_rel TEXT,
                image_w INTEGER, image_h INTEGER, ocr_text TEXT, file_path TEXT, file_size INTEGER,
                url_host TEXT, stripped_params INTEGER NOT NULL DEFAULT 0, source_bundle TEXT, source_app TEXT,
                is_pinned INTEGER NOT NULL DEFAULT 0, content_hash TEXT NOT NULL UNIQUE,
                byte_size INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL, updated_at REAL NOT NULL,
                rtf_data BLOB, html_data BLOB
            );
            CREATE INDEX IF NOT EXISTS idx_clip_updated ON clip_items(updated_at DESC);
            CREATE INDEX IF NOT EXISTS idx_clip_kind ON clip_items(kind, updated_at DESC);
            CREATE VIRTUAL TABLE IF NOT EXISTS clip_fts USING fts5(entry_id UNINDEXED, text, preview_title, ocr_text, source_app, code_lang, tokenize = 'unicode61');
            CREATE TABLE IF NOT EXISTS clip_pending_media (image_rel TEXT PRIMARY KEY, thumb_rel TEXT);
            CREATE TABLE IF NOT EXISTS pinboards (id TEXT PRIMARY KEY, name TEXT NOT NULL, tint_index INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS pinboard_items (pinboard_id TEXT NOT NULL, entry_id TEXT NOT NULL, added_at REAL NOT NULL, PRIMARY KEY (pinboard_id, entry_id));
            """)
        migrateRichDataColumnsLocked()
    }

    private func migrateRichDataColumnsLocked() {
        guard let db else { return }
        var existingCols: Set<String> = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(clip_items);", -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                existingCols.insert(columnText(stmt, 1).lowercased())
            }
        }
        if !existingCols.contains("rtf_data") {
            _ = try? execUnlocked("ALTER TABLE clip_items ADD COLUMN rtf_data BLOB;")
        }
        if !existingCols.contains("html_data") {
            _ = try? execUnlocked("ALTER TABLE clip_items ADD COLUMN html_data BLOB;")
        }
    }

    private func closeDatabase() {
        lock.lock()
        closeDatabaseLocked()
        lock.unlock()
    }

    private func closeDatabaseLocked() {
        if let db {
            sqlite3_close(db)
            self.db = nil
        }
    }

    private func execUnlocked(_ sql: String) throws {
        guard let db else { return }
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &err)
        if rc != SQLITE_OK {
            sqlite3_free(err)
            throw NSError(domain: "ClipboardProBroker", code: Int(rc))
        }
    }

    private func upsertEntry(_ entry: ClipboardEntry, storeMedia: () -> Void = {}) -> ClipboardEntry? {
        lock.lock()
        if db == nil {
            try? prepareStorageLocked()
        }
        guard let db else {
            lock.unlock()
            return nil
        }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        // Deduplicate by content_hash: bump updated_at instead of creating duplicates
        let checkSQL = "SELECT id FROM clip_items WHERE content_hash = ?1 LIMIT 1;"
        var cStmt: OpaquePointer?
        var existingID: String?
        if sqlite3_prepare_v2(db, checkSQL, -1, &cStmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(cStmt) }
            sqlite3_bind_text(cStmt, 1, entry.contentHash, -1, transient)
            if sqlite3_step(cStmt) == SQLITE_ROW {
                existingID = columnText(cStmt, 0)
            }
        }

        let targetID: String
        if let existingID {
            targetID = existingID
            let updSQL = "UPDATE clip_items SET updated_at = ?1, source_bundle = COALESCE(?2, source_bundle), source_app = COALESCE(?3, source_app), rtf_data = COALESCE(?4, rtf_data), html_data = COALESCE(?5, html_data) WHERE id = ?6;"
            var uStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, updSQL, -1, &uStmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(uStmt) }
                sqlite3_bind_double(uStmt, 1, entry.updatedAt.timeIntervalSince1970)
                bindOptionalText(uStmt, 2, entry.sourceAppBundleID)
                bindOptionalText(uStmt, 3, entry.sourceAppName)
                bindOptionalBlob(uStmt, 4, ClipboardRichDataPolicy.sanitized(entry.rtfData))
                bindOptionalBlob(uStmt, 5, ClipboardRichDataPolicy.sanitized(entry.htmlData))
                sqlite3_bind_text(uStmt, 6, existingID, -1, transient)
                _ = sqlite3_step(uStmt)
            }
            // Keep FTS5 source_app column in sync when a duplicate entry is re-copied from another app.
            rebuildFTSRowLocked(entryID: existingID)
        } else {
            targetID = entry.id
            let insSQL = """
                INSERT INTO clip_items (
                    id, kind, text, raw_text, preview_title, code_lang, color_json,
                    image_rel, thumb_rel, image_w, image_h, ocr_text, file_path, file_size,
                    url_host, stripped_params, source_bundle, source_app, is_pinned,
                    content_hash, byte_size, created_at, updated_at, rtf_data, html_data
                ) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17,?18,?19,?20,?21,?22,?23,?24,?25);
                """
            var iStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, insSQL, -1, &iStmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(iStmt) }
                let colorJSON: String? = entry.colorInfo.flatMap { info in
                    (try? JSONEncoder().encode(info)).flatMap { String(data: $0, encoding: .utf8) }
                }
                sqlite3_bind_text(iStmt, 1, entry.id, -1, transient)
                sqlite3_bind_text(iStmt, 2, entry.kind.rawValue, -1, transient)
                sqlite3_bind_text(iStmt, 3, entry.text, -1, transient)
                sqlite3_bind_text(iStmt, 4, entry.rawText, -1, transient)
                sqlite3_bind_text(iStmt, 5, entry.previewTitle, -1, transient)
                bindOptionalText(iStmt, 6, entry.codeLanguage)
                bindOptionalText(iStmt, 7, colorJSON)
                bindOptionalText(iStmt, 8, entry.imageRelativePath)
                bindOptionalText(iStmt, 9, entry.thumbnailRelativePath)
                bindOptionalInt(iStmt, 10, entry.imageWidth)
                bindOptionalInt(iStmt, 11, entry.imageHeight)
                bindOptionalText(iStmt, 12, entry.ocrText)
                bindOptionalText(iStmt, 13, entry.filePath)
                bindOptionalInt64(iStmt, 14, entry.fileSizeBytes.map { Int64(bitPattern: $0) })
                bindOptionalText(iStmt, 15, entry.urlHost)
                sqlite3_bind_int(iStmt, 16, Int32(entry.strippedTrackingParamsCount))
                bindOptionalText(iStmt, 17, entry.sourceAppBundleID)
                bindOptionalText(iStmt, 18, entry.sourceAppName)
                sqlite3_bind_int(iStmt, 19, entry.isPinned ? 1 : 0)
                sqlite3_bind_text(iStmt, 20, entry.contentHash, -1, transient)
                sqlite3_bind_int(iStmt, 21, Int32(entry.byteSize))
                sqlite3_bind_double(iStmt, 22, entry.createdAt.timeIntervalSince1970)
                sqlite3_bind_double(iStmt, 23, entry.updatedAt.timeIntervalSince1970)
                bindOptionalBlob(iStmt, 24, ClipboardRichDataPolicy.sanitized(entry.rtfData))
                bindOptionalBlob(iStmt, 25, ClipboardRichDataPolicy.sanitized(entry.htmlData))
                _ = sqlite3_step(iStmt)
            }
            rebuildFTSRowLocked(entryID: targetID)
        }

        let stored = fetchEntryByIDLocked(targetID, db: db)
        if stored != nil { storeMedia() }
        lock.unlock()
        notifyChanged()
        return stored
    }

    private func rebuildFTSRowLocked(entryID: String) {
        guard let db else { return }
        execTextSQL("DELETE FROM clip_fts WHERE entry_id = ?1;", bindings: [entryID], db: db)
        let insSQL = """
            INSERT INTO clip_fts (entry_id, text, preview_title, ocr_text, source_app, code_lang)
            SELECT id, text, preview_title, COALESCE(ocr_text, ''), COALESCE(source_app, ''), COALESCE(code_lang, '')
            FROM clip_items WHERE id = ?1;
            """
        execTextSQL(insSQL, bindings: [entryID], db: db)
    }

    private func execTextSQL(_ sql: String, bindings: [String], db: OpaquePointer) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (idx, val) in bindings.enumerated() {
            sqlite3_bind_text(stmt, Int32(idx + 1), val, -1, transient)
        }
        _ = sqlite3_step(stmt)
    }

    private func queryWithoutFTSLocked(db: OpaquePointer, kind: ClipboardItemKind?, pinboardID: String?, limit: Int) -> [ClipboardEntry] {
        runFilteredQueryLocked(db: db, fromFTS: false, initialClause: nil, initialBinding: nil, kind: kind, pinboardID: pinboardID, limit: limit)
    }

    private func queryWithFTSLocked(db: OpaquePointer, query: String, kind: ClipboardItemKind?, pinboardID: String?, limit: Int) -> [ClipboardEntry] {
        let tokens = query.split(whereSeparator: \.isWhitespace).map { "\"\(String($0).replacingOccurrences(of: "\"", with: "\"\""))\"*" }
        guard !tokens.isEmpty else { return [] }
        return runFilteredQueryLocked(db: db, fromFTS: true, initialClause: "clip_fts MATCH ?1", initialBinding: tokens.joined(separator: " "), kind: kind, pinboardID: pinboardID, limit: limit)
    }

    public static func escapeLikePattern(_ query: String) -> String {
        // SQLite reads the pattern by code point: a "_" with a combining mark after it is still a wildcard there.
        var escaped = String.UnicodeScalarView()
        for scalar in query.unicodeScalars {
            if scalar == "\\" || scalar == "%" || scalar == "_" {
                escaped.append("\\")
            }
            escaped.append(scalar)
        }
        return String(escaped)
    }

    private func queryLikeFallbackLocked(db: OpaquePointer, query: String, kind: ClipboardItemKind?, pinboardID: String?, limit: Int) -> [ClipboardEntry] {
        let escaped = Self.escapeLikePattern(query)
        return runFilteredQueryLocked(
            db: db,
            fromFTS: false,
            initialClause: "(c.text LIKE ?1 ESCAPE '\\' OR c.preview_title LIKE ?1 ESCAPE '\\' OR COALESCE(c.ocr_text, '') LIKE ?1 ESCAPE '\\' OR COALESCE(c.source_app, '') LIKE ?1 ESCAPE '\\')",
            initialBinding: "%\(escaped)%",
            kind: kind,
            pinboardID: pinboardID,
            limit: limit
        )
    }

    private func runFilteredQueryLocked(
        db: OpaquePointer,
        fromFTS: Bool,
        initialClause: String?,
        initialBinding: String?,
        kind: ClipboardItemKind?,
        pinboardID: String?,
        limit: Int
    ) -> [ClipboardEntry] {
        var clauses: [String] = []
        var bindings: [String] = []
        if let initialClause, let initialBinding {
            clauses.append(initialClause)
            bindings.append(initialBinding)
        }
        if let kind {
            clauses.append("c.kind = ?\(bindings.count + 1)")
            bindings.append(kind.rawValue)
        }
        if let pinboardID, pinboardID != ClipboardPinboard.allBoardID {
            if pinboardID == ClipboardPinboard.pinnedBoardID {
                clauses.append("c.is_pinned = 1")
            } else {
                clauses.append("c.id IN (SELECT entry_id FROM pinboard_items WHERE pinboard_id = ?\(bindings.count + 1))")
                bindings.append(pinboardID)
            }
        }

        let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let fromSQL = fromFTS ? "FROM clip_fts f JOIN clip_items c ON c.id = f.entry_id" : "FROM clip_items c"
        let orderSQL = fromFTS ? "ORDER BY bm25(clip_fts), c.updated_at DESC" : "ORDER BY c.is_pinned DESC, c.updated_at DESC"
        let sql = "SELECT \(prefixedColumns("c")) \(fromSQL) \(whereSQL) \(orderSQL) LIMIT \(max(1, limit));"

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (idx, val) in bindings.enumerated() {
            sqlite3_bind_text(stmt, Int32(idx + 1), val, -1, transient)
        }
        var rows: [ClipboardEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let item = decodeRowLocked(stmt: stmt, db: db, loadPinboards: false) { rows.append(item) }
        }
        if !rows.isEmpty {
            let boardMap = pinboardIDsByEntryIDLocked(rows.map(\.id), db: db)
            for idx in rows.indices {
                rows[idx].pinboardIDs = boardMap[rows[idx].id] ?? []
            }
        }
        return rows
    }

    private func fetchEntryByIDLocked(_ id: String, db: OpaquePointer) -> ClipboardEntry? {
        let sql = "SELECT \(Self.itemColumns) FROM clip_items WHERE id = ?1 LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, id, -1, transient)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return decodeRowLocked(stmt: stmt, db: db)
        }
        return nil
    }

    private func decodeRowLocked(stmt: OpaquePointer?, db: OpaquePointer, loadPinboards: Bool = true) -> ClipboardEntry? {
        guard let stmt else { return nil }
        let id = columnText(stmt, 0)
        let colorInfo: ClipboardColorInfo? = optionalColumnText(stmt, 6)?.data(using: .utf8)
            .flatMap { try? JSONDecoder().decode(ClipboardColorInfo.self, from: $0) }
        return ClipboardEntry(
            id: id,
            kind: ClipboardItemKind(rawValue: columnText(stmt, 1)) ?? .text,
            text: columnText(stmt, 2),
            rawText: columnText(stmt, 3),
            previewTitle: columnText(stmt, 4),
            codeLanguage: optionalColumnText(stmt, 5),
            colorInfo: colorInfo,
            imageRelativePath: optionalColumnText(stmt, 7),
            thumbnailRelativePath: optionalColumnText(stmt, 8),
            imageWidth: optionalColumnInt(stmt, 9),
            imageHeight: optionalColumnInt(stmt, 10),
            ocrText: optionalColumnText(stmt, 11),
            filePath: optionalColumnText(stmt, 12),
            fileSizeBytes: optionalColumnInt64(stmt, 13).map { UInt64(bitPattern: $0) },
            urlHost: optionalColumnText(stmt, 14),
            strippedTrackingParamsCount: Int(sqlite3_column_int(stmt, 15)),
            sourceAppBundleID: optionalColumnText(stmt, 16),
            sourceAppName: optionalColumnText(stmt, 17),
            pinboardIDs: loadPinboards ? pinboardIDsForEntryLocked(id, db: db) : [],
            isPinned: sqlite3_column_int(stmt, 18) != 0,
            contentHash: columnText(stmt, 19),
            byteSize: Int(sqlite3_column_int(stmt, 20)),
            rtfData: optionalColumnBlob(stmt, 23),
            htmlData: optionalColumnBlob(stmt, 24),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 21)),
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 22))
        )
    }

    private func pinboardIDsByEntryIDLocked(_ entryIDs: [String], db: OpaquePointer) -> [String: [String]] {
        guard !entryIDs.isEmpty else { return [:] }
        var map: [String: [String]] = [:]
        let chunkSize = 200
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var start = 0
        while start < entryIDs.count {
            let end = min(start + chunkSize, entryIDs.count)
            let chunk = entryIDs[start..<end]
            let placeholders = chunk.indices.enumerated().map { "?\($0.offset + 1)" }.joined(separator: ", ")
            let sql = "SELECT entry_id, pinboard_id FROM pinboard_items WHERE entry_id IN (\(placeholders));"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(stmt) }
                for (offset, id) in chunk.enumerated() {
                    sqlite3_bind_text(stmt, Int32(offset + 1), id, -1, transient)
                }
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let entryID = columnText(stmt, 0)
                    let boardID = columnText(stmt, 1)
                    map[entryID, default: []].append(boardID)
                }
            }
            start = end
        }
        return map
    }

    private func pinboardIDsForEntryLocked(_ entryID: String, db: OpaquePointer) -> [String] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT pinboard_id FROM pinboard_items WHERE entry_id = ?1;", -1, &stmt, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, entryID, -1, transient)
        var ids: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            ids.append(columnText(stmt, 0))
        }
        return ids
    }

    private func totalItemCountLocked() -> Int? {
        guard let db else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM clip_items;", -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : nil
    }

    private func prefixedColumns(_ alias: String) -> String {
        Self.itemColumns
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            // Lists skip rich payloads (up to 4 MB per entry); copyToPasteboard loads them on demand.
            .map { $0 == "rtf_data" || $0 == "html_data" ? "NULL" : "\(alias).\($0)" }
            .joined(separator: ", ")
    }

    private func notifyChanged() {
        lock.lock()
        let handler = onDidChange
        lock.unlock()
        if let handler {
            DispatchQueue.main.async { handler() }
        }
    }

    private func notifyChangedUnlockedAfterLock() {
        let handler = onDidChange
        if let handler {
            DispatchQueue.main.async { handler() }
        }
    }

    // MARK: - ImageIO Helpers & SQLite Bindings

    private func encodePNG(cgImage: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cgImage, nil)
        return CGImageDestinationFinalize(dest) ? (data as Data) : nil
    }

    private func createThumbnailJPEG(from source: CGImageSource, maxPixelSize: Int) -> Data? {
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, thumb, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? (data as Data) : nil
    }

    private func sha256Hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private func columnText(_ stmt: OpaquePointer?, _ idx: Int32) -> String { sqlite3_column_text(stmt, idx).map { String(cString: $0) } ?? "" }
    private func optionalColumnText(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL, let cStr = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: cStr)
    }
    private func optionalColumnInt(_ stmt: OpaquePointer?, _ idx: Int32) -> Int? { sqlite3_column_type(stmt, idx) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, idx)) }
    private func optionalColumnInt64(_ stmt: OpaquePointer?, _ idx: Int32) -> Int64? { sqlite3_column_type(stmt, idx) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, idx) }
    private func bindOptionalText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String?) {
        if let value { sqlite3_bind_text(stmt, idx, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) } else { sqlite3_bind_null(stmt, idx) }
    }
    private func bindOptionalInt(_ stmt: OpaquePointer?, _ idx: Int32, _ value: Int?) {
        if let value { sqlite3_bind_int(stmt, idx, Int32(value)) } else { sqlite3_bind_null(stmt, idx) }
    }
    private func optionalColumnBlob(_ stmt: OpaquePointer?, _ idx: Int32) -> Data? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL else { return nil }
        let bytes = sqlite3_column_bytes(stmt, idx)
        guard bytes > 0, let ptr = sqlite3_column_blob(stmt, idx) else { return nil }
        return Data(bytes: ptr, count: Int(bytes))
    }
    private func bindOptionalBlob(_ stmt: OpaquePointer?, _ idx: Int32, _ value: Data?) {
        if let value, !value.isEmpty {
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            _ = value.withUnsafeBytes { raw in
                sqlite3_bind_blob(stmt, idx, raw.baseAddress, Int32(value.count), transient)
            }
        } else {
            sqlite3_bind_null(stmt, idx)
        }
    }
    private func bindOptionalInt64(_ stmt: OpaquePointer?, _ idx: Int32, _ value: Int64?) {
        if let value { sqlite3_bind_int64(stmt, idx, value) } else { sqlite3_bind_null(stmt, idx) }
    }
}
