import Foundation

/// 10-language localization tables for Time Tracker finished calendar event import (`modiv.timetrack`).
public enum L10nTimeTrackCalendarTables {
    public static func table(for lang: ResolvedLanguage) -> [String: String] {
        switch lang {
        case .ko: return koTable
        case .en: return enTable
        case .ja: return jaTable
        case .zhHans: return zhHansTable
        case .zhHant: return zhHantTable
        case .es: return esTable
        case .de: return deTable
        case .fr: return frTable
        case .ptBR: return ptBRTable
        case .it: return itTable
        }
    }

    public static let koTable: [String: String] = [
        "timetrack.calendar_toggle.title": "끝난 캘린더 일정 불러오기",
        "timetrack.calendar_toggle.subtitle": "오늘 끝난 일정 중 고른 항목만 시간 기록에 추가합니다 (기본값 꺼짐)",
        "timetrack.calendar_toggle.permission_required": "캘린더 권한이 필요합니다. 허용 후 끝난 일정을 불러올 수 있습니다.",
        "timetrack.calendar_toggle.request_permission": "권한 요청",
        "timetrack.calendar.section_title": "오늘 끝난 캘린더 일정",
        "timetrack.calendar.refresh": "새로고침",
        "timetrack.calendar.select_all": "전체 선택",
        "timetrack.calendar.clear_selection": "선택 해제",
        "timetrack.calendar.add_selected": "선택 항목 추가",
        "timetrack.calendar.empty": "추가할 수 있는 끝난 일정이 없습니다. 종일·거절·취소 및 중복 일정은 제외됩니다.",
        "timetrack.calendar.overlap_note": "겹침 %@ 제외됨",
        "timetrack.calendar.toast_added": "캘린더 일정 %d건(%@)을 추가했습니다",
        "timetrack.calendar.toast_none_added": "추가할 새 시간이 없습니다"
    ]

    public static let enTable: [String: String] = [
        "timetrack.calendar_toggle.title": "Import finished calendar events",
        "timetrack.calendar_toggle.subtitle": "Only events you select from today are added as time entries (off by default)",
        "timetrack.calendar_toggle.permission_required": "Calendar access is required before loading finished events.",
        "timetrack.calendar_toggle.request_permission": "Request Access",
        "timetrack.calendar.section_title": "Finished Calendar Events Today",
        "timetrack.calendar.refresh": "Refresh",
        "timetrack.calendar.select_all": "Select All",
        "timetrack.calendar.clear_selection": "Clear",
        "timetrack.calendar.add_selected": "Add Selected",
        "timetrack.calendar.empty": "No finished events available to add. All-day, declined, canceled, and already logged events are excluded.",
        "timetrack.calendar.overlap_note": "%@ overlap excluded",
        "timetrack.calendar.toast_added": "Added %d calendar event(s) (%@)",
        "timetrack.calendar.toast_none_added": "No new unlogged time to add"
    ]

    public static let jaTable: [String: String] = [
        "timetrack.calendar_toggle.title": "終了したカレンダー予定を取り込む",
        "timetrack.calendar_toggle.subtitle": "今日終了した予定から選んだ項目のみ時間記録に追加します（既定はオフ）",
        "timetrack.calendar_toggle.permission_required": "終了した予定を読み込むにはカレンダーへのアクセス権限が必要です。",
        "timetrack.calendar_toggle.request_permission": "権限をリクエスト",
        "timetrack.calendar.section_title": "今日終了したカレンダー予定",
        "timetrack.calendar.refresh": "更新",
        "timetrack.calendar.select_all": "すべて選択",
        "timetrack.calendar.clear_selection": "選択解除",
        "timetrack.calendar.add_selected": "選択項目を追加",
        "timetrack.calendar.empty": "追加できる終了済みの予定はありません。終日・辞退・キャンセル・記録済みの予定は除外されます。",
        "timetrack.calendar.overlap_note": "重複 %@ を除外",
        "timetrack.calendar.toast_added": "カレンダー予定 %d 件（%@）を追加しました",
        "timetrack.calendar.toast_none_added": "追加できる新しい時間はありません"
    ]

    public static let zhHansTable: [String: String] = [
        "timetrack.calendar_toggle.title": "导入已结束的日历日程",
        "timetrack.calendar_toggle.subtitle": "仅将您从今天已结束日程中勾选的项目添加到时间记录（默认关闭）",
        "timetrack.calendar_toggle.permission_required": "需要日历访问权限才能加载已结束的日程。",
        "timetrack.calendar_toggle.request_permission": "请求权限",
        "timetrack.calendar.section_title": "今天已结束的日历日程",
        "timetrack.calendar.refresh": "刷新",
        "timetrack.calendar.select_all": "全选",
        "timetrack.calendar.clear_selection": "清除选择",
        "timetrack.calendar.add_selected": "添加所选",
        "timetrack.calendar.empty": "没有可添加的已结束日程。已排除全天、已拒绝、已取消和已记录的日程。",
        "timetrack.calendar.overlap_note": "已排除重叠 %@",
        "timetrack.calendar.toast_added": "已添加 %d 个日历日程（%@）",
        "timetrack.calendar.toast_none_added": "没有可添加的新时长"
    ]

    public static let zhHantTable: [String: String] = [
        "timetrack.calendar_toggle.title": "匯入已結束的行事曆行程",
        "timetrack.calendar_toggle.subtitle": "僅將您從今天已結束行程中勾選的項目加入時間記錄（預設關閉）",
        "timetrack.calendar_toggle.permission_required": "需要行事曆存取權限才能載入已結束的行程。",
        "timetrack.calendar_toggle.request_permission": "請求權限",
        "timetrack.calendar.section_title": "今天已結束的行事曆行程",
        "timetrack.calendar.refresh": "重新整理",
        "timetrack.calendar.select_all": "全選",
        "timetrack.calendar.clear_selection": "清除選取",
        "timetrack.calendar.add_selected": "加入所選",
        "timetrack.calendar.empty": "沒有可加入的已結束行程。已排除整天、已拒絕、已取消及已記錄的行程。",
        "timetrack.calendar.overlap_note": "已排除重疊 %@",
        "timetrack.calendar.toast_added": "已加入 %d 個行事曆行程（%@）",
        "timetrack.calendar.toast_none_added": "沒有可加入的新時間"
    ]

    public static let esTable: [String: String] = [
        "timetrack.calendar_toggle.title": "Importar eventos finalizados del calendario",
        "timetrack.calendar_toggle.subtitle": "Solo se añaden los eventos de hoy que elijas como registros de tiempo (desactivado por defecto)",
        "timetrack.calendar_toggle.permission_required": "Se requiere acceso al calendario para cargar los eventos finalizados.",
        "timetrack.calendar_toggle.request_permission": "Solicitar acceso",
        "timetrack.calendar.section_title": "Eventos finalizados de hoy",
        "timetrack.calendar.refresh": "Actualizar",
        "timetrack.calendar.select_all": "Seleccionar todo",
        "timetrack.calendar.clear_selection": "Limpiar",
        "timetrack.calendar.add_selected": "Añadir seleccionados",
        "timetrack.calendar.empty": "No hay eventos finalizados para añadir. Se excluyen los de todo el día, rechazados, cancelados y ya registrados.",
        "timetrack.calendar.overlap_note": "%@ solapado excluido",
        "timetrack.calendar.toast_added": "Se añadieron %d evento(s) del calendario (%@)",
        "timetrack.calendar.toast_none_added": "No hay tiempo nuevo sin registrar para añadir"
    ]

    public static let deTable: [String: String] = [
        "timetrack.calendar_toggle.title": "Beendete Kalendertermine importieren",
        "timetrack.calendar_toggle.subtitle": "Nur ausgewählte Termine von heute werden als Zeiteinträge hinzugefügt (standardmäßig aus)",
        "timetrack.calendar_toggle.permission_required": "Kalenderzugriff ist erforderlich, um beendete Termine zu laden.",
        "timetrack.calendar_toggle.request_permission": "Zugriff anfordern",
        "timetrack.calendar.section_title": "Heute beendete Kalendertermine",
        "timetrack.calendar.refresh": "Aktualisieren",
        "timetrack.calendar.select_all": "Alle auswählen",
        "timetrack.calendar.clear_selection": "Leeren",
        "timetrack.calendar.add_selected": "Auswahl hinzufügen",
        "timetrack.calendar.empty": "Keine beendeten Termine zum Hinzufügen. Ganztägige, abgelehnte, abgesagte und bereits erfasste Termine werden ausgeschlossen.",
        "timetrack.calendar.overlap_note": "%@ Überschneidung ausgeschlossen",
        "timetrack.calendar.toast_added": "%d Kalendertermin(e) hinzugefügt (%@)",
        "timetrack.calendar.toast_none_added": "Keine neue unerfasste Zeit zum Hinzufügen"
    ]

    public static let frTable: [String: String] = [
        "timetrack.calendar_toggle.title": "Importer les événements terminés du calendrier",
        "timetrack.calendar_toggle.subtitle": "Seuls les événements d'aujourd'hui que vous sélectionnez sont ajoutés (désactivé par défaut)",
        "timetrack.calendar_toggle.permission_required": "L'accès au calendrier est requis pour charger les événements terminés.",
        "timetrack.calendar_toggle.request_permission": "Demander l'accès",
        "timetrack.calendar.section_title": "Événements terminés aujourd'hui",
        "timetrack.calendar.refresh": "Actualiser",
        "timetrack.calendar.select_all": "Tout sélectionner",
        "timetrack.calendar.clear_selection": "Effacer",
        "timetrack.calendar.add_selected": "Ajouter la sélection",
        "timetrack.calendar.empty": "Aucun événement terminé à ajouter. Les événements d'une journée entière, refusés, annulés et déjà enregistrés sont exclus.",
        "timetrack.calendar.overlap_note": "%@ de chevauchement exclu",
        "timetrack.calendar.toast_added": "%d événement(s) ajouté(s) (%@)",
        "timetrack.calendar.toast_none_added": "Aucun nouveau temps non enregistré à ajouter"
    ]

    public static let ptBRTable: [String: String] = [
        "timetrack.calendar_toggle.title": "Importar eventos concluídos do calendário",
        "timetrack.calendar_toggle.subtitle": "Apenas os eventos de hoje que você selecionar são adicionados (desativado por padrão)",
        "timetrack.calendar_toggle.permission_required": "O acesso ao calendário é necessário para carregar eventos concluídos.",
        "timetrack.calendar_toggle.request_permission": "Solicitar acesso",
        "timetrack.calendar.section_title": "Eventos concluídos hoje",
        "timetrack.calendar.refresh": "Atualizar",
        "timetrack.calendar.select_all": "Selecionar tudo",
        "timetrack.calendar.clear_selection": "Limpar",
        "timetrack.calendar.add_selected": "Adicionar selecionados",
        "timetrack.calendar.empty": "Não há eventos concluídos para adicionar. Eventos de dia inteiro, recusados, cancelados e já registrados são excluídos.",
        "timetrack.calendar.overlap_note": "%@ sobreposto excluído",
        "timetrack.calendar.toast_added": "%d evento(s) adicionado(s) (%@)",
        "timetrack.calendar.toast_none_added": "Não há novo tempo não registrado para adicionar"
    ]

    public static let itTable: [String: String] = [
        "timetrack.calendar_toggle.title": "Importa eventi conclusi del calendario",
        "timetrack.calendar_toggle.subtitle": "Solo gli eventi di oggi selezionati vengono aggiunti come voci di tempo (disattivato per impostazione predefinita)",
        "timetrack.calendar_toggle.permission_required": "È necessario l'accesso al calendario per caricare gli eventi conclusi.",
        "timetrack.calendar_toggle.request_permission": "Richiedi accesso",
        "timetrack.calendar.section_title": "Eventi conclusi oggi",
        "timetrack.calendar.refresh": "Aggiorna",
        "timetrack.calendar.select_all": "Seleziona tutto",
        "timetrack.calendar.clear_selection": "Azzera",
        "timetrack.calendar.add_selected": "Aggiungi selezionati",
        "timetrack.calendar.empty": "Nessun evento concluso da aggiungere. Sono esclusi gli eventi giornalieri, rifiutati, annullati e già registrati.",
        "timetrack.calendar.overlap_note": "%@ sovrapposto escluso",
        "timetrack.calendar.toast_added": "Aggiunti %d evento/i del calendario (%@)",
        "timetrack.calendar.toast_none_added": "Nessun nuovo tempo non registrato da aggiungere"
    ]
}
