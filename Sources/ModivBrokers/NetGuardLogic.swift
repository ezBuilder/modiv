import CryptoKit
import Darwin
import Foundation

// MARK: - Network Address Classification & Lsof Parsing

public enum NetworkAddressScope: String, Codable, Sendable, Equatable, CaseIterable {
    case publicExternal
    case privateNetwork
    case linkLocal
    case ipv6ULA
    case loopback
    case unknown

    public var isPublicExternal: Bool {
        self == .publicExternal
    }

    public var l10nKey: String {
        switch self {
        case .publicExternal: return "netguard.scope.public"
        case .privateNetwork: return "netguard.scope.private"
        case .linkLocal: return "netguard.scope.link_local"
        case .ipv6ULA: return "netguard.scope.ipv6_ula"
        case .loopback: return "netguard.scope.loopback"
        case .unknown: return "netguard.scope.unknown"
        }
    }
}

public enum ConnectionScanStatus: Codable, Sendable, Equatable {
    case idle
    case succeeded
    case noConnections
    case failed(String)
    case timedOut(Double)
}

public struct ConnectionScanResult: Codable, Sendable, Equatable {
    public let connections: [NetworkConnectionRow]
    public let status: ConnectionScanStatus
    public let scannedAt: Date

    public init(
        connections: [NetworkConnectionRow],
        status: ConnectionScanStatus,
        scannedAt: Date = Date()
    ) {
        self.connections = connections
        self.status = status
        self.scannedAt = scannedAt
    }
}

public struct ProcessConnectionGroup: Identifiable, Sendable, Equatable {
    public var id: String { processName }
    public let processName: String
    public let pids: [Int32]
    public let connections: [NetworkConnectionRow]
    public let externalCount: Int
    public let privateCount: Int
    public let linkLocalCount: Int
    public let ulaCount: Int
    public let loopbackCount: Int

    public init(
        processName: String,
        pids: [Int32],
        connections: [NetworkConnectionRow]
    ) {
        self.processName = processName
        self.pids = pids
        self.connections = connections
        self.externalCount = connections.filter { $0.remoteScope == .publicExternal }.count
        self.privateCount = connections.filter { $0.remoteScope == .privateNetwork }.count
        self.linkLocalCount = connections.filter { $0.remoteScope == .linkLocal }.count
        self.ulaCount = connections.filter { $0.remoteScope == .ipv6ULA }.count
        self.loopbackCount = connections.filter { $0.remoteScope == .loopback }.count
    }
}

// MARK: - Interpreter & Script Inspection

public enum InterpreterScriptStatus: String, Codable, Sendable, Equatable {
    case scriptPresent
    case scriptMissing
    case inlineCommand
    case unknownTarget

    public var l10nKey: String {
        switch self {
        case .scriptPresent: return "netguard.script.present"
        case .scriptMissing: return "netguard.script.missing"
        case .inlineCommand: return "netguard.script.inline"
        case .unknownTarget: return "netguard.script.unknown"
        }
    }
}

public struct InterpreterScriptInfo: Codable, Sendable, Equatable {
    public let interpreterName: String
    public let scriptPath: String?
    public let status: InterpreterScriptStatus

    public init(
        interpreterName: String,
        scriptPath: String?,
        status: InterpreterScriptStatus
    ) {
        self.interpreterName = interpreterName
        self.scriptPath = scriptPath
        self.status = status
    }
}

// MARK: - Persistence Snapshot & Diff Models

public struct PersistenceSnapshotItem: Codable, Sendable, Equatable, Identifiable {
    public var id: String { plistPath }
    public let label: String
    public let plistPath: String
    public let executablePath: String
    public let scope: String
    public let runAtLoad: Bool
    public let trustLevel: CodeSignTrustLevel
    public let scriptPath: String?
    public let scriptStatus: InterpreterScriptStatus?
    public let plistSHA256: String?

    public init(
        label: String,
        plistPath: String,
        executablePath: String,
        scope: String,
        runAtLoad: Bool,
        trustLevel: CodeSignTrustLevel,
        scriptPath: String? = nil,
        scriptStatus: InterpreterScriptStatus? = nil,
        plistSHA256: String? = nil
    ) {
        self.label = label
        self.plistPath = plistPath
        self.executablePath = executablePath
        self.scope = scope
        self.runAtLoad = runAtLoad
        self.trustLevel = trustLevel
        self.scriptPath = scriptPath
        self.scriptStatus = scriptStatus
        self.plistSHA256 = plistSHA256
    }

    public init(from item: PersistenceItem) {
        self.label = item.label
        self.plistPath = item.plistPath
        self.executablePath = item.executablePath
        self.scope = item.scope
        self.runAtLoad = item.runAtLoad
        self.trustLevel = item.trustLevel
        self.scriptPath = item.interpreterInfo?.scriptPath
        self.scriptStatus = item.interpreterInfo?.status
        self.plistSHA256 = item.plistSHA256
    }

    private enum CodingKeys: String, CodingKey {
        case label
        case plistPath
        case executablePath
        case scope
        case runAtLoad
        case trustLevel
        case scriptPath
        case scriptStatus
        case plistSHA256
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.label = try container.decode(String.self, forKey: .label)
        self.plistPath = try container.decode(String.self, forKey: .plistPath)
        self.executablePath = try container.decodeIfPresent(String.self, forKey: .executablePath) ?? ""
        self.scope = try container.decodeIfPresent(String.self, forKey: .scope) ?? ""
        self.runAtLoad = try container.decodeIfPresent(Bool.self, forKey: .runAtLoad) ?? false
        self.trustLevel = try container.decodeIfPresent(CodeSignTrustLevel.self, forKey: .trustLevel) ?? .verificationFailed
        self.scriptPath = try container.decodeIfPresent(String.self, forKey: .scriptPath)
        self.scriptStatus = try container.decodeIfPresent(InterpreterScriptStatus.self, forKey: .scriptStatus)
        self.plistSHA256 = try container.decodeIfPresent(String.self, forKey: .plistSHA256)
    }
}

public struct PersistenceSnapshot: Codable, Sendable, Equatable {
    public let version: Int
    public let capturedAt: Date
    public let items: [PersistenceSnapshotItem]

    public init(
        version: Int = 1,
        capturedAt: Date = Date(),
        items: [PersistenceSnapshotItem]
    ) {
        self.version = version
        self.capturedAt = capturedAt
        self.items = items
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case capturedAt
        case items
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.capturedAt = try container.decodeIfPresent(Date.self, forKey: .capturedAt) ?? .distantPast
        self.items = try container.decodeIfPresent([PersistenceSnapshotItem].self, forKey: .items) ?? []
    }
}

public enum PersistenceChangeKind: String, Codable, Sendable, Equatable {
    case added
    case modified
    case removed
    case unchanged
}

public struct PersistenceModifiedItem: Identifiable, Sendable, Equatable {
    public var id: String { current.plistPath }
    public let previous: PersistenceSnapshotItem
    public let current: PersistenceItem
    public let changedFields: [String]

    public init(
        previous: PersistenceSnapshotItem,
        current: PersistenceItem,
        changedFields: [String]
    ) {
        self.previous = previous
        self.current = current
        self.changedFields = changedFields
    }
}

public struct PersistenceDiff: Sendable, Equatable {
    public let hasBaseline: Bool
    public let added: [PersistenceItem]
    public let modified: [PersistenceModifiedItem]
    public let removed: [PersistenceSnapshotItem]

    public static let empty = PersistenceDiff(hasBaseline: false, added: [], modified: [], removed: [])

    public init(
        hasBaseline: Bool,
        added: [PersistenceItem],
        modified: [PersistenceModifiedItem],
        removed: [PersistenceSnapshotItem]
    ) {
        self.hasBaseline = hasBaseline
        self.added = added
        self.modified = modified
        self.removed = removed
    }

    public var isEmpty: Bool {
        added.isEmpty && modified.isEmpty && removed.isEmpty
    }

    public func changeKind(forPlistPath path: String) -> PersistenceChangeKind {
        if added.contains(where: { $0.plistPath == path }) { return .added }
        if modified.contains(where: { $0.current.plistPath == path }) { return .modified }
        if removed.contains(where: { $0.plistPath == path }) { return .removed }
        return .unchanged
    }
}

public struct PersistenceScanResult: Sendable, Equatable {
    public let items: [PersistenceItem]
    public let unreadableDirectoryCount: Int
    public let unreadablePlistCount: Int
    public let unreadableDirectories: [String]
    public let unreadablePlists: [String]
    public let diff: PersistenceDiff
    public let timedOut: Bool
    public let scannedAt: Date

    public init(
        items: [PersistenceItem],
        unreadableDirectoryCount: Int = 0,
        unreadablePlistCount: Int = 0,
        unreadableDirectories: [String] = [],
        unreadablePlists: [String] = [],
        diff: PersistenceDiff = .empty,
        timedOut: Bool = false,
        scannedAt: Date = Date()
    ) {
        self.items = items
        self.unreadableDirectoryCount = unreadableDirectoryCount
        self.unreadablePlistCount = unreadablePlistCount
        self.unreadableDirectories = unreadableDirectories
        self.unreadablePlists = unreadablePlists
        self.diff = diff
        self.timedOut = timedOut
        self.scannedAt = scannedAt
    }

    public var hasUnreadableEntries: Bool {
        unreadableDirectoryCount > 0 || unreadablePlistCount > 0
    }
}

// MARK: - NetGuard Pure Logic

public enum NetGuardLogic {

    // MARK: - 1. lsof Unescape & Parsing

    /// Decodes lsof `\xHH` hex escape sequences (including multi-byte UTF-8) and `\\`.
    public static func unescapeLsofString(_ raw: String) -> String {
        guard raw.contains("\\") else { return raw }
        let bytes = Array(raw.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            if bytes[i] == UInt8(ascii: "\\"), i + 1 < bytes.count {
                let next = bytes[i + 1]
                if next == UInt8(ascii: "x"), i + 3 < bytes.count,
                   let hi = hexValue(bytes[i + 2]),
                   let lo = hexValue(bytes[i + 3]) {
                    out.append((hi << 4) | lo)
                    i += 4
                    continue
                } else if next == UInt8(ascii: "\\") {
                    out.append(UInt8(ascii: "\\"))
                    i += 2
                    continue
                }
            }
            out.append(bytes[i])
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            return byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"):
            return byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"):
            return byte - UInt8(ascii: "A") + 10
        default:
            return nil
        }
    }

    /// Extracts the host portion from an endpoint such as `192.168.0.1:443`, `[fe80::1%en0]:443`, or `localhost:8080`.
    public static func extractHost(fromEndpoint endpoint: String) -> String {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        var host: String
        if trimmed.hasPrefix("[") {
            if let closeBracket = trimmed.firstIndex(of: "]") {
                host = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeBracket])
            } else {
                host = String(trimmed.dropFirst())
            }
        } else {
            let colonCount = trimmed.filter { $0 == ":" }.count
            if colonCount == 1, let lastColon = trimmed.lastIndex(of: ":") {
                host = String(trimmed[..<lastColon])
            } else {
                host = trimmed
            }
        }

        // Strip IPv6 zone identifier like %en0
        if let pct = host.firstIndex(of: "%") {
            host = String(host[..<pct])
        }
        return host
    }

    /// Classifies an endpoint into public external, private RFC 1918, link-local, IPv6 ULA, loopback, or unknown.
    public static func classifyEndpointScope(_ endpoint: String) -> NetworkAddressScope {
        let host = extractHost(fromEndpoint: endpoint).lowercased()
        guard !host.isEmpty, host != "*" else { return .unknown }

        if host == "localhost" || host.hasSuffix(".localhost") {
            return .loopback
        }

        // Try IPv4
        var addr4 = in_addr()
        if inet_pton(AF_INET, host, &addr4) == 1 {
            let ip = UInt32(bigEndian: addr4.s_addr)
            return classifyIPv4(ip)
        }

        // Try IPv6
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, host, &addr6) == 1 {
            return classifyIPv6(addr6)
        }

        // Non-IP hostname
        if host.hasSuffix(".local") {
            return .linkLocal
        }
        return .publicExternal
    }

    private static func classifyIPv4(_ ip: UInt32) -> NetworkAddressScope {
        let b0 = UInt8((ip >> 24) & 0xFF)
        let b1 = UInt8((ip >> 16) & 0xFF)

        // 127.0.0.0/8 or 0.0.0.0
        if b0 == 127 || ip == 0 {
            return .loopback
        }
        // 169.254.0.0/16 (Link-Local)
        if b0 == 169 && b1 == 254 {
            return .linkLocal
        }
        // 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16 (RFC 1918 Private)
        if b0 == 10 || (b0 == 172 && (16...31).contains(b1)) || (b0 == 192 && b1 == 168) {
            return .privateNetwork
        }
        return .publicExternal
    }

    private static func classifyIPv6(_ addr6: in6_addr) -> NetworkAddressScope {
        var copy = addr6
        let bytes = withUnsafeBytes(of: &copy) { Array($0) }
        guard bytes.count == 16 else { return .unknown }

        // :: (unspecified) or ::1 (loopback)
        let first15Zero = bytes[0..<15].allSatisfy { $0 == 0 }
        if first15Zero && (bytes[15] == 0 || bytes[15] == 1) {
            return .loopback
        }

        // IPv4-mapped IPv6 ::ffff:a.b.c.d
        let first10Zero = bytes[0..<10].allSatisfy { $0 == 0 }
        if first10Zero && bytes[10] == 0xFF && bytes[11] == 0xFF {
            let ip = (UInt32(bytes[12]) << 24)
                | (UInt32(bytes[13]) << 16)
                | (UInt32(bytes[14]) << 8)
                | UInt32(bytes[15])
            return classifyIPv4(ip)
        }

        // fe80::/10 (Link-Local)
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 {
            return .linkLocal
        }

        // fc00::/7 (Unique Local Address: fc00:: - fdff::)
        if (bytes[0] & 0xFE) == 0xFC {
            return .ipv6ULA
        }

        return .publicExternal
    }

    public static func parseLsofSocketOutput(_ output: String) -> [NetworkConnectionRow] {
        var rows: [NetworkConnectionRow] = []
        let lines = output.components(separatedBy: .newlines)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("COMMAND") { continue }
            let cols = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
            guard cols.count >= 9 else { continue }
            let procName = unescapeLsofString(cols[0])
            let pid = Int32(cols[1]) ?? 0
            let proto = cols[7]
            let nameField = cols[8]
            let state = cols.count >= 10
                ? cols[9].trimmingCharacters(in: CharacterSet(charactersIn: "()"))
                : "ACTIVE"
            let parts = nameField.components(separatedBy: "->")
            let local = parts.first ?? nameField
            let remote = parts.count > 1 ? parts[1] : ""
            let scope = classifyEndpointScope(remote)
            rows.append(
                NetworkConnectionRow(
                    pid: pid,
                    processName: procName,
                    protocolName: proto,
                    localEndpoint: local,
                    remoteEndpoint: remote,
                    state: state,
                    isExternal: scope.isPublicExternal,
                    remoteScope: scope
                )
            )
        }
        return rows
    }

    // MARK: - 2. Connection Filtering & Process Grouping

    public static func filterConnections(
        _ rows: [NetworkConnectionRow],
        query: String,
        scopeFilter: NetworkAddressScope? = nil
    ) -> [NetworkConnectionRow] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return rows.filter { row in
            if let scopeFilter, row.remoteScope != scopeFilter {
                return false
            }
            if q.isEmpty { return true }
            return row.processName.lowercased().contains(q)
                || String(row.pid).contains(q)
                || row.remoteEndpoint.lowercased().contains(q)
                || row.localEndpoint.lowercased().contains(q)
                || row.state.lowercased().contains(q)
        }
    }

    public static func groupConnectionsByProcess(_ rows: [NetworkConnectionRow]) -> [ProcessConnectionGroup] {
        let grouped = Dictionary(grouping: rows, by: \.processName)
        return grouped.map { name, items in
            let pids = Array(Set(items.map(\.pid))).sorted()
            let sortedItems = items.sorted { lhs, rhs in
                if lhs.isExternal != rhs.isExternal { return lhs.isExternal }
                return lhs.remoteEndpoint < rhs.remoteEndpoint
            }
            return ProcessConnectionGroup(processName: name, pids: pids, connections: sortedItems)
        }
        .sorted { lhs, rhs in
            if lhs.externalCount != rhs.externalCount { return lhs.externalCount > rhs.externalCount }
            if lhs.connections.count != rhs.connections.count { return lhs.connections.count > rhs.connections.count }
            return lhs.processName.localizedCaseInsensitiveCompare(rhs.processName) == .orderedAscending
        }
    }

    // MARK: - 3. Interpreter Detection

    private static let knownInterpreters: Set<String> = [
        "sh", "bash", "zsh", "csh", "tcsh", "ksh", "dash", "fish",
        "osascript", "env",
        "python", "python2", "python3",
        "ruby", "perl", "php", "node", "nodejs", "deno", "bun",
        "swift", "awk", "gawk", "lua", "expect", "tclsh", "wish"
    ]

    private static let shells: Set<String> = ["sh", "bash", "zsh", "csh", "tcsh", "ksh", "dash", "fish"]

    /// 인라인 코드를 받는 옵션인지. 셸의 `-e`는 errexit이고 `-lc`처럼 묶어 쓸 수 있다.
    private static func isInlineFlag(_ arg: String, interpreter: String) -> Bool {
        if shells.contains(interpreter) {
            return arg.hasPrefix("-") && !arg.hasPrefix("--") && arg.contains("c")
        }
        return ["-c", "-e", "--eval"].contains(arg)
    }

    /// 다음 인자를 값으로 쓰는 옵션. 같은 글자라도 인터프리터마다 뜻이 다르다(python `-u`는 값이 없다).
    private static func flagsWithValue(interpreter: String) -> Set<String> {
        if shells.contains(interpreter) { return ["-o", "+o", "-O", "+O", "--rcfile", "--init-file"] }
        if interpreter.hasPrefix("python") { return ["-W", "-X"] }
        if interpreter.hasPrefix("ruby") { return ["-I", "-r", "-C"] }
        if interpreter.hasPrefix("perl") { return ["-I"] }
        switch interpreter {
        case "osascript": return ["-l", "-s"]
        case "node", "nodejs", "bun": return ["-r", "--require", "--import"]
        case "awk", "gawk": return ["-F", "-v"]
        default: return []
        }
    }

    public static func isInterpreterBinary(path: String) -> Bool {
        let base = (path as NSString).lastPathComponent.lowercased()
        guard !base.isEmpty else { return false }
        if knownInterpreters.contains(base) { return true }
        if base.hasPrefix("python3.") || base.hasPrefix("python2.") || base.hasPrefix("perl5") || base.hasPrefix("ruby") {
            return true
        }
        return false
    }

    public static func detectInterpreterScript(
        executablePath: String,
        programArguments: [String],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> InterpreterScriptInfo? {
        guard !executablePath.isEmpty, isInterpreterBinary(path: executablePath) else {
            return nil
        }

        var interpreterName = (executablePath as NSString).lastPathComponent
        var args = programArguments
        if let first = args.first,
           first == executablePath || (first as NSString).lastPathComponent == interpreterName {
            args = Array(args.dropFirst())
        }

        // Unwrap `/usr/bin/env [-S] [KEY=VAL] <target> [args...]`
        if interpreterName.lowercased() == "env" {
            var idx = 0
            while idx < args.count {
                let arg = args[idx]
                if arg == "-u" && idx + 1 < args.count {
                    idx += 2
                    continue
                }
                if arg.hasPrefix("-") || arg.contains("=") {
                    idx += 1
                    continue
                }
                break
            }
            if idx < args.count {
                let wrapped = args[idx]
                let wrappedName = (wrapped as NSString).lastPathComponent
                let rest = Array(args[(idx + 1)...])
                if isInterpreterBinary(path: wrapped) {
                    interpreterName = wrappedName
                    args = rest
                } else {
                    // env launching a non-interpreter binary directly
                    let exists = wrapped.hasPrefix("/") ? fileExists(wrapped) : true
                    return InterpreterScriptInfo(
                        interpreterName: "env(\(wrappedName))",
                        scriptPath: wrapped,
                        status: exists ? .scriptPresent : .scriptMissing
                    )
                }
            } else {
                return InterpreterScriptInfo(interpreterName: "env", scriptPath: nil, status: .unknownTarget)
            }
        }

        // Inspect remaining interpreter arguments
        let interpreterKey = interpreterName.lowercased()
        let valueFlags = flagsWithValue(interpreter: interpreterKey)
        var i = 0
        while i < args.count {
            let arg = args[i]
            // `python -m module`은 파일이 아니라 모듈을 실행하고, 뒤 인자는 모듈의 것이다.
            if arg == "-m", interpreterKey.hasPrefix("python") { break }
            if isInlineFlag(arg, interpreter: interpreterKey) {
                if i + 1 < args.count {
                    let payload = args[i + 1].trimmingCharacters(in: .whitespacesAndNewlines)
                    // If inline payload is simply a single absolute path to a script (no shell metacharacters)
                    if payload.hasPrefix("/"),
                       !payload.contains(" "),
                       !payload.contains(";"),
                       !payload.contains("|"),
                       !payload.contains("&"),
                       !payload.contains(">"),
                       !payload.contains("<") {
                        let exists = fileExists(payload)
                        return InterpreterScriptInfo(
                            interpreterName: interpreterName,
                            scriptPath: payload,
                            status: exists ? .scriptPresent : .scriptMissing
                        )
                    }
                }
                return InterpreterScriptInfo(
                    interpreterName: interpreterName,
                    scriptPath: nil,
                    status: .inlineCommand
                )
            }
            if arg == "--" {
                i += 1
                if i < args.count {
                    let script = args[i]
                    return InterpreterScriptInfo(
                        interpreterName: interpreterName,
                        scriptPath: script,
                        status: fileExists(script) ? .scriptPresent : .scriptMissing
                    )
                }
                break
            }
            if arg.hasPrefix("-") || valueFlags.contains(arg) {
                if valueFlags.contains(arg) && i + 1 < args.count {
                    i += 2
                } else {
                    i += 1
                }
                continue
            }
            // First positional argument is the script path
            let script = arg
            return InterpreterScriptInfo(
                interpreterName: interpreterName,
                scriptPath: script,
                status: fileExists(script) ? .scriptPresent : .scriptMissing
            )
        }

        return InterpreterScriptInfo(
            interpreterName: interpreterName,
            scriptPath: nil,
            status: .unknownTarget
        )
    }

    // MARK: - 4. Persistence Diff & Filtering

    public static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func isCovered(_ path: String, by unreadablePaths: [String]) -> Bool {
        unreadablePaths.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    public static func computePersistenceDiff(
        previous: PersistenceSnapshot?,
        current: [PersistenceItem],
        unreadablePaths: [String] = [],
        isPartial: Bool = false
    ) -> PersistenceDiff {
        guard let previous else {
            return PersistenceDiff(hasBaseline: false, added: [], modified: [], removed: [])
        }

        let prevByPath = Dictionary(previous.items.map { ($0.plistPath, $0) }, uniquingKeysWith: { _, last in last })
        let currByPath = Dictionary(current.map { ($0.plistPath, $0) }, uniquingKeysWith: { _, last in last })

        var added: [PersistenceItem] = []
        var modified: [PersistenceModifiedItem] = []
        var removed: [PersistenceSnapshotItem] = []

        for item in current {
            guard let old = prevByPath[item.plistPath] else {
                added.append(item)
                continue
            }
            var changed: [String] = []
            if old.label != item.label { changed.append("label") }
            if old.executablePath != item.executablePath { changed.append("executable") }
            if old.runAtLoad != item.runAtLoad { changed.append("runAtLoad") }
            if old.trustLevel != item.trustLevel { changed.append("trust") }
            if old.scriptPath != item.interpreterInfo?.scriptPath { changed.append("script") }
            if old.scriptStatus != item.interpreterInfo?.status { changed.append("scriptStatus") }
            if let oldHash = old.plistSHA256, let newHash = item.plistSHA256, oldHash != newHash {
                changed.append("plist")
            }
            if !changed.isEmpty {
                modified.append(PersistenceModifiedItem(previous: old, current: item, changedFields: changed))
            }
        }

        // An item that could not be read, or was not reached before the timeout, is not a removed item.
        if !isPartial {
            for old in previous.items
            where currByPath[old.plistPath] == nil && !isCovered(old.plistPath, by: unreadablePaths) {
                removed.append(old)
            }
        }

        return PersistenceDiff(
            hasBaseline: true,
            added: added.sorted { $0.label < $1.label },
            modified: modified.sorted { $0.current.label < $1.current.label },
            removed: removed.sorted { $0.label < $1.label }
        )
    }

    public static func filterPersistenceItems(
        _ items: [PersistenceItem],
        query: String,
        onlyAttention: Bool,
        onlyChanged: Bool,
        diff: PersistenceDiff
    ) -> [PersistenceItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return items.filter { item in
            if onlyAttention && !item.needsAttention {
                return false
            }
            if onlyChanged {
                let kind = diff.changeKind(forPlistPath: item.plistPath)
                if kind == .unchanged { return false }
            }
            if q.isEmpty { return true }
            let scriptMatch = item.interpreterInfo?.scriptPath?.lowercased().contains(q) ?? false
            let interpMatch = item.interpreterInfo?.interpreterName.lowercased().contains(q) ?? false
            return item.label.lowercased().contains(q)
                || item.executablePath.lowercased().contains(q)
                || item.plistPath.lowercased().contains(q)
                || item.scope.lowercased().contains(q)
                || scriptMatch
                || interpMatch
        }
    }
}
