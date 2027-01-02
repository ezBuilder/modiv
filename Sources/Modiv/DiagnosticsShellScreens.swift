import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// `--shell-screens <출력 폴더>`: 앱 공통 화면을 언어별로 창 없이 PNG로 그린다.
/// 임시 볼트만 쓰므로 사용자의 실제 설정을 읽거나 바꾸지 않는다.
@MainActor enum DiagnosticsShellScreens {
    private static let hubSize = CGSize(width: 1280, height: 800)
    private static let popoverSize = CGSize(width: 376, height: 590)
    private static let paletteSize = CGSize(width: 760, height: 520)

    static func render(to directory: String) throws {
        let outDir = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let tempVault = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModivShellScreens-\(UUID().uuidString)", isDirectory: true)
        let router = FlagshipStudioRouter.shared
        defer {
            router.teardownAll()
            OverlayPanelManager.shared.hideAll()
            DemandDrivenScheduler.shared.suspendAll()
            try? FileManager.default.removeItem(at: tempVault)
        }

        let host = try PluginHost(vaultRootURL: tempVault)
        router.wireHost(host)
        for id in FlagshipCatalog.defaultBootstrapIDs {
            _ = try host.installFromMarketplace(pluginID: id)
        }

        // 기준인 한국어와, 문구가 길거나 글자 폭이 다른 언어로 잘림을 확인한다.
        for language in [AppLanguage.ko, .de, .fr, .ja] {
            let state = ModivAppState()
            state.setLanguage(language, host: host)
            state.appearanceMode = .light

            func save(_ view: some View, _ name: String, _ size: CGSize) throws {
                try capture(
                    ZStack {
                        Refraction()
                        view
                    }
                    .frame(width: size.width, height: size.height),
                    path: outDir.appendingPathComponent("\(name)-\(language.rawValue).png").path,
                    size: size,
                    light: true
                )
            }

            for step in 0...3 {
                try save(
                    PermissionOnboardingView(host: host, appState: state, initialStep: step) {},
                    "onboarding\(step)", hubSize
                )
            }
            for tab in [HubTab.home, .marketplace, .vault, .settings] {
                state.selectedTab = tab
                try save(HubView(host: host, appState: state), tab.rawValue, hubSize)
            }
            try save(ModivSupportSheet(appState: state) {}, "support", hubSize)
            try save(CommandPaletteView(host: host, appState: state).frame(width: 620, height: 420), "palette", paletteSize)
            try save(MenuBarPopoverView(host: host, appState: state), "popover", popoverSize)
        }

        // 업데이트 가능 상태 UI 검증 캡처 (상태바 점 아이콘, 팝오버 상단 업데이트 항목, 설정 화면)
        let updateState = ModivAppState()
        updateState.setLanguage(.ko, host: host)
        updateState.appearanceMode = .light
        updateState.selectedTab = .settings
        updateState.updateState = .updateAvailable(
            ModivAppReleaseInfo(
                version: "1.2.0",
                tagName: "v1.2.0",
                title: "Modiv v1.2.0",
                releaseNotes: "원클릭 자동 업데이트 및 백그라운드 데몬 수명 관리 개선",
                publishedAt: "2027-01-02T00:00:00Z",
                htmlURL: ModivCommunityConfig.releasesWebURL,
                downloadURL: URL(string: "https://github.com/ezBuilder/modiv/releases/download/v1.2.0/Modiv-1.2.0.dmg"),
                assetName: "Modiv-1.2.0.dmg",
                assetSizeBytes: 12_582_912,
                sha256URL: URL(string: "https://github.com/ezBuilder/modiv/releases/download/v1.2.0/Modiv-1.2.0.dmg.sha256")
            )
        )
        try capture(
            ZStack {
                Refraction()
                HubView(host: host, appState: updateState)
            }.frame(width: hubSize.width, height: hubSize.height),
            path: outDir.appendingPathComponent("settings-update-available-ko.png").path,
            size: hubSize,
            light: true
        )
        try capture(
            ZStack {
                Refraction()
                MenuBarPopoverView(host: host, appState: updateState)
            }.frame(width: 396, height: 640),
            path: outDir.appendingPathComponent("popover-update-available-ko.png").path,
            size: CGSize(width: 396, height: 640),
            light: true
        )
        for isLight in [true, false] {
            let suffix = isLight ? "light" : "dark"
            let normalImg = ModivMarkRenderer.menuBarTemplateImage(size: 18, hasUpdateDot: false)
            let dotImg = ModivMarkRenderer.menuBarTemplateImage(size: 18, hasUpdateDot: true)
            let iconStrip = HStack(spacing: 24) {
                VStack(spacing: 6) {
                    Image(nsImage: normalImg)
                        .renderingMode(.template)
                        .foregroundStyle(isLight ? Color.black : Color.white)
                    Text("Default")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(isLight ? Color.black.opacity(0.65) : Color.white.opacity(0.65))
                }
                VStack(spacing: 6) {
                    Image(nsImage: dotImg)
                        .renderingMode(.template)
                        .foregroundStyle(isLight ? Color.black : Color.white)
                    Text("Update Dot")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(isLight ? Color.black.opacity(0.65) : Color.white.opacity(0.65))
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .background(isLight ? Color(white: 0.94) : Color(white: 0.14))
            try capture(
                iconStrip,
                path: outDir.appendingPathComponent("statusbar-icon-update-dot-\(suffix).png").path,
                size: CGSize(width: 200, height: 72),
                light: isLight
            )
        }
        print("공통 화면 저장 완료: \(outDir.path)")
    }
}
