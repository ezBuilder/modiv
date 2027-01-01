import ModivBrokers
import ModivCore
import SwiftUI

/// 메뉴바 정리 탭을 예시 값으로 그린다. 사용자의 실제 메뉴바는 읽지 않는다.
extension ShelfFlagshipModule: DiagnosticPanelProviding {
    func diagnosticPanels(lang: ResolvedLanguage) -> [(name: String, view: AnyView, size: CGSize)] {
        let cases: [(String, CGFloat, MenuBarDividerOrder)] = [
            ("menubar", 900, .ordered), ("menubar-compact", 640, .ordered), ("menubar-reversed", 640, .reversed),
        ]
        return cases.map { name, width, order in
            let view = ShelfMenuBarTabView(analysis: Self.sampleAnalysis(order: order), lang: lang, onRefresh: {})
                .frame(width: width - 40)
                .padding(20)
            return (name, AnyView(view), CGSize(width: width, height: 900))
        }
    }

    private static func sampleAnalysis(order: MenuBarDividerOrder) -> MenuBarAnalysisSnapshot {
        let geometry = NotchGeometrySnapshot(
            hasNotch: true, screenWidth: 1512, screenHeight: 982, menuBarHeight: 37, notchWidth: 185,
            notchFrame: CGRect(x: 663, y: 945, width: 185, height: 37),
            leftSafeWidth: 663, rightSafeWidth: 664, displayName: "Built-in Retina Display"
        )
        func entry(
            _ id: Int, _ name: String, _ bundle: String, x: CGFloat, _ position: MenuBarBarrierPosition,
            notch: Bool = false, known: Bool = true, system: Bool = false
        ) -> MenuBarIconEntry {
            MenuBarIconEntry(
                id: id, ownerPID: 0, ownerName: name, bundleID: bundle, title: "", x: x, width: 34, height: 37,
                isHiddenBehindNotch: notch, section: .visible, barrierPosition: position,
                isOwnerKnown: known, isSystemHost: system
            )
        }
        return MenuBarAnalysisSnapshot(
            geometry: geometry,
            items: [
                entry(1, "Notes", "com.apple.Notes", x: 820, .leftOfBarrier, notch: true),
                entry(2, "Calendar", "com.apple.iCal", x: 960, .leftOfBarrier),
                entry(3, "", "", x: 1180, .rightOfBarrier, known: false),
                entry(4, "", "", x: 1320, .unknown, system: true),
            ],
            occupiedRightWidth: 420, overflowCount: 1,
            config: MenuBarOverflowConfig(separatorEnabled: true),
            dividerOrder: order
        )
    }
}
