import CoreGraphics
import Foundation
import ModivBrokers
import ModivCore
import SwiftUI

extension DialogJumpFlagshipModule: DiagnosticPanelProviding {
    /// 열기·저장 창 옆에 붙는 패널을 견본 데이터로 그린다(실제 폴더나 권한 상태를 읽지 않는다).
    func diagnosticPanels(lang: ResolvedLanguage) -> [(name: String, view: AnyView, size: CGSize)] {
        let dialog = ActiveDialogInfo(
            appName: "TextEdit",
            bundleID: "com.apple.TextEdit",
            role: "AXSheet",
            frame: CGRect(x: 0, y: 0, width: 800, height: 500),
            isSavePanel: true
        )
        func item(_ title: String, exists: Bool = true) -> DialogAttachPathItem {
            DialogAttachPathItem(title: title, path: "/Users/sample/\(title)", exists: exists)
        }
        let favorites = ["Documents", "Client Deliverables 2027"].enumerated().map { index, name in
            DialogAttachFavoriteItem(
                id: UUID(), displayName: name, path: "/Users/sample/\(name)",
                hotkeyIndex: index + 1, iconSymbol: "folder", exists: index == 0
            )
        }
        func panel(granted: Bool) -> AnyView {
            let state = DialogAttachPanelState(
                dialog: dialog,
                appDefaultFolder: item("Drafts"),
                favorites: favorites,
                finderWindows: [item("Downloads")],
                recentFolders: [item("Invoices"), item("Archive", exists: false)],
                permissions: DialogJumpPermissionStatus(
                    accessibilityGranted: granted,
                    finderAutomation: granted ? .granted : .denied
                )
            )
            return AnyView(DialogJumpAttachPanelView(
                state: state, lang: lang, onJump: { _ in }, onRemember: {}, onClose: {}
            ))
        }
        let size = CGSize(width: 248, height: 340)
        return [("attach", panel(granted: true), size), ("attach-noperm", panel(granted: false), size)]
    }
}
