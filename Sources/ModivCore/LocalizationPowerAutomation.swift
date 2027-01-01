import Foundation

/// 10-language table for Power scheduled calibration (Round 78).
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
        "power.cal.schedule.title": "Scheduled Calibration",
        "power.cal.schedule.subtitle": "Schedules periodic calibration checks on AC power only when SMC write privilege is available. Does not actively discharge while plugged in (off by default).",
        "power.cal.schedule.interval": "Interval",
        "power.cal.schedule.interval_days_fmt": "%dd",
        "power.cal.schedule.next_run": "Next run: %@",
        "power.cal.schedule.not_scheduled": "Not scheduled",
        "power.cal.schedule.waiting_ac": "Due now. Waiting for AC power.",
        "power.cal.schedule.privilege_required": "Requires SMC write privilege (root/privileged helper not included). Schedule disabled.",
        "power.cal.schedule.unsupported": "SMC control unsupported on this Mac. Schedule disabled."
    ]

    static let ko: [String: String] = [
        "power.cal.schedule.title": "예약 보정",
        "power.cal.schedule.subtitle": "SMC 쓰기 권한이 있을 때만 전원(AC) 연결 상태에서 주기적 보정을 예약합니다. AC 연결 중 강제 방전은 수행하지 않습니다(기본 꺼짐).",
        "power.cal.schedule.interval": "주기",
        "power.cal.schedule.interval_days_fmt": "%d일",
        "power.cal.schedule.next_run": "다음 실행일: %@",
        "power.cal.schedule.not_scheduled": "예약 없음",
        "power.cal.schedule.waiting_ac": "예약 시각 도달. AC 연결 대기 중.",
        "power.cal.schedule.privilege_required": "SMC 쓰기 권한이 필요합니다(특권 헬퍼 미포함). 예약 보정이 비활성화되었습니다.",
        "power.cal.schedule.unsupported": "SMC 충전 제어 미지원 기종입니다. 예약 보정이 비활성화되었습니다."
    ]

    static let ja: [String: String] = [
        "power.cal.schedule.title": "スケジュール補正",
        "power.cal.schedule.subtitle": "SMC 書込権限がある場合のみ AC 接続時に定期補正を予約します。AC 接続中の強制放電は行いません(既定オフ)。",
        "power.cal.schedule.interval": "周期",
        "power.cal.schedule.interval_days_fmt": "%d日",
        "power.cal.schedule.next_run": "次回実行: %@",
        "power.cal.schedule.not_scheduled": "未設定",
        "power.cal.schedule.waiting_ac": "実行時刻到達。AC 接続待機中。",
        "power.cal.schedule.privilege_required": "SMC 書込権限が必要です(特権ヘルパー非同梱)。スケジュール補正は無効です。",
        "power.cal.schedule.unsupported": "SMC 制御非対応のためスケジュール補正は無効です。"
    ]

    static let zhHans: [String: String] = [
        "power.cal.schedule.title": "定时校准",
        "power.cal.schedule.subtitle": "仅在具备 SMC 写入权限时于交流电源下安排定期校准。插电时不会主动强制放电(默认关)。",
        "power.cal.schedule.interval": "周期",
        "power.cal.schedule.interval_days_fmt": "%d天",
        "power.cal.schedule.next_run": "下次运行：%@",
        "power.cal.schedule.not_scheduled": "未安排",
        "power.cal.schedule.waiting_ac": "已到时间，等待交流电源。",
        "power.cal.schedule.privilege_required": "需要 SMC 写入权限(未内置特权辅助程序)，定时校准已禁用。",
        "power.cal.schedule.unsupported": "此 Mac 不支持 SMC 控制，定时校准已禁用。"
    ]

    static let zhHant: [String: String] = [
        "power.cal.schedule.title": "排程校準",
        "power.cal.schedule.subtitle": "僅在具備 SMC 寫入權限時於交流電源下排程定期校準。插電時不會主動強制放電(預設關)。",
        "power.cal.schedule.interval": "週期",
        "power.cal.schedule.interval_days_fmt": "%d天",
        "power.cal.schedule.next_run": "下次執行：%@",
        "power.cal.schedule.not_scheduled": "未排程",
        "power.cal.schedule.waiting_ac": "已到時間，等待交流電源。",
        "power.cal.schedule.privilege_required": "需要 SMC 寫入權限(未內建特權輔助程式)，排程校準已停用。",
        "power.cal.schedule.unsupported": "此 Mac 不支援 SMC 控制，排程校準已停用。"
    ]

    static let es: [String: String] = [
        "power.cal.schedule.title": "Calibración programada",
        "power.cal.schedule.subtitle": "Programa comprobaciones periódicas con corriente AC solo si hay permiso de escritura SMC. No descarga activamente enchufado (desactivado).",
        "power.cal.schedule.interval": "Intervalo",
        "power.cal.schedule.interval_days_fmt": "%dd",
        "power.cal.schedule.next_run": "Próxima: %@",
        "power.cal.schedule.not_scheduled": "Sin programar",
        "power.cal.schedule.waiting_ac": "Pendiente de conexión AC.",
        "power.cal.schedule.privilege_required": "Requiere permiso de escritura SMC (sin asistente privilegiado). Programación desactivada.",
        "power.cal.schedule.unsupported": "SMC no compatible. Programación desactivada."
    ]

    static let de: [String: String] = [
        "power.cal.schedule.title": "Geplante Kalibrierung",
        "power.cal.schedule.subtitle": "Plant regelmäßige Kalibrierungen am Netzteil nur mit SMC-Schreibrechten. Keine aktive Entladung am Netz (aus).",
        "power.cal.schedule.interval": "Intervall",
        "power.cal.schedule.interval_days_fmt": "%dT",
        "power.cal.schedule.next_run": "Nächste: %@",
        "power.cal.schedule.not_scheduled": "Nicht geplant",
        "power.cal.schedule.waiting_ac": "Fällig. Warte auf Netzteil.",
        "power.cal.schedule.privilege_required": "Erfordert SMC-Schreibrechte (kein privilegierter Helper enthalten). Zeitplan deaktiviert.",
        "power.cal.schedule.unsupported": "SMC nicht unterstützt. Zeitplan deaktiviert."
    ]

    static let fr: [String: String] = [
        "power.cal.schedule.title": "Calibrage programmé",
        "power.cal.schedule.subtitle": "Programme des vérifications périodiques sur secteur uniquement avec droits d'écriture SMC. Ne décharge pas activement branché (désactivé).",
        "power.cal.schedule.interval": "Intervalle",
        "power.cal.schedule.interval_days_fmt": "%dj",
        "power.cal.schedule.next_run": "Prochain : %@",
        "power.cal.schedule.not_scheduled": "Non programmé",
        "power.cal.schedule.waiting_ac": "Échéance atteinte. Attente secteur.",
        "power.cal.schedule.privilege_required": "Requiert les droits d'écriture SMC (assistant privilégié non inclus). Programmation désactivée.",
        "power.cal.schedule.unsupported": "SMC non pris en charge. Programmation désactivée."
    ]

    static let ptBR: [String: String] = [
        "power.cal.schedule.title": "Calibração agendada",
        "power.cal.schedule.subtitle": "Agenda verificações periódicas na energia AC apenas com permissão de gravação SMC. Não descarrega ativamente na tomada (desativado).",
        "power.cal.schedule.interval": "Intervalo",
        "power.cal.schedule.interval_days_fmt": "%dd",
        "power.cal.schedule.next_run": "Próxima: %@",
        "power.cal.schedule.not_scheduled": "Não agendado",
        "power.cal.schedule.waiting_ac": "Aguardando energia AC.",
        "power.cal.schedule.privilege_required": "Requer permissão de gravação SMC (sem auxiliar privilegiado). Agendamento desativado.",
        "power.cal.schedule.unsupported": "SMC não suportado. Agendamento desativado."
    ]

    static let it: [String: String] = [
        "power.cal.schedule.title": "Calibrazione programmata",
        "power.cal.schedule.subtitle": "Programma controlli periodici su AC solo con permessi di scrittura SMC. Non scarica attivamente collegato (disattivata).",
        "power.cal.schedule.interval": "Intervallo",
        "power.cal.schedule.interval_days_fmt": "%dg",
        "power.cal.schedule.next_run": "Prossima: %@",
        "power.cal.schedule.not_scheduled": "Non programmata",
        "power.cal.schedule.waiting_ac": "In attesa di alimentazione AC.",
        "power.cal.schedule.privilege_required": "Richiede permessi di scrittura SMC (helper privilegiato non incluso). Programmazione disattivata.",
        "power.cal.schedule.unsupported": "SMC non supportato. Programmazione disattivata."
    ]
}
