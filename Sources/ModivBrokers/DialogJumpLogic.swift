import CoreGraphics
import Foundation

// MARK: - DialogJump Models (#26 Default Folder X Replacement)

public struct FavoriteFolder: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    public var path: String
    public var hotkeyIndex: Int
    public var iconSymbol: String
    /// Non-nil for built-in default folders so their display name follows the active language.
    /// Cleared to `nil` whenever the user renames the favorite so custom names are preserved.
    public var defaultKey: String?

    public init(
        id: UUID = UUID(),
        name: String,
        path: String,
        hotkeyIndex: Int,
        iconSymbol: String = "folder.fill",
        defaultKey: String? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.hotkeyIndex = hotkeyIndex
        self.iconSymbol = iconSymbol
        self.defaultKey = defaultKey
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, path, hotkeyIndex, iconSymbol, defaultKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decode(String.self, forKey: .name)
        self.path = try c.decode(String.self, forKey: .path)
        self.hotkeyIndex = try c.decodeIfPresent(Int.self, forKey: .hotkeyIndex) ?? 1
        self.iconSymbol = try c.decodeIfPresent(String.self, forKey: .iconSymbol) ?? "folder.fill"
        self.defaultKey = try c.decodeIfPresent(String.self, forKey: .defaultKey)
    }
}

public struct FinderWindowSnapshot: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let path: String

    public init(title: String, path: String) {
        self.id = path
        self.title = title
        self.path = path
    }
}

public struct ActiveDialogInfo: Sendable, Equatable {
    public let appName: String
    public let bundleID: String
    public let role: String
    public let frame: CGRect
    public let isSavePanel: Bool
    public let pid: pid_t
    public let title: String
    public let isSheet: Bool

    public init(
        appName: String,
        bundleID: String,
        role: String,
        frame: CGRect,
        isSavePanel: Bool,
        pid: pid_t = 0,
        title: String = "",
        isSheet: Bool = false
    ) {
        self.appName = appName
        self.bundleID = bundleID
        self.role = role
        self.frame = frame
        self.isSavePanel = isSavePanel
        self.pid = pid
        self.title = title
        self.isSheet = isSheet
    }
}

public struct DialogJumpSettings: Codable, Sendable, Equatable {
    public var autoAttachEnabled: Bool
    public var favorites: [FavoriteFolder]
    public var recentPaths: [String]
    public var rememberAppDefaultFolders: Bool
    public var appDefaultFolders: [String: String]
    public var subfolderMenusEnabled: Bool

    public init(
        autoAttachEnabled: Bool = false,
        favorites: [FavoriteFolder] = DialogJumpMatcher.defaultFavorites(),
        recentPaths: [String] = [],
        rememberAppDefaultFolders: Bool = true,
        appDefaultFolders: [String: String] = [:],
        subfolderMenusEnabled: Bool = false
    ) {
        self.autoAttachEnabled = autoAttachEnabled
        self.favorites = favorites
        self.recentPaths = recentPaths
        self.rememberAppDefaultFolders = rememberAppDefaultFolders
        self.appDefaultFolders = appDefaultFolders
        self.subfolderMenusEnabled = subfolderMenusEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case autoAttachEnabled
        case favorites
        case recentPaths
        case rememberAppDefaultFolders
        case appDefaultFolders
        case subfolderMenusEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.autoAttachEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoAttachEnabled) ?? false
        self.favorites = try c.decodeIfPresent([FavoriteFolder].self, forKey: .favorites) ?? DialogJumpMatcher.defaultFavorites()
        self.recentPaths = try c.decodeIfPresent([String].self, forKey: .recentPaths) ?? []
        self.rememberAppDefaultFolders = try c.decodeIfPresent(Bool.self, forKey: .rememberAppDefaultFolders) ?? true
        self.appDefaultFolders = try c.decodeIfPresent([String: String].self, forKey: .appDefaultFolders) ?? [:]
        self.subfolderMenusEnabled = try c.decodeIfPresent(Bool.self, forKey: .subfolderMenusEnabled) ?? false
    }
}

// MARK: - Permissions & Jump Results

public enum FinderAutomationPermissionState: String, Sendable, Equatable {
    case granted
    case denied
    case notDetermined
    case finderNotRunning
}

public struct DialogJumpPermissionStatus: Sendable, Equatable {
    public let accessibilityGranted: Bool
    public let finderAutomation: FinderAutomationPermissionState

    public init(accessibilityGranted: Bool, finderAutomation: FinderAutomationPermissionState) {
        self.accessibilityGranted = accessibilityGranted
        self.finderAutomation = finderAutomation
    }
}

public enum DialogJumpFailureReason: String, Sendable, Equatable {
    case folderMissing
    case missingAccessibility
    case noActiveDialog
    case goToSheetNotFound
    case axWriteFailed
    case axTimeout
    case confirmFailed
    case finderOpenFailed
}

public enum DialogJumpMode: String, Sendable, Equatable {
    case jumpedDialog
    case openedInFinder
    case failed
}

public struct DialogJumpResult: Sendable, Equatable {
    public let succeeded: Bool
    public let mode: DialogJumpMode
    public let targetPath: String
    public let failureReason: DialogJumpFailureReason?
    public let appBundleID: String?
    public let preservedFilename: String?

    public init(
        succeeded: Bool,
        mode: DialogJumpMode,
        targetPath: String,
        failureReason: DialogJumpFailureReason? = nil,
        appBundleID: String? = nil,
        preservedFilename: String? = nil
    ) {
        self.succeeded = succeeded
        self.mode = mode
        self.targetPath = targetPath
        self.failureReason = failureReason
        self.appBundleID = appBundleID
        self.preservedFilename = preservedFilename
    }

    public static func failed(
        _ reason: DialogJumpFailureReason,
        path: String,
        appBundleID: String? = nil
    ) -> DialogJumpResult {
        DialogJumpResult(
            succeeded: false,
            mode: .failed,
            targetPath: path,
            failureReason: reason,
            appBundleID: appBundleID
        )
    }
}

// MARK: - Attach Panel Snapshot

public struct DialogAttachFavoriteItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let displayName: String
    public let path: String
    public let hotkeyIndex: Int
    public let iconSymbol: String
    public let exists: Bool

    public init(
        id: UUID,
        displayName: String,
        path: String,
        hotkeyIndex: Int,
        iconSymbol: String,
        exists: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.path = path
        self.hotkeyIndex = hotkeyIndex
        self.iconSymbol = iconSymbol
        self.exists = exists
    }
}

public struct DialogAttachPathItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let path: String
    public let exists: Bool

    public init(title: String, path: String, exists: Bool) {
        self.id = path
        self.title = title
        self.path = path
        self.exists = exists
    }
}

public struct DialogAttachPanelState: Sendable, Equatable {
    public let dialog: ActiveDialogInfo
    public let appDefaultFolder: DialogAttachPathItem?
    public let favorites: [DialogAttachFavoriteItem]
    public let finderWindows: [DialogAttachPathItem]
    public let recentFolders: [DialogAttachPathItem]
    public let permissions: DialogJumpPermissionStatus
    public let lastFeedback: String?
    public let lastFeedbackIsError: Bool
    public let subfolderMenusEnabled: Bool

    public init(
        dialog: ActiveDialogInfo,
        appDefaultFolder: DialogAttachPathItem?,
        favorites: [DialogAttachFavoriteItem],
        finderWindows: [DialogAttachPathItem],
        recentFolders: [DialogAttachPathItem],
        permissions: DialogJumpPermissionStatus,
        lastFeedback: String? = nil,
        lastFeedbackIsError: Bool = false,
        subfolderMenusEnabled: Bool = false
    ) {
        self.dialog = dialog
        self.appDefaultFolder = appDefaultFolder
        self.favorites = favorites
        self.finderWindows = finderWindows
        self.recentFolders = recentFolders
        self.permissions = permissions
        self.lastFeedback = lastFeedback
        self.lastFeedbackIsError = lastFeedbackIsError
        self.subfolderMenusEnabled = subfolderMenusEnabled
    }
}

// MARK: - AX Node Snapshot (Pure, Headless-Testable)

public struct DialogAXNodeSnapshot: Sendable, Equatable {
    public let role: String
    public let subrole: String
    public let title: String
    public let identifier: String
    public let frame: CGRect
    public let value: String?
    public let isEditable: Bool
    public let children: [DialogAXNodeSnapshot]

    public init(
        role: String,
        subrole: String = "",
        title: String = "",
        identifier: String = "",
        frame: CGRect = .zero,
        value: String? = nil,
        isEditable: Bool = false,
        children: [DialogAXNodeSnapshot] = []
    ) {
        self.role = role
        self.subrole = subrole
        self.title = title
        self.identifier = identifier
        self.frame = frame
        self.value = value
        self.isEditable = isEditable
        self.children = children
    }
}

// MARK: - Pure Testable Dialog Matcher & Path Helpers

public enum DialogJumpMatcher {
    private static let fileKeywords: [String] = [
        // English
        "open", "save", "export", "import", "choose", "select folder", "browse",
        // Korean
        "열기", "저장", "내보내기", "선택", "가져오기",
        // Japanese
        "開く", "保存", "書き出す", "読み込む", "選択",
        // Chinese (Simplified / Traditional)
        "打开", "存储", "保存", "导出", "导入", "选择", "開啟", "儲存", "匯出", "匯入", "選擇",
        // Spanish / Portuguese / Italian / French / German
        "abrir", "guardar", "exportar", "importar", "elegir", "salvar", "selecionar",
        "apri", "salva", "esporta", "scegli",
        "ouvrir", "enregistrer", "exporter", "choisir",
        "öffnen", "sichern", "speichern", "exportieren", "auswählen"
    ]

    private static let saveKeywords: [String] = [
        "save", "export", "저장", "내보내기", "保存", "書き出す",
        "存储", "导出", "儲存", "匯出",
        "guardar", "salvar", "salva", "enregistrer", "sichern", "speichern",
        "exportar", "esporta", "exporter", "exportieren"
    ]

    private static let filePanelIdentifiers: Set<String> = [
        "nsopenpanel", "nssavepanel", "open-panel", "save-panel",
        "nsnavbrowser", "nsnavoutlineview", "nsnavbrowserview",
        "saveasnametextfield", "newfolderbutton", "filebrowser"
    ]

    private static let saveFieldIdentifiers: Set<String> = [
        "saveasnametextfield", "saveasfield", "filenamefield"
    ]

    private static let newFolderIdentifiers: Set<String> = [
        "newfolderbutton", "newfolder"
    ]

    public static func isFileDialog(
        role: String,
        subrole: String,
        title: String,
        hasOutlineOrBrowser: Bool = false
    ) -> Bool {
        let lowerTitle = title.lowercased()
        let titleMatches = fileKeywords.contains { lowerTitle.contains($0) }
        if role == "AXSheet" && (titleMatches || hasOutlineOrBrowser) { return true }
        if (role == "AXWindow" || role == "AXDialog")
            && (subrole == "AXDialog" || subrole == "AXSystemDialog")
            && (titleMatches || hasOutlineOrBrowser)
        {
            return true
        }
        return false
    }

    /// Structurally inspects a window AX tree (including child `AXSheet`s) to detect
    /// `NSOpenPanel` / `NSSavePanel` regardless of window title or system language.
    public static func detectDialog(
        in rootNode: DialogAXNodeSnapshot,
        appName: String,
        bundleID: String,
        pid: pid_t = 0
    ) -> ActiveDialogInfo? {
        // 1. Check child AXSheets first (Open/Save panels attached as sheets to a main window).
        let sheets = collectSheets(in: rootNode, maxDepth: 3)
        for sheet in sheets {
            if let matched = matchDialogNode(sheet, appName: appName, bundleID: bundleID, pid: pid, isSheet: true) {
                return matched
            }
        }
        // 2. Check the root window itself (standalone NSOpenPanel / NSSavePanel).
        return matchDialogNode(rootNode, appName: appName, bundleID: bundleID, pid: pid, isSheet: rootNode.role == "AXSheet")
    }

    private static func collectSheets(in node: DialogAXNodeSnapshot, maxDepth: Int) -> [DialogAXNodeSnapshot] {
        guard maxDepth > 0 else { return [] }
        var out: [DialogAXNodeSnapshot] = []
        for child in node.children {
            if child.role == "AXSheet" {
                out.append(child)
            } else {
                out.append(contentsOf: collectSheets(in: child, maxDepth: maxDepth - 1))
            }
        }
        return out
    }

    private struct StructuralSignals {
        var hasBrowserOrOutline = false
        var hasSplitGroup = false
        var hasPopUpButton = false
        var hasFilePanelIdentifier = false
        var hasSaveField = false
        var hasNewFolderButton = false
        var hasOKAndCancelButtons = false
        var buttonCount = 0
        var hasSearchField = false
    }

    private static func inspectSignals(in node: DialogAXNodeSnapshot) -> StructuralSignals {
        var signals = StructuralSignals()
        var queue: [(DialogAXNodeSnapshot, Int)] = [(node, 0)]
        var visited = 0
        let maxNodes = 240

        while !queue.isEmpty && visited < maxNodes {
            let (cur, depth) = queue.removeFirst()
            visited += 1

            let lowerID = cur.identifier.lowercased()
            if !lowerID.isEmpty {
                if filePanelIdentifiers.contains(lowerID)
                    || lowerID.contains("openpanel")
                    || lowerID.contains("savepanel")
                    || lowerID.contains("nsnav")
                {
                    signals.hasFilePanelIdentifier = true
                }
                if saveFieldIdentifiers.contains(lowerID) || lowerID.contains("saveasname") {
                    signals.hasSaveField = true
                }
                if newFolderIdentifiers.contains(lowerID) {
                    signals.hasNewFolderButton = true
                }
            }

            switch cur.role {
            case "AXBrowser", "AXOutline":
                signals.hasBrowserOrOutline = true
            case "AXTable":
                if depth >= 2 {
                    signals.hasBrowserOrOutline = true
                }
            case "AXSplitGroup":
                signals.hasSplitGroup = true
            case "AXPopUpButton":
                signals.hasPopUpButton = true
            case "AXButton":
                signals.buttonCount += 1
            case "AXTextField":
                if cur.subrole == "AXSearchField" {
                    signals.hasSearchField = true
                }
            default:
                break
            }

            if depth < 8 {
                for child in cur.children {
                    // Do not descend into nested Go-To sheets when evaluating the parent window
                    if depth > 0 && child.role == "AXSheet" { continue }
                    queue.append((child, depth + 1))
                }
            }
        }
        if signals.buttonCount >= 2 {
            signals.hasOKAndCancelButtons = true
        }
        return signals
    }

    private static func matchDialogNode(
        _ node: DialogAXNodeSnapshot,
        appName: String,
        bundleID: String,
        pid: pid_t,
        isSheet: Bool
    ) -> ActiveDialogInfo? {
        let isCandidateRole = node.role == "AXSheet"
            || node.role == "AXDialog"
            || (node.role == "AXWindow" && (node.subrole == "AXDialog" || node.subrole == "AXSystemDialog" || node.subrole == "AXStandardWindow"))
        guard isCandidateRole else { return nil }

        let signals = inspectSignals(in: node)
        let lowerTitle = node.title.lowercased()

        // Guard against false positives on regular Finder browser windows.
        let isFinderStandardWindow = bundleID.caseInsensitiveCompare("com.apple.finder") == .orderedSame
            && node.role == "AXWindow"
            && node.subrole == "AXStandardWindow"
            && !signals.hasFilePanelIdentifier
        if isFinderStandardWindow {
            return nil
        }

        let hasStrongStructure: Bool = {
            if signals.hasFilePanelIdentifier { return true }
            if signals.hasBrowserOrOutline && (signals.hasPopUpButton || signals.hasSplitGroup || signals.hasSearchField) {
                if node.role == "AXSheet" || node.subrole == "AXDialog" || node.subrole == "AXSystemDialog" || node.role == "AXDialog" {
                    return true
                }
                // Even an AXStandardWindow (some sandboxed/remote panels) with both browser/outline + popup + split + buttons
                if signals.hasSplitGroup && signals.hasPopUpButton && signals.hasOKAndCancelButtons {
                    return true
                }
            }
            return false
        }()

        let matched = hasStrongStructure || isFileDialog(
            role: node.role,
            subrole: node.subrole,
            title: node.title,
            hasOutlineOrBrowser: signals.hasBrowserOrOutline
        )
        guard matched else { return nil }

        let isSave = signals.hasSaveField
            || signals.hasNewFolderButton
            || saveKeywords.contains { lowerTitle.contains($0) }

        return ActiveDialogInfo(
            appName: appName,
            bundleID: bundleID,
            role: node.role,
            frame: node.frame,
            isSavePanel: isSave,
            pid: pid,
            title: node.title,
            isSheet: isSheet || node.role == "AXSheet"
        )
    }

    /// Locates the Go-To-Folder input field inside a newly appeared Go-To sheet/popover,
    /// explicitly excluding the Save panel's filename field so we never overwrite the user's filename.
    public static func findGoToFolderInput(
        in node: DialogAXNodeSnapshot,
        excludedSaveFieldFrames: [CGRect] = []
    ) -> DialogAXNodeSnapshot? {
        // First look inside child AXSheets / AXPopovers (where macOS hosts the Go-To-Folder UI).
        var containers: [DialogAXNodeSnapshot] = []
        var stack: [DialogAXNodeSnapshot] = node.children
        var visited = 0
        while !stack.isEmpty && visited < 120 {
            let cur = stack.removeLast()
            visited += 1
            if cur.role == "AXSheet" || cur.role == "AXPopover" || cur.role == "AXWindow" {
                containers.append(cur)
            } else {
                stack.append(contentsOf: cur.children)
            }
        }

        for container in containers {
            if let field = findEditablePathInput(in: container, excludedSaveFieldFrames: excludedSaveFieldFrames) {
                return field
            }
        }
        return nil
    }

    private static func findEditablePathInput(
        in container: DialogAXNodeSnapshot,
        excludedSaveFieldFrames: [CGRect]
    ) -> DialogAXNodeSnapshot? {
        var queue: [DialogAXNodeSnapshot] = [container]
        var visited = 0
        while !queue.isEmpty && visited < 100 {
            let cur = queue.removeFirst()
            visited += 1

            let lowerID = cur.identifier.lowercased()
            let isSaveField = saveFieldIdentifiers.contains(lowerID)
                || lowerID.contains("saveasname")
                || excludedSaveFieldFrames.contains { !$0.isEmpty && $0.equalTo(cur.frame) }

            if !isSaveField && (cur.role == "AXComboBox" || (cur.role == "AXTextField" && cur.subrole != "AXSearchField")) {
                return cur
            }
            queue.append(contentsOf: cur.children)
        }
        return nil
    }

    // MARK: - Path & Recent Helpers

    public static func normalizePath(_ raw: String, homePath: String = NSHomeDirectory()) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let expanded: String
        if trimmed == "~" {
            expanded = homePath
        } else if trimmed.hasPrefix("~/") {
            expanded = (homePath as NSString).appendingPathComponent(String(trimmed.dropFirst(2)))
        } else {
            expanded = trimmed
        }
        return (expanded as NSString).standardizingPath
    }

    public static func mergeRecentPaths(existing: [String], adding: String, limit: Int = 12) -> [String] {
        let norm = normalizePath(adding)
        guard !norm.isEmpty else { return existing }
        var out = existing.filter { $0 != norm }
        out.insert(norm, at: 0)
        return Array(out.prefix(max(1, limit)))
    }

    public static func isExistingDirectory(
        _ path: String,
        existsCheck: ((String) -> Bool)? = nil
    ) -> Bool {
        let norm = normalizePath(path)
        guard !norm.isEmpty else { return false }
        if let existsCheck {
            return existsCheck(norm)
        }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: norm, isDirectory: &isDir) && isDir.boolValue
    }

    // MARK: - Default Favorites & Localization-Safe Naming

    public static func defaultFavorites(homePath: String = NSHomeDirectory()) -> [FavoriteFolder] {
        let ns = homePath as NSString
        return [
            FavoriteFolder(
                name: "Downloads",
                path: ns.appendingPathComponent("Downloads"),
                hotkeyIndex: 1,
                iconSymbol: "arrow.down.circle.fill",
                defaultKey: "downloads"
            ),
            FavoriteFolder(
                name: "Desktop",
                path: ns.appendingPathComponent("Desktop"),
                hotkeyIndex: 2,
                iconSymbol: "menubar.dock.rectangle",
                defaultKey: "desktop"
            ),
            FavoriteFolder(
                name: "Documents",
                path: ns.appendingPathComponent("Documents"),
                hotkeyIndex: 3,
                iconSymbol: "doc.fill",
                defaultKey: "documents"
            ),
            FavoriteFolder(
                name: "Home",
                path: homePath,
                hotkeyIndex: 4,
                iconSymbol: "house.fill",
                defaultKey: "home"
            ),
            FavoriteFolder(
                name: "Applications",
                path: "/Applications",
                hotkeyIndex: 5,
                iconSymbol: "square.grid.2x2.fill",
                defaultKey: "applications"
            )
        ]
    }

    /// Infers a built-in `defaultKey` for legacy saved favorites whose name still matches
    /// the original hardcoded Korean/English default and whose path matches the standard folder.
    /// If the user renamed the favorite, returns `nil` so the custom name is strictly preserved.
    public static func inferredDefaultKey(
        for favorite: FavoriteFolder,
        homePath: String = NSHomeDirectory()
    ) -> String? {
        if let explicit = favorite.defaultKey, !explicit.isEmpty {
            return explicit
        }
        let ns = homePath as NSString
        let normPath = normalizePath(favorite.path, homePath: homePath)
        let legacyDefaults: [(key: String, path: String, names: Set<String>)] = [
            ("downloads", normalizePath(ns.appendingPathComponent("Downloads"), homePath: homePath), ["다운로드", "Downloads"]),
            ("desktop", normalizePath(ns.appendingPathComponent("Desktop"), homePath: homePath), ["데스크탑", "Desktop"]),
            ("documents", normalizePath(ns.appendingPathComponent("Documents"), homePath: homePath), ["문서", "Documents"]),
            ("home", normalizePath(homePath, homePath: homePath), ["홈 폴더", "Home", "Home Folder"]),
            ("applications", "/Applications", ["응용 프로그램", "Applications"])
        ]
        for entry in legacyDefaults {
            if normPath == entry.path && entry.names.contains(favorite.name) {
                return entry.key
            }
        }
        return nil
    }

    public static func localizedDisplayName(
        for favorite: FavoriteFolder,
        homePath: String = NSHomeDirectory(),
        localize: (String) -> String
    ) -> String {
        if let key = inferredDefaultKey(for: favorite, homePath: homePath) {
            let l10nKey = "dialogjump.default.\(key)"
            let translated = localize(l10nKey)
            if !translated.isEmpty && translated != l10nKey {
                return translated
            }
        }
        return favorite.name
    }

    /// Renames a favorite and clears `defaultKey` so the user's custom name is never overwritten by locale changes.
    public static func renameFavorite(id: UUID, newName: String, in settings: inout DialogJumpSettings) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let idx = settings.favorites.firstIndex(where: { $0.id == id }) else { return }
        settings.favorites[idx].name = trimmed
        settings.favorites[idx].defaultKey = nil
    }

    // MARK: - Per-App Default Folder Memory

    public static func rememberAppDefault(
        bundleID: String,
        path: String,
        in settings: inout DialogJumpSettings,
        homePath: String = NSHomeDirectory()
    ) {
        guard settings.rememberAppDefaultFolders else { return }
        let bid = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let norm = normalizePath(path, homePath: homePath)
        guard !bid.isEmpty, !norm.isEmpty else { return }
        settings.appDefaultFolders[bid] = norm
    }

    public static func defaultFolder(for bundleID: String, in settings: DialogJumpSettings) -> String? {
        guard settings.rememberAppDefaultFolders else { return nil }
        let bid = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bid.isEmpty else { return nil }
        return settings.appDefaultFolders[bid]
    }

    public static func removeAppDefault(bundleID: String, from settings: inout DialogJumpSettings) {
        settings.appDefaultFolders.removeValue(forKey: bundleID)
    }

    public static func clearAllAppDefaults(in settings: inout DialogJumpSettings) {
        settings.appDefaultFolders.removeAll()
    }
}

// MARK: - Attach Panel Geometry

public enum DialogJumpPanelGeometry {
    /// Converts an Accessibility frame (origin at top-left of primary screen) to AppKit coordinates (origin at bottom-left).
    public static func convertAXFrameToAppKit(_ axFrame: CGRect, primaryScreenMaxY: CGFloat) -> CGRect {
        guard axFrame.width > 0, axFrame.height > 0 else { return .zero }
        let appKitY = primaryScreenMaxY - axFrame.origin.y - axFrame.height
        return CGRect(x: axFrame.origin.x, y: appKitY, width: axFrame.width, height: axFrame.height)
    }

    /// Computes a non-overlapping, on-screen frame for the floating attach panel next to an Open/Save dialog.
    /// Prefers right of dialog, then left of dialog, then below/above, and clamps strictly inside the visible screen.
    public static func attachPanelFrame(
        dialogFrameAppKit: CGRect,
        panelSize: CGSize,
        screenVisibleFrames: [CGRect],
        gap: CGFloat = 10
    ) -> CGRect {
        let targetScreen = screenVisibleFrames.first(where: { $0.intersects(dialogFrameAppKit) })
            ?? screenVisibleFrames.first
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        let clampedW = min(panelSize.width, max(180, targetScreen.width - gap * 2))
        let clampedH = min(panelSize.height, max(140, targetScreen.height - gap * 2))

        if dialogFrameAppKit.isEmpty || dialogFrameAppKit.width <= 1 || dialogFrameAppKit.height <= 1 {
            // Fallback: place cleanly at upper-right of the visible screen.
            let x = targetScreen.maxX - clampedW - gap * 2
            let y = targetScreen.maxY - clampedH - gap * 2
            return CGRect(x: x, y: y, width: clampedW, height: clampedH)
        }

        // Top-align with the dialog in AppKit coordinates (maxY is top edge).
        let preferredY = dialogFrameAppKit.maxY - clampedH

        let rightCandidateX = dialogFrameAppKit.maxX + gap
        let leftCandidateX = dialogFrameAppKit.minX - gap - clampedW

        let chosenX: CGFloat
        if rightCandidateX + clampedW <= targetScreen.maxX {
            chosenX = rightCandidateX
        } else if leftCandidateX >= targetScreen.minX {
            chosenX = leftCandidateX
        } else {
            // Clamp horizontally inside screen bounds.
            chosenX = min(max(rightCandidateX, targetScreen.minX + gap), targetScreen.maxX - clampedW - gap)
        }

        let minY = targetScreen.minY + gap
        let maxY = max(minY, targetScreen.maxY - clampedH - gap)
        let chosenY = min(max(preferredY, minY), maxY)

        return CGRect(
            x: chosenX.rounded(),
            y: chosenY.rounded(),
            width: clampedW.rounded(),
            height: clampedH.rounded()
        )
    }
}
