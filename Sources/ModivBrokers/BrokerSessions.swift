import Foundation

/// A host-owned registry. Module code never receives authority to create grants.
/// Helper connections must authenticate the host before accepting session setup.
public final class BrokerSessions: @unchecked Sendable {
    public struct Session: Equatable, Sendable {
        public let id: UUID
        public let moduleID: String
        public let runtime: String
        fileprivate let allowedCommands: Set<String>
    }

    private let lock = NSLock()
    private var byModule: [String: Session] = [:]
    private let onRevoke: (UUID) -> Void

    public init(onRevoke: @escaping (UUID) -> Void = { _ in }) {
        self.onRevoke = onRevoke
    }

    @discardableResult
    public func register(moduleID: String, runtime: String, allowedCommands: Set<String>) -> UUID? {
        guard Self.validIdentifier(moduleID), ["native_flagship", "script", "wasm"].contains(runtime),
              allowedCommands.allSatisfy(Self.validCommand) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let old = byModule[moduleID], old.runtime == runtime, old.allowedCommands == allowedCommands {
            return old.id
        }
        if let old = byModule.removeValue(forKey: moduleID) { onRevoke(old.id) }
        let session = Session(id: UUID(), moduleID: moduleID, runtime: runtime, allowedCommands: allowedCommands)
        byModule[moduleID] = session
        return session.id
    }

    public func sessionID(for moduleID: String) -> UUID? {
        lock.lock()
        defer { lock.unlock() }
        return byModule[moduleID]?.id
    }

    public func revoke(moduleID: String) {
        lock.lock()
        defer { lock.unlock() }
        if let old = byModule.removeValue(forKey: moduleID) { onRevoke(old.id) }
    }

    /// The lock remains held through dispatch, so revocation acknowledges only
    /// after previously admitted synchronous operations have returned.
    public func perform(moduleID: String, sessionID: UUID, command: String,
                        arguments: [String: String], dispatch: () -> [String: Any]) -> [String: Any] {
        guard Self.validCommand(command), Self.validArguments(arguments) else {
            return ["ok": false, "error": "invalid_broker_request"]
        }
        lock.lock()
        defer { lock.unlock() }
        guard let session = byModule[moduleID], session.id == sessionID,
              session.allowedCommands.contains(command) else {
            return ["ok": false, "error": "broker_authorization_denied"]
        }
        return dispatch()
    }

    private static func validIdentifier(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 128 && id.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_")).contains($0) && $0.isASCII
        }
    }

    private static func validCommand(_ command: String) -> Bool {
        validIdentifier(command) && command.contains(".")
    }

    private static func validArguments(_ arguments: [String: String]) -> Bool {
        guard arguments.count <= 32 else { return false }
        var bytes = 0
        for (key, value) in arguments {
            guard validIdentifier(key), value.utf8.count <= 16_384, !value.contains("\0") else { return false }
            bytes += key.utf8.count + value.utf8.count
            if bytes > 32_768 { return false }
        }
        return true
    }
}
