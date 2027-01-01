import Foundation

/// 10-language table for Power scheduled calibration and auto-discharge (Round 78).
public enum L10nPowerAutomationTables {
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
        "power.autodischarge.title": "Auto Discharge Above Limit",
        "power.autodischarge.subtitle": "Discharge to the limit when above it (off by default). Restores charging on overheat, unplug, or quit.",
        "power.autodischarge.unsupported": "SMC control unsupported on this Mac. Auto discharge disabled.",
        "power.autodischarge.status.idle": "Idle",
        "power.autodischarge.status.discharging": "Discharging to %d%%",
        "power.autodischarge.status.restored": "Charging Restored",
        "power.autodischarge.stop.overheated": "Overheated; charging restored.",
        "power.autodischarge.stop.ac_disconnected": "Unplugged; charging restored.",
        "power.autodischarge.stop.reached_limit": "Reached %d%%; normal control restored.",
        "power.autodischarge.stop.app_terminating": "App closing; charging restored.",
        "power.autodischarge.stop.hardware_unsupported": "Hardware unsupported; disabled.",
        "power.autodischarge.stop.write_failed": "SMC write failed; charging restored.",
        "power.cal.schedule.title": "Scheduled Calibration",
        "power.cal.schedule.subtitle": "Runs calibration periodically only on AC power (off by default).",
        "power.cal.schedule.interval": "Interval",
        "power.cal.schedule.interval_days_fmt": "%dd",
        "power.cal.schedule.next_run": "Next run: %@",
        "power.cal.schedule.not_scheduled": "Not scheduled",
        "power.cal.schedule.waiting_ac": "Due now. Waiting for AC power.",
        "power.cal.schedule.unsupported": "SMC control unsupported on this Mac. Schedule disabled."
    ]

    static let ko: [String: String] = [
        "power.autodischarge.title": "한도 초과 시 자동 방전",
        "power.autodischarge.subtitle": "한도 초과 시 한도까지 방전(기본 꺼짐). 과열·어댑터 분리·종료 시 충전 원복.",
        "power.autodischarge.unsupported": "SMC 충전 제어 미지원 기종입니다. 자동 방전이 비활성화되었습니다.",
        "power.autodischarge.status.idle": "대기",
        "power.autodischarge.status.discharging": "%d%%까지 방전 중",
        "power.autodischarge.status.restored": "충전 원복됨",
        "power.autodischarge.stop.overheated": "과열 감지로 충전 원복됨.",
        "power.autodischarge.stop.ac_disconnected": "어댑터 분리로 충전 원복됨.",
        "power.autodischarge.stop.reached_limit": "한도(%d%%) 도달로 복귀됨.",
        "power.autodischarge.stop.app_terminating": "앱 종료로 충전 원복됨.",
        "power.autodischarge.stop.hardware_unsupported": "하드웨어 미지원으로 비활성화됨.",
        "power.autodischarge.stop.write_failed": "SMC 쓰기 실패로 충전 원복됨.",
        "power.cal.schedule.title": "예약 보정",
        "power.cal.schedule.subtitle": "전원(AC) 연결 시에만 주기적으로 보정 실행(기본 꺼짐).",
        "power.cal.schedule.interval": "주기",
        "power.cal.schedule.interval_days_fmt": "%d일",
        "power.cal.schedule.next_run": "다음 실행일: %@",
        "power.cal.schedule.not_scheduled": "예약 없음",
        "power.cal.schedule.waiting_ac": "예약 시각 도달. AC 연결 대기 중.",
        "power.cal.schedule.unsupported": "SMC 충전 제어 미지원 기종입니다. 예약 보정이 비활성화되었습니다."
    ]

    static let ja: [String: String] = [
        "power.autodischarge.title": "上限超過時の自動放電",
        "power.autodischarge.subtitle": "上限超過時に上限まで放電(既定オフ)。過熱・切断・終了時に充電復元。",
        "power.autodischarge.unsupported": "SMC 制御非対応のため自動放電は無効です。",
        "power.autodischarge.status.idle": "待機",
        "power.autodischarge.status.discharging": "%d%% まで放電中",
        "power.autodischarge.status.restored": "充電復元済み",
        "power.autodischarge.stop.overheated": "過熱のため充電を復元しました。",
        "power.autodischarge.stop.ac_disconnected": "電源切断のため充電を復元しました。",
        "power.autodischarge.stop.reached_limit": "上限(%d%%)に到達しました。",
        "power.autodischarge.stop.app_terminating": "終了に伴い充電を復元しました。",
        "power.autodischarge.stop.hardware_unsupported": "ハードウェア非対応のため無効です。",
        "power.autodischarge.stop.write_failed": "SMC 書込失敗のため復元しました。",
        "power.cal.schedule.title": "スケジュール補正",
        "power.cal.schedule.subtitle": "AC 接続時のみ定期的に補正を実行(既定オフ)。",
        "power.cal.schedule.interval": "周期",
        "power.cal.schedule.interval_days_fmt": "%d日",
        "power.cal.schedule.next_run": "次回実行: %@",
        "power.cal.schedule.not_scheduled": "未設定",
        "power.cal.schedule.waiting_ac": "実行時刻到達。AC 接続待機中。",
        "power.cal.schedule.unsupported": "SMC 制御非対応のためスケジュール補正は無効です。"
    ]

    static let zhHans: [String: String] = [
        "power.autodischarge.title": "超上限自动放电",
        "power.autodischarge.subtitle": "高于上限时放电至上限(默认关)。过热、断开或退出时恢复充电。",
        "power.autodischarge.unsupported": "此 Mac 不支持 SMC 控制，自动放电已禁用。",
        "power.autodischarge.status.idle": "待机",
        "power.autodischarge.status.discharging": "正在放电至 %d%%",
        "power.autodischarge.status.restored": "已恢复充电",
        "power.autodischarge.stop.overheated": "过热，已恢复充电。",
        "power.autodischarge.stop.ac_disconnected": "已断开电源，恢复充电。",
        "power.autodischarge.stop.reached_limit": "已达上限(%d%%)，恢复正常。",
        "power.autodischarge.stop.app_terminating": "应用退出，已恢复充电。",
        "power.autodischarge.stop.hardware_unsupported": "硬件不支持，已禁用。",
        "power.autodischarge.stop.write_failed": "SMC 写入失败，已恢复充电。",
        "power.cal.schedule.title": "定时校准",
        "power.cal.schedule.subtitle": "仅在连接交流电源时定期校准(默认关)。",
        "power.cal.schedule.interval": "周期",
        "power.cal.schedule.interval_days_fmt": "%d天",
        "power.cal.schedule.next_run": "下次运行：%@",
        "power.cal.schedule.not_scheduled": "未安排",
        "power.cal.schedule.waiting_ac": "已到时间，等待交流电源。",
        "power.cal.schedule.unsupported": "此 Mac 不支持 SMC 控制，定时校准已禁用。"
    ]

    static let zhHant: [String: String] = [
        "power.autodischarge.title": "超上限自動放電",
        "power.autodischarge.subtitle": "高於上限時放電至上限(預設關)。過熱、斷線或結束時恢復充電。",
        "power.autodischarge.unsupported": "此 Mac 不支援 SMC 控制，自動放電已停用。",
        "power.autodischarge.status.idle": "待命",
        "power.autodischarge.status.discharging": "正在放電至 %d%%",
        "power.autodischarge.status.restored": "已恢復充電",
        "power.autodischarge.stop.overheated": "過熱，已恢復充電。",
        "power.autodischarge.stop.ac_disconnected": "已中斷電源，恢復充電。",
        "power.autodischarge.stop.reached_limit": "已達上限(%d%%)，恢復正常。",
        "power.autodischarge.stop.app_terminating": "程式結束，已恢復充電。",
        "power.autodischarge.stop.hardware_unsupported": "硬體不支援，已停用。",
        "power.autodischarge.stop.write_failed": "SMC 寫入失敗，已恢復充電。",
        "power.cal.schedule.title": "排程校準",
        "power.cal.schedule.subtitle": "僅在連接交流電源時定期校準(預設關)。",
        "power.cal.schedule.interval": "週期",
        "power.cal.schedule.interval_days_fmt": "%d天",
        "power.cal.schedule.next_run": "下次執行：%@",
        "power.cal.schedule.not_scheduled": "未排程",
        "power.cal.schedule.waiting_ac": "已到時間，等待交流電源。",
        "power.cal.schedule.unsupported": "此 Mac 不支援 SMC 控制，排程校準已停用。"
    ]

    static let es: [String: String] = [
        "power.autodischarge.title": "Descarga automática sobre límite",
        "power.autodischarge.subtitle": "Descarga hasta el límite (desactivado). Restaura la carga si se calienta, desconecta o cierra.",
        "power.autodischarge.unsupported": "SMC no compatible. Descarga automática desactivada.",
        "power.autodischarge.status.idle": "Inactivo",
        "power.autodischarge.status.discharging": "Descargando a %d%%",
        "power.autodischarge.status.restored": "Carga restaurada",
        "power.autodischarge.stop.overheated": "Sobrecalentamiento; carga restaurada.",
        "power.autodischarge.stop.ac_disconnected": "Desconectado; carga restaurada.",
        "power.autodischarge.stop.reached_limit": "Límite %d%% alcanzado.",
        "power.autodischarge.stop.app_terminating": "Cierre de app; carga restaurada.",
        "power.autodischarge.stop.hardware_unsupported": "Hardware no compatible.",
        "power.autodischarge.stop.write_failed": "Error SMC; carga restaurada.",
        "power.cal.schedule.title": "Calibración programada",
        "power.cal.schedule.subtitle": "Calibra periódicamente solo con corriente AC (desactivado).",
        "power.cal.schedule.interval": "Intervalo",
        "power.cal.schedule.interval_days_fmt": "%dd",
        "power.cal.schedule.next_run": "Próxima: %@",
        "power.cal.schedule.not_scheduled": "Sin programar",
        "power.cal.schedule.waiting_ac": "Pendiente de conexión AC.",
        "power.cal.schedule.unsupported": "SMC no compatible. Programación desactivada."
    ]

    static let de: [String: String] = [
        "power.autodischarge.title": "Auto-Entladung über Limit",
        "power.autodischarge.subtitle": "Entlädt bis zum Limit (aus). Stellt Laden bei Hitze, Trennung oder Beenden her.",
        "power.autodischarge.unsupported": "SMC nicht unterstützt. Auto-Entladung deaktiviert.",
        "power.autodischarge.status.idle": "Bereit",
        "power.autodischarge.status.discharging": "Entladen auf %d%%",
        "power.autodischarge.status.restored": "Laden aktiv",
        "power.autodischarge.stop.overheated": "Überhitzt; Laden wiederhergestellt.",
        "power.autodischarge.stop.ac_disconnected": "Getrennt; Laden wiederhergestellt.",
        "power.autodischarge.stop.reached_limit": "Limit %d%% erreicht.",
        "power.autodischarge.stop.app_terminating": "Beendet; Laden wiederhergestellt.",
        "power.autodischarge.stop.hardware_unsupported": "Hardware nicht unterstützt.",
        "power.autodischarge.stop.write_failed": "SMC-Fehler; Laden wiederhergestellt.",
        "power.cal.schedule.title": "Geplante Kalibrierung",
        "power.cal.schedule.subtitle": "Kalibriert regelmäßig nur am Netzteil (aus).",
        "power.cal.schedule.interval": "Intervall",
        "power.cal.schedule.interval_days_fmt": "%dT",
        "power.cal.schedule.next_run": "Nächste: %@",
        "power.cal.schedule.not_scheduled": "Nicht geplant",
        "power.cal.schedule.waiting_ac": "Fällig. Warte auf Netzteil.",
        "power.cal.schedule.unsupported": "SMC nicht unterstützt. Zeitplan deaktiviert."
    ]

    static let fr: [String: String] = [
        "power.autodischarge.title": "Décharge auto au-delà du seuil",
        "power.autodischarge.subtitle": "Décharge jusqu'au seuil (désactivé). Rétablit en cas de surchauffe, débranchement ou fermeture.",
        "power.autodischarge.unsupported": "SMC non pris en charge. Décharge auto désactivée.",
        "power.autodischarge.status.idle": "Inactif",
        "power.autodischarge.status.discharging": "Décharge vers %d%%",
        "power.autodischarge.status.restored": "Charge rétablie",
        "power.autodischarge.stop.overheated": "Surchauffe ; charge rétablie.",
        "power.autodischarge.stop.ac_disconnected": "Débranché ; charge rétablie.",
        "power.autodischarge.stop.reached_limit": "Seuil %d%% atteint.",
        "power.autodischarge.stop.app_terminating": "Fermeture ; charge rétablie.",
        "power.autodischarge.stop.hardware_unsupported": "Matériel non pris en charge.",
        "power.autodischarge.stop.write_failed": "Échec SMC ; charge rétablie.",
        "power.cal.schedule.title": "Calibrage programmé",
        "power.cal.schedule.subtitle": "Calibre périodiquement sur secteur uniquement (désactivé).",
        "power.cal.schedule.interval": "Intervalle",
        "power.cal.schedule.interval_days_fmt": "%dj",
        "power.cal.schedule.next_run": "Prochain : %@",
        "power.cal.schedule.not_scheduled": "Non programmé",
        "power.cal.schedule.waiting_ac": "Échéance atteinte. Attente secteur.",
        "power.cal.schedule.unsupported": "SMC non pris en charge. Programmation désactivée."
    ]

    static let ptBR: [String: String] = [
        "power.autodischarge.title": "Descarga auto acima do limite",
        "power.autodischarge.subtitle": "Descarrega até o limite (desativado). Restaura ao superaquecer, desconectar ou sair.",
        "power.autodischarge.unsupported": "SMC não suportado. Descarga auto desativada.",
        "power.autodischarge.status.idle": "Ocioso",
        "power.autodischarge.status.discharging": "Descarregando para %d%%",
        "power.autodischarge.status.restored": "Carga restaurada",
        "power.autodischarge.stop.overheated": "Superaquecimento; carga restaurada.",
        "power.autodischarge.stop.ac_disconnected": "Desconectado; carga restaurada.",
        "power.autodischarge.stop.reached_limit": "Limite %d%% atingido.",
        "power.autodischarge.stop.app_terminating": "App encerrando; carga restaurada.",
        "power.autodischarge.stop.hardware_unsupported": "Hardware não suportado.",
        "power.autodischarge.stop.write_failed": "Erro SMC; carga restaurada.",
        "power.cal.schedule.title": "Calibração agendada",
        "power.cal.schedule.subtitle": "Calibra periodicamente apenas na energia AC (desativado).",
        "power.cal.schedule.interval": "Intervalo",
        "power.cal.schedule.interval_days_fmt": "%dd",
        "power.cal.schedule.next_run": "Próxima: %@",
        "power.cal.schedule.not_scheduled": "Não agendado",
        "power.cal.schedule.waiting_ac": "Aguardando energia AC.",
        "power.cal.schedule.unsupported": "SMC não suportado. Agendamento desativado."
    ]

    static let it: [String: String] = [
        "power.autodischarge.title": "Scarica auto oltre il limite",
        "power.autodischarge.subtitle": "Scarica fino al limite (disattivato). Ripristina su surriscaldamento, scollegamento o uscita.",
        "power.autodischarge.unsupported": "SMC non supportato. Scarica auto disattivata.",
        "power.autodischarge.status.idle": "Inattivo",
        "power.autodischarge.status.discharging": "Scarica a %d%%",
        "power.autodischarge.status.restored": "Ricarica attiva",
        "power.autodischarge.stop.overheated": "Surriscaldato; ricarica ripristinata.",
        "power.autodischarge.stop.ac_disconnected": "Scollegato; ricarica ripristinata.",
        "power.autodischarge.stop.reached_limit": "Limite %d%% raggiunto.",
        "power.autodischarge.stop.app_terminating": "Chiusura; ricarica ripristinata.",
        "power.autodischarge.stop.hardware_unsupported": "Hardware non supportato.",
        "power.autodischarge.stop.write_failed": "Errore SMC; ricarica ripristinata.",
        "power.cal.schedule.title": "Calibrazione programmata",
        "power.cal.schedule.subtitle": "Calibra periodicamente solo su AC (disattivata).",
        "power.cal.schedule.interval": "Intervallo",
        "power.cal.schedule.interval_days_fmt": "%dg",
        "power.cal.schedule.next_run": "Prossima: %@",
        "power.cal.schedule.not_scheduled": "Non programmata",
        "power.cal.schedule.waiting_ac": "In attesa di alimentazione AC.",
        "power.cal.schedule.unsupported": "SMC non supportato. Programmazione disattivata."
    ]
}
