import Foundation
import Security

// Only Foundation Data crosses this interface. Both peers decode bounded, typed messages.
@objc public protocol ModivServiceProtocol {
    func send(_ bytes: Data, reply: @escaping (Data?) -> Void)
}

public enum ServiceDomain: String, CaseIterable, Codable {
    case input, audio, capture, cleaner, network, runtime

    public static func route(_ command: String) -> ServiceDomain? {
        switch command {
        case "input.snapshot", "input.select", "input.natural_scroll": return .input
        case "audio.snapshot", "audio.set_output", "audio.set_input", "audio.set_volume",
             "audio.set_input_volume", "audio.toggle_mute", "audio.toggle_input_mute", "audio.bt_mic_guard": return .audio
        case "capture.ocr_clipboard", "capture.snap_ocr", "capture.compress_clipboard", "capture.color_convert": return .capture
        case "cleaner.scan_apps", "cleaner.scan_junk", "cleaner.trash_caches": return .cleaner
        case "netguard.connections", "netguard.status": return .network
        default: return nil
        }
    }

    public func accepts(_ command: String, _ arguments: [String: String]) -> Bool {
        guard Self.route(command) == self, arguments.count <= 1,
              arguments.values.allSatisfy({ $0.utf8.count <= 512 && !$0.contains("\0") }) else { return false }
        switch command {
        case "audio.set_input", "audio.set_output": return (UInt32(arguments["id"] ?? "") ?? 0) > 0
        case "audio.set_volume", "audio.set_input_volume":
            guard let v = Double(arguments["volume"] ?? "") else { return false }
            return v.isFinite && (0...100).contains(v)
        case "input.select": return arguments["id"]?.isEmpty == false
        case "input.natural_scroll": return ["true", "false"].contains(arguments["enabled"])
        case "capture.ocr_clipboard": return arguments.isEmpty || ["true", "false"].contains(arguments["join_lines"])
        case "capture.snap_ocr": return arguments.isEmpty || ["true", "false"].contains(arguments["hide_desktop"])
        case "capture.compress_clipboard":
            return arguments.isEmpty || (0...1).contains(Double(arguments["quality"] ?? "") ?? -1)
        case "capture.color_convert": return (arguments["hex"]?.utf8.count ?? 0) > 0
        case "cleaner.scan_apps": return arguments.isEmpty || (1...100).contains(Int(arguments["limit"] ?? "") ?? 0)
        case "cleaner.trash_caches":
            guard let kinds = arguments["kinds"], !kinds.isEmpty else { return false }
            return kinds.components(separatedBy: ",").allSatisfy { DeveloperCacheKind(rawValue: $0) != nil }
        case "netguard.connections": return arguments.isEmpty || ["true", "false"].contains(arguments["force"])
        default: return arguments.isEmpty
        }
    }
}

public struct ServiceMessage: Codable {
    public let moduleID: String
    public let session: UUID
    public let command: String
    public let arguments: [String: String]
}

public enum PeerIdentity {
    public enum Failure: Error { case invalidPeer, disconnected, malformed, timeout }

    // Pin the actual code directory for local builds. Distribution peers also need the
    // same Team ID and an Apple-issued Developer ID Application signing certificate.
    public static func requirement(for bundle: URL, identifier: String) throws -> String {
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: 0)
        guard SecStaticCodeCreateWithPath(bundle as CFURL, flags, &code) == errSecSuccess, let code else { throw Failure.invalidPeer }
        var attributes: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &attributes) == errSecSuccess,
              let info = attributes as? [String: Any], info[kSecCodeInfoIdentifier as String] as? String == identifier,
              let hash = info[kSecCodeInfoUnique as String] as? Data, hash.count == 20 else { throw Failure.invalidPeer }
        let hex = hash.map { String(format: "%02x", $0) }.joined()
        let exact = "identifier \"\(identifier)\" and cdhash H\"\(hex)\""
        if identifier == ModivIdentity.development || identifier.hasPrefix(ModivIdentity.development + ".") { return exact }
        guard let team = info[kSecCodeInfoTeamIdentifier as String] as? String,
              team.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil,
              try signingTeam(Bundle.main.bundleURL) == team else { throw Failure.invalidPeer }
        return exact + " and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
    }

    // The sandboxed runtime cannot inspect the enclosing app on disk. Its application-private
    // listener checks the host identifier, plus the helper's own Developer ID team in distribution.
    public static func runtimeHostRequirement(identifier: String) throws -> String {
        let host = "identifier \"\(identifier)\""
        if identifier == ModivIdentity.development { return host }
        let team = try signingTeam(Bundle.main.bundleURL)
        guard identifier == ModivIdentity.distribution,
              team.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil else { throw Failure.invalidPeer }
        return host + " and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
    }

    private static func signingTeam(_ url: URL) throws -> String {
        var code: SecStaticCode?
        var details: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(rawValue: 0), &code) == errSecSuccess,
              let code, SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &details) == errSecSuccess,
              let team = (details as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String else { throw Failure.invalidPeer }
        return team
    }
}

public final class ServiceChannel: @unchecked Sendable {
    private let connection: NSXPCConnection
    public static let maximumSize = 32 * 1024 * 1024
    public static var packagedHost: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.executableURL?.lastPathComponent == "Modiv"
    }

    public init(_ domain: ServiceDomain, callback: ModivServiceProtocol? = nil) throws {
        guard Self.packagedHost, Bundle.main.bundleIdentifier == ModivIdentity.id else { throw PeerIdentity.Failure.invalidPeer }
        let name = ModivIdentity.id + "." + domain.rawValue
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/\(name).xpc")
        let requirement = try PeerIdentity.requirement(for: url, identifier: name)
        connection = NSXPCConnection(serviceName: name)
        connection.setCodeSigningRequirement(requirement)
        connection.remoteObjectInterface = NSXPCInterface(with: ModivServiceProtocol.self)
        if let callback {
            connection.exportedInterface = NSXPCInterface(with: ModivServiceProtocol.self)
            connection.exportedObject = callback
        }
        connection.interruptionHandler = { [weak connection] in connection?.invalidate() }
        connection.resume()
    }

    deinit { connection.invalidate() }
    public func close() { connection.invalidate() }

    private final class Reply: @unchecked Sendable {
        let signal = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var answer: Data?
        func finish(_ bytes: Data?) {
            lock.lock()
            answer = bytes
            lock.unlock()
            signal.signal()
        }
        func result() -> Data? { lock.lock(); defer { lock.unlock() }; return answer }
    }

    public func request(_ bytes: Data, timeout: Double = 5) throws -> Data {
        guard bytes.count <= Self.maximumSize else { throw PeerIdentity.Failure.malformed }
        let reply = Reply()
        guard let remote = connection.remoteObjectProxyWithErrorHandler({ _ in reply.finish(nil) }) as? ModivServiceProtocol else {
            throw PeerIdentity.Failure.disconnected
        }
        remote.send(bytes) { reply.finish($0) }
        guard reply.signal.wait(timeout: .now() + timeout) == .success else {
            connection.invalidate()
            throw PeerIdentity.Failure.timeout
        }
        guard let result = reply.result(), result.count <= Self.maximumSize else { throw PeerIdentity.Failure.disconnected }
        return result
    }
}

public enum BrokerXPC {
    private static let lock = NSLock()
    private static var sessions: [UUID: [ServiceDomain: ServiceChannel]] = [:]

    public static func supports(_ command: String) -> Bool { ServiceDomain.route(command) != nil }

    public static func revoke(session: UUID) {
        lock.lock()
        let old = sessions.removeValue(forKey: session)
        lock.unlock()
        old?.values.forEach { $0.close() }
    }

    private static func channel(_ domain: ServiceDomain, session: UUID) throws -> ServiceChannel {
        lock.lock()
        defer { lock.unlock() }
        if let existing = sessions[session]?[domain] { return existing }
        let new = try ServiceChannel(domain)
        sessions[session, default: [:]][domain] = new
        return new
    }

    public static func perform(moduleID: String, session: UUID, command: String, arguments: [String: String]) -> [String: Any] {
        guard let domain = ServiceDomain.route(command), domain.accepts(command, arguments) else {
            return ["ok": false, "error": "invalid_operation"]
        }
        do {
            let service = try channel(domain, session: session)
            let message = ServiceMessage(moduleID: moduleID, session: session, command: command, arguments: arguments)
            let result = try service.request(JSONEncoder().encode(message), timeout: domain == .cleaner ? 30 : 8)
            guard let value = try JSONSerialization.jsonObject(with: result) as? [String: Any] else { throw PeerIdentity.Failure.malformed }
            return value
        } catch {
            revoke(session: session)
            return ["ok": false, "error": "helper_unavailable"]
        }
    }
}
