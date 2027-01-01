import XCTest
@testable import ModivCore
@testable import ModivBrokers

/// Phase 2 Stage 2C: 공식 네이티브 플래그십 12종 통합 E2E, 볼트 격리, 재시작 복원,
/// 6단계 0-Byte 삭제, 구 토이 48종 자동 마이그레이션 및 NativeBrokerHub 싱글턴 검증.
final class Flagship12E2ETests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-flagship12-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    @MainActor
    func testAll12FlagshipsInstallVaultIsolationRestartAndZeroBytePurge() throws {
        let keychain = InMemoryKeychainVault()
        let host = try PluginHost(vaultRootURL: tempRoot, keychain: keychain)

        var lifecycleLog: [(String, FlagshipLifecycleEvent)] = []
        host.onFlagshipLifecycle = { id, ev in lifecycleLog.append((id, ev)) }
        host.onFlagshipMemoryBytes = { _ in 512 * 1024 }
        host.onFlagshipMenuBarSummary = { id in
            let short = id.replacingOccurrences(of: "modiv.", with: "")
            return "\(short) OK"
        }

        // 1. 공식 플래그십 전수 설치 (26종)
        XCTAssertEqual(FlagshipCatalog.all.count, 26)
        for manifest in FlagshipCatalog.all {
            let rec = try host.installFromMarketplace(pluginID: manifest.id)
            XCTAssertEqual(rec.state, .active)
            XCTAssertEqual(rec.manifest.runtimeKind, .nativeFlagship)

            // 각 플래그십 전용 볼트 data/cache 및 SQLite KV 격리 쓰기 검증
            _ = try host.vault.writeVaultData(
                Data("{\"flagship\":\"\(manifest.id)\",\"ok\":true}".utf8),
                pluginID: manifest.id,
                bucket: "data",
                relativePath: "studio_state.json"
            )
            _ = try host.vault.writeVaultData(
                Data(repeating: 0x2A, count: 1024),
                pluginID: manifest.id,
                bucket: "cache",
                relativePath: "preview.bin"
            )
            try host.vault.setKV(pluginID: manifest.id, key: "flagship_ready", value: "true")
            try keychain.setSecret(Data("scoped-secret".utf8), pluginID: manifest.id, key: "token")

            let usage = try host.vault.usage(for: manifest.id)
            XCTAssertGreaterThan(usage.totalBytes, 0)
            XCTAssertGreaterThanOrEqual(usage.kvRowCount, 1)
        }
        XCTAssertEqual(host.installedPlugins.count, 26)
        XCTAssertEqual(lifecycleLog.filter { $0.1 == .activate }.count, 26)

        // 2. 실 브로커 12종 도메인 기능 검증 (격리된 테스트 경로 사용)
        let clipDirs = try host.vault.ensurePluginVault(pluginID: FlagshipCatalog.clipboardID)
        let clipBroker = ClipboardProBroker(keyProvider: { _ in Data(repeating: 42, count: 32) }, vaultDataURL: clipDirs.data, vaultCacheURL: clipDirs.cache)
        let clipItem = clipBroker.ingestText("https://modiv.ezbuilder.app?utm_source=e2e", sourceAppName: "Safari")
        XCTAssertNotNil(clipItem)
        XCTAssertEqual(clipItem?.kind, .link)
        XCTAssertFalse(clipItem?.text.contains("utm_source") ?? true)
        clipBroker.teardown()

        let tel = NativeBrokerHub.shared.telemetry.snapshot()
        XCTAssertGreaterThan(tel.memoryTotalGB, 0)

        let pwr = NativeBrokerHub.shared.power.snapshot()
        XCTAssertGreaterThanOrEqual(pwr.percentage, 0)

        let meetLink = MeetingLinkParser.extract(from: "Join https://meet.google.com/abc-defg-hij")
        XCTAssertEqual(meetLink?.platformName, "Google Meet")

        // 3. 메뉴바 고정 + 요약 콜백 확인
        host.toggleMenuBarPin(pluginID: FlagshipCatalog.statsID)
        XCTAssertEqual(host.activeMenuBarBadge, "stats OK")

        // 4. 앱 재시작 시뮬레이션 -> 동일 볼트에서 12종 전체 + 데이터/KV 복원 확인
        let restartedHost = try PluginHost(vaultRootURL: tempRoot, keychain: keychain, autoRestore: true)
        XCTAssertEqual(restartedHost.installedPlugins.count, 26, "재시작 후 26종 플래그십이 모두 복원되어야 합니다.")
        for id in FlagshipCatalog.ids {
            XCTAssertEqual(restartedHost.installedPlugins[id]?.state, .active)
            XCTAssertEqual(restartedHost.installedPlugins[id]?.manifest.runtimeKind, .nativeFlagship)
            XCTAssertEqual(try restartedHost.vault.getKV(pluginID: id, key: "flagship_ready"), "true")
            let data = try restartedHost.vault.readVaultData(pluginID: id, bucket: "data", relativePath: "studio_state.json")
            XCTAssertTrue(String(decoding: data, as: UTF8.self).contains(id))
        }

        // 5. 12종 개별 6단계 0-Byte 삭제 검증
        var teardownIDs: Set<String> = []
        restartedHost.onFlagshipLifecycle = { id, ev in
            if ev == .teardown { teardownIDs.insert(id) }
        }
        for id in FlagshipCatalog.ids {
            let report = try restartedHost.purgePlugin(pluginID: id, backupBeforeDelete: false)
            XCTAssertTrue(report.isZeroResidueVerified, "0-Byte 삭제 미충족: \(id)")
            XCTAssertEqual(report.totalRemainingBytes, 0, "잔여 바이트 0이어야 함: \(id)")
            XCTAssertEqual(report.remainingKVRows, 0, "잔여 KV 0이어야 함: \(id)")
            XCTAssertEqual(report.remainingKeychainSecrets, 0, "잔여 키체인 0이어야 함: \(id)")
        }
        XCTAssertEqual(teardownIDs, Set(FlagshipCatalog.ids))
        XCTAssertTrue(restartedHost.installedPlugins.isEmpty)
        XCTAssertEqual(restartedHost.vault.countPluginPlistsInUserPreferences(), 0)
    }

    @MainActor
    func testRetired48ToysZeroByteMigrationAndFeatureMapping() throws {
        let vault = try VaultStorage(rootURL: tempRoot)
        let encoder = JSONEncoder()

        // 구 48종 중 대표 토이 12종을 레거시 볼트에 시드
        let sampleRetired = [
            "modiv.menubar", "modiv.transfer", "modiv.pomodoro", "modiv.toggles",
            "modiv.aiquota", "modiv.devforge", "modiv.colorlab", "modiv.quicknotes",
            "modiv.jwt", "modiv.quickcalc", "modiv.sfsymbols", "modiv.passgen"
        ]
        XCTAssertTrue(FlagshipCatalog.retired48IDs.count >= 48)
        for legacyID in sampleRetired {
            XCTAssertTrue(FlagshipCatalog.retired48IDs.contains(legacyID))
            let manifest = ModivManifest(
                id: legacyID,
                name: legacyID,
                subtitle: "retired toy",
                version: "1.0.0",
                runtimeKind: .script,
                iconSymbol: "star",
                phase: .p1,
                capabilities: [],
                surfaces: [.hubCard],
                scorecard: SafetyScorecard(
                    grade: "A",
                    offlineOnly: true,
                    zeroResidueVerified: true,
                    reproducibleBuild: true,
                    memoryBudgetMB: 8,
                    summary: "legacy"
                ),
                replacesApps: []
            )
            let modDir = try vault.moduleDirectory(pluginID: legacyID, sha256: "retired00001111")
            try FileManager.default.createDirectory(at: modDir, withIntermediateDirectories: true)
            try encoder.encode(manifest).write(to: modDir.appendingPathComponent("modiv.manifest.json"))
            try Data("function render(){}".utf8).write(to: modDir.appendingPathComponent("plugin.js"))
            _ = try vault.writeVaultData(Data("{\"legacy\":true}".utf8), pluginID: legacyID, bucket: "data", relativePath: "state.json")
            try vault.setKV(pluginID: legacyID, key: "installed_sha256", value: "retired00001111")
        }

        let host = try PluginHost(vaultRootURL: tempRoot, keychain: InMemoryKeychainVault(), autoRestore: true)

        // 모든 구 토이는 0-Byte 완전 소거
        for legacyID in sampleRetired {
            XCTAssertNil(host.installedPlugins[legacyID], "구 토이가 남아 있음: \(legacyID)")
            let usage = try host.vault.usage(for: legacyID)
            XCTAssertEqual(usage.totalBytes, 0, "구 토이 잔여 바이트 존재: \(legacyID)")
            XCTAssertEqual(usage.kvRowCount, 0, "구 토이 잔여 KV 존재: \(legacyID)")
        }

        // menubar/transfer -> shelf, pomodoro -> meeting 자동 이관 설치
        XCTAssertNotNil(host.installedPlugins[FlagshipCatalog.shelfID])
        XCTAssertNotNil(host.installedPlugins[FlagshipCatalog.meetingID])
        XCTAssertEqual(host.installedPlugins[FlagshipCatalog.shelfID]?.manifest.runtimeKind, .nativeFlagship)
        XCTAssertEqual(host.installedPlugins[FlagshipCatalog.meetingID]?.manifest.runtimeKind, .nativeFlagship)
    }

    func testNativeBrokerHubAllDomainSingletonsAndRouting() throws {
        guard ProcessInfo.processInfo.environment["MODIV_DISPOSABLE_ACCOUNT"] == "1" else {
            throw XCTSkip("Requires a disposable macOS account")
        }
        let hub = NativeBrokerHub()
        let id = "modiv.test.fixture"
        let commands: Set<String> = ["transfer.snapshot", "menubar.snapshot", "shelf.clear", "meeting.snapshot", "clipboard.snapshot"]
        _ = hub.registerSession(moduleID: id, runtime: "native_flagship", allowedCommands: commands)
        defer { hub.revokeSession(moduleID: id) }
        XCTAssertTrue(hub.clipboard === ClipboardProBroker.shared)
        XCTAssertTrue(hub.telemetry === MachTelemetryBroker.shared)
        XCTAssertTrue(hub.privacy === HardwarePrivacyMonitor.shared)
        XCTAssertTrue(hub.cleaner === CleanerAuditBroker.shared)
        XCTAssertTrue(hub.diskMap === DiskMapScanner.shared)
        XCTAssertTrue(hub.capture === VisionCaptureBroker.shared)
        XCTAssertTrue(hub.mediaOptimizer === MediaOptimizerBroker.shared)
        XCTAssertTrue(hub.shelf === NotchShelfBroker.shared)
        XCTAssertTrue(hub.menuBar === MenuBarManagerBroker.shared)
        XCTAssertTrue(hub.display === DisplayBroker.shared)
        XCTAssertTrue(hub.displayDDC === DisplayDDCAdapter.shared)
        XCTAssertTrue(hub.audio === AudioBroker.shared)
        XCTAssertTrue(hub.audioProcessTap === AudioProcessTapEngine.shared)
        XCTAssertTrue(hub.power === PowerBroker.shared)
        XCTAssertTrue(hub.window === WindowBroker.shared)
        XCTAssertTrue(hub.windowSwitcher === WindowSwitcherEngine.shared)
        XCTAssertTrue(hub.calendar === CalendarFocusBroker.shared)
        XCTAssertTrue(hub.soundscape === SoundscapeEngine.shared)
        XCTAssertTrue(hub.input === InputSourceBroker.shared)
        XCTAssertTrue(hub.pointerInertia === PointerInertiaEngine.shared)
        XCTAssertTrue(hub.devOps === DevOpsBroker.shared)
        XCTAssertTrue(hub.docker === DockerSocketClient.shared)

        // 신규 브로커 기반 호환 라우팅 점검
        XCTAssertEqual(hub.perform(moduleID: id, command: "transfer.snapshot")["ok"] as? Bool, true)
        XCTAssertEqual(hub.perform(moduleID: id, command: "menubar.snapshot")["ok"] as? Bool, true)
        XCTAssertEqual(hub.perform(moduleID: id, command: "shelf.clear")["ok"] as? Bool, true)
        XCTAssertEqual(hub.perform(moduleID: id, command: "meeting.snapshot")["ok"] as? Bool, true)
        XCTAssertEqual(hub.perform(moduleID: id, command: "clipboard.snapshot")["ok"] as? Bool, true)
    }
}
