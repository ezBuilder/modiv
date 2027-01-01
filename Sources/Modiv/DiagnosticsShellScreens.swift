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
        print("공통 화면 저장 완료: \(outDir.path)")
    }
}
