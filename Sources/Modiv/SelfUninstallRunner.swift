import AppKit
import Darwin
import Foundation
import ModivBrokers
import ModivCore
import Security
import ServiceManagement

/// Runs only as a child of a confirmed GUI removal. It accepts no paths.
@MainActor
enum SelfUninstallRunner {
    static func start(host: PluginHost) async throws {
        guard Bundle.main.bundleIdentifier == ModivIdentity.id,
              Bundle.main.bundleURL.pathExtension == "app" else {
            throw SelfUninstaller.RemovalError.incomplete("Removal requires a packaged Modiv application.")
        }

        let controller = CoreDaemonController.shared
        let agent = SMAppService.agent(plistName: CoreDaemonIPC.agentPlistName)
        let login = SMAppService.mainApp
        let previousAgentStatus = agent.status
        let previousLoginStatus = login.status
        let previousDaemonSetting = try host.vault.getKV(pluginID: "_host", key: "core_daemon_enabled")
        var modulesTornDown = false
        controller.beginUninstallShutdown()
        do {
            try host.vault.setKV(pluginID: "_host", key: "core_daemon_enabled", value: "false")
            host.flushPendingStateWrites()
            if agent.status == .enabled || agent.status == .requiresApproval {
                try await agent.unregister()
            }
            if login.status == .enabled || login.status == .requiresApproval {
                try await login.unregister()
            }
            controller.stopDaemonForAppUpgrade()
            for _ in 0..<30 {
                if !daemonLocked() { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard !daemonLocked() else {
                throw SelfUninstaller.RemovalError.incomplete("The core daemon did not stop. No vault data was removed.")
            }
            FlagshipStudioRouter.shared.teardownAll()
            ClipboardProBroker.shared.stopMonitoring()
            modulesTornDown = true
            host.flushPendingStateWrites()

            let process = Process()
            process.executableURL = Bundle.main.executableURL
            process.arguments = ["--finish-uninstall", String(getpid())]
            process.standardInput = FileHandle.nullDevice
            let ready = Pipe()
            process.standardOutput = ready
            process.standardError = FileHandle.nullDevice
            try process.run()
            let reader = ready.fileHandleForReading
            var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&descriptor, 1, 5_000) == 1,
                  String(data: reader.readData(ofLength: 5), encoding: .utf8) == "READY" else {
                if process.isRunning { process.terminate() }
                throw SelfUninstaller.RemovalError.incomplete("The cleanup helper did not start. The vault was not removed.")
            }
            NSApp.terminate(nil)
        } catch {
            var outstanding: [String] = []
            do {
                // An absent value has the same disabled meaning as false.
                try host.vault.setKV(pluginID: "_host", key: "core_daemon_enabled",
                                     value: previousDaemonSetting ?? "false")
            } catch { outstanding.append("daemon preference") }
            if previousLoginStatus == .enabled || previousLoginStatus == .requiresApproval {
                do {
                    if login.status != .enabled && login.status != .requiresApproval { try login.register() }
                    if previousLoginStatus == .enabled && login.status != .enabled { outstanding.append("login item approval") }
                } catch { outstanding.append("login item") }
            }
            if previousAgentStatus == .enabled || previousAgentStatus == .requiresApproval {
                do {
                    if agent.status != .enabled && agent.status != .requiresApproval { try agent.register() }
                    if previousAgentStatus == .enabled && agent.status != .enabled { outstanding.append("daemon registration approval") }
                } catch { outstanding.append("daemon registration") }
            }
            controller.cancelUninstallShutdown()
            if modulesTornDown && !daemonLocked() {
                FlagshipStudioRouter.shared.isCoreDelegatedToDaemon = false
                FlagshipStudioRouter.shared.reactivateAllFromDelegation(host: host)
            }
            controller.reconcileOnUILaunch(host: host)
            let detail = outstanding.isEmpty ? "Previous service settings were restored."
                : "Restore these settings manually: \(outstanding.joined(separator: ", "))."
            throw SelfUninstaller.RemovalError.incomplete("\(error.localizedDescription) \(detail)")
        }
    }

    static func daemonLocked() -> Bool {
        let lock = CoreDaemonIPC.lockFileURL
        guard FileManager.default.fileExists(atPath: lock.path) else { return false }
        let fd = open(lock.path, O_RDONLY)
        guard fd >= 0 else { return true }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { return true }
        flock(fd, LOCK_UN)
        return false
    }

    static func finish(parentPID: pid_t) {
        guard parentPID > 1, getppid() == parentPID,
              Bundle.main.bundleIdentifier == ModivIdentity.id,
              Bundle.main.bundleURL.pathExtension == "app",
              let parent = NSRunningApplication(processIdentifier: parentPID),
              parent.bundleIdentifier == ModivIdentity.id,
              parent.executableURL?.standardizedFileURL == Bundle.main.executableURL?.standardizedFileURL else { return }
        FileHandle.standardOutput.write(Data("READY".utf8))
        let fm = FileManager.default
        let logs = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent(ModivIdentity.id, isDirectory: true)
        let report = logs.appendingPathComponent("uninstall-report.txt")
        func record(_ message: String) {
            try? fm.createDirectory(at: logs, withIntermediateDirectories: true)
            try? Data(message.utf8).write(to: report, options: .atomic)
            NSWorkspace.shared.open(report)
        }
        for _ in 0..<300 {
            if kill(parentPID, 0) != 0 && errno == ESRCH { break }
            usleep(100_000)
        }
        guard kill(parentPID, 0) != 0 && errno == ESRCH else {
            record("Removal stopped because the app did not exit. No vault data was removed.")
            return
        }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: ModivIdentity.id).allSatisfy({ $0.processIdentifier == getpid() }),
              !daemonLocked() else {
            record("Removal stopped because an app or daemon is still running. No vault data was removed.")
            return
        }
        let root = CoreDaemonIPC.vaultRootURL.standardizedFileURL
        let cache = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(ModivIdentity.id, isDirectory: true).standardizedFileURL
        var heldLock: Int32 = -1
        if fm.fileExists(atPath: root.path) {
            guard ((try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false) == false else {
                record("Removal stopped because the vault is a symbolic link.")
                return
            }
            heldLock = open(CoreDaemonIPC.lockFileURL.path, O_RDWR | O_CREAT | O_NOFOLLOW, 0o600)
            guard heldLock >= 0 else {
                record("Removal stopped because the daemon lock could not be opened.")
                return
            }
            guard flock(heldLock, LOCK_EX | LOCK_NB) == 0 else {
                close(heldLock)
                record("Removal stopped because the daemon lock is held.")
                return
            }
        }
        defer {
            if heldLock >= 0 {
                flock(heldLock, LOCK_UN)
                close(heldLock)
            }
        }
        do {
            try SelfUninstaller().removeConfirmed(
                confirmed: true, vaultRootURL: root, approvedVaultRootURL: root,
                quiesce: {
                    guard NSRunningApplication.runningApplications(withBundleIdentifier: ModivIdentity.id).allSatisfy({ $0.processIdentifier == getpid() }) else {
                        throw SelfUninstaller.RemovalError.incomplete("A Modiv process is still running.")
                    }
                },
                unregisterServices: {
                    let login = SMAppService.mainApp.status
                    let agent = SMAppService.agent(plistName: CoreDaemonIPC.agentPlistName).status
                    guard login != .enabled, login != .requiresApproval,
                          agent != .enabled, agent != .requiresApproval else {
                        throw SelfUninstaller.RemovalError.incomplete("A login item or agent remains registered.")
                    }
                },
                removeCredentials: { try deleteModivSecrets() },
                clearPreferences: {
                    UserDefaults.standard.removePersistentDomain(forName: ModivIdentity.id)
                    guard UserDefaults.standard.synchronize(),
                          UserDefaults.standard.persistentDomain(forName: ModivIdentity.id) == nil else {
                        throw SelfUninstaller.RemovalError.incomplete("Could not verify preference removal.")
                    }
                },
                removeCaches: {
                    if fm.fileExists(atPath: cache.path) {
                        guard ((try? cache.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false) == false else {
                            throw SelfUninstaller.RemovalError.unsafePath
                        }
                        try fm.removeItem(at: cache)
                    }
                    guard !fm.fileExists(atPath: cache.path) else {
                        throw SelfUninstaller.RemovalError.incomplete("The cache remains.")
                    }
                })
            guard !fm.fileExists(atPath: root.path), !fm.fileExists(atPath: cache.path) else {
                throw SelfUninstaller.RemovalError.incomplete("Some Modiv files remain.")
            }
            record("Modiv vault, cache and scoped credentials were removed. Remove the remaining application bundle manually. macOS-managed permission records were not changed. User exports were kept.")
        } catch {
            let summary: String
            if case SelfUninstaller.RemovalError.phaseFailed(let phase, let completed, _) = error {
                summary = "Stopped during \(phase) after \(completed.count) completed phases."
            } else {
                summary = "Verification failed (code \((error as NSError).code))."
            }
            record("Removal did not finish. \(summary)\nRetry removal to finish outstanding phases. Check whether the vault still exists before restarting the app. The application bundle and user exports remain.")
        }
    }

    private static func deleteModivSecrets() throws {
        let prefix = ModivIdentity.pluginServicePrefix()
        func scopedServices() throws -> Set<String> {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecReturnAttributes as String: true,
                kSecMatchLimit as String: kSecMatchLimitAll,
                kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail
            ]
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return [] }
            guard status == errSecSuccess else { throw KeychainVaultError.osStatus(status) }
            guard let rows = result as? [[String: Any]] else {
                throw SelfUninstaller.RemovalError.incomplete("Could not inspect scoped Keychain entries.")
            }
            return Set(rows.compactMap { $0[kSecAttrService as String] as? String }.filter { $0.hasPrefix(prefix) })
        }
        for service in try scopedServices() {
            let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                         kSecAttrService as String: service,
                                         kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail]
            let deleted = SecItemDelete(query as CFDictionary)
            guard deleted == errSecSuccess || deleted == errSecItemNotFound else {
                throw KeychainVaultError.osStatus(deleted)
            }
        }
        guard try scopedServices().isEmpty else {
            throw SelfUninstaller.RemovalError.incomplete("Some scoped Keychain entries remain.")
        }
    }
}
