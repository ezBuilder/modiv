import Foundation

/// Thin facade delegating Action Ring execution and Undo to `ActionRingPluginRegistry`.
public final class ActionRingExecutor: @unchecked Sendable {
    public static let shared = ActionRingExecutor()

    private let registry: ActionRingPluginRegistry

    public init(registry: ActionRingPluginRegistry = .shared) {
        self.registry = registry
    }

    public func executePlugin(
        id: String,
        urls: [URL],
        dominantKind: ActionRingFileKind? = nil,
        destinationDirectory: URL? = nil,
        revealInFinder: Bool = true,
        uiActionHandler: (@Sendable (String, [URL]) -> ActionRingPluginResult)? = nil,
        progress: @escaping @Sendable (Double, String?) -> Void = { _, _ in }
    ) -> ActionRingPluginResult {
        let resolvedKind = dominantKind ?? ActionRingLogic.resolveContext(urls: urls, registry: registry).dominantKind
        let context = ActionRingExecutionContext(
            urls: urls,
            dominantKind: resolvedKind,
            destinationDirectory: destinationDirectory,
            revealInFinder: revealInFinder,
            uiActionHandler: uiActionHandler
        )
        return registry.execute(pluginID: id, context: context, progress: progress)
    }

    public func undo(_ record: ActionRingUndoRecord) -> Bool {
        registry.undo(record: record)
    }
}
