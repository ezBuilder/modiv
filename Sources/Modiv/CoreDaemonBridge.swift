import AppKit
import Darwin
import Foundation
import ModivBrokers
import ModivCore
import ServiceManagement

// MARK: - Core Daemon IPC Constants & Status Model

public struct ModivCoreDaemonStatus: Codable, Sendable, Equatable {
    public let pid: Int32
    public let startedAtEpoch: TimeInterval
    public let activeModuleIDs: [String]
    public let bundleVersion: String

    public init(pid: Int32, startedAtEpoch: TimeInterval, activeModuleIDs: [String], bundleVersion: String) {
        self.pid = pid
        self.startedAtEpoch = startedAtEpoch
        self.activeModuleIDs = activeModuleIDs
        self.bundleVersion = bundleVersion
    }
}

enum CoreDaemonIPC {
    static let agentPlistName = ModivIdentity.id + ".core.plist"
    static let syncNotification = Notification.Name(ModivIdentity.id + ".core.sync")
    static let shutdownNotification = Notification.Name(ModivIdentity.id + ".core.shutdown")
    static let daemonReadyNotification = Notification.Name(ModivIdentity.id + ".core.ready")
    static let handoffAcknowledgement = Notification.Name(ModivIdentity.id + ".core.handoff-ack")

    static var vaultRootURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent(ModivIdentity.id, isDirectory: true)
    }

    static var lockFileURL: URL {
        vaultRootURL.appendingPathComponent("core_daemon.lock", isDirectory: false)
    }

    static var statusFileURL: URL {
        vaultRootURL.appendingPathComponent("core_daemon.json", isDirectory: false)
    }

    /// `flock` 비블로킹 탐지로 실제 살아있는 코어 데몬 PID를 정밀 판별한다(좀비/스테일 파일 오탐 0%).
    static func probeRunningDaemon() -> ModivCoreDaemonStatus? {
        let lockPath = lockFileURL.path
        guard FileManager.default.fileExists(atPath: lockPath) else { return nil }
        let fd = open(lockPath, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        // LOCK_EX | LOCK_NB가 실패(EWOULDBLOCK)하면 실제 코어 데몬 프로세스가 락을 쥐고 살아있다는 뜻!
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            flock(fd, LOCK_UN)
            return nil
        }

        guard let data = try? Data(contentsOf: statusFileURL),
              let status = try? JSONDecoder().decode(ModivCoreDaemonStatus.self, from: data),
              status.pid > 0,
              status.pid != getpid(),
              kill(status.pid, 0) == 0 else {
            return nil
        }
        return status
    }
}

// MARK: - CoreDaemonController (UI App Side — One-Click Login Item + One-Click Core Separation + Live Sync)

@MainActor
final class CoreDaemonController: ObservableObject {
    static let shared = CoreDaemonController()

    @Published var isLoginItemEnabled: Bool = false
    @Published var loginItemRequiresApproval: Bool = false
    @Published var isCoreServiceEnabled: Bool = false
    @Published var coreServiceRequiresApproval: Bool = false
    @Published var runningDaemonStatus: ModivCoreDaemonStatus?

    private var syncDebounceTasks: [String: Task<Void, Never>] = [:]
    private var uninstallShutdown = false

    func beginUninstallShutdown() {
        uninstallShutdown = true
        syncDebounceTasks.values.forEach { $0.cancel() }
        syncDebounceTasks.removeAll()
    }
    func cancelUninstallShutdown() {
        uninstallShutdown = false
        refreshServiceStatuses()
    }
    private var readyObserver: NSObjectProtocol?
    private weak var wiredHost: PluginHost?

    var isCoreDaemonAlive: Bool {
        runningDaemonStatus != nil
    }

    private init() {
        refreshServiceStatuses()
        readyObserver = DistributedNotificationCenter.default().addObserver(
            forName: CoreDaemonIPC.daemonReadyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshServiceStatuses()
                if let host = self.wiredHost {
                    self.reconcileDelegation(host: host)
                }
            }
        }
    }

    func refreshServiceStatuses() {
        let mainStatus = SMAppService.mainApp.status
        isLoginItemEnabled = (mainStatus == .enabled)
        loginItemRequiresApproval = (mainStatus == .requiresApproval)

        let agentService = SMAppService.agent(plistName: CoreDaemonIPC.agentPlistName)
        let agentStatus = agentService.status
        runningDaemonStatus = CoreDaemonIPC.probeRunningDaemon()
        isCoreServiceEnabled = (agentStatus == .enabled) || (runningDaemonStatus != nil)
        coreServiceRequiresApproval = (agentStatus == .requiresApproval)
    }

    /// 원클릭 Mac 시작 시 자동 실행 등록/해제 (설정 화면 이동 없이 즉시 처리).
    @discardableResult
    func setLoginItemEnabled(_ enable: Bool) -> (ok: Bool, messageKo: String, messageEn: String) {
        let service = SMAppService.mainApp
        do {
            if enable {
                if service.status != .enabled {
                    try service.register()
                }
                refreshServiceStatuses()
                if service.status == .requiresApproval {
                    return (
                        true,
                        "로그인 항목 등록 요청 완료 — 시스템 설정 > 로그인 항목에서 Modiv를 허용해 주세요.",
                        "Login item registered — approve Modiv in System Settings > Login Items."
                    )
                }
                return (true, "Mac 시작 시 Modiv 자동 실행이 켜졌습니다.", "Launch at Login enabled.")
            } else {
                if service.status == .enabled || service.status == .requiresApproval {
                    try service.unregister()
                }
                refreshServiceStatuses()
                return (true, "Mac 시작 시 자동 실행이 꺼졌습니다.", "Launch at Login disabled.")
            }
        } catch {
            refreshServiceStatuses()
            return (
                false,
                "자동 실행 설정 오류: \(error.localizedDescription)",
                "Failed to update Launch at Login: \(error.localizedDescription)"
            )
        }
    }

    /// 원클릭 상주 코어 엔진 분리 활성화/비활성화 (UI를 닫거나 종료해도 마우스·창스냅·잠자기방지 0ms 무중단 유지).
    @discardableResult
    func setCoreServiceEnabled(_ enable: Bool, host: PluginHost) async -> (ok: Bool, messageKo: String, messageEn: String) {
        guard !uninstallShutdown else { return (false, "제거 중입니다.", "Uninstallation is in progress.") }
        wiredHost = host
        try? host.vault.setKV(pluginID: "_host", key: "core_daemon_enabled", value: enable ? "true" : "false")

        let service = SMAppService.agent(plistName: CoreDaemonIPC.agentPlistName)
        if enable {
            var registeredViaSM = false
            do {
                if service.status != .enabled {
                    try service.register()
                }
                registeredViaSM = true
            } catch {
                registeredViaSM = false
            }

            // SMAppService가 번들 미승인/개발 환경이면 동일 바이너리(--core-daemon) 직접 백그라운드 기동 폴백
            try? await Task.sleep(for: .milliseconds(450))
            guard !uninstallShutdown else { return (false, "제거 중입니다.", "Uninstallation is in progress.") }
            if CoreDaemonIPC.probeRunningDaemon() == nil {
                launchCoreDaemonProcessFallback()
                for _ in 0..<12 {
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !uninstallShutdown else { return (false, "제거 중입니다.", "Uninstallation is in progress.") }
                    if CoreDaemonIPC.probeRunningDaemon() != nil { break }
                }
            }

            refreshServiceStatuses()
            reconcileDelegation(host: host)

            if let alive = runningDaemonStatus {
                guard await requestHandoffAcknowledgement(), !uninstallShutdown else {
                    return (false, "코어 데몬이 인수 확인을 보내지 않았습니다.",
                            "The core daemon started but did not acknowledge the handoff.")
                }
                return (
                    true,
                    "상주 코어 엔진 분리 활성화됨 (PID \(alive.pid)) — 이제 UI 창을 종료해도 모든 기능이 계속 유지됩니다.",
                    "Core Engine active (PID \(alive.pid)) — background modules stay running even if UI closes."
                )
            }
            if registeredViaSM && service.status == .requiresApproval {
                return (
                    true,
                    "코어 에이전트 등록됨 — 시스템 설정 > 로그인 항목에서 백그라운드 허용 시 자동 상주합니다.",
                    "Core agent registered — approve background item in System Settings > Login Items."
                )
            }
            return (
                false,
                "코어 데몬 기동에 실패했습니다. 단독 모드(메뉴바 상주)로 계속 동작합니다.",
                "Core daemon did not start; staying in standalone mode."
            )
        } else {
            // 1) 코어 데몬에 안전 종료 신호 전송 + SMAppService 해제
            DistributedNotificationCenter.default().postNotificationName(
                CoreDaemonIPC.shutdownNotification,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            if service.status == .enabled || service.status == .requiresApproval {
                try? await service.unregister()
            }
            if let pid = runningDaemonStatus?.pid, pid > 0 {
                kill(pid, SIGTERM)
            }
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(120))
                guard !uninstallShutdown else { return (false, "제거 중입니다.", "Uninstallation is in progress.") }
                if CoreDaemonIPC.probeRunningDaemon() == nil { break }
            }
            guard CoreDaemonIPC.probeRunningDaemon() == nil else {
                return (false, "코어 데몬이 종료되지 않았습니다.", "The core daemon did not stop.")
            }

            // 2) UI 프로세스가 모든 모듈을 0ms 끊김 없이 즉시 인수
            refreshServiceStatuses()
            FlagshipStudioRouter.shared.isCoreDelegatedToDaemon = false
            FlagshipStudioRouter.shared.reactivateAllFromDelegation(host: host)
            return (
                true,
                "상주 코어 엔진 분리가 해제되었습니다 (단일 앱 모드로 즉시 전환 완료).",
                "Core Engine separation disabled (switched back to single-app mode)."
            )
        }
    }

    /// 앱 자체 버전 업그레이드 직전, 구버전 바이너리로 실행 중인 코어 데몬을 안전하게 중지한다.
    func stopDaemonForAppUpgrade() {
        DistributedNotificationCenter.default().postNotificationName(
            CoreDaemonIPC.shutdownNotification,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
        if let alive = CoreDaemonIPC.probeRunningDaemon(), alive.pid > 0 {
            kill(alive.pid, SIGTERM)
        }
    }

    /// UI 시작 시 실행 중인 코어 데몬이 있으면 중복 후킹 없이 즉시 위임 모드로 결합한다.
    /// 앱 업데이트 직후 구버전 코어 데몬이 남아 있으면 새 바이너리로 자동 무중단 교체한다.
    func reconcileOnUILaunch(host: PluginHost) {
        guard !uninstallShutdown else { return }
        wiredHost = host
        let wantCore = (try? host.vault.getKV(pluginID: "_host", key: "core_daemon_enabled")) == "true"
        let currentAppVersion = ModivCommunityConfig.currentAppVersion
        refreshServiceStatuses()

        if let alive = runningDaemonStatus,
           !alive.bundleVersion.isEmpty,
           alive.bundleVersion != currentAppVersion {
            stopDaemonForAppUpgrade()
            Task { @MainActor [weak self] in
                guard let self else { return }
                for _ in 0..<10 {
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !self.uninstallShutdown else { return }
                    if CoreDaemonIPC.probeRunningDaemon() == nil { break }
                }
                guard !self.uninstallShutdown else { return }
                if wantCore {
                    let service = SMAppService.agent(plistName: CoreDaemonIPC.agentPlistName)
                    if service.status == .enabled {
                        try? await service.unregister()
                    }
                    guard !self.uninstallShutdown else { return }
                    try? service.register()
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !self.uninstallShutdown else { return }
                    if CoreDaemonIPC.probeRunningDaemon() == nil {
                        self.launchCoreDaemonProcessFallback()
                    }
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !self.uninstallShutdown else { return }
                }
                self.refreshServiceStatuses()
                self.reconcileDelegation(host: host)
            }
            return
        }

        if wantCore && runningDaemonStatus == nil {
            let service = SMAppService.agent(plistName: CoreDaemonIPC.agentPlistName)
            if service.status != .enabled {
                try? service.register()
            }
            if CoreDaemonIPC.probeRunningDaemon() == nil {
                launchCoreDaemonProcessFallback()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self else { return }
                self.refreshServiceStatuses()
                self.reconcileDelegation(host: host)
            }
        } else {
            reconcileDelegation(host: host)
        }
    }

    func reconcileDelegation(host: PluginHost) {
        guard !uninstallShutdown else { return }
        let alive = CoreDaemonIPC.probeRunningDaemon()
        runningDaemonStatus = alive
        if alive != nil {
            if !FlagshipStudioRouter.shared.isCoreDelegatedToDaemon {
                FlagshipStudioRouter.shared.isCoreDelegatedToDaemon = true
                FlagshipStudioRouter.shared.suspendAllForDaemonDelegation()
                scheduleSyncNotification(pluginID: FlagshipCatalog.clipboardID)
            }
        } else {
            if FlagshipStudioRouter.shared.isCoreDelegatedToDaemon {
                FlagshipStudioRouter.shared.isCoreDelegatedToDaemon = false
                FlagshipStudioRouter.shared.reactivateAllFromDelegation(host: host)
            }
        }
    }

    /// Vault 설정/모듈 변경 시 상주 코어 데몬에 실시간 핫리로드 알림을 30ms 디바운스로 전송한다.
    func scheduleSyncNotification(pluginID: String) {
        guard !uninstallShutdown, isCoreDaemonAlive || FlagshipStudioRouter.shared.isCoreDelegatedToDaemon else { return }
        syncDebounceTasks[pluginID]?.cancel()
        syncDebounceTasks[pluginID] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            self?.syncDebounceTasks[pluginID] = nil
            DistributedNotificationCenter.default().postNotificationName(
                CoreDaemonIPC.syncNotification,
                object: pluginID,
                userInfo: nil,
                deliverImmediately: true
            )
        }
    }

    /// Wait until the daemon has reloaded committed state after the UI released its monitor.
    private func requestHandoffAcknowledgement() async -> Bool {
        let requestID = UUID().uuidString
        let center = DistributedNotificationCenter.default()
        let acknowledgements = AsyncStream<Bool> { continuation in
            let observer = center.addObserver(forName: CoreDaemonIPC.handoffAcknowledgement,
                                              object: requestID, queue: .main) { note in
                continuation.yield(note.userInfo?["accepted"] as? Bool == true)
                continuation.finish()
            }
            continuation.onTermination = { _ in center.removeObserver(observer) }
            Task {
                try? await Task.sleep(for: .seconds(3))
                continuation.finish()
            }
        }
        center.postNotificationName(CoreDaemonIPC.syncNotification,
                                    object: FlagshipCatalog.clipboardID,
                                    userInfo: ["handoffRequestID": requestID],
                                    deliverImmediately: true)
        for await acknowledged in acknowledgements { return acknowledged }
        return false
    }

    private func launchCoreDaemonProcessFallback() {
        guard !uninstallShutdown else { return }
        let execURL = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        guard FileManager.default.isExecutableFile(atPath: execURL.path) else { return }
        let proc = Process()
        proc.executableURL = execURL
        proc.arguments = ["--core-daemon"]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
    }
}

// MARK: - ModivCoreDaemonRunner (`Modiv --core-daemon` Headless Background Engine)

@MainActor
final class ModivCoreDaemonDelegate: NSObject, NSApplicationDelegate {
    private var host: PluginHost!
    private let systemBroker = SystemBroker()
    private var lockFD: Int32 = -1
    private var syncObserver: NSObjectProtocol?
    private var shutdownObserver: NSObjectProtocol?
    private var sigTermSource: DispatchSourceSignal?
    private var sigIntSource: DispatchSourceSignal?
    private var tickTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard acquireExclusiveLock() else {
            NSApp.terminate(nil)
            return
        }

        do {
            host = try PluginHost(keychain: OSKeychainVault(), autoRestore: false)
            FlagshipStudioRouter.shared.isCoreDelegatedToDaemon = false
            FlagshipStudioRouter.shared.wireHost(host)
            host.onSystemToggle = { [weak self] key, enabled in
                _ = self?.systemBroker.handleSystemToggle(key: key, enabled: enabled)
            }
            host.onCopyToClipboard = { text in
                ClipboardProBroker.shared.copyPlainString(text)
            }
            host.restoreOrBootstrap()
            if !PowerBroker.shared.isKeepAwakeActive(),
               (try? host.vault.getKV(pluginID: "_host", key: "keep_awake_enabled")) == "true" {
                let untilEpoch = (try? host.vault.getKV(pluginID: "_host", key: "keep_awake_until_epoch")).flatMap(Int.init) ?? 0
                let allowDisp = (try? host.vault.getKV(pluginID: "_host", key: "keep_awake_allow_display_sleep")) == "true"
                if untilEpoch == 0 {
                    _ = PowerBroker.shared.setKeepAwake(enabled: true, durationMinutes: 0, allowDisplaySleep: allowDisp, persist: false)
                } else {
                    let remSec = Double(untilEpoch) - Date().timeIntervalSince1970
                    if remSec > 30 {
                        _ = PowerBroker.shared.setKeepAwake(enabled: true, durationMinutes: max(1, Int(ceil(remSec / 60.0))), allowDisplaySleep: allowDisp, persist: false)
                    }
                }
            }
            writeStatusSnapshot()
        } catch {
            releaseLockAndCleanup()
            NSApp.terminate(nil)
            return
        }

        // UI에서 설정/모듈이 변경되면 < 30ms 내 Vault WAL에서 실시간 핫리로드
        syncObserver = DistributedNotificationCenter.default().addObserver(
            forName: CoreDaemonIPC.syncNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let changedPlugin = note.object as? String
            let handoffRequestID = note.userInfo?["handoffRequestID"] as? String
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.reloadFromVault(pluginID: changedPlugin)
                if let handoffRequestID {
                    let id = FlagshipCatalog.clipboardID
                    let shouldMonitor = self.host.installedPlugins[id]?.state == .active &&
                        (try? self.host.vault.getKV(pluginID: id, key: "history_consent")) == "true"
                    let monitoring = ClipboardProBroker.shared.isMonitoringActive
                    DistributedNotificationCenter.default().postNotificationName(
                        CoreDaemonIPC.handoffAcknowledgement,
                        object: handoffRequestID,
                        userInfo: ["accepted": !shouldMonitor || monitoring, "clipboardMonitoring": monitoring],
                        deliverImmediately: true
                    )
                }
            }
        }

        shutdownObserver = DistributedNotificationCenter.default().addObserver(
            forName: CoreDaemonIPC.shutdownNotification,
            object: nil,
            queue: .main
        ) { _ in
            NSApp.terminate(nil)
        }

        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)
        let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSrc.setEventHandler { NSApp.terminate(nil) }
        termSrc.resume()
        sigTermSource = termSrc

        let intSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSrc.setEventHandler { NSApp.terminate(nil) }
        intSrc.resume()
        sigIntSource = intSrc

        let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.host?.tickTimers()
            }
        }
        timer.tolerance = 0.5
        tickTimer = timer

        DistributedNotificationCenter.default().postNotificationName(
            CoreDaemonIPC.daemonReadyNotification,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        tickTimer?.invalidate()
        sigTermSource?.cancel()
        sigIntSource?.cancel()
        if let syncObserver { DistributedNotificationCenter.default().removeObserver(syncObserver) }
        if let shutdownObserver { DistributedNotificationCenter.default().removeObserver(shutdownObserver) }
        host?.flushPendingStateWrites()
        FlagshipStudioRouter.shared.teardownAll()
        ClipboardProBroker.shared.stopMonitoring()
        OverlayPanelManager.shared.hideAll()
        DemandDrivenScheduler.shared.suspendAll()
        systemBroker.releaseAll()
        releaseLockAndCleanup()
    }

    private func reloadFromVault(pluginID: String?) {
        guard let host else { return }
        // 전체 모듈 설치/삭제/상태 변경 반영
        let wasActive = pluginID.map { host.installedPlugins[$0]?.state == .active } ?? false
        host.reloadInstalledStatesFromVault()
        // Consent and other module settings can change without changing lifecycle state.
        if wasActive, let pluginID, !pluginID.isEmpty,
           host.installedPlugins[pluginID]?.state == .active {
            FlagshipStudioRouter.shared.handleLifecycle(pluginID: pluginID, event: .activate, host: host)
        }
        writeStatusSnapshot()
    }

    private func acquireExclusiveLock() -> Bool {
        let dir = CoreDaemonIPC.vaultRootURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(CoreDaemonIPC.lockFileURL.path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { return false }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        lockFD = fd
        return true
    }

    private func writeStatusSnapshot() {
        let activeIDs = host?.installedPlugins.values.filter { $0.state == .active }.map(\.id).sorted() ?? []
        let ver = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
        let snap = ModivCoreDaemonStatus(
            pid: getpid(),
            startedAtEpoch: Date().timeIntervalSince1970,
            activeModuleIDs: activeIDs,
            bundleVersion: ver
        )
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: CoreDaemonIPC.statusFileURL, options: .atomic)
        }
    }

    private func releaseLockAndCleanup() {
        try? FileManager.default.removeItem(at: CoreDaemonIPC.statusFileURL)
        if lockFD >= 0 {
            flock(lockFD, LOCK_UN)
            close(lockFD)
            lockFD = -1
        }
    }
}
