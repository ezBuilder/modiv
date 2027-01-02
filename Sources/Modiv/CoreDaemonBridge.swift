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
    static let agentPlistName = "app.ezbuilder.modiv.core.plist"
    static let syncNotification = Notification.Name("app.ezbuilder.modiv.core.sync")
    static let shutdownNotification = Notification.Name("app.ezbuilder.modiv.core.shutdown")
    static let daemonReadyNotification = Notification.Name("app.ezbuilder.modiv.core.ready")

    static var vaultRootURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("app.ezbuilder.modiv", isDirectory: true)
    }

    static var lockFileURL: URL {
        vaultRootURL.appendingPathComponent("core_daemon.lock", isDirectory: false)
    }

    static var statusFileURL: URL {
        vaultRootURL.appendingPathComponent("core_daemon.json", isDirectory: false)
    }

    // A queued notification alone cannot guarantee that the daemon has flushed its last writes.
    static func waitForBackupPause(pluginID: String) throws {
        guard let previous = try checkedDaemonStatus() else { return }
        DistributedNotificationCenter.default().postNotificationName(
            syncNotification, object: "_all", userInfo: nil, deliverImmediately: true
        )
        let deadline = ContinuousClock.now + .seconds(1)
        while ContinuousClock.now < deadline {
            if let status = probeRunningDaemon(), status != previous, !status.activeModuleIDs.contains(pluginID) { return }
            Thread.sleep(forTimeInterval: 0.02)
        }
        throw POSIXError(.ETIMEDOUT)
    }

    /// `flock` 비블로킹 탐지로 실제 살아있는 코어 데몬 PID를 정밀 판별한다(좀비/스테일 파일 오탐 0%).
    static func probeRunningDaemon() -> ModivCoreDaemonStatus? {
        try? checkedDaemonStatus()
    }

    // For a backup, distinguish an absent daemon from a busy lock with unreadable status.
    private static func checkedDaemonStatus() throws -> ModivCoreDaemonStatus? {
        let fd = open(lockFileURL.path, O_RDONLY)
        if fd < 0, errno == ENOENT { return nil }
        guard fd >= 0 else { throw POSIXError(.EACCES) }
        defer { close(fd) }

        // LOCK_EX | LOCK_NB가 실패(EWOULDBLOCK)하면 실제 코어 데몬 프로세스가 락을 쥐고 살아있다는 뜻!
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            flock(fd, LOCK_UN)
            return nil
        }

        let status = try JSONDecoder().decode(ModivCoreDaemonStatus.self, from: Data(contentsOf: statusFileURL))
        guard status.pid > 0, status.pid != getpid(), kill(status.pid, 0) == 0 else {
            throw POSIXError(.ESRCH)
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
                    // Recheck pauses saved before the daemon installed its observer.
                    self.scheduleSyncNotification(pluginID: "_all")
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
            if CoreDaemonIPC.probeRunningDaemon() == nil {
                launchCoreDaemonProcessFallback()
                for _ in 0..<12 {
                    try? await Task.sleep(for: .milliseconds(150))
                    if CoreDaemonIPC.probeRunningDaemon() != nil { break }
                }
            }

            refreshServiceStatuses()
            reconcileDelegation(host: host)

            if let alive = runningDaemonStatus {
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
                if CoreDaemonIPC.probeRunningDaemon() == nil { break }
            }

            // 2) UI 프로세스가 모든 모듈을 0ms 끊김 없이 즉시 인수
            refreshServiceStatuses()
            FlagshipStudioRouter.shared.isCoreDelegatedToDaemon = false
            FlagshipStudioRouter.shared.reactivateAllFromDelegation(host: host)
            _ = MenuBarManagerBroker.shared.reconcileNativeSwitchesOnLaunch(isDaemonOwner: true)
            return (
                true,
                "상주 코어 엔진 분리가 해제되었습니다 (단일 앱 모드로 즉시 전환 완료).",
                "Core Engine separation disabled (switched back to single-app mode)."
            )
        }
    }

    /// 앱 자체 버전 업그레이드 직전, 구버전 바이너리로 실행 중인 코어 데몬을 안전하게 중지한다.
    func stopDaemonForAppUpgrade() {
        _ = MenuBarManagerBroker.shared.restoreAllNativeSwitchesSync()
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
                    if CoreDaemonIPC.probeRunningDaemon() == nil { break }
                }
                if wantCore {
                    let service = SMAppService.agent(plistName: CoreDaemonIPC.agentPlistName)
                    if service.status == .enabled {
                        try? await service.unregister()
                    }
                    try? service.register()
                    try? await Task.sleep(for: .milliseconds(350))
                    if CoreDaemonIPC.probeRunningDaemon() == nil {
                        self.launchCoreDaemonProcessFallback()
                    }
                    try? await Task.sleep(for: .milliseconds(350))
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
        let alive = CoreDaemonIPC.probeRunningDaemon()
        runningDaemonStatus = alive
        if alive != nil {
            if !FlagshipStudioRouter.shared.isCoreDelegatedToDaemon {
                FlagshipStudioRouter.shared.isCoreDelegatedToDaemon = true
                FlagshipStudioRouter.shared.suspendAllForDaemonDelegation()
            }
            _ = MenuBarManagerBroker.shared.reconcileNativeSwitchesOnLaunch(isDaemonOwner: false)
        } else {
            if FlagshipStudioRouter.shared.isCoreDelegatedToDaemon {
                FlagshipStudioRouter.shared.isCoreDelegatedToDaemon = false
                FlagshipStudioRouter.shared.reactivateAllFromDelegation(host: host)
            }
            _ = MenuBarManagerBroker.shared.reconcileNativeSwitchesOnLaunch(isDaemonOwner: true)
        }
    }

    /// Vault 설정/모듈 변경 시 상주 코어 데몬에 실시간 핫리로드 알림을 30ms 디바운스로 전송한다.
    func scheduleSyncNotification(pluginID: String) {
        guard isCoreDaemonAlive || FlagshipStudioRouter.shared.isCoreDelegatedToDaemon else { return }
        // An unrelated preference change must not cancel a pending pause.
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

    private func launchCoreDaemonProcessFallback() {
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
            host = try PluginHost(autoRestore: false)
            FlagshipStudioRouter.shared.isCoreDelegatedToDaemon = false
            FlagshipStudioRouter.shared.isRunningAsCoreDaemon = true
            FlagshipStudioRouter.shared.wireHost(host)
            host.onSystemToggle = { [weak self] key, enabled in
                _ = self?.systemBroker.handleSystemToggle(key: key, enabled: enabled)
            }
            host.onCopyToClipboard = { text in
                ClipboardProBroker.shared.copyPlainString(text)
            }
            host.restoreOrBootstrap()
            _ = MenuBarManagerBroker.shared.reconcileNativeSwitchesOnLaunch(isDaemonOwner: true)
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
            Task { @MainActor [weak self] in
                self?.reloadFromVault(pluginID: changedPlugin)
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

        reconcileTickTimer()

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
        _ = MenuBarManagerBroker.shared.restoreAllNativeSwitchesSync()
        FlagshipStudioRouter.shared.teardownAll()
        ClipboardProBroker.shared.stopMonitoring()
        OverlayPanelManager.shared.hideAll()
        DemandDrivenScheduler.shared.suspendAll()
        systemBroker.releaseAll()
        releaseLockAndCleanup()
    }

    private func reloadFromVault(pluginID: String?) {
        guard let host else { return }
        host.reloadInstalledStatesFromVault(refreshing: pluginID)
        reconcileTickTimer()
        writeStatusSnapshot()
    }

    private func reconcileTickTimer() {
        let needsTick = host?.needsPeriodicTick ?? false
        if needsTick {
            guard tickTimer == nil else { return }
            let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.host?.tickTimers()
                }
            }
            timer.tolerance = 0.5
            tickTimer = timer
        } else {
            tickTimer?.invalidate()
            tickTimer = nil
        }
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
