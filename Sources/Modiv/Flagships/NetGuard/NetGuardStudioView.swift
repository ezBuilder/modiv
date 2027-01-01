import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - NetGuardFlagshipModule (#20 Network & Startup Audit)

@MainActor
public struct NetGuardFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.netGuardID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(NetGuardStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(NetGuardPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let lang = AppLanguage.system.resolved()
        if let wifi = NetGuardBroker.shared.cachedWiFiSnapshot() {
            return L10n.tf("netguard.menubar.snr_fmt", lang: lang, wifi.snrDB)
        }
        return L10n.t("netguard.menubar.default", lang: lang)
    }

    public func estimatedMemoryBytes() -> UInt64 {
        NetGuardBroker.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        guard host.brokerGrants(pluginID: Self.pluginID).contains("netguard.connections") else {
            NetGuardBroker.shared.suspend()
            return
        }
        NetGuardBroker.shared.activate(authorizedConnections: { Self.connections(force: false) })
    }

    nonisolated static func connections(force: Bool) -> ConnectionScanResult? {
        try? NativeBrokerHub.shared.performDecodable(
            moduleID: FlagshipCatalog.netGuardID, command: "netguard.connections",
            arguments: ["force": force ? "true" : "false"], as: ConnectionScanResult.self)
    }

    public func suspend() {
        NetGuardBroker.shared.suspend()
    }

    public func teardown() {
        NetGuardBroker.shared.teardown()
    }
}

enum NetGuardTab: String, CaseIterable, Identifiable {
    case connections
    case persistence
    case wifi

    var id: String { rawValue }

    func title(lang: ResolvedLanguage) -> String {
        switch self {
        case .connections: return L10n.t("netguard.tab.connections", lang: lang)
        case .persistence: return L10n.t("netguard.tab.persistence", lang: lang)
        case .wifi: return L10n.t("netguard.tab.wifi", lang: lang)
        }
    }
}

struct NetGuardStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    private let skipInitialAutoScan: Bool

    @State private var tab: NetGuardTab
    @State private var connectionsResult: ConnectionScanResult
    @State private var persistenceResult: PersistenceScanResult
    @State private var wifi: WiFiDiagnosticsSnapshot?
    @State private var isScanning: Bool = false

    // Connections controls
    @State private var connectionQuery: String = ""
    @State private var groupByProcess: Bool = true
    @State private var scopeFilter: NetworkAddressScope? = nil

    // Persistence controls
    @State private var persistenceQuery: String = ""
    @State private var onlyAttention: Bool = false
    @State private var onlyChanged: Bool = false

    init(
        host: PluginHost,
        appState: ModivAppState,
        availableWidth: CGFloat,
        initialTab: NetGuardTab = .connections,
        initialSnapshot: NetGuardAuditSnapshot? = nil
    ) {
        self.host = host
        self.appState = appState
        self.availableWidth = availableWidth
        self.skipInitialAutoScan = (initialSnapshot != nil)
        let snap = initialSnapshot ?? NetGuardBroker.shared.cachedSnapshot()
        _tab = State(initialValue: initialTab)
        _connectionsResult = State(initialValue: snap.connectionsResult)
        _persistenceResult = State(initialValue: snap.persistenceResult)
        _wifi = State(initialValue: snap.wifi)
    }

    private var lang: ResolvedLanguage { appState.lang }

    private var measuredConnections: Bool {
        switch connectionsResult.status {
        case .succeeded, .noConnections: return true
        case .idle, .failed, .timedOut: return false
        }
    }

    private var externalCount: Int {
        connectionsResult.connections.filter(\.isExternal).count
    }

    private var privateCount: Int {
        connectionsResult.connections.filter { $0.remoteScope == .privateNetwork }.count
    }

    private var attentionPersistenceCount: Int {
        persistenceResult.items.filter(\.needsAttention).count
    }

    private var interpreterPersistenceCount: Int {
        persistenceResult.items.filter { $0.interpreterInfo != nil }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            auditNoticeBanner
            kpiRow
            tabAndActionBar

            ScrollView(.vertical, showsIndicators: false) {
                switch tab {
                case .connections:
                    connectionsSection
                case .persistence:
                    persistenceSection
                case .wifi:
                    wifiSection
                }
            }
        }
        .onAppear {
            if !skipInitialAutoScan {
                refreshAll(force: false)
            }
        }
    }

    // MARK: - Top Notice & KPIs

    private var auditNoticeBanner: some View {
        HStack(spacing: 8) {
            StatusPill(
                label: L10n.t("netguard.audit_badge", lang: lang),
                icon: "checkmark.shield",
                tone: .accent
            )
            Text(L10n.t("netguard.audit_notice", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(M.over, in: M.shape(10))
    }

    private var kpiRow: some View {
        HStack(spacing: 12) {
            FlagshipKPITile(
                icon: "network",
                tint: M.accent,
                title: L10n.t("netguard.kpi.external_title", lang: lang),
                value: measuredConnections ? "\(externalCount)" : "--",
                subtitle: measuredConnections
                    ? L10n.tf("netguard.kpi.external_sub_fmt", lang: lang, connectionsResult.connections.count, privateCount)
                    : L10n.t("netguard.conn.idle_hint", lang: lang)
            )
            FlagshipKPITile(
                icon: "shield.lefthalf.filled",
                tint: attentionPersistenceCount > 0 ? M.warn : M.ok,
                title: L10n.t("netguard.kpi.persistence_title", lang: lang),
                value: "\(persistenceResult.items.count)",
                subtitle: L10n.tf("netguard.kpi.persistence_sub_fmt", lang: lang, attentionPersistenceCount, interpreterPersistenceCount)
            )
            FlagshipKPITile(
                icon: "wifi",
                tint: M.ok,
                title: L10n.t("netguard.kpi.wifi_title", lang: lang),
                value: wifi.map { "\($0.snrDB) dB" } ?? "--",
                subtitle: wifi.map { L10n.t($0.qualityKey, lang: lang) } ?? L10n.t("netguard.kpi.wifi_offline", lang: lang)
            )
        }
        // 타일은 줄 높이에 맞춰 늘어나므로, 아래 스크롤 영역과 남는 높이를 나눠 갖지 않게 줄을 내용 높이로 묶는다.
        .fixedSize(horizontal: false, vertical: true)
    }

    private var tabAndActionBar: some View {
        HStack(spacing: 6) {
            ForEach(NetGuardTab.allCases) { item in
                let active = tab == item
                Button { tab = item } label: {
                    Text(item.title(lang: lang))
                        .font(M.Fonts.label)
                        .fontWeight(.semibold)
                        .foregroundStyle(active ? .white : M.ink)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(active ? M.primaryFill : M.over, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Action(
                "arrow.clockwise",
                isScanning ? L10n.t("netguard.action.scanning", lang: lang) : L10n.t("netguard.action.rescan", lang: lang),
                kind: .soft
            ) {
                refreshAll(force: true)
            }
            .disabled(isScanning)
        }
    }

    // MARK: - 1. Connections Tab

    private var connectionsSection: some View {
        let filtered = NetGuardLogic.filterConnections(
            connectionsResult.connections,
            query: connectionQuery,
            scopeFilter: scopeFilter
        )
        let groups = NetGuardLogic.groupConnectionsByProcess(filtered)

        return FlagshipSectionCard(
            title: L10n.t("netguard.conn.section_title", lang: lang),
            icon: "antenna.radiowaves.left.and.right",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 10) {
                infoBanner(
                    icon: "person.badge.shield.checkmark",
                    text: L10n.t("netguard.conn.privilege_notice", lang: lang),
                    tint: M.sub
                )

                // Search + Group toggle
                HStack(spacing: 8) {
                    searchField(
                        placeholder: L10n.t("netguard.conn.search_placeholder", lang: lang),
                        text: $connectionQuery
                    )
                    Button {
                        groupByProcess.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Glyph(groupByProcess ? "rectangle.3.group" : "list.bullet", 11.5)
                            Text(L10n.t(groupByProcess ? "netguard.conn.view_grouped" : "netguard.conn.view_flat", lang: lang))
                                .font(M.Fonts.caption)
                                .fontWeight(.semibold)
                        }
                        .foregroundStyle(M.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(M.over, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                // Scope filter chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        scopeChip(label: L10n.t("netguard.conn.filter_all", lang: lang), scope: nil)
                        ForEach([NetworkAddressScope.publicExternal, .privateNetwork, .linkLocal, .ipv6ULA, .loopback], id: \.self) { scope in
                            scopeChip(label: L10n.t(scope.l10nKey, lang: lang), scope: scope)
                        }
                    }
                }

                // Status / content
                switch connectionsResult.status {
                case .idle:
                    Text(L10n.t("netguard.conn.idle_hint", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                case .failed(let reason):
                    infoBanner(
                        icon: "exclamationmark.triangle.fill",
                        text: L10n.tf("netguard.conn.failed_fmt", lang: lang, reason),
                        tint: M.danger
                    )
                case .timedOut(let seconds):
                    infoBanner(
                        icon: "clock.badge.exclamationmark",
                        text: L10n.tf("netguard.conn.timed_out_fmt", lang: lang, seconds),
                        tint: M.warn
                    )
                case .noConnections:
                    Text(L10n.t("netguard.conn.empty_none", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                case .succeeded:
                    if filtered.isEmpty {
                        Text(L10n.t("netguard.conn.empty_filtered", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                    } else if groupByProcess {
                        VStack(spacing: 8) {
                            ForEach(groups.prefix(25)) { group in
                                processGroupCard(group)
                            }
                        }
                    } else {
                        VStack(spacing: 6) {
                            ForEach(filtered.prefix(40)) { row in
                                flatConnectionRow(row)
                            }
                        }
                    }
                }
            }
        }
    }

    private func scopeChip(label: String, scope: NetworkAddressScope?) -> some View {
        let active = scopeFilter == scope
        return Button {
            scopeFilter = scope
        } label: {
            Text(label)
                .font(M.Fonts.small)
                .fontWeight(.semibold)
                .foregroundStyle(active ? .white : M.ink)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(active ? M.primaryFill : M.over, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func processGroupCard(_ group: ProcessConnectionGroup) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(group.processName)
                    .font(M.Fonts.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                let pidText = group.pids.prefix(3).map(String.init).joined(separator: ", ")
                Text(L10n.tf("netguard.conn.pids_fmt", lang: lang, pidText))
                    .font(M.Fonts.mono(10.5))
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
                Spacer(minLength: 4)
                StatusPill(
                    label: L10n.tf("netguard.conn.group_summary_fmt", lang: lang, group.connections.count, group.externalCount),
                    tone: group.externalCount > 0 ? .accent : .neutral
                )
            }

            VStack(spacing: 4) {
                ForEach(group.connections.prefix(6)) { row in
                    HStack(spacing: 8) {
                        Text(row.remoteEndpoint.isEmpty ? row.localEndpoint : row.remoteEndpoint)
                            .font(M.Fonts.mono(11))
                            .foregroundStyle(row.isExternal ? M.accent : M.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        StatusPill(label: L10n.t(row.remoteScope.l10nKey, lang: lang), tone: toneForScope(row.remoteScope))
                        StatusPill(label: row.state, tone: .neutral)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(M.card, in: M.shape(7))
                }
            }
        }
        .padding(10)
        .background(M.over, in: M.shape(10))
    }

    private func flatConnectionRow(_ row: NetworkConnectionRow) -> some View {
        HStack(spacing: 8) {
            Text(row.processName)
                .font(M.Fonts.label)
                .fontWeight(.semibold)
                .foregroundStyle(M.ink)
                .frame(width: 120, alignment: .leading)
                .lineLimit(1)
            Text("PID \(row.pid)")
                .font(M.Fonts.mono(10.5))
                .foregroundStyle(M.sub)
                .frame(width: 68, alignment: .leading)
            Text(row.remoteEndpoint.isEmpty ? row.localEndpoint : row.remoteEndpoint)
                .font(M.Fonts.mono(11))
                .foregroundStyle(row.isExternal ? M.accent : M.ink)
                .lineLimit(1)
            Spacer(minLength: 4)
            StatusPill(label: L10n.t(row.remoteScope.l10nKey, lang: lang), tone: toneForScope(row.remoteScope))
            StatusPill(label: row.state, tone: .neutral)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(M.over, in: M.shape(8))
    }

    // MARK: - 2. Persistence Tab

    private var persistenceSection: some View {
        let filtered = NetGuardLogic.filterPersistenceItems(
            persistenceResult.items,
            query: persistenceQuery,
            onlyAttention: onlyAttention,
            onlyChanged: onlyChanged,
            diff: persistenceResult.diff
        )

        return FlagshipSectionCard(
            title: L10n.t("netguard.pers.section_title", lang: lang),
            icon: "checkmark.shield.fill",
            tint: FlagshipPalette.indigo
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if persistenceResult.hasUnreadableEntries {
                    infoBanner(
                        icon: "exclamationmark.triangle.fill",
                        text: L10n.tf(
                            "netguard.pers.unreadable_banner_fmt",
                            lang: lang,
                            persistenceResult.unreadableDirectoryCount,
                            persistenceResult.unreadablePlistCount
                        ),
                        tint: M.warn
                    )
                }

                if persistenceResult.timedOut {
                    infoBanner(
                        icon: "clock.badge.exclamationmark",
                        text: L10n.t("netguard.pers.timeout_banner", lang: lang),
                        tint: M.warn
                    )
                }

                diffSummaryBanner
                if persistenceResult.diff.hasBaseline, !persistenceResult.diff.isEmpty, !persistenceResult.timedOut {
                    Action("checkmark.circle.fill", L10n.t("netguard.pers.ack_changes", lang: lang), kind: .soft) {
                        acknowledgeChanges()
                    }
                }

                searchField(
                    placeholder: L10n.t("netguard.pers.search_placeholder", lang: lang),
                    text: $persistenceQuery
                )

                FlagshipToggleRow(
                    icon: "exclamationmark.triangle.fill",
                    tint: M.warn,
                    title: L10n.t("netguard.pers.filter_attention_title", lang: lang),
                    subtitle: L10n.t("netguard.pers.filter_attention_sub", lang: lang),
                    isOn: $onlyAttention
                )

                if persistenceResult.diff.hasBaseline {
                    FlagshipToggleRow(
                        icon: "arrow.triangle.2.circlepath",
                        tint: M.accent,
                        title: L10n.t("netguard.pers.filter_changed_title", lang: lang),
                        subtitle: L10n.tf(
                            "netguard.pers.diff_summary_fmt",
                            lang: lang,
                            persistenceResult.diff.added.count,
                            persistenceResult.diff.modified.count,
                            persistenceResult.diff.removed.count
                        ),
                        isOn: $onlyChanged
                    )
                }

                if filtered.isEmpty {
                    Text(L10n.t("netguard.pers.empty_filtered", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                } else {
                    VStack(spacing: 6) {
                        ForEach(filtered.prefix(40)) { item in
                            persistenceRow(item)
                        }
                    }
                }

                if !persistenceResult.diff.removed.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.t("netguard.pers.removed_section_title", lang: lang))
                            .font(M.Fonts.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(M.sub)
                            .padding(.top, 4)

                        ForEach(persistenceResult.diff.removed.prefix(15)) { removed in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(removed.label)
                                        .font(M.Fonts.label)
                                        .foregroundStyle(M.sub)
                                        .lineLimit(1)
                                    Text(removed.plistPath)
                                        .font(M.Fonts.mono(10))
                                        .foregroundStyle(M.sub)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                StatusPill(label: L10n.t("netguard.pers.badge_removed", lang: lang), tone: .neutral)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(M.over, in: M.shape(9))
                        }
                    }
                }
            }
        }
    }

    private var diffSummaryBanner: some View {
        let diff = persistenceResult.diff
        let text: String
        let tint: Color
        if !diff.hasBaseline {
            text = L10n.t("netguard.pers.diff_first_baseline", lang: lang)
            tint = M.sub
        } else if diff.isEmpty {
            text = L10n.t("netguard.pers.diff_no_changes", lang: lang)
            tint = M.ok
        } else {
            text = L10n.tf("netguard.pers.diff_summary_fmt", lang: lang, diff.added.count, diff.modified.count, diff.removed.count)
            tint = M.accent
        }
        return infoBanner(icon: "clock.arrow.circlepath", text: text, tint: tint)
    }

    private func persistenceRow(_ item: PersistenceItem) -> some View {
        let changeKind = persistenceResult.diff.changeKind(forPlistPath: item.plistPath)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.label)
                            .font(M.Fonts.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
                        if changeKind == .added {
                            StatusPill(label: L10n.t("netguard.pers.badge_added", lang: lang), tone: .accent)
                        } else if changeKind == .modified {
                            StatusPill(label: L10n.t("netguard.pers.badge_modified", lang: lang), tone: .warn)
                        }
                    }
                    Text(item.executablePath.isEmpty ? item.plistPath : item.executablePath)
                        .font(M.Fonts.mono(10))
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                StatusPill(
                    label: L10n.t(item.trustLevel.l10nKey, lang: lang),
                    tone: toneForTrust(item.trustLevel)
                )
            }

            if let interp = item.interpreterInfo {
                HStack(spacing: 8) {
                    Glyph("terminal", 11)
                        .foregroundStyle(M.warn)
                    Text(interpreterSummaryText(interp))
                        .font(M.Fonts.mono(10))
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    StatusPill(
                        label: L10n.t(interp.status.l10nKey, lang: lang),
                        tone: interp.status == .scriptMissing ? .danger : .warn
                    )
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(M.card, in: M.shape(7))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(M.over, in: M.shape(9))
    }

    private func interpreterSummaryText(_ info: InterpreterScriptInfo) -> String {
        if let scriptPath = info.scriptPath, !scriptPath.isEmpty {
            return L10n.tf("netguard.pers.script_label_fmt", lang: lang, info.interpreterName, scriptPath)
        }
        switch info.status {
        case .inlineCommand:
            return L10n.tf("netguard.pers.script_inline_fmt", lang: lang, info.interpreterName)
        case .unknownTarget, .scriptMissing, .scriptPresent:
            return L10n.tf("netguard.pers.script_unknown_fmt", lang: lang, info.interpreterName)
        }
    }

    // MARK: - 3. Wi-Fi Tab

    private var wifiSection: some View {
        FlagshipSectionCard(
            title: L10n.t("netguard.wifi.section_title", lang: lang),
            icon: "wifi",
            tint: M.ok
        ) {
            if let w = wifi {
                VStack(spacing: 8) {
                    FlagshipMetricRow(label: "SSID", value: w.ssid.isEmpty ? L10n.t("netguard.wifi.connected", lang: lang) : w.ssid, monospaced: false)
                    FlagshipMetricRow(label: L10n.t("netguard.wifi.channel_band", lang: lang), value: "Ch \(w.channel) · \(w.bandLabel)")
                    FlagshipMetricRow(label: L10n.t("netguard.wifi.rssi", lang: lang), value: "\(w.rssiDBm) dBm")
                    FlagshipMetricRow(label: L10n.t("netguard.wifi.noise_snr", lang: lang), value: "\(w.noiseDBm) dBm / \(w.snrDB) dB (\(L10n.t(w.qualityKey, lang: lang)))")
                    FlagshipMetricRow(label: L10n.t("netguard.wifi.tx_rate", lang: lang), value: String(format: "%.0f Mbps", w.transmitRateMbps))
                    FlagshipMetricRow(label: L10n.t("netguard.wifi.security", lang: lang), value: L10n.t(w.securityLabel, lang: lang), monospaced: false)
                }
            } else {
                Text(L10n.t("netguard.wifi.no_interface", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
            }
        }
    }

    // MARK: - Shared Helpers

    private func searchField(placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 6) {
            Glyph("magnifyingglass", 12)
                .foregroundStyle(M.sub)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(M.Fonts.label)
                .foregroundStyle(M.ink)
            if !text.wrappedValue.isEmpty {
                Button {
                    text.wrappedValue = ""
                } label: {
                    Glyph("xmark.circle.fill", 12)
                        .foregroundStyle(M.sub)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(M.over, in: M.shape(8))
    }

    private func infoBanner(icon: String, text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Glyph(icon, 12)
                .foregroundStyle(tint)
                .padding(.top, 1)
            Text(text)
                .font(M.Fonts.caption)
                .foregroundStyle(tint == M.sub ? M.sub : tint)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background((tint == M.sub ? M.over : tint.opacity(0.11)), in: M.shape(8))
    }

    private func toneForScope(_ scope: NetworkAddressScope) -> StatusPill.Tone {
        switch scope {
        case .publicExternal: return .accent
        case .privateNetwork: return .ok
        case .linkLocal, .ipv6ULA: return .warn
        case .loopback, .unknown: return .neutral
        }
    }

    private func toneForTrust(_ trust: CodeSignTrustLevel) -> StatusPill.Tone {
        switch trust {
        case .appleSigned, .developerID: return .ok
        case .tampered: return .danger
        case .adHocSigned, .unsignedWarning, .verificationFailed, .missingBinary: return .warn
        }
    }

    private func acknowledgeChanges() {
        guard let updated = NetGuardBroker.shared.acknowledgePersistenceChanges(in: persistenceResult) else {
            appState.showToast(L10n.t("netguard.pers.ack_failed", lang: lang))
            return
        }
        persistenceResult = updated
        onlyChanged = false
    }

    private func refreshAll(force: Bool) {
        isScanning = true
        let denied = appState.t("privacy.operation_denied")
        DispatchQueue.global(qos: .userInitiated).async {
            let result = NetGuardFlagshipModule.connections(force: force)
                ?? ConnectionScanResult(connections: [], status: .failed(denied))
            let persistence = NetGuardBroker.shared.scanPersistenceDetailed()
            let wireless = NetGuardBroker.shared.currentWiFiSnapshot()
            DispatchQueue.main.async {
                connectionsResult = result
                persistenceResult = persistence
                wifi = wireless
                isScanning = false
            }
        }
    }
}

struct NetGuardPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @State private var wifi: WiFiDiagnosticsSnapshot? = NetGuardBroker.shared.cachedWiFiSnapshot()

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Glyph("shield.lefthalf.filled", 15).foregroundStyle(M.accent)
                Text(L10n.t("netguard.popover.title", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Spacer()
                if let wifi {
                    StatusPill(label: "\(wifi.snrDB) dB", tone: .ok)
                }
            }
            Text(wifi.map { "\($0.bandLabel) · \(L10n.t($0.securityLabel, lang: lang))" } ?? L10n.t("netguard.popover.standby", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
        }
        .padding(14)
        .onAppear {
            NetGuardBroker.shared.refreshWiFiAsync { snap in
                Task { @MainActor in wifi = snap }
            }
        }
    }
}
