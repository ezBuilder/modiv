import Foundation

/// Built-in snippets are saved with a fixed title. Only what the user reads is translated;
/// titles the user typed are shown as they are.
extension L10nExpanderTables {
    public static func snippetTitle(for storedTitle: String, lang: ResolvedLanguage) -> String {
        guard lang != .ko else { return storedTitle }
        return builtInSnippetTitles[storedTitle]?[lang] ?? storedTitle
    }

    /// Turns the text of an edit field back into the stored title, so saving an untouched field does not rename it.
    /// The text is not trimmed: the field saves on every key press and a space would otherwise vanish while typing.
    public static func storedSnippetTitle(from text: String, lang: ResolvedLanguage) -> String {
        guard lang != .ko else { return text }
        return builtInSnippetTitles.first { $0.value[lang] == text }?.key ?? text
    }

    private static let builtInSnippetTitles: [String: [ResolvedLanguage: String]] = [
        "오늘 날짜 (YYYY-MM-DD)": [
            .en: "Today's date (YYYY-MM-DD)", .ja: "今日の日付 (YYYY-MM-DD)", .zhHans: "今天的日期 (YYYY-MM-DD)",
            .zhHant: "今天的日期 (YYYY-MM-DD)", .es: "Fecha de hoy (AAAA-MM-DD)", .de: "Heutiges Datum (JJJJ-MM-TT)",
            .fr: "Date du jour (AAAA-MM-JJ)", .ptBR: "Data de hoje (AAAA-MM-DD)", .it: "Data di oggi (AAAA-MM-GG)"
        ],
        "현재 날짜와 시각": [
            .en: "Current date and time", .ja: "現在の日付と時刻", .zhHans: "当前日期和时间",
            .zhHant: "目前日期和時間", .es: "Fecha y hora actuales", .de: "Aktuelles Datum und Uhrzeit",
            .fr: "Date et heure actuelles", .ptBR: "Data e hora atuais", .it: "Data e ora attuali"
        ],
        "업무 이메일 인사말": [
            .en: "Work email greeting", .ja: "仕事用メールのあいさつ", .zhHans: "工作邮件问候语",
            .zhHant: "工作郵件問候語", .es: "Saludo de correo de trabajo", .de: "Begrüßung für Arbeits-E-Mails",
            .fr: "Formule d'e-mail professionnel", .ptBR: "Saudação de e-mail de trabalho", .it: "Saluto per e-mail di lavoro"
        ],
        "맞춤 회신 템플릿 (입력칸)": [
            .en: "Custom reply template (fill-in)", .ja: "返信テンプレート (入力欄)", .zhHans: "自定义回复模板 (填空)",
            .zhHant: "自訂回覆範本 (填空)", .es: "Plantilla de respuesta (campos)", .de: "Antwortvorlage (Eingabefelder)",
            .fr: "Modèle de réponse (champs)", .ptBR: "Modelo de resposta (campos)", .it: "Modello di risposta (campi)"
        ],
        "회의 안건 템플릿": [
            .en: "Meeting agenda template", .ja: "会議の議題テンプレート", .zhHans: "会议议程模板",
            .zhHant: "會議議程範本", .es: "Plantilla de orden del día", .de: "Vorlage für Tagesordnung",
            .fr: "Modèle d'ordre du jour", .ptBR: "Modelo de pauta de reunião", .it: "Modello di ordine del giorno"
        ],
        "UUID 생성": [
            .en: "Generate UUID", .ja: "UUID を生成", .zhHans: "生成 UUID",
            .zhHant: "產生 UUID", .es: "Generar UUID", .de: "UUID erzeugen",
            .fr: "Générer un UUID", .ptBR: "Gerar UUID", .it: "Genera UUID"
        ],
        "클립보드 인용 블록": [
            .en: "Clipboard quote block", .ja: "クリップボードの引用ブロック", .zhHans: "剪贴板引用块",
            .zhHant: "剪貼簿引用區塊", .es: "Cita del portapapeles", .de: "Zitatblock aus Zwischenablage",
            .fr: "Citation du presse-papiers", .ptBR: "Citação da área de transferência", .it: "Citazione dagli appunti"
        ]
    ]
}
