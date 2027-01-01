import Foundation

/// 10-language localization table for Notch & File Shelf screen-edge docking (`modiv.shelf`).
public enum L10nShelfEdgeDockTables {
    public static func table(for lang: ResolvedLanguage) -> [String: String] {
        switch lang {
        case .en: return en
        case .ko: return ko
        case .ja: return ja
        case .zhHans: return zhHans
        case .zhHant: return zhHant
        case .es: return es
        case .de: return de
        case .fr: return fr
        case .ptBR: return ptBR
        case .it: return it
        }
    }

    static let en: [String: String] = [
        "shelf.edge_dock.toggle_title": "Dock shelf to screen edge",
        "shelf.edge_dock.toggle_sub": "Keep the floating shelf along the left or right edge instead of centered under the notch.",
        "shelf.edge_dock.edge_label": "Edge",
        "shelf.edge_dock.edge_left": "Left",
        "shelf.edge_dock.edge_right": "Right",
        "shelf.edge_dock.display_label": "Display",
        "shelf.edge_dock.display_auto": "Active Display",
        "shelf.edge_dock.position_y_label": "Vertical Position",
        "shelf.edge_dock.reset_position": "Center Vertically",
        "shelf.edge_dock.screen_fallback_note": "Previous display disconnected — moved shelf onto an available screen."
    ]

    static let ko: [String: String] = [
        "shelf.edge_dock.toggle_title": "선반을 화면 가장자리에 도킹",
        "shelf.edge_dock.toggle_sub": "노치 아래 중앙 대신 화면 왼쪽이나 오른쪽 가장자리에 선반을 고정합니다.",
        "shelf.edge_dock.edge_label": "가장자리",
        "shelf.edge_dock.edge_left": "왼쪽",
        "shelf.edge_dock.edge_right": "오른쪽",
        "shelf.edge_dock.display_label": "모니터",
        "shelf.edge_dock.display_auto": "현재 모니터",
        "shelf.edge_dock.position_y_label": "세로 위치",
        "shelf.edge_dock.reset_position": "세로 가운데로",
        "shelf.edge_dock.screen_fallback_note": "이전 모니터가 분리되어 사용 가능한 화면으로 이동했습니다."
    ]

    static let ja: [String: String] = [
        "shelf.edge_dock.toggle_title": "シェルフを画面端にドック",
        "shelf.edge_dock.toggle_sub": "ノッチ下の中央ではなく、画面の左端または右端にシェルフを固定します。",
        "shelf.edge_dock.edge_label": "端",
        "shelf.edge_dock.edge_left": "左",
        "shelf.edge_dock.edge_right": "右",
        "shelf.edge_dock.display_label": "ディスプレイ",
        "shelf.edge_dock.display_auto": "現在のディスプレイ",
        "shelf.edge_dock.position_y_label": "垂直位置",
        "shelf.edge_dock.reset_position": "垂直中央に戻す",
        "shelf.edge_dock.screen_fallback_note": "以前のディスプレイが切断されたため、利用可能な画面に移動しました。"
    ]

    static let zhHans: [String: String] = [
        "shelf.edge_dock.toggle_title": "将置物架停靠到屏幕边缘",
        "shelf.edge_dock.toggle_sub": "将悬浮置物架固定在屏幕左侧或右侧边缘，而不是刘海下方居中。",
        "shelf.edge_dock.edge_label": "边缘",
        "shelf.edge_dock.edge_left": "左侧",
        "shelf.edge_dock.edge_right": "右侧",
        "shelf.edge_dock.display_label": "显示器",
        "shelf.edge_dock.display_auto": "当前显示器",
        "shelf.edge_dock.position_y_label": "垂直位置",
        "shelf.edge_dock.reset_position": "垂直居中",
        "shelf.edge_dock.screen_fallback_note": "之前的显示器已断开，已将置物架移至可用屏幕。"
    ]

    static let zhHant: [String: String] = [
        "shelf.edge_dock.toggle_title": "將置物架停靠到螢幕邊緣",
        "shelf.edge_dock.toggle_sub": "將懸浮置物架固定在螢幕左側或右側邊緣，而不是瀏海下方置中。",
        "shelf.edge_dock.edge_label": "邊緣",
        "shelf.edge_dock.edge_left": "左側",
        "shelf.edge_dock.edge_right": "右側",
        "shelf.edge_dock.display_label": "顯示器",
        "shelf.edge_dock.display_auto": "目前顯示器",
        "shelf.edge_dock.position_y_label": "垂直位置",
        "shelf.edge_dock.reset_position": "垂直置中",
        "shelf.edge_dock.screen_fallback_note": "先前的顯示器已中斷連線，已將置物架移至可用螢幕。"
    ]

    static let es: [String: String] = [
        "shelf.edge_dock.toggle_title": "Acoplar estante al borde",
        "shelf.edge_dock.toggle_sub": "Fija el estante flotante en el borde izquierdo o derecho en lugar de centrarlo bajo la muesca.",
        "shelf.edge_dock.edge_label": "Borde",
        "shelf.edge_dock.edge_left": "Izquierda",
        "shelf.edge_dock.edge_right": "Derecha",
        "shelf.edge_dock.display_label": "Pantalla",
        "shelf.edge_dock.display_auto": "Pantalla activa",
        "shelf.edge_dock.position_y_label": "Posición vertical",
        "shelf.edge_dock.reset_position": "Centrar verticalmente",
        "shelf.edge_dock.screen_fallback_note": "La pantalla anterior se desconectó; el estante se movió a una pantalla disponible."
    ]

    static let de: [String: String] = [
        "shelf.edge_dock.toggle_title": "Ablage am Bildschirmrand andocken",
        "shelf.edge_dock.toggle_sub": "Fixiert die schwebende Ablage am linken oder rechten Rand statt mittig unter der Notch.",
        "shelf.edge_dock.edge_label": "Rand",
        "shelf.edge_dock.edge_left": "Links",
        "shelf.edge_dock.edge_right": "Rechts",
        "shelf.edge_dock.display_label": "Display",
        "shelf.edge_dock.display_auto": "Aktives Display",
        "shelf.edge_dock.position_y_label": "Vertikale Position",
        "shelf.edge_dock.reset_position": "Vertikal zentrieren",
        "shelf.edge_dock.screen_fallback_note": "Vorheriges Display getrennt — Ablage wurde auf einen verfügbaren Bildschirm verschoben."
    ]

    static let fr: [String: String] = [
        "shelf.edge_dock.toggle_title": "Ancrer l'étagère au bord",
        "shelf.edge_dock.toggle_sub": "Maintient l'étagère flottante sur le bord gauche ou droit au lieu du centre sous l'encoche.",
        "shelf.edge_dock.edge_label": "Bord",
        "shelf.edge_dock.edge_left": "Gauche",
        "shelf.edge_dock.edge_right": "Droite",
        "shelf.edge_dock.display_label": "Écran",
        "shelf.edge_dock.display_auto": "Écran actif",
        "shelf.edge_dock.position_y_label": "Position verticale",
        "shelf.edge_dock.reset_position": "Centrer verticalement",
        "shelf.edge_dock.screen_fallback_note": "Écran précédent déconnecté — l'étagère a été déplacée vers un écran disponible."
    ]

    static let ptBR: [String: String] = [
        "shelf.edge_dock.toggle_title": "Fixar prateleira na borda da tela",
        "shelf.edge_dock.toggle_sub": "Mantém a prateleira flutuante na borda esquerda ou direita em vez de centralizada sob o entalhe.",
        "shelf.edge_dock.edge_label": "Borda",
        "shelf.edge_dock.edge_left": "Esquerda",
        "shelf.edge_dock.edge_right": "Direita",
        "shelf.edge_dock.display_label": "Monitor",
        "shelf.edge_dock.display_auto": "Monitor ativo",
        "shelf.edge_dock.position_y_label": "Posição vertical",
        "shelf.edge_dock.reset_position": "Centralizar verticalmente",
        "shelf.edge_dock.screen_fallback_note": "Monitor anterior desconectado — prateleira movida para uma tela disponível."
    ]

    static let it: [String: String] = [
        "shelf.edge_dock.toggle_title": "Ancora il ripiano al bordo",
        "shelf.edge_dock.toggle_sub": "Mantiene il ripiano mobile sul bordo sinistro o destro invece che al centro sotto la tacca.",
        "shelf.edge_dock.edge_label": "Bordo",
        "shelf.edge_dock.edge_left": "Sinistra",
        "shelf.edge_dock.edge_right": "Destra",
        "shelf.edge_dock.display_label": "Schermo",
        "shelf.edge_dock.display_auto": "Schermo attivo",
        "shelf.edge_dock.position_y_label": "Posizione verticale",
        "shelf.edge_dock.reset_position": "Centra verticalmente",
        "shelf.edge_dock.screen_fallback_note": "Schermo precedente scollegato — ripiano spostato su uno schermo disponibile."
    ]
}
