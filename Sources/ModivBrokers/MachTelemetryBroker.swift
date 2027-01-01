import Darwin
import Foundation
import IOKit

public enum CoreClusterKind: String, Sendable, Codable, Equatable {
    case performance
    case efficiency
    case unified
}

public struct CoreUsageEntry: Identifiable, Sendable, Codable, Equatable {
    public let id: Int
    public let cluster: CoreClusterKind
    public let totalPercent: Double
    public let userPercent: Double
    public let systemPercent: Double

    public init(
        id: Int,
        cluster: CoreClusterKind,
        totalPercent: Double,
        userPercent: Double,
        systemPercent: Double
    ) {
        self.id = id
        self.cluster = cluster
        self.totalPercent = totalPercent
        self.userPercent = userPercent
        self.systemPercent = systemPercent
    }

    public func toDictionary() -> [String: Any] {
        [
            "id": id,
            "cluster": cluster.rawValue,
            "total_percent": (totalPercent * 10).rounded() / 10,
            "user_percent": (userPercent * 10).rounded() / 10,
            "system_percent": (systemPercent * 10).rounded() / 10
        ]
    }
}

public struct ThermalSensorReading: Identifiable, Sendable, Codable, Equatable {
    public let id: String
    public let name: String
    public let category: String
    public let celsius: Double

    public init(id: String, name: String, category: String, celsius: Double) {
        self.id = id
        self.name = name
        self.category = category
        self.celsius = celsius
    }
}

public struct FanReading: Identifiable, Sendable, Codable, Equatable {
    public let id: Int
    public let currentRPM: Int
    public let minRPM: Int
    public let maxRPM: Int

    public init(id: Int, currentRPM: Int, minRPM: Int, maxRPM: Int) {
        self.id = id
        self.currentRPM = currentRPM
        self.minRPM = minRPM
        self.maxRPM = maxRPM
    }
}

public struct PowerThermalTelemetry: Sendable, Codable, Equatable {
    public let cpuPowerW: Double
    public let gpuPowerW: Double
    public let anePowerW: Double
    public let packagePowerW: Double
    public let cpuTempC: Double?
    public let gpuTempC: Double?
    public let ssdTempC: Double?
    public let sensors: [ThermalSensorReading]
    public let fans: [FanReading]
    public let isIOReportLive: Bool
    public let telemetrySource: String

    public init(
        cpuPowerW: Double = 0,
        gpuPowerW: Double = 0,
        anePowerW: Double = 0,
        packagePowerW: Double = 0,
        cpuTempC: Double? = nil,
        gpuTempC: Double? = nil,
        ssdTempC: Double? = nil,
        sensors: [ThermalSensorReading] = [],
        fans: [FanReading] = [],
        isIOReportLive: Bool = false,
        telemetrySource: String = "thermal_fallback"
    ) {
        self.cpuPowerW = cpuPowerW
        self.gpuPowerW = gpuPowerW
        self.anePowerW = anePowerW
        self.packagePowerW = packagePowerW
        self.cpuTempC = cpuTempC
        self.gpuTempC = gpuTempC
        self.ssdTempC = ssdTempC
        self.sensors = sensors
        self.fans = fans
        self.isIOReportLive = isIOReportLive
        self.telemetrySource = telemetrySource
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "cpu_power_w": (cpuPowerW * 100).rounded() / 100,
            "gpu_power_w": (gpuPowerW * 100).rounded() / 100,
            "ane_power_w": (anePowerW * 100).rounded() / 100,
            "package_power_w": (packagePowerW * 100).rounded() / 100,
            "is_ioreport_live": isIOReportLive,
            "telemetry_source": telemetrySource,
            "fan_count": fans.count,
            "sensor_count": sensors.count
        ]
        if let cpuTempC { dict["cpu_temp_c"] = (cpuTempC * 10).rounded() / 10 }
        if let gpuTempC { dict["gpu_temp_c"] = (gpuTempC * 10).rounded() / 10 }
        if let ssdTempC { dict["ssd_temp_c"] = (ssdTempC * 10).rounded() / 10 }
        return dict
    }
}

public struct NetworkInterfaceEntry: Identifiable, Sendable, Codable, Equatable {
    public let id: String
    public let name: String
    public let ipAddress: String
    public let uploadMBps: Double
    public let downloadMBps: Double
    public let isUp: Bool

    public init(
        name: String,
        ipAddress: String,
        uploadMBps: Double,
        downloadMBps: Double,
        isUp: Bool
    ) {
        self.id = name
        self.name = name
        self.ipAddress = ipAddress
        self.uploadMBps = uploadMBps
        self.downloadMBps = downloadMBps
        self.isUp = isUp
    }
}

public struct NetworkThroughputSnapshot: Sendable, Codable, Equatable {
    public let primaryInterface: String
    public let primaryIP: String
    public let uploadBytesPerSec: Double
    public let downloadBytesPerSec: Double
    public let totalUploadBytes: UInt64
    public let totalDownloadBytes: UInt64
    public let interfaces: [NetworkInterfaceEntry]

    public var uploadMBps: Double { uploadBytesPerSec / 1_048_576.0 }
    public var downloadMBps: Double { downloadBytesPerSec / 1_048_576.0 }

    public init(
        primaryInterface: String = "en0",
        primaryIP: String = "127.0.0.1",
        uploadBytesPerSec: Double = 0,
        downloadBytesPerSec: Double = 0,
        totalUploadBytes: UInt64 = 0,
        totalDownloadBytes: UInt64 = 0,
        interfaces: [NetworkInterfaceEntry] = []
    ) {
        self.primaryInterface = primaryInterface
        self.primaryIP = primaryIP
        self.uploadBytesPerSec = uploadBytesPerSec
        self.downloadBytesPerSec = downloadBytesPerSec
        self.totalUploadBytes = totalUploadBytes
        self.totalDownloadBytes = totalDownloadBytes
        self.interfaces = interfaces
    }

    public func toDictionary() -> [String: Any] {
        [
            "primary_interface": primaryInterface,
            "primary_ip": primaryIP,
            "upload_mb_s": (uploadMBps * 100).rounded() / 100,
            "download_mb_s": (downloadMBps * 100).rounded() / 100,
            "total_upload_bytes": totalUploadBytes,
            "total_download_bytes": totalDownloadBytes
        ]
    }
}

public struct DiskIOSnapshot: Sendable, Codable, Equatable {
    public let readBytesPerSec: Double
    public let writeBytesPerSec: Double
    public let totalReadBytes: UInt64
    public let totalWriteBytes: UInt64
    public let diskFreeGB: Double
    public let diskTotalGB: Double

    public var readMBps: Double { readBytesPerSec / 1_048_576.0 }
    public var writeMBps: Double { writeBytesPerSec / 1_048_576.0 }
    public var usedPercent: Double {
        guard diskTotalGB > 0 else { return 0 }
        return min(100, max(0, ((diskTotalGB - diskFreeGB) / diskTotalGB) * 100.0))
    }

    public init(
        readBytesPerSec: Double = 0,
        writeBytesPerSec: Double = 0,
        totalReadBytes: UInt64 = 0,
        totalWriteBytes: UInt64 = 0,
        diskFreeGB: Double = 0,
        diskTotalGB: Double = 0
    ) {
        self.readBytesPerSec = readBytesPerSec
        self.writeBytesPerSec = writeBytesPerSec
        self.totalReadBytes = totalReadBytes
        self.totalWriteBytes = totalWriteBytes
        self.diskFreeGB = diskFreeGB
        self.diskTotalGB = diskTotalGB
    }

    public func toDictionary() -> [String: Any] {
        [
            "read_mb_s": (readMBps * 100).rounded() / 100,
            "write_mb_s": (writeMBps * 100).rounded() / 100,
            "total_read_bytes": totalReadBytes,
            "total_write_bytes": totalWriteBytes,
            "disk_free_gb": (diskFreeGB * 10).rounded() / 10,
            "disk_total_gb": (diskTotalGB * 10).rounded() / 10
        ]
    }
}

public struct ProcessMemoryEntry: Identifiable, Sendable, Codable, Equatable {
    public var id: Int32 { pid }
    public let name: String
    public let pid: Int32
    public let memoryMB: Double
    public let cpuPercent: Double
    public let threads: Int
    public let energyImpact: Double
    public let ownedByCurrentUser: Bool
    public let isProtected: Bool

    public init(
        name: String,
        pid: Int32,
        memoryMB: Double,
        ownedByCurrentUser: Bool = false,
        isProtected: Bool = true,
        cpuPercent: Double = 0,
        threads: Int = 0,
        energyImpact: Double = 0
    ) {
        self.name = name
        self.pid = pid
        self.memoryMB = memoryMB
        self.cpuPercent = cpuPercent
        self.threads = threads
        self.energyImpact = energyImpact
        self.ownedByCurrentUser = ownedByCurrentUser
        self.isProtected = isProtected
    }

    public func toDictionary() -> [String: Any] {
        [
            "name": name,
            "pid": Int(pid),
            "memory_mb": (memoryMB * 10).rounded() / 10,
            "cpu_percent": (cpuPercent * 10).rounded() / 10,
            "threads": threads,
            "energy_impact": (energyImpact * 10).rounded() / 10,
            "owned_by_current_user": ownedByCurrentUser,
            "is_protected": isProtected
        ]
    }
}

public struct MachLightTelemetry: Sendable {
    public let cpuPercent: Double
    public let memoryUsedGB: Double
    public let memoryTotalGB: Double
    public let memoryPressurePercent: Double
    public let memActiveGB: Double
    public let memWiredGB: Double
    public let memCompressedGB: Double
    public let diskFreeGB: Double
    public let diskTotalGB: Double
    public let chipName: String
    public let cpuHistory: [Double]

    public func toTelemetrySample(at timestamp: Date = Date()) -> StatsTelemetrySample {
        StatsTelemetrySample(
            timestamp: timestamp,
            cpuPercent: cpuPercent,
            memoryPressurePercent: memoryPressurePercent,
            memoryUsedGB: memoryUsedGB,
            memoryTotalGB: memoryTotalGB,
            diskFreeGB: diskFreeGB,
            diskTotalGB: diskTotalGB
        )
    }
}

public struct MachTelemetrySnapshot: Sendable {
    public let cpuPercent: Double
    public let pClusterPercent: Double
    public let eClusterPercent: Double
    public let perCoreUsages: [CoreUsageEntry]
    public let memoryUsedGB: Double
    public let memoryTotalGB: Double
    public let memoryPressurePercent: Double
    public let memActiveGB: Double
    public let memWiredGB: Double
    public let memCompressedGB: Double
    public let memFreeGB: Double
    public let swapUsedGB: Double
    public let swapTotalGB: Double
    public let diskFreeGB: Double
    public let diskTotalGB: Double
    public let topProcesses: [ProcessMemoryEntry]
    public let hostFootprintBytes: UInt64
    public let chipName: String
    public let hardwareModel: String
    public let pCores: Int
    public let eCores: Int
    public let logicalCores: Int
    public let osVersion: String
    public let uptimeSeconds: Int
    public let thermalState: String
    public let cpuHistory: [Double]
    public let pCoreHistory: [Double]
    public let eCoreHistory: [Double]
    public let memHistory: [Double]
    public let netDownHistory: [Double]
    public let netUpHistory: [Double]
    public let diskReadHistory: [Double]
    public let diskWriteHistory: [Double]
    public let powerHistory: [Double]
    public let primaryIP: String
    public let powerThermal: PowerThermalTelemetry
    public let network: NetworkThroughputSnapshot
    public let diskIO: DiskIOSnapshot
    public let bluetoothBatteries: [BluetoothPeripheralBattery]

    public func toDictionary() -> [String: Any] {
        [
            "cpu_percent": (cpuPercent * 10).rounded() / 10,
            "p_cluster_percent": (pClusterPercent * 10).rounded() / 10,
            "e_cluster_percent": (eClusterPercent * 10).rounded() / 10,
            "per_core_usages": perCoreUsages.map { $0.toDictionary() },
            "memory_used_gb": (memoryUsedGB * 100).rounded() / 100,
            "memory_total_gb": (memoryTotalGB * 100).rounded() / 100,
            "memory_pressure_percent": (memoryPressurePercent * 10).rounded() / 10,
            "mem_active_gb": (memActiveGB * 100).rounded() / 100,
            "mem_wired_gb": (memWiredGB * 100).rounded() / 100,
            "mem_compressed_gb": (memCompressedGB * 100).rounded() / 100,
            "mem_free_gb": (memFreeGB * 100).rounded() / 100,
            "swap_used_gb": (swapUsedGB * 100).rounded() / 100,
            "swap_total_gb": (swapTotalGB * 100).rounded() / 100,
            "disk_free_gb": (diskFreeGB * 10).rounded() / 10,
            "disk_total_gb": (diskTotalGB * 10).rounded() / 10,
            "top_processes": topProcesses.map { $0.toDictionary() },
            "host_footprint_bytes": hostFootprintBytes,
            "host_footprint_mb": ((Double(hostFootprintBytes) / 1_048_576.0) * 100).rounded() / 100,
            "chip_name": chipName,
            "hardware_model": hardwareModel,
            "p_cores": pCores,
            "e_cores": eCores,
            "logical_cores": logicalCores,
            "os_version": osVersion,
            "uptime_seconds": uptimeSeconds,
            "uptime_text": Self.formatUptime(uptimeSeconds),
            "thermal_state": thermalState,
            "cpu_history": cpuHistory.map { ($0 * 10).rounded() / 10 },
            "p_core_history": pCoreHistory.map { ($0 * 10).rounded() / 10 },
            "e_core_history": eCoreHistory.map { ($0 * 10).rounded() / 10 },
            "mem_history": memHistory.map { ($0 * 10).rounded() / 10 },
            "net_down_history": netDownHistory.map { ($0 * 100).rounded() / 100 },
            "net_up_history": netUpHistory.map { ($0 * 100).rounded() / 100 },
            "disk_read_history": diskReadHistory.map { ($0 * 100).rounded() / 100 },
            "disk_write_history": diskWriteHistory.map { ($0 * 100).rounded() / 100 },
            "power_history": powerHistory.map { ($0 * 100).rounded() / 100 },
            "primary_ip": primaryIP,
            "power_thermal": powerThermal.toDictionary(),
            "network": network.toDictionary(),
            "disk_io": diskIO.toDictionary(),
            "bluetooth_batteries": bluetoothBatteries.map { $0.toDictionary() }
        ]
    }

    public static func formatUptime(_ sec: Int) -> String {
        let d = sec / 86_400
        let h = (sec % 86_400) / 3_600
        let m = (sec % 3_600) / 60
        if d > 0 { return "\(d)d \(h)h \(m)m" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    public func toTelemetrySample(at timestamp: Date = Date()) -> StatsTelemetrySample {
        StatsTelemetrySample(
            timestamp: timestamp,
            cpuPercent: cpuPercent,
            memoryPressurePercent: memoryPressurePercent,
            memoryUsedGB: memoryUsedGB,
            memoryTotalGB: memoryTotalGB,
            diskFreeGB: diskFreeGB,
            diskTotalGB: diskTotalGB,
            networkDownloadMBps: network.downloadMBps,
            networkUploadMBps: network.uploadMBps,
            diskReadMBps: diskIO.readMBps,
            diskWriteMBps: diskIO.writeMBps,
            packagePowerW: powerThermal.isIOReportLive ? powerThermal.packagePowerW : nil,
            cpuTempC: powerThermal.cpuTempC
        )
    }
}

/// 60샘플 고정 크기 링버퍼 기반 시스템 텔레메트리 브로커.
/// Apple Silicon P/E 코어 분리, PrivateAPIGuards 경유 IOReport 전력·SMC 온도/팬,
/// getifaddrs 네트워크 대역폭, IOBlockStorageDriver SSD I/O, UID 소유권 안전 프로세스 종료를 제공한다.
public final class MachTelemetryBroker: @unchecked Sendable {
    public static let shared = MachTelemetryBroker()
    public static let ringCapacity: Int = 60

    private struct CoreTickSample {
        var user: UInt64
        var system: UInt64
        var idle: UInt64
        var nice: UInt64
    }

    private let lock = NSLock()
    private let privateGuards: PrivateAPIGuards

    // CPU ticks
    private var prevUserTicks: UInt64 = 0
    private var prevSystemTicks: UInt64 = 0
    private var prevIdleTicks: UInt64 = 0
    private var prevNiceTicks: UInt64 = 0
    private var hasPrevCPU = false
    private var prevCPUSampleTime: CFAbsoluteTime = 0
    private var lastTotalCPUPercent: Double = 0
    private var prevCoreTicks: [CoreTickSample] = []

    // 60-sample ring buffers
    private var cpuRing: [Double] = []
    private var pCoreRing: [Double] = []
    private var eCoreRing: [Double] = []
    private var memRing: [Double] = []
    private var netDownRing: [Double] = []
    private var netUpRing: [Double] = []
    private var diskReadRing: [Double] = []
    private var diskWriteRing: [Double] = []
    private var powerRing: [Double] = []

    // Multi-tier bounded history (live / 1h / 24h) & sampling counters
    public let historyStore = StatsHistoryStore()
    private var _fullSnapshotCount: Int = 0
    private var _lightSnapshotCount: Int = 0

    // Network delta tracking
    private var prevNetTimestamp: CFAbsoluteTime = 0
    private var prevNetBytes: [String: (inBytes: UInt64, outBytes: UInt64)] = [:]

    // Disk IO delta tracking
    private var prevDiskTimestamp: CFAbsoluteTime = 0
    private var prevDiskReadBytes: UInt64 = 0
    private var prevDiskWriteBytes: UInt64 = 0

    // Process CPU delta tracking
    private var prevProcCPU: [pid_t: (ns: UInt64, ts: CFAbsoluteTime)] = [:]

    // IOReport dynamic state (guarded through PrivateAPIGuards)
    private var ioReportInitialized = false
    private var ioReportSub: UnsafeMutableRawPointer?
    private var ioReportChannels: CFMutableDictionary?
    private var prevIOReportSample: CFDictionary?
    private var prevIOReportTime: CFAbsoluteTime = 0
    private var cachedIOReportPower: (cpu: Double, gpu: Double, ane: Double, pkg: Double, live: Bool) = (0, 0, 0, 0, false)

    // Cached static hardware info + 10s disk cache for lightSnapshot()
    private var cachedDiskTimestamp: CFAbsoluteTime = 0
    private var cachedDiskResult: (freeGB: Double, totalGB: Double) = (0, 0)
    private lazy var cachedChipName: String = sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
    private lazy var cachedModelName: String = sysctlString("hw.model") ?? "Mac"
    private lazy var cachedPCores: Int = sysctlInt("hw.perflevel0.physicalcpu") ?? 0
    private lazy var cachedECores: Int = sysctlInt("hw.perflevel1.physicalcpu") ?? 0
    private lazy var cachedOSVersion: String = ProcessInfo.processInfo.operatingSystemVersionString

    private static let protectedProcessNames: Set<String> = [
        "kernel_task", "launchd", "WindowServer", "loginwindow", "Finder", "Dock",
        "SystemUIServer", "ControlCenter", "Modiv", "coreaudiod", "bluetoothd", "mds", "mds_stores"
    ]

    public init(privateGuards: PrivateAPIGuards = .shared) {
        self.privateGuards = privateGuards
    }

    deinit {
        lock.lock()
        if let sub = ioReportSub {
            let cf = Unmanaged<AnyObject>.fromOpaque(sub)
            cf.release()
            ioReportSub = nil
        }
        ioReportChannels = nil
        prevIOReportSample = nil
        lock.unlock()
    }

    /// 60샘플 링버퍼 히스토리를 초기화한다(teardown 메모리 회수용).
    public func resetHistories() {
        lock.lock()
        cpuRing.removeAll(keepingCapacity: false)
        pCoreRing.removeAll(keepingCapacity: false)
        eCoreRing.removeAll(keepingCapacity: false)
        memRing.removeAll(keepingCapacity: false)
        netDownRing.removeAll(keepingCapacity: false)
        netUpRing.removeAll(keepingCapacity: false)
        diskReadRing.removeAll(keepingCapacity: false)
        diskWriteRing.removeAll(keepingCapacity: false)
        powerRing.removeAll(keepingCapacity: false)
        prevProcCPU.removeAll(keepingCapacity: false)
        lock.unlock()
        historyStore.reset()
    }

    public var fullSnapshotCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _fullSnapshotCount
    }

    public var lightSnapshotCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _lightSnapshotCount
    }

    public func resetSampleCounts() {
        lock.lock()
        _fullSnapshotCount = 0
        _lightSnapshotCount = 0
        lock.unlock()
    }

    public func historySeries(for metric: StatsHistoryMetric, range: StatsHistoryRange) -> [Double] {
        historyStore.series(for: metric, range: range)
    }

    public func historyOptionalSeries(for metric: StatsHistoryMetric, range: StatsHistoryRange) -> [Double?] {
        historyStore.optionalSeries(for: metric, range: range)
    }

    public func historyBucketCount(for range: StatsHistoryRange) -> Int {
        historyStore.bucketCount(for: range)
    }

    public func historyStoredPointCount() -> Int {
        historyStore.totalStoredPoints
    }

    /// 인메모리 링버퍼·상태 캐시 추정 바이트.
    public func estimatedCacheBytes() -> UInt64 {
        lock.lock()
        let ringDoubles = cpuRing.count + pCoreRing.count + eCoreRing.count + memRing.count
            + netDownRing.count + netUpRing.count + diskReadRing.count + diskWriteRing.count + powerRing.count
        let baseBytes = UInt64(ringDoubles * MemoryLayout<Double>.stride + prevProcCPU.count * 24 + 4096)
        lock.unlock()
        return baseBytes &+ historyStore.estimatedBytes()
    }

    /// 현재 프로세스의 task_vm_info.phys_footprint(바이트) 조회
    public func hostFootprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return UInt64(info.phys_footprint)
    }

    /// 메뉴바·홈 카드용 초경량 스냅샷 (proc_listpids·IOReport 생략, 디스크 10초 캐시, ~0.1ms)
    public func lightSnapshot(at timestamp: Date = Date()) -> MachLightTelemetry {
        lock.lock()
        _lightSnapshotCount += 1
        lock.unlock()
        let cpu = sampleCPUBreakdown(includePerCore: false).totalPercent
        let mem = sampleMemoryBreakdown()
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        let needDisk = cachedDiskTimestamp == 0 || (now - cachedDiskTimestamp) >= 10.0
        var freeDisk = cachedDiskResult.freeGB
        var totalDisk = cachedDiskResult.totalGB
        lock.unlock()
        if needDisk {
            let fresh = sampleDisk()
            freeDisk = fresh.freeGB
            totalDisk = fresh.totalGB
            lock.lock()
            cachedDiskResult = fresh
            cachedDiskTimestamp = now
            lock.unlock()
        }
        lock.lock()
        if cpuRing.isEmpty {
            for i in 0..<18 {
                let jitter = Double((i % 3) - 1) * 0.9
                cpuRing.append(min(100, max(1, cpu + jitter)))
            }
        } else {
            cpuRing.append(cpu)
            if cpuRing.count > Self.ringCapacity {
                cpuRing.removeFirst(cpuRing.count - Self.ringCapacity)
            }
        }
        let hist = Array(cpuRing.suffix(24))
        lock.unlock()
        let light = MachLightTelemetry(
            cpuPercent: cpu,
            memoryUsedGB: mem.usedGB,
            memoryTotalGB: mem.totalGB,
            memoryPressurePercent: mem.pressure,
            memActiveGB: mem.activeGB,
            memWiredGB: mem.wiredGB,
            memCompressedGB: mem.compressedGB,
            diskFreeGB: freeDisk,
            diskTotalGB: totalDisk,
            chipName: cachedChipName,
            cpuHistory: hist
        )
        historyStore.record(light.toTelemetrySample(at: timestamp))
        return light
    }

    /// 온디맨드 시스템 텔레메트리 스냅샷 (P/E 코어, IOReport 전력/온도/팬, 네트워크 MB/s, SSD R/W, 60샘플 링버퍼)
    public func snapshot(at timestamp: Date = Date()) -> MachTelemetrySnapshot {
        lock.lock()
        _fullSnapshotCount += 1
        lock.unlock()
        let cpuBreakdown = sampleCPUBreakdown(includePerCore: true)
        let mem = sampleMemoryBreakdown()
        let swap = sampleSwap()
        let (freeDisk, totalDisk) = sampleDisk()
        let top = sampleTopMemoryProcesses(limit: 12)
        let footprint = hostFootprintBytes()
        let netSnap = sampleNetworkThroughput()
        let diskSnap = sampleDiskIO(freeGB: freeDisk, totalGB: totalDisk)
        let powerTherm = samplePowerAndThermals(cpuPercent: cpuBreakdown.totalPercent)
        let btBatteries = sampleBluetoothBatteries()

        let logical = ProcessInfo.processInfo.processorCount
        let uptime = sampleUptimeSeconds()
        let thermal = thermalLabel(ProcessInfo.processInfo.thermalState)

        lock.lock()
        if cpuRing.isEmpty {
            // 첫 진입 시에도 스파크라인이 즉시 그려지도록 12샘플 기준 시드(기존 NativeBrokersTests 호환)
            for i in 0..<12 {
                let jitter = Double((i % 3) - 1) * 0.8
                cpuRing.append(min(100, max(0.5, cpuBreakdown.totalPercent + jitter)))
                pCoreRing.append(min(100, max(0.5, cpuBreakdown.pClusterPercent + jitter)))
                eCoreRing.append(min(100, max(0.5, cpuBreakdown.eClusterPercent + jitter * 0.5)))
                memRing.append(min(100, max(1.0, mem.pressure + jitter * 0.3)))
                netDownRing.append(max(0, netSnap.downloadMBps))
                netUpRing.append(max(0, netSnap.uploadMBps))
                diskReadRing.append(max(0, diskSnap.readMBps))
                diskWriteRing.append(max(0, diskSnap.writeMBps))
                powerRing.append(max(0, powerTherm.packagePowerW))
            }
        } else {
            appendRing(&cpuRing, cpuBreakdown.totalPercent)
            appendRing(&pCoreRing, cpuBreakdown.pClusterPercent)
            appendRing(&eCoreRing, cpuBreakdown.eClusterPercent)
            appendRing(&memRing, mem.pressure)
            appendRing(&netDownRing, netSnap.downloadMBps)
            appendRing(&netUpRing, netSnap.uploadMBps)
            appendRing(&diskReadRing, diskSnap.readMBps)
            appendRing(&diskWriteRing, diskSnap.writeMBps)
            appendRing(&powerRing, powerTherm.packagePowerW)
        }
        let cpuHist = cpuRing
        let pHist = pCoreRing
        let eHist = eCoreRing
        let memHist = memRing
        let netDownHist = netDownRing
        let netUpHist = netUpRing
        let diskReadHist = diskReadRing
        let diskWriteHist = diskWriteRing
        let powerHist = powerRing
        lock.unlock()

        let result = MachTelemetrySnapshot(
            cpuPercent: cpuBreakdown.totalPercent,
            pClusterPercent: cpuBreakdown.pClusterPercent,
            eClusterPercent: cpuBreakdown.eClusterPercent,
            perCoreUsages: cpuBreakdown.cores,
            memoryUsedGB: mem.usedGB,
            memoryTotalGB: mem.totalGB,
            memoryPressurePercent: mem.pressure,
            memActiveGB: mem.activeGB,
            memWiredGB: mem.wiredGB,
            memCompressedGB: mem.compressedGB,
            memFreeGB: mem.freeGB,
            swapUsedGB: swap.usedGB,
            swapTotalGB: swap.totalGB,
            diskFreeGB: freeDisk,
            diskTotalGB: totalDisk,
            topProcesses: top,
            hostFootprintBytes: footprint,
            chipName: cachedChipName,
            hardwareModel: cachedModelName,
            pCores: cachedPCores,
            eCores: cachedECores,
            logicalCores: logical,
            osVersion: cachedOSVersion,
            uptimeSeconds: uptime,
            thermalState: thermal,
            cpuHistory: cpuHist,
            pCoreHistory: pHist,
            eCoreHistory: eHist,
            memHistory: memHist,
            netDownHistory: netDownHist,
            netUpHistory: netUpHist,
            diskReadHistory: diskReadHist,
            diskWriteHistory: diskWriteHist,
            powerHistory: powerHist,
            primaryIP: netSnap.primaryIP,
            powerThermal: powerTherm,
            network: netSnap,
            diskIO: diskSnap,
            bluetoothBatteries: btBatteries
        )
        historyStore.record(result.toTelemetrySample(at: timestamp))
        return result
    }

    private func appendRing(_ ring: inout [Double], _ value: Double) {
        ring.append(value.isFinite ? max(0, value) : 0)
        if ring.count > Self.ringCapacity {
            ring.removeFirst(ring.count - Self.ringCapacity)
        }
    }

    /// 현재 UID 소유의 비시스템 단일 PID만 안전하게 SIGTERM (소유권·보호 목록 가드)
    public func killOwnProcess(pid: Int32, force: Bool = false) -> [String: Any] {
        guard pid > 1 else {
            return ["ok": false, "error": "system_pid_blocked", "pid": Int(pid)]
        }
        guard pid != getpid() else {
            return ["ok": false, "error": "self_pid_blocked", "pid": Int(pid)]
        }
        var bsdInfo = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, size) == size,
              bsdInfo.pbi_uid == getuid() else {
            return ["ok": false, "error": "not_owned_by_current_user", "pid": Int(pid)]
        }
        var nameBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let nameLen = proc_name(pid, &nameBuf, UInt32(nameBuf.count))
        let procName = nameLen > 0 ? String(cString: nameBuf) : ""
        if Self.protectedProcessNames.contains(procName) {
            return ["ok": false, "error": "protected_system_process", "name": procName, "pid": Int(pid)]
        }
        let sig: Int32 = force ? SIGKILL : SIGTERM
        let res = Darwin.kill(pid, sig)
        return [
            "ok": res == 0,
            "pid": Int(pid),
            "name": procName,
            "signal": force ? "SIGKILL" : "SIGTERM",
            "errno": res == 0 ? 0 : Int(errno)
        ]
    }

    public func execute(command: String, arguments: [String: String]) -> [String: Any] {
        switch command {
        case "telemetry.snapshot":
            return snapshot().toDictionary()
        case "telemetry.footprint":
            let bytes = hostFootprintBytes()
            return [
                "bytes": bytes,
                "mb": ((Double(bytes) / 1_048_576.0) * 100).rounded() / 100
            ]
        case "telemetry.kill_own":
            guard let pidStr = arguments["pid"], let pid = Int32(pidStr) else {
                return ["ok": false, "error": "missing_pid"]
            }
            let force = arguments["force"] == "true"
            return killOwnProcess(pid: pid, force: force)
        default:
            return ["error": "unknown_telemetry_command", "command": command]
        }
    }

    // MARK: - Per-Core P/E CPU Sampling

    private func sampleCPUBreakdown(includePerCore: Bool) -> (
        totalPercent: Double,
        pClusterPercent: Double,
        eClusterPercent: Double,
        cores: [CoreUsageEntry]
    ) {
        var numCPUs: natural_t = 0
        var cpuInfoPtr: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let kr = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfoPtr,
            &numCPUInfo
        )
        guard kr == KERN_SUCCESS, let cpuInfo = cpuInfoPtr else {
            return (0, 0, 0, [])
        }
        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: cpuInfo), size)
        }

        let coreCount = Int(numCPUs)
        let stride = Int(CPU_STATE_MAX)
        var currentCores: [CoreTickSample] = []
        currentCores.reserveCapacity(coreCount)

        var totalUser: UInt64 = 0
        var totalSystem: UInt64 = 0
        var totalIdle: UInt64 = 0
        var totalNice: UInt64 = 0

        for i in 0..<coreCount {
            let base = i * stride
            // Mach natural_t는 unsigned 32-bit이므로 Int32 부호 확장 방지를 위해 UInt32(bitPattern:) 경유
            let u = UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_USER)]))
            let s = UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_SYSTEM)]))
            let idl = UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_IDLE)]))
            let n = UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_NICE)]))
            totalUser &+= u
            totalSystem &+= s
            totalIdle &+= idl
            totalNice &+= n
            if includePerCore {
                currentCores.append(CoreTickSample(user: u, system: s, idle: idl, nice: n))
            }
        }

        lock.lock()
        defer { lock.unlock() }

        let now = CFAbsoluteTimeGetCurrent()
        let totalPct: Double
        if !hasPrevCPU {
            prevUserTicks = totalUser
            prevSystemTicks = totalSystem
            prevIdleTicks = totalIdle
            prevNiceTicks = totalNice
            hasPrevCPU = true
            prevCPUSampleTime = now
            let active = Double(totalUser + totalSystem + totalNice)
            let all = active + Double(totalIdle)
            totalPct = all > 0 ? min(100.0, max(0.0, (active / all) * 100.0)) : 0.0
            lastTotalCPUPercent = totalPct
        } else if (now - prevCPUSampleTime) < 0.20 {
            totalPct = lastTotalCPUPercent
        } else {
            let dUser = totalUser &- prevUserTicks
            let dSystem = totalSystem &- prevSystemTicks
            let dIdle = totalIdle &- prevIdleTicks
            let dNice = totalNice &- prevNiceTicks
            let active = Double(dUser + dSystem + dNice)
            let total = active + Double(dIdle)
            if total > 0 {
                prevUserTicks = totalUser
                prevSystemTicks = totalSystem
                prevIdleTicks = totalIdle
                prevNiceTicks = totalNice
                prevCPUSampleTime = now
                totalPct = min(100.0, max(0.0, (active / total) * 100.0))
                lastTotalCPUPercent = totalPct
            } else {
                totalPct = lastTotalCPUPercent
            }
        }

        guard includePerCore else {
            return (totalPct, totalPct, totalPct, [])
        }

        let isHybridAppleSilicon = cachedPCores > 0 && cachedECores > 0 && (cachedPCores + cachedECores) == coreCount
        var entries: [CoreUsageEntry] = []
        entries.reserveCapacity(coreCount)

        var pSum = 0.0
        var pCount = 0
        var eSum = 0.0
        var eCount = 0

        for idx in 0..<coreCount {
            let cur = currentCores[idx]
            let dUser: UInt64
            let dSys: UInt64
            let dIdle: UInt64
            let dNice: UInt64
            if prevCoreTicks.count == coreCount {
                let prev = prevCoreTicks[idx]
                dUser = cur.user &- prev.user
                dSys = cur.system &- prev.system
                dIdle = cur.idle &- prev.idle
                dNice = cur.nice &- prev.nice
            } else {
                dUser = cur.user
                dSys = cur.system
                dIdle = cur.idle
                dNice = cur.nice
            }
            let total = Double(dUser + dSys + dNice + dIdle)
            let uPct = total > 0 ? min(100, max(0, (Double(dUser + dNice) / total) * 100.0)) : 0
            let sPct = total > 0 ? min(100, max(0, (Double(dSys) / total) * 100.0)) : 0
            let cPct = min(100, uPct + sPct)

            // XNU on Apple Silicon maps Efficiency cluster first (0..<eCores), Performance cluster next
            let cluster: CoreClusterKind
            if isHybridAppleSilicon {
                cluster = idx < cachedECores ? .efficiency : .performance
            } else {
                cluster = .unified
            }

            if cluster == .performance {
                pSum += cPct
                pCount += 1
            } else if cluster == .efficiency {
                eSum += cPct
                eCount += 1
            }

            entries.append(CoreUsageEntry(
                id: idx,
                cluster: cluster,
                totalPercent: cPct,
                userPercent: uPct,
                systemPercent: sPct
            ))
        }
        prevCoreTicks = currentCores

        let pAvg = pCount > 0 ? (pSum / Double(pCount)) : totalPct
        let eAvg = eCount > 0 ? (eSum / Double(eCount)) : totalPct
        return (totalPct, pAvg, eAvg, entries)
    }

    // MARK: - IOReport Power & SMC Temperature / Fan Telemetry

    private typealias IOReportCopyChannelsInGroupFn = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFDictionary>?
    private typealias IOReportCreateSubscriptionFn = @convention(c) (UnsafeMutableRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>?, UInt64, CFTypeRef?) -> UnsafeMutableRawPointer?
    private typealias IOReportCreateSamplesFn = @convention(c) (UnsafeMutableRawPointer, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias IOReportCreateSamplesDeltaFn = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias IOReportIterateFn = @convention(c) (CFDictionary, @escaping @convention(block) (CFDictionary) -> Int32) -> Int32
    private typealias IOReportChannelGetStringFn = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias IOReportSimpleGetIntFn = @convention(c) (CFDictionary, Int32) -> Int64

    private func samplePowerAndThermals(cpuPercent: Double) -> PowerThermalTelemetry {
        let power = sampleIOReportPowerLocked(cpuPercent: cpuPercent)
        let sensors = readSMCTemperatureSensors()
        let fans = readSMCFans()

        let cpuTemp = sensors.first(where: { $0.category == "CPU" })?.celsius
        let gpuTemp = sensors.first(where: { $0.category == "GPU" })?.celsius
        let ssdTemp = sensors.first(where: { $0.category == "SSD" })?.celsius

        let source: String
        if power.live {
            source = "ioreport"
        } else if !sensors.isEmpty || !fans.isEmpty {
            source = "smc_fallback"
        } else {
            source = "thermal_fallback"
        }

        return PowerThermalTelemetry(
            cpuPowerW: power.cpu,
            gpuPowerW: power.gpu,
            anePowerW: power.ane,
            packagePowerW: power.pkg,
            cpuTempC: cpuTemp,
            gpuTempC: gpuTemp,
            ssdTempC: ssdTemp,
            sensors: sensors,
            fans: fans,
            isIOReportLive: power.live,
            telemetrySource: source
        )
    }

    private func sampleIOReportPowerLocked(cpuPercent: Double) -> (cpu: Double, gpu: Double, ane: Double, pkg: Double, live: Bool) {
        lock.lock()
        defer { lock.unlock() }

        guard privateGuards.isIOReportAvailable,
              let copyChannelsPtr = privateGuards.resolveIOReportSymbol("IOReportCopyChannelsInGroup"),
              let createSubPtr = privateGuards.resolveIOReportSymbol("IOReportCreateSubscription"),
              let createSamplesPtr = privateGuards.resolveIOReportSymbol("IOReportCreateSamples"),
              let createDeltaPtr = privateGuards.resolveIOReportSymbol("IOReportCreateSamplesDelta"),
              let iteratePtr = privateGuards.resolveIOReportSymbol("IOReportIterate"),
              let getNamePtr = privateGuards.resolveIOReportSymbol("IOReportChannelGetChannelName"),
              let getUnitPtr = privateGuards.resolveIOReportSymbol("IOReportChannelGetUnitLabel"),
              let getSimpleIntPtr = privateGuards.resolveIOReportSymbol("IOReportSimpleGetIntegerValue") else {
            return (0, 0, 0, 0, false)
        }

        let copyChannels = unsafeBitCast(copyChannelsPtr, to: IOReportCopyChannelsInGroupFn.self)
        let createSub = unsafeBitCast(createSubPtr, to: IOReportCreateSubscriptionFn.self)
        let createSamples = unsafeBitCast(createSamplesPtr, to: IOReportCreateSamplesFn.self)
        let createDelta = unsafeBitCast(createDeltaPtr, to: IOReportCreateSamplesDeltaFn.self)
        let iterate = unsafeBitCast(iteratePtr, to: IOReportIterateFn.self)
        let getName = unsafeBitCast(getNamePtr, to: IOReportChannelGetStringFn.self)
        let getUnit = unsafeBitCast(getUnitPtr, to: IOReportChannelGetStringFn.self)
        let getSimpleInt = unsafeBitCast(getSimpleIntPtr, to: IOReportSimpleGetIntFn.self)

        if !ioReportInitialized {
            ioReportInitialized = true
            if let rawDict = copyChannels("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue(),
               let mutable = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, rawDict) {
                var subscribed: Unmanaged<CFMutableDictionary>?
                if let sub = createSub(nil, mutable, &subscribed, 0, nil),
                   let subChannels = subscribed?.takeRetainedValue() {
                    ioReportSub = sub
                    ioReportChannels = subChannels
                }
            }
        }

        guard let sub = ioReportSub, let channels = ioReportChannels else {
            return (0, 0, 0, 0, false)
        }

        let now = CFAbsoluteTimeGetCurrent()
        guard let currentSample = createSamples(sub, channels, nil)?.takeRetainedValue() else {
            return cachedIOReportPower
        }

        guard let prevSample = prevIOReportSample else {
            prevIOReportSample = currentSample
            prevIOReportTime = now
            return cachedIOReportPower
        }

        let dt = now - prevIOReportTime
        guard dt >= 0.15 else {
            return cachedIOReportPower
        }

        prevIOReportSample = currentSample
        prevIOReportTime = now

        guard let delta = createDelta(prevSample, currentSample, nil)?.takeRetainedValue() else {
            return cachedIOReportPower
        }

        var cpuW = 0.0
        var gpuW = 0.0
        var aneW = 0.0
        var otherW = 0.0
        var foundAny = false

        _ = iterate(delta) { entry in
            let name = (getName(entry)?.takeUnretainedValue() as String?) ?? ""
            let unit = ((getUnit(entry)?.takeUnretainedValue() as String?) ?? "").trimmingCharacters(in: .whitespaces)
            let raw = getSimpleInt(entry, 0)
            guard raw > 0 else { return 0 }

            let joules: Double
            switch unit {
            case "nJ": joules = Double(raw) / 1_000_000_000.0
            case "uJ": joules = Double(raw) / 1_000_000.0
            case "mJ": joules = Double(raw) / 1_000.0
            case "J":  joules = Double(raw)
            default: return 0
            }

            let watts = joules / dt
            guard watts.isFinite && watts >= 0 && watts < 400 else { return 0 }

            let upper = name.uppercased()
            if upper == "CPU ENERGY" {
                cpuW += watts
                foundAny = true
            } else if upper == "GPU ENERGY" {
                gpuW += watts
                foundAny = true
            } else if upper.hasPrefix("ANE") {
                aneW += watts
                foundAny = true
            } else if upper == "DRAM" || upper.contains("SOC") || upper.contains("DCS") {
                otherW += watts
            }
            return 0
        }

        if foundAny {
            let pkg = cpuW + gpuW + aneW + otherW
            cachedIOReportPower = (cpuW, gpuW, aneW, max(pkg, cpuW + gpuW + aneW), true)
        }
        return cachedIOReportPower
    }

    private func readSMCTemperatureSensors() -> [ThermalSensorReading] {
        let probes: [(key: String, name: String, category: String)] = [
            ("Tp09", "CPU Performance Die", "CPU"),
            ("Tp01", "CPU Efficiency Die", "CPU"),
            ("Tp0T", "CPU Package", "CPU"),
            ("TC0P", "CPU Proximity", "CPU"),
            ("Tg05", "GPU Die", "GPU"),
            ("TG0P", "GPU Proximity", "GPU"),
            ("TB0T", "Battery Thermal", "Battery"),
            ("TH0a", "NAND SSD", "SSD"),
            ("TH0b", "SSD Controller", "SSD"),
            ("Ts0P", "Palm Rest", "Enclosure")
        ]

        var readings: [ThermalSensorReading] = []
        var seenCategories: Set<String> = []
        for probe in probes {
            guard let data = privateGuards.readSMCKey(probe.key),
                  let temp = decodeSMCTemperature(data),
                  temp > 5.0 && temp < 120.0 else { continue }
            if probe.category == "CPU" && seenCategories.contains("CPU") && readings.count >= 4 {
                continue
            }
            seenCategories.insert(probe.category)
            readings.append(ThermalSensorReading(
                id: probe.key,
                name: probe.name,
                category: probe.category,
                celsius: (temp * 10).rounded() / 10
            ))
        }
        return readings
    }

    private func decodeSMCTemperature(_ data: Data) -> Double? {
        if data.count == 4 {
            // Apple Silicon SMC uses 32-bit IEEE 754 float (little endian)
            let bits = data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            let flt = Float(bitPattern: UInt32(littleEndian: bits))
            if flt.isFinite && flt > 5.0 && flt < 125.0 {
                return Double(flt)
            }
        }
        if data.count == 2 {
            // Intel SMC sp78 fixed-point signed 8.8
            let hi = Int8(bitPattern: data[0])
            let lo = Double(data[1]) / 256.0
            let val = Double(hi) + lo
            if val > 5.0 && val < 125.0 {
                return val
            }
        }
        return nil
    }

    private func readSMCFans() -> [FanReading] {
        guard let countData = privateGuards.readSMCKey("FNum"), let first = countData.first else {
            return []
        }
        let fanCount = min(4, Int(first))
        guard fanCount > 0 else { return [] }

        var fans: [FanReading] = []
        for idx in 0..<fanCount {
            let cur = privateGuards.readSMCKey("F\(idx)Ac").flatMap(decodeSMCFanRPM) ?? 0
            let minR = privateGuards.readSMCKey("F\(idx)Mn").flatMap(decodeSMCFanRPM) ?? 0
            let maxR = privateGuards.readSMCKey("F\(idx)Mx").flatMap(decodeSMCFanRPM) ?? 6000
            if maxR > 0 || cur > 0 {
                fans.append(FanReading(id: idx, currentRPM: cur, minRPM: minR, maxRPM: max(maxR, cur)))
            }
        }
        return fans
    }

    private func decodeSMCFanRPM(_ data: Data) -> Int? {
        if data.count == 4 {
            let bits = data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            let flt = Float(bitPattern: UInt32(littleEndian: bits))
            if flt.isFinite && flt >= 0 && flt < 15_000 {
                return Int(flt.rounded())
            }
        }
        if data.count == 2 {
            // fpe2 unsigned 14.2 fixed point
            let raw = (UInt16(data[0]) << 8) | UInt16(data[1])
            return Int(raw >> 2)
        }
        return nil
    }

    // MARK: - Network Throughput (getifaddrs if_data delta)

    private func sampleNetworkThroughput() -> NetworkThroughputSnapshot {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else {
            return NetworkThroughputSnapshot()
        }
        defer { freeifaddrs(ifaddrPtr) }

        var ipv4Map: [String: String] = [:]
        var byteCounters: [String: (inBytes: UInt64, outBytes: UInt64, isUp: Bool)] = [:]

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ptr = cursor {
            let iface = ptr.pointee
            let flags = Int32(iface.ifa_flags)
            let isUp = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            let isLoop = (flags & IFF_LOOPBACK) != 0
            let name = String(cString: iface.ifa_name)

            if isUp && !isLoop, let addr = iface.ifa_addr {
                let family = addr.pointee.sa_family
                if family == UInt8(AF_INET) {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: host)
                        if !ip.hasPrefix("169.254.") || ipv4Map[name] == nil {
                            ipv4Map[name] = ip
                        }
                    }
                } else if family == UInt8(AF_LINK), let rawData = iface.ifa_data {
                    let linkData = rawData.assumingMemoryBound(to: if_data.self).pointee
                    byteCounters[name] = (UInt64(linkData.ifi_ibytes), UInt64(linkData.ifi_obytes), true)
                }
            }
            cursor = iface.ifa_next
        }

        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        let dt = prevNetTimestamp > 0 ? max(0.05, now - prevNetTimestamp) : 0
        var totalInSec = 0.0
        var totalOutSec = 0.0
        var totalInCum: UInt64 = 0
        var totalOutCum: UInt64 = 0
        var entries: [NetworkInterfaceEntry] = []

        for (name, stats) in byteCounters {
            let isPhysical = name.hasPrefix("en") || name.hasPrefix("utun") || name.hasPrefix("bridge")
            guard isPhysical else { continue }
            totalInCum &+= stats.inBytes
            totalOutCum &+= stats.outBytes

            var downRate = 0.0
            var upRate = 0.0
            if dt > 0, let prev = prevNetBytes[name] {
                let dIn = stats.inBytes >= prev.inBytes ? (stats.inBytes - prev.inBytes) : 0
                let dOut = stats.outBytes >= prev.outBytes ? (stats.outBytes - prev.outBytes) : 0
                downRate = Double(dIn) / dt
                upRate = Double(dOut) / dt
                if name.hasPrefix("en") {
                    totalInSec += downRate
                    totalOutSec += upRate
                }
            }
            prevNetBytes[name] = (stats.inBytes, stats.outBytes)

            if let ip = ipv4Map[name] {
                entries.append(NetworkInterfaceEntry(
                    name: name,
                    ipAddress: ip,
                    uploadMBps: upRate / 1_048_576.0,
                    downloadMBps: downRate / 1_048_576.0,
                    isUp: stats.isUp
                ))
            }
        }
        prevNetTimestamp = now
        lock.unlock()

        entries.sort { a, b in
            if a.name.hasPrefix("en") != b.name.hasPrefix("en") {
                return a.name.hasPrefix("en")
            }
            return a.name < b.name
        }

        let primary = entries.first(where: { $0.name.hasPrefix("en") && !$0.ipAddress.hasPrefix("169.254.") })
            ?? entries.first
        return NetworkThroughputSnapshot(
            primaryInterface: primary?.name ?? "en0",
            primaryIP: primary?.ipAddress ?? "127.0.0.1",
            uploadBytesPerSec: totalOutSec,
            downloadBytesPerSec: totalInSec,
            totalUploadBytes: totalOutCum,
            totalDownloadBytes: totalInCum,
            interfaces: entries
        )
    }

    // MARK: - SSD Disk I/O (IOBlockStorageDriver Statistics)

    private func sampleDiskIO(freeGB: Double, totalGB: Double) -> DiskIOSnapshot {
        var totalRead: UInt64 = 0
        var totalWrite: UInt64 = 0

        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator)
        if kr == kIOReturnSuccess {
            defer { IOObjectRelease(iterator) }
            var service = IOIteratorNext(iterator)
            while service != 0 {
                var propsRef: Unmanaged<CFMutableDictionary>?
                if IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                   let props = propsRef?.takeRetainedValue() as? [String: Any],
                   let stats = props["Statistics"] as? [String: Any] {
                    if let r = (stats["Bytes (Read)"] as? NSNumber)?.uint64Value {
                        totalRead &+= r
                    }
                    if let w = (stats["Bytes (Write)"] as? NSNumber)?.uint64Value {
                        totalWrite &+= w
                    }
                }
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
        }

        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        var readRate = 0.0
        var writeRate = 0.0
        if prevDiskTimestamp > 0 {
            let dt = max(0.05, now - prevDiskTimestamp)
            let dR = totalRead >= prevDiskReadBytes ? (totalRead - prevDiskReadBytes) : 0
            let dW = totalWrite >= prevDiskWriteBytes ? (totalWrite - prevDiskWriteBytes) : 0
            readRate = Double(dR) / dt
            writeRate = Double(dW) / dt
        }
        prevDiskTimestamp = now
        prevDiskReadBytes = totalRead
        prevDiskWriteBytes = totalWrite
        lock.unlock()

        return DiskIOSnapshot(
            readBytesPerSec: readRate,
            writeBytesPerSec: writeRate,
            totalReadBytes: totalRead,
            totalWriteBytes: totalWrite,
            diskFreeGB: freeGB,
            diskTotalGB: totalGB
        )
    }

    // MARK: - Memory, Swap, Uptime, Disk & Process Samplers

    private func sampleMemoryBreakdown() -> (
        usedGB: Double, totalGB: Double, pressure: Double,
        activeGB: Double, wiredGB: Double, compressedGB: Double, freeGB: Double
    ) {
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        let totalGB = totalBytes / 1_073_741_824.0

        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr: kern_return_t = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else {
            return (0, totalGB, 0, 0, 0, 0, totalGB)
        }

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let page = Double(pageSize)
        let gib = 1_073_741_824.0

        let active = Double(vmStats.active_count) * page
        let wired = Double(vmStats.wire_count) * page
        let compressed = Double(vmStats.compressor_page_count) * page
        let usedBytes = active + wired + compressed
        let freeBytes = max(0.0, totalBytes - usedBytes)
        let pressure = totalBytes > 0 ? min(100.0, max(0.0, (usedBytes / totalBytes) * 100.0)) : 0.0

        return (usedBytes / gib, totalGB, pressure, active / gib, wired / gib, compressed / gib, freeBytes / gib)
    }

    private func sampleSwap() -> (usedGB: Double, totalGB: Double) {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        let res = sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        guard res == 0 else { return (0, 0) }
        let gib = 1_073_741_824.0
        return (Double(swap.xsu_used) / gib, Double(swap.xsu_total) / gib)
    }

    private func sampleUptimeSeconds() -> Int {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &boot, &size, nil, 0) == 0 else { return 0 }
        let now = Int(Date().timeIntervalSince1970)
        return max(0, now - boot.tv_sec)
    }

    private func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "nominal"
        }
    }

    private func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        let str = String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
        return str.isEmpty ? nil : str
    }

    private func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    private func sampleDisk() -> (freeGB: Double, totalGB: Double) {
        let rootURL = URL(fileURLWithPath: "/")
        if let vals = try? rootURL.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
           let total = vals.volumeTotalCapacity,
           let avail = vals.volumeAvailableCapacityForImportantUsage {
            return (Double(avail) / 1_073_741_824.0, Double(total) / 1_073_741_824.0)
        }
        do {
            let attrs = try FileManager.default.attributesOfFileSystem(forPath: "/")
            let total = (attrs[.systemSize] as? NSNumber)?.doubleValue ?? 0
            let free = (attrs[.systemFreeSize] as? NSNumber)?.doubleValue ?? 0
            return (free / 1_073_741_824.0, total / 1_073_741_824.0)
        } catch {
            return (0, 0)
        }
    }

    private func sampleTopMemoryProcesses(limit: Int) -> [ProcessMemoryEntry] {
        let byteCount = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard byteCount > 0 else { return [] }

        let count = Int(byteCount) / MemoryLayout<pid_t>.stride
        var pids = [pid_t](repeating: 0, count: count)
        let actualBytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, byteCount)
        guard actualBytes > 0 else { return [] }

        let actualCount = Int(actualBytes) / MemoryLayout<pid_t>.stride
        var entries: [ProcessMemoryEntry] = []
        entries.reserveCapacity(min(actualCount, 256))

        var nameBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let taskInfoSize = Int32(MemoryLayout<proc_taskinfo>.size)
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        let myUID = getuid()
        let myPID = getpid()
        let now = CFAbsoluteTimeGetCurrent()

        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let nsFactor = timebase.denom > 0 ? (Double(timebase.numer) / Double(timebase.denom)) : 1.0

        var nextProcCPU: [pid_t: (ns: UInt64, ts: CFAbsoluteTime)] = [:]
        nextProcCPU.reserveCapacity(min(actualCount, 256))

        lock.lock()
        let oldProcCPU = prevProcCPU
        lock.unlock()

        for i in 0..<actualCount {
            let pid = pids[i]
            guard pid > 0 else { continue }

            var taskInfo = proc_taskinfo()
            let ret = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, taskInfoSize)
            guard ret == taskInfoSize else { continue }

            let residentBytes = taskInfo.pti_resident_size
            guard residentBytes > 0 else { continue }

            let nameLen = proc_name(pid, &nameBuf, UInt32(nameBuf.count))
            let name = nameLen > 0 ? String(cString: nameBuf) : "pid-\(pid)"

            var bsdInfo = proc_bsdinfo()
            let owned = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, bsdSize) == bsdSize && bsdInfo.pbi_uid == myUID
            let isProtected = pid <= 1 || pid == myPID || !owned || Self.protectedProcessNames.contains(name)

            let cpuTicks = taskInfo.pti_total_user &+ taskInfo.pti_total_system
            let cpuNS = UInt64(Double(cpuTicks) * nsFactor)
            nextProcCPU[pid] = (cpuNS, now)

            var cpuPct = 0.0
            if let prev = oldProcCPU[pid], now > prev.ts, cpuNS >= prev.ns {
                let dNS = Double(cpuNS - prev.ns)
                let dSec = now - prev.ts
                if dSec >= 0.05 {
                    cpuPct = min(Double(ProcessInfo.processInfo.processorCount) * 100.0, (dNS / (dSec * 1_000_000_000.0)) * 100.0)
                }
            }

            let mb = Double(residentBytes) / 1_048_576.0
            let threads = Int(taskInfo.pti_threadnum)
            let energy = (cpuPct * 0.85) + (Double(threads) * 0.08) + (mb / 2048.0)

            entries.append(ProcessMemoryEntry(
                name: name,
                pid: pid,
                memoryMB: mb,
                ownedByCurrentUser: owned,
                isProtected: isProtected,
                cpuPercent: cpuPct,
                threads: threads,
                energyImpact: energy
            ))
        }

        lock.lock()
        prevProcCPU = nextProcCPU
        lock.unlock()

        entries.sort { $0.memoryMB > $1.memoryMB }
        return Array(entries.prefix(limit))
    }

    // MARK: - Bluetooth Peripheral Batteries (Public IOKit HID Properties)

    private func sampleBluetoothBatteries() -> [BluetoothPeripheralBattery] {
        var rawEntries: [[String: Any]] = []
        let serviceClasses = ["AppleDeviceManagementHIDEventService", "IOHIDDevice"]

        for className in serviceClasses {
            var iterator: io_iterator_t = 0
            let kr = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator)
            guard kr == kIOReturnSuccess else { continue }
            defer { IOObjectRelease(iterator) }

            var service = IOIteratorNext(iterator)
            while service != 0 {
                var propsRef: Unmanaged<CFMutableDictionary>?
                if IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                   let props = propsRef?.takeRetainedValue() as? [String: Any] {
                    rawEntries.append(props)
                }
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
        }

        return BluetoothBatteryParser.parse(entries: rawEntries)
    }
}
