import XCTest
import Foundation
@testable import ModivBrokers

final class NativeBrokersTests: XCTestCase {
    private let hub = NativeBrokerHub()

    private func requireDisposableAccount(packaged: Bool = false) throws {
        guard ProcessInfo.processInfo.environment["MODIV_DISPOSABLE_ACCOUNT"] == "1" else {
            throw XCTSkip("Requires a disposable macOS account")
        }
        if packaged && !ServiceChannel.packagedHost {
            throw XCTSkip("Requires a packaged helper integration fixture")
        }
    }

    private func routed(_ command: String, arguments: [String: String] = [:]) -> [String: Any] {
        let id = "modiv.test.fixture"
        _ = hub.registerSession(moduleID: id, runtime: "native_flagship", allowedCommands: [command])
        defer { hub.revokeSession(moduleID: id) }
        return hub.perform(moduleID: id, command: command, arguments: arguments)
    }

    func testMachTelemetrySnapshotAndFootprint() throws {
        try requireDisposableAccount()
        let footprint = hub.hostFootprintBytes()
        XCTAssertGreaterThan(footprint, 0, "현재 프로세스 phys_footprint는 0보다 커야 함")

        let snap = hub.telemetry.snapshot()
        XCTAssertGreaterThan(snap.memoryTotalGB, 0)
        XCTAssertGreaterThanOrEqual(snap.cpuPercent, 0)
        XCTAssertLessThanOrEqual(snap.cpuPercent, 100)
        XCTAssertGreaterThan(snap.diskTotalGB, 0)
        XCTAssertLessThanOrEqual(snap.topProcesses.count, 12)
        XCTAssertFalse(snap.chipName.isEmpty)
        XCTAssertGreaterThanOrEqual(snap.cpuHistory.count, 12)
        XCTAssertGreaterThanOrEqual(snap.swapUsedGB, 0)

        let dict = routed("telemetry.snapshot")
        XCTAssertNotNil(dict["cpu_percent"])
        XCTAssertNotNil(dict["host_footprint_bytes"])
        XCTAssertNotNil(dict["chip_name"])
        XCTAssertNotNil(dict["cpu_history"])
    }

    func testAudioBrokerSnapshot() throws {
        try requireDisposableAccount(packaged: true)
        let res = routed("audio.snapshot")
        XCTAssertNotNil(res["devices"])
        XCTAssertNotNil(res["outputs"])
        XCTAssertNotNil(res["inputs"])
        if let vol = res["volume"] as? Int {
            XCTAssertGreaterThanOrEqual(vol, 0)
            XCTAssertLessThanOrEqual(vol, 100)
        } else {
            XCTFail("volume 필드가 정수가 아님")
        }
    }

    func testDisplayBrokerListAndModes() throws {
        try requireDisposableAccount()
        let listRes = routed("display.list")
        XCTAssertNotNil(listRes["displays"])
        let modesRes = routed("display.modes")
        XCTAssertNotNil(modesRes["modes"])
    }

    func testPowerBrokerSnapshotAndKeepAwakeToggle() throws {
        try requireDisposableAccount()
        let snap = hub.power.snapshot()
        XCTAssertGreaterThanOrEqual(snap.percentage, 0)
        XCTAssertLessThanOrEqual(snap.percentage, 100)

        let onRes = routed("power.awake", arguments: ["enabled": "true"])
        XCTAssertEqual(onRes["ok"] as? Bool, true)
        XCTAssertEqual(onRes["keep_awake_active"] as? Bool, true)

        let offRes = routed("power.awake", arguments: ["enabled": "false"])
        XCTAssertEqual(offRes["ok"] as? Bool, true)
        XCTAssertEqual(offRes["keep_awake_active"] as? Bool, false)
    }

    func testInputSourceBrokerSnapshot() throws {
        try requireDisposableAccount(packaged: true)
        let res = routed("input.snapshot")
        let currentID = res["current_id"] as? String ?? ""
        XCTAssertFalse(currentID.isEmpty, "현재 Carbon 입력 소스 ID를 조회할 수 있어야 함")
        let sources = res["sources"] as? [[String: Any]] ?? []
        XCTAssertFalse(sources.isEmpty, "선택 가능한 키보드 입력 소스가 1개 이상이어야 함")
    }

    func testCleanerBrokerTempFixtureAndProtection() throws {
        try requireDisposableAccount()
        let fm = FileManager.default
        let tmpRoot = fm.temporaryDirectory.appendingPathComponent("modiv-cleaner-test-\(UUID().uuidString)")
        let tmpLib = tmpRoot.appendingPathComponent("Library")
        let cachesDir = tmpLib.appendingPathComponent("Caches/com.example.modivtest")
        let prefsDir = tmpLib.appendingPathComponent("Preferences")
        let groupDir = tmpLib.appendingPathComponent("Group Containers/group.com.example.shared")
        let docsDir = tmpRoot.appendingPathComponent("Documents")

        try fm.createDirectory(at: cachesDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: prefsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: groupDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: docsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpRoot) }

        let cacheFile = cachesDir.appendingPathComponent("cache.bin")
        let prefFile = prefsDir.appendingPathComponent("com.example.modivtest.plist")
        let sharedFile = groupDir.appendingPathComponent("shared.db")
        let docFile = docsDir.appendingPathComponent("personal.txt")

        try Data(repeating: 0x41, count: 2048).write(to: cacheFile)
        try Data("plist".utf8).write(to: prefFile)
        try Data("shared".utf8).write(to: sharedFile)
        try Data("personal".utf8).write(to: docFile)

        let broker = CleanerAuditBroker(applicationsDir: tmpRoot, libraryDir: tmpLib)
        let artifacts = broker.inspectApp(bundleID: "com.example.modivtest")
        XCTAssertEqual(artifacts.count, 2, "Caches와 Preferences 2건만 탐지되어야 함")
        XCTAssertFalse(artifacts.contains { $0.path.contains("Group Containers") })

        // 보호 경로(Group Containers, Documents) 차단 검증
        let blockRes = broker.trashPaths([sharedFile.path, docFile.path])
        let blocked = blockRes["blocked"] as? [String] ?? []
        XCTAssertEqual(blocked.count, 2)
        XCTAssertTrue(fm.fileExists(atPath: sharedFile.path))
        XCTAssertTrue(fm.fileExists(atPath: docFile.path))

        // 허용 경로(Caches) 안전 휴지통 이동 검증
        let trashRes = broker.trashPaths([cachesDir.path])
        let trashed = trashRes["trashed"] as? [String] ?? []
        XCTAssertEqual(trashed.count, 1)
        XCTAssertFalse(fm.fileExists(atPath: cachesDir.path))
    }

    func testDevOpsBrokerParserAndOwnershipGuard() {
        let sample = """
        COMMAND   PID USER   FD   TYPE             DEVICE SIZE/OFF NODE NAME
        node    41201 ezbuilder   23u  IPv4 0x123456      0t0  TCP 127.0.0.1:3000 (LISTEN)
        python3 41202 ezbuilder   11u  IPv6 0x789abc      0t0  TCP [::1]:8080 (LISTEN)
        """
        let entries = hub.devOps.parseLsofOutput(sample, resolveGitRoot: false)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].port, 3000)
        XCTAssertEqual(entries[0].pid, 41201)
        XCTAssertEqual(entries[0].processName, "node")
        XCTAssertEqual(entries[1].port, 8080)

        // 시스템 PID 1 및 자기 자신 PID 종료 차단
        let sysRes = hub.devOps.killOwnProcess(pid: 1)
        XCTAssertEqual(sysRes["ok"] as? Bool, false)
        XCTAssertEqual(sysRes["error"] as? String, "system_pid_blocked")

        let selfRes = hub.devOps.killOwnProcess(pid: getpid())
        XCTAssertEqual(selfRes["ok"] as? Bool, false)
        XCTAssertEqual(selfRes["error"] as? String, "self_pid_blocked")

    }

    func testAIQuotaRouteOnDisposableAccount() throws {
        try requireDisposableAccount()
        let quota = routed("aiquota.snapshot")
        XCTAssertNotNil(quota["tools"])
    }

    func testMeetingTransferAndLanIP() throws {
        try requireDisposableAccount()
        let transfer = routed("transfer.snapshot")
        XCTAssertNotNil(transfer["primary_ip"])
        XCTAssertNotNil(transfer["interfaces"])

        let menubar = routed("menubar.snapshot")
        XCTAssertNotNil(menubar["right_safe_width"])

        let shelfClear = routed("shelf.clear")
        XCTAssertEqual(shelfClear["ok"] as? Bool, true)
    }

    func testLightTelemetrySnapshotFastPath() {
        _ = hub.telemetry.lightSnapshot()
        let start = CFAbsoluteTimeGetCurrent()
        let light = hub.telemetry.lightSnapshot()
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        XCTAssertGreaterThan(light.memoryTotalGB, 0)
        XCTAssertGreaterThan(light.diskTotalGB, 0)
        XCTAssertLessThan(elapsedMs, 25.0, "lightSnapshot() 메인 스레드 지연 초과: \(elapsedMs)ms")
    }

    func testNonDestructiveDesktopIconHidePreservesDesktopInteractionAndHiddenFiles() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("modiv-desk-\(UUID().uuidString)", isDirectory: true)
        let desk = tmp.appendingPathComponent("Desktop", isDirectory: true)
        let stateFile = tmp.appendingPathComponent("state.json")
        try fm.createDirectory(at: desk, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let visibleFile = desk.appendingPathComponent("Report.txt")
        let dotFile = desk.appendingPathComponent(".DS_Store")
        var preHiddenFile = desk.appendingPathComponent("AlreadyHidden.txt")
        try Data("hello".utf8).write(to: visibleFile)
        try Data("dot".utf8).write(to: dotFile)
        try Data("secret".utf8).write(to: preHiddenFile)
        var preRV = URLResourceValues()
        preRV.isHidden = true
        try preHiddenFile.setResourceValues(preRV)

        let broker = SystemToggleBroker(powerBroker: PowerBroker(), desktopURL: desk, hiddenStateURL: stateFile)
        XCTAssertFalse(broker.isDesktopHidden())

        func isKernelHidden(_ url: URL) -> Bool {
            var st = Darwin.stat()
            guard Darwin.lstat(url.path, &st) == 0 else { return false }
            return (st.st_flags & UInt32(UF_HIDDEN)) != 0
        }

        // 숨김 켜기: UF_HIDDEN만 적용(CreateDesktop=false 미사용 → 바탕화면 클릭·드래그 100% 유지)
        let hideRes = broker.toggle(key: "hide_desktop", value: true)
        XCTAssertEqual(hideRes["ok"] as? Bool, true)
        XCTAssertEqual(hideRes["affected_count"] as? Int, 1)
        XCTAssertTrue(broker.isDesktopHidden())
        XCTAssertTrue(isKernelHidden(visibleFile))
        XCTAssertTrue(isKernelHidden(preHiddenFile))
        let createDesktopVal = CFPreferencesCopyAppValue("CreateDesktop" as CFString, "com.apple.finder" as CFString) as? Bool
        XCTAssertNotEqual(createDesktopVal, false, "CreateDesktop=false는 바탕화면 클릭/드래그를 깨뜨리므로 절대 설정 금지")

        // 숨김 끄기: 우리가 숨긴 파일만 복원, 원래 숨겨져 있던 파일은 숨김 유지
        let showRes = broker.toggle(key: "hide_desktop", value: false)
        XCTAssertEqual(showRes["ok"] as? Bool, true)
        XCTAssertFalse(broker.isDesktopHidden())
        XCTAssertFalse(isKernelHidden(visibleFile))
        XCTAssertTrue(isKernelHidden(preHiddenFile))
        XCTAssertFalse(fm.fileExists(atPath: stateFile.path))
    }

    // MARK: - Stage 2A Shared Multiplexer & Infrastructure Tests

    func testGlobalEventTapHubSubscribeAndUnregister() {
        let tapHub = GlobalEventTapHub()
        XCTAssertEqual(tapHub.subscriberCount, 0)
        XCTAssertFalse(tapHub.isTapActive)
        XCTAssertEqual(tapHub.activeEventMask, 0)

        let scrollMask = GlobalEventTapHub.mask(for: [.scrollWheel])
        let keyMask = GlobalEventTapHub.mask(for: [.keyDown])

        let t1 = tapHub.register(owner: "modiv.input", eventsOfInterest: scrollMask, priority: 10) { _, ev in
            Unmanaged.passUnretained(ev)
        }
        let t2 = tapHub.register(owner: "modiv.window", eventsOfInterest: keyMask, priority: 5) { _, ev in
            Unmanaged.passUnretained(ev)
        }

        XCTAssertEqual(tapHub.subscriberCount, 2)
        XCTAssertEqual(tapHub.activeEventMask, scrollMask | keyMask)
        XCTAssertEqual(tapHub.registeredOwners(), ["modiv.input", "modiv.window"])

        tapHub.unregister(token: t1)
        XCTAssertEqual(tapHub.subscriberCount, 1)
        XCTAssertEqual(tapHub.activeEventMask, keyMask)

        tapHub.unregister(owner: "modiv.window")
        XCTAssertEqual(tapHub.subscriberCount, 0)
        XCTAssertFalse(tapHub.isTapActive)
        XCTAssertEqual(tapHub.activeEventMask, 0)
        _ = t2
    }

    func testPermissionCenterAllNineStatusesAndDeepLinks() {
        let center = PermissionCenter()
        let statuses = center.allStatuses()
        XCTAssertEqual(statuses.count, 9, "TCC 권한 9종을 모두 진단해야 합니다.")
        for st in statuses {
            XCTAssertTrue(st.settingsURL.absoluteString.hasPrefix("x-apple.systempreferences:"))
            XCTAssertFalse(st.titleKo.isEmpty)
            XCTAssertFalse(st.titleEn.isEmpty)
            XCTAssertFalse(st.detailKo.isEmpty)
            XCTAssertFalse(st.detailEn.isEmpty)
        }
    }

    func testPrivateAPIGuardsSafeFallback() {
        let guards = PrivateAPIGuards()
        let report = guards.capabilitiesReport()
        XCTAssertEqual(report.count, 6)

        let smc = guards.smcCapability()
        // 비특권 테스트 환경에서는 SMC 쓰기가 안전하게 차단(false)되어야 함
        if geteuid() != 0 {
            XCTAssertFalse(smc.canWrite)
            XCTAssertFalse(guards.writeSMCKey("BCLM", bytes: [80]))
        }
        // 잘못된 키 길이 방어
        XCTAssertNil(guards.readSMCKey("BAD"))
    }

    func testDemandDrivenSchedulerThreeTiers() {
        let scheduler = DemandDrivenScheduler()
        scheduler.register(owner: "modiv.stats", tier: .foreground, interval: 1.0) {}
        scheduler.register(owner: "modiv.power", tier: .foreground, interval: 1.0) {}
        scheduler.register(owner: "modiv.stats", tier: .menuBar, interval: 2.0) {}
        scheduler.register(owner: "modiv.cleaner", tier: .idle, interval: 5.0) {}

        // 초기에는 포그라운드/메뉴바 미지정 -> 활성 타이머 0 (유휴 0-Polling)
        XCTAssertEqual(scheduler.totalRegisteredJobCount(), 4)
        XCTAssertEqual(scheduler.activeJobCount(), 0)

        // 포그라운드 스튜디오 1개 진입 -> 해당 1개만 활성
        scheduler.setActiveForegroundOwner("modiv.stats")
        XCTAssertEqual(scheduler.activeJobCount(), 1)

        // 다른 스튜디오 전환 -> 여전히 포그라운드 1개만 활성
        scheduler.setActiveForegroundOwner("modiv.power")
        XCTAssertEqual(scheduler.activeJobCount(), 1)

        // 메뉴바 고정 1개 추가 -> 포그라운드 1 + 메뉴바 1 = 2개 활성
        scheduler.setMenuBarPinnedOwners(["modiv.stats"])
        XCTAssertEqual(scheduler.activeJobCount(), 2)

        // 허브 창 닫힘 -> 메뉴바 고정 1개만 유지
        scheduler.setActiveForegroundOwner(nil)
        XCTAssertEqual(scheduler.activeJobCount(), 1)

        // 전체 일시정지 -> 0
        scheduler.suspendAll()
        XCTAssertEqual(scheduler.activeJobCount(), 0)
        scheduler.resumeAll()
        XCTAssertEqual(scheduler.activeJobCount(), 1)

        // 모듈 해제 시 즉시 정리
        scheduler.unregister(owner: "modiv.stats")
        XCTAssertEqual(scheduler.activeJobCount(), 0)
        scheduler.unregister(owner: "modiv.power")
        scheduler.unregister(owner: "modiv.cleaner")
        XCTAssertEqual(scheduler.totalRegisteredJobCount(), 0)
    }
}
