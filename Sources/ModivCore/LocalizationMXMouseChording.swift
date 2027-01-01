import Foundation

/// MX Mouse Pro Chording & Cursor Snapping localization tables for all 10 supported languages.
public enum L10nMXMouseChordingTables {
    public static func table(for lang: ResolvedLanguage) -> [String: String] {
        switch lang {
        case .ko: return ko
        case .en: return en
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

    public static let en: [String: String] = [
        "mxmouse.chord.card_title": "Two-Button Chording",
        "mxmouse.chord.enable_title": "Enable Chording",
        "mxmouse.chord.enable_subtitle": "Press two buttons within the window to run a chord action. Single presses still click normally.",
        "mxmouse.chord.window_ms": "Detection window",
        "mxmouse.chord.pairs_title": "Chord pairs",
        "mxmouse.chord.btn.left": "Left",
        "mxmouse.chord.btn.right": "Right",
        "mxmouse.chord.btn.middle": "Middle",
        "mxmouse.chord.btn.back": "Back",
        "mxmouse.chord.btn.forward": "Forward",
        "mxmouse.snap.card_title": "Cursor Snapping",
        "mxmouse.snap.enable_title": "Move cursor to dialog default button",
        "mxmouse.snap.enable_subtitle": "Off by default. Moves the pointer only and never clicks automatically.",
        "mxmouse.snap.cooldown_ms": "Repeat cooldown",
        "mxmouse.snap.no_autoclick_note": "Requires Accessibility permission. Cursor movement runs off the main thread and never performs auto-click."
    ]

    public static let ko: [String: String] = [
        "mxmouse.chord.card_title": "두 버튼 동시 입력 (Chording)",
        "mxmouse.chord.enable_title": "Chording 사용",
        "mxmouse.chord.enable_subtitle": "시간 창 안에 두 버튼을 함께 누르면 지정 동작을 실행합니다. 한쪽만 떼면 일반 클릭으로 복원됩니다.",
        "mxmouse.chord.window_ms": "감지 시간 창",
        "mxmouse.chord.pairs_title": "동시 입력 조합",
        "mxmouse.chord.btn.left": "왼쪽",
        "mxmouse.chord.btn.right": "오른쪽",
        "mxmouse.chord.btn.middle": "가운데",
        "mxmouse.chord.btn.back": "뒤로",
        "mxmouse.chord.btn.forward": "앞으로",
        "mxmouse.snap.card_title": "커서 스내핑 (Cursor Snapping)",
        "mxmouse.snap.enable_title": "대화상자 기본 버튼으로 커서 이동",
        "mxmouse.snap.enable_subtitle": "기본값 꺼짐. 포인터만 이동하며 절대 자동 클릭하지 않습니다.",
        "mxmouse.snap.cooldown_ms": "중복 이동 대기 시간",
        "mxmouse.snap.no_autoclick_note": "손쉬운 사용 권한이 필요합니다. 버튼 탐색과 커서 이동은 메인/이벤트 탭 밖에서 비동기로 처리되며 자동 클릭은 하지 않습니다."
    ]

    public static let ja: [String: String] = [
        "mxmouse.chord.card_title": "2ボタン同時押し (Chording)",
        "mxmouse.chord.enable_title": "Chordingを有効にする",
        "mxmouse.chord.enable_subtitle": "時間内に2つのボタンを押すとアクションを実行します。片方だけ離すと通常のクリックに戻ります。",
        "mxmouse.chord.window_ms": "判定ウィンドウ",
        "mxmouse.chord.pairs_title": "同時押しペア",
        "mxmouse.chord.btn.left": "左",
        "mxmouse.chord.btn.right": "右",
        "mxmouse.chord.btn.middle": "中央",
        "mxmouse.chord.btn.back": "戻る",
        "mxmouse.chord.btn.forward": "進む",
        "mxmouse.snap.card_title": "カーソルスナップ",
        "mxmouse.snap.enable_title": "ダイアログのデフォルトボタンへ移動",
        "mxmouse.snap.enable_subtitle": "既定ではオフです。カーソルを移動するだけで自動クリックは行いません。",
        "mxmouse.snap.cooldown_ms": "再移動の待機時間",
        "mxmouse.snap.no_autoclick_note": "アクセシビリティ権限が必要です。検索と移動はメインスレッド外で実行され、自動クリックは一切行いません。"
    ]

    public static let zhHans: [String: String] = [
        "mxmouse.chord.card_title": "双键同时按下 (Chording)",
        "mxmouse.chord.enable_title": "启用 Chording",
        "mxmouse.chord.enable_subtitle": "在时间窗口内按下两个按键以触发动作；仅松开单键时会恢复为普通点击。",
        "mxmouse.chord.window_ms": "检测时间窗口",
        "mxmouse.chord.pairs_title": "组合键列表",
        "mxmouse.chord.btn.left": "左键",
        "mxmouse.chord.btn.right": "右键",
        "mxmouse.chord.btn.middle": "中键",
        "mxmouse.chord.btn.back": "返回",
        "mxmouse.chord.btn.forward": "前进",
        "mxmouse.snap.card_title": "光标吸附 (Cursor Snapping)",
        "mxmouse.snap.enable_title": "将光标移至对话框默认按钮",
        "mxmouse.snap.enable_subtitle": "默认关闭。仅移动指针，绝不自动点击。",
        "mxmouse.snap.cooldown_ms": "重复移动冷却时间",
        "mxmouse.snap.no_autoclick_note": "需要辅助功能权限。按钮查找与光标移动在后台线程完成，不会自动点击。"
    ]

    public static let zhHant: [String: String] = [
        "mxmouse.chord.card_title": "雙鍵同時按下 (Chording)",
        "mxmouse.chord.enable_title": "啟用 Chording",
        "mxmouse.chord.enable_subtitle": "在時間視窗內按下兩個按鍵以觸發動作；僅放開單鍵時會恢復為一般點擊。",
        "mxmouse.chord.window_ms": "偵測時間視窗",
        "mxmouse.chord.pairs_title": "組合鍵列表",
        "mxmouse.chord.btn.left": "左鍵",
        "mxmouse.chord.btn.right": "右鍵",
        "mxmouse.chord.btn.middle": "中鍵",
        "mxmouse.chord.btn.back": "返回",
        "mxmouse.chord.btn.forward": "前進",
        "mxmouse.snap.card_title": "游標吸附 (Cursor Snapping)",
        "mxmouse.snap.enable_title": "將游標移至對話方塊預設按鈕",
        "mxmouse.snap.enable_subtitle": "預設關閉。僅移動指標，絕不自動點擊。",
        "mxmouse.snap.cooldown_ms": "重複移動冷卻時間",
        "mxmouse.snap.no_autoclick_note": "需要輔助使用權限。按鈕尋找與游標移動會在背景執行緒完成，不會自動點擊。"
    ]

    public static let es: [String: String] = [
        "mxmouse.chord.card_title": "Acorde de dos botones (Chording)",
        "mxmouse.chord.enable_title": "Activar Chording",
        "mxmouse.chord.enable_subtitle": "Pulsa dos botones dentro de la ventana para ejecutar una acción. Un solo toque sigue haciendo clic normal.",
        "mxmouse.chord.window_ms": "Ventana de detección",
        "mxmouse.chord.pairs_title": "Combinaciones",
        "mxmouse.chord.btn.left": "Izquierdo",
        "mxmouse.chord.btn.right": "Derecho",
        "mxmouse.chord.btn.middle": "Central",
        "mxmouse.chord.btn.back": "Atrás",
        "mxmouse.chord.btn.forward": "Adelante",
        "mxmouse.snap.card_title": "Ajuste del cursor",
        "mxmouse.snap.enable_title": "Mover cursor al botón predeterminado",
        "mxmouse.snap.enable_subtitle": "Desactivado por defecto. Solo mueve el puntero y nunca hace clic automático.",
        "mxmouse.snap.cooldown_ms": "Espera entre saltos",
        "mxmouse.snap.no_autoclick_note": "Requiere permiso de Accesibilidad. Se ejecuta fuera del hilo principal y nunca realiza clics automáticos."
    ]

    public static let de: [String: String] = [
        "mxmouse.chord.card_title": "Zwei-Tasten-Chording",
        "mxmouse.chord.enable_title": "Chording aktivieren",
        "mxmouse.chord.enable_subtitle": "Zwei Tasten innerhalb des Zeitfensters drücken, um eine Aktion auszuführen. Einzelklicks bleiben normal.",
        "mxmouse.chord.window_ms": "Erkennungsfenster",
        "mxmouse.chord.pairs_title": "Tastenkombinationen",
        "mxmouse.chord.btn.left": "Links",
        "mxmouse.chord.btn.right": "Rechts",
        "mxmouse.chord.btn.middle": "Mitte",
        "mxmouse.chord.btn.back": "Zurück",
        "mxmouse.chord.btn.forward": "Vorwärts",
        "mxmouse.snap.card_title": "Cursor-Einrasten",
        "mxmouse.snap.enable_title": "Cursor zur Standardschaltfläche bewegen",
        "mxmouse.snap.enable_subtitle": "Standardmäßig aus. Bewegt nur den Zeiger und klickt niemals automatisch.",
        "mxmouse.snap.cooldown_ms": "Wiederholungspause",
        "mxmouse.snap.no_autoclick_note": "Erfordert Bedienungshilfen-Berechtigung. Läuft außerhalb des Hauptthreads ohne automatischen Klick."
    ]

    public static let fr: [String: String] = [
        "mxmouse.chord.card_title": "Accords à deux boutons (Chording)",
        "mxmouse.chord.enable_title": "Activer le Chording",
        "mxmouse.chord.enable_subtitle": "Appuyez sur deux boutons dans la fenêtre pour lancer une action. Un appui simple reste un clic normal.",
        "mxmouse.chord.window_ms": "Fenêtre de détection",
        "mxmouse.chord.pairs_title": "Paires de boutons",
        "mxmouse.chord.btn.left": "Gauche",
        "mxmouse.chord.btn.right": "Droit",
        "mxmouse.chord.btn.middle": "Milieu",
        "mxmouse.chord.btn.back": "Précédent",
        "mxmouse.chord.btn.forward": "Suivant",
        "mxmouse.snap.card_title": "Aimantation du curseur",
        "mxmouse.snap.enable_title": "Déplacer vers le bouton par défaut",
        "mxmouse.snap.enable_subtitle": "Désactivé par défaut. Déplace uniquement le pointeur et ne clique jamais automatiquement.",
        "mxmouse.snap.cooldown_ms": "Délai de répétition",
        "mxmouse.snap.no_autoclick_note": "Requiert l'autorisation Accessibilité. Exécuté hors du thread principal sans clic automatique."
    ]

    public static let ptBR: [String: String] = [
        "mxmouse.chord.card_title": "Acorde de dois botões (Chording)",
        "mxmouse.chord.enable_title": "Ativar Chording",
        "mxmouse.chord.enable_subtitle": "Pressione dois botões dentro da janela para executar uma ação. Um clique único continua normal.",
        "mxmouse.chord.window_ms": "Janela de detecção",
        "mxmouse.chord.pairs_title": "Combinações",
        "mxmouse.chord.btn.left": "Esquerdo",
        "mxmouse.chord.btn.right": "Direito",
        "mxmouse.chord.btn.middle": "Central",
        "mxmouse.chord.btn.back": "Voltar",
        "mxmouse.chord.btn.forward": "Avançar",
        "mxmouse.snap.card_title": "Ajuste do cursor",
        "mxmouse.snap.enable_title": "Mover cursor para o botão padrão",
        "mxmouse.snap.enable_subtitle": "Desativado por padrão. Move apenas o ponteiro e nunca clica automaticamente.",
        "mxmouse.snap.cooldown_ms": "Intervalo entre movimentos",
        "mxmouse.snap.no_autoclick_note": "Requer permissão de Acessibilidade. Executa fora da thread principal e nunca clica automaticamente."
    ]

    public static let it: [String: String] = [
        "mxmouse.chord.card_title": "Accordo a due pulsanti (Chording)",
        "mxmouse.chord.enable_title": "Attiva Chording",
        "mxmouse.chord.enable_subtitle": "Premi due pulsanti nella finestra temporale per eseguire un'azione. Il clic singolo resta normale.",
        "mxmouse.chord.window_ms": "Finestra di rilevamento",
        "mxmouse.chord.pairs_title": "Coppie di pulsanti",
        "mxmouse.chord.btn.left": "Sinistro",
        "mxmouse.chord.btn.right": "Destro",
        "mxmouse.chord.btn.middle": "Centrale",
        "mxmouse.chord.btn.back": "Indietro",
        "mxmouse.chord.btn.forward": "Avanti",
        "mxmouse.snap.card_title": "Aggancio cursore",
        "mxmouse.snap.enable_title": "Sposta cursore sul pulsante predefinito",
        "mxmouse.snap.enable_subtitle": "Disattivato per impostazione predefinita. Sposta solo il puntatore e non clicca mai automaticamente.",
        "mxmouse.snap.cooldown_ms": "Attesa ripetizione",
        "mxmouse.snap.no_autoclick_note": "Richiede l'autorizzazione Accessibilità. Eseguito fuori dal thread principale senza clic automatici."
    ]
}
