import Foundation
import ModivCore
import ModivBrokers

/// A synthetic host for exercising the production host and clipboard broker in separate processes.
/// It does not access the system pasteboard or register OS services.
@MainActor
final class LifecycleFixture {
    let root: URL
    let host: PluginHost
    let broker: ClipboardProBroker
    var counter = 0
    var reads = 0
    var timers = 0
    var activations = 0
    var suspensions = 0
    var tick: (() -> Void)?

    init(root: URL) throws {
        self.root = root
        host = try PluginHost(vaultRootURL: root, keychain: InMemoryKeychainVault())
        broker = ClipboardProBroker(keyProvider: { _ in Data(repeating: 42, count: 32) },
                                     vaultDataURL: root.appendingPathComponent("fixture-data"),
                                     vaultCacheURL: root.appendingPathComponent("fixture-cache"))
        host.onFlagshipLifecycle = { [weak self] id, event in
            guard id == FlagshipCatalog.clipboardID, let self else { return }
            switch event {
            case .activate: self.activations += 1; self.start()
            case .suspend: self.suspensions += 1; self.broker.stopMonitoring()
            case .teardown: self.broker.stopMonitoring()
            }
        }
        host.restoreOrBootstrap()
    }

    func start() {
        let input = ClipboardProBroker.MonitorInput(changeCount: { [weak self] in self?.counter ?? 0 },
            capture: { [weak self] in
                guard let self else { return }
                self.reads += 1
                _ = self.broker.ingestText("synthetic-\(self.counter)")
            }, schedule: { [weak self] callback in
                self?.timers += 1
                self?.tick = callback
                return { [weak self] in self?.timers -= 1 }
            })
        let vault = host.vault
        broker.startMonitoring(vaultRoot: root, permitted: {
            (try? vault.getKV(pluginID: FlagshipCatalog.clipboardID, key: "state")) == PluginState.active.rawValue &&
            (try? vault.getKV(pluginID: FlagshipCatalog.clipboardID, key: "history_consent")) == "true"
        }, input: input)
    }

    func execute(_ command: String) -> [String: Any] {
        switch command {
        case "sync":
            host.reloadInstalledStatesFromVault()
            if host.installedPlugins[FlagshipCatalog.clipboardID]?.state == .active { start() }
        case "pause", "resume":
            let active = host.installedPlugins[FlagshipCatalog.clipboardID]?.state == .active
            if (command == "pause" && active) || (command == "resume" && !active) {
                host.toggleRestrictedMode(pluginID: FlagshipCatalog.clipboardID)
            }
        case "release": broker.stopMonitoring()
        case "tick": counter += 1; tick?()
        case "stale": tick?()
        default: break
        }
        return ["state": host.installedPlugins[FlagshipCatalog.clipboardID]?.state.rawValue ?? "missing",
                "monitor": broker.isMonitoringActive, "reads": reads, "timers": timers,
                "activations": activations, "suspensions": suspensions]
    }
}

@main
struct LifecycleFixtureEntry {
    @MainActor static func main() {
        guard CommandLine.arguments.count == 2 else { exit(2) }
        do {
            let fixture = try LifecycleFixture(root: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
            while let command = readLine() {
                let result = fixture.execute(command)
                let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
                FileHandle.standardOutput.write(data + Data([10]))
                if command == "quit" { break }
            }
        } catch {
            // Type only, with no paths or data from the fixture.
            fputs("fixture_error_kind=\(String(describing: type(of: error)))\n", stderr)
            exit(1)
        }
    }
}
