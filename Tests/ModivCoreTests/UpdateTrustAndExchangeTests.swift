import Foundation
import Darwin
import XCTest
@testable import ModivCore

final class UpdateTrustAndExchangeTests: XCTestCase {
    private func info(_ version: String, team: String? = "ABCDE12345", id: String = "app.ezbuilder.modiv", valid: Bool = true) -> ModivBundleSignatureInfo {
        ModivBundleSignatureInfo(bundleID: id, version: version, teamID: team, codesignValid: valid)
    }

    func testIdentityChecksRejectWrongTeamBundleVersionAndDowngrades() throws {
        let current = info("1.0.0")
        let incoming = info("1.1.0")
        XCTAssertNoThrow(try ModivAppSelfUpdater.validateUpdateIdentities(current: current, candidate: incoming, expectedVersion: "1.1.0", expectedTeamID: "ABCDE12345"))
        for candidate in [info("1.1.0", team: nil), info("1.1.0", team: "OTHER12345"),
                          info("1.1.0", id: "com.example.other"), info("1.1.0", valid: false),
                          info("0.9.0"), info("1.0.0"), info("1.1.1")] {
            XCTAssertThrowsError(try ModivAppSelfUpdater.validateUpdateIdentities(current: current, candidate: candidate, expectedVersion: "1.1.0", expectedTeamID: "ABCDE12345"))
        }
        XCTAssertThrowsError(try ModivAppSelfUpdater.validateUpdateIdentities(current: current, candidate: incoming, expectedVersion: "1.1.0", expectedTeamID: ""))
        XCTAssertThrowsError(try ModivAppSelfUpdater.validateUpdateIdentities(current: current, candidate: info("0.9.0"), expectedVersion: "0.9.0", expectedTeamID: "ABCDE12345"))
    }

    func testUpdateLockRejectsConcurrentOwner() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let live = root.appendingPathComponent("Modiv.app")
        try UpdateProcessLock.withLock(live: live) {
            XCTAssertThrowsError(try UpdateProcessLock.withLock(live: live) {})
        }
        XCTAssertNoThrow(try UpdateProcessLock.withLock(live: live) {})
    }

    func testHealthChannelRequiresExpectedProcessAndToken() throws {
        for validPeer in [true, false] {
            let channel = try UpdateHealthChannel()
            let completed = expectation(description: "health peer result")
            DispatchQueue.global().async {
                do {
                    let accepted = try channel.waitForHealth(childPID: getpid() + (validPeer ? 0 : 1), timeout: 5)
                    XCTAssertEqual(accepted, validPeer)
                } catch { XCTFail("Health channel failed: \(error)") }
                completed.fulfill()
            }
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            XCTAssertGreaterThanOrEqual(fd, 0)
            defer { close(fd) }
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let bytes = Array(channel.socketPath.utf8CString)
            withUnsafeMutableBytes(of: &address.sun_path) { dest in
                for (index, value) in bytes.enumerated() { dest[index] = UInt8(bitPattern: value) }
            }
            address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
            let result = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            XCTAssertEqual(result, 0)
            if validPeer {
                let token = Array(channel.token.utf8)
                XCTAssertEqual(token.withUnsafeBytes { Darwin.send(fd, $0.baseAddress!, token.count, 0) }, token.count)
                var ready = [UInt8](repeating: 0, count: 2)
                XCTAssertEqual(recv(fd, &ready, 2, MSG_WAITALL), 2)
                XCTAssertEqual(String(bytes: ready, encoding: .utf8), "OK")
                XCTAssertEqual(token.withUnsafeBytes { Darwin.send(fd, $0.baseAddress!, token.count, 0) }, token.count)
            }
            wait(for: [completed], timeout: 10)
        }
    }

}
