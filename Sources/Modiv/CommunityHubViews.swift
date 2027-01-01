import AppKit
import ModivCore
import SwiftUI

/// 공식 스토어 추천 번들 팩 정의 (원클릭 일괄 설치).
struct StoreCuratedPack: Identifiable {
    let id: String
    let iconSymbol: String
    let tint: Color
    let titleKo: String
    let titleEn: String
    let subtitleKo: String
    let subtitleEn: String
    let pluginIDs: [String]
    let annualSavingsUSD: Int

    static let all: [StoreCuratedPack] = [
        StoreCuratedPack(
            id: "pack.essentials",
            iconSymbol: "star.fill",
            tint: M.accent,
            titleKo: "Mac 필수 스타터 팩",
            titleEn: "Mac Essentials Starter Pack",
            subtitleKo: "클립보드·창 스냅·배터리·클리너·디스플레이 5종을 한 번에 설치",
            subtitleEn: "Clipboard, Window Snap, Battery, Cleaner & Display DDC in 1 click",
            pluginIDs: [
                FlagshipCatalog.clipboardID,
                FlagshipCatalog.windowID,
                FlagshipCatalog.powerID,
                FlagshipCatalog.cleanerID,
                FlagshipCatalog.displayID
            ],
            annualSavingsUSD: 158
        ),
        StoreCuratedPack(
            id: "pack.developer",
            iconSymbol: "terminal.fill",
            tint: FlagshipPalette.indigo,
            titleKo: "개발자 프로 팩",
            titleEn: "Developer Pro Pack",
            subtitleKo: "시스템 모니터·포트 스튜디오·클립보드·텍스트 확장·링크 라우터·창 관리",
            subtitleEn: "System Monitor, DevOps Ports, Clipboard, Expander, Link Router & Window",
            pluginIDs: [
                FlagshipCatalog.statsID,
                FlagshipCatalog.devportsID,
                FlagshipCatalog.clipboardID,
                FlagshipCatalog.expanderID,
                FlagshipCatalog.linkRouterID,
                FlagshipCatalog.windowID
            ],
            annualSavingsUSD: 196
        ),
        StoreCuratedPack(
            id: "pack.desksetup",
            iconSymbol: "computermouse.fill",
            tint: FlagshipPalette.cyan,
            titleKo: "하드웨어 · 데스크셋업 팩",
            titleEn: "Hardware & Desk Setup Pack",
            subtitleKo: "MX 마우스 프로·디스플레이 DDC·오디오 믹서·입력기·배터리 가드",
            subtitleEn: "MX Mouse Pro, Display DDC Pro, Audio Mixer, Input Pro & Battery Guard",
            pluginIDs: [
                FlagshipCatalog.mxMouseID,
                FlagshipCatalog.displayID,
                FlagshipCatalog.audioID,
                FlagshipCatalog.inputID,
                FlagshipCatalog.powerID
            ],
            annualSavingsUSD: 135
        ),
        StoreCuratedPack(
            id: "pack.creator",
            iconSymbol: "camera.aperture",
            tint: FlagshipPalette.rose,
            titleKo: "크리에이터 · 집중 팩",
            titleEn: "Creator & Focus Pack",
            subtitleKo: "캡처·색상 추출·미디어 최적화·PDF 스튜디오·미팅 집중·노치 선반",
            subtitleEn: "Capture & Color, Media Optimizer, PDF Studio, Meeting Focus & Shelf",
            pluginIDs: [
                FlagshipCatalog.captureID,
                FlagshipCatalog.mediaConvID,
                FlagshipCatalog.pdfStudioID,
                FlagshipCatalog.meetingID,
                FlagshipCatalog.shelfID
            ],
            annualSavingsUSD: 214
        )
    ]
}

/// 공식 스토어 추천 번들 팩 뷰.
struct StoreRecommendedPacksView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let isCompact: Bool

    var body: some View {
        let cols = isCompact
            ? [GridItem(.flexible(minimum: 0), spacing: 14)]
            : [GridItem(.flexible(minimum: 0), spacing: 14), GridItem(.flexible(minimum: 0), spacing: 14)]

        LazyVGrid(columns: cols, spacing: 14) {
            ForEach(StoreCuratedPack.all) { pack in
                packCard(pack)
            }
        }
    }

    private func packCard(_ pack: StoreCuratedPack) -> some View {
        let installedCount = pack.pluginIDs.filter { host.installedPlugins[$0] != nil }.count
        let allInstalled = installedCount == pack.pluginIDs.count

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                Glyph(pack.iconSymbol, 16)
                    .foregroundStyle(pack.tint)
                    .frame(width: 38, height: 38)
                    .background(pack.tint.opacity(0.14), in: M.shape(11))

                VStack(alignment: .leading, spacing: 2) {
                    Text(appState.t("\(pack.id).title"))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(M.ink)
                    Text(appState.t("\(pack.id).sub"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
            }

            FlowChipLayout(spacing: 6, rowSpacing: 6) {
                ForEach(pack.pluginIDs, id: \.self) { pid in
                    let installed = host.installedPlugins[pid] != nil
                    let manifest = host.marketplaceEntries.first(where: { $0.id == pid })?.manifest
                    let name = manifest.map { L10n.localizedModuleMeta(id: pid, lang: appState.lang, fallback: $0).name } ?? pid
                    HStack(spacing: 4) {
                        if installed {
                            Glyph("checkmark.circle.fill", 10).foregroundStyle(M.ok)
                        }
                        Text(name)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(installed ? M.ink : M.sub)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(M.over, in: Capsule())
                }
            }

            HStack(spacing: 8) {
                StatusPill(
                    label: L10n.tf("store.saves_yr", lang: appState.lang, pack.annualSavingsUSD),
                    icon: "sparkles",
                    tone: .neutral
                )
                StatusPill(
                    label: "\(installedCount)/\(pack.pluginIDs.count)",
                    tone: allInstalled ? .ok : .accent
                )
                Spacer()
                if allInstalled {
                    Action("checkmark", appState.t("store.pack_installed"), kind: .soft) {
                        if let first = pack.pluginIDs.first {
                            appState.activePluginID = first
                            appState.selectedTab = .modules
                        }
                    }
                } else {
                    Primary(title: appState.t("store.pack_install"), icon: "arrow.down.circle") {
                        var added = 0
                        for pid in pack.pluginIDs where host.installedPlugins[pid] == nil {
                            if (try? host.installFromMarketplace(pluginID: pid)) != nil {
                                added += 1
                            }
                        }
                        appState.showToast("\(appState.t("\(pack.id).title")) · +\(added)")
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .elevatedCard(18)
    }
}

/// 홈/스토어 상단에 표시되는 1줄 고정 공지 배너 (미읽음 pinned 공지 또는 새 버전이 있을 때만 표시).
struct PinnedAnnouncementBanner: View {
    @ObservedObject var appState: ModivAppState
    private var isKo: Bool { appState.lang == .ko }

    var body: some View {
        if case .updateAvailable(let rel) = appState.updateState {
            HStack(spacing: 10) {
                Glyph("arrow.down.circle.fill", 14).foregroundStyle(M.accent)
                Text(L10n.tf("community.update_available", lang: appState.lang, rel.version))
                    .font(M.Fonts.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Action("arrow.down.circle", appState.t("common.details"), kind: .primary) {
                    appState.selectedTab = .settings
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(M.accent.opacity(0.11), in: M.shape(12))
        } else if let banner = appState.activePinnedBanner {
            HStack(spacing: 10) {
                Glyph(severityIcon(banner.severity), 13.5).foregroundStyle(severityTint(banner.severity))
                Text(banner.title(isKo: isKo))
                    .font(M.Fonts.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Action("arrow.up.right", appState.t("common.details"), kind: .soft) {
                    appState.markAnnouncementRead(banner.id)
                    appState.showAnnouncementsSheet = true
                }
                Tool("xmark", appState.t("common.dismiss"), side: 24) {
                    appState.dismissBanner(banner.id)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(severityTint(banner.severity).opacity(0.11), in: M.shape(12))
        }
    }

    private func severityIcon(_ s: ModivAnnouncementSeverity) -> String {
        switch s {
        case .release: return "sparkles"
        case .warning: return "exclamationmark.triangle.fill"
        case .event: return "megaphone.fill"
        case .info: return "bell.fill"
        }
    }

    private func severityTint(_ s: ModivAnnouncementSeverity) -> Color {
        switch s {
        case .release: return M.accent
        case .warning: return M.warn
        case .event: return FlagshipPalette.indigo
        case .info: return M.ok
        }
    }
}

/// 3개 이상 모듈을 설치해 실제 무료 절감 효과를 체감한 시점에만 한 번 표시되는 비침습적 GitHub Star 응원 배너.
/// 클릭하거나 '이미 눌렀어요'를 누르면 Vault에 영구 기록되어 다시 뜨지 않는다.
struct StoreStarSupportBanner: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState

    var body: some View {
        let installedIDs = Array(host.installedPlugins.keys)
        let savingsUSD = ModivCommunityConfig.estimatedAnnualSavingsUSD(for: installedIDs)
        if appState.shouldShowStarNudge(installedCount: installedIDs.count), savingsUSD > 0 {
            HStack(spacing: 12) {
                Glyph("star.fill", 16)
                    .foregroundStyle(M.warn)
                    .frame(width: 36, height: 36)
                    .background(M.warn.opacity(0.15), in: M.shape(10))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(L10n.tf("star.nudge_title", lang: appState.lang, installedIDs.count, savingsUSD))
                            .font(M.Fonts.title)
                            .foregroundStyle(M.ink)
                        if let starBadge = appState.formattedStarCount {
                            StatusPill(label: starBadge, icon: "star.fill", tone: .warn)
                        }
                    }
                    Text(appState.t("star.nudge_sub"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                Primary(title: appState.t("star.cta_button"), icon: "star.fill") {
                    appState.openGitHubStar()
                }
                Action("checkmark", appState.t("star.already_starred"), kind: .soft) {
                    appState.dismissStarNudge(starred: true)
                }
            }
            .padding(14)
            .elevatedCard(16)
        }
    }
}

/// 사이드바 하단 [지원] 전용 시트 — 2x2 지원 허브 및 유형별 가이드 템플릿 작성기(기준 앱·모듈·본문 자동 프리필).
struct ModivSupportSheet: View {
    @ObservedObject var appState: ModivAppState
    let onDismiss: () -> Void

    @State private var activeComposerKind: ModivFeedbackKind?
    @State private var selectedModuleID: String = "_host"
    @State private var draftTitle: String = ""
    @State private var referenceAppName: String = ""
    @State private var referenceAppURL: String = ""
    @State private var draftBody: String = ""

    private var isKo: Bool { appState.lang == .ko }

    private var modulePickerOptions: [(id: String, name: String)] {
        let hostLabel = appState.t("store.support.host_label")
        var list: [(id: String, name: String)] = [("_host", hostLabel)]
        for manifest in FlagshipCatalog.all {
            let meta = L10n.localizedModuleMeta(id: manifest.id, lang: appState.lang, fallback: manifest)
            list.append((manifest.id, "\(meta.name) (\(manifest.id))"))
        }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let kind = activeComposerKind {
                composerView(for: kind)
            } else {
                overviewView
            }
        }
        .padding(20)
        .frame(width: activeComposerKind == nil ? 540 : 620)
        .background(M.canvas)
    }

    private var overviewView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Glyph("lifepreserver.fill", 15)
                    .foregroundStyle(M.accent)
                    .frame(width: 34, height: 34)
                    .background(M.accent.opacity(0.14), in: M.shape(10))

                VStack(alignment: .leading, spacing: 2) {
                    Text(appState.t("support.title"))
                        .font(.system(size: 16.5, weight: .bold))
                        .foregroundStyle(M.ink)
                    Text("Modiv v\(ModivCommunityConfig.currentAppVersion) · \(ModivCommunityConfig.macOSVersionString) · GPL-3.0")
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                }

                Spacer()

                Tool("xmark", appState.t("common.close"), side: 28) {
                    onDismiss()
                }
            }

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                supportActionCard(
                    icon: "plus.app.fill",
                    tint: M.accent,
                    title: appState.t("store.request_module"),
                    subtitle: appState.t("support.new_module_sub")
                ) {
                    openComposer(for: .newModuleRequest)
                }

                supportActionCard(
                    icon: "ant.fill",
                    tint: FlagshipPalette.rose,
                    title: appState.t("community.report_bug"),
                    subtitle: appState.t("support.bug_sub")
                ) {
                    openComposer(for: .bugReport)
                }

                supportActionCard(
                    icon: "lightbulb.fill",
                    tint: FlagshipPalette.indigo,
                    title: appState.t("community.feature_request"),
                    subtitle: appState.t("support.feature_sub")
                ) {
                    openComposer(for: .featureRequest)
                }

                supportActionCard(
                    icon: "envelope.fill",
                    tint: M.ok,
                    title: appState.t("community.email_support"),
                    subtitle: appState.t("support.email_sub")
                ) {
                    NSWorkspace.shared.open(ModivFeedbackRouter.supportMailURL(subject: "Modiv Feedback", isKorean: isKo))
                }
            }

            // 하단 단일 오픈소스 응원 바 (중복 버튼 제거)
            HStack(spacing: 10) {
                Glyph("star.fill", 14)
                    .foregroundStyle(M.warn)
                    .frame(width: 32, height: 32)
                    .background(M.warn.opacity(0.15), in: M.shape(9))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(appState.t("star.hero_title"))
                            .font(M.Fonts.label)
                            .fontWeight(.bold)
                            .foregroundStyle(M.ink)
                        if let starBadge = appState.formattedStarCount {
                            StatusPill(label: starBadge, icon: "star.fill", tone: .warn)
                        }
                    }
                    Text(appState.t("star.hero_sub"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(2)
                }

                Spacer(minLength: 6)

                if appState.hasStarredGitHub {
                    StatusPill(label: appState.t("star.starred_badge"), icon: "checkmark.seal.fill", tone: .ok)
                } else {
                    Primary(title: appState.t("star.cta_button"), icon: "star.fill") {
                        appState.openGitHubStar()
                    }
                }

                Tool("heart.fill", appState.t("community.sponsors"), side: 30) {
                    NSWorkspace.shared.open(ModivCommunityConfig.sponsorsWebURL)
                }
            }
            .padding(13)
            .background(M.over, in: M.shape(14))
        }
    }

    private func composerView(for kind: ModivFeedbackKind) -> some View {
        let meta = composerMeta(for: kind)
        let needsReference = (kind == .newModuleRequest || kind == .featureRequest)
        let needsModulePicker = (kind == .bugReport || kind == .featureRequest)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Tool("chevron.left", appState.t("store.support.back"), side: 28) {
                    activeComposerKind = nil
                }
                Glyph(meta.icon, 14)
                    .foregroundStyle(meta.tint)
                    .frame(width: 32, height: 32)
                    .background(meta.tint.opacity(0.14), in: M.shape(9))
                VStack(alignment: .leading, spacing: 1) {
                    Text(meta.title)
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(M.ink)
                    Text(meta.guide)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Tool("xmark", appState.t("common.close"), side: 28) {
                    onDismiss()
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                if needsModulePicker {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(appState.t("store.support.target_module"))
                            .font(M.Fonts.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(M.sub)
                        Picker("", selection: $selectedModuleID) {
                            ForEach(modulePickerOptions, id: \.id) { opt in
                                Text(opt.name).tag(opt.id)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(appState.t("store.support.title_field"))
                        .font(M.Fonts.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(M.sub)
                    TextField(meta.titlePlaceholder, text: $draftTitle)
                        .textFieldStyle(.plain)
                        .font(M.Fonts.label)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(M.over, in: M.shape(9))
                }

                if needsReference {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(
                                kind == .newModuleRequest
                                    ? appState.t("store.support.ref_app_required")
                                    : appState.t("store.support.ref_app_optional")
                            )
                                .font(M.Fonts.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(M.sub)
                            TextField(
                                appState.t("store.support.ref_app_placeholder"),
                                text: $referenceAppName
                            )
                                .textFieldStyle(.plain)
                                .font(M.Fonts.label)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(M.over, in: M.shape(9))
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(appState.t("store.support.ref_url_label"))
                                .font(M.Fonts.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(M.sub)
                            TextField("https://...", text: $referenceAppURL)
                                .textFieldStyle(.plain)
                                .font(M.Fonts.label)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(M.over, in: M.shape(9))
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(appState.t("store.support.details_label"))
                            .font(M.Fonts.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(M.sub)
                        Spacer()
                        Button(appState.t("store.support.reset_template")) {
                            draftBody = ModivFeedbackRouter.defaultTemplate(kind: kind, isKorean: isKo)
                        }
                        .buttonStyle(.plain)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.accent)
                    }
                    TextEditor(text: $draftBody)
                        .font(M.Fonts.mono(12))
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(height: 190)
                        .background(M.over, in: M.shape(10))
                }
            }
            .padding(14)
            .background(M.card, in: M.shape(14))

            HStack(spacing: 8) {
                StatusPill(
                    label: "v\(ModivCommunityConfig.currentAppVersion) · \(ModivCommunityConfig.macOSVersionString)",
                    icon: "checkmark.circle.fill",
                    tone: .neutral
                )
                Spacer()
                Action("doc.on.doc", appState.t("store.support.copy_markdown"), kind: .soft) {
                    let md = buildCopyableMarkdown(for: kind)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(md, forType: .string)
                    appState.showToast(appState.t("store.support.copied_template_toast"))
                }
                Primary(
                    title: appState.t("store.support.submit_github"),
                    icon: "arrow.up.right"
                ) {
                    submitComposer(for: kind)
                }
            }
        }
    }

    private func openComposer(for kind: ModivFeedbackKind) {
        let active = appState.activePluginID
        if !active.isEmpty, FlagshipCatalog.all.contains(where: { $0.id == active }) {
            selectedModuleID = active
        } else {
            selectedModuleID = "_host"
        }
        draftTitle = ""
        referenceAppName = ""
        referenceAppURL = ""
        draftBody = ModivFeedbackRouter.defaultTemplate(kind: kind, isKorean: isKo)
        activeComposerKind = kind
    }

    private func submitComposer(for kind: ModivFeedbackKind) {
        let modID: String? = (kind == .newModuleRequest || selectedModuleID == "_host") ? nil : selectedModuleID
        let modName: String? = {
            guard kind != .newModuleRequest else { return nil }
            if selectedModuleID == "_host" {
                return appState.t("store.support.host_short")
            }
            if let m = FlagshipCatalog.all.first(where: { $0.id == selectedModuleID }) {
                return L10n.localizedModuleMeta(id: m.id, lang: appState.lang, fallback: m).name
            }
            return selectedModuleID
        }()
        let modVersion: String? = modID.flatMap { id in FlagshipCatalog.all.first(where: { $0.id == id })?.version }

        appState.openFeedback(
            kind: kind,
            moduleID: modID,
            moduleName: modName,
            moduleVersion: modVersion,
            prefillTitle: draftTitle,
            referenceApp: referenceAppName,
            referenceURL: referenceAppURL,
            bodyText: draftBody
        )
        onDismiss()
    }

    private func buildCopyableMarkdown(for kind: ModivFeedbackKind) -> String {
        var lines: [String] = []
        if !draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("# \(draftTitle)")
        }
        if kind != .newModuleRequest {
            let opt = modulePickerOptions.first(where: { $0.id == selectedModuleID })?.name ?? selectedModuleID
            lines.append("- Module: \(opt)")
        }
        if !referenceAppName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let ref = [referenceAppName, referenceAppURL].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: " — ")
            lines.append("- Reference App: \(ref)")
        }
        lines.append("- Environment: Modiv v\(ModivCommunityConfig.currentAppVersion) · \(ModivCommunityConfig.macOSVersionString) · \(ModivCommunityConfig.hardwareArchString)")
        lines.append("")
        lines.append(draftBody)
        return lines.joined(separator: "\n")
    }

    private func composerMeta(for kind: ModivFeedbackKind) -> (icon: String, tint: Color, title: String, guide: String, titlePlaceholder: String) {
        switch kind {
        case .newModuleRequest:
            return (
                "plus.app.fill", M.accent,
                appState.t("store.request_module"),
                appState.t("store.support.guide_new_module"),
                appState.t("store.support.placeholder_new_module")
            )
        case .bugReport:
            return (
                "ant.fill", FlagshipPalette.rose,
                appState.t("community.report_bug"),
                appState.t("store.support.guide_bug"),
                appState.t("store.support.placeholder_bug")
            )
        case .featureRequest:
            return (
                "lightbulb.fill", FlagshipPalette.indigo,
                appState.t("community.feature_request"),
                appState.t("store.support.guide_feature"),
                appState.t("store.support.placeholder_feature")
            )
        }
    }

    private func supportActionCard(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Glyph(icon, 14)
                        .foregroundStyle(tint)
                        .frame(width: 30, height: 30)
                        .background(tint.opacity(0.14), in: M.shape(9))
                    Spacer()
                    Glyph("arrow.up.right", 10.5)
                        .foregroundStyle(M.quiet)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .background(M.card, in: M.shape(14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
