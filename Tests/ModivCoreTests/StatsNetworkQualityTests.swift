import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class StatsNetworkQualityTests: XCTestCase {

    func testParseFullMacOSJSON() throws {
        let json = """
        {
          "base_rtt": 14.25,
          "dl_flows": 12,
          "dl_responsiveness": 390.0,
          "dl_throughput": 250000000,
          "interface_name": "en0",
          "responsiveness": 412.5,
          "test_endpoint": "mensura.cdn-apple.com",
          "ul_flows": 8,
          "ul_responsiveness": 435.0,
          "ul_throughput": 120000000
        }
        """
        let fixedID = UUID()
        let fixedDate = Date(timeIntervalSince1970: 1_767_225_600)
        let outcome = NetworkQualityParser.parse(
            data: Data(json.utf8),
            id: fixedID,
            measuredAt: fixedDate
        )

        guard case .success(let result) = outcome else {
            return XCTFail("Expected success, got \(outcome)")
        }
        XCTAssertEqual(result.id, fixedID)
        XCTAssertEqual(result.measuredAt, fixedDate)
        XCTAssertEqual(result.downloadMbps, 250.0, accuracy: 0.001)
        XCTAssertEqual(result.uploadMbps, 120.0, accuracy: 0.001)
        XCTAssertEqual(result.responsivenessRPM ?? -1, 412.5, accuracy: 0.001)
        XCTAssertEqual(result.downloadRPM ?? -1, 390.0, accuracy: 0.001)
        XCTAssertEqual(result.uploadRPM ?? -1, 435.0, accuracy: 0.001)
        XCTAssertEqual(result.baseRTTMs ?? -1, 14.25, accuracy: 0.001)
        XCTAssertEqual(result.interfaceName, "en0")
        XCTAssertEqual(result.testEndpoint, "mensura.cdn-apple.com")
        XCTAssertEqual(result.downloadFlows, 12)
        XCTAssertEqual(result.uploadFlows, 8)
    }

    func testParseDerivesResponsivenessWhenCombinedFieldMissing() {
        let json = """
        {
          "dl_throughput": 100000000,
          "ul_throughput": 50000000,
          "dl_responsiveness": 200.0,
          "ul_responsiveness": 300.0
        }
        """
        let outcome = NetworkQualityParser.parse(data: Data(json.utf8))
        guard case .success(let result) = outcome else {
            return XCTFail("Expected success, got \(outcome)")
        }
        XCTAssertEqual(result.downloadMbps, 100.0, accuracy: 0.001)
        XCTAssertEqual(result.uploadMbps, 50.0, accuracy: 0.001)
        XCTAssertEqual(result.responsivenessRPM ?? -1, 250.0, accuracy: 0.001)
        XCTAssertNil(result.baseRTTMs)
        XCTAssertNil(result.interfaceName)
    }

    func testParseRejectsEmptyInvalidAndMissingThroughput() {
        XCTAssertEqual(NetworkQualityParser.parse(data: Data()), .failure(.invalidJSON))
        XCTAssertEqual(NetworkQualityParser.parse(data: Data("not-json".utf8)), .failure(.invalidJSON))
        XCTAssertEqual(
            NetworkQualityParser.parse(data: Data(#"{"responsiveness":300}"#.utf8)),
            .failure(.missingThroughput)
        )
        XCTAssertEqual(
            NetworkQualityParser.parse(data: Data(#"{"dl_throughput":-10,"ul_throughput":1000}"#.utf8)),
            .failure(.missingThroughput)
        )
    }

    func testHistoryStoreOrderingCapDeleteAndClear() {
        var store = NetworkQualityHistoryStore(maxCount: 3)
        let r1 = NetworkQualityResult(downloadMbps: 100, uploadMbps: 50, responsivenessRPM: 200)
        let r2 = NetworkQualityResult(downloadMbps: 200, uploadMbps: 80, responsivenessRPM: 300)
        let r3 = NetworkQualityResult(downloadMbps: 300, uploadMbps: 90, responsivenessRPM: 400)
        let r4 = NetworkQualityResult(downloadMbps: 400, uploadMbps: 95, responsivenessRPM: 500)

        store.record(r1)
        store.record(r2)
        store.record(r3)
        store.record(r4)

        XCTAssertEqual(store.entries.map(\.id), [r4.id, r3.id, r2.id])

        store.delete(id: r3.id)
        XCTAssertEqual(store.entries.map(\.id), [r4.id, r2.id])

        store.clear()
        XCTAssertTrue(store.entries.isEmpty)
    }

    func testHistoryStoreJSONAndVaultRoundTrip() throws {
        var store = NetworkQualityHistoryStore()
        let sample = NetworkQualityResult(
            measuredAt: Date(timeIntervalSince1970: 1_767_225_600),
            downloadMbps: 312.4,
            uploadMbps: 98.7,
            responsivenessRPM: 510,
            baseRTTMs: 9.2,
            interfaceName: "en0"
        )
        store.record(sample)

        let encoded = try XCTUnwrap(store.encodeJSONString())
        let decoded = NetworkQualityHistoryStore.decodeCompatible(from: encoded)
        XCTAssertEqual(decoded.entries.count, 1)
        XCTAssertEqual(decoded.entries.first, sample)

        let corrupt = NetworkQualityHistoryStore.decodeCompatible(from: "{broken")
        XCTAssertTrue(corrupt.entries.isEmpty)

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-stats-nq-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let vault = try VaultStorage(rootURL: tmpDir)
        try vault.setKV(
            pluginID: FlagshipCatalog.statsID,
            key: NetworkQualityHistoryStore.vaultKey,
            value: encoded
        )
        let raw = try vault.getKV(
            pluginID: FlagshipCatalog.statsID,
            key: NetworkQualityHistoryStore.vaultKey
        )
        let reloaded = NetworkQualityHistoryStore.decodeCompatible(from: raw ?? "")
        XCTAssertEqual(reloaded.entries, [sample])
    }

    func testRunnerUsesDirectExecutableAndArgumentArrayWithoutShell() {
        let runner = NetworkQualityRunner()
        let proc = runner.makeProcess()
        XCTAssertEqual(proc.executableURL?.path, "/usr/bin/networkQuality")
        XCTAssertEqual(proc.arguments, ["-c"])
    }
}
