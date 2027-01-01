import Foundation
import Combine
import ModivBrokers

public enum PluginState: String, Codable, Sendable {
    case notInstalled
    case active
    case restricted
}

public enum FlagshipLifecycleEvent: String, Sendable, Equatable {
    case activate
    case suspend
    case teardown
}

public struct ModivSemVer: Comparable, Sendable, Equatable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public static func parse(_ raw: String) -> ModivSemVer {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "v", with: "", options: [.caseInsensitive, .anchored])
        let parts = cleaned.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        return ModivSemVer(
            major: parts.count > 0 ? parts[0] : 0,
            minor: parts.count > 1 ? parts[1] : 0,
            patch: parts.count > 2 ? parts[2] : 0
        )
    }

    public static func < (lhs: ModivSemVer, rhs: ModivSemVer) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

public struct ModuleUpdateInfo: Identifiable, Sendable, Equatable {
    public let id: String
    public let currentVersion: String
    public let latestVersion: String
    public let currentSHA256: String
    public let latestSHA256: String
    public let isRemote: Bool

    public init(
        id: String,
        currentVersion: String,
        latestVersion: String,
        currentSHA256: String,
        latestSHA256: String,
        isRemote: Bool = false
    ) {
        self.id = id
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.currentSHA256 = currentSHA256
        self.latestSHA256 = latestSHA256
        self.isRemote = isRemote
    }
}

public struct InstalledPluginRecord: Identifiable, Sendable, Equatable {
    public let manifest: ModivManifest
    public var state: PluginState
    public var installedSHA256: String
    public var lastMemoryBytes: UInt64
    public var lastFuelConsumed: UInt64
    public var lastLatencyMs: Double
    public var totalCalls: UInt64

    public var id: String { manifest.id }

    public init(
        manifest: ModivManifest,
        state: PluginState = .active,
        installedSHA256: String,
        lastMemoryBytes: UInt64 = 0,
        lastFuelConsumed: UInt64 = 0,
        lastLatencyMs: Double = 0,
        totalCalls: UInt64 = 0
    ) {
        self.manifest = manifest
        self.state = state
        self.installedSHA256 = installedSHA256
        self.lastMemoryBytes = lastMemoryBytes
        self.lastFuelConsumed = lastFuelConsumed
        self.lastLatencyMs = lastLatencyMs
        self.totalCalls = totalCalls
    }
}

public struct CommandPaletteItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let iconSymbol: String
    public let pluginID: String?
    public let actionID: String
    public let payload: [String: JSONValue]
    public let searchKeywords: [String]

    public init(
        id: String,
        title: String,
        subtitle: String,
        iconSymbol: String,
        pluginID: String? = nil,
        actionID: String,
        payload: [String: JSONValue] = [:],
        searchKeywords: [String] = []
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.iconSymbol = iconSymbol
        self.pluginID = pluginID
        self.actionID = actionID
        self.payload = payload
        self.searchKeywords = searchKeywords
    }
}

public struct VaultAuditSnapshot: Sendable, Equatable {
    public let rootPath: String
    public let totalBytes: UInt64
    public let pluginUsages: [VaultPluginUsage]
    public let userPreferencesPluginPlistCount: Int
    public let lastPurgeReport: PurgeAuditReport?

    public init(
        rootPath: String,
        totalBytes: UInt64,
        pluginUsages: [VaultPluginUsage],
        userPreferencesPluginPlistCount: Int,
        lastPurgeReport: PurgeAuditReport?
    ) {
        self.rootPath = rootPath
        self.totalBytes = totalBytes
        self.pluginUsages = pluginUsages
        self.userPreferencesPluginPlistCount = userPreferencesPluginPlistCount
        self.lastPurgeReport = lastPurgeReport
    }
}

@MainActor
public final class PluginHost: ObservableObject {
    @Published public private(set) var catalog: [ModivManifest] = FlagshipCatalog.all
    @Published public private(set) var marketplaceEntries: [MarketplaceEntry] = []
    @Published public private(set) var installedPlugins: [String: InstalledPluginRecord] = [:]
    @Published public private(set) var activeTrees: [String: UITree] = [:]
    @Published public private(set) var purePasteEnabled: Bool = true
    @Published public private(set) var activeMenuBarBadge: String = ""
    @Published public private(set) var pinnedMenuBarPluginIDs: [String] = []
    @Published public private(set) var favoritePluginIDs: Set<String> = []
    @Published public private(set) var availableUpdates: [String: ModuleUpdateInfo] = [:]
    @Published public private(set) var autoUpdateEnabled: Bool = false
    @Published public private(set) var lastUpdateCheckAt: Date?
    @Published public private(set) var lastPurgeReport: PurgeAuditReport?
    public private(set) var removalConflicts: [String] = []
    @Published public private(set) var lastError: String?
    @Published public private(set) var vaultAudit: VaultAuditSnapshot
    @Published public private(set) var telemetrySummary: HostTelemetrySummary
    @Published public var language: AppLanguage = .system

    public var resolvedLanguage: ResolvedLanguage {
        language.resolved()
    }

    public let vault: VaultStorage
    public let keychain: KeychainStoring
    public let purgeEngine: PurgeEngine
    public let bridge: WasmBridge
    public let scriptSandbox: ScriptSandbox
    public let multiplexer: Multiplexer
    public let marketplace: MarketplaceClient
    public let aiGenerator: AIPluginGenerator

    /// Host & Flagship lifecycle callbacks wired by the App/UI layer.
    public var onSystemToggle: ((String, Bool) -> Void)?
    public var onCopyToClipboard: ((String) -> Void)?
    public var onNotify: ((String, String) -> Void)?
    public var onPlaySound: ((String) -> Void)?
    public var onFlagshipLifecycle: ((_ pluginID: String, _ event: FlagshipLifecycleEvent) -> Void)?
    public var onFlagshipMenuBarSummary: ((_ pluginID: String) -> String?)?
    public var onFlagshipMemoryBytes: ((_ pluginID: String) -> UInt64?)?
    public var onFlagshipClipboardEvent: ((_ text: String, _ plainText: String?, _ sourceApp: String, _ pasteboardTypes: [String]) -> Void)?

    private var bundledSearchPaths: [URL]
    private var scriptSources: [String: String] = [:]
    private var scriptStates: [String: String] = [:]
    private var pendingStateWrites: [String: String] = [:]
    private var stateFlushWorkItem: DispatchWorkItem?
    private var menuBarTickCounter: Int = 0
    private var timerTickSaveCounter: Int = 0
    private var customLiveBadge: String = ""

    public init(
        vaultRootURL: URL? = nil,
        keychain: KeychainStoring = InMemoryKeychainVault(),
        bundledSearchPaths: [URL]? = nil,
        autoRestore: Bool = false,
        marketplaceSession: URLSession = .shared
    ) throws {
        self.vault = try VaultStorage(rootURL: vaultRootURL)
        self.keychain = keychain
        self.purgeEngine = PurgeEngine(vault: self.vault, keychain: keychain)
        self.bridge = try WasmBridge()
        self.scriptSandbox = ScriptSandbox()
        self.multiplexer = Multiplexer()
        let savedRemote = (try? self.vault.getKV(pluginID: "modiv.host", key: "remote_registry_url")).flatMap(URL.init(string:))
        self.marketplace = try MarketplaceClient(vaultRootURL: self.vault.rootURL, remoteRegistryURL: savedRemote, session: marketplaceSession)
        self.aiGenerator = AIPluginGenerator()
        self.bundledSearchPaths = bundledSearchPaths ?? PluginHost.defaultBundledSearchPaths()
        self.vaultAudit = VaultAuditSnapshot(
            rootPath: self.vault.rootURL.path,
            totalBytes: self.vault.totalVaultBytes(),
            pluginUsages: [],
            userPreferencesPluginPlistCount: self.vault.countPluginPlistsInUserPreferences(),
            lastPurgeReport: nil
        )
        self.telemetrySummary = ModuleTelemetry.collect(installed: [:], vault: self.vault)
        var conflicts = Set<String>()
        try self.purgeEngine.recoverPendingRemovals(onReplacement: { conflicts.insert($0) })
        removalConflicts = conflicts.sorted()

        if let savedLang = try? self.vault.getKV(pluginID: "modiv.host", key: "host.language"),
           let parsedLang = AppLanguage(rawValue: savedLang) {
            self.language = parsedLang
        }
        if let savedPure = try? self.vault.getKV(pluginID: OfficialCatalog.clipboardID, key: "pure_paste") {
            self.purePasteEnabled = (savedPure != "false")
        }
        if let savedPins = try? self.vault.getKV(pluginID: "modiv.host", key: "host.pinned_menubar_plugins"),
           !savedPins.isEmpty {
            let validPins = savedPins.split(separator: ",").map(String.init).filter { !FlagshipCatalog.retired48IDs.contains($0) }
            self.pinnedMenuBarPluginIDs = Array(validPins.prefix(3))
        }
        if let savedFavs = try? self.vault.getKV(pluginID: "modiv.host", key: "host.favorite_plugins"),
           !savedFavs.isEmpty {
            self.favoritePluginIDs = Set(savedFavs.split(separator: ",").map(String.init).filter { !FlagshipCatalog.retired48IDs.contains($0) })
        }
        if let savedAuto = try? self.vault.getKV(pluginID: "modiv.host", key: "host.consent_auto_update_v1") {
            self.autoUpdateEnabled = (savedAuto == "true")
        }
        self.marketplaceEntries = (try? self.marketplace.listEntries()) ?? []

        if autoRestore {
            restoreOrBootstrap()
        }
    }

    public static func defaultBundledSearchPaths() -> [URL] {
        var paths: [URL] = []
        if let resURL = Bundle.main.resourceURL {
            paths.append(resURL.appendingPathComponent("BundledPlugins", isDirectory: true))
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        paths.append(cwd.appendingPathComponent("Resources/BundledPlugins", isDirectory: true))
        paths.append(cwd.appendingPathComponent("rust/target/wasm32-unknown-unknown/release", isDirectory: true))
        return paths
    }

    public func locateBundledWasm(for pluginID: String) -> URL? {
        let fm = FileManager.default
        let underscoreName = pluginID.replacingOccurrences(of: ".", with: "_") + ".wasm"
        for base in bundledSearchPaths {
            let candidates = [
                base.appendingPathComponent("\(pluginID)/\(underscoreName)"),
                base.appendingPathComponent("\(pluginID)/plugin.wasm"),
                base.appendingPathComponent(underscoreName)
            ]
            for url in candidates where fm.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    // MARK: - Startup Restore, 48-Toy Auto-Migration & v4 Core 3 Bootstrap

    public func restoreOrBootstrap() {
        let fm = FileManager.default
        let retiredIDs = FlagshipCatalog.retired48IDs
        let modDirs = (try? fm.contentsOfDirectory(at: vault.modulesRootURL, includingPropertiesForKeys: nil)) ?? []
        var restoredAny = false
        var migratedTargets: Set<String> = []

        for dir in modDirs {
            let manifestURL = dir.appendingPathComponent("modiv.manifest.json")
            guard let mData = try? Data(contentsOf: manifestURL),
                  let manifest = try? JSONDecoder().decode(ModivManifest.self, from: mData) else { continue }

            // 1. 구 48종 토이(및 이전 폐기 ID)는 0-Byte 자동 소거 + 기능 이관 대상 기록
            if retiredIDs.contains(manifest.id) {
                if let targetID = FlagshipCatalog.migrationMap[manifest.id] {
                    migratedTargets.insert(targetID)
                }
                _ = try? purgePlugin(pluginID: manifest.id, backupBeforeDelete: false)
                continue
            }

            // 2. 공식 네이티브 플래그십 12종 (구 스크립트/WASM 버전으로 설치돼 있었더라도 네이티브 스튜디오로 승격 복원)
            if manifest.runtimeKind == .nativeFlagship || FlagshipCatalog.isFlagship(manifest.id) {
                let targetManifest = FlagshipCatalog.manifest(for: manifest.id) ?? manifest
                let priorStateRaw = try? vault.getKV(pluginID: manifest.id, key: "state")
                let state: PluginState = priorStateRaw == PluginState.active.rawValue ? .active : .restricted
                _ = try? installFlagship(manifest: targetManifest, recordDownload: false, restoringState: state)
                restoredAny = true
                continue
            }

            // 3. 서드파티/커스텀 WASI 플러그인 복원
            if manifest.runtimeKind == .wasm {
                let wasmURL = dir.appendingPathComponent("plugin.wasm")
                if fm.fileExists(atPath: wasmURL.path) {
                    let priorStateRaw = try? vault.getKV(pluginID: manifest.id, key: "state")
                    let state: PluginState = priorStateRaw == PluginState.active.rawValue ? .active : .restricted
                    _ = try? installWasmManifest(manifest, wasmURL: wasmURL, recordDownload: false, restoringState: state)
                    restoredAny = true
                }
                continue
            }

            // 4. 커스텀 AI / 커뮤니티 스크립트 플러그인 복원
            let priorScriptStateRaw = try? vault.getKV(pluginID: manifest.id, key: "state")
            // Restore the installed revision. Cached registry entries are not an
            // authorization to upgrade during startup; the update path validates them.
            let jsURL = dir.appendingPathComponent("plugin.js")
            if let src = try? String(contentsOf: jsURL, encoding: .utf8) {
                let pkg = ModivPackage(
                    manifest: manifest,
                    scriptSource: src,
                    sha256Hex: MarketplaceClient.sha256Hex(of: Data(src.utf8))
                )
                let state: PluginState = priorScriptStateRaw == PluginState.active.rawValue ? .active : .restricted
                _ = try? installPackage(pkg, recordDownload: false, restoringState: state)
                restoredAny = true
            }
        }

        // 5. 기능 이관 매핑 자동 설치 (menubar/transfer -> shelf, pomodoro -> meeting, sysinfo -> stats)
        for targetID in migratedTargets.sorted() where installedPlugins[targetID] == nil {
            if (try? installFromMarketplace(pluginID: targetID)) != nil {
                restoredAny = true
            }
        }

        // 6. 신규 설치 v4 부트스트랩: 유휴 RAM 25 MB SLA 준수 핵심 3종 (clipboard, stats, window)
        let bootstrappedV4 = (try? vault.getKV(pluginID: "modiv.host", key: "host.bootstrapped_v4")) == "true"
        if !restoredAny && !bootstrappedV4 {
            for id in FlagshipCatalog.defaultBootstrapIDs {
                _ = try? installFromMarketplace(pluginID: id)
            }
            try? vault.setKV(pluginID: "modiv.host", key: "host.bootstrapped_v4", value: "true")
        }

        DemandDrivenScheduler.shared.setMenuBarPinnedOwners(Set(pinnedMenuBarPluginIDs))
        refreshMenuBarBadge()
        refreshVaultAudit()
    }

    /// 상주 코어 데몬이 UI 프로세스의 모듈 설치/삭제/일시정지 및 설정 변경을 Vault에서 실시간 동기화한다.
    public func reloadInstalledStatesFromVault() {
        let fm = FileManager.default
        let modDirs = (try? fm.contentsOfDirectory(at: vault.modulesRootURL, includingPropertiesForKeys: nil)) ?? []
        var diskIDs = Set<String>()

        for dir in modDirs {
            let manifestURL = dir.appendingPathComponent("modiv.manifest.json")
            guard let mData = try? Data(contentsOf: manifestURL),
                  let manifest = try? JSONDecoder().decode(ModivManifest.self, from: mData) else { continue }
            let id = manifest.id
            let storedSHA = try? vault.getKV(pluginID: id, key: "installed_sha256")
            if let storedSHA, !storedSHA.isEmpty,
               dir.lastPathComponent != "\(id)@\(String(storedSHA.prefix(16)))" {
                continue
            }
            diskIDs.insert(id)
            let state: PluginState = (try? vault.getKV(pluginID: id, key: "state")) == PluginState.active.rawValue ? .active : .restricted
            let existing = installedPlugins[id]
            let needsInstall = existing == nil || existing?.manifest != manifest ||
                (storedSHA != nil && existing?.installedSHA256 != storedSHA)

            if needsInstall {
                do {
                    switch manifest.runtimeKind {
                    case .nativeFlagship:
                        _ = try installFlagship(manifest: FlagshipCatalog.manifest(for: id) ?? manifest,
                                                recordDownload: false, restoringState: state)
                    case .wasm:
                        _ = try installWasmManifest(manifest, wasmURL: dir.appendingPathComponent("plugin.wasm"),
                                                    recordDownload: false, restoringState: state)
                    case .script:
                        let source = try String(contentsOf: dir.appendingPathComponent("plugin.js"), encoding: .utf8)
                        let package = ModivPackage(manifest: manifest, scriptSource: source,
                                                   sha256Hex: MarketplaceClient.sha256Hex(of: Data(source.utf8)))
                        _ = try installPackage(package, recordDownload: false, restoringState: state)
                    }
                } catch {
                    // Failure is fail-closed. Never keep an old active runtime after a failed update.
                    suspendRuntimeForReload(pluginID: id)
                    lastError = error.localizedDescription
                }
            } else if existing?.state != state {
                if state == .restricted {
                    suspendRuntimeForReload(pluginID: id)
                } else {
                    // toggleRestrictedMode uses the production runtime activation path.
                    toggleRestrictedMode(pluginID: id)
                }
            } else if state == .active {
                // Grants can change even when the module lifecycle state does not.
                refreshBrokerSession(pluginID: id)
            }
        }

        for id in Array(installedPlugins.keys) where !diskIDs.contains(id) {
            suspendRuntimeForReload(pluginID: id)
            if installedPlugins[id]?.manifest.runtimeKind == .nativeFlagship {
                onFlagshipLifecycle?(id, .teardown)
            }
            scriptSources.removeValue(forKey: id)
            scriptStates.removeValue(forKey: id)
            pendingStateWrites.removeValue(forKey: id)
            installedPlugins.removeValue(forKey: id)
        }
    }

    private func suspendRuntimeForReload(pluginID: String) {
        guard let record = installedPlugins[pluginID], record.state == .active else { return }
        installedPlugins[pluginID]?.state = .restricted
        revokeBrokerSession(pluginID: pluginID)
        switch record.manifest.runtimeKind {
        case .nativeFlagship:
            onFlagshipLifecycle?(pluginID, .suspend)
            GlobalEventTapHub.shared.unregister(owner: pluginID)
            DemandDrivenScheduler.shared.unregister(owner: pluginID)
        case .wasm:
            try? bridge.unloadPlugin(pluginID: pluginID)
        case .script:
            scriptSandbox.evictCache(pluginID: pluginID)
        }
        activeTrees.removeValue(forKey: pluginID)
        multiplexer.unbindAll(for: pluginID)
    }

    /// Refresh the host-owned authorization generation after an active record is committed.
    /// Declarations limit the command set; they are not evidence of user consent.
    public func refreshBrokerSession(pluginID: String) {
        guard let record = installedPlugins[pluginID], record.state == .active else {
            revokeBrokerSession(pluginID: pluginID)
            return
        }
        let previous = NativeBrokerHub.shared.sessionID(for: pluginID)
        establishBrokerSession(manifest: record.manifest)
        if previous != NativeBrokerHub.shared.sessionID(for: pluginID) {
            scriptSandbox.evictCache(pluginID: pluginID)
        }
    }

    public func revokeBrokerSession(pluginID: String) {
        NativeBrokerHub.shared.revokeSession(moduleID: pluginID)
        scriptSandbox.evictCache(pluginID: pluginID)
    }

    /// User-approved operation names. Missing, malformed, or unreadable grants deny access.
    public func brokerGrants(pluginID: String) -> Set<String> {
        BrokerGrantStore(vault: vault).grants(moduleID: pluginID)
    }

    public func availableBrokerOperations(pluginID: String) -> Set<String> {
        guard let record = installedPlugins[pluginID] else { return [] }
        return ScriptSandbox.allowedBrokerCommands(for: record.manifest)
    }

    /// Call only after a user has reviewed the operations. A grant is limited to
    /// the currently installed manifest and is persisted before it takes effect.
    public func setBrokerGrants(pluginID: String, operations: Set<String>) throws {
        guard installedPlugins[pluginID] != nil,
              operations.isSubset(of: availableBrokerOperations(pluginID: pluginID)) else {
            throw VaultError.ioError("Unknown module or broker operation")
        }
        // Existing requests are drained before revocation is acknowledged.
        revokeBrokerSession(pluginID: pluginID)
        try BrokerGrantStore(vault: vault).save(moduleID: pluginID, operations: operations,
                                                 available: availableBrokerOperations(pluginID: pluginID))
        refreshBrokerSession(pluginID: pluginID)
    }

    private func establishBrokerSession(manifest: ModivManifest) {
        let allowed = ScriptSandbox.allowedBrokerCommands(for: manifest)
            .intersection(brokerGrants(pluginID: manifest.id))
        _ = NativeBrokerHub.shared.registerSession(
            moduleID: manifest.id, runtime: manifest.runtimeKind.rawValue,
            allowedCommands: allowed
        )
    }

    // MARK: - Language Switching (Instant Re-render, Zero Restart)

    public func setLanguage(_ newLanguage: AppLanguage) {
        language = newLanguage
        try? vault.setKV(pluginID: "modiv.host", key: "host.language", value: newLanguage.rawValue)
        let resolved = resolvedLanguage
        for (pluginID, rec) in installedPlugins where rec.state == .active {
            switch rec.manifest.runtimeKind {
            case .nativeFlagship:
                // SwiftUI 스튜디오 뷰는 ObservedObject 변경으로 즉시 리렌더
                break
            case .wasm:
                if let res = try? bridge.dispatchAction(
                    pluginID: pluginID,
                    actionID: "set_locale",
                    payload: ["lang": .string(resolved.rawValue)],
                    surface: .commandBar
                ) {
                    activeTrees[pluginID] = res.tree
                } else if let res = try? bridge.render(
                    pluginID: pluginID,
                    surface: .commandBar,
                    contextJSON: "{\"lang\":\"\(resolved.rawValue)\"}"
                ) {
                    activeTrees[pluginID] = res.tree
                }
            case .script:
                if let src = scriptSources[pluginID] {
                    let st = scriptStates[pluginID] ?? "{}"
                    if let rendered = try? scriptSandbox.render(
                        script: src,
                        manifest: rec.manifest,
                        stateJSON: st,
                        surface: .commandBar,
                        lang: resolved
                    ) {
                        activeTrees[pluginID] = rendered.tree
                    }
                }
            }
        }
        refreshMenuBarBadge()
    }

    // MARK: - Remote Registry & AI Keychain Settings

    public func saveRemoteRegistryURL(_ urlString: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        marketplace.remoteRegistryURL = trimmed.isEmpty ? nil : URL(string: trimmed)
        try? vault.setKV(pluginID: "modiv.host", key: "remote_registry_url", value: trimmed)
    }

    public func loadRemoteRegistryURL() -> String {
        (try? vault.getKV(pluginID: "modiv.host", key: "remote_registry_url")) ?? ""
    }

    public func saveAIAPIKey(_ key: String, providerKey: String) throws {
        try keychain.setSecret(Data(key.utf8), pluginID: "modiv.host.ai", key: providerKey)
    }

    public func loadAIAPIKey(providerKey: String) -> String {
        guard let data = try? keychain.getSecret(pluginID: "modiv.host.ai", key: providerKey) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Install (Native Flagship, WASI WASM & Custom Script)

    @discardableResult
    public func installFlagship(manifest: ModivManifest, recordDownload: Bool = true, restoringState: PluginState? = nil) throws -> InstalledPluginRecord {
        let pluginID = manifest.id
        try purgeEngine.requireResolvedRemoval(for: pluginID)
        guard manifest.isValid() else {
            throw VaultError.invalidPluginID(pluginID)
        }
        // Only code compiled into this executable can establish native identity.
        // A package's self-declared native manifest is not an authorization source.
        guard let nativeManifest = FlagshipCatalog.manifest(for: pluginID), manifest == nativeManifest else {
            throw VaultError.ioError("Native module identity does not match the built-in catalog")
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let manifestData = try encoder.encode(nativeManifest)
        let sha = MarketplaceClient.sha256Hex(of: manifestData)

        let preserveRestricted = restoringState.map { $0 != .active }
            ?? (installedPlugins[pluginID]?.state == .restricted)

        // 이전 버전 모듈 폴더가 있으면 새 버전 폴더로 교체(볼트 data/cache와 KV는 보존)
        if let oldDirs = try? vault.allModuleDirectories(for: pluginID) {
            for oldDir in oldDirs where oldDir.lastPathComponent != "\(pluginID)@\(String(sha.prefix(16)))" {
                try? FileManager.default.removeItem(at: oldDir)
            }
        }

        let modDir = try vault.moduleDirectory(pluginID: pluginID, sha256: sha)
        try FileManager.default.createDirectory(at: modDir, withIntermediateDirectories: true)
        try manifestData.write(to: modDir.appendingPathComponent("modiv.manifest.json"), options: .atomic)
        _ = try vault.ensurePluginVault(pluginID: pluginID)

        let targetState: PluginState = preserveRestricted ? .restricted : .active
        try vault.setKV(pluginID: pluginID, key: "installed_version", value: nativeManifest.version)
        try vault.setKV(pluginID: pluginID, key: "installed_sha256", value: sha)
        try vault.setKV(pluginID: pluginID, key: "state", value: targetState.rawValue)

        let memBytes = onFlagshipMemoryBytes?(pluginID) ?? 0

        let record = InstalledPluginRecord(
            manifest: nativeManifest,
            state: targetState,
            installedSHA256: sha,
            lastMemoryBytes: memBytes,
            lastFuelConsumed: 0,
            lastLatencyMs: 0.2,
            totalCalls: 1
        )
        let previousState = installedPlugins[pluginID]?.state
        installedPlugins[pluginID] = record
        refreshBrokerSession(pluginID: pluginID)
        if previousState != targetState {
            onFlagshipLifecycle?(pluginID, preserveRestricted ? .suspend : .activate)
        }
        activeTrees.removeValue(forKey: pluginID)
        availableUpdates.removeValue(forKey: pluginID)

        if targetState == .active { bindNativeHotkeys(pluginID) }
        if recordDownload {
            marketplace.recordInstallDownload(pluginID: pluginID)
            refreshMarketplace()
        }
        refreshVaultAudit()
        lastError = nil
        return record
    }

    @discardableResult
    public func installBundledPlugin(pluginID: String = OfficialCatalog.clipboardID, wasmURL: URL? = nil) throws -> InstalledPluginRecord {
        // 명시적 WASM 바이너리 경로가 전달된 경우(WasmSandboxTests 및 서드파티 WASI 실행)는 WASI 런타임으로 로드
        if let explicitWasmURL = wasmURL {
            let base = catalog.first(where: { $0.id == pluginID }) ?? FlagshipCatalog.clipboardManifest
            let wasmManifest = ModivManifest(
                id: base.id,
                name: base.name,
                subtitle: base.subtitle,
                version: base.version,
                author: base.author,
                category: base.category,
                tags: base.tags,
                downloads: base.downloads,
                runtimeKind: .wasm,
                signatureHex: base.signatureHex,
                publicKeyHex: base.publicKeyHex,
                iconSymbol: base.iconSymbol,
                phase: base.phase,
                bundledInstallable: true,
                sha256Pin: base.sha256Pin,
                capabilities: base.capabilities,
                networkPolicy: base.networkPolicy,
                resourceLimits: base.resourceLimits,
                surfaces: base.surfaces,
                preferences: base.preferences,
                scorecard: base.scorecard,
                replacesApps: base.replacesApps,
                annualSavingsUSD: base.annualSavingsUSD,
                replacesOSS: base.replacesOSS
            )
            return try installWasmManifest(wasmManifest, wasmURL: explicitWasmURL, recordDownload: true)
        }

        // 공식 네이티브 플래그십 12종은 즉시 .nativeFlagship으로 설치
        if let flagship = FlagshipCatalog.manifest(for: pluginID) {
            return try installFlagship(manifest: flagship)
        }

        guard let manifest = catalog.first(where: { $0.id == pluginID }) else {
            throw VaultError.invalidPluginID(pluginID)
        }
        guard let resolvedWasmURL = locateBundledWasm(for: pluginID) else {
            throw VaultError.ioError("번들 WASM 바이너리를 찾을 수 없습니다: \(pluginID)")
        }
        return try installWasmManifest(manifest, wasmURL: resolvedWasmURL, recordDownload: true)
    }

    private func installWasmManifest(_ manifest: ModivManifest, wasmURL: URL, recordDownload: Bool, restoringState: PluginState? = nil) throws -> InstalledPluginRecord {
        let pluginID = manifest.id
        try purgeEngine.requireResolvedRemoval(for: pluginID)
        let wasmData = try Data(contentsOf: wasmURL)
        let preserveRestricted = restoringState.map { $0 != .active } ?? (installedPlugins[pluginID]?.state == .restricted)
        let sha: String
        if preserveRestricted {
            sha = MarketplaceClient.sha256Hex(of: wasmData)
        } else {
            sha = try bridge.loadPlugin(manifest: manifest, wasmBytes: wasmData, expectedSHA256: nil)
        }

        // 이전 버전 모듈 폴더를 깨끗이 교체 (볼트 data/cache와 KV는 100% 보존)
        if let oldDirs = try? vault.allModuleDirectories(for: pluginID) {
            for oldDir in oldDirs where oldDir.lastPathComponent != "\(pluginID)@\(String(sha.prefix(16)))" {
                try? FileManager.default.removeItem(at: oldDir)
            }
        }

        let modDir = try vault.moduleDirectory(pluginID: pluginID, sha256: sha)
        try FileManager.default.createDirectory(at: modDir, withIntermediateDirectories: true)
        try wasmData.write(to: modDir.appendingPathComponent("plugin.wasm"), options: .atomic)
        let manifestData = try JSONEncoder().encode(manifest)
        try manifestData.write(to: modDir.appendingPathComponent("modiv.manifest.json"), options: .atomic)
        _ = try vault.ensurePluginVault(pluginID: pluginID)
        let targetState: PluginState = preserveRestricted ? .restricted : .active
        try vault.setKV(pluginID: pluginID, key: "installed_version", value: manifest.version)
        try vault.setKV(pluginID: pluginID, key: "installed_sha256", value: sha)
        try vault.setKV(pluginID: pluginID, key: "state", value: targetState.rawValue)

        if preserveRestricted {
            try? bridge.unloadPlugin(pluginID: pluginID)
            activeTrees.removeValue(forKey: pluginID)
            let record = InstalledPluginRecord(manifest: manifest, state: .restricted, installedSHA256: sha,
                                               lastMemoryBytes: 0, lastFuelConsumed: 0, lastLatencyMs: 0, totalCalls: 0)
            installedPlugins[pluginID] = record
            revokeBrokerSession(pluginID: pluginID)
            refreshVaultAudit()
            return record
        }

        if let savedData = try? vault.readVaultData(pluginID: pluginID, bucket: "data", relativePath: "state.json"),
           let savedStr = String(data: savedData, encoding: .utf8), !savedStr.isEmpty {
            _ = try? bridge.dispatchAction(pluginID: pluginID, actionID: "import_state", payload: ["state_json": .string(savedStr)], surface: .commandBar)
        }

        let renderResult = try bridge.render(pluginID: pluginID, surface: .commandBar)
        activeTrees[pluginID] = renderResult.tree

        let record = InstalledPluginRecord(
            manifest: manifest,
            state: targetState,
            installedSHA256: sha,
            lastMemoryBytes: renderResult.memoryBytes,
            lastFuelConsumed: renderResult.fuelConsumed,
            lastLatencyMs: renderResult.latencyMs,
            totalCalls: 1
        )
        installedPlugins[pluginID] = record
        refreshBrokerSession(pluginID: pluginID)
        bindSurfaceHotkey(pluginID)
        if recordDownload {
            marketplace.recordInstallDownload(pluginID: pluginID)
            refreshMarketplace()
        }
        refreshVaultAudit()
        lastError = nil
        return record
    }

    @discardableResult
    public func installPackage(_ package: ModivPackage, recordDownload: Bool = true, restoringState: PluginState? = nil) throws -> InstalledPluginRecord {
        let pluginID = package.manifest.id
        try purgeEngine.requireResolvedRemoval(for: pluginID)
        if package.manifest.runtimeKind == .nativeFlagship {
            return try installFlagship(manifest: package.manifest, recordDownload: recordDownload, restoringState: restoringState)
        }
        if package.manifest.runtimeKind == .wasm {
            guard let b64 = package.wasmBase64, let wasmData = Data(base64Encoded: b64) else {
                return try installBundledPlugin(pluginID: pluginID)
            }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(pluginID).wasm")
            try wasmData.write(to: tmp, options: .atomic)
            defer { try? FileManager.default.removeItem(at: tmp) }
            return try installWasmManifest(package.manifest, wasmURL: tmp, recordDownload: recordDownload, restoringState: restoringState)
        }

        guard let source = package.scriptSource else {
            throw ScriptSandboxError.invalidReturnFormat("스크립트 소스가 비어 있습니다: \(pluginID)")
        }
        // Security assessment executes script code. Revoke the old generation
        // before evaluating an update, then issue a new one only after assessment.
        revokeBrokerSession(pluginID: pluginID)
        var committedBrokerSession = false
        defer {
            if !committedBrokerSession {
                revokeBrokerSession(pluginID: pluginID)
                refreshBrokerSession(pluginID: pluginID)
            }
        }
        // 모든 커스텀·AI·외부 스크립트 설치 전 7단계 필수 보안 게이트 강제 통과
        let preserveRestricted = restoringState.map { $0 != .active } ?? (installedPlugins[pluginID]?.state == .restricted)
        // The security gate executes the script, so a paused package is assessed when resumed.
        let sha: String
        if preserveRestricted {
            sha = MarketplaceClient.sha256Hex(of: package.payloadData)
        } else {
            sha = try ModuleSecurityGate.enforce(package, sandbox: scriptSandbox).sha256Hex
        }

        // 이전 버전 모듈 폴더가 있으면 새 버전 폴더로 교체(볼트 data/cache와 KV는 100% 보존)
        if let oldDirs = try? vault.allModuleDirectories(for: pluginID) {
            for oldDir in oldDirs where oldDir.lastPathComponent != "\(pluginID)@\(String(sha.prefix(16)))" {
                try? FileManager.default.removeItem(at: oldDir)
            }
        }

        let modDir = try vault.moduleDirectory(pluginID: pluginID, sha256: sha)
        try FileManager.default.createDirectory(at: modDir, withIntermediateDirectories: true)
        try Data(source.utf8).write(to: modDir.appendingPathComponent("plugin.js"), options: .atomic)
        try JSONEncoder().encode(package.manifest).write(to: modDir.appendingPathComponent("modiv.manifest.json"), options: .atomic)
        _ = try vault.ensurePluginVault(pluginID: pluginID)
        let targetState: PluginState = preserveRestricted ? .restricted : .active
        try vault.setKV(pluginID: pluginID, key: "installed_version", value: package.manifest.version)
        try vault.setKV(pluginID: pluginID, key: "installed_sha256", value: sha)
        try vault.setKV(pluginID: pluginID, key: "state", value: targetState.rawValue)

        // 신규 스크립트 렌더 전에 이전 버전 JSContext 캐시를 반드시 먼저 비워 새 코드가 즉시 실행되도록 보장한다.
        scriptSandbox.evictCache(pluginID: pluginID)

        if preserveRestricted {
            scriptSources[pluginID] = source
            scriptStates.removeValue(forKey: pluginID)
            activeTrees.removeValue(forKey: pluginID)
            let record = InstalledPluginRecord(manifest: package.manifest, state: .restricted, installedSHA256: sha,
                                               lastMemoryBytes: 0, lastFuelConsumed: 0, lastLatencyMs: 0, totalCalls: 0)
            installedPlugins[pluginID] = record
            revokeBrokerSession(pluginID: pluginID)
            committedBrokerSession = true
            refreshVaultAudit()
            return record
        }

        establishBrokerSession(manifest: package.manifest)
        let restoredState: String
        if let saved = try? vault.readVaultData(pluginID: pluginID, bucket: "data", relativePath: "state.json"),
           let s = String(data: saved, encoding: .utf8), !s.isEmpty {
            restoredState = s
        } else {
            restoredState = try scriptSandbox.initialState(script: source, manifest: package.manifest, lang: resolvedLanguage, deadlineMs: max(package.manifest.resourceLimits.deadlineMs, 2_500))
            _ = try? vault.writeVaultData(Data(restoredState.utf8), pluginID: pluginID, bucket: "data", relativePath: "state.json")
        }

        let rendered = try scriptSandbox.render(script: source, manifest: package.manifest, stateJSON: restoredState, surface: .commandBar, lang: resolvedLanguage)
        scriptSources[pluginID] = source
        scriptStates[pluginID] = restoredState
        activeTrees[pluginID] = rendered.tree

        let record = InstalledPluginRecord(
            manifest: package.manifest,
            state: targetState,
            installedSHA256: sha,
            lastMemoryBytes: rendered.memoryBytes,
            lastFuelConsumed: 0,
            lastLatencyMs: rendered.latencyMs,
            totalCalls: 1
        )
        installedPlugins[pluginID] = record
        committedBrokerSession = true
        availableUpdates.removeValue(forKey: pluginID)
        if recordDownload {
            marketplace.recordInstallDownload(pluginID: pluginID)
            refreshMarketplace()
        }
        refreshVaultAudit()
        lastError = nil
        return record
    }

    @discardableResult
    public func installFromMarketplace(pluginID: String) throws -> InstalledPluginRecord {
        if let flagship = FlagshipCatalog.manifest(for: pluginID) {
            return try installFlagship(manifest: flagship)
        }
        if let pkg = try marketplace.fetchPackage(pluginID: pluginID) {
            return try installPackage(pkg)
        }
        return try installBundledPlugin(pluginID: pluginID)
    }

    @discardableResult
    public func publishToMarketplace(_ package: ModivPackage) throws -> (entry: MarketplaceEntry, audit: PackageAuditResult) {
        let res = try marketplace.publishPackage(package)
        marketplaceEntries = (try? marketplace.listEntries()) ?? marketplaceEntries
        return res
    }

    public func refreshMarketplace(query: String = "", category: String? = nil) {
        marketplaceEntries = (try? marketplace.listEntries(query: query, category: category)) ?? []
    }

    // MARK: - Lifecycle & 6-Step 0-Byte Purge

    private func bindSurfaceHotkey(_ pluginID: String) {
        multiplexer.registerHotkey(HotkeyBinding(pluginID: pluginID, shortcut: "cmd+shift+v", actionID: "open_surface"))
    }

    private func bindNativeHotkeys(_ pluginID: String) {
        if pluginID == FlagshipCatalog.clipboardID {
            bindSurfaceHotkey(pluginID)
        }
    }

    public func toggleRestrictedMode(pluginID: String) {
        guard var rec = installedPlugins[pluginID] else { return }
        let next: PluginState = rec.state == .active ? .restricted : .active
        if rec.manifest.runtimeKind == .nativeFlagship || next == .restricted {
            do {
                try persistPendingState(for: pluginID)
                try vault.setKV(pluginID: pluginID, key: "state", value: next.rawValue)
            }
            catch { lastError = error.localizedDescription; return }
        }
        if rec.state == .active {
            rec.state = .restricted
            installedPlugins[pluginID] = rec
            revokeBrokerSession(pluginID: pluginID)
            switch rec.manifest.runtimeKind {
            case .nativeFlagship:
                onFlagshipLifecycle?(pluginID, .suspend)
                GlobalEventTapHub.shared.unregister(owner: pluginID)
                DemandDrivenScheduler.shared.unregister(owner: pluginID)
            case .wasm:
                try? bridge.unloadPlugin(pluginID: pluginID)
            case .script:
                break
            }
            multiplexer.unbindAll(for: pluginID)
        } else {
            rec.state = .active
            switch rec.manifest.runtimeKind {
            case .nativeFlagship:
                installedPlugins[pluginID] = rec
                refreshBrokerSession(pluginID: pluginID)
                bindNativeHotkeys(pluginID)
                onFlagshipLifecycle?(pluginID, .activate)
            case .wasm:
                do {
                    let dirs = try vault.allModuleDirectories(for: pluginID)
                    guard let url = dirs.map({ $0.appendingPathComponent("plugin.wasm") }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
                        throw VaultError.ioError("Missing installed WASM: \(pluginID)")
                    }
                    _ = try installWasmManifest(rec.manifest, wasmURL: url, recordDownload: false, restoringState: .active)
                } catch {
                    try? vault.setKV(pluginID: pluginID, key: "state", value: PluginState.restricted.rawValue)
                    try? bridge.unloadPlugin(pluginID: pluginID)
                    lastError = error.localizedDescription
                }
                return
            case .script:
                do {
                    guard let source = scriptSources[pluginID] else { throw VaultError.ioError("Missing installed script: \(pluginID)") }
                    let package = ModivPackage(manifest: rec.manifest, scriptSource: source,
                                               sha256Hex: MarketplaceClient.sha256Hex(of: Data(source.utf8)))
                    _ = try installPackage(package, recordDownload: false, restoringState: .active)
                } catch {
                    try? vault.setKV(pluginID: pluginID, key: "state", value: PluginState.restricted.rawValue)
                    lastError = error.localizedDescription
                }
                return
            }
        }
        installedPlugins[pluginID] = rec
        refreshVaultAudit()
    }

    @discardableResult
    public func purgePlugin(pluginID: String, backupBeforeDelete: Bool = false, backupDestinationDir: URL? = nil, backupRecoverySecret: String? = nil) throws -> PurgeAuditReport {
        guard let lease = ProcessLease(vault.rootURL.appendingPathComponent("core_daemon.lock")) else {
            throw VaultError.ioError("Turn off the Core Engine and wait for it to stop before removing a module.")
        }
        defer { withExtendedLifetime(lease) {} }
        try purgeEngine.requireResolvedRemoval(for: pluginID)
        try persistPendingState(for: pluginID)
        var terminated = false
        var committed = false
        lastPurgeReport = nil
        do {
            let report = try purgeEngine.purge(
                pluginID: pluginID,
                backupBeforeDelete: backupBeforeDelete,
                backupDestinationDir: backupDestinationDir,
                backupRecoverySecret: backupRecoverySecret,
                terminateWorker: {
                    terminated = true
                    self.revokeBrokerSession(pluginID: pluginID)
                    self.onFlagshipLifecycle?(pluginID, .teardown)
                    GlobalEventTapHub.shared.unregister(owner: pluginID)
                    DemandDrivenScheduler.shared.unregister(owner: pluginID)
                    // WASM runs only on synchronous host calls. With dispatch
                    // stopped, retain the idle instance until the journal commits.
                    // Reloading from disk here loses transient guest state.
                },
                unbindMultiplexer: { self.multiplexer.unbindAll(for: pluginID) },
                onCommit: {
                    committed = true
                    try? self.bridge.unloadPlugin(pluginID: pluginID)
                    self.forgetRemovedModule(pluginID)
                }
            )
            lastPurgeReport = report
            refreshVaultAudit()
            lastError = nil
            return report
        } catch {
            if committed {
                refreshVaultAudit()
            } else if terminated, let rec = installedPlugins[pluginID], rec.state == .active {
                if error is PurgeFailure {
                    installedPlugins[pluginID]?.state = .restricted
                    try? bridge.unloadPlugin(pluginID: pluginID)
                } else {
                    refreshBrokerSession(pluginID: pluginID)
                    switch rec.manifest.runtimeKind {
                    case .nativeFlagship:
                        bindNativeHotkeys(pluginID)
                        onFlagshipLifecycle?(pluginID, .activate)
                    case .wasm:
                        bindSurfaceHotkey(pluginID)
                    case .script:
                        break // Source and state remain available until commit.
                    }
                }
            }
            throw error
        }
    }

    private func forgetRemovedModule(_ pluginID: String) {
        scriptSources.removeValue(forKey: pluginID)
        scriptStates.removeValue(forKey: pluginID)
        pendingStateWrites.removeValue(forKey: pluginID)
        installedPlugins.removeValue(forKey: pluginID)
        activeTrees.removeValue(forKey: pluginID)
        availableUpdates.removeValue(forKey: pluginID)
        if favoritePluginIDs.remove(pluginID) != nil {
            persistFavoritePlugins()
        }
        if pinnedMenuBarPluginIDs.contains(pluginID) {
            pinnedMenuBarPluginIDs.removeAll { $0 == pluginID }
            persistPinnedMenuBarPlugins()
            DemandDrivenScheduler.shared.setMenuBarPinnedOwners(Set(pinnedMenuBarPluginIDs))
            refreshMenuBarBadge()
        }
    }

    // MARK: - Events, Actions & Central Timer

    @discardableResult
    public func deliverClipboardEvent(
        text: String,
        plainText: String? = nil,
        sourceApp: String,
        pasteboardTypes: [String] = ["public.utf8-plain-text"],
        pluginID: String = OfficialCatalog.clipboardID,
        surface: SurfaceKind = .commandBar
    ) throws -> WasmRenderResult {
        guard var rec = installedPlugins[pluginID], rec.state == .active else {
            throw VaultError.ioError("플러그인이 활성 상태가 아닙니다: \(pluginID)")
        }
        if rec.manifest.runtimeKind == .nativeFlagship {
            onFlagshipClipboardEvent?(text, plainText, sourceApp, pasteboardTypes)
            rec.totalCalls += 1
            rec.lastMemoryBytes = onFlagshipMemoryBytes?(pluginID) ?? rec.lastMemoryBytes
            installedPlugins[pluginID] = rec
            return WasmRenderResult(
                tree: UITree(version: 1, surface: surface.rawValue, root: UINode(id: "native_root", type: .stack)),
                patch: [],
                fuelConsumed: 0,
                memoryBytes: rec.lastMemoryBytes,
                latencyMs: 0.1
            )
        }
        let result = try bridge.pushClipboardEvent(
            pluginID: pluginID,
            text: text,
            plainText: plainText,
            sourceApp: sourceApp,
            pasteboardTypes: pasteboardTypes,
            surface: surface
        )
        activeTrees[pluginID] = result.tree
        rec.lastMemoryBytes = result.memoryBytes
        rec.lastFuelConsumed = result.fuelConsumed
        rec.lastLatencyMs = result.latencyMs
        rec.totalCalls += 1
        installedPlugins[pluginID] = rec
        persistWasmClipboardState(pluginID: pluginID)
        refreshVaultAudit()
        return result
    }

    @discardableResult
    public func dispatchAction(
        pluginID: String = OfficialCatalog.clipboardID,
        actionID: String,
        payload: [String: JSONValue] = [:],
        surface: SurfaceKind = .commandBar
    ) throws -> WasmRenderResult {
        guard var rec = installedPlugins[pluginID], rec.state == .active else {
            throw VaultError.ioError("플러그인이 활성 상태가 아닙니다: \(pluginID)")
        }

        if rec.manifest.runtimeKind == .nativeFlagship {
            if actionID == "toggle_pure_paste" {
                purePasteEnabled.toggle()
                try? vault.setKV(pluginID: OfficialCatalog.clipboardID, key: "pure_paste", value: purePasteEnabled ? "true" : "false")
            }
            rec.totalCalls += 1
            rec.lastMemoryBytes = onFlagshipMemoryBytes?(pluginID) ?? rec.lastMemoryBytes
            installedPlugins[pluginID] = rec
            return WasmRenderResult(
                tree: UITree(version: 1, surface: surface.rawValue, root: UINode(id: "native_root", type: .stack)),
                patch: [],
                fuelConsumed: 0,
                memoryBytes: rec.lastMemoryBytes,
                latencyMs: 0.1
            )
        }

        if rec.manifest.runtimeKind == .script, let src = scriptSources[pluginID] {
            let curState = scriptStates[pluginID] ?? "{}"
            let actionRes = try scriptSandbox.handleAction(
                script: src,
                manifest: rec.manifest,
                stateJSON: curState,
                actionID: actionID,
                payload: payload,
                surface: surface,
                lang: resolvedLanguage,
                deadlineMs: max(rec.manifest.resourceLimits.deadlineMs, 2_500)
            )
            if actionID == "tick" {
                pendingStateWrites[pluginID] = actionRes.stateJSON
                timerTickSaveCounter += 1
                if timerTickSaveCounter % 15 == 0 {
                    scheduleStateWrite(pluginID: pluginID, stateJSON: actionRes.stateJSON)
                }
            } else if actionID.hasPrefix("set_") || actionID == "search" {
                scheduleStateWrite(pluginID: pluginID, stateJSON: actionRes.stateJSON)
            } else {
                // A rejected action must not displace an earlier accepted edit
                // or publish its state to the next retry.
                try persistScriptState(actionRes.stateJSON, for: pluginID)
            }
            scriptStates[pluginID] = actionRes.stateJSON
            if activeTrees[pluginID] != actionRes.tree {
                activeTrees[pluginID] = actionRes.tree
            }
            applyScriptEffects(actionRes.effects, pluginID: pluginID)
            if actionID != "tick" {
                rec.lastMemoryBytes = actionRes.memoryBytes
                rec.lastLatencyMs = actionRes.latencyMs
                rec.totalCalls += 1
                installedPlugins[pluginID] = rec
            }
            return WasmRenderResult(tree: actionRes.tree, patch: [], fuelConsumed: 0, memoryBytes: actionRes.memoryBytes, latencyMs: actionRes.latencyMs)
        }

        if actionID == "toggle_pure_paste" {
            purePasteEnabled.toggle()
            try? vault.setKV(pluginID: OfficialCatalog.clipboardID, key: "pure_paste", value: purePasteEnabled ? "true" : "false")
        }
        let result = try bridge.dispatchAction(pluginID: pluginID, actionID: actionID, payload: payload, surface: surface)
        activeTrees[pluginID] = result.tree
        rec.lastMemoryBytes = result.memoryBytes
        rec.lastFuelConsumed = result.fuelConsumed
        rec.lastLatencyMs = result.latencyMs
        rec.totalCalls += 1
        installedPlugins[pluginID] = rec
        if pluginID == OfficialCatalog.clipboardID {
            persistWasmClipboardState(pluginID: pluginID)
        }
        return result
    }

    public func togglePurePaste() {
        purePasteEnabled.toggle()
        try? vault.setKV(pluginID: OfficialCatalog.clipboardID, key: "pure_paste", value: purePasteEnabled ? "true" : "false")
        if let rec = installedPlugins[OfficialCatalog.clipboardID], rec.manifest.runtimeKind == .wasm {
            _ = try? bridge.dispatchAction(pluginID: OfficialCatalog.clipboardID, actionID: "toggle_pure_paste", payload: [:], surface: .commandBar)
        }
    }

    private func scheduleStateWrite(pluginID: String, stateJSON: String) {
        pendingStateWrites[pluginID] = stateJSON
        stateFlushWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.flushPendingStateWrites()
            }
        }
        stateFlushWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func persistPendingState(for id: String) throws {
        guard let json = pendingStateWrites[id] else { return }
        try persistScriptState(json, for: id)
    }

    private func persistScriptState(_ json: String, for id: String) throws {
        _ = try vault.writeVaultData(Data(json.utf8), pluginID: id, bucket: "data", relativePath: "state.json")
        pendingStateWrites.removeValue(forKey: id)
    }

    public func flushPendingStateWrites(for targetPluginID: String? = nil) {
        if targetPluginID == nil {
            stateFlushWorkItem?.cancel()
            stateFlushWorkItem = nil
        }
        let ids = targetPluginID.map { [$0] } ?? Array(pendingStateWrites.keys)
        for id in ids where installedPlugins[id] != nil {
            do { try persistPendingState(for: id) }
            catch { lastError = error.localizedDescription }
        }
    }

    // MARK: - Favorites & SemVer Auto-Update Manager

    public func isFavorite(_ pluginID: String) -> Bool {
        favoritePluginIDs.contains(pluginID)
    }

    public func toggleFavorite(pluginID: String) {
        if favoritePluginIDs.contains(pluginID) {
            favoritePluginIDs.remove(pluginID)
        } else {
            favoritePluginIDs.insert(pluginID)
        }
        persistFavoritePlugins()
    }

    private func persistFavoritePlugins() {
        try? vault.setKV(pluginID: "modiv.host", key: "host.favorite_plugins", value: Array(favoritePluginIDs).sorted().joined(separator: ","))
    }

    public var onAutomaticUpdateConsentChanged: (@MainActor (Bool) -> Void)?

    @discardableResult
    public func setAutoUpdateEnabled(_ enabled: Bool) -> Bool {
        do {
            try vault.setKV(pluginID: "modiv.host", key: "host.consent_auto_update_v1", value: enabled ? "true" : "false")
        } catch {
            autoUpdateEnabled = false
            onAutomaticUpdateConsentChanged?(false)
            return false
        }
        autoUpdateEnabled = enabled
        onAutomaticUpdateConsentChanged?(enabled)
        return true
    }

    @discardableResult
    public func checkForUpdates(includeRemote: Bool = true) async -> Int {
        var latestByID: [String: (version: String, sha: String, remote: Bool)] = [:]
        for entry in marketplaceEntries {
            latestByID[entry.id] = (entry.manifest.version, entry.sha256Hex, false)
        }
        if includeRemote, marketplace.remoteRegistryURL != nil,
           let remoteEntries = try? await marketplace.fetchRemoteEntries() {
            for entry in remoteEntries {
                let existing = latestByID[entry.id]
                if existing == nil || ModivSemVer.parse(entry.manifest.version) > ModivSemVer.parse(existing!.version) {
                    latestByID[entry.id] = (entry.manifest.version, entry.sha256Hex, true)
                }
            }
        }

        guard !Task.isCancelled else { return 0 }
        var found: [String: ModuleUpdateInfo] = [:]
        for (id, rec) in installedPlugins {
            guard let latest = latestByID[id] else { continue }
            let curVer = ModivSemVer.parse(rec.manifest.version)
            let newVer = ModivSemVer.parse(latest.version)
            let shaChanged = !latest.sha.isEmpty && !rec.installedSHA256.isEmpty && latest.sha != rec.installedSHA256
            if newVer > curVer || (newVer == curVer && shaChanged) {
                found[id] = ModuleUpdateInfo(
                    id: id,
                    currentVersion: rec.manifest.version,
                    latestVersion: latest.version,
                    currentSHA256: rec.installedSHA256,
                    latestSHA256: latest.sha,
                    isRemote: latest.remote
                )
            }
        }
        availableUpdates = found
        lastUpdateCheckAt = Date()
        return found.count
    }

    /// Compare the candidate to the installed module before touching the vault.
    /// These checks do not establish publisher identity for an unsigned package.
    nonisolated static func validateModuleUpdate(existing: ModivManifest, candidate: ModivManifest) throws {
        guard candidate.id == existing.id,
              candidate.runtimeKind == existing.runtimeKind,
              candidate.author == existing.author,
              candidate.publicKeyHex == existing.publicKeyHex else {
            throw ScriptSandboxError.securityViolation("Module update identity changed")
        }
        guard ModivSemVer.parse(candidate.version) >= ModivSemVer.parse(existing.version) else {
            throw ScriptSandboxError.securityViolation("Module downgrade blocked")
        }
        let added = Set(candidate.capabilities).subtracting(existing.capabilities)
        let previousNetwork = existing.networkPolicy
        let nextNetwork = candidate.networkPolicy
        let networkExpanded = (nextNetwork.allowOutbound && !previousNetwork.allowOutbound)
            || !Set(nextNetwork.allowedDomains).isSubset(of: Set(previousNetwork.allowedDomains))
            || (previousNetwork.blockPrivateRanges && !nextNetwork.blockPrivateRanges)
            || nextNetwork.maxResponseBytes > previousNetwork.maxResponseBytes
        guard added.isEmpty && !networkExpanded else {
            throw ScriptSandboxError.capabilityDenied("Module update requests additional permissions")
        }
    }

    @discardableResult
    public func updatePlugin(pluginID: String) throws -> InstalledPluginRecord {
        guard let existing = installedPlugins[pluginID] else {
            throw ScriptSandboxError.securityViolation("Module is not installed")
        }
        if let flagship = FlagshipCatalog.manifest(for: pluginID) {
            try Self.validateModuleUpdate(existing: existing.manifest, candidate: flagship)
            try persistPendingState(for: pluginID)
            return try installFlagship(manifest: flagship)
        }
        guard let package = try marketplace.fetchPackage(pluginID: pluginID) else {
            throw ScriptSandboxError.securityViolation("Update package is unavailable")
        }
        try Self.validateModuleUpdate(existing: existing.manifest, candidate: package.manifest)
        try persistPendingState(for: pluginID)
        return try installPackage(package)
    }

    @discardableResult
    public func updatePluginAsync(pluginID: String) async throws -> InstalledPluginRecord {
        try Task.checkCancellation()
        guard let updateInfo = availableUpdates[pluginID], updateInfo.isRemote else {
            return try updatePlugin(pluginID: pluginID)
        }
        guard let existing = installedPlugins[pluginID], marketplace.remoteRegistryURL != nil else {
            throw ScriptSandboxError.securityViolation("Module or remote registry is unavailable")
        }
        let package = try await marketplace.fetchRemotePackage(pluginID: pluginID)
        try Task.checkCancellation()
        guard let current = installedPlugins[pluginID],
              current.manifest == existing.manifest,
              current.installedSHA256 == existing.installedSHA256,
              let pending = availableUpdates[pluginID], pending.isRemote,
              pending.latestVersion == updateInfo.latestVersion,
              pending.latestSHA256 == updateInfo.latestSHA256 else {
            throw ScriptSandboxError.securityViolation("Module changed while the update was downloading")
        }
        try Self.validateModuleUpdate(existing: current.manifest, candidate: package.manifest)
        guard package.manifest.version == updateInfo.latestVersion,
              package.sha256Hex.lowercased() == updateInfo.latestSHA256.lowercased(),
              MarketplaceClient.sha256Hex(of: package.payloadData).lowercased() == updateInfo.latestSHA256.lowercased() else {
            throw ScriptSandboxError.securityViolation("Remote module differs from advertised update")
        }
        try persistPendingState(for: pluginID)
        let record = try installPackage(package, recordDownload: false)
        try marketplace.cacheValidatedUpdate(package)
        refreshMarketplace()
        availableUpdates.removeValue(forKey: pluginID)
        return record
    }

    @discardableResult
    public func updateAllPlugins() -> Int {
        let targets = Array(availableUpdates.keys)
        var count = 0
        for id in targets {
            if (try? updatePlugin(pluginID: id)) != nil {
                count += 1
            }
        }
        return count
    }

    @discardableResult
    public func updateAllPluginsAsync() async -> Int {
        let targets = Array(availableUpdates.keys)
        var count = 0
        for id in targets {
            guard !Task.isCancelled else { break }
            if (try? await updatePluginAsync(pluginID: id)) != nil {
                count += 1
            }
        }
        return count
    }

    private func persistWasmClipboardState(pluginID: String) {
        if let exp = try? bridge.dispatchAction(pluginID: pluginID, actionID: "export_state", payload: [:], surface: .commandBar),
           let encoded = try? JSONEncoder().encode(exp.tree) {
            _ = try? vault.writeVaultData(encoded, pluginID: pluginID, bucket: "data", relativePath: "state.json")
        }
    }

    // MARK: - Menu Bar Pinning & Live Summary

    public func isPinnedToMenuBar(_ pluginID: String) -> Bool {
        pinnedMenuBarPluginIDs.contains(pluginID)
    }

    public func toggleMenuBarPin(pluginID: String) {
        if let idx = pinnedMenuBarPluginIDs.firstIndex(of: pluginID) {
            pinnedMenuBarPluginIDs.remove(at: idx)
        } else {
            if pinnedMenuBarPluginIDs.count >= 3 {
                pinnedMenuBarPluginIDs.removeFirst()
            }
            pinnedMenuBarPluginIDs.append(pluginID)
        }
        persistPinnedMenuBarPlugins()
        DemandDrivenScheduler.shared.setMenuBarPinnedOwners(Set(pinnedMenuBarPluginIDs))
        refreshMenuBarBadge()
    }

    private func persistPinnedMenuBarPlugins() {
        try? vault.setKV(pluginID: "modiv.host", key: "host.pinned_menubar_plugins", value: pinnedMenuBarPluginIDs.joined(separator: ","))
    }

    public func refreshMenuBarBadge() {
        var parts: [String] = []
        let hub = NativeBrokerHub.shared

        if !customLiveBadge.isEmpty {
            parts.append(customLiveBadge)
        }

        for id in pinnedMenuBarPluginIDs {
            guard let rec = installedPlugins[id], rec.state == .active else { continue }

            // 1순위: 네이티브 플래그십 스튜디오 실시간 요약 콜백
            if rec.manifest.runtimeKind == .nativeFlagship,
               let custom = onFlagshipMenuBarSummary?(id)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !custom.isEmpty {
                parts.append(custom)
                continue
            }

            // 2순위: 경량 브로커 폴백 요약
            switch id {
            case FlagshipCatalog.statsID:
                let snap = hub.telemetry.lightSnapshot()
                parts.append(String(format: "CPU %.0f%% %.0fG", snap.cpuPercent, snap.memoryUsedGB))
            case FlagshipCatalog.powerID:
                let p = hub.power.snapshot()
                parts.append(p.hasBattery ? "\(p.percentage)%\(p.isCharging ? "+" : "")" : (p.keepAwakeActive ? "Awake" : "AC"))
            case FlagshipCatalog.audioID:
                let muted = hub.audio.isOutputMuted()
                let vol = Int((hub.audio.outputVolume() * 100).rounded())
                parts.append(muted ? "Mute" : "Vol \(vol)%")
            case FlagshipCatalog.inputID:
                let cur = hub.input.execute(command: "input.snapshot", arguments: [:])["current_name"] as? String ?? "EN"
                parts.append(String(cur.prefix(4)))
            case FlagshipCatalog.clipboardID:
                parts.append(purePasteEnabled ? "Clip Plain" : "Clip")
            case FlagshipCatalog.captureID:
                parts.append("OCR")
            case FlagshipCatalog.cleanerID:
                let snap = hub.telemetry.lightSnapshot()
                parts.append(String(format: "Free %.0fG", snap.diskFreeGB))
            case FlagshipCatalog.displayID:
                parts.append("Disp")
            case FlagshipCatalog.shelfID:
                parts.append("Shelf")
            case FlagshipCatalog.windowID:
                parts.append("Win")
            case FlagshipCatalog.meetingID:
                parts.append("Meet")
            case FlagshipCatalog.devportsID:
                parts.append("Port")
            default:
                let meta = L10n.localizedModuleMeta(id: id, lang: resolvedLanguage, fallback: rec.manifest)
                parts.append(String(meta.name.prefix(6)))
            }
        }
        let nextBadge = String(parts.prefix(3).joined(separator: " · ").prefix(24))
        if nextBadge != activeMenuBarBadge {
            activeMenuBarBadge = nextBadge
        }
    }

    public func tickTimers() {
        for (pluginID, rec) in installedPlugins where rec.state == .active && rec.manifest.runtimeKind == .script && rec.manifest.capabilities.contains(.schedulerCron) {
            if let raw = scriptStates[pluginID], raw.contains("\"running\":false") || raw.contains("\"running\": false") {
                continue
            }
            _ = try? dispatchAction(pluginID: pluginID, actionID: "tick", payload: [:], surface: .menubarPill)
        }
        guard !pinnedMenuBarPluginIDs.isEmpty || !customLiveBadge.isEmpty else { return }
        menuBarTickCounter += 1
        if menuBarTickCounter % 2 == 0 {
            refreshMenuBarBadge()
        }
    }

    private func applyScriptEffects(_ effects: [ScriptEffect], pluginID: String) {
        for eff in effects {
            switch eff.kind {
            case "copy_clipboard":
                guard let text = eff.text, let callback = onCopyToClipboard,
                      NativeBrokerHub.shared.performHostEffect(moduleID: pluginID, command: "effect.copy_clipboard", action: { callback(text) }) else {
                    lastError = "Clipboard effect denied or unavailable"
                    continue
                }
            case "system_toggle":
                guard let key = eff.key, let callback = onSystemToggle,
                      NativeBrokerHub.shared.performHostEffect(moduleID: pluginID, command: "effect.system_toggle", action: { callback(key, eff.value == "true") }) else {
                    lastError = "System effect denied or unavailable"
                    continue
                }
            case "set_badge":
                customLiveBadge = eff.badge ?? ""
                refreshMenuBarBadge()
            case "play_sound":
                onPlaySound?(eff.value ?? "Glass")
            case "notify":
                onNotify?(eff.title ?? "Modiv", eff.message ?? "")
            default:
                break
            }
        }
    }

    public func commandPaletteItems(query: String = "") -> [CommandPaletteItem] {
        let lang = resolvedLanguage
        let purePasteKey = purePasteEnabled ? "shell.cmd.pure_paste_disable" : "shell.cmd.pure_paste_enable"
        var items: [CommandPaletteItem] = [
            CommandPaletteItem(
                id: "host.toggle_pure_paste",
                title: L10n.t(purePasteKey, lang: lang),
                subtitle: L10n.t("shell.cmd.pure_paste_sub", lang: lang),
                iconSymbol: "doc.plaintext",
                pluginID: OfficialCatalog.clipboardID,
                actionID: "toggle_pure_paste",
                searchKeywords: [
                    L10n.t(purePasteKey, lang: .ko),
                    L10n.t(purePasteKey, lang: .en),
                    L10n.t("shell.cmd.pure_paste_sub", lang: .ko),
                    L10n.t("shell.cmd.pure_paste_sub", lang: .en)
                ]
            ),
            CommandPaletteItem(
                id: "host.toggle_dark_mode",
                title: L10n.t("shell.cmd.dark_mode", lang: lang),
                subtitle: L10n.t("shell.cmd.dark_mode_sub", lang: lang),
                iconSymbol: "circle.lefthalf.filled",
                actionID: "toggle_dark_mode",
                searchKeywords: [
                    L10n.t("shell.cmd.dark_mode", lang: .ko),
                    L10n.t("shell.cmd.dark_mode", lang: .en),
                    L10n.t("shell.cmd.dark_mode_sub", lang: .ko),
                    L10n.t("shell.cmd.dark_mode_sub", lang: .en)
                ]
            ),
            CommandPaletteItem(
                id: "host.toggle_keep_awake",
                title: L10n.t("shell.cmd.keep_awake", lang: lang),
                subtitle: L10n.t("shell.cmd.keep_awake_sub", lang: lang),
                iconSymbol: "cup.and.saucer.fill",
                actionID: "toggle_keep_awake",
                searchKeywords: [
                    L10n.t("shell.cmd.keep_awake", lang: .ko),
                    L10n.t("shell.cmd.keep_awake", lang: .en),
                    L10n.t("shell.cmd.keep_awake_sub", lang: .ko),
                    L10n.t("shell.cmd.keep_awake_sub", lang: .en)
                ]
            ),
            CommandPaletteItem(
                id: "host.toggle_hide_desktop",
                title: L10n.t("shell.cmd.hide_desktop", lang: lang),
                subtitle: L10n.t("shell.cmd.hide_desktop_sub", lang: lang),
                iconSymbol: "eye.slash",
                actionID: "toggle_hide_desktop",
                searchKeywords: [
                    L10n.t("shell.cmd.hide_desktop", lang: .ko),
                    L10n.t("shell.cmd.hide_desktop", lang: .en),
                    L10n.t("shell.cmd.hide_desktop_sub", lang: .ko),
                    L10n.t("shell.cmd.hide_desktop_sub", lang: .en)
                ]
            ),
            CommandPaletteItem(
                id: "host.audit_vault",
                title: L10n.t("shell.cmd.audit_vault", lang: lang),
                subtitle: L10n.t("shell.cmd.audit_vault_sub", lang: lang),
                iconSymbol: "checkmark.shield",
                actionID: "refresh_vault_audit",
                searchKeywords: [
                    L10n.t("shell.cmd.audit_vault", lang: .ko),
                    L10n.t("shell.cmd.audit_vault", lang: .en),
                    L10n.t("shell.cmd.audit_vault_sub", lang: .ko),
                    L10n.t("shell.cmd.audit_vault_sub", lang: .en)
                ]
            )
        ]

        for rec in installedPlugins.values.sorted(by: { $0.manifest.name < $1.manifest.name }) {
            let meta = L10n.localizedModuleMeta(id: rec.id, lang: lang, fallback: rec.manifest)
            let koMeta = L10n.localizedModuleMeta(id: rec.id, lang: .ko, fallback: rec.manifest)
            let enMeta = L10n.localizedModuleMeta(id: rec.id, lang: .en, fallback: rec.manifest)
            items.append(CommandPaletteItem(
                id: "open.\(rec.id)",
                title: L10n.tf("shell.cmd.open_plugin_fmt", lang: lang, meta.name),
                subtitle: meta.subtitle,
                iconSymbol: rec.manifest.iconSymbol,
                pluginID: rec.id,
                actionID: "open_plugin",
                searchKeywords: [
                    L10n.tf("shell.cmd.open_plugin_fmt", lang: .ko, koMeta.name),
                    L10n.tf("shell.cmd.open_plugin_fmt", lang: .en, enMeta.name),
                    koMeta.subtitle,
                    enMeta.subtitle
                ]
            ))
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return items }
        return items.filter {
            $0.title.lowercased().contains(trimmed)
                || $0.subtitle.lowercased().contains(trimmed)
                || ($0.pluginID?.lowercased().contains(trimmed) ?? false)
                || $0.searchKeywords.contains(where: { $0.lowercased().contains(trimmed) })
        }
    }

    /// 커스텀·AI 모듈 설치/배포 직전 UI에서 호출하는 7단계 필수 보안 게이트 평가.
    public func runSecurityGate(for package: ModivPackage) -> SecurityGateReport {
        ModuleSecurityGate.evaluate(package, sandbox: scriptSandbox)
    }

    /// 창 닫힘·메모리 압박·사용자 최적화 버튼 호출 시 미사용 캐시와 SQLite 메모리를 즉시 반환한다.
    public func reclaimIdleMemory() {
        flushPendingStateWrites()
        scriptSandbox.evictCache()
        vault.reclaimMemory()
        NativeBrokerHub.shared.telemetry.resetHistories()
        NativeBrokerHub.shared.devOps.invalidatePortCache()
        refreshVaultAudit()
    }

    public func refreshVaultAudit() {
        // 네이티브 플래그십 스튜디오 실측 메모리 최신화
        var updatedRecords = installedPlugins
        var recordsChanged = false
        for (id, rec) in installedPlugins where rec.manifest.runtimeKind == .nativeFlagship {
            if let liveMem = onFlagshipMemoryBytes?(id), liveMem != rec.lastMemoryBytes {
                var copy = rec
                copy.lastMemoryBytes = liveMem
                updatedRecords[id] = copy
                recordsChanged = true
            }
        }
        if recordsChanged {
            installedPlugins = updatedRecords
        }

        let usages: [VaultPluginUsage] = installedPlugins.keys.sorted().compactMap { try? vault.usage(for: $0) }
        let nextAudit = VaultAuditSnapshot(
            rootPath: vault.rootURL.path,
            totalBytes: vault.totalVaultBytes(),
            pluginUsages: usages,
            userPreferencesPluginPlistCount: vault.countPluginPlistsInUserPreferences(),
            lastPurgeReport: lastPurgeReport
        )
        if nextAudit != vaultAudit {
            vaultAudit = nextAudit
        }
        let nextSummary = ModuleTelemetry.collect(installed: installedPlugins, vault: vault)
        if nextSummary != telemetrySummary {
            telemetrySummary = nextSummary
        }
    }
}
