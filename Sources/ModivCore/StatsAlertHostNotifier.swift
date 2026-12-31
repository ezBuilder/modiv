import Foundation
import ModivBrokers

/// `modiv.stats` 임계치 알림 이벤트를 `PluginHost.onNotify` 경로로 전달하는 브리지.
/// `activate(host:)` 상태에서만 전달하며, 비활성화/`suspend()`/`teardown()` 이후에는 호출하지 않는다.
@MainActor
public final class StatsAlertHostNotifier {
    private weak var host: PluginHost?
    private var isActive: Bool = false

    public var isNotificationActive: Bool {
        isActive && host != nil
    }

    public init() {}

    public func activate(host: PluginHost) {
        self.host = host
        self.isActive = true
    }

    public func suspend() {
        self.isActive = false
    }

    public func teardown() {
        self.isActive = false
        self.host = nil
    }

    public func deliver(event: StatsAlertEvent) {
        guard isActive, let host else { return }
        let formatted = Self.formatNotification(event: event, lang: host.resolvedLanguage)
        host.onNotify?(formatted.title, formatted.message)
    }

    public func makeNotifier() -> (StatsAlertEvent) -> Void {
        { [weak self] event in
            self?.deliver(event: event)
        }
    }

    public static func formatNotification(
        event: StatsAlertEvent,
        lang: ResolvedLanguage
    ) -> (title: String, message: String) {
        let title = L10n.t("stats.alerts.banner_title", lang: lang)
        let metricKey: String
        switch event.metric {
        case .cpu: metricKey = "stats.alerts.metric_cpu"
        case .memory: metricKey = "stats.alerts.metric_memory"
        case .diskFree: metricKey = "stats.alerts.metric_disk_free"
        case .network: metricKey = "stats.alerts.metric_network"
        case .temperature: metricKey = "stats.alerts.metric_temperature"
        }
        let metricLabel = L10n.t(metricKey, lang: lang)
        let comparator = event.metric.isLowerBound ? "<=" : ">="
        let message = String(
            format: "%@ %.1f%@ (%@ %.0f%@, %.0fs)",
            metricLabel,
            event.value,
            event.metric.unitSymbol,
            comparator,
            event.threshold,
            event.metric.unitSymbol,
            event.sustainedSeconds
        )
        return (title, message)
    }
}
