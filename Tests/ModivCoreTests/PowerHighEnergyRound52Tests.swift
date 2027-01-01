import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class PowerHighEnergyRound52Tests: XCTestCase {
    private var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func testActivityScoreIncreasesWithCPUThreadsAndMemory() {
        let low = HighEnergyAppEvaluator.computeActivityScore(cpuPercent: 1.0, threads: 4, memoryMB: 120)
        let highCPU = HighEnergyAppEvaluator.computeActivityScore(cpuPercent: 45.0, threads: 4, memoryMB: 120)
        let highThreads = HighEnergyAppEvaluator.computeActivityScore(cpuPercent: 1.0, threads: 64, memoryMB: 120)
        let highMem = HighEnergyAppEvaluator.computeActivityScore(cpuPercent: 1.0, threads: 4, memoryMB: 4096)

        XCTAssertGreaterThan(highCPU, low)
        XCTAssertGreaterThan(highThreads, low)
        XCTAssertGreaterThan(highMem, low)
        XCTAssertEqual(HighEnergyAppEvaluator.computeActivityScore(cpuPercent: -5, threads: -3, memoryMB: -100), 0)
    }

    func testParsePSOutputSkipsHeaderAndMalformedLines() {
        let ps = """
          PID   UID  %CPU    RSS COMM
            1     0   0.5   8192 /sbin/launchd
          500   501  12.4 524288 /Applications/Safari.app/Contents/MacOS/Safari
          bad  line  here
          501   501  42.0 1048576 /Applications/Xcode.app/Contents/MacOS/Xcode
          502   501  99.0 262144 /Applications/Modiv.app/Contents/MacOS/Modiv
          503   501  88.0 262144 /System/Library/CoreServices/Finder.app/Contents/MacOS/Finder
          504   502  77.0 262144 /Applications/OtherUserApp.app/Contents/MacOS/OtherUserApp
        """
        let bundleMap: [Int32: String] = [
            500: "com.apple.Safari",
            501: "com.apple.dt.Xcode",
            502: "app.ezbuilder.modiv",
            503: "com.apple.finder",
            504: "com.example.other"
        ]
        let regularPIDs: Set<Int32> = [500, 501, 502, 503, 504]

        let result = HighEnergyAppEvaluator.parsePSOutput(
            ps,
            currentUID: 501,
            selfPID: 999,
            selfBundleID: "app.ezbuilder.modiv",
            bundleIDByPID: bundleMap,
            regularAppPIDs: regularPIDs,
            limit: 5
        )

        XCTAssertEqual(result.map(\.name), ["Xcode", "Safari"])
        XCTAssertEqual(result[0].pid, 501)
        XCTAssertEqual(result[1].pid, 500)
        XCTAssertGreaterThan(result[0].activityScore, result[1].activityScore)
    }

    func testExclusionRulesBlockSystemSelfNonRegularAndOtherUsers() {
        let samples: [HighEnergyAppSample] = [
            HighEnergyAppSample(pid: 0, name: "kernel_task", cpuPercent: 90, ownedByCurrentUser: true, isRegularApp: true),
            HighEnergyAppSample(pid: 1, name: "launchd", cpuPercent: 80, ownedByCurrentUser: true, isRegularApp: true),
            HighEnergyAppSample(pid: 100, name: "WindowServer", cpuPercent: 75, ownedByCurrentUser: true, isRegularApp: true),
            HighEnergyAppSample(pid: 101, name: "Control Center", bundleIdentifier: "com.apple.controlcenter", cpuPercent: 30, ownedByCurrentUser: true, isRegularApp: true),
            HighEnergyAppSample(pid: 102, name: "Modiv", bundleIdentifier: "app.ezbuilder.modiv", cpuPercent: 60, ownedByCurrentUser: true, isRegularApp: true),
            HighEnergyAppSample(pid: 103, name: "Modiv Helper", bundleIdentifier: "app.ezbuilder.modiv.helper", cpuPercent: 55, ownedByCurrentUser: true, isRegularApp: true),
            HighEnergyAppSample(pid: 104, name: "CurrentProc", bundleIdentifier: "com.example.samepid", cpuPercent: 50, ownedByCurrentUser: true, isRegularApp: true),
            HighEnergyAppSample(pid: 105, name: "BackgroundDaemon", bundleIdentifier: "com.example.daemon", cpuPercent: 45, ownedByCurrentUser: true, isRegularApp: false),
            HighEnergyAppSample(pid: 106, name: "OtherUserApp", bundleIdentifier: "com.example.other", cpuPercent: 40, ownedByCurrentUser: false, isRegularApp: true),
            HighEnergyAppSample(pid: 200, name: "Chrome", bundleIdentifier: "com.google.Chrome", cpuPercent: 25, threads: 30, memoryMB: 1500, ownedByCurrentUser: true, isRegularApp: true),
            HighEnergyAppSample(pid: 201, name: "Safari", bundleIdentifier: "com.apple.Safari", cpuPercent: 18, threads: 16, memoryMB: 800, ownedByCurrentUser: true, isRegularApp: true)
        ]

        let ranked = HighEnergyAppEvaluator.rankAndFilter(
            samples,
            selfPID: 104,
            selfBundleID: "app.ezbuilder.modiv",
            limit: 10
        )

        XCTAssertEqual(ranked.map(\.name), ["Chrome", "Safari"])
    }

    func testSortingTieBreakersAndLimit() {
        let a = HighEnergyAppSample(pid: 10, name: "Beta", cpuPercent: 10, threads: 0, memoryMB: 512, activityScore: 10.0)
        let b = HighEnergyAppSample(pid: 11, name: "Alpha", cpuPercent: 10, threads: 0, memoryMB: 512, activityScore: 10.0)
        let c = HighEnergyAppSample(pid: 12, name: "Gamma", cpuPercent: 12, threads: 0, memoryMB: 256, activityScore: 10.0)
        let d = HighEnergyAppSample(pid: 13, name: "Delta", cpuPercent: 5, threads: 0, memoryMB: 1024, activityScore: 20.0)

        let top3 = HighEnergyAppEvaluator.rankAndFilter(
            [a, b, c, d],
            selfPID: 999,
            selfBundleID: "app.ezbuilder.modiv",
            limit: 3
        )
        XCTAssertEqual(top3.map(\.name), ["Delta", "Gamma", "Alpha"])
    }

    func testHighEnergyLocalizationTenLanguageParity() {
        let expectedKeys: Set<String> = [
            "power.energy.title",
            "power.energy.estimate_badge",
            "power.energy.subtitle",
            "power.energy.empty",
            "power.energy.score_label",
            "power.energy.metrics_fmt",
            "power.energy.quit_button",
            "power.energy.confirm_title",
            "power.energy.confirm_message",
            "power.energy.confirm_action",
            "power.energy.cancel_action",
            "power.energy.quit_requested_toast",
            "power.energy.quit_already_gone_toast",
            "power.energy.quit_blocked_toast",
            "power.energy.quit_failed_toast"
        ]
        for lang in ResolvedLanguage.allCases {
            let tbl = L10nPowerTables.table(for: lang)
            for key in expectedKeys {
                let value = tbl[key]
                XCTAssertNotNil(value, "Missing \(key) in \(lang)")
                XCTAssertFalse(value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true, "Empty \(key) in \(lang)")
            }
        }
    }

    func testNoForceTerminateOrSigkillInHighEnergyLogic() throws {
        let url = packageRoot
            .appendingPathComponent("Sources/ModivBrokers/PowerHighEnergyLogic.swift")
        let content = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(content.contains("forceTerminate("), "Force terminate is forbidden")
        XCTAssertFalse(content.contains("SIGKILL"), "SIGKILL is forbidden")
    }
}
