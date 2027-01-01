import Foundation
import CryptoKit

public struct ModivPackage: Codable, Sendable, Equatable, Identifiable {
    public let formatVersion: Int
    public let manifest: ModivManifest
    public let scriptSource: String?
    public let wasmBase64: String?
    public let sha256Hex: String
    public let signatureHex: String
    public let publicKeyHex: String
    public let publishedAt: Date

    public var id: String { manifest.id }

    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version"
        case manifest
        case scriptSource = "script_source"
        case wasmBase64 = "wasm_base64"
        case sha256Hex = "sha256_hex"
        case signatureHex = "signature_hex"
        case publicKeyHex = "public_key_hex"
        case publishedAt = "published_at"
    }

    public init(
        formatVersion: Int = 1,
        manifest: ModivManifest,
        scriptSource: String? = nil,
        wasmBase64: String? = nil,
        sha256Hex: String,
        signatureHex: String = "",
        publicKeyHex: String = "",
        publishedAt: Date = Date()
    ) {
        self.formatVersion = formatVersion
        self.manifest = manifest
        self.scriptSource = scriptSource
        self.wasmBase64 = wasmBase64
        self.sha256Hex = sha256Hex
        self.signatureHex = signatureHex
        self.publicKeyHex = publicKeyHex
        self.publishedAt = publishedAt
    }

    public var payloadData: Data {
        if let src = scriptSource { return Data(src.utf8) }
        if let b64 = wasmBase64, let d = Data(base64Encoded: b64) { return d }
        return Data()
    }
}

public struct PackageAuditResult: Sendable, Equatable {
    public let passed: Bool
    public let sha256Hex: String
    public let signatureHex: String
    public let publicKeyHex: String
    public let scorecard: SafetyScorecard
    public let checks: [String]
    public let error: String?

    public init(
        passed: Bool,
        sha256Hex: String,
        signatureHex: String,
        publicKeyHex: String,
        scorecard: SafetyScorecard,
        checks: [String],
        error: String? = nil
    ) {
        self.passed = passed
        self.sha256Hex = sha256Hex
        self.signatureHex = signatureHex
        self.publicKeyHex = publicKeyHex
        self.scorecard = scorecard
        self.checks = checks
        self.error = error
    }
}

public struct MarketplaceEntry: Codable, Sendable, Equatable, Identifiable {
    public let manifest: ModivManifest
    public let sha256Hex: String
    public let signatureHex: String
    public let publicKeyHex: String
    public let publishedAt: Date
    public var downloads: Int
    public let isOfficial: Bool
    public let hasEmbeddedPackage: Bool

    public var id: String { manifest.id }

    public init(
        manifest: ModivManifest,
        sha256Hex: String,
        signatureHex: String,
        publicKeyHex: String,
        publishedAt: Date = Date(),
        downloads: Int = 0,
        isOfficial: Bool = false,
        hasEmbeddedPackage: Bool = true
    ) {
        self.manifest = manifest
        self.sha256Hex = sha256Hex
        self.signatureHex = signatureHex
        self.publicKeyHex = publicKeyHex
        self.publishedAt = publishedAt
        self.downloads = downloads
        self.isOfficial = isOfficial
        self.hasEmbeddedPackage = hasEmbeddedPackage
    }
}

private struct LocalRegistryStore: Codable {
    var entries: [MarketplaceEntry]
    var packages: [String: ModivPackage]
}

/// Open Marketplace Client: local persistent registry + remote Cloudflare Workers HTTP API + Ed25519 signing/auditing.
public final class MarketplaceClient: @unchecked Sendable {
    public let registryDirURL: URL
    public let registryFileURL: URL
    public var remoteRegistryURL: URL?

    private let fm = FileManager.default
    private let lock = NSLock()
    private let sandbox = ScriptSandbox()
    private let signingKey: Curve25519.Signing.PrivateKey
    private let signer: (@Sendable (Data) throws -> (signatureHex: String, publicKeyHex: String))?
    private let session: URLSession

    public init(vaultRootURL: URL, remoteRegistryURL: URL? = nil, session: URLSession = .shared,
                signer: (@Sendable (Data) throws -> (signatureHex: String, publicKeyHex: String))? = nil) throws {
        self.registryDirURL = vaultRootURL.appendingPathComponent("Marketplace", isDirectory: true)
        self.registryFileURL = self.registryDirURL.appendingPathComponent("registry.json", isDirectory: false)
        self.remoteRegistryURL = remoteRegistryURL
        self.session = session
        self.signer = signer
        self.signingKey = Curve25519.Signing.PrivateKey()
        try fm.createDirectory(at: self.registryDirURL, withIntermediateDirectories: true)
        try seedIfNeeded()
    }

    // MARK: - Crypto & Security Audit

    public static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func signEd25519(_ data: Data) throws -> (signatureHex: String, publicKeyHex: String) {
        if let signer { return try signer(data) }
        let sig = try signingKey.signature(for: data)
        let sigHex = sig.map { String(format: "%02x", $0) }.joined()
        let pubHex = signingKey.publicKey.rawRepresentation.map { String(format: "%02x", $0) }.joined()
        return (sigHex, pubHex)
    }

    public static func verifyEd25519(data: Data, signatureHex: String, publicKeyHex: String) -> Bool {
        guard let sig = Data(hexString: signatureHex),
              let pub = Data(hexString: publicKeyHex),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pub) else {
            return false
        }
        return publicKey.isValidSignature(sig, for: data)
    }

    public func auditPackage(_ pkg: ModivPackage, allowOfficialIDs: Bool = false) -> PackageAuditResult {
        let gate = ModuleSecurityGate.evaluate(pkg, sandbox: sandbox, allowOfficialIDs: allowOfficialIDs)
        let checkLines = gate.checks.map { "[\($0.status.rawValue)] \($0.titleKo): \($0.detail)" }
        guard gate.passed else {
            return PackageAuditResult(
                passed: false,
                sha256Hex: gate.sha256Hex,
                signatureHex: "",
                publicKeyHex: "",
                scorecard: .unknown(),
                checks: checkLines,
                error: gate.blockingReasons.joined(separator: " / ")
            )
        }

        let payload = pkg.payloadData
        let signed: (signatureHex: String, publicKeyHex: String)
        do {
            signed = try signEd25519(payload)
        } catch {
            return PackageAuditResult(
                passed: false, sha256Hex: gate.sha256Hex, signatureHex: "", publicKeyHex: "",
                scorecard: .unknown(), checks: checkLines, error: "Package signing failed"
            )
        }
        let allChecks = checkLines + ["Ed25519 패키지 서명 완료"]
        // Static checks and a signature do not establish offline operation,
        // reproducible builds, or the outcome of a later removal.
        let scorecard = SafetyScorecard.unknown(
            memoryBudgetMB: max(8, pkg.manifest.resourceLimits.maxMemoryBytes / (1024 * 1024))
        )

        return PackageAuditResult(
            passed: true,
            sha256Hex: gate.sha256Hex,
            signatureHex: signed.signatureHex,
            publicKeyHex: signed.publicKeyHex,
            scorecard: scorecard,
            checks: allChecks
        )
    }

    // MARK: - Local Persistent Registry

    private func seedIfNeeded() throws {
        lock.lock()
        defer { lock.unlock() }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let flagshipManifests = FlagshipCatalog.all
        let officialMap: [String: ModivManifest] = Dictionary(uniqueKeysWithValues: flagshipManifests.map { ($0.id, $0) })
        let validOfficialIDs = Set(officialMap.keys)

        func flagshipSHA(_ manifest: ModivManifest) -> String {
            let data = (try? encoder.encode(manifest)) ?? Data(manifest.id.utf8)
            return Self.sha256Hex(of: data)
        }

        if fm.fileExists(atPath: registryFileURL.path), var existing = try? loadStoreUnlocked() {
            var changed = false

            // 1. 철거된 구 토이 48종 공식 항목 자동 정리 (커뮤니티/AI 커스텀 플러그인은 100% 보존)
            let beforeCount = existing.entries.count
            existing.entries.removeAll { entry in
                if entry.isOfficial && !validOfficialIDs.contains(entry.id) {
                    existing.packages.removeValue(forKey: entry.id)
                    return true
                }
                return false
            }
            if existing.entries.count != beforeCount { changed = true }

            // 2. 기존 공식 12종 매니페스트를 최신 .nativeFlagship 정본과 동기화
            for idx in existing.entries.indices where existing.entries[idx].isOfficial {
                let old = existing.entries[idx]
                guard let latest = officialMap[old.id] else { continue }
                let cleanedDownloads = old.downloads >= 2000 ? 0 : old.downloads
                let newSha = flagshipSHA(latest)
                if old.manifest != latest || cleanedDownloads != old.downloads || old.sha256Hex != newSha || old.hasEmbeddedPackage {
                    existing.packages.removeValue(forKey: old.id)
                    existing.entries[idx] = MarketplaceEntry(
                        manifest: latest,
                        sha256Hex: newSha,
                        signatureHex: "",
                        publicKeyHex: "",
                        publishedAt: old.publishedAt,
                        downloads: cleanedDownloads,
                        isOfficial: true,
                        hasEmbeddedPackage: false
                    )
                    changed = true
                }
            }

            // 3. 누락된 공식 플래그십 추가
            var existingIDs = Set(existing.entries.map(\.id))
            for manifest in flagshipManifests where !existingIDs.contains(manifest.id) {
                existingIDs.insert(manifest.id)
                existing.entries.append(MarketplaceEntry(
                    manifest: manifest,
                    sha256Hex: flagshipSHA(manifest),
                    signatureHex: "",
                    publicKeyHex: "",
                    downloads: 0,
                    isOfficial: true,
                    hasEmbeddedPackage: false
                ))
                changed = true
            }

            if changed {
                try? saveStoreUnlocked(existing)
            }
            return
        }

        // 최초 시드: 공식 네이티브 플래그십 12종 (가짜 다운로드 수 0)
        let entries: [MarketplaceEntry] = flagshipManifests.map { manifest in
            MarketplaceEntry(
                manifest: manifest,
                sha256Hex: flagshipSHA(manifest),
                signatureHex: "",
                publicKeyHex: "",
                downloads: 0,
                isOfficial: true,
                hasEmbeddedPackage: false
            )
        }
        try saveStoreUnlocked(LocalRegistryStore(entries: entries, packages: [:]))
    }

    private func loadStoreUnlocked() throws -> LocalRegistryStore {
        let data = try Data(contentsOf: registryFileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(LocalRegistryStore.self, from: data)
    }

    private func saveStoreUnlocked(_ store: LocalRegistryStore) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(store)
        try data.write(to: registryFileURL, options: .atomic)
    }

    public func listEntries(query: String = "", category: String? = nil) throws -> [MarketplaceEntry] {
        lock.lock()
        defer { lock.unlock() }
        var list = try loadStoreUnlocked().entries
        if let category, !category.isEmpty, category != "전체" {
            list = list.filter { $0.manifest.category == category }
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            list = list.filter {
                $0.manifest.name.lowercased().contains(q)
                || $0.manifest.subtitle.lowercased().contains(q)
                || $0.manifest.id.lowercased().contains(q)
                || $0.manifest.tags.contains { $0.lowercased().contains(q) }
            }
        }
        return list
    }

    public func fetchPackage(pluginID: String) throws -> ModivPackage? {
        lock.lock()
        defer { lock.unlock() }
        let store = try loadStoreUnlocked()
        return store.packages[pluginID]
    }

    public func recordInstallDownload(pluginID: String) {
        lock.lock()
        defer { lock.unlock() }
        guard var store = try? loadStoreUnlocked() else { return }
        if let idx = store.entries.firstIndex(where: { $0.id == pluginID }) {
            store.entries[idx].downloads += 1
            try? saveStoreUnlocked(store)
        }
    }

    @discardableResult
    public func publishPackage(_ package: ModivPackage, isOfficial: Bool = false) throws -> (entry: MarketplaceEntry, audit: PackageAuditResult) {
        let audit = auditPackage(package)
        guard audit.passed else {
            throw ScriptSandboxError.securityViolation(audit.error ?? "보안 감사 실패")
        }
        let signedPkg = ModivPackage(
            manifest: package.manifest,
            scriptSource: package.scriptSource,
            wasmBase64: package.wasmBase64,
            sha256Hex: audit.sha256Hex,
            signatureHex: audit.signatureHex,
            publicKeyHex: audit.publicKeyHex,
            publishedAt: Date()
        )
        let entry = MarketplaceEntry(
            manifest: package.manifest,
            sha256Hex: audit.sha256Hex,
            signatureHex: audit.signatureHex,
            publicKeyHex: audit.publicKeyHex,
            publishedAt: signedPkg.publishedAt,
            downloads: 0,
            isOfficial: isOfficial,
            hasEmbeddedPackage: true
        )

        lock.lock()
        var store = try loadStoreUnlocked()
        store.entries.removeAll { $0.id == entry.id }
        store.entries.insert(entry, at: 0)
        store.packages[entry.id] = signedPkg
        try saveStoreUnlocked(store)
        lock.unlock()

        return (entry, audit)
    }

    public func exportModivPkg(_ package: ModivPackage, to url: URL) throws {
        _ = try ModuleSecurityGate.enforce(package, sandbox: sandbox)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(package)
        try data.write(to: url, options: .atomic)
    }

    public func importModivPkg(from url: URL) throws -> ModivPackage {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let pkg = try decoder.decode(ModivPackage.self, from: data)
        _ = try ModuleSecurityGate.enforce(pkg, sandbox: sandbox)
        return pkg
    }

    // MARK: - Remote Cloudflare Workers Registry API

    public func fetchRemoteEntries() async throws -> [MarketplaceEntry] {
        guard let base = remoteRegistryURL else { return try listEntries() }
        let url = base.appendingPathComponent("api/v1/plugins")
        let (data, resp) = try await session.data(from: url)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw VaultError.ioError("원격 마켓플레이스 목록 조회 실패 (HTTP \(http.statusCode))")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([MarketplaceEntry].self, from: data)
    }

    /// Download and assess a remote package without mutating the local registry.
    /// The caller must validate update identity and permissions before publishing it.
    public func fetchRemotePackage(pluginID: String) async throws -> ModivPackage {
        guard let base = remoteRegistryURL else {
            if let local = try fetchPackage(pluginID: pluginID) {
                return local
            }
            throw VaultError.ioError("원격 마켓플레이스 URL이 설정되어 있지 않습니다.")
        }
        let url = base.appendingPathComponent("api/v1/plugins/\(pluginID)")
        let (data, resp) = try await session.data(from: url)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw VaultError.ioError("원격 플러그인 다운로드 실패 (HTTP \(http.statusCode))")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // The caller validates identity, advertised digest and saved state before
        // any assessment that can execute the candidate.
        return try decoder.decode(ModivPackage.self, from: data)
    }

    /// Cache a candidate only after the host has validated and installed it.
    /// Re-running the security gate here would execute a paused script or repeat
    /// callbacks in an active module.
    func cacheValidatedUpdate(_ package: ModivPackage) throws {
        let entry = MarketplaceEntry(manifest: package.manifest, sha256Hex: package.sha256Hex,
            signatureHex: package.signatureHex, publicKeyHex: package.publicKeyHex,
            publishedAt: package.publishedAt, downloads: 0, isOfficial: false, hasEmbeddedPackage: true)
        lock.lock()
        defer { lock.unlock() }
        var store = try loadStoreUnlocked()
        store.entries.removeAll { $0.id == entry.id }
        store.entries.insert(entry, at: 0)
        store.packages[entry.id] = package
        try saveStoreUnlocked(store)
    }

    public func uploadRemotePackage(_ package: ModivPackage) async throws {
        guard let base = remoteRegistryURL else { return }
        let url = base.appendingPathComponent("api/v1/plugins")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        req.httpBody = try encoder.encode(package)
        let (_, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw VaultError.ioError("원격 마켓플레이스 업로드 실패 (HTTP \(http.statusCode))")
        }
    }
}

private extension Data {
    init?(hexString: String) {
        let clean = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count % 2 == 0 else { return nil }
        var bytes = Data(capacity: clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let b = UInt8(clean[idx..<next], radix: 16) else { return nil }
            bytes.append(b)
            idx = next
        }
        self = bytes
    }
}
