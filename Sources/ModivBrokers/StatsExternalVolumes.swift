import Foundation
#if canImport(AppKit)
import AppKit
#endif

public enum ExternalVolumeKind: String, Codable, Equatable, Sendable {
    case removable, diskImage, external
}

public struct VolumeResourceSnapshot: Equatable, Sendable {
    public let path: String
    public let name: String
    public let isInternal: Bool?
    public let isRemovable: Bool?
    public let isEjectable: Bool?
    public let isRootFileSystem: Bool?
    public let isBrowsable: Bool?
    public let isLocal: Bool?
    public let availableBytes: Int64?
    public let totalBytes: Int64?

    public init(
        path: String, name: String,
        isInternal: Bool? = nil, isRemovable: Bool? = nil, isEjectable: Bool? = nil,
        isRootFileSystem: Bool? = nil, isBrowsable: Bool? = nil, isLocal: Bool? = nil,
        availableBytes: Int64? = nil, totalBytes: Int64? = nil
    ) {
        self.path = path; self.name = name
        self.isInternal = isInternal; self.isRemovable = isRemovable; self.isEjectable = isEjectable
        self.isRootFileSystem = isRootFileSystem; self.isBrowsable = isBrowsable; self.isLocal = isLocal
        self.availableBytes = availableBytes; self.totalBytes = totalBytes
    }
}

public struct ExternalVolumeInfo: Identifiable, Equatable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let kind: ExternalVolumeKind
    public let availableBytes: Int64?
    public let totalBytes: Int64?

    public init(path: String, name: String, kind: ExternalVolumeKind, availableBytes: Int64? = nil, totalBytes: Int64? = nil) {
        self.path = path; self.name = name; self.kind = kind
        self.availableBytes = availableBytes; self.totalBytes = totalBytes
    }

    public var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    public var formattedAvailable: String? { availableBytes.map(ExternalVolumeFormatter.formatBytes) }
}

public enum ExternalVolumeEjectFailureReason: String, Codable, Equatable, Sendable {
    case inUse, permissionDenied, notFound, protectedVolume, failed
}

public struct ExternalVolumeEjectResult: Identifiable, Equatable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let succeeded: Bool
    public let failureReason: ExternalVolumeEjectFailureReason?
    public let detail: String?

    public init(path: String, name: String, succeeded: Bool, failureReason: ExternalVolumeEjectFailureReason? = nil, detail: String? = nil) {
        self.path = path; self.name = name; self.succeeded = succeeded
        self.failureReason = failureReason; self.detail = detail
    }

    public static func success(path: String, name: String) -> Self {
        Self(path: path, name: name, succeeded: true)
    }

    public static func failure(path: String, name: String, reason: ExternalVolumeEjectFailureReason, detail: String? = nil) -> Self {
        Self(path: path, name: name, succeeded: false, failureReason: reason, detail: detail)
    }
}

public struct ExternalVolumeBatchOutcome: Equatable, Sendable {
    public let results: [ExternalVolumeEjectResult]
    public init(results: [ExternalVolumeEjectResult]) { self.results = results }
    public var succeededPaths: Set<String> { Set(results.filter(\.succeeded).map(\.path)) }
    public var failures: [ExternalVolumeEjectResult] { results.filter { !$0.succeeded } }
    public var succeededCount: Int { results.reduce(0) { $0 + ($1.succeeded ? 1 : 0) } }
    public var failedCount: Int { failures.count }
}

public enum ExternalVolumeFormatter {
    public static func formatBytes(_ bytes: Int64) -> String {
        guard bytes >= 0 else { return "0 B" }
        let v = Double(bytes)
        if v >= 1_000_000_000_000 { return String(format: "%.2f TB", v / 1_000_000_000_000) }
        if v >= 1_000_000_000 { return String(format: "%.1f GB", v / 1_000_000_000) }
        if v >= 1_000_000 { return String(format: "%.1f MB", v / 1_000_000) }
        if v >= 1_000 { return String(format: "%.0f KB", v / 1_000) }
        return "\(bytes) B"
    }
}

public enum ExternalVolumeClassifier {
    public static func isProtectedVolume(_ snap: VolumeResourceSnapshot) -> Bool {
        let p = snap.path.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty || p == "/" || p == "/System/Volumes" || p.hasPrefix("/System/Volumes/") { return true }
        return snap.isRootFileSystem == true || snap.isInternal == true
    }

    public static func isEligibleExternalVolume(_ snap: VolumeResourceSnapshot) -> Bool {
        guard !isProtectedVolume(snap), snap.isLocal != false, snap.isBrowsable != false else { return false }
        return snap.isRemovable == true || snap.isEjectable == true || snap.isInternal == false
    }

    public static func classifyKind(_ snap: VolumeResourceSnapshot) -> ExternalVolumeKind {
        if snap.isRemovable == true { return .removable }
        if snap.isEjectable == true { return .diskImage }
        return .external
    }

    public static func filterAndSort(_ snapshots: [VolumeResourceSnapshot]) -> [ExternalVolumeInfo] {
        var seen = Set<String>()
        var out: [ExternalVolumeInfo] = []
        for snap in snapshots where isEligibleExternalVolume(snap) {
            let p = snap.path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard seen.insert(p).inserted else { continue }
            let trimmed = snap.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallback = URL(fileURLWithPath: p).lastPathComponent
            let name = trimmed.isEmpty ? (fallback.isEmpty ? p : fallback) : trimmed
            out.append(ExternalVolumeInfo(
                path: p, name: name, kind: classifyKind(snap),
                availableBytes: snap.availableBytes.flatMap { $0 >= 0 ? $0 : nil },
                totalBytes: snap.totalBytes.flatMap { $0 >= 0 ? $0 : nil }
            ))
        }
        return out.sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order != .orderedSame ? (order == .orderedAscending) : ($0.path < $1.path)
        }
    }

    public static func classifyEjectError(domain: String, code: Int, localizedDescription: String) -> (ExternalVolumeEjectFailureReason, String?) {
        let trimmed = localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = trimmed.isEmpty ? nil : trimmed
        let lower = trimmed.lowercased()
        if (domain == NSOSStatusErrorDomain && code == -47) || (domain == NSPOSIXErrorDomain && code == 16) || lower.contains("in use") || lower.contains("busy") {
            return (.inUse, detail)
        }
        if (domain == NSPOSIXErrorDomain && (code == 13 || code == 1)) || (domain == NSCocoaErrorDomain && (code == 257 || code == 513)) || lower.contains("permission") || lower.contains("not permitted") {
            return (.permissionDenied, detail)
        }
        if (domain == NSPOSIXErrorDomain && code == 2) || (domain == NSCocoaErrorDomain && (code == 4 || code == 260)) || lower.contains("no such file") || lower.contains("not mounted") {
            return (.notFound, detail)
        }
        return (.failed, detail)
    }

    public static func ejectBatch(volumes: [ExternalVolumeInfo], ejectOne: (ExternalVolumeInfo) -> ExternalVolumeEjectResult) -> ExternalVolumeBatchOutcome {
        ExternalVolumeBatchOutcome(results: volumes.map(ejectOne))
    }
}

/// Public FileManager + NSWorkspace (non-forced) external volume broker.
public final class ExternalVolumeBroker: @unchecked Sendable {
    public typealias SnapshotProvider = () -> [VolumeResourceSnapshot]
    public typealias EjectHandler = (ExternalVolumeInfo) -> ExternalVolumeEjectResult

    private let snapshotProvider: SnapshotProvider
    private let ejectHandler: EjectHandler
    private let queue = DispatchQueue(label: "com.modiv.stats.external-volumes", qos: .utility)

    public init(snapshotProvider: SnapshotProvider? = nil, ejectHandler: EjectHandler? = nil) {
        self.snapshotProvider = snapshotProvider ?? Self.defaultSnapshotProvider
        self.ejectHandler = ejectHandler ?? Self.defaultEjectHandler
    }

    public func listExternalVolumes() -> [ExternalVolumeInfo] {
        ExternalVolumeClassifier.filterAndSort(snapshotProvider())
    }

    public func listExternalVolumesAsync(completion: @escaping @Sendable ([ExternalVolumeInfo]) -> Void) {
        queue.async { [snapshotProvider] in completion(ExternalVolumeClassifier.filterAndSort(snapshotProvider())) }
    }

    public func eject(volume: ExternalVolumeInfo) -> ExternalVolumeEjectResult {
        let probe = VolumeResourceSnapshot(path: volume.path, name: volume.name, isRemovable: volume.kind == .removable, isEjectable: volume.kind != .external, isBrowsable: true, isLocal: true)
        if ExternalVolumeClassifier.isProtectedVolume(probe) {
            return .failure(path: volume.path, name: volume.name, reason: .protectedVolume)
        }
        return ejectHandler(volume)
    }

    public func ejectAsync(volume: ExternalVolumeInfo, completion: @escaping @Sendable (ExternalVolumeEjectResult) -> Void) {
        queue.async { [weak self] in guard let self else { return }; completion(self.eject(volume: volume)) }
    }

    public func ejectAllAsync(volumes: [ExternalVolumeInfo], completion: @escaping @Sendable (ExternalVolumeBatchOutcome) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            completion(ExternalVolumeClassifier.ejectBatch(volumes: volumes) { self.eject(volume: $0) })
        }
    }

    private static let resourceKeys: [URLResourceKey] = [
        .volumeNameKey, .volumeLocalizedNameKey, .volumeIsInternalKey, .volumeIsRemovableKey,
        .volumeIsEjectableKey, .volumeIsRootFileSystemKey, .volumeIsBrowsableKey, .volumeIsLocalKey,
        .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey
    ]

    private static func defaultSnapshotProvider() -> [VolumeResourceSnapshot] {
        guard let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: resourceKeys, options: [.skipHiddenVolumes]) else { return [] }
        let keySet = Set(resourceKeys)
        return urls.map { url in
            let v = try? url.resourceValues(forKeys: keySet)
            let avail = (v?.volumeAvailableCapacityForImportantUsage.flatMap { $0 >= 0 ? $0 : nil }) ?? v?.volumeAvailableCapacity.map(Int64.init)
            return VolumeResourceSnapshot(
                path: url.path,
                name: v?.volumeLocalizedName ?? v?.volumeName ?? url.lastPathComponent,
                isInternal: v?.volumeIsInternal, isRemovable: v?.volumeIsRemovable, isEjectable: v?.volumeIsEjectable,
                isRootFileSystem: v?.volumeIsRootFileSystem, isBrowsable: v?.volumeIsBrowsable, isLocal: v?.volumeIsLocal,
                availableBytes: avail, totalBytes: v?.volumeTotalCapacity.map(Int64.init)
            )
        }
    }

    private static func defaultEjectHandler(_ volume: ExternalVolumeInfo) -> ExternalVolumeEjectResult {
        #if canImport(AppKit)
        let url = volume.url
        if let v = try? url.resourceValues(forKeys: [.volumeIsInternalKey, .volumeIsRootFileSystemKey]),
           v.volumeIsInternal == true || v.volumeIsRootFileSystem == true {
            return .failure(path: volume.path, name: volume.name, reason: .protectedVolume)
        }
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            return .success(path: volume.path, name: volume.name)
        } catch {
            let nsErr = error as NSError
            let (reason, detail) = ExternalVolumeClassifier.classifyEjectError(domain: nsErr.domain, code: nsErr.code, localizedDescription: nsErr.localizedDescription)
            return .failure(path: volume.path, name: volume.name, reason: reason, detail: detail)
        }
        #else
        return .failure(path: volume.path, name: volume.name, reason: .failed, detail: "NSWorkspace unavailable on this platform")
        #endif
    }
}
