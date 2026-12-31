import Foundation

/// Built-in Auto Folder rules are saved under fixed names (history and saved rules match on them).
/// Only what the user reads is translated; rules the user named are shown as they are.
extension L10nAutoFolderTables {
    public static func ruleTitle(for storedName: String, lang: ResolvedLanguage) -> String {
        guard lang != .ko else { return storedName }
        return builtInRuleTitles[storedName]?[lang] ?? storedName
    }

    private static let builtInRuleTitles: [String: [ResolvedLanguage: String]] = [
        "다운로드 이미지 자동 분류": [
            .en: "Sort downloaded images",
            .ja: "ダウンロードした画像を整理",
            .zhHans: "整理下载的图片",
            .zhHant: "整理下載的圖片",
            .es: "Ordenar imágenes descargadas",
            .de: "Geladene Bilder sortieren",
            .fr: "Trier les images téléchargées",
            .ptBR: "Organizar imagens baixadas",
            .it: "Ordina le immagini scaricate"
        ],
        "바탕화면 스크린샷 정리": [
            .en: "Tidy desktop screenshots",
            .ja: "デスクトップのスクリーンショットを整理",
            .zhHans: "整理桌面截屏",
            .zhHant: "整理桌面截圖",
            .es: "Ordenar capturas del escritorio",
            .de: "Bildschirmfotos auf dem Schreibtisch aufräumen",
            .fr: "Ranger les captures du bureau",
            .ptBR: "Organizar capturas da mesa",
            .it: "Riordina gli screenshot sulla scrivania"
        ],
        "30일 지난 DMG/PKG 휴지통": [
            .en: "Trash DMG/PKG older than 30 days",
            .ja: "30日を過ぎた DMG/PKG をゴミ箱へ",
            .zhHans: "将超过 30 天的 DMG/PKG 移到废纸篓",
            .zhHant: "將超過 30 天的 DMG/PKG 移到垃圾桶",
            .es: "Mover a la papelera DMG/PKG de más de 30 días",
            .de: "DMG/PKG nach 30 Tagen in den Papierkorb",
            .fr: "Mettre à la corbeille les DMG/PKG de plus de 30 jours",
            .ptBR: "Mover para o Lixo DMG/PKG com mais de 30 dias",
            .it: "Sposta nel Cestino DMG/PKG più vecchi di 30 giorni"
        ],
        "100MB 이상 대용량 파일 태그": [
            .en: "Tag files of 100 MB or more",
            .ja: "100MB 以上のファイルにタグを付ける",
            .zhHans: "为 100MB 以上的文件添加标签",
            .zhHant: "為 100MB 以上的檔案加上標籤",
            .es: "Etiquetar archivos de 100 MB o más",
            .de: "Dateien ab 100 MB taggen",
            .fr: "Marquer les fichiers de 100 Mo ou plus",
            .ptBR: "Etiquetar arquivos de 100 MB ou mais",
            .it: "Aggiungi un tag ai file da 100 MB in su"
        ]
    ]
}
