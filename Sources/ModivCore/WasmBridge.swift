import ModivBrokers
import Foundation
import CModivRuntime

public enum WasmBridgeError: Error, LocalizedError, Sendable {
    case runtimeInitFailed
    case nullResponse
    case runtimeError(String)
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .runtimeInitFailed: return "WASM 런타임 초기화 실패"
        case .nullResponse: return "WASM 런타임이 빈 응답을 반환했습니다"
        case .runtimeError(let msg): return "WASM 런타임 오류: \(msg)"
        case .decodingFailed(let msg): return "WASM 응답 디코딩 실패: \(msg)"
        }
    }
}

public struct WasmRenderResult: Codable, Sendable, Equatable {
    public let tree: UITree
    public let patch: [JSONPatchOp]
    public let fuelConsumed: UInt64
    public let memoryBytes: UInt64
    public let latencyMs: Double

    public init(tree: UITree, patch: [JSONPatchOp], fuelConsumed: UInt64, memoryBytes: UInt64, latencyMs: Double) {
        self.tree = tree
        self.patch = patch
        self.fuelConsumed = fuelConsumed
        self.memoryBytes = memoryBytes
        self.latencyMs = latencyMs
    }
}

public struct WasmPluginMetrics: Codable, Sendable, Equatable {
    public let pluginID: String
    public let memoryBytes: UInt64
    public let maxMemoryBytes: UInt64
    public let lastFuelConsumed: UInt64
    public let maxFuel: UInt64
    public let totalCalls: UInt64

    enum CodingKeys: String, CodingKey {
        case pluginID = "plugin_id"
        case memoryBytes = "memory_bytes"
        case maxMemoryBytes = "max_memory_bytes"
        case lastFuelConsumed = "last_fuel_consumed"
        case maxFuel = "max_fuel"
        case totalCalls = "total_calls"
    }

    public init(
        pluginID: String,
        memoryBytes: UInt64,
        maxMemoryBytes: UInt64,
        lastFuelConsumed: UInt64,
        maxFuel: UInt64,
        totalCalls: UInt64
    ) {
        self.pluginID = pluginID
        self.memoryBytes = memoryBytes
        self.maxMemoryBytes = maxMemoryBytes
        self.lastFuelConsumed = lastFuelConsumed
        self.maxFuel = maxFuel
        self.totalCalls = totalCalls
    }
}

private struct RuntimeLoadResponse: Decodable {
    let ok: Bool
    let plugin_id: String?
    let sha256: String?
    let error: String?
}

private struct RuntimeBasicResponse: Decodable {
    let ok: Bool
    let error: String?
}

private struct RuntimeRenderResponse: Decodable {
    let ok: Bool
    let tree: UITree?
    let patch: [JSONPatchOp]?
    let fuel_consumed: UInt64?
    let memory_bytes: UInt64?
    let error: String?
}

private struct RuntimeMetricsResponse: Decodable {
    let ok: Bool
    let metrics: WasmPluginMetrics?
    let error: String?
}

private struct RuntimePatchResponse: Decodable {
    let ok: Bool
    let patch: [JSONPatchOp]?
    let error: String?
}

/// Swift wrapper around `CModivRuntime` (Rust wasmtime zero-trust sandbox).
public final class WasmBridge: @unchecked Sendable {
    private let lock = NSLock()
    private var handle: OpaquePointer?
    private var remote: ServiceChannel?

    public init() throws {
        if ServiceChannel.packagedHost {
            remote = try ServiceChannel(.runtime)
            return
        }
        guard let h = modiv_runtime_create() else {
            throw WasmBridgeError.runtimeInitFailed
        }
        self.handle = h
    }

    deinit {
        lock.lock()
        if let h = handle {
            modiv_runtime_destroy(h)
            handle = nil
        }
        lock.unlock()
    }

    private func takeCString(_ ptr: UnsafeMutablePointer<CChar>?) throws -> String {
        guard let ptr else { throw WasmBridgeError.nullResponse }
        defer { modiv_runtime_free_string(ptr) }
        return String(cString: ptr)
    }

    public static func sha256Hex(of data: Data) throws -> String {
        let ptr: UnsafeMutablePointer<CChar>? = data.withUnsafeBytes { rawBuf in
            let base = rawBuf.bindMemory(to: UInt8.self).baseAddress
            return modiv_runtime_sha256_hex(base, data.count)
        }
        guard let ptr else { throw WasmBridgeError.nullResponse }
        defer { modiv_runtime_free_string(ptr) }
        return String(cString: ptr)
    }

    public static func jsonPatchDiff(oldJSON: String, newJSON: String) throws -> [JSONPatchOp] {
        guard let ptr = modiv_runtime_json_patch_diff(oldJSON, newJSON) else {
            throw WasmBridgeError.nullResponse
        }
        defer { modiv_runtime_free_string(ptr) }
        let jsonStr = String(cString: ptr)
        let resp = try JSONDecoder().decode(RuntimePatchResponse.self, from: Data(jsonStr.utf8))
        guard resp.ok, let patch = resp.patch else {
            throw WasmBridgeError.runtimeError(resp.error ?? "json_patch_diff failed")
        }
        return patch
    }

    @discardableResult
    public func loadPlugin(manifest: ModivManifest, wasmBytes: Data, expectedSHA256: String? = nil) throws -> String {
        if let remote {
            return try RuntimeCall.load(manifest, wasmBytes, expectedSHA256).invoke(on: remote)
        }
        let manifestJSON = try manifest.toRuntimeManifestJSON()
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { throw WasmBridgeError.runtimeInitFailed }
        let expected = expectedSHA256 ?? manifest.sha256Pin
        let rawPtr: UnsafeMutablePointer<CChar>? = wasmBytes.withUnsafeBytes { rawBuf in
            let base = rawBuf.bindMemory(to: UInt8.self).baseAddress
            return modiv_runtime_load_plugin(handle, manifestJSON, base, wasmBytes.count, expected.isEmpty ? nil : expected)
        }
        let jsonStr = try takeCString(rawPtr)
        let resp = try JSONDecoder().decode(RuntimeLoadResponse.self, from: Data(jsonStr.utf8))
        guard resp.ok, let sha = resp.sha256 else {
            throw WasmBridgeError.runtimeError(resp.error ?? "load_plugin failed")
        }
        return sha
    }

    public func unloadPlugin(pluginID: String) throws {
        if let remote {
            let _: Bool = try RuntimeCall.unload(pluginID).invoke(on: remote)
            return
        }
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { throw WasmBridgeError.runtimeInitFailed }
        let jsonStr = try takeCString(modiv_runtime_unload_plugin(handle, pluginID))
        let resp = try JSONDecoder().decode(RuntimeBasicResponse.self, from: Data(jsonStr.utf8))
        guard resp.ok else {
            throw WasmBridgeError.runtimeError(resp.error ?? "unload_plugin failed")
        }
    }

    public func render(pluginID: String, surface: SurfaceKind, contextJSON: String = "{}") throws -> WasmRenderResult {
        if let remote {
            return try RuntimeCall.render(pluginID, surface, contextJSON).invoke(on: remote)
        }
        let start = CFAbsoluteTimeGetCurrent()
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { throw WasmBridgeError.runtimeInitFailed }
        let jsonStr = try takeCString(modiv_runtime_render(handle, pluginID, surface.rawValue, contextJSON))
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return try decodeRenderResponse(jsonStr, latencyMs: elapsedMs)
    }

    public func dispatchAction(
        pluginID: String,
        actionID: String,
        payload: [String: JSONValue] = [:],
        surface: SurfaceKind = .commandBar
    ) throws -> WasmRenderResult {
        if let remote {
            return try RuntimeCall.dispatch(pluginID, actionID, payload, surface).invoke(on: remote)
        }
        struct ActionEnvelope: Encodable {
            let action_id: String
            let payload: [String: JSONValue]
            let surface: String
        }
        let data = try JSONEncoder().encode(ActionEnvelope(action_id: actionID, payload: payload, surface: surface.rawValue))
        let actionJSON = String(decoding: data, as: UTF8.self)
        let start = CFAbsoluteTimeGetCurrent()
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { throw WasmBridgeError.runtimeInitFailed }
        let jsonStr = try takeCString(modiv_runtime_dispatch_action(handle, pluginID, actionJSON))
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return try decodeRenderResponse(jsonStr, latencyMs: elapsedMs)
    }

    public func pushClipboardEvent(
        pluginID: String,
        text: String,
        plainText: String? = nil,
        sourceApp: String,
        pasteboardTypes: [String] = ["public.utf8-plain-text"],
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        surface: SurfaceKind = .commandBar
    ) throws -> WasmRenderResult {
        if let remote {
            return try RuntimeCall.clipboard(pluginID, text, plainText, sourceApp, pasteboardTypes, timestampMs, surface).invoke(on: remote)
        }
        struct ClipboardEventEnvelope: Encodable {
            let kind: String
            let text: String
            let plain_text: String
            let source_app: String
            let pasteboard_types: [String]
            let timestamp_ms: Int64
            let surface: String
        }
        let env = ClipboardEventEnvelope(
            kind: "clipboard_changed",
            text: text,
            plain_text: plainText ?? text,
            source_app: sourceApp,
            pasteboard_types: pasteboardTypes,
            timestamp_ms: timestampMs,
            surface: surface.rawValue
        )
        let data = try JSONEncoder().encode(env)
        let eventJSON = String(decoding: data, as: UTF8.self)
        let start = CFAbsoluteTimeGetCurrent()
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { throw WasmBridgeError.runtimeInitFailed }
        let jsonStr = try takeCString(modiv_runtime_push_event(handle, pluginID, eventJSON))
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return try decodeRenderResponse(jsonStr, latencyMs: elapsedMs)
    }

    public func metrics(for pluginID: String) throws -> WasmPluginMetrics? {
        if let remote {
            return try RuntimeCall.metrics(pluginID).invoke(on: remote)
        }
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { throw WasmBridgeError.runtimeInitFailed }
        let jsonStr = try takeCString(modiv_runtime_metrics(handle, pluginID))
        let resp = try JSONDecoder().decode(RuntimeMetricsResponse.self, from: Data(jsonStr.utf8))
        guard resp.ok else {
            throw WasmBridgeError.runtimeError(resp.error ?? "metrics failed")
        }
        return resp.metrics
    }

    private func decodeRenderResponse(_ jsonStr: String, latencyMs: Double) throws -> WasmRenderResult {
        let resp: RuntimeRenderResponse
        do {
            resp = try JSONDecoder().decode(RuntimeRenderResponse.self, from: Data(jsonStr.utf8))
        } catch {
            throw WasmBridgeError.decodingFailed("\(error.localizedDescription) :: \(jsonStr.prefix(240))")
        }
        guard resp.ok, let tree = resp.tree else {
            throw WasmBridgeError.runtimeError(resp.error ?? "render failed")
        }
        return WasmRenderResult(
            tree: tree,
            patch: resp.patch ?? [],
            fuelConsumed: resp.fuel_consumed ?? 0,
            memoryBytes: resp.memory_bytes ?? 0,
            latencyMs: latencyMs
        )
    }
}
