import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// 스튜디오 본문 밖에 따로 뜨는 패널(붙임 창 등)을 진단 PNG에 포함하려는 모듈이 채택한다.
@MainActor protocol DiagnosticPanelProviding {
    func diagnosticPanels(lang: ResolvedLanguage) -> [(name: String, view: AnyView, size: CGSize)]
}

/// 스튜디오 내부의 보조 탭이나 토글 활성 상태를 진단 PNG에 포함하려는 모듈이 채택한다.
@MainActor protocol DiagnosticStudioVariantProviding {
    func diagnosticStudioVariants(
        host: PluginHost,
        appState: ModivAppState,
        availableWidth: CGFloat
    ) -> [(name: String, size: CGSize, prepare: () -> Void, makeView: () -> AnyView, cleanup: () -> Void)]
}

/// `--studio-screens <출력 폴더> <pluginID>...`: 기능 화면을 창 없이 PNG로 그린다.
/// 임시 볼트에 해당 모듈만 설치하므로 사용자의 실제 설정을 읽거나 바꾸지 않는다.
@MainActor enum DiagnosticsStudioScreens {
    private static let studioSize = CGSize(width: 900, height: 1500)
    private static let compactStudioSize = CGSize(width: 640, height: 1500)
    private static let popoverSize = CGSize(width: 376, height: 460)

    static func render(to directory: String, pluginIDs: [String]) throws {
        guard !pluginIDs.isEmpty else { throw Diagnostics.Failure.invalidPath }
        let outDir = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let tempVault = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModivStudioScreens-\(UUID().uuidString)", isDirectory: true)
        let router = FlagshipStudioRouter.shared
        defer {
            router.teardownAll()
            OverlayPanelManager.shared.hideAll()
            DemandDrivenScheduler.shared.suspendAll()
            try? FileManager.default.removeItem(at: tempVault)
        }

        let host = try PluginHost(vaultRootURL: tempVault)
        router.wireHost(host)
        for id in pluginIDs {
            guard let module = router.module(for: id) else {
                throw Diagnostics.Failure.smokeFailed("등록되지 않은 모듈: \(id)")
            }
            _ = try host.installFromMarketplace(pluginID: id)
            let name = id.replacingOccurrences(of: "modiv.", with: "")

            // 한국어(기준)와 독일어(가장 긴 문구)로 잘림을 확인한다.
            for (language, light) in [(AppLanguage.ko, true), (.ko, false), (.de, true)] {
                let state = ModivAppState()
                state.setLanguage(language, host: host)
                state.appearanceMode = light ? .light : .dark
                state.activePluginID = id
                let suffix = "\(language.rawValue)-\(light ? "light" : "dark")"

                func save(_ view: AnyView, _ part: String, _ size: CGSize) throws {
                    try capture(
                        ZStack(alignment: .top) {
                            Refraction()
                            view.frame(width: size.width, height: size.height, alignment: .top)
                        }
                        .frame(width: size.width, height: size.height),
                        path: outDir.appendingPathComponent("\(name)-\(part)-\(suffix).png").path,
                        size: size,
                        light: light
                    )
                }

                for (part, size) in [("studio", studioSize), ("compact", compactStudioSize)] {
                    let inner = size.width - 40
                    try save(
                        AnyView(
                            router.hubView(for: id, host: host, appState: state, availableWidth: inner)
                                .frame(width: inner)
                                .padding(20)
                        ),
                        part, size
                    )
                }
                try save(router.popoverView(for: id, host: host, appState: state), "popover", popoverSize)
                for panel in (module as? DiagnosticPanelProviding)?.diagnosticPanels(lang: state.lang) ?? [] {
                    try save(panel.view, panel.name, panel.size)
                }
                for variant in (module as? DiagnosticStudioVariantProviding)?.diagnosticStudioVariants(
                    host: host,
                    appState: state,
                    availableWidth: studioSize.width - 40
                ) ?? [] {
                    variant.prepare()
                    defer { variant.cleanup() }
                    let inner = variant.size.width - 40
                    try save(
                        AnyView(
                            variant.makeView()
                                .frame(width: inner)
                                .padding(20)
                        ),
                        variant.name,
                        variant.size
                    )
                }
            }
        }
        print("기능 화면 저장 완료: \(outDir.path)")
    }
}
