import CoreGraphics
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

// MARK: - Fake Backend (Zero Real Display Mutations)

private final class FakeProfileApplyBackend: DisplayProfileApplyBackend, @unchecked Sendable {
    struct BrightnessCall: Equatable { let displayID: UInt32; let value: Float }
    struct ContrastCall: Equatable { let displayID: UInt32; let value: Int }
    struct InputCall: Equatable { let displayID: UInt32; let source: DisplayInputSource }
    struct ModeCall: Equatable { let displayID: UInt32; let width: Int; let height: Int; let isHiDPI: Bool; let refreshRate: Double }

    var brightnessResult: [UInt32: Bool] = [:]
    var contrastResult: [UInt32: Bool] = [:]
    var inputResult: [UInt32: Bool] = [:]
    var modeResult: [UInt32: Bool] = [:]

    var defaultResult: Bool = true

    var nodes: [DisplayTopologyNode] = []
    var brightnessCalls: [BrightnessCall] = []
    var contrastCalls: [ContrastCall] = []
    var inputCalls: [InputCall] = []
    var modeCalls: [ModeCall] = []
    var syncedTargets: [(displayID: UInt32, brightness: Float, contrast: Int)] = []

    func connectedNodes() -> [DisplayTopologyNode] {
        nodes
    }

    func setBrightness(_ value: Float, for displayID: UInt32, node: DisplayTopologyNode) -> Bool {
        brightnessCalls.append(.init(displayID: displayID, value: value))
        return brightnessResult[displayID] ?? defaultResult
    }

    func setContrast(_ value: Int, for displayID: UInt32, node: DisplayTopologyNode) -> Bool {
        contrastCalls.append(.init(displayID: displayID, value: value))
        return contrastResult[displayID] ?? defaultResult
    }

    func switchInputSource(_ source: DisplayInputSource, for displayID: UInt32, node: DisplayTopologyNode) -> Bool {
        inputCalls.append(.init(displayID: displayID, source: source))
        return inputResult[displayID] ?? defaultResult
    }

    func applyMode(width: Int, height: Int, isHiDPI: Bool, refreshRate: Double, for displayID: UInt32, node: DisplayTopologyNode) -> Bool {
        modeCalls.append(.init(displayID: displayID, width: width, height: height, isHiDPI: isHiDPI, refreshRate: refreshRate))
        return modeResult[displayID] ?? defaultResult
    }

    func didApplyProfileBrightness(brightness: Float, contrast: Int, for node: DisplayTopologyNode) {
        syncedTargets.append((node.id, brightness, contrast))
    }
}

final class DisplayRound13Tests: XCTestCase {

    // MARK: - Helpers

    private func makeNode(
        id: UInt32,
        name: String,
        originX: Double = 0,
        originY: Double = 0,
        width: Int = 2560,
        height: Int = 1440,
        isBuiltIn: Bool = false,
        supportsDDC: Bool = true,
        controlMethod: BrightnessControlMethod = .ddcHardware,
        vendor: UInt32 = 0x10AC,
        model: UInt32 = 0xA123,
        serial: UInt32 = 0x0001
    ) -> DisplayTopologyNode {
        let key = DisplayRestoreDecisionEngine.persistentKey(
            vendor: vendor,
            model: model,
            serial: serial,
            name: name
        )
        return DisplayTopologyNode(
            id: id,
            name: name,
            originX: originX,
            originY: originY,
            width: width,
            height: height,
            pixelWidth: width * 2,
            pixelHeight: height * 2,
            isHiDPI: true,
            isBuiltIn: isBuiltIn,
            isMain: id == 1,
            refreshRate: 60,
            brightness: 0.7,
            contrast: 75,
            speakerVolume: 50,
            supportsDDC: supportsDDC,
            controlMethod: controlMethod,
            activeInput: isBuiltIn ? nil : .usbC,
            vendorNumber: vendor,
            modelNumber: model,
            serialNumber: serial,
            persistentKey: key
        )
    }

    private func makeProfileItem(
        from node: DisplayTopologyNode,
        brightness: Float = 0.6,
        contrast: Int = 70,
        input: DisplayInputSource? = .displayPort1,
        instanceIndex: Int = 0
    ) -> DisplayProfileItem {
        DisplayProfileItem(
            displayID: node.id,
            displayName: node.name,
            width: node.width,
            height: node.height,
            isHiDPI: node.isHiDPI,
            refreshRate: node.refreshRate,
            originX: Int(node.originX),
            originY: Int(node.originY),
            brightness: brightness,
            contrast: contrast,
            inputSource: node.isBuiltIn ? nil : input,
            persistentKey: node.persistentKey,
            vendorNumber: node.vendorNumber,
            modelNumber: node.modelNumber,
            serialNumber: node.serialNumber,
            instanceIndex: instanceIndex
        )
    }

    // MARK: - 1. Legacy JSON Decode Compatibility

    func testLegacyProfileJSONDecodesCleanly() throws {
        let legacyJSON = """
        {
          "id": "11111111-2222-3333-4444-555555555555",
          "name": "Legacy Desk",
          "topologySignature": "1:1440x900@0,0|2:2560x1440@1440,0",
          "items": [
            {
              "displayID": 2,
              "displayName": "Dell U2723QE",
              "brightness": 0.65,
              "contrast": 72,
              "inputSource": 27,
              "width": 2560,
              "height": 1440,
              "isHiDPI": true,
              "refreshRate": 60.0,
              "originX": 1440,
              "originY": 0
            }
          ],
          "updatedAt": 1700000000
        }
        """
        let decoded = try JSONDecoder().decode(DisplayEnvironmentProfile.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.name, "Legacy Desk")
        XCTAssertNil(decoded.boundTopologyKey)
        XCTAssertNil(decoded.boundDisplayKeys)
        XCTAssertEqual(decoded.items.count, 1)
        XCTAssertNil(decoded.items[0].persistentKey)
        XCTAssertNil(decoded.items[0].instanceIndex)
        XCTAssertEqual(decoded.items[0].displayName, "Dell U2723QE")
    }

    // MARK: - 2. Stable Topology Fingerprinting

    func testTopologyKeyStableAcrossDisplayIDAndOrderChanges() {
        let builtIn1 = makeNode(id: 1, name: "Built-in Retina", isBuiltIn: true, supportsDDC: false, controlMethod: .displayServices, vendor: 0x0610, model: 0xA050, serial: 0)
        let dell1 = makeNode(id: 101, name: "Dell U2723QE", vendor: 0x10AC, model: 0x4230, serial: 0x9988)

        let builtIn2 = makeNode(id: 9, name: "Built-in Retina", isBuiltIn: true, supportsDDC: false, controlMethod: .displayServices, vendor: 0x0610, model: 0xA050, serial: 0)
        let dell2 = makeNode(id: 777, name: "Dell U2723QE", vendor: 0x10AC, model: 0x4230, serial: 0x9988)

        let keyA = DisplayIdentityHelper.canonicalTopologyKey(for: [builtIn1, dell1])
        let keyB = DisplayIdentityHelper.canonicalTopologyKey(for: [dell2, builtIn2])
        XCTAssertEqual(keyA, keyB)
    }

    func testTopologyKeyDistinguishesOneVsTwoIdenticalSerialLessMonitors() {
        let left = makeNode(id: 10, name: "LG UltraFine", originX: 0, vendor: 0x1E6D, model: 0x5B11, serial: 0)
        let right = makeNode(id: 11, name: "LG UltraFine", originX: 2560, vendor: 0x1E6D, model: 0x5B11, serial: 0)

        let keyOne = DisplayIdentityHelper.canonicalTopologyKey(for: [left])
        let keyTwo = DisplayIdentityHelper.canonicalTopologyKey(for: [left, right])
        XCTAssertNotEqual(keyOne, keyTwo)
    }

    // MARK: - 3. 1-to-1 Matching for Identical Serial-less Monitors

    func testIdenticalSerialLessMonitorsMatchOneToOne() {
        let leftOrig = makeNode(id: 10, name: "LG UltraFine", originX: 0, vendor: 0x1E6D, model: 0x5B11, serial: 0)
        let rightOrig = makeNode(id: 11, name: "LG UltraFine", originX: 2560, vendor: 0x1E6D, model: 0x5B11, serial: 0)

        let itemLeft = makeProfileItem(from: leftOrig, brightness: 0.35, contrast: 60, instanceIndex: 0)
        let itemRight = makeProfileItem(from: rightOrig, brightness: 0.85, contrast: 80, instanceIndex: 1)

        // After replug: CGDirectDisplayIDs completely changed and array order flipped
        let rightReplug = makeNode(id: 502, name: "LG UltraFine", originX: 2560, vendor: 0x1E6D, model: 0x5B11, serial: 0)
        let leftReplug = makeNode(id: 501, name: "LG UltraFine", originX: 0, vendor: 0x1E6D, model: 0x5B11, serial: 0)

        let matched = DisplayIdentityHelper.matchProfileItems([itemLeft, itemRight], to: [rightReplug, leftReplug])
        XCTAssertEqual(matched.count, 2)
        XCTAssertEqual(matched[0].1?.id, 501)
        XCTAssertEqual(matched[1].1?.id, 502)
    }

    // MARK: - 4. Pure DisplayAutoProfileEngine Logic

    func testAutoProfileEngineDefaultOffNeverApplies() {
        let cfg = DisplayAutoProfileConfig()
        XCTAssertFalse(cfg.enabled)

        var engine = DisplayAutoProfileEngine(config: cfg)
        let node = makeNode(id: 2, name: "Studio Display")
        let key = DisplayIdentityHelper.canonicalTopologyKey(for: [node])
        let profile = DisplayEnvironmentProfile(
            name: "Desk",
            topologySignature: "sig",
            items: [makeProfileItem(from: node)],
            boundTopologyKey: key
        )
        let t0 = Date(timeIntervalSince1970: 1000)
        _ = engine.handleTopologyChange(nodes: [node], profiles: [profile], at: t0)
        let decision = engine.evaluatePending(profiles: [profile], at: t0.addingTimeInterval(5))
        XCTAssertEqual(decision, .none)
    }

    func testAutoProfileEngineDebounceAndCoalescing() {
        let cfg = DisplayAutoProfileConfig(enabled: true, debounceSeconds: 1.5, wakeGraceSeconds: 3.0)
        var engine = DisplayAutoProfileEngine(config: cfg)
        let node = makeNode(id: 2, name: "Dell U2723QE")
        let key = DisplayIdentityHelper.canonicalTopologyKey(for: [node])
        let profile = DisplayEnvironmentProfile(
            name: "Office",
            topologySignature: "sig",
            items: [makeProfileItem(from: node)],
            boundTopologyKey: key
        )

        let t0 = Date(timeIntervalSince1970: 1000)
        let d0 = engine.handleTopologyChange(nodes: [node], profiles: [profile], at: t0)
        if case .deferUntil(_, let reason) = d0 {
            XCTAssertEqual(reason, .debounce)
        } else {
            XCTFail("Expected debounce deferral, got \(d0)")
        }
        // Before debounce completes
        let d1 = engine.evaluatePending(profiles: [profile], at: t0.addingTimeInterval(1.0))
        if case .deferUntil(_, let reason) = d1 {
            XCTAssertEqual(reason, .debounce)
        } else {
            XCTFail("Expected debounce deferral, got \(d1)")
        }
        // Another rapid reconfig pushes debounce forward
        _ = engine.handleTopologyChange(nodes: [node], profiles: [profile], at: t0.addingTimeInterval(1.0))
        let d2 = engine.evaluatePending(profiles: [profile], at: t0.addingTimeInterval(2.0))
        if case .deferUntil(_, let reason) = d2 {
            XCTAssertEqual(reason, .debounce)
        } else {
            XCTFail("Expected debounce deferral after coalescing, got \(d2)")
        }

        // After second debounce completes (1.0 + 1.5 = 2.5)
        let decision = engine.evaluatePending(profiles: [profile], at: t0.addingTimeInterval(2.6))
        if case .apply(let matched, _, let protectedKeys) = decision {
            XCTAssertEqual(matched.id, profile.id)
            XCTAssertTrue(protectedKeys.isEmpty)
        } else {
            XCTFail("Expected .apply decision, got \(decision)")
        }
    }

    func testAutoProfileEngineSleepAndWakeGrace() {
        let cfg = DisplayAutoProfileConfig(enabled: true, debounceSeconds: 1.0, wakeGraceSeconds: 4.0)
        var engine = DisplayAutoProfileEngine(config: cfg)
        let node = makeNode(id: 2, name: "Dell U2723QE")
        let key = DisplayIdentityHelper.canonicalTopologyKey(for: [node])
        let profile = DisplayEnvironmentProfile(
            name: "Office",
            topologySignature: "sig",
            items: [makeProfileItem(from: node)],
            boundTopologyKey: key
        )

        let t0 = Date(timeIntervalSince1970: 2000)
        engine.recordSystemWillSleep(at: t0)
        _ = engine.handleTopologyChange(nodes: [node], profiles: [profile], at: t0.addingTimeInterval(0.2))
        XCTAssertEqual(engine.evaluatePending(profiles: [profile], at: t0.addingTimeInterval(2.0)), .none)

        let wakeAt = t0.addingTimeInterval(10.0)
        engine.recordSystemDidWake(at: wakeAt)
        _ = engine.handleTopologyChange(nodes: [node], profiles: [profile], at: wakeAt.addingTimeInterval(0.5))

        // Inside wake grace (wakeAt + 2.0 < wakeAt + 4.0)
        let duringGrace = engine.evaluatePending(profiles: [profile], at: wakeAt.addingTimeInterval(2.0))
        if case .deferUntil(_, let reason) = duringGrace {
            XCTAssertEqual(reason, .wakeGrace)
        } else {
            XCTFail("Expected .deferUntil(.wakeGrace), got \(duringGrace)")
        }

        // After wake grace
        let afterGrace = engine.evaluatePending(profiles: [profile], at: wakeAt.addingTimeInterval(4.5))
        if case .apply(let matched, _, _) = afterGrace {
            XCTAssertEqual(matched.id, profile.id)
        } else {
            XCTFail("Expected .apply after wake grace, got \(afterGrace)")
        }
    }

    func testAutoProfileEngineManualEditProtection() {
        let cfg = DisplayAutoProfileConfig(
            enabled: true,
            debounceSeconds: 1.0,
            wakeGraceSeconds: 0,
            manualEditGraceSeconds: 30
        )
        var engine = DisplayAutoProfileEngine(config: cfg)
        let monA = makeNode(id: 2, name: "Monitor A", serial: 101)
        let monB = makeNode(id: 3, name: "Monitor B", serial: 202)
        let key = DisplayIdentityHelper.canonicalTopologyKey(for: [monA, monB])
        let profile = DisplayEnvironmentProfile(
            name: "Dual",
            topologySignature: "sig",
            items: [makeProfileItem(from: monA), makeProfileItem(from: monB)],
            boundTopologyKey: key
        )

        let t0 = Date(timeIntervalSince1970: 3000)
        // User manually edits Monitor A
        engine.recordManualEdit(displayKey: monA.persistentKey, at: t0)
        _ = engine.handleTopologyChange(nodes: [monA, monB], profiles: [profile], at: t0.addingTimeInterval(1.0))

        // Partial protection: Monitor A is protected, Monitor B still applies
        let partialDecision = engine.evaluatePending(profiles: [profile], at: t0.addingTimeInterval(2.5))
        if case .apply(let matched, _, let protectedKeys) = partialDecision {
            XCTAssertEqual(matched.id, profile.id)
            XCTAssertEqual(protectedKeys, Set([monA.persistentKey]))
        } else {
            XCTFail("Expected .apply with Monitor A protected, got \(partialDecision)")
        }

        // Now user edits Monitor B too and topology reconnects → all displays protected → skip (.none)
        engine.syncBaseline(nodes: [], at: t0.addingTimeInterval(2.8))
        engine.recordManualEdit(displayKey: monB.persistentKey, at: t0.addingTimeInterval(3.0))
        _ = engine.handleTopologyChange(nodes: [monA, monB], profiles: [profile], at: t0.addingTimeInterval(4.0))
        let skipDecision = engine.evaluatePending(profiles: [profile], at: t0.addingTimeInterval(5.5))
        XCTAssertEqual(skipDecision, .none)
    }

    func testBrightnessRestoreSuppressionHandover() {
        let t0 = Date(timeIntervalSince1970: 4000)
        let until = t0.addingTimeInterval(6.0)
        XCTAssertTrue(DisplayRestoreDecisionEngine.shouldSuppressForProfileSwitch(suppressUntil: until, now: t0.addingTimeInterval(3.0)))
        XCTAssertFalse(DisplayRestoreDecisionEngine.shouldSuppressForProfileSwitch(suppressUntil: until, now: t0.addingTimeInterval(6.1)))
        XCTAssertFalse(DisplayRestoreDecisionEngine.shouldSuppressForProfileSwitch(suppressUntil: nil, now: t0))
    }

    // MARK: - 5. View-Independent Lifecycle (Coordinator)

    @MainActor
    func testCoordinatorAutoAppliesWithoutAnyViewAndStopsOnSuspend() async {
        let mon = makeNode(id: 10, name: "Desk Monitor", serial: 555)
        let key = DisplayIdentityHelper.canonicalTopologyKey(for: [mon])
        let profile = DisplayEnvironmentProfile(
            name: "Work Desk",
            topologySignature: "sig",
            items: [makeProfileItem(from: mon, brightness: 0.45, contrast: 65, input: .usbC)],
            boundTopologyKey: key
        )

        let fakeBackend = FakeProfileApplyBackend()
        fakeBackend.nodes = [mon]
        var registeredObserver: (@Sendable ([DisplayTopologyNode]) -> Void)?
        var suppressCount = 0

        let coordinator = DisplayAutoProfileCoordinator(
            backendFactory: { fakeBackend },
            onSuppressRestoreEngine: { _ in suppressCount += 1 },
            reconfigObserverRegistrar: { handler in registeredObserver = handler },
            useSystemSleepWakeNotifications: false
        )

        let cfg = DisplayAutoProfileConfig(enabled: true, debounceSeconds: 0.05, wakeGraceSeconds: 0)
        coordinator.activate(profiles: [profile], config: cfg, initialNodes: [])
        XCTAssertNotNil(registeredObserver)

        // Simulate OS display reconfiguration with no SwiftUI view mounted
        registeredObserver?([mon])
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertGreaterThanOrEqual(suppressCount, 1)
        XCTAssertEqual(coordinator.lastApplyReport?.profileName, "Work Desk")
        XCTAssertEqual(coordinator.lastApplyReport?.trigger, .autoTopology)
        XCTAssertEqual(coordinator.lastApplyReport?.overallStatus, .applied)
        XCTAssertEqual(fakeBackend.brightnessCalls.count, 1)

        // Suspend must detach observer and stop reacting
        coordinator.suspend()
        XCTAssertNil(registeredObserver)
    }

    // MARK: - 6. Honest Profile Apply Reporting

    func testHonestApplyReportCoversAllStatuses() {
        let builtIn = makeNode(id: 1, name: "MacBook Built-in", isBuiltIn: true, supportsDDC: false, controlMethod: .displayServices, vendor: 0x0610, model: 0xA050, serial: 0)
        let nonDDC = makeNode(id: 2, name: "HDMI TV (No DDC)", isBuiltIn: false, supportsDDC: false, controlMethod: .softwareGamma, vendor: 0x4C2D, model: 0x1001, serial: 111)
        let ddcFail = makeNode(id: 3, name: "Flaky Monitor", isBuiltIn: false, supportsDDC: true, controlMethod: .ddcHardware, vendor: 0x10AC, model: 0x2002, serial: 222)
        let protectedMon = makeNode(id: 4, name: "Protected Monitor", isBuiltIn: false, supportsDDC: true, controlMethod: .ddcHardware, vendor: 0x10AC, model: 0x3003, serial: 333)
        let missingMon = makeNode(id: 5, name: "Unplugged Monitor", isBuiltIn: false, supportsDDC: true, controlMethod: .ddcHardware, vendor: 0x10AC, model: 0x4004, serial: 444)

        let profile = DisplayEnvironmentProfile(
            name: "Mixed Setup",
            topologySignature: "sig",
            items: [
                makeProfileItem(from: builtIn, brightness: 0.7),
                makeProfileItem(from: nonDDC, brightness: 0.5, contrast: 70, input: .hdmi1),
                makeProfileItem(from: ddcFail, brightness: 0.5, contrast: 70, input: .displayPort1),
                makeProfileItem(from: protectedMon, brightness: 0.5, contrast: 70, input: .usbC),
                makeProfileItem(from: missingMon, brightness: 0.5, contrast: 70, input: .usbC)
            ]
        )

        let backend = FakeProfileApplyBackend()
        backend.nodes = [builtIn, nonDDC, ddcFail, protectedMon]
        backend.brightnessResult[3] = false
        backend.contrastResult[3] = false
        backend.inputResult[3] = false
        backend.modeResult[3] = false

        let report = DisplayProfileApplier.apply(
            profile: profile,
            backend: backend,
            trigger: .autoTopology,
            protectedDisplayKeys: Set([protectedMon.persistentKey])
        )

        XCTAssertEqual(report.results.count, 5)
        XCTAssertEqual(report.results[0].status, .applied)
        XCTAssertEqual(report.results[0].contrastStatus, .notApplicable)

        // Non-DDC external monitor: brightness & mode applied, contrast & input unsupported → .partial
        XCTAssertEqual(report.results[1].status, .partial)
        XCTAssertEqual(report.results[1].brightnessStatus, .applied)
        XCTAssertEqual(report.results[1].contrastStatus, .unsupported)
        XCTAssertEqual(report.results[1].inputStatus, .unsupported)

        // Flaky monitor: all failed → .failed
        XCTAssertEqual(report.results[2].status, .failed)

        // Protected monitor: skipped without touching backend
        XCTAssertEqual(report.results[3].status, .protectedByUser)
        XCTAssertFalse(backend.brightnessCalls.contains(where: { $0.displayID == 4 }))

        // Unplugged monitor: .disconnected
        XCTAssertEqual(report.results[4].status, .disconnected)

        XCTAssertEqual(report.overallStatus, .partial)
    }

    // MARK: - 7. 10-Language Localization Parity

    func testDisplayLocalizationTenLanguageParity() {
        let baseKeys = Set(L10nDisplayTables.table(for: .en).keys)
        XCTAssertGreaterThanOrEqual(baseKeys.count, 150)

        for lang in ResolvedLanguage.allCases {
            let table = L10nDisplayTables.table(for: lang)
            XCTAssertEqual(Set(table.keys), baseKeys, "Key mismatch in Display L10n for \(lang.rawValue)")
            for (key, value) in table {
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty Display L10n value for \(lang.rawValue): \(key)")
            }
        }
    }
}
