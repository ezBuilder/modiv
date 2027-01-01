import Foundation
import XCTest
@testable import ModivBrokers

final class ResilientListRound37Tests: XCTestCase {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-resilient-37-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // Mirror of private struct OCRHistoryEntry in CaptureStudioView.swift (not importable from ModivCoreTests).
    private struct MirrorOCRHistoryEntry: Identifiable, Codable, Sendable, Equatable {
        let id: UUID
        let timestamp: Date
        let text: String
        let barcodes: [String]

        private enum CodingKeys: String, CodingKey {
            case id, timestamp, text, barcodes
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.id = try c.decode(UUID.self, forKey: .id)
            self.timestamp = try c.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date(timeIntervalSince1970: 0)
            self.text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
            self.barcodes = try c.decodeIfPresent([String].self, forKey: .barcodes) ?? []
        }
    }

    // MARK: - Persistence Guard (single backup, TimeTrackerBroker parity)

    func testPersistenceGuardSingleBackupAndCorruptionBlock() {
        var guardState = ResilientPersistenceGuard()
        var backups: [String] = []

        // 1. Valid decode -> unblocked, no backup
        guardState.recordDecode(raw: "[1,2,3]", isCorrupted: false, droppedCount: 0)
        XCTAssertFalse(guardState.persistenceBlockedDueToCorruption)
        XCTAssertTrue(guardState.canProceedWithSave { backups.append($0); return true })
        XCTAssertTrue(backups.isEmpty)

        // 2. Partial loss -> blocked until single backup succeeds, then unblocked
        guardState.recordDecode(raw: "[good,bad]", isCorrupted: false, droppedCount: 1)
        XCTAssertTrue(guardState.persistenceBlockedDueToCorruption)
        XCTAssertFalse(guardState.canProceedWithSave { _ in false }) // backup failed -> still blocked
        XCTAssertTrue(guardState.canProceedWithSave { backups.append($0); return true })
        XCTAssertEqual(backups, ["[good,bad]"])
        // Subsequent save does not grow backups
        XCTAssertTrue(guardState.canProceedWithSave { backups.append($0); return true })
        XCTAssertEqual(backups.count, 1)

        // 3. Full corruption -> blocked until the original is backed up once, then saves work again
        guardState.recordDecode(raw: "{not-json", isCorrupted: true, droppedCount: 0)
        XCTAssertTrue(guardState.persistenceBlockedDueToCorruption)
        XCTAssertFalse(guardState.canProceedWithSave { _ in false })
        XCTAssertTrue(guardState.canProceedWithSave { backups.append($0); return true })
        XCTAssertEqual(backups, ["[good,bad]", "{not-json"])
        XCTAssertTrue(guardState.canProceedWithSave { backups.append($0); return true })
        XCTAssertEqual(backups.count, 2)

        // 4. Backup key/fileURL are deterministic single slots
        XCTAssertEqual(ResilientPersistenceGuard.backupKVKey(for: "profiles_json"), "profiles_json.corrupt_backup")
        let tmpFile = URL(fileURLWithPath: "/tmp/sessions.json")
        XCTAssertEqual(ResilientPersistenceGuard.backupFileURL(for: tmpFile).lastPathComponent, "sessions.json.corrupt_backup")
    }

    // MARK: - InputSourceBroker (AppInputRule, URLInputRule, InputAutomationSettings)

    func testAppInputRuleResilience() throws {
        let id = UUID()
        let normal = [AppInputRule(id: id, bundleID: "com.apple.Safari", appName: "Safari", inputSourceID: "com.apple.keylayout.ABC", inputSourceName: "ABC", enabled: true)]
        let normalJSON = String(data: try JSONEncoder().encode(normal), encoding: .utf8)!
        let normalRes = ResilientListDecoder.decodeList(AppInputRule.self, from: normalJSON, isValid: { !$0.bundleID.isEmpty })
        XCTAssertEqual(normalRes.items, normal)
        XCTAssertEqual(normalRes.droppedCount, 0)
        XCTAssertFalse(normalRes.isCorrupted)

        let legacyJSON = #"[{"id":"\#(id.uuidString)","bundleID":"com.apple.Terminal"}]"#
        let legacyRes = ResilientListDecoder.decodeList(AppInputRule.self, from: legacyJSON, isValid: { !$0.bundleID.isEmpty })
        XCTAssertEqual(legacyRes.items.count, 1)
        XCTAssertEqual(legacyRes.items[0].enabled, true)

        let oneBadJSON = #"[{"id":"\#(id.uuidString)","bundleID":"com.apple.Terminal"},{"bad":123},{"id":"\#(UUID().uuidString)","bundleID":""}]"#
        let oneBadRes = ResilientListDecoder.decodeList(AppInputRule.self, from: oneBadJSON, isValid: { !$0.bundleID.isEmpty })
        XCTAssertEqual(oneBadRes.items.count, 1)
        XCTAssertEqual(oneBadRes.droppedCount, 2)
        XCTAssertFalse(oneBadRes.isCorrupted)

        let corruptRes = ResilientListDecoder.decodeList(AppInputRule.self, from: "{broken")
        XCTAssertTrue(corruptRes.isCorrupted)
        XCTAssertTrue(corruptRes.items.isEmpty)
    }

    func testURLInputRuleResilience() throws {
        let id = UUID()
        let normal = [URLInputRule(id: id, domainPattern: "github.com", inputSourceID: "abc", inputSourceName: "ABC", enabled: false)]
        let normalJSON = String(data: try JSONEncoder().encode(normal), encoding: .utf8)!
        XCTAssertEqual(ResilientListDecoder.decodeList(URLInputRule.self, from: normalJSON).items, normal)

        let legacyJSON = #"[{"id":"\#(id.uuidString)","domainPattern":"example.com"}]"#
        let legacyRes = ResilientListDecoder.decodeList(URLInputRule.self, from: legacyJSON)
        XCTAssertEqual(legacyRes.items.count, 1)
        XCTAssertTrue(legacyRes.items[0].enabled)

        let oneBadJSON = #"[{"id":"\#(id.uuidString)","domainPattern":"example.com"},null]"#
        let oneBadRes = ResilientListDecoder.decodeList(URLInputRule.self, from: oneBadJSON)
        XCTAssertEqual(oneBadRes.items.count, 1)
        XCTAssertEqual(oneBadRes.droppedCount, 1)

        XCTAssertTrue(ResilientListDecoder.decodeList(URLInputRule.self, from: "not-json").isCorrupted)
    }

    func testInputAutomationSettingsResilience() throws {
        let normal = InputAutomationSettings(autoSwitchEnabled: false, urlRulesEnabled: true, caretBadgeEnabled: false, badgeDurationSeconds: 1.5, showOnManualSwitch: false)
        let normalJSON = String(data: try JSONEncoder().encode(normal), encoding: .utf8)!
        XCTAssertEqual(ResilientListDecoder.decodeObject(InputAutomationSettings.self, from: normalJSON).value, normal)

        let legacyRes = ResilientListDecoder.decodeObject(InputAutomationSettings.self, from: #"{"autoSwitchEnabled":false}"#)
        XCTAssertFalse(legacyRes.isCorrupted)
        XCTAssertEqual(legacyRes.value?.autoSwitchEnabled, false)
        XCTAssertEqual(legacyRes.value?.urlRulesEnabled, true)

        XCTAssertTrue(ResilientListDecoder.decodeObject(InputAutomationSettings.self, from: "broken").isCorrupted)
    }

    // MARK: - NotchShelfBroker (NotchShelfItem)

    func testNotchShelfItemResilience() throws {
        let id = UUID()
        let normal = [NotchShelfItem(id: id, kind: .text, title: "Note", textContent: "hello")]
        let normalJSON = String(data: try JSONEncoder().encode(normal), encoding: .utf8)!
        XCTAssertEqual(ResilientListDecoder.decodeList(NotchShelfItem.self, from: normalJSON).items, normal)

        let legacyJSON = #"[{"id":"\#(id.uuidString)","kind":"text"}]"#
        let legacyRes = ResilientListDecoder.decodeList(NotchShelfItem.self, from: legacyJSON)
        XCTAssertEqual(legacyRes.items.count, 1)
        XCTAssertEqual(legacyRes.items[0].sizeBytes, 0)

        let oneBadJSON = #"[{"id":"\#(id.uuidString)","kind":"text"},{"id":"bad-uuid","kind":"text"}]"#
        let oneBadRes = ResilientListDecoder.decodeList(NotchShelfItem.self, from: oneBadJSON)
        XCTAssertEqual(oneBadRes.items.count, 1)
        XCTAssertEqual(oneBadRes.droppedCount, 1)

        XCTAssertTrue(ResilientListDecoder.decodeList(NotchShelfItem.self, from: "[]}").isCorrupted)
    }

    // MARK: - AutoFolderBroker (AutoFolderRule)

    func testAutoFolderRuleResilience() throws {
        let id = UUID()
        let normal = [AutoFolderRule(id: id, name: "Images", watchPath: "/tmp/in", matchExtensions: ["png"], actionKind: .moveToFolder, destinationPath: "/tmp/out")]
        let normalJSON = String(data: try JSONEncoder().encode(normal), encoding: .utf8)!
        XCTAssertEqual(ResilientListDecoder.decodeList(AutoFolderRule.self, from: normalJSON).items, normal)

        let legacyJSON = #"[{"name":"Legacy","watchPath":"/tmp/in"}]"#
        let legacyRes = ResilientListDecoder.decodeList(AutoFolderRule.self, from: legacyJSON)
        XCTAssertEqual(legacyRes.items.count, 1)
        XCTAssertEqual(legacyRes.items[0].settlingSeconds, 0)

        let oneBadJSON = #"[{"name":"Good","watchPath":"/tmp/in"},{"name":"MissingPath"}]"#
        let oneBadRes = ResilientListDecoder.decodeList(AutoFolderRule.self, from: oneBadJSON)
        XCTAssertEqual(oneBadRes.items.count, 1)
        XCTAssertEqual(oneBadRes.droppedCount, 1)

        XCTAssertTrue(ResilientListDecoder.decodeList(AutoFolderRule.self, from: "{").isCorrupted)
    }

    // MARK: - LinkRouterBroker (LinkRouteRule)

    func testLinkRouteRuleResilience() throws {
        let id = UUID()
        let normal = [LinkRouteRule(id: id, name: "GitHub", pattern: "github.com", targetBundleID: "com.apple.Safari")]
        let normalJSON = String(data: try JSONEncoder().encode(normal), encoding: .utf8)!
        XCTAssertEqual(ResilientListDecoder.decodeList(LinkRouteRule.self, from: normalJSON).items, normal)

        let legacyJSON = #"[{"name":"Docs","pattern":"example.org"}]"#
        let legacyRes = ResilientListDecoder.decodeList(LinkRouteRule.self, from: legacyJSON)
        XCTAssertEqual(legacyRes.items.count, 1)
        XCTAssertTrue(legacyRes.items[0].stripTrackers)

        let oneBadJSON = #"[{"name":"Docs","pattern":"example.org"},42]"#
        let oneBadRes = ResilientListDecoder.decodeList(LinkRouteRule.self, from: oneBadJSON)
        XCTAssertEqual(oneBadRes.items.count, 1)
        XCTAssertEqual(oneBadRes.droppedCount, 1)

        XCTAssertTrue(ResilientListDecoder.decodeList(LinkRouteRule.self, from: "invalid").isCorrupted)
    }

    // MARK: - Audio (DevicePriorityRule, AppMixRule)

    func testDevicePriorityRuleResilience() throws {
        let id = UUID()
        let normal = [DevicePriorityRule(id: id, deviceUID: "uid-1", deviceName: "Mic", isInput: true, priority: 1, enabled: true)]
        let normalJSON = String(data: try JSONEncoder().encode(normal), encoding: .utf8)!
        XCTAssertEqual(ResilientListDecoder.decodeList(DevicePriorityRule.self, from: normalJSON).items, normal)

        let legacyJSON = #"[{"id":"\#(id.uuidString)","deviceUID":"uid-1"}]"#
        let legacyRes = ResilientListDecoder.decodeList(DevicePriorityRule.self, from: legacyJSON)
        XCTAssertEqual(legacyRes.items.count, 1)
        XCTAssertTrue(legacyRes.items[0].enabled)

        let oneBadJSON = #"[{"id":"\#(id.uuidString)","deviceUID":"uid-1"},{"id":"\#(UUID().uuidString)"}]"#
        let oneBadRes = ResilientListDecoder.decodeList(DevicePriorityRule.self, from: oneBadJSON)
        XCTAssertEqual(oneBadRes.items.count, 1)
        XCTAssertEqual(oneBadRes.droppedCount, 1)

        XCTAssertTrue(ResilientListDecoder.decodeList(DevicePriorityRule.self, from: "{").isCorrupted)
    }

    func testAppMixRuleResilience() throws {
        let normal = [AppMixRule(bundleID: "com.spotify.client", volume: 0.8, isMuted: false)]
        let normalJSON = String(data: try JSONEncoder().encode(normal), encoding: .utf8)!
        XCTAssertEqual(ResilientListDecoder.decodeList(AppMixRule.self, from: normalJSON).items, normal)

        let legacyJSON = #"[{"bundleID":"com.spotify.client"}]"#
        let legacyRes = ResilientListDecoder.decodeList(AppMixRule.self, from: legacyJSON)
        XCTAssertEqual(legacyRes.items.count, 1)
        XCTAssertEqual(legacyRes.items[0].volume, 1.0)

        let oneBadJSON = #"[{"bundleID":"com.spotify.client"},{"volume":"bad"}]"#
        let oneBadRes = ResilientListDecoder.decodeList(AppMixRule.self, from: oneBadJSON)
        XCTAssertEqual(oneBadRes.items.count, 1)
        XCTAssertEqual(oneBadRes.droppedCount, 1)

        XCTAssertTrue(ResilientListDecoder.decodeList(AppMixRule.self, from: "broken").isCorrupted)
    }

    // MARK: - Power (KeepAwakeTriggerRule)

    func testKeepAwakeTriggerRuleResilience() throws {
        let id = UUID()
        let normal = [KeepAwakeTriggerRule(id: id, name: "AC", kind: .onACPower)]
        let normalJSON = String(data: try JSONEncoder().encode(normal), encoding: .utf8)!
        XCTAssertEqual(ResilientListDecoder.decodeList(KeepAwakeTriggerRule.self, from: normalJSON).items, normal)

        let legacyJSON = #"[{"id":"\#(id.uuidString)","kind":"onACPower"}]"#
        let legacyRes = ResilientListDecoder.decodeList(KeepAwakeTriggerRule.self, from: legacyJSON)
        XCTAssertEqual(legacyRes.items.count, 1)
        XCTAssertEqual(legacyRes.items[0].minBatteryPercent, 30)

        let oneBadJSON = #"[{"id":"\#(id.uuidString)","kind":"onACPower"},{"id":"\#(UUID().uuidString)","kind":"unknown_kind"}]"#
        let oneBadRes = ResilientListDecoder.decodeList(KeepAwakeTriggerRule.self, from: oneBadJSON)
        XCTAssertEqual(oneBadRes.items.count, 1)
        XCTAssertEqual(oneBadRes.droppedCount, 1)

        XCTAssertTrue(ResilientListDecoder.decodeList(KeepAwakeTriggerRule.self, from: "{").isCorrupted)
    }

    // MARK: - Display (DisplayEnvironmentProfile)

    func testDisplayEnvironmentProfileResilience() throws {
        let id = UUID()
        let normal = [DisplayEnvironmentProfile(id: id, name: "Desk", topologySignature: "sig-1", updatedAt: Date(timeIntervalSince1970: 100), items: [])]
        let normalJSON = String(data: try JSONEncoder().encode(normal), encoding: .utf8)!
        XCTAssertEqual(ResilientListDecoder.decodeList(DisplayEnvironmentProfile.self, from: normalJSON).items, normal)

        let legacyJSON = #"[{"id":"\#(id.uuidString)","topologySignature":"sig-1"}]"#
        let legacyRes = ResilientListDecoder.decodeList(DisplayEnvironmentProfile.self, from: legacyJSON)
        XCTAssertEqual(legacyRes.items.count, 1)
        XCTAssertTrue(legacyRes.items[0].items.isEmpty)

        let oneBadJSON = #"[{"id":"\#(id.uuidString)","topologySignature":"sig-1"},{"topologySignature":""}]"#
        let oneBadRes = ResilientListDecoder.decodeList(DisplayEnvironmentProfile.self, from: oneBadJSON)
        XCTAssertEqual(oneBadRes.items.count, 1)
        XCTAssertEqual(oneBadRes.droppedCount, 1)

        XCTAssertTrue(ResilientListDecoder.decodeList(DisplayEnvironmentProfile.self, from: "bad").isCorrupted)
    }

    // MARK: - Capture (CaptureRecord, OCRHistoryEntry mirror, SampledColor, OptimizationRecord)

    func testCaptureModelsResilience() throws {
        let id = UUID()
        let capNormal = [CaptureRecord(id: id, createdAt: Date(timeIntervalSince1970: 10), mode: .area, width: 100, height: 100, relativePath: "captures/a.png", byteSize: 512)]
        let capJSON = String(data: try JSONEncoder().encode(capNormal), encoding: .utf8)!
        XCTAssertEqual(ResilientListDecoder.decodeList(CaptureRecord.self, from: capJSON).items, capNormal)
        let capLegacy = ResilientListDecoder.decodeList(CaptureRecord.self, from: #"[{"id":"\#(id.uuidString)","relativePath":"captures/a.png"}]"#)
        XCTAssertEqual(capLegacy.items.count, 1)
        let capBad = ResilientListDecoder.decodeList(CaptureRecord.self, from: #"[{"id":"\#(id.uuidString)","relativePath":"captures/a.png"},false]"#)
        XCTAssertEqual(capBad.items.count, 1)
        XCTAssertEqual(capBad.droppedCount, 1)
        XCTAssertTrue(ResilientListDecoder.decodeList(CaptureRecord.self, from: "{").isCorrupted)

        let ocrLegacy = ResilientListDecoder.decodeList(MirrorOCRHistoryEntry.self, from: #"[{"id":"\#(id.uuidString)"},{"bad":true}]"#)
        XCTAssertEqual(ocrLegacy.items.count, 1)
        XCTAssertEqual(ocrLegacy.droppedCount, 1)

        let colorNormal = [SampledColor(id: id, r: 0.2, g: 0.4, b: 0.6, alpha: 1.0, sampledAt: Date(timeIntervalSince1970: 10))]
        let colorJSON = String(data: try JSONEncoder().encode(colorNormal), encoding: .utf8)!
        XCTAssertEqual(ResilientListDecoder.decodeList(SampledColor.self, from: colorJSON).items, colorNormal)
        let colorLegacy = ResilientListDecoder.decodeList(SampledColor.self, from: #"[{"id":"\#(id.uuidString)","r":0.1,"g":0.2,"b":0.3}]"#)
        XCTAssertEqual(colorLegacy.items.count, 1)
        XCTAssertEqual(colorLegacy.items[0].alpha, 1.0)

        let optNormal = [OptimizationRecord(id: id, timestamp: Date(timeIntervalSince1970: 10), sourceName: "img.png", format: .png, originalBytes: 1000, optimizedBytes: 500)]
        let optJSON = String(data: try JSONEncoder().encode(optNormal), encoding: .utf8)!
        XCTAssertEqual(ResilientListDecoder.decodeList(OptimizationRecord.self, from: optJSON).items, optNormal)
        let optLegacy = ResilientListDecoder.decodeList(OptimizationRecord.self, from: #"[{"id":"\#(id.uuidString)","sourceName":"img.png","format":"png"}]"#)
        XCTAssertEqual(optLegacy.items.count, 1)
        XCTAssertEqual(optLegacy.items[0].origin, "manual")
    }

    // MARK: - CalendarFocusBroker (FocusSessionRecord, DistractionAppItem)

    func testCalendarFocusModelsResilience() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Date(timeIntervalSince1970: 1000)
        let normal = [FocusSessionRecord(id: "s1", startedAt: now, completedAt: now, durationMinutes: 25)]
        let normalJSON = String(data: try JSONEncoder().encode(normal), encoding: .utf8)!
        XCTAssertEqual(ResilientListDecoder.decodeList(FocusSessionRecord.self, from: normalJSON).items, normal)

        let oneBadJSON = #"[{"id":"s1","startedAt":1000,"durationMinutes":25},{"id":"","startedAt":1000,"durationMinutes":10}]"#
        let oneBadRes = ResilientListDecoder.decodeList(FocusSessionRecord.self, from: oneBadJSON, isValid: { !$0.id.isEmpty })
        XCTAssertEqual(oneBadRes.items.count, 1)
        XCTAssertEqual(oneBadRes.droppedCount, 1)

        let appLegacy = ResilientListDecoder.decodeList(DistractionAppItem.self, from: #"[{"bundleID":"com.apple.mail"}]"#)
        XCTAssertEqual(appLegacy.items.count, 1)
        XCTAssertEqual(appLegacy.items[0].displayName, "com.apple.mail")
        XCTAssertTrue(appLegacy.items[0].enabled)
    }

    // MARK: - NotchShelfBroker

    func testShelfSavesOnlyAfterDamagedOriginalIsBackedUp() {
        let broker = NotchShelfBroker()
        var saved: [String] = []
        var backups: [String] = []
        broker.onPersistItems = { saved.append($0) }
        broker.onBackupCorruptItems = { _ in false }
        broker.importItemsJSON("{broken")
        _ = broker.addText("first")
        XCTAssertTrue(saved.isEmpty)
        broker.onBackupCorruptItems = { backups.append($0); return true }
        _ = broker.addText("second")
        XCTAssertEqual(backups, ["{broken"])
        XCTAssertEqual(saved.count, 1)
    }

    // MARK: - TextExpanderBroker (PersistedPayload)

    func testTextExpanderPayloadResilience() throws {
        let broker = TextExpanderBroker()
        var backups: [String] = []
        broker.onBackupCorruptState = { raw in backups.append(raw); return true }

        let id = UUID()
        let partialJSON = #"{"snippets":[{"id":"\#(id.uuidString)","trigger":";ok","title":"OK","body":"hello"},{"id":"not-a-uuid"}],"settings":{"enabled":false}}"#
        let res = broker.importJSON(partialJSON)
        XCTAssertEqual(res.items.count, 1)
        XCTAssertEqual(res.droppedCount, 1)
        XCTAssertFalse(res.isCorrupted)
        XCTAssertEqual(broker.currentSettings().enabled, false)
        XCTAssertEqual(backups.count, 1)

        let corruptRes = broker.importJSON("{broken")
        XCTAssertTrue(corruptRes.isCorrupted)
        XCTAssertEqual(backups.count, 2)
    }

    // MARK: - SmartMathCore (CalcSheet)

    func testCalcSheetResilience() throws {
        let id = UUID()
        let normal = [CalcSheet(id: id, title: "Budget", content: "1+2", updatedAt: Date(timeIntervalSince1970: 100))]
        let normalJSON = String(data: try JSONEncoder().encode(normal), encoding: .utf8)!
        XCTAssertEqual(CalcNotePersistenceCodec.decodeSnapshot(from: normalJSON)?.sheets, normal)

        let v2Partial = #"{"schemaVersion":2,"sheets":[{"id":"\#(id.uuidString)","title":"Good","content":"1+1"},{"id":"broken-uuid"}]}"#
        let snap = CalcNotePersistenceCodec.decodeSnapshot(from: v2Partial)
        XCTAssertEqual(snap?.sheets.count, 1)
        XCTAssertEqual(snap?.sheets[0].title, "Good")

        XCTAssertNil(CalcNotePersistenceCodec.decodeSnapshot(from: "{not-json"))
        XCTAssertTrue(CalcNotePersistenceCodec.losesNotes(from: v2Partial))
        XCTAssertTrue(CalcNotePersistenceCodec.losesNotes(from: "{not-json"))
        XCTAssertFalse(CalcNotePersistenceCodec.losesNotes(from: normalJSON))
        XCTAssertFalse(CalcNotePersistenceCodec.losesNotes(from: "[]"))
    }
}
