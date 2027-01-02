import AppKit
import ModivBrokers
import ModivCore
import SwiftUI
@preconcurrency import UserNotifications

@main struct ModivEntry {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if args.count > 1 && args[1] == "--restore-menubar" {
            let configJSON: String? = (try? PluginHost(autoRestore: false))
                .flatMap { try? $0.vault.getKV(pluginID: FlagshipCatalog.shelfID, key: "menubar_config_json") }
            let result = MenuBarManagerBroker.restoreAllFromSavedLedgerSync(configJSON: configJSON)
            if result.succeeded {
                print("Modiv: restored \(result.restoredOwners.count) hidden menu bar icon(s).")
                exit(0)
            } else {
                fputs("Modiv: menu bar restore failed (\(result.remainingLedgerOwners.count) remaining).\n", stderr)
                exit(1)
            }
        }
        if args.count > 1 && args[1] == "--core-daemon" {
            let app = NSApplication.shared
            let daemon = ModivCoreDaemonDelegate()
            app.setActivationPolicy(.prohibited)
            app.delegate = daemon
            withExtendedLifetime(daemon) { app.run() }
            return
        }
        if args.count > 1 && ["--smoke", "--screens", "--shell-screens", "--studio-screens", "--icon", "--ram-check", "--live-capture", "--github-showcase", "--menubar-verify", "--notch-verify", "--interaction-verify", "--drag-verify", "--cli"].contains(args[1]) {
            do {
                try Diagnostics.run(args)
            } catch {
                fputs("Modiv 진단 실패: \(error)\n", stderr)
                exit(1)
            }
            return
        }

        let app = NSApplication.shared
        let delegate = ModivAppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor final class ModivAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var host: PluginHost!
    private let appState = ModivAppState()
    private let systemBroker = SystemBroker()
    private var statusItem: ModivStatusItem?
    private let popoverController = MenuBarPopoverController()
    private let paletteController = CommandPaletteController()
    private var hubWindow: NSWindow?
    private var titlebarController: ModivTitlebarController?
    private var keyMonitor: Any?
    private var tickTimer: Timer?
    private var updateCheckTimer: Timer?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var sigTermSource: DispatchSourceSignal?
    private var sigIntSource: DispatchSourceSignal?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            host = try PluginHost(autoRestore: false)
            // 앱 시작 시 현재 번들 경로에 남은 고아 코어 데몬을 먼저 정리해 중복/잔류를 방지
            _ = CoreDaemonController.shared.cleanupOrphanDaemonsOnLaunch()
            CoreDaemonController.shared.refreshServiceStatuses()
            FlagshipStudioRouter.shared.isCoreDelegatedToDaemon = CoreDaemonController.shared.isCoreDaemonAlive
            FlagshipStudioRouter.shared.wireHost(host)
            host.vault.onDidWriteKV = { pluginID, key in
                Task { @MainActor in
                    // Coalesce built-in lifecycle writes with the router's full sync.
                    let lifecycle = FlagshipCatalog.isFlagship(pluginID)
                        && (key == "state" || key == "installed_version" || key == "installed_sha256")
                    CoreDaemonController.shared.scheduleSyncNotification(pluginID: lifecycle ? "_all" : pluginID)
                }
            }
            // 대시보드·커맨드 팔레트·스튜디오·팝오버 어디서 잠자기 방지를 켜고 꺼도 100% Vault 영속 저장
            let vaultRef = host.vault
            PowerBroker.shared.onPersistKeepAwake = { enabled, untilEpoch, allowDisp in
                let val = enabled ? "true" : "false"
                let disp = allowDisp ? "true" : "false"
                try? vaultRef.setKV(pluginID: "_host", key: "keep_awake_enabled", value: val)
                try? vaultRef.setKV(pluginID: "_host", key: "keep_awake_until_epoch", value: "\(untilEpoch)")
                try? vaultRef.setKV(pluginID: "_host", key: "keep_awake_allow_display_sleep", value: disp)
                try? vaultRef.setKV(pluginID: FlagshipCatalog.powerID, key: "keep_awake_enabled", value: val)
                try? vaultRef.setKV(pluginID: FlagshipCatalog.powerID, key: "keep_awake_until_epoch", value: "\(untilEpoch)")
                try? vaultRef.setKV(pluginID: FlagshipCatalog.powerID, key: "keep_awake_allow_display_sleep", value: disp)
            }
            host.onSystemToggle = { [weak self] key, enabled in
                _ = self?.systemBroker.handleSystemToggle(key: key, enabled: enabled)
            }
            host.onCopyToClipboard = { text in
                ClipboardProBroker.shared.copyPlainString(text)
            }
            host.onPlaySound = { soundName in
                if let snd = NSSound(named: NSSound.Name(soundName)) {
                    snd.stop()
                    snd.play()
                } else {
                    NSSound.beep()
                }
            }
            host.onNotify = { [weak self] title, message in
                if let snd = NSSound(named: NSSound.Name("Glass")) {
                    snd.stop()
                    snd.play()
                }
                self?.appState.showToast("\(title) · \(message)")
                self?.deliverMacNotification(title: title, body: message)
            }
            host.restoreOrBootstrap()
            // modiv.power 미설치 상태에서도 대시보드/팔레트에서 켠 잠자기 방지를 재시작 후 즉시 자동 복원
            if !FlagshipStudioRouter.shared.isCoreDelegatedToDaemon,
               !PowerBroker.shared.isKeepAwakeActive(),
               (try? host.vault.getKV(pluginID: "_host", key: "keep_awake_enabled")) == "true" {
                let untilEpoch = (try? host.vault.getKV(pluginID: "_host", key: "keep_awake_until_epoch")).flatMap(Int.init) ?? 0
                let allowDisp = (try? host.vault.getKV(pluginID: "_host", key: "keep_awake_allow_display_sleep")) == "true"
                if untilEpoch == 0 {
                    _ = PowerBroker.shared.setKeepAwake(enabled: true, durationMinutes: 0, allowDisplaySleep: allowDisp, persist: false)
                } else {
                    let remSec = Double(untilEpoch) - Date().timeIntervalSince1970
                    if remSec > 30 {
                        _ = PowerBroker.shared.setKeepAwake(enabled: true, durationMinutes: max(1, Int(ceil(remSec / 60.0))), allowDisplaySleep: allowDisp, persist: false)
                    }
                }
            }
            appState.bindHost(host)
            appState.language = host.language
            host.setLanguage(appState.language)
            applyAppearance(appState.appearanceMode)
            host.refreshMenuBarBadge()
            CoreDaemonController.shared.reconcileOnUILaunch(host: host)
            _ = MenuBarManagerBroker.shared.reconcileNativeSwitchesOnLaunch(
                isDaemonOwner: !FlagshipStudioRouter.shared.isCoreDelegatedToDaemon
            )
            installTerminationSignalHandlers()
            let runningVersion = ModivCommunityConfig.currentAppVersion
            let prevVersion = try? host.vault.getKV(pluginID: "_host", key: "last_launched_app_version")
            try? host.vault.setKV(pluginID: "_host", key: "last_launched_app_version", value: runningVersion)
            if let prevVersion, !prevVersion.isEmpty,
               ModivCommunityClient.isNewerVersion(runningVersion, than: prevVersion) {
                appState.showToast(
                    L10n.tf("shell.hub.app_updated_fmt", lang: appState.lang, runningVersion, prevVersion)
                )
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let updatedCount = await self.host.checkForUpdates(includeRemote: true)
                if updatedCount > 0 && self.host.autoUpdateEnabled {
                    let applied = await self.host.updateAllPluginsAsync()
                    if applied > 0 {
                        self.appState.showToast(
                            L10n.tf("shell.settings.auto_updated_fmt", lang: self.appState.lang, applied)
                        )
                    }
                }
            }
        } catch {
            fputs("PluginHost 초기화 실패: \(error)\n", stderr)
            NSApp.terminate(nil)
            return
        }

        appState.onAppearanceChanged = { [weak self] mode in
            self?.applyAppearance(mode)
        }
        appState.onUpdateStateChanged = { [weak self] state in
            guard let self else { return }
            if case .updateAvailable(let rel) = state {
                self.statusItem?.setUpdateAvailable(rel.version, lang: self.appState.lang)
            } else {
                self.statusItem?.setUpdateAvailable(nil, lang: self.appState.lang)
            }
        }

        statusItem = ModivStatusItem(target: self, action: #selector(handleStatusClick(_:)))
        startPeriodicAppUpdateChecks()

        QuickSurfaceRouter.shared.configure(
            host: host,
            appState: appState,
            onOpenMainHub: { [weak self] pluginID in
                guard let self else { return }
                if let pluginID {
                    self.appState.activePluginID = pluginID
                    self.openHub(tab: .modules)
                } else {
                    self.openHub(tab: .home)
                }
            },
            onTogglePalette: { [weak self] _ in
                self?.togglePalette()
            },
            onToggleStatusBarPopover: { [weak self] in
                guard let self, let button = self.statusItem?.item.button else { return }
                self.popoverController.toggle(
                    at: button,
                    host: self.host,
                    appState: self.appState,
                    onCopyPlain: { text in ClipboardProBroker.shared.copyPlainString(text) },
                    onOpenHub: { [weak self] in self?.openHub(tab: .modules) },
                    onOpenPalette: { [weak self] in self?.togglePalette() },
                    onOpenSettings: { [weak self] in self?.openHub(tab: .settings) }
                )
            }
        )

        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.host.tickTimers()
                self.statusItem?.update(badge: self.host.activeMenuBarBadge)
            }
        }
        // Apple Silicon E-코어 타이머 병합(전력·CPU 절감)
        timer.tolerance = 0.35
        tickTimer = timer

        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.reclaimIdleMemory(releaseWindow: false)
            }
        }
        pressure.resume()
        memoryPressureSource = pressure

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "k" {
                self.togglePalette()
                return nil
            }
            return event
        }

        let onboardingDone = (try? host.vault.getKV(pluginID: "_host", key: "onboarding_permissions_done_v1")) == "true"
        let allGranted = PermissionCenter.shared.allStatuses().allSatisfy(\.isGranted)
        if allGranted && !onboardingDone {
            try? host.vault.setKV(pluginID: "_host", key: "onboarding_permissions_done_v1", value: "true")
        } else if !onboardingDone {
            appState.showPermissionOnboarding = true
        }

        openHub(tab: .home)
    }

    func applicationWillTerminate(_ notification: Notification) {
        tickTimer?.invalidate()
        tickTimer = nil
        updateCheckTimer?.invalidate()
        updateCheckTimer = nil
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
        sigTermSource?.cancel()
        sigTermSource = nil
        sigIntSource?.cancel()
        sigIntSource = nil
        host?.flushPendingStateWrites()
        // 앱 종료(상태바 종료·Cmd-Q·SIGTERM) 시 Modiv가 띄운 코어 데몬·에이전트·후킹을 모두 함께 내린다.
        CoreDaemonController.shared.shutdownAllOwnedServicesSync()
        _ = MenuBarManagerBroker.shared.restoreAllNativeSwitchesSync()
        FlagshipStudioRouter.shared.isCoreDelegatedToDaemon = false
        FlagshipStudioRouter.shared.teardownAll()
        WindowBroker.shared.unstashAll()
        ClipboardProBroker.shared.stopMonitoring()
        systemBroker.releaseAll()
        QuickSurfaceRouter.shared.teardown()
        OverlayPanelManager.shared.hideAll()
        DemandDrivenScheduler.shared.suspendAll()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        statusItem?.remove()
    }

    private func startPeriodicAppUpdateChecks() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.appState.autoCheckAppUpdates || ModivCommunityConfig.isLocalTestFeedEnabled {
                await self.appState.checkForAppUpdate(userInitiated: false)
                if ProcessInfo.processInfo.environment["MODIV_AUTO_TRIGGER_UPDATE"] == "1",
                   let rel = self.appState.availableUpdateRelease {
                    self.appState.downloadAndOpenUpdate(rel)
                }
            }
        }

        let jitter = ModivCommunityClient.deterministicCheckJitterSeconds(
            seed: ModivDaemonLifecycle.currentBundlePath
        )
        let interval: TimeInterval = 6 * 3600 + jitter
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.appState.autoCheckAppUpdates else { return }
                await self.appState.checkForAppUpdate(userInitiated: false)
            }
        }
        timer.tolerance = 300
        updateCheckTimer = timer
    }

    private func installTerminationSignalHandlers() {
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)
        let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSrc.setEventHandler { NSApp.terminate(nil) }
        termSrc.resume()
        sigTermSource = termSrc

        let intSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSrc.setEventHandler { NSApp.terminate(nil) }
        intSrc.resume()
        sigIntSource = intSrc
    }

    @objc private func handleStatusClick(_ sender: Any?) {
        guard let button = statusItem?.item.button else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            if let rel = appState.availableUpdateRelease {
                menu.addItem(
                    withTitle: L10n.tf("shell.menubar.install_update_fmt", lang: appState.lang, rel.version),
                    action: #selector(menuInstallUpdate),
                    keyEquivalent: ""
                )
                menu.addItem(NSMenuItem.separator())
            }
            menu.addItem(withTitle: L10n.t("menubar.hub.ring", lang: appState.lang), action: #selector(menuOpenRing), keyEquivalent: "")
            menu.addItem(withTitle: L10n.t("menubar.hub.pane", lang: appState.lang), action: #selector(menuOpenPane), keyEquivalent: "")
            menu.addItem(withTitle: L10n.t("menubar.hub.deck", lang: appState.lang), action: #selector(menuOpenDeck), keyEquivalent: "")
            menu.addItem(NSMenuItem.separator())
            menu.addItem(withTitle: appState.t("shell.menubar.open_hub"), action: #selector(menuOpenHub), keyEquivalent: "")
            menu.addItem(withTitle: appState.t("shell.menubar.open_palette"), action: #selector(menuOpenPalette), keyEquivalent: "k")
            menu.addItem(NSMenuItem.separator())
            menu.addItem(withTitle: appState.t("shell.menubar.quit"), action: #selector(menuQuit), keyEquivalent: "q")
            for item in menu.items { item.target = self }
            statusItem?.item.menu = menu
            button.performClick(nil)
            statusItem?.item.menu = nil
            return
        }
        popoverController.toggle(
            at: button,
            host: host,
            appState: appState,
            onCopyPlain: { text in ClipboardProBroker.shared.copyPlainString(text) },
            onOpenHub: { [weak self] in self?.openHub(tab: .modules) },
            onOpenPalette: { [weak self] in self?.togglePalette() },
            onOpenSettings: { [weak self] in self?.openHub(tab: .settings) }
        )
    }

    @objc private func menuInstallUpdate() {
        if let rel = appState.availableUpdateRelease {
            appState.downloadAndOpenUpdate(rel)
        }
    }
    @objc private func menuOpenRing() { QuickSurfaceRouter.shared.open(.actionRing(urls: nil)) }
    @objc private func menuOpenPane() { QuickSurfaceRouter.shared.open(.hubPane(focusedSuit: nil)) }
    @objc private func menuOpenDeck() { QuickSurfaceRouter.shared.open(.hubDeck(frontSuit: nil, spread: false)) }
    @objc private func menuOpenHub() { openHub(tab: .modules) }
    @objc private func menuOpenPalette() { togglePalette() }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    private func togglePalette() {
        paletteController.toggle(
            host: host,
            appState: appState,
            onCopyPlain: { text in ClipboardProBroker.shared.copyPlainString(text) }
        )
    }

    private func openHub(tab: HubTab) {
        appState.selectedTab = tab
        if hubWindow == nil {
            let maxSize = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
            let size = CGSize(width: min(1280, maxSize.width - 32), height: min(800, maxSize.height - 40))
            let w = NSWindow(
                contentRect: CGRect(origin: .zero, size: size),
                styleMask: [.titled, .miniaturizable, .resizable, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.title = "Modiv"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.titlebarSeparatorStyle = .none
            w.tabbingMode = .disallowed
            w.minSize = CGSize(width: 640, height: 480)
            w.backgroundColor = NSColor(M.ground)
            w.center()
            appState.updateWindowSize(width: size.width, height: size.height)

            let toolbarCtrl = ModivTitlebarController(
                host: host,
                appState: appState,
                onOpenPalette: { [weak self] in self?.togglePalette() }
            )
            toolbarCtrl.attach(to: w)
            titlebarController = toolbarCtrl

            let root = HubView(
                host: host,
                appState: appState,
                embedTopBar: false,
                onCopyPlain: { text in ClipboardProBroker.shared.copyPlainString(text) },
                onOpenPalette: { [weak self] in self?.togglePalette() }
            )
            let hosting = NSHostingView(rootView: root)
            hosting.sizingOptions = []
            hosting.safeAreaRegions = []
            w.contentView = hosting
            w.appearance = appState.nsAppearance
            hubWindow = w
        }

        NSApp.setActivationPolicy(.regular)
        hubWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidResize(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w === hubWindow else { return }
        let s = w.contentView?.bounds.size ?? w.contentLayoutRect.size
        appState.updateWindowSize(width: s.width, height: s.height)
        titlebarController?.syncLayoutIfNeeded()
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w === hubWindow else { return }
        reclaimIdleMemory(releaseWindow: true)
        NSApp.setActivationPolicy(.accessory)
    }

    func windowDidMiniaturize(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w === hubWindow else { return }
        reclaimIdleMemory(releaseWindow: false)
    }

    private func reclaimIdleMemory(releaseWindow: Bool) {
        DemandDrivenScheduler.shared.setActiveForegroundOwner(nil)
        AppArtwork.shared.purge()
        Wallpaper.discard()
        // Keep QuickSurfaceRouter global shortcuts & ActionRing event tap alive when main Hub closes;
        // only dismiss any currently visible transient overlays.
        ActionRingController.shared.dismiss()
        MenuBarHubPanelController.shared.dismiss()
        OverlayPanelManager.shared.hideAll()
        host?.reclaimIdleMemory()
        if releaseWindow {
            hubWindow?.contentView = nil
            hubWindow = nil
            titlebarController = nil
        }
    }

    private func applyAppearance(_ mode: AppearanceMode) {
        let appearance = appState.nsAppearance
        NSApp.appearance = appearance
        hubWindow?.appearance = appearance
    }

    private func deliverMacNotification(title: String, body: String) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(req)
        }
    }
}
