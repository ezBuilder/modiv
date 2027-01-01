import Foundation
import ModivBrokers

public struct SelfUninstallPreview: Sendable, Equatable {
    public let bundleID: String
    public let vaultExists: Bool
    /// Nil means the complete size could not be measured.
    public let vaultBytes: UInt64?
    public let tccResetCommand: String
}

/// Coordinates only a specifically approved vault. The caller must stop every
/// writer and unregister the login item and agent before passing the first step.
public final class SelfUninstaller: Sendable {
    public static let defaultBundleID = ModivIdentity.id
    public let bundleID: String

    public init(bundleID: String = SelfUninstaller.defaultBundleID) {
        self.bundleID = bundleID
    }

    public var tccResetSnippet: String { "tccutil reset All \(bundleID)" }

    public func preview(vaultRootURL: URL) -> SelfUninstallPreview {
        let fm = FileManager.default
        let exists = fm.fileExists(atPath: vaultRootURL.path)
        var failed = false
        var bytes: UInt64 = 0
        if exists {
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]
            if let enumerator = fm.enumerator(at: vaultRootURL, includingPropertiesForKeys: Array(keys),
                                             options: [], errorHandler: { _, _ in failed = true; return false }) {
                for case let file as URL in enumerator {
                    do {
                        let properties = try file.resourceValues(forKeys: keys)
                        if properties.isSymbolicLink == true {
                            enumerator.skipDescendants()
                        } else if properties.isRegularFile == true {
                            bytes += UInt64(max(0, properties.fileSize ?? 0))
                        }
                    } catch { failed = true }
                }
            } else {
                failed = true
            }
        }
        return SelfUninstallPreview(bundleID: bundleID, vaultExists: exists,
                                    vaultBytes: failed ? nil : bytes, tccResetCommand: tccResetSnippet)
    }

    public enum RemovalError: LocalizedError {
        case notConfirmed
        case unsafePath
        case incomplete(String)
        case phaseFailed(phase: String, completed: [String], detail: String)

        public var errorDescription: String? {
            switch self {
            case .notConfirmed: return "Removal was not confirmed."
            case .unsafePath: return "The vault path is not the approved installation path."
            case .incomplete(let detail): return detail
            case let .phaseFailed(phase, completed, detail):
                let done = completed.isEmpty ? "none" : completed.joined(separator: ", ")
                return "Removal stopped during \(phase). Completed phases: \(done). \(detail)"
            }
        }
    }

    /// Operations are injected so the production caller and tests use the same
    /// ordering. The encryption keys survive any failed vault or cache removal.
    /// Later phases are idempotent and report where retry must begin.
    public func removeConfirmed(
        confirmed: Bool,
        vaultRootURL: URL,
        approvedVaultRootURL: URL,
        quiesce: () throws -> Void,
        unregisterServices: () throws -> Void,
        removeCredentials: () throws -> Void,
        clearPreferences: () throws -> Void,
        removeCaches: () throws -> Void = {},
        removeVault: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    ) throws {
        guard confirmed else { throw RemovalError.notConfirmed }
        let root = vaultRootURL.standardizedFileURL
        let approved = approvedVaultRootURL.standardizedFileURL
        let isSymlink = (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
        guard root.isFileURL, root.path != "/", root == approved, !isSymlink else {
            throw RemovalError.unsafePath
        }
        var completed: [String] = []
        func run(_ phase: String, _ action: () throws -> Void) throws {
            do {
                try action()
                completed.append(phase)
            } catch {
                throw RemovalError.phaseFailed(phase: phase, completed: completed, detail: error.localizedDescription)
            }
        }
        try run("quiescence", quiesce)
        try run("service removal", unregisterServices)
        try run("cache removal", removeCaches)
        try run("vault removal") {
            if FileManager.default.fileExists(atPath: root.path) {
                try removeVault(root)
            }
            guard !FileManager.default.fileExists(atPath: root.path) else {
                throw RemovalError.incomplete("The vault still exists after removal.")
            }
        }
        try run("preference removal", clearPreferences)
        try run("credential removal", removeCredentials)
    }
}
