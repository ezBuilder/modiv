import Darwin
import Foundation
import ModivBrokers

/// Entry points for the signed helper and application startup.
/// Production execution stays gated until signed acceptance has completed.
public enum ModivUpdateOrchestrator {
    public static func stagedURL(for live: URL) -> URL {
        live.deletingLastPathComponent().appendingPathComponent(".\(live.lastPathComponent).update-staged.app")
    }

    private static func transaction(for live: URL) throws -> BundleExchange {
        guard ModivAppSelfUpdater.signedAcceptanceComplete,
              let teamID = ModivAppSelfUpdater.configuredTeamID(in: live)
                ?? ModivAppSelfUpdater.configuredTeamID(in: stagedURL(for: live)) else {
            throw ModivSelfUpdateError.installationUnavailable
        }
        let expectedTeam = teamID
        return BundleExchange(live: live, staged: stagedURL(for: live), inspect: { url in
            try ModivAppSelfUpdater.inspectTrustedDistribution(at: url, expectedTeamID: expectedTeam).version
        })
    }

    /// Launch only after the caller has stopped the daemon and drained writers.
    /// The helper waits for this process to exit before exchanging bundles.
    public static func launchHelper(live: URL, expectedVersion: String) throws {
        guard ModivAppSelfUpdater.signedAcceptanceComplete,
              let team = ModivAppSelfUpdater.configuredTeamID(in: live) else {
            throw ModivSelfUpdateError.installationUnavailable
        }
        let current = try ModivAppSelfUpdater.inspectTrustedDistribution(at: live, expectedTeamID: team)
        let incoming = try ModivAppSelfUpdater.inspectTrustedDistribution(at: stagedURL(for: live), expectedTeamID: team)
        try ModivAppSelfUpdater.validateUpdateIdentities(current: current, candidate: incoming,
                                                        expectedVersion: expectedVersion, expectedTeamID: team)
        let helper = Process()
        helper.executableURL = live.appendingPathComponent("Contents/Library/Helpers/ModivUpdater")
        helper.arguments = ["--apply", live.path, expectedVersion, String(getpid())]
        let ready = Pipe()
        helper.standardOutput = ready
        try helper.run()
        let reader = ready.fileHandleForReading
        var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&descriptor, 1, 30_000) == 1, try reader.read(upToCount: 1) == Data([1]) else {
            if helper.isRunning { helper.terminate() }
            throw ModivSelfUpdateError.installationUnavailable
        }
    }

    /// The caller must already have stopped the daemon and other writers.
    public static func install(live: URL, expectedVersion: String, parentPID: Int32) throws {
        try UpdateProcessLock.withLock(live: live) {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            let daemonLock = appSupport.appendingPathComponent(ModivAppSelfUpdater.distributionBundleID, isDirectory: true)
                .appendingPathComponent("core_daemon.lock")
            guard let daemonLease = ProcessLease(daemonLock) else {
                throw ModivSelfUpdateError.atomicReplacementFailed("Daemon is active or its lease is unavailable.")
            }
            try withExtendedLifetime(daemonLease) {
                let tx = try transaction(for: live)
                guard parentPID > 1, parentPID == getppid(),
                      let team = ModivAppSelfUpdater.configuredTeamID(in: live) else {
                    throw ModivSelfUpdateError.installationUnavailable
                }
                let current = try ModivAppSelfUpdater.inspectTrustedDistribution(at: live, expectedTeamID: team)
                let candidate = try ModivAppSelfUpdater.inspectTrustedDistribution(at: stagedURL(for: live), expectedTeamID: team)
                try ModivAppSelfUpdater.validateUpdateIdentities(current: current, candidate: candidate,
                                                                expectedVersion: expectedVersion, expectedTeamID: team)
                try tx.stage(expected: expectedVersion)
                // Readiness means the daemon lease and update journal are both held.
                try FileHandle.standardOutput.write(contentsOf: Data([0x01]))
                let deadline = Date().addingTimeInterval(30)
                while kill(parentPID, 0) == 0 && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
                guard kill(parentPID, 0) != 0 && errno == ESRCH else { throw ModivSelfUpdateError.installationUnavailable }
                try tx.activate { installed in try launchAndAwaitHealth(installed) }
            }
        }
    }

    /// Invoke before loading persistent state, except during an update health launch.
    public static func recoverIfNeeded(live: URL) throws {
        if try UpdateHealthChannel.connectIfPresent(live: live, environment: ProcessInfo.processInfo.environment) { return }
        let journal = live.appendingPathExtension("update-journal")
        let lock = live.appendingPathExtension("update-lock")
        guard FileManager.default.fileExists(atPath: journal.path) || FileManager.default.fileExists(atPath: lock.path) else { return }
        try UpdateProcessLock.withLock(live: live) {
            guard FileManager.default.fileExists(atPath: journal.path) else { return }
            try transaction(for: live).recover()
        }
    }

    /// Invoke only after the application has completed its startup health checks.
    public static func acknowledgeHealth() throws {
        try UpdateHealthChannel.acknowledge(environment: ProcessInfo.processInfo.environment)
    }

    private static func launchAndAwaitHealth(_ app: URL) throws -> Bool {
        let channel = try UpdateHealthChannel()
        let process = Process()
        process.executableURL = app.appendingPathComponent("Contents/MacOS/Modiv")
        process.environment = channel.environment(ProcessInfo.processInfo.environment)
        try process.run()
        let healthy: Bool
        do { healthy = try channel.waitForHealth(childPID: process.processIdentifier, timeout: 30) }
        catch {
            if process.isRunning { process.terminate(); process.waitUntilExit() }
            throw error
        }
        if !healthy && process.isRunning { process.terminate(); process.waitUntilExit() }
        return healthy
    }
}
