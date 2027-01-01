import XCTest
import ModivCore
import ModivBrokers

final class ProcessLeaseTests: XCTestCase {
    func testExclusiveOwnershipAcrossProcesses() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("monitor.lock")
        func peerCanAcquire() throws -> Bool {
            let peer = Process()
            peer.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            peer.arguments = ["-e", "open(my $fh, '+<', $ARGV[0]) or die; exit(flock($fh, 6) ? 0 : 1)", file.path]
            try peer.run()
            peer.waitUntilExit()
            XCTAssertTrue([0, 1].contains(peer.terminationStatus))
            return peer.terminationStatus == 0
        }
        for _ in 0..<20 {
            do {
                let owner = try XCTUnwrap(ProcessLease(file))
                defer { withExtendedLifetime(owner) {} }
                XCTAssertFalse(try peerCanAcquire())
            }
            XCTAssertTrue(try peerCanAcquire())
        }
    }

    func testHostPreferencesAreReadableButNeverValidModuleIDs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = try VaultStorage(rootURL: root)
        try vault.setKV(pluginID: "_host", key: "core_daemon_enabled", value: "false")
        XCTAssertEqual(try vault.getKV(pluginID: "_host", key: "core_daemon_enabled"), "false")
        XCTAssertThrowsError(try vault.validatePluginID("_host"))
    }
}
