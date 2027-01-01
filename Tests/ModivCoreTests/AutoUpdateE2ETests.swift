import Foundation
import XCTest
@testable import ModivCore

private final class MockUpdateURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: NSError(domain: "MockUpdate", code: 500))
            return
        }
        do {
            let (resp, data) = try handler(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class AutoUpdateE2ETests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-autoupdate-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        MockUpdateURLProtocol.handler = nil
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    // MARK: - 1. App Version Upgrade E2E (v1.0.0 -> v1.0.1 via real DMG + SHA-256 + codesign + post-update exec)

    func testAppSelfUpdateRequiresOneChecksumForTheSelectedArchive() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockUpdateURLProtocol.self]
        let client = ModivCommunityClient(session: URLSession(configuration: config))
        let archive = Data("test update".utf8)
        let hash = MarketplaceClient.sha256Hex(of: archive)
        let other = String(repeating: "0", count: 64)
        let base = URL(string: "https://example.test/")!
        let cases: [(String?, Bool)] = [
            (nil, false),
            ("", false),
            ("\(hash)\n", false),
            ("\(hash)  Other.zip\n", false),
            ("\(hash)0  Modiv.zip\n", false),
            ("\(hash)  Modiv.zip\n\(other)  Modiv.zip\n", false),
            ("\(other)  Other.zip\n\(hash.uppercased()) *Modiv.zip\n", true)
        ]
        for (manifest, shouldPass) in cases {
            let release = ModivAppReleaseInfo(
                version: "1", tagName: "v1", title: "", releaseNotes: "", publishedAt: "",
                htmlURL: base, downloadURL: base.appendingPathComponent("Modiv.zip"),
                assetName: "Modiv.zip", assetSizeBytes: Int64(archive.count),
                sha256URL: manifest == nil ? nil : base.appendingPathComponent("checksums.txt")
            )
            MockUpdateURLProtocol.handler = { request in
                let url = try XCTUnwrap(request.url)
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                if let manifest, url == release.sha256URL { return (response, Data(manifest.utf8)) }
                XCTAssertTrue(shouldPass, "Requested the archive without a matching checksum")
                return (response, archive)
            }
            do {
                let download = try await client.downloadReleaseAsset(release)
                defer { try? FileManager.default.removeItem(at: download.localURL.deletingLastPathComponent()) }
                XCTAssertTrue(shouldPass && download.sha256Verified, "Accepted \(manifest ?? "missing manifest")")
                XCTAssertEqual(try Data(contentsOf: download.localURL), archive)
            } catch {
                XCTAssertFalse(shouldPass, error.localizedDescription)
                XCTAssertEqual((error as NSError).code, 422)
            }
        }
    }

    func testAppSelfUpdateRefusesUnverifiedArchiveBeforeCheckingInstallLocation() {
        let target = tempRoot.appendingPathComponent("missing/Modiv.app")
        XCTAssertThrowsError(try ModivAppSelfUpdater.applyDownloadedArchive(
            tempRoot.appendingPathComponent("Modiv.zip"), replacing: target,
            expectedBundleID: "app.ezbuilder.modiv.test", expectedTeamID: nil, sha256Verified: false
        )) { error in
            XCTAssertEqual((error as NSError).domain, "ModivUpdater")
            XCTAssertEqual((error as NSError).code, 422)
        }
    }

    func testAppSelfUpdateFromDMGVerifiesSHA256CodesignReplacesAtomicallyAndExecutesNewVersion() async throws {
        let installDir = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let buildDir = tempRoot.appendingPathComponent("Build", isDirectory: true)
        try FileManager.default.createDirectory(at: installDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: buildDir, withIntermediateDirectories: true)

        // 1) 기존 설치된 v1.0.0 서명 앱 생성
        let installedApp = installDir.appendingPathComponent("Modiv.app", isDirectory: true)
        try createSignedTestApp(at: installedApp, bundleID: "app.ezbuilder.modiv.test", version: "1.0.0")
        let beforeOut = runProcess(installedApp.appendingPathComponent("Contents/MacOS/Modiv").path, [])
        XCTAssertEqual(beforeOut.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "MODIV_RUNNING_1.0.0")

        // 2) 신규 v1.0.1 서명 앱 생성 후 실제 macOS DMG + SHA-256 생성
        let stageDir = buildDir.appendingPathComponent("dmg-stage", isDirectory: true)
        try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
        let v101App = stageDir.appendingPathComponent("Modiv.app", isDirectory: true)
        try createSignedTestApp(at: v101App, bundleID: "app.ezbuilder.modiv.test", version: "1.0.1")

        let dmgURL = buildDir.appendingPathComponent("Modiv-1.0.1-arm64.dmg")
        let hdi = runProcess("/usr/bin/hdiutil", [
            "create", "-volname", "Modiv 1.0.1", "-srcfolder", stageDir.path, "-ov", "-format", "UDZO", dmgURL.path
        ])
        XCTAssertEqual(hdi.exitCode, 0, "DMG creation failed: \(hdi.stderr)")

        let dmgData = try Data(contentsOf: dmgURL)
        let dmgSHA = MarketplaceClient.sha256Hex(of: dmgData)
        let shaFileData = Data("\(dmgSHA)  Modiv-1.0.1-arm64.dmg\n".utf8)

        let releaseJSON = Data("""
        {
          "tag_name": "v1.0.1",
          "name": "Modiv v1.0.1",
          "body": "App self-update E2E verification build.",
          "published_at": "2026-12-27T18:20:00Z",
          "html_url": "https://example.local/releases/v1.0.1",
          "assets": [
            {
              "name": "Modiv-1.0.1-arm64.dmg",
              "size": \(dmgData.count),
              "browser_download_url": "https://example.local/downloads/Modiv-1.0.1-arm64.dmg"
            },
            {
              "name": "Modiv-1.0.1-arm64.dmg.sha256",
              "size": \(shaFileData.count),
              "browser_download_url": "https://example.local/downloads/Modiv-1.0.1-arm64.dmg.sha256"
            }
          ]
        }
        """.utf8)

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockUpdateURLProtocol.self]
        let session = URLSession(configuration: cfg)
        let client = ModivCommunityClient(session: session)

        MockUpdateURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if path.hasSuffix("/releases/latest") { return (resp, releaseJSON) }
            if path.hasSuffix(".dmg") { return (resp, dmgData) }
            if path.hasSuffix(".sha256") { return (resp, shaFileData) }
            return (HTTPURLResponse(url: req.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }

        // 3) 최신 릴리스 감지 -> 다운로드 + SHA-256 무결성 검증
        let checkResult = await client.checkLatestAppRelease(from: URL(string: "https://example.local/releases/latest")!)
        let release = try XCTUnwrap(try checkResult.get())
        XCTAssertTrue(ModivCommunityClient.isNewerVersion(release.version, than: "1.0.0"))

        let downloaded = try await client.downloadReleaseAsset(release)
        defer { try? FileManager.default.removeItem(at: downloaded.localURL.deletingLastPathComponent()) }
        XCTAssertTrue(downloaded.sha256Verified)

        // 4) DMG 마운트 -> codesign 검증 -> 원자적 교체
        let receipt = try ModivAppSelfUpdater.applyDownloadedArchive(
            downloaded.localURL,
            replacing: installedApp,
            expectedBundleID: "app.ezbuilder.modiv.test",
            expectedTeamID: nil,
            sha256Verified: downloaded.sha256Verified
        )
        XCTAssertEqual(receipt.previousVersion, "1.0.0")
        XCTAssertEqual(receipt.installedVersion, "1.0.1")
        XCTAssertEqual(receipt.bundleID, "app.ezbuilder.modiv.test")

        // 5) 업데이트 후 실제 신규 바이너리 실행 + codesign 재검증 + 백업 파일 잔여 0건
        let afterInfo = try ModivAppSelfUpdater.inspectSignedBundle(at: installedApp)
        XCTAssertEqual(afterInfo.version, "1.0.1")
        XCTAssertTrue(afterInfo.codesignValid)

        let afterOut = runProcess(installedApp.appendingPathComponent("Contents/MacOS/Modiv").path, [])
        XCTAssertEqual(afterOut.exitCode, 0)
        XCTAssertEqual(afterOut.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "MODIV_RUNNING_1.0.1")

        let remainingItems = try FileManager.default.contentsOfDirectory(atPath: installDir.path)
        XCTAssertEqual(remainingItems, ["Modiv.app"])
    }

    func testAppSelfUpdateRejectsTamperedSHA256AndMismatchedBundleIDWithoutTouchingInstalledApp() async throws {
        let installDir = tempRoot.appendingPathComponent("AppsGuard", isDirectory: true)
        let buildDir = tempRoot.appendingPathComponent("BuildGuard", isDirectory: true)
        try FileManager.default.createDirectory(at: installDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: buildDir, withIntermediateDirectories: true)

        let installedApp = installDir.appendingPathComponent("Modiv.app", isDirectory: true)
        try createSignedTestApp(at: installedApp, bundleID: "app.ezbuilder.modiv.test", version: "1.0.0")

        // 1) 위조 Bundle ID를 담은 ZIP 패키지 생성 -> 교체 거절 & 기존 v1.0.0 보존 확인
        let evilStage = buildDir.appendingPathComponent("evil-stage", isDirectory: true)
        try FileManager.default.createDirectory(at: evilStage, withIntermediateDirectories: true)
        let evilApp = evilStage.appendingPathComponent("Modiv.app", isDirectory: true)
        try createSignedTestApp(at: evilApp, bundleID: "com.attacker.hijack", version: "9.9.9")

        let zipURL = buildDir.appendingPathComponent("Modiv-9.9.9.zip")
        let zipProc = runProcess("/usr/bin/ditto", ["-ck", "--keepParent", evilApp.path, zipURL.path])
        XCTAssertEqual(zipProc.exitCode, 0)

        XCTAssertThrowsError(
            try ModivAppSelfUpdater.applyDownloadedArchive(
                zipURL,
                replacing: installedApp,
                expectedBundleID: "app.ezbuilder.modiv.test",
                expectedTeamID: nil,
                sha256Verified: true
            )
        ) { err in
            guard case ModivSelfUpdateError.bundleIDMismatch(let exp, let act) = err else {
                XCTFail("Expected bundleIDMismatch, got: \(err)")
                return
            }
            XCTAssertEqual(exp, "app.ezbuilder.modiv.test")
            XCTAssertEqual(act, "com.attacker.hijack")
        }

        // 기존 v1.0.0이 전혀 손상되지 않았음을 검증
        let stillIntact = try ModivAppSelfUpdater.inspectSignedBundle(at: installedApp)
        XCTAssertEqual(stillIntact.version, "1.0.0")

        // 2) SHA-256 불일치 시 다운로드 단계에서 즉시 차단(code 422)
        let zipData = try Data(contentsOf: zipURL)
        let fakeSHA = Data("0000000000000000000000000000000000000000000000000000000000000000  Modiv-9.9.9.zip\n".utf8)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockUpdateURLProtocol.self]
        let client = ModivCommunityClient(session: URLSession(configuration: cfg))

        MockUpdateURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if (req.url?.path ?? "").hasSuffix(".sha256") { return (resp, fakeSHA) }
            return (resp, zipData)
        }

        let badRelease = ModivAppReleaseInfo(
            version: "9.9.9",
            tagName: "v9.9.9",
            title: "Tampered",
            releaseNotes: "",
            publishedAt: "",
            htmlURL: URL(string: "https://example.local/r")!,
            downloadURL: URL(string: "https://example.local/Modiv-9.9.9.zip")!,
            assetName: "Modiv-9.9.9.zip",
            assetSizeBytes: Int64(zipData.count),
            sha256URL: URL(string: "https://example.local/Modiv-9.9.9.zip.sha256")!
        )

        do {
            _ = try await client.downloadReleaseAsset(badRelease)
            XCTFail("SHA-256 불일치 에셋이 통과해서는 안 됩니다")
        } catch let err as NSError {
            XCTAssertEqual(err.code, 422)
        }

        // 3) 다운그레이드 공격 차단 (v1.0.0 설치 상태에서 v0.9.0 ZIP 교체 시도 -> .downgradeBlocked)
        let oldStage = buildDir.appendingPathComponent("old-stage", isDirectory: true)
        try FileManager.default.createDirectory(at: oldStage, withIntermediateDirectories: true)
        let oldApp = oldStage.appendingPathComponent("Modiv.app", isDirectory: true)
        try createSignedTestApp(at: oldApp, bundleID: "app.ezbuilder.modiv.test", version: "0.9.0")
        let oldZip = buildDir.appendingPathComponent("Modiv-0.9.0.zip")
        let oldZipProc = runProcess("/usr/bin/ditto", ["-ck", "--keepParent", oldApp.path, oldZip.path])
        XCTAssertEqual(oldZipProc.exitCode, 0)

        XCTAssertThrowsError(
            try ModivAppSelfUpdater.applyDownloadedArchive(
                oldZip,
                replacing: installedApp,
                expectedBundleID: "app.ezbuilder.modiv.test",
                expectedTeamID: nil,
                sha256Verified: true
            )
        ) { err in
            guard case ModivSelfUpdateError.downgradeBlocked(let cur, let inc) = err else {
                XCTFail("Expected downgradeBlocked, got: \(err)")
                return
            }
            XCTAssertEqual(cur, "1.0.0")
            XCTAssertEqual(inc, "0.9.0")
        }

        // 4) 비-HTTPS 업데이트 URL 차단 검증
        let httpRelease = ModivAppReleaseInfo(
            version: "1.0.2",
            tagName: "v1.0.2",
            title: "HTTP",
            releaseNotes: "",
            publishedAt: "",
            htmlURL: URL(string: "https://example.local/r")!,
            downloadURL: URL(string: "http://example.local/Modiv-1.0.2.dmg")!,
            assetName: "../../evil.dmg",
            assetSizeBytes: 10,
            sha256URL: nil
        )
        do {
            _ = try await client.downloadReleaseAsset(httpRelease)
            XCTFail("비-HTTPS 다운로드 URL이 차단되어야 합니다")
        } catch let err as NSError {
            XCTAssertEqual(err.code, 403)
        }
    }

    // MARK: - 2. Module Version Upgrade E2E (Remote + Flagship + Post-Update Logic + State/KV/Paused + Restart)

    @MainActor
    func testModuleAutoUpdateLocalRemoteAndFlagshipPreservesStateAndExecutesNewLogic() async throws {
        let vaultDir = tempRoot.appendingPathComponent("Vault", isDirectory: true)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockUpdateURLProtocol.self]
        let mockSession = URLSession(configuration: cfg)

        let host = try PluginHost(vaultRootURL: vaultDir, autoRestore: false, marketplaceSession: mockSession)
        host.saveRemoteRegistryURL("https://registry.example.local")

        // 1) 커스텀 모듈 v1.0.0 2종 설치 (bump -> +1)
        let counterV1 = makeCounterScriptPackage(id: "custom.counter", version: "1.0.0", step: 1, tag: "v1")
        let pausedV1 = makeCounterScriptPackage(id: "custom.paused", version: "1.0.0", step: 1, tag: "v1")
        _ = try host.publishToMarketplace(counterV1)
        _ = try host.publishToMarketplace(pausedV1)
        _ = try host.installFromMarketplace(pluginID: "custom.counter")
        _ = try host.installFromMarketplace(pluginID: "custom.paused")

        // 사용자 상호작용으로 상태 변경 (count = 3) + KV 설정 + 즐겨찾기 + 메뉴바 고정
        _ = try host.dispatchAction(pluginID: "custom.counter", actionID: "bump")
        _ = try host.dispatchAction(pluginID: "custom.counter", actionID: "bump")
        _ = try host.dispatchAction(pluginID: "custom.counter", actionID: "bump")
        host.flushPendingStateWrites(for: "custom.counter")
        try host.vault.setKV(pluginID: "custom.counter", key: "theme_pref", value: "ocean")
        host.toggleFavorite(pluginID: "custom.counter")
        host.toggleMenuBarPin(pluginID: "custom.counter")

        // 두 번째 모듈은 일시정지(.restricted) 상태로 전환
        host.toggleRestrictedMode(pluginID: "custom.paused")
        XCTAssertEqual(host.installedPlugins["custom.paused"]?.state, .restricted)

        // 플래그십 모듈 설치 + 사용자 KV 저장 후 구버전(2.9.0) 매니페스트 시뮬레이션
        _ = try host.installFromMarketplace(pluginID: FlagshipCatalog.clipboardID)
        try host.vault.setKV(pluginID: FlagshipCatalog.clipboardID, key: "keep_history", value: "true")
        let clipDirs = try host.vault.allModuleDirectories(for: FlagshipCatalog.clipboardID)
        XCTAssertEqual(clipDirs.count, 1)
        let oldClipManifest = FlagshipCatalog.clipboardManifest
        let downgradedClip = ModivManifest(
            id: oldClipManifest.id,
            name: oldClipManifest.name,
            subtitle: oldClipManifest.subtitle,
            version: "2.9.0",
            author: oldClipManifest.author,
            category: oldClipManifest.category,
            tags: oldClipManifest.tags,
            downloads: 0,
            runtimeKind: .nativeFlagship,
            iconSymbol: oldClipManifest.iconSymbol,
            phase: oldClipManifest.phase,
            bundledInstallable: true,
            capabilities: oldClipManifest.capabilities,
            networkPolicy: oldClipManifest.networkPolicy,
            resourceLimits: oldClipManifest.resourceLimits,
            surfaces: oldClipManifest.surfaces,
            preferences: oldClipManifest.preferences,
            scorecard: oldClipManifest.scorecard,
            replacesApps: oldClipManifest.replacesApps
        )
        try JSONEncoder().encode(downgradedClip).write(
            to: clipDirs[0].appendingPathComponent("modiv.manifest.json"),
            options: .atomic
        )

        // 2) 원격 레지스트리에 v2.0.0 배포 (bump -> +10, 표시 태그 "v2")
        let counterV2 = makeCounterScriptPackage(id: "custom.counter", version: "2.0.0", step: 10, tag: "v2")
        let pausedV2 = makeCounterScriptPackage(id: "custom.paused", version: "2.0.0", step: 10, tag: "v2")

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let remoteEntries = [
            MarketplaceEntry(manifest: counterV2.manifest, sha256Hex: counterV2.sha256Hex, signatureHex: "", publicKeyHex: ""),
            MarketplaceEntry(manifest: pausedV2.manifest, sha256Hex: pausedV2.sha256Hex, signatureHex: "", publicKeyHex: "")
        ]
        let entriesData = try encoder.encode(remoteEntries)
        let counterV2Data = try encoder.encode(counterV2)
        let pausedV2Data = try encoder.encode(pausedV2)

        MockUpdateURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if path.hasSuffix("/api/v1/plugins") { return (resp, entriesData) }
            if path.hasSuffix("/api/v1/plugins/custom.counter") { return (resp, counterV2Data) }
            if path.hasSuffix("/api/v1/plugins/custom.paused") { return (resp, pausedV2Data) }
            return (HTTPURLResponse(url: req.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }

        // 3) 원격 업데이트 체크 -> v2.0.0 원격 감지 확인
        let foundCount = await host.checkForUpdates(includeRemote: true)
        XCTAssertEqual(foundCount, 2)
        XCTAssertEqual(host.availableUpdates["custom.counter"]?.latestVersion, "2.0.0")
        XCTAssertEqual(host.availableUpdates["custom.counter"]?.isRemote, true)
        XCTAssertEqual(host.availableUpdates["custom.paused"]?.latestVersion, "2.0.0")

        // 4) 일괄 비동기 자동 업데이트 실행
        let applied = await host.updateAllPluginsAsync()
        XCTAssertEqual(applied, 2)
        XCTAssertTrue(host.availableUpdates.isEmpty)
        XCTAssertEqual(host.installedPlugins["custom.counter"]?.manifest.version, "2.0.0")
        XCTAssertEqual(host.installedPlugins["custom.paused"]?.manifest.version, "2.0.0")

        // 5) 업데이트 직후 구버전 폴더 0건 + 일시정지/KV/즐겨찾기/상태바고정 100% 보존 + 신규 v2 로직 즉시 실행 확인!
        XCTAssertEqual(try host.vault.allModuleDirectories(for: "custom.counter").count, 1)
        XCTAssertEqual(try host.vault.allModuleDirectories(for: "custom.paused").count, 1)
        XCTAssertEqual(host.installedPlugins["custom.paused"]?.state, .restricted)
        XCTAssertEqual(try host.vault.getKV(pluginID: "custom.counter", key: "theme_pref"), "ocean")
        XCTAssertTrue(host.isFavorite("custom.counter"))
        XCTAssertTrue(host.isPinnedToMenuBar("custom.counter"))

        let treeAfterUpdate = try XCTUnwrap(host.activeTrees["custom.counter"])
        let treeJSONBeforeBump = String(data: try JSONEncoder().encode(treeAfterUpdate), encoding: .utf8) ?? ""
        XCTAssertTrue(treeJSONBeforeBump.contains("v2-count:3"), "JSContext cache must run v2 code immediately: \(treeJSONBeforeBump)")

        // v2 로직(+10) 실행 검증: 기존 상태 3 + 10 = 13
        _ = try host.dispatchAction(pluginID: "custom.counter", actionID: "bump")
        host.flushPendingStateWrites(for: "custom.counter")
        let treeAfterBump = try XCTUnwrap(host.activeTrees["custom.counter"])
        let treeJSONAfterBump = String(data: try JSONEncoder().encode(treeAfterBump), encoding: .utf8) ?? ""
        XCTAssertTrue(treeJSONAfterBump.contains("v2-count:13"), "Expected v2-count:13 after v2 action, got: \(treeJSONAfterBump)")

        // 6) 앱 재시작(새 PluginHost 복원) 이후에도 v2.0.0 + 상태(13) + 플래그십 자동 업그레이드(2.9.0 -> 3.0.0) 완벽 동작 검증!
        let restartedHost = try PluginHost(vaultRootURL: vaultDir, autoRestore: true, marketplaceSession: mockSession)
        XCTAssertEqual(restartedHost.installedPlugins["custom.counter"]?.manifest.version, "2.0.0")
        XCTAssertEqual(restartedHost.installedPlugins["custom.paused"]?.manifest.version, "2.0.0")
        XCTAssertEqual(restartedHost.installedPlugins["custom.paused"]?.state, .restricted)
        XCTAssertEqual(restartedHost.installedPlugins[FlagshipCatalog.clipboardID]?.manifest.version, FlagshipCatalog.clipboardManifest.version)
        XCTAssertEqual(try restartedHost.vault.getKV(pluginID: FlagshipCatalog.clipboardID, key: "keep_history"), "true")
        XCTAssertEqual(try restartedHost.vault.getKV(pluginID: "custom.counter", key: "theme_pref"), "ocean")
        XCTAssertTrue(restartedHost.isFavorite("custom.counter"))
        XCTAssertTrue(restartedHost.isPinnedToMenuBar("custom.counter"))

        let restartedTree = try XCTUnwrap(restartedHost.activeTrees["custom.counter"])
        let restartedJSON = String(data: try JSONEncoder().encode(restartedTree), encoding: .utf8) ?? ""
        XCTAssertTrue(restartedJSON.contains("v2-count:13"), "Restarted host must preserve v2 state: \(restartedJSON)")
    }

    // MARK: - Helpers

    private func makeCounterScriptPackage(id: String, version: String, step: Int, tag: String) -> ModivPackage {
        let script = """
        function initialState() { return { count: 0 }; }
        function handleAction(state, actionId, payload) {
          var s = Object.assign({}, state || {});
          var c = (typeof s.count === 'number') ? s.count : 0;
          if (actionId === 'bump') { c = c + \(step); }
          s.count = c;
          return { state: s, effects: [] };
        }
        function render(state, surface) {
          var c = (state && typeof state.count === 'number') ? state.count : 0;
          return {
            version: 1,
            surface: surface,
            root: {
              id: 'cnt-root',
              type: 'stack',
              axis: 'vertical',
              spacing: 8,
              children: [
                { id: 'lbl', type: 'text', content: '\(tag)-count:' + c },
                { id: 'btn', type: 'button', label: 'Bump', action_id: 'bump' }
              ]
            }
          };
        }
        """
        let manifest = ModivManifest(
            id: id,
            name: "Counter \(version)",
            subtitle: "Auto-update E2E module",
            version: version,
            author: "ModivTest",
            category: "생산성",
            tags: ["test"],
            downloads: 0,
            runtimeKind: .script,
            iconSymbol: "number.circle",
            phase: .p0,
            bundledInstallable: false,
            capabilities: [],
            networkPolicy: NetworkPolicy(allowOutbound: false, allowedDomains: []),
            resourceLimits: .standard,
            surfaces: [.commandBar],
            preferences: [],
            scorecard: SafetyScorecard(grade: "A", offlineOnly: true, zeroResidueVerified: true, reproducibleBuild: true, memoryBudgetMB: 16, summary: "Test"),
            replacesApps: []
        )
        return ModivPackage(
            manifest: manifest,
            scriptSource: script,
            sha256Hex: MarketplaceClient.sha256Hex(of: Data(script.utf8))
        )
    }

    private func createSignedTestApp(at appURL: URL, bundleID: String, version: String) throws {
        let fm = FileManager.default
        let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try fm.createDirectory(at: macOSDir, withIntermediateDirectories: true)

        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>CFBundleIdentifier</key><string>\(bundleID)</string>
            <key>CFBundleName</key><string>Modiv</string>
            <key>CFBundleExecutable</key><string>Modiv</string>
            <key>CFBundlePackageType</key><string>APPL</string>
            <key>CFBundleShortVersionString</key><string>\(version)</string>
            <key>CFBundleVersion</key><string>1</string>
        </dict>
        </plist>
        """
        try Data(plist.utf8).write(to: appURL.appendingPathComponent("Contents/Info.plist"), options: .atomic)

        let execURL = macOSDir.appendingPathComponent("Modiv")
        let script = "#!/bin/sh\necho MODIV_RUNNING_\(version)\n"
        try Data(script.utf8).write(to: execURL, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)

        let sign = runProcess("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", "--identifier", bundleID, appURL.path])
        XCTAssertEqual(sign.exitCode, 0, "codesign failed: \(sign.stderr)")
    }

    private func runProcess(_ path: String, _ args: [String]) -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let out = Pipe()
        let err = Pipe()
        proc.standardOutput = out
        proc.standardError = err
        do {
            try proc.run()
        } catch {
            return (-1, "", error.localizedDescription)
        }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (
            proc.terminationStatus,
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? ""
        )
    }
}
