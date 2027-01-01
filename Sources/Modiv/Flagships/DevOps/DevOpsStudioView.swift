import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// Stage 2B Flagship #12 Studio Module (`modiv.devports`).
@MainActor
public struct DevOpsFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.devportsID

    public init() {}

    public func makeHubStudioView(
        host: PluginHost,
        appState: ModivAppState,
        availableWidth: CGFloat
    ) -> AnyView {
        AnyView(
            DevOpsHubStudioView(
                store: DevOpsStudioStore.shared,
                host: host,
                appState: appState,
                availableWidth: availableWidth
            )
        )
    }

    public func makePopoverCompactView(
        host: PluginHost,
        appState: ModivAppState
    ) -> AnyView {
        AnyView(
            DevOpsPopoverCompactView(
                store: DevOpsStudioStore.shared,
                host: host,
                appState: appState
            )
        )
    }

    public func liveMenuBarSummary() -> String {
        let ports = DevOpsStudioStore.shared.listeningPorts.count
        let dk = DevOpsStudioStore.shared.dockerSnapshot
        if dk.isReachable {
            return "Port \(ports) · Dk \(dk.runningCount)"
        }
        return "Port \(ports)"
    }

    public func estimatedMemoryBytes() -> UInt64 {
        let count = DevOpsStudioStore.shared.listeningPorts.count
            + DevOpsStudioStore.shared.openSockets.count
            + DevOpsStudioStore.shared.dockerSnapshot.containers.count
        let logBytes = DevOpsStudioStore.shared.logBuffer.currentBytes
        return UInt64(max(96 * 1024, count * 512 + logBytes))
    }

    public func activate(host: PluginHost) {
        DevOpsStudioStore.shared.activate(host: host)
    }

    public func suspend() {
        DevOpsStudioStore.shared.suspend()
    }

    public func teardown() {
        DevOpsStudioStore.shared.teardown()
    }
}

// MARK: - Tabs & Store

enum DevOpsStudioTab: String, CaseIterable, Hashable {
    case ports
    case docker
    case homebrew
    case sockets

    func label(lang: ResolvedLanguage) -> String {
        switch self {
        case .ports: return L10n.t("devops.tab.ports", lang: lang)
        case .docker: return L10n.t("devops.tab.docker", lang: lang)
        case .homebrew: return L10n.t("devops.tab.homebrew", lang: lang)
        case .sockets: return L10n.t("devops.tab.sockets", lang: lang)
        }
    }
}

@MainActor
final class DevOpsStudioStore: ObservableObject {
    static let shared = DevOpsStudioStore()

    @Published var selectedTab: DevOpsStudioTab = .ports
    @Published var searchQuery: String = ""
    @Published var ownedPortsOnly: Bool = false
    @Published var outboundSocketsOnly: Bool = true
    @Published var isRefreshing: Bool = false
    /// 첫 전체 검색이 끝나기 전에는 빈 결과를 "없음"으로 말하지 않는다.
    @Published private(set) var hasScanned: Bool = false

    @Published var listeningPorts: [ListeningPortEntry] = []
    @Published var openSockets: [ProcessSocketConnection] = []
    @Published var dockerSnapshot: DockerSnapshot = .offline()
    @Published var activeComposeActions: Set<String> = []
    @Published var composeActionResults: [String: DockerComposeActionResult] = [:]
    @Published var brewSnapshot: HomebrewServicesSnapshot = HomebrewServicesSnapshot(brewAvailable: false, brewPath: nil, services: [], error: nil)
    @Published var favoriteRepos: [GitRepoStatus] = []
    @Published var watchedRepoPaths: [String] = []

    // Docker live logs viewer (bounded memory + local UDS stream)
    @Published var activeLogContainer: DockerContainerInfo? = nil
    @Published var logBuffer: DockerLogBuffer = DockerLogBuffer(maxLines: 1500, maxBytes: 512 * 1024)
    @Published var logStreamState: DockerLogStreamState = .idle
    @Published var isLogPaused: Bool = false
    @Published var logSearchQuery: String = ""
    @Published var logStreamFilter: DockerLogStreamKind? = nil

    private var logStreamSession: DockerLogStreamSession?
    private var pausedPendingLines: [DockerLogLine] = []
    private let maxPausedPendingLines: Int = 1500

    private weak var boundHost: PluginHost?
    private var isActive: Bool = false

    init() {}

    var hasActiveLogStream: Bool {
        guard let session = logStreamSession else { return false }
        return !session.isCancelled
    }

    var portConflictGroups: [PortConflictGroup] {
        PortConflictAnalyzer.analyze(ports: listeningPorts, containers: dockerSnapshot.containers)
    }

    var activeConflictGroups: [PortConflictGroup] {
        portConflictGroups.filter(\.hasConflict)
    }

    var conflictingPorts: Set<Int> {
        Set(activeConflictGroups.map(\.port))
    }

    var containersByPort: [Int: [PortContainerLink]] {
        var map: [Int: [PortContainerLink]] = [:]
        for group in portConflictGroups where !group.linkedContainers.isEmpty {
            map[group.port] = group.linkedContainers
        }
        return map
    }

    func activate(host: PluginHost) {
        boundHost = host
        loadPreferences(from: host)
        isActive = true
        DemandDrivenScheduler.shared.unregister(owner: FlagshipCatalog.devportsID)
        DemandDrivenScheduler.shared.register(
            owner: FlagshipCatalog.devportsID,
            tier: .foreground,
            interval: 6.0,
            tolerance: 1.0
        ) { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshSocketsAndDocker()
            }
        }
        refreshAll()
    }

    func suspend() {
        isActive = false
        DemandDrivenScheduler.shared.unregister(owner: FlagshipCatalog.devportsID)
        stopLogStream()
    }

    func teardown() {
        isActive = false
        DemandDrivenScheduler.shared.unregister(owner: FlagshipCatalog.devportsID)
        stopLogStream()
        hasScanned = false
        listeningPorts = []
        openSockets = []
        dockerSnapshot = .offline()
        activeComposeActions.removeAll()
        composeActionResults.removeAll()
        brewSnapshot = HomebrewServicesSnapshot(brewAvailable: false, brewPath: nil, services: [], error: nil)
        favoriteRepos = []
        activeLogContainer = nil
        logBuffer.clear()
        pausedPendingLines.removeAll()
        logSearchQuery = ""
        logStreamFilter = nil
        isLogPaused = false
        logStreamState = .idle
        boundHost = nil
    }

    func ensureActivated(host: PluginHost) {
        if !isActive || boundHost !== host {
            activate(host: host)
        }
    }

    func refreshAll() {
        guard !isRefreshing else { return }
        isRefreshing = true
        let repoPaths = watchedRepoPaths

        Task.detached(priority: .userInitiated) {
            let sockPair = DevOpsBroker.shared.enumerateSocketsViaLibproc(resolveGitContext: true)
            let ports = sockPair.listening.isEmpty ? DevOpsBroker.shared.listListeningPorts() : sockPair.listening
            let sockets = sockPair.connections
            let docker = DockerSocketClient.shared.snapshot()
            let brew = DevOpsBroker.shared.listHomebrewServices()

            // Merge watched repos + active port CWD git roots
            var candidatePaths = repoPaths
            for p in ports where !p.cwd.isEmpty && !p.gitRoot.isEmpty {
                if !candidatePaths.contains(p.cwd) {
                    candidatePaths.append(p.cwd)
                }
            }
            var repos: [GitRepoStatus] = []
            var seenNames = Set<String>()
            for path in candidatePaths.prefix(12) {
                if let st = DevOpsBroker.shared.inspectGitRepository(at: path),
                   !seenNames.contains(st.path) {
                    seenNames.insert(st.path)
                    repos.append(st)
                }
            }

            let finalRepos = repos
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.listeningPorts = ports
                self.openSockets = sockets
                self.dockerSnapshot = docker
                self.brewSnapshot = brew
                self.favoriteRepos = finalRepos
                self.hasScanned = true
                self.isRefreshing = false
            }
        }
    }

    func refreshSocketsAndDocker() {
        Task.detached(priority: .utility) {
            let sockPair = DevOpsBroker.shared.enumerateSocketsViaLibproc(resolveGitContext: true)
            let ports = sockPair.listening.isEmpty ? DevOpsBroker.shared.listListeningPorts() : sockPair.listening
            let docker = DockerSocketClient.shared.snapshot()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.listeningPorts = ports
                self.openSockets = sockPair.connections
                self.dockerSnapshot = docker
            }
        }
    }

    func terminatePort(_ entry: ListeningPortEntry, escalate: Bool, appState: ModivAppState) {
        let lang = appState.lang
        Task { @MainActor [weak self] in
            let report = await DevOpsBroker.shared.terminateOwnProcess(entry: entry, escalateToSIGKILL: escalate)
            if report.ok {
                let sig = report.signal ?? "SIGTERM"
                appState.showToast(L10n.tf("devops.kill.success", lang: lang, Int(entry.pid), entry.port, sig))
            } else {
                let reason = Self.localizedTerminationError(report, lang: lang)
                appState.showToast(L10n.tf("devops.kill.blocked", lang: lang, reason))
            }
            self?.refreshSocketsAndDocker()
        }
    }

    static func localizedTerminationError(_ report: ProcessTerminationReport, lang: ResolvedLanguage) -> String {
        guard let code = report.errorCode else {
            return report.detail ?? L10n.t("devops.kill.err.signal_failed", lang: lang)
        }
        let base = L10n.t("devops.kill.err.\(code.rawValue)", lang: lang)
        if report.errnoCode != 0 {
            return "\(base) (errno \(report.errnoCode))"
        }
        return base
    }

    func dockerAction(_ container: DockerContainerInfo, action: String, appState: ModivAppState) {
        let lang = appState.lang
        Task.detached(priority: .userInitiated) {
            let res: DockerActionResult
            switch action {
            case "start": res = DockerSocketClient.shared.startContainer(id: container.id)
            case "stop": res = DockerSocketClient.shared.stopContainer(id: container.id)
            default: res = DockerSocketClient.shared.restartContainer(id: container.id)
            }
            let nextSnap = DockerSocketClient.shared.snapshot()
            await MainActor.run { [weak self] in
                self?.dockerSnapshot = nextSnap
                appState.showToast(
                    res.ok
                        ? L10n.tf("devops.docker.action_done", lang: lang, container.name, action)
                        : L10n.tf("devops.docker.error", lang: lang, res.message)
                )
            }
        }
    }

    func composeProjectAction(_ projectName: String, action: DockerComposeAction, appState: ModivAppState) {
        guard !projectName.isEmpty, !activeComposeActions.contains(projectName) else { return }
        let lang = appState.lang
        activeComposeActions.insert(projectName)
        Task.detached(priority: .userInitiated) {
            let result = DockerSocketClient.shared.performComposeProjectAction(
                projectName: projectName,
                action: action
            )
            let nextSnap = DockerSocketClient.shared.snapshot()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.activeComposeActions.remove(projectName)
                self.dockerSnapshot = nextSnap
                self.composeActionResults[projectName] = result
                let actionLabel = Self.composeActionLabel(action, lang: lang)
                if let err = result.errorMessage {
                    appState.showToast(L10n.tf("devops.docker.error", lang: lang, err))
                } else if result.allSucceeded {
                    appState.showToast(L10n.tf("devops.compose.result_all_ok", lang: lang, projectName, actionLabel, result.succeededCount, result.totalCount))
                } else if result.isPartialFailure {
                    appState.showToast(L10n.tf("devops.compose.result_partial", lang: lang, projectName, actionLabel, result.succeededCount, result.totalCount))
                } else {
                    appState.showToast(L10n.tf("devops.compose.result_failed", lang: lang, projectName, actionLabel, result.failedCount, result.totalCount))
                }
            }
        }
    }

    func clearComposeActionResult(for projectName: String) {
        composeActionResults.removeValue(forKey: projectName)
    }

    static func composeActionLabel(_ action: DockerComposeAction, lang: ResolvedLanguage) -> String {
        switch action {
        case .start: return L10n.t("devops.action.start", lang: lang)
        case .stop: return L10n.t("devops.action.container_stop", lang: lang)
        case .restart: return L10n.t("devops.action.restart", lang: lang)
        }
    }

    func startLiveLogs(for container: DockerContainerInfo) {
        stopLogStream()
        activeLogContainer = container
        logBuffer.clear()
        pausedPendingLines.removeAll()
        isLogPaused = false
        logStreamState = .connecting

        let containerID = container.id
        let session = DockerSocketClient.shared.startLogStream(
            containerID: containerID,
            tail: 200,
            onLines: { [weak self] lines in
                Task { @MainActor [weak self] in
                    guard let self, self.activeLogContainer?.id == containerID else { return }
                    if self.isLogPaused {
                        self.pausedPendingLines.append(contentsOf: lines)
                        if self.pausedPendingLines.count > self.maxPausedPendingLines {
                            self.pausedPendingLines.removeFirst(self.pausedPendingLines.count - self.maxPausedPendingLines)
                        }
                    } else {
                        self.logBuffer.append(lines)
                    }
                }
            },
            onStateChange: { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self, self.activeLogContainer?.id == containerID else { return }
                    self.logStreamState = state
                }
            }
        )

        if let session {
            logStreamSession = session
        } else {
            logStreamState = .failed("socket_unavailable")
        }
    }

    func toggleLogPause() {
        isLogPaused.toggle()
        if !isLogPaused && !pausedPendingLines.isEmpty {
            logBuffer.append(pausedPendingLines)
            pausedPendingLines.removeAll()
        }
    }

    func clearLogs() {
        logBuffer.clear()
        pausedPendingLines.removeAll()
    }

    func stopLogStream() {
        logStreamSession?.cancel()
        logStreamSession = nil
        if logStreamState == .connecting || logStreamState == .streaming {
            logStreamState = .ended
        }
    }

    func closeLogs() {
        stopLogStream()
        activeLogContainer = nil
        logBuffer.clear()
        pausedPendingLines.removeAll()
        logSearchQuery = ""
        logStreamFilter = nil
        isLogPaused = false
        logStreamState = .idle
    }

    func controlBrewService(_ service: HomebrewServiceInfo, action: String, appState: ModivAppState) {
        let lang = appState.lang
        Task.detached(priority: .userInitiated) {
            let res = DevOpsBroker.shared.controlHomebrewService(name: service.name, action: action)
            let nextBrew = DevOpsBroker.shared.listHomebrewServices()
            await MainActor.run { [weak self] in
                self?.brewSnapshot = nextBrew
                appState.showToast(
                    res.ok
                        ? L10n.tf("devops.brew.action_done", lang: lang, service.name, action)
                        : L10n.tf("devops.brew.action_failed", lang: lang, res.message)
                )
            }
        }
    }

    func addWatchedRepo(path: String) {
        let cleaned = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !watchedRepoPaths.contains(cleaned) else { return }
        watchedRepoPaths.append(cleaned)
        saveWatchedRepos()
        refreshAll()
    }

    func removeWatchedRepo(path: String) {
        watchedRepoPaths.removeAll { $0 == path }
        saveWatchedRepos()
        refreshAll()
    }

    private func loadPreferences(from host: PluginHost) {
        if let raw = try? host.vault.getKV(pluginID: FlagshipCatalog.devportsID, key: "watched_git_repos_json"),
           let data = raw.data(using: .utf8),
           let list = try? JSONDecoder().decode([String].self, from: data) {
            watchedRepoPaths = list
        }
        if let sock = try? host.vault.getKV(pluginID: FlagshipCatalog.devportsID, key: "docker_socket_override") {
            DockerSocketClient.shared.setSocketOverride(sock)
        }
    }

    private func saveWatchedRepos() {
        guard let data = try? JSONEncoder().encode(watchedRepoPaths),
              let str = String(data: data, encoding: .utf8) else { return }
        try? boundHost?.vault.setKV(pluginID: FlagshipCatalog.devportsID, key: "watched_git_repos_json", value: str)
    }
}

// MARK: - Main Hub Studio View

struct DevOpsHubStudioView: View {
    @ObservedObject var store: DevOpsStudioStore
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    private struct PendingComposeConfirmation: Identifiable {
        var id: String { "\(projectName):\(action.rawValue)" }
        let projectName: String
        let action: DockerComposeAction
        let containers: [DockerContainerInfo]
    }

    @State private var newRepoPath: String = ""
    @State private var pendingComposeConfirmation: PendingComposeConfirmation? = nil

    private var lang: ResolvedLanguage { appState.lang }

    private func runtimeDisplayName(_ runtime: DockerRuntimeKind) -> String {
        switch runtime {
        case .orbstack: return "OrbStack"
        case .dockerDesktop: return "Docker Desktop"
        case .colima: return "Colima"
        case .custom: return L10n.t("devops.runtime.custom_socket", lang: lang)
        case .unavailable: return L10n.t("devops.runtime.offline", lang: lang)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            kpiStrip
            tabAndSearchHeader

            ScrollView(.vertical, showsIndicators: false) {
                switch store.selectedTab {
                case .ports:
                    portsAndGitSection
                case .docker:
                    dockerSection
                case .homebrew:
                    homebrewSection
                case .sockets:
                    socketsSection
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { store.ensureActivated(host: host) }
        .onDisappear { store.stopLogStream() }
    }

    // MARK: - KPI Strip

    private var kpiStrip: some View {
        let cols = availableWidth < 680
            ? Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: 2)
            : Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: 4)
        let outboundCount = store.openSockets.filter(\.isOutbound).count
        let brewRunning = store.brewSnapshot.services.filter(\.isRunning).count
        let conflictCount = store.activeConflictGroups.count

        // 첫 검색 전에는 0·미설치·미실행을 사실처럼 보이지 않는다.
        let scanned = store.hasScanned
        let pending = L10n.t("devops.scan.title", lang: lang)

        return LazyVGrid(columns: cols, spacing: 10) {
            FlagshipKPITile(
                icon: "network",
                tint: conflictCount > 0 ? FlagshipPalette.rose : FlagshipPalette.primary,
                title: L10n.t("devops.kpi.listening_ports", lang: lang),
                value: scanned ? "\(store.listeningPorts.count)" : "—",
                subtitle: !scanned
                    ? pending
                    : conflictCount > 0
                        ? L10n.tf("devops.kpi.conflicts_count", lang: lang, conflictCount)
                        : "libproc native"
            )
            FlagshipKPITile(
                icon: "shippingbox.fill",
                tint: FlagshipPalette.cyan,
                title: scanned ? runtimeDisplayName(store.dockerSnapshot.runtime) : "Docker",
                value: !scanned
                    ? "—"
                    : store.dockerSnapshot.isReachable
                        ? "\(store.dockerSnapshot.runningCount)/\(store.dockerSnapshot.containers.count)"
                        : L10n.t("devops.kpi.docker_idle", lang: lang),
                subtitle: !scanned
                    ? pending
                    : store.dockerSnapshot.isReachable ? "AF_UNIX UDS" : L10n.t("devops.kpi.no_daemon", lang: lang)
            )
            FlagshipKPITile(
                icon: "cup.and.saucer.fill",
                tint: FlagshipPalette.amber,
                title: L10n.t("devops.kpi.brew_services", lang: lang),
                value: scanned ? "\(brewRunning)/\(store.brewSnapshot.services.count)" : "—",
                subtitle: !scanned
                    ? pending
                    : store.brewSnapshot.brewAvailable
                    ? L10n.t("devops.kpi.running", lang: lang)
                    : L10n.t("devops.kpi.not_installed", lang: lang)
            )
            FlagshipKPITile(
                icon: "arrow.up.right.circle.fill",
                tint: FlagshipPalette.indigo,
                title: L10n.t("devops.kpi.outbound_sockets", lang: lang),
                value: scanned ? "\(outboundCount)" : "—",
                subtitle: scanned
                    ? L10n.tf("devops.kpi.total_count", lang: lang, store.openSockets.count)
                    : pending
            )
        }
    }

    private var tabAndSearchHeader: some View {
        FlagshipFitRow(spacing: 10) {
            FlagshipTabBar(items: DevOpsStudioTab.allCases, selection: $store.selectedTab) { tab in
                tab.label(lang: lang)
            }
        } trailing: {
            Field(hint: L10n.t("devops.search.placeholder", lang: lang), value: $store.searchQuery)
                .frame(width: 300)
            Tool("arrow.clockwise", L10n.t("devops.action.refresh", lang: lang), side: 30) {
                store.refreshAll()
            }
        }
        .padding(10)
        .elevatedCard(15)
    }

    // MARK: - Tab 1: Local Ports & Git Context

    private var portsAndGitSection: some View {
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let conflicts = store.activeConflictGroups
        let conflictingPorts = store.conflictingPorts
        let containersByPort = store.containersByPort
        let filtered = store.listeningPorts.filter { entry in
            if store.ownedPortsOnly && !entry.ownedByCurrentUser { return false }
            guard !q.isEmpty else { return true }
            return "\(entry.port)".contains(q)
                || entry.processName.lowercased().contains(q)
                || entry.parentProcessName.lowercased().contains(q)
                || entry.runtime.lowercased().contains(q)
                || entry.gitRoot.lowercased().contains(q)
                || entry.gitBranch.lowercased().contains(q)
        }

        return VStack(alignment: .leading, spacing: 14) {
            if !conflicts.isEmpty {
                DevOpsPortConflictCard(
                    conflicts: conflicts,
                    lang: lang,
                    onTerminate: { entry in
                        store.terminatePort(entry, escalate: true, appState: appState)
                    }
                )
            }

            FlagshipSectionCard(
                title: L10n.t("devops.ports.title", lang: lang),
                icon: "bolt.horizontal.circle.fill",
                tint: FlagshipPalette.primary,
                headerTrailing: {
                    Button {
                        store.ownedPortsOnly.toggle()
                    } label: {
                        StatusPill(
                            label: L10n.t("devops.ports.my_uid_only", lang: lang),
                            icon: "person.badge.shield.checkmark",
                            tone: store.ownedPortsOnly ? .accent : .neutral
                        )
                    }
                    .buttonStyle(.plain)
                }
            ) {
                if filtered.isEmpty && !store.hasScanned {
                    scanningState
                } else if filtered.isEmpty {
                    FlagshipEmptyState(
                        icon: "network.slash",
                        title: L10n.t("devops.ports.empty_title", lang: lang),
                        subtitle: L10n.t("devops.ports.empty_subtitle", lang: lang)
                    )
                } else {
                    VStack(spacing: 7) {
                        ForEach(filtered) { entry in
                            portRow(
                                entry,
                                isConflicting: conflictingPorts.contains(entry.port),
                                linkedContainers: containersByPort[entry.port] ?? []
                            )
                        }
                    }
                }
            }

            // Favorite Git Repositories Mini Dashboard
            FlagshipSectionCard(
                title: L10n.t("devops.git.title", lang: lang),
                icon: "arrow.triangle.branch",
                tint: FlagshipPalette.indigo,
                headerTrailing: {
                    HStack(spacing: 6) {
                        Field(hint: L10n.t("devops.git.add_placeholder", lang: lang), value: $newRepoPath, icon: "folder.badge.plus")
                            .frame(width: 290)
                            .onSubmit {
                                store.addWatchedRepo(path: newRepoPath)
                                newRepoPath = ""
                            }
                        Tool("plus", L10n.t("devops.action.add", lang: lang), selected: true, side: 28) {
                            store.addWatchedRepo(path: newRepoPath)
                            newRepoPath = ""
                        }
                    }
                }
            ) {
                if store.favoriteRepos.isEmpty {
                    Text(L10n.t("devops.git.empty", lang: lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                        .padding(.vertical, 8)
                } else {
                    VStack(spacing: 7) {
                        ForEach(store.favoriteRepos) { repo in
                            HStack(spacing: 10) {
                                Glyph("folder.fill", 14)
                                    .foregroundStyle(FlagshipPalette.indigo)
                                    .frame(width: 28, height: 28)
                                    .background(FlagshipPalette.indigo.opacity(0.14), in: M.shape(8))
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(repo.name)
                                            .font(M.Fonts.title)
                                            .foregroundStyle(M.ink)
                                        StatusPill(label: repo.branch, icon: "arrow.triangle.branch", tone: .accent)
                                        if repo.dirtyCount > 0 {
                                            StatusPill(label: L10n.tf("devops.git.dirty_count", lang: lang, repo.dirtyCount), tone: .warn)
                                        } else {
                                            StatusPill(label: L10n.t("devops.git.clean", lang: lang), tone: .ok)
                                        }
                                        if repo.ahead > 0 || repo.behind > 0 {
                                            Text(verbatim: "↑\(repo.ahead) ↓\(repo.behind)")
                                                .font(M.Fonts.metric)
                                                .foregroundStyle(M.sub)
                                        }
                                    }
                                    if !repo.lastCommitShort.isEmpty {
                                        Text(verbatim: "\(repo.lastCommitShort) · \(repo.lastCommitSubject)")
                                            .font(M.Fonts.caption.monospacedDigit())
                                            .foregroundStyle(M.sub)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Tool("folder", L10n.t("devops.action.reveal_finder", lang: lang), side: 26) {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: repo.path)])
                                }
                                if store.watchedRepoPaths.contains(repo.path) {
                                    Tool("xmark", L10n.t("devops.action.remove", lang: lang), side: 26) {
                                        store.removeWatchedRepo(path: repo.path)
                                    }
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(M.over, in: M.shape(11))
                        }
                    }
                }
            }
        }
        .padding(.bottom, 16)
    }

    private func portRow(
        _ entry: ListeningPortEntry,
        isConflicting: Bool,
        linkedContainers: [PortContainerLink]
    ) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: ":\(entry.port)")
                .font(.system(size: 14, weight: .bold, design: .monospaced).monospacedDigit())
                .foregroundStyle(isConflicting ? M.danger : M.selectedInk)
                .padding(.horizontal, 10)
                .frame(minWidth: 68, minHeight: 30)
                .background(isConflicting ? M.danger.opacity(0.14) : M.selectedRow, in: M.shape(9))

            VStack(alignment: .leading, spacing: 3) {
                FlowChipLayout(spacing: 6, rowSpacing: 3, hugs: true) {
                    Text(verbatim: entry.processName)
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    if isConflicting {
                        StatusPill(label: L10n.t("devops.conflict.badge", lang: lang), icon: "exclamationmark.triangle", tone: .danger)
                    }
                    if !entry.runtime.isEmpty {
                        StatusPill(label: entry.runtime, tone: .ok)
                    }
                    if entry.addresses.count > 1 {
                        StatusPill(label: L10n.t("devops.ports.dual_stack", lang: lang), tone: .accent)
                    }
                    Text(verbatim: "PID \(entry.pid)")
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.quiet)
                    if entry.memoryBytes > 0 {
                        Text(verbatim: M.formatBytes(Int64(entry.memoryBytes)))
                            .font(M.Fonts.metric)
                            .foregroundStyle(M.sub)
                    }
                }

                FlowChipLayout(spacing: 8, rowSpacing: 3, hugs: true) {
                    Text(verbatim: "\(entry.address):\(entry.port)")
                        .font(M.Fonts.mono(10.5))
                        .foregroundStyle(M.sub)
                    if entry.parentPID > 0 && !entry.parentProcessName.isEmpty {
                        Text(L10n.tf("devops.ports.parent_process", lang: lang, entry.parentProcessName, Int(entry.parentPID)))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.quiet)
                            .lineLimit(1)
                    }
                    if let firstContainer = linkedContainers.first {
                        StatusPill(
                            label: L10n.tf("devops.ports.container_link", lang: lang, firstContainer.containerName),
                            icon: "shippingbox.fill",
                            tone: .accent
                        )
                    }
                    if !entry.gitRoot.isEmpty {
                        HStack(spacing: 4) {
                            Glyph("arrow.triangle.branch", 10).foregroundStyle(FlagshipPalette.indigo)
                            Text(verbatim: "\(entry.gitRoot) (\(entry.gitBranch.isEmpty ? "git" : entry.gitBranch))")
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.ink)
                                .lineLimit(1)
                            if entry.gitDirtyCount > 0 {
                                Text(verbatim: "*\(entry.gitDirtyCount)")
                                    .font(M.Fonts.mono(10))
                                    .foregroundStyle(M.warn)
                            }
                        }
                    } else if !entry.cwd.isEmpty {
                        Text(URL(fileURLWithPath: entry.cwd).lastPathComponent)
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.quiet)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 6)

            Tool("safari", "http://localhost:\(entry.port)", side: 28) {
                if let url = URL(string: "http://localhost:\(entry.port)") {
                    NSWorkspace.shared.open(url)
                }
            }

            Tool("doc.on.doc", L10n.t("devops.action.copy_url", lang: lang), side: 28) {
                ClipboardProBroker.shared.copyPlainString("http://localhost:\(entry.port)")
                appState.showToast("http://localhost:\(entry.port)")
            }

            if !entry.cwd.isEmpty {
                Tool("folder", L10n.t("devops.action.reveal_cwd", lang: lang), side: 28) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.cwd)])
                }
            }

            if entry.ownedByCurrentUser {
                Action("stop.fill", L10n.t("devops.action.stop", lang: lang), kind: .destructive) {
                    store.terminatePort(entry, escalate: true, appState: appState)
                }
            } else {
                StatusPill(label: L10n.t("devops.ports.system_badge", lang: lang), icon: "lock.fill", tone: .neutral)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(M.over, in: M.shape(11))
    }

    private var scanningState: some View {
        FlagshipEmptyState(
            icon: "magnifyingglass",
            title: L10n.t("devops.scan.title", lang: lang),
            subtitle: L10n.t("devops.scan.subtitle", lang: lang)
        )
    }

    // MARK: - Tab 2: Docker / OrbStack Containers & Logs

    private var dockerSection: some View {
        let snap = store.dockerSnapshot
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return VStack(alignment: .leading, spacing: 12) {
            if !snap.isReachable && !store.hasScanned {
                scanningState
            } else if !snap.isReachable {
                FlagshipEmptyState(
                    icon: "shippingbox",
                    title: L10n.t("devops.docker.standby_title", lang: lang),
                    subtitle: L10n.t("devops.docker.standby_subtitle", lang: lang),
                    actionTitle: L10n.t("devops.docker.retry_socket", lang: lang),
                    actionIcon: "arrow.clockwise"
                ) {
                    store.refreshAll()
                }
            } else {
                HStack(spacing: 8) {
                    StatusPill(label: runtimeDisplayName(snap.runtime), icon: "shippingbox.fill", tone: .ok)
                    if let path = snap.socketPath {
                        Text(path)
                            .font(M.Fonts.mono(10.5))
                            .foregroundStyle(M.sub)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .elevatedCard(12)

                ForEach(snap.groups) { group in
                    let members = group.containers.filter { c in
                        q.isEmpty || c.name.lowercased().contains(q) || c.image.lowercased().contains(q)
                    }
                    if !members.isEmpty {
                        let isBusy = store.activeComposeActions.contains(group.projectName)
                        let projectTargets = DockerSocketClient.containers(
                            inComposeProject: group.projectName,
                            from: snap.containers
                        )
                        FlagshipSectionCard(
                            title: group.isStandalone
                                ? L10n.t("devops.docker.standalone", lang: lang)
                                : "Compose · \(group.projectName)",
                            icon: group.isStandalone ? "cube" : "square.stack.3d.up.fill",
                            tint: FlagshipPalette.cyan,
                            headerTrailing: {
                                HStack(spacing: 6) {
                                    StatusPill(label: "\(group.runningCount)/\(group.containers.count)", tone: group.runningCount > 0 ? .ok : .neutral)
                                    if !group.isStandalone && !projectTargets.isEmpty {
                                        if isBusy {
                                            StatusPill(label: L10n.t("devops.compose.busy", lang: lang), tone: .accent)
                                        } else {
                                            if group.runningCount < group.containers.count {
                                                Action("play.fill", L10n.t("devops.action.start", lang: lang), kind: .selected) {
                                                    store.composeProjectAction(group.projectName, action: .start, appState: appState)
                                                }
                                            }
                                            if group.runningCount > 0 {
                                                Action("stop.fill", L10n.t("devops.action.container_stop", lang: lang), kind: .destructive) {
                                                    pendingComposeConfirmation = PendingComposeConfirmation(
                                                        projectName: group.projectName,
                                                        action: .stop,
                                                        containers: projectTargets
                                                    )
                                                }
                                            }
                                            Tool("arrow.clockwise", L10n.t("devops.action.restart", lang: lang), side: 28) {
                                                pendingComposeConfirmation = PendingComposeConfirmation(
                                                    projectName: group.projectName,
                                                    action: .restart,
                                                    containers: projectTargets
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        ) {
                            VStack(spacing: 7) {
                                if !group.isStandalone, let result = store.composeActionResults[group.projectName] {
                                    composeActionResultBanner(result)
                                }
                                ForEach(members) { c in
                                    containerRow(c)
                                }
                            }
                        }
                    }
                }

                if let logTarget = store.activeLogContainer {
                    DevOpsLiveLogPanel(store: store, appState: appState, container: logTarget)
                }
            }
        }
        .padding(.bottom, 16)
        .confirmationDialog(
            pendingComposeConfirmation.map { pending in
                L10n.tf(
                    pending.action == .stop
                        ? "devops.compose.confirm_stop_title"
                        : "devops.compose.confirm_restart_title",
                    lang: lang,
                    pending.projectName
                )
            } ?? "",
            isPresented: Binding(
                get: { pendingComposeConfirmation != nil },
                set: { if !$0 { pendingComposeConfirmation = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let pending = pendingComposeConfirmation {
                Button(
                    DevOpsStudioStore.composeActionLabel(pending.action, lang: lang),
                    role: pending.action == .stop ? .destructive : nil
                ) {
                    let projectName = pending.projectName
                    let action = pending.action
                    pendingComposeConfirmation = nil
                    store.composeProjectAction(projectName, action: action, appState: appState)
                }
            }
            Button(L10n.t("devops.compose.confirm_cancel", lang: lang), role: .cancel) {
                pendingComposeConfirmation = nil
            }
        } message: {
            if let pending = pendingComposeConfirmation {
                let listText = pending.containers
                    .map { "- \($0.name) (\($0.state))" }
                    .joined(separator: "\n")
                Text(L10n.tf("devops.compose.confirm_message", lang: lang, pending.containers.count, listText))
            }
        }
    }

    private func composeActionResultBanner(_ result: DockerComposeActionResult) -> some View {
        let actionLabel = DevOpsStudioStore.composeActionLabel(result.action, lang: lang)
        let summaryTone: StatusPill.Tone = result.allSucceeded ? .ok : (result.isPartialFailure ? .warn : .danger)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                StatusPill(
                    label: L10n.tf(
                        "devops.compose.result_header",
                        lang: lang,
                        result.projectName,
                        actionLabel,
                        result.succeededCount,
                        result.totalCount
                    ),
                    tone: summaryTone
                )
                Spacer(minLength: 4)
                Tool("xmark", L10n.t("devops.action.close", lang: lang), side: 22) {
                    store.clearComposeActionResult(for: result.projectName)
                }
            }
            if let err = result.errorMessage {
                Text(L10n.tf("devops.docker.error", lang: lang, err))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.danger)
            } else {
                ForEach(result.outcomes) { outcome in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(outcome.result.ok ? M.ok : M.danger)
                            .frame(width: 6, height: 6)
                        Text(verbatim: outcome.containerName)
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
                        StatusPill(
                            label: L10n.t(
                                outcome.result.ok ? "devops.compose.result_ok_label" : "devops.compose.result_err_label",
                                lang: lang
                            ),
                            tone: outcome.result.ok ? .ok : .danger
                        )
                        if !outcome.result.ok && !outcome.result.message.isEmpty {
                            Text(verbatim: outcome.result.message)
                                .font(M.Fonts.mono(10))
                                .foregroundStyle(M.danger)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(M.over, in: M.shape(10))
    }

    private func containerRow(_ c: DockerContainerInfo) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(c.isRunning ? M.ok : M.quiet)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(c.name)
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                    Text(c.shortID)
                        .font(M.Fonts.mono(10))
                        .foregroundStyle(M.quiet)
                    StatusPill(label: c.state, tone: c.isRunning ? .ok : .neutral)
                }
                Text("\(c.image) · \(c.status)")
                    .font(M.Fonts.caption.monospacedDigit())
                    .foregroundStyle(M.sub)
                    .lineLimit(1)

                if !c.ports.isEmpty {
                    FlowChipLayout(spacing: 4, rowSpacing: 4) {
                        ForEach(c.ports.prefix(4)) { p in
                            Button {
                                if let pub = p.publicPort, let url = URL(string: "http://localhost:\(pub)") {
                                    NSWorkspace.shared.open(url)
                                }
                            } label: {
                                Text(p.label)
                                    .font(M.Fonts.mono(10))
                                    .foregroundStyle(p.publicPort != nil ? M.accent : M.sub)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(M.card, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Spacer(minLength: 6)

            if c.isRunning {
                Action("stop.fill", L10n.t("devops.action.container_stop", lang: lang), kind: .destructive) {
                    store.dockerAction(c, action: "stop", appState: appState)
                }
                Tool("arrow.clockwise", L10n.t("devops.action.restart", lang: lang), side: 28) {
                    store.dockerAction(c, action: "restart", appState: appState)
                }
            } else {
                Action("play.fill", L10n.t("devops.action.start", lang: lang), kind: .selected) {
                    store.dockerAction(c, action: "start", appState: appState)
                }
            }

            Tool(
                "doc.text.magnifyingglass",
                L10n.t("devops.docker.view_logs", lang: lang),
                selected: store.activeLogContainer?.id == c.id,
                side: 28
            ) {
                store.startLiveLogs(for: c)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(M.over, in: M.shape(11))
    }

    // MARK: - Tab 3: Homebrew Services

    private var homebrewSection: some View {
        let snap = store.brewSnapshot
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = snap.services.filter { q.isEmpty || $0.name.lowercased().contains(q) }

        return Group {
            if !store.hasScanned {
                scanningState
            } else if !snap.brewAvailable {
                FlagshipEmptyState(
                    icon: "cup.and.saucer",
                    title: L10n.t("devops.brew.not_detected_title", lang: lang),
                    subtitle: L10n.t("devops.brew.not_detected_subtitle", lang: lang)
                )
            } else if filtered.isEmpty {
                FlagshipEmptyState(
                    icon: "cup.and.saucer",
                    title: L10n.t("devops.brew.empty_title", lang: lang),
                    subtitle: L10n.t("devops.brew.empty_subtitle", lang: lang)
                )
            } else {
                FlagshipSectionCard(
                    title: L10n.t("devops.brew.card_title", lang: lang),
                    icon: "cup.and.saucer.fill",
                    tint: FlagshipPalette.amber
                ) {
                    VStack(spacing: 7) {
                        ForEach(filtered) { svc in
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(svc.isRunning ? M.ok : (svc.status == "error" ? M.danger : M.quiet))
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(svc.name)
                                            .font(M.Fonts.title)
                                            .foregroundStyle(M.ink)
                                        StatusPill(
                                            label: svc.status,
                                            tone: svc.isRunning ? .ok : (svc.status == "error" ? .danger : .neutral)
                                        )
                                    }
                                    if !svc.file.isEmpty {
                                        Text(svc.file)
                                            .font(M.Fonts.caption)
                                            .foregroundStyle(M.sub)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }
                                Spacer()
                                if svc.isRunning {
                                    Action("stop.fill", L10n.t("devops.action.container_stop", lang: lang), kind: .destructive) {
                                        store.controlBrewService(svc, action: "stop", appState: appState)
                                    }
                                    Tool("arrow.clockwise", L10n.t("devops.action.restart", lang: lang), side: 28) {
                                        store.controlBrewService(svc, action: "restart", appState: appState)
                                    }
                                } else {
                                    Action("play.fill", L10n.t("devops.action.start", lang: lang), kind: .selected) {
                                        store.controlBrewService(svc, action: "start", appState: appState)
                                    }
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(M.over, in: M.shape(11))
                        }
                    }
                }
            }
        }
        .padding(.bottom, 16)
    }

    // MARK: - Tab 4: Open Sockets & Outbound Inspector (Sloth + LuLu Style)

    private var socketsSection: some View {
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = store.openSockets.filter { conn in
            if store.outboundSocketsOnly && !conn.isOutbound { return false }
            guard !q.isEmpty else { return true }
            return conn.processName.lowercased().contains(q)
                || conn.remoteAddress.lowercased().contains(q)
                || "\(conn.remotePort)".contains(q)
                || "\(conn.localPort)".contains(q)
                || conn.state.lowercased().contains(q)
        }

        return FlagshipSectionCard(
            title: L10n.t("devops.sockets.title", lang: lang),
            icon: "shield.lefthalf.filled.badge.checkmark",
            tint: FlagshipPalette.indigo,
            headerTrailing: {
                Button {
                    store.outboundSocketsOnly.toggle()
                } label: {
                    StatusPill(
                        label: L10n.t("devops.sockets.outbound_only", lang: lang),
                        icon: "arrow.up.right",
                        tone: store.outboundSocketsOnly ? .accent : .neutral
                    )
                }
                .buttonStyle(.plain)
            }
        ) {
            if filtered.isEmpty {
                Text(L10n.t(store.hasScanned ? "devops.sockets.empty" : "devops.scan.title", lang: lang))
                    .font(M.Fonts.label)
                    .foregroundStyle(M.sub)
                    .padding(.vertical, 12)
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(filtered.prefix(120)) { conn in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(verbatim: conn.processName)
                                        .font(M.Fonts.label)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(M.ink)
                                    Text(verbatim: "PID \(conn.pid)")
                                        .font(M.Fonts.mono(10))
                                        .foregroundStyle(M.quiet)
                                }
                                Text(verbatim: "\(conn.localEndpoint) -> \(conn.remoteEndpoint)")
                                    .font(M.Fonts.mono(10.5))
                                    .foregroundStyle(M.sub)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 6)
                            StatusPill(
                                label: "\(conn.protocolType) · \(conn.state)",
                                tone: conn.isOutbound ? .accent : .ok
                            )
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(M.over, in: M.shape(10))
                    }
                }
            }
        }
        .padding(.bottom, 16)
    }
}

// MARK: - Popover Compact View (376x590)

struct DevOpsPopoverCompactView: View {
    @ObservedObject var store: DevOpsStudioStore
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState

    @State private var showDocker = false

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ModivSegmentedControl(items: [false, true], selection: $showDocker) { isDk in
                    isDk
                        ? "Docker (\(store.dockerSnapshot.runningCount))"
                        : L10n.tf("devops.popover.ports_tab", lang: lang, store.listeningPorts.count)
                }
                Spacer()
                Tool("arrow.clockwise", L10n.t("devops.action.refresh", lang: lang), side: 26) {
                    store.refreshSocketsAndDocker()
                }
            }

            ScrollView(.vertical, showsIndicators: false) {
                if !showDocker {
                    if store.listeningPorts.isEmpty {
                        Text(L10n.t(store.hasScanned ? "devops.popover.no_ports" : "devops.scan.title", lang: lang))
                            .font(M.Fonts.label)
                            .foregroundStyle(M.sub)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 30)
                    } else {
                        let conflictSet = store.conflictingPorts
                        LazyVStack(spacing: 5) {
                            ForEach(store.listeningPorts.prefix(16)) { entry in
                                let isConflicting = conflictSet.contains(entry.port)
                                HStack(spacing: 8) {
                                    Text(verbatim: ":\(entry.port)")
                                        .font(M.Fonts.mono(12))
                                        .fontWeight(.bold)
                                        .foregroundStyle(isConflicting ? M.danger : M.selectedInk)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(isConflicting ? M.danger.opacity(0.14) : M.selectedRow, in: M.shape(6))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(verbatim: entry.gitRoot.isEmpty ? entry.processName : entry.gitRoot)
                                            .font(M.Fonts.label)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(M.ink)
                                            .lineLimit(1)
                                        Text(verbatim: "\(entry.runtime.isEmpty ? entry.processName : entry.runtime) · PID \(entry.pid)")
                                            .font(M.Fonts.caption.monospacedDigit())
                                            .foregroundStyle(M.quiet)
                                    }
                                    Spacer()
                                    Tool("safari", L10n.t("devops.action.open", lang: lang), side: 24) {
                                        if let url = URL(string: "http://localhost:\(entry.port)") {
                                            NSWorkspace.shared.open(url)
                                        }
                                    }
                                    if entry.ownedByCurrentUser {
                                        Tool("stop.fill", L10n.t("devops.action.stop", lang: lang), side: 24) {
                                            store.terminatePort(entry, escalate: true, appState: appState)
                                        }
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(M.over, in: M.shape(9))
                            }
                        }
                    }
                } else {
                    if !store.dockerSnapshot.isReachable {
                        Text(L10n.t(store.hasScanned ? "devops.popover.docker_offline" : "devops.scan.title", lang: lang))
                            .font(M.Fonts.label)
                            .foregroundStyle(M.sub)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 30)
                    } else {
                        LazyVStack(spacing: 5) {
                            ForEach(store.dockerSnapshot.containers.prefix(16)) { c in
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(c.isRunning ? M.ok : M.quiet)
                                        .frame(width: 7, height: 7)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(c.name)
                                            .font(M.Fonts.label)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(M.ink)
                                            .lineLimit(1)
                                        Text(c.image)
                                            .font(M.Fonts.caption)
                                            .foregroundStyle(M.quiet)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Tool(
                                        c.isRunning ? "stop.fill" : "play.fill",
                                        c.isRunning ? L10n.t("devops.action.container_stop", lang: lang) : L10n.t("devops.action.start", lang: lang),
                                        side: 24
                                    ) {
                                        store.dockerAction(c, action: c.isRunning ? "stop" : "start", appState: appState)
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(M.over, in: M.shape(9))
                            }
                        }
                    }
                }
            }

            HStack {
                StatusPill(label: "libproc + UDS", tone: .ok)
                Spacer()
                Text(L10n.t("devops.popover.uid_guarded", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.quiet)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(M.cell, in: M.shape(14))
        .onAppear { store.ensureActivated(host: host) }
    }
}
