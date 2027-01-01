import AppKit
import ApplicationServices
import Carbon
import Foundation

/// Value box passed across the AX serial queue and a waiting caller with timeout.
private final class DialogAXResultBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?

    var value: Value? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// Borderless non-activating panel that never steals key or main focus from the active file dialog.
private final class NonActivatingAttachPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - DialogJumpBroker (#26 Default Folder X Replacement)

public final class DialogJumpBroker: @unchecked Sendable {
    public static let shared = DialogJumpBroker()
    private static let ownerID = "modiv.dialogjump"
    private static let axQueueKey = DispatchSpecificKey<Bool>()

    private let lock = NSLock()
    private let axQueue: DispatchQueue
    private let finderQueue = DispatchQueue(label: "com.modiv.dialogjump.finder", qos: .utility)
    private let subfolderQueue = DispatchQueue(label: "com.modiv.dialogjump.subfolders", qos: .utility)

    private var settings = DialogJumpSettings()
    private var attachPanel: NSPanel?
    @MainActor private var presentedAttachState: DialogAttachPanelState?
    private var lastDetectedDialog: ActiveDialogInfo?
    private var cachedFinderWindows: [FinderWindowSnapshot] = []
    private var lastFinderRefreshTime: CFAbsoluteTime = 0
    private var cachedFinderPermission: FinderAutomationPermissionState = .notDetermined
    private var lastJumpFeedback: (message: String, isError: Bool)?
    private var isAutoAttachRunning: Bool = false
    private var dismissedDialogSignature: String?
    private var subfolderCache: [String: (node: DialogSubfolderNode, loadedAt: CFAbsoluteTime)] = [:]
    private static let subfolderCacheTTLSeconds: TimeInterval = 10.0

    // MARK: - Callbacks & Injectable Boundaries (Headless Testable)

    public var onPersistSettings: (@Sendable (String) -> Void)?
    public var localizeString: (@Sendable (String) -> String)?
    public var onStateChanged: (@Sendable () -> Void)?

    public var accessibilityCheckProvider: @Sendable () -> Bool = {
        AXIsProcessTrusted()
    }

    public var finderAutomationCheckProvider: @Sendable () -> FinderAutomationPermissionState = {
        DialogJumpBroker.queryPassiveFinderAutomationPermission()
    }

    public var directoryExistsProvider: @Sendable (String) -> Bool = { path in
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    public var subfolderReader: DialogSubfolderTreeBuilder.DirectoryReader = DialogSubfolderTreeBuilder.systemDirectoryReader
    public var subfolderCanonicalResolver: DialogSubfolderTreeBuilder.CanonicalPathResolver = DialogSubfolderTreeBuilder.defaultCanonicalPathResolver
    public var subfolderLimits: DialogSubfolderLimits = .standard

    public var finderOpener: @Sendable (String) -> Bool = { path in
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }

    /// Optional override for deterministic dialog detection in tests.
    public var activeDialogProvider: (@Sendable () -> ActiveDialogInfo?)?

    /// Low-level AX tree reader that runs on `axQueue` with a messaging timeout.
    public var axTreeReader: @Sendable (_ messagingTimeout: Float) -> (appName: String, bundleID: String, pid: pid_t, tree: DialogAXNodeSnapshot)? = { timeout in
        DialogJumpBroker.performSafeAXDialogRead(messagingTimeout: timeout)
    }

    /// Optional override for deterministic dialog navigation in tests.
    public var dialogNavigator: (@Sendable (_ dialog: ActiveDialogInfo, _ path: String) -> DialogJumpResult)?

    /// Optional override for deterministic Finder window discovery in tests.
    public var finderWindowProvider: (@Sendable () -> (windows: [FinderWindowSnapshot], permission: FinderAutomationPermissionState))?

    /// Optional test observer for attach panel show/update/hide without requiring a window server.
    public var attachPanelPresenter: (@MainActor @Sendable (DialogAttachPanelState?) -> Void)?

    /// Optional view builder injected by the Modiv app target so the attach panel uses Modiv design tokens.
    public var attachPanelViewBuilder: (@MainActor (
        _ state: DialogAttachPanelState,
        _ onJump: @escaping @Sendable (String) -> Void,
        _ onRememberCurrent: @escaping @Sendable () -> Void,
        _ onClose: @escaping @MainActor () -> Void
    ) -> NSView)?

    public var axDetectionTimeoutSeconds: TimeInterval = 0.45
    public var axNavigationTimeoutSeconds: TimeInterval = 2.4

    public init() {
        let q = DispatchQueue(label: "com.modiv.dialogjump.ax", qos: .userInitiated)
        q.setSpecific(key: Self.axQueueKey, value: true)
        self.axQueue = q
    }

    deinit {
        teardown()
    }

    // MARK: - Safe CF Type Checking Helpers

    public static func safeCastAXElement(_ ref: CFTypeRef?) -> AXUIElement? {
        guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(ref, to: AXUIElement.self)
    }

    public static func safeCastAXValue(_ ref: CFTypeRef?) -> AXValue? {
        guard let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        return unsafeBitCast(ref, to: AXValue.self)
    }

    // MARK: - Settings & Persistence

    public func currentSettings() -> DialogJumpSettings {
        lock.withLock { settings }
    }

    public func updateSettings(_ mutate: (inout DialogJumpSettings) -> Void) {
        let (copy, cb) = lock.withLock { () -> (DialogJumpSettings, (@Sendable (String) -> Void)?) in
            mutate(&settings)
            return (settings, onPersistSettings)
        }
        if let data = try? JSONEncoder().encode(copy), let json = String(data: data, encoding: .utf8) {
            cb?(json)
        }
        reconcileAutoAttach(enabled: copy.autoAttachEnabled)
        onStateChanged?()
    }

    public func importSettingsJSON(_ json: String) {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(DialogJumpSettings.self, from: data) else { return }
        lock.withLock {
            settings = decoded
        }
    }

    public func exportSettingsJSON() -> String {
        guard let data = try? JSONEncoder().encode(currentSettings()),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    public func isAutoAttachScheduled() -> Bool {
        lock.withLock { isAutoAttachRunning }
    }

    public func lastFeedbackSnapshot() -> (message: String, isError: Bool)? {
        lock.withLock { lastJumpFeedback }
    }

    public func lastDialogSnapshot() -> ActiveDialogInfo? {
        lock.withLock { lastDetectedDialog }
    }

    public func cachedFinderWindowsSnapshot() -> [FinderWindowSnapshot] {
        lock.withLock { cachedFinderWindows }
    }

    public func directoryExists(_ path: String) -> Bool {
        let norm = DialogJumpMatcher.normalizePath(path)
        guard !norm.isEmpty else { return false }
        return directoryExistsProvider(norm)
    }

    // MARK: - Hierarchical Subfolder Menu Loading (Off-Main, Cached, Bounded)

    public func cachedSubfolderTree(for rootPath: String) -> DialogSubfolderNode? {
        let norm = DialogJumpMatcher.normalizePath(rootPath)
        guard !norm.isEmpty else { return nil }
        let now = CFAbsoluteTimeGetCurrent()
        return lock.withLock {
            guard let entry = subfolderCache[norm],
                  now - entry.loadedAt <= Self.subfolderCacheTTLSeconds else {
                return nil
            }
            return entry.node
        }
    }

    public func clearSubfolderCache() {
        lock.withLock {
            subfolderCache.removeAll()
        }
    }

    public func loadSubfolderTreeAsync(
        for rootPath: String,
        rootName: String? = nil,
        forceRefresh: Bool = false,
        completion: @escaping @Sendable (DialogSubfolderNode) -> Void
    ) {
        let norm = DialogJumpMatcher.normalizePath(rootPath)
        if !forceRefresh, let cached = cachedSubfolderTree(for: norm) {
            completion(cached)
            return
        }

        let reader = subfolderReader
        let resolver = subfolderCanonicalResolver
        let limits = subfolderLimits

        subfolderQueue.async { [weak self] in
            let tree = DialogSubfolderTreeBuilder.buildTree(
                rootPath: norm,
                rootName: rootName,
                limits: limits,
                canonicalResolver: resolver,
                reader: reader
            )
            if let self {
                self.lock.withLock {
                    self.subfolderCache[norm] = (node: tree, loadedAt: CFAbsoluteTimeGetCurrent())
                }
            }
            completion(tree)
        }
    }

    // MARK: - Permissions

    public func permissionStatus() -> DialogJumpPermissionStatus {
        let ax = accessibilityCheckProvider()
        let finder = finderAutomationCheckProvider()
        lock.withLock {
            if cachedFinderPermission == .denied && finder == .notDetermined {
                // Keep known denial if passive check cannot distinguish.
            } else {
                cachedFinderPermission = finder
            }
        }
        let effectiveFinder = lock.withLock { cachedFinderPermission }
        return DialogJumpPermissionStatus(accessibilityGranted: ax, finderAutomation: effectiveFinder)
    }

    private static func queryPassiveFinderAutomationPermission() -> FinderAutomationPermissionState {
        let finderBundleID = "com.apple.finder"
        guard let finderApp = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier?.caseInsensitiveCompare(finderBundleID) == .orderedSame
        }), !finderApp.isTerminated else {
            return .finderNotRunning
        }
        let target = NSAppleEventDescriptor(bundleIdentifier: finderBundleID)
        let status = AEDeterminePermissionToAutomateTarget(
            target.aeDesc,
            typeWildCard,
            typeWildCard,
            false // NEVER prompt passively
        )
        switch status {
        case noErr:
            return .granted
        case OSStatus(errAEEventNotPermitted):
            return .denied
        case OSStatus(procNotFound):
            return .finderNotRunning
        default:
            return .notDetermined
        }
    }

    // MARK: - Active File Dialog Detection (Off-Main, Bounded Timeout)

    public func detectActiveFileDialog() -> ActiveDialogInfo? {
        if let override = activeDialogProvider {
            let result = override()
            lock.withLock { lastDetectedDialog = result }
            return result
        }

        guard accessibilityCheckProvider() else {
            lock.withLock { lastDetectedDialog = nil }
            return nil
        }

        let timeout = max(0.1, axDetectionTimeoutSeconds)
        let reader = axTreeReader

        let snapshot: (appName: String, bundleID: String, pid: pid_t, tree: DialogAXNodeSnapshot)?
        if DispatchQueue.getSpecific(key: Self.axQueueKey) == true {
            snapshot = reader(Float(timeout))
        } else {
            let sem = DispatchSemaphore(value: 0)
            let box = DialogAXResultBox<(appName: String, bundleID: String, pid: pid_t, tree: DialogAXNodeSnapshot)>()
            axQueue.async {
                box.value = reader(Float(timeout))
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + timeout)
            snapshot = box.value
        }

        guard let snapshot else {
            lock.withLock { lastDetectedDialog = nil }
            return nil
        }

        let detected = DialogJumpMatcher.detectDialog(
            in: snapshot.tree,
            appName: snapshot.appName,
            bundleID: snapshot.bundleID,
            pid: snapshot.pid
        )
        lock.withLock { lastDetectedDialog = detected }
        return detected
    }

    public func detectActiveFileDialogAsync(completion: @escaping @Sendable (ActiveDialogInfo?) -> Void) {
        axQueue.async { [weak self] in
            let info = self?.detectActiveFileDialog()
            completion(info)
        }
    }

    private static func performSafeAXDialogRead(
        messagingTimeout: Float
    ) -> (appName: String, bundleID: String, pid: pid_t, tree: DialogAXNodeSnapshot)? {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = front.processIdentifier
        let appName = front.localizedName ?? "App"
        let bundleID = front.bundleIdentifier ?? ""

        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, messagingTimeout)

        var winObj: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &winObj)
        guard status == .success, let winEl = safeCastAXElement(winObj) else { return nil }
        AXUIElementSetMessagingTimeout(winEl, messagingTimeout)

        let primaryMaxY = primaryScreenMaxY()
        var budget = 180
        let tree = buildAXNodeSnapshot(
            from: winEl,
            messagingTimeout: messagingTimeout,
            primaryScreenMaxY: primaryMaxY,
            depth: 0,
            maxDepth: 6,
            nodeBudget: &budget
        )
        return (appName: appName, bundleID: bundleID, pid: pid, tree: tree)
    }

    private static func primaryScreenMaxY() -> CGFloat {
        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.maxY
                    ?? NSScreen.main?.frame.maxY
                    ?? 900
            }
        }
        return CGDisplayBounds(CGMainDisplayID()).height
    }

    private static func readAXString(_ el: AXUIElement, attr: String) -> String {
        var obj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &obj) == .success,
              let str = obj as? String else { return "" }
        return str
    }

    private static func readAXFrameAppKit(_ el: AXUIElement, primaryScreenMaxY: CGFloat) -> CGRect {
        var posObj: CFTypeRef?
        var sizeObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posObj) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeObj) == .success,
              let posVal = safeCastAXValue(posObj),
              let sizeVal = safeCastAXValue(sizeObj) else {
            return .zero
        }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(posVal, .cgPoint, &pt),
              AXValueGetValue(sizeVal, .cgSize, &sz) else {
            return .zero
        }
        let axRect = CGRect(origin: pt, size: sz)
        return DialogJumpPanelGeometry.convertAXFrameToAppKit(axRect, primaryScreenMaxY: primaryScreenMaxY)
    }

    private static func readAXChildren(_ el: AXUIElement) -> [AXUIElement] {
        var out: [AXUIElement] = []
        // Include AXSheets explicitly so attached sheets are always discovered even when not in AXChildren.
        for attr in ["AXSheets", kAXChildrenAttribute as String] {
            var obj: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, attr as CFString, &obj) == .success,
                  let arr = obj as? [AnyObject] else { continue }
            for item in arr {
                if let childEl = safeCastAXElement(item),
                   !out.contains(where: { CFEqual($0, childEl) })
                {
                    out.append(childEl)
                }
            }
        }
        return out
    }

    private static func buildAXNodeSnapshot(
        from el: AXUIElement,
        messagingTimeout: Float,
        primaryScreenMaxY: CGFloat,
        depth: Int,
        maxDepth: Int,
        nodeBudget: inout Int
    ) -> DialogAXNodeSnapshot {
        AXUIElementSetMessagingTimeout(el, messagingTimeout)
        nodeBudget -= 1

        let role = readAXString(el, attr: kAXRoleAttribute as String)
        let subrole = readAXString(el, attr: kAXSubroleAttribute as String)
        let title = readAXString(el, attr: kAXTitleAttribute as String)
        let identifier = readAXString(el, attr: kAXIdentifierAttribute as String)

        let frame: CGRect
        if depth <= 2 || role == "AXSheet" || role == "AXWindow" || role == "AXTextField" || role == "AXComboBox" {
            frame = readAXFrameAppKit(el, primaryScreenMaxY: primaryScreenMaxY)
        } else {
            frame = .zero
        }

        var childrenSnapshots: [DialogAXNodeSnapshot] = []
        if depth < maxDepth && nodeBudget > 0 {
            let childEls = readAXChildren(el)
            for child in childEls {
                guard nodeBudget > 0 else { break }
                childrenSnapshots.append(
                    buildAXNodeSnapshot(
                        from: child,
                        messagingTimeout: messagingTimeout,
                        primaryScreenMaxY: primaryScreenMaxY,
                        depth: depth + 1,
                        maxDepth: maxDepth,
                        nodeBudget: &nodeBudget
                    )
                )
            }
        }

        return DialogAXNodeSnapshot(
            role: role,
            subrole: subrole,
            title: title,
            identifier: identifier,
            frame: frame,
            value: nil,
            isEditable: false,
            children: childrenSnapshots
        )
    }

    // MARK: - Open Finder Windows Discovery

    public func discoverOpenFinderWindows() -> [FinderWindowSnapshot] {
        if let provider = finderWindowProvider {
            let result = provider()
            lock.withLock {
                cachedFinderWindows = result.windows
                cachedFinderPermission = result.permission
                lastFinderRefreshTime = CFAbsoluteTimeGetCurrent()
            }
            return result.windows
        }

        let passivePerm = finderAutomationCheckProvider()
        if passivePerm == .finderNotRunning || passivePerm == .denied {
            lock.withLock {
                cachedFinderWindows = []
                cachedFinderPermission = passivePerm
                lastFinderRefreshTime = CFAbsoluteTimeGetCurrent()
            }
            return []
        }

        let source = """
        tell application "Finder"
            set outList to {}
            repeat with w in Finder windows
                try
                    set p to POSIX path of (target of w as alias)
                    set end of outList to p
                end try
            end repeat
            set AppleScript's text item delimiters to linefeed
            return outList as text
        end tell
        """
        guard let script = NSAppleScript(source: source) else { return [] }
        var err: NSDictionary?
        let res = script.executeAndReturnError(&err)
        if let err {
            let errNum = (err[NSAppleScript.errorNumber] as? Int) ?? 0
            let perm: FinderAutomationPermissionState = (errNum == -1743) ? .denied : .notDetermined
            lock.withLock {
                cachedFinderPermission = perm
                cachedFinderWindows = []
                lastFinderRefreshTime = CFAbsoluteTimeGetCurrent()
            }
            return []
        }

        lock.withLock {
            cachedFinderPermission = .granted
            lastFinderRefreshTime = CFAbsoluteTimeGetCurrent()
        }

        guard let str = res.stringValue, !str.isEmpty else {
            lock.withLock { cachedFinderWindows = [] }
            return []
        }
        var seen = Set<String>()
        let windows = str.components(separatedBy: .newlines).compactMap { raw -> FinderWindowSnapshot? in
            let norm = DialogJumpMatcher.normalizePath(raw)
            guard !norm.isEmpty, !seen.contains(norm) else { return nil }
            seen.insert(norm)
            let title = URL(fileURLWithPath: norm).lastPathComponent
            return FinderWindowSnapshot(title: title.isEmpty ? norm : title, path: norm)
        }
        lock.withLock { cachedFinderWindows = windows }
        return windows
    }

    public func discoverOpenFinderWindowsAsync(completion: @escaping @Sendable ([FinderWindowSnapshot], DialogJumpPermissionStatus) -> Void) {
        finderQueue.async { [weak self] in
            guard let self else { return }
            let wins = self.discoverOpenFinderWindows()
            let perms = self.permissionStatus()
            completion(wins, perms)
        }
    }

    // MARK: - Folder Jumping (Active Dialog First, Never Silent Fallback to Finder)

    /// Legacy Bool wrapper. Targets an active file dialog if one is open; if dialog navigation fails,
    /// returns `false` and does NOT silently open Finder. If no file dialog is open, returns `false`
    /// unless `openInFinder` is explicitly invoked.
    @discardableResult
    public func jumpToFolder(path: String) -> Bool {
        jumpToActiveDialog(path: path).succeeded
    }

    /// Navigates the currently active Open/Save file dialog to `path` via Accessibility (`Cmd+Shift+G`
    /// Go-To-Folder sheet + direct AX value write). Never uses the clipboard, never overwrites Save
    /// panel filenames, never presses Save/Open, and never silently falls back to Finder on failure.
    @discardableResult
    public func jumpToActiveDialog(
        path: String,
        targetDialog: ActiveDialogInfo? = nil
    ) -> DialogJumpResult {
        let norm = DialogJumpMatcher.normalizePath(path)
        guard !norm.isEmpty, directoryExistsProvider(norm) else {
            return recordJumpFeedback(.failed(.folderMissing, path: norm))
        }

        let dialog = targetDialog ?? detectActiveFileDialog()
        guard let dialog else {
            return recordJumpFeedback(.failed(.noActiveDialog, path: norm))
        }

        guard accessibilityCheckProvider() else {
            return recordJumpFeedback(.failed(.missingAccessibility, path: norm, appBundleID: dialog.bundleID))
        }

        let result: DialogJumpResult
        if let customNavigator = dialogNavigator {
            result = customNavigator(dialog, norm)
        } else {
            result = performOffMainDialogNavigation(dialog: dialog, normalizedPath: norm)
        }

        if result.succeeded {
            updateSettings { st in
                st.recentPaths = DialogJumpMatcher.mergeRecentPaths(existing: st.recentPaths, adding: norm)
                DialogJumpMatcher.rememberAppDefault(bundleID: dialog.bundleID, path: norm, in: &st)
            }
        }
        return recordJumpFeedback(result)
    }

    /// Explicitly opens a folder in Finder (used only when the user intentionally asks to open in Finder,
    /// never as a silent fallback for a failed dialog jump).
    @discardableResult
    public func openFolderInFinder(path: String) -> DialogJumpResult {
        let norm = DialogJumpMatcher.normalizePath(path)
        guard !norm.isEmpty, directoryExistsProvider(norm) else {
            return recordJumpFeedback(.failed(.folderMissing, path: norm))
        }
        let ok = finderOpener(norm)
        guard ok else {
            return recordJumpFeedback(.failed(.finderOpenFailed, path: norm))
        }
        updateSettings { st in
            st.recentPaths = DialogJumpMatcher.mergeRecentPaths(existing: st.recentPaths, adding: norm)
        }
        let res = DialogJumpResult(succeeded: true, mode: .openedInFinder, targetPath: norm)
        return recordJumpFeedback(res)
    }

    private func recordJumpFeedback(_ result: DialogJumpResult) -> DialogJumpResult {
        let msg = feedbackMessage(for: result)
        let cb = lock.withLock { () -> (@Sendable () -> Void)? in
            lastJumpFeedback = (msg, !result.succeeded)
            return onStateChanged
        }
        cb?()
        return result
    }

    private func localized(_ key: String, fallback: String) -> String {
        if let fn = localizeString {
            let val = fn(key)
            if !val.isEmpty && val != key { return val }
        }
        return fallback
    }

    public func feedbackMessage(for result: DialogJumpResult) -> String {
        if result.succeeded {
            switch result.mode {
            case .jumpedDialog:
                return localized("dialogjump.feedback.jumped_dialog", fallback: "Moved file dialog folder")
            case .openedInFinder:
                return localized("dialogjump.feedback.opened_finder", fallback: "Opened folder in Finder")
            case .failed:
                break
            }
        }
        switch result.failureReason ?? .axWriteFailed {
        case .folderMissing:
            return localized("dialogjump.error.folder_missing", fallback: "Folder does not exist")
        case .missingAccessibility:
            return localized("dialogjump.error.missing_ax", fallback: "Accessibility permission required")
        case .noActiveDialog:
            return localized("dialogjump.error.no_dialog", fallback: "No active Open/Save dialog found")
        case .goToSheetNotFound:
            return localized("dialogjump.error.goto_not_found", fallback: "Could not open Go to Folder sheet")
        case .axWriteFailed:
            return localized("dialogjump.error.ax_write_failed", fallback: "Could not set folder path via Accessibility")
        case .axTimeout:
            return localized("dialogjump.error.ax_timeout", fallback: "Accessibility request timed out")
        case .confirmFailed:
            return localized("dialogjump.error.confirm_failed", fallback: "Could not confirm Go to Folder navigation")
        case .finderOpenFailed:
            return localized("dialogjump.error.finder_open_failed", fallback: "Could not open folder in Finder")
        }
    }

    // MARK: - Real AX Cmd+Shift+G Navigation (Zero Clipboard, Filename-Safe, No Blind Return)

    private func performOffMainDialogNavigation(
        dialog: ActiveDialogInfo,
        normalizedPath: String
    ) -> DialogJumpResult {
        let timeout = max(0.8, axNavigationTimeoutSeconds)
        if DispatchQueue.getSpecific(key: Self.axQueueKey) == true {
            return Self.navigateDialogViaGoToFolder(
                dialog: dialog,
                normalizedPath: normalizedPath,
                messagingTimeout: 0.35
            )
        }
        let sem = DispatchSemaphore(value: 0)
        let box = DialogAXResultBox<DialogJumpResult>()
        axQueue.async {
            box.value = Self.navigateDialogViaGoToFolder(
                dialog: dialog,
                normalizedPath: normalizedPath,
                messagingTimeout: 0.35
            )
            sem.signal()
        }
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            return .failed(.axTimeout, path: normalizedPath, appBundleID: dialog.bundleID)
        }
        return box.value ?? .failed(.axTimeout, path: normalizedPath, appBundleID: dialog.bundleID)
    }

    private static func navigateDialogViaGoToFolder(
        dialog: ActiveDialogInfo,
        normalizedPath: String,
        messagingTimeout: Float
    ) -> DialogJumpResult {
        guard dialog.pid > 0 else {
            return .failed(.noActiveDialog, path: normalizedPath, appBundleID: dialog.bundleID)
        }

        let appEl = AXUIElementCreateApplication(dialog.pid)
        AXUIElementSetMessagingTimeout(appEl, messagingTimeout)

        guard let dialogRootEl = locateLiveDialogElement(appEl: appEl, messagingTimeout: messagingTimeout) else {
            return .failed(.noActiveDialog, path: normalizedPath, appBundleID: dialog.bundleID)
        }

        // 1. Snapshot existing Save As filename field(s) so we never mistake them for the Go-To input
        //    and can report preserved filename without altering it.
        let hostWindow = focusedWindow(of: appEl)
        let primaryMaxY = primaryScreenMaxY()
        let existingSaveFields = collectSaveNameFields(in: dialogRootEl, messagingTimeout: messagingTimeout)
        let excludedFrames = existingSaveFields.map { readAXFrameAppKit($0, primaryScreenMaxY: primaryMaxY) }
        let preservedFilename: String? = existingSaveFields.first.flatMap {
            let v = readAXString($0, attr: kAXValueAttribute as String)
            return v.isEmpty ? nil : v
        }

        // 2. Send Cmd+Shift+G directly to the dialog's process (no clipboard involved).
        guard postKeyCombo(pid: dialog.pid, keyCode: CGKeyCode(kVK_ANSI_G), flags: [.maskCommand, .maskShift]) else {
            return .failed(.goToSheetNotFound, path: normalizedPath, appBundleID: dialog.bundleID)
        }

        // 3. Poll for the newly appeared Go-To-Folder sheet/popover and its path input field.
        var goToField: AXUIElement?
        var goToContainer: AXUIElement?
        let deadline = CFAbsoluteTimeGetCurrent() + 0.85
        while CFAbsoluteTimeGetCurrent() < deadline {
            if let found = findLiveGoToField(
                appEl: appEl,
                dialogRootEl: dialogRootEl,
                hostWindow: hostWindow,
                excludedFrames: excludedFrames,
                primaryScreenMaxY: primaryMaxY,
                messagingTimeout: messagingTimeout
            ) {
                goToContainer = found.container
                goToField = found.field
                break
            }
            Thread.sleep(forTimeInterval: 0.04)
        }

        guard let field = goToField, let container = goToContainer else {
            // Never send Return if Go-To sheet did not appear (protects Save/Open buttons).
            return .failed(.goToSheetNotFound, path: normalizedPath, appBundleID: dialog.bundleID)
        }

        // 4. Write the normalized path directly into the Go-To field via AX (zero clipboard usage).
        AXUIElementSetMessagingTimeout(field, messagingTimeout)
        let writeErr = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, normalizedPath as CFTypeRef)
        guard writeErr == .success else {
            return .failed(.axWriteFailed, path: normalizedPath, appBundleID: dialog.bundleID)
        }

        // 5. Confirm ONLY the Go-To-Folder input (never the parent Save/Open dialog!).
        let confirmErr = AXUIElementPerformAction(field, kAXConfirmAction as CFString)
        if confirmErr == .success {
            Thread.sleep(forTimeInterval: 0.12)
        }

        // If the Go-To container is still open and the Go-To field is still focused, send one Return to confirm Go-To.
        if isElementStillAlive(container, messagingTimeout: messagingTimeout) {
            var focusedObj: CFTypeRef?
            let gotFocus = AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focusedObj) == .success
            let focusedEl = safeCastAXElement(focusedObj)
            let isStillInGoTo: Bool = {
                guard gotFocus, let focusedEl else { return false }
                if CFEqual(focusedEl, field) { return true }
                var parentObj: CFTypeRef?
                if AXUIElementCopyAttributeValue(focusedEl, kAXParentAttribute as CFString, &parentObj) == .success,
                   let parentEl = safeCastAXElement(parentObj)
                {
                    return CFEqual(parentEl, field)
                }
                return false
            }()
            if isStillInGoTo {
                _ = postKeyCombo(pid: dialog.pid, keyCode: CGKeyCode(kVK_Return), flags: [])
            }
        }

        // 6. Verify the Go-To sheet closed within 450ms.
        let closeDeadline = CFAbsoluteTimeGetCurrent() + 0.45
        while CFAbsoluteTimeGetCurrent() < closeDeadline {
            if !isElementStillAlive(container, messagingTimeout: messagingTimeout) {
                return DialogJumpResult(
                    succeeded: true,
                    mode: .jumpedDialog,
                    targetPath: normalizedPath,
                    appBundleID: dialog.bundleID,
                    preservedFilename: preservedFilename
                )
            }
            Thread.sleep(forTimeInterval: 0.04)
        }

        // Even if the element reference stayed cached by AppKit, check if a Go-To sheet is no longer present.
        if findLiveGoToField(
            appEl: appEl,
            dialogRootEl: dialogRootEl,
            hostWindow: hostWindow,
            excludedFrames: excludedFrames,
            primaryScreenMaxY: primaryMaxY,
            messagingTimeout: messagingTimeout
        ) == nil {
            return DialogJumpResult(
                succeeded: true,
                mode: .jumpedDialog,
                targetPath: normalizedPath,
                appBundleID: dialog.bundleID,
                preservedFilename: preservedFilename
            )
        }

        return .failed(.confirmFailed, path: normalizedPath, appBundleID: dialog.bundleID)
    }

    private static func locateLiveDialogElement(appEl: AXUIElement, messagingTimeout: Float) -> AXUIElement? {
        var winObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &winObj) == .success,
              let winEl = safeCastAXElement(winObj) else { return nil }
        AXUIElementSetMessagingTimeout(winEl, messagingTimeout)

        // If a sheet is attached to the focused window, prefer that sheet.
        var sheetsObj: CFTypeRef?
        if AXUIElementCopyAttributeValue(winEl, "AXSheets" as CFString, &sheetsObj) == .success,
           let arr = sheetsObj as? [AnyObject]
        {
            for item in arr {
                if let sheet = safeCastAXElement(item) {
                    AXUIElementSetMessagingTimeout(sheet, messagingTimeout)
                    return sheet
                }
            }
        }
        return winEl
    }

    private static func collectSaveNameFields(in root: AXUIElement, messagingTimeout: Float) -> [AXUIElement] {
        var out: [AXUIElement] = []
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var visited = 0
        while !queue.isEmpty && visited < 120 {
            let (cur, depth) = queue.removeFirst()
            visited += 1
            AXUIElementSetMessagingTimeout(cur, messagingTimeout)
            let role = readAXString(cur, attr: kAXRoleAttribute as String)
            let subrole = readAXString(cur, attr: kAXSubroleAttribute as String)
            let ident = readAXString(cur, attr: kAXIdentifierAttribute as String).lowercased()
            if role == "AXTextField" && subrole != "AXSearchField" {
                if ident.contains("saveas") || ident.contains("filename") || depth <= 4 {
                    out.append(cur)
                }
            }
            if depth < 5 {
                for child in readAXChildren(cur) {
                    queue.append((child, depth + 1))
                }
            }
        }
        return out
    }

    private static func focusedWindow(of appEl: AXUIElement) -> AXUIElement? {
        var obj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &obj) == .success else { return nil }
        return safeCastAXElement(obj)
    }

    /// Only a window that appeared after Cmd+Shift+G can host the Go-To field. An unknown host is rejected.
    static func isNewGoToWindow(_ window: AXUIElement, dialogRoot: AXUIElement, hostWindow: AXUIElement?) -> Bool {
        guard let hostWindow else { return false }
        return !CFEqual(window, dialogRoot) && !CFEqual(window, hostWindow)
    }

    private static func findLiveGoToField(
        appEl: AXUIElement,
        dialogRootEl: AXUIElement,
        hostWindow: AXUIElement?,
        excludedFrames: [CGRect],
        primaryScreenMaxY: CGFloat,
        messagingTimeout: Float
    ) -> (container: AXUIElement, field: AXUIElement)? {
        // Candidate containers: sheets/popovers under dialogRootEl, plus any newly focused window/sheet on appEl.
        var containers: [AXUIElement] = []

        var sheetsObj: CFTypeRef?
        if AXUIElementCopyAttributeValue(dialogRootEl, "AXSheets" as CFString, &sheetsObj) == .success,
           let arr = sheetsObj as? [AnyObject]
        {
            for item in arr {
                if let el = safeCastAXElement(item) { containers.append(el) }
            }
        }
        for child in readAXChildren(dialogRootEl) {
            let r = readAXString(child, attr: kAXRoleAttribute as String)
            if r == "AXSheet" || r == "AXPopover" || r == "AXWindow" {
                containers.append(child)
            }
        }
        // A sheet's host window stays the focused window, so it must be excluded: its own text fields
        // (address bars, forms) would otherwise be overwritten with the folder path.
        if let focusedWin = focusedWindow(of: appEl), isNewGoToWindow(focusedWin, dialogRoot: dialogRootEl, hostWindow: hostWindow) {
            containers.append(focusedWin)
        }

        for container in containers {
            var queue: [(AXUIElement, Int)] = [(container, 0)]
            var visited = 0
            while !queue.isEmpty && visited < 80 {
                let (cur, depth) = queue.removeFirst()
                visited += 1
                AXUIElementSetMessagingTimeout(cur, messagingTimeout)
                let role = readAXString(cur, attr: kAXRoleAttribute as String)
                let subrole = readAXString(cur, attr: kAXSubroleAttribute as String)
                let ident = readAXString(cur, attr: kAXIdentifierAttribute as String).lowercased()

                if role == "AXComboBox" || (role == "AXTextField" && subrole != "AXSearchField") {
                    let frame = readAXFrameAppKit(cur, primaryScreenMaxY: primaryScreenMaxY)
                    let isExcluded = ident.contains("saveas")
                        || ident.contains("filename")
                        || excludedFrames.contains { !$0.isEmpty && $0.equalTo(frame) }
                    if !isExcluded {
                        return (container, cur)
                    }
                }
                if depth < 5 {
                    for child in readAXChildren(cur) {
                        queue.append((child, depth + 1))
                    }
                }
            }
        }
        return nil
    }

    private static func isElementStillAlive(_ el: AXUIElement, messagingTimeout: Float) -> Bool {
        AXUIElementSetMessagingTimeout(el, messagingTimeout)
        var roleObj: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleObj) == .success
    }

    private static func postKeyCombo(pid: pid_t, keyCode: CGKeyCode, flags: CGEventFlags) -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return false
        }
        down.flags = flags
        up.flags = flags
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }

    // MARK: - Lifecycle (Runs Headless from activate(), No UI Required)

    public func start() {
        reconcileAutoAttach(enabled: currentSettings().autoAttachEnabled)
    }

    public func stop() {
        lock.withLock { isAutoAttachRunning = false }
        DemandDrivenScheduler.shared.unregister(owner: Self.ownerID)
        if Thread.isMainThread {
            MainActor.assumeIsolated { self.closeAttachPanelOnMain() }
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.closeAttachPanelOnMain()
            }
        }
    }

    public func teardown() {
        stop()
        lock.withLock {
            lastDetectedDialog = nil
            lastJumpFeedback = nil
            dismissedDialogSignature = nil
            cachedFinderWindows = []
            lastFinderRefreshTime = 0
            subfolderCache.removeAll()
        }
    }

    public func estimatedMemoryBytes() -> UInt64 {
        UInt64(18 * 1024)
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "dialogjump.status":
            let st = currentSettings()
            let perms = permissionStatus()
            return [
                "ok": true,
                "auto_attach": st.autoAttachEnabled,
                "favorites_count": st.favorites.count,
                "remember_app_defaults": st.rememberAppDefaultFolders,
                "app_defaults_count": st.appDefaultFolders.count,
                "subfolder_menus": st.subfolderMenusEnabled,
                "accessibility_granted": perms.accessibilityGranted,
                "finder_automation": perms.finderAutomation.rawValue
            ]
        default:
            return ["ok": false, "error": "unknown_dialogjump_command", "command": command]
        }
    }

    // MARK: - Auto-Attach Polling & Non-Activating Floating Panel

    private func reconcileAutoAttach(enabled: Bool) {
        if enabled {
            lock.withLock { isAutoAttachRunning = true }
            DemandDrivenScheduler.shared.register(owner: Self.ownerID, tier: .menuBar, interval: 0.75) { [weak self] in
                self?.pollAutoAttachTick()
            }
        } else {
            lock.withLock { isAutoAttachRunning = false }
            DemandDrivenScheduler.shared.unregister(owner: Self.ownerID)
            if Thread.isMainThread {
                MainActor.assumeIsolated { self.closeAttachPanelOnMain() }
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.closeAttachPanelOnMain()
                }
            }
        }
    }

    /// Executes one auto-attach detection cycle off the main thread and updates or hides the attach panel.
    public func pollAutoAttachTick() {
        guard currentSettings().autoAttachEnabled else {
            DispatchQueue.main.async { [weak self] in self?.closeAttachPanelOnMain() }
            return
        }

        axQueue.async { [weak self] in
            guard let self else { return }
            let dialog = self.detectActiveFileDialog()
            guard let dialog else {
                self.lock.withLock { self.dismissedDialogSignature = nil }
                DispatchQueue.main.async { [weak self] in
                    self?.closeAttachPanelOnMain()
                }
                return
            }

            let sig = Self.dialogSignature(dialog)
            let isDismissed = self.lock.withLock { self.dismissedDialogSignature == sig }
            if isDismissed {
                return
            }

            // Periodically refresh Finder windows on utility queue without blocking AX.
            let now = CFAbsoluteTimeGetCurrent()
            let shouldRefreshFinder = self.lock.withLock { now - self.lastFinderRefreshTime > 4.0 }
            if shouldRefreshFinder {
                self.finderQueue.async { [weak self] in
                    _ = self?.discoverOpenFinderWindows()
                }
            }

            let state = self.buildAttachPanelState(for: dialog)
            DispatchQueue.main.async { [weak self] in
                self?.presentAttachPanelOnMain(state: state)
            }
        }
    }

    private static func dialogSignature(_ dialog: ActiveDialogInfo) -> String {
        "\(dialog.pid):\(dialog.bundleID):\(dialog.role):\(dialog.isSavePanel)"
    }

    public func buildAttachPanelState(for dialog: ActiveDialogInfo) -> DialogAttachPanelState {
        let st = currentSettings()
        let perms = permissionStatus()
        let (finderWins, feedback) = lock.withLock { (cachedFinderWindows, lastJumpFeedback) }
        let existsCheck = directoryExistsProvider
        let loc: (String) -> String = { [weak self] key in
            self?.localized(key, fallback: key) ?? key
        }

        let favItems = st.favorites.map { fav in
            DialogAttachFavoriteItem(
                id: fav.id,
                displayName: DialogJumpMatcher.localizedDisplayName(for: fav, localize: loc),
                path: fav.path,
                hotkeyIndex: fav.hotkeyIndex,
                iconSymbol: fav.iconSymbol,
                exists: existsCheck(DialogJumpMatcher.normalizePath(fav.path))
            )
        }

        let appDefaultItem: DialogAttachPathItem? = DialogJumpMatcher.defaultFolder(for: dialog.bundleID, in: st).map { path in
            let title = URL(fileURLWithPath: path).lastPathComponent
            return DialogAttachPathItem(
                title: title.isEmpty ? path : title,
                path: path,
                exists: existsCheck(path)
            )
        }

        let finderItems = finderWins.prefix(4).map { win in
            DialogAttachPathItem(
                title: win.title,
                path: win.path,
                exists: existsCheck(win.path)
            )
        }

        let recentItems = st.recentPaths.prefix(4).map { path in
            let title = URL(fileURLWithPath: path).lastPathComponent
            return DialogAttachPathItem(
                title: title.isEmpty ? path : title,
                path: path,
                exists: existsCheck(path)
            )
        }

        return DialogAttachPanelState(
            dialog: dialog,
            appDefaultFolder: appDefaultItem,
            favorites: favItems,
            finderWindows: finderItems,
            recentFolders: recentItems,
            permissions: perms,
            lastFeedback: feedback?.message,
            lastFeedbackIsError: feedback?.isError ?? false,
            subfolderMenusEnabled: st.subfolderMenusEnabled
        )
    }

    @MainActor
    private func presentAttachPanelOnMain(state: DialogAttachPanelState) {
        // A detection or jump that finishes after stop() or after the user closed the panel must not bring it back.
        let signature = Self.dialogSignature(state.dialog)
        let mayPresent = lock.withLock { isAutoAttachRunning && dismissedDialogSignature != signature }
        guard mayPresent else { return }

        if let presenter = attachPanelPresenter {
            presenter(state)
            return
        }

        // Rebuilding on every poll would drop clicks in progress and reset scrolling.
        if state == presentedAttachState, attachPanel?.isVisible == true { return }

        let panelSize = CGSize(width: 248, height: 340)
        let screenFrames = NSScreen.screens.map(\.visibleFrame)
        let frame = DialogJumpPanelGeometry.attachPanelFrame(
            dialogFrameAppKit: state.dialog.frame,
            panelSize: panelSize,
            screenVisibleFrames: screenFrames
        )

        let onJump: @Sendable (String) -> Void = { [weak self] path in
            guard let self else { return }
            self.axQueue.async {
                _ = self.jumpToActiveDialog(path: path, targetDialog: state.dialog)
                let refreshed = self.buildAttachPanelState(for: state.dialog)
                DispatchQueue.main.async {
                    self.presentAttachPanelOnMain(state: refreshed)
                }
            }
        }

        let onRemember: @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            if let firstRecent = self.currentSettings().recentPaths.first {
                self.updateSettings { st in
                    DialogJumpMatcher.rememberAppDefault(bundleID: state.dialog.bundleID, path: firstRecent, in: &st)
                }
            }
        }

        let onClose: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            self.lock.withLock {
                self.dismissedDialogSignature = Self.dialogSignature(state.dialog)
            }
            self.closeAttachPanelOnMain()
        }

        let contentView: NSView
        if let builder = attachPanelViewBuilder {
            contentView = builder(state, onJump, onRemember, onClose)
        } else {
            contentView = buildFallbackAttachPanelView(state: state, size: frame.size, onJump: onJump, onClose: onClose)
        }

        presentedAttachState = state
        if let existing = attachPanel {
            existing.setFrame(frame, display: true)
            existing.contentView = contentView
            if !existing.isVisible {
                existing.orderFrontRegardless()
            }
            return
        }

        let panel = NonActivatingAttachPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        panel.contentView = contentView
        panel.orderFrontRegardless()
        attachPanel = panel
    }

    @MainActor
    private func buildFallbackAttachPanelView(
        state: DialogAttachPanelState,
        size: CGSize,
        onJump: @escaping @Sendable (String) -> Void,
        onClose: @escaping @MainActor () -> Void
    ) -> NSView {
        let container = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        container.material = .popover
        container.state = .active
        container.wantsLayer = true
        container.layer?.cornerRadius = 12
        container.layer?.masksToBounds = true

        let stack = NSStackView(frame: container.bounds.insetBy(dx: 10, dy: 10))
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5

        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.spacing = 6
        let badgeKey = state.dialog.isSavePanel ? "dialogjump.attach.save_badge" : "dialogjump.attach.open_badge"
        let badgeFallback = state.dialog.isSavePanel ? "Save" : "Open"
        let header = NSTextField(labelWithString: "\(state.dialog.appName) · \(localized(badgeKey, fallback: badgeFallback))")
        header.font = .boldSystemFont(ofSize: 12)
        headerRow.addArrangedSubview(header)
        let closeBtn = DialogAttachCallbackButton(title: localized("dialogjump.attach.close", fallback: "Close")) {
            Task { @MainActor in onClose() }
        }
        closeBtn.bezelStyle = .recessed
        headerRow.addArrangedSubview(closeBtn)
        stack.addArrangedSubview(headerRow)

        if !state.permissions.accessibilityGranted {
            let warn = NSTextField(labelWithString: localized("dialogjump.perm.ax_missing", fallback: "Accessibility required"))
            warn.font = .systemFont(ofSize: 10)
            warn.textColor = .systemOrange
            stack.addArrangedSubview(warn)
        }

        if let appDef = state.appDefaultFolder {
            let label = localized("dialogjump.attach.app_default", fallback: "App Default")
            let btn = DialogAttachCallbackButton(title: "\(label): \(appDef.title)") {
                onJump(appDef.path)
            }
            btn.isEnabled = appDef.exists
            btn.bezelStyle = .recessed
            stack.addArrangedSubview(btn)
        }

        for fav in state.favorites.prefix(5) {
            let missingSuffix = fav.exists ? "" : " (\(localized("dialogjump.favorites.missing_badge", fallback: "Missing")))"
            let btn = DialogAttachCallbackButton(title: "⌘\(fav.hotkeyIndex) \(fav.displayName)\(missingSuffix)") {
                onJump(fav.path)
            }
            btn.isEnabled = fav.exists
            btn.bezelStyle = .recessed
            stack.addArrangedSubview(btn)
        }

        if !state.finderWindows.isEmpty {
            let finderLabel = NSTextField(labelWithString: localized("dialogjump.attach.finder", fallback: "Open Finder"))
            finderLabel.font = .systemFont(ofSize: 10, weight: .semibold)
            finderLabel.textColor = .secondaryLabelColor
            stack.addArrangedSubview(finderLabel)
            for win in state.finderWindows.prefix(3) {
                let btn = DialogAttachCallbackButton(title: win.title) {
                    onJump(win.path)
                }
                btn.isEnabled = win.exists
                btn.bezelStyle = .recessed
                stack.addArrangedSubview(btn)
            }
        }

        if !state.recentFolders.isEmpty {
            let recentLabel = NSTextField(labelWithString: localized("dialogjump.attach.recent", fallback: "Recent"))
            recentLabel.font = .systemFont(ofSize: 10, weight: .semibold)
            recentLabel.textColor = .secondaryLabelColor
            stack.addArrangedSubview(recentLabel)
            for item in state.recentFolders.prefix(3) {
                let btn = DialogAttachCallbackButton(title: item.title) {
                    onJump(item.path)
                }
                btn.isEnabled = item.exists
                btn.bezelStyle = .recessed
                stack.addArrangedSubview(btn)
            }
        }

        if let feedback = state.lastFeedback, !feedback.isEmpty {
            let fb = NSTextField(labelWithString: feedback)
            fb.font = .systemFont(ofSize: 10)
            fb.textColor = state.lastFeedbackIsError ? .systemRed : .secondaryLabelColor
            stack.addArrangedSubview(fb)
        }

        container.addSubview(stack)
        return container
    }

    @MainActor
    private func closeAttachPanelOnMain() {
        if let presenter = attachPanelPresenter {
            presenter(nil)
        }
        attachPanel?.orderOut(nil)
        attachPanel?.contentView = nil
        attachPanel?.close()
        attachPanel = nil
        presentedAttachState = nil
    }
}

private final class DialogAttachCallbackButton: NSButton {
    private let handler: () -> Void

    init(title: String, action: @escaping () -> Void) {
        self.handler = action
        super.init(frame: .zero)
        self.title = title
        self.target = self
        self.action = #selector(didTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func didTap() { handler() }
}
