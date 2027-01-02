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
    @Published public var autoUpdateEnabled: Bool = true
    @Published public private(set) var lastUpdateCheckAt: Date?
    @Published public private(set) var lastPurgeReport: PurgeAuditReport?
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
        if let savedAuto = try? self.vault.getKV(pluginID: "modiv.host", key: "host.auto_update") {
            self.autoUpdateEnabled = (savedAuto != "false")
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
                _ = try? registerFlagship(manifest: targetManifest, recordDownload: false, restoring: true)
                restoredAny = true
                continue
            }

            // 3. 서드파티/커스텀 WASI 플러그인 복원
            if manifest.runtimeKind == .wasm {
                let wasmURL = dir.appendingPathComponent("plugin.wasm")
                if fm.fileExists(atPath: wasmURL.path) {
                    let priorStateRaw = try? vault.getKV(pluginID: manifest.id, key: "state")
                    _ = try? installWasmManifest(manifest, wasmURL: wasmURL, recordDownload: false)
                    if priorStateRaw == PluginState.restricted.rawValue {
                        toggleRestrictedMode(pluginID: manifest.id)
                    }
                    restoredAny = true
                }
                continue
            }

            // 4. 커스텀 AI / 커뮤니티 스크립트 플러그인 복원
            let priorScriptStateRaw = try? vault.getKV(pluginID: manifest.id, key: "state")
            if autoUpdateEnabled,
               let latestPkg = try? marketplace.fetchPackage(pluginID: manifest.id),
               latestPkg.scriptSource != nil {
                _ = try? installPackage(latestPkg, recordDownload: false)
                if priorScriptStateRaw == PluginState.restricted.rawValue {
                    toggleRestrictedMode(pluginID: manifest.id)
                }
                restoredAny = true
                continue
            }
            let jsURL = dir.appendingPathComponent("plugin.js")
            if let src = try? String(contentsOf: jsURL, encoding: .utf8) {
                let pkg = ModivPackage(
                    manifest: manifest,
                    scriptSource: src,
                    sha256Hex: MarketplaceClient.sha256Hex(of: Data(src.utf8))
                )
                _ = try? installPackage(pkg, recordDownload: false)
                if priorScriptStateRaw == PluginState.restricted.rawValue {
                    toggleRestrictedMode(pluginID: manifest.id)
                }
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
    public func reloadInstalledStatesFromVault(refreshing pluginID: String? = nil) {
        // A settings notification can arrive after the UI has paused the module.
        if let pluginID, installedPlugins[pluginID]?.manifest.runtimeKind == .nativeFlagship {
            syncFlagship(pluginID, refreshSettings: true)
            return
        }
        let fm = FileManager.default
        let modDirs = (try? fm.contentsOfDirectory(at: vault.modulesRootURL, includingPropertiesForKeys: nil)) ?? []
        var diskIDs = Set<String>()

        for dir in modDirs {
            let manifestURL = dir.appendingPathComponent("modiv.manifest.json")
            guard let mData = try? Data(contentsOf: manifestURL),
                  let manifest = try? JSONDecoder().decode(ModivManifest.self, from: mData) else { continue }
            diskIDs.insert(manifest.id)

            if manifest.runtimeKind == .nativeFlagship || FlagshipCatalog.isFlagship(manifest.id) {
                if installedPlugins[manifest.id] == nil {
                    let target = FlagshipCatalog.manifest(for: manifest.id) ?? manifest
                    _ = try? registerFlagship(manifest: target, recordDownload: false, restoring: true)
                } else {
                    syncFlagship(manifest.id)
                }
            }
        }

        // UI에서 삭제(0-Byte Purge)된 모듈은 코어 데몬에서도 즉시 teardown
        for existingID in Array(installedPlugins.keys) where !diskIDs.contains(existingID) {
            onFlagshipLifecycle?(existingID, .teardown)
            if installedPlugins[existingID]?.manifest.runtimeKind == .nativeFlagship {
                multiplexer.unbindAll(for: existingID)
            }
            installedPlugins.removeValue(forKey: existingID)
        }
    }

    private func savedFlagshipState(_ id: String) -> PluginState {
        (try? vault.getKV(pluginID: id, key: "state")) == PluginState.active.rawValue ? .active : .restricted
    }

    private func syncFlagship(_ id: String, refreshSettings: Bool = false) {
        let state = savedFlagshipState(id)
        guard installedPlugins[id]?.state != state else {
            // Active studios reload their preferences through activate(host:).
            if refreshSettings && state == .active { onFlagshipLifecycle?(id, .activate) }
            return
        }
        installedPlugins[id]?.state = state
        applyFlagshipState(id, state)
    }

    private func applyFlagshipState(_ id: String, _ state: PluginState) {
        if state == .active {
            if id == FlagshipCatalog.clipboardID {
                multiplexer.registerHotkey(HotkeyBinding(pluginID: id, shortcut: "cmd+shift+v", actionID: "open_surface"))
            }
            onFlagshipLifecycle?(id, .activate)
        } else {
            onFlagshipLifecycle?(id, .suspend)
            GlobalEventTapHub.shared.unregister(owner: id)
            DemandDrivenScheduler.shared.unregister(owner: id)
            multiplexer.unbindAll(for: id)
        }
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
    public func installFlagship(manifest: ModivManifest, recordDownload: Bool = true) throws -> InstalledPluginRecord {
        try registerFlagship(manifest: manifest, recordDownload: recordDownload, restoring: false)
    }

    private func registerFlagship(manifest: ModivManifest, recordDownload: Bool, restoring: Bool) throws -> InstalledPluginRecord {
        let pluginID = manifest.id
        guard manifest.isValid() else {
            throw VaultError.invalidPluginID(pluginID)
        }
        let nativeManifest: ModivManifest
        if manifest.runtimeKind == .nativeFlagship {
            nativeManifest = manifest
        } else {
            nativeManifest = ModivManifest(
                id: manifest.id,
                name: manifest.name,
                subtitle: manifest.subtitle,
                version: manifest.version,
                author: manifest.author,
                category: manifest.category,
                tags: manifest.tags,
                downloads: manifest.downloads,
                runtimeKind: .nativeFlagship,
                signatureHex: manifest.signatureHex,
                publicKeyHex: manifest.publicKeyHex,
                iconSymbol: manifest.iconSymbol,
                phase: manifest.phase,
                bundledInstallable: true,
                sha256Pin: manifest.sha256Pin,
                capabilities: manifest.capabilities,
                networkPolicy: manifest.networkPolicy,
                resourceLimits: manifest.resourceLimits,
                surfaces: manifest.surfaces,
                preferences: manifest.preferences,
                scorecard: manifest.scorecard,
                replacesApps: manifest.replacesApps,
                annualSavingsUSD: manifest.annualSavingsUSD,
                replacesOSS: manifest.replacesOSS
            )
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let manifestData = try encoder.encode(nativeManifest)
        let sha = MarketplaceClient.sha256Hex(of: manifestData)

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

        try vault.setKV(pluginID: pluginID, key: "installed_version", value: nativeManifest.version)
        try vault.setKV(pluginID: pluginID, key: "installed_sha256", value: sha)
        let previous = installedPlugins[pluginID]?.state
        // Only a new installation defaults to active. Restore never writes back a stale decision.
        let freshInstall = !restoring && previous == nil
        let targetState: PluginState = freshInstall ? .active : savedFlagshipState(pluginID)
        if freshInstall { try vault.setKV(pluginID: pluginID, key: "state", value: targetState.rawValue) }

        var record = InstalledPluginRecord(
            manifest: nativeManifest,
            state: targetState,
            installedSHA256: sha,
            lastFuelConsumed: 0,
            lastLatencyMs: 0.2,
            totalCalls: 1
        )
        installedPlugins[pluginID] = record
        activeTrees.removeValue(forKey: pluginID)
        availableUpdates.removeValue(forKey: pluginID)
        if (previous ?? .restricted) != targetState {
            applyFlagshipState(pluginID, targetState)
        }
        if targetState == .active, let bytes = onFlagshipMemoryBytes?(pluginID) {
            record.lastMemoryBytes = bytes
            installedPlugins[pluginID]?.lastMemoryBytes = bytes
        }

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

    private func installWasmManifest(_ manifest: ModivManifest, wasmURL: URL, recordDownload: Bool) throws -> InstalledPluginRecord {
        let pluginID = manifest.id
        let wasmData = try Data(contentsOf: wasmURL)
        let preserveRestricted = (installedPlugins[pluginID]?.state == .restricted)
        let sha = try bridge.loadPlugin(manifest: manifest, wasmBytes: wasmData, expectedSHA256: nil)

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
        multiplexer.registerHotkey(HotkeyBinding(pluginID: pluginID, shortcut: "cmd+shift+v", actionID: "open_surface"))
        if recordDownload {
            marketplace.recordInstallDownload(pluginID: pluginID)
            refreshMarketplace()
        }
        refreshVaultAudit()
        lastError = nil
        return record
    }

    @discardableResult
    public func installPackage(_ package: ModivPackage, recordDownload: Bool = true) throws -> InstalledPluginRecord {
        let pluginID = package.manifest.id
        if package.manifest.runtimeKind == .nativeFlagship {
            return try installFlagship(manifest: package.manifest, recordDownload: recordDownload)
        }
        if package.manifest.runtimeKind == .wasm {
            guard let b64 = package.wasmBase64, let wasmData = Data(base64Encoded: b64) else {
                return try installBundledPlugin(pluginID: pluginID)
            }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(pluginID).wasm")
            try wasmData.write(to: tmp, options: .atomic)
            defer { try? FileManager.default.removeItem(at: tmp) }
            return try installWasmManifest(package.manifest, wasmURL: tmp, recordDownload: recordDownload)
        }

        guard let source = package.scriptSource else {
            throw ScriptSandboxError.invalidReturnFormat("스크립트 소스가 비어 있습니다: \(pluginID)")
        }
        // 모든 커스텀·AI·외부 스크립트 설치 전 7단계 필수 보안 게이트 강제 통과
        let preserveRestricted = (installedPlugins[pluginID]?.state == .restricted)
        let gateReport = try ModuleSecurityGate.enforce(package, sandbox: scriptSandbox)
        let sha = gateReport.sha256Hex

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

    public func toggleRestrictedMode(pluginID: String) {
        guard var rec = installedPlugins[pluginID] else { return }
        if rec.state == .active {
            rec.state = .restricted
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
                applyFlagshipState(pluginID, rec.state)
            case .wasm:
                if let wasmURL = locateBundledWasm(for: pluginID),
                   let wasmData = try? Data(contentsOf: wasmURL) {
                    _ = try? bridge.loadPlugin(manifest: rec.manifest, wasmBytes: wasmData, expectedSHA256: nil)
                    if let res = try? bridge.render(pluginID: pluginID, surface: .commandBar) {
                        activeTrees[pluginID] = res.tree
                    }
                }
            case .script:
                break
            }
        }
        try? vault.setKV(pluginID: pluginID, key: "state", value: rec.state.rawValue)
        installedPlugins[pluginID] = rec
        refreshVaultAudit()
    }

    @discardableResult
    public func purgePlugin(
        pluginID: String,
        backupBeforeDelete: Bool = false,
        backupDestinationDir: URL? = nil,
        waitForDaemonPause: ((String) throws -> Void)? = nil
    ) throws -> PurgeAuditReport {
        if !backupBeforeDelete { flushPendingStateWrites(for: pluginID) }
        var resumeOnFailure = false
        let report: PurgeAuditReport
        do {
            report = try purgeEngine.purge(
                pluginID: pluginID,
                backupBeforeDelete: backupBeforeDelete,
                backupDestinationDir: backupDestinationDir,
                prepareBackup: {
                    try flushStateWrite(for: pluginID)
                    guard let record = installedPlugins[pluginID], record.manifest.runtimeKind == .nativeFlagship else { return }
                    if record.state == .active {
                        try vault.setKV(pluginID: pluginID, key: "state", value: PluginState.restricted.rawValue)
                        resumeOnFailure = true
                        onFlagshipLifecycle?(pluginID, .suspend)
                    }
                    try waitForDaemonPause?(pluginID)
                },
                terminateWorker: { [weak self] in
                    resumeOnFailure = false
                    self?.onFlagshipLifecycle?(pluginID, .teardown)
                    GlobalEventTapHub.shared.unregister(owner: pluginID)
                    DemandDrivenScheduler.shared.unregister(owner: pluginID)
                    try? self?.bridge.unloadPlugin(pluginID: pluginID)
                    self?.scriptSources.removeValue(forKey: pluginID)
                    self?.scriptStates.removeValue(forKey: pluginID)
                    self?.scriptSandbox.evictCache(pluginID: pluginID)
                },
                unbindMultiplexer: { [weak self] in
                    self?.multiplexer.unbindAll(for: pluginID)
                }
            )
        } catch {
            if resumeOnFailure {
                do {
                    try vault.setKV(pluginID: pluginID, key: "state", value: PluginState.active.rawValue)
                } catch {
                    installedPlugins[pluginID]?.state = .restricted
                    multiplexer.unbindAll(for: pluginID)
                    throw error
                }
                onFlagshipLifecycle?(pluginID, .activate)
            }
            throw error
        }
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
        lastPurgeReport = report
        refreshVaultAudit()
        lastError = nil
        return report
    }

    // MARK: - Events, Actions & Central Timer

    /// An existing history with no saved choice must stay intact until the user opts in.
    public func openClipboardHistory(_ broker: ClipboardProBroker, choosing period: Int? = nil) throws -> Int? {
        let id = FlagshipCatalog.clipboardID
        let dirs = try vault.ensurePluginVault(pluginID: id)
        broker.configureVault(dataDirectory: dirs.data, cacheDirectory: dirs.cache)
        if let period, ClipboardProBroker.retentionPeriods.contains(period) {
            try vault.setKV(pluginID: id, key: "retention_days", value: String(period))
        } else if broker.hasNewHistory, try vault.allKV(for: id)["retention_days"] == nil {
            try vault.setKV(pluginID: id, key: "retention_days", value: "30")
        }
        // Both the UI and the daemon may be open when the user changes the period.
        broker.configureRetention { [vault] in
            guard let value = try? vault.getKV(pluginID: id, key: "retention_days"),
                  let days = Int(value), ClipboardProBroker.retentionPeriods.contains(days) else { return nil }
            return days
        }
        return broker.retentionDays
    }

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
            scriptStates[pluginID] = actionRes.stateJSON
            if activeTrees[pluginID] != actionRes.tree {
                activeTrees[pluginID] = actionRes.tree
            }
            if actionID == "tick" {
                timerTickSaveCounter += 1
                if timerTickSaveCounter % 15 == 0 {
                    scheduleStateWrite(pluginID: pluginID, stateJSON: actionRes.stateJSON)
                }
            } else if actionID.hasPrefix("set_") || actionID == "search" {
                scheduleStateWrite(pluginID: pluginID, stateJSON: actionRes.stateJSON)
            } else {
                pendingStateWrites.removeValue(forKey: pluginID)
                _ = try? vault.writeVaultData(Data(actionRes.stateJSON.utf8), pluginID: pluginID, bucket: "data", relativePath: "state.json")
            }
            applyScriptEffects(actionRes.effects)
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

    private func flushStateWrite(for pluginID: String) throws {
        guard let json = pendingStateWrites[pluginID] else { return }
        _ = try vault.writeVaultData(Data(json.utf8), pluginID: pluginID, bucket: "data", relativePath: "state.json")
        pendingStateWrites.removeValue(forKey: pluginID)
    }

    public func flushPendingStateWrites(for targetPluginID: String? = nil) {
        stateFlushWorkItem?.cancel()
        stateFlushWorkItem = nil
        if let targetPluginID {
            try? flushStateWrite(for: targetPluginID)
            return
        }
        let batch = pendingStateWrites
        pendingStateWrites.removeAll()
        for (pid, json) in batch where installedPlugins[pid] != nil {
            _ = try? vault.writeVaultData(Data(json.utf8), pluginID: pid, bucket: "data", relativePath: "state.json")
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

    public func setAutoUpdateEnabled(_ enabled: Bool) {
        autoUpdateEnabled = enabled
        try? vault.setKV(pluginID: "modiv.host", key: "host.auto_update", value: enabled ? "true" : "false")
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

        var found: [String: ModuleUpdateInfo] = [:]
        for (id, rec) in installedPlugins {
            guard let latest = latestByID[id] else { continue }
            let curVer = ModivSemVer.parse(rec.manifest.version)
            let newVer = ModivSemVer.parse(latest.version)
            let shaChanged = !latest.sha.isEmpty && !rec.installedSHA256.isEmpty && latest.sha != rec.installedSHA256
            if newVer > curVer || shaChanged {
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

    @discardableResult
    public func updatePlugin(pluginID: String) throws -> InstalledPluginRecord {
        flushPendingStateWrites(for: pluginID)
        let record = try installFromMarketplace(pluginID: pluginID)
        availableUpdates.removeValue(forKey: pluginID)
        return record
    }

    /// 로컬/공식 플래그십 및 원격 레지스트리 업데이트를 모두 지원하는 비동기 모듈 업데이트 (상태·KV·일시정지 100% 보존 + 원격 권한 상승/다운그레이드 차단).
    @discardableResult
    public func updatePluginAsync(pluginID: String) async throws -> InstalledPluginRecord {
        flushPendingStateWrites(for: pluginID)
        let existingRecord = installedPlugins[pluginID]
        let updateInfo = availableUpdates[pluginID]
        let record: InstalledPluginRecord
        if updateInfo?.isRemote == true && marketplace.remoteRegistryURL != nil {
            let remotePkg = try await marketplace.fetchRemotePackage(pluginID: pluginID)
            if let existing = existingRecord {
                // 원격 자동 업데이트 중 버전 다운그레이드 차단
                if ModivSemVer.parse(remotePkg.manifest.version) < ModivSemVer.parse(existing.manifest.version) {
                    throw ScriptSandboxError.securityViolation("원격 모듈 다운그레이드 차단: v\(existing.manifest.version) -> v\(remotePkg.manifest.version)")
                }
                // 원격 자동 업데이트 중 기존 미승인 권한(Capability) 무음 확장 차단
                let prevCaps = Set(existing.manifest.capabilities)
                let newCaps = Set(remotePkg.manifest.capabilities)
                let addedCaps = newCaps.subtracting(prevCaps)
                if !addedCaps.isEmpty {
                    let names = addedCaps.map(\.rawValue).sorted().joined(separator: ", ")
                    throw ScriptSandboxError.capabilityDenied("원격 업데이트의 신규 권한 요청 차단 (수동 재설치 필요): \(names)")
                }
            }
            record = try installPackage(remotePkg, recordDownload: false)
            refreshMarketplace()
        } else {
            record = try installFromMarketplace(pluginID: pluginID)
        }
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

    public var needsPeriodicTick: Bool {
        if !pinnedMenuBarPluginIDs.isEmpty || !customLiveBadge.isEmpty {
            return true
        }
        return installedPlugins.values.contains { rec in
            rec.state == .active && rec.manifest.runtimeKind == .script && rec.manifest.capabilities.contains(.schedulerCron)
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

    private func applyScriptEffects(_ effects: [ScriptEffect]) {
        for eff in effects {
            switch eff.kind {
            case "copy_clipboard":
                if let text = eff.text { onCopyToClipboard?(text) }
            case "system_toggle":
                if let key = eff.key { onSystemToggle?(key, eff.value == "true") }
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
                id: "host.open_action_ring",
                title: L10n.t("ring.title", lang: lang),
                subtitle: L10n.t("menubar.hub.ring", lang: lang) + " (⌃⌥R)",
                iconSymbol: "circle.hexagongrid",
                actionID: "open_action_ring",
                searchKeywords: [
                    L10n.t("ring.title", lang: .ko),
                    L10n.t("ring.title", lang: .en),
                    "ring", "action ring", "radial", "링"
                ]
            ),
            CommandPaletteItem(
                id: "host.open_hub_pane",
                title: L10n.t("menubar.hub.pane", lang: lang),
                subtitle: L10n.t("menubar.hub.spatial", lang: lang) + " (⌃⌥P)",
                iconSymbol: "square.grid.2x2",
                actionID: "open_hub_pane",
                searchKeywords: [
                    L10n.t("menubar.hub.pane", lang: .ko),
                    L10n.t("menubar.hub.pane", lang: .en),
                    "pane", "vitals", "hud", "페인"
                ]
            ),
            CommandPaletteItem(
                id: "host.open_hub_deck",
                title: L10n.t("menubar.hub.deck", lang: lang),
                subtitle: L10n.t("menubar.hub.spatial", lang: lang) + " (⌃⌥L)",
                iconSymbol: "rectangle.stack",
                actionID: "open_hub_deck",
                searchKeywords: [
                    L10n.t("menubar.hub.deck", lang: .ko),
                    L10n.t("menubar.hub.deck", lang: .en),
                    "deck", "cards", "swipe", "덱"
                ]
            ),
            CommandPaletteItem(
                id: "host.instant_capture_area",
                title: L10n.t("ring.tool.capture_area", lang: lang),
                subtitle: L10n.t("menubar.hub.quick", lang: lang),
                iconSymbol: "viewfinder",
                actionID: "instant_capture_area",
                searchKeywords: [
                    L10n.t("ring.tool.capture_area", lang: .ko),
                    L10n.t("ring.tool.capture_area", lang: .en),
                    "capture", "screenshot", "캡처"
                ]
            ),
            CommandPaletteItem(
                id: "host.instant_quick_ocr",
                title: L10n.t("ring.tool.quick_ocr", lang: lang),
                subtitle: L10n.t("menubar.hub.quick", lang: lang),
                iconSymbol: "text.viewfinder",
                actionID: "instant_quick_ocr",
                searchKeywords: [
                    L10n.t("ring.tool.quick_ocr", lang: .ko),
                    L10n.t("ring.tool.quick_ocr", lang: .en),
                    "ocr", "text", "텍스트"
                ]
            ),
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
