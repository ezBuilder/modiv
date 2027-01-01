import Foundation

/// Separates background consent by feature. Manual actions are one-shot and do
/// not change consent. Cancelling a scope also cancels its in-flight task.
@MainActor
public final class OutboundRequestCoordinator {
    public enum Scope: Hashable, Sendable {
        case appUpdates
        case moduleUpdates
        case community
    }

    private var enabled: Set<Scope> = []
    private var tasks: [Scope: Task<Void, Never>] = [:]

    public init() {}

    public func setEnabled(_ enabled: Bool, for scope: Scope) {
        if enabled {
            self.enabled.insert(scope)
        } else {
            self.enabled.remove(scope)
            tasks.removeValue(forKey: scope)?.cancel()
        }
    }

    public func isEnabled(_ scope: Scope) -> Bool { enabled.contains(scope) }

    /// Waits for requests scheduled so far. Useful to observe completion at
    /// lifecycle boundaries without relying on arbitrary delays.
    public func waitForIdle() async {
        let current = Array(tasks.values)
        for task in current { await task.value }
    }

    public func run(scope: Scope, userInitiated: Bool = false,
                    operation: @escaping @MainActor () async -> Void) {
        guard userInitiated || enabled.contains(scope) else { return }
        tasks.removeValue(forKey: scope)?.cancel()
        tasks[scope] = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled,
                  userInitiated || self.enabled.contains(scope) else { return }
            await operation()
        }
    }
}
