import XCTest
@testable import ModivCore
@testable import ModivBrokers

final class SecurityGateAndPerfTests: XCTestCase {
    private func makeCustomPkg(
        id: String = "modiv.custom.test_gate",
        script: String,
        capabilities: [Capability] = [],
        networkPolicy: NetworkPolicy = .offline
    ) -> ModivPackage {
        let sha = MarketplaceClient.sha256Hex(of: Data(script.utf8))
        let manifest = ModivManifest(
            id: id,
            name: "Test Tool",
            subtitle: "Gate test",
            version: "1.0.0",
            author: "Tester",
            category: "생산성",
            runtimeKind: .script,
            iconSymbol: "bolt",
            phase: .p0,
            bundledInstallable: true,
            capabilities: capabilities,
            networkPolicy: networkPolicy,
            surfaces: [.commandBar],
            scorecard: SafetyScorecard(grade: "A+", offlineOnly: !networkPolicy.allowOutbound, zeroResidueVerified: true, reproducibleBuild: true, memoryBudgetMB: 8, summary: "test"),
            replacesApps: []
        )
        return ModivPackage(manifest: manifest, scriptSource: script, sha256Hex: sha)
    }

    func testMandatorySecurityGateBlocksInjectionSecretsSSRFImpersonationAndUndeclaredBrokers() {
        let validScript = """
        function initialState() { return { n: 1 }; }
        function handleAction(s) { return { state: s, effects: [] }; }
        function render(s, sf) { return { version: 1, surface: sf, root: { id: 'r', type: 'text', content: 'ok' } }; }
        """

        // 1. 정상 모듈은 7단계 모두 통과
        let cleanReport = ModuleSecurityGate.evaluate(makeCustomPkg(script: validScript))
        XCTAssertTrue(cleanReport.passed)
        XCTAssertEqual(cleanReport.checks.count, 7)
        XCTAssertEqual(cleanReport.grade, "unknown")

        // 2. 공식 플래그십 ID 사칭 차단
        let spoofReport = ModuleSecurityGate.evaluate(makeCustomPkg(id: "modiv.clipboard", script: validScript))
        XCTAssertFalse(spoofReport.passed)

        // 3. 코드 인젝션(eval / osascript) 차단
        let evalReport = ModuleSecurityGate.evaluate(makeCustomPkg(script: validScript + "\nfunction bad(){ return eval('1+1'); }"))
        XCTAssertFalse(evalReport.passed)
        let shellReport = ModuleSecurityGate.evaluate(makeCustomPkg(script: validScript + "\nvar x = 'osascript -e beep';"))
        XCTAssertFalse(shellReport.passed)

        // 4. 하드코딩 API 시크릿 키 유출 차단
        let secretReport = ModuleSecurityGate.evaluate(makeCustomPkg(script: validScript + "\nvar k = 'sk-1234567890abcdefghijklmno';"))
        XCTAssertFalse(secretReport.passed)

        // 5. SSRF 사설 IP 도메인 차단
        let ssrfPkg = makeCustomPkg(script: validScript, networkPolicy: NetworkPolicy(allowOutbound: true, allowedDomains: ["169.254.169.254"]))
        XCTAssertFalse(ModuleSecurityGate.evaluate(ssrfPkg).passed)

        // 6. 미선언 시스템 브로커 호출 차단
        let undeclaredBroker = validScript + "\nfunction boom(){ return modivBroker('telemetry.kill_own', { pid: '1' }); }"
        let brokerReport = ModuleSecurityGate.evaluate(makeCustomPkg(script: undeclaredBroker, capabilities: []))
        XCTAssertFalse(brokerReport.passed)
    }

    func testSecurityAssessmentNeverDispatchesLiveBroker() {
        var dispatchCount = 0
        let sandbox = ScriptSandbox(brokerDispatch: { _, _ in
            dispatchCount += 1
            return ["ok": true]
        })
        let script = """
        function initialState() { modivBroker('telemetry.snapshot', {}); return {}; }
        function render(s, sf) { modivBroker('telemetry.snapshot', {}); return { version: 1, surface: sf, root: { id: 'r', type: 'text', content: 'ok' } }; }
        """
        let report = ModuleSecurityGate.evaluate(makeCustomPkg(script: script, capabilities: [.telemetryRead]), sandbox: sandbox)
        XCTAssertTrue(report.passed, "\(report.blockingReasons)")
        XCTAssertEqual(dispatchCount, 0)
    }

    @MainActor
    func testNoCodeAllFiveBlueprintsPassSecurityGateAndInstallCleanly() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("modiv-nocode-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let host = try PluginHost(vaultRootURL: tmp)

        for kind in NoCodeBlueprintKind.allCases {
            var spec = NoCodeModuleSpec()
            spec.blueprint = kind
            spec.name = "Blueprint \(kind.rawValue)"
            let pkg = NoCodeModuleCompiler.compile(spec: spec)
            let report = host.runSecurityGate(for: pkg)
            XCTAssertTrue(report.passed, "노코드 블루프린트 \(kind.rawValue) 보안 게이트 실패: \(report.blockingReasons)")
            _ = try host.installPackage(pkg)
            let purge = try host.purgePlugin(pluginID: pkg.id)
            XCTAssertTrue(purge.isZeroResidueVerified)
        }
    }

    func testJSCContextLRUCapSQLiteReclaimAndCachedPortsSpeed() throws {
        let sandbox = ScriptSandbox()
        for i in 0..<10 {
            let script = """
            function initialState() { return { v: \(i) }; }
            function handleAction(s) { return { state: s, effects: [] }; }
            function render(s, sf) { return { version: 1, surface: sf, root: { id: 'r\(i)', type: 'text', content: '\(i)' } }; }
            """
            let pkg = makeCustomPkg(id: "modiv.custom.lru_\(i)", script: script)
            _ = try sandbox.render(script: script, manifest: pkg.manifest, stateJSON: "{}", surface: .commandBar)
        }
        XCTAssertLessThanOrEqual(sandbox.cachedContextCount, ScriptSandbox.maxCachedContexts)
        sandbox.evictCache()
        XCTAssertEqual(sandbox.cachedContextCount, 0)

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("modiv-reclaim-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let vault = try VaultStorage(rootURL: tmp)
        try vault.setKV(pluginID: "modiv.host", key: "k", value: String(repeating: "x", count: 4096))
        vault.reclaimMemory()
        XCTAssertEqual(try vault.getKV(pluginID: "modiv.host", key: "k")?.count, 4096)

        // DevOpsBroker cachedListeningPorts 2회차 호출은 < 5ms 즉시 반환
        _ = DevOpsBroker.shared.cachedListeningPorts(maxAgeSeconds: 12)
        let start = CFAbsoluteTimeGetCurrent()
        _ = DevOpsBroker.shared.cachedListeningPorts(maxAgeSeconds: 12)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        XCTAssertLessThan(elapsedMs, 5.0, "DevOpsBroker 캐시 포트 조회 지연 초과: \(elapsedMs)ms")
    }

    func testSecurityAuditHardeningInvariants() throws {
        // 1. SSRF 우회 호스트(IPv6, IPv4-mapped, CGNAT, 숫자/16진수 IP, trailing dot) 전면 차단
        let blockedHosts = [
            "localhost", "localhost.", "[::1]", "::ffff:127.0.0.1", "fe80::1", "fc00::1",
            "0.0.0.0", "0.1.2.3", "100.64.0.1", "169.254.169.254", "2130706433", "0x7f000001", "foo.internal"
        ]
        for host in blockedHosts {
            XCTAssertTrue(ScriptSandbox.isPrivateOrReservedHost(host), "SSRF 차단 실패: \(host)")
        }
        XCTAssertFalse(ScriptSandbox.isPrivateOrReservedHost("api.github.com"))

        // 2. LAN HTTP Content-Disposition CRLF 헤더 인젝션 및 상수시간 토큰 비교 검증
        let injected = "report.pdf\"\r\nSet-Cookie: evil=1\nX-Test: a\\b"
        let sanitized = NotchShelfBroker.sanitizeContentDispositionFilename(injected)
        XCTAssertFalse(sanitized.contains("\r"))
        XCTAssertFalse(sanitized.contains("\n"))
        XCTAssertFalse(sanitized.contains("\""))
        XCTAssertFalse(sanitized.contains("\\"))
        XCTAssertTrue(NotchShelfBroker.constantTimeEquals("abc123def456", "abc123def456"))
        XCTAssertFalse(NotchShelfBroker.constantTimeEquals("abc123def456", "abc123def457"))

        // 3. Zip-Slip 역슬래시 및 심볼릭 링크 포함 ZIP 추출 차단 검증
        XCTAssertTrue(MediaArchiveBroker.containsUnsafeArchivePath(["..\\evil.txt"]))
        XCTAssertTrue(MediaArchiveBroker.containsUnsafeArchivePath(["dir/file\0.txt"]))

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("modiv-sec-zip-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let symSrc = tmp.appendingPathComponent("escape_link")
        try FileManager.default.createSymbolicLink(atPath: symSrc.path, withDestinationPath: "/etc/hosts")
        let zipURL = tmp.appendingPathComponent("symlink_attack.zip")
        let zipProc = Process()
        zipProc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zipProc.currentDirectoryURL = tmp
        zipProc.arguments = ["-y", "-q", zipURL.path, "escape_link"]
        try zipProc.run()
        zipProc.waitUntilExit()
        XCTAssertEqual(zipProc.terminationStatus, 0)
        XCTAssertTrue(MediaArchiveBroker.shared.containsSymlinkEntries(archiveURL: zipURL))
        let extractOut = tmp.appendingPathComponent("out", isDirectory: true)
        XCTAssertFalse(MediaArchiveBroker.shared.safeExtractZip(archiveURL: zipURL, destinationDir: extractOut))

        // 4. CleanerAuditBroker 제어문자(\n) 경로 주입 차단 검증
        let cleanerRes = CleanerAuditBroker.shared.uninstallAppCompletely(
            bundleID: "com.example.fake",
            paths: ["/Applications/Fake.app\nrm -rf /"]
        )
        let blockedList = cleanerRes["blocked"] as? [String] ?? []
        XCTAssertEqual(blockedList.count, 1)
    }
}
