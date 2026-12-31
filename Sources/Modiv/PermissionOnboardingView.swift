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

    @State private var step: Int = 0
    @State private var statuses: [TCCPermissionStatus] = PermissionCenter.shared.allStatuses()
    @State private var requestingKind: TCCPermissionKind?

    private let pollTimer = Timer.publish(every: 1.2, on: .main, in: .common).autoconnect()
    private var isKo: Bool { appState.lang == .ko }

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
                    label: isKo ? "\(grantedCount) / \(statuses.count) 허용됨" : "\(grantedCount) / \(statuses.count) Granted",
                    icon: grantedCount == statuses.count ? "checkmark.seal.fill" : "lock.shield.fill",
                    tone: grantedCount == statuses.count ? .ok : .accent
                )
            }

            HStack(spacing: 6) {
                stepTab(0, isKo ? "1. 시작" : "1. Welcome")
                stepTab(1, isKo ? "2. 핵심 제어 (3)" : "2. Core (3)")
                stepTab(2, isKo ? "3. 미디어 · 음성 · 디스크 (6)" : "3. Media & System (6)")
                stepTab(3, isKo ? "4. 완료" : "4. Ready")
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
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(active ? M.primaryFill : M.over, in: M.shape(8))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Step 0: Welcome

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text(isKo ? "왜 처음에 한 번 설정하나요?" : "Why configure permissions once?")
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Text(isKo
                     ? "Modiv는 상주 데몬 없이 macOS 네이티브 API로 직접 동작합니다. 모듈을 설치할 때마다 시스템 설정을 여는 번거로움을 없애기 위해, 지금 한 번에 원하는 권한을 켜고 바로 시작할 수 있습니다."
                     : "Modiv runs natively on macOS APIs with zero background daemons. Configure the permissions you want once now so you never get interrupted while installing or switching studios.")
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
                    title: isKo ? "100% 온디바이스" : "100% On-Device",
                    subtitle: isKo ? "클라우드 전송 0 B · 모든 데이터 단일 로컬 볼트 격리" : "Zero cloud uploads · Isolated local vault"
                )
                summaryCard(
                    icon: "bolt.fill",
                    tint: M.accent,
                    title: isKo ? "실시간 자동 감지" : "Live Status Sync",
                    subtitle: isKo ? "시스템 설정에서 스위치를 켜면 즉시 허용됨으로 반영됩니다" : "Toggles reflect live as soon as enabled"
                )
            }
        }
    }

    // MARK: - Step 1: Core 3 Permissions

    private var corePermissionsStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isKo ? "대부분의 핵심 플래그십(창 관리 · MX 마우스 · 한영 · 캡처 · 팝업 액션)을 위한 3대 권한입니다." : "Core 3 permissions powering Window Studio, MX Mouse, Input, Capture & Pop Actions.")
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
            Text(isKo ? "오디오 믹서 · 미팅 · 웹캠 거울 · 온디바이스 음성 · 클리너용 선택 권한입니다. 각 항목의 버튼을 누르면 허용 팝업 또는 시스템 설정이 바로 열립니다." : "Optional permissions for Audio Mixer, Calendar, Mirror, VoiceNote & Deep Cleaner. Click each button to prompt or open System Settings.")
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
            Text(isKo
                 ? "macOS '종료 및 다시 열기' 팝업에서는 '나중에'를 누르고 권한을 모두 켠 뒤 마지막에 한 번만 재시작하세요. (중간에 재시작해도 현재 단계부터 이어집니다)"
                 : "Click 'Later' on macOS 'Quit & Reopen' prompts, enable all permissions, then relaunch once at the end. (If reopened mid-way, this wizard resumes your exact step.)")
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

            Text(isKo ? "준비되었습니다" : "You're All Set")
                .font(M.Fonts.hero)
                .foregroundStyle(M.ink)

            if appState.pendingPermissionRestart {
                HStack(spacing: 8) {
                    Glyph("arrow.clockwise.circle.fill", 14).foregroundStyle(M.accent)
                    Text(isKo
                         ? "방금 변경한 화면 녹화 · 입력 모니터링 · 전체 디스크 권한은 앱을 한 번 재시작해야 모든 모듈에 즉시 적용됩니다."
                         : "Permissions you just enabled (Screen Recording, Input Monitoring, or Full Disk) require one quick relaunch to take effect.")
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.ink)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(M.accent.opacity(0.14), in: M.shape(11))
            }

            Text(isKo
                 ? "현재 \(statuses.count)종 중 \(grantedCount)종의 시스템 권한이 허용되었습니다.\n나머지 권한은 나중에 [설정 > macOS 시스템 권한]에서 언제든 다시 열 수 있습니다."
                 : "\(grantedCount) of \(statuses.count) system permissions are granted.\nYou can revisit this tutorial anytime in Settings.")
                .font(M.Fonts.body)
                .foregroundStyle(M.sub)
                .multilineTextAlignment(.center)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(statuses) { item in
                    HStack(spacing: 6) {
                        Glyph(item.isGranted ? "checkmark.circle.fill" : "clock", 11)
                            .foregroundStyle(item.isGranted ? M.ok : M.sub)
                        Text(isKo ? item.titleKo : item.titleEn)
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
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
                    Text(isKo ? item.titleKo : item.titleEn)
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    Text(isKo ? item.usedByKo : item.usedByEn)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.accent)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                if item.isGranted {
                    StatusPill(label: isKo ? "허용됨" : "Granted", icon: "checkmark.circle.fill", tone: .ok)
                } else {
                    let isDenied = (item.state == .denied)
                    Action(
                        isDenied ? "gearshape.fill" : "hand.tap.fill",
                        requestingKind == item.kind
                            ? (isKo ? "요청 중" : "...")
                            : (isDenied ? (isKo ? "설정 열기" : "Open Settings") : (isKo ? "허용 요청" : "Grant")),
                        kind: .primary
                    ) {
                        requestSingle(item)
                    }
                }
            }

            if !compact {
                HStack {
                    Text(isKo ? item.detailKo : item.detailEn)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    Spacer()
                    if !item.isGranted {
                        Action("gearshape", isKo ? "시스템 설정" : "Settings", kind: .soft) {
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
                Text(isKo ? "나중에 설정하기" : "Skip for Now")
                    .font(M.Fonts.label)
                    .foregroundStyle(M.sub)
            }
            .buttonStyle(.plain)

            Spacer()

            if step > 0 {
                Action("chevron.left", isKo ? "이전" : "Back", kind: .soft) {
                    step = max(0, step - 1)
                }
            }

            if step < 3 {
                Action("chevron.right", isKo ? "다음 단계" : "Next", kind: .primary) {
                    step = min(3, step + 1)
                }
            } else if appState.pendingPermissionRestart {
                Action("play.fill", isKo ? "재시작 없이 계속" : "Continue Without Restart", kind: .soft) {
                    markOnboardingDone()
                }
                Action("arrow.clockwise.circle.fill", isKo ? "권한 반영 후 재시작" : "Relaunch & Apply", kind: .primary) {
                    markOnboardingDone()
                    Self.relaunchModivApp()
                }
            } else {
                Action("arrow.clockwise.circle", isKo ? "권한 반영 후 재시작" : "Relaunch & Apply", kind: .soft) {
                    markOnboardingDone()
                    Self.relaunchModivApp()
                }
                Action("checkmark.circle.fill", isKo ? "Modiv 시작하기" : "Start Modiv", kind: .primary) {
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
                    isKo
                        ? "시스템 설정 > \(item.titleKo)에서 Modiv 스위치를 켜주세요"
                        : "Enable Modiv in System Settings > \(item.titleEn)"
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
    private var isKo: Bool { appState.lang == .ko }

    var body: some View {
        Group {
            if appState.pendingPermissionRestart {
                HStack(spacing: 10) {
                    Glyph("arrow.clockwise.circle.fill", 14).foregroundStyle(M.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(isKo ? "변경된 시스템 권한 적용을 위해 재시작이 필요합니다" : "Relaunch required to apply updated permissions")
                            .font(M.Fonts.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(M.ink)
                        Text(isKo ? "재시작 전까지 일부 권한 기능(화면 녹화·입력 모니터링 등)이 제한될 수 있습니다" : "Some newly granted permissions apply right after one relaunch")
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                    }
                    Spacer()
                    Action("arrow.clockwise", isKo ? "지금 재시작" : "Relaunch Now", kind: .primary) {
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
                        let names = missing.map { isKo ? $0.titleKo : $0.titleEn }.joined(separator: " · ")
                        Text(isKo ? "권한 미적용: \(names)" : "Permission needed: \(names)")
                            .font(M.Fonts.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
                        Text(isKo ? "이 스튜디오의 모든 기능을 쓰려면 시스템 권한을 허용해 주세요" : "Grant system permission to unlock all features in this studio")
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .lineLimit(1)
                    }
                    Spacer()
                    if let first = missing.first {
                        Action(
                            first.state == .denied ? "gearshape.fill" : "hand.tap.fill",
                            first.state == .denied ? (isKo ? "설정 열기" : "Open Settings") : (isKo ? "권한 허용" : "Grant"),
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
                    Action("wand.and.stars", isKo ? "전체 튜토리얼" : "Setup Guide", kind: .soft) {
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
