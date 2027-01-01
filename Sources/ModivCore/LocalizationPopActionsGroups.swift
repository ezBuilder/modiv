import Foundation

/// Pop Actions action groups 10-language localization tables (`popactions.groups.*`).
public enum L10nPopActionsGroupsTables {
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
        "popactions.groups.title": "액션 그룹",
        "popactions.groups.subtitle": "액션을 한 단계 그룹으로 묶어 팝업 막대를 정리합니다. 그룹을 삭제해도 안의 액션은 유지됩니다.",
        "popactions.groups.name_placeholder": "그룹 이름 (예: 텍스트 정리)",
        "popactions.groups.create": "그룹 만들기",
        "popactions.groups.rename": "이름 변경",
        "popactions.groups.rename_placeholder": "새 그룹 이름",
        "popactions.groups.save": "저장",
        "popactions.groups.cancel": "취소",
        "popactions.groups.delete": "그룹 삭제",
        "popactions.groups.empty": "만든 액션 그룹이 없습니다.",
        "popactions.groups.member_count_fmt": "%d개 액션",
        "popactions.groups.err_empty_name": "그룹 이름을 입력해 주세요.",
        "popactions.groups.no_members": "아래에서 이 그룹에 넣을 액션을 선택하세요.",
        "popactions.groups.built_in_label": "기본 액션",
        "popactions.groups.custom_label": "사용자 액션"
    ]

    public static let enTable: [String: String] = [
        "popactions.groups.title": "Action Groups",
        "popactions.groups.subtitle": "Organize actions into single-level folders in the popup bar. Deleting a group keeps its actions.",
        "popactions.groups.name_placeholder": "Group name (e.g. Text Tools)",
        "popactions.groups.create": "Create Group",
        "popactions.groups.rename": "Rename",
        "popactions.groups.rename_placeholder": "New group name",
        "popactions.groups.save": "Save",
        "popactions.groups.cancel": "Cancel",
        "popactions.groups.delete": "Delete Group",
        "popactions.groups.empty": "No action groups yet.",
        "popactions.groups.member_count_fmt": "%d actions",
        "popactions.groups.err_empty_name": "Please enter a group name.",
        "popactions.groups.no_members": "Select actions below to include in this group.",
        "popactions.groups.built_in_label": "Built-in Actions",
        "popactions.groups.custom_label": "Custom Actions"
    ]

    public static let jaTable: [String: String] = [
        "popactions.groups.title": "アクショングループ",
        "popactions.groups.subtitle": "アクションを1階層のグループにまとめてポップアップバーを整理します。グループを削除してもアクションは保持されます。",
        "popactions.groups.name_placeholder": "グループ名 (例: テキスト整理)",
        "popactions.groups.create": "グループ作成",
        "popactions.groups.rename": "名前を変更",
        "popactions.groups.rename_placeholder": "新しいグループ名",
        "popactions.groups.save": "保存",
        "popactions.groups.cancel": "キャンセル",
        "popactions.groups.delete": "グループ削除",
        "popactions.groups.empty": "作成されたアクショングループはありません。",
        "popactions.groups.member_count_fmt": "%d個のアクション",
        "popactions.groups.err_empty_name": "グループ名を入力してください。",
        "popactions.groups.no_members": "下からこのグループに含めるアクションを選択してください。",
        "popactions.groups.built_in_label": "標準アクション",
        "popactions.groups.custom_label": "カスタムアクション"
    ]

    public static let zhHansTable: [String: String] = [
        "popactions.groups.title": "操作分组",
        "popactions.groups.subtitle": "将操作归入单层分组以整理弹出栏。删除分组不会删除其中的操作。",
        "popactions.groups.name_placeholder": "分组名称（例如：文本工具）",
        "popactions.groups.create": "创建分组",
        "popactions.groups.rename": "重命名",
        "popactions.groups.rename_placeholder": "新分组名称",
        "popactions.groups.save": "保存",
        "popactions.groups.cancel": "取消",
        "popactions.groups.delete": "删除分组",
        "popactions.groups.empty": "尚未创建操作分组。",
        "popactions.groups.member_count_fmt": "%d 个操作",
        "popactions.groups.err_empty_name": "请输入分组名称。",
        "popactions.groups.no_members": "在下方选择要加入此分组的操作。",
        "popactions.groups.built_in_label": "内置操作",
        "popactions.groups.custom_label": "自定义操作"
    ]

    public static let zhHantTable: [String: String] = [
        "popactions.groups.title": "動作群組",
        "popactions.groups.subtitle": "將動作歸入單層群組以整理彈出列。刪除群組不會刪除其中的動作。",
        "popactions.groups.name_placeholder": "群組名稱（例如：文字工具）",
        "popactions.groups.create": "建立群組",
        "popactions.groups.rename": "重新命名",
        "popactions.groups.rename_placeholder": "新群組名稱",
        "popactions.groups.save": "儲存",
        "popactions.groups.cancel": "取消",
        "popactions.groups.delete": "刪除群組",
        "popactions.groups.empty": "尚未建立動作群組。",
        "popactions.groups.member_count_fmt": "%d 個動作",
        "popactions.groups.err_empty_name": "請輸入群組名稱。",
        "popactions.groups.no_members": "在下方選擇要加入此群組的動作。",
        "popactions.groups.built_in_label": "內建動作",
        "popactions.groups.custom_label": "自訂動作"
    ]

    public static let esTable: [String: String] = [
        "popactions.groups.title": "Grupos de acciones",
        "popactions.groups.subtitle": "Organiza las acciones en carpetas de un solo nivel en la barra emergente. Al eliminar un grupo se conservan sus acciones.",
        "popactions.groups.name_placeholder": "Nombre del grupo (ej. Texto)",
        "popactions.groups.create": "Crear grupo",
        "popactions.groups.rename": "Renombrar",
        "popactions.groups.rename_placeholder": "Nuevo nombre del grupo",
        "popactions.groups.save": "Guardar",
        "popactions.groups.cancel": "Cancelar",
        "popactions.groups.delete": "Eliminar grupo",
        "popactions.groups.empty": "Todavia no hay grupos de acciones.",
        "popactions.groups.member_count_fmt": "%d acciones",
        "popactions.groups.err_empty_name": "Introduce un nombre para el grupo.",
        "popactions.groups.no_members": "Selecciona abajo las acciones que quieras incluir.",
        "popactions.groups.built_in_label": "Acciones integradas",
        "popactions.groups.custom_label": "Acciones personalizadas"
    ]

    public static let deTable: [String: String] = [
        "popactions.groups.title": "Aktionsgruppen",
        "popactions.groups.subtitle": "Ordne Aktionen in einstufigen Ordnern in der Popup-Leiste an. Beim Loeschen einer Gruppe bleiben die Aktionen erhalten.",
        "popactions.groups.name_placeholder": "Gruppenname (z. B. Textwerkzeuge)",
        "popactions.groups.create": "Gruppe erstellen",
        "popactions.groups.rename": "Umbenennen",
        "popactions.groups.rename_placeholder": "Neuer Gruppenname",
        "popactions.groups.save": "Speichern",
        "popactions.groups.cancel": "Abbrechen",
        "popactions.groups.delete": "Gruppe loeschen",
        "popactions.groups.empty": "Noch keine Aktionsgruppen vorhanden.",
        "popactions.groups.member_count_fmt": "%d Aktionen",
        "popactions.groups.err_empty_name": "Bitte gib einen Gruppennamen ein.",
        "popactions.groups.no_members": "Waehle unten Aktionen fuer diese Gruppe aus.",
        "popactions.groups.built_in_label": "Integrierte Aktionen",
        "popactions.groups.custom_label": "Eigene Aktionen"
    ]

    public static let frTable: [String: String] = [
        "popactions.groups.title": "Groupes d'actions",
        "popactions.groups.subtitle": "Organisez les actions en dossiers a un seul niveau dans la barre contextuelle. Supprimer un groupe conserve ses actions.",
        "popactions.groups.name_placeholder": "Nom du groupe (ex. Texte)",
        "popactions.groups.create": "Creer un groupe",
        "popactions.groups.rename": "Renommer",
        "popactions.groups.rename_placeholder": "Nouveau nom du groupe",
        "popactions.groups.save": "Enregistrer",
        "popactions.groups.cancel": "Annuler",
        "popactions.groups.delete": "Supprimer le groupe",
        "popactions.groups.empty": "Aucun groupe d'actions pour le moment.",
        "popactions.groups.member_count_fmt": "%d actions",
        "popactions.groups.err_empty_name": "Veuillez saisir un nom de groupe.",
        "popactions.groups.no_members": "Selectionnez ci-dessous les actions a inclure.",
        "popactions.groups.built_in_label": "Actions integrees",
        "popactions.groups.custom_label": "Actions personnalisees"
    ]

    public static let ptBRTable: [String: String] = [
        "popactions.groups.title": "Grupos de acoes",
        "popactions.groups.subtitle": "Organize as acoes em pastas de um unico nivel na barra pop-up. Excluir um grupo mantem suas acoes.",
        "popactions.groups.name_placeholder": "Nome do grupo (ex.: Texto)",
        "popactions.groups.create": "Criar grupo",
        "popactions.groups.rename": "Renomear",
        "popactions.groups.rename_placeholder": "Novo nome do grupo",
        "popactions.groups.save": "Salvar",
        "popactions.groups.cancel": "Cancelar",
        "popactions.groups.delete": "Excluir grupo",
        "popactions.groups.empty": "Nenhum grupo de acoes criado ainda.",
        "popactions.groups.member_count_fmt": "%d acoes",
        "popactions.groups.err_empty_name": "Digite um nome para o grupo.",
        "popactions.groups.no_members": "Selecione abaixo as acoes para incluir neste grupo.",
        "popactions.groups.built_in_label": "Acoes integradas",
        "popactions.groups.custom_label": "Acoes personalizadas"
    ]

    public static let itTable: [String: String] = [
        "popactions.groups.title": "Gruppi di azioni",
        "popactions.groups.subtitle": "Organizza le azioni in cartelle di un solo livello nella barra a comparsa. Eliminare un gruppo mantiene le azioni.",
        "popactions.groups.name_placeholder": "Nome gruppo (es. Testo)",
        "popactions.groups.create": "Crea gruppo",
        "popactions.groups.rename": "Rinomina",
        "popactions.groups.rename_placeholder": "Nuovo nome gruppo",
        "popactions.groups.save": "Salva",
        "popactions.groups.cancel": "Annulla",
        "popactions.groups.delete": "Elimina gruppo",
        "popactions.groups.empty": "Nessun gruppo di azioni creato.",
        "popactions.groups.member_count_fmt": "%d azioni",
        "popactions.groups.err_empty_name": "Inserisci un nome per il gruppo.",
        "popactions.groups.no_members": "Seleziona qui sotto le azioni da includere.",
        "popactions.groups.built_in_label": "Azioni integrate",
        "popactions.groups.custom_label": "Azioni personalizzate"
    ]
}
