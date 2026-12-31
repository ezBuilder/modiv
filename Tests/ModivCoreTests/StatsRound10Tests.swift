import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class StatsRound10Tests: XCTestCase {

    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func makeUTCDate(year: Int = 2026, month: Int = 6, day: Int = 15, hour: Int, minute: Int = 0, second: Int = 0) -> Date {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return utcCalendar.date(from: comps)!
    }

    // MARK: - 1. Threshold Alerts

    func testAlertDefaultsAreOffAndSuppressAllMetrics() {
        let cfg = StatsAlertConfig.default
        XCTAssertFalse(cfg.enabled)
        XCTAssertFalse(cfg.hasAnyEnabledRule)
        XCTAssertTrue(cfg.rules.allSatisfy { !$0.enabled })

        let engine = StatsAlertEngine()
        let t0 = makeUTCDate(hour: 12, minute: 0, second: 0)
        let extreme = StatsTelemetrySample(
            timestamp: t0,
            cpuPercent: 99,
            memoryPressurePercent: 99,
            diskFreeGB: 1,
            networkDownloadMBps: 400,
            networkUploadMBps: 100,
            cpuTempC: 105
        )
        XCTAssertTrue(engine.evaluate(sample: extreme, config: cfg, at: t0, calendar: utcCalendar).isEmpty)
        XCTAssertTrue(engine.evaluate(sample: extreme, config: cfg, at: t0.addingTimeInterval(60), calendar: utcCalendar).isEmpty)
    }

    func testAlertSustainHysteresisAndCooldownForUpperBound() {
        let engine = StatsAlertEngine()
        let rule = StatsAlertRule(
            metric: .cpu,
            enabled: true,
            threshold: 85,
            hysteresis: 10, // 해제 기준 75% 이하
            sustainSeconds: 10,
            cooldownSeconds: 120
        )
        let cfg = StatsAlertConfig(enabled: true, wakeGraceSeconds: 0, rules: [rule])
        let t0 = makeUTCDate(hour: 10, minute: 0, second: 0)

        // 0s: 임계치 초과 시작 -> 아직 10초 미달이므로 알림 없음
        let e0 = engine.evaluate(sample: StatsTelemetrySample(cpuPercent: 90), config: cfg, at: t0, calendar: utcCalendar)
        XCTAssertTrue(e0.isEmpty)

        // 5s: 아직 지속 시간 미달
        let e5 = engine.evaluate(sample: StatsTelemetrySample(cpuPercent: 92), config: cfg, at: t0.addingTimeInterval(5), calendar: utcCalendar)
        XCTAssertTrue(e5.isEmpty)

        // 10s: 지속 시간 충족 -> 1회 알림 발동
        let e10 = engine.evaluate(sample: StatsTelemetrySample(cpuPercent: 91), config: cfg, at: t0.addingTimeInterval(10), calendar: utcCalendar)
        XCTAssertEqual(e10.count, 1)
        XCTAssertEqual(e10.first?.metric, .cpu)
        XCTAssertTrue(engine.state(for: .cpu).isActive)

        // 20s: 80%로 내려왔지만 해제 기준(75%) 위 -> 활성 유지, 재알림 없음
        let e20 = engine.evaluate(sample: StatsTelemetrySample(cpuPercent: 80), config: cfg, at: t0.addingTimeInterval(20), calendar: utcCalendar)
        XCTAssertTrue(e20.isEmpty)
        XCTAssertTrue(engine.state(for: .cpu).isActive)

        // 40s: 다시 90%지만 재알림 간격(120s) 미달 -> 억제
        let e40 = engine.evaluate(sample: StatsTelemetrySample(cpuPercent: 90), config: cfg, at: t0.addingTimeInterval(40), calendar: utcCalendar)
        XCTAssertTrue(e40.isEmpty)

        // 131s: 재알림 간격(120s) 경과 후 지속 유지 -> 재알림 발동
        let e131 = engine.evaluate(sample: StatsTelemetrySample(cpuPercent: 88), config: cfg, at: t0.addingTimeInterval(131), calendar: utcCalendar)
        XCTAssertEqual(e131.count, 1)

        // 140s: 해제 기준(75%) 이하인 70% 도달 -> 경보 상태 해제
        let e140 = engine.evaluate(sample: StatsTelemetrySample(cpuPercent: 70), config: cfg, at: t0.addingTimeInterval(140), calendar: utcCalendar)
        XCTAssertTrue(e140.isEmpty)
        XCTAssertFalse(engine.state(for: .cpu).isActive)
    }

    func testAlertLowerBoundDiskFreeAndUnavailableSensorSuppressed() {
        let engine = StatsAlertEngine()
        let diskRule = StatsAlertRule(
            metric: .diskFree,
            enabled: true,
            threshold: 15, // <= 15 GB
            hysteresis: 5, // >= 20 GB 해제
            sustainSeconds: 5,
            cooldownSeconds: 60
        )
        let tempRule = StatsAlertRule(
            metric: .temperature,
            enabled: true,
            threshold: 80,
            hysteresis: 5,
            sustainSeconds: 0,
            cooldownSeconds: 60
        )
        let cfg = StatsAlertConfig(enabled: true, wakeGraceSeconds: 0, rules: [diskRule, tempRule])
        let t0 = makeUTCDate(hour: 11, minute: 0, second: 0)

        // 온도 측정 불가(nil) + 디스크 12GB
        let s0 = StatsTelemetrySample(diskFreeGB: 12, cpuTempC: nil)
        XCTAssertTrue(engine.evaluate(sample: s0, config: cfg, at: t0, calendar: utcCalendar).isEmpty)

        // 5초 지속 -> 디스크 알림만 발동, 온도는 nil이므로 절대 0으로 치지 않고 무알림
        let s5 = StatsTelemetrySample(diskFreeGB: 11, cpuTempC: Double.nan)
        let events = engine.evaluate(sample: s5, config: cfg, at: t0.addingTimeInterval(5), calendar: utcCalendar)
        XCTAssertEqual(events.map(\.metric), [.diskFree])
        XCTAssertNil(s5.cpuTempC)

        // 18GB는 히스테리시스 구간(15 < 18 < 20) -> 아직 해제 안 됨
        _ = engine.evaluate(sample: StatsTelemetrySample(diskFreeGB: 18), config: cfg, at: t0.addingTimeInterval(10), calendar: utcCalendar)
        XCTAssertTrue(engine.state(for: .diskFree).isActive)

        // 21GB 도달 -> 해제됨
        _ = engine.evaluate(sample: StatsTelemetrySample(diskFreeGB: 21), config: cfg, at: t0.addingTimeInterval(15), calendar: utcCalendar)
        XCTAssertFalse(engine.state(for: .diskFree).isActive)
    }

    func testAlertQuietHoursAndWakeGraceSuppression() {
        let engine = StatsAlertEngine()
        let rule = StatsAlertRule(metric: .cpu, enabled: true, threshold: 80, hysteresis: 5, sustainSeconds: 0, cooldownSeconds: 60)
        // 야간 걸침 방해 금지: 22:00 ~ 07:00
        let quiet = StatsQuietHours(enabled: true, startMinutes: 22 * 60, endMinutes: 7 * 60)
        let cfg = StatsAlertConfig(enabled: true, wakeGraceSeconds: 15, quietHours: quiet, rules: [rule])

        // 23:30 -> 방해 금지 시간대이므로 알림 억제
        let night = makeUTCDate(hour: 23, minute: 30)
        XCTAssertTrue(quiet.isQuiet(at: night, calendar: utcCalendar))
        XCTAssertTrue(engine.evaluate(sample: StatsTelemetrySample(cpuPercent: 95), config: cfg, at: night, calendar: utcCalendar).isEmpty)

        // 06:59 -> 여전히 방해 금지
        let earlyMorning = makeUTCDate(hour: 6, minute: 59)
        XCTAssertTrue(quiet.isQuiet(at: earlyMorning, calendar: utcCalendar))

        // 09:00 잠자기에서 깬 직후 -> 15초 유예 동안 튀는 값(98%) 억제
        let wakeAt = makeUTCDate(hour: 9, minute: 0, second: 0)
        engine.recordWake(at: wakeAt)
        XCTAssertTrue(engine.isInWakeGrace(at: wakeAt.addingTimeInterval(10), config: cfg))
        XCTAssertTrue(
            engine.evaluate(
                sample: StatsTelemetrySample(cpuPercent: 98),
                config: cfg,
                at: wakeAt.addingTimeInterval(10),
                calendar: utcCalendar
            ).isEmpty
        )

        // 유예(15초) 종료 후 16초 시점 -> 정상 알림 발동
        let afterGrace = engine.evaluate(
            sample: StatsTelemetrySample(cpuPercent: 95),
            config: cfg,
            at: wakeAt.addingTimeInterval(16),
            calendar: utcCalendar
        )
        XCTAssertEqual(afterGrace.count, 1)
    }

    func testAlertConfigLegacyPartialJSONDecode() {
        let partialJSON = #"{"enabled":true,"rules":[{"metric":"cpu","enabled":true,"threshold":90}]}"#
        let decoded = StatsAlertConfig.decodeCompatible(from: partialJSON)
        XCTAssertTrue(decoded.enabled)
        XCTAssertEqual(decoded.wakeGraceSeconds, 15)
        XCTAssertEqual(decoded.rules.count, StatsAlertMetric.allCases.count)
        XCTAssertEqual(decoded.rule(for: .cpu).threshold, 90)
        XCTAssertTrue(decoded.rule(for: .cpu).enabled)
        XCTAssertFalse(decoded.rule(for: .memory).enabled)
    }

    // MARK: - 2. Menu Bar Configuration, Preview & Legacy Compatibility

    func testMenuBarConfigSelectionOrderingDisplayStyleAndPreview() {
        var config = StatsMenuBarConfig.default
        config.setEnabled(true, for: .network)
        config.setEnabled(true, for: .temperature)
        config.setDisplayStyle(.miniGraph, for: .cpu)
        config.setDisplayStyle(.both, for: .memory)
        config.moveItem(kind: .network, offset: -2) // network를 맨 앞으로 이동

        XCTAssertEqual(config.items.first?.kind, .network)

        let sample = StatsTelemetrySample(
            cpuPercent: 42,
            memoryPressurePercent: 60,
            memoryUsedGB: 12.4,
            networkDownloadMBps: 8.5,
            networkUploadMBps: 1.2,
            cpuTempC: nil // 측정 불가
        )
        let summary = StatsMenuBarRenderer.renderSummary(
            config: config,
            sample: sample,
            histories: [.cpu: [10, 20, 40, 60, 80], .memory: [50, 55, 60, 62, 60]],
            maxLength: 80
        )
        XCTAssertTrue(summary.hasPrefix("D8.5 U1.2"))
        XCTAssertTrue(summary.contains("CPU "))
        XCTAssertTrue(summary.contains("12.4G"))
        XCTAssertTrue(summary.contains("--°C"), "측정 불가 온도는 0°C가 아니라 --°C로 표시되어야 합니다.")
        XCTAssertFalse(summary.contains("0°C"))
    }

    func testMenuBarLegacyStringAndJSONDecodeAndVaultRoundTrip() throws {
        // 옛 문자열 설정 호환
        let legacyPower = StatsMenuBarConfig.decodeCompatible(from: "power_temp")
        XCTAssertEqual(legacyPower.enabledItems.map(\.kind), [.power, .temperature])

        let legacyNet = StatsMenuBarConfig.decodeCompatible(from: "net_speed")
        XCTAssertEqual(legacyNet.enabledItems.map(\.kind), [.network])

        // 옛 JSON 포맷 호환
        let legacyJSON = #"{"metric":"cpu_only"}"#
        let fromLegacyJSON = StatsMenuBarConfig.decodeCompatible(from: legacyJSON)
        XCTAssertEqual(fromLegacyJSON.enabledItems.map(\.kind), [.cpu])

        // 부분 필드 JSON 호환
        let partialJSON = #"{"items":[{"kind":"memory","enabled":true}]}"#
        let fromPartial = StatsMenuBarConfig.decodeCompatible(from: partialJSON)
        XCTAssertEqual(fromPartial.enabledItems.map(\.kind), [.memory])
        XCTAssertEqual(fromPartial.items.count, StatsMenuBarItemKind.allCases.count)

        // VaultStorage 재시작 유지 검증 (임시 디렉토리 사용)
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-stats-vault-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let vault1 = try VaultStorage(rootURL: tmpDir)
        var saved = StatsMenuBarConfig.default
        saved.setEnabled(true, for: .diskFree)
        saved.setDisplayStyle(.both, for: .cpu)
        saved.moveItem(kind: .diskFree, offset: -3)
        let encoded = String(data: try JSONEncoder().encode(saved), encoding: .utf8)!
        try vault1.setKV(pluginID: FlagshipCatalog.statsID, key: "stats_menubar_config_v2", value: encoded)

        // 재시작 시뮬레이션: 새 VaultStorage 인스턴스로 읽기
        let vault2 = try VaultStorage(rootURL: tmpDir)
        let rawReloaded = try vault2.getKV(pluginID: FlagshipCatalog.statsID, key: "stats_menubar_config_v2")
        XCTAssertNotNil(rawReloaded)
        let reloaded = StatsMenuBarConfig.decodeCompatible(from: rawReloaded ?? "")
        XCTAssertEqual(reloaded, saved)
    }

    // MARK: - 3. Bounded 1h / 24h History Store & Rollup

    func testHistoryStoreRollupBoundsAndUnavailableTemperature() {
        let store = StatsHistoryStore(
            liveCapacity: 60,
            hourBucketCapacity: 60,
            dayBucketCapacity: 96,
            hourBucketSeconds: 60,
            dayBucketSeconds: 900
        )

        let start = makeUTCDate(year: 2026, month: 6, day: 15, hour: 0, minute: 0, second: 0)
        // 30시간 분량(1,800분, 1분 간격) 샘플 주입 -> 상한을 넘지 않고 롤업되어야 함
        for minute in 0..<1800 {
            let ts = start.addingTimeInterval(Double(minute) * 60)
            let sample = StatsTelemetrySample(
                timestamp: ts,
                cpuPercent: Double(minute % 100),
                memoryPressurePercent: 50,
                cpuTempC: nil // 측정 불가
            )
            store.record(sample)
        }

        XCTAssertEqual(store.bucketCount(for: .live), 60)
        XCTAssertEqual(store.bucketCount(for: .oneHour), 60)
        XCTAssertEqual(store.bucketCount(for: .twentyFourHours), 96)
        XCTAssertLessThanOrEqual(store.totalStoredPoints, store.maxTotalStoredPoints)
        XCTAssertTrue(store.series(for: .temperature, range: .oneHour).isEmpty, "측정 불가 온도는 0으로 집계되면 안 됩니다.")

        // 동일 1분 버킷에 20과 80을 넣으면 평균 50으로 집계되는지 검증
        let avgStore = StatsHistoryStore()
        avgStore.record(StatsTelemetrySample(timestamp: start.addingTimeInterval(10), cpuPercent: 20, cpuTempC: 60))
        avgStore.record(StatsTelemetrySample(timestamp: start.addingTimeInterval(40), cpuPercent: 80, cpuTempC: nil))
        let hourCPU = avgStore.series(for: .cpu, range: .oneHour)
        let hourTemp = avgStore.series(for: .temperature, range: .oneHour)
        XCTAssertEqual(hourCPU.count, 1)
        XCTAssertEqual(hourCPU[0], 50, accuracy: 0.001)
        XCTAssertEqual(hourTemp.count, 1)
        XCTAssertEqual(hourTemp[0], 60, accuracy: 0.001, "nil 샘플은 온도 평균을 0으로 끌어내리면 안 됩니다.")
    }

    // MARK: - 4. Low-Overhead Sampling Comparison (Before vs After)

    func testSamplingCountComparisonBeforeAndAfterWhenClosedAndAlertsOff() {
        let ticks = 20

        // 바꾸기 전(기존 방식): 화면이 닫혀 있고 알림도 꺼져 있는데 백그라운드 폴링이 계속 도는 시나리오
        var legacySamples = 0
        for _ in 0..<ticks {
            legacySamples += 1
        }

        // 바꾼 뒤: 화면 닫힘 + 메뉴바 미고정 + 알림 꺼짐 -> 측정 횟수 0
        let controller = StatsSamplingController()
        controller.updateState(isUIVisible: false, isMenuBarPinned: false, hasActiveAlerts: false)
        XCTAssertEqual(controller.currentMode, .idle)

        for _ in 0..<ticks {
            controller.handleTick(fullSample: {}, lightSample: {})
        }
        XCTAssertEqual(controller.totalSampleCount, 0, "화면 닫힘 + 알림 꺼짐 + 메뉴바 미고정 시 측정은 0회여야 합니다.")
        XCTAssertEqual(controller.skippedTickCount, ticks)
        XCTAssertLessThan(controller.totalSampleCount, legacySamples)

        // 메뉴바만 고정 시 경량 측정만 수행 (full = 0)
        controller.resetCounters()
        controller.updateState(isUIVisible: false, isMenuBarPinned: true, hasActiveAlerts: false)
        XCTAssertEqual(controller.currentMode, .menuBarOnly)
        for _ in 0..<5 {
            controller.handleTick(fullSample: {}, lightSample: {})
        }
        XCTAssertEqual(controller.fullSampleCount, 0)
        XCTAssertEqual(controller.lightSampleCount, 5)

        // 알림 켜지면 알림 감시 모드로 전환
        controller.resetCounters()
        controller.updateState(isUIVisible: false, isMenuBarPinned: false, hasActiveAlerts: true)
        XCTAssertEqual(controller.currentMode, .alertWatch)
        for _ in 0..<3 {
            controller.handleTick(fullSample: {}, lightSample: {})
        }
        XCTAssertEqual(controller.fullSampleCount, 3)

        // 알림을 다시 끄면 즉시 idle(0회)로 복귀
        controller.resetCounters()
        controller.updateState(isUIVisible: false, isMenuBarPinned: false, hasActiveAlerts: false)
        for _ in 0..<5 {
            controller.handleTick(fullSample: {}, lightSample: {})
        }
        XCTAssertEqual(controller.totalSampleCount, 0)
    }

    // MARK: - 5. 10-Language Localization Parity

    func testStatsLocalization10LanguagesParity() {
        let baseKeys = Set(L10nStatsTables.table(for: .en).keys)
        XCTAssertFalse(baseKeys.isEmpty)

        for lang in ResolvedLanguage.allCases {
            let table = L10nStatsTables.table(for: lang)
            XCTAssertEqual(Set(table.keys), baseKeys, "언어 \(lang.rawValue)의 키 집합이 en과 일치해야 합니다.")
            for (k, v) in table {
                XCTAssertFalse(v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "빈 번역: \(lang.rawValue).\(k)")
                XCTAssertEqual(L10n.t(k, lang: lang), v, "L10n.t가 \(lang.rawValue).\(k)를 반환해야 합니다.")
            }
        }
    }

    // MARK: - 6. Host Alert Notification Wiring

    @MainActor
    func testAlertHostNotifierLifecycleActivateOffAndSuspend() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-stats-notify-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let host = try PluginHost(vaultRootURL: tempRoot, keychain: InMemoryKeychainVault(), autoRestore: false)
        host.setLanguage(.ko)

        var delivered: [(title: String, message: String)] = []
        host.onNotify = { title, message in
            delivered.append((title, message))
        }

        let bridge = StatsAlertHostNotifier()
        let notifier = bridge.makeNotifier()
        let engine = StatsAlertEngine()
        let rule = StatsAlertRule(
            metric: .cpu,
            enabled: true,
            threshold: 85,
            hysteresis: 10,
            sustainSeconds: 5,
            cooldownSeconds: 60
        )
        let activeConfig = StatsAlertConfig(enabled: true, wakeGraceSeconds: 0, rules: [rule])
        let offConfig = StatsAlertConfig(enabled: false, wakeGraceSeconds: 0, rules: [rule])
        let t0 = makeUTCDate(hour: 14, minute: 0, second: 0)

        // 1) activate 전에는 이벤트가 전달돼도 host.onNotify가 불리지 않는다.
        let preEvent = StatsAlertEvent(metric: .cpu, value: 92, threshold: 85, sustainedSeconds: 5, timestamp: t0)
        notifier(preEvent)
        XCTAssertTrue(delivered.isEmpty)

        // 2) activate(host:) 후 임계치 초과 이벤트 발생 -> host.onNotify가 정확히 한 번 불린다.
        bridge.activate(host: host)
        // 중복 activate 호출에도 알림이 두 번 나가지 않는다.
        bridge.activate(host: host)
        _ = engine.evaluate(sample: StatsTelemetrySample(cpuPercent: 90), config: activeConfig, at: t0, calendar: utcCalendar)
        let fired = engine.evaluate(sample: StatsTelemetrySample(cpuPercent: 93), config: activeConfig, at: t0.addingTimeInterval(6), calendar: utcCalendar)
        XCTAssertEqual(fired.count, 1)
        for ev in fired { notifier(ev) }
        XCTAssertEqual(delivered.count, 1)
        XCTAssertEqual(delivered[0].title, L10n.t("stats.alerts.banner_title", lang: .ko))
        XCTAssertTrue(delivered[0].message.contains("93.0%"))

        // 3) 알림 꺼짐 상태에서는 이벤트가 발생하지 않고 host.onNotify도 불리지 않는다.
        let offEvents = engine.evaluate(sample: StatsTelemetrySample(cpuPercent: 98), config: offConfig, at: t0.addingTimeInterval(120), calendar: utcCalendar)
        for ev in offEvents { notifier(ev) }
        XCTAssertEqual(delivered.count, 1)

        // 4) suspend() 이후에는 이벤트가 전달돼도 host.onNotify가 불리지 않는다.
        bridge.suspend()
        _ = engine.evaluate(sample: StatsTelemetrySample(cpuPercent: 96), config: activeConfig, at: t0.addingTimeInterval(180), calendar: utcCalendar)
        let afterSuspendEvents = engine.evaluate(sample: StatsTelemetrySample(cpuPercent: 96), config: activeConfig, at: t0.addingTimeInterval(186), calendar: utcCalendar)
        XCTAssertEqual(afterSuspendEvents.count, 1)
        for ev in afterSuspendEvents { notifier(ev) }
        XCTAssertEqual(delivered.count, 1)

        // 5) teardown() 이후에도 불리지 않는다.
        bridge.teardown()
        notifier(preEvent)
        XCTAssertEqual(delivered.count, 1)

        // 6) 다시 activate(host:) 하면 정상적으로 1회 전달된다.
        bridge.activate(host: host)
        notifier(preEvent)
        XCTAssertEqual(delivered.count, 2)
    }
}
