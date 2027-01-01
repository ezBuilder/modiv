import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - DialogJumpFlagshipModule (#26 Default Folder X Replacement)

@MainActor
public struct DialogJumpFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.dialogJumpID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(DialogJumpStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(DialogJumpPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let lang = AppLanguage.system.resolved()
        let perms = DialogJumpBroker.shared.permissionStatus()
        if !perms.accessibilityGranted {
            return L10n.t("dialogjump.menubar.attention", lang: lang)
        }
        let count = DialogJumpBroker.shared.currentSettings().favorites.count
        return L10n.tf("dialogjump.menubar.summary_fmt", lang: lang, count)
    }

    public func estimatedMemoryBytes() -> UInt64 {
        DialogJumpBroker.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        let vault = host.vault
        let pid = Self.pluginID
        DialogJumpBroker.shared.onPersistSettings = { json in
            try? vault.setKV(pluginID: pid, key: "dialogjump_settings_json", value: json)
        }
        DialogJumpBroker.shared.localizeString = { key in
            L10n.t(key, lang: AppLanguage.system.resolved())
        }
        DialogJumpBroker.shared.attachPanelViewBuilder = { state, onJump, onRemember, onClose in
            let view = DialogJumpAttachPanelView(
                state: state,
                lang: AppLanguage.system.resolved(),
                onJump: onJump,
                onRemember: onRemember,
                onClose: onClose
            )
            let hosting = NSHostingView(rootView: view)
            hosting.frame = NSRect(x: 0, y: 0, width: 248, height: 340)
            return hosting
        }
        if let json = try? vault.getKV(pluginID: pid, key: "dialogjump_settings_json"), !json.isEmpty {
            DialogJumpBroker.shared.importSettingsJSON(json)
        }
        DialogJumpBroker.shared.start()
    }

    public func suspend() {
        DialogJumpBroker.shared.stop()
    }

    public func teardown() {
        DialogJumpBroker.shared.attachPanelViewBuilder = nil
        DialogJumpBroker.shared.teardown()
    }
}

// MARK: - Helpers

private func dialogJumpOpenSystemSettings(pane: String) {
    if let url = URL(string: pane) {
        NSWorkspace.shared.open(url)
    }
}

private enum DialogJumpSettingsURL {
    static let accessibility = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    static let automation = "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
}

// MARK: - DialogJumpStudioView

struct DialogJumpStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var settings: DialogJumpSettings = DialogJumpBroker.shared.currentSettings()
    @State private var finderWindows: [FinderWindowSnapshot] = DialogJumpBroker.shared.cachedFinderWindowsSnapshot()
    @State private var activeDialog: ActiveDialogInfo? = DialogJumpBroker.shared.lastDialogSnapshot()
    @State private var permissions: DialogJumpPermissionStatus = DialogJumpBroker.shared.permissionStatus()
    @State private var feedbackMessage: String?
    @State private var feedbackIsError: Bool = false
    @State private var editingFavoriteID: UUID?
    @State private var editingFavoriteName: String = ""

    private var lang: ResolvedLanguage { appState.lang }

    private func t(_ key: String) -> String {
        L10n.t(key, lang: lang)
    }

    private func tf(_ key: String, _ args: CVarArg...) -> String {
        String(format: L10n.t(key, lang: lang), locale: Locale.current, arguments: args)
    }

    private var dialogSubtitle: String {
        guard let dialog = activeDialog else { return t("dialogjump.kpi.standby") }
        let key = dialog.isSavePanel ? "dialogjump.kpi.dialog_save_fmt" : "dialogjump.kpi.dialog_open_fmt"
        return tf(key, dialog.appName)
    }

    private var finderPermissionText: String {
        switch permissions.finderAutomation {
        case .granted: return t("dialogjump.perm.finder_ok")
        case .denied: return t("dialogjump.perm.finder_denied")
        case .notDetermined: return t("dialogjump.perm.finder_not_determined")
        case .finderNotRunning: return t("dialogjump.perm.finder_not_running")
        }
    }

    private var finderPermissionTint: Color {
        switch permissions.finderAutomation {
        case .granted: return M.ok
        case .denied: return M.danger
        case .notDetermined, .finderNotRunning: return M.warn
        }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    FlagshipKPITile(
                        icon: "folder.badge.questionmark",
                        tint: M.accent,
                        title: t("dialogjump.kpi.favorites_title"),
                        value: tf("dialogjump.kpi.count_fmt", settings.favorites.count),
                        subtitle: t("dialogjump.kpi.shortcuts_sub")
                    )
                    FlagshipKPITile(
                        icon: "macwindow.on.rectangle",
                        tint: M.ok,
                        title: t("dialogjump.kpi.finder_title"),
                        value: tf("dialogjump.kpi.count_fmt", finderWindows.count),
                        subtitle: dialogSubtitle
                    )
                }

                permissionsSection

                if let msg = feedbackMessage, !msg.isEmpty {
                    feedbackBanner(message: msg, isError: feedbackIsError)
                }

                FlagshipToggleRow(
                    icon: "arrow.uturn.right.circle.fill",
                    title: t("dialogjump.toggle.auto_attach_title"),
                    subtitle: t("dialogjump.toggle.auto_attach_sub"),
                    isOn: Binding(
                        get: { settings.autoAttachEnabled },
                        set: { v in update { $0.autoAttachEnabled = v } }
                    )
                )

                FlagshipToggleRow(
                    icon: "app.badge.checkmark",
                    title: t("dialogjump.toggle.app_default_title"),
                    subtitle: t("dialogjump.toggle.app_default_sub"),
                    isOn: Binding(
                        get: { settings.rememberAppDefaultFolders },
                        set: { v in update { $0.rememberAppDefaultFolders = v } }
                    )
                )

                FlagshipToggleRow(
                    icon: "list.bullet.indent",
                    title: t("dialogjump.toggle.subfolder_menus_title"),
                    subtitle: t("dialogjump.toggle.subfolder_menus_sub"),
                    isOn: Binding(
                        get: { settings.subfolderMenusEnabled },
                        set: { v in update { $0.subfolderMenusEnabled = v } }
                    )
                )

                favoritesSection
                appDefaultsSection
                finderAndRecentSection
            }
            .padding(.bottom, 16)
        }
        .onAppear {
            syncFromBroker()
            DialogJumpBroker.shared.localizeString = { key in
                L10n.t(key, lang: lang)
            }
            refreshAsync()
        }
        .onChange(of: appState.lang) { _, newLang in
            DialogJumpBroker.shared.localizeString = { key in
                L10n.t(key, lang: newLang)
            }
        }
    }

    // MARK: - Sections

    private var permissionsSection: some View {
        FlagshipSectionCard(
            title: t("dialogjump.perm.title"),
            icon: "lock.shield",
            tint: permissions.accessibilityGranted ? M.ok : M.warn
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Glyph(permissions.accessibilityGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", 13)
                        .foregroundStyle(permissions.accessibilityGranted ? M.ok : M.warn)
                    Text(permissions.accessibilityGranted ? t("dialogjump.perm.ax_ok") : t("dialogjump.perm.ax_missing"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(permissions.accessibilityGranted ? M.ink : M.sub)
                    Spacer()
                    if !permissions.accessibilityGranted {
                        Action("gearshape", t("dialogjump.perm.open_ax_settings"), kind: .selected) {
                            dialogJumpOpenSystemSettings(pane: DialogJumpSettingsURL.accessibility)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background((permissions.accessibilityGranted ? M.over : M.warn.opacity(0.10)), in: M.shape(10))

                HStack(spacing: 8) {
                    Glyph(permissions.finderAutomation == .granted ? "checkmark.circle.fill" : "info.circle.fill", 13)
                        .foregroundStyle(finderPermissionTint)
                    Text(finderPermissionText)
                        .font(M.Fonts.caption)
                        .foregroundStyle(permissions.finderAutomation == .granted ? M.ink : M.sub)
                    Spacer()
                    if permissions.finderAutomation != .granted {
                        Action("gearshape", t("dialogjump.perm.open_automation_settings"), kind: .soft) {
                            dialogJumpOpenSystemSettings(pane: DialogJumpSettingsURL.automation)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(M.over, in: M.shape(10))
            }
        }
    }

    private func feedbackBanner(message: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Glyph(isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill", 13)
                .foregroundStyle(isError ? M.danger : M.ok)
            Text(message)
                .font(M.Fonts.caption)
                .foregroundStyle(isError ? M.danger : M.ink)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background((isError ? M.danger : M.ok).opacity(0.10), in: M.shape(10))
    }

    private var favoritesSection: some View {
        FlagshipSectionCard(
            title: t("dialogjump.favorites.title"),
            icon: "star.fill",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Action("folder.badge.plus", t("dialogjump.favorites.add"), kind: .primary) {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        if panel.runModal() == .OK, let dir = panel.url {
                            let idx = min(9, settings.favorites.count + 1)
                            let fav = FavoriteFolder(name: dir.lastPathComponent, path: dir.path, hotkeyIndex: idx)
                            update { $0.favorites.append(fav) }
                            showFeedback(t("dialogjump.favorites.added_toast"), isError: false)
                        }
                    }
                    Action("doc.on.clipboard", t("dialogjump.favorites.jump_clipboard"), kind: .soft) {
                        let raw = NSPasteboard.general.string(forType: .string) ?? ""
                        let norm = DialogJumpMatcher.normalizePath(raw)
                        guard !norm.isEmpty, DialogJumpBroker.shared.directoryExists(norm) else {
                            showFeedback(t("dialogjump.error.clipboard_invalid"), isError: true)
                            return
                        }
                        runDialogJump(path: norm)
                    }
                    Spacer()
                }

                ForEach(settings.favorites) { fav in
                    favoriteRow(fav)
                }
            }
        }
    }

    private func favoriteRow(_ fav: FavoriteFolder) -> some View {
        let exists = DialogJumpBroker.shared.directoryExists(fav.path)
        let displayName = DialogJumpMatcher.localizedDisplayName(for: fav) { key in
            L10n.t(key, lang: lang)
        }
        let isEditing = editingFavoriteID == fav.id

        return HStack(spacing: 10) {
            Text("⌘\(fav.hotkeyIndex)")
                .font(M.Fonts.mono(10.5))
                .fontWeight(.bold)
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .frame(height: 22)
                .background(exists ? M.primaryFill : M.quiet, in: M.shape(6))

            Glyph(fav.iconSymbol, 13)
                .foregroundStyle(exists ? M.accent : M.warn)

            VStack(alignment: .leading, spacing: 2) {
                if isEditing {
                    HStack(spacing: 6) {
                        TextField(t("dialogjump.favorites.rename_placeholder"), text: $editingFavoriteName)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 180)
                        Action("checkmark", t("dialogjump.favorites.rename_save"), kind: .selected) {
                            let newName = editingFavoriteName
                            update { DialogJumpMatcher.renameFavorite(id: fav.id, newName: newName, in: &$0) }
                            editingFavoriteID = nil
                            editingFavoriteName = ""
                        }
                        Action("xmark", t("dialogjump.favorites.rename_cancel"), kind: .soft) {
                            editingFavoriteID = nil
                            editingFavoriteName = ""
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        Text(displayName)
                            .font(M.Fonts.title)
                            .foregroundStyle(exists ? M.ink : M.sub)
                        if !exists {
                            missingFolderBadge
                        }
                    }
                }
                Text(fav.path)
                    .font(M.Fonts.mono(10))
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
            }

            Spacer()

            if !isEditing {
                Tool("pencil", t("dialogjump.favorites.rename"), side: 24) {
                    editingFavoriteID = fav.id
                    editingFavoriteName = displayName
                }
            }

            if settings.subfolderMenusEnabled && exists {
                DialogJumpSubfolderMenuButton(
                    rootPath: fav.path,
                    rootName: displayName,
                    lang: lang,
                    onSelect: { target in runDialogJump(path: target) }
                )
            }

            Action("arrow.right.circle.fill", t("dialogjump.favorites.jump"), kind: .soft) {
                runDialogJump(path: fav.path)
            }

            Tool("folder", t("dialogjump.favorites.open_finder"), side: 24) {
                runOpenInFinder(path: fav.path)
            }

            Tool("trash", t("dialogjump.favorites.remove"), side: 24) {
                update { $0.favorites.removeAll { $0.id == fav.id } }
            }
        }
        .padding(10)
        .background(M.over, in: M.shape(10))
    }

    private var appDefaultsSection: some View {
        let entries = settings.appDefaultFolders.sorted { $0.key < $1.key }
        return FlagshipSectionCard(
            title: t("dialogjump.appdefaults.title"),
            icon: "app.dashed",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if entries.isEmpty {
                    Text(t("dialogjump.appdefaults.empty"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                } else {
                    HStack {
                        Spacer()
                        Action("trash", t("dialogjump.appdefaults.clear_all"), kind: .destructive) {
                            update { DialogJumpMatcher.clearAllAppDefaults(in: &$0) }
                        }
                    }
                    ForEach(entries, id: \.key) { entry in
                        let exists = DialogJumpBroker.shared.directoryExists(entry.value)
                        HStack(spacing: 8) {
                            Glyph("app.fill", 12).foregroundStyle(exists ? M.accent : M.warn)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(entry.key)
                                        .font(M.Fonts.label)
                                        .foregroundStyle(M.ink)
                                    if !exists {
                                        missingFolderBadge
                                    }
                                }
                                Text(entry.value)
                                    .font(M.Fonts.mono(10))
                                    .foregroundStyle(M.sub)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Tool("xmark.circle", t("dialogjump.appdefaults.remove"), side: 24) {
                                update { DialogJumpMatcher.removeAppDefault(bundleID: entry.key, from: &$0) }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(M.over, in: M.shape(8))
                    }
                }
            }
        }
    }

    private var finderAndRecentSection: some View {
        FlagshipSectionCard(
            title: t("dialogjump.finder.title"),
            icon: "clock.arrow.circlepath",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(t("dialogjump.finder.subtitle"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    Spacer()
                    Action("arrow.clockwise", t("dialogjump.finder.refresh"), kind: .soft) {
                        refreshAsync()
                    }
                }

                if finderWindows.isEmpty && settings.recentPaths.isEmpty {
                    Text(t("dialogjump.finder.empty"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                } else {
                    if !finderWindows.isEmpty {
                        Text(t("dialogjump.finder.section_open"))
                            .font(M.Fonts.small)
                            .foregroundStyle(M.sub)
                        ForEach(finderWindows) { win in
                            pathRow(title: win.title, path: win.path, icon: "folder.fill", tint: M.accent)
                        }
                    }

                    if !settings.recentPaths.isEmpty {
                        Text(t("dialogjump.finder.section_recent"))
                            .font(M.Fonts.small)
                            .foregroundStyle(M.sub)
                        ForEach(settings.recentPaths.prefix(8), id: \.self) { recent in
                            let title = URL(fileURLWithPath: recent).lastPathComponent
                            pathRow(
                                title: title.isEmpty ? recent : title,
                                path: recent,
                                icon: "clock",
                                tint: M.sub
                            )
                        }
                    }
                }
            }
        }
    }

    private func pathRow(title: String, path: String, icon: String, tint: Color) -> some View {
        let exists = DialogJumpBroker.shared.directoryExists(path)
        return HStack(spacing: 8) {
            Glyph(icon, 12).foregroundStyle(exists ? tint : M.warn)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(M.Fonts.label)
                        .foregroundStyle(exists ? M.ink : M.sub)
                    if !exists {
                        missingFolderBadge
                    }
                }
                Text(path)
                    .font(M.Fonts.mono(10))
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
            }
            Spacer()
            if settings.subfolderMenusEnabled && exists {
                DialogJumpSubfolderMenuButton(
                    rootPath: path,
                    rootName: title,
                    lang: lang,
                    onSelect: { target in runDialogJump(path: target) }
                )
            }

            Action("arrow.right", t("dialogjump.favorites.jump"), kind: .soft) {
                runDialogJump(path: path)
            }
            Tool("folder", t("dialogjump.favorites.open_finder"), side: 24) {
                runOpenInFinder(path: path)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(M.over, in: M.shape(8))
    }

    private var missingFolderBadge: some View {
        Text(t("dialogjump.favorites.missing_badge"))
            .font(M.Fonts.caption)
            .foregroundStyle(M.warn)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(M.warn.opacity(0.14), in: M.shape(6))
    }

    // MARK: - Actions

    private func syncFromBroker() {
        settings = DialogJumpBroker.shared.currentSettings()
        permissions = DialogJumpBroker.shared.permissionStatus()
        finderWindows = DialogJumpBroker.shared.cachedFinderWindowsSnapshot()
        activeDialog = DialogJumpBroker.shared.lastDialogSnapshot()
        if let fb = DialogJumpBroker.shared.lastFeedbackSnapshot() {
            feedbackMessage = fb.message
            feedbackIsError = fb.isError
        }
    }

    private func refreshAsync() {
        permissions = DialogJumpBroker.shared.permissionStatus()
        DialogJumpBroker.shared.detectActiveFileDialogAsync { info in
            DispatchQueue.main.async {
                activeDialog = info
            }
        }
        DialogJumpBroker.shared.discoverOpenFinderWindowsAsync { wins, perms in
            DispatchQueue.main.async {
                finderWindows = wins
                permissions = perms
            }
        }
    }

    private func runDialogJump(path: String) {
        let dialogSnapshot = activeDialog
        DispatchQueue.global(qos: .userInitiated).async {
            let result = DialogJumpBroker.shared.jumpToActiveDialog(path: path, targetDialog: dialogSnapshot)
            let message = DialogJumpBroker.shared.feedbackMessage(for: result)
            DispatchQueue.main.async {
                settings = DialogJumpBroker.shared.currentSettings()
                showFeedback(message, isError: !result.succeeded)
            }
        }
    }

    private func runOpenInFinder(path: String) {
        let result = DialogJumpBroker.shared.openFolderInFinder(path: path)
        let message = DialogJumpBroker.shared.feedbackMessage(for: result)
        settings = DialogJumpBroker.shared.currentSettings()
        showFeedback(message, isError: !result.succeeded)
    }

    private func showFeedback(_ message: String, isError: Bool) {
        feedbackMessage = message
        feedbackIsError = isError
        appState.showToast(message)
    }

    private func update(_ mutate: (inout DialogJumpSettings) -> Void) {
        DialogJumpBroker.shared.updateSettings(mutate)
        settings = DialogJumpBroker.shared.currentSettings()
    }
}

// MARK: - DialogJumpPopoverCompactView

struct DialogJumpPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @State private var settings = DialogJumpBroker.shared.currentSettings()
    @State private var feedbackMessage: String?
    @State private var feedbackIsError: Bool = false

    private var lang: ResolvedLanguage { appState.lang }

    private func t(_ key: String) -> String {
        L10n.t(key, lang: lang)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Glyph("folder.badge.questionmark", 15).foregroundStyle(M.accent)
                Text(t("dialogjump.compact.title")).font(M.Fonts.title).foregroundStyle(M.ink)
                Spacer()
                Toggle(t("dialogjump.compact.auto_attach"), isOn: Binding(
                    get: { settings.autoAttachEnabled },
                    set: { v in
                        DialogJumpBroker.shared.updateSettings { $0.autoAttachEnabled = v }
                        settings = DialogJumpBroker.shared.currentSettings()
                    }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }

            if let msg = feedbackMessage, !msg.isEmpty {
                Text(msg)
                    .font(M.Fonts.caption)
                    .foregroundStyle(feedbackIsError ? M.danger : M.ok)
                    .lineLimit(2)
            }

            ForEach(settings.favorites.prefix(5)) { fav in
                let exists = DialogJumpBroker.shared.directoryExists(fav.path)
                let displayName = DialogJumpMatcher.localizedDisplayName(for: fav) { key in
                    L10n.t(key, lang: lang)
                }
                HStack(spacing: 4) {
                    Button {
                        jumpFromCompact(path: fav.path)
                    } label: {
                        HStack {
                            Glyph(fav.iconSymbol, 12).foregroundStyle(exists ? M.accent : M.warn)
                            Text(displayName).font(M.Fonts.label).foregroundStyle(exists ? M.ink : M.sub)
                            if !exists {
                                Text(t("dialogjump.favorites.missing_badge"))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.warn)
                            }
                            Spacer()
                            Text("⌘\(fav.hotkeyIndex)").font(M.Fonts.mono(10)).foregroundStyle(M.sub)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(M.over, in: M.shape(8))
                    }
                    .buttonStyle(.plain)

                    if settings.subfolderMenusEnabled && exists {
                        DialogJumpSubfolderMenuButton(
                            rootPath: fav.path,
                            rootName: displayName,
                            lang: lang,
                            onSelect: { target in jumpFromCompact(path: target) }
                        )
                    }
                }
            }
        }
        .padding(14)
        .onAppear {
            settings = DialogJumpBroker.shared.currentSettings()
            if let fb = DialogJumpBroker.shared.lastFeedbackSnapshot() {
                feedbackMessage = fb.message
                feedbackIsError = fb.isError
            }
        }
    }

    private func jumpFromCompact(path: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = DialogJumpBroker.shared.jumpToActiveDialog(path: path)
            let msg = DialogJumpBroker.shared.feedbackMessage(for: result)
            DispatchQueue.main.async {
                feedbackMessage = msg
                feedbackIsError = !result.succeeded
                settings = DialogJumpBroker.shared.currentSettings()
            }
        }
    }
}

// MARK: - DialogJumpAttachPanelView (Non-Activating Floating Panel Beside Open/Save Dialogs)

struct DialogJumpAttachPanelView: View {
    let state: DialogAttachPanelState
    let lang: ResolvedLanguage
    let onJump: @Sendable (String) -> Void
    let onRemember: @Sendable () -> Void
    let onClose: @MainActor () -> Void

    private func t(_ key: String) -> String {
        L10n.t(key, lang: lang)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Glyph("folder.badge.questionmark", 13).foregroundStyle(M.accent)
                Text(state.dialog.appName)
                    .font(M.Fonts.label)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                Text(t(state.dialog.isSavePanel ? "dialogjump.attach.save_badge" : "dialogjump.attach.open_badge"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(M.accent.opacity(0.14), in: M.shape(6))
                Spacer()
                Tool("xmark", t("dialogjump.attach.close"), side: 20) {
                    onClose()
                }
            }

            if !state.permissions.accessibilityGranted {
                Text(t("dialogjump.perm.ax_missing"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.warn)
                    .lineLimit(2)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    if let appDefault = state.appDefaultFolder {
                        sectionHeader(t("dialogjump.attach.app_default"))
                        panelRow(title: appDefault.title, icon: "app.badge.checkmark", badge: nil, exists: appDefault.exists) {
                            onJump(appDefault.path)
                        }
                    }

                    if !state.favorites.isEmpty {
                        sectionHeader(t("dialogjump.attach.favorites"))
                        ForEach(state.favorites.prefix(5)) { fav in
                            HStack(spacing: 4) {
                                panelRow(
                                    title: fav.displayName,
                                    icon: fav.iconSymbol,
                                    badge: "⌘\(fav.hotkeyIndex)",
                                    exists: fav.exists
                                ) {
                                    onJump(fav.path)
                                }
                                if state.subfolderMenusEnabled && fav.exists {
                                    DialogJumpSubfolderMenuButton(
                                        rootPath: fav.path,
                                        rootName: fav.displayName,
                                        lang: lang,
                                        onSelect: { target in onJump(target) }
                                    )
                                }
                            }
                        }
                    }

                    if !state.finderWindows.isEmpty {
                        sectionHeader(t("dialogjump.attach.finder"))
                        ForEach(state.finderWindows.prefix(3)) { win in
                            panelRow(title: win.title, icon: "macwindow", badge: nil, exists: win.exists) {
                                onJump(win.path)
                            }
                        }
                    }

                    if !state.recentFolders.isEmpty {
                        sectionHeader(t("dialogjump.attach.recent"))
                        ForEach(state.recentFolders.prefix(3)) { item in
                            HStack(spacing: 4) {
                                panelRow(title: item.title, icon: "clock", badge: nil, exists: item.exists) {
                                    onJump(item.path)
                                }
                                if state.subfolderMenusEnabled && item.exists {
                                    DialogJumpSubfolderMenuButton(
                                        rootPath: item.path,
                                        rootName: item.title,
                                        lang: lang,
                                        onSelect: { target in onJump(target) }
                                    )
                                }
                            }
                        }
                    }
                }
            }

            if let feedback = state.lastFeedback, !feedback.isEmpty {
                Text(feedback)
                    .font(M.Fonts.caption)
                    .foregroundStyle(state.lastFeedbackIsError ? M.danger : M.ok)
                    .lineLimit(2)
            }
        }
        .padding(10)
        .frame(width: 248, height: 340, alignment: .topLeading)
        .background(M.card, in: M.shape(14))
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(M.Fonts.caption)
            .foregroundStyle(M.sub)
            .padding(.top, 2)
    }

    private func panelRow(
        title: String,
        icon: String,
        badge: String?,
        exists: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Glyph(icon, 11)
                    .foregroundStyle(exists ? M.accent : M.warn)
                Text(title)
                    .font(M.Fonts.caption)
                    .foregroundStyle(exists ? M.ink : M.sub)
                    .lineLimit(1)
                if !exists {
                    Text(t("dialogjump.favorites.missing_badge"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.warn)
                }
                Spacer()
                if let badge {
                    Text(badge)
                        .font(M.Fonts.mono(9.5))
                        .foregroundStyle(M.sub)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(M.over, in: M.shape(8))
        }
        .buttonStyle(.plain)
        .disabled(!exists)
    }
}


// MARK: - DialogJumpSubfolderMenuButton (Cascading Subfolder Hierarchy Menu)

struct DialogJumpSubfolderMenuButton: View {
    let rootPath: String
    let rootName: String
    let lang: ResolvedLanguage
    let onSelect: (String) -> Void

    @State private var loadedTree: DialogSubfolderNode?

    private func t(_ key: String) -> String {
        L10n.t(key, lang: lang)
    }

    private func tf(_ key: String, _ arg: CVarArg) -> String {
        String(format: L10n.t(key, lang: lang), locale: Locale.current, arg)
    }

    var body: some View {
        Menu {
            Button(t("dialogjump.subfolder.jump_here")) {
                onSelect(rootPath)
            }
            Divider()
            if let tree = loadedTree {
                menuBody(for: tree)
            } else {
                Button(t("dialogjump.subfolder.loading")) {}
                    .disabled(true)
            }
        } label: {
            Glyph("chevron.right.circle", 12)
                .foregroundStyle(M.sub)
                .frame(width: 24, height: 24)
                .background(M.over, in: M.shape(6))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(t("dialogjump.subfolder.menu_label"))
        .task(id: rootPath) {
            if let cached = DialogJumpBroker.shared.cachedSubfolderTree(for: rootPath) {
                loadedTree = cached
                return
            }
            DialogJumpBroker.shared.loadSubfolderTreeAsync(for: rootPath, rootName: rootName) { node in
                DispatchQueue.main.async {
                    loadedTree = node
                }
            }
        }
    }

    private func menuBody(for node: DialogSubfolderNode) -> AnyView {
        switch node.status {
        case .permissionDenied:
            return AnyView(
                Button(t("dialogjump.subfolder.permission_denied")) {}
                    .disabled(true)
            )
        case .missing:
            return AnyView(
                Button(t("dialogjump.favorites.missing_badge")) {}
                    .disabled(true)
            )
        case .symlinkCycle:
            return AnyView(
                Button(t("dialogjump.subfolder.symlink_cycle")) {}
                    .disabled(true)
            )
        case .depthLimitReached:
            return AnyView(
                Button(t("dialogjump.subfolder.depth_limit")) {}
                    .disabled(true)
            )
        case .loaded:
            if node.children.isEmpty {
                return AnyView(
                    Button(t("dialogjump.subfolder.empty")) {}
                        .disabled(true)
                )
            }
            return AnyView(
                Group {
                    ForEach(node.children) { child in
                        childMenuItem(child)
                    }
                    if node.truncatedCount > 0 {
                        Divider()
                        Button(tf("dialogjump.subfolder.truncated_fmt", node.truncatedCount)) {}
                            .disabled(true)
                    }
                }
            )
        }
    }

    private func childMenuItem(_ child: DialogSubfolderNode) -> AnyView {
        switch child.status {
        case .permissionDenied:
            return AnyView(
                Button("\(child.name) · \(t("dialogjump.subfolder.permission_denied"))") {}
                    .disabled(true)
            )
        case .symlinkCycle:
            return AnyView(
                Button("\(child.name) · \(t("dialogjump.subfolder.symlink_cycle"))") {}
                    .disabled(true)
            )
        case .missing:
            return AnyView(
                Button("\(child.name) · \(t("dialogjump.favorites.missing_badge"))") {}
                    .disabled(true)
            )
        case .depthLimitReached:
            return AnyView(
                Button(child.name) {
                    onSelect(child.path)
                }
            )
        case .loaded:
            if child.children.isEmpty && child.truncatedCount == 0 {
                return AnyView(
                    Button(child.name) {
                        onSelect(child.path)
                    }
                )
            }
            return AnyView(
                Menu(child.name) {
                    Button(t("dialogjump.subfolder.jump_here")) {
                        onSelect(child.path)
                    }
                    Divider()
                    menuBody(for: child)
                }
            )
        }
    }
}
