import XCTest
@testable import ModivBrokers

final class ServiceBoundaryTests: XCTestCase {
    func testArgumentAndDomainChecksRejectConfusedRequests() {
        XCTAssertTrue(ServiceDomain.audio.accepts("audio.set_volume", ["volume": "0.5"]))
        XCTAssertFalse(ServiceDomain.input.accepts("audio.set_volume", ["volume": "0.5"]))
        for bad in ["nan", "inf", "-1", "100.1", ""] {
            XCTAssertFalse(ServiceDomain.audio.accepts("audio.set_volume", ["volume": bad]))
        }
        XCTAssertFalse(ServiceDomain.input.accepts("input.select", ["id": "a\0b"]))
        XCTAssertFalse(ServiceDomain.cleaner.accepts("cleaner.trash_caches", ["kinds": "../Library"]))
        XCTAssertFalse(ServiceDomain.network.accepts("netguard.connections", ["force": "true", "url": "file:///"]))
        XCTAssertFalse(ServiceDomain.runtime.accepts("input.snapshot", [:]))
        XCTAssertNil(ServiceDomain.route("shell.exec"))
    }

    func testConnectionScanPreservesFailureAndEmptyResultsAcrossServiceBoundary() throws {
        for status: ConnectionScanStatus in [.succeeded, .noConnections, .idle, .failed("unavailable"), .timedOut(5)] {
            let result = ConnectionScanResult(connections: [], status: status, scannedAt: Date(timeIntervalSince1970: 127))
            let data = try JSONEncoder().encode(result)
            XCTAssertEqual(try JSONDecoder().decode(ConnectionScanResult.self, from: data), result)
        }
    }

    func testMissingPackagedHelperFailsClosed() {
        XCTAssertFalse(ServiceChannel.packagedHost)
        let result = BrokerXPC.perform(moduleID: "fixture", session: UUID(), command: "input.snapshot", arguments: [:])
        XCTAssertEqual(result["ok"] as? Bool, false)
        XCTAssertEqual(result["error"] as? String, "helper_unavailable")
    }
}
