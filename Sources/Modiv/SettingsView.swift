import ModivBrokers
import ModivCore
import ServiceManagement
import SwiftUI

/// macOS Tahoe 감성의 비주얼 환경설정 스튜디오 — 라이브 테마 프리뷰 카드 · 2열 권한 그리드 · 0-Byte 관리.
struct SettingsView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @ObservedObject private var coreCtrl = CoreDaemonController.shared
    var availableWidth: CGFloat = 1040
    var onCopyPlain: (String) -> Void = { _ in }

    @State private var copiedTCC = false
    @State private var showUninstallConfirm = false
    @State private var uninstallPreview: SelfUninstallPreview?
    @State private var uninstallMessage: String?
    @State private var permissionStatuses: [TCCPermissionStatus] = PermissionCenter.shared.allStatuses()

    @Environment(\.colorScheme) private var scheme
    private let uninstaller = SelfUninstaller()
    private var isCompact: Bool { availableWidth < 700 }

    var body: some View {
        let hPad: CGFloat = availableWidth < 660 ? 14 : 24

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                // 1. 비주얼 테마 프리뷰 스테이지 (라이트 · 다크 · 시스템 미니 윈도우 카드)
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader(
                        icon: "paintbrush.fill",
                        tint: M.accent,
                        title: appState.t("settings.appearance_lang")
                    )

                    HStack(spacing: 12) {
                        ForEach(AppearanceMode.allCases, id: \.self) { mode in
                            themePreviewCard(mode: mode)
                        }
                    }

                    // 언어 + 메모리 절약 + 자동 실행 콤팩트 카드 그리드
                    LazyVGrid(
                        columns: isCompact
                            ? [GridItem(.flexible())]
                            : [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                        spacing: 12
                    ) {
                        // 10개국어 표시 언어 선택 카드
                        HStack(spacing: 12) {
                            iconBadge("globe", tint: M.categoryTint("입력"))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(appState.t("settings.language"))
                                    .font(M.Fonts.title)
                                    .foregroundStyle(M.ink)
                                Text(appState.t("settings.language_sub"))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                            }
                            Spacer(minLength: 4)
                            Menu {
                                Button {
                                    appState.setLanguage(.system, host: host)
                                } label: {
                                    if appState.language == .system {
                                        Label(AppLanguage.system.menuTitle(in: appState.lang), systemImage: "checkmark")
                                    } else {
                                        Text(AppLanguage.system.menuTitle(in: appState.lang))
                                    }
                                }
                                Divider()
                                ForEach(AppLanguage.selectableExplicit) { option in
                                    Button {
                                        appState.setLanguage(option, host: host)
                                    } label: {
                                        if appState.language == option {
                                            Label(option.menuTitle(in: appState.lang), systemImage: "checkmark")
                                        } else {
                                            Text(option.menuTitle(in: appState.lang))
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Text(appState.language == .system ? appState.t("settings.lang_system_auto") : appState.lang.nativeName)
                                        .font(M.Fonts.label)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(M.ink)
                                        .lineLimit(1)
                                    Glyph("chevron.up.chevron.down", 9.5)
                                        .foregroundStyle(M.sub)
                                }
                                .padding(.horizontal, 11)
                                .frame(height: 30)
                                .background(M.over, in: M.shape(9))
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                        }
                        .padding(14)
                        .elevatedCard(16)

                        // 메모리 절약 + 로그인 자동 실행 통합 카드
                        HStack(spacing: 12) {
                            iconBadge("leaf.fill", tint: M.ok)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(appState.t("settings.memory_saver"))
                                    .font(M.Fonts.title)
                                    .foregroundStyle(M.ink)
                                Text(appState.t("settings.memory_saver_sub"))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Button {
                                appState.savingMemory.toggle()
                            } label: {
                                ModivSwitch(isOn: appState.savingMemory)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(14)
                        .elevatedCard(16)
                    }
                }

                BrokerGrantsSettingsView(host: host, lang: appState.lang)

                // 2. 핵심 제어 2열 벤토 (단축키·메뉴바 | 자동 업데이트·자동 실행)
                LazyVGrid(
                    columns: isCompact
                        ? [GridItem(.flexible())]
                        : [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                    spacing: 12
                ) {
                    // 단축키 및 메뉴바 카드
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            iconBadge("command", tint: FlagshipPalette.indigo)
                            Text(appState.t("settings.shortcuts_menubar"))
                                .font(M.Fonts.title)
                                .foregroundStyle(M.ink)
                            Spacer()
                            if !host.pinnedMenuBarPluginIDs.isEmpty {
                                Action("xmark.circle", appState.t("shell.settings.unpin"), kind: .soft) {
                                    for id in host.pinnedMenuBarPluginIDs {
                                        host.toggleMenuBarPin(pluginID: id)
                                    }
                                }
                            }
                        }

                        compactMetricRow(
                            title: appState.t("shell.settings.palette_label"),
                            trailing: { KeyCap(label: "⌘K") }
                        )
                        compactMetricRow(
                            title: appState.t("shell.settings.pure_paste_label"),
                            trailing: { KeyCap(label: "⌥⏎") }
                        )
                        compactMetricRow(
                            title: appState.t("shell.settings.menubar_pinned_label"),
                            trailing: {
                                Text(host.pinnedMenuBarPluginIDs.isEmpty
                                     ? appState.t("shell.settings.none")
                                     : "\(host.pinnedMenuBarPluginIDs.count)/3")
                                    .font(M.Fonts.metric)
                                    .foregroundStyle(M.accent)
                            }
                        )
                    }
                    .padding(15)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .elevatedCard(16)

                    // 자동 업데이트 및 로그인 실행 카드 (앱 업데이트 확인·다운로드 전담)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            iconBadge("arrow.triangle.2.circlepath", tint: M.accent)
                            Text(appState.t("settings.updates_startup"))
                                .font(M.Fonts.title)
                                .foregroundStyle(M.ink)
                            Spacer()
                            StatusPill(label: "v\(ModivCommunityConfig.currentAppVersion)", tone: appState.hasAvailableAppUpdate ? .warn : .neutral)
                        }

                        // 앱 버전 · GitHub Releases 자동 업데이트 확인/다운로드 상태 행
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text(appState.t("community.app_update_title"))
                                        .font(M.Fonts.label)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(M.ink)
                                        .lineLimit(1)
                                    Text(appUpdateStatusLine)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(M.sub)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 4)
                                switch appState.updateState {
                                case .checking, .downloading:
                                    ProgressView().controlSize(.small)
                                case .updateAvailable(let rel):
                                    Primary(title: L10n.tf("community.update_download", lang: appState.lang, rel.version), icon: "arrow.down.circle") {
                                        appState.downloadAndOpenUpdate(rel)
                                    }
                                case .downloaded:
                                    Text(updateInstallationUnavailable)
                                        .font(.caption).foregroundStyle(.secondary)
                                default:
                                    Action("arrow.clockwise", appState.t("community.update_check"), kind: .soft) {
                                        runUpdateCheck()
                                    }
                                }
                            }

                            if case .updateAvailable(let rel) = appState.updateState, !rel.releaseNotes.isEmpty {
                                Text(rel.releaseNotes.prefix(200))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(M.sub)
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(M.card, in: M.shape(8))
                            }
                        }
                        .padding(10)
                        .background(M.over, in: M.shape(11))

                        compactMetricRow(
                            title: appState.t("settings.auto_check_app"),
                            trailing: {
                                Button {
                                    appState.autoCheckAppUpdates.toggle()
                                } label: {
                                    ModivSwitch(isOn: appState.autoCheckAppUpdates)
                                }
                                .buttonStyle(.plain)
                            }
                        )

                        compactMetricRow(
                            title: appState.t("privacy.auto_feeds"),
                            trailing: {
                                Button { appState.autoRefreshCommunityFeeds.toggle() } label: {
                                    ModivSwitch(isOn: appState.autoRefreshCommunityFeeds)
                                }
                                .buttonStyle(.plain)
                            }
                        )

                        compactMetricRow(
                            title: appState.t("settings.auto_update_modules"),
                            trailing: {
                                Button {
                                    if !host.setAutoUpdateEnabled(!host.autoUpdateEnabled) {
                                        appState.showToast(appState.t("privacy.consent_save_failed"))
                                    }
                                } label: {
                                    ModivSwitch(isOn: host.autoUpdateEnabled)
                                }
                                .buttonStyle(.plain)
                            }
                        )

                        Text(appState.t("privacy.network_disclosure"))
                            .font(.caption).foregroundStyle(.secondary)

                        compactMetricRow(
                            title: appState.t("settings.launch_at_login"),
                            trailing: {
                                HStack(spacing: 6) {
                                    if coreCtrl.loginItemRequiresApproval {
                                        Action("arrow.up.right", appState.t("shell.settings.approve"), kind: .soft) {
                                            SMAppService.openSystemSettingsLoginItems()
                                        }
                                    }
                                    Button {
                                        let next = !coreCtrl.isLoginItemEnabled
                                        let res = coreCtrl.setLoginItemEnabled(next)
                                        appState.showToast(localizedServiceMessage(res, isLoginItem: true, enabled: next))
                                    } label: {
                                        ModivSwitch(isOn: coreCtrl.isLoginItemEnabled)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        )

                        compactMetricRow(
                            title: appState.t("settings.core_daemon"),
                            trailing: {
                                HStack(spacing: 6) {
                                    if let daemon = coreCtrl.runningDaemonStatus {
                                        StatusPill(label: "PID \(daemon.pid)", tone: .ok)
                                    } else if coreCtrl.coreServiceRequiresApproval {
                                        Action("arrow.up.right", appState.t("shell.settings.approve"), kind: .soft) {
                                            SMAppService.openSystemSettingsLoginItems()
                                        }
                                    }
                                    Button {
                                        let next = !coreCtrl.isCoreServiceEnabled
                                        Task { @MainActor in
                                            let res = await coreCtrl.setCoreServiceEnabled(next, host: host)
                                            appState.showToast(localizedServiceMessage(res, isLoginItem: false, enabled: next))
                                        }
                                    } label: {
                                        ModivSwitch(isOn: coreCtrl.isCoreServiceEnabled)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        )

                        compactMetricRow(
                            title: appState.t("shell.settings.installed_modules_label"),
                            trailing: {
                                StatusPill(
                                    label: host.availableUpdates.isEmpty
                                        ? L10n.tf("shell.settings.modules_latest_fmt", lang: appState.lang, host.installedPlugins.count)
                                        : L10n.tf("shell.settings.modules_pending_fmt", lang: appState.lang, host.availableUpdates.count),
                                    tone: host.availableUpdates.isEmpty ? .ok : .accent
                                )
                            }
                        )
                    }
                    .padding(15)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .elevatedCard(16)
                }

                // 3. macOS 시스템 권한 2열 그리드 (한눈에 허용/미승인 판별)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        sectionHeader(
                            icon: "lock.shield.fill",
                            tint: M.ok,
                            title: appState.t("settings.permissions")
                        )
                        Spacer()
                        let grantedCount = permissionStatuses.filter(\.isGranted).count
                        StatusPill(
                            label: "\(grantedCount)/\(permissionStatuses.count)",
                            tone: grantedCount == permissionStatuses.count ? .ok : .accent
                        )
                        Action("wand.and.stars", appState.t("settings.setup_tutorial"), kind: .soft) {
                            appState.showPermissionOnboarding = true
                        }
                        Tool("arrow.clockwise", appState.t("common.refresh"), side: 26) {
                            permissionStatuses = PermissionCenter.shared.allStatuses()
                        }
                    }

                    LazyVGrid(
                        columns: isCompact
                            ? [GridItem(.flexible())]
                            : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                        spacing: 10
                    ) {
                        ForEach(permissionStatuses) { status in
                            Button {
                                PermissionCenter.shared.openSystemSettings(for: status.kind)
                            } label: {
                                HStack(spacing: 10) {
                                    Glyph(status.iconSymbol, 13.5)
                                        .foregroundStyle(status.isGranted ? M.ok : M.warn)
                                        .frame(width: 30, height: 30)
                                        .background((status.isGranted ? M.ok : M.warn).opacity(0.14), in: M.shape(9))

                                    VStack(alignment: .leading, spacing: 1.5) {
                                        Text(appState.t("shell.perm.\(status.kind.rawValue).title"))
                                            .font(M.Fonts.label)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(M.ink)
                                            .lineLimit(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text(appState.t("shell.perm.\(status.kind.rawValue).detail"))
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(M.sub)
                                            .lineLimit(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }

                                    Spacer(minLength: 4)

                                    Text(status.isGranted ? appState.t("shell.settings.perm_ok") : appState.t("shell.settings.perm_set"))
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(status.isGranted ? M.ok : M.warn)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background((status.isGranted ? M.ok : M.warn).opacity(0.13), in: Capsule())
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .elevatedCard(13)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // 4. 공지 · 피드백 · 오픈소스 커뮤니티 + 0-Byte 완전 제거
                LazyVGrid(
                    columns: isCompact
                        ? [GridItem(.flexible())]
                        : [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                    spacing: 12
                ) {
                    // Modiv 정보 · 오픈소스 카드 (단순·정돈)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            ModivMark(size: 26)
                                .frame(width: 30, height: 30)
                            Text("Modiv · Open Source")
                                .font(M.Fonts.title)
                                .foregroundStyle(M.ink)
                            Spacer()
                            StatusPill(label: "GPL-3.0 · v\(ModivCommunityConfig.currentAppVersion)", tone: .accent)
                        }

                        Text(appState.t("settings.community_card_desc"))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)

                        FlowChipLayout(spacing: 7, rowSpacing: 7) {
                            Action("lifepreserver", appState.t("support.title"), kind: .soft) {
                                appState.showSupportSheet = true
                            }
                            Action("bell", appState.t("community.announcements"), kind: .soft) {
                                appState.showAnnouncementsSheet = true
                            }
                            Action(
                                appState.hasStarredGitHub ? "star.fill" : "star",
                                appState.formattedStarCount.map { "Star (\($0))" } ?? "GitHub Star",
                                kind: appState.hasStarredGitHub ? .soft : .primary
                            ) {
                                appState.openGitHubStar()
                            }
                        }
                    }
                    .padding(15)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .elevatedCard(16)

                    // 0-Byte 안전 완전 제거
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            iconBadge("trash.slash", tint: M.danger)
                            Text(appState.t("settings.self_uninstall"))
                                .font(M.Fonts.title)
                                .foregroundStyle(M.ink)
                            Spacer()
                            StatusPill(label: appState.t("privacy.preview"), tone: .neutral)
                        }

                        Text(appState.t("privacy.remove_desc"))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)

                        Text(uninstaller.tccResetSnippet)
                            .font(M.Fonts.mono(10.5))
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(M.over, in: M.shape(9))

                        HStack(spacing: 8) {
                            Action(
                                copiedTCC ? "checkmark" : "doc.on.doc",
                                copiedTCC ? appState.t("common.copied") : appState.t("settings.copy_tcc"),
                                kind: .soft
                            ) {
                                onCopyPlain(uninstaller.tccResetSnippet)
                                copiedTCC = true
                            }
                            Action("magnifyingglass", appState.t("settings.dry_run_purge"), kind: .soft) {
                                uninstallPreview = uninstaller.preview(vaultRootURL: host.vault.rootURL)
                                uninstallMessage = nil
                            }
                            Action("trash", appState.t("settings.self_uninstall"), kind: .destructive) {
                                showUninstallConfirm = true
                            }
                        }

                        if let preview = uninstallPreview {
                            Text(preview.vaultExists
                                 ? (preview.vaultBytes.map { $0 > 0 ? L10n.tf("privacy.vault_bytes", lang: appState.lang, $0) : appState.t("privacy.vault_empty") } ?? appState.t("privacy.vault_unmeasured"))
                                 : appState.t("privacy.vault_notfound"))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                            Text(appState.t("privacy.unverified"))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                        }
                        if let uninstallMessage {
                            Text(uninstallMessage).font(M.Fonts.caption).foregroundStyle(M.danger)

                        }
                    }
                    .padding(15)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .elevatedCard(16)
                }
            }
            .padding(.horizontal, hPad)
            .padding(.top, 0)
            .padding(.bottom, 22)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .alert(appState.t("privacy.confirm"), isPresented: $showUninstallConfirm) {
            Button(appState.t("common.cancel"), role: .cancel) {}
            Button(appState.t("common.remove"), role: .destructive) {
                Task { @MainActor in
                    do {
                        try await SelfUninstallRunner.start(host: host)
                    } catch {
                        uninstallMessage = error.localizedDescription
                    }
                }
            }
        } message: {
            Text(appState.t("privacy.confirm_detail"))
        }
        .onAppear {
            if appState.marketplaceRegistryURL.isEmpty {
                appState.marketplaceRegistryURL = host.loadRemoteRegistryURL()
            }
            permissionStatuses = PermissionCenter.shared.allStatuses()
            coreCtrl.refreshServiceStatuses()
        }
    }

    // MARK: - Visual Theme Preview Card

    private func themePreviewCard(mode: AppearanceMode) -> some View {
        let selected = appState.appearanceMode == mode
        return Button {
            withAnimation(.easeOut(duration: 0.16)) {
                appState.appearanceMode = mode
            }
        } label: {
            VStack(spacing: 8) {
                // 미니 데스크탑 윈도우 프리뷰
                ZStack {
                    if mode == .system {
                        HStack(spacing: 0) {
                            miniDesktopCanvas(isDark: false)
                            miniDesktopCanvas(isDark: true)
                        }
                    } else {
                        miniDesktopCanvas(isDark: mode == .dark)
                    }
                }
                .frame(height: 68)
                .clipShape(M.shape(11))

                HStack(spacing: 5) {
                    if selected {
                        Glyph("checkmark.circle.fill", 12).foregroundStyle(M.accent)
                    }
                    Text(mode.label(lang: appState.lang))
                        .font(M.Fonts.label)
                        .fontWeight(selected ? .bold : .medium)
                        .foregroundStyle(selected ? M.accent : M.ink)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(
                selected ? M.accent.opacity(scheme == .dark ? 0.22 : 0.12) : M.card,
                in: M.shape(16)
            )
            .shadow(color: Color.black.opacity(scheme == .dark ? 0.16 : 0.05), radius: 8, y: 2)
            .contentShape(M.shape(16))
        }
        .buttonStyle(.plain)
    }

    private func miniDesktopCanvas(isDark: Bool) -> some View {
        let bg = isDark ? M.tint(0x0F1522) : M.tint(0xEEF3FA)
        let card = isDark ? M.tint(0x1D2840) : Color.white
        return ZStack(alignment: .topLeading) {
            bg
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 3) {
                    Circle().fill(M.danger.opacity(0.85)).frame(width: 5, height: 5)
                    Circle().fill(M.warn.opacity(0.85)).frame(width: 5, height: 5)
                    Circle().fill(M.ok.opacity(0.85)).frame(width: 5, height: 5)
                }
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 4).fill(M.primaryFill).frame(width: 24, height: 32)
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 4).fill(card).frame(height: 14)
                        RoundedRectangle(cornerRadius: 4).fill(card.opacity(0.8)).frame(height: 14)
                    }
                }
            }
            .padding(8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Helpers

    private func sectionHeader(icon: String, tint: Color, title: String) -> some View {
        HStack(spacing: 7) {
            Glyph(icon, 13).foregroundStyle(tint)
            Text(title)
                .font(.system(size: 14.5, weight: .bold))
                .foregroundStyle(M.ink)
        }
    }

    private func iconBadge(_ icon: String, tint: Color) -> some View {
        Glyph(icon, 13.5)
            .foregroundStyle(tint)
            .frame(width: 30, height: 30)
            .background(tint.opacity(0.14), in: M.shape(9))
    }

    private func compactMetricRow<T: View>(title: String, @ViewBuilder trailing: () -> T) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(M.Fonts.label)
                .foregroundStyle(M.sub)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            trailing()
        }
        .padding(.horizontal, 11)
        .frame(height: 36)
        .background(M.over, in: M.shape(10))
    }

    private var updateInstallationUnavailable: String {
        switch appState.lang {
        case .ko: return "자동 설치를 사용할 수 없습니다."
        case .en: return "Automatic installation is unavailable."
        case .ja: return "自動インストールを利用できません。"
        case .zhHans: return "自动安装不可用。"
        case .zhHant: return "自動安裝無法使用。"
        case .es: return "La instalación automática no está disponible."
        case .de: return "Die automatische Installation ist nicht verfügbar."
        case .fr: return "L’installation automatique est indisponible."
        case .ptBR: return "A instalação automática está indisponível."
        case .it: return "L’installazione automatica non è disponibile."
        }
    }

    private var appUpdateStatusLine: String {
        switch appState.updateState {
        case .idle:
            return L10n.tf("community.update_latest", lang: appState.lang, ModivCommunityConfig.currentAppVersion)
        case .checking:
            return appState.t("community.update_checking")
        case .upToDate(let cur):
            return L10n.tf("community.update_latest", lang: appState.lang, cur)
        case .updateAvailable(let rel):
            return L10n.tf("community.update_available", lang: appState.lang, rel.version)
        case .downloading:
            return appState.t("community.update_downloading")
        case .downloaded:
            return updateInstallationUnavailable
        case .failed(let msg):
            return msg
        }
    }

    private func runUpdateCheck() {
        Task { @MainActor in
            await appState.checkForAppUpdate(userInitiated: true)
            let cnt = await host.checkForUpdates(includeRemote: true)
            if cnt > 0 && host.autoUpdateEnabled {
                let applied = await host.updateAllPluginsAsync()
                appState.showToast(L10n.tf("shell.settings.auto_updated_fmt", lang: appState.lang, applied))
            } else if cnt > 0 {
                appState.showToast(L10n.tf("shell.settings.updates_avail_fmt", lang: appState.lang, cnt))
            }
        }
    }

    private func localizedServiceMessage(_ res: (ok: Bool, messageKo: String, messageEn: String), isLoginItem: Bool, enabled: Bool) -> String {
        let lang = appState.lang
        if lang == .ko { return res.messageKo }
        if lang == .en { return res.messageEn }
        if isLoginItem {
            if !res.ok { return res.messageEn }
            if !enabled { return appState.t("shell.settings.login_disabled") }
            return coreCtrl.loginItemRequiresApproval
                ? appState.t("shell.settings.login_needs_approval")
                : appState.t("shell.settings.login_enabled")
        } else {
            if !enabled { return appState.t("shell.settings.daemon_disabled") }
            if let daemon = coreCtrl.runningDaemonStatus {
                return L10n.tf("shell.settings.daemon_active_fmt", lang: lang, daemon.pid)
            }
            return coreCtrl.coreServiceRequiresApproval
                ? appState.t("shell.settings.daemon_needs_approval")
                : appState.t("shell.settings.daemon_failed")
        }
    }
}
