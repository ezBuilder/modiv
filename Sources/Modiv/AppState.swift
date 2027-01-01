import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

public enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public func label(lang: ResolvedLanguage) -> String {
        switch self {
        case .system: return L10n.t("settings.theme_system", lang: lang)
        case .light: return L10n.t("settings.theme_light", lang: lang)
        case .dark: return L10n.t("settings.theme_dark", lang: lang)
        }
    }
}

public enum HubTab: String, CaseIterable, Identifiable {
    case home
    case modules
    case marketplace
    case vault
    case settings

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .home: return "house.fill"
        case .modules: return "square.grid.2x2.fill"
        case .marketplace: return "bag.fill"
        case .vault: return "gauge.with.dots.needle.33percent"
        case .settings: return "gearshape.fill"
        }
    }

    public func title(lang: ResolvedLanguage) -> String {
        switch self {
        case .home: return L10n.t("tab.home", lang: lang)
        case .modules: return L10n.t("tab.modules", lang: lang)
        case .marketplace: return L10n.t("tab.marketplace", lang: lang)
        case .vault: return L10n.t("tab.monitor", lang: lang)
        case .settings: return L10n.t("tab.settings", lang: lang)
        }
    }
}

public enum ToolbarTier: Equatable {
    case compact
    case medium
    case wide
}

@MainActor public final class ModivAppState: ObservableObject {
    @Published public var selectedTab: HubTab = .home
    @Published public var sidebarVisible: Bool = true
    @Published public var appearanceMode: AppearanceMode = .system {
        didSet {
            onAppearanceChanged?(appearanceMode)
            persistHostKV("appearance_mode", appearanceMode.rawValue)
        }
    }
    @Published public var language: AppLanguage = .system
    @Published public var savingMemory: Bool = false {
        didSet { persistHostKV("saving_memory", savingMemory ? "true" : "false") }
    }
    @Published public var isTogglingDarkMode: Bool = false
    @Published public var systemDarkMode: Bool = NativeBrokerHub.shared.system.isDarkModeEnabled()
    @Published public var showPermissionOnboarding: Bool = false
    @Published public var pendingPermissionRestart: Bool = false
    @Published public var activePluginID: String = OfficialCatalog.clipboardID
    @Published public var marketplaceRegistryURL: String = ""
    @Published public var announcements: [ModivAnnouncement] = ModivCommunityClient.defaultOfflineAnnouncements()
    @Published public var readAnnouncementIDs: Set<String> = []
    @Published public var dismissedBannerIDs: Set<String> = []
    @Published public var updateState: ModivUpdateCheckState = .idle
    @Published public var showAnnouncementsSheet: Bool = false
    @Published public var showSupportSheet: Bool = false
    @Published public var githubStarCount: Int?
    @Published public var hasStarredGitHub: Bool = false
    @Published public var starNudgeDismissed: Bool = false
    @Published public var autoCheckAppUpdates: Bool = false {
        didSet {
            persistNetworkConsent("consent_auto_check_app_updates_v1", enabled: autoCheckAppUpdates)
            outbound.setEnabled(autoCheckAppUpdates, for: .appUpdates)
        }
    }
    @Published public var autoRefreshCommunityFeeds: Bool = false {
        didSet {
            persistNetworkConsent("consent_auto_community_feeds_v1", enabled: autoRefreshCommunityFeeds)
            outbound.setEnabled(autoRefreshCommunityFeeds, for: .community)
        }
    }
    private let outbound = OutboundRequestCoordinator()
    @Published public var windowWidth: CGFloat = 1280
    @Published public var windowHeight: CGFloat = 800
    @Published public var toastMessage: String?
    @Published public var toastActionLabel: String?
    public var toastAction: (() -> Void)?
    private var toastTask: Task<Void, Never>?

    public var onAppearanceChanged: ((AppearanceMode) -> Void)?
    private weak var boundHost: PluginHost?
    private var isRestoringHostSettings = false
    private var themeChangeObserver: NSObjectProtocol?

    public init() {
        themeChangeObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let actualDark = NativeBrokerHub.shared.system.isDarkModeEnabled()
                self.systemDarkMode = actualDark
                if !self.isTogglingDarkMode && self.appearanceMode == .system {
                    self.onAppearanceChanged?(.system)
                }
            }
        }
    }

    /// 앱 시작 시 Vault `_host` 네임스페이스에서 테마·메모리 절약·AI 엔진 설정을 복원하고 이후 변경을 자동 영속 저장한다.
    public func bindHost(_ host: PluginHost) {
        boundHost = host
        outbound.setEnabled(host.autoUpdateEnabled, for: .moduleUpdates)
        host.onAutomaticUpdateConsentChanged = { [weak self] enabled in
            self?.outbound.setEnabled(enabled, for: .moduleUpdates)
        }
        isRestoringHostSettings = true
        defer { isRestoringHostSettings = false }

        if let rawTheme = try? host.vault.getKV(pluginID: "_host", key: "appearance_mode"),
           let mode = AppearanceMode(rawValue: rawTheme) {
            appearanceMode = mode
        }
        if let rawMem = try? host.vault.getKV(pluginID: "_host", key: "saving_memory") {
            savingMemory = (rawMem == "true")
        }
        if let rawAutoUpd = try? host.vault.getKV(pluginID: "_host", key: "consent_auto_check_app_updates_v1") {
            autoCheckAppUpdates = (rawAutoUpd == "true")
        }
        if let rawCommunity = try? host.vault.getKV(pluginID: "_host", key: "consent_auto_community_feeds_v1") {
            autoRefreshCommunityFeeds = (rawCommunity == "true")
        }
        if let rawRead = try? host.vault.getKV(pluginID: "_host", key: "read_announcement_ids") {
            readAnnouncementIDs = Set(rawRead.split(separator: ",").map(String.init))
        }
        if let rawDismissed = try? host.vault.getKV(pluginID: "_host", key: "dismissed_banner_ids") {
            dismissedBannerIDs = Set(rawDismissed.split(separator: ",").map(String.init))
        }
        if let rawStarred = try? host.vault.getKV(pluginID: "_host", key: "github_starred_v1") {
            hasStarredGitHub = (rawStarred == "true")
        }
        if let rawStarDismiss = try? host.vault.getKV(pluginID: "_host", key: "github_star_nudge_dismissed_v1") {
            starNudgeDismissed = (rawStarDismiss == "true")
        }
        marketplaceRegistryURL = host.loadRemoteRegistryURL()
    }

    public var unreadAnnouncementCount: Int {
        announcements.filter { !readAnnouncementIDs.contains($0.id) }.count
    }

    public var hasAvailableAppUpdate: Bool {
        if case .updateAvailable = updateState { return true }
        return false
    }

    public var activePinnedBanner: ModivAnnouncement? {
        announcements.first { $0.pinned && !dismissedBannerIDs.contains($0.id) }
    }

    public func markAnnouncementRead(_ id: String) {
        guard !readAnnouncementIDs.contains(id) else { return }
        readAnnouncementIDs.insert(id)
        persistHostKV("read_announcement_ids", readAnnouncementIDs.sorted().joined(separator: ","))
    }

    public func markAllAnnouncementsRead() {
        for item in announcements {
            readAnnouncementIDs.insert(item.id)
        }
        persistHostKV("read_announcement_ids", readAnnouncementIDs.sorted().joined(separator: ","))
    }

    public func dismissBanner(_ id: String) {
        dismissedBannerIDs.insert(id)
        readAnnouncementIDs.insert(id)
        persistHostKV("dismissed_banner_ids", dismissedBannerIDs.sorted().joined(separator: ","))
        persistHostKV("read_announcement_ids", readAnnouncementIDs.sorted().joined(separator: ","))
    }

    public var formattedStarCount: String? {
        guard let count = githubStarCount, count > 0 else { return nil }
        if count >= 1000 {
            return String(format: "%.1fk", Double(count) / 1000.0)
        }
        return "\(count)"
    }

    public func shouldShowStarNudge(installedCount: Int) -> Bool {
        installedCount >= 3 && !hasStarredGitHub && !starNudgeDismissed
    }

    public func openGitHubStar() {
        NSWorkspace.shared.open(ModivCommunityConfig.repoWebURL)
        hasStarredGitHub = true
        starNudgeDismissed = true
        persistHostKV("github_starred_v1", "true")
        persistHostKV("github_star_nudge_dismissed_v1", "true")
        showToast(t("star.thanks_toast"))
    }

    public func dismissStarNudge(starred: Bool = false) {
        if starred {
            hasStarredGitHub = true
            persistHostKV("github_starred_v1", "true")
        }
        starNudgeDismissed = true
        persistHostKV("github_star_nudge_dismissed_v1", "true")
    }

    public func refreshCommunityFeeds(checkUpdates: Bool = true, userInitiated: Bool = false) {
        outbound.run(scope: .community, userInitiated: userInitiated) { [weak self] in
            guard let self else { return }
            async let fetchedAnnouncements = ModivCommunityClient.shared.fetchAnnouncements()
            async let fetchedStars = ModivCommunityClient.shared.fetchGitHubStarCount()
            let announcements = await fetchedAnnouncements
            let stars = await fetchedStars
            guard !Task.isCancelled else { return }
            self.announcements = announcements
            if let stars { self.githubStarCount = stars }
        }
        if checkUpdates {
            outbound.run(scope: .appUpdates) { [weak self] in
                guard let self else { return }
                await self.checkForAppUpdate(userInitiated: false)
            }
        }
    }

    public func checkAutomaticModuleUpdates(host: PluginHost) {
        outbound.run(scope: .moduleUpdates) { [weak self, weak host] in
            guard let self, let host else { return }
            let updatedCount = await host.checkForUpdates(includeRemote: true)
            guard !Task.isCancelled, host.autoUpdateEnabled, updatedCount > 0 else { return }
            let applied = await host.updateAllPluginsAsync()
            guard !Task.isCancelled, host.autoUpdateEnabled, applied > 0 else { return }
            self.showToast(L10n.tf("shell.settings.auto_updated_fmt", lang: self.lang, applied))
        }
    }

    public func checkForAppUpdate(userInitiated: Bool) async {
        guard userInitiated || outbound.isEnabled(.appUpdates) else { return }
        updateState = .checking
        let res = await ModivCommunityClient.shared.checkLatestAppRelease()
        guard !Task.isCancelled else { return }
        switch res {
        case .success(let release):
            let current = ModivCommunityConfig.currentAppVersion
            if let release, ModivCommunityClient.isNewerVersion(release.version, than: current) {
                updateState = .updateAvailable(release)
                if userInitiated {
                    showToast(
                        L10n.tf("store.app_update.available", lang: lang, release.version),
                        actionLabel: t("store.app_update.open_settings")
                    ) { [weak self] in
                        self?.selectedTab = .settings
                    }
                }
            } else {
                updateState = .upToDate(current: current)
                if userInitiated {
                    showToast(L10n.tf("store.app_update.up_to_date", lang: lang, current))
                }
            }
        case .failure(let err):
            updateState = .failed(L10nErrorTables.message(err, lang: lang))
            if userInitiated {
                showToast(t("store.app_update.check_failed"))
            }
        }
    }

    public func downloadAndOpenUpdate(_ release: ModivAppReleaseInfo) {
        let live = Bundle.main.bundleURL
        guard ModivAppSelfUpdater.signedAcceptanceComplete,
              Bundle.main.bundleIdentifier == ModivIdentity.distribution,
              let team = ModivAppSelfUpdater.configuredTeamID(in: live) else {
            updateState = .failed(t("privacy.install_unavailable"))
            showToast(t("privacy.install_unavailable"))
            return
        }
        if case .downloading = updateState { return }
        updateState = .downloading(progress: 0)
        Task {
            do {
                let artifact = try await ModivCommunityClient.shared.downloadReleaseAsset(release)
                defer { try? FileManager.default.removeItem(at: artifact.localURL) }
                try await Task.detached {
                    _ = try UpdateArtifactStaging.stage(artifact, for: live, expectedVersion: release.version)
                    _ = try ModivAppSelfUpdater.inspectTrustedDistribution(at: live, expectedTeamID: team)
                }.value
                // Ask for graceful shutdown. The helper must independently acquire the daemon lease.
                DistributedNotificationCenter.default().postNotificationName(
                    CoreDaemonIPC.shutdownNotification, object: nil, userInfo: nil, deliverImmediately: true)
                try await Task.detached {
                    try ModivUpdateOrchestrator.launchHelper(live: live, expectedVersion: release.version)
                }.value
                NSApp.terminate(nil)
            } catch {
                let message = L10nErrorTables.message(error, lang: lang)
                updateState = .failed(message)
                showToast(L10n.tf("store.app_update.apply_failed", lang: lang, message))
            }
        }
    }

    public func openFeedback(
        kind: ModivFeedbackKind,
        moduleID: String? = nil,
        moduleName: String? = nil,
        moduleVersion: String? = nil,
        memoryMB: Double? = nil,
        prefillTitle: String? = nil,
        referenceApp: String? = nil,
        referenceURL: String? = nil,
        bodyText: String? = nil
    ) {
        let url = ModivFeedbackRouter.issueURL(
            kind: kind,
            moduleID: moduleID,
            moduleName: moduleName,
            moduleVersion: moduleVersion,
            memoryMB: memoryMB,
            prefillTitle: prefillTitle,
            referenceApp: referenceApp,
            referenceURL: referenceURL,
            bodyText: bodyText,
            lang: lang
        )
        NSWorkspace.shared.open(url)
        showToast(t("store.feedback.opened_github"))
    }

    private func persistNetworkConsent(_ key: String, enabled: Bool) {
        guard !isRestoringHostSettings, let host = boundHost else { return }
        do {
            try host.vault.setKV(pluginID: "_host", key: key, value: enabled ? "true" : "false")
        } catch {
            showToast(t("privacy.consent_save_failed"))
        }
    }

    private func persistHostKV(_ key: String, _ value: String) {
        guard !isRestoringHostSettings, let host = boundHost else { return }
        try? host.vault.setKV(pluginID: "_host", key: key, value: value)
    }

    public var toolbarTier: ToolbarTier {
        if windowWidth < 820 { return .compact }
        if windowWidth < 1060 { return .medium }
        return .wide
    }

    public func updateWindowSize(width: CGFloat, height: CGFloat) {
        let clampedW = max(320, width)
        let clampedH = max(320, height)
        if abs(windowWidth - clampedW) >= 1 {
            windowWidth = clampedW
        }
        if abs(windowHeight - clampedH) >= 1 {
            windowHeight = clampedH
        }
    }

    public var lang: ResolvedLanguage {
        language.resolved()
    }

    public func t(_ key: String) -> String {
        L10n.t(key, lang: lang)
    }

    public func toggleLanguage(host: PluginHost) {
        let next: AppLanguage = (lang == .ko) ? .en : .ko
        language = next
        host.setLanguage(next)
    }

    public func setLanguage(_ next: AppLanguage, host: PluginHost) {
        language = next
        host.setLanguage(next)
    }

    public var resolvedColorScheme: ColorScheme {
        switch appearanceMode {
        case .light: return .light
        case .dark: return .dark
        case .system:
            let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark ? .dark : .light
        }
    }

    public var nsAppearance: NSAppearance? {
        switch appearanceMode {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    public func toggleLightDark() {
        guard !isTogglingDarkMode else { return }
        isTogglingDarkMode = true
        appearanceMode = (resolvedColorScheme == .dark) ? .light : .dark
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            self?.isTogglingDarkMode = false
        }
    }

    /// macOS 시스템 다크모드 안전 전환: 전환 완료까지 버튼 잠금(로딩 표시)으로 연타 시 싱크 어긋남을 원천 차단한다.
    public func toggleSystemDarkMode() {
        guard !isTogglingDarkMode else { return }
        isTogglingDarkMode = true
        let currentOSDark = NativeBrokerHub.shared.system.isDarkModeEnabled()
        let targetDark = !currentOSDark

        Task { @MainActor [weak self] in
            await Task.detached(priority: .userInitiated) {
                _ = NativeBrokerHub.shared.system.toggle(key: "dark_mode", value: targetDark)
                // OS WindowServer가 실제로 AppleInterfaceStyle을 반영할 때까지 대기 (최대 600ms)
                for _ in 0..<12 {
                    if NativeBrokerHub.shared.system.isDarkModeEnabled() == targetDark {
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                // macOS 전환 애니메이션 안정화 대기
                try? await Task.sleep(for: .milliseconds(220))
            }.value

            guard let self else { return }
            let verifiedDark = NativeBrokerHub.shared.system.isDarkModeEnabled()
            self.systemDarkMode = verifiedDark
            self.appearanceMode = verifiedDark ? .dark : .light
            self.isTogglingDarkMode = false
        }
    }

    public func showToast(_ message: String, actionLabel: String? = nil, action: (() -> Void)? = nil) {
        toastTask?.cancel()
        toastMessage = message
        toastActionLabel = actionLabel
        toastAction = action
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                self?.toastMessage = nil
                self?.toastActionLabel = nil
                self?.toastAction = nil
            }
        }
    }

    public func dismissToast() {
        toastTask?.cancel()
        toastMessage = nil
        toastActionLabel = nil
        toastAction = nil
    }
}
