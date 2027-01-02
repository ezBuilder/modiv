import Foundation
import Network
import XCTest
@testable import ModivBrokers

final class StatsVitalsDiagnosisTests: XCTestCase {

    // MARK: - Responsibility PID Aggregation, Sorting, EMA, and Protection

    func testResponsibilityAggregationMergesHelpersSortsAndProtectsSystemApps() {
        let selfPID: pid_t = 9001
        let samples: [StatsProcessResourceSample] = [
            // Chrome main + 2 helper processes -> single parent app
            StatsProcessResourceSample(
                pid: 100,
                name: "Google Chrome",
                bundleIdentifier: "com.google.Chrome",
                bundlePath: "/Applications/Google Chrome.app",
                memoryBytes: 600_000_000,
                cpuPercent: 8.0
            ),
            StatsProcessResourceSample(
                pid: 101,
                name: "Google Chrome Helper (Renderer)",
                bundleIdentifier: "com.google.Chrome.helper.renderer",
                bundlePath: "/Applications/Google Chrome.app/Contents/Frameworks/Helper.app",
                memoryBytes: 1_200_000_000,
                cpuPercent: 18.5
            ),
            StatsProcessResourceSample(
                pid: 102,
                name: "Google Chrome Helper (GPU)",
                bundleIdentifier: "com.google.Chrome.helper.gpu",
                bundlePath: "/Applications/Google Chrome.app/Contents/Frameworks/GPU.app",
                memoryBytes: 400_000_000,
                cpuPercent: 6.5
            ),
            // Finder (protected)
            StatsProcessResourceSample(
                pid: 200,
                name: "Finder",
                bundleIdentifier: "com.apple.finder",
                bundlePath: "/System/Library/CoreServices/Finder.app",
                memoryBytes: 300_000_000,
                cpuPercent: 2.0
            ),
            // WindowServer (protected)
            StatsProcessResourceSample(
                pid: 201,
                name: "WindowServer",
                bundleIdentifier: "com.apple.WindowServer",
                bundlePath: "/System/Library/CoreServices/WindowServer",
                memoryBytes: 900_000_000,
                cpuPercent: 12.0
            ),
            // Current process (self-protected)
            StatsProcessResourceSample(
                pid: selfPID,
                name: "Modiv",
                bundleIdentifier: "app.ezbuilder.modiv",
                bundlePath: "/Applications/Modiv.app",
                memoryBytes: 120_000_000,
                cpuPercent: 1.0
            ),
            // Electron app + renderer
            StatsProcessResourceSample(
                pid: 300,
                name: "Code",
                bundleIdentifier: "com.microsoft.VSCode",
                bundlePath: "/Applications/Visual Studio Code.app",
                memoryBytes: 500_000_000,
                cpuPercent: 20.0
            ),
            StatsProcessResourceSample(
                pid: 301,
                name: "Code Helper (Renderer)",
                bundleIdentifier: "com.microsoft.VSCode.helper",
                bundlePath: "/Applications/Visual Studio Code.app",
                memoryBytes: 1_000_000_000,
                cpuPercent: 25.0
            )
        ]

        let result = StatsResponsibilityAggregator.aggregate(
            samples: samples,
            topCount: 3,
            currentPID: selfPID
        ) { sample in
            switch sample.pid {
            case 100, 101, 102:
                return StatsResponsibleAppIdentity(
                    responsiblePID: 100,
                    name: "Google Chrome",
                    bundleIdentifier: "com.google.Chrome",
                    bundlePath: "/Applications/Google Chrome.app"
                )
            case 300, 301:
                return StatsResponsibleAppIdentity(
                    responsiblePID: 300,
                    name: "Visual Studio Code",
                    bundleIdentifier: "com.microsoft.VSCode",
                    bundlePath: "/Applications/Visual Studio Code.app"
                )
            default:
                return StatsResponsibleAppIdentity(
                    responsiblePID: sample.pid,
                    name: sample.name,
                    bundleIdentifier: sample.bundleIdentifier,
                    bundlePath: sample.bundlePath
                )
            }
        }

        // Top 3 memory: Chrome (2.2 GB), VSCode (1.5 GB), WindowServer (0.9 GB)
        XCTAssertEqual(result.topMemoryApps.map(\.name), ["Google Chrome", "Visual Studio Code", "WindowServer"])
        XCTAssertEqual(result.topMemoryApps[0].memoryBytes, 2_200_000_000)
        XCTAssertEqual(result.topMemoryApps[0].processCount, 3)
        XCTAssertTrue(result.topMemoryApps[0].canQuit)
        XCTAssertEqual(result.topMemoryApps[1].memoryBytes, 1_500_000_000)
        XCTAssertEqual(result.topMemoryApps[1].processCount, 2)
        XCTAssertFalse(result.topMemoryApps[2].canQuit)

        // Top 3 CPU: VSCode (45%), Chrome (33%), WindowServer (12%)
        XCTAssertEqual(result.topCPUApps.map(\.name), ["Visual Studio Code", "Google Chrome", "WindowServer"])
        XCTAssertEqual(result.topCPUApps[0].cpuPercent, 45.0, accuracy: 0.001)
        XCTAssertEqual(result.topCPUApps[1].cpuPercent, 33.0, accuracy: 0.001)

        // Finder and self PID must have canQuit = false
        let finder = result.allApps.first { $0.bundleIdentifier == "com.apple.finder" }
        XCTAssertEqual(finder?.canQuit, false)
        let selfApp = result.allApps.first { $0.pid == selfPID }
        XCTAssertEqual(selfApp?.canQuit, false)
    }

    func testResponsibilityAggregatorEMASmoothing() {
        // Pure EMA helper check: 0.65 * 40 + 0.35 * 80 = 26 + 28 = 54
        XCTAssertEqual(
            StatsResponsibilityAggregator.smoothEMA(previous: nil, current: 40.0),
            40.0,
            accuracy: 0.001
        )
        XCTAssertEqual(
            StatsResponsibilityAggregator.smoothEMA(previous: 40.0, current: 80.0),
            54.0,
            accuracy: 0.001
        )

        var aggregator = StatsResponsibilityAggregator()
        let tick1 = [
            StatsProcessResourceSample(
                pid: 500,
                name: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                bundlePath: "/Applications/Xcode.app",
                memoryBytes: 2_000_000_000,
                cpuPercent: 40.0
            )
        ]
        let tick2 = [
            StatsProcessResourceSample(
                pid: 500,
                name: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                bundlePath: "/Applications/Xcode.app",
                memoryBytes: 2_000_000_000,
                cpuPercent: 80.0
            )
        ]

        let identityResolver: (StatsProcessResourceSample) -> StatsResponsibleAppIdentity = { sample in
            StatsResponsibleAppIdentity(
                responsiblePID: sample.pid,
                name: sample.name,
                bundleIdentifier: sample.bundleIdentifier,
                bundlePath: sample.bundlePath
            )
        }

        let first = aggregator.aggregateWithEMA(samples: tick1, topCount: 3, currentPID: 9999, resolver: identityResolver)
        XCTAssertEqual(first.topCPUApps.first?.cpuPercent ?? -1, 40.0, accuracy: 0.001)

        let second = aggregator.aggregateWithEMA(samples: tick2, topCount: 3, currentPID: 9999, resolver: identityResolver)
        XCTAssertEqual(second.topCPUApps.first?.cpuPercent ?? -1, 54.0, accuracy: 0.001)

        aggregator.resetEMA()
        let afterReset = aggregator.aggregateWithEMA(samples: tick2, topCount: 3, currentPID: 9999, resolver: identityResolver)
        XCTAssertEqual(afterReset.topCPUApps.first?.cpuPercent ?? -1, 80.0, accuracy: 0.001)
    }

    // MARK: - Storage Diagnosis Boundary Tests

    func testStorageDiagnosisBoundariesAndExternalVolumes() {
        // < 10% free -> critical even when >= 15 GB
        let lowRatio = StatsVitalsDiagnoser.diagnoseStorage(
            StatsStorageDiagnosisInput(freeGB: 49.0, totalGB: 500.0, externalVolumeCount: 2)
        )
        XCTAssertEqual(lowRatio.verdict, .critical)
        XCTAssertEqual(lowRatio.actions, [.openStorageSettings, .ejectExternalVolumes(count: 2)])
        XCTAssertTrue(lowRatio.detail.contains("외장 볼륨 2개"))

        // < 15 GB free -> critical even when >= 10%
        let lowAbsolute = StatsVitalsDiagnoser.diagnoseStorage(
            StatsStorageDiagnosisInput(freeGB: 14.9, totalGB: 100.0, externalVolumeCount: 0)
        )
        XCTAssertEqual(lowAbsolute.verdict, .critical)
        XCTAssertEqual(lowAbsolute.actions, [.openStorageSettings])

        // 15 GB / 100 GB (15%) -> caution
        let cautionLow = StatsVitalsDiagnoser.diagnoseStorage(
            StatsStorageDiagnosisInput(freeGB: 15.0, totalGB: 100.0)
        )
        XCTAssertEqual(cautionLow.verdict, .caution)

        // 19.9% -> caution
        let cautionHigh = StatsVitalsDiagnoser.diagnoseStorage(
            StatsStorageDiagnosisInput(freeGB: 19.9, totalGB: 100.0)
        )
        XCTAssertEqual(cautionHigh.verdict, .caution)

        // 20.0% and >= 15 GB -> good
        let good = StatsVitalsDiagnoser.diagnoseStorage(
            StatsStorageDiagnosisInput(freeGB: 20.0, totalGB: 100.0)
        )
        XCTAssertEqual(good.verdict, .good)

        // Invalid / nil -> unknown
        let unknown = StatsVitalsDiagnoser.diagnoseStorage(
            StatsStorageDiagnosisInput(freeGB: nil, totalGB: 500.0)
        )
        XCTAssertEqual(unknown.verdict, .unknown)
    }

    // MARK: - Memory Diagnosis Boundary Tests

    func testMemoryDiagnosisPressureLevelsAndActions() {
        let userApp = StatsAppAttribution(
            id: "com.google.chrome",
            name: "Google Chrome",
            bundleIdentifier: "com.google.Chrome",
            bundlePath: "/Applications/Google Chrome.app",
            pid: 100,
            memoryBytes: 4_000_000_000,
            canQuit: true
        )
        let finderApp = StatsAppAttribution(
            id: "com.apple.finder",
            name: "Finder",
            bundleIdentifier: "com.apple.finder",
            bundlePath: "/System/Library/CoreServices/Finder.app",
            pid: 200,
            memoryBytes: 500_000_000,
            canQuit: false
        )

        let good = StatsVitalsDiagnoser.diagnoseMemory(
            StatsMemoryDiagnosisInput(pressureLevel: 1, usedGB: 10.5, totalGB: 32, topApps: [userApp, finderApp]),
            currentPID: 9999
        )
        XCTAssertEqual(good.verdict, .good)
        XCTAssertTrue(good.detail.contains("10.5"))
        XCTAssertTrue(good.actions.contains(.showApp(userApp)))
        XCTAssertTrue(good.actions.contains(.quitApp(userApp)))
        XCTAssertTrue(good.actions.contains(.showApp(finderApp)))
        XCTAssertFalse(good.actions.contains(.quitApp(finderApp)))
        XCTAssertTrue(good.actions.contains(.openActivityMonitorMemory))

        let caution = StatsVitalsDiagnoser.diagnoseMemory(
            StatsMemoryDiagnosisInput(pressureLevel: 2, usedGB: 24.0, totalGB: 32)
        )
        XCTAssertEqual(caution.verdict, .caution)

        let critical = StatsVitalsDiagnoser.diagnoseMemory(
            StatsMemoryDiagnosisInput(pressureLevel: 4, usedGB: 30.5, totalGB: 32)
        )
        XCTAssertEqual(critical.verdict, .critical)

        let unknown = StatsVitalsDiagnoser.diagnoseMemory(
            StatsMemoryDiagnosisInput(pressureLevel: nil, usedGB: nil, totalGB: nil)
        )
        XCTAssertEqual(unknown.verdict, .unknown)
    }

    // MARK: - CPU Diagnosis Boundary & Thermal Escalation Tests

    func testCPUDiagnosisBoundariesAndThermalEscalation() {
        let good = StatsVitalsDiagnoser.diagnoseCPU(
            StatsCPUDiagnosisInput(usagePercent: 34.9, thermalState: .nominal)
        )
        XCTAssertEqual(good.verdict, .good)
        XCTAssertTrue(good.actions.contains(.openActivityMonitorCPU))

        let fairNoEscalation = StatsVitalsDiagnoser.diagnoseCPU(
            StatsCPUDiagnosisInput(usagePercent: 20.0, thermalState: .fair)
        )
        XCTAssertEqual(fairNoEscalation.verdict, .good)

        let caution = StatsVitalsDiagnoser.diagnoseCPU(
            StatsCPUDiagnosisInput(usagePercent: 35.0, thermalState: .nominal)
        )
        XCTAssertEqual(caution.verdict, .caution)

        let cautionUpper = StatsVitalsDiagnoser.diagnoseCPU(
            StatsCPUDiagnosisInput(usagePercent: 69.9, thermalState: .nominal)
        )
        XCTAssertEqual(cautionUpper.verdict, .caution)

        let critical = StatsVitalsDiagnoser.diagnoseCPU(
            StatsCPUDiagnosisInput(usagePercent: 70.0, thermalState: .nominal)
        )
        XCTAssertEqual(critical.verdict, .critical)

        // Thermal escalation: .serious escalates .good -> .caution, .caution -> .critical
        let escalatedFromGood = StatsVitalsDiagnoser.diagnoseCPU(
            StatsCPUDiagnosisInput(usagePercent: 18.0, thermalState: .serious)
        )
        XCTAssertEqual(escalatedFromGood.verdict, .caution)

        let escalatedFromCaution = StatsVitalsDiagnoser.diagnoseCPU(
            StatsCPUDiagnosisInput(usagePercent: 45.0, thermalState: .serious)
        )
        XCTAssertEqual(escalatedFromCaution.verdict, .critical)

        // Thermal .critical always escalates to .critical
        let escalatedThermalCritical = StatsVitalsDiagnoser.diagnoseCPU(
            StatsCPUDiagnosisInput(usagePercent: 10.0, thermalState: .critical)
        )
        XCTAssertEqual(escalatedThermalCritical.verdict, .critical)
    }

    // MARK: - Network Reachability & Speed Interpretation Tests

    func testNetworkReachabilityAndSpeedInterpretation() {
        XCTAssertEqual(
            StatsVitalsDiagnoser.resolveReachability(pathStatus: .satisfied, captiveOutcome: .notChecked),
            .online
        )
        XCTAssertEqual(
            StatsVitalsDiagnoser.resolveReachability(pathStatus: .satisfied, captiveOutcome: .reachable(latencyMs: 14)),
            .online
        )
        XCTAssertEqual(
            StatsVitalsDiagnoser.resolveReachability(pathStatus: .satisfied, captiveOutcome: .unreachable),
            .noInternet
        )
        XCTAssertEqual(
            StatsVitalsDiagnoser.resolveReachability(pathStatus: .satisfied, captiveOutcome: .checking),
            .checking
        )
        XCTAssertEqual(
            StatsVitalsDiagnoser.resolveReachability(pathStatus: .unsatisfied, captiveOutcome: .reachable(latencyMs: 10)),
            .offline
        )
        XCTAssertEqual(
            StatsVitalsDiagnoser.resolveReachability(pathStatus: .requiresConnection, captiveOutcome: .notChecked),
            .checking
        )

        // Captive response parser
        XCTAssertTrue(
            StatsCaptiveReachabilityChecker.isSuccessResponse(
                statusCode: 200,
                body: "<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>"
            )
        )
        XCTAssertFalse(
            StatsCaptiveReachabilityChecker.isSuccessResponse(statusCode: 302, body: "Redirecting to portal")
        )

        // Download speed plain-language boundaries
        XCTAssertEqual(StatsVitalsDiagnoser.interpretDownloadSpeed(mbps: 0.0).tier, .slow)
        XCTAssertEqual(StatsVitalsDiagnoser.interpretDownloadSpeed(mbps: 4.9).tier, .slow)
        XCTAssertEqual(StatsVitalsDiagnoser.interpretDownloadSpeed(mbps: 5.0).tier, .basic)
        XCTAssertEqual(StatsVitalsDiagnoser.interpretDownloadSpeed(mbps: 24.9).tier, .basic)
        XCTAssertEqual(StatsVitalsDiagnoser.interpretDownloadSpeed(mbps: 25.0).tier, .comfortable)
        XCTAssertEqual(StatsVitalsDiagnoser.interpretDownloadSpeed(mbps: 99.9).tier, .comfortable)
        XCTAssertEqual(StatsVitalsDiagnoser.interpretDownloadSpeed(mbps: 100.0).tier, .abundant)

        // Full network card diagnosis
        let onlineCard = StatsVitalsDiagnoser.diagnoseNetwork(
            StatsNetworkDiagnosisInput(
                pathStatus: .satisfied,
                captiveOutcome: .reachable(latencyMs: 12),
                downloadMbps: 145.0,
                interfaceName: "en0"
            )
        )
        XCTAssertEqual(onlineCard.verdict, .good)
        XCTAssertTrue(onlineCard.detail.contains("12 ms"))
        XCTAssertTrue(onlineCard.detail.contains("대용량·4K 여유"))
        XCTAssertEqual(onlineCard.actions, [.runSpeedTest, .openActivityMonitorNetwork])

        let noInternetCard = StatsVitalsDiagnoser.diagnoseNetwork(
            StatsNetworkDiagnosisInput(pathStatus: .satisfied, captiveOutcome: .unreachable)
        )
        XCTAssertEqual(noInternetCard.verdict, .caution)

        let offlineCard = StatsVitalsDiagnoser.diagnoseNetwork(
            StatsNetworkDiagnosisInput(pathStatus: .unsatisfied)
        )
        XCTAssertEqual(offlineCard.verdict, .critical)
    }

    // MARK: - StatsAppQuickAction Safety Guard Tests

    func testQuickActionBlocksProtectedAppsAndAllowsRegularApps() {
        let selfPID: pid_t = 7777
        let protectedApps: [StatsAppAttribution] = [
            StatsAppAttribution(
                id: "com.apple.finder",
                name: "Finder",
                bundleIdentifier: "com.apple.finder",
                bundlePath: "/System/Library/CoreServices/Finder.app",
                pid: 300,
                canQuit: true
            ),
            StatsAppAttribution(
                id: "com.apple.loginwindow",
                name: "loginwindow",
                bundleIdentifier: "com.apple.loginwindow",
                bundlePath: "/System/Library/CoreServices/loginwindow.app",
                pid: 120,
                canQuit: true
            ),
            StatsAppAttribution(
                id: "com.apple.windowserver",
                name: "WindowServer",
                bundleIdentifier: "com.apple.WindowServer",
                bundlePath: nil,
                pid: 130,
                canQuit: true
            ),
            StatsAppAttribution(
                id: "app.ezbuilder.modiv",
                name: "Modiv",
                bundleIdentifier: "app.ezbuilder.modiv",
                bundlePath: "/Applications/Modiv.app",
                pid: selfPID,
                canQuit: true
            )
        ]

        for app in protectedApps {
            var called = false
            let outcome = StatsAppQuickAction.quitApp(app, currentPID: selfPID) { _ in
                called = true
                return true
            }
            if case .blockedProtectedApp = outcome {
                // Expected
            } else {
                XCTFail("Expected blockedProtectedApp for \(app.name), got \(outcome)")
            }
            XCTAssertFalse(called, "Terminator must not be called for protected app \(app.name)")
        }

        let regularApp = StatsAppAttribution(
            id: "com.tinyspeck.slackmacgap",
            name: "Slack",
            bundleIdentifier: "com.tinyspeck.slackmacgap",
            bundlePath: "/Applications/Slack.app",
            pid: 4567,
            canQuit: true
        )
        var terminatedID: String?
        let allowed = StatsAppQuickAction.quitApp(regularApp, currentPID: selfPID) { target in
            terminatedID = target.id
            return true
        }
        XCTAssertEqual(allowed, .succeeded)
        XCTAssertEqual(terminatedID, regularApp.id)
    }

    // MARK: - Read-Only Privacy Access Summary Tests

    func testPrivacyAccessSummaryMergesHardwareAndReadOnlyAppEntries() {
        let hw = HardwarePrivacySnapshot(microphoneActive: true, cameraActive: false)
        let summary = StatsPrivacyAccessSummary.build(
            hardware: hw,
            currentAccessibilityTrusted: true,
            currentInputMonitoringTrusted: false,
            runningApps: [
                StatsPrivacyAppEntry(
                    name: "Raycast",
                    bundleIdentifier: "com.raycast.macos",
                    pid: 501,
                    capabilities: [.accessibility]
                ),
                StatsPrivacyAppEntry(
                    name: "Raycast",
                    bundleIdentifier: "com.raycast.macos",
                    pid: 501,
                    capabilities: [.inputMonitoring]
                ),
                StatsPrivacyAppEntry(
                    name: "BetterTouchTool",
                    bundleIdentifier: "com.hegenberg.BetterTouchTool",
                    pid: 502,
                    capabilities: [.accessibility]
                ),
                StatsPrivacyAppEntry(
                    name: "IgnoredNoCap",
                    bundleIdentifier: "com.example.none",
                    pid: 503,
                    capabilities: []
                )
            ]
        )

        XCTAssertTrue(summary.isAnyHardwareActive)
        XCTAssertTrue(summary.microphoneActive)
        XCTAssertFalse(summary.cameraActive)
        XCTAssertTrue(summary.currentProcessAccessibilityTrusted)
        XCTAssertFalse(summary.currentProcessInputMonitoringTrusted)
        XCTAssertEqual(summary.observedApps.map(\.name), ["BetterTouchTool", "Raycast"])
        XCTAssertEqual(summary.accessibilityApps.count, 2)
        XCTAssertEqual(summary.inputMonitoringApps.map(\.name), ["Raycast"])
    }
}
