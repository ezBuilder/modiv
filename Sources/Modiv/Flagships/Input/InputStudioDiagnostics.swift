import CoreGraphics
import Foundation
import ModivBrokers
import ModivCore
import SwiftUI

extension InputFlagshipModule: DiagnosticStudioVariantProviding {
    /// 스크롤 물리(드래그 스크롤 꺼짐/켜짐)와 버튼·HID(동작별 클릭 통과) 탭을 임시 설정으로 그린다.
    func diagnosticStudioVariants(
        host: PluginHost,
        appState: ModivAppState,
        availableWidth: CGFloat
    ) -> [(name: String, size: CGSize, prepare: () -> Void, makeView: () -> AnyView, cleanup: () -> Void)] {
        let width: CGFloat = availableWidth + 40
        let sampleProfileID = UUID(uuidString: "11111111-2222-3333-4444-555555555555") ?? UUID()
        let saved = PointerInertiaEngine.shared.currentSettings()

        return [
            (
                name: "scroll-default",
                size: CGSize(width: width, height: 1900),
                prepare: {
                    PointerInertiaEngine.shared.updateSettings { $0 = saved }
                },
                makeView: {
                    AnyView(InputStudioView(
                        host: host,
                        appState: appState,
                        availableWidth: availableWidth,
                        initialTab: .scrollPhysics
                    ))
                },
                cleanup: {
                    PointerInertiaEngine.shared.updateSettings { $0 = saved }
                }
            ),
            (
                name: "scroll-drag-on",
                size: CGSize(width: width, height: 2450),
                prepare: {
                    PointerInertiaEngine.shared.updateSettings { cfg in
                        cfg = saved
                        cfg.dragScrollEnabled = true
                        cfg.dragScrollTrigger = .button4
                        cfg.dragScrollSpeed = 1.6
                        cfg.dragScrollNatural = true
                        cfg.appProfiles = [
                            PointerAppProfile(
                                id: sampleProfileID,
                                bundleID: "com.apple.Safari",
                                appName: "Safari",
                                dragScrollEnabled: true
                            )
                        ]
                    }
                },
                makeView: {
                    AnyView(InputStudioView(
                        host: host,
                        appState: appState,
                        availableWidth: availableWidth,
                        initialTab: .scrollPhysics,
                        initialEditingProfileID: sampleProfileID
                    ))
                },
                cleanup: {
                    PointerInertiaEngine.shared.updateSettings { $0 = saved }
                }
            ),
            (
                name: "buttons",
                size: CGSize(width: width, height: 1750),
                prepare: {
                    PointerInertiaEngine.shared.updateSettings { cfg in
                        cfg = saved
                        cfg.clickThroughActions = [.navigateBack, .smartZoom]
                    }
                },
                makeView: {
                    AnyView(InputStudioView(
                        host: host,
                        appState: appState,
                        availableWidth: availableWidth,
                        initialTab: .buttonsHID
                    ))
                },
                cleanup: {
                    PointerInertiaEngine.shared.updateSettings { $0 = saved }
                }
            ),
        ]
    }
}
