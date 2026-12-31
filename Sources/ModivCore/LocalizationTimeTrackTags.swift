import Foundation

/// Built-in Time Tracker project tags are stored as fixed identifiers (rules, totals and CSV filters match on them).
/// Only what the user reads is translated; tags the user typed are shown as they are.
extension L10nTimeTrackTables {
    public static let builtInProjectTags: [String] = projectTagTitles.keys.sorted()

    public static func projectTitle(for storedTag: String, lang: ResolvedLanguage) -> String {
        guard lang != .ko else { return storedTag }
        return projectTagTitles[storedTag]?[lang] ?? storedTag
    }

    /// Turns the text of an edit field back into the stored tag, so saving an untouched field does not rename it.
    public static func storedProjectTag(from text: String, lang: ResolvedLanguage) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard lang != .ko else { return trimmed }
        return projectTagTitles.first { $0.value[lang] == trimmed }?.key ?? trimmed
    }

    private static let projectTagTitles: [String: [ResolvedLanguage: String]] = [
        "기본": [
            .en: "Default", .ja: "デフォルト", .zhHans: "默认", .zhHant: "預設",
            .es: "Predeterminado", .de: "Standard", .fr: "Par défaut", .ptBR: "Padrão", .it: "Predefinito"
        ],
        "일반": [
            .en: "General", .ja: "一般", .zhHans: "常规", .zhHant: "一般",
            .es: "General", .de: "Allgemein", .fr: "Général", .ptBR: "Geral", .it: "Generale"
        ],
        "macOS 개발": [
            .en: "macOS Development", .ja: "macOS 開発", .zhHans: "macOS 开发", .zhHant: "macOS 開發",
            .es: "Desarrollo macOS", .de: "macOS-Entwicklung", .fr: "Développement macOS", .ptBR: "Desenvolvimento macOS", .it: "Sviluppo macOS"
        ],
        "개발": [
            .en: "Development", .ja: "開発", .zhHans: "开发", .zhHant: "開發",
            .es: "Desarrollo", .de: "Entwicklung", .fr: "Développement", .ptBR: "Desenvolvimento", .it: "Sviluppo"
        ],
        "코드": [
            .en: "Code", .ja: "コード", .zhHans: "代码", .zhHant: "程式碼",
            .es: "Código", .de: "Code", .fr: "Code", .ptBR: "Código", .it: "Codice"
        ],
        "터미널": [
            .en: "Terminal", .ja: "ターミナル", .zhHans: "终端", .zhHant: "終端機",
            .es: "Terminal", .de: "Terminal", .fr: "Terminal", .ptBR: "Terminal", .it: "Terminale"
        ],
        "UI 디자인": [
            .en: "UI Design", .ja: "UI デザイン", .zhHans: "UI 设计", .zhHant: "UI 設計",
            .es: "Diseño de UI", .de: "UI-Design", .fr: "Design d'interface", .ptBR: "Design de UI", .it: "Design UI"
        ],
        "디자인": [
            .en: "Design", .ja: "デザイン", .zhHans: "设计", .zhHant: "設計",
            .es: "Diseño", .de: "Design", .fr: "Design", .ptBR: "Design", .it: "Design"
        ],
        "문서": [
            .en: "Documents", .ja: "書類", .zhHans: "文档", .zhHant: "文件",
            .es: "Documentos", .de: "Dokumente", .fr: "Documents", .ptBR: "Documentos", .it: "Documenti"
        ],
        "지식 베이스": [
            .en: "Knowledge Base", .ja: "ナレッジベース", .zhHans: "知识库", .zhHant: "知識庫",
            .es: "Base de conocimiento", .de: "Wissensdatenbank", .fr: "Base de connaissances", .ptBR: "Base de conhecimento", .it: "Base di conoscenza"
        ],
        "팀 협업": [
            .en: "Team Collaboration", .ja: "チーム共同作業", .zhHans: "团队协作", .zhHant: "團隊協作",
            .es: "Colaboración en equipo", .de: "Teamarbeit", .fr: "Collaboration d'équipe", .ptBR: "Colaboração em equipe", .it: "Collaborazione di squadra"
        ],
        "협업": [
            .en: "Collaboration", .ja: "共同作業", .zhHans: "协作", .zhHant: "協作",
            .es: "Colaboración", .de: "Zusammenarbeit", .fr: "Collaboration", .ptBR: "Colaboração", .it: "Collaborazione"
        ],
        "회의": [
            .en: "Meetings", .ja: "会議", .zhHans: "会议", .zhHant: "會議",
            .es: "Reuniones", .de: "Besprechungen", .fr: "Réunions", .ptBR: "Reuniões", .it: "Riunioni"
        ],
        "웹": [
            .en: "Web", .ja: "ウェブ", .zhHans: "网页", .zhHant: "網頁",
            .es: "Web", .de: "Web", .fr: "Web", .ptBR: "Web", .it: "Web"
        ]
    ]
}
