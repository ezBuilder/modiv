import AppKit
import Darwin
import Foundation

// MARK: - Cleaner Safety Types

public struct CleanerInodeKey: Hashable, Sendable, Codable {
    public let device: UInt64
    public let inode: UInt64

    public init(device: UInt64, inode: UInt64) {
        self.device = device
        self.inode = inode
    }
}

public struct CleanerFileFingerprint: Sendable, Codable, Equatable {
    public let path: String
    public let device: UInt64
    public let inode: UInt64
    public let logicalSize: UInt64
    public let allocatedSize: UInt64
    public let mtimeSec: Int64
    public let mtimeNsec: Int64
    public let isDirectory: Bool
    public let isSymlink: Bool

    public init(
        path: String,
        device: UInt64,
        inode: UInt64,
        logicalSize: UInt64,
        allocatedSize: UInt64,
        mtimeSec: Int64,
        mtimeNsec: Int64,
        isDirectory: Bool,
        isSymlink: Bool
    ) {
        self.path = path
        self.device = device
        self.inode = inode
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.mtimeSec = mtimeSec
        self.mtimeNsec = mtimeNsec
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
    }

    public var inodeKey: CleanerInodeKey {
        CleanerInodeKey(device: device, inode: inode)
    }

    public static func capture(at rawPath: String) -> CleanerFileFingerprint? {
        let stdPath = URL(fileURLWithPath: rawPath).standardizedFileURL.path
        var st = Darwin.stat()
        guard Darwin.lstat(stdPath, &st) == 0 else { return nil }
        let mode = st.st_mode & S_IFMT
        let isDir = (mode == S_IFDIR)
        let isLink = (mode == S_IFLNK)
        let logical = UInt64(max(0, st.st_size))
        let alloc = st.st_blocks > 0 ? UInt64(st.st_blocks) * 512 : logical
        return CleanerFileFingerprint(
            path: stdPath,
            device: UInt64(bitPattern: Int64(st.st_dev)),
            inode: UInt64(st.st_ino),
            logicalSize: logical,
            allocatedSize: isDir ? 0 : alloc,
            mtimeSec: Int64(st.st_mtimespec.tv_sec),
            mtimeNsec: Int64(st.st_mtimespec.tv_nsec),
            isDirectory: isDir,
            isSymlink: isLink
        )
    }

    public func matchesCurrentOnDisk() -> Bool {
        guard let current = Self.capture(at: path) else { return false }
        return device == current.device
            && inode == current.inode
            && logicalSize == current.logicalSize
            && mtimeSec == current.mtimeSec
            && mtimeNsec == current.mtimeNsec
            && isDirectory == current.isDirectory
            && isSymlink == current.isSymlink
    }
}

public enum CleanerSkipReason: Sendable, Codable, Equatable {
    case controlCharactersInPath
    case protectedPath
    case symlinkEscape
    case outsideAllowedRoots
    case appIsRunning(bundleID: String)
    case belongsToDifferentApp(bundleID: String)
    case changedSinceScan
    case missingAtExecution
    case duplicateMustKeepOne(groupID: String)

    public var localizationKey: String {
        switch self {
        case .controlCharactersInPath: return "cleaner.reason.control_chars"
        case .protectedPath: return "cleaner.reason.protected_path"
        case .symlinkEscape: return "cleaner.reason.symlink_escape"
        case .outsideAllowedRoots: return "cleaner.reason.outside_allowed"
        case .appIsRunning: return "cleaner.reason.app_running"
        case .belongsToDifferentApp: return "cleaner.reason.different_app"
        case .changedSinceScan: return "cleaner.reason.changed_since_scan"
        case .missingAtExecution: return "cleaner.reason.missing"
        case .duplicateMustKeepOne: return "cleaner.reason.duplicate_keep_one"
        }
    }

    public var detail: String {
        switch self {
        case .appIsRunning(let bid): return bid
        case .belongsToDifferentApp(let bid): return bid
        case .duplicateMustKeepOne(let gid): return gid
        default: return ""
        }
    }
}

public enum CleanerFailureReason: Sendable, Codable, Equatable {
    case trashFailed(String)
    case trashedItemMissing
    case destinationOccupied(String)
    case destinationUnsafe(String)
    case restoreFailed(String)
    case recordNotFound
    case notRestorable(String)

    public var localizationKey: String {
        switch self {
        case .trashFailed: return "cleaner.reason.trash_failed"
        case .trashedItemMissing: return "cleaner.reason.trashed_missing"
        case .destinationOccupied: return "cleaner.reason.dest_occupied"
        case .destinationUnsafe: return "cleaner.reason.dest_unsafe"
        case .restoreFailed: return "cleaner.reason.restore_failed"
        case .recordNotFound: return "cleaner.reason.record_not_found"
        case .notRestorable: return "cleaner.reason.not_restorable"
        }
    }
}

// MARK: - Error Classification

public enum CleanerErrorClassifier {
    /// 파일 이동/휴지통 실패 원인이 권한 부족(EACCES/EPERM/NSFileWriteNoPermissionError 등)인지 판별한다.
    /// 권한 부족이 아닌 I/O·부재·용량 부족·읽기 전용 볼륨 오류는 절대 관리자 권한 이동으로 넘기지 않는다.
    public static func isPermissionDenied(_ error: Error) -> Bool {
        var current: NSError? = error as NSError
        var depth = 0
        while let nsErr = current, depth < 8 {
            depth += 1
            if nsErr.domain == NSCocoaErrorDomain {
                if nsErr.code == NSFileWriteNoPermissionError || nsErr.code == NSFileReadNoPermissionError {
                    return true
                }
            } else if nsErr.domain == NSPOSIXErrorDomain {
                if nsErr.code == Int(EACCES) || nsErr.code == Int(EPERM) {
                    return true
                }
            } else if nsErr.domain == NSOSStatusErrorDomain {
                if nsErr.code == -5000 || nsErr.code == -54 || nsErr.code == -60005 {
                    return true
                }
            }
            current = nsErr.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
}

// MARK: - Injectable Uninstall System Collaborators (launchctl, Process Termination, Admin Move)

public protocol CleanerLaunchctlRunner: Sendable {
    @discardableResult
    func run(arguments: [String]) -> (exitCode: Int32, stdout: String)
}

public struct SystemLaunchctlRunner: CleanerLaunchctlRunner {
    public init() {}

    @discardableResult
    public func run(arguments: [String]) -> (exitCode: Int32, stdout: String) {
        let pipe = Pipe()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = arguments
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let stdout = String(data: data, encoding: .utf8) ?? ""
            return (proc.terminationStatus, stdout)
        } catch {
            return (-1, "")
        }
    }
}

public protocol CleanerAppTerminator: Sendable {
    func terminateAppAndHelpers(bundleID: String, targetPaths: [String])
}

public struct SystemCleanerAppTerminator: CleanerAppTerminator {
    public let launchctlRunner: CleanerLaunchctlRunner

    public init(launchctlRunner: CleanerLaunchctlRunner = SystemLaunchctlRunner()) {
        self.launchctlRunner = launchctlRunner
    }

    public func terminateAppAndHelpers(bundleID: String, targetPaths: [String]) {
        let lowerID = bundleID.lowercased()
        guard lowerID != "app.ezbuilder.modiv" else { return }
        let myPID = getpid()
        let uid = getuid()

        // 1) NSRunningApplication 정상 종료
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
            running.terminate()
        }

        // 2) launchctl list에서 해당 번들/벤더 launchd 잡 bootout (재기동 원천 차단)
        var keywords: [String] = [lowerID]
        if lowerID.contains("logi.optionsplus") || lowerID.contains("logi.pluginservice") {
            keywords.append(contentsOf: ["com.logi.cp-dev-mgr", "com.logi.optionsplus", "com.logi.pluginservice", "com.logitech.logirightsight"])
        }
        let listRes = launchctlRunner.run(arguments: ["list"])
        if listRes.exitCode == 0 {
            for line in listRes.stdout.split(separator: "\n") {
                let cols = line.split(whereSeparator: \.isWhitespace)
                guard let labelSub = cols.last else { continue }
                let label = String(labelSub)
                let lowerLabel = label.lowercased()
                if lowerLabel.contains("modiv") { continue }
                if keywords.contains(where: { lowerLabel.contains($0) }) {
                    _ = launchctlRunner.run(arguments: ["bootout", "gui/\(uid)/\(label)"])
                    _ = launchctlRunner.run(arguments: ["remove", label])
                }
            }
        }

        // 3) proc_listallpids로 삭제 대상 경로 또는 헬퍼 키워드와 일치하는 백그라운드 PID 직접 종료
        let stdTargets = targetPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path.lowercased() }
        let est = proc_listallpids(nil, 0)
        guard est > 0 else { return }
        var pids = [pid_t](repeating: 0, count: Int(est) + 128)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard count > 0 else { return }
        var nameBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var killedPIDs: [pid_t] = []

        for i in 0..<min(Int(count), pids.count) {
            let pid = pids[i]
            guard pid > 0, pid != myPID else { continue }
            let len = proc_pidpath(pid, &nameBuf, UInt32(nameBuf.count))
            guard len > 0 else { continue }
            let pathLower = String(cString: nameBuf).lowercased()
            if pathLower.contains("modiv") { continue }
            let underTarget = stdTargets.contains { !$0.isEmpty && pathLower.hasPrefix($0) }
            let matchLogiHelper = (lowerID.contains("logi.optionsplus") || lowerID.contains("logi.pluginservice"))
                && (pathLower.contains("logioptions") || pathLower.contains("logipluginservice") || pathLower.contains("logirightsight"))
            if underTarget || matchLogiHelper {
                kill(pid, SIGTERM)
                killedPIDs.append(pid)
            }
        }

        if !killedPIDs.isEmpty {
            usleep(250_000)
            for pid in killedPIDs where kill(pid, 0) == 0 {
                kill(pid, SIGKILL)
            }
        }
    }
}

public struct CleanerAdminTrashItem: Sendable, Equatable {
    public let sourcePath: String
    public let destinationPath: String
    public let isLaunchdPlist: Bool

    public init(sourcePath: String, destinationPath: String, isLaunchdPlist: Bool) {
        self.sourcePath = sourcePath
        self.destinationPath = destinationPath
        self.isLaunchdPlist = isLaunchdPlist
    }
}

public struct CleanerAdminTrashResultItem: Sendable, Equatable {
    public let sourcePath: String
    public let trashedPath: String?
    public let succeeded: Bool
    public let isRestorable: Bool
    public let unrestorableReason: String?
    public let failureMessage: String?

    public init(
        sourcePath: String,
        trashedPath: String?,
        succeeded: Bool,
        isRestorable: Bool,
        unrestorableReason: String? = nil,
        failureMessage: String? = nil
    ) {
        self.sourcePath = sourcePath
        self.trashedPath = trashedPath
        self.succeeded = succeeded
        self.isRestorable = isRestorable
        self.unrestorableReason = unrestorableReason
        self.failureMessage = failureMessage
    }
}

public protocol CleanerAdminTrashPerformer: Sendable {
    func moveItemsWithAdminPrivileges(
        _ items: [CleanerAdminTrashItem],
        uid: uid_t
    ) -> [CleanerAdminTrashResultItem]
}

public struct AppleScriptAdminTrashPerformer: CleanerAdminTrashPerformer {
    public init() {}

    public func moveItemsWithAdminPrivileges(
        _ items: [CleanerAdminTrashItem],
        uid: uid_t
    ) -> [CleanerAdminTrashResultItem] {
        guard !items.isEmpty else { return [] }
        let fm = FileManager.default
        var shellParts: [String] = []
        for item in items {
            let escaped = item.sourcePath.replacingOccurrences(of: "'", with: "'\\''")
            if item.isLaunchdPlist {
                shellParts.append("/bin/launchctl bootout gui/\(uid) '\(escaped)' 2>/dev/null || true")
                shellParts.append("/bin/launchctl bootout system '\(escaped)' 2>/dev/null || true")
                shellParts.append("/bin/launchctl unload -w '\(escaped)' 2>/dev/null || true")
            }
            let destEsc = item.destinationPath.replacingOccurrences(of: "'", with: "'\\''")
            shellParts.append("/bin/mv -f -- '\(escaped)' '\(destEsc)'")
        }
        let scriptBody = shellParts.joined(separator: " && ")
        let appleScriptSrc = "do shell script \"\(scriptBody.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        var err: NSDictionary?
        if let script = NSAppleScript(source: appleScriptSrc) {
            _ = script.executeAndReturnError(&err)
        }
        let errMessage = (err?[NSAppleScript.errorBriefMessage] as? String)
            ?? (err?[NSAppleScript.errorMessage] as? String)

        return items.map { item in
            // 끊어진 심볼릭 링크도 남아 있는 것으로 본다.
            var sourceStat = Darwin.stat()
            let sourceGone = Darwin.lstat(item.sourcePath, &sourceStat) != 0
            var destStat = Darwin.stat()
            let destExists = Darwin.lstat(item.destinationPath, &destStat) == 0
            if sourceGone {
                let actualTrashPath = destExists ? item.destinationPath : nil
                let parentPath = URL(fileURLWithPath: item.sourcePath).deletingLastPathComponent().path
                let parentWritable = fm.isWritableFile(atPath: parentPath)
                if actualTrashPath == nil {
                    return CleanerAdminTrashResultItem(
                        sourcePath: item.sourcePath,
                        trashedPath: nil,
                        succeeded: true,
                        isRestorable: false,
                        unrestorableReason: "cleaner.undo.trash_path_unknown"
                    )
                } else if !parentWritable {
                    return CleanerAdminTrashResultItem(
                        sourcePath: item.sourcePath,
                        trashedPath: actualTrashPath,
                        succeeded: true,
                        isRestorable: false,
                        unrestorableReason: "cleaner.undo.requires_admin_restore"
                    )
                } else {
                    return CleanerAdminTrashResultItem(
                        sourcePath: item.sourcePath,
                        trashedPath: actualTrashPath,
                        succeeded: true,
                        isRestorable: true
                    )
                }
            } else {
                return CleanerAdminTrashResultItem(
                    sourcePath: item.sourcePath,
                    trashedPath: nil,
                    succeeded: false,
                    isRestorable: false,
                    failureMessage: errMessage ?? "Administrator move failed"
                )
            }
        }
    }
}

// MARK: - Injectable Providers (Running Apps & Trash Performer)

public struct CleanerRunningAppInfo: Sendable, Equatable, Hashable {
    public let bundleID: String
    public let bundlePath: String?

    public init(bundleID: String, bundlePath: String? = nil) {
        self.bundleID = bundleID.lowercased()
        self.bundlePath = bundlePath.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
    }
}

public protocol CleanerRunningAppProvider: Sendable {
    func runningApps() -> [CleanerRunningAppInfo]
}

public struct WorkspaceRunningAppProvider: CleanerRunningAppProvider {
    public init() {}

    public func runningApps() -> [CleanerRunningAppInfo] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard let bid = app.bundleIdentifier, !bid.isEmpty else { return nil }
            return CleanerRunningAppInfo(bundleID: bid, bundlePath: app.bundleURL?.path)
        }
    }
}

public struct StaticRunningAppProvider: CleanerRunningAppProvider {
    public let apps: [CleanerRunningAppInfo]

    public init(apps: [CleanerRunningAppInfo]) {
        self.apps = apps
    }

    public func runningApps() -> [CleanerRunningAppInfo] {
        apps
    }
}

/// 휴지통 이동 및 복원 추상화.
/// 기본 구현은 `FileManager.default.trashItem`만 사용하며 영구 삭제(`removeItem`)로 절대 폴백하지 않는다.
public protocol CleanerTrashPerformer: Sendable {
    func moveToTrash(itemURL: URL) throws -> URL
    func restoreFromTrash(trashedURL: URL, to originalURL: URL) throws
    func fileExists(atPath path: String) -> Bool
}

public struct SystemTrashPerformer: CleanerTrashPerformer {
    public init() {}

    public func moveToTrash(itemURL: URL) throws -> URL {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: itemURL, resultingItemURL: &resulting)
        if let url = resulting as URL? {
            return url
        }
        // macOS trashItem은 성공 시 항상 resultingItemURL을 채우지만, 방어적으로 ~/.Trash 추정 경로 반환
        let fallback = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".Trash")
            .appendingPathComponent(itemURL.lastPathComponent)
        return fallback
    }

    public func restoreFromTrash(trashedURL: URL, to originalURL: URL) throws {
        let fm = FileManager.default
        let parent = originalURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        try fm.moveItem(at: trashedURL, to: originalURL)
    }

    public func fileExists(atPath path: String) -> Bool {
        var st = Darwin.stat()
        return Darwin.lstat(path, &st) == 0
    }
}

// MARK: - Hardlink-Aware Disk Size Calculator

public enum CleanerSizeCalculator {
    /// 실제 디스크 할당 크기 계산 (하드링크 중복 제거, 심볼릭 링크 따라가지 않음, 동일 볼륨 경계 유지).
    public static func diskUsageBytes(
        at url: URL,
        seenInodes: inout Set<CleanerInodeKey>,
        maxEntries: Int = 100_000
    ) -> UInt64 {
        let std = url.standardizedFileURL
        var st = Darwin.stat()
        guard Darwin.lstat(std.path, &st) == 0 else { return 0 }
        let mode = st.st_mode & S_IFMT
        if mode == S_IFLNK {
            return 0
        }
        if mode == S_IFREG {
            let key = CleanerInodeKey(
                device: UInt64(bitPattern: Int64(st.st_dev)),
                inode: UInt64(st.st_ino)
            )
            if !seenInodes.insert(key).inserted {
                return 0
            }
            let alloc = st.st_blocks > 0 ? UInt64(st.st_blocks) * 512 : UInt64(max(0, st.st_size))
            return alloc
        }
        guard mode == S_IFDIR else { return 0 }
        var remaining = maxEntries
        return walkDir(
            path: std.path,
            rootDev: st.st_dev,
            seenInodes: &seenInodes,
            remaining: &remaining
        )
    }

    public static func diskUsageBytes(at url: URL, maxEntries: Int = 100_000) -> UInt64 {
        var seen = Set<CleanerInodeKey>()
        return diskUsageBytes(at: url, seenInodes: &seen, maxEntries: maxEntries)
    }

    /// 여러 경로 목록의 합산 디스크 용량 (경로 간 하드링크 및 상위/하위 중첩 경로를 두 번 세지 않음).
    public static func totalDiskUsageBytes(for paths: [String], maxEntriesPerPath: Int = 100_000) -> UInt64 {
        let deduplicated = deduplicateNestedPaths(paths)
        var seen = Set<CleanerInodeKey>()
        var total: UInt64 = 0
        for p in deduplicated {
            total &+= diskUsageBytes(at: URL(fileURLWithPath: p), seenInodes: &seen, maxEntries: maxEntriesPerPath)
        }
        return total
    }

    /// 상위 폴더와 하위 파일이 함께 들어온 경우 하위 중복 항목을 제거한다.
    public static func deduplicateNestedPaths(_ paths: [String]) -> [String] {
        let sorted = Array(Set(paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path }))
            .sorted { $0.count < $1.count }
        var kept: [String] = []
        for path in sorted {
            let covered = kept.contains { parent in
                path == parent || path.hasPrefix(parent + "/")
            }
            if !covered {
                kept.append(path)
            }
        }
        return kept
    }

    private static func walkDir(
        path: String,
        rootDev: dev_t,
        seenInodes: inout Set<CleanerInodeKey>,
        remaining: inout Int
    ) -> UInt64 {
        guard remaining > 0 else { return 0 }
        guard let dir = Darwin.opendir(path) else { return 0 }
        defer { Darwin.closedir(dir) }

        var total: UInt64 = 0
        while remaining > 0, let entryPtr = Darwin.readdir(dir) {
            let name = withUnsafePointer(to: entryPtr.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) {
                    String(cString: $0)
                }
            }
            if name == "." || name == ".." { continue }
            remaining -= 1

            let childPath = path == "/" ? "/\(name)" : "\(path)/\(name)"
            var st = Darwin.stat()
            guard Darwin.lstat(childPath, &st) == 0 else { continue }
            let mode = st.st_mode & S_IFMT
            if mode == S_IFLNK { continue }
            if mode == S_IFDIR {
                if st.st_dev != rootDev { continue }
                total &+= walkDir(path: childPath, rootDev: rootDev, seenInodes: &seenInodes, remaining: &remaining)
            } else if mode == S_IFREG {
                let key = CleanerInodeKey(
                    device: UInt64(bitPattern: Int64(st.st_dev)),
                    inode: UInt64(st.st_ino)
                )
                if seenInodes.insert(key).inserted {
                    let alloc = st.st_blocks > 0 ? UInt64(st.st_blocks) * 512 : UInt64(max(0, st.st_size))
                    total &+= alloc
                }
            }
        }
        return total
    }
}

// MARK: - App Artifact Matching (Disambiguating Similar App Names / Bundle IDs)

public enum CleanerAppMatching {
    /// 번들 ID 하위의 허용된 보조 접미사(다른 앱의 번들 ID와 구분).
    private static let knownBundleSuffixTokens: Set<String> = [
        "plist", "savedstate", "binarycookies", "cache", "caches", "log", "logs",
        "helper", "agent", "daemon", "xpc", "service", "launcher", "loginitem",
        "loginhelper", "crashreporter", "updater", "shipit", "webkit", "httpstorages",
        "lsssharedfilelist", "sfl", "sfl2", "sfl3", "widget", "extension", "quicklook",
        "spotlight", "shareextension", "finder", "findersync"
    ]

    /// 후보 파일/폴더 이름이 `targetBundleID`에 안전하게 귀속되는지 판별한다.
    /// 다른 설치된 앱(`otherInstalledBundleIDs`)의 번들 ID와 같거나 더 구체적으로 일치하면 즉시 거절한다.
    public static func artifactBelongsToApp(
        fileName: String,
        targetBundleID: String,
        targetAppName: String?,
        otherInstalledBundleIDs: Set<String>
    ) -> Bool {
        let lowerFile = fileName.lowercased()
        let lowerID = targetBundleID.lowercased()
        guard !lowerID.isEmpty, !lowerFile.isEmpty else { return false }

        // 확장자(.plist, .savedState 등)를 뗀 베이스 이름
        let stripped = stripKnownFileExtension(lowerFile)

        // 1. 다른 설치된 앱의 번들 ID에 정확히 일치하거나 더 구체적으로 속하면 절대 포함하지 않는다.
        // 예: target = "com.acme.notes", other = "com.acme.notes.pro"
        //     fileName = "com.acme.notes.pro.plist" -> other가 더 구체적이므로 차단!
        for other in otherInstalledBundleIDs where other != lowerID {
            if stripped == other || lowerFile == other || stripped.hasPrefix(other + ".") {
                if other.count >= lowerID.count || stripped == other {
                    return false
                }
            }
        }

        // 2. 정확한 번들 ID 일치
        if lowerFile == lowerID
            || lowerFile == "\(lowerID).plist"
            || lowerFile == "\(lowerID).savedstate"
            || stripped == lowerID {
            return true
        }

        // 3. `targetBundleID.<suffix>` 형태는 다음 토큰이 알려진 보조 접미사일 때만 허용
        //    (예: `com.acme.notes.helper` 허용, `com.acme.notes.pro`는 다른 앱일 수 있으므로 거부!)
        if stripped.hasPrefix(lowerID + ".") {
            let remainder = String(stripped.dropFirst(lowerID.count + 1))
            let firstToken = remainder.split(separator: ".").first.map(String.init) ?? ""
            if knownBundleSuffixTokens.contains(firstToken) {
                return true
            }
            return false
        }

        // 4. 앱 이름 정확 일치 (길이가 3자 이상일 때만, 부분 문자열 포함 금지)
        if let appName = targetAppName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           appName.count >= 3 {
            let compact = appName.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "+", with: "plus")
            if lowerFile == appName || (!compact.isEmpty && compact.count >= 3 && lowerFile == compact) {
                // 다른 설치된 앱의 마지막 세그먼트와 정확히 겹치면 안전하게 거부
                let collidesWithOther = otherInstalledBundleIDs.contains { other in
                    other != lowerID && (other.split(separator: ".").last.map(String.init) == lowerFile)
                }
                if !collidesWithOther {
                    return true
                }
            }
        }

        return false
    }

    /// 경로가 다른 설치된 앱(또는 실행 중인 앱)의 데이터인지 판별해 해당 번들 ID를 반환한다.
    public static func matchingBundleID(
        forPath rawPath: String,
        candidateBundleIDs: [String]
    ) -> String? {
        let stdPath = URL(fileURLWithPath: rawPath).standardizedFileURL.path
        let components = stdPath.split(separator: "/").map { String($0).lowercased() }
        // 더 긴(구체적인) 번들 ID부터 우선 검사
        let sortedIDs = candidateBundleIDs
            .map { $0.lowercased() }
            .filter { !$0.isEmpty }
            .sorted { $0.count > $1.count }

        for comp in components.reversed() {
            let stripped = stripKnownFileExtension(comp)
            for bid in sortedIDs {
                if stripped == bid || comp == bid {
                    return bid
                }
                if stripped.hasPrefix(bid + ".") {
                    let rem = String(stripped.dropFirst(bid.count + 1))
                    let firstToken = rem.split(separator: ".").first.map(String.init) ?? ""
                    if knownBundleSuffixTokens.contains(firstToken) {
                        return bid
                    }
                }
            }
        }
        return nil
    }

    private static func stripKnownFileExtension(_ lowerFile: String) -> String {
        for ext in [".plist", ".savedstate", ".binarycookies", ".sfl2", ".sfl3", ".sfl"] {
            if lowerFile.hasSuffix(ext) {
                return String(lowerFile.dropLast(ext.count))
            }
        }
        return lowerFile
    }
}

// MARK: - Cleaner Safety Guard

public struct CleanerSafetyGuard: Sendable {
    public let homeDirectory: URL
    public let runningAppProvider: CleanerRunningAppProvider

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        runningAppProvider: CleanerRunningAppProvider = WorkspaceRunningAppProvider()
    ) {
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.runningAppProvider = runningAppProvider
    }

    /// 경로 자체와 심볼릭 링크 해석 결과(및 부모 체인)를 모두 검사해 보호 경로 여부를 판별한다.
    public func isProtectedOrSymlinkEscape(
        _ rawPath: String,
        protectUserDocumentSubtrees: Bool = false
    ) -> CleanerSkipReason? {
        if rawPath.contains("\n") || rawPath.contains("\r") || rawPath.contains("\0") {
            return .controlCharactersInPath
        }
        let url = URL(fileURLWithPath: rawPath).standardizedFileURL
        let stdPath = url.path

        if Self.isProtectedLexicalPath(stdPath, homePath: homeDirectory.path, protectUserDocumentSubtrees: protectUserDocumentSubtrees) {
            return .protectedPath
        }

        // 대상 자체 또는 조상 디렉터리가 심볼릭 링크인 경우 실제 해석 경로도 보호 경로인지 검사
        let resolvedPath = resolvePathSafely(stdPath)
        if resolvedPath != stdPath {
            if Self.isProtectedLexicalPath(resolvedPath, homePath: homeDirectory.path, protectUserDocumentSubtrees: protectUserDocumentSubtrees) {
                return .symlinkEscape
            }
        }

        // 대상 자체가 심볼릭 링크이고 링크 타겟이 보호 경로를 가리키는 경우(깨진 심볼릭 링크 포함)
        var st = Darwin.stat()
        if Darwin.lstat(stdPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFLNK {
            if let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: stdPath) {
                let targetURL: URL
                if dest.hasPrefix("/") {
                    targetURL = URL(fileURLWithPath: dest).standardizedFileURL
                } else {
                    targetURL = url.deletingLastPathComponent().appendingPathComponent(dest).standardizedFileURL
                }
                if Self.isProtectedLexicalPath(targetURL.path, homePath: homeDirectory.path, protectUserDocumentSubtrees: protectUserDocumentSubtrees) {
                    return .symlinkEscape
                }
            }
        }

        return nil
    }

    /// 삭제 대상 경로의 종합 안전 검사:
    /// 1) 제어문자 / 보호 경로 / 심볼릭 링크 탈출
    /// 2) 허용 루트 제한(지정된 경우) — 링크 자체와 해석 경로 모두 허용 루트 내부여야 함
    /// 3) 실행 중인 앱 데이터 차단
    /// 4) 다른 앱의 데이터 차단(대상 번들 ID가 명시된 경우)
    public func validateForTrash(
        rawPath: String,
        allowedRoots: [URL]? = nil,
        targetBundleID: String? = nil,
        otherInstalledBundleIDs: Set<String> = [],
        protectUserDocumentSubtrees: Bool = false,
        ignoredRunningBundleIDs: Set<String> = []
    ) -> CleanerSkipReason? {
        if let reason = isProtectedOrSymlinkEscape(rawPath, protectUserDocumentSubtrees: protectUserDocumentSubtrees) {
            return reason
        }

        let url = URL(fileURLWithPath: rawPath).standardizedFileURL
        let stdPath = url.path
        let resolvedPath = resolvePathSafely(stdPath)

        if let allowedRoots, !allowedRoots.isEmpty {
            let stdRoots = allowedRoots.map { $0.standardizedFileURL.path }
            let resolvedRoots = allowedRoots.map { resolvePathSafely($0.standardizedFileURL.path) }

            let stdInside = stdRoots.contains { root in
                stdPath.hasPrefix(root + "/")
            }
            let resolvedInside = resolvedRoots.contains { root in
                resolvedPath.hasPrefix(root + "/")
            }
            if !stdInside {
                return .outsideAllowedRoots
            }
            if !resolvedInside {
                return .symlinkEscape
            }
        }

        // 실행 중인 앱 보호: 실행 중인 앱의 번들 자체 또는 번들 ID에 귀속되는 데이터는 절대 지우지 않는다.
        let ignoredLower = Set(ignoredRunningBundleIDs.map { $0.lowercased() })
        let running = runningAppProvider.runningApps().filter { !ignoredLower.contains($0.bundleID.lowercased()) }
        if let runningConflict = runningAppConflict(forPath: stdPath, resolvedPath: resolvedPath, runningApps: running) {
            return .appIsRunning(bundleID: runningConflict)
        }

        // 다른 앱의 데이터 보호: targetBundleID가 명시된 경우 다른 설치 앱에 속하면 차단
        if let targetBundleID, !targetBundleID.isEmpty, !otherInstalledBundleIDs.isEmpty {
            let candidates = Array(otherInstalledBundleIDs) + [targetBundleID.lowercased()]
            if let matched = CleanerAppMatching.matchingBundleID(forPath: stdPath, candidateBundleIDs: candidates),
               matched != targetBundleID.lowercased() {
                return .belongsToDifferentApp(bundleID: matched)
            }
        }

        return nil
    }

    public func runningAppConflict(
        forPath stdPath: String,
        resolvedPath: String,
        runningApps: [CleanerRunningAppInfo]
    ) -> String? {
        for app in runningApps {
            if let bp = app.bundlePath, !bp.isEmpty {
                if stdPath == bp || stdPath.hasPrefix(bp + "/")
                    || resolvedPath == bp || resolvedPath.hasPrefix(bp + "/") {
                    return app.bundleID
                }
            }
        }
        let runningIDs = runningApps.map(\.bundleID)
        if let matched = CleanerAppMatching.matchingBundleID(forPath: stdPath, candidateBundleIDs: runningIDs) {
            return matched
        }
        if resolvedPath != stdPath,
           let matched = CleanerAppMatching.matchingBundleID(forPath: resolvedPath, candidateBundleIDs: runningIDs) {
            return matched
        }
        return nil
    }

    public func resolvePathSafely(_ stdPath: String) -> String {
        URL(fileURLWithPath: stdPath).resolvingSymlinksInPath().standardizedFileURL.path
    }

    public static func isProtectedLexicalPath(
        _ stdPath: String,
        homePath: String,
        protectUserDocumentSubtrees: Bool = false
    ) -> Bool {
        let stdHome = URL(fileURLWithPath: homePath).standardizedFileURL.path
        let realHome = URL(fileURLWithPath: homePath).resolvingSymlinksInPath().standardizedFileURL.path

        if stdPath == "/" || stdPath == stdHome || stdPath == realHome { return true }

        let blockedExact: Set<String> = [
            "/System", "/usr", "/bin", "/sbin", "/private", "/Library", "/Applications", "/Users",
            "/etc", "/var", "/private/etc", "/private/var",
            "\(stdHome)/Library", "\(stdHome)/Documents", "\(stdHome)/Desktop", "\(stdHome)/Downloads",
            "\(stdHome)/Pictures", "\(stdHome)/Movies", "\(stdHome)/Music", "\(stdHome)/.ssh", "\(stdHome)/.gnupg",
            "\(realHome)/Library", "\(realHome)/Documents", "\(realHome)/Desktop", "\(realHome)/Downloads",
            "\(realHome)/Pictures", "\(realHome)/Movies", "\(realHome)/Music", "\(realHome)/.ssh", "\(realHome)/.gnupg"
        ]
        if blockedExact.contains(stdPath) { return true }

        let blockedPrefixes = [
            "/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/",
            "/private/etc/", "/etc/",
            "\(stdHome)/.ssh/", "\(stdHome)/.gnupg/",
            "\(realHome)/.ssh/", "\(realHome)/.gnupg/"
        ]
        if blockedPrefixes.contains(where: { stdPath.hasPrefix($0) }) { return true }

        let alwaysBlockedSegments = [
            "/Group Containers/",
            "/Group Containers",
            "/Keychains/",
            "/app.ezbuilder.modiv"
        ]
        if alwaysBlockedSegments.contains(where: { stdPath.contains($0) }) { return true }

        if protectUserDocumentSubtrees {
            let userDocSegments = [
                "/Documents/",
                "/Desktop/",
                "/Downloads/"
            ]
            if userDocSegments.contains(where: { stdPath.contains($0) }) { return true }
        }

        return false
    }
}
