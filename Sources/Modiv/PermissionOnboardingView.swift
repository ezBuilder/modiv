import AppKit
import Combine
import ModivBrokers
import ModivCore
import SwiftUI

/// 첫 실행 시 26종 모든 플래그십이 사용하는 macOS 시스템 권한 9종을
/// 단계별 튜토리얼로 한 번에 설정할 수 있는 보더리스 글래스 온보딩 위저드.
struct PermissionOnboardingView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let onFinish: () -> Void

    @State private var step: Int
    @State private var statuses: [TCCPermissionStatus] = PermissionCenter.shared.allStatuses()
    @State private var requestingKind: TCCPermissionKind?

    private let pollTimer = Timer.publish(every: 1.2, on: .main, in: .common).autoconnect()

    init(host: PluginHost, appState: ModivAppState, initialStep: Int = 0, onFinish: @escaping () -> Void) {
        self.host = host
        self.appState = appState
        self.onFinish = onFinish
        _step = State(initialValue: initialStep)
    }

    private var coreStatuses: [TCCPermissionStatus] {
        statuses.filter { $0.kind.isCoreRecommended }
    }

    private var optionalStatuses: [TCCPermissionStatus] {
        statuses.filter { !$0.kind.isCoreRecommended }
    }

    private var grantedCount: Int {
        statuses.filter(\.isGranted).count
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                headerBar
                    .padding(.horizontal, 26)
                    .padding(.top, 22)
                    .padding(.bottom, 16)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        switch step {
                        case 0:
                            welcomeStep
                        case 1:
                            corePermissionsStep
                        case 2:
                            mediaAndPrivacyStep
                        default:
                            finishStep
                        }
                    }
                    .padding(.horizontal, 26)
                    .padding(.bottom, 18)
                }

                footerBar
                    .padding(.horizontal, 26)
                    .padding(.vertical, 16)
                    .background(M.over.opacity(0.65))
            }
            .frame(maxWidth: 740, maxHeight: 590)
            .background(M.canvas, in: M.shape(22))
            .shadow(color: Color.black.opacity(0.32), radius: 34, y: 16)
            .padding(24)
        }
        .onReceive(pollTimer) { _ in
            statuses = PermissionCenter.shared.allStatuses()
        }
        .onAppear {
            statuses = PermissionCenter.shared.allStatuses()
            restoreSavedStep()
        }
        .onChange(of: step) { _, newStep in
            try? host.vault.setKV(pluginID: "_host", key: "onboarding_permissions_step_v1", value: "\(newStep)")
        }
    }

    // MARK: - Header & Step Indicator

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ModivMark(size: 38)

                VStack(alignment: .leading, spacing: 2) {
                    Text(appState.t("onboarding.title"))
                        .font(M.Fonts.hero)
                        .foregroundStyle(M.ink)
                    Text(appState.t("onboarding.subtitle"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                }

                Spacer()

                StatusPill(
                    label: L10n.tf("shell.onboarding.granted_progress_fmt", lang: appState.lang, grantedCount, statuses.count),
                    icon: grantedCount == statuses.count ? "checkmark.seal.fill" : "lock.shield.fill",
                    tone: grantedCount == statuses.count ? .ok : .accent
                )
            }

            HStack(spacing: 6) {
                stepTab(0, appState.t("shell.onboarding.step0"))
                stepTab(1, appState.t("shell.onboarding.step1"))
                stepTab(2, appState.t("shell.onboarding.step2"))
                stepTab(3, appState.t("shell.onboarding.step3"))
            }
        }
    }

    private func stepTab(_ index: Int, _ label: String) -> some View {
        let active = step == index
        let passed = step > index
        return Button { step = index } label: {
            Text(label)
                .font(M.Fonts.caption)
                .fontWeight(.semibold)
                .foregroundStyle(active ? .white : (passed ? M.accent : M.sub))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(active ? M.primaryFill : M.over, in: M.shape(8))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Step 0: Welcome

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text(appState.t("shell.onboarding.why_title"))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Text(appState.t("shell.onboarding.why_body"))
                    .font(M.Fonts.body)
                    .foregroundStyle(M.sub)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(M.over, in: M.shape(14))

            HStack(spacing: 12) {
                summaryCard(
                    icon: "lock.shield.fill",
                    tint: M.ok,
                    title: appState.t("shell.onboarding.card1_title"),
                    subtitle: appState.t("shell.onboarding.card1_sub")
                )
                summaryCard(
                    icon: "bolt.fill",
                    tint: M.accent,
                    title: appState.t("shell.onboarding.card2_title"),
                    subtitle: appState.t("shell.onboarding.card2_sub")
                )
            }
        }
    }

    // MARK: - Step 1: Core 3 Permissions

    private var corePermissionsStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(appState.t("shell.onboarding.core_intro"))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)

            restartTipBanner

            ForEach(coreStatuses) { item in
                permissionCard(item)
            }
        }
    }

    // MARK: - Step 2: Media, Speech, Calendar, Full Disk (6)

    private var mediaAndPrivacyStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(appState.t("shell.onboarding.optional_intro"))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)

            restartTipBanner

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(optionalStatuses) { item in
                    permissionCard(item, compact: true)
                }
            }
        }
    }

    private var restartTipBanner: some View {
        HStack(spacing: 8) {
            Glyph("info.circle.fill", 13).foregroundStyle(M.accent)
            Text(appState.t("shell.onboarding.restart_tip"))
                .font(M.Fonts.caption)
                .foregroundStyle(M.ink)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(M.accent.opacity(0.11), in: M.shape(10))
    }

    // MARK: - Step 3: Finish

    private var finishStep: some View {
        VStack(alignment: .center, spacing: 14) {
            Glyph(grantedCount == statuses.count ? "checkmark.seal.fill" : "sparkles", 42)
                .foregroundStyle(M.accent)
                .padding(.top, 10)

            Text(appState.t("shell.onboarding.ready_title"))
                .font(M.Fonts.hero)
                .foregroundStyle(M.ink)

            if appState.pendingPermissionRestart {
                HStack(spacing: 8) {
                    Glyph("arrow.clockwise.circle.fill", 14).foregroundStyle(M.accent)
                    Text(appState.t("shell.onboarding.ready_restart_note"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.ink)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(M.accent.opacity(0.14), in: M.shape(11))
            }

            Text(L10n.tf("shell.onboarding.ready_summary_fmt", lang: appState.lang, statuses.count, grantedCount))
                .font(M.Fonts.body)
                .foregroundStyle(M.sub)
                .multilineTextAlignment(.center)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(statuses) { item in
                    HStack(spacing: 6) {
                        Glyph(item.isGranted ? "checkmark.circle.fill" : "clock", 11)
                            .foregroundStyle(item.isGranted ? M.ok : M.sub)
                        Text(appState.t("shell.perm.\(item.kind.rawValue).title"))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(M.over, in: M.shape(8))
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Reusable Permission Row Card

    private func permissionCard(_ item: TCCPermissionStatus, compact: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Glyph(item.iconSymbol, 14)
                    .foregroundStyle(item.isGranted ? M.ok : M.accent)
                    .frame(width: 30, height: 30)
                    .background((item.isGranted ? M.ok : M.accent).opacity(0.14), in: M.shape(8))

                VStack(alignment: .leading, spacing: 2) {
                    Text(appState.t("shell.perm.\(item.kind.rawValue).title"))
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(appState.t("shell.perm.\(item.kind.rawValue).used_by"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.accent)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                if item.isGranted {
                    StatusPill(label: appState.t("shell.onboarding.granted"), icon: "checkmark.circle.fill", tone: .ok)
                } else {
                    let isDenied = (item.state == .denied)
                    Action(
                        isDenied ? "gearshape.fill" : "hand.tap.fill",
                        requestingKind == item.kind
                            ? appState.t("shell.onboarding.requesting")
                            : (isDenied ? appState.t("shell.onboarding.open_settings") : appState.t("shell.onboarding.grant_request")),
                        kind: .primary
                    ) {
                        requestSingle(item)
                    }
                }
            }

            if !compact {
                HStack {
                    Text(appState.t("shell.perm.\(item.kind.rawValue).detail"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    Spacer()
                    if !item.isGranted {
                        Action("gearshape", appState.t("shell.onboarding.system_settings"), kind: .soft) {
                            PermissionCenter.shared.openSystemSettings(for: item.kind)
                        }
                    }
                }
            }
        }
        .padding(compact ? 12 : 14)
        .background(M.over, in: M.shape(13))
    }

    private func summaryCard(icon: String, tint: Color, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Glyph(icon, 15).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(M.Fonts.title).foregroundStyle(M.ink)
                Text(subtitle).font(M.Fonts.caption).foregroundStyle(M.sub)
            }
            Spacer()
        }
        .padding(14)
        .background(M.over, in: M.shape(13))
    }

    // MARK: - Footer Navigation

    private var footerBar: some View {
        HStack(spacing: 10) {
            Button {
                markOnboardingDone()
            } label: {
                Text(appState.t("shell.onboarding.skip"))
                    .font(M.Fonts.label)
                    .foregroundStyle(M.sub)
            }
            .buttonStyle(.plain)

            Spacer()

            if step > 0 {
                Action("chevron.left", appState.t("shell.onboarding.back"), kind: .soft) {
                    step = max(0, step - 1)
                }
            }

            if step < 3 {
                Action("chevron.right", appState.t("shell.onboarding.next"), kind: .primary) {
                    step = min(3, step + 1)
                }
            } else if appState.pendingPermissionRestart {
                Action("play.fill", appState.t("shell.onboarding.continue_no_restart"), kind: .soft) {
                    markOnboardingDone()
                }
                Action("arrow.clockwise.circle.fill", appState.t("shell.onboarding.relaunch_apply"), kind: .primary) {
                    markOnboardingDone()
                    Self.relaunchModivApp()
                }
            } else {
                Action("arrow.clockwise.circle", appState.t("shell.onboarding.relaunch_apply"), kind: .soft) {
                    markOnboardingDone()
                    Self.relaunchModivApp()
                }
                Action("checkmark.circle.fill", appState.t("shell.onboarding.start_modiv"), kind: .primary) {
                    markOnboardingDone()
                }
            }
        }
    }

    // MARK: - Actions

    private func requestSingle(_ item: TCCPermissionStatus) {
        requestingKind = item.kind
        if item.kind.requiresAppRestart {
            appState.pendingPermissionRestart = true
        }
        Task { @MainActor in
            let next = await PermissionCenter.shared.request(item.kind, prompt: true)
            statuses = PermissionCenter.shared.allStatuses()
            requestingKind = nil
            if next != .granted {
                appState.showToast(
                    L10n.tf("shell.onboarding.toast_enable_fmt", lang: appState.lang, appState.t("shell.perm.\(item.kind.rawValue).title"))
                )
            }
        }
    }

    private func restoreSavedStep() {
        let savedStr = (try? host.vault.getKV(pluginID: "_host", key: "onboarding_permissions_step_v1")) ?? ""
        if let saved = Int(savedStr), (0...3).contains(saved) {
            // macOS '종료 및 다시 열기' 후 복귀 시, 현재 단계 권한이 모두 허용되었으면 자동으로 다음 단계로 진급
            if saved == 1 && coreStatuses.allSatisfy(\.isGranted) {
                step = 2
            } else if saved == 2 && statuses.allSatisfy(\.isGranted) {
                step = 3
            } else {
                step = saved
            }
        }
    }

    private func markOnboardingDone() {
        try? host.vault.setKV(pluginID: "_host", key: "onboarding_permissions_done_v1", value: "true")
        try? host.vault.setKV(pluginID: "_host", key: "onboarding_permissions_step_v1", value: "0")
        onFinish()
    }

    static func relaunchModivApp() {
        let bundleURL = Bundle.main.bundleURL
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-n", bundleURL.path]
        try? task.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            NSApp.terminate(nil)
        }
    }
}

/// 각 플래그십 스튜디오 상단에 미승인 필수 권한 또는 재시작 필요 상태를 자동 표시하는 통합 배너.
struct ModulePermissionBanner: View {
    let manifest: ModivManifest
    @ObservedObject var appState: ModivAppState

    @State private var missing: [TCCPermissionStatus] = []
    private let pollTimer = Timer.publish(every: 2.0, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if appState.pendingPermissionRestart {
                HStack(spacing: 10) {
                    Glyph("arrow.clockwise.circle.fill", 14).foregroundStyle(M.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(appState.t("shell.onboarding.banner_restart_title"))
                            .font(M.Fonts.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(M.ink)
                        Text(appState.t("shell.onboarding.banner_restart_sub"))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                    }
                    Spacer()
                    Action("arrow.clockwise", appState.t("shell.onboarding.banner_relaunch_now"), kind: .primary) {
                        PermissionOnboardingView.relaunchModivApp()
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(M.accent.opacity(0.13), in: M.shape(13))
            } else if !missing.isEmpty {
                HStack(spacing: 10) {
                    Glyph("exclamationmark.shield.fill", 14).foregroundStyle(M.warn)
                    VStack(alignment: .leading, spacing: 1) {
                        let names = missing.map { appState.t("shell.perm.\($0.kind.rawValue).title") }.joined(separator: " · ")
                        Text(L10n.tf("shell.onboarding.banner_needed_fmt", lang: appState.lang, names))
                            .font(M.Fonts.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(M.ink)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(appState.t("shell.onboarding.banner_needed_sub"))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if let first = missing.first {
                        Action(
                            first.state == .denied ? "gearshape.fill" : "hand.tap.fill",
                            first.state == .denied ? appState.t("shell.onboarding.open_settings") : appState.t("shell.onboarding.grant"),
                            kind: .primary
                        ) {
                            if first.kind.requiresAppRestart {
                                appState.pendingPermissionRestart = true
                            }
                            Task { @MainActor in
                                _ = await PermissionCenter.shared.request(first.kind, prompt: true)
                                refreshMissing()
                            }
                        }
                    }
                    Action("wand.and.stars", appState.t("shell.onboarding.setup_guide"), kind: .soft) {
                        appState.showPermissionOnboarding = true
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(M.warn.opacity(0.13), in: M.shape(13))
            }
        }
        .onAppear { refreshMissing() }
        .onChange(of: manifest.id) { _, _ in refreshMissing() }
        .onReceive(pollTimer) { _ in
            guard !missing.isEmpty || appState.pendingPermissionRestart else { return }
            refreshMissing()
        }
    }

    private func refreshMissing() {
        let kinds = Self.requiredPermissions(for: manifest)
        missing = kinds
            .map { PermissionCenter.shared.status(for: $0) }
            .filter { !$0.isGranted }
    }

    private static func requiredPermissions(for manifest: ModivManifest) -> [TCCPermissionKind] {
        var result: [TCCPermissionKind] = []
        func add(_ k: TCCPermissionKind) {
            if !result.contains(k) { result.append(k) }
        }
        for cap in manifest.capabilities {
            switch cap {
            case .windowAccessibility: add(.accessibility)
            case .inputEventTap: add(.inputMonitoring)
            case .screenCapture, .screenColorPick: add(.screenRecording)
            case .audioProcessTap: add(.audioCapture)
            case .calendarRead: add(.calendar)
            case .cameraEphemeralPreview: add(.camera)
            default: break
            }
        }
        if manifest.id == FlagshipCatalog.voiceNoteID {
            add(.microphone)
            add(.speechRecognition)
        }
        return result
    }
}
