import Foundation
import ModivCore
import ModivBrokers

private final class Endpoint: NSObject, ModivServiceProtocol {
    private let domain: ServiceDomain
    private weak var peer: NSXPCConnection?
    private var binding: (UUID, String)?
    private let lock = NSLock()
    private let runtime = RuntimeEndpoint()

    init(_ domain: ServiceDomain, peer: NSXPCConnection) {
        self.domain = domain
        self.peer = peer
    }

    func send(_ bytes: Data, reply: @escaping (Data?) -> Void) {
        guard bytes.count <= ServiceChannel.maximumSize, peer != nil else { reply(nil); return }
        if bytes == Data("probe".utf8) {
            reply(Data("\(domain.rawValue):\(getpid())".utf8))
            return
        }
        lock.lock()
        defer { lock.unlock() }
        if domain == .runtime, let peer {
            reply(try? runtime.run(bytes, peer: peer))
            return
        }
        guard let request = try? JSONDecoder().decode(ServiceMessage.self, from: bytes),
              !request.moduleID.isEmpty, request.moduleID.utf8.count <= 128,
              domain.accepts(request.command, request.arguments) else { reply(nil); return }
        if let binding {
            guard binding.0 == request.session && binding.1 == request.moduleID else { reply(nil); return }
        } else { binding = (request.session, request.moduleID) }
        let result = dispatch(request)
        guard JSONSerialization.isValidJSONObject(result),
              let data = try? JSONSerialization.data(withJSONObject: result), data.count <= ServiceChannel.maximumSize
        else { reply(nil); return }
        reply(data)
    }

    private func dispatch(_ r: ServiceMessage) -> [String:Any] {
        let args = r.arguments
        switch domain {
        case .audio:
            if r.command == "audio.set_input_volume", let raw = Float(args["volume"] ?? "") {
                return ["ok": AudioBroker.shared.setInputVolume(raw > 1 ? raw / 100 : raw)]
            }
            return AudioBroker.shared.execute(command: r.command, arguments: args)
        case .capture: return VisionCaptureBroker.shared.execute(command: r.command, arguments: args)
        case .input:
            return DispatchQueue.main.sync {
                InputSourceBroker.shared.execute(command: r.command, arguments: args)
            }
        case .cleaner:
            if r.command == "cleaner.trash_caches" {
                guard r.moduleID == FlagshipCatalog.cleanerID, let raw = args["kinds"] else { return ["ok": false] }
                let kinds = Set(raw.components(separatedBy: ",").compactMap(DeveloperCacheKind.init))
                // Use a request-local store so concurrent sessions cannot mix
                // undo records and return the records belonging to this operation.
                let broker = CleanerAuditBroker(undoStore: CleanerUndoStore(maxRecords: 100_000))
                let matches = broker.scanDeveloperCaches().filter { kinds.contains($0.kind) }
                guard !matches.isEmpty else { return ["ok": false] }
                let report = broker.trashDeveloperCaches(matches)
                var response = encoded(report)
                if let records = try? JSONEncoder().encode(broker.allTrashRecords()) {
                    response["undo_records"] = records.base64EncodedString()
                }
                return response
            }
            return CleanerAuditBroker.shared.execute(command: r.command, arguments: args)
        case .network:
            if r.command == "netguard.connections" {
                guard r.moduleID == FlagshipCatalog.netGuardID else { return ["ok": false] }
                let scan = NetGuardBroker.shared.scanActiveConnectionsDetailed(forceRefresh: args["force"] == "true")
                return encoded(scan)
            }
            return NetGuardBroker.shared.execute(command: r.command, arguments: args)
        case .runtime: return ["ok": false]
        }
    }

    private func encoded<T: Encodable>(_ value: T) -> [String:Any] {
        guard let data = try? JSONEncoder().encode(value) else { return ["ok": false] }
        return ["ok": true, "payload": data.base64EncodedString()]
    }
}

private final class Delegate: NSObject, NSXPCListenerDelegate {
    let domain: ServiceDomain
    let requirement: String
    init(_ domain: ServiceDomain, requirement: String) { self.domain = domain; self.requirement = requirement }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == geteuid() else { return false }
        connection.setCodeSigningRequirement(requirement)
        if domain == .runtime { connection.remoteObjectInterface = NSXPCInterface(with: ModivServiceProtocol.self) }
        connection.exportedInterface = NSXPCInterface(with: ModivServiceProtocol.self)
        connection.exportedObject = Endpoint(domain, peer: connection)
        connection.resume()
        return true
    }
}

private func serve() throws {
    let service = Bundle.main.bundleURL
    let app = service.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard service.pathExtension == "xpc", app.pathExtension == "app",
          let id = [ModivIdentity.development, ModivIdentity.distribution].first(where: { Bundle.main.bundleIdentifier?.hasPrefix($0 + ".") == true }),
          let domain = ServiceDomain.allCases.first(where: { Bundle.main.bundleIdentifier == id + "." + $0.rawValue })
    else { throw PeerIdentity.Failure.invalidPeer }
    let listener = NSXPCListener.service()
    let requirement = try domain == .runtime ? PeerIdentity.runtimeHostRequirement(identifier: id) : PeerIdentity.requirement(for: app, identifier: id)
    let delegate = Delegate(domain, requirement: requirement)
    listener.delegate = delegate
    withExtendedLifetime(delegate) { listener.resume() }
}
do { try serve() } catch { exit(1) }
