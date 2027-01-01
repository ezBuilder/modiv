import Foundation
import ModivBrokers

/// The runtime peer never gets a session identifier or a reference to the native hub.
/// The host binds its reverse channel to one module for the duration of a script invocation.
private struct BrokerCall: Codable {
    let command: String
    let arguments: [String: String]
}

private final class ScriptCallback: NSObject, ModivServiceProtocol {
    private let dispatch: (String, [String: String]) -> [String: Any]
    init(_ dispatch: @escaping (String, [String: String]) -> [String: Any]) { self.dispatch = dispatch }
    func send(_ bytes: Data, reply: @escaping (Data?) -> Void) {
        guard bytes.count <= 64 * 1024, let call = try? JSONDecoder().decode(BrokerCall.self, from: bytes) else {
            reply(nil)
            return
        }
        let result = dispatch(call.command, call.arguments)
        guard JSONSerialization.isValidJSONObject(result) else { reply(nil); return }
        reply(try? JSONSerialization.data(withJSONObject: result))
    }
}

enum RuntimeCall: Codable {
    case initial(String, ModivManifest?, ResolvedLanguage, Int)
    case scriptRender(String, ModivManifest?, String, SurfaceKind, ResolvedLanguage, Int)
    case action(String, ModivManifest, String, String, [String: JSONValue], SurfaceKind, ResolvedLanguage, Int)
    case event(String, ModivManifest, String, String, SurfaceKind, ResolvedLanguage, Int)
    case load(ModivManifest, Data, String?)
    case unload(String)
    case render(String, SurfaceKind, String)
    case dispatch(String, String, [String: JSONValue], SurfaceKind)
    case clipboard(String, String, String?, String, [String], Int64, SurfaceKind)
    case metrics(String)

    func invoke<T: Decodable>(on channel: ServiceChannel, timeout: Double = 8) throws -> T {
        try JSONDecoder().decode(T.self, from: channel.request(JSONEncoder().encode(self), timeout: timeout))
    }

    func script<T: Decodable>(deadline: Int, dispatch: @escaping (String, [String: String]) -> [String: Any]) throws -> T {
        let channel = try ServiceChannel(.runtime, callback: ScriptCallback(dispatch))
        defer { channel.close() }
        return try invoke(on: channel, timeout: Double(min(max(1, deadline), 10_000)) / 1000 + 3)
    }
}

public final class RuntimeEndpoint {
    private var runtime: WasmBridge?
    private func wasm() throws -> WasmBridge {
        if let runtime { return runtime }
        let created = try WasmBridge()
        runtime = created
        return created
    }

    public init() {}

    public func run(_ bytes: Data, peer: NSXPCConnection) throws -> Data {
        guard Bundle.main.bundleURL.pathExtension == "xpc" else { throw PeerIdentity.Failure.invalidPeer }
        let command = try JSONDecoder().decode(RuntimeCall.self, from: bytes)
        let encoder = JSONEncoder()
        let scripts = ScriptSandbox(brokerDispatch: { [weak peer] name, args in
            let denied: [String: Any] = ["ok": false, "error": "broker_denied"]
            guard let peer, let request = try? JSONEncoder().encode(BrokerCall(command: name, arguments: args)),
                  request.count <= 64 * 1024,
                  let proxy = peer.synchronousRemoteObjectProxyWithErrorHandler({ _ in }) as? ModivServiceProtocol else { return denied }
            var response: Data?
            proxy.send(request) { response = $0 }
            guard let response, response.count <= ServiceChannel.maximumSize else { return denied }
            return (try? JSONSerialization.jsonObject(with: response) as? [String: Any]) ?? denied
        })
        switch command {
        case let .initial(source, manifest, lang, ms):
            return try encoder.encode(scripts.initialState(script: source, manifest: manifest, lang: lang, deadlineMs: ms))
        case let .scriptRender(source, manifest, state, surface, lang, ms):
            let value = try scripts.render(script: source, manifest: manifest, stateJSON: state, surface: surface, lang: lang, deadlineMs: ms)
            return try encoder.encode(ScriptActionResult(stateJSON: state, tree: value.tree, effects: [], latencyMs: value.latencyMs, memoryBytes: value.memoryBytes))
        case let .action(source, manifest, state, action, payload, surface, lang, ms):
            return try encoder.encode(scripts.handleAction(script: source, manifest: manifest, stateJSON: state, actionID: action,
                                                        payload: payload, surface: surface, lang: lang, deadlineMs: ms))
        case let .event(source, manifest, state, event, surface, lang, ms):
            return try encoder.encode(scripts.onEvent(script: source, manifest: manifest, stateJSON: state, eventJSON: event,
                                                    surface: surface, lang: lang, deadlineMs: ms))
        case let .load(manifest, bytes, hash):
            return try encoder.encode(wasm().loadPlugin(manifest: manifest, wasmBytes: bytes, expectedSHA256: hash))
        case let .unload(id):
            try wasm().unloadPlugin(pluginID: id)
            return try encoder.encode(true)
        case let .render(id, surface, context):
            return try encoder.encode(wasm().render(pluginID: id, surface: surface, contextJSON: context))
        case let .dispatch(id, action, payload, surface):
            return try encoder.encode(wasm().dispatchAction(pluginID: id, actionID: action, payload: payload, surface: surface))
        case let .clipboard(id, text, plain, source, types, timestamp, surface):
            return try encoder.encode(wasm().pushClipboardEvent(pluginID: id, text: text, plainText: plain, sourceApp: source,
                                                             pasteboardTypes: types, timestampMs: timestamp, surface: surface))
        case let .metrics(id): return try encoder.encode(wasm().metrics(for: id))
        }
    }
}
