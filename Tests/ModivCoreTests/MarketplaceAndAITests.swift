import XCTest
@testable import ModivCore

final class MarketplaceAndAITests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-v2-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testScriptSandboxSecurityAndTimeout() throws {
        let sandbox = ScriptSandbox()

        // 1. Static security audit blocks eval / Function / __proto__
        XCTAssertThrowsError(try ScriptSandbox.auditScript("function render() { eval('1+1'); }"))
        XCTAssertThrowsError(try ScriptSandbox.auditScript("function render() { return new Function('return 1')(); }"))
        XCTAssertThrowsError(try ScriptSandbox.auditScript("var a = {}; a.__proto__.polluted = true;"))

        // 2. SSRF & Capability checks
        let offlineManifest = FlagshipCatalog.clipboardManifest
        XCTAssertThrowsError(try ScriptSandbox.validateEffect(ScriptEffect(kind: "http_get", url: "https://127.0.0.1/admin"), manifest: offlineManifest))
        XCTAssertTrue(ScriptSandbox.isPrivateOrReservedHost("127.0.0.1"))
        XCTAssertTrue(ScriptSandbox.isPrivateOrReservedHost("192.168.1.10"))
        XCTAssertTrue(ScriptSandbox.isPrivateOrReservedHost("10.0.0.1"))
        XCTAssertFalse(ScriptSandbox.isPrivateOrReservedHost("modiv.ezbuilder.app"))

        // 3. Watchdog timeout on infinite loop
        let infiniteScript = """
        function initialState() { return {}; }
        function render(state, surface) { while(true) {} }
        """
        XCTAssertThrowsError(try sandbox.render(script: infiniteScript, stateJSON: "{}", surface: .commandBar, deadlineMs: 120)) { err in
            guard case ScriptSandboxError.executionTimeout = err else {
                XCTFail("Expected executionTimeout, got \(err)")
                return
            }
        }
    }

    @MainActor
    func testFlagship12LifecycleMenuBarAndZeroBytePurge() throws {
        let host = try PluginHost(vaultRootURL: tempRoot, keychain: InMemoryKeychainVault())
        var events: [(String, FlagshipLifecycleEvent)] = []
        host.onFlagshipLifecycle = { id, ev in events.append((id, ev)) }
        host.onFlagshipMenuBarSummary = { id in
            id == FlagshipCatalog.statsID ? "CPU 12% 14G" : nil
        }

        // Marketplace starts with all official native flagships (13)
        let expectedCount = FlagshipCatalog.all.count
        XCTAssertEqual(host.marketplaceEntries.count, expectedCount)
        XCTAssertTrue(host.marketplaceEntries.allSatisfy { $0.isOfficial && $0.manifest.runtimeKind == .nativeFlagship })

        // Install all official flagships
        for manifest in FlagshipCatalog.all {
            let rec = try host.installFromMarketplace(pluginID: manifest.id)
            XCTAssertEqual(rec.state, .active)
            XCTAssertEqual(rec.manifest.runtimeKind, .nativeFlagship)
        }
        XCTAssertEqual(host.installedPlugins.count, expectedCount)
        XCTAssertEqual(events.filter { $0.1 == .activate }.count, expectedCount)

        // Menu bar summary callback wiring
        host.toggleMenuBarPin(pluginID: FlagshipCatalog.statsID)
        XCTAssertEqual(host.activeMenuBarBadge, "CPU 12% 14G")

        // Exercise every command palette route against the isolated host. This
        // checks host admission and lifecycle callbacks without opening a real UI.
        let palette = host.commandPaletteItems()
        for manifest in FlagshipCatalog.all {
            let id = manifest.id
            let item = try XCTUnwrap(palette.first { $0.pluginID == id && $0.actionID == "open_plugin" }, id)
            _ = try host.dispatchAction(pluginID: id, actionID: item.actionID)
            let activeCalls = try XCTUnwrap(host.installedPlugins[id]?.totalCalls, id)
            host.toggleRestrictedMode(pluginID: id)
            XCTAssertEqual(host.installedPlugins[id]?.state, .restricted, id)
            XCTAssertTrue(events.contains { $0.0 == id && $0.1 == .suspend }, id)
            XCTAssertThrowsError(try host.dispatchAction(pluginID: id, actionID: item.actionID), id)
            XCTAssertEqual(host.installedPlugins[id]?.totalCalls, activeCalls, id)
            host.toggleRestrictedMode(pluginID: id)
            XCTAssertEqual(host.installedPlugins[id]?.state, .active, id)
            XCTAssertEqual(events.filter { $0.0 == id && $0.1 == .activate }.count, 2, id)
            _ = try host.dispatchAction(pluginID: id, actionID: item.actionID)
            XCTAssertEqual(host.installedPlugins[id]?.totalCalls, activeCalls + 1, id)
        }

        // 6-step 0-Byte purge for every flagship
        for manifest in FlagshipCatalog.all {
            let report = try host.purgePlugin(pluginID: manifest.id, backupBeforeDelete: false)
            XCTAssertTrue(report.isZeroResidueVerified, "0-Byte 삭제 실패: \(manifest.id)")
            XCTAssertEqual(report.totalRemainingBytes, 0)
            XCTAssertEqual(report.remainingKVRows, 0)
            XCTAssertEqual(report.remainingKeychainSecrets, 0)
        }
        XCTAssertTrue(host.installedPlugins.isEmpty)
        XCTAssertEqual(events.filter { $0.1 == .teardown }.count, expectedCount)
    }

    @MainActor
    func testRetired48MigrationAndV4Core3Bootstrap() throws {
        // 1. Fresh install v4 bootstrap -> clipboard, stats, window (3 core flagships)
        let freshDir = tempRoot.appendingPathComponent("fresh", isDirectory: true)
        try FileManager.default.createDirectory(at: freshDir, withIntermediateDirectories: true)
        let freshHost = try PluginHost(vaultRootURL: freshDir, keychain: InMemoryKeychainVault(), autoRestore: true)
        XCTAssertEqual(Set(freshHost.installedPlugins.keys), Set(FlagshipCatalog.defaultBootstrapIDs))

        // 2. Legacy vault containing retired toy modules (menubar, pomodoro, jwt) -> 0-Byte purge + shelf & meeting auto-install
        let legacyDir = tempRoot.appendingPathComponent("legacy", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        let vault = try VaultStorage(rootURL: legacyDir)
        let encoder = JSONEncoder()
        for legacyID in ["modiv.menubar", "modiv.pomodoro", "modiv.jwt"] {
            let m = ModivManifest(
                id: legacyID,
                name: legacyID,
                subtitle: "legacy",
                version: "1.0.0",
                runtimeKind: .script,
                iconSymbol: "star",
                phase: .p1,
                capabilities: [],
                surfaces: [.hubCard],
                scorecard: SafetyScorecard(grade: "A", offlineOnly: true, zeroResidueVerified: true, reproducibleBuild: true, memoryBudgetMB: 8, summary: "legacy"),
                replacesApps: []
            )
            let dir = try vault.moduleDirectory(pluginID: legacyID, sha256: "legacy1234567890")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try encoder.encode(m).write(to: dir.appendingPathComponent("modiv.manifest.json"))
            _ = try vault.writeVaultData(Data("old".utf8), pluginID: legacyID, bucket: "data", relativePath: "state.json")
            try vault.setKV(pluginID: legacyID, key: "old_key", value: "1")
        }

        let migratedHost = try PluginHost(vaultRootURL: legacyDir, keychain: InMemoryKeychainVault(), autoRestore: true)
        XCTAssertNil(migratedHost.installedPlugins["modiv.menubar"])
        XCTAssertNil(migratedHost.installedPlugins["modiv.pomodoro"])
        XCTAssertNil(migratedHost.installedPlugins["modiv.jwt"])
        XCTAssertEqual(try migratedHost.vault.usage(for: "modiv.menubar").totalBytes, 0)
        XCTAssertEqual(try migratedHost.vault.usage(for: "modiv.pomodoro").totalBytes, 0)
        XCTAssertEqual(try migratedHost.vault.usage(for: "modiv.jwt").totalBytes, 0)
        XCTAssertNotNil(migratedHost.installedPlugins[FlagshipCatalog.shelfID], "menubar -> shelf 마이그레이션 누락")
        XCTAssertNotNil(migratedHost.installedPlugins[FlagshipCatalog.meetingID], "pomodoro -> meeting 마이그레이션 누락")
    }

    @MainActor
    func testAIGeneratePublishInstallRunAndZeroBytePurge() async throws {
        let host = try PluginHost(vaultRootURL: tempRoot, keychain: InMemoryKeychainVault())

        // 1. AI 1-prompt generation
        let draft = try await host.aiGenerator.generatePlugin(prompt: "안전한 랜덤 비밀번호 생성기 만들어줘", provider: .instantBuilder)
        XCTAssertEqual(draft.providerUsed, .instantBuilder)
        XCTAssertFalse(draft.auditChecks.isEmpty)

        // 2. Publish to Marketplace (auto security audit + Ed25519 sign)
        let (entry, audit) = try host.publishToMarketplace(draft.package)
        XCTAssertTrue(audit.passed)
        XCTAssertFalse(audit.signatureHex.isEmpty)
        XCTAssertTrue(MarketplaceClient.verifyEd25519(
            data: draft.package.payloadData,
            signatureHex: audit.signatureHex,
            publicKeyHex: audit.publicKeyHex
        ))

        // 3. Export & Import .modivpkg
        let pkgURL = tempRoot.appendingPathComponent("test.modivpkg")
        try host.marketplace.exportModivPkg(draft.package, to: pkgURL)
        let imported = try host.marketplace.importModivPkg(from: pkgURL)
        XCTAssertEqual(imported.id, draft.package.id)

        // 4. 1-click install from Marketplace & run action
        let installed = try host.installFromMarketplace(pluginID: entry.id)
        XCTAssertEqual(installed.state, .active)
        let res = try host.dispatchAction(pluginID: entry.id, actionID: "gen_24")
        XCTAssertNotNil(res.tree.root.id)

        // 5. 6-step 0-Byte purge
        let report = try host.purgePlugin(pluginID: entry.id)
        XCTAssertTrue(report.isZeroResidueVerified)
        XCTAssertEqual(report.totalRemainingBytes, 0)
        XCTAssertEqual(report.remainingKVRows, 0)
        XCTAssertEqual(report.remainingKeychainSecrets, 0)
    }

    @MainActor
    func testFavoritesAndSemVerAutoUpdate() async throws {
        let host = try PluginHost(vaultRootURL: tempRoot)
        _ = try host.installFromMarketplace(pluginID: FlagshipCatalog.statsID)

        // Favorites toggle & cleanup on purge
        host.toggleFavorite(pluginID: FlagshipCatalog.statsID)
        XCTAssertTrue(host.isFavorite(FlagshipCatalog.statsID))

        // SemVer comparison & update detection/application
        XCTAssertTrue(ModivSemVer.parse("3.1.0") > ModivSemVer.parse("3.0.0"))
        XCTAssertTrue(ModivSemVer.parse("1.10.0") > ModivSemVer.parse("1.9.9"))
        host.setAutoUpdateEnabled(false)
        XCTAssertFalse(host.autoUpdateEnabled)

        // Publish v2.5.0 update for a custom plugin and verify checkForUpdates + updatePlugin preserves state
        let draft = try await host.aiGenerator.generatePlugin(prompt: "단위 변환기 만들어줘", provider: .instantBuilder)
        _ = try host.publishToMarketplace(draft.package)
        _ = try host.installFromMarketplace(pluginID: draft.package.id)

        let m = draft.package.manifest
        let bumpedManifest = ModivManifest(
            id: m.id, name: m.name, subtitle: m.subtitle, version: "2.5.0",
            author: m.author, category: m.category, tags: m.tags, downloads: 0,
            runtimeKind: m.runtimeKind, iconSymbol: m.iconSymbol, phase: m.phase,
            bundledInstallable: false, sha256Pin: "", capabilities: m.capabilities,
            networkPolicy: m.networkPolicy, resourceLimits: m.resourceLimits,
            surfaces: m.surfaces, preferences: m.preferences, scorecard: m.scorecard,
            replacesApps: m.replacesApps
        )
        let newSource = (draft.package.scriptSource ?? "") + "\n// v2.5.0\n"
        let bumpedPkg = ModivPackage(manifest: bumpedManifest, scriptSource: newSource, sha256Hex: MarketplaceClient.sha256Hex(of: Data(newSource.utf8)))
        _ = try host.publishToMarketplace(bumpedPkg)

        let found = await host.checkForUpdates(includeRemote: false)
        XCTAssertEqual(found, 1, "SemVer 업데이트 감지 실패")
        XCTAssertEqual(host.availableUpdates[m.id]?.latestVersion, "2.5.0")

        let updated = try host.updatePlugin(pluginID: m.id)
        XCTAssertEqual(updated.manifest.version, "2.5.0")
        XCTAssertNil(host.availableUpdates[m.id])

        _ = try host.purgePlugin(pluginID: FlagshipCatalog.statsID)
        XCTAssertFalse(host.isFavorite(FlagshipCatalog.statsID))
        _ = try host.purgePlugin(pluginID: m.id)
    }
}
